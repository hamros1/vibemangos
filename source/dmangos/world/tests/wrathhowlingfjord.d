/// The Ring of Judgement's quest acceptance, four opponents and cipher on native Fjord data.
module dmangos.world.tests.wrathhowlingfjord;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.protocol.spell : ClientCastSpell;
    import dmangos.scripting : seconds;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classPaladin;

    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 11_300, daegarn = 24_151, cipher = 186_640;
        enum uint[4] champions = [24_213, 24_215, 24_214, 23_931];
        auto party = new Scene(571, Position(803.88, -4766.54, -94.10), [classPaladin], 71, withTerrain: true);
        assert(party.takeQuest(party.the(daegarn), quest, seedQuestItems: false), "Daegarn did not offer his arena quest");
        assert(party.questState(quest) == QuestState.incomplete);
        party.moveHeroes(Position(801.88, -4721.87, -96.143));
        foreach (entry; champions)
        {
            import std.format : format;

            assert(party.runUntil(() => party.find(entry) !is null, 8.seconds), format!"gladiator %s did not enter"(entry));
            auto challenger = party.the(entry);
            party.stayWith = challenger;
            party.pressing = false;
            assert(party.runUntil(() => challenger.ai.inCombat, 14.seconds), party.seen());
            party.kill(challenger);
            assert(!challenger.alive);
        }
        party.stayWith = null;
        assert(party.runUntil(() => party.objects(cipher).length == 1, 5.seconds), "Oluf did not drop the cipher");
        auto box = party.objects(cipher)[0];
        party.placeHero(0, box.position);
        const targets = SpellTargets(mask: TargetFlags.gameObject, gameObject: box.guid);
        const packet = ClientCastSpell(1, 6478, 0, targets).encode();
        party.heroes[0].write(packet.opcode, packet.body_);
        assert(party.runUntil(() => box.loot !is null && box.loot.items.length, 6.seconds), party.seen());
        party.heroes[0].write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, [cast(ubyte)0]);
        assert(party.runUntil(() => party.questState(quest) == QuestState.complete, 4.seconds), party.seen());
    }
}
