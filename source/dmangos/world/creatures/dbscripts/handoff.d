/**
 * Running scripts and scripted objects' deadlines handed with a region or a dungeon to another node, and taken
 * back.
 * Mixed into `DbScripts` (`dmangos.world.creatures.dbscripts`), whose imports it uses.
 */
module dmangos.world.creatures.dbscripts.handoff;

mixin template DbScriptHandoff()
{
    /// Move outdoor scripts with their first local world object and keep their completed steps consumed.
    package(dmangos.world) imported!"dmangos.world.cluster.migration".Migrant[] takeRegionScriptRuns(Map map,
        const ref imported!"dmangos.cluster.regions".Region region)
    {
        import std.algorithm.mutation : remove;
        import dmangos.world.cluster.migration : Migrant, MigrantKind;

        Migrant[] runs;
        const now = context.fleet.transportNow();
        foreach (run; scriptRuns)
        {
            if (run.mapId != map.id || run.instanceId || run.home == noCell || run.next >= run.steps.length)
                continue;
            const knownHome = map.migrantHome(run.anchor);
            const home = run.outdoorSaved || knownHome == noCell ? run.home : knownHome;
            if (!region.rect.containsKey(home))
                continue;
            if (region.next && !run.outdoorSaved)
            {
                ByteWriter w;
                w.put(cast(ubyte) run.type);
                w.put(cast(uint) run.next);
                w.put(run.elapsed);
                w.put(now);
                w.put(run.source);
                w.put(run.target);
                w.put(run.anchor);
                runs ~= Migrant(MigrantKind.scriptRun, run.id, home, w.data);
            }
            run.next = run.steps.length;
        }
        scriptRuns = scriptRuns.remove!(run => run.next >= run.steps.length);
        return runs;
    }

    package(dmangos.world) void restoreRegionScriptRun(uint mapId, const ref imported!"dmangos.world.cluster.migration".Migrant migrant)
    {
        import std.algorithm.comparison : max, min;

        auto r = ByteReader(migrant.state);
        const type = cast(DbScriptType) r.read!ubyte;
        const next = r.read!uint, elapsed = r.read!uint;
        const transit = max(0, cast(int)(context.fleet.transportNow() - r.read!uint));
        const source = r.read!ulong, target = r.read!ulong, anchor = r.read!ulong;
        if (type > DbScriptType.max || (anchor != source && anchor != target))
            return;
        const steps = context.worldData.dbScripts.steps(type, migrant.spawn);
        if (next >= steps.length)
            return;
        auto run = new ScriptRun(type, migrant.spawn, mapId, 0, source, target, steps);
        run.next = next;
        run.elapsed = cast(uint) min(uint.max, cast(ulong) elapsed + transit);
        run.anchor = anchor;
        run.home = migrant.home;
        trackOutdoorScript(run);
        scriptRuns ~= run;
    }

    /// Saves pending database script steps. A transfer detaches them from the old map.
    package(dmangos.world) void saveDungeonScriptRuns(uint mapId, ref ByteWriter w, bool departing, uint onlyInstance = 0,
        const(uint)[] selected = null)
    {
        import std.algorithm.mutation : remove;
        import std.algorithm.searching : canFind;

        const countAt = w.length;
        w.put(0u);
        uint count;
        const now = context.unixTime;
        foreach (run; scriptRuns)
        {
            if (run.mapId != mapId || run.instanceId == 0 || (onlyInstance && run.instanceId != onlyInstance)
                || run.next >= run.steps.length || (selected.length && !selected.canFind(run.id)))
                continue;
            auto copy = context.dungeons.instanceMap(run.instanceId);
            if (copy is null)
                continue;
            ++count;
            const sourcePresent = run.source && copy.find(run.source) !is null;
            const targetPresent = run.target && copy.find(run.target) !is null;
            const awaitingPlayers = run.waitForPlayersUntil > now;
            enum playerHandoffGraceSeconds = 10;
            w.put(run.instanceId);
            w.put(cast(ubyte) run.type);
            w.put(run.id);
            w.put(cast(uint) run.next);
            w.put(run.elapsed);
            w.put(run.source);
            w.put(run.target);
            w.put(sourcePresent || (awaitingPlayers && run.waitForSource));
            w.put(targetPresent || (awaitingPlayers && run.waitForTarget));
            w.put(sourcePresent || targetPresent ? now + playerHandoffGraceSeconds : run.waitForPlayersUntil);
        }
        w.patch(countAt, count);
        if (departing)
            scriptRuns = scriptRuns.remove!(run => run.mapId == mapId && run.instanceId != 0);
    }

    /// Rebuilds transferred runs from the receiver's database without replaying their completed steps.
    package(dmangos.world) void restoreDungeonScriptRuns(uint mapId, ref ByteReader r, bool cold = false)
    {
        foreach (_; 0 .. r.read!uint)
        {
            const instance = r.read!uint;
            const type = cast(DbScriptType) r.read!ubyte;
            const id = r.read!uint;
            const next = r.read!uint;
            const elapsed = r.read!uint;
            const source = r.read!ulong, target = r.read!ulong;
            const waitForSource = r.read!bool, waitForTarget = r.read!bool;
            const waitUntil = r.read!long;
            auto copy = context.dungeons.instanceMap(instance);
            if (copy is null || copy.id != mapId || type > DbScriptType.max)
                continue;
            const steps = context.worldData.dbScripts.steps(type, id);
            if (next >= steps.length)
                continue;
            auto run = new ScriptRun(type, id, mapId, instance, source, target, steps);
            run.next = next;
            run.elapsed = elapsed;
            run.waitForSource = waitForSource;
            run.waitForTarget = waitForTarget;
            run.waitForPlayersUntil = cold && (waitForSource || waitForTarget) ? context.unixTime + 10 : waitUntil;
            scriptRuns ~= run;
        }
    }

    package(dmangos.world) void saveDungeonObjectDeadlines(uint mapId, ref ByteWriter w, uint onlyInstance = 0)
    {
        const countAt = w.length;
        w.put(0u);
        uint count;
        foreach (key, deadline; scriptedGameObjects)
            if (key.map.id == mapId && key.map.instanceId && (!onlyInstance || key.map.instanceId == onlyInstance)
                && context.dungeons.instanceMap(key.map.instanceId) is key.map)
            {
                ++count;
                w.put(key.map.instanceId);
                w.put(key.guid);
                w.put(deadline);
            }
        w.patch(countAt, count);
    }

    package(dmangos.world) void restoreDungeonObjectDeadlines(uint mapId, ref ByteReader r)
    {
        const now = context.unixTime;
        foreach (_; 0 .. r.read!uint)
        {
            const instance = r.read!uint;
            const guid = r.read!ulong;
            const deadline = r.read!long;
            auto copy = context.dungeons.instanceMap(instance);
            if (copy is null || copy.id != mapId || cast(GameObject) copy.findObject(guid) is null)
                continue;
            if (deadline <= now)
                copy.removeObject(guid);
            else
                scriptedGameObjects[GameObjectOnMap(copy, guid)] = deadline;
        }
    }
}
