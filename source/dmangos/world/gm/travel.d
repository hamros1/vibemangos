/**
 * Teleports for game masters (`.go`): to a creature's or an object's spawn (by its spawn id, or the nearest of an
 * entry), to coordinates on the current map, by an offset from where one stands, to a graveyard, a flight node, back
 * to where the last of these teleports started (`.go back`); and a player stuck sent to its hearthstone's place.
 *
 * Each command is a function here taking a `GmCall` (`dmangos.world.gm.call`); a teleport moves the game master
 * itself (`gm.self`). The catalog (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.travel;

import std.format : format;
import std.math : cos, sin;

import dmangos.world.character : Character;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.gm.call;
import dmangos.world.gm.commands;
import dmangos.world.objects.movement : Position;

/// The game master teleported to `at` on map `map`, where it was kept for `.go back`.
package(dmangos.world) bool gmTeleport(Character gm, uint map, Position at)
{
    const from = gm.state.mapId, was = gm.state.position;
    if (!gm.travel.commandTeleport(map, at))
    {
        gm.redSystemMessage("You cannot teleport now.");
        return false;
    }
    gm.gmSession.hasReturn = true;
    gm.gmSession.returnMap = from;
    gm.gmSession.returnAt = was;
    return true;
}

/// `.go creature <spawn-id>`: to a creature's spawn.
Result handleGoCreatureCommand(ref GmCall gm, WorldData worldData, uint spawn)
{
    foreach (ref s; worldData.creatureSpawns)
        if (s.guid == spawn)
        {
            gm.info(format!"Teleporting to creature spawn %s."(spawn));
            gm.self.gmTeleport(s.map, Position(s.x, s.y, s.z, s.orientation));
            return Result.done;
        }
    gm.fail(format!"No creature spawn %s."(spawn));
    return Result.done;
}

/// `.go npc <entry>`: to the nearest spawn of a creature entry (on this map first).
Result handleGoCreatureEntryCommand(ref GmCall gm, WorldData worldData, uint entry)
{
    const(imported!"dmangos.world.creatures.creature".CreatureSpawn)* best;
    float bestDistance = float.max;
    foreach (ref s; worldData.creatureSpawns)
        if (s.entry == entry)
        {
            const d = s.map == gm.self.state.mapId ? gm.self.state.position.distanceSq(Position(s.x, s.y, s.z)) : float.max / 2;
            if (best is null || d < bestDistance)
            {
                best = &s;
                bestDistance = d;
            }
        }
    if (best is null)
    {
        gm.fail(format!"Creature %s has no spawn."(entry));
        return Result.done;
    }
    gm.info(format!"Teleporting to creature %s (spawn %s)."(entry, best.guid));
    gm.self.gmTeleport(best.map, Position(best.x, best.y, best.z, best.orientation));
    return Result.done;
}

/// `.go object <spawn-id>`: to a game object's spawn.
Result handleGoObjectCommand(ref GmCall gm, WorldData worldData, uint spawn)
{
    foreach (ref s; worldData.gameObjectSpawns)
        if (s.guid == spawn)
        {
            gm.info(format!"Teleporting to object spawn %s."(spawn));
            gm.self.gmTeleport(s.map, Position(s.x, s.y, s.z, s.orientation));
            return Result.done;
        }
    gm.fail(format!"No object spawn %s."(spawn));
    return Result.done;
}

/// `.go gobject <entry>`: to the nearest spawn of a game object entry (on this map first).
Result handleGoObjectEntryCommand(ref GmCall gm, WorldData worldData, uint entry)
{
    const(imported!"dmangos.world.objects.gameobject".GameObjectSpawn)* best;
    float bestDistance = float.max;
    foreach (ref s; worldData.gameObjectSpawns)
        if (s.entry == entry)
        {
            const d = s.map == gm.self.state.mapId ? gm.self.state.position.distanceSq(Position(s.x, s.y, s.z)) : float.max / 2;
            if (best is null || d < bestDistance)
            {
                best = &s;
                bestDistance = d;
            }
        }
    if (best is null)
    {
        gm.fail(format!"Object %s has no spawn."(entry));
        return Result.done;
    }
    gm.info(format!"Teleporting to object %s (spawn %s)."(entry, best.guid));
    gm.self.gmTeleport(best.map, Position(best.x, best.y, best.z, best.orientation));
    return Result.done;
}

/// `.go xyz <x> <y> [z]`: to coordinates on the current map (without a height: the ground's there).
Result handleGoXyzCommand(ref GmCall gm, float x, float y, Nullable!float z)
{
    const height = z.isNull ? gm.self.map.groundHeight(x, y, gm.self.state.position.z + 500, false) : z.get;
    gm.self.gmTeleport(gm.self.state.mapId, Position(x, y, height, gm.self.state.position.orientation));
    return Result.done;
}

/// `.go offset <forward> [right] [up]`: by an offset from where one stands, in yards, facing as one faces.
Result handleGoOffsetCommand(ref GmCall gm, float forward, float right = 0, float up = 0)
{
    const p = gm.self.state.position, o = p.orientation;
    const x = p.x + forward * cos(o) + right * sin(o), y = p.y + forward * sin(o) - right * cos(o);
    gm.self.gmTeleport(gm.self.state.mapId, Position(x, y, p.z + up, o));
    return Result.done;
}

/// `.go graveyard <id>`: to a graveyard (`world_safe_locs`).
Result handleGoGraveyardCommand(ref GmCall gm, WorldData worldData, uint id)
{
    if (const grave = id in worldData.safeLocations)
    {
        gm.info(format!"Teleporting to graveyard %s."(id));
        gm.self.gmTeleport(grave.map, Position(grave.x, grave.y, grave.z, grave.orientation));
    }
    else
        gm.fail(format!"No graveyard %s."(id));
    return Result.done;
}

/// `.go taxinode <id>`: to a flight node.
Result handleGoTaxiNodeCommand(ref GmCall gm, uint id)
{
    if (const node = gm.self.env.clientData.taxiNodes.lookup(id))
    {
        gm.info(format!"Teleporting to %s."(node.name[0]));
        gm.self.gmTeleport(node.mapId, Position(node.x, node.y, node.z, 0));
    }
    else
        gm.fail(format!"No flight node %s."(id));
    return Result.done;
}

/// `.go back`: to where the last `.go` teleport started.
Result handleGoBackCommand(ref GmCall gm)
{
    if (!gm.self.gmSession.hasReturn)
    {
        gm.fail("You have not teleported by a command yet.");
        return Result.done;
    }
    gm.self.gmTeleport(gm.self.gmSession.returnMap, gm.self.gmSession.returnAt);
    return Result.done;
}

/// `.unstuck`: the selected player sent to its hearthstone's place (alive: a ghost goes to its graveyard instead).
@needs(Target.player)
Result handleUnstuckCommand(ref GmCall gm)
{
    import dmangos.world.character.player : DeathState;

    auto target = gm.target;
    const home = target.state.data.homeBind;
    if (target.state.deathState == DeathState.ghost)
        target.death.repopAtGraveyard();
    else if (!target.travel.commandTeleport(home.map, Position(home.x, home.y, home.z, 0)))
    {
        gm.fail(format!"%s cannot be moved now."(target.state.name));
        return Result.done;
    }
    gm.ok(format!"%s is unstuck."(target.state.name));
    if (!gm.onSelf)
    {
        target.blueSystemMessage(format!"%s moved you to safety."(gm.self.state.name));
        gm.log(format!"unstuck %s"(target.state.name));
    }
    return Result.done;
}
