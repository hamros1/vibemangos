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

    unittest
    {
        import dmangos.grid : cellKeyAt;
        import dmangos.protocol.opcodes : Opcode;
        import dmangos.protocol.packet : ClientGuid;
        import dmangos.scripting : UnitFlag;
        import dmangos.world.events.wintergrasp : savedWintergrasp, wintergraspSaveId;

        if (!haveRealData())
            return;

        enum uint warning = 65_124, warderEntry = 34_015;
        enum uint banish = UnitFlag.notAttackable | UnitFlag.uninteractible | UnitFlag.stunned;
        auto raid = new Scene(vault, spawnOf(vault, archavon), [classWarrior, classPaladin], 80, cluster: true);
        auto rock = raid.the(archavon);
        const stormRoom = spawnOf(vault, emalon);
        raid.map.loadCell(cellKeyAt(stormRoom.x, stormRoom.y));
        auto storm = raid.the(emalon);
        const warderRoom = spawnOf(vault, warderEntry);
        raid.map.loadCell(cellKeyAt(warderRoom.x, warderRoom.y));
        auto warder = raid.the(warderEntry);
        const warderFlags = warder.values.unitFlags;
        raid.engage(rock);
        raid.run(1.seconds);

        void battleIn(uint secondsUntil, bool active)
        {
            auto state = raid.w.context.worldPvp.state.dup;
            state.wintergrasp.until = raid.w.context.unixTime + secondsUntil;
            state.wintergrasp.battling = active;
            raid.w.context.worldPvp.heard(state);
            raid.w.db.saveWorldState(wintergraspSaveId, savedWintergrasp(state.wintergrasp));
        }

        battleIn(902, active: false);
        raid.run(1.seconds);
        assert(!raid.hero().auras.find(warning) && !(storm.values.unitFlags & banish));
        battleIn(900, active: false);
        assert(raid.runUntil(() => raid.hero().auras.find(warning) !is null && raid.hero(1).auras.find(warning) !is null,
            2.seconds), "the native warning should reach both players at fifteen minutes");
        assert(!(storm.values.unitFlags & banish), "a warning leaves the idle boss attackable");

        battleIn(603, active: false);
        raid.run(1.seconds);
        assert(!(storm.values.unitFlags & banish), "the idle watcher remains open more than ten minutes out");
        battleIn(600, active: false);
        assert(raid.runUntil(() => (storm.values.unitFlags & banish) == banish, 2.seconds));
        assert((warder.values.unitFlags & banish) == banish, "the warders banish alongside their bosses");
        assert(rock.ai.inCombat && !(rock.values.unitFlags & banish), "a fight already under way may finish");
        raid.moveHeroes(storm.position);
        rock.ai.evadeWithLinked();
        assert(raid.runUntil(() => (rock.values.unitFlags & banish) == banish, 2.seconds),
            "the watcher banishes once it is out of combat");
        raid.heroes[0].write(Opcode.CMSG_ATTACKSWING, ClientGuid(storm.guid));
        raid.run(1.seconds);
        assert(!storm.ai.inCombat, "an idle boss cannot be pulled during the banish");

        battleIn(1_200, active: true);
        raid.restartAfterCrash();
        assert(raid.w.context.worldPvp.state.wintergrasp.battling, "Wintergrasp published the battle kept in the database");
        storm = raid.the(emalon);
        raid.map.loadCell(cellKeyAt(warderRoom.x, warderRoom.y));
        assert(raid.runUntil(() => (storm.values.unitFlags & banish) == banish, 2.seconds),
            "the restored copy follows the active battle");
        assert(!raid.hero().auras.find(warning), "the warning is gone during battle");

        battleIn(8_000, active: false);
        assert(raid.runUntil(() => !(storm.values.unitFlags & banish), 2.seconds), "new fights are possible after battle");
        assert(raid.the(warderEntry).values.unitFlags == warderFlags, "the warder's original flags are restored");
        raid.engage(storm);
        assert(storm.ai.inCombat);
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
