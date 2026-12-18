/**
 * The world packets of the 1.12 client for chat channels (docs/PROTOCOL.md). Moved as they were from
 * `dmangos.world.session.packets`, which imports them publicly while the game modules still name them there.
 */
module dmangos.protocol.channel;

import dmangos.bytes;
import dmangos.protocol.packet : Packet;
import dmangos.serialization;
import dmangos.protocol.opcodes;

// ---------------------------------------------------------------------------
// Channels
// ---------------------------------------------------------------------------

/// `CMSG_JOIN_CHANNEL`, `CMSG_CHANNEL_PASSWORD`
struct ClientChannelPassword
{
    @CString string channel;
    @CString string password;
}

import dmangos.clientversion : isTbc;

/// The code of an `SMSG_CHANNEL_NOTIFY`: what happened, or why a request failed.
enum ChatNotify : ubyte
{
    joined = 0x00,           /// "%s joined channel."
    left = 0x01,             /// "%s left channel."
    youJoined = 0x02,        /// "Joined Channel: [%s]"
    youLeft = 0x03,          /// "Left Channel: [%s]"
    wrongPassword = 0x04,
    notMember = 0x05,
    notModerator = 0x06,
    passwordChanged = 0x07,
    ownerChanged = 0x08,
    playerNotFound = 0x09,
    notOwner = 0x0A,
    channelOwner = 0x0B,
    modeChange = 0x0C,
    announcementsOn = 0x0D,
    announcementsOff = 0x0E,
    moderationOn = 0x0F,
    moderationOff = 0x10,
    muted = 0x11,
    playerKicked = 0x12,
    banned = 0x13,
    playerBanned = 0x14,
    playerUnbanned = 0x15,
    playerNotBanned = 0x16,
    playerAlreadyMember = 0x17,
    invite = 0x18,
    inviteWrongFaction = 0x19,
    wrongFaction = 0x1A,
    invalidName = 0x1B,
    notModerated = 0x1C,
    playerInvited = 0x1D,
    playerInviteBanned = 0x1E,
    throttled = 0x1F,
    notInArea = 0x20,
    notInLookingForGroup = 0x21, /// 2.4.3: "You must be queued in looking for group before joining this channel."
}

/// `CMSG_JOIN_CHANNEL`: 2.4.3's starts with the channel's `ChatChannels.dbc` id (0: a custom one) and two bytes
/// (CMaNGOS-tbc and OregonCore `HandleJoinChannelOpcode`).
struct ClientJoinChannel
{
    static if (isTbc)
    {
        uint channelId;
        ubyte unknown1, unknown2;
    }
    @CString string channel;
    @CString string password;
}

/// `CMSG_LEAVE_CHANNEL`: 2.4.3's starts with the channel's id.
struct ClientLeaveChannel
{
    static if (isTbc)
        uint channelId;
    @CString string channel;
}

/// `CMSG_LEAVE_CHANNEL`, `CMSG_CHANNEL_LIST`, `CMSG_CHANNEL_OWNER`, `CMSG_CHANNEL_ANNOUNCEMENTS`,
/// `CMSG_CHANNEL_MODERATE`
struct ClientChannelName
{
    @CString string channel;
}

/// The channel commands aimed at a player: set owner, (un)moderator, (un)mute, invite, kick, (un)ban.
struct ClientChannelTarget
{
    @CString string channel;
    @CString string target;
}

/**
 * `SMSG_CHANNEL_NOTIFY`: the code, the channel's name, then each extra value: a guid (`ulong`), a name (`string`),
 * or a number.
 */
Packet channelNotify(Args...)(ChatNotify type, string channel, Args extra)
{
    ByteWriter w;
    w.put(cast(ubyte) type);
    w.putCString(channel);
    foreach (value; extra)
    {
        static if (is(typeof(value) : string))
            w.putCString(value);
        else
            w.put(value);
    }
    return Packet(Opcode.SMSG_CHANNEL_NOTIFY, w.data);
}

/// A member as `channelList` lists it.
struct ChannelListed
{
    ulong guid;
    ubyte flags;
}

/// 2.4.3's `SMSG_CHANNEL_MEMBER_COUNT`: the channel `name` (its `flags`) has `count` on it.
Packet channelMemberCount(string name, ubyte flags, uint count)
{
    ByteWriter w;
    w.putCString(name);
    w.put(flags);
    w.put(count);
    return Packet(Opcode.SMSG_CHANNEL_MEMBER_COUNT, w.data);
}

unittest
{
    assert(channelMemberCount("x", 0x18, 3).body_ == ['x', 0, 0x18, 3, 0, 0, 0]);
}

/**
 * 2.4.3: a member joined the channel `name` (its `flags`; built-in: `SMSG_USERLIST_ADD`, else `SMSG_USERLIST_UPDATE`),
 * with its `memberFlags`, and the channel now has `count`: the chat pane's member list follows it live (OregonCore
 * and TrinityCore 3.3.5 `Channel::JoinNotify`; the client's `CGChat::OnUserListAdded`, baaronz/decomp).
 */
Packet userListJoined(bool builtIn, ulong guid, ubyte memberFlags, ubyte flags, uint count, string name)
{
    ByteWriter w;
    w.put(guid);
    w.put(memberFlags);
    w.put(flags);
    w.put(count);
    w.putCString(name);
    return Packet(builtIn ? Opcode.SMSG_USERLIST_ADD : Opcode.SMSG_USERLIST_UPDATE, w.data);
}

/// 2.4.3: a member left the channel `name` (`SMSG_USERLIST_REMOVE`; as `userListJoined`, without the member's flags).
Packet userListLeft(ulong guid, ubyte flags, uint count, string name)
{
    ByteWriter w;
    w.put(guid);
    w.put(flags);
    w.put(count);
    w.putCString(name);
    return Packet(Opcode.SMSG_USERLIST_REMOVE, w.data);
}

unittest
{
    assert(userListLeft(7, 0x18, 2, "x").body_ == [7, 0, 0, 0, 0, 0, 0, 0, 0x18, 2, 0, 0, 0, 'x', 0]);
    const joined = userListJoined(false, 7, 1, 0x18, 2, "x");
    assert(joined.opcode == Opcode.SMSG_USERLIST_UPDATE && joined.body_[8 .. 10] == [1, 0x18]);
}

/// `SMSG_CHANNEL_LIST`: the channel `name` (its `flags`) and its members.
Packet channelList(string name, ubyte flags, const(ChannelListed)[] members)
{
    ByteWriter w;
    static if (isTbc)
        w.put(ubyte(1)); // 2.4.3: shown in the chat frame (0: /chatinfo's), as OregonCore sends it
    w.putCString(name);
    w.put(flags);
    w.put(cast(uint) members.length);
    foreach (m; members)
    {
        w.put(m.guid);
        w.put(m.flags);
    }
    return Packet(Opcode.SMSG_CHANNEL_LIST, w.data);
}
