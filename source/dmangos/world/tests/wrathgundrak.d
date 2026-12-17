/// Gundrak's real altars and bridge, including the optional heroic boss.
module dmangos.world.tests.wrathgundrak;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : UnitFlag, msecs, seconds, tag;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classPaladin, classPriest, spawnOf;
    import std.algorithm.searching : canFind;

    private enum uint mapId = 604, slad = 29_304, moorabi = 29_305, galdarah = 29_306, colossus = 29_307;
    private enum uint elemental = 29_573, eck = 29_932, dweller = 29_920;
    private enum uint offerings = tag!"gundrak.bridge_altars";
    private immutable Position den = Position(1643.88, 936.28, 107.20);
    private immutable Position[9] dwellerPositions = [Position(1651.26, 936.46, 107.28), Position(1643.20, 943.62, 107.28),
        Position(1644.73, 936.47, 107.29), Position(1705.06, 932.76, 116.67), Position(1701.37, 953.04, 115.92),
        Position(1712.55, 947.90, 116.98), Position(1730.20, 947.69, 116.21), Position(1751.98, 967.36, 115.96),
        Position(1730.49, 972.95, 116.20)];

    unittest
    {
        if (!haveRealData())
            return;
        clearGundrak(0);
        clearGundrak(1);
    }

    private void clearGundrak(ubyte difficulty)
    {
        auto party = new Scene(mapId, spawnOf(mapId, slad), [classPaladin, classPriest, classMage],
            80, dungeonDifficulty: difficulty);
        auto snakeLord = pull(party, slad);
        party.fallTo(snakeLord, 2);
        assert(!party.find(29_680) && !party.find(29_713), "Slad'ran's snakes came before he was hurt");
        party.hurtTo(snakeLord, 88);
        assert(party.runUntil(() => party.find(29_680) !is null, 3.seconds) && !party.find(29_713), party.seen());
        party.hurtTo(snakeLord, 72);
        party.run(3.seconds);
        assert((party.find(29_713) !is null) == (difficulty != 0), "the constrictors came at the wrong time");
        party.hurtTo(snakeLord, 48);
        assert(party.runUntil(() => party.find(29_713) && party.cast_(55_081, snakeLord.guid), 19.seconds), party.seen());
        party.kill(snakeLord);
        waitMask(party, 1);
        offer(party, 192_518, 1);

        auto stone = pull(party, colossus);
        assert(stone.auras.find(difficulty ? 59_454 : 54_715) !is null, "the Colossus does not wear Mortal Strikes");
        party.hurtTo(stone, 48);
        assert(party.runUntil(() => party.find(elemental) && (stone.values.unitFlags & UnitFlag.immuneToPlayer),
            6.seconds), party.seen());
        party.hurtTo(party.the(elemental), 48);
        assert(party.runUntil(() => !party.find(elemental) && !(stone.values.unitFlags & UnitFlag.immuneToPlayer),
            5.seconds), "the first elemental did not merge back into the colossus");
        party.hurtTo(stone, 4);
        assert(party.runUntil(() => party.find(elemental) !is null, 5.seconds), party.seen());
        auto finalElemental = party.the(elemental);
        party.kill(finalElemental);
        waitMask(party, 3);
        assert(finalElemental.loot !is null && finalElemental.loot.items.length);
        offer(party, 192_520, 3);

        auto mammoth = pull(party, moorabi);
        assert(party.runUntil(() => mammoth.auras.find(55_098) !is null, 20.seconds), party.seen());
        party.hurtTo(mammoth, 50);
        assert(party.runUntil(() => mammoth.auras.find(55_096) !is null, 4.seconds), "Mojo Frenzy hastened nothing");
        party.kill(mammoth);
        waitMask(party, 7);
        offer(party, 192_519, 7);

        if (difficulty)
        {
            uint killed;
            foreach (at; dwellerPositions)
            {
                party.moveHeroes(at);
                party.run(400.msecs);
                foreach (creature; party.all(dweller))
                {
                    party.kill(creature);
                    if (!creature.alive)
                        ++killed;
                }
            }
            assert(killed == 9, "did not kill all nine of Gundrak's Ruins Dwellers");
            party.moveHeroes(den);
            assert(party.runUntil(() => party.find(eck) !is null, 5.seconds), "Eck did not emerge after the Ruins Dwellers");
            auto amphibian = party.the(eck);
            party.engage(amphibian);
            assert(party.runUntil(() => party.cast_(55_814, amphibian.guid), 13.seconds), party.seen());
            assert(party.runUntil(() => party.said(30_727), 79.seconds) && !amphibian.auras.find(55_816), party.seen());
            assert(party.runUntil(() => amphibian.auras.find(55_816) !is null, 16.seconds), "Eck did not go berserk");
            party.kill(amphibian);
            waitMask(party, 15);
        }

        auto rhino = pull(party, galdarah);
        assert(!(rhino.values.unitFlags & UnitFlag.immuneToPlayer));
        assert(party.runUntil(() => party.cast_(55_250, rhino.guid), 10.seconds), party.seen());
        assert(party.runUntil(() => rhino.auras.find(55_297) !is null, 18.seconds), party.seen());
        assert(party.runUntil(() => party.heroes.canFind!(hero =>
            hero.session.character.state.movement.transportGuid == rhino.guid), 16.seconds), party.seen());
        assert(party.runUntil(() => !party.heroes.canFind!(hero =>
            hero.session.character.state.movement.transportGuid == rhino.guid), 6.seconds), "Gal'darah retained his victim");
        party.kill(rhino);
        const done = difficulty ? 31 : 15;
        waitMask(party, done);
        assert(rhino.loot !is null && rhino.loot.items.length);
        party.reload();
        assert(party.completedEncounters() == done && party.ask(offerings) == 7, party.savedData());
    }

    private void offer(Scene party, uint entry, uint mask)
    {
        auto altar = party.objects(entry)[0];
        party.moveHeroes(altar.position);
        party.run(300.msecs);
        party.use(altar);
        assert(party.runUntil(() => party.ask(offerings) == mask, 4.seconds), party.savedData());
    }

    private Creature pull(Scene party, uint entry)
    {
        party.moveHeroes(spawnOf(mapId, entry));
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
