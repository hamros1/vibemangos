/**
 * Teleports for game masters (`.go`): to a creature's or an object's spawn (by its spawn id, or the nearest of an
 * entry), to coordinates on the current map, by an offset from where one stands, to a graveyard, a flight node, back
 * to where the last of these teleports started (`.go back`); and a player stuck sent to its hearthstone's place.
 *
 * Each command's action is a function here taking first the player who typed it (`gm`); the catalog
 * (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.travel;

import std.format : format;
import std.math : cos, sin;

import dmangos.world.character : Character;
import dmangos.world.gm.commands;
import dmangos.world.objects.movement : Position;

/// The game master teleported to `at` on map `map`, where it was kept for `.go back`.
package(dmangos.world) bool gmTeleport(Character gm, uint map, Position at)
{
    const from = gm.player.data.map, was = gm.player.position;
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
bool handleGoCreatureCommand(Character gm, uint spawn)
{
    foreach (ref s; gm.env.worldData.creatureSpawns)
        if (s.guid == spawn)
        {
            gm.blueSystemMessage(format!"Teleporting to creature spawn %s."(spawn));
            gm.gmTeleport(s.map, Position(s.x, s.y, s.z, s.orientation));
            return true;
        }
    gm.redSystemMessage(format!"No creature spawn %s."(spawn));
    return true;
}

/// `.go npc <entry>`: to the nearest spawn of a creature entry (on this map first).
bool handleGoCreatureEntryCommand(Character gm, uint entry)
{
    const(imported!"dmangos.world.creatures.creature".CreatureSpawn)* best;
    float bestDistance = float.max;
    foreach (ref s; gm.env.worldData.creatureSpawns)
        if (s.entry == entry)
        {
            const d = s.map == gm.player.data.map ? gm.player.position.distanceSq(Position(s.x, s.y, s.z)) : float.max / 2;
            if (best is null || d < bestDistance)
            {
                best = &s;
                bestDistance = d;
            }
        }
    if (best is null)
    {
        gm.redSystemMessage(format!"Creature %s has no spawn."(entry));
        return true;
    }
    gm.blueSystemMessage(format!"Teleporting to creature %s (spawn %s)."(entry, best.guid));
    gm.gmTeleport(best.map, Position(best.x, best.y, best.z, best.orientation));
    return true;
}

/// `.go object <spawn-id>`: to a game object's spawn.
bool handleGoObjectCommand(Character gm, uint spawn)
{
    foreach (ref s; gm.env.worldData.gameObjectSpawns)
        if (s.guid == spawn)
        {
            gm.blueSystemMessage(format!"Teleporting to object spawn %s."(spawn));
            gm.gmTeleport(s.map, Position(s.x, s.y, s.z, s.orientation));
            return true;
        }
    gm.redSystemMessage(format!"No object spawn %s."(spawn));
    return true;
}

/// `.go gobject <entry>`: to the nearest spawn of a game object entry (on this map first).
bool handleGoObjectEntryCommand(Character gm, uint entry)
{
    const(imported!"dmangos.world.objects.gameobject".GameObjectSpawn)* best;
    float bestDistance = float.max;
    foreach (ref s; gm.env.worldData.gameObjectSpawns)
        if (s.entry == entry)
        {
            const d = s.map == gm.player.data.map ? gm.player.position.distanceSq(Position(s.x, s.y, s.z)) : float.max / 2;
            if (best is null || d < bestDistance)
            {
                best = &s;
                bestDistance = d;
            }
        }
    if (best is null)
    {
        gm.redSystemMessage(format!"Object %s has no spawn."(entry));
        return true;
    }
    gm.blueSystemMessage(format!"Teleporting to object %s (spawn %s)."(entry, best.guid));
    gm.gmTeleport(best.map, Position(best.x, best.y, best.z, best.orientation));
    return true;
}

/// `.go xyz <x> <y> [z]`: to coordinates on the current map (without a height: the ground's there).
bool handleGoXyzCommand(Character gm, float x, float y, Nullable!float z)
{
    const height = z.isNull ? gm.map.groundHeight(x, y, gm.player.position.z + 500, false) : z.get;
    gm.gmTeleport(gm.player.data.map, Position(x, y, height, gm.player.position.orientation));
    return true;
}

/// `.go offset <forward> [right] [up]`: by an offset from where one stands, in yards, facing as one faces.
bool handleGoOffsetCommand(Character gm, float forward, float right = 0, float up = 0)
{
    const p = gm.player.position, o = p.orientation;
    const x = p.x + forward * cos(o) + right * sin(o), y = p.y + forward * sin(o) - right * cos(o);
    gm.gmTeleport(gm.player.data.map, Position(x, y, p.z + up, o));
    return true;
}

/// `.go graveyard <id>`: to a graveyard (`world_safe_locs`).
bool handleGoGraveyardCommand(Character gm, uint id)
{
    if (const grave = id in gm.env.worldData.safeLocations)
    {
        gm.blueSystemMessage(format!"Teleporting to graveyard %s."(id));
        gm.gmTeleport(grave.map, Position(grave.x, grave.y, grave.z, grave.orientation));
    }
    else
        gm.redSystemMessage(format!"No graveyard %s."(id));
    return true;
}

/// `.go taxinode <id>`: to a flight node.
bool handleGoTaxiNodeCommand(Character gm, uint id)
{
    if (const node = gm.env.clientData.taxiNodes.lookup(id))
    {
        gm.blueSystemMessage(format!"Teleporting to %s."(node.name[0]));
        gm.gmTeleport(node.mapId, Position(node.x, node.y, node.z, 0));
    }
    else
        gm.redSystemMessage(format!"No flight node %s."(id));
    return true;
}

/// `.go back`: to where the last `.go` teleport started.
bool handleGoBackCommand(Character gm)
{
    if (!gm.gmSession.hasReturn)
    {
        gm.redSystemMessage("You have not teleported by a command yet.");
        return true;
    }
    gm.gmTeleport(gm.gmSession.returnMap, gm.gmSession.returnAt);
    return true;
}

/// `.unstuck`: the selected player sent to its hearthstone's place (alive: a ghost goes to its graveyard instead).
bool handleUnstuckCommand(Character gm)
{
    import dmangos.world.character.player : DeathState;

    auto target = gm.selectedCharacter(true);
    if (target is null)
        return true;
    const home = target.player.data.homeBind;
    if (target.player.deathState == DeathState.ghost)
        target.death.repopAtGraveyard();
    else if (!target.travel.commandTeleport(home.map, Position(home.x, home.y, home.z, 0)))
    {
        gm.redSystemMessage(format!"%s cannot be moved now."(target.player.data.name));
        return true;
    }
    gm.greenSystemMessage(format!"%s is unstuck."(target.player.data.name));
    if (target !is gm)
    {
        target.blueSystemMessage(format!"%s moved you to safety."(gm.player.data.name));
        gm.gmLog(format!"unstuck %s"(target.player.data.name));
    }
    return true;
}
