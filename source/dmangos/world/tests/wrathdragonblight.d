/// Wyrmrest Temple's native gossip, drake controls and Azure Dragonshrine objective.
module dmangos.world.tests.wrathdragonblight;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.protocol.pet : ClientPetCastSpell;
    import dmangos.scripting : seconds;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classPaladin;
    import std.algorithm.iteration : filter;
    import std.range : walkLength;

    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 12_372, defender = 27_629, shrine = 27_698;
        enum uint destabilize = 49_367, effect = 49_370, patrol = 27_608, firebolt = 49_161;
        immutable Position platform = Position(3523.59, 244.62, 131.04);
        auto party = new Scene(571, platform, [classPaladin], 73, withTerrain: true);
        auto posted = party.the(defender);
        party.gossip(posted, [0]);
        party.run(2.seconds);
        assert(!party.hero(0).movement.transportGuid, "a rider without the defense quest was given a drake");
        party.giveQuest(quest);
        party.gossip(posted, [0]);
        assert(party.runUntil(() => party.hero(0).movement.transportGuid != 0, 5.seconds), party.seen());
        auto steed = party.map.creatureAt(party.hero(0).movement.transportGuid);
        assert(steed !is posted && steed.spawn.entry == defender && steed.petOwner == party.hero(0).guid);
        assert(party.all(defender).filter!(drake => drake.summon.summoner == party.hero(0).guid).walkLength == 1,
            "one whistle must summon exactly one defender");
        assert(steed.petData.knows(destabilize) && (steed.values.unitFlags & UnitFlags.playerControlled));

        auto target = party.summon(patrol, Position(platform.x + 12, platform.y, platform.z));
        const before = target.values.health;
        const aim = SpellTargets(mask: TargetFlags.unit, unit: target.guid);
        const bolt = ClientPetCastSpell(steed.guid, 1, firebolt, 0, aim).encode();
        party.heroes[0].write(bolt.opcode, bolt.body_);
        assert(party.runUntil(() => target.values.health < before, 7.seconds), party.seen());

        party.summon(shrine, Position(platform.x - 12, platform.y, platform.z));
        const destabilizing = ClientPetCastSpell(steed.guid, 2, destabilize, 0, SpellTargets.init).encode();
        party.heroes[0].write(destabilizing.opcode, destabilizing.body_);
        assert(party.runUntil(() => party.hero(0).questStatus[quest].mobCount[2] == 1, 15.seconds), party.seen());
        assert(party.cast_(effect, steed.guid), party.seen());
    }
}
