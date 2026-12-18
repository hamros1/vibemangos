/**
 * 3.3.5a's class rules where 2.4.3's no longer hold (docs/wotlk-survey/class-spells-audit-2026-12-10.md, C3), mixed
 * into `dmangos.world.spells.classspells.ClassRules`. Their tooltips:
 * $(UL
 * $(LI Replenishment (57669): "Replenishes $s1% of maximum mana per 5 sec": 1%, its amount none in Spell.dbc; "up
 *   to 10 party or raid members" (its givers' tooltips), those of the least mana (patch 3.0.2's notes).)
 * $(LI Judgements of the Wise: "Your damaging Judgement spells have a $h% chance to grant the Replenishment effect
 *   ... and to immediately grant you $31930s1% of your base mana".)
 * $(LI Vampiric Touch: "causes up to 10 party or raid members to gain 1% of their maximum mana per 5 sec when you
 *   deal damage from Mind Blast".)
 * $(LI Improved Soul Leech: "Your Soul Leech effect also restores mana to you and your summoned demon equal to $s1%
 *   of maximum mana, and has a $s2% chance to grant" Replenishment.)
 * $(LI Improved Leader of the Pack: "affected targets ... heal themselves for $s1% of their total health when they
 *   critically hit with a melee or ranged attack. The healing effect cannot occur more than once every 6 sec. In
 *   addition, you gain $s2% of your maximum mana when you benefit from this heal" (3.3.5a's Leader of the Pack
 *   procs by its dummy, not 2.4.3's Dummy Trigger).)
 * $(LI Seal of Vengeance and of Corruption: "causing attacks to apply Holy Vengeance [Blood Corruption], which
 *   deals ${(0.013*$SPH+0.025*$AP)*5} additional Holy damage over $31803d ... Once stacked to $31803u times, each of
 *   the Paladin's attacks also deals $42463s1% weapon damage as additional Holy damage": each attack.)
 * $(LI Seal of Righteousness: "granting each melee attack ${$MWS*(0.022*$AP+0.044*$SPH)} additional Holy damage".)
 * $(LI Seal of Blood and of the Martyr: "All melee attacks deal ${0.48*$mw} to ${0.48*$MW} additional Holy damage,
 *   but the Paladin loses health equal to $s2% of the total damage inflicted": the swing's 48% the estimate of it.)
 * $(LI Kill Command: "increasing your pet's damage done from special attacks by ${$34027M1*3}% ... Each special
 *   attack done by the pet reduces the damage bonus by $34027s1%": three charges of 58914 on the pet
 *   (`killCommandFactor`), shown as its charges.))
 * Its names resolve where it is mixed in.
 */
module dmangos.world.spells.wotlkclassrules;

import dmangos.world.combat.unit : UnitRef;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.caster : Caster;

/**
 * Fire and Brimstone: "Increases the damage done by your Incinerate and Chaos Bolt spells to targets afflicted by your
 * Immolate by $s1%" (its tooltip): its factor on `caster`'s `spell` at `victim` (1: none).
 */
float fireAndBrimstoneFactor(ref Caster caster, const(SpellInfo)* spell, UnitRef victim)
{
    import dmangos.world.spells.classspells : ofFamily, SpellFamily;

    enum ulong incinerateOrChaosBolt = 0x40_0000_0000 | 0x2_0000_0000_0000, immolate = 0x4;
    static immutable uint[] ranks = [47_266, 47_267, 47_268, 47_269, 47_270];
    auto p = caster.character;
    const victimAuras = victim ? victim.auraSet : null;
    if (p is null || victimAuras is null || !ofFamily(spell, SpellFamily.warlock, incinerateOrChaosBolt))
        return 1;
    int percent;
    foreach (aura; p.state.auras.list)
        foreach (rank; ranks)
            if (aura.spell.id == rank)
                percent = aura.amount[0];
    if (!percent)
        return 1;
    foreach (aura; victimAuras.list)
        if (aura.caster == caster.guid && ofFamily(aura.spell, SpellFamily.warlock, immolate))
            return 1 + percent / 100.0f;
    return 1;
}

/// Kill Command's (58914) on a pet striking with its special attack: its factor on the blow, a charge spent (the
/// charges the client shows).
float killCommandFactor(ref Caster caster)
{
    import dmangos.world.combat.unit : UnitKind;

    enum uint petBonus = 58_914;
    enum perStack = 20; // $34027s1 (Spell.dbc)
    if (caster.unit.kind != UnitKind.creature)
        return 1;
    auto creature = caster.unit.creature;
    auto bonus = creature.auras.find(petBonus);
    if (bonus is null)
        return 1;
    const left = bonus.charges ? bonus.charges : 1;
    const factor = 1 + perStack * cast(int) left / 100.0f;
    if (left > 1)
    {
        bonus.charges = cast(typeof(bonus.charges))(left - 1);
        creature.auras.showCharges(bonus, creature.values);
    }
    else
        creature.loseAura(bonus);
    return factor;
}

/// A shield `aura` on `shielded` went, spent or dispelled: Rapture's mana, by its priest while here (a Power Word:
/// Shield's: the priest's family's 0x1 on an absorb); Shattered Barrier's freeze, by its mage (an Ice Barrier's).
void shieldGone(M, U, A)(M map, U shielded, const A aura)
{
    import dmangos.world.combat.unit : UnitKind;
    import dmangos.world.spells.auras : AuraType;

    enum uint priest = 6, mage = 3;
    enum ulong iceBarrier = 0x1_0000_0000;
    const family = aura.spell.casting.spellFamilyName, flags = aura.spell.casting.spellFamilyFlags;
    const shield = (family == priest && (flags & 0x1)) || (family == mage && (flags & iceBarrier));
    if (!aura.has(AuraType.schoolAbsorb) || !shield)
        return;
    auto caster = map.unit(aura.caster);
    if (!caster || caster.kind != UnitKind.player || caster.session.state is null)
        return;
    if (family == priest)
        caster.session.classRules.rapture(shielded);
    else
        caster.session.classRules.shatteredBarrier();
}

/// A shaman's Flame Shock `aura` dispelled from its target: Lava Flows' haste, its caster here.
void flameShockDispelled(M, A)(M map, const A aura)
{
    import dmangos.world.combat.unit : UnitKind;

    enum uint shaman = 11;
    enum ulong flameShock = 0x1000_0000;
    if (aura.spell.casting.spellFamilyName != shaman || !(aura.spell.casting.spellFamilyFlags & flameShock))
        return;
    auto caster = map.unit(aura.caster);
    if (caster && caster.kind == UnitKind.player && caster.session.state !is null)
        caster.session.classRules.lavaFlows();
}

/**
 * The auras 3.3.5a's talents give the pet, which their tooltips name and no data links (`spell_pet_aura` has none of
 * them): Demonic Pact's 53646 ("This effect has a $53646s2 sec cooldown"), Ferocious Inspiration's area aura
 * ("increased by $75593s1% within $75593a1 yards of your pet", by rank 75593, 75446, 75447), Kindred Spirits' damage
 * and the speed it shares with the hunter (57447 and 57485 at rank 1 up to 57458 and 57475), Invigoration's 53397
 * (`petAuraProc`), Animal Handler's "Increases your pet's attack power by $s2%" (68361, by the rank's amount:
 * `petauras`).
 */
const(uint)[] talentPetAuras(uint talent) pure nothrow @safe
{
    static immutable uint[3][] table = [
        [47_236, 53_646, 0], [47_237, 53_646, 0], [47_238, 53_646, 0], [47_239, 53_646, 0], [47_240, 53_646, 0],
        [34_455, 75_593, 0], [34_459, 75_446, 0], [34_460, 75_447, 0],
        [56_314, 57_447, 57_485], [56_315, 57_452, 57_484], [56_316, 57_453, 57_483], [56_317, 57_457, 57_482],
        [56_318, 57_458, 57_475], [53_252, 53_397, 0], [53_253, 53_397, 0], [34_453, 68_361, 0], [34_454, 68_361, 0],
    ];
    foreach (ref row; table)
        if (row[0] == talent)
            return row[2] ? row[1 .. 3] : row[1 .. 2];
    return null;
}

/// Mark of Blood: "Whenever the marked enemy deals damage to a target, that target is healed for $49005s2% of its
/// maximum health. Lasts for $49005d or up to $49005n hits" (its tooltip): `attacker`'s `damage` to `victim`, under a
/// mark, heals it (61607, by the mark's death knight while here) and spends a hit of it.
void markOfBlood(U)(U attacker, U victim, uint damage)
{
    import dmangos.world.combat.unit : UnitKind;
    import dmangos.world.spells.auraapplication : loseAuraOf;

    enum uint mark = 49_005;
    auto set = attacker.auraSet;
    if (!damage || set is null || !victim || !victim.alive || attacker == victim)
        return;
    foreach (aura; set.list)
        if (aura.spell.id == mark)
        {
            auto knight = attacker.map.unit(aura.caster);
            if (knight && knight.kind == UnitKind.player && knight.session.state !is null)
                knight.session.classRules.markOfBloodHeal(victim);
            if (aura.charges && --aura.charges == 0)
                loseAuraOf(attacker.map, attacker, aura);
            return;
        }
}

/// Grace's (`SPELL_AURA_MOD_HEALING_RECEIVED`, 283: "increasing all healing received from the Priest by $47930s2%",
/// three stacks at most): `value` healed on `target` by `caster`, with what its auras of that caster's add.
int healingFromCaster(U)(U target, ulong caster, int value)
{
    import dmangos.world.spells.auras : AuraType;

    auto set = target.auraSet;
    if (set is null)
        return value;
    float factor = 1;
    foreach (aura; set.list)
        if (aura.caster == caster)
            foreach (k; 0 .. 3)
                if ((aura.effects & (1 << k)) && aura.type(k) == AuraType.modHealingFromCaster)
                    factor *= (100 + aura.amount[k] * cast(int)(aura.stacks ? aura.stacks : 1)) / 100.0f;
    return cast(int)(value * factor);
}

/// ditto
mixin template WotlkClassRules()
{
    import std.random : uniform01;
    import dmangos.cluster.protocol : RemoteSpellBenefit;
    import dmangos.world.spells.wotlkclassprocs;
    import dmangos.world.spells.wotlklanded : escapeArtist, guardedOtherwise;
    import dmangos.world.spells.wotlkmarks : auraTalents, demonicCircleNear, layOnHandsRefused;
    import dmangos.world.spells.auraapplication : loseAuraOf;
    import dmangos.world.spells.ids : ImplicitTarget;

    private MonoTime packHealReady; /// Improved Leader of the Pack's heal: once in 6 seconds
    private MonoTime honorReady; /// Honor Among Thieves' combo point: once a second
    private MonoTime sacredShieldReady; /// Sacred Shield's absorb on this player: once in 6 seconds
    private MonoTime raptureReady; /// Rapture: "once every $63853d"
    private MonoTime[2] eclipseReady; /// Eclipse's Solar, Lunar: "each has a separate $s1 sec cooldown"
    private Standing standing; /// Sniper Training's "while standing still"
    private MonoTime pactReady; /// Demonic Pact: "This effect has a $53646s2 sec cooldown"
    private long stormDealt; /// Divine Storm's damage of the cast under way (`divineStormHeal`)
    private MonoTime chimeraDisarmReady; /// Chimera Shot's Scorpid disarm: "cannot occur more than once per 1 minute"

    /**
     * Replenishment (57669) from this player: the 10 members of its group or raid here (itself among them) with the
     * least of their mana, each 1% of its maximum mana in 5 seconds (a fifth of that each second's tick).
     */
    package(dmangos.world) void replenish()
    {
        import std.algorithm.sorting : sort;
        import dmangos.world.core.defines : Power;
        import dmangos.world.spells.auras : makeAura;
        import dmangos.world.spells.casting : duration;

        enum uint replenishment = 57_669;
        enum most = 10;
        const spell = env.worldData.spells.spell(replenishment);
        if (spell is null)
            return;
        ulong[] guids = [me.state.guid];
        if (auto group = groups.of(me.state.guid))
            foreach (ref slot; group.members)
                if (slot.guid != me.state.guid)
                    guids ~= slot.guid;
        struct Member { ulong guid; float share; uint maxMana; }
        Member[] members;
        foreach (guid; guids)
            if (auto who = me.map.find(guid))
                if (who.state !is null && who.state.alive)
                    if (const maxMana = who.state.values.maxPower(Power.mana))
                        members ~= Member(guid, who.state.values.power(Power.mana) / cast(float) maxMana, maxMana);
        members.sort!((a, b) => a.share < b.share);
        const ms = duration(*spell, env.clientData, me.state.level);
        foreach (m; members[0 .. members.length < most ? $ : most])
            if (auto unit = me.map.unit(m.guid))
                if (unit.session !is null)
                    unit.session.auras.add(makeAura(spell, me.state.guid, me.state.level, ms, Yes.positive,
                        [cast(int)(m.maxMana / 500), 0, 0]));
    }

    /// What this player's ward makes of `spell`, which hit it: an absorb where it negates it (`negatesSpell`), a
    /// reflect where it sends it back (`reflectsSpell`; not a spell `sendingBack` already), else a hit.
    package(dmangos.world) auto wardedMiss(const(SpellInfo)* spell, bool sendingBack)
    {
        import dmangos.world.spells.casting : SpellMissInfo;

        return negatesSpell(spell) ? SpellMissInfo.absorb
            : !sendingBack && reflectsSpell(spell) ? SpellMissInfo.reflect : SpellMissInfo.none;
    }

    /**
     * A Forever realm's Frost Warding: "gives your Frost Ward a $s2% chance to negate the warded damage spell" (its
     * dummy effect's value, 10 or 20): whether `spell`, a Frost damage spell at this player under Frost Ward, is
     * negated whole (`SpellMissInfo.absorb`), where 1.12's talent reflected it (`wardTalentChance`).
     */
    private bool negatesSpell(const(SpellInfo)* spell)
    {
        import std.random : uniform01;
        import dmangos.world.spells.casting : effectValue;

        enum uint frost = 4;
        if (!env.settings.forever || spell.casting.school != frost || !spell.hasEffect(SpellEffect.schoolDamage))
            return false;
        bool warded;
        foreach (aura; me.state.auras.list)
            foreach (k; 0 .. 3)
                warded |= (aura.effects & (1 << k)) && aura.type(k) == AuraType.reflectSpellsSchool
                    && (aura.misc(k) & (1 << frost)) && ofFamily(aura.spell, SpellFamily.mage, 0x100);
        int chance;
        if (warded)
            foreach (id; [11_189u, 28_332])
                if (me.state.knowsSpell(id))
                    if (const talent = env.worldData.spells.spell(id))
                        foreach (i; 0 .. 3)
                            if (talent.effect[i] == SpellEffect.dummy)
                                chance = effectValue(*talent, i, me.state.level, 0);
        return chance > 0 && uniform01(me.map.random) * 100 < chance;
    }

    /**
     * 3.3.5a's Molten Shields: "Causes your Fire Ward and Frost Ward spells to have a $s1% chance to reflect the warded
     * spell" (its first effect's, no dummy): the chance on `ward`. (Its Frost Warding negates the spell: no reflect.)
     */
    private int moltenShieldsChance(const(SpellInfo)* ward)
    {
        import dmangos.world.spells.casting : effectValue;

        int chance;
        if (ofFamily(ward, SpellFamily.mage, 0x8 | 0x100))
            foreach (id; [11_094u, 13_043])
                if (me.state.knowsSpell(id))
                    if (const talent = env.worldData.spells.spell(id))
                        chance = effectValue(*talent, 0, me.state.level, 0);
        return chance;
    }

    /// A dummy aura of this player's procced (`ClassRules.dummyProc`): 3.3.5a's own; true if it was one.
    private bool wotlkDummyProc(Aura aura, size_t i, const ref ProcHit hit, UnitRef other, ref Procs.ProcCast[] casts)
    {
        import dmangos.world.creatures.petrules : runeWeaponCopies;
        import dmangos.world.spells.procs : ProcEx;

        const id = aura.spell.id;
        switch (id)
        {
        case 31_876, 31_877, 31_878: // Judgements of the Wise
            enum uint wiseMana = 31_930;
            enum ulong judgement = 0x80_0000;
            if (hit.spell is null || !ofFamily(hit.spell, SpellFamily.paladin, judgement) || !hit.damage)
                return false;
            replenish();
            if (const mana = env.worldData.spells.spell(wiseMana))
                casts ~= Procs.ProcCast(wiseMana, me.state.guid,
                    CustomValues.first(cast(int)(me.state.stats.baseMana * mana.simpleValue(0) / 100)));
            return true;
        case 49_028: // Dancing Rune Weapon
            return i == 1 && runeWeaponCopies(character, hit.spell, other);
        case 56_218: // Glyph of Corruption: "a 4% chance to cause you to enter a Shadow Trance state"
            enum uint shadowTrance = 17_941;
            casts ~= Procs.ProcCast(shadowTrance, me.state.guid);
            return true;
        case 24_932: // Leader of the Pack: Improved Leader of the Pack's heal, by the druid's talent
            if (i != 1 || !(hit.procEx & ProcEx.criticalHit) || env.now() < packHealReady)
                return false;
            return leaderOfThePackHeal(aura, casts);
        case 15_286: // Vampiric Embrace: "healed for $15286s1% and other party members to be healed for $/5;15286s1% of
            return vampiricEmbrace(aura, hit); // any single-target Shadow spell damage you deal"
        case 47_509, 47_511, 47_515: // Divine Aegis: "Critical heals create a protective shield on the target,
            enum uint aegis = 47_753;    // absorbing $s1% of the amount healed"
            if (!(hit.procEx & ProcEx.criticalHit) || !hit.damage || !other)
                return false;
            casts ~= Procs.ProcCast(aegis, other.combatGuid,
                CustomValues.first(velensShare(character, hit.damage * aura.amount[0] / 100)));
            return true;
        case 49_015, 50_154, 55_136: // Vendetta: "Heals you for up to $s1% of your maximum health whenever you kill a
            enum uint vendettaHeal = 50_181; // target that yields experience or honor" (its proc: such a kill)
            casts ~= Procs.ProcCast(vendettaHeal, me.state.guid,
                CustomValues.first(cast(int)(me.state.values.maxHealth * aura.amount[0] / 100)));
            return true;
        case 48_979, 49_483: // Butchery: "Whenever you kill an enemy that grants experience or honor, you generate up
            enum uint butcheryPower = 50_163; // to 10 runic power" (its first effect's, runic power in tenths)
            if (i != 0)
                return false;
            casts ~= Procs.ProcCast(butcheryPower, me.state.guid, CustomValues.first(aura.amount[0]));
            return true;
        case 49_018, 49_529, 49_530: // Sudden Doom: "Your Blood Strikes and Heart Strikes have a $h% chance to launch a
            return suddenDoom(hit, other, casts); // free Death Coil at your target"
        case 48_516, 48_521, 48_525: // Eclipse
            return i == 0 && eclipse(aura, hit); // (its two dummies: one proc)
        case 48_496, 48_499, 48_500: // Living Seed: "When you critically heal your target with Swiftmend, Regrowth,
        {                            // Nourish or Healing Touch ... plant a Living Seed on the target for $s1% of the
                                     // amount healed" (its dummy names no class mask: the four by their flags)
            enum uint seed = 48_504;
            enum ulong healingTouch = 0x20, regrowth = 0x40, swiftmend = 0x2_0000_0000, nourish = 0x200_0000_0000_0000;
            if (!(hit.procEx & ProcEx.criticalHit) || !hit.damage || !other || hit.spell is null
                    || !ofFamily(hit.spell, SpellFamily.druid, healingTouch | regrowth | swiftmend | nourish))
                return false;
            casts ~= Procs.ProcCast(seed, other.combatGuid, CustomValues.first(cast(int)(hit.damage * aura.amount[0] / 100)));
            return true;
        }
        case 48_504: // its bloom: the seed's amount healed (48503)
            casts ~= Procs.ProcCast(48_503, me.state.guid, CustomValues.first(aura.amount[0]));
            return true;
        case 53_380, 53_381, 53_382: // Righteous Vengeance: "When your Judgement, Crusader Strike and Divine Storm
        {                            // spells deal a critical strike, your target will take $s1% additional damage
            enum ulong judgement = 0x80_0000;   // over $61840d" (its 61840: the share split among its ticks)
            enum ulong crusaderStrike = 0x8000_0000_0000, divineStorm = 0x2_0000_0000_0000;
            enum uint vengeance = 61_840;
            if (!(hit.procEx & ProcEx.criticalHit) || !hit.damage || !other || hit.spell is null
                    || !ofFamily(hit.spell, SpellFamily.paladin, judgement | crusaderStrike | divineStorm))
                return false;
            const ticks = ticksOf(vengeance);
            casts ~= Procs.ProcCast(vengeance, other.combatGuid,
                CustomValues.first(cast(int)(hit.damage * aura.amount[0] / 100 / ticks)));
            return true;
        }
        case 58_872, 58_874: // Damage Shield: "Whenever you take damage from or block a melee attack you cause damage
            enum uint shieldStrike = 59_653; // equal to $s1% of your block value"
            if (!other || other.combatGuid == me.state.guid || !me.state.chances.shieldBlock)
                return false;
            casts ~= Procs.ProcCast(shieldStrike, other.combatGuid,
                CustomValues.first(cast(int)(me.state.chances.shieldBlock * aura.amount[0] / 100)));
            return true;
        case 12_311, 12_958: // Gag Order: "Gives your Shield Bash and Heroic Throw abilities a $h% chance to silence the
        {                    // target for $18498d" (its dummy's trigger)
            enum ulong shieldBash = 0x800, heroicThrow = 0x1_0000_0000;
            if (i != 0 || !other || hit.spell is null || !ofFamily(hit.spell, SpellFamily.warrior, shieldBash | heroicThrow))
                return false;
            casts ~= Procs.ProcCast(aura.spell.triggerSpell[0], other.combatGuid);
            return true;
        }
        case 53_601: // Sacred Shield: "Each time the target takes damage they gain a Sacred Shield ... They cannot gain
            return sacredShield(aura, casts); // this effect more than once every $s2 sec"
        case 20_911, 25_899: // Blessing of Sanctuary: "the target will gain $57319s1% of maximum displayed mana"
            enum uint sanctuaryMana = 57_319;
            if (!(hit.procEx & (ProcEx.block | ProcEx.parry | ProcEx.dodge)))
                return false;
            casts ~= Procs.ProcCast(sanctuaryMana, me.state.guid);
            return true;
        case 31_801, 53_736, 31_892, 53_720, 20_154, 21_084: // the seals of Vengeance, Corruption, Blood, the Martyr,
                                                             // Righteousness
            return i == 0 && other && other.alive && sealStrike(aura, hit, other, casts);
        default:
            return wotlkTalentDummyProc(aura, i, hit, other, casts);
        }
    }

    /// `wotlkDummyProc`'s hunter, rogue and mage talents (Misdirection, Hunting Party, Cut to the Chase, Deadly Brew,
    /// Burnout); true if it was one of theirs.
    private bool wotlkTalentDummyProc(Aura aura, size_t i, const ref ProcHit hit, UnitRef other,
        ref Procs.ProcCast[] casts)
    {
        import dmangos.world.spells.procs : ProcEx;

        switch (aura.spell.id)
        {
        case 34_477, 57_934: // Misdirection, Tricks of the Trade: "your next damaging attack and all actions taken for
        {                    // $35079d afterwards" (Tricks: $57933d, "all damage caused by the target is increased by
            enum uint misdirected = 35_079, tricked = 59_628, tricksBonus = 57_933; // $57933s1%"): the follow-up
            if (!hit.damage)                         // on this player (`SpellEffects.threatRedirect` reads it), this
                return false;                        // aura's one charge spent
            float share;
            const ally = effects.threatRedirect(share);
            casts ~= Procs.ProcCast(aura.spell.id == 34_477 ? misdirected : tricked, me.state.guid);
            if (aura.spell.id == 57_934 && ally)
                casts ~= Procs.ProcCast(tricksBonus, ally);
            return true;
        }
        case 53_290, 53_291, 53_292: // Hunting Party: "your Arcane Shot, Explosive Shot and Steady Shot critical strikes
        {                            // have a $h% chance to grant up to 10 party or raid members mana regeneration
            enum ulong arcaneShot = 0x800, steadyShot = 0x1_0000_0000, explosiveShot = 0x8000_0000_0000_0000;
            enum uint explosiveBlast = 0x200; // (its strikes', 53352: the third word)    // ..." (Replenishment)
            if (i != 0 || !(hit.procEx & ProcEx.criticalHit) || hit.spell is null
                    || hit.spell.casting.spellFamilyName != SpellFamily.hunter
                    || (!ofFamily(hit.spell, SpellFamily.hunter, arcaneShot | steadyShot | explosiveShot)
                        && !(hit.spell.casting.spellFamilyFlags3 & explosiveBlast)))
                return false;
            replenish();
            return true;
        }
        case 51_664, 51_665, 51_667, 51_668, 51_669: // Cut to the Chase: "Your Eviscerate and Envenom abilities have a
        {                                            // $h% chance to refresh your Slice and Dice duration to its 5
            import dmangos.world.spells.modifiers : SpellModOp; // combo point maximum"

            enum ulong eviscerate = 0x2_0000, envenom = 0x8_0000_0000, sliceAndDice = 0x4_0000;
            if (i != 0 || hit.spell is null || !ofFamily(hit.spell, SpellFamily.rogue, eviscerate | envenom))
                return false;
            foreach (slice; me.state.auras.list)
                if (slice.caster == me.state.guid && ofFamily(slice.spell, SpellFamily.rogue, sliceAndDice))
                    if (const entry = env.clientData.spellDurations.lookup(slice.spell.casting.durationIndex))
                    {
                        slice.duration = slice.maxDuration
                            = spells.spellMod(SpellModOp.duration, slice.spell, entry.maximum);
                        me.state.auras.writeSlot(slice, me.state.values);
                        break;
                    }
            return true;
        }
        case 51_625, 51_626: // Deadly Brew: "When you apply Instant, Wound or Mind-Numbing poison to a target, you have
        {                    // a $h% chance to apply Crippling poison" (3409, the poison's own)
            import dmangos.world.spells : familyFlagsMeet;
            import dmangos.world.spells.procs : affectMask3Of, affectMaskOf;

            enum uint crippling = 3409;
            if (i != 0 || !other || hit.spell is null || hit.spell.casting.spellFamilyName != SpellFamily.rogue
                    || !familyFlagsMeet(hit.spell.casting, affectMaskOf(aura.spell, 0), affectMask3Of(aura.spell, 0)))
                return false;
            casts ~= Procs.ProcCast(crippling, other.combatGuid);
            return true;
        }
        case 44_449, 44_469, 44_470, 44_471, 44_472: // Burnout: "your non-periodic spell criticals cost an additional
        {                                            // $s2% of the spell's cost"
            import dmangos.world.core.defines : Power;

            enum uint powerMana = 0;
            import std.algorithm.searching : canFind;

            if (i != 1 || !(hit.procEx & ProcEx.criticalHit) || hit.spell is null
                    || hit.spell.casting.powerType != powerMana // (a direct effect's crit: not a tick's)
                    || !hit.spell.effect[].canFind!(e => e == SpellEffect.schoolDamage || e == SpellEffect.heal))
                return false;
            const extra = spells.costOf(*hit.spell) * aura.amount[1] / 100;
            if (extra > 0)
                me.state.modifyPower(Power.mana, -extra);
            return true;
        }
        default:
            return classDummyProc(aura);
        }
    }

    /// Sacred Shield's absorb (58597) on this player, by its paladin while it is here (its spell power the
    /// paladin's), at most once in 6 seconds ($53601s2; `sacredShieldWait`).
    private bool sacredShield(Aura aura, ref Procs.ProcCast[] casts)
    {
        import core.time : seconds;

        enum uint absorb = 58_597;
        if (env.now() < sacredShieldReady)
            return false;
        auto paladin = me.map.unit(aura.caster);
        sacredShieldReady = env.now() + sacredShieldWait(paladin.kind == UnitKind.player ? paladin.session : null).seconds;
        if (paladin && paladin.kind == UnitKind.player && paladin.session.state !is null)
            paladin.session.classRules.castCustom(absorb, me.state.guid);
        else
            casts ~= Procs.ProcCast(absorb, me.state.guid);
        return true;
    }

    /**
     * Beacon of Light (53563): "Any heals you cast on party or raid members will also heal the Beacon for $s1% of the
     * amount healed", those "within a 60 yard radius" of it: this paladin's heal of `amount` on `target` (not the
     * Beacon itself) heals the member of its group or raid holding its Beacon as much again (53652). A critical
     * one spends a stack of Tidal Force (`tidalForceSpent`).
     */
    package(dmangos.world) void healDone(const(SpellInfo)* spell, UnitRef target, uint amount, bool crit)
    {
        if (crit)
            tidalForceSpent(spell);
        glyphHealed(character, spell, target, amount);
        infusedFlash(character, spell, target, amount);
        if (crit && amount && target)
        {
            sheathOfLight(target, amount);
            ancestralAwakening(spell, amount);
            improvedWaterShield(spell);
        }
        enum uint beacon = 53_563, beaconHealing = 53_652;
        enum float reach = 60;
        if (!amount || !target || spell.id == beaconHealing || !me.state.knowsSpell(beacon))
            return;
        auto group = groups.of(me.state.guid);
        ulong[] guids = [me.state.guid];
        if (group)
            foreach (ref slot; group.members)
                if (slot.guid != me.state.guid)
                    guids ~= slot.guid;
        foreach (guid; guids)
            if (auto who = me.map.find(guid))
                if (who.state !is null && who.state.alive)
                    foreach (held; who.state.auras.list)
                        if (held.spell.id == beacon && held.caster == me.state.guid)
                        {
                            if (guid != target.combatGuid
                                    && who.state.position.distanceSq(target.position) <= reach * reach)
                                castCustom(beaconHealing, guid, CustomValues.first(cast(int) amount));
                            return;
                        }
    }

    /// Vampiric Embrace's heals of this priest's shadow `hit` at one target (`wotlkDummyProc`): 15290's, its party's
    /// a fifth of its own.
    private bool vampiricEmbrace(Aura aura, const ref ProcHit hit)
    {
        import std.algorithm.searching : canFind;

        enum uint embraceHeal = 15_290, shadow = 5;
        if (hit.spell is null || !hit.damage || hit.spell.casting.school != shadow
                || !hit.spell.implicitTargetA[].canFind(ImplicitTarget.enemy))
            return false;
        const own = cast(int)(hit.damage * aura.amount[0] / 100);
        castCustom(embraceHeal, me.state.guid, CustomValues([own / 5, own, 0], 0b11));
        return true;
    }

    /**
     * Rapture: "When your Power Word: Shield is completely absorbed or dispelled you are instantly energized with
     * 2.5% [2, 1.5 by rank] of your total mana, and you have a $s2% chance to energize your shielded target with $s1%
     * total mana, $/10;63653s1 rage, $63655s1 energy or $/10;63652s1 runic power. This effect can only occur once every
     * $63853d" (its tooltip): this priest's shield on `shielded` went.
     */
    package(dmangos.world) void rapture(UnitRef shielded)
    {
        import core.time : seconds;
        import dmangos.world.core.defines : Power, runicPower;

        enum uint ownMana = 47_755, mana = 63_654, rage = 63_653, energy = 63_655, runic = 63_652;
        static immutable uint[2][] ranks = [[47_537, 25], [47_536, 20], [47_535, 15]]; // tenths of a percent
        if (env.now() < raptureReady)
            return;
        foreach (ref r; ranks)
            if (auto talent = me.state.auras.find(r[0]))
            {
                raptureReady = env.now() + 12.seconds;
                castCustom(ownMana, me.state.guid,
                    CustomValues.first(cast(int)(me.state.values.maxPower(Power.mana) * r[1] / 1000)));
                if (!shielded || shielded.kind != UnitKind.player || shielded.session.state is null
                        || uniform01(me.map.random) * 100 >= talent.amount[1])
                    return;
                const type = cast(ubyte) shielded.session.state.powerType;
                if (type == Power.mana)
                    castCustom(mana, shielded.combatGuid, CustomValues.first(cast(int)(
                        shielded.session.state.values.maxPower(Power.mana) * talent.amount[0] / 100)));
                else if (type == Power.rage || type == Power.energy || type == runicPower)
                    castCustom(type == Power.rage ? rage : type == Power.energy ? energy : runic, shielded.combatGuid);
                return;
            }
    }

    /**
     * Ancestral Awakening: "When you critically heal with your Healing Wave, Lesser Healing Wave or Riptide you summon
     * an Ancestral spirit to aid you, instantly healing the lowest percentage health friendly party or raid target
     * within 40 yards for $s1% of the amount healed" (its tooltip): 52752 for that share of `amount`.
     */
    private void ancestralAwakening(const(SpellInfo)* spell, uint amount)
    {
        enum ulong healingWaves = 0x40 | 0x80;
        enum uint riptide = 0x10, spiritHeal = 52_752;
        enum float reach = 40;
        static immutable uint[] ranks = [51_556, 51_557, 51_558];
        if (!ofFamily(spell, SpellFamily.shaman, healingWaves)
                && !(ofFamily(spell, SpellFamily.shaman) && (spell.casting.spellFamilyFlags3 & riptide)))
            return;
        Aura talent;
        foreach (rank; ranks)
            if ((talent = me.state.auras.find(rank)) !is null)
                break;
        if (talent is null)
            return;
        ulong[] guids = [me.state.guid];
        if (auto group = groups.of(me.state.guid))
            foreach (ref slot; group.members)
                if (slot.guid != me.state.guid)
                    guids ~= slot.guid;
        UnitRef lowest;
        float share = 2;
        foreach (guid; guids)
            if (auto who = me.map.unit(guid))
                if (who.alive && who.fields.maxHealth && who.position.distanceSq(me.state.position) <= reach * reach)
                {
                    const left = float(who.fields.health) / who.fields.maxHealth;
                    if (left < share)
                    {
                        share = left;
                        lowest = who;
                    }
                }
        if (lowest)
            castCustom(spiritHeal, lowest.combatGuid, CustomValues.first(cast(int)(amount * talent.amount[0] / 100)));
    }

    /**
     * Improved Water Shield: "You have a $s1% chance to instantly gain mana as if you consumed a Water Shield Orb when
     * you gain a critical effect from your Healing Wave or Riptide spells, a ${$m1*0.6}% chance when you gain a
     * critical effect from your Lesser Healing Wave spell, and a ${$m1*0.3}% chance when you gain a critical effect
     * from your Chain Heal spell" (its tooltip): the shield's orb (its proc's spell), no charge spent.
     */
    private void improvedWaterShield(const(SpellInfo)* spell)
    {
        enum ulong healingWave = 0x40, lesserHealingWave = 0x80, chainHeal = 0x100, waterShield = 0x20_0000_0000;
        enum uint riptide = 0x10;
        static immutable uint[] ranks = [16_180, 16_196, 16_198];
        if (!ofFamily(spell, SpellFamily.shaman))
            return;
        const factor = ofFamily(spell, SpellFamily.shaman, healingWave) || (spell.casting.spellFamilyFlags3 & riptide)
            ? 1 : ofFamily(spell, SpellFamily.shaman, lesserHealingWave) ? 0.6f
            : ofFamily(spell, SpellFamily.shaman, chainHeal) ? 0.3f : 0;
        Aura talent;
        foreach (rank; ranks)
            if ((talent = me.state.auras.find(rank)) !is null)
                break;
        if (!factor || talent is null || uniform01(me.map.random) * 100 >= talent.amount[0] * factor)
            return;
        foreach (aura; me.state.auras.list)
            if (ofFamily(aura.spell, SpellFamily.shaman, waterShield) && aura.spell.triggerSpell[0])
                return cast(void) castCustom(aura.spell.triggerSpell[0], me.state.guid);
    }

    /**
     * Static Shock: "You have a $s1% chance to hit your target with a Lightning Shield orb charge when you deal damage
     * with melee attacks and abilities" (its tooltip): the shield's orb (its proc's spell) at `victim`, a charge spent.
     */
    private void staticShock(UnitRef victim, const ref ProcHit hit)
    {
        import dmangos.world.spells.ids : DamageClass;

        enum ulong lightningShield = 0x400;
        static immutable uint[] ranks = [51_525, 51_526, 51_527];
        if (!victim || !victim.alive || !hit.damage
                || (hit.spell !is null && hit.spell.casting.dmgClass != DamageClass.melee))
            return;
        Aura talent;
        foreach (rank; ranks)
            if ((talent = me.state.auras.find(rank)) !is null)
                break;
        if (talent is null || uniform01(me.map.random) * 100 >= talent.amount[0])
            return;
        foreach (aura; me.state.auras.list)
            if (ofFamily(aura.spell, SpellFamily.shaman, lightningShield) && aura.charges && aura.spell.triggerSpell[0])
            {
                castCustom(aura.spell.triggerSpell[0], victim.combatGuid);
                if (--aura.charges == 0)
                    auras.removeAura(aura);
                else
                    me.state.auras.showCharges(aura, me.state.values);
                return;
            }
    }

    private uint[ulong] hauntDealt; /// Haunt's damage, by the unit it struck (`hauntReturns`)

    /**
     * A warlock's spell `hit` dealt damage to `victim` (`wotlkVictimProcs`): Haunt's kept for its return; Siphon Life:
     * "When you deal damage with your Corruption spell, you are instantly healed for $<percent>% of the damage done"
     * (63106 for that share); Fel Synergy: "You have a $h% chance to heal your pet for $s1% of the amount of spell
     * damage done by you" (54181 at the pet) (their tooltips).
     */
    private void warlockDamageDealt(UnitRef victim, const ref ProcHit hit)
    {
        enum ulong haunt = 0x4_0000_0000_0000, corruption = 0x2;
        enum uint siphonLife = 63_108, siphonHeal = 63_106, felSynergyHeal = 54_181;
        static immutable uint[] felSynergy = [47_230, 47_231];
        if (hit.spell is null || !hit.damage || !ofFamily(hit.spell, SpellFamily.warlock))
            return;
        if (ofFamily(hit.spell, SpellFamily.warlock, haunt))
            hauntDealt[victim.combatGuid] = hit.damage;
        if (ofFamily(hit.spell, SpellFamily.warlock, corruption))
            if (auto talent = me.state.auras.find(siphonLife))
                castCustom(siphonHeal, me.state.guid, CustomValues.first(cast(int)(hit.damage * talent.amount[0] / 100
                    * (100 + glyph(character, 56_216)) / 100)));
        auto pet = pets.ownPet;
        if (pet is null || !pet.alive)
            return;
        foreach (rank; felSynergy)
            if (auto talent = me.state.auras.find(rank))
            {
                if (uniform01(me.map.random) * 100 < talent.spell.casting.procChance)
                    castCustom(felSynergyHeal, pet.guid, CustomValues.first(cast(int)(hit.damage * talent.amount[0] / 100)));
                return;
            }
    }

    /**
     * An aura of this player's on `target` ended, run out or dispelled (`ClassRules.auraLostOn`): Living Bomb: "After 12
     * sec or when the spell is dispelled, the target explodes" (its rank's explosion, its dummy's amount naming it);
     * Haunt: "When the Haunt spell ends or is dispelled, the soul returns to you, healing you for $s2% of the damage it
     * did to the target" (48210); Improved Fear: "Causes your Fear spell to inflict a Nightmare on the target when the
     * fear effect ends" (60946, 60947) (their tooltips).
     */
    private void wotlkAuraLost(UnitRef target, Aura aura)
    {
        import dmangos.world.spells.glyphs : freezingTrapBroke;

        enum ulong haunt = 0x4_0000_0000_0000, fear = 0x400_0000_0000;
        enum uint hauntHeal = 48_210;
        static immutable uint[3] livingBomb = [44_457, 55_359, 55_360], explosion = [44_461, 55_361, 55_362];
        static immutable uint[2][] improvedFear = [[53_754, 60_946], [53_759, 60_947]];
        foreach (r, rank; livingBomb)
            if (aura.spell.id == rank && target && target.alive)
                castCustom(explosion[r], target.combatGuid);
        if (ofFamily(aura.spell, SpellFamily.warlock, haunt))
        {
            const dealt = hauntDealt.get(target.combatGuid, 0);
            hauntDealt.remove(target.combatGuid);
            if (dealt && me.state.alive)
                castCustom(hauntHeal, me.state.guid, CustomValues.first(cast(int)(dealt * aura.spell.simpleValue(1) / 100)));
        }
        freezingTrapBroke(character, target, aura);
        if (target && target.alive && ofFamily(aura.spell, SpellFamily.warlock, fear))
            foreach (ref rank; improvedFear)
                if (me.state.auras.find(rank[0]) !is null)
                    return cast(void) castCustom(rank[1], target.combatGuid);
    }

    /**
     * Frozen Power: "your Frost Shock has a $s2% chance to root the target in ice for $63685d. when used on targets at or
     * further than $63685s1 yards from you" (its tooltip): 63685 on `target`.
     */
    private void frozenPower(const(SpellInfo)* spell, ulong target)
    {
        enum ulong frostShock = 0x8000_0000;
        enum uint freeze = 63_685;
        static immutable uint[] ranks = [63_373, 63_374];
        if (!ofFamily(spell, SpellFamily.shaman, frostShock))
            return;
        Aura talent;
        foreach (rank; ranks)
            if ((talent = me.state.auras.find(rank)) !is null)
                break;
        auto victim = me.map.unit(target);
        const root = env.worldData.spells.spell(freeze);
        if (talent is null || !victim || !victim.alive || root is null)
            return;
        const near = root.simpleValue(0);
        if (victim.position.distanceSq(me.state.position) >= near * near
                && uniform01(me.map.random) * 100 < talent.amount[1])
            castCustom(freeze, target);
    }

    /**
     * Lava Lash: "Damage is increased by $s2% if your off-hand weapon is enchanted with Flametongue" (its tooltip): the
     * factor on its strike, the off hand's temporary enchantment's spell being a Flametongue Weapon passive.
     */
    package(dmangos.world) float lavaLashFactor(const(SpellInfo)* spell)
    {
        import dmangos.world.character.enchantments : EnchantmentSlot;
        import dmangos.world.core.defines : equipmentSlotOffhand;

        enum uint lavaLash = 0x4, equipSpell = 3;
        enum ulong flametonguePassive = 0x20_0000;
        if (!ofFamily(spell, SpellFamily.shaman) || !(spell.casting.spellFamilyFlags3 & lavaLash))
            return 1;
        const weapon = me.state.inventory.equipped(equipmentSlotOffhand);
        const enchant = weapon is null ? null
            : env.clientData.spellItemEnchantments.lookup(weapon.enchantment(EnchantmentSlot.temporary));
        if (enchant is null || enchant.type[0] != equipSpell)
            return 1;
        const passive = env.worldData.spells.spell(enchant.arg[0]);
        return passive !is null && ofFamily(passive, SpellFamily.shaman, flametonguePassive)
            ? 1 + spell.simpleValue(1) / 100.0f : 1;
    }

    /// Lava Flows: "when your Flame Shock is dispelled your spell casting speed is increased by $51480s1% for $64694d"
    /// (its tooltip; ranks 2 and 3: 65263, 65264): the haste of this shaman's rank.
    package(dmangos.world) void lavaFlows()
    {
        static immutable uint[2][] ranks = [[51_480, 64_694], [51_481, 65_263], [51_482, 65_264]];
        foreach (ref rank; ranks)
            if (me.state.auras.find(rank[0]) !is null)
                return cast(void) castCustom(rank[1], me.state.guid);
    }

    /// Tidal Force's stack spent by a critical heal of the spells it affects (`healDone`).
    private void tidalForceSpent(const(SpellInfo)* spell)
    {
        import dmangos.world.spells : familyFlagsMeet;
        import dmangos.world.spells.procs : affectMask3Of, affectMaskOf;

        auto stacks = me.state.auras.find(55_166);
        if (stacks is null || !familyFlagsMeet(spell.casting, affectMaskOf(stacks.spell, 0), affectMask3Of(stacks.spell, 0)))
            return;
        if (stacks.stacks > 1)
        {
            --stacks.stacks;
            me.state.auras.writeSlot(stacks, me.state.values);
        }
        else
            auras.removeAura(stacks);
    }

    /// Improved Leader of the Pack's heal on this player, and its druid's mana if it is the druid.
    private bool leaderOfThePackHeal(Aura aura, ref Procs.ProcCast[] casts)
    {
        import core.time : seconds;
        import dmangos.world.core.defines : Power;

        enum uint packHeal = 34_299, packMana = 68_285;
        auto druid = me.map.unit(aura.caster);
        if (!druid || druid.kind != UnitKind.player || druid.session.state is null)
            return false;
        foreach (rank; [34_300u, 34_297])
            if (druid.session.state.knowsSpell(rank))
                if (const talent = env.worldData.spells.spell(rank))
                {
                    const health = healthOf(me.unit);
                    casts ~= Procs.ProcCast(packHeal, me.state.guid,
                        CustomValues.first(health[1] * talent.simpleValue(0) / 100));
                    if (aura.caster == me.state.guid)
                        casts ~= Procs.ProcCast(packMana, me.state.guid, CustomValues.first(cast(int)(
                            me.state.values.maxPower(Power.mana) * talent.simpleValue(1) / 100)));
                    packHealReady = env.now() + 6.seconds;
                    return true;
                }
        return false;
    }

    /// A seal's blow at `other` (`wotlkDummyProc`).
    private bool sealStrike(Aura aura, const ref ProcHit hit, UnitRef other, ref Procs.ProcCast[] casts)
    {
        enum uint vengeance = 31_801, corruption = 53_736, blood = 31_892, martyr = 53_720, righteousStrike = 25_742;
        const id = aura.spell.id;
        if (id == 20_154 || id == 21_084) // "granting each melee attack ${$MWS*(0.022*$AP+0.044*$SPH)} additional Holy
        {                                 // damage" (its strike's own amount 0)
            const speed = me.state.stats.attackTime[0] / 1000.0f;
            const damage = speed * (0.022f * me.state.stats.attackPower + 0.044f * spells.spellPower(1 << 1));
            casts ~= Procs.ProcCast(righteousStrike, other.combatGuid, CustomValues.first(cast(int) damage));
            return true;
        }
        if (id == blood || id == martyr)
        {
            enum uint bloodDamage = 31_893, martyrDamage = 53_719, bloodCost = 32_221, martyrCost = 53_718;
            enum weaponShare = 48; // "${0.48*$mw}"
            casts ~= Procs.ProcCast(id == blood ? bloodDamage : martyrDamage, other.combatGuid);
            const cost = cast(int)(hit.damage * weaponShare / 100 * aura.amount[1] / 100);
            if (cost > 0)
                casts ~= Procs.ProcCast(id == blood ? bloodCost : martyrCost, me.state.guid, CustomValues.first(cost));
            return true;
        }
        enum uint holyVengeance = 31_803, bloodCorruption = 53_742, vengeanceStrike = 42_463, corruptionStrike = 53_739;
        enum fullStacks = 5; // $31803u
        const dot = id == vengeance ? holyVengeance : bloodCorruption;
        uint stacks;
        if (auto set = aurasOf(other))
            foreach (a; set.list)
                if (a.spell.id == dot && a.caster == me.state.guid)
                    stacks = a.stacks;
        // a tick: (0.013 * holy spell power + 0.025 * attack power), its stacks each (its total five ticks')
        const tick = cast(int)(0.013f * spells.spellPower(1 << 1) + 0.025f * me.state.stats.attackPower);
        casts ~= Procs.ProcCast(dot, other.combatGuid, CustomValues.first(tick > 0 ? tick : 1));
        if (stacks >= fullStacks)
            casts ~= Procs.ProcCast(id == vengeance ? vengeanceStrike : corruptionStrike, other.combatGuid);
        return true;
    }

    /**
     * Improved Soul Leech, as Soul Leech heals (`casts` its heal's): mana to this warlock and its demon, and
     * Replenishment at its chance.
     */
    private void improvedSoulLeech(ref Procs.ProcCast[] casts)
    {
        enum uint selfMana = 59_117, demonMana = 59_118;
        foreach (rank; [54_118u, 54_117])
            if (auto talent = me.state.auras.find(rank))
            {
                casts ~= Procs.ProcCast(selfMana, me.state.guid, CustomValues.first(talent.amount[0]));
                if (auto pet = pets.ownPet)
                    casts ~= Procs.ProcCast(demonMana, pet.guid, CustomValues.first(talent.amount[0]));
                if (uniform01(me.map.random) * 100 < talent.amount[1])
                    replenish();
                return;
            }
    }

    /**
     * 3.3.5a's dummy and script effects of the warrior's (`ClassRules.dummyEffect`); true if `spell` was one:
     * $(UL
     * $(LI Slam: "Slams the opponent, causing weapon damage plus $s1": its strike (50782) for the rank's amount.)
     * $(LI Shattering Throw (64380): "causing ${$64382m1+$AP*.50} damage ... reducing the armor on the target by
     *   $64382s2% for $64382d or removing any invulnerabilities": those of mechanic 29 (Divine Shield, Ice Block,
     *   Hand of Protection) go first, then 64382 lands.)
     * $(LI Vigilance's 50725, procced on its holder struck: "each time they are hit by an attack your Taunt cooldown
     *   is refreshed".))
     */
    private bool wotlkDummyEffect(const(SpellInfo)* spell, size_t i, UnitRef target, int value)
    {
        import dmangos.world.spells.auraapplication : ofMechanic;

        enum uint slamStrike = 50_782, shatteringThrow = 64_380, shatteringBlow = 64_382, vigilanceTaunt = 50_725;
        enum uint vigilance = 50_720, invulnerability = 29;
        enum ulong slam = 0x20_0000;
        if (spell.effect[i] == SpellEffect.scriptEffect && escapeArtist(character, spell))
            return true;
        static if (isWotlk)
            if (spell.effect[i] == SpellEffect.scriptEffect && scalingMount(spell))
                return true;
        enum ulong charge = 0x1;
        if (spell.effect[i] == SpellEffect.dummy && ofFamily(spell, SpellFamily.warrior, charge)) // Charge: "generate
        {                                                                    // $/10;s2 rage" (its dummy's, in tenths)
            import dmangos.world.core.defines : Power;

            me.state.modifyPower(Power.rage, value);
            return true;
        }
        if (spell.effect[i] == SpellEffect.dummy && ofFamily(spell, SpellFamily.warrior, slam))
        {
            if (target)
                castCustom(slamStrike, target.combatGuid, CustomValues.first(value));
            return true;
        }
        if (spell.id == shatteringThrow)
        {
            if (!target)
                return true;
            Aura[] gone;
            if (auto set = aurasOf(target))
                foreach (aura; set.list)
                    if (ofMechanic(aura, invulnerability))
                        gone ~= aura;
            foreach (aura; gone)
                loseAuraOf(me.map, target, aura);
            castCustom(shatteringBlow, target.combatGuid);
            return true;
        }
        if (judge(spell, target) || readiness(spell))
            return true;
        if (fireNova(spell) || starfall(spell) || demonicEmpowerment(spell, target) || chimeraShot(spell, i, target))
            return true;
        enum uint waterElemental = 31_687, elementalTimed = 70_907, elementalForever = 70_908, eternalWater = 70_937;
        if (spell.id == waterElemental) // "Summon a Water Elemental to fight for the caster$?(s70937)[][ for $70907d]"
        {
            castCustom(me.state.auras.find(eternalWater) ? elementalForever : elementalTimed, me.state.guid);
            return true;
        }
        enum uint hungerForBlood = 51_662, hungerEnrage = 63_848;
        if (spell.id == hungerForBlood) // "Enrages you, increasing all damage caused by $63848s1%"
        {
            castCustom(hungerEnrage, me.state.guid);
            return true;
        }
        enum uint mastersCall = 53_271, freedom = 54_216, petFreedom = 62_305;
        if (spell.id == mastersCall) // "Your pet attempts to remove all root and movement impairing effects from itself
        {                            // and its target, and causes your pet and its target to be immune ... for $54216d"
            import dmangos.world.creatures.eventai : castTriggered;

            auto pet = pets.ownPet;
            if (i == 0 && pet !is null && pet.alive && pet.ai !is null)
            {
                pet.ai.castSpell(env.worldData.spells.spell(petFreedom), pet.guid, castTriggered);
                if (target && target.combatGuid != pet.guid)
                    pet.ai.castSpell(env.worldData.spells.spell(freedom), target.combatGuid, castTriggered);
            }
            return true;
        }
        if (spell.id == vigilanceTaunt)
        {
            if (auto guard = me.state.auras.find(vigilance))
            {
                auto warrior = me.map.unit(guard.caster);
                if (warrior && warrior.kind == UnitKind.player && warrior.session.state !is null)
                    warrior.session.classRules.tauntReady();
            }
            return true;
        }
        return false;
    }

    /**
     * 3.3.5a's Judgements of Light, Wisdom and Justice: "Unleashes the energy of a Seal spell to judge an enemy for
     * $20185d [its debuff] ... Refer to individual Seals for additional Judgement effect. Only one Judgement per
     * Paladin can be active at any one time" (their tooltips): the seal stays; its own judgement strikes, by the
     * seal's tooltip ("Unleashing this Seal's energy will ..."):
     * $(UL
     * $(LI Righteousness, Command: 20187's, 20467's own formula.)
     * $(LI Vengeance, Corruption: "${1+0.22*$SPH+0.14*$AP} Holy damage ... increased by 10% for each application of
     *   Holy Vengeance [Blood Corruption] on the target".)
     * $(LI Blood, the Martyr: "${0.26*$mw+0.11*$AP+0.18*$SPH} ... at the cost of health equal to 33% of the damage
     *   caused" (the weapon's 26% its effect's; the cost of its average, our estimate).)
     * $(LI Light, Wisdom, Justice: 54158's "${1+0.25*$SPH+0.16*$AP} Holy damage".))
     */
    private bool judge(const(SpellInfo)* spell, UnitRef target)
    {
        static immutable uint[2][] debuffs = [[20_271, 20_185], [53_408, 20_186], [53_407, 20_184]];
        uint debuff;
        foreach (ref d; debuffs)
            if (d[0] == spell.id)
                debuff = d[1];
        if (!debuff)
            return false;
        Aura seal;
        foreach (aura; me.state.auras.list)
            if (isSeal(aura.spell) && aura.caster == me.state.guid)
                seal = aura;
        if (!target || !target.alive || seal is null)
            return true;
        foreach (ref d; debuffs) // one Judgement of this paladin's on it
            if (auto set = aurasOf(target))
                foreach (aura; set.list)
                    if (aura.spell.id == d[1] && aura.caster == me.state.guid)
                    {
                        loseAuraOf(me.map, target, aura);
                        break;
                    }
        castCustom(debuff, target.combatGuid);
        // Heart of the Crusader: "your Judgement spells will also increase the critical strike chance of all attacks
        // made against that target by an additional $s1%" (its rank's 21183, 54498, 54499)
        static immutable uint[2][] crusader = [[20_335, 21_183], [20_336, 54_498], [20_337, 54_499]];
        foreach (ref c; crusader)
            if (me.state.auras.find(c[0]))
                castCustom(c[1], target.combatGuid);
        // Judgements of the Just: "your Judgement spells also reduce the melee attack speed of the target" (its first
        // effect is 68055's amount)
        enum uint judgementsOfTheJust = 68_055;
        if (me.state.auras.find(53_695) || me.state.auras.find(53_696))
            castCustom(judgementsOfTheJust, target.combatGuid);
        const sp = spells.spellPower(1 << 1), ap = me.state.stats.attackPower;
        uint strike = 54_158;
        int amount = cast(int)(1 + 0.25f * sp + 0.16f * ap); // (none: the strike's own formula)
        switch (seal.spell.id)
        {
        case 20_154, 21_084:
            strike = 20_187;
            amount = 0;
            break;
        case 20_375:
            strike = 20_467;
            amount = 0;
            break;
        case 31_801, 53_736:
            const dot = seal.spell.id == 31_801 ? 31_803 : 53_742;
            uint stacks;
            if (auto set = aurasOf(target))
                foreach (aura; set.list)
                    if (aura.spell.id == dot && aura.caster == me.state.guid)
                        stacks = aura.stacks;
            strike = seal.spell.id == 31_801 ? 31_804 : 53_733;
            amount = cast(int)((1 + 0.22f * sp + 0.14f * ap) * (1 + 0.1f * stacks));
            break;
        case 31_892, 53_720:
            const blood = seal.spell.id == 31_892;
            strike = blood ? 31_898 : 53_726;
            amount = cast(int)(0.11f * ap + 0.18f * sp);
            const weapon = me.state.stats.damage[0];
            const cost = cast(int)(((weapon.min + weapon.max) / 2 * 0.26f + amount) * 33 / 100);
            if (cost > 0)
                castCustom(blood ? 32_220 : 53_725, me.state.guid, CustomValues.first(cost));
            break;
        default:
            break;
        }
        castCustom(strike, target.combatGuid, amount ? CustomValues.first(amount) : CustomValues.init);
        return true;
    }

    /**
     * 3.3.5a's Judgement of Light (20185) or of Wisdom (20186) on `victim`, struck by `caster` (`ClassRules
     * .benefitsFromVictim`): "granting attacks made against the judged enemy a chance of healing the attacker for
     * $20185s1% of their maximum health", "a chance to restore $20268s1% of the attacker's base mana" (their
     * tooltips), 15 a minute by the attacker's swing (the players' measure; TrinityCore's data the same). Its share
     * goes in `casts` (`judgementBenefit` turns it into the amount); true if `aura` was one of them.
     */
    package static bool judgementDebuff(Aura aura, UnitRef victim, ulong caster,
        ref RemoteSpellBenefit[] casts)
    {
        enum uint light = 20_185, wisdom = 20_186, lightHeal = 20_267, wisdomMana = 20_268;
        enum perMinute = 15;
        if (aura.spell.id != light && aura.spell.id != wisdom)
            return false;
        auto attacker = victim.map.unit(caster);
        const swing = attacker && attacker.kind == UnitKind.player && attacker.session.state !is null
            ? attacker.session.state.stats.attackTime[0] : 2000;
        if (uniform01(victim.map.random) * 100 >= perMinute * swing / 600.0f) // (its chance in percent)
            return true;
        if (aura.spell.id == wisdom)
            casts ~= RemoteSpellBenefit(wisdomMana, 2); // ($20268s1)
        else if (attacker && attacker.fields !is null)
        {
            const percent = aura.amount[0] ? aura.amount[0] : 2;
            casts ~= RemoteSpellBenefit(lightHeal, cast(int)(attacker.fields.maxHealth * percent / 100)
                + judgementOfLightBonus(cast(Character) victim.map.find(aura.caster)));
        }
        return true;
    }

    /// A Judgement of Light's or Wisdom's share for this player (`judgementDebuff`): its heal, its mana; true if it
    /// was one.
    private bool judgementBenefit(const ref RemoteSpellBenefit benefit)
    {
        import dmangos.world.core.defines : Power;

        enum uint lightHeal = 20_267, wisdomMana = 20_268;
        if (benefit.spell == lightHeal)
            castCustom(lightHeal, me.state.guid, CustomValues.first(benefit.amount));
        else if (benefit.spell == wisdomMana)
        {
            if (me.state.values.maxPower(Power.mana))
                castCustom(wisdomMana, me.state.guid,
                    CustomValues.first(cast(int)(me.state.stats.baseMana * benefit.amount / 100)));
        }
        else
            return false;
        return true;
    }

    /**
     * Readiness (23989): "When activated, this ability immediately finishes the cooldown on your other Hunter
     * abilities" (2.4.3's tooltip); 3.3.5a's: "... except Bestial Wrath". True if `spell` was it.
     */
    package(dmangos.world) bool readiness(const(SpellInfo)* spell)
    {
        enum uint readinessSpell = 23_989, bestialWrath = 19_574;
        if (spell.id != readinessSpell)
            return false;
        uint[] cooling;
        foreach (id; spells.cooldowns.spellReadyAt.keys)
            cooling ~= id;
        foreach (id; spells.cooldowns.categoryOf.keys)
            cooling ~= id;
        foreach (id; cooling)
        {
            if (id == readinessSpell || (isWotlk && chainFirstRank(id) == bestialWrath) || spells.cooldowns.ready(id))
                continue;
            if (const other = env.worldData.spells.spell(id))
                if (other.casting.spellFamilyName == SpellFamily.hunter)
                    spells.cooldowns.clear(id);
        }
        return true;
    }

    /**
     * 3.3.5a's Fire Nova: "Causes the shaman's active Fire totem to emit a wave of flames, inflicting $8349s1 Fire
     * damage to enemies within $8349a1 yards of the totem" (its tooltip, each rank naming its wave): the totem in
     * the fire slot casts it where it stands. True if `spell` was a rank.
     */
    private bool fireNova(const(SpellInfo)* spell)
    {
        import dmangos.world.creatures.eventai : castTriggered;

        static immutable uint[2][] waves = [[1535, 8349], [8498, 8502], [8499, 8503], [11_314, 11_306],
            [11_315, 11_307], [25_546, 25_535], [25_547, 25_537], [61_649, 61_650], [61_657, 61_654]];
        foreach (ref w; waves)
            if (w[0] == spell.id)
            {
                auto totem = me.map.unit(pets.totems[0]);
                if (totem && totem.kind == UnitKind.creature && totem.alive && totem.creature.ai !is null)
                    totem.creature.ai.castSpell(env.worldData.spells.spell(w[1]), totem.combatGuid, castTriggered);
                return true;
            }
        return false;
    }

    /// Fingers of Frost's (44544, `SPELL_AURA_ABILITY_IGNORE_AURASTATE`): whether `spell` is cast "as if the target
    /// were Frozen" (its class mask's spells); a Forever realm's (`foreverrules.fingersOfFrostBuff`), the mage's
    /// damage spells.
    package(dmangos.world) bool fingersOfFrost(const(SpellInfo)* spell)
    {
        import dmangos.world.spells : familyFlagsMeet;
        import dmangos.world.spells.procs : affectMask3Of, affectMaskOf;

        auto fingers = me.state.auras.find(fingersOfFrostAura());
        if (fingers is null || spell.casting.spellFamilyName != SpellFamily.mage)
            return false;
        if (!isWotlk)
            return env.settings.forever && spell.hasEffect(SpellEffect.schoolDamage);
        return familyFlagsMeet(spell.casting, affectMaskOf(fingers.spell, 0), affectMask3Of(fingers.spell, 0));
    }

    /// Fingers of Frost's buff: 3.3.5a's 44544, a Forever realm's own (its client's id).
    private uint fingersOfFrostAura()
    {
        import dmangos.world.spells.foreverrules : fingersOfFrostBuff;

        return isWotlk ? 44_544 : env.settings.forever ? env.clientData.foreverSpell(fingersOfFrostBuff) : 0;
    }

    /// A cast of `spell`, which an aura with charges of `SPELL_AURA_ABILITY_IGNORE_AURASTATE` frees of its aura state
    /// (Sudden Death's, Taste for Blood's one): a charge of it spent.
    package(dmangos.world) void auraStateFreeSpent(const(SpellInfo)* spell)
    {
        import dmangos.world.spells.checks : maskAuraOver;

        if (!spell.casterAuraState && !spell.casting.targetAuraState)
            return;
        foreach (aura; me.state.auras.list)
            foreach (k; 0 .. 3)
                if (aura.charges && maskAuraOver(aura, k, AuraType.ignoreAuraState, spell))
                {
                    if (--aura.charges == 0)
                        auras.removeAura(aura);
                    else
                        me.state.auras.showCharges(aura, me.state.values);
                    return;
                }
    }

    /// "treats your next $44544s1 spells cast as if the target were Frozen": one of them cast (`spell`).
    package(dmangos.world) void fingersOfFrostSpent(const(SpellInfo)* spell)
    {
        enum uint fingersShown = 74_396;
        if (!fingersOfFrost(spell))
            return;
        auto fingers = me.state.auras.find(fingersOfFrostAura());
        if (--fingers.amount[0] > 0)
            return;
        auras.removeAura(fingers);
        if (auto shown = me.state.auras.find(fingersShown))
            auras.removeAura(shown);
    }

    /**
     * Incanter's Absorption: "When your Mana Shield, Frost Ward, Fire Ward, or Ice Barrier absorbs damage your spell
     * damage is increased by $s1% of the amount absorbed for $44413d" (its tooltip): their `absorbed`, added to what
     * is left of the last.
     */
    package(dmangos.world) void incantersAbsorption(uint absorbed)
    {
        import dmangos.world.spells.auras : makeAura;
        import dmangos.world.spells.casting : duration;

        enum uint empowered = 44_413;
        foreach (rank; [44_396u, 44_395, 44_394])
            if (auto talent = me.state.auras.find(rank))
            {
                int gain = cast(int)(absorbed * talent.amount[0] / 100);
                if (auto last = me.state.auras.find(empowered))
                {
                    gain += last.amount[0];
                    auras.removeAura(last);
                }
                const spell = env.worldData.spells.spell(empowered);
                if (spell !is null && gain > 0)
                    auras.add(makeAura(spell, me.state.guid, me.state.level,
                        duration(*spell, env.clientData, me.state.level), Yes.positive, [gain, 0, 0]));
                return;
            }
    }

    /**
     * Eclipse: "When you critically hit with Starfire, you have a $h1% chance of increasing damage done by Wrath by
     * $48517s1%. When you critically hit with Wrath, you have a ${$h*0.6}% chance of increasing your critical strike
     * chance with Starfire by $48518s1%. Each effect lasts $48518d and each has a separate $s1 sec cooldown. Both
     * effects cannot occur simultaneously" (its tooltip; its proc chance `$h` rolled before this).
     */
    private bool eclipse(Aura aura, const ref ProcHit hit)
    {
        import core.time : seconds;

        enum uint solar = 48_517, lunar = 48_518;
        enum ulong wrath = 0x1, starfire = 0x4;
        if (!(hit.procEx & ProcEx.criticalHit) || hit.spell is null)
            return false;
        const byStarfire = ofFamily(hit.spell, SpellFamily.druid, starfire);
        if (!byStarfire && !ofFamily(hit.spell, SpellFamily.druid, wrath))
            return false;
        const k = byStarfire ? 0 : 1;
        if (env.now() < eclipseReady[k] || me.state.auras.find(solar) || me.state.auras.find(lunar)
                || (!byStarfire && uniform01(me.map.random) >= 0.6f))
            return false;
        eclipseReady[k] = env.now() + aura.spell.simpleValue(0).seconds;
        castCustom(byStarfire ? solar : lunar, me.state.guid);
        return true;
    }

    /**
     * Starfall's each second (its rank's dummy, 50286 and on): "You summon a flurry of stars from the sky on all targets
     * within $53198a yards of the caster, each dealing $53195s1 Arcane damage ... Maximum 20 stars. Lasts $53201d" (its
     * tooltip): over its ten seconds two stars a second, each at an enemy there at random (our reading of the 20).
     */
    private bool starfall(const(SpellInfo)* spell)
    {
        import std.random : uniform;
        import dmangos.world.spells.casting : radius;

        static immutable uint[2][] stars = [[50_286, 50_288], [53_196, 53_191], [53_197, 53_194], [53_198, 53_195]];
        foreach (ref s; stars)
            if (s[0] == spell.id)
            {
                const reach = radius(*spell, 0, env.clientData);
                UnitRef[] near = me.map.playersNear(me.state.position, reach);
                foreach (creature; me.map.creaturesNear(me.state.position, reach))
                    near ~= me.map.unitOf(creature);
                UnitRef[] enemies;
                foreach (other; near)
                    if (other && other.alive && hostileTo(other))
                        enemies ~= other;
                foreach (n; 0 .. enemies.length ? 2 : 0)
                    castCustom(s[1], enemies[uniform(0, enemies.length, me.map.random)].combatGuid);
                return true;
            }
        return false;
    }

    /// Mark of Blood's heal of `healed` (`dmangos.world.spells.wotlkclassrules.markOfBlood`): 61607, its percent.
    package(dmangos.world) void markOfBloodHeal(UnitRef healed)
    {
        enum uint markHeal = 61_607;
        castCustom(markHeal, healed.combatGuid);
    }

    /**
     * A proc of 3.3.5a's that casts other than its data says (`ClassRules.procTrigger`), into `c`; true if `aura` was
     * one (`casts`: whether anything is cast). Blood Presence's (63611): "healing the Death Knight by $48266s2% of
     * damage dealt. Only damage dealt to targets that grant experience or honor" (its tooltip; its trigger names a
     * placeholder), 50475 for that share.
     */
    private bool wotlkProcTrigger(Aura aura, const ref ProcHit hit, UnitRef other, ref Procs.ProcCast c, ref bool casts)
    {
        import dmangos.world.character.experience : grayLevel;

        if (classProc(character, aura, hit, c, casts)) // (wotlkclassprocs)
            return true;
        enum uint bloodPresence = 63_611, bloodHeal = 50_475, bloodthirstAura = 23_885, bloodthirst = 23_881;
        if (aura.spell.id == bloodthirstAura) // Bloodthirst: "will restore $m2% of max health" (its proc's own: 30)
        {
            const share = env.worldData.spells.spell(bloodthirst);
            casts = share !is null;
            if (casts)
                c.custom = CustomValues.first(cast(int)(me.state.values.maxHealth * share.simpleValue(1) / 100));
            return true;
        }
        if (aura.spell.id != bloodPresence)
            return false;
        casts = hit.damage && other && other.combatGuid != me.state.guid
            && (other.kind == UnitKind.player || other.fields.level > grayLevel(me.state.level));
        if (casts)
            c = Procs.ProcCast(bloodHeal, me.state.guid, CustomValues.first(cast(int)(hit.damage * aura.amount[1] / 100)));
        return true;
    }

    /// After the effects of `spell` (`target`: the first it reached; `ClassRules.afterEffects`): Divine Storm's heal,
    /// Divine Purpose's freedom, Threat of Thassarian's strike. True if `spell` was one of Thassarian's strikes.
    private bool wotlkAfterEffects(const(SpellInfo)* spell, ulong target)
    {
        divineStormHeal(spell);
        divinePurpose(spell, target);
        periodicUpfront(spell, target);
        mindTrauma(spell, target);
        frozenPower(spell, target);
        strangulate(spell, target);
        improvedSpellReflection(spell);
        return thassarian(spell, target);
    }

    /**
     * Improved Spell Reflection: "when the ability is used it will reflect the first spell cast against the $s2 closest
     * party members within 20 yards" (its tooltip): 59725's reflect on them (its own targets are every party member
     * near, so the aura is put on the closest alone).
     */
    private void improvedSpellReflection(const(SpellInfo)* spell)
    {
        import std.algorithm.sorting : sort;
        import dmangos.world.spells.auraapplication : applyAura;
        import dmangos.world.spells.caster : Caster;

        enum uint spellReflection = 23_920, partyReflection = 59_725;
        enum float reach = 20;
        if (!isWotlk || spell.id != spellReflection)
            return;
        int count;
        foreach (rank; [59_088u, 59_089])
            if (auto talent = me.state.auras.find(rank))
                count = talent.amount[1];
        auto group = groups.of(me.state.guid);
        const reflect = env.worldData.spells.spell(partyReflection);
        if (count <= 0 || group is null || reflect is null)
            return;
        UnitRef[] near;
        foreach (ref slot; group.members)
            if (slot.guid != me.state.guid)
                if (auto who = me.map.unit(slot.guid))
                    if (who.alive && who.position.distanceSq(me.state.position) <= reach * reach)
                        near ~= who;
        near.sort!((a, b) => a.position.distanceSq(me.state.position) < b.position.distanceSq(me.state.position));
        auto caster = Caster.of(character);
        foreach (who; near[0 .. near.length < count ? near.length : count])
            applyAura(caster, reflect, 0, who, 0);
    }

    /// Strangulate: "Non-player victim spellcasting is also interrupted for $32747d" (its tooltip): 32747 at a creature
    /// it reached.
    private void strangulate(const(SpellInfo)* spell, ulong target)
    {
        enum ulong strangulateFlag = 0x200;
        enum uint interrupt = 32_747;
        if (!ofFamily(spell, SpellFamily.deathKnight, strangulateFlag) || !spell.hasEffect(SpellEffect.applyAura))
            return;
        auto victim = me.map.unit(target);
        if (victim && victim.kind == UnitKind.creature && victim.alive)
            castCustom(interrupt, target);
    }

    /**
     * Empowered Renew: "your Renew will instantly heal the target for $s2% of the total periodic effect"; Improved
     * Devouring Plague: "when you cast Devouring Plague you instantly deal damage equal to $s2% of its total periodic
     * effect" (their tooltips): 63544, 63675 for that share of the aura this cast put on `target`.
     */
    private void periodicUpfront(const(SpellInfo)* spell, ulong target)
    {
        enum ulong renew = 0x40, devouringPlague = 0x200_0000;
        enum uint renewHeal = 63_544, plagueDamage = 63_675, plagueHeal = 75_999;
        static immutable uint[] renewTalent = [63_534, 63_542, 63_543], plagueTalent = [63_625, 63_626, 63_627];
        const isRenew = ofFamily(spell, SpellFamily.priest, renew);
        if (!isRenew && !ofFamily(spell, SpellFamily.priest, devouringPlague))
            return;
        Aura talent;
        foreach (rank; isRenew ? renewTalent : plagueTalent)
            if ((talent = me.state.auras.find(rank)) !is null)
                break;
        auto set = aurasOf(me.map.unit(target));
        if (talent is null || set is null)
            return;
        foreach (aura; set.list)
            if (aura.spell is spell && aura.caster == me.state.guid && aura.period[0] > 0)
            {
                const total = cast(long) aura.amount[0] * (aura.maxDuration / aura.period[0]);
                const share = total * talent.amount[1] / 100;
                castCustom(isRenew ? renewHeal : plagueDamage, target,
                    CustomValues.first(isRenew ? velensShare(character, share) : cast(int) share));
                if (!isRenew) // (as Devouring Plague heals: 15% of it, by both cores)
                    castCustom(plagueHeal, me.state.guid, CustomValues.first(cast(int)(share * 15 / 100)));
                return;
            }
    }

    /// Improved Mind Blast: "while in Shadowform your Mind Blast also has a $s2% chance to reduce all healing done to
    /// the target by $48301s1% for $48301d" (its tooltip).
    private void mindTrauma(const(SpellInfo)* spell, ulong target)
    {
        enum ulong mindBlast = 0x2000;
        enum uint shadowform = 15_473, trauma = 48_301;
        static immutable uint[] ranks = [15_273, 15_312, 15_313, 15_314, 15_316];
        if (!ofFamily(spell, SpellFamily.priest, mindBlast) || !me.state.auras.find(shadowform))
            return;
        foreach (rank; ranks)
            if (auto talent = me.state.auras.find(rank))
            {
                if (uniform01(me.map.random) * 100 < talent.spell.simpleValue(1)) // (a dummy effect: no aura amount)
                    castCustom(trauma, target);
                return;
            }
    }

    /// Divine Purpose: "gives your Hand of Freedom spell a $s3% chance to remove any Stun effects on the target" (its
    /// tooltip).
    private void divinePurpose(const(SpellInfo)* spell, ulong target)
    {
        import dmangos.world.spells.auraapplication : ofMechanic;

        enum uint handOfFreedom = 1044, stun = 12;
        static immutable uint[] ranks = [31_871, 31_872];
        if (spell.id != handOfFreedom)
            return;
        auto freed = me.map.unit(target);
        Aura[] stuns;
        if (auto set = aurasOf(freed))
            foreach (aura; set.list)
                if (ofMechanic(aura, stun))
                    stuns ~= aura;
        foreach (rank; ranks)
            if (auto talent = me.state.auras.find(rank))
                if (stuns.length && uniform01(me.map.random) * 100 < talent.amount[2])
                    foreach (aura; stuns)
                        loseAuraOf(me.map, freed, aura);
    }

    /**
     * Threat of Thassarian: "When dual-wielding, your Death Strikes, Obliterates, Plague Strikes, Rune Strikes, Blood
     * Strikes and Frost Strikes have a $s1% chance to also deal damage with your offhand weapon" (its tooltip): each
     * rank's off-hand twin at the target struck (needing a weapon there: its `SPELL_ATTR_EX3_REQ_OFFHAND`). True if
     * `spell` was one of the strikes.
     */
    private bool thassarian(const(SpellInfo)* spell, ulong target)
    {
        import std.algorithm.searching : canFind;

        static immutable uint[2][] twins = [[49_998, 66_188], [49_999, 66_950], [45_463, 66_951], [49_923, 66_952],
            [49_924, 66_953], [49_020, 66_198], [51_423, 66_972], [51_424, 66_973], [51_425, 66_974], [45_462, 66_216],
            [49_917, 66_988], [49_918, 66_989], [49_919, 66_990], [49_920, 66_991], [49_921, 66_992], [56_815, 66_217],
            [45_902, 66_215], [49_926, 66_975], [49_927, 66_976], [49_928, 66_977], [49_929, 66_978], [49_930, 66_979],
            [49_143, 66_196], [51_416, 66_958], [51_417, 66_959], [51_418, 66_960], [51_419, 66_961], [55_268, 66_962]];
        static immutable uint[] talent = [65_661, 66_191, 66_192];
        foreach (ref t; twins)
            if (t[0] == spell.id)
            {
                foreach (aura; me.state.auras.list)
                    if (talent.canFind(aura.spell.id))
                    {
                        if (uniform01(me.map.random) * 100 < aura.amount[0])
                            castCustom(t[1], target);
                        break;
                    }
                return true;
            }
        return false;
    }

    /**
     * Chimera Shot's script effect: "refreshing the current Sting on your target and triggering an effect: Serpent Sting
     * - Instantly deals 40% of the damage done by your Serpent Sting ... Scorpid Sting - Attempts to Disarm the target
     * for 10 sec. This effect cannot occur more than once per 1 minute" (its tooltip; Viper Sting's mana not yet).
     */
    private bool chimeraShot(const(SpellInfo)* spell, size_t i, UnitRef target)
    {
        import core.time : minutes;

        enum uint chimera = 53_209, serpentStrike = 53_353, scorpidDisarm = 53_359, painAndSuffering = 47_948,
            everlasting = 47_422, viperMana = 53_358;
        enum ulong serpent = 0x4000, scorpid = 0x8000, viper = 0x80_0000_0000, shadowWordPain = 0x8000,
            corruption = 0x2;
        if ((spell.id != chimera && spell.id != painAndSuffering && spell.id != everlasting)
                || spell.effect[i] != SpellEffect.scriptEffect)
            return false;
        auto set = aurasOf(target);
        if (set is null)
            return true;
        // Pain and Suffering: "Your Mind Flay has a $h% chance to refresh the duration of your Shadow Word: Pain on
        // the target"; Everlasting Affliction: "... a $h% chance to reset the duration of your Corruption spell on the
        // target" (their tooltips)
        if (spell.id == painAndSuffering || spell.id == everlasting)
        {
            const family = spell.id == everlasting ? SpellFamily.warlock : SpellFamily.priest;
            foreach (aura; set.list)
                if (aura.caster == me.state.guid
                        && ofFamily(aura.spell, family, spell.id == everlasting ? corruption : shadowWordPain))
                {
                    aura.duration = aura.maxDuration;
                    set.writeSlot(aura, *target.fields);
                    break;
                }
            return true;
        }
        foreach (aura; set.list)
            if (aura.caster == me.state.guid && ofFamily(aura.spell, SpellFamily.hunter, serpent | scorpid | viper))
            {
                aura.duration = aura.maxDuration;
                set.writeSlot(aura, *target.fields);
                if (ofFamily(aura.spell, SpellFamily.hunter, serpent) && aura.period[0] > 0)
                    castCustom(serpentStrike, target.combatGuid, CustomValues.first(
                        cast(int)(aura.amount[0] * (aura.maxDuration / aura.period[0]) * 40 / 100)));
                else if (ofFamily(aura.spell, SpellFamily.hunter, viper) && aura.period[0] > 0)
                    castCustom(viperMana, me.state.guid, CustomValues.first(viperShare(aura, target)));
                else if (ofFamily(aura.spell, SpellFamily.hunter, scorpid) && env.now() >= chimeraDisarmReady)
                {
                    chimeraDisarmReady = env.now() + 1.minutes;
                    castCustom(scorpidDisarm, target.combatGuid);
                }
                break;
            }
        return true;
    }

    /**
     * Chimera Shot at a Viper Sting: "instantly restores mana to you equal to 60% of the total amount drained by a full
     * Viper Sting" (53358's tooltip): of its ticks, each "draining ${$m1*4}% mana over $d (up to a maximum of
     * ${$m1*2*4}% of the caster's maximum mana)", as `manaLeechTick` drains them.
     */
    private int viperShare(const Aura sting, UnitRef target)
    {
        import std.algorithm.comparison : min;
        import dmangos.world.core.defines : Power;

        const ticks = sting.maxDuration / sting.period[0];
        const fromTarget = target.fields.maxPower(Power.mana) * sting.amount[0] / 100;
        const cap = me.state.values.maxPower(Power.mana) * sting.amount[0] * 2 / 100;
        return cast(int)(min(fromTarget, cap) * ticks * 60 / 100);
    }

    /// Overkill: "While stealthed, and for 20 seconds after breaking stealth, you regenerate $58427s1% additional
    /// energy" (its tooltip): 58427 as stealth comes, its 20 seconds as it goes.
    private void overkill(Aura aura, bool apply)
    {
        enum uint talent = 58_426, regen = 58_427;
        enum int after = 20_000;
        if (aura.spell.casting.spellFamilyName != SpellFamily.rogue || !aura.has(AuraType.modStealth)
                || !me.state.auras.find(talent))
            return;
        auto had = me.state.auras.find(regen);
        if (apply)
        {
            if (had)
                auras.removeAura(had);
            castCustom(regen, me.state.guid);
        }
        else if (had)
        {
            had.duration = had.maxDuration = after;
            me.state.auras.writeSlot(had, me.state.values);
        }
    }

    /// Torment the Weak: "Your Frostbolt, Fireball, Frostfire Bolt, Pyroblast, Arcane Missiles, Arcane Blast,
    /// and Arcane Barrage abilities deal $s1% more damage to snared or slowed targets" (its tooltip; the spells its
    /// class mask names), at a `target` under a movement slow.
    package float tormentTheWeak(const(SpellInfo)* spell, UnitRef target)
    {
        import dmangos.world.spells : familyFlagsMeet;
        import dmangos.world.spells.procs : affectMask3Of, affectMaskOf;

        static immutable uint[] ranks = [29_447, 55_339, 55_340];
        auto set = target.auraSet;
        if (!isWotlk || set is null || spell.casting.spellFamilyName != SpellFamily.mage)
            return 1;
        foreach (rank; ranks)
            if (auto talent = me.state.auras.find(rank))
            {
                if (!familyFlagsMeet(spell.casting, affectMaskOf(talent.spell, 0), affectMask3Of(talent.spell, 0)))
                    return 1;
                foreach (aura; set.list)
                    if (aura.has(AuraType.modDecreaseSpeed))
                        return 1 + talent.amount[0] / 100.0f;
                return 1;
            }
        return 1;
    }

    /// Test of Faith: "Increases healing by $s1% on friendly targets at or below 50% health" (its tooltip): `value`
    /// healed at `target` with it.
    package int testOfFaith(UnitRef target, int value)
    {
        if (isWotlk && target.healthPercent <= 50)
            foreach (rank; [47_558u, 47_559, 47_560])
                if (auto faith = me.state.auras.find(rank))
                    return value * (100 + faith.amount[0]) / 100;
        return value;
    }

    /// Nourish: "Heals for an additional 20% if you have a Rejuvenation, Regrowth, Lifebloom, or Wild Growth effect
    /// active on the target" (its tooltip): `value` healed by `spell` at `target` with it.
    package int nourished(const(SpellInfo)* spell, UnitRef target, int value)
    {
        enum ulong nourish = 0x200_0000_0000_0000, rejuvenation = 0x10, regrowth = 0x40, lifebloom = 0x10_0000_0000,
            wildGrowth = 0x400_0000_0000_0000;
        auto set = isWotlk && target ? aurasOf(target) : null;
        if (set is null || !ofFamily(spell, SpellFamily.druid, nourish))
            return value;
        foreach (aura; set.list)
            if (aura.caster == me.state.guid
                    && ofFamily(aura.spell, SpellFamily.druid, rejuvenation | regrowth | lifebloom | wildGrowth))
                return value * 120 / 100;
        return value;
    }

    /// Improved Flash Heal: "increases the critical effect chance of your Flash Heal by $s1% on friendly targets at or
    /// below 50% health" (its tooltip): that chance for `spell` at `target` (0: none).
    package float improvedFlashHeal(const(SpellInfo)* spell, UnitRef target)
    {
        if (isWotlk && target && ofFamily(spell, SpellFamily.priest, 0x800) && target.healthPercent <= 50)
            foreach (rank; [63_504u, 63_505, 63_506])
                if (auto talent = me.state.auras.find(rank))
                    return talent.amount[0];
        return 0;
    }

    /// The ticks of `spell`'s first effect over its duration (at least one).
    private int ticksOf(uint spell)
    {
        import dmangos.world.spells.casting : duration;

        const s = env.worldData.spells.spell(spell);
        if (s is null || s.casting.amplitude[0] <= 0)
            return 1;
        const ticks = duration(*s, env.clientData, me.state.level) / s.casting.amplitude[0];
        return ticks > 0 ? ticks : 1;
    }

    /// Sheath of Light: "your critical healing spells heal the target for $s2% of the healed amount over 12 seconds"
    /// (its tooltip): 54203 on `target` for that share of `amount`, split among its ticks.
    private void sheathOfLight(UnitRef target, uint amount)
    {
        enum uint sheathHeal = 54_203;
        static immutable uint[] ranks = [53_501, 53_502, 53_503];
        foreach (rank; ranks)
            if (auto talent = me.state.auras.find(rank))
            {
                castCustom(sheathHeal, target.combatGuid,
                    CustomValues.first(cast(int)(amount * talent.amount[1] / 100 / ticksOf(sheathHeal))));
                return;
            }
    }

    /**
     * Divine Storm: "heals up to 3 party or raid members totaling $s2% of the damage caused" (its tooltip): what it
     * dealt (`stormDealt`, by `wotlkVictimProcs`) as it ends, split among the three most hurt within 30 yards (54172).
     */
    private void divineStormHeal(const(SpellInfo)* spell)
    {
        import std.algorithm.sorting : sort;

        enum ulong divineStorm = 0x2_0000_0000_0000;
        enum uint stormHeal = 54_172;
        enum float reach = 30;
        if (!ofFamily(spell, SpellFamily.paladin, divineStorm))
            return;
        const total = stormDealt * spell.simpleValue(1) / 100;
        stormDealt = 0;
        if (total <= 0)
            return;
        ulong[] guids = [me.state.guid];
        if (auto group = groups.of(me.state.guid))
            foreach (ref slot; group.members)
                if (slot.guid != me.state.guid)
                    guids ~= slot.guid;
        UnitRef[] hurt;
        foreach (guid; guids)
            if (auto who = me.map.unit(guid))
                if (who.alive && who.fields.health < who.fields.maxHealth
                        && who.position.distanceSq(me.state.position) <= reach * reach)
                    hurt ~= who;
        hurt.sort!((a, b) => a.fields.maxHealth - a.fields.health > b.fields.maxHealth - b.fields.health);
        if (hurt.length > 3)
            hurt.length = 3;
        foreach (who; hurt)
            castCustom(stormHeal, who.combatGuid, CustomValues.first(cast(int)(total / hurt.length)));
    }

    /**
     * Unrelenting Assault: "When landing an Overpower on a player who is casting, reduces their magical damage and
     * healing by $64849s1% for $64849d" (its tooltip; rank 2's, 64850, by $64850s1%).
     */
    private void unrelentingAssault(UnitRef victim, const ref ProcHit hit)
    {
        enum ulong overpower = 0x4;
        static immutable uint[2][] ranks = [[46_859, 64_849], [46_860, 64_850]];
        if (hit.spell is null || !hit.damage || !victim || victim.kind != UnitKind.player || !victim.castingSpell
                || !ofFamily(hit.spell, SpellFamily.warrior, overpower))
            return;
        foreach (ref r; ranks)
            if (me.state.auras.find(r[0]))
            {
                castCustom(r[1], victim.combatGuid);
                return;
            }
    }

    /**
     * Crypt Fever: "Your diseases also cause Crypt Fever, which increases disease damage taken by the target by
     * $50508s1%"; Ebon Plaguebringer: "Your Crypt Fever morphs into Ebon Plague" (their tooltips): at each tick of a
     * disease of this death knight's, its rank's debuff on `victim` anew (lasting as the disease ticks on).
     */
    private void cryptFever(UnitRef victim, const ref ProcHit hit)
    {
        enum disease = 3;
        static immutable uint[3] fever = [49_032, 49_631, 49_632], plaguebringer = [51_099, 51_160, 51_161];
        static immutable uint[3] feverDebuff = [50_508, 50_509, 50_510], plagueDebuff = [51_726, 51_734, 51_735];
        if (hit.spell is null || hit.spell.casting.dispel != disease || hit.spell.casting.spellFamilyName != SpellFamily.deathKnight
                || !victim || !victim.alive)
            return;
        uint debuff;
        foreach (k; 0 .. 3)
            if (me.state.auras.find(fever[k]))
                debuff = feverDebuff[k];
        foreach (k; 0 .. 3)
            if (debuff && me.state.auras.find(plaguebringer[k]))
                debuff = plagueDebuff[k];
        if (debuff)
            castCustom(debuff, victim.combatGuid);
    }

    /// The 3.3.5a cast checks of these rules (`SpellCastResult.ok`: none fails): Raise Dead's corpse; Hunger for Blood:
    /// "Requires a bleed effect to be active on the target"; Demonic Circle: Teleport, the circle it goes to;
    /// `SPELL_AURA_ALLOW_ONLY_ABILITY` (263, Bladestorm: "you can move but cannot perform any other abilities"): no
    /// class spell but its class mask's (items and potions, of no family, still).
    private SpellCastResult wotlkCastCheck(const(SpellInfo)* spell, UnitRef target)
    {
        import dmangos.world.spells.checks : maskAuraOver;

        if (spell.casting.spellFamilyName)
            foreach (aura; me.state.auras.list)
                foreach (k; 0 .. 3)
                    if ((aura.effects & (1 << k)) && aura.type(k) == AuraType.allowOnlyAbility && aura.spell.id != spell.id
                            && !maskAuraOver(aura, k, AuraType.allowOnlyAbility, spell))
                        return SpellCastResult.spellInProgress;
        enum uint hungerForBlood = 51_662, circleTeleport = 48_020;
        if (!raiseDeadReady(spell))
            return SpellCastResult.reagents;
        if (isCorpseExplosion(spell.id) && corpseToExplode(spell, target) is null)
            return SpellCastResult.badTargets;
        if (spell.id == hungerForBlood && !bleedingOn(target))
            return SpellCastResult.targetAuraState;
        if (layOnHandsRefused(character, spell, target)) // (wotlkmarks)
            return SpellCastResult.targetAuraState;
        if (spell.id == circleTeleport && me.map.findObject(effects.slotObject(0)) is null)
            return SpellCastResult.badImplicitTargets;
        return SpellCastResult.ok;
    }

    /**
     * Demonic Empowerment: "Grants the Warlock's summoned demon Empowerment" (its tooltip, by demon): the demon casts
     * its own on itself (54444 the Imp's, 54443 the Voidwalker's, 54435 the Succubus', 54509 the Felhunter's, 54508
     * the Felguard's).
     */
    private bool demonicEmpowerment(const(SpellInfo)* spell, UnitRef target)
    {
        import dmangos.world.creatures.eventai : castTriggered;

        enum uint empowerment = 47_193;
        static immutable uint[2][] byDemon = [[416, 54_444], [1860, 54_443], [1863, 54_435], [417, 54_509],
            [17_252, 54_508]];
        if (spell.id != empowerment)
            return false;
        auto pet = pets.ownPet;
        if (pet is null || !pet.alive || pet.ai is null)
            return true;
        foreach (ref d; byDemon)
            if (d[0] == pet.template_.entry)
                pet.ai.castSpell(env.worldData.spells.spell(d[1]), pet.guid, castTriggered, d[0] == 1860 // "Increases the
                    ? CustomValues.first(cast(int)(pet.values.maxHealth / 5)) : CustomValues.init); // Voidwalker's health
                                                                                                    // by 20%"
        return true;
    }

    /**
     * Demonic Pact: "your pet's criticals apply the Demonic Pact effect to your party or raid members. Demonic Pact
     * increases spell power by $s1% of your Spell Damage for $48090d. This effect has a $53646s2 sec cooldown" (its
     * tooltip): the pet's aura 53646 at its critical hit. Invigoration: "When your pet scores a critical hit with a
     * special ability, you have a $s1% chance to instantly regenerate $53398s1% mana" (the pet's 53397). The pet's
     * procs ask its owner's rules (this) of its `aura` at `hit`; true if it was one of these (handled here, whatever
     * came of it).
     */
    package(dmangos.world) bool petAuraProc(Aura aura, const ref ProcHit hit)
    {
        import core.time : seconds;
        import std.algorithm.searching : canFind;

        enum uint petPact = 53_646, pact = 48_090, petInvigoration = 53_397, invigorated = 53_398;
        static immutable uint[] talent = [47_236, 47_237, 47_238, 47_239, 47_240];
        const critical = (hit.procEx & ProcEx.criticalHit) != 0;
        if (aura.spell.id == petInvigoration)
        {
            foreach (rank; [53_252u, 53_253])
                if (auto invigoration = me.state.auras.find(rank))
                    if (critical && hit.spell !is null && uniform01(me.map.random) * 100 < invigoration.amount[0])
                        castCustom(invigorated, me.state.guid);
            return true;
        }
        if (aura.spell.id != petPact)
            return false;
        if (!critical || env.now() < pactReady)
            return true;
        foreach (mine; me.state.auras.list)
            if (talent.canFind(mine.spell.id) && mine.caster == me.state.guid)
            {
                enum fire = 1 << 2, shadow = 1 << 5;
                const fireDamage = spells.spellPower(fire), shadowDamage = spells.spellPower(shadow);
                const power = cast(int)((fireDamage > shadowDamage ? fireDamage : shadowDamage) * mine.amount[0] / 100);
                pactReady = env.now() + aura.spell.simpleValue(1).seconds;
                castCustom(pact, me.state.guid, CustomValues([power, power, 0], 0b11));
                break;
            }
        return true;
    }

    /// Whether `unit` bleeds (Hunger for Blood's need): an aura of the bleed mechanic on it.
    /**
     * A druid's aura began or ended (`wotlkAuraChanged`): Master Shapeshifter: "Grants an effect which lasts while the
     * Druid is within the respective shapeshift form. Bear Form - Increases physical damage by $s1%. Cat Form -
     * Increases critical strike chance by $s1%. Moonkin Form - Increases spell damage by $s1%. Tree of Life Form -
     * Increases healing by $s1%" (48418, 48420, 48421, 48422); King of the Jungle: "While using your Enrage ability in
     * Bear Form or Dire Bear Form, your damage is increased by $s1%, and your Tiger's Fury ability also instantly
     * restores $s2 energy" (51185 while Enrage lasts, 51178's energy); Survival of the Fittest: "increases your armor
     * contribution from cloth and leather items in Bear Form and Dire Bear Form by $s3%" (62069) (their tooltips).
     */
    private void druidAuraChanged(Aura aura, bool apply)
    {
        enum ubyte cat = 1, tree = 2, bear = 5, direBear = 8, moonkin = 31;
        enum uint bearDamage = 48_418, catCrit = 48_420, moonkinDamage = 48_421, treeHealing = 48_422;
        enum uint jungleDamage = 51_185, jungleEnergy = 51_178, fittestArmor = 62_069;
        enum ulong enrage = 0x8_0000, tigersFury = 0x800; // (Tiger's Fury's: its third word's)
        static immutable uint[] masterShapeshifter = [48_411, 48_412], kingOfTheJungle = [48_492, 48_494, 48_495],
            survivalOfTheFittest = [33_853, 33_855, 33_856];
        if (me.state.classId != PlayerClass.druid)
            return;
        int talentOf(const uint[] ranks, size_t i) // (an effect that is no aura's: its spell's value)
        {
            foreach (rank; ranks)
                if (auto talent = me.state.auras.find(rank))
                    return talent.amount[i] ? talent.amount[i] : talent.spell.simpleValue(i);
            return 0;
        }
        void formEffect(uint effect, int amount)
        {
            if (!effect || !amount)
                return;
            if (apply)
                castCustom(effect, me.state.guid, CustomValues.first(amount));
            else if (auto had = me.state.auras.find(effect))
                auras.removeAura(had);
        }
        if (aura.has(AuraType.modShapeshift))
        {
            const form = aura.misc(0) >= 0 ? cast(ubyte) aura.misc(0) : 0;
            const bearish = form == bear || form == direBear;
            formEffect(bearish ? bearDamage : form == cat ? catCrit : form == moonkin ? moonkinDamage
                : form == tree ? treeHealing : 0, talentOf(masterShapeshifter, 0));
            formEffect(bearish ? fittestArmor : 0, talentOf(survivalOfTheFittest, 2)); // (Survival of the Fittest's)
            return;
        }
        if (ofFamily(aura.spell, SpellFamily.druid, enrage) && aura.caster == me.state.guid)
        {
            if (!apply)
            {
                if (auto had = me.state.auras.find(jungleDamage))
                    auras.removeAura(had);
            }
            else if (const amount = talentOf(kingOfTheJungle, 0))
                castCustom(jungleDamage, me.state.guid, CustomValues.first(amount));
        }
        if (apply && ofFamily(aura.spell, SpellFamily.druid) && (aura.spell.casting.spellFamilyFlags3 & tigersFury))
            if (const energy = talentOf(kingOfTheJungle, 1))
                castCustom(jungleEnergy, me.state.guid, CustomValues.first(energy));
    }

    /**
     * Druid talents on a target's state (their tooltips): Rend and Tear: "increases the critical strike chance of your
     * Ferocious Bite ability on bleeding targets by $s2%"; Improved Faerie Fire: "increases the critical strike chance
     * of your damage spells by $s1% on targets afflicted by Faerie Fire"; Improved Insect Swarm: "increases the critical
     * strike chance of your Starfire spell by $s2% on targets afflicted by your Moonfire spell"; and a rogue's Master
     * Poisoner (`masterPoisoned`). The crit chance they add to `spell` at `target`.
     */
    package float targetCritBonus(const(SpellInfo)* spell, UnitRef target)
    {
        enum ulong ferociousBite = 0x80_0000, faerieFire = 0x400, starfire = 0x4, moonfire = 0x2;
        static immutable uint[] rendAndTear = [48_432, 48_433, 48_434, 51_268, 51_269],
            improvedFaerieFire = [33_600, 33_601, 33_602], improvedInsectSwarm = [57_849, 57_850, 57_851];
        if (!isWotlk || !target)
            return 0;
        float bonus = masterPoisoned(target) + critOfTalentsAndGlyphs(character, spell, target);
        if (!ofFamily(spell, SpellFamily.druid))
            return bonus;
        if (ofFamily(spell, SpellFamily.druid, ferociousBite) && bleedingOn(target))
            bonus += rankAmount(rendAndTear, 1);
        if (spell.hasEffect(SpellEffect.schoolDamage) && druidAuraOn(target, faerieFire, own: false))
            bonus += rankAmount(improvedFaerieFire, 0);
        if (ofFamily(spell, SpellFamily.druid, starfire) && druidAuraOn(target, moonfire, own: true))
            bonus += rankAmount(improvedInsectSwarm, 1);
        return bonus;
    }

    /**
     * Master Poisoner: "Increases the critical hit chance of all attacks made against any target you have poisoned by
     * $s1%" (its tooltip; its proc's debuff, 45176, is in no 3.3.5a Spell.dbc): the most a rogue's poison on `target`
     * gives, its rank's, to anyone's attack there.
     */
    package(dmangos.world) float masterPoisoned(UnitRef target)
    {
        enum uint dispelPoison = 4;
        static immutable uint[] ranks = [31_226, 31_227, 58_410];
        float most = 0;
        if (auto set = aurasOf(target))
            foreach (aura; set.list)
            {
                if (aura.spell.casting.dispel != dispelPoison || aura.spell.casting.spellFamilyName != SpellFamily.rogue)
                    continue;
                auto rogue = cast(Character) me.map.find(aura.caster);
                if (rogue !is null && rogue.state !is null)
                    foreach (rank; ranks)
                        if (auto talent = rogue.state.auras.find(rank))
                            most = talent.amount[0] > most ? talent.amount[0] : most;
            }
        return most;
    }

    /**
     * Druid talents on a target's state (their tooltips): Rend and Tear: "Increases damage done by your Maul and Shred
     * attacks on bleeding targets by $s1%"; Improved Insect Swarm: "Increases your damage done by your Wrath spell to
     * targets afflicted by your Insect Swarm by $s1%". Their factor on `spell` at `target` (1: none).
     */
    package float druidDamageFactor(const(SpellInfo)* spell, UnitRef target)
    {
        enum ulong maulOrShred = 0x800 | 0x8000, wrath = 0x1, insectSwarm = 0x20_0000;
        static immutable uint[] rendAndTear = [48_432, 48_433, 48_434, 51_268, 51_269],
            improvedInsectSwarm = [57_849, 57_850, 57_851];
        if (!isWotlk || !target || !ofFamily(spell, SpellFamily.druid))
            return 1;
        if (ofFamily(spell, SpellFamily.druid, maulOrShred) && bleedingOn(target))
            return 1 + rankAmount(rendAndTear, 0) / 100.0f;
        if (ofFamily(spell, SpellFamily.druid, wrath) && druidAuraOn(target, insectSwarm, own: true))
            return 1 + rankAmount(improvedInsectSwarm, 0) / 100.0f;
        return 1;
    }

    /**
     * A Death Knight's presence began or ended (`wotlkAuraChanged`); true if `aura` was one. Their effects, which no
     * data of theirs names: Frost Presence's "increasing Stamina by $61261s1%", Blood Presence's "healing the Death
     * Knight by $50371s1% of damage dealt" (63611, `wotlkProcTrigger`); and in the other presences Improved Blood
     * Presence's "you retain $s1% healing from Blood Presence", Improved Frost Presence's "you retain $s1% stamina
     * from Frost Presence" (their tooltips).
     */
    private bool presenceChanged(Aura aura, bool apply)
    {
        enum uint blood = 48_266, frost = 48_263, unholy = 48_265, stamina = 61_261, bloodHeal = 63_611;
        static immutable uint[] improvedBlood = [50_365, 50_371], improvedFrost = [50_384, 50_385];
        const id = aura.spell.id;
        if (id != blood && id != frost && id != unholy)
            return false;
        bool active(uint presence)
        {
            return id == presence ? apply : me.state.auras.find(presence) !is null;
        }
        const inBlood = active(blood), inFrost = active(frost), any = inBlood || inFrost || active(unholy);
        void companion(uint spell, bool full, int retained, size_t effect)
        {
            if (auto had = me.state.auras.find(spell))
                auras.removeAura(had);
            int[3] values;
            values[effect] = retained;
            if (full)
                castCustom(spell, me.state.guid);
            else if (any && retained)
                castCustom(spell, me.state.guid, CustomValues(values, cast(ubyte)(1 << effect)));
        }
        companion(stamina, inFrost, rankAmount(improvedFrost, 0), 0);
        companion(bloodHeal, inBlood, rankAmount(improvedBlood, 0), 1);
        return true;
    }

    /// The amounts of 3.3.5a's own auras about to go on (`auraValues`).
    package void wotlkAuraValues(const(SpellInfo)* spell, ref int[3] values)
    {
        values[2] = iceboundReduction(spell, values[2]);
        classAmounts(character, spell, values); // (wotlkclassprocs)
    }

    /**
     * Icebound Fortitude: "reduce all damage taken by $s3% plus additional damage reduction based on Defense" (its
     * tooltip), and its glyph: "now always grants at least $58625s1% damage reduction, regardless of your defense
     * skill". The client gives no formula: TrinityCore's (`spell_dk_icebound_fortitude`), 10 below the tooltip's then
     * 0.15 a point of defense over 400, matches the patch 3.1 note's "20% plus" and the reductions players measured.
     * `amount`: its third effect's (negative); returns it so.
     */
    package int iceboundReduction(const(SpellInfo)* spell, int amount)
    {
        enum ulong icebound = 0x10_0000;
        enum uint glyph = 58_625;
        if (!ofFamily(spell, SpellFamily.deathKnight, icebound)
                || spell.casting.applyAuraName[2] != AuraType.modDamagePercentTaken)
            return amount;
        const defense = me.state.fighter.defenseSkill;
        float reduction = -amount - 10 + (defense > 400 ? (defense - 400) * 0.15f : 0);
        if (auto glyphed = me.state.auras.find(glyph))
            if (reduction < glyphed.amount[0])
                reduction = glyphed.amount[0];
        return -cast(int) reduction;
    }

    /**
     * The passives that need their holder below 35% health (their `CasterAuraState`, 13: Fiery Payback's 44440 and
     * 44441, "When below 35% health all damage taken is reduced by $s1% and your Pyroblast spell's cast time is
     * reduced": its tooltip) on as this player is there, off as it is not (`Unit::ModifyAuraState`'s passives; the
     * state is worked out as asked here, never set, so the tick looks).
     */
    package(dmangos.world) void healthStatePassives()
    {
        static immutable uint[] passives = [44_440, 44_441];
        if (isWotlk && me.state !is null && me.state.classId == PlayerClass.warlock)
            demonicCircleNear(character);
        else if (isWotlk && me.state !is null && me.state.classId == PlayerClass.paladin)
            auraTalents(character);
        if (me.state is null || me.state.classId != PlayerClass.mage)
            return;
        const values = &me.state.values;
        const below = me.state.alive && values.health * 100UL < values.maxHealth * 35UL;
        foreach (passive; passives)
        {
            if (!me.state.knowsSpell(passive))
                continue;
            auto had = me.state.auras.find(passive);
            if (below && had is null)
                castCustom(passive, me.state.guid);
            else if (!below && had !is null)
                auras.removeAura(had);
        }
    }

    /// Sanctified Wrath: "while affected by Avenging Wrath $s3% of all damage caused bypasses damage reduction effects"
    /// (its tooltip): 57318 (194 and 269) at that share while Avenging Wrath lasts.
    private void sanctifiedWrath(Aura aura, bool apply)
    {
        enum uint avengingWrath = 31_884, bypass = 57_318;
        if (aura.spell.id != avengingWrath)
            return;
        if (!apply)
        {
            if (auto had = me.state.auras.find(bypass))
                auras.removeAura(had);
            return;
        }
        foreach (rank; [53_375u, 53_376])
            if (auto talent = me.state.auras.find(rank))
                castCustom(bypass, me.state.guid, CustomValues([talent.amount[2], talent.amount[2], 0], 0b11));
    }

    /// Rapid Recuperation's buff (56654, 58882): "you gain $56654s1% of your mana every $56654t1 sec" (its tooltip):
    /// a tick's 58883, of no amount of its own, that share of this hunter's mana. True if `aura` was one.
    package(dmangos.world) bool rapidRecuperationTick(Aura aura, size_t i)
    {
        import dmangos.world.core.defines : Power;

        enum uint manaGain = 58_883;
        if (sniperTraining(character, aura, i, standing)) // (wotlkclassprocs)
            return true;
        if (!isWotlk || (aura.spell.id != 56_654 && aura.spell.id != 58_882))
            return false;
        castCustom(manaGain, me.state.guid,
            CustomValues.first(cast(int)(me.state.values.maxPower(Power.mana) * aura.amount[i] / 100)));
        return true;
    }

    /// Shattered Barrier: "Gives your Ice Barrier spell a $h% chance to freeze all enemies within $55080a1 yds for
    /// $55080d when it is destroyed" (its tooltip): this mage's Ice Barrier broke or was dispelled.
    package(dmangos.world) void shatteredBarrier()
    {
        enum uint freeze = 55_080;
        static immutable uint[] ranks = [44_745, 54_787];
        foreach (rank; ranks)
            if (auto talent = me.state.auras.find(rank))
            {
                if (uniform01(me.map.random) * 100 < talent.spell.casting.procChance)
                    castCustom(freeze, me.state.guid);
                return;
            }
    }

    /// Sudden Doom's proc at `hit` on `other`: a Blood Strike's or Heart Strike's that landed casts the Death Knight's
    /// best Death Coil there, free (a triggered cast).
    private bool suddenDoom(const ref ProcHit hit, UnitRef other, ref Procs.ProcCast[] casts)
    {
        enum ulong bloodStrike = 0x40_0000, heartStrike = 0x100_0000;
        static immutable uint[] deathCoil = [49_895, 49_894, 49_893, 49_892, 47_541, 52_375];
        if (hit.spell is null || !other || !hit.damage
                || !ofFamily(hit.spell, SpellFamily.deathKnight, bloodStrike | heartStrike))
            return false;
        foreach (rank; deathCoil)
            if (me.state.knowsSpell(rank))
            {
                casts ~= Procs.ProcCast(rank, other.combatGuid);
                return true;
            }
        return false;
    }

    /// Annihilation: "there is a $s1% chance that your Obliterate will do its damage without consuming diseases" (its
    /// tooltip): whether this Obliterate keeps them.
    package bool annihilationSpares()
    {
        static immutable uint[] ranks = [51_468, 51_472, 51_473];
        const chance = rankAmount(ranks, 0);
        return isWotlk && chance > 0 && uniform01(me.map.random) * 100 < chance;
    }

    /**
     * The Death Knight's talents on a target's state (their tooltips): Glacier Rot: "Diseased enemies take $s1% more
     * damage from your Icy Touch, Howling Blast and Frost Strike"; Merciless Combat: "Your Icy Touch, Howling Blast,
     * Obliterate and Frost Strike do an additional $s1% damage when striking targets with less than 35% health";
     * Tundra Stalker: "Your spells and abilities deal $s1% more damage to targets infected with Frost Fever"; Rage of
     * Rivendare: "... 2% more damage to targets infected with Blood Plague" (2% a rank); Improved Icy Touch: "Your Icy
     * Touch does an additional $s1% damage"; Blood-Caked Strike: "$50463s1% weapon damage plus ${$50463m1/2}.1% for each
     * of your diseases on the target". Their factor on `spell` at `target` with `diseases` of this player's there.
     */
    package float deathKnightFactor(const(SpellInfo)* spell, UnitRef target, size_t diseases)
    {
        import dmangos.world.spells.modifiers : affects;

        enum ulong icyTouch = 0x2, howlingBlast = 0x2_0000_0000, frostStrike = 0x4_0000_0000,
            obliterate = 0x2_0000_0000_0000, bloodPlague = 0x200_0000_0000_0000, frostFever = 0x400_0000_0000_0000;
        enum uint bloodCakedStrike = 50_463;
        static immutable uint[] glacierRot = [49_471, 49_790, 49_791], mercilessCombat = [49_024, 49_538],
            tundraStalker = [49_202, 50_127, 50_128, 50_129, 50_130], rageOfRivendare = [50_117, 50_118, 50_119,
            50_120, 50_121], improvedIcyTouch = [49_175, 50_031, 51_456];
        if (!isWotlk || !target || !ofFamily(spell, SpellFamily.deathKnight))
            return 1;
        float factor = 1;
        if (spell.id == bloodCakedStrike)
            factor *= 1 + diseases * 0.5f; // (each disease half the strike's weapon share again: 12.5% of 25%)
        enum ulong bloodBoil = 0x4_0000;
        if (diseases && ofFamily(spell, SpellFamily.deathKnight, bloodBoil)) // "Deals additional damage to targets
            factor *= 1.5f; // infected with Blood Plague or Frost Fever" (how much, by TrinityCore)
        const frost = ofFamily(spell, SpellFamily.deathKnight, icyTouch | howlingBlast | frostStrike);
        if (frost && diseases)
            factor *= 1 + rankAmount(glacierRot, 0) / 100.0f;
        if ((frost || ofFamily(spell, SpellFamily.deathKnight, obliterate)) && target.healthPercent < 35)
            factor *= 1 + rankAmount(mercilessCombat, 0) / 100.0f;
        if (ofFamily(spell, SpellFamily.deathKnight, icyTouch))
            factor *= 1 + rankAmount(improvedIcyTouch, 0) / 100.0f;
        // (Tundra Stalker's and Rage of Rivendare's on the spells of their masks, which leave out the diseases)
        if (familyAuraOn(target, SpellFamily.deathKnight, frostFever, own: true))
            foreach (rank; tundraStalker)
                if (auto talent = me.state.auras.find(rank))
                    if (affects(talent, 0, *spell))
                        factor *= 1 + talent.amount[0] / 100.0f;
        if (familyAuraOn(target, SpellFamily.deathKnight, bloodPlague, own: true))
            foreach (r, rank; rageOfRivendare)
                if (auto talent = me.state.auras.find(rank))
                    if (affects(talent, 0, *spell))
                        factor *= 1 + 2 * (r + 1) / 100.0f;
        return factor;
    }

    /**
     * A Death Knight's `hit` at `victim` (`wotlkVictimProcs`): Necrosis: "Your auto attacks deal an additional $s1%
     * Shadow damage" (51460); Blood-Caked Blade: "Your auto attacks have a $h% chance to cause a Blood-Caked Strike"
     * (50463); Unholy Blight: "Causes the victims of your Death Coil to be surrounded by a vile swarm of unholy
     * insects, taking $49194s1% of the damage done by the Death Coil over $50536d" (their tooltips).
     */
    private void deathKnightDamageDealt(UnitRef victim, const ref ProcHit hit)
    {
        enum uint necrosisDamage = 51_460, bloodCakedStrike = 50_463, unholyBlight = 49_194, blightDamage = 50_536;
        enum uint plagueDamage = 50_526;
        enum ulong deathCoil = 0x2000, disease = 0x800_0000_0000; // (Blood Plague's and Frost Fever's)
        static immutable uint[] wanderingPlague = [49_217, 49_654, 49_655];
        static immutable uint[] necrosis = [51_459, 51_462, 51_463, 51_464, 51_465], bloodCaked = [49_219, 49_627,
            49_628];
        import dmangos.world.core.defines : deathKnight;

        if (!hit.damage || !victim || !victim.alive || me.state.classId != deathKnight)
            return;
        if (hit.spell is null) // a swing
        {
            if (const share = rankAmount(necrosis, 0))
                castCustom(necrosisDamage, victim.combatGuid, CustomValues.first(cast(int)(hit.damage * share / 100)));
            foreach (rank; bloodCaked)
                if (auto talent = me.state.auras.find(rank))
                {
                    if (uniform01(me.map.random) * 100 < talent.spell.casting.procChance)
                        castCustom(bloodCakedStrike, victim.combatGuid);
                    break;
                }
            return;
        }
        if (ofFamily(hit.spell, SpellFamily.deathKnight, disease))
            if (const share = rankAmount(wanderingPlague, 0)) // Wandering Plague: "When your diseases damage an enemy,
            {                                                 // there is a chance equal to your melee critical strike
                                                              // chance that they will cause $s1% additional damage
                                                              // to the target and all enemies within 8 yards" (50526)
                if (uniform01(me.map.random) * 100 < me.state.chances.critShown)
                    castCustom(plagueDamage, victim.combatGuid,
                        CustomValues.first(cast(int)(hit.damage * share / 100)));
            }
        if (ofFamily(hit.spell, SpellFamily.deathKnight, deathCoil))
            if (auto talent = me.state.auras.find(unholyBlight))
                castCustom(blightDamage, victim.combatGuid, CustomValues.first(cast(int)(hit.damage
                    * talent.amount[0] / 100 * (100 + glyph(character, 63_332)) / 100 / ticksOf(blightDamage))));
    }

    /// The amount of effect `i` of this player's rank of a talent of `ranks` (0: none).
    private int rankAmount(const uint[] ranks, size_t i)
    {
        foreach (rank; ranks)
            if (auto talent = me.state.auras.find(rank))
                return talent.amount[i];
        return 0;
    }

    /// Whether `target` has a druid's aura of `flag` (this player's own, if `own`).
    private bool druidAuraOn(UnitRef target, ulong flag, bool own)
    {
        return familyAuraOn(target, SpellFamily.druid, flag, own);
    }

    /// Whether `target` has an aura of `family` and `flag` (this player's own, if `own`).
    private bool familyAuraOn(UnitRef target, SpellFamily family, ulong flag, bool own)
    {
        if (auto set = aurasOf(target))
            foreach (aura; set.list)
                if ((!own || aura.caster == me.state.guid) && ofFamily(aura.spell, family, flag))
                    return true;
        return false;
    }

    private bool bleedingOn(UnitRef unit)
    {
        if (auto set = aurasOf(unit))
            foreach (aura; set.list)
                if (aura.spell.isBleed)
                    return true;
        return false;
    }

    /**
     * Honor Among Thieves: "When anyone in your group critically hits with a damage or healing spell or ability, you
     * have a $s1% chance to gain a combo point on your current target. This effect cannot occur more than once every
     * second" (its tooltip): its party aura's proc (52916) reached this rogue; 51699's combo point at its target.
     */
    private void honorAmongThieves()
    {
        import core.time : seconds;

        enum uint comboPoint = 51_699;
        if (env.now() < honorReady)
            return;
        foreach (rank; [51_701u, 51_700, 51_698])
            if (auto talent = me.state.auras.find(rank))
                if (talent.caster == me.state.guid)
                {
                    const target = me.state.values.target;
                    if (!target || uniform01(me.map.random) * 100 >= talent.amount[0])
                        return;
                    honorReady = env.now() + 1.seconds;
                    castCustom(comboPoint, target);
                    return;
                }
    }

    /// Taunt's cooldown ends (Vigilance's holder struck: `wotlkDummyEffect`).
    package(dmangos.world) void tauntReady()
    {
        enum uint taunt = 355;
        if (!spells.cooldowns.ready(taunt))
            spells.cooldowns.clear(taunt);
    }

    /// This player's spell `hit` struck `victim` (`ClassRules.victimAuraProcs`): Vampiric Touch's Replenishment.
    private void wotlkVictimProcs(UnitRef victim, const ref ProcHit hit)
    {
        enum ulong mindBlast = 0x2000;
        cryptFever(victim, hit);
        unrelentingAssault(victim, hit);
        staticShock(victim, hit);
        warlockDamageDealt(victim, hit);
        deathKnightDamageDealt(victim, hit);
        if (hit.spell !is null && ofFamily(hit.spell, SpellFamily.paladin, 0x2_0000_0000_0000)) // (Divine Storm)
            stormDealt += hit.damage;
        if (hit.spell is null || !hit.damage || !ofFamily(hit.spell, SpellFamily.priest, mindBlast))
            return;
        if (auto set = aurasOf(victim))
            foreach (aura; set.list)
                if (aura.caster == me.state.guid && ofFamily(aura.spell, SpellFamily.priest, vampiricTouchFamily))
                    return replenish();
    }

    /**
     * An aura of this player's began (`apply`) or ended (`ClassRules.auraChanged`): Kill Command's three charges on its
     * pet; Vigilance's on its holder: "reducing their damage taken by $s1% and transfers $<threat>% of the threat they
     * cause to you" (68066's 3% less taken while it lasts, 59665's redirect of a tenth to its warrior).
     */
    private void wotlkAuraChanged(Aura aura, bool apply)
    {
        overkill(aura, apply);
        druidAuraChanged(aura, apply);
        sanctifiedWrath(aura, apply);
        if (apply && (aura.spell.id == 35_098 || aura.spell.id == 35_099)) // Rapid Killing's buff: Rapid Recuperation,
            foreach (rank; [[53_228u, 56_654], [53_232u, 58_882]])       // "you gain $56654s1% of your mana every
                if (me.state.auras.find(rank[0]))                        // $56654t1 sec for $56654d when you gain
                    castCustom(rank[1], me.state.guid);                  // Rapid Killing" (its tooltip)
        enum uint killCommand = 34_026, petBonus = 58_914, vigilance = 50_720, vigilanceThreat = 59_665;
        enum uint vigilanceGuard = 68_066;
        enum charges = 3; // "${$34027M1*3}%"
        if (apply && aura.has(AuraType.openStable)) // Call Stabled Pet: the stable's list, by the player itself
            return pets.sendStableList(me.state.guid);
        if (apply && aura.spell.id == 48_020) // Demonic Circle: Teleport: "Teleports you to your Demonic Circle and
            if (auto circle = me.map.findObject(effects.slotObject(0))) // removes all snare effects" (its aura)
                travel.commandTeleport(me.state.mapId, circle.position);
        enum uint clearcasting = 12_536, presenceOfMind = 12_043;
        if (apply && (aura.spell.id == clearcasting || aura.spell.id == presenceOfMind)) // Arcane Potency: "Increases
            foreach (rank; [[31_572u, 57_531], [31_571u, 57_529]]) // the critical strike chance of your next damaging
                if (me.state.auras.find(rank[0]))                  // spell by $s1% after gaining Clearcasting or
                {                                                  // Presence of Mind"
                    castCustom(rank[1], me.state.guid);
                    return;
                }
        enum uint honorSignal = 52_916;
        if (apply && aura.spell.id == honorSignal)
            return honorAmongThieves();
        enum uint savageRoar = 52_610, roarBonus = 62_071, instincts = 61_336, instinctsHealth = 50_322, seed = 48_504;
        // Their effects, which no data of theirs names, while they last: Savage Roar's damage (62071), Survival
        // Instincts' health (and the presences': `presenceChanged`).
        static immutable uint[2][] companions = [[savageRoar, roarBonus], [instincts, instinctsHealth]];
        if (presenceChanged(aura, apply))
            return;
        uint companion;
        foreach (ref c; companions)
            if (c[0] == aura.spell.id)
                companion = c[1];
        if (companion)
        {
            if (!apply)
            {
                if (auto gone = me.state.auras.find(companion))
                    auras.removeAura(gone);
                return;
            }
            // Survival Instincts: "grants you $s1% of your maximum health for $d ... After the effect expires, the
            // health is lost": 50322's more maximum health and that much healed
            const health = cast(int)(me.state.values.maxHealth * aura.amount[0] / 100);
            castCustom(companion, me.state.guid, companion == instinctsHealth ? CustomValues.first(health) : CustomValues.init);
            if (auto made = me.state.auras.find(companion)) // (Savage Roar's: as long as the finisher's by its points)
            {
                made.duration = aura.duration;
                made.maxDuration = aura.maxDuration;
                me.state.auras.writeSlot(made, me.state.values);
            }
            return;
        }
        if (apply && (aura.spell.id == seed || aura.spell.id == 34_477 || aura.spell.id == 57_934))
            aura.charges = 1; // Living Seed: "will bloom when the target is next attacked"; Misdirection's next attack
        enum uint tidalForce = 55_198, tidalStacks = 55_166;
        if (apply && aura.spell.id == tidalForce) // "Increases the critical effect chance ... by $55198s1%. Each
        {                                         // critical heal reduces the chance by 20%": 3 stacks of 55166's 20
            castCustom(tidalStacks, me.state.guid);
            if (auto stacks = me.state.auras.find(tidalStacks))
            {
                stacks.charges = 0; // (its stacks spent by the crits, not its charge by the first heal)
                stacks.stacks = 3;
                me.state.auras.writeSlot(stacks, me.state.values);
            }
            return;
        }
        if (aura.spell.id == vigilance)
        {
            if (!apply) // (its share of damage, which Blessing of Sanctuary and Renewed Hope give too)
            {
                if (auto guard = guardedOtherwise(character) ? null : me.state.auras.find(vigilanceGuard))
                    auras.removeAura(guard);
                return;
            }
            if (apply && aura.caster != me.state.guid)
            {
                castCustom(vigilanceGuard, me.state.guid);
                castCustom(vigilanceThreat, aura.caster);
            }
            return;
        }
        if (aura.spell.id != killCommand || !apply)
            return;
        if (auto pet = pets.ownPet)
        {
            castCustom(petBonus, pet.guid);
            if (auto bonus = pet.auras.find(petBonus))
            {
                bonus.charges = charges;
                pet.auras.showCharges(bonus, pet.values);
            }
        }
    }
}
