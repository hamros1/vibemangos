/**
 * World editing and live game administration.
 *
 * Each command's action is a function here taking first the player who typed it (`gm`); the catalog
 * (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.world;

import dmangos.world.gm.call;
import dmangos.world.social.group : Groups;
import dmangos.world.social.guild : Guilds;
import dmangos.world.character : PlayerDirectory;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.data.database : WorldDatabase;

import dmangos.world.character : Character;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.world.objects.movement : Position;

import core.time : MonoTime;
import std.format : format;
import std.math : sqrt;
import dmangos.world.gm.commands : ChatColor, colored, Rest;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.gm.admin : msecsSince, numberAtStart;
import dmangos.world.gm.targets : GmRemoteOp;
import dmangos.world.character.inventory : ItemState;
import dmangos.world.session.opcodes : ChatType, Language, Opcode;
import dmangos.world.character.player : DeathState;
import dmangos.protocol.chat : chatPacket, monsterChatPacket;
import dmangos.world.spells.casting : SpellTargets, TargetFlags;
import dmangos.world.spells : SpellInfo;
import dmangos.world.objects.updatefields;



/// `.server saveall`: every player saved, on every node, and the world told how long it took.
Result handleSaveAllCommand(GmCall gm, PlayerDirectory players)
{
    const started = MonoTime.currTime;
    uint count;
    foreach (other; players.onlinePlayers)
    {
        gm.self.grouping.sessionOf(other).gmActions.savePlayer();
        ++count;
    }
    // Every other node of a cluster saves its own (counted by presence).
    if (gm.sendEverywhere(GmRemoteOp.saveAll))
        count += cast(uint) gm.self.context.remotePlayers.all.length;
    const message = format!"Saved all %d online players in %d msec."(count, msecsSince(started));
    gm.self.gmActions.sendWorldText(message);
    gm.self.gmActions.sendWorldWideScreenText(message);
    gm.log("saved all players");
    return Result.done;
}

/// The game object selected, if it is still on the map; null (after a message if `showError`) if not.
GameObject selectedGameObject(Character gm, bool showError)
{
    auto go = gm.selectedGo ? cast(GameObject) gm.map.findObject(gm.selectedGo) : null;
    if (go is null && showError)
        gm.redSystemMessage("Select a game object first.");
    return go;
}

/// How far a game object is from the player, in yards.
float distanceToObject(Character gm, GameObject go)
{
    const at = go.position, here = gm.state.position;
    return sqrt(at.distanceSq(here));
}

/// The selected creature, or null after "No selection." or "Select a creature first.".
Creature selectionAsCreature(Character gm)
{
    const guid = gm.state.values.get!UNIT_FIELD_TARGET;
    if (guid == 0)
    {
        gm.redSystemMessage("No selection.");
        return null;
    }
    auto creature = cast(Creature) gm.map.findObject(guid);
    if (creature is null)
        gm.redSystemMessage("Select a creature first.");
    return creature;
}

/// `.npc vendoradditem <item> <amount> [extended cost]`: a ware for the selected vendor.
Result handleItemCommand(GmCall gm, WorldData worldData, WorldDatabase database, uint item, int amount = -1, uint costId = 0)
{
    import dmangos.world.creatures.npcdata : VendorItem;

    auto creature = gm.self.selectionAsCreature();
    if (creature is null)
        return Result.done;
    if (amount == -1)
    {
        gm.fail("You need to specify an amount.");
        return Result.done;
    }
    if (costId > 0) // 1.12 has no ItemExtendedCost.dbc
    {
        gm.fail("You've entered invalid extended cost id.");
        return Result.done;
    }
    const entry = creature.spawn.entry;
    if (const proto = item in worldData.items)
    {
        // The vendor sells the item by its own `BuyCount`; the amount is not kept.
        auto wares = &worldData.npcs.vendors.require(entry, null);
        const slot = cast(uint) wares.length;
        *wares ~= VendorItem(item, 0, 0, slot, 0);
        database.insertVendorItem(entry, item);
        gm.ok(format!"Item '%s' '%s' Added to list"(item, proto.details.name));
    }
    else
        gm.fail(format!"Item '%s' Not Found in Database."(item));
    gm.log(format!"added item %u to vendor %u"(item, entry));
    return Result.done;
}

/// `.npc vendorremoveitem <item>`: a ware taken off the selected vendor.
Result handleItemRemoveCommand(GmCall gm, WorldData worldData, WorldDatabase database, uint item)
{
    import std.algorithm.mutation : remove;
    import std.algorithm.searching : countUntil;

    auto creature = gm.self.selectionAsCreature();
    if (creature is null)
        return Result.done;
    const entry = creature.spawn.entry;
    auto wares = entry in worldData.npcs.vendors;
    const index = wares is null ? -1 : (*wares).countUntil!(ware => ware.item == item);
    if (index < 0)
    {
        gm.fail(format!"Item '%s' Not Found in List."(item));
        return Result.done;
    }
    *wares = (*wares).remove(index);
    database.deleteVendorItem(entry, item);
    if (const proto = item in worldData.items)
        gm.ok(format!"Item '%s' '%s' Deleted from list"(item, proto.details.name));
    else
        gm.ok(format!"Item '%s' Deleted from list"(item));
    gm.log(format!"removed item %u from vendor %u"(item, entry));
    return Result.done;
}

/// `.npc select`: the creature nearest on the ground among those in sight becomes the selection.
Result handleNpcSelectCommand(GmCall gm)
{
    const here = gm.self.state.position;
    Creature nearest;
    float nearestSquared = 999_999.0f;
    foreach (object; gm.self.map.objectsNear(here, gm.self.env.settings.visibilityDistance))
    {
        auto creature = cast(Creature) object;
        if (creature is null || !gm.self.map.seesObject(gm.self.state.guid, creature.guid))
            continue;
        const at = creature.position;
        const squared = at.distanceSq2d(here);
        if (squared < nearestSquared)
        {
            nearest = creature;
            nearestSquared = squared;
        }
    }
    if (nearest is null)
    {
        gm.fail("No inrange creatures found.");
        return Result.done;
    }
    gm.self.state.values.set!UNIT_FIELD_TARGET(nearest.guid);
    gm.self.flushPlayerChanges();
    gm.ok(format!"Set selection to %s (%s)"(nearest.guid,
        nearest.template_ is null ? "Unknown" : nearest.template_.name));
    return Result.done;
}

/// `.gobject select [1]`: the nearest game object in sight selected, or with 1 the one after the selection.
Result handleGameObjectSelectCommand(GmCall gm, string mode = null)
{
    import std.algorithm.searching : countUntil;

    GameObject[] seen;
    foreach (object; gm.self.map.objectsNear(gm.self.state.position, gm.self.env.settings.visibilityDistance))
        if (auto go = cast(GameObject) object)
            if (gm.self.map.seesObject(gm.self.state.guid, go.guid))
                seen ~= go;
    GameObject chosen;
    if (mode.length && mode[0] == '1' && seen.length)
    {
        // The one after the selected (or the first): `.gobject select 1` steps through them.
        auto current = gm.self.selectedGameObject(false);
        const index = seen.countUntil!(go => go is current);
        if (current is null)
            chosen = seen[0];
        else if (index >= 0)
            chosen = seen[(index + 1) % seen.length];
    }
    if (chosen is null)
    {
        float closest = 9999.0f;
        foreach (go; seen)
        {
            const distance = gm.self.distanceToObject(go);
            if (distance < closest)
            {
                closest = distance;
                chosen = go;
            }
        }
    }
    if (chosen is null)
    {
        gm.fail("No inrange GameObject found.");
        return Result.done;
    }
    gm.self.selectedGo = chosen.guid;
    gm.ok(format!"Selected GameObject [ %s ] which is %.3f meters away from you."(
        chosen.template_.name, gm.self.distanceToObject(chosen)));
    return Result.done;
}

/// `.addtrainerspell <teaching spell> [copper] [level]`: a lesson for the selected trainer, saved.
Result handleAddTrainerSpellCommand(GmCall gm, WorldData worldData, WorldDatabase database, uint spell, uint cost = 0, ubyte requiredLevel = 0)
{
    import std.algorithm.searching : canFind;
    import dmangos.mysql : DatabaseException;
    import dmangos.world.creatures.npchandlers : NpcFlag;
    import dmangos.world.creatures.npcdata : trainerLesson;

    auto creature = gm.self.selectedCreature(true);
    if (creature is null)
        return Result.done;
    if (!(creature.values.get!UNIT_NPC_FLAGS & NpcFlag.trainer))
    {
        gm.fail("Select a trainer first.");
        return Result.done;
    }
    const lesson = trainerLesson(worldData.spells, spell, cost, requiredLevel);
    if (!lesson.learnedSpell)
    {
        gm.fail("Use the ID of a supported trainer spell that teaches a lesson.");
        return Result.done;
    }
    const entry = creature.template_.entry;
    if (gm.self.npcs.trainerSpells(creature).canFind!(existing => existing.learnedSpell == lesson.learnedSpell))
    {
        gm.fail("The trainer already offers that lesson.");
        return Result.done;
    }
    try
    {
        if (!gm.canWrite || !database.insertTrainerLesson(entry, spell, cost, requiredLevel))
        {
            gm.fail("The lesson could not be added. It may already be saved.");
            return Result.done;
        }
        worldData.npcs.trainers[entry] ~= lesson;
        gm.log(format!"added trainer spell %s at entry %s, cost %s, required level %s"(spell, entry, cost,
            requiredLevel));
        gm.ok(format!("Trainer %s will teach %s. Other workers will load the lesson on their next "
            ~ "catalog refresh.")(entry, lesson.learnedSpell));
    }
    catch (DatabaseException)
        gm.fail("The world database could not save the lesson.");
    return Result.done;
}

/// `.npc listAgent`: the selected creature's script, spell list and EventAI events.
Result handleListAiAgentCommand(GmCall gm, WorldData worldData)
{
    auto creature = gm.self.selectedCreature(true);
    if (creature is null)
        return Result.done;
    const entry = creature.template_.entry, spawn = creature.spawn.guid;
    const spellList = creature.template_.spellList;
    const scriptName = worldData.creatureScriptNames.get(entry, "");
    const events = worldData.eventAi.byCreature.get(entry, null);
    const spawnEvents = worldData.eventAi.bySpawn.get(spawn, null);
    gm.say(format!("Creature %s, spawn %s, script %s, spell list %s, EventAI events %s by entry and %s "
        ~ "by spawn.")(entry, spawn, scriptName.length ? scriptName : "none", spellList, events.length,
        spawnEvents.length));
    foreach (ref spell; worldData.creatureSpellLists.get(spellList, null))
        gm.say(format!"Spell %s, target %s, availability %s%%, repeat %s–%s ms."(spell.spell,
            spell.targetId, spell.availability, spell.repeatMin, spell.repeatMax));
    return Result.done;
}

/// `.gobject export`: the selected game object's spawn, as its row would hold it.
Result handleGameObjectExportCommand(GmCall gm)
{
    auto go = gm.self.selectedGameObject(true);
    if (go is null)
        return Result.done;
    const at = go.position;
    const rotation = go.spawn.rotation;
    gm.say(format!"Game object %s, spawn %s, map %s, position %.6f %.6f %.6f %.6f."(go.spawn.entry,
        go.spawn.guid, gm.self.map.id, at.x, at.y, at.z, at.orientation));
    gm.say(format!"Rotation %.6f %.6f %.6f %.6f, respawn %s seconds."(rotation[0], rotation[1],
        rotation[2], rotation[3], go.spawn.respawnSeconds));
    return Result.done;
}

/// `.gobject info`: the selected game object's fields and distance.
Result handleGameObjectInfoCommand(GmCall gm)
{
    import dmangos.world.objects.gameobject : GameObjectType;

    auto go = gm.self.selectedGameObject(true);
    if (go is null)
        return Result.done;
    ref const values = go.values;
    gm.self.colorSystemMessage(ChatColor.silver, go.template_.name);
    void field(T)(string label, T value)
    {
        gm.say(colored(ChatColor.green, label) ~ "  " ~ colored(ChatColor.sky, format!"%s"(value)));
    }
    field("Entry", go.spawn.entry);
    field("Model", values.get!GAMEOBJECT_DISPLAYID);
    field("State", values.get!GAMEOBJECT_STATE);
    field("Flags", values.get!GAMEOBJECT_FLAGS);
    field("Dynamic flags", values.get!GAMEOBJECT_DYN_FLAGS);
    field("Faction", values.get!GAMEOBJECT_FACTION);
    field("Type", cast(GameObjectType) values.get!GAMEOBJECT_TYPE_ID);
    field("Distance", format!"%.2f"(gm.self.distanceToObject(go)));
    field("Scale", values.get!OBJECT_FIELD_SCALE_X);
    field("Rotation", format!"%.3f, %.3f, %.3f, %.3f"(values.get!GAMEOBJECT_ROTATION(0),
        values.get!GAMEOBJECT_ROTATION(1), values.get!GAMEOBJECT_ROTATION(2), values.get!GAMEOBJECT_ROTATION(3)));
    return Result.done;
}

/// `.gobject activate`: the selected game object opened, or closed if it is open.
Result handleGameObjectActivateCommand(GmCall gm)
{
    auto go = gm.self.selectedGameObject(true);
    if (go is null)
        return Result.done;
    ref values = go.values;
    if (values.get!GAMEOBJECT_STATE == 1)
    {
        values.set!GAMEOBJECT_STATE(0u);
        values.set!GAMEOBJECT_FLAGS(values.get!GAMEOBJECT_FLAGS - 1);
        gm.info("Gameobject closed.");
    }
    else
    {
        values.set!GAMEOBJECT_STATE(1u);
        values.set!GAMEOBJECT_FLAGS(values.get!GAMEOBJECT_FLAGS + 1);
        gm.info("Gameobject opened.");
    }
    gm.self.map.flushGameObject(go);
    gm.log(format!"opened/closed gameobject %s, entry %u"(go.template_.name, go.spawn.entry));
    return Result.done;
}

/// `.npc delete`: the selected creature's spawn deleted, from the world and the database.
Result handleDeleteCommand(GmCall gm)
{
    auto creature = gm.self.selectionAsCreature();
    if (creature is null)
        return Result.done;
    const at = creature.position;
    if (!gm.self.context.spawnEditor.deleteCreatureSpawn(gm.self.map, creature))
    {
        gm.fail("Could not delete the creature.");
        return Result.done;
    }
    gm.log(format!"used npc delete, sqlid %u, creature %s, pos %f %f %f"(creature.spawn.guid,
        creature.template_.name, at.x, at.y, at.z));
    gm.info(format!"Deleted creature ID %u"(creature.spawn.guid));
    return Result.done;
}

/// `.gobject spawn <entry> [save]`: a game object at the GM's position, saved if `save` is positive.
Result handleGameObjectSpawnCommand(GmCall gm, WorldData worldData, uint entry = 0, int save = 0)
{
    if (entry == 0)
        return Result.syntax;
    if (entry !in worldData.gameObjectTemplates)
    {
        gm.fail(format!"GameObject Info '%s' Not Found"(entry));
        return Result.done;
    }
    const at = gm.self.state.position;
    auto go = gm.self.context.spawnEditor.spawnGameObjectAt(gm.self.map, entry, at, save > 0);
    if (go is null)
    {
        gm.fail("Could not spawn the game object.");
        return Result.done;
    }
    gm.ok(format!"Spawning GameObject By Entry '%s'"(entry));
    gm.log(format!"spawned gameobject %s, entry %u at %u %f %f %f%s"(go.template_.name, entry, gm.self.state.mapId,
        at.x, at.y, at.z, save > 0 ? ", saved in DB" : ""));
    return Result.done;
}

/// `.gobject delete`: the selected game object's spawn deleted.
Result handleGameObjectDeleteCommand(GmCall gm)
{
    auto go = gm.self.selectedGameObject(true);
    if (go is null)
        return Result.done;
    if (!gm.self.context.spawnEditor.deleteGameObjectSpawn(gm.self.map, go))
    {
        gm.fail("Could not delete the game object.");
        return Result.done;
    }
    gm.log(format!"deleted gameobject %s, entry %u"(go.template_.name, go.spawn.entry));
    gm.self.selectedGo = 0;
    return Result.done;
}

/// `.gobject enable`: the selected game object's dynamic flag toggled.
Result handleGameObjectEnableCommand(GmCall gm)
{
    auto go = gm.self.selectedGameObject(true);
    if (go is null)
        return Result.done;
    if (go.values.get!GAMEOBJECT_DYN_FLAGS == 1)
    {
        go.values.set!GAMEOBJECT_DYN_FLAGS(0u);
        gm.info("Gameobject deactivated.");
    }
    else
    {
        go.values.set!GAMEOBJECT_DYN_FLAGS(1u);
        gm.info("Gameobject activated.");
    }
    gm.self.map.flushGameObject(go);
    gm.log(format!"activated/deactivated gameobject %s, entry %u"(go.template_.name, go.spawn.entry));
    return Result.done;
}

/// `.gobject scale [scale]`: the selected game object's size (1 by default), not saved.
Result handleGameObjectScaleCommand(GmCall gm, float scale = 0)
{
    auto go = gm.self.selectedGameObject(true);
    if (go is null)
        return Result.done;
    if (!scale)
        scale = 1;
    go.values.set!OBJECT_FIELD_SCALE_X(scale);
    gm.info(format!"Set scale to %.3f"(scale));
    gm.log(format!"set scale on gameobject %s to %.3f, entry %u"(go.template_.name, scale, go.spawn.entry));
    // Made anew for the clients to see (the `gameobject` table has no size: it is not saved).
    gm.self.map.removeObject(go.guid);
    gm.self.map.addObject(go);
    return Result.done;
}

/// `.gobject animprogress <progress>`.
Result handleGameObjectAnimProgressCommand(GmCall gm, uint progress = 0)
{
    auto go = gm.self.selectedGameObject(false);
    if (go is null)
        return Result.syntax;
    go.values.set!GAMEOBJECT_ANIMPROGRESS(progress);
    gm.self.map.flushGameObject(go);
    gm.info(format!"Set ANIMPROGRESS to %u"(progress));
    return Result.done;
}

/// `.gobject move`: the selected game object's spawn moved to the GM's position.
Result handleGameObjectMoveCommand(GmCall gm)
{
    import dmangos.world.objects.gameobject : GameObjectSpawn;

    auto go = gm.self.selectedGameObject(true);
    if (go is null)
        return Result.done;
    GameObjectSpawn changed = go.spawn;
    const at = gm.self.state.position;
    changed.x = at.x;
    changed.y = at.y;
    changed.z = at.z;
    changed.orientation = at.orientation;
    if (auto moved = gm.self.context.spawnEditor.respawnGameObjectAs(gm.self.map, go, changed))
        gm.self.selectedGo = moved.guid;
    else
        gm.fail("Could not move the game object.");
    return Result.done;
}

/// `.gobject rotate <x|y|o> [degrees]`: the selected game object turned about an axis, or to the GM's facing.
Result handleGameObjectRotateCommand(GmCall gm, string axis = null, float degrees = 0)
{
    import std.ascii : toLower;
    import std.math : cos, sin, PI;
    import dmangos.world.objects.gameobject : GameObjectSpawn;

    if (axis.length == 0)
        return Result.syntax;
    auto go = gm.self.selectedGameObject(true);
    if (go is null)
        return Result.done;
    const radians = degrees * (cast(float) PI / 180.0f);
    GameObjectSpawn changed = go.spawn;
    switch (axis[0].toLower)
    {
    case 'x':
        changed.rotation[0] += radians;
        break;
    case 'y':
        changed.rotation[1] += radians;
        break;
    case 'o':
        const facing = gm.self.state.position.orientation;
        changed.rotation[2] = sin(facing / 2);
        changed.rotation[3] = cos(facing / 2);
        break;
    default:
        gm.fail("Choose an axis: x, y, or o.");
        return Result.done;
    }
    if (auto rotated = gm.self.context.spawnEditor.respawnGameObjectAs(gm.self.map, go, changed))
        gm.self.selectedGo = rotated.guid;
    else
        gm.fail("Could not rotate the game object.");
    return Result.done;
}

/// `.npc come`: the selected creature walks to the GM.
Result handleNpcComeCommand(GmCall gm)
{
    auto creature = gm.self.selectedCreature(true);
    if (creature is null)
        return Result.done;
    gm.self.npcWalkTo(creature, gm.self.state.position);
    gm.log(format!"used npc come command on %s, sqlid %u"(creature.template_.name, creature.spawn.guid));
    return Result.done;
}

/// `.npc possess`: the GM controls the selected creature, as the client controls a charmed one.
Result handleNpcPossessCommand(GmCall gm)
{
    auto creature = gm.self.selectedCreature(true);
    if (creature is null)
        return Result.done;
    if (!gm.self.state.alive || !creature.alive || creature.ai is null || (creature.petOwner && creature !is gm.self.pets.ownPet)
        || creature.values.get!UNIT_FIELD_CHARMEDBY)
    {
        gm.fail("This creature cannot be possessed.");
        return Result.done;
    }
    gm.self.pets.takeCharm(creature, null, true);
    return Result.done;
}

/// `.npc unpossess`: the possessed creature let go.
Result handleNpcUnPossessCommand(GmCall gm)
{
    gm.self.pets.releaseCharmForHandoff();
    return Result.done;
}

/// `.npc return`: the selected creature's fight forgotten, or a walk back to its spawn point.
Result handleNpcReturnCommand(GmCall gm)
{
    auto creature = gm.self.selectedCreature(false);
    if (creature is null)
        return Result.done;
    if (creature.ai !is null && creature.ai.inCombat)
    {
        creature.ai.bind(gm.self.map);
        creature.ai.scriptEvade();
    }
    else
    {
        const spawn = creature.spawn;
        gm.self.npcWalkTo(creature, Position(spawn.x, spawn.y, spawn.z, spawn.orientation));
    }
    gm.log(format!"returned NPC %s, sqlid %u"(creature.template_.name, creature.spawn.guid));
    return Result.done;
}

/// A walk to `at`, then what it did before.
void npcWalkTo(Character gm, Creature creature, Position at)
{
    import dmangos.vmap.math : Vector3;
    import dmangos.world.creatures.motion : PointMovement;

    auto previous = creature.generator;
    if (auto point = cast(PointMovement) previous)
        previous = point.after;
    auto move = new PointMovement(Vector3(at.x, at.y, at.z), at.orientation, true, previous);
    creature.generator = move;
    move.initialize(creature, gm.map);
    gm.map.wake(creature.guid);
}

/// `.character resetreputation`: every standing of the selected player back to its start.
Result handleResetReputationCommand(GmCall gm)
{
    auto target = gm.self.selectedCharacter(false);
    if (target is null)
    {
        gm.fail("Select a player or yourself first.");
        return Result.done;
    }
    if (target.state.reputation !is null)
    {
        target.state.reputation.initialize();
        target.reputations.saveReputation();
    }
    gm.ok("Done. Relog for changes to take effect.");
    gm.log(format!"used reset reputation for %s"(target.state.name));
    return Result.done;
}

/// `.character repairitems`: the selected player's items back to full durability.
Result handleRepairItemsCommand(GmCall gm)
{
    auto target = gm.self.selectedCharacter(false);
    if (target is null)
        return Result.syntax;
    foreach (item; target.state.inventory.all())
    {
        if (item.durability == item.maxDurability)
            continue;
        if (item.durability == 0 && item.isEquipped)
            target.state.inventory.equipmentChanged = true; // a broken worn item gives its stats again
        item.values.set!ITEM_FIELD_DURABILITY(item.maxDurability);
        target.state.inventory.setState(item, ItemState.changed);
    }
    target.flushInventory();
    gm.ok("Items Repaired");
    return Result.done;
}

/// `.demorph`: the selected player (or the GM) back to its own model.
Result handleDeMorphCommand(GmCall gm)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        target = gm.self;
    ref values = target.state.values;
    values.set!UNIT_FIELD_DISPLAYID(values.get!UNIT_FIELD_NATIVEDISPLAYID);
    target.flushPlayerChanges();
    return Result.done;
}

/// `.mount <model>`: the selected player or creature mounted on a model.
Result handleMountCommand(GmCall gm, uint modelId = 0)
{
    if (modelId == 0)
    {
        gm.fail("No model specified");
        return Result.done;
    }
    auto target = gm.self.selectedCharacter(false);
    auto creature = target is null ? gm.self.selectedCreature(false) : null;
    if (target is null && creature is null)
    {
        gm.fail("No target found.");
        return Result.done;
    }
    ref values = target !is null ? target.state.values : creature.values;
    if (values.get!UNIT_FIELD_MOUNTDISPLAYID != 0)
    {
        gm.fail("Target is already mounted.");
        return Result.done;
    }
    values.set!UNIT_FIELD_MOUNTDISPLAYID(modelId);
    if (target !is null)
        target.flushPlayerChanges();
    else
        gm.self.map.flushObjectChanges(creature);
    gm.info(format!"Now mounted with model %d."(modelId));
    gm.log(format!"used mount command to model %u"(modelId));
    return Result.done;
}

// -----------------------------------------------------------------------
// Killing, reviving and casting
// -----------------------------------------------------------------------

/// `.kill`: the selected player killed outright, or the selected creature by Death Touch.
Result handleKillCommand(GmCall gm, WorldData worldData, Groups groups)
{
    enum uint deathTouch = 5;
    const guid = gm.self.state.values.get!UNIT_FIELD_TARGET;
    if (auto target = cast(Character) gm.self.map.find(guid))
    {
        gm.log("used kill command on PLAYER " ~ target.state.name);
        // Killed outright, not by damage: god mode does not stop it.
        target.asGmTarget.killedByGm(gm.self.state.name);
        return Result.done;
    }
    auto creature = cast(Creature) gm.self.map.findObject(guid);
    if (creature is null)
    {
        gm.fail("Select a unit first.");
        return Result.done;
    }
    gm.log(format!"used kill command on CREATURE %u [%s], sqlid %u%s"(creature.spawn.entry, creature.template_.name,
        creature.spawn.guid, groups.of(gm.self.state.guid) !is null ? ", in group" : ""));
    const spell = worldData.spells.spell(deathTouch);
    if (spell is null)
        return Result.syntax;
    gm.self.spells.castSpell(spell, SpellTargets(TargetFlags.unit, creature.guid), true, 0);
    return Result.done;
}

/// `.killplr <name>`: the named player killed, on any node.
Result handleKillByPlrCommand(GmCall gm, PlayerDirectory players, Rest name = Rest.init)
{
    auto found = players.onlinePlayer(name);
    if (found is null)
    {
        if (const remote = players.remotePlayer(name))
            if (gm.sendElsewhere(name, GmRemoteOp.kill, name))
            {
                gm.log(format!"remote killed %s (Name: %s)"(remote.entry.guid, remote.entry.name));
                return Result.done;
            }
        gm.fail(format!"Player %s is not online or does not exist."(name));
        return Result.done;
    }
    auto target = gm.self.grouping.sessionOf(found);
    const wasAlive = target.state.deathState == DeathState.alive;
    target.asGmTarget.killedByName(gm.sink, gm.self.state.name, name);
    if (wasAlive)
        gm.log(format!"remote killed %s (Name: %s)"(target.state.guid, target.state.name));
    return Result.done;
}

/// `.reviveplr <name>`: the named player alive again, on any node.
Result handleReviveByNameCommand(GmCall gm, PlayerDirectory players, Rest name = Rest.init)
{
    auto found = players.onlinePlayer(name);
    if (found is null)
    {
        if (players.remotePlayer(name) !is null && gm.sendElsewhere(name, GmRemoteOp.revive, name))
        {
            gm.log("revived player " ~ name);
            return Result.done;
        }
        gm.fail(format!"Could not find player %s."(name));
        return Result.done;
    }
    auto target = gm.self.grouping.sessionOf(found);
    const wasDead = target.state.deathState != DeathState.alive;
    target.asGmTarget.revivedByName(gm.sink, name);
    if (wasDead)
        gm.log("revived player " ~ name);
    return Result.done;
}

/// The cast commands' target: the selected player, else the selected creature; null after a message.
Object castTarget(Character gm)
{
    if (auto character = gm.selectedCharacter(false))
        return character;
    if (auto creature = gm.selectedCreature(false))
        return creature;
    gm.redSystemMessage("Must select a char or creature.");
    return null;
}

/// The spell whose id `text` starts with (`numberAtStart`), and the id; null after "Invalid spell id!".
const(SpellInfo)* spellNamed(Character gm, string text, out uint id)
{
    id = numberAtStart(text);
    const spell = gm.env.worldData.spells.spell(id);
    if (spell is null)
        gm.redSystemMessage("Invalid spell id!");
    return spell;
}

/// The guid of a cast command's target.
ulong guidOf(Character gm, Object target)
{
    if (auto character = cast(Character) target)
        return character.state.guid;
    return (cast(Creature) target).guid;
}

/// The GM log line for a cast command at `target` (none for the GM's own casts at itself).
void logCast(Character gm, string action, uint spellId, Object target, bool self)
{
    if (auto character = cast(Character) target)
    {
        if (!self)
            gm.gmLog(format!"%s %d on PLAYER %s"(action, spellId, character.state.name));
    }
    else if (auto creature = cast(Creature) target)
        gm.gmLog(format!"%s %d on CREATURE %u [%s], sqlid %u"(action, spellId, creature.spawn.entry,
            creature.template_.name, creature.spawn.guid));
}

/// `.debug castspell <spell>`: the GM casts a spell at the selected player or creature.
Result handleCastSpellCommand(GmCall gm, Rest args = Rest.init)
{
    auto target = gm.self.castTarget();
    if (target is null)
        return Result.done;
    uint id;
    const spell = gm.self.spellNamed(args, id);
    if (spell is null)
        return (id != 0) ? Result.done : Result.syntax; // no number at all: the usage too
    gm.info(format!"Casting spell %d on target."(id));
    gm.self.spells.castSpell(spell, SpellTargets(TargetFlags.unit, gm.self.guidOf(target)), false, 0);
    gm.self.logCast("casted spell", id, target, target is gm.self);
    return Result.done;
}

/// `.debug castspellne <spell>`: the look of a cast and nothing else, for this GM only (in the 1.12 client's
/// layout).
Result handleCastSpellPreviewCommand(GmCall gm, Rest args = Rest.init)
{
    import dmangos.world.spells.casting : SpellMissInfo, TargetResult;
    import dmangos.protocol.spell : spellGoPacket, spellStartPacket;

    auto target = gm.self.castTarget();
    if (target is null)
        return Result.done;
    uint id;
    const spell = gm.self.spellNamed(args, id);
    if (spell is null)
        return (id != 0) ? Result.done : Result.syntax; // no number at all: the usage too
    gm.info(format!"Casting spell %d on target."(id));
    const guid = gm.self.guidOf(target);
    const targets = SpellTargets(TargetFlags.unit, guid);
    gm.self.deliver(spellStartPacket(gm.self.state.guid, id, 0, targets));
    gm.self.deliver(spellGoPacket(gm.self.state.guid, id, [TargetResult(guid, SpellMissInfo.none)],
        targets));
    gm.self.logCast("casted spell", id, target, target is gm.self);
    return Result.done;
}

/// `.debug castself <spell>`: the selected player or creature casts a spell at itself.
Result handleCastSelfCommand(GmCall gm, Rest args = Rest.init)
{
    auto target = gm.self.castTarget();
    if (target is null)
        return Result.done;
    uint id;
    const spell = gm.self.spellNamed(args, id);
    if (spell is null)
        return (id != 0) ? Result.done : Result.syntax; // no number at all: the usage too
    gm.info(format!"Target is casting spell %d on himself."(id));
    if (auto character = cast(Character) target)
        character.spells.castSpell(spell, SpellTargets(TargetFlags.unit, character.state.guid), false, 0);
    else if (auto creature = cast(Creature) target)
        creature.ai.castFromCommand(spell, gm.self.map);
    gm.self.logCast("used castself with spell", id, target, target is gm.self);
    return Result.done;
}

/**
 * `.invisible`: invisible and invincible, or neither again: only game masters with their tag on and the
 * player's group see it, creatures leave it alone, its friends are told it went offline.
 */
Result handleInvisibleCommand(GmCall gm)
{
    const on = !gm.self.state.gmInvisible;
    gm.self.state.gmInvisible = on;
    gm.self.gmSession.invincible = on;
    gm.self.contacts.announceToFriends(!on);
    gm.self.map.refreshVisibility(gm.self);
    // Two spaces before ON or OFF, as players have always seen it.
    gm.ok(format!("Invisibility and Invincibility are now  %s. You may have to leave and re-enter "
        ~ "this zone for changes to take effect.")(on ? "ON" : "OFF"));
    return Result.done;
}

/// `.guild create <name>`: a guild of the selected player, who leads it alone.
Result handleGuildCreateCommand(GmCall gm, Guilds guilds, Rest name = Rest.init)
{
    import std.ascii : isAlpha;

    if (name.length == 0)
        return Result.syntax;
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.syntax;
    if (target.guild.current() !is null)
    {
        gm.fail(format!"%s is already in a guild."(target.state.name));
        return Result.done;
    }
    if (name.length > 75)
    {
        gm.fail(format!"The name is %s characters too long."(name.length - 75));
        return Result.done;
    }
    foreach (c; name)
        if (!isAlpha(c) && c != ' ')
        {
            gm.fail("Error, name can only contain chars A-Z and a-z.");
            return Result.done;
        }
    if (guilds.named(name) !is null)
    {
        gm.fail("Guild name is already taken.");
        return Result.done;
    }
    target.gmFoundGuild(name);
    gm.self.context.guildFieldsHere();
    gm.ok("Guild created");
    return Result.done;
}

/// `.invincible`: creatures leave the selected player (or the GM) alone, or no longer.
Result handleInvincibleCommand(GmCall gm)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
    {
        gm.fail("Select a player or yourself first.");
        return Result.done;
    }
    target.gmSession.invincible = !target.gmSession.invincible;
    if (target !is gm.self)
        gm.log("toggled invincibility on " ~ target.state.name);
    gm.ok("Invincibility is now " ~ (target.gmSession.invincible
        ? "ON. You may have to leave and re-enter this zone for changes to take effect."
        : "OFF. Exit and re-enter this zone for this change to take effect."));
    return Result.done;
}

/// `.npc flags <flags>`: the selected creature's NPC flags until it respawns (the template is not changed).
Result handleNpcFlagCommand(GmCall gm, uint flags)
{
    if (gm.self.state.values.get!UNIT_FIELD_TARGET == 0)
    {
        gm.fail("No selection.");
        return Result.done;
    }
    auto creature = gm.self.selectedCreature(true);
    if (creature is null)
        return Result.done;
    creature.values.set!UNIT_NPC_FLAGS(flags);
    gm.self.map.flushObjectChanges(creature);
    gm.ok("Value saved, you may need to rejoin or clean your client cache.");
    gm.log(format!"changed npc flags of creature %u [%s] to %u"(creature.template_.entry, creature.template_.name,
        flags));
    return Result.done;
}

/// `.npc say` and `.npc yell`: the selected creature (or player) says it.
bool monsterChat(Character gm, string text, bool yell)
{
    if (auto creature = gm.selectedCreature(false))
    {
        const range = yell ? gm.env.settings.listenRangeYell : gm.env.settings.listenRangeSay;
        const type = yell ? ChatType.CHAT_MSG_MONSTER_YELL : ChatType.CHAT_MSG_MONSTER_SAY;
        gm.map.sendInRange(creature.position, range, monsterChatPacket(type, creature.guid, creature.template_.name, text));
        return true;
    }
    if (auto speaker = gm.selectedCharacter(false))
    {
        speaker.map.sendToWatchers(speaker, chatPacket(yell ? ChatType.CHAT_MSG_YELL : ChatType.CHAT_MSG_SAY,
            Language.LANG_UNIVERSAL, speaker.state.guid, text), true);
        return true;
    }
    gm.redSystemMessage("Please select a creature or player before using this command.");
    return true;
}

/// `.npc say <text>`.
Result handleMonsterSayCommand(GmCall gm, Rest text = Rest.init)
{
    return (gm.self.monsterChat(text, false)) ? Result.done : Result.syntax;
}

/// `.npc yell <text>`.
Result handleMonsterYellCommand(GmCall gm, Rest text = Rest.init)
{
    return (gm.self.monsterChat(text, true)) ? Result.done : Result.syntax;
}



// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

/**
 * `.kill` on a creature (Death Touch) and on a player, `.killplr`, `.reviveplr`, `.npc respawn`, and the
 * cheats that change casting and damage (`.cheat god`, `.cheat casttime`, `.cheat status`).
 */
unittest
{
    import core.time : MonoTime, msecs, seconds;
    import std.algorithm.searching : canFind;
    import std.format : format;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.gm.commands : ChatColor, colored;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.character.player : DeathState, Player;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : DamageClass;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    context.worldData.spells.byId[5] = testSpell(5, 1, 25, 0); // Death Touch
    context.worldData.spells.edit(5).casting.dmgClass = DamageClass.none;
    auto gm = loggedIn(context, db, 7, "Varian", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.gameMaster);
    auto anduin = loggedIn(context, db, 8, "Anduin", Position(-8948, -132, 83.53f));
    gm.read();
    anduin.read();
    auto map = context.map(0);
    auto keeper = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    auto victim = cast(Player) anduin.session.state;

    // Nothing selected.
    gm.say(".kill");
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ "Select a unit first.|r"]);

    // `.npc select`: the nearest creature.
    gm.say(".npc select");
    {
        const said = systemMessages(gm.read());
        const chosen = (cast(Player) gm.session.state).values.get!UNIT_FIELD_TARGET;
        assert(chosen != 0 && cast(Creature) map.findObject(chosen) !is null);
        assert(said.length == 1 && said[0].canFind("Set selection to "));
    }

    // `.npc vendoradditem` and `.npc vendorremoveitem` on the innkeeper.
    gm.write(Opcode.CMSG_SET_SELECTION, ClientGuid(keeper.guid));
    gm.say(format!".npc vendoradditem %s"(itemShirt));
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ "You need to specify an amount.|r"]);
    gm.say(format!".npc vendoradditem %s 1 5"(itemShirt));
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ "You've entered invalid extended cost id.|r"]);
    gm.say(format!".npc vendoradditem %s 1"(itemShirt));
    assert(systemMessages(gm.read()).length == 1 && db.vendorRows.canFind([creatureInnkeeper, itemShirt]));
    assert(context.worldData.npcs.vendors[creatureInnkeeper].canFind!(v => v.item == itemShirt));
    gm.say(format!".npc vendorremoveitem %s"(itemShirt));
    assert(systemMessages(gm.read())[0].canFind("Deleted from list") && !db.vendorRows.canFind([creatureInnkeeper, itemShirt]));
    gm.say(format!".npc vendorremoveitem %s"(itemShirt));
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ format!"Item '%s' Not Found in List.|r"(itemShirt)]);

    // A creature: Death Touch.
    gm.write(Opcode.CMSG_SET_SELECTION, ClientGuid(keeper.guid));
    gm.say(".kill");
    assert(opcodesOf(gm.read()).canFind(Opcode.SMSG_SPELLINSTAKILLLOG) && !keeper.alive, "dead");

    // `.npc respawn` on its corpse: gone now, back a second later.
    gm.say(".npc respawn");
    assert(systemMessages(gm.read())[0].canFind("Respawning a Creature: `"));
    assert(map.findObject(keeper.guid) is null);
    now += 2.seconds;
    context.update(now);
    auto again = cast(Creature) map.findObject(keeper.guid);
    assert(again !is null && again.alive, "back");
    // Valid input that cannot be carried out gets its own message, not the usage too.
    gm.say(".npc respawn");
    assert(systemMessages(gm.read())
        == [ChatColor.softRed ~ "You must select a creature's corpse with a valid CreatureSpawn point.|r"]);
    gm.say(".debug castspell 999999");
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ "Invalid spell id!|r"]);

    // A player, by selection and by name; and back to life by name.
    gm.write(Opcode.CMSG_SET_SELECTION, ClientGuid(victim.guid));
    gm.say(".kill");
    gm.read();
    assert(victim.deathState == DeathState.corpse);
    assert(systemMessages(anduin.read()) == [ChatColor.sky ~ "Varian killed you with a GM command.|r"]);
    gm.say(".killplr anduin");
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ "Player anduin is already dead.|r"]);
    gm.say(".reviveplr anduin");
    assert(systemMessages(gm.read()) == [ChatColor.green ~ "Revived player anduin.|r"]);
    assert(victim.deathState == DeathState.alive
        && victim.values.get!UNIT_FIELD_HEALTH == victim.values.get!UNIT_FIELD_MAXHEALTH);
    gm.say(".reviveplr anduin");
    assert(systemMessages(gm.read()) == [ChatColor.green ~ "Player anduin is not dead.|r"]);
    gm.say(".killplr anduin");
    assert(systemMessages(gm.read()) == [ChatColor.green ~ "Killed player anduin.|r"]);
    assert(systemMessages(anduin.read()) == [ChatColor.sky ~ "You were killed by Varian with a GM command.|r"]);
    gm.say(".killplr nobody");
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ "Player nobody is not online or does not exist.|r"]);
    gm.say(".reviveplr anduin");
    gm.read();

    // God mode: no damage taken.
    gm.write(Opcode.CMSG_SET_SELECTION, ClientGuid(victim.guid));
    gm.say(".cheat god");
    assert(systemMessages(gm.read()) == [ChatColor.sky ~ "Damage immunity: on for Anduin.|r"]);
    assert(systemMessages(anduin.read()) == [ChatColor.green ~ "Varian turned on Damage immunity.|r"]);
    const health = victim.values.get!UNIT_FIELD_HEALTH;
    anduin.session.character.unit.spellHitBy(keeper.guid, 50);
    assert(victim.values.get!UNIT_FIELD_HEALTH == health);
    gm.say(".cheat casttime on");
    gm.say(".cheat status");
    const status = systemMessages(gm.read());
    assert(status.canFind("Damage immunity  " ~ ChatColor.green ~ "On|r"));
    assert(status.canFind("Instant casts  " ~ ChatColor.green ~ "On|r"));
    assert(status.canFind("Skip area requirements  " ~ ChatColor.grey ~ "Off|r"));
}

/// `.npc come` walks the selected creature to the GM; `.npc return` walks it back to its spawn point.
unittest
{
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.creatures.motion : PointMovement;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto gm = loggedIn(context, db, 7, "Varian", Position(-8940, -132, 83.53f), AccountLevel.administrator);
    gm.read();
    auto keeper = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    gm.write(Opcode.CMSG_SET_SELECTION, ClientGuid(keeper.guid));
    gm.say(".npc come");
    auto walk = cast(PointMovement) keeper.generator;
    assert(walk !is null && !keeper.spline.finalized, "walking to the GM");
    gm.say(".npc return");
    assert(cast(PointMovement) keeper.generator !is null, "and back");
}

/// `.gobject select` the nearest game object, `.gobject info` on it, `.gobject activate` it.
unittest
{
    import std.algorithm.searching : canFind, startsWith;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.gm.commands : ChatColor, colored;
    import dmangos.world.objects.gameobject : GameObject, GameObjectSpawn, GameObjectTemplate, GameObjectType;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto gm = loggedIn(context, db, 7, "Varian", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.administrator);
    gm.read();
    gm.say(".gobject info");
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ "Select a game object first.|r"]);

    GameObjectTemplate door = {entry: 9001, type: GameObjectType.door, displayId: 1, name: "Door"};
    context.worldData.gameObjectTemplates[9001] = door;
    context.worldData.gameObjectSpawns ~= GameObjectSpawn(90001, 9001, 0, -8949, -131, 83.53f);
    auto go = context.objectFactory.make(context.worldData.gameObjectSpawns[$ - 1]);
    context.map(0).addObject(go);
    gm.read();

    gm.say(".gobject select");
    assert(systemMessages(gm.read())[0].startsWith(ChatColor.green ~ "Selected GameObject [ Door ] which is 1."));
    gm.say(".gobject info");
    const info = systemMessages(gm.read());
    assert(info.canFind(colored(ChatColor.green, "Entry") ~ "  " ~ colored(ChatColor.sky, "9001")));
    assert(info.canFind(colored(ChatColor.green, "Type") ~ "  " ~ colored(ChatColor.sky, "door")));
    gm.say(".gobject activate");
    assert(systemMessages(gm.read()) == [ChatColor.sky ~ "Gameobject closed.|r"] && go.values.get!GAMEOBJECT_STATE == 0);
    gm.say(".gobject activate");
    assert(systemMessages(gm.read()) == [ChatColor.sky ~ "Gameobject opened.|r"] && go.values.get!GAMEOBJECT_STATE == 1);
}

/// `.npc spawn` and `.npc delete`, `.gobject spawn` (saved) and `.gobject delete`: in the world and the database.
unittest
{
    import std.algorithm.searching : canFind, startsWith;
    import std.format : format;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.gm.commands : ChatColor, colored;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.gameobject : GameObjectTemplate, GameObjectType;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto gm = loggedIn(context, db, 7, "Varian", Position(-8930, -120, 83.53f), AccountLevel.administrator);
    gm.read();
    auto map = context.map(0);

    gm.say(".npc spawn 6774");
    assert(systemMessages(gm.read())[0].startsWith(ChatColor.sky ~ "Spawned a creature `"));
    assert(db.creatureSpawnRows.length == 1);
    const row = db.creatureSpawnRows.values[0];
    auto spawned = cast(Creature) map.findObject(makeGuidFor(row.entry, row.guid));
    assert(spawned !is null && spawned.template_.entry == 6774);
    gm.write(Opcode.CMSG_SET_SELECTION, ClientGuid(spawned.guid));
    import dmangos.world.cluster.fencing : FencedDatabase;

    context.database = new FencedDatabase(db, () => false);
    gm.say(".npc delete");
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ "Could not delete the creature.|r"]);
    assert(map.findObject(spawned.guid) is spawned && db.creatureSpawnRows.length == 1);
    context.database = db;
    gm.say(".npc delete");
    assert(systemMessages(gm.read()) == [ChatColor.sky ~ "Deleted creature ID " ~ format!"%s"(row.guid) ~ "|r"]);
    assert(map.findObject(spawned.guid) is null && db.creatureSpawnRows.length == 0);

    GameObjectTemplate chair = {entry: 9010, type: GameObjectType.chair, displayId: 1, name: "Chair"};
    context.worldData.gameObjectTemplates[9010] = chair;
    gm.say(".gobject spawn 9010 1");
    assert(systemMessages(gm.read()) == [ChatColor.green ~ "Spawning GameObject By Entry '9010'|r"]);
    assert(db.gameObjectSpawnRows.length == 1);
    gm.say(".gobject select");
    assert(systemMessages(gm.read())[0].canFind("[ Chair ]"));
    gm.say(".gobject scale 2");
    assert(systemMessages(gm.read()) == [ChatColor.sky ~ "Set scale to 2.000|r"]);
    gm.say(".gobject enable");
    assert(systemMessages(gm.read()) == [ChatColor.sky ~ "Gameobject activated.|r"]);
    gm.say(".gobject animprogress 5");
    assert(systemMessages(gm.read()) == [ChatColor.sky ~ "Set ANIMPROGRESS to 5|r"]);
    const chairRow = db.gameObjectSpawnRows.keys[0];
    db.gameObjectSpawnRows[chairRow].respawnSeconds = 100; // a column that a placement edit must leave intact
    gm.say(".gobject rotate x 90");
    assert(db.gameObjectSpawnRows.values[0].rotation[0] > 1.5f, "turned and saved");
    assert(db.gameObjectSpawnRows[chairRow].respawnSeconds == 100);
    gm.say(".gobject rotate q 90");
    assert(systemMessages(gm.read()).canFind(ChatColor.softRed ~ "Choose an axis: x, y, or o.|r"));
    gm.say(".gobject move");
    assert(db.gameObjectSpawnRows.length == 1);
    gm.read();
    context.database = new FencedDatabase(db, () => false);
    gm.say(".gobject delete");
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ "Could not delete the game object.|r"]);
    assert(db.gameObjectSpawnRows.length == 1);
    context.database = db;
    db.deleteGameObjectSpawn(chairRow);
    gm.say(".gobject move");
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ "Could not move the game object.|r"]);
    assert(db.gameObjectSpawnRows.length == 0, "a failed placement edit cannot recreate a deleted spawn");
    gm.say(".gobject delete");
    assert(db.gameObjectSpawnRows.length == 0);

    context.database = new FencedDatabase(db, () => false);
    gm.say(".gobject spawn 9010 1");
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ "Could not spawn the game object.|r"]);
    assert(db.gameObjectSpawnRows.length == 0);
    context.database = db;

    // Two worlds with the same initial spawn data use one database allocator.
    auto left = newCreationContext(db), right = newCreationContext(db);
    const at = Position(-8930, -120, 83.53f);
    foreach (node; [left, right])
    {
        node.worldData.gameObjectTemplates[chair.entry] = chair;
        assert(node.spawnEditor.spawnCreatureAt(node.map(0), 6774, at) !is null);
        assert(node.spawnEditor.spawnGameObjectAt(node.map(0), chair.entry, at, true) !is null);
    }
    assert(db.creatureSpawnRows.length == 2 && db.gameObjectSpawnRows.length == 2);
    auto transient = right.spawnEditor.spawnGameObjectAt(right.map(0), chair.entry, at, false);
    auto changed = cast(imported!"dmangos.world.objects.gameobject".GameObjectSpawn) transient.spawn;
    changed.y += 1;
    transient = right.spawnEditor.respawnGameObjectAs(right.map(0), transient, changed);
    assert(transient.position.y == changed.y && db.gameObjectSpawnRows.length == 2);
    right.spawnEditor.deleteGameObjectSpawn(right.map(0), transient);
    assert(db.gameObjectSpawnRows.length == 2);
}

version (unittest) private ulong makeGuidFor(uint entry, uint spawn)
{
    import dmangos.world.objects : HighGuid, makeGuid;

    return makeGuid(HighGuid.unit, entry, spawn);
}

/// GM possession uses normal client control and releases the native creature without a spell aura.
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.creatures.ai : ReactState;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata : creatureInnkeeper, innkeeperSpawn;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto gm = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.gameMaster);
    auto session = gm.session.character;
    const guid = makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn);
    auto npc = context.map(0).creatureAt(guid);
    const faction = npc.values.get!UNIT_FIELD_FACTIONTEMPLATE;
    npc.ai.react = ReactState.passive;
    gm.write(Opcode.CMSG_SET_SELECTION, ClientGuid(guid));
    gm.say(".npc possess");
    assert(session.pets.activeMover == guid && npc.values.get!UNIT_FIELD_CHARMEDBY == session.state.guid);
    assert(gm.read().opcodesOf.canFind(Opcode.SMSG_CLIENT_CONTROL_UPDATE));
    gm.say(".npc unpossess");
    assert(session.pets.activeMover == 0 && npc.values.get!UNIT_FIELD_CHARMEDBY == 0);
    assert(npc.values.get!UNIT_FIELD_FACTIONTEMPLATE == faction && !npc.ai.inCombat);
    assert(npc.ai.react == ReactState.passive);
}
