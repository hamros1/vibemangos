/**
 * What the maps tell the world context of and ask it (`Map.world`): objects that come and go, deaths, fights worth a
 * checkpoint, the battlegrounds' feats; and the maps there are, their instance scripts and the new ids.
 * Mixed into `WorldContext` (`dmangos.world.core.context`), whose imports it uses.
 */
module dmangos.world.core.contextmaps;

mixin template ContextMaps()
{
    // -----------------------------------------------------------------------
    // What a map tells its world of (`Map.world`): each called by the map where it happens.
    // -----------------------------------------------------------------------

    /// The group player `player` is in (0: none), for what a `PerViewer` shows it.
    uint groupIdOf(ulong player)
    {
        auto group = groups.of(player);
        return group is null ? 0 : group.id;
    }

    /**
     * Whether `object` keeps its cell of `map` loaded with nobody near: in a dungeon, a game object its script keeps
     * in its checkpoint, a creature called for good; outdoors on a clustered server, a quest's actor that lasts (a timed summon, one whose
     * faction a quest changed) or its game object.
     */
    bool keepsIdleObjectLoaded(Map map, MapObject object)
    {
        if (map.instanceId)
        {
            if (auto creature = cast(Creature) object)
                return creature.calledForGood;
            auto script = map.instanceId in instanceScripts;
            return script !is null && cast(GameObject) object !is null
                && script.keepsCheckpoint(EntityRef(object.guid));
        }
        if (!config.cluster.enabled || object.guid !in recovery.outdoorQuestActors)
            return false;
        if (auto creature = cast(Creature) object)
            return creature.alive && (creature.summon.timed || recovery.hasOutdoorFactionChange(creature));
        return (cast(GameObject) object) !is null;
    }

    /// A freshly spawned object became `map`'s own (loaded with its cell or put there by a script): a scripted game
    /// object's `Spawned` is raised in the world's phase.
    void objectArrived(Map map, MapObject object)
    {
        if (auto go = cast(GameObject) object)
            if (go.behaviour && scripts.handles!(Spawned)(go.behaviour))
                objectScripts.objectArrivals ~= objectScripts.GameObjectArrival(go, map);
    }

    /// An object left `map` for good (gone, or handed to another node) after its state was saved: what the world
    /// held of it goes.
    void objectLeft(Map map, MapObject object)
    {
        if (auto creature = cast(Creature) object)
            ownedSummonGone(map, creature);
        else if (auto trap = cast(GameObject) object)
            if (trap.type == GameObjectType.trap && trap.owner)
                if (auto session = onlinePlayer(trap.owner))
                    if (session.currentMap is map)
                        session.pets.checkpointSummons(Yes.immediate, trap.guid);
        objectGone(map, object);
    }

    /// A creature of `map` died of something no player is credited with: it dies, and its death is queued for the
    /// deaths phase.
    void creatureDies(Map map, Creature c)
    {
        links.linkedDeath(map, c); // its pack's part first, while it is still known
        c.die(map, unixTime);
        if (const checkpoint = c.guid in recovery.outdoorQuestActors)
            if (!checkpoint.player)
                recovery.discardQuestActor(c);
        ownedSummonGone(map, c);
        map.creatureDeaths.put(c);
        battlegroundCreatureKilled(map, c.template_.entry, 0);
    }

    /// A creature of `map` was hurt and lives: its fight is kept for a crash (a clustered server's).
    void checkpointCreatureFight(Map map, Creature creature)
    {
        if (!config.cluster.enabled)
            return;
        if (!map.instanceId)
            recovery.checkpointOutdoorFight(creature);
        else if (!battlegroundOfMap(map.id))
            recovery.checkpointDungeonFight(map, creature);
    }

    /// A quest's actor on `map` did something its script's state follows: kept for a crash (outdoors, clustered).
    void questActorChanged(Map map, Creature creature, ulong player, bool immediate)
    {
        if (!map.instanceId && config.cluster.enabled)
            recovery.checkpointQuestActor(map, creature, player, immediate);
    }

    /// Whether a creature of `map` may ask another node's creatures for help, and send its swings to a target there
    /// (the open world of a clustered server).
    bool lendsCreatures(const Map map) const
    {
        return !map.instanceId && cluster.sendCreatureLoan !is null;
    }

    bool swingsRemotely(const Map map) const /// ditto
    {
        return !map.instanceId && cluster.sendCreatureSwing !is null;
    }

    /// A creature of `map` reached a waypoint with a script: the script starts, the creature its source and target.
    void waypointScript(Map map, Creature creature, uint scriptId)
    {
        import dmangos.world.creatures.dbscripts : DbScriptType;

        startScript(DbScriptType.creatureMovement, scriptId, map, creature.guid, creature.guid);
    }

    /// A player was put on `map`: its dungeon's script hears of it, and the rolls under way on what lies there are
    /// the player's to join again.
    void playerAdded(Map map, Inhabitant who)
    {
        import dmangos.scripting.api : PlayerEntered;

        const instance = map.instanceId, id = map.id;
        if (!instance && !config.cluster.enabled)
            return;
        auto created = map;
        if (auto s = instance in instanceScripts)
            s.raise(PlayerEntered(EntityRef(who.state.guid)));
        if (const state = instance in dungeons.instances)
            if (state.corpses.length || state.chests.length)
                created.forEachObject((MapObject object) {
                    if (auto corpse = cast(Creature) object)
                        if (corpse.loot !is null && corpse.spawn.guid in state.corpses)
                            corpse.loot.resumeRollsFor(who.state.guid);
                    if (auto chest = cast(GameObject) object)
                        if (chest.loot !is null && chest.spawn.guid in state.chests)
                            chest.loot.resumeRollsFor(who.state.guid);
                });
        if (!instance)
        {
            foreach (ref corpse; deadCreatures.outdoorCorpses.byValue)
            {
                const spawn = recovery.outdoorCorpseSpawn(corpse);
                if (spawn.guid && spawn.map == id)
                    if (auto creature = created.creatureAt(loans.loanGuid(&spawn)))
                        if (creature.loot !is null)
                            creature.loot.resumeRollsFor(who.state.guid);
            }
            foreach (guid; objectRespawns.outdoorChests.byKey)
                if (const index = guid in gameObjectSpawnIndex)
                {
                    const spawn = &worldData.gameObjectSpawns[*index];
                    if (spawn.map == id)
                        if (auto chest = created.gameObjectAt(makeGuid(HighGuid.gameObject, spawn.entry, guid)))
                            if (chest.loot !is null)
                                chest.loot.resumeRollsFor(who.state.guid);
                }
        }
    }

    /// Per-viewer faction for an opposite-faction party member. The authoritative faction never changes.
    uint groupViewerFaction(ulong target, const ref UpdateValues fields, const PlayerState viewer) const
    {
        import dmangos.protocol.updatefields : UNIT_FIELD_BYTES_0, UNIT_FIELD_FACTIONTEMPLATE;

        if (!config.allowTwoSideInteractionGroup
            || clientData_.teamForRace(fields.getByte!UNIT_FIELD_BYTES_0(0)) == clientData_.teamForRace(viewer.data.race)
            || !groups.sameGroup(target, viewer.guid))
            return 0;
        return viewer.values.factionTemplate;
    }

    private auto battlegroundOf(Map map) // the battleground or arena it is a copy of; null if none
    {
        auto copy = map.instanceId ? battlegrounds.find(map.instanceId) : null;
        return copy !is null && copy.mapId == map.id ? copy : null;
    }

    bool battlegroundFeat(Map map, uint criterion, ulong player) => battlegroundOf(map) !is null
        && battlegroundOf(map).rules.achievementHolds(battlegroundOf(map), criterion, player);
    bool battlegroundPaused(Map map) => battlegroundOf(map) !is null && battlegroundOf(map).paused;

    /// Battleground objectives use the player credited with the killing blow, independently of the loot tap.
    package(dmangos.world) void battlegroundCreatureKilled(Map map, uint entry, ulong killer)
    {
        if (auto copy = battlegroundPaused(map) ? null : battlegroundOf(map))
            copy.rules.creatureKilled(copy, entry, killer);
    }

    /// The map `id` if it exists; null otherwise.
    Map existingMap(uint id)
    {
        return maps.get(id, null);
    }

    /// Map `id`'s instance `instance` if it exists (0: the map itself); null otherwise.
    Map existingMap(uint id, uint instance)
    {
        if (battlegroup !is null && battlegroup.context !is this && (instance & battlegroupInstance) && battlegroundOfMap(id))
            return battlegroup.context.existingMap(id, instance);
        return instance ? dungeons.instanceMaps.get(instance, null) : existingMap(id);
    }

    /// An object left its map for good (`objectLeft`): its script's state goes.
    package(dmangos.world) void objectGone(Map map, MapObject object)
    {
        if (auto creature = cast(Creature) object)
        {
            recovery.discardQuestActor(creature);
            creature.ai.releaseBehaviour();
        }
        else if (auto go = cast(GameObject) object)
        {
            const checkpoint = go.guid in recovery.outdoorQuestActors;
            if (checkpoint !is null && canWrite()
                && cluster.ownsCell(go.spawn.map, checkpoint.home))
            {
                recovery.outdoorQuestActors.remove(go.guid);
                if (go.type == GameObjectType.chest)
                {
                    objectRespawns.outdoorChests.remove(go.spawn.guid);
                    database.finishScriptedOutdoorChest(config.realmId, go.guid, go.spawn.guid);
                }
                else
                    database.deleteQuestActor(config.realmId, go.guid);
                settleWrites();
            }
            auto key = GameObjectOnMap(map, go.guid);
            objectScripts.tickingObjects.remove(key);
            dbScripts.scriptedGameObjects.remove(key);
            scripts.destroy(go.behaviour);
        }
    }

    private void ownedSummonGone(Map map, Creature creature)
    {
        const owner = creature.totemOwner ? creature.totemOwner : creature.guardianOwner;
        if (owner)
            if (auto session = onlinePlayer(owner))
                if (session.currentMap is map)
                    session.pets.checkpointSummons(Yes.immediate, creature.guid);
    }

    /// The script of dungeon copy `id`; null if it has none here.
    InstanceScript instanceScript(uint id) { return instanceScripts.get(id, null); }
    /// ditto, the script of continent `map` here (null if none).
    InstanceScript worldScript(uint map) { return worldScripts.get(map, null); }

    /// At start-up: which `ScriptName`s of the world database scripts serve, and which they do not.
    private void reportScripts()
    {
        import dmangos.log : info, warning;

        size_t served, unserved;
        bool[string] used;
        foreach (name; worldData.creatureScriptNames)
        {
            used["creature:" ~ name] = true;
            if (scripts.serves(ScriptKind.creature, name))
                ++served;
            else
                ++unserved;
        }
        foreach (name; worldData.instanceScriptNames)
        {
            used["instance:" ~ name] = true;
            if (scripts.serves(ScriptKind.instance, name))
                ++served;
            else
                ++unserved;
        }
        foreach (kind, names; [ScriptKind.gameObject: worldData.gameObjectScriptNames, ScriptKind.spell: worldData.spellScriptNames,
                ScriptKind.areaTrigger: worldData.areaTriggerScriptNames, ScriptKind.event: worldData.eventScriptNames,
                ScriptKind.item: worldData.itemScriptNames, ScriptKind.world: worldData.worldScriptNames])
        {
            import std.conv : to;

            bool[string] distinct;
            foreach (name; names)
                distinct[name] = true;
            foreach (name, _; distinct)
            {
                used[kind.to!string ~ ":" ~ name] = true;
                if (scripts.serves(kind, name))
                    ++served;
                else
                    ++unserved;
            }
        }
        info!"scripts: %s script names served, %s in the world database not (yet): those run as before"(served, unserved);
        info!"scripts: %s spells served by id (what CMaNGOS's core scripts by id)"(scripts.spellsServedById.length);
        import std.conv : to;

        foreach (name; scripts.spellsServedById) // its spells named in the code (`@spellIds`), no row needed
            used["spell:" ~ name] = true;
        foreach (k; [ScriptKind.creature, ScriptKind.instance, ScriptKind.gameObject, ScriptKind.spell,
                ScriptKind.areaTrigger, ScriptKind.event, ScriptKind.item, ScriptKind.world])
            foreach (name; scripts.names(k))
                if (k.to!string ~ ":" ~ name !in used)
                    warning!"scripts: no %s row names script %s"(k, name);
    }

    /// Instance `id`'s state, or null.
    const(Dungeons.InstanceState)* instanceState(uint id) const
    {
        return id in dungeons.instances;
    }

    /**
     * What NPC services see of a map object: a creature, or a stand-in for a replica of a
     * creature another node simulates; null for anything else.
     */
    Npc npcFor(MapObject object)
    {
        import dmangos.world.creatures.creature : NpcStandIn;
        import dmangos.world.cluster.replication : Replica;
        import dmangos.protocol.updatefields : OBJECT_FIELD_ENTRY, TypeId;

        if (auto creature = cast(Creature) object)
            return creature;
        auto replica = cast(Replica) object;
        if (replica is null || replica.fields.type != TypeId.unit)
            return null;
        const template_ = replica.fields[OBJECT_FIELD_ENTRY] in worldData.creatureTemplates;
        if (template_ is null)
            return null;
        if (auto standIn = replica.guid in standIns)
        {
            standIn.follow(replica);
            return *standIn;
        }
        return standIns[replica.guid] = new NpcStandIn(replica, template_);
    }

    private NpcStandIn[ulong] standIns; // by guid: the vendor stock they count lives on

    /// Every map that exists, instances included.
    Map[] allMaps()
    {
        return maps.values ~ dungeons.instanceMaps.values;
    }

    /// `IdCounters.take`: a block of ids for a cluster member, from this server's counters.
    uint take(IdKind kind, uint count)
    {
        uint takeFrom(ref uint counter)
        {
            const first = counter;
            counter += count;
            return first;
        }
        return takeFrom(counterOf(kind));
    }

    /**
     * Phase 7: this node has become the coordinator: ids come from its counters from now on, raised
     * to what the database holds (what the old coordinator and the members saved).
     */
    void takeOverIds()
    {
        idPool = null;
        const saved = database.highestGuids();
        raise(IdKind.character, saved.character);
        raise(IdKind.item, saved.item);
        raise(IdKind.mail, saved.mail);
        raise(IdKind.group, saved.group);
        raise(IdKind.instance, saved.instance);
        raise(IdKind.pet, saved.pet);
        if (groups.nextId < next.group)
            groups.nextId = next.group;
    }

    /// `IdCounters.raise`: a member holds ids up to `atLeast`; they are not handed out again.
    void raise(IdKind kind, uint atLeast)
    {
        import std.algorithm.comparison : max;

        counterOf(kind) = max(counterOf(kind), atLeast);
    }

    private ref uint counterOf(IdKind kind) return
    {
        final switch (kind)
        {
        case IdKind.character: return next.character;
        case IdKind.item: return next.item;
        case IdKind.mail: return next.mail;
        case IdKind.group: return groups.nextId; // the groups keep their own counter
        case IdKind.instance: return next.instance;
        case IdKind.pet: return next.pet;
        }
    }

    /// See `CreatureLore.changeEntry` (`CreatureFactory.changeEntry`).
    bool changeEntry(Creature creature, uint entry)
    {
        return creatureFactory.changeEntry(creature, entry);
    }

    /// See `MapWorld.spawnDataFor` (`CreatureFactory.spawnDataFor`).
    const(SpawnDataTemplate)* spawnDataFor(uint guid) const
    {
        return creatureFactory.spawnDataFor(guid);
    }

    /// The event whose `game_event_creature_data` spawn `guid` should be made with now (0: none).
    package(dmangos.world) ushort eventShapeOf(uint guid)
    {
        if (auto list = guid in worldData.eventCreatures)
            foreach (ref e; *list)
                if (calendar.gameEvents.isActive(e.event))
                    return e.event;
        return 0;
    }
}
