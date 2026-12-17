/// The Storm Peaks' quest scenes (the keystone, the drakes, the Wild Wyrm) and Northrend's other small scripts: Gymer's
/// storm clouds, the trespassers' guards, Minigob Manabonk and the Maiden of Ashwood Lake.
module dmangos.world.tests.wrathstormpeaks;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.protocol.chat : ClientTextEmote;
    import dmangos.protocol.pet : ClientPetCastSpell;
    import dmangos.scripting : msecs, seconds;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : MovementFlags, Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.vehicles.vehicle : boardVehicle, dismissFromVehicle;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classPaladin;
    import std.algorithm.searching : all, find;
    import std.format : format;

    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 13_285, brann = 31_810;
        enum uint[] sigils = [193_590, 193_591, 193_592, 193_593, 193_594];
        auto party = new Scene(571, Position(7850.83, -1393.34, 1534.14), [classPaladin], 80, withTerrain: true);
        assert(sigils.all!(entry => party.objects(entry).length == 0), "the unlit sigils are visible all the time");
        party.giveQuest(quest);
        party.gossip(party.the(brann), [0]);
        assert(party.runUntil(() => sigils.all!(entry => party.objects(entry).length == 1), 38.seconds), party.seen());
        assert(party.runUntil(() => party.questState(quest) == QuestState.complete, 8.seconds), party.seen());
        assert(party.runUntil(() => sigils.all!(entry => party.objects(entry).length == 0), 20.seconds), party.seen());
    }

    /// Cold Hearted: the Ice Shard frees a prisoner, who rides the drake and goes when the ride ends.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint prisonerEntry = 29_639, drakeEntry = 29_709, imprisonment = 54_894, iceShard = 55_046;
        auto rescuer = new Scene(571, Position(7404.38, -2733.83, 774), [classPaladin], 80, withTerrain: true);
        auto drake = rescuer.summon(drakeEntry, rescuer.hero.position);
        assert(boardVehicle(rescuer.heroes[0].session.character, drake, 0));
        auto prisoner = nearest(rescuer, prisonerEntry);
        assert(rescuer.runUntil(() => prisoner.auras.find(imprisonment) !is null, 2.seconds), "the prisoner was not frozen");
        barSpell(rescuer, drake, iceShard, prisoner, 1);
        assert(rescuer.runUntil(() => prisoner.movement.transportGuid == drake.guid, 3.seconds), rescuer.seen());
        assert(!prisoner.auras.find(imprisonment) && drake.seating.seatOf(prisoner.guid) > 0);
        rescuer.run(3.seconds);
        assert(prisoner.movement.transportGuid == drake.guid, "the prisoner fell off");
        const guid = prisoner.guid;
        dismissFromVehicle(rescuer.heroes[0].session.character);
        drake.ai.hostDespawn(0);
        assert(rescuer.runUntil(() => rescuer.map.creatureAt(guid) is null || !here(rescuer, guid), 4.seconds),
            "the prisoner stayed without its drake");
        assert(rescuer.runUntil(() => here(rescuer, guid), 400.seconds, 1.seconds), "the prisoner never came back");
        auto back = rescuer.map.creatureAt(guid);
        assert(!back.movement.has(MovementFlags.onTransport));
        assert(rescuer.runUntil(() => back.auras.find(imprisonment) !is null, 2.seconds), "the prisoner came back unfrozen");
    }

    private bool here(Scene scene, ulong guid)
    {
        auto c = scene.map.creatureAt(guid);
        return c !is null && c.alive;
    }

    /// The Drakkensryd: five minutes after its rider fell, the drake has another.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint drakeEntry = 29_625, riderEntry = 29_694;
        auto duelist = new Scene(571, Position(7573.47, -458.37, 1848.29), [classPaladin], 80, withTerrain: true);
        auto drake = duelist.summon(drakeEntry, duelist.hero.position);
        Creature rider()
        {
            auto seated = drake.seating is null ? null : duelist.map.creatureAt(drake.seating.passengers[1]);
            return seated !is null && seated.alive && seated.spawn.entry == riderEntry ? seated : null;
        }
        assert(duelist.runUntil(() => rider !is null, 3.seconds), "the drake came without its rider");
        duelist.kill(rider);
        assert(rider is null);
        duelist.run(240.seconds, 1.seconds);
        assert(rider is null, "the next rider came early");
        assert(duelist.runUntil(() => rider !is null, 70.seconds, 1.seconds), "no new rider came");
    }

    /// The Storm King's Vengeance: the cloud in Gymer's hand heals him, and is spent.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint gymerEntry = 29_884, cloudEntry = 29_939, buddy = 55_430, grab = 55_516, winds = 55_549;
        auto friend = new Scene(571, Position(5587.25, -1965.73, 242.44), [classPaladin], 80, withTerrain: true);
        auto gymer = friend.summon(gymerEntry, friend.hero.position);
        friend.castTriggered(0, buddy, gymer.guid);
        friend.run(1.seconds);
        assert(friend.hero.movement.transportGuid == gymer.guid, friend.seen());
        auto cloud = nearest(friend, cloudEntry);
        assert(cloud.auras.find(55_708), "the cloud has no look");
        gymer.values.setHealth(gymer.values.maxHealth / 2);
        const hurt = gymer.values.health;
        barSpell(friend, gymer, grab, cloud, 1);
        assert(friend.runUntil(() => gymer.auras.find(winds) !is null, 3.seconds), friend.seen());
        assert(friend.runUntil(() => gymer.values.health > hurt + gymer.values.maxHealth / 10, 6.seconds),
            "the Healing Winds did not heal Gymer");
        assert(!cloud.alive, "the cloud was not spent");
    }

    /// Thrusting Hodir's Spear: on the wyrm's back, then in its jaws, to its death.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint wyrmEntry = 30_275, quest = 13_003, spear = 42_769, hodirsSpear = 56_671;
        enum uint forgingAnAlliance = 12_924, frostGiants = 55_858; // (whose phase its area gives)
        enum uint grip = 56_689, grabOn = 60_533, thrust = 56_690, dodge = 56_704, pry = 56_706, fatal = 60_587;
        auto hunter = new Scene(571, Position(7327.67, -2396.08, 794.14), [classPaladin], 80, withTerrain: true);
        hunter.giveQuest(forgingAnAlliance);
        hunter.giveQuest(quest);
        hunter.run(1.seconds);
        assert(hunter.hero.auras.find(frostGiants), "the valley's giants were not at peace");
        Creature challenge()
        {
            auto wyrm = nearest(hunter, wyrmEntry);
            import std.typecons : No;

            hunter.heroes[0].session.character.storeLoot(spear, 1, 0, No.sendError);
            const result = hunter.useCarriedItem(spear, SpellTargets(TargetFlags.unit, wyrm.guid), hodirsSpear);
            assert(hunter.runUntil(() => hunter.hero.movement.transportGuid == wyrm.guid, 20.seconds),
                format!"the spear (result %s) did not bring the wyrm: %s"(result, hunter.seen()));
            return wyrm;
        }
        auto wyrm = challenge();
        assert(wyrm.seating.seatOf(hunter.hero.guid) == 0 && wyrm.petData.knows(grabOn) && wyrm.petData.knows(thrust));
        const held = wyrm.auras.find(grip).stacks;
        assert(held >= 48 && held <= 50, format!"a grip of %s"(held));
        barSpell(hunter, wyrm, thrust, wyrm, 1);
        assert(hunter.runUntil(() => wyrm.auras.find(grip).stacks <= held - 5, 1.seconds),
            "the thrust loosened nothing");
        assert(wyrm.values.health < wyrm.values.maxHealth, "the thrust did not hurt the wyrm");
        const loose = wyrm.auras.find(grip).stacks;
        hunter.run(1500.msecs);
        barSpell(hunter, wyrm, grabOn, wyrm, 2);
        assert(hunter.runUntil(() => wyrm.auras.find(grip).stacks > loose, 1.seconds), "Grab On gave no grip");
        assert(hunter.runUntil(() => hunter.said(32_763), 6.seconds), hunter.seen());
        assert(hunter.runUntil(() => hunter.cast_(60_776, wyrm.guid), 3.seconds), hunter.seen());
        assert(hunter.runUntil(() => hunter.texts.length && hunter.said(32_763), 6.seconds));
        const before = hunter.hero.position;

        hunter.hurtTo(wyrm, 20);
        assert(hunter.runUntil(() => wyrm.seating.seatOf(hunter.hero.guid) == 1, 3.seconds), hunter.seen());
        assert(!wyrm.auras.find(grip) && hunter.said(32_813) && wyrm.petData.knows(pry) && wyrm.petData.knows(fatal));
        assert(hunter.runUntil(() => hunter.cast_(60_864, wyrm.guid), 3.seconds), hunter.seen());
        assert(Scene.distance(before, hunter.hero.position) > 5, "the wyrm did not fly");
        ubyte button = 3;
        assert(hunter.runUntil(() {
            const pried = wyrm.auras.find(pry);
            barSpell(hunter, wyrm, pried !is null && pried.stacks >= 10 ? fatal : pry, wyrm, button++);
            return hunter.questState(quest) == QuestState.complete;
        }, 300.seconds, 1600.msecs), hunter.seen());
        assert(hunter.runUntil(() => !wyrm.alive && !hunter.hero.movement.transportGuid, 40.seconds), hunter.seen());
    }

    /// A rider whose grip fails falls, and the wyrm is wild again.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint wyrmEntry = 30_275, forgingAnAlliance = 12_924, spearCast = 56_671, grip = 56_689;
        auto hunter = new Scene(571, Position(7327.67, -2396.08, 794.14), [classPaladin], 80, withTerrain: true);
        hunter.giveQuest(forgingAnAlliance);
        hunter.run(1.seconds);
        auto wyrm = nearest(hunter, wyrmEntry);
        hunter.castTriggered(0, spearCast, wyrm.guid);
        assert(hunter.runUntil(() => hunter.hero.movement.transportGuid == wyrm.guid, 20.seconds), hunter.seen());
        assert(hunter.runUntil(() => hunter.said(32_784), 80.seconds), "no warning of a failing grip");
        assert(hunter.runUntil(() => !hunter.hero.movement.transportGuid, 20.seconds), "the grip never failed");
        hunter.run(1.seconds);
        assert(wyrm.alive && !wyrm.auras.find(grip) && !wyrm.petOwner);
    }

    /// Dalaran's mages put an Alliance player out of the Sunreaver's Sanctuary, unless disguised.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint trespasser = 54_029, disguise = 70_974;
        auto spy = new Scene(571, Position(5800, 640, 647.6), [classPaladin], 80, withTerrain: true);
        spy.castTriggered(0, disguise, spy.hero.guid);
        const sanctuary = Position(5925, 530, 650.2), outside = Position(5849.16, 602.09, 651.13);
        spy.placeHero(0, sanctuary);
        spy.run(2.seconds);
        spy.placeHero(0, Position(5926, 531, 650.2));
        spy.run(1.seconds);
        assert(!spy.hero.auras.find(trespasser), "the disguise did not hold");
        spy.hero.auras.find(disguise).duration = 1;
        assert(spy.runUntil(() => spy.hero.auras.find(disguise) is null, 3.seconds));
        walk(spy, sanctuary);
        assert(spy.runUntil(() => spy.hero.auras.find(trespasser) !is null, 3.seconds), spy.seen());
        assert(landedAt(spy, outside), "the mage did not put the spy out");
    }

    /// The Sunreaver Pavilion's guards let an Alliance player come near, not behind them.
    unittest
    {
        import std.math : cos, sin;

        if (!haveRealData())
            return;
        enum uint guard = 33_543, trespasser = 63_987;
        auto visitor = new Scene(571, Position(8460, 700, 547.4), [classPaladin], 80, withTerrain: true);
        const outside = Position(8460, 700, 547.4);
        auto post = visitor.all(guard).find!(c => Scene.distance(c.position, Position(8444.42, 680.6, 550.28)) < 2)[0];
        Position beside(float yards)
        {
            auto at = post.position;
            at.x += yards * cos(at.orientation);
            at.y += yards * sin(at.orientation);
            return at;
        }
        visitor.placeHero(0, beside(4));
        visitor.run(1.seconds);
        assert(Scene.distance(visitor.hero.position, beside(4)) < 2, "the guard minded a player before him");
        visitor.run(1.seconds);
        walk(visitor, beside(-3));
        assert(visitor.runUntil(() => visitor.hero.auras.find(trespasser) !is null, 3.seconds), visitor.seen());
        assert(landedAt(visitor, outside), "the guard did not put the visitor out");
    }

    /// Minigob Manabonk: one time in a hundred he finds the only player in Dalaran, and writes to him.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint minigob = 32_838, sheep = 61_834, template_ = 264, mischiefMaker = 44_817;
        const square = Position(5804.15, 624.77, 647.77);
        auto victim = new Scene(571, square, [classPaladin], 80, withTerrain: true);
        foreach (attempt; 0 .. 12)
        {
            foreach (n; 0 .. 100)
                victim.summon(minigob, square);
            victim.run(1500.msecs);
            if (victim.find(minigob) !is null)
                break;
        }
        const come = victim.all(minigob).length;
        assert(come && come < 20, format!"%s came to a lone player"(come));
        assert(victim.runUntil(() => victim.hero.auras.find(sheep) !is null, 75.seconds), victim.seen());
        const letters = victim.w.db.loadMail(victim.hero.lowGuid);
        auto apology = letters.find!(mail => mail.templateId == template_);
        assert(apology.length && apology[0].items.length == 1 && apology[0].items[0].entry == mischiefMaker);
        assert(apology[0].deliverTime >= victim.w.context.unixTime + 200, "the letter came at once");
        assert(victim.runUntil(() => victim.find(minigob) is null, 30.seconds), "he stayed");
    }

    /// A Blade Fit For A Champion: warts without the balm, a frog's love with it, and at last the Maiden and her sword.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 13_666, frogEntry = 33_211, enchanted = 33_224, maiden = 33_220;
        enum uint balm = 44_986, brand = 44_981;
        enum uint balmed = 62_574, warts = 62_581, love = 62_537, kissEmote = 58;
        auto suitor = new Scene(571, Position(3803.5, -4354.35, 181.8), [classPaladin], 80, withTerrain: true);
        auto me = suitor.heroes[0].session.character;
        void kiss(Creature frog)
        {
            suitor.placeHero(0, frog.position);
            suitor.heroes[0].write(Opcode.CMSG_TEXT_EMOTE, ClientTextEmote(kissEmote, 0, frog.guid));
            suitor.run(400.msecs);
        }
        auto admirer = suitor.summon(frogEntry, suitor.hero.position);
        kiss(admirer);
        assert(!suitor.hero.auras.find(warts) && !admirer.auras.find(love), "a kiss without the balm did something");
        suitor.giveQuest(quest);
        assert(me.state.inventory.count(balm) == 1, "the quest gave no lip balm");
        kiss(admirer);
        assert(suitor.hero.auras.find(warts) && !admirer.auras.find(love), "no warts");
        suitor.castTriggered(0, balmed, suitor.hero.guid);
        kiss(admirer);
        assert(!suitor.hero.auras.find(balmed) && admirer.auras.find(love), "the frog did not fall in love");

        suitor.castTriggered(0, balmed, suitor.hero.guid);
        auto frog = nearest(suitor, enchanted);
        kiss(frog);
        assert(suitor.runUntil(() => suitor.said(33_366), 5.seconds), suitor.seen());
        assert(frog.template_.entry == maiden);
        suitor.run(4.seconds);
        suitor.placeHero(0, frog.position);
        suitor.gossip(frog, [0]);
        suitor.run(1.seconds);
        assert(me.state.inventory.count(brand) == 1, "the Maiden gave no sword");
        assert(suitor.questState(quest) == QuestState.complete);
        assert(suitor.runUntil(() => suitor.said(33_367), 30.seconds), suitor.seen());
        const guid = frog.guid;
        assert(suitor.runUntil(() => !here(suitor, guid), 6.seconds), "the Maiden stayed");
    }

    private void walk(Scene scene, Position to)
    {
        import dmangos.protocol.movement : ClientMove;

        auto movement = scene.hero.movement;
        movement.position = to;
        scene.heroes[0].write(Opcode.MSG_MOVE_HEARTBEAT, ClientMove(scene.hero.guid, movement));
        scene.listen();
    }

    // The client answers a teleport on its map; whether that took the first character to `at`.
    private bool landedAt(Scene scene, Position at)
    {
        import dmangos.world.session.packets : ClientTeleportAck;

        scene.heroes[0].write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(scene.hero.guid, 0, 0));
        scene.listen();
        return Scene.distance(scene.hero.position, at) < 5;
    }

    private Creature nearest(Scene scene, uint entry)
    {
        import std.algorithm.searching : minElement;

        auto found = scene.all(entry);
        assert(found.length, format!"no creature %s here"(entry));
        return found.minElement!(c => Scene.distance(c.position, scene.hero.position));
    }

    private void barSpell(Scene scene, Creature vehicle, uint spell, Creature target, ubyte castId)
    {
        const request = ClientPetCastSpell(vehicle.guid, castId, spell, 0,
            SpellTargets(mask: TargetFlags.unit, unit: target.guid)).encode();
        scene.heroes[0].write(request.opcode, request.body_);
        scene.listen();
    }
}
