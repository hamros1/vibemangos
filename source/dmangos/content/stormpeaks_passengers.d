/// Creatures that ride: Brunnhildar's prisoners, the Hyldsmeet Drakeriders and Gymer's storm clouds.
module dmangos.content.stormpeaks_passengers;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    /// Cold Hearted: a prisoner whose ice a Freed Proto-Drake breaks climbs on and rides to Brunnhildar Village.
    @creature("npc_wrath_brunnhildar_prisoner")
    struct BrunnhildarPrisoner
    {
        enum uint icyImprisonment = 54_894, iceShard = 55_046, shardImpact = 55_047;
        enum Step : ubyte { ride }
        Schedule!Step timers;
        EntityRef drake;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(icyImprisonment, triggered: true);
        }

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell != iceShard || drake || me.boardVehicle(e.caster) != ActionResult.ok)
                return;
            drake = e.caster;
            me.removeAura(me.self, icyImprisonment);
            me.castSelf(shardImpact, triggered: true);
            timers.every(Step.ride, 1.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            Location at;
            if (me.locationOf(drake, at) && me.alive(drake) && me.vehicleOf(me.self) == drake)
                return;
            timers.clear();
            me.despawn();
        }
    }

    /// The Drakkensryd: the drake, friendly to all, never evades; a new rider takes the place of the fallen one.
    @creature("npc_wrath_hyldsmeet_proto_drake")
    struct HyldsmeetProtoDrake
    {
        enum uint drakerider = 29_694;
        enum Step : ubyte { newRider }
        Schedule!Step timers;

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            if (e.summoned.entry == drakerider && !timers.pending(Step.newRider))
                timers.after(Step.newRider, 300.seconds);
        }

        void on(ref CreatureContext me, Step step) { me.refillVehicleAccessories(me.self); }
    }

    /// The Storm King's Vengeance: a cloud Gymer grabs spends itself in Healing Winds for him.
    @creature("npc_wrath_storm_cloud")
    struct StormCloud
    {
        enum uint cloudVisual = 55_708, gymersGrab = 55_516, healingWinds = 55_549;

        void on(ref CreatureContext me, const ref Spawned e) { me.castSelf(cloudVisual, triggered: true); }

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell == gymersGrab && me.boardVehicle(e.caster) == ActionResult.ok)
                me.castSpell(healingWinds, e.caster, triggered: true); // (its third effect kills the cloud)
        }
    }
}
