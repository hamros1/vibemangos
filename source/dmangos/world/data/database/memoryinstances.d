/**
 * `MemoryWorldDatabase`, the tests' `WorldDatabase`: dungeon instances and the binds to them. Mixed into that class,
 * these use its tables and its module's imports (`dmangos.world.data.database.memory`).
 */
module dmangos.world.data.database.memoryinstances;

/// `InstanceStore` in memory.
package mixin template MemoryInstanceStore()
{
    long[uint] loadRaidResets() { return raidResetRows.dup; }
    void saveRaidReset(uint map, long time) { raidResetRows[map] = time; }
    InstanceRecords loadInstances() { return instanceRows; }
    void saveInstance(uint id, uint map, long resetTime, ubyte d)
    {
        // as the database's REPLACE does: one row an id, its data gone
        instanceRows.instances = instanceRows.instances.filter!(r => r.id != id).array
            ~ InstanceRecord(id, map, resetTime, null, isTbc ? d : 0);
    }
    void saveTitanRune(const TitanRuneRecord r) { instanceRows.titanRunes = instanceRows.titanRunes.filter!(o => o.instance != r.instance).array ~ r; }
    void saveInstanceData(uint id, string data)
    {
        foreach (ref r; instanceRows.instances)
            if (r.id == id)
                r.data = data;
    }

    void saveInstanceRewards(uint id, string data, const(InstanceChestRecord)[] chests)
    {
        saveInstanceData(id, data);
        foreach (ref chest; chests)
            saveInstanceChest(chest);
    }
    DungeonFightCheckpoint[] loadDungeonFights(uint instance) { return dungeonFights.get(instance, null).values; }
    void saveDungeonFight(uint instance, const DungeonFightCheckpoint fight) { dungeonFights[instance][fight.spawn] = fight; }
    void deleteDungeonFight(uint instance, uint spawn)
    {
        if (auto fights = instance in dungeonFights)
            (*fights).remove(spawn);
    }

    uint instanceMapOf(uint id)
    {
        foreach (ref r; instanceRows.instances)
            if (r.id == id)
                return r.map;
        return uint.max;
    }

    uint[uint] instanceBindsOf(uint player)
    {
        uint[uint] binds;
        foreach (ref b; instanceRows.binds)
            if (!b.group && b.owner == player)
            {
                const m = instanceMapOf(b.instance);
                if (m != uint.max)
                    binds[m] = b.instance;
            }
        return binds;
    }
    void deleteInstance(uint id)
    {
        instanceRows.instances = instanceRows.instances.filter!(r => r.id != id).array;
        instanceRows.binds = instanceRows.binds.filter!(b => b.instance != id).array;
        instanceRows.respawns = instanceRows.respawns.filter!(r => r.instance != id).array;
        instanceRows.chests = instanceRows.chests.filter!(r => r.instance != id).array;
        instanceRows.corpses = instanceRows.corpses.filter!(r => r.instance != id).array;
        instanceRows.extensions = instanceRows.extensions.filter!(r => r.instance != id).array;
        instanceRows.titanRunes = instanceRows.titanRunes.filter!(r => r.instance != id).array;
        dungeonFights.remove(id);
        foreach (key; pockets.keys)
            if (key[0] == id)
                pockets.remove(key);
    }

    bool instanceLimitReached(uint account, uint instance, long now)
    {
        import dmangos.world.core.context : tooManyInstances, withinTheHour;

        return tooManyInstances(withinTheHour(instanceEntries.get(account, null), now), instance);
    }

    bool admitInstance(uint account, uint instance, long now)
    {
        import std.algorithm.searching : canFind;
        import dmangos.world.core.context : InstanceEntry, tooManyInstances, withinTheHour;

        assert(instance);
        auto recent = withinTheHour(instanceEntries.get(account, null), now);
        if (tooManyInstances(recent, instance))
            return false;
        if (!recent.canFind!(e => e.instance == instance))
            recent ~= InstanceEntry(instance, now);
        instanceEntries[account] = recent;
        return true;
    }
    void saveInstanceBind(bool group, uint owner, uint instance, bool permanent)
    {
        // as the database's REPLACE does: one row an owner and instance
        instanceRows.binds = instanceRows.binds.filter!(b => b.group != group || b.owner != owner
            || b.instance != instance).array ~ InstanceBindRecord(group, owner, instance, permanent);
    }
    void saveInstanceRespawn(bool gameObject, uint spawnGuid, uint instance, long until)
    {
        instanceRows.respawns ~= InstanceRespawnRecord(gameObject, spawnGuid, instance, until);
        if (!gameObject)
            pockets.remove([instance, spawnGuid]);
    }
    void deleteInstanceRespawn(uint spawnGuid, uint instance)
    {
        import std.algorithm.mutation : remove;

        instanceRows.respawns = instanceRows.respawns.remove!(r => !r.gameObject && r.spawnGuid == spawnGuid
            && r.instance == instance);
    }
    void deleteInstanceBind(uint guid, uint instance)
    {
        instanceRows.binds = instanceRows.binds.filter!(b => b.group || b.owner != guid || b.instance != instance).array;
        static if (isWotlk)
            saveBindExtension(guid, instance, 0);
    }
    void saveBindExtension(uint guid, uint instance, ubyte state)
    {
        instanceRows.extensions = instanceRows.extensions.filter!(r => r.guid != guid || r.instance != instance).array
            ~ (state ? [BindExtensionRecord(guid, instance, state)] : null);
    }
    void deleteGroupInstanceBinds(uint instance)
    {
        instanceRows.binds = instanceRows.binds.filter!(b => !b.group || b.instance != instance).array;
    }
}
