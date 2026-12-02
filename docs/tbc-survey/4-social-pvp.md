# 2.4.3 survey, slice 4: social, session and PvP packets

Sources (downloaded to `scratchpad/tbc-survey/s4/`): CMaNGOS-tbc `tbc/*.cpp|h` (ChatHandler, Channel, ChannelHandler,
SocialMgr, MiscHandler, Guild, GuildHandler, PetitionsHandler, Group, GroupHandler, BattleGroundMgr, BattleGroundQueue,
BattleGroundHandler, ArenaTeam*, GMTicketHandler, ReputationMgr, CharacterHandler, WorldSession, WorldSocket, Weather,
QueryHandler, Opcodes.cpp, SharedDefines.h, World.cpp). CMaNGOS-classic is in `classic/` for comparison. OregonCore
files are `oc_*.cpp`. Where I write "OC agrees", I read the same function in OregonCore.

**The malformed-packet rule (it decides the impact column).** `world/session/package.d:778` disconnects on a
`PacketException`, which is what a client packet *shorter* than our struct raises. A *longer* packet is accepted, and
the extra bytes are ignored. So when 2.4.3 adds fields at the end, it is harmless; when it adds fields at the front,
our parser reads the wrong fields. On the server side, a 2.4.3 client that reads a server packet past its end usually
gets zeros or garbage rather than crashing. That is why a 1.12-layout login works at all. I rate short or shifted
server packets as "wrong display" unless a count field becomes garbage.

## A. Differences (one entry each)

### Character screen, session, login

1. **Character name result codes (`CharNameResult`)**. *Ours:* `world/core/names.d:18-29`, the 1.12 values
   (SUCCESS 0x50, FAILURE 0x4F, NO_NAME 0x43 … RESERVED 0x49), the same in both builds. They are used by
   `SMSG_CHAR_CREATE` name errors and `SMSG_CHAR_RENAME`. *2.4.3:* SharedDefines.h `ResponseCodes`: CHAR_NAME_SUCCESS
   0x4A, FAILURE 0x4B, NO_NAME 0x4C, TOO_SHORT 0x4D, TOO_LONG 0x4E, INVALID_CHARACTER 0x4F, MIXED_LANGUAGES 0x50,
   PROFANE 0x51, RESERVED 0x52, INVALID_APOSTROPHE 0x53, MULTIPLE_APOSTROPHES 0x54, THREE_CONSECUTIVE 0x55,
   INVALID_SPACE 0x56, CONSECUTIVE_SPACES 0x57, plus the Russian 0x58-0x5A. *Impact:* wrong display. Every name error
   in create and rename shows the wrong message; our "success" 0x50 shows "mixed languages". *Size:* S.
2. **`SMSG_CHAR_RENAME` success code**. *Ours:* `charscreen.d:216` answers success with `CHAR_NAME_SUCCESS`, then guid
   and name. *2.4.3:* CMaNGOS-tbc `HandleChangePlayerNameOpcodeCallBack` sends `RESPONSE_SUCCESS` (0x00), guid, name;
   OC agrees. CMaNGOS-classic also sends 0x00, so the 1.12 path may be wrong too. *Impact:* the rename never confirms
   (wrong display or stuck dialog). *Size:* S.
3. **`SMSG_CHAR_DELETE` arena captain**. *Ours:* there is no `CHAR_DELETE_FAILED_ARENA_CAPTAIN`, and
   `CHAR_DELETE_FAILED_GUILD_LEADER` is a guessed 0x3E (`opcodes.d:681`). *2.4.3:* 0x3E is right (SharedDefines.h:1816);
   LOCKED_FOR_TRANSFER is 0x3D and ARENA_CAPTAIN is 0x3F (CharacterHandler.cpp:552). *Impact:* the missing code is
   harmless until arena teams exist; fix the "not known" comment. *Size:* S.
4. **`SMSG_NAME_QUERY_RESPONSE`**. *Ours:* `protocol/query.d:22`: guid, name, realm, race u32, gender u32, class u32.
   *2.4.3:* CMaNGOS-tbc `SendNameQueryResponse` (QueryHandler.cpp:35) adds `uint8 hasDeclined` at the end, and when it
   is 1, five declined-name cstrings follow. OC agrees. *Impact:* the packet is 1 byte short. Names show today, but it
   is malformed; send `uint8(0)`. *Size:* S.
5. **MOTD**. *Ours:* `charscreen.d:466` sends each line as a `CHAT_MSG_SYSTEM`. *2.4.3:* CMaNGOS-tbc `SendMotd`
   (WorldSession.cpp:823) sends `SMSG_MOTD` (0x33D): uint32 lineCount, then cstrings split at '@'. CMaNGOS-classic says
   "1.12.1 not have SMSG_MOTD". *Impact:* harmless (the text shows, but without the client's MOTD style). *Size:* S.
6. **`SMSG_WEATHER`** (sent at login and on zone change). *Ours:* `protocol/worldstate.d:69`: uint32 type (fine 0,
   rain 1, snow 2, storm 3), float grade, uint32 sound, uint8 smooth. *2.4.3:* CMaNGOS-tbc `Weather::SendWeatherUpdateToPlayer`
   (Weather.cpp:195) sends uint32 **WeatherState**, float grade, uint8 smooth, with **no sound field**. The states are
   FINE 0, LIGHT/MEDIUM/HEAVY_RAIN 3/4/5, SNOW 6/7/8, SANDSTORM 22/41/42, THUNDERS 86, BLACKRAIN 90, chosen from type
   and grade (`GetWeatherState`). OC agrees. *Impact:* wrong display (the state is wrong, and our sound u32 is read as
   the instant byte). *Size:* S.
7. **`SMSG_LOGIN_SETTIMESPEED`, `SMSG_ACCOUNT_DATA_TIMES` (8×16 MD5), `SMSG_TUTORIAL_FLAGS`, `SMSG_EXPECTED_SPAM_RECORDS`,
   `SMSG_LOGOUT_*`, account data request/update**: all identical, see section B.

### Chat channels

8. **`CMSG_JOIN_CHANNEL`**. *Ours:* `ClientChannelPassword` (channel cstring, password cstring),
   `channelhandlers.d:65`. *2.4.3:* CMaNGOS-tbc `HandleJoinChannelOpcode`: **uint32 channelId, uint8, uint8**, then
   name and password. OC agrees (`>> channelId >> unknown1 >> unknown2 >> channelName >> password`). *Impact:* feature
   broken. A custom channel (id 0) parses as an empty name and is dropped. Zone channels (General id 1, Trade 2 …)
   join a channel named "\x01", "\x02". The 2.4.3 auto-join of General, Trade and LocalDefense at login does this
   today. The channel id is also what CMaNGOS-tbc uses to look up `ChatChannels.dbc` (`GetJoinChannel(name, id)`).
   *Size:* S.
9. **`CMSG_LEAVE_CHANNEL`**. *Ours:* `ClientChannelName` (a cstring). *2.4.3:* **uint32 unk (channel id)**, then the
   name (ChannelHandler.cpp; OC `>> channelId >> channelName`). *Impact:* /leave does nothing (the name parses as ""
   or "\x01"). *Size:* S.
10. **`SMSG_CHANNEL_NOTIFY` YOU_JOINED (0x02)**. *Ours:* `channel.d:233` sends code, name, **uint32 flags**, uint32 0.
    *2.4.3:* `Channel::MakeYouJoined`: code, name, **uint8 flags, uint32 channelId** (ChatChannels.dbc id, 0 for
    custom), uint32 0 (index). OC agrees. *Impact:* wrong display (the client's channel list and numbering are wrong).
    *Size:* S.
11. **`SMSG_CHANNEL_NOTIFY` YOU_LEFT (0x03)**. *Ours:* `channel.d:249` sends code and name. *2.4.3:* `MakeYouLeft`:
    code, name, **uint32 channelId, uint8 0** (0 left, 1 suspended). OC agrees. *Impact:* malformed and short; the
    client may not drop the channel. *Size:* S.
12. **`SMSG_CHANNEL_LIST`**. *Ours:* `protocol/channel.d:66`: name, uint8 flags, count, {guid, u8}. *2.4.3:*
    `SendChannelListResponse` starts with **uint8 display** (0 for /chatinfo, 1 for the display list). OC sends
    uint8(1). *Impact:* wrong display (/chatlist is garbled). *Size:* S.
13. **New channel notices**: 0x20 NOT_IN_AREA, 0x21 NOT_IN_LFG, 0x22/0x23 VOICE_ON/OFF (`Channel.h` ChatNotify). The
    TBC rule (an LFG channel needs the player in the LFG queue) is behind `CONFIG_BOOL_CHANNEL_RESTRICTED_LFG`.
    *Impact:* feature missing. *Size:* S.
14. **Invisible channel join and leave notifies (new)**: `SMSG_USERLIST_ADD` (constant channel) or `SMSG_USERLIST_UPDATE`
    (custom): guid, u8 memberFlags, u8 channelFlags, u32 numPlayers, name. `SMSG_USERLIST_REMOVE`: guid,
    u8 channelFlags, u32 numPlayers, name. CMaNGOS-tbc sends these to all members on every join and leave
    (`Channel::JoinNotify/LeaveNotify`). *Impact:* the member count is stale in the chat config UI. *Size:* S.
15. **CHAT_MSG_CHANNEL with no PvP rank, and the defense-channel rank gate gone**: in TBC `Channel::Say` there is no
    rank in the chat packet (already done in `chatPacket`), and the `SPEAK_IN_LOCALDEFENSE_RANK`/`WORLDDEFENSE`
    rank checks are removed. Check that our channel speak path does not still apply 1.12 rank gates in the TBC build.
    *Size:* S.

### Friends, ignore, who

16. **`SMSG_FRIEND_STATUS` ADDED_ONLINE (6) / ADDED_OFFLINE (7)**. *Ours:* `protocol/social.d:12`: result, guid, and
    for online, status/area/level/class. *2.4.3:* `SocialMgr::SendFriendStatus`: result, guid, **then a cstring note
    for ADDED_ONLINE and ADDED_OFFLINE**, then the status block for ADDED_ONLINE and ONLINE. OC agrees. *Impact:* wrong
    display. Adding an online friend misparses (the status byte is read as the note). Adding an offline friend is
    1 byte short. *Size:* S.
17. **`CMSG_ADD_FRIEND`**: 2.4.3 sends name **and a note** cstring (MiscHandler.cpp:443-445). Our struct reads the name
    only, so this is harmless, but the note is dropped. Keeping notes needs a `character_social.note` column, the note
    in the contact list (we send ""), and `CMSG_SET_CONTACT_NOTES` (guid, note: unhandled). *Size:* S.
18. **`SMSG_WHO`**. *Ours:* `protocol/social.d:83`, per player: name, guild, level, class, race, zone. *2.4.3:*
    `HandleWhoOpcode` adds **uint8 gender between race and zone** (MiscHandler.cpp:188). OC agrees. *Impact:* wrong
    display; every row after the first is misaligned, so /who is garbled. *Size:* S.
19. **`SMSG_IGNORE_LIST`** is gone in 2.4.3 (0x6B is CMSG_SET_CONTACT_NOTES). We already send only the contact list
    under `isTbc` (`social/package.d:131`). The enum names `SMSG_FRIEND_LIST` and `CMSG_FRIEND_LIST` (0x66/0x67) stand
    for CONTACT_LIST, which is fine. `CMSG_CONTACT_LIST` carries a uint32 flags field we ignore; that is harmless.
    *Size:* none.

### Guild

20. **`SMSG_GUILD_ROSTER`**. *Ours:* `protocol/guild.d:79`: rank count, then **uint32 rights per rank**. Per member:
    guid, online, name, rank, u8 level, u8 class, zone, [float days], notes. *2.4.3:* `Guild::Roster` (Guild.cpp). Per
    rank: uint32 rights, **uint32 bankMoneyPerDay, 6 × (uint32 tabRights, uint32 tabSlotsPerDay)**, so 14 words per
    rank. Per member: **uint8 gender after class** ("new 2.4.0"). OC agrees; OC sends gender 0. *Impact:* wrong display;
    the roster is garbage after the first rank. *Size:* S if we send zeros and the gender; M with real bank rights.
21. **Guild rank rights bits**. *Ours:* `social/guild.d:47` `all = 0xFF1FF`. *2.4.3:* `GR_RIGHT_ALL = 0x000DF1FF`;
    0x20000 is now WITHDRAW_GOLD_LOCK (it *removes* the right), 0x40000 is WITHDRAW_REPAIR, 0x80000 is WITHDRAW_GOLD.
    *Impact:* the guild master's rank would carry the gold lock. *Size:* S.
22. **`CMSG_GUILD_RANK`**: 2.4.3 appends uint32 moneyPerDay and 6 × (tabRights, slotsPerDay) (GuildHandler.cpp:595-628).
    We read the 1.12 prefix only, so it is harmless, but the bank rights the client sets are lost. *Size:* S, with the
    guild bank.
23. **Guild events and errors (new values)**: GE 0x0E-0x13 (bank bag slots, tab purchased, bank money, money
    withdrawn, bank text); errors 0x14, 0x18 WITHDRAW_LIMIT, 0x19 NOT_ENOUGH_MONEY, 0x1B BANK_FULL, 0x1C
    ITEM_NOT_FOUND. The existing values are unchanged. *Size:* S, with the guild bank.
24. **Petitions: `SMSG_PETITION_QUERY_RESPONSE`**. *Ours:* `protocol/guild.d:152`: low, owner, name, u8 0, then u32 1,
    signs, signs, 4×0, u16, 4×0 (11 words). *2.4.3:* `SendPetitionQueryOpcode`: low, owner, name, u8 0; guild:
    u32 9, u32 9, u32 0, or arena: (type-1, type-1, type); then 4×u32 0, u16 0, 4×u32 0, **u32 kind (0 guild, 1 arena)**,
    so 12 words. OC agrees. CMaNGOS-classic also has 12 words (flags, min, max, then 5 zeros), so our 1.12 builder looks
    one word short as well. *Impact:* wrong display of the charter. *Size:* S.
25. **`CMSG_OFFER_PETITION`**. *Ours:* `ClientOfferPetition` reads the charter guid, then the target guid. *2.4.3:*
    **uint32 junk first**, then the petition guid and the player guid (PetitionsHandler.cpp; OC agrees). *Impact:*
    feature broken: offering a charter for signature does nothing (the guids are misread). *Size:* S.
26. **`SMSG_PETITION_SHOWLIST`**: same layout; the fifth word is 0 for a guild charter in CMaNGOS-tbc and OC (ours
    sends 1, as CMaNGOS-classic does). 2.4.3 arena charter NPCs (`UNIT_NPC_FLAG_PETITIONER` on an arena organizer) list
    three entries (2v2/3v3/5v5: indexes 1-3, the charter item, display, cost, then 2/3/5, 2/3/5). *Impact:* harmless for
    guilds; arena charters are missing. *Size:* S, plus the arena work.

### Group and raid

27. **`SMSG_GROUP_LIST`**. *Ours:* `protocol/group.d:249`: u8 type, u8 ownFlags (subgroup | 0x80 assistant), count,
    members {name, guid, u8 status, u8 flags}, leader, [u8 method, guid looter, u8 threshold]. *2.4.3:*
    `Group::SendUpdateTo`: **u8 isRaid, u8 isBattleGroup, u8 subGroup, u8 flags (0x01 assistant, 0x02 main assist,
    0x04 main tank), u64 group guid**, count, members {name, guid, u8 status, **u8 subGroup, u8 flags**}, leader,
    [u8 method, guid masterLooter, u8 threshold, **u8 difficulty**]. OC agrees; it sends the constant guid
    0x50000000FFFFFFFE and 0 for the looter unless master loot. *Impact:* wrong display (party and raid frames are
    misread, and the subgroup and assistant are wrong). The empty list (24 zero bytes) is unchanged. *Size:* S.
28. **`SMSG_PARTY_MEMBER_STATS` and `_FULL` mask bits and widths**. *Ours:* `protocol/group.d:174-262` with the 1.12
    `GroupUpdate` enum (`social/group.d:80`): auras 0x200 = u32 mask + u16 ids, negativeAuras 0x400, pet bits
    0x800-0x100000, status as u8, full = 0x1FFFFF. *2.4.3:* `Group.h GroupUpdateFlags` and
    `BuildPartyMemberStatsChangedPacket`: **status is u16**; **AURAS 0x200 is a u64 mask, and per set bit a u16 spell id
    plus a u8 aura flags byte** (OC writes 1 for the flags); there is **no negative-aura flag**; PET_GUID 0x400,
    PET_NAME 0x800, PET_MODEL 0x1000, PET_CUR_HP 0x2000, PET_MAX_HP 0x4000, PET_POWER_TYPE 0x8000, PET_CUR_POWER
    0x10000, PET_MAX_POWER 0x20000, PET_AURAS 0x40000 (u64 mask + u16 + u8); PET = 0x7FC00, FULL = 0x7FFFF. FULL with
    no pet: mask 0x40BFF, then u16 status, hp, maxhp, u8 power type, power, maxpower, level, zone, x, y, u64 auramask +
    entries, u8 0 (pet name), u64 0 (pet auras). Offline: mask STATUS, then u16 0. *Impact:* wrong display (party frames
    are misread; with a partial mask containing 0x400 we write a u16 where a u64 guid is expected). *Size:* M (a
    version enum and an aura list).
29. **`SMSG_PARTY_COMMAND_RESULT` codes**. *Ours:* `protocol/group.d:33` `PartyResult` (1.12: GROUP_FULL 3 …
    IGNORING_YOU 8). *2.4.3:* new ERR_TARGET_NOT_IN_INSTANCE_S = 3, so GROUP_FULL 4, ALREADY_IN_GROUP 5, NOT_IN_GROUP 6,
    NOT_LEADER 7, WRONG_FACTION 8, IGNORING_YOU 9, LFG_PENDING 12, INVITE_RESTRICTED 13 (`WorldSession.h`). *Impact:*
    wrong display (wrong error texts). *Size:* S.
30. **Ready check (`MSG_RAID_READY_CHECK`)**. *Ours:* `grouphandlers.d:179`. When the leader asks, we broadcast an
    empty `MSG_RAID_READY_CHECK`. A member's answer goes to the leader only, as `MSG_RAID_READY_CHECK` (guid, state).
    *2.4.3:* `HandleRaidReadyCheckOpcode`. When the leader asks, the server broadcasts **`MSG_RAID_READY_CHECK` with the
    leader's guid**. A member's answer (u8 state) is broadcast to the **whole group** as **`MSG_RAID_READY_CHECK_CONFIRM`
    (0x3AE): guid, u8 state**. The leader's client then sends **`MSG_RAID_READY_CHECK_FINISHED` (0x3C5, empty)**, which
    the server relays to the group. `SMSG_RAID_READY_CHECK_ERROR` (0x407) is new. *Impact:* the ready check does not
    work (wrong display). *Size:* S.
31. **`MSG_PARTY_ASSIGNMENT` (new: main tank / main assist)**: u8 role (0 tank, 1 assist), u8 apply, guid; it sets the
    0x02/0x04 member flags in the group list. *Impact:* feature missing. *Size:* S.
32. **`CMSG_OPT_OUT_OF_LOOT` (new)**: uint32 (Player "pass on loot"). *Impact:* feature missing. *Size:* S.
33. **`MSG_SET_DUNGEON_DIFFICULTY` from the client (heroic toggle)**: unhandled. We only send it at login. 2.4.3 has
    uint32 mode; the group leader sets it for the group. *Impact:* heroic mode is impossible. The rules belong to the
    instances slice. *Size:* M.
34. **Meeting stones**. *Ours:* a 1.12 meeting-stone queue (`social/meetingstone.d`, `gameobjecthandlers.d:246-278`,
    `ServerMeetingStoneSetQueue` etc.); using the stone GO does nothing (`gameobjecthandlers.d:329`). *2.4.3:* in
    CMaNGOS-tbc's Opcodes.cpp, CMSG_MEETINGSTONE_JOIN and LEAVE are STATUS_NEVER, and INFO is accepted and ignored.
    0x293 is *SMSG*_MEETINGSTONE_LEAVE. Using a type-23 GO casts spell **23598 "Meeting Stone Summon"** on the
    selected party member when both are in the GO's level range (`GameObject::Use`, GameObject.cpp:1944). The LFG tool
    replaces the queue. *Impact:* feature differs; the stone does nothing on 2.4.3. Under `isTbc`, turn the queue off
    and make the stone a summon. *Size:* S-M.

### Battlegrounds and PvP

35. **`SMSG_BATTLEFIELD_STATUS`**. *Ours:* `protocol/battleground.d:20`: slot, **u32 mapId, u8 0**, clientInstance,
    status, then per status (queue: avg, waited; invite: time; in progress: time1, time2); an empty slot is slot,
    u32 0. *2.4.3:* `BattleGroundMgr::BuildBattleGroundStatusPacket`. Empty: slot, **u64 0**. Otherwise: slot,
    **u64 (arenaType | 0x0D<<8 | bgTypeId<<16 | 0x1F90<<48)**, u32 clientInstance, **u8 isRated**, u32 status, then
    WAIT_QUEUE: avgWait, timeInQueue; **WAIT_JOIN: u32 mapId**, timeLeft; **IN_PROGRESS: u32 mapId**, timeToLeave,
    timeSinceStart, **u8 arenaFaction (1 Alliance)**. OC agrees in shape (its second byte is 0x0D for arena, 2 for a
    BG; it writes the same u64 as bytes). *Impact:* wrong display, and the BG port popup cannot work. The empty status
    we send on every CMSG_BATTLEFIELD_STATUS at login (`bgqueue.d:513`) is 4 bytes short. *Size:* S.
36. **Battleground ids on the wire are BattlemasterList ids, not map ids**. *Ours:* `ClientBattlemasterJoin.mapId`,
    `ClientBattlefieldList.mapId`, `ClientBattlefieldPort.mapId`, `battlefieldList` writes the map, and
    `groupJoinedBattleground` sends the map (`bgqueue.d:447`). *2.4.3:* `BattleGroundTypeId`: AV 1, WS 2, AB 3, NA 4,
    BE 5, AA 6 (all arenas), EY 7, RL 8 (`BattleGroundDefines.h:50`). The join, list, port and status packets and
    `SMSG_GROUP_JOINED_BATTLEGROUND` (success: u32 bgTypeId; errors -1..-7 unchanged) all use it. *Impact:* feature
    broken: no 2.4.3 client can queue (`battlegroundOfMap(1..8)` finds nothing). *Size:* S (a mapping table) plus EotS.
37. **`CMSG_BATTLEFIELD_PORT`**. *Ours:* `ClientBattlefieldPort` {u32 mapId, u8 action}. *2.4.3:*
    `HandleBattlefieldPortOpcode`: **u8 arenaType, u8 unk, u32 bgTypeId, u16 unk, u8 action** (9 bytes). *Impact:*
    feature broken; accepting or leaving the queue popup misparses (action is read from a bgTypeId byte, so it is
    always 0). *Size:* S.
38. **`CMSG_LEAVE_BATTLEFIELD`**. *Ours:* optional u32 mapId. *2.4.3:* **u64** (CMaNGOS-tbc reads a guid-sized value,
    with bgTypeId in bits 16-47). *Impact:* harmless today (we leave the current one), but the "map" read is garbage.
    *Size:* S.
39. **`SMSG_BATTLEFIELD_LIST`**. *Ours:* `protocol/battleground.d:54`: guid, u32 map, u8 0, count, ids. *2.4.3:*
    `BattleGroundQueue::BuildBattleGroundListPacket`: guid, **u32 bgTypeId**, u8 0, count, ids. For bgType AA (arena):
    guid, 6, **u8 5, u32 0** and no list. `CMSG_BATTLEFIELD_LIST` (u32 bgTypeId) is sent from the PvP tab with no NPC;
    the answer uses the player's own guid as the battlemaster (we already do that). *Impact:* wrong display (the list
    is for the wrong BG). *Size:* S.
40. **`MSG_PVP_LOG_DATA`**. *Ours:* `protocol/battleground.d:96`: u8 over, [u8 winner], count; rows {guid,
    **u32 rank**, kb, hk, deaths, bonusHonor, extraCount, extras}. *2.4.3:* `BuildPvpLogDataPacket` ("last check
    2.4.1"): **u8 isArena first**; for an arena, 4 × u32 ratings (winner old/new, loser old/new) and 2 team-name
    cstrings; then u8 over, [u8 winner], count; rows {guid, kb, then for a BG: hk, deaths, bonusHonor, or for an arena:
    u8 team; then **u32 damageDone, u32 healingDone**, extraCount, extras}. There is **no rank**. EotS has 1 extra (flag
    captures); AV 5, WS 2, AB 2, arenas 0. *Impact:* wrong display (the scoreboard is garbled; the count is misread
    after the leading byte). *Size:* S for the layout, M to track damage and healing per player.
41. **`MSG_BATTLEGROUND_PLAYER_POSITIONS`**. *Ours:* `protocol/battleground.d:143`: u32 teamCount + {guid, x, y}, then
    u8 hasCarrier + carrier. *2.4.3:* `HandleBattleGroundPlayerPositionsOpcode`: **u32 count (CMaNGOS sends 0: own team
    positions are not sent), u32 flagCarrierCount**, then {guid, float x, float y} per carrier (WSG: up to 2, both
    flags; EotS: 1). *Impact:* wrong display (WSG flag-carrier dots on the minimap). *Size:* S.
42. **`SMSG_PVP_CREDIT`, `SMSG_AREA_SPIRIT_HEALER_TIME`, `SMSG_BATTLEGROUND_PLAYER_JOINED/LEFT`, `SMSG_ZONE_UNDER_ATTACK`,
    `SMSG_DEFENSE_MESSAGE`**: layouts identical (section B). The meaning of honor in PVP_CREDIT is the honor slice's
    concern.

### Reputation

43. **`SMSG_SET_FACTION_STANDING`**. *Ours:* `protocol/reputation.d:68`: u32 count, {u32 listId, i32 standing}.
    *2.4.3:* `ReputationMgr::SendState` ("last check 2.4.0") starts with **float refer-a-friend bonus (0)**, then
    count and the entries. OC agrees. *Impact:* wrong display, possibly worse: the client reads our count as the float
    and the faction id as the count, so it reads dozens of entries past the end after every reputation gain. *Size:* S.

### GM tickets

44. **`CMSG_GMTICKET_CREATE`**. *Ours:* `protocol/ticket.d:66`: **u8 category**, u32 map, x, y, z, text. *2.4.3:*
    `HandleGMTicketCreateOpcode`: u32 map, x, y, z, text, **u32 (needs response), u32 chatLineCount, u32 inflated size,
    then zlib chat log** ("Pre-TBC" category removed). OC agrees (map first). *Impact:* wrong data: the map and position
    are shifted and the ticket text loses its first character. No disconnect (the packet is longer). *Size:* S.
45. **`CMSG_GMSURVEY_SUBMIT` (new)**: u32 surveyId, 10 × {u32 questionId, u8 answer, cstring comment}, cstring comment.
    `SMSG_GM_TICKET_STATUS_UPDATE` (0x328: u32) asks for a survey on closure. *Impact:* feature missing. *Size:* S.
    The ticket answers (`SMSG_GMTICKET_CREATE/UPDATETEXT/DELETETICKET/SYSTEMSTATUS`: u32) and `SMSG_GMTICKET_GETTICKET`
    (u32 6, text, u8 category, 3 floats, 2 u8) are identical, and the `GMTicketResponse` codes are the same.

### Framing

46. **Server header**: CMaNGOS-tbc `WorldSocket.cpp:56` `ServerPktHeader {uint16 size; uint16 cmd}`, and OregonCore
    the same: **4 bytes, as in 1.12; no 3-byte large-size header** (that is 3.x). The 65535-byte limit
    (`framing.d:39`) still applies. 2.4.3 relies on `SMSG_COMPRESSED_UPDATE_OBJECT` for big updates (update slice).
    *Size:* none.

## B. Checked and found identical (2.4.3 = what we send or parse)

Chat: SMSG_CHAT_PLAYER_NOT_FOUND (cstring), SMSG_CHAT_WRONG_FACTION (empty), SMSG_TEXT_EMOTE (guid, textEmote,
emoteNum, u32 nameLen, name/0), SMSG_EMOTE (u32, guid), SMSG_SERVER_MESSAGE (u32 type 1-5, text: same enum),
SMSG_NOTIFICATION (cstring), CMSG_MESSAGECHAT (u32 type, u32 lang, [target|channel], text: same per type),
CMSG_TEXT_EMOTE, CMSG_EMOTE, CMSG_CHAT_IGNORED (2.4.3 appends a u8, which is harmless).
Channels: every SMSG_CHANNEL_NOTIFY code 0x00-0x1F except YOU_JOINED/YOU_LEFT (same codes, same extras), ChannelFlags,
member flags, DBC flags, the CMSG_CHANNEL_* commands by name and target (LIST, PASSWORD, OWNER, ANNOUNCEMENTS,
MODERATE, SET_OWNER, (UN)MODERATOR, (UN)MUTE, INVITE, KICK, (UN)BAN).
Social: FriendsResult codes 0x00-0x10 (2.4.3 adds mute 0x12-0x18), friend/ignore limits 50/25, SMSG_FRIEND_STATUS for
all results but ADDED_*, CMSG_DEL_FRIEND/DEL_IGNORE (guid), CMSG_ADD_IGNORE (name), CMSG_WHO request layout.
Guild: SMSG_GUILD_QUERY_RESPONSE (id, name, 10 ranks, 5 × u32 emblem), SMSG_GUILD_INFO, SMSG_GUILD_EVENT
(u8 event, u8 count, strings, [guid]), SMSG_GUILD_COMMAND_RESULT, SMSG_GUILD_INVITE (inviter, guild),
SMSG_GUILD_DECLINE, the existing GuildEvent and command error values, the CMSG_GUILD_* requests (query, create,
invite, accept, decline, leave, remove, disband, promote, demote, leader, add/del rank, motd, info text, notes),
SMSG_PETITION_SHOW_SIGNATURES, SMSG_PETITION_SIGN_RESULTS, MSG_PETITION_DECLINE, SMSG_TURN_IN_PETITION_RESULTS and the
sign and turn codes, CMSG_PETITION_BUY (our prefix; 2.4.3 appends the client index), CMSG_PETITION_QUERY,
CMSG_PETITION_SIGN, CMSG_PETITION_SHOW_SIGNATURES, CMSG_TURN_IN_PETITION.
Group: SMSG_PARTY_COMMAND_RESULT layout (u32 op, name, u32 result; only the codes moved, see A29), PartyOperation,
SMSG_GROUP_INVITE (name), SMSG_GROUP_DECLINE, SMSG_GROUP_UNINVITE, SMSG_GROUP_SET_LEADER, SMSG_GROUP_DESTROYED, empty
SMSG_GROUP_LIST (24 zero bytes), MSG_MINIMAP_PING, MSG_RANDOM_ROLL (both directions), MSG_RAID_TARGET_UPDATE (single
and list, both directions), CMSG_LOOT_METHOD (u32, guid, u32: OC), CMSG_GROUP_ASSISTANT_LEADER,
CMSG_GROUP_CHANGE_SUB_GROUP, CMSG_GROUP_SWAP_SUB_GROUP, the member-status bits (they are now u16 on the stats packet).
PvP: SMSG_PVP_CREDIT, SMSG_AREA_SPIRIT_HEALER_TIME, SMSG_BATTLEGROUND_PLAYER_JOINED/LEFT, SMSG_ZONE_UNDER_ATTACK,
SMSG_DEFENSE_MESSAGE, BattlegroundStatus values 1-4, group-join error codes -1..-7, CMSG_BATTLEMASTER_HELLO,
CMSG_BATTLEMASTER_JOIN *layout* (guid, u32, u32, u8: only the id's meaning changed, A36), CMSG_AREA_SPIRIT_HEALER_QUERY
and QUEUE, MSG_PVP_LOG_DATA request (empty), CMSG_BATTLEFIELD_STATUS (empty).
Reputation: SMSG_SET_FACTION_VISIBLE, SMSG_SET_FORCED_REACTIONS, CMSG_SET_FACTION_ATWAR (u32, u8),
CMSG_SET_FACTION_INACTIVE, CMSG_SET_WATCHED_FACTION (SMSG_INITIALIZE_FACTIONS 128 was already done).
Session and character screen: framing header, SMSG_AUTH_CHALLENGE, CMSG_PING/SMSG_PONG, SMSG_LOGOUT_RESPONSE
(u32, u8), SMSG_LOGOUT_COMPLETE, SMSG_LOGOUT_CANCEL_ACK, SMSG_ACCOUNT_DATA_TIMES (NUM_ACCOUNT_DATA_TYPES is still 8,
×16 MD5), CMSG_UPDATE_ACCOUNT_DATA / CMSG_REQUEST_ACCOUNT_DATA / SMSG_UPDATE_ACCOUNT_DATA, SMSG_TUTORIAL_FLAGS (8 × u32)
and CMSG_TUTORIAL_FLAG/CLEAR/RESET, SMSG_LOGIN_SETTIMESPEED (bits + 0.01666667), SMSG_EXPECTED_SPAM_RECORDS,
SMSG_TRIGGER_CINEMATIC, SMSG_CHAR_RENAME *layout* (u8, [guid, name]), CMSG_CHAR_RENAME, CMSG_CHAR_CREATE,
CMSG_CHAR_DELETE, CMSG_PLAYER_LOGIN, SMSG_CHARACTER_LOGIN_FAILED codes 1-8, CMSG_SET_ACTION_BUTTON (u8, u32),
CMSG_SET_ACTIONBAR_TOGGLES, CMSG_ZONEUPDATE, CMSG_TOGGLE_HELM/CLOAK (= CMSG_SHOWING_HELM/CLOAK 0x2B9/0x2BA; CMaNGOS-tbc
toggles with no payload, as we do).
Not re-checked (already done): SMSG_MESSAGECHAT and ChatType, contact list, dungeon and instance difficulty, feature
status, realm split, time sync, initial factions, honor inspect.

## C. Client opcodes 2.4.3 sends in this area that we do not handle

(From CMaNGOS-tbc `Opcodes.cpp`: LOGGEDIN or AUTHED opcodes with a real handler, minus our `@Handles`.)
- Channels: CMSG_CHANNEL_DISPLAY_LIST (name → SMSG_CHANNEL_LIST with display=1), CMSG_GET_CHANNEL_MEMBER_COUNT
  (→ SMSG_CHANNEL_MEMBER_COUNT: name, u8 flags, u32 count), CMSG_SET_CHANNEL_WATCH (ignored by CMaNGOS),
  CMSG_CHANNEL_VOICE_ON, CMSG_SET_ACTIVE_VOICE_CHANNEL, CMSG_VOICE_SESSION_ENABLE (sent at login; ignoring them is
  fine). S.
- Social: CMSG_SET_CONTACT_NOTES (guid, note). S.
- Guild: MSG_GUILD_EVENT_LOG_QUERY (we keep an event log already: S), MSG_GUILD_PERMISSIONS, MSG_GUILD_BANK_MONEY_WITHDRAWN,
  CMSG_GUILD_BANKER_ACTIVATE, CMSG_GUILD_BANK_QUERY_TAB, CMSG_GUILD_BANK_DEPOSIT_MONEY, CMSG_GUILD_BANK_WITHDRAW_MONEY,
  CMSG_GUILD_BANK_SWAP_ITEMS, CMSG_GUILD_BANK_BUY_TAB, CMSG_GUILD_BANK_UPDATE_TAB, MSG_GUILD_BANK_LOG_QUERY,
  MSG_QUERY_GUILD_BANK_TEXT, CMSG_SET_GUILD_BANK_TEXT, MSG_PETITION_RENAME.
- Group: MSG_PARTY_ASSIGNMENT, MSG_RAID_READY_CHECK_FINISHED, CMSG_OPT_OUT_OF_LOOT, MSG_SET_DUNGEON_DIFFICULTY.
- PvP: CMSG_BATTLEMASTER_JOIN_ARENA (guid, u8 slot, u8 asGroup, u8 isRated), CMSG_REPORT_PVP_AFK (guid),
  MSG_INSPECT_ARENA_TEAMS, CMSG_ARENA_TEAM_QUERY / ROSTER / INVITE / ACCEPT / DECLINE / LEAVE / REMOVE / DISBAND /
  LEADER.
- LFG: MSG_LOOKING_FOR_GROUP, CMSG_SET_LOOKING_FOR_GROUP, CMSG_SET_LOOKING_FOR_MORE, CMSG_SET_LFG_COMMENT,
  CMSG_CLEAR_LOOKING_FOR_GROUP, CMSG_CLEAR_LOOKING_FOR_MORE, CMSG_LFG_SET_AUTOJOIN, CMSG_LFG_CLEAR_AUTOJOIN,
  CMSG_LFM_SET_AUTOFILL, CMSG_LFM_CLEAR_AUTOFILL, CMSG_ACCEPT_LFG_MATCH, CMSG_DECLINE_LFG_MATCH, CMSG_CANCEL_PENDING_LFG.
- Titles and names: CMSG_SET_TITLE (u32: -1 or a CharTitles index), CMSG_SET_PLAYER_DECLINED_NAMES (Russian clients
  only).
- Tickets and misc: CMSG_GMSURVEY_SUBMIT, CMSG_COMPLAIN (spam report; feature status says complaints are enabled, so
  the client sends it), CMSG_WHOIS (GM), CMSG_REFER_A_FRIEND, CMSG_GRANT_LEVEL, CMSG_ACCEPT_LEVEL_GRANT (RAF).
- Meeting stones: CMSG_MEETINGSTONE_JOIN, LEAVE and INFO are dead in 2.4.3 (see A34).

## D. New 2.4.3 features in this area with nothing on our side

| Feature | Packets | Size |
|---|---|---|
| Guild bank (6 tabs, 98 slots, money, per-rank/per-tab rights, logs, tab text; GO type 34) | the guild-bank opcodes in C + SMSG_GUILD_BANK_LIST, roster bank fields, MSG_GUILD_PERMISSIONS | L |
| Guild event log UI | MSG_GUILD_EVENT_LOG_QUERY (u8 count, {u8 type, guid, [guid], [u8 rank], u32 age}) | S |
| Arena teams (charters 2v2/3v3/5v5, team create, roster, invite, events, stats, ratings, weekly points) | all ARENA_TEAM opcodes, SMSG_ARENA_TEAM_*, petition kinds, PLAYER_FIELD_ARENA_TEAM_INFO fields | L |
| Arena queue and matches (skirmish and rated, NA/BE/RL maps, arena status and log) | CMSG_BATTLEMASTER_JOIN_ARENA, SMSG_BATTLEFIELD_STATUS arena bits, MSG_PVP_LOG_DATA arena header, SMSG_ARENA_ERROR | L |
| Eye of the Storm (bgTypeId 7, map 566) | world states, scoreboard extra (1) | L (BG slice) |
| LFG tool (LFG/LFM with autojoin and autofill, LFG channel gating) | the LFG opcodes in C, SMSG_LFG_UPDATE*, SMSG_LFG_* results | L |
| Titles (known-title bit field, chosen title; PvP rank titles become CharTitles) | CMSG_SET_TITLE, SMSG_TITLE_EARNED | M |
| Contact notes and the mute list | CMSG_SET_CONTACT_NOTES, the note in the contact list and friend status | S |
| Main tank / main assist, opt out of loot, heroic difficulty toggle | MSG_PARTY_ASSIGNMENT, CMSG_OPT_OUT_OF_LOOT, MSG_SET_DUNGEON_DIFFICULTY | S + M |
| GM surveys, spam complaints | CMSG_GMSURVEY_SUBMIT, CMSG_COMPLAIN, SMSG_COMPLAIN_RESULT | S |
| Refer-a-friend (level grant, bonus reputation) | CMSG_REFER_A_FRIEND, GRANT_LEVEL, ACCEPT_LEVEL_GRANT | M (optional) |
| Report PvP AFK | CMSG_REPORT_PVP_AFK (and the "Idle" debuff) | S |
| Declined names | CMSG_SET_PLAYER_DECLINED_NAMES, SMSG_SET_PLAYER_DECLINED_NAMES_RESULT, the name query tail | S (Russian only) |
| Voice chat | (disabled by feature status; nothing needed) | none |

## E. Summary

1. Two **broken features**, both reached by real 2.4.3 traffic. Channel join/leave read a 1.12 layout while 2.4.3 puts
   a channel id first (A8-9). Battlegrounds use map ids where 2.4.3 sends BattlemasterList type ids, and its
   BATTLEFIELD_PORT is a different 9-byte layout, so no 2.4.3 client can queue or accept (A35-39).
2. The **misparsed server layouts** are all S-sized fixes: group list, party member stats (u16 status, u64 aura masks,
   pet bits shifted), guild roster (bank rights per rank, gender), who list (gender), friend status (note), faction
   standing (leading float), PvP log (type byte, damage and healing, no rank), BF status/list (u64 bg descriptor),
   channel YOU_JOINED/YOU_LEFT/LIST, weather (state, no sound), name query (declined byte).
3. **Result codes that moved**: name results (0x4A-0x57) and rename success (0x00), party results (+1 from 3), guild
   rank-all rights (0xDF1FF). Client packets with changed layouts: GM ticket create (no category), offer petition
   (leading u32), ready check (three opcodes).
4. Identical and verified: framing (4-byte header), logout and session packets, account data (8 types), tutorials,
   time speed, chat notifications and emotes, guild query/event/info, petitions except the query response, raid icons,
   rolls, pings, PvP credit, the defense channel, reputation visible/forced/client toggles, and the ticket answers.
5. **New 2.4.3 systems with nothing on our side**: guild bank (L), arena teams and queue (L), LFG tool (L), titles (M),
   heroic toggle (M), plus S items (main tank/assist, opt-out loot, contact notes, surveys, complaints, report AFK,
   guild event log, SMSG_MOTD). Meeting stones become summon stones and their queue must be off under `isTbc`.
