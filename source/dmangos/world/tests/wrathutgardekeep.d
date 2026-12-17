/// Utgarde Keep's Frost Tomb, paired champions and Ingvar's return in both dungeon difficulties.
module dmangos.world.tests.wrathutgardekeep;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : msecs, seconds;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classPaladin, classPriest, classWarrior, spawnOf;
    import std.algorithm.searching : canFind;

    private enum uint keep = 574, prince = 23_953, tomb = 23_965, skeleton = 23_970;
    private enum uint skarvald = 24_200, dalronn = 24_201, skarvaldGhost = 27_390, dalronnGhost = 27_389;
    private enum uint ingvar = 23_954, risen = 23_980, annhylde = 24_068;

    unittest
    {
        if (!haveRealData())
            return;
        clearKeep(0);
        clearKeep(1);
    }

    private void clearKeep(ubyte difficulty)
    {
        auto party = new Scene(keep, spawnOf(keep, prince), [classWarrior, classPaladin, classPriest, classMage],
            80, dungeonDifficulty: difficulty);
        assert(party.map.difficulty == difficulty, "the Headless client entered the wrong Keep difficulty");
        auto keleseth = party.the(prince);
        party.engage(keleseth);
        party.fallTo(keleseth, 3);
        assert(party.runUntil(() => party.find(tomb) !is null && party.cast_(42_672), 22.seconds), party.seen());
        assert(party.runUntil(() => party.heroes.canFind!(h => h.session.character.state.auras.find(48_400)),
            4.seconds), "no player was imprisoned. " ~ party.seen());
        party.kill(party.the(tomb));
        assert(party.runUntil(() => !party.heroes.canFind!(h => h.session.character.state.auras.find(48_400)),
            3.seconds), "the broken Frost Tomb kept its prisoner");
        auto bones = party.the(skeleton);
        party.kill(bones);
        party.run(15.seconds);
        assert(party.healthOf(bones) < 90, "the skeleton rose too soon");
        assert(party.runUntil(() => bones.alive && party.healthOf(bones) > 90, 6.seconds), "the skeleton did not rise");
        party.kill(keleseth);
        waitMask(party, 1);
        assert(keleseth.loot !is null && keleseth.loot.items.length);

        auto first = pull(party, difficulty ? dalronn : skarvald);
        auto second = party.the(difficulty ? skarvald : dalronn);
        party.kill(first);
        const ghost = difficulty ? dalronnGhost : skarvaldGhost;
        assert(party.runUntil(() => party.find(ghost) !is null, 3.seconds), "the first champion did not become a spirit");
        assert(first.alive && party.completedEncounters() == 1, "the champions completed on only one defeat");
        party.kill(second);
        waitMask(party, 3);
        assert(party.runUntil(() => !party.find(ghost) && !first.alive && !second.alive, 3.seconds),
            "the two champions did not die together");
        assert(first.loot !is null || second.loot !is null, "the champions did not yield their loot");

        auto plunderer = pull(party, ingvar);
        party.kill(plunderer);
        assert(party.runUntil(() => party.find(annhylde) !is null && party.cast_(42_857), 7.seconds), party.seen());
        assert(plunderer.alive && party.completedEncounters() == 3, "Ingvar counted as cleared before his return");
        assert(party.runUntil(() => party.find(risen) !is null, 14.seconds), party.seen());
        auto scourge = party.the(risen);
        assert(party.runUntil(() => party.cast_(difficulty ? 59_734 : 42_729, scourge.guid), 6.seconds),
            "the risen Ingvar did not roar at once " ~ party.seen());
        party.kill(scourge);
        waitMask(party, 7);
        assert(scourge.loot !is null && scourge.loot.items.length, "the risen Ingvar did not yield his loot");
        party.reload();
        assert(party.completedEncounters() == 7, party.savedData());
        assert(party.runUntil(() => party.find(ingvar) is null && party.find(risen) is null, 3.seconds),
            "Ingvar returned after the cleared copy was reloaded");
    }

    private Creature pull(Scene party, uint entry)
    {
        party.moveHeroes(spawnOf(keep, entry));
        party.run(400.msecs);
        auto creature = party.the(entry);
        party.engage(creature);
        return creature;
    }

    private void waitMask(Scene party, uint mask)
    {
        assert(party.runUntil(() => party.completedEncounters() == mask, 4.seconds), party.savedData());
    }
}
