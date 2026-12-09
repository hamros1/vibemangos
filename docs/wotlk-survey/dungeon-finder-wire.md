# 3.3.5a Dungeon Finder: the messages, as the client reads and writes them

From the 3.3.5a client's decompilation (baaronz/decomp: `WoW/Source/Ui/LFGInfo.cpp` `LFGPacketHandler`,
`ParseBlackList`, `ParsePartyInfo`; `CGLookingForGroup.cpp`; `LFGInfo_Scripts.cpp`). Opcode numbers are TrinityCore
3.3.5's Opcodes.h (`SMSG_LFG_PLAYER_INFO` 0x36F, `SMSG_LFG_PARTY_INFO` 0x372, `CMSG_LFD_PLAYER_LOCK_INFO_REQUEST`
0x36E, `CMSG_LFD_PARTY_LOCK_INFO_REQUEST` 0x371, `CMSG_LFG_JOIN` 0x35C, `CMSG_LFG_LEAVE` 0x35D, `CMSG_LFG_SET_ROLES`
0x36A, `SMSG_LFG_ROLE_CHECK_UPDATE` 0x363, `SMSG_LFG_JOIN_RESULT` 0x364, `SMSG_LFG_QUEUE_STATUS` 0x365,
`SMSG_LFG_UPDATE_PLAYER` 0x367, `SMSG_LFG_UPDATE_PARTY` 0x368, `SMSG_LFG_ROLE_CHOSEN` 0x2BB, `SMSG_LFG_DISABLED` 0x398). Integers are little-endian; "guid" is 8 bytes unpacked unless "packed"; strings end with a zero.

A *slot* is a dungeon as the client names it: `LFGDungeons.dbc`'s id (bits 0-23) and its type (bits 24-31,
`LFGDungeons.dbc`'s `TypeID`). Roles are bits: 1 leader, 2 tank, 4 healer, 8 damage.

## `LFGDungeons.dbc` (49 columns, `LfgDungeonsRec.h`)

id, name (16 locales + flags), min level, max level, target level, target level min, target level max, map, difficulty,
flags, type, faction, texture, expansion, order index, group, description (16 locales + flags). Flag 0x4: a random
dungeon (`CGLookingForGroup::IsRandomDungeonUnlocked`).

## From the client

| Message | Body |
|---|---|
| `CMSG_LFG_JOIN` | u32 roles; u8 no partial; u8 achievements; u8 count; u32 slot × count; u8 3; u8 × 3 (the client's `LFGInfo.m_roles`, meaning not read); string comment |
| `CMSG_LFG_LEAVE` | (empty) |
| `CMSG_LFG_SET_ROLES` | u8 roles (the role check's answer) |
| `CMSG_LFG_PROPOSAL_RESULT` | u32 proposal id; u8 accepted |
| `CMSG_LFG_SET_BOOT_VOTE` | u8 vote |
| `CMSG_LFG_TELEPORT` | u8 out (1: out of the dungeon, 0: into it) |
| `CMSG_LFG_SET_COMMENT` | string comment |
| `CMSG_LFD_PLAYER_LOCK_INFO_REQUEST` | (empty) |
| `CMSG_LFD_PARTY_LOCK_INFO_REQUEST` | (empty) |
| `CMSG_DF_GET_JOIN_STATUS` | (empty) |

The client sends a join only with a role other than leader (`roles & ~1`), filtered by its class's roles.

## To the client

Lock reasons (FrameXML LFGFrame.lua `LFG_INSTANCE_INVALID_CODES`): 1 expansion too low, 2 level too low, 3 level
too high, 4 gear too low, 5 gear too high, 6 raid locked, 1001 level too low, 1002 level too high, 1022 quest not
completed, 1025 missing item; any other "unspecified".

**`SMSG_LFG_PLAYER_INFO`**: u8 count, then per dungeon: u32 slot; u8 reward done; u32 base money; u32 base XP;
u32 variable money; u32 variable XP; u8 item count; per item u32 item, u32 display, u32 count. Then the lock list:
u32 count; per locked dungeon u32 slot, u32 reason.

**`SMSG_LFG_PARTY_INFO`**: u8 members; per member guid, then a lock list (as above).

**`SMSG_LFG_JOIN_RESULT`**: u32 result; u32 reason; with result 6, a party lock list (as `SMSG_LFG_PARTY_INFO`).
Result 1 with reason 3: the role check timed out; with 4: the roles cannot make a group.

**`SMSG_LFG_UPDATE_PLAYER`**: u8 update type; u8 joined; if joined: u8 queued, u8 no partial, u8 achievements,
u8 count, u32 slot × count, string comment. Update types 7 and 15 with a leave show "left the queue"; 10 marks a
proposal that succeeded.

**`SMSG_LFG_UPDATE_PARTY`**: u8 update type; u8 joined; if joined: u8 lfg joined, u8 queued, u8 no partial,
u8 achievements, u8 × 3 roles needed, u8 count, u32 slot × count, string comment. Types 10, 1 and 16 mark a proposal
that succeeded.

**`SMSG_LFG_QUEUE_STATUS`**: u32 slot; i32 average wait; i32 tank wait; i32 healer wait; i32 damage wait; i32 my
wait; u8 tanks needed; u8 healers needed; u8 damage needed; u32 seconds queued.

**`SMSG_LFG_ROLE_CHECK_UPDATE`**: u32 state (2: in progress, the member who has not answered is asked; 5: aborted;
6: failed); u8 beginning; u8 slot count; u32 slot × count; u8 members; per member guid, u8 confirmed, u32 roles,
u8 level.

**`SMSG_LFG_ROLE_CHOSEN`**: guid; u8 accepted; u32 roles.

**`SMSG_LFG_PROPOSAL_UPDATE`**: u32 slot; u8 state; u32 proposal id; u32 bosses done (mask); u8 silent; u8 members
(5 at most read); per member u32 roles, u8 is me, u8 in the dungeon, u8 in my group, u8 answered, u8 accepted.

The client keeps one proposal. It shows a new id (`ShowProposal`) unless silent; a member who answered without
accepting ends it ("You declined", or "A member of your group declined" for one marked in the player's group). It
also ends when an `SMSG_LFG_UPDATE_PLAYER` (the player in no group) or `_PARTY` (in one) says the player left the
queue or is queued again: with types 10 (and 1, 16 for a party) as a success, otherwise as a failure, saying "proposal
failed" if still queued. The state byte is only handed to the frame. `CMSG_LFG_PROPOSAL_RESULT` goes at most three
times in ten seconds (`CGLookingForGroup::AcceptProposal`).

**`SMSG_GROUP_LIST`** (3.3.5a): the group type's 0x8 marks the Dungeon Finder's group, followed (after the player's
roles byte) by u8 its state (0x2: done, so no "find more" offered) and u32 its dungeon's slot; 0x4 is
`HasLFGRestrictions`. The client keeps the slot for `IsPartyLFG`, for `IsInLFGDungeon` (the map and difficulty
match), and for offering to fill a group of fewer than five (`CanPartyLFGBackfill`). Each member's roles byte is its
Dungeon Finder role (`Packet_SMSG_GROUP_LIST`, `Player_C.cpp`).

**`SMSG_LFG_BOOT_PROPOSAL_UPDATE`**: u8 in progress; u8 I voted; u8 my vote; guid target; u32 total votes; u32
boot votes; u32 seconds left; u32 votes needed; string reason.

**`SMSG_LFG_PLAYER_REWARD`**: u32 random slot; u32 actual slot; u8 first; u32 strangers; u32 base money; u32 base
XP; u32 variable money; u32 variable XP; u8 item count; per item u32 item, u32 display, u32 count. (The client shows
the variable parts times the strangers.)

**`SMSG_LFG_TELEPORT_DENIED`**: u32 reason (1 dead, 2 falling, 4 fatigued, 6 invalid location; 0, 5, 7 silent).

**`SMSG_LFG_OFFER_CONTINUE`**: u32 slot.

**`SMSG_LFG_DISABLED`**: (empty) the client clears its Dungeon Finder state and says "This system is currently
disabled."

**`CMSG_GROUP_UNINVITE_GUID`** (3.3.5a): guid, then a string, the reason a Dungeon Finder group's vote shows
(`CGPlayer_C::Uninvite`). **`CMSG_LFG_SET_BOOT_VOTE`**: u8 agrees. **`CMSG_LFG_TELEPORT`**: u8 out.

The reward's u8 after the slots is read into `m_first` and not used again; the client prints the base and the
variable (times the strangers) money and experience itself, and `GetLFGCompletionReward` shows the actual slot's
dungeon. A boot update that is no longer in progress makes the client say whether the vote passed (boot votes
against votes needed).

## Roles by class

The client offers each class only its roles (`CGLookingForGroup.cpp` `s_classRoles`, by class id 1-11, the leader
bit included): 0x0B, 0x0F, 0x09, 0x09, 0x0D, 0x0B, 0x0D, 0x09, 0x09, 0x00, 0x0F.

## Times and debuffs (3.3.5)

The spells' own texts (3.3.5a Spell.dbc) say when each is given: Dungeon Deserter, "You abandoned a dungeon and must
wait before using the Dungeon Finder again"; Dungeon Cooldown, "You recently queued for a random dungeon and must
wait before using the Dungeon Finder again". The reward quests (`dungeon_finder_reward`) are repeatable, not daily:
the first of the day is this server's own count (handed in today), as the frame's "done" says.

Dungeon Deserter (71041) lasts 30 minutes, Dungeon Cooldown (71328) 15 (3.3.5a Spell.dbc; warcraft.wiki.gg Patch
3.3.3: "has been increased to 30 minutes, up from 15 minutes"; "The cooldown for using the Random Dungeon option
remains 15 minutes"). Luck of the Draw (72221) is a flat 5% in 3.3 ("Previously gave a flat 5% bonus if you had at
least one random player in the group", warcraft.wiki.gg Luck_of_the_Draw). The role check's and proposal's times,
and the kick vote's, are stated nowhere found; this server's are its own.
