/// Eva's story, the gate on her first quest, and retaining the result across a Classic relog.
module dmangos.world.tests.realscripts_eva;

version (unittest):

import dmangos.clientversion : byVersion;

static if (byVersion!(1, 0, 0))
unittest
{
    import core.time : seconds;
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteReader;
    import dmangos.protocol.charscreen : ClientPlayerLogin;
    import dmangos.protocol.npc : ClientGossipSelectOption, ClientNpcGuid;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.protocol.quest : ClientQuestgiverChooseReward, ClientQuestgiverQuest;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.spells.auras : noSlot;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, spawnOf;
    import dmangos.world.tests.testclient : bodyOf, opcodesOf;

    if (!haveRealData())
        return;

    enum uint evaEntry = 11_216, butcher = 5382, horrors = 5515, heardStory = 33_031;
    auto visit = new Scene(0, spawnOf(0, evaEntry), 2);
    auto eva = visit.the(evaEntry);
    const quest = ClientQuestgiverQuest(eva.guid, butcher);

    uint[] readMenu(size_t member, uint textId)
    {
        auto raw = bodyOf(visit.heroes[member].read(), Opcode.SMSG_GOSSIP_MESSAGE);
        assert(raw.length, "Eva sent no gossip menu");
        auto menu = ByteReader(raw);
        assert(menu.read!ulong == eva.guid && menu.read!uint == textId);
        const options = menu.read!uint;
        foreach (_; 0 .. options)
        {
            menu.read!uint;
            menu.read!ushort; // icon and coded flag
            menu.readCString();
        }
        uint[] quests;
        const count = menu.read!uint;
        foreach (_; 0 .. count)
        {
            quests ~= menu.read!uint;
            menu.read!ulong; // status and level
            menu.readCString();
        }
        assert(menu.remaining == 0);
        return quests;
    }

    uint[] hello(size_t member)
    {
        visit.heroes[member].write(Opcode.CMSG_GOSSIP_HELLO, ClientNpcGuid(eva.guid));
        return readMenu(member, 4041);
    }

    assert(!hello(0).canFind(butcher));
    assert(!hello(1).canFind(butcher));
    visit.heroes[0].write(Opcode.CMSG_QUESTGIVER_ACCEPT_QUEST, quest);
    assert(visit.questState(butcher) == QuestState.none);
    visit.heroes[0].read();
    assert(!hello(0).canFind(butcher));
    foreach (textId; 4042 .. 4051)
    {
        visit.heroes[0].write(Opcode.CMSG_GOSSIP_SELECT_OPTION, ClientGossipSelectOption(eva.guid, 0));
        assert(!readMenu(0, textId).canFind(butcher));
    }
    visit.heroes[0].write(Opcode.CMSG_GOSSIP_SELECT_OPTION, ClientGossipSelectOption(eva.guid, 0));
    assert(opcodesOf(visit.heroes[0].read()).canFind(Opcode.SMSG_GOSSIP_COMPLETE));
    assert(visit.runUntil(() => visit.hero().auras.find(heardStory) !is null, 2.seconds));
    assert(visit.hero().auras.find(heardStory).slot == noSlot && !visit.cast_(heardStory, visit.hero().guid));
    assert(hello(0).canFind(butcher) && !hello(1).canFind(butcher));

    const guid = visit.hero().guid;
    visit.heroes[0].write(Opcode.CMSG_LOGOUT_REQUEST, null);
    assert(opcodesOf(visit.heroes[0].read()).canFind(Opcode.SMSG_LOGOUT_COMPLETE));
    visit.heroes[0].write(Opcode.CMSG_PLAYER_LOGIN, ClientPlayerLogin(guid));
    assert(visit.heroes[0].session.character !is null && visit.heroes[0].session.character.state !is null);
    visit.heroes[0].read();
    assert(visit.hero().auras.find(heardStory) !is null, "the story marker survived relogging");
    visit.moveHero(0, eva.position); // the memory fixture's login row still starts in Stormwind
    assert(hello(0).canFind(butcher));
    visit.heroes[0].write(Opcode.CMSG_QUESTGIVER_ACCEPT_QUEST, quest);
    assert(visit.questState(butcher) == QuestState.incomplete);
    visit.heroes[0].session.character.state.questStatus[butcher].status = QuestState.complete;
    visit.heroes[0].write(Opcode.CMSG_QUESTGIVER_CHOOSE_REWARD, ClientQuestgiverChooseReward(eva.guid, butcher, 0));
    auto next = ByteReader(bodyOf(visit.heroes[0].read(), Opcode.SMSG_QUESTGIVER_QUEST_DETAILS));
    assert(visit.hero().questStatus[butcher].rewarded && next.remaining >= 12);
    assert(next.read!ulong == eva.guid && next.read!uint == horrors);
}
