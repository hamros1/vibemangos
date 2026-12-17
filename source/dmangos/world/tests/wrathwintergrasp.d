/// The native Dalaran registrar opens the same Wintergrasp queue as the battlefield client.
module dmangos.world.tests.wrathwintergrasp;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : seconds;
    import dmangos.world.creatures.npcdata : GossipOption;
    import dmangos.world.events.worldpvp : PvpTeam, WorldPvpHost;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.session.packets : ClientGuid, ClientTeleportAck;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classPaladin;
    import std.algorithm.searching : any;

    unittest
    {
        if (!haveRealData())
            return;
        auto applicant = new Scene(571, Position(5688.5, 776.9, 647.84), [classPaladin], 80, withTerrain: true);
        auto registrar = applicant.the(32_169);
        auto session = applicant.heroes[0].session.character;
        applicant.gossip(registrar, []);
        assert(!session.npcs.gossipItems.any!(item => item.optionId == GossipOption.wintergraspQueue),
            "the registrar offered a place before the queue opened");

        auto host = applicant.w.context.services.local!WorldPvpHost();
        host.state.wintergrasp.until = applicant.w.context.unixTime + 600;
        host.state.wintergrasp.queueing = true;
        host.start();
        applicant.run(1.seconds);
        applicant.gossip(registrar, []);
        assert(session.npcs.gossipItems.length && session.npcs.gossipItems[0].optionId == GossipOption.wintergraspQueue,
            "the Alliance registrar did not offer to queue");
        applicant.gossip(registrar, [0]);
        assert(applicant.runUntil(() => host.wintergraspWaiting.has(applicant.hero.guid), 3.seconds), applicant.seen());
        assert(applicant.opcodes.get(cast(ushort) Opcode.SMSG_BATTLEFIELD_MGR_QUEUE_REQUEST_RESPONSE, 0) == 1,
            "no queue response was sent to the client");
    }

    unittest
    {
        if (!haveRealData())
            return;
        enum uint portalEntry = 193_772;
        immutable Position dalaran = Position(5686.80, 773.17, 647.75);
        immutable Position keep = Position(5386.05, 2840.97, 418.68);
        immutable Position allianceCamp = Position(5101.28, 2186.56, 373.55);
        auto traveller = new Scene(571, dalaran, [classPaladin], 80, withTerrain: true);
        auto host = traveller.w.context.services.local!WorldPvpHost();
        host.state.wintergrasp.until = traveller.w.context.unixTime + 1200;
        host.state.wintergrasp.defender = PvpTeam.alliance;
        host.start();
        traveller.run(1.seconds);
        traveller.use(traveller.objects(portalEntry)[0]);
        traveller.run(1.seconds);
        traveller.heroes[0].write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(traveller.hero.guid, 0, 0));
        assert(traveller.runUntil(() => Scene.distance(traveller.hero.position, keep) < 3, 5.seconds),
            traveller.seen());

        traveller.moveHeroes(dalaran);
        host.state.wintergrasp.defender = PvpTeam.horde;
        host.start();
        traveller.run(1.seconds);
        traveller.use(traveller.objects(portalEntry)[0]);
        traveller.run(1.seconds);
        traveller.heroes[0].write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(traveller.hero.guid, 0, 0));
        assert(traveller.runUntil(() => Scene.distance(traveller.hero.position, allianceCamp) < 3, 5.seconds),
            traveller.seen());
    }

    // A southern tower down counts for the defenders ("Southern Sabotage"), a wall for the attackers near it.
    unittest
    {
        import dmangos.world.events.wintergrasp : wintergraspBuildings, WintergraspBuildingReport;
        import dmangos.world.objects.buildings : BuildingState;

        if (!haveRealData())
            return;
        enum uint sabotage = 13_538, defendTheSiege = 13_222, flamewatch = 190_358, wall = 190_219;

        int credited(PvpTeam defender, uint quest, uint fallen, bool near)
        {
            auto fighter = new Scene(571, Position(5314.51, 2703.69, 408.55), [classPaladin], 80, withTerrain: true);
            foreach (ref spawn; fighter.w.context.worldData.gameObjectSpawns)
                if (near && spawn.entry == fallen && spawn.map == 571)
                    fighter.moveHeroes(Position(spawn.x, spawn.y, spawn.z));
            auto host = fighter.w.context.services.local!WorldPvpHost();
            host.state.wintergrasp.battling = host.state.wintergrasp.queueing = true;
            host.state.wintergrasp.until = fighter.w.context.unixTime + 1200;
            host.state.wintergrasp.defender = defender;
            host.state.wintergrasp.join(fighter.hero.guid, PvpTeam.alliance);
            host.start();
            fighter.giveQuest(quest);
            fighter.run(2.seconds);
            foreach (i, b; wintergraspBuildings)
                if (b.entry == fallen)
                {
                    const report = WintergraspBuildingReport(cast(uint) i, BuildingState.destroyed);
                    host.wintergraspBuilding(report);
                }
            fighter.run(1.seconds);
            return fighter.hero.questStatus[quest].mobCount[0];
        }

        assert(credited(PvpTeam.alliance, sabotage, flamewatch, near: false) == 1, "no credit for the tower");
        assert(credited(PvpTeam.horde, sabotage, flamewatch, near: false) == 0, "an attacker's own tower counted");
        assert(credited(PvpTeam.horde, defendTheSiege, wall, near: true) == 1, "no credit for the wall");
        assert(credited(PvpTeam.horde, defendTheSiege, wall, near: false) == 0, "a wall far off counted");
    }

    unittest
    {
        if (!haveRealData())
            return;

        void checkSiegePad(PvpTeam keeper)
        {
            enum uint catapult = 27_881, teleportAura = 49_759;
            const pad = Position(5314.51, 2703.69, 408.55);
            auto crew = new Scene(571, Position(5314.51, 2703.69, 408.55), [classPaladin], 80, withTerrain: true);
            auto host = crew.w.context.services.local!WorldPvpHost();
            host.state.wintergrasp.battling = true;
            host.state.wintergrasp.queueing = true;
            host.state.wintergrasp.until = crew.w.context.unixTime + 1200;
            host.state.wintergrasp.defender = keeper;
            host.state.wintergrasp.join(crew.hero.guid, PvpTeam.alliance);
            host.start();
            crew.run(1.seconds);
            auto vehicle = crew.summon(catapult, pad);
            crew.heroes[0].write(Opcode.CMSG_SPELLCLICK, ClientGuid(vehicle.guid));
            assert(crew.runUntil(() => crew.hero.movement.transportGuid == vehicle.guid, 3.seconds), crew.seen());
            crew.run(3.seconds);
            if (keeper == PvpTeam.horde)
            {
                assert(Scene.distance(vehicle.position, pad) < 3, "the fortress pad teleported an attacker");
                return;
            }
            assert(Scene.distance(vehicle.position, Position(pad.x - 60, pad.y, pad.z + 1)) < 3,
                "the occupied defending catapult stayed on the pad");
            assert(Scene.distance(vehicle.position, crew.hero.position) < 4 && vehicle.auras.find(teleportAura),
                "the fortress pad lost its rider or skipped the teleport aura");
        }

        checkSiegePad(PvpTeam.horde);
        checkSiegePad(PvpTeam.alliance);
    }

    unittest
    {
        if (!haveRealData())
            return;
        enum uint guide = 31_842, keepGraveyard = 1285;
        immutable Position guideAt = Position(5140.79, 2179.12, 390.95);
        immutable Position keep = Position(5537.46, 2904.91, 517.66);
        auto traveller = new Scene(571, guideAt, [classPaladin], 80, withTerrain: true);
        auto host = traveller.w.context.services.local!WorldPvpHost();
        host.state.wintergrasp.until = traveller.w.context.unixTime + 1200;
        host.state.wintergrasp.defender = PvpTeam.horde;
        host.start();
        traveller.run(1.seconds);
        auto spirit = traveller.the(guide);
        auto session = traveller.heroes[0].session.character;
        traveller.gossip(spirit, []);
        assert(!session.npcs.gossipItems.any!(item => item.actionMenu == keepGraveyard),
            "the guide offered a graveyard on the opposing side");

        host.state.wintergrasp.defender = PvpTeam.alliance;
        host.start();
        traveller.run(1.seconds);
        traveller.gossip(spirit, []);
        assert(session.npcs.gossipItems.length && session.npcs.gossipItems[0].actionMenu == keepGraveyard,
            "the guide omitted the fortress graveyard after its faction won");
        traveller.gossip(spirit, [0]);
        traveller.heroes[0].write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(traveller.hero.guid, 0, 0));
        assert(traveller.runUntil(() => Scene.distance(traveller.hero.position, keep) < 3, 5.seconds),
            traveller.seen());
    }
}
