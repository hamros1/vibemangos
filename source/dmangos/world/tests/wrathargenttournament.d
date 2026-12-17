/// The aspirant's lance, stabled steed and mounted attacks on native tournament targets.
module dmangos.world.tests.wrathargenttournament;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.protocol.movement : ClientMove;
    import dmangos.protocol.pet : ClientPetCastSpell;
    import dmangos.scripting : seconds;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects.updatefields : UNIT_FIELD_FACTIONTEMPLATE;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.session.packets : ClientGuid, ClientItemPos;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classPaladin;
    import std.algorithm.searching : find;
    import std.format : format;
    import std.typecons : No;

    private enum uint stabledSteed = 33_843, ridingSteed = 33_845, lance = 46_106;
    private enum uint meleeQuest = 13_828, rangedQuest = 13_835, chargeQuest = 13_837;
    private enum uint thrust = 62_544, shieldBreaker = 62_575, charge = 62_960;
    private enum uint rangedDefend = 62_719, chargeDefend = 64_100;

    unittest
    {
        if (!haveRealData())
            return;
        auto aspirant = new Scene(571, Position(8597.34, 938.71, 548.83), [classPaladin], 80, withTerrain: true);
        auto stable = aspirant.the(stabledSteed);
        aspirant.placeHero(0, stable.position);
        aspirant.heroes[0].write(Opcode.CMSG_SPELLCLICK, ClientGuid(stable.guid));
        aspirant.run(1.seconds);
        assert(!aspirant.hero.movement.transportGuid && !aspirant.find(ridingSteed),
            "the stabled steed summoned without a lance");
        equipLance(aspirant);

        aspirant.giveQuest(meleeQuest);
        aspirant.giveQuest(rangedQuest);
        aspirant.giveQuest(chargeQuest);
        aspirant.heroes[0].write(Opcode.CMSG_SPELLCLICK, ClientGuid(stable.guid));
        assert(aspirant.runUntil(() => aspirant.hero.movement.transportGuid != 0, 4.seconds), aspirant.seen());
        auto steed = aspirant.map.creatureAt(aspirant.hero.movement.transportGuid);
        assert(steed.spawn.entry == ridingSteed && steed.petData.knows(thrust));
        aspirant.gossip(targetAt(aspirant, steed, 33_973, Position(8620.39, 899.61, 545.18), 2), [0]);
        aspirant.gossip(targetAt(aspirant, steed, 33_974, Position(8622.99, 853.17, 545.18), 2), [0]);
        aspirant.gossip(targetAt(aspirant, steed, 33_972, Position(8638.35, 887.02, 545.48), 2), [0]);
        foreach (quest; [meleeQuest, rangedQuest, chargeQuest])
            assert(aspirant.hero.questStatus[quest].mobCount[0] == 1, "the instructor did not give training credit");

        auto melee = targetAt(aspirant, steed, 33_229, Position(8622.50, 910.99, 545.22), 2);
        mountedSpell(aspirant, steed, thrust, melee, 1);
        assert(aspirant.runUntil(() => credit(aspirant, meleeQuest) == 1, 3.seconds), aspirant.seen());

        auto ranged = targetAt(aspirant, steed, 33_243, Position(8626.61, 855.01, 545.18), 18);
        foreach (layer; 0 .. 3)
        {
            mountedSpell(aspirant, steed, shieldBreaker, ranged, cast(ubyte)(2 + layer));
            aspirant.run(3.seconds);
        }
        assert(!credit(aspirant, rangedQuest) && !ranged.auras.find(rangedDefend), aspirant.seen());
        mountedSpell(aspirant, steed, shieldBreaker, ranged, 5);
        assert(aspirant.runUntil(() => credit(aspirant, rangedQuest) == 1, 3.seconds), aspirant.seen());

        auto charger = targetAt(aspirant, steed, 33_272, Position(8638.93, 881.69, 545.42), 18);
        aspirant.run(3.seconds);
        mountedSpell(aspirant, steed, shieldBreaker, charger, 6);
        assert(aspirant.runUntil(() => charger.auras.find(chargeDefend) is null, 4.seconds), aspirant.seen());
        aspirant.run(2.seconds);
        mountedSpell(aspirant, steed, charge, charger, 7);
        assert(aspirant.runUntil(() => credit(aspirant, chargeQuest) == 1, 4.seconds), aspirant.seen());
    }

    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 14_074, narasi = 34_880, exaltedChampion = 3676;
        auto champion = new Scene(571, Position(8606.21, 661.78, 550.33), [classPaladin], 80, withTerrain: true);
        assert(!champion.takeQuest(champion.the(narasi), quest), "Narasi offered her daily without its achievement");
        champion.w.db.saveAchievement(champion.hero.lowGuid, exaltedChampion, cast(uint) champion.w.context.unixTime);
        champion.restartAfterCrash();
        assert(champion.takeQuest(champion.the(narasi), quest), "Narasi withheld her daily from the eligible champion");
    }

    /// The Grand Melee: a valiant is challenged, loses his shield and his duel, and pays with a mark, once a day. The
    /// Aspirant's Challenge: the squire calls a rider, who comes, fights and gives in.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint grandMelee = 13_665, valiantEntry = 33_561, mark = 45_127, bested = 64_814, friendly = 35;
        enum uint aspirantsChallenge = 13_679, squireEntry = 33_447, riderEntry = 33_448;
        auto jouster = new Scene(571, Position(8597.34, 938.71, 548.83), [classPaladin], 80, withTerrain: true);
        auto stable = jouster.the(stabledSteed);
        jouster.placeHero(0, stable.position);
        equipLance(jouster);
        jouster.heroes[0].write(Opcode.CMSG_SPELLCLICK, ClientGuid(stable.guid));
        assert(jouster.runUntil(() => jouster.hero.movement.transportGuid != 0, 4.seconds), jouster.seen());
        auto steed = jouster.map.creatureAt(jouster.hero.movement.transportGuid);

        rideTo(jouster, steed, Position(8625.0, 725.4, 548.1));
        auto valiant = jouster.the(valiantEntry);
        rideTo(jouster, steed, valiant.position);
        jouster.gossip(valiant, [0]);
        jouster.run(5.seconds);
        assert(!valiant.ai.hostInCombat(), "he fights whoever rides by");
        jouster.giveQuest(grandMelee);
        duel(jouster, steed, valiant, [0]);
        assert(jouster.hero.inventory.count(mark) == 1, "no Mark of the Valiant: " ~ jouster.seen());
        assert(jouster.hero.auras.find(bested) !is null, "he may be fought again today");
        assert(jouster.runUntil(() => valiant.values.get!UNIT_FIELD_FACTIONTEMPLATE == friendly && !valiant.ai.hostInCombat(), 3.seconds));
        jouster.run(10.seconds);
        jouster.gossip(valiant, [0]);
        jouster.run(5.seconds);
        assert(!valiant.ai.hostInCombat(), "he was fought twice in a day");

        jouster.giveQuest(aspirantsChallenge);
        rideTo(jouster, steed, Position(8606.5, 963.8, 548.3));
        jouster.gossip(jouster.the(squireEntry), [0]);
        assert(jouster.runUntil(() => jouster.find(riderEntry) !is null, 3.seconds), "the squire called nobody");
        auto rider = jouster.the(riderEntry);
        duel(jouster, steed, rider, null);
        assert(jouster.hero.questStatus[aspirantsChallenge].mobCount[0] == 1, jouster.seen());
        assert(jouster.runUntil(() => jouster.find(riderEntry) is null, 10.seconds), "the rider stayed");

        enum uint valiantsChallenge = 13_699, dannyEntry = 33_518, championEntry = 33_707;
        jouster.giveQuest(valiantsChallenge);
        rideTo(jouster, steed, Position(8549.6, 1140.0, 557.5));
        jouster.gossip(jouster.the(dannyEntry), [0]);
        assert(jouster.runUntil(() => jouster.find(championEntry) !is null, 3.seconds), "Danny called nobody");
        duel(jouster, steed, jouster.the(championEntry), null);
        assert(jouster.hero.questStatus[valiantsChallenge].mobCount[0] == 1, jouster.seen());
    }

    private void rideTo(Scene scene, Creature steed, Position at)
    {
        auto movement = steed.movement;
        movement.position = Position(at.x - 2, at.y, at.z, 0);
        scene.heroes[0].write(Opcode.MSG_MOVE_HEARTBEAT, ClientMove(steed.guid, movement));
        scene.run(1.seconds);
    }

    // The duel with `foe` (challenged by `options` of its menu), to its end.
    private void duel(Scene scene, Creature steed, Creature foe, const(uint)[] options)
    {
        enum uint npcCharge = 63_010;

        if (options)
            scene.gossip(foe, options);
        assert(scene.runUntil(() => foe.ai.hostInCombat(), 25.seconds), "no duel began: " ~ scene.seen());
        assert(foe.auras.find(rangedDefend).stacks >= 3, "he fights without his shield");
        const health = steed.values.health;
        assert(scene.runUntil(() => scene.cast_(npcCharge), 15.seconds), format!"he did not charge from %s at %s: %s"(foe.position, steed.position,
            scene.seen()));
        scene.run(4.seconds);
        assert(steed.values.health < health, "his lance hurts nobody");
        ubyte casts = 1;
        auto away = steed.movement; // (it takes five yards: out of his reach, before he follows)
        away.position = Position(foe.position.x - 15, foe.position.y, foe.position.z, 0);
        scene.heroes[0].write(Opcode.MSG_MOVE_HEARTBEAT, ClientMove(steed.guid, away));
        mountedSpell(scene, steed, shieldBreaker, foe, casts++);
        // (a layer comes back every ten seconds)
        bool broken()
        {
            const shield = foe.auras.find(rangedDefend);
            return shield is null || shield.stacks < 3;
        }
        assert(scene.runUntil(&broken, 2.seconds), "Shield-Breaker took no layer: " ~ scene.seen());
        foe.values.setHealth(foe.values.maxHealth / 100 * 8);
        foreach (round; 0 .. 20)
        {
            steed.values.setHealth(steed.values.maxHealth);
            if (!foe.ai.hostInCombat())
                break;
            rideTo(scene, steed, foe.position);
            mountedSpell(scene, steed, thrust, foe, casts++);
            scene.run(1.seconds);
        }
        assert(foe.alive && !foe.ai.hostInCombat(), "he fights on: " ~ scene.seen());
    }

    private void equipLance(Scene aspirant)
    {
        import dmangos.world.character.inventory : isInventoryPos;

        auto me = aspirant.heroes[0].session.character;
        me.storeLoot(lance, 1, 0, No.sendError);
        auto carried = me.state.inventory.all().find!(item => item.entry == lance
            && isInventoryPos(item.bagSlot, item.slot));
        assert(carried.length);
        aspirant.heroes[0].write(Opcode.CMSG_AUTOEQUIP_ITEM, ClientItemPos(carried[0].bagSlot, carried[0].slot));
        aspirant.listen();
    }

    private Creature targetAt(Scene aspirant, Creature steed, uint entry, Position at, float distance)
    {
        auto movement = steed.movement;
        movement.position = Position(at.x - distance, at.y, at.z, 0);
        aspirant.heroes[0].write(Opcode.MSG_MOVE_HEARTBEAT, ClientMove(steed.guid, movement));
        aspirant.run(1.seconds);
        auto targets = aspirant.all(entry).find!(candidate => Scene.distance(candidate.position, at) < 1);
        assert(targets.length);
        return targets[0];
    }

    private void mountedSpell(Scene aspirant, Creature steed, uint spell, Creature target, ubyte castId)
    {
        const request = ClientPetCastSpell(steed.guid, castId, spell, 0,
            SpellTargets(mask: TargetFlags.unit, unit: target.guid)).encode();
        aspirant.heroes[0].write(request.opcode, request.body_);
        aspirant.listen();
    }

    private uint credit(Scene aspirant, uint quest)
    {
        return aspirant.hero.questStatus[quest].mobCount[1];
    }
}
