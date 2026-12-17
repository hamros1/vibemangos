/// The ambush at New Avalon: the Scarlet Courier wonders at the Inconspicuous Tree, rides to it and finds who hides in it.
module dmangos.content.acherus_courier;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import core.time : seconds;

    @creature("npc_wrath_scarlet_courier")
    struct ScarletCourier
    {
        private enum uint tree = 191_144, horse = 14_338;
        private enum uint strangeTree = 29_413, notATree = 29_415; // broadcast texts
        private enum uint atTree = 1;
        enum Step : ubyte { wonder, find }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.mount(horse);
            steps.after(Step.wonder, 3.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (me.inCombat)
                return;
            final switch (step)
            {
            case Step.wonder:
                Location there;
                const found = me.objectNearby(tree, 40);
                if (!found || !me.locationOf(found, there))
                    return;
                me.sayText(strangeTree);
                me.moveTo(there, atTree);
                break;
            case Step.find:
                if (const hidden = me.playerNearby(15))
                    me.attack(hidden);
                break;
            }
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point == atTree)
                steps.after(Step.find, 3.seconds);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.sayText(notATree);
            me.mount(0);
        }
    }
}
