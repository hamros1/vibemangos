/**
 * Every Northrend dungeon, walked through on the real data as a party would: from its entrance on foot, along the
 * movement maps, to one boss after the other. A closed door stops it, what it meets fights it, and where no boss is left
 * to reach it speaks to whoever has something to say and uses what stands there. Each boss must fall and be recorded
 * (`DungeonEncounter.dbc`). What goes no further is a finding, and the walk helps itself past it.
 *
 * How each boss fights is for its own tests. Findings not in tools/harness/dungeon-walk-known.txt fail.
 * `DMANGOS_DUNGEON_WALK_REPORT` names a file that gets them all; `DMANGOS_DUNGEON_WALK_ONLY` (map ids, comma separated)
 * walks those alone; `DMANGOS_DUNGEON_WALK_LOG` tells each step.
 */
module dmangos.world.tests.wrathdungeonwalk;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import std.algorithm.searching : canFind, endsWith, startsWith;
import std.format : format;
import std.stdio : stderr;
import core.time : Duration;
import dmangos.scripting : msecs, seconds;
import dmangos.vmap.math : Vector3;
import dmangos.world.combat.unit : Blow, dealDamage;
import dmangos.world.creatures.creature : Creature, TempSpawnType;
import dmangos.world.objects.gameobject : GameObject, GameObjectType, goFlagLocked, goFlagNoInteract, goStateReady;
import dmangos.world.objects.movement : Position;
import dmangos.world.tests.realscriptkit_raids : classPaladin, Scene;
import dmangos.world.tests.realspelltests : haveRealData;

private enum uint gossipFlag = 1;

/// The same name, or the first word of it alone (Svala, Svala Sorrowgrave).
private bool sameName(string placed, string boss)
{
    import std.string : indexOf;

    const space = boss.indexOf(' ');
    return placed == boss || (space > 0 && placed == boss[0 .. space]);
}

/// A boss of the dungeon, by its `DungeonEncounter.dbc` row.
private struct Boss
{
    uint encounter, bit, entry; /// entry 0: credited by a script
    uint first;                 /// the placed kind it is first (itself, mostly)
    bool placed;
    Position at;
}

/// A kind and its place.
private struct Spot
{
    uint entry;
    Position at;
}

private enum Way
{
    there,
    door,  /// a closed one stands in it
    none,  /// no way on foot
}

private final class DungeonWalk
{
    Scene scene;
    uint mapId;
    Boss[] bosses;
    string[] findings;
    uint[ulong] tried;        /// who was spoken to, how often (Brann at his console again)
    uint[ulong] used;         /// what was used, how often
    Spot[] speakers;          /// where those who have something to say stand (not loaded till one comes near)
    Spot[] devices;           /// where objects with a script of their own stand (likewise)
    bool[size_t] devicesSeen;  /// those of `devices` gone to
    bool[size_t] visited;     /// ... and which of them were gone to
    string barrier;           /// what stopped the last way
    GameObject barringDoor;
    bool telling;

    this(uint mapId, Position at)
    {
        import std.algorithm.sorting : sort;
        import std.process : environment;

        this.mapId = mapId;
        telling = environment.get("DMANGOS_DUNGEON_WALK_LOG").length > 0;
        scene = new Scene(mapId, at, [classPaladin], 80, withTerrain: true);
        auto context = scene.w.context;
        foreach (ref row; context.clientData.dungeonEncounters.rows)
        {
            if (row.mapId != mapId || row.difficulty != 0)
                continue;
            auto boss = Boss(row.id, row.bit);
            if (const ofMap = mapId in context.worldData.encounterCreatureById)
                boss.entry = ofMap.get(row.id, 0);
            if (!boss.entry) // (credited by a spell: the creature of the encounter's name, if there is one)
                foreach (ref s; context.worldData.creatureSpawns)
                    if (s.map == mapId)
                        if (const kind = s.entry in context.worldData.creatureTemplates)
                            if (kind.name == encounterNames.get(row.id, null))
                                boss.entry = s.entry;
            // (one that comes as another first is found by its name: Ingvar the Plunderer, risen)
            const kind = boss.entry in context.worldData.creatureTemplates;
            foreach (ref s; context.worldData.creatureSpawns)
                if (boss.entry && s.map == mapId && !boss.placed
                    && (s.entry == boss.entry || (kind !is null && s.entry in context.worldData.creatureTemplates
                        && sameName(context.worldData.creatureTemplates[s.entry].name, kind.name))))
                {
                    boss.first = s.entry;
                    boss.placed = true;
                    boss.at = Position(s.x, s.y, s.z, s.orientation);
                }
            bosses ~= boss;
        }
        bosses.sort!((a, b) => a.bit < b.bit);
        foreach (ref s; context.worldData.creatureSpawns)
            if (s.map == mapId)
                if (const kind = s.entry in context.worldData.creatureTemplates)
                    if (kind.npcFlags & gossipFlag)
                        speakers ~= Spot(s.entry, Position(s.x, s.y, s.z));
        foreach (ref s; context.worldData.gameObjectSpawns)
            if (s.map == mapId && (s.entry in context.worldData.gameObjectScriptNames))
                devices ~= Spot(s.entry, Position(s.x, s.y, s.z));
        scene.run(1.seconds);
    }

    string nameOf(const ref Boss boss)
    {
        if (!boss.entry)
            return format!"encounter %s"(boss.encounter);
        const kind = boss.entry in scene.w.context.worldData.creatureTemplates;
        return format!"%s %s"(boss.entry, kind is null ? "?" : kind.name);
    }

    void tell(string what)
    {
        if (telling)
            stderr.writefln("[%s %7.1f s] %s", mapId, scene.elapsedMs / 1000.0, what);
    }

    bool recorded(const ref Boss boss)
    {
        return (scene.completedEncounters & (1u << boss.bit)) != 0;
    }

    void go()
    {
        foreach (round; 0 .. 40)
        {
            if (left.length == 0)
                return;
            if (visitBosses() || stirThings() || waitForEvent())
                continue;
            if (!helpOnself())
                break;
        }
        foreach (boss; left)
            findings ~= format!"%s is never recorded"(nameOf(boss));
    }

    /// The bosses not recorded yet.
    Boss[] left()
    {
        Boss[] still;
        foreach (boss; bosses)
            if (!recorded(boss) && (boss.encounter !in given))
                still ~= boss;
        return still;
    }

    enum float useRange = 10; /// how near an object one uses must be
    private bool[uint] given; /// given up, its finding noted
    private uint[uint] failed; /// how often no way led to it

    /// Goes to each boss there is a way to and fights it; whether one fell.
    private bool visitBosses()
    {
        bool any;
        foreach (boss; left)
        {
            auto creature = present(boss);
            if (creature is null && !boss.placed)
                continue;
            if (failed.get(boss.encounter, 0) >= 3)
                continue; // (left to `helpOnself`)
            const way = walkTo(creature is null ? boss.at : creature.position);
            if (way != Way.there)
            {
                ++failed[boss.encounter];
                tell(format!"to %s: %s"(nameOf(boss), barrier));
                continue;
            }
            creature = present(boss);
            if (creature is null)
                continue;
            if (fight(creature))
            {
                tell(nameOf(boss) ~ " fell");
                any = true;
                scene.run(15.seconds);
                fightAround();
                foreach (form; 0 .. 3) // (what rises after it)
                    if (!recorded(boss))
                        if (auto next = present(boss))
                        {
                            settle(30.seconds);
                            if (next.alive && fight(next))
                                scene.run(15.seconds);
                        }
                if (!recorded(boss))
                {
                    findings ~= format!"%s fell and is not recorded"(nameOf(boss));
                    given[boss.encounter] = true;
                }
            }
        }
        return any;
    }

    /// Speaks to the next who has something to say, or uses the next thing that can be used; whether there was one.
    private bool stirThings()
    {
        foreach (c; scene.map.creaturesNear(scene.hero.position, 100_000))
        {
            if (!c.alive || tried.get(c.guid, 0) >= 3 || !(c.npcValues.npcFlags & gossipFlag) || enemy(c))
                continue;
            if (walkTo(c.position) != Way.there)
                continue;
            ++tried[c.guid];
            tell(format!"speaks to %s %s"(c.spawn.entry, c.template_.name));
            scene.gossip(c, [0, 0, 0]);
            settle(60.seconds);
            return true;
        }
        foreach (k, ref spot; speakers) // (those not loaded yet: their place first)
        {
            if (k in visited)
                continue;
            visited[k] = true;
            if (walkTo(spot.at) != Way.there)
                continue;
            foreach (c; scene.map.creaturesNear(spot.at, 15))
                if (c.alive && c.spawn.entry == spot.entry && c.guid !in tried && !enemy(c))
                {
                    tried[c.guid] = 1;
                    tell(format!"speaks to %s %s"(c.spawn.entry, c.template_.name));
                    scene.gossip(c, [0, 0, 0]);
                    settle(60.seconds);
                    return true;
                }
        }
        foreach (k, ref spot; devices) // (their grids loaded, for the search below)
            if (k !in devicesSeen)
            {
                devicesSeen[k] = true;
                walkTo(spot.at);
                if (Scene.distance(scene.hero.position, spot.at) <= useRange)
                    break;
            }
        foreach (o; scene.map.objectsNear(scene.hero.position, 100_000))
        {
            auto thing = cast(GameObject) o;
            if (thing is null || used.get(thing.guid, 0) >= 3 || !(usable(thing) || scriptedDoor(thing)))
                continue;
            // (one in the rock: the way ends a few yards short of it)
            if (walkTo(thing.position) != Way.there)
            {
                if (Scene.distance(scene.hero.position, thing.position) > useRange)
                    continue;
                scene.placeHero(0, thing.position); // (up onto it, as a player would: the movement maps stop short)
                scene.run(400.msecs);
            }
            ++used[thing.guid]; // (some again: a harpoon launcher)
            tell(format!"uses %s %s"(thing.spawn.entry, thing.template_.name));
            scene.use(thing);
            settle(20.seconds);
            return true;
        }
        return false;
    }

    /// A closed door with a script of its own: one a player clicks (Ahn'kahet's Ancient Nerubian Devices).
    private bool scriptedDoor(GameObject thing)
    {
        return thing.type == GameObjectType.door && thing.goState == goStateReady
            && (thing.spawn.entry in scene.w.context.worldData.gameObjectScriptNames) !is null
            && !(thing.values.objectFlags & (goFlagNoInteract | goFlagLocked));
    }

    private static bool usable(GameObject thing)
    {
        return (thing.type == GameObjectType.button || thing.type == GameObjectType.goober
                || thing.type == GameObjectType.summoningRitual || thing.type == GameObjectType.spellCaster)
            && !(thing.values.objectFlags & (goFlagNoInteract | goFlagLocked));
    }

    /// What was set going goes on (waves, an escort, a herald's fights): it waits up to ten minutes for a boss to
    /// come or fall, thrice in all; whether one did.
    private bool waitForEvent()
    {
        if (waits++ >= 3)
            return false;
        const before = scene.completedEncounters;
        foreach (minute; 0 .. 20)
        {
            settle(30.seconds);
            foreach (boss; left)
                if (auto c = present(boss))
                    if (enemy(c) || c.ai.inCombat)
                        return true;
            if (scene.completedEncounters != before)
                return true;
        }
        return false;
    }

    private uint waits;

    /// Nothing leads on: says what stops the first boss left and puts it aside; whether there is more to do.
    private bool helpOnself()
    {
        foreach (boss; left)
        {
            auto creature = present(boss);
            if (creature is null && !boss.placed)
                continue;
            const at = creature is null ? boss.at : creature.position;
            if (walkTo(at) != Way.there)
            {
                findings ~= format!"no way to %s: %s"(nameOf(boss), barrier);
                tell(findings[$ - 1]);
                if (barringDoor !is null)
                {
                    barringDoor.setDoorOpen(open: true); // (what is behind it is walked to again)
                    scene.run(2.seconds);
                    return true;
                }
                scene.placeHero(0, at);
                steps = null; // (a new start)
                scene.run(2.seconds);
                if ((creature = present(boss)) !is null && fight(creature))
                    scene.run(15.seconds);
                if (!recorded(boss))
                    given[boss.encounter] = true;
                return true;
            }
            // (a way now, after something done since: Ahn'kahet's devices bring Taldaram down)
            if ((creature = present(boss)) !is null && fight(creature))
            {
                tell(nameOf(boss) ~ " fell");
                scene.run(15.seconds);
                if (recorded(boss))
                    return true;
            }
            findings ~= format!"%s %s"(nameOf(boss), creature is null ? "is not where it stands" : "does not fall");
            tell(findings[$ - 1]);
            given[boss.encounter] = true;
            return true;
        }
        return false;
    }

    /// The world goes on for `span`, what comes at the character killed.
    private void settle(Duration span)
    {
        for (Duration done; done < span; done += 1.seconds)
        {
            scene.run(1.seconds);
            fightAround();
        }
    }

    /// Those about who fight the character, or would see it, die (the bosses aside).
    private void fightAround(float within = 80)
    {
        foreach (c; scene.map.creaturesNear(scene.hero.position, within)) // (Novos's handlers, on his stairs)
            if (c.alive && !isBoss(c.spawn.entry) && c.ai.inCombat && enemy(c))
                dealDamage(scene.heroUnit, scene.map.unitOf(c), c.values.health + 1, Blow.spell());
        scene.listen();
    }

    private bool enemy(Creature c)
    {
        import dmangos.world.combat.relations : canAttack;

        return canAttack(scene.heroUnit.relating, c.ai.relatingOf, scene.w.context.clientData);
    }

    private bool isBoss(uint entry)
    {
        return bosses.canFind!(b => b.entry == entry);
    }

    /// The boss, or what it is first, alive on the map.
    private Creature present(const ref Boss boss)
    {
        if (!boss.entry)
            return null;
        if (auto c = scene.find(boss.entry))
            return c;
        return boss.first && boss.first != boss.entry ? scene.find(boss.first) : null;
    }

    /// Fights `boss` until it is dead (or gone and credited); whether it is.
    private bool fight(Creature boss)
    {
        const guid = boss.guid;
        foreach (second; 0 .. 420)
        {
            auto now = scene.map.creatureAt(guid);
            if (now is null || !now.alive)
                return true;
            if (Scene.distance(now.position, scene.hero.position) > 8)
            {
                const below = groundUnder(now.position); // (under one that floats)
                if (Scene.distance(below, scene.hero.position) > 8)
                    scene.moveHero(0, below);
            }
            if (second % 30 == 0)
            {
                size_t foes;
                string idle;
                foreach (c; scene.map.creaturesNear(scene.hero.position, 200))
                {
                    foes += c.alive && c.ai.inCombat && c !is now;
                    if (c.alive && !c.ai.inCombat && c.summon.type != TempSpawnType.none && idle.length < 200)
                        idle ~= format!" %s(%s, react %s)"(c.spawn.entry, enemy(c) ? "foe" : "not foe", c.ai.react);
                }
                tell(format!"  %s: %.0f%%, victim %x, %s, %s, %s others fight; summoned at peace:%s"(now.template_.name,
                    scene.healthOf(now), now.ai.hostVictim.guid, now.ai.inCombat ? "fighting" : "at peace", enemy(now) ? "open" : "shielded",
                    foes, idle));
            }
            auto target = scene.map.unitOf(now);
            if (!enemy(now)) // shielded: what it summoned, a player attacks (Jedoga's initiates)
            {
                foreach (c; scene.map.creaturesNear(now.position, 60))
                    if (c.alive && c.summon.type != TempSpawnType.none && !c.ai.inCombat && enemy(c))
                    {
                        dealDamage(scene.heroUnit, scene.map.unitOf(c), c.values.health + 1, Blow.spell());
                        break;
                    }
            }
            else
            {
                // A tenth every two seconds: each of its stages has its time.
                const part = now.values.maxHealth / 20 + 1;
                dealDamage(scene.heroUnit, target, part, Blow.spell());
            }
            scene.run(1.seconds);
            fightAround(200);
            scene.revive();
        }
        return false;
    }

    private Vector3[] steps; // the last few places a step put the character, the latest last
    private bool toCorner; // the next step straight to the way's next corner

    /// Walks to `goal` as the movement maps lead, what it meets fought.
    private Way walkTo(Position goal)
    {
        goal = groundUnder(goal);
        barrier = null;
        barringDoor = null;
        enum float near = 6, stride = 8;
        float best = float.max;
        size_t stuck;
        foreach (leg; 0 .. 600)
        {
            const here = scene.hero.position;
            if (Scene.distance(here, goal) <= near)
                return Way.there;
            auto way = scene.map.pathBetween(Vector3(here.x, here.y, here.z), Vector3(goal.x, goal.y, goal.z));
            if (way.length == 0) // (the movement maps of tiles just come into use are added over the next ticks)
            {
                scene.run(1.seconds);
                way = scene.map.pathBetween(Vector3(here.x, here.y, here.z), Vector3(goal.x, goal.y, goal.z));
            }
            float length = 0;
            foreach (i; 1 .. way.length)
                length += between(way[i - 1], way[i]);
            const ends = way.length ? between(way[$ - 1], Vector3(goal.x, goal.y, goal.z)) : float.max;
            if (way.length < 2 || length < 1 || (length < stride && ends > near))
            {
                // A fight or a step may have left the character on a ledge the way does not reach: back to the
                // latest step from which there is one.
                bool back;
                while (steps.length && !back)
                {
                    const at = steps[$ - 1];
                    steps = steps[0 .. $ - 1];
                    if (between(at, Vector3(here.x, here.y, here.z)) > 2
                            && scene.map.pathBetween(at, Vector3(goal.x, goal.y, goal.z)).length >= 2)
                    {
                        scene.placeHero(0, Position(at.x, at.y, at.z, 0));
                        back = true;
                    }
                }
                if (back)
                {
                    toCorner = true; // (the stretch between two corners can lie over another floor)
                    continue;
                }
                barrier = format!"no way on foot past %.0f %.0f %.0f"(here.x, here.y, here.z);
                if (telling)
                    tell(format!"  the way to %.0f %.0f %.0f: %s points, %.0f yards, ends %.0f yards short at %s"(goal.x,
                        goal.y, goal.z, way.length, length, ends, way.length ? way[$ - 1] : Vector3.init));
                return Way.none;
            }
            if (length + ends < best - 1)
            {
                best = length + ends;
                stuck = 0;
            }
            else if (++stuck > 40)
            {
                barrier = format!"the way turns back at %.0f %.0f %.0f"(here.x, here.y, here.z);
                return Way.none;
            }
            const next = toCorner ? way[1] : along(way, stride);
            toCorner = false;
            if (auto door = closedBetween(here, next))
            {
                if (door.lockId == 0 && usable(door))
                {
                    scene.use(door);
                    scene.run(1.seconds);
                }
                if (door.goState == goStateReady)
                {
                    barringDoor = door;
                    barrier = format!"door %s %s is closed"(door.spawn.entry, door.template_.name);
                    return Way.door;
                }
            }
            scene.placeHero(0, Position(next.x, next.y, next.z, 0));
            steps = (steps.length >= 6 ? steps[1 .. $] : steps) ~ next;
            scene.run(400.msecs);
            fightAround();
            if (scene.hero.data.map != mapId)
            {
                barrier = "put out of the dungeon";
                return Way.none;
            }
        }
        barrier = "the way has no end";
        return Way.none;
    }

    /// Under one that floats (Jedoga over her altar): the floor up to 30 yards below `goal` a way reaches.
    private Position groundUnder(Position goal)
    {
        const here = scene.hero.position;
        foreach (drop; [0, 5, 10, 15, 20, 25, 30])
        {
            const at = Vector3(goal.x, goal.y, goal.z - drop);
            const way = scene.map.pathBetween(Vector3(here.x, here.y, here.z), at);
            if (way.length >= 2 && between(way[$ - 1], at) <= 6)
                return Position(at.x, at.y, at.z, goal.orientation);
        }
        return goal;
    }

    private static float between(Vector3 a, Vector3 b)
    {
        return Scene.distance(Position(a.x, a.y, a.z), Position(b.x, b.y, b.z));
    }

    /// The point `far` yards along `way`, or its end.
    private static Vector3 along(const Vector3[] way, float far)
    {
        foreach (i; 1 .. way.length)
        {
            const piece = between(way[i - 1], way[i]);
            if (piece >= far)
            {
                const t = far / piece;
                return Vector3(way[i - 1].x + (way[i].x - way[i - 1].x) * t, way[i - 1].y + (way[i].y - way[i - 1].y) * t,
                    way[i - 1].z + (way[i].z - way[i - 1].z) * t);
            }
            far -= piece;
        }
        return way[$ - 1];
    }

    /// A closed door within three yards of the step from `a` to `b`.
    private GameObject closedBetween(Position a, Vector3 b)
    {
        import std.math : abs;

        foreach (o; scene.map.objectsNear(a, 20))
        {
            auto door = cast(GameObject) o;
            if (door is null || door.type != GameObjectType.door || door.goState != goStateReady)
                continue;
            const p = door.position;
            const dx = b.x - a.x, dy = b.y - a.y, long_ = dx * dx + dy * dy;
            float t = long_ > 0 ? ((p.x - a.x) * dx + (p.y - a.y) * dy) / long_ : 0;
            t = t < 0 ? 0 : t > 1 ? 1 : t;
            if ((a.x + dx * t - p.x) ^^ 2 + (a.y + dy * t - p.y) ^^ 2 < 9 && abs(a.z - p.z) < 10)
                return door;
        }
        return null;
    }
}

/// `DungeonEncounter.dbc`'s names (the English ones), by id.
private string[uint] encounterNames()
{
    import std.array : split;
    import std.bitmanip : littleEndianToNative;
    import std.file : read;
    import std.process : environment;
    import std.string : fromStringz;

    static string[uint] names;
    if (names.length)
        return names;
    const data = cast(const(ubyte)[]) read(environment["DMANGOS_REAL_DATA"].split("|")[0] ~ "/dbc/DungeonEncounter.dbc");
    uint at(size_t offset) { return littleEndianToNative!uint(data[offset .. offset + 4][0 .. 4]); }
    const rows = at(4), size = at(12), strings = 20 + rows * size;
    foreach (k; 0 .. rows)
        names[at(20 + k * size)] = (cast(const(char)*) &data[strings + at(20 + k * size + 5 * 4)]).fromStringz.idup;
    return names;
}

/// The findings that are known and wait, or are meant so.
private bool[string] knownFindings()
{
    import std.file : exists, readText;
    import std.string : lineSplitter;

    enum file = "tools/harness/dungeon-walk-known.txt";
    bool[string] known;
    if (file.exists)
        foreach (line; readText(file).lineSplitter)
            if (line.length && !line.startsWith("#"))
                known[line.idup] = true;
    return known;
}

unittest
{
    import std.algorithm.iteration : map;
    import std.algorithm.sorting : sort;
    import std.array : array, join, split;
    import std.conv : to;
    import std.file : write;
    import std.process : environment;

    if (!haveRealData())
        return;
    static immutable uint[] dungeons = [574, 575, 576, 578, 595, 599, 600, 601, 602, 604, 608, 619, 632, 650, 658, 668];
    const only = environment.get("DMANGOS_DUNGEON_WALK_ONLY", "").split(",").map!(s => s.to!uint).array;
    string[] lines;
    foreach (id; dungeons)
    {
        if (only.length && !only.canFind(id))
            continue;
        string[] found;
        size_t fallen, all;
        try
        {
            auto walk = new DungeonWalk(id, entranceOf(id));
            scope (exit)
            {
                found = walk.findings;
                all = walk.bosses.length;
                fallen = all - walk.left.length;
            }
            walk.go();
        }
        catch (Throwable broken) // (an assertion of the server's own is a finding like any other)
            found ~= "broke off: " ~ broken.msg;
        stderr.writefln("dungeon %s: %s of %s bosses, %s findings", id, fallen, all, found.length);
        foreach (f; found)
            lines ~= format!"%s %s"(id, f);
    }
    lines.sort;
    if (const report = environment.get("DMANGOS_DUNGEON_WALK_REPORT"))
        write(report, lines.join("\n") ~ "\n");
    const known = knownFindings();
    size_t fresh;
    foreach (line; lines)
        if (line !in known)
        {
            ++fresh;
            stderr.writeln(line);
        }
    // (a known finding the walk no longer makes: the list only shrinks; with DMANGOS_DUNGEON_WALK_ONLY, of those dungeons)
    string[] gone;
    foreach (line, _; known)
    {
        const parts = line.split(" ");
        if (!lines.canFind(line) && (!only.length || only.canFind(parts[0].to!uint)))
            gone ~= line;
    }
    gone.sort;
    foreach (line; gone)
        stderr.writeln("the dungeon walk: passes now, take it off tools/harness/dungeon-walk-known.txt: ", line);
    stderr.writefln("the dungeon walk: %s findings, %s of them new, %s known ones gone", lines.length, fresh, gone.length);
    assert(!fresh, "dungeons that cannot be walked (tools/harness/dungeon-walk-known.txt)");
    assert(!gone.length, "known findings that pass now (take them off tools/harness/dungeon-walk-known.txt)");
}

/// Where the entrance portal of dungeon `id` leads.
private Position entranceOf(uint id)
{
    import dmangos.world.tests.realspelltests : RealWorld;

    static Position[uint] known;
    if (!known.length)
        foreach (ref t; RealWorld.make(1).context.worldData.areaTriggers)
            if (t.name.canFind("ntrance"))
                known[t.targetMap] = Position(t.x, t.y, t.z, t.orientation);
    return known[id];
}
