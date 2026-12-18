/**
 * Creatures lent across a region's border (`WorldContext.loans`, docs/CLUSTER.md): a creature here that calls for
 * help asks another node's creatures in reach, which come to this node for the fight and go home after it; their
 * corpses and state come and go with them.
 */
module dmangos.world.cluster.creatureloans;

import dmangos.world.objects : spawnGuid;
import std.typecons : Flag, No, Yes;

import core.time : MonoTime, seconds;
import dmangos.cluster.regions : Region, RegionState;
import dmangos.world.creatures.creature : Creature, CreatureSpawn;
import dmangos.world.cluster.migration : Migrant, encodeBundle;
import dmangos.world.combat.unit : UnitRef;
import dmangos.cluster.protocol : AreaDamage, CreatureLoan, CreatureSwing, GameObjectSpell, GmRemote, GroupCommand, GroupLootRoll,
    KillShare, LootCoinShare, PartyHeal, PeriodicResult, QuestLootCheck, ScriptSignal, SwingRetaliation;
import dmangos.world.core.map : Map, MapObject;
import dmangos.world.data.worlddata : PoolMember;
import dmangos.world.core.context : WorldContext;

/// See the module documentation.
final class CreatureLoans
{
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    private WorldEnvironment env; /// what it runs on (docs/ARCHITECTURE.md, "Dependencies")

    import dmangos.world.core.map : MapDirectory;
    private MapDirectory mapDir; /// the maps
    import dmangos.world.core.spawnbook : SpawnBook;
    private SpawnBook spawnBook; /// the spawns, their makers and respawns
    private WorldContext context;
    import dmangos.world.cluster.hooks : ClusterHooks;
    import dmangos.world.cluster.migration : MigrantKeeper;
    private ClusterHooks cluster; /// how this node reaches the others
    private MigrantKeeper migrants; /// the objects that change node


    this(WorldContext world, ClusterHooks cluster, MigrantKeeper migrants)
    {
        this.env = world;
        this.context = world;
        this.cluster = cluster;
        this.migrants = migrants;
        this.mapDir = world;
        this.spawnBook = world;
    }

    package(dmangos.world) Region[uint] localCreatureLoans;

    package MonoTime nextCreatureLoanCheck;

    package(dmangos.world) bool creatureOnLoan(uint spawn)
    {
        return cluster.creatureLease !is null && cluster.creatureLease(spawn).creature.spawn != 0;
    }

    package(dmangos.world) const(CreatureSpawn)* loanSpawn(uint spawn, uint mapId)
    {
        spawnBook.indexSpawns();
        if (const at = spawn in spawnBook.spawnIndex)
            if (env.worldData.creatureSpawns[*at].map == mapId)
                return &env.worldData.creatureSpawns[*at];
        return null;
    }

    package(dmangos.world) void askCreatureLoans(Map map_, Creature caller, UnitRef enemy, float radius)
    {
        import dmangos.grid : cellKeyAt;
        import dmangos.world.core.defines : UnitFlags;
        import dmangos.world.objects : counterOf;
        import dmangos.world.combat.relations : reactionTo, Relating, ReputationRank;
        import dmangos.protocol.updatefields;

        foreach (replica; map_.creatureReplicasNear(caller.position, radius))
        {
            const spawn = counterOf(replica.combatGuid);
            // Event spawns can disappear or change their template and GUID during the loan.
            if (cluster.creatureLease(spawn).creature.spawn || replica.node == env.node
                || spawn in env.worldData.creatureGameEvents || spawn in env.worldData.eventCreatures)
                continue;
            const values = replica.seenFields;
            const flags = values.unitFlags;
            if (!values.health || flags & (UnitFlags.inCombat | UnitFlags.spawning | UnitFlags.uninteractible))
                continue;
            const faction = env.clientData.factionTemplates.lookup(values.factionTemplate);
            if (reactionTo(Relating.nonPlayer(flags, faction), caller.ai.relatingOf(), env.clientData)
                < ReputationRank.friendly || !map_.inLineOfSight(caller.position, replica.position))
                continue;
            const row = loanSpawn(spawn, map_.id);
            if (row !is null && loanGuid(row) == spawnGuid(replica.combatGuid))
                cluster.sendCreatureLoan(CreatureLoan(CreatureLoan.Action.lend, spawn, map_.id, cellKeyAt(row.x, row.y),
                    caller.guid, enemy.combatGuid));
        }
    }

    package(dmangos.world) ulong loanGuid(const(CreatureSpawn)* spawn)
    {
        import dmangos.world.objects : HighGuid, makeGuid;

        return makeGuid(HighGuid.unit, spawn.entry, spawn.guid);
    }

    ubyte[] releaseCreatureLoan(const ref Region r)
    {
        import dmangos.bytes : ByteWriter;

        const spawn = loanSpawn(r.creature.spawn, r.creature.homeMap);
        if (spawn is null)
            return null;
        auto map_ = mapDir.existingMap(spawn.map);
        if (map_ is null)
            return null;
        const guid = loanGuid(spawn);
        if (r.id !in localCreatureLoans)
        {
            // The initial release can be refused if the creature became busy in transit.
            auto creature = map_.creatureAt(guid);
            if (creature is null || !creature.alive || creature.ai is null || creature.ai.inCombat
                || creature.ai.evading || creature.petOwner)
                return null;
        }
        const bundle = map_.releaseCreatureLoan(guid, r.next, (MapObject object) {
            if (!r.next)
                (cast(Creature) object).ai.finishCreatureChannel(Yes.cancelled);
            return migrants.saveMigrant(object);
        });
        if (!bundle.length && r.id !in localCreatureLoans)
            return null;
        ByteWriter state;
        state.put(context.deadCreatures.respawnAt.get(spawn.guid, 0L));
        state.putBytes(bundle);
        return cast(ubyte[]) state.data;
    }

    package void creatureLoanGained(const ref Region r, const(ubyte)[] state)
    {
        import dmangos.bytes : ByteReader;
        import dmangos.grid : cellKey, noCell;
        import dmangos.world.cluster.migration : decodeBundle;

        localCreatureLoans[r.id] = r;
        const spawn = loanSpawn(r.creature.spawn, r.creature.homeMap);
        if (spawn is null)
            return;
        auto map_ = mapDir.map(spawn.map);
        const guid = loanGuid(spawn);
        auto reader = ByteReader(state);
        const until = state.length ? reader.read!long : 0L;
        const bundle = reader.readBytes(reader.remaining);
        if (until > env.unixTime)
            if (!spawnBook.creaturePools.manages(spawn.guid))
                context.deadCreatures.respawnAt[spawn.guid] = until;
        if (bundle.length)
        {
            ulong[] cells;
            Migrant[] arrived;
            decodeBundle(bundle, cells, arrived);
            foreach (ref migrant; arrived)
                migrant.home = noCell; // physical ownership stays reserved until the lease is retired
            map_.migrateIn(encodeBundle(null, arrived), (const ref Migrant migrant) {
                auto restored = migrants.restoreMigrant(migrant);
                migrants.bindMigrantLoot(restored, map_);
                return restored;
            });
            if (auto corpse = map_.creatureAt(guid))
                if (context.deadCreatures.canCheckpointCorpse(corpse) && (corpse.loot !is null || corpse.skinnable))
                    env.worldDatabase.saveInstanceCorpse(context.deadCreatures.checkpointCorpse(corpse), 0);
        }
        else if (r.creature.returning && cluster.ownsCell(spawn.map, cellKey(r.rect.x0, r.rect.y0))
            && map_.creatureAt(guid) is null)
        {
            // The borrower sent nothing back: it crashed (no state at all), or it lost the creature without a clean
            // release when its lease lapsed or the term changed (a deadline at most). Its death, and the corpse
            // with its loot, are in the database: re-read them before rebuilding the spawn.
            if (!until)
            {
                if (spawnBook.creaturePools.manages(spawn.guid))
                {
                    if (!spawnBook.creaturePools.refresh())
                        return;
                }
                else
                {
                    const saved = env.worldDatabase.loadCreatureRespawns().get(spawn.guid, 0);
                    if (saved)
                        context.deadCreatures.respawnAt[spawn.guid] = saved;
                }
            }
            if (context.recovery.hasOutdoorRespawn(spawn.guid) && restoreLoanCorpse(map_, *spawn))
                return;
            if (!context.deadCreatures.awaitingRespawn(spawn.guid) && context.calendar.creatureInEvents(spawn.guid)
                && context.dungeons.groupSpawnAllowed(map_, 0, spawn.guid) && spawnBook.spawner.upInPool(PoolMember.Kind.creature, spawn.guid))
                if (auto creature = spawnBook.creatureFactory.make(spawn))
                    map_.addObject(creature);
        }
        if (!r.creature.returning && bundle.length)
            if (auto helper = map_.creatureAt(guid))
                if (helper.ai !is null)
                    helper.ai.answerRemoteAssistance(map_.creatureAt(r.creature.caller), map_.unit(r.creature.enemy));
    }

    package bool restoreLoanCorpse(Map where, const ref CreatureSpawn spawn)
    {
        import dmangos.log : warning;

        try
        {
            foreach (corpse; env.worldDatabase.loadOutdoorCorpses())
                if (corpse.spawn == spawn.guid && corpse.expiresAt > env.unixTime)
                {
                    const migrant = context.recovery.outdoorCorpseMigrant(spawn, corpse);
                    context.deadCreatures.outdoorCorpses[spawn.guid] = corpse;
                    where.migrateIn(encodeBundle(null, [migrant]),
                        (const ref Migrant saved) => context.deadCreatures.restoreSavedCorpse(where, saved));
                    return true; // the same death still owns this spawn
                }
        }
        catch (Exception error)
            warning!"migration: could not read borrowed corpse %s: %s"(spawn.guid, error.msg);
        return false;
    }

    package void creatureLoanLost(const ref Region r)
    {
        import dmangos.grid : cellKey;

        const local = localCreatureLoans.get(r.id, Region.init);
        if (!localCreatureLoans.remove(r.id))
            return;
        const spawn = loanSpawn(r.creature.spawn, r.creature.homeMap);
        if (spawn is null)
            return;
        if (auto map_ = mapDir.existingMap(spawn.map))
        {
            const guid = loanGuid(spawn);
            if (!cluster.creatureLease(spawn.guid).creature.spawn && local.creature.returning && env.canWrite())
                map_.giveCreatureHome(guid, cellKey(r.rect.x0, r.rect.y0));
            else
            {
                context.deadCreatures.outdoorCorpses.remove(spawn.guid);
                if (map_.creatureAt(guid) !is null)
                    map_.removeObject(guid); // lease expired without a clean release
            }
        }
    }

    package(dmangos.world) void updateCreatureLoans(MonoTime now)
    {
        import dmangos.grid : cellKey;

        if (!localCreatureLoans.length || now < nextCreatureLoanCheck || !env.canWrite())
            return;
        nextCreatureLoanCheck = now + 1.seconds;
        foreach (ref local; localCreatureLoans)
        {
            const r = cluster.creatureLease(local.creature.spawn);
            if (r.owner != env.node || r.state != RegionState.granted || r.epoch != local.epoch)
                continue;
            const spawn = loanSpawn(r.creature.spawn, r.creature.homeMap);
            auto map_ = mapDir.existingMap(r.creature.homeMap);
            auto creature = map_ is null || spawn is null ? null : map_.creatureAt(loanGuid(spawn));
            if (r.creature.returning && cluster.ownsCell(r.creature.homeMap, cellKey(r.rect.x0, r.rect.y0)))
            {
                // Load the other spawns while this creature's reservation still suppresses its row.
                if (map_ !is null)
                    map_.loadCell(cellKey(r.rect.x0, r.rect.y0));
                local.creature.returning = true;
                cluster.sendCreatureLoan(CreatureLoan(CreatureLoan.Action.retire, r.creature.spawn, epoch: r.epoch));
            }
            // A defeated helper's corpse stays available to loot on the fight's node.
            else if (creature is null || (creature.alive && (creature.ai is null
                || (!creature.ai.inCombat && !creature.ai.evading))))
                cluster.sendCreatureLoan(CreatureLoan(CreatureLoan.Action.returnHome, r.creature.spawn, epoch: r.epoch));
        }
    }
}
