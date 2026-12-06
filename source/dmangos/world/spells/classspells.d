/**
 * The class abilities whose behaviour is code, not data (CMaNGOS's spell-family cases in `SpellEffects.cpp`,
 * `SpellAuras.cpp`, `Spell.cpp` and `UnitAuraProcHandler.cpp`; the class spell scripts bound by `spell_scripts`
 * are in `dmangos.content.spells`: Execute, Life Tap, Preparation, Vanish). Mixed into `dmangos.world.character.Character`; the cast pipeline calls in
 * at a few points: a cast's checks (`classCastCheck`), an effect's damage (`classSchoolDamage`), a dummy or script
 * effect (`classDummyEffect`), after the effects (`classAfterEffects`), an aura's amounts and its coming and going
 * (`classAuraValues`, `classAuraChanged`), and the procs (`classProcTrigger`, `classDummyProc`, `classScriptProc`).
 *
 * Auras replace each other as CMaNGOS's stacking rules have it for class spells: one aura of an exclusive kind from
 * each caster (a seal, a blessing, a paladin aura, an aspect, a sting, a curse, a mage armor: `exclusiveKind`), and a
 * helpful spell's higher rank over its lower one.
 *
 * By class:
 * $(UL
 * $(LI Warrior: Revenge and Overpower after a dodge, a parry or a block (the aura states and reactive timers),
 *   Bloodthirst's attack power damage and its healing aura, Deep Wounds' bleed of the weapon's damage, Sweeping
 *   Strikes' second blow, Retaliation (not from behind).)
 * $(LI Paladin: Judgement's aura state while a seal lasts, Seal of Righteousness' holy damage
 *   by the weapon's speed, Judgement of Command (half unless stunned), Holy Shock (a heal or a blast), Holy Light
 *   and Flash of Light (their heals), Judgement of Light and of Wisdom (the striker healed or given mana),
 *   Forbearance, Hammer of Wrath under a fifth of health, Illumination's mana back, Blessing of Light.)
 * $(LI Warlock: Conflagrate (needs and consumes Immolate), Nightfall's Shadow Trance, Curse of Doom not at players.)
 * $(LI Mage: Cold Snap, Ignite, Combustion, Master of Elements, Shatter against frozen targets, Mana Shield's bonus,
 *   Improved Blizzard's chill.)
 * $(LI Rogue: Rupture's attack power, Ambush's bonus, Blade Flurry's second blow, Ruthlessness' and Seal Fate's
 *   points after the move; Vanish's
 *   Stealth (a script's call: `hostCastHighestRank`).)
 * $(LI Priest: Weakened Soul, Holy Nova's heal, Vampiric Embrace, Blessed Recovery, Touch of Weakness, Shadowguard.)
 * $(LI Druid: Ferocious Bite's extra energy, Rip's attack power, Swiftmend, Enrage, Frenzied Regeneration.)
 * $(LI Shaman: Lightning Shield's ranks, Flametongue (weapon and totem) by the weapon's speed, Healing Way,
 *   Stormstrike's charges.)
 * $(LI Hunter: Counterattack after a parry, Mongoose Bite after a dodge, Wyvern Sting's poison as it wakes.)
 * )
 * And every class's Add Target Trigger talents (Frostbite, Improved Scorch, Shadow Weaving, Relentless Strikes):
 * `targetTriggers`.
 */
module dmangos.world.spells.classspells;

import dmangos.world.spells.aurastate;
import dmangos.world.combat : MeleeDamage, MeleeHitOutcome;
import dmangos.world.core.defines : PlayerClass;
import dmangos.world.spells : SpellInfo;
import dmangos.world.combat.unit : UnitKind, UnitRef;

/// `SpellFamilyName`.
enum SpellFamily : uint
{
    generic = 0,
    mage = 3,
    warrior = 4,
    warlock = 5,
    priest = 6,
    druid = 7,
    rogue = 8,
    hunter = 9,
    paladin = 10,
    shaman = 11,
    potion = 13,
    deathKnight = 15, /// 3.3.5a's
}

/// A cast's own amounts for its effects (`CastCustomSpell`'s base points): `values[i]` for each effect with its bit in
/// `which`; the others as the spell has them.
struct CustomValues
{
    int[3] values;
    ubyte which;
    bool alwaysHits; /// `TRIGGERED_IGNORE_HIT_CALCULATION`: no hit roll (a judgement)
    const(SpellInfo)* by; /// the aura whose proc cast it (`m_triggeredByAuraSpell`), its missile's flight over too

    /// Just effect 0's.
    static CustomValues first(int value) pure nothrow @nogc @safe
    {
        return CustomValues([value, 0, 0], 1);
    }

    /// Whether effect `i` has one.
    bool has(size_t i) const pure nothrow @nogc @safe
    {
        return (which & (1 << i)) != 0;
    }
}

/// `SpellEntry::IsFitToFamily`: a spell of `family` (with one of `mask`'s bits, if given).
bool ofFamily(const(SpellInfo)* spell, SpellFamily family, ulong mask = 0) pure nothrow @nogc @safe
{
    return spell.casting.spellFamilyName == family && (mask == 0 || (spell.casting.spellFamilyFlags & mask) != 0);
}

private enum isTbc = imported!"dmangos.clientversion".isTbc;
private enum isWotlk = imported!"dmangos.clientversion".isWotlk;

/// `IsSealSpell`: a paladin's seal (every seal has one of these family flags, and no other paladin spell; 2.4.3's
/// Seal of Blood has 0x40000000000: TBC-DB's `spell_group` 5).
bool isSeal(const(SpellInfo)* spell) pure nothrow @nogc @safe
{
    return ofFamily(spell, SpellFamily.paladin, 0x000000000A000200 | (isTbc ? 0x40000000000 : 0));
}

/**
 * The kinds of aura of which a unit has one from each caster (CMaNGOS's `GetSpellSpecific`, `SPELL_SEAL` and the
 * rest): a new one puts out the other.
 */
enum ExclusiveKind : ubyte
{
    none,
    seal,
    blessing,
    paladinAura,
    aspect,
    sting,
    curse,
    mageArmor,
}

/// The exclusive kind of `spell`'s aura.
ExclusiveKind exclusiveKind(const(SpellInfo)* spell) pure nothrow @safe
{
    import dmangos.world.spells.ids : SpellEffect;

    enum uint dispelCurse = 2, dispelPoison = 4;
    switch (spell.casting.spellFamilyName)
    {
    case SpellFamily.paladin:
        if (isSeal(spell))
            return ExclusiveKind.seal;
        // (2.4.3's Blessing of Salvation has 0x100, its others 0x10000000: TBC-DB's `spell_group` 7)
        if (spell.casting.spellFamilyFlags & (0x10000000 | (isTbc ? 0x100 : 0)))
            return ExclusiveKind.blessing;
        if (spell.hasEffect(SpellEffect.applyAreaAuraParty) || spell.hasEffect(SpellEffect.applyAreaAuraRaid))
            return ExclusiveKind.paladinAura;
        return ExclusiveKind.none;
    case SpellFamily.hunter:
        if (spell.casting.dispel == dispelPoison)
            return ExclusiveKind.sting;
        enum uint aspectOfTheWildIcon = 266;
        // (2.4.3's Aspect of the Viper has 0x4000000000000: TBC-DB's `spell_group` 10)
        if ((spell.casting.spellFamilyFlags & (0x380000 | (isTbc ? 0x4000000000000 : 0)))
                || spell.casting.spellIconId == aspectOfTheWildIcon)
            return ExclusiveKind.aspect;
        return ExclusiveKind.none;
    case SpellFamily.warlock:
        return spell.casting.dispel == dispelCurse ? ExclusiveKind.curse : ExclusiveKind.none;
    case SpellFamily.mage:
        // Frost and Ice Armor (0x2000000), Mage Armor (0x10000000); not 0x80000, every frost spell's (Ice Barrier's).
        // (2.4.3's Molten Armor has 0x40000: TBC-DB's `spell_group` 13)
        return spell.casting.spellFamilyFlags & (0x12000000 | (isTbc ? 0x40000 : 0)) ? ExclusiveKind.mageArmor
            : ExclusiveKind.none;
    case SpellFamily.generic:
        enum uint aspectOfTheBeastIcon = 1510; // (the data leaves it out of the hunter's family)
        return spell.casting.spellIconId == aspectOfTheBeastIcon && spell.casting.name.length > 6
            && spell.casting.name[0 .. 6] == "Aspect" ? ExclusiveKind.aspect : ExclusiveKind.none;
    default:
        return ExclusiveKind.none;
    }
}

/// Seed of Corruption's ranks (2.4.3's one, 3.3.5a's three) and their explosions.
private static immutable uint[2][] seedBursts = [[27_243, 27_285]]
    ~ (isWotlk ? cast(uint[2][]) [[47_835, 47_833], [47_836, 47_834]] : null);

/// The explosion of a Seed of Corruption rank (`spell`); 0: not one.
uint seedBurstOf(uint spell) pure nothrow @safe
{
    return isTbc ? rankSpell(seedBursts, spell) : 0;
}

/// The spell of `table` for `rank` (a rank of a talent or spell, as CMaNGOS lists them); 0 if none.
uint rankSpell(const(uint[2])[] table, uint rank) pure nothrow @nogc @safe
{
    foreach (ref row; table)
        if (row[0] == rank)
            return row[1];
    return 0;
}

/// Seal of Righteousness' ranks, and the holy damage each deals on a swing (`HandleDummyAuraProc`).
static immutable uint[2][] sealOfRighteousnessDamage = [[20154, 25742], [21084, 25741], [20287, 25740],
    [20288, 25739], [20289, 25738], [20290, 25737], [20291, 25736], [20292, 25735], [20293, 25713]] ~ (isTbc ? cast(uint[2][]) [[27155, 27156]] : null);
/// Judgement of Light's ranks and the heal of its striker; Judgement of Wisdom's and the mana
/// (`spell_judgement_of_light_intermediate`, `spell_judgement_of_wisdom_intermediate`).
static immutable uint[2][] judgementOfLightHeal = [[20185, 20267], [20344, 20341], [20345, 20342], [20346, 20343]] ~ (isTbc ? cast(uint[2][]) [[27162, 27163]] : null);
static immutable uint[2][] judgementOfWisdomMana = [[20186, 20268], [20354, 20352], [20355, 20353]] ~ (isTbc ? cast(uint[2][]) [[27164, 27165]] : null);
/// Holy Shock's ranks: the blast at an enemy, the heal of a friend.
static immutable uint[2][] holyShockHurt = [[20473, 25912], [20929, 25911], [20930, 25902]] ~ (isTbc ? cast(uint[2][]) [[27174, 27176], [33072, 33073]] : null);
static immutable uint[2][] holyShockHeal = [[20473, 25914], [20929, 25913], [20930, 25903]] ~ (isTbc ? cast(uint[2][]) [[27174, 27175], [33072, 33074]] : null);
/// Ignite's ranks and the share of the crit it burns for a tick, in hundredths.
static immutable uint[2][] igniteShare = [[11119, 4], [11120, 8], [12846, 12], [12847, 16], [12848, 20]];
/// Deep Wounds' ranks and the share of the weapon's average damage it bleeds, in hundredths.
static immutable uint[2][] deepWoundsShare = [[12834, 20], [12849, 40], [12867, 60]];
/// Bloodthirst's ranks and the aura that heals on the next hits.
static immutable uint[2][] bloodthirstAura = [[23881, 23885], [23892, 23886], [23893, 23887], [23894, 23888]] ~ (isTbc ? cast(uint[2][]) [[25251, 25252], [30335, 30339]] : null);
/// Lightning Shield's ranks and the damage of a charge (`HandleProcTriggerSpellAuraProc`: the data's is no spell).
static immutable uint[2][] lightningShieldDamage = [[324, 26364], [325, 26365], [905, 26366], [945, 26367],
    [8134, 26369], [10431, 26370], [10432, 26363]] ~ (isTbc ? cast(uint[2][]) [[25469, 26371], [25472, 26372]] : null);
/// Holy Nova's ranks and its heal of the party (`Spell::Prepare`'s triggered spell).
static immutable uint[2][] holyNovaHeal = [[15237, 23455], [15430, 23458], [15431, 23459], [27799, 27803],
    [27800, 27804], [27801, 27805], [25331, 25329]];
/// Touch of Weakness' ranks and its curse on the striker.
static immutable uint[2][] touchOfWeaknessCurse = [[2652, 2943], [19261, 19249], [19262, 19251], [19264, 19252],
    [19265, 19253], [19266, 19254]] ~ (isTbc ? cast(uint[2][]) [[25461, 25460]] : null);
/// Wyvern Sting's ranks and the poison that follows the sleep.
static immutable uint[2][] wyvernStingPoison = [[19386, 24131], [24132, 24134], [24133, 24135]] ~ (isTbc ? cast(uint[2][]) [[27068, 27069]] : null);
/// Blessed Recovery's ranks and its heal.
static immutable uint[2][] blessedRecoveryHeal = [[27811, 27813], [27815, 27817], [27816, 27818]];
/// Judgement of Command's damage, by rank (CMaNGOS's `spell_judgement_of_command`; spell_template gives them no family).
static immutable uint[] judgementOfCommandDamage = [20467u, 20963, 20964, 20965, 20966] ~ (isTbc ? [27171u] : null);
/// Shatter's override script numbers and the crit chance each adds against a frozen target (`spell_shatter_mage`).
static immutable uint[2][] shatterCrit = [[849, 10], [910, 20], [911, 30], [912, 40], [913, 50]];

/// Spells the precast of another's leaves behind (`Spell::Prepare`'s `AddPrecastSpell`).
enum : uint
{
    spellWeakenedSoul = 6788,
    spellForbearance = 25771,
    spellRecentlyBandaged = 11196,
}

/// `REACTIVE_TIMER_START`: how long a reactive state (a dodge, a parry, a block) lasts, in milliseconds.
enum int reactiveTime = 4000;

/**
 * A swing landed on `victim`, or did not (CMaNGOS's `Unit::ProcDamageAndSpell` aura state part): a player who
 * dodged, parried or blocked may use what needs it (Revenge, Overpower's warrior, Counterattack, Mongoose Bite)
 * for a while; a warrior whose swing was dodged gets a combo point on the dodger for Overpower.
 */
void swingReactions(UnitRef attacker, UnitRef victim, const ref MeleeDamage d)
{
    if (victim.kind == UnitKind.player)
        victim.session.classRules.swingDefended(d.outcome);
    if (attacker.kind == UnitKind.player && victim)
        attacker.session.classRules.swingDodgedBy(victim.combatGuid, d.outcome);
}

/// See the module documentation.
final class ClassRules
{
    import dmangos.world.spells.ids : SpellEffect;
    import dmangos.world.spells.procs : Procs;
    import dmangos.world.character : Character;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.social.group : Groups;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private Character me;

    // What it uses of the world, handed at construction.
    private WorldContext context;
    private WorldEnvironment env;
    private Groups groups;

    ///
    this(Character me, WorldContext context, WorldEnvironment env, Groups groups)
    {
        this.me = me;
        this.context = context;
        this.env = env;
        this.groups = groups;
    }

    import std.algorithm.comparison : min;
    import std.algorithm.searching : canFind;
    import std.random : uniform01;
    import dmangos.world.spells.aurastate;
    import dmangos.world.spells.auras : Aura, AuraSet, AuraType;
    import dmangos.world.spells.classspells;
    import dmangos.world.combat : AttackType, MeleeHitOutcome;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.core.defines : PlayerClass;
    import dmangos.world.spells.procs : ProcEx, ProcHit;
    import dmangos.world.combat.relations : canAttack;
    import dmangos.world.spells.casting : SpellCastResult, SpellMissInfo, SpellTargets, TargetFlags;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.combat.unit : UnitKind, UnitRef;
    import dmangos.world.objects.updatefields;

    // -----------------------------------------------------------------------
    // Aura states and the reactive timers
    // -----------------------------------------------------------------------

    package int[5] reactiveLeft; // ms left of each `ReactiveKind`

    package enum ReactiveKind
    {
        defense,
        hunterParry,
        overpower,
        crit,       /// 2.4.3: a warrior's crit (Rampage)
        hunterCrit, /// 2.4.3: a hunter's crit (Kill Command)
    }

    /// Whether this player has `state` now.
    package(dmangos.world) bool hasAuraState(AuraState state)
    {
        return unitHoldsAuraState(UnitRef.of(me), state);
    }

    /**
     * Whether `unit` holds `state` for this player's spells: its field's (`UNIT_FIELD_AURASTATE`), 2.4.3's under 35%
     * of its health, or its auras' (`holdsAuraState`: Faerie Fire, this player's Immolate, a Rejuvenation ...).
     */
    package(dmangos.world) bool unitHoldsAuraState(UnitRef unit, AuraState state)
    {
        import dmangos.world.spells.aurastate : holdsAuraState;

        if (!unit)
            return false;
        ref const values = unit.kind == UnitKind.creature ? unit.creature.values : unit.session.player.values;
        uint[] ids, families;
        ulong[] flags, casters;
        if (state >= AuraState.faerieFire)
            if (auto set = aurasOf(unit))
                foreach (aura; set.list)
                {
                    ids ~= aura.spell.id;
                    families ~= aura.spell.casting.spellFamilyName;
                    flags ~= aura.spell.casting.spellFamilyFlags;
                    casters ~= aura.caster;
                }
        const health = healthOf(unit);
        return holdsAuraState(state, values.get!UNIT_FIELD_AURASTATE, health[0], health[1], ids, families, flags,
            casters, me.player.guid);
    }

    /**
     * `Unit::ModifyAuraState`: `state` on or off. As one goes, so do the auras that needed it (their spell's
     * `CasterAuraState`).
     */
    package(dmangos.world) void modifyAuraState(AuraState state, bool on)
    {
        const before = me.player.values.get!UNIT_FIELD_AURASTATE, after = withAuraState(before, state, on);
        if (before == after)
            return;
        me.player.values.set!UNIT_FIELD_AURASTATE(after);
        // (not Rampage's own buff, which only its cast needed the crit for)
        if (!on && state != AuraState.crit && state != AuraState.victoryRush)
            foreach (aura; me.player.auras.list.dup)
                if (aura.spell.casterAuraState == state)
                    me.auras.removeAura(aura);
        me.flushPlayerChanges();
    }

    /// A swing at this player was dodged, parried or blocked: see `swingReactions`.
    private void swingDefended(MeleeHitOutcome outcome)
    {
        if (me.player is null)
            return;
        const classId = me.player.data.classId;
        if ((outcome == MeleeHitOutcome.dodge && classId != PlayerClass.rogue) // the rogue's Riposte is not this
                || (outcome == MeleeHitOutcome.parry && classId != PlayerClass.hunter) || outcome == MeleeHitOutcome.block)
            startReactive(ReactiveKind.defense);
        else if (outcome == MeleeHitOutcome.parry)
            startReactive(ReactiveKind.hunterParry);
    }

    /// This player's swing at `victim` had `outcome`: see `swingReactions`.
    package(dmangos.world) void swingDodgedBy(ulong victim, MeleeHitOutcome outcome)
    {
        if (me.player is null || outcome != MeleeHitOutcome.dodge || me.player.data.classId != PlayerClass.warrior)
            return;
        me.spells.addComboPoints(victim, 1);
        reactiveLeft[ReactiveKind.overpower] = reactiveTime;
    }

    private void startReactive(ReactiveKind kind)
    {
        modifyAuraState(reactiveState(kind), true);
        reactiveLeft[kind] = reactiveTime;
    }

    private static AuraState reactiveState(ReactiveKind kind)
    {
        final switch (kind)
        {
        case ReactiveKind.defense, ReactiveKind.overpower: return AuraState.defense;
        case ReactiveKind.hunterParry: return AuraState.hunterParry;
        case ReactiveKind.crit: return AuraState.crit;
        case ReactiveKind.hunterCrit: return AuraState.victoryRush; // (AURA_STATE_HUNTER_CRIT_STRIKE, the same 10)
        }
    }

    /**
     * 2.4.3: this player struck a critical blow: a warrior may Rampage ("only after scoring a critical hit"), a hunter
     * use Kill Command ("only after the Hunter lands a critical strike"), for the reactive time (the cores' four
     * seconds: the tooltips give none).
     */
    package(dmangos.world) void landedCrit()
    {
        if (me.player is null)
            return;
        if (me.player.data.classId == PlayerClass.warrior)
            startReactive(ReactiveKind.crit);
        else if (me.player.data.classId == PlayerClass.hunter)
            startReactive(ReactiveKind.hunterCrit);
    }

    /// Each tick: the reactive states' time (`Unit::UpdateReactives`: each ends four seconds on; all at death).
    package(dmangos.world) void updateReactives(int ms)
    {
        if (me.player is null)
            return;
        const dead = !me.player.alive;
        foreach (kind; 0 .. reactiveLeft.length)
        {
            if (reactiveLeft[kind] <= 0)
                continue;
            reactiveLeft[kind] = dead ? 0 : reactiveLeft[kind] - ms;
            if (reactiveLeft[kind] > 0)
                continue;
            final switch (cast(ReactiveKind) kind)
            {
            case ReactiveKind.defense:
                modifyAuraState(AuraState.defense, false);
                break;
            case ReactiveKind.hunterParry:
                modifyAuraState(AuraState.hunterParry, false);
                break;
            case ReactiveKind.overpower:
                if (me.player.data.classId == PlayerClass.warrior)
                    me.spells.clearComboPoints();
                break;
            case ReactiveKind.crit, ReactiveKind.hunterCrit:
                modifyAuraState(reactiveState(cast(ReactiveKind) kind), false);
                break;
            }
        }
    }

    // -----------------------------------------------------------------------
    // Casts with their own amounts (`CastCustomSpell`)
    // -----------------------------------------------------------------------

    package CustomValues pendingCustom; /// for the next `Casting` made (`castSpell`)
    package CustomValues effectCustom;  /// the cast whose effects are being done has these

    /// `effectCustom` is `custom` now (a cast's effects begin); what it was, to be put back after.
    package CustomValues swapCustom(CustomValues custom)
    {
        auto outer = effectCustom;
        effectCustom = custom;
        return outer;
    }

    /// `spell` cast triggered at `targets`, its effects' amounts `custom`'s where it has them.
    package(dmangos.world) SpellCastResult castCustom(const(SpellInfo)* spell, SpellTargets targets, CustomValues custom)
    {
        pendingCustom = custom;
        scope (exit)
            pendingCustom = CustomValues.init;
        return me.spells.castSpell(spell, targets, true, 0);
    }

    /// ditto, by id, at a unit (0: itself).
    package(dmangos.world) SpellCastResult castCustom(uint spellId, ulong target, CustomValues custom = CustomValues.init)
    {
        const spell = env.worldData.spells.spell(spellId);
        if (spell is null || me.player is null)
            return SpellCastResult.unknown;
        return castCustom(spell, SpellTargets(TargetFlags.unit, target ? target : me.player.guid), custom);
    }

    // -----------------------------------------------------------------------
    // Units and their auras
    // -----------------------------------------------------------------------

    /// The auras of a unit here.
    private AuraSet* aurasOf(UnitRef unit)
    {
        final switch (unit.kind)
        {
        case UnitKind.none:
            return null;
        case UnitKind.player:
            return unit.session.player is null ? null : &unit.session.player.auras;
        case UnitKind.creature:
            return &unit.creature.auras;
        }
    }

    /// The aura goes from `unit` (its effects end, everyone is told).
    private void takeAuraFrom(UnitRef unit, Aura aura)
    {
        final switch (unit.kind)
        {
        case UnitKind.none:
            return;
        case UnitKind.player:
            return unit.session.auras.removeAura(aura);
        case UnitKind.creature:
            unit.creature.loseAura(aura, me.map);
            me.map.flushObjectChanges(unit.creature);
            return;
        }
    }

    /// The first aura on `unit` from `caster` (0: anyone's) of a spell of `family` with a flag of `mask`, and an
    /// effect of `type`; null if none.
    private Aura familyAuraOn(UnitRef unit, SpellFamily family, ulong mask, AuraType type, ulong caster = 0)
    {
        if (auto set = aurasOf(unit))
            foreach (aura; set.list)
                if (ofFamily(aura.spell, family, mask) && aura.has(type) && (caster == 0 || aura.caster == caster))
                    return aura;
        return null;
    }

    /// A unit's health and its maximum.
    private uint[2] healthOf(UnitRef unit)
    {
        final switch (unit.kind)
        {
        case UnitKind.none:
            return [0, 0];
        case UnitKind.player:
            if (unit.session.player is null)
                return [0, 0];
            return [unit.session.player.values.get!UNIT_FIELD_HEALTH, unit.session.player.values.get!UNIT_FIELD_MAXHEALTH];
        case UnitKind.creature:
            return [unit.creature.values.get!UNIT_FIELD_HEALTH, unit.creature.values.get!UNIT_FIELD_MAXHEALTH];
        }
    }

    /// Whether `unit` is one this player may attack (an enemy, not a friend).
    package bool hostileTo(UnitRef unit)
    {
        return unit && unit.combatGuid != me.player.guid && canAttack(me.melee.relatingNow(), unit.relating(), env.clientData,
            groups.sameGroup(me.player.guid, unit.combatGuid)); // as the target checks (design audit A7)
    }

    /// The effect index of `spell`'s first effect that applies an aura of `type`; 3 if none.
    private static size_t effectOfAura(const(SpellInfo)* spell, AuraType type)
    {
        foreach (i; 0 .. 3)
            if (spell.casting.applyAuraName[i] == type)
                return i;
        return 3;
    }

    /// Whether `unit` is frozen (`Unit::isFrozen`: rooted or stunned by a frost spell: Frost Nova, Freeze).
    package static bool frozenForSpellCrit(UnitRef unit)
    {
        if (auto set = unit.auraSet)
            foreach (aura; set.list)
                if (aura.spell.casting.school == 4 && (aura.has(AuraType.modRoot) || aura.has(AuraType.modStun)))
                    return true;
        return false;
    }

    // -----------------------------------------------------------------------
    // Cast checks (`Spell::CheckCast`'s class cases and the class scripts' `OnCheckCast`)
    // -----------------------------------------------------------------------

    /**
     * What the class rules refuse of `spell` at `targets`: a warrior's Overpower without the dodge (its caster aura
     * state, as the client calls it), Conflagrate without the caster's Immolate on the target, Hammer of Wrath at
     * a target over a fifth of its health, Swiftmend without a Rejuvenation or Regrowth to consume, Curse of Doom at
     * a player, Power Infusion on someone under Arcane Power; a dispel at someone with nothing to dispel; a helpful
     * spell its target is immune to (Power Word: Shield under Weakened Soul, a second Divine Shield under Forbearance).
     */
    package SpellCastResult castCheck(const(SpellInfo)* spell, const ref SpellTargets targets)
    {
        auto target = targets.unit && targets.unit != me.player.guid ? me.map.unit(targets.unit) : UnitRef.of(me);
        // Only at the creature types it names (`TargetCreatureType`: Turn Undead at the undead, Hibernate at beasts and
        // dragonkin); a player is a humanoid.
        if (const types = spell.casting.targetCreatureType)
            if (target && target.combatGuid != me.player.guid)
            {
                const type = target.fighter.creatureType;
                if (type && !(types & (1u << (type - 1))))
                    return SpellCastResult.badTargets;
            }
        // Polymorph and the other spells bearing CANT_TARGET_TAPPED may use the caster's own party tap.
        enum uint cantTargetTapped = 0x40;
        if ((spell.attributesEx2 & cantTargetTapped) && target.kind == UnitKind.creature && target.creature.lootRecipient)
        {
            auto group = groups.of(me.player.guid);
            if (!target.creature.tappedBy(me.player.guid, group is null ? 0 : group.id))
                return SpellCastResult.cantCastOnTapped;
        }
        // Conflagrate
        if (ofFamily(spell, SpellFamily.warlock, 0x200) && spell.hasEffect(SpellEffect.schoolDamage))
            if (familyAuraOn(target, SpellFamily.warlock, 0x4, AuraType.periodicDamage, me.player.guid) is null)
                return SpellCastResult.targetAuraState;
        // Hammer of Wrath (its visual: CMaNGOS's way of telling it)
        enum uint hammerOfWrathVisual = 7250;
        if (spell.casting.spellVisual == hammerOfWrathVisual && spell.hasEffect(SpellEffect.schoolDamage))
        {
            if (!target || target.combatGuid == me.player.guid)
                return SpellCastResult.badImplicitTargets;
            const health = healthOf(target);
            if (health[0] > health[1] / 5)
                return SpellCastResult.badTargets;
        }
        // Swiftmend (`spell_swiftmend`)
        enum uint swiftmend = 18562;
        if (spell.id == swiftmend && familyAuraOn(target, SpellFamily.druid, 0x50, AuraType.periodicHeal) is null)
            return SpellCastResult.targetAuraState;
        // Curse of Doom (`spell_curse_of_doom`)
        enum uint curseOfDoom = 603;
        if (spell.id == curseOfDoom && target.kind == UnitKind.player)
            return SpellCastResult.badTargets;
        // Power Infusion (`spell_power_infusion`): not with Arcane Power.
        enum uint powerInfusion = 10060, arcanePower = 12042;
        if (spell.id == powerInfusion)
            if (auto set = aurasOf(target))
                if (set.find(arcanePower) !is null)
                    return SpellCastResult.auraBounced;
        // A dispel and nothing else (Dispel Magic, Cleanse, Remove Curse, Devour Magic; not Abolish Poison's, nor
        // Shield Slam's) at someone with nothing of its kind on it (`CheckCast`, classic's: its first effect only).
        if (spell.effect[0] == SpellEffect.dispel && spell.effect[1] == SpellEffect.none
                && spell.effect[2] == SpellEffect.none && target)
            if (auto set = aurasOf(target))
            {
                import std.algorithm.searching : any;

                enum int dispelAll = 7;
                const type = spell.miscValue[0];
                const uint mask = type == dispelAll ? 0b11110 : type >= 0 && type < 32 ? 1u << type : 0;
                if (!set.list.any!(a => (mask & (1u << a.spell.casting.dispel)) != 0))
                    return SpellCastResult.nothingToDispel;
            }
        // A helpful spell at someone immune to its mechanic (Weakened Soul, Forbearance: `IsImmuneToSpell`).
        if (target && !hostileTo(target) && spell.casting.mechanic
                && target.fighter.immune.toMechanic(spell.casting.mechanic))
            return SpellCastResult.targetAuraState;
        return SpellCastResult.ok;
    }

    // -----------------------------------------------------------------------
    // Effects
    // -----------------------------------------------------------------------

    /**
     * A school damage effect's amount by the class rules (`EffectSchoolDMG`): Bloodthirst is a share of the attack
     * power; Shield Slam adds the shield's block value; Ferocious Bite turns the energy left into damage, and the
     * attack power by the combo points; Conflagrate consumes the Immolate it needs.
     */
    package int schoolDamage(const(SpellInfo)* spell, size_t i, ulong targetGuid, int damage)
    {
        damage = schoolDamageByRule(spell, i, targetGuid, damage);
        static if (isTbc)
        {
            // Molten Fury (override scripts 4919, 4920): "Increases damage of all spells against targets with less
            // than 20% health by $s1%" (its tooltip; 3.3.5a's: 35%)
            enum uint moltenFuryBelow = isWotlk ? 35 : 20;
            foreach (aura; me.player.auras.list)
                foreach (k; 0 .. 3)
                    if ((aura.effects & (1 << k)) && aura.type(k) == AuraType.overrideClassScripts
                            && (aura.misc(k) == 4919 || aura.misc(k) == 4920))
                    {
                        auto target = me.map.unit(targetGuid);
                        if (target && target.alive && target.healthPercent < moltenFuryBelow)
                            damage += damage * aura.amount[k] / 100;
                    }
        }
        return damage;
    }

    private int schoolDamageByRule(const(SpellInfo)* spell, size_t i, ulong targetGuid, int damage)
    {
        import dmangos.world.core.defines : Power;

        // Bloodthirst
        // (2.4.3 gave Bloodthirst 0x40000000000 and Shield Slam 0x20000000000; 0x2000000 is Mortal Strike's there)
        if (ofFamily(spell, SpellFamily.warrior, isTbc ? 0x40000000000 : 0x2000000) && spell.casting.spellIconId == 38)
            return damage * me.player.stats.attackPower / 100;
        // Shield Slam (the same family flag): its damage and the shield's block value.
        if (ofFamily(spell, SpellFamily.warrior, isTbc ? 0x20000000000 : 0x2000000) && spell.casting.spellIconId == 413)
            return damage + cast(int) me.player.fighter.shieldBlock;
        // Ferocious Bite
        enum uint ferociousBiteVisual = 6587;
        if (ofFamily(spell, SpellFamily.druid, 0x800000) && spell.casting.spellVisual == ferociousBiteVisual)
        {
            const energy = cast(int) me.player.values.get!UNIT_FIELD_POWER1(Power.energy);
            damage += cast(int)(energy * spell.casting.dmgMultiplier[i]);
            me.player.modifyPower(Power.energy, -energy);
            damage += cast(int)(me.player.stats.attackPower * 0.03f * me.spells.castCombo);
            return damage;
        }
        // Judgement of Command (`spell_judgement_of_command`): half, unless its target is stunned. Its damage spells
        // (what the judgement's dummy names) are of no family.
        if (judgementOfCommandDamage.canFind(spell.id))
        {
            auto target = me.map.unit(targetGuid);
            if (auto set = aurasOf(target))
                if (!set.has(AuraType.modStun))
                    return damage / 2;
            return damage;
        }
        static if (isTbc)
        {
            // (3.3.5a's Steady Shot is a tenth of the attack power and the ammo; its Envenom is other effects: not these)
            if (!isWotlk && ofFamily(spell, SpellFamily.hunter, 0x100000000) && i == 0)
                return steadyShot(spell, targetGuid, damage);
            if (!isWotlk && ofFamily(spell, SpellFamily.rogue, 0x800000000) && i == 0)
                return envenom(targetGuid, damage);
            // Ice Lance: "triple damage against Frozen targets" (its tooltip)
            // Incinerate: "an additional $/4;s1 Fire damage if the target is affected by an Immolate spell" (its
            // tooltip: anyone's Immolate)
            if (ofFamily(spell, SpellFamily.warlock, 0x4000000000) && i == 0
                    && familyAuraOn(me.map.unit(targetGuid), SpellFamily.warlock, 0x4, AuraType.periodicDamage) !is null)
                return damage + damage / 4;
            enum uint iceLanceIcon = 186; // (its family flag 0x20000 is Fire Blast's too)
            if (ofFamily(spell, SpellFamily.mage, 0x20000) && spell.casting.spellIconId == iceLanceIcon)
                if (unitHoldsAuraState(me.map.unit(targetGuid), AuraState.frozen))
                    return damage * 3;
        }
        // Conflagrate
        if (ofFamily(spell, SpellFamily.warlock, 0x200))
        {
            auto target = me.map.unit(targetGuid);
            if (auto immolate = familyAuraOn(target, SpellFamily.warlock, 0x4, AuraType.periodicDamage, me.player.guid))
                takeAuraFrom(target, immolate);
        }
        return damage;
    }

    /**
     * 2.4.3's judgements its data does not name (the seals' third effect names their proc's spell, or one 2.4.3
     * lacks): Judgement of Vengeance (31804) "instantly causing $31804s1 Holy damage per application of Holy
     * Vengeance"; Judgement of Blood (31898) "at the cost of health equal to 33% of the damage caused" (32220, of its
     * damage as rolled, the cores' estimate of the cost's basis) (the seals' tooltips).
     */
    private int tbcJudgement(Aura seal, UnitRef target, int judged, ref CustomValues custom)
    {
        import std.algorithm.iteration : filter, map, sum;

        enum uint sealOfVengeance = 31801, holyVengeance = 31803, judgementOfVengeance = 31804;
        enum uint sealOfBlood = 31892, judgementOfBlood = 31898, bloodCost = 32220;
        if (seal.spell.id == sealOfVengeance)
        {
            auto set = aurasOf(target);
            const stacks = set is null ? 0 : set.list.filter!(a => a.spell.id == holyVengeance
                && a.caster == me.player.guid).map!(a => a.stacks ? a.stacks : 1).sum;
            if (stacks == 0)
                return 0;
            const per = env.worldData.spells.spell(judgementOfVengeance);
            custom = CustomValues.first(per is null ? 0 : per.simpleValue(0) * cast(int) stacks);
            custom.alwaysHits = true;
            return judgementOfVengeance;
        }
        if (seal.spell.id == sealOfBlood)
        {
            if (const blood = env.worldData.spells.spell(judgementOfBlood))
                castCustom(bloodCost, me.player.guid, CustomValues.first(blood.simpleValue(0) * 33 / 100));
            return judgementOfBlood;
        }
        return judged;
    }

    /**
     * 2.4.3's Envenom: "consumes your Deadly Poison doses on the target ... One dose is consumed for each combo point:
     * 1 dose: ${$m2*1+$AP*0.03} damage" (its tooltip), the caster's own poison (CMaNGOS-tbc's test: family flag
     * 0x10000, visual 5100).
     */
    private int envenom(ulong targetGuid, int perDose)
    {
        enum uint deadlyPoisonVisual = 5100;
        auto target = me.map.unit(targetGuid);
        auto set = aurasOf(target);
        if (set is null)
            return 0;
        Aura poison;
        foreach (aura; set.list)
            if (ofFamily(aura.spell, SpellFamily.rogue, 0x10000) && aura.spell.casting.spellVisual == deadlyPoisonVisual
                    && aura.caster == me.player.guid && aura.has(AuraType.periodicDamage))
            {
                poison = aura;
                break;
            }
        if (poison is null)
            return 0;
        const combo = me.spells.castCombo;
        const doses = poison.stacks < combo ? poison.stacks : combo;
        if (doses >= poison.stacks)
            takeAuraFrom(target, poison);
        else
        {
            poison.stacks -= doses;
            final switch (target.kind)
            {
            case UnitKind.none:
                break;
            case UnitKind.player:
                set.showCharges(poison, target.session.player.values);
                target.session.flushPlayerChanges();
                break;
            case UnitKind.creature:
                set.showCharges(poison, target.creature.values);
                me.map.flushObjectChanges(target.creature);
                break;
            }
        }
        return cast(int)(perDose * doses + me.player.stats.attackPower * 0.03f * doses);
    }

    /**
     * 2.4.3's Steady Shot: "base weapon damage plus ${$RAP*0.2+$m1}. Causes an additional $s2 against Dazed targets"
     * (its tooltip). Dazed: a slow of icon 15 that no dispel takes (CMaNGOS-tbc's test).
     */
    private int steadyShot(const(SpellInfo)* spell, ulong targetGuid, int damage)
    {
        import dmangos.world.core.defines : equipmentSlotRanged;
        import std.algorithm.searching : any;
        import std.random : uniform;

        if (const bow = me.player.inventory.equipped(equipmentSlotRanged))
            if (bow.proto !is null && bow.proto.details.damage[0].max > 0)
            {
                const lo = bow.proto.details.damage[0].min, hi = bow.proto.details.damage[0].max;
                damage += cast(int)(lo < hi ? uniform!"[]"(lo, hi, me.map.random) : hi);
            }
        damage += cast(int)(me.player.stats.rangedAttackPower * 0.2f);
        enum uint dazedIcon = 15;
        if (auto set = aurasOf(me.map.unit(targetGuid)))
            if (set.list.any!(a => a.has(AuraType.modDecreaseSpeed) && a.spell.casting.spellIconId == dazedIcon
                    && a.spell.casting.dispel == 0))
                damage += spell.simpleValue(1);
        return damage;
    }

    /**
     * The racials whose effect is a dummy (docs/spells/general.md; FORMULAS.md "Racials"): true if `spell` is one.
     * $(UL
     * $(LI Berserking, the troll's (20554, 26296, 26297): attack, ranged and casting speed 10% quicker at full health,
     *   "up to 30% if you are badly hurt" (its tooltip), by 26635 with that amount in each effect: 30% at 40% health or
     *   less, between them a third of the health missing more than 10%, as CMaNGOS has it (the tooltip gives only the
     *   ends).)
     * $(LI Blood Fury, the orc's (20572): its value's percent (25) of the attack power as more attack power for 15 sec
     *   (23234), and half the healing taken for 25 sec (23230), as its tooltip says.)
     * $(LI Cannibalize, the undead's (20577): the channel of 20578 at a corpse in reach (`edibleCorpseNear`).))
     */
    private bool racialDummy(const(SpellInfo)* spell, int value)
    {
        enum uint bloodFury = 20572, bloodFuryPower = 23234, bloodFuryWound = 23230, berserkingHaste = 26635,
            cannibalize = 20577, cannibalizing = 20578;
        switch (spell.id)
        {
        case 20554, 26296, 26297: // Berserking
            const most = me.player.values.get!UNIT_FIELD_MAXHEALTH;
            const percent = most ? cast(uint)(cast(ulong) me.player.values.get!UNIT_FIELD_HEALTH * 100 / most) : 100;
            const haste = percent <= 40 ? 30 : percent >= 100 ? 10 : cast(int)(10 + (100 - percent) / 3);
            castCustom(berserkingHaste, me.player.guid, CustomValues([haste, haste, haste], 0b111));
            return true;
        case cannibalize:
            // Its channel (20578: 7% of the health every 2 sec for 10 sec), which moving, acting or being hurt ends,
            // as its own channel flags say; the corpse was found before the cast (`edibleCorpseNear`).
            if (castCustom(cannibalizing, me.player.guid) == SpellCastResult.ok)
                if (const channel = env.worldData.spells.spell(cannibalizing))
                    me.spells.startChannel(channel, me.player.guid);
            return true;
        case bloodFury:
            castCustom(bloodFuryWound, me.player.guid);
            castCustom(bloodFuryPower, me.player.guid, CustomValues([value * me.player.stats.attackPower / 100, 0, 0], 0b1));
            return true;
        default:
            return false;
        }
    }

    /**
     * 3.3.5a: a mount that is as fast as its rider's riding allows (the Headless Horseman's, Invincible, the Celestial
     * Steed): its script effect casts the mount of that speed: none without riding, 60% at 75, 100% at 150, at 225
     * 150% where one may fly (else 100%), at 300 280% or, for one who has a 310% flyer, 310% (TrinityCore 3.3.5
     * `spell_gen_mount`: the cores' estimate). Its other mounts go first. False if `spell` is none of them.
     */
    static if (imported!"dmangos.clientversion".isWotlk)
    private bool scalingMount(const(SpellInfo)* spell)
    {
        // Each: the mount, then its mounts of none, 60%, 100%, 150%, 280% and 310% (0: none of that speed).
        static immutable uint[7][] mounts = [
            [47_977, 0, 42_680, 42_683, 42_667, 42_668, 0], // Magic Broom
            [48_025, 0, 51_621, 48_024, 51_617, 48_023, 0], // Headless Horseman's Mount
            [54_729, 0, 0, 0, 54_726, 54_727, 0], // Winged Steed of the Ebon Blade
            [58_983, 0, 58_997, 58_999, 0, 0, 0], // Big Blizzard Bear
            [71_342, 71_343, 71_344, 71_345, 71_346, 0, 71_347], // Big Love Rocket
            [72_286, 0, 72_281, 72_282, 72_283, 0, 72_284], // Invincible
            [74_856, 0, 0, 0, 74_854, 74_855, 0], // Blazing Hippogryph
            [75_614, 0, 75_619, 75_620, 75_617, 75_618, 76_153], // Celestial Steed
            [75_973, 0, 0, 0, 75_957, 75_972, 76_154], // X-53 Touring Rocket
        ];
        enum uint riding = 762, mounted = 78, mountedFlightSpeed = 207;
        foreach (ref row; mounts)
        {
            if (row[0] != spell.id)
                continue;
            foreach (other; me.player.auras.list.dup)
                if (other.spell.id != spell.id && other.spell.casting.applyAuraName[].canFind(mounted))
                    me.auras.removeAura(other);
            const skill = me.player.skillValue(riding)[0];
            const fly = me.spells.flyingAllowedHere();
            bool has310()
            {
                foreach (known; me.player.spells)
                    if (const mount = env.worldData.spells.spell(known))
                        foreach (k; 0 .. 3)
                            if (mount.casting.applyAuraName[k] == mountedFlightSpeed && mount.simpleValue(k) == 310)
                                return true;
                return false;
            }
            const uint mount = skill >= 300 ? (fly ? (row[6] && has310() ? row[6] : row[5]) : row[3])
                : skill >= 225 ? (fly ? row[4] : row[3]) : skill >= 150 ? row[3] : skill >= 75 ? row[2] : row[1];
            if (mount)
                castCustom(mount, me.player.guid);
            return true;
        }
        return false;
    }

    /**
     * A dummy or script effect of a class spell (`EffectDummy`, `EffectScriptEffect`): what it does; true if it is
     * one (the spell's scripts then do not run).
     */
    package bool dummyEffect(const(SpellInfo)* spell, size_t i, ulong targetGuid, int value, uint castItemEntry)
    {
        auto target = me.map.unit(targetGuid);
        const outer = castingFor;
        castingFor = spell;
        scope (exit)
            castingFor = outer;
        // Shadowguard (`spell_shadowguard`): the charge's shadow damage, of the rank of the aura that procced.
        static immutable uint[2][] shadowguardDamage = [[18137, 28377], [19308, 28378], [19309, 28379], [19310, 28380],
            [19311, 28381], [19312, 28382]];
        enum uint shadowguard = 28376;
        if (spell.id == shadowguard)
        {
            if (const by = effectCustom.by) // (the proc's aura goes with its cast)
                if (const damage = rankSpell(shadowguardDamage, by.id))
                    castCustom(damage, targetGuid);
            return true;
        }
        if (me.physicalClasses.physicalClassDummy(spell, i, target, value)) // the warrior's, rogue's, hunter's (dmangos.world.spells.physicalclasses)
            return true;
        if (me.petAuras.petAuraDummy(spell, targetGuid)) // Soul Link (dmangos.world.creatures.petauras)
            return true;
        if (racialDummy(spell, value))
            return true;
        // 2.4.3's Kill Command: "Give the command to kill, causing your pet to instantly attack for an additional
        // $34027s1 damage" (its tooltip): the pet casts 34027 at what it attacks, else the hunter's target.
        static if (isTbc && !isWotlk)
            if (spell.id == 34026)
            {
                import dmangos.world.creatures.eventai : castTriggered;

                auto pet = me.pets.ownPet;
                if (pet !is null && pet.alive && pet.ai !is null)
                {
                    const victim = pet.ai.currentVictim ? pet.ai.currentVictim : targetGuid;
                    pet.ai.bind(me.map);
                    pet.ai.castSpell(env.worldData.spells.spell(34027), victim, castTriggered);
                }
                return true;
            }
        static if (imported!"dmangos.clientversion".isWotlk)
        {
            if (spell.effect[i] == SpellEffect.scriptEffect && scalingMount(spell))
                return true;
            // 3.3.5a's Penance: "Launches a volley of holy light at the target, causing ... damage to an enemy, or
            // ... healing to an ally" (its tooltip): its rank's damage channel at an enemy, its heal channel else
            // (each rank's pair the channels whose periodic effect triggers the rank's bolt).
            static immutable uint[3][] penance = [[47_540, 47_758, 47_757], [53_005, 53_001, 52_986],
                [53_006, 53_002, 52_987], [53_007, 53_003, 52_988]];
            foreach (ref r; penance)
                if (spell.id == r[0])
                {
                    if (target)
                        castCustom(hostileTo(target) ? r[1] : r[2], targetGuid);
                    return true;
                }
        }
        switch (cast(SpellFamily) spell.casting.spellFamilyName)
        {
        case SpellFamily.mage:
            enum uint coldSnap = isTbc ? 11958 : 12472; // (2.4.3's 12472 is Icy Veins)
            if (spell.id == coldSnap)
            {
                // Every frost spell of the mage's with a cooldown is ready at once.
                resetCooldowns(SpellFamily.mage, 1 << 4, 0);
                return true;
            }
            return false;
        case SpellFamily.priest:
            enum uint touchOfWeakness = 28598;
            const by = effectCustom.by;
            if (spell.id == touchOfWeakness && by !is null)
            {
                if (const curse = rankSpell(touchOfWeaknessCurse, by.id))
                    castCustom(curse, targetGuid);
                return true;
            }
            return false;
        case SpellFamily.druid:
            enum uint enrage = 5229, enrageArmor = 25503, direBearForm = 9634;
            if (spell.id == enrage)
            {
                // Less armor while enraged: 16% in Dire Bear Form, 27% in Bear Form: 25503's second effect (its first
                // is none).
                const reduction = me.player.auras.find(direBearForm) !is null ? -16 : -27;
                castCustom(enrageArmor, me.player.guid, CustomValues([0, reduction, 0], 0b10));
                // "The druid is considered in combat for the duration" (its tooltip): no rage lost meanwhile.
                import core.time : msecs;
                import dmangos.world.spells.casting : duration;

                me.melee.enterCombatFor(duration(*spell, env.clientData, me.player.data.level).msecs);
                return true;
            }
            return false;
        case SpellFamily.warlock:
            // 2.4.3's Soulshatter: each enemy around casts the warlock's threat down by half (its 32835, effect 125:
            // TrinityCore 3.3.5 `spell_warl_soulshatter`, which casts it on each target that has the warlock's threat)
            enum uint soulshatter = 29858, soulshatterEffect = 32835;
            if (isTbc && spell.id == soulshatter)
            {
                if (target && target.kind == UnitKind.creature && targetGuid != me.player.guid)
                    castCustom(soulshatterEffect, targetGuid);
                return true;
            }
            return createHealthstone(spell);
        case SpellFamily.paladin:
            return paladinDummy(spell, i, target, value);
        case SpellFamily.shaman:
            return flametongue(spell, target, value);
        case SpellFamily.deathKnight:
            return imported!"dmangos.clientversion".isWotlk && deathKnightDummy(spell, i, target, value);
        default:
            return false;
        }
    }

    /**
     * 3.3.5a's Death Knight. Death Coil (its family flag 0x2000): its amount as shadow damage at an enemy (47632),
     * half again as much healing on an undead friend (47633: a creature of type 6, or a player in Lichborne) (the
     * spell's tooltip; TrinityCore 3.3.5 `spell_dk_death_coil`). Death Grip (49576): the target pulled to the
     * Death Knight (its 49575, a jump to the caster: the cores' estimate; a creature rushes there and attacks it).
     */
    private bool deathKnightDummy(const(SpellInfo)* spell, size_t i, UnitRef target, int value)
    {
        enum ulong deathCoilFlag = 0x2000;
        enum uint deathCoilDamage = 47632, deathCoilHeal = 47633, deathGrip = 49576, deathGripJump = 49575,
            lichborne = 49039, creatureTypeUndead = 6;
        if (!target || spell.effect[i] != SpellEffect.dummy)
            return false;
        if (spell.id == deathGrip)
        {
            if (target.combatGuid == me.player.guid || !target.alive)
                return true;
            if (target.kind == UnitKind.player)
            {
                import dmangos.world.objects.updatefields : UNIT_FIELD_BOUNDINGRADIUS;

                const contact = me.player.values.get!UNIT_FIELD_BOUNDINGRADIUS
                    + target.session.player.values.get!UNIT_FIELD_BOUNDINGRADIUS;
                target.session.pulledToward(me.player.position, contact, 20);
            }
            else if (target.kind == UnitKind.creature)
                if (const jump = env.worldData.spells.spell(deathGripJump))
                {
                    target.creature.ai.bind(me.map);
                    target.creature.ai.chargeAt(jump, me.map.unit(me.player.guid));
                }
            return true;
        }
        if (!(spell.casting.spellFamilyFlags & deathCoilFlag))
            return false;
        if (hostileTo(target))
            castCustom(deathCoilDamage, target.combatGuid, CustomValues([value, 0, 0], 0b1));
        else
        {
            auto auras = aurasOf(target);
            if (target.fighter.creatureType == creatureTypeUndead || (auras !is null && auras.find(lichborne) !is null))
                castCustom(deathCoilHeal, target.combatGuid, CustomValues([value * 3 / 2, 0, 0], 0b1));
        }
        return true;
    }

    /// Judgement, Holy Shock, Judgement of Command, Holy Light, Flash of Light.
    private bool paladinDummy(const(SpellInfo)* spell, size_t i, UnitRef target, int value)
    {
        enum uint holyShockIcon = 156, judgementOfCommandIcon = 561, holyLightIcon = 70, flashOfLightIcon = 242;
        enum uint holyLightHeal = 19968, flashOfLightHeal = 19993, judgement = 20271;
        if (!target)
            return false;
        // Righteous Defense: "commanding up to 3 enemies attacking the target to attack the Paladin instead" (its
        // tooltip): 31790's taunt at up to three creatures near whose victim the friend is.
        enum uint righteousDefense = 31789, righteousTaunt = 31790;
        if (spell.id == righteousDefense)
        {
            static if (isTbc)
            {
                enum float near = 40;
                uint taunted;
                foreach (creature; me.map.creaturesNear(target.position, near))
                    if (taunted < 3 && creature.alive && creature.ai !is null
                            && creature.ai.currentVictim == target.combatGuid)
                    {
                        castCustom(righteousTaunt, creature.guid);
                        ++taunted;
                    }
            }
            return true;
        }
        if (spell.id == judgement)
        {
            // `spell_judgement`: the seal on goes, and its judgement (its third effect's amount names it) strikes,
            // without a hit roll.
            if (!target.alive)
                return true;
            foreach (seal; me.player.auras.list)
            {
                if (!isSeal(seal.spell) || seal.caster != me.player.guid || !(seal.effects & 0b100)
                        || seal.type(2) != AuraType.dummy)
                    continue;
                auto judged = seal.spell.simpleValue(2);
                if (judged <= 1)
                    continue;
                auto custom = CustomValues.init;
                custom.alwaysHits = true;
                static if (isTbc && !isWotlk)
                    judged = tbcJudgement(seal, target, judged, custom);
                me.auras.removeAura(seal);
                if (judged > 1)
                    castCustom(cast(uint) judged, target.combatGuid, custom);
                break;
            }
            return true;
        }
        switch (spell.casting.spellIconId)
        {
        case holyShockIcon:
            // A blast at an enemy, a heal on a friend.
            if (const shock = rankSpell(hostileTo(target) ? holyShockHurt : holyShockHeal, spell.id))
                castCustom(shock, target.combatGuid);
            return true;
        case judgementOfCommandIcon:
            // Its amount is the spell that strikes.
            if (spell.effect[i] == SpellEffect.dummy && value > 0)
                castCustom(cast(uint) value, target.combatGuid);
            return true;
        case holyLightIcon, flashOfLightIcon:
            // The heal itself, of the amount rolled; the spell for Illumination's mana back.
            if (spell.effect[i] != SpellEffect.scriptEffect || !target.alive)
                return false;
            // Holy Light's first three ranks heal by spells of their own, whose share of the healing power is less by
            // their level (Blizzard's coefficients: 0.205, 0.339, 0.554; the rest 19968's 0.714).
            static immutable uint[2][] holyLightHeals = [[635, 19982], [639, 19981], [647, 19980]];
            uint heal = spell.casting.spellIconId == holyLightIcon ? holyLightHeal : flashOfLightHeal;
            if (const own = rankSpell(holyLightHeals, spell.id))
                heal = own;
            castCustom(heal, target.combatGuid, CustomValues([value, cast(int) spell.id, 0], 0b11));
            return true;
        default:
            return false;
        }
    }

    /**
     * Flametongue Weapon's and Flametongue Totem's procs: fire damage by the weapon's speed (and for the weapon, a
     * share of the spell power), dealt by their attack spell.
     */
    private bool flametongue(const(SpellInfo)* spell, UnitRef target, int value)
    {
        import dmangos.world.core.defines : equipmentSlotMainhand, equipmentSlotOffhand;

        enum ulong weaponProc = 0x200000, totemProc = 0x400000000;
        enum uint weaponAttack = 10444, totemAttack = 16368;
        const weapon = ofFamily(spell, SpellFamily.shaman, weaponProc), totem = ofFamily(spell, SpellFamily.shaman, totemProc);
        if (!weapon && !totem)
            return false;
        if (!target)
            return true;
        const item = me.player.inventory.equipped(procHand == AttackType.offHand ? equipmentSlotOffhand : equipmentSlotMainhand);
        if (item is null || item.proto is null)
            return true;
        const speed = item.proto.details.delay / 1000.0f;
        int total;
        // The spell power is the attack spell's own (Blizzard's 0.1 for the weapon's, none for the totem's).
        total = cast(int)(value * 0.01f * speed);
        castCustom(weapon ? weaponAttack : totemAttack, target.combatGuid, CustomValues.first(total));
        return true;
    }

    // -----------------------------------------------------------------------
    // Druid: forms
    // -----------------------------------------------------------------------

    /// A passive a class rule gives in some forms: its spell, whether it is had, its amounts, its forms (0: its `Stances`).
    static struct FormPassive
    {
        uint spell;
        bool known;
        int[3] values;
        uint forms;
    }

    /**
     * The passives a druid's talents give in its forms (their own spells are dummies), Moonkin Form's party aura and
     * Bear Form's threat: Leader of the Pack's party aura
     * (17007: 24932, 3% crit), Predatory Strikes' attack power (16972, 16974, 16975: 24868, by 50, 100, 150% of the
     * druid's level; the tooltip: "Increases your melee attack power in Cat, Bear and Dire Bear Forms by 150% of your
     * level").
     */
    package(dmangos.world) FormPassive[] formPassives()
    {
        if (me.player.data.classId != PlayerClass.druid)
            return null;
        enum uint leaderOfThePack = 17007, packAura = 24932, predatoryStrikesAttackPower = 24868, bearThreat = 21178;
        enum uint bearForms = 1u << (5 - 1) | 1u << (8 - 1);
        static immutable uint[] predatoryStrikes = [16972, 16974, 16975];
        FormPassive[] passives;
        if (const pack = env.worldData.spells.spell(packAura))
            passives ~= FormPassive(packAura, me.player.knowsSpell(leaderOfThePack), [pack.simpleValue(0), 0, 0]);
        int share;
        foreach (rank; predatoryStrikes)
            if (me.player.knowsSpell(rank))
                if (const talent = env.worldData.spells.spell(rank))
                    share = talent.simpleValue(0);
        passives ~= FormPassive(predatoryStrikesAttackPower, share != 0,
            [cast(int)(me.player.data.level * share / 100), 0, 0]);
        // Heart of the Wild's forms (its tooltip: "while in Bear or Dire Bear Form your Stamina is increased by 20% and
        // while in Cat Form your Strength"): its effects of no amount, 24899 and 24900, by the talent's.
        static immutable uint[] heartOfTheWild = [17003, 17004, 17005, 17006, 24894];
        enum uint heartBear = 24899, heartCat = 24900;
        int heart;
        foreach (rank; heartOfTheWild)
            if (me.player.knowsSpell(rank))
                if (const talent = env.worldData.spells.spell(rank))
                    heart = talent.simpleValue(isTbc ? 1 : 0); // (2.4.3's form bonus is its second effect)
        passives ~= FormPassive(heartBear, heart != 0, [heart, 0, 0]);
        passives ~= FormPassive(heartCat, heart != 0, [heart, 0, 0]);
        // Travel Form's speed (5419, of no `Stances`): Travel Form's.
        enum uint travelSpeed = 5419;
        if (const travel = env.worldData.spells.spell(travelSpeed))
            passives ~= FormPassive(travelSpeed, me.player.knowsSpell(travelSpeed), [travel.simpleValue(0), 0, 0], 1u << (3 - 1));
        // 2.4.3: Flight Form's and Swift Flight Form's speeds and their pacify (33948 and 34764, 40121 and 40122, of no
        // `Stances` and taught by nothing: the forms' tooltips give "$33948s2%", "$40121s2%"), in forms 29 and 27.
        static if (isTbc)
        {
            static immutable uint[2][2] flightPassives = [[33948, 34764], [40121, 40122]];
            static immutable uint[2] flightForms = [33943, 40120];
            static immutable ubyte[2] flightFormIds = [29, 27];
            foreach (k; 0 .. 2)
                foreach (passive; flightPassives[k])
                    if (const p = env.worldData.spells.spell(passive))
                        passives ~= FormPassive(passive, me.player.knowsSpell(flightForms[k]),
                            [p.simpleValue(0), p.simpleValue(1), p.simpleValue(2)], 1u << (flightFormIds[k] - 1));
        }
        // Tree of Life: "you increase healing received by $5420s1% of your total Spirit for all party members within 45
        // yards" (its tooltip): its party aura 34123, of the spirit as the form is taken, in form 2.
        static if (isTbc)
        {
            enum uint treeOfLife = 33891, treeAura = 34123, treeShare = 5420;
            import dmangos.world.core.defines : Stat;
            if (const tree = env.worldData.spells.spell(treeShare))
                passives ~= FormPassive(treeAura, me.player.knowsSpell(treeOfLife), [cast(int)(me.player.values.get!UNIT_FIELD_STAT0(
                    Stat.spirit) * tree.simpleValue(0) / 100), 0, 0], 1u << (2 - 1));
        }
        // Moonkin Aura (24907: the party's 3% spell crit), which a druid learns with its Balance skill, not passive.
        enum uint moonkinAura = 24907;
        if (const aura = env.worldData.spells.spell(moonkinAura))
            passives ~= FormPassive(moonkinAura, me.player.knowsSpell(moonkinAura), [aura.simpleValue(0), 0, 0]);
        // Bear Form (Passive2)'s 30% more threat, of no `Stances`: the bear forms' (Feral Instinct adds to it).
        if (const threat = env.worldData.spells.spell(bearThreat))
            passives ~= FormPassive(bearThreat, me.player.knowsSpell(bearThreat), [me.spells.effectMod(threat, 0, threat.simpleValue(0)),
                0, 0], bearForms);
        return passives;
    }

    /**
     * A druid took a form (`form`, `ShapeshiftForm`): its rage or energy starts at none; Furor's chance (17056 .. 17061: 20% a rank) of 10 rage in Bear or
     * Dire Bear Form (17057), of 40 energy in Cat Form (17099).
     */
    package void shapeshifted(ubyte form)
    {
        enum ubyte cat = 1, bear = 5, direBear = 8;
        enum uint furorRage = 17057, furorEnergy = 17099;
        static immutable uint[] furor = [17056, 17058, 17059, 17060, 17061];
        if (me.player.data.classId != PlayerClass.druid || (form != cat && form != bear && form != direBear))
            return;
        // A form's own power starts at none (what made "powershifting" with Furor worth it).
        import dmangos.world.core.defines : Power;

        me.player.modifyPower(form == cat ? Power.energy : Power.rage,
            -cast(int) me.player.values.get!UNIT_FIELD_POWER1(form == cat ? Power.energy : Power.rage));
        foreach (aura; me.player.auras.list)
            if (furor.canFind(aura.spell.id))
            {
                if (uniform01(me.map.random) * 100 < aura.amount[0])
                    castCustom(form == cat ? furorEnergy : furorRage, me.player.guid);
                break;
            }
    }

    package(dmangos.world) AttackType procHand; /// the hand whose swing set the current item procs off
    /// The spell whose dummy or script effect is under way (what it casts spends its charged modifiers as its own).
    package const(SpellInfo)* castingFor;

    /**
     * The player's cooldowns end on its spells of `family` that have one (and of a school in `schoolMask`, if
     * given), but `except` (`Player::RemoveSomeCooldown`): Cold Snap, Preparation. How many ended.
     */
    private uint resetCooldowns(uint family, uint schoolMask, uint except)
    {
        // The spells cooling down by their own time or their category's (Ice Block has only a category's).
        bool[uint] cooling;
        foreach (id; me.spells.spellReadyAt.keys)
            cooling[id] = true;
        foreach (id; me.spells.cooldownCategory.keys)
            cooling[id] = true;
        uint ended;
        foreach (id; cooling.keys)
        {
            const spell = env.worldData.spells.spell(id);
            if (spell is null || id == except || spell.casting.spellFamilyName != family)
                continue;
            if (schoolMask && !(schoolMask & (1u << spell.casting.school)))
                continue;
            if ((spell.recoveryTime == 0 && spell.categoryRecoveryTime == 0) || me.spells.spellIsReady(id))
                continue;
            me.spells.clearCooldownFor(id);
            ++ended;
        }
        return ended;
    }

    /**
     * After the effects of `spell` (`hit`: the targets it reached): Bloodthirst's aura, Holy Nova's heal, what is
     * cast before the effects in CMaNGOS (Weakened Soul, Forbearance, Recently Bandaged: here after them, which the
     * immunities they give would otherwise refuse), a melee ability dodged (Overpower's point), and procs held for
     * after a finishing move (Ruthlessness, Seal Fate).
     */
    package void afterEffects(const(SpellInfo)* spell, const(ulong)[] hit, const(ulong)[] dodgedBy)
    {
        // (2.4.3's Divine Shield, Divine Protection and Blessing of Protection are mechanic 29, 1.12's 25)
        enum uint mechanicBandage = 16, mechanicInvulnerability = isTbc ? 29 : 25;
        enum uint avengingWrath = 31884, iceBlock = 45438, spellHypothermia = 41425;
        // 2.4.3's Arcane Blast: "Each time you cast Arcane Blast, the casting time is reduced while mana cost is
        // increased. Effect stacks up to $36032u times" (its tooltip): 36032 on the caster, at each cast.
        // The Beast Within: "When your pet is under the effects of Bestial Wrath, you also go into a rage" (its tooltip)
        static if (isTbc)
        {
            enum uint bestialWrath = 19574, theBeastWithin = 34692, beastWithinRage = 34471;
            if (spell.id == bestialWrath && me.player.auras.find(theBeastWithin))
                castCustom(beastWithinRage, me.player.guid);
        }
        static if (isTbc && !isWotlk) // (3.3.5a's Arcane Blast triggers it itself: its effect 64)
        {
            enum uint arcaneBlast = 30451, arcaneBlastStack = 36032;
            if (spell.id == arcaneBlast)
                castCustom(arcaneBlastStack, me.player.guid);
            if (hit.length)
                lightningOverload(spell, hit[0]);
        }
        if (hit.length)
        {
            if (const aura = rankSpell(bloodthirstAura, spell.id))
                castCustom(aura, me.player.guid);
            if (const heal = rankSpell(holyNovaHeal, spell.id)) // (its caster is among them, an enemy near or not)
                castCustom(heal, me.player.guid);
        }
        // 2.4.3's Arcane Torrent: "you gain $s2 Mana for each Mana Tap charge currently affecting you" (28730), the
        // rogue's "$25048s1 Energy" (25046); the charges are spent
        static if (isTbc)
        {
            enum uint arcaneTorrentMana = 28730, arcaneTorrentEnergy = 25046, manaTap = 28734, torrentEnergy = 25048;
            if (spell.id == arcaneTorrentMana || spell.id == arcaneTorrentEnergy)
                if (auto tap = me.player.auras.find(manaTap))
                {
                    import dmangos.world.core.defines : Power;

                    const each = spell.id == arcaneTorrentMana ? spell.simpleValue(1)
                        : (env.worldData.spells.spell(torrentEnergy) is null ? 0
                            : env.worldData.spells.spell(torrentEnergy).simpleValue(0));
                    const charges = cast(int) tap.stacks;
                    me.auras.removeAura(tap);
                    if (each > 0)
                        me.player.modifyPower(spell.id == arcaneTorrentMana ? Power.mana : Power.energy, each * charges);
                }
        }
        uint precast;
        if (ofFamily(spell, SpellFamily.priest, 0x1)) // Power Word: Shield
            precast = spellWeakenedSoul;
        else if (spell.casting.mechanic == mechanicInvulnerability && spell.id != spellForbearance
                && (spell.casting.spellFamilyName == SpellFamily.generic || spell.casting.spellFamilyName == SpellFamily.paladin))
            precast = spellForbearance; // Divine Shield, Divine Protection, Blessing of Protection
        else if (isTbc && spell.id == avengingWrath) // "Causes Forebearance" (its tooltip)
            precast = spellForbearance;
        else if (isTbc && spell.id == iceBlock) // 2.4.3: Hypothermia, which Ice Block may not be cast under (its
            precast = spellHypothermia;          // `CasterAuraStateNot` 19)
        else if (spell.casting.mechanic == mechanicBandage && spell.casting.spellFamilyName == SpellFamily.generic)
            precast = spellRecentlyBandaged;
        if (precast)
            foreach (target; hit)
                castCustom(precast, target);
        foreach (target; dodgedBy)
            swingDodgedBy(target, MeleeHitOutcome.dodge);
        // (a missile's targets when it lands: `missileLanded`)
        ulong[] reached;
        foreach (target; hit)
            if (!me.spells.missileOnTheWay(spell, target))
                reached ~= target;
        targetTriggers(spell, reached);
        foreach (target; hit)
            if (spell.hasEffect(SpellEffect.schoolDamage))
                pyroclasm(spell, target); // Hellfire's ticks, Soul Fire
        auto held = heldProcs;
        heldProcs = null;
        foreach (c; held)
            castCustom(c.spell, c.target, c.custom);
    }

    private Procs.ProcCast[] heldProcs; // procs that wait for the end of the cast (`Spell::AddTriggeredSpell`)

    /**
     * `Spell::ProcSpellAuraTriggers`: each of the caster's Add Target Trigger auras that affects `spell` (Frostbite,
     * Improved Scorch, Shadow Weaving, Relentless Strikes, Initiative) may cast its spell at each target hit, by its
     * amount as a chance (and its points a combo point).
     */
    package void targetTriggers(const(SpellInfo)* spell, const(ulong)[] hit, UnitRef remote = UnitRef.init)
    {
        import dmangos.world.spells.modifiers : affects;

        enum uint relentlessStrikesEnergy = 14181;
        Procs.ProcCast[] casts;
        foreach (aura; me.player.auras.list)
            foreach (k; 0 .. 3)
            {
                if (!(aura.effects & (1 << k)) || aura.type(k) != AuraType.addTargetTrigger || !aura.spell.triggerSpell[k]
                        || !affects(aura, k, *spell))
                    continue;
                const trigger = aura.spell.triggerSpell[k];
                // Relentless Strikes restores the rogue's own energy even if the finisher killed its target.
                const returnsEnergy = trigger == relentlessStrikesEnergy;
                const chance = aura.amount[k] + aura.spell.casting.pointsPerComboPoint[k] * me.spells.castCombo;
                foreach (target; hit)
                {
                    // Once for each it struck: the caster, an effect of its own on it (Eviscerate's), only if it
                    // struck no other (Relentless Strikes' "20% chance per combo point", not twice that).
                    if (target == me.player.guid && hit.canFind!(t => t != me.player.guid))
                        continue;
                    auto unit = target == me.player.guid ? UnitRef.of(me) : me.map.unit(target);
                    if (!unit && target == remote.combatGuid)
                        unit = remote;
                    if (unit && (unit.alive || (returnsEnergy && me.player.alive)) && uniform01(me.map.random) * 100 < chance)
                        casts ~= Procs.ProcCast(trigger, returnsEnergy ? me.player.guid : target);
                }
            }
        foreach (c; casts)
            if (remote.replica !is null && c.target == remote.combatGuid)
            {
                if (const trigger = env.worldData.spells.spell(c.spell))
                    me.spells.castProcAtReplica(trigger, remote.replica, c.custom);
            }
            else
                castCustom(c.spell, c.target, c.custom);
    }

    /**
     * An effect's value after its index's modifiers (`effectMod`), by the class rules. The slows' talents ("reduces the
     * target's speed by an additional", "increases the speed reduction of your Curse of Exhaustion") are modifiers of
     * the second effect: the speed of a chill (Chilled's), but the damage of Frostbolt and Cone of Cold (their slows
     * are their first), and nothing of Curse of Exhaustion (its slow is its only effect). Their amount goes to the
     * spell's slow, wherever it is, and never to its damage: Permafrost, Improved Curse of Exhaustion, Amplify Curse.
     */
    package int classEffectMod(const(SpellInfo)* spell, size_t i, int value)
    {
        import dmangos.world.spells.modifiers : affects, SpellModOp;

        static immutable uint[] slowTalents = [11175, 18310, 18288]; // (their first ranks)
        if (spell.casting.spellFamilyName != SpellFamily.mage && spell.casting.spellFamilyName != SpellFamily.warlock)
            return value;
        const slow = spell.casting.applyAuraName[i] == AuraType.modDecreaseSpeed;
        foreach (aura; me.player.auras.list)
        {
            const first = chainFirstRank(aura.spell.id);
            if (!slowTalents.canFind(first ? first : aura.spell.id))
                continue;
            foreach (k; 0 .. 3)
                if ((aura.effects & (1 << k)) && aura.misc(k) == SpellModOp.effect2 && affects(aura, k, *spell))
                {
                    if (i == 1 && !slow)
                        value -= aura.amount[k]; // (the modifier of index 1 added it to the damage)
                    else if (i != 1 && slow)
                        value += aura.amount[k];
                }
        }
        // Improved Enslave Demon: "Reduces the Attack Speed and Casting Speed penalty": its casting speed is a
        // modifier of the third effect (Enslave Demon's casting speed), its attack speed one its data names 24 (no
        // effect index): it goes to the attack speed (`MOD_MELEE_HASTE`) effect.
        enum uint improvedEnslaveDemon = 18821;
        enum int attackSpeedOp = 24;
        if (spell.casting.applyAuraName[i] == AuraType.modMeleeHaste)
            foreach (aura; me.player.auras.list)
                if (chainFirstRank(aura.spell.id) == improvedEnslaveDemon)
                    foreach (k; 0 .. 3)
                        if ((aura.effects & (1 << k)) && aura.misc(k) == attackSpeedOp && affects(aura, k, *spell))
                            value += aura.amount[k];
        return value;
    }

    /**
     * The amounts of an aura of `spell` about to go on (`Aura` creation's class cases): Rip and Rupture take a share
     * of the attack power for each combo point (at most four, and three); Mana Shield half the spell power.
     */
    package void auraValues(const(SpellInfo)* spell, ref int[3] values)
    {
        me.physicalClasses.auraValues(spell, values); // Pathfinding (dmangos.world.spells.physicalclasses)
        foreach (i; 0 .. 3)
        {
            const type = spell.casting.applyAuraName[i];
            if (type == AuraType.periodicDamage && me.spells.castCombo)
            {
                if (ofFamily(spell, SpellFamily.druid, 0x800000)) // Rip
                    values[i] += me.player.stats.attackPower * (me.spells.castCombo > 4 ? 4 : me.spells.castCombo) / 100;
                else if (ofFamily(spell, SpellFamily.rogue, 0x100000)) // Rupture
                    values[i] += me.player.stats.attackPower * (me.spells.castCombo > 3 ? 3 : me.spells.castCombo) / 100;
            }
        }
    }

    /**
     * An aura on this player begins (`apply`) or ends: the auras it replaces go (`replacedBy`); a seal lets it judge
     * (`AURA_STATE_JUDGEMENT`) while one lasts.
     */
    package void auraChanged(Aura aura, bool apply)
    {
        // Shadow Trance (Nightfall's): "the casting time of your next Shadow Bolt"; its data gives it no charge to be
        // spent by it, as Presence of Mind's has.
        enum uint shadowTrance = 17941;
        if (apply && aura.spell.id == shadowTrance && aura.charges == 0)
            aura.charges = 1;
        if (!apply)
        {
            spiritOfRedemptionEnded(aura);
            possessedSummonEnded(aura);
        }
        if (apply)
            foreach (other; replacedBy(me.player.auras, aura))
                me.auras.removeAura(other);
        // 2.4.3's Second Wind: "Whenever you are struck by a Stun or Immobilize effect you will generate ... rage and
        // ...% of your total health" (its tooltip): its rank's 29841 or 29842, at another's stun or root.
        static if (isTbc)
            if (apply && aura.caster != me.player.guid && (aura.has(AuraType.modStun) || aura.has(AuraType.modRoot)))
            {
                static immutable uint[2][] secondWind = [[29834, 29841], [29838, 29842]];
                foreach (rank; secondWind)
                    if (me.player.auras.find(rank[0]))
                        castCustom(rank[1], me.player.guid);
            }
        // Master of Subtlety: "Attacks made while stealthed and for 6 seconds after breaking stealth cause an
        // additional $s1% damage" (its tooltip): 31665 with its rank's share as stealth goes (an opener breaks it
        // before it strikes).
        static if (isTbc)
            if (!apply && ofFamily(aura.spell, SpellFamily.rogue, 0x400000) && aura.has(AuraType.modStealth))
                foreach (rank; [31221u, 31222, 31223])
                    if (auto subtlety = me.player.auras.find(rank))
                        castCustom(31665, me.player.guid, CustomValues.first(subtlety.amount[0]));
        // Victory Rush, while Victorious is on: "within 20 sec after you kill an enemy that yields experience or honor"
        enum uint victorious = 32216;
        if (aura.spell.id == victorious)
            modifyAuraState(AuraState.victoryRush, apply);
        if (!isSeal(aura.spell) || aura.caster != me.player.guid)
            return;
        if (apply)
            modifyAuraState(AuraState.judgement, true);
        else if (!me.player.auras.list.canFind!(a => a !is aura && isSeal(a.spell)))
            modifyAuraState(AuraState.judgement, false);
    }

    /// An aura of this player's went on `target`: the auras it replaces there go (a sting, a curse).
    package void creatureAuraApplied(Creature target, Aura aura)
    {
        foreach (other; replacedBy(target.auras, aura))
            takeAuraFrom(me.map.unitOf(target), other);
    }

    /**
     * The auras of `set` that `aura`, just on, replaces (CMaNGOS's stacking rules for class spells): another of its
     * exclusive kind from its caster (a seal, a blessing, an aspect, a sting, a curse...), and another rank of a
     * helpful spell (Power Word: Fortitude over a lower one, whoever cast it).
     */
    private Aura[] replacedBy(ref AuraSet set, Aura aura)
    {
        if (aura.passive)
            return null;
        const kind = exclusiveKind(aura.spell);
        const first = chainFirstRank(aura.spell.id);
        Aura[] replaced;
        foreach (other; set.list)
        {
            if (other is aura || other.passive)
                continue;
            if (kind != ExclusiveKind.none && exclusiveKind(other.spell) == kind && other.caster == aura.caster)
                replaced ~= other;
            else if (sharesSpellGroup(aura, other)) // 2.4.3's groups (TBC-DB's `spell_group`)
                replaced ~= other;
            else if (aura.positive && other.positive && other.spell.id != aura.spell.id && first
                    && chainFirstRank(other.spell.id) == first)
                replaced ~= other;
        }
        return replaced;
    }

    /// 2.4.3: whether `other` goes for `aura` by a spell group they share: any caster's for a group of one a unit
    /// (rule 1), the same caster's for one from each (rule 2). Not two of the same spell (a refresh).
    private bool sharesSpellGroup(Aura aura, Aura other)
    {
        const groups = &env.worldData.spellGroups;
        if (groups.length == 0 || aura.spell.id == other.spell.id)
            return false;
        const(uint)[] groupsOf(uint id)
        {
            if (const g = id in *groups)
                return *g;
            if (const g = chainFirstRank(id) in *groups)
                return *g;
            return null;
        }
        foreach (a; groupsOf(aura.spell.id))
            foreach (b; groupsOf(other.spell.id))
                if (a == b)
                {
                    const rule = env.worldData.spellGroupRules.get(a, 0);
                    if (rule == 1 || (rule == 2 && other.caster == aura.caster))
                        return true;
                }
        return false;
    }

    /// The first rank of `id`'s chain (itself if it is the first); 0 if it is in none.
    private uint chainFirstRank(uint id)
    {
        if (const node = id in env.worldData.spells.chains)
            return node.first ? node.first : id;
        return 0;
    }

    /**
     * `target` died under this player's aura: under its Curse of Doom, one time in twenty the warlock's spell (18662,
     * `spell_curse_of_doom`: "`urand(0, 100) > 95`") calls a Doomguard (11859) beside it, a demon of its own, at the
     * warlock's level, for an hour or until slain (CMaNGOS's `EffectSummonDemon`).
     */
    package(dmangos.world) void creatureDiedWith(Creature target, Aura aura)
    {
        import std.random : uniform;
        import dmangos.world.creatures.creature : TempSpawnType;

        enum uint curseOfDoom = 603, doomEffect = 18662;
        static if (isTbc)
            if (seedBurstOf(aura.spell.id))
                return seedBurst(UnitRef.of(target, me.map), aura.spell.id, true);
        if (aura.spell.id != curseOfDoom || me.player is null || !me.player.alive || uniform!"[]"(0, 100, me.map.random) <= 95)
            return;
        const effect = env.worldData.spells.spell(doomEffect);
        if (effect is null || effect.effect[0] != SpellEffect.summonDemon || !effect.miscValue[0])
            return;
        auto at = target.position;
        if (auto demon = context.summonCreature(me.map, cast(uint) effect.miscValue[0], at, TempSpawnType.timedOrDead,
                3_600_000, me.player.guid))
        {
            import dmangos.world.objects.updatefields : UNIT_FIELD_LEVEL;

            demon.values.set!UNIT_FIELD_LEVEL(me.player.data.level);
            me.map.flushCreature(demon);
        }
    }

    /**
     * This player's aura on `target`, a creature or a player, ended: Wyvern Sting's sleep leaves its poison ("when the
     * target wakes up, the Sting causes ... Nature damage"), on a player as on a creature (audit 2026-12-01).
     */
    package(dmangos.world) void auraLostOn(UnitRef target, Aura aura)
    {
        me.physicalClasses.scorpidStingLost(target, aura); // Improved Scorpid Sting's stamina with it (dmangos.world.spells.physicalclasses)
        // 3.3.5a's Living Bomb: "After 12 sec or when the spell is dispelled, the target explodes" (its tooltip): its
        // rank's explosion (its dummy effect's amount names it) at the target, alive still (not at its death).
        static if (isWotlk)
        {
            static immutable uint[3] livingBomb = [44_457, 55_359, 55_360], explosion = [44_461, 55_361, 55_362];
            foreach (r, rank; livingBomb)
                if (aura.spell.id == rank && target && target.alive)
                    castCustom(explosion[r], target.combatGuid);
        }
        enum ulong wyvernSleep = isTbc ? 0x100000000000 : 0x10000; // (2.4.3's sleeps' flag)
        if (!target || !target.alive || !ofFamily(aura.spell, SpellFamily.hunter, wyvernSleep) || !aura.has(AuraType.modStun))
            return;
        if (const poison = rankSpell(wyvernStingPoison, aura.spell.id))
            castCustom(poison, target.combatGuid);
    }

    /// The factor of a weapon ability's fixed bonus instead of its weapon percentage (`EffectWeaponDmg`): Ambush's.
    package float weaponBonusFactor(const(SpellInfo)* spell)
    {
        return ofFamily(spell, SpellFamily.rogue, 0x200) ? 2.5f : 0;
    }

    /**
     * A heal's amount by the class rules: Swiftmend consumes the shortest Rejuvenation or Regrowth on its target for
     * all its ticks at once (`EffectHeal`); Blessing of Light adds to Holy Light and Flash of Light, Healing Way to
     * Healing Wave (`spell_blessing_of_light`, `spell_healing_way`).
     */
    package int classHeal(const(SpellInfo)* spell, UnitRef target, int value)
    {
        import dmangos.world.spells.casting : castTime, duration;

        enum uint swiftmend = 18562, healingWay = 29203;
        auto set = aurasOf(target);
        if (set is null)
            return value;
        if (spell.id == swiftmend)
        {
            Aura shortest;
            foreach (aura; set.list)
                if (ofFamily(aura.spell, SpellFamily.druid, 0x50) && aura.has(AuraType.periodicHeal)
                        && (shortest is null || aura.duration < shortest.duration))
                    shortest = aura;
            if (shortest is null)
                return value;
            const i = effectOfAura(shortest.spell, AuraType.periodicHeal);
            const period = shortest.spell.casting.amplitude[i];
            const ticks = period ? duration(*shortest.spell, env.clientData, shortest.casterLevel) / period : 0;
            value += shortest.amount[i] * ticks;
            takeAuraFrom(target, shortest);
            return value;
        }
        if (spell.hasEffect(imported!"dmangos.world.spells.ids".SpellEffect.heal))
            classHealed(spell, target); // (its initial heal; the ticks: `periodicHeal`)
        foreach (aura; set.list)
        {
            // Blessing of Light: effect 0 for Holy Light's heal, 1 for Flash of Light's, as healing power ("up to"):
            // the heal's share of it (Blizzard's coefficient).
            if (ofFamily(aura.spell, SpellFamily.paladin, 0x10000000) && aura.has(AuraType.dummy))
            {
                // 19968 (19980..19982), 19993; 2.4.3's heal directly, Holy Light 0x80000000, Flash of Light 0x40000000
                enum ulong holyLightHeal = isTbc ? 0x80000000 : 0x4000, flashOfLightHeal = isTbc ? 0x40000000 : 0x2000;
                const which = ofFamily(spell, SpellFamily.paladin, holyLightHeal) ? 0
                    : ofFamily(spell, SpellFamily.paladin, flashOfLightHeal) ? 1 : 3;
                if (which < 3 && (aura.effects & (1 << which)))
                {
                    import dmangos.world.spells.casting : bonusCoefficient;

                    value += cast(int)(aura.amount[which] * bonusCoefficient(*spell, 0, env.clientData, me.player.data.level));
                }
            }
            else if (aura.spell.id == healingWay && ofFamily(spell, SpellFamily.shaman, 0x40)) // by its stacks (3 at most)
                value = value * (aura.amount[0] * cast(int) aura.stacks + 100) / 100;
        }
        return value;
    }

    /**
     * This player's heal or heal over time (`spell`) landed on `target`, a tick of it too: Regrowth with the
     * Dreamwalker Raiment's six pieces (their override class script 4537, 28744: "Your initial cast and Regrowth ticks
     * will increase the maximum health of your target by up to 50, stacking up to 7 times") gives Blessing of the Claw
     * (28750).
     */
    package void classHealed(const(SpellInfo)* spell, UnitRef target)
    {
        enum int dreamwalkerRegrowth = 4537;
        enum uint blessingOfTheClaw = 28750;
        if (!ofFamily(spell, SpellFamily.druid, 0x40) || !target || !target.alive)
            return;
        foreach (aura; me.player.auras.list)
            foreach (i; 0 .. 3)
                if ((aura.effects & (1 << i)) && aura.type(i) == AuraType.overrideClassScripts
                        && aura.misc(i) == dreamwalkerRegrowth)
                {
                    castCustom(blessingOfTheClaw, target.combatGuid);
                    return;
                }
    }

    /**
     * A tick of this player's persistent area (`spell`) hurt `target`: Blizzard chills it with Improved Blizzard
     * (`spell_blizzard`: the talent's override script names its rank).
     */
    package void areaTick(const(SpellInfo)* spell, UnitRef target)
    {
        static immutable uint[2][] improvedBlizzardChill = [[836, 12484], [988, 12485], [989, 12486]];
        if (target && target.alive)
            pyroclasm(spell, target.combatGuid, target.replica); // Rain of Fire
        if (!ofFamily(spell, SpellFamily.mage, 0x80) || !target || !target.alive)
            return;
        uint chill;
        foreach (aura; me.player.auras.list)
            foreach (i; 0 .. 3)
                if ((aura.effects & (1 << i)) && aura.type(i) == AuraType.overrideClassScripts)
                    if (const ranked = rankSpell(improvedBlizzardChill, cast(uint) aura.misc(i)))
                        chill = ranked;
        if (chill)
            castAreaTickTrigger(chill, target.combatGuid, target.replica);
        arcaneConcentrationTick();
    }

    private void castAreaTickTrigger(uint spellId, ulong target,
        imported!"dmangos.world.cluster.replication".Replica replica)
    {
        if (replica is null)
            castCustom(spellId, target);
        else if (const spell = env.worldData.spells.spell(spellId))
            me.spells.castProcAtReplica(spell, replica, CustomValues.init);
    }

    /**
     * Whether this player sends `spell` back: a reflect of any school (`SPELL_AURA_REFLECT_SPELLS`: the Sheen of
     * Zanza), or its ward of the spell's (`SPELL_AURA_REFLECT_SPELLS_SCHOOL`): Fire Ward's and Frost Ward's amount is
     * none, the chance their talents' (Improved Fire Ward's, Frost Warding's dummy effect: "gives your Frost Ward a
     * 20% chance to reflect Frost spells and effects while active").
     */
    package(dmangos.world) bool reflectsSpell(const(SpellInfo)* spell)
    {
        import dmangos.world.spells.casting : isReflectable, reflectChance;

        if (!isReflectable(*spell))
            return false;
        // Its reflects' chances, summed and rolled once (CMaNGOS's `GetReflectChance`): a Sheen of Zanza's, and the
        // ward of the spell's school with its talent's.
        int chance = reflectChance(me.player.auras, spell.casting.school);
        foreach (aura; me.player.auras.list)
            foreach (k; 0 .. 3)
                if ((aura.effects & (1 << k)) && aura.type(k) == AuraType.reflectSpellsSchool
                        && (aura.misc(k) & (1 << spell.casting.school)))
                    chance += wardTalentChance(aura.spell);
        return chance > 0 && uniform01(me.map.random) * 100 < chance;
    }

    /// The reflect chance a mage's talent gives `ward` (Fire Ward: Improved Fire Ward; Frost Ward: Frost Warding).
    private int wardTalentChance(const(SpellInfo)* ward)
    {
        import dmangos.world.spells.casting : effectValue;

        static immutable uint[] improvedFireWard = [11094, 13043], frostWarding = [11189, 28332];
        const(uint)[] ranks = ofFamily(ward, SpellFamily.mage, 0x8) ? improvedFireWard
            : ofFamily(ward, SpellFamily.mage, 0x100) ? frostWarding : null;
        int chance;
        foreach (id; ranks)
            if (me.player.knowsSpell(id))
                if (const talent = env.worldData.spells.spell(id))
                    foreach (i; 0 .. 3)
                        if (talent.effect[i] == SpellEffect.dummy)
                            chance = effectValue(*talent, i, me.player.data.level, 0);
        return chance;
    }

    /// A creature's `spell` came back off this player's ward: this player's now, at the creature (`caster`).
    package(dmangos.world) void reflectBack(const(SpellInfo)* spell, ulong caster)
    {
        castCustom(spell, SpellTargets(TargetFlags.unit, caster), CustomValues.init);
    }

    /// A creature's `spell` at this player was resisted whole: what procs on that (Magic Absorption).
    package(dmangos.world) void spellResistedBy(const(SpellInfo)* spell, UnitRef caster)
    {
        import dmangos.world.spells.aurahandlers : ProcFlag;
        import dmangos.world.spells.procs : ProcEx, ProcHit;

        me.auras.procAuras(ProcFlag.takeHarmfulSpell, caster, ProcHit(spell, ProcEx.resist, 0, 0, false));
    }

    // -----------------------------------------------------------------------
    // Priest
    // -----------------------------------------------------------------------

    /**
     * Spirit of Redemption (20711, a dummy aura): "Upon death, the priest becomes the Spirit of Redemption for 10
     * sec." A blow that would kill a priest with it leaves the priest at 1 health in the spirit's form (27827: 10 sec),
     * which cannot move or attack, nor be attacked, and heals free (27792, 27795); true if so. Its end is the death
     * (`auraChanged`).
     */
    package(dmangos.world) bool spiritOfRedemption()
    {
        enum uint talent = 20711, form = 27827, unattackable = 27792, pacified = 27795;
        if (me.player.auras.find(talent) is null || me.player.auras.find(form) !is null)
            return false;
        me.player.values.set!UNIT_FIELD_HEALTH(1u);
        foreach (spell; [form, unattackable, pacified])
            castCustom(spell, me.player.guid);
        me.flushPlayerChanges();
        return me.player.auras.find(form) !is null;
    }

    /// The Spirit of Redemption's form ended (`spiritOfRedemption`): the rest of it goes, and the priest dies.
    private void spiritOfRedemptionEnded(Aura aura)
    {
        enum uint form = 27827, unattackable = 27792, pacified = 27795;
        if (aura.spell.id != form || me.player is null || !me.player.alive)
            return;
        foreach (spell; [unattackable, pacified])
            if (auto other = me.player.auras.find(spell))
                me.auras.removeAura(other);
        me.player.values.set!UNIT_FIELD_HEALTH(0u);
        me.flushPlayerChanges();
        me.death.playerDied(false);
    }

    // -----------------------------------------------------------------------
    // Warlock
    // -----------------------------------------------------------------------

    /**
     * `SPELL_EFFECT_SUMMON_POSSESSED` (Eye of Kilrogg: "Summons an Eye of Kilrogg and binds your vision to it"): the
     * creature of its misc value, in front of the caster, for the spell's time, possessed (`takeCharm`: the player
     * moves it and sees as it). The caster's aura of the spell (its dummy: "Controlling Eye of Kilrogg") lasts as
     * long; as either ends, the other does and the creature goes (`possessedSummonEnded`).
     */
    package void summonPossessedEffect(const(SpellInfo)* spell, size_t i)
    {
        import std.math : cos, sin;
        import dmangos.world.creatures.creature : TempSpawnType;
        import dmangos.world.spells.casting : duration;

        const entry = cast(uint) spell.miscValue[i];
        const ms = me.spells.modDuration(spell, duration(*spell, env.clientData, me.player.data.level));
        if (!entry || ms <= 0)
            return;
        auto at = me.player.position;
        at.x += 2 * cos(at.orientation);
        at.y += 2 * sin(at.orientation);
        auto creature = context.summonCreature(me.map, entry, at, TempSpawnType.timedOrCorpse, ms, me.player.guid);
        if (creature is null)
            return;
        possessedSummon = creature.guid;
        me.pets.takeCharm(creature, spell, true);
    }

    private ulong possessedSummon; // the creature of a `summonPossessedEffect`, while possessed

    /// The possession of a summoned creature ends (its spell's aura went, or it died): the creature goes.
    private void possessedSummonEnded(Aura aura)
    {
        if (!possessedSummon || !aura.spell.hasEffect(SpellEffect.summonPossessed))
            return;
        auto creature = cast(Creature) me.map.findObject(possessedSummon);
        possessedSummon = 0;
        if (creature !is null && me.pets.charmed is creature)
            me.pets.endCharm();
        if (creature !is null)
            me.map.removeObject(creature.guid);
    }

    /**
     * This player's aura (`aura`, on a creature now dead) procs on its death: Drain Soul's Soul Siphon (18371), its
     * chance its spell's (none) and Improved Drain Soul's (`SPELLMOD_CHANCE_OF_SUCCESS`: 50%, 100%).
     */
    package(dmangos.world) void deathAuraProc(Aura aura)
    {
        import dmangos.world.spells.modifiers : SpellModOp;

        foreach (i; 0 .. 3)
            if ((aura.effects & (1 << i)) && aura.type(i) == AuraType.procTriggerSpell && aura.spell.triggerSpell[i])
            {
                const chance = me.spells.spellMod(SpellModOp.chanceOfSuccess, aura.spell, cast(float) aura.spell.casting.procChance);
                if (chance > 0 && uniform01(me.map.random) * 100 < chance)
                    castCustom(aura.spell.triggerSpell[i], me.player.guid);
            }
    }

    /**
     * Create Healthstone's script effect (its five sizes): the stone, or Improved Healthstone's (10%, 20%: "Increases
     * the amount of Health restored by your Healthstone") of the same size, whose own spell heals that much more.
     */
    private bool createHealthstone(const(SpellInfo)* spell)
    {
        // The create spell, its stone, and the stones of Improved Healthstone's two ranks (the items heal 100, 110,
        // 120; 250, 275, 300; 500, 550, 600; 800, 880, 960; 1200, 1320, 1440).
        static immutable uint[4][] stones = [[6201, 5512, 19004, 19005], [6202, 5511, 19006, 19007],
            [5699, 5509, 19008, 19009], [11729, 5510, 19010, 19011], [11730, 9421, 19012, 19013]];
        enum uint improvedRank1 = 18692, improvedRank2 = 18693;
        foreach (ref row; stones)
            if (row[0] == spell.id)
            {
                const rank = me.player.auras.find(improvedRank2) !is null ? 2 : me.player.auras.find(improvedRank1) !is null
                    ? 1 : 0;
                me.storeLoot(row[1 + rank], 1, 0, false);
                return true;
            }
        return false;
    }

    /**
     * Pyroclasm (override scripts 2188, 2189: "Gives your Rain of Fire, Hellfire, and Soul Fire spells a 13%" and "a
     * 26% chance to stun the target for 3 sec", 18093) at `target`: the spell's chance, shared by its ticks (Rain of
     * Fire's four, Hellfire's fifteen: their data's duration over their period), a Soul Fire's whole. Its data's proc
     * (a Dummy Trigger on damage over time) is this, not a cast of its own.
     */
    private void pyroclasm(const(SpellInfo)* spell, ulong target,
        imported!"dmangos.world.cluster.replication".Replica replica = null)
    {
        import dmangos.world.spells.casting : castTime, duration;

        enum uint stun = 18093, hellfire = 1949;
        // (Rain of Fire 0x20, Hellfire 0x40; 2.4.3's Soul Fire its own 0x8000000000)
        if (!ofFamily(spell, SpellFamily.warlock, 0x20 | 0x40 | (isTbc ? 0x80_0000_0000 : 0)) || target == me.player.guid)
            return;
        // Its ticks: of its own area (Rain of Fire), of Hellfire's channel (its Hellfire Effect is instant), none.
        int ticks = 1;
        const(SpellInfo)* periodic = ofFamily(spell, SpellFamily.warlock, 0x20) ? spell
            : castTime(*spell, env.clientData, me.player.data.level) == 0 ? env.worldData.spells.spell(hellfire) : null;
        if (periodic !is null)
            foreach (i; 0 .. 3)
                if (periodic.casting.amplitude[i] > 0)
                {
                    ticks = duration(*periodic, env.clientData, me.player.data.level) / periodic.casting.amplitude[i];
                    break;
                }
        foreach (aura; me.player.auras.list)
            foreach (i; 0 .. 3)
                if ((aura.effects & (1 << i)) && aura.type(i) == AuraType.overrideClassScripts)
                {
                    const script = cast(int) aura.misc(i);
                    const chance = (script == 2188 ? 13.0f : script == 2189 ? 26.0f : 0) / (ticks > 0 ? ticks : 1);
                    if (chance > 0 && uniform01(me.map.random) * 100 < chance)
                        castAreaTickTrigger(stun, target, replica);
                }
    }

    /**
     * Improved Drain Mana (override scripts 2028, 2029: 15%, 30%): a share of the mana Drain Mana drained from
     * `victim` damages it.
     */
    package void manaDrained(UnitRef victim, Aura aura, uint drained)
    {
        if (!ofFamily(aura.spell, SpellFamily.warlock, 0x10) || !victim || !victim.alive || !drained)
            return;
        int share;
        foreach (a; me.player.auras.list)
            foreach (i; 0 .. 3)
                if ((a.effects & (1 << i)) && a.type(i) == AuraType.overrideClassScripts)
                    share = a.misc(i) == 2028 ? 15 : a.misc(i) == 2029 ? 30 : share;
        if (!share)
            return;
        const damage = drained * share / 100;
        if (victim.kind == UnitKind.creature)
            me.spells.spellDamage(aura.spell, victim.creature, damage, aura.spell.casting.school, false, -1, true); // (a tick's)
        else if (auto other = me.spells.enemyPlayer(victim.combatGuid))
            me.spells.spellDamageToPlayer(aura.spell, other, damage, false);
    }

    /**
     * Arcane Concentration's override scripts (1388 to 1392, one a rank, their mask Blizzard's): a Blizzard tick that
     * hits is "a damage spell [that] hits a target" though no spell hit sets off its proc (its ticks are a persistent
     * area's), so each such tick rolls the rank's chance (2% a rank: the talent's own proc chance) of Clearcasting.
     */
    private void arcaneConcentrationTick()
    {
        enum uint clearcasting = 12536;
        foreach (aura; me.player.auras.list)
            foreach (i; 0 .. 3)
                if ((aura.effects & (1 << i)) && aura.type(i) == AuraType.overrideClassScripts)
                {
                    const script = cast(int) aura.misc(i);
                    if (script >= 1388 && script <= 1392 && uniform01(me.map.random) * 100 < aura.spell.casting.procChance)
                    {
                        castCustom(clearcasting, me.player.guid);
                        return;
                    }
                }
    }

    /// The crit chance a class rule adds to `spell` against `target`: Shatter's against a frozen one.
    package float critBonus(const(SpellInfo)* spell, UnitRef target)
    {
        return target && frozenForSpellCrit(target) ? frozenTargetCritBonus(spell) : 0;
    }

    package float frozenTargetCritBonus(const(SpellInfo)* spell)
    {
        if (spell.casting.spellFamilyName != SpellFamily.mage)
            return 0;
        float bonus = 0;
        foreach (aura; me.player.auras.list)
            foreach (i; 0 .. 3)
                if ((aura.effects & (1 << i)) && aura.type(i) == AuraType.overrideClassScripts)
                    bonus += rankSpell(shatterCrit, cast(uint) aura.misc(i));
        return bonus;
    }

    /**
     * Frenzied Regeneration's tick (`Aura::TriggerSpell`): up to ten rage turned into health, by its rate; true if it
     * is this aura's (its own trigger spell, which the data leaves empty, is not cast).
     */
    package bool periodicTrigger(Aura aura, size_t i)
    {
        import dmangos.world.core.defines : Power;

        enum uint frenziedHeal = 22845;
        if (!ofFamily(aura.spell, SpellFamily.druid) || aura.spell.casting.spellIconId != 50 || aura.type(i)
                != AuraType.periodicTriggerSpell)
            return false;
        const rage = cast(int) me.player.values.get!UNIT_FIELD_POWER1(Power.rage), taken = rage > 100 ? 100 : rage;
        me.player.modifyPower(Power.rage, -taken);
        castCustom(frenziedHeal, me.player.guid, CustomValues.first(taken * aura.amount[i] / 10));
        return true;
    }

    // -----------------------------------------------------------------------
    // Procs (`HandleProcTriggerSpellAuraProc`, `HandleDummyAuraProc`, `HandleOverrideClassScriptAuraProc`)
    // -----------------------------------------------------------------------


    /**
     * A Proc Trigger Spell aura procced: what it casts by the class rules (`c` holds the spell's own: its trigger at
     * the other unit); false if it casts nothing. Deep Wounds bleeds a share of the weapon's average damage; Lightning
     * Shield's damage is its rank's; Illumination gives back the mana of the heal that crit; Blessed Recovery heals a
     * share of the blow; Ruthlessness and Seal Fate wait for the end of the finishing move.
     */
    package bool procTrigger(Aura aura, size_t i, const ref ProcHit hit, UnitRef other, ref Procs.ProcCast c)
    {
        // The warrior's, rogue's and hunter's (dmangos.world.spells.physicalclasses): Improved Sap's stealth.
        bool casts;
        if (me.physicalClasses.procTrigger(aura, c, casts) || tbcProcTrigger(aura, i, other, c, casts))
            return casts;
        const spell = aura.spell;
        enum uint pyroclasmFirst = 18096;
        if (chainFirstRank(spell.id) == pyroclasmFirst)
            return false; // (`pyroclasm`)
        // Deep Wounds (its data names no family flags)
        if (spell.casting.spellFamilyName == SpellFamily.warrior && !spell.casting.spellFamilyFlags
                && spell.casting.spellIconId == 243)
        {
            const share = rankSpell(deepWoundsShare, spell.id);
            if (!share || !other)
                return false;
            enum uint deepWound = 12721;
            const offHand = hit.hand == AttackType.offHand;
            const average = (me.player.values.get!UNIT_FIELD_MINDAMAGE + me.player.values.get!UNIT_FIELD_MAXDAMAGE) / 2;
            const offAverage = (me.player.values.get!UNIT_FIELD_MINOFFHANDDAMAGE + me.player.values.get!UNIT_FIELD_MAXOFFHANDDAMAGE) / 2;
            // The share over its 12 seconds: each of its ticks (every 3 seconds) a part.
            import dmangos.world.spells.casting : duration;

            const bleed = env.worldData.spells.spell(deepWound);
            const ticks = bleed is null || bleed.casting.amplitude[0] <= 0 ? 4
                : duration(*bleed, env.clientData, me.player.data.level) / bleed.casting.amplitude[0];
            c = Procs.ProcCast(deepWound, other.combatGuid,
                CustomValues.first(cast(int)((offHand ? offAverage : average) * share / 100 / ticks)));
            return true;
        }
        // Lightning Shield
        if (ofFamily(spell, SpellFamily.shaman, 0x400) && spell.casting.spellVisual == 37)
        {
            c.spell = rankSpell(lightningShieldDamage, spell.id);
            return c.spell != 0 && other;
        }
        // Illumination: the heal's mana back (of the spell cast: Holy Light's, Flash of Light's, Holy Shock's), by its
        // own spell (the data's trigger is 18350, a Dummy Trigger).
        if (ofFamily(spell, SpellFamily.paladin) && spell.casting.spellIconId == 241)
        {
            enum uint illuminationMana = 20272;
            const healed = hit.spell is null ? null : illuminatedSpell(hit.spell);
            if (healed is null)
                return false;
            c = Procs.ProcCast(illuminationMana, me.player.guid, CustomValues.first(cast(int) healed.casting.manaCost));
            return true;
        }
        // Blessed Recovery: a third of a share of the blow each tick.
        if (ofFamily(spell, SpellFamily.priest) && spell.casting.spellIconId == 1875)
        {
            const heal = rankSpell(blessedRecoveryHeal, spell.id);
            if (!heal)
                return false;
            c = Procs.ProcCast(heal, me.player.guid, CustomValues.first(cast(int)(hit.damage * aura.amount[i] / 100 / 3)));
            return true;
        }
        // Ruthlessness, Seal Fate: their point after the finishing move (else it would be spent with the others).
        enum uint ruthlessness = 14157, sealFate = 14189;
        if (c.spell == ruthlessness || c.spell == sealFate)
        {
            if (!other || other.combatGuid == me.player.guid)
                return false;
            if (me.spells.castCombo)
            {
                heldProcs ~= c;
                return false; // (cast then, not now as well)
            }
        }
        return true;
    }

    /// The spell Illumination's mana is that of: the heal itself, or what cast it (Holy Light's, Flash of Light's own
    /// heal names its spell as its second amount; Holy Shock's heals are its ranks').
    private const(SpellInfo)* illuminatedSpell(const(SpellInfo)* heal)
    {
        foreach (ref row; holyShockHeal)
            if (row[1] == heal.id)
                return env.worldData.spells.spell(row[0]);
        if (effectCustom.has(1) && effectCustom.values[1] > 0)
            return env.worldData.spells.spell(cast(uint) effectCustom.values[1]);
        return heal;
    }

    /**
     * A dummy aura procced: Seal of Righteousness' holy damage on a swing, by the weapon's speed; Ignite's burn of a
     * share of a fire crit; Combustion's growing crit chance (gone at the last charge's crit); Master of Elements'
     * mana back. True if it did something.
     */
    package bool dummyProc(Aura aura, size_t i, const ref ProcHit hit, UnitRef other, ref Procs.ProcCast[] casts)
    {
        if (tbcDummyProc(aura, i, hit, other, casts))
            return true;
        const spell = aura.spell;
        // Sweeping Strikes: the blow again at another enemy near (Whirlwind's, and Execute's at one over a fifth of its
        // health, as a weapon strike); not its own strikes again.
        // (2.4.3's 12292 is Death Wish, its Sweeping Strikes 12328)
        enum uint sweepingStrikes = isTbc ? 12328 : 12292, sweepingStrikesCreature = 18765, sweepingDamage = 12723, sweepingWeapon = 26654;
        if (spell.id == sweepingStrikes || spell.id == sweepingStrikesCreature)
        {
            if (hit.damage == 0 || (hit.spell !is null && (hit.spell.id == sweepingDamage || hit.spell.id == sweepingWeapon)))
                return false;
            const second = anotherEnemyNear(other);
            if (!second)
                return false;
            enum uint whirlwind = 1680;
            const execute = hit.spell !is null && hit.spell.casting.targetAuraState == AuraState.healthless20Percent;
            auto unit = me.map.unit(second);
            if (hit.spell !is null && (hit.spell.id == whirlwind || execute && !(healthOf(unit)[0] * 5 < healthOf(unit)[1])))
                casts ~= Procs.ProcCast(sweepingWeapon, second);
            else
                casts ~= Procs.ProcCast(sweepingDamage, second, CustomValues.first(cast(int) hit.damage));
            return true;
        }
        // Retaliation: a strike back at each swing that does not come from behind.
        // (20240, `spell_retaliation_warrior`'s: 22858 is a creature's, `spell_retaliation_creature`)
        enum uint retaliation = 20230, retaliationStrike = 20240;
        if (spell.id == retaliation)
        {
            import dmangos.world.combat : hasInArc;

            if (!other || !hasInArc(me.player.position, other.position))
                return false;
            auto always = CustomValues.init;
            always.alwaysHits = true; // TRIGGERED_IGNORE_HIT_CALCULATION
            casts ~= Procs.ProcCast(retaliationStrike, other.combatGuid, always);
            return true;
        }
        if (paladinDummyProc(aura, i, hit, other, casts))
            return true;
        // Seal of Righteousness
        if (ofFamily(spell, SpellFamily.paladin, 0x8000000) && i == 0)
        {
            const damage = rankSpell(sealOfRighteousnessDamage, spell.id);
            if (!damage || !other)
                return false;
            casts ~= Procs.ProcCast(damage, other.combatGuid, CustomValues.first(sealOfRighteousnessAmount(aura.amount[i],
                spell)));
            return true;
        }
        // Ignite
        if (const share = rankSpell(igniteShare, spell.id))
        {
            enum uint igniteBurn = 12654;
            if (!other || !(hit.procEx & ProcEx.criticalHit))
                return false;
            casts ~= Procs.ProcCast(igniteBurn, other.combatGuid, CustomValues.first(cast(int)(hit.damage * share / 100)));
            return true;
        }
        // Combustion: each fire spell adds to the crit chance, a crit uses a charge; the last one ends it.
        enum uint combustion = 11129, combustionCrit = 28682;
        if (spell.id == combustion)
        {
            const crit = (hit.procEx & ProcEx.criticalHit) != 0;
            if (crit && aura.charges <= 1)
            {
                if (auto stacks = me.player.auras.find(combustionCrit))
                    me.auras.removeAura(stacks);
                return true;
            }
            casts ~= Procs.ProcCast(combustionCrit, me.player.guid);
            return crit;
        }
        // Magic Absorption: a spell resisted whole gives back a share of the mana (29442), once a second at most
        // (its `spell_proc_event` row).
        enum uint magicAbsorption = 29441, magicAbsorptionMana = 29442;
        if (chainFirstRank(spell.id) == magicAbsorption && i == 0)
        {
            import dmangos.world.core.defines : Power;

            if (!(hit.procEx & ProcEx.resist))
                return false;
            const mana = cast(int)(me.player.values.get!UNIT_FIELD_MAXPOWER1(Power.mana) * aura.amount[i] / 100);
            casts ~= Procs.ProcCast(magicAbsorptionMana, me.player.guid, CustomValues.first(mana));
            return true;
        }
        // Master of Elements
        if (ofFamily(spell, SpellFamily.mage) && spell.casting.spellIconId == 1920)
        {
            enum uint manaBack = 29077;
            if (hit.spell is null)
                return false;
            const cost = cast(int)(hit.spell.casting.manaCost + hit.spell.casting.manaCostPercentage
                * me.player.stats.baseMana / 100) * aura.amount[i] / 100;
            if (cost <= 0)
                return false;
            casts ~= Procs.ProcCast(manaBack, me.player.guid, CustomValues.first(cost));
            return true;
        }
        return false;
    }

    /**
     * A paladin's dummy aura procced: Eye for an Eye deals its share of a spell's crit back to the caster (25997), never
     * more than half the paladin's health (its tooltip).
     */
    private bool paladinDummyProc(Aura aura, size_t i, const ref ProcHit hit, UnitRef other, ref Procs.ProcCast[] casts)
    {
        static immutable uint[] eyeForAnEye = [9799, 25988];
        enum uint eyeForAnEyeDamage = 25997;
        if (!eyeForAnEye.canFind(aura.spell.id))
            return false;
        if (!other || !other.alive || !(hit.procEx & ProcEx.criticalHit) || !hit.damage)
            return false;
        const half = me.player.values.get!UNIT_FIELD_MAXHEALTH / 2;
        const back = cast(int) min(hit.damage * aura.amount[i] / 100, half);
        casts ~= Procs.ProcCast(eyeForAnEyeDamage, other.combatGuid, CustomValues.first(back));
        return back > 0;
    }

    /**
     * A haste aura procced (`HandleHasteAuraProc`): Blade Flurry strikes another enemy near for the swing's damage; true
     * if it did (a charge, as for the others, goes then).
     */
    package bool hasteProc(Aura aura, size_t i, const ref ProcHit hit, UnitRef other, ref Procs.ProcCast[] casts)
    {
        enum uint bladeFlurry = 13877, bladeFlurryStrike = 22482;
        if (aura.spell.id != bladeFlurry)
            return aura.charges != 0;
        const second = anotherEnemyNear(other);
        if (!second)
            return false;
        casts ~= Procs.ProcCast(bladeFlurryStrike, second, CustomValues.first(cast(int) hit.damage));
        return true;
    }

    /// Another enemy in melee reach than `victim` (`SelectRandomUnfriendlyTarget`); 0 if none.
    private ulong anotherEnemyNear(UnitRef victim)
    {
        import dmangos.world.combat : canReachWithMelee;

        ulong[] near;
        foreach (creature; me.map.creaturesNear(me.player.position, 10))
            if (creature.guid != victim.combatGuid && me.spells.spellEnemy(creature)
                    && canReachWithMelee(me.player.fighter, creature.fighter))
                near ~= creature.guid;
        // And the players it may fight there, as the creatures (audit 2026-12-01, R05).
        foreach (other; me.map.playersNear(me.player.position, 10))
            if (other.combatGuid != victim.combatGuid && other.alive && me.spells.enemyPlayer(other.combatGuid) !is null
                    && canReachWithMelee(me.player.fighter, other.fighter))
                near ~= other.combatGuid;
        if (near.length == 0)
            return 0;
        import std.random : uniform;

        return near[uniform(0, near.length, me.map.random)];
    }

    /**
     * Seal of Righteousness' damage on a swing of the main hand's weapon: its amount by the weapon's speed, in hundredths
     * (the 1.12 tooltip's own expression: "$/87;s to $/25;s Holy damage", from 1.15 to 4.0 seconds a swing), and what
     * Improved Seal of Righteousness adds. The spell power is the damage spell's own (Blizzard's coefficient of it,
     * `bonusCoefficient`).
     */
    private int sealOfRighteousnessAmount(int amount, const(SpellInfo)* seal)
    {
        import dmangos.world.core.defines : equipmentSlotMainhand;

        enum uint unarmed = 2000; // a fist's swing
        const item = me.player.inventory.equipped(equipmentSlotMainhand);
        const speed = (item is null || item.proto is null || !item.proto.details.delay ? unarmed
            : item.proto.details.delay) / 1000.0f;
        return cast(int)(amount * speed / 100 * (100 + improvedSealOfRighteousness()) / 100);
    }

    /**
     * Improved Seal of Righteousness' percent: its data names Judgement of Righteousness (family flag 0x400) for both, but
     * the seal's own swing damage (25713 and its ranks, of no family flags) is what its tooltip names first.
     */
    private int improvedSealOfRighteousness()
    {
        import dmangos.world.spells.procs : affectMaskOf;

        enum ulong judgementOfRighteousness = 0x400;
        int percent;
        foreach (aura; me.player.auras.list)
            foreach (k; 0 .. 3)
                if ((aura.effects & (1 << k)) && aura.type(k) == AuraType.addPctModifier
                        && aura.spell.casting.spellFamilyName == SpellFamily.paladin
                        && affectMaskOf(aura.spell, k) == judgementOfRighteousness)
                    percent += aura.amount[k];
        return percent;
    }

    /// 2.4.3: Nightfall, a dummy aura there (1.12's override script `scriptProc`), gives Shadow Trance on a tick
    /// (CMaNGOS-tbc `HandleDummyAuraProc`).
    private bool tbcDummyProc(Aura aura, size_t i, const ref ProcHit hit, UnitRef other, ref Procs.ProcCast[] casts)
    {
        static if (isTbc)
        {
            enum uint nightfall1 = 18094, nightfall2 = 18095, shadowTrance = 17941;
            if ((aura.spell.id == nightfall1 || aura.spell.id == nightfall2) && other && other.alive)
            {
                casts ~= Procs.ProcCast(shadowTrance, me.player.guid);
                return true;
            }
            // 2.4.3's Seal of Vengeance: "each melee attack a chance to cause $31803o1 Holy damage over $31803d"
            // (its tooltip; 20 a minute, the cores' estimate: `spell_proc`) and Seal of Blood: "All melee attacks deal
            // additional Holy damage equal to $31893s1% of normal weapon damage, but the Paladin loses health equal to
            // $s2% of the total damage inflicted" (its tooltip; the cost of 35% of the swing's damage, our estimate).
            static if (!isWotlk)
            {
                if (aura.spell.id == 31801)
                {
                    if (i != 0 || !other || !other.alive)
                        return i != 0;
                    casts ~= Procs.ProcCast(31803, other.combatGuid);
                    return true;
                }
                if (aura.spell.id == 31892)
                {
                    if (i != 0 || !other || !other.alive)
                        return i != 0;
                    casts ~= Procs.ProcCast(31893, other.combatGuid);
                    const cost = cast(int)(hit.damage * 35 / 100 * aura.amount[1] / 100);
                    if (cost > 0)
                        casts ~= Procs.ProcCast(32221, me.player.guid, CustomValues.first(cost));
                    return true;
                }
            }
            // 2.4.3's Soul Leech: "Gives your Shadow Bolt, Shadowburn, Soul Fire, Incinerate, Searing Pain and
            // Conflagrate spells a $h% chance to return health equal to $s1% of the damage caused" (its tooltip):
            // 30294's heal of it. (3.3.5a's adds Chaos Bolt and its mana: not this.)
            static immutable uint[] soulLeech = [30293, 30295, 30296];
            enum ulong soulLeechSpells = 0x1 | 0x80 | 0x100 | 0x200 | 0x40_0000_0000 | 0x80_0000_0000;
            if (!isWotlk && soulLeech.canFind(aura.spell.id))
            {
                if (hit.spell is null || !ofFamily(hit.spell, SpellFamily.warlock, soulLeechSpells) || hit.damage == 0)
                    return false;
                casts ~= Procs.ProcCast(30294, me.player.guid,
                    CustomValues.first(cast(int)(hit.damage * aura.amount[0] / 100)));
                return true;
            }
            // 3.3.5a's Hot Streak: "Any time you score 2 non-periodic spell criticals in a row using Fireball, Fire
            // Blast, Scorch, Living Bomb, or Frostfire Bolt, you have a $m1% chance" of 48108 (its tooltip; the
            // spells are its effect's class mask): the crits in a row counted, a hit that is not one starts again.
            static if (isWotlk)
            {
                static immutable uint[] hotStreak = [44_445, 44_446, 44_448];
                if (hotStreak.canFind(aura.spell.id))
                {
                    if (i != 0 || hit.spell is null)
                        return false;
                    if (!(hit.procEx & ProcEx.criticalHit))
                    {
                        critsInARow = 0;
                        return false;
                    }
                    if (++critsInARow < 2)
                        return false;
                    critsInARow = 0;
                    if (uniform01(me.map.random) * 100 >= aura.amount[0])
                        return false;
                    casts ~= Procs.ProcCast(48_108, me.player.guid);
                    return true;
                }
            }
            // Thrill of the Hunt: "a $s1% chance to regain 40% of the mana cost of any shot when it critically hits"
            // (its tooltip; the chance is its proc's): 34720 with the mana.
            static immutable uint[] thrillOfTheHunt = [34497, 34498, 34499];
            enum uint thrillMana = 34720;
            if (thrillOfTheHunt.canFind(aura.spell.id))
            {
                if (hit.spell is null || !(hit.procEx & ProcEx.criticalHit))
                    return false;
                const cost = me.spells.costOf(*hit.spell);
                if (cost <= 0)
                    return false;
                casts ~= Procs.ProcCast(thrillMana, me.player.guid, CustomValues.first(cost * 40 / 100));
                return true;
            }
            // Earth Shield: a blow taken heals its holder for the shield's first amount, a charge a time (379, "Earth
            // Shield"; its ranks 974, 32593, 32594). The heal is its holder's (the cores' cast it as the shaman's).
            static immutable uint[] earthShield = [974, 32593, 32594];
            enum uint earthShieldHeal = 379;
            if (earthShield.canFind(aura.spell.id))
            {
                casts ~= Procs.ProcCast(earthShieldHeal, me.player.guid, CustomValues.first(aura.amount[0]));
                return true;
            }
        }
        return false;
    }

    /// 2.4.3: Shadowguard's charge, whose trigger (28376) 2.4.3 has not, deals its rank's damage at once (the ranks,
    /// with 2.4.3's seventh: `spell_shadowguard`); true if it was one (`casts`: whether it casts).
    private bool tbcProcTrigger(Aura aura, size_t i, UnitRef other, ref Procs.ProcCast c, out bool casts)
    {
        static if (isTbc)
        {
            static immutable uint[2][] shadowguardDamage = [[18137, 28377], [19308, 28378], [19309, 28379],
                [19310, 28380], [19311, 28381], [19312, 28382], [25477, 28385]];
            // Shamanistic Rage: its blows' mana, "$s1% of your attack power" (its tooltip; 30824's own amount is none)
            enum uint shamanisticRageMana = 30824;
            if (aura.spell.triggerSpell[i] == shamanisticRageMana)
            {
                c = Procs.ProcCast(shamanisticRageMana, me.player.guid,
                    CustomValues.first(me.player.stats.attackPower * aura.amount[0] / 100));
                casts = true;
                return true;
            }
            enum uint shadowguardCharge = 28376;
            if (aura.spell.triggerSpell[i] == shadowguardCharge)
            {
                const damage = rankSpell(shadowguardDamage, aura.spell.id);
                casts = damage && other;
                if (casts)
                    c = Procs.ProcCast(damage, other.combatGuid);
                return true;
            }
        }
        return false;
    }

    /// An override class script aura procced: Nightfall's Shadow Trance on a Corruption or Drain Life tick.
    package bool scriptProc(Aura aura, size_t i, const ref ProcHit hit, UnitRef other, ref Procs.ProcCast[] casts)
    {
        enum int nightfall = 4309;
        enum uint shadowTrance = 17941;
        if (!other || !other.alive)
            return false;
        if (aura.misc(i) == nightfall)
        {
            casts ~= Procs.ProcCast(shadowTrance, me.player.guid);
            return true;
        }
        return false;
    }

    /**
     * This player's spell, swing or tick hit `victim` (`hit`): what the victim's auras do to it (`victim`'s procs as
     * CMaNGOS runs them on its side, each on what its spell's proc flags take): Judgement of Light heals who strikes it
     * in melee, Judgement of Wisdom gives mana to who strikes it in melee, at range or with a spell, Vampiric Embrace
     * heals the priest's party by a share of the priest's shadow damage (its damage over time's too).
     */
    package(dmangos.world) void victimAuraProcs(UnitRef victim, uint flags, const ref ProcHit hit)
    {
        foreach (benefit; benefitsFromVictim(victim, me.player.guid, flags, hit))
            applySpellBenefit(benefit);
    }

    package static imported!"dmangos.cluster.protocol".RemoteSpellBenefit[] benefitsFromVictim(UnitRef victim,
        ulong caster, uint flags, const ref ProcHit hit)
    {
        import dmangos.cluster.protocol : RemoteSpellBenefit;

        auto set = victim.auraSet;
        if (set is null || !victim.alive)
            return null;
        const taken = flags << 1; // what the victim took: each taken flag is the dealt one's next bit
        RemoteSpellBenefit[] casts;
        enum uint vampiricEmbrace = 15286, vampiricHeal = 15290;
        foreach (aura; set.list)
        {
            // 2.4.3's Vampiric Touch: "causes all party members to gain mana equal to $s1% of any Shadow spell damage
            // you deal" (its tooltip): 34919's mana, of the priest's shadow damage to the target it is on.
            static if (isTbc && !isWotlk)
                if (aura.caster == caster && ofFamily(aura.spell, SpellFamily.priest, vampiricTouchFamily)
                        && hit.spell !is null && hit.spell.casting.school == 5 && hit.damage)
                    casts ~= RemoteSpellBenefit(vampiricTouchMana, cast(int)(hit.damage * aura.amount[0] / 100));
            if (!(aura.spell.casting.procFlags & taken))
                continue;
            if (aura.has(AuraType.procTriggerSpell))
            {
                auto heal = rankSpell(judgementOfLightHeal, aura.spell.id);
                if (!heal)
                    heal = rankSpell(judgementOfWisdomMana, aura.spell.id);
                if (heal && uniform01(victim.map.random) * 100 < aura.spell.casting.procChance)
                    casts ~= RemoteSpellBenefit(heal);
            }
            if (aura.spell.id == vampiricEmbrace && aura.caster == caster && hit.spell !is null
                    && hit.spell.casting.school == 5 && hit.damage)
                casts ~= RemoteSpellBenefit(vampiricHeal, cast(int)(hit.damage * aura.amount[0] / 100));
        }
        return casts;
    }

    package void applySpellBenefit(const ref imported!"dmangos.cluster.protocol".RemoteSpellBenefit benefit)
    {
        enum vampiricHeal = 15290;
        castCustom(benefit.spell, me.player.guid, benefit.spell == vampiricHeal || benefit.spell == vampiricTouchMana
            ? CustomValues.first(benefit.amount) : CustomValues.init);
    }

    /// 2.4.3's Lightning Overload's second spells: each Lightning Bolt and Chain Lightning rank's (the same rank,
    /// half its amount, of 45284-45302).
    private static immutable uint[2][] overloadSpells = [[403, 45_284], [529, 45_286], [548, 45_287], [915, 45_288],
        [943, 45_289], [6041, 45_290], [10_391, 45_291], [10_392, 45_292], [15_207, 45_293], [15_208, 45_294],
        [25_448, 45_295], [25_449, 45_296], [421, 45_297], [930, 45_298], [2860, 45_299], [10_605, 45_300],
        [25_439, 45_301], [25_442, 45_302]];

    /**
     * 2.4.3's Lightning Overload: "Gives your Lightning Bolt and Chain Lightning spells a $s1% chance to cast a
     * second, similar spell on the same target at no additional cost that causes half damage and no threat" (its
     * tooltip): a roll at each cast, the second at its first target.
     */
    private void lightningOverload(const(SpellInfo)* spell, ulong target)
    {
        import std.random : uniform01;

        const second = rankSpell(overloadSpells, spell.id);
        if (!second)
            return;
        static immutable uint[] talent = [30_675, 30_678, 30_679, 30_680, 30_681];
        foreach (rank; talent)
            if (auto aura = me.player.auras.find(rank))
            {
                if (uniform01(me.map.random) * 100 < aura.amount[0])
                    castCustom(second, target);
                return;
            }
    }

    /**
     * Seed of Corruption: "When the target takes $s2 total damage or dies, the seed will inflict $27285s1 Shadow
     * damage to all other enemies within $27285a1 yards of the target" (its tooltip): its rank's explosion around
     * `target` (its place, if it died), the target itself spared (`excludedAreaTarget`).
     */
    package(dmangos.world) void seedBurst(UnitRef target, uint seed, bool died)
    {
        const burst = seedBurstOf(seed);
        const spell = burst ? env.worldData.spells.spell(burst) : null;
        if (spell is null || !target || me.player is null || !me.player.alive)
            return;
        const at = target.position;
        auto targets = SpellTargets(died ? TargetFlags.destLocation : TargetFlags.unit | TargetFlags.destLocation,
            died ? 0 : target.combatGuid);
        targets.dest = [at.x, at.y, at.z];
        castCustom(spell, targets, CustomValues.init);
    }

    /**
     * Prayer of Mending (2.4.3, 3.3.5a): "Places a spell on the target that heals them for $s1 the next time they
     * take damage. When the heal occurs, Prayer of Mending jumps to a raid member within $41635a1 yards. Jumps up
     * to $n times and lasts $41635d after each jump" (its tooltip): this player, struck with `aura` (41635) on it,
     * is healed its amount (33110), and the aura goes on, a charge fewer, to a random member of its group or raid
     * near it. (The jumps are cast by the one struck, so the priest's "one target at a time" is not kept past the
     * first.)
     */
    package(dmangos.world) void prayerOfMending(Aura aura)
    {
        import std.algorithm.searching : canFind;
        import std.random : uniform;

        enum uint mendingHeal = 33_110, mending = 41_635;
        const heal = aura.amount[0], left = aura.charges, by = aura.spell;
        if (me.player.auras.list.canFind!(a => a is aura))
            me.auras.removeAura(aura);
        castCustom(mendingHeal, me.player.guid, CustomValues.first(heal));
        if (left <= 1)
            return;
        import dmangos.world.spells.casting : radius;

        const r = radius(*by, 0, env.clientData);
        ulong[] near;
        foreach (who; me.map.near(me.player.position, r))
        {
            const guid = who.character.guid;
            if (guid != me.player.guid && who.character.alive && groups.sameGroup(me.player.guid, guid)
                    && who.character.position.distanceSq(me.player.position) <= r * r)
                near ~= guid;
        }
        if (near.length == 0)
            return;
        const next = near[uniform(0, near.length, me.map.random)];
        castCustom(mending, next, CustomValues.first(heal));
        if (auto unit = me.map.unit(next))
            if (unit.kind == UnitKind.player && unit.session.player !is null)
                foreach (a; unit.session.player.auras.list)
                    if (a.spell.id == mending && a.caster == me.player.guid)
                    {
                        a.charges = cast(typeof(a.charges))(left - 1);
                        unit.session.player.auras.showCharges(a, unit.session.player.values);
                    }
    }

    /// 3.3.5a's Hot Streak: its spells' crits in a row.
    private uint critsInARow;

    /// 2.4.3's Vampiric Touch (its ranks' family flag), and its party's mana.
    private enum ulong vampiricTouchFamily = 0x400_0000_0000;
    /// ditto
    private enum uint vampiricTouchMana = 34_919;

    // -----------------------------------------------------------------------
    // Spell scripts' class calls (`SpellHost`, through `dmangos.world.session.scripthost`)
    // -----------------------------------------------------------------------

    import dmangos.scripting.api : ActionResult, EntityRef;

    /// This player cast `spell` at `target` (before its hits are rolled): the spell's script hears of it (`OnCast`).
    package void spellCastScript(const(SpellInfo)* spell, ulong target)
    {
        import dmangos.scripting.api : SpellCast;

        me.scriptHooks.spellEvent(spell, SpellCast(EntityRef(me.player.guid), EntityRef(target)));
    }

    /// This player's `spell` reached `target`, or `missed` it: the spell's script hears of it (`OnHit`).
    package void spellLandedScript(const(SpellInfo)* spell, ulong target, bool missed)
    {
        import dmangos.scripting.api : SpellLanded;

        me.scriptHooks.spellEvent(spell, SpellLanded(EntityRef(me.player.guid), EntityRef(target), missed));
    }

    ActionResult hostCastCustom(EntityRef caster, uint spellId, EntityRef target, int[3] values, ubyte which)
    {
        if (caster.guid != me.player.guid)
        {
            // A creature's aura on this player whose tick its script runs here (Frost Blast): that creature casts.
            import dmangos.world.creatures.eventai : castTriggered;

            auto creature = caster.isCreature && me.map !is null ? me.map.creatureAt(caster.guid) : null;
            if (creature is null || creature.ai is null || !creature.alive)
                return ActionResult.notHere;
            creature.ai.bind(me.map);
            return creature.ai.castSpell(env.worldData.spells.spell(spellId), target.guid, castTriggered,
                CustomValues(values, which)) ? ActionResult.ok : ActionResult.notAllowed;
        }
        const result = castCustom(spellId, target.guid, CustomValues(values, which));
        return result == SpellCastResult.ok ? ActionResult.ok : result == SpellCastResult.unknown ? ActionResult.failed
            : ActionResult.notAllowed;
    }

    int classPower(EntityRef who, ubyte power)
    {
        import dmangos.world.core.defines : Power;

        if (who.guid != me.player.guid || power > Power.happiness)
            return 0;
        return cast(int) me.player.values.get!UNIT_FIELD_POWER1(cast(Power) power);
    }

    ActionResult hostSetPower(EntityRef who, ubyte power, int value)
    {
        import dmangos.world.core.defines : Power;

        if (who.guid != me.player.guid || power > Power.happiness)
            return ActionResult.notAllowed;
        me.player.modifyPower(cast(Power) power, value - classPower(who, power));
        me.flushPlayerChanges();
        return ActionResult.ok;
    }

    /// `CastHighestStealthRank` and the like: the highest rank this player knows of the chain of `firstRank`, cast at
    /// itself (its cooldown ended first, if asked).
    ActionResult hostCastHighestRank(EntityRef who, uint firstRank, bool resetCooldown)
    {
        if (who.guid != me.player.guid)
            return ActionResult.notAllowed;
        uint best;
        ubyte bestRank;
        foreach (id; me.player.spells)
        {
            const node = id in env.worldData.spells.chains;
            if ((id == firstRank || (node !is null && node.first == firstRank)) && (node is null ? 1 : node.rank) >= bestRank)
            {
                best = id;
                bestRank = node is null ? 1 : node.rank;
            }
        }
        if (!best)
            return ActionResult.failed;
        if (resetCooldown && !me.spells.spellIsReady(best))
            me.spells.clearCooldownFor(best);
        return castCustom(best, me.player.guid) == SpellCastResult.ok ? ActionResult.ok : ActionResult.notAllowed;
    }

    uint hostResetCooldowns(EntityRef who, uint family, uint schoolMask, uint except)
    {
        return who.guid == me.player.guid ? resetCooldowns(family, schoolMask, except) : 0;
    }

    /// The amounts of this player's auras of `auraType` that affect `spell` (`Aura::isAffectedOnSpell`).
    package(dmangos.world) int affectingAuraTotal(EntityRef who, const(SpellInfo)* spell, ubyte auraType)
    {
        import dmangos.world.spells.modifiers : affects;

        if (who.guid != me.player.guid)
            return 0;
        int total;
        foreach (aura; me.player.auras.list)
            foreach (k; 0 .. 3)
                if ((aura.effects & (1 << k)) && aura.type(k) == auraType && affects(aura, k, *spell))
                    total += aura.amount[k];
        return total;
    }
}
