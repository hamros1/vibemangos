# Client opcode gaps (Ghidra)

What the 1.12.1 (5875), 2.4.3 (8606) and 3.3.5a (12340) clients handle or send that our server never sends or
handles, read from the client binaries with Ghidra (2026-12-11). The client is a primary source for what a message
does; a message it knows was not necessarily sent by Blizzard's servers of that version, so each gap below is a
lead to verify, not a defect by itself.

## Method

`tools/ghidra/`, run with Ghidra 12.2 (Java 25) headless:

1. `DumpCallArgs.java` (post-script of the import): every call with the constants and function addresses put in
   its arguments just before it.
2. Server messages: the function called most often with an opcode and a function address is the client's handler
   registration (`NetClient::SetMessageHandler`): 1.12.1 `0x5AB650` (fastcall: opcode in ecx), 2.4.3 `0x5B3CC0`,
   3.3.5a `0x6B0B80`. Its calls list every server message the client handles (281, 456, 576). `opcode_gaps.py
   CALLS NAMES_H OURS --target ADDR`.
3. Client messages: each function's first 32-bit put of a constant into a data store is its opcode (the put:
   1.12.1 `0x418190`, 2.4.3 `0x425E80`, 3.3.5a `0x47B0A0`, found from `CMSG_PING`'s send). Kept only where the
   constant names a client message: 231, 296 and 355 opcodes. `cmsg_gaps.py CALLS PUT NAMES_H OURS`.
4. Names: CMaNGOS classic and tbc, TrinityCore 3.3.5 `Opcodes.h` (names only). Ours: `opcode_dump.d`'s values for
   each build, so a message we name differently still counts as ours.
5. `Decompile.java OUT ADDR...` decompiles a handler to see what the client does with a message.

## 1.12.1: server messages the client handles that we never send (37)

Not wanted (debug, cheats, GM tools, obsolete, anti-cheat, an optimisation): `SMSG_GAMESPEED_SET`,
`SMSG_SERVERTIME`, `SMSG_WHOIS`, `SMSG_RWHOIS`, `MSG_MOVE_TOGGLE_COLLISION_CHEAT`, `MSG_MOVE_TOGGLE_GRAVITY_CHEAT`,
`SMSG_COOLDOWN_CHEAT`, `SMSG_DAMAGE_CALC_LOG`, `SMSG_INVALID_PROMOTION_CODE`, `CMSG_GM_REQUEST_PLAYER_INFO` and
`SMSG_GM_PLAYER_INFO` (the client's handler ignores them), `SMSG_LOTTERY_QUERY_RESULT_OBSOLETE`,
`SMSG_MINIGAME_SETUP`, `SMSG_MINIGAME_STATE`, `SMSG_PLAY_TIME_WARNING`, `SMSG_WARDEN_DATA`,
`SMSG_COMPRESSED_MOVES`, `SMSG_ITEM_QUERY_MULTIPLE_RESPONSE` (the client asks for single items),
`SMSG_RESISTLOG`.

Leads, by what the client does with them:

| Opcode | The client |
|---|---|
| `SMSG_SPELLORDAMAGE_IMMUNE` 0x263 | caster, target, spell, a flag: the combat log's and the floating "Immune" |
| `SMSG_PROCRESIST` 0x260 | caster, victim, spell, a flag (and two floats): a proc's resist in the combat log |
| `SMSG_QUESTGIVER_QUEST_FAILED` 0x192 | quest, reason: 4 and 0x32 "inventory full", 0x11 a duplicate item, else "quest failed" (we send an equip error, as CMaNGOS does) |
| `SMSG_PLAY_OBJECT_SOUND` 0x278 | a sound on an object |
| `SMSG_GAMEOBJECT_DESPAWN_ANIM` 0x215 | a game object's despawn animation |
| `SMSG_GAMEOBJECT_RESET_STATE` 0x2A7 | a game object back to its first state |
| `SMSG_SET_FACTION_ATWAR` 0x313 | faction, flags: the reputation pane's at-war state |
| `SMSG_GM_TICKET_STATUS_UPDATE` 0x328 | 1: refresh the ticket, 2: the ticket closed, 3: an event |
| `SMSG_PET_DISMISS_SOUND` 0x325 | the pet's dismiss sound at a place |
| `SMSG_SPELL_UPDATE_CHAIN_TARGETS` 0x330 | a chain spell's targets for its visual |
| `SMSG_INVALIDATE_PLAYER` 0x31C | forgets a cached name (a rename) |
| `SMSG_GROUP_CANCEL` 0x071 | an invitation withdrawn |
| `SMSG_LOOT_ITEM_NOTIFY` 0x164 | a loot item's notice |
| `SMSG_GAMETIME_SET` 0x045, `SMSG_GAMETIME_UPDATE` 0x043 | the game time (day and night) after login |
| `SMSG_SPLINE_SET_RUN_BACK_SPEED`, `_SWIM_BACK_SPEED`, `_TURN_RATE` | a creature's other speeds |

## 1.12.1: client messages we do not handle (23)

Not wanted: `MSG_NULL_ACTION`, `CMSG_BOOTME`, `CMSG_QUERY_OBJECT_POSITION`, `CMSG_TELEPORT_TO_UNIT`,
`CMSG_CREATEGAMEOBJECT`, `CMSG_UNDRESSPLAYER`, `CMSG_MOVE_SET_RAW_POSITION` (GM and debug), `CMSG_AUTH_SRP6_PROOF`
and `CMSG_UNUSED2` (a constant, not a send), `CMSG_WARDEN_DATA`, `CMSG_MINIGAME_MOVE`, the lottery's, the skill
purchases (`CMSG_SKILL_BUY_STEP`, `_RANK`: obsolete).

Leads: `CMSG_FAR_SIGHT` (the camera at a Far Sight or Eagle Eye spot and back: we build the spot from the spell),
`CMSG_OPENING_CINEMATIC`, `CMSG_NEXT_CINEMATIC_CAMERA`, `CMSG_COMPLETE_CINEMATIC` (the intro's camera, for what is
in view), `CMSG_MOVE_TIME_SKIPPED` (the client's movement clock after a stall), `CMSG_AUTOSTORE_GROUND_ITEM`,
`CMSG_STORE_LOOT_IN_SLOT`, `CMSG_CHAT_FILTERED`.

## 2.4.3: beyond 1.12.1's (84 server, 41 client in all)

Not wanted: the voice chat's, the commentator's, Refer-a-Friend's and its level grant, declined names (Russian),
`SMSG_CHAT_RESTRICTED` (trial accounts), the cheats, `SMSG_CHECK_FOR_BOTS`, `CMSG_BOT_DETECTED`.

Leads:

- Auras: `SMSG_INIT_EXTRA_AURA_INFO`, `SMSG_SET_EXTRA_AURA_INFO_NEED_UPDATE`, `SMSG_CLEAR_EXTRA_AURA_INFO` (we send
  `SMSG_SET_EXTRA_AURA_INFO` alone).
- Mounting and flying: `SMSG_MOUNTRESULT`, `SMSG_DISMOUNTRESULT`, `SMSG_DISMOUNT`, `SMSG_SPLINE_MOVE_SET_FLYING`,
  `SMSG_SPLINE_MOVE_UNSET_FLYING`, `SMSG_SPLINE_SET_FLIGHT_BACK_SPEED`, `SMSG_FLIGHT_SPLINE_SYNC`.
- Groups and PvP: `SMSG_REAL_GROUP_UPDATE` (a battleground's group beside the real one), `SMSG_OFFER_PETITION_ERROR`,
  `SMSG_FORCED_DEATH_UPDATE`, `CMSG_REPORT_PVP_AFK_RESULT`.
- The LFG tool: `SMSG_LFG_TIMEDOUT`, `_OTHER_TIMEDOUT`, `_AUTOJOIN_FAILED`, `_AUTOJOIN_FAILED_NO_PLAYER`,
  `_LEADER_IS_LFM`, `_UPDATE_QUEUED`, `_PENDING_INVITE`, `_PENDING_MATCH`, `_PENDING_MATCH_DONE`,
  `CMSG_ACCEPT_LFG_MATCH`.
- Others: `SMSG_CLEAR_FAR_SIGHT_IMMEDIATE`, `SMSG_GM_MESSAGECHAT` (a GM's chat tag), `SMSG_KICK_REASON`,
  `SMSG_OVERRIDE_LIGHT`, `SMSG_CLEAR_TARGET`, `SMSG_SPELLBREAKLOG`, `SMSG_BINDZONEREPLY`, `SMSG_PLAYERBINDERROR`,
  `CMSG_SET_CHANNEL_WATCH`, `CMSG_CLEAR_CHANNEL_WATCH`, `CMSG_GET_MIRRORIMAGE_DATA`.

## 3.3.5a: beyond 2.4.3's (164 server, 72 client in all)

Features with no server side:

- Pet talents: `CMSG_PET_LEARN_TALENT`, `CMSG_LEARN_PREVIEW_TALENTS_PET`, `SMSG_PET_LEARNED_SPELL`,
  `SMSG_PET_UNLEARNED_SPELL`, `SMSG_PET_GUIDS`, `SMSG_PET_RENAMEABLE`.
- The calendar's events: `CMSG_CALENDAR_GET_EVENT`, `_GUILD_FILTER`, `_ARENA_TEAM`, `_UPDATE_EVENT`,
  `_REMOVE_EVENT`, `_EVENT_RSVP`, `_EVENT_REMOVE_INVITE`, `_EVENT_STATUS`, `_EVENT_MODERATOR_STATUS`, `_COMPLAIN`,
  `_EVENT_SIGNUP`, and their `SMSG_CALENDAR_*` answers and alerts (raid lockouts added, removed, updated).
- Character services: `CMSG_CHAR_CUSTOMIZE`, `CMSG_CHAR_FACTION_CHANGE`, `CMSG_CHAR_RACE_CHANGE`.
- Siege weapons: `CMSG_UPDATE_MISSILE_TRAJECTORY`, `CMSG_UPDATE_PROJECTILE_POSITION`, `SMSG_SET_PROJECTILE_POSITION`,
  `SMSG_PLAYER_VEHICLE_DATA`, `CMSG_PLAYER_VEHICLE_ENTER`, `SMSG_PET_UPDATE_COMBO_POINTS`.
- Achievements: `CMSG_GAMEOBJ_REPORT_USE` (a game object's use, for criteria), `SMSG_SERVER_FIRST_ACHIEVEMENT`,
  `SMSG_CRITERIA_DELETED`, `SMSG_ACHIEVEMENT_DELETED`.
- GM tickets (3.3.5's responses): `CMSG_GMRESPONSE_RESOLVE`, `SMSG_GMRESPONSE_RECEIVED`,
  `SMSG_GMRESPONSE_STATUS_UPDATE`, `SMSG_GMRESPONSE_DB_ERROR`.

Single messages: `SMSG_TRIGGER_MOVIE`, `SMSG_MODIFY_COOLDOWN`, `SMSG_PRE_RESURRECT`, `SMSG_RESUME_CAST_BAR`,
`SMSG_BREAK_TARGET`, `SMSG_TOGGLE_XP_GAIN`, `SMSG_SOCKET_GEMS_RESULT`, `SMSG_LOOT_SLOT_CHANGED`,
`SMSG_CAMERA_SHAKE`, `SMSG_FORCE_ANIM`, `SMSG_UPDATE_ACCOUNT_DATA_COMPLETE`, `SMSG_SUMMON_CANCEL`,
`SMSG_REMOVED_FROM_PVP_QUEUE`, `SMSG_TALENTS_INVOLUNTARILY_RESET`, `SMSG_QUESTUPDATE_ADD_PVP_KILL`,
`SMSG_NOTIFY_DEST_LOC_SPELL_CAST`, `SMSG_COMBAT_EVENT_FAILED`, `SMSG_ARENA_UNIT_DESTROYED`,
`SMSG_ARENA_TEAM_CHANGE_FAILED_QUEUED`, `SMSG_CORPSE_NOT_IN_INSTANCE`, `CMSG_CORPSE_MAP_POSITION_QUERY` and its
response, `SMSG_CHANGEPLAYER_DIFFICULTY_RESULT` and `CMSG_CHANGEPLAYER_DIFFICULTY`, `CMSG_SET_ALLOW_LOW_LEVEL_RAID2`,
`CMSG_HEARTH_AND_RESURRECT`, `CMSG_ENABLETAXI`, `SMSG_HEALTH_UPDATE`, `SMSG_POWER_UPDATE`.

Movement: `SMSG_MOVE_GRAVITY_DISABLE`, `_ENABLE`, `MSG_MOVE_GRAVITY_CHNG`, `SMSG_SPLINE_MOVE_GRAVITY_DISABLE`,
`_ENABLE`, `MSG_MOVE_SET_PITCH_RATE`, `SMSG_FORCE_PITCH_RATE_CHANGE`, `SMSG_SPLINE_SET_PITCH_RATE`,
`SMSG_MOVE_SET_COLLISION_HGT`, `MSG_MOVE_SET_COLLISION_HGT`, `SMSG_MOVE_SET_CAN_TRANSITION_BETWEEN_SWIM_AND_FLY`,
`_UNSET_`, `MSG_MOVE_UPDATE_CAN_TRANSITION_BETWEEN_SWIM_AND_FLY`, `SMSG_MULTIPLE_MOVES`.

Not wanted beyond 2.4.3's: the dance studio's (unreleased), `SMSG_DEBUG_SERVER_GEO`, `SMSG_MULTIPLE_PACKETS`,
`SMSG_SEND_ALL_COMBAT_LOG`, `CMSG_DECHARGE`, `CMSG_DEBUG_PASSIVE_AURA`, `CMSG_KEEP_ALIVE` (nothing to answer),
`CMSG_CONNECT_TO_FAILED`, `CMSG_SUSPEND_COMMS_ACK`, `CMSG_AUTH_CONTINUED_SESSION` (later builds' connection moves).
