/// Forging the Keystone lights all five dormant temple sigils and credits Brann's quest.
module dmangos.world.tests.wrathstormpeaks;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : seconds;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classPaladin;
    import std.algorithm.searching : all;

    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 13_285, brann = 31_810;
        enum uint[] sigils = [193_590, 193_591, 193_592, 193_593, 193_594];
        auto party = new Scene(571, Position(7850.83, -1393.34, 1534.14), [classPaladin], 80, withTerrain: true);
        assert(sigils.all!(entry => party.objects(entry).length == 0), "the unlit sigils are visible all the time");
        party.giveQuest(quest);
        party.gossip(party.the(brann), [0]);
        assert(party.runUntil(() => sigils.all!(entry => party.objects(entry).length == 1), 38.seconds), party.seen());
        assert(party.runUntil(() => party.questState(quest) == QuestState.complete, 8.seconds), party.seen());
        assert(party.runUntil(() => sigils.all!(entry => party.objects(entry).length == 0), 20.seconds), party.seen());
    }
}
