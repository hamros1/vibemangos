/// The frightened recruits give credit through their native gossip and only once per recruit.
module dmangos.world.tests.wrathzuldrak;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : seconds;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classPaladin;
    import std.typecons : No;

    private immutable Position[5] recruits = [Position(5173.08, -3288.15, 281.07),
        Position(5103.65, -3059.30, 278.83), Position(5414.76, -3354.49, 299.63),
        Position(5354.34, -3388.43, 299.62), Position(5226.19, -3015.63, 278.64)];

    unittest
    {
        if (!haveRealData())
            return;
        recruitPatrol();
        alchemistsApprentice();
    }

    private void recruitPatrol()
    {
        enum uint quest = 12_509, recruit = 28_090;
        auto party = new Scene(571, recruits[0], [classPaladin], 75, withTerrain: true);
        party.giveQuest(quest);
        foreach (step, at; recruits)
        {
            party.moveHeroes(at);
            auto frightened = party.the(recruit);
            party.placeHero(0, frightened.position);
            party.gossip(frightened, [0]);
            assert(party.runUntil(() => party.hero(0).questStatus[quest].mobCount[0] == step + 1, 2.seconds),
                party.seen());
            party.gossip(frightened, [0]);
            assert(party.hero(0).questStatus[quest].mobCount[0] == step + 1, "one recruit gave credit twice");
        }
        assert(party.questState(quest) == QuestState.complete);
    }

    private void alchemistsApprentice()
    {
        enum uint quest = 12_541, finklestein = 28_205, cauldron = 190_498, apprentice = 51_216;
        enum uint[] requests = [51_018, 51_055, 51_057, 51_059, 51_062, 51_064, 51_067, 51_069, 51_072, 51_077,
            51_079, 51_081, 51_083, 51_085, 51_087, 51_091, 51_093, 51_095, 51_097, 51_100, 51_102];
        enum uint[] items = [38_338, 38_341, 38_337, 38_339, 38_381, 38_384, 38_386, 38_393, 38_396, 38_397,
            38_398, 38_369, 38_343, 38_370, 38_340, 38_344, 38_346, 38_336, 38_379, 38_342, 38_345];
        auto party = new Scene(571, Position(5934.02, -2348.90, 293.92), [classPaladin], 75, withTerrain: true);
        auto host = party.the(finklestein);
        auto pot = party.objects(cauldron)[0];
        party.giveQuest(quest);
        party.gossip(host, [0]);
        assert(party.hero(0).auras.find(apprentice), "Finklestein did not start a batch");
        party.placeHero(0, pot.position);
        party.use(pot);
        assert(party.runUntil(() => !party.hero(0).auras.find(apprentice), 3.seconds),
            "an empty cauldron did not spoil the batch\n" ~ party.seen());
        party.gossip(host, [0]);
        foreach (round; 0 .. 6)
        {
            size_t selected = requests.length;
            assert(party.runUntil(() {
                foreach (i, request; requests)
                    if (party.hero(0).auras.find(request))
                    {
                        selected = i;
                        return true;
                    }
                return false;
            }, 4.seconds), party.seen());
            const item = items[selected];
            party.heroes[0].session.character.storeLoot(item, 1, 0, No.sendError);
            party.use(pot);
            assert(party.runUntil(() => party.hero(0).inventory.count(item) == 0, 3.seconds), party.seen());
        }
        assert(party.questState(quest) == QuestState.complete);
    }
}
