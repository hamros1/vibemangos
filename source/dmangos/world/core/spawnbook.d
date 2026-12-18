/**
 * The world's spawns as its parts reach them: where each spawn is in the world data, the factories and the spawner
 * that make creatures and game objects of them, the creatures' pools, and when a dead spawn may come back (a dungeon
 * boss dead, a pool's reroll). The role a part takes for its spawns instead of the whole world context
 * (docs/ARCHITECTURE.md, "Dependencies"); `WorldContext` implements it.
 */
module dmangos.world.core.spawnbook;

import dmangos.world.core.map : Map;
import dmangos.world.core.spawner : Spawner;
import dmangos.world.creatures.creature : Creature, CreatureSpawn;
import dmangos.world.creatures.factory : CreatureFactory;
import dmangos.world.creatures.pools : CreaturePools;
import dmangos.world.data.worlddata : PoolMember;
import dmangos.world.instances.dungeons : Dungeons;
import dmangos.world.objects.factory : GameObjectFactory;
import dmangos.world.objects.gameobject : GameObjectSpawn;

/// See the module documentation.
interface SpawnBook
{
    /// Creature spawn guid -> its index in the world data's creature spawns (`dmangos.world.objects.spawnindex`).
    @property ref size_t[uint] spawnIndex();
    /// ditto, game object spawns
    @property ref size_t[uint] gameObjectSpawnIndex();
    /// Indexes the spawns again (after the world data's spawns changed).
    void indexSpawns();
    /// The spawn of creature spawn guid `guid`; null if unknown.
    const(CreatureSpawn)* creatureSpawnOf(uint guid);
    /// ditto, a game object's
    const(GameObjectSpawn)* gameObjectSpawnOf(uint guid);

    /// Makes creatures from their spawns, and other entries or levels of them.
    @property CreatureFactory creatureFactory();
    @property const(CreatureFactory) creatureFactory() const; /// ditto
    /// Makes game objects from their spawns.
    @property GameObjectFactory objectFactory();
    @property const(GameObjectFactory) objectFactory() const; /// ditto
    /// Which spawns of a cell come up as it loads.
    @property Spawner spawner();
    @property const(Spawner) spawner() const; /// ditto
    /// The creatures' spawn pools.
    @property CreaturePools creaturePools();
    @property const(CreaturePools) creaturePools() const; /// ditto

    /// A dead creature of dungeon copy `m` (its corpse `corpse`, or null) is back now.
    void respawnInCopy(Map m, const(CreatureSpawn)* spawn, Creature corpse);
    /// Spawn `guid`, dead and waiting, is due now.
    void respawnSpawnNow(uint guid);
    /// Whether `spawn`, a slave in a dungeon copy (`state`), waits on its master's death or life.
    bool cantSpawnWhileBossDead(const ref CreatureSpawn spawn, const(Dungeons.InstanceState)* state);
    /// A pooled spawn's respawn time is up: whether it comes back itself (else `respawnIn` the member rolled).
    bool rerolledBack(PoolMember.Kind kind, uint guid, scope void delegate(uint member) respawnIn);
}
