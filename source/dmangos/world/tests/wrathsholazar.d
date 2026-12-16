/// The Jungle Punch item reaches all three tasters and finishes the imported quest.
module dmangos.world.tests.wrathsholazar;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : seconds;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classPaladin;

    private immutable Position[3] tasters = [Position(5584.49, 5748.84, -71.90),
        Position(5562.35, 5737.39, -74.58), Position(5483.16, 4730.05, -194.28)];

    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 12_645, junglePunch = 38_697, offer = 51_962;
        enum uint[3] drinkers = [27_986, 28_047, 28_568];
        auto party = new Scene(571, tasters[0], [classPaladin], 77, withTerrain: true);
        party.giveQuest(quest);
        foreach (step, entry; drinkers)
        {
            party.moveHeroes(tasters[step]);
            auto hunter = party.the(entry);
            party.placeHero(0, hunter.position);
            const targets = SpellTargets(mask: TargetFlags.unit, unit: hunter.guid);
            party.useCarriedItem(junglePunch, targets, offer);
            assert(party.runUntil(() => party.hero(0).questStatus[quest].mobCount[step] == 1, 5.seconds), party.seen());
            party.run(15.seconds);
        }
        assert(party.questState(quest) == QuestState.complete);
    }
}
