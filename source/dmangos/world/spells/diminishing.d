/**
 * Diminishing returns on crowd control in PvP, as Blizzard's 1.x patch notes give them (docs/FORMULAS.md,
 * "Diminishing returns"). Patch 1.4.0: "When a spell with diminishing returns is used against a target in PvP, the
 * first effect has full duration. On the second use of the same category of spell (e.g. slowing), that spell's
 * duration is reduced by 50%. On the third use, the duration is reduced by 75%. On the fourth attempt, the target
 * becomes immune to the spell. Spells must be used on the same target within 15 seconds of the *end* of the
 * duration in order to be diminished."
 *
 * The categories are the notes': slowing (Frost Shock) and immobilizing (Entangling Roots, Frost Nova) from 1.4.0;
 * fear (and Seduction, "considered a Fear effect", 1.4.0; Death Coil's horror "not diminished", 1.8.0); charm
 * (Gnomish Mind Control Cap "in the Charm category", 1.8.0); controlled stuns (Cheap Shot, Hammer of Justice,
 * Charge; grenades, 1.11.0), which the stuns of talents and seals that procs cast "no longer diminish or [are]
 * diminished by" (1.9.0); Freezing Trap (1.10.0). Blizzard’s Classic Era clarifications also group Scatter Shot and Wyvern Sting with Freezing Trap.
 */
module dmangos.world.spells.diminishing;

import core.time : MonoTime, msecs, seconds;

import dmangos.world.spells : SpellInfo;
import dmangos.clientversion : isTbc, isWotlk;

/// Wrath's NPC taunts share five applications, then recover 15 seconds after the last taunt aura ends.
struct NpcTauntReturns
{
    enum ubyte immuneStep = 5;
    private enum uint resetMs = 15_000;
    private enum int[immuneStep] fractions = [100_000_000, 65_000_000, 42_250_000, 27_462_500, 17_850_625];

    ubyte hits;
    uint resetAt;

    ubyte step(uint now, bool activeAura) const
    {
        return activeAura || cast(int)(resetAt - now) > 0 ? hits : 0;
    }

    static int duration(ubyte step, int ms)
    {
        if (step >= immuneStep)
            return 0;
        const scaled = cast(int)(cast(long) ms * fractions[step] / 100_000_000);
        return scaled > 0 ? scaled : 1;
    }

    void landed(ubyte step, uint now, int duration)
    {
        hits = cast(ubyte)(step + 1);
        resetAt = now + duration + resetMs;
    }

    void ended(uint now) { resetAt = now + resetMs; }
}

/// A diminishing returns category: auras of one diminish each other.
enum DrCategory : ubyte
{
    none,
    controlledStun, /// a stun cast on purpose (Cheap Shot, Hammer of Justice, Charge's, Kidney Shot, a grenade)
    fear,           /// Fear, Howl of Terror, Psychic Scream, Intimidating Shout; Seduction
    charm,          /// Mind Control, the Gnomish Mind Control Cap
    immobilize,     /// Entangling Roots, Frost Nova
    slow,           /// Frost Shock
    freezingTrap,   /// Freezing Trap's effect
    // 2.4.3's groups beside (CMaNGOS-tbc `DiminishingGroup`)
    triggerStun,    /// a stun a proc casts
    sleep,
    triggerRoot,
    knockoutPolymorphSapped,
    disarm,
    banish,
    deathCoil,      /// the horror
    dragonsBreath,
    kidneyShot,
    blindCyclone,
    limitOnly,      /// no levels, only the PvP cap (Hamstring)
    unstableAffliction, /// Unstable Affliction's silence (patch 2.3.0: "now subject to diminishing returns")
    // 3.3.5a's groups beside (patch 3.1.0's)
    openingStun,    /// Cheap Shot, Pounce
    charge,         /// Charge's stun, its own
    cyclone,
    silence,
    scatterShot,
    entrapment,
}

/// Spell mechanics (`Mechanics`) the categories go by.
private enum : uint
{
    mechanicCharm = 1,
    mechanicFear = 5,
    mechanicStun = 12,
    mechanicFreeze = 13,
}

/// Spell families and flags of the slowing and immobilizing spells the 1.4.0 notes name (every rank has them).
private enum : uint
{
    familyMage = 3,
    familyDruid = 7,
    familyShaman = 11,
}
private enum ulong flagFrostNova = 0x40, flagEntanglingRoots = 0x200, flagFrostShock = 0x80000000;

/// Seduction: a charm by its mechanic, a fear by the 1.4.0 notes.
private enum uint seduction = 6358;

/**
 * The stuns of talents and seals that procs cast, which 1.9.0 took out of the controlled stuns: Mace
 * Specialization's (5530), Improved Starfire's (16922), Impact (12355), Seal of Justice's (20170), Blackout (15269),
 * Pyroclasm (18093), Improved Revenge's (12798), Improved Concussive Shot (19410).
 */
private static immutable uint[] procStuns = [5530, 16922, 12355, 20170, 15269, 18093, 12798, 19410,
    // 2.4.3's roots of procs (a triggered root, not Frost Nova's group): Frostbite, Improved Hamstring, Improved Wing
    // Clip, Entrapment (each mechanic 7, generic, in Spell.dbc)
    12494, 23694, 19229, 19185];

/// The category of a hostile aura of `spell` (its mechanic, as the spell data has it, or its family flags).
DrCategory drCategory(const ref SpellInfo spell) pure nothrow @nogc @safe
{
    import std.algorithm.searching : canFind;

    static if (isWotlk)
        return wotlkDrCategory(spell);
    else static if (isTbc)
        return tbcDrCategory(spell);
    else
    {

    if (spell.id == seduction)
        return DrCategory.fear;
    const family = spell.casting.spellFamilyName, flags = spell.casting.spellFamilyFlags;
    if ((family == familyMage && (flags & flagFrostNova)) || (family == familyDruid && (flags & flagEntanglingRoots)))
        return DrCategory.immobilize;
    if (family == familyShaman && (flags & flagFrostShock))
        return DrCategory.slow;
    bool has(uint mechanic)
    {
        return spell.casting.mechanic == mechanic || spell.casting.effectMechanic[0] == mechanic
            || spell.casting.effectMechanic[1] == mechanic || spell.casting.effectMechanic[2] == mechanic;
    }
    // Scatter Shot and the sleep ranks of Wyvern Sting share Freezing Trap's PvP timer.
    static immutable uint[] hunterDisorients = [19503, 19386, 24132, 24133];
    if (has(mechanicFreeze) || hunterDisorients.canFind(spell.id))
        return DrCategory.freezingTrap;
    if (has(mechanicStun))
        return procStuns.canFind(spell.id) ? DrCategory.none : DrCategory.controlledStun;
    if (has(mechanicFear))
        return DrCategory.fear;
    if (has(mechanicCharm))
        return DrCategory.charm;
    return DrCategory.none;
    }
}

/**
 * 2.4.3's category of `spell`, by CMaNGOS-tbc's `GetDiminishingReturnsGroupForSpell`: a few by family (Dragon's
 * Breath, Kidney Shot, Blind and Cyclone, Freezing Trap, Seduction as a fear, Hamstring capped only), the rest by
 * mechanic. A stun or root of a proc (`procStuns`) is a triggered one.
 */
DrCategory tbcDrCategory(const ref SpellInfo spell) pure nothrow @nogc @safe
{
    import std.algorithm.searching : canFind;

    enum uint familyGeneric = 0, familyWarrior = 4, familyWarlock = 5, familyRogue = 8, familyHunter = 9,
        familyPaladin = 10;
    enum uint mechanicDisarm = 3, mechanicRoot = 7, mechanicSleep = 10, mechanicKnockout = 14,
        mechanicPolymorph = 17, mechanicBanish = 18, mechanicTurn = 23, mechanicHorror = 24, mechanicSapped = 30;
    enum uint petIntimidation = 24394, lesserInvisibility = 7870, unstableAfflictionSilence = 31117,
        feralChargeRoot = 45334; // 45334: "Feral Charge Effect"
    const family = spell.casting.spellFamilyName, flags = spell.casting.spellFamilyFlags;
    switch (family)
    {
    case familyGeneric:
        if (spell.casting.mechanic == mechanicTurn)
            return DrCategory.none;
        if (spell.id == petIntimidation) // the hunter pet's
            return DrCategory.controlledStun;
        break;
    case familyMage:
        if (flags & 0x800000)
            return DrCategory.dragonsBreath;
        break;
    case familyRogue:
        if (flags & 0x200000)
            return DrCategory.kidneyShot;
        if (flags & 0x1000000)
            return DrCategory.blindCyclone;
        break;
    case familyHunter:
        if (flags & 0x8)
            return DrCategory.freezingTrap;
        break;
    case familyWarlock:
        if ((flags & 0x40000000) && spell.id != lesserInvisibility) // Seduction
            return DrCategory.fear;
        if (spell.id == unstableAfflictionSilence)
            return DrCategory.unstableAffliction;
        break;
    case familyPaladin:
        // Turn Evil (and Turn Undead): patch 2.4.0, "subject to diminishing returns, and lasts 10 seconds in PvP",
        // with the fears
        if (spell.casting.mechanic == mechanicTurn)
            return DrCategory.fear;
        break;
    case familyDruid:
        if (flags & 0x2000000000)
            return DrCategory.blindCyclone;
        if (spell.id == feralChargeRoot)
            return DrCategory.none;
        break;
    case familyWarrior:
        if (flags & 0x2)
            return DrCategory.limitOnly;
        break;
    default:
        break;
    }
    bool has(uint mechanic)
    {
        return spell.casting.mechanic == mechanic || spell.casting.effectMechanic[0] == mechanic
            || spell.casting.effectMechanic[1] == mechanic || spell.casting.effectMechanic[2] == mechanic;
    }
    const triggered = procStuns.canFind(spell.id);
    if (has(mechanicStun))
        return triggered ? DrCategory.triggerStun : DrCategory.controlledStun;
    if (has(mechanicSleep))
        return DrCategory.sleep;
    if (has(mechanicKnockout) || has(mechanicSapped) || has(mechanicPolymorph))
        return DrCategory.knockoutPolymorphSapped;
    if (has(mechanicRoot))
        return triggered ? DrCategory.triggerRoot : DrCategory.immobilize;
    if (has(mechanicFear))
        return DrCategory.fear;
    if (has(mechanicCharm))
        return DrCategory.charm;
    if (has(mechanicDisarm))
        return DrCategory.disarm;
    if (has(mechanicFreeze))
        return DrCategory.freezingTrap;
    if (has(mechanicBanish))
        return DrCategory.banish;
    if (has(mechanicHorror))
        return DrCategory.deathCoil;
    return DrCategory.none;
}

/**
 * 3.3.5a's category of `spell`, by patch 3.1.0's groups as TrinityCore 3.3.5 gives them
 * (`SpellInfo::_LoadSpellDiminishInfo`: the cores' estimate): a few by family (Frostbite, Deep Freeze, Frost Nova,
 * Dragon's Breath; Charge; Seduction, the curses; Pounce, Cyclone, Entangling Roots; Gouge, Blind as a fear, Cheap
 * Shot; Scatter Shot, Entrapment, Wyvern Sting and Freezing Arrow; Turn Evil; Hungering Cold), the rest by mechanic.
 */
DrCategory wotlkDrCategory(const ref SpellInfo spell) pure nothrow @nogc @safe
{
    import std.algorithm.searching : canFind;

    enum uint gnaw = 47481; // the ghoul's stun

    enum uint familyGeneric = 0, familyWarrior = 4, familyWarlock = 5, familyPriest = 6, familyRogue = 8,
        familyHunter = 9, familyPaladin = 10, familyDeathKnight = 15;
    enum uint mechanicDisarm = 3, mechanicRoot = 7, mechanicSilence = 9, mechanicSleep = 10, mechanicKnockout = 14,
        mechanicPolymorph = 17, mechanicBanish = 18, mechanicShackle = 20, mechanicHorror = 24, mechanicSapped = 30;
    const family = spell.casting.spellFamilyName, flags = spell.casting.spellFamilyFlags;
    const uint word0 = cast(uint) flags, word1 = cast(uint)(flags >> 32), word2 = cast(uint) spell.casting.spellFamilyFlags3;
    const icon = spell.casting.spellIconId, visual = spell.casting.spellVisual;
    switch (family)
    {
    case familyGeneric:
        if (visual == 2816 && icon == 15) // the demons' charges (Infernal Awakening)
            return DrCategory.controlledStun;
        if (spell.id == gnaw)
            return DrCategory.controlledStun;
        break;
    case familyMage:
        if (word1 & 0x8000_0000) // Frostbite
            return DrCategory.triggerRoot;
        if (visual == 12297) // Shattered Barrier
            return DrCategory.triggerRoot;
        if (icon == 2939 && visual == 9963) // Deep Freeze
            return DrCategory.controlledStun;
        if (icon == 193) // Frost Nova, the Water Elemental's Freeze
            return DrCategory.immobilize;
        if (word0 & 0x80_0000)
            return DrCategory.dragonsBreath;
        break;
    case familyWarrior:
        if (word0 & 0x2) // Hamstring
            return DrCategory.limitOnly;
        if (word0 & 0x100_0000)
            return DrCategory.charge;
        break;
    case familyWarlock:
        if ((word0 & 0x8000_0000) || (word1 & 0x200)) // the curses
            return DrCategory.limitOnly;
        if (word1 & 0x1000_0000) // Seduction
            return DrCategory.fear;
        break;
    case familyDruid:
        if (word0 & 0x2_0000) // Pounce
            return DrCategory.openingStun;
        if (word1 & 0x20)
            return DrCategory.cyclone;
        if (word0 & 0x200) // Entangling Roots, Nature's Grasp
            return DrCategory.immobilize;
        if (word0 & 0x400) // Faerie Fire
            return DrCategory.limitOnly;
        break;
    case familyRogue:
        if (word0 & 0x8) // Gouge
            return DrCategory.knockoutPolymorphSapped;
        if (word0 & 0x100_0000) // Blind
            return DrCategory.fear;
        if (word0 & 0x400) // Cheap Shot
            return DrCategory.openingStun;
        if (icon == 163) // Crippling Poison
            return DrCategory.limitOnly;
        break;
    case familyHunter:
        if ((word0 & 0x400) && icon == 538) // Hunter's Mark
            return DrCategory.limitOnly;
        if ((word0 & 0x4_0000) && icon == 132)
            return DrCategory.scatterShot;
        if (visual == 7484 && icon == 20)
            return DrCategory.entrapment;
        if (((word1 & 0x1000) && icon == 1721) || (word0 & 0x8)) // Wyvern Sting, Freezing Arrow
            return DrCategory.knockoutPolymorphSapped;
        break;
    case familyPaladin:
        if (word0 & 0x10_0000) // Judgement of Justice
            return DrCategory.limitOnly;
        if ((word1 & 0x80_4000) && icon == 309) // Turn Evil
            return DrCategory.fear;
        break;
    case familyShaman:
        if (word2 & 0x4000) // Storm, Earth and Fire's Earthgrab
            return DrCategory.none;
        break;
    case familyDeathKnight:
        if (icon == 2797) // Hungering Cold
            return DrCategory.knockoutPolymorphSapped;
        if ((word0 & 0x1000_0000) && icon == 2285) // Mark of Blood
            return DrCategory.limitOnly;
        break;
    default:
        break;
    }
    bool has(uint mechanic)
    {
        return spell.casting.mechanic == mechanic || spell.casting.effectMechanic[0] == mechanic
            || spell.casting.effectMechanic[1] == mechanic || spell.casting.effectMechanic[2] == mechanic;
    }
    const triggered = procStuns.canFind(spell.id);
    if (has(mechanicCharm))
        return DrCategory.charm;
    if (has(mechanicSilence))
        return DrCategory.silence;
    if (has(mechanicSleep))
        return DrCategory.sleep;
    if (has(mechanicSapped) || has(mechanicPolymorph) || has(mechanicShackle) || (has(mechanicKnockout) && icon != 292))
        return DrCategory.knockoutPolymorphSapped; // (3.1.0's "disorient"; not Blast Wave)
    if (has(mechanicDisarm))
        return DrCategory.disarm;
    if (has(mechanicFear))
        return DrCategory.fear;
    if (has(mechanicStun))
        return triggered ? DrCategory.triggerStun : DrCategory.controlledStun;
    if (has(mechanicBanish))
        return DrCategory.banish;
    if (has(mechanicRoot))
        return triggered ? DrCategory.triggerRoot : DrCategory.immobilize;
    if (has(mechanicHorror))
        return DrCategory.deathCoil;
    return DrCategory.none;
}

/**
 * 3.3.5a: the longest an aura of `spell` lasts on a player in PvP, by its category (`cappedInPvp`): 10 seconds, but
 * Wyvern Sting's, Repentance's and Banish's 6, Curse of Tongues' 12, Faerie Fire's 40 (patch 3.1), Hunter's Mark's
 * and Curse of the Elements' 120 (TrinityCore 3.3.5: the cores' estimate). Earlier versions: `pvpCapMs`.
 */
int pvpCapOf(const ref SpellInfo spell) pure nothrow @nogc @safe
{
    static if (isWotlk)
    {
        enum uint familyWarlock = 5, familyHunter = 9, familyPaladin = 10;
        const flags = spell.casting.spellFamilyFlags;
        const uint word0 = cast(uint) flags, word1 = cast(uint)(flags >> 32), word2 = cast(uint) spell.casting.spellFamilyFlags3;
        switch (spell.casting.spellFamilyName)
        {
        case familyDruid:
            if (word0 & 0x400)
                return 40_000;
            break;
        case familyHunter:
            if (word1 & 0x1000)
                return 6_000;
            if (word0 & 0x400)
                return 120_000;
            break;
        case familyPaladin:
            if (word0 & 0x4)
                return 6_000;
            break;
        case familyWarlock:
            if (word1 & 0x800_0000)
                return 6_000;
            if (word2 & 0x800)
                return 12_000;
            if (word1 & 0x200)
                return 120_000;
            break;
        default:
            break;
        }
    }
    return pvpCapMs;
}

/**
 * 2.4.3: whether a category's auras last at most `pvpCap` on a player (patch 2.0.1's ten seconds; CMaNGOS-tbc
 * `IsDiminishingReturnsGroupDurationLimited`; docs/VERSIONS.md says 12 s, which wants a primary source).
 */
bool cappedInPvp(DrCategory category) pure nothrow @nogc @safe
{
    import std.algorithm.comparison : among;

    // (3.3.5a: not Dragon's Breath, Charge, Scatter Shot, the silences or the disarms; Cyclone, the opening stuns,
    // Entrapment and the horrors: TrinityCore 3.3.5's limited groups)
    with (DrCategory)
        static if (isWotlk)
            return category.among(controlledStun, triggerStun, openingStun, cyclone, sleep, immobilize, triggerRoot,
                fear, charm, knockoutPolymorphSapped, banish, entrapment, deathCoil, limitOnly) != 0;
        else
            return isTbc && category.among(controlledStun, triggerStun, kidneyShot,
                sleep, immobilize, triggerRoot, fear, charm, knockoutPolymorphSapped, freezingTrap, blindCyclone,
                banish, limitOnly, dragonsBreath) != 0;
}

/// ditto
enum int pvpCapMs = 10_000;

/// How long after the end of the last diminished aura of a category its returns start whole again.
enum resetAfter = 15.seconds;

/// One unit's diminishing returns, by category.
struct DiminishingReturns
{
    private static struct Entry
    {
        ubyte level;      /// auras of the category already landed: 0 full, 1 half, 2 a quarter, 3 immune
        MonoTime resetAt; /// when the level goes back to 0: 15 seconds after the last one's end
    }

    private Entry[DrCategory.max + 1] entries;

    /**
     * An aura of `category` lasting `durationMs` lands `now`: how long it lasts (full, half, a quarter), 0 if the
     * unit is immune to it; `level` says which (0 to 3). Nothing changes for an aura of no category or of no
     * duration.
     */
    int apply(DrCategory category, int durationMs, MonoTime now, out uint level, int capMs = pvpCapMs) pure nothrow
        @nogc @safe
    {
        if (category == DrCategory.none || durationMs <= 0)
            return durationMs;
        if (cappedInPvp(category) && durationMs > capMs)
            durationMs = capMs;
        if (category == DrCategory.limitOnly)
            return durationMs;
        auto entry = &entries[category];
        if (now >= entry.resetAt)
            entry.level = 0;
        level = entry.level;
        if (entry.level >= 3)
            return 0; // immune; it does not lengthen the wait
        const lasts = durationMs >> entry.level; // 100%, 50%, 25%
        ++entry.level;
        entry.resetAt = now + lasts.msecs + resetAfter;
        return lasts;
    }

    /// An aura of `category` ended `now`, maybe before its time (broken by damage, dispelled): the 15 seconds count
    /// from now.
    void ended(DrCategory category, MonoTime now) pure nothrow @nogc @safe
    {
        if (category == DrCategory.none)
            return;
        auto entry = &entries[category];
        if (entry.level && entry.resetAt > now + resetAfter)
            entry.resetAt = now + resetAfter;
    }
}

/// The 1.4.0 rule: full, half, a quarter, immune; whole again 15 seconds after the last one ends.
pure nothrow @nogc @safe unittest
{
    DiminishingReturns dr;
    const start = MonoTime.zero + 1000.seconds;
    uint level;
    assert(dr.apply(DrCategory.fear, 8000, start, level) == 8000 && level == 0);
    assert(dr.apply(DrCategory.fear, 8000, start + 9.seconds, level) == 4000 && level == 1);
    assert(dr.apply(DrCategory.fear, 8000, start + 14.seconds, level) == 2000 && level == 2);
    assert(dr.apply(DrCategory.fear, 8000, start + 17.seconds, level) == 0 && level == 3, "the fourth: immune");
    assert(dr.apply(DrCategory.controlledStun, 4000, start + 17.seconds, level) == 4000, "another category");
    // The third ended at 14 + 2 = 16 s: whole again at 31 s, not before.
    assert(dr.apply(DrCategory.fear, 8000, start + 30.seconds, level) == 0);
    assert(dr.apply(DrCategory.fear, 8000, start + 31.seconds, level) == 8000 && level == 0);
    // Broken early: the 15 seconds count from the break.
    assert(dr.apply(DrCategory.fear, 8000, start + 40.seconds, level) == 4000);
    dr.ended(DrCategory.fear, start + 41.seconds);
    assert(dr.apply(DrCategory.fear, 8000, start + 56.seconds, level) == 8000, "15 s after it broke");
    assert(dr.apply(DrCategory.none, 8000, start, level) == 8000);
}
