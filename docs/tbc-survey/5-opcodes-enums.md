# 5. Opcode coverage and wire-enum renumbering (2.4.3 vs our code)

Method (mechanical, scripts in `scratchpad/s5scripts/`):
- Our `Opcode` enum parsed from `source/dmangos/world/session/opcodes.d` (595 members, both the 1.12 and the
  `isTbc` value of each); CMaNGOS-tbc and CMaNGOS-classic `src/game/Server/Opcodes.h` (enum) and `Opcodes.cpp`
  (`opcodeTable`: name, status, handler) parsed; diffed by name and by number.
- Handled set: every `@Handles(...)` in `source/dmangos` (271 names incl. arrays), plus `movementOpcodes` (all
  `MSG_MOVE_*` but the excluded list) and `speedAckOpcodes` (8 in the 2.4.3 build) expanded → 296 opcodes.
- Enums: every D enum (279, outside tests/content) parsed with implicit values and `isTbc ? a : b` evaluated; every
  C++ enum in ~60 CMaNGOS-tbc/classic headers + handler .cpp files parsed. Each of our wire enums was mapped to its
  CMaNGOS enum; for each of our members, the classic name(s) with our 1.12 value were looked up, and their tbc value
  compared to our 2.4.3-build value. Doubtful ones cross-checked in OregonCore (`SharedDefines.h`, `Player.h`,
  `Group.h`, `QuestDef.h`, `Unit.h`, `Item.h`, `WorldSession.h`, `ObjectGuid.h`).
- Repo working tree was read as it is now (uncommitted changes to opcodes.d etc. included). Nothing in the repo
  was modified.

---

## 1. Opcode enum numbering (ours vs CMaNGOS-tbc `Opcodes.h`)

**Every one of our 595 opcode names has the same number in 2.4.3 as in our 2.4.3 build, except the four below.**
Classic→tbc, the only renumbering among the 1.12 range (0x000–0x33B) is `SMSG_DEFENSE_MESSAGE` (0x33B→0x33A),
which we already have under `isTbc`. All 14 "2.4.3's own" entries we added (0x329, 0x33B, 0x37E, 0x380–0x384,
0x38B, 0x38C, 0x390, 0x391, 0x39D, 0x3C8, 0x41D) match CMaNGOS-tbc. `numMessageTypes` 0x424 matches `NUM_MSG_TYPES`.

Names we have that 2.4.3 lacks (number reused with a different meaning):

- **SMSG_IGNORE_LIST (0x06B)**: ours is `opcodes.d` `SMSG_IGNORE_LIST = 0x06B`, built in `protocol/social.d:61`
  (`ignoreList`). In 2.4.3, 0x06B is **CMSG_SET_CONTACT_NOTES**, a client→server opcode (`Opcodes.cpp` 0x06B,
  `HandleSetContactNotesOpcode`). The ignore list now goes inside `SMSG_CONTACT_LIST`. Today the only sender is
  `world/social/package.d:137`, under `static if (!isTbc)`, so nothing sends it in the 2.4.3 build. `teleport.d:760`
  and `inworld.d:1031` list it in an opcode set as a bare name (looks like test/expectation code).
  **Impact**: harmless now, a trap later. Rename it or put it under `!isTbc` in the enum. **Size**: S
- **SMSG_FRIEND_LIST / CMSG_FRIEND_LIST (0x067 / 0x066)**: these are `SMSG_CONTACT_LIST` / `CMSG_CONTACT_LIST` in
  2.4.3. We send the 2.4.3 layout under the old name (`protocol/social.d:107-133`, `contactList`), so the wire is
  right. Our handler `world/social/package.d:170` takes no body. The 2.4.3 client sends `uint32 flags`
  (`HandleContactListOpcode`), which dispatch ignores because the handler has no parameter (see `net/dispatch.d`).
  **Impact**: harmless (naming only). **Size**: S
- **CMSG_MEETINGSTONE_LEAVE (0x293)**: in the 2.4.3 header this is `SMSG_MEETINGSTONE_LEAVE` (server→client). The
  table still names it `CMSG_MEETINGSTONE_LEAVE` with `Handle_NULL`. Our handler is
  `world/objects/gameobjecthandlers.d:263`. The 2.4.3 client never sends it. **Impact**: harmless (dead handler).
  **Size**: S
- **CMSG_TOGGLE_HELM / CMSG_TOGGLE_CLOAK (0x2B9/0x2BA)**: same numbers. Only the tbc table calls them
  `CMSG_SHOWING_HELM/CLOAK`, and the header keeps the TOGGLE names. **Impact**: identical.
- **0x14F**: the classic `SMSG_PLAYER_COMBAT_XP_GAIN_OBSOLETE` is `SMSG_SPELLBREAKLOG` in 2.4.3. We don't use either.

2.4.3 names we lack: 469 of CMaNGOS-tbc's 1060 names are not in our enum. 247 of them also exist in 1.12, so they
are not 2.4.3-specific. The 238 opcodes new in 2.4.3 are listed in the appendix, with which ones CMaNGOS-tbc
handles.

---

## 2. Client→server opcodes that CMaNGOS-tbc handles (real handler) and we have no `@Handles` for

Unhandled opcodes are ignored: `world/session/package.d:790` logs a `trace` and does nothing, with no disconnect.
So none of these crashes anything. They are missing features. "Body" is what the CMaNGOS-tbc handler reads.

### Flying (new in 2.4.3)
| op | name | purpose | body | size |
|---|---|---|---|---|
| 0x345 | CMSG_MOVE_SET_CAN_FLY_ACK | ack of SMSG_MOVE_SET_CAN_FLY / UNSET (flying mount aura) | guid, counter u32, MovementInfo, u32 applied | M (needs the SMSG_MOVE_SET/UNSET_CAN_FLY order 0x343/0x344 + aura 201 SPELL_AURA_FLY) |
| 0x346 | CMSG_MOVE_SET_FLY | movement: begins/ends flying | MovementInfo | S (add to `movementOpcodes`) |
| 0x359 | MSG_MOVE_START_ASCEND | movement | MovementInfo | S (add to enum → auto-routed by `movementOpcodes`) |
| 0x35A | MSG_MOVE_STOP_ASCEND | movement | MovementInfo | S |
| 0x3A7 | MSG_MOVE_START_DESCEND | movement | MovementInfo | S |
| 0x38D | CMSG_MOVE_CHNG_TRANSPORT | movement: boarded/left a transport | MovementInfo | S |

Note: `static assert(movementOpcodes.length == 21)` (`opcodes.d`) will need bumping when these are added.

### Arena (new)
0x34B CMSG_ARENA_TEAM_QUERY (u32 teamId, S), 0x34D CMSG_ARENA_TEAM_ROSTER (u32 teamId, S),
0x34F CMSG_ARENA_TEAM_INVITE (u32 teamId, cstring name, M), 0x351 CMSG_ARENA_TEAM_ACCEPT (empty),
0x352 CMSG_ARENA_TEAM_DECLINE (empty), 0x353 CMSG_ARENA_TEAM_LEAVE (u32), 0x354 CMSG_ARENA_TEAM_REMOVE (u32,
cstring), 0x355 CMSG_ARENA_TEAM_DISBAND (u32), 0x356 CMSG_ARENA_TEAM_LEADER (u32, cstring),
0x358 CMSG_BATTLEMASTER_JOIN_ARENA (guid, u8 slot 0/1/2 = 2v2/3v3/5v5, u8 asGroup, u8 rated: 217-line handler),
0x377 MSG_INSPECT_ARENA_TEAMS (guid). Arena team creation goes through the petition opcodes (CMSG_PETITION_BUY with
the arena charter index), which we handle for guilds only. Together: **L** (teams, ratings, points, queues, 3 maps,
arena BG type ids 4–8).

### Guild bank (new)
0x3E5 CMSG_GUILD_BANKER_ACTIVATE (guid, u8), 0x3E6 CMSG_GUILD_BANK_QUERY_TAB (guid, u8 tab, u8), 0x3E8
CMSG_GUILD_BANK_SWAP_ITEMS (guid, u8 bankToBank, then two variable layouts: 104-line handler), 0x3E9
CMSG_GUILD_BANK_BUY_TAB (guid, u8), 0x3EA CMSG_GUILD_BANK_UPDATE_TAB (guid, u8, cstring name, cstring icon), 0x3EB
CMSG_GUILD_BANK_DEPOSIT_MONEY (guid, u32), 0x3EC CMSG_GUILD_BANK_WITHDRAW_MONEY (guid, u32), 0x3ED
MSG_GUILD_BANK_LOG_QUERY (u8 tab), 0x3FC MSG_GUILD_PERMISSIONS (empty; the client asks for its rank rights and bank
withdraw limits), 0x3FD MSG_GUILD_BANK_MONEY_WITHDRAWN (empty), 0x3FE MSG_GUILD_EVENT_LOG_QUERY (empty: the guild
event log UI is new in 2.4), 0x409 MSG_QUERY_GUILD_BANK_TEXT (u8), 0x40A CMSG_SET_GUILD_BANK_TEXT (u8, cstring).
Together: **L**. `MSG_GUILD_PERMISSIONS` and `MSG_GUILD_EVENT_LOG_QUERY` are sent by the guild UI even without a
bank, so they could be done first (**S/M**).

### Gems / socketing (new)
0x347 CMSG_SOCKET_GEMS (item guid, 3 × gem guid: 158-line handler). Needs the socket enchant slots (see §5
EnchantmentSlot) and gem item class 3. **M/L**

### LFG (2.4.3's own looking-for-group, not the meeting stones)
0x1FF MSG_LOOKING_FOR_GROUP (u32 type, u32 entry, u32 unk: the LFG list query), 0x200 CMSG_SET_LOOKING_FOR_GROUP
(u32 slot, u32 data), 0x35C CMSG_LFG_SET_AUTOJOIN (empty, STATUS_AUTHED), 0x35D CMSG_LFG_CLEAR_AUTOJOIN (empty),
0x35E CMSG_LFM_SET_AUTOFILL (empty, STATUS_AUTHED), 0x35F CMSG_LFM_CLEAR_AUTOFILL (empty), 0x360
CMSG_ACCEPT_LFG_MATCH, 0x361 CMSG_DECLINE_LFG_MATCH, 0x362 CMSG_CANCEL_PENDING_LFG (all empty in CMaNGOS-tbc), 0x363
CMSG_CLEAR_LOOKING_FOR_GROUP, 0x364 CMSG_CLEAR_LOOKING_FOR_MORE (empty), 0x365 CMSG_SET_LOOKING_FOR_MORE (u32 data),
0x366 CMSG_SET_LFG_COMMENT (cstring). In 1.12 these numbers have no handler (classic table: Handle_NULL). Our meeting
stone queue (`world/social/meetingstone.d`) is the 1.12 system. **L** (or **S** to stub: the auto-join/fill ones
are sent around login; ignoring them is fine).

### Titles
0x374 CMSG_SET_TITLE (i32 title id: CharTitles.dbc bit; -1 = none). **S** for the handler, **M** with
`PLAYER_CHOSEN_TITLE` / `PLAYER__FIELD_KNOWN_TITLES` and SMSG_TITLE_EARNED (0x373).

### Voice chat (new; the client sends some unprompted)
0x3AF CMSG_VOICE_SESSION_ENABLE (u8, u8; STATUS_AUTHED: sent at login), 0x3D2 CMSG_SET_ACTIVE_VOICE_CHANNEL (u32,
cstring; STATUS_AUTHED), 0x3D5 CMSG_CHANNEL_VOICE_ON (empty). CMaNGOS-tbc only reads and drops them. **S**: add
no-op handlers. This mainly removes trace noise, and SMSG_FEATURE_SYSTEM_STATUS already says voice is off.

### Channels (new UI queries)
0x3D1 CMSG_CHANNEL_DISPLAY_LIST (cstring channel: same reply as CMSG_CHANNEL_LIST), 0x3D3
CMSG_GET_CHANNEL_MEMBER_COUNT (cstring; reply SMSG_CHANNEL_MEMBER_COUNT 0x3D4), 0x3EE CMSG_SET_CHANNEL_WATCH
(cstring; CMaNGOS-tbc does nothing). **S** each.

### Quests
0x416 CMSG_QUESTGIVER_STATUS_MULTIPLE_QUERY (empty): the 2.4.3 client asks for the status of every visible quest
giver (minimap/overhead "!"/"?"). The reply is SMSG_QUESTGIVER_STATUS_MULTIPLE (0x417: u32 count, then guid + u8
status each). **S/M**. Probably the most visible gap in this list, together with the DialogStatus renumber in §5.
0x187 CMSG_QUESTGIVER_QUEST_AUTOLAUNCH (empty; also unhandled for 1.12).

### Instances / dungeon difficulty
0x329 MSG_SET_DUNGEON_DIFFICULTY (u32 mode): the client asks for heroic/normal. We only send this opcode
(`protocol/login.d`). **M** (heroic mode: InstanceTemplate per difficulty, binds, reset method enum, see §5).

### Pets, totems, mounts, enchants
0x413 CMSG_TOTEM_DESTROYED (u8 slot: right-click a totem icon), **S**. 0x375 CMSG_CANCEL_MOUNT_AURA (empty: the
dismount button), **S**. 0x379 CMSG_CANCEL_TEMP_ENCHANTMENT (u32 slot), **S**. 0x400 CMSG_GET_MIRRORIMAGE_DATA (guid;
Mirror Image is a 3.x spell, unused in 2.4.3 content), skip.

### Groups, raid, PvP
0x38E MSG_PARTY_ASSIGNMENT (u8 role 0 = main tank / 1 = main assist, u8 apply, guid), **S/M** (a group update flag,
SMSG_REAL_GROUP_UPDATE). 0x3C5 MSG_RAID_READY_CHECK_FINISHED (empty: the leader's ready check timed out), **S**.
0x3E3 CMSG_REPORT_PVP_AFK (guid), **S/M**. 0x408 CMSG_OPT_OUT_OF_LOOT (u32; STATUS_AUTHED: the "pass on loot"
option), **S**.

### Misc new
0x3B4 CMSG_COMMENTATOR_ENABLE (u32), skip. 0x3C6 CMSG_COMPLAIN (u8 type + variable: report spam), **S** (ack with
SMSG_COMPLAIN_RESULT). 0x389 CMSG_SET_TAXI_BENCHMARK_MODE (u8; STATUS_AUTHED), **S** no-op. 0x418
CMSG_SET_PLAYER_DECLINED_NAMES (Russian clients only), skip. 0x40C CMSG_GRANT_LEVEL, 0x41F CMSG_ACCEPT_LEVEL_GRANT,
0x40D CMSG_REFER_A_FRIEND (Recruit-a-Friend), skip. 0x06B CMSG_SET_CONTACT_NOTES (guid, cstring note: friend notes
are new in 2.x; needs storage and the note in SMSG_CONTACT_LIST), **S/M**.

### Also unhandled in our 1.12 build (not 2.4.3-specific; CMaNGOS handles them in both versions)
0x04A CMSG_PLAYER_LOGOUT (empty), 0x064 CMSG_WHOIS (cstring), 0x0FB CMSG_NEXT_CINEMATIC_CAMERA, 0x0FC
CMSG_COMPLETE_CINEMATIC (empty: the new races' intro cinematics make these matter more in 2.4.3), 0x13E
CMSG_SET_TARGET_OBSOLETE (guid), 0x27A CMSG_FAR_SIGHT (u8), 0x29B CMSG_CANCEL_GROWTH_AURA, 0x2C1 MSG_PETITION_RENAME
(guid, cstring), 0x2CE CMSG_MOVE_TIME_SKIPPED (guid, u32; we handle MSG_MOVE_TIME_SKIPPED 0x319, which CMaNGOS marks
Handle_NULL in both), 0x2D1 CMSG_MOVE_NOT_ACTIVE_MOVER (guid, MovementInfo), 0x2E7 CMSG_WARDEN_DATA, 0x32A
CMSG_GMSURVEY_SUBMIT.

Also 0x406 CMSG_KEEP_ALIVE: the 2.4.3 client sends it periodically. CMaNGOS-tbc treats it like CMSG_PING
(`Handle_EarlyProccess`, ignored). We ignore it too, but with a trace line each time. **S**: no-op handler.

---

## 3. Our `@Handles` opcodes that 2.4.3 lacks or the 2.4.3 client never sends

Checked: every handled opcode's 2.4.3 table entry. All have a real handler in CMaNGOS-tbc except:

- **CMSG_MEETINGSTONE_JOIN (0x292)**: `gameobjecthandlers.d:246`. CMaNGOS-tbc has `Handle_NULL`: 2.4.3 meeting
  stones are summoning stones and there is no join. Dead in the 2.4.3 build. **Impact**: harmless. **Size**: S (put
  under `!isTbc`).
- **CMSG_MEETINGSTONE_LEAVE (0x293)**: `gameobjecthandlers.d:263`. A server opcode in 2.4.3 (§1). Dead. S.
- **CMSG_MEETINGSTONE_INFO (0x296)**: `gameobjecthandlers.d:272`. Still sent by the 2.4.3 client, but CMaNGOS-tbc
  only logs it (`CharacterHandler.cpp` `HandleMeetingStoneInfoOpcode` is empty). Our reply,
  SMSG_MEETINGSTONE_SETQUEUE with our 1.12 `QueueStatus`, carries 1.12 semantics; 2.4.3's values mean other things
  (§5 QueueStatus). **Impact**: wrong display at most. **Size**: S (don't reply in 2.4.3).
- **CMSG_FRIEND_LIST (0x066)**: fine, it is CMSG_CONTACT_LIST (§1).
- CMSG_AUTH_SESSION, CMSG_PING: `Handle_EarlyProccess` in CMaNGOS. They are real, just special-cased.

No other `@Handles` opcode is missing from or obsolete in 2.4.3.

---

## 4. Server opcodes we send: beyond 1.12's range, or renamed

Checked: every `Opcode.SMSG_*` / `Opcode.MSG_*` named anywhere in `source/dmangos` (317 references) against the
2.4.3 table at our 2.4.3-build number.

- Beyond 1.12's range (>0x33B), all with the correct 2.4.3 number and all sent only from 2.4.3-only code paths:
  SMSG_INSTANCE_DIFFICULTY 0x33B, MSG_MOVE_SET_FLIGHT_SPEED 0x37E, MSG_MOVE_SET_FLIGHT_BACK_SPEED 0x380,
  SMSG_FORCE_FLIGHT_SPEED_CHANGE 0x381, SMSG_FORCE_FLIGHT_BACK_SPEED_CHANGE 0x383, SMSG_REALM_SPLIT 0x38B,
  SMSG_TIME_SYNC_REQ 0x390, SMSG_UPDATE_COMBO_POINTS 0x39D, SMSG_FEATURE_SYSTEM_STATUS 0x3C8,
  SMSG_SEND_UNLEARN_SPELLS 0x41D. MSG_SET_DUNGEON_DIFFICULTY 0x329 is inside the 1.12 range and also exists in 1.12.
- Renamed: SMSG_FRIEND_LIST (=SMSG_CONTACT_LIST, right layout in the 2.4.3 build), SMSG_IGNORE_LIST (gone; not sent
  in the 2.4.3 build), SMSG_DEFENSE_MESSAGE (renumbered, already handled).
- SMSG_GAMEOBJECT_SPAWN_ANIM_OBSOLETE (0x214): same name and number in both; the "obsolete" is in both.
- Every other server opcode we send has the same name and number in 2.4.3, and CMaNGOS-tbc lists it as
  `Handle_ServerSide`. **Layouts are not checked here; they are other slices.**
- 2.4.3 server opcodes that 2.4.3 servers send and we never do (with a feature behind them): SMSG_MOTD 0x33D
  (2.4.3 sends the MOTD as its own packet, not as a system chat line), SMSG_MOVE_SET/UNSET_CAN_FLY 0x343/0x344,
  SMSG_SPLINE_SET_FLIGHT_SPEED 0x385, SMSG_TITLE_EARNED 0x373, SMSG_ARENA_* , SMSG_LFG_*, SMSG_GUILD_BANK_LIST 0x3E7,
  SMSG_INIT/SET/CLEAR_EXTRA_AURA_INFO 0x3A3–0x3A6 (the target's debuff durations), SMSG_INSPECT_TALENT 0x3F3,
  SMSG_LOOT_LIST 0x3F8, SMSG_TOTEM_CREATED 0x412, SMSG_QUESTGIVER_STATUS_MULTIPLE 0x417, SMSG_DISMOUNT 0x3AC,
  SMSG_DEATH_RELEASE_LOC 0x378, SMSG_RAID_READY_CHECK_ERROR 0x407, SMSG_USERLIST_* 0x3EF–0x3F1,
  SMSG_CHANNEL_MEMBER_COUNT 0x3D4, SMSG_COMPLAIN_RESULT 0x3C7, SMSG_SET_PLAYER_DECLINED_NAMES_RESULT 0x419,
  SMSG_FORCED_DEATH_UPDATE 0x37A, SMSG_CLEAR_TARGET 0x3BE, SMSG_SUMMON_CANCEL 0x423.

---

## 5. Wire-value enums: every renumbered value

Each entry lists our enum (file:line), the members that differ in 2.4.3, and the CMaNGOS-tbc source (agreement with
OregonCore is noted). "Ours" is the same value in both builds unless stated: none of these enums has an `isTbc` today.

### 5.1 SpellCastResult: renumbered almost entirely (crash-level silent breaker)
- **ours**: `world/spells/casting.d:19` (`enum SpellCastResult : ubyte`, 1.12 values). It goes on the wire in
  SMSG_CAST_FAILED / SMSG_PET_CAST_FAILED / SMSG_SPELL_FAILURE and in many internal checks (400 references in 20
  files).
- **2.4.3** (CMaNGOS-tbc `Spells/SpellDefines.h` `SpellCastResult`, checked against OregonCore `SharedDefines.h`:
  every value the same; OregonCore lacks only CMaNGOS's internal 0xA9/0xFD/0xFE). Inserted 2.4.3 codes push the rest
  up: ALREADY_AT_FULL_MANA=0x02, AUTOTRACK_INTERRUPTED=0x09, CANT_BE_DISENCHANTED_SKILL=0x0E, NOT_FLYING=0x37,
  TARGET_IS_PLAYER_CONTROLLED=0x71, TOTEM_CATEGORY=0x7C, plus new tail codes 0x96–0xA7. Our members that change
  (ours → 2.4.3):
  alreadyAtFullPower 2→3, alreadyHaveCharm 4→5, alreadyHaveSummon 5→6, alreadyOpen 6→7, auraBounced 7→8,
  badImplicitTargets 9→0x0A, badTargets 0x0A→0x0B, cantBeDisenchanted 0x0C→0x0D, cantCastOnTapped 0x0E→0x10,
  casterAuraState 0x12→0x14, casterDead 0x13→0x15, chestInUse 0x15→0x17, confused 0x16→0x18, dontReport 0x17→0x19,
  equippedItemClass 0x19→0x1B, equippedItemClassMainhand 0x1A→0x1C, error 0x1C→0x1E, fizzle 0x1D→0x1F,
  fleeing 0x1E→0x20, highLevel 0x20→0x22, interrupted 0x23→0x25, itemGone 0x26→0x28, itemNotFound 0x27→0x29,
  itemNotReady 0x28→0x2A, lineOfSight 0x2A→0x2C, lowLevel 0x2B→0x2D, lowCastLevel 0x2C→0x2E, moving 0x2E→0x30,
  notBehind 0x33→0x35, notFishable 0x34→0x36, notInfront 0x36→0x39, notKnown 0x38→0x3B, notMounted 0x39→0x3C,
  notOnTaxi 0x3A→0x3D, notReady 0x3C→0x3F, notShapeshift 0x3D→0x40, notStanding 0x3E→0x41, notTrading 0x40→0x43,
  notWhileGhost 0x42→0x45, noAmmo 0x43→0x46, noChargesRemain 0x44→0x47, noComboPoints 0x46→0x49, noPet 0x4C→0x4F,
  noPower 0x4D→0x50, nothingToDispel 0x4E→0x51, onlyOutdoors 0x55→0x58, onlyShapeshift 0x56→0x59,
  onlyStealthed 0x57→0x5A, outOfRange 0x59→0x5C, pacified 0x5A→0x5D, reagents 0x5C→0x5F, requiresSpellFocus
  0x5E→0x61, silenced 0x60→0x63, spellInProgress 0x61→0x64, stunned 0x64→0x67, targetsDead 0x65→0x68,
  targetAffectingCombat 0x66→0x69, targetAuraState 0x67→0x6A, targetEnemy 0x69→0x6C, targetFriendly 0x6B→0x6E,
  targetNotDead 0x6E→0x72, targetNotLooted 0x70→0x74, targetNoPockets 0x72→0x76, targetUnskinnable 0x74→0x78,
  tooClose 0x76→0x7A, tooManyOfItem 0x77→0x7B, totems 0x78→0x7D, trainingPoints 0x79→0x7E, tryAgain 0x7A→0x7F,
  unitNotInfront 0x7C→0x81, noEdibleCorpses 0x86→0x8B, tooManySkills 0x89→0x8E, unknown 0x91→0xA8.
  Unchanged: affectingCombat 0, and every member below 2 and ok=0xFF.
- **impact**: every spell failure shows the wrong message ("Not enough mana" becomes "Out of range" and so on). Some
  codes make the client behave differently: for example 2.4.3's 0x19 DONT_REPORT is silent, and its 0x1F FIZZLE
  plays the fizzle sound. Wrong display everywhere, no crash known.
- **size**: S. Make every member `isTbc ? a : b`, or swap in a whole second table, then add a
  `static assert(uniqueValues!SpellCastResult)` as for `CharacterResponse`. Note any hard-coded numeric cast results:
  `scripting/api.d` `CastRefusal` and `creatures/casting.d` use the enum, but grep for raw numbers when doing it.

### 5.2 NpcFlag (`UNIT_NPC_FLAGS`): 12 of our 15 bits moved
- **ours**: `world/creatures/npchandlers.d:19`. vendor 0x4, flightMaster 0x8, spiritHealer 0x20, spiritGuide 0x40,
  innkeeper 0x80, banker 0x100, petitioner 0x200, tabardDesigner 0x400, battlemaster 0x800, auctioneer 0x1000,
  stableMaster 0x2000, repair 0x4000. Unchanged: gossip 0x1, questGiver 0x2, trainer 0x10.
- **2.4.3** (CMaNGOS-tbc `Entities/Unit.h` `NPCFlags`; OregonCore `Unit.h` agrees bit for bit): vendor 0x80,
  repair 0x1000, flightMaster 0x2000, spiritHealer 0x4000, spiritGuide 0x8000, innkeeper 0x10000, banker 0x20000,
  petitioner 0x40000, tabardDesigner 0x80000, battlemaster 0x100000, auctioneer 0x200000, stableMaster 0x400000.
  New: 0x4/0x8 (unused), TRAINER_CLASS 0x20, TRAINER_PROFESSION 0x40, VENDOR_AMMO/FOOD/POISON/REAGENT
  0x100/0x200/0x400/0x800, GUILD_BANKER 0x800000, SPELLCLICK 0x1000000.
- **impact**: the TBC-DB `creature_template.NpcFlags` holds 2.4.3 bits and goes to the client unchanged
  (`world/data/worlddata.d:748`), so the client's cursor and icons are right. Every server-side check uses our
  1.12 bits, though (104 uses: gossip menu options, the vendor/bank/auction/taxi/stable/battlemaster/spirit healer
  handlers, `gm/quest.d`, the scripts). So vendors, flight masters, bankers, auctioneers, innkeepers and stable
  masters are refused or offer the wrong gossip options. Also check `gossip_menu_option.npc_option_npcflag` and the
  `GossipOption` mapping (other slice). **Feature missing** (most NPC services broken in 2.4.3).
- **size**: S for the enum (`isTbc` values). M to also audit content scripts that write flags as raw numbers
  (`gm/quest.d:597` sets `| 0x02`, fine; grep `UNIT_NPC_FLAGS` writes).

### 5.3 DialogStatus (`SMSG_QUESTGIVER_STATUS`): renumbered from 5 up
- **ours**: `world/character/quests.d:63`: none 0, unavailable 1, chat 2, incomplete 3, rewardRep 4,
  **available 5**, **rewardOld 6**, reward2 7.
- **2.4.3** (CMaNGOS-tbc `Quests/QuestDef.h` `__QuestGiverStatus`; OregonCore `QuestDef.h` agrees): 0–4 the same;
  **AVAILABLE_REP 5** (new: blue "!"), **AVAILABLE 6**, REWARD2 7 ("?" with no minimap dot), **REWARD 8** ("?" with
  the yellow minimap dot). 1.12's REWARD_OLD 6 is gone.
- **impact**: givers with a quest to offer show the blue repeatable "!" (our 5), and givers with a quest to hand in
  show a yellow "!" (our 6 is 2.4.3's AVAILABLE). Wrong display of the core quest UI. Wire width is u8 in both.
- **size**: S (isTbc values: rewardOld → 8, available → 6; add availableRep). Pair it with the
  CMSG_QUESTGIVER_STATUS_MULTIPLE_QUERY handler (§2).

### 5.4 GroupUpdate flags (`SMSG_PARTY_MEMBER_STATS[_FULL]`): pet bits shifted down by one
- **ours**: `world/social/group.d:80`: negativeAuras 0x400, petGuid 0x800 … petAuras 0x80000, petNegativeAuras
  0x100000, pet 0x1FF800, full 0x1FFFFF.
- **2.4.3** (CMaNGOS-tbc `Groups/Group.h` `GroupUpdateFlags`; OregonCore `Group.h` agrees): 1.12's
  AURAS_NEGATIVE is gone (2.4.3's AURAS 0x200 is one 64-bit mask over all 56 aura slots, not positive/negative
  halves). PET_GUID 0x400, PET_NAME 0x800, PET_MODEL_ID 0x1000, PET_CUR_HP 0x2000, PET_MAX_HP 0x4000,
  PET_POWER_TYPE 0x8000, PET_CUR_POWER 0x10000, PET_MAX_POWER 0x20000, PET_AURAS 0x40000; GROUP_UPDATE_PET 0x7FC00,
  FULL 0x7FFFF. Flags 0x1–0x200 are the same.
- **impact**: the client parses the body by the mask. Setting our 0x400 (negative auras) makes the 2.4.3 client
  read a pet guid, so every party-frame update after it is misparsed. That gives garbage party/pet frames and
  possibly a client error. **crash/disconnect risk.** The aura mask layout also changed (other slice: group
  packets).
- **size**: M (values plus the body builder in `protocol/group.d`).

### 5.5 PartyResult (`SMSG_PARTY_COMMAND_RESULT`)
- **ours**: `protocol/group.d:35`: ERR_GROUP_FULL 3, ERR_ALREADY_IN_GROUP_S 4, ERR_NOT_IN_GROUP 5, ERR_NOT_LEADER
  6, ERR_PLAYER_WRONG_FACTION 7, ERR_IGNORING_YOU_S 8.
- **2.4.3** (CMaNGOS-tbc `Server/WorldSession.h` `PartyResult`; OregonCore agrees): new
  ERR_TARGET_NOT_IN_INSTANCE_S 3, so GROUP_FULL 4, ALREADY_IN_GROUP_S 5, NOT_IN_GROUP 6, NOT_LEADER 7,
  PLAYER_WRONG_FACTION 8, IGNORING_YOU_S 9; new ERR_LFG_PENDING 12, ERR_INVITE_RESTRICTED 13. 0/1/2 unchanged.
- **impact**: wrong error text on invite/kick/leave (for example "party is full" shows as "not in your instance").
- **size**: S.

### 5.6 CharNameResult (CHAR_NAME_* response codes: char create name check, rename)
- **ours**: `world/core/names.d:18`: SUCCESS 0x50, FAILURE 0x4F, NO_NAME 0x43, TOO_SHORT 0x44, TOO_LONG 0x45,
  INVALID_CHARACTER 0x46, MIXED_LANGUAGES 0x47, PROFANE 0x48, RESERVED 0x49 (1.12 values).
- **2.4.3** (CMaNGOS-tbc `Globals/SharedDefines.h` `ResponseCodes`; OregonCore agrees): SUCCESS 0x4A, FAILURE
  0x4B, NO_NAME 0x4C, TOO_SHORT 0x4D, TOO_LONG 0x4E, INVALID_CHARACTER 0x4F, MIXED_LANGUAGES 0x50, PROFANE 0x51,
  RESERVED 0x52 (and INVALID_APOSTROPHE 0x53 … onwards).
- **impact**: a refused name at character creation shows the wrong message. Our SUCCESS 0x50 is 2.4.3's
  MIXED_LANGUAGES, so wherever SUCCESS is sent (SMSG_CHAR_RENAME) the client shows a failure. Wrong display, and
  rename looks broken. The `CharacterResponse` sibling was renumbered already; this enum was missed.
- **size**: S.

### 5.7 ChatTag (SMSG_MESSAGECHAT's last byte)
- **ours**: `world/session/opcodes.d:719`: CHAT_TAG_GM = 3.
- **2.4.3** (CMaNGOS-tbc `Chat/Chat.h` `PlayerChatTag`: GM = 4; OregonCore `Player.h`: GM 0x04, COM 0x08, DEV
  0x10): the tag is a bit mask in 2.4.3.
- **impact**: in 2.4.3, 3 = AFK|DND, so a GM's messages show `<AFK>`/`<DND>` instead of the Blizzard tag. Wrong
  display. (The brief said SMSG_MESSAGECHAT was done; this value was missed.) Users: `character/player.d:532`,
  `session/whisper.d:45`, `gm/commands.d:844` (test).
- **size**: S.

### 5.8 EnchantmentSlot (item enchantment slots: ITEM_FIELD_ENCHANTMENT, enchant DB storage)
- **ours**: `world/character/enchantments.d:21`: permanent 0, temporary 1, property0 3 ("then 4 and 5").
- **2.4.3** (CMaNGOS-tbc `Entities/Item.h` `EnchantmentSlot`; OregonCore `Item.h` agrees): PERM 0, TEMP 1,
  SOCK 2/3/4, BONUS 5 (socket bonus), PROP_0..4 = 6..10, MAX 11. Also MAX_INSPECTED_ENCHANTMENT_SLOT 2→6.
- **impact**: random-property ("of the Bear") enchants go to 2.4.3's socket slots, so the client shows them as
  gems or not at all, and stats differ. The TBC character DB `item_instance.enchantments` string also has 11×3 values
  (persistence slice). Wrong display / wrong stats.
- **size**: S for the values, M with the 11-slot item field and storage.

### 5.9 HighGuid.moTransport
- **ours**: `world/objects/package.d:36` `moTransport = 0x8000`. It is used in `protocol/update.d:212`
  (`hasTransport`), `world/objects/transports.d`, and gm commands.
- **2.4.3** (CMaNGOS-tbc `Entities/ObjectGuid.h`: HIGHGUID_MO_TRANSPORT 0x1FC0; OregonCore agrees). Also
  HIGHGUID_TRANSPORT (elevator gameobjects) 0x6000 → 0xF120, but we use gameObject 0xF110 for those, so no conflict.
  New HIGHGUID_GROUP 0x1F50.
- **impact**: boats and zeppelins get a guid the 2.4.3 client does not take for a transport. They may show as
  normal gameobjects, players on them are not attached, and the create block's transport handling is wrong.
  Wrong display / broken transports.
- **size**: S (value) + check the transport create path.

### 5.10 UnitFlags.aurasVisible
- **ours**: `world/core/defines.d:151` `aurasVisible = 0x08000000`, set by aura 100 (`world/spells/auras.d:574`).
- **2.4.3** (CMaNGOS-tbc `Unit.h`: 0x08000000 is UNIT_FLAG_MOUNT; OregonCore `Unit.h:583` the same). 1.12's
  AURAS_VISIBLE is gone because 2.4.3 shows everyone's auras.
- **impact**: Detect Magic / aura 100 marks the target as mounted. Wrong display (mounted animation state).
  Also new in 2.4.3: 0x10 EVADING_HOME (unused by us), 0x20 PREPARATION (arena).
- **size**: S (don't set it in 2.4.3).

### 5.11 Inventory slot ranges (`world/core/defines.d:113-117`): plain constants, not an enum
- **ours**: bank items 39..63 (24), bank bags 63..69 (6), buyback 69..81, keyring 81..97 (16), playerSlots 97.
- **2.4.3** (CMaNGOS-tbc `Player.h` `BankItemSlots`/`BankBagSlots`/`BuyBackSlots`/`KeyRingSlots`; OregonCore
  agrees): bank items 39..**67** (28), bank bags **67..74** (7), buyback **74..86**, keyring **86..118** (32).
  Equipment 0..19, bags 19..23 and backpack 23..39 are unchanged.
- **impact**: in 2.4.3, positions 63..118 mean other things, and so do the `PLAYER_FIELD_INV_SLOT_HEAD + 2*slot`
  update fields (2.4.3 has 118 inventory guid fields). Bank bag slots, buyback and keyring are all displaced:
  items show in the wrong place and buyback and keyring break. The client sends bag/slot positions in
  CMSG_SWAP_ITEM etc. using 2.4.3 numbers. The keyring size by level (`keyringSlotsAt`, `inventory.d:~70`) also
  differs. **Wrong display / item handling broken past slot 63.**
- **size**: M (constants plus the update-field indexing; plus the character DB conversion if TBC-DB `character_inventory`
  slots are loaded).

### 5.12 LootSlotType (SMSG_LOOT_RESPONSE per-item slot type)
- **ours**: `world/character/loot.d:201`: normal 0, view 1 (also used for "locked"), master 2, reqs 3, none 4.
- **2.4.3** (CMaNGOS-tbc `Loot/LootMgr.h`): NORMAL 0, VIEW 1, MASTER 2, REQS 3, **OWNER 4** (new), and LOCKED moved
  1 → 3 (= REQS).
- **impact**: our internal `none = 4` (if it ever reaches the wire) would be 2.4.3's OWNER. Items locked for this
  looter should be sent as 3 in 2.4.3. Wrong display. **size**: S.

### 5.13 GuildRight.all
- **ours**: `world/social/guild.d:47` `all = 0xFF1FF`.
- **2.4.3** (CMaNGOS-tbc `Guild.h` `GR_RIGHT_ALL = 0xDF1FF`): new bits WITHDRAW_GOLD_LOCK 0x20000, WITHDRAW_REPAIR
  0x40000, WITHDRAW_GOLD 0x80000. 0xFF1FF would also set 0x20000 (GOLD_LOCK) for the guild master.
- **impact**: harmless until the guild bank exists. **size**: S.

### 5.14 Meeting stone QueueStatus (SMSG_MEETINGSTONE_SETQUEUE)
- **ours**: `world/social/meetingstone.d:55`: leftQueue 0, joinedQueue 1, memberLeftQueue 2, removedFromParty 3,
  lookingForNewParty 4, none 5.
- **2.4.3** (CMaNGOS-tbc `LFG/LFGDefines.h` `MeetingstoneSetqueue`): LEFT_QUEUE 0, IN_QUEUE 1, UNK 2,
  OTHER_MEMBER_LEFT 3, KICKED_FROM_QUEUE 4, JOINED_GROUP 5.
- **impact**: the 2.4.3 client has no meeting stone LFG. Our 5 "none" reads as "joined group". Harmless or wrong
  display; drop it in 2.4.3 (§3). **size**: S.

### 5.15 SMSG_CHARACTER_LOGIN_FAILED codes (CharacterLoginFailure)
- **ours**: `opcodes.d` `CharacterLoginFailure` 0x01–0x08, which matches CMaNGOS-tbc `CharLoginFailReasons`
  (unchanged from classic).
- **2.4.3**: the cores disagree in definition. OregonCore defines CHAR_LOGIN_* as ResponseCodes 0x40–0x49 (CMaNGOS-tbc
  has the same list commented out at `SharedDefines.h:1819`), but OregonCore never sends
  SMSG_CHARACTER_LOGIN_FAILED, so there is no usage to compare. **Unverified**: keep the CMaNGOS-tbc values and test
  with a real client (a failed login would show the wrong text, or none, if CMaNGOS is wrong).

### 5.16 Enums with only additions in 2.4.3 (our values still correct; listed so the new codes can be used)
- InventoryResult (`inventory.d:80`): 0x43 ITEM_UNIQUE_EQUIPABLE … 0x51 (15 new: honor/arena points, gem uniqueness,
  too much gold, …). Our 0..66 are unchanged.
- SellResult: +7 VENDOR_DOESNT_BUY_THIS_ITEM. TransferAbortReason (`protocol/teleport.d:40`): +6 INSUF_EXPAN_LVL,
  +7 DIFFICULTY. OregonCore encodes these as 0x106/0x107, meaning reason + an extra byte; the SMSG_TRANSFER_ABORTED
  layout gains a byte for them (teleport slice). QuestFailedReasons: +7 ALREADY_DONE, +18, +26 DAILY_QUESTS_REMAINING,
  +27 CAIS (our constants `quests.d:84` are unchanged). CommandErrors (guild, `guild.d:60`): +0x14, 0x18, 0x19, 0x1B,
  0x1C (bank). GuildEvents: +0x0E–0x13 (bank). ChatNotify (`channel.d`): +0x20–0x23. PlayerFlags: +0x80000 …
  0x400000. GossipOptionIcon: +13..20. HitInfo: +0x1, 0x400, 0x1000, 0x2000, 0x20000, 0x40000. FactionFlag:
  +0x80. GameObjectType: +31..34. BattleGroundTypeId (`bgqueue.d`): +4 NA, 5 BE, 6 AA, 7 EY, 8 RL.
  BattleGroundJoinError: +5, +0x0A. Language: +35 DRAENEI, 36, 37, 38, and `languageSkills` (`opcodes.d:747`) has no
  Draenei (skill 759), so Draenei can't speak their own language (**S**). ChatType: done. AuraState: +0x0A..0x13.
  AuraType: +192..261. ImplicitTarget: +64..93. ProcFlag: +0x1000000. DiminishingGroup: renumbered in CMaNGOS, but
  our `DrCategory` is internal. MapType: +4 ARENA. WeatherType: +86 THUNDERS, +90 BLACKRAIN.
- SpellEffect (`world/spells/ids.d`): same numbers, but the 2.4.3 meaning differs for 41/42/73/74/87–90/93/97/112
  (1.12's SUMMON_WILD/GUARDIAN/POSSESSED/TOTEM/TOTEM_SLOT1–4/PHANTASM/CRITTER/DEMON). In 2.4.3 these effects are
  unused and every summon is effect 28 + SummonProperties.dbc. 126/127 are STEAL_BENEFICIAL_BUFF / PROSPECTING. Not a
  wire value, but our summon handlers won't fire for 2.4.3 Spell.dbc (spells slice; **M**).
  SpellModOp 3/12/23: names only.
- UpdateFlags highGuid 0x08→0x10 and MovementFlags: already handled under `isTbc` (`protocol/update.d:89-95`,
  `world/objects/movement.d:17-44`); checked correct against CMaNGOS-tbc.

### 5.17 Checked and identical in 2.4.3 (no action)
BuyResult, SpellMissInfo, TargetFlags (SpellCastTargetFlags), PartyOperation, GuildCommand (Typecommand),
GuildEventLogType, LootMethod, GroupType, MemberStatus (GroupMemberStatus), MailError (MailResponseResult), MailAction
(MailResponseType), AuctionError, AuctionAction, TradeStatus, FriendsResult, FriendStatus, ChannelFlags, MemberFlags
(ChannelMemberFlags), ChannelDbcFlags, LootError, ClientLootType (LootType), RollVote, PetTameFailure, StableResult,
PetFeedback (ActionFeedback), CommandState, ActiveState, ReactState, Happiness, TrainerType, TrainerSpellState,
GossipOption (Gossip_Option), QuestShare (QuestShareMessages), TaxiReply (ActivateTaxiReply), DuelEnd, VictimState,
MeleeHitOutcome, EnvironmentalDamage, MirrorTimerType/Status (unchanged per CMaNGOS `MirrorTimer::Type`),
CharacterFlags, AtLoginFlags, CorpseType, CorpseFlags, EnchantmentType, InventoryType, ItemClass (but 2.4.3 DB items
use class 3 GEM, which we lack: harmless for an open enum), PlayerClass, Power, Stat, ActionButtonType,
SkillCategory, AuthResponse, CharacterResponse (already done, values verified), ReputationRank, TypeId, TypeMask,
UpdateType, MonsterMoveType, SplineFlags (MoveSplineFlag.h identical), ServerMessageType, BattlegroundStatus,
JoinFailure (MeetingstoneFailedStatus), AuraInterrupt, DamageClass, SpellFamily, StandState, Sheath,
EquipmentSlots 0..19 and bag/backpack ranges, PetitionSigns/PetitionTurns, QuestFailedReasons used values (0, 1, 6,
13), raid group error 0 (`homebind.d:17`).

### 5.18 Wire byte layouts found along the way (update-field byte semantics; overlap with the update-fields slice)
- **UNIT_FIELD_BYTES_1**: 2.4.3 byte 2 = VIS_FLAGS (1.12 byte 3), byte 3 = misc/anim flags (ALWAYS_STAND 0x1,
  FLY_ANIM 0x2), and the **shapeshift form moved to UNIT_FIELD_BYTES_2 byte 3** (CMaNGOS-tbc `Unit.h`
  `UnitBytes1Offsets`, `UnitBytes2Offsets`). Ours: form in BYTES_1 byte 2 (`spells/aurahandlers.d:586`,
  `character/player.d:1227`, `taxihandlers.d:173,248`, `talenthandlers.d:363`, `spellhandlers.d:2735`); untrackable
  in BYTES_1 byte 3 (`spells/auras.d:583`). **impact**: shapeshift forms don't display (the druid stays humanoid)
  and stealth/untrackable bits land in the wrong byte. **size**: M.
- **UNIT_FIELD_BYTES_2 byte 1**: 2.4.3 = debuff limit (UNIT_BYTE2_CREATURE_DEBUFF_LIMIT 0x10,
  PLAYER_CONTROLLED_DEBUFF_LIMIT 0x28), not 1.12's misc flags. Ours: `creature.d:1858` (0x10, same value by
  luck), `player.d:1480` (0x08|0x20 = 0x28, also same), `pethandlers.d:38/369` (0x08|0x10 = 0x18: should be 0x28),
  `guardians.d:27/225` (0x28: fine). **impact**: pets get the creature debuff limit. Wrong display. **size**: S.
- **PLAYER_QUEST_LOG**: 2.4.3 has 4 fields per slot (id, state, counts, time: CMaNGOS-tbc `QuestSlotOffsets`,
  MAX_QUEST_OFFSET 4) against 1.12's 3 (id, count+state, time). Ours: stride 3 at `questhandlers.d:123-149,1211`
  and `gm/quest.d:312`. **impact**: the quest log is garbled after slot 0 (wrong quests and counters). **size**: M.
- **UNIT_VIRTUAL_ITEM_INFO** (creature weapons): 2.4.3 byte layout class/subclass/unk/material and then
  inventorytype/sheath in the second word (CMaNGOS-tbc `VirtualItemInfoByteOffset`). Ours: `creature.d:632-634`
  (1.12 layout). **impact**: creature weapons display wrong or not at all. **size**: S.

---

## 6. New 2.4.3 features with nothing on our side (by area of this slice)
Arena (teams, queues, rated matches, arena points, inspect) **L**; guild bank (+ guild event log, permissions) **L**;
gems/socketing **M/L**; 2.4.3 LFG/LFM tool **L** (or S to stub); titles **M**; flying (can-fly order, flight
movement opcodes, aura 201/206–211) **M**; heroic dungeon difficulty switch **M**; quest status multiple query **S**;
voice chat **S** (stub only); channel member count/display list **S**; totem destroy / cancel mount / cancel temp
enchant **S** each; raid main tank/assist assignment **S/M**; report PvP AFK **S/M**; opt out of loot **S**; friend
notes **S/M**; complaints **S**; keep-alive no-op **S**; Recruit-a-Friend / level grant (skip); declined names (skip);
commentator (skip).

---

## Appendix: the 238 opcodes new in 2.4.3 (CMaNGOS-tbc numbers; `*` = in our enum, `(H)` = CMaNGOS-tbc has a real handler)

0x066 CMSG_CONTACT_LIST(H), 0x067 SMSG_CONTACT_LIST, 0x06b CMSG_SET_CONTACT_NOTES(H), 0x14f SMSG_SPELLBREAKLOG, 0x293 SMSG_MEETINGSTONE_LEAVE, 0x33b SMSG_INSTANCE_DIFFICULTY*, 0x33c MSG_GM_RESETINSTANCELIMIT, 0x33d SMSG_MOTD, 0x33e SMSG_MOVE_SET_FLIGHT, 0x33f SMSG_MOVE_UNSET_FLIGHT, 0x340 CMSG_MOVE_FLIGHT_ACK, 0x341 MSG_MOVE_START_SWIM_CHEAT, 0x342 MSG_MOVE_STOP_SWIM_CHEAT, 0x343 SMSG_MOVE_SET_CAN_FLY, 0x344 SMSG_MOVE_UNSET_CAN_FLY, 0x345 CMSG_MOVE_SET_CAN_FLY_ACK(H), 0x346 CMSG_MOVE_SET_FLY(H), 0x347 CMSG_SOCKET_GEMS(H), 0x348 CMSG_ARENA_TEAM_CREATE, 0x349 SMSG_ARENA_TEAM_COMMAND_RESULT, 0x34a UMSG_UPDATE_ARENA_TEAM_OBSOLETE, 0x34b CMSG_ARENA_TEAM_QUERY(H), 0x34c SMSG_ARENA_TEAM_QUERY_RESPONSE, 0x34d CMSG_ARENA_TEAM_ROSTER(H), 0x34e SMSG_ARENA_TEAM_ROSTER, 0x34f CMSG_ARENA_TEAM_INVITE(H), 0x350 SMSG_ARENA_TEAM_INVITE, 0x351 CMSG_ARENA_TEAM_ACCEPT(H), 0x352 CMSG_ARENA_TEAM_DECLINE(H), 0x353 CMSG_ARENA_TEAM_LEAVE(H), 0x354 CMSG_ARENA_TEAM_REMOVE(H), 0x355 CMSG_ARENA_TEAM_DISBAND(H), 0x356 CMSG_ARENA_TEAM_LEADER(H), 0x357 SMSG_ARENA_TEAM_EVENT, 0x358 CMSG_BATTLEMASTER_JOIN_ARENA(H), 0x359 MSG_MOVE_START_ASCEND(H), 0x35a MSG_MOVE_STOP_ASCEND(H), 0x35b SMSG_ARENA_TEAM_STATS, 0x35c CMSG_LFG_SET_AUTOJOIN(H), 0x35d CMSG_LFG_CLEAR_AUTOJOIN(H), 0x35e CMSG_LFM_SET_AUTOFILL(H), 0x35f CMSG_LFM_CLEAR_AUTOFILL(H), 0x360 CMSG_ACCEPT_LFG_MATCH(H), 0x361 CMSG_DECLINE_LFG_MATCH(H), 0x362 CMSG_CANCEL_PENDING_LFG(H), 0x363 CMSG_CLEAR_LOOKING_FOR_GROUP(H), 0x364 CMSG_CLEAR_LOOKING_FOR_MORE(H), 0x365 CMSG_SET_LOOKING_FOR_MORE(H), 0x366 CMSG_SET_LFG_COMMENT(H), 0x367 SMSG_LFG_TIMEDOUT, 0x368 SMSG_LFG_OTHER_TIMEDOUT, 0x369 SMSG_LFG_AUTOJOIN_FAILED, 0x36a SMSG_LFG_AUTOJOIN_FAILED_NO_PLAYER, 0x36b SMSG_LFG_LEADER_IS_LFM, 0x36c SMSG_LFG_UPDATE, 0x36d SMSG_LFG_UPDATE_LFM, 0x36e SMSG_LFG_UPDATE_LFG, 0x36f SMSG_LFG_UPDATE_QUEUED, 0x370 SMSG_LFG_PENDING_INVITE, 0x371 SMSG_LFG_PENDING_MATCH, 0x372 SMSG_LFG_PENDING_MATCH_DONE, 0x373 SMSG_TITLE_EARNED, 0x374 CMSG_SET_TITLE(H), 0x375 CMSG_CANCEL_MOUNT_AURA(H), 0x376 SMSG_ARENA_ERROR, 0x377 MSG_INSPECT_ARENA_TEAMS(H), 0x378 SMSG_DEATH_RELEASE_LOC, 0x379 CMSG_CANCEL_TEMP_ENCHANTMENT(H), 0x37a SMSG_FORCED_DEATH_UPDATE, 0x37b CMSG_CHEAT_SET_HONOR_CURRENCY, 0x37c CMSG_CHEAT_SET_ARENA_CURRENCY, 0x37d MSG_MOVE_SET_FLIGHT_SPEED_CHEAT, 0x37e MSG_MOVE_SET_FLIGHT_SPEED*, 0x37f MSG_MOVE_SET_FLIGHT_BACK_SPEED_CHEAT, 0x380 MSG_MOVE_SET_FLIGHT_BACK_SPEED*, 0x381 SMSG_FORCE_FLIGHT_SPEED_CHANGE*, 0x382 CMSG_FORCE_FLIGHT_SPEED_CHANGE_ACK*(H), 0x383 SMSG_FORCE_FLIGHT_BACK_SPEED_CHANGE*, 0x384 CMSG_FORCE_FLIGHT_BACK_SPEED_CHANGE_ACK*(H), 0x385 SMSG_SPLINE_SET_FLIGHT_SPEED, 0x386 SMSG_SPLINE_SET_FLIGHT_BACK_SPEED, 0x387 CMSG_MAELSTROM_INVALIDATE_CACHE, 0x388 SMSG_FLIGHT_SPLINE_SYNC, 0x389 CMSG_SET_TAXI_BENCHMARK_MODE(H), 0x38a SMSG_JOINED_BATTLEGROUND_QUEUE, 0x38b SMSG_REALM_SPLIT*, 0x38c CMSG_REALM_SPLIT*(H), 0x38d CMSG_MOVE_CHNG_TRANSPORT(H), 0x38e MSG_PARTY_ASSIGNMENT(H), 0x38f SMSG_OFFER_PETITION_ERROR, 0x390 SMSG_TIME_SYNC_REQ*, 0x391 CMSG_TIME_SYNC_RESP*(H), 0x392 CMSG_SEND_LOCAL_EVENT, 0x393 CMSG_SEND_GENERAL_TRIGGER, 0x394 CMSG_SEND_COMBAT_TRIGGER, 0x395 CMSG_MAELSTROM_GM_SENT_MAIL, 0x396 SMSG_RESET_FAILED_NOTIFY, 0x397 SMSG_REAL_GROUP_UPDATE, 0x398 SMSG_LFG_DISABLED, 0x399 CMSG_ACTIVE_PVP_CHEAT, 0x39a CMSG_CHEAT_DUMP_ITEMS_DEBUG_ONLY, 0x39b SMSG_CHEAT_DUMP_ITEMS_DEBUG_ONLY_RESPONSE, 0x39c SMSG_CHEAT_DUMP_ITEMS_DEBUG_ONLY_RESPONSE_WRITE_FILE, 0x39d SMSG_UPDATE_COMBO_POINTS*, 0x39e SMSG_VOICE_SESSION_ROSTER_UPDATE, 0x39f SMSG_VOICE_SESSION_LEAVE, 0x3a0 SMSG_VOICE_SESSION_ADJUST_PRIORITY, 0x3a1 CMSG_VOICE_SET_TALKER_MUTED_REQUEST, 0x3a2 SMSG_VOICE_SET_TALKER_MUTED, 0x3a3 SMSG_INIT_EXTRA_AURA_INFO, 0x3a4 SMSG_SET_EXTRA_AURA_INFO, 0x3a5 SMSG_SET_EXTRA_AURA_INFO_NEED_UPDATE, 0x3a6 SMSG_CLEAR_EXTRA_AURA_INFO, 0x3a7 MSG_MOVE_START_DESCEND(H), 0x3a8 CMSG_IGNORE_REQUIREMENTS_CHEAT, 0x3a9 SMSG_IGNORE_REQUIREMENTS_CHEAT, 0x3aa SMSG_SPELL_CHANCE_PROC_LOG, 0x3ab CMSG_MOVE_SET_RUN_SPEED, 0x3ac SMSG_DISMOUNT, 0x3ad MSG_MOVE_UPDATE_CAN_FLY, 0x3ae MSG_RAID_READY_CHECK_CONFIRM, 0x3af CMSG_VOICE_SESSION_ENABLE(H), 0x3b0 SMSG_VOICE_PARENTAL_CONTROLS, 0x3b1 CMSG_GM_WHISPER, 0x3b2 SMSG_GM_MESSAGECHAT, 0x3b3 MSG_GM_GEARRATING, 0x3b4 CMSG_COMMENTATOR_ENABLE(H), 0x3b5 SMSG_COMMENTATOR_STATE_CHANGED, 0x3b6 CMSG_COMMENTATOR_GET_MAP_INFO, 0x3b7 SMSG_COMMENTATOR_MAP_INFO, 0x3b8 CMSG_COMMENTATOR_GET_PLAYER_INFO, 0x3b9 SMSG_COMMENTATOR_GET_PLAYER_INFO, 0x3ba SMSG_COMMENTATOR_PLAYER_INFO, 0x3bb CMSG_COMMENTATOR_ENTER_INSTANCE, 0x3bc CMSG_COMMENTATOR_EXIT_INSTANCE, 0x3bd CMSG_COMMENTATOR_INSTANCE_COMMAND, 0x3be SMSG_CLEAR_TARGET, 0x3bf CMSG_BOT_DETECTED, 0x3c0 SMSG_CROSSED_INEBRIATION_THRESHOLD, 0x3c1 CMSG_CHEAT_PLAYER_LOGIN, 0x3c2 CMSG_CHEAT_PLAYER_LOOKUP, 0x3c3 SMSG_CHEAT_PLAYER_LOOKUP, 0x3c4 SMSG_KICK_REASON, 0x3c5 MSG_RAID_READY_CHECK_FINISHED(H), 0x3c6 CMSG_COMPLAIN(H), 0x3c7 SMSG_COMPLAIN_RESULT, 0x3c8 SMSG_FEATURE_SYSTEM_STATUS*, 0x3c9 CMSG_GM_SHOW_COMPLAINTS, 0x3ca CMSG_GM_UNSQUELCH, 0x3cb CMSG_CHANNEL_SILENCE_VOICE, 0x3cc CMSG_CHANNEL_SILENCE_ALL, 0x3cd CMSG_CHANNEL_UNSILENCE_VOICE, 0x3ce CMSG_CHANNEL_UNSILENCE_ALL, 0x3cf CMSG_TARGET_CAST, 0x3d0 CMSG_TARGET_SCRIPT_CAST, 0x3d1 CMSG_CHANNEL_DISPLAY_LIST(H), 0x3d2 CMSG_SET_ACTIVE_VOICE_CHANNEL(H), 0x3d3 CMSG_GET_CHANNEL_MEMBER_COUNT(H), 0x3d4 SMSG_CHANNEL_MEMBER_COUNT, 0x3d5 CMSG_CHANNEL_VOICE_ON(H), 0x3d6 CMSG_CHANNEL_VOICE_OFF, 0x3d7 CMSG_DEBUG_LIST_TARGETS, 0x3d8 SMSG_DEBUG_LIST_TARGETS, 0x3d9 SMSG_AVAILABLE_VOICE_CHANNEL, 0x3da CMSG_ADD_VOICE_IGNORE, 0x3db CMSG_DEL_VOICE_IGNORE, 0x3dc CMSG_PARTY_SILENCE, 0x3dd CMSG_PARTY_UNSILENCE, 0x3de MSG_NOTIFY_PARTY_SQUELCH, 0x3df SMSG_COMSAT_RECONNECT_TRY, 0x3e0 SMSG_COMSAT_DISCONNECT, 0x3e1 SMSG_COMSAT_CONNECT_FAIL, 0x3e2 SMSG_VOICE_CHAT_STATUS, 0x3e3 CMSG_REPORT_PVP_AFK(H), 0x3e4 CMSG_REPORT_PVP_AFK_RESULT, 0x3e5 CMSG_GUILD_BANKER_ACTIVATE(H), 0x3e6 CMSG_GUILD_BANK_QUERY_TAB(H), 0x3e7 SMSG_GUILD_BANK_LIST, 0x3e8 CMSG_GUILD_BANK_SWAP_ITEMS(H), 0x3e9 CMSG_GUILD_BANK_BUY_TAB(H), 0x3ea CMSG_GUILD_BANK_UPDATE_TAB(H), 0x3eb CMSG_GUILD_BANK_DEPOSIT_MONEY(H), 0x3ec CMSG_GUILD_BANK_WITHDRAW_MONEY(H), 0x3ed MSG_GUILD_BANK_LOG_QUERY(H), 0x3ee CMSG_SET_CHANNEL_WATCH(H), 0x3ef SMSG_USERLIST_ADD, 0x3f0 SMSG_USERLIST_REMOVE, 0x3f1 SMSG_USERLIST_UPDATE, 0x3f2 CMSG_CLEAR_CHANNEL_WATCH, 0x3f3 SMSG_INSPECT_TALENT, 0x3f4 SMSG_GOGOGO_OBSOLETE, 0x3f5 SMSG_ECHO_PARTY_SQUELCH, 0x3f6 CMSG_SET_TITLE_SUFFIX, 0x3f7 CMSG_SPELLCLICK, 0x3f8 SMSG_LOOT_LIST, 0x3f9 CMSG_GM_CHARACTER_RESTORE, 0x3fa CMSG_GM_CHARACTER_SAVE, 0x3fb SMSG_VOICESESSION_FULL, 0x3fc MSG_GUILD_PERMISSIONS(H), 0x3fd MSG_GUILD_BANK_MONEY_WITHDRAWN(H), 0x3fe MSG_GUILD_EVENT_LOG_QUERY(H), 0x3ff CMSG_MAELSTROM_RENAME_GUILD, 0x400 CMSG_GET_MIRRORIMAGE_DATA(H), 0x401 SMSG_MIRRORIMAGE_DATA, 0x402 SMSG_FORCE_DISPLAY_UPDATE, 0x403 SMSG_SPELL_CHANCE_RESIST_PUSHBACK, 0x404 CMSG_IGNORE_DIMINISHING_RETURNS_CHEAT, 0x405 SMSG_IGNORE_DIMINISHING_RETURNS_CHEAT, 0x406 CMSG_KEEP_ALIVE (EarlyProcess), 0x407 SMSG_RAID_READY_CHECK_ERROR, 0x408 CMSG_OPT_OUT_OF_LOOT(H), 0x409 MSG_QUERY_GUILD_BANK_TEXT(H), 0x40a CMSG_SET_GUILD_BANK_TEXT(H), 0x40b CMSG_SET_GRANTABLE_LEVELS, 0x40c CMSG_GRANT_LEVEL(H), 0x40d CMSG_REFER_A_FRIEND(H), 0x40e MSG_GM_CHANGE_ARENA_RATING, 0x40f CMSG_DECLINE_CHANNEL_INVITE, 0x410 CMSG_GROUPACTION_THROTTLED, 0x411 SMSG_OVERRIDE_LIGHT, 0x412 SMSG_TOTEM_CREATED, 0x413 CMSG_TOTEM_DESTROYED(H), 0x414 CMSG_EXPIRE_RAID_INSTANCE, 0x415 CMSG_NO_SPELL_VARIANCE, 0x416 CMSG_QUESTGIVER_STATUS_MULTIPLE_QUERY(H), 0x417 SMSG_QUESTGIVER_STATUS_MULTIPLE, 0x418 CMSG_SET_PLAYER_DECLINED_NAMES(H), 0x419 SMSG_SET_PLAYER_DECLINED_NAMES_RESULT, 0x41a CMSG_QUERY_SERVER_BUCK_DATA, 0x41b CMSG_CLEAR_SERVER_BUCK_DATA, 0x41c SMSG_SERVER_BUCK_DATA, 0x41d SMSG_SEND_UNLEARN_SPELLS*, 0x41e SMSG_PROPOSE_LEVEL_GRANT, 0x41f CMSG_ACCEPT_LEVEL_GRANT(H), 0x420 SMSG_REFER_A_FRIEND_FAILURE, 0x421 SMSG_SPLINE_MOVE_SET_FLYING, 0x422 SMSG_SPLINE_MOVE_UNSET_FLYING, 0x423 SMSG_SUMMON_CANCEL

---

## Summary
1. Opcode numbers are clean: all 595 of our names match CMaNGOS-tbc in the 2.4.3 build. The leftovers are naming:
   SMSG_IGNORE_LIST (0x06B is CMSG_SET_CONTACT_NOTES in 2.4.3, not sent there), FRIEND_LIST→CONTACT_LIST, and the
   meeting stone JOIN/LEAVE handlers, which are dead in 2.4.3.
2. 82 client opcodes that CMaNGOS-tbc handles have no `@Handles`. 69 are 2.4.3-only (13 are also 1.12 gaps): flying moves (S), the quest
   status multiple query (S), voice/LFG autojoin/keep-alive stubs (S), titles, dungeon difficulty, totems/mount,
   and the large blocks arena (L), guild bank (L), gems (M/L) and LFG (L). Unhandled opcodes are only trace-logged,
   never fatal.
3. The real silent breakers are wire enums with no `isTbc`: SpellCastResult (~75 members shifted), NpcFlag (12 bits
   moved, so 2.4.3 NPC services are refused), DialogStatus (quest icons), GroupUpdate pet flags (party stats
   misparsed: crash risk), PartyResult, CharNameResult, ChatTag GM (3→4), EnchantmentSlot (property 3→6),
   HighGuid.moTransport (0x8000→0x1FC0), UnitFlags aurasVisible (= MOUNT in 2.4.3), and the bank/buyback/keyring
   slot ranges.
4. Update-field byte semantics also moved: shapeshift form to BYTES_2[3], vis flags to BYTES_1[2], quest log stride
   3→4, virtual item info layout, pet debuff-limit byte. Most enum fixes are S each; GroupUpdate, slots and quest log
   are M.
5. Checked identical (~60 enums): inventory/buy/sell/mail/auction/trade/loot/guild/channel/taxi/duel/pet/trainer
   codes, movement and update flags (already done). One unverified point: SMSG_CHARACTER_LOGIN_FAILED codes
   (CMaNGOS-tbc 0x01–0x08 vs OregonCore's unused 0x40+ definitions).
