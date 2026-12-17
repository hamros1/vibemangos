/// The Ruby Sanctum guardians, both realms and shared Halion progression on 3.3.5a data.
module dmangos.world.tests.wrathruby;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : msecs, seconds, tag;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classPaladin, classPriest, classWarrior, spawnOf;
    import std.format : format;

    private enum uint ruby = 724, baltharus = 39_751, saviana = 39_747, zarithrian = 39_746;
    private enum uint bodyId = 39_863, shadowId = 40_142, clone = 39_899, flamecaller = 39_814;
    private enum uint split = tag!"ruby.halion_stage", firePortal = 202_794;
    private enum uint shadowPortal = 202_795, returnPortal = 202_796;
    private immutable Position center = Position(3156.6f, 533.3f, 73, 3.14f);

    unittest
    {
        if (!haveRealData())
            return;
        foreach (mode; 0 .. 4)
            clearRuby(cast(ubyte)mode);
    }

    private void clearRuby(ubyte mode)
    {
        auto raid = new Scene(ruby, spawnOf(ruby, baltharus), [classWarrior, classPaladin, classPriest, classMage],
            80, raidDifficulty: mode);
        auto breaker = raid.the(baltharus);
        raid.engage(breaker);
        raid.fallTo(breaker, 3);
        raid.hurtTo(breaker, mode & 1 ? 60 : 48);
        assert(raid.runUntil(() => raid.all(clone).length == 1, 4.seconds), raid.seen());
        if (mode & 1)
        {
            raid.hurtTo(breaker, 30);
            assert(raid.runUntil(() => raid.all(clone).length == 2, 4.seconds), raid.seen());
        }
        raid.kill(breaker);
        waitMask(raid, 2);

        auto flier = next(raid, saviana);
        assert(raid.runUntil(() => raid.cast_(74_453, flier.guid) && raid.cast_(74_452, flier.guid), 45.seconds),
            raid.seen());
        raid.kill(flier);
        waitMask(raid, 6);

        auto general = next(raid, zarithrian);
        assert(raid.runUntil(() => raid.all(flamecaller).length == (mode & 1 ? 4 : 2)
            && raid.cast_(74_384, general.guid), 30.seconds), raid.seen());
        raid.kill(general);
        waitMask(raid, 14);
        defeatHalion(raid, mode);
    }

    private void defeatHalion(Scene raid, ubyte mode)
    {
        raid.moveHeroes(center);
        raid.run(1.seconds);
        auto material = raid.the(bodyId);
        auto twilight = raid.the(shadowId);
        assert(!raid.map.seesObject(raid.hero(0).guid, twilight.guid), "the twilight body was visible from the surface");
        raid.engage(material);
        assert(raid.runUntil(() => raid.ask(split) == 2 && raid.find(40_029), 26.seconds), raid.seen());
        raid.hurtTo(material, 73);
        assert(raid.runUntil(() => raid.ask(split) == 3, 5.seconds), raid.savedData());
        cross(raid, 0, firePortal, 32);
        cross(raid, 1, firePortal, 32);
        assert(raid.map.seesObject(raid.hero(0).guid, twilight.guid)
            && !raid.map.seesObject(raid.hero(0).guid, material.guid), "the portal did not change boss visibility");
        assert(raid.all(40_083).length == 1 && raid.all(40_100).length == 1
            && raid.all(40_468).length == (mode & 2 ? 1 : 0) && raid.all(40_469).length == (mode & 2 ? 1 : 0),
            format!"difficulty %s has orb counts %s, %s, %s and %s"(mode,
                raid.all(40_083).length, raid.all(40_100).length, raid.all(40_468).length, raid.all(40_469).length));
        assert(!raid.map.seesObject(raid.hero(2).guid, raid.the(40_083).guid),
            "a twilight orb was visible from the surface");
        raid.placeHero(0, twilight.position);
        raid.placeHero(1, twilight.position);
        assert(raid.runUntil(() => raid.cast_(74_768), 33.seconds), raid.seen());
        raid.hurtTo(twilight, 47);
        assert(raid.runUntil(() => raid.ask(split) == 4 && twilight.auras.find(74_826)
            && material.auras.find(74_826), 4.seconds), raid.savedData());
        cross(raid, 1, shadowPortal, 1);
        cross(raid, 1, returnPortal, 32);
        raid.placeHero(1, twilight.position);
        const old = raid.healthOf(material);
        raid.hurtTo(twilight, 35);
        assert(raid.runUntil(() => raid.healthOf(material) < old && material.auras.find(74_827),
            7.seconds), "damage in Twilight did not change both health and corporeality");
        raid.kill(twilight);
        waitMask(raid, 15);
        assert(raid.runUntil(() => raid.hero(0).phaseMask == 1 && material.loot !is null && material.loot.items.length,
            3.seconds), format!"after Halion, phase %s, material health %s, loot table %s, loot %s, tapper %s"(
                raid.hero(0).phaseMask, material.values.health, material.template_.lootId,
                material.loot is null ? 0 : material.loot.items.length, material.lootRecipient));
        raid.reload();
        assert(raid.ask(split) == 5 && raid.completedEncounters() == 15, raid.savedData());
    }

    private void cross(Scene raid, size_t index, uint kind, uint mask)
    {
        auto portal = raid.objects(kind)[0];
        raid.placeHero(index, portal.position);
        raid.heroes[index].write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(portal.guid));
        assert(raid.runUntil(() => raid.hero(index).phaseMask == mask, 4.seconds), "Halion's portal did not change phase");
    }

    private Creature next(Scene raid, uint kind)
    {
        raid.moveHeroes(spawnOf(ruby, kind));
        raid.run(500.msecs);
        auto actor = raid.the(kind);
        raid.engage(actor);
        return actor;
    }

    private void waitMask(Scene raid, uint mask)
    {
        assert(raid.runUntil(() => raid.completedEncounters() == mask, 3.seconds), raid.savedData());
    }
}
