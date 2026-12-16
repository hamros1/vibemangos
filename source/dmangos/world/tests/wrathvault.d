/// The four Vault encounters and their normal and large raid mechanics on real Wrath data.
module dmangos.world.tests.wrathvault;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : msecs, seconds;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classPaladin, classPriest, classWarrior, spawnOf;
    import std.algorithm.searching : canFind;

    private enum uint vault = 624, archavon = 31_125, emalon = 33_993, koralon = 35_013, toravon = 38_433;
    private enum uint tempest = 33_998, frozenOrb = 38_456;

    unittest
    {
        if (!haveRealData())
            return;
        clearVault(0);
        clearVault(1);
    }

    private void clearVault(ubyte mode)
    {
        auto raid = new Scene(vault, spawnOf(vault, archavon), [classWarrior, classPaladin, classPriest, classMage],
            80, raidDifficulty: mode);
        auto rock = raid.the(archavon);
        raid.engage(rock);
        assert(raid.runUntil(() => raid.cast_(mode ? 60_880 : 58_663, rock.guid) && raid.cast_(58_672), 42.seconds),
            raid.seen());
        assert(raid.heroes.canFind!(h => h.session.character.state.movement.transportGuid == rock.guid),
            "Archavon did not lift his target into the Impale seat");
        assert(raid.runUntil(() => raid.cast_(mode ? 60_882 : 58_666, rock.guid), 5.seconds), raid.seen());
        assert(raid.runUntil(() => !raid.heroes.canFind!(h =>
            h.session.character.state.movement.transportGuid == rock.guid), 12.seconds), "Impale kept its passenger");
        finish(raid, rock, 1);

        auto storm = next(raid, emalon);
        assert(raid.runUntil(() => raid.all(tempest).length == 4 && raid.cast_(64_218, storm.guid), 53.seconds),
            raid.seen());
        assert(raid.runUntil(() => raid.cast_(64_219), 26.seconds), "the overcharged minion never overloaded");
        assert(raid.runUntil(() => raid.all(tempest).length == 4, 8.seconds), "the spent Tempest Minion was not replaced");
        finish(raid, storm, 3);

        auto fire = next(raid, koralon);
        assert(raid.runUntil(() => raid.cast_(mode ? 67_328 : 66_665, fire.guid)
            && raid.cast_(mode ? 67_329 : 66_670, fire.guid) && raid.cast_(66_721, fire.guid), 27.seconds), raid.seen());
        assert(raid.runUntil(() => raid.cast_(mode ? 67_331 : 66_809, fire.guid)
            || raid.cast_(mode ? 67_333 : 66_765, fire.guid), 32.seconds), raid.seen());
        finish(raid, fire, 7);

        auto ice = next(raid, toravon);
        assert(raid.runUntil(() => raid.all(frozenOrb).length == (mode ? 3 : 1)
            && raid.cast_(mode ? 72_096 : 72_034, ice.guid) && raid.cast_(mode ? 72_097 : 72_082),
            30.seconds), raid.seen());
        finish(raid, ice, 15);
        assert(raid.runUntil(() => !raid.all(frozenOrb).length, 2.seconds), "Toravon's Frozen Orbs persisted after defeat");
        raid.reload();
        assert(raid.completedEncounters() == 15 && !raid.find(archavon) && !raid.find(toravon), raid.savedData());
    }

    private Creature next(Scene raid, uint kind)
    {
        raid.moveHeroes(spawnOf(vault, kind));
        raid.run(500.msecs);
        auto watcher = raid.the(kind);
        raid.engage(watcher);
        return watcher;
    }

    private void finish(Scene raid, Creature watcher, uint mask)
    {
        raid.kill(watcher);
        assert(raid.runUntil(() => raid.completedEncounters() == mask, 4.seconds), raid.savedData());
        assert(watcher.loot !is null && watcher.loot.items.length, "a Vault watcher did not yield loot");
    }
}
