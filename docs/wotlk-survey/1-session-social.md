# 3.3.5a survey 1: session, login and social packets

This survey checks the packets the 3.3.5a build (`-version=ClientWotlk`) sends and reads in these areas:
- the login sequence after character select;
- the character screen;
- the name query, chat and channels, who, contacts;
- groups and raids, guilds and the guild bank;
- mail, auction house, trade;
- petitions and arena teams, GM tickets;
- emotes, time and played time, logout.

It compares each one against the 3.3.5a client and lists the packets and client handlers we are missing. Nothing was built or run.

Sources, in order of trust:
- **decomp**: baaronz/decomp, the 3.3.5a client decompilation. Function names and offsets are cited from it.
- **TC**: TrinityCore 3.3.5, used only where the decomp lacks the handler.

"Ours" is what the 3.3.5a build does today. Unless an `isWotlk` branch exists, that is the 2.4.3 (`isTbc`) layout.

**Opcode numbers.** Every opcode in this area that we define has TC 3.3.5's number. Many have TC's newer names; for example, our `SMSG_FRIEND_LIST` is TC's `SMSG_CONTACT_LIST` and our `SMSG_SERVER_MESSAGE` is `SMSG_CHAT_SERVER_MESSAGE`. The exceptions are the numbers 3.3.5a gives to other messages (docs/VERSIONS.md). Of those, the meeting stone's are live problems; see S1 below.

**How the client reads a packet.** These rules come from `Engine/Source/Base/CDataStore.cpp` and `Net/NetClient/NetClient.cpp`.
- A packet with no handler is dropped silently (`NetClient::ProcessMessage`).
- A read past the end leaves the target variable unchanged. It also sets `m_read = m_size + 1` (`FetchRead`). That state is sticky, so `IsRead()` stays false for the rest of the packet.
- Most handlers then display garbage or defaults.
- A handler that loops `while (!msg->IsRead())` never ends: the client hangs.
- `CGChat::ChatMessageReceived` and the character-screen handlers drop any message they do not read exactly.

**How our server reads a client packet.** Trailing bytes are ignored. A short body throws `PacketException` and disconnects the client (`WorldSession` dispatch, `session/package.d`).

## Prioritized summary

### Client crash or hang
1. **`MSG_RAID_TARGET_UPDATE`, one icon set or cleared: the client hangs.** 3.3.5a reads `u8 0, u64 setter`, then `(u8 icon, u64 target)` pairs `while (!IsRead())` (`Packet_MSG_RAID_TARGET_UPDATE`, `Ui/RaidInfo.cpp`). We send `u8 0, u8 icon, u64 target`, so the loop overreads, `IsRead()` never becomes true, and the client freezes. Fix: under `isWotlk`, write the setter's guid after the 0.
2. **`SMSG_ARENA_TEAM_ROSTER`: missing `u8 hasRatings` after the team id.** The member count decodes as about 0x02000000, and the client tries a huge allocation (see the Arena teams table).

### Blocking (a feature does not work)
3. **`SMSG_INITIAL_SPELLS`: the spellbook is garbage.** 3.3.5a entries are `u32 spell, u16 slot`, and cooldowns start with a `u32 spell` (`Packet_SMSG_INITIAL_SPELLS`, `Player_C.cpp` 4198). We send `u16 spell, u16 0`, and `u16` spell ids in the cooldowns.
4. **`SMSG_ACTION_BUTTONS`: the action bars are empty or garbage.** 3.3.5a reads `u8 state` (0 initial, 1 set, 2 clear), then **144** `u32` (`Packet_SMSG_ACTION_BUTTONS`, `Player_C.cpp` 4065). We send 132 `u32` with no state byte, and `CMSG_SET_ACTION_BUTTON` rejects buttons 132 to 143.
5. **`SMSG_GROUP_LIST`: groups do not work.** 3.3.5a has a new header (`type, subgroup, flags, roles, [lfg], u64 group, u32 counter`) and a `roles` byte per member. The loot block ends with `u8 dungeonDifficulty, u8 raidDifficulty, u8 dynamic`. The type is a flag set: 0x1 battleground, 0x2 raid, 0x8 LFG. We send 2.4.3's layout, and our raid type 1 means "battleground group" to 3.3.5a. The empty list (leaving a group) is also wrong.
6. **`SMSG_PARTY_MEMBER_STATS` and `_FULL`: party and raid frames are garbage.** In 3.3.5a, health and max health are `u32` (ours `u16`), and so are pet health and aura ids. `_FULL` starts with a `u8` arena flag. Mask bit 0x80000 is the vehicle seat.
7. **Mail, auction house, arena UI, arena charters**, from the subsystem tables below:
   - `MSG_AUCTION_HELLO` lacks `u8 enabled`, so the auction window never opens;
   - `CMSG_AUCTION_SELL_ITEM` is misread, so nothing can be listed;
   - `SMSG_MAIL_LIST_RESULT` has the wrong layout, so the mailbox is unreadable;
   - the arena team update fields have the wrong stride (7 in 3.3.5a);
   - `CMSG_PETITION_BUY` is misread, so arena charters cannot be bought.
8. **The meeting stone's opcode numbers are other messages in 3.3.5a** (S1):
   - `SMSG_MEETINGSTONE_COMPLETE` (0x297) is `SMSG_SHOW_MAILBOX`, so the mail frame opens;
   - `SMSG_MEETINGSTONE_IN_PROGRESS` (0x298) is `SMSG_RESET_RANGED_COMBAT_TIMER`, which puts an uninitialised cooldown on Auto Shot-type spells;
   - the client's `CMSG_SET_SAVED_INSTANCE_EXTEND` (0x292, 6 bytes) reaches our `CMSG_MEETINGSTONE_JOIN` handler, which reads 8 bytes and **disconnects** the player;
   - the client's `CMSG_LFG_GET_STATUS` (0x296) reaches `CMSG_MEETINGSTONE_INFO`.

   Fix: compile the meeting stone out of `isWotlk`.

### Wrong display
9. **`SMSG_CHAR_DELETE`: a successful delete shows as an error.** 3.3.5a's response codes inserted `CHAR_CREATE_*` 55–69, so delete success is 71 (0x47). We send 2.4.3's 0x3B, which the client shows as an error (`ClientConnection::HandleCharacterDelete`). Delete codes are 2.4.3's +0x0C.
10. **`SMSG_CHAR_CREATE` name errors show the wrong text.** The `CHAR_NAME_*` codes are 2.4.3's +0x0D in 3.3.5a (`CHAR_NAME_SUCCESS` = 87).
11. **`SMSG_PLAYED_TIME`: `/played` prints nothing.** 3.3.5a adds `u8 show`, an echo of `CMSG_PLAYED_TIME`'s `u8`, so our message always reads as "don't print" (`Packet_SMSG_PLAYED_TIME`, `Client.cpp` 2162).
12. **`SMSG_QUERY_TIME_RESPONSE`: the daily reset time is garbage.** It needs `u32 secondsUntilDailyReset` after the time (`Packet_SMSG_QUERY_TIME_RESPONSE`, `QuestLog.cpp` 812).
13. **`SMSG_GROUP_INVITE`: the popup name loses its first letter.** 3.3.5a reads `u8 canAccept, cstr name, u32, u8 n, n×u32, u32` (`Packet_SMSG_GROUP_INVITE`).
14. Guild bank list and log, `/ginfo`, petition query, item text, GM ticket text, auction lists, and the taken mail item (see the tables).
15. **Small:**
    - `SMSG_PARTY_COMMAND_RESULT` needs a trailing `u32`;
    - `SMSG_CHARACTER_LOGIN_FAILED` 8 means "locked by mobile AH" in 3.3.5a;
    - `SMSG_SET_REST_START` (0x21E) is `SMSG_QUEST_FORCE_REMOVED`, so every login and teleport removes "quest 0";
    - party chat from the leader should be `CHAT_MSG_PARTY_LEADER` (0x33).

### Missing (3.3.5a has it, we don't)
16. **Login packets TC sends that we don't:**
    - `SMSG_UPDATE_TALENT_DATA` (TC's `SMSG_TALENTS_INFO`): the talent frame reads its ranks from it, so it is needed; it belongs with the spells survey;
    - `SMSG_ALL_ACHIEVEMENT_DATA`;
    - `SMSG_EQUIPMENT_SET_LIST`;
    - `MSG_SET_RAID_DIFFICULTY`;
    - `SMSG_LEARNED_DANCE_MOVES`;
    - `SMSG_MOTD`: optional, since our system-chat MOTD works.
17. **Unhandled client packets**, worst first:
    - `CMSG_SET_CONTACT_NOTES`;
    - `MSG_PARTY_ASSIGNMENT` (main tank and assist);
    - the channel pane: `CMSG_CHANNEL_DISPLAY_LIST`, `CMSG_GET_CHANNEL_MEMBER_COUNT`, `CMSG_SET_CHANNEL_WATCH`/`CLEAR_CHANNEL_WATCH`, `CMSG_DECLINE_CHANNEL_INVITE`;
    - `CMSG_CHAR_CUSTOMIZE`, `CMSG_CHAR_FACTION_CHANGE`, `CMSG_CHAR_RACE_CHANGE`; these matter only once the `customizationFlags` in the character list are set;
    - `CMSG_SET_PLAYER_DECLINED_NAMES` (Russian clients);
    - `CMSG_COMPLAIN`, `CMSG_GMSURVEY_SUBMIT`;
    - `CMSG_AUCTION_LIST_PENDING_SALES`;
    - the calendar, LFD and voice opcodes: the features are absent, and silently ignoring the packets is safe.

    `CMSG_KEEP_ALIVE` and `CMSG_PLAYER_LOGOUT` are unhandled too; ignoring them is fine.

**Outside this area, the same `while (!IsRead())` hang** can hit three other handlers, for the spell and combat surveys:
- the pet spell-cooldown handler (`Magic/MagicClient/Spell_C.cpp` 1571);
- `Packet_SMSG_DISPEL_FAILED` (`UnitCombatLog_C.cpp` 1139);
- `CGUnit_C::OnAuraUpdate` (`Unit_C.cpp` 13590).

Any of those packets sent 1 to 3 bytes off freezes the client.

## Login sequence (after `CMSG_PLAYER_LOGIN`)

Order today (`session/charscreen.d sendLoginPackets`):
1. `MSG_SET_DUNGEON_DIFFICULTY`, `LOGIN_VERIFY_WORLD`, `ACCOUNT_DATA_TIMES`, `FEATURE_SYSTEM_STATUS`, `EXPECTED_SPAM_RECORDS`, the MOTD as system chat;
2. `SET_REST_START`, `BINDPOINTUPDATE`, `TUTORIAL_FLAGS`, `INSTANCE_DIFFICULTY`, `INITIAL_SPELLS`, `SEND_UNLEARN_SPELLS`, the spell modifiers, `ACTION_BUTTONS`, `INITIALIZE_FACTIONS`, `LOGIN_SETTIMESPEED`, `SET_PROFICIENCY` ×2;
3. the player's create block, `TIME_SYNC_REQ`, the contact list, `INIT_WORLD_STATES`, weather.

| packet | 3.3.5a layout (source) | ours | impact | fix |
|---|---|---|---|---|
| SMSG_LOGIN_VERIFY_WORLD 0x236 | u32 map, 4×f32 (decomp `Packet_SMSG_LOGIN_VERIFY_WORLD`, `Client.cpp` 973) | same | OK | — |
| SMSG_ACCOUNT_DATA_TIMES 0x209 | u32 time, u8, u32 mask, a u32 for each set bit (decomp) | `isWotlk` branch | OK | — |
| SMSG_FEATURE_SYSTEM_STATUS 0x3C9 | u8 complaints, u8 voice (decomp `Player_C.cpp` 9722) | `[2, 0]` | OK | — |
| SMSG_EXPECTED_SPAM_RECORDS 0x332 | u32 n, n×cstr (decomp `CGChat::OnCheckReloadSpamFilter`) | same | OK | — |
| MOTD | 3.3.5a has `SMSG_MOTD` 0x33D: u32 lines, n×cstr (decomp `CKBSystem.cpp` 29); TC uses it | system-chat lines | OK (cosmetic: TC's MOTD packet is shown the same way) | optional: send `SMSG_MOTD` |
| SMSG_SET_REST_START 0x21E | in 3.3.5a 0x21E is `SMSG_QUEST_FORCE_REMOVED`, u32 questId (decomp `Packet_SMSG_QUEST_FORCE_REMOVE`, `Player_C.cpp` 3933); 3.3.5a has no rest-start packet | `u32 0` at every login and teleport | wrong (minor): a quest-0 lookup, no error text | don't send under `isWotlk` |
| SMSG_BINDPOINTUPDATE 0x155 | 3×f32, u32 map, u32 zone (TC `SendBindPointUpdate`) | same | OK | — |
| SMSG_TUTORIAL_FLAGS 0x0FD | the rest of the packet as the bit field, 32 bytes (decomp `CGTutorial::OnTutorialFlags`) | 8×u32 | OK | — |
| MSG_SET_DUNGEON_DIFFICULTY 0x329 | u32 difficulty, u32 1, u32 inGroup (TC `SendDungeonDifficulty`) | same | OK | — |
| MSG_SET_RAID_DIFFICULTY 0x4EB | u32 difficulty, u32 1, u32 inGroup (TC `SendRaidDifficulty`) | not sent | missing: the raid difficulty UI keeps its default | send 0 (10-player) at login |
| SMSG_INSTANCE_DIFFICULTY 0x33B | u32 difficulty, u32 dynamic (TC `SendInitialPacketsBeforeAddToMap`) | u32, u32 0 | OK | — |
| SMSG_INITIAL_SPELLS 0x12A | u8, u16 n, n×(**u32 spell**, u16 slot), u16 m, m×(**u32 spell**, u16 item, u16 category, u32 ms, u32 categoryMs with 0x80000000 for "on hold") (decomp `Packet_SMSG_INITIAL_SPELLS`, `Player_C.cpp` 4198; `InitialSpellStruct`) | `InitialSpell{u16,u16}`, `InitialCooldown{u16 spell,…}` (`protocol/spell.d`) | **blocking**: the spellbook and cooldowns are garbage | `isWotlk`: `uint spell` in both. The related `SMSG_LEARNED_SPELL`/`SMSG_REMOVED_SPELL` are also `u32` in 3.3.5a; they go to the spells survey |
| SMSG_SEND_UNLEARN_SPELLS 0x41E | u32 n, n×u32 (decomp 5726) | u32 0 | OK | — |
| SMSG_ACTION_BUTTONS 0x129 | **u8 state** (0 initial, 1 set and validate, 2 clear and mark pending), then **144**×u32: action in the low 24 bits, type in the high byte; 0x20 is an equipment set (decomp `Packet_SMSG_ACTION_BUTTONS`, `Player_C.cpp` 4065; `s_actionButtons[144]`) | 132×u32, no state | **blocking**: if the first button's low byte is over 2 the packet is ignored; otherwise the bars are misaligned | `isWotlk`: `maxActionButtons = 144`, prefix `u8 0`. `CMSG_SET_ACTION_BUTTON` keeps its layout (u8 slot, u32) |
| SMSG_INITIALIZE_FACTIONS 0x122 | u32 n, n×(u8 flags, i32 standing) (decomp `ReputationInfo.cpp` 767) | 128 entries | OK | — |
| SMSG_LOGIN_SETTIMESPEED 0x042 | u32 packed time, f32 speed, u32 holidayOffset (decomp) | `isWotlk` field | OK | — |
| SMSG_SET_PROFICIENCY 0x127 | u8 class, u32 mask (decomp 1275) | same | OK | — |
| SMSG_UPDATE_TALENT_DATA 0x4C0 (TC `SMSG_TALENTS_INFO`) | the talent groups and ranks (decomp `Packet_SMSG_TALENTS_INFO`) | not sent | missing: 3.3.5a's talent frame takes its ranks from this, not from the spellbook (medium confidence about how it looks without it) | the spells survey owns it; it must be in the login sequence |
| SMSG_ALL_ACHIEVEMENT_DATA 0x47D | achievements and criteria, ended by −1 | not sent | missing feature (empty achievement UI) | send an empty list (two −1 terminators) until achievements exist |
| SMSG_EQUIPMENT_SET_LIST 0x4BC | u32 n, … | not sent | missing feature | send `u32 0` |
| SMSG_LEARNED_DANCE_MOVES 0x455 | u32, u32 (TC sends 0, 0) | not sent | none | optional |
| SMSG_TRIGGER_CINEMATIC 0x0FA | u32 | same | OK | — |

## Character screen

| packet | 3.3.5a layout (source) | ours | impact | fix |
|---|---|---|---|---|
| SMSG_CHAR_ENUM 0x03B | as ours, with `u32 customizeFlags` and 23 × (u32 display, u8 invType, u32 enchantAura), then optional race-restriction bytes (decomp `RealmConnection::HandleCharEnum`) | `isWotlk` branch | OK | — |
| SMSG_CHAR_CREATE 0x03A | u8 code; success = 47 (`CHAR_CREATE_SUCCESS`); the `CHAR_CREATE_*` codes 46–54 are as in 2.4.3 (decomp `s_errorTokens`, `ClientServices.cpp` 41; TC `ResponseCodes`) | `CharacterResponse` OK; name failures send `CharNameResult` 2.4.3 codes (0x4C NO_NAME …) | wrong display: a name error shows another message (0x4C is `CHAR_LOGIN_IN_PROGRESS` in 3.3.5a) | `CharNameResult` under `isWotlk`: SUCCESS 0x57, FAILURE 0x58, NO_NAME 0x59, TOO_SHORT 0x5A, TOO_LONG 0x5B, INVALID_CHARACTER 0x5C, MIXED_LANGUAGES 0x5D, PROFANE 0x5E, RESERVED 0x5F, THREE_CONSECUTIVE 0x62 |
| SMSG_CHAR_DELETE 0x03C | u8 code; `Complete(result == CHAR_DELETE_SUCCESS)`; IN_PROGRESS 70, SUCCESS 71, FAILED 72, LOCKED_FOR_TRANSFER 73, GUILD_LEADER 74, ARENA_CAPTAIN 75 (decomp `ClientConnection::HandleCharacterDelete`) | 0x3A–0x3E (2.4.3) | **wrong display, looks blocking**: the character is deleted, but the client shows an error (0x3B = `CHAR_CREATE_LEVEL_REQUIREMENT`) | `isWotlk` values 0x46–0x4B; a real `GUILD_LEADER` (74) |
| SMSG_CHARACTER_LOGIN_FAILED 0x041 | u8: 1 no world, 2 duplicate, 3 no instances, 4 disabled, 5 no character, 6 locked for transfer, 7 billing, **8 mobile AH**, anything else = failed (decomp `ClientConnection::HandleCharacterLoginFailed`) | `CHAR_LOGIN_FAILED = 8` | wrong display (rare) | `isWotlk`: send e.g. 0 for a generic failure |
| SMSG_CHAR_RENAME 0x2C8 | u8 result (0 = success, 50 = name in use, else "rename failed"); then u64, cstr if more data (decomp `CGlueMgr::OnCharRenameResult`) | success sends 0 | OK | — |
| CMSG_CHAR_RENAME | u64, cstr (decomp `CGlueMgr`) | same | OK | — |
| CMSG_CHAR_CUSTOMIZE 0x473 → SMSG_CHAR_CUSTOMIZE 0x474 | u64, cstr name, u8 sex, skin, hairColor, hairStyle, facialHair, face; reply: u8 result, then (if 0) u64, cstr, u8 sex, skin, face, hairStyle, hairColor, facialHair (decomp `CGlueMgr::CustomizeCharacter`, `OnCharCustomizeResult`) | none | missing feature: only reachable once we set `customizeFlags` bit 0x1 | implement along with the paid-customization `at_login` flag |
| CMSG_CHAR_FACTION_CHANGE 0x4D9 / CMSG_CHAR_RACE_CHANGE 0x4F8 | as customize plus race (decomp `CGlueMgr::FactionChange`) | none | missing feature (flags 0x10000, 0x100000) | later |
| CMSG_SET_PLAYER_DECLINED_NAMES 0x419 → SMSG_…_RESULT 0x41A | ruRU only (decomp `OnCharDeclineResult`) | none | missing for ruRU clients | low |
| CMSG_CHAR_DELETE / CMSG_PLAYER_LOGIN / CMSG_CHAR_ENUM | u64 / u64 / empty | same | OK | — |
| SMSG_REALM_SPLIT 0x38B | u32 realm, u32 state, cstr date (decomp `OnRealmSplitMsg`) | same | OK | — |

## Name query, time, played time, logout, emotes

| packet | 3.3.5a layout (source) | ours | impact | fix |
|---|---|---|---|---|
| SMSG_NAME_QUERY_RESPONSE 0x051 | packed guid, u8 result (0 found); if found: cstr name, cstr realm, u8 race, u8 sex, u8 class, u8 declined [+5 cstr] (decomp `ReceiveName`, `DBCacheInstances.cpp` 272) | `isWotlk` branch | OK. An unknown guid gets no answer, where 3.3.5a expects `u8 1` (the cache keeps the request pending) | optional: answer `packed guid, u8 1` for an unknown guid |
| SMSG_QUERY_TIME_RESPONSE 0x1CF | u32 time, **u32 secondsUntilDailyReset** (decomp `QuestLog.cpp` 812) | u32 time | wrong display: the daily quests' reset timer is garbage | `isWotlk`: add the seconds until the next daily reset |
| CMSG_PLAYED_TIME 0x1CC → SMSG_PLAYED_TIME 0x1CD | request: u8 trigger. Reply: u32 total, u32 level, **u8 show** (decomp `Packet_SMSG_PLAYED_TIME`, `Client.cpp` 2162; TC `RequestPlayedTime`) | reply has no u8 | wrong display: `/played` and `TIME_PLAYED_MSG` never fire | `isWotlk`: read the u8, echo it |
| SMSG_LOGOUT_RESPONSE / COMPLETE / CANCEL_ACK | u32 reason, u8 instant / empty / empty (decomp `RealmConnection::HandleLogoutResponse`) | same | OK | — |
| SMSG_EMOTE 0x103 | u32 emote, u64 guid (decomp `Packet_SMSG_EMOTE`) | same | OK | — |
| SMSG_TEXT_EMOTE 0x105 | u64, u32 emote, u32 num, u32 len, name (decomp `CGChat::OnTextEmote`) | same | OK | — |
| CMSG_TEXT_EMOTE / CMSG_EMOTE | u32, u32, u64 / u32 | same | OK | — |
| SMSG_NOTIFICATION 0x1CB | cstr (decomp `Client.cpp` 374) | same | OK | — |
| SMSG_CHAT_SERVER_MESSAGE 0x291 (our SMSG_SERVER_MESSAGE) | u32 id, cstr (decomp `CGChat::OnServerMessage`) | same | OK | — |
| SMSG_TITLE_EARNED 0x373 | u32 title, u32 earned (decomp `OnTitleEarned`) | same | OK | — |

## Chat and channels

| packet | 3.3.5a layout (source) | ours | impact | fix |
|---|---|---|---|---|
| SMSG_MESSAGECHAT 0x096 (player and system) | u8 type, u32 lang, u64 sender, u32 0; GM chat: u32+name; `CHANNEL`: cstr; u64 target, u32 len, text, u8 tag. A message not read to the byte is dropped (decomp `CGChat::ChatMessageReceived`, `ChatFrame.cpp` 1485) | 2.4.3 branch, the same layout | OK | — |
| SMSG_MESSAGECHAT (monster, raid boss, BG system) | monster: u32 len, name, u64 target, [u32 len, name if the target is not a player or pet], u32 len, text, u8. BG system: u64 target, [name], text, u8 (same function) | 2.4.3 branch, the same layout | OK | — |
| ChatType numbers | 0 system … 0x11 channel … 0x2C/0x2D battleground, plus 0x30 achievement, 0x31 guild achievement, 0x33 party leader (TC `ChatMsg`) | 2.4.3's numbers, the same | OK; `CHAT_MSG_PARTY_LEADER` (0x33) is neither sent nor accepted | send party chat from the leader as 0x33 (TC `HandleMessagechatOpcode`); accept 0x33 inbound as party |
| CMSG_MESSAGECHAT 0x095 | u32 type, u32 lang, [cstr target for whisper and channel], cstr text; addon: lang 0xFFFFFFFF (decomp `ChatFrame_Scripts.cpp` 254, 905) | same | OK | — |
| SMSG_CHANNEL_NOTIFY 0x099 | u8 notify, cstr channel; YOU_JOINED(2): u8 flags, u32 zoneChannelId, u32, [cstr]; YOU_LEFT(3): u32 id, u8 suspended; others a guid, guid pair or string (decomp `CGChat::OnChannelNotify` 2461) | 2.4.3 branch: (u8, u32, u32) and (u32, u8) | OK | — |
| SMSG_CHANNEL_LIST 0x09B | u8 display (1: the channel pane's list, 0: the chat frame's), cstr, u8 flags, u32 n, n×(u64, u8) (decomp `CGChat::OnChannelList` 3352) | display 1 (as TC) | OK | — |
| CMSG_JOIN_CHANNEL / CMSG_LEAVE_CHANNEL | u32 zoneChannelId, u8, u8, cstr, cstr / u32, cstr (decomp `ChatFrame.cpp` 4349, 4935) | 2.4.3 branch, the same | OK | — |
| CMSG_CHANNEL_DISPLAY_LIST 0x3D2, CMSG_GET_CHANNEL_MEMBER_COUNT 0x3D4 → SMSG_CHANNEL_MEMBER_COUNT 0x3D5, CMSG_SET_CHANNEL_WATCH 0x3EF, CMSG_CLEAR_CHANNEL_WATCH 0x3F3, CMSG_DECLINE_CHANNEL_INVITE 0x410 | the channel pane (TC `ChannelHandler.cpp`) | not handled | missing feature: the channel pane shows no member counts or lists | handle them (cstr channel; the count reply is cstr, u8 flags, u32 count) |
| voice opcodes (CMSG_CHANNEL_VOICE_ON/OFF, CMSG_CHANNEL_SILENCE_*, CMSG_SET_ACTIVE_VOICE_CHANNEL …) | voice chat | not handled | none: we send voice disabled | — |
| CMSG_CHAT_IGNORED 0x225 | u64, u8 (decomp `CGChat::SendIgnoredResponse`) | handled | OK | — |
| CMSG_COMPLAIN 0x3C7 | spam report (chat and mail) | not handled | missing feature (we enable complaints in `FEATURE_SYSTEM_STATUS`) | handle, or send complaints 0 |

## Who and contacts

| packet | 3.3.5a layout (source) | ours | impact | fix |
|---|---|---|---|---|
| SMSG_WHO 0x063 | u32 n, u32 total; n×(cstr, cstr guild, u32 level, u32 class, u32 race, u8 gender, u32 zone) (decomp `Packet_SMSG_WHO`, `FriendList.cpp` 975) | 2.4.3 branch, the same | OK | — |
| CMSG_WHO 0x062 | u32 min, u32 max, cstr, cstr, u32 race, u32 class, u32 n, n×u32, u32 m, m×cstr (decomp `FriendList.cpp` 760) | same | OK | — |
| SMSG_CONTACT_LIST 0x067 (our SMSG_FRIEND_LIST) | u32 listFlags, u32 n; n×(u64, u32 flags, cstr note, [friend: u8 status, (online) u32 area, level, class]) (decomp `FriendList::ReadPacket`) | `contactList` (2.4.3 branch) | OK | — |
| SMSG_FRIEND_STATUS 0x068 | u8 result, u64; ONLINE: u8, 3×u32; ADDED_ONLINE: cstr note, u8, 3×u32; ADDED_OFFLINE: cstr note (decomp `FriendList::HandleStatus`) | 2.4.3 branch, the same; `FriendsResult` numbers equal TC's | OK | — |
| SMSG_IGNORE_LIST 0x06B | gone in 3.3.5a (0x06B is `CMSG_SET_CONTACT_NOTES`) | not sent in the `isTbc` builds | OK | — |
| CMSG_CONTACT_LIST 0x066 (our CMSG_FRIEND_LIST) | u32 flags | handled | OK | — |
| CMSG_ADD_FRIEND 0x069 | cstr name, cstr note | name read; the note is ignored | OK (notes are not kept) | — |
| CMSG_SET_CONTACT_NOTES 0x06B | u64, cstr note | not handled | missing feature: friend notes are lost | store the note; send it in the contact list |
| CMSG_WHOIS 0x064 → SMSG_WHOIS | GM only | not handled | none | — |

## Groups and raids

| packet | 3.3.5a layout (source) | ours | impact | fix |
|---|---|---|---|---|
| SMSG_GROUP_LIST 0x07D | u8 groupType (**flags: 0x1 BG, 0x2 raid, 0x4 ?, 0x8 LFG**), u8 subgroup, u8 flags (0x1 assistant, 0x2 main tank, 0x4 main assist), **u8 roles**, [0x8: u8 lfgState, u32 dungeon], u64 group, **u32 counter** (the client drops a counter it has seen for the same group), u32 n; n×(cstr, u64, u8 online, u8 subgroup, u8 flags, **u8 roles**); u64 leader; if n: u8 method, u64 looter, u8 threshold, u8 dungeonDiff, **u8 raidDiff, u8 dynamic** (decomp `Packet_SMSG_GROUP_LIST`, `Player_C.cpp` 11523; TC `Group::SendUpdateToPlayer`) | 2.4.3: type, u8 bg, u8 sub, u8 assistant, u64, u32 n; members without roles; no counter; loot block ends with the dungeon difficulty; raid type = 1 | **blocking**: everything after the header misparses, and a raid reads as a BG group | `isWotlk` writer: type = 0 or 0x2 (raid), roles 0, a per-group counter that increases on each send |
| SMSG_GROUP_LIST (no group) | u8 0x10, u8 0, u8 0, u8 0, u64 group, u32 counter, u32 0, u64 0: 28 bytes (TC `Group::RemoveMember`) | 24 zero bytes | blocking-ish: the client may keep its group frame after leaving | `isWotlk`: 28 bytes as TC; optional `SMSG_REAL_GROUP_UPDATE` (u8 flags, u32 n, u64 leader) |
| SMSG_PARTY_MEMBER_STATS 0x07E | packed guid, u32 mask; 0x1 u16 status; 0x2 **u32** hp; 0x4 **u32** maxhp; 0x8 u8 power type; 0x10/0x20 u16; 0x40 u16 level; 0x80 u16 zone; 0x100 2×u16; 0x200 u64 mask + n×(**u32 aura**, u8 flags); 0x400 u64 pet; 0x800 cstr; 0x1000 u16 model; 0x2000/0x4000 **u32** pet hp; 0x8000 u8; 0x10000/0x20000 u16; 0x40000 u64 mask + auras; **0x80000 u32 vehicle seat** (decomp `Packet_HandlePartyMemberStats`, `Player_C.cpp` 12910; TC `BuildPartyMemberStatsChangedPacket`) | 2.4.3: hp/maxhp and pet hp u16 | **wrong display**: party and raid frames show garbage health, and every field after it shifts | `isWotlk`: u32 health fields; auras u32 when sent |
| SMSG_PARTY_MEMBER_STATS_FULL 0x2F2 | **u8 arena** first, then as above (decomp same) | no leading byte; u16 hp | wrong display: the guid misparses, so the stats go to the wrong unit | `isWotlk`: prefix `u8 0` |
| SMSG_GROUP_INVITE 0x06F | u8 canAccept (0: "already in a group"), cstr inviter, u32 dungeon type, u8 n, n×u32, u32 (decomp `Packet_SMSG_GROUP_INVITE`, `Player_C.cpp` 4234) | cstr inviter | wrong display: the popup name loses its first letter (the first character is read as `canAccept`) | `isWotlk`: `u8 1, name, u32 0, u8 0, u32 0` |
| SMSG_PARTY_COMMAND_RESULT 0x07F | u32 op, cstr, u32 result, **u32 value** (an LFG cooldown) (decomp 4923) | no trailing u32 | wrong display (minor: the value is uninitialised; it is only used for LFG results) | append `u32 0`; `PartyResult` numbers equal TC's |
| SMSG_GROUP_DECLINE / SET_LEADER / UNINVITE / DESTROYED | cstr / cstr / empty / empty (decomp) | same | OK | — |
| MSG_RAID_TARGET_UPDATE 0x321 | u8 full; if 0: **u64 setter**; then pairs (u8 icon, u64 target) `while (!IsRead())` (decomp `Ui/RaidInfo.cpp` 386) | single: u8 0, u8 icon, u64 | **client hang** (endless loop after the overread) | `isWotlk`: write the setter's guid |
| MSG_RAID_READY_CHECK / _CONFIRM / _FINISHED | u64 initiator / u64, u8 / empty (decomp `RaidInfo.cpp` 572, 432, 92) | 2.4.3 branch, the same; FINISHED number already +1 | OK | — |
| MSG_RANDOM_ROLL / MSG_MINIMAP_PING | u32 min, max, result, u64 / u64, f32, f32 | same | OK | — |
| CMSG_GROUP_INVITE / ACCEPT / UNINVITE_GUID | cstr, **u32** / **u32 roles** / u64, **cstr reason** (decomp `Player_C.cpp` 1657, 1679, 1668) | the extra fields are ignored (trailing) | OK | — |
| CMSG_GROUP_CHANGE_SUB_GROUP / CMSG_REQUEST_PARTY_MEMBER_STATS | cstr, u8 / u64 | same | OK | — |
| MSG_PARTY_ASSIGNMENT 0x38E | u8 assignment (main tank 0 / main assist 1), u8 set, u64 (decomp `Player_C.cpp` 2063) | not handled | missing feature (the main tank and assist flags in the raid frame) | handle; set member flags 0x2 and 0x4 in the group list |
| MSG_SET_RAID_DIFFICULTY 0x4EB, CMSG_SET_ALLOW_LOW_LEVEL_RAID1/2, CMSG_OPT_OUT_OF_LOOT 0x409 | 3.3.5a raid options | not handled | missing feature | later |

### S1: meeting-stone numbers that 3.3.5a uses for other messages

| our opcode (number) | 3.3.5a meaning (TC; decomp handler) | effect today | fix |
|---|---|---|---|
| SMSG_MEETINGSTONE_SETQUEUE 0x295 | SMSG_TEST_DROP_RATE_RESULT (`PH_LOOT_OPCODES`) | a loot-debug handler gets our bytes (unknown effect) | gate every meeting-stone packet and handler on `!isWotlk` |
| SMSG_MEETINGSTONE_COMPLETE 0x297 | SMSG_SHOW_MAILBOX (`Packet_SMSG_SHOW_MAILBOX`, u64) | the mail frame opens (MAIL_SHOW) | ditto |
| SMSG_MEETINGSTONE_IN_PROGRESS 0x298 | SMSG_RESET_RANGED_COMBAT_TIMER (decomp `Spell_C.cpp` 5691, u32 cooldown) | Auto Shot-type spells get a cooldown of an uninitialised value | ditto |
| SMSG_MEETINGSTONE_MEMBER_ADDED 0x299 | SMSG_CHAT_NOT_IN_PARTY | a "not in party" error | ditto |
| SMSG_MEETINGSTONE_JOINFAILED 0x2BB | SMSG_LFG_ROLE_CHOSEN (`LFGPacketHandler`) | LFG UI garbage | ditto |
| CMSG_MEETINGSTONE_JOIN 0x292 (reads u64) | CMSG_SET_SAVED_INSTANCE_EXTEND: u32 map, u8 difficulty, u8 extend, 6 bytes (TC) | the raid-info "extend lock" button **disconnects** the player (short packet) | ditto; handle the 3.3.5a meaning later |
| CMSG_MEETINGSTONE_INFO 0x296 | CMSG_LFG_GET_STATUS (empty) | answered with 0x295 | ditto |
| CMSG_MEETINGSTONE_LEAVE 0x293 | SMSG_LFG_OFFER_CONTINUE (server to client) | never sent by the client | ditto |

## Mail, auction house, trade, GM tickets

Sources: the baaronz/decomp 3.3.5a client (`Ui/MailInfo.cpp`, `Ui/MailInfo_Scripts.cpp`, `Ui/AuctionHouse.cpp`,
`Ui/AuctionHouse_Scripts.cpp`, `Object/ObjectClient/Trade_C.cpp`, `Ui/GMTicketInfo.cpp`, `Ui/GMSurveyInfo.cpp`,
`WowSvcs/WowSvcsClient/ClientServices.cpp`), and TrinityCore 3.3.5 (`Server/Packets/MailPackets.cpp`,
`Handlers/ItemHandler.cpp`, `AuctionHouse/AuctionHouseMgr.cpp`, `Handlers/AuctionHouseHandler.cpp`,
`Handlers/TradeHandler.cpp`, `Tickets/TicketMgr.cpp`) where the decomp has no handler.

All opcode numbers in this area match TC 3.3.5's `Opcodes.h`. The 3.3.5a build uses the `isTbc` branches throughout this area; none
has an `isWotlk` branch yet.

The client's read rules are in the intro. No handler in this subsection loops on `IsRead()`, so a wrong layout here garbles the display but does not hang the client.

### Mail

| packet | 3.3.5a layout (source) | ours (3.3.5a build) | impact | fix |
|---|---|---|---|---|
| SMSG_MAIL_LIST_RESULT 0x23B | `u32 totalCount, u8 shown`; each letter: `u16 size, u32 id, u8 type, (type 0: u64 sender; 1..5: u32 entry), u32 cod, u32 package, u32 stationery, u32 money, u32 flags, f32 daysLeft, u32 templateId, cstr subject, cstr body, u8 items`; each item: `u8 slot, u32 itemLowGuid, u32 entry, 7×(u32 enchId, u32 duration, u32 charges), u32 randomPropId, u32 suffixFactor, u32 count, u32 spellCharges, u32 maxDur, u32 dur, u8 unlocked` (decomp `Packet_SMSG_MAIL_LIST_RESULT` 0x00571C50; TC `MailListEntry`/`MailAttachedItem`) | TBC `writeTbcLetter`: no leading `u32 total`; an extra `u32 itemTextId` before package; no body string; 6 enchantment triples, not 7; `u8 count`, not u32; no trailing `u8 unlocked` | **blocking (mail)**: the first byte is read as part of `total`, so every letter is misparsed. The mailbox shows garbage or nothing, and the body is never shown. No crash: the slot index is clamped and strings are bounded. | Add an `isWotlk` writer: prefix `u32 total`. Per letter: drop itemTextId, write the body text inline (load `item_text` by `itemTextId`), 7 enchant triples, u32 count, trailing `u8 1`. Recompute `size`. High confidence. |
| SMSG_SEND_MAIL_RESULT 0x239 | `u32 mailId, u32 action, u32 error`; error 1: `u32 equipError`; action 2 (item taken) with error 0 or 21: `u32 itemLowGuid, u32 countInInventory` (decomp `Packet_SMSG_SEND_MAIL_RESULT` 0x005717B0) | Same layout. But `handleMailTakeItem` passes the item's **entry** where the client expects the attachment's low guid (`sendMailResult(..., 0, entry, count)`) | wrong display: `CGMailInfo::RemoveItem` matches on `m_itemGuid`, so the taken item stays shown in the letter until the list reloads. Auto-loot of multi-item letters keeps looping on it. | Pass the item's low guid (`record.guid`). The same bug probably affects 2.4.3. High confidence. |
| CMSG_SEND_MAIL 0x238 | `u64 mailbox, cstr to, cstr subject, cstr body, u32 stationery, u32 package, u8 n, n×(u8 slot, u64 itemGuid), u32 money, u32 cod, u64 0, u8 0` (decomp `MailInfo_Scripts.cpp` SendMail ~l.990; TC `SendMail::Read`) | TBC struct: reads up to `cod`. The trailing `u64+u8` is ignored. Only one item is kept, so more than one gives "too many attachments" (existing design). | ok | None needed. Note the 12-attachment limit as a known gap. |
| CMSG_MAIL_DELETE 0x249 | `u64 mailbox, u32 id, u32 reason/templateId` (decomp l.861/914) | `ClientMailAction` (mailbox, id). The extra u32 is ignored. | ok | — |
| CMSG_MAIL_RETURN_TO_SENDER 0x248 | `u64 mailbox, u32 id, u64 senderGuid` (decomp `MailInfo_Scripts.cpp` l.679) | (mailbox, id). The rest is ignored. | ok | — |
| CMSG_MAIL_TAKE_ITEM 0x246 | `u64 mailbox, u32 id, u32 itemLowGuid` (decomp l.1187) | (mailbox, id). The attachment id is ignored, since we keep one item per letter. | ok now. Needed once letters carry several items. | — |
| CMSG_MAIL_TAKE_MONEY / MARK_AS_READ / CREATE_TEXT_ITEM / CMSG_GET_MAIL_LIST | `u64 mailbox, u32 id` / `u64 mailbox` (decomp) | same | ok | — |
| CMSG_ITEM_TEXT_QUERY 0x243 | `u64 itemGuid`: the item-text cache is keyed by item guid (decomp `DBCacheInstances.cpp` `g_itemTextDBCache<…, uint64_t>`; TC `HandleItemTextQuery`) | `ClientItemTextQuery { uint textId }`: reads the item guid's low half as a text id | wrong display: "Plain Letter" copies and other readable items show the wrong text or none | `isWotlk`: read the u64 guid, find the item in the player's inventory, and answer with its `textId_`. Medium-high confidence. |
| SMSG_ITEM_TEXT_QUERY_RESPONSE 0x244 | `u8 0 (has text), u64 itemGuid, cstr text`, or `u8 1` for none (TC `HandleItemTextQuery`) | `u32 textId, cstr text` | wrong display: the item's text is unreadable | Change to the TC layout. The decomp's generic `DBCache` response reader is not in the local copy, so this layout is from TC only. Medium confidence. |
| MSG_QUERY_NEXT_MAIL_TIME 0x284 | `f32 nextTime, u32 n, n×(u64 senderGuid, u32 entry, u32 type, u32 stationery, f32 timeLeft)`, max 3 (decomp `Packet_MSG_QUERY_NEXT_MAIL_TIME` 0x0056DAF0) | `f32, u32 0` (TBC branch) | ok. The minimap mail tooltip names no senders (missing feature). | Optional: list up to 3 unread senders |
| SMSG_RECEIVED_MAIL 0x285 | `f32 delay` (decomp 0x00571A10) | 4 zero bytes (= 0.0f) | ok | — |
| SMSG_SHOW_MAILBOX 0x297 | `u64 mailboxGuid` (decomp 0x0056DBC0) | not defined. Our `SMSG_MEETINGSTONE_COMPLETE` uses 0x297 with an empty body. | missing feature: a mailbox opened from gossip or Mobile Mailbox. **Cross-area:** any meeting-stone "complete" sent to a 3.3.5a client is read as SHOW_MAILBOX with guid 0 and fires MAIL_SHOW. | Add the opcode under `isWotlk`. Never send meeting-stone packets on 3.3.5a. |
| CMSG_COMPLAIN 0x3C7 (mail spam report) | `u8 0, u64 sender, u32 0, u32 mailId, u32 0` (decomp `MailInfo.cpp` l.966) | unhandled, so ignored | missing feature (spam report) | Handle together with the chat complaint (other area) |

### Auction house

| packet | 3.3.5a layout (source) | ours (3.3.5a build) | impact | fix |
|---|---|---|---|---|
| MSG_AUCTION_HELLO 0x255 (server→client) | `u64 auctioneer, u32 houseId, u8 enabled` (decomp `Packet_MSG_AUCTION_HELLO`; TC `AuctionHelloResponse.OpenForBusiness`, "3.3.3") | `u64, u32`: no `enabled` byte | **blocking (AH)**: `enabled` keeps its initial 0, so the client fires `AUCTION_HOUSE_DISABLED` and the auction window never opens. This affects both a right-click on the auctioneer and the gossip path. | `isWotlk`: append `u8 1`. High confidence. |
| CMSG_AUCTION_SELL_ITEM 0x256 | `u64 auctioneer, u32 n, n×(u64 itemGuid, u32 count), u32 bid, u32 buyout, u32 durationMinutes` (720/1440/2880) (decomp `CGAuctionHouse::SellNextItem` 0x0059BA80; TC `HandleAuctionSellItem`) | `{u64 auctioneer, u64 itemGuid, u32 bid, u32 buyout, u32 minutes}` | **blocking (selling)**: the itemGuid read is `n` plus the low half of the guid, and every field after it is shifted. The item is never found, so nothing can be listed. | `isWotlk` struct with the item array. Support n=1 at minimum; a stack split across several items is multisell. High confidence. |
| SMSG_AUCTION_LIST_RESULT / OWNER_LIST_RESULT / BIDDER_LIST_RESULT 0x25C/0x25D/0x265 | `u32 n`; each: `u32 id, u32 entry, 7×(u32 ench, u32 dur, u32 charges), u32 randProp, u32 suffix, u32 count, u32 charges, u32 flags, u64 owner, u32 minBid, u32 minIncrement, u32 buyout, u32 msLeft, u64 bidder, u32 bid`; then `u32 total, u32 searchDelay` (decomp `Packet_SMSG_AUCTION_LIST_RESULT` 0x0059E160, OWNER 0x0059E480, BIDDER 0x0059ECD0; TC `BuildAuctionInfo`) | TBC branch: **6** enchant triples per line | wrong display: every line after the first is shifted 12 bytes, so the item, owner, prices and time are garbage. The count is right, so there is no runaway allocation. | `isWotlk ? 7 : 6` triples. High confidence. |
| CMSG_AUCTION_LIST_ITEMS 0x258 | `u64, u32 page, cstr name, u8 minLvl, u8 maxLvl, u32 invType, u32 class, u32 subclass, u32 quality, u8 usable, u8 getAll, u8 nSort, nSort×(u8 col, u8 reversed)` (decomp `AuctionHouse_Scripts.cpp` l.532) | reads through `usable`. The rest is ignored. | ok. `getAll` (the full scan) is not supported: missing feature. | Optional |
| CMSG_AUCTION_LIST_OWNER_ITEMS / LIST_BIDDER_ITEMS / PLACE_BID / REMOVE_ITEM | `u64, u32 page` / `u64, u32 page, u32 n, n×u32` / `u64, u32 id, u32 bid` / `u64, u32 id` (decomp) | same | ok | — |
| CMSG_AUCTION_LIST_PENDING_SALES 0x48F → SMSG_AUCTION_LIST_PENDING_SALES 0x490 | client sends `u64 auctioneer` with every owner-list request (decomp `GetOwnerList` 0x0059CC50). Reply: `u32 n, n×(cstr subject, cstr body, u32 mailId, u32 template, f32 daysLeft)` (decomp 0x0059E880; TC sends n=0) | no opcode, no handler | missing feature: the "pending sale" rows in the Auctions tab never appear (minor) | Handle it and reply `u32 0` (or real pending sale mails). Add both opcodes. |
| SMSG_AUCTION_COMMAND_RESULT 0x25B | `u32 id, u32 action, u32 error`; error 1: `u32 invErr`; action 2 + ok: `u32 minIncrement`; error 5: `u64 bidder, u32 bid, u32 minIncrement` (decomp 0x0059FFB0) | same | ok | — |
| SMSG_AUCTION_OWNER_NOTIFICATION 0x25F | `u32 id, u32 bid, u32 minIncrement, u64 bidder, u32 entry, u32 randProp, f32 mailDelay` (decomp `Packet_SMSG_AUCTION_OWNER_NOTIFICATION`) | no trailing `f32` | wrong display (minor): on a sale `CGMailInfo::ReceivedMail(mailDelay)` reads an uninitialised float, so the "new mail" timer is wrong | `isWotlk`: append the delivery delay (seconds) as f32. |
| SMSG_AUCTION_BIDDER_NOTIFICATION 0x25E / REMOVED_NOTIFICATION 0x28D | `u32 house, u32 id, u64 bidder, u32 bid, u32 minInc, u32 entry, u32 randProp` / `u32 id, u32 entry, u32 randProp` (decomp) | same | ok | — |

### Trade

| packet | 3.3.5a layout (source) | ours (3.3.5a build) | impact | fix |
|---|---|---|---|---|
| SMSG_TRADE_STATUS 0x120 | `u32 status`; 1: `u64 trader`; 2: `u32 tradeId`; 12 (closed, failed): `u32 bagResult, u8 isTarget, u32 itemLimitCategory`; 22/23: `u8 slot` (decomp `Packet_SMSG_TRADE_STATUS` in `Trade_C.cpp`). Status numbers equal TC's `TradeStatus`, which equal ours. | same (TBC branch sends `tradeId 0` on open) | ok | — |
| SMSG_TRADE_STATUS_EXTENDED 0x121 | `u8 side, u32 tradeId, u32 stateIndex (dropped if side 0 and < the client's counter), u32 stateIndex (stored), u32 money, u32 spell`; items until the end: `u8 slot, u32 entry, u32 display, u32 count, u32 wrapped, u64 giftCreator, u32 permEnch, 3×u32 socketEnch, u64 creator, u32 charges, u32 suffix, u32 randProp, u32 lockId, u32 maxDur, u32 dur` (decomp `Packet_SMSG_TRADE_STATUS_EXTENDED` 0x00704680) | same field order (TBC branch with gems). Both state indexes are a constant 7, as TC sends. | Mostly ok. Low-risk wrong display: the client bumps `s_clientStateIndex` on each of its own item or gold changes (`Trade_C.cpp` l.182–236), so after 7 changes in one trade it drops our updates for its own side. | Optional: send a per-trade change counter for side 0. Medium confidence that this shows in play; TC has the same behaviour. |
| CMSG_INITIATE/BEGIN/BUSY/IGNORE/ACCEPT/UNACCEPT/CANCEL_TRADE, SET_TRADE_ITEM, CLEAR_TRADE_ITEM, SET_TRADE_GOLD | ACCEPT carries `u32 stateIndex`; SET_TRADE_ITEM `u8 tradeSlot, u8 bag, u8 slot`; CLEAR `u8`; GOLD `u32` (decomp `Trade_C.cpp` l.97–234) | same (the ACCEPT index is ignored) | ok | — |

### GM tickets, surveys, bug reports

| packet | 3.3.5a layout (source) | ours (3.3.5a build) | impact | fix |
|---|---|---|---|---|
| SMSG_GMTICKET_GETTICKET 0x212 | `u32 status`; if 6: `u32 ticketId, cstr text, u8 category, f32 age, f32 oldestAge, f32 lastUpdate, u8 assigned, u8 opened` (decomp `Packet_Group_5` 0x005AD240) | `ticketText`: `u32 6, cstr text, …`, with **no `ticketId`** | wrong display: the first 4 text bytes become the ticket id, so the text loses 4 characters and the later fields shift. A ticket shorter than 4 characters breaks the read entirely. | `isWotlk`: write `u32 ticketId` after the status. High confidence. |
| CMSG_GMTICKET_CREATE 0x205 | `u32 map, f32 x,y,z, cstr text, u32 needResponse (17/1), u8 moreHelp, u32 nLines, nLines×u32 ages, u32 chatLen, zlib chat` (decomp `CGGMTicketInfo::CreateTicket` 0x005AC8F0) | TBC struct (map, xyz, text). The rest is ignored. | ok | — |
| SMSG_GMTICKET_CREATE / UPDATETEXT / DELETETICKET / SYSTEMSTATUS, CMSG_GMTICKET_UPDATETEXT / DELETETICKET / GETTICKET / SYSTEMSTATUS | `u32 result` (create 2 = ok, update 4 = ok, 5 = error; delete 9 = ok; system status `u32`) (decomp) | same codes | ok | — |
| SMSG_GM_TICKET_STATUS_UPDATE 0x328 | `u32 status` (1/4 refresh, 2 closed, 3 closed + survey) (decomp) | not defined | missing feature: a GM's close or change is not pushed to the player | Add when GM ticket handling is ported |
| SMSG_GMRESPONSE_RECEIVED 0x4EF, SMSG_GMRESPONSE_STATUS_UPDATE 0x4F1, SMSG_GMRESPONSE_DB_ERROR 0x4EE; CMSG_GMRESPONSE_RESOLVE 0x4F0 | `u32 responseId, u32 ticketId, cstr text, 4×cstr response` / `u8 showSurvey` / empty; resolve: empty (decomp `Packet_Group_5`, `GMTicketInfo.cpp` l.166) | none | missing feature: 3.3.5a's written GM responses | Port with the ticket system (later) |
| CMSG_GMSURVEY_SUBMIT 0x32A | `u32 surveyId, 10×(u32 questionId, u8 answer, cstr comment), cstr comment` (decomp `GMSurveyInfo.cpp` l.107) | unhandled | missing feature | Log it or store it |
| CMSG_GM_REPORT_LAG 0x502 | `u32 type, u32 map, f32 x,y,z` (decomp `GMTicketInfo.cpp` l.183) | unhandled | missing feature (harmless) | Optional |
| CMSG_BUG 0x1CA | `u32 suggestion, u32 len, bytes content, u32 len, bytes type` (decomp `ClientServices.cpp` l.814) | `ClientBug` (u32, u32, cstr, u32, cstr) | ok if the client's data ends with a NUL, as earlier versions do. Medium confidence. | — |

## Guilds, guild bank, petitions, arena teams

Opcode numbers: every guild, petition and arena opcode we define matches TrinityCore 3.3.5's `Opcodes.h` by name and number, the guild bank's +1 shift included. All the differences below are in packet layouts.

Sources: the decomp, then TrinityCore 3.3.5's `GuildPackets.cpp`, `PetitionPackets.cpp`, `PetitionsHandler.cpp` and `ArenaTeam.cpp`. A read past the end leaves the field unwritten (`CDataStore::FetchRead`; see the intro).

### Guild

| packet | 3.3.5a layout (source) | ours | impact | fix |
|---|---|---|---|---|
| SMSG_GUILD_QUERY_RESPONSE 0x055 | u32 id, cstr name, 10×cstr rank, u32 emblemStyle, emblemColor, borderStyle, borderColor, background, **u32 numRanks** (decomp `GuildStats_C::Unpack` 0x0075B3E0; TC `QueryGuildInfoResponse`) | no trailing numRanks (`protocol/guild.d guildQueryResponse`) | wrong display: the rank count is not set (the guild control rank list) | `static if (isWotlk) w.put(uint(record.ranks.length))` |
| SMSG_GUILD_INFO 0x088 | cstr name, **u32 packed WowTime** (minute/hour/weekday/day-1/month-1/year-2000 bit fields), u32 members, u32 accounts (decomp `Packet_SMSG_GUILD_INFO` 0x006CC440, `operator>>(WowTime)`; TC `GuildInfoResponse`) | day, month, year as 3×u32, then members, accounts (`guildInfo`) | wrong display (`/ginfo`: date and counts wrong) | `isWotlk` branch: one packed u32 (the bit layout of the existing `gameTimeBits`, made from the founding date), then members, accounts |
| SMSG_GUILD_ROSTER 0x08A | u32 n, motd, info, u32 nRanks, per rank u32 rights, u32 money/day, 6×(u32 tabRights, u32 tabSlots); per member u64, u8 status, name, u32 rank, u8 lvl, u8 class, u8 gender, u32 zone, [float offline days], note, officer note (decomp `Packet_SMSG_GUILD_ROSTER` 0x005CC5D0) | same (2.4.3 branch) | OK | — |
| SMSG_GUILD_EVENT 0x092 | u8 event, u8 n, n×cstr; u64 guid only for JOINED(3), LEFT(4), SIGNED_ON(12), SIGNED_OFF(13) (decomp `Packet_SMSG_GUILD_EVENT` 0x006D92D0; TC) | same; guid passed for exactly those 4 | OK | — |
| SMSG_GUILD_EVENT RANK_UPDATED(10) / RANK_COUNT_UPDATED(11) | strings: rank, name, count / count; updates the cached rank names and the permissions (decomp, same function; TC `Guild::HandleSetRankInfo`, `HandleAddNewRank`, `HandleRemoveRank`) | never sent; we push a fresh SMSG_GUILD_QUERY_RESPONSE instead (`rankListChanged`) | wrong display: the client keeps old rank names and permissions until relog (medium confidence that an unsolicited query response does not refresh the cache) | send GE 10/11 like TC, after or instead of the query response |
| SMSG_GUILD_EVENT TABARDCHANGE(9) | unhandled by the 3.3.5a client (decomp `Types.h` comment); falls to the default case | not sent | — | never send 9 |
| SMSG_GUILD_COMMAND_RESULT 0x093 | u32 cmd, cstr, u32 result (decomp 0x006CC590) | same | OK | — |
| SMSG_GUILD_INVITE 0x083 / SMSG_GUILD_DECLINE 0x086 | cstr inviter, cstr guild / cstr name (decomp 0x006CC3B0 / 0x006CC410) | same | OK | — |
| MSG_GUILD_EVENT_LOG_QUERY 0x3FF | u8 n(≤100); per entry u8 type, u64 p1, [u64 p2 unless type 2 or 6], [u8 rank if 3 or 4], u32 age (decomp 0x005CA6A0) | same | OK | — |
| MSG_GUILD_PERMISSIONS 0x3FD | u32 rank, u32 rights, u32 money/day, u8 tabs, 6×(u32,u32) (decomp 0x005CB9F0) | same | OK | — |
| CMSG_GUILD_RANK 0x231 | u32 id, u32 rights, cstr name, u32 money/day, 6×(u32 tabRights, u32 slots/day) (TC `GuildSetRankPermissions::Read`) | 2.4.3 branch reads the same 13 words | OK (worth checking that `setRankBank` treats `tabs[]` as interleaved pairs) | — |
| CMSG_GUILD_QUERY/CREATE/INVITE/ACCEPT/DECLINE/INFO/ROSTER/PROMOTE/DEMOTE/LEAVE/REMOVE/DISBAND/LEADER/MOTD/ADD_RANK/DEL_RANK/SET_*_NOTE/INFO_TEXT | unchanged since 2.4.3 (TC `GuildPackets.cpp` Read()s) | handled | OK | — |
| MSG_TABARDVENDOR_ACTIVATE / MSG_SAVE_GUILD_EMBLEM | u64 vendor / u32 result (decomp 0x… `Packet_MSG_TABARDVENDOR_ACTIVATE`, `Packet_MSG_SAVE_GUILD_EMBLEM`) | same | OK | — |
| MSG_UPDATE_GUILD 0x094, CMSG_MAELSTROM_RENAME_GUILD 0x400 | not sent by the retail client (dev/GM-only in TC's table) | not defined | none | — |

### Guild bank

| packet | 3.3.5a layout (source) | ours | impact | fix |
|---|---|---|---|---|
| SMSG_GUILD_BANK_LIST 0x3E8 | u64 money, u8 tab, u32 withdrawalsLeft, u8 full; if full && tab==0: u8 nTabs, nTabs×(cstr name, cstr icon); u8 nSlots; per slot u8 slot, u32 entry, if entry: **u32 flags**, i32 randomProp, [u32 suffix if randomProp], **u32 count**, u32 permEnchant, u8 charges, u8 nGems, nGems×(u8 socket, u32 enchant) (decomp `Packet_SMSG_GUILD_BANK_LIST` 0x005A7250, `GuildBankSlotInfo` in `GuildBankFrame.h`; TC `GuildBankQueryResults`) | no flags; count is **u8** (`guildBankList`, `GuildBankSlotView.count`) | wrong display; can corrupt the client: every slot after the first item misparses, and `m_enchants[enchantSlot]` takes an index read from misaligned bytes (out-of-bounds write possible) | `isWotlk`: put `uint(0)` flags after the entry, `uint` count |
| MSG_GUILD_BANK_LOG_QUERY 0x3EE (reply) | u8 tab, u8 n(≤25); per entry u8 type, u64 guid; money types 4,5,6,8,9: u32 money; else u32 item, **u32 count**, [u8 otherTab if type 3 or 7]; u32 age (decomp 0x005A4800; `GuildBankLogEntry.m_count` u32; TC) | count is **u8** (`guildBankLog`); money vs item chosen by `tab == 6` rather than by type | wrong display (the log misparses after the first item line) | `isWotlk`: `uint(e.count)`; choose the branch by the event type as the client does |
| MSG_GUILD_BANK_MONEY_WITHDRAWN 0x3FE | u32 (decomp 0x… `Packet_MSG_GUILD_BANK_MONEY_WITHDRAWN`) | same | OK | — |
| MSG_QUERY_GUILD_BANK_TEXT 0x40A | u8 tab, cstr (decomp) | same | OK | — |
| CMSG_GUILD_BANKER_ACTIVATE / QUERY_TAB / BUY_TAB / UPDATE_TAB / DEPOSIT / WITHDRAW / SET_GUILD_BANK_TEXT | as 2.4.3 (decomp `GuildBankFrame.cpp` sends; TC Read()s) | handled, same structs | OK | — |
| CMSG_GUILD_BANK_SWAP_ITEMS 0x3E9 | bank↔bag: u64, u8 0, u8 tab, u8 slot, u32 item, u8 autoStore, then (bag u8, slot u8, u8 toChar, **u32 count**) or (u32 count, u8, u32); bank↔bank: …, u8 0, **u32 count** (decomp ~l.177–303; TC) | `SwapRequest.read` takes the u32 split as `ubyte` (the low byte) | minor: a split over 255 is truncated (no stack that large in practice) | read u32 |
| SMSG_GUILD_EVENT BANK_BAG_SLOTS_CHANGED(14), TAB_ADDED(15), TAB_UPDATED(16), MONEY_SET(17, `%016I64X` string), REFRESH(18), TEXT_CHANGED(19) | the client refreshes tabs, money and text from these (decomp `Packet_SMSG_GUILD_EVENT`; TC `Guild.cpp` `_BroadcastEvent`) | never sent; a bank list or tab text is broadcast instead | missing feature: other members' bank windows do not refresh tab purchases or renames, and the tab count stays stale | send the GE_BANK_* events as TC does |

### Petitions (guild and arena charters)

| packet | 3.3.5a layout (source) | ours | impact | fix |
|---|---|---|---|---|
| CMSG_PETITION_BUY 0x1BD | u64 npc + `CGPetition::Pack`: u32 id, u64 owner, cstr title, cstr body, u32 min, u32 max, u32 deadline, u32 issue, u32 guildId, u32 classes, u32 races, u16 genders, u32 minLvl, u32 maxLvl, u32 numChoices, **10×cstr choices**, **u32 muid (= the list entry's index 1/2/3)**, u32 staticType (decomp `CGPlayer_C::BuyPetition` 0x006D6B10, `CGPetition::Pack`, `CGPetitionVendorInfo::BuyPetition` sets `m_muid`; TC `PetitionsHandler` `switch (Petition.Muid)`) | `ClientPetitionBuy.index` reads a u32 at body offset 43, the 2.4.3 position, which here is the start of the 10 strings | **blocking**: arena charters cannot be bought (the index reads 0); guild charters still work | `isWotlk`: skip 10 cstrings, then read muid |
| SMSG_PETITION_QUERY_RESPONSE 0x1C7 | the same `CGPetition` layout (decomp `CGPetition::Unpack` 0x0098D090); TC sets min=max=reqSigs, **staticType = 1 for arena** | 2.4.3 branch: sigs, sigs, arenaType (in the deadline slot), 4×u32, u16, 4×u32, u32 isArena: 10 bytes short, so muid and staticType fall past the end | wrong display: an arena charter shows as a guild charter (staticType 0); possibly garbage fields | `isWotlk` branch: min, max, deadline 0, issue 0, guild 0, classes 0, races 0, u16 0, minLvl 0, maxLvl 0, numChoices 0, 10×`\0`, u32 0 muid, u32 staticType |
| SMSG_PETITION_SHOWLIST 0x1BC | u64 npc, u8 n; n×(u32 index, u32 item, u32 display, u32 cost, **u32 charterType (0 guild, 1 arena)**, u32 sigs) (decomp `OnPetitionShowList` 0x006D69F0, `BuyPetition` checks `m_charterType == 1`; TC sends PetitionTypeID 1, sigs 2/3/5) | guild entry fine (0, 9); arena entries send `type` (2/3/5) as charterType | wrong display/minor: the client skips its arena-team and level checks (the server still validates) | `isWotlk`: arena charterType = 1 |
| SMSG_PETITION_SHOW_SIGNATURES 0x1BF | u64 item, u64 owner, u32 id, u8 n, n×(u64, u32 choice) (decomp 0x006D6D20) | same | OK | — |
| SMSG_PETITION_SIGN_RESULTS 0x1C1 / MSG_PETITION_DECLINE / SMSG_TURN_IN_PETITION_RESULTS / MSG_PETITION_RENAME | u64,u64,u32 / u64 / u32 (0,2,4,11) / u64+cstr (decomp `OnSignedResults`, `OnPetitionDecline`, `OnTurnInPetitionResults`, `OnPetitionRename`) | same | OK | — |
| CMSG_PETITION_SIGN / QUERY / OFFER / TURN_IN / SHOW_SIGNATURES / SHOWLIST | u64+u8 / u32+u64 / u32 size+u64+u64 / u64 [+5×u32] / u64 / u64 (TC `PetitionPackets.cpp`) | same | OK | — |
| SMSG_OFFER_PETITION_ERROR 0x38F | u64 player: "already in an arena team" (decomp `Packet_SMSG_OFFER_PETITION_ERROR` 0x005CEA00) | never sent (the offer is silently dropped) | missing feature (no error shown) | send it when `arena.maySign` fails because the target is already in a team of that size |
| MSG_DELETE_GUILD_CHARTER 0x2C0 | not used by TC | not defined | none | — |

### Arena teams

| packet | 3.3.5a layout (source) | ours | impact | fix |
|---|---|---|---|---|
| SMSG_ARENA_TEAM_ROSTER 0x34E | u32 team, **u8 hasRatings**, u32 n, u32 type; per member u64, u8 online, cstr name, u32 rank(0 captain), u8 level, u8 class, u32 weekGames, weekWins, seasonGames, seasonWins, personalRating, [float mmrBefore, float mmrAfter if hasRatings] (decomp `Packet_SMSG_ARENA_TEAM_ROSTER` 0x005A3E10; TC `ArenaTeam::Roster`) | no hasRatings byte (`protocol/arena.d arenaTeamRoster`); level 0 when offline | **crash**: the member count decodes as ~0x02000000, a huge `SMemAlloc` loop, then reads past the end | `isWotlk`: `w.put(ubyte(0))` after the team id; send the real level for offline members as TC does |
| PLAYER_FIELD_ARENA_TEAM_INFO_1_1 (update field, 21 words) | 7 per slot: [0] id, [1] type, [2] member (0 captain), [3] gamesWeek, [4] gamesSeason, [5] winsSeason, [6] personalRating (decomp `ArenaTeamInfo.cpp` l.325/331/435, `ArenaTeamInfo_Scripts.cpp` l.99–126, `ScriptEvents_Scripts.cpp` l.2029–2031) | `arenateam.d ArenaTeamInfo`, 6 per slot (id, member, gamesWeek, gamesSeason, winsSeason, rating), written at `slot*6` (`arenahandlers.d refreshFields`) | **blocking for arena UI**: slot 1 shows type = member flag; the slot 2/3 team ids are misplaced, so those teams never show and their queries use wrong ids | `isWotlk`: 7 fields, the 3.3.5a order, stride 7 |
| SMSG_ARENA_TEAM_QUERY_RESPONSE 0x34C | u32 id, cstr, u32 type, u32 bg, emblemStyle, emblemColor, borderStyle, borderColor (decomp `ArenaTeamCache::Unpack` 0x0098D220) | same | OK | — |
| SMSG_ARENA_TEAM_STATS 0x35B | u32 id, rating, weekGames, weekWins, seasonGames, seasonWins, rank (decomp 0x005A2D50) | same | OK | — |
| SMSG_ARENA_TEAM_EVENT 0x357 | u8 ev, u8 n, n×cstr; u64 guid for 3 (joined) and 4 (left) (decomp `Packet_SMSG_ARENA_TEAM_EVENT`) | same; guid passed for joined and left | OK | — |
| SMSG_ARENA_TEAM_COMMAND_RESULT 0x349 / SMSG_ARENA_TEAM_INVITE 0x350 / SMSG_ARENA_ERROR | u32, cstr, cstr, u32 / cstr, cstr / u32 err [u8 type if 0] (decomp) | same | OK | — |
| MSG_INSPECT_ARENA_TEAMS 0x377 | u64, u8 slot(≤2), 6×u32 (decomp `PaperDollInfoFrame.cpp` ~l.240; TC `ArenaTeam::Inspect`: id, rating, seasonGames, seasonWins, member seasonGames, personalRating) | same | OK | — |
| CMSG_ARENA_TEAM_QUERY/ROSTER/INVITE/ACCEPT/DECLINE/LEAVE/REMOVE/DISBAND/LEADER | u32 [+cstr] | handled | OK | — |
| SMSG_ARENA_TEAM_CHANGE_FAILED_QUEUED 0x4C8 | empty; TC sends it when the roster changes while the team is queued | not defined | missing feature (low) | define it; send it from invite, leave, remove and disband while queued |
| CMSG_CALENDAR_GUILD_FILTER 0x42B / CMSG_CALENDAR_ARENA_TEAM 0x42C (+ SMSG 0x438/0x439) | calendar invite-by-guild or team | not defined | missing feature (calendar; belongs with the calendar work) | — |
| CMSG_ARENA_TEAM_CREATE 0x348, CMSG_SET_ARENA_TEAM_* 0x4AD–0x4B1 | GM/dev only (TC: no or GM handlers) | not defined | none | — |

Confidence: items 1–5 and 8 are byte-exact from decomp functions marked VERIFY. Item 7's effect depends on CDataStore reading past the end (medium confidence). The rank-event refresh in the RANK_UPDATED row is medium confidence.
