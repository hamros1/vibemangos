/// Naxxramas on the real 3.3.5a client data and imported world database.
module dmangos.world.tests.wrathnaxxramas;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import core.time : msecs, seconds;
    import std.format : format;
    import dmangos.content.naxxramas : goChestHorsemen, goChestHorsemen25, NaxxEncounter, npcBlaumeux,
        npcSapphiron, npcThane, npcZeliek;
    import dmangos.scripting.api : EncounterState;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realscriptkit_raids : Scene, classWarrior, realData, spawnOf;
    import dmangos.world.tests.realspelltests : haveRealData;

    private enum uint naxxramas = 533, patchwerk = 16_028, rivendare = 30_549, mograine = 16_062;

    /// Both raid sizes load all their bosses, including Rivendare. Patchwerk casts the strike for the raid size.
    unittest
    {
        if (!haveRealData())
            return;

        foreach (ubyte difficulty; 0 .. 2)
        {
            auto at = spawnOf(naxxramas, patchwerk);
            assert(at.x != 0, "no Patchwerk spawn in the Wrath world");
            at.x += 3;
            auto raid = new Scene(naxxramas, at, [classWarrior], 80, raidDifficulty: difficulty);
            assert(raid.map.difficulty == difficulty);
            assert(raid.w.context.dungeons.maxPlayersOf(naxxramas, raid.instance) == (difficulty ? 25 : 10));
            raid.run(400.msecs);
            auto boss = raid.the(patchwerk);
            raid.clear(boss.position, 80, [patchwerk]);
            raid.engage(boss);
            assert(raid.ask(NaxxEncounter.patchwerk) == EncounterState.inProgress);
            const strike = difficulty ? 59_192 : 28_308;
            assert(raid.runUntil(() => raid.cast_(strike, boss.guid), 7.seconds), raid.seen());
            import std.algorithm.searching : canFind;

            assert(!raid.casts.canFind!(c => c.spell == (difficulty ? 28_308 : 59_192) && c.caster == boss.guid),
                raid.seen());
        }

        static immutable uint[] bosses = [15_956, 15_953, 15_952, 15_954, 15_936, 16_011, 16_061, 16_060,
            16_063, 16_064, 16_065, rivendare, patchwerk, 15_931, 15_932, 15_929, 15_930, 15_928, 15_990];
        foreach (entry; bosses)
        {
            ubyte masks;
            foreach (const ref spawn; realData.creatureSpawns)
                if (spawn.map == naxxramas && spawn.entry == entry)
                    masks |= spawn.spawnMask;
            assert((masks & 3) == 3, "a Naxxramas boss is missing in one difficulty");
        }
        assert(spawnOf(naxxramas, mograine).x == 0, "Mograine has a Wrath raid placement");
    }

    unittest
    {
        if (!haveRealData())
            return;

        foreach (ubyte difficulty; 0 .. 2)
        {
            auto at = spawnOf(naxxramas, rivendare);
            at.x += 3;
            auto raid = new Scene(naxxramas, at, [classWarrior], 80, raidDifficulty: difficulty);
            raid.run(400.msecs);
            raid.signalCopy(NaxxEncounter.gothik, EncounterState.done);
            static immutable uint[] horsemen = [rivendare, npcBlaumeux, npcThane, npcZeliek];
            auto baron = raid.the(rivendare);
            raid.clear(baron.position, 70, horsemen);
            raid.engage(baron);
            assert(raid.ask(NaxxEncounter.fourHorsemen) == EncounterState.inProgress);
            const shadow = difficulty ? 57_369 : 28_882;
            assert(raid.runUntil(() => raid.cast_(shadow, baron.guid), 25.seconds), raid.seen());
            // Blaumeux and Zeliek stay in their corners and cast from there.
            auto lady = raid.the(npcBlaumeux), knight = raid.the(npcZeliek);
            assert(Scene.distance(lady.position, Position(2468.3, -2947.5, 241.28)) < 5
                && Scene.distance(knight.position, Position(2517.6, -2897.2, 241.28)) < 5,
                format!"Blaumeux is at %s, Zeliek at %s"(lady.position, knight.position));
            raid.placeHero(0, lady.position);
            assert(raid.runUntil(() => raid.cast_(difficulty ? 57_464 : 57_374, lady.guid), 8.seconds), raid.seen());
            foreach (entry; horsemen)
            {
                auto horseman = raid.the(entry);
                raid.kill(horseman);
                raid.run(200.msecs);
                assert(!horseman.alive, format!"Horseman %s is alive at %s health in difficulty %s"(
                    entry, horseman.values.health, difficulty));
                assert(raid.w.context.dungeons.deadInInstance(raid.instance, horseman.spawn.guid),
                    format!"The lockout missed Horseman %s in difficulty %s"(entry, difficulty));
            }
            assert(raid.ask(NaxxEncounter.fourHorsemen) == EncounterState.done, raid.seen());
            assert(raid.earned(difficulty ? 2177 : 2176), "the Horsemen fell together, and nobody is told");
            const chest = difficulty ? goChestHorsemen25 : goChestHorsemen;
            assert(raid.runUntil(() => raid.objects(chest).length == 1, 3.seconds), "no Four Horsemen reward");
        }
    }

    unittest
    {
        if (!haveRealData())
            return;

        enum uint faerlina = 15_953, worshipper = 16_506, follower = 16_505, embrace = 28_732;
        foreach (ubyte difficulty; 0 .. 2)
        {
            auto at = spawnOf(naxxramas, faerlina);
            at.x += 3;
            auto raid = new Scene(naxxramas, at, [classWarrior], 80, raidDifficulty: difficulty);
            raid.run(400.msecs);
            auto boss = raid.the(faerlina);
            raid.clear(boss.position, 70, [faerlina, worshipper, follower]);
            raid.engage(boss);
            assert(raid.runUntil(() => raid.all(worshipper).length == 4, 2.seconds), raid.seen());
            assert(raid.all(follower).length == (difficulty ? 2 : 0));
            if (!difficulty)
            {
                raid.kill(raid.the(worshipper));
                assert(raid.runUntil(() => boss.auras.find(embrace) !is null, 2.seconds), raid.seen());
            }
        }
    }

    unittest
    {
        if (!haveRealData())
            return;

        enum uint loatheb = 16_011, deathbloomBurst = 55_594, necroticAura = 55_593;
        auto at = spawnOf(naxxramas, loatheb);
        at.x += 3;
        auto raid = new Scene(naxxramas, at, [classWarrior], 80, raidDifficulty: 1);
        raid.run(400.msecs);
        auto boss = raid.the(loatheb);
        raid.clear(boss.position, 70, [loatheb]);
        raid.engage(boss);
        assert(raid.runUntil(() => raid.cast_(55_053, boss.guid), 8.seconds), raid.seen());
        assert(raid.runUntil(() => raid.cast_(deathbloomBurst), 8.seconds), raid.seen());
        assert(raid.runUntil(() => raid.cast_(necroticAura, boss.guid), 8.seconds), raid.seen());
        assert(raid.hero.auras.find(necroticAura) !is null);
    }

    unittest
    {
        if (!haveRealData())
            return;

        import dmangos.world.session.opcodes : Opcode;
        import dmangos.world.session.packets : ClientGuid;

        enum uint crystal = 29_912, understudy = 16_803;
        foreach (ubyte difficulty; 0 .. 2)
        {
            auto at = spawnOf(naxxramas, crystal);
            assert(at.x != 0, "no Obedience Crystal in the Wrath world");
            at.y += 1;
            auto raid = new Scene(naxxramas, at, [classWarrior], 80, raidDifficulty: difficulty);
            assert(raid.runUntil(() => raid.all(understudy).length == (difficulty ? 4 : 2), 3.seconds), raid.seen());
            if (difficulty)
            {
                assert(raid.all(crystal).length == 0, "Obedience Crystals spawned in the 25-player copy");
                continue;
            }
            auto controller = raid.heroes[0].session.character;
            raid.heroes[0].write(Opcode.CMSG_SPELLCLICK, ClientGuid(raid.the(crystal).guid));
            assert(raid.runUntil(() => controller.pets.charmed !is null, 2.seconds), raid.seen());
            auto student = controller.pets.charmed;
            assert(student.spawn.entry == understudy && student.petData.knows(29_060)
                && student.petData.knows(29_061), "the controlled understudy lacks Taunt or Bone Barrier");
        }
    }

    unittest
    {
        if (!haveRealData())
            return;

        foreach (ubyte difficulty; 0 .. 2)
        {
            auto at = spawnOf(naxxramas, npcSapphiron);
            assert(at.x != 0, "no Sapphiron anchor in the Wrath world");
            auto raid = new Scene(naxxramas, at, [classWarrior], 80, raidDifficulty: difficulty);
            raid.run(400.msecs);
            assert(raid.find(npcSapphiron) is null, "Sapphiron appeared before his birth");
            raid.signalCopy(NaxxEncounter.sapphiron, EncounterState.special);
            assert(raid.runUntil(() => raid.find(npcSapphiron) !is null, 25.seconds), "Sapphiron never appeared");
            auto boss = raid.the(npcSapphiron);
            raid.engage(boss);
            assert(raid.runUntil(() => raid.cast_(difficulty ? 55_799 : 28_531, boss.guid), 4.seconds), raid.seen());
        }
    }

    /// Living Poison sweeps across the Construct Quarter and explodes only when a player enters its path.
    unittest
    {
        if (!haveRealData())
            return;

        import dmangos.world.objects.movement : Position;

        enum uint poison = 16_027, explosion = 28_433;
        auto at = Position(3130.0, -3143.0, 294.0);
        auto raid = new Scene(naxxramas, at, [classWarrior], 80);
        assert(raid.runUntil(() => raid.all(poison).length >= 3, 5.seconds), "no Living Poison wave");
        assert(raid.runUntil(() => raid.cast_(explosion), 12.seconds), "a nearby Living Poison did not burst");
        assert(raid.runUntil(() => raid.all(poison).length >= 3, 8.seconds), "the corridor did not send another wave");
    }

    /// The coils begin linked to their guardians, then shock Thaddius before he becomes attackable.
    unittest
    {
        if (!haveRealData())
            return;

        enum uint thaddius = 15_928, stalagg = 15_929, feugen = 15_930, coil = 16_218;
        auto at = spawnOf(naxxramas, thaddius);
        auto raid = new Scene(naxxramas, at, [classWarrior], 80, raidDifficulty: 1);
        raid.run(400.msecs);
        auto boss = raid.the(thaddius);
        auto west = raid.the(stalagg);
        auto east = raid.the(feugen);
        raid.clear(boss.position, 135, [thaddius, stalagg, feugen, coil]);
        assert(raid.runUntil(() => west.auras.find(28_096) !is null && east.auras.find(28_111) !is null, 3.seconds),
            "each Tesla Coil should link to its own platform guardian");
        assert(boss.auras.find(28_160) !is null, "Thaddius is active before the guardians die");
        raid.engage(west);
        raid.kill(west);
        raid.kill(east);
        assert(raid.runUntil(() => raid.cast_(28_159), 14.seconds), "the coils did not shock Thaddius");
        assert(raid.runUntil(() => boss.auras.find(28_160) is null && raid.cast_(28_136, boss.guid),
            4.seconds), "Thaddius did not wake after the shock");
    }


    /// The raid's trash casts the spells of its size: the Dread Creeper's Veil of Shadow.
    unittest
    {
        if (!haveRealData())
            return;

        enum uint creeper = 15_974;
        foreach (ubyte difficulty; 0 .. 2)
        {
            auto raid = new Scene(naxxramas, spawnOf(naxxramas, creeper), [classWarrior], 80, raidDifficulty: difficulty);
            raid.run(400.msecs);
            auto spider = raid.the(creeper);
            raid.clear(spider.position, 80, [creeper]);
            raid.engage(spider);
            assert(raid.runUntil(() => raid.cast_(difficulty ? 53_803 : 28_440, spider.guid), 14.seconds), raid.seen());
        }
    }
}
