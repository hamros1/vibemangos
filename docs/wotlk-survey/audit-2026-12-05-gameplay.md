# 3.3.5a gameplay audit, 2026-12-05

What is missing or wrong in 3.3.5a's ordinary gameplay (the `-version=ClientWotlk` build, levels 1 to 80). Dungeon
and raid boss scripts are not covered here. Six read-only audits covered six areas, in the 2.4.3 audit's form
(docs/tbc-survey/audit-2026-12-05-gameplay.md): classes and spells; combat and formulas; world and travel; items and
economy; quests, social and PvP; protocol. Their sources, in order of trust:
- the 3.3.5a client's DBCs (data-3.3.5a/dbc; Spell.dbc's 234 fields);
- baaronz/decomp, the 3.3.5a client's decompilation;
- patch notes 3.0.2–3.3.5 (warcraft.wiki.gg);
- TrinityCore 3.3.5, as a cross-check only, and its world database (`tdb335` in the harness) to count what our
  import left out.

Each finding gives its place in our code; its auditor read it. A **✔** means it was also re-checked against the code
or the data after the audits. Sizes: S under an hour, M a day or so, L several days.

**Source** marks where a rule's number or value comes from:
- **DBC**: the client's data.
- **decomp**: the client's own code.
- **patch**: a patch note.
- **core**: TrinityCore only. Find a primary source first ([[fidelity-sources-first]]).

Several areas found the same thing; each finding is listed once, under the area that saw most of it.

## The short of it

The 3.3.5a wire protocol is mostly right: the earlier surveys' crash and hang items are fixed, the update-field table
matches the client slot for slot, and no unhandled opcode disconnects the client. What breaks play is elsewhere:
- **The import** brought Northrend's creatures, objects and quests, but not the tables to get there, enter its
  dungeons, rest or come back from death there; and not its terrain.
- **Reused numbers.** 3.3.5a renumbered or reused spell effects, implicit targets and unit byte flags. Code that reads
  them with 2.4.3's meaning does the wrong thing: glyphs summon creatures, kill credit spawns a totem, cones hit no one,
  and the client refuses PvP.
- **3.x's new systems** are absent: Death Knights, vehicles, glyphs, heroic and 10/25 difficulties, dual spec,
  achievements, the Dungeon Finder, Wintergrasp.
- **3.x's spell data** is half read: no class masks, no third family word, no coefficients, and every value is 1 low.

## Status (2026-12-06)

Fixed since the audit (the rule's source as in the tables; "the cores' estimate" in the code where only TrinityCore
gives it):
- **Spells:** 1.2 (base dice), 1.9 (`EffectBonusMultiplier` coefficients), 1.10 (`EffectSpellClassMask`, three words;
  the third family word), 1.11 (targets 104, 110), 1.12 (effects 154–164 read in place, 3.3.5a's moved numbers mapped:
  kill credit, raid area auras, create item 2, mana gems), 2.3 (aura 286: effects over time crit), 2.5 (ops 17 and 21),
  2.6 (aura-spell columns 24–27), 3.4 (the columns above).
- **Combat and stats:** 1.8, 1.30 and 2.11 (avoidance after diminishing returns, 3.2.0's agility), 2.2 (crit 2.2×,
  33%), 2.10 (8% hit against a boss), 2.12 (3.1.0's diminishing-returns groups and per-spell PvP caps), 2.13, 2.14
  (feral attack power), 2.16 (24% glancing), 2.17 (2.75× in dungeons), 2.34 (max level 80). 2.18 was wrong:
  TrinityCore 3.3.5 reads the victim's own level, as we do.
- **PvP:** 1.1 (the PvP byte), 1.7 and 2.29 (BattlemasterList and PvpDifficulty levels and brackets), 2.15 (season 6
  arena rules: start at 0, K 48 to 24, 344 points up to 1500; matchmaking rating is still the team's own) 3.9 in part: Dalaran Sewers in the arena rotation (`BattlemasterList.dbc` 10; its template, gates and
  buffs imported, their places TrinityCore's code's: the cores' estimate; its waterfall and pipe flushes not yet). The
  Ring of Valor (11) waits for its lifts; Strand of the Ancients, Isle of Conquest and the random battleground for
  their rules.
- **World and travel:** 1.4–1.6, 1.27 (import: ships, teleports with their requirements, inns, explore triggers,
  graveyards, instance templates; a ship with no period takes its path's round), 1.20, 2.19 (Cold Weather Flying;
  no-fly areas refuse flying casts), 2.20 (the restricted-flight warning only for flyers, then set down).
- **Quests:** 1.17 (quests whose take-condition converts come in, with it), 1.19, 2.27 (weeklies, reset Wednesday),
  2.28 (honor; arena points not yet), 2.32.
- **Items:** 1.23 (migration 13: `Flags2`, scaling, limit category, holiday; heirlooms' stats are the client's to
  show, not yet applied), 1.28, 2.22 (limit categories "to have"; "equipped" ones not yet), 2.23, 2.24, 2.25 (arena
  bracket; gold is still charged where the item has a price), 2.26.
- **Pets:** 2.8 (exotic beasts), 2.9 (no loyalty).
- **Protocol:** 2.31, 2.36 (login failure 0), 3.24 (the power bars: flag 0x800 and the regeneration rate fields,
  so the client fills them between the server's values; `SMSG_POWER_UPDATE` not needed), 3.25 (`SMSG_UI_TIME`), 3.30
  (hover height).
- **Achievements (3.12, in part):** earned and saved (`dmangos_achievement`, `dmangos_achievement_progress`), shown
  at login, on inspect, and as they come (`SMSG_ACHIEVEMENT_EARNED`, `SMSG_CRITERIA_UPDATE`), for the criteria the
  player's state decides (level, skill, quests, spells, items, reputation, honorable kills, other achievements) and
  creature kills (heroic and 25-player categories only in such an instance); their rewards (migration 21: TrinityCore's
  `achievement_reward`, the cores' data; titles to bit 191, items and letters by mail). Statistics count (never
  earned; their tracked criteria count on past their quantity); types 40, 75 and 112 (a skill's tier, spells known of
  a skill line: companions, recipes). Open: realm firsts, timed and evented criteria, the
  other types.
- **Later the same day:** 1.18 (migration 14: kill credits from `KillCredit1/2`), 1.24 (migration 15: milling and spell
  loot; Northrend's prospecting imported; milling, effect 167 and 157's own loot), 1.25 (one auction of the stacks
  listed), 1.26 (prismatic sockets: effect 156, the socket after the item's own; its gem counts for no bonus), 1.29 (the
  equipment manager: save, use, delete, the list at login; `dmangos_equipment_set`), 2.1 (the class rating scalar),
  2.7 (Disengage and leaps; Misdirection's and Tricks of the Trade's threat; area auras for the owner), 2.33 (inspect:
  talents, gems, enchantments), 2.35 (every point of a creature path; the relay already carries the server's time, so
  skipped time and the clock sync change nothing here).
- **Then:** 1.13 (glyphs: sockets by level, put in, taken out, kept in `dmangos_character_glyph`, in the talent and
  inspect frames), 1.15's spell click (migration 16: `spell_click`; a vehicle's is left), 1.16's five-player heroics
  (their lockout from `MapDifficulty.dbc`; raids stay 10-player normal), 2.4's aura 227 (Mind Flay's ticks), 2.21
  (mounts by riding skill: the cores' estimate).
- **And then:** 1.14 (Death Knights: one a realm, a level-55 character on it first, the start at 55 in Acherus from
  TrinityCore's start rows; attack power; runic power: its 100, its gain from `SpellRuneCost.dbc`, its costs, out of
  combat 1.5 a second lost; talent points from 56 and from their quests, migration 18; Death Coil and Death Grip. Runes
  are free, not yet spent), 2.4's aura 271 (more damage from the aura's caster), 3.6 (rating points as the client
  rounds them), 3.11 (the calendar sent empty), 3.15, 3.21 (migration 17: discoveries with their skill value), 3.23,
  3.26 (the channel list), 3.28's companion dismiss and growth aura cancel, 3.29; 3.14's map areas (migration 19:
  `quest_poi`, `quest_poi_point`) and the completed-quests query (auto-launch is left); 3.18 (the barber shop: its
  chairs, styles and price as the client works it out); 3.22 (the threat display, each 1.2 s, threat in hundredths: the
  cores' estimate); 2.30's kills (a creature's worth of the victim's level, shared among those credited: the cores'
  estimate; objectives give none yet); 2.4's 163, 167, 212, 255, 268 and 285. 1.22 in part: the SmartAI conversion takes
  more events (in sight, has aura, created, reached home, victim casting, emote) and actions (faction, morph, sound,
  emotes, combat movement, aura removal, call for help, react state): 4,476 of 7,864 rules now (3,894 before). 3.1
  (dual specialization: bought at a class trainer from 40 for 1,000 g, effects 161 and 162, the other group's talents,
  glyphs and bars kept aside and swapped; the second's bars begin as a copy, the cores' estimate). 3.5 (gtNPCManaCostScaler
  scales a creature's level-scaled mana costs, 2.4.3 too; gtOCTRegenMP is read by neither client code we have nor
  TrinityCore 3.3.5), 3.19 (the disenchant roll: offered to one whose enchanting suffices, beside greed; its winner
  gets what the item disenchants into; a member on another node is not offered it), 3.20's enchantment log
  (`SMSG_ENCHANTMENTLOG`, to the enchanter and the item's owner; `SMSG_SOCKET_GEMS_RESULT` is left: the socket
  frame's client code, ItemSocketInfo.cpp, reads no answer, and its number is unconfirmed). 3.27 (main tank and main
  assist: `MSG_PARTY_ASSIGNMENT` by the leader or an assistant, the member flags 0x02 and 0x04 in the group list,
  kept in `groups`, carried by the cluster's group service). 1.16's raids and 3.13 in part: the raid difficulty
  (`MSG_SET_RAID_DIFFICULTY`, a player's or its group's by the leader, told at login and in the group list; kept in
  `characters.raid_difficulty` and `groups.raid_difficulty`); a raid's 25-player copy is made (its spawns of mask 2,
  `difficulty_entry_1` imported as its templates, its own bind and lockout, `MapDifficulty.dbc`'s 25 players). Heroic
  raids are played as their normal's (their own templates are not kept); the lockout extension is left. 3.7 needs
  nothing while every 3.3.5a template carries its own stats (each has expansion -1: the class table is not read).
  3.32's speeds: a slowed creature's swim and flight speeds are told (the cores' estimate). 3.16 (currencies: a
  token, bag family 0x2000, goes to the 32 token slots after the keyring, and only a token goes there; its
  `CurrencyTypes.dbc` bit is set in `PLAYER_FIELD_KNOWN_CURRENCIES`, so the Currency tab lists it). 3.17 (refunds: one
  item bought for an extended cost, with the purchase-record flag and no stack, is refundable to its buyer for two
  hours of play: its price told, and given back for money, honor, arena points and items; `dmangos_item_refund`; the
  cores' estimate). 1.21 in part, as 2.4.3's (their 3.3.5a tooltips the same): Earth Shield's heal (no internal
  cooldown yet), Lifebloom's bloom (the druid's mana back is left), Ice Lance, Incinerate, Second Wind, Shamanistic
  Rage's mana, Unstable Affliction's backlash, Thrill of the Hunt, The Beast Within, Righteous
  Defense, Molten Fury (35%), Master of Subtlety; 3.3.5a's own Living Bomb (its explosion when it ends or is
  dispelled, not at the target's death), Lava Burst (a sure crit on its caster's Flame Shock), Hot Streak and
  Penance (its damage channel at an enemy, its heal channel at a friend). 3.28's
  Mirror Image: its mage casts "Clone Me!" (aura 247) on each
  image, which wears the mage's model with `UNIT_FLAG2_MIRROR_IMAGE`, and `CMSG_GET_MIRRORIMAGE_DATA` is answered
  with the mage's looks and worn items (decomp `OnReceiveMirrorImageDataFromServer`); an ally summon (`SummonProperties`
  control not 2) no longer waits for the pet to go. Left: the images' own spells (auras 226 and 279, effect 93, the
  weapon copies), 3.24 (the client's power prediction).

## 1. Blocks play, or badly wrong in ordinary play

| # | finding | our code | 3.3.5a | size | source |
|---|---|---|---|---|---|
| 1.1 | **No player can attack another outside a duel: world PvP, battlegrounds and arenas don't work.** 3.3.5a reads PvP (0x01), FFA (0x04) and sanctuary (0x08) from `UNIT_FIELD_BYTES_2` byte 1. We set 0x08\|0x20 on every player, and 0x08 on pets and guardians: sanctuary in 3.3.5a. We never set 0x01, and keep PvP in `UNIT_FIELD_FLAGS` 0x1000, which 3.3.5a doesn't read. ✔ (our bits) | world/character/player.d:1734 with :176-181; creatures/pethandlers.d:38, :367-371; creatures/guardians.d:27; core/defines.d:145 | Between two player-controlled units the client allows an attack only if the target has 0x01 and neither has 0x08, or both have 0x04, or a duel joins them | S–M | decomp Unit_C.cpp 3120–3210 (CanAttack), 11825–11853 (CanAssist) |
| 1.2 | **Nearly every spell value is 1 too low.** 3.3.5a's Spell.dbc has no BaseDice column; our loader sets it to 0, so `effectValue` and `simpleValue` lose the +1. Power Word: Fortitude rank 1 (bp 2, no dice) gives 2 Stamina, not 3. Every aura amount, heal and damage, talents included. ✔ | world/spells/tbcspells.d:137; spells/casting.d:498–524; spells/package.d:107–110 | BasePoints + 1 when DieSides ≤ 1 | S | DBC (1243 in both builds) |
| 1.3 | **The realm has no Northrend terrain.** data-3.3.5a's `maps`, `vmaps` and `mmaps` link to data-2.4.3, which has no tiles for 571, 609 or any Wrath dungeon. All of Northrend is one area, Dragonblight (65), for area spells, exploration, graveyards, local channels and quests; creatures get no ground height or paths. A full 3.3.5a extraction is in ~/.cache/dmangos-sql/ex335. ✔ | core/terrain.d:674-690 (`areaFlagOfMap` fallback); the setup | the client's own map data | S (setup) | client data |
| 1.4 | **No boat or zeppelin goes to Northrend.** `transport` has the 10 old routes. The Northrend ships are in `gameobject_def` but nothing sails them: Menethil–Valgarde, Undercity–Vengeance Landing, Orgrimmar–Warsong Hold, Stormwind–Valiance Keep, the turtles, Orgrim's Hammer and The Skybreaker. The importer brings no transports. | data/worlddata.d:1592-1622; tools/world/import-trinity.py | 10 more routes (tdb335: 20) | S | DBC (the objects' paths) + core (the list) |
| 1.5 | **No Northrend dungeon or raid can be entered.** None of TrinityCore's 95 extra `area_trigger_teleport` rows came in: every Wrath dungeon and raid, the Dalaran well (5273), the Ebon Hold platforms (5127–5138). `instance_template` lacks 27 maps: no ghost entrance, cap or mount rule. | character/teleport.d; import-trinity.py (no `areatrigger_*`, no `instance_template`) | each AreaTrigger.dbc portal | S–M | DBC + core (targets) |
| 1.6 | **No graveyards in Northrend.** `graveyard_zone` links 1 place on 571 (TrinityCore 113) and none on 609. A player who releases stays where they died. | character/death.d:361-367; data/worlddata.d:1209 | nearest graveyard of the zone (WorldSafeLocs: 91 on 571) | S | DBC + core (links) |
| 1.7 | **No battleground or arena above level 70.** All 8 `battleground` rows have `max_level` 70. ✔ | instances/bgqueue.d:144-147 (`levelAllowed`); wotlkworld.battleground | BattlemasterList.dbc: 80 for every one | S (data; take the levels from the DBC) | DBC |
| 1.8 | **Hit, crit and haste rating never reach spells.** Item stats 31, 32 and 36 feed melee and ranged only; gems and enchantments the same. 2,549 hit, 6,182 crit and 2,455 haste items; the spell-only 18/21/30 are on 16, 26 and 3. ✔ | world/character/stats.d:93-97 | each also gives the spell rating | S | patch 3.0.2 |
| 1.9 | **Spell power coefficients are 1.12's.** Spell.dbc's columns 229–231 (`EffectBonusMultiplier`) hold them: Greater Heal 1.611, Flash Heal 0.807, Shadow Bolt 0.857, Rejuvenation 0.376 a tick. Not loaded, and no 3.3.5a `coefficients.csv`, so cast time / 3.5 is used: heals get about half their share. Corrects wotlk-survey 4 #14. | spells/casting.d:387-414; data/clientdata.d:1062, :1082 | per-effect coefficients | S–M | DBC; patch 3.0.2 (spell power merge) |
| 1.10 | **Talent modifiers and procs miss their spells.** 2,505 of 2,522 modifier effects name their spells only in `EffectSpellClassMask` (columns 122–130), which we don't read; the fallback `spell_affect` is TBC-DB's (641 rows, 193 wrong). 199 talent procs with a mask have no `spell_proc` row and proc off any spell (Brain Freeze, Backdraft, Firestarter, Borrowed Time). The third family-flag word (column 211) is dropped: 213 class spells exist only there (Arcane Blast, Death Strike, Chimera Shot, Earth Shield). | spells/modifiers.d:46-52; spells/procs.d:141-166; tbcspells.d:111 | 96-bit class masks against 96-bit family flags | M | DBC; decomp SpellRec.h:86–102 |
| 1.11 | **Implicit targets above 63 become "none".** Cone of Cold and Dragon's Breath (104), Blizzard's ticks (76), Arcane Missiles' bolts (77), Fire Nova and Lightwell (87), Typhoon (89), Shadowstep (65) hit no one. 145 uses in class spells. | spells/ids.d:497-561; spells/package.d:596-617 | targets to 110 | M | DBC; core (names) |
| 1.12 | **3.3.5a's spell effects are lost or misread.** Above 153 they become none: 155 Titan's Grip, 156 add socket, 157 create item 2 (73 Northrend gem cuts, the research spells), 158 milling, 161/162 dual spec, 164 remove aura; the cast eats the reagents and makes nothing. Reused numbers keep 2.4.3's meaning: 74 apply glyph runs as a totem summon (1.13); 90 kill credit runs as totem slot 4 (76 quests; the credit creature spawns); 87–89 (building damage, repair, state) as totems; 97 cast button as a companion; 93 force deselect skipped; 73 untrain talents as possess. | spells/ids.d:20-177; spells/effects.d:128, :509-514, :583-585; tbcspells.d:186-207 | 3.3.5a's numbering | M | DBC (names, counts); core (numbering) |
| 1.13 | **Glyphs can't be used.** Effect 74 summons the glyph id as a creature (267 of 354 are real entries). The glyph fields (`PLAYER_FIELD_GLYPH_SLOTS_1`, `PLAYER_GLYPHS_ENABLED`, `PLAYER_FIELD_GLYPHS_1`) are never set, so every socket shows locked; talents info sends six zeros; `CMSG_REMOVE_GLYPH` is unhandled. | spells/effects.d:509; spells/spawning.d:128; objects/updatefields.d:435-437; protocol/spell.d:562-565 | slots at 15, 15, 30, 50, 70, 80 (GlyphSlot.dbc, GlyphProperties.dbc) | M | DBC; decomp GlyphInfo_Scripts.cpp |
| 1.14 | **Death Knights can't be created or played.** No class 6 rows in `player_create` (and its item, spell, action tables), so no DK logs in; no level 55 start at Acherus (609), no "a level 55 character on the realm" rule. No runes or runic power: `Power` ends at happiness, the 254 rune-cost spells (column 226) are free, every runic power spell fails "no power", effect 146 and aura 249 do nothing. No melee attack power from level or strength (class 6 falls to 0). 46 talent points at 55. | charscreen.d:152-215, :333; playercreate.d:336-340; core/defines.d:27-37; spells/spellhandlers.d:2690-2698; character/stats.d:359-381; player.d:1930-1933 | 6 runes, 10 s regeneration, SpellRuneCost.dbc; AP `level*3 + str*2 - 20`; talents from quests | L | DBC; wiki Death knight; core (AP, talents) |
| 1.15 | **No vehicles, no spell click.** `CMSG_SPELLCLICK` and every vehicle opcode are unhandled; no control-vehicle aura (236, on 213 spells); no Vehicle.dbc, seats or `SMSG_PLAYER_VEHICLE_DATA`. 192 creature kinds carry the spell-click flag; 1,341 vehicle spawns. Blocks the DK chain, Wyrmrest, the Storm Peaks, Icecrown's sieges, Wintergrasp, Strand of the Ancients, Isle of Conquest, Oculus and Ulduar. | none (unhandled 0x3F8, 0x46D, 0x476–0x479, 0x49B, 0x4A8) | decomp UnitVehicle_C.cpp | M (spell click alone) / L (vehicles) | decomp + DBC |
| 1.16 | **No heroic dungeons and no 10/25-player raids.** `supportsHeroic` is always false (3.3.5a's Map.dbc has no reset columns; MapDifficulty.dbc not used for it); `MSG_SET_RAID_DIFFICULTY` is unhandled. 2,163 dungeon spawns with masks 2–15 and 679 heroic entries wait. Raid Info sends heroic?1:0, which a raid reads as 25-player. | data/clientdata.d:652-655, :682; instances/dungeons.d:76-80, :891; protocol/instance.d:38 | MapDifficulty.dbc: 187 rows, difficulties 0–3 | L | DBC |
| 1.17 | **273 TrinityCore quests weren't imported, which blocks 77 imported ones.** 263 were dropped for having a condition, 10 for needing player kills. Blocked: the Horde's Warsong Hold start, Troll Patrol, Sholazar's faction choice, Icecrown's main line, the Argent Tournament, Wintergrasp's quests. Most conditions are quest states ours can express. | tools/world/import-trinity.py:266-270 | — | M | tdb335 |
| 1.18 | **No kill credit from one creature kind to another, in any version.** 117 quests need it: 93 in Northrend, 24 older ("The Bloodmaul Ogres"). | character/loothandlers.d:1030, :1128; questhandlers.d:1387; no `creature_def` column | the creature cache's `killCredit[2]` | M | decomp `CreatureStats::Unpack`; counts tdb335 |
| 1.19 | **Raid groups can't progress quests** unless their type is 62: 3.3.5a's types 88/89 (43 quests) and 273 quests flagged 0x40 (Victory in Wintergrasp, the AV quests). | character/questhandlers.d:1399-1408 | QuestInfo.dbc 88, 89; flag 0x40 | S | DBC; flag core |
| 1.20 | **Northrend kills give Outland's base experience.** `level*5 + 235` for any map of expansion ≥ 1, so a same-level kill at 75 gives 610 XP, not 955. (The auditor read 45; it is 235.) ✔ | character/experience.d:60-71; loothandlers.d:996-1001; data/clientdata.d:1033-1038 | `level*5 + 580` for expansion 2 | S | core; Wowpedia "Mob experience" |
| 1.21 | **Most 3.x class abilities are unscripted.** Of 275 class abilities with a dummy, script or dummy-aura effect, 190 have no rank id anywhere in our code: Crusader Strike, Divine Storm, Penance, Mind Flay, Vampiric Touch, Living Bomb, Hot Streak, Haunt, Chimera Shot, Explosive Shot, Killing Spree, Savage Roar, Lava Lash, Earth Shield, Wild Growth, every DK ability. | spells/classspells.d, spellhandlers.d | each needs its rule | L | DBC |
| 1.22 | **Northrend creatures have no behavior.** 520 Northrend kinds have TrinityCore SmartAI and no `creature_ai_event` rows here; 119 are quest objectives (credit bunnies, escorts). 41 open-world script names and 59 game-object scripts have no counterpart in `content/`. | import-trinity.py:13; source/dmangos/content/ | — | L | tdb335 |
| 1.23 | **Item data the import leaves out.** `item_def` has no `Flags2`, `ScalingStatDistribution`/`Value`, `ItemLimitCategory` or `HolidayId`. Heirlooms have no stats (the Bloodied Arcanite Reaper hits for 1–0); account-bound items (flag 0x08000000, 79) act as soulbound and can't be mailed between one's own characters. | tools/world/schema.py:582-721; protocol/item.d:354-355; social/tradehandlers.d:143; mailhandlers.d:167-170 | ScalingStatDistribution.dbc, ScalingStatValues.dbc; account binding | M | DBC; decomp ItemStats.cpp; patch 3.0.2 |
| 1.24 | **Milling and Northrend prospecting have no loot.** No milling or spell loot source; prospecting has TBC-DB's 7 ores, not Cobalt, Saronite or Titanium. Inscription gets no pigments; JC no Northrend gems. | schema.py:734; import-trinity.py:86 | TrinityCore: 45 milling lists, 10 ores, 22 spell loot lists | S (import) + S (handler) | core (data) |
| 1.25 | **An auction posts the wrong number of items.** 3.3.5a sends several (item, count) pairs; we take the first item whole, whatever was asked. "5 of 20" posts 20; the rest of a multi-stack sale fails. | protocol/auction.d:146-165; social/auctionhandlers.d:135, :145 | merge or split into one stack of the total | S–M | decomp `CGAuctionHouse::SellNextItem` |
| 1.26 | **Prismatic sockets refused.** The extra socket of the Eternal Belt Buckle or a blacksmith's socket can't take a gem (and 156 never adds it: 1.12). | character/enchanting.d:117; enchantments.d:42-50 | enchantment type 8 in slot 6 | S–M | DBC |
| 1.27 | **No rest at Northrend inns; seven quests can't be finished.** 36 Northrend inns missing from `area_trigger_tavern`; 17 exploration triggers missing from `quest_area_trigger` (11890, 11652, 12263, 12506, 12575, 12665, 13607, …). | character/teleport.d:691-695; quest_area_trigger | — | S | DBC + core |
| 1.28 | **Ammo stacks over 255 get the wrong count** when split, deleted or sold: 3.3.5a sends 32 bits, we read one byte. Deleting a stack of 1000 deletes 232. | protocol/item.d:38-45, :70-76, :85-90 | u32 counts | S | core ItemPackets.h |
| 1.29 | **The equipment manager locks until relog.** "Use set" waits for `SMSG_USE_EQUIPMENT_SET_RESULT`, which never comes; a new set is never confirmed (0x137 is retired) and is gone at the next login. Save, use and delete are unhandled. (Opt-in in 3.3.5a.) | opcodes.d:27; protocol/login.d:115 | save and use replies; a character table | M | decomp EquipmentManager.cpp |
| 1.30 | **No diminishing returns on avoidance.** Dodge and parry grow without bound. | character/stats.d:618-639; player.d:1693-1704 | `c·d/(d + c·k)` per class; dodge cap 88.13, parry 47.0 | M | patch 3.2.0 (that it exists); constants core |

## 2. Wrong rules

| # | finding | our code | 3.3.5a | size | source |
|---|---|---|---|---|---|
| 2.1 | `gtOCTClassCombatRatingScalar` is not read: paladins, DKs, shamans and druids get 30% less melee haste; armor penetration is worth 1/1.1 (cap 1,540 rating, not 1,400) | character/player.d:695-708; data/clientdata.d:1485-1543 | scalar × rating / gtCombatRatings | S | decomp `CGPlayer_C::GetCombatRatingPct`; patch 3.1.0 |
| 2.2 | Resilience keeps 2.4.3's rule: crit damage 2×, capped at 30%, and it cuts only DoTs. Pets get none of it | combat/package.d:771-791; spells/damage.d:166-176 | 2.2×, cap 33%; all damage from players; pets 40% | S–M | patch 3.0.3, 3.2.0 |
| 2.3 | Periodic damage never crits: aura 286 (Shadowform, Pandemic, 12 more) unhandled; Mind Flay can't crit | spells/damage.d:167; ids.d:478-488 | crits where 286's mask covers | M | DBC; patch 3.0.2 |
| 2.4 | Other aura types class spells use with no handler: 226 periodic dummy (DK diseases, Death and Decay), 271 damage taken from caster (Haunt, Stormstrike), 255, 227 (Mind Flay), 285, 163, 229, 268, 167, 262, 225 (Prayer of Mending), 267 (Anti-Magic Shell), 287 (Deterrence) and more; types above 280 become none | spells/ids.d:205-489; spells/aurahandlers.d | — | L | DBC (counts) |
| 2.5 | Spell modifier ops 3.x uses are never applied: 21 global cooldown, 17 jump targets, 26 procs per minute, 30 refund on fail | spells/modifiers.d:15-43 | ops 0–30 | S–M | DBC |
| 2.6 | The caster and target aura-spell columns (24–27) aren't loaded: Avenging Wrath under Forbearance and Ice Block under Hypothermia pass; Rune Strike's enabler and Charge's in-combat ban aren't checked | tbcspells.d:51-138; classspells.d:1030-1040 | columns 24–27 | S | DBC |
| 2.7 | Disengage (138), Misdirection and Tricks of the Trade (130) and area aura owner (143) do nothing | spells/effects.d:60-76 | done | M | DBC; patch 3.0.2 |
| 2.8 | Exotic beasts can be tamed by any hunter (93 kinds) | creatures/pethandlers.d:109-116 | only with Beast Mastery (53270) | S | DBC; core (flag) |
| 2.9 | Hunter pets keep loyalty and can abandon their master | creatures/pethandlers.d:1432-1590 | loyalty removed | S | patch 3.0.2 |
| 2.10 | Melee hit: suppression past a 10-point gap gives a 9% cap against +3 | combat/package.d:644-668 | 8% | S | core |
| 2.11 | Dodge from agility and its class bases are 2.4.3's | character/stats.d:620-627 | 3.2.0's /1.15 and 3.3.5a's bases | S | patch 3.2.0; constants core |
| 2.12 | Diminishing-returns groups and PvP caps are 2.4.3's: silences, taunts, Cyclone apart from Blind, opening stuns, Maim, Charge, horror, mind control; one 10 s cap for all | spells/diminishing.d:83, :207-218 | 3.1.0's groups; per-spell caps | M | patch 3.1.0; core |
| 2.13 | Shaman attack power counts strength twice | character/stats.d:373-374 | `level*2 + str + agi - 20` | S | core |
| 2.14 | No feral attack power from weapon DPS | character/stats.d:368-369 | `(DPS − 54.8) × 14` in forms | M | patch 3.0.2 (tooltip); core |
| 2.15 | Arena: points below 1500 follow the line (a 1000-rated team gets 234, not 344); teams start at 1500, not 0; K is 32 for all | social/arenateam.d:45, :131-168 | the 1500 value as a floor; start 0 (season 6) | S | warcraft.wiki.gg "Arena point"; K core |
| 2.16 | Glancing against +3: 25% | combat/package.d:723-739 | 24% | S | core |
| 2.17 | Dungeon elites give 2.5× experience | character/experience.d:112-115 | 2.75× | S | core |
| 2.18 | Armor penetration reads the victim's own level | combat/package.d:927 | its level against the attacker | S | core |
| 2.19 | Northrend flying needs no Cold Weather Flying (54197); no-fly areas (0x20000000: Dalaran) aren't checked. The client refuses the cast itself: a hole for cheaters | spells/spellhandlers.d:4892-4926; aurahandlers.d:1002-1012 | `map != 571 \|\| HasSpell(54197)` | S | decomp `CGPlayer_C::IsInFlyableZone` |
| 2.20 | Everyone in Dalaran and Wintergrasp gets "Restricted Flight Area" (58600/58730) and its sound on each area change; flyers are never dismounted (no 58601) | spells/aurahandlers.d:1024-1027 | flyers only; 58601 when it ends | S | DBC + core |
| 2.21 | Mounts that scale with riding skill (Headless Horseman's, Invincible, Celestial Steed) give no speed | none | the variant by skill and place | S | DBC + core |
| 2.22 | Item limit categories ignored: any number of Healthstones, Mana Gems, Dragon's Eyes (131 items) | session/queries.d:129 | ItemLimitCategory.dbc | S–M | DBC |
| 2.23 | Faction-only items sold and dropped to both sides: 1,188 vendor rows on 99 vendors, 4,496 loot rows | session/queries.d:39; creatures/npchandlers.d:987-999 | `Flags2` 1/2 | S | core |
| 2.24 | Enchantments' skill and level requirements not read (JC-only gems, ring enchants after dropping the profession) | data/clientdata.d:377 | SpellItemEnchantment fields 35–37 | S | DBC |
| 2.25 | Extended cost: any team's rating counts, not the bracket's; gold always charged beside it | data/clientdata.d:349; character/itemhandlers.d:593, :703-712 | ItemExtendedCost.dbc field 3; gold only if flagged | S | DBC; core |
| 2.26 | Holiday items usable all year (109) | session/queries.d:130 | `HolidayId` | S | core |
| 2.27 | Weekly quests (26) repeat without limit | character/quests.d:262-271; store.d:3254 | once a week | S–M | core |
| 2.28 | Quests give no honor (47) and no arena points (11) | character/questhandlers.d:691-699; import-trinity.py:210-240 | honor and arena rewards | S–M | patch 3.3.0; amounts core |
| 2.29 | Battleground brackets lump 70–80; arenas use ten-level brackets | instances/bgqueue.d:126-141 | PvpDifficulty.dbc | S | DBC |
| 2.30 | No battleground experience | instances/battleground.d:1060 | XP for objectives and honorable actions | M | patch 3.2.0 |
| 2.31 | Friend notes dropped: 0x06B is retired both ways, though it is 3.3.5a's `CMSG_SET_CONTACT_NOTES` | session/opcodes.d:28 | retire it for sending only | S | core |
| 2.32 | Suggested group size lost in the import (0 in every quest) | import-trinity.py:210 | — | S | tdb335 |
| 2.33 | Inspect shows no talents, glyphs or gems: `SMSG_INSPECT_TALENT` is off under `isWotlk`, and 3.3.5a's starts with a packed guid and carries glyphs and gems ✔ | session/queryhandlers.d:152; protocol/unit.d | packed guid, talent groups, glyphs, enchantments | S–M | decomp Player_C.cpp 8105–8135 |
| 2.34 | `PLAYER_FIELD_MAX_LEVEL` is 70 (effect unverified) | character/player.d:1751-1752 | 80 | S | core |
| 2.35 | Skipped time isn't relayed (`CMSG_MOVE_TIME_SKIPPED`); the clock is synced once; creature paths drop a point near their midpoint | unhandled 0x2CE; session/charscreen.d:626; protocol/movement.d:257-263 | relay; sync every 10 s; every point | S each | decomp Unit_C.cpp; core |
| 2.36 | Login failure 8 shows as "locked by mobile AH" | charscreen.d:323 | 0 | S | decomp (survey 1) |
| 2.37 | `SMSG_SHOWTAXINODES` sends 16 words; the client reads 14 (harmless, unverified) | protocol/taxi.d:28-37 | 14 | S | decomp TaxiMapFrame.cpp |

## 3. Missing features and client display

| # | finding | our code | 3.3.5a | size | source |
|---|---|---|---|---|---|
| 3.1 | Dual talent specialization: one group, no per-spec talents, glyphs or bars | protocol/spell.d:549-567 | from 40, 1,000 g | L | patch 3.1.0 |
| 3.2 | Hunter pet talents; pets gain no ranks by level; `SMSG_PET_SPELLS` sends family 0 | pethandlers.d:1457-1478; protocol/pet.d:26-27 | pet talent trees | L | patch 3.0.2 |
| 3.3 | The multi-cast totem bar (effect 97, Call of the Elements) | spells/effects.d:583 | — | M | DBC |
| 3.4 | Spell.dbc columns not loaded: AttributesEx7, the second shapeshift words, aura spells, class masks, family word 3, rune cost, coefficients, difficulty id | tbcspells.d:51-138 | — | S | SpellRec.h |
| 3.5 | Game tables not loaded: the rating scalar (2.1), gtOCTRegenMP, gtNPCManaCostScaler, gtBarberShopCostBase | data/clientdata.d:1533-1542 | — | S | DBC |
| 3.6 | Skill and defense from rating are truncated; the client rounds `pct − 0.5` | player.d:729-732, :1703-1705 | — | S | decomp Player_C.cpp |
| 3.7 | Creature class-level stats stop at 75 (harmless while creatures carry their own) | creatures/factory.d:124-133 | to 83 | M (data) | DB |
| 3.8 | Wintergrasp: no battle, timer, vehicles or Vault of Archavon gate | events/worldpvp.d | every 2.5 h | L | patch 3.0.2 + core |
| 3.9 | Strand of the Ancients, Isle of Conquest, Random Battleground, Dalaran Sewers, Ring of Valor (and Eye of the Storm, 2.4.3 audit 3.1) | instances/bgqueue.d:31-55 | BattlemasterList ids 9, 10, 11, 30, 32 | M (arenas) / L | DBC |
| 3.10 | The Dungeon Finder: no queue, proposal, roles or teleport | social/grouphandlers.d:281 | LFGDungeons.dbc 195 | L (stub S) | decomp |
| 3.11 | The calendar opens empty: only the pending count is answered; holidays and resets never show | session/queryhandlers.d:92-98 | `SMSG_CALENDAR_SEND_CALENDAR` | S (empty) / L | decomp Calendar.cpp |
| 3.12 | Achievements: an empty list at login; no criteria, earned or inspect (79 titles, 29 rewards, 22 quests gated) | protocol/login.d:104-121 | Achievement.dbc 1,817 | L | DBC |
| 3.13 | Raid binds per difficulty, extend lockout (0x292 retired), `MSG_SET_RAID_DIFFICULTY` | protocol/instance.d:35-43 | per (map, difficulty) | M (after 1.16) | DBC |
| 3.14 | Quest map POIs (`CMSG_QUEST_POI_QUERY` asked on every log update), completed-quests query, auto-launch | unhandled 0x1E3, 0x500, 0x187 | tdb335: 18,769 POIs | M | decomp QuestLog.cpp |
| 3.15 | Arena season world states (3191, 3901) | none | — | S | core |
| 3.16 | Currencies: emblems take bag space; the tab is empty | core/defines.d:119; updatefields.d:382, :1342-1345 | token slots 118–149, CurrencyTypes.dbc bits | M | decomp CurrencyTypes.cpp |
| 3.17 | Item refunds | none | 0x4B2–0x4B5 | M | decomp |
| 3.18 | Barber shop: the 15 chairs do nothing | objects/gameobjecthandlers.d:475 | `CMSG_ALTER_APPEARANCE` | M | decomp BarberShop.cpp |
| 3.19 | Disenchant in group loot rolls | protocol/loot.d:114; loothandlers.d:574 | mask 0x0F | M | decomp LootRoll.cpp |
| 3.20 | `SMSG_SOCKET_GEMS_RESULT`, `SMSG_ENCHANTMENTLOG` never sent | none | — | S | decomp |
| 3.21 | Recipe discoveries for 3.3.5a: migration 12's tables exist; the import brings none of TrinityCore's 347 rows (the Northrend ones need a skill value column) | import-trinity.py | — | S–M | core (data) |
| 3.22 | No threat display (`SMSG_THREAT_UPDATE` and friends) | none | — | M | decomp Unit_C.cpp |
| 3.23 | `SMSG_CLIENTCACHE_VERSION` never sent: the client keeps stale cached items, creatures and quests | none | — | S | core |
| 3.24 | Power bars step: regen flag 0x800, `UNIT_FIELD_POWER_REGEN_*` and `SMSG_POWER_UPDATE` unused | updatefields.d:162-168 | — | S–M | decomp; core |
| 3.25 | Timer world states get no server time (`CMSG_UI_TIME_REQUEST` unanswered) | unhandled 0x4F6 | u32 unix time | S | decomp CGWorldStateInfo.cpp |
| 3.26 | The channel pane (display list, watch, decline invite) | not in the enum | `SMSG_CHANNEL_LIST` | S | core |
| 3.27 | Main tank and assist (`MSG_PARTY_ASSIGNMENT`) | unhandled 0x38E | — | S | core |
| 3.28 | Companion dismiss, Mirror Image's looks, cancel growth aura | unhandled 0x48D, 0x401, 0x29B | — | S each | core |
| 3.29 | `SMSG_SPELL_FAILED_OTHER`: others see an interrupted cast bar run on | not in the enum | — | S | survey 2 #10 |
| 3.30 | `UNIT_FIELD_HOVERHEIGHT` never set: hovering creatures sit on the ground | updatefields.d:223; creatures/factory.d:230 | 1.0 by default | S | core |
| 3.31 | Retired numbers that block 3.3.5a messages a feature will need: 0x137, 0x147, 0x214, 0x21E, 0x297, 0x298, 0x299, 0x2BB; from the client 0x292, 0x296, 0x06B | session/opcodes.d:24-31 | un-retire per direction | — | core |
| 3.32 | Movement acks for orders we never send; no flight or swim spline speeds for creatures | protocol/movement.d:195-203 | — | S | decomp MovementShared.cpp |

Phasing **works** (recorded so it isn't redone): aura 261, `SMSG_PHASE_SHIFT_CHANGE`, visibility and aggro by phase,
and the data (5,274 creature and 1,808 object spawns outside phase 1; 32 of 90 phase spells in `area_spell`). Phase
changes from TrinityCore's SmartAI and C++ scripts are not imported.

## Earlier surveys

Fixed (read in the code): survey 1's raid-icon hang, arena roster, spellbook, action bars, group list, auction house,
mail, delete and name codes, meeting stone; survey 2's cast and spell packets, `SMSG_AURA_UPDATE`, talents info,
combat log, pet bar; survey 3's quest packets, quest marks, buy item, loot roll, enchantment slots; survey 4's summon
column, explored zones, level cap, battlefield status and arena scoreboard.

Still open, and folded in above: contact notes (2.31), main tank (3.27), the channel pane (3.26), login failure 8
(2.36), `SMSG_SPELL_FAILED_OTHER` (3.29), pet talents (3.2), runes (1.14), power regeneration (3.24), class masks
(1.10), quest POI (3.14), terrain (1.3), Death Knights (1.14), vehicles (1.15), the Dungeon Finder, calendar and
achievements (3.10–3.12).

## Checked and right

- The update-field table (every offset and size); none of the unhandled opcodes disconnects.
- gtCombatRatings and the crit tables for 11 classes; ratings at 80 (hit 32.79, crit 45.91, haste 32.79, expertise
  8.20, resilience 94.27, armor penetration 15.40 before the scalar).
- Armor reduction at 80 and its 75% cap; spell miss against +3 (17%) and players (13%).
- Health and mana regeneration; health and mana from stamina and intellect; player stats to 80; XP per level 70–79;
  quest XP from QuestXP.dbc; rested XP; the daily cap of 25.
- `CMSG_BUY_ITEM` and the item query layout; 12 enchantment slots; ItemExtendedCost.dbc's format; guild bank, mail
  with 12 items, auction durations and cuts; disenchanting's Northrend lists; skill caps from the DBC; stat types 37,
  38, 43–48.

## Not covered

- A live 3.3.5a client: everything here is from data, the decomp and TrinityCore.
- Spell, aura and pet packet layouts beyond the surveys; the client's spell queue and GCD.
- Pet scaling and pets' inheritance of hit, expertise and resilience; creature spell scaling.
- 3.x balance values inside rules kept from 2.4.3 (`classspells.d` constants), rank by rank.
- Northrend taxi flights, elevators and transports in motion; weather; holiday dates against Holidays.dbc.
- Profession perks (Toughness, Master of Anatomy), specialization quests, repair costs, auction search filters.
- Battleground honor amounts at 80; whether 3.3.5a still awards Marks of Honor; meeting stones' summoning.
- Whether 3.3.5a still has 1.12's 1% unavoidable spell miss and binary-spell rules.
