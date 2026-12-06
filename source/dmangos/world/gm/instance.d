/**
 * The instance commands: `.instance reset`, `.instance resetall`, `.instance shutdown`,
 * `.instance info`, `.instance exit`, and `.character showinstances`, on this server's instances
 * (`WorldContext`'s copies and binds). Their behaviour and messages match ArcEmu 2.4.3's exactly.
 * Vanilla has one difficulty, the one the messages call "normal"; a persistent
 * instance is a raid copy (it lasts until its reset).
 *
 * Each command's action is a function here taking first the player who typed it (`gm`); the catalog
 * (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.instance;

import dmangos.world.gm.call;
import dmangos.world.data.database : WorldDatabase;

import dmangos.world.character : Character;

import std.format : format;
import dmangos.cluster.protocol : GmRemote;
import dmangos.world.gm.commands;
import dmangos.world.gm.targets : GmRemoteOp;


/// A request from this GM to another node, about `target`.
GmRemote remoteRequest(Character gm, GmRemoteOp op, ulong target)
{
    GmRemote request;
    request.op = op;
    request.gm = gm.state.guid;
    request.gmName = gm.state.name;
    request.target = target;
    return request;
}

/**
 * In a cluster, the copy `id` is another node's (its dungeon's host): the command goes there and
 * its answer comes back. False if this node hosts it, or it is nobody's (no such instance).
 */
bool instanceElsewhere(Character gm, uint id, GmRemoteOp op, ulong target = 0)
{
    if (gm.context.cluster.gmRemote is null || instanceHere(gm.context, id))
        return false;
    const mapId = gm.env.worldDatabase.instanceMapOf(id);
    if (mapId == uint.max)
        return false;
    const host = gm.dungeons.dungeonHost(mapId);
    if (host == 0 || host == gm.env.node)
        return false;
    auto request = gm.remoteRequest(op, target);
    request.gmCanKickGms = gm.allowsStaff("staff.admin");
    request.instance = id;
    gm.context.cluster.gmRemote(host, request);
    return true;
}

/// `.instance resetall`: the selected player's empty, non-persistent copies reset, on every node.
Result handleResetAllInstancesCommand(GmCall gm)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    gm.say(format!"Trying to reset all instances of player %s..."(target.state.name));
    resetAllHere(gm.self.context, target.state.guid);
    // In a cluster each dungeon's host resets its own copies.
    if (gm.self.context.cluster.gmRemote !is null)
    {
        const request = gm.self.remoteRequest(GmRemoteOp.instanceResetAll, target.state.guid);
        foreach (node; gm.self.context.remotePlayers.otherNodes())
            gm.self.context.cluster.gmRemote(node, request);
    }
    gm.say("...done");
    gm.log(format!"used reset all instances command on %s,"(target.state.name));
    return Result.done;
}

/// `.instance reset`: one copy taken from the selected player, where its dungeon is hosted.
Result handleResetInstanceCommand(GmCall gm, uint instanceId = 0)
{
    if (instanceId == 0)
        return Result.syntax;
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    if (!gm.self.instanceElsewhere(instanceId, GmRemoteOp.instanceReset, target.state.guid))
        resetInstanceHere(gm.self.context, instanceId, target.state.guid, target.state.name,
            gm.self.allowsStaff("staff.admin"), gm.sink);
    gm.log(format!"used reset instance command on %s, instance %u,"(target.state.name, instanceId));
    return Result.done;
}

/// `.instance shutdown`: a copy emptied and unloaded, where its dungeon is hosted.
Result handleShutdownInstanceCommand(GmCall gm, uint instanceId = 0)
{
    if (instanceId == 0)
        return Result.syntax;
    if (!gm.self.instanceElsewhere(instanceId, GmRemoteOp.instanceShutdown))
        shutdownInstanceHere(gm.self.context, instanceId, gm.sink);
    gm.log(format!"used shutdown instance command on instance %u,"(instanceId));
    return Result.done;
}

/// `.instance info`: a copy by id, or the one the GM is in.
Result handleGetInstanceInfoCommand(GmCall gm, uint instanceId = 0)
{
    if (gm.self.state is null)
        return Result.syntax;
    const given = instanceId != 0;
    if (!given)
    {
        instanceId = gm.self.instanceId_;
        if (instanceId == 0)
            return Result.syntax;
    }
    if (given && gm.self.instanceElsewhere(instanceId, GmRemoteOp.instanceInfo))
        return Result.done;
    if (gm.self.context.instanceState(instanceId) is null)
    {
        if (!given)
            return Result.syntax;
        gm.fail(format!"Instance with id %u not found."(instanceId));
        return Result.done;
    }
    describeInstance(gm.self.context, instanceId, gm.sink);
    return Result.done;
}

/// `.instance exit`: back to where the GM entered the instance.
Result handleExitInstanceCommand(GmCall gm)
{
    gm.info("Attempting to exit from instance...");
    if (!gm.self.exitInstance())
    {
        gm.fail("Entry points not found.");
        return Result.done;
    }
    gm.ok("Removal successful.");
    return Result.done;
}

/// `.character showinstances`: the selected player's binds, with each copy's state.
Result handleShowInstancesCommand(GmCall gm, WorldDatabase database)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    gm.say("Persistent instances for " ~ colored(ChatColor.cyan, target.state.name));
    auto binds = gm.self.dungeons.bindsOf(target.state.guid).dup;
    if (gm.self.context.cluster.gmRemote !is null)
        foreach (mapId, id; database.instanceBindsOf(cast(uint) target.state.guid))
            if (mapId !in binds)
                binds[mapId] = id;
    foreach (key, id; binds)
    {
        const mapId = key & ~imported!"dmangos.world.instances.dungeons".Dungeons.heroicBind; // (2.4.3: a heroic copy's bind has its bit)
        const host = gm.self.dungeons.dungeonHost(mapId);
        auto copy = gm.self.dungeons.instanceMap(id);
        string status;
        if (gm.self.context.cluster.gmRemote !is null && host != gm.self.env.node)
            status = colored(ChatColor.cyan, format!"Node %s"(host));
        else if (gm.self.context.instanceState(id) is null)
            status = colored(ChatColor.red, "Expired");
        else if (copy is null || !copy.population)
            status = colored(ChatColor.softRed, copy is null ? "Shut down" : "Idle");
        else
            status = colored(ChatColor.green, "In use");
        gm.say(format!"%s  ·  %s  ·  %s  ·  %s"(colored(ChatColor.cyan, format!"%s"(id)),
            colored(ChatColor.cyan, mapName(gm.self.context, mapId)), mapTypeString(gm.self.context, mapId), status));
    }
    if (!binds.length)
        gm.say("This player has no persistent instance binds.");
    else
        gm.say(format!"Player is assigned to %s persistent instances."(
            colored(ChatColor.cyan, format!"%s"(binds.length))));
    gm.log(format!"used show instances command on %s,"(target.state.name));
    return Result.done;
}

/// Back to where the player was before going into an instance; false if that is not known.
bool exitInstance(Character gm)
{
    if (gm.entryMap == uint.max)
        return false;
    gm.travel.commandTeleport(gm.entryMap, gm.entryPoint, 0);
    return true;
}


// ---------------------------------------------------------------------------
// The commands' work on the node hosting the copy (the GM's, or in a cluster its dungeon's host)
// ---------------------------------------------------------------------------

import std.format : format;
import dmangos.world.core.context : WorldContext;
import dmangos.world.gm.targets : GmSink;

/// Whether this node knows copy `id` (it hosts its dungeon).
bool instanceHere(WorldContext context, uint id)
{
    return context.instanceState(id) !is null;
}

/// The kind of a map, as `.instance info` names it: raid, dungeon ("Non-Raid"), battleground ("PvP") or continent.
string mapTypeString(imported!"dmangos.world.core.worldenvironment".WorldEnvironment env, uint mapId)
{
    const entry = env.clientData.maps.lookup(mapId);
    if (entry is null)
        return "Unknown";
    if (entry.isRaid)
        return "Raid";
    if (entry.isDungeon)
        return "Non-Raid";
    if (entry.isBattleground)
        return "PvP";
    return "Continent";
}

/// The map's name from `Map.dbc` (its id if unknown), as the commands show it.
string mapName(imported!"dmangos.world.core.worldenvironment".WorldEnvironment env, uint mapId)
{
    const entry = env.clientData.maps.lookup(mapId);
    return entry is null ? format!"%s"(mapId) : entry.name[0];
}

/// `.instance info`'s lines about copy `id` (known here).
void describeInstance(WorldContext context, uint id, GmSink sink)
{
    import core.time : seconds;
    import dmangos.world.gm.commands : ChatColor, colored, dateTimeString;

    const state = context.instanceState(id);
    if (state is null)
        return sink.red(format!"Instance with id %u not found."(id));
    void field(string label, string value, ChatColor color = ChatColor.cyan)
    {
        sink.system(label ~ ": " ~ colored(color, value));
    }
    field("Instance ID", format!"%s (%s)"(id, mapName(context, state.mapId)));
    field("Persistent", state.resetAt ? "Yes" : "No");
    field("Type", mapTypeString(context, state.mapId));
    field("Created", dateTimeString(state.createdAt));
    field("Expires", dateTimeString(state.resetAt));

    auto copy = context.dungeons.instanceMap(id);
    if (copy is null)
        field("Status", "Shut down", ChatColor.softRed);
    else if (copy.population)
    {
        field("Status", "In use", ChatColor.green);
        field("Players inside", format!"%s"(copy.population));
    }
    else
    {
        field("Status", "Idle", ChatColor.softRed);
        if (state.emptySince != state.emptySince.init)
        {
            const left = state.emptySince + context.config.instanceUnloadDelay.seconds - context.clock();
            field("Shutdown in", format!"%s minutes"(left.total!"minutes"));
        }
    }
}

/// `.instance shutdown`'s work on copy `id`: everyone inside goes back out, and the copy unloads.
void shutdownInstanceHere(WorldContext context, uint id, GmSink sink)
{
    if (context.instanceState(id) is null)
        return sink.red(format!"There's no instance with id %u."(id));
    if (context.dungeons.instanceMap(id) is null)
        return sink.red(format!"Instance with id %u already shut down."(id));
    sink.system(format!"Attempting to shutdown instance with id %u..."(id));
    foreach (inside; context.onlinePlayers)
        if (inside.instanceId == id && inside.state !is null)
            inside.exitInstance();
    context.dungeons.shutdownInstance(id);
    sink.system("...done");
}

/// `.instance reset`'s work on copy `id` for player `who` (`canRevoke`: the issuer has `staff.admin`).
void resetInstanceHere(WorldContext context, uint id, ulong who, string name, bool canRevoke, GmSink sink)
{
    const state = context.instanceState(id);
    if (state is null)
        return sink.red(format!"There's no instance with id %u."(id));
    const binds = context.dungeons.bindsOf(who);
    const key = imported!"dmangos.world.instances.dungeons".Dungeons.bindKey(state.mapId, state.heroic);
    const bound = key in binds;
    if (state.resetAt) // persistent
    {
        if (!canRevoke)
            return sink.red(format!"Instance with id %u is persistent and can only be removed from player by admins."
                (id));
        if (bound !is null && *bound == id)
        {
            context.dungeons.revokeBind(who, key);
            return sink.system(format!"Instance with id %u (%s) is persistent and will only be revoked from player."
                (id, "normal"));
        }
        return sink.red(format!"Player is not assigned to persistent instance with id %u."(id));
    }
    auto copy = context.dungeons.instanceMap(id);
    if (copy !is null && copy.population)
        return sink.red(format!"Failed to reset non-persistent instance with id %u, due to player still inside."(id));
    if (bound is null || *bound != id)
        return sink.red(format!"Player %s is not assigned to instance with id %u."(name, id));
    sink.red("Resetting single non-persistent instances is not available yet."); // the required reply, word for word
}

/// `.instance resetall`'s work here: the player's copies this node hosts that are not persistent and empty.
void resetAllHere(WorldContext context, ulong who)
{
    foreach (mapId, id; context.dungeons.bindsOf(who).dup)
    {
        const state = context.instanceState(id);
        if (state is null || state.resetAt)
            continue;
        auto copy = context.dungeons.instanceMap(id);
        if (copy !is null && copy.population)
            continue;
        context.dungeons.resetInstance(id);
    }
}

/**
 * A GM in an instance: `.instance info` describes it, `.character showinstances` lists the bind,
 * `.instance exit` goes back to where it came from, and `.instance shutdown` sends whoever is inside
 * out and unloads the copy.
 */
unittest
{
    import std.algorithm.searching : canFind;
    import std.format : format;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.gm.commands : ChatColor;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    const outside = Position(-8949.95f, -132.49f, 83.53f);
    auto gm = loggedIn(context, db, 7, "Varian", outside, AccountLevel.administrator, raceHuman, mapEasternKingdoms,
        60);
    gm.read();

    gm.say(".instance info");
    assert(systemMessages(gm.read()).length > 0, "not in an instance: the help");
    gm.say(".worldport 36 -16 -383 61");
    gm.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    const id = gm.session.character.instanceId;
    assert(id);
    gm.read();

    gm.say(".instance info");
    const info = systemMessages(gm.read());
    assert(info.canFind!(m => m.canFind("Instance ID: ")) && info.canFind!(m => m.canFind("Non-Raid")));
    assert(info.canFind!(m => m.canFind("In use|r")), "it is in it");

    gm.write(Opcode.CMSG_SET_SELECTION, ClientGuid(gm.session.state.guid));
    gm.say(".character showinstances");
    const shown = systemMessages(gm.read());
    assert(shown.canFind!(m => m.canFind("Player is assigned to ")), "one bind");

    gm.say(".instance exit");
    gm.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    const exited = systemMessages(gm.read());
    assert(exited.canFind!(m => m.canFind("Removal successful.")));
    assert(gm.session.character.instanceId == 0 && gm.session.state.mapId == 0
        && gm.session.state.position == outside);

    gm.say(".instance shutdown 999");
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ "There's no instance with id 999.|r"]);
    gm.say(format!".instance shutdown %s"(id));
    assert(systemMessages(gm.read())
        == ["Attempting to shutdown instance with id " ~ format!"%s"(id) ~ "...", "...done"]);
    assert(context.dungeons.instanceMap(id) is null && context.instanceState(id) !is null, "unloaded, kept");
    gm.say(format!".instance shutdown %s"(id));
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ "Instance with id " ~ format!"%s"(id)
        ~ " already shut down.|r"]);
}
