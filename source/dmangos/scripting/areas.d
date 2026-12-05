/**
 * Areas a script watches (docs/SCRIPTING.md, "Watched areas"): a sphere (or an upright cylinder) around the
 * creature or at a fixed place, and a field `Watched!table` that looks at it twice a second and raises
 * `Arrived!"label"` when a living player comes into it and `Departed!"label"` when one leaves it (going out, dying,
 * leaving the map). Creature scripts and dungeon scripts may both watch:
 *
 * ---
 * static immutable Area[] areas = [around("greeting", 45, once: true, outOfCombat: true)];
 * Watched!areas watched;
 * void on(ref CreatureContext me, Arrived!"greeting" e) { me.sayText(17724); }
 * ---
 *
 * `once`: after its first arrival it watches no more. `outOfCombat`: a creature watches it only out of a fight.
 * The radius is a tunable number, `<script name>.<label>.radius`.
 */
module dmangos.scripting.areas;

import dmangos.scripting.api : CreatureContext, EntityRef, Location;
import dmangos.scripting.tunables : TunableField;

/// A watched area.
struct Area
{
    string label;      /// its name in events, tunable keys and `.debug script`
    Location center;   /// where it is (not for `aroundSelf`)
    float radius = 0;  /// yards
    float height = 0;  /// 0: a sphere; else an upright cylinder reaching this far above and below its center
    bool aroundSelf;   /// it moves with the creature
    bool once;         /// after its first arrival it is watched no more
    bool outOfCombat;  /// a creature watches it only out of a fight
}

/// An area around the creature itself.
Area around(string label, float radius, bool once = false, bool outOfCombat = false) pure nothrow @safe
{
    return Area(label, Location.init, radius, 0, true, once, outOfCombat);
}

/// An area at a fixed place.
Area areaAt(string label, Location center, float radius, float height = 0, bool once = false) pure nothrow @safe
{
    return Area(label, center, radius, height, false, once, false);
}

/// Raised on a script when a living player comes into its area `label`.
struct Arrived(string label)
{
    enum isAreaEvent = true;
    EntityRef unit;
}

/// Raised on a script when a player who was in its area `label` is no longer (gone out, dead, or off the map).
struct Departed(string label)
{
    enum isAreaEvent = true;
    EntityRef unit;
}

/// How often the areas are looked at.
enum uint watchEveryMs = 500;

/// The most players an area keeps count of.
enum size_t watchMost = 40;

/// The areas of a script (`table`) and who is in each: plain data.
struct Watched(alias table)
{
    static assert(is(typeof(table[0]) : const(Area)), "Watched takes a table of Area");
    alias areaTable = table; /// (its table, for the registry)

    private ulong[][table.length] inside;
    private bool[table.length] done;
    private int sinceMs;

    /// Whether it is watching any.
    @property bool busy() const
    {
        foreach (d; done)
            if (!d)
                return true;
        return false;
    }

    /// For `.debug script`.
    string toString() const
    {
        import std.format : format;

        string text;
        static foreach (i; 0 .. table.length)
            text ~= format!"%s%s: %s"(i ? ", " : "", table[i].label,
                done[i] ? "done" : format!"%s inside"(inside[i].length));
        return text;
    }

    /// Who is in area `i` now (at most `watchMost`).
    bool isInside(size_t i, EntityRef who) const
    {
        foreach (g; inside[i])
            if (g == who.guid)
                return true;
        return false;
    }

    /// `ms` pass for script `s`, named `name`, with context `c` (a creature's or a dungeon's).
    void run(S, Ctx)(ref S s, ref Ctx c, int ms, string name)
    {
        sinceMs += ms;
        if (sinceMs < watchEveryMs)
            return;
        sinceMs = 0;
        static foreach (i; 0 .. table.length)
        {{
            enum a = table[i];
            static assert(!a.aroundSelf || is(Ctx == CreatureContext), "only a creature watches an area around itself");
            if (!done[i])
            {
                bool watching = true;
                static if (a.outOfCombat && is(Ctx == CreatureContext))
                    watching = !c.inCombat;
                EntityRef[watchMost] found;
                const n = watching ? playersIn(c, a, radiusOf(name, a), found[]) : 0;
                foreach (who; found[0 .. n])
                    if (!isInside(i, who))
                    {
                        s.on(c, Arrived!(a.label)(who));
                        if (a.once)
                        {
                            done[i] = true;
                            inside[i] = null;
                            break;
                        }
                    }
                if (!done[i])
                {
                    foreach (g; inside[i])
                    {
                        bool still;
                        foreach (who; found[0 .. n])
                            still |= who.guid == g;
                        static if (__traits(compiles, s.on(c, Departed!(a.label)(EntityRef(g)))))
                            if (!still)
                                s.on(c, Departed!(a.label)(EntityRef(g)));
                    }
                    ulong[] now;
                    foreach (who; found[0 .. n])
                        now ~= who.guid;
                    inside[i] = now;
                }
            }
        }}
    }

    /// The living players in area `a` of radius `radius`, as many as `into` holds; how many.
    private static size_t playersIn(Ctx)(ref Ctx c, Area a, float radius, EntityRef[] into)
    {
        EntityRef[watchMost] near;
        size_t n;
        static if (is(Ctx == CreatureContext))
        {
            const self = c.location;
            const center = a.aroundSelf ? self : a.center;
            const reach = a.aroundSelf ? radius : radius + distance(self, center) + a.height;
            n = c.playersNear(reach, near[]);
        }
        else
        {
            const center = a.center;
            n = c.players(near[]);
        }
        size_t kept;
        foreach (who; near[0 .. n])
        {
            Location where;
            static if (!is(Ctx == CreatureContext))
                if (!c.alive(who))
                    continue;
            if (!c.locationOf(who, where) || !within(where, center, radius, a.height))
                continue;
            if (kept < into.length)
                into[kept++] = who;
        }
        return kept;
    }

    private static float radiusOf(string name, Area a)
    {
        return tunedFloat(name ~ "." ~ a.label ~ ".radius", a.radius);
    }
}

/// Whether `p` is in the sphere (`height` 0) or upright cylinder of `radius` at `center`.
bool within(Location p, Location center, float radius, float height) pure nothrow @nogc @safe
{
    const dx = p.x - center.x, dy = p.y - center.y, dz = p.z - center.z;
    if (height == 0)
        return dx * dx + dy * dy + dz * dz <= radius * radius;
    return dx * dx + dy * dy <= radius * radius && (dz < 0 ? -dz : dz) <= height;
}

private float distance(Location a, Location b) pure nothrow @nogc @safe
{
    import std.math : sqrt;

    return sqrt(a.distanceSq(b));
}

/// The tunable `key` as a number of yards, else `given`.
float tunedFloat(string key, float given)
{
    import dmangos.scripting.tunables : tunableText;
    import std.conv : to;

    string text;
    if (!tunableText(key, text))
        return given;
    try
        return text.to!float;
    catch (Exception)
        return given;
}

/// The tunable numbers of the areas of `table`, of the script named `name`.
TunableField[] areaTunables(alias table)(string name)
{
    import std.conv : to;

    TunableField[] fields;
    static foreach (a; table)
        fields ~= TunableField(name ~ "." ~ a.label ~ ".radius", "float", a.radius.to!string, "", &parsesFloat);
    return fields;
}

private bool parsesFloat(string text) @safe
{
    import std.conv : to;

    try
    {
        const f = text.to!float;
        return f >= 0;
    }
    catch (Exception)
        return false;
}

unittest
{
    const c = Location(10, 10, 0);
    assert(within(Location(13, 14, 0), c, 5, 0) && !within(Location(13, 14, 1), c, 5, 0));
    assert(within(Location(13, 14, 3), c, 5, 3) && !within(Location(13, 14, 4), c, 5, 3));
    static immutable Area[] areas = [around("greeting", 45, once: true)];
    static assert(areas[0].aroundSelf && areas[0].once && !areas[0].outOfCombat);
}
