/// Daegarn's Ring of Judgement in the Utgarde Catacombs.
module dmangos.content.howlingfjord_ring;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint defeatAtTheRing = 11_300;
    private immutable uint[4] champions = [24_213, 24_215, 24_214, 23_931];
    private immutable uint[3] protests = [22_880, 22_881, 22_882];
    private immutable Location gate = Location(838.81, -4678.06, -94.182, 3.91);
    private immutable Location ring = Location(801.88, -4721.87, -96.143, 4.65);

    @creature("npc_wrath_daegarn")
    struct Daegarn
    {
        enum Step : ubyte { protest, enter, loose, watch }
        Schedule!Step sequence;
        EntityRef challenger, fighter;
        ubyte round;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            sequence.every(Step.protest, 20.seconds, 40.seconds);
        }

        void on(ref CreatureContext me, const ref QuestAccepted e)
        {
            if (e.quest == defeatAtTheRing)
                begin(e.player);
        }

        void on(ref CreatureContext me, const ref GossipHello e)
        {
            if (challenger || me.questStatus(e.player, defeatAtTheRing) != QuestProgress.incomplete)
                return;
            me.consume();
            GossipMenu menu;
            menu.add(GossipIcon.chat, "I am ready to fight at the Ring of Judgement.", 1);
            me.sendGossip(e.player, 0, menu, withQuests: true);
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            if (e.action == 1 && me.questStatus(e.player, defeatAtTheRing) == QuestProgress.incomplete)
            {
                me.consume();
                begin(e.player);
            }
        }

        private void begin(EntityRef player)
        {
            if (challenger)
                return;
            challenger = player;
            round = 0;
            sequence.cancel(Step.protest);
            sequence.after(Step.enter, 1500.msecs);
            sequence.every(Step.watch, 12.seconds, 6.seconds);
        }

        private void finish(ref CreatureContext me)
        {
            sequence.clear();
            if (fighter)
                me.despawn(fighter);
            fighter = challenger = EntityRef.init;
            sequence.every(Step.protest, 20.seconds, 40.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.protest:
                me.sayText(protests[me.random(protests.length)]);
                break;
            case Step.enter:
                fighter = me.summon(champions[round], gate, 70_000);
                if (fighter)
                {
                    me.moveCreature(fighter, ring, 1, run: true);
                    sequence.after(Step.loose, 11.seconds);
                }
                else
                    finish(me);
                break;
            case Step.loose:
                if (fighter && me.alive(challenger))
                    me.attack(fighter, challenger);
                break;
            case Step.watch:
                if (!me.alive(challenger) || me.distanceTo(challenger) > 125
                    || me.questStatus(challenger, defeatAtTheRing) != QuestProgress.incomplete)
                    finish(me);
                break;
            }
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            if (!fighter || e.summoned != fighter)
                return;
            fighter = EntityRef.init;
            sequence.cancel(Step.loose);
            if (e.gone || ++round == champions.length)
                finish(me);
            else
                sequence.after(Step.enter, 2500.msecs);
        }
    }
}
