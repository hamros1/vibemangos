/**
 * GM movement and combat diagnostics, plus database-backed recall locations.
 *
 * Each command's action is a function here taking first the player who typed it (`gm`); the catalog
 * (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.debugging;

import dmangos.world.gm.call;
import dmangos.world.character : PlayerDirectory;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.data.database : WorldDatabase;

import dmangos.world.character : Character;
import dmangos.world.gm.world : npcWalkTo;

import std.algorithm.searching : canFind, startsWith;
import std.algorithm.sorting : sort;
import std.format : format;
import std.math : cos, sin, sqrt;
import std.uni : sicmp;
import dmangos.bytes : ByteWriter;
import dmangos.world.gm.commands;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.objects.movement : Position;
import dmangos.world.objects : UpdateValues;
import dmangos.world.session.opcodes;
import dmangos.world.session.packets;
import dmangos.world.objects.updatefields;
import dmangos.world.data.worlddata : GameTele;

/// The selected unit, or oneself without a selection.
struct SelectedUnit
{
    Character player;
    Creature creature;

    @property bool found() const
    {
        return player !is null || creature !is null;
    }

    ref UpdateValues values() return
    {
        return player !is null ? player.state.values : creature.values;
    }

    /// Sends the changed fields to whoever sees them.
    void flush(Character by)
    {
        if (player !is null)
            player.flushPlayerChanges();
        else
            by.map.flushObjectChanges(creature);
    }
}

/// The selected unit, oneself without a selection; not found after "Select a player or creature first.".
SelectedUnit selectedUnit(Character gm)
{
    SelectedUnit unit;
    const guid = gm.state.values.get!UNIT_FIELD_TARGET;
    if (guid == 0)
        unit.player = gm;
    else
    {
        unit.player = cast(Character) gm.map.find(guid);
        if (unit.player is null)
            unit.creature = cast(Creature) gm.map.findObject(guid);
    }
    if (!unit.found)
        gm.redSystemMessage("Select a player or creature first.");
    return unit;
}

/// Where the selected player or object stands, oneself without a selection; false after
/// "Select a player or creature first." if the selection is not on the map.
bool selectedPosition(Character gm, out Position at)
{
    const guid = gm.state.values.get!UNIT_FIELD_TARGET;
    at = gm.state.position;
    if (guid == 0)
        return true;
    if (auto other = gm.map.find(guid))
        at = other.state.position;
    else if (auto object = gm.map.findObject(guid))
        at = object.position;
    else
    {
        gm.redSystemMessage("Select a player or creature first.");
        return false;
    }
    return true;
}

/// The map's collision data; null after "Collision is not enabled." without vmaps.
auto vmapTerrain(Character gm)
{
    auto terrain = gm.map.collision;
    if (terrain is null || !terrain.hasVmaps)
    {
        gm.redSystemMessage("Collision is not enabled.");
        return null;
    }
    return terrain;
}

/// The battleground the player is in; null after "Join a battleground first.".
auto joinedBattleground(Character gm)
{
    auto copy = gm.battlefield.current();
    if (copy is null)
        gm.redSystemMessage("Join a battleground first.");
    return copy;
}

// -----------------------------------------------------------------------
// .debug
// -----------------------------------------------------------------------

/// `.debug aimove`: the selected creature walks to a point on this map.
Result handleAiMoveCommand(GmCall gm, float x, float y, float z)
{
    if (!gm.clientData.isValidMapCoord(gm.self.map.id, x, y, z))
        return Result.syntax;
    if (auto creature = gm.self.selectedCreature(true))
        gm.self.npcWalkTo(creature, Position(x, y, z));
    return Result.done;
}

/// `.debug moveinfo`: the selected creature's spawn, movement generator, position and combat state.
Result handleMoveInfoCommand(GmCall gm)
{
    auto creature = gm.self.selectedCreature(true);
    if (creature is null)
        return Result.done;
    const at = creature.position;
    gm.say(format!"Spawn %s, movement %s, position %.3f %.3f %.3f, orientation %.3f, combat %s."
        (creature.spawn.guid, creature.generator.type, at.x, at.y, at.z, at.orientation, creature.ai.inCombat));
    return Result.done;
}

/// `.debug gettptime`: how far the ship the player is aboard is into its circuit.
Result handleGetTransporterTimeCommand(GmCall gm, WorldData worldData)
{
    import dmangos.world.objects : HighGuid, counterOf, highGuidOf;

    const guid = gm.self.state.movement.transportGuid;
    if (highGuidOf(guid) == HighGuid.moTransport)
        foreach (const ref ship; worldData.ships)
            if (ship.entry == counterOf(guid) && ship.period)
            {
                gm.say(format!"%s is %s ms into its %s ms circuit."
                    (ship.name, gm.self.fleet.transportNow() % ship.period, ship.period));
                return Result.done;
            }
    gm.fail("Board a scheduled ship or zeppelin first.");
    return Result.done;
}

/// `.debug position`: the map, copy, coordinates and facing.
Result handleDebugDumpCoordsCommand(GmCall gm)
{
    const at = gm.self.state.position;
    gm.say(format!"Map %s, copy %s, x %.6f, y %.6f, z %.6f, facing %.6f."
        (gm.self.map.id, gm.self.map.instanceId, at.x, at.y, at.z, at.orientation));
    return Result.done;
}

/// `.debug fade`: the player's threat on the selected creature lowered by a percentage.
Result handleFadeCommand(GmCall gm, uint percent)
{
    if (percent > 100)
        return Result.syntax;
    return handleThreatModCommand(gm, -cast(int) percent);
}

/// `.debug threatMod`: the player's threat on the selected creature changed by a signed percentage.
Result handleThreatModCommand(GmCall gm, int percent)
{
    if (percent < -100 || percent > 100)
        return Result.syntax;
    auto creature = gm.self.selectedCreature(true);
    if (creature is null)
        return Result.done;
    const before = creature.ai.threatOf(gm.self.state.guid);
    creature.ai.modifyThreatPercent(gm.self.state.guid, percent);
    const after = creature.ai.threatOf(gm.self.state.guid);
    gm.ok(format!"Your threat on %s was %.2f and is now %.2f."
        (creature.template_.name, before, after));
    gm.log(format!"adjusted own threat on spawn %s by %s percent"(creature.spawn.guid, percent));
    return Result.done;
}

/// `.debug calcThreat`: the threat a spell's damage gives with the player's modifiers.
Result handleCalcThreatCommand(GmCall gm, WorldData worldData, uint damage, uint spellId)
{
    import dmangos.world.spells.modifiers : SpellModOp;

    const spell = worldData.spells.spell(spellId);
    if (spell is null || spell.casting.school >= gm.self.state.damageMods.threat.length)
        return Result.syntax;
    const schoolFactor = gm.self.state.damageMods.threat[spell.casting.school];
    const spellFactor = gm.self.spells.spellMod(SpellModOp.threat, spell, 1.0f);
    gm.say(format!"%s damage gives %.2f threat with your current modifiers (school %.3f, spell %.3f)."
        (damage, damage * schoolFactor * spellFactor, schoolFactor, spellFactor));
    return Result.done;
}

/// `.debug threatList`: the selected creature's threat entries for units on the map.
Result handleThreatListCommand(GmCall gm)
{
    const guid = gm.self.state.values.get!UNIT_FIELD_TARGET;
    auto target = cast(Creature) gm.self.map.findObject(guid);
    if (target is null || target.ai is null)
    {
        gm.fail("Select a creature first.");
        return Result.done;
    }
    string text = format!"threatlist of creature: %s %s\n"(guid & 0xFFFF_FFFF, guid >> 32);
    foreach (who, amount; target.ai.threatList)
        if (amount && gm.self.map.find(who) !is null)
            text ~= format!"guid: %s | threat: %s| threat after mod: %s\n"(who, amount, amount);
    gm.self.sendMultilineMessage(text);
    return Result.done;
}

/// `.debug aggro`: the selected creature's aggro range against the player.
Result handleAggroRangeCommand(GmCall gm)
{
    const guid = gm.self.state.values.get!UNIT_FIELD_TARGET;
    auto creature = guid ? cast(Creature) gm.self.map.findObject(guid) : null;
    if (creature is null || creature.ai is null)
    {
        gm.fail("Select a player or creature first.");
        return Result.done;
    }
    gm.say(format!"Aggrorange is: %s"(creature.ai.aggroRangeFor(gm.self.unit)));
    return Result.done;
}

/// `.debug infront`: 1 if the selection is within the half circle the player faces, else 0.
Result handleDebugInFrontCommand(GmCall gm)
{
    import std.math : atan2, PI;

    Position at;
    if (!gm.self.selectedPosition(at))
        return Result.done;
    const me = gm.self.state.position;
    double angle = atan2(at.y - me.y, at.x - me.x);
    angle = angle >= 0 ? angle : 2 * PI + angle;
    angle -= me.orientation;
    while (angle > PI)
        angle -= 2 * PI;
    while (angle < -PI)
        angle += 2 * PI;
    gm.say(format!"%d"(angle >= -PI / 2 && angle <= PI / 2 ? 1 : 0));
    return Result.done;
}

/// `.debug los`: line of sight to the selection, from the ground, 2 and 5 yards up.
Result handleCollisionTestLineOfSightCommand(GmCall gm)
{
    const guid = gm.self.state.values.get!UNIT_FIELD_TARGET;
    Position at;
    if (auto creature = gm.self.selectedCreature(false))
        at = creature.position;
    else if (auto who = guid ? gm.self.map.find(guid) : null)
        at = who.state.position;
    else
    {
        gm.fail("Invalid target.");
        return Result.done;
    }
    const me = gm.self.state.position;
    string sight(float dz)
    {
        return gm.self.map.lineOfSightBetween(Position(me.x, me.y, me.z + dz), Position(at.x, at.y, at.z + dz))
            ? "in LOS" : "not in LOS";
    }
    gm.say(format!"Result was: %s %s %s."(sight(0), sight(2), sight(5)));
    return Result.done;
}

/// `.debug showreact`: an `SMSG_AI_REACTION` for the selected creature.
Result handleShowReactionCommand(GmCall gm, uint reaction)
{
    auto creature = gm.self.selectedCreature(true);
    if (creature is null)
        return Result.done;
    gm.self.deliver(imported!"dmangos.protocol.combat".aiReaction(creature.guid, reaction));
    gm.say(format!"Sent Reaction of %s to %s"(reaction, cast(uint) creature.guid));
    return Result.done;
}

/// `.debug itempushresult`: an `SMSG_ITEM_PUSH_RESULT` laid out as in 2.4.3.
Result handleSendItemPushResultCommand(GmCall gm, uint itemId, uint count = 0, uint type = 0, uint unk1 = 0, uint unk2 = 0,
    uint unk3 = 0, uint unk4 = 0)
{
    if (itemId == 0)
        return Result.syntax;
    gm.self.deliver(imported!"dmangos.protocol.item".debugItemPushResult(gm.self.state.guid, type, count, unk1, itemId, unk2,
        unk3, unk4));
    return Result.done;
}

/// `.debug face`: the creature's facing, in degrees, changed here only (the clients are not told).
Result handleFaceCommand(GmCall gm, uint degrees = 0)
{
    if (auto creature = gm.self.selectedCreature(true))
        creature.movement.position.orientation = degrees / (360 / 6.28f);
    return Result.done;
}

/// `.debug testindoor`: whether the player stands indoors, by the vmaps.
Result handleCollisionTestIndoorCommand(GmCall gm)
{
    auto terrain = gm.self.vmapTerrain();
    if (terrain is null)
        return Result.done;
    const at = gm.self.state.position;
    const indoors = !terrain.isOutdoors(at.x, at.y, at.z + 2.0f);
    gm.say(format!"Result was: %s."(indoors ? "indoors" : "outside"));
    return Result.done;
}

/// `.debug getheight`: the vmap heights above and at the player, the land's, and whether 5 yards ahead
/// is blocked.
Result handleCollisionGetHeightCommand(GmCall gm)
{
    auto terrain = gm.self.vmapTerrain();
    if (terrain is null)
        return Result.done;
    enum float radius = 5.0f;
    const at = gm.self.state.position;
    const from2 = terrain.vmapHeight(at.x, at.y, at.z + 2.0f);
    const from5 = terrain.vmapHeight(at.x, at.y, at.z + 5.0f);
    const fromFeet = terrain.vmapHeight(at.x, at.y, at.z);
    const land = terrain.height(at.x, at.y);
    // Whether something stands in the way 5 yards ahead (1.5 yards short of the point).
    const blocked = !terrain.isInLineOfSight(at.x, at.y, at.z, at.x + radius * cos(at.orientation),
        at.y + radius * sin(at.orientation), at.z);
    gm.say(format!("Results were: %f(offset2.0f) | %f(offset5.0f) | %f(org) | landheight:%f"
        ~ " | target radius5 FP:%d")(from2, from5, fromFeet, land, blocked ? 1 : 0));
    return Result.done;
}

/// `.debug getpos`: a spell's icon; nothing for an unknown spell.
Result handleGetPosCommand(GmCall gm, WorldData worldData, uint id)
{
    if (const spell = worldData.spells.spell(id))
        gm.info(format!"SpellIcon for %d is %d"(spell.id, spell.casting.spellIconId));
    return Result.done;
}

/// `.debug distance`: the distance to the selection.
Result handleDistanceCommand(GmCall gm)
{
    Position at;
    if (!gm.self.selectedPosition(at))
        return Result.done;
    const me = gm.self.state.position;
    gm.say(format!"Distance is: %g"(sqrt(at.distanceSq(me))));
    return Result.done;
}

/// `.debug setbytes`: an update field of the selected unit set byte by byte.
Result handleSetBytesCommand(GmCall gm, uint index, ubyte b0, ubyte b1, ubyte b2, ubyte b3)
{
    auto unit = gm.self.selectedUnit();
    if (!unit.found)
        return Result.done;
    if (index >= unit.values.length)
        return Result.syntax; // past the object's fields: refused, not written
    unit.values.setSlot(index, b0 | b1 << 8 | b2 << 16 | uint(b3) << 24);
    unit.flush(gm.self);
    gm.ok(format!"Set Field %s bytes to %s %s %s %s"(index, b0, b1, b2, b3));
    return Result.done;
}

/// `.debug getbytes`: an update field of the selected unit, byte by byte.
Result handleGetBytesCommand(GmCall gm, uint slot)
{
    auto unit = gm.self.selectedUnit();
    if (!unit.found)
        return Result.done;
    if (slot >= unit.values.length)
        return Result.syntax;
    const value = unit.values[slot];
    gm.say(format!"bytes for Field %s are %s %s %s %s"(slot, value & 0xFF, value >> 8 & 0xFF,
        value >> 16 & 0xFF, value >> 24));
    return Result.done;
}

/// The four movement tests: an order to the selected player, then "... Test Ran.".
bool movementTest(imported!"dmangos.protocol.movement".MoveOrder order, Character gm, string what,
    bool failWithoutSelection)
{
    auto target = gm.selectedCharacter(true);
    if (target is null)
    {
        gm.redSystemMessage("No character selected.");
        return !failWithoutSelection;
    }
    target.gmActions.sendMovementOrder(order);
    gm.greenSystemMessage(what ~ " Test Ran.");
    return true;
}

/// `.debug unroot`.
Result handleDebugUnrootCommand(GmCall gm)
{
    return (movementTest(imported!"dmangos.protocol.movement".MoveOrder.unroot, gm.self, "UnRoot", true)) ? Result.done : Result.syntax;
}

/// `.debug root`.
Result handleDebugRootCommand(GmCall gm)
{
    return (movementTest(imported!"dmangos.protocol.movement".MoveOrder.root, gm.self, "Root", false)) ? Result.done : Result.syntax;
}

/// `.debug landwalk`.
Result handleDebugLandWalkCommand(GmCall gm)
{
    return (movementTest(imported!"dmangos.protocol.movement".MoveOrder.landWalk, gm.self, "Land Walk", true)) ? Result.done : Result.syntax;
}

/// `.debug waterwalk`.
Result handleDebugWaterWalkCommand(GmCall gm)
{
    return (movementTest(imported!"dmangos.protocol.movement".MoveOrder.waterWalk, gm.self, "Water Walk", true)) ? Result.done : Result.syntax;
}

/// `.debug knockback`: the player knocked back the way it faces (5 by default, or for 0).
Result handleKnockBackCommand(GmCall gm, float speed = 5)
{
    const strength = speed == 0 ? 5 : speed;
    const facing = gm.self.state.position.orientation;
    // The packet: cos, sin, the speed, and two thirds of it upwards.
    gm.self.send(ServerKnockBack(gm.self.state.guid, gm.self.moveOrders.counter++, cos(facing), sin(facing), strength, -strength * 0.66f)); // (upwards: negative)
    gm.self.movement.resetMovementCheck();
    return Result.done;
}

/// `.debug setbit`: one bit of an update field of the selected unit flipped.
Result handleModifyBitCommand(GmCall gm, ushort field, uint bit)
{
    auto unit = gm.self.selectedUnit();
    if (!unit.found)
        return Result.done;
    if (field < 1 || field >= PLAYER_END || field >= unit.values.length || bit < 1 || bit > 32)
    {
        gm.fail("Incorrect values.");
        return Result.done;
    }
    const mask = 1u << (bit - 1);
    const value = unit.values[field];
    unit.values.setSlot(field, value ^ mask);
    unit.flush(gm.self);
    gm.ok(value & mask ? format!"Removed bit %d in field %d."(bit, field)
        : format!"Set bit %d in field %d."(bit, field));
    return Result.done;
}

/// `.debug setvalue`: an update field of the selected unit set.
Result handleModifyValueCommand(GmCall gm, ushort field, uint value)
{
    auto unit = gm.self.selectedUnit();
    if (!unit.found)
        return Result.done;
    if (field < 1 || field >= PLAYER_END || field >= unit.values.length)
    {
        gm.fail("Choose a valid update field.");
        return Result.done;
    }
    const oldValue = unit.values[field];
    unit.values.setSlot(field, value);
    unit.flush(gm.self);
    gm.ok(format!"Set Field %d from %d to %d."(field, oldValue, value));
    return Result.done;
}

/// `.debug getUint32Value`: an update field of the selected player or creature (not oneself by default).
Result handleGetUint32ValueCommand(GmCall gm, uint index)
{
    const guid = gm.self.state.values.get!UNIT_FIELD_TARGET;
    SelectedUnit unit;
    unit.player = cast(Character) gm.self.map.find(guid);
    if (unit.player is null)
        unit.creature = cast(Creature) gm.self.map.findObject(guid);
    if (!unit.found)
    {
        gm.fail("You need to select a creature or character.");
        return Result.done;
    }
    const end = unit.player !is null ? PLAYER_END : UNIT_END;
    if (index >= end)
    {
        gm.fail(format!"index must be less than %s."(end));
        return Result.done;
    }
    gm.info(format!"Value at index %s: %s."(index, unit.values[index]));
    return Result.done;
}

// -----------------------------------------------------------------------
// .recall, on game_tele
// -----------------------------------------------------------------------

/// The recall locations, in name order.
GameTele[] recallLocations(Character gm)
{
    auto places = gm.env.worldData.teleports.dup;
    places.sort!((a, b) => a.name < b.name);
    return places;
}

/// The first `length` letters of the two are the same, in any case.
bool sameStart(string text, string name, size_t length)
{
    const a = text.length < length ? text : text[0 .. length];
    const b = name.length < length ? name : name[0 .. length];
    return sicmp(a, b) == 0;
}

/// `.recall list`: the locations' names, five to a line.
Result handleRecallListCommand(GmCall gm)
{
    const places = gm.self.recallLocations();
    if (places.length == 0)
        return Result.syntax;
    string text = colored(ChatColor.green, "Recall locations") ~ ":\n\n";
    foreach (i, const ref place; places)
    {
        text ~= colored(ChatColor.sky, place.name) ~ ", ";
        if (i % 5 == 4)
            text ~= "\n";
    }
    gm.self.sendMultilineMessage(text);
    return Result.done;
}

/// `.recall go`: to the first location (in name order) whose name starts with the one given.
Result handleRecallGoCommand(GmCall gm, Rest name)
{
    foreach (const ref place; gm.self.recallLocations())
        if (sameStart(name, place.name, name.length))
        {
            gm.self.travel.commandTeleport(place.map, Position(place.x, place.y, place.z, 0));
            return Result.done;
        }
    return Result.syntax;
}

/// `.recall add`: the player's position saved under a name.
Result handleRecallAddCommand(GmCall gm, WorldData worldData, WorldDatabase database, Rest name)
{
    if (worldData.teleports.canFind!(place => name.startsWith(place.name)))
    {
        gm.fail("Name in use, please use another name for your location.");
        return Result.done;
    }
    const at = gm.self.state.position;
    const place = GameTele(at.x, at.y, at.z, 0, gm.self.state.mapId, name);
    database.addTeleport(place);
    worldData.teleports ~= place;
    gm.ok(format!"Added location to DB with MapID: %d, X: %f, Y: %f, Z: %f"(gm.self.state.mapId, at.x,
        at.y, at.z));
    gm.log(format!"used recall add, added \"%s\" location to database."(name));
    return Result.done;
}

/// `.recall delete`: the first location whose whole name begins the name given.
Result handleRecallDelCommand(GmCall gm, WorldData worldData, WorldDatabase database, Rest name)
{
    import std.algorithm.mutation : remove;

    foreach (const ref place; gm.self.recallLocations())
        if (sameStart(name, place.name, place.name.length))
        {
            const placeName = place.name;
            if (!database.deleteTeleport(placeName))
                return Result.syntax;
            worldData.teleports = worldData.teleports.remove!(t => t.name == placeName);
            gm.ok("Recall location removed.");
            gm.log(format!"used recall delete, removed \"%s\" location from database."(name));
            return Result.done;
        }
    return Result.syntax;
}

/// `.recall portplayer`: an online player sent to a location.
Result handleRecallPortPlayerCommand(GmCall gm, PlayerDirectory players, string name, string location)
{
    auto found = players.onlinePlayer(name);
    if (found is null)
        return Result.syntax;
    auto target = gm.self.grouping.sessionOf(found);
    // A location matches when its name starts with the name given (in any case): the name's
    // length counts, not the whole command line's, which would match only names that long.
    foreach (const ref place; gm.self.recallLocations())
        if (sameStart(location, place.name, location.length))
        {
            gm.log(format!"ported %s to %s ( map: %u, x: %f, y: %f, z: %f )"(target.state.name, place.name,
                place.map, place.x, place.y, place.z));
            target.travel.commandTeleport(place.map, Position(place.x, place.y, place.z, 0));
            return Result.done;
        }
    return Result.syntax;
}

// -----------------------------------------------------------------------
// Battleground commands
// -----------------------------------------------------------------------

/// Starts every queued battleground: a copy for whoever waits, however few.
Result handleInitializeAllQueuedBattlegroundsCommand(GmCall gm)
{
    import dmangos.world.instances.bgqueue : BattlegroundInstance, BattlegroundQueueHost;

    gm.say("Starting queued battlegrounds.");
    gm.self.services.call!(BattlegroundQueueHost.forceStart)(BattlegroundInstance(0));
    gm.ok("...done");
    return Result.done;
}

/// The player leaves their own slot in the current battleground.
Result handleBattlegroundExitCommand(GmCall gm)
{
    if (gm.self.joinedBattleground() !is null)
        gm.self.battlefield.leave(true);
    return Result.done;
}

/// `.bg pause`: the current match paused or resumed (toggled without an argument).
Result handlePauseBGCommand(GmCall gm, Nullable!OnOff state)
{
    auto copy = gm.self.joinedBattleground();
    if (copy is null)
        return Result.done;
    const pause = state.isNull ? !copy.paused : state.get == OnOff.on;
    if (!copy.setPaused(pause))
    {
        gm.fail("Only an active match or its countdown can be paused.");
        return Result.done;
    }
    gm.self.battlegrounds.flushCheckpoints();
    gm.log(format!"set battleground %s paused=%s"(copy.instance, pause));
    gm.ok(pause ? "Battleground paused." : "Battleground resumed.");
    return Result.done;
}

/// `.bg start`: the current battleground started now.
Result handleStartBGCommand(GmCall gm)
{
    if (auto copy = gm.self.joinedBattleground())
        copy.start();
    return Result.done;
}

/// `.bg status`: the current match's type, copy and status.
Result handleBattlegroundInfoCommand(GmCall gm)
{
    import std.conv : to;

    if (auto copy = gm.self.joinedBattleground())
        gm.say(format!"%s · Copy %s · %s"(copy.type, copy.instance,
            copy.paused ? "Paused" : copy.status.to!string));
    return Result.done;
}

/// `.bg battleground`: the current match, and where to find the other commands.
Result handleBattlegroundCommand(GmCall gm)
{
    handleBattlegroundInfoCommand(gm);
    gm.say("Use .bg to see battleground commands.");
    return Result.done;
}

/// `.bg queue`: the battlegroup's queued players and matches, as the queue host counts them.
Result handleGetBattlegroundQueueCommand(GmCall gm)
{
    import dmangos.world.instances.bgqueue : BattlegroundPlayer, BattlegroundQueueHost, BattlegroundQueueStats;

    gm.self.services.call!(BattlegroundQueueHost.stats)(BattlegroundPlayer(gm.self.state.guid, gm.self.env.node),
        (BattlegroundQueueStats report) {
            if (gm.self.state !is null)
                gm.say(format!"%s queued or invited across all brackets, %s active matches."
                    (report.queuedPlayers, report.activeMatches));
        });
    return Result.done;
}

/// `.bg setbfstatus start`: as `.bg start`.
Result handleSetBattlefieldStatusCommand(GmCall gm, string action)
{
    if (action != "start")
        return Result.syntax;
    return handleStartBGCommand(gm);
}

/// `.bg score`: a team's score in Warsong Gulch or Arathi Basin, short of a win.
Result handleSetBGScoreCommand(GmCall gm, string teamName, uint score)
{
    import dmangos.world.instances.arathi : resourceStates, maxResources;
    import dmangos.world.instances.bgqueue : BattlegroundStatus, BattlegroundType;
    import dmangos.world.instances.warsong : captureStates, maxCaptures;

    if (teamName != "alliance" && teamName != "horde")
        return Result.syntax;
    const team = teamName == "alliance" ? 0 : 1;
    auto copy = gm.self.battlefield.current();
    if (copy is null || copy.status != BattlegroundStatus.inProgress)
    {
        gm.fail("Join a match in progress first.");
        return Result.done;
    }
    if (copy.type == BattlegroundType.warsongGulch && score < maxCaptures)
        copy.setWorldState(captureStates[team], score);
    else if (copy.type == BattlegroundType.arathiBasin && score < maxResources)
        copy.setWorldState(resourceStates[team], score);
    else
        gm.fail("Set a below-win score in Warsong Gulch or Arathi Basin.");
    return Result.done;
}

/// `.bg worldstate`: a world state of the current battleground set.
Result handleSetWorldStateCommand(GmCall gm, uint id, uint value)
{
    if (auto copy = gm.self.joinedBattleground())
        copy.setWorldState(id, value);
    return Result.done;
}

/// `.bg setworldstates`: as `.bg worldstate`.
Result handleSetWorldStatesCommand(GmCall gm, uint id, uint value)
{
    return handleSetWorldStateCommand(gm, id, value);
}

/// `.bg sound`: a sound played to the current battleground.
Result handlePlaySoundCommand(GmCall gm, uint sound)
{
    if (auto copy = gm.self.joinedBattleground())
        copy.playSound(sound);
    return Result.done;
}


/// `.debug threatList`, `.debug aggrorange`, `.debug infront` and `.debug testlos` at a creature.
unittest
{
    import std.format : format;
    import std.math : abs;
    import std.algorithm.searching : canFind, startsWith;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.social.chatstyle : ChatColor;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto gm = loggedIn(context, db, 7, "Varian", Position(-8949.95f, -132.49f, 83.53f, 0), AccountLevel.administrator);
    gm.read();
    auto keeper = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    gm.say(".debug threatList");
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ "Select a creature first.|r"]);
    gm.write(Opcode.CMSG_SET_SELECTION, ClientGuid(keeper.guid));
    gm.say(".debug threatList");
    assert(systemMessages(gm.read())[0].startsWith("threatlist of creature: "));
    gm.say(".debug aggrorange");
    assert(systemMessages(gm.read())[0].startsWith("Aggrorange is: "));
    gm.say(".debug infront");
    const front = systemMessages(gm.read());
    assert(front == ["0"] || front == ["1"]);
    gm.say(".debug testlos");
    assert(systemMessages(gm.read()) == ["Result was: in LOS in LOS in LOS."], "no terrain in the test: all in sight");
    gm.say(".debug testindoor");
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ "Collision is not enabled.|r"]);
    gm.say(".debug getheight");
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ "Collision is not enabled.|r"]);
    gm.say(".debug showreact 2");
    {
        const sent = gm.read();
        assert(opcodesOf(sent).canFind(Opcode.SMSG_AI_REACTION));
        assert(systemMessages(sent) == [format!"Sent Reaction of 2 to %s"(cast(uint) keeper.guid)]);
    }
    gm.say(".debug face 90");
    gm.read();
    assert(abs(keeper.position.orientation - 90 / (360 / 6.28f)) < 0.001f);
    gm.say(".debug itempushresult 25 1");
    assert(opcodesOf(gm.read()).canFind(Opcode.SMSG_ITEM_PUSH_RESULT));
    gm.say(".debug getpos 999999");
    assert(systemMessages(gm.read()).length == 0, "no such spell: nothing");
}
