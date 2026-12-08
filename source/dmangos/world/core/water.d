/**
 * A map's water (`MapWater`, a part of `dmangos.world.core.map.Map`): where a creature can swim, the paths through
 * water and on its surface, the way to the shore, and the level a swimmer keeps. `Map` answers `MotionWorld`'s
 * questions about water from here.
 */
module dmangos.world.core.water;

import std.math : abs, ceil, isFinite, sqrt;
import std.typecons : No, Yes;

import dmangos.vmap.math : Vector3;
import dmangos.world.core.map : Map;
import dmangos.world.core.terrain : invalidHeightValue, LiquidData, LiquidStatus, Terrain;
import dmangos.world.objects.movement : Position;

/// See the module documentation.
final class MapWater
{
    private Map map;

    ///
    this(Map map)
    {
        this.map = map;
    }

    // The map's terrain (none in a test's map).
    private @property Terrain terrain()
    {
        return map.collision;
    }

package(dmangos.world):
    /// See `MotionWorld.swimmableAt`.
    bool swimmableAt(Vector3 at, float minimumDepth)
    {
        LiquidData water;
        return terrain !is null && terrain.swimmingVolume(at, minimumDepth, water);
    }

    /// See `MotionWorld.swimmingTarget`.
    bool swimmingTarget(Vector3 at, float minimumDepth, out Vector3 submerged)
    {
        import std.algorithm.comparison : min;

        if (terrain is null || !at.x.isFinite || !at.y.isFinite || !at.z.isFinite)
            return false;
        LiquidData water;
        enum clearance = 0.1f;
        if (terrain.liquidStatus(at.x, at.y, at.z, 0, water) == LiquidStatus.noWater
            || water.level - water.depthLevel <= minimumDepth || water.level - water.depthLevel <= clearance
            || at.z < water.depthLevel || at.z > water.level + minimumDepth)
            return false;
        submerged = Vector3(at.x, at.y, min(at.z, water.level - clearance));
        return true;
    }

    /// See `MotionWorld.pathInWater`.
    bool pathInWater(Vector3 from, Vector3 to, float minimumDepth, out Vector3[] route)
    {
        import std.algorithm.comparison : clamp, min;

        LiquidData start, end;
        if (terrain is null || !terrain.swimmingVolume(from, minimumDepth, start)
            || !terrain.swimmingVolume(to, minimumDepth, end))
            return false;

        bool clear(Vector3 a, Vector3 b)
        {
            // Sample more closely than the terrain's liquid squares (roughly 4 yards apart).
            // Bound the work for large movements. A path that cannot be checked is not used.
            enum maxSegment = 512.0f;
            const length = (a - b).magnitude;
            if (!length.isFinite || length > maxSegment)
                return false;
            const samples = cast(uint) ceil(length / 2);
            foreach (i; 1 .. samples)
                if (!swimmableAt(a + (b - a) * (cast(float) i / samples), minimumDepth))
                    return false;
            return map.lineOfSightBetween(Position(a.x, a.y, a.z), Position(b.x, b.y, b.z));
        }

        if (clear(from, to))
        {
            route = [from, to];
            return true;
        }

        // The movement map marks water on the floor. Lift its corners to swim at a
        // suitable depth, then check the resulting segments against current geometry.
        auto way = terrain.pathBetween(Vector3(from.x, from.y, start.depthLevel),
            Vector3(to.x, to.y, end.depthLevel), true);
        if (way.length < 3)
            return true;
        const depth = min(start.level - from.z, end.level - to.z);
        way[0] = from;
        way[$ - 1] = to;
        foreach (i; 1 .. way.length - 1)
        {
            const corner = way[i];
            LiquidData water;
            const status = terrain.liquidStatus(corner.x, corner.y, corner.z, 0, water);
            enum clearance = 0.1f;
            if (status == LiquidStatus.noWater || water.level - water.depthLevel <= minimumDepth
                || water.level - water.depthLevel <= 2 * clearance)
                return true;
            way[i].z = clamp(water.level - depth, water.depthLevel + clearance, water.level - clearance);
        }
        foreach (i; 1 .. way.length)
            if (!clear(way[i - 1], way[i]))
                return true;
        route = way;
        return true;
    }

    /// Plan on the floor, and cut the route at the first change of movement medium.
    Vector3[] pathToShore(Vector3 from, Vector3 to, float minimumDepth, bool swimming)
    {
        import std.algorithm.comparison : max;

        if (terrain is null)
            return null;
        auto floorFrom = from, floorTo = to;
        floorFrom.z = map.groundHeight(from.x, from.y, from.z, Yes.swim);
        floorTo.z = map.groundHeight(to.x, to.y, to.z, Yes.swim);
        if (!(floorFrom.z > invalidHeightValue && floorTo.z > invalidHeightValue))
            return null;
        auto route = terrain.pathBetween(floorFrom, floorTo, requireComplete: true);
        if (route.length < 2)
            return null;
        enum float clearance = 0.1f, maxDistance = 512.0f;
        bool inWater(Vector3 floor)
        {
            floor.z += clearance;
            return swimmableAt(floor, minimumDepth);
        }
        if (inWater(route[0]) != swimming)
            return null;
        float traveled = 0;
        foreach (i; 1 .. route.length)
        {
            const first = route[i - 1], last = route[i];
            const length = (last - first).magnitude;
            traveled += length;
            if (!isFinite(traveled) || traveled > maxDistance)
                return null;
            const steps = max(1u, cast(uint) ceil(length / 2));
            Vector3 same = first;
            foreach (step; 1 .. steps + 1)
            {
                auto at = first + (last - first) * (cast(float) step / steps);
                if (inWater(at) == swimming)
                {
                    same = at;
                    continue;
                }
                // Find the edge more closely. End just across it so the next spline can use the other speed.
                foreach (_; 0 .. 7)
                {
                    const middle = (same + at) * 0.5f;
                    if (inWater(middle) == swimming)
                        same = middle;
                    else
                        at = middle;
                }
                same.z += clearance;
                at.z += clearance;
                if (swimming)
                {
                    Vector3[] waterRoute;
                    if (!pathInWater(from, same, minimumDepth, waterRoute) || !waterRoute.length)
                        return null;
                    return waterRoute ~ at;
                }
                route.length = i;
                route[0] = from;
                route ~= at;
                foreach (j; 1 .. route.length)
                {
                    const a = route[j - 1], b = route[j];
                    if (!map.lineOfSightBetween(Position(a.x, a.y, a.z + clearance), Position(b.x, b.y, b.z + clearance)))
                        return null;
                }
                return route;
            }
        }
        return null;
    }

    float waterSurface(Vector3 at)
    {
        import dmangos.mapfile : mapLiquidTypeOcean, mapLiquidTypeWater;

        LiquidData liquid;
        if (terrain is null || terrain.liquidStatus(at.x, at.y, at.z,
                mapLiquidTypeWater | mapLiquidTypeOcean, liquid) == LiquidStatus.noWater)
            return invalidHeightValue;
        return liquid.level;
    }

    bool pathOnWater(Vector3 from, Vector3 to, out Vector3[] route)
    {
        import std.algorithm.comparison : max;

        enum float maxDistance = 200, clearance = 0.15f;
        const dx = to.x - from.x, dy = to.y - from.y;
        const distance = sqrt(dx * dx + dy * dy);
        if (terrain is null || !distance.isFinite || distance > maxDistance)
            return false;
        const steps = max(1u, cast(uint) ceil(distance / 2));
        const originalSurface = waterSurface(from);
        if (originalSurface > from.z + 1)
            return false; // still submerged
        bool onWater = originalSurface > invalidHeightValue;
        auto last = from;
        Vector3[] points = [last];
        foreach (step; 1 .. steps + 1)
        {
            const fraction = float(step) / steps;
            auto p = Vector3(from.x + dx * fraction, from.y + dy * fraction, last.z);
            const ground = map.groundHeight(p.x, p.y, last.z + 2, No.swim);
            const surface = waterSurface(p);
            const wet = surface > invalidHeightValue && surface >= ground;
            onWater |= wet;
            p.z = wet ? surface : ground;
            if (p.z <= invalidHeightValue || abs(p.z - last.z) > 3
                || !map.lineOfSightBetween(Position(last.x, last.y, last.z + clearance), Position(p.x, p.y, p.z + clearance)))
                return onWater || waterSurface(to) > invalidHeightValue;
            // Keep the sampled profile without sending every sample on a flat surface.
            if (p.z != last.z && points[$ - 1] != last)
                points ~= last;
            if (p.z != last.z || step == steps)
                points ~= p;
            last = p;
        }
        if (onWater)
            route = points;
        return onWater;
    }

    /// See `MotionWorld.waterOrGroundLevel`.
    float waterOrGroundLevel(float x, float y, float z, float groundZ, float minWaterDeep)
    {
        if (terrain is null || terrain.tile(x, y) is null)
            return invalidHeightValue;
        enum ubyte allLiquids = 0x0F; // every liquid type
        LiquidData liquid;
        if (terrain.liquidStatus(x, y, groundZ, allLiquids, liquid) == LiquidStatus.noWater)
            return groundZ;
        // Deep enough to swim: just under the surface; shallow: on the ground.
        return liquid.level - groundZ > minWaterDeep ? liquid.level - minWaterDeep : groundZ;
    }
}
