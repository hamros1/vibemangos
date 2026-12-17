/// Northrend's quests and services that nothing answered: gossip that led nowhere, the harpoon guns, the flights to the
/// airships, the drake's way home, Crusaders' Pinnacle, Thalorien's last stand, and stopping experience.
module dmangos.world.tests.wrathoutdoorquests;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : EntityRef, msecs, seconds;
    import dmangos.world.character.player : PlayerFlags;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.protocol.pet : ClientPetCastSpell;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.vehicles.vehicle : boardVehicle;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classPaladin;
    import std.algorithm.searching : canFind, startsWith;
    import std.format : format;

    private Scene at(uint map, Position where) { return new Scene(map, where, [classPaladin], 80, withTerrain: true); }

    /// The count of objective `k` of `quest`.
    private uint done(Scene scene, uint quest, size_t k)
    {
        return scene.heroes[0].session.character.state.questStatus[quest].mobCount[k];
    }

    /// Making Peace: what Shaman Vekjik is told leads on to the word that makes it.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 12_573, vekjik = 28_315;
        auto speaker = at(571, Position(5535, 4470, -136));
        auto shaman = speaker.summon(vekjik, speaker.hero.position);
        speaker.giveQuest(quest);
        speaker.gossip(shaman, [0, 0]);
        assert(speaker.runUntil(() => speaker.questState(quest) == QuestState.complete, 5.seconds), speaker.seen());
    }

    /// The options' box: its text and price are sent, the price taken once; experience stops, and comes again.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint slahtz = 35_364;
        auto twink = new Scene(571, Position(5804, 624, 647), [classPaladin], 70, withTerrain: true);
        auto me = twink.heroes[0].session.character;
        auto keeper = twink.summon(slahtz, twink.hero.position);
        me.state.values.set!(imported!"dmangos.world.objects.updatefields".PLAYER_FIELD_COINAGE)(250_000);
        twink.gossip(keeper, [0]);
        twink.run(400.msecs);
        assert(me.state.hasFlag(PlayerFlags.noExperience) && me.state.money.amount == 150_000, "experience went on");
        const before = me.state.values.get!(imported!"dmangos.world.objects.updatefields".PLAYER_XP);
        me.explorer.giveXP(500);
        assert(me.state.values.get!(imported!"dmangos.world.objects.updatefields".PLAYER_XP) == before);
        twink.gossip(keeper, [0]); // (the only option shown now: to take it up again)
        twink.run(400.msecs);
        assert(!me.state.hasFlag(PlayerFlags.noExperience) && me.state.money.amount == 50_000, "experience did not come back");
        twink.gossip(keeper, [0]);
        twink.run(400.msecs);
        assert(!me.state.hasFlag(PlayerFlags.noExperience) && me.state.money.amount == 50_000, "stopped without the money");
        me.explorer.giveXP(500);
        assert(me.state.values.get!(imported!"dmangos.world.objects.updatefields".PLAYER_XP) == before + 500);
    }

    /// It Goes to 11...: the longhouse hit from the gun is credited, and its defenders come.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 11_421, gunEntry = 27_992, longhouse = 24_538, defender = 24_533;
        enum uint control = 50_331, harpoon = 43_986;
        auto gunner = at(571, Position(994, -5312, 176));
        gunner.giveQuest(quest);
        auto gun = gunner.the(gunEntry);
        gunner.castTriggered(0, control, gun.guid);
        gunner.run(400.msecs);
        assert(gunner.hero.movement.transportGuid == gun.guid, "no seat at the gun");
        const there = Position(1010, -5290, 176);
        gunner.summon(longhouse, there);
        const shot = ClientPetCastSpell(gun.guid, 1, harpoon, 0,
            SpellTargets(mask: TargetFlags.destLocation, dest: [there.x, there.y, there.z])).encode();
        gunner.heroes[0].write(shot.opcode, shot.body_);
        assert(gunner.runUntil(() => done(gunner, quest, 1) == 1, 5.seconds), gunner.seen());
        assert(gunner.all(defender).length == 4, "the defenders did not come");
        auto flier = gunner.all(defender)[0];
        const from = flier.position;
        gunner.run(4.seconds);
        assert(Scene.distance(from, flier.position) > 10, "the defender stood still");
    }

    /// Preparations for War: the flight to the Skybreaker takes its rider along and flies.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 13_418, rossem = 31_081, mount = 30_470;
        auto rider = at(571, Position(5805, 489, 657.5));
        rider.giveQuest(quest, complete: true);
        rider.gossip(rider.the(rossem), [0]);
        assert(rider.runUntil(() => rider.find(mount) !is null, 3.seconds), "no mount came");
        auto flier = rider.the(mount);
        rider.run(1.seconds);
        assert(rider.hero.movement.transportGuid == flier.guid, "the player was not seated");
        const from = flier.position;
        rider.run(20.seconds);
        assert(Scene.distance(from, flier.position) > 80, format!"it flew %s yards"(Scene.distance(from, flier.position)));
    }

    /// Cold Hearted: over the valley the drake flies home by itself and its riders count.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 12_856, drakeEntry = 29_709, prisonerEntry = 29_639;
        auto rescuer = at(571, Position(7295, -2418.7, 823.9));
        rescuer.giveQuest(quest);
        auto drake = rescuer.summon(drakeEntry, rescuer.hero.position);
        assert(boardVehicle(rescuer.heroes[0].session.character, drake, 0));
        auto prisoner = rescuer.summon(prisonerEntry, rescuer.hero.position);
        prisoner.ai.hostBoardVehicle(EntityRef(drake.guid), 1);
        assert(rescuer.runUntil(() => done(rescuer, quest, 1) == 1, 80.seconds), rescuer.seen());
        assert(done(rescuer, quest, 0) == 1, "the freed prisoner did not count");
        rescuer.run(1.seconds);
        assert(rescuer.hero.movement.transportGuid == 0, "the rider was not set down");
    }

    /// The Battle for Crusaders' Pinnacle: the banner held through the waves, Halof slain, the quest done.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 13_141, bannerEntry = 30_891, halof = 30_989;
        enum uint[] scourge = [30_984, 30_986, 30_987];
        auto holder = at(571, Position(6420, 420, 511.2));
        holder.giveQuest(quest);
        auto banner = holder.summon(bannerEntry, Position(6418.42, 422.97, 511.2, 5.81));
        uint slain;
        assert(holder.runUntil(() {
            foreach (entry; scourge)
                foreach (c; holder.all(entry))
                {
                    holder.kill(c);
                    ++slain;
                }
            return holder.find(halof) !is null;
        }, 300.seconds), holder.seen());
        assert(banner.alive && slain >= 20, format!"%s came"(slain));
        holder.kill(holder.the(halof));
        assert(holder.runUntil(() => holder.questState(quest) == QuestState.complete, 5.seconds), holder.seen());
        assert(holder.runUntil(() => holder.find(bannerEntry) is null && holder.find(31_003) is null, 20.seconds),
            "the crusaders stayed");
    }

    /// Thalorien Dawnseeker: his last stand, three waves and Morlen, then the credit and the remains again.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 24_535, remainsEntry = 37_552, morlen = 37_542;
        enum uint[] undead = [37_538, 37_539, 37_541];
        auto bearer = at(530, Position(11_794, -7068, 26.3));
        bearer.giveQuest(quest);
        auto remains = bearer.summon(remainsEntry, Position(11_792, -7066, 26.2));
        bearer.gossip(remains, [0]);
        assert(bearer.runUntil(() => bearer.find(37_205) !is null, 2.seconds), bearer.seen());
        uint waves;
        foreach (entry; undead)
        {
            assert(bearer.runUntil(() => bearer.find(entry) !is null, 80.seconds), bearer.seen());
            bearer.run(4.seconds);
            ++waves;
            foreach (c; bearer.all(entry))
                bearer.kill(c);
        }
        assert(bearer.runUntil(() => bearer.the(morlen).ai.inCombat, 15.seconds), bearer.seen());
        bearer.kill(bearer.the(morlen));
        assert(bearer.runUntil(() => bearer.questState(quest) == QuestState.complete, 8.seconds), bearer.seen());
        assert(bearer.runUntil(() => bearer.find(37_205) is null, 40.seconds), "Thalorien stayed");
    }

    /// The wormhole takes its maker where they choose, and nobody else.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint wormhole = 35_646, opening = 67_833;
        auto engineer = at(571, Position(5804, 624, 647));
        engineer.castTriggered(0, opening, engineer.hero.guid);
        assert(engineer.runUntil(() => engineer.find(wormhole) !is null, 12.seconds), "no wormhole opened");
        const from = engineer.hero.position;
        engineer.gossip(engineer.the(wormhole), [0]); // Borean Tundra
        engineer.run(1.seconds);
        assert(Scene.distance(from, engineer.hero.position) > 1000, "it led nowhere");
    }

    /// The squire's errand: a bank for three minutes, then it is tired.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint squireEntry = 33_238, ponyUp = 3736, tired = 67_334, bankErrand = 67_368;
        auto knight = at(571, Position(5804, 624, 647));
        auto squire = knight.summon(squireEntry, knight.hero.position);
        knight.gossip(squire, [0]);
        assert(!squire.auras.find(bankErrand), "an errand without the bridle");
        knight.w.db.saveAchievement(knight.hero.lowGuid, ponyUp, cast(uint) knight.w.context.unixTime);
        knight.restartAfterCrash();
        squire = knight.summon(squireEntry, knight.hero.position);
        knight.gossip(squire, [0]);
        knight.run(400.msecs);
        assert(squire.auras.find(bankErrand) && knight.hero.auras.find(tired), knight.seen());
        assert(Opcode.SMSG_SHOW_BANK in knight.opcodes, "no bank opened");
        knight.run(181.seconds, 1.seconds);
        assert(!squire.auras.find(bankErrand), "the errand went on");
    }

    /// Iron Rune Constructs and You: the relic read for five seconds by a player's construct.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 11_489, summonConstruct = 49_988, constructEntry = 24_821, relicEntry = 24_820, collect = 44_550;
        auto tester = at(571, Position(468, -5921, 309.5));
        tester.giveQuest(quest);
        tester.castTriggered(0, summonConstruct, tester.hero.guid);
        tester.run(400.msecs);
        auto construct = tester.the(constructEntry);
        auto relic = tester.the(relicEntry);
        construct.ai.hostCastAs(EntityRef(construct.guid), collect, EntityRef(relic.guid), true);
        tester.run(4.seconds);
        assert(done(tester, quest, 0) == 0, "credited before the data was read");
        assert(tester.runUntil(() => done(tester, quest, 0) == 1, 2.seconds), tester.seen());
    }

    /// Creatures that only swung: one with its claw, one that casts from where it stands, one run by rules.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint crawler = 24_478, clawGrasp = 49_978, overseer = 23_993, frostbolt = 12_737, slayer = 26_606, bite = 32_739;
        foreach (pair; [[crawler, clawGrasp], [overseer, frostbolt], [slayer, bite]])
        {
            auto prey = at(571, Position(5804, 624, 647));
            auto beast = prey.summon(pair[0], Position(5810, 624, 647));
            beast.ai.hostAttackBy(EntityRef(beast.guid), EntityRef(prey.hero.guid));
            assert(prey.runUntil(() => prey.castBy(pair[0], pair[1]), 20.seconds), format!"%s: %s"(pair[0], prey.seen()));
        }
    }

    /// The Scarlet Courier: he goes to the Inconspicuous Tree, finds who hides there, and calls the guards.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint courierEntry = 29_076;
        auto hidden = new Scene(609, Position(1640, -6030, 133), [classPaladin], 55, withTerrain: true);
        auto courier = hidden.summon(courierEntry, Position(1648, -6030, 133));
        hidden.run(1.seconds);
        assert(!courier.ai.inCombat, "he attacked without a tree");
        courier.ai.hostAttackBy(EntityRef(courier.guid), EntityRef(hidden.hero.guid));
        hidden.run(400.msecs);
        assert(courier.values.mountDisplayId == 0 && hidden.texts.canFind!(t => t.text.startsWith("What's this!?")), hidden.seen());
    }
}
