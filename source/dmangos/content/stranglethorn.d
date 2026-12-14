/**
 * Stranglethorn Vale: Yenniku, the Darkspear prisoner whom the player on "Saving Yenniku" (592)
 * entrances with the Soul Gem; Colonel Kurzen's Smoke Bomb and Garrote.
 *
 * Kurzen's facts from CMaNGOS-tbc's `stranglethorn_vale.cpp` (his timers) and Spell.dbc (Smoke Bomb 8817, its
 * Stealth 8822, Garrote 8818: in 1.12 and 2.4.3).
 */
module dmangos.content.stranglethorn;

import dmangos.scripting;

/**
 * Yenniku: hit by Yenniku's Release from a player on the quest, he stops fighting and, entranced,
 * follows the Horde for a minute (his faction), then is himself again.
 */
@creature("mob_yenniku")
struct Yenniku
{
    enum uint spellYennikusRelease = 3607, questSavingYenniku = 592, factionHordeGeneric = 83;
    enum uint emoteStun = 64;

    enum Step : ubyte { awaken }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != spellYennikusRelease || !e.caster.isPlayer || steps.pending(Step.awaken))
            return;
        if (me.questStatus(e.caster, questSavingYenniku) != QuestProgress.incomplete)
            return;
        me.evade();
        me.setFaction(factionHordeGeneric);
        me.emote(emoteStun);
        steps.after(Step.awaken, 60.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        me.setFaction(0);
        me.evade();
    }
}

/// Colonel Kurzen: a Smoke Bomb each 6 to 12 seconds of his fight, and from its stealth 2 to 6 seconds on, a Garrote.
@creature("mob_colonel_kurzen")
struct ColonelKurzen
{
    enum uint smokeBomb = 8817, garrote = 8818, stealth = 8822;
    // own timers: the bomb and the garrote take turns, each starting the other's wait.
    enum Step : ubyte { bomb, garrote }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref EnteredCombat e) { bombLater(me); }
    void on(ref CreatureContext me, const ref Evaded e) { steps.clear(); }
    void on(ref CreatureContext me, const ref Died e) { steps.clear(); }

    private void bombLater(ref CreatureContext me) { steps.after(Step.bomb, (6000 + me.random(6001)).msecs); }

    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat)
            return steps.clear();
        final switch (step)
        {
        case Step.bomb:
            me.castSelf(smokeBomb);
            steps.after(Step.garrote, (2000 + me.random(4001)).msecs);
            break;
        case Step.garrote:
            if (me.hasAura(me.self, stealth) && me.victim)
                me.castSpell(garrote, me.victim);
            bombLater(me);
            break;
        }
    }
}

unittest
{
    import dmangos.content.testhost : Driven;

    auto y = Driven!(dmangos.content.stranglethorn).make("mob_yenniku");
    y.host.fighting = true;
    y.raise(SpellHit(y.host.player, 3607));
    assert(y.host.did("evade") && y.host.faction == 83);
    y.tick(60_000);
    assert(y.host.faction == 0);

    auto kurzen = Driven!(dmangos.content.stranglethorn).make("mob_colonel_kurzen");
    kurzen.host.fighting = true;
    kurzen.raise(EnteredCombat(kurzen.host.player));
    kurzen.tick(18_000);
    assert(kurzen.host.did("cast 8817"));
}
