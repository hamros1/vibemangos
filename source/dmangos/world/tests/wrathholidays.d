/// 3.3.5a's holidays on the installed client data and world: the Bountiful Tables, the Crown Chemical apothecaries,
/// Love is in the Air's trail, Midsummer's torches and Ahune, Hallow's End, Brewfest, the Lunar Festival and Winter Veil.
module dmangos.world.tests.wrathholidays;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.protocol.pet : ClientPetCastSpell;
    import dmangos.scripting : msecs, seconds;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.packets : ClientGossipSelectOption, ClientGuid;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.tests.realscriptkit_raids : Scene;
    import dmangos.world.tests.realspelltests : haveRealData;
    import std.algorithm.searching : canFind;
    import std.conv : text;
    import std.typecons : Yes;

    private enum ubyte warrior = 1, paladin = 2, priest = 5;

    /// The holidays' game events.
    private enum ushort midsummer = 1, loveIsInTheAir = 8, hallowsEnd = 12, brewfest = 26, pilgrimsBounty = 2026;

    /// A holiday begins: what it puts in the world is there.
    private void celebrate(Scene scene, ushort holiday)
    {
        scene.w.context.calendar.gameEvents.start(holiday, on: true);
        scene.run(11.seconds); // (a map hears of its events every ten)
    }

    private bool heard(Scene scene, uint line)
    {
        const words = scene.w.context.worldData.npcs.broadcastTexts[line].text(female: false);
        return scene.texts.canFind!(t => t.text == words);
    }

    private uint stacksOf(Scene scene, uint spell, size_t k = 0)
    {
        const aura = scene.hero(k).auras.find(spell);
        return aura is null ? 0 : aura.stacks;
    }

    private uint carried(Scene scene, uint entry)
    {
        uint count;
        foreach (item; scene.hero.inventory.all())
            if (item.entry == entry)
                count += item.count;
        return count;
    }

    private void lose(Scene scene, uint spell)
    {
        if (auto aura = scene.hero.auras.find(spell))
            scene.heroes[0].session.character.auras.removeAura(aura);
        scene.listen();
    }

    /// The first character's triggered `spell` at the spot `at`.
    private void castAtSpot(Scene scene, uint spell, Position at)
    {
        scene.heroes[0].session.character.spells.castSpell(scene.w.context.worldData.spells.spell(spell), spotAt(at),
            Yes.triggered, 0);
        scene.listen();
    }

    private SpellTargets spotAt(Position at)
    {
        SpellTargets targets;
        targets.mask = TargetFlags.destLocation;
        targets.dest = [at.x, at.y, at.z];
        return targets;
    }

    // Pilgrim's Bounty

    private enum uint table = 32_823;
    private immutable uint[5] chairs = [34_812, 34_823, 34_819, 34_824, 34_822];
    private immutable uint[5] feasts = [61_784, 61_785, 61_788, 61_786, 61_787];

    private void sit(Scene party, Creature chair, size_t k = 0)
    {
        party.moveHero(k, chair.position);
        party.heroes[k].write(Opcode.CMSG_SPELLCLICK, ClientGuid(chair.guid));
        assert(party.runUntil(() => party.hero(k).movement.transportGuid == chair.guid, 4.seconds),
            text("not seated: ", party.seen()));
    }

    private void press(Scene party, Creature chair, uint spell, ulong target, size_t k = 0)
    {
        const request = ClientPetCastSpell(chair.guid, 1, spell, 0,
            target ? SpellTargets(mask: TargetFlags.unit, unit: target) : SpellTargets.init).encode();
        party.heroes[k].write(request.opcode, request.body_);
        party.run(3200.msecs); // (its three seconds of rest)
    }

    /// Sharing a Bountiful Feast: five helpings at each of the chairs.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 14_064, turkeyHelpings = 61_842, turkeyFed = 65_414;
        auto party = new Scene(0, Position(-5082.28, -790.14, 495.68), [paladin], 20, withTerrain: true);
        celebrate(party, pilgrimsBounty);
        if (party.find(table) is null)
            party.summon(table, Position(-5082.28, -792.14, 495.68, 1.869));
        party.giveQuest(quest);
        party.run(8.seconds);
        foreach (i, entry; chairs)
        {
            auto chair = party.the(entry);
            sit(party, chair);
            foreach (bite; 0 .. 5)
                press(party, chair, feasts[i], 0);
            if (i == 0)
                assert(stacksOf(party, turkeyHelpings) == 5 && stacksOf(party, turkeyFed), party.seen());
            party.heroes[0].write(Opcode.CMSG_REQUEST_VEHICLE_EXIT, null);
            party.run(1.seconds);
        }
        assert(party.questState(quest) == QuestState.complete, party.seen());
        assert(!stacksOf(party, turkeyHelpings), "the helpings stayed");
    }

    /// Food passed to another chair can be eaten there, once; and cannot before.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint passTurkey = 66_250, turkeyServing = 61_807, canEatTurkey = 61_801, turkeyHelpings = 61_842,
            passed = 66_373;
        auto party = new Scene(0, Position(-5082.28, -790.14, 495.68), [paladin, warrior], 20, withTerrain: true);
        celebrate(party, pilgrimsBounty);
        if (party.find(table) is null)
            party.summon(table, Position(-5082.28, -792.14, 495.68, 1.869));
        party.run(8.seconds);
        auto turkey = party.the(34_812), pie = party.the(34_822);
        sit(party, turkey, 0);
        sit(party, pie, 1);
        press(party, pie, 61_784, 0, 1);
        assert(!stacksOf(party, turkeyHelpings, 1), "turkey eaten where there was none");
        press(party, turkey, passTurkey, pie.guid);
        assert(pie.auras.find(turkeyServing) && pie.auras.find(canEatTurkey), party.seen());
        assert(party.cast_(passed), "the pass was not counted");
        press(party, pie, 61_784, 0, 1);
        assert(stacksOf(party, turkeyHelpings, 1) == 1, party.seen());
        assert(!pie.auras.find(turkeyServing) && !pie.auras.find(canEatTurkey), "the serving is not used up");
    }

    /// The Turkinator: the hunter hears of ten and of forty.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint turkey = 32_820, tracker = 62_014, triumph = 62_021;
        auto party = new Scene(0, Position(-9118, 320, 93), [paladin], 80, withTerrain: true);
        foreach (n; 1 .. 41)
        {
            auto bird = party.summon(turkey, party.hero.position);
            party.kill(bird);
            party.run(400.msecs);
            if (n == 9)
                assert(!heard(party, 33_163) && stacksOf(party, tracker) == 9, text(stacksOf(party, tracker)));
            if (n == 10)
                assert(heard(party, 33_163), party.seen());
        }
        assert(heard(party, 33_167) && stacksOf(party, triumph) && !stacksOf(party, tracker), party.seen());
    }

    // Love is in the Air

    private enum uint hummel = 36_296, frye = 36_272, baxter = 36_565;
    private immutable Position laboratory = Position(-209, 2214, 79.9);

    private Creature hummelOf(Scene party)
    {
        auto boss = party.find(hummel);
        if (boss is null)
            boss = party.summon(hummel, Position(-208.1, 2217.39, 79.85, 4.817));
        party.run(1.seconds);
        return boss;
    }

    /// The Crown Chemical Co.: three to be killed, Hummel lying down until the others are dead.
    unittest
    {
        if (!haveRealData())
            return;
        auto party = new Scene(33, laboratory, [paladin, priest], 80, withTerrain: true);
        celebrate(party, loveIsInTheAir);
        auto boss = hummelOf(party);
        assert(party.find(frye) !is null && party.find(baxter) !is null, "his colleagues are not there");
        party.gossip(boss, [0]);
        assert(party.runUntil(() => boss.ai.inCombat, 16.seconds), party.seen());
        assert(heard(party, 38_586) && heard(party, 38_600) && heard(party, 38_591));
        assert(party.runUntil(() => party.the(frye).ai.inCombat && party.the(baxter).ai.inCombat, 20.seconds),
            party.seen());
        party.run(25.seconds);
        assert(party.cast_(68_607, boss.guid) && party.cast_(68_821), party.seen());
        assert(party.castBy(baxter, 68_948), party.seen());
        assert(party.castBy(frye, 68_799) || party.castBy(frye, 68_841), party.seen());
        assert(party.cast_(68_610) && party.cast_(68_957), "no Crazed Apothecary blew up");
        assert(party.cast_(68_798) || party.cast_(68_614), "no vial's spill");
        party.kill(boss); // (his script has him feign it)
        party.run(1.seconds);
        assert(boss.alive && heard(party, 38_597) && boss.auras.find(29_266), party.seen());
        party.kill(party.the(frye));
        party.run(1.seconds);
        assert(boss.alive);
        party.kill(party.the(baxter));
        party.run(1.seconds);
        assert(!boss.alive && heard(party, 38_596) && heard(party, 38_595), party.seen());
        assert(boss.lootRecipient && boss.loot !is null, "nothing to loot");
    }

    /// One neutralizer at a time.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint perfume = 68_529, cologne = 68_530;
        auto party = new Scene(33, laboratory, [paladin], 80, withTerrain: true);
        celebrate(party, loveIsInTheAir);
        party.castTriggered(0, perfume, party.hero.guid);
        assert(stacksOf(party, perfume));
        party.castTriggered(0, cologne, party.hero.guid);
        assert(stacksOf(party, cologne) && !stacksOf(party, perfume), "both scents neutralized");
    }

    /// Pilfering Perfume: the crate only in the uniform, the delivery only with the crate.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 24_656, inspector = 38_066, uniform = 71_450, crate = 71_459;
        auto party = new Scene(0, Position(-8867.86, 650, 97), [paladin], 20, withTerrain: true);
        celebrate(party, loveIsInTheAir);
        auto giver = party.find(inspector);
        if (giver is null)
            giver = party.summon(inspector, Position(-8867.86, 652.65, 97));
        assert(party.takeQuest(giver, quest));
        party.run(1.seconds);
        assert(stacksOf(party, uniform), party.seen());
        lose(party, uniform);
        party.enterTrigger(5703);
        assert(!stacksOf(party, crate) && party.questState(quest) == QuestState.incomplete);
        party.moveHeroes(Position(-8867.86, 650, 97));
        party.gossip(giver, [0]);
        party.run(1.seconds);
        assert(stacksOf(party, uniform), "no other disguise");
        party.enterTrigger(5704);
        assert(party.questState(quest) == QuestState.incomplete, "delivered without the crate");
        party.enterTrigger(5703);
        party.run(1.seconds);
        assert(stacksOf(party, crate), party.seen());
        party.enterTrigger(5704);
        party.run(1.seconds);
        assert(party.questState(quest) == QuestState.complete && !stacksOf(party, uniform) && !stacksOf(party, crate),
            party.seen());
    }

    /// Hot On The Trail, and A Friendly Chat's ledger.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 24_849, chat = 24_657, snivel = 37_715, ledger = 49_915;
        auto party = new Scene(0, Position(-8867.86, 650, 97), [paladin], 20, withTerrain: true);
        celebrate(party, loveIsInTheAir);
        party.giveQuest(quest);
        foreach (i, trigger; [5710u, 5711, 5712])
        {
            party.enterTrigger(trigger);
            assert(party.runUntil(() => party.hero.questStatus[quest].mobCount[i] == 1, 14.seconds),
                text(trigger, ": ", party.seen()));
        }
        assert(party.questState(quest) == QuestState.complete);
        party.giveQuest(chat);
        auto him = party.summon(snivel, party.hero.position);
        party.gossip(him, [0, 0, 0]);
        party.run(1.seconds);
        assert(carried(party, ledger) == 1, party.seen());
    }

    /// Something Stinks: a guard analyzed no longer reeks, and is counted.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 24_655, guard = 68, perfumed = 71_507, analysis = 70_192, analyzed = 71_508;
        auto party = new Scene(0, Position(-8867.86, 650, 97), [paladin], 20, withTerrain: true);
        celebrate(party, loveIsInTheAir);
        party.giveQuest(quest);
        auto him = party.summon(guard, party.hero.position);
        him.ai.castFor(perfumed, him.guid, Yes.triggered);
        party.run(400.msecs);
        assert(him.auras.find(perfumed) !is null);
        party.castTriggered(0, analysis, him.guid);
        party.run(400.msecs);
        assert(him.auras.find(perfumed) is null && him.auras.find(analyzed) !is null, party.seen());
        assert(party.hero.questStatus[quest].mobCount[0] == 1);
        assert(party.runUntil(() => him.auras.find(perfumed) !is null, 70.seconds), "he never reeked again");
    }

    // The Midsummer Fire Festival

    /// Torch Tossing: the training begins with the quest, and eight marked braziers hit are its end.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 11_731, giver = 25_975, training = 45_716, target = 25_535, controller = 25_536,
            marked = 45_723, torches = 34_862, toss = 45_732;
        auto party = new Scene(1, Position(8708, 928, 16), [paladin], 20, withTerrain: true);
        celebrate(party, midsummer);
        if (party.find(target) is null)
            foreach (at; [Position(8716.7, 936.4, 16.6), Position(8722, 933.6, 17.8), Position(8721.1, 923.8, 18.2)])
                party.summon(target, at);
        if (party.find(controller) is null)
            party.summon(controller, Position(8717, 928, 17));
        auto master = party.find(giver);
        if (master is null)
            master = party.summon(giver, Position(8706, 934.9, 14.9));
        assert(party.takeQuest(master, quest));
        party.run(600.msecs);
        assert(stacksOf(party, training), "no training");
        foreach (n; 0 .. 200)
        {
            Creature brazier;
            foreach (one; party.all(target))
                if (one.auras.find(marked) !is null)
                    brazier = one;
            if (brazier !is null)
                party.useCarriedItem(torches, spotAt(brazier.position), toss);
            party.run(600.msecs);
            if (party.questState(quest) == QuestState.complete)
                break;
        }
        assert(party.questState(quest) == QuestState.complete && !stacksOf(party, training), party.seen());
    }

    /// Torch Catching: four caught in a row where they come down; one missed, and they are counted anew.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 11_657, fling = 46_747, flying = 45_669, caught = 45_693, missed = 45_676;
        auto party = new Scene(0, Position(-8828, 858, 99.5), [paladin], 80, withTerrain: true); // (Stormwind's fire)
        celebrate(party, midsummer);
        party.giveQuest(quest);
        party.castTriggered(0, fling, party.hero.guid);
        assert(party.runUntil(() => party.cast_(missed), 12.seconds), party.seen());
        assert(!stacksOf(party, caught) && party.questState(quest) == QuestState.incomplete);
        // Caught where it is flung from itself: the torch at its feet.
        foreach (n; 1 .. 5)
        {
            castAtSpot(party, flying, party.hero.position);
            party.run(400.msecs); // (the next flies for three seconds)
            assert(n == 4 || stacksOf(party, caught) == n, text(n, ": ", stacksOf(party, caught)));
        }
        assert(party.questState(quest) == QuestState.complete && !stacksOf(party, caught), party.seen());
    }

    /// The menu of the object of `entry`, its first option chosen.
    private void chooseAt(Scene scene, uint entry)
    {
        const objects = scene.objects(entry);
        assert(objects.length, text("no object ", entry));
        const guid = objects[0].guid;
        scene.heroes[0].write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(guid));
        scene.listen();
        scene.heroes[0].write(Opcode.CMSG_GOSSIP_SELECT_OPTION, ClientGossipSelectOption(guid: guid, option: 0));
        scene.listen();
    }

    /// Ahune: his Ice Stone disturbed, he rises; beaten, he does not again.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint ahune = 25_740, iceStone = 187_882;
        auto party = new Scene(547, Position(-69.9, -165, -2.4), [paladin, priest], 80, withTerrain: true);
        celebrate(party, midsummer);
        chooseAt(party, iceStone);
        assert(party.runUntil(() => party.find(ahune) !is null, 14.seconds), party.seen());
        party.kill(party.the(ahune));
        party.run(1.seconds);
        chooseAt(party, iceStone);
        party.run(14.seconds);
        assert(party.find(ahune) is null, "he rose again");
    }

    /// A ribbon pole used: a dancer, and its Ribbon Dance.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint pole = 181_605, dance = 29_175;
        auto party = new Scene(0, Position(1785, 222, 59.7), [paladin], 20, withTerrain: true);
        celebrate(party, midsummer);
        assert(party.objects(pole).length, "no pole");
        party.heroes[0].write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(party.objects(pole)[0].guid));
        party.run(8.seconds);
        assert(stacksOf(party, dance), party.seen());
    }

    // Hallow's End, Brewfest, the Lunar Festival, Winter Veil

    /// An innkeeper's trick or treat: a treat or a costume, and not again for an hour.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint trickOrTreat = 24_751, recently = 24_755, treatBag = 20_393;
        immutable uint[] tricks = [24_753, 24_712, 24_708, 24_735, 24_710, 24_723];
        auto party = new Scene(571, Position(5804, 624, 648), [paladin], 80, withTerrain: true);
        uint treats, tricked;
        foreach (n; 0 .. 12)
        {
            party.castTriggered(0, trickOrTreat, party.hero.guid);
            party.run(400.msecs);
            assert(stacksOf(party, recently), "not marked");
            lose(party, recently);
            foreach (spell; tricks)
                if (stacksOf(party, spell))
                {
                    tricked++;
                    lose(party, spell);
                }
        }
        treats = carried(party, treatBag);
        assert(treats && tricked && treats + tricked == 12, text(treats, " treats, ", tricked, " tricks"));
    }

    /// The Headless Horseman called at his shrine; one at a time.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint horseman = 23_682, shrine = 186_267;
        auto party = new Scene(189, Position(1776, 1347, 20), [paladin, priest], 80, withTerrain: true);
        celebrate(party, hallowsEnd);
        chooseAt(party, shrine);
        assert(party.runUntil(() => party.find(horseman) !is null, 14.seconds), party.seen());
        chooseAt(party, shrine);
        party.run(14.seconds);
        assert(party.all(horseman).length == 1, "two of him");
    }

    /// The Horseman's Conflagration burns away a twentieth of its victim's health each second.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint conflagration = 42_380, warrior = 28_732;
        auto scene = new Scene(230, Position(893, -131, -49.6), [paladin], 80, withTerrain: true);
        scene.godlike = scene.heroes[0].session.character.gmSession.godModeCheat = false;
        auto foe = scene.summon(warrior, Position(897, -131, -49.6));
        const whole = scene.hero.values.health;
        foe.ai.castFor(conflagration, scene.hero.guid, Yes.triggered);
        assert(scene.hero.auras.find(conflagration) !is null, text(foe.ai.castRefusal));
        scene.run(1200.msecs);
        const lost = 100.0 * (whole - scene.hero.values.health) / scene.hero.values.maxHealth;
        assert(lost > 4 && lost < 7, text("a tick took ", lost, " percent")); // (and a blow of the foe's, at most)
    }

    /// Coren Direbrew insulted to his face fights; an apology is no insult.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint coren = 23_872;
        auto party = new Scene(230, Position(893, -131, -49.6), [paladin, priest], 80, withTerrain: true);
        celebrate(party, brewfest);
        auto boss = party.find(coren);
        if (boss is null)
            boss = party.summon(coren, Position(891.84, -129.18, -49.66, 5.25));
        party.gossip(boss, [0, 1]);
        party.run(4.seconds);
        assert(!boss.ai.inCombat, "he fights over an apology");
        party.gossip(boss, [0, 0]);
        assert(party.runUntil(() => boss.ai.inCombat, 4.seconds), party.seen());
    }

    /// A brew's after-effect and its empty bottle; Elune's Blessing's quest; a kiss; a mount made a reindeer.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint gassy = 49_864, belch = 49_860, brew = 42_254, emptyBottle = 38_626;
        enum uint blessingQuest = 8868, blessing = 26_393, mistletoe = 26_218;
        enum uint charger = 23_214, reindeerSpell = 25_860, swiftReindeer = 25_859;
        auto party = new Scene(571, Position(5804, 624, 648), [paladin], 80, withTerrain: true);
        party.castTriggered(0, gassy, party.hero.guid);
        lose(party, gassy);
        party.run(400.msecs);
        assert(party.cast_(belch), party.seen());
        party.castTriggered(0, brew, party.hero.guid);
        party.run(400.msecs);
        assert(carried(party, emptyBottle) == 1, party.seen());

        party.giveQuest(blessingQuest);
        castAtSpot(party, blessing, party.hero.position);
        party.run(400.msecs);
        assert(party.questState(blessingQuest) == QuestState.complete, party.seen());

        party.castTriggered(0, mistletoe, party.hero.guid);
        party.run(400.msecs);
        assert(carried(party, 21_519) + carried(party, 21_212) + carried(party, 34_191) >= 1, party.seen());

        party.castTriggered(0, charger, party.hero.guid);
        party.run(400.msecs);
        party.castTriggered(0, reindeerSpell, party.hero.guid);
        party.run(400.msecs);
        assert(stacksOf(party, swiftReindeer) && !stacksOf(party, charger), party.seen());
    }

    /// The Dungeon Finder's holiday dungeon: in beside the boss, whose death is its end, rewarded once a day.
    unittest
    {
        import dmangos.world.social.dungeonfinder : enterDungeonFinderDungeon;
        import dmangos.world.social.dungeonqueue : dungeonDone;

        if (!haveRealData())
            return;
        enum uint dungeon = 288, slot = dungeon | 1 << 24, reward = 54_537;
        auto party = new Scene(33, laboratory, [paladin, priest], 80, withTerrain: true);
        celebrate(party, loveIsInTheAir);
        auto me = party.heroes[0].session.character;
        auto group = party.w.context.groups.of(me.state.guid);
        if (group is null)
        {
            group = party.w.context.groups.newGroup();
            assert(group.addLeaderInvite(me.state.guid, me.state.name));
            group.create();
            group.addMember(party.hero(1).guid, party.hero(1).name);
        }
        assert(enterDungeonFinderDungeon(me, dungeon, party.w.context.clientData, party.w.context.worldData));
        assert(me.state.mapId == 33 && Scene.distance(me.state.position, Position(-238.075, 2166.43, 88.853)) < 1);
        uint[ulong] randoms = [me.state.guid: dungeon];
        ubyte[ulong] roles;
        group.formedForDungeon(slot, roles, randoms);
        auto boss = hummelOf(party);
        party.moveHeroes(boss.position);
        party.gossip(boss, [0]);
        assert(party.runUntil(() => boss.ai.inCombat && party.the(frye).ai.inCombat, 40.seconds), party.seen());
        party.kill(party.the(frye));
        party.kill(party.the(baxter));
        party.run(1.seconds);
        assert(!(group.dungeonFlags & dungeonDone));
        party.kill(boss);
        party.run(1.seconds);
        assert(!boss.alive, "he is still up");
        assert(group.dungeonFlags & dungeonDone, "the dungeon is not done");
        assert(carried(party, reward) == 1, "no reward");
    }
}

static if (isWotlk)
/// A flame warden of Northrend has the fire honored during Midsummer alone, and once each year.
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.character.quests : QuestStatus;

    enum uint honor = 13_485;
    auto scene = new Scene(571, Position(3791.78, 4811.03, -13.05), [warrior], 80, withTerrain: true);
    auto quests = scene.heroes[0].session.character.quests;
    const quest = scene.w.context.worldData.quests.quest(honor);
    scene.w.context.calendar.gameEvents.start(midsummer, on: false);
    scene.run(11.seconds);
    assert(!quests.canTake(*quest), "the fire is honored out of its season");
    celebrate(scene, midsummer);
    assert(quests.canTake(*quest), "the fire is not honored in its season");
    QuestStatus done = QuestStatus(honor, QuestState.complete, true);
    done.timer = 2020; // (a year gone by)
    scene.hero.questStatus[honor] = done;
    assert(quests.canTake(*quest) && !quests.questRewarded(honor), "honored once, it is never again");
    scene.hero.questStatus.remove(honor);
    scene.giveQuest(honor, complete: true);
    quests.rewardQuest(*quest, 0);
    assert(quests.questRewarded(honor) && !quests.canTake(*quest), "it is honored twice a year");
}
