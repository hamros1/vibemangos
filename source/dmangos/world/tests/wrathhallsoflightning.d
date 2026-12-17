/// Fresh Wrath copies of the Halls of Lightning and their four encounter transitions.
module dmangos.world.tests.wrathhallsoflightning;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : UnitFlag, msecs, seconds;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classPaladin, classPriest, spawnOf;

    private enum uint halls = 602, bjarngrim = 28_586, volkhan = 28_587, ionar = 28_546, loken = 28_923;
    private enum uint molten = 28_695, brittle = 28_681, spark = 28_926;

    unittest
    {
        if (!haveRealData())
            return;
        clearHalls(0);
        clearHalls(1);
    }

    private void clearHalls(ubyte difficulty)
    {
        auto party = new Scene(halls, spawnOf(halls, bjarngrim), [classPaladin, classPriest, classMage],
            80, dungeonDifficulty: difficulty);
        auto general = pull(party, bjarngrim);
        party.fallTo(general, 2);
        foreach (stance; [53_792u, 53_790, 53_791])
            assert(party.runUntil(() => general.auras.find(stance) !is null, 22.seconds), party.seen());
        party.kill(general);
        waitMask(party, 1);

        auto smith = pull(party, volkhan);
        foreach (i, threshold; [78u, 58u, 38u])
        {
            party.hurtTo(smith, threshold);
            assert(party.runUntil(() => party.all(molten).length == (i + 1) * 2, (i ? 42 : 20).seconds), party.seen());
            foreach (golem; party.all(molten))
                if (golem.template_.entry != brittle)
                {
                    party.kill(golem);
                    assert(golem.alive && golem.template_.entry == brittle, "a molten golem died without cooling");
                }
            party.run(2.seconds);
        }
        party.hurtTo(smith, 23);
        assert(party.runUntil(() => !party.find(molten) && (party.cast_(52_429) || party.cast_(59_527)),
            12.seconds), "the brittle golems did not shatter " ~ party.seen());
        party.kill(smith);
        waitMask(party, 3);

        auto storm = pull(party, ionar);
        const home = storm.position;
        assert(party.runUntil(() => party.cast_(52_658, storm.guid), 12.seconds), party.seen());
        party.hurtTo(storm, 48);
        assert(party.runUntil(() => party.all(spark).length == 5, 6.seconds), party.seen());
        assert(!party.map.questSpawnVisible(party.hero(0), storm.guid));
        assert(party.runUntil(() => !party.find(spark) && party.map.questSpawnVisible(party.hero(0), storm.guid),
            27.seconds), "Ionar did not reform after recalling his sparks");
        assert(Scene.distance(storm.position, home) < 30 && !(storm.values.unitFlags & UnitFlag.immuneToPlayer));
        party.kill(storm);
        waitMask(party, 7);

        auto keeper = pull(party, loken);
        assert(party.runUntil(() => party.wears(keeper, 52_961) && party.cast_(52_942, keeper.guid),
            8.seconds), party.seen());
        assert(party.runUntil(() => party.cast_(52_960, keeper.guid) && !party.wears(keeper, 52_961),
            22.seconds), party.seen());
        assert(party.runUntil(() => party.wears(keeper, 52_961), 8.seconds),
            "Loken's shockwave did not resume after Lightning Nova");
        party.kill(keeper);
        waitMask(party, 15);
        assert(keeper.loot !is null && keeper.loot.items.length);
        party.reload();
        assert(party.completedEncounters() == 15, party.savedData());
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
