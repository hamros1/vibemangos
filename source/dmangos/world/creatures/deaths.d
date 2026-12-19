/**
 * The creatures that died on this node (`WorldContext.deadCreatures`): the death and when each comes back
 * (`respawnAt`), a dead creature's corpse and loot (and a pickpocketed one's) kept for a crash and given back, and the
 * corpse removed in its time; and the respawns that come due each update, by spawn, by pool, and Molten Core's trash.
 */
module dmangos.world.creatures.deaths;

import dmangos.bytes : ByteReader, ByteWriter;
import core.time : MonoTime;
import dmangos.world.creatures.creature : Creature, CreatureSpawn, TempSpawnType;
import dmangos.world.cluster.migration : Migrant, encodeBundle;
import dmangos.grid : cellKeyAt;
import dmangos.world.objects : temporaryCounterStart;
import dmangos.world.instances.bgqueue : battlegroundOfMap;
import dmangos.world.instances.encounterend : encounterEnded, endsEncounter;
import dmangos.world.data.database : DungeonFightCheckpoint, InstanceChestRecord, InstanceCorpseRecord, PickpocketRecord,
    QuestActorCheckpoint, WorldDatabase;
import dmangos.world.character.loot : Loot, LootItem;
import dmangos.world.core.map : Map, MapObject;
import dmangos.world.objects : HighGuid, makeGuid;
import dmangos.world.data.worlddata : PoolMember;
import dmangos.world.core.context : WorldContext;
import dmangos.world.instances.dungeons : Dungeons;
import dmangos.clientversion : isTbc, isWotlk;
import std.typecons : No;

/// See the module documentation.
final class DeadCreatures
{
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    private WorldEnvironment env; /// what it runs on (docs/ARCHITECTURE.md, "Dependencies")

    import dmangos.world.core.map : MapDirectory;
    private MapDirectory mapDir; /// the maps
    import dmangos.world.character : PlayerDirectory;
    private PlayerDirectory players; /// the players, here and on other nodes
    import dmangos.world.core.spawnbook : SpawnBook;
    private SpawnBook spawnBook; /// the spawns, their makers and respawns
    private WorldContext context;
    import dmangos.world.cluster.hooks : ClusterHooks;
    import dmangos.world.objects.respawns : ObjectRespawns;
    import dmangos.world.cluster.migration : MigrantKeeper;
    import dmangos.world.cluster.creatureloans : CreatureLoans;
    import dmangos.world.cluster.regionrecovery : RegionRecoverer;
    private ClusterHooks cluster; /// how this node reaches the others
    private ObjectRespawns objectRespawns; /// the game objects' respawns
    private MigrantKeeper migrants; /// the objects that change node
    private CreatureLoans loans; /// the creatures lent across a border
    private RegionRecoverer recovery; /// the regions taken over
    private bool delegate(uint) halaaGuardDied;

    this(WorldContext world, ClusterHooks cluster, ObjectRespawns objectRespawns, MigrantKeeper migrants,
        CreatureLoans loans, RegionRecoverer recovery, bool delegate(uint) halaaGuardDied)
    {
        this.env = world;
        this.context = world;
        this.cluster = cluster;
        this.objectRespawns = objectRespawns;
        this.migrants = migrants;
        this.loans = loans;
        this.recovery = recovery;
        this.mapDir = world;
        this.players = world;
        this.spawnBook = world;
        this.halaaGuardDied = halaaGuardDied;
    }

    /// Creatures that are dead now: spawn guid -> when they come back (Unix time), as `creature_respawn` has it.
    package(dmangos.world) long[uint] respawnAt;

    package MonoTime lastRespawnCheck;

    package(dmangos.world) InstanceCorpseRecord[uint] outdoorCorpses;

    package(dmangos.world) bool moltenCoreTrash(const ref CreatureSpawn spawn)
    {
        enum moltenCore = 409, lockout = 7 * 24 * 60 * 60, worldBossRank = 3;
        if (spawn.map != moltenCore || spawn.respawnSeconds == 0 || spawn.respawnSeconds >= lockout)
            return false;
        const template_ = spawn.entry in env.worldData.creatureTemplates;
        import dmangos.world.creatures.creature : CreatureExtraFlag;

        return template_ !is null && template_.rank != worldBossRank
            && !(template_.extraFlags & CreatureExtraFlag.instanceBind);
    }

    /// A creature died: its respawn time is saved at once; it comes back when it says.
    void creatureDied(Creature creature)
    {
        import dmangos.scripting.api : CreatureDied, EntityRef;

        const summoned = creature.summon.type != TempSpawnType.none;
        if (endsEncounter(creature)) // (a boss killed, for the Classic rules)
            encounterEnded(creature.map);
        if (creature.instanceId)
        {
            // A script can flush a checkpoint in its death handler. Queue the spawn death first.
            if (!summoned)
                if (auto state = creature.instanceId in context.dungeons.instances)
                {
                    const guid = creature.spawn.guid;
                    state.dead[guid] = true;
                    if (auto copy = context.battlegrounds.find(creature.instanceId))
                        copy.objectiveChanged();
                    else if (guid !in state.corpses)
                    {
                        env.worldDatabase.saveInstanceRespawn(gameObject: false, guid, creature.instanceId,
                            instanceDeathDeadline(*state, creature));
                    }
                    recovery.discardDungeonFight(creature.instanceId, guid);
                }
            static if (isTbc)
            {
                import dmangos.world.creatures.creature : CreatureExtraFlag;

                if ((creature.template_.extraFlags & CreatureExtraFlag.instanceBind) && (!summoned || !isWotlk))
                    if (auto there = context.dungeons.instanceMap(creature.instanceId))
                        context.dungeons.lockDungeonCopy(creature.instanceId, there);
            }
            // What the script makes of the death is a checkpoint: the death is queued already, and a crash between
            // the two writes would leave the creature dead but its encounter waiting on it (a door shut for good).
            if (auto script = creature.instanceId in context.instanceScripts)
                script.raiseCheckpointed(CreatureDied(EntityRef(creature.guid), EntityRef(creature.lootRecipient),
                    summoned));
            return;
        }
        if (auto script = creature.spawn.map in context.worldScripts)
            script.raise(CreatureDied(EntityRef(creature.guid), EntityRef(creature.lootRecipient), summoned));
        if (summoned)
            return;
        if (halaaGuardDied(creature.spawn.guid))
            return;
        if (creature.spawn.guid in outdoorCorpses)
            return; // saved alongside the original loot
        if (spawnBook.creaturePools.manages(creature.spawn.guid))
            spawnBook.creaturePools.dead(creature.spawn.guid, creature.respawnAt);
        else
        {
            respawnAt[creature.spawn.guid] = creature.respawnAt;
            env.worldDatabase.saveCreatureRespawn(creature.spawn.guid, creature.respawnAt);
        }
    }

    package(dmangos.world) bool canCheckpointCorpse(const Creature creature)
    {
        if (creature.alive || creature.corpseTimer <= 0 || creature.petOwner || creature.guardianOwner || creature.totemOwner)
            return false;
        if (creature.instanceId)
            return (creature.instanceId in context.dungeons.instances) !is null && !battlegroundOfMap(creature.spawn.map);
        return env.settings.cluster.enabled || (context.calendar.elemental !is null
            && creature.summon.type == TempSpawnType.none && context.calendar.elemental.isLord(creature.spawnId));
    }

    package long instanceDeathDeadline(ref Dungeons.InstanceState state, const Creature creature)
    {
        auto until = state.resetAt ? state.resetAt : env.unixTime + 86_400;
        if (moltenCoreTrash(creature.spawn) && creature.respawnAt < until)
            state.trashRespawns[creature.spawn.guid] = until = creature.respawnAt;
        return until;
    }

    /// Record the original loot and the death before exposing the loot to players.
    package(dmangos.world) void saveNewCorpse(Creature creature)
    {
        if (!canCheckpointCorpse(creature))
            return;
        import dmangos.world.events.halaa : HalaaState;
        static if (isTbc && !isWotlk)
            if (HalaaState.guardBit(creature.spawn.guid))
                return; // the siege owns its respawn
        if (auto state = creature.instanceId in context.dungeons.instances)
        {
            state.dead[creature.spawn.guid] = true;
            env.worldDatabase.saveInstanceCorpse(checkpointCorpse(creature), instanceDeathDeadline(*state, creature));
        }
        else
        {
            saveOutdoorLootPositions(mapDir.existingMap(creature.spawn.map), creature.loot);
            const record = checkpointCorpse(creature);
            if (creature.summon.type != TempSpawnType.none)
                env.worldDatabase.saveInstanceCorpse(record, 0);
            else if (spawnBook.creaturePools.manages(record.spawn))
                spawnBook.creaturePools.dead(record.spawn, creature.respawnAt, earlier: false, record);
            else
            {
                respawnAt[record.spawn] = creature.respawnAt;
                env.worldDatabase.saveInstanceCorpse(record, creature.respawnAt);
            }
        }
    }

    package(dmangos.world) void saveOutdoorLootPositions(Map map, Loot loot)
    {
        if (loot is null)
            return;
        foreach (guid; loot.owners.byKey)
            if (auto session = players.onlinePlayer(guid))
                if (session.state !is null && session.currentMap is map && !session.transferring)
                {
                    const progress = session.state.progress(session.secondsInWorld());
                    env.worldDatabase.saveProgress(progress);
                }
    }

    package(dmangos.world) bool canCheckpointPickpocket(const Creature creature)
    {
        return env.settings.cluster.enabled && creature.alive && creature.summon.type == TempSpawnType.none
            && !creature.petOwner && creature.spawn.guid < temporaryCounterStart
            && (!creature.instanceId || (creature.instanceId in context.dungeons.instances && !battlegroundOfMap(creature.spawn.map)));
    }

    package(dmangos.world) PickpocketRecord checkpointPickpocket(Creature creature, const LootItem claimed = null, ulong looter = 0)
    {
        import dmangos.world.instances.scripthost : toHex;
        import std.algorithm.searching : all;

        ByteWriter state;
        auto loot = creature.loot;
        loot.saveHandoff(state, claimed, looter, withCoinPayout: true);
        auto restock = creature.pocketsRestockAt;
        if (!restock && !loot.gold && loot.items.all!(item => item is claimed || !item.allowed.length))
            restock = env.unixTime + env.settings.creaturePickpocketRestockDelay;
        return PickpocketRecord(creature.instanceId, creature.spawn.guid, restock, toHex(state.data));
    }

    package(dmangos.world) void restorePickpocket(Map map, Creature creature)
    {
        import dmangos.world.instances.scripthost : fromHex;
        import dmangos.world.character.loothandlers : bindCreatureLoot;

        if (!canCheckpointPickpocket(creature))
            return;
        const record = env.worldDatabase.loadPickpocket(creature.instanceId, creature.spawn.guid);
        if (!record.spawn || (record.restockAt && record.restockAt <= env.unixTime))
            return;
        auto state = ByteReader(fromHex(record.loot));
        creature.loot = Loot.loadHandoff(creature.guid, state, withCoinPayout: true);
        creature.pocketsRestockAt = record.restockAt;
        creature.pocketsEmptied = record.restockAt != 0;
        bindCreatureLoot(context, map, creature, creature.loot);
    }

    package(dmangos.world) InstanceCorpseRecord checkpointCorpse(Creature creature, const LootItem claimed = null, ulong looter = 0)
    {
        import dmangos.world.instances.scripthost : toHex;

        const expiresAt = env.unixTime + (creature.corpseTimer + 999L) / 1000;
        const record = InstanceCorpseRecord(creature.instanceId, creature.spawn.guid, expiresAt,
            toHex(migrants.saveMigratingObject(creature, No.departing, claimed, looter).state));
        if (auto state = creature.instanceId in context.dungeons.instances)
            state.corpses[record.spawn] = record;
        else if (!creature.instanceId)
            outdoorCorpses[record.spawn] = record;
        return record;
    }

    package(dmangos.world) void saveCorpseLoot(Creature creature)
    {
        auto state = creature.instanceId in context.dungeons.instances;
        if (creature.instanceId && state is null)
            return;
        auto corpses = state is null ? &outdoorCorpses : &state.corpses;
        if (creature.spawn.guid !in *corpses)
            return;
        if (creature.loot is null && !creature.skinnable)
        {
            (*corpses).remove(creature.spawn.guid);
            env.worldDatabase.deleteInstanceCorpse(creature.instanceId, creature.spawn.guid);
        }
        else
            env.worldDatabase.saveInstanceCorpse(checkpointCorpse(creature), 0);
    }

    package(dmangos.world) void restoreInstanceCorpses(Map map)
    {
        import dmangos.log : warning;
        import dmangos.serialization : deserialize;
        import dmangos.world.instances.scripthost : fromHex;
        import dmangos.world.cluster.migration : MigrantKind;

        const state = map.instanceId in context.dungeons.instances;
        if (state is null)
            return;
        Migrant[] corpses;
        foreach (guid, corpse; state.corpses)
        {
            if (corpse.expiresAt <= env.unixTime || guid !in state.dead)
                continue;
            try
            {
                const bytes = fromHex(corpse.state);
                if (guid >= temporaryCounterStart)
                {
                    auto reader = ByteReader(bytes);
                    const spawn = deserialize!CreatureSpawn(reader);
                    if (spawn.map == map.id && spawn.guid == guid)
                        corpses ~= Migrant(MigrantKind.summonedCreature, guid, cellKeyAt(spawn.x, spawn.y), bytes);
                }
                else if (const spawn = spawnBook.creatureSpawnOf(guid))
                {
                    if (spawn.map == map.id)
                        corpses ~= Migrant(MigrantKind.creature, guid, cellKeyAt(spawn.x, spawn.y), bytes);
                }
            }
            catch (Exception error)
                warning!"instance %s: could not read corpse %s: %s"(map.instanceId, guid, error.msg);
        }
        if (corpses.length)
            map.migrateIn(encodeBundle(null, corpses), (const ref Migrant saved) => restoreSavedCorpse(map, saved));
    }

    package(dmangos.world) MapObject restoreSavedCorpse(Map map, const ref Migrant migrant)
    {
        import dmangos.log : warning;

        try
        {
            auto creature = cast(Creature) migrants.restoreWorldMigrant(migrant, map);
            if (creature is null || creature.alive || creature.summon.update(creature, 0))
                return null;
            // The inventory transaction may have committed before the corpse was cleared.
            if (creature.loot !is null && creature.loot.lootedForEveryone())
                creature.lootedOut();
            if (creature.loot !is null)
                creature.loot.resumeRemoteRolls();
            return creature.loot !is null || creature.skinnable ? cast(MapObject) creature : null;
        }
        catch (Exception error)
        {
            warning!"map %s copy %s: could not restore corpse %s: %s"(map.id, map.instanceId, migrant.spawn, error.msg);
            return null;
        }
    }

    /// A corpse went; if it died elsewhere, restore the original respawn deadline.
    package(dmangos.world) void corpseRemoved(Creature creature)
    {
        import std.algorithm.comparison : max;

        if (creature.petOwner)
        {
            if (auto owner = players.onlinePlayer(creature.petOwner))
                if (owner.state !is null)
                    owner.pets.corpseGone(creature);
            return;
        }
        if (creature.instanceId)
        {
            if (auto state = creature.instanceId in context.dungeons.instances)
                if (state.corpses.remove(creature.spawn.guid))
                    env.worldDatabase.deleteInstanceCorpse(creature.instanceId, creature.spawn.guid);
            return;
        }
        if (outdoorCorpses.remove(creature.spawn.guid))
            env.worldDatabase.deleteInstanceCorpse(0, creature.spawn.guid);
        if (creature.summon.type != TempSpawnType.none)
            return;
        if (spawnBook.creaturePools.manages(creature.spawn.guid))
        {
            const next = creature.respawnAt ? max(env.unixTime, creature.respawnAt) : env.unixTime + creature.spawn.respawnSeconds;
            spawnBook.creaturePools.dead(creature.spawn.guid, next);
            return;
        }
        if (creature.spawn.guid !in respawnAt)
        {
            const next = creature.respawnAt ? max(env.unixTime, creature.respawnAt) : env.unixTime + creature.spawn.respawnSeconds;
            respawnAt[creature.spawn.guid] = next;
            env.worldDatabase.saveCreatureRespawn(creature.spawn.guid, respawnAt[creature.spawn.guid]);
        }
    }

    /// Whether a spawn is dead and waiting to come back.
    bool awaitingRespawn(uint spawnGuid)
    {
        if (spawnBook.creaturePools.manages(spawnGuid))
            return spawnBook.creaturePools.waiting(spawnGuid);
        if (auto at = spawnGuid in context.deadCreatures.respawnAt)
            return *at > env.unixTime;
        return false;
    }

    /**
     * Respawning the dead (`DEAD`): once a second, the creatures whose time has come are
     * made anew at their spawn point, on maps whose cell they spawn in is loaded (elsewhere they come
     * when it loads).
     */
    void respawnDue(MonoTime now)
    {
        import core.time : seconds;

        if (now - context.deadCreatures.lastRespawnCheck < 1.seconds || !env.canWrite())
            return;
        context.deadCreatures.lastRespawnCheck = now;
        objectRespawns.gameObjectsDue();
        const time = env.unixTime;
        respawnCreaturePools(time);
        respawnMoltenCoreTrash(time);
        uint[] due;
        foreach (guid, at; context.deadCreatures.respawnAt)
            if (at <= time && !loans.creatureOnLoan(guid))
                due ~= guid;
        if (due.length == 0)
            return;
        spawnBook.indexSpawns();
        foreach (guid; due)
        {
            const index = guid in spawnBook.spawnIndex;
            const spawn = index is null ? null : &env.worldData.creatureSpawns[*index];
            const home = spawn is null ? ulong.max : cellKeyAt(spawn.x, spawn.y);
            if (cluster.sharesCells && (spawn is null || !cluster.ownsCell(spawn.map, home)))
            {
                context.deadCreatures.respawnAt.remove(guid);
                continue;
            }
            auto there = spawn is null ? null : mapDir.existingMap(spawn.map);
            if (there !is null)
                if (auto corpse = there.creatureAt(loans.loanGuid(spawn)))
                    if (!corpse.alive)
                        continue;
            context.deadCreatures.respawnAt.remove(guid);
            if (context.deadCreatures.outdoorCorpses.remove(guid))
                env.worldDatabase.deleteInstanceCorpse(0, guid);
            env.worldDatabase.saveCreatureRespawn(guid, 0);
            if (spawn is null)
                continue;
            if (!spawnBook.rerolledBack(PoolMember.Kind.creature, guid, (uint member) {
                    if (const i = member in spawnBook.spawnIndex)
                    {
                        context.deadCreatures.respawnAt[member] = time + env.worldData.creatureSpawns[*i].respawnSeconds;
                        env.worldDatabase.saveCreatureRespawn(member, context.deadCreatures.respawnAt[member]);
                    }
                }))
                continue;
            if (there is null || !there.cellLoaded(home) || !context.dungeons.groupSpawnAllowed(there, 0, spawn.guid)
                || !there.hasSpawnOf(spawn.spawnMask))
                continue;
            if (auto creature = spawnBook.creatureFactory.make(spawn, 0, there.difficulty))
            {
                there.addObject(creature);
                // It notices the players who see it at once, as after a move (one standing still by its spawn was not
                // noticed until someone moved: TrinityCore issue 23258).
                there.objectRelocated(creature);
                context.links.linkedRespawn(there, creature);
            }
        }
    }

    private void respawnMoltenCoreTrash(long now)
    {
        foreach (id, map; context.dungeons.instanceMaps)
            if (auto state = id in context.dungeons.instances)
                foreach (guid; state.trashRespawns.keys)
                {
                    const readyAt = guid in state.trashRespawns;
                    if (readyAt is null || *readyAt > now)
                        continue;
                    const spawn = spawnBook.creatureSpawnOf(guid);
                    if (spawn is null || spawnBook.cantSpawnWhileBossDead(*spawn, state))
                    {
                        state.trashRespawns.remove(guid);
                        env.worldDatabase.saveInstanceRespawn(gameObject: false, guid, id, state.resetAt ? state.resetAt : now + 86_400);
                        continue;
                    }
                    const at = cellKeyAt(spawn.x, spawn.y);
                    if (map.cellLoaded(at))
                    {
                        auto corpse = map.creatureAt(makeGuid(HighGuid.unit, spawn.entry, guid));
                        spawnBook.respawnInCopy(map, spawn, corpse is null || corpse.alive ? null : corpse);
                    }
                    else
                    {
                        state.trashRespawns.remove(guid);
                        state.dead.remove(guid);
                        env.worldDatabase.deleteInstanceRespawn(guid, id);
                    }
                }
    }

    /// Only the selected placement's owner may roll it. Once a placement is ready, its owner loads it once.
    private void respawnCreaturePools(long time)
    {
        import std.random : uniform;

        if (!spawnBook.creaturePools.refresh())
            return;
        foreach (pool, state; spawnBook.creaturePools.states())
        {
            if (state.due > time || !spawnBook.creaturePools.contains(pool, state.spawn) || loans.creatureOnLoan(state.spawn))
                continue;
            const spawn = spawnBook.creatureSpawnOf(state.spawn);
            if (spawn is null)
                continue;
            const home = cellKeyAt(spawn.x, spawn.y);
            if (!cluster.ownsCell(spawn.map, home))
                continue;
            auto there = mapDir.existingMap(spawn.map);
            if (there !is null && there.creatureAt(loans.loanGuid(spawn)) !is null)
                continue; // a corpse is still waiting for loot or the live creature is already here
            if (state.due)
            {
                if (context.deadCreatures.outdoorCorpses.remove(state.spawn))
                    env.worldDatabase.deleteInstanceCorpse(0, state.spawn);
                const next = spawnBook.creatureSpawnOf(spawnBook.creaturePools.roll(pool, state.spawn, env.random));
                if (next is null)
                    continue;
                long due;
                if (next.guid != state.spawn)
                    due = time + (next.respawnSecondsMax > next.respawnSeconds
                        ? uniform!"[]"(next.respawnSeconds, next.respawnSecondsMax, env.random) : next.respawnSeconds);
                if (!spawnBook.creaturePools.change(pool, state.revision, next.guid, due) || due)
                    continue;
            }
            if (there !is null && there.cellLoaded(home) && context.calendar.creatureInEvents(spawn.guid)
                && context.dungeons.groupSpawnAllowed(there, 0, spawn.guid) && there.hasSpawnOf(spawn.spawnMask))
                if (auto creature = spawnBook.creatureFactory.make(spawn, 0, there.difficulty))
                {
                    there.addObject(creature);
                    context.links.linkedRespawn(there, creature);
                }
        }
    }
}
