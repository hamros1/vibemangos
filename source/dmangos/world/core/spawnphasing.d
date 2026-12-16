/// Visibility and combat phases for database spawns and summons.
module dmangos.world.core.spawnphasing;

import dmangos.world.creatures.creature : Creature;
import dmangos.world.cluster.replication : Replica;
import dmangos.world.core.map : MapObject;

package(dmangos.world) mixin template SpawnPhasing()
{
    private import dmangos.clientversion : isWotlk;
    private import dmangos.world.character.player : PlayerState;
    private import dmangos.world.character.quests : QuestSpawnPhase;
    private import dmangos.world.objects : counterOf, HighGuid, highGuidOf, isCreatureGuid, makeGuid, spawnGuid,
        temporaryCounterStart;

    /// World data shared by the map's authoritative spawns and its replicas.
    const(QuestSpawnPhase[])[ulong] questSpawnPhases;

    private static ulong questSpawnKey(ulong guid) pure nothrow
    {
        return makeGuid(highGuidOf(spawnGuid(guid)), counterOf(guid));
    }

    /// 3.3.5a: the spawns in phases other than the normal world's alone (world data shared like `questSpawnPhases`).
    const(uint)[ulong] spawnPhaseMasks;
    private uint[ulong] instancePhaseMasks;

    /// Change the phase of a creature, including those summoned on a continent.
    package(dmangos.world) void setCreaturePhase(Creature creature, uint phases)
    {
        static if (isWotlk)
        {
            if (creature.phaseOverride == phases)
                return;
            creature.phaseOverride = phases;
            const slot = objectSlot(creature);
            if (slot == uint.max)
                return;
            rememberCreaturePhase(creature.guid, phases);
            updateObjectVisibility(creature);
            if (replicator !is null && at(slot).replicatedTo.length)
            {
                import dmangos.world.cluster.replication : encodeState;

                const state = encodeState(creature, serverTime());
                foreach (peer; at(slot).replicatedTo)
                    replicator.create(peer, id, at(slot).cell, creature.guid, state, 0);
            }
        }
    }

    private void rememberCreaturePhase(ulong guid, uint phases)
    {
        static if (isWotlk)
        {
            if (phases)
                instancePhaseMasks[guid] = phases;
            else
                instancePhaseMasks.remove(guid);
        }
    }

    private void holdCreatureHere(MapObject object)
    {
        if (auto creature = cast(Creature) object)
        {
            creature.heldBy(this);
            rememberCreaturePhase(creature.guid, creature.phaseOverride);
        }
    }

    private Replica phasedReplica(ulong guid, ushort owner, const(ubyte)[] state)
    {
        auto replica = new Replica(guid, owner, state);
        rememberCreaturePhase(guid, replica.phaseOverride);
        return replica;
    }

    /// The world data's spawns that only some players see: by quest stage, and (3.3.5a) by phase.
    void sharePhases(const(QuestSpawnPhase[])[ulong] byQuest, const(uint)[ulong] byPhase)
    {
        questSpawnPhases = byQuest;
        spawnPhaseMasks = byPhase;
    }

    /**
     * The phases of the object `guid`: a listed spawn's own; on 3.3.5a the normal world's for any other spawn of the
     * world database (so a player only in other phases misses it); every phase for the rest (a summon, a pet, a
     * player; on 2.4.3, whose one phase aura shows its spawns without hiding the world, any unlisted spawn).
     */
    package(dmangos.world) uint spawnPhases(ulong guid) const
    {
        if (const instancePhase = guid in instancePhaseMasks)
            return *instancePhase;
        const listed = questSpawnKey(guid) in spawnPhaseMasks;
        if (listed)
            return *listed;
        return isWotlk && worldSpawn(guid) ? 1 : uint.max;
    }

    /// 3.3.5a: whether the creature `creature` and the player `unit` share a phase (anything else always does): a
    /// creature does not notice or fight a player in another phase.
    bool sharePhase(ulong creature, ulong unit)
    {
        if (!spawnPhaseMasks.length && !instancePhaseMasks.length)
            return true;
        const slot = slotFor(unit);
        if (slot == uint.max || at(slot).player is null)
            return true;
        return (spawnPhases(creature) & at(slot).player.state.phaseMask) != 0;
    }

    /// Whether `guid` is a creature or game object of the world database (a game master's too), not a summon or a pet.
    private static bool worldSpawn(ulong guid) pure nothrow
    {
        const high = highGuidOf(guid);
        return (isCreatureGuid(guid) || high == HighGuid.gameObject) && counterOf(guid) < temporaryCounterStart;
    }

    /// Whether `guid` is a spawn that only some players see (by quest stage or phase).
    private bool phasedSpawn(ulong guid) const
    {
        return (questSpawnPhases.length && questSpawnKey(guid) in questSpawnPhases)
            || (spawnPhaseMasks.length && questSpawnKey(guid) in spawnPhaseMasks)
            || (instancePhaseMasks.length && guid in instancePhaseMasks);
    }

    /**
     * Whether `viewer` may see and use the spawn `guid`, even before a replica has arrived: its quest stages
     * (`quest_spawn_phase`) allow it, and (3.3.5a) it shares one of the spawn's phases.
     */
    bool questSpawnVisible(const PlayerState viewer, ulong guid) const
    {
        if ((spawnPhaseMasks.length || instancePhaseMasks.length) && !(spawnPhases(guid) & viewer.phaseMask))
            return false;
        if (questSpawnPhases.length)
            if (const rules = questSpawnKey(guid) in questSpawnPhases)
                foreach (ref const rule; *rules)
                    if (!rule.allows(rule.quest in viewer.questStatus))
                        return false;
        return true;
    }
}
