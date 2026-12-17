/// Northrend's heroic dungeons: what a fight must be like for its achievement, and the lock a boss's death sets.
module dmangos.world.tests.wrathdungeonfeats;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : msecs, seconds;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classPaladin, classPriest, spawnOf;

    unittest
    {
        if (!haveRealData())
            return;
        watchHimDie();
        elders();
        oculusLock();
        moorabi();
    }

    private Scene heroic(uint map, uint boss, out Creature foe)
    {
        auto party = new Scene(map, spawnOf(map, boss), [classPaladin, classPriest, classMage], 80,
            dungeonDifficulty: 1);
        party.run(400.msecs);
        foe = party.the(boss);
        party.engage(foe);
        party.run(400.msecs);
        return party;
    }

    private bool locked(Scene party)
    {
        return party.w.context.dungeons.instances[party.instance].resetAt != 0;
    }

    /// Krik'thir dead with his three watchers alive, and dead after one of them.
    private void watchHimDie()
    {
        enum uint azjol = 601, krikthir = 28_684, gashra = 28_730, criterion = 4240;
        foreach (watcherDies; [false, true])
        {
            Creature keeper;
            auto party = heroic(azjol, krikthir, keeper);
            if (watcherDies)
                party.kill(party.the(gashra));
            assert(!locked(party), "the copy was locked before a boss died");
            party.kill(keeper);
            party.run(1.seconds);
            assert(party.criterion(0, criterion) == !watcherDies, "Watch Him Die was judged wrongly");
            assert(locked(party), "Krik'thir's death did not lock the heroic copy");
        }
    }

    /// Elder Nadox without a guardian killed, and Herald Volazj within his two minutes.
    private void elders()
    {
        enum uint kahet = 619;
        Creature elder;
        auto party = heroic(kahet, 29_309, elder);
        party.kill(elder);
        party.run(1.seconds);
        assert(party.criterion(0, 7317) == 1, "Respect Your Elders did not count");
        assert(locked(party), "Nadox's death did not lock the heroic copy");

        Creature herald;
        party = heroic(kahet, 29_311, herald);
        party.kill(herald);
        party.run(1.seconds);
        assert(party.criterion(0, 7133) == 1, "Volazj's Quick Demise did not count");
    }

    private void oculusLock()
    {
        Creature drakos;
        auto party = heroic(578, 27_654, drakos);
        party.kill(drakos);
        party.run(1.seconds);
        assert(locked(party), "Drakos's death did not lock the heroic copy");
    }

    /// Moorabi dead before he turned, and after.
    private void moorabi()
    {
        enum uint gundrak = 604, troll = 29_305, transformation = 55_098;
        foreach (turned; [false, true])
        {
            Creature boss;
            auto party = heroic(gundrak, troll, boss);
            if (turned)
                assert(party.runUntil(() => boss.auras.find(transformation) !is null, 30.seconds), party.seen());
            party.kill(boss);
            party.run(1.seconds);
            assert(party.criterion(0, 7319) == !turned, "Less-rabi was judged wrongly");
        }
    }
}
