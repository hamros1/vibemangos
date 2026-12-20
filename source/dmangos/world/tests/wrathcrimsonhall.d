/// The Crimson Hall's shared health, recovery, loot, and player-cast Vampiric Bite on Wrath data.
module dmangos.world.tests.wrathcrimsonhall;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.protocol.spell : ClientCastSpell;
    import dmangos.protocol.movement : ServerPlayerVehicleData;
    import dmangos.scripting : EncounterState, UnitFlag, msecs, seconds, tag;
    import dmangos.world.combat.unit : Blow, dealDamage;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.realscriptkit_raids : Scene, classWarrior, spawnOf;
    import dmangos.world.tests.realspelltests : haveRealData;
    import std.format : format;

    private enum uint citadel = 631, saurfang = 37_813, orb = 38_008, queen = 37_955;
    private enum uint councilDoor = 201_376, councilLeft = 201_377, councilRight = 201_378, queenDoor = 201_746;
    private enum uint bloodSigil = 202_183;
    private enum uint council = tag!"icecrown.council", queenState = tag!"icecrown.blood_queen";
    private enum uint[3] princes = [37_970, 37_972, 37_973];
    private enum uint[3] invocation = [70_952, 70_981, 70_982];

    unittest
    {
        if (!haveRealData())
            return;

        static immutable ubyte[] modes = [0, 3];
        foreach (mode; modes)
        {
            auto at = spawnOf(citadel, saurfang);
            auto raid = new Scene(citadel, at, [classWarrior, classWarrior, classWarrior, classWarrior,
                classWarrior, classWarrior], 80, raidDifficulty: mode);
            raid.run(400.msecs);
            raid.clear(at, 50, [saurfang]);
            raid.kill(raid.the(saurfang));
            raid.run(6.seconds);
            auto hall = spawnOf(citadel, orb);
            hall.x -= 36;
            raid.moveHeroes(hall);
            raid.run(600.msecs);
            raid.clear(hall, 110, [orb, queen, 38_004, princes[0], princes[1], princes[2]]);
            assert(raid.ask(council) == EncounterState.notStarted);
            assert(raid.the(princes[0]).values.unitFlags & UnitFlag.immuneToPlayer);
            assert(!raid.doorOpen(councilLeft) && !raid.doorOpen(councilRight));
            raid.enterTrigger(5708);
            assert(raid.runUntil(() => !(raid.the(princes[0]).values.unitFlags & UnitFlag.immuneToPlayer), 10.seconds),
                "the princes never stood up");
            raid.moveHeroes(hall);
            finishCouncil(raid, mode);
            if (!mode)
            {
                raid.reload();
                assert(raid.ask(council) == EncounterState.done && raid.doorOpen(councilLeft),
                    "the Crimson Hall encounter returned after unloading");
            }
            finishQueen(raid, mode);
        }
    }

    private void finishCouncil(Scene raid, ubyte mode)
    {
        auto first = raid.the(princes[0]);
        const controller = raid.the(orb);
        pullCouncil(raid, first);
        checkOrbWhisperer(raid, first, mode);
        first.ai.hostEvade();
        assert(raid.runUntil(() => raid.ask(council) == EncounterState.failed, 10.seconds), raid.seen());
        raid.run(3.seconds);
        pullCouncil(raid, first);
        assert(raid.achievementCondition(mode & 1 ? 12_969 : 13_033),
            "a new attempt clears the previous attempt's failing hit");

        const initial = controller.values.health;
        const princeHealth = first.values.health;
        raid.hurtTo(first, 65);
        const aura = first.auras.find(invocation[0]);
        assert(controller.values.health < initial && controller.values.health - cast(long) initial
            == first.values.health - cast(long) princeHealth,
            format!"Invocation damage: orb %s -> %s, prince %s -> %s, caster %s, effects %s, amount/mask %s/%s"(
                initial, controller.values.health, princeHealth, first.values.health, aura.caster,
                aura.effects, aura.amount[0], aura.misc(0)));
        const sharedHealth = controller.values.health;
        raid.engage(raid.the(princes[1]));
        assert(controller.values.health == sharedHealth, "the inactive prince redirected its damage");
        assert(raid.runUntil(() => raid.find(38_454) !is null && raid.find(38_369) !is null, 25.seconds), raid.seen());
        if (mode & 2)
        {
            assert(raid.hero().auras.find(72_998), "heroic Shadow Prison never reached the raid");
            auto moved = raid.hero().position;
            moved.y += 4;
            raid.placeHero(0, moved);
            assert(raid.runUntil(() => raid.cast_(72_999, raid.hero().guid), 2.seconds), raid.seen());
        }
        assert(raid.runUntil(() => activePrince(raid) > 0, 55.seconds), raid.seen());
        auto carrying = raid.the(princes[activePrince(raid)]);
        assert(carrying.values.health == controller.values.health && first.values.health < 1000,
            "the next prince did not inherit the damaged shared health pool");
        raid.kill(carrying);
        assert(raid.runUntil(() => raid.ask(council) == EncounterState.done && raid.doorOpen(councilLeft), 3.seconds),
            raid.seen());
        assert(raid.doorOpen(councilRight) && raid.doorOpen(councilDoor) && raid.doorOpen(queenDoor));
        assert(first.loot !is null && first.tappedBy(raid.hero().guid, 0), "Valanar lost the raid's loot on a transfer");
        foreach (entry; princes)
            assert(!raid.find(entry));
    }

    private void pullCouncil(Scene raid, Creature first)
    {
        raid.engage(first);
        assert(raid.runUntil(() => first.auras.find(invocation[0]) !is null && !raid.doorOpen(councilDoor), 3.seconds),
            raid.seen());
        assert(raid.ask(council) == EncounterState.inProgress);
    }

    private void checkOrbWhisperer(Scene raid, Creature prince, ubyte mode)
    {
        import dmangos.world.spells : SpellInfo;
        import dmangos.world.spells.auraapplication : applyAura;
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.spells.damage : spellDamage, spellAttrEx2CantCrit, SpellDamage;
        import dmangos.world.spells.ids : AuraType, DamageClass, ImplicitTarget, SpellEffect;

        const limit = mode & 1 ? 25_000u : 23_000u;
        const criterion = mode & 1 ? 12_969u : 13_033u, holy = 1u;
        auto target = raid.heroUnit(0);
        auto caster = Caster.of(prince, raid.map, raid.w.context);
        SpellInfo spell;
        spell.id = 90_001;
        spell.effect[0] = SpellEffect.schoolDamage;
        spell.implicitTargetA[0] = ImplicitTarget.enemy;
        spell.basePoints[0] = cast(int) limit - 1;
        spell.baseDice[0] = 1;
        spell.casting.rangeIndex = 1;
        spell.casting.dmgClass = DamageClass.magic;
        spell.attributesEx2 |= spellAttrEx2CantCrit;
        spell.casting.school = holy;
        const how = SpellDamage(withBonus: false);
        assert(spellDamage(caster, &spell, target, limit, holy, how) == limit);
        assert(raid.achievementCondition(criterion), "a hit at the limit counts");

        assert(spellDamage(caster, &spell, target, limit + 1, holy,
            SpellDamage(withBonus: false, periodic: true)) == limit + 1);
        assert(raid.achievementCondition(criterion), "periodic damage does not count");
        SpellInfo shield;
        shield.id = 90_002;
        shield.effect[0] = SpellEffect.applyAura;
        shield.implicitTargetA[0] = ImplicitTarget.caster;
        shield.basePoints[0] = 1;
        shield.baseDice[0] = 1;
        shield.casting.rangeIndex = 1;
        shield.casting.dmgClass = DamageClass.magic;
        shield.casting.durationIndex = 21;
        shield.casting.applyAuraName[0] = AuraType.schoolAbsorb;
        shield.miscValue[0] = 1 << holy;
        auto protectedPlayer = Caster.of(raid.heroes[0].session.character);
        applyAura(protectedPlayer, &shield, 0, target, 1);
        assert(spellDamage(caster, &spell, target, limit + 2, holy, how) == limit);
        assert(raid.achievementCondition(criterion), "the absorb brings that hit down to the limit");

        if (mode & 1)
        {
            auto ball = raid.summon(38_332, prince.position);
            assert(ball !is null && ball.ai.behaviourName == "npc_wrath_ball_of_flame");
            caster = Caster.of(ball, raid.map, raid.w.context);
        }
        assert(spellDamage(caster, &spell, target, limit + 1, holy, how) == limit + 1);
        assert(!raid.achievementCondition(criterion), "a qualifying hit above the cap prevents the achievement");
    }

    private int activePrince(Scene raid)
    {
        foreach (i, entry; princes)
            if (auto prince = raid.find(entry))
                if (prince.auras.find(invocation[i]))
                    return cast(int) i;
        return -1;
    }

    private void finishQueen(Scene raid, ubyte mode)
    {
        enum uint mirrorDamage = 70_821, mimic = 70_838, bite = 70_946, pact = 71_340, terror = 73_070;
        enum uint essenceNormal = 70_867, essenceHeroic = 71_533, thirstNormal = 70_877, thirst25 = 71_474;
        const essence = mode ? essenceHeroic : essenceNormal;
        const thirst = mode ? thirst25 : thirstNormal;
        auto where = spawnOf(citadel, queen);
        where.x -= 30;
        raid.moveHeroes(where);
        raid.run(400.msecs);
        auto boss = raid.the(queen);
        raid.clear(boss.position, 70, [queen]);
        assert(raid.doorOpen(queenDoor));
        raid.moveHeroes(boss.position);
        foreach (i; 2 .. raid.heroes.length)
        {
            auto spread = boss.position;
            spread.y += cast(float) (i * 3);
            raid.placeHero(i, spread);
        }
        raid.engage(boss);
        assert(raid.ask(queenState) == EncounterState.inProgress && !raid.doorOpen(queenDoor));
        assert(raid.runUntil(() => whoHas(raid, mirrorDamage) < raid.heroes.length, 5.seconds), raid.seen());
        assertMirror(raid, boss, mirrorDamage, mimic);
        assert(raid.runUntil(() => whoHas(raid, essence) < raid.heroes.length && raid.cast_(pact), 20.seconds),
            raid.seen());
        const infected = whoHas(raid, essence);
        enum ushort vehiclePacket = cast(ushort) ServerPlayerVehicleData.opcode;
        const vehicleUpdates = raid.opcodes.get(vehiclePacket, 0);
        assert(raid.runUntil(() => raid.hero(infected).auras.find(thirst) !is null, 90.seconds), raid.seen());
        if (mode & 1)
            assert(!raid.hero(infected).auras.find(thirstNormal), "25-player Bloodthirst also applied the 10-player aura");
        assert(raid.hero(infected).values.overrideSpellBar == 241 && !raid.hero(infected).knowsSpell(bite),
            "Vampiric Bite was missing from the override bar or leaked into the spellbook");
        assert(raid.opcodes.get(vehiclePacket, 0) > vehicleUpdates, "Bloodthirst did not send its player vehicle data");
        checkBite(raid, infected, essence, thirst);
        if (mode)
            assert(raid.runUntil(() => raid.cast_(terror, boss.guid), 112.seconds), raid.seen());
        raid.kill(boss);
        assert(raid.ask(queenState) == EncounterState.done && raid.doorOpen(queenDoor) && !raid.doorOpen(bloodSigil));
        foreach (i; 0 .. raid.heroes.length)
            assert(!raid.hero(i).values.overrideSpellBar && !raid.hero(i).auras.find(mirrorDamage));
    }

    private void assertMirror(Scene raid, Creature queen, uint damageAura, uint visualAura)
    {
        const tank = whoHas(raid, damageAura), partner = whoHas(raid, visualAura);
        assert(tank < raid.heroes.length && partner < raid.heroes.length && tank != partner);
        raid.godlike = false;
        raid.fill();
        const mainHealth = raid.hero(tank).values.health, offHealth = raid.hero(partner).values.health;
        dealDamage(raid.map.unitOf(queen), raid.heroUnit(tank), 1000, Blow.spell());
        assert(mainHealth - raid.hero(tank).values.health == 1000 && offHealth - raid.hero(partner).values.health == 1000,
            "Blood Mirror did not apply the same damage to both tanks");
        raid.godlike = true;
        raid.fill();
    }

    private void checkBite(Scene raid, size_t infected, uint essence, uint thirst)
    {
        enum uint bite = 70_946;
        const target = infected != 2 ? 2 : 3;
        assert(!raid.hero(target).auras.find(essence), "the bite's target was already a vampire");
        raid.placeHero(target, raid.hero(infected).position);
        const request = ClientCastSpell(1, bite, 0, SpellTargets(TargetFlags.unit, raid.hero(target).guid)).encode();
        raid.heroes[infected].write(request.opcode, request.body_);
        assert(raid.runUntil(() => raid.hero(target).auras.find(essence) !is null, 3.seconds), raid.seen());
        assert(!raid.hero(infected).auras.find(thirst) && !raid.hero(infected).values.overrideSpellBar,
            format!"the bite left caster %s in bloodthirst %s with bar %s. Target %s has essence %s."(
                infected, raid.hero(infected).auras.find(thirst) !is null,
                raid.hero(infected).values.overrideSpellBar, target, essence));
    }

    private size_t whoHas(Scene raid, uint spell)
    {
        foreach (i; 0 .. raid.heroes.length)
            if (raid.hero(i).auras.find(spell))
                return i;
        return raid.heroes.length;
    }
}
