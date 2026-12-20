/// The real Outland quest item, transformation, and kill credit in each client with Hellfire Peninsula.
module dmangos.world.tests.realquest_antidote;

version (unittest):

import dmangos.clientversion : byVersion;

static if (byVersion!(false, true, true))
unittest
{
    import core.time : seconds;
    import dmangos.protocol.spell : SpellTargets, TargetFlags;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classWarrior, spawnOf;

    if (!haveRealData())
        return;

    enum uint outland = 530, thiah = 16_991, quest = 10_255, helboar = 16_880, dreadtusk = 16_992;
    enum uint antidote = 23_337, administer = 34_665;
    const at = spawnOf(outland, thiah);
    auto hunt = new Scene(outland, at, [classWarrior], 70);
    hunt.clear(at, 50, [thiah]);
    assert(hunt.takeQuest(hunt.the(thiah), quest, seedQuestItems: false));
    assert(hunt.heroes[0].session.character.state.inventory.count(antidote) == 1,
        "Thiah provides Cenarion Antidote when the client accepts the quest");

    const boarPosition = Position(at.x + 5, at.y, at.z);
    auto untreated = hunt.summon(helboar, boarPosition);
    hunt.kill(untreated);
    assert(hunt.questState(quest) == QuestState.incomplete, "an ordinary Hulking Helboar gives no credit");

    auto target = hunt.summon(helboar, boarPosition);
    const guid = target.guid;
    hunt.useCarriedItem(antidote, SpellTargets(TargetFlags.unit, guid), administer);
    assert(hunt.runUntil(() => target.template_.entry == dreadtusk, 3.seconds),
        "Cenarion Antidote turns the targeted Hulking Helboar into Dreadtusk");
    assert(target.guid == guid && target.alive && hunt.questState(quest) == QuestState.incomplete);
    hunt.kill(target);
    assert(hunt.questState(quest) == QuestState.complete, "killing the transformed boar completes the quest");
}
