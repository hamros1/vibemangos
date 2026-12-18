/**
 * Outdoor scripts on a cluster node (docs/CLUSTER.md): each step claimed in the database before it runs, its
 * summons and objects staged and published after the commit, and the runs a node takes over restored.
 * Mixed into `DbScripts` (`dmangos.world.creatures.dbscripts`), whose imports it uses.
 */
module dmangos.world.creatures.dbscripts.outdoor;

mixin template DbScriptOutdoor()
{
    private void trackOutdoorScript(ScriptRun run, bool force = false)
    {
        if (context.config.cluster.enabled && !run.instanceId && run.home != noCell && (force || run.steps[$ - 1].delay))
        {
            run.outdoorOrigin = context.config.cluster.nodeId;
            run.outdoorSequence = context.nextGameplaySequence();
            run.outdoorStartedAt = scriptClock() - run.elapsed;
        }
    }

    private static uint outdoorScriptFingerprint(const(DbScriptStep)[] steps)
    {
        import dmangos.serialization : serialize;
        import std.digest.crc : crc32Of;

        ByteWriter rows;
        foreach (ref step; steps)
            serialize(rows, step);
        const checksum = crc32Of(rows.data);
        auto reader = ByteReader(checksum[]);
        return reader.read!uint;
    }

    private OutdoorScriptCheckpoint outdoorScriptState(ScriptRun run, Map map, bool localPlayers = true)
    {
        import dmangos.world.instances.scripthost : toHex;

        ByteWriter state;
        state.put(cast(ubyte) run.type);
        state.put(run.id);
        state.put(outdoorScriptFingerprint(run.steps));
        state.put(run.outdoorStartedAt);
        state.put(run.source);
        state.put(run.target);
        state.put(run.anchor);
        state.put(localPlayers && map.find(run.source) !is null);
        state.put(localPlayers && map.find(run.target) !is null);
        return OutdoorScriptCheckpoint(run.outdoorOrigin, run.outdoorSequence, run.mapId, cast(uint) run.next,
            run.home, toHex(state.data));
    }

    private bool beginOutdoorRun(ScriptRun run, Map map)
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;

        const row = outdoorScriptState(run, map);
        try
        {
            foreach (guid; [run.source, run.target])
                if (auto session = context.onlinePlayer(guid))
                    if (session.state !is null && session.currentMap is map && !session.transferring)
                    {
                        session.quests.save();
                        const progress = session.state.progress(session.secondsInWorld());
                        context.database.saveProgress(progress);
                    }
            if (!context.database.beginOutdoorScript(context.config.realmId, row))
            {
                // A rejected write can also mean that an earlier attempt committed before its connection broke.
                run.next = run.steps.length;
                retryOutdoorScriptRecovery = true;
                return false;
            }
            run.outdoorSaved = true;
            return true;
        }
        catch (DatabaseException error)
        {
            warning!"outdoor script %s: could not save its start: %s"(run.id, error.msg);
            run.outdoorRetryAt = context.unixTime + 1;
            return false;
        }
    }

    private bool claimOutdoorStep(ScriptRun run, Map map, const ref DbScriptStep step, bool finished,
        OutdoorScriptStep* planned)
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;

        try
        {
            if (run.claimInDoubt)
                final switch (earlierClaim(run, finished))
                {
                case EarlierClaim.committed:
                    run.claimInDoubt = false;
                    if (planned !is null && run.stagedInDoubt !is null)
                        *planned = *run.stagedInDoubt;
                    run.stagedInDoubt = null;
                    run.waitingForSummons = planned !is null && planned.forwards.length != 0;
                    return true;
                case EarlierClaim.notCommitted:
                    run.claimInDoubt = false;
                    if (run.stagedInDoubt !is null)
                        run.stagedInDoubt.discardUnpublishedSummons();
                    run.stagedInDoubt = null;
                    break; // claimed again below, staged afresh
                case EarlierClaim.elsewhere:
                    run.claimInDoubt = false;
                    if (run.stagedInDoubt !is null)
                        run.stagedInDoubt.discardUnpublishedSummons();
                    run.stagedInDoubt = null;
                    run.next = run.steps.length;
                    retryOutdoorScriptRecovery = true;
                    return false;
                }
            if (planned !is null)
            {
                planned.parentHome = run.home;
                runScriptStep(run.type, step, map, run.source, run.target, planned);
                foreach (i, ref request; planned.forwards)
                {
                    request.origin = run.outdoorOrigin;
                    request.sequence = run.outdoorSequence;
                    request.cursor = cast(uint) run.next;
                    request.ordinal = cast(uint) i;
                }
            }
            if (context.database.advanceOutdoorScript(context.config.realmId, run.outdoorOrigin, run.outdoorSequence,
                    cast(uint) run.next, finished, planned is null ? null : planned.updates(),
                    planned is null ? null : planned.actorCheckpoints(),
                    planned is null ? null : planned.relayCheckpoints, planned is null ? null : planned.forwards,
                    planned is null ? null : planned.worldStates, planned is null ? null : planned.credits))
            {
                run.waitingForSummons = planned !is null && planned.forwards.length != 0;
                return true;
            }
            run.next = run.steps.length;
            retryOutdoorScriptRecovery = true;
        }
        catch (DatabaseException error)
        {
            // The COMMIT may have gone through with its answer lost and the retry unable to reconnect: whether the
            // step is ours is read back before it is claimed again (`earlierClaim`), and what it staged is kept.
            warning!"outdoor script %s: could not claim step %s: %s"(run.id, run.next, error.msg);
            if (!run.claimInDoubt && planned !is null)
            {
                run.stagedInDoubt = new OutdoorScriptStep;
                *run.stagedInDoubt = *planned;
                *planned = OutdoorScriptStep.init; // kept, not discarded with the caller's copy
            }
            run.claimInDoubt = true;
            run.outdoorRetryAt = context.unixTime + 1;
        }
        return false;
    }

    private enum EarlierClaim
    {
        committed,    /// the cursor moved past the step (or the finished run's row is gone): the step is this run's
        notCommitted, /// the cursor still waits at the step
        elsewhere,    /// anything else: another owner has taken the run on
    }

    /// Reads back whether a claim of `run.next` whose answer was lost committed. Throws if it cannot read.
    private EarlierClaim earlierClaim(ScriptRun run, bool finished)
    {
        foreach (ref row; context.database.loadOutdoorScripts(context.config.realmId))
            if (row.origin == run.outdoorOrigin && row.sequence == run.outdoorSequence)
            {
                if (row.cursor == run.next)
                    return EarlierClaim.notCommitted;
                return !finished && row.cursor == run.next + 1 ? EarlierClaim.committed : EarlierClaim.elsewhere;
            }
        return finished ? EarlierClaim.committed : EarlierClaim.elsewhere;
    }

    package(dmangos.world) void restoreOutdoorScripts(const(imported!"dmangos.cluster.regions".Region)[] gained = null)
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;
        import dmangos.world.data.database : OutdoorScriptCheckpoint;
        import dmangos.world.instances.scripthost : fromHex;
        import std.algorithm.comparison : clamp;
        import std.algorithm.searching : any;

        if (!context.config.cluster.enabled)
            return;
        const allOwned = retryOutdoorScriptRecovery && context.cluster.sharesCells;
        if (!allOwned && !gained.any!(r => context.recovery.physicalWorldRegion(r)))
            return;
        if (!context.canWrite())
        {
            retryOutdoorScriptRecovery = true;
            return;
        }
        OutdoorScriptCheckpoint[] saved;
        try
        {
            saved = context.database.loadOutdoorScripts(context.config.realmId);
            retryOutdoorScriptRecovery = false;
        }
        catch (DatabaseException error)
        {
            warning!"outdoor scripts: could not read pending work: %s"(error.msg);
            retryOutdoorScriptRecovery = true;
            nextOutdoorScriptRecovery = context.unixTime + 1;
            return;
        }
        foreach (ref row; saved)
        {
            if (allOwned ? !context.cluster.ownsCell(row.map, row.home)
                : !gained.any!(r => context.recovery.physicalWorldRegion(r) && r.map == row.map && r.rect.containsKey(row.home)))
                continue;
            if (scriptRuns.any!(run => run.outdoorOrigin == row.origin && run.outdoorSequence == row.sequence))
                continue;
            try
            {
                auto reader = ByteReader(fromHex(row.state));
                const type = cast(DbScriptType) reader.read!ubyte;
                const id = reader.read!uint, fingerprint = reader.read!uint, started = reader.read!long;
                const source = reader.read!ulong, target = reader.read!ulong, anchor = reader.read!ulong;
                const waitForSource = reader.read!bool, waitForTarget = reader.read!bool;
                const steps = type <= DbScriptType.max ? context.worldData.dbScripts.steps(type, id) : null;
                if (row.cursor >= steps.length || fingerprint != outdoorScriptFingerprint(steps))
                {
                    warning!"outdoor script %s changed while pending; discarding checkpoint"(id);
                    context.database.advanceOutdoorScript(context.config.realmId, row.origin, row.sequence, row.cursor, finished: true);
                    continue;
                }
                context.map(row.map).loadCell(row.home);
                auto run = new ScriptRun(type, id, row.map, 0, source, target, steps);
                run.next = row.cursor;
                run.elapsed = cast(uint) clamp(scriptClock() - started, 0L, cast(long) uint.max);
                run.anchor = anchor;
                run.home = row.home;
                run.outdoorOrigin = row.origin;
                run.outdoorSequence = row.sequence;
                run.outdoorStartedAt = started;
                run.outdoorSaved = true;
                run.waitingForSummons = row.waitingForSummons;
                run.waitForSource = waitForSource;
                run.waitForTarget = waitForTarget;
                if (waitForSource || waitForTarget)
                    run.waitForPlayersUntil = context.unixTime + (long(context.config.cluster.leaseMs) + context.config.cluster.failureTimeoutMs
                        + 6_999) / 1000;
                scriptRuns ~= run;
            }
            catch (Exception error)
                warning!"outdoor script %s/%s could not be restored: %s"(row.origin, row.sequence, error.msg);
        }
    }

    private bool outdoorSummonsDone(ScriptRun run)
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;

        try
        {
            run.waitingForSummons = context.database.outdoorSummonsPending(context.config.realmId, run.outdoorOrigin, run.outdoorSequence);
            if (!run.waitingForSummons)
                return true;
        }
        catch (DatabaseException error)
            warning!"outdoor script %s: could not read pending summons: %s"(run.id, error.msg);
        run.outdoorRetryAt = context.unixTime + 1;
        return false;
    }

    private void pollOutdoorSummons()
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;

        if (!context.config.cluster.enabled || context.config.cluster.gateway || !context.cluster.sharesCells || !context.canWrite()
            || context.unixTime < nextOutdoorSummonPoll)
            return;
        nextOutdoorSummonPoll = context.unixTime + 1;
        try
        {
            foreach (ref request; context.database.loadOutdoorSummons(context.config.realmId))
                if (context.canWrite() && context.cluster.ownsCell(request.map, request.home))
                    deliverOutdoorSummon(request);
        }
        catch (DatabaseException error)
            warning!"outdoor scripts: could not process pending summons: %s"(error.msg);
    }

    private void deliverOutdoorSummon(ref OutdoorSummonRequest request)
    {
        import dmangos.log : warning;
        import dmangos.world.core.grid : cellKeyAt;
        import dmangos.world.instances.scripthost : fromHex;
        import dmangos.serialization : deserialize;

        if (request.kind == OutdoorSummonKind.relay)
        {
            // The sender committed the child with its own cursor. Its new owner only needs to load it.
            retryOutdoorScriptRecovery = true;
            context.database.retireOutdoorSummon(context.config.realmId, request);
            return;
        }
        auto where = context.map(request.map);
        if (request.actor)
        {
            if (request.kind == OutdoorSummonKind.scriptedDespawn)
                publishOutdoorDespawn(where, request.actor);
            else if (request.kind == OutdoorSummonKind.staticDespawn)
            {
                import dmangos.world.objects : counterOf;

                const at = context.database.loadGameObjectRespawns().get(counterOf(request.actor), 0L);
                if (at > context.unixTime && context.canWrite() && context.cluster.ownsCell(request.map, request.home))
                    publishOutdoorDespawn(where, request.actor, at);
            }
            else if (request.kind == OutdoorSummonKind.openable)
            {
                if (request.checkpoint.actor)
                {
                    const installed = request.actor in context.recovery.outdoorQuestActors;
                    if (installed is null || installed.state != request.checkpoint.state)
                    {
                        if (savedOpenableToggle(request.checkpoint.state))
                            restoreOutdoorOpenable(where, request.checkpoint);
                        else if (where.gameObjectAt(request.actor) is null && !context.recovery.restoreQueuedSummon(where, request.checkpoint))
                            return;
                    }
                }
            }
            else if (request.checkpoint.actor && where.creatureAt(request.actor) is null && where.gameObjectAt(request.actor) is null)
            {
                if (!context.recovery.restoreQueuedSummon(where, request.checkpoint))
                    return;
                // A former owner may have committed after this worker loaded the region.
                retryOutdoorScriptRecovery = true;
            }
            if (context.canWrite() && context.cluster.ownsCell(request.map, request.home))
                context.database.retireOutdoorSummon(context.config.realmId, request);
            return;
        }

        if (request.kind == OutdoorSummonKind.gameObject)
            return deliverOutdoorObject(where, request);
        if (request.kind == OutdoorSummonKind.openable)
            return deliverOutdoorOpenable(where, request);
        if (request.kind == OutdoorSummonKind.scriptedObject || request.kind == OutdoorSummonKind.scriptedDespawn
            || request.kind == OutdoorSummonKind.staticDespawn)
            return deliverOutdoorScriptedObject(where, request);

        ScriptSummonPayload payload;
        try
        {
            auto bytes = ByteReader(fromHex(request.state));
            payload = deserialize!ScriptSummonPayload(bytes);
        }
        catch (Exception error)
        {
            warning!"map %s: could not decode an outdoor summon: %s"(request.map, error.msg);
            context.database.retireOutdoorSummon(context.config.realmId, request);
            return;
        }
        if (cellKeyAt(payload.at.x, payload.at.y) != request.home
            || !context.clientData.isValidMapCoord(request.map, payload.at.x, payload.at.y, payload.at.z, payload.at.orientation))
        {
            warning!"map %s: discarded an outdoor summon with an invalid destination"(request.map);
            context.database.retireOutdoorSummon(context.config.realmId, request);
            return;
        }
        auto spawn = prepareScriptCreature(where, payload);
        if (spawn.creature is null)
        {
            warning!"map %s: discarded an outdoor summon for unavailable creature %s"(request.map, payload.entry);
            context.database.retireOutdoorSummon(context.config.realmId, request);
            return;
        }
        OutdoorScriptStep planned;
        scope (exit) planned.discardUnpublishedSummons();
        stageScriptCreature(where, spawn, planned);
        if (!planned.summons[0].checkpoint.actor || !context.database.commitOutdoorSummon(context.config.realmId, request,
                planned.summons[0].checkpoint, planned.relayCheckpoints))
            return;
        request.actor = spawn.creature.guid;
        if (context.canWrite() && context.cluster.ownsCell(request.map, request.home))
        {
            publishOutdoorStep(where, planned);
            context.database.retireOutdoorSummon(context.config.realmId, request);
        }
    }

    private void deliverOutdoorObject(Map where, ref OutdoorSummonRequest request)
    {
        import dmangos.log : warning;
        import dmangos.scripting.api : Location;
        import dmangos.serialization : deserialize;
        import dmangos.world.core.grid : cellKeyAt;
        import dmangos.world.instances.scripthost : fromHex;

        OutdoorObjectPayload payload;
        try
        {
            auto bytes = ByteReader(fromHex(request.state));
            payload = deserialize!OutdoorObjectPayload(bytes);
        }
        catch (Exception error)
        {
            warning!"map %s: could not decode an outdoor object summon: %s"(request.map, error.msg);
            context.database.retireOutdoorSummon(context.config.realmId, request);
            return;
        }
        const proto = payload.entry in context.worldData.gameObjectTemplates;
        const at = payload.at;
        if (payload.expiresAt <= context.unixTime || proto is null || !context.recovery.durableOutdoorObject(where, proto.type)
            || cellKeyAt(at.x, at.y) != request.home || !context.clientData.isValidMapCoord(where.id, at.x, at.y, at.z, at.orientation))
        {
            context.database.retireOutdoorSummon(context.config.realmId, request);
            return;
        }
        auto object = context.summons.prepareGameObjectSummon(where, payload.entry, Location(at.x, at.y, at.z, at.orientation));
        commitOutdoorGameObject(where, request, object, payload.expiresAt);
    }

    private void deliverOutdoorScriptedObject(Map where, ref OutdoorSummonRequest request)
    {
        import dmangos.log : warning;
        import dmangos.serialization : deserialize;
        import dmangos.world.objects.gameobject : GameObjectType;
        import dmangos.world.core.grid : cellKeyAt;
        import dmangos.world.instances.scripthost : fromHex;
        import dmangos.world.objects : counterOf;

        OutdoorScriptedObject action;
        try
        {
            auto bytes = ByteReader(fromHex(request.state));
            action = deserialize!OutdoorScriptedObject(bytes);
        }
        catch (Exception error)
        {
            warning!"map %s: could not decode an outdoor scripted object: %s"(request.map, error.msg);
            context.database.retireOutdoorSummon(context.config.realmId, request);
            return;
        }
        const counter = counterOf(action.guid);
        if (action.guid && scriptGameObjectGuid(counter, where.id) == action.guid)
        {
            const spawn = &context.worldData.gameObjectSpawns[context.gameObjectSpawnIndex[counter]];
            const proto = spawn.entry in context.worldData.gameObjectTemplates;
            const staticDespawn = request.kind == OutdoorSummonKind.staticDespawn;
            if (proto !is null && cellKeyAt(spawn.x, spawn.y) == request.home
                && (staticDespawn ? context.recovery.durableStaticDespawn(*spawn, *proto) : context.recovery.durableScriptedSpawn(*spawn, *proto)))
            {
                if (staticDespawn || request.kind == OutdoorSummonKind.scriptedDespawn)
                {
                    long respawnAt;
                    if (staticDespawn)
                    {
                        where.loadCell(request.home);
                        const object = where.gameObjectAt(action.guid);
                        if (object is null)
                        {
                            context.database.retireOutdoorSummon(context.config.realmId, request);
                            return;
                        }
                        respawnAt = context.objectRespawns.outdoorObjectRespawnDeadline(object);
                    }
                    const chest = proto.type == GameObjectType.chest ? spawn.guid : 0u;
                    if (context.database.commitOutdoorDespawn(context.config.realmId, request, action.guid, chest, respawnAt)
                        && context.canWrite() && context.cluster.ownsCell(request.map, request.home))
                    {
                        request.actor = action.guid;
                        publishOutdoorDespawn(where, action.guid, respawnAt);
                        context.database.retireOutdoorSummon(context.config.realmId, request);
                    }
                    return;
                }
                if (action.seconds && where.findObject(action.guid) is null)
                    return commitOutdoorGameObject(where, request, context.objectFactory.make(*spawn), context.unixTime + action.seconds);
            }
        }
        context.database.retireOutdoorSummon(context.config.realmId, request);
    }

    private void publishOutdoorDespawn(Map where, ulong guid, long respawnAt = 0)
    {
        import dmangos.world.objects : counterOf;

        // The checkpoint is already gone. A clean bundle can still have the former owner's visible copy.
        const counter = counterOf(guid);
        context.recovery.outdoorQuestActors.remove(guid);
        context.objectRespawns.outdoorChests.remove(counter);
        if (respawnAt)
            context.objectRespawns.gameObjectRespawnAt[counter] = respawnAt;
        if (where.gameObjectAt(guid) !is null)
            where.removeObject(guid);
    }

    private void commitOutdoorGameObject(Map where, ref OutdoorSummonRequest request, GameObject object, long expires)
    {
        import dmangos.world.objects.gameobject : GameObjectType;

        bool published;
        scope (exit)
            if (!published)
                context.scripts.destroy(object.behaviour);
        const state = context.recovery.outdoorObjectCheckpoint(where, object, expires);
        const chest = object.type == GameObjectType.chest ? object.spawn.guid : 0u;
        if (!state.actor || !context.database.commitOutdoorSummon(context.config.realmId, request, state, null, chest))
            return;
        request.actor = state.actor;
        if (context.canWrite() && context.cluster.ownsCell(request.map, request.home))
        {
            context.recovery.outdoorQuestActors[state.actor] = state;
            if (chest)
                context.objectRespawns.outdoorChests.remove(chest);
            published = true;
            context.summons.publishGameObjectSummon(where, object, expires);
            context.database.retireOutdoorSummon(context.config.realmId, request);
        }
    }

    private void deliverOutdoorOpenable(Map where, ref OutdoorSummonRequest request)
    {
        import dmangos.log : warning;
        import dmangos.serialization : deserialize, serialize;
        import dmangos.world.objects.gameobject : goStateReady;
        import dmangos.world.instances.scripthost : fromHex, toHex;

        OutdoorOpenableAction action;
        try
        {
            auto bytes = ByteReader(fromHex(request.state));
            action = deserialize!OutdoorOpenableAction(bytes);
        }
        catch (Exception error)
        {
            warning!"map %s: could not decode an outdoor door action: %s"(request.map, error.msg);
            context.database.retireOutdoorSummon(context.config.realmId, request);
            return;
        }
        where.loadCell(request.home);
        auto door = where.gameObjectAt(action.guid);
        if (door is null || where.migrantHome(action.guid) != request.home || !door.canScriptToggleOpenable(action.open))
        {
            context.database.retireOutdoorSummon(context.config.realmId, request);
            return;
        }
        // Opening and closing both use the same toggle as a live door.
        ByteWriter bytes;
        const expires = scriptedGameObjects.get(GameObjectOnMap(where, door.guid), 0L);
        serialize(bytes, OutdoorOpenableState(context.unixTime + action.seconds, door.goState == goStateReady, expires));
        const checkpoint = QuestActorCheckpoint(request.map, action.guid, request.home, 0, context.unixTime, toHex(bytes.data));
        if (!context.database.commitOutdoorSummon(context.config.realmId, request, checkpoint, null))
            return;
        request.actor = action.guid;
        if (context.canWrite() && context.cluster.ownsCell(request.map, request.home))
        {
            restoreOutdoorOpenable(where, checkpoint);
            context.database.retireOutdoorSummon(context.config.realmId, request);
        }
    }

    package(dmangos.world) static bool savedOpenableToggle(string state)
    {
        // The compact toggle has a deadline and a bool, with the visibility deadline appended in newer rows.
        enum toggleSize = (long.sizeof + bool.sizeof) * 2;
        return state.length == toggleSize || state.length == toggleSize + long.sizeof * 2;
    }

    package(dmangos.world) void restoreOutdoorOpenable(Map where, const ref QuestActorCheckpoint checkpoint)
    {
        import dmangos.log : warning;
        import dmangos.world.objects.gameobject : GameObjectType;
        import dmangos.world.core.grid : cellKeyAt;
        import dmangos.world.instances.scripthost : fromHex;
        import dmangos.world.objects : counterOf;
        import std.algorithm.comparison : clamp;

        OutdoorOpenableState state;
        try
        {
            auto bytes = ByteReader(fromHex(checkpoint.state));
            state.resetAt = bytes.read!long;
            state.open = bytes.read!bool;
            if (bytes.remaining)
                state.expiresAt = bytes.read!long;
        }
        catch (Exception error)
        {
            warning!"map %s: could not restore outdoor door %s: %s"(where.id, checkpoint.actor, error.msg);
            context.database.deleteQuestActor(context.config.realmId, checkpoint.actor);
            return;
        }
        where.loadCell(checkpoint.home);
        auto door = where.gameObjectAt(checkpoint.actor);
        bool publish;
        if (door is null && state.expiresAt > context.unixTime)
            if (const spawn = context.gameObjectSpawnOf(counterOf(checkpoint.actor)))
                if (const proto = spawn.entry in context.worldData.gameObjectTemplates)
                    if (proto.type == GameObjectType.button && context.recovery.durableScriptedSpawn(*spawn, *proto) && spawn.map == where.id
                        && cellKeyAt(spawn.x, spawn.y) == checkpoint.home
                        && scriptGameObjectGuid(spawn.guid, where.id) == checkpoint.actor)
                    {
                        door = context.objectFactory.make(*spawn);
                        publish = true;
                    }
        if ((!state.expiresAt || state.expiresAt > context.unixTime) && door !is null && door.doorOrButton
            && (publish || where.migrantHome(door.guid) == checkpoint.home))
        {
            const remaining = cast(int)(clamp(state.resetAt - context.unixTime, 0L, int.max / 1000L) * 1000);
            door.installOpenableState(state.open, remaining);
            if (publish)
                context.summons.publishGameObjectSummon(where, door, state.expiresAt);
            else
                where.flushGameObject(door);
            if (remaining)
            {
                context.recovery.outdoorQuestActors[door.guid] = checkpoint;
                where.wake(door.guid);
                return;
            }
            if (state.expiresAt)
            {
                context.recovery.checkpointOutdoorScriptObject(where, door);
                return;
            }
        }
        context.recovery.outdoorQuestActors.remove(checkpoint.actor);
        context.database.deleteQuestActor(context.config.realmId, checkpoint.actor);
    }

    private void publishOutdoorStep(Map map, ref OutdoorScriptStep planned)
    {
        foreach (ref state; planned.worldStates)
            context.conditions.outdoorWorldStates[state.map][state.id] = state.value;
        foreach (ref effect; planned.effects)
            effect.apply();
        foreach (ref effect; planned.summons)
        {
            auto summon = effect;
            effect.creature = null;
            publishScriptCreature(map, summon);
        }
        scriptRuns ~= planned.relays;
        foreach (action; planned.afterCommit)
            action();
    }
}
