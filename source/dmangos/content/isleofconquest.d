/**
 * The Isle of Conquest's creatures and engines (3.3.5a): the two commanders, the gunships' captain at the hangar, and
 * what driving, launching and blowing up give. The battle itself is `dmangos.world.instances.isleofconquest`.
 *
 * Facts from TrinityCore 3.3.5's `isle_of_conquest.cpp` and `boss_ioc_horde_alliance.cpp`, and Spell.dbc.
 */
module dmangos.content.isleofconquest;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    /// High Commander Halford Wyrmbane and Overlord Agmar: 25 yards from their place they rage. (TrinityCore
    /// also destroys a vehicle that strikes them; not done.)
    @creature("npc_isle_commander")
    struct IsleCommander
    {
        private enum uint brutalStrike = 58_460, daggerThrow = 67_280, crushingLeap = 68_506, rage = 66_776;
        private enum float leash = 25;

        enum Step : ubyte { strike, dagger, leap, range }
        Schedule!Step steps;
        private Location post;
        private bool raging;

        void on(ref CreatureContext me, const ref Spawned e) { post = me.location; }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.strike, 5.seconds);
            steps.every(Step.dagger, 7.seconds);
            steps.after(Step.leap, 15.seconds);
            steps.every(Step.range, 1.seconds);
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            rageIf(me, false);
        }

        private void rageIf(ref CreatureContext me, bool away)
        {
            if (away == raging)
                return;
            raging = away;
            if (away)
                me.castSelf(rage, triggered: true);
            else
                me.removeAura(me.self, rage);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.strike: me.castSpell(brutalStrike); break;
            case Step.dagger:
                if (const target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
                    me.castSpell(daggerThrow, target);
                break;
            case Step.leap:
                me.castSpell(crushingLeap);
                steps.after(Step.leap, 25.seconds);
                break;
            case Step.range: rageIf(me, me.location.distanceSq(post) > leash * leash); break;
            }
        }
    }

    /// The gunship's captain comes to the hangar as it is taken, calls its side aboard, and goes.
    @creature("npc_isle_gunship_captain")
    struct IsleGunshipCaptain
    {
        private enum uint alliance = 34_960, aboardAlliance = 35_228, aboardHorde = 35_241;
        private enum uint arrive = 12_980, leave = 51_347;

        // own timers: no fight of its own; it speaks and goes.
        enum Step : ubyte { call, go }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.castSelf(arrive);
            steps.after(Step.call, 3.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.call:
                me.sayText(me.self.entry == alliance ? aboardAlliance : aboardHorde);
                me.castSelf(leave);
                steps.after(Step.go, 1.seconds);
                break;
            case Step.go: me.despawn(); break;
            }
        }
    }

    /// An engine of war: whoever drives it is credited (the Isle's driving achievements).
    @creature("npc_isle_engine")
    struct IsleEngine
    {
        void on(ref CreatureContext me, const ref VehiclePassengerChanged e)
        {
            if (e.boarded)
                me.castAs(e.player, credit(me.self.entry), e.player, triggered: true);
        }

        private static uint credit(uint entry) pure nothrow @nogc @safe
        {
            switch (entry)
            {
            case 34_775: return 68_365; // the demolisher
            case 34_793: return 68_362; // the catapult
            case 34_802, 35_273: return 68_363; // the glaive throwers
            default: return 68_364; // the siege engines
            }
        }
    }

    /// The catapult's Launch: its driver flies to the place aimed at, and lands unhurt.
    @spell("spell_isle_launch") @spellIds(66_218)
    struct IsleLaunch
    {
        // (TrinityCore's jump: 10 yards a second up, so a second and a little in the air)
        private enum uint ride = 66_245, noFallingDamage = 66_251;
        private enum float up = 10, gravity = 19.291_105_27f;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            import std.math : atan2, sqrt;

            const rider = e.caster.isPlayer ? e.caster : spell.passengerIn(e.caster, 0);
            if (e.effect != 0 || !e.aimed || !rider.isPlayer)
                return;
            const from = spell.location(rider);
            spell.consume();
            spell.castSpell(rider, noFallingDamage, rider);
            spell.removeAura(rider, ride);
            spell.knockBack(rider, atan2(e.aim.y - from.y, e.aim.x - from.x),
                sqrt(e.aim.distanceSq2d(from)) * gravity / (2 * up), up);
        }
    }
}
