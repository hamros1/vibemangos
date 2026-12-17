/**
 * The quest commands this server's quests support: `.quest status`, `.quest start`,
 * `.quest complete` (`handleQuestFinishCommand`), `.quest remove`, `.quest giver`,
 * `.quest finisher`, `.quest spawn` and `.quest reward`. Quest givers are read from
 * `creature_questrelation`, finishers from `creature_involvedrelation`, the game object ones
 * likewise, and spawns from `creature`.
 *
 * Each command's action is a function here taking first the player who typed it (`gm`); the catalog
 * (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.quest;

import std.typecons : Flag, No, Yes;

import dmangos.world.gm.call;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.data.database : WorldDatabase;

import dmangos.world.character : Character;
import dmangos.world.gm.staff : itemLink;

import std.algorithm.searching : canFind;
import std.format : format;
import dmangos.world.gm.commands;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.creatures.npchandlers : NpcFlag;
import dmangos.world.session.opcodes : Opcode;
import dmangos.world.character.quests : Quest, QuestState, maxQuestLogSize, questXp;
import dmangos.world.objects.updatefields : PLAYER_QUEST_LOG_1_1, UNIT_NPC_FLAGS;
import dmangos.protocol.quest : questComplete, questLogFull;
import dmangos.world.character.quests : questLogField;
import dmangos.world.social.chatstyle : itemLinkZeros;


/// `.quest load`: the quest catalog read again from the world database.
Result handleQuestLoadCommand(GmCall gm, WorldData worldData, WorldDatabase database)
{
    import dmangos.mysql : DatabaseException;

    try
    {
        auto catalog = gm.canWrite ? database.reloadQuestCatalog() : null;
        if (catalog is null)
        {
            gm.fail("The quest catalog could not be reloaded.");
            return Result.done;
        }
        catalog.payForExperience(worldData.questXpTable);
        worldData.quests = catalog;
        gm.log(format!"reloaded %s quest definitions"(catalog.quests.length));
        gm.ok(format!"Reloaded %s quests. Other workers will refresh automatically."
            (catalog.quests.length));
    }
    catch (DatabaseException)
        gm.fail("The world database could not reload the quest catalog.");
    return Result.done;
}

/// The selected player, else the GM itself ("Targeting yourself.").
auto questTarget(GmCall gm)
{
    auto target = gm.selectedPlayer(Yes.showError);
    if (target is null)
    {
        target = gm.self;
        gm.say("Targeting yourself.");
    }
    return target;
}

/// The quest `questId`; null after "Quest ... was not found.".
const(Quest)* knownQuest(GmCall gm, uint questId)
{
    const quest = gm.worldData.quests.quest(questId);
    if (quest is null)
        gm.fail(format!"Quest %s was not found."(questId));
    return quest;
}

/// Whether `character` has finished (been rewarded for) the quest `id`.
bool finished(Character character, uint id)
{
    const status = id in character.state.questStatus;
    return status !is null && status.rewarded;
}

/// Whether the quest `id` is in `character`'s log.
bool onQuest(Character character, uint id)
{
    return character.quests.questSlot(id) < maxQuestLogSize;
}

/// The lowest entry of `relations` that has the quest; 0 if none.
uint lowestEntryWith(const uint[][uint] relations, uint questId)
{
    uint lowest;
    foreach (entry, quests; relations)
        if (quests.canFind(questId) && (!lowest || entry < lowest))
            lowest = entry;
    return lowest;
}

/// `.quest status`: whether the target has finished the quest, is on it, or neither.
Result handleQuestStatusCommand(GmCall gm, uint questId = 0)
{
    if (questId == 0)
        return Result.syntax;
    auto target = gm.questTarget();
    if (gm.knownQuest(questId) is null)
        return Result.done;
    if (finished(target, questId))
        gm.say("Player has already completed that quest.");
    else if (onQuest(target, questId))
        gm.say("Player is currently on that quest.");
    else
        gm.say("Player has not finished that quest.");
    return Result.done;
}

/// `.quest start`: the quest put in the target's log, with its source item.
Result handleQuestStartCommand(GmCall gm, uint questId = 0)
{
    if (questId == 0)
        return Result.syntax;
    auto target = gm.questTarget();
    const quest = gm.knownQuest(questId);
    if (quest is null)
        return Result.done;
    if (finished(target, questId))
        gm.fail("Player has already completed that quest.");
    else if (onQuest(target, questId))
        gm.fail("Player is currently on that quest.");
    else if (target.quests.questSlot(0) >= maxQuestLogSize)
    {
        target.deliver(questLogFull());
        gm.fail("Player's quest log is full.");
    }
    else
    {
        gm.log(format!"started quest %u [%s] for player %s"(quest.id, quest.title, target.state.name));
        target.quests.add(*quest); // its source item with it
        target.flushInventory(Yes.moneyChanged);
        target.flushPlayerChanges();
        gm.ok("Quest has been added to the player's quest log.");
    }
    return Result.done;
}

/// `.quest complete`: the quest finished and rewarded for the target; one in the log also gives its
/// experience, and its giver's reputation if one stands on the map.
Result handleQuestFinishCommand(GmCall gm, WorldData worldData, uint questId = 0)
{
    if (questId == 0)
        return Result.syntax;
    auto target = gm.questTarget();
    const quest = gm.knownQuest(questId);
    if (quest is null)
        return Result.done;
    if (finished(target, questId))
    {
        gm.fail("Player has already completed that quest.");
        return Result.done;
    }
    string feedback = "The quest has now been completed for that player.";
    if (onQuest(target, questId))
    {
        // The quest's giver: a creature (else a game object) that starts it, and one of its entry on the map.
        uint giverId = lowestEntryWith(worldData.quests.creatureStarts, questId);
        if (!giverId)
            giverId = lowestEntryWith(worldData.quests.gameObjectStarts, questId);
        if (giverId == 0)
            gm.fail("Unable to find quest giver creature or object.");
        else if (target.map.creaturesNear(target.state.position, 100_000)
            .canFind!(creature => creature.template_.entry == giverId))
        {
            gm.ok("Found a quest_giver creature.");
            target.reputations.rewardQuestReputation(*quest);
        }
        else
            gm.fail("Unable to find quest_giver object.");
        target.gmFinishQuest(*quest);
        feedback = "Player was on that quest, but has now completed it.";
    }
    gm.log(format!"completed quest %u [%s] for player %s"(questId, quest.title, target.state.name));
    target.markQuestFinished(questId);
    gm.ok(feedback);
    return Result.done;
}

/// `.quest remove`: the quest taken out of the target's log.
Result handleQuestRemoveCommand(GmCall gm, WorldData worldData, uint questId = 0)
{
    if (questId == 0)
        return Result.syntax;
    auto target = gm.questTarget();
    const quest = worldData.quests.quest(questId);
    if (quest is null)
    {
        gm.fail("That quest could not be found.");
        return Result.done;
    }
    if (target.state.questStatus.length == 0)
        gm.fail("Player has no quests to remove.");
    else if (finished(target, questId))
        gm.fail("Player has already completed that quest.");
    else if (onQuest(target, questId))
    {
        target.gmDropQuest(*quest);
        gm.ok("Quest removed from the player’s log.");
    }
    else
        gm.fail("No quest log entry found for that player.");
    gm.log(format!"removed quest %u [%s] from player %s%%"(quest.id, quest.title, target.state.name));
    return Result.done;
}

/// `.quest giver` and `.quest finisher`: the first creature and game object of `starts` (or ends) for the quest.
void questRelation(GmCall gm, uint questId, bool starts)
{
    const word = starts ? "starter" : "finisher";
    const title = starts ? "Starter" : "Finisher";
    const quests = &gm.worldData.quests;
    const creatureId = lowestEntryWith(starts ? quests.creatureStarts : quests.creatureEnds, questId);
    const objectId = lowestEntryWith(starts ? quests.gameObjectStarts : quests.gameObjectEnds, questId);
    gm.self.showQuestRelation("creature", title, word, creatureId, creatureId in gm.worldData.creatureTemplates,
        gm.worldData.creatureSpawns);
    gm.self.showQuestRelation("object", starts ? "starter" : title, word, objectId,
        objectId in gm.worldData.gameObjectTemplates, gm.worldData.gameObjectSpawns);
}

/// `questRelation`'s lines for one kind of giver: its entry, first spawn and name, or that there is none.
void showQuestRelation(Template, Spawns)(Character gm, string kind, string title, string word, uint entry, Template found,
    Spawns spawns)
{
    import std.algorithm.searching : find;

    if (!entry)
        return gm.blueSystemMessage(format!"No %s quest %ss found."(kind, word));
    if (found is null)
        return gm.blueSystemMessage(format!"No %s quest %s info found."(kind, word));
    const spawned = spawns.find!(spawn => spawn.entry == entry);
    const spawn = spawned.length ? format!"%s"(spawned[0].guid) : "N/A";
    gm.blueSystemMessage(format!"Quest %s found: %s id, spawnid, name"(title, kind));
    gm.blueSystemMessage(format!"%s, %s, %s"(entry, spawn, found.name));
}

/// `.quest item`: the items the quest asks for, up to 25.
Result handleQuestItemCommand(GmCall gm, WorldData worldData, uint questId)
{
    // A quest's items are in its own row (`reqItemId`, `reqItemCount`).
    const quest = worldData.quests.quest(questId);
    uint count;
    if (quest !is null)
        foreach (i, item; quest.reqItemId)
        {
            if (item == 0)
                continue;
            if (count == 0)
                gm.ok("Quest items · ID, count, name");
            const proto = item in worldData.items;
            gm.info(format!"%s: %s -> %s"(item, quest.reqItemCount[i],
                proto is null ? "" : proto.details.name));
            if (++count == 25)
            {
                gm.fail("Showing the first 25 matches.");
                break;
            }
        }
    if (count == 0)
        gm.info("No matches found.");
    return Result.done;
}

/// `.quest list`: the quests a creature entry gives (the selected quest giver's without one), or those
/// in the target's log, up to 25.
Result handleQuestListCommand(GmCall gm, WorldData worldData, uint questGiver = 0)
{
    if (questGiver == 0)
    {
        const guid = gm.selection;
        if (guid == 0)
        {
            gm.fail("You must target an npc or specify an id.");
            return Result.done;
        }
        if (auto creature = cast(Creature) gm.map.findObject(guid))
        {
            if (!(creature.values.get!UNIT_NPC_FLAGS & NpcFlag.questGiver))
            {
                gm.fail("Unit is not a valid quest giver.");
                return Result.done;
            }
            const entry = creature.spawn.entry;
            if (entry !in worldData.quests.creatureStarts && entry !in worldData.quests.creatureEnds)
            {
                gm.fail("NPC does not have any quests.");
                return Result.done;
            }
            questGiver = entry;
        }
    }
    gm.ok("Quests · ID, title");
    uint count;
    bool line(uint id)
    {
        const quest = worldData.quests.quest(id);
        if (quest is null)
            return true;
        gm.info(format!"%s: %s"(id, quest.title));
        if (++count == 25)
        {
            gm.fail("Showing the first 25 matches.");
            return false;
        }
        return true;
    }

    if (questGiver == 0)
    {
        auto target = gm.questTarget();
        foreach (slot; 0 .. maxQuestLogSize)
            if (const id = target.state.values[questLogField(slot, 0)])
                if (!line(id))
                    break;
    }
    else
    {
        const starts = questGiver in worldData.quests.creatureStarts;
        if (starts is null)
        {
            gm.info("No quests found for the specified NPC id.");
            return Result.done;
        }
        foreach (id; *starts)
            if (!line(id))
                break;
    }
    if (count == 0)
        gm.info("No matches found.");
    return Result.done;
}

private enum QuestEnd { start, finish } /// The creature gives the quest, or takes it back.
private enum Change { add, remove } /// The relation is added, or removed.

/**
 * `.quest addstart` .. `.quest delfinish`: the selected quest giver's quests, in memory and in
 * `creature_questrelation` / `creature_involvedrelation`. False after its message for a wrong target or quest,
 * or a quest to remove that the creature does not have.
 */
private bool questRelationCommand(GmCall gm, uint questId, QuestEnd end, Change change)
{
    import std.algorithm.mutation : remove;
    import std.algorithm.searching : countUntil;

    const start = end == QuestEnd.start, add = change == Change.add;

    const guid = gm.selection;
    auto creature = guid ? cast(Creature) gm.map.findObject(guid) : null;
    if (creature is null)
    {
        gm.fail("You must target an npc.");
        return false;
    }
    if (!(creature.values.get!UNIT_NPC_FLAGS & NpcFlag.questGiver))
    {
        gm.fail("Unit is not a valid quest giver.");
        return false;
    }
    const quest = gm.worldData.quests.quest(questId);
    if (quest is null)
    {
        gm.fail(add ? "Invalid quest selected, unable to add quest to the specified NPC."
            : "Invalid Quest selected.");
        return false;
    }
    const entry = creature.spawn.entry;
    auto relations = start ? &gm.worldData.quests.creatureStarts : &gm.worldData.quests.creatureEnds;
    auto list = &(*relations).require(entry, null);
    const known = (*list).canFind(questId);
    const which = start ? "starter" : "finisher";
    if (add)
    {
        if (known)
            gm.fail("Quest was already found for the specified NPC.");
        else
        {
            *list ~= questId;
            gm.database.insertQuestRelation(start, entry, questId);
        }
        gm.say(colored(ChatColor.green, format!"Added quest %s to NPC. "(which))
            ~ colored(ChatColor.sky, quest.title));
        gm.log(format!"added %s of quest %u [%s] to NPC %u [%s]"(which, quest.id, quest.title, entry,
            creature.template_.name));
        return true;
    }
    if (!known)
    {
        gm.fail("Quest was NOT found for the specified NPC.");
        return false;
    }
    *list = (*list).remove((*list).countUntil(questId));
    gm.database.deleteQuestRelation(start, entry, questId);
    gm.say(colored(ChatColor.green, "Removed quest from NPC. ") ~ colored(ChatColor.sky, quest.title));
    gm.log(format!"deleted %s of quest %u [%s] to NPC %u [%s]"(which, quest.id, quest.title, entry,
        creature.template_.name));
    return true;
}

/// `.quest addstart`, `.quest addfinish`, `.quest delstart` and `.quest delfinish`.
Result handleQuestAddStartCommand(GmCall gm, uint questId)
{
    gm.questRelationCommand(questId, QuestEnd.start, Change.add);
    return Result.done;
}

/// ditto
Result handleQuestAddFinishCommand(GmCall gm, uint questId)
{
    gm.questRelationCommand(questId, QuestEnd.finish, Change.add);
    return Result.done;
}

/// ditto
Result handleQuestDelStartCommand(GmCall gm, uint questId)
{
    gm.questRelationCommand(questId, QuestEnd.start, Change.remove);
    return Result.done;
}

/// ditto
Result handleQuestDelFinishCommand(GmCall gm, uint questId)
{
    gm.questRelationCommand(questId, QuestEnd.finish, Change.remove);
    return Result.done;
}

/// `.quest addboth`: the quest given and taken back by the selected creature.
Result handleQuestAddBothCommand(GmCall gm, uint questId)
{
    if (gm.questRelationCommand(questId, QuestEnd.start, Change.add))
        gm.questRelationCommand(questId, QuestEnd.finish, Change.add);
    return Result.done;
}

/// `.quest delboth`: the quest neither given nor taken back by the selected creature.
Result handleQuestDelBothCommand(GmCall gm, uint questId)
{
    if (gm.questRelationCommand(questId, QuestEnd.start, Change.remove))
        gm.questRelationCommand(questId, QuestEnd.finish, Change.remove);
    return Result.done;
}

/// `.quest giver`.
Result handleQuestGiverCommand(GmCall gm, uint questId = 0)
{
    if (questId == 0)
        return Result.syntax;
    gm.questRelation(questId, starts: true);
    return Result.done;
}

/// `.quest finisher`.
Result handleQuestFinisherCommand(GmCall gm, uint questId = 0)
{
    if (questId == 0)
        return Result.syntax;
    gm.questRelation(questId, starts: false);
    return Result.done;
}

/// `.quest spawn`: to the first spawn of the quest's lowest-entry starter creature.
Result handleQuestSpawnCommand(GmCall gm, WorldData worldData, uint questId = 0)
{
    import dmangos.world.objects.movement : Position;

    if (questId == 0)
        return Result.syntax;
    const starterId = lowestEntryWith(worldData.quests.creatureStarts, questId);
    if (!starterId)
    {
        gm.info("No quest starters found.");
        return Result.done;
    }
    const starter = starterId in worldData.creatureTemplates;
    if (starter is null)
    {
        gm.info("No quest starter info found.");
        return Result.done;
    }
    foreach (const ref spawn; worldData.creatureSpawns)
        if (spawn.entry == starterId)
        {
            gm.info("Porting to Quest Starter/Giver: id, name");
            gm.info(format!"%s, %s"(starterId, starter.name));
            gm.teleportSelf(spawn.map, Position(spawn.x, spawn.y, spawn.z, 0));
            return Result.done;
        }
    gm.info("No spawn location for quest starter was found.");
    return Result.done;
}

/// `.quest reward`: the quest's item rewards and choices, as links.
Result handleQuestRewardCommand(GmCall gm, uint questId = 0)
{
    if (questId == 0)
        return Result.syntax;
    const quest = gm.knownQuest(questId);
    if (quest is null)
        return Result.done;
    uint count;
    void showRewards(string label, scope const(uint)[] items, scope const(uint)[] quantities)
    {
        foreach (i, entry; items)
            if (entry)
            {
                ++count;
                const quantity = quantities[i] > 1 ? format!"[x%s]"(quantities[i]) : "";
                gm.say(format!"%s (%s): %s%s"(label, entry, gm.itemLink(entry), quantity));
            }
    }
    showRewards("Reward", quest.rewItemId[], quest.rewItemCount[]);
    showRewards("Reward choice", quest.rewChoiceItemId[], quest.rewChoiceItemCount[]);
    if (!count)
        gm.say(format!"Quest %s has no item rewards."(questId));
    return Result.done;
}

/// `.quest complete` on a quest in the log: its experience, `SMSG_QUESTGIVER_QUEST_COMPLETE`, out of the log.
void gmFinishQuest(Character gm, const ref Quest quest)
{
    import dmangos.bytes : ByteWriter;

    const xp = questXp(quest, gm.state.level, gm.env.worldData.questXpTable);
    if (gm.state.level < gm.env.settings.maxPlayerLevel)
        gm.explorer.giveXP(xp);
    gm.deliver(questComplete(quest.id,
        gm.state.level < gm.env.settings.maxPlayerLevel ? xp : 0u, 0u));
    const slot = gm.quests.questSlot(quest.id);
    if (slot < maxQuestLogSize)
        gm.quests.setSlot(slot, 0);
    gm.flushPlayerChanges();
}

/// The quest `id` marked complete and rewarded, and saved.
void markQuestFinished(Character gm, uint id)
{
    auto progress = &gm.quests.statusOf(id);
    progress.status = QuestState.complete;
    progress.rewarded = true;
    progress.changed = true;
    gm.quests.save();
}

/// A quest dropped by a GM: out of the log, with what its giver gave.
void gmDropQuest(Character gm, const ref Quest quest)
{
    const slot = gm.quests.questSlot(quest.id);
    if (slot < maxQuestLogSize)
        gm.quests.setSlot(slot, 0);
    if (quest.srcItemId)
        gm.state.inventory.destroyCount(quest.srcItemId, quest.srcItemCount ? quest.srcItemCount : 1);
    auto progress = &gm.quests.statusOf(quest.id);
    progress.status = QuestState.none;
    progress.changed = true;
    gm.quests.save();
    gm.flushInventory(Yes.moneyChanged);
    gm.flushPlayerChanges();
}


/**
 * `.quest start`, `.quest status`, `.quest complete`, `.quest remove`, `.quest giver` and
 * `.quest reward` on a player, with their exact messages.
 */
unittest
{
    import std.algorithm.searching : canFind, count;
    import std.format : format;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.social.chatstyle : ChatColor, colored;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.character.quests : Quest, QuestState;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    Quest q = {id: 9600, method: 2, maxLevel: 60, title: "Orders", rewOrReqMoney: 100};
    q.reqCreatureOrGoId[0] = 6;
    q.reqCreatureOrGoCount[0] = 3;
    q.specialFlags = 0x20;
    q.rewItemId[0] = itemJerky;
    q.rewItemCount[0] = 5;
    context.worldData.quests.quests[9600] = q;
    context.worldData.quests.creatureStarts[creatureTrainer] ~= 9600;
    auto gm = loggedIn(context, db, 7, "Varian", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.administrator);
    auto anduin = loggedIn(context, db, 8, "Anduin", Position(-8948, -132, 83.53f));
    gm.read();
    anduin.read();
    gm.write(Opcode.CMSG_SET_SELECTION, ClientGuid(anduin.session.state.guid));
    const me = cast(PlayerState) anduin.session.state;

    gm.say(".quest status 9600");
    assert(systemMessages(gm.read()) == ["Player has not finished that quest."], "one status message");
    gm.say(".quest start 9600");
    assert(systemMessages(gm.read()) == [colored(ChatColor.green, "Quest has been added to the player's quest log.")]);
    assert(me.values[PLAYER_QUEST_LOG_1_1] == 9600);
    gm.say(".quest status 9600");
    assert(systemMessages(gm.read()) == ["Player is currently on that quest."]);

    gm.say(".quest list");
    assert(systemMessages(gm.read()).canFind(colored(ChatColor.sky, "9600: Orders")), "the selected player's log");
    gm.say(format!".quest list %s"(creatureTrainer));
    assert(systemMessages(gm.read()).canFind(colored(ChatColor.sky, "9600: Orders")), "the trainer's quests");
    gm.say(".quest list 1");
    assert(systemMessages(gm.read()).canFind(colored(ChatColor.sky, "No quests found for the specified NPC id.")));
    gm.say(".quest item 9600");
    assert(systemMessages(gm.read()).canFind(colored(ChatColor.sky, "No matches found.")));

    // The trainer (a quest giver) takes the quest back too, then gives it no more.
    {
        import dmangos.world.creatures.creature : Creature;
        import dmangos.world.objects : HighGuid, makeGuid;

        auto trainer = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureTrainer, trainerSpawn));
        trainer.values.addFlags!UNIT_NPC_FLAGS(0x02);
        gm.write(Opcode.CMSG_SET_SELECTION, ClientGuid(trainer.guid));
        gm.say(".quest addfinish 9600");
        assert(systemMessages(gm.read()).canFind(colored(ChatColor.green, "Added quest finisher to NPC. ")
            ~ colored(ChatColor.sky, "Orders")));
        assert(context.worldData.quests.creatureEnds[creatureTrainer].canFind(9600)
            && db.questRelationRows == [[0u, creatureTrainer, 9600]]);
        gm.say(".quest addstart 9600");
        assert(systemMessages(gm.read())
            .canFind(colored(ChatColor.softRed, "Quest was already found for the specified NPC.")));
        gm.say(".quest delboth 9600");
        const gone = systemMessages(gm.read());
        assert(gone.count!(m => m.canFind("Removed quest from NPC.")) == 2);
        assert(!context.worldData.quests.creatureStarts[creatureTrainer].canFind(9600) && db.questRelationRows.length == 0);
        gm.say(".quest delstart 9600");
        assert(systemMessages(gm.read()) == [colored(ChatColor.softRed, "Quest was NOT found for the specified NPC.")],
            "its own message, not the usage too");
        context.worldData.quests.creatureStarts[creatureTrainer] ~= 9600;
        gm.write(Opcode.CMSG_SET_SELECTION, ClientGuid(anduin.session.state.guid));
    }
    context.worldData.quests.quests[9600].reqItemId[0] = itemJerky;
    context.worldData.quests.quests[9600].reqItemCount[0] = 2;
    gm.say(".quest item 9600");
    assert(systemMessages(gm.read()).canFind(colored(ChatColor.sky, "117: 2 -> Tough Jerky")));
    context.worldData.quests.quests[9600].reqItemId[0] = 0;

    gm.say(".quest giver 9600");
    const giver = systemMessages(gm.read());
    assert(giver.canFind!(m => m.canFind("Llane Beshere"))
        && giver.canFind(colored(ChatColor.sky, "No object quest starters found.")));
    context.worldData.quests.quests[9600].rewChoiceItemId[0] = itemJerky;
    context.worldData.quests.quests[9600].rewChoiceItemCount[0] = 1;
    gm.say(".quest reward 9600");
    const jerky = "|cff9d9d9d|Hitem:117" ~ itemLinkZeros
        ~ "|h[Tough Jerky]|h|r";
    assert(systemMessages(gm.read()) == ["Reward (117): " ~ jerky ~ "[x5]", "Reward choice (117): " ~ jerky]);

    gm.say(".quest complete 9600");
    const done = systemMessages(gm.read());
    assert(done.canFind(colored(ChatColor.green, "Player was on that quest, but has now completed it.")));
    assert(me.questStatus[9600].rewarded && me.values[PLAYER_QUEST_LOG_1_1] == 0);
    gm.say(".quest remove 9600");
    assert(systemMessages(gm.read())[0].canFind(colored(ChatColor.softRed, "Player has already completed that quest.")),
        "one message");
    gm.say(".quest status 9601");
    assert(systemMessages(gm.read()) == [colored(ChatColor.softRed, "Quest 9601 was not found.")]);
}
