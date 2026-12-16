/// Rooftop quest, both D.E.H.T.A. traps and the Bloodspore quest item on native Northrend data.
module dmangos.world.tests.wrathboreantundra;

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
    import std.algorithm.searching : canFind;

    private enum uint northrend = 571;
    private immutable Position roof = Position(3691.94, 3576.49, 473.40);
    private immutable Position caribou = Position(3117.05, 5249.89, 60.59);
    private immutable Position mammoth = Position(3249.73, 5392.39, 48.83);
    private immutable Position bloodspore = Position(2880.03, 5569.73, 56.45);
    private immutable Position magnataur = Position(4417.53, 5298.86, 67.34);
    private immutable Position quarry = Position(2978.10, 6172.02, 60.97);

    unittest
    {
        if (!haveRealData())
            return;
        auto party = new Scene(northrend, roof, [classPaladin], 72, withTerrain: true);
        lastRites(party);
        traps(party);
        suitableSubject(party);
        shorteningBlaster(party);
        freedPeons(party);
    }

    private void lastRites(Scene party)
    {
        party.giveQuest(12_019);
        auto guide = party.the(26_170);
        party.gossip(guide, [0]);
        assert(party.runUntil(() => party.find(28_189) !is null && party.cast_(46_753), 30.seconds), party.seen());
        auto prince = party.the(28_189);
        party.stayWith = prince;
        party.moveHero(0, prince.position);
        party.engage(prince);
        assert(party.runUntil(() => prince.ai.inCombat, 3.seconds), "Valanar did not engage\n" ~ party.seen());
        assert(party.runUntil(() => party.cast_(51_016, prince.guid), 9.seconds), "no Vampiric Bolt\n" ~ party.seen());
        party.kill(prince);
        party.stayWith = null;
        assert(party.runUntil(() => party.questState(12_019) == QuestState.complete, 4.seconds), party.seen());
    }

    private void traps(Scene party)
    {
        party.giveQuest(11_865);
        party.moveHeroes(caribou);
        auto snare = party.objects(187_982)[0];
        party.use(snare);
        assert(!party.find(25_835), "clicking the trap alone attracted a trapper");
        party.useCarriedItem(35_127, SpellTargets(TargetFlags.self), 46_085);
        assert(party.runUntil(() => count(party, 11_865) == 1, 25.seconds), party.seen());
        party.run(6.seconds); // Both quest items share the fifteen-second trap cooldown.

        party.giveQuest(11_876);
        party.moveHeroes(mammoth);
        auto trap = party.objects(188_022)[0];
        party.use(trap);
        assert(count(party, 11_876) == 0, "clicking the trap alone freed the calf");
        party.useCarriedItem(35_228, SpellTargets(TargetFlags.self), 46_201);
        assert(party.runUntil(() => count(party, 11_876) == 1, 8.seconds), party.seen());
        party.run(15.seconds);
        party.useCarriedItem(35_228, SpellTargets(TargetFlags.self), 46_201);
        party.run(2.seconds);
        assert(count(party, 11_876) == 1, "the same mammoth was freed twice");
    }

    private void suitableSubject(Scene party)
    {
        party.giveQuest(11_719);
        party.moveHeroes(bloodspore);
        party.useCarriedItem(34_978, SpellTargets(TargetFlags.self), 45_995);
        assert(party.runUntil(() => party.questState(11_719) == QuestState.complete
            && party.texts.canFind!(line => line.text.canFind("Hot flashes?")), 15.seconds), party.seen());
    }

    private void shorteningBlaster(Scene party)
    {
        enum uint quest = 11_653, item = 34_812, blaster = 51_912, crusher = 25_434;
        party.giveQuest(quest);
        party.moveHeroes(magnataur);
        auto giant = party.the(crusher);
        party.kill(giant);
        party.run(1.seconds);
        assert(count(party, quest) == 0, "an unaltered Magmoth Crusher gave quest credit");
        giant = party.summon(crusher, magnataur);
        const targets = SpellTargets(mask: TargetFlags.unit, unit: giant.guid);
        party.useCarriedItem(item, targets, blaster);
        enum uint[5] altered = [45_672, 45_673, 45_677, 45_681, 45_683];
        assert(party.runUntil(() => altered[].canFind!(spell => giant.auras.find(spell)),
            10.seconds), party.seen());
        party.kill(giant);
        assert(party.runUntil(() => count(party, quest) == 1, 4.seconds), party.seen());
    }

    private uint count(Scene party, uint quest)
    {
        return party.hero(0).questStatus[quest].mobCount[0];
    }

    private void freedPeons(Scene party)
    {
        enum uint quest = 11_611, cocoon = 25_284;
        party.giveQuest(quest);
        party.moveHeroes(quarry);
        auto captive = party.the(cocoon);
        foreach (attempt; 0 .. 10)
        {
            party.kill(captive);
            if (party.questState(quest) == QuestState.complete)
                return;
            party.run(1.seconds);
            captive = party.summon(cocoon, quarry);
        }
        assert(false, "the rescued Warsong peons did not complete their quest");
    }
}
