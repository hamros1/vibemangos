/**
 * How creatures move on their own: each creature has a movement generator, chosen from its spawn's
 * `MovementType` (`selectMovement`), that starts walks along splines (`launch`) when it is time,
 * and the creature follows its spline as the map ticks (`followSpline`).
 *
 * - `IdleMovement` (type 0): stands.
 * - `WanderMovement` (type 1): walks to random points within `spawndist` of its spawn point, one to
 *   three walks in a row, then waits 3 to 10 seconds.
 * - `WaypointMovement` (type 2): walks its `creature_movement` path (or its entry's
 *   `creature_movement_template` path) round and round, waiting where a point says; type 4 walks it
 *   back and forth. Paths are sent a few points at a time, at least six seconds' worth. A script
 *   can pause it.
 * - `PointMovement`: a walk to one point a script asked for, then back to the movement before.
 *
 * A point's script (`ScriptId`) runs when the creature gets there. What is not here yet: AI being
 * told of arrivals, scripts pausing the path or changing it, formations,
 * and type 3 (an air or water path for creatures with that habitat). Without movement maps, paths are
 * straight lines; a random point's height is always taken from the terrain (`allowedPositionZ`),
 * not from movement maps.
 */
module dmangos.world.creatures.motion;

import std.typecons : Flag, No, Yes;

import dmangos.world.spells.ids;

import std.math : cos, isNaN, PI, sin;

import std.random : Random, uniform, uniform01;

import dmangos.bytes : ByteReader, ByteWriter;
import dmangos.vmap.math : Vector3;
import dmangos.world.creatures.creature : Creature, CreatureSpawn;
import dmangos.world.objects.elevators : DockRoute;
import dmangos.world.objects.movement : MovementFlags, MoveType, Position;
import dmangos.protocol.opcodes : Opcode;
import dmangos.protocol.movement : SplineMode, monsterMove, monsterStop, splineMode;
import dmangos.clientversion : isWotlk;
import dmangos.world.objects.spline;
import dmangos.protocol.chat : ServerEmote;
import dmangos.protocol.packet : Packet;

/// The kinds of movement, as far as the database uses them.
enum MotionType : uint
{
    idle = 0,
    random = 1,
    waypoint = 2,
    path = 3,
    linearWaypoint = 4,
    point = 8,
    distract = 11, /// standing, distracted (Distract)
    follow = 14,  /// after a linked leader (`dmangos.world.creatures.linking`)
}

enum WaypointGait : ubyte
{
    default_,
    walk,
    run,
    fly,
}

/// The facing a path's row gives its point: 100 there means none, NaN here (an angle of 100 would turn it somewhere).
float pathFacing(float stored) pure nothrow @nogc @safe
{
    return stored == 100 ? float.nan : stored;
}

/// A point of a path.
struct WaypointNode
{
    uint point;         /// its number in the path, from 1
    float x = 0;
    float y = 0;
    float z = 0;
    float orientation = float.nan; /// where to face when waiting there; NaN: no facing (100 in the table)
    uint delay;         /// milliseconds to wait there
    uint scriptId;      /// `dbscripts_on_creature_movement`, run when it gets there
    WaypointGait gait;
    uint emote;
    uint model;
}

/// The paths of `creature_movement` (by spawn) and `creature_movement_template`.
final class WaypointStore
{
    private
    {
        WaypointNode[][uint] bySpawn;    // spawn guid -> path, by point
        WaypointNode[][uint] byEntry;    // entry << 8 | path id -> path
        WaypointNode[][uint] byPath;     // `waypoint_path`: path id -> path
        WaypointNode[][uint] byScript;   // `script_waypoint`: entry << 8 | path id -> path
    }

    /// Adds a `script_waypoint` point.
    void addScriptNode(uint entry, uint pathId, WaypointNode node)
    {
        byScript[entry << 8 | pathId] ~= node;
    }

    /// The `script_waypoint` path `pathId` of creatures of `entry` (CMaNGOS's `PATH_FROM_EXTERNAL`); null if none.
    const(WaypointNode)[] scriptPath(uint entry, uint pathId) const
    {
        return byScript.get(entry << 8 | pathId, null);
    }

    /// Adds a `waypoint_path` point.
    void addPathNode(uint pathId, WaypointNode node)
    {
        byPath[pathId] ~= node;
    }

    /// The `waypoint_path` path `pathId`; null if none.
    const(WaypointNode)[] path(uint pathId) const
    {
        return byPath.get(pathId, null);
    }

    /// Adds a `creature_movement` point; `finish` sorts them.
    void addSpawnNode(uint guid, WaypointNode node)
    {
        bySpawn[guid] ~= node;
    }

    /// Adds a `creature_movement_template` point.
    void addEntryNode(uint entry, uint pathId, WaypointNode node)
    {
        byEntry[entry << 8 | pathId] ~= node;
    }

    /// Puts each path in point order, and drops those with a point 0.
    void finish()
    {
        import std.algorithm.searching : canFind;
        import std.algorithm.sorting : sort;

        foreach (paths; [&bySpawn, &byEntry, &byPath, &byScript])
        {
            uint[] broken;
            foreach (key, ref path; *paths)
            {
                path.sort!((a, b) => a.point < b.point);
                if (path.canFind!(n => n.point == 0))
                    broken ~= key;
            }
            foreach (key; broken)
                (*paths).remove(key);
        }
    }

    /// The spawn's own path, or else its entry's path 0; null if neither.
    const(WaypointNode)[] defaultPath(uint entry, uint guid) const
    {
        if (auto path = guid in bySpawn)
            return *path;
        return byEntry.get(entry << 8, null);
    }

    /**
     * The path a script names: `pathId` of `waypoint_path` (`fromTable`), or else the entry's path `pathId`
     * (`creature_movement_template`); path 0 is the spawn's own, or its entry's first.
     */
    const(WaypointNode)[] pathFor(uint entry, uint guid, uint pathId, bool fromTable) const
    {
        if (fromTable)
            return path(pathId);
        if (pathId == 0)
            return defaultPath(entry, guid);
        return byEntry.get(entry << 8 | pathId, null);
    }

    /// Number of paths.
    @property size_t length() const
    {
        return bySpawn.length + byEntry.length;
    }
}

/// What movement needs from the map the creature is on.
interface MotionWorld
{
    /// The ground below or near `z`; `invalidHeightValue` and below if none.
    float groundHeight(float x, float y, float z, Flag!"swim" swim);

    /// How high a swimmer may be above `groundZ`.
    float waterOrGroundLevel(float x, float y, float z, float groundZ, float minWaterDeep);

    /// Surface level at a point inside the water column, or invalidHeightValue.
    float waterSurface(Vector3 at);

    /// A checked route over water and the nearby shore. True with an empty route means blocked.
    bool pathOnWater(Vector3 from, Vector3 to, out Vector3[] route);

    /// Sends a packet to the players whose clients have the object `guid`.
    void sendToObservers(ulong guid, Opcode opcode, const(ubyte)[] body_);

    /// ditto, a packet of `dmangos.protocol`
    void sendToObservers(ulong guid, const Packet packet);

    /// Sends changes in a creature's public fields to those who can see it.
    void flushCreature(Creature creature);

    /// The map's random numbers.
    ref Random random();

    /// Starts a waypoint's script (`DbScriptType.creatureMovement`), the creature its source and target.
    void waypointScript(Creature creature, uint scriptId);

    /**
     * The way from `from` to `to` over the map's movement maps, `from` first; empty
     * where there are none (or an end is off them): then the unit walks straight.
     */
    Vector3[] pathBetween(Vector3 from, Vector3 to);

    /// A leg to an animated platform or away from it, which may need to wait for the next stop.
    DockRoute pathAtDock(Vector3 from, Vector3 to, float speed, out Vector3[] route);

    /// Whether the point is in water deep enough for a swimmer.
    bool swimmableAt(Vector3 at, float minimumDepth);

    /// A target at the surface or just above it can be approached from inside the water.
    bool swimmingTarget(Vector3 at, float minimumDepth, out Vector3 submerged);

    /// The first leg of a route from land into deep water, or from water onto land.
    Vector3[] pathToShore(Vector3 from, Vector3 to, float minimumDepth, bool swimming);

    /// Whether both endpoints are submerged. A null route then means they cannot be connected safely.
    bool pathInWater(Vector3 from, Vector3 to, float minimumDepth, out Vector3[] route);

    /// Where unit `guid` is on the map; false if it is not here.
    bool positionOf(ulong guid, out Position at);
}

/// How a creature moves on its own: see the module documentation.
abstract class MovementGenerator
{
    /// The type, as the database and `.npc info` know it.
    @property MotionType type() const;

    /// `Initialize`: starts, on the creature's first tick on the map.
    void initialize(Creature creature, MotionWorld world)
    {
    }

    /// `Update`: `diff` milliseconds on.
    void update(Creature creature, MotionWorld world, int diff)
    {
    }

    /**
     * For how many milliseconds `update` would do nothing but count down (docs/DESIGN.md, step 4: the
     * map lets the creature sleep that long); 0 if it must be updated every tick.
     */
    int idleFor(const Creature creature) const
    {
        return 0;
    }

    /// Writes what changes as it runs, for the creature's next owner (docs/CLUSTER.md).
    void save(ref ByteWriter w) const
    {
    }

    /// Reads what `save` wrote, into a generator of the same type made for the same spawn.
    void load(ref ByteReader r)
    {
    }
}

/// Standing still.
final class IdleMovement : MovementGenerator
{
    override @property MotionType type() const
    {
        return MotionType.idle;
    }

    override int idleFor(const Creature creature) const
    {
        return int.max;
    }
}

/// The idle generator: it holds nothing, so every creature standing still shares one (per thread).
IdleMovement idleMovement() nothrow @safe
{
    static IdleMovement shared_;
    if (shared_ is null)
        shared_ = new IdleMovement;
    return shared_;
}

/// Wandering: random walks near the spawn point, with waits between them.
final class WanderMovement : MovementGenerator
{
    enum delayMin = 3000, delayMax = 10_000, movesMax = 3;

    private
    {
        Vector3 centre;
        float radius;
        bool randomRun;    // CREATURE_EXTRA_FLAG_RUN_DURING_WANDER
        int nextMoveTimer;
        uint nextMoveCount = 1;
    }

    /// Around `centre`, at most `radius` yards from it.
    this(Vector3 centre, float radius, bool randomRun)
    {
        this.centre = centre;
        this.radius = radius;
        this.randomRun = randomRun;
    }

    override @property MotionType type() const
    {
        return MotionType.random;
    }

    override void initialize(Creature creature, MotionWorld world)
    {
        if (!creature.spline.finalized)
            interruptMoving(creature, world);
    }

    override void save(ref ByteWriter w) const
    {
        w.put(centre.x);
        w.put(centre.y);
        w.put(centre.z);
        w.put(radius);
        w.put(randomRun);
        w.put(nextMoveTimer);
        w.put(nextMoveCount);
    }

    override void load(ref ByteReader r)
    {
        centre = Vector3(r.read!float, r.read!float, r.read!float);
        radius = r.read!float;
        randomRun = r.read!bool;
        nextMoveTimer = r.read!int;
        nextMoveCount = r.read!uint;
    }

    /// Standing between walks: until the next.
    override int idleFor(const Creature creature) const
    {
        return creature.spline.finalized && nextMoveTimer > 0 ? nextMoveTimer : 0;
    }

    override void update(Creature creature, MotionWorld world, int diff)
    {
        if (!creature.spline.finalized)
            return;
        nextMoveTimer -= diff;
        if (nextMoveTimer > 0)
            return;
        if (!setLocation(creature, world))
            nextMoveTimer = 500;
        else if (nextMoveCount > 1)
            --nextMoveCount;
        else
        {
            nextMoveCount = uniform!"[]"(1, movesMax, world.random);
            nextMoveTimer = uniform!"[]"(delayMin, delayMax, world.random);
        }
    }

private:
    /// A walk to a random point, round what is in the way.
    bool setLocation(Creature creature, MotionWorld world)
    {
        const angle = uniform01!float(world.random) * 2 * cast(float) PI;
        const range = uniform01!float(world.random) * radius;
        auto end = Vector3(centre.x + range * cos(angle), centre.y + range * sin(angle), centre.z);
        const at = creature.position;
        const start = Vector3(at.x, at.y, at.z);
        const offset = start - end;
        if (offset.dot(offset) < 0.01f)
            return false;
        allowedPositionZ(creature, world, end);
        const walk = randomRun ? uniform!"[]"(0, 99, world.random) >= 15 : true;
        return launch(creature, world, [start, end], walk ? Yes.walk : No.walk, float.nan, Yes.generatePath) != 0;
    }
}

/// Walking a waypoint path, round and round or (`linear`) back and forth.
final class WaypointMovement : MovementGenerator
{
    /// A path is sent with the points after the next until it is this long (milliseconds).
    enum minimumPathTime = 6000;
    /// A path through points without a wait is sent again this long before its end.
    enum preSendTime = 1500;

    private
    {
        WaypointNode[] path;
        uint pathId;
        bool fromTable;
        bool linear;
        bool drivingBack;   // `m_driveWayBack`
        size_t current;     // `m_currentWaypointNode`
        uint currentPoint;  // `i_currentNode`
        uint lastReached;   // `m_lastReachedWaypoint`; 0 for none
        int nextMoveTime;   // `i_nextMoveTime`: waiting while above 0
        int pathDuration;
        size_t[] nodeIndexes; // spline points that are path points, to arrive at on the way
        bool continueToWaypoint; // an intermediate leg, or the spline could not start
    }

    bool flightLeg; /// the current waypoint spline is airborne

    bool paused; /// paused by a script (`ScriptCommand.pauseWaypoints`): stands where it is until resumed

    @property uint lastWaypoint() const { return lastReached; }

    /// A lone point without a wait waits five seconds.
    this(const(WaypointNode)[] path, bool linear, uint pathId = 0, bool fromTable = false)
    {
        this.linear = linear;
        this.pathId = pathId;
        this.fromTable = fromTable;
        setPath(path);
        if (this.path.length)
            currentPoint = this.path[0].point;
    }

    /// It heads first for its point `point` (`SetNextWaypoint`); false if the path has none of that number.
    bool startAt(uint point)
    {
        foreach (i, ref node; path)
            if (node.point == point)
            {
                current = i;
                currentPoint = point;
                return true;
            }
        return false;
    }

    private void setPath(const(WaypointNode)[] nodes)
    {
        path = nodes.dup;
        if (path.length == 1 && path[0].delay == 0)
            path[0].delay = 5000;
    }

    /// Rebuilds the database route before resuming its saved progress, even on an idle spawn.
    static WaypointMovement restore(ref ByteReader state, const WaypointStore waypoints,
        const ref CreatureSpawn spawn, bool linear)
    {
        auto route = new WaypointMovement(null, linear);
        route.load(state);
        route.setPath(waypoints.pathFor(spawn.entry, spawn.guid, route.pathId, route.fromTable));
        if (!route.path.length)
            return null;
        if (route.current >= route.path.length)
            route.current = 0;
        return route;
    }

    override @property MotionType type() const
    {
        return linear ? MotionType.linearWaypoint : MotionType.waypoint;
    }

    override void save(ref ByteWriter w) const
    {
        w.put(drivingBack);
        w.put(cast(uint) current);
        w.put(currentPoint);
        w.put(lastReached);
        w.put(nextMoveTime);
        w.put(pathDuration);
        w.put(cast(ushort) nodeIndexes.length);
        foreach (i; nodeIndexes)
            w.put(cast(uint) i);
        w.put(continueToWaypoint);
        w.put(paused);
        w.put(pathId);
        w.put(fromTable);
        w.put(flightLeg);
    }

    override void load(ref ByteReader r)
    {
        drivingBack = r.read!bool;
        current = r.read!uint;
        currentPoint = r.read!uint;
        lastReached = r.read!uint;
        nextMoveTime = r.read!int;
        pathDuration = r.read!int;
        nodeIndexes = new size_t[r.read!ushort];
        foreach (ref i; nodeIndexes)
            i = r.read!uint;
        continueToWaypoint = r.read!bool;
        paused = r.read!bool;
        // Older bundles had progress only. They resolve the spawn or entry's default path.
        if (!r.empty)
        {
            pathId = r.read!uint;
            fromTable = r.read!bool;
            if (!r.empty)
                flightLeg = r.read!bool;
        }
        if (path.length && current >= path.length) // the path changed under it: start it over
            current = 0;
    }

    /// Off to the first point at once.
    override void initialize(Creature creature, MotionWorld world)
    {
        if (path.length)
            sendNextPath(creature, world);
    }

    /// Waiting at a point (or paused, or without a path): until it goes on.
    override int idleFor(const Creature creature) const
    {
        if (path.length == 0 || (paused && creature.spline.finalized))
            return int.max;
        return nextMoveTime > 0 && creature.spline.finalized ? nextMoveTime : 0;
    }

    override void update(Creature creature, MotionWorld world, int diff)
    {
        if (path.length == 0)
            return;
        if (paused)
        {
            if (!creature.spline.finalized)
            {
                interruptMoving(creature, world);
                nextMoveTime = 1; // goes on to its point when resumed
            }
            return;
        }
        if (nextMoveTime > 0)
        {
            if (!creature.spline.finalized)
                stopMoving(creature, world);
            nextMoveTime -= diff;
            if (nextMoveTime <= 0)
                sendNextPath(creature, world);
            return;
        }
        if (creature.spline.finalized)
        {
            if (!continueToWaypoint)
                arrived(creature, world);
            if (nextMoveTime <= 0)
                sendNextPath(creature, world);
            return;
        }
        if (pathDuration <= 0)
        {
            if (path[current].delay == 0)
                sendNextPath(creature, world);
        }
        else
            pathDuration -= diff;
        if (nodeIndexes.length && creature.spline.currentPathIndex >= nodeIndexes[0])
        {
            nodeIndexes = nodeIndexes[1 .. $];
            arrived(creature, world);
        }
    }

private:
    /// At the current point; on to the next, waiting first if the point says so.
    void arrived(Creature creature, MotionWorld world)
    {
        if (lastReached == currentPoint)
            return;
        lastReached = path[current].point;
        const ref node = path[current];
        const wait = node.delay;
        if (node.model)
        {
            import dmangos.protocol.updatefields : UNIT_FIELD_DISPLAYID;
            creature.values.set!UNIT_FIELD_DISPLAYID(node.model);
            world.flushCreature(creature);
        }
        if (node.emote)
        {
            world.sendToObservers(creature.guid, imported!"dmangos.protocol.packet".packet(ServerEmote(node.emote, creature.guid)));
        }
        if (node.scriptId)
            world.waypointScript(creature, node.scriptId);
        if (creature.ai !is null)
            creature.ai.scriptWaypointReached(pathId, lastReached);
        switchToNextNode();
        if (wait > 0)
            nextMoveTime = wait;
        currentPoint = path[current].point;
    }

    /// Moves on to the next point of the path.
    void switchToNextNode()
    {
        if (!linear)
            current = (current + 1) % path.length;
        else if (path.length > 1)
        {
            if (!drivingBack && current + 1 == path.length)
                drivingBack = true;
            else if (drivingBack && current == 0)
                drivingBack = false;
            current = drivingBack ? current - 1 : current + 1;
        }
    }

    /// The point after `node` along the way; false where a linear path turns.
    bool nodeAfter(ref size_t node, bool looped) const
    {
        if (!linear)
        {
            node = (node + 1) % path.length;
            return true;
        }
        const outwards = looped ? drivingBack : !drivingBack;
        if (outwards ? node + 1 == path.length : node == 0)
            return false;
        node = outwards ? node + 1 : node - 1;
        return true;
    }

    /**
     * A walk to the current point, and on through the points after it
     * without a wait until the walk lasts `minimumPathTime`; facing as the last point says.
     */
    void sendNextPath(Creature creature, MotionWorld world)
    {
        nodeIndexes = null;
        const(WaypointNode)* next = &path[current];
        const gait = next.gait;
        flightLeg = gait == WaypointGait.fly && (creature.template_.inhabitType & 4) != 0;
        const walk = gait == WaypointGait.default_ || gait == WaypointGait.walk;
        if (path.length == 1)
            lastReached = 0;
        creature.refreshSwimming(world);
        const habitat = creature.canSwim && !creature.flyingMovement;
        if (habitat)
        {
            bool underwater;
            const destination = habitatDestination(creature, world, Vector3(next.x, next.y, next.z), underwater);
            if (underwater || creature.movement.has(MovementFlags.swimming) || creature.waterOnly)
            {
                const facing = next.delay ? next.orientation : float.nan;
                const leg = launchHabitatPath(creature, world, destination, underwater, walk, facing);
                continueToWaypoint = leg.continues || !leg.duration;
                pathDuration = int.max; // the next leg must wait for the real endpoint
                if (!leg.duration)
                    nextMoveTime = 500;
                return;
            }
        }

        const timingWalk = gait == WaypointGait.default_ ? creature.movement.has(MovementFlags.walkMode) : walk;
        const speed = creature.pace(timingWalk);
        const dockSpeed = creature.pace(walk);
        const at = creature.spline.finalized ? creature.position : creature.spline.position;
        const from = Vector3(at.x, at.y, at.z);
        Vector3[] dock;
        const dockLeg = creature.flyingMovement ? DockRoute.unrelated
            : world.pathAtDock(from, Vector3(next.x, next.y, next.z), dockSpeed, dock);
        if (dockLeg != DockRoute.unrelated || creature.ridingPlatform)
        {
            const facing = dockLeg == DockRoute.complete && next.delay ? next.orientation : float.nan;
            pathDuration = int.max;
            if (dock.length && launchSpline(creature, world, dock, walk, swimming: false, facing, float.nan))
                continueToWaypoint = dockLeg == DockRoute.approach;
            else
            {
                stopMoving(creature, world);
                continueToWaypoint = true;
                nextMoveTime = 500;
            }
            return;
        }
        Vector3[] points = [from];

        // BuildIntPath: a straight line to the point; its time, from the point before.
        uint travel(const ref WaypointNode node)
        {
            const end = Vector3(node.x, node.y, node.z);
            const time = cast(uint)((end - points[$ - 1]).magnitude() / speed * 1000);
            points ~= end;
            return time;
        }

        uint travelTime = travel(*next);
        size_t stationaryLegs = travelTime ? 0 : 1;
        bool looped;
        bool mustFinish;
        size_t node = current;
        while (next.delay == 0 && travelTime < minimumPathTime && stationaryLegs < path.length)
        {
            size_t after = node;
            if (!nodeAfter(after, looped))
            {
                if (looped)
                    break;
                looped = true;
                if (!nodeAfter(after, looped: true))
                    break;
            }
            const candidate = &path[after];
            const end = Vector3(candidate.x, candidate.y, candidate.z);
            Vector3 submerged;
            if (candidate.gait != gait || (habitat && world.swimmingTarget(end, creature.collisionHeight, submerged))
                || (!creature.flyingMovement && world.pathAtDock(points[$ - 1], end, dockSpeed, dock)
                    != DockRoute.unrelated))
            {
                mustFinish = true;
                break;
            }
            nodeIndexes ~= points.length - 1;
            const legTime = travel(*candidate);
            travelTime += legTime;
            stationaryLegs = legTime ? 0 : stationaryLegs + 1;
            node = after;
            next = candidate;
        }

        const facing = !isNaN(next.orientation) && next.delay != 0 ? next.orientation : float.nan;
        pathDuration = launch(creature, world, points, walk ? Yes.walk : No.walk, facing);
        continueToWaypoint = !pathDuration;
        if (continueToWaypoint)
            nextMoveTime = 500;
        // A loop of duplicate waypoints adds no travel time and must finish before sending another one.
        else if (next.delay == 0 && !mustFinish && stationaryLegs < path.length)
            pathDuration -= preSendTime;
    }
}

/**
 * A walk (or run) to one point, facing there as
 * told; then the movement it had before goes on and its arrival action runs.
 */
final class PointMovement : MovementGenerator
{
    private Vector3 destination;
    private float facing;
    private bool walk;
    package(dmangos.world) MovementGenerator after; // what it goes back to
    private HabitatStep step;
    package(dmangos.world) bool notifyScript;
    package(dmangos.world) uint arrivalPoint, relay;
    package(dmangos.world) ulong orderedBy, relayTarget;
    private int retreatDelay;
    private bool retreatArrived;

    package(dmangos.world) bool retreating() const { return retreatDelay > 0; }
    package(dmangos.world) void retreat(int delay) { retreatDelay = delay; }

    ///
    this(Vector3 destination, float facing, bool walk, MovementGenerator after)
    {
        this.destination = destination;
        this.facing = facing;
        this.walk = walk;
        this.after = after;
    }

    override @property MotionType type() const
    {
        return MotionType.point;
    }

    override void save(ref ByteWriter w) const
    {
        w.put(destination.x);
        w.put(destination.y);
        w.put(destination.z);
        w.put(facing);
        w.put(walk);
        w.put(step.duration);
        w.put(step.continues);
        w.put(notifyScript);
        w.put(arrivalPoint);
        w.put(orderedBy);
        w.put(relay);
        w.put(relayTarget);
        w.put(after !is null);
        if (after !is null)
            saveMovement(w, after);
        if (retreating)
        {
            w.put(retreatDelay);
            w.put(retreatArrived);
        }
    }

    static PointMovement restore(ref ByteReader r, const Creature creature, const WaypointStore waypoints,
        MovementGenerator fallback)
    {
        auto move = new PointMovement(Vector3(r.read!float, r.read!float, r.read!float), r.read!float, r.read!bool, null);
        move.step = HabitatStep(r.read!int, r.read!bool);
        move.notifyScript = r.read!bool;
        move.arrivalPoint = r.read!uint;
        move.orderedBy = r.read!ulong;
        move.relay = r.read!uint;
        move.relayTarget = r.read!ulong;
        if (r.read!bool)
            move.after = readMovement(r, creature, waypoints, fallback);
        if (r.remaining)
        {
            move.retreatDelay = r.read!int;
            move.retreatArrived = r.read!bool;
        }
        return move;
    }

    override void initialize(Creature creature, MotionWorld world)
    {
        creature.refreshSwimming(world);
        bool underwater;
        const target = habitatDestination(creature, world, destination, underwater);
        step = launchHabitatPath(creature, world, target, underwater, walk, facing);
    }

    override void update(Creature creature, MotionWorld world, int diff)
    {
        import dmangos.world.spells.ids : AuraType;

        if (retreating && !retreatArrived && (creature.immobilized || creature.auras.feared
            || creature.auras.has(AuraType.modConfuse)))
        {
            step.duration = 0;
            return;
        }
        if (!step.duration)
            return initialize(creature, world);
        if (!creature.spline.finalized)
            return;
        if (step.continues)
            return initialize(creature, world);
        if (retreating)
        {
            if (!retreatArrived)
            {
                retreatArrived = true;
                return;
            }
            if ((retreatDelay -= diff) > 0)
                return;
            creature.ai.reachedRetreatPoint();
            creature.values.setTarget(creature.ai.currentVictim);
            world.flushCreature(creature);
        }
        // There: back to what it did before (from where it stands now).
        creature.generator = after is null ? idleMovement() : after;
        creature.generator.initialize(creature, world);
        if (creature.ai !is null)
        {
            if (notifyScript)
                creature.ai.scriptPointArrived(arrivalPoint, orderedBy);
            if (relay)
                creature.ai.scriptRelay(cast(int) relay, relayTarget);
        }
    }
}

/**
 * Distracted (Distract): standing where it was stopped, facing what distracted it, for a while; then
 * what it did before goes on from where it stands (CMaNGOS's `DistractMovementGenerator`).
 */
final class DistractMovement : MovementGenerator
{
    private int left;                // ms it stands yet
    package(dmangos.world) MovementGenerator after; // what it goes back to

    ///
    this(int ms, MovementGenerator after)
    {
        left = ms;
        this.after = after;
    }

    override @property MotionType type() const
    {
        return MotionType.distract;
    }

    override void update(Creature creature, MotionWorld world, int diff)
    {
        if ((left -= diff) > 0)
            return;
        creature.generator = after is null ? idleMovement() : after;
        creature.generator.initialize(creature, world);
    }

    /// Milliseconds it stands yet.
    @property int remaining() const
    {
        return left;
    }

    override void save(ref ByteWriter w) const
    {
        w.put(left);
        w.put(after !is null);
        if (after !is null)
            saveMovement(w, after);
    }

    static DistractMovement restore(ref ByteReader r, const Creature creature, const WaypointStore waypoints,
        MovementGenerator fallback)
    {
        const left = r.read!int;
        auto after = r.read!bool ? readMovement(r, creature, waypoints, fallback) : null;
        return new DistractMovement(left, after);
    }
}

/**
 * Following a leader (a linked creature): it keeps `distance` yards from it at `angle` from the
 * leader's facing, as their spawns stood, walking after it when it moves (running to catch up when
 * far behind). If the leader is gone it stands.
 */
final class FollowMovement : MovementGenerator
{
    ulong leader;
    float distance = 0, angle = 0;
    private Position followedTo;
    private bool following;

    ///
    this(ulong leader, float distance, float angle)
    {
        this.leader = leader;
        this.distance = distance;
        this.angle = angle;
    }

    override @property MotionType type() const
    {
        return MotionType.follow;
    }

    override void update(Creature creature, MotionWorld world, int diff)
    {
        import std.math : cos, sin, sqrt;

        Position at;
        if (!world.positionOf(leader, at))
            return;
        const a = at.orientation + angle;
        const x = at.x + distance * cos(a), y = at.y + distance * sin(a);
        creature.refreshSwimming(world);
        bool underwater;
        const destination = followDestination(creature, world, at, x, y, underwater);
        const vertical = underwater || creature.movement.has(MovementFlags.swimming);
        const here = creature.spline.finalized ? creature.position : creature.spline.position;
        const dz = vertical ? here.z - destination.z : 0.0f;
        const off = sqrt((here.x - destination.x) ^^ 2 + (here.y - destination.y) ^^ 2 + dz * dz);
        if (off < 1)
            return;
        // Set off again only when the leader moved on since the last setting off.
        const movedZ = vertical ? at.z - followedTo.z : 0.0f;
        if (following && !creature.spline.finalized
            && at.distanceSq2d(followedTo) + movedZ * movedZ < 1)
            return;
        followedTo = at;
        following = true;
        launchFollowPath(creature, world, destination, underwater, off < 15, at.orientation);
    }

    override void save(ref ByteWriter w) const
    {
        w.put(leader);
        w.put(distance);
        w.put(angle);
        w.put(followedTo.x);
        w.put(followedTo.y);
        w.put(followedTo.z);
        w.put(followedTo.orientation);
        w.put(following);
    }

    override void load(ref ByteReader r)
    {
        leader = r.read!ulong;
        distance = r.read!float;
        angle = r.read!float;
        followedTo = Position(r.read!float, r.read!float, r.read!float, r.read!float);
        following = r.read!bool;
    }
}

/**
 * The generator for the
 * spawn's movement type. A waypoint creature without a path stands.
 */
MovementGenerator selectMovement(const Creature creature, const WaypointStore waypoints)
{
    const spawn = creature.spawn;
    switch (spawn.movementType)
    {
    case MotionType.random:
        import dmangos.world.creatures.creature : CreatureExtraFlag;

        const runs = (creature.template_.extraFlags & CreatureExtraFlag.runDuringWander) != 0;
        return new WanderMovement(Vector3(spawn.x, spawn.y, spawn.z), spawn.wanderDistance, runs);
    case MotionType.waypoint, MotionType.path, MotionType.linearWaypoint:
        const path = waypoints is null ? null : waypoints.defaultPath(spawn.entry, spawn.guid);
        if (path.length == 0)
            return idleMovement();
        return new WaypointMovement(path, spawn.movementType == MotionType.linearWaypoint);
    default:
        return idleMovement();
    }
}

package void saveMovement(ref ByteWriter writer, const MovementGenerator movement)
{
    writer.put(cast(ubyte) movement.type);
    ByteWriter state;
    movement.save(state);
    writer.put(cast(ushort) state.length);
    writer.putBytes(state.data);
}

/// Restores the generator along with the separately serialized spline.
package MovementGenerator readMovement(ref ByteReader reader, const Creature creature,
    const WaypointStore waypoints, MovementGenerator fallback)
{
    const type = cast(MotionType) reader.read!ubyte;
    auto state = ByteReader(reader.readBytes(reader.read!ushort));
    if (type == MotionType.point)
        return PointMovement.restore(state, creature, waypoints, fallback);
    if (type == MotionType.distract)
        return DistractMovement.restore(state, creature, waypoints, fallback);
    if (waypoints !is null && (type == MotionType.waypoint || type == MotionType.linearWaypoint))
    {
        if (auto route = WaypointMovement.restore(state, waypoints, creature.spawn, type == MotionType.linearWaypoint))
            return route;
        return fallback;
    }
    if (type == fallback.type)
    {
        fallback.load(state);
        return fallback;
    }
    if (type == MotionType.follow)
    {
        auto follower = new FollowMovement(0, 0, 0);
        follower.load(state);
        return follower;
    }
    if (type == MotionType.random)
    {
        auto wander = new WanderMovement(Vector3.init, 0, randomRun: false);
        wander.load(state);
        return wander;
    }
    return type == MotionType.idle ? idleMovement() : fallback;
}

/// The next spline id (`splineCounter`): one counter for every unit on the server, whichever thread moves it.
private shared uint splineCounter = 1;

package(dmangos.world) uint nextSplineId() @safe nothrow @nogc
{
    import core.atomic : atomicOp;

    return atomicOp!"+="(splineCounter, 1) - 1;
}

/// The follow offset, above the ground or at the leader's depth.
package Vector3 followDestination(const Creature creature, MotionWorld world, Position leader, float x, float y,
    out bool underwater)
{
    const destination = Vector3(x, y, leader.z);
    Vector3 submerged;
    underwater = creature.canSwim && !creature.flyingMovement && !creature.surfaceWalking && (
        world.swimmingTarget(destination, creature.collisionHeight, submerged)
        || world.swimmingTarget(Vector3(leader.x, leader.y, leader.z), creature.collisionHeight, submerged));
    return underwater ? submerged : destination;
}

/// A fixed point above the ground or at its requested depth.
package Vector3 habitatDestination(const Creature creature, MotionWorld world, Vector3 point, out bool underwater)
{
    Vector3 submerged;
    underwater = creature.canSwim && !creature.flyingMovement && !creature.surfaceWalking
        && world.swimmingTarget(point, creature.collisionHeight, submerged);
    return underwater ? submerged : point;
}

/// When following on land, adjust the offset to the ground before starting the spline.
package void launchFollowPath(Creature creature, MotionWorld world, Vector3 destination, bool underwater,
    bool walk, float facing)
{
    if (!underwater && !creature.surfaceWalking)
    {
        const ground = world.groundHeight(destination.x, destination.y, destination.z + 2, No.swim);
        if (ground > -100_000)
            destination.z = ground;
    }
    launchHabitatPath(creature, world, destination, underwater, walk, facing);
}

/// A movement spline's time and whether another leg is needed.
package struct HabitatStep
{
    int duration;
    bool continues;
}

/// Travel to a point in the current medium or as far as the first shoreline.
package HabitatStep launchHabitatPath(Creature creature, MotionWorld world, Vector3 destination, bool underwater,
    bool walk, float facing = float.nan)
{
    const swimming = creature.movement.has(MovementFlags.swimming);
    if (creature.waterOnly && !(swimming && underwater))
    {
        stopMoving(creature, world);
        return HabitatStep.init;
    }
    if (creature.canSwim && !creature.flyingMovement && swimming != underwater)
        return HabitatStep(launchShoreLeg(creature, world, destination, walk), true);
    HabitatStep step;
    step.duration = launchPath(creature, world, [Vector3.init, destination], walk, facing, generatePath: true,
        float.nan, step.continues);
    return step;
}

/// Stop just across the shoreline. The next spline takes the speed for its new medium.
package int launchShoreLeg(Creature creature, MotionWorld world, Vector3 destination, bool walk)
{
    const swimming = creature.movement.has(MovementFlags.swimming);
    const at = creature.spline.finalized ? creature.position : creature.spline.position;
    auto path = world.pathToShore(Vector3(at.x, at.y, at.z), destination, creature.collisionHeight, swimming);
    if (!path.length)
    {
        stopMoving(creature, world);
        return 0;
    }
    const speed = swimming ? creature.speeds[MoveType.swim] : float.nan;
    return launch(creature, world, path, (walk && !swimming) ? Yes.walk : No.walk, float.nan, No.generatePath, speed);
}

/**
 * Starts a walk (or run) along `points` from where the creature is, tells
 * the clients, and returns its duration in milliseconds. `facing` (radians, unless NaN) is where it
 * looks at the end. With `generatePath`, a walk from one point to another goes round what is in the
 * way (`MotionWorld.pathBetween`). `speed` (yards a second, unless NaN: its own) is a charge's;
 * `slowdown` multiplies whichever it is (`woundedSlowdown`).
 */
int launch(Creature creature, MotionWorld world, Vector3[] points, Flag!"walk" walk, float facing = float.nan,
    Flag!"generatePath" generatePath = No.generatePath, float speed = float.nan, float slowdown = 1)
{
    bool continues;
    return launchPath(creature, world, points, walk, facing, generatePath, speed, continues, slowdown);
}

/**
 * What a wounded creature's chase, flight or stagger is slowed to: below 30% of its health it goes slower and slower,
 * to half its pace at none, unless its `StaticFlags2` has `NO_WOUNDED_SLOWDOWN` (0x40: the bosses and the like).
 * The flag is in Blizzard's own list (TrinityCore's `CreatureData.h` names it and uses it for nothing); the curve is
 * CMaNGOS's (`TargetedMovementGenerator.cpp`, `RandomMovementGenerator.cpp`), the only source that has one.
 */
float woundedSlowdown(const Creature creature)
{
    import dmangos.world.creatures.creature : staticFlag2NoWoundedSlowdown;

    const max = creature.values.maxHealth;
    if (!max || (creature.template_ !is null && (creature.template_.staticFlags2 & staticFlag2NoWoundedSlowdown)))
        return 1;
    const percent = 100.0f * creature.values.health / max;
    return percent >= 30 ? 1 : 0.5f + percent / 60;
}

private int launchPath(Creature creature, MotionWorld world, Vector3[] points, bool walk, float facing,
    bool generatePath, float speed, out bool continues, float slowdown = 1)
in (points.length > 1)
{
    if (!creature.spline.finalized && (creature.thrown || (creature.spline.flags & SplineFlags.falling)))
        return 0;
    const at = creature.spline.finalized ? creature.position : creature.spline.position;
    points[0] = Vector3(at.x, at.y, at.z);
    if (creature.surfaceWalking && !creature.flyingMovement && !creature.ridingPlatform)
    {
        Vector3[] surface = [points[0]];
        bool usedWater;
        foreach (point; points[1 .. $])
        {
            Vector3[] leg;
            if (world.pathOnWater(surface[$ - 1], point, leg))
            {
                if (leg.length < 2)
                    return 0;
                usedWater = true;
                surface ~= leg[1 .. $];
            }
            else
                surface ~= point;
        }
        if (usedWater)
            return launchSpline(creature, world, surface, walk, swimming: false, facing, speed, slowdown);
    }
    bool swimming;
    const riding = creature.ridingPlatform && !creature.flyingMovement;
    const groundSpeed = isNaN(speed) ? creature.pace(walk) : speed;
    if (riding && (!generatePath || points.length != 2))
    {
        Vector3[] dock;
        if (points.length != 2 || world.pathAtDock(points[0], points[1], groundSpeed, dock) != DockRoute.complete)
        {
            stopMoving(creature, world);
            return 0;
        }
        points = dock;
    }
    // A generated route can use the underwater volume or the regular movement maps.
    if (generatePath && points.length == 2 && !creature.flyingMovement)
    {
        Vector3[] way;
        swimming = creature.movement.has(MovementFlags.swimming)
            && world.pathInWater(points[0], points[1], creature.collisionHeight, way);
        if (swimming)
        {
            if (!way.length)
            {
                stopMoving(creature, world);
                return 0;
            }
            walk = false;
        }
        else
        {
            const dockLeg = world.pathAtDock(points[0], points[1], groundSpeed, way);
            if (dockLeg != DockRoute.unrelated || riding)
            {
                if (!way.length)
                {
                    stopMoving(creature, world);
                    return 0;
                }
                if (dockLeg == DockRoute.approach)
                {
                    continues = true;
                    facing = float.nan;
                }
            }
            else
                way = world.pathBetween(points[0], points[1]);
        }
        if (way.length >= 2)
        {
            way[0] = points[0];
            points = way;
        }
    }

    return launchSpline(creature, world, points, walk, swimming, facing, speed, slowdown);
}

private int launchSpline(Creature creature, MotionWorld world, const(Vector3)[] points, bool walk,
    bool swimming, float facing, float speed, float slowdown = 1)
{
    uint flags = walk ? SplineFlags.none : SplineFlags.runMode;
    if (creature.flyingMovement)
        flags |= SplineFlags.flying;
    float angle = 0;
    if (!isNaN(facing))
    {
        flags |= SplineFlags.finalAngle;
        angle = wrapAngle(facing);
    }
    const velocity = (!isNaN(speed) ? speed : swimming ? creature.speeds[MoveType.swim] : creature.pace(walk)) * slowdown;
    const turns = !isNaN(facing) && points.length == 2 && points[0] == points[1]; // (on the spot: the rooted may)
    if (!(velocity > 0) || (turns ? creature.heldStill : creature.immobilized))
        return 0; // it cannot move (rooted or stunned)
    creature.leavePlatform(world);
    auto move = &creature.movement;
    // 3.3.5a's splines carry no run flag: the client's run mode changes by its own packet (baaronz/decomp
    // `CGUnit_C` spline packets: `OnSetRunMode`), or a walker that turns to run keeps its walk.
    static if (isWotlk)
        if (walk != move.has(MovementFlags.walkMode))
            world.sendToObservers(creature.guid, splineMode(walk ? SplineMode.walkMode : SplineMode.runMode, creature.guid));
    if (walk)
        move.flags |= MovementFlags.walkMode;
    else
        move.flags &= ~MovementFlags.walkMode;
    move.flags |= MovementFlags.splineEnabled | MovementFlags.forward;
    creature.spline = MoveSpline(points, flags, velocity, nextSplineId(), angle);
    creature.positionTimer = 0;
    world.sendToObservers(creature.guid, monsterMove(creature.guid, creature.spline));
    return creature.spline.duration;
}

/// Start gravity from the creature's current position. Supported and swimming units stay put.
package(dmangos.world) bool fallToGround(Creature creature, MotionWorld world, bool replaceFall = false)
{
    import dmangos.world.core.terrain : invalidHeightValue;

    if (!creature.alive || creature.flyingMovement || creature.ridingPlatform
        || creature.movement.has(MovementFlags.hover) || creature.movement.has(MovementFlags.swimming))
        return false;
    if (!replaceFall && !creature.spline.finalized && (creature.spline.flags & SplineFlags.falling))
        return true;
    const at = creature.spline.finalized ? creature.position : creature.spline.position;
    const start = Vector3(at.x, at.y, at.z);
    auto floor = world.groundHeight(at.x, at.y, at.z, Yes.swim);
    const surface = world.waterSurface(start);
    if (surface > floor && (creature.canSwim || creature.surfaceWalking))
        floor = surface;
    if (floor <= invalidHeightValue || at.z - floor < 0.2f)
        return false;
    enum float terminalSpeed = 60.148003f, slowTerminalSpeed = 7.0f;
    const speed = creature.movement.has(MovementFlags.safeFall) ? slowTerminalSpeed : terminalSpeed;
    creature.movement.position = at;
    creature.movement.flags &= ~MovementFlags.forward;
    creature.movement.flags |= MovementFlags.splineEnabled;
    creature.spline = MoveSpline([start, Vector3(at.x, at.y, floor)], SplineFlags.falling | SplineFlags.finalAngle,
        speed, nextSplineId(), at.orientation);
    creature.positionTimer = 0;
    world.sendToObservers(creature.guid, monsterMove(creature.guid, creature.spline));
    return true;
}

/// Throws the creature to `to`, at `speed` yards a second along the ground, in an arc of gravity's (eight straight
/// pieces, which the clients smooth as a flight).
package(dmangos.world) void toss(Creature creature, MotionWorld world, Position to, float speed)
in (speed > 0)
{
    import std.math : atan2, sqrt;
    import dmangos.world.objects.movement : jumpGravity;

    enum pieces = 8;
    const from = Vector3(creature.position.x, creature.position.y, creature.position.z);
    const way = Vector3(to.x, to.y, to.z) - from;
    const seconds = sqrt(way.x * way.x + way.y * way.y) / speed;
    Vector3[pieces + 1] arc;
    foreach (i, ref point; arc)
    {
        const u = cast(float) i / pieces;
        point = from + way * u;
        point.z += jumpGravity * seconds * seconds / 2 * u * (1 - u);
    }
    float length = 0;
    foreach (i; 1 .. arc.length)
        length += (arc[i] - arc[i - 1]).magnitude;
    if (!(seconds > 0) || !(length > 0))
        return stopMoving(creature, world);
    creature.movement.flags |= MovementFlags.splineEnabled | MovementFlags.forward;
    creature.spline = MoveSpline(arc[], SplineFlags.flying | SplineFlags.finalAngle, length / seconds, nextSplineId(),
        wrapAngle(atan2(way.y, way.x)));
    creature.positionTimer = 0;
    world.sendToObservers(creature.guid, monsterMove(creature.guid, creature.spline));
}

/// It stands where it has come to; the clients are told by whoever asks (it sits down in a vehicle).
package(dmangos.world) void haltInPlace(Creature creature)
{
    if (creature.spline.finalized)
        return;
    creature.movement.position = creature.spline.position;
    creature.spline = MoveSpline.stopped(nextSplineId());
    creature.movement.flags &= ~(MovementFlags.forward | MovementFlags.splineEnabled);
}

/// Stands where it is, and tells the clients.
void stopMoving(Creature creature, MotionWorld world)
{
    if (creature.spline.finalized)
        return;
    creature.movement.position = creature.spline.position;
    creature.spline = MoveSpline.stopped(nextSplineId());
    creature.movement.flags &= ~(MovementFlags.forward | MovementFlags.splineEnabled);
    world.sendToObservers(creature.guid, monsterStop(creature.guid, creature.position, creature.spline.id));
}

/// Stops a walk at the point reached.
void interruptMoving(Creature creature, MotionWorld world)
{
    if (creature.spline.finalized)
        return;
    creature.movement.position = creature.spline.position;
    stopMoving(creature, world);
}

/**
 * `diff` milliseconds along the walk. The creature's position follows
 * every 400 ms, and when it arrives.
 */
void followSpline(Creature creature, int diff)
{
    enum positionUpdateDelay = 400;
    if (creature.spline.finalized)
        return;
    creature.spline.update(diff);
    const arrived = creature.spline.finalized;
    if (arrived)
        creature.movement.flags &= ~(MovementFlags.forward | MovementFlags.splineEnabled);
    creature.positionTimer -= diff;
    if (creature.positionTimer > 0 && !arrived)
        return;
    creature.positionTimer = positionUpdateDelay;

    // UpdateSplinePosition: facing along the way, or the final facing.
    auto next = creature.spline.position;
    const was = creature.position;
    if (!(creature.spline.flags & SplineFlags.finalAngle))
    {
        import std.math : atan2;

        if (next.x == was.x && next.y == was.y)
            next.orientation = was.orientation;
        else
        {
            const angle = atan2(next.y - was.y, next.x - was.x);
            next.orientation = angle >= 0 ? angle : 2 * cast(float) PI + angle;
        }
    }
    creature.movement.position = next;
}

/// A creature's allowed height at `p`: on the ground, or between it and the water's surface.
void allowedPositionZ(const Creature creature, MotionWorld world, ref Vector3 p)
{
    import dmangos.world.core.terrain : invalidHeight;

    enum uint inhabitWater = 2, inhabitAir = 4;
    const inhabit = creature.template_.inhabitType;
    if (inhabit & inhabitAir)
    {
        const ground = world.groundHeight(p.x, p.y, p.z, No.swim);
        if (p.z < ground)
            p.z = ground;
        return;
    }
    const canSwim = (inhabit & inhabitWater) != 0 ? Yes.swim : No.swim;
    const ground = world.groundHeight(p.x, p.y, p.z, canSwim);
    const top = canSwim ? world.waterOrGroundLevel(p.x, p.y, p.z, ground, creature.collisionHeight) : ground;
    const surface = creature.surfaceWalking ? world.waterSurface(p) : invalidHeight;
    if (surface > ground)
        p.z = surface;
    else if (top > invalidHeight)
    {
        if (p.z > top)
            p.z = top;
        else if (p.z < ground)
            p.z = ground;
    }
}

version (unittest)
{
    import dmangos.world.creatures.creature : CreatureParts, CreatureTemplate;

    /// Flat ground at `ground`; records what is sent.
    private final class TestWorld : MotionWorld
    {
        float ground = 0;
        Random rng = Random(7);
        Opcode[] sent;
        const(ubyte)[][] bodies;

        float groundHeight(float, float, float, Flag!"swim") { return ground; }
        float waterOrGroundLevel(float, float, float, float groundZ, float) { return groundZ; }
        float surface = -200_000;
        float waterSurface(Vector3) { return surface; }
        bool pathOnWater(Vector3 from, Vector3 to, out Vector3[] route)
        {
            if (surface <= -200_000)
                return false;
            to.z = surface;
            route = [from, to];
            return true;
        }
        void sendToObservers(ulong, Opcode opcode, const(ubyte)[] body_) { sent ~= opcode; bodies ~= body_; }
        void sendToObservers(ulong guid, const Packet packet) { sendToObservers(guid, packet.opcode, packet.body_); }
        void flushCreature(Creature creature) {}
        ref Random random() { return rng; }
        uint[] scripts;
        void waypointScript(Creature, uint scriptId) { scripts ~= scriptId; }
        Vector3[] delegate(Vector3, Vector3) paths; // movement maps, if a test has them
        Vector3[] pathBetween(Vector3 from, Vector3 to) { return paths is null ? null : paths(from, to); }
        bool swimmableAt(Vector3 at, float minimumDepth) { return false; }
        DockRoute pathAtDock(Vector3 from, Vector3 to, float speed, out Vector3[] route) { return DockRoute.unrelated; }
        bool swimmingTarget(Vector3 at, float minimumDepth, out Vector3 submerged) { return false; }
        Vector3[] pathToShore(Vector3 from, Vector3 to, float minimumDepth, bool swimming) { return null; }
        bool pathInWater(Vector3 from, Vector3 to, float minimumDepth, out Vector3[] route) { return false; }
        bool positionOf(ulong guid, out Position at) { return false; }
    }

    private Creature testCreature(CreatureSpawn spawn, uint extraFlags = 0, uint habitat = 1)
    {
        import dmangos.world.tests.testdata : testClientData;

        auto t = new CreatureTemplate;
        t.entry = spawn.entry;
        t.minLevel = t.maxLevel = 1;
        t.modelId1 = 1;
        t.inhabitType = habitat;
        t.extraFlags = extraFlags;
        CreatureParts parts;
        return new Creature(spawn, t, 1, 1, parts, testClientData());
    }

    private bool near(float a, float b) { return (a > b ? a - b : b - a) < 0.01f; }

    /// `ms` milliseconds of map ticks, 100 ms each, as the world updates.
    private void run(Creature creature, MotionWorld world, int ms)
    {
        for (; ms > 0; ms -= 100)
            creature.tick(world, ms < 100 ? ms : 100);
    }
}

/// Wandering: walks within its distance, on the ground, then waits.
unittest
{
    auto world = new TestWorld;
    world.ground = 3;
    auto spawn = CreatureSpawn(1, 100, 0, 50, 50, 5, 0);
    spawn.wanderDistance = 10;
    spawn.movementType = MotionType.random;
    auto creature = testCreature(spawn);
    creature.generator = selectMovement(creature, null);
    assert(creature.generator.type == MotionType.random && creature.movement.has(MovementFlags.walkMode));

    creature.tick(world, 0);
    assert(world.sent == [Opcode.SMSG_MONSTER_MOVE], "the first walk starts at once");
    assert(creature.movement.has(MovementFlags.splineEnabled) && creature.movement.has(MovementFlags.forward));
    const end = creature.spline.finalDestination;
    assert((end.x - 50) ^^ 2 + (end.y - 50) ^^ 2 <= 100.01f && end.z == 3, "within 10 yards, on the ground");
    assert(creature.appearance(0).blockCount == 1);

    // Following the walk: the position moves on, and is the destination at the end.
    const duration = creature.spline.duration;
    creature.tick(world, duration / 2);
    assert(creature.position != Position(50, 50, 5, 0) && !creature.spline.finalized);
    creature.tick(world, duration);
    assert(creature.spline.finalized && !creature.movement.has(MovementFlags.splineEnabled));
    assert(near(creature.position.x, end.x) && near(creature.position.y, end.y) && creature.position.z == 3);

    // Then up to two more walks, each as the last ends, and a wait of at least 3 seconds.
    world.sent = null;
    foreach (_; 0 .. 2)
    {
        creature.tick(world, 1);
        if (creature.spline.finalized)
            break;
        creature.tick(world, creature.spline.duration);
    }
    world.sent = null;
    creature.tick(world, 2900);
    assert(world.sent.length == 0);
}

/// Waypoints: several points in one walk, waits and facings, round and round.
unittest
{
    auto world = new TestWorld;
    auto spawn = CreatureSpawn(2, 101, 0, 0, 0, 0, 0);
    spawn.movementType = MotionType.waypoint;
    auto creature = testCreature(spawn);
    auto store = new WaypointStore;
    store.addSpawnNode(2, WaypointNode(3, 0, 10, 0));
    store.addSpawnNode(2, WaypointNode(1, 10, 0, 0));
    store.addSpawnNode(2, WaypointNode(2, 10, 10, 0, 1.0f, 2000, 77));
    store.addEntryNode(102, 0, WaypointNode(0, 1, 1, 1));
    store.finish();
    assert(store.length == 1, "a path with a point 0 is dropped");
    assert(store.defaultPath(101, 2).length == 3 && store.defaultPath(101, 3) is null);
    creature.generator = selectMovement(creature, store);
    assert(creature.generator.type == MotionType.waypoint);

    // Points 1 and 2 in one walk (4 s to point 1 is under 6 s), facing as point 2 says.
    creature.tick(world, 0);
    assert(world.sent == [Opcode.SMSG_MONSTER_MOVE]);
    assert(creature.spline.path.length == 4 && creature.spline.finalDestination == Vector3(10, 10, 0));
    assert(creature.spline.flags & SplineFlags.finalAngle);

    run(creature, world, creature.spline.duration);
    assert(creature.spline.finalized && creature.position == Position(10, 10, 0, 1.0f), "there, facing");
    assert(world.scripts == [77], "point 2's script, once there");
    world.sent = null;
    run(creature, world, 1000);
    assert(world.sent.length == 0, "waiting two seconds");
    run(creature, world, 1000);
    assert(world.sent == [Opcode.SMSG_MONSTER_MOVE]);
    // On to point 3 and round to point 1: 10 + 14.1 yards, 9.7 s, so sent again 1.5 s before its end.
    assert(creature.spline.finalDestination == Vector3(10, 0, 0) && creature.spline.path.length == 4);
    assert(!(creature.spline.flags & SplineFlags.finalAngle));
    world.sent = null;
    assert(creature.spline.duration == 9657);
    run(creature, world, 8100);
    assert(world.sent.length == 0);
    run(creature, world, 200); // 8.16 s, and the tick that sees it
    assert(world.sent == [Opcode.SMSG_MONSTER_MOVE], "the next walk starts before this one ends");
    assert(creature.spline.finalDestination == Vector3(10, 10, 0));

    // A spawn without a path stands.
    spawn.guid = 3;
    auto lost = testCreature(spawn);
    assert(selectMovement(lost, store).type == MotionType.idle);
}

/// A circular path with duplicate points completes the tick with a bounded spline.
unittest
{
    auto world = new TestWorld;
    auto spawn = CreatureSpawn(9, 101, 0, 0, 0, 0, 0);
    spawn.movementType = MotionType.waypoint;
    auto creature = testCreature(spawn);
    auto store = new WaypointStore;
    store.addSpawnNode(9, WaypointNode(1, 0, 0, 0));
    store.addSpawnNode(9, WaypointNode(2, 0, 0, 0));
    store.finish();
    creature.generator = selectMovement(creature, store);
    creature.tick(world, 1);
    assert(creature.generator.type == MotionType.waypoint);
    assert(creature.spline.path.length <= 4);
}

/// Back and forth: the points in order, then back.
unittest
{
    auto path = [WaypointNode(1, 0, 0, 0), WaypointNode(2, 5, 0, 0), WaypointNode(3, 10, 0, 0)];
    auto linear = new WaypointMovement(path, linear: true);
    size_t[] visited;
    foreach (_; 0 .. 6)
    {
        linear.switchToNextNode();
        visited ~= linear.current;
    }
    assert(visited == [1, 2, 1, 0, 1, 2]);
    size_t node = 2;
    assert(!linear.nodeAfter(node, false) && linear.nodeAfter(node, true) && node == 1);

    auto lone = new WaypointMovement(path[0 .. 1], linear: false);
    assert(lone.path[0].delay == 5000, "a lone point without a wait waits five seconds");
}

/// Wounded: full pace down to 30% of its health, then slower, to half at none; `NO_WOUNDED_SLOWDOWN` keeps its pace.
unittest
{
    auto world = new TestWorld;
    auto creature = testCreature(CreatureSpawn(4, 103, 0, 0, 0, 0, 0));
    const max = creature.values.maxHealth;
    assert(woundedSlowdown(creature) == 1);
    creature.values.setHealth(max * 3 / 10 + 1);
    assert(woundedSlowdown(creature) == 1, "above 30%");
    creature.values.setHealth(max / 10);
    const slowed = woundedSlowdown(creature), percent = 100.0f * (max / 10) / max;
    assert(near(slowed, 0.5f + percent / 60) && slowed < 0.7f);
    const duration = launch(creature, world, [Vector3(), Vector3(25, 0, 0)], No.walk, float.nan, No.generatePath,
        float.nan, slowed);
    assert(duration > 3572 / slowed - 2 && duration < 3572 / slowed + 2, "its run slowed");
    auto sturdy = new CreatureTemplate;
    *sturdy = *creature.template_;
    sturdy.staticFlags2 = 0x40;
    creature.template_ = sturdy;
    assert(woundedSlowdown(creature) == 1, "NO_WOUNDED_SLOWDOWN");
}

/// Stopping: where the walk got to, told to the clients.
unittest
{
    auto world = new TestWorld;
    auto creature = testCreature(CreatureSpawn(4, 103, 0, 0, 0, 0, 0));
    assert(launch(creature, world, [Vector3(), Vector3(25, 0, 0)], No.walk) == 3572, "running at 7 yards a second");
    assert(!creature.movement.has(MovementFlags.walkMode));
    creature.tick(world, 1000);
    interruptMoving(creature, world);
    assert(creature.spline.finalized && near(creature.position.x, 7.0f));
    assert(world.sent == [Opcode.SMSG_MONSTER_MOVE, Opcode.SMSG_MONSTER_MOVE] && world.bodies[1][$ - 1] == 1);
    stopMoving(creature, world);
    assert(world.sent.length == 2, "already stopped");
}

/// Migration: a creature's state, saved and loaded into one made anew, goes on exactly the same.
unittest
{
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.protocol.updatefields;

    auto spawn = CreatureSpawn(5, 104, 0, 0, 0, 0, 0);
    spawn.movementType = MotionType.waypoint;
    auto store = new WaypointStore;
    store.addSpawnNode(5, WaypointNode(1, 20, 0, 0));
    store.addSpawnNode(5, WaypointNode(2, 20, 20, 0, 1.0f, 3000));
    store.addSpawnNode(5, WaypointNode(3, 0, 20, 0));
    store.addEntryNode(spawn.entry, 2, WaypointNode(1, 10, 0, 0));
    store.addEntryNode(spawn.entry, 2, WaypointNode(2, 10, 10, 0, 1.0f, 2500));
    store.addPathNode(29, WaypointNode(1, 15, 0, 0));
    store.addPathNode(29, WaypointNode(2, 15, 15, 0, 1.0f, 2000));
    store.finish();

    foreach (uint pathId; [0, 2, 29])
    {
        const fromTable = pathId == 29;
        auto original = testCreature(spawn);
        original.generator = new WaypointMovement(store.pathFor(spawn.entry, spawn.guid, pathId, fromTable),
            fromTable, pathId, fromTable);
        auto worldA = new TestWorld;
        run(original, worldA, 5000);
        original.values.setHealth(17u);
        original.values.clearChanges();

        ByteWriter w;
        original.saveState(w, 0);
        auto copy = testCreature(spawn);
        copy.generator = selectMovement(copy, store);
        auto r = ByteReader(w.data);
        copy.loadState(r, 0, null, store);
        assert(r.empty);
        assert(copy.generator.type == original.generator.type);
        assert(copy.position == original.position && copy.values[UNIT_FIELD_HEALTH] == 17);
        assert(copy.spline.path == original.spline.path && copy.spline.timePassed == original.spline.timePassed);

        // Both follow the same route even when the receiving node started with a different route.
        auto worldB = new TestWorld;
        worldA.sent = null;
        foreach (_; 0 .. 300)
        {
            original.tick(worldA, 100);
            copy.tick(worldB, 100);
            assert(copy.position == original.position);
        }
        assert(worldA.sent == worldB.sent && worldA.sent.length > 0);
    }
}

// With movement maps, a walk somewhere follows the way round what is in it: its corners, in order.
unittest
{
    auto world = new TestWorld;
    auto creature = testCreature(CreatureSpawn(1, 100, 0, 0, 0, 0, 0));
    Vector3 corner = Vector3(5, 8, 0);
    world.paths = (Vector3 from, Vector3 to) => [from, corner, to];
    launch(creature, world, [Vector3(0, 0, 0), Vector3(10, 0, 0)], Yes.walk, float.nan, Yes.generatePath);
    assert(creature.spline.path[0 .. 3] == [Vector3(0, 0, 0), corner, Vector3(10, 0, 0)], "round the corner");

    // Without a way (no movement maps there, or an end off them), straight; and only when asked.
    world.paths = (Vector3 from, Vector3 to) => cast(Vector3[]) null;
    launch(creature, world, [Vector3(0, 0, 0), Vector3(10, 0, 0)], Yes.walk, float.nan, Yes.generatePath);
    assert(creature.spline.path.length == 3, "straight: the end, repeated");
    world.paths = (Vector3 from, Vector3 to) => [from, corner, to];
    launch(creature, world, [Vector3(0, 0, 0), Vector3(10, 0, 0)], Yes.walk);
    assert(creature.spline.path.length == 3, "a waypoint's walk is as drawn");
}

/// A slowed creature walks slower; rooted, it stops and cannot set off; freed, it walks again at its speed.
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.spells : SpellInfo;

    auto world = new TestWorld;
    auto creature = testCreature(CreatureSpawn(1, 100, 0, 50, 50, 0, 0));
    creature.tick(world, 0);
    const walk = creature.speeds[MoveType.walk];
    static SpellInfo slow, root;
    slow.id = 1;
    slow.effect[0] = SpellEffect.applyAura;
    slow.casting.applyAuraName[0] = AuraType.modDecreaseSpeed;
    root.id = 2;
    root.effect[0] = SpellEffect.applyAura;
    root.casting.applyAuraName[0] = AuraType.modRoot;
    bool isNew;
    auto slowAura = creature.auras.apply(makeAura(&slow, 1, 1, -1, No.positive, [-50, 0, 0]), creature.values, isNew);
    world.sent = null;
    creature.tick(world, 1);
    assert(near(creature.speeds[MoveType.walk], walk / 2) && world.sent.canFind(Opcode.SMSG_SPLINE_SET_WALK_SPEED));

    launch(creature, world, [Vector3(0, 0, 0), Vector3(60, 50, 0)], Yes.walk);
    assert(!creature.spline.finalized);
    auto rootAura = creature.auras.apply(makeAura(&root, 1, 1, -1, No.positive, [0, 0, 0]), creature.values, isNew);
    world.sent = null;
    creature.tick(world, 1);
    assert(creature.spline.finalized && world.sent.canFind(Opcode.SMSG_SPLINE_MOVE_ROOT), "stopped where it was");
    assert(launch(creature, world, [Vector3(0, 0, 0), Vector3(60, 50, 0)], Yes.walk) == 0 && creature.spline.finalized);

    creature.auras.remove(rootAura, creature.values);
    creature.auras.remove(slowAura, creature.values);
    world.sent = null;
    creature.tick(world, 1);
    assert(world.sent.canFind(Opcode.SMSG_SPLINE_MOVE_UNROOT) && near(creature.speeds[MoveType.walk], walk));
    assert(launch(creature, world, [Vector3(0, 0, 0), Vector3(60, 50, 0)], Yes.walk) > 0, "free again");
}

/// Path-type birds launch flying splines. Water-only creatures keep the swimming path.
unittest
{
    auto world = new TestWorld;
    auto spawn = CreatureSpawn(1, 100, 0, 50, 50, 25, 0);
    spawn.movementType = MotionType.path;
    auto bird = testCreature(spawn, 0, 4);
    auto shark = testCreature(spawn, 0, 2);
    assert(bird.flyingMovement && !shark.flyingMovement && shark.waterOnly);
    launch(bird, world, [Vector3.init, Vector3(60, 50, 40)], Yes.walk);
    assert(bird.spline.flags & SplineFlags.flying);
    launch(shark, world, [Vector3.init, Vector3(60, 50, 20)], Yes.walk);
    assert(!(shark.spline.flags & SplineFlags.flying));
}

/// An active Water Walking aura routes at the surface, then a non-swimmer falls to the floor when it expires.
unittest
{
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.spells : SpellInfo;

    auto world = new TestWorld;
    world.surface = 10;
    world.ground = 0;
    auto creature = testCreature(CreatureSpawn(1, 100, 0, 50, 50, 10, 0));
    static SpellInfo walk;
    walk.id = 4;
    walk.effect[0] = SpellEffect.applyAura;
    walk.casting.applyAuraName[0] = AuraType.waterWalk;
    bool isNew;
    auto aura = creature.auras.apply(makeAura(&walk, 1, 1, -1, Yes.positive, [0, 0, 0]), creature.values, isNew);
    creature.tick(world, 1);
    assert(launch(creature, world, [Vector3.init, Vector3(55, 50, 0)], Yes.walk, float.nan, Yes.generatePath) > 0);
    assert(creature.spline.finalDestination == Vector3(55, 50, 10));
    creature.tick(world, 5000);
    creature.auras.remove(aura, creature.values);
    creature.tick(world, 500);
    assert(creature.spline.flags & SplineFlags.falling);
    assert(creature.position.z > 7 && creature.position.z < 8);
    creature.tick(world, 3000);
    assert(creature.spline.finalized && creature.position.z == 0);
}

/// Falling is accelerated, capped by Slow Fall, and reconstructs at the same point on another worker.
unittest
{
    const points = [Vector3(7, 8, 80), Vector3(7, 8, 10)];
    auto normal = MoveSpline(points, SplineFlags.falling, 60.148003f, 1);
    auto slow = MoveSpline(points, SplineFlags.falling, 7, 2);
    normal.update(2000);
    slow.update(2000);
    assert(slow.duration > normal.duration);
    assert(near(normal.position.z, 41.4178f) && slow.position.z > 66);
    ByteWriter packet;
    slow.writeExact(packet);
    auto reader = ByteReader(packet.data);
    auto moved = MoveSpline.readExact(reader);
    assert(moved.position == slow.position && moved.duration == slow.duration);
    moved.update(20_000);
    assert(moved.finalized && moved.position.z == 10);
}

/// Server-driven aura modes are included in movement creates and sent as packed-GUID spline orders.
unittest
{
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.spells : SpellInfo;

    auto world = new TestWorld;
    auto creature = testCreature(CreatureSpawn(1, 100, 0, 50, 50, 0, 0));
    static SpellInfo modes;
    modes.id = 3;
    modes.effect[] = SpellEffect.applyAura;
    modes.casting.applyAuraName[] = [AuraType.hover, AuraType.waterWalk, AuraType.featherFall];
    bool isNew;
    auto aura = creature.auras.apply(makeAura(&modes, 1, 1, -1, Yes.positive, [0, 0, 0]), creature.values, isNew);
    creature.refreshAuraMovement(world);
    assert(creature.movement.has(MovementFlags.hover) && creature.movement.has(MovementFlags.waterWalking)
        && creature.movement.has(MovementFlags.safeFall));
    assert(world.sent == [Opcode.SMSG_SPLINE_MOVE_WATER_WALK, Opcode.SMSG_SPLINE_MOVE_FEATHER_FALL,
        Opcode.SMSG_SPLINE_MOVE_SET_HOVER]);
    creature.auras.remove(aura, creature.values);
    creature.refreshAuraMovement(world);
    assert(!(creature.movement.flags & (MovementFlags.waterWalking | MovementFlags.safeFall | MovementFlags.hover)));
    assert(world.sent[3 .. $] == [Opcode.SMSG_SPLINE_MOVE_LAND_WALK, Opcode.SMSG_SPLINE_MOVE_NORMAL_FALL,
        Opcode.SMSG_SPLINE_MOVE_UNSET_HOVER]);
}

// A script's path by id: the entry's, or `waypoint_path`'s; 0 the spawn's own.
unittest
{
    auto store = new WaypointStore;
    store.addSpawnNode(5, WaypointNode(1, 1, 1, 1));
    store.addEntryNode(100, 0, WaypointNode(1, 2, 2, 2));
    store.addEntryNode(100, 3, WaypointNode(1, 3, 3, 3));
    store.addPathNode(3, WaypointNode(1, 4, 4, 4));
    store.finish();
    assert(store.pathFor(100, 5, 0, false)[0].x == 1 && store.pathFor(100, 6, 0, false)[0].x == 2);
    assert(store.pathFor(100, 5, 3, false)[0].x == 3 && store.pathFor(100, 5, 3, true)[0].x == 4);
    assert(store.pathFor(100, 5, 9, false) is null);
}
