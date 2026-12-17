/**
 * 3.3.5a's talents whose procs the world database's rows do not give (docs/wotlk-survey/
 * class-spells-audit-2026-12-10.md, C8): what their tooltips say, beside Spell.dbc's flags and 100% chance.
 * $(UL
 * $(LI Killing Machine (51123 to 51130): "Your melee attacks have a chance to ... Effect occurs more often than Killing
 *   Machine (Rank n)": a rate a minute, its rank's (one to five; the rate from the class's official notes, the
 *   tooltip names none).)
 * $(LI Lock and Load (56342 to 56344): "a $s1% chance when you trap a target with Freezing Trap, Freezing Arrow or
 *   Frost Trap and a $s2% chance when you deal periodic damage with your Immolation Trap, Explosive Trap or Black
 *   Arrow ... This effect has a $56342s3 sec cooldown".)
 * $(LI Blade Barrier (49182, 49500, 49501, 55225, 55226): "Whenever your Blood Runes are on cooldown": both.)
 * $(LI Entrapment (19184, 19387, 19388): "When your Frost Trap or Snake Trap are triggered": not the others.))
 * Immolation Trap's effect has its family flag in the third word (0x20000), Explosive Trap's in the first (0x4).
 */
module dmangos.world.spells.wotlkprocs;

import std.algorithm.searching : canFind;

import dmangos.world.spells : SpellInfo, SpellProcEvent;
import dmangos.world.spells.procs : ProcEx, ProcHit, ProcRule;

/// Blessing of Sanctuary's outcomes (`wotlkProcRule`): a block, a parry, a dodge.
private immutable SpellProcEvent sanctuaryOutcomes = {procEx: ProcEx.block | ProcEx.parry | ProcEx.dodge};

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
        ];
}();

/// Whether `spell` is a chill effect (Fingers of Frost's): a frost spell that slows.
private bool chills(const(SpellInfo)* spell) pure nothrow @nogc @safe
{
    import dmangos.world.spells.auras : AuraType;

    enum uint frost = 4;
    return spell.casting.school == frost && spell.casting.applyAuraName[].canFind(AuraType.modDecreaseSpeed);
}

/// Earthliving Weapon's passives, rank by rank: "Each heal has a 20% chance" (the tooltips; each enchantment's
/// amount 20, the aura's proc chance 100 in the data), raised by Blessing of the Eternals (`eternalsChance`).
immutable uint[] earthlivingPassives = [51_940, 51_989, 52_004, 52_005, 52_007, 52_008];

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

/**
 * Narrows `rule` of the aura of `spell` for `flags` and `hit`; false: it does not proc on this.
 * `bloodRunesCooling`: both of the player's blood runes refreshing.
 */
bool wotlkProcRule(const(SpellInfo)* spell, uint flags, const ref ProcHit hit, ref ProcRule rule,
    bool bloodRunesCooling) pure nothrow @nogc @safe
{
    import dmangos.clientversion : isWotlk;
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.spells.classspells : ofFamily, SpellFamily;
    import dmangos.world.spells.physicalclasses : procOnTrapActivation;
    import dmangos.world.spells.wotlkclassprocs : silencesOrInterrupts;

    if (!isWotlk)
        return true;
    foreach (ref on; familyProcs)
        foreach (id; on.auras)
            if (id == spell.id)
                rule.event = &on.event;
    switch (spell.id)
    {
    case 51_123: rule.ppm = 1; break;
    case 51_127: rule.ppm = 2; break;
    case 51_128: rule.ppm = 3; break;
    case 51_129: rule.ppm = 4; break;
    case 51_130: rule.ppm = 5; break;
    case 29_601: // the Pendant of the Violet Eye: "abilities with no mana cost" do not count
        return hit.spell !is null && (hit.spell.casting.manaCost || hit.spell.casting.manaCostPercentage);
    case 56_342, 56_343, 56_344:
        enum ulong freezing = 0x8 | 0x10; // Freezing Trap's and Freezing Arrow's effects, Frost Trap's aura
        enum ulong burning = 0x4 | 0x0800_0000_0000_0000; // Explosive Trap's effect, Black Arrow
        enum uint burning3 = 0x2_0000; // Immolation Trap's effect
        if (hit.spell is null)
            return false;
        if (flags & procOnTrapActivation)
        {
            if (!ofFamily(hit.spell, SpellFamily.hunter, freezing))
                return false;
            rule.chance = spell.simpleValue(0);
        }
        else if (ofFamily(hit.spell, SpellFamily.hunter, burning)
                || (ofFamily(hit.spell, SpellFamily.hunter) && (hit.spell.casting.spellFamilyFlags3 & burning3)))
            rule.chance = spell.simpleValue(1);
        else
            return false;
        enum uint cooldownMs = 22_000; // "$56342s3 sec": rank 1's third value (Spell.dbc; the other ranks have none)
        rule.cooldown = cooldownMs;
        break;
    case 47_201, 47_202, 47_203, 47_204, 47_205: // Everlasting Affliction: "your Drain Life, Drain Soul, Shadow Bolt,
    {                                            // and Haunt spells" (its tooltip; its proc's mask none)
        enum ulong shadowBolt = 0x1, drainLife = 0x8, drainSoul = 0x4000, haunt = 0x4_0000_0000_0000;
        return hit.spell !is null && ofFamily(hit.spell, SpellFamily.warlock, shadowBolt | drainLife | drainSoul | haunt);
    }
    case 51_940, 51_989, 52_004, 52_005, 52_007, 52_008: // (`earthlivingPassives`)
        rule.chance = 20;
        break;
    case 44_543, 44_545: // Fingers of Frost: "Gives your Chill effects a $s1% chance" (its proc chance 100 in the data)
        rule.chance = spell.simpleValue(0);
        return hit.spell !is null && chills(hit.spell);
    case 20_911, 25_899: // Blessing of Sanctuary: "when the target blocks, parries, or dodges a melee attack" (the world
        rule.event = &sanctuaryOutcomes; // database's row: 2.4.3's block only)
        break;
    case 31_801, 53_736: // Seals of Vengeance and Corruption: "causing attacks to apply" (each; the world database's
        rule.ppm = 0;    // 20 a minute is 2.4.3's estimate)
        break;
    case 61_257: // "Whenever you are struck by a movement-impairing effect" (its tooltip)
        return hit.spell !is null && (hit.spell.casting.applyAuraName[].canFind(AuraType.modRoot)
            || hit.spell.casting.applyAuraName[].canFind(AuraType.modDecreaseSpeed));
    case 54_747, 54_749: // Burning Determination: "When Interrupted or Silenced"
        return hit.spell !is null && silencesOrInterrupts(hit.spell);
    case 49_182, 49_500, 49_501, 55_225, 55_226:
        return bloodRunesCooling;
    case 19_184, 19_387, 19_388:
        enum ulong frostTrap = 0x10, snakeTrap = 0x2000_0000_0000; // "When your Frost Trap or Snake Trap are triggered"
        return hit.spell !is null && ofFamily(hit.spell, SpellFamily.hunter, frostTrap | snakeTrap);
    default:
        break;
    }
    return true;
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
