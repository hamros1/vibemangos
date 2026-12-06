/**
 * Static game data from the world (`mangos`) database, which has the
 * CMaNGOS-classic schema.
 *
 * Everything is read into memory once at start-up. The `playercreateinfo_*`
 * rows are filtered (playable races and classes, items, spells, skills and
 * action buttons that exist), so a new character starts with exactly what
 * the data means it to.
 */
module dmangos.world.data.worlddata;

import dmangos.frozen : StaticMap;
import std.random : Random;

import dmangos.log;
import dmangos.mysql : Column, MySqlConnection, Row;
import dmangos.world.objects.movement : Position;
import dmangos.world.data.clientdata : ClientData, maskOf, maxSkillStep, playableClassMask, playableRaceMask;
import dmangos.world.creatures.eventai : EventAiData;
import dmangos.world.creatures.pet : PetData;
import dmangos.world.creatures.dbscripts : DbScriptData;
import dmangos.world.data.worldstateexpression : WorldStateExpressions;
import dmangos.world.character.reputation : Spillover;
import dmangos.world.creatures.creature : CreatureAddon, CreatureClassStats, CreatureSpawn, CreatureTemplate, classStatsKey,
    creatureTemplateQuery, parseAddonAuras;
import dmangos.world.objects.gameobject : GameObjectSpawn, GameObjectTemplate, GameObjectType;
import dmangos.world.instances.bgqueue : BattlegroundTemplate, BattlegroundType;
import dmangos.world.character.enchantments : EnchantmentEffect, EnchantmentType, RandomEnchantment;
import dmangos.world.events.gameevents : GameEvent, ScheduleType;
import dmangos.world.creatures.linking : CreatureLinks, Formation;
import dmangos.world.core.grid : cellKeyAt;
import dmangos.world.creatures.motion : MotionType, WaypointNode, WaypointStore;
import dmangos.world.character.loot : lootColumns, lootRow, LootStore, LootStores;
import dmangos.world.creatures.npcdata : BroadcastText, NpcData;
import dmangos.scripting.api : Location, Waypoint;
import dmangos.world.objects : HighGuid, makeGuid, temporaryCounterStart;
import dmangos.world.character.quests : AreaSpell, QuestData, QuestPhaseState, QuestSpawnPhase;
import dmangos.world.spells : SpellData;

/// 3.3.5a's reward of an achievement (`achievement_reward`): its title (`CharTitles.dbc`), by side, and its letter:
/// an item from creature `sender` with its subject and text, or a `MailTemplate.dbc` letter.
struct AchievementReward
{
    uint[2] titles; /// the Alliance's, the Horde's
    uint item;
    uint sender;
    string subject;
    string body;
    uint mailTemplate;
}

/// 3.3.5a's area of a quest on the world map (`quest_poi`): its objective (-1 where it is handed in), where, and its
/// outline in world coordinates (`quest_poi_point`).
struct QuestPoi
{
    uint id;
    int objectiveIndex;
    uint mapId, worldMapAreaId, floor, priority, flags;
    int[2][] points;
}

/// The `item_template` fields the character screen and character creation use.
struct ItemTemplate
{
    uint entry;
    uint itemClass;
    uint subClass;
    uint displayId;
    uint flags;
    uint buyCount;
    ubyte inventoryType;
    uint allowableClass;
    uint allowableRace;
    uint requiredLevel;
    uint requiredSkill;
    uint requiredSkillRank;
    uint requiredSpell;
    uint requiredHonorRank;
    uint requiredReputationFaction;
    uint requiredReputationRank;
    int maxCount;
    uint stackable;
    uint containerSlots;
    int[5] spellCharges;
    uint[5] spellCategory;
    uint bonding;
    uint randomProperty;
    uint maxDurability;
    uint bagFamily;
    uint duration;
    uint randomSuffix;   /// 2.4.3's `RandomSuffix`: its `item_enchantment_template` list of suffixes (0: none)
    ItemDetails details; /// what only `SMSG_ITEM_QUERY_SINGLE_RESPONSE` and stats use
    /// 3.3.5a's (0 before): `Flags2` (1 Horde only, 2 Alliance only), an heirloom's scaling (`ScalingStatDistribution`
    /// and `ScalingStatValue`), its limit category (`ItemLimitCategory.dbc`) and the holiday it is usable in
    uint flags2, scalingDistribution, scalingValue, limitCategory, holiday;

    /// 3.3.5a: whether a character of the Alliance (`alliance`) or the Horde may have it (`Flags2` 1: the Horde's
    /// only, 2: the Alliance's: the Horde's and the Alliance's tabards, mounts, PvP rewards). Every item before.
    bool sideAllows(bool alliance) const pure nothrow @nogc @safe
    {
        return !(flags2 & (alliance ? 1 : 2));
    }

    /// Shorthand for tests and the character screen: only looks.
    static ItemTemplate display(uint displayId, ubyte inventoryType) pure nothrow @safe
    {
        ItemTemplate item;
        item.displayId = displayId;
        item.inventoryType = inventoryType;
        item.stackable = 1;
        item.allowableClass = uint.max;
        item.allowableRace = uint.max;
        return item;
    }
}

/// One of an item's stat bonuses (`stat_typeN`, `stat_valueN`).
struct ItemStat
{
    uint type;  /// which stat
    int value;
}

/// One of an item's damage ranges (`_Damage`).
struct ItemDamage
{
    float min = 0;
    float max = 0;
    uint school;
}

/// One of an item's spells (`spellid_N` and its columns), apart from the charges and category kept in `ItemTemplate`.
struct ItemSpell
{
    uint id;
    uint trigger;
    int cooldown = -1;         /// -1: use the spell's own
    int categoryCooldown = -1; /// -1: use the spell's own
    float ppmRate = 0;         /// `spellppmRate`: procs a minute of a chance-on-hit spell; 0: the spell's chance
}

/// The rest of `item_template`.
struct ItemDetails
{
    string name;
    uint quality;
    uint buyPrice;
    uint sellPrice;
    uint itemLevel;
    uint requiredCityRank;
    ItemStat[10] stats;
    ItemDamage[5] damage;
    uint armor;
    uint[6] resistances; /// holy, fire, nature, frost, shadow, arcane
    uint delay;          /// milliseconds between swings
    uint ammoType;
    float rangedModRange = 0;
    ItemSpell[5] spells;
    string description;
    uint pageText;
    uint languageId;
    uint pageMaterial;
    uint startQuest;
    uint lockId;
    uint minMoneyLoot;      /// what opening it gives in money, from ...
    uint maxMoneyLoot;      /// ... to
    int material;
    uint sheath;
    uint block;
    uint itemSet;
    uint area;
    uint map;
    uint disenchantId;      /// `DisenchantID`: its `disenchant_loot_template`; 0: it cannot be disenchanted
    uint extraFlags;        /// `ExtraFlags` (CMaNGOS's own): 0x01 its duration runs while logged out too
    // 2.4.3's (none on 1.12)
    uint totemCategory;     /// `TotemCategory`: the tool it counts as (`TotemCategory.dbc`)
    uint[3] socketColor;    /// `socketColor_N`: its sockets' colours (1 meta, 2 red, 4 yellow, 8 blue)
    uint[3] socketContent;  /// `socketContent_N`
    uint socketBonus;       /// `socketBonus`: the enchantment its sockets give, all filled to their colours
    uint gemProperties;     /// `GemProperties`: a gem's (`GemProperties.dbc`)
    int requiredDisenchantSkill = -1; /// `RequiredDisenchantSkill` (-1: it cannot be disenchanted)
    float armorDamageModifier = 0;    /// `ArmorDamageModifier`
}

/**
 * `item_template` columns read into `ItemDetails`, with the field each goes
 * to. Built at compile time; the loader below is generated from it.
 */
private enum string[2][] itemDetailColumns = () {
    import std.conv : to;

    string[2][] columns = [["name", "name"], ["quality", "quality"], ["buy_price", "buyPrice"],
        ["sell_price", "sellPrice"], ["item_level", "itemLevel"], ["required_city_rank", "requiredCityRank"]];
    foreach (i; 0 .. 10)
        columns ~= [["stat_type_" ~ to!string(i + 1), "stats[" ~ to!string(i) ~ "].type"],
            ["stat_value_" ~ to!string(i + 1), "stats[" ~ to!string(i) ~ "].value"]];
    foreach (i; 0 .. 5)
        columns ~= [["damage_min_" ~ to!string(i + 1), "damage[" ~ to!string(i) ~ "].min"],
            ["damage_max_" ~ to!string(i + 1), "damage[" ~ to!string(i) ~ "].max"],
            ["damage_type_" ~ to!string(i + 1), "damage[" ~ to!string(i) ~ "].school"]];
    columns ~= ["armor", "armor"];
    foreach (i, school; ["holy", "fire", "nature", "frost", "shadow", "arcane"])
        columns ~= [school ~ "_resistance", "resistances[" ~ to!string(i) ~ "]"];
    columns ~= [["delay", "delay"], ["ammo_type", "ammoType"], ["ranged_mod_range", "rangedModRange"]];
    foreach (i; 0 .. 5)
        columns ~= [["spell_" ~ to!string(i + 1), "spells[" ~ to!string(i) ~ "].id"],
            ["spell_trigger_" ~ to!string(i + 1), "spells[" ~ to!string(i) ~ "].trigger"],
            ["spell_cooldown_ms_" ~ to!string(i + 1), "spells[" ~ to!string(i) ~ "].cooldown"],
            ["spell_category_cooldown_ms_" ~ to!string(i + 1), "spells[" ~ to!string(i) ~ "].categoryCooldown"],
            ["spell_ppm_rate_" ~ to!string(i + 1), "spells[" ~ to!string(i) ~ "].ppmRate"]];
    columns ~= [["description", "description"], ["page_text", "pageText"], ["language_id", "languageId"],
        ["page_material", "pageMaterial"], ["start_quest", "startQuest"], ["lock_id", "lockId"],
        ["min_money_loot", "minMoneyLoot"], ["max_money_loot", "maxMoneyLoot"],
        ["material", "material"], ["sheath", "sheath"], ["block", "block"], ["item_set", "itemSet"],
        ["area", "area"], ["map", "map"], ["disenchant_id", "disenchantId"], ["extra_flags", "extraFlags"]];
    static if (imported!"dmangos.clientversion".isTbc)
    {
        columns ~= ["totem_category", "totemCategory"];
        foreach (i; 0 .. 3)
            columns ~= [["socket_color_" ~ to!string(i + 1), "socketColor[" ~ to!string(i) ~ "]"],
                ["socket_content_" ~ to!string(i + 1), "socketContent[" ~ to!string(i) ~ "]"]];
        columns ~= [["socket_bonus", "socketBonus"], ["gem_properties", "gemProperties"],
            ["required_disenchant_skill", "requiredDisenchantSkill"], ["armor_damage_modifier", "armorDamageModifier"]];
    }
    return columns;
}();

/// The statement that reads `itemDetailColumns`, entry first.
private enum itemDetailQuery = () {
    import std.algorithm.iteration : map;
    import std.array : join;

    return "SELECT id, " ~ itemDetailColumns.map!(column => column[0]).join(", ") ~ " FROM item_def";
}();

static assert(itemDetailColumns.length == 6 + 20 + 15 + 7 + 3 + 25 + 16
    + (imported!"dmangos.clientversion".isTbc ? 11 : 0));

/// A `skill_discovery` row: recipe `spell` found, by `chance` percent, crafting `requiredSpell` (0: any discovery craft
/// of the recipe's skill line).
struct SkillDiscovery
{
    uint spell;
    uint requiredSpell;
    float chance;
    uint requiredSkillValue; /// 3.3.5a's: the craft's skill at least this (0: any)
}

/// A `skill_extra_item` row: up to `maxCount` more of a craft's item, by `chance` percent, for one who knows
/// `specialization`.
struct SkillExtraItem
{
    uint specialization;
    float chance;
    uint maxCount;
}

/// `creature_model_info`: a model's size.
struct ModelInfo
{
    float boundingRadius = 0;
    float combatReach = 0;
    ubyte gender;
}

/// An item a new character starts with (`playercreateinfo_item`).
struct CreateItem
{
    uint itemId;
    uint amount;
}

/// A `playercreateinfo_skills` entry, checked against `SkillRaceClassInfo.dbc`.
struct CreateSkill
{
    uint skillId;
    uint step;
}

/// An action button a new character starts with (`playercreateinfo_action`).
struct CreateAction
{
    ubyte button;
    uint action;
    ubyte type;
}

/// Where a spell sends its target (`spell_target_position`, for `TARGET_TABLE_X_Y_Z_COORDINATES`).
struct SpellTarget
{
    uint map;
    Position at;
}

/// A `spell_script_target` row, including the effects excluded for this entry.
private struct SpellScriptTargetRow
{
    @Column("spell_id") uint entry;
    ubyte type;
    @Column("target_id") uint targetEntry;
    @Column("inverse_effect_mask") uint inverseEffectMask;
}

struct SpellScriptObject
{
    uint entry;
    uint inverseEffectMask;
}

/// A `spell_target_position` row.
private struct SpellTargetRow
{
    @Column("spell_id") uint id;
    @Column("target_map") uint map;
    @Column("target_x") float x;
    @Column("target_y") float y;
    @Column("target_z") float z;
    @Column("target_orientation") float orientation;
}

/// `player_levelstats`: strength, agility, stamina, intellect, spirit.
struct LevelStats
{
    uint[5] stats;
}

/// `player_classlevelstats`
struct ClassLevelStats
{
    uint baseHealth;
    uint baseMana;
}

/// Everything a new character of one race and class starts with.
struct PlayerInfo
{
    uint map;
    uint zone;
    float x = 0;
    float y = 0;
    float z = 0;
    float orientation = 0;
    CreateItem[] items;
    CreateSkill[] skills;
    uint[] spells;
    CreateAction[] actions;
    LevelStats[] levelStats; /// index = level - 1
}

/// Highest level the stats tables are read for (1.12 data stops at 60; up to 255 accepted).
enum maxLevel = 255;

/// An `areatrigger_teleport` row: where an area trigger takes a player, and who may go.
struct AreaTriggerTeleport
{
    uint id;
    string name;
    uint requiredLevel;
    uint requiredItem;
    uint requiredItem2;
    uint requiredQuest;
    uint targetMap;
    float x = 0;
    float y = 0;
    float z = 0;
    float orientation = 0;
    string failedText;   /// `status_failed_text`, shown when a requirement is not met
    uint conditionId;
    uint heroicKey, heroicKey2;   /// 2.4.3's `heroic_key`, `heroic_key2`: either is needed in heroic difficulty
    uint requiredQuestHeroic;     /// 2.4.3's `required_quest_done_heroic`: its quest in heroic difficulty
}

/// `game_tele`: a named place for `.tele`.
struct GameTele
{
    float x = 0;
    float y = 0;
    float z = 0;
    float orientation = 0;
    uint map;
    string name;
}

/// The columns of `AreaTriggerTeleport`.
enum areaTriggerTeleportQuery = "SELECT area_trigger_id, IFNULL(name, ''), required_level, required_item, required_item_2, "
    ~ "required_quest_id, target_map, target_x, target_y, target_z, target_orientation, "
    ~ "IFNULL(failed_text, ''), condition_id, "
    ~ (imported!"dmangos.clientversion".isTbc ? "required_item_heroic, required_item_heroic_2, required_quest_id_heroic" : "0, 0, 0")
    ~ " FROM area_trigger_teleport";

/// The columns of `GameTele`.
enum gameTeleQuery = "SELECT x, y, z, orientation, map, name FROM teleport_location ORDER BY id";

package enum creatureSpawnQuery = "SELECT id, def_id, map, x, y, z, orientation, "
    ~ "respawn_min_seconds, wander_distance, movement_type, respawn_max_seconds, " ~ (imported!"dmangos.clientversion".isTbc ? "spawn_mask" : "1")
    ~ " FROM creature_spawn";
package enum gameObjectSpawnQuery = "SELECT id, def_id, map, x, y, z, orientation, "
    ~ "rotation_0, rotation_1, rotation_2, rotation_3, respawn_min_seconds, " ~ (imported!"dmangos.clientversion".isTbc ? "spawn_mask" : "1")
    ~ " FROM gameobject_spawn";

package GameObjectSpawn gameObjectSpawnFromRow(const ref Row row)
{
    GameObjectSpawn spawn;
    spawn.guid = row.get!uint(0);
    spawn.entry = row.get!uint(1);
    spawn.map = row.get!uint(2);
    spawn.x = row.get!float(3);
    spawn.y = row.get!float(4);
    spawn.z = row.get!float(5);
    spawn.orientation = row.get!float(6);
    foreach (i; 0 .. 4)
        spawn.rotation[i] = row.get!float(7 + i);
    spawn.respawnSeconds = row.get!int(11);
    spawn.spawnMask = cast(ubyte) row.get!uint(12);
    return spawn;
}

/// See the module documentation.
/// A graveyard (`WorldSafeLocs.dbc`) for an area, zone or map, and for which team.
struct GraveyardLink
{
    uint safeLoc;
    uint team;   /// 0: both, otherwise ALLIANCE (469) or HORDE (67)
}

/// The key graveyards are linked by: an area or zone id (`linkKind` 0) or a map id (`linkKind` 1).
uint graveyardLinkKey(uint location, uint linkKind) pure nothrow @nogc @safe
{
    return location | linkKind << 31;
}

/// What killing a creature does to two factions' reputations.
struct OnKillReputation
{
    uint[2] faction;
    int[2] maxStanding;    /// the rank it gives reputation up to
    bool[2] teamAward;     /// the faction's team gets half as much
    int[2] value;
    bool teamDependent;    /// the first for the Alliance only, the second for the Horde
}

/// An instance's ghost entrance: where on which map a ghost of an instance comes back out.
struct GhostEntrance
{
    int map = -1;
    float x = 0, y = 0;
}

/// A `game_event_mail` row: a templated letter from a creature to the characters of some races (and who did a quest).
struct EventMail
{
    uint raceMask;
    uint quest;          /// 0: any; else only those rewarded for it
    uint mailTemplate;   /// `MailTemplate.dbc` (its items: `mail_loot_template`)
    uint sender;         /// the creature entry it comes from
}

/// A `mail_level_reward` row: the letter a race's players get on reaching its level.
struct LevelRewardMail
{
    uint raceMask;
    uint mailTemplate;   /// `MailTemplate.dbc` (its items: `mail_loot_template`)
    uint sender;         /// the creature entry it comes from
}

/// A `creature_spell_list` row: a spell a creature casts in a fight, its target, its chance, and its timers (milliseconds).
struct SpellListEntry
{
    uint spell;
    uint flags;          /// 2: its main ranged attack (the creature keeps its distance)
    int targetId;        /// `creature_spell_targeting`
    uint availability;   /// percent chance it is used at all in a fight
    uint probability;    /// its weight among those ready (0: cast whenever ready, first)
    uint initialMin, initialMax, repeatMin, repeatMax;
    uint worldStateExpression;
    UnitCondition self, target; /// its combat condition's tests of the caster and of its victim (none: no test)
    EnemyCount[2] enemies;      /// its combat condition's counts of the enemies it fights that meet a test
    bool anyEnemyCount;         /// either count, not both (`enemy_condition_logic` 1)
}

/// How many of the enemies a creature fights meet `unit`, compared with `count` by `op` (as `UnitCondition`'s; 0: no
/// count): `combat_condition`'s enemy counts.
struct EnemyCount
{
    UnitCondition unit;
    uint op, count;

    /// Whether `n` enemies meeting it satisfy it.
    bool holds(uint n) const
    {
        switch (op)
        {
        case 1: return n == count;
        case 2: return n != count;
        case 3: return n < count;
        case 4: return n <= count;
        case 5: return n > count;
        case 6: return n >= count;
        default: return true;
        }
    }
}

/**
 * Up to eight tests of a unit (`unit_condition`, the client's later UnitCondition): a variable, a comparison (1 =,
 * 2 !=, 3 <, 4 <=, 5 >, 6 >=) and a value; all of them must hold, or any one with flag 1. No tests: it holds.
 */
struct UnitCondition
{
    uint flags;
    uint[8] variable, op;
    int[8] value;

    /// Whether it holds, `of` giving a variable's value for the unit against the value tested (false: one not known
    /// here, which holds). An aura's variable is the spell tested while the unit has its aura.
    bool holds(scope bool delegate(uint variable, long tested, out long value) of) const
    {
        bool any, all = true, tested;
        foreach (i; 0 .. 8)
        {
            if (!variable[i] || !op[i])
                continue;
            const long want = value[i];
            long have;
            if (!of(variable[i], want, have))
                continue;
            bool met;
            switch (op[i])
            {
            case 1: met = have == want; break;
            case 2: met = have != want; break;
            case 3: met = have < want; break;
            case 4: met = have <= want; break;
            case 5: met = have > want; break;
            case 6: met = have >= want; break;
            default: continue;
            }
            tested = true;
            any |= met;
            all &= met;
        }
        return !tested || ((flags & 1) ? any : all);
    }
}

unittest
{
    // Rokmar's Enrage (unit condition 728): below 20% health.
    UnitCondition below20;
    below20.variable[0] = 12, below20.op[0] = 3, below20.value[0] = 20;
    uint health;
    bool of(uint v, long, out long x) { if (v != 12) return false; x = health; return true; }
    health = 99;
    assert(!below20.holds(&of));
    health = 19;
    assert(below20.holds(&of));
    // Either of two mechanics (flag 1); a variable not known holds.
    UnitCondition either;
    either.flags = 1;
    either.variable[0 .. 2] = [12, 13], either.op[0 .. 2] = [1, 1], either.value[0 .. 2] = [50, 60];
    health = 50;
    assert(either.holds(&of));
    health = 40;
    assert(!either.holds(&of));
    UnitCondition unknown;
    unknown.variable[0] = 33, unknown.op[0] = 1, unknown.value[0] = 1;
    assert(unknown.holds(&of));
}

unittest
{
    // Yor's Stomp (combat condition 721): more than 0 enemies within 10 yards (unit condition 601: range < 10).
    EnemyCount near;
    near.unit.variable[0] = 39, near.unit.op[0] = 3, near.unit.value[0] = 10;
    near.op = 5;
    assert(!near.holds(0) && near.holds(1) && near.holds(3));
    EnemyCount none;
    assert(none.holds(0), "no count: it holds");
    EnemyCount exactly = EnemyCount(UnitCondition.init, 1, 2);
    assert(exactly.holds(2) && !exactly.holds(1));
}

/// A `page_text` row: a page's text, and the page after it (0: the last).
struct PageText
{
    string text;
    uint next;
}

/// A `game_event_creature_data` row: while `event` is on, its spawn is of another entry, model or equipment, and has a spell's auras.
struct EventCreature
{
    ushort event;
    uint entry;     /// 0: its own
    uint model;     /// 0: its entry's
    uint equipment; /// 0: its entry's
    uint spell;     /// auras it has meanwhile (a transformation, a costume)
}

/// A ship or zeppelin: its game object template, a round's length in milliseconds and its schedule.
struct Ship
{
    import dmangos.world.objects.transports : KeyFrame;

    uint entry;
    string name;
    uint period;
    KeyFrame[] frames;
    uint minimumPeriod;
}

/// A row of `world_safe_locs`.
struct SafeLocation
{
    uint map;
    float x = 0, y = 0, z = 0, orientation = 0;
}

/// A `creature_spawn_data_template` row: what a spawn bound to it has instead of its template's (-1 and 0: its
/// template's), and the relay it starts as it comes into the world (CMaNGOS's `CreatureSpawnTemplate`).
struct SpawnDataTemplate
{
    long npcFlags = -1, unitFlags = -1;
    uint faction, modelId;
    int equipmentId = -1; /// -1 its template's; 0 none
    uint curHealth, curMana;
    uint spawnFlags;      /// run (1), hover (2), gravity off (4): `SPAWN_FLAG_*`
    uint relayId;
}

final class WorldData
{
    /// 3.3.5a's quest experience by quest level and difficulty (`QuestXP.dbc`; `dmangos.world.character.quests.questXp`).
    uint[10][] questXpTable;

    /// 2.4.3's game tables, from the client data (`ClientData.tables`): what the players' stats read.
    imported!"dmangos.world.data.clientdata".GameTables gameTables;
    /// 2.4.3: TBC-DB's `spell_group_spell`, a spell's groups, and `spell_group`'s rule of each (1: one of the group
    /// on a unit; 2: one from each caster): what stacks (CMaNGOS-tbc `SpellMgr::LoadSpellGroups`).
    uint[][uint] spellGroups;
    /// ditto
    ubyte[uint] spellGroupRules;
    enum holdsStaticData = true; // `dmangos.frozen.freezeAll` goes into it

    StaticMap!(uint, ItemTemplate) items;               /// by entry
    ubyte[uint] creatureFamilies;           /// `creature_template.Family`, by entry; every creature is present
    ubyte[uint] currencyBits;               /// 3.3.5a: a currency item's known-currency bit (from 1), by item
    uint[uint] heroicEntries;               /// 2.4.3's `creature_template.HeroicEntry`: a heroic copy's template, by entry
    PlayerInfo[ushort] playerInfo;          /// by `raceClassKey`
    ClassLevelStats[][uint] classLevelStats; /// by class, index = level - 1
    bool[dstring] reservedNames;            /// lower-cased
    SpellData spells;
    uint[] xpForNextLevel;                  /// `player_xp_for_level`, index = level
    uint[uint] baseXp;                      /// `exploration_basexp`, by level
    StaticMap!(uint, ModelInfo) models;                 /// `creature_model_info`, by display id
    AreaTriggerTeleport[uint] areaTriggers; /// `areatrigger_teleport`, by trigger id
    GameTele[] teleports;                   /// `game_tele`, in id order
    SpellTarget[uint] spellTargets;         /// `spell_target_position`: where a spell sends its target, by spell
    bool[uint] spellFacing;                 /// `spell_facing`: spells whose target must be in front of the caster
    int[uint] spellConeDegrees;              /// `spell_cone`: signed angle by first spell rank
    /// `spell_script_target` (type 1, living creatures): the creatures of these entries a spell's
    /// `TARGET_UNIT_SCRIPT_NEAR_CASTER` means, by spell.
    uint[][uint] spellScriptTargets;
    uint[uint][uint] spellScriptTargetMasks; /// excluded effects by spell and creature entry
    SpellScriptObject[][uint] spellScriptObjects; /// named game objects and their excluded effects, by spell
    bool[uint] taverns;                     /// `areatrigger_tavern`: the inns' area triggers

    StaticMap!(uint, CreatureTemplate) creatureTemplates;       /// by entry
    StaticMap!(uint, GameObjectTemplate) gameObjectTemplates;   /// by entry
    CreatureSpawn[] creatureSpawns;                 /// every spawn (`pools` says which pooled ones are up)
    GameObjectSpawn[] gameObjectSpawns;             /// ditto
    size_t[][ulong][uint] creatureCells;            /// map -> cell key -> indexes into `creatureSpawns`
    size_t[][ulong][uint] gameObjectCells;          /// ditto, into `gameObjectSpawns`
    StaticMap!(uint, CreatureAddon) creatureAddons;             /// `creature_addon`, by spawn guid
    StaticMap!(uint, CreatureAddon) creatureTemplateAddons;     /// `creature_template_addon`, by entry
    /// `creature_spawn_data_template`, by its id: what a spawn bound to it (`creature_spawn_data`) has instead of its
    /// template's (CMaNGOS's `CreatureSpawnTemplate`).
    SpawnDataTemplate[uint] spawnDataTemplates;
    uint[uint] spawnDataOf; /// `creature_spawn_data`: a spawn's guid -> its `spawnDataTemplates` id
    uint[uint] gameObjectAddonStates; /// `gameobject_addon.state` (0 open, 1 shut) of the spawns that set one
    /// `item_required_target`, by item: the creatures (alive: type 1; dead: 2) it may be used on, if any are named
    /// (CMaNGOS's `IsTargetValidForItemUse`: the Muisek vessels, the Exiles' charms).
    uint[2][][uint] itemRequiredTargets;
    /// `creature_immunities` set 0, by entry: what a creature is immune to as it is made (`Creature.immunitySet`).
    imported!"dmangos.world.combat".Immunities[uint] creatureImmunities;
    uint[3][uint] creatureEquipment;                /// `creature_equip_template`: item entries, by id
    CreatureClassStats[uint] creatureClassStats;    /// by `classStatsKey`
    NpcData npcs;                                   /// gossip, texts, trainers, vendors
    LootStores loot;                                /// `creature_loot_template`, `reference_loot_template`
    QuestData quests;                               /// `quest_template` and who gives and takes back each
    AreaSpell[][uint] areaSpells;                     /// zone or area -> the spells it gives or allows (`area_spell`)
    SkillDiscovery[] skillDiscoveries;               /// 2.4.3's recipes found by crafting (`skill_discovery`)
    SkillExtraItem[uint] skillExtraItems;            /// 2.4.3's specialists' extra yields, by craft (`skill_extra_item`)
    bool[uint] areaBoundSpells;                       /// the spells with `area_spell` rows: elsewhere their auras end
    QuestSpawnPhase[][ulong] questSpawnPhases;        /// spawn GUID without its template entry -> all required quest stages
    uint[ulong] spawnPhaseMasks;                      /// spawn GUID without its entry -> its phases, if not just 1
    GraveyardLink[][uint] graveyards;               /// `game_graveyard_zone`, by `graveyardLinkKey`
    BattlegroundTemplate[ubyte] battlegroundTemplates;  /// `battleground_template`, by type
    BattlegroundType[uint] battlemasters;           /// `battlemaster_entry`: a creature entry's battleground
    SafeLocation[uint] safeLocations;               /// `world_safe_locs` (with the facing the DBC lacks)
    ubyte[2][uint] creatureBattleEvents;            /// `creature_battleground`: a spawn's battleground event
    RandomEnchantment[][uint] randomProperties;     /// `item_enchantment_template`, by an item's `RandomProperty`
    short[uint] creatureGameEvents;                 /// `game_event_creature`: a spawn's game event (negative: away while it is on)
    EventCreature[][uint] eventCreatures;           /// `game_event_creature_data`: how events change spawns, by spawn
    short[uint] gameObjectGameEvents;               /// `game_event_gameobject`: ditto
    GameEvent[] gameEvents;                         /// `game_event` and `game_event_time`
    EventMail[][short] gameEventMails;              /// `game_event_mail`: by event (negative: sent as it ends)
    LevelRewardMail[][uint] levelRewardMails;       /// `mail_level_reward`: by level
    ushort[][uint] questGameEvents;                 /// `game_event_quest`: the events a quest is given during
    CreatureLinks creatureLinks;                    /// `creature_linking` and `creature_linking_template`
    /// Selected gated spawns, by map. The indices refer to creatureSpawns and gameObjectSpawns.
    struct ConditionalSpawns
    {
        size_t[] creatures, objects;
    }
    ConditionalSpawns[uint] conditionalSpawns;
    SpawnGroupCondition[uint][2] spawnConditions;
    WorldStateExpressions worldStateExpressions;
    uint[] annoraScorpidSpawns;
    uint[uint][uint] encounterCreatureById, encounterCreatureByWorldState;

    Formation[uint] formations;                     /// `spawn_group_formation`, by spawn group
    uint[2][uint] formationSlots;                   /// a formation member's spawn -> (its group, its slot)
    uint[3][uint] propertyEnchantments;             /// a random property's enchantments (`ItemRandomProperties.dbc`)
    /// 2.4.3: a random suffix's enchantments and their percents of the item's factor (`ItemRandomSuffix.dbc`), and
    /// the factors by item level (`RandPropPoints.dbc`: epic, rare, uncommon, five slots each)
    uint[3][uint] suffixEnchantments, suffixPercents;
    /// ditto
    uint[15][uint] propertyPoints;
    EnchantmentEffect[3][uint] enchantmentEffects;  /// an enchantment's effects (`SpellItemEnchantment.dbc`)
    uint[uint] enchantmentVisuals; /// an enchantment's glow on its item (`SpellItemEnchantment.dbc`'s visual), when it has one
    /// 2.4.3: a meta gem's enchantment's condition (`SpellItemEnchantmentCondition.dbc`), by enchantment
    imported!"dmangos.world.data.clientdata".EnchantmentConditionEntry[uint] enchantmentConditions;
    /// 3.3.5a's (`SpellItemEnchantment.dbc`): the skill line, its value and the level an enchantment works from
    uint[3][uint] enchantmentRequirements;
    /// 2.4.3: a gem's colour (1 meta, 2 red, 4 yellow, 8 blue: `GemProperties.dbc`), by its enchantment
    uint[uint] gemColors;
    /// 2.4.3: the enchantments of the gems one may wear only once (`ITEM_FLAG_UNIQUE_EQUIPPED`)
    bool[uint] uniqueGemEnchantments;
    float[uint] enchantProcRates;
    Ship[] ships;                                   /// `transports`: the ships and zeppelins, with their schedules
    PageText[uint] pageTexts;                       /// `page_text`: books', letters' and plaques' pages, by id
    uint[4][uint] creatureControlSpells;          /// The four default charm-bar spells. Totems use the first.
    SpellListEntry[][uint] creatureSpellLists;      /// `creature_spell_list`: by list, in position order                   /// `spell_proc_item_enchant`: an enchantment proc's procs a minute, by spell
    ubyte[2][uint] gameObjectBattleEvents;          /// `gameobject_battleground`: ditto
    string[uint] serverStrings;                     /// `mangos_string`'s default texts
    GhostEntrance[uint] ghostEntrances;             /// `instance_template`'s ghost entrances, by instance map
    uint[uint] instanceMaxPlayers;                  /// `instance_template.maxPlayers`, by instance map
    bool[uint] instanceMountAllowed;                /// `instance_template.mountAllowed`: dungeons one may ride in
    int[uint] fishingBaseSkill;                     /// `skill_fishing_base_level`: area or zone -> skill to fish there
    uint[uint] instanceResetDays;                   /// `instance_template.reset_delay` (a raid's lockout), by map
    uint[uint] itemLimitHave;                       /// 3.3.5a's `ItemLimitCategory.dbc`: how many of one to have, by id
    uint[2][uint] killCredits;                      /// `creature_def.kill_credit_*`: the kinds a kill counts as too
    bool[uint] prismaticEnchantments;               /// 3.3.5a: the enchantments that add a socket (type 8)
    uint[3][][uint] spellClicks;                    /// `spell_click`, by creature: spell, cast flags, user type
    QuestPoi[][uint] questPois;                     /// 3.3.5a's `quest_poi` with its points, by quest
    AchievementReward[uint] achievementRewards;     /// 3.3.5a's `achievement_reward`, by achievement
    WaypointStore waypoints;                        /// `creature_movement` and `creature_movement_template`
    PoolChooser pools;                              /// `pool_*`: which pooled spawns are up now (null: none pooled)
    EventAiData eventAi;                            /// `creature_ai_scripts`, by creature entry
    PetData pets;                                   /// `pet_levelstats`, `petcreateinfo_spell`, `pet_name_generation`
    string[uint] creatureScriptNames;               /// `creature_template.ScriptName`, by entry (docs/SCRIPTING.md)
    string[uint] instanceScriptNames;               /// `instance_template.ScriptName`, by map
    string[uint] gameObjectScriptNames;             /// `gameobject_template.ScriptName`, by entry
    string[uint] spellScriptNames;                  /// `spell_scripts`, by spell
    string[uint] areaTriggerScriptNames;            /// `scripted_areatrigger`, by trigger
    string[uint] eventScriptNames;                  /// `scripted_event_id`, by event
    string[uint] itemScriptNames;                   /// `item_template.ScriptName`, by entry
    string[uint] worldScriptNames;                  /// `world_template.ScriptName`, by map
    Waypoint[][uint] escortPaths;                   /// `script_waypoint` (path 0), by creature entry
    BroadcastText[int] scriptTexts;                 /// `script_texts`, by (negative) entry
    uint[int] scriptTextSounds;                     /// their sounds
    DbScriptData dbScripts;
    import dmangos.world.events.weather : ZoneChances;
    ZoneChances[uint] weatherChances;               /// `game_weather`, by zone                         /// `dbscripts_on_*`
    OnKillReputation[uint] onKillReputation;        /// `creature_onkill_reputation`, by creature entry
    Spillover[uint] spillovers;                     /// `reputation_spillover_template`, by faction
    float[3][uint] reputationRates;                 /// `reputation_reward_rate`: quest, kill, spell rates by faction

    ///
    this()
    {
        npcs = new NpcData;
        waypoints = new WaypointStore;
        quests = new QuestData;
        eventAi = new EventAiData;
        dbScripts = new DbScriptData;
        loot = LootStores.create();
        creatureLinks = new CreatureLinks;
    }

    /**
     * A trigger that leads into `map` from another map, whose
     * requirements are those of entering the map.
     */
    const(AreaTriggerTeleport)* mapEntranceTrigger(uint map, const ClientData client) const
    {
        foreach (id, ref trigger; areaTriggers)
            if (trigger.targetMap == map)
                if (const entry = client.areaTriggers.lookup(id))
                    if (entry.mapId != map)
                        return &trigger;
        return null;
    }

    /**
     * The place called `name` (any case), or else the first whose name
     * contains it; null if none.
     */
    const(GameTele)* findTeleport(string name) const
    {
        import std.algorithm.searching : canFind;
        import std.uni : toLower;

        const wanted = name.toLower;
        const(GameTele)* partial;
        foreach (ref tele; teleports)
        {
            const lowered = tele.name.toLower;
            if (lowered == wanted)
                return &tele;
            if (partial is null && lowered.canFind(wanted))
                partial = &tele;
        }
        return partial;
    }

    /// The experience a character of `level` needs for the next level; 0 if unknown.
    uint xpForLevel(uint level) const
    {
        return level < xpForNextLevel.length ? xpForNextLevel[level] : 0;
    }

    /// Key into `playerInfo`.
    static ushort raceClassKey(ubyte race, ubyte classId) pure nothrow @nogc @safe
    {
        return cast(ushort)(race << 8 | classId);
    }

    /// Whether a character of this race and class may exist (it has create info).
    bool isValidRaceClass(ubyte race, ubyte classId) const
    {
        return (raceClassKey(race, classId) in playerInfo) !is null;
    }

    /// What a new character of this race and class starts with; null if it may not exist.
    const(PlayerInfo)* createInfo(ubyte race, ubyte classId) const
    {
        return raceClassKey(race, classId) in playerInfo;
    }

    /// A race and class's stats for a level, falling back to the highest level known.
    LevelStats levelStats(ubyte race, ubyte classId, uint level) const
    {
        import std.algorithm.comparison : min;

        if (auto player = createInfo(race, classId))
        {
            if (player.levelStats.length == 0 || level == 0)
                return LevelStats.init;
            return player.levelStats[min(level, player.levelStats.length) - 1];
        }
        return LevelStats.init;
    }

    /// A class's base health and mana for a level, falling back to the highest level known.
    ClassLevelStats classStats(ubyte classId, uint level) const
    {
        import std.algorithm.comparison : min;

        const table = classLevelStats.get(classId, null);
        if (table.length == 0 || level == 0)
            return ClassLevelStats.init;
        return table[min(level, table.length) - 1];
    }

    /// 2.4.3's spell groups (`spellGroups`); not group 21, "Alcohol Vanilla-only".
    private void loadSpellGroups(MySqlConnection world)
    {
        enum uint vanillaOnly = 21;
        foreach (row; world.query!"SELECT id, rule FROM spell_group"())
            if (row.get!uint(0) != vanillaOnly)
                spellGroupRules[row.get!uint(0)] = cast(ubyte) row.get!uint(1);
        foreach (row; world.query!"SELECT spell_group_id, spell_id FROM spell_group_spell"())
            if (row.get!uint(0) in spellGroupRules)
                spellGroups[row.get!uint(1)] ~= row.get!uint(0);
    }

    /// A new one with the client's game tables (`gameTables`), and 2.4.3's spell groups.
    private static WorldData withTables(MySqlConnection world, const ClientData client)
    {
        auto data = new WorldData;
        data.gameTables = client.tables;
        static if (imported!"dmangos.clientversion".isTbc)
            data.loadSpellGroups(world);
        static if (imported!"dmangos.clientversion".isWotlk)
            data.questXpTable = questXpOf(client);
        return data;
    }

    /// 3.3.5a: the client's quest experience (`QuestXP.dbc`), by quest level and difficulty.
    static if (imported!"dmangos.clientversion".isWotlk)
    private static uint[10][] questXpOf(const ClientData client)
    {
        auto table = new uint[10][](client.questXp.idLimit);
        foreach (ref row; client.questXp.rows)
            table[row.level] = row.byDifficulty;
        return table;
    }

    /// Reads the tables from a world database. `client` is needed to validate create skills.
    /// Every stack holds 1 to 255; 3.3.5a's hold more (1,000 arrows), and TrinityCore's int.max means no limit.
    private static void checkStackable(ref ItemTemplate item)
    {
        enum uint most = imported!"dmangos.clientversion".isWotlk ? int.max : 255;
        if (item.stackable != 0 && item.stackable <= most)
            return;
        const fixed = item.stackable == 0 ? 1 : most;
        warning!"item %s has wrong value in stackable (%s), replaced by %s"(item.entry, item.stackable, fixed);
        item.stackable = fixed;
    }

    static WorldData load(MySqlConnection world, const ClientData client, ulong spawnSeed = 0)
    {
        auto data = withTables(world, client);
        data.spells = SpellData.load(world, client);

        foreach (row; world.queryAs!(ItemRow, itemTemplateQuery)())
        {
            auto item = row.toTemplate();
            checkStackable(item);
            data.items[row.entry] = item;
        }
        foreach (ref limit; client.itemLimitCategories.rows)
            if (limit.mode == 0 && limit.quantity)
                data.itemLimitHave[limit.id] = limit.quantity;
        foreach (row; world.query!itemDetailQuery())
            if (auto item = data.items.edit(row.get!uint(0)))
                static foreach (i, column; itemDetailColumns)
                    mixin("item.details." ~ column[1]) = row.get!(typeof(mixin("item.details." ~ column[1])))(i + 1);
        // Only uncommon to epic weapons and armor are disenchanted (CMaNGOS `ObjectMgr::LoadItemPrototypes`).
        uint[] notDisenchanted;
        foreach (entry, ref const item; data.items)
            if (item.details.disenchantId && (item.details.quality < 2 || item.details.quality > 4
                    || (item.itemClass != 2 && item.itemClass != 4))) // weapon, armor
            {
                warning!"item %s (quality %s, class %s) cannot be disenchanted: its DisenchantID is ignored"(entry,
                    item.details.quality, item.itemClass);
                notDisenchanted ~= entry;
            }
        foreach (entry; notDisenchanted)
            data.items.edit(entry).details.disenchantId = 0;
        foreach (row; world.query!"SELECT level, xp_for_next_level FROM player_xp_for_level"())
        {
            const level = row.get!uint(0);
            if (level == 0 || level > maxLevel)
                continue;
            if (data.xpForNextLevel.length <= level)
                data.xpForNextLevel.length = level + 1;
            data.xpForNextLevel[level] = row.get!uint(1);
        }
        foreach (row; world.query!"SELECT level, base_xp FROM exploration_xp"())
            data.baseXp[row.get!uint(0)] = row.get!uint(1);
        foreach (row; world.query!"SELECT display_id, bounding_radius, combat_reach, gender FROM creature_model"())
            data.models[row.get!uint(0)] = ModelInfo(row.get!float(1), row.get!float(2), cast(ubyte) row.get!uint(3));
        foreach (row; world.query!"SELECT id, family FROM creature_def"())
            data.creatureFamilies[row.get!uint(0)] = cast(ubyte) row.get!int(1);
        data.loadKillCredits(world);
        data.loadSpellClicks(world);
        static if (imported!"dmangos.clientversion".isTbc)
            foreach (row; world.query!"SELECT id, heroic_entry FROM creature_def WHERE heroic_entry <> 0"())
                data.heroicEntries[row.get!uint(0)] = row.get!uint(1);
        foreach (row; world.query!"SELECT name FROM reserved_name"())
            data.reservedNames[toLowerName(row.get!string(0))] = true;

        data.npcs = NpcData.load(world, data.spells);
        data.loadTeleports(world, client);
        data.loadEnchantments(world, client);
        data.loadGameEvents(world);
        foreach (row; world.query!"SELECT spawn_group_id, formation_type, formation_spread, path_id, movement_type FROM spawn_group_formation"())
            data.formations[row.get!uint(0)] = Formation(row.get!uint(1), row.get!float(2), row.get!uint(3), row.get!uint(4));
        foreach (row; world.query!"SELECT spawn_group_id, spawn_id, slot_id FROM spawn_group_spawn"())
            if (row.get!uint(0) in data.formations && row.get!int(2) >= 0)
                data.formationSlots[row.get!uint(1)] = [row.get!uint(0), cast(uint) row.get!int(2)];
        foreach (row; world.query!"SELECT creature_spawn_id, master_creature_spawn_id, flags FROM creature_spawn_link"())
            data.creatureLinks.addGuid(row.get!uint(0), row.get!uint(1), row.get!uint(2));
        foreach (row; world.query!"SELECT creature_def_id, map, master_creature_def_id, flags, search_range FROM creature_def_link"())
            data.creatureLinks.addTemplate(row.get!uint(0), row.get!uint(1), row.get!uint(2), row.get!uint(3),
                row.get!uint(4));
        data.loadGmSpawnLinks(world);
        data.loadSpawns(world, client, spawnSeed);
        static if (imported!"dmangos.clientversion".isWotlk)
            fromWotlkClient(data, client);
        data.loadPhases(world);
        data.loadSkillDiscoveries(world);
        data.loadTransports(world, client); // after the game object templates
        data.loadSpellLists(world);
        foreach (row; world.query!("SELECT id, npc_flags, unit_flags, faction, display_id, equipment_id, current_health, "
                ~ "current_mana, spawn_flags, relay_id FROM creature_spawn_data_def")())
            data.spawnDataTemplates[row.get!uint(0)] = SpawnDataTemplate(row.get!long(1), row.get!long(2),
                row.get!uint(3), row.get!uint(4), row.get!int(5), row.get!uint(6), row.get!uint(7), row.get!uint(8),
                row.get!uint(9));
        foreach (row; world.query!"SELECT gameobject_spawn_id, state FROM gameobject_spawn_addon WHERE state >= 0"())
            data.gameObjectAddonStates[row.get!uint(0)] = row.get!uint(1);
        foreach (row; world.query!"SELECT creature_spawn_id, creature_spawn_data_def_id FROM creature_spawn_data"())
            data.spawnDataOf[row.get!uint(0)] = row.get!uint(1);
        foreach (row; world.query!"SELECT item_def_id, type, target_creature_def_id FROM item_required_target"())
            { uint[2] pair = [row.get!uint(1), row.get!uint(2)]; data.itemRequiredTargets[row.get!uint(0)] ~= pair; }
        foreach (row; world.query!"SELECT creature_def_id, type, value FROM creature_immunity WHERE set_id = 0"())
            data.creatureImmunities.require(row.get!uint(0)).add(row.get!uint(1), row.get!uint(2));
        foreach (row; world.query!"SELECT creature_def_id, spell_1, spell_2, spell_3, spell_4 FROM creature_def_spells WHERE set_id = 0"())
        {
            uint[4] spells;
            foreach (i, ref spell; spells)
                spell = row.get!uint(i + 1);
            data.creatureControlSpells[row.get!uint(0)] = spells;
        }
        foreach (row; world.query!"SELECT id, text, next_page_id FROM page_text"())
            data.pageTexts[row.get!uint(0)] = PageText(row.get!string(1), row.get!uint(2));
        data.loadWaypoints(world);
        data.loadPlayerInfo(world, client);
        data.eventAi = EventAiData.load(world);
        data.pets = PetData.load(world);
        data.dbScripts = DbScriptData.load(world);
        {
            import dmangos.world.events.weather : SeasonChances, ZoneChances;

            foreach (row; world.query!("SELECT zone, spring_rain_chance, spring_snow_chance, spring_storm_chance, "
                ~ "summer_rain_chance, summer_snow_chance, summer_storm_chance, fall_rain_chance, fall_snow_chance, "
                ~ "fall_storm_chance, winter_rain_chance, winter_snow_chance, winter_storm_chance FROM zone_weather")())
            {
                ZoneChances chances;
                foreach (season; 0 .. 4)
                    chances[season] = SeasonChances(row.get!ubyte(1 + season * 3), row.get!ubyte(2 + season * 3),
                        row.get!ubyte(3 + season * 3));
                data.weatherChances[row.get!uint(0)] = chances;
            }
        }
        info!"loaded %s item templates, %s creature templates, %s race/class combinations, %s reserved names"(
            data.items.length, data.creatureFamilies.length, data.playerInfo.length, data.reservedNames.length);
        if (data.playerInfo.length == 0)
            warning!("playercreateinfo is empty: no character can be listed or created "
                ~ "(is the world database populated?)")();
        return data;
    }

    /// The optional extension table is absent on unmodified Classic-DB installations.
    /// 3.3.5a: the placements in phases other than the normal world's alone (`phase_mask`, migration 0005).
    /// Who sees which placement (by quest, by phase), and the spells areas give (3.3.5a's phases among them).
    /// The creature spell lists (`creature_spell_list`), each spell with its combat condition's tests.
    private void loadSpellLists(MySqlConnection world)
    {
        import dmangos.mysql : DatabaseException;

        static struct Combat { uint expression; int self, target; uint enemyLogic; int[2] enemy; uint[2] op, count; }
        Combat[int] combat;
        UnitCondition[int] units;
        try
        {
            foreach (row; world.query!("SELECT id, world_state_expression_id, self_condition_id, target_condition_id, "
                    ~ "enemy_condition_logic, enemy_condition_id_0, enemy_condition_id_1, enemy_condition_op_0, "
                    ~ "enemy_condition_op_1, enemy_condition_count_0, enemy_condition_count_1 FROM combat_condition")())
                combat[row.get!int(0)] = Combat(row.get!uint(1), row.get!int(2), row.get!int(3), row.get!uint(4),
                    [row.get!int(5), row.get!int(6)], [row.get!uint(7), row.get!uint(8)], [row.get!uint(9), row.get!uint(10)]);
            foreach (row; world.query!("SELECT id, flags, " ~ unitConditionColumns ~ " FROM unit_condition")())
            {
                UnitCondition u;
                u.flags = row.get!uint(1);
                foreach (i; 0 .. 8)
                    u.variable[i] = row.get!uint(2 + i), u.op[i] = row.get!uint(10 + i), u.value[i] = row.get!int(18 + i);
                units[row.get!int(0)] = u;
            }
        }
        catch (DatabaseException e)
        {
            if (e.code != 1146 && e.code != 1054) // (a database before migration 7 or 10)
                throw e;
        }
        foreach (row; world.query!("SELECT id, spell_id, flags, target_id, availability, probability, initial_min, "
            ~ "initial_max, repeat_min, repeat_max, combat_condition FROM creature_spell_list ORDER BY id, position")())
        {
            const c = combat.get(row.get!int(10), Combat.init);
            EnemyCount[2] enemies;
            foreach (i; 0 .. 2)
                if (c.enemy[i] && c.op[i])
                    enemies[i] = EnemyCount(units.get(c.enemy[i], UnitCondition.init), c.op[i], c.count[i]);
            creatureSpellLists[row.get!uint(0)] ~= SpellListEntry(row.get!uint(1), row.get!uint(2), row.get!int(3),
                row.get!uint(4), row.get!uint(5), row.get!uint(6), row.get!uint(7), row.get!uint(8), row.get!uint(9),
                c.expression, units.get(c.self, UnitCondition.init), units.get(c.target, UnitCondition.init), enemies,
                c.enemyLogic == 1);
        }
    }

    private enum unitConditionColumns = "variable_0, variable_1, variable_2, variable_3, variable_4, variable_5, "
        ~ "variable_6, variable_7, op_0, op_1, op_2, op_3, op_4, op_5, op_6, op_7, value_0, value_1, value_2, value_3, "
        ~ "value_4, value_5, value_6, value_7";

    private void loadPhases(MySqlConnection world)
    {
        loadQuestSpawnPhases(world);
        loadSpawnPhaseMasks(world);
        loadAreaSpells(world);
    }

    private void loadSpawnPhaseMasks(MySqlConnection world)
    {
        // (3.3.5a's phases; 2.4.3's one, the Bash'ir Phasing Device's mana cells)
        void load(string table)(HighGuid high)
        {
            foreach (row; world.query!("SELECT id, phase_mask FROM " ~ table ~ " WHERE phase_mask NOT IN (0, 1)")())
                spawnPhaseMasks[makeGuid(high, row.get!uint(0))] = row.get!uint(1);
        }

        load!"creature_spawn"(HighGuid.unit);
        load!"gameobject_spawn"(HighGuid.gameObject);
        if (spawnPhaseMasks.length)
            info!"loaded %s placements in other phases"(spawnPhaseMasks.length);
    }

    private void loadSkillDiscoveries(MySqlConnection world)
    {
        if (!world.query!("SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = DATABASE() "
                ~ "AND table_name = 'skill_discovery'")()[0].get!uint(0))
            return; // (a world database from before migration 0012)
        foreach (row; world.query!"SELECT spell_id, required_spell, chance, required_skill_value FROM skill_discovery"())
            skillDiscoveries ~= SkillDiscovery(row.get!uint(0), row.get!uint(1), row.get!float(2), row.get!uint(3));
        foreach (row; world.query!"SELECT spell_id, required_specialization, chance, max_count FROM skill_extra_item"())
            skillExtraItems[row.get!uint(0)] = SkillExtraItem(row.get!uint(1), row.get!float(2), row.get!uint(3));
        if (skillDiscoveries.length || skillExtraItems.length)
            info!"loaded %s discoveries and %s extra yields"(skillDiscoveries.length, skillExtraItems.length);
    }

    private void loadAreaSpells(MySqlConnection world)
    {
        if (!world.query!("SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = DATABASE() "
                ~ "AND table_name = 'area_spell'")()[0].get!uint(0))
            return; // (a world database from before migration 0006)
        foreach (row; world.query!("SELECT spell, area, quest_start, quest_start_states, quest_end, quest_end_states, "
                ~ "condition_id, aura_spell, race_mask, gender, automatic FROM area_spell")())
        {
            const r = AreaSpell(row.get!uint(0), row.get!uint(1), row.get!uint(2), row.get!ubyte(3), row.get!uint(4),
                row.get!ubyte(5), row.get!uint(6), row.get!int(7), row.get!uint(8), row.get!ubyte(9), row.get!ubyte(10) != 0);
            areaSpells[r.area] ~= r;
            areaBoundSpells[r.spell] = true;
        }
        if (areaBoundSpells.length)
            info!"loaded %s spells of areas"(areaBoundSpells.length);
    }

    private void loadQuestSpawnPhases(MySqlConnection world)
    {
        import dmangos.world.core.defines : UnitFlags;

        if (!world.query!("SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = DATABASE() "
                ~ "AND table_name = 'quest_spawn_phase'")()[0].get!uint(0))
            return;
        auto rows = world.query!"SELECT spawn_type, spawn_guid, quest_id, visible_states FROM quest_spawn_phase"();
        if (!rows.length)
            return;

        enum passiveFlags = UnitFlags.immuneToPlayer | UnitFlags.immuneToNpc;
        bool[ulong] supported;
        foreach (ref spawn; creatureSpawns)
            if (const template_ = spawn.entry in creatureTemplates)
                if ((template_.unitFlags & passiveFlags) == passiveFlags)
                    supported[makeGuid(HighGuid.unit, spawn.guid)] = true;
        foreach (ref spawn; gameObjectSpawns)
            if (const template_ = spawn.entry in gameObjectTemplates)
                if (template_.type == GameObjectType.questGiver || template_.type == GameObjectType.text
                    || template_.type == GameObjectType.goober)
                    supported[makeGuid(HighGuid.gameObject, spawn.guid)] = true;

        foreach (row; rows)
        {
            const kind = row.get!string(0), spawn = row.get!uint(1), quest = row.get!uint(2), states = row.get!uint(3);
            const key = makeGuid(kind == "creature" ? HighGuid.unit : HighGuid.gameObject, spawn);
            const template_ = quests.quest(quest);
            if ((kind != "creature" && kind != "gameobject") || spawn >= temporaryCounterStart || key !in supported
                || template_ is null || states == 0 || (states & ~uint(QuestPhaseState.all)))
            {
                warning!"ignored quest_spawn_phase row for %s %s, quest %s, states %s"(kind, spawn, quest, states);
                continue;
            }
            questSpawnPhases[key] ~= QuestSpawnPhase(quest, cast(ubyte) states, template_.repeatable);
        }
        if (questSpawnPhases.length)
            info!"loaded quest phases for %s spawns"(questSpawnPhases.length);
    }

    /// `creature_template_classlevelstats` (and 2.4.3's The Burning Crusade columns).
    private void loadCreatureClassStats(MySqlConnection world)
    {
        foreach (row; world.query!("SELECT level, class, base_health_expansion_0, base_mana, base_damage_expansion_0, "
            ~ "base_melee_attack_power, base_ranged_attack_power, base_armor, "
            ~ (imported!"dmangos.clientversion".isTbc ? "base_health_expansion_1, base_damage_expansion_1" : "0, 0")
            ~ " FROM creature_class_level_stats")())
            creatureClassStats[classStatsKey(row.get!uint(0), row.get!uint(1))] = CreatureClassStats(row.get!uint(2),
                row.get!uint(3), row.get!float(4), row.get!float(5), row.get!float(6), row.get!float(7),
                row.get!uint(8), row.get!float(9));
    }

    /**
     * Creature and game object templates and spawns,
     * and what decides which spawns are in the world: pools (one choice per start-up) and
     * game events (spawns that only exist during an event are left out; no event is running).
     */

    /// 3.3.5a: what the client's data decides: the battlegrounds' levels, the currencies' bits.
    private static void fromWotlkClient(WorldData data, const ClientData client)
    {
        levelsFromClient(data.battlegroundTemplates, client);
        foreach (ref currency; client.currencyTypes.rows)
            if (currency.bitIndex >= 1 && currency.bitIndex <= 64)
                data.currencyBits[currency.itemId] = cast(ubyte) currency.bitIndex;
    }

    /// 3.3.5a: the levels each battleground and arena takes, and its brackets, are the client's
    /// (BattlemasterList.dbc, PvpDifficulty.dbc): to 80, where the world database's rows stop at 70.
    private static void levelsFromClient(ref BattlegroundTemplate[ubyte] templates, const ClientData client)
    {
        import dmangos.world.instances.bgqueue : battlegroundMaps, BattlegroundType, bracketCount;

        foreach (id, ref t; templates)
        {
            if (const e = client.battlemasterList.lookup(id))
                if (e.maxLevel)
                {
                    t.minLevel = cast(ubyte) e.minLevel;
                    t.maxLevel = cast(ubyte) e.maxLevel;
                }
            // "All arenas" takes Nagrand's brackets: every arena's are the same.
            const uint nagrand = BattlegroundType.nagrandArena; // (not a constant index: 1.12 has no arenas)
            const map = id == BattlegroundType.allArenas ? (nagrand < battlegroundMaps.length ? battlegroundMaps[nagrand] : 0)
                : id < battlegroundMaps.length ? battlegroundMaps[id] : 0;
            foreach (ref const d; client.pvpDifficulties.rows)
                if (map && d.map == map && d.bracket < bracketCount && d.minLevel <= t.maxLevel)
                {
                    t.brackets[d.bracket] = [cast(ubyte) d.minLevel, cast(ubyte)(d.maxLevel < t.maxLevel ? d.maxLevel : t.maxLevel)];
                    if (d.bracket >= t.bracketsKnown)
                        t.bracketsKnown = cast(ubyte)(d.bracket + 1);
                }
        }
    }
    /// `gameobject_def`: the game object templates.
    private void loadGameObjectTemplates(MySqlConnection world)
    {
        foreach (row; world.query!("SELECT id, type, display_id, name, faction, flags, size, data_0, data_1, "
            ~ "data_2, data_3, data_4, data_5, data_6, data_7, data_8, data_9, data_10, data_11, data_12, data_13, data_14, data_15, "
            ~ "data_16, data_17, data_18, data_19, data_20, data_21, data_22, data_23, extra_flags, icon_name, "
            ~ "cast_bar_caption FROM gameobject_def")())
        {
            GameObjectTemplate t;
            t.entry = row.get!uint(0);
            t.type = row.get!uint(1);
            t.displayId = row.get!uint(2);
            t.name = row.get!string(3);
            t.faction = row.get!uint(4);
            t.flags = row.get!uint(5);
            t.size = row.get!float(6);
            foreach (i; 0 .. 24)
                t.data[i] = row.get!int(7 + i);
            t.extraFlags = row.get!uint(31);
            t.iconName = row.get!string(32);
            t.castBarCaption = row.get!string(33);
            gameObjectTemplates[t.entry] = t;
        }
    }

    /**
     * `spawnSeed` decides pools, spawn groups and spawns' entries; 0 for an unpredictable one. Every
     * node of a cluster must choose the same (docs/CLUSTER.md), so they pass the same seed.
     */
    void loadSpawns(MySqlConnection world, const ClientData client, ulong spawnSeed = 0)
    {
        import std.random : unpredictableSeed;

        foreach (row; world.queryAs!(CreatureTemplate, creatureTemplateQuery)())
            creatureTemplates[row.entry] = row;
        loadGameObjectTemplates(world);
        import dmangos.world.instances.alteracair : completeBeaconTemplates, placePrisoner;
        completeBeaconTemplates(gameObjectTemplates);
        quests = QuestData.load(world);
        foreach (row; world.query!("SELECT creature_def_id, faction_1, faction_2, max_standing_1, "
            ~ "is_team_award_1, value_1, max_standing_2, is_team_award_2, value_2, team_dependent "
            ~ "FROM creature_kill_reputation")())
            onKillReputation[row.get!uint(0)] = OnKillReputation([row.get!uint(1), row.get!uint(2)],
                [row.get!int(3), row.get!int(6)], [row.get!int(4) != 0, row.get!int(7) != 0],
                [row.get!int(5), row.get!int(8)], row.get!uint(9) != 0);
        foreach (row; world.query!("SELECT faction, faction_1, rate_1, rank_1, faction_2, rate_2, rank_2, faction_3, "
            ~ "rate_3, rank_3, faction_4, rate_4, rank_4 FROM reputation_spillover")())
        {
            Spillover s;
            foreach (i; 0 .. 4)
            {
                s.faction[i] = row.get!uint(1 + 3 * i);
                s.rate[i] = row.get!float(2 + 3 * i);
                s.rank[i] = row.get!uint(3 + 3 * i);
            }
            spillovers[row.get!uint(0)] = s;
        }
        foreach (row; world.query!"SELECT faction, quest_rate, creature_rate, spell_rate FROM reputation_reward_rate"())
            reputationRates[row.get!uint(0)] = [row.get!float(1), row.get!float(2), row.get!float(3)];
        loadLootTables(world);
        foreach (row; world.query!"SELECT zone_id, required_skill FROM fishing_zone_skill"())
            fishingBaseSkill[row.get!uint(0)] = row.get!int(1);
        foreach (row; world.query!"SELECT safe_location_id, ghost_location, link_kind, faction FROM graveyard_zone"())
            graveyards[graveyardLinkKey(row.get!uint(1), row.get!uint(2))] ~= GraveyardLink(row.get!uint(0),
                row.get!uint(3));
        foreach (row; world.query!("SELECT id, min_players_per_team, max_players_per_team, min_level, max_level, alliance_start_location, "
                ~ "horde_start_location, start_max_distance, player_skin_reference_loot_id FROM battleground")())
        {
            const id = row.get!uint(0);
            if (id == 0 || id > BattlegroundType.max)
                continue;
            battlegroundTemplates[cast(ubyte) id] = BattlegroundTemplate(cast(ubyte) id, row.get!uint(1), row.get!uint(2),
                cast(ubyte) row.get!uint(3), cast(ubyte) row.get!uint(4), [row.get!uint(5), row.get!uint(6)],
                row.get!float(7), row.get!uint(8));
        }
        foreach (row; world.query!"SELECT creature_def_id, battleground_id FROM battlemaster"())
            if (row.get!uint(1) && row.get!uint(1) <= BattlegroundType.max) // battleground types that exist
                battlemasters[row.get!uint(0)] = cast(BattlegroundType) row.get!uint(1);
        // Spawns' battleground events: 255 is no event.
        foreach (row; world.query!"SELECT creature_spawn_id, event_1, event_2 FROM creature_spawn_battleground"())
            if (row.get!uint(1) != 255)
                creatureBattleEvents[row.get!uint(0)] = [cast(ubyte) row.get!uint(1), cast(ubyte) row.get!uint(2)];
        foreach (row; world.query!"SELECT gameobject_spawn_id, event_1, event_2 FROM gameobject_spawn_battleground"())
            if (row.get!uint(1) != 255)
                gameObjectBattleEvents[row.get!uint(0)] = [cast(ubyte) row.get!uint(1), cast(ubyte) row.get!uint(2)];
        foreach (row; world.query!"SELECT id, map, x, y, z, orientation FROM safe_location"())
            safeLocations[row.get!uint(0)] = SafeLocation(row.get!uint(1), row.get!float(2), row.get!float(3),
                row.get!float(4), row.get!float(5));
        foreach (row; world.query!"SELECT id, text FROM server_string"())
            serverStrings[row.get!uint(0)] = row.get!string(1);
        foreach (row; world.query!"SELECT id, script_name FROM creature_def WHERE script_name <> ''"())
            creatureScriptNames[row.get!uint(0)] = row.get!string(1);
        foreach (row; world.query!"SELECT map, script_name FROM instance_template WHERE script_name <> ''"())
            instanceScriptNames[row.get!uint(0)] = row.get!string(1);
        foreach (row; world.query!"SELECT id, script_name FROM gameobject_def WHERE script_name <> ''"())
            gameObjectScriptNames[row.get!uint(0)] = row.get!string(1);
        foreach (row; world.query!"SELECT spell_id, script_name FROM spell_script"())
            spellScriptNames[row.get!uint(0)] = row.get!string(1);
        foreach (row; world.query!"SELECT area_trigger_id, script_name FROM area_trigger_script"())
            areaTriggerScriptNames[row.get!uint(0)] = row.get!string(1);
        foreach (row; world.query!"SELECT event_id, script_name FROM event_script"())
            eventScriptNames[row.get!uint(0)] = row.get!string(1);
        foreach (row; world.query!"SELECT id, script_name FROM item_def WHERE script_name <> ''"())
            itemScriptNames[row.get!uint(0)] = row.get!string(1);
        foreach (row; world.query!"SELECT map, script_name FROM world_template WHERE script_name <> ''"())
            worldScriptNames[row.get!uint(0)] = row.get!string(1);
        foreach (row; world.query!("SELECT creature_def_id, x, y, z, orientation, wait_ms, script_id "
                ~ "FROM script_waypoint WHERE path_id = 0 ORDER BY creature_def_id, point")())
            escortPaths[row.get!uint(0)] ~= Waypoint(Location(row.get!float(1), row.get!float(2), row.get!float(3),
                row.get!float(4)), row.get!uint(5), row.get!uint(6));
        // Newer escort paths (`waypoint_path`, named "... Escort path"), by the creature entry they are numbered by:
        // sniffed, with their scripts, they replace an older `script_waypoint` path of the creature.
        Waypoint[][uint] named;
        foreach (row; world.query!("SELECT p.path_id, p.x, p.y, p.z, p.orientation, p.wait_ms, "
                ~ "p.script_id FROM waypoint_path p JOIN waypoint_path_name n ON n.path_id = p.path_id "
                ~ "WHERE n.name LIKE '%Escort%' ORDER BY p.path_id, p.point")())
            named[row.get!uint(0)] ~= Waypoint(Location(row.get!float(1), row.get!float(2), row.get!float(3),
                row.get!float(4)), row.get!uint(5), row.get!uint(6));
        foreach (entry, path; named)
            escortPaths[entry] = path;
        foreach (row; world.query!"SELECT id, text, type, language, emote, sound FROM script_text"())
        {
            BroadcastText text;
            text.maleText = row.get!string(1);
            text.chatType = row.get!uint(2);
            text.language = row.get!uint(3);
            text.emotes[0].emote = row.get!uint(4);
            scriptTexts[row.get!int(0)] = text;
            if (row.get!uint(5))
                scriptTextSounds[row.get!int(0)] = row.get!uint(5);
        }
        foreach (row; world.query!("SELECT map, " ~ (imported!"dmangos.clientversion".isTbc ? "-1, 0, 0" : "ghost_entrance_map, ghost_entrance_x, ghost_entrance_y")
            ~ ", max_players, reset_delay, mount_allowed FROM instance_template")()) // (2.4.3's: from Map.dbc, below)
        {
            if (row.get!uint(6))
                instanceMountAllowed[row.get!uint(0)] = true;
            if (row.get!uint(5))
                instanceResetDays[row.get!uint(0)] = row.get!uint(5);
            ghostEntrances[row.get!uint(0)] = GhostEntrance(row.get!int(1), row.get!float(2), row.get!float(3));
            static if (imported!"dmangos.clientversion".isTbc) // 2.4.3's own `Map.dbc` has them (CMaNGOS-tbc's source)
                if (const entry = client.maps.lookup(row.get!uint(0)))
                    ghostEntrances[row.get!uint(0)] = GhostEntrance(entry.ghostMap, entry.ghostX, entry.ghostY);
            if (row.get!uint(4))
                instanceMaxPlayers[row.get!uint(0)] = row.get!uint(4);
        }
        foreach (row; world.query!"SELECT id, item_1, item_2, item_3 FROM creature_equipment"())
            creatureEquipment[row.get!uint(0)] = [row.get!uint(1), row.get!uint(2), row.get!uint(3)];
        foreach (row; world.query!("SELECT creature_spawn_id, mount, stand_state, sheath_state, emote, IFNULL(auras, '') "
            ~ "FROM creature_spawn_addon")())
            creatureAddons[row.get!uint(0)] = CreatureAddon(row.get!uint(1), row.get!uint(2), row.get!uint(3),
                row.get!uint(4), parseAddonAuras(row.get!string(5)));
        foreach (row; world.query!("SELECT creature_def_id, mount, stand_state, sheath_state, emote, IFNULL(auras, '') "
            ~ "FROM creature_def_addon")())
            creatureTemplateAddons[row.get!uint(0)] = CreatureAddon(row.get!uint(1), row.get!uint(2), row.get!uint(3),
                row.get!uint(4), parseAddonAuras(row.get!string(5)));
        loadCreatureClassStats(world);

        // The game events' spawns (`dmangos.world.events.gameevents`): in the world or not as their events are.
        foreach (row; world.query!"SELECT creature_spawn_id, game_event_id FROM game_event_creature"())
            creatureGameEvents[row.get!uint(0)] = cast(short) row.get!int(1);
        foreach (row; world.query!"SELECT gameobject_spawn_id, game_event_id FROM game_event_gameobject"())
            gameObjectGameEvents[row.get!uint(0)] = cast(short) row.get!int(1);
        foreach (row; world.query!("SELECT creature_spawn_id, creature_def_id, display_id, equipment_id, spell_start, game_event_id "
            ~ "FROM game_event_creature_data")())
            eventCreatures[row.get!uint(0)] ~= EventCreature(cast(ushort) row.get!int(5), row.get!uint(1),
                row.get!uint(2), row.get!uint(3), row.get!uint(4));
        // Which spawns are out: the pool members not chosen this time.
        auto pools = new PoolChooser;
        foreach (row; world.query!"SELECT id, max_active FROM pool"())
            pools.limits[row.get!uint(0)] = row.get!uint(1);
        foreach (row; world.query!"SELECT pool_id, parent_pool_id, chance_percent FROM pool_pool"())
            pools.add(row.get!uint(1), PoolMember(PoolMember.Kind.pool, row.get!uint(0), row.get!float(2)));
        foreach (row; world.query!"SELECT creature_spawn_id, pool_id, chance_percent FROM pool_creature"())
            pools.add(row.get!uint(1), PoolMember(PoolMember.Kind.creature, row.get!uint(0), row.get!float(2)));
        // A template pool includes each placement of that creature entry. The specific GUID row, if present,
        // already assigned that placement to its pool. Sort the new memberships for the shared cluster seed.
        foreach (row; world.query!("SELECT creature_spawn.id, pool_creature_def.pool_id, pool_creature_def.chance_percent "
            ~ "FROM pool_creature_def JOIN creature_spawn ON creature_spawn.def_id = pool_creature_def.creature_def_id ORDER BY creature_spawn.id")())
            pools.add(row.get!uint(1), PoolMember(PoolMember.Kind.creature, row.get!uint(0), row.get!float(2)));
        foreach (row; world.query!"SELECT gameobject_spawn_id, pool_id, chance_percent FROM pool_gameobject"())
            pools.add(row.get!uint(1), PoolMember(PoolMember.Kind.gameObject, row.get!uint(0), row.get!float(2)));
        auto rng = Random(spawnSeed ? cast(uint)(spawnSeed ^ spawnSeed >> 32) : unpredictableSeed);
        pools.choose(rng);
        this.pools = pools; // every member is loaded; those not chosen wait for a roll (`PoolChooser.reroll`)

        // Spawn groups select at most MaxCount placements. Map-local conditions gate the selection in play.
        auto groups = new SpawnGroups;
        foreach (row; world.query!"SELECT id, type, max_count, world_state, world_state_expression FROM spawn_group"())
            groups.add(row.get!uint(0), row.get!uint(1), row.get!int(2), row.get!uint(4), row.get!uint(3));
        foreach (row; world.query!"SELECT spawn_group_id, spawn_id FROM spawn_group_spawn"())
        {
            const group = row.get!uint(0), guid = row.get!uint(1);
            groups.addSpawn(group, guid);
            if (group == 700000 || group == 7000000)
                annoraScorpidSpawns ~= guid;
        }
        foreach (row; world.query!"SELECT spawn_group_id, def_id, chance, min_count, max_count FROM spawn_group_entry"())
            groups.addEntry(row.get!uint(0), row.get!uint(1), row.get!uint(2), row.get!uint(3), row.get!uint(4));
        groups.choose(rng);
        loadEncounterConditions(world);
        loadWorldStateExpressions(world);

        // Spawns without an entry take one of `creature_spawn_entry`'s, or their group's.
        uint[][uint] spawnEntries;
        foreach (row; world.query!"SELECT creature_spawn_id, creature_def_id FROM creature_spawn_entry"())
            spawnEntries[row.get!uint(0)] ~= row.get!uint(1);
        size_t skipped;
        foreach (row; world.queryAs!(CreatureSpawn, creatureSpawnQuery)())
        {
            import std.random : uniform;

            if (row.guid >= 1 << 24 || !groups.spawns(0, row.guid))
                continue;
            if (row.entry == 0)
            {
                if (auto entries = row.guid in spawnEntries)
                    row.entry = (*entries)[uniform(0, entries.length, rng)];
                else
                    row.entry = groups.entryFor(row.guid, rng);
            }
            placePrisoner(row);
            if (row.entry !in creatureTemplates || !client.isValidMapCoord(row.map, row.x, row.y, row.z))
            {
                ++skipped;
                continue;
            }
            // A wander needs a distance, and only a wander has one.
            if (row.wanderDistance < 0)
                row.wanderDistance = 0;
            else if (row.movementType == MotionType.random && row.wanderDistance == 0)
                row.movementType = MotionType.idle;
            else if (row.movementType == MotionType.idle)
                row.wanderDistance = 0;
            if (row.movementType > MotionType.max)
                row.movementType = MotionType.idle;
            if (const condition = groups.condition(0, row.guid))
            {
                conditionalSpawns.require(row.map, ConditionalSpawns.init).creatures ~= creatureSpawns.length;
                spawnConditions[0][row.guid] = condition;
            }
            creatureCells[row.map][cellKeyAt(row.x, row.y)] ~= creatureSpawns.length;
            creatureSpawns ~= row;
        }
        uint[][uint] objectSpawnEntries;
        foreach (row; world.query!"SELECT gameobject_spawn_id, gameobject_def_id FROM gameobject_spawn_entry"())
            objectSpawnEntries[row.get!uint(0)] ~= row.get!uint(1);
        foreach (row; world.query!gameObjectSpawnQuery())
        {
            auto s = gameObjectSpawnFromRow(row);
            if (s.guid >= 1 << 24 || !groups.spawns(1, s.guid))
                continue;
            if (s.entry == 0)
            {
                // As a creature's, one of `gameobject_spawn_entry`'s first;
                // Zul'Farrak's forty graves had none.
                import std.random : uniform;

                if (auto entries = s.guid in objectSpawnEntries)
                    s.entry = (*entries)[uniform(0, entries.length, rng)];
                else
                    s.entry = groups.entryFor(s.guid, rng);
            }
            const t = s.entry in gameObjectTemplates;
            if (t is null || t.type == GameObjectType.moTransport || !client.isValidMapCoord(s.map, s.x, s.y, s.z))
            {
                ++skipped;
                continue;
            }
            if (const condition = groups.condition(1, s.guid))
            {
                conditionalSpawns.require(s.map, ConditionalSpawns.init).objects ~= gameObjectSpawns.length;
                spawnConditions[1][s.guid] = condition;
            }
            gameObjectCells[s.map][cellKeyAt(s.x, s.y)] ~= gameObjectSpawns.length;
            gameObjectSpawns ~= s;
        }
        info!"loaded %s creature and %s game object templates; %s creatures and %s game objects spawn (%s skipped)"(
            creatureTemplates.length, gameObjectTemplates.length, creatureSpawns.length, gameObjectSpawns.length,
            skipped);
    }

    private void loadWorldStateExpressions(MySqlConnection world)
    {
        import dmangos.mysql : DatabaseException;

        try
            foreach (row; world.query!"SELECT id, expression FROM world_state_expression"())
                worldStateExpressions.add(row.get!uint(0), row.get!string(1));
        catch (DatabaseException e)
        {
            if (e.code != 1146)
                throw e;
        }
    }

    /// Kill-credited encounters use each copy's persisted creature deaths.
    private void loadEncounterConditions(MySqlConnection world)
    {
        import dmangos.mysql : DatabaseException;

        try
        {
            foreach (row; world.query!("SELECT d.id, d.map_id, d.complete_world_state_id, e.credit_entry "
                ~ "FROM dungeon_encounter d JOIN instance_encounter e ON e.id = d.id WHERE e.credit_type = 0")())
            {
                const map = row.get!uint(1), state = row.get!uint(2), creature = row.get!uint(3);
                encounterCreatureById[map][row.get!uint(0)] = creature;
                if (state)
                    encounterCreatureByWorldState[map][state] = creature;
            }
        }
        catch (DatabaseException error)
        {
            if (error.code != 1146) // older ClassicDB versions can omit encounter metadata
                throw error;
        }
    }

    /**
     * Waypoints from `creature_movement` (by spawn guid) and `creature_movement_template`
     * (by entry and path): points outside the world are left out (the database is not
     * changed), and so are paths with a point 0.
     */
    void loadWaypoints(MySqlConnection world)
    {
        import std.math : abs;

        static bool valid(const ref WaypointNode n)
        {
            enum float limit = 17_066.6656f; // half a map's width, less half a yard
            return abs(n.x) <= limit && abs(n.y) <= limit && abs(n.z) <= limit;
        }

        static WaypointNode node(R)(R row, size_t first)
        {
            WaypointNode n;
            n.point = row.get!uint(first);
            n.x = row.get!float(first + 1);
            n.y = row.get!float(first + 2);
            n.z = row.get!float(first + 3);
            const orientation = row.get!float(first + 4);
            n.orientation = orientation == 100 ? float.nan : orientation; // 100: no facing
            n.delay = row.get!uint(first + 5);
            n.scriptId = row.get!uint(first + 6);
            return n;
        }

        bool[uint] spawnGuids;
        foreach (row; world.query!"SELECT id FROM creature_spawn"())
            spawnGuids[row.get!uint(0)] = true;
        import dmangos.mysql : DatabaseException;
        import dmangos.world.creatures.motion : WaypointGait;

        enum columns = "SELECT m.creature_spawn_id, m.point, m.x, m.y, m.z, m.orientation, m.wait_ms, m.script_id";
        auto rows = typeof(world.query!(columns ~ " FROM creature_spawn_waypoint m")()).init;
        try
            rows = world.query!(columns ~ ", COALESCE(g.gait,0), COALESCE(g.emote,0), COALESCE(g.model,0) "
                ~ "FROM creature_spawn_waypoint m LEFT JOIN dmangos_gm_waypoint g ON g.spawn=m.creature_spawn_id AND g.point=m.point")();
        catch (DatabaseException error)
        {
            if (error.code != 1146)
                throw error;
            rows = world.query!(columns ~ " FROM creature_spawn_waypoint m")();
        }
        size_t skipped;
        foreach (row; rows)
        {
            auto n = node(row, 1);
            if (row.length > 8)
            {
                const gait = row.get!uint(8);
                n.gait = gait <= WaypointGait.max ? cast(WaypointGait) gait : WaypointGait.default_;
                n.emote = row.get!uint(9);
                n.model = row.get!uint(10);
            }
            if (row.get!uint(0) !in spawnGuids || !valid(n))
                ++skipped;
            else
                waypoints.addSpawnNode(row.get!uint(0), n);
        }
        foreach (row; world.query!("SELECT creature_def_id, path_id, point, x, y, z, orientation, "
            ~ "wait_ms, script_id FROM creature_def_waypoint")())
        {
            const n = node(row, 2);
            if (row.get!uint(0) !in creatureTemplates || !valid(n))
                ++skipped;
            else
                waypoints.addEntryNode(row.get!uint(0), row.get!uint(1), n);
        }
        // Walking or running to each point: 3.3.5a's world has it (migration 0004).
        foreach (row; world.query!("SELECT path_id, point, x, y, z, orientation, wait_ms, script_id"
            ~ (imported!"dmangos.clientversion".isWotlk ? ", gait" : ", 0") ~ " FROM waypoint_path")())
        {
            auto n = node(row, 1);
            const gait = row.get!uint(8);
            n.gait = gait <= WaypointGait.max ? cast(WaypointGait) gait : WaypointGait.default_;
            if (valid(n))
                waypoints.addPathNode(row.get!uint(0), n);
        }
        waypoints.finish();
        info!"loaded %s creature waypoint paths (%s points skipped)"(waypoints.length, skipped);
    }

    /// Area trigger teleports and `.recall` places, checked against the client data.
    /// The game events and their dates (`game_event`, `game_event_time`).
    void loadGameEvents(MySqlConnection world)
    {
        import std.datetime : DateTime, LocalTime, SysTime;

        GameEvent[ushort] byId;
        foreach (row; world.query!"SELECT id, schedule_type, occurrence, length, holiday, description, linked_to FROM game_event"())
        {
            const id = row.get!uint(0);
            if (id == 0 || id > ushort.max)
                continue;
            // A schedule type this server does not know never starts by itself.
            const type = row.get!uint(1);
            ScheduleType schedule = ScheduleType.serverSide;
            static foreach (known; __traits(allMembers, ScheduleType))
                if (type == __traits(getMember, ScheduleType, known))
                    schedule = cast(ScheduleType) type;
            byId[cast(ushort) id] = GameEvent(cast(ushort) id, schedule, 0, 0, row.get!uint(2),
                row.get!uint(3), row.get!uint(4), row.get!string(5), cast(ushort) row.get!uint(6));
        }
        foreach (row; world.query!"SELECT game_event_id, UNIX_TIMESTAMP(start_time), UNIX_TIMESTAMP(end_time) FROM game_event_time"())
            if (auto e = cast(ushort) row.get!uint(0) in byId)
            {
                e.start = row.get!long(1);
                e.end = row.get!long(2);
            }
        gameEvents = byId.values;
        foreach (row; world.query!"SELECT quest_id, game_event_id FROM game_event_quest"())
            questGameEvents[row.get!uint(0)] ~= cast(ushort) row.get!uint(1);
        foreach (row; world.query!"SELECT game_event_id, race_mask, quest_id, mail_template_id, sender_creature_def_id FROM game_event_mail"())
            gameEventMails[cast(short) row.get!int(0)] ~= EventMail(row.get!uint(1), row.get!uint(2), row.get!uint(3),
                row.get!uint(4));
        info!"loaded %s game events"(gameEvents.length);
        foreach (row; world.query!"SELECT level, race_mask, mail_template_id, sender_creature_def_id FROM mail_level_reward"())
            levelRewardMails[row.get!uint(0)] ~= LevelRewardMail(row.get!uint(1), row.get!uint(2), row.get!uint(3));
    }

    /**
     * The ships and zeppelins (`transports`): each a game object template of type 15 whose taxi path
     * (`data0`), speed (`data1`) and acceleration (`data2`) give its schedule; a round takes `period`.
     */
    void loadTransports(MySqlConnection world, const ClientData client)
    {
        import dmangos.world.objects.gameobject : GameObjectType;
        import dmangos.world.objects.transports : PathNode, generatePath, roundTime;

        ships = null;
        foreach (row; world.query!"SELECT gameobject_def_id, name, period FROM transport"())
        {
            const entry = row.get!uint(0), name = row.get!string(1), period = row.get!uint(2);
            const t = entry in gameObjectTemplates;
            if (t is null || t.type != GameObjectType.moTransport)
            {
                warning!"transport %s (%s): no game object template of type 15"(entry, name);
                continue;
            }
            PathNode[] path;
            const ship = t.moTransport;
            foreach (point; client.taxiPathPoints.get(ship.taxiPath, null))
                path ~= PathNode(point.mapId, point.x, point.y, point.z, point.actionFlag, point.delay);
            // (a period of 0: the path's own round, as TrinityCore's ships take; 3.3.5a's Northrend routes)
            const minimum = roundTime(generatePath(path, ship.moveSpeed, ship.accelRate));
            const round = period ? period : minimum;
            auto frames = generatePath(path, ship.moveSpeed, ship.accelRate, round);
            if (frames.length == 0 || round == 0)
            {
                warning!"transport %s (%s): taxi path %s gives no schedule"(entry, name, ship.taxiPath);
                continue;
            }
            info!"transport %s (%s): %s path nodes, %s key frames, round %s ms (the path alone: %s ms)"(entry, name,
                path.length, frames.length, round, minimum);
            ships ~= Ship(entry, name, round, frames, minimum);
        }
        info!"loaded %s ships and zeppelins"(ships.length);
    }

    private void loadGmSpawnLinks(MySqlConnection world)
    {
        import dmangos.mysql : DatabaseException;
        import dmangos.world.creatures.linking : CreatureLink;

        try
            foreach (row; world.query!("SELECT follower, leader, flags, has_offset, distance, angle "
                ~ "FROM dmangos_gm_spawn_link WHERE follower <> 0")())
                creatureLinks.setGuid(row.get!uint(0), CreatureLink(row.get!uint(1), 0, row.get!uint(2), 0,
                    row.get!uint(3) != 0, row.get!float(4), row.get!float(5)));
        catch (DatabaseException error)
        {
            if (error.code != 1146)
                throw error;
        }
    }

    /// Random properties (`item_enchantment_template`) and what properties and enchantments are (the DBCs).
    void loadEnchantments(MySqlConnection world, const ClientData client)
    {
        foreach (row; world.query!"SELECT id, enchantment_id, chance_percent FROM item_random_enchantment"())
            randomProperties[row.get!uint(0)] ~= RandomEnchantment(row.get!uint(1), row.get!float(2));
        foreach (row; world.query!"SELECT enchantment_id, ppm_rate FROM spell_proc_item_enchant"())
            enchantProcRates[row.get!uint(0)] = row.get!float(1);
        setEnchantments(client);
        loot.randomProperties = cast(const(RandomEnchantment[])[uint]) randomProperties;
        loot.suffixPoints = propertyPoints;
        info!"loaded %s random property lists, %s enchantments"(randomProperties.length, enchantmentEffects.length);
    }

    /**
     * 2.4.3: the factor of an item's random suffix (`ITEM_FIELD_PROPERTY_SEED`): its level's points for its quality,
     * by its slot's kind (CMaNGOS-tbc `GenerateEnchSuffixFactor`); 0 for none.
     */
    uint suffixFactor(const ref ItemTemplate proto) const
    {
        return suffixFactorOf(proto, propertyPoints);
    }

    /// The properties' and enchantments' data from the client's DBCs.
    void setEnchantments(const ClientData client)
    {
        foreach (ref p; client.itemRandomProperties.rows)
            propertyEnchantments[p.id] = p.enchantments;
        foreach (ref s; client.itemRandomSuffixes.rows)
        {
            suffixEnchantments[s.id] = s.enchantments;
            suffixPercents[s.id] = s.percents;
        }
        foreach (ref p; client.randPropPoints.rows)
            propertyPoints[p.itemLevel] = p.points;
        foreach (ref e; client.spellItemEnchantments.rows)
        {
            EnchantmentEffect[3] effects;
            foreach (i; 0 .. 3)
                effects[i] = EnchantmentEffect(e.type[i] <= EnchantmentType.max ? cast(EnchantmentType) e.type[i]
                    : EnchantmentType.none, e.amount[i], e.arg[i]);
            enchantmentEffects[e.id] = effects;
            if (e.itemVisual)
                enchantmentVisuals[e.id] = e.itemVisual;
            if (e.type[0] == 8) // (3.3.5a's extra socket)
                prismaticEnchantments[e.id] = true;
            if (e.condition)
                if (const condition = client.enchantmentConditions.lookup(e.condition))
                    enchantmentConditions[e.id] = *condition;
            static if (imported!"dmangos.clientversion".isWotlk)
                if (e.requiredSkill || e.requiredLevel)
                    enchantmentRequirements[e.id] = [e.requiredSkill, e.requiredSkillValue, e.requiredLevel];
        }
        foreach (ref g; client.gemProperties.rows)
            gemColors[g.enchantment] = g.color;
        enum uint itemFlagUniqueEquipped = 0x80000;
        foreach (ref const item; items)
            if (item.details.gemProperties && (item.flags & itemFlagUniqueEquipped))
                if (const g = client.gemProperties.lookup(item.details.gemProperties))
                    uniqueGemEnchantments[g.enchantment] = true;
    }

    /**
     * 2.4.3: whether a meta gem's `condition` holds for the gems worn, `counts` of each colour (meta, red, yellow,
     * blue) (CMaNGOS-tbc `Player::EnchantmentFitsRequirements`).
     */
    static bool conditionMet(const ref imported!"dmangos.world.data.clientdata".EnchantmentConditionEntry condition,
        const uint[4] counts) pure nothrow @nogc @safe
    {
        bool met = true;
        foreach (i; 0 .. 5)
        {
            const color = condition.color[i];
            if (!color || color > 4)
                continue;
            const have = counts[color - 1];
            const compare = condition.compareColor[i];
            const against = compare && compare <= 4 ? counts[compare - 1] : condition.value[i];
            switch (condition.comparator[i])
            {
            case 2: met &= have < against; break;
            case 3: met &= have > against; break;
            case 5: met &= have >= against; break;
            default: break;
            }
        }
        return met;
    }

    /// `creature_def.kill_credit_*`: the kinds a creature's kill counts as too.
    void loadKillCredits(MySqlConnection world)
    {
        foreach (row; world.query!("SELECT id, kill_credit_1, kill_credit_2 FROM creature_def "
                ~ "WHERE kill_credit_1 <> 0 OR kill_credit_2 <> 0")())
            killCredits[row.get!uint(0)] = [row.get!uint(1), row.get!uint(2)];
    }

    /**
     * 3.3.5a's client cache version (`SMSG_CLIENTCACHE_VERSION`): the client drops what it cached of items, creatures
     * and objects when it differs from the last it was told. From how many there are of each, so a world database with
     * more or fewer of them clears the cache; one whose rows only changed does not.
     */
    uint clientCacheVersion() const
    {
        uint hash = 2_166_136_261; // FNV-1a
        foreach (n; [items.length, creatureTemplates.length, gameObjectTemplates.length])
            foreach (k; 0 .. 4)
                hash = (hash ^ cast(uint)((n >> (k * 8)) & 0xFF)) * 16_777_619;
        return hash ? hash : 1;
    }

    /// 3.3.5a's `quest_poi` and `quest_poi_point`: each quest's areas on the world map, with their outlines.
    void loadQuestPois(MySqlConnection world)
    {
        static if (imported!"dmangos.clientversion".isWotlk)
        {
            foreach (row; world.query!("SELECT quest_id, id, objective_index, map_id, world_map_area_id, floor, "
                    ~ "priority, flags FROM quest_poi ORDER BY quest_id, id")())
                questPois.require(row.get!uint(0), null) ~= QuestPoi(row.get!uint(1), row.get!int(2), row.get!uint(3),
                    row.get!uint(4), row.get!uint(5), row.get!uint(6), row.get!uint(7));
            foreach (row; world.query!"SELECT quest_id, poi_id, x, y FROM quest_poi_point ORDER BY quest_id, poi_id, idx"())
                if (auto pois = row.get!uint(0) in questPois)
                    foreach (ref poi; *pois)
                        if (poi.id == row.get!uint(1))
                            poi.points ~= [row.get!int(2), row.get!int(3)];
        }
    }

    /// 3.3.5a's `achievement_reward`.
    void loadAchievementRewards(MySqlConnection world)
    {
        static if (imported!"dmangos.clientversion".isWotlk)
            foreach (row; world.query!("SELECT achievement_id, title_alliance, title_horde, item_id, sender, subject, "
                    ~ "IFNULL(body, ''), mail_template_id FROM achievement_reward")())
                achievementRewards[row.get!uint(0)] = AchievementReward([row.get!uint(1), row.get!uint(2)],
                    row.get!uint(3), row.get!uint(4), row.get!string(5), row.get!string(6), row.get!uint(7));
    }

    /// `spell_click`: what clicking a creature casts; and 3.3.5a's quest map areas (`loadQuestPois`).
    void loadSpellClicks(MySqlConnection world)
    {
        loadQuestPois(world);
        loadAchievementRewards(world);
        foreach (row; world.query!"SELECT creature_def_id, spell_id, cast_flags, user_type FROM spell_click"())
            spellClicks.require(row.get!uint(0), null) ~= [row.get!uint(1), row.get!uint(2), row.get!uint(3)];
    }

    /// The `loot` table, by its source (2.4.3's prospecting too).
    void loadLootTables(MySqlConnection world)
    {
        enum string[2][] tables = [["creature", "creature"], ["reference", "reference"], ["gameobject", "gameObject"],
            ["item", "item"], ["fishing", "fishing"], ["skinning", "skinning"], ["pickpocketing", "pickpocketing"],
            ["mail", "mail"], ["disenchant", "disenchant"]]
            ~ (imported!"dmangos.clientversion".isTbc ? [["prospecting", "prospecting"]] : [])
            ~ (imported!"dmangos.clientversion".isWotlk ? [["milling", "milling"], ["spell", "spell"]] : []);
        static foreach (table; tables)
            foreach (row; world.query!("SELECT " ~ lootColumns ~ " FROM loot WHERE source = '" ~ table[0] ~ "'")())
                __traits(getMember, loot, table[1]).add(row.get!uint(0), lootRow(row.get!uint(1), row.get!float(2),
                    row.get!uint(3), row.get!int(4), row.get!uint(5), row.get!uint(6)));
    }

    void loadTeleports(MySqlConnection world, const ClientData client)
    {
        setTeleports(world.queryAs!(AreaTriggerTeleport, areaTriggerTeleportQuery)(),
            world.queryAs!(GameTele, gameTeleQuery)(), client);
        foreach (row; world.select!(SpellTargetRow, "FROM spell_target_position"))
            if (client.maps.lookup(row.map) !is null)
                spellTargets[row.id] = SpellTarget(row.map, Position(row.x, row.y, row.z, row.orientation));
        foreach (row; world.query!"SELECT area_trigger_id FROM area_trigger_tavern"())
            taverns[row.get!uint(0)] = true;
        static if (imported!"dmangos.clientversion".isTbc)
        {
            // 2.4.3: the client's Spell.dbc says it (`FacingCasterFlags`), as `spell_facing` copies it for 1.12.
            import std.file : read;
            import std.path : buildPath;
            import dmangos.world.spells.tbcspells : spellDbcRows;

            foreach (row; spellDbcRows(cast(const(ubyte)[]) read(buildPath(client.directory, "Spell.dbc")),
                    "SELECT id, facing_caster_flags FROM spell_override"))
                if (row.get!uint(1) & 1)
                    spellFacing[row.get!uint(0)] = true;
        }
        else
            foreach (row; world.query!"SELECT spell_id, facing_caster_flag FROM spell_facing"())
                if (row.get!uint(1) & 1)
                    spellFacing[row.get!uint(0)] = true;
        loadSpellCones(world);
        foreach (row; world.select!(SpellScriptTargetRow, "FROM spell_script_target"))
            if (row.type == 1)
            {
                spellScriptTargets[row.entry] ~= row.targetEntry;
                if (row.inverseEffectMask)
                    spellScriptTargetMasks[row.entry][row.targetEntry] = row.inverseEffectMask;
            }
            else if (row.type == 0)
                spellScriptObjects[row.entry] ~= SpellScriptObject(row.targetEntry, row.inverseEffectMask);
    }

    private void loadSpellCones(MySqlConnection world)
    {
        import dmangos.mysql : DatabaseException;

        try
            foreach (row; world.query!"SELECT spell_id, cone_degrees FROM spell_cone"())
                spellConeDegrees[row.get!uint(0)] = row.get!int(1);
        catch (DatabaseException e)
        {
            enum uint tableMissing = 1146;
            if (e.code != tableMissing)
                throw e;
        }
    }

    /// Replaces the area trigger teleports and `.tele` places with those of these rows that are valid.
    void setTeleports(AreaTriggerTeleport[] triggers, GameTele[] places, const ClientData client)
    {
        areaTriggers = null;
        teleports = null;
        foreach (row; triggers)
        {
            if (client.areaTriggers.lookup(row.id) is null)
                warning!"areatrigger_teleport: trigger %s is not in AreaTrigger.dbc"(row.id);
            else if (row.requiredItem && row.requiredItem !in items || row.requiredItem2 && row.requiredItem2 !in items)
                warning!"areatrigger_teleport: trigger %s requires an item that does not exist"(row.id);
            else if (client.maps.lookup(row.targetMap) is null)
                warning!"areatrigger_teleport: trigger %s leads to map %s, which does not exist"(row.id, row.targetMap);
            else if (row.x == 0 && row.y == 0 && row.z == 0)
                warning!"areatrigger_teleport: trigger %s has no target position"(row.id);
            else
                areaTriggers[row.id] = row;
        }
        foreach (row; places)
        {
            if (client.isValidMapCoord(row.map, row.x, row.y, row.z, row.orientation))
                teleports ~= row;
            else
                warning!"game_tele: '%s' is not a valid position on map %s"(row.name, row.map);
        }
        info!"loaded %s area trigger teleports and %s teleport locations"(areaTriggers.length, teleports.length);
    }

private:
    /// What new characters start with, and the race and class stats per level.
    void loadPlayerInfo(MySqlConnection world, const ClientData client)
    {
        static bool playable(uint race, uint classId)
        {
            return race && (maskOf(race) & playableRaceMask) && classId && (maskOf(classId) & playableClassMask);
        }

        foreach (row; world.query!("SELECT race, class, map, zone, x, y, z, "
            ~ "orientation FROM player_create")())
        {
            const race = row.get!ubyte(0), classId = row.get!ubyte(1);
            if (!playable(race, classId))
                continue;
            PlayerInfo player;
            player.map = row.get!uint(2);
            player.zone = row.get!uint(3);
            player.x = row.get!float(4);
            player.y = row.get!float(5);
            player.z = row.get!float(6);
            player.orientation = row.get!float(7);
            playerInfo[raceClassKey(race, classId)] = player;
        }

        foreach (row; world.query!"SELECT race, class, item, amount FROM player_create_item"())
        {
            auto player = raceClassKey(row.get!ubyte(0), row.get!ubyte(1)) in playerInfo;
            const item = row.get!uint(2), amount = row.get!uint(3);
            if (player is null || (item in items) is null || amount == 0)
                continue;
            player.items ~= CreateItem(item, amount);
        }

        // Each skill row applies to every race/class its masks allow, if SkillRaceClassInfo makes it obtainable.
        foreach (row; world.query!"SELECT race_mask, class_mask, skill, step FROM player_create_skill"())
        {
            const raceMask = row.get!uint(0), classMask = row.get!uint(1);
            const skill = CreateSkill(row.get!uint(2), row.get!uint(3));
            if (skill.step > maxSkillStep || (raceMask && !(raceMask & playableRaceMask))
                || (classMask && !(classMask & playableClassMask)) || client.skillLines.lookup(skill.skillId) is null)
                continue;
            foreach (ubyte race; 1 .. 12)
            {
                if (!(maskOf(race) & playableRaceMask) || (raceMask && !(raceMask & maskOf(race))))
                    continue;
                foreach (ubyte classId; 1 .. 12)
                {
                    if (classMask && !(classMask & maskOf(classId)))
                        continue;
                    bool obtainable;
                    foreach (entry; client.raceClassInfo(skill.skillId))
                    {
                        if (!(entry.raceMask & maskOf(race)) || !(entry.classMask & maskOf(classId)))
                            continue;
                        if (skill.step)
                        {
                            const tiers = client.skillTiers.lookup(entry.skillTierId);
                            if (tiers is null || !tiers.maxSkillValue[skill.step - 1])
                                continue;
                        }
                        obtainable = true;
                        break;
                    }
                    if (!obtainable)
                        continue;
                    if (auto player = raceClassKey(race, classId) in playerInfo)
                        player.skills ~= skill;
                }
            }
        }

        foreach (row; world.query!"SELECT race, class, spell FROM player_create_spell"())
        {
            auto player = raceClassKey(row.get!ubyte(0), row.get!ubyte(1)) in playerInfo;
            const spellId = row.get!uint(2);
            if (player is null || spells.spell(spellId) is null)
                continue;
            player.spells ~= spellId;
        }

        foreach (row; world.query!"SELECT race, class, button, action, type FROM player_create_action"())
        {
            auto player = raceClassKey(row.get!ubyte(0), row.get!ubyte(1)) in playerInfo;
            const action = CreateAction(row.get!ubyte(2), row.get!uint(3), row.get!ubyte(4));
            if (player is null || !isActionButtonDataValid(action))
                continue;
            player.actions ~= action;
        }

        foreach (row; world.query!"SELECT class, level, base_health, base_mana FROM player_class_level_stats"())
        {
            const classId = row.get!uint(0), level = row.get!uint(1);
            if (!classId || !(maskOf(classId) & playableClassMask) || level == 0 || level > maxLevel)
                continue;
            auto table = &classLevelStats.require(classId);
            if (table.length < level)
                table.length = level;
            (*table)[level - 1] = ClassLevelStats(row.get!uint(2), row.get!uint(3));
        }
        foreach (ref table; classLevelStats) // fill gaps with the level below
            foreach (level; 1 .. table.length)
                if (table[level] == ClassLevelStats.init)
                    table[level] = table[level - 1];

        foreach (row; world.query!"SELECT race, class, level, strength, agility, stamina, intellect, spirit FROM player_level_stats"())
        {
            auto player = raceClassKey(row.get!ubyte(0), row.get!ubyte(1)) in playerInfo;
            const level = row.get!uint(2);
            if (player is null || level == 0 || level > maxLevel)
                continue;
            if (player.levelStats.length < level)
                player.levelStats.length = level;
            player.levelStats[level - 1] = LevelStats([row.get!uint(3), row.get!uint(4), row.get!uint(5),
                row.get!uint(6), row.get!uint(7)]);
        }
        foreach (ref player; playerInfo)
            foreach (level; 1 .. player.levelStats.length)
                if (player.levelStats[level] == LevelStats.init)
                    player.levelStats[level] = player.levelStats[level - 1];
    }

    /// Whether an action button's slot, type and action are valid.
    public bool isActionButtonDataValid(CreateAction action) const
    {
        import dmangos.world.core.defines : ActionButtonType, maxActionButtons;

        if (action.button >= maxActionButtons)
            return false;
        if (action.type == ActionButtonType.spell)
            return spells.spell(action.action) !is null;
        if (action.type == ActionButtonType.item)
            return (action.action in items) !is null;
        return true;
    }
}

/// A name in lower case (by `wcharToLower`), used for reserved name comparisons.
dstring toLowerName(string name) pure @safe
{
    import std.utf : toUTF32;

    auto text = name.toUTF32.dup;
    foreach (ref c; text)
        c = wcharToLower(c);
    return text.idup;
}

/// Lower case for the Latin, Latin-1, Latin Extended-A (up to U+012F) and Cyrillic capitals; other characters unchanged.
dchar wcharToLower(dchar c) pure nothrow @nogc @safe
{
    if (c >= 'A' && c <= 'Z')
        return c + 0x20;
    if ((c >= 0x00C0 && c <= 0x00D6) || (c >= 0x00D8 && c <= 0x00DE))
        return c + 0x20;
    if (c >= 0x0100 && c <= 0x012E && c % 2 == 0)
        return c + 1;
    if (c == 0x1E9E)
        return 0x00DF;
    if (c == 0x0401)
        return 0x0451;
    if (c >= 0x0410 && c <= 0x042F)
        return c + 0x20;
    return c;
}

/// Upper case for the same letters as `wcharToLower`; other characters unchanged.
dchar wcharToUpper(dchar c) pure nothrow @nogc @safe
{
    if (c >= 'a' && c <= 'z')
        return c - 0x20;
    if (c == 0x00DF)
        return 0x1E9E;
    if ((c >= 0x00E0 && c <= 0x00F6) || (c >= 0x00F8 && c <= 0x00FE))
        return c - 0x20;
    if (c >= 0x0101 && c <= 0x012F && c % 2 == 1)
        return c - 1;
    if (c >= 0x0430 && c <= 0x044F)
        return c - 0x20;
    if (c == 0x0451)
        return 0x0401;
    return c;
}

/**
 * 2.4.3: the factor of an item's random suffix by `RandPropPoints.dbc`'s points (`WorldData.suffixFactor`).
 */
uint suffixFactorOf(const ref ItemTemplate proto, const(uint[15][uint]) propertyPoints) pure nothrow @safe
{
    if (!proto.randomSuffix)
        return 0;
    const points = proto.details.itemLevel in propertyPoints;
    if (points is null)
        return 0;
    int kind;
    switch (proto.inventoryType)
    {
    case 1, 4, 5, 7, 17, 20: kind = 0; break;   // head, body, chest, legs, two-hand, robe
    case 3, 6, 8, 10, 12: kind = 1; break;      // shoulders, waist, feet, hands, trinket
    case 2, 9, 11, 14, 16, 23: kind = 2; break; // neck, wrists, finger, shield, cloak, held
    case 13, 21, 22: kind = 3; break;           // one-hand, main hand, off hand
    case 15, 25, 26: kind = 4; break;           // ranged, thrown, wand
    default: return 0;
    }
    switch (proto.details.quality)
    {
    case 2: return (*points)[10 + kind]; // uncommon
    case 3: return (*points)[5 + kind];  // rare
    case 4: return (*points)[kind];      // epic
    default: return 0;
    }
}

/// One `item_template` row as loaded (flat, for `Row.as`).
/// The `item_template` query that fills `ItemRow` (2.4.3's has the random suffix).
private enum itemTemplateQuery = "SELECT id, class, subclass, display_id, flags, buy_count, "
    ~ "inventory_type, allowable_class, allowable_race, required_level, required_skill, required_skill_rank, "
    ~ "required_spell, required_honor_rank, required_reputation_faction, required_reputation_rank, max_count, "
    ~ "stackable, container_slots, spell_charges_1, spell_charges_2, spell_charges_3, spell_charges_4, "
    ~ "spell_charges_5, spell_category_1, spell_category_2, spell_category_3, spell_category_4, spell_category_5, "
    ~ "bonding, random_property, max_durability, bag_family, duration, "
    ~ (imported!"dmangos.clientversion".isTbc ? "random_suffix" : "0")
    ~ (imported!"dmangos.clientversion".isWotlk
        ? ", flags_2, scaling_stat_distribution, scaling_stat_value, item_limit_category, holiday_id" : ", 0, 0, 0, 0, 0")
    ~ " FROM item_def";

private struct ItemRow
{
    uint entry, itemClass, subClass, displayId, flags, buyCount, inventoryType;
    int allowableClass, allowableRace;
    uint requiredLevel, requiredSkill, requiredSkillRank, requiredSpell, requiredHonorRank;
    uint requiredReputationFaction, requiredReputationRank;
    int maxCount;
    uint stackable, containerSlots;
    int c1, c2, c3, c4, c5;
    uint k1, k2, k3, k4, k5;
    uint bonding, randomProperty, maxDurability, bagFamily, duration, randomSuffix;
    uint flags2, scalingDistribution, scalingValue, limitCategory, holiday;

    ItemTemplate toTemplate() const
    {
        auto t = ItemTemplate(entry, itemClass, subClass, displayId, flags, buyCount, cast(ubyte) inventoryType,
            cast(uint) allowableClass, cast(uint) allowableRace, requiredLevel, requiredSkill, requiredSkillRank,
            requiredSpell, requiredHonorRank, requiredReputationFaction, requiredReputationRank, maxCount, stackable,
            containerSlots, [c1, c2, c3, c4, c5], [k1, k2, k3, k4, k5], bonding, randomProperty, maxDurability,
            bagFamily, duration, randomSuffix);
        t.flags2 = flags2;
        t.scalingDistribution = scalingDistribution;
        t.scalingValue = scalingValue;
        t.limitCategory = limitCategory;
        t.holiday = holiday;
        return t;
    }
}

unittest
{
    assert(toLowerName("ThRALL") == "thrall"d);
    assert(wcharToUpper('ä') == 'Ä' && wcharToLower('Ä') == 'ä');
    assert(wcharToUpper('ж') == 'Ж' && wcharToLower('Ё') == 'ё');
}

/// One member of a pool: a creature, a game object, or another pool.
struct PoolMember
{
    enum Kind
    {
        creature,
        gameObject,
        pool,
    }

    Kind kind;
    uint id;
    float chance = 0; /// percent; 0 for "as likely as the others"
}

/**
 * Pools: at start-up each pool spawns at most its `max_limit` members, chosen at random
 * (those with a chance by their chance, the others evenly), and a pool inside another one only if
 * that one chose it. Spawns that are in no pool always spawn.
 *
 * Then, as on CMaNGOS (`PoolManager::UpdatePool`), whenever a member's respawn time is up the pool rolls
 * again (`reroll`): the member comes back, or another member not up stands in for it, after a respawn
 * time of its own. A rare spawn moves between its places so.
 */
final class PoolChooser
{
    uint[uint] limits;                 /// `pool_template.max_limit`, by pool
    private PoolMember[][uint] members; // by pool
    private bool[uint] childPools;
    private bool[uint][PoolMember.Kind] pooled, chosen;
    private uint[uint][PoolMember.Kind] poolOf; // the pool each member is in

    /// Adds a member to a pool, giving its first assignment precedence over duplicate rules.
    void add(uint pool, PoolMember member)
    {
        if (inPool(member.kind, member.id))
            return;
        members[pool] ~= member;
        pooled[member.kind][member.id] = true;
        poolOf[member.kind][member.id] = pool;
        if (member.kind == PoolMember.Kind.pool)
            childPools[member.id] = true;
    }

    /// Whether a spawn is in a pool at all.
    bool inPool(PoolMember.Kind kind, uint id) const
    {
        const byKind = kind in poolOf;
        return byKind !is null && (id in *byKind) !is null;
    }

    /// Top-level pools with exactly one slot and only creature placements.
    package(dmangos.world) uint[][uint] singleCreaturePools() const
    {
        import std.algorithm.searching : all;

        uint[][uint] selected;
        foreach (pool, group; members)
            if (pool && group.length > 1 && pool !in childPools && limits.get(pool, 1) == 1
                && group.all!(member => member.kind == PoolMember.Kind.creature))
                foreach (member; group)
                    selected[pool] ~= member.id;
        return selected;
    }

    /// A single-choice creature pool's durable slot is its only active member, so all placements may roll.
    package(dmangos.world) uint rollSingleCreature(uint pool, uint id, ref Random rng) const
    {
        return roll(pool, PoolMember.Kind.creature, id, rng, true);
    }

    /// A map copy manages its own selection in single-slot game object pools.
    package(dmangos.world) uint singleGameObjectPool(uint id) const
    {
        import std.algorithm.searching : all;

        const pool = poolOf.get(PoolMember.Kind.gameObject, null).get(id, 0);
        return pool && pool !in childPools && limits.get(pool, 1) == 1
            && members.get(pool, null).all!(m => m.kind == PoolMember.Kind.gameObject) ? pool : 0;
    }

    package(dmangos.world) uint rollSingleGameObject(uint pool, uint id, ref Random rng) const
    {
        return roll(pool, PoolMember.Kind.gameObject, id, rng, true);
    }

    package(dmangos.world) uint[][uint] gameObjectPools() const
    {
        import std.algorithm.searching : all;

        uint[][uint] result;
        foreach (pool, group; members)
            if (pool && group.all!(member => member.kind == PoolMember.Kind.gameObject))
                foreach (member; group)
                    result[pool] ~= member.id;
        return result;
    }

    package(dmangos.world) uint rollWorldGameObject(uint pool, uint id, const(uint)[] occupied, ref Random rng) const
    {
        import std.algorithm.searching : canFind;

        return roll(pool, PoolMember.Kind.gameObject, id, rng, false, (uint spawn) => occupied.canFind(spawn));
    }

    /**
     * Member `id`'s respawn time is up: its pool rolls again (CMaNGOS's `RollOne` with it as the trigger), among
     * itself and the members of its kind not up. Returns the one that spawns: `id` itself, or another that is up
     * from now (and `id` not); 0 if `id` is not up in its pool (it stays away) or not in one.
     */
    uint reroll(PoolMember.Kind kind, uint id, ref Random rng)
    {
        if (!inPool(kind, id) || !spawns(kind, id))
            return 0;
        const found = roll(poolOf[kind][id], kind, id, rng);
        if (found != id)
        {
            chosen[kind].remove(id);
            chosen[kind][found] = true;
        }
        return found;
    }

    private uint roll(uint pool, PoolMember.Kind kind, uint id, ref Random rng, bool singleChoice = false,
        scope bool delegate(uint) occupied = null) const
    {
        import std.random : randomShuffle, uniform01;

        auto candidates = members.get(pool, null).dup;
        randomShuffle(candidates, rng);
        bool eligible(const ref PoolMember m)
        {
            return m.kind == kind
                && (singleChoice || m.id == id || !(occupied is null ? spawns(kind, m.id) : occupied(m.id)));
        }
        uint found;
        uint fallback; // the first with a chance, if no roll hits one and none is without
        const roll = uniform01(rng) * 100;
        foreach (ref m; candidates)
            if (m.chance > 0 && eligible(m))
            {
                if (!fallback)
                    fallback = m.id;
                if (roll < m.chance)
                {
                    found = m.id;
                    break;
                }
            }
        if (!found)
            foreach (ref m; candidates)
                if (m.chance == 0 && eligible(m))
                {
                    found = m.id;
                    break;
                }
        return found ? found : (fallback ? fallback : id);
    }

    /// Chooses the members of every top-level pool, and of the pools those choose.
    void choose(ref Random rng)
    {
        foreach (pool, _; members)
            if (pool !in childPools)
                choosePool(pool, rng);
    }

    /// Whether a spawn is in the world: in no pool, or chosen.
    bool spawns(PoolMember.Kind kind, uint id) const
    {
        const inPool = kind in pooled;
        if (inPool is null || id !in *inPool)
            return true;
        const picked = kind in chosen;
        return picked !is null && (id in *picked) !is null;
    }

private:
    void choosePool(uint pool, ref Random rng)
    {
        import std.random : randomShuffle, uniform01;

        auto candidates = members.get(pool, null).dup;
        const limit = limits.get(pool, 1);
        size_t picked;
        // Members with a chance get one roll among them; the rest share what remains, evenly.
        float roll = uniform01(rng) * 100;
        foreach (ref member; candidates)
            if (member.chance > 0 && picked < limit)
            {
                if (roll < member.chance)
                {
                    pick(member, rng);
                    ++picked;
                    break;
                }
                roll -= member.chance;
            }
        randomShuffle(candidates, rng);
        foreach (ref member; candidates)
        {
            if (picked >= limit)
                break;
            if (member.chance > 0)
                continue;
            pick(member, rng);
            ++picked;
        }
    }

    void pick(const PoolMember member, ref Random rng)
    {
        chosen[member.kind][member.id] = true;
        if (member.kind == PoolMember.Kind.pool)
            choosePool(member.id, rng);
    }
}

/// A placement assigned by GUID keeps its membership when a creature-template pool also includes it.
unittest
{
    auto pools = new PoolChooser;
    pools.limits[2] = 0;
    enum creature = PoolMember.Kind.creature;
    pools.add(1, PoolMember(creature, 30));
    pools.add(2, PoolMember(creature, 30));
    pools.add(2, PoolMember(creature, 31));
    auto rng = Random(7);
    pools.choose(rng);
    assert(pools.spawns(creature, 30) && !pools.spawns(creature, 31));
    assert(pools.reroll(creature, 30, rng) == 30);
}

unittest
{
    auto pools = new PoolChooser;
    pools.limits[1] = 1;
    pools.limits[2] = 2;
    foreach (guid; [10u, 11, 12])
        pools.add(1, PoolMember(PoolMember.Kind.gameObject, guid));
    pools.add(3, PoolMember(PoolMember.Kind.pool, 2));
    pools.limits[3] = 0;
    foreach (guid; [20u, 21, 22])
        pools.add(2, PoolMember(PoolMember.Kind.creature, guid));
    auto rng = Random(7);
    pools.choose(rng);
    size_t spawned;
    foreach (guid; [10u, 11, 12])
        spawned += pools.spawns(PoolMember.Kind.gameObject, guid);
    assert(spawned == 1, "one of the three");
    assert(!pools.spawns(PoolMember.Kind.creature, 20) && !pools.spawns(PoolMember.Kind.creature, 21),
        "pool 3 may spawn no member, so pool 2 is not chosen");
    assert(pools.spawns(PoolMember.Kind.creature, 99), "not in a pool");

    // A rare spawn with three places: each time it comes back it may be at another, never at two at once.
    uint up;
    foreach (guid; [10u, 11, 12])
        if (pools.spawns(PoolMember.Kind.gameObject, guid))
            up = guid;
    assert(pools.reroll(PoolMember.Kind.gameObject, up == 10 ? 11 : 10, rng) == 0, "one not up stays away");
    bool[uint] seen;
    foreach (_; 0 .. 60)
    {
        const next = pools.reroll(PoolMember.Kind.gameObject, up, rng);
        assert(next != 0);
        seen[next] = true;
        size_t count;
        foreach (guid; [10u, 11, 12])
            count += pools.spawns(PoolMember.Kind.gameObject, guid);
        assert(count == 1 && pools.spawns(PoolMember.Kind.gameObject, next), "one up, the one rolled");
        up = next;
    }
    assert(seen.length == 3, "in time, at every place");
    assert(pools.reroll(PoolMember.Kind.creature, 99, rng) == 0, "not in a pool");
}

struct SpawnGroupCondition
{
    uint condition, expression;
    bool opCast(T : bool)() const { return condition || expression; }
}

/**
 * Spawn groups (`spawn_group`, `spawn_group_spawn`, `spawn_group_entry`): selected placements,
 * their conditions and entries for placements without their own.
 */
final class SpawnGroups
{
    private static struct Group
    {
        uint type;          // 0 creatures, 1 game objects
        int maxCount;       // 0: every member
        SpawnGroupCondition gate; // WorldState is a condition entry, not a state variable ID
        uint[] guids;
        uint[] entries;
        uint[] chances;
        uint[] minCounts, maxCounts; // per entry: at least, at most so many members (0: no limit)
    }

    private uint[uint] assigned; // spawn guid -> the entry its group gave it (`choose`)

    private Group[uint] groups;
    private uint[uint][2] groupOf;     // type -> spawn guid -> group
    private bool[uint][2] active;      // type -> spawn guids that are up

    ///
    void add(uint id, uint type, int maxCount, uint expression = 0, uint condition = 0)
    {
        groups[id] = Group(type, maxCount, SpawnGroupCondition(condition, expression));
    }

    ///
    void addSpawn(uint id, uint guid)
    {
        if (auto group = id in groups)
            if (group.type < 2)
            {
                group.guids ~= guid;
                groupOf[group.type][guid] = id;
            }
    }

    ///
    void addEntry(uint id, uint entry, uint chance, uint minCount = 0, uint maxCount = 0)
    {
        if (auto group = id in groups)
        {
            group.entries ~= entry;
            group.chances ~= chance;
            group.minCounts ~= minCount;
            group.maxCounts ~= maxCount;
        }
    }

    /// Chooses which members of each group are up.
    void choose(ref Random rng)
    {
        import std.random : randomShuffle;

        foreach (id, ref group; groups)
        {
            if (group.type >= 2)
                continue;
            auto members = group.guids.dup;
            // Each worker selects the same placements for a gate that can open in several regions.
            if (group.gate)
            {
                import std.algorithm.sorting : sort;
                members.sort();
                auto seeded = Random(id);
                randomShuffle(members, seeded);
                assignEntries(group, selected(group, members), seeded);
            }
            else
            {
                randomShuffle(members, rng);
                assignEntries(group, selected(group, members), rng);
            }
            foreach (guid; selected(group, members))
                active[group.type][guid] = true;
        }
    }

    private static uint[] selected(const ref Group group, uint[] members)
    {
        return group.maxCount > 0 && group.maxCount < members.length ? members[0 .. group.maxCount] : members;
    }

    /// The condition that selected placement checks when its map is loaded.
    SpawnGroupCondition condition(uint type, uint guid) const
    {
        if (const id = guid in groupOf[type])
            return groups[*id].gate;
        return SpawnGroupCondition.init;
    }

    /**
     * A group's entries for its members: each entry's `MinCount` first (one Lady Anacondra),
     * then the rest by chance among the entries not at their `MaxCount` (three Druids of the Fang).
     */
    private void assignEntries(const ref Group group, const(uint)[] members, ref Random rng)
    {
        import std.random : uniform;

        if (group.entries.length == 0)
            return;
        auto used = new uint[group.entries.length];
        size_t next;
        foreach (i, minimum; group.minCounts)
            foreach (_; 0 .. minimum)
                if (next < members.length)
                {
                    assigned[members[next++]] = group.entries[i];
                    ++used[i];
                }
        foreach (guid; members[next .. $])
        {
            uint total;
            size_t open, last;
            foreach (i; 0 .. group.entries.length)
                if (group.maxCounts[i] == 0 || used[i] < group.maxCounts[i])
                {
                    total += group.chances[i];
                    ++open;
                    last = i;
                }
            if (open == 0)
                break;
            size_t pick = last;
            if (total == 0)
            {
                auto n = uniform(0, open, rng);
                foreach (i; 0 .. group.entries.length)
                    if (group.maxCounts[i] == 0 || used[i] < group.maxCounts[i])
                        if (n-- == 0)
                        {
                            pick = i;
                            break;
                        }
            }
            else
            {
                auto roll = uniform(0, total, rng);
                foreach (i; 0 .. group.entries.length)
                    if (group.maxCounts[i] == 0 || used[i] < group.maxCounts[i])
                    {
                        if (roll < group.chances[i])
                        {
                            pick = i;
                            break;
                        }
                        roll -= group.chances[i];
                    }
            }
            assigned[guid] = group.entries[pick];
            ++used[pick];
        }
    }

    /// Whether a spawn is up: in no group, or chosen.
    bool spawns(uint type, uint guid) const
    {
        return guid !in groupOf[type] || (guid in active[type]) !is null;
    }

    /// An entry for a member without one: by the entries' chances, or evenly; 0 if the group has none.
    uint entryFor(uint guid, ref Random rng) const
    {
        import std.random : uniform;

        if (const entry = guid in assigned)
            return *entry;
        foreach (type; 0 .. 2)
            if (const id = guid in groupOf[type])
            {
                const group = groups[*id];
                if (group.entries.length == 0)
                    return 0;
                uint total;
                foreach (chance; group.chances)
                    total += chance;
                if (total == 0)
                    return group.entries[uniform(0, group.entries.length, rng)];
                auto roll = uniform(0, total, rng);
                foreach (i, chance; group.chances)
                {
                    if (roll < chance)
                        return group.entries[i];
                    roll -= chance;
                }
                return group.entries[$ - 1];
            }
        return 0;
    }
}

unittest
{
    auto groups = new SpawnGroups;
    groups.add(1, 0, 1);
    groups.add(2, 0, 0, 200);
    groups.add(3, 1, 0, 0, 100);
    groups.addSpawn(3, 27);
    foreach (guid; [5u, 6, 7])
        groups.addSpawn(1, guid);
    groups.addSpawn(2, 9);
    groups.addEntry(1, 100, 0);
    groups.addEntry(1, 101, 0);
    auto rng = Random(3);
    groups.choose(rng);
    assert(groups.spawns(0, 5) + groups.spawns(0, 6) + groups.spawns(0, 7) == 1, "MaxCount 1");
    assert(groups.spawns(0, 9) && groups.condition(0, 9).expression == 200);
    assert(groups.spawns(0, 42) && groups.spawns(1, 5));
    assert(groups.spawns(1, 27) && groups.condition(1, 27).condition == 100);
    const entry = groups.entryFor(5, rng);

    // `MinCount` and `MaxCount`: one Lady Anacondra and three Druids of the Fang among four spots.
    {
        auto fang = new SpawnGroups;
        fang.add(4300001, 0, 0);
        foreach (guid; [1u, 2, 3, 4])
            fang.addSpawn(4300001, guid);
        fang.addEntry(4300001, 3671, 0, 1, 1);
        fang.addEntry(4300001, 3840, 0, 3, 3);
        foreach (seed; 0 .. 20)
        {
            auto r = Random(seed);
            fang.choose(r);
            uint ladies;
            foreach (guid; [1u, 2, 3, 4])
                ladies += fang.entryFor(guid, r) == 3671;
            assert(ladies == 1, "one Anacondra");
        }
    }
    assert(entry == 100 || entry == 101);
}

// Every loot store exists from the start (the loader fills them; a missing one would crash it).
unittest
{
    import dmangos.world.character.loot : LootStore;

    auto data = new WorldData;
    static foreach (member; __traits(allMembers, typeof(data.loot)))
        static if (is(typeof(__traits(getMember, data.loot, member)) == LootStore))
            assert(__traits(getMember, data.loot, member) !is null, "the " ~ member ~ " loot store");
}

unittest
{
    import dmangos.world.data.clientdata : EnchantmentConditionEntry;

    static uint[4] gems(uint meta, uint red, uint yellow, uint blue) { return [meta, red, yellow, blue]; }
    // "Requires at least 2 Blue gems" (5: at least, 4: blue, 2)
    EnchantmentConditionEntry twoBlue;
    twoBlue.color[0] = 4;
    twoBlue.comparator[0] = 5;
    twoBlue.value[0] = 2;
    assert(WorldData.conditionMet(twoBlue, gems(1, 0, 0, 2)) && !WorldData.conditionMet(twoBlue, gems(1, 3, 3, 1)));
    // "Requires more Red gems than Blue gems" (3: more than, 2: red, compared with 4: blue)
    EnchantmentConditionEntry redOverBlue;
    redOverBlue.color[0] = 2;
    redOverBlue.comparator[0] = 3;
    redOverBlue.compareColor[0] = 4;
    assert(WorldData.conditionMet(redOverBlue, gems(0, 2, 0, 1)) && !WorldData.conditionMet(redOverBlue, gems(0, 1, 0, 1)));
    const EnchantmentConditionEntry none;
    assert(WorldData.conditionMet(none, gems(0, 0, 0, 0)), "no rules: always met");
}
