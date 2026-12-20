/**
 * `MemoryWorldDatabase`, the tests' `WorldDatabase`: what a realm's world and its scripts keep across restarts, and
 * what a cluster's nodes share. Mixed into that class, these use its tables and its module's imports
 * (`dmangos.world.data.database.memory`).
 */
module dmangos.world.data.database.memoryworldstate;

/// `WorldStateStore` in memory.
package mixin template MemoryWorldStateStore()
{
    string worldState(uint id) { return worldStateRows.get(id, null); }
    string lockedWorldState(uint id) { return worldState(id); }
    void saveWorldState(uint id, string data) { worldStateRows[id] = data; }
    ushort[] gameEventStatus() { return gameEventStatusRows.keys; }
    void setGameEventStatus(ushort event, bool on)
    {
        if (on)
            gameEventStatusRows[event] = true;
        else
            gameEventStatusRows.remove(event);
    }
    void saveCreatureRespawn(uint spawnGuid, long respawnTime)
    {
        if (respawnTime)
        {
            creatureRespawns[spawnGuid] = respawnTime;
            pockets.remove([0, spawnGuid]);
        }
        else
            creatureRespawns.remove(spawnGuid);
    }
    long[uint] loadCreatureRespawns() { return creatureRespawns.dup; }

    CreaturePoolState[uint] loadCreaturePoolStates(uint realm) { return creaturePoolStates.get(realm, null).dup; }

    bool updateCreaturePoolState(uint realm, uint pool, ulong revision, uint spawn, long due,
        const InstanceCorpseRecord corpse = InstanceCorpseRecord.init)
    {
        auto states = realm in creaturePoolStates;
        const previous = states is null ? null : pool in *states;
        if ((previous is null ? 0 : previous.revision) != revision)
            return false;
        creaturePoolStates[realm][pool] = CreaturePoolState(spawn, due, revision + 1);
        if (due)
            pockets.remove([0, spawn]);
        if (corpse.spawn)
            saveInstanceCorpse(corpse, 0);
        return true;
    }

    GameObjectPoolState[uint] loadGameObjectPoolStates(uint realm)
    {
        GameObjectPoolState[uint] copies;
        foreach (pool, state; gameObjectPoolStates.get(realm, null))
            copies[pool] = GameObjectPoolState(state.revision, state.placements.dup);
        return copies;
    }

    bool updateGameObjectPoolState(uint realm, uint pool, const ref GameObjectPoolState state, uint exhaustedChest = 0)
    {
        if (gameObjectPoolStates.get(realm, null).get(pool, GameObjectPoolState.init).revision != state.revision)
            return false;
        gameObjectPoolStates[realm][pool] = GameObjectPoolState(state.revision + 1, state.placements.dup);
        if (exhaustedChest)
        {
            import std.algorithm.mutation : remove;

            instanceRows.chests = instanceRows.chests.remove!(row => row.instance == 0 && row.spawn == exhaustedChest);
        }
        return true;
    }

    void saveInstanceChest(const InstanceChestRecord chest)
    {
        foreach (ref row; instanceRows.chests)
            if (row.instance == chest.instance && row.spawn == chest.spawn)
            {
                row = chest;
                return;
            }
        instanceRows.chests ~= chest;
    }

    InstanceChestRecord[] loadOutdoorChests()
    {
        return instanceRows.chests.filter!(row => !row.instance).array;
    }

    InstanceChestRecord loadOutdoorChest(uint spawn)
    {
        foreach (ref row; instanceRows.chests)
            if (!row.instance && row.spawn == spawn)
                return row;
        return InstanceChestRecord.init;
    }

    void finishOutdoorChest(uint spawn, long respawnAt)
    {
        saveGameObjectRespawn(spawn, respawnAt);
        deleteOutdoorChest(spawn);
    }

    void finishScriptedOutdoorChest(uint realm, ulong actor, uint spawn)
    {
        deleteOutdoorChest(spawn);
        deleteQuestActor(realm, actor);
    }

    private void deleteOutdoorChest(uint spawn)
    {
        import std.algorithm.mutation : remove;

        instanceRows.chests = instanceRows.chests.remove!(row => row.instance == 0 && row.spawn == spawn);
    }

    void saveInstanceCorpse(const InstanceCorpseRecord corpse, long respawnAt)
    {
        if (respawnAt)
        {
            if (corpse.instance)
                saveInstanceRespawn(gameObject: false, corpse.spawn, corpse.instance, respawnAt);
            else
                saveCreatureRespawn(corpse.spawn, respawnAt);
        }
        foreach (ref row; instanceRows.corpses)
            if (row.instance == corpse.instance && row.spawn == corpse.spawn)
            {
                row = corpse;
                return;
            }
        instanceRows.corpses ~= corpse;
    }

    void deleteInstanceCorpse(uint instance, uint spawn)
    {
        import std.algorithm.mutation : remove;

        instanceRows.corpses = instanceRows.corpses.remove!(r => r.instance == instance && r.spawn == spawn);
    }

    void purgeExpiredOutdoorCorpses(long before)
    {
        import std.algorithm.mutation : remove;

        instanceRows.corpses = instanceRows.corpses.remove!(r => !r.instance && r.expiresAt < before);
    }

    InstanceCorpseRecord[] loadOutdoorCorpses()
    {
        return instanceRows.corpses.filter!(row => !row.instance).array;
    }

    PickpocketRecord loadPickpocket(uint instance, uint spawn)
    {
        return pockets.get([instance, spawn], PickpocketRecord.init);
    }

    void savePickpocket(const PickpocketRecord pocket)
    {
        pockets[[pocket.instance, pocket.spawn]] = pocket;
    }
    void saveGameObjectRespawn(uint spawnGuid, long respawnTime)
    {
        if (respawnTime)
            gameObjectRespawns[spawnGuid] = respawnTime;
        else
            gameObjectRespawns.remove(spawnGuid);
    }
    long[uint] loadGameObjectRespawns() { return gameObjectRespawns.dup; }
}

/// `ScriptStateStore` in memory.
package mixin template MemoryScriptStateStore()
{
    PartySummonCheckpoint loadPartySummonOffer(uint player)
    {
        return partySummonOffers.get(player, PartySummonCheckpoint.init);
    }

    bool publishPartySummonOffer(uint player, ulong sequence, string state)
    {
        if (loadPartySummonOffer(player).sequence >= sequence)
            return false;
        partySummonOffers[player] = PartySummonCheckpoint(sequence, state);
        return true;
    }

    bool consumePartySummonOffer(uint player, ulong sequence)
    {
        auto offer = player in partySummonOffers;
        if (offer is null || offer.sequence != sequence || !offer.state.length)
            return false;
        offer.state = null;
        return true;
    }

    void deletePartySummonOffer(uint player) { partySummonOffers.remove(player); }

    OutdoorScriptCheckpoint[] loadOutdoorScripts(uint realm)
    {
        OutdoorScriptCheckpoint[] scripts;
        foreach (origin; outdoorScripts.get(realm, null))
            foreach (script; origin.byValue)
            {
                script.waitingForSummons = outdoorSummonsPending(realm, script.origin, script.sequence);
                scripts ~= script;
            }
        return scripts;
    }

    bool beginOutdoorScript(uint realm, const ref OutdoorScriptCheckpoint script)
    {
        auto scripts = &outdoorScripts.require(realm, null).require(script.origin, null);
        if (script.sequence in *scripts)
            return false;
        (*scripts)[script.sequence] = script;
        return true;
    }

    bool advanceOutdoorScript(uint realm, ushort origin, ulong sequence, uint cursor, bool finished,
        const(OutdoorQuestUpdate)[] updates = null, const(QuestActorCheckpoint)[] summons = null,
        const(OutdoorScriptCheckpoint)[] relays = null, const(OutdoorSummonRequest)[] forwards = null,
        const(OutdoorWorldState)[] worldStates = null, const(ScriptQuestCredit)[] credits = null)
    {
        auto scripts = origin in outdoorScripts.get(realm, null);
        if (scripts is null)
            return false;
        auto script = sequence in *scripts;
        if (script is null || script.cursor != cursor)
            return false;
        checkSummonRelays(realm, relays);
        if (finished)
            (*scripts).remove(sequence);
        else
            ++script.cursor;
        foreach (ref update; updates)
            saveQuestStatus(update.player, update.quests);
        foreach (ref summon; summons)
            saveQuestActor(realm, summon);
        foreach (ref relay; relays)
            beginOutdoorScript(realm, relay);
        foreach (ref request; forwards)
            outdoorSummons[realm] ~= request;
        foreach (ref state; worldStates)
            saveOutdoorWorldState(realm, state);
        foreach (ref credit; credits)
            enqueueScriptQuestCredit(realm, credit);
        return true;
    }

    bool enqueueScriptQuestCredit(uint realm, const ref ScriptQuestCredit credit)
    {
        const ulong[3] key = [realm, credit.origin, credit.sequence];
        scriptCredits.require(key, StoredScriptCredit(credit));
        return true;
    }

    ScriptQuestCredit[] pendingScriptQuestCredits(uint realm)
    {
        import std.algorithm.sorting : sort;
        ScriptQuestCredit[] pending;
        foreach (key, ref row; scriptCredits)
            if (key[0] == realm && !row.applied)
                pending ~= row.credit;
        pending.sort!((a,b) => a.sequence < b.sequence);
        return pending;
    }

    bool consumeScriptQuestCredit(uint realm, const ref ScriptQuestCredit credit, const(QuestStatus)[] quests)
    {
        const ulong[3] key = [realm, credit.origin, credit.sequence];
        auto row = key in scriptCredits;
        if (row is null || row.applied || row.credit.player != credit.player || row.credit.kind != credit.kind
                || row.credit.quest != credit.quest || row.credit.rewarder != credit.rewarder)
            return false;
        saveQuestStatus(cast(uint) credit.player, quests);
        row.applied = true;
        return true;
    }

    OutdoorWorldState[] loadOutdoorWorldStates(uint realm)
    {
        return outdoorWorldStates.get(realm, null).values;
    }

    void saveOutdoorWorldState(uint realm, const ref OutdoorWorldState state)
    {
        outdoorWorldStates[realm][(ulong(state.map) << 32) | state.id] = state;
    }

    private void checkSummonRelays(uint realm, const(OutdoorScriptCheckpoint)[] relays)
    {
        foreach (ref relay; relays)
            if (relay.sequence in outdoorScripts.get(realm, null).get(relay.origin, null))
                throw new DatabaseException("summon relay checkpoint already exists");
    }

    OutdoorSummonRequest[] loadOutdoorSummons(uint realm)
    {
        auto requests = outdoorSummons.get(realm, null).dup;
        foreach (ref request; requests)
            request.checkpoint = questActors.get(realm, null).get(request.actor, QuestActorCheckpoint.init);
        return requests;
    }

    bool enqueueOutdoorSummon(uint realm, const ref OutdoorSummonRequest request)
    {
        import std.algorithm.searching : any;

        if (!outdoorSummons.get(realm, null).any!(r => r.sameRequest(request)))
            outdoorSummons[realm] ~= request;
        return true;
    }

    bool outdoorSummonsPending(uint realm, ushort origin, ulong sequence)
    {
        import std.algorithm.searching : any;

        return outdoorSummons.get(realm, null).any!(r => r.origin == origin && r.sequence == sequence);
    }

    bool commitOutdoorSummon(uint realm, const ref OutdoorSummonRequest request,
        const ref QuestActorCheckpoint actor, const(OutdoorScriptCheckpoint)[] relays, uint chest = 0)
    {
        foreach (ref pending; outdoorSummons.get(realm, null))
            if (pending.sameRequest(request) && !pending.actor)
            {
                checkSummonRelays(realm, relays);
                pending.actor = actor.actor;
                if (chest)
                    deleteOutdoorChest(chest);
                saveQuestActor(realm, actor);
                foreach (ref relay; relays)
                    beginOutdoorScript(realm, relay);
                return true;
            }
        return false;
    }

    bool commitOutdoorDespawn(uint realm, const ref OutdoorSummonRequest request, ulong actor, uint chest = 0,
        long respawnAt = 0)
    {
        import dmangos.world.objects : counterOf;

        foreach (ref pending; outdoorSummons.get(realm, null))
            if (pending.sameRequest(request) && !pending.actor)
            {
                pending.actor = actor;
                if (chest)
                    deleteOutdoorChest(chest);
                deleteQuestActor(realm, actor);
                if (respawnAt)
                    saveGameObjectRespawn(counterOf(actor), respawnAt);
                return true;
            }
        return false;
    }

    bool retireOutdoorSummon(uint realm, const ref OutdoorSummonRequest request)
    {
        import std.algorithm.mutation : remove;
        import std.algorithm.searching : countUntil;

        if (auto requests = realm in outdoorSummons)
        {
            const index = (*requests).countUntil!(r => r.sameRequest(request) && r.actor == request.actor);
            if (index >= 0)
            {
                *requests = (*requests).remove(cast(size_t) index);
                return true;
            }
        }
        return false;
    }

    QuestActorCheckpoint[] loadQuestActors(uint realm) { return questActors.get(realm, null).values; }
    void saveQuestActor(uint realm, const QuestActorCheckpoint actor) { questActors[realm][actor.actor] = actor; }
    void deleteQuestActor(uint realm, ulong actor)
    {
        if (auto actors = realm in questActors)
            (*actors).remove(actor);
    }
}

/// `ClusterStore` in memory.
package mixin template MemoryClusterStore()
{
    ServiceCheckpoint loadServiceCheckpoint(ServiceKind kind, uint realm)
    {
        import std.algorithm.searching : canFind;

        assert(checkpointedServices.canFind(kind), "no checkpoint table for this service"); // as the database's
        return serviceCheckpoints.get(kind, null).get(realm, ServiceCheckpoint.init);
    }

    bool saveServiceCheckpoint(ServiceKind kind, uint realm, const ref ServiceCheckpoint checkpoint)
    {
        if (loadServiceCheckpoint(kind, realm).revision != checkpoint.revision)
            return false;
        serviceCheckpoints[kind][realm] = checkpoint;
        ++serviceCheckpoints[kind][realm].revision;
        return true;
    }
    ulong reserveGameplaySequences(uint realm, ushort node, ulong floor, uint count)
    {
        import std.algorithm.comparison : max;
        auto first = max(gameplayReserved.get(realm, null).get(node, 0), floor) + 1;
        gameplayReserved[realm][node] = first + count - 1;
        return first;
    }
    Nullable!ulong reserveTemporaryCounters(uint realm, uint count)
    {
        const first = temporaryCounters.get(realm, 0);
        temporaryCounters[realm] = first + count;
        return nullable!ulong(first);
    }
}
