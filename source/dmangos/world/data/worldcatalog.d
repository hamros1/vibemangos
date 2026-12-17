/// Versions of world catalog rows that a GM can change while workers are online.
module dmangos.world.data.worldcatalog;

import dmangos.mysql : MySqlConnection;

enum WorldCatalog : ubyte
{
    vendor = 1,
    questStarter,
    questFinisher,
    creatureScale,
    teleports,
    quests,
    trainer,
    creatureSpawn,  /// a `creature` row (its entry: the spawn's guid), edited by a game master
    creatureLook,   /// a `creature_template`'s faction and models
    tunables,       /// `script_tunable`: the scripts' numbers
}

struct WorldCatalogKey
{
    WorldCatalog catalog;
    uint entry;
}

struct WorldCatalogVersion
{
    WorldCatalogKey key;
    ulong revision;
    bool pending;
}

/// World data can be shared by several realms. Keep the revisions beside those rows.
struct WorldCatalogJournal
{
    private MySqlConnection world;
    private bool ready;

    this(MySqlConnection world)
    {
        this.world = world;
    }

    private void prepare()
    {
        if (ready)
            return;
        world.execute!("CREATE TABLE IF NOT EXISTS dmangos_world_catalog ("
            ~ "catalog TINYINT UNSIGNED NOT NULL, entry INT UNSIGNED NOT NULL, revision BIGINT UNSIGNED NOT NULL, "
            ~ "pending INT UNSIGNED NOT NULL DEFAULT 0, "
            ~ "PRIMARY KEY (catalog, entry)) ENGINE=InnoDB")();
        ready = true;
    }

    WorldCatalogVersion[] current()
    {
        prepare();
        WorldCatalogVersion[] versions;
        foreach (row; world.query!"SELECT catalog, entry, revision, pending FROM dmangos_world_catalog"())
        {
            const kind = cast(WorldCatalog) row.get!ubyte(0);
            if (kind >= WorldCatalog.min && kind <= WorldCatalog.max)
                versions ~= WorldCatalogVersion(WorldCatalogKey(kind, row.get!uint(1)), row.get!ulong(2),
                    row.get!uint(3) != 0);
        }
        return versions;
    }

    /// The original world tables use MyISAM. Workers keep watching an edit that was interrupted
    /// between changing its world row and recording completion. An update that fails is complete
    /// too: workers reload once for whatever it changed, then stop watching.
    void change(WorldCatalogKey key, scope void delegate() update = null)
    {
        prepare();
        const pending = update is null ? 0u : 1u;
        world.execute!("INSERT INTO dmangos_world_catalog (catalog, entry, revision, pending) VALUES (?, ?, 1, ?) "
            ~ "ON DUPLICATE KEY UPDATE revision = revision + 1, pending = pending + VALUES(pending)")(
                ubyte(key.catalog), key.entry, pending);
        if (update is null)
            return;
        try
            update();
        catch (Exception failure)
        {
            // Best effort: when the world database itself is gone, the edit stays pending as after a crash.
            try
                complete(key);
            catch (Exception)
            {
            }
            throw failure;
        }
        complete(key);
    }

    private void complete(WorldCatalogKey key)
    {
        world.execute!("UPDATE dmangos_world_catalog SET revision = revision + 1, pending = pending - 1 "
            ~ "WHERE catalog = ? AND entry = ? AND pending > 0")(ubyte(key.catalog), key.entry);
    }
}

/**
 * What a node has loaded of the world catalogs: every five seconds (on a cluster member) the journal's versions are
 * read, and a catalog another node's staff changed is loaded again (`WorldCatalogJournal`).
 */
struct CatalogFollower
{
    import core.time : MonoTime;
    import dmangos.world.core.context : WorldContext;

    private MonoTime nextPoll;
    private ulong[WorldCatalogKey] loaded; // the revision loaded of each

    /// Each tick: the changed catalogs of `world` loaded again.
    void poll(WorldContext world, MonoTime now)
    {
        import core.time : seconds;
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;

        if (!world.config.cluster.nodeId || now < nextPoll)
            return;
        nextPoll = now + 5.seconds;
        try
        {
            foreach (ref version_; world.database.worldCatalogVersions())
            {
                const key = version_.key;
                if (!version_.pending && loaded.get(key, 0) == version_.revision)
                    continue;
                final switch (key.catalog)
                {
                case WorldCatalog.vendor:
                    world.worldData.npcs.vendors[key.entry] = world.database.loadVendorItems(key.entry);
                    break;
                case WorldCatalog.questStarter:
                    world.worldData.quests.creatureStarts[key.entry] = world.database.loadCreatureQuestRelations(start: true, key.entry);
                    break;
                case WorldCatalog.questFinisher:
                    world.worldData.quests.creatureEnds[key.entry] = world.database.loadCreatureQuestRelations(start: false, key.entry);
                    break;
                case WorldCatalog.creatureScale:
                    const scale = world.database.loadCreatureScale(key.entry);
                    if (!scale.isNull)
                        if (auto creature = world.worldData.creatureTemplates.edit(key.entry))
                            creature.scale = scale.get;
                    break;
                case WorldCatalog.teleports:
                    world.worldData.setTeleports(world.database.loadAreaTriggerTeleports(), world.database.loadTeleports(), world.clientData);
                    break;
                case WorldCatalog.quests:
                    auto catalog = world.database.loadQuestCatalog();
                    catalog.payForExperience(world.worldData.questXpTable);
                    world.worldData.quests = catalog;
                    break;
                case WorldCatalog.trainer:
                    world.worldData.npcs.trainers[key.entry] = world.database.loadTrainerLessons(key.entry, world.worldData.spells);
                    break;
                case WorldCatalog.creatureSpawn:
                    const saved = world.database.savedCreatureSpawn(key.entry);
                    world.indexSpawns();
                    if (!saved.isNull)
                        if (const index = key.entry in world.spawnIndex)
                            world.spawnEditor.replaceCreatureSpawn(*index, saved.get);
                    break;
                case WorldCatalog.tunables:
                    world.loadTunables();
                    break;
                case WorldCatalog.creatureLook:
                    const look = world.database.loadCreatureLook(key.entry);
                    if (!look.isNull)
                        if (auto creature = world.worldData.creatureTemplates.edit(key.entry))
                        {
                            creature.faction = look.get[0];
                            creature.modelId1 = look.get[1];
                            creature.modelId2 = look.get[2];
                            creature.modelId3 = look.get[3];
                            creature.modelId4 = look.get[4];
                        }
                    break;
                }
                loaded[key] = version_.revision;
            }
        }
        catch (DatabaseException error)
            warning!"world catalog updates will be retried: %s"(error.msg);
    }
}

/// Workers refresh saved GM edits without a peer message or a restart.
unittest
{
    import core.time : MonoTime, seconds;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;
    import dmangos.world.tests.testdata : creatureInnkeeper, itemJerky;
    import dmangos.world.data.worlddata : GameTele;

    auto db = newDatabase();
    auto first = newCreationContext(db, (ref WorldConfig c) { c.cluster.nodeId = 1; });
    auto second = newCreationContext(db, (ref WorldConfig c) { c.cluster.nodeId = 2; });
    auto now = MonoTime.currTime;
    first.update(now);
    second.update(now);
    const home = GameTele(-8949.95f, -132.49f, 83.53f, 0, 0, "CatalogTest");
    const npc = creatureInnkeeper;
    db.insertVendorItem(npc, itemJerky);
    db.insertQuestRelation(start: true, npc, 788);
    db.insertQuestRelation(start: false, npc, 789);
    db.updateCreatureScale(npc, 1.75f);
    db.addTeleport(home);

    now += 6.seconds;
    foreach (worker; [first, second])
    {
        worker.update(now);
        assert(worker.worldData.npcs.vendors[npc].length == 1 && worker.worldData.npcs.vendors[npc][0].item == itemJerky);
        assert(worker.worldData.quests.creatureStarts[npc] == [788u]);
        assert(worker.worldData.quests.creatureEnds[npc] == [789u]);
        assert(worker.worldData.creatureTemplates[npc].scale == 1.75f);
        assert(worker.worldData.teleports.length == 1 && worker.worldData.teleports[0] == home);
    }

    db.deleteVendorItem(npc, itemJerky);
    db.deleteQuestRelation(start: true, npc, 788);
    db.deleteQuestRelation(start: false, npc, 789);
    assert(db.deleteTeleport(home.name));
    auto restarted = newCreationContext(db, (ref WorldConfig c) { c.cluster.nodeId = 3; });
    now += 6.seconds;
    foreach (worker; [first, second, restarted])
    {
        worker.update(now);
        assert(!worker.worldData.npcs.vendors[npc].length);
        assert(!worker.worldData.quests.creatureStarts[npc].length && !worker.worldData.quests.creatureEnds[npc].length);
        assert(!worker.worldData.teleports.length);
        assert(worker.worldData.creatureTemplates[npc].scale == 1.75f);
    }
}

/// A game master's change of a creature spawn and of a template's look, saved on one node: the others read them again.
unittest
{
    import core.time : MonoTime, seconds;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;

    auto db = newDatabase();
    auto first = newCreationContext(db, (ref WorldConfig c) { c.cluster.nodeId = 1; });
    auto second = newCreationContext(db, (ref WorldConfig c) { c.cluster.nodeId = 2; });
    auto now = MonoTime.currTime;
    first.update(now);
    second.update(now);
    auto spawn = second.worldData.creatureSpawns[0];
    db.creatureSpawnRows[spawn.guid] = spawn;
    spawn.respawnSeconds = 900;
    spawn.respawnSecondsMax = 1200;
    spawn.wanderDistance = 7;
    spawn.movementType = 1;
    assert(db.updateCreatureSpawn(spawn));
    db.updateCreatureLook(spawn.entry, 14, 1234);
    now += 6.seconds;
    second.update(now);
    second.indexSpawns();
    const read = second.worldData.creatureSpawns[second.spawnIndex[spawn.guid]];
    assert(read.respawnSeconds == 900 && read.respawnSecondsMax == 1200 && read.wanderDistance == 7);
    assert(second.worldData.creatureTemplates[spawn.entry].faction == 14
        && second.worldData.creatureTemplates[spawn.entry].modelId1 == 1234);
}
