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

import dmangos.world.gm.call;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.data.database : WorldDatabase;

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
    auto made = gm.spawnEditor.respawnCreatureAs(gm.map, creature, changed);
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
Result handleNpcMoveCommand(GmCall gm)
{
    const at = gm.self.state.position;
    return (gm.self.editSpawn(format!"moved to %.2f %.2f %.2f"(at.x, at.y, at.z), (ref CreatureSpawn s) {
        s.map = gm.self.state.mapId;
        s.x = at.x;
        s.y = at.y;
        s.z = at.z;
        s.orientation = at.orientation;
    })) ? Result.done : Result.syntax;
}

/// `.npc spawntime <seconds> [max]`: the selected creature's respawn time (between the two).
Result handleNpcSpawnTimeCommand(GmCall gm, uint seconds, Nullable!uint most)
{
    const top = most.isNull || most.get < seconds ? seconds : most.get;
    return (gm.self.editSpawn(format!"respawns in %s to %s s"(seconds, top), (ref CreatureSpawn s) {
        s.respawnSeconds = seconds;
        s.respawnSecondsMax = top;
    })) ? Result.done : Result.syntax;
}

/// `.npc wander <yards>`: how far the selected creature wanders (0: it stands; more: it wanders at random).
Result handleNpcWanderCommand(GmCall gm, float yards)
{
    if (yards < 0 || yards > 100)
        return Result.syntax;
    return (gm.self.editSpawn(yards > 0 ? format!"wanders %.1f yards"(yards) : "stands", (ref CreatureSpawn s) {
        s.wanderDistance = yards;
        s.movementType = yards > 0 ? 1 : 0;
    })) ? Result.done : Result.syntax;
}

/// `.npc movetype <idle|random|waypoint>`: how the selected creature moves (waypoint: its saved path).
Result handleNpcMoveTypeCommand(GmCall gm, string type)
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
        return Result.syntax;
    }
    return (gm.self.editSpawn("moves " ~ type, (ref CreatureSpawn s) {
        s.movementType = movement;
        if (movement == 1 && s.wanderDistance == 0)
            s.wanderDistance = 5;
    })) ? Result.done : Result.syntax;
}

/// `.npc faction <id>`: the faction of the selected creature's template (every creature of its entry, as each
/// respawns; this one at once).
Result handleNpcFactionCommand(GmCall gm, WorldData worldData, WorldDatabase database, uint faction)
{
    import dmangos.world.objects.updatefields : UNIT_FIELD_FACTIONTEMPLATE;

    auto creature = gm.self.selectionAsCreature();
    if (creature is null)
        return Result.done;
    if (gm.clientData.factionTemplates.lookup(faction) is null)
    {
        gm.fail(format!"No faction template %s."(faction));
        return Result.done;
    }
    const t = creature.template_;
    database.updateCreatureLook(t.entry, faction, t.modelId1);
    if (auto edited = worldData.creatureTemplates.edit(t.entry))
        edited.faction = faction;
    creature.values.set!UNIT_FIELD_FACTIONTEMPLATE(faction);
    gm.ok(format!"%s (%s) has faction %s now."(t.name, t.entry, faction));
    gm.log(format!"set the faction of creature %s to %s"(t.entry, faction));
    return Result.done;
}

/// `.npc model <display-id>`: the model of the selected creature's template (its only one: every creature of its
/// entry, as each respawns; this one at once).
Result handleNpcModelCommand(GmCall gm, WorldData worldData, WorldDatabase database, uint model)
{
    import dmangos.world.objects.updatefields : UNIT_FIELD_DISPLAYID, UNIT_FIELD_NATIVEDISPLAYID;

    auto creature = gm.self.selectionAsCreature();
    if (creature is null || model == 0)
        return (creature is null) ? Result.done : Result.syntax;
    const t = creature.template_;
    database.updateCreatureLook(t.entry, t.faction, model);
    if (auto edited = worldData.creatureTemplates.edit(t.entry))
    {
        edited.modelId1 = model;
        edited.modelId2 = edited.modelId3 = edited.modelId4 = 0;
    }
    creature.values.set!UNIT_FIELD_DISPLAYID(model);
    creature.values.set!UNIT_FIELD_NATIVEDISPLAYID(model);
    gm.ok(format!"%s (%s) has model %s now."(t.name, t.entry, model));
    gm.log(format!"set the model of creature %s to %s"(t.entry, model));
    return Result.done;
}
