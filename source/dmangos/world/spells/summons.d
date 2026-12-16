/**
 * Creatures and game objects summoned (by spells, scripts and the creatures' AI: not saved, never respawned, gone
 * as their type says) and pets' creatures made. The world context makes it, and forwards its summoning methods to it
 * (docs/ARCHITECTURE.md, "Dependencies").
 */
module dmangos.world.spells.summons;

import std.typecons : Flag, No, Yes;

import std.random : Random;
import dmangos.world.creatures.creature : Creature, CreatureSpawn, TempSpawn, TempSpawnType;
import dmangos.world.core.idsource : IdSource;
import dmangos.world.instances.scripthost : InstanceScript;
import dmangos.world.objects.gameobject : GameObject, GameObjectSpawn;
import dmangos.world.core.map : GameObjectOnMap, Map;
import dmangos.scripting.api : Location;
import dmangos.world.objects.movement : Position;
import dmangos.world.core.worldenvironment : WorldEnvironment;
import dmangos.world.core.scriptworld : ScriptWorld;
import dmangos.world.creatures.factory : CreatureFactory;
import dmangos.world.objects.factory : GameObjectFactory;

/// See the module documentation.
final class Summons
{
    private WorldEnvironment env;
    private IdSource ids;
    private ScriptWorld scripts;
    private CreatureFactory creatures;
    private GameObjectFactory objects;
    private Random* random;
    private long[GameObjectOnMap]* expiringObjects;

    /// What it runs on (`env`), where its counters come from (`ids`), the dungeon copies' scripts (`scripts`), the
    /// factories that make its creatures and game objects, the world's spawn randomness (shared, so a test seeding
    /// it decides where summons stand), and when the summoned objects go (the world's, which its scripts and
    /// migration read too).
    this(WorldEnvironment env, IdSource ids, ScriptWorld scripts, CreatureFactory creatures,
        GameObjectFactory objects, Random* random, long[GameObjectOnMap]* expiringObjects)
    {
        this.env = env;
        this.ids = ids;
        this.scripts = scripts;
        this.creatures = creatures;
        this.objects = objects;
        this.random = random;
        this.expiringObjects = expiringObjects;
    }

    /**
     * Summons a creature of `entry` at `at` on `map` (near `summoner` when
     * `at` is all zeros), not saved and never respawned, gone as `type` says after `durationMs`.
     */
    Creature summonCreature(Map map, uint entry, Position at, TempSpawnType type, uint durationMs,
        ulong summoner, uint phases = 0)
    {
        if (map is null)
            return null;
        auto creature = prepareCreatureSummon(map, entry, at, type, durationMs, summoner);
        if (creature !is null)
        {
            if (phases)
                map.setTemporaryCreaturePhase(creature.guid, phases);
            publishCreatureSummon(map, creature);
        }
        return creature;
    }

    /// Makes a summon that can be checkpointed before the map or clients see it.
    package(dmangos.world) Creature prepareCreatureSummon(Map map, uint entry, Position at, TempSpawnType type, uint durationMs,
        ulong summoner)
    {
        if (entry !in env.worldData.creatureTemplates || !resolveCreatureSummonPosition(map, summoner, at))
            return null;
        const counter = ids.nextTemporaryCounter();
        CreatureSpawn spawn = {guid: counter, entry: entry, map: map.id, x: at.x, y: at.y, z: at.z,
            orientation: at.orientation};
        auto creature = creatures.make(&spawn, 0, map.difficulty); // (its difficulty's template)
        if (creature is null)
            return null;
        creature.summon = TempSpawn(type, durationMs, durationMs, summoner);
        creature.instanceId = map.instanceId;
        return creature;
    }

    package(dmangos.world) void publishCreatureSummon(Map map, Creature creature)
    {
        map.addObject(creature);
        map.wake(creature.guid);
        if (map.instanceId) // the dungeon's script hears of it as of any creature of the copy
            if (auto script = scripts.instanceScript(map.instanceId))
            {
                import dmangos.scripting.api : CreatureLoaded, EntityRef;

                script.raise(CreatureLoaded(EntityRef(creature.guid), true));
            }
    }

    package(dmangos.world) bool resolveCreatureSummonPosition(Map map, ulong summoner, ref Position at)
    {
        import std.math : cos, sin, PI;
        import std.random : uniform01;

        if (at.x != 0 || at.y != 0 || at.z != 0)
            return true;
        // A zero destination means a couple of yards from the summoner, on the ground.
        Position from;
        if (auto who = map.find(summoner))
            from = who.state.position;
        else if (auto o = map.findObject(summoner))
            from = o.position;
        else
            return false;
        const angle = uniform01(*random) * 2 * PI;
        at = Position(from.x + 2 * cos(angle), from.y + 2 * sin(angle), from.z, from.orientation);
        const ground = map.groundHeight(at.x, at.y, from.z + 2, No.swim);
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
        auto creature = creatures.make(&spawn, number, false);
        if (creature is null)
            return null;
        creature.summon = TempSpawn(TempSpawnType.manual, 0, 0, 0);
        creature.instanceId = map.instanceId;
        return creature;
    }

    /// Summons a creature of `entry` at `at` (all zeros: near `summoner`), going as `type`
    /// (`TempSpawnType`) says after `durationMs`; null if it could not be made.
    Creature summon(Map map, uint entry, Position at, uint type, uint durationMs, ulong summoner, uint phases = 0)
    {
        auto summoned = summonCreature(map, entry, at, cast(TempSpawnType) type, durationMs, summoner, phases);
        if (summoned !is null && summoner) // its summoner's script hears of it (`EVENT_T_SUMMONED_UNIT`)
            if (auto by = map.creatureAt(summoner))
                if (by.ai !is null)
                    by.ai.summonedCreature(summoned);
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

    /// A game object of `entry` at `at` on `map`, of no spawn of the map's (it is in no
    /// other copy, and comes back nowhere), gone after `seconds` (0: with the map); null if there is no such object.
    /// A game object nobody owns (a spell's, `dmangos.world.creatures.guardians`) at `at`, for `seconds` (0: for good).
    GameObject summonWildGameObject(Map map, uint entry, Position at, uint seconds)
    {
        return summonGameObjectAt(map, entry, Location(at.x, at.y, at.z, at.orientation), seconds);
    }

    /**
     * A creature's trap (`SPELL_EFFECT_SUMMON_OBJECT_SLOT1` .. 4 of a creature's cast: a hunter mob's Immolation
     * Trap): `entry` at `at` for `seconds` (0: until it goes), made by `owner` at its level, so that its owner casts
     * the trap's spell at an enemy that steps in (`trapSprung`) and players see it as they see a hunter's.
     */
    package(dmangos.world) GameObject summonCreatureTrap(Map map, Creature owner, uint entry, Position at, uint seconds)
    {
        import dmangos.world.objects.updatefields : GAMEOBJECT_LEVEL, OBJECT_FIELD_CREATED_BY, UNIT_FIELD_LEVEL;

        auto go = prepareGameObjectSummon(map, entry, Location(at.x, at.y, at.z, at.orientation));
        if (go is null)
            return null;
        go.owner = owner.guid;
        go.values.set!OBJECT_FIELD_CREATED_BY(owner.guid);
        go.values.set!GAMEOBJECT_LEVEL(owner.values.level);
        publishGameObjectSummon(map, go, seconds ? env.unixTime + seconds : 0);
        return go;
    }

    package(dmangos.world) GameObject summonGameObjectAt(Map map, uint entry, Location at, uint seconds)
    {
        auto go = prepareGameObjectSummon(map, entry, at);
        if (go !is null)
            publishGameObjectSummon(map, go, seconds ? env.unixTime + seconds : 0);
        return go;
    }

    package(dmangos.world) GameObject prepareGameObjectSummon(Map map, uint entry, Location at)
    {
        import std.math : cos, sin;

        if (entry !in env.worldData.gameObjectTemplates)
            return null;
        auto spawn = GameObjectSpawn(ids.nextTemporaryCounter(), entry, map.id, at.x, at.y, at.z);
        spawn.orientation = at.orientation;
        spawn.rotation = [0, 0, sin(at.orientation / 2), cos(at.orientation / 2)];
        auto go = objects.make(spawn);
        go.instanceId = map.instanceId;
        return go;
    }

    package(dmangos.world) void publishGameObjectSummon(Map map, GameObject go, long expires)
    {
        if (expires)
            (*expiringObjects)[GameObjectOnMap(map, go.guid)] = expires;
        map.addObject(go);
    }
}
