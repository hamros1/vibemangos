/// The Halls of Stone kills, Tribunal escort and chest in both Wrath difficulties.
module dmangos.world.tests.wrathhallsofstone;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.protocol.spell : ClientCastSpell;
    import dmangos.scripting : UnitFlag, msecs, seconds, tag;
    import dmangos.world.creatures.creature : Creature, TempSpawnType;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classPaladin, classPriest, spawnOf;

    private enum uint halls = 599, krystallus = 27_977, maiden = 27_975, sjonnir = 27_978, brann = 28_070;
    private enum uint protector = 27_983, stormcaller = 27_984, custodian = 27_985;
    private enum uint tribunal = tag!"halls_of_stone.tribunal_state", wave = tag!"halls_of_stone.tribunal_wave";
    private immutable Position console = Position(894.825, 330.104, 203.714);
    private immutable Position[2] approaches = [Position(946.99, 397.02, 208.37), Position(960.75, 382.94, 208.37)];

    unittest
    {
        if (!haveRealData())
            return;
        clearHalls(0);
        clearHalls(1);
    }

    private void clearHalls(ubyte difficulty)
    {
        auto party = new Scene(halls, spawnOf(halls, krystallus), [classPaladin, classPriest, classMage],
            80, dungeonDifficulty: difficulty);
        auto giant = pull(party, krystallus);
        party.fallTo(giant, 2);
        assert(party.runUntil(() => party.cast_(50_827, giant.guid), 27.seconds), party.seen());
        assert(party.runUntil(() => party.hero(0).auras.find(50_812) !is null, 4.seconds), party.seen());
        assert(party.runUntil(() => party.cast_(50_811) && !party.hero(0).auras.find(50_812), 6.seconds), party.seen());
        party.kill(giant);
        waitMask(party, 1);

        auto muse = pull(party, maiden);
        assert(party.runUntil(() => party.cast_(50_760, muse.guid), 17.seconds), party.seen());
        party.kill(muse);
        waitMask(party, 3);

        party.moveHeroes(spawnOf(halls, brann));
        party.run(400.msecs);
        auto guide = party.the(brann);
        party.gossip(guide, [0]);
        party.stayWith = guide;
        party.stayWithin = 14;
        party.pressing = false;
        assert(party.runUntil(() => party.ask(tribunal) == 2, 110.seconds), "Brann did not reach the Tribunal console");
        party.stayWith = null;
        party.pressing = true;
        party.moveHeroes(console);
        party.moveHeroes(guide.position);
        party.gossip(guide, [0]);
        assert(party.ask(tribunal) == 3);
        foreach (i; 0 .. 13)
        {
            party.moveHeroes(approaches[i & 1]);
            assert(party.runUntil(() => party.ask(wave) == i + 1, 10.seconds), party.savedData());
            uint stopped;
            foreach (entry; [protector, stormcaller, custodian])
                foreach (foe; party.all(entry))
                    if (foe.summon.type == TempSpawnType.dead)
                    {
                        party.kill(foe);
                        ++stopped;
                    }
            assert(stopped > 0);
        }
        assert(party.runUntil(() => party.ask(tribunal) == 4 && party.completedEncounters() == 7, 8.seconds),
            party.savedData());
        assert(guide.alive && party.cast_(50_988), "the Tribunal did not fire while Brann worked");
        party.moveHeroes(console);
        const box = difficulty ? 193_996 : 190_586;
        auto chest = party.objects(box)[0];
        party.placeHero(0, chest.position);
        const request = ClientCastSpell(1, 6247, 0, SpellTargets(mask: TargetFlags.gameObject, gameObject: chest.guid)).encode();
        party.heroes[0].write(request.opcode, request.body_);
        assert(party.runUntil(() => chest.loot !is null && chest.loot.items.length != 0, 4.seconds),
            "the Tribunal's reward did not open");

        auto shaper = pull(party, sjonnir);
        assert(!(shaper.values.unitFlags & UnitFlag.immuneToPlayer));
        assert(party.runUntil(() => party.find(27_982) !is null && party.cast_(50_830, shaper.guid), 12.seconds),
            party.seen());
        party.hurtTo(shaper, 70);
        assert(party.runUntil(() => party.find(27_979) !is null, 12.seconds), party.seen());
        party.hurtTo(shaper, 47);
        assert(party.runUntil(() => party.all(27_981).length == 2, 15.seconds), "Sjonnir did not summon both oozes");
        const oozes = party.all(27_981);
        if (!party.runUntil(() => party.find(28_165) !is null, 25.seconds))
        {
            import std.format : format;
            assert(false, format!"oozes did not merge: %s (%s), %s (%s); boss %s"(
                oozes[0].position, oozes[0].alive, oozes[1].position, oozes[1].alive, shaper.position));
        }
        party.hurtTo(shaper, 17);
        assert(party.runUntil(() => party.find(27_980) !is null && shaper.auras.find(28_747), 12.seconds), party.seen());
        party.kill(shaper);
        waitMask(party, 15);
        assert(shaper.loot !is null && shaper.loot.items.length);
        party.reload();
        assert(party.completedEncounters() == 15 && party.ask(tribunal) == 4, party.savedData());
    }

    private Creature pull(Scene party, uint entry)
    {
        party.moveHeroes(spawnOf(halls, entry));
        party.run(400.msecs);
        auto boss = party.the(entry);
        party.engage(boss);
        return boss;
    }

    private void waitMask(Scene party, uint mask)
    {
        assert(party.runUntil(() => party.completedEncounters() == mask, 4.seconds), party.savedData());
    }
}
