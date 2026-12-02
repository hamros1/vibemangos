/**
 * What the 1.12 client keeps for its player: action buttons and bars, tutorial flags, its zone (docs/PROTOCOL.md).
 */
module dmangos.protocol.client;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : Packet, ServerPacket;
import dmangos.serialization;
import dmangos.world.session.opcodes;
import dmangos.world.session.packets; // the other groups' types

/// `SMSG_ACTION_BUTTONS`: the packed buttons (120 in 1.12, 132 in 2.4.3).
struct ServerActionButtons
{
    mixin ServerPacket!(Opcode.SMSG_ACTION_BUTTONS);
    uint[imported!"dmangos.world.core.defines".maxActionButtons] buttons;
}

/// `SMSG_TUTORIAL_FLAGS`: 256 bits, one per tutorial seen.
struct ServerTutorialFlags
{
    mixin ServerPacket!(Opcode.SMSG_TUTORIAL_FLAGS);
    uint[8] flags;
}

/// `CMSG_SET_ACTION_BUTTON`
struct ClientSetActionButton
{
    ubyte button;
    uint packed; /// action | type << 24; 0 clears the button
}

/// `CMSG_SET_ACTIONBAR_TOGGLES`
struct ClientSetActionBarToggles
{
    ubyte toggles;
}

/// `CMSG_TUTORIAL_FLAG`
struct ClientTutorialFlag
{
    uint flag;
}

/// `CMSG_ZONEUPDATE`
struct ClientZoneUpdate
{
    uint zone;
}

/// `SMSG_UPDATE_ACCOUNT_DATA`: account data of `type` (`data`: its text, sent compressed).
Packet updateAccountData(uint type, const(ubyte)[] data)
{
    import std.zlib : compress;

    ByteWriter w;
    w.put(type);
    w.put(cast(uint) data.length);
    if (data.length)
        w.putBytes(compress(data));
    return Packet(Opcode.SMSG_UPDATE_ACCOUNT_DATA, w.data);
}
