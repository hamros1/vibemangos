/**
 * Pets: a creature that belongs to a player, follows it, fights for
 * it, and is saved with it. A hunter tames a beast (Tame Beast) and calls it back later (Call Pet);
 * a warlock summons a demon (Summon Imp, ...). The pet's state lives in `PetState`, which the
 * creature carries (`Creature.petData`); `dmangos.world.creatures.petai` moves and fights with it, and
 * `dmangos.world.creatures.pethandlers` does what the owner asks.
 *
 * This module holds what is the same for every pet: the types, the action bar of ten buttons and
 * how it is saved, the stats of a level, the
 * world tables (`pet_levelstats`, `petcreateinfo_spell`, `pet_name_generation`), and the packets.
 */
module dmangos.world.creatures.pet;

import std.typecons : Flag, No, Yes;

import std.array : split;
import std.conv : to, ConvException;
import std.random : uniform;

import dmangos.world.creatures.creature : Creature, CreatureClassStats, CreatureTemplate;
import dmangos.world.creatures.petai : isAutocastable;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.creatures.ai : ReactState;
import dmangos.world.data.database : PetRecord, PetSpellRecord;
import dmangos.world.objects.movement : Position;
import dmangos.clientversion : isWotlk;

/// A third of the happiness bar: below one third a pet is unhappy, from two thirds happy.
enum uint happinessLevel = 333_000;

/// A hunter pet's mood, by its happiness.
enum Happiness : ubyte { unhappy = 1, content = 2, happy = 3 }

/// The mood `happiness` is.
Happiness moodOf(uint happiness) pure nothrow @nogc @safe
{
    return happiness < happinessLevel ? Happiness.unhappy : happiness >= 2 * happinessLevel ? Happiness.happy
        : Happiness.content;
}

/// The loyalty points that take a pet to the next loyalty level, and those it starts a level with (levels 1 to 6).
immutable int[6] loyaltyToLevelUp = [5500, 11500, 17000, 23500, 31000, 39500];
/// ditto
immutable int[6] loyaltyAtLevelStart = [2000, 4500, 7000, 10000, 13500, 17500];

/// What a hunter pet's melee damage is multiplied by: a happy pet hits a quarter harder, an unhappy one a quarter softer.
float moodDamageFactor(uint happiness) pure nothrow @nogc @safe
{
    final switch (moodOf(happiness))
    {
    case Happiness.happy:
        return 1.25f;
    case Happiness.content:
        return 1;
    case Happiness.unhappy:
        return 0.75f;
    }
}

/// How much happiness food of `itemLevel` gives a pet of `petLevel` (0: too poor to eat).
uint foodBenefit(uint petLevel, uint itemLevel) pure nothrow @nogc @safe
{
    if (petLevel <= itemLevel + 5)
        return 35_000;
    if (petLevel <= itemLevel + 10)
        return 17_000;
    if (petLevel <= itemLevel + 14)
        return 8000;
    return 0;
}

unittest
{
    assert(moodOf(0) == Happiness.unhappy && moodOf(333_000) == Happiness.content && moodOf(666_000) == Happiness.happy);
    assert(moodDamageFactor(700_000) == 1.25f && moodDamageFactor(100_000) == 0.75f);
    assert(foodBenefit(20, 18) == 35_000 && foodBenefit(30, 18) == 8000 && foodBenefit(40, 18) == 0);
}

/// What kind of pet a creature is.
enum PetType : ubyte
{
    summon = 0,   /// a warlock's demon
    hunter = 1,   /// a tamed beast
    guardian = 2, /// not controlled
}

/// Where a pet is saved (`character_pet.slot`).
enum PetSlot : uint
{
    current = 0,       /// with its owner
    firstStable = 1,
    lastStable = isWotlk ? 4 : 2, /// `maxStableSlots`
    notInSlot = 100,   /// dismissed (a warlock's other demons, a hunter's dead pet)
}

/// The stable slots a player can buy: as many as the client's StableSlotPrices.dbc prices (1.12 and 2.4.3: 2;
/// 3.3.5a: 4, patch 3.0.2's "Stablemasters can now accommodate two additional pets").
enum uint maxStableSlots = PetSlot.lastStable;

/// A hunter's pet needs a quarter of the experience a player needs for its next level; 3.3.5a's 5% (patch 3.3.0:
/// "Hunter pets now only need 5% of the experience a player needs", down from 10%).
enum uint petXpDivisor = isWotlk ? 20 : 4;

/// What an action bar button is: its type, in its top byte.
enum ActiveState : ubyte
{
    passive = 0x01,   /// a spell cast by hand (or a passive one)
    disabled = 0x81,  /// a spell that could autocast, but does not
    enabled = 0xC1,   /// a spell cast by itself
    command = 0x07,   /// attack, follow, stay, dismiss
    reaction = 0x06,  /// passive, defensive, aggressive
    decide = 0x00,    /// a spell: `disabled` if it can autocast, else `passive`
}

/// What the pet was last told to do.
enum CommandState : ubyte
{
    stay = 0,
    follow = 1,
    attack = 2,
    dismiss = 3,
}

/// Why a pet did not do what it was told (`SMSG_PET_ACTION_FEEDBACK`).
enum PetFeedback : ubyte
{
    none = 0,
    dead = 1,
    nothingToAttack = 2,
    cantAttackTarget = 3,
    noPath = 4,
}

/// Why a beast could not be tamed (`SMSG_PET_TAME_FAILURE`).
enum PetTameFailure : ubyte
{
    invalidCreature = 1,
    tooMany = 2,
    creatureAlreadyOwned = 3,
    notTameable = 4,
    anotherSummonActive = 5,
    unitsCantTame = 6,
    noPetAvailable = 7,
    internalError = 8,
    tooHighLevel = 9,
    dead = 10,
    notDead = 11,
    unknownError = 12,
    cantControlExotic = 12, /// 3.3.5a's 12: an exotic beast, without Beast Mastery
}

/// The outcome of a stable master's service (`SMSG_STABLE_RESULT`).
enum StableResult : ubyte
{
    notEnoughMoney = 0x01,
    failed = 0x06,
    stabled = 0x08,
    unstabled = 0x09,
    slotBought = 0x0A,
}

/// The bar's spell buttons are `barSpellStart .. barSpellEnd` of `barSize`.
enum size_t barSpellStart = 3, barSpellEnd = 7, barSize = 10;

/// An action and its type in one word.
uint actionButton(uint action, ubyte type) pure nothrow @nogc @safe
{
    return (action & 0x00FF_FFFF) | uint(type) << 24;
}

/// A button's action (its low 24 bits) and type (its top byte).
uint buttonAction(uint button) pure nothrow @nogc @safe
{
    return button & 0x00FF_FFFF;
}

/// ditto
ubyte buttonType(uint button) pure nothrow @nogc @safe
{
    return cast(ubyte)(button >> 24);
}

/// Whether a button of `type` holds a spell.
bool isSpellType(ubyte type) pure nothrow @nogc @safe
{
    return type == ActiveState.passive || type == ActiveState.disabled || type == ActiveState.enabled
        || type == ActiveState.decide;
}

/// The ten buttons of a pet's bar.
struct ActionBar
{
    uint[barSize] buttons;

    /// A new bar: attack, follow, stay; four empty spell buttons; aggressive, defensive, passive.
    static ActionBar initial() pure nothrow @safe
    {
        ActionBar bar;
        foreach (i; 0 .. barSpellStart)
            bar.buttons[i] = actionButton(CommandState.attack - cast(uint) i, ActiveState.command);
        foreach (i; barSpellStart .. barSpellEnd)
            bar.buttons[i] = actionButton(0, ActiveState.disabled);
        foreach (i; barSpellEnd .. barSize)
            bar.buttons[i] = actionButton(ReactState.aggressive - cast(uint)(i - barSpellEnd), ActiveState.reaction);
        return bar;
    }

    /// Puts the spell on the first empty spell button (or where a lower rank is).
    bool addSpell(uint spell, ubyte state, uint firstRank = 0)
    {
        foreach (ref b; buttons[barSpellStart .. barSpellEnd])
            if (buttonAction(b) && (buttonAction(b) == spell || (firstRank && buttonAction(b) == firstRank))
                && isSpellType(buttonType(b)))
            {
                b = actionButton(spell, buttonType(b));
                return true;
            }
        foreach (ref b; buttons[barSpellStart .. barSpellEnd])
            if (!buttonAction(b) && isSpellType(buttonType(b)))
            {
                b = actionButton(spell, state);
                return true;
            }
        return false;
    }

    /// Empties every button that holds `spell`.
    void removeSpell(uint spell)
    {
        foreach (ref b; buttons)
            if (buttonAction(b) == spell && isSpellType(buttonType(b)))
                b = actionButton(0, ActiveState.disabled);
    }

    /// Turns autocasting of `spell` on or off on the first button that holds it.
    void setAutocast(uint spell, bool on)
    {
        foreach (ref b; buttons)
            if (buttonAction(b) == spell && isSpellType(buttonType(b)))
            {
                b = actionButton(spell, on ? ActiveState.enabled : ActiveState.disabled);
                break;
            }
    }

    /// `abdata`: each button's type and action, separated by spaces.
    string toString() const
    {
        string s;
        foreach (b; buttons)
            s ~= to!string(buttonType(b)) ~ " " ~ to!string(buttonAction(b)) ~ " ";
        return s;
    }

    /// The saved bar, or the initial one if it is not twenty numbers.
    static ActionBar parse(string saved)
    {
        auto bar = initial();
        const tokens = saved.split;
        if (tokens.length != barSize * 2)
            return bar;
        try
            foreach (i; 0 .. barSize)
                bar.buttons[i] = actionButton(tokens[2 * i + 1].to!uint, tokens[2 * i].to!ubyte);
        catch (ConvException)
            return initial();
        return bar;
    }
}

/**
 * The spells on the bar of a creature `state` charms: (3.3.5a) a vehicle's (`vehicle_spell`) for its driver, else its
 * control spells (`creature_def_spells`, set 0; `possessBar` lays them out), else its AI's list (the possession bar
 * and the AI's rotation can differ, notably in raids).
 */
void learnCharmBar(PetState state, const Creature creature, const WorldData data, Flag!"vehicle" vehicle,
    Flag!"possess" possess = No.possess)
{
    void learn(uint id)
    {
        if (const info = data.spells.spell(id))
            state.learn(id, info.isPassive, isAutocastable(*info));
    }

    uint controlEntry = creature.spawn.entry;
    static if (isWotlk)
        if (creature.template_.entry in data.pets.controlSpells)
            controlEntry = creature.template_.entry;

    if (vehicle)
    {
        if (const bar = creature.template_.entry in data.npcs.vehicles.spells)
            foreach (id; *bar)
                learn(id);
    }
    else if (const bar = controlEntry in data.pets.controlSpells)
    {
        if (possess)
            return possessBar(state, *bar, data);
        foreach (id; (*bar)[0 .. 4])
            learn(id);
    }
    else if (const list = creature.template_.spellList in data.creatureSpellLists)
        foreach (entry; *list)
            learn(entry.spell);
}

/**
 * A possessed creature's bar of its ten control spells, each at its own button (CMaNGOS's `InitPossessCreateSpells`):
 * spell 2 there is the attack command, a passive one is known and not shown, an empty one is an empty button. The
 * spells known before are forgotten (a new set: the Shivan Assassin's aspects).
 */
void possessBar(PetState state, const ref uint[10] spells, const WorldData data)
{
    state.spells = null;
    foreach (i, id; spells)
    {
        state.bar.buttons[i] = actionButton(0, ActiveState.passive);
        if (id == 2)
        {
            state.bar.buttons[i] = actionButton(CommandState.attack, ActiveState.command);
            continue;
        }
        const info = data.spells.spell(id);
        if (info is null)
            continue;
        state.spells ~= PetSpellRecord(id, ActiveState.passive);
        if (!info.isPassive)
            state.bar.buttons[i] = actionButton(id, ActiveState.passive);
    }
}

/// What a pet is beyond its creature: carried in `Creature.petData`.
final class PetState
{
    uint number;                /// `character_pet.id`; `UNIT_FIELD_PETNUMBER`
    PetType type;
    ulong owner;
    uint createdBySpell;
    CommandState command = CommandState.follow;
    bool hasStay;               /// told to stay: where
    Position stayAt;
    ActionBar bar;
    PetSpellRecord[] spells;    /// what it knows, with each spell's autocast state
    string name;
    bool renamed;
    int loyaltyPoints;
    uint loyalty = 1;
    uint xpForNextLoyalty;
    int trainingPoints;
    uint happiness;
    string teachSpells;
    uint resetCost;   /// what its last untraining cost, and when (Unix time)
    long resetTime;   /// ditto
    PetStats base;    /// its stats at its level, without auras (`showPetStats` adds theirs)
    OwnerShare ownerShare; /// 2.4.3: what it takes of its owner's (`ownerShare`; `showPetStats` adds it)
    uint statsShownAt = uint.max; /// its auras' `changes` when its stats were last shown
    uint[] passives;  /// the passive auras it was given (`dmangos.world.creatures.petauras`), to take back when they change

    /// Whether it knows `spell`.
    bool knows(uint spell) const
    {
        foreach (s; spells)
            if (s.spell == spell)
                return true;
        return false;
    }

    /// Forgets a spell, and takes it off the bar.
    void unlearn(uint spell)
    {
        import std.algorithm.mutation : remove;

        foreach (i, s; spells)
            if (s.spell == spell)
            {
                spells = spells.remove(i);
                break;
            }
        bar.removeSpell(spell);
    }

    /// Learns a spell, and puts it on the bar unless passive; `off`: not casting it by itself yet.
    void learn(uint spell, bool passive, bool autocastable, uint replaces = 0, Flag!"off" off = No.off)
    {
        if (knows(spell))
            return;
        ubyte state = passive || !autocastable ? ActiveState.passive : off ? ActiveState.disabled : ActiveState.enabled;
        if (replaces)
        {
            foreach (known; spells)
                if (known.spell == replaces)
                    state = known.active;
            if (!passive)
                bar.addSpell(spell, state, replaces);
            unlearn(replaces);
        }
        spells ~= PetSpellRecord(spell, state);
        if (!passive)
            bar.addSpell(spell, state);
    }

    /// The saved record of it, with what the creature holds (`fill`'s level, health, ...).
    PetRecord record(uint entry, uint modelId, uint level, uint exp, ReactState react, uint health, uint mana,
        uint slot, long now) const
    {
        PetRecord r;
        r.id = number;
        r.entry = entry;
        r.owner = cast(uint) owner;
        r.modelId = modelId;
        r.createdBySpell = createdBySpell;
        r.type = type;
        r.level = level;
        r.exp = exp;
        r.reactState = react;
        r.loyaltyPoints = loyaltyPoints;
        r.loyalty = type == PetType.hunter ? loyalty : 1;
        r.xpForNextLoyalty = xpForNextLoyalty;
        r.trainingPoints = trainingPoints;
        r.name = name;
        r.renamed = renamed;
        r.slot = slot;
        r.health = health;
        r.mana = mana;
        r.happiness = happiness;
        r.saveTime = now;
        r.actionBar = bar.toString();
        r.teachSpells = teachSpells.length ? teachSpells : "0 0 0 0 0 0 0 0 ";
        r.resetCost = resetCost;
        r.resetTime = resetTime;
        r.spells = spells.dup;
        return r;
    }

    /// From its saved record.
    static PetState from(const ref PetRecord r, ulong owner)
    {
        auto p = new PetState;
        p.number = r.id;
        p.type = cast(PetType) r.type;
        p.owner = owner;
        p.createdBySpell = r.createdBySpell;
        p.bar = ActionBar.parse(r.actionBar);
        p.spells = r.spells.dup;
        p.name = r.name;
        p.renamed = r.renamed;
        p.loyaltyPoints = r.loyaltyPoints;
        p.loyalty = r.loyalty ? r.loyalty : 1;
        p.xpForNextLoyalty = r.xpForNextLoyalty;
        p.trainingPoints = r.trainingPoints;
        p.happiness = r.happiness;
        p.teachSpells = r.teachSpells;
        p.resetCost = r.resetCost;
        p.resetTime = r.resetTime;
        return p;
    }
}

// ---------------------------------------------------------------------------
// Stats
// ---------------------------------------------------------------------------

/**
 * 2.4.3's pet scaling (patch 2.0.1): what a hunter's or a warlock's pet, and a mage's Water Elemental, takes of its
 * owner's. The client's passive spells for it (34902-34904, 34947, 34956-34958) carry amounts of 1; the shares are
 * the cores' estimate (OregonCore `Guardian::UpdateStats`, `UpdateArmor`, `UpdateResistances`,
 * `UpdateAttackPowerAndDamage`): 30% of the stamina, a demon's and the elemental's 30% of the intellect, 35% of the
 * armor, 40% of the resistances, a beast's 22% of the ranged attack power, a demon's 57% of the greater of the fire
 * and shadow damage.
 *
 * 3.3.5a's (TrinityCore 3.3.5 `Guardian::UpdateStats`): a beast takes 45% of the stamina, a demon 75%; a Death Knight's
 * ghoul 30% of it, 70% of the strength and 22% of the attack power.
 */
struct OwnerShare
{
    float strength = 0, stamina = 0, intellect = 0, armor = 0, attackPower = 0;
    int talentPoints; /// 3.3.5a: talent points its owner's talents give a beast
    float crit = 0; /// 3.3.5a: percent more crits, of its blows and spells (Improved Demonic Tactics)
    float[6] resistances = 0; /// holy .. arcane
    int staminaPercent, attackPercent; /// 3.3.5a: more of the whole of each (Glyphs of Voidwalker and of Felguard)
}

/// The owner's stats `ownerShare` takes its share of.
struct OwnerStats
{
    ubyte classId;
    float stamina = 0, intellect = 0, rangedAttackPower = 0;
    int[7] resistances; /// armor, then holy .. arcane
    int fireDamage, shadowDamage; /// its spell damage done of the school
    float strength = 0, attackPower = 0;
    int[2] ghoulBonus; /// 3.3.5a: percents more of both shares, and of the stats themselves (`summonstats.ghoulBonus`)
    int wildHuntStamina, wildHuntAttack; /// 3.3.5a: a beast's Wild Hunt's percents more of each (its `$s1`, `$s2`)
}

/// ditto
OwnerShare ownerShare(PetType type, const ref OwnerStats o) pure nothrow @nogc @safe
{
    import std.algorithm.comparison : max;

    enum ubyte deathKnight = 6, mage = 8, warlock = 9;
    enum float beastStamina = isWotlk ? 0.45f : 0.3f, demonStamina = isWotlk ? 0.75f : 0.3f;
    OwnerShare s;
    if (type == PetType.summon && o.classId == deathKnight)
    {
        const more = 1 + o.ghoulBonus[0] / 100.0f, flat = o.ghoulBonus[1] / 100.0f;
        s.strength = o.strength * (0.7f * more + flat);
        s.stamina = o.stamina * (0.3f * more + flat);
        s.attackPower = o.attackPower * 0.22f;
        return s;
    }
    const beast = type == PetType.hunter, demon = type == PetType.summon && o.classId == warlock;
    const elemental = type == PetType.summon && o.classId == mage;
    if (beast || demon)
    {
        s.stamina = o.stamina * (beast ? beastStamina : demonStamina);
        s.armor = o.resistances[0] * 0.35f;
        foreach (i; 0 .. 6)
            s.resistances[i] = o.resistances[i + 1] * 0.4f;
    }
    if (demon || elemental)
        s.intellect = o.intellect * 0.3f;
    if (beast) // (3.3.5a's Wild Hunt: "Increases the contribution your pet gets from your Stamina by $s1% and attack
    {          // power by $s2%": TrinityCore issue 6709)
        s.stamina *= 1 + o.wildHuntStamina / 100.0f;
        s.attackPower = o.rangedAttackPower * 0.22f * (1 + o.wildHuntAttack / 100.0f);
    }
    else if (demon)
        s.attackPower = max(0, o.fireDamage, o.shadowDamage) * 0.57f;
    return s;
}

unittest
{
    import std.math : isClose;

    OwnerStats hunter = {classId: 3, stamina: 300, rangedAttackPower: 1000};
    hunter.resistances[0] = 2000;
    const beast = ownerShare(PetType.hunter, hunter);
    assert(isClose(beast.stamina, isWotlk ? 135 : 90) && isClose(beast.armor, 700) && isClose(beast.attackPower, 220)
        && beast.intellect == 0);
    OwnerStats warlock = {classId: 9, intellect: 200, fireDamage: 100, shadowDamage: 500};
    const demon = ownerShare(PetType.summon, warlock);
    assert(isClose(demon.attackPower, 285) && isClose(demon.intellect, 60));
    assert(ownerShare(PetType.guardian, warlock) == OwnerShare.init);
    hunter.wildHuntStamina = 40; // its second rank
    hunter.wildHuntAttack = 30;
    const wild = ownerShare(PetType.hunter, hunter);
    assert(isClose(wild.stamina, isWotlk ? 189 : 126) && isClose(wild.attackPower, 286));
}

/// A `pet_levelstats` row.
struct PetLevelStats
{
    uint health;
    uint mana;
    uint armor;
    uint[5] stats; /// strength, agility, stamina, intellect, spirit
    uint minDamage, maxDamage; /// 3.3.5a: a demon's blow, before its attack power's share (0: none recorded)
}

/// The stats a pet has at a level, without auras (`petStats`), or with them (`withAuras`).
struct PetStats
{
    uint health;
    uint mana;
    uint armor;
    int[6] resistances; /// holy .. arcane
    uint[5] stats;
    int attackPower;
    float minDamage = 0;
    float maxDamage = 0;
    float scale = 0; /// a hunter pet's size by its family and level; 0: its model's own
    float weaponMin = 0, weaponMax = 0; /// its weapon, before its attack power's share
    float apPerStrength = 2, apOffset = -20; /// its attack power by its strength
    float swing = 1; /// how many fourteenths of its attack power a blow has (3.3.5a: its swing's seconds)
}

/**
 * A pet's stats at `level`. A hunter pet's health, armor and stats are `pet_levelstats`' of entry 1,
 * its weapon `attack time * level / 2000` (less a quarter, up to half as much again), its size its
 * family's. A demon's come from its own entry's rows, its weapon from its class's level stats.
 * Without auras, maximum health and power add nothing to the base (their bonuses are
 * for stamina and intellect above it); attack power is `2 * strength - 20` (the imp's `strength - 10`),
 * and a fourteenth of it is added to each end of the weapon.
 */
PetStats petStats(PetType type, const ref CreatureTemplate t, uint level, const(PetLevelStats)* levelStats,
    const(CreatureClassStats)* classStats, float minScale = 0, uint minScaleLevel = 0, float maxScale = 0,
    uint maxScaleLevel = 0)
{
    enum uint imp = 416;
    PetStats s;
    if (levelStats is null)
    {
        // "levelstats missing in DB": weak, so it shows.
        s.health = 1;
        s.mana = type == PetType.summon ? 1 : 0;
        s.armor = type == PetType.summon ? 1 : 0;
        s.stats[] = 1;
        s.minDamage = s.maxDamage = 1;
        return s;
    }
    s.health = levelStats.health;
    s.armor = levelStats.armor;
    s.stats = levelStats.stats;
    float weaponMin = 0, weaponMax = 0;
    if (type == PetType.hunter)
    {
        s.mana = 0;
        const mDmg = (t.meleeBaseAttackTime * level) / 2000;
        weaponMin = mDmg - mDmg / 4.0f;
        weaponMax = (mDmg - mDmg / 4.0f) * 1.5f;
        if (minScale > 0)
        {
            if (level >= maxScaleLevel)
                s.scale = maxScale;
            else if (level <= minScaleLevel)
                s.scale = minScale;
            else
                s.scale = minScale + float(level - minScaleLevel) / maxScaleLevel * (maxScale - minScale);
        }
    }
    else
    {
        s.mana = levelStats.mana;
        if (classStats !is null)
        {
            const minDmg = (classStats.baseDamage * t.damageVariance
                + (classStats.baseMeleeAttackPower / 14) * (t.meleeBaseAttackTime / 1000.0f)) * t.damageMultiplier;
            weaponMin = minDmg;
            weaponMax = minDmg * 1.5f;
        }
        else if (t.minLevel && t.maxLevel)
        {
            const dMin = t.minMeleeDmg / t.minLevel, dMax = t.maxMeleeDmg / t.maxLevel;
            const mDmg = (dMax - (dMax - dMin) / 2) * level;
            weaponMin = mDmg - mDmg / 4;
            weaponMax = (mDmg - mDmg / 4) * 1.5f;
        }
        if (levelStats.maxDamage)
        {
            weaponMin = levelStats.minDamage;
            weaponMax = levelStats.maxDamage;
        }
    }
    static if (isWotlk)
        s.swing = t.meleeBaseAttackTime / 1000.0f;
    if (t.entry == imp)
    {
        s.apPerStrength = 1;
        s.apOffset = -10;
    }
    s.weaponMin = weaponMin;
    s.weaponMax = weaponMax;
    setDamage(s, s.apPerStrength * s.stats[0] + s.apOffset);
    if (s.health < 1)
        s.health = 1;
    return s;
}

/// `s` with a weapon of `low` to `high`.
PetStats armedWith(PetStats s, float low, float high) pure nothrow @nogc @safe
{
    s.weaponMin = low;
    s.weaponMax = high;
    setDamage(s, s.attackPower);
    return s;
}

/// Its attack power `ap`, and a fourteenth of it added to each end of its weapon.
private void setDamage(ref PetStats s, float ap) pure nothrow @nogc @safe
{
    s.attackPower = cast(int) ap;
    s.minDamage = s.weaponMin + ap / 14 * s.swing;
    s.maxDamage = s.weaponMax + ap / 14 * s.swing;
    if (s.minDamage < 0)
        s.minDamage = 0;
    if (s.maxDamage < s.minDamage)
        s.maxDamage = s.minDamage;
}

/**
 * A pet's stats with its auras, as a player's are made of its own (`dmangos.world.character.stats.computeStats`): its stats
 * by `MOD_STAT` and the percentages of them; health by `MOD_INCREASE_HEALTH` and 10 for each point of stamina above
 * its level's, times `MOD_INCREASE_HEALTH_PERCENT` (Endurance Training's, Fel Stamina's); mana by 15 for each point
 * of intellect above and `MOD_INCREASE_ENERGY`, times `MOD_INCREASE_ENERGY_PERCENT` (Fel Intellect's); armor by 2 for
 * each point of agility above and `MOD_RESISTANCE`, times `MOD_BASE_RESISTANCE_PCT` and `MOD_RESISTANCE_PCT` (Thick
 * Hide's: a pet's armor is all base armor); resistances by `MOD_RESISTANCE` (and the strongest exclusive one) times
 * theirs; attack power by its strength and `MOD_ATTACK_POWER`, times `MOD_ATTACK_POWER_PCT`. The points above its
 * level's count as a player's points above 20 do (docs/FORMULAS.md).
 */
PetStats withAuras(A)(const PetStats base, const ref A auras, const OwnerShare share = OwnerShare.init)
{
    import std.math : round;
    import dmangos.world.spells.ids : AuraType;

    PetStats s = base;
    if (auras.list.length == 0 && share == OwnerShare.init)
        return s;
    float[5] stats;
    foreach (int i; 0 .. 5)
    {
        float v = base.stats[i] + auras.totalByMisc(AuraType.modStat, i) + auras.totalByMisc(AuraType.modStat, -1);
        v *= 1 + (auras.totalByMisc(AuraType.modPercentStat, i) + auras.totalByMisc(AuraType.modPercentStat, -1)) / 100.0f;
        v *= auras.multiplier(AuraType.modTotalStatPercentage, (int m) => m == i || m == -1);
        v += i == 0 ? share.strength : i == 2 ? share.stamina : i == 3 ? share.intellect : 0; // (its owner's, after its own percentages)
        if (i == 2)
            v *= 1 + share.staminaPercent / 100.0f;
        stats[i] = v > 0 ? v : 0;
        s.stats[i] = cast(uint) stats[i];
    }
    const health = (base.health + (stats[2] - base.stats[2]) * 10 + auras.total(AuraType.modIncreaseHealth))
        * auras.multiplier(AuraType.modIncreaseHealthPercent);
    s.health = health >= 1 ? cast(uint) round(health) : 1;
    if (base.mana)
    {
        const mana = (base.mana + (stats[3] - base.stats[3]) * 15 + auras.totalByMisc(AuraType.modIncreaseEnergy, 0))
            * auras.multiplier(AuraType.modIncreaseEnergyPercent, (int m) => m == 0);
        s.mana = mana > 0 ? cast(uint) round(mana) : 0;
    }
    float resistance(int school, float baseValue)
    {
        const flat = baseValue + auras.totalByMiscMask(AuraType.modResistance, 1 << school)
            + auras.greatestByMiscMask(AuraType.modResistanceExclusive, 1 << school);
        return flat * auras.multiplier(AuraType.modBaseResistancePct, (int m) => (m & (1 << school)) != 0)
            * auras.multiplier(AuraType.modResistancePct, (int m) => (m & (1 << school)) != 0);
    }
    const armor = resistance(0, base.armor + (stats[1] - base.stats[1]) * 2 + share.armor);
    s.armor = armor > 0 ? cast(uint) round(armor) : 0;
    foreach (int school; 1 .. 7)
        s.resistances[school - 1] = cast(int) round(resistance(school, base.resistances[school - 1])
            + share.resistances[school - 1]);
    setDamage(s, (s.apPerStrength * stats[0] + s.apOffset + share.attackPower + auras.total(AuraType.modAttackPower))
        * auras.multiplier(AuraType.modAttackPowerPct) * (1 + share.attackPercent / 100.0f));
    return s;
}

/**
 * The pet's stats with its auras (`withAuras`) on its fields: health, mana, armor and resistances, stats, attack
 * power and damage. A pet at full health (or mana) stays full as its maximum rises (`full`: it is made full);
 * otherwise it keeps what it has, at most the new maximum.
 */
void showPetStats(C)(C creature, bool full = false)
{
    import dmangos.world.objects.updatefields;

    auto state = creature.petData;
    if (state is null || state.base.health == 0) // (a charmed creature keeps its own)
        return;
    const s = withAuras(state.base, creature.auras, state.ownerShare);
    ref v = creature.values;
    const health = v.health, maxHealth = v.maxHealth;
    v.setMaxHealth(s.health);
    if (full || (health && (health >= maxHealth || health > s.health)))
        v.setHealth(s.health);
    if (state.type != PetType.hunter)
    {
        const mana = v.power(0), maxMana = v.maxPower(0);
        v.setMaxPower(0, s.mana);
        if (full || mana >= maxMana || mana > s.mana)
            v.setPower(0, s.mana);
    }
    v.set!UNIT_FIELD_RESISTANCES(0, s.armor);
    foreach (school; 1 .. 7)
        v.set!UNIT_FIELD_RESISTANCES(school, cast(uint)(s.resistances[school - 1] > 0 ? s.resistances[school - 1] : 0));
    v.set!UNIT_FIELD_STAT0(s.stats[0]);
    v.set!UNIT_FIELD_STAT1(s.stats[1]);
    v.set!UNIT_FIELD_STAT2(s.stats[2]);
    v.set!UNIT_FIELD_STAT3(s.stats[3]);
    v.set!UNIT_FIELD_STAT4(s.stats[4]);
    v.set!UNIT_FIELD_ATTACK_POWER(s.attackPower);
    v.set!UNIT_FIELD_MINDAMAGE(s.minDamage);
    v.set!UNIT_FIELD_MAXDAMAGE(s.maxDamage);
    state.statsShownAt = creature.auras.changes;
}

// ---------------------------------------------------------------------------
// World tables
// ---------------------------------------------------------------------------

/// `pet_levelstats`, `petcreateinfo_spell`, `pet_name_generation`.
struct PetData
{
    PetLevelStats[uint][uint] levelStats; /// by creature entry (1: every hunter pet), then level
    uint[4][uint] createSpells;           /// the spells a new pet of an entry starts with
    uint[10][uint] controlSpells;         /// `creature_def_spells`: a charmed creature's bar (set 0); a totem's 1st
    uint[10][ulong] controlSets;          /// its other sets, by `entry << 8 | set` (the Shivan Assassin's aspects)
    string[][2][uint] nameParts;          /// by entry: first halves, second halves
    /// `spell_pet_auras`: the aura a pet of an entry (0: any) has while its owner has a spell (a talent: Master
    /// Demonologist, Spirit Bond; Soul Link's spell), by the owner's spell, then the entry. CMaNGOS's table, read
    /// only for what the spells' own data does not link: their dummy effects and auras name no aura of the pet's.
    uint[uint][uint] petAuras;

    /// The aura a pet of `entry` has while its owner has `spell`; 0 if none.
    uint petAuraOf(uint spell, uint entry) const
    {
        if (const byEntry = spell in petAuras)
        {
            if (const aura = entry in *byEntry)
                return *aura;
            if (const aura = 0 in *byEntry)
                return *aura;
        }
        return 0;
    }

    /// The stats of entry `entry` at `level`; null if there are none. (3.3.5a: the nearest below, for a creature the
    /// data knows to 70 only.)
    const(PetLevelStats)* statsFor(uint entry, uint level) const
    {
        if (auto byLevel = entry in levelStats)
            for (uint at = level; at; --at)
            {
                if (auto found = at in *byLevel)
                    return found;
                if (!isWotlk)
                    break;
            }
        return null;
    }

    /// A random name for a new pet: a first half and a second, or (none for it) the creature's name.
    string generateName(uint entry, string creatureName) const
    {
        if (auto parts = entry in nameParts)
            if ((*parts)[0].length && (*parts)[1].length)
                return (*parts)[0][uniform(0, $)] ~ (*parts)[1][uniform(0, $)];
        return creatureName;
    }

    /// Reads them from the world database.
    static PetData load(Db)(Db world)
    {
        PetData d;
        foreach (row; world.query!("SELECT creature_def_id, level, health, mana, armor, strength, agility, stamina, "
            ~ "intellect, spirit, min_damage, max_damage FROM pet_level_stats")())
        {
            PetLevelStats s;
            s.health = row.get!uint(2);
            s.mana = row.get!uint(3);
            s.armor = row.get!uint(4);
            foreach (i; 0 .. 5)
                s.stats[i] = row.get!uint(5 + i);
            s.minDamage = row.get!uint(10);
            s.maxDamage = row.get!uint(11);
            d.levelStats.require(row.get!uint(0), null)[row.get!uint(1)] = s;
        }
        foreach (row; world.query!"SELECT creature_def_id, spell_1, spell_2, spell_3, spell_4 FROM pet_create_spell"())
            d.createSpells[row.get!uint(0)] = [row.get!uint(1), row.get!uint(2), row.get!uint(3), row.get!uint(4)];
        foreach (row; world.query!("SELECT creature_def_id, set_id, spell_1, spell_2, spell_3, spell_4, spell_5, "
            ~ "spell_6, spell_7, spell_8, spell_9, spell_10 FROM creature_def_spells WHERE set_id < 256")())
        {
            uint[10] spells;
            foreach (i, ref spell; spells)
                spell = row.get!uint(i + 2);
            if (row.get!uint(1) == 0)
                d.controlSpells[row.get!uint(0)] = spells;
            else
                d.controlSets[ulong(row.get!uint(0)) << 8 | row.get!uint(1)] = spells;
        }
        foreach (row; world.query!"SELECT spell_id, pet_creature_def_id, aura_spell_id FROM spell_pet_aura"())
            d.petAuras.require(row.get!uint(0))[row.get!uint(1)] = row.get!uint(2);
        foreach (row; world.query!"SELECT word, creature_def_id, half FROM pet_name_part"())
            d.nameParts.require(row.get!uint(1))[row.get!uint(2) ? 1 : 0] ~= row.get!string(0);
        return d;
    }
}

// ---------------------------------------------------------------------------
// Packets
// ---------------------------------------------------------------------------

/// A cooldown of a pet's spell, for `SMSG_PET_SPELLS`.
struct PetCooldown
{
    uint spell;
    uint spellMs;
    uint category;
    uint categoryMs;
}

/// One stabled (or the current) pet, for `MSG_LIST_STABLED_PETS`.
struct StableEntry
{
    uint number;
    uint entry;
    uint level;
    string name;
    uint loyalty;
    ubyte slot; /// 1: the current pet; 2, 3: the stable slots; 3 also: a dismissed pet
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

unittest
{
    auto bar = ActionBar.initial();
    // attack, follow, stay as commands; aggressive, defensive, passive as reactions.
    assert(bar.buttons[0] == actionButton(CommandState.attack, ActiveState.command));
    assert(bar.buttons[2] == actionButton(CommandState.stay, ActiveState.command));
    assert(bar.buttons[7] == actionButton(ReactState.aggressive, ActiveState.reaction));
    assert(bar.buttons[9] == actionButton(ReactState.passive, ActiveState.reaction));
    assert(bar.addSpell(3110, ActiveState.enabled) && buttonAction(bar.buttons[3]) == 3110);
    assert(bar.addSpell(7799, ActiveState.enabled, 3110) && buttonAction(bar.buttons[3]) == 7799, "a higher rank takes its place");
    bar.setAutocast(7799, false);
    assert(buttonType(bar.buttons[3]) == ActiveState.disabled);
    const saved = bar.toString();
    assert(ActionBar.parse(saved) == bar && ActionBar.parse("1 2 3") == ActionBar.initial());
    assert(saved[0 .. 4] == "7 2 ");
}

unittest
{
    CreatureTemplate wolf;
    wolf.entry = 299;
    wolf.meleeBaseAttackTime = 2000;
    auto stats = PetLevelStats(198, 1, 518, [31, 26, 30, 22, 23]);
    const s = petStats(PetType.hunter, wolf, 10, &stats, null, 0.5f, 1, 1.0f, 60);
    assert(s.health == 198 && s.mana == 0 && s.armor == 518);
    // weapon: 10 * 2000 / 2000 = 10, so 7.5 to 11.25; attack power 2 * 31 - 20 = 42, a fourteenth of it added.
    assert(s.attackPower == 42 && s.minDamage == 7.5f + 3 && s.maxDamage == 11.25f + 3);
    assert(s.scale > 0.5f && s.scale < 1);
    CreatureTemplate imp;
    imp.entry = 416;
    imp.meleeBaseAttackTime = 2000;
    imp.damageMultiplier = 1;
    auto impStats = PetLevelStats(140, 48, 20, [20, 5, 20, 24, 23]);
    auto cls = CreatureClassStats(0, 0, 2.0f, 14.0f);
    const i = petStats(PetType.summon, imp, 1, &impStats, &cls);
    assert(i.health == 140 && i.mana == 48 && i.attackPower == 10);
    assert(i.minDamage == 2 + 2 + 10 / 14.0f && i.scale == 0);
    assert(petStats(PetType.hunter, wolf, 10, null, null).health == 1, "no stats: weak");
}

unittest
{
    auto p = new PetState;
    p.number = 5;
    p.type = PetType.hunter;
    p.owner = 7;
    p.name = "Wolf";
    p.bar = ActionBar.initial();
    p.learn(17253, false, true);
    p.learn(4187, true, false);
    assert(p.knows(17253) && buttonAction(p.bar.buttons[3]) == 17253 && buttonAction(p.bar.buttons[4]) == 0);
    const r = p.record(299, 903, 10, 0, ReactState.defensive, 100, 0, PetSlot.current, 1000);
    assert(r.id == 5 && r.owner == 7 && r.level == 10 && r.spells.length == 2 && r.reactState == ReactState.defensive);
    auto back = PetState.from(r, 7);
    assert(back.bar == p.bar && back.name == "Wolf" && back.spells == p.spells);
    import dmangos.protocol.pet : petNameQueryResponse, petSpellsPacket;

    assert(petNameQueryResponse(5, null, 0).body_ == [5, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
    const spells = petSpellsPacket(0x1234, ReactState.defensive, CommandState.follow, p.bar, p.spells, null).body_;
    assert(spells.length == 8 + 4 + 4 + 40 + 1 + 8 + 1);
    PetData d;
    d.nameParts[416] = [["Aba"], ["zim"]];
    assert(d.generateName(416, "Imp") == "Abazim" && d.generateName(417, "Felhunter") == "Felhunter");
    d.petAuras[23785] = [416: 23759, 417: 23762];
    d.petAuras[19028] = [0: 25228];
    assert(d.petAuraOf(23785, 417) == 23762 && d.petAuraOf(23785, 1860) == 0 && d.petAuraOf(19028, 1860) == 25228);
}

/// A pet's stats with its auras: 15% more health (Fel Stamina's share of 18735), 30% more armor, 5 more stamina.
unittest
{
    import dmangos.world.spells.auras : AuraSet, makeAura;
    import dmangos.world.objects : UpdateValues;
    import dmangos.world.spells.ids : AuraType, SpellEffect;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.objects.updatefields : TypeId;

    PetStats base;
    base.health = 1000;
    base.mana = 500;
    base.armor = 200;
    base.stats = [20, 20, 30, 40, 10];
    base.apPerStrength = 2;
    base.apOffset = -20;
    SpellInfo health, armor, stamina;
    health.id = 1;
    health.effect[0] = SpellEffect.applyAura;
    health.casting.applyAuraName[0] = AuraType.modIncreaseHealthPercent;
    armor.id = 2;
    armor.effect[0] = SpellEffect.applyAura;
    armor.casting.applyAuraName[0] = AuraType.modResistancePct;
    armor.miscValue[0] = 1;
    stamina.id = 3;
    stamina.effect[0] = SpellEffect.applyAura;
    stamina.casting.applyAuraName[0] = AuraType.modStat;
    stamina.miscValue[0] = 2;
    auto values = UpdateValues(TypeId.unit);
    AuraSet auras;
    bool isNew;
    assert(withAuras(base, auras).health == 1000, "nothing without auras");
    auras.apply(makeAura(&health, 1, 60, -1, Yes.positive, [15, 0, 0]), values, isNew);
    auras.apply(makeAura(&armor, 1, 60, -1, Yes.positive, [30, 0, 0]), values, isNew);
    auras.apply(makeAura(&stamina, 1, 60, -1, Yes.positive, [5, 0, 0]), values, isNew);
    const s = withAuras(base, auras);
    assert(s.health == cast(uint)((1000 + 5 * 10) * 1.15f + 0.5f) && s.armor == 260 && s.stats[2] == 35 && s.mana == 500);
}
