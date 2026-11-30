/**
 * A unit's state as the 1.12 client sees it: standing, sitting, kneeling; the selection (docs/PROTOCOL.md).
 */
module dmangos.protocol.unit;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : Packet, ServerPacket;
import dmangos.serialization;
import dmangos.world.session.opcodes;
import dmangos.world.session.packets; // the other groups' types

/// `CMSG_STANDSTATECHANGE`
struct ClientStandStateChange
{
    uint state;
}

/// `SMSG_STANDSTATE_UPDATE`
struct ServerStandStateUpdate
{
    mixin ServerPacket!(Opcode.SMSG_STANDSTATE_UPDATE);
    ubyte state;
}

/// `CMSG_SET_SELECTION`
struct ClientSetSelection
{
    ulong guid;
}

/// `SMSG_MOUNTSPECIAL_ANIM`: player `guid`'s mount rears up.
Packet mountSpecialAnim(ulong guid)
{
    ByteWriter w;
    w.put(guid);
    return Packet(Opcode.SMSG_MOUNTSPECIAL_ANIM, w.data);
}

/// `SMSG_INSPECT`: the player may inspect `guid`.
Packet inspect(ulong guid)
{
    ByteWriter w;
    w.put(guid);
    return Packet(Opcode.SMSG_INSPECT, w.data);
}
