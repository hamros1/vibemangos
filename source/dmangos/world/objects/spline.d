/**
 * Server-driven movement along a path, as creatures walk: the server decides a path, tells
 * the clients once with `SMSG_MONSTER_MOVE`, and then only follows the unit along it in time, so it
 * knows where the unit is when someone asks.
 *
 * The server tracks progress along the segments. Flying packets carry the full path for the client's
 * Catmull-Rom interpolation.
 */
module dmangos.world.objects.spline;

import std.math : atan2, PI;

import dmangos.bytes : ByteReader, ByteWriter;
import dmangos.vmap.math : Vector3;
import dmangos.world.objects.movement : jumpGravity, Position;
import dmangos.clientversion : isWotlk;
public import dmangos.protocol.movement : SplineFlags, wireSplineFlags, MonsterMoveType, packXYZ;

/// A linear path walked in time, in milliseconds: see the module documentation.
struct MoveSpline
{
    private
    {
        Vector3[] points;   // the path, its last point twice
        int[] lengths;      // milliseconds from the start to each point
        uint flags_ = SplineFlags.done;
        uint id_;
        float facingAngle_ = 0;
        float velocity_ = 0;
        int timePassed_;
        int pointIndex;     // the segment being walked
    }

    /// Walks `path` at `velocity` yards a second.
    this(const(Vector3)[] path, uint flags, float velocity, uint id, float facingAngle = 0)
    in (path.length > 1 && velocity > 0, "MoveSplineInitArgs::Validate")
    {
        flags_ = flags;
        id_ = id;
        facingAngle_ = facingAngle;
        velocity_ = velocity;
        points = path.dup ~ path[$ - 1];
        lengths = new int[path.length];

        if (flags & SplineFlags.falling)
        {
            foreach (i; 1 .. path.length)
                lengths[i] = 1 + cast(int)(fallSeconds(path[0].z - path[i].z, velocity) * 1000);
            return;
        }

        // The time of each point, from 1 ms on, truncated as it adds up.
        const velocityInv = 1000.0f / velocity;
        int time = 1;
        foreach (i; 0 .. path.length - 1)
        {
            time = cast(int)(time + (points[i] - points[i + 1]).magnitude() * velocityInv);
            lengths[i + 1] = time;
        }
        if (duration < 1) // all the points in one place
            lengths[last] = 1;
    }

    private static float fallSeconds(float distance, float terminalSpeed)
        pure nothrow @nogc @safe
    {
        import std.math : sqrt;

        const accelerationTime = terminalSpeed / jumpGravity;
        const accelerationDistance = terminalSpeed * accelerationTime / 2;
        if (distance <= 0)
            return 0;
        return distance <= accelerationDistance ? sqrt(2 * distance / jumpGravity)
            : accelerationTime + (distance - accelerationDistance) / terminalSpeed;
    }

    private float fallZ() const pure nothrow @nogc @safe
    {
        import std.algorithm.comparison : min, max;

        const seconds = timePassed_ / 1000.0f;
        const accelerationTime = min(velocity_ / jumpGravity, seconds);
        const distance = jumpGravity * accelerationTime * accelerationTime / 2
            + velocity_ * (seconds - accelerationTime);
        return max(finalDestination.z, points[0].z - distance);
    }

    /// A stop: no path, done at once.
    static MoveSpline stopped(uint id)
    {
        MoveSpline spline;
        spline.id_ = id;
        return spline;
    }

    /// The `SplineFlags`.
    @property uint flags() const pure nothrow @nogc @safe
    {
        return flags_;
    }

    /// The id the clients know it by.
    @property uint id() const pure nothrow @nogc @safe
    {
        return id_;
    }

    /// Whether a client may be shown it in a create block: under way.
    @property bool showable() const pure nothrow @nogc @safe
    {
        return initialized && !finalized;
    }

    /// Arrived, stopped or never started.
    @property bool finalized() const pure nothrow @nogc @safe
    {
        return (flags_ & SplineFlags.done) != 0;
    }

    /// Whether it has a path.
    @property bool initialized() const pure nothrow @nogc @safe
    {
        return points.length != 0;
    }

    /// `Duration`: milliseconds from the first point to the last.
    @property int duration() const pure nothrow @nogc @safe
    {
        return initialized ? lengths[last] : 0;
    }

    /// `timePassed`
    @property int timePassed() const pure nothrow @nogc @safe
    {
        return timePassed_;
    }

    /// The facing at the end, for `SplineFlags.finalAngle`.
    @property float facingAngle() const pure nothrow @nogc @safe
    {
        return facingAngle_;
    }

    /// The points, the last one twice.
    @property const(Vector3)[] path() const pure nothrow @nogc @safe
    {
        return points;
    }

    /// The last point of the path.
    @property Vector3 finalDestination() const pure nothrow @nogc @safe
    {
        return initialized ? points[last] : Vector3.init;
    }

    /// The number of points passed (all of them once finalized).
    @property int currentPathIndex() const pure nothrow @nogc @safe
    {
        return pointIndex + finalized;
    }

    /// `diff` milliseconds on.
    void update(int diff) pure nothrow @nogc @safe
    {
        while (diff > 0 && !finalized)
        {
            const step = diff < nextTimestamp - timePassed_ ? diff : nextTimestamp - timePassed_;
            timePassed_ += step;
            diff -= step;
            if (timePassed_ >= nextTimestamp && ++pointIndex >= last)
                finalize();
        }
    }

    /// Stopped where it is.
    void interrupt() pure nothrow @nogc @safe
    {
        flags_ |= SplineFlags.done;
    }

    /**
     * Where the walk is, facing along the segment; or the final
     * facing once done.
     */
    Position position() const pure nothrow @nogc @safe
    in (initialized)
    {
        const segmentTime = lengths[pointIndex + 1] - lengths[pointIndex];
        const u = segmentTime > 0 ? (timePassed_ - lengths[pointIndex]) / float(segmentTime) : 1.0f;
        const a = points[pointIndex], b = points[pointIndex + 1];
        auto p = a + (b - a) * u;
        if (flags_ & SplineFlags.falling)
            p.z = finalized ? finalDestination.z : fallZ();
        float orientation;
        if (finalized && (flags_ & SplineFlags.finalAngle))
            orientation = facingAngle_;
        else
            orientation = atan2(b.y - a.y, b.x - a.x);
        return Position(p.x, p.y, p.z, orientation);
    }

    /**
     * Writes the spline so that `readExact` rebuilds it exactly, times included: what a replica on
     * another node follows (docs/CLUSTER.md).
     */
    void writeExact(ref ByteWriter w) const
    {
        w.put(id_);
        w.put(flags_);
        w.put(velocity_);
        w.put(facingAngle_);
        w.put(timePassed_);
        w.put(cast(ushort)(initialized ? points.length - 1 : 0));
        if (initialized)
            foreach (p; points[0 .. $ - 1])
            {
                w.put(p.x);
                w.put(p.y);
                w.put(p.z);
            }
    }

    /// See `writeExact`.
    static MoveSpline readExact(ref ByteReader r)
    {
        const id = r.read!uint, flags = r.read!uint, velocity = r.read!float, facing = r.read!float;
        const passed = r.read!int;
        Vector3[] path = new Vector3[r.read!ushort];
        foreach (ref p; path)
            p = Vector3(r.read!float, r.read!float, r.read!float);
        if (path.length < 2 || !(velocity > 0))
            return stopped(id);
        auto spline = MoveSpline(path, flags & ~SplineFlags.done, velocity, id, facing);
        spline.update(passed);
        if (flags & SplineFlags.done)
            spline.interrupt();
        return spline;
    }

private:
    @property int last() const pure nothrow @nogc @safe
    {
        return cast(int) points.length - 2;
    }

    @property int nextTimestamp() const pure nothrow @nogc @safe
    {
        return lengths[pointIndex + 1];
    }

    /// Done: arrived or stopped.
    void finalize() pure nothrow @nogc @safe
    {
        flags_ |= SplineFlags.done;
        pointIndex = last - 1;
        timePassed_ = duration;
    }
}

/// `angle` wrapped into [0, 2π), as a final facing is stored.
float wrapAngle(float angle) pure nothrow @nogc @safe
{
    import std.math : floor;

    enum float twoPi = 2 * PI;
    return angle - twoPi * floor(angle / twoPi);
}

unittest
{
    import std.math : abs, isClose;

    static bool near(float a, float b) { return abs(a - b) < 0.01f; }

    // Two segments of 10 and 5 yards at 2.5 yards a second: 4 and 2 seconds, from 1 ms on.
    const path = [Vector3(0, 0, 0), Vector3(10, 0, 0), Vector3(10, 5, 0)];
    auto spline = MoveSpline(path, SplineFlags.none, 2.5f, 7);
    assert(spline.duration == 6001 && !spline.finalized && spline.path.length == 4);
    assert(spline.position == Position(0, 0, 0, 0));

    spline.update(2000);
    assert(near(spline.position.x, 5.0f) && spline.position.y == 0 && spline.currentPathIndex == 0);
    spline.update(2001);
    assert(spline.currentPathIndex == 1 && near(spline.position.x, 10.0f));
    spline.update(1000);
    assert(near(spline.position.y, 2.5f) && isClose(spline.position.orientation, cast(float) PI / 2));
    spline.update(5000);
    assert(spline.finalized && spline.currentPathIndex == 2 && spline.timePassed == 6001);
    assert(spline.position == Position(10, 5, 0, cast(float) PI / 2) && spline.finalDestination == Vector3(10, 5, 0));

    // A final facing holds once it is there.
    auto facing = MoveSpline(path[0 .. 2], SplineFlags.finalAngle, 7, 8, 1.5f);
    facing.update(100_000);
    assert(facing.position.orientation == 1.5f);

    // All in one place: a millisecond long.
    assert(MoveSpline([Vector3(1, 1, 1), Vector3(1, 1, 1)], SplineFlags.none, 1, 9).duration == 1);

    assert(isClose(wrapAngle(-cast(float) PI / 2), 3 * cast(float) PI / 2) && wrapAngle(1) == 1);
    assert(packXYZ(1, -1, 0.5f) == (4 | (0x7FF & -4) << 11 | 2 << 22));
}

unittest
{
    import dmangos.bytes : ByteReader;
    import dmangos.clientversion : byVersion;
    import dmangos.protocol.movement : monsterMove, monsterStop;

    void readMover(ref ByteReader r, ulong guid)
    {
        assert(r.readPackedGuid() == guid);
        if (byVersion!(false, false, true))
            assert(r.read!ubyte == 0, "the move did not originate from a vehicle departure");
    }

    const path = [Vector3(0, 0, 0), Vector3(10, 0, 0), Vector3(10, 0.2f, 0), Vector3(20, 0, 0)];
    auto spline = MoveSpline(path, SplineFlags.none, 10, 3);
    auto r = ByteReader(monsterMove(0xF130_0000_0000_0001, spline).body_);
    readMover(r, 0xF130_0000_0000_0001);
    assert(r.read!float == 0 && r.read!float == 0 && r.read!float == 0 && r.read!uint == 3);
    enum runMode = byVersion!(0x100u, 0x100u, 0u);
    assert(r.read!ubyte == MonsterMoveType.normal && r.read!uint == runMode);
    assert(r.read!uint == spline.duration);
    assert(r.read!uint == 3, "the destination and two offsets; none is tiny");
    assert(r.read!float == 20 && r.read!float == 0 && r.read!float == 0);
    enum offsetX = byVersion!(10.0f, 0.0f, 0.0f);
    assert(r.read!uint == packXYZ(offsetX, 0, 0) && r.read!uint == packXYZ(offsetX, -0.2f, 0) && r.empty);

    // Classic omits a point close to the destination. The expansions keep it, relative to the midpoint.
    const close = [Vector3(0, 0, 0), Vector3(19.5f, 0, 0), Vector3(20, 0, 0)];
    auto near = MoveSpline(close, SplineFlags.finalAngle, 10, 4, 2);
    r = ByteReader(monsterMove(1, near).body_);
    readMover(r, 1);
    r.readBytes(16);
    assert(r.read!ubyte == MonsterMoveType.facingAngle && r.read!float == 2);
    assert(r.read!uint == runMode, "the final facing is not among the flags");
    r.read!uint;
    assert(r.read!uint == byVersion!(1u, 2u, 2u));
    assert(r.read!float == 20 && r.read!float == 0 && r.read!float == 0);
    if (byVersion!(false, true, true))
        assert(r.read!uint == packXYZ(-9.5f, 0, 0));
    assert(r.empty);

    auto flight = MoveSpline(path, SplineFlags.flying, 10, 5);
    r = ByteReader(monsterMove(1, flight).body_);
    readMover(r, 1);
    r.readBytes(16);
    assert(r.read!ubyte == MonsterMoveType.normal);
    assert(r.read!uint == byVersion!(0x300u, 0x300u, 0x2000u));
    assert(r.read!uint == flight.duration && r.read!uint == path.length - 1);
    foreach (point; path[1 .. $])
        assert(Vector3(r.read!float, r.read!float, r.read!float) == point);
    assert(r.empty);

    r = ByteReader(monsterStop(1, Position(1, 2, 3, 0), 5).body_);
    readMover(r, 1);
    assert(r.read!float == 1 && r.read!float == 2 && r.read!float == 3 && r.read!uint == 5);
    assert(r.read!ubyte == MonsterMoveType.stop && r.empty);
}

unittest
{
    // A spline written and read back is the same walk at the same point of it.
    auto walk = MoveSpline([Vector3(0, 0, 0), Vector3(10, 0, 0), Vector3(10, 7, 1)], SplineFlags.finalAngle, 2.5f, 42, 1);
    walk.update(3333);
    ByteWriter w;
    walk.writeExact(w);
    auto r = ByteReader(w.data);
    auto copy = MoveSpline.readExact(r);
    assert(r.empty && copy.duration == walk.duration && copy.timePassed == walk.timePassed && copy.id == 42);
    assert(copy.position == walk.position && copy.path == walk.path && copy.flags == walk.flags);
    copy.update(100_000);
    walk.update(100_000);
    assert(copy.position == walk.position && copy.finalized);

    w.clear();
    MoveSpline.stopped(7).writeExact(w);
    r = ByteReader(w.data);
    const none = MoveSpline.readExact(r);
    assert(none.finalized && !none.initialized && none.id == 7);
}


// The create block's intermediate points, its destination and Wrath's mode and timing fields.
unittest
{
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.clientversion : byVersion;
    import dmangos.protocol.update : writeSplineCreate;

    void checkPath(Vector3[] path, uint elapsed)
    {
        auto walk = MoveSpline(path, SplineFlags.none, 2.5f, 9);
        walk.update(elapsed);
        ByteWriter w;
        writeSplineCreate(w, walk);
        auto r = ByteReader(w.data);
        assert(r.read!uint == 0 && r.read!uint == elapsed && r.read!uint == walk.duration && r.read!uint == 9);
        enum wrathFields = byVersion!(false, false, true);
        if (wrathFields)
            assert(r.read!float == 1 && r.read!float == 1 && r.read!float == 0 && r.read!uint == 0);
        const points = wrathFields ? path ~ path[$ - 1] : path[0] ~ path ~ path[$ - 1];
        assert(r.read!uint == points.length);
        foreach (point; points)
            assert(Vector3(r.read!float, r.read!float, r.read!float) == point);
        if (wrathFields)
            assert(r.read!ubyte == 0, "linear");
        assert(Vector3(r.read!float, r.read!float, r.read!float) == path[$ - 1] && r.empty);
    }

    checkPath([Vector3(1, 2, 3), Vector3(5, 2, 3)], 100);
    checkPath([Vector3(0, 0, 0), Vector3(10, 0, 0), Vector3(10, 0.2f, 0), Vector3(20, 0, 0)], 1000);
}
