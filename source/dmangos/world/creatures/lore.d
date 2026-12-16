/**
 * What a creature's AI knows of its world (`CreatureCasting.lore`), and what a spell's caster reaches it through
 * (`Caster.context`): the environment and new ids, the spells' and the scripts' data it casts and talks by, its
 * paths, summons, signals, the zone it defends, and the subsystems its spells reach. The role a creature holds instead
 * of the whole world context (docs/ARCHITECTURE.md, "Dependencies"); `WorldContext` implements it.
 *
 * It does not extend `MapWorld` or `ScriptWorld` but repeats what it takes of them: `Creature` holds it, and those
 * modules' imports lead back to `creature.d`, a cycle dmd cannot compile (`mapworld.d` as the root crashes it).
 */
module dmangos.world.creatures.lore;

import dmangos.scripting.api : ActionResult, EntityRef, Location, Waypoint;
import dmangos.scripting.registry : ScriptHandle, ScriptRuntime;
import dmangos.world.character : Character;
import dmangos.world.cluster.hooks : ClusterHooks;
import dmangos.world.creatures.creature : Creature, TempSpawnType, VirtualItem;
import dmangos.world.creatures.dbscripts : DbScriptType, ScriptUnique;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.world.social.group : Groups;
import dmangos.world.core.idsource : IdSource;
import dmangos.world.core.map : Map;
import dmangos.world.objects.movement : Position;
import dmangos.world.creatures.npcdata : BroadcastText;
import dmangos.world.objects.scriptrunner : ObjectScripts;
import dmangos.world.session.opcodes : ChatType;
import dmangos.world.spells.remotespells : RemoteSpells;
import dmangos.world.events.scourge : InvasionFollower;
import dmangos.world.objects.ships : Ships;
import dmangos.world.events.wareffort : WarEffortFollower;
import dmangos.world.data.worlddata : SpellListEntry;
import dmangos.cluster.services : ServiceHost;
import dmangos.world.core.worldenvironment : WorldEnvironment;
import dmangos.world.creatures.motion : WaypointNode;

/// The data a creature casts, talks and moves by. (A part of `CreatureLore`.)
interface LoreData
{
    const(SpellListEntry)[] spellList(uint id); /// spell list `id`'s spells (`creature_spell_list`)
    const(uint)[] spellScriptTargets(uint spell, size_t effect = size_t.max); /// `spell_script_target`'s entries
    uint scriptTargetExclusions(uint spell, uint entry) const; /// the effects of `spell` passing over `entry`
    const(BroadcastText)* broadcastText(uint id); /// a `broadcast_text` row, or null
    const(BroadcastText)* scriptText(int entry); /// a `script_texts` row, or null
    uint scriptTextSound(int entry); /// its sound (0: none)
    float listenRange(ChatType type); /// how far a creature's say, yell or emote is heard
    uint displayOf(uint entry); /// a model of creature `entry`
    VirtualItem virtualItem(uint entry); /// how item `entry` shows in a creature's hand
    float creatureBaseDamage(uint level, uint unitClass); /// a creature's base damage at `level`
    const(Waypoint)[] escortPath(uint entry); /// an escort's path
    const(WaypointNode)[] creaturePath(uint entry, uint guid, uint pathId = 0); /// ditto
    uint[2] zoneAndAreaAt(uint map, Position at); /// the zone and area at `at`
    bool conditionMet(uint id, ulong player); /// whether condition `id` holds for `player`
    bool worldStateExpressionMet(Map map, uint expression); /// whether a world state expression holds on `map`
}

/// The players, as a creature meets them. (A part of `CreatureLore`.)
interface LorePlayers
{
    Character onlinePlayer(ulong guid); /// a player this node simulates, or null
    Character onlinePlayer(string name); /// ditto
    bool sameGroup(ulong a, ulong b); /// whether two players are in one group
    void teleportBySpell(ulong guid, uint spell); /// a spell's teleport of player `guid`
}

/// What a creature does in the world: it summons, places, changes and sends home. (A part of `CreatureLore`.)
interface LoreDeeds
{
    Creature summonCreature(Map map, uint entry, Position at, TempSpawnType type, uint durationMs, ulong summoner,
        uint phases = 0);
    Creature summon(Map map, uint entry, Position at, uint type, uint durationMs, ulong summoner, uint phases = 0); /// ditto
    bool summonSpot(uint id, out Position at, out uint seconds); /// a `creature_ai_summons` row
    GameObject summonCreatureTrap(Map map, Creature owner, uint entry, Position at, uint seconds); /// a creature's trap
    /// A wild game object placed by a spell or script (`DbScripts.placeWildGameObject`).
    void placeWildGameObject(Map map, uint entry, Position at, uint duration, ushort from = 0, bool forwarded = false);
    /// Whether such an object waits in the outdoor queue (a cluster: its cell's owner places it), and queues one.
    bool usesOutdoorObjectQueue(Map map, uint entry, uint duration);
    bool queueOutdoorObject(Map map, uint entry, Position at, uint duration); /// ditto
    bool changeEntry(Creature creature, uint entry); /// `creature` becomes one of `entry`
    /// The game objects of `entry` within `range` of `near` that are not there come back (for `seconds`); how many.
    uint respawnObjectsNear(Map map, uint entry, Location near, float range, uint seconds);
    /// A `MailTemplate.dbc` letter from creature `sender` to character `guid`, in `delay` seconds.
    void templateLetter(uint mailTemplate, uint sender, uint guid, uint money = 0, uint delay = 0);
    void sendCreatureHome(Map map, Creature c); /// `c` goes home (evades)
    void zoneUnderAttack(Map map, Creature defender, ulong attacker); /// `defender`'s zone hears it attacked
    void dungeonFight(uint instance, EntityRef creature, EntityRef enemy); /// a fight in a dungeon copy
}

/// Its scripts, and the others': spell scripts, database scripts, signals. (A part of `CreatureLore`.)
interface LoreScripts
{
    ScriptHandle spellScript(uint id); /// the script of spell `id`; no handle if none serves it
    @property ScriptRuntime scriptRuntime(); /// the server's scripts
    /// Starts the database script `id` of `type` on `map`; false if there is none.
    bool startScript(DbScriptType type, uint id, Map map, ulong source, ulong target,
        ScriptUnique unique = ScriptUnique.no);
    void startRelay(int id, Map map, ulong source, ulong target); /// starts the relay script `id`
    void scriptedEvent(uint event, Map map, ulong source, ulong target); /// world event `event` happened
    ActionResult signalCreature(Map map, EntityRef from, EntityRef to, uint id, int value); /// a signal to `to`
    void signalDungeon(uint instance, EntityRef from, uint id, int value); /// ... to a dungeon copy's script
    void signalWorldMap(Map map, EntityRef from, uint id, int value); /// ... to a map's scripts
    int askDungeon(uint instance, EntityRef from, uint id); /// a dungeon copy's script's answer
    int askWorld(uint map, EntityRef from, uint id); /// ... a continent's
}

/// The subsystems its spells and scripts reach. (A part of `CreatureLore`.)
interface LoreSystems
{
    @property ClusterHooks cluster(); /// how this node reaches the others (null hooks alone)
    @property Ships fleet(); /// the ships and zeppelins
    @property Groups groups(); /// the groups
    @property RemoteSpells remoteSpells(); /// the spells resolved across nodes
    @property ScriptRuntime scripts(); /// the server's scripts
    @property ObjectScripts objectScripts(); /// the game objects' and creatures' running scripts
    @property ServiceHost services(); /// the cluster services this node hosts and calls
    @property InvasionFollower invasionHere(); /// the Scourge invasion, as this node follows it
    @property WarEffortFollower warEffortHere(); /// the Ahn'Qiraj war effort, as this node follows it
}

/// See the module documentation: all a creature's spells and scripts reach, as its parts.
interface CreatureLore : WorldEnvironment, IdSource, LoreData, LorePlayers, LoreDeeds, LoreScripts, LoreSystems
{
}
