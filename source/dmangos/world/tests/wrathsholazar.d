/// The Jungle Punch item reaches all three tasters and finishes the imported quest.
module dmangos.world.tests.wrathsholazar;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : seconds;
    import dmangos.protocol.teleport : ClientAreaTrigger;
    import dmangos.world.character.quests : QuestState, QuestStatus;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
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

    unittest
    {
        if (!haveRealData())
            return;
        enum uint basinGate = 5046, craterGate = 5047, perch = 12_559, overlook = 12_613, greatOne = 13_956;
        const fromBasin = Position(4873.24, 5170.08, -82.01);
        const fromCrater = Position(-6157.59, -1336.14, -167.92);
        auto explorer = new Scene(571, fromBasin, [classPaladin], 77, withTerrain: true);
        const portals = explorer.opcodes.get(Opcode.SMSG_NEW_WORLD, 0);
        explorer.heroes[0].write(Opcode.CMSG_AREATRIGGER, ClientAreaTrigger(basinGate));
        explorer.run(1.seconds);
        assert(explorer.opcodes.get(Opcode.SMSG_NEW_WORLD, 0) == portals, "the Waygate opened before it was powered");
        explorer.hero.questStatus[perch] = QuestStatus(perch, QuestState.none, true);
        explorer.heroes[0].write(Opcode.CMSG_AREATRIGGER, ClientAreaTrigger(basinGate));
        explorer.run(1.seconds);
        assert(explorer.opcodes.get(Opcode.SMSG_NEW_WORLD, 0) == portals,
            "the Waygate opened with only one power source");
        explorer.hero.questStatus[overlook] = QuestStatus(overlook, QuestState.none, true);
        travel(explorer, basinGate, 1, Position(-6161.50, -1331.82, -168.97));

        auto returning = new Scene(1, fromCrater, [classPaladin], 77, withTerrain: true);
        returning.giveQuest(greatOne);
        travel(returning, craterGate, 571, Position(4884.69, 5175.71, -84.86));
    }

    private void travel(Scene traveller, uint trigger, uint map, Position destination)
    {
        const portals = traveller.opcodes.get(Opcode.SMSG_NEW_WORLD, 0);
        traveller.heroes[0].write(Opcode.CMSG_AREATRIGGER, ClientAreaTrigger(trigger));
        assert(traveller.runUntil(() => traveller.opcodes.get(Opcode.SMSG_NEW_WORLD, 0) > portals, 5.seconds),
            traveller.seen());
        traveller.heroes[0].write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
        assert(traveller.hero.mapId == map && Scene.distance(traveller.hero.position, destination) < 3,
            traveller.seen());
    }

    unittest
    {
        if (!haveRealData())
            return;
        import dmangos.world.character.quests : dailyDay;

        enum uint quest = 12_692, prerequisite = 12_582, zepik = 28_668;
        auto hunter = new Scene(571, Position(5631.63, 3794.36, -92.24), [classPaladin], 77, withTerrain: true);
        auto caller = hunter.the(zepik);
        hunter.hero.questStatus[prerequisite] = QuestStatus(prerequisite, QuestState.none, true);
        hunter.hero.questStatus[prerequisite].timer = dailyDay(hunter.w.context.unixTime) - 1;
        assert(!hunter.takeQuest(caller, quest), "Zepik offered the follow-up for yesterday's daily");
        hunter.hero.questStatus[prerequisite].timer = dailyDay(hunter.w.context.unixTime);
        assert(hunter.takeQuest(caller, quest), "Zepik withheld the follow-up after the daily was done");
    }
}
