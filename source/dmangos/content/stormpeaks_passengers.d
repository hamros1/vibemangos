/// Creatures that ride or carry: Brunnhildar's prisoners and the drakes that bring them home, the Hyldsmeet Drakeriders and Gymer's storm clouds.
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

    /// Cold Hearted: over the Valley of Ancient Winters the Freed Proto-Drake turns for home by itself, sets its riders
    /// down in Brunnhildar Village and is free.
    @creature("npc_wrath_freed_proto_drake")
    struct FreedProtoDrake
    {
        private enum uint flight = 55_034, summonLiberated = 55_073, liberated = 29_734;
        private enum uint valley = 4437, homeward = 29_709_001; // `AreaTable`; `waypoint_path`
        private enum uint smellsFreedom = 32_956; // The proto-drake smells freedom and flies homeward!
        enum Step : ubyte { look, setDown }
        Schedule!Step steps;
        private bool flyingHome;
        private uint point;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.scriptedCharm(on: true); // (its script goes on while the rider steers)
            me.castSelf(flight, triggered: true);
            steps.every(Step.look, 2.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            const rider = me.passengerIn(me.self, 0);
            if (step == Step.setDown)
                return setDown(me, rider);
            if (!rider.isPlayer || me.areaId != valley)
                return;
            steps.cancel(Step.look);
            me.sayText(smellsFreedom, rider);
            flyingHome = true;
            flyOn(me);
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (!flyingHome || e.point != point)
                return;
            ++point;
            flyOn(me);
        }

        void on(ref CreatureContext me, const ref VehiclePassengerChanged e)
        {
            if (!e.boarded && e.seat == 0)
                me.despawn(5_000);
        }

        private void flyOn(ref CreatureContext me)
        {
            Waypoint next;
            if (me.waypointOf(homeward, point, next))
                return me.moveNow(next.at, point, run: true);
            flyingHome = false;
            steps.after(Step.setDown, 2.seconds);
        }

        private void setDown(ref CreatureContext me, EntityRef rider)
        {
            if (!rider.isPlayer)
                return;
            foreach (ubyte seat; 1 .. 4)
            {
                const prisoner = me.passengerIn(me.self, seat);
                if (!prisoner)
                    continue;
                me.killCredit(rider, liberated);
                me.castAs(prisoner, summonLiberated, prisoner, triggered: true);
                me.leaveVehicle(prisoner);
            }
            me.killCredit(rider, me.self.entry);
            me.leaveVehicle(rider);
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
