# Client versions: 1.12 and 2.4.3

dmangos serves 1.12.1. Later clients (2.4.3, 3.3.5) are to be added beside it in this codebase (docs/PROTOCOL.md says
why and where the protocol's seam is). This document compares 1.12 and 2.4.3 where the seam has to hold them: the database
schemas the loaders read, and the game's rules. Nothing but 1.12 is implemented.

## The 2.4.3 client's data

The extractor reads a 2.4.3 client's archives too (`clientArchivesOf`: `expansion.MPQ` tells it; the DBC files are in
its locale's archives, `Data/<locale>/`): `extractor -i CLIENT -o OUTPUT -e 2` writes its 185 DBC files (Spell.dbc of
216 fields, the `gt*` tables of combat ratings, crit and regeneration), the primary source for 2.4.3's numbers. Its
terrain is not read yet.

## How a version is chosen

One build per client version: the world server's version is chosen when it is built (a build configuration), so its
update fields and opcodes stay compile-time constants and the 1.12 server stays as it is. The login server is one for
every version: it reads the client's build in its logon challenge and answers in that build's layout
(`protocol/grunt.d`: `isTbcBuild`).

Example configurations: `config/authserver.example.json` lets 1.12's builds, 2.4.3's 8606 and 3.3.5a's 12340 in;
`config/worldserver.example.json` is a 1.12 realm's, `config/worldserver-tbc.example.json` a 2.4.3 realm's (build
8606, the `tbc` databases, level 70, port 8086, cluster port 9001), `config/worldserver-wotlk.example.json` a 3.3.5a
realm's (build 12340, the `wotlk` databases, level 80, port 8087, cluster port 9002). Each is its own single-node
cluster, so the three run side by side.

## The rules seam

`static if (isTbc)` at the place that differs is cheap to write and hard to read later: the same version question is
answered in hundreds of places, and `isTbc`, true on 3.3.5a too, is easily read as "2.4.3 alone". What differs goes
in a table with one value for each version instead:

* **A rule of the game** (a limit, a coefficient, whether a rule exists) is a field of `Rules` (`rules.d`), with its
  source, and a value in each of the three tables there. Code reads `rules.maxLevel`, a compile-time constant. A
  formula stays where it was and takes its coefficients from the table; where the versions' formulas have nothing in
  common, the `static if` stays.
* **A value that is no rule** (a number on the wire, the layout of a client's file, a spell's id or flag) is
  `byVersion!(classic, tbc, wotlk)` (`clientversion.d`). Ids a version added to a list: `since(ClientVersion.tbc, [...])`.
* **A script** is compiled for every version where its ids are some older client's too, and says from which version
  it serves a spell: `@spellIds`, `@tbcSpellIds`, `@wrathSpellIds` (`content/worldquestspells.d`). Creature and
  object scripts need no guard: the world database names them. Only a module whose every id is 3.3.5a's alone stands
  whole in `static if (isWotlk)`. Before a spell is served on an older version, compare its effects in that version's
  Spell.dbc: an id may be another spell there.
* **A branch stays a `static if`** where a field, packet or type exists in one version only.

`tools/harness/versions-lint.py` counts each module's version tests outside the seam; the record only goes down.

## Where 2.4.3 stands

| step | state |
|---|---|
| its data (DBC files) | extracted (above) |
| login and realm list | spoken (`ServerLogonProofTbc`, `ServerReconnectProofTbc`, `ServerRealmListTbc`); build 8606 in `allowed_builds` lets it in |
| world handshake (header encryption, auth response, characters) | begun in the `worldserver-tbc` build (`dmangos.clientversion.isTbc`): its header key (`tbcHeaderKey`), the expansion in the auth response, the enchantment in each slot of the character list (0 until 2.4.3's enchantments are loaded); check.sh compiles it |
| entering the world (update fields, movement, login packets) | begun: 2.4.3's field table (`tbcUpdateFields`, CMaNGOS-tbc's 399 rows), chosen with the build; the movement flags that moved, the second flags byte, the pitch when flying, the flight speeds and their orders' opcodes; the create block's flags (low and high guid) and speed order; combo points by their own packet; honor's fields (2.4.3 has no weekly ranks: kills and honor of today and yesterday shown, its own honor system not built) |
| login packets | 2.4.3's: 132 action buttons, 128 factions, the area in the world states, the contact list (friends and ignored in one, on 1.12's friend list number), and its own: the dungeon and instance difficulty, the feature status, the spells to unlearn; the spline packets are 1.12's |
| a client in the world | the 2.4.3 world server starts on the 2.4.3 data and TBC-DB, and a headless 2.4.3 client (the load generator built for 2.4.3) logs in, makes a character and enters the world: check.sh's full run does it (`tools/harness/tbc-login.sh`) when the 2.4.3 data and database are there. A real 2.4.3 client (2026-12-02): logs in, creates a character, enters the world, moves, sees creatures, chats and runs commands. What it took beyond the bot: the character screen's result codes, the item query, the chat layout and types, the realm split, the opcode range, the time sync |
| opcodes | one enum: of 1.12's 580, 575 have 2.4.3's number; `SMSG_DEFENSE_MESSAGE` differs; 2.4.3's own added as they are used |
| its data loaded (DBC layouts, a 2.4.3 world database) | the DBC files: every table the server reads has its 2.4.3 format (`isTbc ? ... : ...`, 34 of 45 changed: columns moved, 16 locales; the race's starting taxi mask has no column, `z`), each checked against the 2.4.3 file; check.sh loads the 2.4.3 data with them (`tools/tbcdata.d`) when it is there. The world database: CMaNGOS's TBC-DB (`sql/local/tbcmangos.sql.gz`, 184 tables) imports into the harness (`DMANGOS_CLIENT_VERSION=2.4.3`: `tbcmangos`). Its `spell_template` is empty: 2.4.3's spells are the client's Spell.dbc (216 fields), which the 2.4.3 build reads instead (`dmangos.world.spells.tbcspells`: each record as the row a `spell_template` query would read, by CMaNGOS-tbc's column numbers; the school from its mask, the family flags from two columns); `tools/tbcdata.d` converts all 28,315. The world database's other tables (2.4.3's schema: `Civilian`, the ghost entrances, `spell_facing`) are next |

## 3.3.5a: the groundwork

The `worldserver-wotlk` build configuration (version identifier `ClientWotlk`; `dmangos.clientversion.isWotlk`) serves
3.3.5a, build 12340, once it is more than groundwork; check.sh compiles it. Its references, in order (the owner's
choice): the client's own data; baaronz/decomp, a decompilation of the 3.3.5a client (Wow.exe 12340); wowdecomp15595
(a 4.3.4 client's, whose `#`-tagged functions are 3.3.5a's); TrinityCore's `3.3.5` branch. No 3.3.5a client is on the
machine yet.

`isTbc` is true for 3.3.5a too: what 2.x brought, 3.3.5 keeps, and the code asks `isWotlk` where 3.3.5 changed it.

| part | where it stands |
|---|---|
| version switch | done: `ClientVersion.wotlk`, `clientBuild` 12340, expansion 2 |
| opcodes | 3.3.5a keeps the numbers of nearly every opcode the server uses (589 of 643 the same name and number in TrinityCore's Opcodes.h, 36 more the same number under another name); 17 are one higher from the ready check's on (`isWotlk ?`), and the count is 0x51F. These 1.12 and 2.4.3 numbers are other opcodes in 3.3.5a, to be replaced as their features come: the meeting stone's (0x292 to 0x299, 0x2BB), `SMSG_SET_REST_START` (0x21E), `SMSG_ATTACKSWING_NOTSTANDING` (0x147), `SMSG_GAMEOBJECT_SPAWN_ANIM_OBSOLETE` (0x214), `SMSG_IGNORE_LIST` (0x06B) |
| login (header encryption, auth, realm list, characters) | done, from the client's decompilation: RC4 with the first 1024 bytes dropped, each direction keyed by HMAC-SHA1 of the session key under its seed (`crypt.d`); the 5-byte server header for a body over 0x7FFF bytes; the auth challenge's proof-of-work fields and the session's later fields; the counted addon list and the reply's banned-addon count; build 12340 at the login server and the realm; the character list's 23 slots. `tools/harness/tbc-login.sh wotlk` (a check stage) logs a 3.3.5a load-generator bot in on the 2.4.3 data and databases: authenticated, a character made, in the world |
| movement | done, from the client's decompilation (`CMovementStatus`, `CGUnit_C::BuildMovementUpdate`): 2.4.3's flag values; 16-bit second flags; a packed transport guid, then a seat and, with interpolated movement, a second clock; the pitch also when pitching is always allowed; every move and acknowledgement the client sends names its mover first, packed (`ClientMove`). The 3.3.5a check stage's bot moves, and two bots see each other's moves relayed |
| update fields | done, generated from the client's decompilation (its `CGObjectData` ... `CGCorpseData` layouts, each member at its offset: tools/genwotlkfields.py) into `wotlkUpdateFields`; every block ends where TrinityCore's does (unit 0x94, player 0x52E, item 0x40, container 0x8A, game object 0x12). Names are 2.4.3's where 3.3.5a keeps the field. What 3.3.5a packs into one slot (a game object's state, type, art kit, animation progress, dynamic flags) are views (`UpdateField.part`), so the code names them alike in every version; what it tells the client another way (a game object's, a corpse's, a dynamic object's position, facing and rotation) the server keeps past the client's fields (`Visibility.serverOnly`; the update encoder stops at the client's last field). A creature's held items are entries; a player's visible items an entry and its two enchantments; an item's text id is the item's own. Not yet: auras (3.3.5a has no aura fields: `SMSG_AURA_UPDATE`) |
| update packets | done, from the client's readers (`Packet_SMSG_UPDATE_OBJECT`, `CClientObjCreate::Get`, `CClientMoveUpdate`, `CMoveSpline`): no "has transport" byte after the count; 16-bit update flags; a ninth speed (the pitch rate); a game object's rotation packed (flag 0x200; the packing, done in the client's engine, as TrinityCore's); the create block's spline with its duration factors, vertical acceleration, effect start, the points as they are and the spline mode. `SMSG_MONSTER_MOVE` has a byte after the guid; the spline flags are renumbered (`wireSplineFlags`). The 3.3.5a check stage's bot reads every update packet as the client's readers do and fails on a misread |
| DBC formats | done for the 22 tables whose layout changed, each from the client's record definition (baaronz/decomp `WoW/Source/DB/Rec/*Rec.h`; a localized string 17 columns) and checked against the client's files (enUS, build 12340, extracted with the extractor's 3.3.5a archive order to ~/dmangos-server/data-3.3.5a): 24 outfit items, no training points, two talent category masks, the pet talent category, no multimap or reset columns in Map.dbc (3.3.5a's resets are in MapDifficulty.dbc), four liquids per area, a hostile and a friendly spell range, an enchantment's charges and source item. Spell.dbc's 234 columns from `SpellRec` (no dice fields left). A check stage loads the 3.3.5a data when it is there (`WOTLK_CLIENT_DATA`): 21 races, 10 classes, 135 maps, 49,839 spells. LiquidType's type is 3.3.5a's sound bank (0 water, 1 ocean, 2 magma, 3 slime): to map when 3.3.5a's terrain is extracted |
| terrain, other packets | not yet: 3.3.5a's maps (its ADT liquids differ), and the packets the client reads differently |

## The database schemas

**Source.** CMaNGOS's base schemas: `sql/base/mangos.sql` and `sql/base/characters.sql` of mangos-classic and of
mangos-tbc (their `master` branches, fetched 2026-12-01), compared column by column on the tables dmangos reads.
dmangos's own tables (`dmangos_*`) are the same for every version and are not listed.

### The world database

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

### The character database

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

## The rules

What changed in the game's general rules between 1.12.1 and 2.4.3, from the official patch notes of 2.0.1 to 2.4.3
(warcraft.wiki.gg's archive of them, `https://warcraft.wiki.gg/wiki/Patch_2.0.1` and so on; its 2.0.1 to 2.0.10 text
matches Blizzard's own pages on archive.org word for word), gathered 2026-12-01. Class spells and talents, items and
places are left out. Each change names the rule of ours it touches, as docs/RULES-AUDIT.md names it: those are the
rules a 2.4.3 realm chooses differently. Every rule in RULES-AUDIT.md is otherwise taken from a 1.12 source (the 1.12
data, Classic Era's data or measurements of it, or 1.12 research), so it holds for 1.12 only until a 2.x source says
it is unchanged.

**The notes give directions, not numbers.** Blizzard's own known issues for 2.0.1 say its notes "were not entirely
correct", and none of them gives a formula. The numbers (rating conversions, resilience, the 2.4 regeneration, honor
per kill, arena points) need another primary source: the 2.4.3 client's game tables (`gtCombatRatings.dbc`,
`gtOCTRegenMP.dbc` and the like) or its interface code.

| area | patch: change | our rule (RULES-AUDIT.md) |
|---|---|---|
| combat | 2.0.1: percentages on items become ratings, worth at level 60 what they were | stat sources of `combat.d`'s chances (new: ratings by level) |
| combat | 2.0.1: resilience: less chance to be crit, less crit damage; 2.2.0 also less DoT damage; 2.4.0 also less mana drained | `combat.d:critChance`, `calculateMeleeDamage`, `spellhandlers.d:critDamage`, periodic ticks, mana drain (new) |
| combat | 2.0.1: weapon skill no longer lessens glancing damage | `combat.d:glanceAmount` |
| combat | 2.0.1: +0.1% crit a point of weapon skill against creatures above the player's level | `combat.d:critChance` |
| combat | 2.0.1: rage from damage dealt normalized by weapon speed | `combat.d:rageReward` |
| combat | 2.1.0: glancing far rarer against targets near the player's level | `combat.d:glanceChance` |
| combat | 2.1.0: a critical strike no longer raises the chance to break crowd control; targets over 60 break it slightly more | crowd control's break on damage |
| combat | 2.3.0: expertise (0.25% less dodge and parry a point, melee only) replaces weapon skill rating; racial weapon skills become +1% crit | `combat.d:dodgeChance`, `parryChance`, racial weapon skill |
| combat | 2.3.0: healing reduction also lessens health drains | leech (`auraapplication.leechTick`) |
| combat | 2.4.0: spells cast by items use the player's level, not the item's | item spells' caster level |
| combat | 2.0.7, 2.1.0, 2.2.0: haste rating's worth changed twice and returned to launch's; 2.1.0 spell haste speeds channels; 2.4.0 spell haste shortens the global cooldown to at least 1 s, and others' percentage haste buffs no longer stack | `auras.d:attackTimeFactor` / `castTimeFactor`, global cooldown, aura stacking |
| experience | 2.3.0: less experience needed for levels 11 to 59; more from quests of levels 30 to 60 | `player_xp_for_level` (data), `quests.d:questXp` |
| stats/regen | 2.4.0: mana from spirit rises with intellect (no formula given) | spirit regeneration |
| stats/regen | 2.2.0: a change of regeneration rate pays the part tick at the old rate and restarts the tick | regeneration ticks |
| honor | 2.0.1: the ranks end; honor is a currency (daily until 2.4.0, then at once), marks a second one; the highest rank stays as a title | every honor rule (`combat/honor.d`, `honorweek.d`) |
| honor | 2.0.1: crowd control lasts at most 12 s in PvP, with a heartbeat resist | `auras.d:setHeartbeatResist`, aura durations against players |
| honor | 2.4.0: no diminishing honor for repeat kills; none for a victim with resurrection sickness or 50 deaths in the battleground | honor per kill |
| honor | 2.4.3: a battleground invitation lasts 80 s (was 120) | battleground invitation timer |
| creatures | 2.1.0: taunts give the right threat under crowd control; 2.4.3: a creature out of a stun prefers the highest threat it last had | `creatures/ai.d` threat and target choice |
| creatures | 2.3.0: flying and ground units see each other at any altitude | aggro range in height |
| creatures | 2.4.0: incorporeal undead and mechanicals take bleeds; elementals not immune to poison and disease | creature immunities by type |
| pets | 2.0.1: pets take a share of the owner's armor, spell damage, resistances, attack power and stamina (no shares given) | pet stats |
| pets | 2.1.0: kill-triggered effects also when the pet kills | `procs.d:procEventMatches` |
| spells | 2.0.1: low ranks get less spell power when cast by high levels (downranking); DoTs, HoTs and channels a higher share | `spells/casting.d:bonusCoefficient` (docs/FORMULAS.md "No downranking penalty above level 20") |
| spells | 2.0.1: HoTs of different casters stack; buffs on low levels take the rank that fits | aura stacking (`auras.d`) |
| spells | 2.1.0: elixirs in two kinds, battle and guardian, one of each | aura stacking |
| reputation | 2.1.0: less reputation from outdoor kills in raids over five; 2.3.0: discounts at every rank above neutral (5, 10, 15, 20%) | reputation per kill, vendor prices |
| loot | 2.4.0: a player may pass on loot and then takes no turn | group loot turns |
| professions | 2.0.1: disenchanting needs skill by the item's level; 2.1.2: skinning never fails at full skill; 2.4.2: 23-hour cooldowns 20 h, 4-day ones 3 days 20 h | disenchant, skinning, profession cooldowns |
| other | 2.1.3: read mail kept 30 days (was 3); 2.4.3: apprentice riding at level 30 for 35 g (was 40, 90 g) | mail expiry, riding |

**Wiki only (not in the notes):** the debuff limit 16 → 40 (2.0.1, "Debuff" history); the armor formula above level 59,
`A/(A + 467.5L − 22167.5)` (taken from the 5.0.4 client); the 2.3.0 auction lengths of 12, 24 and 48 hours.

**No 2.x note found** (a 2.4.3 realm keeps 1.12's until a source says otherwise): parry haste, crushing blows, the
dual-wield miss, cast pushback, aggro radius, leash and evade, the mob experience formula, rested experience, pet
loyalty, training points and happiness, the auction house cut, repair costs, raid lockouts, resurrection sickness,
fall damage, the five-second rule.
