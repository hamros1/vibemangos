/// The 3.3.5a Drak'Tharon encounters with ritual crystals and Tharon'ja's forms.
module dmangos.world.tests.wrathdraktharon;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : UnitFlag, msecs, seconds, tag;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classPaladin, classPriest, spawnOf;

    private enum uint keep = 600, trollgore = 26_630, novos = 26_631, dred = 27_483, prophet = 26_632;
    private enum uint handler = 26_627, invader = 27_709, gift = 52_509;
    private enum uint crystals = tag!"draktharon.crystals_left";

    unittest
    {
        if (!haveRealData())
            return;
        clearKeep(0);
        clearKeep(1);
    }

    private void clearKeep(ubyte difficulty)
    {
        auto party = new Scene(keep, spawnOf(keep, trollgore), [classPaladin, classPriest, classMage],
            80, dungeonDifficulty: difficulty);
        auto eater = pull(party, trollgore);
        party.fallTo(eater, 2);
        assert(party.runUntil(() => party.cast_(49_380, eater.guid) && eater.auras.find(difficulty ? 59_805 : 49_381),
            15.seconds), party.seen());
        party.kill(eater);
        waitMask(party, 1);

        auto summoner = pull(party, novos);
        assert(summoner.values.unitFlags & UnitFlag.immuneToPlayer);
        assert(party.ask(crystals) == 4);
        foreach (i; 0 .. 4)
        {
            assert(party.runUntil(() => party.find(handler) !is null, 12.seconds), party.seen());
            party.kill(party.the(handler));
            assert(party.ask(crystals) == 3 - i, "a Crystal Handler did not extinguish one of the four crystals");
        }
        assert(!(summoner.values.unitFlags & UnitFlag.immuneToPlayer));
        assert(party.runUntil(() => party.cast_(49_037, summoner.guid), 9.seconds), party.seen());
        party.kill(summoner);
        waitMask(party, 3);

        auto raptor = pull(party, dred);
        assert(party.runUntil(() => party.cast_(59_416, raptor.guid), 17.seconds), party.seen());
        assert(party.runUntil(() => party.cast_(48_920, raptor.guid), 24.seconds), party.seen());
        assert(party.cast_(48_878, raptor.guid) && party.cast_(48_873, raptor.guid),
            "King Dred bit before both his slashes");
        party.kill(raptor);
        waitMask(party, 7);

        auto seer = pull(party, prophet);
        const original = seer.values.displayId;
        assert(party.runUntil(() => seer.values.displayId == 27_073
            && party.hero(0).auras.find(gift), 34.seconds), party.seen());
        assert(party.runUntil(() => seer.values.displayId == original
            && !party.hero(0).auras.find(gift), 32.seconds), "Tharon'ja did not return the party's flesh");
        assert(party.runUntil(() => party.hero(0).auras.find(gift) !is null, 34.seconds), party.seen());
        party.kill(seer);
        waitMask(party, 15);
        foreach (k; 0 .. party.heroes.length) // (the achievement of the keep, of this difficulty: his part)
            assert(criterion(party, k, difficulty ? 9099 : 9098) == 1,
                "Tharon'ja's end did not count for a player");
        assert(!party.hero(0).auras.find(gift) && seer.loot !is null && seer.loot.items.length);
        party.reload();
        assert(party.completedEncounters() == 15, party.savedData());
    }

    private ulong criterion(Scene party, size_t hero, uint id)
    {
        import dmangos.protocol.achievement : CriterionProgress, EarnedAchievement;

        EarnedAchievement[] earned;
        CriterionProgress[] progress;
        party.heroes[hero].session.character.achievements.lists(earned, progress);
        foreach (row; progress)
            if (row.id == id)
                return row.counter;
        return 0;
    }

    private Creature pull(Scene party, uint entry)
    {
        party.moveHeroes(spawnOf(keep, entry));
        party.run(400.msecs);
        auto boss = party.the(entry);
        party.engage(boss);
        return boss;
    }

    private void waitMask(Scene party, uint mask)
    {
        assert(party.runUntil(() => party.completedEncounters() == mask, 4.seconds), party.savedData());
    }
}
