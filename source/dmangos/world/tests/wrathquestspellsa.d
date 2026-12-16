/// The quest spells of Borean Tundra and Howling Fjord, from the quest item's use to its credit, on native data.
module dmangos.world.tests.wrathquestspellsa;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : msecs, seconds;
    import dmangos.protocol.pet : ClientPetCastSpell;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.packets : ClientTeleportAck;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classPaladin;
    import std.algorithm.searching : canFind, minElement;
    import std.format : format;
    import std.typecons : No;

    private enum uint northrend = 571;

    /// Borean Tundra's Amber Ledge and Coldarra.
    unittest
    {
        if (!haveRealData())
            return;
        auto party = new Scene(northrend, Position(3463, 5900, 146), [classPaladin], 72, withTerrain: true);
        play!(prisonBreak, abduction, artOfPersuasion, rescuingEvanor, drakeHunt, springingTheTrap)(party);
    }

    /// The rest of Borean Tundra.
    unittest
    {
        if (!haveRealData())
            return;
        auto party = new Scene(northrend, Position(3791, 4811, -13), [classPaladin], 72, withTerrain: true);
        play!(reCursive, masterAndServant, weaknessToLightning, bringEmBackAlive, cowardDelivery, landMines)(party);
    }

    /// Howling Fjord.
    unittest
    {
        if (!haveRealData())
            return;
        auto party = new Scene(northrend, Position(1570, -6250, 16), [classPaladin], 72, withTerrain: true);
        // (the last two leave creatures that attack, and the items are not used in combat)
        play!(guideOurSights, towersOfCertainDoom, bringDownThoseShields, someAssemblyRequired, theCleansing,
            wayToHisHeart, worgDisguise, rivenwoodCaptives, applyHeatAndStir)(party);
    }

    /// Each scene on its own: what the one before saw is forgotten.
    private void play(scenes...)(Scene party)
    {
        static foreach (scene; scenes)
        {
            party.forget();
            scene(party);
            party.stayWith = null;
        }
    }

    // -------------------------------------------------------------------
    // Amber Ledge
    // -------------------------------------------------------------------

    private void prisonBreak(Scene party)
    {
        enum uint quest = 11_587, key = 34_688, unlock = 45_441, prison = 187_561;
        party.giveQuest(quest);
        party.moveHeroes(Position(3485.3, 6114, 73.3));
        party.clear(party.hero.position, 60, []);
        auto cage = party.objects(prison).minElement!(go => Scene.distance(go.position, party.hero.position));
        assert(party.useItemOn(key, cage, unlock) == 0, "the key does not turn");
        assert(party.runUntil(() => count(party, quest) == 1, 12.seconds), party.seen());
        assert(heard(party, 24_543, 24_546), "no thanks from the prisoner\n" ~ party.seen());
    }

    private void abduction(Scene party)
    {
        enum uint quest = 11_590, binder = 34_691, bind = 45_611, sorcerer = 25_316, captive = 25_474;
        party.giveQuest(quest);
        party.moveHeroes(Position(3462, 6173, 72));
        auto caster = party.summon(sorcerer, Position(3464, 6176, 72));
        use(party, binder, bind, caster);
        party.run(7.seconds);
        assert(count(party, quest) == 0, "a sorcerer in full health was bound");
        party.hurtTo(caster, 20);
        use(party, binder, bind, caster);
        assert(party.runUntil(() => count(party, quest) == 1, 10.seconds), party.seen());
        assert(party.runUntil(() => party.find(captive) !is null, 2.seconds), "no captive\n" ~ party.seen());
        party.run(2.seconds);
        party.castTriggered(0, 45_739, party.hero.guid); // the quest handed in
        party.run(1.seconds);
        assert(!party.find(captive), "the captive stayed\n" ~ party.seen());
    }

    private void artOfPersuasion(Scene party)
    {
        enum uint quest = 11_648, needler = 34_811, needle = 45_634, prisoner = 25_478;
        party.giveQuest(quest);
        party.moveHeroes(Position(3632.5, 5898.5, 150.5));
        auto mage = party.the(prisoner);
        foreach (prick; 0 .. 5)
        {
            assert(count(party, quest) == 0, "credit before the fifth needle");
            use(party, needler, needle, mage);
            party.run(7.seconds);
            assert(heard(party, 24_735 + prick), format!"no answer to needle %s\n%s"(prick + 1, party.seen()));
        }
        assert(count(party, quest) == 1, party.seen());
    }

    private void rescuingEvanor(Scene party)
    {
        enum uint quest = 11_681, anzim = 25_356, evanor = 25_784;
        immutable tower = Position(3646.74, 5893.2, 174.48);
        party.moveHeroes(Position(3463, 5899, 146));
        assert(party.takeQuest(party.the(anzim), quest), "Warmage Anzim did not give the quest");
        assert(party.runUntil(() => party.cast_(45_883), 5.seconds), "no flight\n" ~ party.seen());
        // (the flight's end: the prison's platform)
        party.moveHeroes(Position(3211, 6080, 138.1));
        assert(party.runUntil(() => party.find(evanor) !is null, 150.seconds), party.seen());
        assert(party.runUntil(() => Scene.distance(party.hero.position, tower) < 5, 15.seconds), party.seen());
        assert(heard(party, 24_996), party.seen());
        party.heroes[0].write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(party.hero.guid, 0, 0));
    }

    // -------------------------------------------------------------------
    // Coldarra
    // -------------------------------------------------------------------

    private void drakeHunt(Scene party)
    {
        enum uint quest = 11_919, spear = 35_506, harpoon = 46_607, hatchling = 26_127, shield = 4914;
        party.giveQuest(quest);
        party.moveHeroes(Position(3590, 6650, 196));
        auto drake = party.summon(hatchling, Position(3596, 6650, 196));
        use(party, spear, harpoon, drake);
        assert(party.runUntil(() => party.hero.auras.find(46_691) !is null, 20.seconds), party.seen());
        assert(drake.auras.find(46_675), "the hatchling is not subdued");
        assert(count(party, quest) == 0, "credit before the shield");
        party.enterTrigger(shield);
        assert(count(party, quest) == 1, party.seen());
        assert(party.runUntil(() => party.cast_(46_696), 2.seconds), "not handed over\n" ~ party.seen());
        assert(!party.hero.auras.find(46_691), "the rope stayed");
        assert(party.runUntil(() => heard(party, 25_324) || heard(party, 25_326), 12.seconds), party.seen());
        assert(party.runUntil(() => party.map.creatureAt(drake.guid) is null, 14.seconds), "the hatchling stayed");
    }

    private void springingTheTrap(Scene party)
    {
        enum uint quest = 11_969, spark = 44_950, ignite = 62_272, keristrasza = 26_237;
        party.giveQuest(quest);
        party.moveHeroes(Position(4062, 7107, 170));
        use(party, spark, ignite);
        assert(party.runUntil(() => party.find(keristrasza) !is null, 5.seconds), party.seen());
        assert(party.runUntil(() => heard(party, 25_477), 120.seconds), party.seen());
        assert(party.runUntil(() => count(party, quest) == 1, 60.seconds), party.seen());
        assert(party.runUntil(() => party.cast_(46_814), 10.seconds), "no flight home\n" ~ party.seen());
        party.run(6.seconds);
    }

    // -------------------------------------------------------------------
    // The pools and the plains
    // -------------------------------------------------------------------

    private immutable Position pools = Position(3791, 4811, -13);

    private void reCursive(Scene party)
    {
        enum uint quest = 11_712, injector = 34_973, inject = 45_980, mechagnome = 25_814, survivor = 25_773;
        party.giveQuest(quest);
        party.moveHeroes(pools);
        party.run(400.msecs);
        auto gnome = party.the(mechagnome);
        party.clear(gnome.position, 60, [mechagnome]);
        party.moveHero(0, gnome.position);
        use(party, injector, inject, gnome);
        party.run(6.seconds);
        assert(count(party, quest) == 0, "a living mechagnome was changed");
        party.kill(gnome);
        use(party, injector, inject, gnome);
        assert(party.runUntil(() => count(party, quest) == 1, 8.seconds), party.seen());
        assert(party.find(survivor), "no gnome rose");
        assert(party.runUntil(() => heard(party, 24_967, 24_974), 4.seconds), party.seen());
        party.run(8.seconds);
        assert(!party.find(survivor), "the survivor stayed");
    }

    private void masterAndServant(Scene party)
    {
        enum uint quest = 11_730, screwdriver = 35_116, reprogram = 46_023;
        static immutable uint[2][] robots = [[25_752, 46_063], [25_753, 46_068], [25_758, 46_058], [25_792, 46_066],
            [25_793, 46_034]];
        party.giveQuest(quest);
        party.moveHeroes(pools);
        party.run(400.msecs);
        party.clear(pools, 60, []);
        foreach (done, const ref robot; robots)
        {
            auto wreck = party.summon(robot[0], Position(pools.x + 2, pools.y, pools.z));
            party.kill(wreck);
            party.castTriggered(0, reprogram, wreck.guid);
            assert(party.runUntil(() => count(party, quest) == done + 1, 2.seconds), party.seen());
            assert(party.cast_(robot[1]), format!"robot %s not called back\n%s"(robot[0], party.seen()));
        }
        // (the item itself, as the client uses it, at something it is not for)
        auto gnome = party.summon(25_814, Position(pools.x + 2, pools.y, pools.z));
        party.kill(gnome);
        use(party, screwdriver, reprogram, gnome);
        party.run(16.seconds);
        assert(count(party, quest) == robots.length, "the screwdriver worked on a mechagnome");
    }

    private void weaknessToLightning(Scene party)
    {
        enum uint quest = 11_896, rod = 35_352, power = 46_432, powerOnPlayer = 46_424;
        party.giveQuest(quest);
        party.moveHeroes(pools);
        party.run(400.msecs);
        party.clear(pools, 60, []);
        auto robot = party.summon(25_752, Position(pools.x + 2, pools.y, pools.z));
        party.hurtTo(robot, 90);
        use(party, rod, power, robot);
        assert(party.runUntil(() => robot.auras.find(power) !is null, 8.seconds), party.seen());
        party.kill(robot);
        assert(party.runUntil(() => count(party, quest) == 1, 4.seconds), party.seen());
        party.castTriggered(0, powerOnPlayer, party.hero.guid);
        assert(party.hero.auras.find(powerOnPlayer));
        party.castTriggered(0, 46_550, party.hero.guid); // handed in
        assert(!party.hero.auras.find(powerOnPlayer), "the storm's power stayed");
    }

    private void bringEmBackAlive(Scene party)
    {
        enum uint quest = 11_690, snaffle = 34_954, ride = 45_875, kodo = 25_596, deliver = 45_877;
        party.giveQuest(quest);
        party.moveHeroes(Position(3104, 6244, 99));
        auto steed = party.the(kodo);
        party.moveHero(0, steed.position);
        party.run(1.seconds); // (its illness is cast as it comes into sight)
        party.clear(steed.position, 60, [kodo]);
        use(party, snaffle, ride, steed);
        assert(party.runUntil(() => heard(party, 24_885), 5.seconds), "not cured\n" ~ party.seen());
        assert(!steed.auras.find(45_771), "still infected");
        // At Torp's farm the rider lets it go (the first button of the kodo's bar).
        petCast(party, steed, deliver);
        assert(party.runUntil(() => count(party, quest) == 1, 4.seconds), party.seen());
        assert(party.cast_(48_204), "no word at the delivery\n" ~ party.seen());
        party.run(2.seconds);
        assert(party.map.creatureAt(steed.guid) is null, "the kodo stayed");
    }

    private void cowardDelivery(Scene party)
    {
        enum uint quest = 11_711, gun = 34_971, flare = 45_958, deserter = 25_761, officer = 25_759;
        party.giveQuest(quest);
        party.moveHeroes(Position(2942, 5379, 60.7));
        party.clear(party.hero.position, 60, []);
        use(party, gun, flare);
        party.run(2.seconds);
        assert(!party.find(officer), "an officer came for nobody");
        party.castTriggered(0, 45_963, party.hero.guid); // the quest's start: the deserter follows
        party.run(2.seconds);
        assert(party.find(deserter), party.seen());
        party.run(60.seconds);
        use(party, gun, flare);
        assert(party.runUntil(() => party.find(officer) !is null, 3.seconds), party.seen());
        assert(party.runUntil(() => party.questState(quest) == QuestState.complete, 15.seconds), party.seen());
        party.run(1.seconds);
        assert(!party.find(deserter), "the deserter stayed");
    }

    private void landMines(Scene party)
    {
        party.castTriggered(0, 45_750, party.hero.guid);
        assert(party.castCount(45_749) == 1 && party.castCount(47_839) == 1, party.seen());
    }

    // -------------------------------------------------------------------
    // Howling Fjord
    // -------------------------------------------------------------------

    private void guideOurSights(Scene party)
    {
        enum uint quest = 11_232, flare = 33_335, mark = 43_076;
        party.giveQuest(quest);
        party.moveHeroes(Position(1577, -6252, 15.7));
        use(party, flare, mark);
        assert(party.runUntil(() => count(party, quest) == 1, 4.seconds), party.seen());
        assert(heard(party, 22_784), party.seen());
        assert(party.runUntil(() => party.cast_(43_081), 12.seconds), "the cannon kept still\n" ~ party.seen());
    }

    private void towersOfCertainDoom(Scene party)
    {
        enum uint quest = 11_245, flare = 33_323, mark = 49_634, northwest = 24_087;
        party.giveQuest(quest);
        party.moveHeroes(Position(1911, -4037, 271.3));
        party.run(400.msecs);
        party.clear(party.hero.position, 60, []);
        party.the(northwest);
        use(party, flare, mark);
        assert(party.runUntil(() => count(party, quest) == 1, 4.seconds), party.seen());
        assert(party.runUntil(() => party.castBy(northwest, 43_069), 20.seconds), "no cannonfire\n" ~ party.seen());
    }

    private void applyHeatAndStir(Scene party)
    {
        enum uint mix = 43_375, balanced = 33_617, empty = 33_614;
        party.moveHeroes(Position(446.6, -4630, 246));
        bool failed() { return [43_376, 43_378, 43_970].canFind!(failure => party.castCount(failure)); }
        foreach (attempt; 0 .. 60)
        {
            party.castTriggered(0, mix, party.hero.guid);
            if (party.hero.inventory.count(balanced) && failed())
                break;
            party.hero.inventory.destroyCount(empty, uint.max); // (what each failure leaves)
        }
        assert(party.hero.inventory.count(balanced), "never the balanced concoction\n" ~ party.seen());
        assert(failed(), party.seen());
    }

    private void someAssemblyRequired(Scene party)
    {
        enum uint quest = 11_310, kit = 33_613, assemble = 43_392, abomination = 23_575, control = 42_168;
        party.giveQuest(quest);
        party.moveHeroes(Position(1911, -4037, 271.3));
        party.run(400.msecs);
        party.clear(party.hero.position, 60, []);
        party.run(8.seconds); // (the kit is not used in combat)
        use(party, kit, assemble);
        assert(party.runUntil(() => party.find(abomination) !is null, 8.seconds), party.seen());
        auto brute = party.the(abomination);
        assert(party.runUntil(() => brute.auras.find(control) !is null, 3.seconds), "not steered\n" ~ party.seen());
        enum uint explosion = 42_166, thunderclap = 61_359;
        assert(brute.petData.knows(explosion) && brute.petData.knows(thunderclap), "its bar is empty");
        petCast(party, brute, explosion);
        assert(party.runUntil(() => party.cast_(explosion), 3.seconds), party.seen());
        party.run(6.seconds);
        assert(!party.find(abomination), "the abomination stayed");
    }

    private void rivenwoodCaptives(Scene party)
    {
        enum uint quest = 11_296, cocoon = 24_210;
        immutable wood = Position(2275, -3273, 154.8);
        party.giveQuest(quest);
        party.moveHeroes(wood);
        foreach (attempt; 0 .. 30)
        {
            party.kill(party.summon(cocoon, wood));
            party.run(2.seconds);
            if (count(party, quest))
                break;
        }
        assert(count(party, quest), "no scout in thirty cocoons\n" ~ party.seen());
        assert(party.runUntil(() => heard(party, 22_945, 22_952), 10.seconds), party.seen());
    }

    private void bringDownThoseShields(Scene party)
    {
        enum uint quest = 11_399, controller = 33_960, shield = 43_874, crystal = 24_464;
        party.giveQuest(quest);
        // (a crystal of its own on the cleared tower: the Mur'gul camps attack, and the item is not used in combat)
        auto scourge = party.summon(crystal, Position(1914, -4037, 271.3));
        party.run(8.seconds);
        assert(scourge.auras.find(shield), "the crystal has no shield");
        use(party, controller, 50_133);
        assert(party.runUntil(() => !scourge.auras.find(shield), 20.seconds), party.seen());
        assert((scourge.values.unitFlags & 0x100) == 0, "the crystal cannot be attacked");
        party.kill(scourge);
        assert(party.runUntil(() => count(party, quest) == 1, 2.seconds), party.seen());
    }

    private void theCleansing(Scene party)
    {
        enum uint quest = 11_317, shrine = 186_649, turmoil = 27_959;
        party.giveQuest(quest);
        party.moveHeroes(Position(3036, -5094, 722.7));
        party.use(party.objects(shrine)[0]);
        assert(party.runUntil(() => party.find(turmoil) !is null, 60.seconds), party.seen());
        assert(party.runUntil(() => heard(party, 27_369), 12.seconds), party.seen());
        auto self = party.the(turmoil);
        assert(party.runUntil(() => self.ai.inCombat, 10.seconds), "it does not attack\n" ~ party.seen());
        party.kill(self);
        assert(party.runUntil(() => count(party, quest) == 1, 3.seconds), party.seen());
        assert(party.hero.auras.find(50_237), "no Slow Fall for the way down\n" ~ party.seen());
    }

    private void wayToHisHeart(Scene party)
    {
        enum uint quest = 11_472, net = 40_946, fish = 34_127, fishSpell = 44_454, bull = 24_786, follower = 24_804;
        enum uint cow = 24_797;
        party.giveQuest(quest);
        // (at a school of the fish, its spell focus)
        party.moveHeroes(Position(233.7, -3067.9, 0));
        foreach (cast_; 0 .. 8)
        {
            use(party, net, 21_014);
            party.run(4.seconds);
            if (party.hero.inventory.count(fish))
                break;
        }
        assert(party.hero.inventory.count(fish) >= 3, "no fish in eight casts\n" ~ party.seen());
        immutable shore = Position(116, -3375, 3.3);
        party.moveHeroes(shore);
        party.useCarriedItem(fish, SpellTargets(mask: TargetFlags.unit,
            unit: party.summon(bull, Position(120, -3377, 3.2)).guid), fishSpell);
        assert(party.runUntil(() => party.find(follower) !is null, 4.seconds), party.seen());
        party.summon(cow, Position(118, -3372, 3.3));
        assert(party.runUntil(() => party.questState(quest) == QuestState.complete, 10.seconds), party.seen());
    }

    private void worgDisguise(Scene party)
    {
        enum uint disguise = 43_369, mark = 68_347;
        party.castTriggered(0, disguise, party.hero.guid);
        assert(party.hero.auras.find(mark), party.seen());
        party.heroes[0].session.character.auras.removeAura(party.hero.auras.find(disguise));
        assert(!party.hero.auras.find(mark), "the mark stayed without the disguise");
    }

    // -------------------------------------------------------------------

    /// The first character has `item` in its bags and uses it, at `target` if one is given.
    private ubyte use(Scene party, uint item, uint spell, Creature target = null)
    {
        if (!party.hero.inventory.count(item))
        {
            party.heroes[0].session.character.storeLoot(item, 1, 0, No.sendError);
            party.listen();
        }
        return party.useCarriedItem(item, target is null ? SpellTargets(TargetFlags.self)
            : SpellTargets(mask: TargetFlags.unit, unit: target.guid), spell);
    }

    /// A button of the bar of the creature the first character steers.
    private void petCast(Scene party, Creature steered, uint spell)
    {
        const request = ClientPetCastSpell(steered.guid, 1, spell, 0, SpellTargets.init).encode();
        party.heroes[0].write(request.opcode, request.body_);
        party.listen();
    }

    private uint count(Scene party, uint quest) { return party.hero.questStatus[quest].mobCount[0]; }

    /// Whether a line of the broadcast texts `first` to `last` was said, or whispered.
    private bool heard(Scene party, uint first, uint last = 0)
    {
        foreach (id; first .. (last ? last : first) + 1)
        {
            const line = id in party.w.context.worldData.npcs.broadcastTexts;
            assert(line !is null, format!"no broadcast text %s"(id));
            if (party.texts.canFind!(t => t.text == line.text(female: false) || t.text == line.text(female: true)))
                return true;
        }
        return false;
    }
}
