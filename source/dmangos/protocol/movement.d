/**
 * The movement packets of the 1.12 client (docs/PROTOCOL.md). Game code names what happens (a root, water walking, a
 * speed, a walk under way); this module chooses the opcode and lays out the bytes, and is what another client version
 * replaces.
 *
 * $(UL
 *   $(LI a player's own orders, which its client acknowledges: `movementOrder`, `forceSpeedChange`;)
 *   $(LI what others are told of a player's speed and roots: `speedSet`, `speedRelayOpcode`, `rootRelayOpcode`;)
 *   $(LI a creature's modes and speeds, by its spline: `splineMode`, `splineSpeed`;)
 *   $(LI a walk under way, or a stop: `monsterMove`, `monsterStop`.)
 * )
 */
module dmangos.protocol.movement;

import dmangos.protocol.packet : ServerPacket;
import dmangos.serialization;
import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.vmap.math : putVector;
import dmangos.protocol.movementinfo : MovementInfo, MoveType, Position;
import dmangos.protocol.opcodes : Opcode;
import dmangos.clientversion : byVersion, isTbc, isWotlk;

/// The spline flags of `SMSG_MONSTER_MOVE`.
enum SplineFlags : uint
{
    none = 0,
    done = 0x0000_0001,
    falling = 0x0000_0002,
    runMode = 0x0000_0100,
    flying = 0x0000_0200,
    finalPoint = 0x0001_0000,
    finalTarget = 0x0002_0000,
    finalAngle = 0x0004_0000,
    cyclic = 0x0010_0000,
    enterCycle = 0x0020_0000,

    finalFacing = finalPoint | finalTarget | finalAngle, /// any final facing
    noMonsterMove = finalFacing | done,                 /// nothing to send in `SMSG_MONSTER_MOVE`
}

/**
 * `flags` (`SplineFlags`, 1.12's values) as this build's client numbers them: 3.3.5a renumbered them and has no run
 * mode (a walking unit's movement flags say it: the decompilation's `SPLINEFLAG_*`).
 */
uint wireSplineFlags(uint flags) pure nothrow @nogc @safe
{
    static if (isWotlk)
    {
        static immutable uint[2][8] map = [[SplineFlags.done, 0x100], [SplineFlags.falling, 0x200],
            [SplineFlags.flying, 0x2000], [SplineFlags.finalPoint, 0x8000], [SplineFlags.finalTarget, 0x10000],
            [SplineFlags.finalAngle, 0x20000], [SplineFlags.cyclic, 0x80000], [SplineFlags.enterCycle, 0x100000]];
        uint wire;
        foreach (pair; map)
            if (flags & pair[0])
                wire |= pair[1];
        return wire;
    }
    else
        return flags;
}

/// The byte after the spline id: how the unit faces at the end, or a stop.
enum MonsterMoveType : ubyte
{
    normal = 0,
    stop = 1,
    facingSpot = 2,
    facingTarget = 3,
    facingAngle = 4,
}

/// A packed offset: in quarter yards, 11, 11 and 10 bits.
uint packXYZ(float x, float y, float z) pure nothrow @nogc @safe
{
    return (cast(int)(x / 0.25f) & 0x7FF) | (cast(int)(y / 0.25f) & 0x7FF) << 11
        | (cast(int)(z / 0.25f) & 0x3FF) << 22;
}

/// A player's vehicle data changed (3.3.5a's Packet_SMSG_PLAYER_VEHICLE_DATA, offset 0x00716DB0).
struct ServerPlayerVehicleData
{
    mixin ServerPacket!(Opcode.SMSG_PLAYER_VEHICLE_DATA);
    @PackedGuid ulong player;
    uint vehicle;
}

/// The orders that only name the player and count, which its client acknowledges.
enum MoveOrder : ubyte
{
    root,
    unroot,
    waterWalk,
    landWalk,
    featherFall,
    normalFall,
    hover,
    unhover,
    canFly,   /// 2.4.3's
    cantFly,
}

private immutable Opcode[MoveOrder.max + 1] orderOpcodes = [
    Opcode.SMSG_FORCE_MOVE_ROOT, Opcode.SMSG_FORCE_MOVE_UNROOT, Opcode.SMSG_MOVE_WATER_WALK,
    Opcode.SMSG_MOVE_LAND_WALK, Opcode.SMSG_MOVE_FEATHER_FALL, Opcode.SMSG_MOVE_NORMAL_FALL,
    Opcode.SMSG_MOVE_SET_HOVER, Opcode.SMSG_MOVE_UNSET_HOVER, Opcode.SMSG_MOVE_SET_CAN_FLY,
    Opcode.SMSG_MOVE_UNSET_CAN_FLY,
];

/// `order` for the player `guid`, its `counter`th (the client acknowledges with it).
Packet movementOrder(MoveOrder order, ulong guid, uint counter)
{
    ByteWriter w;
    w.putPackedGuid(guid);
    w.put(counter);
    return Packet(orderOpcodes[order], w.data);
}

/// For each `MoveType`: the order, the client's acknowledgement, and what others are told (CMaNGOS `SetSpeed2Opc_table`).
private immutable Opcode[3][MoveType.max + 1] speedOpcodes = [
    [Opcode.SMSG_FORCE_WALK_SPEED_CHANGE, Opcode.CMSG_FORCE_WALK_SPEED_CHANGE_ACK, Opcode.MSG_MOVE_SET_WALK_SPEED],
    [Opcode.SMSG_FORCE_RUN_SPEED_CHANGE, Opcode.CMSG_FORCE_RUN_SPEED_CHANGE_ACK, Opcode.MSG_MOVE_SET_RUN_SPEED],
    [Opcode.SMSG_FORCE_RUN_BACK_SPEED_CHANGE, Opcode.CMSG_FORCE_RUN_BACK_SPEED_CHANGE_ACK,
        Opcode.MSG_MOVE_SET_RUN_BACK_SPEED],
    [Opcode.SMSG_FORCE_SWIM_SPEED_CHANGE, Opcode.CMSG_FORCE_SWIM_SPEED_CHANGE_ACK, Opcode.MSG_MOVE_SET_SWIM_SPEED],
    [Opcode.SMSG_FORCE_SWIM_BACK_SPEED_CHANGE, Opcode.CMSG_FORCE_SWIM_BACK_SPEED_CHANGE_ACK,
        Opcode.MSG_MOVE_SET_SWIM_BACK_SPEED],
    [Opcode.SMSG_FORCE_TURN_RATE_CHANGE, Opcode.CMSG_FORCE_TURN_RATE_CHANGE_ACK, Opcode.MSG_MOVE_SET_TURN_RATE],
] ~ (isTbc ? [ // 2.4.3's flying (`MoveType.flight`, `flightBack`)
    [Opcode.SMSG_FORCE_FLIGHT_SPEED_CHANGE, Opcode.CMSG_FORCE_FLIGHT_SPEED_CHANGE_ACK, Opcode.MSG_MOVE_SET_FLIGHT_SPEED],
    [Opcode.SMSG_FORCE_FLIGHT_BACK_SPEED_CHANGE, Opcode.CMSG_FORCE_FLIGHT_BACK_SPEED_CHANGE_ACK,
        Opcode.MSG_MOVE_SET_FLIGHT_BACK_SPEED],
] : []);

/// `SMSG_FORCE_*_SPEED_CHANGE`: the player `guid`'s speed for `type`, its `counter`th order.
Packet forceSpeedChange(MoveType type, ulong guid, uint counter, float speed)
{
    ByteWriter w;
    w.putPackedGuid(guid);
    w.put(counter);
    static if (isTbc)
        if (type == MoveType.run)
            w.put(ubyte(0)); // 2.4.3 (2.1.0's): before the run speed (CMaNGOS-tbc `SetSpeedRate`)
    w.put(speed);
    return Packet(speedOpcodes[type][0], w.data);
}

/// Every speed acknowledgement.
enum Opcode[] speedAckOpcodes = () {
    Opcode[] acks;
    foreach (opcodes; speedOpcodes)
        acks ~= opcodes[1];
    return acks;
}();

/// The kind of movement a speed acknowledgement is for.
MoveType moveTypeOfAck(Opcode ack) pure nothrow @nogc @safe
{
    foreach (type, opcodes; speedOpcodes)
        if (opcodes[1] == ack)
            return cast(MoveType) type;
    assert(0, "not a speed acknowledgement");
}

/// What others are told of a player's acknowledged speed for `type` (its movement, then the speed).
Opcode speedRelayOpcode(MoveType type) pure nothrow @nogc @safe
{
    return speedOpcodes[type][2];
}

/// What others are told of a player's acknowledged root (`root`) or its end.
Opcode rootRelayOpcode(bool root) pure nothrow @nogc @safe
{
    return root ? Opcode.MSG_MOVE_ROOT : Opcode.MSG_MOVE_UNROOT;
}

/// `MSG_MOVE_SET_*_SPEED`: player `guid`, as it moves (`movement`), goes at `speed` for `type`.
Packet speedSet(MoveType type, ulong guid, const MovementInfo movement, float speed)
{
    ByteWriter w;
    w.putPackedGuid(guid);
    movement.write(w);
    w.put(speed);
    return Packet(speedOpcodes[type][2], w.data);
}

/// A unit's move as others see it (`opcode`, the client's own `MSG_MOVE_*`): its guid, the movement, and what that
/// move carries after it (`extra`: a speed, ...).
Packet movementRelay(Opcode opcode, ulong guid, const MovementInfo movement, scope const(ubyte)[] extra = null)
{
    ByteWriter w;
    w.putPackedGuid(guid);
    movement.write(w);
    w.putBytes(extra);
    return Packet(opcode, w.data);
}

/// The opcode of a heartbeat (`MSG_MOVE_HEARTBEAT`): a unit's move as it goes on, relayed to those who see it.
enum Opcode heartbeat = Opcode.MSG_MOVE_HEARTBEAT;

/// The opcode of a knockback relayed (`MSG_MOVE_KNOCK_BACK`): what others see of the player's launch.
enum Opcode knockBackRelay = Opcode.MSG_MOVE_KNOCK_BACK;

/// What others are told of a player's acknowledged water walk, slow fall or hover (`ack`, the client's
/// acknowledgement).
Opcode moveFlagRelay(Opcode ack) pure nothrow @nogc @safe
{
    return ack == Opcode.CMSG_MOVE_WATER_WALK_ACK ? Opcode.MSG_MOVE_WATER_WALK
        : ack == Opcode.CMSG_MOVE_FEATHER_FALL_ACK ? Opcode.MSG_MOVE_FEATHER_FALL
        : ack == Opcode.CMSG_MOVE_SET_CAN_FLY_ACK ? Opcode.MSG_MOVE_UPDATE_CAN_FLY : Opcode.MSG_MOVE_HOVER;
}

/// `MSG_MOVE_TELEPORT_ACK`: player `guid`'s near teleport, its `counter`th order, to where `movement` stands.
Packet teleportAck(ulong guid, uint counter, const MovementInfo movement)
{
    ByteWriter w;
    w.putPackedGuid(guid);
    w.put(counter);
    movement.write(w);
    return Packet(Opcode.MSG_MOVE_TELEPORT_ACK, w.data);
}

/// `MSG_MOVE_TELEPORT`: what others see of player `guid`'s near teleport.
Packet teleportSeen(ulong guid, const MovementInfo movement)
{
    ByteWriter w;
    w.putPackedGuid(guid);
    movement.write(w);
    return Packet(Opcode.MSG_MOVE_TELEPORT, w.data);
}

/// `SMSG_CLIENT_CONTROL_UPDATE`: the client moves `guid` (`enabled`), or no longer.
Packet clientControlUpdate(ulong guid, bool enabled)
{
    ByteWriter w;
    w.putPackedGuid(guid);
    w.put(ubyte(enabled));
    return Packet(Opcode.SMSG_CLIENT_CONTROL_UPDATE, w.data);
}

/// A creature's movement mode, as those who see it are told.
enum SplineMode : ubyte
{
    root,
    unroot,
    waterWalk,
    landWalk,
    featherFall,
    normalFall,
    hover,
    unhover,
    runMode,  /// 3.3.5a's: the client animates its splines as runs (`OnSetRunMode`)
    walkMode, /// ditto: as walks
    startSwim, /// 3.3.5a's: as swims (`OnSplineStartSwim`)
    stopSwim,  /// ditto: no longer
}

private immutable Opcode[SplineMode.max + 1] splineModeOpcodes = [
    Opcode.SMSG_SPLINE_MOVE_ROOT, Opcode.SMSG_SPLINE_MOVE_UNROOT, Opcode.SMSG_SPLINE_MOVE_WATER_WALK,
    Opcode.SMSG_SPLINE_MOVE_LAND_WALK, Opcode.SMSG_SPLINE_MOVE_FEATHER_FALL, Opcode.SMSG_SPLINE_MOVE_NORMAL_FALL,
    Opcode.SMSG_SPLINE_MOVE_SET_HOVER, Opcode.SMSG_SPLINE_MOVE_UNSET_HOVER,
    Opcode.SMSG_SPLINE_MOVE_SET_RUN_MODE, Opcode.SMSG_SPLINE_MOVE_SET_WALK_MODE,
    Opcode.SMSG_SPLINE_MOVE_START_SWIM, Opcode.SMSG_SPLINE_MOVE_STOP_SWIM,
];

/// `SMSG_SPLINE_MOVE_*`: creature `guid` is in `mode` now.
Packet splineMode(SplineMode mode, ulong guid)
{
    ByteWriter w;
    w.putPackedGuid(guid);
    return Packet(splineModeOpcodes[mode], w.data);
}

/// `SMSG_SPLINE_SET_*_SPEED`: creature `guid` walks, runs, swims or (2.4.3) flies (`type`) at `speed`.
Packet splineSpeed(MoveType type, ulong guid, float speed)
in (type == MoveType.walk || type == MoveType.run || type == MoveType.swim || splineFlight(type),
    "a creature's walk, run, swim and flight speeds are told")
{
    ByteWriter w;
    w.putPackedGuid(guid);
    w.put(speed);
    const opcode = type == MoveType.walk ? Opcode.SMSG_SPLINE_SET_WALK_SPEED
        : type == MoveType.swim ? Opcode.SMSG_SPLINE_SET_SWIM_SPEED
        : splineFlight(type) ? Opcode.SMSG_SPLINE_SET_FLIGHT_SPEED : Opcode.SMSG_SPLINE_SET_RUN_SPEED;
    return Packet(opcode, w.data);
}

private bool splineFlight(MoveType type)
{
    static if (isTbc)
        return type == MoveType.flight;
    else
        return false;
}

/**
 * `SMSG_MONSTER_MOVE` for a started spline: the start, the facing, the flags (with the run mode the client wants to
 * see), the duration and the path, as the destination and the packed offsets of the points before it. `spline`: a
 * `dmangos.world.objects.spline.MoveSpline`.
 */
Packet monsterMove(Spline)(ulong guid, const ref Spline spline)
in (spline.initialized)
{
    ByteWriter w;
    w.putPackedGuid(guid);
    static if (isWotlk)
        w.put(ubyte(0)); // 3.3.5a: whether a vehicle's passenger left it of its own will (`HandleMonsterMovePacket`)
    const path = spline.path;
    putVector(w, path[0]);
    w.put(spline.id);
    if (spline.flags & SplineFlags.finalAngle)
    {
        w.put(ubyte(MonsterMoveType.facingAngle));
        w.put(spline.facingAngle);
    }
    else
        w.put(ubyte(MonsterMoveType.normal));
    w.put(wireSplineFlags((spline.flags & ~SplineFlags.noMonsterMove)
        | SplineFlags.runMode));
    w.put(spline.duration);

    if (spline.flags & SplineFlags.flying)
    {
        const destinations = path[1 .. $ - 1];
        w.put(cast(uint) destinations.length);
        foreach (point; destinations)
            putVector(w, point);
        return Packet(Opcode.SMSG_MONSTER_MOVE, w.data);
    }

    // The destination, then the offsets of the points between, if not tiny: 1.12's from the destination (CMaNGOS-classic;
    // to be checked on the real client); 2.4.3's from the path's middle, between its start and its destination (the
    // 3.3.5a client's `ReadPackedVector3` from `CGUnit_C::OnMonsterMove`, baaronz/decomp; CMaNGOS-tbc and OregonCore).
    const destination = path[$ - 2];
    static if (isTbc)
        const base = (path[0] + destination) * 0.5f;
    else
        const base = destination;
    uint[] offsets;
    foreach (point; path[1 .. $ - 2])
    {
        const offset = base - point;
        // (2.4.3 and 3.3.5a: every point, one at the middle too, whose offset is nothing: the client reads as many as
        // the count says; TrinityCore 3.3.5 `WriteLinearPath` drops none)
        if (isTbc || offset.dot(offset) >= 0.5f)
            offsets ~= packXYZ(offset.x, offset.y, offset.z);
    }
    w.put(cast(uint)(offsets.length + 1));
    putVector(w, destination);
    foreach (packed; offsets)
        w.put(packed);
    return Packet(Opcode.SMSG_MONSTER_MOVE, w.data);
}

/**
 * 3.3.5a's `SMSG_MONSTER_MOVE_TRANSPORT` for a stop: unit `guid` stands at `local` in seat `seat` of `transport` (a
 * vehicle), its position relative to the vehicle's. The client seats it as it reads the move (`CGUnit_C::
 * HandleMonsterMovePacket`: the transport and seat come before the rest of a monster move, `ForceSetTransport`).
 */
Packet monsterStopInSeat(ulong guid, ulong transport, ubyte seat, Position local, uint splineId)
{
    ByteWriter w;
    w.putPackedGuid(guid);
    w.putPackedGuid(transport);
    w.put(seat);
    w.put(ubyte(0)); // (as `monsterMove`)
    w.put(local.x);
    w.put(local.y);
    w.put(local.z);
    w.put(splineId);
    w.put(ubyte(MonsterMoveType.stop));
    return Packet(Opcode.SMSG_MONSTER_MOVE_TRANSPORT, w.data);
}

/// `SMSG_MONSTER_MOVE` for a stop: where it stands.
Packet monsterStop(ulong guid, Position at, uint splineId)
{
    ByteWriter w;
    w.putPackedGuid(guid);
    static if (isWotlk)
        w.put(ubyte(0)); // (as `monsterMove`)
    w.put(at.x);
    w.put(at.y);
    w.put(at.z);
    w.put(splineId);
    w.put(ubyte(MonsterMoveType.stop));
    return Packet(Opcode.SMSG_MONSTER_MOVE, w.data);
}

unittest
{
    assert(movementOrder(MoveOrder.root, 1, 7) == Packet(Opcode.SMSG_FORCE_MOVE_ROOT, [1, 1, 7, 0, 0, 0]));
    assert(splineMode(SplineMode.hover, 1).opcode == Opcode.SMSG_SPLINE_MOVE_SET_HOVER);
    assert(moveTypeOfAck(Opcode.CMSG_FORCE_SWIM_SPEED_CHANGE_ACK) == MoveType.swim);
    assert(speedRelayOpcode(MoveType.run) == Opcode.MSG_MOVE_SET_RUN_SPEED);
}

/// `SMSG_MOVE_KNOCK_BACK`
struct ServerKnockBack
{
    mixin ServerPacket!(Opcode.SMSG_MOVE_KNOCK_BACK);
    @PackedGuid ulong guid;
    uint counter;
    float cos = 0;
    float sin = 0;
    float horizontalSpeed = 0;
    float verticalSpeed = 0;
}

/// `CMSG_MOVE_TIME_SKIPPED`: the controlled unit and the milliseconds the client skipped.
struct ClientMoveTimeSkipped
{
    static if (byVersion!(0, 0, 1))
        @PackedGuid ulong guid;
    else
        ulong guid;
    uint skippedMs;
}

/// The mover's observers are told the same elapsed time, with its packed GUID on all builds.
struct ServerMoveTimeSkipped
{
    mixin ServerPacket!(Opcode.MSG_MOVE_TIME_SKIPPED);
    @PackedGuid ulong guid;
    uint skippedMs;
}

/// `CMSG_MOVE_NOT_ACTIVE_MOVER`: the unit the client stopped moving, and its last move.
struct ClientNotActiveMover
{
    static if (isWotlk)
        @PackedGuid ulong guid; /// 3.3.5a: packed (`ClientMove`)
    else
        ulong guid;
    MovementInfo movement;
}

/**
 * A move the client sends (`MSG_MOVE_*`): 3.3.5a's names its mover first, packed (the 3.3.5a client's
 * `CGUnit_C::BuildMovementUpdate`, baaronz/decomp); 1.12's and 2.4.3's are the movement alone.
 */
struct ClientMove
{
    static if (isWotlk)
        @PackedGuid ulong guid; /// 3.3.5a: the unit moved
    MovementInfo movement;
}

static if (isWotlk)
{
    /// 3.3.5a: how a driver's last move of its vehicle, sent with its getting out or changing seats, is shown to others.
    enum Opcode vehicleMoveRelay = Opcode.MSG_MOVE_HEARTBEAT;

    /// 3.3.5a's `CMSG_REQUEST_VEHICLE_SWITCH_SEAT`: a vehicle, and its seat asked for (`CGUnit_C::SwitchToVehicleSeat`,
    /// baaronz/decomp).
    struct ClientSwitchSeat
    {
        @PackedGuid ulong vehicle;
        ubyte seat;
    }

    /// 3.3.5a's `CMSG_CHANGE_SEATS_ON_CONTROLLED_VEHICLE`: the driver's last move of its vehicle, then the vehicle and
    /// seat it moves to (`CGUnit_C::SendMovementUpdate`).
    struct ClientChangeSeats
    {
        @PackedGuid ulong guid;
        MovementInfo movement;
        @PackedGuid ulong vehicle;
        ubyte seat;
    }
}
