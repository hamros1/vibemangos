/**
 * Movement data as 1.12 clients send and receive it, read from and
 * written to packets.
 *
 * Client movement packets (`MSG_MOVE_*`) carry a `MovementInfo` and nothing
 * else. The same structure starts the "living" part of a unit's create
 * block, followed by the unit's six speeds.
 */
module dmangos.protocol.movementinfo;

import std.math : isFinite;

import dmangos.bytes;
import dmangos.clientversion : isTbc, isWotlk;


/// The movement flags (only the ones that change the packet layout or matter here).
/// Their values are 1.12's or, in the 2.4.3 build, 2.4.3's (`tbc`: CMaNGOS-tbc's `MovementFlags`): several moved.
enum MovementFlags : uint
{
    none = 0,
    forward = 0x00000001,
    backward = 0x00000002,
    strafeLeft = 0x00000004,
    strafeRight = 0x00000008,
    turnLeft = 0x00000010,
    turnRight = 0x00000020,
    walkMode = 0x00000100,
    levitating = 0x00000400,
    root = tbc ? 0x00000800 : 0x00001000,
    jumping = tbc ? 0x00001000 : 0x00002000,     /// adds the jump fields
    fallingFar = tbc ? 0x00002000 : 0x00004000,
    swimming = 0x00200000,    /// adds the pitch
    splineEnabled = tbc ? 0x08000000 : 0x00400000,
    pitchUp = 0x00000040,
    pitchDown = 0x00000080,
    onTransport = tbc ? 0x00000200 : 0x02000000, /// adds the transport guid and offset
    splineElevation = 0x04000000, /// adds one float
    waterWalking = 0x10000000,
    safeFall = 0x20000000,
    hover = 0x40000000,
    // 2.4.3's own (0 in 1.12: never set there)
    ascending = tbc ? 0x00400000 : 0,
    descending = tbc ? 0x00800000 : 0,
    canFly = tbc ? 0x01000000 : 0,
    flying = tbc ? 0x02000000 : 0, /// adds the pitch, as swimming does
}

private enum bool tbc = isTbc;
private enum bool wotlk = isWotlk;

/**
 * 3.3.5a's second movement flags (16 bits), the ones that change the packet (the 3.3.5a client's `CMovementStatus`
 * reader and writer, baaronz/decomp). Its first flags keep 2.4.3's values.
 */
enum MovementFlags2 : ushort
{
    alwaysAllowPitching = 0x0020, /// adds the pitch
    interpolatedMovement = 0x0400, /// adds the transport's second clock
}

/// The moving flags with the turning flags: the player is moving or turning, so it stands up and
/// stops a looping emote.
enum uint movingOrTurning = MovementFlags.forward | MovementFlags.backward | MovementFlags.strafeLeft
    | MovementFlags.strafeRight | MovementFlags.pitchUp | MovementFlags.pitchDown | MovementFlags.fallingFar
    | MovementFlags.splineElevation | MovementFlags.turnLeft | MovementFlags.turnRight;

/// A position and facing.
struct Position
{
    float x = 0;
    float y = 0;
    float z = 0;
    float orientation = 0;

    /// Whether every coordinate is a real number (the first check of a valid map position).
    bool isFinite() const pure nothrow @nogc @safe
    {
        return .isFinite(x) && .isFinite(y) && .isFinite(z) && .isFinite(orientation);
    }

    /// The square of the distance to `other` (compared with a range squared: no square root).
    float distanceSq(const Position other) const pure nothrow @nogc @safe
    {
        return (x - other.x) ^^ 2 + (y - other.y) ^^ 2 + (z - other.z) ^^ 2;
    }

    /// ditto, on the ground (heights left out).
    float distanceSq2d(const Position other) const pure nothrow @nogc @safe
    {
        return (x - other.x) ^^ 2 + (y - other.y) ^^ 2;
    }
}

unittest
{
    assert(Position(0, 0, 0).distanceSq(Position(1, 2, 2)) == 9);
    assert(Position(0, 0, 0).distanceSq2d(Position(3, 4, 9)) == 25, "heights left out");
}

/// Where a unit is and how it moves, as movement packets carry it.
struct MovementInfo
{
    uint flags;          /// `MovementFlags`
    static if (wotlk)
        ushort flags2;   /// 3.3.5a: its second flags, 16 bits (`MovementFlags2`)
    else
        ubyte flags2;    /// 2.4.3: its second flags (none of which this server reads); not in 1.12's packets
    uint time;           /// milliseconds; the sender's clock
    Position position;
    ulong transportGuid;
    Position transportOffset;
    uint transportTime;  /// 2.4.3: the transport's clock, after its offset (CMaNGOS-tbc `MovementInfo::Read`)
    ubyte transportSeat = 0xFF; /// 3.3.5a: the seat on it (a vehicle's), after its clock
    uint transportTime2; /// 3.3.5a: a second clock, with `MovementFlags2.interpolatedMovement`
    float pitch = 0;
    uint fallTime;
    float jumpVelocity = 0;
    float jumpCos = 0;
    float jumpSin = 0;
    float jumpXySpeed = 0;
    float splineElevation = 0;

    /// Whether `flag` is set.
    bool has(MovementFlags flag) const pure nothrow @nogc @safe
    {
        return (flags & flag) != 0;
    }

    /// Whether the pitch is sent: swimming or flying, or (3.3.5a) pitching always allowed.
    @property bool hasPitch() const pure nothrow @nogc @safe
    {
        static if (wotlk)
            if (flags2 & MovementFlags2.alwaysAllowPitching)
                return true;
        return has(MovementFlags.swimming) || has(MovementFlags.flying);
    }

    /// Reads one from a packet.
    static MovementInfo read(ref ByteReader reader)
    {
        MovementInfo m;
        m.flags = reader.read!uint;
        static if (tbc)
            m.flags2 = reader.read!(typeof(m.flags2));
        m.time = reader.read!uint;
        m.position = readPosition(reader);
        if (m.has(MovementFlags.onTransport))
        {
            m.transportGuid = wotlk ? reader.readPackedGuid() : reader.read!ulong;
            m.transportOffset = readPosition(reader);
            static if (tbc)
                m.transportTime = reader.read!uint;
            static if (wotlk)
            {
                m.transportSeat = reader.read!ubyte;
                if (m.flags2 & MovementFlags2.interpolatedMovement)
                    m.transportTime2 = reader.read!uint;
            }
        }
        if (m.hasPitch)
            m.pitch = reader.read!float;
        m.fallTime = reader.read!uint;
        if (m.has(MovementFlags.jumping))
        {
            m.jumpVelocity = reader.read!float;
            m.jumpCos = reader.read!float;
            m.jumpSin = reader.read!float;
            m.jumpXySpeed = reader.read!float;
        }
        if (m.has(MovementFlags.splineElevation))
            m.splineElevation = reader.read!float;
        return m;
    }

    /// Writes it to a packet.
    void write(ref ByteWriter writer) const
    {
        writer.put(flags);
        static if (tbc)
            writer.put(flags2);
        writer.put(time);
        writePosition(writer, position);
        if (has(MovementFlags.onTransport))
        {
            static if (wotlk)
                writer.putPackedGuid(transportGuid);
            else
                writer.put(transportGuid);
            writePosition(writer, transportOffset);
            static if (tbc)
                writer.put(transportTime);
            static if (wotlk)
            {
                writer.put(transportSeat);
                if (flags2 & MovementFlags2.interpolatedMovement)
                    writer.put(transportTime2);
            }
        }
        if (hasPitch)
            writer.put(pitch);
        writer.put(fallTime);
        if (has(MovementFlags.jumping))
        {
            writer.put(jumpVelocity);
            writer.put(jumpCos);
            writer.put(jumpSin);
            writer.put(jumpXySpeed);
        }
        if (has(MovementFlags.splineElevation))
            writer.put(splineElevation);
    }
}

private Position readPosition(ref ByteReader reader)
{
    Position p;
    p.x = reader.read!float;
    p.y = reader.read!float;
    p.z = reader.read!float;
    p.orientation = reader.read!float;
    return p;
}

private void writePosition(ref ByteWriter writer, const Position p)
{
    writer.put(p.x);
    writer.put(p.y);
    writer.put(p.z);
    writer.put(p.orientation);
}

/// The kinds of movement, each with its own speed: 2.4.3 adds flying's two after the turn rate (CMaNGOS-tbc).
static if (tbc)
    enum MoveType
    {
        walk,
        run,
        runBack,
        swim,
        swimBack,
        turnRate,
        flight,
        flightBack,
    }
else
    enum MoveType
    {
        walk,
        run,
        runBack,
        swim,
        swimBack,
        turnRate,
    }

/// `baseMoveSpeed`: yards (or radians for turning) per second (2.4.3's flight 7 and 4.5, as running).
static if (tbc)
    enum float[MoveType.max + 1] baseMoveSpeed = [2.5f, 7.0f, 4.5f, 4.722222f, 2.5f, 3.141594f, 7.0f, 4.5f];
else
    enum float[MoveType.max + 1] baseMoveSpeed = [2.5f, 7.0f, 4.5f, 4.722222f, 2.5f, 3.141594f];

/// The speeds in a create block's order: 2.4.3 sends the turn rate last, after flying's.
static if (tbc)
    enum MoveType[MoveType.max + 1] createBlockSpeedOrder = [MoveType.walk, MoveType.run, MoveType.runBack,
        MoveType.swim, MoveType.swimBack, MoveType.flight, MoveType.flightBack, MoveType.turnRate];
else
    enum MoveType[MoveType.max + 1] createBlockSpeedOrder = [MoveType.walk, MoveType.run, MoveType.runBack,
        MoveType.swim, MoveType.swimBack, MoveType.turnRate];

unittest
{
    import dmangos.clientversion : byVersion;

    enum extraFlagsBytes = byVersion!(0, 1, 2);

    // A jump while swimming carries both jump fields and pitch.
    MovementInfo m;
    m.flags = MovementFlags.forward | MovementFlags.jumping | MovementFlags.swimming;
    m.time = 1234;
    m.position = Position(1, 2, 3, 0.5f);
    m.pitch = 0.25f;
    m.fallTime = 77;
    m.jumpVelocity = -7.9f;
    m.jumpCos = 1;
    m.jumpXySpeed = 7;

    ByteWriter w;
    m.write(w);
    assert(w.length == 4 + extraFlagsBytes + 4 + 16 + 4 + 4 + 16);
    auto r = ByteReader(w.data);
    assert(MovementInfo.read(r) == m && r.empty);

    // Standing still carries the basic movement fields and the client's flag words.
    ByteWriter plain;
    MovementInfo().write(plain);
    assert(plain.length == 28 + extraFlagsBytes);

    MovementInfo passenger;
    passenger.flags = MovementFlags.onTransport;
    passenger.flags2 = cast(typeof(passenger.flags2)) byVersion!(0, 0, 0x0400);
    passenger.transportGuid = 0x0700_0019;
    passenger.transportOffset = Position(3, -2, 1, 0.25f);
    passenger.transportTime = byVersion!(0, 500, 500);
    passenger.transportSeat = byVersion!(0xFF, 0xFF, 2);
    passenger.transportTime2 = byVersion!(0, 0, 450);
    ByteWriter aboard;
    passenger.write(aboard);
    // Full GUID and offset, one clock from TBC, then Wrath's packed GUID, seat and optional second clock.
    assert(aboard.length == plain.length + byVersion!(8 + 16, 8 + 16 + 4, 3 + 16 + 4 + 1 + 4));
    auto aboardReader = ByteReader(aboard.data);
    assert(MovementInfo.read(aboardReader) == passenger && aboardReader.empty);

    assert(Position(1, 2, 3, 4).isFinite && !Position(float.nan, 0, 0, 0).isFinite);
}
