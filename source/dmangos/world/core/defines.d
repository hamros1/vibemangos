/**
 * Game constants shared by the world server's modules: classes, powers,
 * stats, item classes and inventory types, inventory positions, action
 * buttons and unit flags.
 *
 * Values with a fixed set of members are enums, so a class can't be passed
 * where a power type is expected. Inventory positions stay plain `ubyte`
 * constants: they are arithmetic (ranges of slots), not choices.
 */
module dmangos.world.core.defines;

import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.opcodes : Language;

/// The player classes (`ChrClasses.dbc` ids).
enum PlayerClass : ubyte
{
    warrior = 1,
    paladin = 2,
    hunter = 3,
    rogue = 4,
    priest = 5,
    shaman = 7,
    mage = 8,
    warlock = 9,
    druid = 11,
}

/// 3.3.5a's Death Knight (class 6; not a `PlayerClass`, whose final switches are the older classes'), and the level it
/// starts at (patch 3.0.2).
enum ubyte deathKnight = 6;
/// ditto
enum uint deathKnightLevel = 55;

/// The power types, also the index of a power in `UNIT_FIELD_POWER1..5`.
enum Power : ubyte
{
    mana,
    rage,
    focus,
    energy,
    happiness,
}

/// Number of powers.
enum maxPowers = Power.max + 1;

/// 3.3.5a's Death Knight's runic power (its `UNIT_FIELD_POWER7`, 0 to 1000: tenths), past the powers every version has.
enum ubyte runicPower = 6;

/// Whether a spell's power type is one a player has: one of `Power`, or 3.3.5a's runic power.
bool knownPower(uint type) pure nothrow @nogc @safe
{
    return type < maxPowers || (isWotlk && type == runicPower);
}

/// The primary stats, also the index of a stat in `UNIT_FIELD_STAT0..4`.
enum Stat : ubyte
{
    strength,
    agility,
    stamina,
    intellect,
    spirit,
}

/// Item classes (`item_template.class`).
enum ItemClass : uint
{
    consumable = 0,
    container = 1,
    weapon = 2,
    armor = 4,
    reagent = 5,
    projectile = 6,
    tradeGoods = 7,
    recipe = 9,
    quiver = 11,
    quest = 12,
    key = 13,
    misc = 15,
}

/// Skill categories (`SkillLine.dbc`'s category)
enum SkillCategory : int
{
    attributes = 5,
    weapon = 6,
    classSkill = 7,
    armor = 8,
    secondary = 9,
    languages = 10,
    profession = 11,
}

/// Where an item is worn (`item_template.InventoryType`).
enum InventoryType : ubyte
{
    nonEquip = 0, head, neck, shoulders, body, chest, waist, legs, feet, wrists, hands, finger, trinket, weapon,
    shield, ranged, cloak, twoHandWeapon, bag, tabard, robe, weaponMainhand, weaponOffhand, holdable, ammo, thrown,
    rangedRight, quiver, relic,
}

/// Number of explored-zone bit fields (`PLAYER_EXPLORED_ZONES_1` on).
/// (3.3.5a uses all 128: its highest area bit is 3617, AreaTable.dbc.)
enum exploredZonesSize = isWotlk ? 128 : 64;

/// The rest state, kept in the top byte of `playerBytes2`.
enum RestState : ubyte
{
    rested = 0x01,
    normal = 0x02,
}

// Inventory positions: equipment, bags, backpack, bank, buyback and keyring slots.

enum ubyte inventorySlotBag0 = 255;  /// the player itself as a bag: equipment, backpack, bank
enum ubyte nullBag = 0;              /// no bag
enum ubyte nullSlot = 255;           /// no slot

enum : ubyte
{
    equipmentSlotHead = 0, equipmentSlotNeck, equipmentSlotShoulders, equipmentSlotBody, equipmentSlotChest,
    equipmentSlotWaist, equipmentSlotLegs, equipmentSlotFeet, equipmentSlotWrists, equipmentSlotHands,
    equipmentSlotFinger1, equipmentSlotFinger2, equipmentSlotTrinket1, equipmentSlotTrinket2, equipmentSlotBack,
    equipmentSlotMainhand, equipmentSlotOffhand, equipmentSlotRanged, equipmentSlotTabard,
    equipmentSlotEnd, /// 19
}

enum ubyte inventorySlotBagStart = 19, inventorySlotBagEnd = 23;   ///
enum ubyte inventorySlotItemStart = 23, inventorySlotItemEnd = 39; ///
// 2.4.3: a bank of 28 and 7 bags, so buyback and the keyring (32) move (CMaNGOS-tbc `PlayerState.h`).
enum ubyte bankSlotItemStart = 39, bankSlotItemEnd = isTbc ? 67 : 63;                       ///
enum ubyte bankBagSlotStart = bankSlotItemEnd, bankBagSlotEnd = isTbc ? 74 : 69;            ///
enum ubyte buybackSlotStart = bankBagSlotEnd, buybackSlotEnd = buybackSlotStart + 12;       ///
enum ubyte keyringSlotStart = buybackSlotEnd, keyringSlotEnd = isTbc ? 118 : 97;            ///
/// 3.3.5a: 32 currency token slots after the keyring (TrinityCore 3.3.5 `CURRENCYTOKEN_SLOT_START`; the client's
/// `PLAYER_FIELD_CURRENCYTOKEN_SLOT_1` follows the keyring's fields). None before.
enum ubyte currencyTokenSlotStart = keyringSlotEnd,
    currencyTokenSlotEnd = isWotlk ? 150 : keyringSlotEnd;
/// Bag 0's carried positions past the backpack: the keyring, then the currency tokens.
enum ubyte carriedSlotEnd = currencyTokenSlotEnd;
enum playerSlots = currencyTokenSlotEnd;                            /// positions of bag 0 creation uses

/// Words of a character's flight-path mask, a bit a node (2.4.3: 16, CMaNGOS-tbc `TaxiMaskSize`).
enum taxiMaskSize = isTbc ? 16 : 8;

/// Number of action bar buttons: 120 in 1.12, 132 in 2.4.3 (CMaNGOS-tbc `MAX_ACTION_BUTTONS`).
enum maxActionButtons = isWotlk ? 144 : isTbc ? 132 : 120;

/// What an action button holds: a spell, a macro or an item.
enum ActionButtonType : ubyte
{
    spell = 0x00,
    macro_ = 0x40,
    item = 0x80,
}

/// Unit flags (`UNIT_FIELD_FLAGS`).
enum UnitFlags : uint
{
    spawning = 0x00000002,         /// not attackable
    playerControlled = 0x00000008, /// players and what they control
    notAttackable1 = 0x00000080,
    immuneToPlayer = 0x00000100,
    immuneToNpc = 0x00000200,
    looting = 0x00000400,          /// its loot window is open
    pvp = 0x00001000,
    silenced = 0x00002000,         /// no spells of `SPELL_PREVENTION_TYPE_SILENCE`
    swimming = 0x00008000,         /// swims (a creature of the water, in it)
    untargetable = 0x00010000,
    pacified = 0x00020000,
    stunned = 0x00040000,
    inCombat = 0x00080000,
    taxiFlight = 0x00100000,
    disarmed = 0x00200000,
    confused = 0x00400000,         /// disoriented: Polymorph, Blind, Scatter Shot
    fleeing = 0x00800000,          /// running in fear
    uninteractible = 0x02000000,
    aurasVisible = 0x08000000,     /// reveal buffs to the classic client (Detect Magic)
    skinnable = 0x04000000,        /// a creature with a skin to take; a player dead in a battleground: its insignia
}

/// The skill of each language (2.4.3's Draenei too: its `Languages.dbc`).
package(dmangos.world) immutable uint[Language] languageSkills;

shared static this()
{
    uint[Language] skills = [
    Language.LANG_COMMON: 98u, Language.LANG_ORCISH: 109u, Language.LANG_DARNASSIAN: 113u,
    Language.LANG_TAURAHE: 115u, Language.LANG_DWARVISH: 111u, Language.LANG_DEMONIC: 139u,
    Language.LANG_TITAN: 140u, Language.LANG_THALASSIAN: 137u, Language.LANG_DRACONIC: 138u,
    Language.LANG_KALIMAG: 141u, Language.LANG_GNOMISH: 313u, Language.LANG_TROLL: 315u,
    Language.LANG_GUTTERSPEAK: 673u,
    ];
    static if (isTbc)
        skills[Language.LANG_DRAENEI] = 759;
    languageSkills = cast(immutable) skills;
}
