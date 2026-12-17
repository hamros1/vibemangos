/// The 3.3.5a five-player joust, the Argent round and the Black Knight.
module dmangos.world.tests.wrathtrialofchampion;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import std.conv : to;
    import dmangos.protocol.pet : ClientPetCastSpell;
    import dmangos.protocol.spell : ClientCastSpell;
    import dmangos.scripting : UnitFlag, msecs, seconds, tag;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classPaladin, classPriest, spawnOf;

    private enum uint mapId = 650, herald = 35_004, warhorse = 35_644, blackKnight = 35_451;
    private enum uint standings = tag!"trial_of_the_champion.standings";
    private enum uint currentRound = tag!"trial_of_the_champion.round";
    private enum uint[5] escorts = [33_320, 33_323, 33_322, 33_321, 33_324];
    private enum uint[5] mounts = [35_638, 35_635, 35_640, 35_641, 35_634];
    private enum uint[5] riders = [35_572, 35_569, 35_571, 35_570, 35_617];
    private immutable Position leftCorral = Position(722.36, 660.74, 412.47);
    private immutable Position ring = Position(746.65, 618.05, 411.09);

    unittest
    {
        if (!haveRealData())
            return;
        winTrial(0, 20_261_120);
        winTrial(1, 20_261_130);
    }

    private void winTrial(ubyte difficulty, uint seed)
    {
        auto party = new Scene(mapId, spawnOf(mapId, herald), [classPaladin, classPriest, classMage],
            80, seed, dungeonDifficulty: difficulty);
        speakToHerald(party);
        assert(party.ask(currentRound) == 1);

        party.moveHeroes(leftCorral);
        auto steed = party.the(warhorse);
        party.placeHero(0, steed.position);
        party.heroes[0].write(Opcode.CMSG_SPELLCLICK, ClientGuid(steed.guid));
        assert(party.runUntil(() => party.hero(0).movement.transportGuid == steed.guid, 3.seconds),
            "the arena's warhorse did not board the player");
        assert(party.runUntil(() => findAll(party, escorts).length == 3, 10.seconds), party.savedData());
        assert(steed.petOwner == party.hero(0).guid && steed.petData !is null && steed.petData.knows(66_482),
            "the arena's warhorse did not give its rider the Defend button");
        const self = SpellTargets(mask: TargetFlags.unit, unit: steed.guid);
        const riderCommand = ClientPetCastSpell(steed.guid, 1, 66_482, 0, self).encode();
        party.heroes[0].write(riderCommand.opcode, riderCommand.body_);
        assert(party.runUntil(() => steed.auras.find(66_482) !is null, 2.seconds),
            "the warhorse refused Defend: " ~ steed.ai.castRefusal.to!string ~ "\n" ~ party.seen());
        party.heroes[0].write(Opcode.CMSG_REQUEST_VEHICLE_EXIT, null);
        assert(party.runUntil(() => !party.hero(0).movement.transportGuid, 2.seconds));

        party.moveHeroes(ring);
        foreach (wave; 0 .. 3)
        {
            assert(party.runUntil(() => findAll(party, escorts).length == 3, 8.seconds), party.savedData());
            foreach (foe; findAll(party, escorts))
                party.kill(foe);
        }
        assert(party.runUntil(() => party.ask(currentRound) == 2 && findAll(party, mounts).length == 3,
            10.seconds), party.savedData());
        foreach (mount; findAll(party, mounts))
            party.kill(mount);
        assert(party.runUntil(() => party.ask(currentRound) == 3 && findAll(party, riders).length == 3,
            16.seconds), party.savedData());
        foreach (rider; findAll(party, riders))
        {
            assert(!(rider.values.unitFlags & UnitFlag.immuneToPlayer));
            party.kill(rider);
        }
        assert(party.runUntil(() => party.completedEncounters() == 1 && party.ask(standings) == 1,
            5.seconds), party.savedData());
        claim(party, difficulty ? 195_710 : 195_709);

        speakToHerald(party);
        party.moveHeroes(ring);
        enum uint[3] guards = [35_309, 35_305, 35_307];
        assert(party.runUntil(() => findAll(party, guards).length == 9, 16.seconds), party.savedData());
        foreach (guard; findAll(party, guards))
            party.kill(guard);
        assert(party.runUntil(() => findAll(party, [35_119u, 34_928]).length == 1, 9.seconds), party.savedData());
        auto argent = findAll(party, [35_119u, 34_928])[0];
        party.engage(argent);
        checkArgent(party, argent, difficulty);
        assert(party.runUntil(() => party.completedEncounters() == 3 && party.ask(standings) == 3,
            5.seconds), party.savedData());

        speakToHerald(party);
        party.moveHeroes(ring);
        assert(party.runUntil(() => party.ask(currentRound) == 7 && party.find(blackKnight) !is null,
            40.seconds), party.savedData());
        auto knight = party.the(blackKnight);
        party.stayWith = knight;
        assert(party.runUntil(() => !(knight.values.unitFlags & UnitFlag.immuneToPlayer), 40.seconds), party.seen());
        party.moveHeroes(knight.position);
        party.engage(knight);
        party.fallTo(knight, 2);
        foreach (form; 0 .. 2)
        {
            party.kill(knight);
            assert(party.runUntil(() => knight.alive && party.healthOf(knight) > 90
                && knight.values.displayId == (form == 0 ? 29_806 : 29_807)
                && !(knight.values.unitFlags & UnitFlag.immuneToPlayer), 6.seconds), party.seen());
        }
        assert(party.runUntil(() => party.cast_(difficulty ? 67_875 : 67_808, knight.guid), 9.seconds), party.seen());
        party.kill(knight);
        party.stayWith = null;
        assert(party.runUntil(() => party.completedEncounters() == 7 && party.ask(standings) == 7,
            5.seconds), party.savedData());
        assert(knight.loot !is null && knight.loot.items.length);
        party.reload();
        assert(party.completedEncounters() == 7 && party.ask(standings) == 7, party.savedData());
    }

    private void checkArgent(Scene party, Creature argent, ubyte difficulty)
    {
        const eadric = argent.spawn.entry == 35_119;
        if (eadric)
            assert(party.runUntil(() => party.cast_(66_867, argent.guid), 20.seconds), party.seen());
        else
        {
            party.hurtTo(argent, 24);
            assert(party.runUntil(() => findAll(party, [34_942u, 35_045, 35_052]).length == 1, 6.seconds),
                "Paletress did not summon a memory");
            auto summoned = findAll(party, [34_942u, 35_045, 35_052])[0];
            assert(argent.auras.find(66_515) !is null && argent.ai.inCombat);
            party.kill(summoned);
            assert(party.runUntil(() => argent.auras.find(66_515) is null, 5.seconds), party.seen());
        }
        party.kill(argent);
        assert(party.runUntil(() => party.ask(standings) == 3, 4.seconds), party.savedData());
        const cache = eadric ? (difficulty ? 195_375 : 195_374) : (difficulty ? 195_324 : 195_323);
        claim(party, cache);
    }

    private void speakToHerald(Scene party)
    {
        auto host = party.the(herald);
        party.placeHero(0, host.position);
        party.gossip(host, [0]);
    }

    private void claim(Scene party, uint entry)
    {
        auto cache = party.objects(entry)[0];
        party.placeHero(0, cache.position);
        const target = SpellTargets(mask: TargetFlags.gameObject, gameObject: cache.guid);
        const request = ClientCastSpell(1, 6247, 0, target).encode();
        party.heroes[0].write(request.opcode, request.body_);
        assert(party.runUntil(() => cache.loot !is null && cache.loot.items.length, 5.seconds),
            "the tournament cache did not open");
    }

    private Creature[] findAll(Scene party, const(uint)[] entries)
    {
        Creature[] found;
        foreach (entry; entries)
            found ~= party.all(entry);
        return found;
    }
}
