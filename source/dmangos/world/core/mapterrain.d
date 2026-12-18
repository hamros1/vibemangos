/**
 * A map's terrain, paths and water (`dmangos.world.core.water`): ground heights, paths, docks, swimming and
 * the shore.
 * Mixed into `Map` (`dmangos.world.core.map`), whose imports it uses.
 */
module dmangos.world.core.mapterrain;

mixin template MapTerrain()
{
    // -----------------------------------------------------------------------
    // Terrain, paths and water (`dmangos.world.core.water`)
    // -----------------------------------------------------------------------

    /// The terrain with its buildings, or null (the GM commands' collision queries).
    @property Terrain collision()
    {
        return terrain;
    }

    /// See `MotionWorld.groundHeight`.
    float groundHeight(float x, float y, float z, Flag!"swim" swim)
    {
        version (unittest)
            if (testGroundHeight !is null)
                return testGroundHeight(x, y, z);
        const floor = terrain is null ? invalidHeightValue
            : terrain.heightStatic(x, y, z, useVmaps: true, swim ? defaultWaterSearch : defaultHeightSearch);
        if (swim || objectCollision is null)
            return floor;
        const deck = objectCollision.platformFloor(Vector3(x, y, z));
        return deck.isFinite && (floor <= invalidHeightValue || abs(deck - z) < abs(floor - z)) ? deck : floor;
    }

    version (unittest)
    {
        /// Movement maps for a test: the way between two points.
        Vector3[] delegate(Vector3 from, Vector3 to) testPaths;
        float delegate(float x, float y, float z) testGroundHeight;
        bool delegate(Vector3 point, float tolerance) testStaticGround;
    }

    /// See `MotionWorld.pathBetween`.
    Vector3[] pathBetween(Vector3 from, Vector3 to)
    {
        version (unittest)
            if (testPaths !is null)
                return testPaths(from, to);
        if (terrain is null)
            return null;
        return terrain.pathBetween(from, to);
    }

    /// A short, grounded walk for a player whose movement the server controls.
    package(dmangos.world) Vector3[] controlledGroundPath(Vector3 from, Vector3 to)
    {
        import std.algorithm.comparison : min;

        const distance = sqrt((to.x - from.x) ^^ 2 + (to.y - from.y) ^^ 2);
        if (!distance.isFinite || distance < 0.01f)
            return null;
        auto route = pathBetween(from, to);
        if (route.length < 2)
            route = [from, to];
        Vector3[] path = [from];
        enum float spacing = 0.75f, maxHeightChange = 1.25f;
        float left = min(distance, 10.0f);
        foreach (corner; route[1 .. $])
        {
            const start = path[$ - 1];
            const length = sqrt((corner.x - start.x) ^^ 2 + (corner.y - start.y) ^^ 2);
            if (!length.isFinite)
                break;
            if (length < 0.01f)
                continue;
            const span = min(left, length);
            const steps = cast(uint) ceil(span / spacing);
            foreach (step; 1 .. steps + 1)
            {
                const along = (span * step / steps) / length;
                const last = path[$ - 1];
                auto next = Vector3(start.x + (corner.x - start.x) * along,
                    start.y + (corner.y - start.y) * along, last.z);
                if (terrain !is null)
                {
                    next.z = groundHeight(next.x, next.y, last.z, No.swim);
                    if (!(next.z > invalidHeightValue && abs(next.z - last.z) <= maxHeightChange))
                        return path;
                }
                // Check the current collision as well as the baked movement map, including closed doors.
                if (!lineOfSightBetween(Position(last.x, last.y, last.z + 0.75f),
                        Position(next.x, next.y, next.z + 0.75f)))
                    return path;
                path ~= next;
            }
            left -= span;
            if (left <= 0)
                break;
        }
        return path;
    }

    private bool hasStaticGround(Vector3 p, float step)
    {
        version (unittest)
            if (testStaticGround !is null)
                return testStaticGround(p, step);
        return terrain !is null && abs(terrain.heightStatic(p.x, p.y, p.z + step, useVmaps: true, step * 2) - p.z) <= step;
    }

    /// See `MotionWorld.pathAtDock`. The points outside the platform need a nearby static floor.
    DockRoute pathAtDock(Vector3 from, Vector3 to, float speed, out Vector3[] route)
    {
        if (objectCollision is null)
            return DockRoute.unrelated;
        bool ground(Vector3 p) { return hasStaticGround(p, 0.4f); }
        bool clear(Vector3 a, Vector3 b)
        {
            return lineOfSightBetween(Position(a.x, a.y, a.z + 1.0f), Position(b.x, b.y, b.z + 1.0f));
        }
        bool connects(Vector3 a, Vector3 b)
        {
            const delta = b - a;
            if (!(delta.magnitude <= 1.25f) || !clear(a, b))
                return false;
            // A movement-map endpoint can sit slightly above the extracted floor after rasterization.
            foreach (i; 0 .. 6)
                if (!hasStaticGround(a + delta * (i / 5.0f), 0.75f))
                    return false;
            return true;
        }
        Vector3[] navigate(Vector3 a, Vector3 b)
        {
            auto path = terrain is null ? null : terrain.groundPath(a, b);
            version (unittest)
                if (testPaths !is null)
                    path = testPaths(a, b);
            if (!path.length || !connects(a, path[0]) || !connects(path[$ - 1], b))
                return null;
            if (path[0] != a)
                path = [a] ~ path;
            if (path[$ - 1] != b)
                path ~= b;
            return path;
        }
        return objectCollision.dockRoute(from, to, speed, &ground, &clear, &navigate, route);
    }

    /// See `MotionWorld.swimmableAt`.
    bool swimmableAt(Vector3 at, float minimumDepth)
    {
        return waters.swimmableAt(at, minimumDepth);
    }

    /// The zone at `p` by the terrain (0 without one: a test's map).
    uint zoneAt(Position p) => terrain is null ? 0 : terrain.zoneAndArea(p.x, p.y, p.z)[0];
    /// Whether its creatures go home once fighting out of the zone their fight began in (`MapSettings.leashByZone`).
    bool leashByZone() const pure nothrow @nogc @safe => settings.leashByZone;

    /// See `MotionWorld.swimmingTarget`.
    bool swimmingTarget(Vector3 at, float minimumDepth, out Vector3 submerged)
    {
        return waters.swimmingTarget(at, minimumDepth, submerged);
    }

    /// See `MotionWorld.pathInWater`.
    bool pathInWater(Vector3 from, Vector3 to, float minimumDepth, out Vector3[] route)
    {
        return waters.pathInWater(from, to, minimumDepth, route);
    }

    /// Plan on the floor, and cut the route at the first change of movement medium.
    Vector3[] pathToShore(Vector3 from, Vector3 to, float minimumDepth, bool swimming)
    {
        return waters.pathToShore(from, to, minimumDepth, swimming);
    }

    float waterSurface(Vector3 at)
    {
        return waters.waterSurface(at);
    }

    bool pathOnWater(Vector3 from, Vector3 to, out Vector3[] route)
    {
        return waters.pathOnWater(from, to, route);
    }

    /// See `MotionWorld.waterOrGroundLevel`.
    float waterOrGroundLevel(float x, float y, float z, float groundZ, float minWaterDeep)
    {
        return waters.waterOrGroundLevel(x, y, z, groundZ, minWaterDeep);
    }
}
