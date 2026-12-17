/// Both routes of the Gunship Battle on the installed 3.3.5a transport, spell and world data.
module dmangos.world.tests.wrathgunship;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : ActionResult, EncounterState, EntityRef, Location, msecs, seconds, tag;
    import dmangos.world.objects.transports : ShipObject;
    import dmangos.world.tests.realscriptkit_raids : Scene, Race, classWarrior, spawnOf;
    import dmangos.world.tests.realspelltests : haveRealData;

    unittest
    {
        if (!haveRealData())
            return;

        import std.format : format;
        import dmangos.bytes : ByteWriter;
        import dmangos.protocol.npc : ClientGossipSelectOption, ClientNpcGuid;
        import dmangos.protocol.teleport : ClientTeleportAck;
        import dmangos.world.objects.movement : MovementFlags, Position;
        import dmangos.world.session.opcodes : Opcode;
        import dmangos.world.session.packets : ClientGuid;
        import dmangos.world.spells.casting : TargetFlags, TargetMask;

        enum uint icecrown = 631, lady = 36_855;
        enum gunship = tag!"icecrown.gunship", arrived = tag!"icecrown.gunship_docked";
        foreach (horde; [false, true])
        {
            auto at = spawnOf(icecrown, lady);
            auto raid = new Scene(icecrown, at, Race(horde ? 2 : 1), classWarrior, 80);
            assert(raid.map.everywhere.length == 0, "a ship appeared before Deathwhisper died");
            raid.clear(at, 100, [lady]);
            raid.kill(raid.the(lady));
            assert(raid.map.everywhere.length == 1, "Deathwhisper did not open the dock");
            const friendly = cast(const ShipObject) raid.map.everywhere[0];
            const friendlyEntry = horde ? 201_812u : 201_580u;
            const enemyEntry = horde ? 201_811u : 201_581u;
            assert(friendly !is null && friendly.entry == friendlyEntry, "the wrong faction's ship came to the dock");
            auto captain = raid.the(horde ? 36_939 : 36_948);
            auto client = &raid.heroes[0];
            auto director = raid.w.context.instanceScript(raid.instance);
            const deck = captain.movement.transportOffset;
            assert(director.hostLandOnDeck(EntityRef(friendly.guid), EntityRef(raid.hero().guid),
                Location(deck.x - 2, deck.y, deck.z)) == ActionResult.ok);
            client.write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(raid.hero().guid, 0, 0));
            assert(raid.hero().movement.has(MovementFlags.onTransport)
                && raid.hero().movement.transportGuid == friendly.guid, "the player did not board the ship");

            client.write(Opcode.CMSG_GOSSIP_HELLO, ClientNpcGuid(captain.guid));
            raid.listen();
            assert(client.session.character.npcs.scriptGossipActions == [cast(uint)tag!"icecrown.gunship_launch"],
                format!"the captain did not offer to sail (script %s, answer %s, distance %s, menu %s)"(
                    captain.ai.inspectScript(), director.ask(EntityRef(captain.guid), tag!"icecrown.gunship_offering"),
                    captain.position.distanceSq(raid.hero().position),
                    client.session.character.npcs.scriptGossipActions));
            client.write(Opcode.CMSG_GOSSIP_SELECT_OPTION, ClientGossipSelectOption(guid: captain.guid, option: 0));
            raid.listen();
            assert(raid.ask(gunship) == EncounterState.inProgress);
            assert(raid.map.everywhere.length == 2, "the opponent's ship is missing");
            const enemy = cast(const ShipObject) raid.map.everywhere[1];
            assert(enemy !is null && enemy.entry == enemyEntry);
            const initial = raid.hero().position;
            raid.run(12.seconds);
            assert(raid.hero().position.distanceSq(initial) > 400, "the moving deck left its passenger behind");
            const opposingHull = horde ? 37_540u : 37_215u;
            const boardingWave = horde ? 36_950u : 36_957u;
            assert(raid.runUntil(() => raid.find(boardingWave) !is null, 90.seconds),
                "no crew boarded the friendly ship");
            assert(raid.opcodes.get(Opcode.SMSG_UPDATE_INSTANCE_ENCOUNTER_UNIT, 0) >= 2, "no frames for the ships");
            auto boarder = raid.the(boardingWave);
            auto hull = raid.the(opposingHull);
            assert(hull.movement.transportGuid == enemy.guid);
            auto cannon = raid.all(horde ? 36_839 : 36_838)[0];
            const seat = cannon.movement.transportOffset;
            assert(director.hostLandOnDeck(EntityRef(friendly.guid), EntityRef(raid.hero().guid),
                Location(seat.x, seat.y, seat.z)) == ActionResult.ok);
            client.write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(raid.hero().guid, 0, 0));
            client.write(Opcode.CMSG_SPELLCLICK, ClientGuid(cannon.guid));
            raid.listen();
            assert(cannon.seating.seatOf(raid.hero().guid) == 0);
            const hullHealth = hull.values.health;
            const aim = hull.movement.transportOffset;
            ByteWriter castRequest;
            castRequest.put(cannon.guid);
            castRequest.put!ubyte(1);
            castRequest.put(horde ? 70_172u : 69_399u);
            castRequest.put!ubyte(0);
            castRequest.put!TargetMask(TargetFlags.destLocation);
            castRequest.putPackedGuid(enemy.guid);
            castRequest.put(aim.x);
            castRequest.put(aim.y);
            castRequest.put(aim.z);
            client.write(Opcode.CMSG_PET_CAST_SPELL, castRequest.data);
            raid.listen();
            assert(hull.values.health < hullHealth, "the shot at the enemy ship's local coordinates missed the hull");
            assert(raid.runUntil(() => boarder.auras.find(71_188) !is null, 25.seconds), "the boarders learn nothing");
            raid.kill(hull);
            raid.run(200.msecs);
            assert(raid.ask(gunship) == EncounterState.done, "destroying the enemy ship did not finish the encounter");
            assert(raid.earned(4536), "nobody left the ship: I'm on a Boat");
            raid.run(5.seconds);
            client.write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(raid.hero().guid, 0, 0));
            assert(raid.runUntil(() => raid.ask(arrived) == 1, 45.seconds), "the friendly ship did not reach the Rise");
            const armory = horde ? 202_178u : 201_873u;
            assert(raid.objects(armory).length == 1, "the winning faction's armory is missing");
            raid.reload();
            assert(raid.ask(gunship) == EncounterState.done, "the raid reload lost the victory");
            assert(raid.completedEncounters() & (1u << 2), "the saved victory did not credit Gunship");
            assert(raid.objects(armory).length == 1, "the raid reload lost or duplicated the armory");

            enum uint deathbringer = 37_813, beast = 38_508, cache = 202_239;
            auto rise = Position(-554, 2211, 539.37f, 0);
            raid.placeHero(0, rise);
            const envoyEntry = horde ? 37_187u : 37_200u;
            raid.clear(rise, 110, [envoyEntry, deathbringer]);
            auto envoy = raid.the(envoyEntry);
            auto boss = raid.the(deathbringer);
            assert(!raid.objects(cache).length, "Deathbringer's cache spawned before the fight");
            client.write(Opcode.CMSG_GOSSIP_HELLO, ClientNpcGuid(envoy.guid));
            raid.listen();
            assert(client.session.character.npcs.scriptGossipActions == [cast(uint)tag!"icecrown.saurfang_start"],
                "the commander at the Rise did not offer to confront Saurfang");
            client.write(Opcode.CMSG_GOSSIP_SELECT_OPTION, ClientGossipSelectOption(guid: envoy.guid, option: 0));
            raid.listen();
            assert(raid.ask(tag!"icecrown.saurfang") == EncounterState.special);
            raid.placeHero(0, Position(-514, 2211, 539.37f, 0)); // (in earshot of where the Deathbringer stops)
            raid.run((horde ? 81 : 44).seconds);
            assert(raid.said(horde ? 37_644 : 37_471), raid.seen());
            auto combat = boss.position;
            combat.x -= 4;
            raid.placeHero(0, combat);
            raid.castTriggered(0, 42_833, boss.guid);
            assert(raid.runUntil(() => raid.all(beast).length == 2, 35.seconds), "the two Blood Beasts did not spawn");
            assert(raid.cast_(72_410, boss.guid) && raid.cast_(72_380, boss.guid),
                "Saurfang did not cast Rune of Blood and Blood Nova");
            raid.kill(boss);
            raid.run(200.msecs);
            assert(raid.ask(tag!"icecrown.saurfang") == EncounterState.done && raid.doorOpen(201_825));
            assert(raid.earned(4537), "I've Gone and Made a Mess is not earned");
            assert(raid.objects(cache).length == 1 && !raid.all(beast).length, "Saurfang's loot or cleanup failed");
        }
    }

    /// A 25-player copy equips four cannons and returns the dead to the rampart when the raid wipes.
    unittest
    {
        if (!haveRealData())
            return;

        import std.typecons : No;
        import dmangos.protocol.npc : ClientGossipSelectOption, ClientNpcGuid;
        import dmangos.protocol.teleport : ClientTeleportAck;
        import dmangos.world.session.opcodes : Opcode;
        import dmangos.world.tests.realscriptkit_raids : realData;

        enum uint icecrown = 631, lady = 36_855, muradin = 36_948, cannon = 36_838;
        enum gunship = tag!"icecrown.gunship";
        auto at = spawnOf(icecrown, lady);
        auto raid = new Scene(icecrown, at, [classWarrior], 80, raidDifficulty: 3);
        raid.clear(at, 100, [lady]);
        raid.kill(raid.the(lady));
        raid.run(200.msecs);
        assert(raid.all(cannon).length == 4, "a 25-player ship has the wrong number of cannons");
        auto captain = raid.the(muradin);
        auto client = &raid.heroes[0];
        auto director = raid.w.context.instanceScript(raid.instance);
        const deck = captain.movement.transportOffset;
        assert(director.hostLandOnDeck(EntityRef(captain.movement.transportGuid), EntityRef(raid.hero().guid),
            Location(deck.x - 2, deck.y, deck.z)) == ActionResult.ok);
        client.write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(raid.hero().guid, 0, 0));
        client.write(Opcode.CMSG_GOSSIP_HELLO, ClientNpcGuid(captain.guid));
        client.write(Opcode.CMSG_GOSSIP_SELECT_OPTION, ClientGossipSelectOption(guid: captain.guid, option: 0));
        assert(raid.runUntil(() => raid.find(36_968) !is null, 90.seconds), "the opposing crew never got into range");
        client.session.character.death.playerDied(No.byCreature);
        assert(raid.runUntil(() => raid.ask(gunship) == EncounterState.failed, 2.seconds),
            "the wiped raid did not fail");
        assert(raid.hero().position.distanceSq(realData.spellTargets[70_446].at) < 1,
            "the player's corpse is still above the rampart");
        client.write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(raid.hero().guid, 0, 0));
        assert(raid.runUntil(() => raid.ask(gunship) == EncounterState.notStarted, 6.seconds),
            "the encounter cannot be retried after a wipe");
        assert(raid.map.everywhere.length == 1 && raid.all(cannon).length == 4);
    }
}
