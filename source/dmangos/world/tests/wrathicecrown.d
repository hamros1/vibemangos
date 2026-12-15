/// Icecrown Citadel encounters on the installed 3.3.5a client data and imported world.
module dmangos.world.tests.wrathicecrown;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : EncounterState, msecs, seconds, tag;
    import dmangos.world.combat.relations : canAttack;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classWarrior, spawnOf;
    import dmangos.world.tests.realspelltests : haveRealData;

    private enum uint citadel = 631, marrowgar = 36_612, coldflame = 36_672, boneStorm = 69_076, impaled = 69_065;
    private enum uint entrance = 201_857, passageWest = 201_910, passageEast = 201_911;

    /// All four raid modes use the corresponding DBC spell and apply the correct number of Bone Spikes.
    unittest
    {
        if (!haveRealData())
            return;

        static immutable uint[4] spikeSpells = [69_057, 70_826, 72_088, 72_089];
        static immutable ubyte[6] raidClasses = [classWarrior, classWarrior, classWarrior,
            classWarrior, classWarrior, classWarrior];
        foreach (ubyte mode; 0 .. 4)
        {
            auto at = spawnOf(citadel, marrowgar);
            assert(at.x != 0, "Icecrown Citadel has no Lord Marrowgar");
            auto approach = at;
            approach.x += 50;
            auto raid = new Scene(citadel, approach, raidClasses[], 80, raidDifficulty: mode);
            assert(raid.ask(tag!"icecrown.mode") == mode);
            raid.run(400.msecs);
            auto boss = raid.the(marrowgar);
            raid.clear(boss.position, 95, [marrowgar]);
            assert(raid.doorOpen(entrance), "Marrowgar's room is closed before combat");
            assert(!raid.doorOpen(passageWest) && !raid.doorOpen(passageEast), "An icewall opens before Marrowgar dies");
            auto tank = at;
            tank.x += 3;
            raid.placeHero(0, tank);
            raid.engage(boss);
            foreach (i; 1 .. raid.heroes.length)
            {
                auto where = at;
                where.x += 13 + i;
                where.y -= 3 * i;
                raid.placeHero(i, where);
            }
            assert(raid.ask(tag!"icecrown.marrowgar") == EncounterState.inProgress);
            assert(!raid.doorOpen(entrance), "Marrowgar's room is open during combat");
            assert(raid.runUntil(() => raid.find(coldflame) !is null && raid.cast_(69_147), 8.seconds), raid.seen());
            const slice = mode & 1 ? 70_814 : 69_055;
            assert(raid.runUntil(() => raid.cast_(slice, boss.guid), 9.seconds), raid.seen());
            assert(raid.runUntil(() => raid.castCount(spikeSpells[mode], boss.guid) != 0, 10.seconds), raid.seen());
            assert(raid.runUntil(() => impaledPlayers(raid) == (mode & 1 ? 3 : 1), 3.seconds), raid.seen());
            assert(raid.hero().auras.find(impaled) is null, "Bone Spike targeted the tank");
            foreach (entry; [36_619u, 38_712u, 38_711u])
                foreach (spike; raid.all(entry))
                {
                    assert(canAttack(raid.heroUnit.relating, spike.ai.relatingOf, raid.w.context.clientData),
                        "Bone Spike is friendly to the raid");
                    assert(spike.seating.passengers[0], "Bone Spike did not seat its impaled player");
                    raid.kill(spike);
                }
            assert(raid.runUntil(() => !impaledPlayers(raid), 2.seconds), "a destroyed spike still holds its player");

            if (mode == 3)
                assert(raid.runUntil(() => raid.cast_(boneStorm, boss.guid), 40.seconds), raid.seen());
            raid.kill(boss);
            raid.run(800.msecs);
            assert(raid.ask(tag!"icecrown.marrowgar") == EncounterState.done);
            assert(raid.doorOpen(entrance) && raid.doorOpen(passageWest) && raid.doorOpen(passageEast));
        }
    }

    /// The barrier consumes damage until its mana runs out, and normal and heroic waves differ.
    unittest
    {
        if (!haveRealData())
            return;

        enum uint lady = 36_855, manaBarrier = 70_842, fanatic = 37_890, adherent = 37_949;
        enum uint oratory = 201_563, fireball = 42_833, shade = 38_222;
        foreach (ubyte mode; [0, 3])
        {
            auto at = spawnOf(citadel, lady);
            auto approach = at;
            approach.x += 47;
            auto raid = new Scene(citadel, approach, [classMage, classWarrior, classWarrior, classWarrior], 80,
                raidDifficulty: mode);
            raid.run(400.msecs);
            auto duchess = raid.the(lady);
            raid.clear(duchess.position, 100, [lady]);
            auto first = spawnOf(citadel, marrowgar);
            first.x += 7;
            raid.moveHeroes(first);
            auto guard = raid.the(marrowgar);
            raid.kill(guard);
            assert(raid.ask(tag!"icecrown.marrowgar") == EncounterState.done);
            raid.moveHeroes(approach);
            assert(raid.doorOpen(oratory));
            at.x += 10;
            raid.moveHeroes(at);
            raid.engage(duchess);
            assert(raid.ask(tag!"icecrown.deathwhisper") == EncounterState.inProgress);
            assert(!raid.doorOpen(oratory));
            assert(duchess.auras.find(manaBarrier) !is null && duchess.values.power(0) > 0);

            const full = duchess.values.health, initialMana = duchess.values.power(0);
            foreach (_; 0 .. 10)
            {
                raid.castTriggered(0, fireball, duchess.guid);
                raid.run(1.seconds);
                if (duchess.values.power(0) < initialMana)
                    break;
            }
            assert(duchess.values.health == full && duchess.values.power(0) < initialMana,
                "Damage failed to consume mana with the barrier active");
            const waveSize = (mode & 1) ? 7 : 3;
            assert(raid.runUntil(() => raid.all(fanatic).length + raid.all(adherent).length == waveSize,
                7.seconds), raid.seen());

            duchess.values.setPower(0, 1);
            foreach (_; 0 .. 10)
            {
                raid.castTriggered(0, fireball, duchess.guid);
                raid.run(1.seconds);
                if (duchess.auras.find(manaBarrier) is null)
                    break;
            }
            assert(duchess.auras.find(manaBarrier) is null && duchess.values.health < full,
                "Breaking the barrier discarded overflow damage");
            assert(raid.runUntil(() => raid.find(shade) !is null, 16.seconds), raid.seen());
            const frost = mode ? 72_502 : 71_420;
            assert(raid.runUntil(() => raid.castCount(frost, duchess.guid) != 0, 6.seconds), raid.seen());
            raid.kill(duchess);
            raid.run(800.msecs);
            assert(raid.ask(tag!"icecrown.deathwhisper") == EncounterState.done && raid.doorOpen(oratory));
            assert(!raid.all(fanatic).length && !raid.all(adherent).length && !raid.all(shade).length);
        }
    }

    private uint impaledPlayers(Scene raid)
    {
        uint count;
        foreach (i; 0 .. raid.heroes.length)
            if (raid.hero(i).auras.find(impaled) !is null)
                ++count;
        return count;
    }
}
