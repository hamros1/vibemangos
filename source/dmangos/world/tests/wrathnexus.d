/// The Nexus encounters and each containment sphere in the two client difficulties.
module dmangos.world.tests.wrathnexus;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : msecs, seconds, tag;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classPaladin, classPriest, classWarrior, spawnOf;
    import std.format : format;

    private enum uint nexus = 576, telestra = 26_731, anomalus = 26_763, ormorok = 26_794, keristrasza = 26_723;
    private enum uint commander = 26_796, kolurg = 26_798, rift = 26_918;
    private enum uint containment = tag!"nexus.used_spheres";
    private enum uint[3] echoes = [26_928, 26_929, 26_930];

    unittest
    {
        if (!haveRealData())
            return;
        clearNexus(0);
        clearNexus(1);
    }

    private void clearNexus(ubyte difficulty)
    {
        auto party = new Scene(nexus, spawnOf(nexus, difficulty ? commander : telestra),
            [classWarrior, classPaladin, classPriest, classMage], 80, dungeonDifficulty: difficulty);
        if (difficulty)
        {
            auto officer = party.the(commander);
            assert(party.runUntil(() => officer.template_.entry == kolurg, 5.seconds),
                "Alliance players saw no Horde commander");
            party.engage(officer);
            assert(party.runUntil(() => party.cast_(38_618, officer.guid), 18.seconds), party.seen());
            party.kill(officer);
            waitMask(party, 1);
        }

        auto magus = pull(party, telestra);
        party.fallTo(magus, 3);
        breakSplit(party, magus, 48);
        if (difficulty)
            breakSplit(party, magus, 13);
        party.kill(magus);
        waitMask(party, difficulty ? 3 : 1);

        auto anomaly = pull(party, anomalus);
        party.hurtTo(anomaly, 48);
        assert(party.runUntil(() => anomaly.auras.find(47_748) !is null, 22.seconds), party.seen());
        Creature charged;
        foreach (candidate; party.all(rift))
            if (candidate.summon.summoner == anomaly.guid)
                charged = candidate;
        assert(charged !is null, "Anomalus did not open a charged rift");
        party.kill(charged);
        assert(party.runUntil(() => anomaly.auras.find(47_748) is null, 3.seconds),
            "Anomalus retained his rift shield");
        const rifts = party.all(rift).length;
        assert(party.runUntil(() => party.all(rift).length > rifts, 22.seconds), party.seen());
        party.run(1.seconds);
        assert(anomaly.auras.find(47_748) is null, "two rifts on end were charged ones");
        assert(party.runUntil(() => anomaly.auras.find(47_748) !is null, 22.seconds), "the next rift was no charged one");
        party.kill(anomaly);
        waitMask(party, difficulty ? 7 : 3);

        auto shaper = pull(party, ormorok);
        assert(party.runUntil(() => party.find(27_079) && party.cast_(47_944), 25.seconds), party.seen());
        party.kill(shaper);
        waitMask(party, difficulty ? 15 : 7);

        party.moveHeroes(spawnOf(nexus, keristrasza));
        party.run(400.msecs);
        auto dragon = party.the(keristrasza);
        assert(dragon.values.unitFlags & UnitFlags.immuneToPlayer,
            "Keristrasza was available before using the spheres");
        foreach (id; 188_526 .. 188_529)
        {
            auto sphere = party.objects(id)[0];
            party.placeHero(0, sphere.position);
            party.use(sphere);
        }
        assert(party.ask(containment) == 7 && !(dragon.values.unitFlags & UnitFlags.immuneToPlayer));
        party.moveHeroes(dragon.position);
        party.engage(dragon);
        assert(party.runUntil(() => party.hero(0).auras.find(48_095) !is null, 6.seconds), party.seen());
        auto at = party.hero(0).position;
        at.x += 3;
        party.placeHero(0, at);
        assert(party.runUntil(() => party.hero(0).auras.find(48_095) is null, 3.seconds),
            "moving did not clear Intense Cold");
        party.kill(dragon);
        const done = difficulty ? 31 : 15;
        waitMask(party, done);
        assert(dragon.loot !is null && dragon.loot.items.length);
        party.reload();
        assert(party.completedEncounters() == done, party.savedData());
    }

    private void breakSplit(Scene party, Creature boss, uint health)
    {
        party.hurtTo(boss, health);
        assert(party.runUntil(() => party.find(echoes[0]) && party.find(echoes[1]) && party.find(echoes[2]),
            4.seconds), "Telestra did not split into all three echoes");
        // The echoes fight by their EventAI rows (the script only names them): the fire one's Scorch.
        const fire = party.the(echoes[0]).guid;
        assert(party.runUntil(() => party.cast_(47_723, fire) || party.cast_(56_938, fire), 4.seconds), party.seen());
        foreach (entry; echoes)
            party.kill(party.the(entry));
        assert(party.runUntil(() => !(boss.values.unitFlags & UnitFlags.immuneToPlayer), 4.seconds),
            "Telestra did not reform after the echoes died");
    }

    private Creature pull(Scene party, uint entry)
    {
        party.moveHeroes(spawnOf(nexus, entry));
        party.run(400.msecs);
        auto boss = party.the(entry);
        party.engage(boss);
        return boss;
    }

    private void waitMask(Scene party, uint mask)
    {
        assert(party.runUntil(() => party.completedEncounters() == mask, 4.seconds),
            format!"expected encounter mask %s, got %s. %s"(
                mask, party.completedEncounters(), party.savedData()));
    }
}
