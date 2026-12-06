/**
 * Draft and save a native spawn's waypoint route.
 *
 * Each command's action is a function here taking first the player who typed it (`gm`); the catalog
 * (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.waypoint;

import dmangos.world.gm.call;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.data.database : WorldDatabase;

import dmangos.world.character : Character;

import std.algorithm.searching : countUntil;
import std.algorithm.sorting : sort;
import std.format : format;
import dmangos.mysql : DatabaseException;
import dmangos.world.gm.commands : ChatColor, colored;
import dmangos.world.creatures.creature : Creature, TempSpawnType;
import dmangos.world.creatures.motion : MotionType, WaypointGait, WaypointNode;
import dmangos.world.objects : temporaryCounterStart;

enum uint maxWaypointPoint = 0xFF_FFFF;

/// The selected creature if it is a saved spawn, its route loaded as the draft when it is a new one; null
/// after a message otherwise.
Creature waypointTarget(Character gm)
{
    auto creature = gm.selectedCreature(true);
    if (creature is null)
        return null;
    const guid = creature.spawn.guid;
    if (!guid || guid >= temporaryCounterStart || creature.summon.type != TempSpawnType.none)
    {
        gm.redSystemMessage("Select a saved creature spawn.");
        return null;
    }
    if (gm.gmState.waypointSpawn != guid)
    {
        gm.gmState.waypointSpawn = guid;
        gm.gmState.waypointDraft = gm.env.worldData.waypoints.defaultPath(creature.spawn.entry, gm.gmState.waypointSpawn).dup;
        gm.gmState.waypointMode = creature.spawn.movementType == MotionType.linearWaypoint
            ? MotionType.linearWaypoint : MotionType.waypoint;
    }
    return creature;
}

/// Where the point numbered `point` is in the draft; -1 if it is not.
ptrdiff_t draftIndex(Character gm, uint point)
{
    return gm.gmState.waypointDraft.countUntil!(node => node.point == point);
}

/// One line for a point: its place, wait, and what it does.
void showWaypoint(Character gm, const ref WaypointNode node)
{
    string details;
    if (node.gait != WaypointGait.default_)
        details ~= format!"  ·  %s"(node.gait);
    if (node.scriptId)
        details ~= format!"  ·  Script %s"(node.scriptId);
    if (node.emote)
        details ~= format!"  ·  Emote %s"(node.emote);
    if (node.model)
        details ~= format!"  ·  Model %s"(node.model);
    gm.systemMessage(format!"%s  ·  %.3f, %.3f, %.3f  ·  Wait %s ms%s"
        (colored(ChatColor.sky, format!"Point %s"(node.point)), node.x, node.y, node.z, node.delay, details));
}

/// `.wp list`: the selected spawn's draft.
Result handleWaypointShowCommand(GmCall gm)
{
    if (!gm.self.waypointTarget())
        return Result.done;
    gm.ok(format!"Route draft  ·  Spawn %s  ·  %s points"(gm.self.gmState.waypointSpawn, gm.self.gmState.waypointDraft.length));
    foreach (const ref node; gm.self.gmState.waypointDraft)
        gm.self.showWaypoint(node);
    return Result.done;
}

/// `.wp discard`: the draft dropped unsaved.
Result handleWaypointHideCommand(GmCall gm)
{
    gm.self.gmState.waypointSpawn = 0;
    gm.self.gmState.waypointDraft = null;
    gm.ok("Unsaved route edits discarded.");
    return Result.done;
}

/// `.wp script`: a movement script run at a point (0 clears it).
Result handleWaypointScriptCommand(GmCall gm, WorldData worldData, uint point, uint script)
{
    import dmangos.world.creatures.dbscripts : DbScriptType;

    if (script && !worldData.dbScripts.steps(DbScriptType.creatureMovement, script).length)
        return Result.syntax;
    if (!gm.self.waypointTarget())
        return Result.done;
    const index = gm.self.draftIndex(point);
    if (index < 0)
        return Result.syntax;
    gm.self.gmState.waypointDraft[index].scriptId = script;
    return Result.done;
}

/// `.wp generate`: the navigation mesh's path from the draft's last point (or the spawn) to the GM, added.
Result handleGenerateWaypointsCommand(GmCall gm)
{
    import dmangos.vmap.math : Vector3;

    auto creature = gm.self.waypointTarget();
    if (creature is null)
        return Result.done;
    const at = gm.self.state.position;
    const home = creature.spawn;
    const start = gm.self.gmState.waypointDraft.length ? gm.self.gmState.waypointDraft[$ - 1].point : 0;
    const from = gm.self.gmState.waypointDraft.length ? Vector3(gm.self.gmState.waypointDraft[$ - 1].x, gm.self.gmState.waypointDraft[$ - 1].y,
        gm.self.gmState.waypointDraft[$ - 1].z) : Vector3(home.x, home.y, home.z);
    const route = gm.self.map.pathBetween(from, Vector3(at.x, at.y, at.z));
    if (route.length < 2 || route.length - 1 > maxWaypointPoint - start
        || (route[$ - 1].x - at.x) ^^ 2 + (route[$ - 1].y - at.y) ^^ 2 + (route[$ - 1].z - at.z) ^^ 2 > 4)
    {
        gm.fail("No complete navigation path reaches your position.");
        return Result.done;
    }
    foreach (node; route[1 .. $])
        if (!gm.clientData.isValidMapCoord(gm.self.map.id, node.x, node.y, node.z))
            return Result.syntax;
    foreach (i, node; route[1 .. $])
        gm.self.gmState.waypointDraft ~= WaypointNode(start + cast(uint) i + 1, node.x, node.y, node.z);
    gm.ok(format!"Added %s navigation points to the draft."(route.length - 1));
    return Result.done;
}

/// `.wp info`: one point of the draft.
Result handleWaypointInfoCommand(GmCall gm, uint point)
{
    if (!gm.self.waypointTarget())
        return Result.done;
    const index = gm.self.draftIndex(point);
    if (index < 0)
        gm.fail("That point is not in the draft.");
    else
        gm.self.showWaypoint(gm.self.gmState.waypointDraft[index]);
    return Result.done;
}

/// `.wp add`: the GM's position added as the draft's next point.
Result handleWaypointAddCommand(GmCall gm, uint waitMs = 0)
{
    return (gm.self.addDraftPoint(waitMs, WaypointGait.default_)) ? Result.done : Result.syntax;
}

/// `.wp add-air`: as `.wp add`, flown to, for a creature that can fly.
Result handleWaypointAddFlyCommand(GmCall gm, uint waitMs = 0)
{
    return (gm.self.addDraftPoint(waitMs, WaypointGait.fly)) ? Result.done : Result.syntax;
}

/// The GM's position added as the draft's next point, reached with `gait`.
bool addDraftPoint(Character gm, uint waitMs, WaypointGait gait)
{
    auto creature = gm.waypointTarget();
    if (creature is null)
        return true;
    if (gait == WaypointGait.fly && !(creature.template_.inhabitType & 4))
    {
        gm.redSystemMessage("Select a creature whose template allows flight.");
        return true;
    }
    const at = gm.state.position;
    if (!gm.env.clientData.isValidMapCoord(gm.map.id, at.x, at.y, at.z)
        || (gm.gmState.waypointDraft.length && gm.gmState.waypointDraft[$ - 1].point >= maxWaypointPoint))
        return false;
    const point = gm.gmState.waypointDraft.length ? gm.gmState.waypointDraft[$ - 1].point + 1 : 1;
    gm.gmState.waypointDraft ~= WaypointNode(point, at.x, at.y, at.z, at.orientation, waitMs, 0, gait);
    gm.showWaypoint(gm.gmState.waypointDraft[$ - 1]);
    return true;
}

/// The draft's point numbered `point`; null after a message if there is none.
WaypointNode* draftPoint(Character gm, uint point)
{
    if (gm.waypointTarget() is null)
        return null;
    const index = gm.draftIndex(point);
    if (index < 0)
    {
        gm.redSystemMessage("This point is not in the draft.");
        return null;
    }
    return &gm.gmState.waypointDraft[index];
}

/// `.wp gait`: how the creature moves to a point.
Result handleWaypointGaitCommand(GmCall gm, uint point, string mode)
{
    WaypointGait gait;
    switch (mode)
    {
    case "default": gait = WaypointGait.default_; break;
    case "walk": gait = WaypointGait.walk; break;
    case "run": gait = WaypointGait.run; break;
    default: return Result.syntax;
    }
    if (auto node = gm.self.draftPoint(point))
    {
        node.gait = gait;
        gm.self.showWaypoint(*node);
    }
    return Result.done;
}

/// `.wp emote`: an emote played at a point (0 clears it).
Result handleWaypointEmoteCommand(GmCall gm, uint point, uint emote)
{
    if (emote && gm.clientData.emotes.lookup(emote) is null)
    {
        gm.fail("Unknown emote ID.");
        return Result.done;
    }
    if (auto node = gm.self.draftPoint(point))
    {
        node.emote = emote;
        gm.self.showWaypoint(*node);
    }
    return Result.done;
}

/// `.wp model`: a model the creature takes at a point (0 clears it).
Result handleWaypointModelCommand(GmCall gm, uint point, uint display)
{
    if (display && gm.clientData.creatureDisplays.lookup(display) is null)
    {
        gm.fail("Unknown display ID.");
        return Result.done;
    }
    if (auto node = gm.self.draftPoint(point))
    {
        node.model = display;
        gm.self.showWaypoint(*node);
    }
    return Result.done;
}

/// `.wp delete`: a point taken out of the draft.
Result handleWaypointDeleteCommand(GmCall gm, uint point)
{
    import std.algorithm.mutation : remove;

    if (!gm.self.waypointTarget())
        return Result.done;
    const index = gm.self.draftIndex(point);
    if (index < 0)
        gm.fail("That point is not in the draft.");
    else
        gm.self.gmState.waypointDraft = gm.self.gmState.waypointDraft.remove(index);
    return Result.done;
}

/// `.wp move`: a point moved to the GM's position and facing.
Result handleWaypointMoveHereCommand(GmCall gm, uint point)
{
    if (!gm.self.waypointTarget())
        return Result.done;
    const index = gm.self.draftIndex(point);
    const at = gm.self.state.position;
    if (index < 0 || !gm.clientData.isValidMapCoord(gm.self.map.id, at.x, at.y, at.z))
        return Result.syntax;
    gm.self.gmState.waypointDraft[index].x = at.x;
    gm.self.gmState.waypointDraft[index].y = at.y;
    gm.self.gmState.waypointDraft[index].z = at.z;
    gm.self.gmState.waypointDraft[index].orientation = at.orientation;
    return Result.done;
}

/// `.wp wait`: how long the creature waits at a point.
Result handleWaypointWaitCommand(GmCall gm, uint point, uint waitMs)
{
    if (!gm.self.waypointTarget())
        return Result.done;
    const index = gm.self.draftIndex(point);
    if (index < 0)
        return Result.syntax;
    gm.self.gmState.waypointDraft[index].delay = waitMs;
    return Result.done;
}

/// `.wp renumber`: a point given a free number, the draft kept in order.
Result handleWaypointChangeNoCommand(GmCall gm, uint point, uint replacement)
{
    if (!gm.self.waypointTarget())
        return Result.done;
    const index = gm.self.draftIndex(point);
    if (index < 0 || !replacement || replacement > maxWaypointPoint || gm.self.draftIndex(replacement) >= 0)
        return Result.syntax;
    gm.self.gmState.waypointDraft[index].point = replacement;
    gm.self.gmState.waypointDraft.sort!((a, b) => a.point < b.point);
    return Result.done;
}

/// `.wp mode`: the route looped or run in a line.
Result handleWaypointMoveTypeCommand(GmCall gm, string mode)
{
    if (mode != "loop" && mode != "linear")
        return Result.syntax;
    if (gm.self.waypointTarget())
        gm.self.gmState.waypointMode = mode == "linear" ? MotionType.linearWaypoint : MotionType.waypoint;
    return Result.done;
}

/// `.wp clear`: every point taken out of the draft.
Result handleDeleteWaypointsCommand(GmCall gm)
{
    if (!gm.self.waypointTarget())
        return Result.done;
    gm.self.gmState.waypointDraft = null;
    gm.ok("Draft cleared. Use .wp save to apply.");
    return Result.done;
}

/// `.wp save`: the draft saved as the spawn's route (an empty one leaves it idle), for the workers to load
/// on restart.
Result handleSaveWaypointsCommand(GmCall gm, WorldDatabase database)
{
    if (!gm.self.waypointTarget())
        return Result.done;
    try
    {
        const mode = gm.self.gmState.waypointDraft.length ? gm.self.gmState.waypointMode : MotionType.idle;
        if (!gm.canWrite || !database.saveSpawnWaypoints(gm.self.gmState.waypointSpawn, mode, gm.self.gmState.waypointDraft))
        {
            gm.fail("The draft could not be saved. Check that the spawn exists and the world waypoint "
                ~ "migration is installed.");
            return Result.done;
        }
        gm.log(format!"saved %s waypoint(s) for spawn %s"(gm.self.gmState.waypointDraft.length, gm.self.gmState.waypointSpawn));
        gm.ok("Route saved. World workers load it on restart.");
    }
    catch (DatabaseException)
        gm.fail("The world database could not save the waypoint draft.");
    return Result.done;
}


/// Edits only change the database on save, and deleting a route makes the saved spawn idle.
unittest
{
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.creatures.motion : MotionType;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.tests.testclient;
    import dmangos.world.objects : HighGuid, makeGuid;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto gm = loggedIn(context, db, 7, "Varian", Position(-8930, -120, 83.53f), AccountLevel.administrator);
    gm.say(".npc spawn 6774");
    gm.read();
    const spawn = db.creatureSpawnRows.values[0];
    gm.write(Opcode.CMSG_SET_SELECTION, ClientGuid(makeGuid(HighGuid.unit, spawn.entry, spawn.guid)));
    gm.say(".wp add 150");
    assert(systemMessages(gm.read()).length == 1 && spawn.guid !in db.waypointRows);
    gm.say(".wp mode linear");
    gm.say(".waypoint save");
    gm.read();
    assert(db.waypointRows[spawn.guid].length == 1 && db.waypointRows[spawn.guid][0].delay == 150);
    assert(db.creatureSpawnRows[spawn.guid].movementType == MotionType.linearWaypoint);

    gm.say(".wp clear");
    gm.say(".waypoint save");
    gm.read();
    assert(!db.waypointRows[spawn.guid].length && db.creatureSpawnRows[spawn.guid].movementType == MotionType.idle);
}
