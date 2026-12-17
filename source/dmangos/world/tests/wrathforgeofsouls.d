/// The expedition, soul fragments and both stages of the Forge of Souls on client data.
module dmangos.world.tests.wrathforgeofsouls;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : msecs, seconds, tag;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classPaladin, classPriest, spawnOf;

    private enum uint forge = 632, bronjahm = 36_497, devourer = 36_502, fragment = 36_535;
    private enum uint present = tag!"forge_of_souls.present", procession = tag!"forge_of_souls.procession";
    private immutable Position entrance = Position(4899.98, 2208.16, 638.82);

    unittest
    {
        if (!haveRealData())
            return;
        clearForge(0);
        clearForge(1);
    }

    private void clearForge(ubyte difficulty)
    {
        auto party = new Scene(forge, entrance, [classPaladin, classPriest, classMage],
            80, dungeonDifficulty: difficulty);
        assert(party.runUntil(() => party.find(37_597) !is null, 5.seconds), "Jaina did not lead the Alliance party");
        party.gossip(party.the(37_597), [0]);
        assert(party.ask(present) == 2);

        auto at = spawnOf(forge, bronjahm);
        party.moveHeroes(at);
        auto master = party.the(bronjahm);
        party.moveHero(1, Position(at.x - 16, at.y, at.z));
        party.moveHero(2, Position(at.x - 20, at.y + 2, at.z));
        party.pressing = false;
        party.engage(master);
        assert(party.runUntil(() => party.find(fragment) && party.cast_(68_839, master.guid), 29.seconds), party.seen());
        party.kill(party.the(fragment));
        party.hurtTo(master, 28);
        assert(party.runUntil(() => master.auras.find(68_872) !is null && party.cast_(68_870, master.guid),
            7.seconds), party.seen());
        party.kill(master);
        assert(party.runUntil(() => party.completedEncounters() == 1, 4.seconds), party.savedData());

        party.moveHeroes(spawnOf(forge, devourer));
        party.run(400.msecs);
        auto souls = party.the(devourer);
        party.engage(souls);
        party.fallTo(souls, 2);
        assert(party.runUntil(() => party.cast_(69_051, souls.guid), 19.seconds), party.seen());
        assert(party.runUntil(() => party.find(36_595) !is null, 45.seconds), "Unleash Souls unleashed none");
        party.hurtTo(souls, 90);
        assert(party.runUntil(() => party.cast_(69_034, souls.guid), 4.seconds), party.seen());
        const beam = difficulty ? 70_324 : 68_873;
        assert(party.runUntil(() => party.castCount(beam, souls.guid) >= 3, 70.seconds), party.seen());
        assert(souls.values.displayId == 30_150);
        assert(party.runUntil(() => souls.values.displayId == 30_148, 18.seconds), party.seen());
        party.kill(souls);
        assert(party.runUntil(() => party.completedEncounters() == 3 && party.ask(procession), 5.seconds),
            party.savedData());
        assert(souls.loot !is null && souls.loot.items.length);
        party.reload();
        assert(party.completedEncounters() == 3 && party.ask(procession), party.savedData());
    }
}
