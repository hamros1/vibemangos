/// A creature that lives by the database's rules (`creature_rule`, `dmangos.scripting.rulebook`): its every event goes
/// to them. For what Northrend's creatures do that a few rules say (TrinityCore's `smart_scripts`).
module dmangos.content.ruledriven;

import dmangos.scripting;
import dmangos.scripting.objectrules : ObjectRules, runTrigger;
import dmangos.scripting.rulebook : RuleEvent;
import dmangos.scripting.ruledriven : dataSignal, RuleRunner;

@creature("rule_driven")
struct RuleDriven
{
    RuleRunner rules;

    void on(ref CreatureContext me, const ref Spawned e) { rules.begin(me); }

    void on(ref CreatureContext me, const ref Reset e)
    {
        rules.startOver(me);
        rules.raise(me, RuleEvent.reset);
        rules.raise(me, RuleEvent.reachedHome);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e) { rules.raise(me, RuleEvent.aggro, e.enemy); }
    void on(ref CreatureContext me, const ref Evaded e) { rules.raise(me, RuleEvent.evaded); }
    void on(ref CreatureContext me, const ref Died e) { rules.died(me, e.killer); }
    void on(ref CreatureContext me, const ref KilledUnit e) { rules.raise(me, RuleEvent.killed, e.victim); }
    void on(ref CreatureContext me, const ref Damaged e) { rules.raise(me, RuleEvent.damaged, e.attacker, e.amount); }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        rules.raise(me, RuleEvent.spellHit, e.caster, e.spell, e.schoolMask);
    }

    void on(ref CreatureContext me, const ref SpellHitTarget e)
    {
        rules.raise(me, RuleEvent.spellHitOther, e.target, e.spell);
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        rules.raise(me, RuleEvent.castDone, e.target, e.spell);
    }

    void on(ref CreatureContext me, const ref AuraRemoved e)
    {
        rules.raise(me, RuleEvent.auraRemoved, e.caster, e.spell);
    }
    void on(ref CreatureContext me, const ref Signal e) { rules.signalled(me, e); }
    void on(ref CreatureContext me, const ref MovementDone e) { rules.arrived(me, e.point); }

    void on(ref CreatureContext me, const ref SpellSummoned e)
    {
        rules.raise(me, RuleEvent.summonedOne, e.summoned, e.summoned.entry);
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        rules.raise(me, e.gone ? RuleEvent.summonGone : RuleEvent.summonDied, e.summoned, e.summoned.entry);
    }

    void on(ref CreatureContext me, const ref VehiclePassengerChanged e)
    {
        rules.raise(me, e.boarded ? RuleEvent.boarded : RuleEvent.unboarded, e.player, e.seat);
    }


    void on(ref CreatureContext me, const ref EmoteReceived e)
    {
        rules.raise(me, RuleEvent.emote, e.player, e.textEmote);
    }

    void on(ref CreatureContext me, const ref SpellClicked e)
    {
        if (rules.castsWhenClicked(me))
            me.consume(); // (the rule casts what `spell_click` would again)
        rules.raise(me, RuleEvent.clicked, e.player);
    }

    void on(ref CreatureContext me, const ref GossipHello e) { rules.raise(me, RuleEvent.gossipOpened, e.player); }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        rules.raise(me, RuleEvent.gossipChosen, e.player, e.menu, e.option);
    }

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        rules.raise(me, RuleEvent.questAccepted, e.player, e.quest);
    }

    void on(ref CreatureContext me, const ref QuestRewarded e)
    {
        rules.raise(me, RuleEvent.questRewarded, e.player, e.quest);
    }
}

/// A game object that lives by the database's rules (a cage, a shrine).
@gameObject("rule_driven")
struct RuleDrivenObject
{
    ObjectRules rules;

    void on(ref GameObjectContext it, const ref Spawned e) { rules.raise(it, RuleEvent.created, EntityRef.init); }
    void on(ref GameObjectContext it, const ref ObjectUsed e) { rules.raise(it, RuleEvent.objectState, e.player, 2); }
    void on(ref GameObjectContext it, const ref Looted e) { rules.raise(it, RuleEvent.objectState, e.player, 3); }

    void on(ref GameObjectContext it, const ref GossipSelect e)
    {
        rules.raise(it, RuleEvent.gossipChosen, e.player, e.menu, e.option);
    }

    void on(ref GameObjectContext it, const ref QuestAccepted e)
    {
        rules.raise(it, RuleEvent.questAccepted, e.player, e.quest);
    }

    void on(ref GameObjectContext it, const ref QuestRewarded e)
    {
        rules.raise(it, RuleEvent.questRewarded, e.player, e.quest);
    }

    void on(ref GameObjectContext it, const ref Signal e)
    {
        if ((e.id & 0xFF00_0000) == dataSignal)
            rules.raise(it, RuleEvent.dataSet, e.from, e.id - dataSignal, e.value);
    }
}

/// An area trigger that lives by the database's rules.
@areaTrigger("rule_driven")
struct RuleDrivenTrigger
{
    void on(ref AreaTriggerContext c, const ref TriggerEntered e) { runTrigger(c, e); }
}
