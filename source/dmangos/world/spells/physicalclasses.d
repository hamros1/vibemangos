/**
 * The warrior's, rogue's and hunter's rules that the data alone does not give, each from its 1.12.1 tooltip
 * (docs/spells/warrior.md, rogue.md, hunter.md; the hidden numbers in docs/FORMULAS.md). Mixed into
 * `dmangos.world.character.Character` beside `dmangos.world.spells.classspells.ClassSpells`, which calls in here for these
 * classes' dummy effects, procs and stance changes. Tested on the real data in
 * `dmangos.world.tests.realclass_warrior_rogue_hunter`.
 */
module dmangos.world.spells.physicalclasses;

import dmangos.clientversion : isTbc, isWotlk;
import dmangos.world.spells : SpellInfo;
import dmangos.world.core.worldenvironment : WorldEnvironment;
import dmangos.world.spells.procs : Procs;
import dmangos.world.spells.glyphs : glyph, glyphsLanded;
import dmangos.world.spells.spelllinks : linkedLandings;

/// Unbridled Wrath's and Mace Specialization's ranks (warrior and rogue): their 1.12 tooltips give a flat chance on a
/// hit ("a 40% chance", "a 6% chance"), which their spells' `ProcChance` has; not a rate a minute. From 2.0.1 the
/// warrior's say only "a chance" (their `ProcChance` 100): a rate a minute, the world database's; the rogue's Mace
/// Specialization keeps its flat `$h%`.
static immutable uint[] flatChanceProcs = (isTbc ? null
    : [12322u, 12999, 13000, 13001, 13002, 12284, 12701, 12702, 12703, 12704]) ~ [13709u, 13800, 13801, 13802, 13803];

/// The proc flag of a hunter's trap going off (`PROC_FLAG` 0x200000: Entrapment's only one at rank 1).
enum uint procOnTrapActivation = 0x200000;

/// Entrapment's ranks: they proc on a trap going off only ("Gives your Immolation Trap, Frost Trap, and Explosive
/// Trap a 25% chance to entrap the target"), whatever else their higher ranks' flags name.
static immutable uint[] trapActivationProcs = [19184, 19387, 19388, 19389, 19390];

/// See the module documentation.
final class PhysicalClasses
{
    import dmangos.world.spells.aurahandlers : PlayerAuras;
    import dmangos.world.spells.classspells : ClassRules;
    import dmangos.world.spells.spellhandlers : Spells;
    import dmangos.world.character.roles : peer, PlayerPresence;
    import dmangos.world.character : Character;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private PlayerPresence me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        PlayerAuras auras;
        ClassRules classRules;
        Spells spells;
    }
    private WorldEnvironment env;

    ///
    this(Character me, WorldEnvironment env)
    {
        this.me = me;
        this.character = me;
        this.env = env;
    }

    import dmangos.world.spells.physicalclasses : procOnTrapActivation;
    import dmangos.world.spells.auras : Aura, AuraType;
    import dmangos.world.spells.classspells : CustomValues, SpellFamily;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.core.defines : PlayerClass, Power;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.combat.unit : UnitRef;
    import dmangos.protocol.updatefields;

    /**
     * A warrior's, rogue's or hunter's dummy effect: Last Stand ("temporarily grants you 30% of your maximum hit
     * points": 12976 by that amount); 3.3.5a's Execute (`execute`). True if it is one.
     */
    package bool physicalClassDummy(const(SpellInfo)* spell, size_t i, UnitRef target, int value)
    {
        enum uint lastStand = 12975, lastStandHealth = 12976;
        if (spell.id == lastStand)
        {
            const health = cast(int)(me.state.values.maxHealth * 30 / 100);
            classRules.castCustom(lastStandHealth, me.state.guid, CustomValues.first(health));
            return true;
        }
        static if (isWotlk)
            return execute(spell, i, target, value);
        else
            return false;
    }

    /**
     * 3.3.5a's Execute (its nine ranks: the warrior family's 0x20000000, its dummy): "causing ${$m1+$AP*0.2} damage
     * and converting each extra point of rage into $*10;F1 additional damage (up to a maximum cost of 30 rage)", by
     * its damage spell (20647); Sudden Death (29723, 29725, 29724): "you keep at least $s2 rage after using Execute"
     * (their tooltips). The rage is spent as it is cast (its 2.4.3 script spends it as it lands).
     */
    private bool execute(const(SpellInfo)* spell, size_t i, UnitRef target, int value)
    {
        import dmangos.world.core.defines : Power;
        import dmangos.world.spells.classspells : ofFamily;
        import dmangos.world.spells.ids : SpellEffect;

        enum uint executeDamage = 20647;
        static immutable uint[] suddenDeath = [29723, 29725, 29724];
        if (!ofFamily(spell, SpellFamily.warrior, 0x20000000) || spell.effect[i] != SpellEffect.dummy || !target)
            return false;
        const rage = cast(int) me.state.values.power(Power.rage); // (in tenths)
        const extra = rage < 300 ? rage : 300;
        // Glyph of Execution: "deals damage as if you had $58367s1 additional rage"
        const counted = extra + (isTbc ? glyph(character, 58_367) * 10 : 0);
        const damage = value + me.state.stats.attackPower / 5 + cast(int)(counted * spell.casting.dmgMultiplier[i]);
        int keep;
        foreach (id; suddenDeath)
            if (auto talent = me.state.auras.find(id))
                keep = talent.spell.simpleValue(1) * 10;
        const left = rage - extra;
        me.state.modifyPower(Power.rage, (left < keep ? (rage < keep ? rage : keep) : left) - rage);
        classRules.castCustom(executeDamage, target.combatGuid, CustomValues.first(damage));
        return true;
    }

    /**
     * A Proc Trigger Spell aura of these classes procced (`c`: its trigger at the other unit): true if it is one of
     * theirs, `casts` then whether `c` is still cast. Improved Sap's "return to stealth mode": the highest Stealth
     * known, its cooldown over (its trigger, 14093, is no stealth).
     */
    package bool procTrigger(Aura aura, ref Procs.ProcCast c, out bool casts)
    {
        import dmangos.scripting.api : EntityRef;

        enum uint improvedSapStealth = 14093, stealthFirstRank = 1784;
        if (c.spell == improvedSapStealth)
        {
            classRules.hostCastHighestRank(EntityRef(me.state.guid), stealthFirstRank, true);
            return true;
        }
        return false;
    }

    /**
     * The amounts of an aura of these classes' about to go on: Pathfinding's "increases the speed bonus of your
     * Aspect of the Cheetah and Aspect of the Pack by 6%" on their speed, the first effect (the talent's data names
     * the second, their daze's trigger).
     */
    package void auraValues(const(SpellInfo)* spell, ref int[3] values)
    {
        import dmangos.world.spells.classspells : ofFamily;
        import dmangos.world.spells.modifiers : SpellModOp;

        if (isTbc)
            poolShares(spell, me.state.values.maxHealth, me.state.values.maxPower(Power.mana), values);
        enum ulong cheetahAndPack = 0x200000;
        if (ofFamily(spell, SpellFamily.hunter, cheetahAndPack)
                && spell.casting.applyAuraName[0] == AuraType.modIncreaseSpeed)
            values[0] += spells.spellMod(SpellModOp.effect2, spell, 0);
    }

    /**
     * A spell of this player's reached `landed`: a hunter's trap effect (`spell`, cast by its trap: Immolation,
     * Explosive and Frost Trap's) sets off what procs on a trap going off (Entrapment), at each target; on a Forever
     * realm, a warrior's listed ability gives Gore Drinker's buff (`foreverrules.goreDrinkerBuff`).
     * 3.3.5a: so come the spells linked to it, cast at `aimedAt` (a unit, or 0): `dmangos.world.spells.spelllinks`.
     */
    package void effectsLanded(const(SpellInfo)* spell, const(ulong)[] landed, ulong aimedAt)
    {
        if (spell.links.length)
            linkedLandings(character, spell, landed, aimedAt);
        glyphsLanded(character, spell, landed);
        static if (!isTbc)
            if (env.settings.forever && landed.length)
            {
                import dmangos.world.spells.foreverrules : goreDrinkerBuff;

                const buff = goreDrinkerBuff(env.clientData, spell.id, me.state.auras.list, me.state.values.maxHealth);
                if (buff.spell)
                    classRules.castCustom(buff.spell, me.state.guid, CustomValues.first(buff.heal));
            }
        import dmangos.world.spells.classspells : ofFamily;
        import dmangos.world.spells.procs : ProcEx, ProcHit;

        // Immolation and Explosive Trap's effects, Frost Trap's; 3.3.5a's also Freezing Trap's and Freezing Arrow's (Lock
        // and Load: `dmangos.world.spells.wotlkprocs`), its Immolation Trap's in the third word
        // From 2.4.3 on Snake Trap's (45145) too.
        enum ulong entrapping = 0x4 | 0x10 | (isWotlk ? 0x8 : 0) | (isTbc ? 0x2000_0000_0000 : 0);
        enum uint entrapping3 = isWotlk ? 0x2_0000 : 0;
        if (me.state.classId != PlayerClass.hunter || !ofFamily(spell, SpellFamily.hunter)
                || !((spell.casting.spellFamilyFlags & entrapping) || (spell.casting.spellFamilyFlags3 & entrapping3)))
            return;
        foreach (target; landed)
            if (target != me.state.guid)
                if (auto unit = me.map.unit(target))
                    auras.procAuras(procOnTrapActivation, unit, ProcHit(spell, ProcEx.normalHit, 0, 0, true));
    }

    /**
     * A tick of this hunter's heal over time on `target` (Mend Pet): Improved Mend Pet ("Gives the Mend Pet spell a
     * 50% chance of cleansing $24406s1 Curse, Disease, Magic or Poison effect from the pet each tick": its override
     * scripts 4086 and 4087, their amount the chance, on the spells of their mask; 3.3.5a's dummies of those miscs,
     * "a $s1% chance") casts 24406, its tooltip's, at it.
     */
    package void hunterHealTick(Aura heal, UnitRef target)
    {
        import std.random : uniform01;
        import dmangos.world.spells.modifiers : affects;

        enum uint cleansing = 24406;
        if (!target || !target.alive || me.state.classId != PlayerClass.hunter)
            return;
        foreach (aura; me.state.auras.list)
            foreach (k; 0 .. 3)
                if ((aura.effects & (1 << k)) && (aura.type(k) == AuraType.overrideClassScripts
                        || (isWotlk && aura.type(k) == AuraType.dummy)) // (3.3.5a's: a dummy of the same misc)
                        && (aura.misc(k) == 4086 || aura.misc(k) == 4087) && affects(aura, k, *heal.spell))
                {
                    if (uniform01(me.map.random) * 100 < aura.amount[k])
                        classRules.castCustom(cleansing, target.combatGuid);
                    return;
                }
    }

    /**
     * This hunter's Scorpid Sting went on `target`: Improved Scorpid Sting ("Reduces the Stamina of targets affected
     * by your Scorpid Sting by 10% of the amount of Strength reduced", 20%, 30%: its override scripts 2388, 2389,
     * 2390, whose data has no percentage) casts 19486, the stamina's ("Stamina reduced by $s1"), at it.
     */
    package void scorpidStingLanded(Aura sting, UnitRef target)
    {
        import dmangos.world.spells.classspells : ofFamily;

        enum uint staminaReduced = 19486;
        enum ulong scorpidSting = 0x8000;
        if (!target || !ofFamily(sting.spell, SpellFamily.hunter, scorpidSting) || sting.caster != me.state.guid)
            return;
        int percent;
        foreach (aura; me.state.auras.list)
            foreach (k; 0 .. 3)
                if ((aura.effects & (1 << k)) && aura.type(k) == AuraType.overrideClassScripts
                        && aura.misc(k) >= 2388 && aura.misc(k) <= 2390)
                    percent = (aura.misc(k) - 2387) * 10;
        if (!percent)
            return;
        int strength;
        foreach (k; 0 .. 3)
            if ((sting.effects & (1 << k)) && sting.type(k) == AuraType.modStat && sting.misc(k) == 0)
                strength = sting.amount[k];
        if (strength < 0)
            classRules.castCustom(staminaReduced, target.combatGuid, CustomValues.first(strength * percent / 100));
    }

    /// This hunter's Scorpid Sting left `target`: the stamina Improved Scorpid Sting took goes with it ("targets
    /// affected by your Scorpid Sting").
    package void scorpidStingLost(UnitRef target, Aura sting)
    {
        import dmangos.world.spells.classspells : ofFamily;

        enum uint staminaReduced = 19486;
        if (!target || !ofFamily(sting.spell, SpellFamily.hunter, 0x8000) || sting.caster != me.state.guid)
            return;
        if (auto creature = target.creature)
        {
            foreach (aura; creature.auras.list.dup)
                if (aura.spell.id == staminaReduced && aura.caster == me.state.guid)
                    creature.loseAura(aura);
        }
        else if (auto session = target.session) // on a player as on a creature (audit 2026-12-01)
            foreach (aura; session.state.auras.list.dup)
                if (aura.spell.id == staminaReduced && aura.caster == me.state.guid)
                    session.auras.removeAura(aura);
    }

    /**
     * A warrior took a stance (`apply`): the rage goes but what Tactical Mastery keeps ("You retain up to 25 of your
     * rage points when you change stances": its override script numbers 831 to 835 are its ranks, 5 points each); a
     * Forever realm's by `foreverrules.foreverRageKept`.
     */
    package void warriorStanceTaken()
    {
        if (me.state.classId != PlayerClass.warrior)
            return;
        int kept;
        foreach (aura; me.state.auras.list)
            foreach (k; 0 .. 3)
                if ((aura.effects & (1 << k)) && aura.type(k) == AuraType.overrideClassScripts
                        && aura.misc(k) >= 831 && aura.misc(k) <= 835)
                    kept = (aura.misc(k) - 830) * 50; // rage in tenths
        static if (!isTbc) // a Forever realm's: Tactical Mastery's and Improved Tactical Mastery's amounts
            if (env.settings.forever)
            {
                import dmangos.world.spells.foreverrules : foreverRageKept;

                kept = foreverRageKept(me.state.auras.list, env.clientData);
            }
        // 2.4.3: Tactical Mastery and Stance Mastery are passives of no script: the first effects of every warrior
        // spell known of their icon (139), together (CMaNGOS-tbc `HandleAuraModShapeshift`)
        static if (isTbc)
        {
            enum uint warriorFamily = 4, masteryIcon = 139;
            foreach (id; me.state.spells)
                if (const known = env.worldData.spells.spell(id))
                    if (known.casting.spellFamilyName == warriorFamily && known.casting.spellIconId == masteryIcon)
                        kept += known.simpleValue(0) * 10;
        }
        const rage = cast(int) me.state.values.power(Power.rage);
        if (rage > kept)
            me.state.modifyPower(Power.rage, kept - rage);
    }
}

/**
 * The auras whose tooltip gives a share of the caster's whole health or mana where their data has an amount: the
 * Pilgrim's Bounty's foods, "Restores 4% of your health and mana every sec" (a regeneration's amount is for five), and
 * from 2.4.3 on Flee, "damage equal to 60% of your maximum health and drains 60% of your maximum mana over 10 seconds"
 * (five ticks).
 */
private void poolShares(const(SpellInfo)* spell, uint health, uint mana, ref int[3] values) pure nothrow @nogc @safe
{
    enum uint flee = 5024, bountifulFood = 66_478, bountifulDrink = 66_041;
    enum foodPercent = 4 * 5, fleePercent = 60 / 5;

    if (spell.id == flee)
    {
        values[1] = cast(int)(health * fleePercent / 100);
        values[2] = cast(int)(mana * fleePercent / 100);
    }
    else if (spell.id == bountifulFood || (spell.id >= 65_418 && spell.id <= 65_422))
        values[0] = cast(int)(health * foodPercent / 100);
    else if (spell.id == bountifulDrink)
        values[0] = cast(int)(mana * foodPercent / 100);
}

unittest
{
    static int[3] shares(uint id)
    {
        SpellInfo spell;
        spell.id = id;
        int[3] values = [1, 1, 1];
        poolShares(&spell, 20_000, 10_000, values);
        return values;
    }

    assert(shares(5024) == [1, 2400, 1200]); // Flee: 12% of each a tick
    assert(shares(65_420) == [4000, 1, 1]); // 4% a second for five seconds
    assert(shares(66_041) == [2000, 1, 1]);
    assert(shares(1459) == [1, 1, 1]);
}
