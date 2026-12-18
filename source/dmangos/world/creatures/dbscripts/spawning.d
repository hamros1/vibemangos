/**
 * The spawning commands: game objects respawned, despawned, opened and placed, creatures summoned, the
 * source despawned.
 * Mixed into `DbScripts` (`dmangos.world.creatures.dbscripts`), whose imports it uses.
 */
module dmangos.world.creatures.dbscripts.spawning;

mixin template DbScriptSpawning()
{
    package(dmangos.world) long[GameObjectOnMap] scriptedGameObjects; // spawned by a script: when it goes (Unix time)

    /**
     * `SCRIPT_COMMAND_RESPAWN_GAMEOBJECT`: the game object of spawn `spawnGuid` (or `go`) put in
     * the world if it is not; one not spawned by default goes again after `despawnSeconds`.
     */
    package(dmangos.world) void scriptSpawnGameObject(Map map, uint spawnGuid, GameObject go, uint despawnSeconds)
    {
        import dmangos.world.objects.gameobject : GameObjectType;
        import dmangos.world.objects : makeGuid, HighGuid;

        if (go !is null)
            return; // already in the world
        if (spawnGuid == 0)
            return;
        if (context.gameObjectSpawnIndex is null)
            foreach (i, ref spawn; context.worldData.gameObjectSpawns)
                context.gameObjectSpawnIndex[spawn.guid] = i;
        const index = spawnGuid in context.gameObjectSpawnIndex;
        if (index is null)
            return;
        const spawn = &context.worldData.gameObjectSpawns[*index];
        if (spawn.map != map.id || map.findObject(makeGuid(HighGuid.gameObject, spawn.entry, spawn.guid)) !is null)
            return;
        const template_ = spawn.entry in context.worldData.gameObjectTemplates;
        if (template_ is null || template_.type == GameObjectType.door || template_.type == GameObjectType.fishingNode)
            return;
        if (template_.type == GameObjectType.chest)
            if (const state = map.instanceId in context.dungeons.instances)
                if (spawn.guid in state.usedUp || spawn.guid in state.chests)
                    return;
        auto made = context.objectFactory.make(*spawn);
        made.instanceId = map.instanceId;
        // A static spawn just comes back; one that is not there by default goes again after a while.
        if (spawn.respawnSeconds < 0)
        {
            const deadline = context.unixTime + despawnSeconds;
            scriptedGameObjects[GameObjectOnMap(map, made.guid)] = deadline;
            context.objectRespawns.rememberUnopenedReward(made, deadline);
        }
        if (!map.instanceId && context.objectRespawns.gameObjectRespawnAt.remove(spawn.guid))
            context.database.saveGameObjectRespawn(spawn.guid, 0);
        map.addObject(made);
        // The dungeon's script hears of it as of any object of the copy (a ritual's bell, a trap).
        if (map.instanceId)
            if (auto script = map.instanceId in context.instanceScripts)
            {
                import dmangos.scripting.api : EntityRef, ObjectLoaded;

                script.raise(ObjectLoaded(EntityRef(made.guid)));
            }
    }

    private ulong scriptGameObjectGuid(uint spawnGuid, uint mapId)
    {
        import dmangos.world.objects : makeGuid, HighGuid;

        context.indexSpawns();
        if (const index = spawnGuid in context.gameObjectSpawnIndex)
        {
            const spawn = &context.worldData.gameObjectSpawns[*index];
            if (spawn.map == mapId)
                return makeGuid(HighGuid.gameObject, spawn.entry, spawn.guid);
        }
        return 0;
    }

    private void scriptOpenable(Map map, ulong guid, uint delay, bool open, OutdoorScriptStep* planned)
    {
        import dmangos.serialization : serialize;
        import dmangos.world.objects.gameobject : GameObjectType;
        import dmangos.world.core.grid : cellKeyAt;
        import dmangos.world.instances.scripthost : toHex;
        import dmangos.world.objects : counterOf;
        import std.algorithm.comparison : among, max;

        const action = open ? ScriptGameObject.Action.open : ScriptGameObject.Action.close;
        const counter = counterOf(guid);
        if (context.config.cluster.enabled && !map.instanceId && context.cluster.sharesCells && context.canWrite() && guid
            && scriptGameObjectGuid(counter, map.id) == guid)
        {
            const spawn = &context.worldData.gameObjectSpawns[context.gameObjectSpawnIndex[counter]];
            if (const proto = spawn.entry in context.worldData.gameObjectTemplates)
                if (proto.type.among(GameObjectType.door, GameObjectType.button))
                {
                    ByteWriter bytes;
                    serialize(bytes, OutdoorOpenableAction(guid, max(delay, 15u), open));
                    auto request = OutdoorSummonRequest(map: map.id, home: cellKeyAt(spawn.x, spawn.y),
                        state: toHex(bytes.data), kind: OutdoorSummonKind.openable);
                    if (planned !is null)
                        planned.forwards ~= request;
                    else
                        enqueueOutdoorPlacement(request, spawn.entry);
                    return;
                }
        }
        if (planned is null)
            scriptGameObjectAction(map, guid, delay, action);
        else
            planned.afterCommit ~= () => scriptGameObjectAction(map, guid, delay, action);
    }

    private void scriptObjectPlacement(Map map, ulong guid, uint delay, ScriptGameObject.Action action,
        OutdoorScriptStep* planned)
    {
        import dmangos.serialization : serialize;
        import dmangos.world.core.grid : cellKeyAt;
        import dmangos.world.instances.scripthost : toHex;
        import dmangos.world.objects : counterOf;

        const counter = counterOf(guid);
        const respawn = action == ScriptGameObject.Action.respawn;
        if (context.config.cluster.enabled && !map.instanceId && context.cluster.sharesCells && context.canWrite() && guid && (delay > 0) == respawn
            && scriptGameObjectGuid(counter, map.id) == guid)
        {
            const spawn = &context.worldData.gameObjectSpawns[context.gameObjectSpawnIndex[counter]];
            if (const proto = spawn.entry in context.worldData.gameObjectTemplates)
            {
                const staticDespawn = !respawn && context.recovery.durableStaticDespawn(*spawn, *proto);
                if (staticDespawn || context.recovery.durableScriptedSpawn(*spawn, *proto))
                {
                    ByteWriter bytes;
                    serialize(bytes, OutdoorScriptedObject(guid, delay));
                    auto request = OutdoorSummonRequest(map: map.id, home: cellKeyAt(spawn.x, spawn.y),
                        state: toHex(bytes.data), kind: respawn ? OutdoorSummonKind.scriptedObject
                            : staticDespawn ? OutdoorSummonKind.staticDespawn : OutdoorSummonKind.scriptedDespawn);
                    if (planned !is null)
                        planned.forwards ~= request;
                    else
                        enqueueOutdoorPlacement(request, spawn.entry);
                    return;
                }
            }
        }
        if (planned is null)
            scriptGameObjectAction(map, guid, delay, action);
        else
            planned.afterCommit ~= () => scriptGameObjectAction(map, guid, delay, action);
    }

    private void scriptGameObjectAction(Map map, ulong guid, uint delay, ScriptGameObject.Action action,
        ushort from = 0, bool forwarded = false)
    {
        import dmangos.world.objects : counterOf, highGuidOf, HighGuid;
        import dmangos.world.cluster.replication : Replica;

        if (highGuidOf(guid) != HighGuid.gameObject || !context.canWrite())
            return;
        const spawnGuid = counterOf(guid);
        auto go = map.gameObjectAt(guid);
        if (!map.instanceId && context.cluster.regionOwnerAround !is null)
        {
            ushort owner;
            if (scriptGameObjectGuid(spawnGuid, map.id) == guid)
            {
                const spawn = &context.worldData.gameObjectSpawns[context.gameObjectSpawnIndex[spawnGuid]];
                owner = context.cluster.regionOwnerAround(map.id, Position(spawn.x, spawn.y, spawn.z), 0);
            }
            else if (go !is null)
                owner = context.cluster.regionOwnerAround(map.id, go.position, 0);
            else if (auto copy = cast(Replica) map.findObject(guid))
                owner = copy.owner;
            if (owner != context.nodeId)
            {
                if (owner && owner != from && !forwarded && sendScriptGameObject !is null)
                {
                    const command = ScriptGameObject(context.nextGameplaySequence(), guid, map.id, delay, action, from != 0);
                    sendScriptGameObject(owner, command);
                }
                return;
            }
        }
        final switch (action)
        {
        case ScriptGameObject.Action.respawn:
            scriptSpawnGameObject(map, spawnGuid, go, delay);
            break;
        case ScriptGameObject.Action.despawn:
            if (go !is null)
            {
                go.forceDespawn(map, delay);
                if (delay)
                    map.wake(guid);
            }
            break;
        case ScriptGameObject.Action.open, ScriptGameObject.Action.close:
            import dmangos.world.objects.gameobject : GameObjectType;

            if (go !is null && (go.type == GameObjectType.door || go.type == GameObjectType.button))
            {
                const reset = delay < 15 ? 15 : delay;
                go.useOpenable(map, action == ScriptGameObject.Action.open, reset * 1000);
                map.wake(guid);
            }
            break;
        case ScriptGameObject.Action.summon:
            break; // handled by placeWildGameObject
        }
    }

    /// A spell's destination may be on a different worker even when its caster is simulated here.
    void placeWildGameObject(Map map, uint entry, Position at, uint duration, ushort from = 0,
        bool forwarded = false)
    {
        const proto = entry in context.worldData.gameObjectTemplates;
        if (proto is null || !context.canWrite()
            || !context.clientData.isValidMapCoord(map.id, at.x, at.y, at.z, at.orientation))
            return;
        if (usesOutdoorObjectQueue(map, entry, duration))
        {
            queueOutdoorObject(map, entry, at, duration);
            return;
        }
        if (!map.instanceId && context.cluster.regionOwnerAround !is null)
        {
            const owner = context.cluster.regionOwnerAround(map.id, at, 0);
            if (owner != context.nodeId)
            {
                if (owner && owner != from && !forwarded && sendScriptGameObject !is null)
                {
                    const command = ScriptGameObject(context.nextGameplaySequence(), 0, map.id, duration,
                        ScriptGameObject.Action.summon, from != 0, entry, at.x, at.y, at.z, at.orientation);
                    sendScriptGameObject(owner, command);
                }
                return;
            }
        }
        if (auto object = context.summonWildGameObject(map, entry, at, duration))
            context.recovery.checkpointOutdoorScriptObject(map, object, immediate: true);
    }

    bool usesOutdoorObjectQueue(Map map, uint entry, uint duration)
    {
        const proto = entry in context.worldData.gameObjectTemplates;
        return duration && context.cluster.sharesCells && proto !is null && context.recovery.durableOutdoorObject(map, proto.type);
    }

    bool queueOutdoorObject(Map map, uint entry, Position at, uint duration)
    {
        import dmangos.serialization : serialize;
        import dmangos.world.core.grid : cellKeyAt;
        import dmangos.world.instances.scripthost : toHex;

        if (!context.canWrite() || !context.clientData.isValidMapCoord(map.id, at.x, at.y, at.z, at.orientation))
            return false;
        ByteWriter state;
        serialize(state, OutdoorObjectPayload(entry, context.unixTime + duration, at));
        auto request = OutdoorSummonRequest(map: map.id,
            home: cellKeyAt(at.x, at.y), state: toHex(state.data), kind: OutdoorSummonKind.gameObject);
        return enqueueOutdoorPlacement(request, entry);
    }

    private bool enqueueOutdoorPlacement(ref OutdoorSummonRequest request, uint entry)
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;

        request.origin = context.nodeId;
        request.sequence = context.nextGameplaySequence();
        bool stored;
        try
        {
            stored = context.database.enqueueOutdoorSummon(context.config.realmId, request);
            if (stored && context.canWrite() && context.cluster.ownsCell(request.map, request.home))
                deliverOutdoorSummon(request);
        }
        catch (DatabaseException error)
            warning!"map %s: could not save outdoor object work for %s: %s"(request.map, entry, error.msg);
        return stored;
    }

    private void placeScriptCreature(Map map, const ref DbScriptStep step, Position at, ulong source, ulong target,
        DbScriptType type, ushort from = 0, bool forwarded = false, OutdoorScriptStep* planned = null)
    {
        import dmangos.serialization : serialize;
        import dmangos.world.core.grid : cellKeyAt;
        import dmangos.world.instances.scripthost : toHex;

        if (!context.canWrite() || step.datalong !in context.worldData.creatureTemplates
            || !context.clientData.isValidMapCoord(map.id, at.x, at.y, at.z, at.orientation))
            return;
        const relay = step.dataint[3] > 0 ? context.worldData.dbScripts.summonRelays.get(cast(uint) step.dataint[3], 0) : 0;
        const payload = ScriptSummonPayload(step.datalong, step.datalong2, relay, at, source, target);
        if (!map.instanceId && context.cluster.regionOwnerAround !is null)
        {
            const owner = context.cluster.regionOwnerAround(map.id, at, 0);
            if (owner != context.nodeId)
            {
                if (planned !is null)
                {
                    ByteWriter state;
                    serialize(state, payload);
                    planned.forwards ~= OutdoorSummonRequest(map: map.id, home: cellKeyAt(at.x, at.y),
                        state: toHex(state.data));
                }
                else if (owner && owner != from && !forwarded && sendScriptCreatureStep !is null)
                {
                    const message = ScriptCreatureStep(context.nextGameplaySequence(), source, source, target, map.id, step.id,
                        step.fingerprint, context.fleet.transportNow(), cast(ubyte) type, from != 0, at.x, at.y, at.z, at.orientation);
                    sendScriptCreatureStep(owner, message);
                }
                return;
            }
        }
        auto spawn = prepareScriptCreature(map, payload);
        if (spawn.creature is null)
            return;
        if (planned is null)
            publishScriptCreature(map, spawn);
        else
            stageScriptCreature(map, spawn, *planned);
    }

    private ScriptCreatureSpawn prepareScriptCreature(Map map, const ref ScriptSummonPayload payload)
    {
        import dmangos.world.creatures.creature : TempSpawnType;

        const lifetime = payload.duration ? TempSpawnType.timedOutOfCombatOrDead : TempSpawnType.dead;
        auto creature = context.summons.prepareCreatureSummon(map, payload.entry, payload.at, lifetime, payload.duration,
            payload.source);
        return ScriptCreatureSpawn(creature, payload.relay, payload.target);
    }

    private void stageScriptCreature(Map map, ScriptCreatureSpawn spawn, ref OutdoorScriptStep planned)
    {
        scope (failure) spawn.creature.ai.releaseBehaviour();
        spawn.checkpoint = context.recovery.outdoorCreatureCheckpoint(spawn.creature);
        if (spawn.checkpoint.actor && spawn.relay)
            if (auto steps = context.worldData.dbScripts.steps(DbScriptType.relay, spawn.relay))
            {
                auto run = new ScriptRun(DbScriptType.relay, spawn.relay, map.id, 0, spawn.creature.guid, spawn.target, steps);
                run.home = spawn.checkpoint.home;
                run.anchor = spawn.creature.guid;
                trackOutdoorScript(run, force: true);
                run.outdoorSaved = true;
                spawn.relayRun = run;
                planned.relayCheckpoints ~= outdoorScriptState(run, map);
            }
        planned.summons ~= spawn;
    }

    private void publishScriptCreature(Map map, ScriptCreatureSpawn summon)
    {
        if (summon.checkpoint.actor)
            context.recovery.outdoorQuestActors[summon.creature.guid] = summon.checkpoint;
        context.summons.publishCreatureSummon(map, summon.creature);
        if (!summon.checkpoint.actor)
            context.recovery.checkpointOutdoorCreature(summon.creature, immediate: true);
        if (summon.relayRun !is null)
            scriptRuns ~= summon.relayRun;
        else if (summon.relay)
            startScript(DbScriptType.relay, summon.relay, map, summon.creature.guid, summon.target);
    }

    /// The game objects a script spawned whose time is up, gone again.
    package(dmangos.world) void scriptedGameObjectsDue()
    {
        const now = context.unixTime;
        GameObjectOnMap[] due;
        foreach (key, at; scriptedGameObjects)
            if (at <= now)
                due ~= key;
        foreach (key; due)
        {
            scriptedGameObjects.remove(key);
            if (key.map.findObject(key.guid) !is null)
                key.map.removeObject(key.guid);
        }
    }

    /// `executeScriptCommand`'s `openDoor` and `closeDoor`.
    private void openDoorCommand(ScriptCall call)
    {
        with (call)
        {
            import dmangos.world.objects : highGuidOf, HighGuid;

            const guid = step.datalong ? scriptGameObjectGuid(step.datalong, map.id)
                : highGuidOf(source.guid) == HighGuid.gameObject ? source.guid : target.guid;
            scriptOpenable(map, guid, step.datalong2, step.command == ScriptCommand.openDoor, planned);
            return;
        }
    }

    /// `executeScriptCommand`'s `despawnSelf`.
    private void despawnSelfCommand(ScriptCall call)
    {
        with (call)
        {
            auto who = target.creature !is null ? target.creature : creature;
            if (who !is null && who.ai !is null)
            {
                who.ai.scriptDespawn(step.datalong);
                map.wake(who.guid);
            }
            return;
        }
    }
}
