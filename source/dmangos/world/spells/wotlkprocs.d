/**
 * 3.3.5a's talents whose procs the world database's rows do not give (docs/wotlk-survey/
 * class-spells-audit-2026-12-10.md, C8): what their tooltips say, beside Spell.dbc's flags and 100% chance.
 * $(UL
 * $(LI Earthliving Weapon: "Each heal has a 20% chance".)
 * $(LI Blessing of Sanctuary: "when the target blocks, parries, or dodges".))
 * Those whose proc asks for more than its spell's family are content scripts' (classprocs_wrath.d).
 */
module dmangos.world.spells.wotlkprocs;

import std.algorithm.searching : canFind;

import dmangos.world.spells : SpellInfo, SpellProcEvent;
import dmangos.world.spells.aurahandlers : ProcFlag;
import dmangos.world.spells.physicalclasses : procOnTrapActivation;
import dmangos.world.spells.procs : damageTakenProcFlags, ProcEx, ProcRule;

/// Auras that proc on spells of their family alone, by its three words (`familyProcs`).
private struct FamilyProc
{
    uint[] auras; /// its ranks
    SpellProcEvent event;
}

/**
 * The auras that proc on the spells their tooltips name, where the client's data has no mask for them and the world
 * database's has two words of the family's three (or none): the bits are those spells' (Spell.dbc's
 * `SpellClassMask`).
 */
private immutable FamilyProc[] familyProcs = () {
    import dmangos.world.spells.classspells : SpellFamily;

    static FamilyProc on(SpellFamily family, ulong mask, uint mask3, uint procEx, uint[] auras...)
    {
        SpellProcEvent event;
        event.family = family;
        event.familyMask = [mask, mask, mask];
        event.familyMask3 = mask3;
        event.procEx = procEx;
        return FamilyProc(auras.dup, event);
    }

    static FamilyProc onAllSchools(uint procEx, uint[] auras...)
    {
        return FamilyProc(auras.dup, SpellProcEvent(schoolMask: 0x7F, procEx: procEx));
    }

    enum uint crit = ProcEx.criticalHit;
    enum ulong word2 = 1UL << 32;
    with (SpellFamily)
        return [
            // Piercing Shots: "Your critical Aimed, Steady and Chimera Shots"
            on(hunter, 0x2_0000 | 0x1 * word2, 0x1, crit, 53_234, 53_237, 53_238),
            on(hunter, 0x1000, 0x1, 0, 35_100, 35_102), // Concussive Barrage: "Chimera Shot and Multi-Shot attacks"
            on(hunter, 0x6_0800 | 0x80_0001 * word2, 0x201, crit, 34_497, 34_498, 34_499), // Thrill of the Hunt: "any shot"
            on(hunter, 0, 0x1_0000, 0, 63_086), // Glyph of Raptor Strike
            on(shaman, 0x100, 0x10, 0, 51_562, 51_563, 51_564, 51_565, 51_566), // Tidal Waves: "Chain Heal or Riptide"
            on(shaman, 0x1C0, 0x10, crit, 16_176, 16_235, 16_240), // Ancestral Healing: "one of your healing spells"
            on(shaman, 0x981001c3 | 0x1400 * word2, 0x10, 0, 16_246), // Clearcasting: "your next 2 damage or healing spells"
            on(shaman, 0, 0x4, 0, 67_392), // Lava Lash's relic
            on(shaman, 0, 0x10, 0, 70_807, 71_217), // Riptide's set bonus and relic
            // Holy Concentration: "Flash Heal, Greater Heal, Binding Heal or Empowered Renew"
            on(priest, 0x1800 | 0x4 * word2, 0x1000, crit, 34_753, 34_859, 34_860),
            // Misery: "Your Shadow Word: Pain, Mind Flay and Vampiric Touch"
            on(priest, 0x8000 | 0x400 * word2, 0x40, 0, 33_191, 33_192, 33_193),
            on(priest, 0, 0x40, 0, 47_580, 47_581, 47_582), // Pain and Suffering: "Your Mind Flay"
            // Blood Frenzy: "critical strikes from Cat Form abilities that add combo points"
            on(druid, 0x3_9000 | 0x400 * word2, 0x4_0000, crit, 16_952, 16_954),
            on(druid, 0x1000 | 0x100 * word2, 0x20_0000, 0, 64_752), // "your Rake, Rip, and Lacerate"
            on(paladin, 0, 0x1, 0, 70_761), // Divine Plea's set bonus
            // Everlasting Affliction: Drain Life, Drain Soul, Shadow Bolt and Haunt.
            on(warlock, 0x4009 | 0x4_0000_0000_0000, 0, 0, 47_201, 47_202, 47_203, 47_204, 47_205),
            // Entrapment: Frost Trap and Snake Trap (the world database also lists Explosive Trap).
            on(hunter, 0x2000_0000_0010, 0, 0, 19_184, 19_387, 19_388),
            // Burning Determination's own masks describe mage spells. Interrupts can land without damage in any school.
            onAllSchools(ProcEx.triggerOnNoDamage, 54_747, 54_749),
            // Blessing of Sanctuary: "when the target blocks, parries, or dodges a melee attack" (2.4.3's: a block)
            on(generic, 0, 0, ProcEx.block | ProcEx.parry | ProcEx.dodge, 20_911, 25_899),
        ];
}();

/// Whether `spell` is one of Earthliving Weapon's passives (its family's flag): "Each heal has a 20% chance" (the
/// tooltips; each enchantment's amount 20, the aura's proc chance 100 in the data), raised by `eternalsChance`.
bool isEarthliving(const(SpellInfo)* spell) pure nothrow @nogc @safe
{
    import dmangos.world.spells.classspells : ofFamily, SpellFamily;

    enum ulong earthliving = 0x10_0000_0000_0000;
    return ofFamily(spell, SpellFamily.shaman, earthliving);
}

/**
 * Blessing of the Eternals: "increases the chance to apply the Earthliving heal over time effect on the target by
 * $s2% when they are at or under 35% total health" (its tooltip): what a shaman of `auras` adds for a target with
 * `health` of `maxHealth`.
 */
float eternalsChance(A)(const A[] auras, uint health, uint maxHealth)
{
    static immutable uint[] ranks = [51_554, 51_555];
    if (!maxHealth || health * 100UL > maxHealth * 35UL)
        return 0;
    foreach (aura; auras)
        if (ranks.canFind(aura.spell.id))
            return aura.amount[1];
    return 0;
}

/**
 * Decimation: "When you Shadowbolt, Incinerate or Soul Fire a target that is at or below $s2% health" (its tooltip):
 * whether an aura of `spell` may proc at a target with `health` of `maxHealth` (true: not Decimation).
 */
bool targetHealthAllows(const(SpellInfo)* spell, uint health, uint maxHealth) pure nothrow @nogc @safe
{
    if (spell.id != 63_156 && spell.id != 63_158)
        return true;
    return maxHealth && health * 100UL <= cast(ulong) maxHealth * spell.simpleValue(1);
}

/**
 * Fiery Payback: "melee and ranged attacks made against you when below 35% health have a chance to disarm the enemy's
 * main hand and ranged weapons" (its tooltip): whether an aura of `spell` may proc with its holder at `health` of
 * `maxHealth` (true: not Fiery Payback's disarm, 64349 or 64350).
 */
bool ownHealthAllows(const(SpellInfo)* spell, uint health, uint maxHealth) pure nothrow @nogc @safe
{
    enum belowPercent = 35;
    if (spell.id != 64_349 && spell.id != 64_350)
        return true;
    return health * 100UL < cast(ulong) maxHealth * belowPercent;
}

/// Numbers from the tooltips and patch notes where the imported proc rows use a different estimate.
private struct ProcTuning
{
    uint spell;
    int ppm = -1;             /// Keep the database's rate when absent; zero explicitly uses the chance.
    int chanceEffect = -1;    /// An aura effect supplies the chance, as a percent.
    int trapEffect = -1;      /// Use this effect instead when a trap went off.
    uint cooldown;
    uint flags;               /// An explicit set of incoming events where the database row differs.
}

private immutable ProcTuning[] procTuning = [
    // Killing Machine's ranks grant one to five procs per minute (the 3.0.8 class notes).
    ProcTuning(51_123, 1), ProcTuning(51_127, 2), ProcTuning(51_128, 3), ProcTuning(51_129, 4), ProcTuning(51_130, 5),
    // Vengeance and Corruption apply at each attack. Vengeance's 20 per minute row is from 2.4.3.
    ProcTuning(31_801, 0), ProcTuning(53_736, 0),
    // Fingers of Frost: "Gives your Chill effects a $s1% chance".
    ProcTuning(44_543, -1, 0), ProcTuning(44_545, -1, 0),
    // Lock and Load: the two chances use different effects, and rank 1's third effect gives all ranks 22 seconds.
    ProcTuning(56_342, -1, 1, 0, 22_000), ProcTuning(56_343, -1, 1, 0, 22_000), ProcTuning(56_344, -1, 1, 0, 22_000),
    // Sacred Shield listens for any damage. Its script rejects incoming events that did no damage.
    ProcTuning(53_601, flags: damageTakenProcFlags),
];

/// The aura's 3.3.5a proc rule, where the database row differs from the client data or tooltip.
void wotlkProcRule(const(SpellInfo)* spell, uint flags, ref ProcRule rule) pure nothrow @nogc @safe
{
    foreach (ref on; familyProcs)
        if (on.auras.canFind(spell.id))
        {
            rule.event = &on.event;
            break;
        }
    if (isEarthliving(spell))
        rule.chance = 20;
    foreach (ref row; procTuning)
        if (row.spell == spell.id)
        {
            if (row.ppm >= 0)
                rule.ppm = row.ppm;
            const trapping = (flags & procOnTrapActivation) != 0;
            const effect = row.trapEffect >= 0 && trapping ? row.trapEffect : row.chanceEffect;
            if (row.trapEffect >= 0 && !trapping && (flags & ProcFlag.dealHarmfulPeriodic)
                    && (rule.flags & ProcFlag.dealHarmfulPeriodic))
                rule.flags = ProcFlag.dealHarmfulPeriodic;
            if (effect >= 0)
                rule.chance = spell.simpleValue(effect);
            if (row.cooldown)
                rule.cooldown = row.cooldown;
            if (row.flags)
                rule.flags = row.flags;
            break;
        }
}

/// Decimation at or below its $s2% only; Blessing of the Eternals' $s2% at or below 35%.
unittest
{
    SpellInfo decimation;
    decimation.id = 63_156;
    decimation.basePoints[1] = 35 - 1;
    decimation.baseDice[1] = 1;
    assert(targetHealthAllows(&decimation, 35, 100) && !targetHealthAllows(&decimation, 36, 100));
    SpellInfo other;
    other.id = 1;
    assert(targetHealthAllows(&other, 100, 100));
    SpellInfo payback;
    payback.id = 64_349;
    assert(ownHealthAllows(&payback, 34, 100) && !ownHealthAllows(&payback, 35, 100) && ownHealthAllows(&other, 100, 100));

    static struct Spell { uint id; }
    static struct Aura { const(Spell)* spell; int[3] amount; }
    const auras = [Aura(new Spell(51_555), [4, 80, 0])];
    assert(eternalsChance(auras, 35, 100) == 80 && eternalsChance(auras, 36, 100) == 0);
}

/// Proc rates and effect-based chances stay distinct when a world row supplies different values.
unittest
{
    SpellInfo aura;
    aura.id = 51_130;
    ProcRule rule;
    rule.ppm = 1;
    wotlkProcRule(&aura, ProcFlag.dealMeleeSwing, rule);
    assert(rule.ppm == 5);

    aura.id = 56_344;
    aura.basePoints = [99, 5, 0];
    aura.baseDice = [1, 1, 0];
    rule = ProcRule.init;
    rule.flags = procOnTrapActivation | ProcFlag.dealHarmfulPeriodic;
    wotlkProcRule(&aura, procOnTrapActivation, rule);
    assert(rule.chance == 100 && rule.cooldown == 22_000);
    wotlkProcRule(&aura, ProcFlag.dealHarmfulPeriodic, rule);
    assert(rule.chance == 6 && rule.flags == ProcFlag.dealHarmfulPeriodic);
}
