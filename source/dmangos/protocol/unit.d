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

/// 2.4.3's `SMSG_INSPECT_TALENT`: the player may inspect `guid`, whose talents `talents` are (their bytes' count first;
/// the bits as `inspectTalentBits` lays them out).
Packet inspectTalent(ulong guid, const(ubyte)[] talents)
{
    ByteWriter w;
    w.putPackedGuid(guid);
    w.put(cast(uint) talents.length);
    w.putBytes(talents);
    return Packet(Opcode.SMSG_INSPECT_TALENT, w.data);
}

unittest
{
    auto bits = new ubyte[61];
    bits[0] = 0x05;
    const p = inspectTalent(0x2A, bits);
    assert(p.opcode == Opcode.SMSG_INSPECT_TALENT);
    assert(p.body_[0 .. 2] == [0x01, 0x2A] && p.body_[2 .. 6] == [61, 0, 0, 0] && p.body_[6] == 0x05 && p.body_.length == 67);
}
