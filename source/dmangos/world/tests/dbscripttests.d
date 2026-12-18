/**
 * The database scripts' tests (`dmangos.world.creatures.dbscripts`): their steps in order, a script moving with
 * its creature to another node, and the commands run on a map.
 */
module dmangos.world.tests.dbscripttests;

version (unittest):

import dmangos.world.creatures.dbscripts;
import std.typecons : Flag, No, Yes;
import dmangos.world.spells.ids;
import dmangos.mysql : MySqlConnection;
import dmangos.world.character : Character;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.data.database : OutdoorQuestUpdate, OutdoorScriptCheckpoint, OutdoorSummonRequest, OutdoorWorldState,
    QuestActorCheckpoint;
import dmangos.world.core.grid : noCell;
import dmangos.world.objects.movement : Position;
import dmangos.world.character.quests : QuestStatus;

unittest
{
    DbScriptStep a = {id: 1, delay: 2000, command: ScriptCommand.talk};
    DbScriptStep b = {id: 1, delay: 0, priority: 1, command: ScriptCommand.emote};
    DbScriptStep c = {id: 1, delay: 0, priority: 0, command: ScriptCommand.standState};
    auto data = new DbScriptData;
    data.add(DbScriptType.relay, a);
    data.add(DbScriptType.relay, b);
    data.add(DbScriptType.relay, c);
    const steps = data.steps(DbScriptType.relay, 1);
    assert(steps.length == 3 && steps[0].command == ScriptCommand.standState && steps[2].command == ScriptCommand.talk,
        "by delay, then priority");
    assert(data.steps(DbScriptType.questEnd, 1).length == 0);
    DbScriptStep respawn = {command: ScriptCommand.respawnGameObject};
    assert(!respawn.creatureBuddy && a.creatureBuddy);
}

/// An outdoor relay resumes its next step after the source's region moves.
unittest
{
    import core.time : MonoTime, msecs;
    import dmangos.cluster.regions : CellRect, Region, RegionState;
    import dmangos.world.creatures.creature : TempSpawnType;
    import dmangos.world.core.grid : cellCoordinate;
    import dmangos.world.creatures.motion : PointMovement;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;
    import dmangos.world.tests.testdata : creatureInnkeeper;
    import dmangos.world.objects.updatefields : UNIT_NPC_FLAGS;

    auto db = newDatabase();
    auto source = newCreationContext(db), destination = newCreationContext(db);
    source.nodeId = 1;
    destination.nodeId = 2;
    auto now = MonoTime.currTime;
    source.clock = destination.clock = () => now;
    enum uint relay = 9901, walk = 9902, arrive = 9903;
    enum uint first = 0x10000000, second = 0x20000000, reached = 0x40000000;
    const at = Position(-8930, -120, 83.53f);
    foreach (owner; [source, destination])
    {
        owner.worldData.dbScripts.add(DbScriptType.relay, DbScriptStep(relay, 0, 0, ScriptCommand.modifyNpcFlags, first, 1));
        owner.worldData.dbScripts.add(DbScriptType.relay, DbScriptStep(relay, 1000, 0, ScriptCommand.modifyNpcFlags, second, 1));
        DbScriptStep move = {id: walk, command: ScriptCommand.moveTo, datalong: arrive, x: at.x + 4, y: at.y, z: at.z};
        owner.worldData.dbScripts.add(DbScriptType.relay, move);
        owner.worldData.dbScripts.add(DbScriptType.relay, DbScriptStep(arrive, 0, 0, ScriptCommand.modifyNpcFlags, reached, 2));
    }
    auto from = source.map(0), to = destination.map(0);
    auto speaker = source.summonCreature(from, creatureInnkeeper, at, TempSpawnType.manual, 0, 0);
    auto other = source.summonCreature(from, creatureInnkeeper, Position(at.x + 500, at.y, at.z),
        TempSpawnType.manual, 0, 0);
    assert(source.startScript(DbScriptType.relay, relay, from, speaker.guid, 0));
    assert(source.startScript(DbScriptType.relay, relay, from, other.guid, 0));
    assert(source.startScript(DbScriptType.relay, walk, from, speaker.guid, 0));
    source.dbScripts.updateScripts(400);
    speaker.tick(from, 400);
    assert(cast(PointMovement) speaker.generator !is null && !speaker.spline.finalized);
    now += 400.msecs;
    assert(speaker.values.get!UNIT_NPC_FLAGS & first);
    speaker.values.removeFlags!UNIT_NPC_FLAGS(first);

    const x = cellCoordinate(at.x), y = cellCoordinate(at.y);
    auto region = Region(7, 0, CellRect(x, y, x + 1, y + 1), 1, 1, RegionState.revoking, 2);
    ubyte[][uint] leaving, unused;
    source.recovery.regionsChanged(null, [region], null, leaving);
    now += 200.msecs;
    region.owner = 2;
    region.state = RegionState.granted;
    region.next = 0;
    destination.recovery.regionsChanged([region], null, [region.id: cast(const(ubyte)[]) leaving[region.id]], unused);
    auto resumed = to.creatureAt(speaker.guid);
    assert(resumed !is null && from.creatureAt(speaker.guid) is null);
    assert(cast(PointMovement) resumed.generator !is null && resumed.spline.timePassed == speaker.spline.timePassed);
    assert(destination.dbScripts.runningScripts == 1 && source.dbScripts.runningScripts == 1,
        "only the run anchored in the departing region moves");

    destination.dbScripts.updateScripts(350);
    assert(!(resumed.values.get!UNIT_NPC_FLAGS & (first | second)));
    destination.dbScripts.updateScripts(100);
    assert((resumed.values.get!UNIT_NPC_FLAGS & (first | second)) == second);
    assert(destination.dbScripts.runningScripts == 0);
    foreach (_; 0 .. 20)
    {
        resumed.tick(to, 250);
        destination.dbScripts.updateScripts(250);
    }
    assert(cast(PointMovement) resumed.generator is null && (resumed.position.x - (at.x + 4)) ^^ 2 < 0.01f);
    assert(resumed.values.get!UNIT_NPC_FLAGS & reached, "the arrival relay runs once at the destination");
    source.dbScripts.updateScripts(600);
    assert((other.values.get!UNIT_NPC_FLAGS & (first | second)) == (first | second));
    assert(source.dbScripts.runningScripts == 0);
}

/**
 * A relay script run by the context: the innkeeper's emote at once, a second on its yell and the
 * player's quest explored; then it stops, as no buddy it needs is near, before its last step.
 */
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.creatures.npcdata : BroadcastText;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes;
    import dmangos.world.character.quests : Quest, QuestState;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint yell = 95101, relay = 500, questId = 9400;
    context.worldData.npcs.broadcastTexts[yell] = BroadcastText("Behold!", "", 0, 1);
    Quest q = {id: questId, method: 2, maxLevel: 60, title: "Witness", specialFlags: 0x02};
    context.worldData.quests.quests[questId] = q;
    with (context.worldData.dbScripts)
    {
        add(DbScriptType.relay, DbScriptStep(relay, 0, 0, ScriptCommand.emote, 5));
        add(DbScriptType.relay, DbScriptStep(relay, 1000, 0, ScriptCommand.talk, 0, 0, 0, 0, 0, 0, [yell, 0, 0, 0]));
        add(DbScriptType.relay, DbScriptStep(relay, 1000, 1, ScriptCommand.questExplored, questId));
        add(DbScriptType.relay, DbScriptStep(relay, 2000, 0, ScriptCommand.terminateScript, 99999, 10));
        add(DbScriptType.relay, DbScriptStep(relay, 3000, 0, ScriptCommand.modifyNpcFlags, 0x80, 1));
    }
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    auto map = context.map(0);
    auto keeper = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    anduin.session.character.quests.add(context.worldData.quests.quests[questId]);
    anduin.read();
    const flags = keeper.values.get!UNIT_NPC_FLAGS;

    assert(!context.startScript(DbScriptType.relay, 501, map, keeper.guid, anduin.session.state.guid));
    assert(context.startScript(DbScriptType.relay, relay, map, keeper.guid, anduin.session.state.guid));
    context.dbScripts.updateScripts(0);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_EMOTE), "the emote at once");
    context.dbScripts.updateScripts(999);
    assert(!opcodesOf(anduin.read()).canFind(Opcode.SMSG_MESSAGECHAT), "not yet");
    context.dbScripts.updateScripts(1);
    const said = opcodesOf(anduin.read());
    assert(said.canFind(Opcode.SMSG_MESSAGECHAT) && said.canFind(Opcode.SMSG_QUESTUPDATE_COMPLETE), "the yell, the place");
    const me = cast(PlayerState) anduin.session.state;
    assert(me.questStatus[questId].status == QuestState.complete);
    context.dbScripts.updateScripts(2000);
    assert(context.dbScripts.runningScripts == 0, "stopped: no buddy near");
    assert(keeper.values.get!UNIT_NPC_FLAGS == flags, "its last step never ran");

    // EventAI: a player's emote at it gives kill credit and starts a relay script (a stand state).
    import dmangos.world.creatures.eventai;

    enum uint wave = 101, credit = 9401, sit = 501;
    Quest c = {id: credit, method: 2, maxLevel: 60, title: "Greet", specialFlags: 0x20};
    c.reqCreatureOrGoId[0] = 12345;
    c.reqCreatureOrGoCount[0] = 1;
    context.worldData.quests.quests[credit] = c;
    anduin.session.character.quests.add(context.worldData.quests.quests[credit]);
    context.worldData.dbScripts.add(DbScriptType.relay, DbScriptStep(sit, 0, 0, ScriptCommand.standState, 1));
    EventAiEvent greeted = {id: 1, type: EventType.receiveEmote, chance: 100, params: [wave, 0, 0, 0, 0, 0]};
    greeted.actions[0] = EventAiAction(ActionType.killedMonster, [12345, EventTarget.actionInvoker, 0]);
    greeted.actions[1] = EventAiAction(ActionType.startRelayScript, [sit, EventTarget.actionInvoker, 0]);
    auto events = [greeted];
    keeper.ai.setScript(events, context.worldData.eventAi);
    anduin.read();
    keeper.ai.receivedEmote(me.guid, wave);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_QUESTUPDATE_ADD_KILL), "the credit");
    assert(me.questStatus[credit].status == QuestState.complete);
    context.dbScripts.updateScripts(0);
    assert(keeper.values.getByte!UNIT_FIELD_BYTES_1(0) == 1, "sitting, by the relay script");

    // A relay sets its owner's phase and increments it after a delay, with a player as invoker.
    enum uint phaseRelay = 509;
    context.worldData.dbScripts.add(DbScriptType.relay, DbScriptStep(phaseRelay, 0, 0, ScriptCommand.setEventPhase, 2));
    context.worldData.dbScripts.add(DbScriptType.relay, DbScriptStep(phaseRelay, 100, 0, ScriptCommand.incrementEventPhase, 1));
    EventAiEvent phased = {id: 21, type: EventType.receiveEmote, chance: 100,
        inversePhaseMask: ~(1u << 3), params: [wave, 0, 0, 0, 0, 0]};
    phased.actions[0] = EventAiAction(ActionType.setStandState, [4, 0, 0]);
    keeper.ai.setScript([phased], context.worldData.eventAi);
    assert(context.startScript(DbScriptType.relay, phaseRelay, map, keeper.guid, me.guid));
    context.dbScripts.updateScripts(0);
    keeper.ai.receivedEmote(me.guid, wave);
    assert(keeper.values.getByte!UNIT_FIELD_BYTES_1(0) == 1);
    context.dbScripts.updateScripts(100);
    keeper.ai.receivedEmote(me.guid, wave);
    assert(keeper.values.getByte!UNIT_FIELD_BYTES_1(0) == 4, "the phase-three rule fires after both relay steps");
    keeper.ai.scriptStandState(1);

    // A model (the additional flag), then its own again.
    enum uint morph = 502;
    DbScriptStep toModel = {id: morph, command: ScriptCommand.morphToEntryOrModel, datalong: 308,
        dataFlags: ScriptFlag.commandAdditional};
    DbScriptStep back = {id: morph, delay: 1000, command: ScriptCommand.morphToEntryOrModel};
    context.worldData.dbScripts.add(DbScriptType.relay, toModel);
    context.worldData.dbScripts.add(DbScriptType.relay, back);
    const own = keeper.values.get!UNIT_FIELD_DISPLAYID;
    context.startScript(DbScriptType.relay, morph, map, keeper.guid, 0);
    context.dbScripts.updateScripts(0);
    assert(keeper.values.get!UNIT_FIELD_DISPLAYID == 308);
    context.dbScripts.updateScripts(1000);
    assert(keeper.values.get!UNIT_FIELD_DISPLAYID == own);

    // A walk to a point 4 yards off, then a relay script there (an emote), and back to standing.
    import core.time : msecs;
    import dmangos.world.creatures.motion : PointMovement;

    enum uint walk = 503, arrive = 504;
    const from = keeper.position;
    DbScriptStep go = {id: walk, command: ScriptCommand.moveTo, datalong: arrive, x: from.x + 4, y: from.y, z: from.z};
    context.worldData.dbScripts.add(DbScriptType.relay, go);
    context.worldData.dbScripts.add(DbScriptType.relay, DbScriptStep(arrive, 0, 0, ScriptCommand.emote, 3));
    const was = keeper.generator;
    context.startScript(DbScriptType.relay, walk, map, keeper.guid, 0);
    context.dbScripts.updateScripts(0);
    assert(cast(PointMovement) keeper.generator !is null && !keeper.spline.finalized, "walking");
    anduin.read();
    foreach (_; 0 .. 20)
        map.update(250.msecs);
    assert(keeper.generator is was, "back to what it did");
    const there = keeper.position;
    assert((there.x - from.x - 4) ^^ 2 + (there.y - from.y) ^^ 2 < 0.01f);
    context.dbScripts.updateScripts(0);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_EMOTE), "its relay script, there");

    // AI events: the innkeeper, greeted, throws one; the trainer near it answers with an emote.
    {
        auto trainer = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureTrainer, trainerSpawn));
        EventAiEvent greet = {id: 3, type: EventType.receiveEmote, chance: 100, params: [wave + 2, 0, 0, 0, 0, 0]};
        greet.actions[0] = EventAiAction(ActionType.throwAiEvent, [5, 50, EventTarget.actionInvoker]);
        auto throwing = [greet];
        keeper.ai.setScript(throwing, context.worldData.eventAi);
        EventAiEvent heard = {id: 4, type: EventType.receiveAiEvent, chance: 100,
            params: [5, creatureInnkeeper, 0, 0, 0, 0]};
        heard.actions[0] = EventAiAction(ActionType.emote, [4, 0, 0]);
        auto hearing = [heard];
        trainer.ai.setScript(hearing, context.worldData.eventAi);
        anduin.read();
        keeper.ai.receivedEmote(me.guid, wave + 2);
        bool answered;
        foreach (packet; anduin.read())
            if (packet.opcode == Opcode.SMSG_EMOTE && packet.body_.length >= 12)
            {
                auto r = ByteReader(packet.body_);
                const emote = r.read!uint, who = r.read!ulong;
                answered |= emote == 4 && who == trainer.guid;
            }
        assert(answered, "the trainer heard the innkeeper's AI event");
    }

    // A player's spells: a dummy effect runs the spell's script (the place explored); a wild summon summons.
    {
        import dmangos.world.spells.spellhandlers : testSpell;

        enum uint ritual = 95200, call = 95201, rite = 9402;
        Quest r = {id: rite, method: 2, maxLevel: 60, title: "Rite", specialFlags: 0x02};
        context.worldData.quests.quests[rite] = r;
        anduin.session.character.quests.add(context.worldData.quests.quests[rite]);
        context.worldData.spells.byId[ritual] = testSpell(ritual, 3, 1, 0);
        context.worldData.spells.edit(ritual).casting.dmgClass = DamageClass.none;
        context.worldData.dbScripts.add(DbScriptType.spell, DbScriptStep(ritual, 0, 0, ScriptCommand.questExplored, rite));
        anduin.session.character.spells.castTriggeredAt(ritual, me.guid);
        context.dbScripts.updateScripts(0);
        assert(me.questStatus[rite].status == QuestState.complete, "the spell's script");

        context.worldData.spells.byId[call] = testSpell(call, 41, 1, 0);
        context.worldData.spells.edit(call).miscValue[0] = creatureTrainer;
        context.worldData.spells.edit(call).casting.dmgClass = DamageClass.none;
        anduin.session.character.spells.castTriggeredAt(call, me.guid);
        bool found;
        foreach (near; map.creaturesNear(me.position, 5))
            if (near.summon.summoner == me.guid && near.template_.entry == creatureTrainer)
                found = true;
        assert(found, "summoned beside the caster");
    }

    // A summon (for 3 seconds): beside it, and gone after its time out of combat, for good.
    import dmangos.world.creatures.creature : TempSpawnType;

    EventAiEvent called = {id: 2, type: EventType.receiveEmote, chance: 100, params: [wave + 1, 0, 0, 0, 0, 0]};
    called.actions[0] = EventAiAction(ActionType.spawn, [creatureTrainer, EventTarget.self, 3000]);
    auto summoning = [called];
    keeper.ai.setScript(summoning, context.worldData.eventAi);
    const before = map.creaturesNear(keeper.position, 10).length;
    keeper.ai.receivedEmote(me.guid, wave + 1);
    Creature summoned;
    foreach (near; map.creaturesNear(keeper.position, 10))
        if (near.summon.type != TempSpawnType.none)
            summoned = near;
    assert(summoned !is null && summoned.template_.entry == creatureTrainer && summoned.summon.summoner == keeper.guid);
    const guid = summoned.guid;
    map.update(2000.msecs);
    assert(map.findObject(guid) !is null);
    map.update(1100.msecs);
    assert(map.findObject(guid) is null, "gone after its time");
    assert(map.creaturesNear(keeper.position, 10).length == before);

    // Its look by its script: another model, a mount, its weapons out; then it dies of its own accord.
    EventAiEvent changed = {id: 3, type: EventType.receiveEmote, chance: 100, params: [wave + 2, 0, 0, 0, 0, 0]};
    changed.actions[0] = EventAiAction(ActionType.morph, [0, 1234, 0]);
    changed.actions[1] = EventAiAction(ActionType.mount, [0, 555, 0]);
    changed.actions[2] = EventAiAction(ActionType.setSheath, [1, 0, 0]);
    auto looks = [changed];
    keeper.ai.setScript(looks, context.worldData.eventAi);
    keeper.ai.receivedEmote(me.guid, wave + 2);
    assert(keeper.values.get!UNIT_FIELD_DISPLAYID == 1234 && keeper.values.get!UNIT_FIELD_MOUNTDISPLAYID == 555
        && keeper.values.getByte!UNIT_FIELD_BYTES_2(0) == 1, "its new look");
    // Held in place, a unit field set, threat wiped from everyone.
    EventAiEvent held = {id: 5, type: EventType.receiveEmote, chance: 100, params: [wave + 4, 0, 0, 0, 0, 0]};
    held.actions[0] = EventAiAction(ActionType.setImmobilized, [1, 0, 0]);
    held.actions[1] = EventAiAction(ActionType.setUnitField, [UNIT_NPC_EMOTESTATE.offset, 69, EventTarget.self]);
    held.actions[2] = EventAiAction(ActionType.threatAllPct, [-100, 0, 0]);
    auto holding = [held];
    keeper.ai.setScript(holding, context.worldData.eventAi);
    keeper.ai.receivedEmote(me.guid, wave + 4);
    assert(keeper.immobilized && keeper.values.get!UNIT_NPC_EMOTESTATE == 69, "held, and its emote state set");

    // It becomes another creature: the banker's entry, keeping its guid.
    const keeperGuid = keeper.guid;
    EventAiEvent becomes = {id: 6, type: EventType.receiveEmote, chance: 100, params: [wave + 5, 0, 0, 0, 0, 0]};
    becomes.actions[0] = EventAiAction(ActionType.updateTemplate, [creatureBanker, 0, 0]);
    auto becoming = [becomes];
    keeper.ai.setScript(becoming, context.worldData.eventAi);
    keeper.ai.receivedEmote(me.guid, wave + 5);
    assert(keeper.template_.entry == creatureBanker && keeper.values.get!OBJECT_FIELD_ENTRY == creatureBanker
        && keeper.guid == keeperGuid && keeper.alive, "a banker now");

    EventAiEvent ended = {id: 4, type: EventType.receiveEmote, chance: 100, params: [wave + 3, 0, 0, 0, 0, 0]};
    ended.actions[0] = EventAiAction(ActionType.die, [0, 0, 0]);
    auto ending = [ended];
    keeper.ai.setScript(ending, context.worldData.eventAi);
    keeper.ai.receivedEmote(me.guid, wave + 3);
    assert(!keeper.alive, "it died");
}
