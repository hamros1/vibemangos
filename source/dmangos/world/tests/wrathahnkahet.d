/// Ahn'kahet's warded bosses, real devices, heroic mushrooms and personal Insanity rooms.
module dmangos.world.tests.wrathahnkahet;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : UnitFlag, msecs, seconds, tag;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classPaladin, classPriest, spawnOf;
    import std.algorithm.searching : all;

    private enum uint mapId = 619, nadox = 29_309, taldaram = 29_308, jedoga = 29_310, volazj = 29_311;
    private enum uint amanitar = 30_258, guardian = 30_176, initiate = 30_114, volunteer = 30_385, visage = 30_625;
    private enum uint prison = tag!"ahnkahet.prison_open";
    private immutable Position princeFloor = Position(528.73, -846.00, 13.95);
    private immutable Position altar = Position(371.63, -704.48, -16.18);
    private immutable Position[2] switches = [Position(655.73, -719.05, 18.03), Position(692.47, -783.91, 18.03)];

    unittest
    {
        if (!haveRealData())
            return;
        clearAhnkahet(0);
        clearAhnkahet(1);
    }

    private void clearAhnkahet(ubyte difficulty)
    {
        auto party = new Scene(mapId, spawnOf(mapId, nadox), [classPaladin, classPriest, classMage],
            80, dungeonDifficulty: difficulty);
        auto elder = party.the(nadox);
        party.engage(elder);
        party.fallTo(elder, 2);
        assert(party.runUntil(() => party.find(30_178) && party.cast_(56_130, elder.guid), 12.seconds), party.seen());
        party.hurtTo(elder, 49);
        assert(party.runUntil(() => party.find(guardian) && elder.auras.find(56_153) !is null,
            6.seconds), party.seen());
        party.kill(party.the(guardian));
        assert(party.runUntil(() => elder.auras.find(56_153) is null, 6.seconds));
        party.kill(elder);
        assert(party.completedEncounters() == 1);

        party.moveHeroes(spawnOf(mapId, taldaram));
        auto prince = party.the(taldaram);
        assert(prince.values.unitFlags & UnitFlag.immuneToPlayer);
        foreach (i, at; switches)
        {
            party.moveHeroes(at);
            party.run(400.msecs);
            auto device = party.objects(cast(uint)(193_093 + i))[0];
            party.placeHero(0, device.position);
            party.use(device);
            assert(party.ask(prison) == (2 << i) - 1);
        }
        party.moveHeroes(princeFloor);
        assert(party.runUntil(() => party.find(taldaram) !is null && !(party.the(taldaram).values.unitFlags
            & UnitFlag.immuneToPlayer) && Scene.distance(party.the(taldaram).position, princeFloor) < 4,
            10.seconds), party.savedData());
        prince = party.the(taldaram);
        party.engage(prince);
        assert(party.runUntil(() => party.find(30_106) !is null, 14.seconds), party.seen());
        party.run(20.seconds);
        assert(!party.cast_(55_959, prince.guid), "Taldaram vanished at full health");
        foreach (health; [74u, 49u, 24u])
        {
            party.forget();
            party.hurtTo(prince, health);
            assert(party.runUntil(() => party.cast_(55_959, prince.guid), 22.seconds), party.seen());
        }
        party.kill(prince);
        assert(party.completedEncounters() == 3);

        party.moveHeroes(altar);
        party.run(400.msecs);
        auto summoner = party.the(jedoga);
        assert(summoner.values.unitFlags & UnitFlag.immuneToPlayer);
        assert(party.all(initiate).length == 6);
        foreach (member; party.all(initiate))
            party.kill(member);
        assert(party.runUntil(() => !(summoner.values.unitFlags & UnitFlag.immuneToPlayer), 9.seconds));
        party.engage(summoner);
        party.hurtTo(summoner, 49);
        assert(party.runUntil(() => party.find(volunteer) && (summoner.values.unitFlags & UnitFlag.immuneToPlayer),
            8.seconds), party.seen());
        party.kill(party.the(volunteer));
        assert(party.runUntil(() => !(summoner.values.unitFlags & UnitFlag.immuneToPlayer), 9.seconds));
        party.kill(summoner);
        assert(party.completedEncounters() == 7);

        if (difficulty)
        {
            auto fungus = pull(party, amanitar);
            assert(party.runUntil(() => party.find(30_391) && party.cast_(57_055, fungus.guid), 14.seconds), party.seen());
            auto toadstools = party.all(30_435);
            assert(toadstools.length && party.all(30_391).length, "only one kind of mushroom grew");
            auto toadstool = toadstools[$ - 1];
            party.placeHero(0, toadstool.position);
            assert(party.runUntil(() => party.castCount(57_061, toadstool.guid) == 1, 3.seconds),
                "a poisonous mushroom did not burst underfoot");
            assert(party.runUntil(() => party.map.creatureAt(toadstool.guid) is null, 6.seconds), "the burst mushroom stayed");
            auto mushroom = party.the(30_391);
            party.placeHero(0, mushroom.position);
            party.kill(mushroom);
            assert(!party.hero(0).auras.find(57_055), "a healthy mushroom did not remove Mini");
            party.kill(fungus);
            assert(party.completedEncounters() == 15);
        }

        auto herald = pull(party, volazj);
        foreach (health; [65u, 32u])
        {
            party.hurtTo(herald, health);
            assert(party.runUntil(() => party.all(visage).length == 6, 5.seconds), party.seen());
            uint seen;
            foreach (peer; party.heroes)
                seen |= peer.session.character.state.phaseMask;
            assert(seen == 112, "the party did not split into three client phases");
            foreach (reflection; party.all(visage))
                party.kill(reflection);
            assert(party.runUntil(() => !(herald.values.unitFlags & UnitFlag.immuneToPlayer)
                && party.heroes.all!(peer => peer.session.character.state.phaseMask == 1), 5.seconds), party.seen());
        }
        party.kill(herald);
        const done = difficulty ? 31 : 15;
        assert(party.completedEncounters() == done && herald.loot !is null && herald.loot.items.length);
        party.reload();
        assert(party.completedEncounters() == done && party.ask(prison) == 3, party.savedData());
    }

    private Creature pull(Scene party, uint entry)
    {
        party.moveHeroes(spawnOf(mapId, entry));
        party.run(400.msecs);
        auto foe = party.the(entry);
        party.engage(foe);
        return foe;
    }
}
