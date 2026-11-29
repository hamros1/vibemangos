/**
 * The world packets of the 1.12 client for chat channels (docs/PROTOCOL.md). Moved as they were from
 * `dmangos.world.packets`, which imports them publicly while the game modules still name them there.
 */
module dmangos.protocol.channel;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : ServerPacket;
import dmangos.serialization;
import dmangos.world.crypt : HeaderCrypt, serverHeaderLength;
import dmangos.world.opcodes;
import dmangos.world.packets; // the other groups' types, while they move

// ---------------------------------------------------------------------------
// Channels
// ---------------------------------------------------------------------------

/// `CMSG_JOIN_CHANNEL`, `CMSG_CHANNEL_PASSWORD`
struct ClientChannelPassword
{
    @CString string channel;
    @CString string password;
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
