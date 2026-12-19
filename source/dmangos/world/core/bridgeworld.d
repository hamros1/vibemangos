/// The world state and services used by a cluster bridge.
module dmangos.world.core.bridgeworld;

import dmangos.cluster.protocol : KillShare, ScriptSignal;
import dmangos.cluster.services : ServiceHost;
import dmangos.protocol.opcodes : Opcode;
import dmangos.world.character : PlayerDirectory;
import dmangos.world.cluster.hooks : ClusterHooks;
import dmangos.world.core.idsource : IdSource;
import dmangos.world.core.map : Map, MapDirectory;
import dmangos.world.core.remoteplayers : RemotePlayers;
import dmangos.world.core.scriptcredits : ScriptCredits;
import dmangos.world.core.sessions : Sessions;
import dmangos.world.core.worldenvironment : WorldEnvironment;
import dmangos.world.creatures.dbscripts : DbScripts;
import dmangos.world.data.database : WorldAccount;
import dmangos.world.instances.dungeons : Dungeons;
import dmangos.world.session : WorldSession;
import dmangos.world.social.group : Groups;
import dmangos.world.social.grouprelay : GroupRelay;
import dmangos.world.social.groupservice : GroupService;
import dmangos.world.spells.remotespells : RemoteSpells;

/// Operations that need the current state of the whole node.
interface ClusterBridgeWorld
{
    Map[] allMaps();
    bool databaseStalled();
    bool localWritesSettled();
    void presenceLost(ushort peer);
    void deliverToOwn(Opcode opcode, const(ubyte)[] body_, bool staffOnly);
    void killShareArrived(const ref KillShare share);
    void guildReloaded(uint id, bool arenaTeam);
    void guildToMembersHere(uint guild, Opcode opcode, const(ubyte)[] body_, uint right);
    void guildInvitationArrived(ulong target, uint guild, ulong inviter, string inviterName, string guildName,
        bool arenaTeam);
    void scriptSignalArrived(const ref ScriptSignal signal);
}

/// The dependencies assembled when a world node starts its bridge.
struct ClusterBridgeServices
{
    ClusterBridgeWorld world;
    WorldEnvironment env;
    MapDirectory maps;
    PlayerDirectory players;
    IdSource ids;
    ClusterHooks cluster;
    Groups groups;
    GroupRelay groupRelay;
    RemoteSpells remoteSpells;
    ServiceHost services;
    Dungeons dungeons;
    GroupService groupService;
    Sessions sessions;
    RemotePlayers remotePlayers;
    ScriptCredits scriptCredits;
    DbScripts dbScripts;
    WorldSession delegate(WorldAccount, ushort) newOwnerSession;
}
