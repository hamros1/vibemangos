/// The Obsidian Sanctum's two raid sizes, actual twilight phasing, and three-drake loot on Wrath data.
module dmangos.world.tests.wrathobsidian;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : EncounterState, msecs, seconds, tag;
    import dmangos.world.objects.gameobject : GameObject;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classPaladin, classPriest, classWarrior, spawnOf;
    import std.algorithm.searching : canFind;
    import std.algorithm.iteration : map;
    import std.array : array;
    import std.format : format;

    private enum uint mapId = 615, boss = 28_860, tenebron = 30_452, shadron = 30_451, vesperon = 30_449;
    private enum uint disciple = 31_218, tidalFire = 30_616, egg = 31_204, whelp = 31_214;
    private enum uint entry = 193_988, leave = 193_989, shift = 57_620, residue = 61_885;
    private enum uint state = tag!"obsidian.sartharion", tier = tag!"obsidian.drakes";
    private immutable Position altarPortal = Position(3246.47f, 515.27f, 58.62f);
    private immutable Position shadronPortal = Position(3383.81f, 532.52f, 96.97f);

    unittest
    {
        if (!haveRealData())
            return;
        clearDrakesFirst();
        pullWithThreeDrakes();
    }

    private GameObject portalAt(Scene raid, uint kind, Position at)
    {
        foreach (portal; raid.objects(kind))
            if (portal.position.distanceSq2d(at) < 4)
                return portal;
        assert(false, "the twilight portal's placement is absent");
    }

    private void enterTwilight(Scene raid, Position at)
    {
        auto portal = portalAt(raid, entry, at);
        raid.placeHero(0, portal.position);
        raid.use(portal);
        assert(raid.runUntil(() => raid.hero(0).phaseMask == 16 && raid.hero(0).auras.find(shift), 3.seconds),
            "the client could not cross through the twilight portal. " ~ raid.seen());
    }

    private void clearDrakesFirst()
    {
        auto raid = new Scene(mapId, spawnOf(mapId, shadron), [classWarrior, classPaladin, classMage], 80);
        auto guard = raid.the(shadron);
        raid.engage(guard);
        raid.fallTo(guard, 2);
        assert(raid.runUntil(() => raid.find(disciple) && raid.cast_(57_835, guard.guid), 26.seconds), raid.seen());
        auto acolyte = raid.the(disciple);
        assert(!raid.map.seesObject(raid.hero(0).guid, acolyte.guid), "the disciple was visible from the physical realm");
        enterTwilight(raid, shadronPortal);
        assert(raid.runUntil(() => raid.map.seesObject(raid.hero(0).guid, acolyte.guid), 3.seconds),
            "the shifted player could not see Shadron's disciple");
        raid.placeHero(0, acolyte.position);
        raid.kill(acolyte);
        assert(raid.runUntil(() => raid.hero(0).phaseMask == 1 && raid.hero(0).auras.find(residue), 4.seconds),
            "killing the disciple did not return the player with Twilight Residue");
        assert(guard.auras.find(57_835) is null, "Shadron kept the disciple's protection");
        raid.placeHero(0, guard.position);
        raid.kill(guard);
        foreach (id; [tenebron, vesperon])
        {
            raid.moveHeroes(spawnOf(mapId, id));
            raid.run(400.msecs);
            raid.kill(raid.the(id));
            raid.run(400.msecs);
        }
        raid.reload();
        raid.moveHeroes(spawnOf(mapId, boss));
        raid.run(1.seconds);
        auto dragon = raid.the(boss);
        raid.engage(dragon);
        assert(raid.runUntil(() => raid.cast_(56_908, dragon.guid) && raid.find(tidalFire), 40.seconds), raid.seen());
        assert(!raid.find(tenebron) && !raid.find(shadron) && !raid.find(vesperon), "a defeated drake still aided Sartharion");
        raid.kill(dragon);
        assert(raid.runUntil(() => raid.ask(state) == EncounterState.done && (raid.completedEncounters() & 8), 3.seconds),
            raid.savedData());
        assert(!raid.earned(2049), "Twilight Assist without a drake");
        assert(dragon.loot !is null && !dragon.loot.items.canFind!(r => r.itemId == 43_986),
            "Sartharion awarded the drake mount on a zero-drake kill");
    }

    private void pullWithThreeDrakes()
    {
        auto raid = new Scene(mapId, spawnOf(mapId, boss), [classWarrior, classPaladin, classPriest, classMage],
            80, raidDifficulty: 1);
        auto dragon = raid.the(boss);
        raid.engage(dragon);
        assert(raid.ask(tier) == 3, "Sartharion did not count the three live drakes");
        assert(raid.runUntil(() => raid.cast_(58_956, dragon.guid) && raid.find(tidalFire), 36.seconds), raid.seen());
        const fire = raid.the(tidalFire);
        const start = fire.position.x;
        assert(raid.runUntil(() => fire.alive && fire.position.x != start, 8.seconds), "a flame wall never crossed the platform");
        assert(raid.runUntil(() => raid.find(egg) !is null, 47.seconds), raid.seen());
        auto shell = raid.the(egg);
        enterTwilight(raid, altarPortal);
        raid.placeHero(0, shell.position);
        raid.kill(shell);
        assert(!shell.alive, "the raider could not destroy a twilight egg");
        auto returnGate = portalAt(raid, leave, altarPortal);
        raid.placeHero(0, returnGate.position);
        raid.use(returnGate);
        assert(raid.runUntil(() => raid.hero(0).phaseMask == 1, 3.seconds), "the twilight exit did not return the raider");
        assert(raid.runUntil(() => raid.find(whelp) && raid.cast_(60_708), 40.seconds), raid.seen());
        raid.moveHeroes(dragon.position);
        raid.kill(dragon);
        assert(raid.runUntil(() => raid.ask(state) == EncounterState.done && raid.completedEncounters() & 8, 3.seconds),
            raid.savedData());
        assert(raid.earned(2052) && raid.earned(2053) && raid.earned(2054), "three drakes earned no Twilight Zone");
        assert(dragon.loot !is null && dragon.loot.items.canFind!(r => r.itemId == 43_954),
            format!"the 25-player mount was absent. Boss %s, loot table %s, condition %s, items %s."(
                dragon.template_.entry, dragon.template_.lootId, raid.ask(tier),
                dragon.loot is null ? [] : dragon.loot.items.map!(r => r.itemId).array));
        raid.reload();
        assert(raid.ask(state) == EncounterState.done && raid.ask(tier) == 3, raid.savedData());
    }
}
