/**
 * The 1.12 client's dungeon packets: the saved raid instances (docs/PROTOCOL.md).
 */
module dmangos.protocol.instance;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : Packet, ServerPacket;
import dmangos.serialization;
import dmangos.world.session.opcodes;
import dmangos.world.session.packets; // the other groups' types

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

/// `SMSG_INSTANCE_RESET`: the player's copy of `map` was reset.
Packet instanceReset(uint map)
{
    ByteWriter w;
    w.put(map);
    return Packet(Opcode.SMSG_INSTANCE_RESET, w.data);
}

/// `SMSG_INSTANCE_RESET_FAILED`: the copy of `map` could not be reset (`reason`: 0, players inside).
Packet instanceResetFailed(uint reason, uint map)
{
    ByteWriter w;
    w.put(reason);
    w.put(map);
    return Packet(Opcode.SMSG_INSTANCE_RESET_FAILED, w.data);
}

/// `SMSG_RAID_GROUP_ONLY`: out of the raid's group, sent home in `msLeft` (0: the countdown hidden), with `error`.
Packet raidGroupOnly(uint msLeft, uint error = 0)
{
    ByteWriter w;
    w.put(msLeft);
    w.put(error);
    return Packet(Opcode.SMSG_RAID_GROUP_ONLY, w.data);
}
