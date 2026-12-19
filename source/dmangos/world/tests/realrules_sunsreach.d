/// The Sun's Reach reclamation on build 8606 and the imported world: the staging area's last turn-in at Vindicator
/// Captain Theris Dawnhearth takes the Sanctum (its quest givers come, the island's progress shown); the works built bring K'iru.
module dmangos.world.tests.realrules_sunsreach;
version (ClientTbc):

import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
import dmangos.world.tests.encountertestparty : Party;

private void reclamation(WorldData d, ClientData c)
{
    import dmangos.bytes : ByteWriter;
    import dmangos.world.character.quests : QuestState, QuestStatus;
    import dmangos.world.events.sunsreach : SunsReachChange, SunsReachCounter, SunsReachPhase;
    import dmangos.protocol.opcodes : Opcode;

    auto p = new Party(d, c, 530, Position(12_889, -6881, 10.7));
    p.keepAtFullHealth = true;
    p.tick();
    auto events = p.world.calendar.gameEvents;
    auto reach = p.world.calendar.sunsReach;
    assert(events.isActive(301) && !events.isActive(302) && !events.isActive(303), "no row: the staging area");
    assert(p.mobs(25_057).length == 0, "Battlemage Arynna not yet at the Sanctum");
    auto theris = p.mobs(24_967);
    assert(theris.length == 1, "Captain Theris Dawnhearth");

    // A turn-in short of the goal (twice 10,000 for the phase's two quests); then The Sanctum Wards turned in.
    reach.change(SunsReachChange(SunsReachChange.What.counter, 9999, SunsReachCounter.erraticBehavior));
    reach.change(SunsReachChange(SunsReachChange.What.counter, 10_000, SunsReachCounter.sanctumWards));
    assert(reach.sunsReach.phase == SunsReachPhase.stagingArea && reach.worldStates(4080)[0] == [3244u, 99u]);
    auto me = p.players[0].character.state;
    me.questStatus[11_496] = QuestStatus(11_496, QuestState.complete);
    ByteWriter b;
    b.put(theris[0].guid);
    b.put(11_496u);
    b.put(0u);
    p.players[0].fromHome(Opcode.CMSG_QUESTGIVER_CHOOSE_REWARD, b.data.dup);
    p.tick();
    assert(me.questStatus[11_496].status != QuestState.complete, "The Sanctum Wards turned in (a daily: done today)");
    assert(reach.sunsReach.phase == SunsReachPhase.sanctum, "the Sanctum taken");
    assert(!events.isActive(301) && events.isActive(302) && events.isActive(303) && events.isActive(304));
    assert(reach.worldStates(4080)[0 .. 2] == [[3244u, 100u], [3233u, 0u]], "the island's progress");
    p.waitUntil(() => p.mobs(25_057).length == 1, 15, "Battlemage Arynna at the Sanctum");

    // Every work built: K'iru's wares.
    reach.change(SunsReachChange(SunsReachChange.What.phase, SunsReachPhase.harbor));
    reach.change(SunsReachChange(SunsReachChange.What.works, 15));
    assert(events.isActive(310) && events.isActive(314) && events.isActive(315));
    p.move(0, Position(12_800, -6980, 47.7));
    p.waitUntil(() => p.mobs(25_174).length == 1, 15, "K'iru");
}

void checkSunsReach(WorldData d, ClientData c)
{
    dawnbladeSummoner(d, c);
    reclamation(d, c);
}

private void dawnbladeSummoner(WorldData d, ClientData c)
{
    import std.typecons : Yes;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.scripting.api : ActionResult;
    import dmangos.world.creatures.creature : TempSpawnType;

    auto p = new Party(d, c, 530, Position(12_600, -6664, 5));
    auto summoner = p.map.creatureAt(makeGuid(HighGuid.unit, 24_978, 5_300_316));
    assert(summoner !is null && !summoner.ai.scripted && !summoner.ai.inCombat);
    // The summon and upkeep rows here have no idle channel. Give the imported aggro row a live channel to interrupt.
    auto focus = p.world.summonCreature(p.map, 17_257, Position(12_605, -6664, 5), TempSpawnType.manual, 0, 0);
    enum uint shadowGrasp = 30_207;
    assert(summoner.ai.castFor(shadowGrasp, focus.guid, Yes.triggered) == ActionResult.ok);
    assert(summoner.values.channelSpell == shadowGrasp && focus.auras.find(shadowGrasp, summoner.guid) !is null);
    // Aggro without damage, which can independently interrupt some channels.
    summoner.ai.attackedBy(p.map.unit(p.players[0].character.state.guid));
    assert(summoner.ai.inCombat && !summoner.values.channelSpell, "the Dawnblade's aggro row interrupts its channel");
    assert(focus.auras.find(shadowGrasp, summoner.guid) is null);
}
