/**
 * Staff tools for creature content and transport schedules.
 *
 * Each command's action is a function here taking first the player who typed it (`gm`); the catalog
 * (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.content;

import dmangos.world.gm.call;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.data.database : WorldDatabase;

import dmangos.world.character : Character;

import std.format : format;
import std.math : isFinite, PI;
import dmangos.mysql : DatabaseException;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.creatures.linking : CreatureLink, LinkFlag;
import dmangos.world.objects : HighGuid, highGuidOf, counterOf, temporaryCounterStart;
import dmangos.world.data.worlddata : SpellListEntry;


/// The selected creature if it is a saved spawn; null after a message otherwise.
Creature selectedSavedSpawn(Character gm)
{
    auto creature = gm.selectedCreature(true);
    if (creature !is null && (!creature.spawnId || creature.spawnId >= temporaryCounterStart
        || creature.petOwner))
    {
        gm.redSystemMessage("Select a saved creature spawn.");
        return null;
    }
    return creature;
}

/// `.npc link-info`: the selected spawn's formation, leader and followers.
Result handleNpcLinkInfoCommand(GmCall gm, WorldData worldData)
{
    auto creature = gm.self.selectedSavedSpawn();
    if (creature is null)
        return Result.done;
    const guid = creature.spawnId;
    const link = worldData.creatureLinks.linkOf(guid, creature.template_.entry, gm.self.map.id);
    gm.ok(format!"Spawn %s · %s"(guid, creature.template_.name));
    if (const slot = guid in worldData.formationSlots)
        gm.say(format!"Classic-DB formation %s, slot %s."((*slot)[0], (*slot)[1]));
    if (link !is null)
    {
        gm.say(link.masterGuid ? format!"Leader spawn %s · Flags %#x"(link.masterGuid, link.flags)
            : format!"Leader entry %s · Flags %#x"(link.masterEntry, link.flags));
        if (link.hasOffset)
            gm.say(format!"Formation offset %.1f yd at %.0f°."(link.distance, link.angle * 180 / PI));
    }
    if (auto followers = guid in worldData.creatureLinks.slavesOfGuid)
        gm.say(format!"Linked followers: %s"(*followers));
    else if (link is null)
        gm.say("This spawn has no active spawn links.");
    return Result.done;
}

/// `.npc link`: the selected spawn linked to a leader spawn (0 clears the link).
Result handleNpcSpawnLinkCommand(GmCall gm, uint leader, uint flags = LinkFlag.aggroOnAggro)
{
    import std.traits : EnumMembers;

    enum supported = () {
        uint mask;
        static foreach (flag; EnumMembers!LinkFlag)
            mask |= flag;
        return mask;
    }();
    if (flags & ~supported)
        return Result.syntax;
    auto follower = gm.self.selectedSavedSpawn();
    return (follower is null || gm.self.saveNpcLink(follower, CreatureLink(leader, 0, leader ? flags : 0))) ? Result.done : Result.syntax;
}

/// `.npc formation-leader`: the selected spawn chosen as the leader for `.npc formation-add`.
Result handleFormationLeaderCommand(GmCall gm)
{
    auto leader = gm.self.selectedSavedSpawn();
    if (leader is null)
        return Result.done;
    gm.self.gmState.formationLeader = leader.spawnId;
    gm.ok(format!"Leader set to spawn %s. Select a follower and use .npc formation-add."
        (gm.self.gmState.formationLeader));
    return Result.done;
}

/// `.npc formation-add`: the selected spawn follows the chosen leader at a distance and angle.
Result handleFormationAddCommand(GmCall gm, float distance = 3, float degrees = 180)
{
    if (!distance.isFinite || distance < 0 || !degrees.isFinite)
        return Result.syntax;
    if (!gm.self.gmState.formationLeader)
    {
        gm.fail("Select the leader and run .npc formation-leader first.");
        return Result.done;
    }
    auto follower = gm.self.selectedSavedSpawn();
    return (follower is null || gm.self.saveNpcLink(follower, CreatureLink(gm.self.gmState.formationLeader, 0, LinkFlag.follow, 0,
        true, distance, cast(float)(degrees % 360 * PI / 180)))) ? Result.done : Result.syntax;
}

/// `.npc formation-remove`: the selected spawn's link cleared.
Result handleFormationClearCommand(GmCall gm)
{
    auto follower = gm.self.selectedSavedSpawn();
    return (follower is null || gm.self.saveNpcLink(follower, CreatureLink.init)) ? Result.done : Result.syntax;
}

/// The follower's link saved to the world database, for the workers to load on restart.
bool saveNpcLink(Character gm, Creature follower, CreatureLink link)
{
    if (follower.spawnId in gm.env.worldData.formationSlots)
    {
        gm.redSystemMessage(
            "This spawn belongs to a Classic-DB formation. Edit its spawn group in the world database.");
        return true;
    }
    try
    {
        if (!gm.env.canWrite() || !gm.env.worldDatabase.saveGmSpawnLink(follower.spawnId, link))
        {
            gm.redSystemMessage(
                "The link could not be saved. Use different saved spawns on the same map and avoid loops.");
            return true;
        }
        gm.gmLog(format!"set leader %s and link flags %#x for spawn %s"(link.masterGuid, link.flags,
            follower.spawnId));
        gm.greenSystemMessage(link.masterGuid ? "Spawn link saved. World workers load it on restart."
            : "Spawn link cleared. World workers apply the change on restart.");
    }
    catch (DatabaseException)
        gm.redSystemMessage("The world database could not save the link. Check the GM content migration.");
    return true;
}

/// `.npc ai-spell`: a spell added to the shared combat spell list of the selected creature's template.
Result handleNpcAddAgentCommand(GmCall gm, WorldData worldData, WorldDatabase database, uint spell, string target, uint repeatMs)
{
    const targetId = target == "self" ? 2 : target == "victim" ? 1 : 0;
    if (!targetId || !repeatMs || repeatMs >= int.max)
        return Result.syntax;
    if (worldData.spells.spell(spell) is null)
    {
        gm.fail(format!"Unknown spell ID %s."(spell));
        return Result.done;
    }
    auto creature = gm.self.selectedCreature(true);
    if (creature is null)
        return Result.done;
    const list = creature.template_.spellList;
    if (!worldData.creatureSpellLists.get(list, null).length)
    {
        gm.fail("Select a creature with a combat spell list.");
        return Result.done;
    }
    try
    {
        if (!gm.canWrite || !database.addGmNpcSpell(list, spell, targetId, repeatMs))
        {
            gm.fail("This spell could not be added. Check whether the list already contains it.");
            return Result.done;
        }
        gm.log(format!"added spell %s to creature spell list %s"(spell, list));
        gm.ok(format!"Spell %s added to shared list %s. World workers load it on restart."
            (spell, list));
    }
    catch (DatabaseException)
        gm.fail("The world database could not edit the spell list.");
    return Result.done;
}

/// `.debug ai-test`: a test of the selected creature's combat spells, one at a time.
Result handleAiTestBeginCommand(GmCall gm, WorldData worldData)
{
    gm.self.gmState.testingCreature = 0;
    gm.self.gmState.testSpells = null;
    gm.self.gmState.nextTestSpell = 0;
    auto creature = gm.self.selectedCreature(true);
    if (creature is null)
        return Result.done;
    const list = creature.template_.spellList;
    gm.self.gmState.testSpells = worldData.creatureSpellLists.get(list, null).dup;
    if (!gm.self.gmState.testSpells.length)
    {
        gm.fail("This creature has no combat spell list.");
        return Result.done;
    }
    gm.self.gmState.testingCreature = creature.guid;
    gm.ok(format!"%s · %s queued spells"(creature.template_.name, gm.self.gmState.testSpells.length));
    gm.self.showAiTestStep();
    return Result.done;
}

/// `.debug ai-next`: the creature casts the next test spell, by its own targeting rule.
Result handleAiTestNextCommand(GmCall gm)
{
    auto creature = cast(Creature) gm.self.map.findObject(gm.self.gmState.testingCreature);
    if (creature is null || !creature.alive || gm.self.gmState.nextTestSpell >= gm.self.gmState.testSpells.length)
    {
        gm.fail("Select a living creature and start a test with .debug ai-test.");
        return Result.done;
    }
    const row = gm.self.gmState.testSpells[gm.self.gmState.nextTestSpell];
    if (!creature.ai.testCombatSpell(gm.self.map, row))
    {
        gm.fail(format!"Spell %s did not start. Check its target, range, and casting state."(row.spell));
        return Result.done;
    }
    gm.ok(format!"%s started spell %s."(creature.template_.name, row.spell));
    ++gm.self.gmState.nextTestSpell;
    gm.self.showAiTestStep();
    return Result.done;
}

/// `.debug ai-skip`: the next test spell passed over.
Result handleAiTestSkipCommand(GmCall gm)
{
    if (gm.self.gmState.nextTestSpell < gm.self.gmState.testSpells.length)
        ++gm.self.gmState.nextTestSpell;
    gm.self.showAiTestStep();
    return Result.done;
}

/// The spell the test tries next, or that none remain.
void showAiTestStep(Character gm)
{
    if (gm.gmState.nextTestSpell < gm.gmState.testSpells.length)
        gm.blueSystemMessage(format!"Next: spell %s. Use .debug ai-next or .debug ai-skip."
            (gm.gmState.testSpells[gm.gmState.nextTestSpell].spell));
    else
        gm.systemMessage("No test spells remain.");
}

/// `.pet create`: a persistent pet of a creature entry for the selected hunter.
Result handleCreatePetCommand(GmCall gm, uint entry)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    if (!target.pets.createStaffPet(entry))
    {
        gm.fail("Choose a tameable creature entry and a living hunter with no callable pet.");
        return Result.done;
    }
    gm.log(format!"created hunter pet %s for %s"(entry, target.state.name));
    gm.ok(format!"Pet %s created for %s."(entry, target.state.name));
    return Result.done;
}

/// `.pet helper`: a temporary guardian that follows the GM.
Result handleSummonHelperCommand(GmCall gm, WorldData worldData, uint entry, uint seconds = 60)
{
    if (entry !in worldData.creatureTemplates || !gm.self.guardians.summonStaffHelper(entry, seconds))
    {
        gm.fail("Use a valid creature entry and a positive duration in seconds while alive.");
        return Result.done;
    }
    gm.log(format!"summoned helper %s for %s seconds"(entry, seconds));
    gm.ok(format!"Helper %s summoned for %s seconds."(entry, seconds));
    return Result.done;
}

/// `.admin audit-names`: offline characters whose names the rules refuse, listed (the first ten) or marked
/// for rename at their next login.
Result handleAuditNamesCommand(GmCall gm, WorldDatabase database, string action = "preview")
{
    import dmangos.world.core.names : checkPlayerName, CharNameResult;

    if (action != "preview" && action != "apply")
        return Result.syntax;
    const config = gm.self.env.settings;
    uint candidates, marked;
    try
    {
        foreach (const ref record; database.gmNamesToReview())
        {
            if (checkPlayerName(record.name, config.minPlayerName, config.strictPlayerNames, config.realmZone)
                == CharNameResult.CHAR_NAME_SUCCESS)
                continue;
            ++candidates;
            if (action == "preview" && candidates <= 10)
                gm.info(format!"%s · Character %s"(record.name, record.guid));
            if (action == "apply" && gm.canWrite
                && database.gmMarkNameForChange(record.guid, record.name))
                ++marked;
        }
        if (action == "apply")
        {
            gm.log(format!"marked %s invalid names for rename"(marked));
            gm.ok(format!"Marked %s of %s invalid offline names for rename."(marked, candidates));
        }
        else
            gm.say(format!"%s invalid offline names. Use .admin audit-names apply to mark them."
                (candidates));
    }
    catch (DatabaseException)
        gm.fail(format!"Name review stopped after marking %s characters."(marked));
    return Result.done;
}

/// `.debug database`: a saved creature or game object spawn's placement, read from the world database.
Result handleDatabaseCheckCommand(GmCall gm, WorldDatabase database, string kind, uint id)
{
    if (kind != "npc" && kind != "object")
        return Result.syntax;
    try
    {
        if (kind == "npc")
            gm.self.showSavedSpawn(database.savedCreatureSpawn(id), id, "creature", "Creature");
        else
            gm.self.showSavedSpawn(database.savedGameObjectSpawn(id), id, "game object", "Object");
    }
    catch (DatabaseException)
        gm.fail("The world database could not read the placement.");
    return Result.done;
}

/// `.debug database`'s line for one saved spawn, or that there is none.
void showSavedSpawn(Record)(Character gm, const Record record, uint id, string kind, string label)
{
    if (record.isNull)
        return gm.redSystemMessage(format!"No saved %s has that spawn ID."(kind));
    const spawn = record.get;
    gm.blueSystemMessage(format!"Spawn %s · %s %s · Map %s · %.3f, %.3f, %.3f"
        (id, label, spawn.entry, spawn.map, spawn.x, spawn.y, spawn.z));
}

/// `.debug packet notification`: a test notification to the GM's own client.
Result handlePacketCheckCommand(GmCall gm, string kind)
{

    if (kind != "notification")
        return Result.syntax;
    gm.self.deliver(imported!"dmangos.protocol.worldstate".notification("Client notification test."));
    return Result.done;
}

/// `.transport-period`: the circuit time of the ship aboard saved, for the workers to load on restart.
Result handleTransportPeriodCommand(GmCall gm, WorldData worldData, WorldDatabase database, uint milliseconds)
{
    const guid = gm.self.state.movement.transportGuid;
    if (highGuidOf(guid) == HighGuid.moTransport)
        foreach (const ref ship; worldData.ships)
            if (ship.entry == counterOf(guid))
            {
                if (!milliseconds || milliseconds < ship.minimumPeriod)
                {
                    gm.fail(format!"%s needs a circuit of at least %s ms."
                        (ship.name, ship.minimumPeriod));
                    return Result.done;
                }
                try
                {
                    if (!gm.canWrite || !database.setGmTransportPeriod(ship.entry, milliseconds))
                    {
                        gm.fail("The transport schedule could not be saved.");
                        return Result.done;
                    }
                    gm.log(format!"set transport %s period to %s ms"(ship.entry, milliseconds));
                    gm.ok(format!"%s: %s ms saved. World workers load it on restart."
                        (ship.name, milliseconds));
                }
                catch (DatabaseException)
                    gm.fail("The world database could not save the transport schedule.");
                return Result.done;
            }
    gm.fail("Board a scheduled ship or zeppelin first.");
    return Result.done;
}


/// `.debug script`: the selected creature's script and the dungeon's (docs/SCRIPTING.md): each one's steps due with
/// their seconds, its fields, and the tunable numbers whose keys begin with its name.
Result handleDebugScriptCommand(GmCall gm)
{
    import dmangos.scripting.tunables : currentTunables, declaredTunables;
    import std.algorithm.searching : findSplitBefore, startsWith;

    void show(string what, const(string)[] lines)
    {
        gm.ok(what ~ ": " ~ lines[0]);
        foreach (line; lines[1 .. $])
            gm.say("  " ~ line);
        const name = lines[0].findSplitBefore(" ")[0]; // (the script's name, before its struct's)
        const now = currentTunables();
        foreach (ref f; declaredTunables())
            if (f.key.startsWith(name ~ "."))
                gm.say(format!"  tuned %s = %s"(f.key[name.length + 1 .. $], f.key in now ? now[f.key] : f.defaultValue));
    }

    bool any;
    if (auto creature = gm.self.selectedCreature(false))
    {
        if (const lines = creature.ai.inspectScript())
        {
            show(creature.template_.name, lines);
            any = true;
        }
        else
            gm.say(creature.template_.name ~ " has no script.");
    }
    if (gm.self.map.instanceId)
        if (auto dungeon = gm.self.scripting.instanceScript(gm.self.map.instanceId))
            if (const lines = dungeon.inspect())
            {
                show("dungeon", lines);
                any = true;
            }
    if (!any)
        gm.fail("Select a scripted creature, or stand in a dungeon with a script.");
    return Result.done;
}
