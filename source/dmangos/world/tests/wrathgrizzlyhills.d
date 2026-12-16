/// Emily's native escort path, the two ambushes and quest completion.
module dmangos.world.tests.wrathgrizzlyhills;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : seconds;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classPaladin;

    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 12_027, emily = 26_588, floppy = 26_589, hungry = 26_586, ravenous = 26_590;
        auto party = new Scene(571, Position(4322.89, -3693.61, 263.91), [classPaladin], 74, withTerrain: true);
        auto guide = party.the(emily);
        assert(party.takeQuest(guide, quest), "Emily did not offer her escort quest");
        party.stayWith = guide;
        party.stayWithin = 6;
        party.pressing = false;
        assert(party.runUntil(() => party.find(hungry) !is null, 65.seconds), party.seen());
        party.kill(party.the(hungry));
        assert(party.runUntil(() => party.find(ravenous) !is null && party.cast_(47_184), 100.seconds), party.seen());
        party.kill(party.the(ravenous));
        assert(party.runUntil(() => party.questState(quest) == QuestState.complete && party.find(floppy) !is null,
            52.seconds), party.seen());
    }
}
