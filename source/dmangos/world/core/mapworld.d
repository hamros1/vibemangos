/**
 * The role a map holds of its world (`Map.world`): see `MapWorld`.
 */
module dmangos.world.core.mapworld;

import dmangos.cluster.services : ServiceHost;
import dmangos.scripting.registry : ScriptRuntime;
import dmangos.world.character : PlayerDirectory;
import dmangos.world.cluster.hooks : ClusterHooks;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.social.group : Groups;
import dmangos.world.social.grouprelay : GroupRelay;
import dmangos.world.core.idsource : IdSource;
import dmangos.world.creatures.deaths : DeadCreatures;
import dmangos.world.creatures.linking : Linking;
import dmangos.world.cluster.creatureloans : CreatureLoans;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.world.core.map : Inhabitant, Map, MapObject;
import dmangos.world.objects.respawns : ObjectRespawns;
import dmangos.world.objects.scriptrunner : ObjectScripts;
import dmangos.world.character.player : PlayerState;
import dmangos.world.spells.remotespells : RemoteSpells;
import dmangos.world.cluster.replication : Replica;
import dmangos.world.core.scriptworld : ScriptWorld;
import dmangos.world.objects : UpdateValues;
import dmangos.world.data.worlddata : SpawnDataTemplate;
import dmangos.world.core.worldenvironment : WorldEnvironment;
import dmangos.world.instances.titanrunes : TitanRunes;

/// What happens on a map, told to its world by the map where it happens. (A part of `MapWorld`.)
interface MapNews
{
    void objectArrived(Map map, MapObject object); /// `object` came onto `map`.
    void objectLeft(Map map, MapObject object); /// `object` left `map`.
    void playerAdded(Map map, Inhabitant who); /// a player was added to `map`.
    void creatureDies(Map map, Creature c); /// `c` died on `map`.
    void trapSprung(Map map, Inhabitant who, GameObject trap); /// `who` sprang `trap`.
    void waypointScript(Map map, Creature creature, uint scriptId); /// `creature` reached a waypoint with a script.
    void questActorChanged(Map map, Creature creature, ulong player, bool immediate); /// what `player` sees of it changed.
    void checkpointCreatureFight(Map map, Creature creature); /// `creature`'s fight is worth a checkpoint.
    void replicaNoticing(Inhabitant who, Replica replica); /// `replica` (another node's) came into `who`'s sight.
    void startRelay(int id, Map map, ulong source, ulong target); /// start the relay script `id`.
}

/// What a map asks its world. (A part of `MapWorld`.)
interface MapQuestions
{
    /// Waits for this node's writes to reach its database; false if one was refused or they do not get through soon.
    bool settleWrites();
    bool battlegroundPaused(Map map); /// whether `map`'s battleground is paused.
    /// 3.3.5a: whether `player`'s battle on `map` gives it achievement criterion `criterion`.
    bool battlegroundFeat(Map map, uint criterion, ulong player);
    bool keepsIdleObjectLoaded(Map map, MapObject object); /// whether `object` stays loaded with no one near.
    bool lendsCreatures(const Map map) const; /// whether `map`'s creatures may be lent to another node.
    bool swingsRemotely(const Map map) const; /// whether swings on `map` may be resolved on another node.
    uint groupIdOf(ulong player); /// `player`'s group, 0 if none.
    uint groupViewerFaction(ulong target, const ref UpdateValues fields, const PlayerState viewer) const; /// faction shown.
    const(SpawnDataTemplate)* spawnDataFor(uint guid) const; /// spawn `guid`'s data template, or null.
    /// Where the kill of a creature by `guid` (not on `map_`) is credited: its node and level; node 0 if here.
    imported!"std.typecons".Tuple!(ushort, "node", uint, "level") remoteKillRecipient(ulong guid, Map map_);
}

/// The subsystems that act on what happens on maps. (A part of `MapWorld`.)
interface MapSystems
{
    @property ScriptRuntime scripts(); ///
    @property DeadCreatures deadCreatures(); ///
    @property Linking links(); ///
    @property CreatureLoans loans(); ///
    @property ObjectRespawns objectRespawns(); ///
    @property ObjectScripts objectScripts(); ///
    @property RemoteSpells remoteSpells(); ///
    @property Groups groups(); ///
    @property GroupRelay groupRelay(); ///
    @property ServiceHost services(); /// the cluster services this node hosts and calls
    @property ClusterHooks cluster(); /// how this node reaches the others (null hooks alone)
    /// 3.3.5a: the Titan Rune protocols of the dungeon copies (`dmangos.world.instances.titanrunes`).
    @property TitanRunes titanRunes();
}

/**
 * What a map tells its world of, and asks it (`Map.world`): objects arriving and leaving, deaths, traps sprung,
 * checkpoints, the creatures it lends and the swings it sends elsewhere, and the subsystems that act on them. The
 * role a map holds instead of the whole world context (docs/ARCHITECTURE.md, "Dependencies"); `WorldContext`
 * implements it.
 */
interface MapWorld : WorldEnvironment, ScriptWorld, PlayerDirectory, IdSource, MapNews, MapQuestions, MapSystems
{
}
