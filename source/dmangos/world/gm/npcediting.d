/**
 * The selected creature's spawn changed and saved, for good (`.npc move`, `spawntime`, `wander`, `movetype`), and
 * its template's faction and model (`.npc faction`, `.npc model`: every creature of its entry). A spawn's change is
 * made on the node owning its cell, the creature made anew there; the other nodes read the change again from the
 * world catalog journal (`WorldCatalog.creatureSpawn`, `creatureLook`).
 *
 * Each command's action is a function here taking first the player who typed it (`gm`); the catalog
 * (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.npcediting;

import std.format : format;

import dmangos.world.character : Character;
import dmangos.world.creatures.creature : Creature, CreatureSpawn;
import dmangos.world.gm.commands;
import dmangos.world.gm.world : selectionAsCreature;

/// The selected creature, if it is a saved spawn; null after saying why not.
private Creature savedSelection(Character gm)
{
    auto creature = gm.selectionAsCreature();
    if (creature is null)
        return null;
    if (creature.spawn.guid == 0 || gm.env.worldDatabase.savedCreatureSpawn(creature.spawn.guid).isNull)
    {
        gm.redSystemMessage("The selected creature is not a saved spawn.");
        return null;
    }
    return creature;
}

/// `change` made to the selected creature's spawn, saved, and the creature made anew; `what` says it.
private bool editSpawn(Character gm, string what, scope void delegate(ref CreatureSpawn) change)
{
    auto creature = gm.savedSelection();
    if (creature is null)
        return true;
    CreatureSpawn changed = creature.spawn;
    change(changed);
    auto made = gm.spawns.spawnEdits.respawnCreatureAs(gm.map, creature, changed);
    if (made is null)
    {
        gm.redSystemMessage("Could not save the spawn (the world database, or another node's cell).");
        return true;
    }
    gm.greenSystemMessage(format!"Creature spawn %s: %s."(changed.guid, what));
    gm.gmLog(format!"edited creature spawn %s (%s): %s"(changed.guid, creature.template_.name, what));
    return true;
}

/// `.npc move`: the selected creature's spawn where you stand, facing as you face.
bool handleNpcMoveCommand(Character gm)
{
    const at = gm.player.position;
    return gm.editSpawn(format!"moved to %.2f %.2f %.2f"(at.x, at.y, at.z), (ref CreatureSpawn s) {
        s.map = gm.player.data.map;
        s.x = at.x;
        s.y = at.y;
        s.z = at.z;
        s.orientation = at.orientation;
    });
}

/// `.npc spawntime <seconds> [max]`: the selected creature's respawn time (between the two).
bool handleNpcSpawnTimeCommand(Character gm, uint seconds, Nullable!uint most)
{
    const top = most.isNull || most.get < seconds ? seconds : most.get;
    return gm.editSpawn(format!"respawns in %s to %s s"(seconds, top), (ref CreatureSpawn s) {
        s.respawnSeconds = seconds;
        s.respawnSecondsMax = top;
    });
}

/// `.npc wander <yards>`: how far the selected creature wanders (0: it stands; more: it wanders at random).
bool handleNpcWanderCommand(Character gm, float yards)
{
    if (yards < 0 || yards > 100)
        return false;
    return gm.editSpawn(yards > 0 ? format!"wanders %.1f yards"(yards) : "stands", (ref CreatureSpawn s) {
        s.wanderDistance = yards;
        s.movementType = yards > 0 ? 1 : 0;
    });
}

/// `.npc movetype <idle|random|waypoint>`: how the selected creature moves (waypoint: its saved path).
bool handleNpcMoveTypeCommand(Character gm, string type)
{
    uint movement;
    switch (type)
    {
    case "idle":
        movement = 0;
        break;
    case "random":
        movement = 1;
        break;
    case "waypoint":
        movement = 2;
        break;
    default:
        return false;
    }
    return gm.editSpawn("moves " ~ type, (ref CreatureSpawn s) {
        s.movementType = movement;
        if (movement == 1 && s.wanderDistance == 0)
            s.wanderDistance = 5;
    });
}

/// `.npc faction <id>`: the faction of the selected creature's template (every creature of its entry, as each
/// respawns; this one at once).
bool handleNpcFactionCommand(Character gm, uint faction)
{
    import dmangos.world.objects.updatefields : UNIT_FIELD_FACTIONTEMPLATE;

    auto creature = gm.selectionAsCreature();
    if (creature is null)
        return true;
    if (gm.env.clientData.factionTemplates.lookup(faction) is null)
    {
        gm.redSystemMessage(format!"No faction template %s."(faction));
        return true;
    }
    const t = creature.template_;
    gm.env.worldDatabase.updateCreatureLook(t.entry, faction, t.modelId1);
    if (auto edited = gm.env.worldData.creatureTemplates.edit(t.entry))
        edited.faction = faction;
    creature.values.set!UNIT_FIELD_FACTIONTEMPLATE(faction);
    gm.greenSystemMessage(format!"%s (%s) has faction %s now."(t.name, t.entry, faction));
    gm.gmLog(format!"set the faction of creature %s to %s"(t.entry, faction));
    return true;
}

/// `.npc model <display-id>`: the model of the selected creature's template (its only one: every creature of its
/// entry, as each respawns; this one at once).
bool handleNpcModelCommand(Character gm, uint model)
{
    import dmangos.world.objects.updatefields : UNIT_FIELD_DISPLAYID, UNIT_FIELD_NATIVEDISPLAYID;

    auto creature = gm.selectionAsCreature();
    if (creature is null || model == 0)
        return creature is null;
    const t = creature.template_;
    gm.env.worldDatabase.updateCreatureLook(t.entry, t.faction, model);
    if (auto edited = gm.env.worldData.creatureTemplates.edit(t.entry))
    {
        edited.modelId1 = model;
        edited.modelId2 = edited.modelId3 = edited.modelId4 = 0;
    }
    creature.values.set!UNIT_FIELD_DISPLAYID(model);
    creature.values.set!UNIT_FIELD_NATIVEDISPLAYID(model);
    gm.greenSystemMessage(format!"%s (%s) has model %s now."(t.name, t.entry, model));
    gm.gmLog(format!"set the model of creature %s to %s"(t.entry, model));
    return true;
}
