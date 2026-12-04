# The 3.3.5a plan

What the 3.3.5a build (`worldserver-wotlk`, `-version=ClientWotlk`) still needs, from the survey of 2026-12-03 in
docs/wotlk-survey/ (four areas, each from the 3.3.5a client's decompilation, baaronz/decomp, first, and TrinityCore's
`3.3.5` branch where it has no handler). The details, sources and confidence of every item are in the survey files;
this is the order to do them in. Done before the survey (docs/VERSIONS.md, "3.3.5a"): the login and session, movement,
update fields and update packets, splines, the client data formats, account data, character creation, names, gossip
quest lines, creature queries, liquid kinds, summon effects.

How the 3.3.5a client takes a bad packet (decomp `CDataStore`): a read past the end leaves the value unchanged and
marks the packet unfinished. It crashes when a misread count bounds a loop into a fixed array or an `alloca`, and hangs
when a handler reads "until finished" (raid target icons, pet spell cooldowns, dispel failures, aura updates). A
packet with no handler is dropped silently.

## Phase 1: crashes, hangs and what blocks play

| item | area (survey) | why |
|---|---|---|
| Quest details, offer reward, request items in 3.3.5a's layouts | 3 | crash: misread counts overrun stack arrays; any one-quest NPC opens them |
| Quest query response (65 numbers before the strings; clamp the texts) | 3 | crash, garbage quest log |
| Item query response (flags2, stat count, 2 damage entries, scaling, limit category, holiday) | 3 | corrupt item cache, crash; NPC weapons query it on sight |
| Raid target icon update: the setter's guid | 1 | client hang |
| Arena team roster: the `hasRatings` byte | 1 | crash (huge allocation) |
| Meeting-stone opcodes compiled out of 3.3.5a (they open the mailbox, put a cooldown on Auto Shot, disconnect on raid-lock extend) | 1 | wrong windows, disconnect |
| `SMSG_UPDATE_AURA_DURATION` (0x137) not sent: in 3.3.5a it is `SMSG_EQUIPMENT_SET_SAVED` | 2 | sent at every aura |
| Casting: `CMSG_CAST_SPELL`, `CMSG_PET_CAST_SPELL`, `CMSG_CANCEL_CAST`, `CMSG_USE_ITEM` read in 3.3.5a's order (cast count first, cast flags, trajectory tail, glyph slot) | 2 | every cast has a wrong spell id |
| Spell targets: locations with a packed transport guid, the new flag rules | 2 | ground-targeted spells; a short packet disconnects |
| `SMSG_SPELL_START`/`GO` header (cast count before the spell, flags u32, the destination byte) | 2 | no cast bars; casts never resolve |
| Cast results: `SMSG_CAST_FAILED` order and 3.3.5a's `SpellCastResult` numbers (all 78 differ) | 2 | every failure misread |
| Spellbook: `SMSG_INITIAL_SPELLS` u32 ids and u16 slots, learned/removed/superseded u32 | 1, 2 | the spellbook is garbage from login |
| Action buttons: the mode byte and 144 buttons; `CMSG_SET_ACTION_BUTTON` to 143 | 1, 2 | empty action bars |
| Buying: `CMSG_BUY_ITEM`(`_IN_SLOT`) with u32 vendor slot and count | 3 | buying is broken |
| `SMSG_GROUP_LIST` (roles, group guid, counter, flags as a set, difficulties) and party member stats (u32 health, u32 auras) | 1 | groups unusable |
| Melee: `SMSG_ATTACKERSTATEUPDATE` (overkill, u8 victim state, 3.3.5a's hit info bits: crits show as resists now) | 2 | combat display wrong |
| Quest log fields: 5 words a slot, 16-bit counters | 3 | quest log wrong from the second slot |
| Talents: `SMSG_TALENTS_INFO` (and learn preview) | 2, 4 | talent frame empty; only first ranks learnable |
| Auction hello's `enabled` byte, auction sell item array, mail list (count first, body inline, 7 enchantments, u32 count) | 1 | auction house and mail blocked |

## Phase 2: what shows wrong

- Auras: `SMSG_AURA_UPDATE` and `_ALL` (0x496/0x495): sent (`world/objects/shownauras.d`), not yet seen by a real
  client. Passive area auras, which the client also wants, are not sent. (2)
- Combat log: the layouts are 3.3.5a's (not yet seen by a real client); overkill, overhealing and a heal's absorbed part
  are sent as 0, and a periodic effect never as critical. (2)
- Quest giver markers and their bulk query: done, not yet seen by a real client. Left: the low-level daily and repeatable
  marks (3, 4), the quest complete message. (3)
- Character screen and query codes (delete, name errors, `/played`'s echo byte, the daily reset in the time reply): done,
  not yet seen by a real client. (1)
- Loot rolls (map id, count, all-passed order) and the stable list: done, not yet seen by a real client (another node's
  roll shows a count of 1).
- Equip errors (the level's place, "none") and item text by item guid: done, not yet seen by a real client.
- 12 enchantment slots for items (old rows are read): done, not yet seen by a real client.
- Loot's sole-looter byte; the game object reply's quest items (the fields, sent empty: the data is not imported): done,
  not yet seen by a real client.
- Guild bank list and log, `/ginfo`, petition query, GM ticket text, group invite, party-leader chat: done, not yet seen
  by a real client.
- Arena team fields, arena scoreboard (no matchmaking rating), auction lines: done, not yet seen by a real client.
- Arena charter purchase and list: done, not yet seen by a real client.
- Battleground status and list: done, not yet seen by a real client (no bracket levels, rewards or random battleground).
- Explored zones: 128 words (Northrend areas): done, not yet seen by a real client.
- Pets: `SMSG_PET_SPELLS` header and u32 cooldowns: done.
- Login stubs (no achievements, no equipment sets, 10-player raids, no calendar invitations): done, not yet seen by a
  real client.
- Multi-hop flights: `CMSG_ACTIVATETAXIEXPRESS` without total cost: done.

## Phase 3: rules and level 80

- Instance difficulty: four difficulties (10/25, normal/heroic) from MapDifficulty.dbc, a raid difficulty
  (`MSG_SET_RAID_DIFFICULTY`), spawn masks 1/2/4/8, binds per difficulty. (4)
- Level 80: the cap (80), arena level, and player XP, stats and exploration XP to 80 (TrinityCore's tables): done.
  Northrend's heroics open, at 80; honor by TrinityCore 3.3.5's rule. Left: the 25th combat rating (armor
  penetration), item stat types 38–48, the hybrid haste scaling table, and 3.3.5a's own coefficients, resets and procs
  files. (4)
- Spell modifiers: Spell.dbc's class mask columns and all 96 bits. (2)
- Totems (`SMSG_TOTEM_CREATED`), power regeneration fields the client predicts from. (2)
- New client data: the 16 tables of survey 4 (MapDifficulty, Vehicle, VehicleSeat, Achievement, SpellRuneCost, ...). (4)

## Phase 4: features and content

- Death knights: runes and runic power, the three rune packets, runes in cast packets, SpellRuneCost.dbc, class 6
  player creation, Ebon Hold (map 609) and its phasing (`SMSG_SET_PHASE_SHIFT`, phase masks). (2, 4)
- Vehicles: Vehicle/VehicleSeat.dbc, the create block's vehicle flag 0x80, `SMSG_PLAYER_VEHICLE_DATA`, spell clicks. (4)
- Dual specialization, glyphs, equipment sets, item refunds, barber shop, quest POI, completed quests query,
  achievements, calendar, the dungeon finder. (1, 2, 3, 4)
- Terrain: the extractor's 3.3.5a widths for Map/AreaTable/GameObjectDisplayInfo, the M2 collision offset (0xD8), MH2O
  liquids; then extract maps, vmaps and mmaps, Northrend among them. (4)
- The world database (the owner's choice): TBC-DB has no Northrend. CMaNGOS's wotlk-db is TBC-DB's schema family (small
  loader gaps); TrinityCore's is another schema (about 150 tables to translate, its scripts in C++). (4)
