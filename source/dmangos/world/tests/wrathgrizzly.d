/// Grizzly Hills' camps, outhouse and torpedoes, and Dragonblight's lecture and orphans' audience.
module dmangos.world.tests.wrathgrizzly;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.protocol.movement : ClientMove;
    import dmangos.scripting : seconds;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects.updatefields : UNIT_FIELD_BYTES_1;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.session.packets : ClientGossipSelectOption, ClientGuid;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classPaladin;
    import dmangos.world.tests.testdata : raceHuman;
    import std.algorithm.iteration : filter;
    import std.algorithm.searching : any, canFind, find;
    import std.array : array;
    import std.format : format;
    import std.typecons : No;

    private enum ubyte dead = 7, raceBloodElf = 10;

    private Scene visit(Position at, ubyte race = raceHuman)
    {
        return new Scene(571, at, [classPaladin], 75, withTerrain: true, race: race);
    }

    private uint credit(Scene party, uint quest)
    {
        return party.hero.questStatus[quest].mobCount[0];
    }

    private ubyte standing(Creature c)
    {
        return c.values.getByte!UNIT_FIELD_BYTES_1(0);
    }

    private bool heard(Scene party, string words)
    {
        return party.texts.any!(line => line.text.canFind(words));
    }

    // The hunters' camp: a shot stag, and the woodsmen at work on it.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint stag = 26_363, woodsman = 27_293, haunch = 188_665;
        auto party = visit(Position(3392, -2868, 200.5));
        party.run(8.seconds);
        const carcass = party.objects(haunch).find!(go => Scene.distance(go.position, party.hero.position) < 15);
        assert(carcass.length);
        auto shot = party.all(stag).filter!(c => Scene.distance(c.position, carcass[0].position) < 4).array;
        assert(shot.length == 1 && standing(shot[0]) == dead, "the shot stag stands");
        assert(shot[0].values.unitFlags & UnitFlags.immuneToPlayer);
        assert(party.all(woodsman).length, "no woodsman at the carcass");
        foreach (other; party.all(stag))
            if (!party.objects(haunch).any!(go => Scene.distance(go.position, other.position) < 10))
                assert(standing(other) != dead, "a live stag lies down");
    }

    // Overwhelmed! and Life or Death: the wounded healed with their side's remedy.
    unittest
    {
        if (!haveRealData())
            return;
        static struct Side
        {
            uint quest, soldier, item, spell;
            Position at;
            ubyte race;
        }

        foreach (side; [Side(12_288, 27_463, 37_568, 48_812, Position(4001, -2847.9, 273.4), raceBloodElf),
            Side(12_296, 27_482, 37_576, 48_845, Position(3995.7, -2844, 272.5), raceHuman)])
        {
            auto party = visit(side.at, side.race);
            auto wounded = party.the(side.soldier);
            party.clear(wounded.position, 60, [side.soldier]); // the fight around them
            party.placeHero(0, wounded.position);
            party.heroes[0].session.character.storeLoot(side.item, 1, 0, No.sendError);
            party.giveQuest(side.quest);
            party.useCarriedItem(side.item, SpellTargets(mask: TargetFlags.unit, unit: wounded.guid), side.spell);
            assert(party.runUntil(() => credit(party, side.quest) == 1, 12.seconds), party.seen());
            assert(party.texts.length && standing(wounded) == 0, party.seen());
            party.useCarriedItem(side.item, SpellTargets(mask: TargetFlags.unit, unit: wounded.guid), side.spell);
            party.run(9.seconds);
            assert(credit(party, side.quest) == 1, "one soldier healed twice");
            assert(party.map.creatureAt(wounded.guid) is null || !wounded.alive, "the healed soldier stayed");
        }
    }

    // Smoke 'Em Out: stragglers within the smoke run, each worth a credit.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 12_323, straggler = 27_570, bomb = 37_621, smoke = 49_075;
        auto party = visit(Position(2830.8, -1967.2, 12.3));
        auto hiding = party.the(straggler);
        party.placeHero(0, hiding.position);
        party.heroes[0].session.character.storeLoot(bomb, 1, 0, No.sendError);
        party.giveQuest(quest);
        const p = hiding.position;
        party.useCarriedItem(bomb, SpellTargets(mask: TargetFlags.destLocation, dest: [p.x, p.y, p.z]), smoke);
        assert(party.runUntil(() => credit(party, quest) > 0, 6.seconds), party.seen());
        party.run(3.seconds);
        assert(hiding.values.unitFlags & UnitFlags.immuneToPlayer, "a smoked out straggler can be attacked");
        assert(Scene.distance(hiding.position, p) > 5, "the straggler did not run");
        assert(party.texts.length, "the straggler ran in silence");
        party.run(13.seconds);
        assert(party.map.creatureAt(hiding.guid) is null || !hiding.alive, "the straggler stayed");
    }

    // Doing Your Duty: the outhouse used once, with its noises; occupied meanwhile.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 12_227, outhouse = 188_666, cider = 37_247, seeds = 37_250, dust = 48_329, noises = 48_341;
        enum uint indisposed = 53_017, bunny = 27_326;
        auto party = visit(Position(3453, -2803, 202.6));
        auto door = party.objects(outhouse);
        assert(door.length == 1);
        auto me = party.heroes[0].session.character;
        void enter()
        {
            party.use(door[0]);
            party.heroes[0].write(Opcode.CMSG_GOSSIP_SELECT_OPTION, ClientGossipSelectOption(door[0].guid, 0));
            party.listen();
        }

        bool carriesSeeds() { return me.state.inventory.all().any!(item => item.entry == seeds); }
        enter();
        assert(!carriesSeeds, "the outhouse served one without the quest");
        party.giveQuest(quest);
        me.storeLoot(cider, 1, 0, No.sendError);
        enter();
        assert(party.runUntil(() => carriesSeeds, 3.seconds), party.seen());
        assert(party.cast_(indisposed, party.hero.guid) && party.wears(party.the(bunny), noises), party.seen());
        assert(party.questState(quest) == QuestState.complete);
        assert(party.runUntil(() => party.cast_(dust), 20.seconds), party.seen());
    }

    // Riding the Red Rocket: no ride without fuel; the Horde's ship hit; the fuse burns out elsewhere.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 12_437, warhead = 27_593, ship = 27_702, element115 = 37_664, blast = 49_250;
        foreach (hits; [true, false])
        {
            auto party = visit(Position(2394, -1832, 0));
            auto torpedo = party.the(warhead);
            party.placeHero(0, torpedo.position);
            party.giveQuest(quest);
            party.heroes[0].write(Opcode.CMSG_SPELLCLICK, ClientGuid(torpedo.guid));
            party.run(1.seconds);
            assert(!party.hero.movement.transportGuid, "the torpedo went without its fuel");
            auto me = party.heroes[0].session.character;
            me.storeLoot(element115, 1, 0, No.sendError);
            party.heroes[0].write(Opcode.CMSG_SPELLCLICK, ClientGuid(torpedo.guid));
            assert(party.runUntil(() => party.hero.movement.transportGuid == torpedo.guid, 4.seconds), party.seen());
            assert(!me.state.inventory.all().any!(item => item.entry == element115), "the fuel was not used");
            party.run(3.seconds);
            assert(!party.cast_(blast), "the torpedo went off at its mooring");
            if (hits)
            {
                auto movement = torpedo.movement;
                movement.position = Position(2768, -1588, -1, 1.5);
                party.heroes[0].write(Opcode.MSG_MOVE_HEARTBEAT, ClientMove(torpedo.guid, movement));
            }
            assert(party.runUntil(() => party.cast_(blast, torpedo.guid), hits ? 5.seconds : 42.seconds), party.seen());
            party.run(1.seconds);
            assert(credit(party, quest) == (hits ? 1 : 0), party.seen());
            assert(!party.hero.movement.transportGuid, "the rider sits on the spent torpedo");
            party.run(3.seconds);
            assert(party.map.creatureAt(torpedo.guid) is null || !torpedo.alive, "the spent torpedo stayed");
        }
    }

    // The lecture: an opening, the wing's masters shown in turn, and home again.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint eligor = 27_784, channel = 49_519;
        auto party = visit(Position(3801, -679, 223));
        auto speaker = party.the(eligor);
        const post = speaker.position;
        assert(party.runUntil(() => heard(party, "Next, I shall speak of"), 20.seconds), party.seen());
        assert(party.runUntil(() => party.cast_(channel, speaker.guid), 25.seconds), party.seen());
        uint[] shown;
        assert(party.runUntil(() {
            foreach (c; party.map.creaturesNear(speaker.position, 40))
                if (c.template_.entry >= 27_766 && c.template_.entry <= 27_782 && !shown.canFind(c.template_.entry))
                    shown ~= c.template_.entry;
            return heard(party, "I shall leave this image on display");
        }, 130.seconds), party.seen());
        assert(shown.length >= 7, "the images did not change");
        assert(party.runUntil(() => Scene.distance(speaker.position, post) < 1, 25.seconds), party.seen());
    }

    // The Dragon Queen: each orphan's audience.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint childrensWeek = 10;
        static struct Orphan
        {
            uint quest, whistle, call;
            string last;
        }

        foreach (orphan; [Orphan(13_954, 46_397, 65_352, "wouldn't be any room"),
            Orphan(13_955, 46_396, 65_353, "Now Kekek understand")])
        {
            auto party = visit(Position(3534, 273, 342.8));
            party.heroes[0].session.character.storeLoot(orphan.whistle, 1, 0, No.sendError);
            party.w.context.calendar.gameEvents.start(childrensWeek, on: true);
            party.run(61.seconds); // the calendar's next look
            const called = party.useCarriedItem(orphan.whistle, SpellTargets.init, orphan.call);
            assert(called == 0, format!"the whistle failed: %s"(called));
            party.run(6.seconds);
            assert(party.texts.length == 0, "an audience without the quest");
            party.giveQuest(orphan.quest);
            assert(party.runUntil(() => party.questState(orphan.quest) == QuestState.complete, 40.seconds),
                party.seen());
            assert(heard(party, orphan.last) && heard(party, "my dragon form"), party.seen());
        }
    }
}
