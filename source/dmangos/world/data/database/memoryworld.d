/**
 * `MemoryWorldDatabase`, the tests' `WorldDatabase`: the world database's spawns and templates that change while
 * running. Mixed into that class, these use its tables and its module's imports
 * (`dmangos.world.data.database.memory`).
 */
module dmangos.world.data.database.memoryworld;

/// `SpawnStore` in memory.
package mixin template MemorySpawnStore()
{
    uint createCreatureSpawn(const ref CreatureSpawn spawn)
    {
        CreatureSpawn row = spawn;
        while (++lastCreatureSpawn in creatureSpawnRows) {}
        row.guid = lastCreatureSpawn;
        insertCreatureSpawn(row);
        return row.guid;
    }
    Nullable!CreatureSpawn savedCreatureSpawn(uint guid)
    {
        if (auto row = guid in creatureSpawnRows)
            return nullable(*row);
        return Nullable!CreatureSpawn.init;
    }

    bool saveSpawnWaypoints(uint spawn, MotionType mode, const(WaypointNode)[] nodes)
    {
        auto creature = spawn in creatureSpawnRows;
        if (creature is null)
            return false;
        creature.movementType = mode;
        waypointRows[spawn] = nodes.dup;
        return true;
    }

    bool saveGmSpawnLink(uint follower, const ref CreatureLink link)
    {
        if (!follower || follower == link.masterGuid || follower !in creatureSpawnRows
            || (link.masterGuid && (link.masterGuid !in creatureSpawnRows
                || creatureSpawnRows[link.masterGuid].map != creatureSpawnRows[follower].map)))
            return false;
        bool[uint] visited;
        for (uint next = link.masterGuid; next; next = gmSpawnLinks.get(next, CreatureLink.init).masterGuid)
        {
            if (next == follower || next in visited)
                return false;
            visited[next] = true;
        }
        gmSpawnLinks[follower] = link;
        return true;
    }

    bool addGmNpcSpell(uint list, uint spell, int target, uint repeatMs) { return false; }
    bool setGmTransportPeriod(uint entry, uint period) { return false; }

    CreatureSpawn[] savedCreatureSpawnsAfter(uint guid)
    {
        CreatureSpawn[] spawns;
        foreach (id, ref row; creatureSpawnRows)
            if (id > guid && row.entry)
                spawns ~= row;
        return spawns;
    }
    void insertCreatureSpawn(const ref CreatureSpawn s) { creatureSpawnRows[s.guid] = s; }
    void deleteCreatureSpawn(uint guid) { creatureSpawnRows.remove(guid); }
    bool eraseSavedSpawn(uint guid, bool gameObject)
    {
        if (gameObject)
            deleteGameObjectSpawn(guid);
        else
            deleteCreatureSpawn(guid);
        return true;
    }
    bool updateCreatureSpawn(const ref CreatureSpawn spawn)
    {
        if (auto row = spawn.guid in creatureSpawnRows)
        {
            *row = spawn;
            markWorldCatalogReload(WorldCatalogKey(WorldCatalog.creatureSpawn, spawn.guid));
            return true;
        }
        return false;
    }
    uint createGameObjectSpawn(const ref GameObjectSpawn spawn)
    {
        GameObjectSpawn row = spawn;
        while (++lastGameObjectSpawn in gameObjectSpawnRows) {}
        row.guid = lastGameObjectSpawn;
        insertGameObjectSpawn(row);
        return row.guid;
    }
    bool updateGameObjectPlacement(const ref GameObjectSpawn spawn)
    {
        auto row = spawn.guid in gameObjectSpawnRows;
        if (row is null)
            return false;
        row.x = spawn.x;
        row.y = spawn.y;
        row.z = spawn.z;
        row.orientation = spawn.orientation;
        row.rotation = spawn.rotation;
        return true;
    }
    Nullable!GameObjectSpawn savedGameObjectSpawn(uint guid)
    {
        if (auto row = guid in gameObjectSpawnRows)
            return nullable(*row);
        return Nullable!GameObjectSpawn.init;
    }
    GameObjectSpawn[] savedGameObjectSpawnsAfter(uint guid)
    {
        GameObjectSpawn[] spawns;
        foreach (id, ref row; gameObjectSpawnRows)
            if (id > guid && row.entry)
                spawns ~= row;
        return spawns;
    }
    GameObjectSpawn[] savedGameObjectSpawnsOnMap(uint map)
    {
        GameObjectSpawn[] spawns;
        foreach (ref row; gameObjectSpawnRows)
            if (row.map == map)
                spawns ~= row;
        return spawns;
    }
    void insertGameObjectSpawn(const ref GameObjectSpawn s) { gameObjectSpawnRows[s.guid] = s; }
    void deleteGameObjectSpawn(uint guid) { gameObjectSpawnRows.remove(guid); }
}

/// `TemplateStore` in memory.
package mixin template MemoryTemplateStore()
{
    LookupResult[] lookup(LookupTable table, string text, uint limit)
    {
        import std.algorithm.searching : canFind;
        LookupResult[] found;
        foreach (row; lookupRows.get(table, null))
            if (found.length < limit && row.name.toLower.canFind(text.toLower))
                found ~= row;
        return found;
    }

    void addTeleport(const GameTele tele)
    {
        teleportRows ~= tele;
        markWorldCatalogReload(WorldCatalogKey(WorldCatalog.teleports, 0));
    }

    bool deleteTeleport(string name)
    {
        import std.algorithm.mutation : remove;

        const before = teleportRows.length;
        teleportRows = teleportRows.remove!(t => t.name == name);
        if (teleportRows.length == before)
            return false;
        markWorldCatalogReload(WorldCatalogKey(WorldCatalog.teleports, 0));
        return true;
    }

    AreaTriggerTeleport[] loadAreaTriggerTeleports()
    {
        return areaTriggerRows.dup;
    }

    string[string] loadScriptTunables()
    {
        return tunableRows.dup;
    }

    GameTele[] loadTeleports()
    {
        return teleportRows.dup;
    }

    WorldCatalogVersion[] worldCatalogVersions()
    {
        WorldCatalogVersion[] versions;
        foreach (key, revision; savedCatalogVersions)
            versions ~= WorldCatalogVersion(key, revision, pending: false);
        return versions;
    }

    void markWorldCatalogReload(WorldCatalogKey key)
    {
        ++savedCatalogVersions.require(key, 0);
    }

    VendorItem[] loadVendorItems(uint entry)
    {
        VendorItem[] result;
        foreach (ref row; vendorRows)
            if (row[0] == entry)
                result ~= VendorItem(row[1], 0, 0, cast(uint) result.length, 0);
        return result;
    }

    uint[] loadCreatureQuestRelations(bool start, uint entry)
    {
        uint[] quests;
        foreach (ref row; questRelationRows)
            if (row[0] == uint(start) && row[1] == entry)
                quests ~= row[2];
        return quests;
    }

    Nullable!float loadCreatureScale(uint entry)
    {
        if (auto scale = entry in creatureScales)
            return nullable(*scale);
        return Nullable!float.init;
    }
    void insertQuestRelation(bool start, uint entry, uint quest)
    {
        questRelationRows ~= [start, entry, quest];
        markWorldCatalogReload(WorldCatalogKey(start ? WorldCatalog.questStarter : WorldCatalog.questFinisher, entry));
    }
    void deleteQuestRelation(bool start, uint entry, uint quest)
    {
        import std.algorithm.mutation : remove;

        questRelationRows = questRelationRows.remove!(r => r == [uint(start), entry, quest]);
        markWorldCatalogReload(WorldCatalogKey(start ? WorldCatalog.questStarter : WorldCatalog.questFinisher, entry));
    }
    Nullable!(uint[5]) loadCreatureLook(uint entry)
    {
        if (auto look = entry in creatureLooks)
            return nullable(*look);
        return Nullable!(uint[5]).init;
    }
    bool updateCreatureLook(uint entry, uint faction, uint model)
    {
        creatureLooks[entry] = [faction, model, 0, 0, 0];
        markWorldCatalogReload(WorldCatalogKey(WorldCatalog.creatureLook, entry));
        return true;
    }
    void updateCreatureScale(uint entry, float scale)
    {
        creatureScales[entry] = scale;
        markWorldCatalogReload(WorldCatalogKey(WorldCatalog.creatureScale, entry));
    }

    bool insertTrainerLesson(uint entry, uint spell, uint cost, ubyte requiredLevel)
    {
        const key = (ulong(entry) << 32) | spell;
        if (key in trainerLessonRows)
            return false;
        trainerLessonRows[key] = [spell, cost, requiredLevel];
        markWorldCatalogReload(WorldCatalogKey(WorldCatalog.trainer, entry));
        return true;
    }

    TrainerSpell[] loadTrainerLessons(uint entry,
        const SpellData spells)
    {
        import dmangos.world.creatures.npcdata : TrainerSpell, trainerLesson;

        TrainerSpell[] result;
        foreach (key, lesson; trainerLessonRows)
            if (key >> 32 == entry)
                result ~= trainerLesson(spells, lesson[0], lesson[1], lesson[2]);
        return result;
    }
    QuestData loadQuestCatalog() { return questCatalog; }
    QuestData reloadQuestCatalog()
    {
        if (questCatalog !is null)
            markWorldCatalogReload(WorldCatalogKey(WorldCatalog.quests, 0));
        return questCatalog;
    }

    void insertVendorItem(uint entry, uint item)
    {
        vendorRows ~= [entry, item];
        markWorldCatalogReload(WorldCatalogKey(WorldCatalog.vendor, entry));
    }
    void deleteVendorItem(uint entry, uint item)
    {
        import std.algorithm.mutation : remove;

        vendorRows = vendorRows.remove!(r => r == [entry, item]);
        markWorldCatalogReload(WorldCatalogKey(WorldCatalog.vendor, entry));
    }
}
