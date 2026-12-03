# 3.3.5a survey 4: world/instance packets, data and content

What the 3.3.5a build (`-version=ClientWotlk`) still needs beyond per-packet layouts, in world/instance packets
(part a) and in data, content and terrain (part b). Surveyed 2026-12-03, read-only. Nothing in this file has been
changed in code.

**Sources**, in the owner's order: the 3.3.5a client decompilation baaronz/decomp (record headers
`WoW/Source/DB/Rec/*Rec.h`; packet readers in `Ui/GameUI.cpp`, `Ui/BattlefieldInfo.cpp`, `Ui/TalentInfo.cpp`,
`Ui/AchievementInfo.cpp`, `Ui/LFGInfo.cpp`, `Ui/Calendar.cpp`, `Ui/EquipmentManager.cpp`,
`Object/ObjectClient/Player_C.cpp`; `Engine/Source/Model2/M2Data.h`; `WorldClient/MapArea.cpp`, `MapChunk.cpp`); the
client's own DBCs (`~/dmangos-server/data-3.3.5a/dbc`, build 12340, enUS); TrinityCore `3.3.5` (`Opcodes.h`,
`Player.cpp`, `ObjectMgr.cpp`) only for opcode numbers, the login order and the world-database schema.

**Confidence:** H = read in the decompilation or the client's data; M = from TrinityCore or inferred; L = from
memory, to be checked.

## Prioritized summary

Bugs live now (the 3.3.5a test realm runs into them) come first, then what blocks Northrend and level 80, then the
rest.

| # | item | kind | conf. | effort |
|---|---|---|---|---|
| 1 | **Water reads as magma on 3.3.5a.** `terrain.d` does `1 << liquid.type`. In 3.3.5a `liquid.type` is the sound bank (water 0, ocean 1, magma 2, slime 3). Our bits are 2.4.3's (`mapfile.d`: magma 0x01, ocean 0x02, slime 0x04, water 0x08), so water sets the magma bit, and ocean, magma and slime are shifted too. `environment.d` deals lava damage on the magma bit | live bug | H | S: a per-version table from sound bank to bit |
| 2 | **Summon effects are never converted on 3.3.5a.** `tbcspells.d:spellDbcRows` hardcodes `effectColumn = 65` (2.4.3's). 3.3.5a's `m_effect` is column 71 (SpellRec 0x11C). So effect 28 is never turned into its 1.12 kind, and totems, guardians and pets summoned that way fail | live bug | H | XS: take the column from `tbcSpellColumns["Effect1"]` |
| 3 | **No heroic or 25-player difficulty on 3.3.5a.** `Map.dbc`'s reset columns are `z` (absent) in 3.3.5a, so `MapEntry.supportsHeroic` is always false. 3.3.5a keeps difficulties in **MapDifficulty.dbc**: 187 rows, difficulties 0 to 3, with reset, max players and a message per map and difficulty. Our model is a single `heroic` bool | blocker (instances) | H | L: load MapDifficulty, add a 4-value difficulty (dungeon N/H, raid 10N/25N/10H/25H), a separate raid difficulty (`MSG_SET_RAID_DIFFICULTY` 0x4EB), spawn masks 1/2/4/8, binds by (map, difficulty) |
| 4 | **The world database has no Northrend.** TBC-DB has no map 571, no DK start (609), no level 71-80 data. The choice is TrinityCore's world DB (a different schema family: a translation loader for about 100 tables, SmartAI, content that lives in C++ scripts) or CMaNGOS's `wotlk-db` (the same schema family as `tbcmangos`, so few loader gaps). This is an owner decision: see section B3 | blocker (content) | M | XL either way; much less with wotlk-db |
| 5 | **No 3.3.5a terrain.** The realm uses 2.4.3's maps, vmaps and mmaps through symlinks, so there is no map 571, 609 or any Wrath instance. Three things in the extractor break on 3.3.5a: its Map.dbc, AreaTable.dbc and GameObjectDisplayInfo.dbc formats (66, 36 and 19 columns; `parseEither` knows only 1.12's and 2.4.3's widths); the M2 collision offset (3.3.5a: 0xD8, ours 236 = 0xEC, 2.4.3's); and the ADTs' **MH2O** liquids (only MCLQ is read; `maps.d:486` warns and skips) | blocker (terrain) | H | M |
| 6 | **SMSG_TALENTS_INFO (0x4C0) is never sent.** It carries the talent ranks, unspent points, spec groups and glyphs. In 3.3.5a the talent UI reads ranks from this packet, not from known spells (`CGTalentInfo::UpdateTalentData`). Without it the talent frame shows nothing learned | blocker (talents UI) | H | S for one spec, M with dual spec and glyphs |
| 7 | **SMSG_BATTLEFIELD_STATUS and SMSG_BATTLEFIELD_LIST misread.** STATUS in 3.3.5a has two `u8` level-bracket bytes after the 64-bit queue word. LIST has a `u8` "from anywhere" before the type id, level bytes, the holiday and random-battleground rewards and an `isRandom` block. We send 2.4.3's layout for both | wire bug when BGs are used | H | S |
| 8 | **Explored-zone bits stop at 2047.** `exploredZonesSize = 64` (2.4.3's). 3.3.5a has 128 words, and AreaTable's highest `areaBit` is 3617, so every Northrend area past bit 2047 is silently never explored | bug for Northrend | H | XS |
| 9 | **Level-80 data and rules.** `max_player_level` defaults to 70 on 3.3.5a (`isTbc`). XP, level stats and exploration XP stop at 70 in TBC-DB. Missing: quest XP from QuestXP.dbc, combat rating 24 (armor penetration), item stat types 38-48 (spell power, armor pen, ...), the hybrid haste scalar `gtOCTClassCombatRatingScalar` | blocker (80) | H/M | M |
| 10 | **Death knight start.** Class 6 has no `playercreateinfo` rows in TBC-DB and no map 609 terrain. It needs runes and runic power (`SMSG_RESYNC_RUNES`/`CONVERT_RUNE`, power 5/6), phasing (`SMSG_SET_PHASE_SHIFT` 0x47C, creature `phaseMask`), vehicles and a start level of 55 | blocker (DK) | H/M | XL (mostly content and phasing) |
| 11 | **Vehicles.** Missing: Vehicle.dbc and VehicleSeat.dbc, the create block's vehicle flag (0x80: vehicle id and facing; nothing in `update.d`), `SMSG_PLAYER_VEHICLE_DATA` (0x4A7), seat movement, the control-vehicle aura, `npc_spellclick_spells` and accessories | feature | H | XL |
| 12 | **Login extras 3.3.5a's UI expects.** TrinityCore sends these at login and we do not: `SMSG_ALL_ACHIEVEMENT_DATA` (empty = two `-1` terminators), `SMSG_EQUIPMENT_SET_LIST` (empty = `u32 0`), `SMSG_TALENTS_INFO` (#6). The calendar's `CMSG_CALENDAR_GET_NUM_PENDING` should get `SMSG_CALENDAR_SEND_NUM_PENDING` (`u32 0`). `SMSG_LEARNED_DANCE_MOVES` is optional | polish | H | XS each |
| 13 | **Arena scoreboard.** In `MSG_PVP_LOG_DATA` 3.3.5a's arena header has three `u32` per team (old rating, new rating, matchmaker rating); we send two | wire bug (arenas) | H | XS |
| 14 | **The data CSVs are Classic Era's and missing on 3.3.5a.** `coefficients.csv`, `instance-resets.csv` and `procs.csv` are not in data-3.3.5a, so it falls back to the 1.12 coefficient formula and `instance_template` resets. 3.3.5a's resets are in the client's MapDifficulty.dbc. Its coefficients and procs need their own source | fidelity | H | S (resets) / M (coefficients) |
| 15 | **LFG, calendar, achievements and equipment sets as features.** LFG: opcodes 0x35C to 0x372, LFGDungeons.dbc, `lfg_dungeon_*`. Achievements: 1817 achievements and 7655 criteria | feature | H | XL each; stubs XS |

**DBC formats: no new same-count/different-order tables.** We compared all 52 of our record formats with the decomp's
record definitions and the client's files, type by type (int, float, string) and column by column. A script did
it, and we checked ChrRaces, Map, LiquidType, SkillLineAbility, ItemRandomProperties and ChrClasses by hand, because
of `z` columns and localized strings. Every column we read has the right type and meaning. CharSections and ChrRaces
were already fixed. Spell.dbc's columns are right; only the summon conversion in #2 is wrong.

## A. World and instance packets

| item | 3.3.5a (source) | ours | impact | fix / effort |
|---|---|---|---|---|
| `SMSG_INIT_WORLD_STATES` 0x2C2 | map, zone, area `u32`; `u16` count; pairs (GameUI.cpp `case SMSG_INIT_WORLD_STATES`) H | same (`worldstate.d`, `isTbc`) | ok | none |
| `SMSG_UPDATE_WORLD_STATE` 0x2C3 | state, value `u32` (GameUI) H | same | ok | none. New: `SMSG_WORLD_STATE_UI_TIMER_UPDATE` 0x4F7 (`u32` time), the answer to CMSG 0x4F6, used by some UI timers M; XS |
| `SMSG_WEATHER` 0x2F4 | `u32` **Weather.dbc id**, float intensity, `u8` abrupt; the client looks up the effect type, sky transition and ambience in Weather.dbc (GameUI) H | 2.4.3's state ids 0, 3-8, 22, 41, 42 (`weatherState`); all exist in 3.3.5a's Weather.dbc (32 rows; 0 = none) | ok | none. Northrend weather (rows 81-108) needs `game_weather` rows for Wrath zones |
| time and game speed | `SMSG_LOGIN_SETTIMESPEED` with its time-zone word (done); `SMSG_GAMETIME_SET` 0x045, `SMSG_GAMESPEED_SET` 0x047, `SMSG_SERVERTIME` 0x049, `SMSG_GAMETIME_UPDATE` 0x043 (ClientGameTime.cpp) H | login packet done; the others not in our opcode table | none until time or speed changes are wanted | XS |
| `SMSG_INSTANCE_DIFFICULTY` 0x33B | difficulty, `u32` dynamic flag (GameUI) H | sends 2 words | ok; but always 0/1, see #3 | with #3 |
| `MSG_SET_DUNGEON_DIFFICULTY` 0x329 | difficulty, unk, inGroup `u32` (GameUI) H | same | ok | none |
| `MSG_SET_RAID_DIFFICULTY` 0x4EB | difficulty, unk, inGroup `u32` (GameUI) H | missing | no raid 10/25 choice | with #3; also `characters.raid_difficulty`-like column, group raid difficulty |
| `SMSG_RAID_INSTANCE_INFO` 0x2CC | per bind: map, difficulty, instance id `u64`, locked/extended bytes, time left (TC) M | count 0 always (binds not sent) | ok until binds are shown | M, with #3 (`SMSG_INSTANCE_SAVE_CREATED` 0x2CB, `SMSG_UPDATE_LAST_INSTANCE` 0x320, `SMSG_INSTANCE_LOCK_WARNING_QUERY` 0x147, `CMSG_SET_SAVED_INSTANCE_EXTEND` 0x292) |
| encounter frame | `SMSG_UPDATE_INSTANCE_ENCOUNTER_UNIT` (InstanceEncounter_C.cpp); DungeonEncounter.dbc 612 rows H | none | boss frames | M |
| `SMSG_BATTLEFIELD_STATUS` 0x2D4 | slot `u32`; queue word `u64`; if nonzero: `u8` min level, `u8` max level, instance `u32`, `u8` rated, state `u32`; state 2: map, `u64` joined word, expiry; 3: map, `u64`, expiry, start time, `u8` faction; 1: wait, waited (BattlefieldInfo.cpp:412) H | 2.4.3's (no level bytes; map and side words) | misread as soon as one queues | S |
| `SMSG_BATTLEFIELD_LIST` 0x23D | guid, `u8` from-anywhere, type `u32`, `u8` min/max level, `u8` has-win, 3x`u32` holiday win honor/arena/loss honor, `u8` isRandom [+ `u8`, 3x`u32`], count, ids (BattlefieldInfo.cpp) H | 2.4.3's | misread | S; random BG needs `BattlemasterList`/`PvpDifficulty.dbc` (108 rows) brackets |
| `MSG_PVP_LOG_DATA` 0x2E0 | arena: 2x(old, new, **MMR**), 2 names; done/winner; rows: guid, KB, (arena: `u8` team / else HK, deaths, bonus honor), damage, healing, stats (BattlefieldInfo.cpp:1617) H | 2 words per team | arena scores shift | XS |
| Wintergrasp ("battlefield manager") | `SMSG_BATTLEFIELD_MGR_*` 0x4DE-0x4E8 H | none | Wintergrasp only | XL; later |
| LFG / dungeon finder | handlers `SMSG_LFG_*` 0x1FF/0x200/0x293/0x2BB, 0x360-0x372, 0x398 `SMSG_LFG_DISABLED`, 0x515 open-from-gossip (LFGInfo.cpp) H; LFGDungeons.dbc 195 rows | none | the LFG button does nothing; no crash | stub: answer the player-info query with empty lists or `SMSG_LFG_DISABLED` (XS). Full: queue, roles, proposal, boot, rewards (XL) |
| vehicles | create flag 0x80 (vehicle id, facing); `SMSG_PLAYER_VEHICLE_DATA` 0x4A7 (UnitVehicle_C.cpp, Player_C registers it); seats VehicleSeat.dbc (720 x 58 cols), Vehicle.dbc (412 x 40) H | none (movement already carries a seat byte) | DK chain, Wrath quests, Ulduar, Wintergrasp | XL |
| phasing | `SMSG_SET_PHASE_SHIFT` 0x47C = the client's `SMSG_PHASE_SHIFT_CHANGE`, one `u32` mask (GameUI) H. The server hides objects by phase (aura 261) M | none | DK start and many Wrath quests | M (visibility filter + aura + `phaseMask` columns) |
| achievements | `SMSG_ALL_ACHIEVEMENT_DATA` 0x47D: ids+dates until -1, then criteria (id, counter, guid, date, flags, timers) until -1 (AchievementInfo.cpp:300) H; `SMSG_ACHIEVEMENT_EARNED` 0x468, `SMSG_CRITERIA_UPDATE` 0x46A | none | UI empty; no gating | stub XS; full XL (7655 criteria) |
| calendar | `CMSG_CALENDAR_GET_NUM_PENDING` 0x447 → `SMSG_CALENDAR_SEND_NUM_PENDING` 0x448; `CMSG_CALENDAR_GET_CALENDAR` 0x429 → `SMSG_CALENDAR_SEND_CALENDAR` (Calendar.cpp) H | 0x447 ignored | the calendar opens empty or waits | XS: answer `u32 0`; an empty calendar (with holidays from Holidays.dbc) S |
| equipment sets | `SMSG_EQUIPMENT_SET_LIST` 0x4BC (count, sets), `CMSG_EQUIPMENT_SET_SAVE` 0x4BD, `_USE` 0x4D5, `SMSG_EQUIPMENT_SET_SAVED` **0x137** (2.4.3's aura-duration number) (EquipmentManager.cpp) H | none | the equipment manager does not work | S (table `character_equipmentsets`) |
| talents, dual spec, glyphs | `SMSG_TALENTS_INFO` 0x4C0: `u8` pet; unspent `u32`, `u8` groups, `u8` active, per group `u8` n {`u32` talent, `u8` rank}, `u8` glyph count, `u16` glyphs (TalentInfo.cpp `ReadTalentGroups`) H. `CMSG_LEARN_PREVIEW_TALENTS` 0x4C1/0x4C2; glyph spells (effect 74) set `PLAYER_FIELD_GLYPHS_1` (6); slots unlocked by level (GlyphSlot.dbc 10, GlyphProperties.dbc 362) H/M | `CMSG_LEARN_TALENT` only | see #6 | S/M; dual spec (spells 63644/63645/63680, per-spec action bars, `character_talent.spec`) M |
| runes (DK) | `SMSG_RESYNC_RUNES`, `SMSG_CONVERT_RUNE`, `SMSG_ADD_RUNE_POWER` (Player_C registers them) H; SpellRuneCost.dbc 475 rows | none | DK abilities | M |
| new client stat updates | `SMSG_HEALTH_UPDATE` 0x47F, `SMSG_POWER_UPDATE` 0x480 (Unit_C) H | none (update fields only) | optional, update fields still work | none |
| honor / arena currency | honor and arena points are update fields as in 2.4.3; badges and emblems are tokens in CURRENCYTOKEN bag slots plus `PLAYER_FIELD_KNOWN_CURRENCIES`; CurrencyTypes.dbc 26 rows M | 2.4.3's points | Wrath badges not shown in the currency tab | S (slots are inventory's survey) |
| feature status | `SMSG_FEATURE_SYSTEM_STATUS` 0x3C9 `u8 2, u8 0` (TC) M | same | ok | none |

## B. Data and content

### B1. DBC tables we load: semantics

All 52 formats match the client's records (see the summary). What changed in meaning:

| item | 3.3.5a (source) | ours | impact | fix / effort |
|---|---|---|---|---|
| LiquidType `type` | col 3 `m_soundBank` 0 water, 1 ocean, 2 magma, 3 slime (LiquidTypeRec; DBC 26 rows) H | used as 2.4.3's `Type` (0 magma, 1 ocean, 2 slime, 3 water) in `terrain.d` | **#1** | S |
| Map resets and heroic | none in Map.dbc; MapDifficulty.dbc (MapDifficultyRec: id, map, difficulty, message[17], raidDuration, maxPlayers, difficulty string) H | `resetTimeRaid/Heroic` absent (`z`) → `supportsHeroic` false | **#3**. Also old raids changed: Naxxramas 533 and Onyxia 249 are 10/25 level-80 raids in 3.3.5a (MapDifficulty) | L |
| Map `expansion` | col 63 `m_expansionID`, 45 maps of expansion 2 H | read | `isBurningCrusadeContent` (expansion >= 1) also counts Wrath maps as TBC | XS: name and compare by version |
| ChrClasses / ChrRaces | class 6 (DK) present, `m_requiredExpansion` (ChrClassesRec) H | read | DK gating (55-level requirement is server-side in TC) M | S |
| gt tables | 1100 rows each (11 classes x 100); `gtCombatRatings` 3200 (32 x 100); new: `gtOCTClassCombatRatingScalar` (352 rows, **2 columns**: id, value), `gtOCTRegenMP`, `gtNPCManaCostScaler`, `gtBarberShopCostBase` (DBC headers) H | 8 tables, single-column read; `cr * 100 + level` indexing still right | `CombatRating` has 24 entries, 3.3.5a 25 (armor penetration) M; hybrid haste scalar missing | S |
| Spell.dbc summon conversion | `m_effect` at 0x11C = col 71 (SpellRec) H | `effectColumn = 65` | **#2** | XS |
| SummonProperties | 6 columns, same (SummonPropertiesRec) H | read raw | ok | none |
| `instance-resets.csv`, `coefficients.csv`, `procs.csv` | 3.3.5a: resets in MapDifficulty; no coefficient or proc table in the client (Spell.dbc keeps proc flags, chance, charges) H | Classic Era's, absent in data-3.3.5a | 1.12 fallbacks on 3.3.5a | read resets from the DBC (S); coefficients need a 3.3.5 primary source (M) |

### B2. New DBC tables 3.3.5a needs

All are present in the client's data. Records are in `WoW/Source/DB/Rec/` (H).

| table | rows x cols | for | priority |
|---|---|---|---|
| MapDifficulty | 187 x 23 | difficulties, resets, raid sizes | 1 |
| SpellDifficulty | 581 x 5 | a spell's 10/25/heroic variant | 1 (with difficulty) |
| QuestXP | 100 x 11 | quest XP by level and difficulty index (TrinityCore DB's `RewardXPDifficulty`) | 1 (level 80) |
| QuestFactionReward | 2 x 11 | reputation reward tiers (`RewardFactionValueId`) | 1 if TrinityCore DB |
| ScalingStatDistribution / ScalingStatValues | 57 x 22 / 80 x 24 | heirlooms | 2 |
| GlyphProperties / GlyphSlot | 362 x 4 / 10 x 3 | glyphs | 2 |
| SpellRuneCost | 475 x 5 | DK runes | 2 (DK) |
| Vehicle / VehicleSeat | 412 x 40 / 720 x 58 | vehicles | 2 |
| BattlemasterList / PvpDifficulty | 13 x 32 / 108 x 6 | BG brackets (map, level range), random BG | 2 |
| CurrencyTypes / ItemLimitCategory | 26 x 4 / 83 x 20 | currency tab, unique-equipped categories | 2 |
| Achievement / Achievement_Criteria | 1817 x 62 / 7655 x 31 | achievements | 3 |
| LFGDungeons / DungeonEncounter | 195 x 49 / 612 x 23 | dungeon finder, encounters | 3 |
| Holidays | 26 x 55 | calendar, holiday BGs | 3 |
| AreaGroup | 291 x 8 | spell and quest area limits | 3 |
| BarberShopStyle + gtBarberShopCostBase | 491 x 40 | barber | 3 |
| DestructibleModelData | 41 x 19 | siege (Wintergrasp, Strand) | 3 |

### B3. The world database

TBC-DB (`tbcmangos`) has no Northrend, no DK start, no 71-80 data, and 1.12/2.4.3 versions of Naxxramas and Onyxia.

| item | TrinityCore 3.3.5 world DB (TDB) | CMaNGOS wotlk-db | ours now |
|---|---|---|---|
| schema family | different (ObjectMgr.cpp): `creature_template` with `difficulty_entry_1..3`, `KillCredit1/2`, `modelid1..4`, `faction`, `VehicleId`, `HoverHeight`, modifiers; split `creature_template_resistance`/`_spell`/`_addon`; `creature.spawnMask/phaseMask`; `creature_queststarter/questender` (not `questrelation/involvedrelation`); `quest_template` renamed columns plus `quest_template_addon`, `quest_offer_reward`, `quest_request_items`; `trainer`/`trainer_spell`/`creature_default_trainer` (no `npc_trainer`); `access_requirement` (keys and levels out of `areatrigger_teleport`); `smart_scripts` (no `creature_ai_scripts`, no `dbscripts_*`); `creature_text`; `conditions` (different columns); `spell_proc`, `spell_bonus_data`; `vehicle_template_accessory`, `npc_spellclick_spells`; `lfg_dungeon_*`, `achievement_criteria_data`, `instance_encounters`, `player_factionchange_*` M | same family as `tbcmangos` (the base we read: ~150 tables, `dbscripts`, EventAI) L-M | `tbcmangos` |
| loader gap | a translation layer or one-off converter for most of our ~150 world-table reads; SmartAI interpreter (new); boss and many quest scripts are **C++ in TrinityCore**, not in the DB, so DB alone leaves Wrath instances unscripted M | small: new columns (difficulty entries, vehicle id, phase masks) like TBC's additions L-M | | |
| owner's rule | allowed as a reference (3rd) | "not CMaNGOS for 3.3.5a" is about facts; using its *content* is the owner's call (TBC-DB is CMaNGOS content already) | | **decide first** |
| character DB | 3.3.5 adds: `character_achievement(_progress)`, `character_equipmentsets`, `character_glyphs`, `character_talent` (spec), `characters.activeTalentGroup/talentGroupsCount/knownCurrencies`, `character_aura` effect masks, account-wide `account_data` (already done) M | | 2.4.3's | M |

Either way: `player_xp_for_level` and `player_levelstats` / `player_classlevelstats` to 80 and class 6;
`playercreateinfo*` for class 6 (map 609, zone 4298, around (2355.8, -5664.8, 426.0) per TrinityCore, M);
`exploration_basexp` to 80; `game_weather` for Wrath zones; `creature_template_classlevelstats` to 83.

### B4. Terrain, vmaps and mmaps for 3.3.5a

| item | 3.3.5a (source) | ours | impact | fix / effort |
|---|---|---|---|---|
| ADT liquids | MHDR `m_mh2o` → MH2O, read by `Liquid::CAreaData`; the client **also** still reads chunk MCLQ (`MapChunk.cpp`, `m_sizeLiquid > 8`) H. The liquid types are LiquidType.dbc ids (to 181) | MCLQ only; MH2O warned and skipped (`maps.d:486`) | no water in Northrend, probably none in re-saved old ADTs either (M) | M: parse MH2O (per-chunk instances, type id, min/max height, existence bitmap, height map) into the same `.map` liquid layer |
| extractor DBC formats | Map 66 cols, AreaTable 36, GameObjectDisplayInfo 19 (client DBCs) H | `parseEither` accepts 1.12 or 2.4.3 widths only | the extractor stops on 3.3.5a | XS: third format |
| M2 collision | `m_collisionIndices` at **0xD8**, positions 0xE0 (M2Data.h, version 264) H | `boundsAt = 236` (0xEC, 2.4.3's header with its extra arrays) | garbage or no doodad collision in vmaps | XS: by the M2 version word |
| WMO liquid type | MOHD flag 4 → group liquid is a LiquidType id; else the old +1 conversion (wowdev) M | handled (`vmaps.d:810`) | ok; check WMO v17 MOGP offsets unchanged L | test |
| maps to extract | 45 Wrath maps (expansion 2): 571 Northrend, 609 Ebon Hold, the instances; Naxxramas 533 re-made (Map.dbc) H | none | | with the extractor fixes |
| mmaps | rebuilt from the 3.3.5a maps and vmaps; transports and destructible game objects (DestructibleModelData) are out of the static mesh M | 2.4.3's | | M (compute time) |

## Not covered here

Per-packet layouts covered by the other surveys: inventory slots and currency-token slots, aura updates, the spell
packets, and the remaining update-field users. Class spells and talents data. Raid and boss scripts (content).
