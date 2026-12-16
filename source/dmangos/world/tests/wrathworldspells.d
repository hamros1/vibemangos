/// Quests of the old world and Outland, feasts, herbs, proc auras and creatures' blows on 3.3.5a, played with their
/// items, objects and creatures. Each scene notes what failed; they are told together at its end.
module dmangos.world.tests.wrathworldspells;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import core.time : minutes, msecs, seconds;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells.aurahandlers : ProcFlag;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.spells.procs : ProcHit;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.wrathquestspellsb : Story;
    import std.algorithm.searching : any, count;
    import std.array : join;
    import std.format : format;
    import std.range : iota;
    import std.typecons : No, Yes;

    private enum uint easternKingdoms = 0, kalimdor = 1, outland = 530;
    private enum ubyte paladin = 2, deathKnight = 6;

    /// A creature of `entry` beside the player casts `spell` at him (or at itself).
    private Creature creatureCasts(Story s, uint entry, uint spell, bool atItself = false)
    {
        auto who = s.beside(entry);
        who.ai.castFor(spell, atItself ? who.guid : s.hero.guid, No.triggered);
        s.listen();
        return who;
    }

    /// One creature of `entry` casts `spell` at the player until he has `until` (some casts miss).
    private void sticks(Story s, uint entry, uint spell, uint until)
    {
        auto who = s.beside(entry);
        foreach (_; 0 .. 30)
        {
            if (s.wears(until))
                return;
            who.ai.castFor(spell, s.hero.guid, Yes.triggered);
            s.listen();
        }
    }

    /// The player's auras proc at `flags` with `other`.
    private void proc(Story s, uint flags, Creature other, uint spell = 0)
    {
        ProcHit hit;
        hit.spell = spell ? s.heroes[0].session.character.env.worldData.spells.spell(spell) : null;
        hit.damage = 500;
        s.heroes[0].session.character.auras.procAuras(flags, s.map.unit(other.guid), hit);
        s.listen();
    }

    private void losesAura(Story s, uint spell)
    {
        if (auto worn = s.hero.auras.find(spell))
            s.heroes[0].session.character.auras.removeAura(worn);
        s.listen();
    }

    private bool done(Story s, uint quest) { return s.questState(quest) == QuestState.complete; }

    private void runesAndRunebladed() // Runeforging: Preparation For Battle, The Emblazoned Runeblade
    {
        enum uint preparation = 12_842, fallenCrusader = 53_344, axe = 38_707;
        enum uint emblazoned = 12_619, wornSword = 38_607, emblazon = 51_770, runebladed = 38_631;
        auto s = new Story(Position(2493.4, -5642.4, 420.7), 55, 609, deathKnight);
        s.giveQuest(preparation);
        s.give(axe);
        SpellTargets targets;
        targets.mask = TargetFlags.item;
        foreach (item; s.hero.inventory.all())
            if (item.entry == axe)
                targets.item = item.fullGuid;
        const refusal = s.heroes[0].session.character.spells.castSpell(
            s.heroes[0].session.character.env.worldData.spells.spell(fallenCrusader), targets, Yes.triggered, 0);
        s.run(1.seconds);
        s.check(done(s, preparation), format!"the rune gave no credit (%s)"(refusal));
        s.giveQuest(emblazoned);
        s.give(wornSword);
        s.casts(emblazon);
        s.run(500.msecs);
        s.check(s.hero.inventory.count(runebladed) == 1 && s.hero.inventory.count(wornSword) == 0,
            "the sword was not emblazoned");
        s.end();
    }

    private void alcazAndCargo() // Survey Alcaz Island, Recover the Cargo!
    {
        enum uint survey = 11_142, surveyAura = 42_385, salvage = 42_287, strongbox = 33_041, mirefin = 23_701;
        auto s = new Story(Position(-2563, -4305, -18.5), 40, kalimdor);
        s.giveQuest(survey);
        s.casts(surveyAura);
        s.run(1.seconds);
        s.check(!done(s, survey), "surveyed before the flight was over");
        losesAura(s, surveyAura);
        s.check(done(s, survey), "the survey gave no credit");
        foreach (_; 0 .. 12)
            s.casts(salvage);
        s.run(1.seconds);
        s.check(s.hero.inventory.count(strongbox) > 0, "no strongbox in twelve wrecks");
        s.check(s.find(mirefin) !is null, "no murloc in twelve wrecks");
        s.end();
    }

    private void oozesZapped() // Corrosion Prevention
    {
        enum uint corrosion = 11_174, buster = 33_108, zap = 42_489, energized = 42_490, ooze = 4394, core = 23_832;
        auto s = new Story(Position(-3976.6, -3706.2, 43.4), 40, kalimdor);
        auto prey = s.beside(ooze, 8);
        s.run(5.seconds);
        s.check(!s.wears(energized), "charged without the quest");
        s.giveQuest(corrosion);
        s.await(() => s.wears(energized), 5.seconds, "no power core charged the player");
        s.mustUse(buster, zap, prey);
        s.await(() => s.count(corrosion) == 1, 8.seconds, "the zapped ooze gave no credit");
        s.end();
    }

    private void eyesChainsStones() // The Eyes of Grillok, Zuluhed the Whacked, Socrethar's Stone
    {
        enum uint grillok = 10_813, shard = 31_463, absorb = 38_554, eye = 19_440, held = 38_495;
        auto s = new Story(Position(-1330, 2353, 90.5), 70, outland);
        s.giveQuest(grillok);
        auto floating = s.beside(eye);
        s.mustUse(shard, absorb, floating);
        s.await(() => s.wears(held), 6.seconds, "the eye was not absorbed");
        s.check(s.map.creatureAt(floating.guid) is null || !floating.alive, "the eye is still there");
        s.await(() => s.count(grillok) == 1, 12.seconds, "the eye brought to its place gave no credit");
        s.check(!s.wears(held), "the eye was kept");

        enum uint whacked = 10_866, unlock = 38_790, key = 31_664, chains = 185_156;
        s.placeHero(0, Position(-4198, 383, 118));
        s.giveQuest(whacked);
        const refused = s.useItemOn(key, s.objects(chains)[0], unlock);
        s.await(() => s.count(whacked) == 1, 8.seconds, format!"Karynaku freed gave no credit (%s)"(refused));

        enum uint stone = 35_745, toSeat = 35_743, back = 35_744;
        s.placeHero(0, Position(4778.5, 3455.4, 104.2));
        s.run(1.seconds);
        s.casts(stone);
        const below = s.hero.area;
        s.placeHero(0, Position(4799.2, 3779.3, 211.6));
        s.run(1.seconds);
        s.casts(stone);
        s.check(s.cast_(toSeat) && s.cast_(back), format!"the stone's portals, in %s and %s"(below, s.hero.area));
        s.end();
    }

    private void fumpingAndTeleporters() // Fumping, The Big Bone Worm, Teleport This!
    {
        enum uint fumping = 39_238, gnome = 22_483, sifter = 22_482, bigFumping = 39_246, haiShulud = 22_038;
        enum uint clefthoof = 22_105;
        auto s = new Story(Position(-3787.8, 4805.3, -20.4), 70, outland);
        const before = s.all(gnome).length + s.all(sifter).length;
        s.casts(fumping);
        s.run(4.seconds);
        s.check(s.all(gnome).length + s.all(sifter).length == before + 1, "fumping brought nothing up");
        foreach (attempt; 0 .. 14)
        {
            auto carcass = s.beside(clefthoof);
            s.kill(carcass);
            s.casts(bigFumping);
            s.run(6.seconds);
            s.check(s.map.creatureAt(carcass.guid) is null, "the carcass stayed");
            if (s.find(haiShulud) !is null)
                break;
        }
        s.check(s.find(haiShulud) !is null, "Hai'shulud never came");

        enum uint teleport = 10_857, detonate = 38_920, forgelord = 16_943, control = 38_915, credit = 22_348;
        s.placeHero(0, Position(4700, 3299.5, 181.2));
        s.giveQuest(teleport);
        auto driven = s.beside(forgelord);
        driven.petOwner = s.hero.guid;
        driven.ai.castFor(detonate, driven.guid, Yes.triggered);
        s.run(1.seconds);
        s.check(s.count(teleport) == 1, "the teleporter blown up gave no credit");
        s.end();
    }

    private void vesselAndCobalt() // Badlands Reagent Run II, Gordunni Cobalt
    {
        enum uint vessel = 7866, channel = 9712, filled = 7867, guardian = 2726;
        auto s = new Story(Position(5807.8, 588.3, 661.6), 45);
        s.run(3.seconds); // (Honorless Target, cast as one arrives, ends a channel)
        auto drained = s.beside(guardian);
        drained.ai.scriptReactState(0); // (its blows would cut the channel short)
        s.mustUse(vessel, channel, drained);
        s.await(() => s.hero.inventory.count(filled) == 1, 8.seconds, "the vessel was not filled");
        s.check(s.hero.inventory.count(vessel) == 0, "the empty vessel was kept");

        enum uint trap = 19_395, cobalt = 144_064, junk = 177_681;
        auto f = new Story(Position(-3777.7, 192.4, 123.7), 45, kalimdor);
        foreach (_; 0 .. 12)
            f.casts(trap);
        f.check(f.objects(cobalt).length > 0 && f.objects(junk).length > 0,
            format!"%s mounds of cobalt, %s of junk"(f.objects(cobalt).length, f.objects(junk).length));
        f.failures = s.failures ~ f.failures;
        f.end();
    }

    private void denouncedAndDisguised() // The Denouncement; disguises; the way back through the portals
    {
        enum uint denouncement = 12_273, rod = 37_438, compulsion = 48_712, jordan = 27_237;
        auto s = new Story(Position(2888, -300, 128.5));
        s.giveQuest(denouncement);
        auto commander = s.beside(jordan);
        s.kill(commander);
        s.run(1.seconds);
        s.check(s.count(denouncement) == 0, "credit for one who denounced nothing");
        commander = s.beside(jordan);
        s.mustUse(rod, compulsion, commander);
        s.run(5.seconds);
        s.kill(commander);
        s.run(1.seconds);
        s.check(s.count(denouncement) == 1, "the denouncement gave no credit");

        foreach (row; [[48_917, 32_756], [69_673, 70_972], [69_672, 70_974]])
        {
            s.casts(row[0]);
            s.check(s.cast_(row[1]) || s.wears(row[1]), format!"%s disguised nobody"(row[0]));
        }
        s.end();
    }

    private void riftsAndThePrince() // Distortions in Time, The Hunter and the Prince
    {
        enum uint distortions = 13_038, totem = 42_781, plant = 56_765, rift = 30_446;
        auto s = new Story(Position(8253.4, -2564.4, 1149.7));
        s.giveQuest(distortions);
        auto tear = s.the(rift);
        s.mustUse(totem, plant);
        s.await(() => s.count(distortions) == 1, 12.seconds, "the rift closed gave no credit");
        s.check(s.map.creatureAt(tear.guid) is null || !tear.alive, "the rift is still open");

        enum uint hunter = 13_400, stone = 193_980, illidan = 32_588, arthas = 32_326;
        auto p = new Story(Position(6381.9, 2410.9, 475.1));
        p.giveQuest(hunter);
        p.use(p.objects(stone)[0]);
        p.run(2.seconds);
        auto prince = p.find(arthas), demon = p.find(illidan);
        p.check(prince !is null && demon !is null, "no prince, or no Illidan");
        if (demon !is null && prince !is null)
        {
            p.check(p.map.sharePhase(demon.guid, p.hero.guid), "Illidan is in another phase");
            p.await(() => demon.ai.inCombat, 12.seconds, "Illidan fights nobody");
            p.kill(demon);
            p.run(1.seconds);
            p.check(p.count(hunter) == 1, "Illidan's death gave no credit");
        }
        p.failures = s.failures ~ p.failures;
        p.end();
    }

    private void krolmir() // Krolmir, Hammer of Storms
    {
        enum uint quest = 13_010, spokenTo = 61_319, jokkum = 30_331, thorim = 30_390, hammer = 192_492;
        auto s = new Story(Position(7352, -2823, 799.5));
        s.giveQuest(quest);
        s.casts(spokenTo);
        s.run(1.seconds);
        auto king = s.find(jokkum);
        s.check(king !is null && s.wears(56_606), "King Jokkum carries nobody");
        s.await(() => s.find(thorim) !is null, 4.minutes, "Thorim was not called");
        s.await(() => s.objects(hammer).length > 0, 90.seconds, "the hammer was not shown");
        s.await(() => s.count(quest) == 1, 60.seconds, "the way there gave no credit");
        s.await(() => !s.wears(56_606), 5.seconds, "the king put nobody down");
        s.end();
    }

    private void delivered() // the stolen horse, the vision guide
    {
        enum uint horse = 28_605, salanar = 28_653, riding = 52_263, deliver = 52_264, quest = 12_680;
        auto s = new Story(Position(2354.5, -5745, 153.9), 55, 609, deathKnight);
        s.giveQuest(quest);
        auto mount = s.beside(horse);
        s.casts(riding, mount);
        s.run(500.msecs);
        s.beside(salanar);
        mount.ai.castFor(deliver, mount.guid, Yes.triggered);
        s.run(2.seconds);
        s.check(!s.wears(riding), "the player still rides");
        s.check(s.map.creatureAt(mount.guid) is null, "the horse stayed");
        enum uint shredder = 27_354, shredderHome = 48_610;
        auto machine = s.beside(shredder);
        const went = machine.ai.castFor(shredderHome, machine.guid, No.triggered);
        s.run(2.seconds);
        s.check(s.map.creatureAt(machine.guid) is null,
            format!"the shredder stayed (%s: %s)"(went, machine.ai.castRefusal));
        auto v = new Story(Position(2276.6, 5982.3, 142.7), 70, outland); // (at its brazier)
        v.casts(36_587);
        v.check(v.wears(36_573), "the vision's guide is no spirit");
        v.failures = s.failures ~ v.failures;
        v.end();
    }

    private void portals() // A Royal Coup's, Scarlet Armies Approach...'s, the Isle of Quel'Danas's
    {
        enum uint coup = 13_370, toStormwind = 59_065, arrives = 60_898, toIsle = 44_876, crystal = 54_620;
        auto s = new Story(Position(2888, -300, 128.5));
        s.casts(toStormwind);
        s.run(1.seconds);
        s.check(s.hero.mapId == 571, "the portal took one who has not its quest");
        s.casts(crystal);
        s.run(1.seconds);
        s.check(s.hero.position.x > 5000, format!"the crystal led to %s"(s.hero.position));
        s.giveQuest(coup);
        s.casts(toStormwind);
        s.check(s.cast_(arrives), "the portal to Stormwind took nobody");
        auto i = new Story(Position(-1839, 5498, -12.4), 70, outland);
        i.casts(toIsle);
        i.run(1.seconds);
        i.check(i.hero.position.x > 12_000, format!"the portal led to %s"(i.hero.position));
        i.failures = s.failures ~ i.failures;
        i.end();
    }

    private void feastsAndHerbs()
    {
        enum uint food = 45_548, drink = 57_073;
        auto s = new Story(Position(5807.8, 588.3, 661.6));
        s.casts(57_397);
        s.check(s.wears(food) && s.wears(drink) && s.wears(57_398), "no helping of the Fish Feast");
        s.run(11.seconds);
        s.check(s.cast_(57_399), "ten seconds of the feast fed nobody well");

        enum uint magicEater = 58_886;
        s.casts(magicEater);
        s.run(11.seconds);
        s.check([58_891, 57_288, 57_139, 57_111, 57_286, 57_291].any!(id => s.cast_(id)),
            "the Magic Eater's food did nothing");

        s.casts(28_698);
        s.check(s.wears(28_694), "no Dreaming Glory");
        foreach (_; 0 .. 40)
        {
            s.casts(28_702);
            s.casts(28_720);
        }
        s.check(iota(28_703, 28_708).count!(id => s.wears(id)) == 1, "the Netherbloom's pollen");
        s.check(s.cast_(28_721), "no nightmare pollen in forty vines");
        s.end();
    }

    private void racksTotemsRetreat() // lances, foam swords, the Totem of the Earthen Ring, Vargoth's Retreat
    {
        auto s = new Story(Position(8480, 924, 547.4));
        s.casts(63_845);
        s.check(s.cast_(63_914) && !s.cast_(63_919), "a paladin of the Alliance got not its lance");
        foreach (_; 0 .. 3)
            s.casts(64_142);
        uint swords;
        foreach (sword; [45_061, 45_176, 45_177, 45_178, 45_179])
            swords += s.hero.inventory.count(sword);
        s.check(swords == 1, format!"%s foam swords"(swords));
        foreach (totem; 5175 .. 5179)
            s.give(totem);
        s.casts(66_744);
        s.check(s.hero.inventory.count(46_978) == 1 && s.hero.inventory.count(5175) == 0, "the totems stayed four");
        s.placeHero(0, Position(5797.5, 794.9, 661.9));
        s.run(1.seconds);
        s.casts(59_317);
        s.run(1.seconds);
        s.check(s.hero.position.z > 850, format!"the book led to %s"(s.hero.position));
        auto above = new Story(Position(5765.1, 862.6, 865.3));
        above.run(1.seconds);
        above.casts(59_317);
        above.run(1.seconds);
        above.check(above.hero.position.z < 700, format!"and back to %s, from %s"(above.hero.position,
            above.hero.area));
        s.failures ~= above.failures;
        s.end();
    }

    private void procs() // Blood Reserve, Blade Warding, Obsidian Armor, Adaptive Warding, the tabard
    {
        enum uint trainingDummy = 32_666;
        auto s = new Story(Position(5807.8, 588.3, 661.6));
        auto foe = s.beside(trainingDummy);
        s.casts(64_568);
        s.casts(64_568);
        proc(s, ProcFlag.takeMeleeSwing, foe);
        s.check(s.wears(64_568) && !s.cast_(64_569), "the reserve spent at full health");
        s.hero.values.setHealth(s.hero.values.maxHealth / 4);
        proc(s, ProcFlag.takeMeleeSwing, foe);
        s.check(!s.wears(64_568) && s.cast_(64_569), "the reserve did not heal below 35%");

        enum uint fireball = 133, frostbolt = 116;
        s.casts(27_539);
        s.casts(28_764);
        foreach (_; 0 .. 60)
            proc(s, ProcFlag.takeHarmfulSpell, foe, fireball);
        s.check(s.wears(27_533) && !s.wears(27_534), "no fire shield from the Obsidian Armor");
        s.check(!s.wears(28_765), "Adaptive Warding without a Mage Armor");
        s.casts(6117);
        foreach (_; 0 .. 60)
            proc(s, ProcFlag.takeHarmfulSpell, foe, frostbolt);
        s.check(s.wears(28_766), "no Frost Resistance from Adaptive Warding");

        s.casts(38_224);
        s.check(s.wears(38_225) || s.wears(38_227), "the tabard disguised nobody");
        losesAura(s, 38_224);
        s.check(!s.wears(38_225) && !s.wears(38_227), "the disguise outlasted the tabard");
        s.end();
    }

    private void blowsOfCreatures()
    {
        enum uint entropicEye = 20_868, hound = 25_599, sorcerer = 18_313, fiend = 18_429, victim = 27_909;
        enum uint shaman = 26_639, guardian = 26_620, kormok = 16_118, minion = 16_119, mage = 16_120;
        auto s = new Story(Position(5807.8, 588.3, 661.6));
        auto eye = creatureCasts(s, entropicEye, 36_677);
        s.run(500.msecs);
        s.check(iota(36_693, 36_701).count!(id => s.cast_(id, eye.guid)) == 3, "Chaos Breath's three ills");
        auto dog = creatureCasts(s, hound, 46_292);
        s.run(500.msecs);
        s.check(iota(46_293, 46_301).count!(id => s.cast_(id, dog.guid)) == 4, "Cataclysm Breath's four ills");
        creatureCasts(s, sorcerer, 32_348, atItself: true);
        s.run(3.seconds);
        s.check(s.all(fiend).length == 2, format!"%s arcane fiends"(s.all(fiend).length));
        creatureCasts(s, kormok, 27_687, atItself: true);
        creatureCasts(s, kormok, 27_695, atItself: true);
        s.check(s.all(minion).length == 4 && s.all(mage).length == 2,
            format!"%s bone minions, %s mages"(s.all(minion).length, s.all(mage).length));
        auto cocooned = s.beside(victim);
        cocooned.ai.castFor(49_960, cocooned.guid, Yes.triggered);
        s.check(s.all(shaman).length + s.all(guardian).length == 1, "nobody in the cocoon");
        s.end();
    }

    private void woundsAndPoisons()
    {
        enum uint muckdweller = 18_115, wasp = 15_325, giant = 18_125, worgen = 27_020, grulloc = 20_216;
        enum uint nightlord = 22_855, geist = 28_419;
        auto s = new Story(Position(5807.8, 588.3, 661.6), 62); // (a level their casters hit)
        sticks(s, giant, 35_244, 35_247);
        s.check(s.wears(35_247) && !s.wears(35_244), "five vines did not choke");
        sticks(s, worgen, 53_094, 53_095);
        s.check(s.wears(53_095), "no worgen after three bites");

        s.hero.values.setHealth(s.hero.values.maxHealth / 2);
        creatureCasts(s, grulloc, 38_772);
        s.run(500.msecs);
        s.check(s.wears(38_772), "no wound");
        s.hero.values.setHealth(s.hero.values.maxHealth);
        s.await(() => !s.wears(38_772), 7.seconds, "the wound bleeds on when healed");

        auto burning = creatureCasts(s, nightlord, 39_645, atItself: true);
        s.run(3500.msecs);
        s.check(s.castCount(39_646, burning.guid) == 3, format!"%s infernos"(s.castCount(39_646, burning.guid)));

        auto held = creatureCasts(s, geist, 40_414);
        s.run(500.msecs);
        s.check(s.cast_(40_415), "the geist fixates on nobody");

        sticks(s, muckdweller, 35_201, 35_201);
        sticks(s, wasp, 25_185, 25_185);
        s.await(() => s.wears(25_187), 10.seconds, "the itch stayed an itch");
        s.await(() => s.wears(35_202), 33.seconds, "the poison paralysed nobody");
        s.end();
    }

    private void tribesAndMounts() // the Oracles or the Frenzyheart; a mount that is a vehicle
    {
        enum uint frenzyheart = 1104, oracles = 1105, honorOracles = 54_015, friendOracles = 53_475;
        enum uint honorFrenzyheart = 53_487, honored = 9000;
        auto s = new Story(Position(5807.8, 588.3, 661.6));
        int standing(uint faction) { return s.hero.reputation.standingWith(faction); }
        s.casts(friendOracles);
        s.check(standing(oracles) == 3001, format!"%s with the Oracles"(standing(oracles)));
        s.casts(honorOracles);
        s.check(standing(oracles) == honored + 1 && standing(frenzyheart) < -6000,
            format!"%s with the Oracles, %s with the Frenzyheart"(standing(oracles), standing(frenzyheart)));
        s.casts(friendOracles);
        s.check(standing(oracles) == honored + 1, "a lesser standing given took the greater");
        s.casts(honorFrenzyheart);
        s.check(standing(frenzyheart) == honored + 1 && standing(oracles) < -6000,
            format!"%s with the Frenzyheart, %s with the Oracles"(standing(frenzyheart), standing(oracles)));

        enum uint[3][] mounts = [[57_401, 57_402, 30_564]];
        auto m = new Story(Position(2888, -300, 128.5));
        foreach (mount; mounts)
        {
            m.casts(mount[0]);
            m.run(500.msecs);
            auto under = m.find(mount[2]);
            m.check(under !is null && under.auras.find(mount[1]) !is null,
                format!"spell %s: nobody rides %s"(mount[0], mount[2]));
        }
        m.failures = s.failures ~ m.failures;
        m.end();
    }

    private void falloutAndCannon() // The Only Cure is More Green Glow; the Cove Cannon
    {
        enum uint collects = 12_709, fills = 11_637, spills = 11_638, slime = 6218, tries = 40;
        auto s = new Story(Position(-6815.7, -4185.6, 266.5), 45, easternKingdoms);
        auto glows = s.beside(slime);
        foreach (_; 0 .. tries)
            s.casts(collects, glows);
        const filled = s.castCount(fills), spilled = s.castCount(spills);
        s.check(filled > 0 && spilled > filled && filled + spilled == tries,
            format!"%s phials filled, %s spilled"(filled, spilled));

        enum uint cannon = 42_578, blast = 42_576, mark = 23_907;
        s.casts(cannon, s.beside(mark));
        s.check(s.cast_(blast), "the cannon's blast burned nothing");
        s.end();
    }

    private void lesserAuras() // what comes and goes with an aura, at its end, at its most stacks
    {
        enum uint apexis = 40_623, swiftness = 40_624, necrolyte = 48_750, vision = 48_770;
        enum uint animalBlood = 46_221, bloodPool = 194_479;
        auto s = new Story(Position(5807.8, 588.3, 661.6));
        s.casts(apexis);
        s.check(s.wears(swiftness), "no swiftness of the Apexis");
        losesAura(s, apexis);
        s.check(!s.wears(swiftness), "the swiftness outlasted the vibrations");
        s.casts(necrolyte);
        s.check(s.wears(vision), "no vision with the necrolyte's image");
        losesAura(s, necrolyte);
        s.check(!s.wears(vision), "the vision outlasted the image");
        s.casts(animalBlood);
        losesAura(s, animalBlood);
        s.check(s.objects(bloodPool).length == 1, format!"%s pools of blood"(s.objects(bloodPool).length));

        enum uint bonked = 62_991, defeat = 62_994, mine = 57_099, swept = 57_064;
        foreach (n; 0 .. 3)
        {
            s.check(!s.cast_(defeat), format!"defeated after %s bonks"(n));
            s.casts(bonked);
        }
        s.check(s.cast_(defeat) && !s.wears(bonked), "three bonks were no defeat");
        foreach (n; 0 .. 10)
        {
            s.check(!s.cast_(swept), format!"a sweeper after %s mines"(n));
            s.casts(mine);
        }
        s.check(s.cast_(swept), "ten mines were not counted");
        s.casts(55_428);
        s.check(s.cast_(55_475), "no flowers about the herbalist");
        s.end();
    }

    private void escapesAndReinforcements() // Will of the Forsaken and the trinkets; Commander Sarannis
    {
        enum uint will = 7744, trinket = 42_292, wills = 1166, trinkets = 1182; // (the cooldowns' categories)
        auto s = new Story(Position(5807.8, 588.3, 661.6), 70);
        bool waits(uint category)
        {
            return (category in s.heroes[0].session.character.spells.cooldowns.categoryReadyAt) !is null;
        }
        s.casts(trinket);
        s.check(waits(wills) && !waits(trinkets), "the trinket did not hold back Will of the Forsaken alone");
        s.casts(will);
        s.check(waits(trinkets), "Will of the Forsaken did not hold back the trinkets");

        enum uint sarannis = 17_976, reinforcements = 34_803, mender = 20_083, reservist = 20_078;
        creatureCasts(s, sarannis, reinforcements, atItself: true);
        s.run(2.seconds);
        s.check(s.all(mender).length == 1 && s.all(reservist).length == 3,
            format!"%s menders, %s reservists"(s.all(mender).length, s.all(reservist).length));
        s.end();
    }

    private void lesserSpellsOfCreatures()
    {
        enum uint ragepaw = 27_328, lifebloom = 52_551, blooms = 52_552, bombay = 10_578, voodoo = 17_009;
        enum uint bombTarget = 18_225, fireBomb = 31_961, blaze = 31_963, flames = 34_658;
        enum uint lisahar = 22_825, mark = 33_493, malice = 33_494, moss = 31_399, fallDown = 6869;
        auto s = new Story(Position(5807.8, 588.3, 661.6), 70);
        auto druid = s.beside(ragepaw);
        druid.ai.castFor(lifebloom, druid.guid, Yes.triggered);
        s.run(1.seconds);
        s.check(!s.cast_(blooms), "the lifebloom bloomed at once");
        s.await(() => s.cast_(blooms, druid.guid), 9.seconds, "the lifebloom never bloomed");

        creatureCasts(s, bombay, voodoo);
        s.run(1500.msecs);
        s.check([16_707, 16_708, 16_709, 16_711, 16_712, 16_713, 16_716].any!(id => s.cast_(id)), "no voodoo");
        auto target = s.beside(bombTarget);
        target.ai.castFor(fireBomb, target.guid, Yes.triggered);
        s.run(500.msecs);
        s.check(s.cast_(blaze) && s.cast_(flames), "the fire bomb left no fire");

        sticks(s, lisahar, mark, mark);
        auto foe = s.beside(lisahar);
        foreach (blow; 1 .. 6)
        {
            s.check(s.wears(mark) && !s.cast_(malice), format!"the mark's malice came before blow %s"(blow));
            proc(s, ProcFlag.takeMeleeSwing, foe);
        }
        s.check(s.cast_(malice) && !s.wears(mark), "five blows brought no malice");
        sticks(s, lisahar, moss, moss);
        foreach (_; 0 .. 200)
            proc(s, ProcFlag.takeMeleeSwing, foe);
        s.check(s.cast_(fallDown), "two hundred blows threw nobody down");
        s.end();
    }

    private void soulTrader()
    {
        enum uint summons = 49_964, trader = 27_914, credit = 38_186, prey = 26_620;
        auto s = new Story(Position(5807.8, 588.3, 661.6));
        s.casts(summons);
        s.run(1.seconds);
        s.check(s.find(trader) !is null, "no Soul-Trader");
        foreach (_; 0 .. 2)
            s.kill(s.beside(prey));
        s.await(() => s.hero.inventory.count(credit) == 2, 6.seconds,
            format!"%s credits for two kills"(s.hero.inventory.count(credit)));
        s.end();
    }

    unittest
    {
        import core.exception : AssertError;

        if (!haveRealData())
            return;
        string[] failures;
        static foreach (scene; ["runesAndRunebladed", "alcazAndCargo", "oozesZapped", "eyesChainsStones",
            "fumpingAndTeleporters", "vesselAndCobalt", "denouncedAndDisguised",
            "riftsAndThePrince", "krolmir", "delivered", "portals", "feastsAndHerbs",
            "racksTotemsRetreat", "procs", "blowsOfCreatures", "woundsAndPoisons", "tribesAndMounts",
            "falloutAndCannon", "lesserAuras", "lesserSpellsOfCreatures", "escapesAndReinforcements", "soulTrader"])
        {
            try
                mixin(scene)();
            catch (Throwable error)
                failures ~= scene ~ ": " ~ error.msg;
        }
        if (failures.length)
            throw new AssertError("\n" ~ failures.join("\n\n"));
    }
}
