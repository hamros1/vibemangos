/// The weekly quests, Shadowmourne's infusions and the lesser foes of Icecrown Citadel, and Halion's heroic meteors.
module dmangos.world.tests.wrathraidmechanics;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : EncounterState, msecs, seconds, tag;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realscriptkit_raids : classMage, classPaladin, classPriest, classWarrior, Scene, spawnOf;
    import dmangos.world.tests.realspelltests : haveRealData;
    import std.algorithm.searching : canFind, minElement;
    import std.format : format;
    import std.range : iota;

    private enum uint citadel = 631, saurfang = 37_813;

    /// A raid of six before `entry`, what stands about it gone.
    private Scene raidAt(uint entry, ubyte mode)
    {
        auto at = spawnOf(citadel, entry);
        assert(at.x != 0, format!"no %s in the citadel"(entry));
        static immutable ubyte[] classes = [classWarrior, classWarrior, classPaladin, classMage, classPriest,
            classMage];
        auto raid = new Scene(citadel, at, classes, 80, raidDifficulty: mode);
        raid.run(400.msecs);
        return raid;
    }

    /// The raid before `entry`, the rest of the room gone.
    private Creature approach(Scene raid, uint entry, const(uint)[] keep = null)
    {
        raid.moveHeroes(spawnOf(citadel, entry));
        raid.run(400.msecs);
        auto boss = raid.the(entry);
        raid.clear(boss.position, 60, keep ~ entry);
        return boss;
    }

    private bool wears(Scene raid, size_t hero, uint spell)
    {
        return raid.hero(hero).auras.find(spell) !is null;
    }

    /// Deprogramming: Darnavan fights beside Deathwhisper; alive at her end he is free, slain he is lost.
    unittest
    {
        if (!haveRealData())
            return;

        enum uint marrowgar = 36_612, lady = 36_855;
        foreach (ubyte mode; [cast(ubyte) 0, cast(ubyte) 1])
        {
            const quest = mode ? 24_875u : 24_869u, darnavan = mode ? 38_485u : 38_472u;
            auto raid = raidAt(marrowgar, mode);
            raid.kill(raid.the(marrowgar));
            raid.giveQuest(quest);
            auto duchess = approach(raid, lady, [darnavan]);
            raid.engage(duchess);
            raid.run(400.msecs);
            auto agent = raid.the(darnavan);
            assert(raid.runUntil(() => agent.ai.inCombat, 3.seconds), "Darnavan does not fight");
            assert(raid.runUntil(() => raid.cast_(65_936, agent.guid), 12.seconds), raid.seen());
            if (mode)
                raid.kill(agent);
            duchess.values.setPower(0, 1);
            foreach (_; 0 .. 10)
            {
                raid.castTriggered(3, 42_833, duchess.guid);
                raid.run(1.seconds);
                if (duchess.auras.find(70_842) is null)
                    break;
            }
            raid.kill(duchess);
            assert(raid.ask(tag!"icecrown.deathwhisper") == EncounterState.done);
            assert(raid.questState(quest) == (mode ? QuestState.incomplete : QuestState.complete),
                format!"mode %s left Deprogramming %s"(mode, raid.questState(quest)));
            if (!mode)
                assert(agent.alive && !agent.ai.inCombat, "the freed Darnavan still fights");
        }
    }

    /// Residue Rendezvous: both giants leave their blight on the raid, and Adrianna harvests it.
    unittest
    {
        if (!haveRealData())
            return;

        enum uint festergut = 36_626, rotface = 36_627, adrianna = 38_501, orange = 72_144, green = 72_145;
        foreach (ubyte mode; [cast(ubyte) 0, cast(ubyte) 1])
        {
            const quest = mode ? 24_878u : 24_873u;
            auto raid = raidAt(saurfang, mode);
            raid.kill(raid.the(saurfang));
            auto giant = approach(raid, festergut);
            raid.engage(giant);
            raid.kill(giant);
            assert(wears(raid, 0, orange) && wears(raid, 3, orange) && !wears(raid, 0, green), raid.seen());
            raid.giveQuest(quest);
            auto scholar = approach(raid, adrianna);
            raid.gossip(scholar, [0]);
            raid.run(4.seconds);
            assert(raid.questState(quest) == QuestState.incomplete && wears(raid, 0, orange),
                "a single blight was enough for Adrianna");
            giant = approach(raid, rotface, [37_013]);
            raid.engage(giant);
            raid.kill(giant);
            assert(wears(raid, 0, green));
            scholar = approach(raid, adrianna);
            raid.gossip(scholar, [0]);
            assert(raid.runUntil(() => raid.questState(quest) == QuestState.complete, 5.seconds), raid.seen());
            assert(!wears(raid, 0, orange) && !wears(raid, 0, green), "the harvest left the blights on the player");
        }
    }

    /// The Crimson Hall with 25: Minchar's half hour, the blade's thirst, a vampire's gift and its tables of spells.
    unittest
    {
        if (!haveRealData())
            return;

        import dmangos.world.combat.unit : Blow, dealDamage;

        enum uint queen = 37_955, orb = 38_008, craving = 71_168, wound = 72_132, quenched = 72_154, gift = 70_871;
        enum uint blood = 24_756, quickening = 24_879, thirst = 71_474, bite = 71_475, orbObject = 201_741;
        auto raid = raidAt(saurfang, 1);
        raid.kill(raid.the(saurfang));
        raid.run(6.seconds);
        raid.enterTrigger(5729);
        raid.run(400.msecs);
        auto archmage = raid.the(37_664);
        raid.moveHeroes(archmage.position);
        raid.engage(archmage);
        assert(raid.runUntil(() => raid.cast_(70_409, archmage.guid), 9.seconds), raid.seen());
        raid.clear(archmage.position, 60, null);
        auto power = raid.objects(orbObject).minElement!(o => o.position.distanceSq(archmage.position));
        raid.placeHero(0, power.position);
        raid.use(power);
        assert(raid.runUntil(() => wears(raid, 0, 70_227), 3.seconds), "the orb gave its user nothing. " ~ raid.seen());

        auto hall = spawnOf(citadel, orb);
        hall.x -= 36;
        raid.moveHeroes(hall);
        raid.run(600.msecs);
        raid.clear(hall, 110, [orb, queen, 38_004, 37_970, 37_972, 37_973]);
        raid.enterTrigger(5708);
        raid.run(10.seconds);
        raid.moveHeroes(hall);
        auto prince = raid.the(37_970);
        raid.engage(prince);
        raid.run(1.seconds);
        raid.kill(prince);
        assert(raid.runUntil(() => raid.ask(tag!"icecrown.council") == EncounterState.done, 3.seconds), raid.seen());

        auto boss = approach(raid, queen);
        raid.giveQuest(blood);
        raid.giveQuest(quickening);
        raid.castTriggered(0, craving, raid.hero().guid);
        raid.moveHeroes(boss.position);
        raid.placeHero(0, raid.hero(1).position); // the nearest to the first she turns to
        dealDamage(raid.heroUnit(1), raid.map.unitOf(boss), 50_000, Blow.spell());
        raid.engage(boss);
        assert(raid.runUntil(() => wears(raid, 0, wound), 12.seconds), "the mirror woke no thirst in the blade. "
            ~ raid.seen());
        raid.castTriggered(0, wound, raid.hero().guid);
        raid.castTriggered(0, wound, raid.hero().guid);
        assert(raid.hero().auras.find(wound).stacks == 3);
        raid.castTriggered(0, thirst, raid.hero().guid);
        raid.placeHero(2, raid.hero().position);
        raid.castTriggered(0, bite, raid.hero(2).guid);
        assert(raid.runUntil(() => wears(raid, 2, gift) && wears(raid, 0, gift), 3.seconds), raid.seen());
        assert(wears(raid, 0, quenched) && !wears(raid, 0, wound), "the third bite did not sate the blade");
        raid.castTriggered(0, 47_450, boss.guid);
        raid.castTriggered(2, 48_801, boss.guid);
        assert(raid.runUntil(() => raid.cast_(70_872), 3.seconds), "a vampire's blow healed nobody. " ~ raid.seen());
        raid.kill(boss);
        assert(raid.ask(tag!"icecrown.blood_queen") == EncounterState.done);
        assert(raid.questState(blood) == QuestState.complete && raid.questState(quickening) == QuestState.complete,
            format!"after the queen's death: %s, %s"(raid.questState(blood), raid.questState(quickening)));
        assert(!wears(raid, 2, gift), "the gift outlasted the queen");
    }

    /// The Frostwing Halls with 25: Valithria asks for help, the ice takes a whole crowd, the blade freezes, and Life
    /// Crystals preserve Sindragosa's essence.
    unittest
    {
        if (!haveRealData())
            return;

        import dmangos.world.tests.wrathfrostwing : killFrostwyrms, rescueDragon, runGauntlet;

        enum uint giver = 38_589, sindragosa = 36_853, trapped = 69_700, beacon = 70_126;
        enum uint frost = 24_757, infusion = 72_292, imbued = 72_290, craving = 71_168, life = 72_465, essence = 51_027;
        foreach (preserve; [true, false])
        {
            auto raid = raidAt(saurfang, 1);
            raid.kill(raid.the(saurfang));
            raid.run(6.seconds);
            raid.moveHeroes(spawnOf(citadel, 37_129));
            raid.run(400.msecs);
            runGauntlet(raid);
            rescueDragon(raid, 1);
            assert(raid.all(giver).length == 1, "Valithria asks nobody for help");
            raid.placeHero(0, raid.the(giver).position);
            assert(raid.takeQuest(raid.the(giver), 24_880), "Valithria's quest cannot be taken");
            killFrostwyrms(raid);

            auto boss = raid.the(sindragosa);
            raid.moveHeroes(boss.position);
            raid.run(400.msecs);
            raid.giveQuest(frost);
            raid.castTriggered(0, craving, raid.hero().guid);
            foreach (_; 0 .. 3)
                raid.castTriggered(0, infusion, raid.hero().guid);
            raid.engage(boss);
            raid.hurtTo(boss, 90); // the blade's bearer holds her
            assert(raid.runUntil(() {
                auto front = boss.position;
                front.x += 4 * cosine(front.orientation);
                front.y += 4 * sine(front.orientation);
                raid.placeHero(0, front);
                return wears(raid, 0, imbued);
            }, 60.seconds, 400.msecs), "the fourth breath did not imbue the blade. " ~ raid.seen());
            assert(!wears(raid, 0, infusion));
            if (preserve)
            {
                assert(raid.runUntil(() => raid.cast_(beacon, boss.guid), 70.seconds), raid.seen());
                raid.moveHeroes(Position(4419.19f, 2484.57f, 203.38f));
                raid.placeHero(0, Position(4389.19f, 2484.57f, 203.38f)); // she fights on with the one she keeps
                assert(raid.runUntil(() => wears(raid, 1, trapped), 9.seconds), raid.seen());
                foreach (i; 1 .. raid.heroes.length)
                    assert(wears(raid, i, trapped), "the ice spared someone within ten yards of a beacon");
                raid.hurtTo(boss, 19);
                foreach (_; 0 .. 75)
                    raid.castTriggered(0, life, boss.guid);
                assert(boss.auras.find(72_466) !is null, "75 infusions did not preserve Sindragosa's spirit");
            }
            raid.kill(boss);
            assert(raid.questState(frost) == QuestState.complete, raid.seen());
            bool found;
            foreach (item; boss.loot.items)
                found |= item.itemId == essence;
            assert(found == preserve, "Sindragosa's essence does not follow the Life Crystals");
        }
    }

    private float cosine(float x) { import std.math : cos; return cos(x); }
    private float sine(float x) { import std.math : sin; return sin(x); }

    /// The Lower Spire: an alarm wakes its ward, the broodkeepers drop, a mark bursts; the Rampart giant's plague must
    /// find a new host.
    unittest
    {
        if (!haveRealData())
            return;

        enum uint ward = 37_007, stoneform = 70_733, keeper = 36_725, priest = 36_829, reckoning = 69_483;
        enum uint plague = 72_865, recent = 72_884, alarm = 201_814;
        auto raid = raidAt(saurfang, 0);
        raid.moveHeroes(Position(-150, 2211, 35.3f));
        raid.run(1.seconds);
        foreach (guard; raid.all(ward))
            assert(guard.auras.find(stoneform) !is null && !guard.ai.inCombat, "a ward woke by itself");
        raid.enterTrigger(5612);
        assert(raid.runUntil(() {
            foreach (who; raid.all(keeper))
                if (who.ai.inCombat && who.position.z < 45)
                    return true;
            return false;
        }, 12.seconds), "no broodkeeper came down");
        raid.clear(raid.hero().position, 90, [ward]);
        auto traps = raid.objects(alarm);
        assert(traps.length == 1);
        raid.placeHero(0, traps[0].position);
        assert(raid.runUntil(() {
            foreach (guard; raid.all(ward))
                if (guard.ai.inCombat && guard.auras.find(stoneform) is null)
                    return true;
            return false;
        }, 12.seconds), "the alarm woke nobody. " ~ raid.seen());
        uint awake;
        foreach (guard; raid.all(ward))
            awake += guard.auras.find(stoneform) is null;
        assert(awake == 1, format!"one alarm woke %s wards"(awake));

        auto speaker = approach(raid, priest);
        raid.engage(speaker);
        assert(raid.runUntil(() => raid.cast_(reckoning, speaker.guid), 16.seconds), raid.seen());
        assert(raid.runUntil(() => raid.cast_(69_482, speaker.guid), 9.seconds), raid.seen());
        raid.kill(speaker);

        raid.castTriggered(0, plague, raid.hero().guid);
        raid.castTriggered(5, plague, raid.hero(5).guid);
        auto apart = raid.hero().position;
        apart.x += 25;
        raid.placeHero(5, apart);
        raid.godlike = false;
        raid.fill();
        raid.run(15_600.msecs);
        assert(wears(raid, 0, recent) && wears(raid, 1, plague) && !wears(raid, 0, plague),
            "the plague did not pass on. " ~ raid.seen());
        assert(raid.hero().alive && !raid.hero(5).alive, "the plague spared a host who infected nobody");
    }

    /// Heroic Halion: a meteor leaves an inferno and embers; a dispelled mark bursts and grows its patch by its stacks.
    unittest
    {
        if (!haveRealData())
            return;

        enum uint ruby = 724, material = 39_863, inferno = 40_681, ember = 40_683;
        enum uint combustion = 74_562, patch = 40_001, scale = 73_261;
        foreach (ubyte mode; [cast(ubyte) 2, cast(ubyte) 3])
        {
            auto raid = new Scene(ruby, spawnOf(ruby, 39_751), [classWarrior, classPaladin, classPriest, classMage], 80,
                raidDifficulty: mode);
            foreach (guardian; [39_751, 39_747, 39_746])
            {
                raid.moveHeroes(spawnOf(ruby, guardian));
                raid.run(500.msecs);
                raid.kill(raid.the(guardian));
            }
            raid.moveHeroes(Position(3156.6f, 533.3f, 73, 3.14f));
            raid.run(1.seconds);
            auto dragon = raid.the(material);
            raid.engage(dragon);
            assert(raid.runUntil(() => marked(raid, combustion) < raid.heroes.length, 25.seconds), raid.seen());
            raid.run(6.seconds);
            const bearer = marked(raid, combustion);
            assert(bearer < raid.heroes.length, "the combustion went out too soon");
            raid.heroes[bearer].session.character.auras.removeAura(raid.hero(bearer).auras.find(combustion));
            assert(raid.runUntil(() => raid.find(patch) !is null, 1.seconds), raid.seen());
            raid.run(200.msecs);
            assert(raid.heroes.length.iota.canFind!(k => raid.spellHurt(k, 74_607)), "the mark's burst hurt nobody");
            const grown = raid.the(patch).auras.find(scale);
            assert(grown !is null && grown.amount[0] >= 20, "the patch ignores the stacks that made it");
            if (mode == 2) // the client's data gives the inferno to 25 players alone
            {
                raid.run(6.seconds);
                assert(raid.find(inferno) is null);
                continue;
            }
            assert(raid.runUntil(() => raid.find(inferno) !is null, 12.seconds), raid.seen());
            assert(raid.runUntil(() => raid.all(ember).length == 10, 4.seconds), raid.seen());
            auto fire = raid.the(inferno);
            assert(fire.ai.inCombat && fire.auras.find(75_885) !is null);
            assert(raid.runUntil(() => raid.the(ember).auras.find(75_888) !is null
                || raid.the(ember).auras.find(75_889) !is null, 6.seconds), "the embers gain nothing near the inferno");
        }
    }

    private size_t marked(Scene raid, uint spell)
    {
        foreach (i; 0 .. raid.heroes.length)
            if (wears(raid, i, spell))
                return i;
        return raid.heroes.length;
    }

    /// The faction champions' shaman calls Bloodlust once, and the druid's Lifebloom blooms.
    unittest
    {
        if (!haveRealData())
            return;

        enum uint trial = 649, druid = 34_459, shaman = 34_444;
        auto at = Position(563.67f, 139.57f, 393.84f);
        auto raid = new Scene(trial, at, [classWarrior, classWarrior, classPaladin], 80);
        raid.run(400.msecs);
        auto healer = raid.summon(druid, at), caller = raid.summon(shaman, at);
        raid.engage(healer);
        raid.engage(caller);
        raid.hurtTo(caller, 70);
        assert(raid.runUntil(() => raid.cast_(66_093, healer.guid), 12.seconds), raid.seen());
        assert(raid.runUntil(() => raid.cast_(66_094), 12.seconds), "the Lifebloom never bloomed. " ~ raid.seen());
        assert(raid.runUntil(() => raid.cast_(65_980, caller.guid), 40.seconds), raid.seen());
        assert(caller.auras.find(57_724) !is null && healer.auras.find(57_724) !is null, "nobody is sated");
    }

    /// `entry` on `map`, alone with one hero within its auras' reach.
    private Scene beside(uint map, uint entry, out Creature one, ubyte mode = 0)
    {
        auto at = spawnOf(map, entry);
        assert(at.x != 0, format!"no %s on map %s"(entry, map));
        auto scene = new Scene(map, at, [classWarrior], 80, raidDifficulty: mode);
        scene.run(400.msecs);
        scene.clear(at, 100, null);
        one = scene.summon(entry, Position(at.x + 3, at.y, at.z));
        return scene;
    }

    /// A creature's periodic aura that names a spell casts it each tick, whoever gave it: a raid's data (the Sludge
    /// Belcher's Disease Cloud), its rules (the Deathspeaker's Aura of Darkness), a quest field's (the Vengeful Kvaldir
    /// Spirit's Disease Cloud).
    unittest
    {
        if (!haveRealData())
            return;
        static struct Cloud { uint map, entry, pulse; }
        foreach (c; [Cloud(533, 16_029, 28_361), Cloud(citadel, 36_829, 69_490), Cloud(571, 25_224, 50_107)])
        {
            Creature one;
            auto scene = beside(c.map, c.entry, one);
            scene.engage(one); // (the Deathspeaker takes up his aura when struck)
            assert(scene.runUntil(() => scene.castBy(c.entry, c.pulse), 12.seconds),
                format!"%s never cast %s\n"(c.entry, c.pulse) ~ scene.seen());
            // (one may be resisted)
            assert(scene.runUntil(() => scene.spellHurt(0, c.pulse), 20.seconds),
                format!"%s hurt nobody\n"(c.pulse) ~ scene.seen());
        }
    }

    /// Magtheridon's Blast Nova, a channel on himself, is five novas about him, one every two seconds.
    unittest
    {
        import dmangos.scripting : ActionResult;
        import std.typecons : Yes;

        if (!haveRealData())
            return;
        enum uint magtheridon = 17_257, channel = 30_616, nova = 30_613;
        Creature boss;
        auto scene = beside(544, magtheridon, boss);
        assert(boss.ai.castFor(channel, boss.guid, Yes.triggered) == ActionResult.ok);
        scene.run(5.seconds);
        const novas = scene.castCount(nova, boss.guid);
        assert(novas == 2, format!"%s novas in five seconds\n"(novas) ~ scene.seen());
    }

    /// A dead guard's gift to Fathom-Lord Karathress, another creature's aura on him: he casts its Tidal Surge.
    unittest
    {
        import dmangos.scripting : ActionResult;
        import std.typecons : Yes;

        if (!haveRealData())
            return;
        enum uint karathress = 21_214, caribdis = 21_964, gift = 38_451, surge = 38_358;
        Creature lord;
        auto scene = beside(548, karathress, lord);
        auto guard = scene.summon(caribdis, lord.position);
        assert(guard.ai.castFor(gift, lord.guid, Yes.triggered) == ActionResult.ok);
        assert(scene.wears(lord, gift), scene.seen());
        scene.run(23.seconds);
        assert(scene.castCount(surge, lord.guid) == 1, scene.seen());
    }

    /// What a creature's script casts at its own times its aura does not cast too: Berserk's volleys, Rotface's Slime
    /// Spray, Malygos's Static Field, Titanic Storm, a necropolis's communique.
    unittest
    {
        import dmangos.scripting : ActionResult;
        import std.typecons : Yes;

        if (!haveRealData())
            return;
        static immutable uint[2][5] pairs = [[21_340, 21_341], [69_508, 69_507], [57_428, 57_429], [64_171, 64_172],
            [28_395, 28_373]];
        Creature one;
        auto scene = beside(571, 25_224, one);
        foreach (ref pair; pairs)
        {
            assert(one.ai.castFor(pair[0], one.guid, Yes.triggered) == ActionResult.ok, format!"%s"(pair[0]));
            assert(scene.wears(one, pair[0]), format!"%s is not on it\n"(pair[0]) ~ scene.seen());
        }
        scene.run(16.seconds);
        foreach (ref pair; pairs)
            assert(!scene.castCount(pair[1], one.guid), format!"%s cast %s\n"(pair[0], pair[1]) ~ scene.seen());
    }
}
