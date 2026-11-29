/**
 * The 1.12 client's dungeon packets: the saved raid instances (docs/PROTOCOL.md).
 */
module dmangos.protocol.instance;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : Packet, ServerPacket;
import dmangos.serialization;
import dmangos.world.opcodes;
import dmangos.world.packets; // the other groups' types

/// `SMSG_RAID_INSTANCE_INFO`: the raids the player is saved to.
struct ServerRaidInstanceInfo
{
    mixin ServerPacket!(Opcode.SMSG_RAID_INSTANCE_INFO);
    uint count; /// instance binds are not kept yet
}

/// `SMSG_RAID_INSTANCE_MESSAGE`: a raid's reset warning (`type`: 4 welcome, 1 hours, 2 minutes, 3 leave) on `map`,
/// `left` seconds before it.
Packet raidInstanceMessage(uint type, uint map, uint left)
{
    ByteWriter w;
    w.put(type);
    w.put(map);
    w.put(left);
    return Packet(Opcode.SMSG_RAID_INSTANCE_MESSAGE, w.data);
}
