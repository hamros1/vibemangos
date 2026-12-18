/**
 * Teldrassil: Mist, the lost nightsaber cub, who follows the player home to Sentinel Arynia
 * Cloudsbreak ("Mist", 938).
 */
module dmangos.content.teldrassil;

import dmangos.scripting;

/// Mist: follows the player; near Arynia, she is home (the quest's event).
@creature("npc_mist")
struct Mist
{
    enum uint questMist = 938, arynia = 3519, factionDarnassus = 79;
    enum : int { sayAtHome = -1_000_323, emoteAtHome = -1_000_324 }

    enum Step : ubyte { look }
    Schedule!Step steps;
    Follower follower;

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != questMist || follower.active)
            return;
        follower.start(me, e.player, e.quest, factionDarnassus);
        steps.every(Step.look, 1.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (!follower.active)
            return steps.clear();
        if (me.inCombat)
            return;
        const aryniaRef = me.creatureNearby(arynia, 10);
        if (!aryniaRef)
            return;
        me.sayOther(aryniaRef, sayAtHome);
        me.say(emoteAtHome);
        if (me.questStatus(follower.player, questMist) == QuestProgress.incomplete)
            me.groupQuestEvent(follower.player, questMist);
        follower.complete(me);
        steps.clear();
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        follower.fail(me);
        steps.clear();
    }
}

unittest
{
    import dmangos.content.testing;
    alias self = dmangos.content.teldrassil;

    auto m = Driven!self("npc_mist", 3568);
    m.host.quests[Mist.questMist] = QuestProgress.incomplete;
    m.raise(QuestAccepted(hero, Mist.questMist));
    assert(m.host.did("faction 79") && m.host.did("follow"));
    m.run(3000);
    assert(!m.host.did("group event 938"));
    m.host.nearby[Mist.arynia] = creatureRef(Mist.arynia);
    m.run(1000);
    assert(m.host.did("say 3519 -1000323") && m.host.did("group event 938") && m.host.did("despawn"));
}
