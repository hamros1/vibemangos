/// Defend the Violet Hold on the imported map, using its gossip and defense crystals.
module dmangos.world.tests.wrathviolethold;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : UnitFlag, msecs, seconds, tag;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classPaladin, classPriest, spawnOf;

    private enum uint hold = 608, lieutenant = 30_658, dragon = 31_134;
    private enum uint wave = tag!"violet_hold.wave", integrity = tag!"violet_hold.integrity";
    private enum uint prisoner = tag!"violet_hold.prisoner", state = tag!"violet_hold.state";
    private enum uint[10] invaders = [30_660, 30_695, 30_661, 30_662, 30_663, 30_664, 30_666, 30_667, 30_668, 32_191];
    private immutable Position center = Position(1886.25, 803.07, 38.42);

    unittest
    {
        if (!haveRealData())
            return;
        defend(0, 20_261_120);
        defend(1, 20_261_134);
    }

    private void defend(ubyte difficulty, uint seed)
    {
        auto ward = new Scene(hold, spawnOf(hold, lieutenant), [classPaladin, classPriest, classMage],
            80, seed, dungeonDifficulty: difficulty);
        auto herald = ward.the(lieutenant);
        ward.gossip(herald, [0]);
        assert(ward.ask(state) == 1 && ward.ask(integrity) == 100);
        ward.moveHeroes(center);
        uint first;
        foreach (round; 1 .. 19)
        {
            assert(ward.runUntil(() => ward.ask(wave) == round, 15.seconds), ward.savedData());
            if (round == 6 || round == 12)
            {
                const expected = round == 6 ? 1 : 3;
                assert(ward.runUntil(() => ward.ask(prisoner) != 0, 14.seconds), ward.savedData());
                const entry = cast(uint)ward.ask(prisoner);
                assert(entry != first, "the second prisoner was a repeat");
                first = entry;
                ward.moveHeroes(spawnOf(hold, entry));
                auto boss = ward.the(entry);
                assert(!(boss.values.unitFlags & UnitFlag.immuneToPlayer));
                ward.engage(boss);
                checkPrisoner(ward, boss.guid, entry);
                if (entry == 29_313)
                {
                    bool burst;
                    for (uint strike; strike < 120 && ward.healthOf(boss) > 25; ++strike)
                    {
                        if (ward.healthOf(boss) > 27)
                            ward.hurtTo(boss, ward.healthOf(boss) - 0.6);
                        foreach (drop; ward.all(29_321))
                        {
                            burst = true;
                            ward.kill(drop);
                        }
                        ward.run(300.msecs);
                    }
                    assert(burst, "Ichoron's bubble never ruptured");
                }
                ward.kill(boss);
                assert(ward.runUntil(() => ward.completedEncounters() == expected, 3.seconds), ward.savedData());
                assert(boss.loot !is null && boss.loot.items.length);
                ward.moveHeroes(center);
            }
            else if (round == 18)
            {
                auto boss = ward.the(dragon);
                ward.engage(boss);
                ward.fallTo(boss, 2);
                assert(ward.runUntil(() => ward.cast_(58_688, boss.guid) && ward.cast_(58_694, boss.guid),
                    32.seconds), ward.seen());
                if (difficulty)
                    assert(ward.cast_(59_374, boss.guid), ward.seen());
                ward.kill(boss);
                assert(ward.runUntil(() => ward.completedEncounters() == 7 && ward.ask(state) == 2,
                    4.seconds), ward.savedData());
                assert(boss.loot !is null && boss.loot.items.length);
            }
            else if (round == 1)
            {
                auto crystals = ward.objects(193_611);
                assert(crystals.length > 0);
                ward.placeHero(0, crystals[0].position);
                ward.use(crystals[0]);
                ward.run(400.msecs);
                assert(ward.cast_(57_930), ward.seen());
                foreach (entry; invaders)
                    assert(!ward.find(entry), "the defense crystal left an attacker alive");
                ward.moveHeroes(center);
            }
            else
            {
                uint killed;
                foreach (entry; invaders)
                    foreach (mob; ward.all(entry))
                    {
                        ward.kill(mob);
                        ++killed;
                    }
                assert(killed >= 3, "the portal did not deploy its squad");
            }
        }
        ward.reload();
        assert(ward.completedEncounters() == 7 && ward.ask(state) == 2, ward.savedData());
    }

    private void checkPrisoner(Scene ward, ulong guid, uint entry)
    {
        uint spell;
        switch (entry)
        {
        case 29_315: spell = 54_479; break;
        case 29_316: spell = 54_527; break;
        case 29_312: spell = 54_235; break;
        case 29_313: spell = 54_306; break;
        case 29_266: spell = 54_226; break;
        case 29_314: spell = 54_524; break;
        default: assert(false, "unknown prisoner");
        }
        assert(ward.runUntil(() => ward.cast_(spell, guid), 18.seconds), ward.seen());
        if (entry == 29_316)
            assert(ward.runUntil(() => ward.cast_(54_416, guid) && ward.cast_(54_417, guid), 12.seconds),
                "Moragg's rays struck no one");
    }
}
