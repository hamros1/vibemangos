/// Spells of Northrend's dungeons, Naxxramas and Ulduar's elders on the installed 3.3.5a client data and world.
module dmangos.world.tests.wrathdungeonspells;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : msecs, seconds;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects.updatefields : UNIT_FIELD_FLAGS;
    import dmangos.world.spells.aurahandlers : ProcFlag;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.spells.procs : ProcEx, ProcHit;
    import dmangos.world.tests.realscriptkit_raids : Scene, classPaladin, classPriest, classWarrior, spawnOf;
    import dmangos.world.tests.realspelltests : haveRealData;
    import std.conv : text;
    import std.typecons : No;

    private enum uint oculus = 578, kahet = 619, utgarde = 574, naxxramas = 533, ulduar = 603, vault = 624;
    private enum uint violetHold = 608;

    private uint stacksOn(Creature who, uint spell)
    {
        const aura = who.auras.find(spell);
        return aura is null ? 0 : aura.stacks;
    }

    /// The scene's characters may be hurt from here on.
    private void mortal(Scene scene)
    {
        scene.godlike = false;
        foreach (ref one; scene.heroes)
            one.session.character.gmSession.godModeCheat = false;
    }

    private void creatureCasts(Scene scene, Creature who, uint spell, ulong target)
    {
        import dmangos.world.creatures.eventai : castForceCast, castTriggered;

        const cast_ = scene.w.context.worldData.spells.spell(spell);
        assert(who.ai.castSpell(cast_, target, castTriggered | castForceCast), text(spell, ": ", who.ai.castRefusal));
        scene.run(200.msecs);
    }

    private Position beside(Position at, float yards)
    {
        at.x += yards;
        return at;
    }

    /// The Oculus' drakes: Shock Charges detonate, Stop Time lays five, the emerald one pays with its health, and
    /// Evasive Maneuvers goes with the last charge.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint shockLance = 49_840, charge = 49_836, stopTime = 49_838, nightmare = 50_341, evasive = 50_240;
        enum uint evasiveCharge = 50_241, guardian = 27_638, emeraldDrake = 27_692, chargeDamage = 6526;
        auto party = new Scene(oculus, spawnOf(oculus, 27_658), [classWarrior], 80);
        auto prey = party.summon(guardian, beside(party.hero.position, 8));
        prey.values.setMaxHealth(1_000_000);
        prey.values.setHealth(1_000_000);

        party.castTriggered(0, shockLance, prey.guid);
        party.run(1.seconds); // (it flies)
        const plain = 1_000_000 - prey.values.health;
        assert(plain > 0, party.seen());
        foreach (i; 0 .. 4)
            party.castTriggered(0, charge, prey.guid);
        assert(stacksOn(prey, charge) == 4, text(stacksOn(prey, charge), party.seen()));
        const before = prey.values.health;
        party.castTriggered(0, shockLance, prey.guid);
        party.run(1.seconds); // (it flies)
        const detonated = before - prey.values.health;
        assert(detonated > plain + 2 * chargeDamage, text(plain, " then ", detonated));
        assert(!stacksOn(prey, charge), "the charges stayed");

        party.castTriggered(0, stopTime, prey.guid);
        assert(stacksOn(prey, charge) == 5, text("Stop Time: ", stacksOn(prey, charge), " charges"));

        auto drake = party.summon(emeraldDrake, beside(party.hero.position, 4)); // (its rider has it cast)
        drake.values.setHealth(drake.values.maxHealth);
        creatureCasts(party, drake, nightmare, prey.guid);
        const left = party.healthOf(drake);
        assert(left >= 65 && left <= 75, text("Touch the Nightmare left ", left, "%"));

        party.castTriggered(0, evasive, party.hero.guid);
        assert(party.hero.auras.find(evasive) is null, "evasive without a charge");
        foreach (i; 0 .. 2)
            party.castTriggered(0, evasiveCharge, party.hero.guid);
        party.castTriggered(0, evasive, party.hero.guid);
        assert(party.hero.auras.find(evasive) !is null, party.seen());
        foreach (remaining; [1, 0])
        {
            ProcHit hit;
            hit.procEx = ProcEx.miss;
            party.heroes[0].session.character.auras.procAuras(ProcFlag.takeMeleeSwing, party.map.unit(prey.guid), hit);
            const aura = party.hero.auras.find(evasiveCharge);
            assert((aura is null ? 0 : aura.stacks) == remaining, text("a blow left ", aura is null ? 0 : aura.stacks));
        }
        assert(party.hero.auras.find(evasive) is null, "evasive with its charges gone");
    }

    /// Temporal Rift: a charge for each 15,000 damage.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint rift = 49_592, charge = 49_836, guardian = 27_638;
        auto party = new Scene(oculus, spawnOf(oculus, 27_658), [classWarrior], 80);
        auto prey = party.summon(guardian, beside(party.hero.position, 8));
        prey.values.setMaxHealth(1_000_000);
        prey.values.setHealth(1_000_000);
        party.castTriggered(0, rift, prey.guid);
        assert(party.wears(prey, rift), party.seen());
        party.run(1500.msecs);
        prey.values.setHealth(prey.values.health - 32_000);
        assert(party.runUntil(() => stacksOn(prey, charge) == 2, 3.seconds), text(stacksOn(prey, charge)));
    }

    /// The spell flingers' Shadow Blast takes half of all its victim has.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint blast = 56_698, flinger = 30_278;
        auto party = new Scene(kahet, spawnOf(kahet, flinger), [classWarrior], 80);
        auto prey = party.the(flinger);
        party.castTriggered(0, blast, prey.guid);
        party.run(1.seconds);
        const percent = party.healthOf(prey);
        assert(percent > 45 && percent < 55, text(percent));
    }

    /// Ingvar's Woe Strike hurts whoever heals its bearer.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint risen = 23_980, strike = 42_730, woe = 42_739, flashHeal = 48_071;
        auto party = new Scene(utgarde, spawnOf(utgarde, 23_954), [classWarrior, classPriest], 80);
        auto ingvar = party.summon(risen, party.hero.position);
        party.stayWith = ingvar;
        party.engage(ingvar);
        size_t struck = size_t.max;
        assert(party.runUntil(() {
            foreach (k; 0 .. 2)
                if (party.hero(k).auras.find(strike) !is null)
                    struck = k;
            return struck != size_t.max;
        }, 40.seconds), party.seen());
        party.forget();
        ProcHit heal;
        heal.spell = party.w.context.worldData.spells.spell(flashHeal);
        heal.procEx = ProcEx.normalHit;
        heal.damage = 2000;
        party.heroes[struck].session.character.auras.procAuras(ProcFlag.takeHelpfulSpell,
            party.heroUnit(1 - struck), heal);
        assert(party.runUntil(() => party.cast_(woe), 1.seconds), party.seen());
    }

    /// Grobbulus's cloud is small at first and grows; Gothik's volley strikes only the marked.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint cloud = 16_363, mark = 27_825, volley = 27_831, rider = 16_126;
        auto raid = new Scene(naxxramas, spawnOf(naxxramas, 15_931), [classWarrior], 80);
        raid.kill(raid.the(15_931));
        mortal(raid);
        auto poison = raid.summon(cloud, beside(raid.hero.position, 10));
        raid.hero.values.setHealth(raid.hero.values.maxHealth);
        raid.run(6.seconds);
        assert(raid.hero.values.health == raid.hero.values.maxHealth, "the cloud reached ten yards at once");
        assert(raid.runUntil(() => raid.hero.values.health < raid.hero.values.maxHealth, 35.seconds), raid.seen());
        raid.moveHeroes(beside(poison.position, -45));
        raid.godlike = true;
        raid.run(1.seconds);

        auto foe = raid.summon(rider, beside(raid.hero.position, 3));
        foe.values.setMaxHealth(500_000);
        foe.values.setHealth(500_000);
        raid.castTriggered(0, volley, foe.guid);
        raid.run(600.msecs);
        assert(foe.values.health == 500_000, "the volley struck one without the mark");
        const spell = raid.w.context.worldData.spells.spell(mark);
        bool isNew;
        foe.auras.apply(makeAura(spell, raid.hero.guid, 80, 15_000, No.positive, [1, 0, 0]), foe.values, isNew);
        const marked = foe.values.health;
        foreach (attempt; 0 .. 4)
            raid.castTriggered(0, volley, foe.guid);
        raid.run(600.msecs);
        assert(foe.values.health < marked, "the volley spared one with the mark");
    }

    /// The Flame Warders strike with Koralon's fists; the Violet Hold's captains know their blows.
    unittest
    {
        if (!haveRealData())
            return;
        auto raid = new Scene(vault, spawnOf(vault, 35_143), [classWarrior, classPaladin], 80);
        auto warder = raid.the(35_143);
        raid.stayWith = warder;
        raid.engage(warder);
        assert(raid.runUntil(() => raid.cast_(66_813, warder.guid), 7.seconds), raid.seen());
        assert(raid.runUntil(() => raid.cast_(66_765, warder.guid) && raid.cast_(66_809, warder.guid), 18.seconds),
            raid.seen());

        auto hold = new Scene(violetHold, Position(1830, 803.9, 44.4), [classWarrior, classPaladin], 80);
        auto captain = hold.summon(30_666, hold.hero.position);
        hold.stayWith = captain;
        hold.engage(captain);
        assert(hold.runUntil(() => hold.cast_(32_736, captain.guid) && hold.cast_(41_057, captain.guid), 12.seconds),
            hold.seen());
    }

    /// Freya's elders: Ironbranch's roots hold until they are felled, Brightleaf's sun flares by its flux.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint ironbranch = 32_913, brightleaf = 32_915, rootSpell = 62_283, holding = 33_088;
        auto raid = new Scene(ulduar, spawnOf(ulduar, ironbranch), [classWarrior, classPaladin], 80);
        auto elder = raid.the(ironbranch);
        raid.engage(elder);
        Creature grown;
        assert(raid.runUntil(() {
            grown = raid.find(holding);
            return grown !is null;
        }, 25.seconds), raid.seen());
        const held = raid.hero(0).auras.find(rootSpell) !is null ? 0 : 1;
        assert(raid.hero(held).auras.find(rootSpell) !is null, raid.seen());
        raid.kill(grown);
        raid.run(400.msecs);
        assert(raid.hero(held).auras.find(rootSpell) is null, "the roots held on after their death");
        raid.kill(elder);

        raid.moveHeroes(spawnOf(ulduar, brightleaf));
        raid.run(400.msecs);
        auto sun = raid.the(brightleaf);
        raid.engage(sun);
        raid.forget();
        assert(raid.runUntil(() => raid.cast_(62_240, sun.guid), 20.seconds), raid.seen());
    }

    /// Archavon's shards strike the one he throws at; Cyanigosa and Xevozz' spheres fetch who stands far; Urom's bomb
    /// hurts those near it by what its bearer lacks.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint archavon = 31_125, shards = 58_678, cyanigosa = 31_134, sphere = 29_271, urom = 27_655;
        auto raid = new Scene(vault, spawnOf(vault, archavon), [classWarrior, classPaladin], 80);
        auto rock = raid.the(archavon);
        raid.forget();
        creatureCasts(raid, rock, shards, raid.hero.guid);
        raid.run(1.seconds);
        assert(raid.cast_(58_695, rock.guid) && raid.cast_(58_696, rock.guid), raid.seen());
        mortal(raid);
        const full = raid.hero.values.health;
        creatureCasts(raid, rock, shards, raid.hero.guid);
        raid.run(600.msecs);
        assert(raid.hero.values.health < full, "the shards hurt nobody");

        foreach (pull; [[cyanigosa, 58_694], [sphere, 54_164]])
        {
            auto hold = new Scene(violetHold, Position(1830, 803.9, 44.4), [classWarrior, classPaladin], 80);
            auto puller = hold.summon(pull[0], hold.hero.position);
            hold.placeHero(1, Position(1856, 803.9, 44.1));
            hold.run(200.msecs);
            assert(Scene.distance(hold.hero(1).position, puller.position) > 20);
            puller.values.set!UNIT_FIELD_FLAGS(0); // (it is locked away until its turn comes)
            creatureCasts(hold, puller, pull[1], puller.guid);
            assert(hold.runUntil(() => Scene.distance(hold.hero(1).position, puller.position) < 10, 2.seconds),
                text(pull[1], " left the far one where he stood. ", hold.seen()));
        }

        auto party = new Scene(oculus, spawnOf(oculus, 27_658), [classWarrior, classPaladin], 80);
        auto mage = party.summon(urom, party.hero.position);
        creatureCasts(party, mage, 51_121, party.hero(0).guid);
        mortal(party);
        party.hero(0).values.setHealth(party.hero(0).values.maxHealth - 300_000);
        const before = party.hero(1).values.health;
        assert(party.runUntil(() => party.hero(1).values.health < before, 8.seconds), party.seen());
        const hurt = before - party.hero(1).values.health;
        assert(hurt > 150_000, text("the bomb took ", hurt));
    }

    /// A Scion of Eternity's barrage strikes one raider of three.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint eye = 616, scion = 30_249, barrageHit = 63_934;
        auto raid = new Scene(eye, Position(754.4, 1301.5, 266.3), [classWarrior, classPaladin, classPriest], 80,
            raidDifficulty: 1);
        auto foe = raid.summon(scion, beside(raid.hero.position, 10));
        raid.forget();
        mortal(raid);
        const full = raid.hero.values.health + raid.hero(1).values.health + raid.hero(2).values.health;
        creatureCasts(raid, foe, 56_397, foe.guid);
        assert(raid.castCount(barrageHit, foe.guid) == 1, text(raid.castCount(barrageHit, foe.guid), raid.seen()));
        uint under;
        foreach (k; 0 .. 3)
            under += raid.hero(k).auras.find(barrageHit) !is null;
        assert(under == 1, text(under, " under the barrage"));
        assert(raid.hero.values.health + raid.hero(1).values.health + raid.hero(2).values.health < full,
            "it hurt nobody");
    }
}
