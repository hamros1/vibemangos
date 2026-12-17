/// Azjol-Nerub's watchers, the webbed tunnels, and the buried king on 3.3.5a data.
module dmangos.world.tests.wrathazjolnerub;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : UnitFlag, msecs, seconds, tag;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classPaladin, classPriest, spawnOf;
    import std.format : format;
    import std.algorithm.searching : all, canFind;

    private enum uint azjol = 601, krikthir = 28_684, hadronox = 28_921, anubarak = 29_120;
    private enum uint crusher = 28_922;
    private immutable Position crusherPost = Position(529.69, 547.13, 731.92);
    private enum uint gashra = 28_730, webWrap = 28_619, impale = 29_184;
    private enum uint webbed = tag!"azjol.hadronox_gates_webbed";
    private enum uint[3] defenders = [29_216, 29_217, 29_213];

    unittest
    {
        if (!haveRealData())
            return;
        clearAzjol(0);
        clearAzjol(1);
    }

    private void clearAzjol(ubyte difficulty)
    {
        const ledge = Position(531, 694, 776.2f, 4.7f); // (out of the sight of the three packs)
        auto party = new Scene(azjol, ledge, [classPaladin, classPriest, classMage], 80, dungeonDifficulty: difficulty);
        party.clear(ledge, 16, [krikthir, 28_729, gashra, 28_731]);
        assert(party.runUntil(() => party.find(gashra) !is null, 5.seconds), "the watcher packs did not spawn");
        auto watch = party.the(gashra);
        party.engage(watch);
        assert(party.runUntil(() => party.find(webWrap) !is null && party.cast_(52_086, watch.guid), 21.seconds),
            party.seen());
        assert(party.heroes.canFind!(hero => hero.session.character.state.auras.find(52_087)));
        foreach (prison; party.all(webWrap))
            party.kill(prison);
        assert(party.runUntil(() => !party.heroes.canFind!(hero => hero.session.character.state.auras.find(52_087)),
            3.seconds), "the web wrap did not release its prisoner");
        auto gatewatcher = party.the(krikthir);
        foreach (guard; party.all(28_732) ~ party.all(28_734))
            if (guard.ai.inCombat)
                party.kill(guard);
        assert(!party.the(28_729).ai.inCombat || !party.the(28_731).ai.inCombat, "all three packs came at once");
        party.kill(watch);
        static immutable uint[2] others = [28_729, 28_731];
        assert(party.runUntil(() => others[].canFind!(entry => party.the(entry).ai.inCombat), 6.seconds),
            "a pack's death did not bring the next one");
        assert(!gatewatcher.ai.inCombat, "Krik'thir came before his time");
        assert(party.runUntil(() => others[].all!(entry => party.the(entry).ai.inCombat), 62.seconds),
            "the last pack was not sent after a minute");
        assert(party.runUntil(() => gatewatcher.ai.inCombat, 205.seconds), "Krik'thir never came himself");
        gatewatcher = pull(party, krikthir);
        party.fallTo(gatewatcher, 2);
        assert(party.runUntil(() => party.cast_(52_586, gatewatcher.guid), 9.seconds), party.seen());
        party.kill(gatewatcher);
        waitMask(party, 1);
        assert(party.runUntil(() => party.doorOpen(192_395), 3.seconds), "Krik'thir's gate did not open");

        auto spider = party.the(hadronox);
        assert(party.all(crusher).length == 1, format!"%s Crushers guard the doors"(party.all(crusher).length));
        party.moveHeroes(crusherPost);
        party.engage(party.the(crusher));
        assert(party.runUntil(() => party.all(crusher).length == 3, 5.seconds), "the other two packs did not come");
        party.pressing = false;
        while (party.all(crusher).length)
            party.kill(party.all(crusher)[0]);
        assert(party.runUntil(() => party.ask(webbed) != 0 && party.cast_(53_177, spider.guid), 70.seconds),
            party.seen());
        party.engage(spider);
        party.stayWith = spider;
        assert(party.runUntil(() => party.cast_(difficulty ? 59_417 : 53_030, spider.guid), 16.seconds), party.seen());
        party.kill(spider);
        party.stayWith = null;
        party.pressing = true;
        waitMask(party, 3);

        auto king = pull(party, anubarak);
        assert(party.runUntil(() => !party.doorOpen(192_396) && party.cast_(59_433, king.guid), 12.seconds),
            party.seen());
        foreach (i, threshold; [72u, 47u, 22u])
        {
            party.hurtTo(king, threshold);
            assert(party.runUntil(() => party.all(defenders[i]).length == 2 && party.find(impale),
                8.seconds), party.seen());
            assert(king.values.unitFlags & UnitFlag.immuneToPlayer);
            foreach (defender; party.all(defenders[i]))
                party.kill(defender);
            assert(party.runUntil(() => !(king.values.unitFlags & UnitFlag.immuneToPlayer), 5.seconds),
                "Anub'arak remained buried after his defenders died");
        }
        party.kill(king);
        waitMask(party, 7);
        assert(party.runUntil(() => party.doorOpen(192_396), 3.seconds), "the king's chamber stayed sealed");
        assert(king.loot !is null && king.loot.items.length, "Anub'arak's corpse had no loot");
        party.reload();
        assert(party.completedEncounters() == 7 && party.doorOpen(192_396), party.savedData());
    }

    private Creature pull(Scene party, uint entry)
    {
        party.moveHeroes(spawnOf(azjol, entry));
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
