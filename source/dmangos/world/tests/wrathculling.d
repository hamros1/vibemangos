/// The Culling on Wrath data, including the native disruptor item and the timed heroic mount.
module dmangos.world.tests.wrathculling;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.protocol.spell : ClientCastSpell;
    import dmangos.scripting : msecs, seconds, tag;
    import dmangos.world.creatures.creature : TempSpawnType;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classPaladin, classPriest, spawnOf;
    import std.algorithm.searching : canFind;

    private enum uint culling = 595, entrance = 26_527, bridge = 27_915, prince = 26_499, helper = 27_827;
    private enum uint meathook = 26_529, salramm = 26_530, epoch = 26_532, malganis = 26_533, corruptor = 32_273;
    private enum uint grain = tag!"culling.grain", wave = tag!"culling.wave", stage = tag!"culling.progress";
    private enum uint rescued = tag!"culling.saved_guardian";
    private immutable Position[5] crates = [Position(1628.98, 812.14, 120.69),
        Position(1579.42, 621.45, 99.73), Position(1570.92, 669.93, 102.31),
        Position(1674.39, 872.31, 120.39), Position(1629.68, 731.37, 112.85)];
    private immutable Position corruptorRoom = Position(2331.64, 1273.27, 132.95);
    private immutable Position rewardRoom = Position(2288.35, 1498.73, 128.41);
    private immutable Position hallDoor = Position(2366.24, 1195.25, 132.04);
    private immutable Position[4] hall = [Position(2433.15, 1192.57, 148.15), Position(2414.35, 1136.08, 148.16),
        Position(2429.03, 1102.69, 148.15), Position(2457.01, 1113.93, 150.08)];
    private immutable Position shelf = Position(2425.90, 1118.84, 148.08);
    private immutable Position gauntlet = Position(2534.99, 1126.16, 130.86);
    private immutable Position junction = Position(2430, 1263.5, 130.8);
    private immutable Position market = Position(2363.44, 1404.91, 128.79);
    private immutable Position square = Position(2296.86, 1501.02, 128.45);
    private immutable Position[5] streets = [Position(2131.47, 1352.62, 131.37), Position(2226.36, 1331.81, 127.02),
        Position(2183.60, 1238.82, 136.55), Position(2267.00, 1168.06, 137.82), Position(2351.66, 1218.68, 130.06)];

    unittest
    {
        if (!haveRealData())
            return;
        clearCulling(0);
        clearCulling(1);
    }

    private void clearCulling(ubyte difficulty)
    {
        auto party = new Scene(culling, spawnOf(culling, entrance), [classPaladin, classPriest, classMage],
            80, dungeonDifficulty: difficulty);
        party.gossip(party.the(entrance), [0]);
        foreach (i, at; crates)
        {
            party.moveHeroes(at);
            party.run(i ? 10.seconds : 400.msecs);
            auto probe = party.the(helper);
            party.useCarriedItem(37_888, SpellTargets(TargetFlags.unit, probe.guid), 49_590);
            const mask = (1u << (i + 1)) - 1;
            assert(party.runUntil(() => party.ask(grain) == mask, 4.seconds), party.savedData());
        }
        party.moveHeroes(spawnOf(culling, bridge));
        party.run(400.msecs);
        party.gossip(party.the(bridge), [0]);
        assert(party.runUntil(() => party.ask(stage) == 3, 125.seconds), party.savedData());
        useArthas(party, Position(2047.95, 1287.60, 142.86));
        if (difficulty)
        {
            party.moveHeroes(corruptorRoom);
            party.run(400.msecs);
            auto drake = party.the(corruptor);
            party.engage(drake);
            assert(party.runUntil(() => party.cast_(60_590, drake.guid), 9.seconds), party.seen());
            party.kill(drake);
            assert(party.runUntil(() => party.ask(rescued) && drake.loot !is null
                && drake.loot.items.canFind!(item => item.itemId == 43_951), 4.seconds), "the timed rescue did not award its mount");
        }
        for (uint i; i < 10; ++i)
        {
            const at = streets[(i + (i >= 5 ? 2 : 0)) % streets.length];
            party.moveHeroes(at);
            assert(party.runUntil(() => party.ask(wave) == i + 1, (i ? 18 : 70).seconds), party.savedData());
            if (i == 4 || i == 9)
            {
                auto boss = party.the(i == 4 ? meathook : salramm);
                party.engage(boss);
                party.fallTo(boss, 2);
                assert(party.runUntil(() => party.cast_(i == 4 ? 52_696 : 57_725, boss.guid), 11.seconds), party.seen());
                party.kill(boss);
            }
            else
                removePack(party, at, [28_249, 27_729, 28_200, 27_734, 27_731, 28_199, 27_736]);
        }
        assert(party.runUntil(() => party.ask(stage) == 5 && party.completedEncounters() == 3, 6.seconds), party.savedData());
        useArthas(party, hallDoor);
        foreach (i, at; hall)
        {
            party.moveHeroes(at);
            party.run(5.seconds);
            if (i < 3)
                removePack(party, at, [27_742, 27_743, 27_744]);
            else
            {
                auto keeper = party.the(epoch);
                party.engage(keeper);
                assert(party.runUntil(() => party.cast_(52_737, keeper.guid), 22.seconds), party.seen());
                party.kill(keeper);
            }
        }
        assert(party.runUntil(() => party.ask(stage) == 7 && party.completedEncounters() == 7, 6.seconds), party.savedData());
        useArthas(party, shelf);
        assert(party.doorOpen(188_686));
        useArthas(party, gauntlet);
        party.moveHeroes(junction);
        party.run(3.seconds);
        removePack(party, junction, [28_249, 27_729, 28_200]);
        useArthas(party, market);
        party.moveHeroes(square);
        party.run(400.msecs);
        auto lord = party.the(malganis);
        party.engage(lord);
        assert(party.runUntil(() => party.cast_(52_722, lord.guid), 14.seconds), party.seen());
        party.hurtTo(lord, 1);
        assert(party.runUntil(() => party.completedEncounters() == 15, 9.seconds), party.savedData());
        party.moveHeroes(rewardRoom);
        const box = difficulty ? 193_597 : 190_663;
        assert(party.runUntil(() => party.objects(box).length == 1, 5.seconds), "Mal'Ganis's reward did not appear");
        auto chest = party.objects(box)[0];
        party.placeHero(0, chest.position);
        const opens = party.opcodes.get(Opcode.SMSG_LOOT_RESPONSE, 0);
        const request = ClientCastSpell(1, 6247, 0, SpellTargets(mask: TargetFlags.gameObject, gameObject: chest.guid)).encode();
        party.heroes[0].write(request.opcode, request.body_);
        assert(party.runUntil(() => party.opcodes.get(Opcode.SMSG_LOOT_RESPONSE, 0) > opens && chest.loot,
            5.seconds), "the reward chest did not open");
        assert(chest.loot.items.length);
        party.reload();
        assert(party.completedEncounters() == 15 && party.ask(rescued) == (difficulty != 0), party.savedData());
    }

    private void useArthas(Scene party, Position at)
    {
        party.moveHeroes(at);
        assert(party.runUntil(() => party.find(prince) && Scene.distance(party.the(prince).position, at) < 6,
            50.seconds), "Arthas did not reach the next rendezvous. " ~ party.savedData());
        auto actor = party.the(prince);
        party.placeHero(0, actor.position);
        party.gossip(actor, [0]);
    }

    private void removePack(Scene party, Position at, const(uint)[] entries)
    {
        uint removed;
        foreach (entry; entries)
            foreach (actor; party.all(entry))
                if (Scene.distance(actor.position, at) < 14 && actor.summon.type == TempSpawnType.dead)
                {
                    party.kill(actor);
                    ++removed;
                }
        assert(removed, "no active escort enemies in reach");
    }
}
