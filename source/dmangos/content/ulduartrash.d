/// The Storm Tempered Keepers before the Assembly of Iron: two who fight as one.
module dmangos.content.ulduartrash;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.encounter : between;

static if (isWotlk)
{
    private enum uint[2] keepers = [33_699, 33_722];
    private enum uint chargedSphere = 33_715;
    private enum uint forkedLightning = 63_541, summonSphere = 63_527, sphereGlow = 63_537, supercharged = 63_528;
    private enum uint separationAnxiety = 63_539, vengefulSurge = 63_630;

    /**
     * Each keeper lends the other power by a Charged Sphere that drifts over to him, grows strong when the other is
     * pulled more than seventy yards away, and stronger yet for good when he dies.
     */
    @creature("npc_wrath_storm_tempered_keeper")
    struct StormTemperedKeeper
    {
        // own timers: what he casts goes by where the other keeper is.
        enum Step : ubyte { lightning, sphere, watch }
        Schedule!Step steps;
        EntityRef buddy;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            buddy = me.creatureNearby(me.self.entry == keepers[0] ? keepers[1] : keepers[0], 20);
            if (buddy && me.alive(buddy))
                me.attack(buddy, e.enemy);
            steps.after(Step.lightning, between(me, 5000, 10_000));
            if (buddy)
            {
                steps.after(Step.sphere, between(me, 10_000, 30_000));
                steps.after(Step.watch, 1.seconds);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            if (me.casting)
            {
                steps.after(step, 500.msecs);
                return;
            }
            final switch (step)
            {
            case Step.lightning:
                me.castSpell(forkedLightning);
                steps.after(step, between(me, 10_000, 15_000));
                break;
            case Step.sphere:
                me.castSelf(summonSphere);
                steps.after(step, between(me, 20_000, 35_000));
                break;
            case Step.watch:
                if (!me.alive(buddy))
                {
                    me.castSelf(vengefulSurge);
                    steps.cancel(Step.sphere);
                    break;
                }
                const apart = me.distanceTo(buddy) > 70;
                if (apart)
                    me.castSelf(separationAnxiety);
                steps.after(step, apart ? 5.seconds : 1.seconds);
                break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            me.removeAura(me.self, vengefulSurge);
        }
    }

    /// The sphere floats to the other keeper and spends itself on him.
    @creature("npc_wrath_charged_sphere")
    struct ChargedSphere
    {
        enum Step : ubyte { reach }
        Schedule!Step steps;
        EntityRef keeper;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.castSelf(sphereGlow, triggered: true);
            steps.every(Step.reach, 500.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (!keeper)
            {
                keeper = me.creatureNearby(me.owner.entry == keepers[0] ? keepers[1] : keepers[0], 100);
                me.follow(keeper, 0, 0);
            }
            if (!me.alive(keeper))
                me.despawn();
            else if (me.distanceTo(keeper) <= 5)
            {
                me.castSpell(supercharged, keeper, triggered: true);
                steps.clear();
                me.despawn(1000);
            }
        }
    }
}
