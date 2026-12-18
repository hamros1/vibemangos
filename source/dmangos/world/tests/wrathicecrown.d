/// Icecrown Citadel encounters on the installed 3.3.5a client data and imported world.
module dmangos.world.tests.wrathicecrown;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : EncounterState, Reaction, msecs, seconds, tag;
    import dmangos.world.combat.relations : canAttack;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classWarrior, realData, spawnOf;
    import dmangos.world.tests.realspelltests : haveRealData;
    import std.algorithm.comparison : min;
    import std.conv : text;

    private enum uint citadel = 631, marrowgar = 36_612, coldflame = 36_672, boneStorm = 69_076, impaled = 69_065;
    private enum uint entrance = 201_857, passageWest = 201_910, passageEast = 201_911;

    /// All four raid modes use the corresponding DBC spell and apply the correct number of Bone Spikes.
    unittest
    {
        if (!haveRealData())
            return;

        static immutable uint[4] spikeSpells = [69_057, 70_826, 72_088, 72_089];
        static immutable ubyte[6] raidClasses = [classWarrior, classWarrior, classWarrior,
            classWarrior, classWarrior, classWarrior];
        foreach (ubyte mode; 0 .. 4)
        {
            auto at = spawnOf(citadel, marrowgar);
            assert(at.x != 0, "Icecrown Citadel has no Lord Marrowgar");
            auto approach = at;
            approach.x += 50;
            auto raid = new Scene(citadel, approach, raidClasses[], 80, raidDifficulty: mode);
            assert(raid.ask(tag!"icecrown.mode") == mode);
            raid.run(400.msecs);
            auto boss = raid.the(marrowgar);
            raid.clear(boss.position, 95, [marrowgar]);
            assert(raid.doorOpen(entrance), "Marrowgar's room is closed before combat");
            assert(!raid.doorOpen(passageWest) && !raid.doorOpen(passageEast),
                "An icewall opens before Marrowgar dies");
            auto tank = at;
            tank.x += 3;
            raid.placeHero(0, tank);
            raid.engage(boss);
            foreach (i; 1 .. raid.heroes.length)
            {
                auto where = at;
                where.x += 13 + i;
                where.y -= 3 * i;
                raid.placeHero(i, where);
            }
            assert(raid.ask(tag!"icecrown.marrowgar") == EncounterState.inProgress);
            assert(!raid.doorOpen(entrance), "Marrowgar's room is open during combat");
            assert(raid.runUntil(() => raid.find(coldflame) !is null && raid.cast_(69_147), 8.seconds), raid.seen());
            const slice = mode & 1 ? 70_814 : 69_055;
            assert(raid.runUntil(() => raid.cast_(slice, boss.guid), 9.seconds), raid.seen());
            assert(raid.runUntil(() => raid.castCount(spikeSpells[mode], boss.guid) != 0, 10.seconds), raid.seen());
            assert(raid.runUntil(() => impaledPlayers(raid) == (mode & 1 ? 3 : 1), 3.seconds), raid.seen());
            assert(raid.hero().auras.find(impaled) is null, "Bone Spike targeted the tank");
            foreach (entry; [36_619u, 38_712u, 38_711u])
                foreach (spike; raid.all(entry))
                {
                    assert(canAttack(raid.heroUnit.relating, spike.ai.relatingOf, raid.w.context.clientData),
                        "Bone Spike is friendly to the raid");
                    assert(spike.seating.passengers[0], "Bone Spike did not seat its impaled player");
                    raid.kill(spike);
                }
            assert(raid.runUntil(() => !impaledPlayers(raid), 2.seconds), "a destroyed spike still holds its player");

            if (mode == 3)
            {
                assert(raid.runUntil(() => raid.cast_(boneStorm, boss.guid), 40.seconds), raid.seen());
                auto corner = spawnOf(citadel, marrowgar);
                corner.x += 30;
                raid.placeHero(4, corner);
                raid.placeHero(5, corner);
                foreach (i; 0 .. 4)
                    raid.placeHero(i, boss.position);
                // (Bone Spike's cast, which moving breaks, stops him till the storm's next step, 10 s on)
                assert(raid.runUntil(() => min(Scene.distance(boss.position, raid.hero(4).position),
                    Scene.distance(boss.position, raid.hero(5).position)) < 5, 24.seconds),
                    text("Marrowgar's storm did not go for one of the two farthest: he is at ", boss.position,
                        ", they at ", raid.hero(4).position, " and ", raid.hero(5).position, ". ", raid.seen()));
            }
            raid.kill(boss);
            raid.run(800.msecs);
            assert(raid.ask(tag!"icecrown.marrowgar") == EncounterState.done);
            if (mode != 3) // (nobody breaks the spikes of the long fight)
                assert(raid.earned(mode & 1 ? 4610 : 4534), "all were freed in time, and Boned is not earned");
            assert(raid.doorOpen(entrance) && raid.doorOpen(passageWest) && raid.doorOpen(passageEast));
        }
    }

    /// The barrier consumes damage until its mana runs out, and normal and heroic waves differ.
    unittest
    {
        if (!haveRealData())
            return;

        import std.algorithm.searching : any, canFind, find;
        import dmangos.world.objects.movement : Position;
        import dmangos.world.objects.updatefields : GAMEOBJECT_LEVEL;
        import dmangos.world.spells.ids : AuraType, SpellEffect;

        enum uint lady = 36_855, manaBarrier = 70_842, fanatic = 37_890, adherent = 37_949;
        enum uint oratory = 201_563, lift = 202_220, fireball = 42_833, shade = 38_222;
        static immutable uint[4] frostbolts = [71_420, 72_007, 72_501, 72_502];
        static immutable uint[] upgraded = [38_009, 38_010, 38_135, 38_136, 38_398, 38_397, 38_395, 38_396,
            38_630, 39_000, 38_634, 38_632, 38_631, 39_001, 38_635, 38_633];
        foreach (ubyte mode; 0 .. 4)
        {
            auto at = spawnOf(citadel, lady);
            auto approach = at;
            approach.x += 47;
            auto raid = new Scene(citadel, approach, [classMage, classWarrior, classWarrior, classWarrior], 80,
                raidDifficulty: mode);
            raid.run(400.msecs);
            auto duchess = raid.the(lady);
            assert(raid.objects(lift).length == 1, "Deathwhisper's elevator is missing");
            assert(raid.objects(lift)[0].values.get!GAMEOBJECT_LEVEL != 0, "the elevator starts before the boss dies");
            raid.clear(duchess.position, 100, [lady]);
            auto first = spawnOf(citadel, marrowgar);
            first.x += 7;
            raid.moveHeroes(first);
            auto guard = raid.the(marrowgar);
            raid.kill(guard);
            assert(raid.ask(tag!"icecrown.marrowgar") == EncounterState.done);
            raid.moveHeroes(approach);
            assert(raid.doorOpen(oratory));
            at.x += 10;
            raid.moveHeroes(at);
            raid.engage(duchess);
            assert(raid.ask(tag!"icecrown.deathwhisper") == EncounterState.inProgress);
            assert(!raid.doorOpen(oratory));
            assert(duchess.auras.find(manaBarrier) !is null && duchess.values.power(0) > 0);
            assert(!duchess.fighter.immune.toEffect(SpellEffect.attackMe, 0, AuraType.modTaunt));

            const full = duchess.values.health, initialMana = duchess.values.power(0);
            foreach (_; 0 .. 10)
            {
                raid.castTriggered(0, fireball, duchess.guid);
                raid.run(1.seconds);
                if (duchess.values.power(0) < initialMana)
                    break;
            }
            assert(duchess.values.health == full && duchess.values.power(0) < initialMana,
                "Damage failed to consume mana with the barrier active");
            const waveSize = (mode & 1) ? 7 : 3;
            assert(raid.runUntil(() => raid.all(fanatic).length + raid.all(adherent).length == waveSize,
                7.seconds), raid.seen());
            assert(raid.runUntil(() => raid.all(fanatic).any!(c => upgraded.canFind(c.template_.entry))
                || raid.all(adherent).any!(c => upgraded.canFind(c.template_.entry)), 24.seconds), raid.seen());

            duchess.values.setPower(0, 1);
            foreach (_; 0 .. 10)
            {
                raid.castTriggered(0, fireball, duchess.guid);
                raid.run(1.seconds);
                if (duchess.auras.find(manaBarrier) is null)
                    break;
            }
            assert(duchess.auras.find(manaBarrier) is null && duchess.values.health < full,
                "Breaking the barrier discarded overflow damage");
            assert(duchess.fighter.immune.toEffect(SpellEffect.attackMe, 0, AuraType.modTaunt) == ((mode & 2) != 0));
            assert(raid.runUntil(() => raid.find(shade) !is null, 16.seconds), raid.seen());
            assert(raid.runUntil(() => raid.castCount(frostbolts[mode], duchess.guid) != 0, 6.seconds), raid.seen());
            assert(raid.cast_(71_289, duchess.guid) == (mode != 0),
                "Dominate Mind was cast in the wrong raid mode");
            raid.kill(duchess);
            raid.run(800.msecs);
            assert(raid.ask(tag!"icecrown.deathwhisper") == EncounterState.done && raid.doorOpen(oratory));
            assert(!raid.all(fanatic).length && !raid.all(adherent).length && !raid.all(shade).length);
            auto elevator = raid.objects(lift)[0];
            assert(elevator.values.get!GAMEOBJECT_LEVEL == 0, "Deathwhisper's elevator stays paused");
            const height = elevator.position.z;
            assert(raid.runUntil(() => elevator.position.z != height, 5.seconds), "the elevator does not move");
            raid.reload();
            assert(raid.objects(lift)[0].values.get!GAMEOBJECT_LEVEL == 0, "a saved copy locked the elevator again");
            if (mode == 0)
            {
                import std.algorithm.iteration : map;
                import dmangos.world.session.opcodes : Opcode;
                import dmangos.world.session.packets : ClientGossipSelectOption, ClientTeleportAck;
                import std.format : format;

                enum uint oratoryPad = 202_245, rampartTeleport = 70_857;
                const pads = realData.gameObjectSpawns.find!(s => s.map == citadel && s.entry == oratoryPad);
                assert(pads.length, "the Oratory transporter is missing from the world");
                const ref placement = pads[0];
                raid.placeHero(0, Position(placement.x, placement.y, placement.z));
                auto pad = raid.objects(oratoryPad)[0];
                raid.clear(pad.position, 100, []);
                auto client = &raid.heroes[0];
                client.session.character.melee.enterCombatFor(5.seconds);
                raid.use(pad);
                const pickRampart = ClientGossipSelectOption(guid: pad.guid, menuId: 0, option: 1);
                client.write(Opcode.CMSG_GOSSIP_SELECT_OPTION, pickRampart);
                raid.listen();
                assert(!raid.cast_(rampartTeleport, raid.hero().guid), "the transporter works during combat");
                client.session.character.melee.leaveCombatNow();
                raid.use(pad);
                assert(client.session.character.npcs.scriptGossipActions == [70_781u, rampartTeleport],
                    "the Oratory transporter offers the wrong destinations");
                client.write(Opcode.CMSG_GOSSIP_SELECT_OPTION, pickRampart);
                const travelPackets = client.read();
                raid.note(travelPackets);
                assert(travelPackets.any!(p => p.opcode == Opcode.SMSG_GOSSIP_COMPLETE),
                    "the transporter ignored its gossip selection");
                assert(raid.cast_(rampartTeleport, raid.hero().guid),
                    format!"the teleport failed (combat %s, packets %s)"(
                        raid.hero().inCombat, travelPackets.map!(p => format!"%s:%s"(p.opcode, p.body_))));
                client.write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(raid.hero().guid, 0, 0));
                raid.listen();
                const destination = realData.spellTargets[rampartTeleport];
                assert(client.session.character.instanceId == raid.instance,
                    "a transporter sent the player to another copy");
                assert(raid.hero().position.distanceSq(destination.at) < 1,
                    "the Rampart teleport left the player at the pad");
            }
        }
    }

    /// Vehicle packets enter the real gunship cannon and fire its spells using the cannon's own energy.
    unittest
    {
        if (!haveRealData())
            return;

        import std.typecons : Yes;
        import dmangos.bytes : ByteWriter;
        import dmangos.world.tests.realscriptkit_raids : Race;
        import dmangos.world.session.opcodes : Opcode;
        import dmangos.world.session.packets : ClientGuid;
        import dmangos.world.spells.casting : SpellTargets, TargetFlags;

        foreach (horde; [false, true])
        {
            const uint cannonEntry = horde ? 36_839 : 36_838;
            const uint cannonBlast = horde ? 70_172 : 69_399;
            const uint incineratingBlast = horde ? 69_401 : 70_174;
            enum uint overheat = 69_487;
            auto at = spawnOf(citadel, marrowgar);
            at.x += 60;
            auto raid = new Scene(citadel, at, Race(horde ? 2 : 1), classWarrior, 80);
            raid.clear(at, 95, []);
            at.x += 2;
            auto cannon = raid.summon(cannonEntry, at);
            auto across = at;
            across.x += 20;
            auto hull = raid.summon(horde ? 37_540 : 37_215, across);
            raid.run(400.msecs);
            hull.ai.hostSetFaction(14);
            hull.ai.hostReactState(Reaction.passive);
            hull.ai.hostUnitFlags(0x2, false); // The director normally makes the hull attackable at the broadside.
            auto client = &raid.heroes[0];
            client.write(Opcode.CMSG_SPELLCLICK, ClientGuid(cannon.guid));
            raid.listen();
            assert(cannon.seating.seatOf(raid.hero().guid) == 0, "the cannon cannot be boarded");
            assert(cannon.values.power(3) == 0, "the cannon starts hot");

            void fire(uint spell, ubyte serial)
            {
                SpellTargets aim;
                aim.mask = TargetFlags.destLocation;
                aim.dest = [across.x, across.y, across.z];
                ByteWriter request;
                request.put(cannon.guid);
                request.put(serial);
                request.put(spell);
                request.put!ubyte(0);
                aim.write(request);
                client.write(Opcode.CMSG_PET_CAST_SPELL, request.data);
                raid.listen();
            }

            fire(incineratingBlast, 1);
            assert(!raid.cast_(incineratingBlast, cannon.guid), "the cannon fired without enough heat");
            fire(cannonBlast, 2);
            assert(raid.cast_(cannonBlast, cannon.guid) && cannon.values.power(3) > 0, raid.seen());
            raid.run(2.seconds);
            cannon.values.setPower(3, 35);
            const hullHealth = hull.values.health;
            fire(incineratingBlast, 3);
            assert(raid.cast_(incineratingBlast, cannon.guid) && cannon.values.power(3) == 0, raid.seen());
            raid.run(2.seconds);
            assert(hull.values.health < hullHealth, "the powered blast did not hit the opposing hull");
            cannon.values.setPower(3, 99);
            fire(cannonBlast, 4);
            assert(cannon.auras.find(overheat) !is null && cannon.values.power(3) == 100);
            assert(raid.runUntil(() => cannon.auras.find(overheat) is null && cannon.values.power(3) == 0,
                4.seconds), "the overheated cannon did not vent");

            auto mage = raid.summon(37_116, at);
            mage.ai.castFor(69_705, mage.guid, Yes.triggered);
            raid.run(400.msecs);
            assert(cannon.auras.find(69_705) !is null && cannon.seating.seatOf(raid.hero().guid) == -1,
                "Below Zero did not freeze the cannon and eject its gunner");
            client.write(Opcode.CMSG_SPELLCLICK, ClientGuid(cannon.guid));
            raid.listen();
            assert(cannon.seating.seatOf(raid.hero().guid) == -1, "a frozen cannon can still be boarded");
        }
    }

    private uint impaledPlayers(Scene raid)
    {
        uint count;
        foreach (i; 0 .. raid.heroes.length)
            if (raid.hero(i).auras.find(impaled) !is null)
                ++count;
        return count;
    }
}
