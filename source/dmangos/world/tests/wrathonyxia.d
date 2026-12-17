/// The two level-80 Onyxia modes, including the air wave, lair guards and the return to ground combat.
module dmangos.world.tests.wrathonyxia;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.content.onyxia : OnyxiaData, npcOnyxia, npcOnyxianLairGuard, npcOnyxiaWhelp;
    import dmangos.scripting : EncounterState, seconds;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classPaladin, classPriest, classWarrior, spawnOf;
    import std.format : format;

    private enum uint lair = 249;

    unittest
    {
        if (!haveRealData())
            return;
        defeatOnyxia(0);
        defeatOnyxia(1);
    }

    private void defeatOnyxia(ubyte mode)
    {
        auto raid = new Scene(lair, spawnOf(lair, npcOnyxia), [classWarrior, classPaladin, classPriest, classMage],
            80, raidDifficulty: mode);
        auto dragon = raid.the(npcOnyxia);
        raid.engage(dragon);
        assert(raid.runUntil(() => raid.cast_(68_868, dragon.guid) && raid.cast_(mode ? 69_286 : 68_867, dragon.guid),
            34.seconds), raid.seen());
        raid.hurtTo(dragon, 63);
        const whelps = mode ? 40 : 20;
        assert(raid.runUntil(() => raid.ask(OnyxiaData.onyxia) == OnyxiaData.liftoff
            && raid.all(npcOnyxiaWhelp).length >= whelps && raid.find(npcOnyxianLairGuard), 75.seconds),
            format!"expected %s whelps, saw %s. %s"(whelps, raid.all(npcOnyxiaWhelp).length, raid.seen()));
        auto guard = raid.the(npcOnyxianLairGuard);
        raid.engage(guard);
        assert(raid.runUntil(() => raid.cast_(mode ? 68_964 : 68_959, guard.guid) && raid.cast_(68_958, guard.guid)
            && raid.cast_(mode ? 68_926 : 18_392, dragon.guid), 39.seconds), raid.seen());
        if (mode)
        {
            raid.restartAfterCrash();
            dragon = raid.the(npcOnyxia);
            guard = raid.the(npcOnyxianLairGuard);
            assert(raid.ask(OnyxiaData.onyxia) == OnyxiaData.liftoff && raid.healthOf(dragon) < 70,
                "the checkpoint did not recover the airborne fight with its guard");
        }
        raid.kill(guard);
        raid.hurtTo(dragon, 38);
        assert(raid.runUntil(() => raid.cast_(18_431, dragon.guid) && raid.ask(OnyxiaData.onyxia)
            == EncounterState.inProgress, 24.seconds), raid.seen());
        raid.kill(dragon);
        assert(raid.runUntil(() => raid.completedEncounters() == 1, 4.seconds), raid.savedData());
        if (!mode) // (the other raid's server crashed in between)
            assert(raid.earned(4402) && !raid.earned(4403), "More Dots!, and not Many Whelps!, was to be earned");
        assert(dragon.loot !is null && dragon.loot.items.length, "Onyxia did not yield her level-80 loot");
        raid.reload();
        assert(raid.ask(OnyxiaData.onyxia) == EncounterState.done && raid.completedEncounters() == 1, raid.savedData());
    }
}
