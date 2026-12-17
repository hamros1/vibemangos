/// The two commanders, the ice-wall escape and its real captain's chest.
module dmangos.world.tests.wrathhallsofreflection;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.protocol.spell : ClientCastSpell;
    import dmangos.scripting : UnitFlag, msecs, seconds, tag;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classPaladin, classPriest, spawnOf;
    import std.algorithm.searching : canFind;
    import std.format : format;

    private enum uint halls = 668, intro = 37_221, guide = 36_955;
    private enum uint falric = 38_112, marwyn = 38_113, general = 36_723, king = 36_954, wall = 201_385;
    private enum uint progress = tag!"reflection.progress", wave = tag!"reflection.wave";
    private enum uint barrier = tag!"reflection.wall";
    private enum uint stage = tag!"reflection.stage";
    private enum uint[5] spirits = [38_173, 38_176, 38_172, 38_175, 38_177];
    private enum uint[3] trackers = [36_940, 36_941, 37_069];
    private immutable Position foyer = Position(5236.66, 1929.90, 707.78);
    private immutable Position chamber = Position(5309.44, 2006.20, 707.78);
    private immutable Position throne = Position(5549.01, 2257.04, 733.01);
    private immutable Position escape = Position(5259.06, 1669.27, 784.30);

    unittest
    {
        if (!haveRealData())
            return;
        escapeHalls(0);
        escapeHalls(1);
    }

    private void escapeHalls(ubyte difficulty)
    {
        auto party = new Scene(halls, foyer, [classPaladin, classPriest, classMage], 80, dungeonDifficulty: difficulty);
        assert(party.runUntil(() => party.find(intro) !is null, 5.seconds));
        if (!difficulty)
            quellBlade(party);
        party.moveHeroes(foyer);
        auto hostess = party.the(intro);
        party.placeHero(0, hostess.position);
        party.gossip(hostess, [difficulty ? 1u : 0u]);
        assert(party.runUntil(() => party.ask(stage) != 0, 3.seconds),
            "gossip with the expedition leader did not start the introduction");
        party.moveHeroes(chamber);
        for (uint round = 1; round <= 10; ++round)
        {
            assert(party.runUntil(() => party.ask(wave) == round, (round == 1 ? 300 : 27).seconds), party.savedData());
            if (round == 5 || round == 10)
            {
                const entry = round == 5 ? falric : marwyn;
                party.moveHeroes(spawnOf(halls, entry));
                auto commander = party.the(entry);
                party.engage(commander);
                party.fallTo(commander, 2);
                defeatCommander(party, commander, round, difficulty);
                party.moveHeroes(chamber);
            }
            else
            {
                uint killed;
                foreach (entry; spirits)
                    foreach (phantom; party.all(entry))
                    {
                        party.kill(phantom);
                        ++killed;
                    }
                assert(killed == (difficulty ? 5 : 4), "the spirit wave was incomplete");
            }
        }
        assert(party.doorOpen(197_341) && party.completedEncounters() == 3);

        const guardPost = spawnOf(halls, general);
        party.moveHeroes(guardPost);
        party.run(400.msecs);
        auto guard = party.the(general);
        party.engage(guard);
        party.hurtTo(guard, 95);
        party.moveHero(2, Position(guardPost.x - 22, guardPost.y, guardPost.z));
        const shield = difficulty ? 73_076 : 69_222;
        assert(party.runUntil(() => party.all(37_068).length == 3 && party.cast_(shield, guard.guid),
            23.seconds), format!"General cast refusal %s at %.1f yards, %s reflections\n%s"(
                guard.ai.castRefusal, Scene.distance(guard.position, party.hero(2).position),
                party.all(37_068).length, party.seen()));
        party.kill(guard);
        assert(party.runUntil(() => party.ask(progress) == 7, 4.seconds), party.savedData());

        party.moveHeroes(throne);
        party.giveQuest(24_500);
        party.enterTrigger(5605);
        assert(party.runUntil(() => party.find(guide) && party.find(king), 6.seconds), party.savedData());
        auto rescuer = party.the(guide);
        party.placeHero(0, rescuer.position);
        party.gossip(rescuer, [0]);
        party.stayWith = rescuer;
        party.pressing = false;
        foreach (checkpoint; 1 .. 5)
        {
            assert(party.runUntil(() => party.ask(barrier) == checkpoint && party.objects(wall).length,
                44.seconds), party.savedData());
            uint removed;
            foreach (entry; trackers)
                foreach (foe; party.all(entry))
                {
                    party.kill(foe);
                    ++removed;
                }
            assert(removed >= 3 + checkpoint);
            assert(party.runUntil(() => !party.objects(wall).length, 10.seconds), party.savedData());
        }
        assert(party.runUntil(() => party.completedEncounters() == 7 && party.ask(progress) == 15,
            35.seconds), party.savedData());
        assert(party.questState(24_500) == QuestState.complete, "the escape did not complete Jaina's quest");
        party.stayWith = null;
        party.moveHeroes(escape);
        auto box = party.objects(difficulty ? 202_336 : 201_710)[0];
        party.placeHero(0, box.position);
        const targets = SpellTargets(mask: TargetFlags.gameObject, gameObject: box.guid);
        const packet = ClientCastSpell(1, 3365, 0, targets).encode();
        party.heroes[0].write(packet.opcode, packet.body_);
        assert(party.runUntil(() => box.loot !is null && box.loot.items.length, 5.seconds),
            "the gunship's captain's chest stayed shut");
        party.reload();
        assert(party.completedEncounters() == 7 && party.ask(progress) == 15, party.savedData());
    }

    private void quellBlade(Scene party)
    {
        import dmangos.world.session.packets : ClientGuid;

        enum uint quest = 24_480, blade = 37_158;
        party.giveQuest(quest);
        party.castTriggered(0, 70_013, party.hero(0).guid);
        party.enterTrigger(5689);
        party.enterTrigger(5660);
        assert(party.runUntil(() => party.find(blade) && !(party.the(blade).values.unitFlags & UnitFlag.immuneToPlayer),
                9.seconds), "Quel'Delar did not animate at the altar");
        auto weapon = party.the(blade);
        party.placeHero(0, weapon.position);
        party.engage(weapon);
        party.kill(weapon);
        assert(!weapon.alive, party.seen());
        assert(weapon.loot !is null && weapon.loot.items.length == 1 && weapon.loot.items[0].itemId == 50_254,
            "Quel'Delar did not drop the subdued sword");
        party.heroes[0].write(Opcode.CMSG_LOOT, ClientGuid(weapon.guid));
        party.listen();
        party.heroes[0].write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, [cast(ubyte)0]);
        assert(party.runUntil(() => party.questState(quest) == QuestState.complete && party.cast_(73_036), 4.seconds),
            "defeating Quel'Delar and looting the sword did not complete the quest\n" ~ party.seen());
    }

    private void defeatCommander(Scene party, Creature leader, uint round, ubyte difficulty)
    {
        assert(!(leader.values.unitFlags & UnitFlag.immuneToPlayer));
        if (round == 5)
        {
            party.hurtTo(leader, 64);
            assert(party.runUntil(() => party.cast_(72_395, leader.guid)
                && party.cast_(difficulty ? 72_452 : 72_435, leader.guid),
                22.seconds), party.seen());
        }
        else
            assert(party.runUntil(() => party.heroes.canFind!(hero =>
                hero.session.character.state.auras.find(difficulty ? 72_369 : 72_368)), 16.seconds), party.seen());
        party.kill(leader);
        const done = round == 5 ? 2 : 3;
        assert(party.runUntil(() => party.completedEncounters() == done && party.ask(progress) == (done == 2 ? 1 : 3),
            4.seconds), party.savedData());
    }
}
