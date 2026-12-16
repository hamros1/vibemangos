/**
 * Ghostlands: Ranger Lilatha's escape from the catacombs of Zeb'Nowa ("Escape from the Catacombs", 9212).
 *
 * Facts from CMaNGOS-tbc's `ghostlands.cpp` (its points and lines), the world DB (her path, `waypoint_path` 16295,
 * whose point 30 is missing; the texts) and 2.4.3's Spell.dbc. Her path is walked by point, numbered as the table
 * numbers them.
 */
module dmangos.content.ghostlands;

import dmangos.scripting;

/**
 * Ranger Lilatha: kneeling in her cage; the quest taken she stands, her cage opens, and she leads the player out:
 * her words on the way, a headhunter and an oracle at the tunnel's mouth, a run to the enclave, the quest's event,
 * her thanks and Captain Helios's answer.
 */
@creature("npc_ranger_lilatha")
struct RangerLilatha
{
    enum uint quest = 9212, cage = 181_152, helios = 16_220, headhunter = 16_342, oracle = 16_343;
    enum uint npcGossipQuest = 3;
    Escort escort = { despawnAfterMs: 1000, path: 16_295 };

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.npcFlags(npcGossipQuest);
        me.standState(StandState.kneel);
    }

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != quest || escort.active)
            return;
        me.standState(StandState.stand);
        me.setFaction(EscortFaction.neutralNeutralActive);
        me.sayText(15_894, e.player); // "Let's go."
        escort.start(me, e.player, quest);
    }

    /// The table's number of the point at `index` of her path (its point 30 is missing).
    static uint pointNumber(uint index) { return index < 29 ? index + 1 : index + 2; }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        const index = escort.reached(me, e);
        if (index == uint.max)
            return;
        switch (pointNumber(index))
        {
        case 1:
            if (const c = me.objectNearby(cage, 10))
                me.useObject(c); // (it closes again on its own time)
            break;
        case 6: me.sayText(12_187, escort.player); break; // "$n, let's use the antechamber to the right."
        case 12: me.sayText(12_188, escort.player); break; // "I can see the light at the end of the tunnel!"
        case 19:
            me.sayText(12_189, escort.player); // "There's Farstrider Enclave now, $c. Not far to go. Look out! ..."
            me.summon(headhunter, Location(7625.811f, -7531.754f, 152.361f, 1.117f), 0, me.self);
            me.summon(oracle, Location(7622.458f, -7529.169f, 152.987f, 0.908f), 0, escort.player);
            break;
        case 20: escort.run = true; break;
        case 26: escort.run = false; break;
        case 31: me.groupQuestEvent(escort.player, quest); break;
        case 33: me.sayText(12_191, escort.player); break; // "Thank you for saving my life and bringing me back ..."
        case 34:
            me.sayText(12_190, escort.player); // "Captain Helios, I've been rescued from the Amani Catacombs. ..."
            if (const h = me.creatureNearby(helios, 40))
                me.sayAs(h, 12_193, me.self); // "Lilatha, get someone to look at those injuries. ..."
            break;
        default: break;
        }
    }

    void on(ref CreatureContext me, const ref Died e) { escort.fail(me); }
}

unittest
{
    import dmangos.content.testhost : Driven;

    auto lilatha = Driven!(dmangos.content.ghostlands).make("npc_ranger_lilatha");
    lilatha.host.pathLength = 33;
    lilatha.raise(Spawned());
    assert(lilatha.host.did("stand 8"));
    lilatha.raise(QuestAccepted(lilatha.host.player, 9212));
    assert(lilatha.host.did("text 15894") && lilatha.host.did("faction 250"));
    lilatha.walk();
    assert(lilatha.host.did("summon 16342") && lilatha.host.did("group event 9212"));
    assert(lilatha.host.did("text 12190") && lilatha.host.did("text 12191"));
    assert(RangerLilatha.pointNumber(28) == 29 && RangerLilatha.pointNumber(29) == 31);

    // Killed on her way, the quest is lost.
    auto slain = Driven!(dmangos.content.ghostlands).make("npc_ranger_lilatha");
    slain.host.pathLength = 33;
    slain.raise(QuestAccepted(slain.host.player, 9212));
    slain.raise(Died());
    assert(slain.host.did("fail 9212"));
}
