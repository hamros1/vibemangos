/**
 * The parts of casting a spell that need no session or map: cast
 * targets as the client sends them, the cast time, duration and range from the DBCs, an effect's
 * value at a level, the power a cast costs, the spell hit roll, and the packets that show a cast.
 * `dmangos.world.spells.spellhandlers` puts them to work.
 */
module dmangos.world.spells.casting;

import dmangos.world.spells.ids;
import dmangos.world.spells.namedspells : EarthShield;
import dmangos.clientversion : isTbc, isWotlk;

public import dmangos.world.spells.ids : ImplicitTarget, DamageClass;

import dmangos.bytes : ByteReader, ByteWriter;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.spells : SpellInfo;
import dmangos.world.combat : Fighter;
import dmangos.world.objects.movement : Position;

/// Arcane Missiles channels used by creature AI and creatures casting the player ranks.
package(dmangos.world) bool isArcaneMissilesChannel(const ref SpellInfo spell)
{
    import std.algorithm.comparison : among;

    return spell.id.among(5143, 5144, 5145, 8416, 8417, 10211, 10212, 15735, 15790, 22272, 25345)
        && spell.effect[0] == SpellEffect.applyAura && spell.implicitTargetA[0] == ImplicitTarget.caster
        && spell.casting.applyAuraName[0] == AuraType.periodicTriggerSpell && spell.casting.amplitude[0] > 0;
}

/// `SpellCastResult` (1.12's values, and 2.4.3's: CMaNGOS-tbc `SpellDefines.h`, which inserted 24); `ok` is never sent as
/// a failure. (3.3.5a renumbered every reason: its client's `SPELL_FAILED_*`, baaronz/decomp Magic/Types.h; training
/// points and too many skills are gone, its "unknown" instead.)
enum SpellCastResult : ubyte
{
    noComboPoints = isWotlk ? 0x4E : isTbc ? 0x49 : 0x46, /// "That ability requires combo points"
    notInArena = isWotlk ? 0x97 : isTbc ? 0x96 : 0xFF, /// "You can't do that in an arena" (2.4.3 and 3.3.5a)
    equippedItemClassMainhand = isWotlk ? 0x1E : isTbc ? 0x1C : 0x1A,
    notBehind = isWotlk ? 0x39 : isTbc ? 0x35 : 0x33,
    notShapeshift = isWotlk ? 0x44 : isTbc ? 0x40 : 0x3D,
    onlyOutdoors = isWotlk ? 0x5D : isTbc ? 0x58 : 0x55,
    onlyShapeshift = isWotlk ? 0x5E : isTbc ? 0x59 : 0x56,
    onlyStealthed = isWotlk ? 0x5F : isTbc ? 0x5A : 0x57,
    targetAffectingCombat = isWotlk ? 0x6E : isTbc ? 0x69 : 0x66,
    unitNotInfront = isWotlk ? 0x86 : isTbc ? 0x81 : 0x7C,
    confused = isWotlk ? 0x1A : isTbc ? 0x18 : 0x16,
    fleeing = isWotlk ? 0x22 : isTbc ? 0x20 : 0x1E,
    pacified = isWotlk ? 0x62 : isTbc ? 0x5D : 0x5A,
    silenced = isWotlk ? 0x68 : isTbc ? 0x63 : 0x60,
    stunned = isWotlk ? 0x6C : isTbc ? 0x67 : 0x64,
    affectingCombat = isWotlk ? 0x01 : isTbc ? 0x00 : 0x00,
    alreadyAtFullHealth = isWotlk ? 0x02 : isTbc ? 0x01 : 0x01,
    alreadyAtFullPower = isWotlk ? 0x04 : isTbc ? 0x03 : 0x02,
    alreadyHaveCharm = isWotlk ? 0x06 : isTbc ? 0x05 : 0x04,
    alreadyHaveSummon = isWotlk ? 0x07 : isTbc ? 0x06 : 0x05,
    alreadyOpen = isWotlk ? 0x08 : isTbc ? 0x07 : 0x06,
    badImplicitTargets = isWotlk ? 0x0B : isTbc ? 0x0A : 0x09,
    badTargets = isWotlk ? 0x0C : isTbc ? 0x0B : 0x0A,
    casterAuraState = isWotlk ? 0x16 : isTbc ? 0x14 : 0x12,
    targetAuraState = isWotlk ? 0x6F : isTbc ? 0x6A : 0x67,    /// the target lacks what the spell needs on it (Conflagrate's Immolate), or is immune
    fizzle = isWotlk ? 0x21 : isTbc ? 0x1F : 0x1D,
    auraBounced = isWotlk ? 0x09 : isTbc ? 0x08 : 0x07,        /// "A more powerful spell is already active"
    nothingToDispel = isWotlk ? 0x56 : isTbc ? 0x51 : 0x4E,
    casterDead = isWotlk ? 0x17 : isTbc ? 0x15 : 0x13,
    chestInUse = isWotlk ? 0x19 : isTbc ? 0x17 : 0x15,
    dontReport = isWotlk ? 0x1B : isTbc ? 0x19 : 0x17,
    equippedItemClass = isWotlk ? 0x1D : isTbc ? 0x1B : 0x19,
    error = isWotlk ? 0x20 : isTbc ? 0x1E : 0x1C,
    lowCastLevel = isWotlk ? 0x31 : isTbc ? 0x2E : 0x2C,
    targetNotDead = isWotlk ? 0x77 : isTbc ? 0x72 : 0x6E,
    targetNotLooted = isWotlk ? 0x79 : isTbc ? 0x74 : 0x70,
    targetNoPockets = isWotlk ? 0x7B : isTbc ? 0x76 : 0x72,
    targetNoWeapons = isWotlk ? 0x7C : isTbc ? 0x77 : 0x73, /// "Target has no weapons equipped"
    targetUnskinnable = isWotlk ? 0x7E : isTbc ? 0x78 : 0x74,
    highLevel = isWotlk ? 0x24 : isTbc ? 0x22 : 0x20,
    interrupted = isWotlk ? 0x28 : isTbc ? 0x25 : 0x23,
    itemNotReady = isWotlk ? 0x2D : isTbc ? 0x2A : 0x28,
    lineOfSight = isWotlk ? 0x2F : isTbc ? 0x2C : 0x2A,
    notFishable = isWotlk ? 0x3A : isTbc ? 0x36 : 0x34,
    moving = isWotlk ? 0x33 : isTbc ? 0x30 : 0x2E,
    notInfront = isWotlk ? 0x3D : isTbc ? 0x39 : 0x36,
    notKnown = isWotlk ? 0x3F : isTbc ? 0x3B : 0x38,
    notReady = isWotlk ? 0x43 : isTbc ? 0x3F : 0x3C,
    notStanding = isWotlk ? 0x45 : isTbc ? 0x41 : 0x3E,
    notTrading = isWotlk ? 0x47 : isTbc ? 0x43 : 0x40,         /// "Tried to enchant a trade item, but not trading"
    notMounted = isWotlk ? 0x40 : isTbc ? 0x3C : 0x39,         /// "You are mounted"
    notOnTaxi = isWotlk ? 0x41 : isTbc ? 0x3D : 0x3A,          /// "You are in flight"
    notWhileGhost = isWotlk ? 0x49 : isTbc ? 0x45 : 0x42,
    noPet = isWotlk ? 0x54 : isTbc ? 0x4F : 0x4C,
    lowLevel = isWotlk ? 0x30 : isTbc ? 0x2D : 0x2B,
    trainingPoints = isWotlk ? 0xBB : isTbc ? 0x7E : 0x79,
    noPower = isWotlk ? 0x55 : isTbc ? 0x50 : 0x4D,
    outOfRange = isWotlk ? 0x61 : isTbc ? 0x5C : 0x59,
    reagents = isWotlk ? 0x64 : isTbc ? 0x5F : 0x5C,
    requiresSpellFocus = isWotlk ? 0x66 : isTbc ? 0x61 : 0x5E, /// "Requires %s": the spell focus id follows
    totems = isWotlk ? 0x83 : isTbc ? 0x7D : 0x78,             /// a tool missing: the spell's tools follow
    /// 2.4.3: a kind of tool missing; that kind follows (OregonCore, TrinityCore 3.3.5). 1.12 has no kinds of tool:
    /// never sent there.
    totemCategory = isWotlk ? 0x82 : isTbc ? 0x7C : 0x78,
    cantBeDisenchanted = isWotlk ? 0x0E : isTbc ? 0x0D : 0x0C,
    /// 2.4.3's (CMaNGOS-tbc `SpellDefines.h`; TrinityCore 3.3.5's for 3.3.5a); 1.12 has none: its nearest
    cantBeMilled = isWotlk ? 0x10 : 0x0C, /// 3.3.5a
    cantBeProspected = isWotlk ? 0x11 : isTbc ? 0x0F : 0x0C,
    needMoreItems = isWotlk ? 0x37 : isTbc ? 0x89 : 0x0C, /// ditto
    /// "You can only use this on an object you own" (CMaNGOS's per version; TrinityCore 3.3.5's)
    notTradeable = isWotlk ? 0x46 : isTbc ? 0x42 : 0x3F,
    cantCastOnTapped = isWotlk ? 0x12 : isTbc ? 0x10 : 0x0E,
    itemGone = isWotlk ? 0x2B : isTbc ? 0x28 : 0x26,
    itemNotFound = isWotlk ? 0x2C : isTbc ? 0x29 : 0x27,
    tryAgain = isWotlk ? 0x84 : isTbc ? 0x7F : 0x7A,           /// "Failed attempt"
    noChargesRemain = isWotlk ? 0x4C : isTbc ? 0x47 : 0x44,
    noAmmo = isWotlk ? 0x4B : isTbc ? 0x46 : 0x43,
    spellInProgress = isWotlk ? 0x69 : isTbc ? 0x64 : 0x61,
    targetsDead = isWotlk ? 0x6D : isTbc ? 0x68 : 0x65,
    targetDueling = isWotlk ? 0x70 : isTbc ? 0x6B : 0x68,   /// "Target is dueling" (just before `targetEnemy` in each)
    targetEnemy = isWotlk ? 0x71 : isTbc ? 0x6C : 0x69,
    targetFriendly = isWotlk ? 0x73 : isTbc ? 0x6E : 0x6B,
    tooClose = isWotlk ? 0x80 : isTbc ? 0x7A : 0x76,
    tooManyOfItem = isWotlk ? 0x81 : isTbc ? 0x7B : 0x77,
    noEdibleCorpses = isWotlk ? 0x8D : isTbc ? 0x8B : 0x86,    /// "There are no nearby corpses to eat" (Cannibalize)
    tooManySkills = isWotlk ? 0xBB : isTbc ? 0x8E : 0x89,
    unknown = isWotlk ? 0xBB : isTbc ? 0xA8 : 0x91,
    requiresArea = isWotlk ? 0x65 : isTbc ? 0x60 : 0x91, /// 2.4.3's (1.12 never sends it: there, as `unknown`)
    /// A spell of other areas (`area_spell`): 3.3.5a's own code (TrinityCore's `SPELL_FAILED_INCORRECT_AREA`, before
    /// `interrupted`); 2.4.3 has none and says `requiresArea` (CMaNGOS-tbc), as does 1.12 here
    incorrectArea = isWotlk ? 0x27 : isTbc ? 0x60 : 0x91,
    /// 3.3.5a's glyphs (TrinityCore 3.3.5 `SPELL_FAILED_INVALID_GLYPH`, `_UNIQUE_GLYPH`, `_GLYPH_SOCKET_LOCKED`;
    /// the others never send them: there, as `unknown`)
    invalidGlyph = isWotlk ? 175 : isTbc ? 0xA8 : 0x91,
    uniqueGlyph = isWotlk ? 176 : isTbc ? 0xA8 : 0x91,
    glyphSocketLocked = isWotlk ? 177 : isTbc ? 0xA8 : 0x91,
    ok = 0xFF,
}

/// What a cast's targets include, as the client sends them.
enum TargetFlags : ushort
{
    self = 0x0000,
    unit = 0x0002,
    item = 0x0010,
    sourceLocation = 0x0020,
    destLocation = 0x0040,
    unitEnemy = 0x0080,
    unitAlly = 0x0100,
    corpseEnemy = 0x0200,
    unitDead = 0x0400,
    gameObject = 0x0800,
    tradeItem = 0x1000,
    string_ = 0x2000,
    locked = 0x4000,
    corpseAlly = 0x8000,
}

/// 2.4.3's target mask is 32 bits, and has `TARGET_FLAG_UNIT_MINIPET` (a companion, by its guid) (CMaNGOS-tbc
/// `SpellCastTargets`).
alias TargetMask = MaskOf!(isTbc);
private template MaskOf(bool tbc)
{
    static if (tbc)
        alias MaskOf = uint;
    else
        alias MaskOf = ushort;
}
/// ditto
enum uint targetFlagMinipet = 0x10000;

/// `SpellMissInfo`
enum SpellMissInfo : ubyte
{
    none = 0,
    miss = 1,
    resist = 2,
    dodge = 3,
    parry = 4,
    block = 5,
    evade = 6,
    immune = 7,
    immune2 = 8,
    deflect = 9,
    absorb = 10,
    reflect = 11,
}


/// What interrupts a cast (`Spell.dbc`'s interrupt flags).
enum uint interruptMovement = 0x01, interruptDamagePushback = 0x02, interruptDamageCancels = 0x10;
/// ... `SPELL_INTERRUPT_FLAG_COMBAT`
enum uint interruptCombat = 0x08;
/// `POWER_HEALTH`: a spell's `PowerType` when it costs health (Bloodrage, Health Funnel, Life Tap), -2 in the data.
enum uint powerHealth = uint.max - 1;
/// `PreventionType`: what stops a spell: silence (a caster's spells), or pacify (Aimed Shot, Slam, Arcane Shot).
enum uint preventionSilence = 1, preventionPacify = 2;

/**
 * Whether an interrupt (Kick, Pummel, Counterspell) stops `spell` being cast or channelled, and so locks out its
 * school: one that combat interrupts and silence stops (CMaNGOS's `Spell::IsInterruptible`). Not Aimed Shot or
 * Volley (pacify's), not a trade skill's.
 */
bool isInterruptible(const ref SpellInfo spell) pure nothrow @nogc @safe
{
    return (spell.casting.interruptFlags & interruptCombat) && spell.casting.preventionType == preventionSilence;
}

unittest
{
    // As spell_template has them: Frostbolt (116) InterruptFlags 15, PreventionType 1; Aimed Shot (19434) 15, 2;
    // Volley (1510) 9, 2; Copper Dagger (8880) 15, 0.
    SpellInfo frostbolt, aimed, volley, dagger;
    frostbolt.casting.interruptFlags = 15;
    frostbolt.casting.preventionType = 1;
    aimed.casting.interruptFlags = 15;
    aimed.casting.preventionType = 2;
    volley.casting.interruptFlags = 9;
    volley.casting.preventionType = 2;
    dagger.casting.interruptFlags = 15;
    assert(isInterruptible(frostbolt) && !isInterruptible(aimed) && !isInterruptible(volley) && !isInterruptible(dagger));
}

/// `SPELL_ATTR_ON_NEXT_SWING_NO_DAMAGE` and `SPELL_ATTR_ON_NEXT_SWING`: Heroic Strike and its kind.
enum uint spellAttrOnNextSwing1 = 0x00000004, spellAttrOnNextSwing2 = 0x00000400;
/// `SPELL_ATTR_CANT_USED_IN_COMBAT`
enum uint spellAttrNotInCombat = 0x10000000;
/// `SPELL_ATTR_CASTABLE_WHILE_DEAD`
enum uint spellAttrCastableWhileDead = 0x00800000;
/// `SPELL_ATTR_EX2_CANT_CRIT`
enum uint spellAttrEx2CantCrit = 0x20000000;
/// `SPELL_ATTR_EX3_ALWAYS_HIT`
enum uint spellAttrEx3AlwaysHit = 0x00040000;

/// The cast flags of `SMSG_SPELL_START` and `SMSG_SPELL_GO`.
enum ushort castFlagUnknown2 = 0x0002, castFlagUnknown9 = 0x0100, castFlagAmmo = 0x0020;


/// Whether a spell waits for the next main-hand swing (Heroic Strike).
bool isNextMeleeSwingSpell(const ref SpellInfo spell) pure nothrow @nogc @safe
{
    return (spell.attributes & (spellAttrOnNextSwing1 | spellAttrOnNextSwing2)) != 0;
}

// ---------------------------------------------------------------------------
// Targets
// ---------------------------------------------------------------------------

/// What the client says a cast is at.
struct SpellTargets
{
    TargetMask mask;
    ulong unit;
    ulong gameObject;
    ulong item;
    ulong corpse;
    float[3] source = 0;
    float[3] dest = 0;
    string text;

    /// Reads the targets from a client packet.
    static SpellTargets read(ref ByteReader r)
    {
        ulong destinationTransport;
        return read(r, destinationTransport);
    }

    /// Also returns the destination transport when the action needs its local coordinates resolved on arrival.
    static SpellTargets read(ref ByteReader r, out ulong destinationTransport)
    {
        SpellTargets t;
        t.mask = r.read!TargetMask;
        if (t.mask == TargetFlags.self)
            return t;
        static if (isWotlk)
            return readWotlk(r, t, destinationTransport);
        else
        {
        if (t.mask & (TargetFlags.unit | TargetFlags.unitEnemy | (isTbc ? targetFlagMinipet : 0)))
            t.unit = r.readPackedGuid();
        if (t.mask & (TargetFlags.gameObject | TargetFlags.locked))
            t.gameObject = r.readPackedGuid();
        if (t.mask & (TargetFlags.item | TargetFlags.tradeItem))
            t.item = r.readPackedGuid();
        if (t.mask & TargetFlags.sourceLocation)
            foreach (ref f; t.source)
                f = r.read!float;
        if (t.mask & TargetFlags.destLocation)
            foreach (ref f; t.dest)
                f = r.read!float;
        if (t.mask & TargetFlags.string_)
            t.text = r.readCString();
        if (t.mask & (TargetFlags.corpseAlly | TargetFlags.corpseEnemy))
            t.corpse = r.readPackedGuid();
        return t;
        }
    }

    /**
     * 3.3.5a's targets: one object guid for a unit, mini-pet, game object or corpse (the enemy and ally unit flags
     * and the locked object's carry none); an item's; each location after the transport it is on (packed); a
     * string (TrinityCore 3.3.5's `SpellCastTargets::Read`/`Write`; the survey, docs/wotlk-survey/2).
     */
    private static SpellTargets readWotlk(ref ByteReader r, SpellTargets t, out ulong destinationTransport)
    {
        enum uint objectFlags = TargetFlags.unit | targetFlagMinipet | TargetFlags.gameObject | TargetFlags.corpseEnemy
            | TargetFlags.corpseAlly;
        if (t.mask & objectFlags)
        {
            const guid = r.readPackedGuid();
            if (t.mask & (TargetFlags.unit | targetFlagMinipet))
                t.unit = guid;
            else if (t.mask & TargetFlags.gameObject)
                t.gameObject = guid;
            else
                t.corpse = guid;
        }
        if (t.mask & (TargetFlags.item | TargetFlags.tradeItem))
            t.item = r.readPackedGuid();
        if (t.mask & TargetFlags.sourceLocation)
        {
            r.readPackedGuid(); // the transport
            foreach (ref f; t.source)
                f = r.read!float;
        }
        if (t.mask & TargetFlags.destLocation)
        {
            destinationTransport = r.readPackedGuid();
            foreach (ref f; t.dest)
                f = r.read!float;
        }
        if (t.mask & TargetFlags.string_)
            t.text = r.readCString();
        return t;
    }

    /// Writes the targets into a packet.
    void write(ref ByteWriter w, ulong destinationTransport = 0) const
    {
        w.put(mask);
        static if (isWotlk)
        {
            if (mask & (TargetFlags.unit | targetFlagMinipet))
                w.putPackedGuid(unit);
            else if (mask & TargetFlags.gameObject)
                w.putPackedGuid(gameObject);
            else if (mask & (TargetFlags.corpseEnemy | TargetFlags.corpseAlly))
                w.putPackedGuid(corpse);
            if (mask & (TargetFlags.item | TargetFlags.tradeItem))
                w.putPackedGuid(item);
            if (mask & TargetFlags.sourceLocation)
            {
                w.putPackedGuid(0); // not on a transport
                foreach (f; source)
                    w.put(f);
            }
            if (mask & TargetFlags.destLocation)
            {
                w.putPackedGuid(destinationTransport);
                foreach (f; dest)
                    w.put(f);
            }
            if (mask & TargetFlags.string_)
                w.putCString(text);
            return;
        }
        else
        {
        enum uint minipet = isTbc ? targetFlagMinipet : 0;
        if (mask & (TargetFlags.unit | TargetFlags.corpseEnemy | TargetFlags.gameObject | TargetFlags.locked | TargetFlags.corpseAlly
            | minipet))
        {
            if (mask & (TargetFlags.unit | minipet))
                w.putPackedGuid(unit);
            else if (mask & (TargetFlags.gameObject | TargetFlags.locked))
                w.putPackedGuid(gameObject);
            else
                w.putPackedGuid(corpse);
        }
        if (mask & (TargetFlags.item | TargetFlags.tradeItem))
            w.putPackedGuid(item);
        if (mask & TargetFlags.sourceLocation)
            foreach (f; source)
                w.put(f);
        if (mask & TargetFlags.destLocation)
            foreach (f; dest)
                w.put(f);
        if (mask & TargetFlags.string_)
            w.putCString(text);
        }
    }
}

// ---------------------------------------------------------------------------
// Numbers
// ---------------------------------------------------------------------------

/// The cast time, in milliseconds, by `SpellCastTimes.dbc` (and the caster's level); 0 is instant.
int castTime(const ref SpellInfo spell, const ClientData client, uint level)
{
    const entry = client.spellCastTimes.lookup(spell.casting.castingTimeIndex);
    if (entry is null)
        return 0;
    int time = entry.castTime + entry.perLevel * cast(int) level;
    if (time < entry.minimum)
        time = entry.minimum;
    return time > 0 ? time : 0;
}

/**
 * The share of its caster's spell power effect `i` of `spell` adds (each tick's, for an effect over time); see
 * docs/FORMULAS.md. Blizzard's own (`ClientData.spellCoefficients`: Classic Era's for 1.12, TBC Anniversary's for
 * 2.4.3, tools/fetch-coefficients.py) where its data has the effect as ours has it;
 * otherwise the 1.12 rule: a direct damage or heal by its cast time (1.5 to 3.5 seconds) over 3.5, one over time by
 * its duration over 15 seconds (at most whole) shared among its ticks; less for a spell learned before level 20
 * (3.75% a level). Nothing for anything else.
 */
/**
 * 3.3.5a: the spell power share of the effects whose `EffectBonusMultiplier` is 0 in the client's data (WotLK Classic's
 * too: its server gave them by script), each as measured in 3.x (the players' measurements, WoWWiki's and Elitist
 * Jerks' coefficient tables; TrinityCore 3.3.5's `spell_bonus_data` has the same, a check only). A tick's for an
 * effect over time. Each by its family's flag, so every rank: (C11 of docs/wotlk-survey/class-spells-audit-2026-12-10.md)
 * $(UL
 * $(LI Corruption 0.2 a tick (1.2 over its six); Shadow Word: Pain 0.1829 (1.0974); Immolate's burn 0.13 (0.65);
 *   Haunt 0.4793.)
 * $(LI Power Word: Shield and Prayer of Mending's heal 0.8068; Ice Barrier and Mana Shield 0.8053; Fire Ward and
 *   Frost Ward 0.1; Shadow Ward 0.3.))
 */
float scriptedCoefficient(const ref SpellInfo spell, size_t i)
{
    import dmangos.world.spells.auras : AuraType;

    enum uint mage = 3, warlock = 5, priest = 6;
    const family = spell.casting.spellFamilyName, flags = spell.casting.spellFamilyFlags;
    const aura = spell.effect[i] == SpellEffect.applyAura ? spell.casting.applyAuraName[i] : 0;
    const dot = aura == AuraType.periodicDamage, absorb = aura == AuraType.schoolAbsorb;
    switch (family)
    {
    case warlock:
        return dot && (flags & 0x2) ? 0.2f : dot && (flags & 0x4) ? 0.13f
            : spell.effect[i] == SpellEffect.schoolDamage && (flags & 0x4_0000_0000_0000) ? 0.4793f
            : absorb && (spell.casting.spellFamilyFlags3 & 0x40) ? 0.3f : 0;
    case priest:
        return dot && (flags & 0x8000) ? 0.1829f : absorb && (flags & 0x1) ? 0.8068f
            : spell.effect[i] == SpellEffect.heal && (flags & 0x20_0000_0000) ? 0.8068f : 0;
    case mage:
        return absorb && (flags & 0x1_0000_0000) ? 0.8053f : aura == AuraType.manaShield && (flags & 0x8000) ? 0.8053f
            : absorb && (flags & (0x8 | 0x100)) ? 0.1f : 0;
    default:
        return 0;
    }
}

private float tbcShieldCoefficient(const ref SpellInfo spell, size_t i, float downrank, float penalty)
{
    import dmangos.world.spells.auras : AuraType;
    import std.algorithm.searching : canFind;

    if (spell.effect[i] != SpellEffect.applyAura)
        return 0;
    const type = spell.casting.applyAuraName[i];
    const family = spell.casting.spellFamilyName, flags = spell.casting.spellFamilyFlags;
    enum uint mage = 3, priest = 6;
    static immutable uint[] shadowWard = [6229u, 11739, 11740, 28610];
    // The 2.3 absorb increases and 2.4 Mana Shield change are server-side, outside the SpellEffect export.
    if (type == AuraType.schoolAbsorb && ((family == priest && (flags & 0x1))
            || (family == mage && (flags & (0x1_0000_0000 | 0x108))) || shadowWard.canFind(spell.id)))
        return 0.3f * downrank * penalty;
    // The 2.4 PTR's highest two ranks tested at 55.9%, consistent with TBC Classic's 56%.
    if (type == AuraType.manaShield && family == mage && (flags & 0x8000))
        return 0.56f * downrank * penalty;
    with (EarthShield) // (its 2.4.3 ranks)
    if (i == 0 && (spell.id == rank1 || spell.id == rank2 || spell.id == rank3))
        return 0.286f * downrank;
    return 0;
}

float bonusCoefficient(const ref SpellInfo spell, size_t i, const ClientData client, uint level)
{
    import std.algorithm.comparison : min;

    // 2.4.3: a lower rank gets less: its last level (the next rank's, less one) and 6 over the caster's, at most whole
    // (2.x's downranking rule; the factor is the cores' estimate: CMaNGOS-tbc `CalculateLevelPenalty`.
    // OregonCore takes the rank's first level; TrinityCore 3.3.5 has none, nor does 3.3.5a here)
    static if (isTbc && !isWotlk)
        const downrank = spell.spellLevel > 0 && spell.spellLevel < spell.casting.maxLevel && level > 0
            ? min(1.0f, (spell.casting.maxLevel + 6.0f) / level) : 1.0f;
    else
        enum downrank = 1.0f;
    const penalty = spell.spellLevel > 0 && spell.spellLevel < 20 ? 1.0f - (20.0f - spell.spellLevel) * 0.0375f : 1.0f;
    static if (isTbc)
        if (spell.id == 379) // Earth Shield's own aura snapshots its shaman's healing power.
            return 0;
    static if (isTbc && !isWotlk)
    {
        const shield = tbcShieldCoefficient(spell, i, downrank, penalty);
        if (shield > 0)
            return shield;
    }
    if (auto row = spell.id in client.spellCoefficients)
    {
        const c = (*row)[i];
        if (c.known && c.effect == spell.effect[i] && c.aura == spell.casting.applyAuraName[i])
            return c.value * downrank;
    }
    // 3.3.5a's Spell.dbc carries each effect's own (`EffectBonusMultiplier`, a tick's for one over time: Greater Heal
    // 1.611, Shadow Bolt 0.857); none there, the few its server gave by script (`scriptedCoefficient`), else none
    static if (isWotlk)
        return spell.casting.bonusMultiplier[i] > 0 ? spell.casting.bonusMultiplier[i] * penalty
            : scriptedCoefficient(spell, i);
    else
    switch (spell.effect[i])
    {
    case SpellEffect.schoolDamage, SpellEffect.heal, SpellEffect.healthLeech:
        int time = castTime(spell, client, level);
        time = time < 1500 ? 1500 : time > 3500 ? 3500 : time;
        return time / 3500.0f * penalty * downrank;
    case SpellEffect.applyAura, SpellEffect.persistentAreaAura, SpellEffect.applyAreaAuraParty, SpellEffect.applyAreaAuraRaid:
        const type = spell.casting.applyAuraName[i];
        if (type != AuraType.periodicDamage && type != AuraType.periodicHeal && type != AuraType.periodicLeech)
            return 0;
        const ms = duration(spell, client, level), amplitude = spell.casting.amplitude[i];
        if (ms <= 0 || amplitude <= 0 || ms < amplitude)
            return 0;
        return (ms >= 15_000 ? 1.0f : ms / 15_000.0f) / (ms / amplitude) * penalty * downrank;
    default:
        return 0;
    }
}

/// A missile's flight time from `from` to `to`, in milliseconds, at `spell`'s speed (yards a second); 0: at once.
int missileFlightMs(const ref SpellInfo spell, Position from, Position to) pure nothrow @nogc @safe
{
    import std.math : sqrt;

    if (spell.casting.speed <= 0)
        return 0;
    return cast(int)(sqrt(to.distanceSq(from)) / spell.casting.speed * 1000);
}

/**
 * The milliseconds an aura lasts; -1 until cancelled, 0 none. `SpellDuration.dbc`'s base plus its amount per level,
 * up to its most: a base of -1 alone means "until cancelled". Resurrection Sickness's row (427) has a negative base
 * that the levels make up (-600 s + 60 s a level, at most 600 s: a minute a level above 10, at most ten), so a
 * negative base is not "until cancelled" by itself (it was taken so: from level 20 the sickness never ended).
 */
int duration(const ref SpellInfo spell, const ClientData client, uint level)
{
    const entry = client.spellDurations.lookup(spell.casting.durationIndex);
    if (entry is null)
        return 0;
    return durationAt(entry.duration, entry.perLevel, entry.maximum, level);
}

/// ditto, from a `SpellDuration.dbc` row's values.
int durationAt(int base, int perLevel, int maximum, uint level) pure nothrow @nogc @safe
{
    if (base == -1)
        return -1;
    long value = base + cast(long) perLevel * level;
    if (maximum > 0 && value > maximum)
        value = maximum;
    return value > 0 ? cast(int) value : 0;
}

// The two rows of 1.12.1's SpellDuration.dbc with a negative base: until cancelled (21), and Resurrection Sickness's.
unittest
{
    assert(durationAt(-1, 0, -1, 60) == -1, "row 21: until cancelled");
    assert(durationAt(-600_000, 60_000, 600_000, 15) == 300_000, "level 15: five minutes");
    assert(durationAt(-600_000, 60_000, 600_000, 20) == 600_000, "level 20: ten minutes");
    assert(durationAt(-600_000, 60_000, 600_000, 60) == 600_000, "level 60: ten, not until cancelled");
    assert(durationAt(-600_000, 60_000, 600_000, 9) == 0, "below 11: none");
    assert(durationAt(30_000, 0, 30_000, 60) == 30_000 && durationAt(10_000, 1_000, 20_000, 15) == 20_000);
}

/**
 * A finishing move's duration with `points` combo points: toward its greatest duration (`maximum`), a fifth a point
 * (CMaNGOS's `CalculateSpellDuration`); from nothing for one whose base is 0 (Kidney Shot rank 1). One that lasts
 * until cancelled (-1) stays so.
 */
int comboDuration(int base, int maximum, uint points) pure nothrow @nogc @safe
{
    return base >= 0 && maximum > base ? base + (maximum - base) * cast(int) points / 5 : base;
}

unittest
{
    // `SpellDuration.dbc` as Kidney Shot rank 1 (408, DurationIndex 187: 0, 0, 5000) and rank 2 (8643, index 285:
    // 1000, 0, 6000) and Slice and Dice (5171, index 185: 6000, 0, 21000) have it.
    assert(comboDuration(0, 5000, 1) == 1000 && comboDuration(0, 5000, 5) == 5000, "Kidney Shot rank 1: a second a point");
    assert(comboDuration(1000, 6000, 1) == 2000 && comboDuration(1000, 6000, 5) == 6000);
    assert(comboDuration(6000, 21000, 3) == 15000);
    assert(comboDuration(-1, -1, 5) == -1);
}

/// The spell's least and greatest range (yards).
float[2] range(const ref SpellInfo spell, const ClientData client)
{
    const entry = client.spellRanges.lookup(spell.casting.rangeIndex);
    if (entry is null)
        return [0, 0];
    return [entry.minRange, entry.maxRange];
}

/// The flags of the spell's `SpellRange.dbc` row: 1 a melee range, 2 a ranged weapon's (`spellRangeResult`).
uint rangeFlags(const ref SpellInfo spell, const ClientData client)
{
    const entry = client.spellRanges.lookup(spell.casting.rangeIndex);
    return entry is null ? 0 : entry.flags;
}

/// The radius of effect `index` (yards).
float radius(const ref SpellInfo spell, size_t index, const ClientData client)
{
    const entry = client.spellRadii.lookup(spell.casting.radiusIndex[index]);
    return entry is null ? 0 : entry.radius;
}

/**
 * Effect `index`'s value for a caster of `level` (base points, more per
 * level between the spell's levels, and the dice); `roll` picks within the dice (0 .. 1).
 */
int effectValue(const ref SpellInfo spell, size_t index, uint level, float roll)
{
    const c = &spell.casting;
    const baseDice = spell.baseDice[index];
    float basePoints = spell.basePoints[index];
    int randomPoints = c.dieSides[index];
    if (c.realPointsPerLevel[index] != 0)
    {
        int l = cast(int) level;
        if (l > cast(int) c.maxLevel && c.maxLevel > 0)
            l = cast(int) c.maxLevel;
        else if (l < cast(int) c.baseLevel)
            l = cast(int) c.baseLevel;
        l -= cast(int) spell.spellLevel;
        basePoints += l * c.realPointsPerLevel[index];
        randomPoints += cast(int)(l * c.dicePerLevel[index]);
    }
    if (randomPoints <= 1)
        basePoints += baseDice;
    else
    {
        const lo = baseDice < randomPoints ? baseDice : randomPoints;
        const hi = baseDice < randomPoints ? randomPoints : baseDice;
        basePoints += lo + cast(int)(roll * (hi - lo + 1) - 0.0001f > 0 ? roll * (hi - lo + 1) - 0.0001f : 0);
    }
    return cast(int) basePoints;
}

/// The power a cast costs (no item, no modifiers): the cost and its percentage of the base.
int powerCost(const ref SpellInfo spell, uint level, uint createMana, uint createHealth, uint maxPower)
{
    const c = &spell.casting;
    int cost = cast(int) c.manaCost;
    if (c.manaCostPerLevel)
    {
        const rankLevel = cast(int) level; // a player's rank for this is its level
        cost += cast(int) c.manaCostPerLevel * (rankLevel / 5 - cast(int) c.baseLevel);
    }
    if (c.manaCostPercentage)
    {
        enum uint powerMana = 0;
        if (c.powerType == powerMana)
            cost += c.manaCostPercentage * createMana / 100;
        else if (c.powerType == powerHealth)
            cost += c.manaCostPercentage * createHealth / 100;
        else
            cost += c.manaCostPercentage * maxPower / 100;
    }
    return cost > 0 ? cost : 0;
}

/**
 * The chance a magic spell misses: 4%, and the level difference (1% a level up to
 * two above; then 11% a level against creatures, 7% against players), 1% at least (`bounded`; else not yet: the
 * caster's hit comes off first). Against a player it stops at 77%: 93 of 121 resisted from level 1 to 60 (measured
 * in Classic, vmangos 077294b; creatures were not measured).
 */
float spellMissChance(uint casterLevel, uint victimLevel, bool victimIsPlayer, bool bounded = true) pure nothrow @nogc @safe
{
    float chance = 4;
    const difference = cast(int) victimLevel - cast(int) casterLevel;
    if (difference > 2)
        chance += 2 + (difference - 2) * (victimIsPlayer ? 7 : 11);
    else
        chance += difference;
    if (victimIsPlayer && chance > 77)
        chance = 77;
    if (!bounded)
        return chance;
    if (chance < 1)
        chance = 1;
    return chance > 100 ? 100 : chance;
}

unittest
{
    assert(spellMissChance(10, 10, false) == 4 && spellMissChance(10, 12, false) == 6);
    assert(spellMissChance(10, 13, false) == 17 && spellMissChance(10, 13, true) == 13);
    assert(spellMissChance(20, 10, false) == 1, "never below 1%");
    assert(spellMissChance(1, 60, true) == 77 && spellMissChance(1, 60, false) == 100);

    SpellInfo fireball;
    fireball.basePoints[0] = 13;
    fireball.baseDice[0] = 1;
    fireball.casting.dieSides[0] = 9;
    assert(effectValue(fireball, 0, 1, 0) == 14 && effectValue(fireball, 0, 1, 0.9999f) == 22, "14 .. 22");
    fireball.casting.dieSides[0] = 1;
    assert(effectValue(fireball, 0, 1, 0.5f) == 14);
    fireball.casting.realPointsPerLevel[0] = 0.5f;
    fireball.casting.baseLevel = 1;
    fireball.spellLevel = 1;
    fireball.casting.maxLevel = 5;
    assert(effectValue(fireball, 0, 3, 0) == 15 && effectValue(fireball, 0, 20, 0) == 16, "+0.5 a level up to 5");
}

// ---------------------------------------------------------------------------
// Packets
// ---------------------------------------------------------------------------

/// A target hit or missed, for `SMSG_SPELL_GO`.
struct TargetResult
{
    ulong guid;
    SpellMissInfo miss;
}


/// The target part of an `executeLog`: the target, then `more` (each written as it is).
ubyte[] executeTarget(T...)(ulong target, T more)
{
    ByteWriter w;
    w.put(target); // whole, as CMaNGOS and vmangos write it (the caster packed)
    foreach (m; more)
        w.put(m);
    return w.data.dup;
}


/**
 * Whether a spell is binary: resisted whole or not at all, its resistance adding to its chance to miss instead of
 * taking a share of its damage. Blizzard (docs/FORMULAS.md, "Spell resistance"): "Against most spells, this
 * resistance percentage is the straight % chance to completely resist the spell. Against direct-damage spells
 * (spells that deliver their full damage upon impact, such as Fireball, Mind Blast, and Earth Shock), this
 * resistance is the percentage of damage you will resist on average." So a spell is resisted in part when it deals
 * damage on impact and lays no debuff beside it: Fireball's burn is damage, Earth Shock's interrupt no aura. A
 * spell without direct damage (an aura, a damage over time alone, a stun) is binary, and so is one whose direct
 * damage carries a debuff on the same targets (Frostbolt's slow, Frost Nova's root: "spells which deal a debuff",
 * documented 1.x research). Dummy (3) and trigger spell (64) effects do not count.
 */
bool isBinarySpell(const ref SpellInfo spell) pure nothrow @nogc @safe
{
    bool any;
    ubyte direct, debuffs;
    foreach (i; 0 .. 3)
    {
        const effect = spell.effect[i];
        if (effect == 0 || effect == SpellEffect.dummy || effect == SpellEffect.triggerSpell)
            continue;
        any = true;
        const auraName = spell.casting.applyAuraName[i];
        if (auraName)
        {
            if (auraName != AuraType.periodicDamage && auraName != AuraType.periodicLeech
                    && auraName != AuraType.periodicManaLeech && auraName != AuraType.periodicDamagePercent)
                debuffs |= 1 << i;
        }
        else if (effect == SpellEffect.schoolDamage || effect == SpellEffect.environmentalDamage
                || effect == SpellEffect.healthLeech || isWeaponDamage(effect))
            direct |= 1 << i;
    }
    if (!direct)
        return any;
    foreach (i; 0 .. 3)
        if (direct & (1 << i))
            foreach (j; 0 .. 3)
                if ((debuffs & (1 << j)) && spell.implicitTargetA[i] == spell.implicitTargetA[j]
                    && spell.casting.implicitTargetB[i] == spell.casting.implicitTargetB[j])
                    return true;
    return false;
}

unittest
{
    SpellInfo bolt;
    bolt.effect[0] = SpellEffect.schoolDamage; // school damage
    assert(!isBinarySpell(bolt), "Fireball's direct part");
    bolt.effect[1] = SpellEffect.applyAura; // a slow on the same target
    bolt.casting.applyAuraName[1] = AuraType.modDecreaseSpeed;
    assert(isBinarySpell(bolt), "Frostbolt: a debuff on its damage");
    SpellInfo shock;
    shock.effect[0] = SpellEffect.schoolDamage;
    shock.effect[1] = SpellEffect.interruptCast;
    assert(!isBinarySpell(shock), "Earth Shock: Blizzard's own example of a spell resisted in part");
    SpellInfo burn = shock;
    burn.effect[1] = SpellEffect.applyAura;
    burn.casting.applyAuraName[1] = AuraType.periodicDamage;
    assert(!isBinarySpell(burn), "Fireball with its burn: Blizzard's example too");
    SpellInfo dot;
    dot.effect[0] = SpellEffect.applyAura;
    dot.casting.applyAuraName[0] = AuraType.periodicDamage;
    assert(isBinarySpell(dot), "a pure damage over time");
}

/**
 * The chance (percent) a magic spell misses `victim`, or is resisted whole by its `resistance` to the
 * spell's school, for every caster kind and victim kind alike: `spellMissChance` less the caster's
 * `hitBonus`, and for a magic spell of a school other than physical and holy, `fullResistChance` (the
 * level bonus counting for a creature victim of a spell that is not binary).
 */
float magicMissChance(const Fighter caster, const Fighter victim, const ref SpellInfo spell, int resistance,
    float hitBonus) pure nothrow @nogc @safe
{
    import dmangos.world.combat : fullResistChance;

    import dmangos.world.combat : mechanics;

    // At least 1% and at most all of it once the caster's hit and the victim's auras of it are counted (CMaNGOS's
    // `CalculateSpellMissChance`: "unavoidable spell miss is at least 1%"), then its resists on top.
    import std.algorithm.comparison : clamp;

    float chance = clamp(spellMissChance(caster.level, victim.level, victim.player, bounded: false) - hitBonus
        - victim.attackerHit[2], 1.0f, 100.0f);
    // Resisted more often for its mechanic (a fear, a stun): the victim's `MOD_MECHANIC_RESISTANCE`.
    if (spell.casting.mechanic && spell.casting.mechanic < mechanics)
        chance += victim.mechanicResist[spell.casting.mechanic];
    if (spell.casting.dmgClass == DamageClass.magic && spell.casting.school > 1)
    {
        // A second chance: the spell that was not missed may still be resisted whole. Blizzard's resistance guide
        // gives the spell "two chances to resist": the two independent, failing as one roll does at
        // miss + (100 - miss) x resist (docs/research/rules-verification.md, 231); they were added (4% and 37.5%
        // made 41.5% for 40%).
        const binary = isBinarySpell(spell);
        const resist = fullResistChance(resistance, caster.level, victim.level, binary, !victim.player && !binary);
        const landed = chance < 100 ? 100 - chance : 0;
        chance += landed * resist / 100;
    }
    return chance;
}

/// `SPELL_ATTR_HEARTBEAT_RESIST`: a hostile aura of the spell may break early, at each heartbeat.
enum uint spellAttrHeartbeatResist = 0x40000000;

/// `SPELL_ATTR_EX3_COMPLETELY_BLOCKED`: an ability a shield blocks whole (a miss), not in part.
enum uint spellAttrEx3CompletelyBlocked = 0x00000008;

/**
 * The chance (percent) a hostile aura of `spell` breaks at each heartbeat (CMaNGOS's `MeleeSpellHitResult` and
 * `MagicSpellHitResult` keep it): its chance to miss or be resisted at the hit, for a spell with
 * `SPELL_ATTR_HEARTBEAT_RESIST`; none for others, nor for a spell without a damage class (never avoided).
 */
float heartbeatResistChance(const Fighter caster, const Fighter victim, const ref SpellInfo spell, int resistance,
    float hitBonus) pure nothrow @nogc @safe
{
    import dmangos.world.combat : AttackType, missChance;

    if (!(spell.attributes & spellAttrHeartbeatResist))
        return 0;
    float chance = 0;
    switch (spell.casting.dmgClass)
    {
    case DamageClass.melee, DamageClass.ranged:
        chance = missChance(caster, victim, spell.casting.dmgClass == DamageClass.ranged ? AttackType.ranged
            : AttackType.mainHand);
        break;
    case DamageClass.magic:
        chance = magicMissChance(caster, victim, spell, resistance, hitBonus);
        break;
    default:
        break;
    }
    return chance > 0 ? chance : 0;
}

/**
 * How `spell` fares against one target it may attack, for every caster kind and victim kind alike: an
 * evading creature evades; a spell that always hits, or has no damage class, hits; a melee or ranged one
 * may be missed, dodged or parried as a blow is; a magic one missed or resisted whole (`magicMissChance`).
 * One number is drawn from `rng`, and only when there is something to roll.
 */
/// Whether the spell's hit is rolled at its caster's weapon skill: a weapon it needs, a melee ability, a shot from
/// the ranged slot (CMaNGOS's `IsSpellUseWeaponSkill`).
bool usesWeaponSkill(const ref SpellInfo spell) pure nothrow @nogc @safe
{
    enum int itemClassWeapon = 2;
    return spell.equippedItemClass == itemClassWeapon || spell.casting.dmgClass == DamageClass.melee
        || (spell.casting.dmgClass == DamageClass.ranged && spell.usesRangedSlot);
}

/**
 * Whether a reflect may send `spell` back (CMaNGOS's `IsReflectableSpell`): a magic spell, not an ability, a passive
 * or one unaffected by immunities, not marked never reflected, and aimed at its target (Spell Reflection's "the
 * next spell cast on you": not one of an area, AzerothCore issue 25822). (Only a harmful one is: the caller's is at
 * an enemy.)
 */
bool isReflectable(const ref SpellInfo spell) pure nothrow @nogc @safe
{
    enum uint magic = 1; // SPELL_DAMAGE_CLASS_MAGIC
    enum uint ability = 0x10, passive = 0x40, noImmunities = 0x2000_0000; // SPELL_ATTR_*
    enum uint noReflection = 0x80; // SPELL_ATTR_EX_NO_REFLECTION
    bool aimed;
    foreach (i; 0 .. 3)
        aimed |= spell.effect[i] != SpellEffect.none
            && (spell.implicitTargetA[i] == ImplicitTarget.enemy || spell.implicitTargetA[i] == ImplicitTarget.unit);
    return aimed && spell.casting.dmgClass == magic && spell.casting.school < 7 && !(spell.attributes & (ability
        | passive | noImmunities)) && !(spell.attributesEx & noReflection);
}

unittest
{
    SpellInfo bolt;
    bolt.casting.dmgClass = DamageClass.magic;
    bolt.effect[0] = SpellEffect.schoolDamage;
    bolt.implicitTargetA[0] = ImplicitTarget.enemy;
    assert(isReflectable(bolt));
    auto blizzard = bolt;
    blizzard.implicitTargetA[0] = ImplicitTarget.enumUnitsEnemyAoeAtDynobjLoc;
    assert(!isReflectable(blizzard), "an area's: not");
}

/**
 * The chance, in percent, that a unit with `auras` sends back a spell of `school` (CMaNGOS's `GetReflectChance`):
 * `REFLECT_SPELLS` (Spell Reflection, Ward of the Eye, the Sheen of Zanza) and the ward of its school
 * (`REFLECT_SPELLS_SCHOOL`).
 */
int reflectChance(A)(const ref A auras, uint school)
{
    import dmangos.world.spells.ids : AuraType;

    return auras.total(AuraType.reflectSpells) + (school < 7 ? auras.totalByMiscMask(AuraType.reflectSpellsSchool,
        1 << school) : 0);
}

SpellMissInfo rollSpellHit(Rng)(const Fighter caster, const Fighter victim, const ref SpellInfo spell,
    int resistance, float hitBonus, ref Rng rng)
{
    import std.random : uniform01;
    import dmangos.world.combat : AttackType, blockChance, canBlock, canDodge, canParry, dodgeChance, missChance,
        parryChance;

    enum uint noActiveDefense = 0x00200000; // SPELL_ATTR_NO_ACTIVE_DEFENSE: never dodged or parried (Overpower, Ambush)

    if (victim.evading)
        return SpellMissInfo.evade;
    // Immune to it (its school, dispel type or mechanic): "Immune", unless it ignores immunities (Charge).
    if (!spell.ignoresImmunities
            && victim.immune.toSpell(spell.casting.school, spell.casting.dispel, spell.casting.mechanic))
        return SpellMissInfo.immune;
    if ((spell.casting.attributesEx3 & spellAttrEx3AlwaysHit) || spell.casting.dmgClass == DamageClass.none)
        return SpellMissInfo.none;
    const roll = uniform01(rng) * 100;
    // A wand's shot, a magic spell before 3.3.5a, is a ranged attack all the same: missed by the skill with wands, never
    // resisted whole (its attribute, `SPELL_ATTR_EX3_NORMAL_RANGED_ATTACK`).
    enum uint wandShot = 0x0040_0000;
    const wand = !isWotlk && (spell.casting.attributesEx3 & wandShot) != 0;
    if (spell.casting.dmgClass == DamageClass.melee || spell.casting.dmgClass == DamageClass.ranged || wand)
    {
        import dmangos.world.combat : Fighter, levelFor;

        const type = spell.casting.dmgClass == DamageClass.ranged || wand ? AttackType.ranged : AttackType.mainHand;
        // An ability that is no weapon's (Blind: ranged, but not from the ranged slot) is rolled at the most skill
        // the caster's level allows, not at a weapon's it may not hold (CMaNGOS's `IsSpellUseWeaponSkill`).
        Fighter attacker = caster;
        if (!usesWeaponSkill(spell))
            attacker.weaponSkill[type] = attacker.weaponSkillMax[type] = levelFor(caster, victim) * 5;
        float edge = missChance(attacker, victim, type);
        if (roll < edge)
            return SpellMissInfo.miss;
        if (spell.attributes & noActiveDefense)
            return SpellMissInfo.none;
        // As a swing: no dodge or parry where a swing has none (a player from behind, parry only from the front).
        if (type != AttackType.ranged && canDodge(victim, attacker))
        {
            edge += dodgeChance(victim, attacker, type);
            if (roll < edge)
                return SpellMissInfo.dodge;
        }
        if (type != AttackType.ranged && canParry(victim, attacker))
        {
            edge += parryChance(victim, attacker, type);
            if (roll < edge)
                return SpellMissInfo.parry;
        }
        // An ability a shield blocks whole: blocked on the same roll (`CanBlockAbility` with `miss`).
        if ((spell.casting.attributesEx3 & spellAttrEx3CompletelyBlocked) && canBlock(victim, attacker, 0))
        {
            edge += blockChance(victim, attacker, type);
            if (roll < edge)
                return SpellMissInfo.block;
        }
        return SpellMissInfo.none;
    }
    if (roll < magicMissChance(caster, victim, spell, resistance, hitBonus))
        return SpellMissInfo.resist;
    // 3.3.5a's Deterrence: "grants a $s2% chance to deflect spells" (its 287)
    return victim.spellDeflectChance > 0 && uniform01(rng) * 100 < victim.spellDeflectChance ? SpellMissInfo.deflect
        : SpellMissInfo.none;
}

unittest
{
    import dmangos.world.combat : Fighter;

    // A generator that gives the numbers it is told to, as uniform01 reads them.
    static struct Fixed
    {
        enum bool isUniformRandom = true;
        enum ulong min = 0, max = 1_000_000;
        ulong value;
        @property ulong front() const { return value; }
        void popFront() {}
        enum bool empty = false;
    }

    static float hits(float percent) { return percent / 100 * Fixed.max; }
    Fighter mage, wolf;
    mage.level = wolf.level = 10;
    mage.player = true;
    SpellInfo bolt;
    bolt.casting.dmgClass = DamageClass.magic;
    bolt.casting.school = 4; // frost
    auto low = Fixed(cast(ulong) hits(3.9f)), high = Fixed(cast(ulong) hits(4.1f));
    assert(rollSpellHit(mage, wolf, bolt, 0, 0, low) == SpellMissInfo.resist, "4% base miss at an even level");
    assert(rollSpellHit(mage, wolf, bolt, 0, 0, high) == SpellMissInfo.none);
    assert(rollSpellHit(mage, wolf, bolt, 0, 2, low) == SpellMissInfo.none, "hit bonus off the miss chance");
    wolf.evading = true;
    assert(rollSpellHit(mage, wolf, bolt, 0, 0, low) == SpellMissInfo.evade);
    wolf.evading = false;
    bolt.casting.dmgClass = DamageClass.none;
    assert(rollSpellHit(mage, wolf, bolt, 0, 0, low) == SpellMissInfo.none, "no damage class: no roll");

    // A melee ability: dodged by a roll past the miss chance, unless it cannot be (Overpower, Ambush).
    SpellInfo strike;
    strike.casting.dmgClass = DamageClass.melee;
    wolf.dodge = 5;
    wolf.canDodge = true;
    wolf.position.orientation = 3.14159f; // facing the warrior (at its west)
    mage.position.x = -1;
    import dmangos.world.combat : AttackType, missChance;

    auto dodged = Fixed(cast(ulong) hits(missChance(mage, wolf, AttackType.mainHand) + 2.5f)); // past the miss
    assert(rollSpellHit(mage, wolf, strike, 0, 0, dodged) == SpellMissInfo.dodge);
    strike.attributes = 0x00200000; // SPELL_ATTR_NO_ACTIVE_DEFENSE
    assert(rollSpellHit(mage, wolf, strike, 0, 0, dodged) == SpellMissInfo.none, "it cannot be dodged");

    // A victim immune to the spell's mechanic (a boss and Hammer of Justice's stun): "Immune", whatever the roll.
    SpellInfo hammer;
    hammer.casting.dmgClass = DamageClass.magic;
    hammer.casting.mechanic = 12; // MECHANIC_STUN
    wolf.immune.mechanics = 1u << (12 - 1);
    assert(rollSpellHit(mage, wolf, hammer, 0, 0, high) == SpellMissInfo.immune);
    hammer.attributes = 0x20000000; // SPELL_ATTR_NO_IMMUNITIES
    assert(rollSpellHit(mage, wolf, hammer, 0, 0, high) == SpellMissInfo.none);

    // An ability a shield blocks whole (`SPELL_ATTR_EX3_COMPLETELY_BLOCKED`): blocked past the dodge; others not.
    import dmangos.world.combat : blockChance, dodgeChance;

    SpellInfo bash;
    bash.casting.dmgClass = DamageClass.melee;
    wolf.block = 10;
    wolf.canBlock = true;
    const pastDodge = missChance(mage, wolf, AttackType.mainHand) + dodgeChance(wolf, mage, AttackType.mainHand);
    auto blocked = Fixed(cast(ulong) hits(pastDodge + blockChance(wolf, mage, AttackType.mainHand) / 2));
    assert(rollSpellHit(mage, wolf, bash, 0, 0, blocked) == SpellMissInfo.none, "blocked in part only, later");
    bash.casting.attributesEx3 = spellAttrEx3CompletelyBlocked;
    assert(rollSpellHit(mage, wolf, bash, 0, 0, blocked) == SpellMissInfo.block);
    bash.casting.dmgClass = DamageClass.magic; // not for spells
    assert(rollSpellHit(mage, wolf, bash, 0, 0, blocked) != SpellMissInfo.block);

    // Heartbeat resistance: the chance to miss or be resisted, for spells marked so.
    SpellInfo root;
    root.casting.dmgClass = DamageClass.magic;
    root.casting.school = 3; // nature
    assert(heartbeatResistChance(mage, wolf, root, 0, 0) == 0, "not marked");
    root.attributes = spellAttrHeartbeatResist;
    assert(heartbeatResistChance(mage, wolf, root, 0, 0) == magicMissChance(mage, wolf, root, 0, 0));
    assert(heartbeatResistChance(mage, wolf, root, 0, 0) > 0);
}

// A victim's resistance to a mechanic (a dwarf's or a talent's against fear) adds to the magic miss chance.
unittest
{
    import std.math : isClose;
    import dmangos.world.combat : Fighter;

    Fighter caster, victim;
    caster.level = victim.level = 60;
    caster.player = victim.player = true;
    SpellInfo fear;
    fear.casting.dmgClass = DamageClass.magic;
    fear.casting.school = 5; // shadow
    fear.casting.mechanic = 5; // MECHANIC_FEAR
    // Hit takes it down to 1%, never lower (+10% at the same level: 4% - 10% is 1%, not none).
    assert(isClose(magicMissChance(caster, victim, fear, 0, 2), 2) && isClose(magicMissChance(caster, victim, fear, 0, 10), 1));
    const plain = magicMissChance(caster, victim, fear, 0, 0);
    victim.mechanicResist[5] = 15;
    assert(isClose(magicMissChance(caster, victim, fear, 0, 0), plain + 15));
    fear.casting.mechanic = 12; // a stun: not resisted for the fear's sake
    assert(isClose(magicMissChance(caster, victim, fear, 0, 0), plain));
}

/**
 * A cast's or channel's next blow's pushback in milliseconds, `pushbacks` the blows so far (counted on): 1.12's and
 * 2.4.3's 1000, 800, 600, 400, then 200 each. 3.3.5a's from patch 3.0.2's notes: "The first and second hit will add
 * .5 secs each to the cast time", and a channel's (`channelTime`: its whole time) "reduces current duration by 25%
 * of total duration each"; "All hits after the second will have no effect".
 */
int nextPushback(ref uint pushbacks, int channelTime = 0) pure nothrow @nogc @safe
{
    static if (isWotlk)
    {
        if (pushbacks >= 2)
            return 0;
        ++pushbacks;
        return channelTime ? channelTime / 4 : 500;
    }
    else
        return pushbacks < 5 ? 1000 - 200 * pushbacks++ : 200;
}

unittest
{
    uint blows;
    static if (isWotlk)
        assert(nextPushback(blows) == 500 && nextPushback(blows, 8000) == 2000 && nextPushback(blows) == 0);
    else
    {
        foreach (want; [1000, 800, 600, 400, 200, 200])
            assert(nextPushback(blows) == want);
    }
}
