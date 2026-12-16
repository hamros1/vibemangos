/// Icecrown's Plagueworks encounters and the laboratory's release valves on real Wrath data.
module dmangos.world.tests.wrathplagueworks;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : EncounterState, ObjectFlag, msecs, seconds, tag;
    import dmangos.protocol.teleport : ClientTeleportAck;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realscriptkit_raids : Scene, classWarrior, spawnOf;
    import dmangos.world.tests.realspelltests : haveRealData;

    private enum uint citadel = 631, saurfang = 37_813, festergut = 36_626, rotface = 36_627;
    private enum uint gasValve = 201_616, oozeValve = 201_615, collision = 201_612, scientist = 201_372;
    private enum uint gasEntrance = 201_371, oozeEntrance = 201_370;
    private enum uint labOpen = tag!"icecrown.laboratory_open", gasState = tag!"icecrown.festergut",
        oozeState = tag!"icecrown.rotface";
    private enum uint gasSpore = 69_279, inhale = 69_165, fullGas = 69_157, mediumGas = 69_162;
    private enum uint smallOoze = 36_897, largeOoze = 36_899, unstable = 69_558;

    /// The two original bosses close their rooms during combat, and each valve has to be opened independently.
    unittest
    {
        if (!haveRealData())
            return;

        static immutable uint[4] infection = [69_674, 71_224, 73_022, 73_023];
        static immutable uint[4] bloats = [72_219, 72_551, 72_552, 72_553];
        static immutable uint[4] pungent = [69_195, 71_219, 73_031, 73_032];
        static immutable uint[4] inoculated = [69_291, 72_101, 72_102, 72_103];
        static immutable uint[4] sprayDamage = [69_507, 71_213, 73_189, 73_190];
        foreach (ubyte mode; 0 .. 4)
        {
            auto at = spawnOf(citadel, saurfang);
            auto raid = new Scene(citadel, at, [classWarrior, classWarrior, classWarrior, classWarrior], 80,
                raidDifficulty: mode);
            raid.run(400.msecs);
            raid.clear(at, 50, [saurfang]);
            if (!mode)
            {
                raid.enterTrigger(5698);
                assert(raid.hero().position.x < 0, "the Upper Spire is reachable before Saurfang dies");
            }
            raid.kill(raid.the(saurfang));
            assert(raid.ask(tag!"icecrown.saurfang") == EncounterState.done);
            if (!mode)
                crossJetHall(raid);

            auto giant = prepare(raid, festergut);
            assert(raid.doorOpen(gasEntrance));
            assert(!openValve(raid, gasValve));
            raid.moveHeroes(giant.position);
            raid.engage(giant);
            assert(raid.ask(gasState) == EncounterState.inProgress && !raid.doorOpen(gasEntrance));
            assert(giant.auras.find(fullGas) !is null);
            assert(raid.runUntil(() => raid.cast_(bloats[mode], giant.guid), 19.seconds), raid.seen());
            const sporeCount = mode & 1 ? 3 : 2;
            assert(raid.runUntil(() => withAura(raid, gasSpore) == sporeCount, 12.seconds), raid.seen());
            assert(raid.runUntil(() => raid.cast_(inhale, giant.guid) && giant.auras.find(mediumGas) !is null,
                12.seconds), raid.seen());
            assert(raid.runUntil(() => withAura(raid, inoculated[mode]) >= sporeCount, 20.seconds), raid.seen());
            if (mode == 3)
            {
                assert(raid.runUntil(() => raid.cast_(72_296) && withAura(raid, 72_550), 10.seconds), raid.seen());
                foreach (i; 0 .. raid.heroes.length)
                    if (raid.hero(i).auras.find(72_550))
                        assert(raid.hero(i).castSpeedFactor() > 3 && raid.hero(i).auras.attackTimeFactor(0) > 3,
                            "Malleable Goo did not slow both casting and attacks");
                assert(raid.runUntil(() => raid.cast_(pungent[mode], giant.guid) && giant.auras.find(fullGas) !is null,
                    110.seconds), raid.seen());
                assert(!withAura(raid, inoculated[mode]), "Pungent Blight left Inoculated on the raid");
            }
            raid.kill(giant);
            assert(raid.ask(gasState) == EncounterState.done && raid.doorOpen(gasEntrance));
            assert(openValve(raid, gasValve));
            assert(!raid.ask(labOpen) && !raid.doorOpen(collision));

            giant = prepare(raid, rotface);
            assert(raid.doorOpen(oozeEntrance));
            raid.moveHeroes(giant.position);
            raid.engage(giant);
            assert(raid.ask(oozeState) == EncounterState.inProgress && !raid.doorOpen(oozeEntrance));
            assert(raid.runUntil(() => withAura(raid, infection[mode]) != 0, 17.seconds), raid.seen());
            assert(withAura(raid, infection[mode]) == 1 && raid.hero().auras.find(infection[mode]) is null,
                "Rotface infected the tank or more than one player");
            shedInfection(raid, infection[mode]);
            assert(raid.runUntil(() => raid.all(smallOoze).length == 1, 2.seconds), raid.seen());
            assert(raid.runUntil(() => raid.cast_(69_508, giant.guid) && raid.cast_(69_788), 16.seconds), raid.seen());
            assert(raid.runUntil(() => raid.cast_(sprayDamage[mode], giant.guid), 6.seconds), raid.seen());
            enum uint vileGas25Heroic = 73_020;
            if (mode == 3)
                assert(raid.runUntil(() => raid.castCount(vileGas25Heroic) >= 3, 25.seconds),
                    "Vile Gas did not rise at three raiders. " ~ raid.seen());
            if (!mode)
            {
                checkMerge(raid);
                raid.wipe(giant);
                assert(raid.runUntil(() => raid.ask(oozeState) == EncounterState.failed, 10.seconds), raid.seen());
                assert(!raid.find(largeOoze) && !raid.find(smallOoze) && raid.doorOpen(oozeEntrance));
                raid.revive();
                foreach (i, ref hero; raid.heroes)
                    hero.write(ClientTeleportAck.opcode, ClientTeleportAck(raid.hero(i).guid, 0, 0));
                raid.godlike = true;
                raid.fill();
                raid.engage(giant);
            }
            raid.kill(giant);
            assert(raid.ask(oozeState) == EncounterState.done && raid.doorOpen(oozeEntrance));
            assert(!raid.ask(labOpen) && !raid.doorOpen(collision));
            assert(openValve(raid, oozeValve));
            assert(!raid.ask(labOpen) && raid.doorOpen(collision));
            crossAirlock(raid);

            if (!mode)
            {
                raid.run(2.seconds);
                raid.reload();
                raid.moveHeroes(Position(4357, 3072, 354));
                raid.run(1.seconds);
                assert(raid.ask(labOpen) && raid.doorOpen(collision), "the two released valves were lost on reload");
                raid.moveHeroes(Position(4357, 3155, 388));
                raid.run(1.seconds);
                assert(raid.doorOpen(scientist), "the laboratory is closed after opening both valves");
            }
            if (!mode || mode == 3)
                fightProfessor(raid, mode);
        }
    }

    private void crossAirlock(Scene raid)
    {
        enum uint insect = 37_782;
        raid.moveHeroes(Position(4357, 3125, 379));
        raid.run(400.msecs);
        raid.clear(raid.hero().position, 75, [insect, 38_879, 36_678]);
        foreach (permanent; raid.all(insect))
            raid.kill(permanent);
        raid.enterTrigger(5647);
        assert(!raid.doorOpen(collision), "the airlock stayed open after the raid triggered the insect trap");
        assert(!raid.doorOpen(scientist), "the laboratory opened before the raid cleared the insect trap");
        assert(raid.runUntil(() => raid.all(insect).length != 0, 3.seconds), raid.seen());
        foreach (_; 0 .. 10)
        {
            foreach (beetle; raid.all(insect))
                raid.kill(beetle);
            if (raid.runUntil(() => raid.ask(labOpen) != 0, 3.seconds))
                break;
        }
        assert(raid.ask(labOpen) && raid.doorOpen(collision) && raid.doorOpen(scientist),
            "clearing the Plagueworks airlock did not unlock the laboratory");
    }

    private void fightProfessor(Scene raid, ubyte mode)
    {
        import dmangos.scripting : UnitFlag;

        enum uint professor = 36_678, putricideState = tag!"icecrown.putricide", mutate = tag!"icecrown.mutation_phase";
        enum uint puddle = 37_690, volatileOoze = 37_697, gasCloud = 37_562, chair = 37_672, potion = 201_584;
        auto boss = prepare(raid, professor);
        assert(!(boss.values.unitFlags & UnitFlag.immuneToPlayer), "Putricide is still immune after the valves");
        raid.moveHeroes(boss.position);
        raid.engage(boss);
        assert(raid.ask(putricideState) == EncounterState.inProgress && raid.ask(mutate) != 0);
        assert(!raid.doorOpen(scientist));
        assert(raid.runUntil(() => raid.all(puddle).length == 2, 15.seconds), raid.seen());
        if (!mode)
        {
            raid.placeHero(0, Position(4356.60f, 3269.24f, 390.94f));
            raid.use(raid.objects(potion)[0]);
            assert(raid.runUntil(() => raid.find(chair) !is null && raid.find(chair).seating !is null
                && raid.find(chair).seating.passengers[0] == raid.hero().guid, 8.seconds), raid.seen());
            eatPuddle(raid, raid.the(chair));
            feelDiseases(raid);
        }
        assert(raid.runUntil(() => raid.find(volatileOoze) !is null, 31.seconds), raid.seen());
        assert(raid.runUntil(() => withAura(raid, mode ? 72_838 : 70_447) == 1, 8.seconds), raid.seen());
        if (mode)
            assert(raid.runUntil(() => withAura(raid, 72_856) == 1 && withAura(raid, 70_953) != 0, 6.seconds),
                raid.seen());

        raid.hurtTo(boss, 79);
        if (mode)
            assert(raid.runUntil(() => raid.find(gasCloud) !is null, 3.seconds), raid.seen());
        else
            assert(raid.cast_(71_617, boss.guid), "the first normal-mode transition did not cast Tear Gas");
        assert(raid.runUntil(() => raid.cast_(mode ? 72_852 : 71_621, boss.guid), 12.seconds), raid.seen());
        assert(raid.runUntil(() => raid.cast_(70_852, boss.guid) && raid.find(38_159) !is null, 34.seconds), raid.seen());

        raid.hurtTo(boss, 34);
        assert(!raid.ask(mutate), "phase three still allows new mutation vehicles");
        assert(raid.runUntil(() => raid.find(chair) is null, 2.seconds), "phase three kept the mutation vehicle");
        assert(raid.runUntil(() => raid.cast_(mode ? 72_672 : 72_451, boss.guid), 30.seconds), raid.seen());
        assert(raid.runUntil(() => raid.cast_(mode ? 72_507 : 72_454), 8.seconds), raid.seen());
        raid.kill(boss);
        assert(raid.ask(putricideState) == EncounterState.done && raid.doorOpen(scientist));
        assert(raid.runUntil(() => !raid.find(puddle) && !raid.find(volatileOoze) && !raid.find(gasCloud), 2.seconds),
            "the lab is still active after Putricide died");
    }

    /// The abomination's presence hurts everyone but its driver.
    private void feelDiseases(Scene raid)
    {
        enum uint diseases = 70_402;
        assert(raid.runUntil(() => raid.spellHurt(1, diseases), 5.seconds), "the diseases hurt nobody. " ~ raid.seen());
        assert(!raid.spellHurt(0, diseases), "the abomination's diseases hurt its driver");
    }

    private void eatPuddle(Scene raid, Creature vehicle)
    {
        import dmangos.protocol.pet : ClientPetCastSpell;
        import dmangos.world.spells.casting : SpellTargets, TargetFlags;
        import std.format : format;

        auto puddle = raid.summon(37_690, vehicle.position);
        const energy = vehicle.values.power(3);
        const aim = SpellTargets(TargetFlags.self, vehicle.guid);
        const request = ClientPetCastSpell(vehicle.guid, 1, 70_360, 0, aim).encode();
        raid.heroes[0].write(request.opcode, request.body_);
        assert(raid.runUntil(() => vehicle.values.power(3) > energy && raid.map.creatureAt(puddle.guid) is null,
            3.seconds), format!"Eat Ooze energy %s -> %s of %s, planted puddle still there %s, casts %s"(
                energy, vehicle.values.power(3), vehicle.values.maxPower(3), raid.map.creatureAt(puddle.guid) !is null,
                raid.castCount(70_360, vehicle.guid)));
    }

    private void crossJetHall(Scene raid)
    {
        enum uint unlocked = tag!"icecrown.spire_unlocked";
        assert(raid.ask(unlocked) == EncounterState.notStarted);
        assert(raid.runUntil(() => !raid.hero().inCombat, 12.seconds), "combat did not end after Saurfang died");
        raid.enterTrigger(5698);
        raid.heroes[0].write(ClientTeleportAck.opcode, ClientTeleportAck(raid.hero().guid, 0, 0));
        raid.run(400.msecs);
        assert(raid.hero().position.distanceSq(Position(4126.35f, 2769.23f, 350.963f)) < 1,
            "the Rise portal did not take the raid to the start of the trap hallway");
        assert(raid.runUntil(() => raid.cast_(70_460), 15.seconds), raid.seen());
        raid.enterTrigger(5649);
        raid.run(400.msecs);
        assert(raid.ask(unlocked) == EncounterState.done && raid.doorOpen(202_235));
    }

    private Creature prepare(Scene raid, uint entry)
    {
        auto at = spawnOf(citadel, entry);
        at.y -= 40;
        raid.moveHeroes(at);
        raid.run(400.msecs);
        auto boss = raid.the(entry);
        raid.clear(boss.position, 62, [entry, 37_013]);
        return boss;
    }

    private bool openValve(Scene raid, uint entry)
    {
        auto where = entry == gasValve ? Position(4280.84f, 3090.88f, 362.33f)
            : Position(4432.27f, 3090.88f, 362.25f);
        const back = raid.hero().position;
        raid.moveHeroes(where);
        raid.run(400.msecs);
        auto valve = raid.objects(entry)[0];
        raid.use(valve);
        const locked = (valve.values.objectFlags & ObjectFlag.noInteract) != 0;
        const opened = raid.doorOpen(entry);
        assert(locked, "a used or still guarded valve can be clicked again");
        raid.moveHeroes(back);
        return opened;
    }

    private uint withAura(Scene raid, uint spell)
    {
        uint count;
        foreach (i; 0 .. raid.heroes.length)
            count += raid.hero(i).auras.find(spell) !is null;
        return count;
    }

    private void shedInfection(Scene raid, uint spell)
    {
        foreach (i, ref client; raid.heroes)
            if (auto aura = raid.hero(i).auras.find(spell))
                client.session.character.auras.removeAura(aura);
    }

    private void checkMerge(Scene raid)
    {
        auto original = raid.the(smallOoze);
        raid.summon(smallOoze, original.position);
        assert(raid.runUntil(() => raid.all(largeOoze).length == 1 && !raid.all(smallOoze).length, 8.seconds),
            raid.seen());
        auto joined = raid.the(largeOoze);
        foreach (count; 2 .. 5)
        {
            raid.summon(smallOoze, joined.position);
            assert(raid.runUntil(() {
                const aura = joined.auras.find(unstable);
                return aura !is null && aura.stacks == count;
            }, 8.seconds), raid.seen());
        }
        raid.summon(smallOoze, joined.position);
        assert(raid.runUntil(() => raid.cast_(69_832, joined.guid), 13.seconds), raid.seen());
    }
}
