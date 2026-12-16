/// Emily's escort from the ridge to the Westfall Brigade camp.
module dmangos.content.grizzlyhills_emily;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint perilousAdventure = 12_027, rabbitEntry = 26_589, rabbitLunch = 47_184;
    private enum uint hungryWorg = 26_586, ravenousWorg = 26_590;
    private enum Tag rabbitFainted = tag!"grizzly.emily.rabbit_fainted";
    private enum Tag rabbitRecovered = tag!"grizzly.emily.rabbit_recovered";

    immutable SpellRule[] spellRules = [SpellRule(rabbitLunch, explicitTargetEffects: 1)];

    @creature("npc_wrath_emily")
    struct Emily
    {
        enum Step : ubyte { checkEscort }
        Escort escort = { despawnAfterMs: 2000, maxDistance: 65 };
        Schedule!Step sequence;
        EntityRef rabbit, wolf;

        void on(ref CreatureContext me, const ref QuestAccepted e)
        {
            if (e.quest != perilousAdventure || escort.active)
                return;
            rabbit = me.creatureNearby(rabbitEntry, 20);
            if (!rabbit)
                rabbit = me.summon(rabbitEntry, me.location, 300_000);
            if (rabbit)
                me.followOf(rabbit, me.self);
            me.sayText(25_802, e.player);
            escort.start(me, e.player, e.quest, run: true);
            sequence.every(Step.checkEscort, 2.seconds);
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            switch (escort.reached(me, e) + 1)
            {
            case 10:
                ambush(me, hungryWorg, 25_803);
                break;
            case 17:
                ambush(me, ravenousWorg, 25_806);
                break;
            case 24:
                me.sayText(26_891, escort.player);
                me.groupQuestEvent(escort.player, perilousAdventure);
                break;
            case 25:
                me.sayText(26_894, escort.player);
                break;
            default:
                break;
            }
        }

        private void ambush(ref CreatureContext me, uint entry, uint text)
        {
            me.sayText(text, escort.player);
            Location at = me.location;
            at.x += 8;
            at.y += 6;
            wolf = me.summon(entry, at, 90_000, escort.player);
            if (!wolf)
                return;
            escort.paused = true;
            if (entry == ravenousWorg && rabbit)
            {
                me.sayText(26_892, escort.player);
                me.castAs(wolf, rabbitLunch, rabbit, triggered: true);
                me.signal(rabbit, rabbitFainted);
            }
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            if (!wolf || e.summoned != wolf)
                return;
            const second = wolf.entry == ravenousWorg;
            wolf = EntityRef.init;
            if (e.gone)
            {
                escort.fail(me);
                return;
            }
            if (second && rabbit)
            {
                me.signal(rabbit, rabbitRecovered);
                me.followOf(rabbit, me.self);
            }
            me.sayText(second ? 25_810u : 25_805u, escort.player);
            escort.paused = false;
        }

        void on(ref CreatureContext me, Step step)
        {
            if (!escort.active)
                clear(me);
        }

        private void clear(ref CreatureContext me)
        {
            sequence.clear();
            if (wolf)
                me.despawn(wolf);
            if (rabbit)
            {
                me.signal(rabbit, rabbitRecovered);
                me.despawn(rabbit);
            }
            wolf = rabbit = EntityRef.init;
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            escort.fail(me);
            clear(me);
        }
    }

    @creature("npc_wrath_mr_floppy")
    struct MrFloppy
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.from.entry != 26_588)
                return;
            if (e.id == rabbitFainted)
            {
                me.follow(EntityRef.init);
                me.standState(StandState.dead);
            }
            else if (e.id == rabbitRecovered)
            {
                me.removeAura(me.self, rabbitLunch);
                me.standState(StandState.stand);
            }
        }
    }
}
