/**
 * Rows of the world database as `WorldData` (`dmangos.world.data.worlddata`) reads them: each field names its column
 * (`MySqlConnection.select`), so a column added to, or moved in, a SELECT cannot be read as another. The fields keep
 * the types the columns were read as before; the records the world uses are made from them.
 */
module dmangos.world.data.worldrows;

import dmangos.clientversion : byVersion, isTbc, isWotlk;
import dmangos.mysql : Column;
import dmangos.scripting.api : Location, Waypoint;
import dmangos.world.creatures.creature : CreatureClassStats;
import dmangos.world.creatures.motion : pathFacing;
import dmangos.world.data.worlddata : SpawnDataTemplate;
import dmangos.world.instances.bgqueue : BattlegroundTemplate;
import dmangos.world.objects.gameobject : GameObjectSpawn, GameObjectTemplate;

package(dmangos.world):

/// Where a new character starts.
struct PlayerCreateRow
{
    ubyte race;
    @Column("class") ubyte classId;
    uint map, zone;
    float x = 0, y = 0, z = 0, orientation = 0;
}

/// One of a new character's starting items.
struct PlayerCreateItemRow
{
    ubyte race;
    @Column("class") ubyte classId;
    uint item, amount;
}

/// A starting skill for the races and classes its masks allow.
struct PlayerCreateSkillRow
{
    @Column("race_mask") uint raceMask;
    @Column("class_mask") uint classMask;
    uint skill, step;
}

/// One of a new character's starting spells.
struct PlayerCreateSpellRow
{
    ubyte race;
    @Column("class") ubyte classId;
    uint spell;
}

/// An action on a new character's bars.
struct PlayerCreateActionRow
{
    ubyte race;
    @Column("class") ubyte classId;
    ubyte button;
    uint action;
    ubyte type;
}

/// A class's base health and mana at one level.
struct PlayerClassLevelRow
{
    @Column("class") uint classId;
    uint level;
    @Column("base_health") uint baseHealth;
    @Column("base_mana") uint baseMana;
}

/// The starting stats for a race, class and level.
struct PlayerLevelRow
{
    ubyte race;
    @Column("class") ubyte classId;
    uint level, strength, agility, stamina, intellect, spirit;
}

/// A `gameobject_def` row, in `GameObjectTemplate`'s order.
struct GameObjectDefRow
{
    @Column("id") uint entry;
    uint type;
    @Column("display_id") uint displayId;
    string name;
    uint faction, flags;
    float size = 1;
    @Column("data_%s") int[24] data;
    @Column("extra_flags") uint extraFlags;
    @Column("icon_name") string iconName;
    @Column("cast_bar_caption") string castBarCaption;

    GameObjectTemplate toTemplate() const
    {
        return GameObjectTemplate(this.tupleof);
    }
}

/// A `gameobject_spawn` row (`gameObjectSpawnQuery` is its SELECT).
struct GameObjectSpawnRow
{
    @Column("id") uint guid;
    @Column("def_id") uint entry;
    uint map;
    float x = 0, y = 0, z = 0, orientation = 0;
    @Column("rotation_%s") float[4] rotation = 0;
    @Column("respawn_min_seconds") int respawnSeconds;
    @Column(isTbc ? "spawn_mask" : "1") uint spawnMask;

    GameObjectSpawn toSpawn() const
    {
        return GameObjectSpawn(guid, entry, map, x, y, z, orientation, rotation, respawnSeconds, cast(ubyte) spawnMask);
    }
}

/// A `creature_class_level_stats` row (2.4.3's and 3.3.5a's expansions' columns, 0 where the version has none).
struct ClassStatsRow
{
    uint level;
    @Column("class") uint classId;
    @Column("base_health_expansion_0") uint baseHealth;
    @Column("base_mana") uint baseMana;
    @Column("base_damage_expansion_0") float baseDamage = 0;
    @Column("base_melee_attack_power") float baseMeleeAttackPower = 0;
    @Column("base_ranged_attack_power") float baseRangedAttackPower = 0;
    @Column("base_armor") float baseArmor = 0;
    @Column(isTbc ? "base_health_expansion_1" : "0") uint baseHealthExp1;
    @Column(isTbc ? "base_damage_expansion_1" : "0") float baseDamageExp1 = 0;
    @Column(isWotlk ? "base_health_expansion_2" : "0") uint baseHealthExp2;
    @Column(isWotlk ? "base_damage_expansion_2" : "0") float baseDamageExp2 = 0;

    CreatureClassStats toStats() const
    {
        return CreatureClassStats(this.tupleof[2 .. $]);
    }
}

/// A `battleground` row.
struct BattlegroundRow
{
    uint id;
    @Column("min_players_per_team") uint minPerTeam;
    @Column("max_players_per_team") uint maxPerTeam;
    @Column("min_level") uint minLevel;
    @Column("max_level") uint maxLevel;
    @Column("alliance_start_location") uint allianceStart;
    @Column("horde_start_location") uint hordeStart;
    @Column("start_max_distance") float startMaxDistance = 0;
    @Column("player_skin_reference_loot_id") uint skinLoot;

    BattlegroundTemplate toTemplate() const
    {
        return BattlegroundTemplate(cast(ubyte) id, minPerTeam, maxPerTeam, cast(ubyte) minLevel, cast(ubyte) maxLevel,
            [allianceStart, hordeStart], startMaxDistance, skinLoot);
    }
}

/// A `creature_spawn_data_def` row.
struct SpawnDataRow
{
    uint id;
    @Column("npc_flags") long npcFlags;
    @Column("unit_flags") long unitFlags;
    uint faction;
    @Column("display_id") uint modelId;
    @Column("equipment_id") int equipmentId;
    @Column("current_health") uint curHealth;
    @Column("current_mana") uint curMana;
    @Column("spawn_flags") uint spawnFlags;
    @Column("relay_id") uint relayId;

    SpawnDataTemplate toTemplate() const
    {
        return SpawnDataTemplate(this.tupleof[1 .. $]);
    }
}

/// A spell group's stacking rule.
struct SpellGroupRow
{
    uint id, rule;
}

/// A group's members can name spells or other groups.
struct SpellGroupMemberRow
{
    @Column("spell_group_id") int group;
    @Column("spell_id") int spell;
}

/// A creature spell's condition and the two counts it can make of its enemies.
struct CombatConditionRow
{
    int id;
    @Column("world_state_expression_id") uint expression;
    @Column("self_condition_id") int self;
    @Column("target_condition_id") int target;
    @Column("enemy_condition_logic") uint enemyLogic;
    @Column("enemy_condition_id_%s") int[2] enemy;
    @Column("enemy_condition_op_%s") uint[2] op;
    @Column("enemy_condition_count_%s") uint[2] count;
}

/// A condition's eight tests, with 0 for an unused slot.
struct UnitConditionRow
{
    int id;
    uint flags;
    uint[8] variable, op;
    int[8] value;
}

/// A creature spell with its target, timers and combat condition.
struct CreatureSpellListRow
{
    uint id;
    @Column("spell_id") uint spell;
    uint flags;
    @Column("target_id") int target;
    uint availability, probability;
    @Column("initial_min") uint initialMin;
    @Column("initial_max") uint initialMax;
    @Column("repeat_min") uint repeatMin;
    @Column("repeat_max") uint repeatMax;
    @Column("combat_condition") int condition;
}

/// A recipe discovered while crafting.
struct SkillDiscoveryRow
{
    @Column("spell_id") uint spell;
    @Column("required_spell") uint requiredSpell;
    float chance;
    @Column("required_skill_value") uint requiredSkillValue;
}

/// Extra items awarded for a craft.
struct SkillExtraItemRow
{
    @Column("spell_id") uint spell;
    @Column("required_specialization") uint specialization;
    float chance;
    @Column("max_count") uint maxCount;
    @Column("perfect_item_id") uint perfect;
}

/// A spell given or allowed by an area and its conditions.
struct AreaSpellRow
{
    uint spell, area;
    @Column("quest_start") uint questStart;
    @Column("quest_start_states") ubyte questStartStates;
    @Column("quest_end") uint questEnd;
    @Column("quest_end_states") ubyte questEndStates;
    @Column("condition_id") uint condition;
    @Column("aura_spell") int auraSpell;
    @Column("race_mask") uint raceMask;
    ubyte gender, automatic;
}

/// A spawn shown during specified states of a quest.
struct QuestSpawnPhaseRow
{
    @Column("spawn_type") string kind;
    @Column("spawn_guid") uint spawn;
    @Column("quest_id") uint quest;
    @Column("visible_states") uint states;
}

/// A spell cast when a player clicks a creature.
struct SpellClickRow
{
    @Column("creature_def_id") uint creature;
    @Column("spell_id") uint spell;
    @Column("cast_flags") uint castFlags;
    @Column("user_type") uint userType;
}

/// A spell's cone angle, with a negative value for a cone behind its caster.
struct SpellConeRow
{
    @Column("spell_id") uint spell;
    @Column("cone_degrees") int degrees;
}

/// The fishing skill needed in a zone.
struct FishingZoneRow
{
    @Column("zone_id") uint zone;
    @Column("required_skill") int skill;
}

/// The graveyard used for a ghost location and faction.
struct GraveyardZoneRow
{
    @Column("safe_location_id") uint location;
    @Column("ghost_location") uint ghost;
    @Column("link_kind") uint linkKind;
    uint faction;
}

/// A point used by a graveyard or battleground.
struct SafeLocationRow
{
    uint id, map;
    float x, y, z, orientation;
}

/// The battleground a creature queues players for.
struct BattlemasterRow
{
    @Column("creature_def_id") uint creature;
    @Column("battleground_id") uint battleground;
}

/// The battleground event that makes a creature or object spawn.
struct BattlegroundSpawnRow(string spawnColumn)
{
    @Column(spawnColumn) uint spawn;
    @Column("event_1") uint first;
    @Column("event_2") uint second;
}

/// A string sent by the server.
struct ServerStringRow
{
    uint id;
    string text;
}

/// The script named for an entry in one of the world tables that bind scripts.
struct ScriptNameRow(string entryColumn = "id")
{
    @Column(entryColumn) uint entry;
    @Column("script_name") string name;
}

/// A point in a database escort path, with its wait and script.
struct EscortWaypointRow(bool named = false)
{
    private enum prefix = named ? "p." : "";

    @Column(named ? "p.path_id" : "creature_def_id") uint entry;
    @Column(prefix ~ "x") float x;
    @Column(prefix ~ "y") float y;
    @Column(prefix ~ "z") float z;
    @Column(prefix ~ "orientation") float orientation;
    @Column(prefix ~ "wait_ms") uint waitMs;
    @Column(prefix ~ "script_id") uint script;

    Waypoint toWaypoint() const
    {
        return Waypoint(Location(x, y, z, pathFacing(orientation)), waitMs, script);
    }
}

/// A script's text and the chat, emote and sound that accompany it.
struct ScriptTextRow
{
    int id;
    string text;
    @Column("type") uint chatType;
    uint language, emote, sound;
}

/// The settings of a dungeon or raid. Expansion clients report their ghost entrance in Map.dbc.
struct InstanceTemplateRow
{
    uint map;
    @Column(byVersion!("ghost_entrance_map", "-1", "-1")) int ghostMap;
    @Column(byVersion!("ghost_entrance_x", "0", "0")) float ghostX;
    @Column(byVersion!("ghost_entrance_y", "0", "0")) float ghostY;
    @Column("max_players") uint maxPlayers;
    @Column("reset_delay") uint resetDelay;
    @Column("mount_allowed") uint mountAllowed;
}
