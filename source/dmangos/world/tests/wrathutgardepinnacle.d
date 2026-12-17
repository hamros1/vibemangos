/// The Pinnacle's altar, beasts, live harpoon item use and the boats on Wrath data.
module dmangos.world.tests.wrathutgardepinnacle;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : ObjectFlag, UnitFlag, msecs, seconds, tag;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classPaladin, classPriest, classWarrior, spawnOf;
    import std.algorithm.searching : canFind;

    private enum uint pinnacle = 575, svala = 26_668, palehoof = 26_687, skadi = 26_693, ymiron = 26_861;
    private enum uint novices = 27_281, harpooner = 26_692, harpoon = 37_372, stasis = 188_593;
    private enum uint window = tag!"pinnacle.harpoon_window";
    private enum uint[4] beasts = [26_683, 26_684, 26_685, 26_686];
    private immutable Position sphere = Position(238.52f, -460.83f, 105.48f, 0);
    private immutable Position launchBay = Position(485.0f, -513.0f, 105.9f, 0);

    unittest
    {
        if (!haveRealData())
            return;
        clearPinnacle(0);
        clearPinnacle(1);
    }

    private void clearPinnacle(ubyte difficulty)
    {
        auto party = new Scene(pinnacle, spawnOf(pinnacle, 29_281), [classWarrior, classPaladin, classPriest, classMage],
            80, dungeonDifficulty: difficulty);
        assert(party.runUntil(() => party.find(svala) && party.cast_(54_140), 14.seconds), party.seen());
        auto sword = party.the(svala);
        party.engage(sword);
        party.fallTo(sword, 3);
        party.hurtTo(sword, 47);
        assert(party.runUntil(() => party.all(novices).length == 3 && party.cast_(48_278), 5.seconds), party.seen());
        foreach (priest; party.all(novices))
            party.kill(priest);
        assert(party.runUntil(() => !party.heroes.canFind!(h => h.session.character.state.auras.find(48_278)),
            3.seconds), "the sacrificed character remained paralyzed");
        party.kill(sword);
        waitMask(party, 1);

        party.moveHeroes(sphere);
        party.run(400.msecs);
        auto device = party.objects(stasis)[0];
        party.placeHero(0, device.position);
        party.use(device);
        party.moveHeroes(spawnOf(pinnacle, palehoof));
        foreach (_; 0 .. (difficulty ? 4 : 2))
        {
            Creature beast;
            assert(party.runUntil(() {
                foreach (entry; beasts)
                    if ((beast = party.find(entry)) !is null)
                        return true;
                return false;
            }, 10.seconds), "the stasis generator did not release another beast");
            party.kill(beast);
        }
        auto keeper = party.the(palehoof);
        assert(party.runUntil(() => party.cast_(48_260, keeper.guid), 14.seconds), party.seen());
        party.kill(keeper);
        waitMask(party, 3);

        clearGauntlet(party);
        auto king = pull(party, ymiron);
        const changes = difficulty ? 4 : 2;
        foreach (i; 0 .. changes)
        {
            const before = party.castCount(48_307, king.guid);
            party.hurtTo(king, difficulty ? 79 - 20 * i : 65 - 33 * i);
            assert(party.runUntil(() => party.castCount(48_307, king.guid) > before, 9.seconds), party.seen());
            party.run(7.seconds);
        }
        party.kill(king);
        waitMask(party, 15);
        assert(king.loot !is null && king.loot.items.length, "Ymiron did not yield loot");
        party.moveHeroes(Position(445.06f, -325.52f, 100.95f, 0));
        assert(party.runUntil(() => party.doorOpen(192_174), 3.seconds), "Ymiron's defeat did not open the exit");
        party.reload();
        assert(party.completedEncounters() == 15, party.savedData());
    }

    private void clearGauntlet(Scene party)
    {
        auto rider = pull(party, skadi);
        assert(party.runUntil(() => party.ask(window) != 0, 30.seconds),
            "Skadi never reached the launchers. " ~ party.seen());
        assert(party.runUntil(() => party.find(harpooner) !is null, 4.seconds), "Skadi sent no harpooner. " ~ party.seen());
        auto supplier = party.the(harpooner);
        party.kill(supplier);
        assert(supplier.loot !is null && supplier.loot.items.canFind!(item => item.itemId == harpoon),
            "the Ymirjar Harpooner did not drop its harpoon");
        party.moveHeroes(launchBay);
        foreach (id; 192_175 .. 192_178)
        {
            auto launcher = party.objects(id)[0];
            party.placeHero(0, launcher.position);
            assert(party.useItemOn(harpoon, launcher, 51_355) == 0, "the client could not fire a raider's harpoon");
            assert(party.runUntil(() => (launcher.values.objectFlags & ObjectFlag.noInteract) != 0, 1.seconds),
                "using the harpoon item did not spend the launcher");
        }
        assert(party.runUntil(() => !party.ask(window) && !(rider.values.unitFlags & UnitFlag.immuneToPlayer),
            7.seconds), "three harpoons did not force Skadi to land");
        party.moveHeroes(rider.position);
        party.stayWith = rider;
        party.stayWithin = 2;
        assert(party.runUntil(() => party.cast_(50_234, rider.guid), 27.seconds), party.seen());
        party.kill(rider);
        party.stayWith = null;
        waitMask(party, 7);
        party.moveHeroes(Position(477.50f, -477.18f, 103.06f, 0));
        assert(party.runUntil(() => party.doorOpen(192_173), 3.seconds),
            "Skadi's defeat did not open the passage to Ymiron");
    }

    private Creature pull(Scene party, uint entry)
    {
        party.moveHeroes(spawnOf(pinnacle, entry));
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
