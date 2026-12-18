/**
 * Procs: an aura that does something when something happens to its bearer (CMaNGOS's `Unit::ProcDamageAndSpell`
 * and `UnitAuraProcHandler.cpp`). What happened is a set of `ProcFlag`s (a swing dealt, a spell taken, a tick...)
 * and a `ProcHit`: the spell (none for a swing), how it landed (`ProcEx`: a hit, a crit, a dodge, a block) and
 * its damage. An aura procs on it when its flags (its `spell_proc_event` row's, else its spell's) share one,
 * when the row's school, family and hit kinds allow it, when the spell that hit is one of those its effect
 * affects (the row's family mask, else `spell_affect`'s or `EffectItemType`'s), when its weapon is in hand, when it
 * is off cooldown, and when its chance (the row's, its spell's, or a rate a minute at the weapon's speed) rolls.
 *
 * What a proc does is its effect's: a Proc Trigger Spell casts its spell at the other unit (its own targets decide
 * where it lands), a dummy or an override class script does its class's thing (`dmangos.world.spells.classspells`); a
 * proc uses a charge, and an aura out of charges goes. Spells cast by procs set off no procs themselves.
 */
module dmangos.world.spells.procs;

import std.typecons : Flag, No, Yes;

import dmangos.world.character.runes : runeTalentProc;
import dmangos.world.spells.aurahandlers : ProcFlag;
import dmangos.world.data.clientdata : ProcOptions;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.spells : familyFlagsMeet, SpellInfo, SpellProcEvent;
import dmangos.clientversion : isTbc, isWotlk;

/// How a hit that may set off procs landed (`ProcFlagsEx`).
enum ProcEx : uint
{
    none = 0,
    normalHit = 0x1,
    criticalHit = 0x2,
    miss = 0x4,
    resist = 0x8,
    dodge = 0x10,
    parry = 0x20,
    block = 0x40,
    evade = 0x80,
    immune = 0x100,
    deflect = 0x200,
    absorb = 0x400,
    reflect = 0x800,
    triggerOnNoDamage = 0x10000, /// `PROC_EX_EX_TRIGGER_ON_NO_DAMAGE`: a hit procs it even without damage
    periodicPositive = 0x40000,
    castEnd = 0x80000,
}

/// What set procs off: the spell (null: a swing or an auto shot), how it landed, its damage (or healing).
struct ProcHit
{
    const(SpellInfo)* spell;
    uint procEx = ProcEx.normalHit;
    uint damage;
    ubyte hand;            /// the `AttackType` of a swing or weapon ability (a rate a minute is at its speed)
    bool damaging = true;  /// it dealt damage or healing (a debuff that lands deals none)
    bool healTick;         /// it is a heal over time's tick
}

/// The proc flags a spell's hit is (CMaNGOS's `Spell::PrepareMasksForProcSystem`): for its caster, and with
/// `victim` for its target. A melee or ranged ability is one, a spell is helpful or harmful.
uint spellProcFlags(const ref SpellInfo spell, Flag!"positive" positive, Flag!"victim" victim) pure nothrow @nogc @safe
{
    import dmangos.world.spells.ids : DamageClass;

    enum uint isAbility = 0x10, autoRepeat = 0x20; // SPELL_ATTR_IS_ABILITY; SPELL_ATTR_EX2_AUTO_REPEAT
    uint flag;
    if (spell.casting.dmgClass == DamageClass.melee)
        flag = ProcFlag.dealMeleeAbility;
    else if (spell.casting.dmgClass == DamageClass.ranged)
        flag = spell.attributesEx2 & autoRepeat ? ProcFlag.dealRangedAttack : ProcFlag.dealRangedAbility;
    else if (positive)
        flag = spell.attributes & isAbility ? ProcFlag.dealHelpfulAbility : ProcFlag.dealHelpfulSpell;
    else if (spell.attributesEx2 & autoRepeat)
        flag = ProcFlag.dealRangedAttack; // a wand
    else
        flag = spell.attributes & isAbility ? ProcFlag.dealHarmfulAbility : ProcFlag.dealHarmfulSpell;
    return victim ? flag << 1 : flag; // each taken flag is the dealt one's next bit
}

/// `ProcEx` of a swing's outcome (`dmangos.world.combat.MeleeHitOutcome`).
uint procExOfSwing(uint outcome) pure nothrow @nogc @safe
{
    import dmangos.world.combat : MeleeHitOutcome;

    switch (outcome)
    {
    case MeleeHitOutcome.miss:
        return ProcEx.miss;
    case MeleeHitOutcome.dodge:
        return ProcEx.dodge;
    case MeleeHitOutcome.parry:
        return ProcEx.parry;
    case MeleeHitOutcome.block:
        return ProcEx.block | ProcEx.normalHit;
    case MeleeHitOutcome.evade:
        return ProcEx.evade;
    case MeleeHitOutcome.crit:
        return ProcEx.criticalHit;
    default:
        return ProcEx.normalHit;
    }
}

/**
 * Whether an aura whose proc flags are `auraFlags` (and its `spell_proc_event` row `event`, or null) procs at all
 * on `flags` happening with `hit` (`SpellMgr::IsSpellProcEventCanTriggeredBy`): a kill always; a tick only for an
 * aura of ticks or of harmful spells; the row's school and family; then its hit kinds (none listed: a hit or a crit).
 */
bool procEventMatches(uint auraFlags, const(SpellProcEvent)* event, uint flags, const ref ProcHit hit)
    pure nothrow @nogc @safe
{
    if (!(auraFlags & flags))
        return false;
    if (auraFlags & flags & ProcFlag.kill)
        return true;
    if ((flags & auraFlags & ProcFlag.dealHarmfulPeriodic) && auraFlags != ProcFlag.dealHarmfulPeriodic
            && !(auraFlags & (hit.healTick ? healingFlags : ProcFlag.dealHarmfulSpell | ProcFlag.dealHarmfulAbility)))
        return false;
    if ((flags & auraFlags & ProcFlag.takeHarmfulPeriodic) && auraFlags != ProcFlag.takeHarmfulPeriodic
            && !(auraFlags & (ProcFlag.takeHarmfulSpell | ProcFlag.takeHarmfulAbility)))
        return false;
    // A cast's end procs only what asks for it (Elemental Focus: `PROC_EX_CAST_END`).
    if (hit.procEx == ProcEx.castEnd && (event is null || !(event.procEx & ProcEx.castEnd)))
        return false;
    uint required;
    if (event !is null)
    {
        required = event.procEx;
        if (hit.spell is null)
        {
            if (event.schoolMask && !(event.schoolMask & 1)) // a swing is physical
                return false;
        }
        else
        {
            if (event.schoolMask && !(event.schoolMask & (1u << hit.spell.casting.school)))
                return false;
            if (event.family && event.family != hit.spell.casting.spellFamilyName)
                return false;
        }
    }
    if (required == ProcEx.none)
        return (hit.procEx & (ProcEx.castEnd | ProcEx.normalHit | ProcEx.criticalHit)) != 0;
    if (required & ProcEx.triggerOnNoDamage)
        return true;
    return (required & hit.procEx) != 0;
}

/// The proc flags of one's own direct heals and other help.
private enum uint healingFlags = ProcFlag.dealHelpfulSpell | ProcFlag.dealHelpfulAbility;

/// The spell family mask effect `i` of `spell` affects: `spell_affect`'s, else `EffectItemType`.
ulong affectMaskOf(const(SpellInfo)* spell, size_t i) pure nothrow @nogc @safe
{
    return spell.casting.affectMask[i] || spell.casting.affectMask3[i] ? spell.casting.affectMask[i] : spell.itemType[i];
}

/// ditto: the words past the first two (3.3.5a's third; a Forever realm's third and fourth).
ulong affectMask3Of(const(SpellInfo)* spell, size_t i) pure nothrow @nogc @safe
{
    return spell.casting.affectMask3[i];
}

/**
 * Whether effect `i` of the aura of `auraSpell` procs on `hit`'s spell (`Unit::IsTriggeredAtSpellProcEvent`'s
 * per-effect checks and `Aura::CanProcFrom`): the row's family mask for the effect, else the effect's own affect mask
 * (none: any spell that dealt damage or healing, or any at all if the row asks for no damage). A swing passes.
 */
bool effectProcsOn(const(SpellInfo)* auraSpell, size_t i, const(SpellProcEvent)* event, const ref ProcHit hit)
    pure nothrow @nogc @safe
{
    if (hit.spell is null)
        return true;
    if (event !is null && (event.familyMask[i] || event.familyMask3))
        return familyFlagsMeet(hit.spell.casting, event.familyMask[i], event.familyMask3);
    const required = event is null ? ProcEx.none : event.procEx;
    const ownMask = event is null || !event.schoolMask;
    const mask = ownMask ? affectMaskOf(auraSpell, i) : 0, mask3 = ownMask ? affectMask3Of(auraSpell, i) : 0;
    if (mask || mask3)
        return familyFlagsMeet(hit.spell.casting, mask, mask3);
    // "Each time one of your spells deals periodic damage" and "Your healing spells" have the one flag for a tick: an
    // aura that names no spells hears a heal's if it hears heals.
    const heard = event !is null && event.procFlags ? event.procFlags : auraSpell.casting.procFlags;
    if (hit.healTick && !(heard & healingFlags))
        return false;
    if (required & ProcEx.triggerOnNoDamage)
        return true;
    if (required == ProcEx.none)
        return (hit.procEx & ProcEx.castEnd) || ((hit.procEx & (ProcEx.normalHit | ProcEx.criticalHit)) && hit.damaging);
    return !((required & (ProcEx.normalHit | ProcEx.criticalHit) & hit.procEx) && !hit.damaging);
}

/**
 * The bits of Classic Era's `ProcTypeMask_0` (SpellAuraOptions, the later encoding) that mean what 1.12's
 * `ProcFlags` bits mean: 0 to 20, from a kill (0x2) to a damage over time taken (0x80000) and any damage taken
 * (0x100000). Of the 1065 auras with flags in either, 951 have the same mask in both; in the rest these bits agree
 * but where Classic Era changed the aura. Bit 21 does not: 1.12's is a trap going off (Entrapment only), Classic
 * Era's rides on damage over time (Nightfall, Pyroclasm); 0x80000000 rides on every damage over time taken; the
 * others are events 1.12 has not. docs/FORMULAS.md, "Procs".
 */
enum uint procFlagsShared = 0x1F_FFFF;

/// Classic Era's `ProcTypeMask_0` as 1.12 `ProcFlag`s: its shared bits.
uint procFlagsOf(uint typeMask) pure nothrow @nogc @safe
{
    return typeMask & procFlagsShared;
}

/// What an aura procs on and how often (`procRule`), for any unit's aura.
struct ProcRule
{
    uint flags;                    /// `ProcFlag`s
    float chance = 0;              /// percent
    float ppm = 0;                 /// procs a minute at the weapon's speed (the world database's); 0: by `chance`
    uint cooldown;                 /// milliseconds before it may proc again
    bool blizzardCooldown;         /// `cooldown` is Blizzard's (SpellAuraOptions), not the world database's
    const(SpellProcEvent)* event;  /// the world database's row (hit kinds, school, family masks), or null
}

/**
 * What the aura of `spell` procs on, and how often: its flags, chance and charges are its spell's (the 1.12
 * Spell.dbc's), or the world database's `spell_proc_event` row `event` where that names flags the data has none of
 * (Improved Blizzard) or narrows them; its rate a minute, hit kinds, school and family masks are the row's (no
 * Blizzard data holds them); its cooldown is Blizzard's `ProcCategoryRecovery` (`procs`, Classic Era's
 * SpellAuraOptions) where Classic Era has the aura as 1.12 has it (the same flags, chance and charges), else the
 * row's. docs/FORMULAS.md, "Procs".
 */
ProcRule procRule(const(SpellInfo)* spell, const(SpellProcEvent)* event, const ProcOptions[uint] procs)
    pure nothrow @safe
{
    ProcRule rule;
    rule.event = event;
    rule.flags = event !is null && event.procFlags ? event.procFlags : spell.casting.procFlags;
    rule.chance = event !is null && event.customChance ? event.customChance : spell.casting.procChance;
    if (event !is null)
    {
        rule.ppm = event.ppmRate;
        rule.cooldown = event.cooldown;
    }
    if (const options = spell.id in procs)
        if (procFlagsOf(options.typeMask) == spell.casting.procFlags && options.chance == spell.casting.procChance
                && options.charges == spell.casting.procCharges)
        {
            rule.cooldown = options.recovery;
            rule.blizzardCooldown = true;
        }
    return rule;
}

///
unittest
{
    SpellInfo shield;
    shield.id = 324; // Lightning Shield: the world database's 3 s, Blizzard's 3.5 s
    shield.casting.procFlags = 0x222A8;
    shield.casting.procChance = 100;
    shield.casting.procCharges = 3;
    SpellProcEvent row;
    row.cooldown = 3000;
    row.procEx = ProcEx.normalHit;
    assert(procRule(&shield, &row, null).cooldown == 3000, "no Blizzard data: the row's");
    ProcOptions[uint] procs;
    procs[324] = ProcOptions(0x222A8, 0, 100, 3500, 3);
    auto rule = procRule(&shield, &row, procs);
    assert(rule.cooldown == 3500 && rule.blizzardCooldown && rule.flags == 0x222A8 && rule.chance == 100);
    procs[324] = ProcOptions(0x222A8 | 0x14000, 0, 100, 10_000, 3); // as if Classic Era had changed it
    assert(procRule(&shield, &row, procs).cooldown == 3000, "not the aura 1.12 has: the row's");
    procs[324] = ProcOptions(0x800222A8, 0, 100, 3500, 3); // a later bit beside 1.12's
    assert(procRule(&shield, &row, procs).cooldown == 3500);
    assert(procFlagsOf(0x00250000) == 0x50000, "Nightfall: Classic Era's bit 21 is not 1.12's trap");
}

/// `Unit::GetPPMProcChance`: the chance in percent of a proc `ppm` times a minute at `attackTime` ms a swing.
float ppmChance(uint attackTime, float ppm) pure nothrow @nogc @safe
{
    return attackTime * ppm / 600.0f;
}

/// Incoming events that can deal damage.
package enum uint damageTakenProcFlags = ProcFlag.takeMeleeSwing | ProcFlag.takeMeleeAbility | ProcFlag.takeRangedAttack
    | ProcFlag.takeRangedAbility | ProcFlag.takeHarmfulAbility | ProcFlag.takeHarmfulSpell | ProcFlag.takeHarmfulPeriodic;

/// The flags of what happened to the unit itself, as opposed to what it did.
enum uint takenProcFlags = damageTakenProcFlags | ProcFlag.takeHelpfulAbility | ProcFlag.takeHelpfulSpell;

/// See the module documentation.
final class Procs
{
    import dmangos.world.spells.aurahandlers : PlayerAuras;
    import dmangos.world.spells.classspells : ClassRules;
    import dmangos.world.spells.effecthandlers : SpellEffects;
    import dmangos.world.session.scripthost : ScriptHooks;
    import dmangos.world.spells.spellhandlers : Spells;
    import dmangos.world.character.roles : peer, PlayerPresence;
    import dmangos.world.character : Character;
    import dmangos.world.session : Handles, WorldState;

    import dmangos.world.core.worldenvironment : WorldEnvironment;

    private PlayerPresence me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        PlayerAuras auras;
        ClassRules classRules;
        SpellEffects effects;
        ScriptHooks scriptHooks;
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

    /**
     * A modifier's last charge spent (`Spells.spendChargedMods`): it goes. On a Forever realm, Rapid Recuperation's
     * "increased to $s2% when Rapid Killing is consumed" (`foreverrules.rapidRecuperationBoosted`): its buff, at its
     * second effect's share.
     */
    package(dmangos.world) void chargedModSpent(Aura aura)
    {
        import dmangos.world.spells.foreverrules : rapidRecuperationBoosted, rapidRecuperationBuff;

        const consumed = aura.spell.id;
        auras.removeAura(aura);
        if (!env.settings.forever)
            return;
        foreach (talent; me.state.auras.list)
            if (rapidRecuperationBoosted(env.clientData, consumed, talent.spell.id))
            {
                classRules.castCustom(env.clientData.foreverSpell(rapidRecuperationBuff), me.state.guid,
                    CustomValues.first(talent.amount[1]));
                return;
            }
    }

    /**
     * An enemy of `level` died under `aura`, this player's: on a Forever realm, Rapid Killing's "or it dies while
     * afflicted by your Serpent Sting" (`foreverrules.rapidKillingFromSting`), its buff as its kill gives it, for
     * an enemy worth experience (as a kill's proc, `CombatHandlers.killedCreature`).
     */
    package(dmangos.world) void diedUnder(const Aura aura, Creature dead)
    {
        import dmangos.world.character.experience : grayLevel;
        import dmangos.world.spells.foreverrules : rapidKillingFromSting;

        if (!env.settings.forever || aura.caster != me.state.guid)
            return;
        spreadContagion(aura, dead);
        if (dead.values.level <= grayLevel(me.state.level))
            return;
        foreach (talent; me.state.auras.list)
            if (rapidKillingFromSting(env.clientData, aura.spell, talent.spell.id))
                foreach (i; 0 .. 3)
                    if ((talent.effects & (1 << i)) && talent.type(i) == AuraType.procTriggerSpellWithValue
                        && talent.spell.triggerSpell[i])
                    {
                        classRules.castCustom(talent.spell.triggerSpell[i], me.state.guid,
                            CustomValues.first(talent.amount[i]));
                        return;
                    }
    }

    /**
     * Devouring Contagion (`foreverpriest.contagionSpread`): this priest's Devouring Plague `aura` on `dead` jumps to
     * as many enemies near it as the talent says, each for what was left of it.
     */
    private void spreadContagion(const Aura aura, Creature dead)
    {
        import dmangos.world.combat.relations : canAttack;
        import dmangos.world.combat.unit : combatRelations;
        import dmangos.world.spells.foreverpriest : contagionSpread;

        const spread = contagionSpread(env.clientData, me.state.auras.list, *aura.spell);
        if (spread[1] <= 0 || aura.duration <= 0 || me.map is null)
            return;
        int left = spread[1];
        const priest = me.map.unit(me.state.guid).combatRelations(env.clientData);
        foreach (c; me.map.creaturesNear(dead.position, spread[0]))
        {
            if (left == 0)
                break;
            if (c is dead || !c.alive || c.ai is null || !canAttack(priest, c.ai.relatingOf, env.clientData))
                continue;
            classRules.castCustom(aura.spell.id, c.guid);
            foreach (plague; c.auras.list)
                if (plague.spell.id == aura.spell.id && plague.caster == me.state.guid)
                    plague.duration = aura.duration;
            --left;
        }
    }

    /// Dark Inspiration (`foreverpriest.darkInspires`): its buff as this priest's `spell` hits or ticks.
    package(dmangos.world) void darkInspiredBy(const(SpellInfo)* spell, int tick, int ticks)
    {
        import dmangos.world.spells.foreverpriest : darkInspirationBuff, darkInspires;

        if (!env.settings.forever)
            return;
        const percent = darkInspires(env.clientData, me.state.auras.list, *spell, tick, ticks);
        if (percent > 0)
            classRules.castCustom(env.clientData.foreverSpell(darkInspirationBuff), me.state.guid,
                CustomValues.first(percent));
    }

    import core.time : MonoTime, msecs;
    import std.algorithm.searching : canFind;
    import std.random : uniform01;
    import dmangos.world.spells.auras : Aura, AuraType;
    import dmangos.world.spells.classspells : CustomValues;
    import dmangos.world.spells.physicalclasses : flatChanceProcs, procOnTrapActivation, trapActivationProcs;
    import dmangos.world.spells.aurahandlers : ProcFlag;
    import dmangos.world.spells.procs : effectProcsOn, ppmChance, procEventMatches, ProcHit, ProcRule, procRule, takenProcFlags;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.spells.glyphs : aspectOfTheViper;
    import dmangos.world.spells.ids : SpellEffect;
    import dmangos.world.spells.modifiers : SpellModOp;
    import dmangos.world.spells.wotlkclassprocs : empoweredFire;
    import dmangos.world.spells.wotlktalents : focusMagic, piercingShots;
    import dmangos.world.spells : SpellProcEvent;
    import dmangos.world.combat.unit : UnitKind, UnitRef;

    /// What a proc casts (`TriggerProccedSpell`): its spell, by this player, at a unit, with amounts of its own if any.
    static struct ProcCast
    {
        uint spell;
        ulong target;
        CustomValues custom;
        const(SpellInfo)* by; /// the aura that procced it (`m_triggeredByAuraSpell`)
    }

    private MonoTime[uint] procReadyAt; // an aura's spell -> when it may proc again (`spell_proc_event.Cooldown`)

    /// The aura of `spell` does not proc for `ms` (a script's wait: `SpellContext.startWait`); whether it waits.
    package(dmangos.world) void startWait(uint spell, uint ms)
    {
        const ready = env.now() + ms.msecs;
        if (const waitingUntil = spell in procReadyAt)
            if (*waitingUntil >= ready)
                return;
        procReadyAt[spell] = ready;
    }
    /// ditto
    package(dmangos.world) bool waiting(uint spell) const
    {
        const at = spell in procReadyAt;
        return at !is null && *at > env.now();
    }

    /// The procs of `flags` happening with `other` (see `procAuras`): each aura that procs on it rolls, then does
    /// what its effects do; the casts come last, once no aura is looked at any more.
    package(dmangos.world) void runProcs(uint flags, UnitRef other, const ProcHit hit)
    {
        static struct Rolled
        {
            Aura aura;
            ubyte effects;
            ProcRule rule;
        }

        Rolled[] rolled;
        const now = env.now();
        const victim = (flags & takenProcFlags) != 0;
        foreach (aura; me.state.auras.list)
        {
            if (aura.has(AuraType.procTriggerDamage)) // Holy Shield's kind: on a block, `blockDamageProcs`
                continue;
            auto rule = procRule(aura.spell, env.worldData.spells.procEvent(aura.spell.id), env.clientData.procOptions);
            static if (isWotlk)
            {
                import dmangos.world.spells.wotlkprocs : eternalsChance, isEarthliving, ownHealthAllows, targetHealthAllows,
                    wotlkProcRule;

                wotlkProcRule(aura.spell, flags, rule);
                if ((other && !targetHealthAllows(aura.spell, other.seenFields.health, other.seenFields.maxHealth))
                        || !ownHealthAllows(aura.spell, me.state.values.health, me.state.values.maxHealth))
                    continue;
                if (other && isEarthliving(aura.spell))
                    rule.chance += eternalsChance(me.state.auras.list, other.seenFields.health, other.seenFields.maxHealth);
            }
            const event = rule.event;
            const auraFlags = rule.flags;
            if (trapActivationProcs.canFind(aura.spell.id) && !(flags & procOnTrapActivation))
                continue; // Entrapment: a trap's, not any harmful spell's (dmangos.world.spells.physicalclasses)
            if (!procEventMatches(auraFlags, event, flags, hit))
                continue;
            // An aura does not proc on its own spell (but on its ticks).
            if (hit.spell !is null && hit.spell.id == aura.spell.id && !(auraFlags & ProcFlag.takeHarmfulPeriodic))
                continue;
            if (!victim && !procWeaponFits(aura.spell, hit))
                continue;
            ubyte effects;
            foreach (i; 0 .. 3)
                if ((aura.effects & (1 << i)) && effectProcsOn(aura.spell, i, event, hit))
                    effects |= 1 << i;
            if (!effects)
                continue;
            if (const at = aura.spell.id in procReadyAt)
                if (*at > now)
                    continue;
            float chance = rule.chance;
            if (!victim && rule.ppm && !flatChanceProcs.canFind(aura.spell.id))
                chance = ppmChance(me.state.stats.attackTime[hit.hand < 3 ? hit.hand : 0], rule.ppm);
            chance = spells.spellMod(SpellModOp.chanceOfSuccess, aura.spell, chance);
            if (uniform01(me.map.random) * 100 >= chance)
                continue;
            rolled ~= Rolled(aura, effects, rule);
        }
        ProcCast[] casts;
        Aura[] spent;
        foreach (r; rolled)
        {
            bool procced;
            const before = casts.length;
            foreach (i; 0 .. 3)
                if (r.effects & (1 << i))
                {
                    bool done;
                    procced |= scriptedProc(r.aura, i, flags, hit, other, casts, done) ? done
                        : procEffect(r.aura, i, hit, other, casts);
                }
            foreach (ref c; casts[before .. $])
                c.by = r.aura.spell;
            if (!procced)
                continue;
            // Blizzard's recovery where it has the aura (Lightning Shield's 3.5 s), else spell_proc_event's.
            if (r.rule.cooldown)
                startWait(r.aura.spell.id, r.rule.cooldown);
            if (r.aura.charges && --r.aura.charges == 0)
                spent ~= r.aura;
            me.state.auras.showCharges(r.aura, me.state.values);
        }
        foreach (aura; spent)
            if (me.state.auras.list.canFind!(a => a is aura)) // (unless what it did took it away already)
                auras.removeAura(aura);
        foreach (c; casts)
            if (const spell = env.worldData.spells.spell(c.spell))
            {
                auto custom = c.custom;
                custom.by = c.by;
                if (other.node && c.target == other.combatGuid && !me.map.unit(c.target))
                {
                    if (procTargetsCaster(*spell))
                        classRules.castCustom(spell, SpellTargets(TargetFlags.unit, me.state.guid), custom);
                    else
                        spells.castProcAtReplica(spell, other.combatGuid, other.node, custom);
                }
                else
                    classRules.castCustom(spell, SpellTargets(TargetFlags.unit, c.target ? c.target : me.state.guid), custom);
            }
    }

    private bool procTargetsCaster(const ref SpellInfo spell)
    {
        import dmangos.world.spells.ids : ImplicitTarget;

        foreach (i, effect; spell.effect)
            if (effect && (spell.implicitTargetA[i] != ImplicitTarget.caster
                || spell.casting.implicitTargetB[i] != ImplicitTarget.none))
                return false;
        return true;
    }

    /**
     * A Forever talent's dummy procced (`foreverrules`): Improved Berserker Rage's freedom, Heating Up, Venom, Fingers
     * of Frost, Weaponmaster's sword, Lacerating Strikes' bleed. Whether it was one (`procced`: whether it did).
     */
    private bool foreverDummyProc(Aura aura, size_t i, const ref ProcHit hit, UnitRef other, ref ProcCast[] casts,
        out bool procced)
    {
        import std.algorithm.searching : canFind;
        import dmangos.world.spells.foreverrules : fingersOfFrostProc, foreverProc, freedByBerserkerRage,
            heatingUpBuff, heatingUpStacks, laceratingBleed, laceratingTick, venomBuffAt;

        import dmangos.world.spells.foreverhooks : contingencyStruck, mendingStruck;
        import dmangos.world.spells.foreverpaladin : sealOfFuryHit;

        if (mendingStruck(character, aura) || contingencyStruck(character, aura, i)) // (a Forever realm's Prayer of Mending, or
            return true; // Contingency Plan, on this player, struck)

        if (other && landed(hit)) // (Seal of Fury's Holy damage at a swing)
            if (const struck = sealOfFuryHit(env.clientData, aura.spell.id, i, aura.spell.triggerSpell[i]))
            {
                casts ~= ProcCast(struck, other.combatGuid);
                return procced = true;
            }
        if (other && landed(hit))
            if (const tick = laceratingTick(env.clientData, aura.spell.id, aura.amount[i], hit.damage))
            {
                casts ~= ProcCast(env.clientData.foreverSpell(laceratingBleed), other.combatGuid,
                    CustomValues.first(tick));
                return procced = true;
            }
        if (hit.spell !is null && freedByBerserkerRage(env.clientData, aura.spell.id, i, aura.amount[i],
            hit.spell.id, uniform01 * 100))
        {
            foreach (slowed; me.state.auras.list.dup)
                if (slowed.has(AuraType.modDecreaseSpeed) || slowed.has(AuraType.modRoot))
                    auras.removeAura(slowed);
            return procced = true;
        }
        if (hit.spell !is null && landed(hit))
        {
            const crit = (hit.procEx & ProcEx.criticalHit) != 0;
            if (const stacks = hit.damage ? heatingUpStacks(env.clientData, aura.spell.id, i,
                hit.spell.casting.spellFamilyName, hit.spell.casting.spellFamilyFlags,
                hit.spell.casting.spellIconId, crit) : 0)
            {
                foreach (_; 0 .. stacks)
                    casts ~= ProcCast(env.clientData.foreverSpell(heatingUpBuff), me.state.guid);
                return procced = true;
            }
        }
        if (const buff = venomBuffAt(env.clientData, aura.spell.id, hit.spell, landed(hit)))
        {
            casts ~= ProcCast(buff, me.state.guid);
            return procced = true;
        }
        if (hit.spell !is null && landed(hit))
            if (const buff = fingersOfFrostProc(env.clientData, aura.spell.id, i, aura.amount[i],
                hit.spell.casting.spellFamilyName,
                hit.spell.casting.applyAuraName[].canFind(AuraType.modDecreaseSpeed), uniform01 * 100))
            {
                auto c = ProcCast(buff, me.state.guid);
                c.custom = CustomValues.first(aura.amount[0]); // (its spells: the talent's $m1)
                casts ~= c;
                return procced = true;
            }
        if (const extra = foreverProc(env.clientData, aura.spell.id, i, aura.amount[i], handWeapon(hit),
            uniform01 * 100))
        {
            if (effects.extraAttacksExecuting) // (an extra swing grants no more of them)
                return true;
            casts ~= ProcCast(extra, me.state.guid);
            return procced = true;
        }
        return false;
    }

    /**
     * A tick of this player's damage over time (`spell`: Corruption, Shadow Word: Pain, Drain Life) dealt `damage`
     * to `victim`: its procs (Nightfall), and what the victim's auras do to it (Vampiric Embrace).
     */
    package void tickProcs(UnitRef victim, const(SpellInfo)* spell, uint damage)
    {
        import dmangos.world.spells.procs : ProcEx;

        if (!victim || !victim.alive)
            return;
        const hit = ProcHit(spell, ProcEx.normalHit, damage, 0, damage != 0);
        auras.procAuras(ProcFlag.dealHarmfulPeriodic, victim, hit);
        if (victim.alive)
            classRules.victimAuraProcs(victim, ProcFlag.dealHarmfulPeriodic, hit);
    }

    /// A tick of this player's heal over time (`spell`) healed `target` for `healed`: its class's rules, and its procs (a
    /// relic's, Val'anyr's).
    package void healTicked(UnitRef target, const(SpellInfo)* spell, uint healed)
    {
        classRules.classHealed(spell, target);
        auto hit = ProcHit(spell, ProcEx.normalHit, healed, 0, healed != 0);
        hit.healTick = true;
        auras.procAuras(ProcFlag.dealHarmfulPeriodic, target, hit);
    }

    /// Effect `i` of `aura` procs, at what `flags` say happened: whether its spell's script decided (`AuraProcced`),
    /// and whether it did it (`done`), with what it `casts`, or refused.
    private bool scriptedProc(Aura aura, size_t i, uint flags, const ref ProcHit hit, UnitRef other, ref ProcCast[] casts,
        out bool done)
    {
        import dmangos.scripting.api : AuraProcced, EntityRef, ProcSpell;

        enum uint helpful = ProcFlag.dealHelpfulAbility | ProcFlag.dealHelpfulSpell | ProcFlag.takeHelpfulAbility
            | ProcFlag.takeHelpfulSpell;
        bool refused;
        const(ProcSpell)[] asked;
        done = scriptHooks.auraProcced(aura.spell, AuraProcced(EntityRef(aura.caster), EntityRef(me.state.guid),
            EntityRef(other ? other.combatGuid : 0), cast(ubyte) i, aura.amount[i], hit.damage,
            hit.healTick || (flags & helpful) != 0, hit.spell is null ? 0 : hit.spell.id, hit.hand,
            hit.spell is null ? 0 : 1 << hit.spell.casting.school, aura.charges,
            (hit.procEx & ProcEx.criticalHit) != 0, hit.spell is null ? 0 : hit.spell.casting.spellFamilyName,
            hit.spell is null ? 0 : hit.spell.casting.spellFamilyFlags,
            hit.spell is null ? 0 : hit.spell.casting.spellFamilyFlags3,
            (hit.procEx & (ProcEx.block | ProcEx.parry | ProcEx.dodge)) != 0, other && other.alive,
            (flags & procOnTrapActivation) != 0, landed(hit)), refused, asked);
        foreach (ref a; asked)
            casts ~= ProcCast(a.spell, a.target.guid, a.given ? CustomValues.first(a.amount) : CustomValues.init);
        return done || refused;
    }

    /// What effect `i` of an aura that procced does; true if it did anything (then a charge goes).
    private bool procEffect(Aura aura, size_t i, const ref ProcHit hit, UnitRef other, ref ProcCast[] casts)
    {
        switch (aura.type(i))
        {
        case AuraType.procTriggerSpell, AuraType.procTriggerSpellWithValue:
            if (env.settings.forever) // a Forever talent's rule (`foreverrules`): Bloodthrill's Overpower
            {
                import dmangos.world.combat : MeleeHitOutcome;
                import dmangos.world.spells.foreverrules : bloodthrillProc;
                const set = other ? other.auraSet : null;
                const opens = bloodthrillProc(env.clientData, aura.spell.id, hit.hand, set is null ? null : set.list,
                    me.state.guid);
                if (opens > 0)
                    classRules.swingDodgedBy(other.combatGuid, MeleeHitOutcome.dodge);
                if (opens >= 0)
                    return opens > 0;
                if (hit.spell !is null && !wintersChillHit(aura, hit, other))
                    return false;
                if (hit.spell !is null) // (Missile Barrage's chance, by the spell, at a hit that landed)
                {
                    import dmangos.world.spells.foreverrules : missileBarrageChance;
                    const chance = missileBarrageChance(env.clientData, aura.spell.id, aura.amount[0],
                        hit.spell.casting.spellFamilyName, hit.spell.casting.spellFamilyFlags,
                        hit.spell.casting.spellIconId);
                    if (chance >= 0 && (!landed(hit) || uniform01 * 100 >= chance))
                        return false;
                }
                import dmangos.world.spells.foreverrules : bloodCrazeProcs, bootKnifeProcs, exposeArmorRefunds,
                    quickGetawayProcs;
                if (!exposeArmorRefunds(env.clientData, aura.spell.id, aura.amount[2], hit.spell, landed(hit),
                        spells.combo.spending)
                        || !bootKnifeProcs(env.clientData, aura.spell.id, aura.amount[0], hit.spell, landed(hit),
                        uniform01 * 100) || !quickGetawayProcs(env.clientData, aura.spell.id, hit.spell, landed(hit))
                        || !bloodCrazeProcs(env.clientData, aura.spell.id, aura.amount[1], hit,
                        me.state.values.maxHealth))
                    return false;
                import dmangos.world.spells.foreverrules : exposePreyProcs, exposePreyMs;
                if (const prey = exposePreyProcs(env.clientData, aura.spell.id, set is null ? null : set.list))
                {
                    if (prey < 0)
                        return false;
                    import dmangos.world.spells.aurastate : AuraState;
                    alias Kind = typeof(classRules).ReactiveKind;
                    classRules.modifyAuraState(AuraState.defense, Yes.on); // (Mongoose Bite's, as a dodge's)
                    classRules.reactiveLeft[Kind.defense] = exposePreyMs;
                }
            }
            auto c = ProcCast(aura.spell.triggerSpell[i], other ? other.combatGuid : me.state.guid);
            if (aura.type(i) == AuraType.procTriggerSpellWithValue)
                c.custom = CustomValues.first(aura.amount[i]);
            if (isWotlk && !c.spell && !piercingShots(character, aura, hit, c))
                return false;
            if (!classRules.procTrigger(aura, i, hit, other, c))
                return false;
            const trigger = env.worldData.spells.spell(c.spell);
            // An extra swing grants no more of them (CMaNGOS's `m_extraAttacksExecuting`).
            if (trigger is null || (effects.extraAttacksExecuting && trigger.hasEffect(SpellEffect.addExtraAttacks)))
                return false;
            casts ~= c;
            return true;
        case AuraType.dummy:
            bool procced;
            if (env.settings.forever && foreverDummyProc(aura, i, hit, other, casts, procced))
                return procced;
            return classRules.dummyProc(aura, i, hit, other, casts);
        case AuraType.modSpellCritChance:
            return isWotlk && focusMagic(aura, hit, casts);
        case AuraType.obsModMana:
            return isWotlk && aspectOfTheViper(character, aura, casts);
        case AuraType.periodicDummy: // 3.3.5a: Reaping, Blood of the North, Death Rune Mastery
            return runeTalentProc(character, aura, hit);
        case AuraType.overrideClassScripts:
            return classRules.scriptProc(aura, i, hit, other, casts);
        case AuraType.addFlatModifier, AuraType.addPctModifier: // their charges go as the spells they change are cast
            return empoweredFire(character, aura, i, casts); // (Empowered Fire's mana too)
        case AuraType.modMeleeHaste: // Blade Flurry, Flurry
            return classRules.hasteProc(aura, i, hit, other, casts);
        case AuraType.reflectSpells: // Spell Reflection: its charge goes as it sends a spell back (`reflectsSpell`)
            return false;
        case AuraType.raidProcFromChargeWithValue: // Prayer of Mending: it heals, then jumps (its charges go with it)
            static if (isTbc)
                classRules.prayerOfMending(aura);
            return false;
        default:
            return aura.charges != 0; // a proc that only counts (`HandleNULLProc`): a charge goes
        }
    }

    /// Whether `hit` landed: a hit or a crit, not a cast's end (a Forever talent's with no proc row sees both).
    private static bool landed(const ref ProcHit hit)
    {
        return (hit.procEx & (ProcEx.normalHit | ProcEx.criticalHit)) != 0;
    }

    /// A Forever realm's Winter's Chill (`foreverrules.wintersChillHit`) at `hit` on `other`: whether it applies its
    /// debuff (its own proc's way, its chance); Cone of Cold spends the caster's debuff there.
    private bool wintersChillHit(Aura aura, const ref ProcHit hit, UnitRef other)
    {
        import dmangos.world.spells.auraapplication : loseAuraOf;
        import dmangos.world.spells.foreverrules : wintersChillDebuff, WintersChillHit, wintersChillHit;

        const what = wintersChillHit(env.clientData, aura.spell.id, hit.spell.casting.spellFamilyName,
            hit.spell.casting.spellFamilyFlags, hit.spell.casting.spellIconId, classRules.fingersOfFrost(hit.spell));
        if (what == WintersChillHit.spends && other)
            if (auto set = other.auraSet)
                foreach (chill; set.list.dup)
                    if (chill.spell.id == wintersChillDebuff && chill.caster == me.state.guid)
                        loseAuraOf(me.map, other, chill);
        return what == WintersChillHit.notIts || what == WintersChillHit.applies;
    }

    /**
     * Whether the weapon an aura needs (its spell's `EquippedItemClass`: a weapon of its subclasses for the hand
     * that struck, a shield) is in hand: Sword Specialization procs on sword swings only.
     */
    private bool procWeaponFits(const(SpellInfo)* spell, const ref ProcHit hit)
    {
        import dmangos.world.core.defines : equipmentSlotMainhand, equipmentSlotOffhand, equipmentSlotRanged, ItemClass;

        if (spell.equippedItemClass != ItemClass.weapon && spell.equippedItemClass != ItemClass.armor)
            return true;
        // (`SPELL_ATTR_EX3` 0x80000, which only Sword Specialization has: not the swinging hand's weapon, either
        // hand's. Its tooltip, "after dealing damage with your Sword", still asks for a sword.)
        enum uint eitherHand = 0x00080000;
        if ((spell.casting.attributesEx3 & eitherHand) && hit.hand != 2)
            return procWeaponInSlot(spell, equipmentSlotMainhand) || procWeaponInSlot(spell, equipmentSlotOffhand);
        const slot = spell.equippedItemClass == ItemClass.armor ? equipmentSlotOffhand
            : hit.hand == 1 ? equipmentSlotOffhand : hit.hand == 2 ? equipmentSlotRanged : equipmentSlotMainhand;
        return procWeaponInSlot(spell, slot);
    }

    /// The weapon subclass in the hand that struck (`ItemSubclassWeapon`), -1 if none.
    private int handWeapon(const ref ProcHit hit)
    {
        import dmangos.world.core.defines : equipmentSlotMainhand, equipmentSlotOffhand, equipmentSlotRanged, ItemClass;

        const slot = hit.hand == 1 ? equipmentSlotOffhand : hit.hand == 2 ? equipmentSlotRanged : equipmentSlotMainhand;
        const item = me.state.inventory.equipped(cast(ubyte) slot);
        return item is null || item.proto is null || item.proto.itemClass != ItemClass.weapon ? -1
            : cast(int) item.proto.subClass;
    }

    /// Whether the item in `slot` is of the kind `spell` needs (its `EquippedItemClass` and subclasses), unbroken.
    private bool procWeaponInSlot(const(SpellInfo)* spell, uint slot)
    {
        const item = me.state.inventory.equipped(cast(ubyte) slot);
        if (item is null || item.proto is null || (item.maxDurability && item.durability == 0))
            return false;
        return item.proto.itemClass == spell.equippedItemClass
            && (spell.equippedItemSubClassMask == 0 || (spell.equippedItemSubClassMask & (1 << item.proto.subClass)));
    }
}

///
unittest
{
    import dmangos.world.spells : SpellProcEvent;

    SpellInfo fireball;
    fireball.casting.school = 2;
    fireball.casting.spellFamilyName = 3;
    fireball.casting.spellFamilyFlags = 1;
    auto crit = ProcHit(&fireball, ProcEx.criticalHit, 100);
    auto hit = ProcHit(&fireball, ProcEx.normalHit, 100);
    // Ignite: a fire spell's crit.
    const ignite = SpellProcEvent(1 << 2, 0, [0, 0, 0], 0, ProcEx.criticalHit);
    assert(procEventMatches(ProcFlag.dealHarmfulSpell, &ignite, ProcFlag.dealHarmfulSpell, crit));
    assert(!procEventMatches(ProcFlag.dealHarmfulSpell, &ignite, ProcFlag.dealHarmfulSpell, hit), "a crit only");
    SpellInfo frostbolt = fireball;
    frostbolt.casting.school = 4;
    auto frostCrit = ProcHit(&frostbolt, ProcEx.criticalHit, 100);
    assert(!procEventMatches(ProcFlag.dealHarmfulSpell, &ignite, ProcFlag.dealHarmfulSpell, frostCrit), "fire only");
    // No row: a hit or a crit that dealt damage; the aura's affect mask picks the spells.
    SpellInfo talent;
    talent.itemType[0] = 2;
    assert(procEventMatches(ProcFlag.dealHarmfulSpell, null, ProcFlag.dealHarmfulSpell, hit));
    assert(!effectProcsOn(&talent, 0, null, hit), "not a spell it affects");
    fireball.casting.spellFamilyFlags = 2;
    assert(effectProcsOn(&talent, 0, null, hit));
    auto swing = ProcHit(null, ProcEx.dodge);
    assert(!procEventMatches(ProcFlag.takeMeleeSwing, null, ProcFlag.takeMeleeSwing, swing), "a dodge is no hit");
    assert(spellProcFlags(fireball, No.positive, No.victim) == ProcFlag.dealHarmfulSpell);
    assert(spellProcFlags(fireball, No.positive, Yes.victim) == ProcFlag.takeHarmfulSpell);
    assert(ppmChance(3000, 7) == 35, "Seal of Command on a 3.0 speed weapon");
}
