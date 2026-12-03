-- Our world database, version 1 (docs/WORLD-DB-PROPOSAL.md). Written by tools/world/schema-sql.py from
-- tools/world/schema.py: change that, not this.

CREATE TABLE `dmangos_schema_version` (
  `version` int(10) unsigned NOT NULL,
  `applied` timestamp NOT NULL DEFAULT current_timestamp(),
  PRIMARY KEY (`version`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `scripted_areatrigger`.
CREATE TABLE `area_trigger_script` (
  `area_trigger_id` mediumint(9) NOT NULL,
  `script_name` char(64) NOT NULL,
  PRIMARY KEY (`area_trigger_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `areatrigger_tavern`.
CREATE TABLE `area_trigger_tavern` (
  `area_trigger_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `name` text DEFAULT NULL,
  PRIMARY KEY (`area_trigger_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `areatrigger_teleport`.
CREATE TABLE `area_trigger_teleport` (
  `area_trigger_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `name` text DEFAULT NULL,
  `required_level` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `required_item` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `required_item_2` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `required_item_heroic` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `required_item_heroic_2` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `required_quest_id` int(10) unsigned NOT NULL DEFAULT 0,
  `required_quest_id_heroic` int(10) unsigned NOT NULL DEFAULT 0,
  `target_map` smallint(5) unsigned NOT NULL DEFAULT 0,
  `target_x` float NOT NULL DEFAULT 0,
  `target_y` float NOT NULL DEFAULT 0,
  `target_z` float NOT NULL DEFAULT 0,
  `target_orientation` float NOT NULL DEFAULT 0,
  `condition_id` int(10) unsigned NOT NULL DEFAULT 0,
  `failed_text` text DEFAULT NULL,
  PRIMARY KEY (`area_trigger_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `battleground_template`.
CREATE TABLE `battleground` (
  `id` mediumint(8) unsigned NOT NULL,
  `min_players_per_team` smallint(5) unsigned NOT NULL DEFAULT 0,
  `max_players_per_team` smallint(5) unsigned NOT NULL DEFAULT 0,
  `min_level` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `max_level` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `alliance_start_location` mediumint(8) unsigned NOT NULL,
  `horde_start_location` mediumint(8) unsigned NOT NULL,
  `start_max_distance` float NOT NULL DEFAULT 0,
  `player_skin_reference_loot_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `battlemaster_entry`.
CREATE TABLE `battlemaster` (
  `creature_def_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `battleground_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`creature_def_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `broadcast_text`.
CREATE TABLE `broadcast_text` (
  `id` int(11) NOT NULL,
  `text_male` text DEFAULT NULL,
  `text_female` text DEFAULT NULL,
  `chat_type_id` int(11) NOT NULL DEFAULT 0,
  `language_id` int(11) NOT NULL DEFAULT 0,
  `emote_id_1` int(11) NOT NULL DEFAULT 0,
  `emote_id_2` int(11) NOT NULL DEFAULT 0,
  `emote_id_3` int(11) NOT NULL DEFAULT 0,
  `emote_delay_1` int(11) NOT NULL DEFAULT 0,
  `emote_delay_2` int(11) NOT NULL DEFAULT 0,
  `emote_delay_3` int(11) NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `combat_condition`.
CREATE TABLE `combat_condition` (
  `id` int(11) NOT NULL,
  `world_state_expression_id` int(11) NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `creature_ai_scripts`.
CREATE TABLE `creature_ai_event` (
  `id` int(10) unsigned NOT NULL,
  `creature_def_id` int(11) NOT NULL DEFAULT 0,
  `event_type` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `event_inverse_phase_mask` int(11) NOT NULL DEFAULT 0,
  `event_chance` int(10) unsigned NOT NULL DEFAULT 100,
  `event_flags` int(10) unsigned NOT NULL DEFAULT 0,
  `event_param_1` int(11) NOT NULL DEFAULT 0,
  `event_param_2` int(11) NOT NULL DEFAULT 0,
  `event_param_3` int(11) NOT NULL DEFAULT 0,
  `event_param_4` int(11) NOT NULL DEFAULT 0,
  `event_param_5` int(11) NOT NULL DEFAULT 0,
  `event_param_6` int(11) NOT NULL DEFAULT 0,
  `action_1_type` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `action_1_param_1` int(11) NOT NULL DEFAULT 0,
  `action_1_param_2` int(11) NOT NULL DEFAULT 0,
  `action_1_param_3` int(11) NOT NULL DEFAULT 0,
  `action_2_type` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `action_2_param_1` int(11) NOT NULL DEFAULT 0,
  `action_2_param_2` int(11) NOT NULL DEFAULT 0,
  `action_2_param_3` int(11) NOT NULL DEFAULT 0,
  `action_3_type` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `action_3_param_1` int(11) NOT NULL DEFAULT 0,
  `action_3_param_2` int(11) NOT NULL DEFAULT 0,
  `action_3_param_3` int(11) NOT NULL DEFAULT 0,
  `comment` varchar(255) NOT NULL DEFAULT '',
  `position` int(10) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `creature_ai_summons`.
CREATE TABLE `creature_ai_summon_spot` (
  `id` int(10) unsigned NOT NULL,
  `x` float NOT NULL DEFAULT 0,
  `y` float NOT NULL DEFAULT 0,
  `z` float NOT NULL DEFAULT 0,
  `orientation` float NOT NULL DEFAULT 0,
  `duration_seconds` int(10) unsigned NOT NULL DEFAULT 120,
  `comment` varchar(255) NOT NULL DEFAULT '',
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `creature_template_classlevelstats`.
CREATE TABLE `creature_class_level_stats` (
  `level` tinyint(4) NOT NULL,
  `class` tinyint(4) NOT NULL,
  `base_health_expansion_0` mediumint(8) unsigned NOT NULL DEFAULT 1,
  `base_health_expansion_1` mediumint(8) unsigned NOT NULL DEFAULT 1,
  `base_mana` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `base_damage_expansion_0` float NOT NULL DEFAULT 0,
  `base_damage_expansion_1` float NOT NULL DEFAULT 0,
  `base_melee_attack_power` float NOT NULL DEFAULT 0,
  `base_ranged_attack_power` float NOT NULL DEFAULT 0,
  `base_armor` mediumint(8) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`level`, `class`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `creature_template`.
CREATE TABLE `creature_def` (
  `id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `name` char(100) NOT NULL DEFAULT '',
  `subname` char(100) DEFAULT NULL,
  `min_level` tinyint(3) unsigned NOT NULL DEFAULT 1,
  `max_level` tinyint(3) unsigned NOT NULL DEFAULT 1,
  `display_id_1` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `display_id_2` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `heroic_entry` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `display_id_3` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `display_id_4` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `faction` smallint(5) unsigned NOT NULL DEFAULT 0,
  `scale` float NOT NULL DEFAULT 1,
  `family` tinyint(4) NOT NULL DEFAULT 0,
  `creature_type` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `inhabit_type` tinyint(3) unsigned NOT NULL DEFAULT 3,
  `regenerate_stats` tinyint(3) unsigned NOT NULL DEFAULT 3,
  `racial_leader` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `npc_flags` int(10) unsigned NOT NULL DEFAULT 0,
  `unit_flags` int(10) unsigned NOT NULL DEFAULT 0,
  `dynamic_flags` int(10) unsigned NOT NULL DEFAULT 0,
  `extra_flags` int(10) unsigned NOT NULL DEFAULT 0,
  `creature_type_flags` int(10) unsigned NOT NULL DEFAULT 0,
  `static_flags_1` int(10) unsigned NOT NULL DEFAULT 0,
  `speed_walk` float NOT NULL DEFAULT 0,
  `speed_run` float NOT NULL DEFAULT 0,
  `detection` int(10) unsigned NOT NULL DEFAULT 18,
  `call_for_help` int(10) unsigned NOT NULL DEFAULT 0,
  `pursuit` int(10) unsigned NOT NULL DEFAULT 0,
  `leash` int(10) unsigned NOT NULL DEFAULT 0,
  `class` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `rank` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `expansion` tinyint(4) NOT NULL DEFAULT -1,
  `health_multiplier` float NOT NULL DEFAULT 1,
  `power_multiplier` float NOT NULL DEFAULT 1,
  `damage_multiplier` float NOT NULL DEFAULT 1,
  `damage_variance` float NOT NULL DEFAULT 0.4,
  `armor_multiplier` float NOT NULL DEFAULT 1,
  `experience_multiplier` float NOT NULL DEFAULT 1,
  `min_level_health` int(10) unsigned NOT NULL DEFAULT 0,
  `max_level_health` int(10) unsigned NOT NULL DEFAULT 0,
  `min_level_mana` int(10) unsigned NOT NULL DEFAULT 0,
  `max_level_mana` int(10) unsigned NOT NULL DEFAULT 0,
  `min_melee_damage` float NOT NULL DEFAULT 0,
  `max_melee_damage` float NOT NULL DEFAULT 0,
  `min_ranged_damage` float NOT NULL DEFAULT 0,
  `max_ranged_damage` float NOT NULL DEFAULT 0,
  `armor` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `melee_attack_power` int(10) unsigned NOT NULL DEFAULT 0,
  `ranged_attack_power` smallint(5) unsigned NOT NULL DEFAULT 0,
  `melee_attack_time_ms` int(10) unsigned NOT NULL DEFAULT 2000,
  `ranged_attack_time_ms` int(10) unsigned NOT NULL DEFAULT 2000,
  `damage_school` tinyint(4) NOT NULL DEFAULT 0,
  `loot_min_copper` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `loot_max_copper` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `loot_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `pickpocket_loot_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `skinning_loot_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `mechanic_immune_mask` int(10) unsigned NOT NULL DEFAULT 0,
  `school_immune_mask` int(10) unsigned NOT NULL DEFAULT 0,
  `resistance_holy` smallint(6) NOT NULL DEFAULT 0,
  `resistance_fire` smallint(6) NOT NULL DEFAULT 0,
  `resistance_nature` smallint(6) NOT NULL DEFAULT 0,
  `resistance_frost` smallint(6) NOT NULL DEFAULT 0,
  `resistance_shadow` smallint(6) NOT NULL DEFAULT 0,
  `resistance_arcane` smallint(6) NOT NULL DEFAULT 0,
  `pet_spell_data_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `movement_type` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `trainer_type` tinyint(4) NOT NULL DEFAULT 0,
  `trainer_spell` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `civilian` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `trainer_class` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `trainer_race` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `trainer_template_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `vendor_template_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `equipment_template_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `gossip_menu_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `spell_list` int(11) NOT NULL DEFAULT 0,
  `script_name` char(64) NOT NULL DEFAULT '',
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `creature_template_addon`.
CREATE TABLE `creature_def_addon` (
  `creature_def_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `mount` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `stand_state` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `sheath_state` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `emote` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `auras` text DEFAULT NULL,
  PRIMARY KEY (`creature_def_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `creature_linking_template`.
CREATE TABLE `creature_def_link` (
  `creature_def_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `map` smallint(5) unsigned NOT NULL DEFAULT 0,
  `master_creature_def_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `flags` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `search_range` mediumint(8) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`creature_def_id`, `map`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `creature_template_spells`.
CREATE TABLE `creature_def_spells` (
  `creature_def_id` mediumint(8) unsigned NOT NULL,
  `set_id` int(10) unsigned NOT NULL DEFAULT 0,
  `spell_1` mediumint(8) unsigned NOT NULL,
  `spell_2` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `spell_3` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `spell_4` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `spell_5` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `spell_6` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `spell_7` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `spell_8` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `spell_9` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `spell_10` mediumint(8) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`creature_def_id`, `set_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `creature_movement_template`.
CREATE TABLE `creature_def_waypoint` (
  `creature_def_id` mediumint(8) unsigned NOT NULL,
  `path_id` int(10) unsigned NOT NULL DEFAULT 0,
  `point` mediumint(8) unsigned NOT NULL,
  `x` float NOT NULL,
  `y` float NOT NULL,
  `z` float NOT NULL,
  `orientation` float NOT NULL DEFAULT 100,
  `wait_ms` int(10) unsigned NOT NULL DEFAULT 0,
  `script_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `comment` text DEFAULT NULL,
  PRIMARY KEY (`creature_def_id`, `path_id`, `point`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `creature_equip_template`.
CREATE TABLE `creature_equipment` (
  `id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `item_1` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `item_2` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `item_3` mediumint(8) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `creature_immunities`.
CREATE TABLE `creature_immunity` (
  `creature_def_id` int(10) unsigned NOT NULL,
  `set_id` int(10) unsigned NOT NULL DEFAULT 0,
  `type` tinyint(3) unsigned NOT NULL,
  `value` int(10) unsigned NOT NULL,
  PRIMARY KEY (`creature_def_id`, `set_id`, `type`, `value`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `creature_onkill_reputation`.
CREATE TABLE `creature_kill_reputation` (
  `creature_def_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `faction_1` smallint(6) NOT NULL DEFAULT 0,
  `faction_2` smallint(6) NOT NULL DEFAULT 0,
  `max_standing_1` tinyint(4) NOT NULL DEFAULT 0,
  `is_team_award_1` tinyint(4) NOT NULL DEFAULT 0,
  `value_1` mediumint(9) NOT NULL DEFAULT 0,
  `max_standing_2` tinyint(4) NOT NULL DEFAULT 0,
  `is_team_award_2` tinyint(4) NOT NULL DEFAULT 0,
  `value_2` mediumint(9) NOT NULL DEFAULT 0,
  `team_dependent` tinyint(3) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`creature_def_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `creature_model_info`.
CREATE TABLE `creature_model` (
  `display_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `bounding_radius` float NOT NULL DEFAULT 0,
  `combat_reach` float NOT NULL DEFAULT 0,
  `gender` tinyint(3) unsigned NOT NULL DEFAULT 2,
  PRIMARY KEY (`display_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `creature`.
CREATE TABLE `creature_spawn` (
  `id` int(10) unsigned NOT NULL AUTO_INCREMENT,
  `def_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `map` smallint(5) unsigned NOT NULL DEFAULT 0,
  `spawn_mask` tinyint(3) unsigned NOT NULL DEFAULT 1,
  `x` double NOT NULL DEFAULT 0.00000000000000000000,
  `y` double NOT NULL DEFAULT 0.00000000000000000000,
  `z` double NOT NULL DEFAULT 0.00000000000000000000,
  `orientation` double NOT NULL DEFAULT 0.00000000000000000000,
  `respawn_min_seconds` int(10) unsigned NOT NULL DEFAULT 120,
  `respawn_max_seconds` int(10) unsigned NOT NULL DEFAULT 120,
  `wander_distance` float NOT NULL DEFAULT 5,
  `movement_type` tinyint(3) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`),
  KEY `def_id` (`def_id`),
  KEY `map` (`map`)
) ENGINE=InnoDB AUTO_INCREMENT=10000000 DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `creature_addon`.
CREATE TABLE `creature_spawn_addon` (
  `creature_spawn_id` int(10) unsigned NOT NULL DEFAULT 0,
  `mount` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `stand_state` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `sheath_state` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `emote` int(10) unsigned NOT NULL DEFAULT 0,
  `auras` text DEFAULT NULL,
  PRIMARY KEY (`creature_spawn_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `creature_battleground`.
CREATE TABLE `creature_spawn_battleground` (
  `creature_spawn_id` int(10) unsigned NOT NULL,
  `event_1` tinyint(3) unsigned NOT NULL,
  `event_2` tinyint(3) unsigned NOT NULL,
  PRIMARY KEY (`creature_spawn_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `creature_spawn_data`.
CREATE TABLE `creature_spawn_data` (
  `creature_spawn_id` int(10) unsigned NOT NULL,
  `creature_spawn_data_def_id` int(10) unsigned NOT NULL,
  PRIMARY KEY (`creature_spawn_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `creature_spawn_data_template`.
CREATE TABLE `creature_spawn_data_def` (
  `id` int(10) unsigned NOT NULL,
  `npc_flags` int(11) NOT NULL DEFAULT -1,
  `unit_flags` bigint(20) NOT NULL DEFAULT -1,
  `faction` int(10) unsigned NOT NULL DEFAULT 0,
  `display_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `equipment_id` mediumint(9) NOT NULL DEFAULT -1,
  `current_health` int(10) unsigned NOT NULL DEFAULT 0,
  `current_mana` int(10) unsigned NOT NULL DEFAULT 0,
  `spawn_flags` int(10) unsigned NOT NULL DEFAULT 0,
  `relay_id` int(10) unsigned NOT NULL DEFAULT 0,
  `name` varchar(200) NOT NULL DEFAULT '',
  PRIMARY KEY (`id`, `npc_flags`, `unit_flags`, `display_id`, `equipment_id`, `current_health`, `current_mana`, `spawn_flags`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `creature_spawn_entry`.
CREATE TABLE `creature_spawn_entry` (
  `creature_spawn_id` int(10) unsigned NOT NULL DEFAULT 0,
  `creature_def_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`creature_spawn_id`, `creature_def_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `npc_gossip`.
CREATE TABLE `creature_spawn_gossip` (
  `creature_spawn_id` int(10) unsigned NOT NULL DEFAULT 0,
  `npc_text_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`creature_spawn_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `creature_linking`.
CREATE TABLE `creature_spawn_link` (
  `creature_spawn_id` int(10) unsigned NOT NULL,
  `master_creature_spawn_id` int(10) unsigned NOT NULL,
  `flags` mediumint(8) unsigned NOT NULL,
  PRIMARY KEY (`creature_spawn_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `creature_movement`.
CREATE TABLE `creature_spawn_waypoint` (
  `creature_spawn_id` int(10) unsigned NOT NULL,
  `point` mediumint(8) unsigned NOT NULL,
  `x` float NOT NULL,
  `y` float NOT NULL,
  `z` float NOT NULL,
  `orientation` float NOT NULL DEFAULT 100,
  `wait_ms` int(10) unsigned NOT NULL DEFAULT 0,
  `script_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `comment` text DEFAULT NULL,
  PRIMARY KEY (`creature_spawn_id`, `point`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `creature_spell_list`.
CREATE TABLE `creature_spell_list` (
  `id` int(11) NOT NULL,
  `position` int(11) NOT NULL,
  `spell_id` int(11) NOT NULL,
  `flags` int(11) NOT NULL,
  `combat_condition` int(11) NOT NULL DEFAULT -1,
  `target_id` int(11) NOT NULL,
  `script_id` int(11) NOT NULL,
  `availability` int(11) NOT NULL,
  `probability` int(11) NOT NULL,
  `initial_min` int(11) NOT NULL,
  `initial_max` int(11) NOT NULL,
  `repeat_min` int(11) NOT NULL,
  `repeat_max` int(11) NOT NULL,
  `comment` varchar(255) NOT NULL,
  PRIMARY KEY (`id`, `position`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `dbscripts_on_*`.
CREATE TABLE `db_script` (
  `kind` enum('creature_death','creature_movement','event','gameobject_def_use','gameobject_use','gossip','quest_end','quest_start','relay','spell') NOT NULL,
  `id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `step` smallint(5) unsigned NOT NULL,
  `delay` int(10) unsigned NOT NULL DEFAULT 0,
  `priority` int(10) unsigned NOT NULL DEFAULT 0,
  `command` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `data_long_1` int(10) unsigned NOT NULL DEFAULT 0,
  `data_long_2` int(10) unsigned NOT NULL DEFAULT 0,
  `data_long_3` int(10) unsigned NOT NULL DEFAULT 0,
  `buddy_creature_def_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `search_radius` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `data_flags` int(10) unsigned NOT NULL DEFAULT 0,
  `data_int_1` int(11) NOT NULL DEFAULT 0,
  `data_int_2` int(11) NOT NULL DEFAULT 0,
  `data_int_3` int(11) NOT NULL DEFAULT 0,
  `data_int_4` int(11) NOT NULL DEFAULT 0,
  `x` float NOT NULL DEFAULT 0,
  `y` float NOT NULL DEFAULT 0,
  `z` float NOT NULL DEFAULT 0,
  `orientation` float NOT NULL DEFAULT 0,
  `condition_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `comment` varchar(255) NOT NULL DEFAULT '',
  PRIMARY KEY (`kind`, `id`, `step`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `dbscript_random_templates`.
CREATE TABLE `db_script_random` (
  `id` int(10) unsigned NOT NULL,
  `type` int(10) unsigned NOT NULL,
  `target_id` int(11) NOT NULL DEFAULT 0,
  `comment` varchar(500) DEFAULT NULL,
  PRIMARY KEY (`id`, `type`, `target_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `dmangos_world_catalog`.
CREATE TABLE `dmangos_world_catalog` (
  `catalog` tinyint(3) unsigned NOT NULL,
  `entry` int(10) unsigned NOT NULL,
  `revision` bigint(20) unsigned NOT NULL DEFAULT 0,
  `pending` int(10) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`catalog`, `entry`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `instance_dungeon_encounters`.
CREATE TABLE `dungeon_encounter` (
  `id` int(10) unsigned NOT NULL DEFAULT 0,
  `map_id` int(10) unsigned NOT NULL DEFAULT 0,
  `complete_world_state_id` int(10) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `scripted_event_id`.
CREATE TABLE `event_script` (
  `event_id` mediumint(9) NOT NULL,
  `script_name` char(64) NOT NULL,
  PRIMARY KEY (`event_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `exploration_basexp`.
CREATE TABLE `exploration_xp` (
  `level` tinyint(4) NOT NULL DEFAULT 0,
  `base_xp` mediumint(9) NOT NULL DEFAULT 0,
  PRIMARY KEY (`level`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `skill_fishing_base_level`.
CREATE TABLE `fishing_zone_skill` (
  `zone_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `required_skill` smallint(6) NOT NULL DEFAULT 0,
  PRIMARY KEY (`zone_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `game_event`.
CREATE TABLE `game_event` (
  `id` mediumint(8) unsigned NOT NULL,
  `schedule_type` int(11) NOT NULL DEFAULT 0,
  `occurrence` bigint(20) unsigned NOT NULL DEFAULT 5184000,
  `length` bigint(20) unsigned NOT NULL DEFAULT 2592000,
  `holiday` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `linked_to` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `description` varchar(255) DEFAULT NULL,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `game_event_creature`.
CREATE TABLE `game_event_creature` (
  `creature_spawn_id` int(10) unsigned NOT NULL,
  `game_event_id` smallint(6) NOT NULL DEFAULT 0,
  PRIMARY KEY (`creature_spawn_id`, `game_event_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `game_event_creature_data`.
CREATE TABLE `game_event_creature_data` (
  `creature_spawn_id` int(10) unsigned NOT NULL DEFAULT 0,
  `creature_def_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `display_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `equipment_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `spell_start` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `game_event_id` smallint(5) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`creature_spawn_id`, `game_event_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `game_event_gameobject`.
CREATE TABLE `game_event_gameobject` (
  `gameobject_spawn_id` int(10) unsigned NOT NULL,
  `game_event_id` smallint(6) NOT NULL DEFAULT 0,
  PRIMARY KEY (`gameobject_spawn_id`, `game_event_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `game_event_mail`.
CREATE TABLE `game_event_mail` (
  `game_event_id` smallint(6) NOT NULL DEFAULT 0,
  `race_mask` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `quest_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `mail_template_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `sender_creature_def_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`game_event_id`, `race_mask`, `quest_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `game_event_quest`.
CREATE TABLE `game_event_quest` (
  `quest_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `game_event_id` smallint(5) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`quest_id`, `game_event_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `game_event_time`.
CREATE TABLE `game_event_time` (
  `game_event_id` mediumint(8) unsigned NOT NULL,
  `start_time` datetime NOT NULL DEFAULT '1970-01-01 00:00:00',
  `end_time` datetime NOT NULL DEFAULT '1970-01-01 00:00:00',
  PRIMARY KEY (`game_event_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `gameobject_template`.
CREATE TABLE `gameobject_def` (
  `id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `type` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `display_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `name` varchar(100) NOT NULL DEFAULT '',
  `faction` smallint(5) unsigned NOT NULL DEFAULT 0,
  `flags` int(10) unsigned NOT NULL DEFAULT 0,
  `extra_flags` int(10) unsigned NOT NULL DEFAULT 0,
  `size` float NOT NULL DEFAULT 1,
  `data_0` int(10) unsigned NOT NULL DEFAULT 0,
  `data_1` int(11) NOT NULL DEFAULT 0,
  `data_2` int(10) unsigned NOT NULL DEFAULT 0,
  `data_3` int(10) unsigned NOT NULL DEFAULT 0,
  `data_4` int(10) unsigned NOT NULL DEFAULT 0,
  `data_5` int(10) unsigned NOT NULL DEFAULT 0,
  `data_6` int(11) NOT NULL DEFAULT 0,
  `data_7` int(10) unsigned NOT NULL DEFAULT 0,
  `data_8` int(10) unsigned NOT NULL DEFAULT 0,
  `data_9` int(10) unsigned NOT NULL DEFAULT 0,
  `data_10` int(10) unsigned NOT NULL DEFAULT 0,
  `data_11` int(10) unsigned NOT NULL DEFAULT 0,
  `data_12` int(10) unsigned NOT NULL DEFAULT 0,
  `data_13` int(10) unsigned NOT NULL DEFAULT 0,
  `data_14` int(10) unsigned NOT NULL DEFAULT 0,
  `data_15` int(10) unsigned NOT NULL DEFAULT 0,
  `data_16` int(10) unsigned NOT NULL DEFAULT 0,
  `data_17` int(10) unsigned NOT NULL DEFAULT 0,
  `data_18` int(10) unsigned NOT NULL DEFAULT 0,
  `data_19` int(10) unsigned NOT NULL DEFAULT 0,
  `data_20` int(10) unsigned NOT NULL DEFAULT 0,
  `data_21` int(10) unsigned NOT NULL DEFAULT 0,
  `data_22` int(10) unsigned NOT NULL DEFAULT 0,
  `data_23` int(10) unsigned NOT NULL DEFAULT 0,
  `script_name` varchar(64) NOT NULL DEFAULT '',
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `gameobject`.
CREATE TABLE `gameobject_spawn` (
  `id` int(10) unsigned NOT NULL AUTO_INCREMENT,
  `def_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `map` smallint(5) unsigned NOT NULL DEFAULT 0,
  `spawn_mask` tinyint(3) unsigned NOT NULL DEFAULT 1,
  `x` double NOT NULL DEFAULT 0.00000000000000000000,
  `y` double NOT NULL DEFAULT 0.00000000000000000000,
  `z` double NOT NULL DEFAULT 0.00000000000000000000,
  `orientation` double NOT NULL DEFAULT 0.00000000000000000000,
  `rotation_0` double NOT NULL DEFAULT 0.00000000000000000000,
  `rotation_1` double NOT NULL DEFAULT 0.00000000000000000000,
  `rotation_2` double NOT NULL DEFAULT 0.00000000000000000000,
  `rotation_3` double NOT NULL DEFAULT 0.00000000000000000000,
  `respawn_min_seconds` int(11) NOT NULL DEFAULT 0,
  `respawn_max_seconds` int(11) NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`),
  KEY `def_id` (`def_id`),
  KEY `map` (`map`)
) ENGINE=InnoDB AUTO_INCREMENT=10000000 DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `gameobject_addon`.
CREATE TABLE `gameobject_spawn_addon` (
  `gameobject_spawn_id` int(10) unsigned NOT NULL DEFAULT 0,
  `state` tinyint(4) NOT NULL DEFAULT -1,
  PRIMARY KEY (`gameobject_spawn_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `gameobject_battleground`.
CREATE TABLE `gameobject_spawn_battleground` (
  `gameobject_spawn_id` int(10) unsigned NOT NULL,
  `event_1` tinyint(3) unsigned NOT NULL,
  `event_2` tinyint(3) unsigned NOT NULL,
  PRIMARY KEY (`gameobject_spawn_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `gameobject_spawn_entry`.
CREATE TABLE `gameobject_spawn_entry` (
  `gameobject_spawn_id` int(10) unsigned NOT NULL,
  `gameobject_def_id` mediumint(8) unsigned NOT NULL,
  PRIMARY KEY (`gameobject_spawn_id`, `gameobject_def_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `gossip_menu`.
CREATE TABLE `gossip_menu` (
  `menu_id` smallint(5) unsigned NOT NULL DEFAULT 0,
  `npc_text_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `script_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `condition_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `position` int(10) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`menu_id`, `npc_text_id`, `script_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `gossip_menu_option`.
CREATE TABLE `gossip_menu_option` (
  `menu_id` smallint(5) unsigned NOT NULL DEFAULT 0,
  `id` smallint(5) unsigned NOT NULL DEFAULT 0,
  `option_icon` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `option_text` text DEFAULT NULL,
  `option_broadcast_text_id` int(11) NOT NULL DEFAULT 0,
  `option_id` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `npc_flag` int(10) unsigned NOT NULL DEFAULT 0,
  `action_menu_id` mediumint(9) NOT NULL DEFAULT 0,
  `action_point_of_interest_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `action_script_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `box_coded` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `box_copper` int(10) unsigned NOT NULL DEFAULT 0,
  `box_text` text DEFAULT NULL,
  `box_broadcast_text_id` int(11) NOT NULL DEFAULT 0,
  `condition_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`menu_id`, `id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `game_graveyard_zone`.
CREATE TABLE `graveyard_zone` (
  `safe_location_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `ghost_location` mediumint(8) unsigned NOT NULL,
  `link_kind` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `faction` smallint(5) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`safe_location_id`, `ghost_location`, `link_kind`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `instance_encounters`.
CREATE TABLE `instance_encounter` (
  `id` int(10) unsigned NOT NULL,
  `credit_type` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `credit_entry` int(10) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `instance_template`.
CREATE TABLE `instance_template` (
  `map` smallint(5) unsigned NOT NULL,
  `max_players` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `reset_delay` int(10) unsigned NOT NULL DEFAULT 0,
  `ghost_entrance_map` smallint(5) unsigned NOT NULL DEFAULT 0,
  `script_name` varchar(128) NOT NULL DEFAULT '',
  `ghost_entrance_x` float NOT NULL DEFAULT 0,
  `mount_allowed` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `ghost_entrance_y` float NOT NULL DEFAULT 0,
  PRIMARY KEY (`map`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `item_template`.
CREATE TABLE `item_def` (
  `id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `class` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `subclass` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `name` varchar(255) NOT NULL DEFAULT '',
  `display_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `quality` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `flags` int(10) unsigned NOT NULL DEFAULT 0,
  `buy_count` tinyint(3) unsigned NOT NULL DEFAULT 1,
  `buy_price` int(10) unsigned NOT NULL DEFAULT 0,
  `sell_price` int(10) unsigned NOT NULL DEFAULT 0,
  `inventory_type` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `allowable_class` mediumint(9) NOT NULL DEFAULT -1,
  `allowable_race` mediumint(9) NOT NULL DEFAULT -1,
  `item_level` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `required_level` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `required_skill` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_skill_rank` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_spell` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `required_honor_rank` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `required_city_rank` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `required_reputation_faction` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_reputation_rank` smallint(5) unsigned NOT NULL DEFAULT 0,
  `max_count` smallint(5) unsigned NOT NULL DEFAULT 0,
  `stackable` smallint(5) unsigned NOT NULL DEFAULT 1,
  `container_slots` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `stat_type_1` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `stat_value_1` smallint(6) NOT NULL DEFAULT 0,
  `stat_type_2` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `stat_value_2` smallint(6) NOT NULL DEFAULT 0,
  `stat_type_3` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `stat_value_3` smallint(6) NOT NULL DEFAULT 0,
  `stat_type_4` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `stat_value_4` smallint(6) NOT NULL DEFAULT 0,
  `stat_type_5` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `stat_value_5` smallint(6) NOT NULL DEFAULT 0,
  `stat_type_6` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `stat_value_6` smallint(6) NOT NULL DEFAULT 0,
  `stat_type_7` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `stat_value_7` smallint(6) NOT NULL DEFAULT 0,
  `stat_type_8` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `stat_value_8` smallint(6) NOT NULL DEFAULT 0,
  `stat_type_9` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `stat_value_9` smallint(6) NOT NULL DEFAULT 0,
  `stat_type_10` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `stat_value_10` smallint(6) NOT NULL DEFAULT 0,
  `damage_min_1` float NOT NULL DEFAULT 0,
  `damage_max_1` float NOT NULL DEFAULT 0,
  `damage_type_1` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `damage_min_2` float NOT NULL DEFAULT 0,
  `damage_max_2` float NOT NULL DEFAULT 0,
  `damage_type_2` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `damage_min_3` float NOT NULL DEFAULT 0,
  `damage_max_3` float NOT NULL DEFAULT 0,
  `damage_type_3` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `damage_min_4` float NOT NULL DEFAULT 0,
  `damage_max_4` float NOT NULL DEFAULT 0,
  `damage_type_4` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `damage_min_5` float NOT NULL DEFAULT 0,
  `damage_max_5` float NOT NULL DEFAULT 0,
  `damage_type_5` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `armor` smallint(5) unsigned NOT NULL DEFAULT 0,
  `holy_resistance` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `fire_resistance` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `nature_resistance` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `frost_resistance` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `shadow_resistance` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `arcane_resistance` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `delay` smallint(5) unsigned NOT NULL DEFAULT 1000,
  `ammo_type` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `ranged_mod_range` float NOT NULL DEFAULT 0,
  `spell_1` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `spell_trigger_1` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `spell_charges_1` tinyint(4) NOT NULL DEFAULT 0,
  `spell_ppm_rate_1` float NOT NULL DEFAULT 0,
  `spell_cooldown_ms_1` int(11) NOT NULL DEFAULT -1,
  `spell_category_1` smallint(5) unsigned NOT NULL DEFAULT 0,
  `spell_category_cooldown_ms_1` int(11) NOT NULL DEFAULT -1,
  `spell_2` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `spell_trigger_2` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `spell_charges_2` tinyint(4) NOT NULL DEFAULT 0,
  `spell_ppm_rate_2` float NOT NULL DEFAULT 0,
  `spell_cooldown_ms_2` int(11) NOT NULL DEFAULT -1,
  `spell_category_2` smallint(5) unsigned NOT NULL DEFAULT 0,
  `spell_category_cooldown_ms_2` int(11) NOT NULL DEFAULT -1,
  `spell_3` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `spell_trigger_3` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `spell_charges_3` tinyint(4) NOT NULL DEFAULT 0,
  `spell_ppm_rate_3` float NOT NULL DEFAULT 0,
  `spell_cooldown_ms_3` int(11) NOT NULL DEFAULT -1,
  `spell_category_3` smallint(5) unsigned NOT NULL DEFAULT 0,
  `spell_category_cooldown_ms_3` int(11) NOT NULL DEFAULT -1,
  `spell_4` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `spell_trigger_4` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `spell_charges_4` tinyint(4) NOT NULL DEFAULT 0,
  `spell_ppm_rate_4` float NOT NULL DEFAULT 0,
  `spell_cooldown_ms_4` int(11) NOT NULL DEFAULT -1,
  `spell_category_4` smallint(5) unsigned NOT NULL DEFAULT 0,
  `spell_category_cooldown_ms_4` int(11) NOT NULL DEFAULT -1,
  `spell_5` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `spell_trigger_5` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `spell_charges_5` tinyint(4) NOT NULL DEFAULT 0,
  `spell_ppm_rate_5` float NOT NULL DEFAULT 0,
  `spell_cooldown_ms_5` int(11) NOT NULL DEFAULT -1,
  `spell_category_5` smallint(5) unsigned NOT NULL DEFAULT 0,
  `spell_category_cooldown_ms_5` int(11) NOT NULL DEFAULT -1,
  `bonding` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `description` varchar(255) NOT NULL DEFAULT '',
  `page_text` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `language_id` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `page_material` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `start_quest` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `lock_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `material` tinyint(4) NOT NULL DEFAULT 0,
  `sheath` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `random_property` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `random_suffix` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `block` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `item_set` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `max_durability` smallint(5) unsigned NOT NULL DEFAULT 0,
  `area` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `map` smallint(6) NOT NULL DEFAULT 0,
  `bag_family` mediumint(9) NOT NULL DEFAULT 0,
  `totem_category` tinyint(4) NOT NULL DEFAULT 0,
  `socket_color_1` tinyint(4) NOT NULL DEFAULT 0,
  `socket_content_1` mediumint(9) NOT NULL DEFAULT 0,
  `socket_color_2` tinyint(4) NOT NULL DEFAULT 0,
  `socket_content_2` mediumint(9) NOT NULL DEFAULT 0,
  `socket_color_3` tinyint(4) NOT NULL DEFAULT 0,
  `socket_content_3` mediumint(9) NOT NULL DEFAULT 0,
  `socket_bonus` mediumint(9) NOT NULL DEFAULT 0,
  `gem_properties` mediumint(9) NOT NULL DEFAULT 0,
  `required_disenchant_skill` smallint(6) NOT NULL DEFAULT -1,
  `armor_damage_modifier` float NOT NULL DEFAULT 0,
  `script_name` varchar(64) NOT NULL DEFAULT '',
  `disenchant_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `min_money_loot` int(10) unsigned NOT NULL DEFAULT 0,
  `max_money_loot` int(10) unsigned NOT NULL DEFAULT 0,
  `duration` int(10) unsigned NOT NULL DEFAULT 0,
  `extra_flags` tinyint(3) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `item_enchantment_template`.
CREATE TABLE `item_random_enchantment` (
  `id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `enchantment_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `chance_percent` float unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`, `enchantment_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `item_required_target`.
CREATE TABLE `item_required_target` (
  `item_def_id` mediumint(8) unsigned NOT NULL,
  `type` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `target_creature_def_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`item_def_id`, `type`, `target_creature_def_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `*_loot_template`.
CREATE TABLE `loot` (
  `source` enum('creature','gameobject','item','fishing','skinning','pickpocketing','disenchant','prospecting','mail','reference') NOT NULL,
  `loot_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `item_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `chance_percent` float NOT NULL DEFAULT 100,
  `group_id` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `min_count_or_reference` mediumint(9) NOT NULL DEFAULT 1,
  `max_count` tinyint(3) unsigned NOT NULL DEFAULT 1,
  `condition_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `comment` varchar(300) DEFAULT NULL,
  PRIMARY KEY (`source`, `loot_id`, `item_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `mail_level_reward`.
CREATE TABLE `mail_level_reward` (
  `level` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `race_mask` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `mail_template_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `sender_creature_def_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`level`, `race_mask`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `npc_text`.
CREATE TABLE `npc_text` (
  `id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `text_0_0` longtext DEFAULT NULL,
  `text_0_1` longtext DEFAULT NULL,
  `language_0` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `probability_0` float NOT NULL DEFAULT 0,
  `emote_0_0` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_0_1` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_0_2` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_0_3` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_0_4` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_0_5` smallint(5) unsigned NOT NULL DEFAULT 0,
  `text_1_0` longtext DEFAULT NULL,
  `text_1_1` longtext DEFAULT NULL,
  `language_1` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `probability_1` float NOT NULL DEFAULT 0,
  `emote_1_0` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_1_1` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_1_2` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_1_3` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_1_4` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_1_5` smallint(5) unsigned NOT NULL DEFAULT 0,
  `text_2_0` longtext DEFAULT NULL,
  `text_2_1` longtext DEFAULT NULL,
  `language_2` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `probability_2` float NOT NULL DEFAULT 0,
  `emote_2_0` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_2_1` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_2_2` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_2_3` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_2_4` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_2_5` smallint(5) unsigned NOT NULL DEFAULT 0,
  `text_3_0` longtext DEFAULT NULL,
  `text_3_1` longtext DEFAULT NULL,
  `language_3` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `probability_3` float NOT NULL DEFAULT 0,
  `emote_3_0` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_3_1` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_3_2` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_3_3` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_3_4` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_3_5` smallint(5) unsigned NOT NULL DEFAULT 0,
  `text_4_0` longtext DEFAULT NULL,
  `text_4_1` longtext DEFAULT NULL,
  `language_4` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `probability_4` float NOT NULL DEFAULT 0,
  `emote_4_0` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_4_1` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_4_2` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_4_3` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_4_4` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_4_5` smallint(5) unsigned NOT NULL DEFAULT 0,
  `text_5_0` longtext DEFAULT NULL,
  `text_5_1` longtext DEFAULT NULL,
  `language_5` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `probability_5` float NOT NULL DEFAULT 0,
  `emote_5_0` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_5_1` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_5_2` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_5_3` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_5_4` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_5_5` smallint(5) unsigned NOT NULL DEFAULT 0,
  `text_6_0` longtext DEFAULT NULL,
  `text_6_1` longtext DEFAULT NULL,
  `language_6` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `probability_6` float NOT NULL DEFAULT 0,
  `emote_6_0` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_6_1` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_6_2` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_6_3` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_6_4` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_6_5` smallint(5) unsigned NOT NULL DEFAULT 0,
  `text_7_0` longtext DEFAULT NULL,
  `text_7_1` longtext DEFAULT NULL,
  `language_7` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `probability_7` float NOT NULL DEFAULT 0,
  `emote_7_0` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_7_1` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_7_2` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_7_3` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_7_4` smallint(5) unsigned NOT NULL DEFAULT 0,
  `emote_7_5` smallint(5) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `npc_text_broadcast_text`.
CREATE TABLE `npc_text_broadcast` (
  `id` mediumint(8) unsigned NOT NULL,
  `probability_0` float NOT NULL,
  `probability_1` float NOT NULL DEFAULT 0,
  `probability_2` float NOT NULL DEFAULT 0,
  `probability_3` float NOT NULL DEFAULT 0,
  `probability_4` float NOT NULL DEFAULT 0,
  `probability_5` float NOT NULL DEFAULT 0,
  `probability_6` float NOT NULL DEFAULT 0,
  `probability_7` float NOT NULL DEFAULT 0,
  `broadcast_text_id_0` int(11) NOT NULL,
  `broadcast_text_id_1` int(11) NOT NULL DEFAULT 0,
  `broadcast_text_id_2` int(11) NOT NULL DEFAULT 0,
  `broadcast_text_id_3` int(11) NOT NULL DEFAULT 0,
  `broadcast_text_id_4` int(11) NOT NULL DEFAULT 0,
  `broadcast_text_id_5` int(11) NOT NULL DEFAULT 0,
  `broadcast_text_id_6` int(11) NOT NULL DEFAULT 0,
  `broadcast_text_id_7` int(11) NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `page_text`.
CREATE TABLE `page_text` (
  `id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `text` longtext NOT NULL,
  `next_page_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `petcreateinfo_spell`.
CREATE TABLE `pet_create_spell` (
  `creature_def_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `spell_1` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `spell_2` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `spell_3` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `spell_4` mediumint(8) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`creature_def_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `pet_levelstats`.
CREATE TABLE `pet_level_stats` (
  `creature_def_id` mediumint(8) unsigned NOT NULL,
  `level` tinyint(3) unsigned NOT NULL,
  `health` smallint(5) unsigned NOT NULL,
  `mana` smallint(5) unsigned NOT NULL,
  `armor` int(10) unsigned NOT NULL DEFAULT 0,
  `strength` smallint(5) unsigned NOT NULL,
  `agility` smallint(5) unsigned NOT NULL,
  `stamina` smallint(5) unsigned NOT NULL,
  `intellect` smallint(5) unsigned NOT NULL,
  `spirit` smallint(5) unsigned NOT NULL,
  PRIMARY KEY (`creature_def_id`, `level`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `pet_name_generation`.
CREATE TABLE `pet_name_part` (
  `id` int(11) NOT NULL,
  `word` tinytext NOT NULL,
  `creature_def_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `half` tinyint(4) NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `player_classlevelstats`.
CREATE TABLE `player_class_level_stats` (
  `class` tinyint(3) unsigned NOT NULL,
  `level` tinyint(3) unsigned NOT NULL,
  `base_health` smallint(5) unsigned NOT NULL,
  `base_mana` smallint(5) unsigned NOT NULL,
  PRIMARY KEY (`class`, `level`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `playercreateinfo`.
CREATE TABLE `player_create` (
  `race` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `class` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `map` smallint(5) unsigned NOT NULL DEFAULT 0,
  `zone` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `x` float NOT NULL DEFAULT 0,
  `y` float NOT NULL DEFAULT 0,
  `z` float NOT NULL DEFAULT 0,
  `orientation` float NOT NULL DEFAULT 0,
  PRIMARY KEY (`race`, `class`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `playercreateinfo_action`.
CREATE TABLE `player_create_action` (
  `race` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `class` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `button` smallint(5) unsigned NOT NULL DEFAULT 0,
  `action` int(10) unsigned NOT NULL DEFAULT 0,
  `type` smallint(5) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`race`, `class`, `button`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `playercreateinfo_item`.
CREATE TABLE `player_create_item` (
  `race` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `class` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `item` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `amount` tinyint(3) unsigned NOT NULL DEFAULT 1,
  PRIMARY KEY (`race`, `class`, `item`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `playercreateinfo_skills`.
CREATE TABLE `player_create_skill` (
  `race_mask` int(10) unsigned NOT NULL,
  `class_mask` int(10) unsigned NOT NULL,
  `skill` smallint(5) unsigned NOT NULL,
  `step` smallint(5) unsigned NOT NULL DEFAULT 0,
  `note` varchar(255) DEFAULT NULL,
  PRIMARY KEY (`race_mask`, `class_mask`, `skill`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `playercreateinfo_spell`.
CREATE TABLE `player_create_spell` (
  `race` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `class` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `spell` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `note` varchar(255) DEFAULT NULL,
  PRIMARY KEY (`race`, `class`, `spell`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `player_levelstats`.
CREATE TABLE `player_level_stats` (
  `race` tinyint(3) unsigned NOT NULL,
  `class` tinyint(3) unsigned NOT NULL,
  `level` tinyint(3) unsigned NOT NULL,
  `strength` tinyint(3) unsigned NOT NULL,
  `agility` tinyint(3) unsigned NOT NULL,
  `stamina` tinyint(3) unsigned NOT NULL,
  `intellect` tinyint(3) unsigned NOT NULL,
  `spirit` tinyint(3) unsigned NOT NULL,
  PRIMARY KEY (`race`, `class`, `level`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `player_xp_for_level`.
CREATE TABLE `player_xp_for_level` (
  `level` int(10) unsigned NOT NULL,
  `xp_for_next_level` int(10) unsigned NOT NULL,
  PRIMARY KEY (`level`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `points_of_interest`.
CREATE TABLE `point_of_interest` (
  `id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `x` float NOT NULL DEFAULT 0,
  `y` float NOT NULL DEFAULT 0,
  `icon` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `flags` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `data` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `icon_name` text NOT NULL,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `pool_template`.
CREATE TABLE `pool` (
  `id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `max_active` int(10) unsigned NOT NULL DEFAULT 0,
  `description` varchar(255) NOT NULL DEFAULT '',
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `pool_creature`.
CREATE TABLE `pool_creature` (
  `creature_spawn_id` int(10) unsigned NOT NULL DEFAULT 0,
  `pool_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `chance_percent` float unsigned NOT NULL DEFAULT 0,
  `description` varchar(255) NOT NULL DEFAULT '',
  PRIMARY KEY (`creature_spawn_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `pool_creature_template`.
CREATE TABLE `pool_creature_def` (
  `creature_def_id` int(10) unsigned NOT NULL DEFAULT 0,
  `pool_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `chance_percent` float unsigned NOT NULL DEFAULT 0,
  `description` varchar(255) NOT NULL DEFAULT '',
  PRIMARY KEY (`creature_def_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `pool_gameobject`.
CREATE TABLE `pool_gameobject` (
  `gameobject_spawn_id` int(10) unsigned NOT NULL DEFAULT 0,
  `pool_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `chance_percent` float unsigned NOT NULL DEFAULT 0,
  `description` varchar(255) NOT NULL DEFAULT '',
  PRIMARY KEY (`gameobject_spawn_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `pool_pool`.
CREATE TABLE `pool_pool` (
  `pool_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `parent_pool_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `chance_percent` float NOT NULL DEFAULT 0,
  `description` varchar(255) NOT NULL DEFAULT '',
  PRIMARY KEY (`pool_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `quest_template`.
CREATE TABLE `quest` (
  `id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `method` tinyint(3) unsigned NOT NULL DEFAULT 2,
  `zone_or_sort` smallint(6) NOT NULL DEFAULT 0,
  `min_level` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `max_level` tinyint(3) unsigned NOT NULL DEFAULT 255,
  `quest_level` smallint(6) NOT NULL DEFAULT 0,
  `type` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_classes` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_races` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_skill` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_skill_value` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_condition` int(10) unsigned NOT NULL DEFAULT 0,
  `reputation_objective_faction` smallint(5) unsigned NOT NULL DEFAULT 0,
  `reputation_objective_value` mediumint(9) NOT NULL DEFAULT 0,
  `required_min_reputation_faction` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_min_reputation_value` mediumint(9) NOT NULL DEFAULT 0,
  `required_max_reputation_faction` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_max_reputation_value` mediumint(9) NOT NULL DEFAULT 0,
  `time_limit_seconds` int(10) unsigned NOT NULL DEFAULT 0,
  `quest_flags` smallint(5) unsigned NOT NULL DEFAULT 0,
  `special_flags` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `char_title_id` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `prev_quest_id` mediumint(9) NOT NULL DEFAULT 0,
  `next_quest_id` mediumint(9) NOT NULL DEFAULT 0,
  `exclusive_group` mediumint(9) NOT NULL DEFAULT 0,
  `next_quest_in_chain` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `source_item_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `source_item_count` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `source_spell` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `title` text DEFAULT NULL,
  `details` text DEFAULT NULL,
  `objectives` text DEFAULT NULL,
  `offer_reward_text` text DEFAULT NULL,
  `request_items_text` text DEFAULT NULL,
  `end_text` text DEFAULT NULL,
  `objective_text_1` text DEFAULT NULL,
  `objective_text_2` text DEFAULT NULL,
  `objective_text_3` text DEFAULT NULL,
  `objective_text_4` text DEFAULT NULL,
  `required_item_id_1` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `required_item_id_2` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `required_item_id_3` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `required_item_id_4` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `required_item_count_1` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_item_count_2` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_item_count_3` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_item_count_4` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_source_id_1` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `required_source_id_2` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `required_source_id_3` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `required_source_id_4` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `required_source_count_1` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_source_count_2` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_source_count_3` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_source_count_4` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_npc_or_gameobject_1` mediumint(9) NOT NULL DEFAULT 0,
  `required_npc_or_gameobject_2` mediumint(9) NOT NULL DEFAULT 0,
  `required_npc_or_gameobject_3` mediumint(9) NOT NULL DEFAULT 0,
  `required_npc_or_gameobject_4` mediumint(9) NOT NULL DEFAULT 0,
  `required_npc_or_gameobject_count_1` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_npc_or_gameobject_count_2` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_npc_or_gameobject_count_3` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_npc_or_gameobject_count_4` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_spell_cast_1` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `required_spell_cast_2` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `required_spell_cast_3` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `required_spell_cast_4` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `reward_choice_item_id_1` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `reward_choice_item_id_2` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `reward_choice_item_id_3` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `reward_choice_item_id_4` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `reward_choice_item_id_5` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `reward_choice_item_id_6` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `reward_choice_item_count_1` smallint(5) unsigned NOT NULL DEFAULT 0,
  `reward_choice_item_count_2` smallint(5) unsigned NOT NULL DEFAULT 0,
  `reward_choice_item_count_3` smallint(5) unsigned NOT NULL DEFAULT 0,
  `reward_choice_item_count_4` smallint(5) unsigned NOT NULL DEFAULT 0,
  `reward_choice_item_count_5` smallint(5) unsigned NOT NULL DEFAULT 0,
  `reward_choice_item_count_6` smallint(5) unsigned NOT NULL DEFAULT 0,
  `reward_item_id_1` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `reward_item_id_2` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `reward_item_id_3` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `reward_item_id_4` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `reward_item_count_1` smallint(5) unsigned NOT NULL DEFAULT 0,
  `reward_item_count_2` smallint(5) unsigned NOT NULL DEFAULT 0,
  `reward_item_count_3` smallint(5) unsigned NOT NULL DEFAULT 0,
  `reward_item_count_4` smallint(5) unsigned NOT NULL DEFAULT 0,
  `reward_reputation_faction_1` smallint(5) unsigned NOT NULL DEFAULT 0,
  `reward_reputation_faction_2` smallint(5) unsigned NOT NULL DEFAULT 0,
  `reward_reputation_faction_3` smallint(5) unsigned NOT NULL DEFAULT 0,
  `reward_reputation_faction_4` smallint(5) unsigned NOT NULL DEFAULT 0,
  `reward_reputation_faction_5` smallint(5) unsigned NOT NULL DEFAULT 0,
  `reward_reputation_value_1` mediumint(9) NOT NULL DEFAULT 0,
  `reward_reputation_value_2` mediumint(9) NOT NULL DEFAULT 0,
  `reward_reputation_value_3` mediumint(9) NOT NULL DEFAULT 0,
  `reward_reputation_value_4` mediumint(9) NOT NULL DEFAULT 0,
  `reward_reputation_value_5` mediumint(9) NOT NULL DEFAULT 0,
  `reward_or_required_copper` int(11) NOT NULL DEFAULT 0,
  `reward_money_max_level` int(10) unsigned NOT NULL DEFAULT 0,
  `reward_spell` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `reward_spell_cast` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `reward_mail_template_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `reward_mail_delay_seconds` int(10) unsigned NOT NULL DEFAULT 0,
  `point_map_id` smallint(5) unsigned NOT NULL DEFAULT 0,
  `point_x` float NOT NULL DEFAULT 0,
  `point_y` float NOT NULL DEFAULT 0,
  `point_option` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `details_emote_1` smallint(5) unsigned NOT NULL DEFAULT 0,
  `details_emote_2` smallint(5) unsigned NOT NULL DEFAULT 0,
  `details_emote_3` smallint(5) unsigned NOT NULL DEFAULT 0,
  `details_emote_4` smallint(5) unsigned NOT NULL DEFAULT 0,
  `details_emote_delay_1` int(10) unsigned NOT NULL DEFAULT 0,
  `details_emote_delay_2` int(10) unsigned NOT NULL DEFAULT 0,
  `details_emote_delay_3` int(10) unsigned NOT NULL DEFAULT 0,
  `details_emote_delay_4` int(10) unsigned NOT NULL DEFAULT 0,
  `incomplete_emote` smallint(5) unsigned NOT NULL DEFAULT 0,
  `incomplete_emote_delay` int(10) unsigned NOT NULL DEFAULT 0,
  `complete_emote` smallint(5) unsigned NOT NULL DEFAULT 0,
  `complete_emote_delay` int(10) unsigned NOT NULL DEFAULT 0,
  `offer_reward_emote_1` smallint(5) unsigned NOT NULL DEFAULT 0,
  `offer_reward_emote_2` smallint(5) unsigned NOT NULL DEFAULT 0,
  `offer_reward_emote_3` smallint(5) unsigned NOT NULL DEFAULT 0,
  `offer_reward_emote_4` smallint(5) unsigned NOT NULL DEFAULT 0,
  `offer_reward_emote_delay_1` int(10) unsigned NOT NULL DEFAULT 0,
  `offer_reward_emote_delay_2` int(10) unsigned NOT NULL DEFAULT 0,
  `offer_reward_emote_delay_3` int(10) unsigned NOT NULL DEFAULT 0,
  `offer_reward_emote_delay_4` int(10) unsigned NOT NULL DEFAULT 0,
  `start_script` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `complete_script` mediumint(8) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `areatrigger_involvedrelation`.
CREATE TABLE `quest_area_trigger` (
  `area_trigger_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `quest_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`area_trigger_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `creature_involvedrelation`.
CREATE TABLE `quest_finisher_creature` (
  `creature_def_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `quest_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`creature_def_id`, `quest_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `gameobject_involvedrelation`.
CREATE TABLE `quest_finisher_gameobject` (
  `gameobject_def_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `quest_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`gameobject_def_id`, `quest_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `questgiver_greeting`.
CREATE TABLE `quest_giver_greeting` (
  `giver_id` int(10) unsigned NOT NULL,
  `giver_type` int(10) unsigned NOT NULL,
  `text` longtext DEFAULT NULL,
  `emote_id` int(10) unsigned NOT NULL,
  `emote_delay` int(10) unsigned NOT NULL,
  PRIMARY KEY (`giver_id`, `giver_type`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `creature_questrelation`.
CREATE TABLE `quest_starter_creature` (
  `creature_def_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `quest_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`creature_def_id`, `quest_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `gameobject_questrelation`.
CREATE TABLE `quest_starter_gameobject` (
  `gameobject_def_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `quest_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`gameobject_def_id`, `quest_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `reputation_reward_rate`.
CREATE TABLE `reputation_reward_rate` (
  `faction` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `quest_rate` float NOT NULL DEFAULT 1,
  `creature_rate` float NOT NULL DEFAULT 1,
  `spell_rate` float NOT NULL DEFAULT 1,
  PRIMARY KEY (`faction`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `reputation_spillover_template`.
CREATE TABLE `reputation_spillover` (
  `faction` smallint(5) unsigned NOT NULL DEFAULT 0,
  `faction_1` smallint(5) unsigned NOT NULL DEFAULT 0,
  `rate_1` float NOT NULL DEFAULT 0,
  `rank_1` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `faction_2` smallint(5) unsigned NOT NULL DEFAULT 0,
  `rate_2` float NOT NULL DEFAULT 0,
  `rank_2` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `faction_3` smallint(5) unsigned NOT NULL DEFAULT 0,
  `rate_3` float NOT NULL DEFAULT 0,
  `rank_3` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `faction_4` smallint(5) unsigned NOT NULL DEFAULT 0,
  `rate_4` float NOT NULL DEFAULT 0,
  `rank_4` tinyint(3) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`faction`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `reserved_name`.
CREATE TABLE `reserved_name` (
  `name` varchar(12) NOT NULL DEFAULT '',
  PRIMARY KEY (`name`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `world_safe_locs`.
CREATE TABLE `safe_location` (
  `id` int(10) unsigned NOT NULL,
  `map` int(10) unsigned NOT NULL DEFAULT 0,
  `x` float NOT NULL DEFAULT 0,
  `y` float NOT NULL DEFAULT 0,
  `z` float NOT NULL DEFAULT 0,
  `orientation` float NOT NULL DEFAULT 0,
  `name` varchar(50) NOT NULL DEFAULT '',
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `script_texts`.
CREATE TABLE `script_text` (
  `id` mediumint(9) NOT NULL,
  `text` text NOT NULL,
  `sound` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `type` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `language` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `emote` smallint(5) unsigned NOT NULL DEFAULT 0,
  `comment` text DEFAULT NULL,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `script_waypoint`.
CREATE TABLE `script_waypoint` (
  `creature_def_id` mediumint(8) unsigned NOT NULL,
  `path_id` int(10) unsigned NOT NULL DEFAULT 0,
  `point` mediumint(8) unsigned NOT NULL,
  `x` float NOT NULL,
  `y` float NOT NULL,
  `z` float NOT NULL,
  `orientation` float NOT NULL DEFAULT 100,
  `wait_ms` int(10) unsigned NOT NULL DEFAULT 0,
  `script_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `comment` text DEFAULT NULL,
  PRIMARY KEY (`creature_def_id`, `path_id`, `point`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `mangos_string`.
CREATE TABLE `server_string` (
  `id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `text` text NOT NULL,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `spawn_group`.
CREATE TABLE `spawn_group` (
  `id` int(11) NOT NULL,
  `type` int(11) NOT NULL,
  `max_count` int(11) NOT NULL DEFAULT 0,
  `world_state` int(11) NOT NULL DEFAULT 0,
  `world_state_expression` int(11) NOT NULL DEFAULT 0,
  `name` varchar(200) NOT NULL DEFAULT '',
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `spawn_group_entry`.
CREATE TABLE `spawn_group_entry` (
  `spawn_group_id` int(11) NOT NULL,
  `def_id` int(11) NOT NULL,
  `min_count` int(11) NOT NULL DEFAULT 0,
  `max_count` int(11) NOT NULL DEFAULT 0,
  `chance` int(11) NOT NULL DEFAULT 0,
  PRIMARY KEY (`spawn_group_id`, `def_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `spawn_group_formation`.
CREATE TABLE `spawn_group_formation` (
  `spawn_group_id` int(11) NOT NULL,
  `formation_type` tinyint(4) NOT NULL DEFAULT 0,
  `formation_spread` float(11,0) NOT NULL DEFAULT 0,
  `path_id` int(11) NOT NULL,
  `movement_type` tinyint(4) NOT NULL,
  `comment` varchar(255) DEFAULT NULL,
  PRIMARY KEY (`spawn_group_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `spawn_group_spawn`.
CREATE TABLE `spawn_group_spawn` (
  `spawn_group_id` int(11) NOT NULL,
  `spawn_id` int(11) NOT NULL,
  `slot_id` tinyint(4) NOT NULL DEFAULT -1,
  PRIMARY KEY (`spawn_group_id`, `spawn_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `spell_affect`.
CREATE TABLE `spell_affect` (
  `spell_id` smallint(5) unsigned NOT NULL DEFAULT 0,
  `effect_id` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `spell_family_mask` bigint(20) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`spell_id`, `effect_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `spell_chain`.
CREATE TABLE `spell_chain` (
  `spell_id` mediumint(9) NOT NULL DEFAULT 0,
  `previous_spell_id` mediumint(9) NOT NULL DEFAULT 0,
  `first_spell_id` mediumint(9) NOT NULL DEFAULT 0,
  `rank` tinyint(4) NOT NULL DEFAULT 0,
  `required_spell_id` mediumint(9) NOT NULL DEFAULT 0,
  PRIMARY KEY (`spell_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `spell_cone`.
CREATE TABLE `spell_cone` (
  `spell_id` int(10) unsigned NOT NULL DEFAULT 0,
  `cone_degrees` int(11) NOT NULL DEFAULT 60,
  PRIMARY KEY (`spell_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `spell_facing`.
CREATE TABLE `spell_facing` (
  `spell_id` int(10) unsigned NOT NULL DEFAULT 0,
  `facing_caster_flag` tinyint(1) NOT NULL DEFAULT 1,
  PRIMARY KEY (`spell_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `spell_group`.
CREATE TABLE `spell_group` (
  `id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `rule` smallint(5) unsigned NOT NULL DEFAULT 0,
  `name` varchar(200) NOT NULL DEFAULT '',
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `spell_group_spell`.
CREATE TABLE `spell_group_spell` (
  `spell_group_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `spell_id` int(10) unsigned NOT NULL,
  PRIMARY KEY (`spell_group_id`, `spell_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `spell_learn_spell`.
CREATE TABLE `spell_learn_spell` (
  `spell_id` smallint(5) unsigned NOT NULL DEFAULT 0,
  `learned_spell_id` smallint(5) unsigned NOT NULL DEFAULT 0,
  `active` tinyint(3) unsigned NOT NULL DEFAULT 1,
  PRIMARY KEY (`spell_id`, `learned_spell_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `spell_template`.
CREATE TABLE `spell_override` (
  `id` int(10) unsigned NOT NULL DEFAULT 0,
  `category` int(10) unsigned NOT NULL DEFAULT 0,
  `school_mask` int(10) unsigned NOT NULL DEFAULT 0,
  `dispel` int(10) unsigned NOT NULL DEFAULT 0,
  `mechanic` int(10) unsigned NOT NULL DEFAULT 0,
  `attributes` int(10) unsigned NOT NULL DEFAULT 0,
  `attributes_ex` int(10) unsigned NOT NULL DEFAULT 0,
  `attributes_ex_2` int(10) unsigned NOT NULL DEFAULT 0,
  `attributes_ex_3` int(10) unsigned NOT NULL DEFAULT 0,
  `attributes_ex_4` int(10) unsigned NOT NULL DEFAULT 0,
  `stances` int(10) unsigned NOT NULL DEFAULT 0,
  `stances_not` int(10) unsigned NOT NULL DEFAULT 0,
  `targets` int(10) unsigned NOT NULL DEFAULT 0,
  `target_creature_type` int(10) unsigned NOT NULL DEFAULT 0,
  `requires_spell_focus` int(10) unsigned NOT NULL DEFAULT 0,
  `facing_caster_flags` int(10) unsigned NOT NULL DEFAULT 0,
  `caster_aura_state` int(10) unsigned NOT NULL DEFAULT 0,
  `target_aura_state` int(10) unsigned NOT NULL DEFAULT 0,
  `casting_time_index` int(10) unsigned NOT NULL DEFAULT 0,
  `recovery_time` int(10) unsigned NOT NULL DEFAULT 0,
  `category_recovery_time` int(10) unsigned NOT NULL DEFAULT 0,
  `interrupt_flags` int(10) unsigned NOT NULL DEFAULT 0,
  `aura_interrupt_flags` int(10) unsigned NOT NULL DEFAULT 0,
  `channel_interrupt_flags` int(10) unsigned NOT NULL DEFAULT 0,
  `proc_flags` int(10) unsigned NOT NULL DEFAULT 0,
  `proc_chance` int(10) unsigned NOT NULL DEFAULT 0,
  `proc_charges` int(10) unsigned NOT NULL DEFAULT 0,
  `max_level` int(10) unsigned NOT NULL DEFAULT 0,
  `base_level` int(10) unsigned NOT NULL DEFAULT 0,
  `spell_level` int(10) unsigned NOT NULL DEFAULT 0,
  `duration_index` int(10) unsigned NOT NULL DEFAULT 0,
  `power_type` int(10) unsigned NOT NULL DEFAULT 0,
  `mana_cost` int(10) unsigned NOT NULL DEFAULT 0,
  `mana_cost_per_level` int(10) unsigned NOT NULL DEFAULT 0,
  `mana_per_second` int(10) unsigned NOT NULL DEFAULT 0,
  `mana_per_second_per_level` int(10) unsigned NOT NULL DEFAULT 0,
  `range_index` int(10) unsigned NOT NULL DEFAULT 1,
  `speed` float NOT NULL DEFAULT 0,
  `stack_amount` int(10) unsigned NOT NULL DEFAULT 0,
  `totem_1` int(10) unsigned NOT NULL DEFAULT 0,
  `totem_2` int(10) unsigned NOT NULL DEFAULT 0,
  `reagent_1` int(11) NOT NULL DEFAULT 0,
  `reagent_2` int(11) NOT NULL DEFAULT 0,
  `reagent_3` int(11) NOT NULL DEFAULT 0,
  `reagent_4` int(11) NOT NULL DEFAULT 0,
  `reagent_5` int(11) NOT NULL DEFAULT 0,
  `reagent_6` int(11) NOT NULL DEFAULT 0,
  `reagent_7` int(11) NOT NULL DEFAULT 0,
  `reagent_8` int(11) NOT NULL DEFAULT 0,
  `reagent_count_1` int(10) unsigned NOT NULL DEFAULT 0,
  `reagent_count_2` int(10) unsigned NOT NULL DEFAULT 0,
  `reagent_count_3` int(10) unsigned NOT NULL DEFAULT 0,
  `reagent_count_4` int(10) unsigned NOT NULL DEFAULT 0,
  `reagent_count_5` int(10) unsigned NOT NULL DEFAULT 0,
  `reagent_count_6` int(10) unsigned NOT NULL DEFAULT 0,
  `reagent_count_7` int(10) unsigned NOT NULL DEFAULT 0,
  `reagent_count_8` int(10) unsigned NOT NULL DEFAULT 0,
  `equipped_item_class` int(11) NOT NULL DEFAULT -1,
  `equipped_item_sub_class_mask` int(11) NOT NULL DEFAULT 0,
  `effect_1` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_2` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_3` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_die_sides_1` int(11) NOT NULL DEFAULT 0,
  `effect_die_sides_2` int(11) NOT NULL DEFAULT 0,
  `effect_die_sides_3` int(11) NOT NULL DEFAULT 0,
  `effect_base_dice_1` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_base_dice_2` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_base_dice_3` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_dice_per_level_1` float NOT NULL DEFAULT 0,
  `effect_dice_per_level_2` float NOT NULL DEFAULT 0,
  `effect_dice_per_level_3` float NOT NULL DEFAULT 0,
  `effect_real_points_per_level_1` float NOT NULL DEFAULT 0,
  `effect_real_points_per_level_2` float NOT NULL DEFAULT 0,
  `effect_real_points_per_level_3` float NOT NULL DEFAULT 0,
  `effect_base_points_1` int(11) NOT NULL DEFAULT 0,
  `effect_base_points_2` int(11) NOT NULL DEFAULT 0,
  `effect_base_points_3` int(11) NOT NULL DEFAULT 0,
  `effect_mechanic_1` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_mechanic_2` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_mechanic_3` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_implicit_target_a_1` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_implicit_target_a_2` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_implicit_target_a_3` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_implicit_target_b_1` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_implicit_target_b_2` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_implicit_target_b_3` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_radius_index_1` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_radius_index_2` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_radius_index_3` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_apply_aura_name_1` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_apply_aura_name_2` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_apply_aura_name_3` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_amplitude_1` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_amplitude_2` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_amplitude_3` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_multiple_value_1` float NOT NULL DEFAULT 0,
  `effect_multiple_value_2` float NOT NULL DEFAULT 0,
  `effect_multiple_value_3` float NOT NULL DEFAULT 0,
  `effect_chain_target_1` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_chain_target_2` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_chain_target_3` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_item_type_1` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_item_type_2` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_item_type_3` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_misc_value_1` int(11) NOT NULL DEFAULT 0,
  `effect_misc_value_2` int(11) NOT NULL DEFAULT 0,
  `effect_misc_value_3` int(11) NOT NULL DEFAULT 0,
  `effect_misc_value_b_1` int(11) NOT NULL DEFAULT 0,
  `effect_misc_value_b_2` int(11) NOT NULL DEFAULT 0,
  `effect_misc_value_b_3` int(11) NOT NULL DEFAULT 0,
  `effect_trigger_spell_1` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_trigger_spell_2` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_trigger_spell_3` int(10) unsigned NOT NULL DEFAULT 0,
  `effect_points_per_combo_point_1` float NOT NULL DEFAULT 0,
  `effect_points_per_combo_point_2` float NOT NULL DEFAULT 0,
  `effect_points_per_combo_point_3` float NOT NULL DEFAULT 0,
  `spell_visual` int(10) unsigned NOT NULL DEFAULT 0,
  `spell_icon_id` int(10) unsigned NOT NULL DEFAULT 0,
  `spell_name` text NOT NULL,
  `mana_cost_percentage` int(10) unsigned NOT NULL DEFAULT 0,
  `start_recovery_category` int(10) unsigned NOT NULL DEFAULT 0,
  `start_recovery_time` int(10) unsigned NOT NULL DEFAULT 0,
  `max_target_level` int(10) unsigned NOT NULL DEFAULT 0,
  `spell_family_name` int(10) unsigned NOT NULL DEFAULT 0,
  `spell_family_flags` bigint(20) unsigned NOT NULL DEFAULT 0,
  `max_affected_targets` int(10) unsigned NOT NULL DEFAULT 0,
  `damage_class` int(10) unsigned NOT NULL DEFAULT 0,
  `prevention_type` int(10) unsigned NOT NULL DEFAULT 0,
  `damage_multiplier_1` float NOT NULL DEFAULT 0,
  `damage_multiplier_2` float NOT NULL DEFAULT 0,
  `damage_multiplier_3` float NOT NULL DEFAULT 0,
  `attributes_serverside` int(10) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `spell_pet_auras`.
CREATE TABLE `spell_pet_aura` (
  `spell_id` mediumint(8) unsigned NOT NULL,
  `pet_creature_def_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `aura_spell_id` mediumint(8) unsigned NOT NULL,
  PRIMARY KEY (`spell_id`, `pet_creature_def_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `spell_proc_event`.
CREATE TABLE `spell_proc` (
  `spell_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `school_mask` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `spell_family_name` smallint(5) unsigned NOT NULL DEFAULT 0,
  `spell_family_mask_0` bigint(20) unsigned NOT NULL DEFAULT 0,
  `spell_family_mask_1` bigint(20) unsigned NOT NULL DEFAULT 0,
  `spell_family_mask_2` bigint(20) unsigned NOT NULL DEFAULT 0,
  `proc_flags` int(10) unsigned NOT NULL DEFAULT 0,
  `proc_ex` int(10) unsigned NOT NULL DEFAULT 0,
  `ppm_rate` float NOT NULL DEFAULT 0,
  `custom_chance` float NOT NULL DEFAULT 0,
  `cooldown_seconds` int(10) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`spell_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `spell_proc_item_enchant`.
CREATE TABLE `spell_proc_item_enchant` (
  `enchantment_id` mediumint(8) unsigned NOT NULL,
  `ppm_rate` float NOT NULL DEFAULT 0,
  PRIMARY KEY (`enchantment_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `spell_scripts`.
CREATE TABLE `spell_script` (
  `spell_id` int(11) NOT NULL,
  `script_name` char(64) NOT NULL,
  PRIMARY KEY (`spell_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `spell_script_target`.
CREATE TABLE `spell_script_target` (
  `spell_id` mediumint(8) unsigned NOT NULL,
  `type` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `target_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `inverse_effect_mask` mediumint(8) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`spell_id`, `type`, `target_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `spell_target_position`.
CREATE TABLE `spell_target_position` (
  `spell_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `target_map` smallint(5) unsigned NOT NULL DEFAULT 0,
  `target_x` float NOT NULL DEFAULT 0,
  `target_y` float NOT NULL DEFAULT 0,
  `target_z` float NOT NULL DEFAULT 0,
  `target_orientation` float NOT NULL DEFAULT 0,
  PRIMARY KEY (`spell_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `spell_threat`.
CREATE TABLE `spell_threat` (
  `spell_id` mediumint(8) unsigned NOT NULL,
  `threat` smallint(6) NOT NULL,
  `multiplier` float NOT NULL DEFAULT 1,
  `attack_power_bonus` float NOT NULL DEFAULT 0,
  PRIMARY KEY (`spell_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `game_tele`.
CREATE TABLE `teleport_location` (
  `id` mediumint(8) unsigned NOT NULL AUTO_INCREMENT,
  `x` float NOT NULL DEFAULT 0,
  `y` float NOT NULL DEFAULT 0,
  `z` float NOT NULL DEFAULT 0,
  `orientation` float NOT NULL DEFAULT 0,
  `map` smallint(5) unsigned NOT NULL DEFAULT 0,
  `name` varchar(100) NOT NULL DEFAULT '',
  PRIMARY KEY (`id`)
) ENGINE=InnoDB AUTO_INCREMENT=1000000 DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `trainer_greeting`.
CREATE TABLE `trainer_greeting` (
  `creature_def_id` int(10) unsigned NOT NULL,
  `text` longtext DEFAULT NULL,
  PRIMARY KEY (`creature_def_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `npc_trainer`.
CREATE TABLE `trainer_spell` (
  `creature_def_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `spell_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `cost_copper` int(10) unsigned NOT NULL DEFAULT 0,
  `required_skill` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_skill_value` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_level` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `required_ability_1` int(10) unsigned DEFAULT NULL,
  `required_ability_2` int(10) unsigned DEFAULT NULL,
  `required_ability_3` int(10) unsigned DEFAULT NULL,
  `condition_id` int(10) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`creature_def_id`, `spell_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `npc_trainer_template`.
CREATE TABLE `trainer_template_spell` (
  `trainer_template_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `spell_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `cost_copper` int(10) unsigned NOT NULL DEFAULT 0,
  `required_skill` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_skill_value` smallint(5) unsigned NOT NULL DEFAULT 0,
  `required_level` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `required_ability_1` int(10) unsigned DEFAULT NULL,
  `required_ability_2` int(10) unsigned DEFAULT NULL,
  `required_ability_3` int(10) unsigned DEFAULT NULL,
  `condition_id` int(10) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`trainer_template_id`, `spell_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `transports`.
CREATE TABLE `transport` (
  `gameobject_def_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `name` text DEFAULT NULL,
  `period` mediumint(8) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`gameobject_def_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `npc_vendor`.
CREATE TABLE `vendor_item` (
  `creature_def_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `item_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `max_count` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `restock_seconds` int(10) unsigned NOT NULL DEFAULT 0,
  `slot` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `extended_cost` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `condition_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `comment` text DEFAULT NULL,
  PRIMARY KEY (`creature_def_id`, `item_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `npc_vendor_template`.
CREATE TABLE `vendor_template_item` (
  `vendor_template_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `item_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `max_count` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `restock_seconds` int(10) unsigned NOT NULL DEFAULT 0,
  `slot` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `extended_cost` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `condition_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `comment` text DEFAULT NULL,
  PRIMARY KEY (`vendor_template_id`, `item_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `waypoint_path`.
CREATE TABLE `waypoint_path` (
  `path_id` int(10) unsigned NOT NULL,
  `point` mediumint(8) unsigned NOT NULL,
  `x` float NOT NULL,
  `y` float NOT NULL,
  `z` float NOT NULL,
  `orientation` float NOT NULL DEFAULT 100,
  `wait_ms` int(10) unsigned NOT NULL DEFAULT 0,
  `script_id` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `comment` text DEFAULT NULL,
  PRIMARY KEY (`path_id`, `point`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `waypoint_path_name`.
CREATE TABLE `waypoint_path_name` (
  `path_id` int(10) unsigned NOT NULL DEFAULT 0,
  `name` varchar(300) NOT NULL,
  PRIMARY KEY (`path_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `conditions`.
CREATE TABLE `world_condition` (
  `id` mediumint(8) unsigned NOT NULL,
  `type` tinyint(4) NOT NULL DEFAULT 0,
  `value_1` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `value_2` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `value_3` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `value_4` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `flags` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `comment` varchar(500) DEFAULT NULL,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `worldstate_expression`.
CREATE TABLE `world_state_expression` (
  `id` int(11) NOT NULL,
  `expression` varchar(255) NOT NULL,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `world_template`.
CREATE TABLE `world_template` (
  `map` smallint(5) unsigned NOT NULL,
  `script_name` varchar(128) NOT NULL DEFAULT '',
  PRIMARY KEY (`map`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- From CMaNGOS's `game_weather`.
CREATE TABLE `zone_weather` (
  `zone` mediumint(8) unsigned NOT NULL DEFAULT 0,
  `spring_rain_chance` tinyint(3) unsigned NOT NULL DEFAULT 25,
  `spring_snow_chance` tinyint(3) unsigned NOT NULL DEFAULT 25,
  `spring_storm_chance` tinyint(3) unsigned NOT NULL DEFAULT 25,
  `summer_rain_chance` tinyint(3) unsigned NOT NULL DEFAULT 25,
  `summer_snow_chance` tinyint(3) unsigned NOT NULL DEFAULT 25,
  `summer_storm_chance` tinyint(3) unsigned NOT NULL DEFAULT 25,
  `fall_rain_chance` tinyint(3) unsigned NOT NULL DEFAULT 25,
  `fall_snow_chance` tinyint(3) unsigned NOT NULL DEFAULT 25,
  `fall_storm_chance` tinyint(3) unsigned NOT NULL DEFAULT 25,
  `winter_rain_chance` tinyint(3) unsigned NOT NULL DEFAULT 25,
  `winter_snow_chance` tinyint(3) unsigned NOT NULL DEFAULT 25,
  `winter_storm_chance` tinyint(3) unsigned NOT NULL DEFAULT 25,
  PRIMARY KEY (`zone`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE `dmangos_gm_spawn_link` (
  `follower` int(10) unsigned NOT NULL,
  `leader` int(10) unsigned NOT NULL,
  `flags` int(10) unsigned NOT NULL DEFAULT 0,
  `has_offset` tinyint(1) NOT NULL DEFAULT 0,
  `distance` float NOT NULL DEFAULT 0,
  `angle` float NOT NULL DEFAULT 0,
  PRIMARY KEY (`follower`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
INSERT INTO `dmangos_gm_spawn_link` (`follower`, `leader`) VALUES (0, 0);

CREATE TABLE `dmangos_gm_waypoint` (
  `spawn` int(10) unsigned NOT NULL,
  `point` mediumint(8) unsigned NOT NULL,
  `gait` tinyint(3) unsigned NOT NULL DEFAULT 0,
  `emote` int(10) unsigned NOT NULL DEFAULT 0,
  `model` int(10) unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`spawn`, `point`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE `quest_spawn_phase` (
  `spawn_type` varchar(10) NOT NULL,
  `spawn_guid` int(10) unsigned NOT NULL,
  `quest_id` int(10) unsigned NOT NULL,
  `visible_states` tinyint(3) unsigned NOT NULL COMMENT '1 inactive, 2 active, 4 complete, 8 rewarded, 16 failed',
  PRIMARY KEY (`spawn_type`, `spawn_guid`, `quest_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- What game masters edit is noted, so that the edits outlive an import (tools/world/edits.py).
CREATE TABLE `dmangos_edit` (
  `table_name` varchar(64) NOT NULL,
  `row_key` varchar(64) NOT NULL,
  `column_name` varchar(64) NOT NULL DEFAULT '',
  PRIMARY KEY (`table_name`, `row_key`, `column_name`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

DELIMITER //
CREATE TRIGGER `creature_def_insert_edit` AFTER INSERT ON `creature_def` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), '');
  END IF//
CREATE TRIGGER `creature_def_delete_edit` AFTER DELETE ON `creature_def` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', OLD.`id`), '');
  END IF//
CREATE TRIGGER `creature_def_update_edit` AFTER UPDATE ON `creature_def` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    IF NOT (OLD.`id` <=> NEW.`id`) THEN
      INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', OLD.`id`), '');
      INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), '');
    END IF;
    IF NOT (OLD.`name` <=> NEW.`name`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'name'); END IF;
    IF NOT (OLD.`subname` <=> NEW.`subname`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'subname'); END IF;
    IF NOT (OLD.`min_level` <=> NEW.`min_level`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'min_level'); END IF;
    IF NOT (OLD.`max_level` <=> NEW.`max_level`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'max_level'); END IF;
    IF NOT (OLD.`display_id_1` <=> NEW.`display_id_1`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'display_id_1'); END IF;
    IF NOT (OLD.`display_id_2` <=> NEW.`display_id_2`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'display_id_2'); END IF;
    IF NOT (OLD.`heroic_entry` <=> NEW.`heroic_entry`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'heroic_entry'); END IF;
    IF NOT (OLD.`display_id_3` <=> NEW.`display_id_3`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'display_id_3'); END IF;
    IF NOT (OLD.`display_id_4` <=> NEW.`display_id_4`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'display_id_4'); END IF;
    IF NOT (OLD.`faction` <=> NEW.`faction`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'faction'); END IF;
    IF NOT (OLD.`scale` <=> NEW.`scale`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'scale'); END IF;
    IF NOT (OLD.`family` <=> NEW.`family`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'family'); END IF;
    IF NOT (OLD.`creature_type` <=> NEW.`creature_type`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'creature_type'); END IF;
    IF NOT (OLD.`inhabit_type` <=> NEW.`inhabit_type`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'inhabit_type'); END IF;
    IF NOT (OLD.`regenerate_stats` <=> NEW.`regenerate_stats`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'regenerate_stats'); END IF;
    IF NOT (OLD.`racial_leader` <=> NEW.`racial_leader`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'racial_leader'); END IF;
    IF NOT (OLD.`npc_flags` <=> NEW.`npc_flags`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'npc_flags'); END IF;
    IF NOT (OLD.`unit_flags` <=> NEW.`unit_flags`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'unit_flags'); END IF;
    IF NOT (OLD.`dynamic_flags` <=> NEW.`dynamic_flags`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'dynamic_flags'); END IF;
    IF NOT (OLD.`extra_flags` <=> NEW.`extra_flags`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'extra_flags'); END IF;
    IF NOT (OLD.`creature_type_flags` <=> NEW.`creature_type_flags`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'creature_type_flags'); END IF;
    IF NOT (OLD.`static_flags_1` <=> NEW.`static_flags_1`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'static_flags_1'); END IF;
    IF NOT (OLD.`speed_walk` <=> NEW.`speed_walk`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'speed_walk'); END IF;
    IF NOT (OLD.`speed_run` <=> NEW.`speed_run`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'speed_run'); END IF;
    IF NOT (OLD.`detection` <=> NEW.`detection`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'detection'); END IF;
    IF NOT (OLD.`call_for_help` <=> NEW.`call_for_help`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'call_for_help'); END IF;
    IF NOT (OLD.`pursuit` <=> NEW.`pursuit`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'pursuit'); END IF;
    IF NOT (OLD.`leash` <=> NEW.`leash`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'leash'); END IF;
    IF NOT (OLD.`class` <=> NEW.`class`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'class'); END IF;
    IF NOT (OLD.`rank` <=> NEW.`rank`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'rank'); END IF;
    IF NOT (OLD.`expansion` <=> NEW.`expansion`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'expansion'); END IF;
    IF NOT (OLD.`health_multiplier` <=> NEW.`health_multiplier`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'health_multiplier'); END IF;
    IF NOT (OLD.`power_multiplier` <=> NEW.`power_multiplier`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'power_multiplier'); END IF;
    IF NOT (OLD.`damage_multiplier` <=> NEW.`damage_multiplier`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'damage_multiplier'); END IF;
    IF NOT (OLD.`damage_variance` <=> NEW.`damage_variance`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'damage_variance'); END IF;
    IF NOT (OLD.`armor_multiplier` <=> NEW.`armor_multiplier`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'armor_multiplier'); END IF;
    IF NOT (OLD.`experience_multiplier` <=> NEW.`experience_multiplier`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'experience_multiplier'); END IF;
    IF NOT (OLD.`min_level_health` <=> NEW.`min_level_health`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'min_level_health'); END IF;
    IF NOT (OLD.`max_level_health` <=> NEW.`max_level_health`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'max_level_health'); END IF;
    IF NOT (OLD.`min_level_mana` <=> NEW.`min_level_mana`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'min_level_mana'); END IF;
    IF NOT (OLD.`max_level_mana` <=> NEW.`max_level_mana`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'max_level_mana'); END IF;
    IF NOT (OLD.`min_melee_damage` <=> NEW.`min_melee_damage`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'min_melee_damage'); END IF;
    IF NOT (OLD.`max_melee_damage` <=> NEW.`max_melee_damage`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'max_melee_damage'); END IF;
    IF NOT (OLD.`min_ranged_damage` <=> NEW.`min_ranged_damage`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'min_ranged_damage'); END IF;
    IF NOT (OLD.`max_ranged_damage` <=> NEW.`max_ranged_damage`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'max_ranged_damage'); END IF;
    IF NOT (OLD.`armor` <=> NEW.`armor`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'armor'); END IF;
    IF NOT (OLD.`melee_attack_power` <=> NEW.`melee_attack_power`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'melee_attack_power'); END IF;
    IF NOT (OLD.`ranged_attack_power` <=> NEW.`ranged_attack_power`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'ranged_attack_power'); END IF;
    IF NOT (OLD.`melee_attack_time_ms` <=> NEW.`melee_attack_time_ms`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'melee_attack_time_ms'); END IF;
    IF NOT (OLD.`ranged_attack_time_ms` <=> NEW.`ranged_attack_time_ms`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'ranged_attack_time_ms'); END IF;
    IF NOT (OLD.`damage_school` <=> NEW.`damage_school`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'damage_school'); END IF;
    IF NOT (OLD.`loot_min_copper` <=> NEW.`loot_min_copper`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'loot_min_copper'); END IF;
    IF NOT (OLD.`loot_max_copper` <=> NEW.`loot_max_copper`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'loot_max_copper'); END IF;
    IF NOT (OLD.`loot_id` <=> NEW.`loot_id`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'loot_id'); END IF;
    IF NOT (OLD.`pickpocket_loot_id` <=> NEW.`pickpocket_loot_id`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'pickpocket_loot_id'); END IF;
    IF NOT (OLD.`skinning_loot_id` <=> NEW.`skinning_loot_id`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'skinning_loot_id'); END IF;
    IF NOT (OLD.`mechanic_immune_mask` <=> NEW.`mechanic_immune_mask`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'mechanic_immune_mask'); END IF;
    IF NOT (OLD.`school_immune_mask` <=> NEW.`school_immune_mask`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'school_immune_mask'); END IF;
    IF NOT (OLD.`resistance_holy` <=> NEW.`resistance_holy`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'resistance_holy'); END IF;
    IF NOT (OLD.`resistance_fire` <=> NEW.`resistance_fire`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'resistance_fire'); END IF;
    IF NOT (OLD.`resistance_nature` <=> NEW.`resistance_nature`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'resistance_nature'); END IF;
    IF NOT (OLD.`resistance_frost` <=> NEW.`resistance_frost`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'resistance_frost'); END IF;
    IF NOT (OLD.`resistance_shadow` <=> NEW.`resistance_shadow`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'resistance_shadow'); END IF;
    IF NOT (OLD.`resistance_arcane` <=> NEW.`resistance_arcane`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'resistance_arcane'); END IF;
    IF NOT (OLD.`pet_spell_data_id` <=> NEW.`pet_spell_data_id`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'pet_spell_data_id'); END IF;
    IF NOT (OLD.`movement_type` <=> NEW.`movement_type`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'movement_type'); END IF;
    IF NOT (OLD.`trainer_type` <=> NEW.`trainer_type`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'trainer_type'); END IF;
    IF NOT (OLD.`trainer_spell` <=> NEW.`trainer_spell`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'trainer_spell'); END IF;
    IF NOT (OLD.`civilian` <=> NEW.`civilian`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'civilian'); END IF;
    IF NOT (OLD.`trainer_class` <=> NEW.`trainer_class`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'trainer_class'); END IF;
    IF NOT (OLD.`trainer_race` <=> NEW.`trainer_race`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'trainer_race'); END IF;
    IF NOT (OLD.`trainer_template_id` <=> NEW.`trainer_template_id`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'trainer_template_id'); END IF;
    IF NOT (OLD.`vendor_template_id` <=> NEW.`vendor_template_id`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'vendor_template_id'); END IF;
    IF NOT (OLD.`equipment_template_id` <=> NEW.`equipment_template_id`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'equipment_template_id'); END IF;
    IF NOT (OLD.`gossip_menu_id` <=> NEW.`gossip_menu_id`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'gossip_menu_id'); END IF;
    IF NOT (OLD.`spell_list` <=> NEW.`spell_list`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'spell_list'); END IF;
    IF NOT (OLD.`script_name` <=> NEW.`script_name`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_def', CONCAT_WS(':', NEW.`id`), 'script_name'); END IF;
  END IF//
CREATE TRIGGER `creature_spawn_insert_edit` AFTER INSERT ON `creature_spawn` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spawn', CONCAT_WS(':', NEW.`id`), '');
  END IF//
CREATE TRIGGER `creature_spawn_delete_edit` AFTER DELETE ON `creature_spawn` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spawn', CONCAT_WS(':', OLD.`id`), '');
  END IF//
CREATE TRIGGER `creature_spawn_update_edit` AFTER UPDATE ON `creature_spawn` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    IF NOT (OLD.`id` <=> NEW.`id`) THEN
      INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spawn', CONCAT_WS(':', OLD.`id`), '');
      INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spawn', CONCAT_WS(':', NEW.`id`), '');
    END IF;
    IF NOT (OLD.`def_id` <=> NEW.`def_id`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spawn', CONCAT_WS(':', NEW.`id`), 'def_id'); END IF;
    IF NOT (OLD.`map` <=> NEW.`map`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spawn', CONCAT_WS(':', NEW.`id`), 'map'); END IF;
    IF NOT (OLD.`spawn_mask` <=> NEW.`spawn_mask`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spawn', CONCAT_WS(':', NEW.`id`), 'spawn_mask'); END IF;
    IF NOT (OLD.`x` <=> NEW.`x`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spawn', CONCAT_WS(':', NEW.`id`), 'x'); END IF;
    IF NOT (OLD.`y` <=> NEW.`y`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spawn', CONCAT_WS(':', NEW.`id`), 'y'); END IF;
    IF NOT (OLD.`z` <=> NEW.`z`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spawn', CONCAT_WS(':', NEW.`id`), 'z'); END IF;
    IF NOT (OLD.`orientation` <=> NEW.`orientation`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spawn', CONCAT_WS(':', NEW.`id`), 'orientation'); END IF;
    IF NOT (OLD.`respawn_min_seconds` <=> NEW.`respawn_min_seconds`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spawn', CONCAT_WS(':', NEW.`id`), 'respawn_min_seconds'); END IF;
    IF NOT (OLD.`respawn_max_seconds` <=> NEW.`respawn_max_seconds`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spawn', CONCAT_WS(':', NEW.`id`), 'respawn_max_seconds'); END IF;
    IF NOT (OLD.`wander_distance` <=> NEW.`wander_distance`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spawn', CONCAT_WS(':', NEW.`id`), 'wander_distance'); END IF;
    IF NOT (OLD.`movement_type` <=> NEW.`movement_type`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spawn', CONCAT_WS(':', NEW.`id`), 'movement_type'); END IF;
  END IF//
CREATE TRIGGER `creature_spawn_waypoint_insert_edit` AFTER INSERT ON `creature_spawn_waypoint` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spawn_waypoint', CONCAT_WS(':', NEW.`creature_spawn_id`), '');
  END IF//
CREATE TRIGGER `creature_spawn_waypoint_delete_edit` AFTER DELETE ON `creature_spawn_waypoint` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spawn_waypoint', CONCAT_WS(':', OLD.`creature_spawn_id`), '');
  END IF//
CREATE TRIGGER `creature_spawn_waypoint_update_edit` AFTER UPDATE ON `creature_spawn_waypoint` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    IF 1 THEN
      INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spawn_waypoint', CONCAT_WS(':', OLD.`creature_spawn_id`), '');
      INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spawn_waypoint', CONCAT_WS(':', NEW.`creature_spawn_id`), '');
    END IF;
  END IF//
CREATE TRIGGER `creature_spell_list_insert_edit` AFTER INSERT ON `creature_spell_list` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spell_list', CONCAT_WS(':', NEW.`id`, NEW.`position`), '');
  END IF//
CREATE TRIGGER `creature_spell_list_delete_edit` AFTER DELETE ON `creature_spell_list` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spell_list', CONCAT_WS(':', OLD.`id`, OLD.`position`), '');
  END IF//
CREATE TRIGGER `creature_spell_list_update_edit` AFTER UPDATE ON `creature_spell_list` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    IF NOT (OLD.`id` <=> NEW.`id`) OR NOT (OLD.`position` <=> NEW.`position`) THEN
      INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spell_list', CONCAT_WS(':', OLD.`id`, OLD.`position`), '');
      INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spell_list', CONCAT_WS(':', NEW.`id`, NEW.`position`), '');
    END IF;
    IF NOT (OLD.`spell_id` <=> NEW.`spell_id`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spell_list', CONCAT_WS(':', NEW.`id`, NEW.`position`), 'spell_id'); END IF;
    IF NOT (OLD.`flags` <=> NEW.`flags`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spell_list', CONCAT_WS(':', NEW.`id`, NEW.`position`), 'flags'); END IF;
    IF NOT (OLD.`combat_condition` <=> NEW.`combat_condition`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spell_list', CONCAT_WS(':', NEW.`id`, NEW.`position`), 'combat_condition'); END IF;
    IF NOT (OLD.`target_id` <=> NEW.`target_id`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spell_list', CONCAT_WS(':', NEW.`id`, NEW.`position`), 'target_id'); END IF;
    IF NOT (OLD.`script_id` <=> NEW.`script_id`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spell_list', CONCAT_WS(':', NEW.`id`, NEW.`position`), 'script_id'); END IF;
    IF NOT (OLD.`availability` <=> NEW.`availability`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spell_list', CONCAT_WS(':', NEW.`id`, NEW.`position`), 'availability'); END IF;
    IF NOT (OLD.`probability` <=> NEW.`probability`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spell_list', CONCAT_WS(':', NEW.`id`, NEW.`position`), 'probability'); END IF;
    IF NOT (OLD.`initial_min` <=> NEW.`initial_min`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spell_list', CONCAT_WS(':', NEW.`id`, NEW.`position`), 'initial_min'); END IF;
    IF NOT (OLD.`initial_max` <=> NEW.`initial_max`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spell_list', CONCAT_WS(':', NEW.`id`, NEW.`position`), 'initial_max'); END IF;
    IF NOT (OLD.`repeat_min` <=> NEW.`repeat_min`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spell_list', CONCAT_WS(':', NEW.`id`, NEW.`position`), 'repeat_min'); END IF;
    IF NOT (OLD.`repeat_max` <=> NEW.`repeat_max`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spell_list', CONCAT_WS(':', NEW.`id`, NEW.`position`), 'repeat_max'); END IF;
    IF NOT (OLD.`comment` <=> NEW.`comment`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('creature_spell_list', CONCAT_WS(':', NEW.`id`, NEW.`position`), 'comment'); END IF;
  END IF//
CREATE TRIGGER `gameobject_spawn_insert_edit` AFTER INSERT ON `gameobject_spawn` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    INSERT IGNORE INTO `dmangos_edit` VALUES ('gameobject_spawn', CONCAT_WS(':', NEW.`id`), '');
  END IF//
CREATE TRIGGER `gameobject_spawn_delete_edit` AFTER DELETE ON `gameobject_spawn` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    INSERT IGNORE INTO `dmangos_edit` VALUES ('gameobject_spawn', CONCAT_WS(':', OLD.`id`), '');
  END IF//
CREATE TRIGGER `gameobject_spawn_update_edit` AFTER UPDATE ON `gameobject_spawn` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    IF NOT (OLD.`id` <=> NEW.`id`) THEN
      INSERT IGNORE INTO `dmangos_edit` VALUES ('gameobject_spawn', CONCAT_WS(':', OLD.`id`), '');
      INSERT IGNORE INTO `dmangos_edit` VALUES ('gameobject_spawn', CONCAT_WS(':', NEW.`id`), '');
    END IF;
    IF NOT (OLD.`def_id` <=> NEW.`def_id`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('gameobject_spawn', CONCAT_WS(':', NEW.`id`), 'def_id'); END IF;
    IF NOT (OLD.`map` <=> NEW.`map`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('gameobject_spawn', CONCAT_WS(':', NEW.`id`), 'map'); END IF;
    IF NOT (OLD.`spawn_mask` <=> NEW.`spawn_mask`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('gameobject_spawn', CONCAT_WS(':', NEW.`id`), 'spawn_mask'); END IF;
    IF NOT (OLD.`x` <=> NEW.`x`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('gameobject_spawn', CONCAT_WS(':', NEW.`id`), 'x'); END IF;
    IF NOT (OLD.`y` <=> NEW.`y`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('gameobject_spawn', CONCAT_WS(':', NEW.`id`), 'y'); END IF;
    IF NOT (OLD.`z` <=> NEW.`z`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('gameobject_spawn', CONCAT_WS(':', NEW.`id`), 'z'); END IF;
    IF NOT (OLD.`orientation` <=> NEW.`orientation`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('gameobject_spawn', CONCAT_WS(':', NEW.`id`), 'orientation'); END IF;
    IF NOT (OLD.`rotation_0` <=> NEW.`rotation_0`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('gameobject_spawn', CONCAT_WS(':', NEW.`id`), 'rotation_0'); END IF;
    IF NOT (OLD.`rotation_1` <=> NEW.`rotation_1`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('gameobject_spawn', CONCAT_WS(':', NEW.`id`), 'rotation_1'); END IF;
    IF NOT (OLD.`rotation_2` <=> NEW.`rotation_2`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('gameobject_spawn', CONCAT_WS(':', NEW.`id`), 'rotation_2'); END IF;
    IF NOT (OLD.`rotation_3` <=> NEW.`rotation_3`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('gameobject_spawn', CONCAT_WS(':', NEW.`id`), 'rotation_3'); END IF;
    IF NOT (OLD.`respawn_min_seconds` <=> NEW.`respawn_min_seconds`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('gameobject_spawn', CONCAT_WS(':', NEW.`id`), 'respawn_min_seconds'); END IF;
    IF NOT (OLD.`respawn_max_seconds` <=> NEW.`respawn_max_seconds`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('gameobject_spawn', CONCAT_WS(':', NEW.`id`), 'respawn_max_seconds'); END IF;
  END IF//
CREATE TRIGGER `quest_finisher_creature_insert_edit` AFTER INSERT ON `quest_finisher_creature` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    INSERT IGNORE INTO `dmangos_edit` VALUES ('quest_finisher_creature', CONCAT_WS(':', NEW.`creature_def_id`, NEW.`quest_id`), '');
  END IF//
CREATE TRIGGER `quest_finisher_creature_delete_edit` AFTER DELETE ON `quest_finisher_creature` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    INSERT IGNORE INTO `dmangos_edit` VALUES ('quest_finisher_creature', CONCAT_WS(':', OLD.`creature_def_id`, OLD.`quest_id`), '');
  END IF//
CREATE TRIGGER `quest_finisher_creature_update_edit` AFTER UPDATE ON `quest_finisher_creature` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    IF NOT (OLD.`creature_def_id` <=> NEW.`creature_def_id`) OR NOT (OLD.`quest_id` <=> NEW.`quest_id`) THEN
      INSERT IGNORE INTO `dmangos_edit` VALUES ('quest_finisher_creature', CONCAT_WS(':', OLD.`creature_def_id`, OLD.`quest_id`), '');
      INSERT IGNORE INTO `dmangos_edit` VALUES ('quest_finisher_creature', CONCAT_WS(':', NEW.`creature_def_id`, NEW.`quest_id`), '');
    END IF;
  END IF//
CREATE TRIGGER `quest_starter_creature_insert_edit` AFTER INSERT ON `quest_starter_creature` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    INSERT IGNORE INTO `dmangos_edit` VALUES ('quest_starter_creature', CONCAT_WS(':', NEW.`creature_def_id`, NEW.`quest_id`), '');
  END IF//
CREATE TRIGGER `quest_starter_creature_delete_edit` AFTER DELETE ON `quest_starter_creature` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    INSERT IGNORE INTO `dmangos_edit` VALUES ('quest_starter_creature', CONCAT_WS(':', OLD.`creature_def_id`, OLD.`quest_id`), '');
  END IF//
CREATE TRIGGER `quest_starter_creature_update_edit` AFTER UPDATE ON `quest_starter_creature` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    IF NOT (OLD.`creature_def_id` <=> NEW.`creature_def_id`) OR NOT (OLD.`quest_id` <=> NEW.`quest_id`) THEN
      INSERT IGNORE INTO `dmangos_edit` VALUES ('quest_starter_creature', CONCAT_WS(':', OLD.`creature_def_id`, OLD.`quest_id`), '');
      INSERT IGNORE INTO `dmangos_edit` VALUES ('quest_starter_creature', CONCAT_WS(':', NEW.`creature_def_id`, NEW.`quest_id`), '');
    END IF;
  END IF//
CREATE TRIGGER `teleport_location_insert_edit` AFTER INSERT ON `teleport_location` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    INSERT IGNORE INTO `dmangos_edit` VALUES ('teleport_location', CONCAT_WS(':', NEW.`id`), '');
  END IF//
CREATE TRIGGER `teleport_location_delete_edit` AFTER DELETE ON `teleport_location` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    INSERT IGNORE INTO `dmangos_edit` VALUES ('teleport_location', CONCAT_WS(':', OLD.`id`), '');
  END IF//
CREATE TRIGGER `teleport_location_update_edit` AFTER UPDATE ON `teleport_location` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    IF NOT (OLD.`id` <=> NEW.`id`) THEN
      INSERT IGNORE INTO `dmangos_edit` VALUES ('teleport_location', CONCAT_WS(':', OLD.`id`), '');
      INSERT IGNORE INTO `dmangos_edit` VALUES ('teleport_location', CONCAT_WS(':', NEW.`id`), '');
    END IF;
    IF NOT (OLD.`x` <=> NEW.`x`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('teleport_location', CONCAT_WS(':', NEW.`id`), 'x'); END IF;
    IF NOT (OLD.`y` <=> NEW.`y`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('teleport_location', CONCAT_WS(':', NEW.`id`), 'y'); END IF;
    IF NOT (OLD.`z` <=> NEW.`z`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('teleport_location', CONCAT_WS(':', NEW.`id`), 'z'); END IF;
    IF NOT (OLD.`orientation` <=> NEW.`orientation`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('teleport_location', CONCAT_WS(':', NEW.`id`), 'orientation'); END IF;
    IF NOT (OLD.`map` <=> NEW.`map`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('teleport_location', CONCAT_WS(':', NEW.`id`), 'map'); END IF;
    IF NOT (OLD.`name` <=> NEW.`name`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('teleport_location', CONCAT_WS(':', NEW.`id`), 'name'); END IF;
  END IF//
CREATE TRIGGER `trainer_spell_insert_edit` AFTER INSERT ON `trainer_spell` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    INSERT IGNORE INTO `dmangos_edit` VALUES ('trainer_spell', CONCAT_WS(':', NEW.`creature_def_id`, NEW.`spell_id`), '');
  END IF//
CREATE TRIGGER `trainer_spell_delete_edit` AFTER DELETE ON `trainer_spell` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    INSERT IGNORE INTO `dmangos_edit` VALUES ('trainer_spell', CONCAT_WS(':', OLD.`creature_def_id`, OLD.`spell_id`), '');
  END IF//
CREATE TRIGGER `trainer_spell_update_edit` AFTER UPDATE ON `trainer_spell` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    IF NOT (OLD.`creature_def_id` <=> NEW.`creature_def_id`) OR NOT (OLD.`spell_id` <=> NEW.`spell_id`) THEN
      INSERT IGNORE INTO `dmangos_edit` VALUES ('trainer_spell', CONCAT_WS(':', OLD.`creature_def_id`, OLD.`spell_id`), '');
      INSERT IGNORE INTO `dmangos_edit` VALUES ('trainer_spell', CONCAT_WS(':', NEW.`creature_def_id`, NEW.`spell_id`), '');
    END IF;
    IF NOT (OLD.`cost_copper` <=> NEW.`cost_copper`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('trainer_spell', CONCAT_WS(':', NEW.`creature_def_id`, NEW.`spell_id`), 'cost_copper'); END IF;
    IF NOT (OLD.`required_skill` <=> NEW.`required_skill`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('trainer_spell', CONCAT_WS(':', NEW.`creature_def_id`, NEW.`spell_id`), 'required_skill'); END IF;
    IF NOT (OLD.`required_skill_value` <=> NEW.`required_skill_value`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('trainer_spell', CONCAT_WS(':', NEW.`creature_def_id`, NEW.`spell_id`), 'required_skill_value'); END IF;
    IF NOT (OLD.`required_level` <=> NEW.`required_level`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('trainer_spell', CONCAT_WS(':', NEW.`creature_def_id`, NEW.`spell_id`), 'required_level'); END IF;
    IF NOT (OLD.`required_ability_1` <=> NEW.`required_ability_1`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('trainer_spell', CONCAT_WS(':', NEW.`creature_def_id`, NEW.`spell_id`), 'required_ability_1'); END IF;
    IF NOT (OLD.`required_ability_2` <=> NEW.`required_ability_2`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('trainer_spell', CONCAT_WS(':', NEW.`creature_def_id`, NEW.`spell_id`), 'required_ability_2'); END IF;
    IF NOT (OLD.`required_ability_3` <=> NEW.`required_ability_3`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('trainer_spell', CONCAT_WS(':', NEW.`creature_def_id`, NEW.`spell_id`), 'required_ability_3'); END IF;
    IF NOT (OLD.`condition_id` <=> NEW.`condition_id`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('trainer_spell', CONCAT_WS(':', NEW.`creature_def_id`, NEW.`spell_id`), 'condition_id'); END IF;
  END IF//
CREATE TRIGGER `transport_insert_edit` AFTER INSERT ON `transport` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    INSERT IGNORE INTO `dmangos_edit` VALUES ('transport', CONCAT_WS(':', NEW.`gameobject_def_id`), '');
  END IF//
CREATE TRIGGER `transport_delete_edit` AFTER DELETE ON `transport` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    INSERT IGNORE INTO `dmangos_edit` VALUES ('transport', CONCAT_WS(':', OLD.`gameobject_def_id`), '');
  END IF//
CREATE TRIGGER `transport_update_edit` AFTER UPDATE ON `transport` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    IF NOT (OLD.`gameobject_def_id` <=> NEW.`gameobject_def_id`) THEN
      INSERT IGNORE INTO `dmangos_edit` VALUES ('transport', CONCAT_WS(':', OLD.`gameobject_def_id`), '');
      INSERT IGNORE INTO `dmangos_edit` VALUES ('transport', CONCAT_WS(':', NEW.`gameobject_def_id`), '');
    END IF;
    IF NOT (OLD.`name` <=> NEW.`name`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('transport', CONCAT_WS(':', NEW.`gameobject_def_id`), 'name'); END IF;
    IF NOT (OLD.`period` <=> NEW.`period`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('transport', CONCAT_WS(':', NEW.`gameobject_def_id`), 'period'); END IF;
  END IF//
CREATE TRIGGER `vendor_item_insert_edit` AFTER INSERT ON `vendor_item` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    INSERT IGNORE INTO `dmangos_edit` VALUES ('vendor_item', CONCAT_WS(':', NEW.`creature_def_id`, NEW.`item_id`), '');
  END IF//
CREATE TRIGGER `vendor_item_delete_edit` AFTER DELETE ON `vendor_item` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    INSERT IGNORE INTO `dmangos_edit` VALUES ('vendor_item', CONCAT_WS(':', OLD.`creature_def_id`, OLD.`item_id`), '');
  END IF//
CREATE TRIGGER `vendor_item_update_edit` AFTER UPDATE ON `vendor_item` FOR EACH ROW
  IF @dmangos_importing IS NULL THEN
    IF NOT (OLD.`creature_def_id` <=> NEW.`creature_def_id`) OR NOT (OLD.`item_id` <=> NEW.`item_id`) THEN
      INSERT IGNORE INTO `dmangos_edit` VALUES ('vendor_item', CONCAT_WS(':', OLD.`creature_def_id`, OLD.`item_id`), '');
      INSERT IGNORE INTO `dmangos_edit` VALUES ('vendor_item', CONCAT_WS(':', NEW.`creature_def_id`, NEW.`item_id`), '');
    END IF;
    IF NOT (OLD.`max_count` <=> NEW.`max_count`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('vendor_item', CONCAT_WS(':', NEW.`creature_def_id`, NEW.`item_id`), 'max_count'); END IF;
    IF NOT (OLD.`restock_seconds` <=> NEW.`restock_seconds`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('vendor_item', CONCAT_WS(':', NEW.`creature_def_id`, NEW.`item_id`), 'restock_seconds'); END IF;
    IF NOT (OLD.`slot` <=> NEW.`slot`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('vendor_item', CONCAT_WS(':', NEW.`creature_def_id`, NEW.`item_id`), 'slot'); END IF;
    IF NOT (OLD.`extended_cost` <=> NEW.`extended_cost`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('vendor_item', CONCAT_WS(':', NEW.`creature_def_id`, NEW.`item_id`), 'extended_cost'); END IF;
    IF NOT (OLD.`condition_id` <=> NEW.`condition_id`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('vendor_item', CONCAT_WS(':', NEW.`creature_def_id`, NEW.`item_id`), 'condition_id'); END IF;
    IF NOT (OLD.`comment` <=> NEW.`comment`) THEN INSERT IGNORE INTO `dmangos_edit` VALUES ('vendor_item', CONCAT_WS(':', NEW.`creature_def_id`, NEW.`item_id`), 'comment'); END IF;
  END IF//
DELIMITER ;

INSERT INTO `dmangos_schema_version` (`version`) VALUES (1);
