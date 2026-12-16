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
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.session.packets : ClientGuid, ClientItemPos;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classPaladin;
    import std.algorithm.searching : find;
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
