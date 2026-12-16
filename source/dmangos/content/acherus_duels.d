/// Death's Challenge, the practice duels in Death's Breach and Acherus.
module dmangos.content.acherus_duels;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint challengeQuest = 12_733, challengeSpell = 52_996, victory = 52_994, grovel = 7267;
    private enum uint flag = 191_126, duelFaction = 14;
    private immutable uint[8] answers = [29_262, 29_263, 29_264, 29_265, 29_266, 29_267, 29_268, 29_270];

    @creature("npc_wrath_death_knight_initiate")
    struct DeathsChallenge
    {
        enum Step : ubyte { start, check, mend, recover }
        Schedule!Step sequence;
        EntityRef challenger;
        uint incidentalDamage;
        bool dueling;

        void on(ref CreatureContext me, const ref Spawned e) { reset(me); }
        void on(ref CreatureContext me, const ref Reset e) { reset(me); }

        private void reset(ref CreatureContext me)
        {
            sequence.clear();
            challenger = EntityRef.init;
            incidentalDamage = 0;
            dueling = false;
            me.setFaction(0);
            me.deathPrevention(on: true);
            me.melee(on: true);
            me.reactState(Reaction.defensive);
            me.removeAura(me.self, grovel);
            me.setOwnHealth(me.maxHealth());
        }

        void on(ref CreatureContext me, const ref GossipHello e)
        {
            me.consume();
            GossipMenu choices;
            if (!challenger && !me.inCombat && me.questStatus(e.player, challengeQuest) == QuestProgress.incomplete)
                choices.add(GossipIcon.chat, "I challenge you to a duel.", 1);
            me.sendGossip(e.player, 13_433, choices);
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            if (e.action != 1 || challenger || me.inCombat
                    || me.questStatus(e.player, challengeQuest) != QuestProgress.incomplete)
                return;
            me.consume();
            challenger = e.player;
            me.face(challenger);
            me.castAs(challenger, challengeSpell, me.self, triggered: true);
            me.sayText(answers[me.random(answers.length)], challenger);
            me.summonObject(flag, me.location, 35);
            sequence.after(Step.start, 5.seconds);
            sequence.every(Step.check, 6.seconds, 1.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!dueling)
                return;
            if (e.attacker != challenger)
            {
                const health = me.healthOf(me.self);
                incidentalDamage += e.amount < health ? e.amount : health - 1;
                sequence.after(Step.mend, 100.msecs);
                return;
            }
            if (e.after <= 1)
                settle(me, winner: true);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.start:
                if (!me.alive(challenger) || me.distanceTo(challenger) > 25)
                    return reset(me);
                dueling = true;
                me.setFaction(duelFaction);
                me.attack(challenger);
                break;
            case Step.check:
                if (!me.alive(challenger) || me.distanceTo(challenger) > 35)
                    me.evade();
                else if (me.healthPercentOf(challenger) < 10)
                    settle(me, winner: false);
                break;
            case Step.mend:
                me.setOwnHealth(me.healthOf(me.self) + incidentalDamage);
                incidentalDamage = 0;
                if (dueling && me.victim != challenger)
                    me.attack(challenger);
                break;
            case Step.recover:
                me.evade();
                break;
            }
        }

        private void settle(ref CreatureContext me, bool winner)
        {
            sequence.clear();
            dueling = false;
            me.melee(on: false);
            me.setFaction(0);
            if (winner)
            {
                me.castAs(challenger, victory, challenger, triggered: true);
                me.castSelf(grovel, triggered: true);
            }
            else
                me.castAs(challenger, grovel, challenger, triggered: true);
            sequence.after(Step.recover, 5.seconds);
        }
    }
}
