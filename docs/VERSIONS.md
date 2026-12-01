# Client versions: the database schemas

dmangos serves 1.12.1. Later clients (2.4.3, 3.3.5) are to be added beside it in this codebase (docs/PROTOCOL.md says
why and where the protocol's seam is). This document compares the database schemas of 1.12 and 2.4.3, to say what the
loaders' seam has to hold. Nothing but 1.12 is implemented.

**Source.** CMaNGOS's base schemas: `sql/base/mangos.sql` and `sql/base/characters.sql` of mangos-classic and of
mangos-tbc (their `master` branches, fetched 2026-12-01), compared column by column on the tables dmangos reads.
dmangos's own tables (`dmangos_*`) are the same for every version and are not listed.

## The world database

dmangos reads 101 tables of the world database. 92 are the same in both schemas. The other nine:

| table | only in classic | only in tbc |
|---|---|---|
| `creature_template` | `Civilian` | `IconName`, `HeroicEntry`, `Expansion` |
| `instance_template` | `ghostEntranceMap`, `ghostEntranceX`, `ghostEntranceY` | |
| `spell_facing` | the whole table | (tbc has `spell_template` instead) |
| `areatrigger_teleport` | | `heroic_key`, `heroic_key2`, `required_quest_done_heroic` |
| `gameobject_template` | | `OpeningText`, `ClosingText` |
| `game_event_creature_data` | | `vendor_id` |
| `item_template` | | `RandomSuffix`, `TotemCategory`, three sockets and their bonus, `GemProperties`, `RequiredDisenchantSkill`, `ArmorDamageModifier`, `unk0` |
| `npc_vendor` | | `ExtendedCost` |
| `quest_template` | | `CharTitleId`, `RewMaxRepValue1..5`, `RewHonorableKills`; `QuestLevel` is signed |

tbc also has tables classic has not: `spell_template`, `creature_equip_template_raw`, `creature_model_race`,
`mail_level_reward`, `prospecting_loot_template`, `skill_discovery_template`, `skill_extra_item_template`.

**So the world loader needs no seam of its own.** The shared tables are read the same way. What tbc adds belongs to
features 1.12 has not (heroic dungeons, gems, extended costs, titles): their loaders come with them. The three
classic-only reads (`Civilian` in creature.d; the ghost entrances, read in worlddata.d and used in death.d;
`spell_facing` in worlddata.d) are each read in one place, where a version switch will choose.

## The character database

dmangos reads 52 tables of the character database. 38 are the same in both schemas. Where they differ is where the
game differs:

| what | classic | tbc |
|---|---|---|
| honor | `character_honor_cp`; `characters.honor_highest_rank`, `honor_standing`, `stored_honor_rating`, `stored_dishonorable_kills`, `stored_honorable_kills`; `saved_variables.NextMaintenanceDate` (the weekly ranks) | `characters.totalHonorPoints`, `todayHonorPoints`, `yesterdayHonorPoints`, `totalKills`, `todayKills`, `yesterdayKills`, `arenaPoints` |
| forgotten skills | `character_forgotten_skills` | |
| titles | | `characters.chosenTitle`, `knownTitles` |
| dungeon difficulty | | `characters.dungeon_difficulty`, `groups.difficulty`, `instance.difficulty` |
| guild bank | | `guild.BankMoney`, `guild_rank.BankMoneyPerDay`, `guild_member.Bank*`, `guild_bank_*` |
| arenas | | `arena_team*`; `petition.type`, `petition_sign.type` |
| daily and monthly quests | | `character_queststatus_daily`, `_monthly`; `saved_variables.NextDailyQuestResetTime`, `NextMonthlyQuestResetTime`, `NextArenaPointDistributionTime` |
| small additions | | `character_social.note`, `character_stats.spellCritPct`, `spellPower`, `item_loot.suffix`, declined names |

**So the character seam follows the game's parts.** Each difference is one subsystem: the honor system (1.12's
weekly ranks against 2.0's points) is the honor part's (`combat/honor.d`, `combat/honorweek.d`) load and save, which
the store already keeps apart (`loadHonor`, `saveHonor`, `honorWeek`); a 2.4.3 honor part brings its own. The rest
are features 1.12 has not, each with its tables. A new character's row is written with the columns both schemas
share (the classic honor columns are left to their defaults, 0).
