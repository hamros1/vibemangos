/// The souls that rise about the Frozen Throne's transporter once the way to the Lich King is open.
module dmangos.content.icecrown_spire;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.icecrownlichking : throneOpen;

    /// Invisible stalkers stand in many places; those low around the spire's middle throw Soul Missiles.
    @creature("npc_wrath_invisible_stalker_float_uninteractible_largeaoi")
    struct SpireStalker
    {
        enum uint soulMissile = 72_585;
        enum float radius = 100, highest = 315;
        static immutable Location middle = Location(4357.05, 2769.42, 0);
        enum Step : ubyte { soul }
        Schedule!Step timers;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            const at = me.location;
            if (at.distanceSq2d(middle) < radius * radius && at.z < highest)
                timers.after(Step.soul, (1000 + me.random(5000)).msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (me.askDungeon(throneOpen))
                me.castSelf(soulMissile);
            timers.after(Step.soul, (5000 + me.random(2000)).msecs);
        }
    }
}
