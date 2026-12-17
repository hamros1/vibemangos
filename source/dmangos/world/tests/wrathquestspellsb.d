/// The quest spells of Dragonblight, Grizzly Hills, Zul'Drak, Sholazar, the Storm Peaks and Icecrown, played with their
/// quests, items and creatures. Each scene notes what failed; they are told together at its end.
module dmangos.world.tests.wrathquestspellsb;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import core.time : Duration, minutes, msecs, seconds;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classPaladin;
    import std.array : join;
    import std.format : format;
    import std.typecons : No, Yes;

    /// A scene (in Northrend) that gathers its failures.
    package final class Story
    {
        Scene party;
        string[] failures;
        alias party this;

        this(Position at, uint level = 80, uint mapId = 571, ubyte classId = classPaladin)
        {
            party = new Scene(mapId, at, [classId], level, withTerrain: true);
        }

        void check(bool held, string what) { if (!held) failures ~= what ~ "\n  " ~ party.seen(); }

        void await(scope bool delegate() done, Duration limit, string what)
        {
            check(party.runUntil(done, limit), what);
        }

        void end(string file = __FILE__, size_t line = __LINE__)
        {
            if (failures.length)
                throw new Exception("\n" ~ failures.join("\n"), file, line);
        }

        uint count(uint quest, size_t objective = 0) { return party.hero.questStatus[quest].mobCount[objective]; }

        /// The item used on `target` (nobody: on the player itself), given first if it is not carried.
        ubyte useItem(uint item, uint spell, const Creature target = null)
        {
            if (party.hero.inventory.count(item) == 0)
                give(item);
            const targets = target is null ? SpellTargets(TargetFlags.self)
                : SpellTargets(mask: TargetFlags.unit, unit: target.guid);
            return party.useCarriedItem(item, targets, spell);
        }

        /// ditto, where it must go.
        void mustUse(uint item, uint spell, const Creature target = null)
        {
            const refusal = useItem(item, spell, target);
            check(refusal == 0, format!"item %s was refused: %s"(item, refusal));
        }

        /// The player casts `spell` at `target` (none: itself), triggered; it must go.
        void casts(uint spell, const Creature target = null)
        {
            const info = party.heroes[0].session.character.env.worldData.spells.spell(spell);
            const refusal = party.heroes[0].session.character.spells.castSpell(info,
                SpellTargets(TargetFlags.unit, target is null ? party.hero.guid : target.guid), Yes.triggered, 0);
            party.listen();
            check(refusal == SpellCastResult.ok, format!"spell %s was refused: %s"(spell, refusal));
        }

        void give(uint item, uint amount = 1)
        {
            party.heroes[0].session.character.storeLoot(item, amount, 0, No.sendError);
            party.listen();
        }

        bool wears(uint spell) { return party.hero.auras.find(spell) !is null; }

        /// A creature of `entry` a few yards from the player.
        Creature beside(uint entry, float yards = 4)
        {
            auto at = party.hero.position;
            at.x += yards;
            return party.summon(entry, at);
        }
    }

    private enum Position dragonblight = Position(2882.6, -290.0, 107.0);

    private void touchesAndGems() // the branding iron, the gems, the spit, the images
    {
        enum uint torture = 12_252, iron = 37_314, branding = 48_603, leCraft = 27_209;
        auto s = new Story(dragonblight);
        s.giveQuest(torture);
        auto torturer = s.the(leCraft);
        s.placeHero(0, Position(torturer.position.x + 2, torturer.position.y, torturer.position.z));
        foreach (touch; 0 .. 12)
        {
            if (s.count(torture) == 1)
                break;
            s.useItem(iron, branding, torturer);
            s.run(8.seconds); // (the iron's cooldown)
        }
        s.check(s.count(torture) == 1, "twelve touches of the iron gave no credit");

        // In Service of the Unholy: the empty gem is spent for the filled one.
        enum uint unholyUnion = 47_703, emptyGem = 36_835;
        s.give(emptyGem);
        s.casts(unholyUnion);
        s.check(s.hero.inventory.count(emptyGem) == 0, "the empty gem was not filled");

        enum uint scraper = 36_775, scrape = 47_435, spit = 47_447, jormungar = 26_358, scraped = 36_768;
        const refused = s.useItem(scraper, scrape);
        s.check(refused != 0, "spit was scraped off a clean player");
        auto feeder = s.beside(jormungar, 10);
        feeder.ai.castFor(spit, s.hero.guid, Yes.triggered);
        s.await(() => s.wears(spit), 3.seconds, "the jormungar's spit did not stick");
        s.mustUse(scraper, scrape);
        s.run(2.seconds);
        s.check(s.hero.inventory.count(scraped) == 1 && !s.wears(spit), "the spit was not scraped off");
        s.end();
    }

    private void surgeNeedle() // Projections and Plans
    {
        enum uint teleporter = 36_747, use = 47_097, toNeedle = 47_325;
        auto s = new Story(Position(3448.0, 2093.0, 91.0));
        s.mustUse(teleporter, use);
        s.run(5.seconds);
        s.check(s.cast_(toNeedle) || s.hero.area != 4157, format!"the teleporter did nothing in area %s"(s.hero.area));
        s.end();
    }

    private void guardedRelics() // The Might of the Horde, Mystery of the Infinite
    {
        guard(12_053, 36_738, 47_304, 26_678, 94.seconds, 26_676, 0);
        guard(12_470, 37_923, 49_890, 27_840, 172.seconds, 27_896, 27_899);
        guard(13_343, 44_450, 60_808, 32_327, 172.seconds, 27_896, 32_331);
    }

    private void guard(uint quest, uint item, uint use, uint relic, Duration lasts, uint attacker, uint helper)
    {
        auto s = new Story(Position(4100.0, -430.0, 120.0));
        s.giveQuest(quest);
        s.mustUse(item, use);
        s.run(3.seconds);
        auto guarded = s.find(relic);
        if (guarded is null)
            guarded = s.beside(relic);
        s.check(helper == 0 || s.find(helper) !is null, format!"%s: nobody came to help"(quest));
        bool attacked;
        s.await(() {
            if (guarded.alive)
                guarded.values.setHealth(guarded.values.maxHealth);
            if (auto foe = s.find(attacker))
                attacked |= foe.ai.inCombat;
            return s.questState(quest) == QuestState.complete;
        }, lasts, format!"%s: guarding the relic did not finish the quest"(quest));
        s.check(attacked, format!"%s: nothing attacked"(quest));
        s.end();
    }

    private void jinarrak() // Grizzly Hills: both callings of Warlord Jin'arrak
    {
        enum uint otherSide = 12_121, jinarraksEnd = 12_152, essence = 26_902, offering = 27_200, spirits = 61_611;
        auto s = new Story(Position(4678.0, -4855.0, 36.0), 75);
        s.giveQuest(otherSide);
        s.giveQuest(jinarraksEnd);
        s.beside(essence);
        s.await(() => s.count(otherSide) == 1, 25.seconds, "the gong's caller gave no credit");
        s.await(() => s.wears(spirits), 15.seconds, "the rage did not send the player to the other side");
        s.casts(61_613);
        s.run(1.seconds);
        s.check(!s.wears(spirits), "the player is still on the other side");
        s.run(12.seconds);
        s.beside(offering);
        s.await(() => s.count(jinarraksEnd) == 1, 30.seconds, "the offering gave no credit");
        s.end();
    }

    private void drakuruAndMustangs() // Grizzly Hills: the images of Drakuru, the spirit's shape, the mustang
    {
        enum uint bunny = 26_498, elixirItem = 35_797, drink = 47_110, envision = 47_118;
        auto s = new Story(Position(3386.6, -1805.9, 115.3), 75);
        s.the(bunny);
        s.give(35_799, 5); // the elixir's mojo
        s.mustUse(elixirItem, drink);
        s.await(() => s.wears(envision), 5.seconds, "Drakuru's image is not seen");

        s.end();

        enum uint incense = 47_190, spirit = 47_189;
        auto b = new Story(Position(2742.3, 881.0, 7.8), 75);
        b.casts(incense);
        b.check(b.wears(spirit), "the incense gave no spirit's shape");
        b.end();

        enum uint mountingUp = 12_414, mustang = 26_472, ride = 49_282, reins = 49_285;
        auto r = new Story(Position(4606.5, -4229.8, 179.0), 75);
        r.giveQuest(mountingUp);
        auto horse = r.beside(mustang);
        r.casts(ride, horse);
        r.run(1.seconds);
        r.check(r.wears(ride), "the player does not ride the mustang");
        horse.ai.castFor(reins, horse.guid, Yes.triggered);
        r.run(2.seconds);
        r.check(r.count(mountingUp) == 1, "handing over the reins gave no credit");
        r.check(!r.wears(ride) && r.find(mustang) !is horse, "the mustang was not led away");
        r.end();
    }

    private void ratsCocoonsWolvarNass() // Zul'Drak: the rats, the cocoons, the wolvar, Nass
    {
        enum uint rat = 38_380, throwRat = 50_894, basilisk = 28_145, gorged = 28_203;
        auto s = new Story(Position(5636.5, -2674.1, 279.0));
        auto lurker = s.beside(basilisk);
        foreach (_; 0 .. 5)
            s.casts(throwRat, lurker);
        s.await(() => s.find(gorged) !is null, 4.seconds, "the fifth rat did not fill the basilisk");

        enum uint cocooned = 12_606, cocoon = 28_413;
        s.giveQuest(cocooned);
        foreach (_; 0 .. 30)
        {
            if (s.count(cocooned) >= 1 && s.find(28_414) !is null)
                break;
            s.kill(s.beside(cocoon));
            s.run(400.msecs);
        }
        s.check(s.count(cocooned) >= 1, "thirty cocoons held no footman");
        s.check(s.find(28_414) !is null, "thirty cocoons held no Drakkari");

        enum uint gone = 12_861, wolvar = 29_686, shackle = 29_700, unlock = 55_083;
        s.giveQuest(gone);
        auto held = s.beside(shackle, 2);
        auto captive = s.beside(wolvar, 3);
        s.run(2.seconds);
        s.casts(unlock, captive);
        s.run(1.seconds);
        s.check(s.count(gone) == 1, "unlocking the wolvar's shackle gave no credit");

        enum uint manes = 12_630, callNass = 51_889, nass = 28_521, hair = 28_523, kick = 51_866;
        s.giveQuest(manes);
        s.casts(callNass);
        s.run(2.seconds);
        auto dog = s.find(nass);
        s.check(dog !is null, "Nass did not come");
        if (dog !is null)
        {
            s.beside(hair, 8);
            s.casts(kick, dog);
            s.await(() => s.count(manes) == 1, 12.seconds, "Nass fetched no hair");
        }
        s.end();
    }

    private void voltarusAndAbominations() // Zul'Drak: the disguise, the charges, Malmortis's tour, the abomination
    {
        enum uint disguise = 51_966, instability = 51_971, expiring = 52_010;
        auto s = new Story(Position(6245.0, -1966.0, 485.5));
        s.casts(disguise);
        s.check(s.wears(instability), "the disguise is sure of itself");
        s.casts(expiring);
        s.run(11.seconds);
        s.check(!s.wears(disguise) && !s.wears(instability), "the failing disguise stayed on");

        enum uint disclosure = 12_710, escort = 52_839, malmortis = 28_948;
        s.casts(disguise);
        s.giveQuest(disclosure);
        s.casts(escort);
        s.check(!s.wears(disguise) && s.wears(52_842), "the guided disguise did not replace the other");
        s.await(() => s.find(malmortis) !is null, 3.seconds, "Malmortis did not come");
        s.await(() => s.count(disclosure) == 1, 6.minutes, "Malmortis's tour gave no credit");
        s.end();

        enum uint sabotage = 12_676, charges = 28_780, wagon = 28_778;
        auto c = new Story(Position(5929.8, -2240.0, 240.0));
        auto under = c.the(wagon);
        c.placeHero(0, under.position);
        c.beside(charges, 2);
        c.await(() => c.castBy(wagon, 52_324), 8.seconds, "the scourgewagon did not blow up");

        enum uint fuel = 12_690, abomination = 28_843, skullcrusher = 28_844, control = 52_390, burst = 52_510;
        c.giveQuest(fuel);
        auto meat = c.beside(abomination, 3);
        c.casts(control, meat);
        auto troll = c.beside(skullcrusher, 5);
        c.run(500.msecs);
        meat.ai.castFor(burst, meat.guid, Yes.triggered);
        c.await(() => c.count(fuel) >= 1, 3.seconds, "the burst gave no credit");
        c.check(!troll.alive, "the skullcrusher survived the burst");
        c.end();
    }

    private void riflesMammothsSputum() // Sholazar
    {
        enum uint kickWhat = 12_589, rifle = 38_573, shoot = 51_330, wilhelm = 28_054, apple = 28_053;
        auto s = new Story(Position(5545.0, 5751.0, -77.5));
        s.giveQuest(kickWhat);
        auto target = s.the(wilhelm);
        s.run(1.seconds);
        s.check(s.find(apple) !is null, "Lucky Wilhelm has no apple");
        foreach (_; 0 .. 40)
        {
            if (s.count(kickWhat) >= 1)
                break;
            s.casts(shoot, target);
            s.run(200.msecs);
        }
        s.check(s.count(kickWhat) == 1, "forty shots never hit the apple");
        s.end();

        enum uint mammothQuest = 12_607, harness = 38_627, apply = 51_659, mammoth = 28_379, ride = 51_658;
        auto m = new Story(Position(6540.0, 4679.0, -51.0));
        m.giveQuest(mammothQuest);
        auto beast = m.beside(mammoth);
        m.mustUse(harness, apply, beast);
        m.await(() => m.wears(ride), 6.seconds, "the harnessed mammoth took no rider");
        beast.ai.castFor(51_660, beast.guid, Yes.triggered);
        m.run(1.seconds);
        m.check(m.count(mammothQuest) == 1, "the mammoth handed over gave no credit");

        enum uint burning = 12_683, container = 39_164, sample = 52_308, sputum = 52_307, hydra = 28_003;
        m.giveQuest(burning);
        m.check(m.useItem(container, sample) != 0, "a sample without sputum");
        m.beside(hydra, 10).ai.castFor(sputum, m.hero.guid, Yes.triggered);
        m.run(1.seconds);
        m.check(m.wears(sputum), "the hydra's sputum did not stick");
        m.mustUse(container, sample);
        m.check(m.count(burning) == 1, "the sputum sample gave no credit");
        m.check(!m.wears(sputum), "the sputum stayed on");

        enum uint salvaging = 12_805, siphoned = 54_190, red = 54_189, elemental = 29_358;
        m.giveQuest(salvaging);
        auto drained = m.beside(elemental);
        m.casts(siphoned, drained);
        m.check(m.count(salvaging) == 0, "an elemental without its red glow gave credit");
        drained.ai.castFor(red, drained.guid, Yes.triggered);
        m.casts(siphoned, drained);
        m.check(m.count(salvaging) == 1, "the red elemental gave no credit");
        m.end();
    }

    private void freyaAndTheWaters() // Sholazar: Freya's ward and horn, the waters
    {
        enum uint thalgran = 28_443, deathbolt = 51_854, ward = 51_845, horn = 38_684, blow = 51_957;
        auto s = new Story(Position(6012.0, 4023.0, -44.0));
        auto knight = s.beside(thalgran, 10);
        s.casts(ward);
        s.check(s.wears(ward), "Freya's Ward does not hold");
        knight.ai.castFor(deathbolt, s.hero.guid, Yes.triggered);
        s.await(() => s.cast_(51_856, s.hero.guid), 3.seconds, "the deathbolt did not come back");
        s.end();

        enum uint servant = 28_320;
        auto f = new Story(Position(6204.8, 4766.0, 222.5));
        f.mustUse(horn, blow);
        f.await(() => f.castBy(28_563, 51_318), 3.seconds, "Freya's Presence did not wake");
        f.await(() => f.castBy(servant, 51_335), 15.seconds, "Freya's servants did not rise");
        f.end();

        enum uint chime = 39_572, sing = 52_941;
        auto w = new Story(Position(5000.0, 4300.0, -85.0));
        w.mustUse(chime, sing);
        w.run(1.seconds);
        w.check(w.hero.area != 4385 || w.find(29_033) !is null, "Bittertide Lake's spirit did not come");
        w.end();
    }

    private void stormPeaks() // the Storm Peaks
    {
        enum uint helm = 12_987, tablets = 42_442, read = 56_278;
        auto h = new Story(Position(7389.5, -2726.9, 874.6)); // the northern ice spike
        h.giveQuest(helm);
        h.mustUse(tablets, read);
        h.run(1.seconds);
        h.check(h.count(helm) == 1, "the pronouncement gave no credit");
        h.end();

        enum uint bearback = 12_851, arrowLands = 54_798, frostworg = 29_358, sonsOfHodir = 97;
        auto s = new Story(Position(7233.0, -2650.0, 749.8));
        s.giveQuest(bearback);
        s.heroes[0].session.character.state.reputation.setAtWarById(sonsOfHodir, on: true); // (hated: at war)
        auto worg = s.beside(frostworg);
        s.casts(arrowLands, worg);
        s.await(() => s.count(bearback) >= 1, 3.seconds, "the flaming arrow lit nothing");

        s.casts(56_565);
        s.check(s.cast_(56_566) || s.cast_(56_569), "the carved flank is neither good nor frozen");

        enum uint brannQuest = 12_920, communicator = 40_971, contact = 61_122, brann = 29_579;
        s.end();

        s = new Story(Position(7233.0, -2650.0, 749.8));
        s.giveQuest(brannQuest);
        s.mustUse(communicator, contact);
        s.run(4.seconds);
        auto himself = s.find(brann);
        s.check(himself !is null, "Brann did not come");
        if (himself !is null)
        {
            s.placeHero(0, Position(himself.position.x + 2, himself.position.y, himself.position.z));
            s.gossip(himself, [0]);
            s.await(() => s.count(brannQuest) == 1, 80.seconds, "Brann's talk gave no credit");
        }
        s.end();

        enum uint games = 12_887, ocular = 29_747;
        auto o = new Story(Position(8520.0, 2665.0, 1046.0));
        o.giveQuest(games);
        o.kill(o.beside(ocular));
        o.run(1.seconds);
        o.check(o.count(games) == 1, "the Ocular's end gave no credit");
        o.end();
    }

    private void crusadersEyeBannersChum() // Icecrown
    {
        enum uint tactics = 13_008, webbed = 30_273;
        auto s = new Story(Position(6244.8, 195.0, 384.0));
        s.giveQuest(tactics);
        s.kill(s.beside(webbed));
        s.run(1.seconds);
        s.check(s.find(30_274) !is null && s.count(tactics) == 1, "no crusader was freed");

        enum uint eyeQuest = 13_121, eye = 25_732;
        s.moveHeroes(Position(6825.0, 3808.0, 622.0));
        s.giveQuest(eyeQuest);
        s.casts(eye);
        s.await(() => s.find(30_835) !is null, 40.seconds, "the Eye showed nobody");
        s.await(() => s.count(eyeQuest) == 1, 80.seconds, "the cultist's report gave no credit");
        s.end();

        enum uint mark = 12_995, banner = 42_480, plant = 23_301, vrykul = 29_880;
        auto b = new Story(Position(7233.0, -2650.0, 749.8));
        b.giveQuest(mark);
        auto dead = b.beside(vrykul);
        b.kill(dead);
        b.casts(plant, dead);
        b.run(2.seconds);
        b.check(b.count(mark) == 1, "the banner gave no credit");

        b.casts(66_741);
        b.run(500.msecs);
        b.check(b.find(35_072) !is null || b.find(35_071) !is null || b.find(35_060) !is null
            || b.find(35_061) !is null, "the chum brought nothing");
        b.end();
    }

    private void cannonsAndCorpses() // Icecrown: the jumpbot, the cannon, the abomination, the gift of the Lich King
    {
        enum uint king = 13_280, jumpbot = 31_784, plant = 4338, flagpole = 23_837;
        auto s = new Story(Position(7597.6, 1305.0, 338.8));
        s.giveQuest(king);
        auto bot = s.beside(jumpbot);
        s.casts(46_598, bot);
        s.run(500.msecs);
        s.beside(flagpole, 6);
        bot.ai.castFor(plant, bot.guid, Yes.triggered);
        s.run(1.seconds);
        s.check(s.count(king) == 1, "the battle standard gave no credit");

        enum uint abominable = 13_289, reanimated = 31_692, guts = 43_966, kit = 43_968, reanimate = 59_565;
        enum uint ghoul = 31_142, burst = 59_576;
        auto a = new Story(Position(7597.6, 1305.0, 338.8));
        a.giveQuest(abominable);
        a.give(guts);
        a.mustUse(kit, reanimate);
        auto meat = a.the(reanimated);
        auto foe = a.beside(ghoul, 4);
        a.run(500.msecs);
        meat.ai.castFor(burst, meat.guid, Yes.triggered);
        a.await(() => a.count(abominable) >= 1, 4.seconds, "the bursting ghoul gave no credit");
        a.await(() => !foe.alive, 3.seconds, "the ghoul survived the burst");

        enum uint army = 13_236, leader = 31_268, footman = 31_254, gift = 58_916;
        a.giveQuest(army);
        auto prince = a.beside(leader, 3);
        a.casts(46_598, prince);
        a.run(500.msecs);
        auto corpse = a.beside(footman, 5);
        a.kill(corpse);
        prince.ai.castAimed(gift, corpse.position);
        a.run(1.seconds);
        a.check(a.find(31_276) !is null, "no ghoul rose");
        a.check(a.count(army) >= 1, "the raised ghoul gave no credit");

        enum uint cannon = 57_385, argentCannon = 30_236, ride = 46_598;
        auto c = new Story(Position(6219.2, 64.0, 401.4));
        auto gun = c.beside(argentCannon, 3);
        c.casts(ride, gun);
        c.check(gun.ai.castAimed(cannon, Position(6219.2, 100.0, 390.0)),
            format!"the cannon was refused: %s"(gun.ai.castRefusal));
        c.run(2.seconds);
        c.check(c.cast_(57_387), "the cannon did not fire");
        c.failures = s.failures ~ a.failures ~ c.failures;
        c.end();
    }

    /// The amount of a vehicle's summon is the spell it is ridden with, not how many come.
    private void oneMountEach()
    {
        enum uint[2][] mounts = [[61_622, 32_326], [60_120, 32_208], [60_099, 32_198], [56_679, 30_228],
            [49_642, 29_403], [61_446, 32_636]]; // Arthas, the loaner mounts, the skytalon, the gryphon, the carpet
        auto s = new Story(Position(6381.9, 2410.9, 475.1));
        foreach (mount; mounts)
        {
            s.casts(mount[0]);
            const came = s.all(mount[1]).length;
            s.check(came == 1, format!"spell %s summoned %s of creature %s"(mount[0], came, mount[1]));
        }
        s.end();
    }

    unittest
    {
        import core.exception : AssertError;

        if (!haveRealData())
            return;
        string[] failures;
        static foreach (scene; ["touchesAndGems",
            "surgeNeedle",
            "guardedRelics",
            "jinarrak",
            "drakuruAndMustangs",
            "ratsCocoonsWolvarNass",
            "voltarusAndAbominations",
            "riflesMammothsSputum",
            "freyaAndTheWaters",
            "stormPeaks",
            "crusadersEyeBannersChum",
            "cannonsAndCorpses",
            "oneMountEach"])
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
