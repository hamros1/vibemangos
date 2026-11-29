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
