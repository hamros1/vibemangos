/**
 * The client's DBC tables the world server needs, plus the indexes built
 * from them (by area, skill, spell, talent, channel, ...).
 *
 * Every record struct follows its 1.12 DBC file's layout, field for field,
 * with a format string; `DbcStore` verifies the pair at compile time. The
 * files are read from `<data_dir>/dbc/`.
 *
 * Indexes are built by iterating the stores in ascending id order, so the
 * order of entries under one key (which decides "first match" lookups) is
 * the order of ids.
 */
module dmangos.world.data.clientdata;

import dmangos.world.social.auctionhouse : AuctionHouseEntry, auctionHouseFormat;
import std.algorithm.sorting : sort;
import std.path : buildPath;

import dmangos.dbc;
import dmangos.log;
import dmangos.clientversion : byVersion, ClientVersion, clientVersion, isTbc, isWotlk;
import dmangos.rules : rules;
import dmangos.protocol.cinematicpositions : CinematicPositions;

/// Bitmask of the playable races and classes (`rules.playableRaces`, `rules.playableClasses`).
enum uint playableRaceMask = rules.playableRaces, playableClassMask = rules.playableClasses;

/// The mask bit of a race or class: `1 << (value - 1)`; 0 for 0.
uint maskOf(uint raceOrClass) pure nothrow @nogc @safe
{
    return raceOrClass ? 1u << (raceOrClass - 1) : 0;
}

/// What part of a character a `CharSections.dbc` record textures.
enum CharSectionType : uint
{
    skin = 0,
    face = 1,
    facialHair = 2,
    hair = 3,
    underwear = 4,
}

/// A `CharSections.dbc` flag: the section may not be chosen (1.12, 2.4.3); 3.3.5a's same bit says the opposite, that
/// a player may choose it (`sectionAvailable`).
enum uint sectionFlagUnavailable = 0x01;

/// Whether a player may choose a section with `flags`, in this build's client.
bool sectionAvailable(uint flags) pure nothrow @nogc @safe
{
    static if (isWotlk)
        return (flags & 0x01) != 0;
    else
        return !(flags & sectionFlagUnavailable);
}

/// A `SkillRaceClassInfo.dbc` flag: the skill's value is always its maximum.
enum uint skillFlagMaximized = 0x010;

/// Steps in a `SkillTiers.dbc` record.
enum maxSkillStep = 16;

// ---------------------------------------------------------------------------
// Records with their formats
// ---------------------------------------------------------------------------

///
struct CharSectionsEntry
{
    uint race;
    uint gender;
    uint baseSection;
    // (3.3.5a's file has the flags before the variation and the colour: the client's `CharSectionsRec`)
    static if (isWotlk)
        uint flags;
    uint variationIndex;
    uint colorIndex;
    static if (!isWotlk)
        uint flags;
}

enum charSectionsFormat = byVersion!("diiiiixxxi", "diiiiixxxi", "diiixxxiii"); ///

///
struct CharacterFacialHairStylesEntry
{
    uint raceId;
    uint sexId;
    uint variationId;
}

enum characterFacialHairStylesFormat = byVersion!("iiixxxxxx", "iiixxxxxxxx", "iiixxxxx"); ///

///
struct ChrClassesEntry
{
    uint classId;
    uint powerType;
    string[8] name;
    uint spellFamily;
    static if (isWotlk)
        uint cinematicSequence; /// 3.3.5a's: the class's own intro, played in place of the race's (the Death Knight's 165)
}

enum chrClassesFormat = byVersion!(
    "nxxixssssssssxxix",
    "nxixssssssssxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxix",
    "nxixssssssssxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxixix"); ///

///
struct ChrRacesEntry
{
    uint raceId;
    uint factionId;
    uint maleDisplayId;
    uint femaleDisplayId;
    uint teamId;            /// 7 = Alliance, 1 = Horde
    uint startingTaxiMask;
    uint cinematicSequence;
    string[8] name;
}

/// (3.3.5a's: no mount scale; its alliance column after the cinematic)
enum chrRacesFormat = byVersion!(
    "nxixiixxixxxxxixissssssssxxxx",
    "nxixiixxixxxxzissssssssxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx",
    "nxixiixixxxxzixssssssssxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"); ///

/// A `QuestXP.dbc` record (3.3.5a): a quest level's experience, by difficulty.
struct QuestXpEntry
{
    uint level;
    uint[10] byDifficulty;
}

/// A `CreatureDisplayInfo.dbc` record.
struct CreatureDisplayInfoEntry
{
    uint id;
    uint modelId;
    uint extendedDisplayInfoId;
    float scale = 0;
}

enum creatureDisplayInfoFormat = byVersion!("nixifxxxxxxx", "nixifxxxxxxxxx", "nixifxxxxxxxxxxx"); ///

/// A `CreatureModelData.dbc` record.
struct CreatureModelDataEntry
{
    uint id;
    uint flags;
    string model;       /// its file
    float scale = 0;
    float collisionWidth = 0;
    float collisionHeight = 0;
}

enum creatureModelDataFormat = byVersion!(
    "nisxfxxxxxxxxxff",
    "nisxfxxxxxxxxxffxxxxxxxx",
    "nisxfxxxxxxxxxffxxxxxxxxxxxx"); ///

/// `EmotesText.dbc`: what a text emote (/wave) animates.
struct EmotesTextEntry
{
    uint id;
    uint emote; /// `Emotes.dbc` id; 0 for none
    uint[16] text; /// `EmotesTextData.dbc` IDs by viewer, target and sender gender
}

enum emotesTextFormat = "nxi" ~ "iiiiiiiiiiiiiiii"; ///

struct EmotesTextDataEntry
{
    uint id;
    string[8] locales;

    @property string text() const
    {
        foreach (localized; locales)
            if (localized.length)
                return localized;
        return null;
    }
}

enum emotesTextDataFormat = byVersion!("nssssssssx", "nssssssssxxxxxxxxx", "nssssssssxxxxxxxxx");

/// An `Emotes.dbc` record.
struct EmotesEntry
{
    uint id;
    uint flags;
    uint emoteType; /// 0 a one-shot animation; 1 and 2 a state that lasts (dancing)
    uint standState;
}

enum emotesFormat = byVersion!("nxxiiix", "nxxiiix", "nxxiiix"); ///

/// Number of item slots in a starting outfit.
enum maxOutfitItems = byVersion!(12, 12, 24); /// (3.3.5a's outfits have 24)

/**
 * In the 1.12 file, race, class, gender and outfit are four one-byte fields.
 * They are read as four bytes here, so the layout is exact, and
 * `raceClassGender` packs them into the one 32-bit key lookups compare.
 */
struct CharStartOutfitEntry
{
    ubyte race;
    ubyte classId;
    ubyte gender;
    ubyte outfit;
    int[maxOutfitItems] itemId;

    /// The four bytes as one key: race | class << 8 | gender << 16 | outfit << 24.
    @property uint raceClassGender() const pure nothrow @nogc @safe
    {
        return race | classId << 8 | gender << 16 | outfit << 24;
    }
}

enum charStartOutfitFormat = isWotlk ? "dbbbbiiiiiiiiiiiiiiiiiiiiiiiixxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx" // 3.3.5a: 77 fields, 296 bytes
    : "dbbbbiiiiiiiiiiiixxxxxxxxxxxxxxxxxxxxxxxx"; /// 41 fields, 152 bytes

///
struct FactionEntry
{
    uint id;
    int reputationListId;
    uint[4] baseRepRaceMask;
    uint[4] baseRepClassMask;
    int[4] baseRepValue;
    uint[4] reputationFlags;
    uint team;
    string[8] name;

    /// Whether the faction appears in the reputation list.
    bool hasReputation() const pure nothrow @nogc @safe
    {
        return reputationListId >= 0;
    }

    /// Index of the base reputation entry that applies to a race and class, or -1.
    int indexFitTo(uint raceMask, uint classMask) const pure nothrow @nogc @safe
    {
        foreach (i; 0 .. 4)
            if ((baseRepRaceMask[i] == 0 || (baseRepRaceMask[i] & raceMask))
                && (baseRepClassMask[i] == 0 || (baseRepClassMask[i] & classMask)))
                return i;
        return -1;
    }
}

enum factionFormat = byVersion!(
    "niiiiiiiiiiiiiiiiiissssssssxxxxxxxxxx",
    "niiiiiiiiiiiiiiiiiixxxxssssssssxxxxxxxxxxxxxxxxxxxxxx",
    "niiiiiiiiiiiiiiiiiixxxxssssssssxxxxxxxxxxxxxxxxxxxxxxxxxx"); ///

/// `Lock.dbc`: what opens a lock, case by case (a key item, or a lock type and its skill).
struct LockEntry
{
    uint id;
    uint[8] type;   /// the key's kind: 1 an item, 2 a skill
    uint[8] index;  /// the item, or the lock type
    uint[8] skill;  /// the skill needed
}

enum lockFormat = "niiiiiiiiiiiiiiiiiiiiiiiixxxxxxxx"; ///

/// `MailTemplate.dbc`: the letters the client knows the subject and text of, by id.
struct MailTemplateEntry
{
    uint id;
}

enum mailTemplateFormat = byVersion!("nxxxxxxxxx", "nxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx", "nxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"); ///

/// `ItemRandomProperties.dbc`: a random property, and the enchantments it gives (up to three).
struct ItemRandomPropertiesEntry
{
    uint id;
    uint[3] enchantments;
}

/// 2.4.3's `ItemRandomSuffix.dbc`: a suffix's three enchantments and the percents of the item's factor they are.
struct ItemRandomSuffixEntry
{
    uint id;
    uint[3] enchantments;
    uint[3] percents;
}

/// ditto
enum itemRandomSuffixFormat = isWotlk ? "nxxxxxxxxxxxxxxxxxxiiixxiiixx" // (3.3.5a: five of each)
    : "nxxxxxxxxxxxxxxxxxxiiiiii";

/// 3.3.5a's `Item.dbc`: every item's kind and look, whether the server has the item or not. A creature's weapon may
/// be only here: the client draws it from this file.
struct ItemDbcEntry
{
    uint id;
    uint itemClass;
    uint subClass;
    uint material;
    uint display;
    uint inventoryType;
    uint sheath;
}

/// ditto (the id, class, subclass, sound class, material, display, inventory type, sheath)
enum itemDbcFormat = "niixiiii";

/// 2.4.3's `CharTitles.dbc`: a title, and its bit in the known titles.
struct CharTitlesEntry
{
    uint id;
    string[8] name;  /// "Private %s": the player's name in its place (the first eight locales)
    uint bitIndex;
}

/// ditto (the id, a condition, the names and their flags, the female names and theirs, the bit)
enum charTitlesFormat = "nxssssssssxxxxxxxxxxxxxxxxxxxxxxxxxxi";

/// 2.4.3's `TotemCategory.dbc`: a kind of tool. An item of a kind does for a spell's kind of the same type when its
/// mask holds all of that kind's bits: a Runed Arcanite Rod (0x1F) for a Runed Copper Rod (0x1).
struct TotemCategoryEntry
{
    uint id;
    uint type;
    uint mask;
}

/// ditto (the id, the name and its flags, the type, the mask)
enum totemCategoryFormat = "nxxxxxxxxxxxxxxxxxii";

/// 3.3.5a's `BattlemasterList.dbc`: the levels a battleground or arena takes.
struct BattlemasterListEntry
{
    uint id;
    uint maxGroupSize; /// the most a group may queue as (the Random Battleground's 5)
    uint minLevel;
    uint maxLevel;
}

/// ditto (the id, the maps, the type, the name and its flags…, the group size, a world state, then the levels)
enum battlemasterListFormat = "n" ~ "xxxxxxxxxxxxxxxxxxxxxxxxxxx" ~ "ixii";

/// 3.3.5a's `ItemLimitCategory.dbc`: how many items of one category a character may have (mode 0) or wear (1).
struct ItemLimitCategoryEntry
{
    uint id;
    uint quantity, mode;
}

enum itemLimitCategoryFormat = "n" ~ "xxxxxxxxxxxxxxxxx" ~ "ii"; ///

/// 3.3.5a's `SpellRuneCost.dbc`: the runes a Death Knight's spell costs (blood, unholy, frost) and the runic power
/// it gives (tenths: 100 is 10).
struct SpellRuneCostEntry
{
    uint id;
    uint[3] runes;
    uint runicPowerGain;
}

enum spellRuneCostFormat = "niiii"; ///

/// 3.3.5a's `OverrideSpellData.dbc`: the temporary spells on an override action bar and its input flags.
struct OverrideSpellEntry
{
    uint id;
    uint[10] spells;
    uint flags;
}

/// A 3.3.5a cinematic that the server may ask the client to play.
struct MovieEntry
{
    uint id; /// Movie.dbc, 3.3.5a.
}

/// 3.3.5a's `Vehicle.dbc`: a vehicle's seats (`VehicleSeat.dbc`, 0: none), its turning, and the powers its bar shows
/// (the client's `VehicleRec`, baaronz/decomp).
struct VehicleEntry
{
    uint id;
    uint flags;
    float turnSpeed, pitchSpeed, pitchMin, pitchMax;
    uint[8] seats;
    uint[3] powerDisplays;
}

enum vehicleFormat = "niffffiiiiiiii" ~ "xxxxxxxxxxxxxxxxxxxxxxx" ~ "iii"; ///

/// 3.3.5a's `VehicleSeat.dbc`: a seat, its flags (who drives, who may leave) and where on its vehicle it is (the
/// client's `VehicleSeatRec`).
struct VehicleSeatEntry
{
    uint id;
    uint flags;
    float[3] offset;  /// its attachment's offset
    uint flagsB;
}

enum vehicleSeatFormat = "nixfff" ~ "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx" ~ "i" ~ "xxxxxxxxxxxx"; ///

/// 3.3.5a's `DestructibleModelData.dbc`: the models a destructible building shows damaged, destroyed and being
/// rebuilt (0: its own); its intact one is its template's.
struct DestructibleModelEntry
{
    uint id;
    uint damagedDisplay, destroyedDisplay, rebuildingDisplay;
}

enum destructibleModelFormat = "nxxixxxixxxixxxxxxx"; ///

/// `WorldMapOverlay.dbc` (1.12's the same): a piece of the world map, and the areas whose exploring shows it (0: none).
struct WorldMapOverlayEntry
{
    uint id;
    uint[4] areas;
}

enum worldMapOverlayFormat = "nxiiii" ~ "xxxxxxxxxxx"; ///

/// 3.3.5a's `SpellDifficulty.dbc`: one spell's ids by the copy's difficulty (10 or 5 normal, 25 normal or 5 heroic,
/// 10 heroic, 25 heroic; 0 where it has none).
struct SpellDifficultyEntry
{
    uint id;
    uint[4] spells;
}

enum spellDifficultyFormat = "niiii"; ///

/// 3.3.5a's `ScalingStatDistribution.dbc`: an heirloom's stats (-1: none) and their shares (of 10,000), to a level.
struct ScalingStatDistributionEntry
{
    uint id;
    int[10] stats;
    uint[10] shares;
    uint maxLevel;
}

enum scalingStatDistributionFormat = "n" ~ "iiiiiiiiii" ~ "iiiiiiiiii" ~ "i"; ///

/// 3.3.5a's `ScalingStatValues.dbc`, by level: the budgets, armor, damage per second and spell power an heirloom's
/// `ScalingStatValue` mask picks from (TrinityCore 3.3.5's `ScalingStatValuesEntry` names them).
struct ScalingStatValuesEntry
{
    uint id;
    uint level;
    uint[4] budget;        /// shoulder, trinket, one-handed weapon, ranged
    uint[4] shoulderArmor; /// cloth, leather, mail, plate
    uint[6] dps;           /// weapon one- and two-handed, caster's one- and two-handed, ranged, wand
    uint spellPower;
    uint primaryBudget;
    uint tertiaryBudget;
    uint cloakArmor;       /// cloth
    uint[4] chestArmor;    /// cloth, leather, mail, plate
}

enum scalingStatValuesFormat = "n" ~ "i" ~ "iiii" ~ "iiii" ~ "iiiiii" ~ "iii" ~ "i" ~ "iiii"; ///

/// 3.3.5a's `CurrencyTypes.dbc`: a currency's item, its category, and its bit in `PLAYER_FIELD_KNOWN_CURRENCIES` (from
/// 1; the client's `CGCurrencyTypes::BuildDisplayList` lists the currencies whose bits are set).
struct CurrencyTypeEntry
{
    uint id;
    uint itemId;
    uint categoryId;
    uint bitIndex;
}

enum currencyTypeFormat = "niii"; ///

/// 3.3.5a's `Achievement.dbc` (the client's `AchievementRec`, baaronz/decomp): its side (-1 both, 0 Horde, 1
/// Alliance), map (-1 any), the one it supersedes, points, flags, the criteria needed (0: all), and the achievement whose
/// criteria it counts (0: its own).
struct AchievementEntry
{
    uint id;
    int faction;
    int mapId;
    uint supersedes;
    uint category;
    uint points;
    uint flags;
    uint minimumCriteria;
    uint sharesCriteria;
}

enum achievementFormat = "niii" ~ "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx" ~ "iixix" ~ "xxxxxxxxxxxxxxxxx" ~ "ii"; ///

/// 3.3.5a's `Achievement_Category.dbc`: a category of achievements, and the one it is under (-1: none).
struct AchievementCategoryEntry
{
    uint id;
    int parent;
}

enum achievementCategoryFormat = "ni" ~ "xxxxxxxxxxxxxxxxx" ~ "x"; ///

/// 3.3.5a's `Achievement_Criteria.dbc` (`Achievement_CriteriaRec`): its achievement, type, asset and quantity, the
/// events that start or fail it, its flags and timer.
struct AchievementCriteriaEntry
{
    uint id;
    uint achievement;
    uint type;
    uint asset;
    uint quantity;
    uint startEvent;
    uint startAsset;
    uint failEvent;
    uint failAsset;
    uint flags;
    uint timerStartEvent;
    uint timerAsset;
    uint timerTime;
}

enum achievementCriteriaFormat = "niiiiiiii" ~ "xxxxxxxxxxxxxxxxx" ~ "iiiix"; ///

/// 3.3.5a's `BarberShopStyle.dbc`: a barber's style of a race and sex: its kind (0 hair, 2 facial hair, 3 skin
/// colour), its share of the level's price, and the appearance byte it sets (baaronz/decomp `BarberShopStyleRec`).
struct BarberShopStyleEntry
{
    uint id;
    uint type;
    float costModifier;
    uint race, sex, data;
}

enum barberShopStyleFormat = "ni" ~ "xxxxxxxxxxxxxxxxx" ~ "xxxxxxxxxxxxxxxxx" ~ "fiii"; ///

/// 3.3.5a's `MapDifficulty.dbc`: a map's difficulties (a dungeon's 0 normal and 1 heroic; a raid's 0 to 3, 10 and
/// 25 players, normal and heroic), each with its lockout in seconds (0: none) and its players.
struct MapDifficultyEntry
{
    uint id;
    uint mapId;
    uint difficulty;
    uint resetTime;
    uint maxPlayers;
}

enum mapDifficultyFormat = "nii" ~ "xxxxxxxxxxxxxxxxx" ~ "iix"; ///

/// 3.3.5a's `DungeonEncounter.dbc`: an encounter of a map's difficulty, and its bit in a copy's encounters done.
struct DungeonEncounterEntry
{
    uint id;
    uint mapId;
    uint difficulty;
    uint bit;
}

enum dungeonEncounterFormat = "niixi" ~ "xxxxxxxxxxxxxxxxx" ~ "x"; ///

/// 1.12's `LFGDungeons.dbc`: the activities (a dungeon, a raid, a zone, a battleground: `type` 1, 2, 4, 5), their
/// levels and faction (-1 both, 0 Horde, 1 Alliance); the Forever Group Finder board's (`dmangos.world.social.groupfinder`).
struct ClassicLfgEntry
{
    uint id;
    string name;
    uint minLevel, maxLevel, type;
    int faction;
}

enum classicLfgFormat = "nsxxxxxxxxiiii"; ///

/// 3.3.5a's `LFGDungeons.dbc`: what the Dungeon Finder offers (baaronz/decomp `LfgDungeonsRec`): a dungeon of a type (1
/// a dungeon, 2 a raid, 4 a zone, 5 a heroic dungeon, 6 a random dungeon), its levels, map and difficulty (0 normal,
/// 1 heroic), its flags (`lfgListed`, `lfgSeasonal`), its faction (-1 both, 0 Horde, 1 Alliance), expansion and
/// group (`LfgDungeonsRec.m_groupID`).
struct LfgDungeonEntry
{
    uint id;
    uint minLevel, maxLevel, targetLevel;
    int mapId;
    uint difficulty;
    uint flags;
    uint type;
    int faction;
    uint expansion;
    uint group;      /// a random dungeon's dungeons are those of its group, type and difficulty

    /// Its slot, as the client names it: the id and the type (`CGLookingForGroup::UpdateRandomDungeons`).
    uint slot() const pure nothrow @nogc @safe
    {
        return (id & 0xFF_FFFF) | (type << 24);
    }
}

/// `LfgDungeonEntry.flags`: listed in the Dungeon Finder (`CGLookingForGroup::UpdateLFDEntries`).
enum uint lfgListed = 0x2;
/// ditto: a seasonal one, offered only while the server lists it (`IsRandomDungeonUnlocked`)
enum uint lfgSeasonal = 0x4;

enum lfgDungeonFormat = "n" ~ "xxxxxxxxxxxxxxxxx" ~ "iiixxiiiiixixi" ~ "xxxxxxxxxxxxxxxxx"; ///

/// 3.3.5a's `GlyphProperties.dbc`: a glyph's passive spell and its kind (0 major, 1 minor).
struct GlyphPropertiesEntry
{
    uint id;
    uint spellId;
    uint typeFlags;
}

enum glyphPropertiesFormat = "niix"; ///

/// 3.3.5a's `GlyphSlot.dbc`: a glyph socket's kind (as a glyph's) and its place (1 to 6) in the player's fields.
struct GlyphSlotEntry
{
    uint id;
    uint typeFlags;
    uint order;
}

enum glyphSlotFormat = "nii"; ///

/// 3.3.5a's `PvpDifficulty.dbc`: a battleground map's level brackets.
struct PvpDifficultyEntry
{
    uint id;
    uint map;
    uint bracket;
    uint minLevel;
    uint maxLevel;
}

/// ditto
enum pvpDifficultyFormat = "niiiix";

/// 2.4.3's `GemProperties.dbc`: a gem's enchantment and colour (1 meta, 2 red, 4 yellow, 8 blue).
struct GemPropertiesEntry
{
    uint id;
    uint enchantment;
    uint color;
}

/// ditto
enum gemPropertiesFormat = "nixxi";

/// 2.4.3's `ItemExtendedCost.dbc`: what an item costs beside money (honor, arena points, items, a rating).
struct ItemExtendedCostEntry
{
    uint id;
    uint honor, arenaPoints;
    static if (isWotlk)
        uint arenaSlot; /// 3.3.5a: the lowest team slot whose rating counts (0 any, 1 3v3 or 5v5, 2 5v5)
    uint[5] items, counts;
    uint personalRating;
}

/// ditto
enum itemExtendedCostFormat = isWotlk ? "niiiiiiiiiiiiiix" // (3.3.5a: the arena bracket, the purchase group)
    : "niiiiiiiiiiiii";

/// 2.4.3's `RandPropPoints.dbc`: by item level, the points of its epic, rare and uncommon items, five slots each.
struct RandPropPointsEntry
{
    uint itemLevel;
    uint[15] points;
}

/// ditto
enum randPropPointsFormat = "niiiiiiiiiiiiiii";

enum itemRandomPropertiesFormat = byVersion!("nxiiixxxxxxxxxxx", "nxiiixxxxxxxxxxxxxxxxxxx", "nxiiixxxxxxxxxxxxxxxxxxx"); ///

/// `SpellItemEnchantment.dbc`: an enchantment's effects (`dmangos.world.character.enchantments`).
struct SpellItemEnchantmentEntry
{
    uint id;
    uint[3] type;
    uint[3] amount;
    uint[3] arg;     /// the stat type, the resistance's school or the spell
    uint itemVisual;
    uint flags;
    uint condition;  /// 2.4.3's: a meta gem's condition (`SpellItemEnchantmentCondition.dbc`; 1.12: none, 0)
    static if (isWotlk)
        uint requiredSkill, requiredSkillValue, requiredLevel; /// 3.3.5a's: a jewelcrafter's own gems, ring enchants
}

/// (3.3.5a's: charges first; its effects' maximum points; then the source item, its skill and level after the condition)
enum spellItemEnchantmentFormat = byVersion!(
    "niiiiiixxxiiixxxxxxxxxiiz",
    "niiiiiixxxiiixxxxxxxxxxxxxxxxxiixi",
    "nxiiiiiixxxiiixxxxxxxxxxxxxxxxxiixiiii"); ///

/// 2.4.3's `SpellItemEnchantmentCondition.dbc`: what a meta gem asks of the gems worn, up to five rules: the count of
/// gems of `color` (1 meta, 2 red, 3 yellow, 4 blue) less than (2), more than (3) or at least (5) that of
/// `compareColor`, else `value`.
struct EnchantmentConditionEntry
{
    uint id;
    ubyte[5] color;
    ubyte[5] comparator;
    ubyte[5] compareColor;
    uint[5] value;
}

/// ditto
enum enchantmentConditionFormat = "nbbbbbxxxxxbbbbbbbbbbiiiiiXXXXX";

/// `TaxiNodes.dbc`: a flight master's place, and the mounts of its flights (Horde, Alliance).
struct TaxiNodesEntry
{
    uint id;
    uint mapId;
    float x = 0, y = 0, z = 0;
    string[8] name;
    uint[2] mountCreature;
}

enum taxiNodesFormat = byVersion!("nifffssssssssxii", "nifffssssssssxxxxxxxxxii", "nifffssssssssxxxxxxxxxii"); ///

/// `TaxiPath.dbc`: a flight from one node to another, and its price.
struct TaxiPathEntry
{
    uint id;
    uint from;
    uint to;
    uint price;
}

enum taxiPathFormat = "niii"; ///

/// `TaxiPathNode.dbc`: a point of a flight's path.
struct TaxiPathNodeEntry
{
    uint path;
    uint index;
    uint mapId;
    float x = 0, y = 0, z = 0;
    uint actionFlag;
    uint delay;
    static if (isWotlk)
        uint arrivalEvent, departureEvent;
}

enum taxiPathNodeFormat = byVersion!("diiifffii", "diiifffiixx", "diiifffiiii"); ///

/// `TransportAnimation.dbc`: one translation keyframe for a game object template's animation.
struct TransportAnimationEntry
{
    uint id;
    uint transport;
    uint time; /// milliseconds into the loop
    float x = 0, y = 0, z = 0;
}

enum transportAnimationFormat = "niifffx"; ///

/// `FactionTemplate.dbc`: how a unit of a faction stands to others (`dmangos.world.combat.relations`).
struct FactionTemplateEntry
{
    uint id;
    uint faction;
    uint flags;
    uint groupMask;          /// the faction groups this one is in
    uint friendGroupMask;    /// groups it is friendly to
    uint enemyGroupMask;     /// groups it is hostile to
    uint[4] enemyFactions;
    uint[4] friendFactions;
}

enum factionTemplateFormat = byVersion!("niiiiiiiiiiiii", "niiiiiiiiiiiii", "niiiiiiiiiiiii"); ///

/// `WorldSafeLocs.dbc`: a graveyard (or other safe place) where ghosts appear.
struct WorldSafeLocsEntry
{
    uint id;
    uint map;
    float x = 0, y = 0, z = 0;
}

enum worldSafeLocsFormat = byVersion!("nifffxxxxxxxxx", "nifffxxxxxxxxxxxxxxxxx", "nifffxxxxxxxxxxxxxxxxx"); ///

/// `SpellCastTimes.dbc`: a cast time, in milliseconds.
struct SpellCastTimesEntry
{
    uint id;
    int castTime;
    int perLevel;
    int minimum;
}

enum spellCastTimesFormat = "niii"; ///

/// `SpellDuration.dbc`: how long an aura lasts, in milliseconds (-1: until cancelled).
struct SpellDurationEntry
{
    uint id;
    int duration;
    int perLevel;
    int maximum;
}

enum spellDurationFormat = "niii"; ///

/// A `SpellShapeshiftForm.dbc` record: whether a form acts as a shapeshift for spells.
struct SpellShapeshiftFormEntry
{
    uint id;
    uint flags; /// `flags1`: 1 = a stance (battle, Shadowform, Stealth, Moonkin): spells are cast as unshifted
    int creatureType; /// the creature type its wearer is (1, a beast: Cat, Bear, Travel Form, Ghost Wolf); 0 or -1 none
}

enum spellShapeshiftFormFormat = byVersion!("nxxxxxxxxxxiix", "nxxxxxxxxxxxxxxxxxxiixxxxxxxxxxxxxx", "nxxxxxxxxxxxxxxxxxxiixxxxxxxxxxxxxx"); ///

/// Whether being in `form` (0: none) counts as shapeshifted for spells (CMaNGOS's `GetErrorAtShapeshiftedCast`):
/// Cat, Bear, Travel Form, Ghost Wolf do; the warrior's stances, Shadowform, Stealth and Moonkin Form do not.
bool actsAsShapeshifted(const ClientData client, uint form)
{
    if (form == 0)
        return false;
    const entry = client.spellShapeshiftForms.lookup(form);
    return entry !is null && !(entry.flags & 1);
}

/// A `SpellRange.dbc` record.
struct SpellRangeEntry
{
    uint id;
    float minRange;
    float maxRange;
    uint flags;
}

/// (3.3.5a's: a hostile and a friendly minimum and maximum: the hostile ones)
enum spellRangeFormat = byVersion!(
    "nffixxxxxxxxxxxxxxxxxx",
    "nffixxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx",
    "nfxfxixxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"); ///

/// A `GameObjectDisplayInfo.dbc` record's bounds (2.4.3's: 1.12's has none): the box around the model, in its own
/// frame, from which the client measures a use (`CGGameObject_C_TypeBase::CheckRange`).
struct GameObjectDisplayEntry
{
    uint id;
    float[3] boxMin;
    float[3] boxMax;
}

enum gameObjectDisplayFormat = byVersion!("nxxxxxxxxxxxffffff", "nxxxxxxxxxxxffffff", "nxxxxxxxxxxxffffffx"); ///

/// A `SpellRadius.dbc` record.
struct SpellRadiusEntry
{
    uint id;
    float radius;
}

enum spellRadiusFormat = "nfxx"; ///

///
struct SkillLineEntry
{
    uint id;
    int categoryId;
    string[8] name;
    uint spellIcon;
}

enum skillLineFormat = byVersion!(
    "nixssssssssxxxxxxxxxxi",
    "nixssssssssxxxxxxxxxxxxxxxxxxxxxxxxxxi",
    "nixssssssssxxxxxxxxxxxxxxxxxxxxxxxxxxixxxxxxxxxxxxxxxxxx"); ///

///
struct SkillLineAbilityEntry
{
    uint id;
    uint skillId;
    uint spellId;
    uint raceMask;
    uint classMask;
    uint reqSkillValue;
    uint forwardSpellId;
    uint learnOnGetSkill;
    uint maxValue;
    uint minValue;
    uint reqTrainPoints;
}

enum skillLineAbilityFormat = isWotlk ? "niiiixxiiiiixxz" // (3.3.5a: no training points)
    : byVersion!("niiiixxiiiiixxi", "niiiixxiiiiixxi", "niiiixxiiiiixxi"); ///

///
struct SkillRaceClassInfoEntry
{
    uint skillId;
    uint raceMask;
    uint classMask;
    uint flags;
    uint reqLevel;
    uint skillTierId;
}

enum skillRaceClassInfoFormat = "diiiiiix"; ///

///
struct SkillTiersEntry
{
    uint id;
    uint[maxSkillStep] skillValue;
    uint[maxSkillStep] maxSkillValue;
}

enum skillTiersFormat = byVersion!("niiiiiiiiiiiiiiiiiiiiiiiiiiiiiiii", "niiiiiiiiiiiiiiiiiiiiiiiiiiiiiiii", "niiiiiiiiiiiiiiiiiiiiiiiiiiiiiiii"); ///

/// Ranks a talent can have.
enum maxTalentRank = 5;

///
struct TalentEntry
{
    uint talentId;
    uint talentTab;
    uint row;
    uint col;
    uint[maxTalentRank] rankId;
    uint dependsOn;
    uint dependsOnRank;
    uint dependsOnSpell;
}

enum talentFormat = isWotlk ? "niiiiiiiixxxxixxixxxixx" // (3.3.5a: and two category masks)
    : byVersion!("niiiiiiiixxxxixxixxxi", "niiiiiiiixxxxixxixxxi", "niiiiiiiixxxxixxixxxi"); ///

/// An item set (`ItemSet.dbc`): its bonus spells and how many of its items each needs.
struct ItemSetEntry
{
    uint id;
    uint[8] spells;            /// `m_setSpellID`
    uint[8] thresholds;        /// `m_setThreshold`: items worn for each spell
    uint requiredSkill;        /// `m_requiredSkill`
    uint requiredSkillValue;   /// `m_requiredSkillRank`
}

enum itemSetFormat = byVersion!("nxxxxxxxxxxxxxxxxxxxxxxxxxxiiiiiiiiiiiiiiiiii", "nxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxiiiiiiiiiiiiiiiiii", "nxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxiiiiiiiiiiiiiiiiii"); ///

///
struct TalentTabEntry
{
    uint tabId;
    uint classMask;
    static if (isWotlk)
        uint petTalentMask; /// the kinds of pets (`CreatureFamilyEntry.petTalentType`) whose tree it is
    uint tabPage;
}

enum talentTabFormat = isWotlk ? "nxxxxxxxxxxxxxxxxxxxiiix" // (3.3.5a: a pet talent category before the order)
    : byVersion!("nxxxxxxxxxxxiix", "nxxxxxxxxxxxxxxxxxxxiix", "nxxxxxxxxxxxxxxxxxxxiix"); ///

/// A test's `TalentTab.dbc` row: tab `id`, the warriors' (class mask 1), in this build's layout.
version (unittest) uint[] tabRow(uint id)
{
    import std.string : indexOf;

    auto row = new uint[](talentTabFormat.length);
    row[0] = id;
    row[talentTabFormat.indexOf('i')] = 1;
    return row;
}

/// A `Map.dbc` record.
struct MapEntry
{
    uint mapId;
    uint mapType;    /// a `MapType`
    string[8] name;
    uint linkedZone;
    uint multimapId;
    int ghostMap = -1;    /// 2.4.3's: where a ghost who died inside is sent (its entrance's map; 1.12: none)
    float ghostX = 0, ghostY = 0; /// ditto
    uint resetTimeRaid;   /// 2.4.3's: a raid's lockout, in seconds (1.12: none, 0)
    uint resetTimeHeroic; /// 2.4.3's: a heroic dungeon's lockout, in seconds (1.12: none, 0)
    uint expansion;  /// 2.4.3's `addon`: 1 for The Burning Crusade's maps (1.12: none, 0)

    /// 2.4.3: whether it has a heroic difficulty (CMaNGOS-tbc `MapEntry::SupportsHeroicMode`).
    @property bool supportsHeroic() const pure nothrow @nogc @safe
    {
        return resetTimeHeroic && !resetTimeRaid;
    }

    /// Whether it is a dungeon: an instance or a raid.
    @property bool isDungeon() const pure nothrow @nogc @safe
    {
        return mapType == MapType.instance || mapType == MapType.raid;
    }

    /// Whether it is a raid.
    @property bool isRaid() const pure nothrow @nogc @safe
    {
        return mapType == MapType.raid;
    }

    /// Whether it is a battleground (or 2.4.3's arena: its copies are made and joined as a battleground's).
    @property bool isBattleground() const pure nothrow @nogc @safe
    {
        return mapType == MapType.battleground || mapType == MapType.arena;
    }
}

/// (3.3.5a's: no multimap column, its reset times in MapDifficulty.dbc)
enum mapFormat = byVersion!(
    "nxixssssssssxxxxxxxixxxxxxxxxxxxxxxxxxixxxzzzzzz",
    "nxixssssssssxxxxxxxxxxxxxxxixxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxixxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxiffiixxi",
    "nxixxssssssssxxxxxxxxxizxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxiffzzxixx"); ///

/// What kind of map a `Map.dbc` record is.
enum MapType : uint
{
    common = 0,
    instance = 1,
    raid = 2,
    battleground = 3,
    arena = 4,        /// 2.4.3's arenas (`MAP_ARENA`): copies made as a battleground's are
}

/// `AreaTable.dbc`: zones and the areas inside them.
struct AreaTableEntry
{
    uint id;
    uint mapId;
    uint zone;        /// the zone an area is part of; 0 for a zone
    uint exploreFlag;
    uint flags;
    int areaLevel;
    string[8] name;
    uint team;
    uint liquidTypeOverride;
}

enum areaTableFormat = isWotlk ? "niiiixxxxxissssssssxxxxxxxxxiixxxxxx" // (3.3.5a: four liquids, the first the override)
    : byVersion!("niiiixxxxxissssssssxixxxi", "niiiixxxxxissssssssxxxxxxxxxiixxxxx", "niiiixxxxxissssssssxxxxxxxxxiixxxxx"); ///

/// `AreaTrigger.dbc`: a sphere (radius) or a box the client reports entering.
struct AreaTriggerEntry
{
    uint id;
    uint mapId;
    float x = 0;
    float y = 0;
    float z = 0;
    float radius = 0;
    float boxX = 0;
    float boxY = 0;
    float boxZ = 0;
    float boxOrientation = 0;

    /// Whether a point on `map` is inside, give or take `delta` yards.
    bool contains(uint map, float px, float py, float pz, float delta) const pure nothrow @nogc @safe
    {
        import std.math : abs, cos, PI, sin;

        if (map != mapId)
            return false;
        if (radius > 0)
            return (px - x) ^^ 2 + (py - y) ^^ 2 + (pz - z) ^^ 2 <= (radius + delta) ^^ 2;
        // A box: turn the point instead of the box, then compare each axis.
        const rotation = 2 * PI - boxOrientation;
        const dx = px - x, dy = py - y;
        const rotatedX = dx * cos(rotation) - dy * sin(rotation);
        const rotatedY = dy * cos(rotation) + dx * sin(rotation);
        return abs(rotatedX) <= boxX / 2 + delta && abs(rotatedY) <= boxY / 2 + delta
            && abs(pz - z) <= boxZ / 2 + delta;
    }
}

enum areaTriggerFormat = byVersion!("niffffffff", "niffffffff", "niffffffff"); ///

/// `ChatChannels.dbc`: the built-in channels (General, Trade, LocalDefense, ...).
struct ChatChannelsEntry
{
    uint channelId;
    uint flags;       /// the channel's flags in the DBC
    string[8] pattern; /// "General - %s"
}

enum chatChannelsFormat = byVersion!("iixssssssssxxxxxxxxxx", "iixssssssssxxxxxxxxxxxxxxxxxxxxxxxxxx", "iixssssssssxxxxxxxxxxxxxxxxxxxxxxxxxx"); ///

///
struct BankBagSlotPricesEntry
{
    uint id;
    uint price;
}

enum bankBagSlotPricesFormat = byVersion!("ni", "ni", "ni"); ///

/// `StableSlotPrices.dbc`: what the stable slot of each number costs.
struct StableSlotPricesEntry
{
    uint id;
    uint price;
}

enum stableSlotPricesFormat = "ni"; ///

/// `CreatureFamily.dbc`: a beast family's size by level, its pets' skill lines (their passive spells), and what its
/// pets eat.
struct CreatureFamilyEntry
{
    uint id;
    float minScale = 0;
    uint minScaleLevel;
    float maxScale = 0;
    uint maxScaleLevel;
    uint[2] skillLines; /// "Pet - Wolf", "Pet - Generic" (0: none)
    uint petFoodMask;
    static if (isWotlk)
        int petTalentType; /// its pets' talent tree: 0 Ferocity, 1 Tenacity, 2 Cunning; -1 none
    string name;
}

enum creatureFamilyFormat = isWotlk ? "nfifiiiiixsxxxxxxxxxxxxxxxxx" // (3.3.5a: the pet talent type and category before the name)
    : byVersion!("nfifiiiisxxxxxxxxx", "nfifiiiisxxxxxxxxxxxxxxxxx", "nfifiiiisxxxxxxxxxxxxxxxxx"); ///

///
struct DurabilityCostsEntry
{
    uint itemLevel;
    uint[29] multiplier; /// by weapon sub-class, then armor sub-class + 21
}

enum durabilityCostsFormat = byVersion!("niiiiiiiiiiiiiiiiiiiiiiiiiiiii", "niiiiiiiiiiiiiiiiiiiiiiiiiiiii", "niiiiiiiiiiiiiiiiiiiiiiiiiiiii"); ///

///
struct DurabilityQualityEntry
{
    uint id;
    float qualityMod;
}

enum durabilityQualityFormat = byVersion!("nf", "nf", "nf"); ///

/// A `LiquidType.dbc` record.
struct LiquidTypeEntry
{
    uint id;
    uint liquidId;
    uint type;    /// 0 magma, 2 slime, 3 water: which liquid-type bit of the `.map` files it sets (3.3.5a: see `kind`)
    uint spellId;

    /// Which liquid-type bit of the `.map` files it sets (0 magma, 1 ocean, 2 slime, 3 water): 3.3.5a's column is
    /// its sound bank (0 water, 1 ocean, 2 magma, 3 slime), mapped onto those.
    @property uint kind() const pure nothrow @nogc @safe
    {
        static if (isWotlk)
        {
            static immutable uint[4] fromSoundBank = [3, 1, 0, 2];
            return type < fromSoundBank.length ? fromSoundBank[type] : type;
        }
        else
            return type;
    }
}

/// 3.3.5a's: its sound bank as the type (0 water, 1 ocean, 2 magma, 3 slime: not 2.4.3's numbers), no liquid id
enum liquidTypeFormat = byVersion!("niii", "niii", "nzxxixixxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx");

/// `WMOAreaTableEntry`: the area a building group belongs to.
struct WmoAreaTableEntry
{
    uint id;
    int rootId;   /// the building's WMO id
    int adtId;    /// the name set its placement gives
    int groupId;  /// the group's WMO id
    uint flags;
    uint areaId;  /// `AreaTable.dbc`; 0 to take the land's
    string[8] name;
}

enum wmoAreaTableFormat = byVersion!("niiixxxxxiissssssssx", "niiixxxxxiissssssssxxxxxxxxx", "niiixxxxxiissssssssxxxxxxxxx"); ///

/// Talent and rank a spell belongs to.
struct TalentSpellPos
{
    uint talentId;
    uint rank; /// 0-based
}

// ---------------------------------------------------------------------------
// The loaded data and its indexes
// ---------------------------------------------------------------------------

/// On a `DbcStore` field of `ClientData`: the file (`name`.dbc) it is read from.
struct DbcFile
{
    string name;
    bool required = true;
}

/// `name`, a file clients have from version `from` on; before it, a name no file has (its store stays empty).
private string fileFrom(ClientVersion from)(string name) pure nothrow @safe
{
    enum string suffix = " (" ~ ["1.12", "2.4.3", "3.3.5a"][from] ~ "'s only)";
    return clientVersion >= from ? name : name ~ suffix;
}

private enum isDbcStore(T) = is(T == DbcStore!(E, format), E, string format);

/// See the module documentation.
/// One effect's coefficient as Blizzard's data has it, with what the effect is there (to tell a rebuilt one).
struct SpellCoefficient
{
    bool known; /// the data has this effect
    ushort effect, aura;
    float value = 0;
}

/**
 * One aura's proc data as Classic Era's SpellAuraOptions has it. Its type mask is the later encoding: bits 0 to 20
 * mean what 1.12's `ProcFlags` bits mean, the others are later events (`dmangos.world.spells.procs.procFlagsOf`).
 */
struct ProcOptions
{
    uint typeMask;   /// `ProcTypeMask_0`
    uint typeMask1;  /// `ProcTypeMask_1`
    uint chance;     /// `ProcChance`, percent (101: none of its own)
    uint recovery;   /// `ProcCategoryRecovery`: milliseconds before it may proc again
    uint charges;    /// `ProcCharges`
}

/**
 * A spell's class masks, all four words, for a realm whose spells are wider than its client's own (a Forever realm's:
 * 128 bits, `tools/forever/patch.py`): its family flags and each effect's class mask, the first two words and the
 * other two.
 */
struct SpellMasks
{
    ulong family;        /// `SpellClassMask_0` and `_1`
    ulong familyHigh;    /// `SpellClassMask_2` and `_3`
    ulong[3] effect;     /// each effect's `EffectSpellClassMask_0` and `_1`
    ulong[3] effectHigh; /// each effect's `EffectSpellClassMask_2` and `_3`
}

/// A row of 2.4.3's `WorldMapArea.dbc`: a zone of a map, and the map its content counts as (`virtualMap`, -1: its own;
/// Eversong Woods and Azuremyst Isle are on map 530, but Azeroth's content, 0 and 1).
struct WorldMapAreaEntry
{
    uint id;
    uint map;
    uint zone;
    int virtualMap;
}

/// ditto
enum worldMapAreaFormat = byVersion!("niixxxxxi", "niixxxxxi", "niixxxxxixx"); /// (3.3.5a: two more at the end)

/// Whether `map` is a continent: Eastern Kingdoms and Kalimdor, and 2.4.3's Outland (530; CMaNGOS-tbc
/// `MapEntry::IsContinent`).
bool isContinentMap(uint map) pure nothrow @nogc @safe
{
    return map == 0 || map == 1 || (isTbc && map == 530);
}

/// Whether `map` is an arena (`MAP_ARENA`: 2.4.3's and 3.3.5a's).
bool isArenaMap(const ClientData client, uint map)
{
    const entry = client.maps.lookup(map);
    return entry !is null && entry.mapType == MapType.arena;
}

final class ClientData
{
    CinematicPositions cinematicPositions;
    @DbcFile("CharSections") DbcStore!(CharSectionsEntry, charSectionsFormat) charSections;
    @DbcFile("CharacterFacialHairStyles") DbcStore!(CharacterFacialHairStylesEntry, characterFacialHairStylesFormat) facialHairStyles;
    @DbcFile("ChrClasses") DbcStore!(ChrClassesEntry, chrClassesFormat) classes;
    @DbcFile("ChrRaces") DbcStore!(ChrRacesEntry, chrRacesFormat) races;
    @DbcFile("CharStartOutfit") DbcStore!(CharStartOutfitEntry, charStartOutfitFormat) startOutfits;
    @DbcFile("SkillLine") DbcStore!(SkillLineEntry, skillLineFormat) skillLines;
    @DbcFile("SkillLineAbility") DbcStore!(SkillLineAbilityEntry, skillLineAbilityFormat) skillLineAbilities;
    @DbcFile("SkillRaceClassInfo") DbcStore!(SkillRaceClassInfoEntry, skillRaceClassInfoFormat) skillRaceClassInfos;
    @DbcFile("SkillTiers") DbcStore!(SkillTiersEntry, skillTiersFormat) skillTiers;
    @DbcFile("Talent") DbcStore!(TalentEntry, talentFormat) talents;
    @DbcFile("ItemSet") DbcStore!(ItemSetEntry, itemSetFormat) itemSets;
    @DbcFile("TalentTab") DbcStore!(TalentTabEntry, talentTabFormat) talentTabs;
    @DbcFile("CreatureDisplayInfo") DbcStore!(CreatureDisplayInfoEntry, creatureDisplayInfoFormat) creatureDisplays;
    @DbcFile("CreatureModelData") DbcStore!(CreatureModelDataEntry, creatureModelDataFormat) creatureModels;
    @DbcFile("EmotesText") DbcStore!(EmotesTextEntry, emotesTextFormat) emotesText;
    @DbcFile("EmotesTextData", required: false) DbcStore!(EmotesTextDataEntry, emotesTextDataFormat) emotesTextData;
    @DbcFile("Emotes") DbcStore!(EmotesEntry, emotesFormat) emotes;
    @DbcFile("Map") DbcStore!(MapEntry, mapFormat) maps;
    @DbcFile("AreaTable") DbcStore!(AreaTableEntry, areaTableFormat) areas;
    @DbcFile("AreaTrigger") DbcStore!(AreaTriggerEntry, areaTriggerFormat) areaTriggers;
    @DbcFile("ChatChannels") DbcStore!(ChatChannelsEntry, chatChannelsFormat) chatChannels;
    @DbcFile("BankBagSlotPrices") DbcStore!(BankBagSlotPricesEntry, bankBagSlotPricesFormat) bankBagSlotPrices;
    @DbcFile("StableSlotPrices") DbcStore!(StableSlotPricesEntry, stableSlotPricesFormat) stableSlotPrices;
    @DbcFile("CreatureFamily") DbcStore!(CreatureFamilyEntry, creatureFamilyFormat) creatureFamilies;
    @DbcFile("DurabilityCosts") DbcStore!(DurabilityCostsEntry, durabilityCostsFormat) durabilityCosts;
    @DbcFile("DurabilityQuality") DbcStore!(DurabilityQualityEntry, durabilityQualityFormat) durabilityQualities;
    @DbcFile("LiquidType") DbcStore!(LiquidTypeEntry, liquidTypeFormat) liquidTypes;
    @DbcFile("WMOAreaTable") DbcStore!(WmoAreaTableEntry, wmoAreaTableFormat) wmoAreas;
    @DbcFile("Faction") DbcStore!(FactionEntry, factionFormat) factions;
    @DbcFile("Lock") DbcStore!(LockEntry, lockFormat) locks;
    @DbcFile("MailTemplate") DbcStore!(MailTemplateEntry, mailTemplateFormat) mailTemplates;
    @DbcFile("TaxiNodes") DbcStore!(TaxiNodesEntry, taxiNodesFormat) taxiNodes;
    @DbcFile("TaxiPath") DbcStore!(TaxiPathEntry, taxiPathFormat) taxiPaths;
    @DbcFile("TaxiPathNode") DbcStore!(TaxiPathNodeEntry, taxiPathNodeFormat) taxiPathNodes;
    /// 2.4.3's `WorldMapArea.dbc`, for its zones' virtual maps (1.12's file has no such column: not read there).
    @DbcFile(fileFrom!(ClientVersion.tbc)("WorldMapArea"), required: false)
        DbcStore!(WorldMapAreaEntry, worldMapAreaFormat) worldMapAreas;
    @DbcFile("TransportAnimation", required: false) DbcStore!(TransportAnimationEntry, transportAnimationFormat) transportAnimations;
    /// The taxi network: from -> to -> path; each path's points in order; the nodes flown from or to.
    uint[uint][uint] taxiPathBetween;
    /// Blizzard's spell power coefficients by spell (data/coefficients.csv, tools/fetch-coefficients.py): what each
    /// effect of it gets of the caster's spell power. Empty without the file: the 1.12 formula then (`bonusCoefficient`).
    SpellCoefficient[3][uint] spellCoefficients;
    /// Blizzard's reset interval of each instanced map (data/instance-resets.csv, tools/fetch-instance-resets.py:
    /// MapDifficulty's `ResetInterval`, see `resetIntervalDays`). Empty without the file: `instance_template` then.
    ubyte[uint] instanceResets;
    /// Blizzard's proc data of each aura that procs (data/procs.csv, tools/fetch-procs.py: SpellAuraOptions). Empty
    /// without the file: the world database's `spell_proc_event` then (`dmangos.world.spells.procs.procRule`).
    ProcOptions[uint] procOptions;
    /// A realm's own class masks by spell (data/spell-masks.csv, `tools/forever/patch.py`): over the world
    /// database's. Empty without the file.
    SpellMasks[uint] spellMasks;
    /// A Forever realm's spells by Forever's own id, where its client's differs (data/forever-ids.csv,
    /// `tools/forever/patch.py`: the 1.12 client's ids are 16 bits). Empty without the file.
    uint[uint] foreverIds;
    /// A Forever realm's overrides (aura 332) by the spell that gives them, `[replaced, replacement]` pairs, all of
    /// them (data/overrides.csv, `tools/forever/patch.py`): a 1.12 record holds three effects, Turn Evil's
    /// overrides are its third to fifth. Empty without the file: the records' own then (`SpellData.overrides`).
    uint[2][][uint] extraOverrides;
    /// 1.12: the charges a temporary enchantment (a poison) comes with, by its id (`loadEnchantCharges`); none, no
    /// limit but its time.
    uint[uint] enchantCharges;
    const(TaxiPathNodeEntry)*[][uint] taxiPathPoints;
    bool[uint] taxiNetwork;
    @DbcFile("AuctionHouse") DbcStore!(AuctionHouseEntry, auctionHouseFormat) auctionHouses;
    @DbcFile("FactionTemplate") DbcStore!(FactionTemplateEntry, factionTemplateFormat) factionTemplates;
    @DbcFile("WorldSafeLocs") DbcStore!(WorldSafeLocsEntry, worldSafeLocsFormat) worldSafeLocs;
    @DbcFile("ItemRandomProperties") DbcStore!(ItemRandomPropertiesEntry, itemRandomPropertiesFormat) itemRandomProperties;
    /// 2.4.3's (1.12's client has none: not read there)
    @DbcFile(fileFrom!(ClientVersion.tbc)("ItemRandomSuffix"), required: false)
        DbcStore!(ItemRandomSuffixEntry, itemRandomSuffixFormat) itemRandomSuffixes;
    /// ditto
    @DbcFile(fileFrom!(ClientVersion.tbc)("RandPropPoints"), required: false)
        DbcStore!(RandPropPointsEntry, randPropPointsFormat) randPropPoints;
    /// ditto
    @DbcFile(fileFrom!(ClientVersion.tbc)("SpellItemEnchantmentCondition"), false)
        DbcStore!(EnchantmentConditionEntry, enchantmentConditionFormat) enchantmentConditions;
    /// ditto
    @DbcFile(fileFrom!(ClientVersion.tbc)("GemProperties"), required: false)
        DbcStore!(GemPropertiesEntry, gemPropertiesFormat) gemProperties;
    /// ditto
    @DbcFile(fileFrom!(ClientVersion.tbc)("CharTitles"), required: false)
        DbcStore!(CharTitlesEntry, charTitlesFormat) charTitles;
    @DbcFile(fileFrom!(ClientVersion.tbc)("TotemCategory"), required: false)
        DbcStore!(TotemCategoryEntry, totemCategoryFormat) totemCategories;
    @DbcFile(fileFrom!(ClientVersion.wotlk)("BattlemasterList"), required: false)
        DbcStore!(BattlemasterListEntry, battlemasterListFormat) battlemasterList; /// ditto
    @DbcFile(fileFrom!(ClientVersion.wotlk)("PvpDifficulty"), required: false)
        DbcStore!(PvpDifficultyEntry, pvpDifficultyFormat) pvpDifficulties; /// ditto
    @DbcFile(fileFrom!(ClientVersion.wotlk)("ItemLimitCategory"), required: false)
        DbcStore!(ItemLimitCategoryEntry, itemLimitCategoryFormat) itemLimitCategories; /// ditto
    @DbcFile(fileFrom!(ClientVersion.wotlk)("BarberShopStyle"), required: false)
        DbcStore!(BarberShopStyleEntry, barberShopStyleFormat) barberShopStyles; /// ditto
    @DbcFile(fileFrom!(ClientVersion.wotlk)("SpellRuneCost"), required: false)
        DbcStore!(SpellRuneCostEntry, spellRuneCostFormat) spellRuneCosts; /// ditto
    @DbcFile(fileFrom!(ClientVersion.wotlk)("Vehicle"), required: false)
        DbcStore!(VehicleEntry, vehicleFormat) vehicles; /// ditto
    @DbcFile(fileFrom!(ClientVersion.wotlk)("VehicleSeat"), required: false)
        DbcStore!(VehicleSeatEntry, vehicleSeatFormat) vehicleSeats; /// ditto
    @DbcFile(fileFrom!(ClientVersion.wotlk)("OverrideSpellData"), required: false)
        DbcStore!(OverrideSpellEntry, "niiiiiiiiiii") overrideSpells; /// ditto
    @DbcFile(fileFrom!(ClientVersion.wotlk)("Movie"), required: false)
        DbcStore!(MovieEntry, "nxx") movies; /// ditto
    @DbcFile(fileFrom!(ClientVersion.wotlk)("DestructibleModelData"), required: false)
        DbcStore!(DestructibleModelEntry, destructibleModelFormat) destructibleModels; /// ditto
    @DbcFile(fileFrom!(ClientVersion.wotlk)("ScalingStatDistribution"), required: false)
        DbcStore!(ScalingStatDistributionEntry, scalingStatDistributionFormat) scalingStatDistributions; /// ditto
    @DbcFile(fileFrom!(ClientVersion.wotlk)("ScalingStatValues"), required: false)
        DbcStore!(ScalingStatValuesEntry, scalingStatValuesFormat) scalingStatValues; /// ditto
    @DbcFile("WorldMapOverlay", required: false) // (3.3.5a's achievements; the Forever Legacy System's world map)
        DbcStore!(WorldMapOverlayEntry, worldMapOverlayFormat) worldMapOverlays; /// ditto
    @DbcFile(fileFrom!(ClientVersion.wotlk)("SpellDifficulty"), required: false)
        DbcStore!(SpellDifficultyEntry, spellDifficultyFormat) spellDifficulties; /// ditto
    @DbcFile(fileFrom!(ClientVersion.wotlk)("Achievement"), required: false)
        DbcStore!(AchievementEntry, achievementFormat) achievements; /// 3.3.5a's
    @DbcFile(fileFrom!(ClientVersion.wotlk)("Achievement_Category"),
        required: false) DbcStore!(AchievementCategoryEntry, achievementCategoryFormat) achievementCategories; /// ditto
    @DbcFile(fileFrom!(ClientVersion.wotlk)("Achievement_Criteria"),
        required: false) DbcStore!(AchievementCriteriaEntry, achievementCriteriaFormat) achievementCriteria; /// ditto
    @DbcFile(fileFrom!(ClientVersion.wotlk)("CurrencyTypes"), required: false)
        DbcStore!(CurrencyTypeEntry, currencyTypeFormat) currencyTypes; /// ditto
    @DbcFile(fileFrom!(ClientVersion.wotlk)("MapDifficulty"), required: false)
        DbcStore!(MapDifficultyEntry, mapDifficultyFormat) mapDifficulties; /// ditto
    @DbcFile(fileFrom!(ClientVersion.wotlk)("DungeonEncounter"), required: false)
        DbcStore!(DungeonEncounterEntry, dungeonEncounterFormat) dungeonEncounters; /// ditto
    @DbcFile(fileFrom!(ClientVersion.wotlk)("LFGDungeons"), required: false)
        DbcStore!(LfgDungeonEntry, lfgDungeonFormat) lfgDungeons; /// ditto
    @DbcFile(byVersion!("LFGDungeons", "LFGDungeons (1.12's only)", "LFGDungeons (1.12's only)"), required: false)
        DbcStore!(ClassicLfgEntry, classicLfgFormat) classicLfg; /// ditto
    @DbcFile(fileFrom!(ClientVersion.wotlk)("GlyphProperties"), required: false)
        DbcStore!(GlyphPropertiesEntry, glyphPropertiesFormat) glyphProperties; /// ditto
    @DbcFile(fileFrom!(ClientVersion.wotlk)("GlyphSlot"), required: false)
        DbcStore!(GlyphSlotEntry, glyphSlotFormat) glyphSlots; /// ditto
    @DbcFile(fileFrom!(ClientVersion.wotlk)("Item"), required: false)
        DbcStore!(ItemDbcEntry, itemDbcFormat) itemDbc;
    /// ditto
    @DbcFile(fileFrom!(ClientVersion.tbc)("ItemExtendedCost"), required: false)
        DbcStore!(ItemExtendedCostEntry, itemExtendedCostFormat) itemExtendedCosts;
    /// ditto
    @DbcFile(fileFrom!(ClientVersion.tbc)("GameObjectDisplayInfo"),
        required: false) DbcStore!(GameObjectDisplayEntry, gameObjectDisplayFormat) gameObjectDisplays;
    @DbcFile("SpellItemEnchantment") DbcStore!(SpellItemEnchantmentEntry, spellItemEnchantmentFormat) spellItemEnchantments;
    @DbcFile("SpellCastTimes") DbcStore!(SpellCastTimesEntry, spellCastTimesFormat) spellCastTimes;
    @DbcFile("SpellDuration") DbcStore!(SpellDurationEntry, spellDurationFormat) spellDurations;
    static if (isWotlk)
        @DbcFile("QuestXP") DbcStore!(QuestXpEntry, "niiiiiiiiii") questXp;
    @DbcFile("SpellRange") DbcStore!(SpellRangeEntry, spellRangeFormat) spellRanges;
    @DbcFile("SpellShapeshiftForm") DbcStore!(SpellShapeshiftFormEntry, spellShapeshiftFormFormat) spellShapeshiftForms;
    @DbcFile("SpellRadius") DbcStore!(SpellRadiusEntry, spellRadiusFormat) spellRadii;

    private
    {
        const(CharSectionsEntry)*[][uint] sectionsByKey;
        const(CharacterFacialHairStylesEntry)*[uint] facialHairByKey;
        const(SkillRaceClassInfoEntry)*[][uint] raceClassInfoBySkill;
        const(SkillLineAbilityEntry)*[][uint] abilitiesBySpell;
        const(SkillLineAbilityEntry)*[][uint] abilitiesBySkill;
        TalentSpellPos[uint] talentSpellPositions;
        const(AreaTableEntry)*[][uint] areasByFlag; // explore flag -> areas, ascending ids
        uint[uint] areaFlagByMap;                   // `sAreaFlagByMapID`
        const(WmoAreaTableEntry)*[][int[3]] wmoAreasByTriple; // `sWMOAreaInfoByTripple`
        const(TransportAnimationEntry)*[][uint] transportFramesByEntry;
    }

    /// Reads the DBC files from `<dataDir>/dbc/`.
    /// The folder the DBC files were read from (`load`); null for data made in memory (the tests').
    string directory;
    GameTables tables; /// 2.4.3's game tables (none in 1.12's data)
    int[uint] virtualMapByZone; /// 2.4.3: a zone whose content is another map's (`WorldMapAreaEntry.virtualMap`)

    /// The intro played at a character's first login: its race's (`ChrRaces.dbc`); 3.3.5a: its class's if it has one
    /// (`ChrClasses.dbc`: the Death Knight's 165). 0: none.
    uint introCinematic(uint race, uint classId) const
    {
        static if (isWotlk)
            if (const class_ = classes.lookup(classId))
                if (class_.cinematicSequence)
                    return class_.cinematicSequence;
        if (const entry = races.lookup(race))
            return entry.cinematicSequence;
        return 0;
    }

    /// The map whose content `zone` of `map` is (CMaNGOS-tbc `GetVirtualMapForMapAndZone`): its own, but for 2.4.3's
    /// Blood Elf and Draenei lands on map 530, which are Azeroth's.
    uint contentMap(uint map, uint zone) const
    {
        if (const virtual = zone in virtualMapByZone)
            return *virtual;
        return map;
    }

    /// The expansion whose content `zone` of `map` is (its content map's `addon`: 1 The Burning Crusade's, 2 Wrath of
    /// the Lich King's).
    uint contentExpansion(uint map, uint zone) const
    {
        const entry = maps.lookup(contentMap(map, zone));
        return entry is null ? 0 : entry.expansion;
    }

    static ClientData load(string dataDir)
    {
        import std.file : exists, read;
        import std.traits : getUDAs;
        import dmangos.protocol.cinematicpositions : cinematicPositionsFile;

        auto data = new ClientData;
        const dir = buildPath(dataDir, "dbc");
        data.directory = dir;
        const cameraPath = buildPath(dataDir, cinematicPositionsFile);
        if (exists(cameraPath))
            data.cinematicPositions = CinematicPositions.parse(cast(const(ubyte)[]) read(cameraPath));
        // Each store, from the file its `DbcFile` names.
        static foreach (i, field; data.tupleof)
            static if (isDbcStore!(typeof(field)))
            {{
                static assert(getUDAs!(data.tupleof[i], DbcFile).length == 1,
                    __traits(identifier, data.tupleof[i]) ~ " needs a @DbcFile naming the file it is read from");
                enum file = getUDAs!(data.tupleof[i], DbcFile)[0];
                const path = buildPath(dir, file.name ~ ".dbc");
                if (file.required || exists(path))
                    data.tupleof[i] = typeof(field).load(path);
            }}
        static if (isWotlk)
            data.mapResetsFromDifficulties();
        data.buildIndexes();
        static if (isTbc)
            data.tables = GameTables.load(dir);
        data.tables.scalingDistributions = data.scalingStatDistributions.rows;
        data.tables.scalingValues = data.scalingStatValues.rows;
        // (3.3.5a's own client data has the coefficients and the resets, the world database its procs)
        static if (!isWotlk)
        {
            data.loadCoefficients(buildPath(dataDir, "coefficients.csv"));
            data.loadInstanceResets(buildPath(dataDir, "instance-resets.csv"));
            data.loadProcs(buildPath(dataDir, "procs.csv"));
        }
        data.loadSpellMasks(buildPath(dataDir, "spell-masks.csv"));
        data.loadForeverIds(buildPath(dataDir, "forever-ids.csv"));
        data.loadExtraOverrides(buildPath(dataDir, "overrides.csv"));
        static if (!isTbc)
            data.loadEnchantCharges(dir);
        info!"loaded client data from %s (%s races, %s classes, %s skill lines, %s skill abilities)"(dir,
            data.races.rows.length, data.classes.rows.length, data.skillLines.rows.length,
            data.skillLineAbilities.rows.length);
        return data;
    }

    /**
     * The spell power coefficients of `path` (`spell,effect index,effect,aura,coefficient` a line, `#` comments), if
     * it is there.
     */
    void loadCoefficients(string path)
    {
        import std.array : split;
        import std.conv : to;
        import std.file : exists, readText;
        import std.string : lineSplitter, strip;

        if (!exists(path))
        {
            warning!"no %s (tools/fetch-coefficients.py): spell power by the 1.12 formula"(path);
            return;
        }
        foreach (line; readText(path).lineSplitter)
        {
            line = line.strip;
            if (line.length == 0 || line[0] == '#')
                continue;
            const f = line.split(",");
            const index = f[1].to!uint;
            if (f.length != 5 || index > 2)
                continue;
            const spell = f[0].to!uint;
            if (spell !in spellCoefficients)
                spellCoefficients[spell] = (SpellCoefficient[3]).init;
            spellCoefficients[spell][index] = SpellCoefficient(true, f[2].to!ushort, f[3].to!ushort, f[4].to!float);
        }
        info!"spell power coefficients of %s spells from %s"(spellCoefficients.length, path);
    }

    /**
     * The proc data of `path` (`spell,proc type mask 0,proc type mask 1,proc chance,proc category recovery,proc
     * charges` a line, `#` comments), if it is there.
     */
    void loadProcs(string path)
    {
        import std.array : split;
        import std.conv : to;
        import std.file : exists, readText;
        import std.string : lineSplitter, strip;

        if (!exists(path))
        {
            warning!"no %s (tools/fetch-procs.py): proc cooldowns from spell_proc"(path);
            return;
        }
        foreach (line; readText(path).lineSplitter)
        {
            line = line.strip;
            if (line.length == 0 || line[0] == '#')
                continue;
            const f = line.split(",");
            if (f.length == 6)
                procOptions[f[0].to!uint] = ProcOptions(f[1].to!uint, f[2].to!uint, f[3].to!uint, f[4].to!uint,
                    f[5].to!uint);
        }
        info!"proc data of %s spells from %s"(procOptions.length, path);
    }

    /**
     * The class masks of `path` (`spell,` its family flags' four words, then each effect's four, a line; `#` comments),
     * if it is there: only a realm with spells of its own has one.
     */
    void loadSpellMasks(string path)
    {
        import std.algorithm.iteration : map;
        import std.array : array, split;
        import std.conv : to;
        import std.file : exists, readText;
        import std.string : lineSplitter, strip;

        if (!exists(path))
            return;
        foreach (line; readText(path).lineSplitter)
        {
            line = line.strip;
            if (line.length == 0 || line[0] == '#')
                continue;
            const f = line.split(",").map!(to!uint).array;
            if (f.length != 17)
                continue;
            ulong pair(size_t i)
            {
                return f[i] | ulong(f[i + 1]) << 32;
            }
            SpellMasks masks = {family: pair(1), familyHigh: pair(3)};
            foreach (i; 0 .. 3)
            {
                masks.effect[i] = pair(5 + i * 4);
                masks.effectHigh[i] = pair(7 + i * 4);
            }
            spellMasks[f[0]] = masks;
        }
        info!"class masks of %s spells from %s"(spellMasks.length, path);
    }

    /**
     * 1.12: reads `enchantCharges` from Spell.dbc in `dir`: each temporary enchantment's (`SPELL_EFFECT_ENCHANT_ITEM_
     * TEMPORARY`, 54, its misc value) charges by its spell's tooltip. 2.4.3's and 3.3.5a's poisons have none.
     */
    void loadEnchantCharges(string dir)
    {
        import std.array : replicate;
        import std.path : buildPath;
        import dmangos.dbc : DbcStore;

        enum enchantItemTemporary = 54;
        enum format = "n" ~ "x".replicate(60) ~ "iii" ~ "xxx" ~ "iii" ~ "x".replicate(6) ~ "iii"
            ~ "x".replicate(27) ~ "iii" ~ "x".replicate(29) ~ "s" ~ "x".replicate(34);
        static assert(format.length == 173);
        auto spells = DbcStore!(EnchantSpellRow, format).load(buildPath(dir, "Spell.dbc"));
        foreach (ref row; spells.rows)
            foreach (i; 0 .. 3)
                if (row.effect[i] == enchantItemTemporary && row.misc[i] > 0)
                {
                    int[3] values;
                    foreach (k; 0 .. 3)
                        values[k] = row.basePoints[k] + row.baseDice[k];
                    if (const charges = chargesIn(row.description, values))
                        enchantCharges[row.misc[i]] = charges;
                }
        info!"%s temporary enchantments with charges"(enchantCharges.length);
    }

    /// Loads data/forever-ids.csv (`forever,client` after a header) into `foreverIds`; no file, none.
    void loadForeverIds(string path)
    {
        import std.array : split;
        import std.conv : to;
        import std.file : exists, readText;
        import std.string : lineSplitter, strip;

        if (!exists(path))
            return;
        foreach (line; readText(path).lineSplitter)
        {
            const f = line.strip.split(",");
            if (f.length == 2 && f[0].length && f[0][0] >= '0' && f[0][0] <= '9')
                foreverIds[f[0].to!uint] = f[1].to!uint;
        }
        info!"%s Forever spell ids from %s"(foreverIds.length, path);
    }

    /// `extraOverrides` from `path` (`giver,replaced,replacement` a line, `#` comments), if it is there.
    void loadExtraOverrides(string path)
    {
        import std.array : split;
        import std.conv : to;
        import std.file : exists, readText;
        import std.string : lineSplitter, strip;

        if (!exists(path))
            return;
        size_t count;
        foreach (line; readText(path).lineSplitter)
        {
            const f = line.strip.split(",");
            if (f.length == 3 && f[0].length && f[0][0] >= '0' && f[0][0] <= '9')
            {
                const uint[2] pair = [f[1].to!uint, f[2].to!uint];
                extraOverrides[f[0].to!uint] ~= pair;
                ++count;
            }
        }
        info!"%s spell overrides from %s"(count, path);
    }

    /// The spell a Forever realm's client knows as Forever's `id` (Weaponmaster's 1290261): `foreverIds`'s, else
    /// `id` itself (1.12's ids are the same in both).
    uint foreverSpell(uint id) const
    {
        if (const client = id in foreverIds)
            return *client;
        return id;
    }

    // A line of spell-masks.csv: the words in pairs, the low one first.
    unittest
    {
        import std.file : remove, tempDir, write;
        import std.path : buildPath;

        const path = buildPath(tempDir, "dmangos-spell-masks-test.csv");
        write(path, "# spell, family 0-3, effect 1 0-3, effect 2 0-3, effect 3 0-3\n"
            ~ "12345,1,2,3,4,5,6,7,8,0,0,0,0,0,0,0,9\n");
        scope (exit) remove(path);
        auto data = new ClientData;
        data.loadSpellMasks(path);
        const masks = data.spellMasks[12_345];
        assert(masks.family == (1 | 2UL << 32) && masks.familyHigh == (3 | 4UL << 32));
        assert(masks.effect[0] == (5 | 6UL << 32) && masks.effectHigh[0] == (7 | 8UL << 32));
        assert(masks.effect[1] == 0 && masks.effectHigh[2] == 9UL << 32, "the fourth word of the third effect");
    }

    // forever-ids.csv: Forever's id to the client's; 1.12's own ids as they are.
    unittest
    {
        import std.file : remove, tempDir, write;
        import std.path : buildPath;

        const path = buildPath(tempDir, "dmangos-forever-ids-test.csv");
        write(path, "forever,client\n1290261,34335\n");
        scope (exit) remove(path);
        auto data = new ClientData;
        data.loadForeverIds(path);
        assert(data.foreverSpell(1_290_261) == 34_335 && data.foreverSpell(12_294) == 12_294);
    }

    /// The instance reset intervals of `path` (`map,reset interval,max players` a line, `#` comments), if it is there.
    void loadInstanceResets(string path)
    {
        import std.array : split;
        import std.conv : to;
        import std.file : exists, readText;
        import std.string : lineSplitter, strip;

        if (!exists(path))
        {
            warning!"no %s (tools/fetch-instance-resets.py): raid resets from instance_template"(path);
            return;
        }
        foreach (line; readText(path).lineSplitter)
        {
            line = line.strip;
            if (line.length == 0 || line[0] == '#')
                continue;
            const f = line.split(",");
            if (f.length == 3)
                instanceResets[f[0].to!uint] = f[1].to!ubyte;
        }
        info!"reset intervals of %s maps from %s"(instanceResets.length, path);
    }

    /**
     * 3.3.5a: `Map.dbc` has no lockouts; `MapDifficulty.dbc` holds them. A dungeon with a heroic difficulty (1) gets
     * its lockout as `resetTimeHeroic`; a raid its first difficulty's as `resetTimeRaid` (its 25-player and heroic
     * ones are not made: a raid's copies are its 10-player normal's).
     */
    void mapResetsFromDifficulties()
    {
        foreach (ref map; maps.rows)
            foreach (ref difficulty; mapDifficulties.rows)
            {
                if (difficulty.mapId != map.mapId)
                    continue;
                if (map.mapType == MapType.instance && difficulty.difficulty == 1)
                    map.resetTimeHeroic = difficulty.resetTime ? difficulty.resetTime : 86_400;
                else if (map.mapType == MapType.raid && difficulty.difficulty == 0)
                    map.resetTimeRaid = difficulty.resetTime ? difficulty.resetTime : 604_800;
            }
    }

    /// 3.3.5a: the players a copy of map `mapId` of `difficulty` holds (`MapDifficulty.dbc`); 0 if it has no such.
    uint mapDifficultyPlayers(uint mapId, uint difficulty) const
    {
        foreach (ref row; mapDifficulties.rows)
            if (row.mapId == mapId && row.difficulty == difficulty)
                return row.maxPlayers ? row.maxPlayers : 1;
        return 0;
    }

    /**
     * How many days apart map `mapId`'s copies reset by Blizzard's data (docs/FORMULAS.md, "Raid resets"):
     * MapDifficulty's `ResetInterval` 1 a day, 2 a week, 3 three days, 4 five days; 0 when it never does (a
     * dungeon) or the data does not say (no file, or a map it lacks: `known` false).
     */
    uint resetIntervalDays(uint mapId, out bool known) const
    {
        static immutable uint[5] days = [0, 1, 7, 3, 5];
        const interval = mapId in instanceResets;
        known = interval !is null && *interval < days.length;
        return known ? days[*interval] : 0;
    }

    /// Builds the derived lookups. Call after filling the stores by hand (tests).
    void buildIndexes()
    {
        import std.algorithm.sorting : sort;

        virtualMapByZone = null;
        foreach (ref row; worldMapAreas.rows)
            if (row.virtualMap >= 0)
                virtualMapByZone[row.zone] = row.virtualMap;

        // `sTaxiPathSetBySource`, `sTaxiPathNodesByPath`, `sTaxiNodesMask`.
        taxiPathBetween = null;
        taxiPathPoints = null;
        taxiNetwork = null;
        foreach (id; 0 .. taxiPaths.idLimit)
            if (const p = taxiPaths.lookup(id))
            {
                taxiPathBetween[p.from][p.to] = p.id;
                taxiNetwork[p.from] = true;
                taxiNetwork[p.to] = true;
            }
        foreach (ref row; taxiPathNodes.rows)
            taxiPathPoints[row.path] ~= &row;
        foreach (ref points; taxiPathPoints)
            points.sort!((a, b) => a.index < b.index);
        transportFramesByEntry = null;
        foreach (ref row; transportAnimations.rows)
            transportFramesByEntry[row.transport] ~= &row;
        foreach (ref frames; transportFramesByEntry)
            frames.sort!((a, b) => a.time < b.time);
        sectionsByKey = null;
        facialHairByKey = null;
        raceClassInfoBySkill = null;
        abilitiesBySpell = null;
        abilitiesBySkill = null;
        talentSpellPositions = null;
        areasByFlag = null;
        areaFlagByMap = null;
        wmoAreasByTriple = null;
        foreach (id; ascendingIds(wmoAreas.ids))
        {
            const entry = wmoAreas.lookup(id);
            wmoAreasByTriple[[entry.rootId, entry.adtId, entry.groupId]] ~= entry;
        }

        foreach (id; ascendingIds(areas.ids))
        {
            const area = areas.lookup(id);
            areasByFlag[area.exploreFlag] ~= area;
            // An instance's area, for maps without .map files (no sub-zones, no continents).
            // (2.4.3's Outland, 530, is a continent too: CMaNGOS-tbc `DBCStores.cpp`)
            if (area.zone == 0 && area.mapId != 0 && area.mapId != 1 && !(isTbc && area.mapId == 530))
                areaFlagByMap.require(area.mapId, area.exploreFlag);
        }
        foreach (id; ascendingIds(charSections.ids))
        {
            const entry = charSections.lookup(id);
            if (entry.race && (maskOf(entry.race) & playableRaceMask))
                sectionsByKey[sectionKey(cast(ubyte) entry.race, entry.baseSection, cast(ubyte) entry.gender)] ~= entry;
        }
        foreach (id; ascendingIds(facialHairStyles.ids))
        {
            const entry = facialHairStyles.lookup(id);
            if (entry.raceId && (maskOf(entry.raceId) & playableRaceMask))
                facialHairByKey[entry.raceId | entry.sexId << 8 | entry.variationId << 16] = entry;
        }
        foreach (id; ascendingIds(skillRaceClassInfos.ids))
        {
            const entry = skillRaceClassInfos.lookup(id);
            if (skillLines.lookup(entry.skillId) !is null)
                raceClassInfoBySkill[entry.skillId] ~= entry;
        }
        foreach (id; ascendingIds(skillLineAbilities.ids))
        {
            const entry = skillLineAbilities.lookup(id);
            abilitiesBySpell[entry.spellId] ~= entry;
            abilitiesBySkill[entry.skillId] ~= entry;
        }
        foreach (id; ascendingIds(talents.ids))
        {
            const talent = talents.lookup(id);
            foreach (rank, spell; talent.rankId)
                if (spell)
                    talentSpellPositions[spell] = TalentSpellPos(id, cast(uint) rank);
        }
    }

    /**
     * The area whose explore flag a map cell holds. 1.12's
     * `AreaTable.dbc` repeats flags, so the one on `map` is taken, else the last other one, else
     * the map's own zone.
     */
    const(AreaTableEntry)* areaByFlag(uint flag, uint map) const
    {
        const(AreaTableEntry)* found;
        if (flag != 0)
            foreach (area; areasByFlag.get(flag, null))
            {
                if (area.mapId == map)
                    return area;
                found = area;
            }
        if (found !is null)
            return found;
        if (const entry = maps.lookup(map))
            return areas.lookup(entry.linkedZone);
        return null;
    }

    /// The ranks of the talent whose first rank is the spell `first`, lowest first (`Talent.dbc`); none if it is no
    /// talent's first rank.
    const(uint)[] talentRanks(uint first) const
    {
        const at = first in talentSpellPositions;
        const talent = at is null || at.rank != 0 ? null : talents.lookup(at.talentId);
        if (talent is null)
            return null;
        size_t count = talent.rankId.length;
        while (count && !talent.rankId[count - 1])
            count--;
        return talent.rankId[0 .. count];
    }

    /// The areas of a building group, by root, placement name set and group.
    const(WmoAreaTableEntry*)[] wmoAreasOf(int rootId, int adtId, int groupId) const
    {
        return wmoAreasByTriple.get([rootId, adtId, groupId], null);
    }

    /// Translation keyframes of a transport template, in animation order.
    const(TransportAnimationEntry*)[] transportFrames(uint transportEntry) const
    {
        return transportFramesByEntry.get(transportEntry, null);
    }

    /// The explore flag of an instance's area; 0 if it has none.
    uint areaFlagOfMap(uint map) const
    {
        return areaFlagByMap.get(map, 0);
    }

    /// An available section of a type, variation and color, or null.
    const(CharSectionsEntry)* charSection(ubyte race, CharSectionType type, ubyte gender, ubyte variation,
        ubyte color) const
    {
        foreach (entry; sectionsByKey.get(sectionKey(race, type, gender), null))
            if (entry.variationIndex == variation && entry.colorIndex == color && sectionAvailable(entry.flags))
                return entry;
        return null;
    }

    /// The facial hair style `facialHairId` of a race and gender, or null.
    const(CharacterFacialHairStylesEntry)* facialHair(ubyte race, ubyte gender, ubyte facialHairId) const
    {
        if (auto entry = (race | gender << 8 | facialHairId << 16) in facialHairByKey)
            return *entry;
        return null;
    }

    /// The `SkillRaceClassInfo.dbc` records of a skill.
    const(SkillRaceClassInfoEntry*)[] raceClassInfo(uint skillId) const
    {
        return raceClassInfoBySkill.get(skillId, null);
    }

    /// The `SkillLineAbility.dbc` records of a spell.
    const(SkillLineAbilityEntry*)[] abilitiesForSpell(uint spellId) const
    {
        return abilitiesBySpell.get(spellId, null);
    }

    /// The `SkillLineAbility.dbc` records of a skill.
    const(SkillLineAbilityEntry*)[] abilitiesForSkill(uint skillId) const
    {
        return abilitiesBySkill.get(skillId, null);
    }

    /// Every spell id that has a SkillLineAbility entry, ascending.
    uint[] spellsWithAbilities() const
    {
        return abilitiesBySpell.keys.sort().release;
    }

    /// The object scale of a display: the display's scale times its model's; 1 if unknown.
    float displayScale(uint displayId) const
    {
        const display = creatureDisplays.lookup(displayId);
        if (display is null)
            return 1;
        const model = creatureModels.lookup(display.modelId);
        return model is null ? display.scale : display.scale * model.scale;
    }

    /// `CreatureModelData.CollisionHeight` of a display's model, unscaled; 0 if unknown.
    float collisionHeight(uint displayId) const
    {
        if (const display = creatureDisplays.lookup(displayId))
            if (const model = creatureModels.lookup(display.modelId))
                return model.collisionHeight;
        return 0;
    }

    /// `creature`, told which of its models is the unseen one.
    Creature withUnseenModel(Creature)(Creature creature) const
    {
        creature.unseenModel = unseenModel(creature.modelIds[]);
        return creature;
    }

    /**
     * The invisible one of a creature's `models` if it has a visible one beside it; 0 if not. Such a creature marks a
     * place or casts unseen: the visible model (an infernal, an imp, a rabbit) was for the designers.
     */
    uint unseenModel(const uint[] models) const
    {
        import std.algorithm.searching : canFind;
        import std.uni : toLower;

        uint unseen;
        bool visible;
        foreach (id; models)
            if (const display = creatureDisplays.lookup(id))
                if (const model = creatureModels.lookup(display.modelId))
                {
                    if (model.model.toLower.canFind("invisiblestalker", "invisibleman", "invisibilitytotem"))
                        unseen = id;
                    else
                        visible = true;
                }
        return visible ? unseen : 0;
    }

        /// The talent and rank of a spell, or null if it is no talent's.
    const(TalentSpellPos)* talentSpellPos(uint spellId) const
    {
        return spellId in talentSpellPositions;
    }

    version (unittest) void addTalentSpell(uint spellId, uint talentId, uint rank) /// a test's talent rank
    {
        talentSpellPositions[spellId] = TalentSpellPos(talentId, rank);
    }

    /**
     * The built-in channel a name belongs to, or null for a custom channel.
     * A pattern with `%s` matches any name containing the rest ("General - " in "General - Elwynn Forest").
     */
    const(ChatChannelsEntry)* chatChannelFor(string name) const
    {
        import std.algorithm.searching : canFind;
        import std.array : replace;
        import std.uni : toLower;

        if (name.length == 0)
            return null;
        const lowered = name.toLower;
        foreach (ref entry; chatChannels.rows)
            foreach (pattern; entry.pattern)
            {
                if (pattern.length == 0)
                    continue;
                const p = pattern.toLower;
                if (p.canFind("%s") ? lowered.canFind(p.replace("%s", "")) : lowered == p)
                    return &entry;
            }
        return null;
    }

    /// The English name of a zone or area, or null.
    string areaName(uint id) const
    {
        const area = areas.lookup(id);
        return area is null ? null : area.name[0];
    }

    /**
     * Whether a position is valid: a map the client has, and a finite position within its
     * 64 by 64 grids of 533.33 yards.
     */
    bool isValidMapCoord(uint map, float x, float y, float z, float orientation = 0) const
    {
        import std.math : abs, isFinite;

        enum float mapHalfSize = 32 * 533.3333f;
        return maps.lookup(map) !is null && x.isFinite && y.isFinite && z.isFinite && orientation.isFinite
            && abs(x) <= mapHalfSize - 0.5f && abs(y) <= mapHalfSize - 0.5f;
    }

    /// The team of a race: `Alliance` for TeamID 7, `Horde` for 1.
    Team teamForRace(ubyte race) const
    {
        if (auto entry = races.lookup(race))
        {
            if (entry.teamId == 7)
                return Team.alliance;
            if (entry.teamId == 1)
                return Team.horde;
            return Team.none;
        }
        return Team.alliance;
    }

    private static uint sectionKey(ubyte race, uint type, ubyte gender) pure nothrow @nogc @safe
    {
        return cast(ubyte) type | gender << 8 | race << 16;
    }

    private static uint[] ascendingIds(const(uint)[] ids)
    {
        return ids.dup.sort().release;
    }
}

/// `Team`
enum Team
{
    none,
    alliance,
    horde,
}

/// The factions that stand for the two teams in the data (`Faction.dbc`: 469 ALLIANCE, 67 HORDE): a quest's or a
/// condition's team, a battleground's links. Declared once (design audit B2).
enum uint allianceTeamFaction = 469, hordeTeamFaction = 67;

/// `team`'s faction (`allianceTeamFaction`, `hordeTeamFaction`); 0 for none.
uint teamFaction(Team team) pure nothrow @nogc @safe
{
    return team == Team.alliance ? allianceTeamFaction : team == Team.horde ? hordeTeamFaction : 0;
}

unittest
{
    auto data = new ClientData;
    const uint[][] sections = [
        [1, 1, 0, 0, 0, 2, 0, 0, 0, 0],  // human male skin, color 2
        [2, 1, 0, 3, 4, 1, 0, 0, 0, 0],  // human male hair 4, color 1
        [3, 1, 0, 3, 5, 1, 0, 0, 0, 1],  // hair 5 is unavailable
        [4, 10, 0, 0, 0, 0, 0, 0, 0, 0], // a non-playable race, ignored
    ];
    data.charSections = typeof(data.charSections).parse(buildDbc(charSectionsFormat, sections), "CharSections.dbc");
    data.buildIndexes();
    assert(data.charSection(1, CharSectionType.skin, 0, 0, 2) !is null);
    assert(data.charSection(1, CharSectionType.hair, 0, 4, 1) !is null);
    assert(data.charSection(1, CharSectionType.hair, 0, 5, 1) is null, "unavailable sections do not count");
    assert(data.charSection(1, CharSectionType.skin, 1, 0, 2) is null, "wrong gender");
    assert(maskOf(1) == 1 && maskOf(8) == 0x80 && maskOf(0) == 0);
}

// The load finds the stores by their type, and each names its file.
unittest
{
    import std.traits : getUDAs;

    static assert(isDbcStore!(typeof(ClientData.races)) && !isDbcStore!(typeof(ClientData.taxiNetwork)));
    static assert(getUDAs!(ClientData.races, DbcFile)[0].name == "ChrRaces");
}

/**
 * 2.4.3's game tables (`gt*.dbc`): a float a row, a class's 100 levels after another's (`(class - 1) * 100 + level -
 * 1`), the combat ratings' 32 the same way (`rating * 100 + level - 1`); a class's base chances a row a class. CMaNGOS-tbc
 * `DBCStores.cpp` loads the same files.
 */
struct GameTables
{
    const(float)[] meleeCrit;      /// gtChanceToMeleeCrit: crit chance an agility point gives (a fraction)
    const(float)[] meleeCritBase;  /// gtChanceToMeleeCritBase: a class's base melee crit
    const(float)[] spellCrit;      /// gtChanceToSpellCrit: crit chance an intellect point gives
    const(float)[] spellCritBase;  /// gtChanceToSpellCritBase
    const(float)[] octRegenHp;     /// gtOCTRegenHP: health a tick a point of the first 50 spirit gives
    const(float)[] regenHpPerSpirit; /// gtRegenHPPerSpt: health a tick a point of spirit past 50 gives
    const(float)[] regenMpPerSpirit; /// gtRegenMPPerSpt: mana a second, times the square root of intellect, a spirit point
    const(float)[] combatRatings;  /// gtCombatRatings: rating points a percent (or a skill point) is
    /// 3.3.5a's gtOCTClassCombatRatingScalar: a class's factor on a rating's worth (32 a class; 1.3 melee haste for
    /// hybrids, 1.1 armor penetration for warriors and others)
    const(float)[] ratingScalars;
    /// 3.3.5a's gtBarberShopCostBase: a barber's price at each level, in copper
    const(float)[] barberShopCostBase;
    /// gtNPCManaCostScaler: a creature's mana costs at each level, as a ratio (a spell of `spellLevel` scaled by the
    /// caster's level's over its own)
    const(float)[] npcManaCostScaler;
    /// 3.3.5a's ScalingStatDistribution.dbc and ScalingStatValues.dbc rows: heirlooms' stats by level
    /// (`dmangos.world.character.heirlooms`)
    const(ScalingStatDistributionEntry)[] scalingDistributions;
    const(ScalingStatValuesEntry)[] scalingValues; /// ditto

    /// A scaled spell's mana cost `cost` (made for `spellLevel`) for a creature of `level`; unchanged without both.
    int npcManaCost(int cost, uint spellLevel, uint level) const pure nothrow @nogc @safe
    {
        if (spellLevel == 0 || level == 0 || spellLevel > npcManaCostScaler.length || level > npcManaCostScaler.length)
            return cost;
        const own = npcManaCostScaler[spellLevel - 1], caster = npcManaCostScaler[level - 1];
        return own > 0 ? cast(int)(cost * caster / own) : cost;
    }

    /// Whether they were loaded (a 2.4.3 client's data).
    @property bool loaded() const pure nothrow @nogc @safe
    {
        return meleeCrit.length != 0;
    }

    /// The value of a class-and-level table `table` for `classId` at `level` (levels past 100 as 100).
    static float of(const(float)[] table, uint classId, uint level) pure nothrow @nogc @safe
    {
        const index = (classId - 1) * 100 + (level > 100 ? 100 : level ? level : 1) - 1;
        return index < table.length ? table[index] : 0;
    }

    /// The tables in `dir` (missing ones empty).
    static GameTables load(string dir)
    {
        import std.file : exists, read;
        import std.path : buildPath;

        static const(float)[] column(string path, uint field = 0)
        {
            if (!exists(path))
                return null;
            const data = cast(const(ubyte)[]) read(path);
            static uint word(const(ubyte)[] d, size_t at) { return d[at] | d[at + 1] << 8 | d[at + 2] << 16 | d[at + 3] << 24; }
            if (data.length < 20 || word(data, 0) != 0x43424457)
                return null;
            const rows = word(data, 4), size = word(data, 12);
            auto values = new float[rows];
            foreach (r; 0 .. rows)
            {
                const bits = word(data, 20 + r * size + field * 4);
                values[r] = *cast(const(float)*) &bits;
            }
            return values;
        }

        GameTables t;
        t.meleeCrit = column(buildPath(dir, "gtChanceToMeleeCrit.dbc"));
        t.meleeCritBase = column(buildPath(dir, "gtChanceToMeleeCritBase.dbc"));
        t.spellCrit = column(buildPath(dir, "gtChanceToSpellCrit.dbc"));
        t.spellCritBase = column(buildPath(dir, "gtChanceToSpellCritBase.dbc"));
        t.octRegenHp = column(buildPath(dir, "gtOCTRegenHP.dbc"));
        t.regenHpPerSpirit = column(buildPath(dir, "gtRegenHPPerSpt.dbc"));
        t.regenMpPerSpirit = column(buildPath(dir, "gtRegenMPPerSpt.dbc"));
        t.combatRatings = column(buildPath(dir, "gtCombatRatings.dbc"));
        t.ratingScalars = column(buildPath(dir, "gtOCTClassCombatRatingScalar.dbc"), 1); // (its first field the row's id)
        t.barberShopCostBase = column(buildPath(dir, "gtBarberShopCostBase.dbc"));
        t.npcManaCostScaler = column(buildPath(dir, "gtNPCManaCostScaler.dbc"));
        return t;
    }
}

unittest
{
    GameTables t;
    assert(t.npcManaCost(100, 10, 60) == 100, "no table: as it is");
    t.npcManaCostScaler = [1, 2, 4];
    assert(t.npcManaCost(100, 1, 3) == 400 && t.npcManaCost(100, 3, 1) == 25);
    assert(t.npcManaCost(100, 1, 70) == 100, "a level past the table: as it is");
}

/// 1.12 Spell.dbc's columns `loadEnchantCharges` reads: id, `Effect`, `EffectBaseDice`, `EffectBasePoints`,
/// `EffectMiscValue`, `Description` (enUS).
private struct EnchantSpellRow
{
    uint id;
    int[3] effect;
    int[3] baseDice;
    int[3] basePoints;
    int[3] misc;
    string description;
}

/**
 * The charges a poison's tooltip names, 0 none: 1.12's "115 charges", or a Forever realm's "$m2 charges" (an effect's
 * value, of `values`, its three effects' own).
 */
uint chargesIn(string description, const int[3] values) pure @safe
{
    import std.algorithm.searching : findSplitBefore;
    import std.ascii : isDigit;

    auto split = description.findSplitBefore(" charges");
    if (!split[1].length)
        return 0;
    const before = split[0];
    if (before.length >= 3 && before[$ - 3 .. $ - 1] == "$m" && before[$ - 1] >= '1' && before[$ - 1] <= '3')
        return values[before[$ - 1] - '1'] > 0 ? values[before[$ - 1] - '1'] : 0;
    size_t start = before.length;
    while (start > 0 && isDigit(before[start - 1]))
        --start;
    if (start < before.length)
    {
        uint n;
        foreach (c; before[start .. $])
            n = n * 10 + (c - '0');
        return n;
    }
    return 0;
}

// Instant Poison VI's 115 charges (1.12), Deadly Poison V's "$m3" (a Forever realm's: its third effect), Crippling
// Poison's none.
pure @safe unittest
{
    assert(chargesIn("instantly inflicts $11337s1 Nature damage.  115 charges.", [1, 0, 0]) == 115);
    assert(chargesIn("Stacks up to $25349u times on a single target.  $m3 charges.", [600, 0, 120]) == 120);
    assert(chargesIn("instantly inflicts $11337s1 Nature damage.  $m2 charges.", [1800, 250, 0]) == 250);
    assert(chargesIn("slowing their movement speed by $3409s1% for $3409d.", [1800, 0, 0]) == 0);
}
