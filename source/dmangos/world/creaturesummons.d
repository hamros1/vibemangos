/**
 * Creatures summoned (by spells, scripts and the creatures' AI: not saved, never respawned, gone as their type says)
 * and pets' creatures made. The world context makes it, and forwards its summoning methods to it
 * (docs/ARCHITECTURE.md, "Dependencies").
 */
module dmangos.world.creaturesummons;

import std.random : Random;
import dmangos.world.creature : Creature, CreatureSpawn, TempSpawn, TempSpawnType;
import dmangos.world.idsource : IdSource;
import dmangos.world.instancescripting : InstanceScript;
import dmangos.world.map : Map;
import dmangos.world.movement : Position;
import dmangos.world.worldenvironment : WorldEnvironment;

/// See the module documentation.
final class CreatureSummons
{
    private WorldEnvironment env;
    private IdSource ids;
    private Creature delegate(const(CreatureSpawn)* spawn, uint petNumber) makeCreature;
    private InstanceScript delegate(uint instance) instanceScript;
    private Random* random;

    /// What it runs on (`env`), where its counters come from (`ids`), how a creature is made, the dungeon copies'
    /// scripts, and the world's spawn randomness (shared, so a test seeding it decides where summons stand).
    this(WorldEnvironment env, IdSource ids, Creature delegate(const(CreatureSpawn)*, uint) makeCreature,
        InstanceScript delegate(uint) instanceScript, Random* random)
    {
        this.env = env;
        this.ids = ids;
        this.makeCreature = makeCreature;
        this.instanceScript = instanceScript;
        this.random = random;
    }

    /**
     * Summons a creature of `entry` at `at` on `world` (near `summoner` when
     * `at` is all zeros), not saved and never respawned, gone as `type` says after `durationMs`.
     */
    Creature summonCreature(Map world, uint entry, Position at, TempSpawnType type, uint durationMs,
        ulong summoner)
    {
        auto map = world;
        if (map is null)
            return null;
        auto creature = prepareCreatureSummon(map, entry, at, type, durationMs, summoner);
        if (creature !is null)
            publishCreatureSummon(map, creature);
        return creature;
    }

    /// Makes a summon that can be checkpointed before the map or clients see it.
    package Creature prepareCreatureSummon(Map map, uint entry, Position at, TempSpawnType type, uint durationMs,
        ulong summoner)
    {
        if (entry !in env.worldData.creatureTemplates || !resolveCreatureSummonPosition(map, summoner, at))
            return null;
        const counter = ids.nextTemporaryCounter();
        CreatureSpawn spawn = {guid: counter, entry: entry, map: map.id, x: at.x, y: at.y, z: at.z,
            orientation: at.orientation};
        auto creature = makeCreature(&spawn, 0);
        if (creature is null)
            return null;
        creature.summon = TempSpawn(type, durationMs, durationMs, summoner);
        creature.instanceId = map.instanceId;
        return creature;
    }

    package void publishCreatureSummon(Map map, Creature creature)
    {
        map.addObject(creature);
        map.wake(creature.guid);
        if (map.instanceId) // the dungeon's script hears of it as of any creature of the copy
            if (auto script = instanceScript(map.instanceId))
            {
                import dmangos.script.api : CreatureLoaded, EntityRef;

                script.raise(CreatureLoaded(EntityRef(creature.guid), true));
            }
    }

    package bool resolveCreatureSummonPosition(Map map, ulong summoner, ref Position at)
    {
        import std.math : cos, sin, PI;
        import std.random : uniform01;

        if (at.x != 0 || at.y != 0 || at.z != 0)
            return true;
        // A zero destination means a couple of yards from the summoner, on the ground.
        Position from;
        if (auto who = map.find(summoner))
            from = who.character.position;
        else if (auto o = map.findObject(summoner))
            from = o.position;
        else
            return false;
        const angle = uniform01(*random) * 2 * PI;
        at = Position(from.x + 2 * cos(angle), from.y + 2 * sin(angle), from.z, from.orientation);
        const ground = map.groundHeight(at.x, at.y, from.z + 2, false);
        if (ground > -100_000)
            at.z = ground;
        return true;
    }

    /**
     * A pet's creature: of `entry`, at `at` on `map`, not yet on the map (the owner's
     * session makes it its pet and adds it). Null if there is no such creature or model.
     */
    Creature makePetCreature(Map map, uint entry, uint number, Position at, uint handedOffCounter = 0)
    {
        if (map is null || entry !in env.worldData.creatureTemplates)
            return null;
        const counter = handedOffCounter ? handedOffCounter : ids.nextTemporaryCounter();
        CreatureSpawn spawn = {guid: counter, entry: entry, map: map.id, x: at.x, y: at.y, z: at.z,
            orientation: at.orientation};
        auto creature = makeCreature(&spawn, number);
        if (creature is null)
            return null;
        creature.summon = TempSpawn(TempSpawnType.manual, 0, 0, 0);
        creature.instanceId = map.instanceId;
        return creature;
    }

    /// Summons a creature of `entry` at `at` (all zeros: near `summoner`), going as `type`

    /// (`TempSpawnType`) says after `durationMs`; null if it could not be made.
    Creature summon(Map world, uint entry, Position at, uint type, uint durationMs, ulong summoner)
    {
        auto summoned = summonCreature(world, entry, at, cast(TempSpawnType) type, durationMs, summoner);
        if (summoned !is null && summoner) // its summoner's script hears of it (`EVENT_T_SUMMONED_UNIT`)
            if (auto by = world.creatureAt(summoner))
                if (by.ai !is null)
                    by.ai.summonedCreature(world, summoned);
        return summoned;
    }

    /// A `creature_ai_summons` row: where, and for how long; false if there is none.
    bool summonSpot(uint id, out Position at, out uint seconds)
    {
        if (const spot = id in env.worldData.eventAi.summons)
        {
            at = spot.position;
            seconds = spot.seconds;
            return true;
        }
        return false;
    }
}
