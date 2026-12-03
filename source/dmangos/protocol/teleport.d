/**
 * The world packets of the 1.12 client for teleports (docs/PROTOCOL.md). Moved as they were from
 * `dmangos.world.session.packets`, which imports them publicly while the game modules still name them there.
 */
module dmangos.protocol.teleport;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : Packet, ServerPacket;
import dmangos.serialization;
import dmangos.world.session.crypt : HeaderCrypt, serverHeaderLength;
import dmangos.world.session.opcodes;
import dmangos.world.session.packets; // the other groups' types, while they move

// ---------------------------------------------------------------------------
// Teleports
// ---------------------------------------------------------------------------

/// `SMSG_TRANSFER_PENDING`: the loading screen of a far teleport.
struct ServerTransferPending
{
    mixin ServerPacket!(Opcode.SMSG_TRANSFER_PENDING);
    uint map;
}

/// `SMSG_NEW_WORLD`: where the far teleport ends; the client answers `MSG_MOVE_WORLDPORT_ACK` once loaded.
struct ServerNewWorld
{
    mixin ServerPacket!(Opcode.SMSG_NEW_WORLD);
    uint map;
    float x = 0;
    float y = 0;
    float z = 0;
    float orientation = 0;
}

/// `TransferAbortReason`
enum TransferAbortReason : ubyte
{
    TRANSFER_ABORT_NONE = 0x00,
    TRANSFER_ABORT_MAX_PLAYERS = 0x01,
    TRANSFER_ABORT_NOT_FOUND = 0x02,
    TRANSFER_ABORT_TOO_MANY_INSTANCES = 0x03,
    TRANSFER_ABORT_ZONE_IN_COMBAT = 0x05,
}

/// `SMSG_TRANSFER_ABORTED`
struct ServerTransferAborted
{
    mixin ServerPacket!(Opcode.SMSG_TRANSFER_ABORTED);
    TransferAbortReason reason;
}

/// `SMSG_AREA_TRIGGER_MESSAGE`: a yellow message, such as a dungeon's level requirement.
struct ServerAreaTriggerMessage
{
    mixin ServerPacket!(Opcode.SMSG_AREA_TRIGGER_MESSAGE);
    uint length; /// with the terminator
    @CString string text;

    ///
    this(string text)
    {
        this.length = cast(uint) text.length + 1;
        this.text = text;
    }
}

/// `CMSG_AREATRIGGER`: the client walked into an `AreaTrigger.dbc` zone.
struct ClientAreaTrigger
{
    uint id;
}

/// `CMSG_WORLD_TELEPORT`: the client's `worldport` console command, for administrators.
struct ClientWorldTeleport
{
    uint time;
    uint map;
    float x = 0;
    float y = 0;
    float z = 0;
    float orientation = 0;
}

/// `MSG_MOVE_TELEPORT_ACK` from the client: it has arrived at a near teleport's destination.
struct ClientTeleportAck
{
    static if (imported!"dmangos.clientversion".isWotlk)
        @PackedGuid ulong guid; /// 3.3.5a: packed, as every mover's guid (`CGUnit_C::BuildMovementUpdate`)
    else
        ulong guid;
    uint counter;
    uint time;
}

/// `SMSG_SUMMON_REQUEST`: someone offers to summon the player.
struct ServerSummonRequest
{
    mixin ServerPacket!(Opcode.SMSG_SUMMON_REQUEST);
    ulong summoner;
    uint zone;
    uint timeoutMs;
}

/// `CMSG_SUMMON_RESPONSE`: the player accepts a summon (1.12 sends nothing when it declines; 2.4.3 says which).
struct ClientSummonResponse
{
    ulong summoner;
    static if (imported!"dmangos.clientversion".isTbc)
        ubyte agree = 1; /// 2.4.3: 0 declines (CMaNGOS-tbc and OregonCore `HandleSummonResponseOpcode`)
}

/// `SMSG_TRANSFER_ABORTED`: the teleport to `map` is refused (`reason`); 2.4.3's names the map first (CMaNGOS-tbc
/// `SendTransferAborted`; none of these reasons has its extra byte).
Packet transferAborted(TransferAbortReason reason, uint map)
{
    static if (imported!"dmangos.clientversion".isTbc)
        return Packet(Opcode.SMSG_TRANSFER_ABORTED, (cast(const(ubyte)[]) [map]) ~ cast(ubyte) reason);
    else
        return Packet(Opcode.SMSG_TRANSFER_ABORTED, [cast(ubyte) reason]);
}

/// `SMSG_TRANSFER_ABORTED` (2.4.3) of `TRANSFER_ABORT_DIFFICULTY` (7): "<difficulty> difficulty mode is not available
/// for <map>", or a heroic key missing (CMaNGOS-tbc `SendTransferAbortedByLockStatus`).
Packet transferAbortedDifficulty(uint map, ubyte difficulty)
{
    return Packet(Opcode.SMSG_TRANSFER_ABORTED, (cast(const(ubyte)[]) [map]) ~ [ubyte(7), difficulty]);
}

/// `SMSG_TRANSFER_PENDING` of a crossing: to `map` on ship `ship` (its entry), from `fromMap`.
Packet transferPendingByShip(uint map, uint ship, uint fromMap)
{
    ByteWriter w;
    w.put(map);
    w.put(ship);
    w.put(fromMap);
    return Packet(Opcode.SMSG_TRANSFER_PENDING, w.data);
}
