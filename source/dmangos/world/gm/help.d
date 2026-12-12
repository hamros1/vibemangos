/**
 * Command discovery and player support information.
 *
 * Each command's action is a function here taking first the player who typed it (`gm`); the catalog
 * (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.help;

import std.typecons : Flag, No, Yes;

import dmangos.world.gm.call;
import dmangos.world.cluster.hooks : ClusterHooks;
import dmangos.world.social.grouphandlers : Grouping;
import dmangos.world.character : PlayerDirectory;
import dmangos.world.data.worlddata : WorldData;

import dmangos.world.character : Character;

import core.time : seconds;
import std.algorithm.searching : countUntil;
import std.format : format;
import std.math : sqrt;
import std.uni : toLower;
import dmangos.world.gm.commands : ChatColor, Rest, trimSpaces;
import dmangos.world.core.context : PresenceFlags;
import dmangos.world.objects.movement : Position;
import dmangos.world.objects.updatefields : UNIT_FIELD_MOUNTDISPLAYID;
import dmangos.world.gm.commands : Commands;
import dmangos.world.core.remoteplayers : RemotePlayers;
import dmangos.world.core.sessions : Sessions;
import dmangos.world.core.context : WorldContext;

/// `.help [command]`: a command's syntax and description, or a group's actions.
Result handleHelpCommand(GmCall gm, Rest command = Rest.init)
{
    return (gm.browseCommands(command, help: true)) ? Result.done : Result.syntax;
}

/// `.commands [prefix]`: the commands this player may use, or those starting with `filter`.
Result handleCommandsCommand(GmCall gm, Rest filter = Rest.init)
{
    return (gm.browseCommands(filter, help: false)) ? Result.done : Result.syntax;
}

/// `.help` (`help`) or `.commands` for `query`, with or without its leading dot.
bool browseCommands(GmCall gm, string query, bool help)
{
    if (query.length && query[0] == '.')
        query = query[1 .. $];
    string args = query;
    const match = gm.self.commands.readCommand(args, help);
    if (!query.length)
        gm.self.commands.showCommandList(Commands.CommandMatch.init);
    else if (match.row is null && !help)
        gm.self.commands.showCommandList(Commands.CommandMatch.init, query);
    else if (match.row is null || trimSpaces(args).length)
        gm.self.commands.unknownCommand();
    else if (match.row.children.length)
        gm.self.commands.showCommandList(match);
    else
        gm.self.commands.showCommandHelp(match);
    return true;
}

/// `.start [race]`: the selected player is sent to its race's starting area, or to `raceName`'s.
Result handleStartCommand(GmCall gm, WorldData worldData, string raceName = null)
{
    static immutable string[12] races = ["", "human", "orc", "dwarf", "nightelf", "undead", "tauren", "gnome",
        "troll", "", "bloodelf", "draenei"];
    auto target = gm.selectedPlayer(No.showError);
    if (target is null || raceName.length == 2)
        return Result.syntax;
    uint raceId;
    string race;
    if (raceName.length < 2)
    {
        raceId = target.state.race;
        if (raceId >= races.length || races[raceId].length == 0)
            return Result.syntax;
        race = races[raceId];
    }
    else
    {
        race = raceName.toLower;
        const found = races[].countUntil(race); // `race` is not empty: never one of the gaps
        if (found <= 0)
        {
            gm.fail("Invalid start location! Valid locations are: human, dwarf, gnome, nightelf, "
                ~ "draenei, orc, troll, tauren, undead, bloodelf");
            return Result.done;
        }
        raceId = cast(uint) found;
    }

    // The first class the race can be: they all start in the same place.
    typeof(worldData.createInfo(0, 0)) info;
    foreach (ubyte classId; 1 .. 11)
        if ((info = worldData.createInfo(cast(ubyte) raceId, classId)) !is null)
            break;
    if (info is null)
    {
        gm.fail("Internal error: Could not find create info.");
        return Result.done;
    }
    gm.ok(format!"Sending %s to the %s starting area."(target.state.name, race));
    target.travel.commandTeleport(info.map, Position(info.x, info.y, info.z, 0));
    return Result.done;
}

/// `.cluster status`: this node's knowledge of its cluster (`dmangos.world.cluster.status`).
Result handleClusterStatusCommand(GmCall gm, ClusterHooks cluster)
{
    if (cluster.status is null)
    {
        gm.say("This server is not clustered: it is one node.");
        return Result.done;
    }
    foreach (line; cluster.status())
        gm.say(line);
    return Result.done;
}

/// `.server info`: players and staff online (in a cluster, on every node), uptime and latency.
Result handleInfoCommand(GmCall gm, WorldContext context, RemotePlayers remotePlayers, PlayerDirectory players)
{
    uint staff, count;
    ulong latency;
    foreach (other; players.onlinePlayers)
    {
        ++count;
        latency += Grouping.sessionOf(other).latencyMs;
        if (other.isStaff)
            ++staff;
    }
    const elsewhere = remotePlayers.all;
    foreach (ref remote; elsewhere)
        if (remote.entry.flags & PresenceFlags.staff)
            ++staff;
    const uptime = gm.unixTime - context.startTime;
    gm.ok("dmangos  ·  Server status");
    gm.say(format!"%s players online  ·  %s staff  ·  Uptime %sd %02d:%02d:%02d"
        (count + elsewhere.length, staff, uptime / 86_400, uptime / 3600 % 24, uptime / 60 % 60, uptime % 60));
    if (count)
        gm.say(format!"Local latency averages %.1f ms."(cast(double) latency / count));
    return Result.done;
}

/// `.server netstatus`: this node's connection counts.
Result handleNetworkStatusCommand(GmCall gm, Sessions sessions)
{
    gm.info(format!"Local connections: %s active  ·  %s peak  ·  %s accepted"
        (sessions.sessionCount, sessions.peakSessions, sessions.acceptedSessions));
    return Result.done;
}

/// `.dismount`: the selected player or creature (oneself without a selection) dismounted.
Result handleDismountCommand(GmCall gm)
{
    auto target = gm.selectedPlayer(No.showError);
    auto creature = target is null ? gm.selectedCreature(No.showError) : null;
    if (target is null && creature is null)
    {
        gm.fail("No target found.");
        return Result.done;
    }
    ref values = target !is null ? target.state.values : creature.values;
    if (values.get!UNIT_FIELD_MOUNTDISPLAYID == 0)
    {
        gm.fail("Target is not mounted.");
        return Result.done;
    }
    values.set!UNIT_FIELD_MOUNTDISPLAYID(0u);
    if (target !is null)
        target.flushPlayerChanges();
    else
        gm.map.flushObjectChanges(creature);
    gm.ok("Now unmounted.");
    return Result.done;
}

/// `.server save`: the selected player saved, if its periodic save is less than 5 minutes away.
@needs(Target.player)
Result handleSaveCommand(GmCall gm)
{
    auto target = gm.target;
    if (target.saveTimer.interval - target.saveTimer.elapsed >= 300.seconds)
    {
        gm.fail("You can only save once every 5 minutes.");
        return Result.done;
    }
    target.gmActions.savePlayer();
    gm.ok(format!"Saved %s."(target.state.name));
    return Result.done;
}

/// `.gm list`: the staff online (in a cluster, on every node), with their roles.
Result handleGmListCommand(GmCall gm, RemotePlayers remotePlayers, PlayerDirectory players)
{
    bool first = true;
    const viewerIsStaff = gm.self.isStaff;
    const onlyActive = gm.settings.gamemasterListOnlyActiveGMs;
    void list(string name, string roles, bool tagOn)
    {
        if (onlyActive && !tagOn && !viewerIsStaff)
            return;
        if (first)
            gm.ok("Active GMs");
        if (gm.settings.gamemasterHidePermissions && !viewerIsStaff)
            gm.say(" - " ~ name);
        else if (onlyActive && !tagOn)
            gm.sayIn(ChatColor.grey, format!" - %s [%s]"(name, roles));
        else
            gm.say(format!" - %s [%s]"(name, roles));
        first = false;
    }

    foreach (other; players.onlinePlayers)
        if (other.isStaff)
            list(other.state.name, Grouping.sessionOf(other).staffRoles, other.state.gmTagOn);
    foreach (ref remote; remotePlayers.all)
        if (remote.entry.flags & PresenceFlags.staff)
            list(remote.entry.name, remote.entry.staffRoles, (remote.entry.flags & PresenceFlags.gmTag) != 0);
    if (first)
        gm.say("There are no GMs currently logged in on this server.");
    return Result.done;
}

/// `.debug rangecheck`: the distances to the selected unit.
Result handleRangeCheckCommand(GmCall gm)
{
    const guid = gm.selection;
    gm.say("=== RANGE CHECK ===");
    if (guid == 0)
    {
        gm.fail("No selection.");
        return Result.done;
    }
    Position at;
    if (auto other = gm.map.find(guid))
        at = other.state.position;
    else if (auto object = gm.map.findObject(guid))
        at = object.position;
    else
    {
        gm.fail("Invalid selection.");
        return Result.done;
    }
    const own = gm.position;
    const dx = at.x - own.x, dy = at.y - own.y, dz = at.z - own.z;
    const float distanceSq = dx * dx + dy * dy + dz * dz;
    gm.say(format!"GetDistanceSq  :   %u"(cast(uint) distanceSq));
    gm.say(format!"CalcDistance   :   %u"(cast(uint) sqrt(distanceSq)));
    gm.say(format!"GetDistance2dSq:   %u"(cast(uint)(dx * dx + dy * dy)));
    return Result.done;
}

/// `.logcomment <comment>`: a note in the GM log.
Result handleGmLogCommentCommand(GmCall gm, Rest comment)
{
    gm.ok("GM log updated: " ~ comment);
    gm.log("Logcomment: " ~ comment);
    return Result.done;
}

