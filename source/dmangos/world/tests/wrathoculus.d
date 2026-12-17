/// The two Oculus difficulties including the drake controls, Urom's platforms and the reward cache.
module dmangos.world.tests.wrathoculus;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.protocol.pet : ClientPetCastSpell;
    import dmangos.protocol.spell : ClientCastSpell;
    import dmangos.scripting : msecs, seconds;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classPaladin, classPriest, classWarrior, spawnOf;
    import dmangos.world.vehicles.vehicle : carryPassengers;
    import std.math : cos, sin;

    private enum uint oculus = 578, drakos = 27_654, varos = 27_447, urom = 27_655, eregos = 27_656;
    private enum uint rubyKeeper = 27_658, rubyEssence = 37_860, rubyDrake = 27_756;
    private enum uint construct = 27_641, cage = 193_995, planarAnomaly = 30_879;
    private immutable Position[10] barriers = [
        Position(1076.91, 994.30, 432.96), Position(1071.59, 1103.80, 432.96),
        Position(1129.71, 993.23, 432.96), Position(1004.94, 1202.98, 439.52),
        Position(1025.53, 1210.88, 439.52), Position(1023.65, 1190.88, 439.52),
        Position(1124.40, 1109.75, 432.96), Position(1041.18, 877.58, 439.52),
        Position(1023.17, 893.27, 439.52), Position(1045.16, 899.43, 439.52),
    ];
    private immutable Position cacheRoom = Position(1015.06, 1051.09, 605.62);
    private immutable Position spellFocus = Position(1103.69, 1048.76, 512.28);
    private enum uint[3][3] animals = [[27_645, 27_642, 27_644], [27_650, 27_651, 27_653],
        [27_649, 27_648, 27_647]];

    unittest
    {
        if (!haveRealData())
            return;
        visitOculus(0);
        visitOculus(1);
    }

    private void visitOculus(ubyte difficulty)
    {
        auto party = new Scene(oculus, spawnOf(oculus, drakos), [classWarrior, classPaladin, classPriest],
            80, dungeonDifficulty: difficulty);
        auto keeperAt = spawnOf(oculus, rubyKeeper);
        party.moveHeroes(keeperAt);
        party.run(400.msecs);
        assert(party.objects(cage).length > 0);
        auto waiting = visit(party, varos);
        assert(!party.map.questSpawnVisible(party.hero(0), waiting.guid), "Varos was visible before Drakos died");

        auto interrogator = visit(party, drakos);
        party.engage(interrogator);
        assert(party.runUntil(() => party.find(28_166) && party.cast_(50_774, interrogator.guid), 18.seconds),
            party.seen());
        party.kill(interrogator);
        waitMask(party, 1);
        party.moveHeroes(keeperAt);
        party.run(400.msecs);
        assert(!party.objects(cage).length, "the cell doors stayed in place after Drakos died");
        party.gossip(party.the(rubyKeeper), [0]);
        party.useCarriedItem(rubyEssence, SpellTargets(TargetFlags.self), 49_462);
        auto rider = party.heroes[0].session.character;
        assert(party.runUntil(() => rider.pets.charmed !is null, 5.seconds), party.seen());
        auto mount = rider.pets.charmed;
        assert(mount.spawn.entry == rubyDrake && rider.state.movement.transportGuid == mount.guid);
        mount.movement.position = barriers[0];
        mount.movement.position.x += 8;
        mount.movement.position.orientation = 3.14f;
        party.map.objectRelocated(mount);
        carryPassengers(mount);
        party.run(400.msecs);
        auto constructs = party.all(construct);
        assert(constructs.length, "no Construct at the drake's landing");
        auto target = constructs[0];
        foreach (candidate; constructs)
            if (Scene.distance(candidate.position, mount.position) < Scene.distance(target.position, mount.position))
                target = candidate;
        const request = ClientPetCastSpell(mount.guid, 1, 50_232, 0,
            SpellTargets(TargetFlags.unit, target.guid)).encode();
        party.heroes[0].write(request.opcode, request.body_);
        assert(party.runUntil(() => party.cast_(50_232, mount.guid), 4.seconds), party.seen());
        party.heroes[0].write(Opcode.CMSG_REQUEST_VEHICLE_EXIT, null);
        assert(party.runUntil(() => rider.pets.charmed is null, 3.seconds));

        auto warden = visit(party, varos);
        assert(party.map.questSpawnVisible(party.hero(0), warden.guid), "Drakos's death did not reveal Varos");
        assert(warden.auras.find(53_813) && (warden.values.unitFlags & UnitFlags.immuneToPlayer));
        uint killed;
        foreach (at; barriers)
        {
            party.moveHeroes(at);
            party.run(400.msecs);
            foreach (actor; party.all(construct))
                if (Scene.distance(actor.position, at) < 11)
                {
                    party.kill(actor);
                    ++killed;
                }
        }
        assert(killed == barriers.length, "not all ten native Constructs were removed");
        warden = visit(party, varos);
        assert(!warden.auras.find(53_813) && !(warden.values.unitFlags & UnitFlags.immuneToPlayer));
        auto quadrant = warden.position;
        const facing = quadrant.orientation + 1.5707963f;
        quadrant.x += 15 * cos(facing);
        quadrant.y += 15 * sin(facing);
        party.engage(warden);
        assert(warden.ai.inCombat, "Varos stayed out of combat after his shield fell");
        party.moveHeroes(quadrant);
        const healthBefore = party.hero(0).values.health;
        party.godlike = false;
        assert(party.runUntil(() => party.hero(0).values.health < healthBefore, 40.seconds), // (one may be resisted)
            "Varos's charged sector did no damage. " ~ party.seen());
        party.godlike = true;
        assert(party.runUntil(() => party.find(28_236) !is null, 20.seconds), "Varos called no Azure Ring Captain");
        assert(party.runUntil(() => party.find(28_239) !is null, 15.seconds), "the captain sent no arcane beam");
        assert(party.runUntil(() => party.castBy(28_239, 51_021), 8.seconds), "the arcane beam does nothing");
        party.kill(warden);
        waitMask(party, 3);

        auto mage = visit(party, urom);
        party.engage(mage);
        foreach (members; animals)
        {
            assert(party.runUntil(() => party.find(members[0]) && party.find(members[1])
                && party.find(members[2]), 5.seconds), party.seen());
            assert(mage.values.unitFlags & UnitFlags.immuneToPlayer);
            foreach (entry; members)
                party.kill(party.the(entry));
            party.moveHeroes(mage.position);
        }
        assert(party.runUntil(() => !(mage.values.unitFlags & UnitFlags.immuneToPlayer), 5.seconds));
        party.clear(mage.position, 130, [urom]);
        assert(party.runUntil(() => Scene.distance(mage.position, spellFocus) < 3, 25.seconds), party.seen());
        party.moveHeroes(spellFocus);
        party.heroUnit(0).auraRemovedBy(51_121);
        const healthBeforeBlast = party.hero(0).values.health;
        party.godlike = false;
        foreach (ref member; party.heroes)
            member.session.character.gmSession.godModeCheat = false;
        assert(party.runUntil(() => party.hero(0).values.health < healthBeforeBlast, 4.seconds),
            "Urom's arcane blast did no damage at its focus. " ~ party.seen());
        party.godlike = true;
        party.kill(mage);
        waitMask(party, 7);

        party.moveHeroes(cacheRoom);
        party.run(400.msecs);
        const reward = difficulty ? 193_603 : 191_349;
        assert(!party.objects(reward).length);
        auto guardian = visit(party, eregos);
        assert(party.map.questSpawnVisible(party.hero(0), guardian.guid), "Urom's death did not reveal Eregos");
        party.engage(guardian);
        assert(party.runUntil(() => party.cast_(50_804, guardian.guid), 9.seconds), party.seen());
        assert(party.runUntil(() => party.all(28_276).length >= 4, 21.seconds), "Eregos brought no Ley-Whelps");
        foreach (whelp; party.all(28_276))
            party.kill(whelp);
        if (difficulty)
            foreach (health; [58u, 18u])
            {
                party.hurtTo(guardian, health);
                assert(party.runUntil(() => party.find(planarAnomaly) && guardian.auras.find(51_162),
                    5.seconds), party.seen());
                assert(party.runUntil(() => !guardian.auras.find(51_162), 21.seconds), party.seen());
            }
        party.kill(guardian);
        waitMask(party, 15);
        party.moveHeroes(cacheRoom);
        assert(party.runUntil(() => party.objects(reward).length == 1, 4.seconds), "the reward cache never appeared");
        auto chest = party.objects(reward)[0];
        party.placeHero(0, chest.position);
        const open = ClientCastSpell(1, 6247, 0,
            SpellTargets(mask: TargetFlags.gameObject, gameObject: chest.guid)).encode();
        party.heroes[0].write(open.opcode, open.body_);
        assert(party.runUntil(() => chest.loot !is null && chest.loot.items.length != 0, 5.seconds),
            "Eregos's reward cache did not open");
        party.reload();
        assert(party.completedEncounters() == 15 && party.objects(reward).length == 1, party.savedData());
    }

    private Creature visit(Scene party, uint entry)
    {
        party.moveHeroes(spawnOf(oculus, entry));
        party.run(400.msecs);
        return party.the(entry);
    }

    private void waitMask(Scene party, uint mask)
    {
        assert(party.runUntil(() => party.completedEncounters() == mask, 4.seconds), party.savedData());
    }
}
