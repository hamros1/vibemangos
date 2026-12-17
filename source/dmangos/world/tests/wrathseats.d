/// Creatures in vehicles' seats, and the quests told with them: Gymer, the Frostbrood Skytalons; then the finales of
/// Overlord Drakuru (Betrayal) and Engineer Helice (Engineering a Disaster).
module dmangos.world.tests.wrathseats;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.protocol.pet : ClientPetCastSpell;
    import dmangos.scripting : msecs, Reaction, seconds;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : MovementFlags, Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.session.packets : ClientGossipSelectOption, ClientTeleportAck;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.vehicles.vehicle : dismissCreature, dismissFromVehicle, seatCreature, throwCreature;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.wrathquestspellsb : Story;
    import std.algorithm.searching : count;
    import std.format : format;
    import std.math : abs;

    private enum uint gymerEntry = 29_884, vargul = 29_887, ride = 55_430;
    private enum ubyte hand = 1;

    private bool rides(const Creature rider, const Creature vehicle)
    {
        return rider.movement.transportGuid == vehicle.guid && rider.movement.has(MovementFlags.onTransport)
            && vehicle.seating.seatOf(rider.guid) >= 0;
    }

    private bool present(Story s, ulong guid)
    {
        auto c = s.map.creatureAt(guid);
        return c !is null && c.alive && c.map !is null;
    }

    private void barSpell(Story s, Creature vehicle, uint spell, Creature target = null)
    {
        const targets = target is null ? SpellTargets(TargetFlags.self)
            : SpellTargets(mask: TargetFlags.unit, unit: target.guid);
        const request = ClientPetCastSpell(vehicle.guid, 1, spell, 0, targets).encode();
        s.heroes[0].write(request.opcode, request.body_);
        s.listen();
    }

    private void seats() // on, along, off, thrown; the vehicle's end
    {
        auto s = new Story(Position(5587.25, -1965.73, 242.44));
        auto giant = s.beside(gymerEntry, 5);
        auto rider = s.beside(vargul, 8);
        rider.ai.hostReactState(Reaction.passive);
        const boarded = s.opcodes.get(Opcode.SMSG_MONSTER_MOVE_TRANSPORT, 0);
        s.check(seatCreature(giant, rider, hand), "the vargul got no seat");
        s.listen();
        s.check(s.opcodes.get(Opcode.SMSG_MONSTER_MOVE_TRANSPORT, 0) > boarded, "nobody was shown it seated");
        s.check(rides(rider, giant) && rider.seated && rider.movement.transportSeat == hand, "it is not in its seat");
        auto second = s.beside(vargul, 9);
        s.check(!seatCreature(giant, second, hand), "two sit in one hand");

        giant.ai.hostMoveTo(locationOf(giant, 25), 1, run: true);
        s.run(4.seconds);
        s.check(rider.position.distanceSq2d(giant.position) < 15 ^^ 2 && rides(rider, giant), "it was left behind");

        dismissCreature(rider);
        s.listen();
        s.check(!rider.seated && !rider.movement.has(MovementFlags.onTransport)
            && giant.seating.passengers[hand] == 0, "it did not get out");

        s.check(seatCreature(giant, rider, hand), "it got no second ride");
        const from = giant.position;
        auto to = Position(from.x, from.y, from.z);
        to.x += 20;
        s.check(throwCreature(rider, to, 20), "it was not thrown");
        s.run(2.seconds);
        s.check(abs(rider.position.x - to.x) < 3 && abs(rider.position.y - to.y) < 3,
            format!"it landed at %s, not %s"(rider.position, to));

        s.check(seatCreature(giant, rider, hand), "it got no third ride");
        s.kill(giant);
        s.run(1.seconds);
        s.check(!rider.seated && rider.alive, "it still rides a dead giant");

        auto other = s.beside(gymerEntry, 6);
        s.check(seatCreature(other, rider, hand), "the other giant took nobody");
        const gone = other.guid;
        other.ai.hostDespawn(0);
        s.run(1.seconds);
        s.check(!present(s, gone) && !rider.seated && present(s, rider.guid), "it went with a giant not its own");
        s.end();
    }

    private auto locationOf(const Creature c, float ahead)
    {
        import dmangos.scripting : Location;

        return Location(c.position.x + ahead, c.position.y, c.position.z);
    }

    private void gymer() // The Storm King's Vengeance
    {
        enum uint quest = 12_919, grab = 55_516, throwIt = 55_421, grabbed = 55_424, navarius = 29_821;
        enum uint thrym = 29_895, stormCloud = 29_939;
        auto s = new Story(Position(5587.25, -1965.73, 242.44));
        s.giveQuest(quest);
        auto giant = s.beside(gymerEntry, 3);
        s.casts(ride, giant);
        s.run(1.seconds);
        s.check(s.hero.movement.transportGuid == giant.guid, "nobody rides Gymer");
        foreach (cloud; s.all(stormCloud)) // (he takes whatever is nearest)
            s.kill(cloud);
        auto missile = s.beside(vargul, 6);
        barSpell(s, giant, grab, missile);
        s.await(() => rides(missile, giant), 3.seconds, "Gymer grabbed nothing");
        s.check(missile.auras.find(grabbed) !is null, "his catch is not held still");
        auto near = s.beside(vargul, 32);
        s.run(2.seconds);
        barSpell(s, giant, throwIt);
        s.run(500.msecs);
        s.check(!missile.seated, "the vargul was not thrown");
        near.values.setHealth(near.values.maxHealth / 4); // (its armour takes a third of the blast)
        s.run(3.seconds);
        s.check(!near.alive, format!"the vargul did not blow up: %s and %s left, at %s and %s"(missile.values.health,
            near.values.health, missile.position, near.position));
        s.check(missile.values.health < missile.values.maxHealth, "the blast spared the one thrown");
        s.check(s.count(quest) > 0, format!"no credit: %s"(s.hero.questStatus[quest].mobCount));

        auto prince = s.beside(navarius, 15);
        const before = s.all(thrym).length;
        s.kill(prince);
        s.run(1.seconds);
        s.check(s.all(thrym).length == before + 1, "Navarius's death brought no Thrym");

        dismissFromVehicle(s.heroes[0].session.character);
        const guid = giant.guid;
        s.await(() => !present(s, guid), 8.seconds, "Gymer stayed without his rider");
        s.end();
    }

    private void skytalon() // Volatility
    {
        enum uint quest = 13_239, kit = 43_608, assemble = 59_036, setUp = 55_088;
        enum uint decoyEntry = 31_578, wyrmEntry = 31_583;
        auto s = new Story(Position(6781.35, 1138.87, 276.5));
        s.giveQuest(quest);
        s.casts(assemble);
        s.await(() => s.find(decoyEntry) !is null, 8.seconds, "no decoy was set up");
        if (auto decoy = s.find(decoyEntry))
        {
            s.await(() => s.find(wyrmEntry) !is null, 5.seconds, "no skytalon came");
            auto wyrm = s.find(wyrmEntry);
            s.await(() => wyrm !is null && rides(decoy, wyrm), 25.seconds, "the skytalon left the decoy");
            const held = decoy.position.z;
            s.run(3.seconds);
            s.check(decoy.position.z > held + 5, format!"it was not carried off: %s from %s"(decoy.position.z, held));
            s.await(() => s.count(quest) == 1, 10.seconds, "the bomb counted for nobody");
        }
        s.end();
    }

    private void betrayal()
    {
        enum uint quest = 12_713, drakuruBelow = 28_503, betrayed = 28_998, troll = 28_931, lichKing = 28_498;
        enum uint darkHorizon = 12_664, infiltration = 12_661;
        enum uint skull = 191_458, lastWish = 202_357, disguise = 51_966, expiring = 52_010;
        auto s = new Story(Position(6131.88, -1955.0, 417.78));
        auto drakuru = s.the(drakuruBelow);
        size_t trolls() { return s.all(troll).count!(c => c.position.z > 580); } // (the others stand a floor below)
        s.gossip(drakuru, [0]);
        s.run(1.seconds);
        s.check(s.find(betrayed) is null, "he takes up whoever asks");
        s.hero.data.rewardedQuests[darkHorizon] = true; // done before its twin's orders came
        s.giveQuest(infiltration);
        s.gossip(drakuru, [0]);
        s.run(1.seconds);
        s.check(s.count(infiltration) == 1, "his report counted for nothing");
        s.hero.questStatus.remove(infiltration);
        s.giveQuest(quest);
        s.casts(disguise);
        s.gossip(drakuru, [0]);
        s.run(1.seconds);
        s.check(s.hero.position.z > 580, format!"the player was not taken up: %s"(s.hero.position));
        s.heroes[0].write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(s.hero.guid, 0, 0));
        s.listen();
        s.await(() => s.find(betrayed) !is null, 2.seconds, "he is not at the top");
        auto boss = s.the(betrayed);
        s.run(12.seconds);
        s.check(s.said(29_441) && trolls() == 4, format!"%s trolls came"(trolls()));
        s.await(() => s.wears(expiring), 10.seconds, "the disguise held");
        s.await(() => s.said(29_885), 14.seconds, "he saw no treachery");
        s.await(() => boss.ai.hostInCombat(), 4.seconds, "he does not fight");
        s.run(10.seconds);
        s.hurtTo(boss, 5);
        s.await(() => s.said(29_922), 5.seconds, "he fights to the death");
        s.await(() => trolls() == 0, 3.seconds, "his trolls stayed");
        s.await(() => s.find(lichKing) !is null, 12.seconds, "his master did not come");
        s.await(() => s.said(29_986), 40.seconds, "the Lich King says nothing");
        s.await(() => !boss.alive, 25.seconds, "Drakuru lives");
        s.run(2.seconds);
        s.check(s.objects(skull).length == 1, format!"%s skulls lie there"(s.objects(skull).length));
        s.check(s.objects(lastWish).length == 1, "there is no way out");
        s.await(() => s.said(29_985), 35.seconds, "the Lich King did not finish");
        s.await(() => s.find(lichKing) is null, 45.seconds, "the Lich King stayed");
        if (s.objects(lastWish).length)
        {
            auto wish = s.objects(lastWish)[0];
            s.placeHero(0, wish.position);
            s.use(wish);
            s.heroes[0].write(Opcode.CMSG_GOSSIP_SELECT_OPTION, ClientGossipSelectOption(guid: wish.guid, option: 0));
            s.await(() => s.hero.position.z < 500, 3.seconds, "the last wish led nowhere");
        }
        s.end();
    }

    private void helice() // Engineering a Disaster
    {
        enum uint quest = 12_688, engineer = 28_787, blast = 46_419;
        auto s = new Story(Position(5912.0, 5380.5, -98.8));
        auto guide = s.the(engineer);
        s.check(s.takeQuest(guide, quest), "Helice did not offer her quest");
        const guid = guide.guid;
        bool gone;
        foreach (second; 0 .. 240)
        {
            auto c = s.map.creatureAt(guid);
            gone = c is null || !c.alive;
            if (gone || s.questState(quest) == QuestState.complete)
                break;
            if (c !is null)
                s.killAttackers(c);
            if (second % 2 == 0)
                s.placeHero(0, c.position);
            s.run(1.seconds);
        }
        s.check(s.questState(quest) == QuestState.complete, format!"she is at %s"(guide.position));
        s.check(s.said(28_857) && s.said(28_862) && s.said(28_865), "she was silent at a stop");
        s.check(s.cast_(blast), "nothing blew up");
        s.await(() => !present(s, guid), 25.seconds, "she did not go home");
        s.end();
    }

    private void unstableExplosive() // Aberrations: the U.D.E.D. kept too long
    {
        enum uint device = 40_686, detonation = 54_892;
        auto s = new Story(Position(7850.83, -1393.34, 1534.14));
        s.give(device);
        s.godlike = false;
        s.run(200.msecs);
        const health = s.heroUnit.health;
        s.casts(detonation);
        s.check(s.hero.inventory.count(device) == 0, "the bomb is still in the bag");
        s.check(s.heroUnit.health < health, "it hurt nobody");
        s.end();
    }

    unittest
    {
        if (!haveRealData())
            return;
        string[] failures;
        static foreach (part; ["seats", "gymer", "skytalon", "betrayal", "helice", "unstableExplosive"])
            try
                mixin(part)();
            catch (Throwable e)
                failures ~= format!"%s: %s:%s %s"(part, e.file, e.line, e.msg);
        import std.array : join;

        assert(failures.length == 0, "\n" ~ failures.join("\n"));
    }
}
