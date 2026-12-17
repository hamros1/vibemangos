/// Pit of Saron's two quarry bosses, collapsing tunnel and the Rimefang fight.
module dmangos.world.tests.wrathpitofsaron;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : UnitFlag, msecs, seconds, tag;
    import dmangos.world.combat.unit : Blow, dealDamage;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classPaladin, classPriest, spawnOf;
    import std.algorithm.searching : canFind;

    private enum uint pit = 658, garfrost = 36_494, ick = 36_476, icicle = 36_847;
    private enum uint tyrannus = 36_658, rimefang = 36_661, brand = 69_172;
    private enum uint cavern = tag!"pit_of_saron.cavern";
    private enum uint progress = tag!"pit_of_saron.progress";
    private immutable Position mouth = Position(969.91, -117.44, 597.94);
    private immutable Position tunnel = Position(1041.00, -119.50, 628.38);
    private immutable Position end = Position(1066.62, 76.79, 630.91);
    private immutable Position overlook = Position(1006.86, 178.96, 628.16);

    unittest
    {
        if (!haveRealData())
            return;
        clearPit(0);
        clearPit(1);
    }

    private void clearPit(ubyte difficulty)
    {
        auto party = new Scene(pit, spawnOf(pit, garfrost), [classPaladin, classPriest, classPriest],
            80, dungeonDifficulty: difficulty);
        auto giant = pull(party, garfrost);
        assert(party.said(37_218), party.seen());
        party.fallTo(giant, 2);
        const cold = difficulty ? 70_336 : 68_786;
        assert(party.runUntil(() => party.hero(0).auras.find(cold) !is null
            && party.objects(196_485).length != 0, 16.seconds), party.seen());
        party.stayWith = giant;
        party.pressing = false;
        party.hurtTo(giant, 64);
        const blade = difficulty ? 70_334 : 68_774;
        assert(party.runUntil(() => giant.auras.find(blade) !is null, 13.seconds), party.seen());
        party.hurtTo(giant, 31);
        const mace = difficulty ? 70_335 : 68_785;
        assert(party.runUntil(() => giant.auras.find(mace) !is null && !giant.auras.find(blade),
            15.seconds), party.seen());
        party.kill(giant);
        party.stayWith = null;
        waitMask(party, 1);

        auto brute = pull(party, ick);
        const poison = difficulty ? 70_434 : 68_989;
        assert(party.runUntil(() => party.cast_(poison, brute.guid) && party.cast_(68_987, brute.guid),
            40.seconds), party.seen());
        assert(party.runUntil(() => party.find(36_610) !is null && party.cast_(69_263, brute.guid),
            20.seconds), party.seen());
        assert(party.runUntil(() => party.cast_(difficulty ? 70_433 : 69_019), 10.seconds), party.seen());
        party.kill(brute);
        waitMask(party, 3);

        party.moveHeroes(mouth);
        party.enterTrigger(5580);
        assert(party.runUntil(() => party.ask(cavern) == 1, 2.seconds),
            "the tunnel did not begin its collapse after clearing the quarry");
        party.moveHeroes(tunnel);
        const iceShards = difficulty ? 70_827 : 69_425;
        assert(party.runUntil(() => party.find(icicle) && party.cast_(iceShards), 9.seconds), party.seen());
        party.moveHeroes(end);
        party.enterTrigger(5581);
        assert(!party.ask(cavern));

        party.moveHeroes(overlook);
        party.enterTrigger(5633);
        assert(party.runUntil(() => party.find(tyrannus) &&
            !(party.the(tyrannus).values.unitFlags & UnitFlag.immuneToPlayer), 45.seconds), party.savedData());
        auto lord = party.the(tyrannus);
        party.engage(lord);
        party.fallTo(lord, 2);
        assert(party.runUntil(() => party.heroes.canFind!(hero =>
            hero.session.character.state.auras.find(brand)), 12.seconds), party.seen());
        foreach (i, hero; party.heroes)
            if (hero.session.character.state.auras.find(brand))
            {
                dealDamage(party.heroUnit(i), party.map.unitOf(lord), 3500, Blow.spell());
                party.hero(0).values.setHealth(party.hero(0).values.maxHealth - 5_000);
                const wounded = lord.values.health;
                party.castTriggered(i, 2061, party.hero(0).guid);
                assert(lord.values.health > wounded && party.cast_(69_190, lord.guid),
                    "Overlord's Brand did not turn the player's healing into healing for Tyrannus");
                break;
            }
        assert(party.runUntil(() => party.cast_(69_189, lord.guid) && party.cast_(69_246, party.the(rimefang).guid),
            16.seconds), party.seen());
        party.kill(lord);
        waitMask(party, 7);
        assert(lord.loot !is null && lord.loot.items.length);
        party.reload();
        assert(party.completedEncounters() == 7, party.savedData());
    }

    private Creature pull(Scene party, uint entry)
    {
        party.moveHeroes(spawnOf(pit, entry));
        party.run(400.msecs);
        auto boss = party.the(entry);
        party.engage(boss);
        return boss;
    }

    private void waitMask(Scene party, uint mask)
    {
        assert(party.runUntil(() => party.completedEncounters() == mask && party.ask(progress) == mask,
            4.seconds), party.savedData());
    }
}
