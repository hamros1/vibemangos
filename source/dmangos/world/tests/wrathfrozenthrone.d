/// The Frozen Throne's raid transitions, transport, combat mechanics, and last scene on real 3.3.5a data.
module dmangos.world.tests.wrathfrozenthrone;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.protocol.cinema : ServerTriggerMovie;
    import dmangos.protocol.npc : ClientGossipSelectOption, ClientNpcGuid;
    import dmangos.protocol.teleport : ClientTeleportAck;
    import dmangos.scripting : EncounterState, UnitFlag, msecs, seconds, tag;
    import dmangos.world.objects.buildings : BuildingState;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.protocol.death : ClientResurrectResponse;
    import dmangos.world.tests.realscriptkit_raids : Scene, classPaladin, classWarrior, spawnOf;
    import dmangos.world.tests.realspelltests : haveRealData;

    private enum uint citadel = 631, lichKing = 36_597, tirion = 38_995, terenas = 38_579;
    private enum uint rim = 202_078, defile = 38_757, valkyr = 36_609, warden = 36_824, spiritBomb = 39_189;
    private enum uint shadowTrap = 39_137, plagueSiphon = 74_074, ghoul = 37_695, horror = 37_698;
    private enum uint wholeThrone = tag!"icecrown.throne_open", throneState = tag!"icecrown.lich_king";

    unittest
    {
        if (!haveRealData())
            return;

        foreach (mode; [cast(ubyte) 0, cast(ubyte) 3])
        {
            auto raid = new Scene(citadel, spawnOf(citadel, 37_813), [classWarrior, classPaladin, classWarrior,
                classPaladin, classWarrior, classPaladin], 80, raidDifficulty: mode);
            raid.enterTrigger(5718);
            assert(!raid.ask(wholeThrone) && raid.hero().position.z < 400, "the way through the sigils was open early");
            defeatWardens(raid, mode);
            raid.moveHeroes(Position(4357, 2760, 356.14f));
            raid.forget();
            assert(raid.runUntil(() => raid.cast_(72_585), 8.seconds), "no souls rose about the open spire");
            enterThrone(raid);
            firstPhase(raid, mode);
            secondPhase(raid, mode);
            thirdPhase(raid, mode);
            finishFight(raid);
        }
    }

    private void defeatWardens(Scene raid, ubyte mode)
    {
        import dmangos.world.tests.wrathfrostwing : runGauntlet, rescueDragon, killFrostwyrms;

        foreach (entry; [37_813, 36_678, 37_955])
        {
            auto at = spawnOf(citadel, entry);
            raid.moveHeroes(at);
            raid.run(300.msecs);
            raid.clear(at, 50, [entry]);
            raid.kill(raid.the(entry));
        }
        raid.moveHeroes(spawnOf(citadel, 37_129));
        raid.run(300.msecs);
        runGauntlet(raid);
        rescueDragon(raid, mode);
        killFrostwyrms(raid);
        raid.kill(raid.the(36_853));
        assert(raid.ask(wholeThrone), "the three wing clears left the Frozen Throne locked");
    }

    private void enterThrone(Scene raid)
    {
        raid.enterTrigger(5718);
        const ack = ClientTeleportAck(raid.hero().guid, 0, 0);
        raid.heroes[0].write(cast(ushort) ClientTeleportAck.opcode, ack);
        assert(raid.runUntil(() => raid.hero().position.z > 800 && raid.find(tirion) !is null, 3.seconds), raid.seen());
        raid.moveHeroes(Position(500, -2109, 840.94f));
        auto ally = raid.the(tirion);
        raid.placeHero(0, ally.position);
        raid.heroes[0].write(Opcode.CMSG_GOSSIP_HELLO, ClientNpcGuid(ally.guid));
        raid.heroes[0].write(Opcode.CMSG_GOSSIP_SELECT_OPTION, ClientGossipSelectOption(ally.guid, 0, 0));
        assert(raid.runUntil(() => raid.ask(throneState) == EncounterState.inProgress, 60.seconds), raid.seen());
        raid.moveHeroes(Position(500, -2109, 840.94f));
        raid.engage(raid.the(lichKing));
    }

    private void firstPhase(Scene raid, ubyte mode)
    {
        import dmangos.world.creatures.creature : Creature;

        const plague = mode ? 73_914 : 70_337;
        const jump = mode ? 73_787 : 70_338;
        auto boss = raid.the(lichKing);
        assert(raid.runUntil(() => raid.find(ghoul) && raid.find(horror) && whoHas(raid, plague) < raid.heroes.length,
            35.seconds), raid.seen());
        const plagued = whoHas(raid, plague);
        auto add = raid.the(horror);
        auto away = add.position;
        away.x -= 19;
        raid.moveHeroes(away);
        raid.placeHero(plagued, add.position);
        raid.castTriggered(1, 4_987, raid.hero(plagued).guid);
        assert(raid.runUntil(() => boss.auras.find(plagueSiphon) !is null, 6.seconds), raid.seen());
        Creature host;
        foreach (entry; [horror, ghoul])
            foreach (candidate; raid.all(entry))
                if (candidate.auras.find(jump))
                    host = candidate;
        assert(host !is null, "the cleansed plague did not jump from the player to a nearby add");
        const stacks = boss.auras.find(plagueSiphon).stacks;
        raid.moveHeroes(host.position);
        raid.kill(host);
        assert(boss.auras.find(plagueSiphon).stacks > stacks, "the plague did not jump again when the add died");
        if (mode)
            assert(raid.find(shadowTrap) || raid.cast_(73_529), "heroic Shadow Trap never appeared");
        raid.hurtTo(boss, 69);
        assert(raid.runUntil(() => raid.cast_(mode ? 74_272 : 68_981, boss.guid), 5.seconds), raid.seen());
        awaitQuake(raid, 1);
        assert(boss.auras.find(mode ? 74_272 : 68_981) is null, "Remorseless Winter continued after Quake");
    }

    private void secondPhase(Scene raid, ubyte mode)
    {
        auto boss = raid.the(lichKing);
        assert(raid.runUntil(() => raid.find(valkyr) !is null, 15.seconds), raid.seen());
        auto carrier = raid.the(valkyr);
        assert(raid.runUntil(() => carriedBy(raid, carrier.guid) < raid.heroes.length, 12.seconds), raid.seen());
        const carried = carriedBy(raid, carrier.guid);
        if (mode)
            raid.hurtTo(carrier, 49);
        else
            raid.kill(carrier);
        assert(raid.runUntil(() => raid.hero(carried).movement.transportGuid != carrier.guid, 4.seconds), raid.seen());
        assert(raid.runUntil(() => raid.find(defile) !is null, 20.seconds), raid.seen());
        auto pool = raid.the(defile);
        raid.placeHero(0, pool.position);
        const visual = mode ? 74_164 : 72_756;
        assert(raid.runUntil(() => pool.auras.find(visual) && pool.auras.find(visual).stacks > 1, 3.seconds), raid.seen());
        raid.hurtTo(boss, 39);
        assert(raid.runUntil(() => raid.cast_(mode ? 74_275 : 72_259, boss.guid), 5.seconds), raid.seen());
        awaitQuake(raid, 2);
    }

    private void thirdPhase(Scene raid, ubyte mode)
    {
        auto boss = raid.the(lichKing);
        assert(raid.runUntil(() => insideFrostmourne(raid) > 0, 40.seconds), raid.seen());
        acknowledgeNearTeleports(raid);
        if (mode)
        {
            assert(raid.runUntil(() => insideFrostmourne(raid) == raid.heroes.length, 2.seconds),
                "heroic Harvest Souls left part of the raid outside");
            acknowledgeNearTeleports(raid);
            assert(raid.runUntil(() => raid.find(spiritBomb) !is null, 7.seconds), raid.seen());
        }
        else
        {
            assert(insideFrostmourne(raid) == 1);
            auto guard = raid.the(warden);
            foreach (i; 0 .. raid.heroes.length)
                if (raid.hero(i).position.z > 1000)
                    raid.kill(guard, i);
            assert(!guard.alive, "the prisoner could not kill the Spirit Warden");
        }
        assert(raid.runUntil(() => insideFrostmourne(raid) == 0, 45.seconds), raid.seen());
        acknowledgeNearTeleports(raid);
        assert(raid.ask(throneState) == EncounterState.inProgress && boss.alive);
    }

    private void acknowledgeNearTeleports(Scene raid)
    {
        foreach (i, ref hero; raid.heroes)
        {
            const ack = ClientTeleportAck(raid.hero(i).guid, 0, 0);
            hero.write(cast(ushort) ClientTeleportAck.opcode, ack);
        }
        raid.listen();
    }

    private void finishFight(Scene raid)
    {
        auto actor = raid.the(lichKing);
        raid.moveHeroes(Position(510, -2122, 840.94f));
        raid.hurtTo(actor, 9);
        raid.godlike = false;
        foreach (i; 0 .. raid.heroes.length)
            raid.hero(i).values.setMaxHealth(40_000u);
        raid.fill();
        assert(raid.runUntil(() => !raid.hero().alive, 4.seconds), raid.seen());
        assert(raid.ask(throneState) == EncounterState.inProgress, "the Fury was treated as a wipe");
        assert(raid.runUntil(() => raid.find(terenas) !is null && raid.cast_(72_423), 165.seconds), raid.seen());
        const spirit = raid.the(terenas);
        foreach (i; 0 .. raid.heroes.length)
        {
            raid.heroes[i].write(Opcode.CMSG_RESURRECT_RESPONSE, ClientResurrectResponse(spirit.guid, 1));
            const ack = ClientTeleportAck(raid.hero(i).guid, 0, 0);
            raid.heroes[i].write(cast(ushort) ClientTeleportAck.opcode, ack);
        }
        assert(raid.runUntil(() => raid.hero().alive, 4.seconds), "Terenas did not resurrect the raid");
        raid.run(4.seconds);
        raid.kill(actor);
        assert(raid.ask(throneState) == EncounterState.done);
        assert(actor.loot !is null && actor.tappedBy(raid.hero().guid, 0));
        assert(raid.opcodes.get(cast(ushort) ServerTriggerMovie.opcode, 0) == 1, "the end movie was not sent once");
        raid.reload();
        assert(raid.ask(throneState) == EncounterState.done && !raid.find(lichKing));
    }

    private void awaitQuake(Scene raid, uint number)
    {
        assert(raid.runUntil(() => raid.castCount(72_262) >= number, 64.seconds), raid.seen());
        auto outer = raid.objects(rim);
        assert(outer.length && outer[0].buildingState == BuildingState.destroyed, "Quake left the outer platform intact");
    }

    private size_t whoHas(Scene raid, uint spell)
    {
        foreach (i; 0 .. raid.heroes.length)
            if (raid.hero(i).auras.find(spell))
                return i;
        return raid.heroes.length;
    }

    private size_t carriedBy(Scene raid, ulong vehicle)
    {
        foreach (i; 0 .. raid.heroes.length)
            if (raid.hero(i).movement.transportGuid == vehicle)
                return i;
        return raid.heroes.length;
    }

    private size_t insideFrostmourne(Scene raid)
    {
        size_t count;
        foreach (i; 0 .. raid.heroes.length)
            count += raid.hero(i).position.z > 1000;
        return count;
    }
}
