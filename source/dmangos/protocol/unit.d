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
/**
 * 2.4.3: the player `guid` became sober, tipsy, drunk or smashed (`state` 0 to 3), from item `item` if one: the
 * chat says so to it and those around (OregonCore `Player::SetDrunkValue`; the client's
 * `Packet_SMSG_CROSSED_INEBRIATION_THRESHOLD`, baaronz/decomp).
 */
Packet crossedInebriationThreshold(ulong guid, uint state, uint item)
{
    ByteWriter w;
    w.put(guid);
    w.put(state);
    w.put(item);
    return Packet(Opcode.SMSG_CROSSED_INEBRIATION_THRESHOLD, w.data);
}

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
