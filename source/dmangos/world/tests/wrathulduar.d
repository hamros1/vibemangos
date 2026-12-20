/// Ulduar against the 3.3.5a client data and imported world.
module dmangos.world.tests.wrathulduar;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.protocol.npc : ClientGossipSelectOption, ClientNpcGuid;
    import dmangos.protocol.packet : ClientGuid;
    import dmangos.protocol.pet : ClientPetCastSpell;
    import dmangos.scripting : EncounterState, msecs, seconds, tag;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.buildings : BuildingState;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classPaladin, classPriest, classWarrior, realData,
        spawnOf;
    import std.algorithm.searching : all, any;

    private enum uint ulduar = 603, leviathan = 33_113, siegeEngine = 33_060, keeper = 33_686, colossus = 33_237;
    private enum uint seat = 33_114, turret = 33_142, device = 33_143, gate = 194_630, courtyard = 194_631;
    private enum uint demolisher = 33_109, mechanic = 33_167, loadCatapult = 64_414, throwPassenger = 62_324;
    private enum uint towerOfStorms = 194_377, ram = 62_345;
    private enum uint towers = tag!"ulduar.siege_towers", ready = tag!"ulduar.siege_ready";
    private enum uint state = tag!"ulduar.leviathan", started = tag!"ulduar.siege_started";
    private enum uint ignis = 33_118, commander = 33_210, razorscale = 33_186, xt = 33_293, heart = 33_329;
    private enum uint firstHarpoon = 194_542, secondHarpoon = 194_541;
    private enum uint forge = tag!"ulduar.ignis", razor = tag!"ulduar.razorscale", phase = tag!"ulduar.razorscale_phase";
    private enum uint scrapyard = tag!"ulduar.xt_002", heartbreak = tag!"ulduar.xt_002_hard_mode";
    private enum uint kologarn = 32_930, leftArm = 32_933, rightArm = 32_934, livingStone = 195_046, auriaya = 33_515;
    private enum uint brundir = 32_857, steelbreaker = 32_867, molgeim = 32_927, defender = 34_035, essence = 34_098;
    private enum uint walkway = tag!"ulduar.kologarn", assembly = tag!"ulduar.assembly", sanctum = tag!"ulduar.auriaya";
    private enum uint hodir = 32_845, thorim = 32_865, freya = 32_906, mimiron = 33_350, vezax = 33_271;
    private enum uint hodirState = tag!"ulduar.hodir", thorimState = tag!"ulduar.thorim", freyaState = tag!"ulduar.freya";
    private enum uint mimironState = tag!"ulduar.mimiron", vezaxState = tag!"ulduar.vezax";
    private enum uint keepersFreed = tag!"ulduar.keepers_freed", corridorState = tag!"ulduar.thorim_corridor";
    private enum uint vezaxHard = tag!"ulduar.vezax_hard", keeperGate = 194_255;

    unittest
    {
        if (!haveRealData())
            return;
        runUlduar(0);
        runUlduar(1);
        expirePlanetarium();
        checkHeraldOfTheTitans();
        partKeepers();
    }

    /// A Storm Tempered Keeper whose fellow dies grows strong for good.
    private void partKeepers()
    {
        enum uint first = 33_699, second = 33_722, vengefulSurge = 63_630;
        auto raid = new Scene(ulduar, spawnOf(ulduar, first), [classWarrior, classPaladin], 80);
        raid.run(400.msecs);
        auto one = raid.the(first), other = raid.the(second);
        raid.clear(one.position, 80, [first, second]);
        raid.engage(one);
        raid.run(1.seconds);
        assert(other.ai.inCombat, "the keepers did not fight as one");
        raid.kill(other);
        assert(raid.runUntil(() => one.auras.find(vengefulSurge) !is null, 5.seconds), raid.seen());
    }

    private void runUlduar(ubyte mode)
    {
        const ubyte[] classes = mode ? [classWarrior, classPaladin, classWarrior, classPriest, classMage]
            : [classWarrior, classPaladin, classWarrior];
        auto raid = new Scene(ulduar, spawnOf(ulduar, keeper), classes, 80, raidDifficulty: mode);
        startSiege(raid);
        destroyTower(raid);
        openCourtyard(raid);
        defeatLeviathan(raid, mode);
        ventureIntoForge(raid, mode);
        pinRazorscale(raid, mode);
        breakTheHeart(raid, mode);
        crossTheWalkway(raid, mode);
        defeatTheAssembly(raid, mode);
        faceAuriaya(raid);
        freeHodir(raid, mode);
        freeThorim(raid, mode);
        freeFreya(raid, mode);
        freeMimiron(raid, mode);
        defeatVezax(raid, mode);
        defeatYoggSaron(raid, mode);
        reachAlgalon(raid, mode);
    }

    private void freeHodir(Scene raid, ubyte mode)
    {
        raid.moveHeroes(spawnOf(ulduar, hodir));
        raid.run(400.msecs);
        auto boss = raid.the(hodir);
        assert(raid.all(32_938).length == (mode ? 8 : 4), "Hodir's helpers were not frozen");
        auto prison = raid.the(32_938);
        raid.placeHero(0, prison.position);
        raid.kill(prison);
        assert(raid.runUntil(() => raid.ask(hodirState) == EncounterState.inProgress, 2.seconds),
            "breaking the helpers out did not start Hodir");
        assert(raid.runUntil(() => raid.cast_(62_039) && raid.cast_(62_469, boss.guid), 23.seconds), raid.seen());
        assert(raid.runUntil(() => raid.objects(194_173).length && raid.cast_(61_968, boss.guid), 43.seconds),
            raid.seen());
        raid.kill(boss);
        assert(raid.runUntil(() => raid.ask(hodirState) == EncounterState.done, 3.seconds));
        raid.moveHeroes(Position(1965.9f, -194.7f, 432.7f));
        raid.run(400.msecs);
        assert(raid.objects(mode ? 194_308 : 194_307).length && raid.objects(mode ? 194_201 : 194_200).length,
            "Hodir's regular and timed caches did not appear");
    }

    private void freeThorim(Scene raid, ubyte mode)
    {
        raid.moveHeroes(Position(2134.9f, -263.7f, 419.84f));
        assert(raid.runUntil(() => raid.all(32_882).length != 0, 3.seconds), "Thorim's opening soldiers did not spawn");
        uint killed;
        foreach (entry; [32_882, 32_907, 32_883, 32_886])
            foreach (soldier; raid.all(entry))
            {
                raid.kill(soldier);
                ++killed;
            }
        assert(killed == (mode ? 6 : 5) && raid.ask(thorimState) == EncounterState.inProgress);
        auto lever = raid.objects(194_264)[0];
        raid.placeHero(0, lever.position);
        raid.use(lever);
        assert(raid.doorOpen(194_560), "Thorim's lever did not open the gauntlet");
        foreach (guardian; [32_872, 32_873])
        {
            raid.placeHero(0, spawnOf(ulduar, guardian));
            raid.run(400.msecs);
            auto guard = raid.the(guardian);
            raid.kill(guard);
            assert(!guard.alive, "a Thorim gauntlet guard was immune after its gate opened");
        }
        assert(raid.runUntil(() => raid.ask(corridorState) == 2, 1.seconds),
            "Thorim's gauntlet guards did not unlock the arena. " ~ raid.savedData());
        auto boss = raid.the(thorim);
        raid.placeHero(0, boss.position);
        raid.run(700.msecs);
        raid.engage(boss);
        assert(raid.runUntil(() => boss.position.z < 430, 3.seconds), "Thorim stayed on his balcony");
        raid.moveHeroes(boss.position);
        assert(raid.runUntil(() => raid.cast_(mode ? 64_390 : 62_131, boss.guid), 16.seconds), raid.seen());
        assert(raid.all(33_196).length == 1, "Sif left during Thorim's hard mode");
        raid.kill(boss);
        assert(raid.runUntil(() => raid.ask(thorimState) == EncounterState.done, 3.seconds));
        assert(raid.earned(mode ? 3183 : 3176), "Sif stayed: Lose Your Illusion");
        assert(raid.objects(mode ? 194_314 : 194_313).length, "Thorim's hard-mode cache did not appear");
    }

    private void freeFreya(Scene raid, ubyte mode)
    {
        raid.moveHeroes(spawnOf(ulduar, freya));
        raid.run(400.msecs);
        auto boss = raid.the(freya);
        raid.engage(boss);
        assert(raid.ask(freyaState) == EncounterState.inProgress);
        auto attunement = boss.auras.find(62_519);
        assert(attunement !is null && attunement.stacks == 150, "Freya did not start at 150 stacks");
        if (mode)
        {
            assert(raid.runUntil(() => raid.castCount(62_861) != 0, 20.seconds), raid.seen());
            assert(raid.castCount(62_861) == 3, "the Strengthened Iron Roots took hold of other than three");
        }
        const uint[] waves = [32_918, 33_203, 33_202, 32_919, 32_916];
        uint[6] order;
        foreach (wave; 0 .. 6)
        {
            assert(raid.runUntil(() {
                foreach (entry; waves)
                    if (raid.find(entry))
                        return true;
                return false;
            }, 12.seconds), "Freya's next allies did not come soon after the last were dead");
            order[wave] = raid.find(32_918) ? 0 : raid.find(33_203) ? 1 : 2;
            foreach (entry; waves)
                foreach (add; raid.all(entry))
                    raid.kill(add);
            raid.run(200.msecs);
            const aura = boss.auras.find(62_519);
            if (wave < 5)
                assert(aura !is null && aura.stacks < 150, "Freya's attunement did not fall after a wave");
            else
                assert(aura is null, "Freya retained Attunement after all six waves");
        }
        assert(order[0 .. 3] == order[3 .. 6], "Freya's allies changed their order");
        assert(raid.runUntil(() => raid.objects(194_902).length != 0, 10.seconds), "Freya did not start placing bombs");
        raid.kill(boss);
        assert(raid.runUntil(() => raid.ask(freyaState) == EncounterState.done, 3.seconds));
        assert(raid.earned(mode ? 3187 : 3179), "three elders stood: Knock, Knock, Knock on Wood");
        assert(raid.objects(mode ? 194_331 : 194_327).length, "Freya's three-elder cache did not appear");
    }

    private void freeMimiron(Scene raid, ubyte mode)
    {
        raid.moveHeroes(spawnOf(ulduar, mimiron));
        raid.run(400.msecs);
        auto button = raid.objects(194_739)[0];
        assert(!raid.ask(keepersFreed));
        raid.placeHero(0, button.position);
        raid.use(button);
        assert(raid.ask(mimironState) == EncounterState.inProgress, "Mimiron's Emergency Button did not start the fight");
        auto tank = raid.the(33_432);
        raid.moveHeroes(tank.position);
        assert(raid.runUntil(() => raid.cast_(mode ? 65_026 : 63_666, tank.guid) && raid.all(34_363).length,
            12.seconds), raid.seen());
        assert(raid.runUntil(() => raid.find(34_362) !is null && raid.cast_(64_566), 11.seconds),
            "Mimiron did not drop mines or his emergency flames never burned");
        auto mine = raid.the(34_362);
        raid.placeHero(1, mine.position);
        assert(raid.runUntil(() => raid.cast_(63_009, mine.guid), 4.seconds), "walking over a mine did not detonate it");
        raid.kill(tank);
        assert(raid.runUntil(() => raid.find(33_651) !is null, 10.seconds), "Mimiron never activated VX-001");
        auto torso = raid.the(33_651);
        raid.kill(torso);
        assert(raid.runUntil(() => raid.find(33_670) !is null, 10.seconds), "Mimiron never activated the Aerial Command Unit");
        auto head = raid.the(33_670);
        pullDown(raid, head);
        raid.kill(head);
        assert(raid.runUntil(() => raid.healthOf(tank) > 40 && raid.healthOf(torso) > 40 && raid.healthOf(head) > 40,
            12.seconds), "Mimiron's three components did not recombine");
        raid.kill(tank);
        assert(raid.runUntil(() => raid.healthOf(tank) > 40, 17.seconds),
            "an isolated component did not repair itself");
        raid.kill(tank);
        raid.kill(torso);
        raid.kill(head);
        assert(raid.runUntil(() => raid.ask(mimironState) == EncounterState.done, 3.seconds));
        assert(raid.earned(mode ? 3189 : 3180), "Mimiron's button was pushed: Firefighter");
        assert(raid.ask(keepersFreed) && raid.objects(mode ? 194_958 : 194_957).length, "Mimiron's emergency cache did not appear");
        raid.moveHeroes(Position(1903.96f, 252.69f, 418.04f));
        raid.run(400.msecs);
        assert(raid.doorOpen(keeperGate) && (raid.completedEncounters() & 0x780) == 0x780);
        raid.reload();
        assert(raid.doorOpen(keeperGate) && raid.ask(keepersFreed), "the Keeper gate stopped recognizing the completed wings");
    }

    /// The Aerial Command Unit follows its foe in the air; a Magnetic Core holds it on the ground, the weaker, for twenty
    /// seconds.
    private void pullDown(Scene raid, Creature head)
    {
        auto at = head.position;
        at.x += 14;
        at.z = raid.hero.position.z;
        raid.moveHeroes(at);
        assert(raid.runUntil(() => Scene.distance(Position(head.position.x, head.position.y, at.z), raid.hero.position) < 8,
            10.seconds), "the Aerial Command Unit hung where it was");
        const height = head.position.z;
        assert(height > at.z + 6, "the Aerial Command Unit came down by itself");
        auto below = head.position;
        below.z = at.z;
        raid.summon(34_068, below);
        assert(raid.runUntil(() => raid.wears(head, 64_436) && head.position.z < at.z + 3, 2.seconds),
            "the Magnetic Core did not pull the Aerial Command Unit down");
        raid.run(17.seconds);
        assert(head.position.z < at.z + 3, "the Magnetic Core let go early");
        assert(raid.runUntil(() => head.position.z > at.z + 6, 5.seconds), "the Aerial Command Unit did not rise again");
    }

    private void defeatVezax(Scene raid, ubyte mode)
    {
        import std.algorithm.searching : canFind;
        import dmangos.world.core.defines : Power;

        raid.moveHeroes(spawnOf(ulduar, vezax));
        raid.run(400.msecs);
        raid.forget();
        auto boss = raid.the(vezax);
        raid.engage(boss);
        raid.fallTo(boss, 2);
        assert(raid.ask(vezaxState) == EncounterState.inProgress);
        auto manaUser = raid.hero(1);
        manaUser.values.setPower(Power.mana, 0);
        assert(raid.runUntil(() => manaUser.powerRegenBlocked(Power.mana), 3.seconds), "Aura of Despair reached no player");
        const remaining = manaUser.values.power(Power.mana);
        assert(raid.runUntil(() => raid.cast_(62_661, boss.guid), 12.seconds), raid.seen());
        assert(manaUser.values.power(Power.mana) == remaining, "the player kept regenerating mana through Aura of Despair");
        assert(raid.runUntil(() => raid.find(33_488) !is null, 24.seconds), "Vezax did not summon any vapors");
        if (!mode)
        {
            auto vapor = raid.the(33_488);
            raid.placeHero(1, vapor.position);
            raid.kill(vapor);
            assert(raid.runUntil(() => raid.cast_(63_337, vapor.guid) && raid.cast_(63_338, vapor.guid), 4.seconds),
                "burst Saronite Vapor did not feed and damage the players standing in it");
            assert(manaUser.values.power(Power.mana) > remaining, "Saronite Vapor did not restore actual mana");
        }
        else
        {
            assert(raid.runUntil(() => raid.find(33_524) !is null, 157.seconds), "six intact vapors did not become the Animus");
            auto animus = raid.the(33_524);
            assert(boss.auras.find(63_364) !is null);
            assert(raid.runUntil(() => raid.cast_(63_420, animus.guid), 5.seconds), raid.seen());
            raid.kill(animus);
            assert(boss.auras.find(63_364) is null, "Saronite Barrier remained after the Animus died");
        }
        raid.kill(boss);
        assert(raid.ask(vezaxState) == EncounterState.done && raid.ask(vezaxHard) == (mode != 0) && boss.loot !is null);
        const uint[] rewards = mode ? [45_498, 45_511, 45_516, 45_517, 45_518, 45_519, 45_520]
            : [46_032, 46_033, 46_034, 46_035, 46_036];
        assert(boss.loot.items.canFind!(item => rewards.canFind(item.itemId)) == (mode != 0),
            "Vezax's extra loot did not match the Animus outcome");
        assert(raid.runUntil(() => !manaUser.powerRegenBlocked(Power.mana), 4.seconds), "Aura of Despair persisted after Vezax");
    }

    private void defeatYoggSaron(Scene raid, ubyte mode)
    {
        import std.algorithm.searching : canFind;
        import std.format : format;
        import dmangos.world.session.packets : ClientTeleportAck;

        enum state = tag!"ulduar.yogg", phase = tag!"ulduar.yogg_phase", vision = tag!"ulduar.yogg_vision";
        enum assistants = tag!"ulduar.yogg_keepers";
        enum uint saraEntry = 33_134, guardian = 33_136, avatar = 33_288, portalEntry = 34_072, brainEntry = 33_890;
        enum uint sanity = 63_050;
        if (!mode)
        {
            raid.moveHeroes(spawnOf(ulduar, 33_241));
            raid.run(400.msecs);
            auto helper = raid.the(33_241);
            raid.gossip(helper, [0]);
            assert(raid.ask(assistants) == 1, "Freya did not join the Yogg-Saron fight");
        }
        breakFree(raid);
        raid.moveHeroes(spawnOf(ulduar, saraEntry));
        raid.forget();
        auto staging = raid.hero().position;
        assert(raid.runUntil(() => raid.ask(state) == EncounterState.inProgress, 4.seconds), "Yogg-Saron did not start");
        assert(raid.hero().auras.find(sanity) !is null && raid.hero().auras.find(sanity).stacks == 100);
        foreach (i; 0 .. 8)
        {
            const recruited = raid.runUntil(() => raid.find(guardian) !is null, 15.seconds);
            assert(recruited, format!"No guardian in wave %s. Phase %s. Sara %s. %s"(
                i + 1, raid.ask(phase), raid.the(saraEntry).ai.inspectScript(), raid.seen()));
            auto add = raid.the(guardian);
            assert(add.position.distanceSq(staging) <= 17 * 17);
            raid.kill(add);
        }
        assert(raid.runUntil(() => raid.ask(phase) == 2 && raid.find(avatar) !is null, 18.seconds), "Sara did not transform");
        watchDeathRays(raid);
        assert(raid.runUntil(() => raid.all(portalEntry).length == (mode ? 10 : 4), 58.seconds),
            "Yogg-Saron did not open the correct number of vision portals");
        auto portal = raid.the(portalEntry);
        raid.placeHero(0, portal.position);
        click(raid, 0, portal);
        assert(raid.runUntil(() => raid.hero().position.z < 300 && raid.all(33_943).length != 0, 3.seconds),
            "clicking the portal did not carry the player into a vision");
        const ack = ClientTeleportAck(raid.hero().guid, 0, 0);
        raid.heroes[0].write(ClientTeleportAck.opcode, ack);
        auto illusions = raid.all(33_943);
        assert(illusions.length == (mode ? 8 : 6));
        foreach (add; illusions)
            raid.kill(add);
        const uint[3] doors = [194_637, 194_635, 194_636];
        assert(raid.runUntil(() => raid.doorOpen(doors[raid.ask(vision)]), 3.seconds), "the brain door stayed closed");
        auto brain = raid.the(brainEntry);
        raid.placeHero(0, brain.position);
        raid.forget();
        raid.hurtTo(brain, 29);
        const returned = raid.runUntil(() => raid.ask(phase) == 3 && raid.hero().position.z > 310, 5.seconds);
        assert(returned, format!"Brain HP %.1f%%, unit flags %x, phase %s, player z %.1f. %s"(
            raid.healthOf(brain), brain.values.unitFlags, raid.ask(phase), raid.hero().position.z, raid.seen()));
        raid.heroes[0].write(ClientTeleportAck.opcode, ack);
        auto boss = raid.the(avatar);
        assert(raid.healthOf(boss) <= 30.1);
        assert(raid.runUntil(() => raid.cast_(64_163, boss.guid) && raid.find(33_988) !is null, 15.seconds), raid.seen());
        if (mode)
            throwFragments(raid, boss);
        raid.kill(boss);
        assert(raid.runUntil(() => raid.ask(state) == EncounterState.done, 3.seconds));
        assert(boss.loot !is null && (raid.completedEncounters() & (1u << 12)));
        const uint[] rewards = mode ? [45_533, 45_534, 45_535, 45_536, 45_537] : [46_067, 46_068, 46_095, 46_096, 46_097];
        assert(boss.loot.items.canFind!(item => rewards.canFind(item.itemId)), "Yogg-Saron did not yield any hard-mode item");
        if (mode)
            assert(boss.loot.items.canFind!(item => item.itemId == 45_693), "Alone in the Darkness did not drop its reward");
        if (mode)
            assert(boss.loot.items.canFind!(item => item.itemId == reforgedHammer), "Val'anyr did not come back");
        raid.reload();
        assert(raid.ask(state) == EncounterState.done && !raid.find(saraEntry));
    }

    /// Four rays fall from the orb over Sara, warn, then burn and wander; those near madness are spared her Psychosis.
    private void watchDeathRays(Scene raid)
    {
        import dmangos.scripting : EntityRef;
        import dmangos.world.spells.scriptactions : setAuraStacks;

        enum uint orb = 33_882, ray = 33_881, searing = 63_883, psychosis = 63_795, sanity = 63_050;
        assert(raid.runUntil(() => raid.cast_(psychosis), 9.seconds), raid.seen());
        foreach (k; 0 .. raid.heroes.length)
            setAuraStacks(raid.map, EntityRef(raid.hero(k).guid), sanity, 30);
        raid.forget();
        assert(raid.runUntil(() => raid.find(orb) !is null, 22.seconds), "no Death Orb came");
        assert(!raid.cast_(psychosis), "Psychosis fell on one with little Sanity left");
        foreach (k; 0 .. raid.heroes.length)
            setAuraStacks(raid.map, EntityRef(raid.hero(k).guid), sanity, 100);
        assert(raid.runUntil(() => raid.said(34_348) && raid.all(ray).length == 4, 1.seconds), raid.seen());
        assert(!raid.castBy(ray, searing), "the Death Rays burned without warning");
        assert(raid.runUntil(() => raid.castBy(ray, searing), 8.seconds), raid.seen());
        auto first = raid.the(ray);
        const before = first.position;
        assert(raid.runUntil(() => Scene.distance(first.position, before) > 4, 5.seconds), "the Death Rays stood still");
    }

    /// Whoever loses a Constrictor Tentacle's Squeeze (Divine Shield, Ice Block) is free of it.
    private void breakFree(Scene raid)
    {
        enum uint constrictor = 33_983;
        enum uint[2] squeeze = [64_125, 64_126];
        auto tentacle = raid.summon(constrictor, raid.hero.position);
        raid.engage(tentacle);
        assert(raid.runUntil(() => raid.hero.movement.transportGuid == tentacle.guid, 3.seconds), "nobody was seized");
        raid.run(1.seconds);
        assert(tentacle.alive);
        foreach (spell; squeeze)
            if (auto aura = raid.hero.auras.find(spell))
                raid.heroes[0].session.character.auras.removeAura(aura);
        assert(raid.runUntil(() => !tentacle.alive && !raid.hero.movement.transportGuid, 2.seconds),
            "the tentacle held on without its Squeeze");
    }

    private enum uint reforgedHammer = 45_897;

    /// Val'anyr's fragments, thrown into Yogg-Saron's maw while he roars: the hammer is in his loot (quest 13629).
    private void throwFragments(Scene raid, Creature boss)
    {
        enum uint ancientHistory = 13_629, deafeningRoar = 64_189, inTheMaws = 64_184;

        raid.giveQuest(ancientHistory);
        raid.placeHero(0, boss.position);
        raid.castTriggered(0, inTheMaws, boss.guid);
        assert(!raid.wears(boss, inTheMaws), "the fragments went in while the maw was closed");
        raid.forget();
        assert(raid.runUntil(() => raid.cast_(deafeningRoar, boss.guid), 65.seconds), raid.seen());
        raid.placeHero(0, boss.position);
        raid.castTriggered(0, inTheMaws, boss.guid);
        assert(raid.wears(boss, inTheMaws), "the open maw refused the fragments");
    }

    private void reachAlgalon(Scene raid, ubyte mode)
    {
        enum opened = tag!"ulduar.algalon_opened", time = tag!"ulduar.algalon_time", state = tag!"ulduar.algalon";
        const uint consoleEntry = mode ? 194_752 : 194_628;
        raid.moveHeroes(Position(1646.18f, -174.69f, 427.25f));
        raid.run(500.msecs);
        auto control = raid.objects(consoleEntry)[0];
        raid.placeHero(0, control.position);
        raid.use(control);
        assert(!raid.ask(opened) && !raid.doorOpen(194_767), "the planetarium opened without its raid key");

        const uint key = mode ? 45_798 : 45_796;
        give(raid, key);
        raid.use(control);
        assert(raid.ask(opened) && raid.doorOpen(194_767), "the planetarium rejected its raid key");
        // (before any comes into his sight: he attacks whom he sees)
        assert(raid.ask(time) == 3_600 && raid.ask(state) == EncounterState.notStarted);
        const room = Position(1632.668f, -302.7656f, 417.3211f);
        raid.moveHeroes(room);
        raid.run(400.msecs);
        auto boss = raid.the(32_871);
        raid.forget();
        raid.engage(boss);
        assert(raid.ask(state) == EncounterState.inProgress);
        assert(raid.runUntil(() => raid.cast_(mode ? 64_592 : 64_395, boss.guid) && raid.all(32_955).length == 4,
            20.seconds), raid.seen());
        auto star = raid.the(32_955);
        const hiding = star.position;
        raid.placeHero(1, hiding);
        raid.kill(star, 1);
        assert(raid.runUntil(() => raid.hero(1).auras.find(62_168) !is null, 4.seconds), "the black hole did not shelter its player");
        assert(raid.hero(1).phaseMask == 16);
        raid.placeHero(1, room);
        assert(raid.runUntil(() => raid.hero(1).phaseMask == 1, 8.seconds), "leaving the black hole did not return the player");
        assert(raid.ask(time) < 3_600 && raid.ask(time) > 3_520);
        assert(raid.runUntil(() => raid.cast_(mode ? 64_584 : 64_443, boss.guid), 100.seconds), raid.seen());
        const stood = boss.position;
        Position away = stood;
        away.y -= 25;
        raid.moveHeroes(away);
        raid.run(6.seconds);
        assert(Scene.distance(boss.position, stood) < 2, "Algalon walked about in the midst of his Big Bang");
        assert(raid.all(32_955).length <= 4, "more than four Collapsing Stars shone");
        if (!mode)
        {
            assert(raid.runUntil(() => raid.wears(boss, 47_008), 280.seconds), "Algalon did not go berserk after six minutes");
            assert(!raid.cast_(64_487, boss.guid), "Algalon ended the raid two minutes early");
        }
        raid.hurtTo(boss, 19);
        assert(raid.runUntil(() => raid.all(34_097).length != 0, 10.seconds), "Algalon's Unleashed Dark Matter did not appear");
        raid.hurtTo(boss, 1);
        assert(raid.runUntil(() => raid.ask(state) == EncounterState.done, 5.seconds));
        assert(raid.objects(mode ? 194_822 : 194_821).length && (raid.completedEncounters() & (1u << 13)));
        assert(raid.earned(3_316) == !mode, "Herald is available only in the 10-player encounter");
        raid.reload();
        assert(raid.ask(state) == EncounterState.done && !raid.find(32_871), "Algalon respawned after the kill");
    }

    private enum HeraldGear { eligible, overCapArmor, overCapWeapon, upgradedWeapon, retry }

    /// The credit spell uses the gear of the whole raid and rechecks weapons after a real combat swap.
    private void checkHeraldOfTheTitans()
    {
        import dmangos.world.core.defines : equipmentSlotBack, equipmentSlotMainhand, equipmentSlotOffhand;

        enum state = tag!"ulduar.algalon";
        enum uint titanguard = 45_110, borealGuard = 45_877, drapeOfTheLithe = 45_224;
        enum uint flutteringSapphironDrape = 49_307, crusadersGlory = 47_967;
        const console = Position(1646.18f, -174.69f, 427.25f);
        const room = Position(1632.668f, -302.7656f, 417.3211f);
        foreach (gear; [HeraldGear.eligible, HeraldGear.overCapArmor, HeraldGear.overCapWeapon,
                HeraldGear.upgradedWeapon, HeraldGear.retry])
        {
            auto raid = new Scene(ulduar, console, [classWarrior, classWarrior], 80);
            give(raid, 45_796);
            raid.use(raid.objects(194_628)[0]);
            wearHeraldGear(raid, 1, gear == HeraldGear.overCapWeapon ? crusadersGlory : titanguard, equipmentSlotMainhand);
            wearHeraldGear(raid, 1, borealGuard, equipmentSlotOffhand); // a 232 shield also counts as a weapon
            const overCapArmor = gear == HeraldGear.overCapArmor || gear == HeraldGear.retry;
            wearHeraldGear(raid, 1, overCapArmor ? flutteringSapphironDrape : drapeOfTheLithe, equipmentSlotBack);
            raid.moveHeroes(room);
            raid.run(400.msecs);
            auto boss = raid.the(32_871);
            raid.engage(boss);
            assert(raid.ask(state) == EncounterState.inProgress);
            if (gear == HeraldGear.overCapWeapon)
                wearHeraldGear(raid, 1, titanguard, equipmentSlotMainhand); // downgrading after the pull cannot qualify
            else if (gear == HeraldGear.upgradedWeapon)
                wearHeraldGear(raid, 1, crusadersGlory, equipmentSlotMainhand); // item level 245
            else if (gear == HeraldGear.retry)
            {
                raid.moveHeroes(console);
                boss.ai.hostEvade();
                assert(raid.runUntil(() => raid.ask(state) == EncounterState.notStarted, 12.seconds), raid.seen());
                foreach (ref hero; raid.heroes)
                    hero.session.character.melee.leaveCombatNow();
                wearHeraldGear(raid, 1, drapeOfTheLithe, equipmentSlotBack);
                raid.moveHeroes(room);
                raid.engage(boss);
                assert(raid.ask(state) == EncounterState.inProgress);
            }
            raid.hurtTo(boss, 1);
            assert(raid.runUntil(() => raid.ask(state) == EncounterState.done, 5.seconds), raid.seen());
            const qualifies = gear == HeraldGear.eligible || gear == HeraldGear.retry;
            assert(raid.earned(3_316) == qualifies && raid.earned(3_316, 1) == qualifies,
                "the whole raid shares its attempt's eligibility");
        }
    }

    private void wearHeraldGear(Scene raid, size_t member, uint entry, ubyte slot)
    {
        import std.format : format;
        import std.typecons : No;
        import dmangos.protocol.item : ClientSwapInvItem;
        import dmangos.world.core.defines : inventorySlotBag0, inventorySlotItemEnd, inventorySlotItemStart;

        auto player = raid.heroes[member].session.character;
        player.storeLoot(entry, 1, 0, No.sendError);
        foreach (ubyte bagSlot; inventorySlotItemStart .. inventorySlotItemEnd)
            if (auto item = player.state.inventory[inventorySlotBag0, bagSlot])
                if (item.entry == entry)
                {
                    raid.heroes[member].write(Opcode.CMSG_SWAP_INV_ITEM, ClientSwapInvItem(bagSlot, slot));
                    raid.listen();
                    const worn = player.state.inventory.equipped(slot);
                    assert(worn !is null && worn.entry == entry, format!"could not equip %s in %s"(entry, slot));
                    return;
                }
        assert(0, format!"item %s is missing from the backpack"(entry));
    }

    private void expirePlanetarium()
    {
        enum time = tag!"ulduar.algalon_time", state = tag!"ulduar.algalon";
        const console = Position(1646.18f, -174.69f, 427.25f);
        const room = Position(1632.668f, -302.7656f, 417.3211f);
        auto raid = new Scene(ulduar, console, 1, classWarrior, 80);
        give(raid, 45_796);
        raid.use(raid.objects(194_628)[0]);
        raid.moveHeroes(room);
        raid.run(400.msecs);
        raid.engage(raid.the(32_871));
        raid.run(3.seconds);
        const beforeReload = raid.ask(time);
        raid.reload();
        assert(beforeReload < 3_600 && raid.ask(time) <= beforeReload && raid.ask(time) > 3_580,
            "reloading the instance stopped or reset Algalon's time limit");
        assert(raid.the(32_871) !is null && raid.ask(state) == EncounterState.notStarted);
        raid.w.now += 3_600.seconds;
        assert(raid.runUntil(() => raid.ask(time) == 0 && raid.find(32_871) is null, 45.seconds),
            "Algalon remained after the one-hour attempt window");
        raid.reload();
        assert(raid.find(32_871) is null && raid.ask(time) == 0, "Algalon returned after the time limit expired");
    }

    private void give(Scene raid, uint item)
    {
        import dmangos.world.character.inventory : InventoryResult, ItemPosCount;
        import dmangos.world.core.defines : nullBag, nullSlot;

        auto inventory = raid.heroes[0].session.character.inventory;
        ItemPosCount[] destinations;
        assert(inventory.canStoreNew(nullBag, nullSlot, destinations, item, 1) == InventoryResult.ok);
        assert(inventory.storeNew(destinations, item) !is null);
    }

    private void startSiege(Scene raid)
    {
        assert(!raid.ask(started), "the siege started without a raid choice");
        const allied = raid.the(keeper);
        raid.placeHero(0, allied.position);
        raid.heroes[0].write(Opcode.CMSG_GOSSIP_HELLO, ClientNpcGuid(allied.guid));
        raid.heroes[0].write(Opcode.CMSG_GOSSIP_SELECT_OPTION, ClientGossipSelectOption(guid: allied.guid, option: 0));
        assert(raid.ask(started) && raid.ask(towers) == 0b1111 && !raid.ask(ready));
        auto at = spawnOf(ulduar, siegeEngine);
        raid.placeHero(0, at);
        raid.run(300.msecs);
        auto engine = raid.the(siegeEngine);
        raid.placeHero(0, engine.position);
        click(raid, 0, engine);
        assert(raid.hero().movement.transportGuid == engine.guid, "the salvaged siege engine could not be boarded");
        raid.moveHeroes(allied.position);
    }

    private void destroyTower(Scene raid)
    {
        raid.moveHeroes(Position(337.5f, 317.5f, 407.6f));
        raid.run(400.msecs);
        auto target = raid.objects(towerOfStorms)[0];
        auto at = target.position;
        at.x -= 7;
        at.orientation = 0;
        auto vehicle = raid.summon(siegeEngine, at);
        raid.placeHero(0, at);
        click(raid, 0, vehicle);
        assert(raid.hero().movement.transportGuid == vehicle.guid);
        target.buildingHealth = 100;
        SpellTargets aim;
        aim.mask = TargetFlags.destLocation;
        aim.dest = [target.position.x, target.position.y, target.position.z];
        const request = ClientPetCastSpell(vehicle.guid, 1, ram, 0, aim).encode();
        raid.heroes[0].write(request.opcode, request.body_);
        assert(raid.runUntil(() => target.buildingState == BuildingState.destroyed, 5.seconds), raid.seen());
        assert(raid.ask(towers) == 0b1101, "the tower fell without changing the siege's active towers");
    }

    private void openCourtyard(Scene raid)
    {
        import std.format : format;

        raid.moveHeroes(Position(368, -13, 410));
        raid.run(400.msecs);
        auto giants = raid.all(colossus);
        assert(giants.length >= 2 && !raid.doorOpen(gate));
        uint killed;
        foreach (giant; giants)
            if (giant.spawn.x >= 350)
            {
                raid.kill(giant);
                assert(!giant.alive, "a gate colossus survived the final blow");
                raid.run(200.msecs);
                if (++killed == 1)
                    assert(!raid.ask(ready));
            }
        assert(killed == 2 && raid.ask(ready) && raid.doorOpen(gate),
            format!"gate colossi killed: %s, ready: %s, gate open: %s"(killed, raid.ask(ready), raid.doorOpen(gate)));
        raid.reload();
        assert(raid.ask(ready) && raid.ask(towers) == 0b1101 && raid.doorOpen(gate));
    }

    private void defeatLeviathan(Scene raid, ubyte mode)
    {
        auto boss = raid.the(leviathan);
        raid.moveHeroes(boss.position);
        auto staging = boss.position;
        staging.x -= 14;
        auto tank = raid.summon(siegeEngine, staging);
        raid.placeHero(0, staging);
        click(raid, 0, tank);
        raid.engage(boss);
        assert(raid.runUntil(() => raid.cast_(62_374, boss.guid), 5.seconds), raid.seen());
        assert(tank.auras.find(62_374) !is null && !raid.doorOpen(gate));
        assert(raid.cast_(64_482, boss.guid) && raid.cast_(65_075, boss.guid) && raid.cast_(65_077, boss.guid));
        assert(!raid.cast_(65_076, boss.guid), "the destroyed storm tower still buffed the boss");
        foreach (buff; [64_482, 65_075, 65_077])
            assert(boss.auras.find(buff) !is null, "an active tower's aura never reached Flame Leviathan");
        assert(raid.runUntil(() => raid.all(seat).length == 2, 4.seconds), raid.seen());

        foreach (round; 0 .. (mode ? 2 : 1))
        {
            if (round)
            {
                assert(!raid.cast_(62_475, boss.guid), "25-player Leviathan shut down with only two circuits");
                assert(raid.runUntil(() => raid.all(turret).length == 2, 19.seconds), "the two boarding turrets did not rearm");
            }
            foreach (i, riderSeat; raid.all(seat))
            {
                auto at = boss.position;
                at.x -= 14;
                at.y += cast(float)i * 8;
                auto launcher = raid.summon(demolisher, at);
                raid.placeHero(0, at);
                click(raid, 0, launcher);
                assert(raid.hero().movement.transportGuid == launcher.guid, "the Demolisher driver could not board");
                raid.run(200.msecs);
                auto loadingSeat = nearSeat(raid, launcher, mechanic);
                launchRider(raid, i + 1, launcher, loadingSeat, riderSeat);
                overloadCircuit(raid, i + 1, riderSeat);
            }
        }
        assert(raid.runUntil(() => raid.cast_(62_475, boss.guid), 6.seconds), raid.seen());
        assert(raid.ask(state) == EncounterState.inProgress);
        raid.kill(boss);
        raid.run(200.msecs);
        assert(raid.ask(state) == EncounterState.done && boss.loot !is null);
        const beyond = Position(763.88f, -11.89f, 410.30f);
        raid.moveHeroes(beyond);
        raid.run(300.msecs);
        assert(raid.doorOpen(courtyard));
        raid.reload();
        assert(raid.ask(state) == EncounterState.done && raid.doorOpen(courtyard));
    }

    private void overloadCircuit(Scene raid, size_t i, Creature riderSeat)
    {
        auto guard = nearSeat(raid, riderSeat, turret);
        auto control = nearSeat(raid, riderSeat, device);
        click(raid, i, control);
        assert(raid.hero(i).movement.transportGuid == riderSeat.guid, "the device fired while its turret was alive");
        raid.kill(guard, i);
        click(raid, i, control);
        assert(!raid.hero(i).movement.transportGuid, "using the overload device did not release its rider");
    }

    private void launchRider(Scene raid, size_t i, Creature launcher, Creature loadingSeat, Creature riderSeat)
    {
        raid.placeHero(i, loadingSeat.position);
        click(raid, i, loadingSeat);
        assert(raid.hero(i).movement.transportGuid == loadingSeat.guid, "the mechanic could not board the Demolisher");
        const load = ClientPetCastSpell(loadingSeat.guid, 1, loadCatapult, 0, SpellTargets.init).encode();
        raid.heroes[i].write(load.opcode, load.body_);
        assert(raid.runUntil(() => raid.hero(i).movement.transportGuid == launcher.guid, 5.seconds), raid.seen());
        const landing = riderSeat.position;
        SpellTargets aim;
        aim.mask = TargetFlags.destLocation;
        aim.dest = [landing.x, landing.y, landing.z];
        const fire = ClientPetCastSpell(launcher.guid, cast(ubyte)(i + 1), throwPassenger, 0, aim).encode();
        raid.heroes[0].write(fire.opcode, fire.body_);
        assert(raid.runUntil(() => raid.hero(i).movement.transportGuid == riderSeat.guid, 5.seconds), raid.seen());
    }

    private Creature nearSeat(Scene raid, Creature riderSeat, uint entry)
    {
        foreach (actor; raid.all(entry))
            if (actor.movement.transportGuid == riderSeat.guid)
                return actor;
        throw new Exception("Leviathan's seat is missing an accessory");
    }

    private void ventureIntoForge(Scene raid, ubyte mode)
    {
        const at = spawnOf(ulduar, ignis);
        raid.moveHeroes(at);
        raid.run(300.msecs);
        auto boss = raid.the(ignis);
        raid.engage(boss);
        assert(raid.ask(forge) == EncounterState.inProgress);
        assert(raid.runUntil(() => raid.cast_(mode ? 63_472 : 62_680, boss.guid) && raid.cast_(64_473, boss.guid),
            25.seconds), raid.seen());
        assert(raid.runUntil(() => raid.cast_(mode ? 65_723 : 65_722, boss.guid), 14.seconds), raid.seen());
        assert(raid.runUntil(() => raid.cast_(mode ? 63_536 : 62_836), 11.seconds), raid.seen());
        auto constructs = raid.all(33_121);
        raid.kill(boss);
        assert(raid.ask(forge) == EncounterState.done);
        assert(constructs.length && constructs.all!(c => !c.alive), "an Iron Construct outlived Ignis");
    }

    private void pinRazorscale(Scene raid, ubyte mode)
    {
        raid.moveHeroes(spawnOf(ulduar, commander));
        raid.run(400.msecs);
        auto ally = raid.the(commander);
        raid.moveHeroes(ally.position);
        raid.gossip(ally, [0]);
        assert(raid.runUntil(() => raid.ask(razor) == EncounterState.inProgress && raid.ask(phase) == 1, 1.seconds),
            "the Expedition Commander's gossip did not start Razorscale");
        const guns = mode ? [firstHarpoon, secondHarpoon, 194_543, 194_519] : [firstHarpoon, secondHarpoon];
        assert(raid.runUntil(() => raid.objects(guns[$ - 1]).length != 0, (mode ? 77 : 40).seconds),
            "the engineers did not repair the guns");
        foreach (i, entry; guns)
        {
            auto launcher = raid.objects(entry)[0];
            raid.placeHero(0, launcher.position);
            raid.use(launcher);
            if (i + 1 < guns.length)
                assert(raid.ask(phase) == 1);
        }
        auto dragon = raid.the(razorscale);
        assert(raid.runUntil(() => raid.ask(phase) == 2 && dragon.position.z < 393, 12.seconds), "Razorscale did not land");
        raid.moveHeroes(dragon.position);
        raid.hurtTo(dragon, 49);
        assert(raid.ask(phase) == 3 && !raid.objects(firstHarpoon).length && !raid.objects(secondHarpoon).length);
        assert(raid.runUntil(() => raid.cast_(mode ? 64_023 : 64_016, dragon.guid), 11.seconds), "no Flame Buffet");
        raid.kill(dragon);
        assert(raid.ask(razor) == EncounterState.done);
    }

    private void breakTheHeart(Scene raid, ubyte mode)
    {
        import std.format : format;

        raid.moveHeroes(spawnOf(ulduar, xt));
        raid.run(300.msecs);
        auto boss = raid.the(xt);
        raid.engage(boss);
        assert(raid.ask(scrapyard) == EncounterState.inProgress);
        raid.hurtTo(boss, 74);
        auto exposed = raid.the(heart);
        assert(exposed.movement.transportGuid == boss.guid && exposed.movement.transportSeat == 1,
            "XT did not expose its original heart");
        const before = boss.values.health;
        const heartBefore = exposed.values.health;
        raid.hurtTo(exposed, 91);
        assert(exposed.values.health < heartBefore, "the exposed heart took no damage");
        const dealt = heartBefore - exposed.values.health;
        bool heartClosed()
        {
            foreach (scrapbot; raid.all(33_343))
                raid.kill(scrapbot);
            return exposed.movement.transportSeat == 0;
        }
        assert(raid.runUntil(&heartClosed, 33.seconds), "XT kept its heart exposed");
        assert(!raid.ask(heartbreak) && boss.values.health == before - dealt,
            format!"XT had %s health, heart took %s damage, XT finished at %s"(before, dealt, boss.values.health));
        raid.hurtTo(boss, 49);
        raid.kill(raid.the(heart));
        assert(raid.ask(heartbreak) && boss.auras.find(mode ? 64_193 : 65_737) !is null);
        assert(boss.values.health == boss.values.maxHealth, "Heartbreak did not refill XT's health");
        assert(raid.runUntil(() => raid.find(34_004) && raid.find(34_001), 35.seconds), raid.seen());
        raid.kill(boss);
        assert(raid.ask(scrapyard) == EncounterState.done);
    }

    private void crossTheWalkway(Scene raid, ubyte mode)
    {
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.spells.damage : spellDamage;

        raid.moveHeroes(spawnOf(ulduar, kologarn));
        raid.run(300.msecs);
        auto boss = raid.the(kologarn);
        raid.engage(boss);
        assert(raid.ask(walkway) == EncounterState.inProgress);
        auto arm = raid.the(rightArm);
        assert(raid.runUntil(() => passengerOf(raid, arm.guid) < raid.heroes.length, 27.seconds), raid.seen());
        const held = passengerOf(raid, arm.guid);
        size_t gripping;
        foreach (i; 0 .. raid.heroes.length)
            if (raid.hero(i).movement.transportGuid == arm.guid)
                ++gripping;
        assert(gripping == (mode ? 3 : 1), "Stone Grip seized the wrong number of players");
        assert(arm.auras.find(mode ? 64_225 : 64_224) !is null, "Stone Grip did not set its damage threshold");
        auto caster = Caster.of(raid.heroes[held == 0 ? 1 : 0].session.character);
        const hit = realData().spells.spell(48801); // Exorcism, with the raid's damage in one blow.
        assert(hit !is null);
        spellDamage(caster, hit, raid.map.unitOf(arm), mode ? 381_000 : 81_000, hit.casting.school);
        assert(raid.runUntil(() => raid.hero(held).movement.transportGuid != arm.guid, 3.seconds),
            "damage to the arm did not break Stone Grip");
        assert(passengerOf(raid, arm.guid) == raid.heroes.length, "Stone Grip left a player in the arm");
        const health = boss.values.health;
        raid.kill(raid.the(leftArm));
        assert(boss.values.health < health && raid.find(33_768), "the severed arm did not damage Kologarn and produce rubble");
        raid.kill(boss);
        raid.run(200.msecs);
        assert(raid.ask(walkway) == EncounterState.done);
        raid.moveHeroes(Position(1836.52f, -36.11f, 448.81f));
        raid.run(300.msecs);
        assert(raid.objects(livingStone + mode).length == 1, "Kologarn did not release its raid cache");
    }

    private void defeatTheAssembly(Scene raid, ubyte mode)
    {
        raid.moveHeroes(spawnOf(ulduar, steelbreaker));
        raid.run(300.msecs);
        auto finalMember = raid.the(steelbreaker);
        raid.engage(finalMember);
        assert(raid.ask(assembly) == EncounterState.inProgress);
        auto caster = raid.the(brundir), runemaster = raid.the(molgeim);
        assert(raid.runUntil(() => raid.find(33_705) !is null, 19.seconds), "Molgeim drew no Rune of Power");
        const rune = raid.the(33_705).position;
        assert([finalMember, caster, runemaster].any!(c => Scene.distance(c.position, rune) < 12),
            "the Rune of Power lay under none of the council");
        raid.forget();
        assert(raid.runUntil(() => raid.cast_(mode ? 63_481 : 61_869, caster.guid), 40.seconds), raid.seen());
        raid.kill(caster);
        assert(caster.alive, "Brundir died in the midst of his Overload");
        raid.run(8.seconds);
        raid.kill(caster);
        assert(!caster.alive && caster.loot is null && finalMember.auras.find(61_920) !is null);
        raid.kill(runemaster);
        assert(runemaster.loot is null && finalMember.auras.find(61_920).stacks == 2);
        assert(raid.runUntil(() => raid.cast_(mode ? 61_888 : 64_637, finalMember.guid), 12.seconds), raid.seen());
        raid.kill(finalMember);
        assert(raid.ask(assembly) == EncounterState.done && finalMember.loot !is null);
        assert(raid.earned(mode ? 2944 : 2941) && !raid.earned(mode ? 2942 : 2939), "I Choose You, Steelbreaker");
        assert(raid.completedEncounters() & (1u << 4), "the Assembly clear did not record its encounter credit");
    }

    private void faceAuriaya(Scene raid)
    {
        raid.moveHeroes(spawnOf(ulduar, auriaya));
        raid.run(300.msecs);
        auto boss = raid.the(auriaya);
        raid.engage(boss);
        assert(raid.ask(sanctum) == EncounterState.inProgress);
        assert(raid.runUntil(() => raid.find(defender) !is null, 65.seconds), raid.seen());
        auto cat = raid.the(defender);
        raid.kill(cat);
        assert(raid.runUntil(() => raid.find(essence) !is null, 4.seconds) && cat.alive);
        assert(raid.runUntil(() => cat.values.health == cat.values.maxHealth, 34.seconds),
            "the Feral Defender did not return after losing a life");
        raid.kill(boss);
        assert(raid.ask(sanctum) == EncounterState.done);
    }

    private size_t passengerOf(Scene raid, ulong vehicle)
    {
        foreach (i; 0 .. raid.heroes.length)
            if (raid.hero(i).movement.transportGuid == vehicle)
                return i;
        return raid.heroes.length;
    }

    private void click(Scene raid, size_t i, Creature target)
    {
        raid.heroes[i].write(Opcode.CMSG_SPELLCLICK, ClientGuid(target.guid));
        raid.listen();
    }
}
