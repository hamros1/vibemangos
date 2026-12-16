/// Thrusting Hodir's Spear: the fight on a Wild Wyrm's back and in its jaws.
module dmangos.content.stormpeaks_wyrm;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint spearOfHodir = 56_671, playerMount = 56_672, fightOnBack = 56_673, fightInJaws = 60_863;
    private enum uint grip = 56_689, grabOn = 60_533, thrustSpear = 56_690, mightyThrust = 60_586;
    private enum uint clawWarning = 56_705, clawSwipe = 60_776, dodgeClaws = 56_704;
    private enum uint jawsOfDeath = 56_692, jawsBite = 60_864, flyVisual = 60_865;
    private enum uint pryJaws = 56_706, fatalStrike = 60_587, fatalDamage = 60_881, fallingVisual = 55_795;
    private enum uint killCreditBunny = 30_415;
    private enum uint firstGrip = 50, weakGrip = 15, firmGrip = 30;

    immutable SpellRule[] spellRules = [SpellRule(jawsOfDeath, pulsesOnCreature: true)];

    private enum Tag gripLost = tag!"stormpeaks.wyrm_grip_lost", gripWeak = tag!"stormpeaks.wyrm_grip_weak",
        gripFirm = tag!"stormpeaks.wyrm_grip_firm", strikeMissed = tag!"stormpeaks.wyrm_strike_missed";

    // The climb out of the Valley of Ancient Winters and back, over and over (TrinityCore 3.3.5's path).
    private immutable Location[5] flight = [Location(7323.30, -2434.53, 785.04), Location(7335.60, -2376.98, 812.44),
        Location(7325.24, -2359.83, 825.42), Location(7238.40, -2307.87, 926.41), Location(7441.65, -1691.34, 1315.96)];

    @creature("npc_wrath_wild_wyrm")
    struct WildWyrm
    {
        enum Phase : ubyte { free, coming, back, jaws, falling }
        enum Step : ubyte { watch, claw, strike, land }
        enum uint approachPoint = 1, flightPoint = 10;
        enum uint sayClaw = 32_763, sayDodged = 32_794, sayJaws = 32_813, sayGrip = 32_784, sayMissed = 32_795;

        // own timers: they run while its rider fights it, not in a fight of its own
        Schedule!Step timers;
        EntityRef rider;
        Phase phase;
        ubyte leg;
        bool warned;

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell != spearOfHodir || phase != Phase.free || !e.caster.isPlayer)
                return;
            rider = e.caster;
            phase = Phase.coming;
            me.setHealthPercent(100);
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.combatMovement(on: false);
            me.scriptedCharm(on: true);
            me.resetThreat();
            me.unitFlags(UnitFlag.immuneToPlayer);
            me.flying(on: true);
            timers.every(Step.watch, 500.msecs);
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if ((phase == Phase.back || phase == Phase.jaws) && e.point >= flightPoint)
            {
                leg = cast(ubyte)((leg + 1) % flight.length);
                flyOn(me);
            }
        }

        void on(ref CreatureContext me, const ref VehiclePassengerChanged e)
        {
            if (e.player != rider)
                return;
            if (e.boarded && phase == Phase.coming)
            {
                phase = Phase.back;
                me.deathPrevention(on: true);
                me.castSelf(grip, triggered: true);
                timers.every(Step.claw, 5.seconds);
                leg = 0;
                flyOn(me);
            }
            else if (e.boarded && phase == Phase.jaws)
            {
                me.castSelf(flyVisual, triggered: true); // its script gives the rider the jaws' spells
                me.castSelf(jawsOfDeath, triggered: true);
            }
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (phase != Phase.back && phase != Phase.jaws)
                return;
            if (e.id == gripLost && phase == Phase.back)
                giveUp(me);
            else if (e.id == gripWeak && !warned)
            {
                warned = true;
                me.sayText(sayGrip, rider);
            }
            else if (e.id == gripFirm)
                warned = false;
            else if (e.id == strikeMissed)
                me.sayText(sayMissed, rider);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.watch:
                watch(me);
                break;
            case Step.claw:
                me.sayText(sayClaw, rider);
                me.castSelf(clawWarning, triggered: true);
                timers.after(Step.strike, 1500.msecs);
                break;
            case Step.strike:
                if (me.hasAura(rider, dodgeClaws))
                    me.sayText(sayDodged, rider);
                else
                    me.castSpell(clawSwipe, rider, triggered: true);
                break;
            case Step.land:
                if (me.moving)
                    break;
                timers.clear();
                throwOff(me);
                me.deathPrevention(on: false);
                me.die();
                break;
            }
        }

        private void watch(ref CreatureContext me)
        {
            const aboard = me.vehicleOf(rider) == me.self;
            if (!me.alive(rider) || (phase == Phase.coming ? me.distanceTo(rider) > 150 : !aboard))
                giveUp(me);
            else if (phase == Phase.coming)
                fetchRider(me);
            else if (me.healthOf(me.self) <= 1)
                fall(me);
            else if (phase == Phase.back && me.healthPercent < 25)
                seize(me);
        }

        // It leaves the fight the spear began, flies to the rider, and pulls the rider up.
        private void fetchRider(ref CreatureContext me)
        {
            enum float reach = 8;
            Location at;
            if (me.distanceTo(rider) > reach && me.locationOf(rider, at))
                me.moveNow(at, approachPoint);
            else if (!me.hasAura(rider, playerMount))
                me.castSpell(playerMount, rider, triggered: true);
        }

        private void flyOn(ref CreatureContext me)
        {
            me.moveNow(flight[leg], flightPoint + leg);
        }

        private void seize(ref CreatureContext me)
        {
            phase = Phase.jaws;
            timers.cancel(Step.claw);
            timers.cancel(Step.strike);
            me.removeAura(me.self, grip);
            me.sayText(sayJaws, rider);
            me.removeAura(me.self, fightOnBack);
            me.castAs(rider, fightInJaws, me.self, triggered: true);
        }

        private void fall(ref CreatureContext me)
        {
            phase = Phase.falling;
            timers.clear();
            endFight(me);
            me.killCredit(rider, killCreditBunny);
            me.castSelf(fallingVisual, triggered: true);
            me.flying(on: false);
            timers.every(Step.land, 200.msecs);
        }

        private void endFight(ref CreatureContext me)
        {
            static immutable uint[5] fightAuras = [grip, clawWarning, jawsOfDeath, flyVisual, pryJaws];
            foreach (spell; fightAuras)
                me.removeAura(me.self, spell);
        }

        private void throwOff(ref CreatureContext me)
        {
            me.removeAura(me.self, fightOnBack);
            me.removeAura(me.self, fightInJaws);
        }

        private void giveUp(ref CreatureContext me)
        {
            phase = Phase.free;
            timers.clear();
            endFight(me);
            throwOff(me);
            rider = EntityRef.init;
            warned = false;
            me.deathPrevention(on: false);
            me.scriptedCharm(on: false);
            me.unitFlags(UnitFlag.immuneToPlayer, set: false);
            me.combatMovement(on: true);
            me.melee(on: true);
            me.reactState(Reaction.aggressive);
            if (me.inCombat)
                me.evade();
            else
                me.sendHome();
        }
    }

    /// The rider, pulled towards the wyrm, climbs on as the pull ends.
    @spell("spell_wrath_wyrm_player_mount") @spellIds(playerMount)
    struct MountWyrm
    {
        void on(ref SpellContext spell, const ref AuraEnded e)
        {
            if (e.effect == 0 && e.expired && e.target.isPlayer)
                spell.castSpell(e.target, fightOnBack, e.caster);
        }
    }

    /// The hold on the wyrm's back, 50 strong, slips faster the longer the ride: one a tick for fifteen ticks, then
    /// two and three, then four and five (TrinityCore 3.3.5, from sniffs).
    @spell("spell_wrath_wyrm_grip") @spellIds(grip)
    struct Grip
    {
        void on(ref SpellContext spell, const ref AuraApplied e)
        {
            if (e.effect == 0)
                spell.setAuraStacks(e.target, grip, firstGrip);
        }

        void on(ref SpellContext spell, const ref AuraTicked e)
        {
            const before = e.tick ? e.tick - 1 : 0;
            const round = before / 15;
            const slips = round == 0 ? 1 : round * 2 + (before % 15 >= 7 ? 1 : 0);
            loosen(spell, e.target, slips);
        }
    }

    /// Takes `slips` off the rider's grip on `wyrm`, and tells the wyrm how it holds.
    private void loosen(ref SpellContext spell, EntityRef wyrm, uint slips)
    {
        const held = spell.auraStacks(wyrm, grip);
        if (!held)
            return;
        if (held <= slips)
        {
            spell.signal(wyrm, gripLost);
            return;
        }
        spell.setAuraStacks(wyrm, grip, held - slips);
        if (held - slips < weakGrip)
            spell.signal(wyrm, gripWeak);
        else if (held - slips > firmGrip)
            spell.signal(wyrm, gripFirm);
    }

    @spell("spell_wrath_wyrm_grab_on") @spellIds(grabOn)
    struct GrabOn
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect != 0)
                return;
            spell.consume();
            if (const held = spell.auraStacks(e.caster, grip))
                spell.setAuraStacks(e.caster, grip, held + e.value);
        }
    }

    @spell("spell_wrath_wyrm_thrust") @spellIds(thrustSpear, mightyThrust)
    struct SpearThrust
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect != 1)
                return;
            spell.consume();
            loosen(spell, e.caster, spell.spellId == mightyThrust ? 15 : 5);
        }
    }

    /// The claws and the jaws hurt by a share of the rider's most health.
    @spell("spell_wrath_wyrm_health_share") @spellIds(clawSwipe, jawsBite)
    struct HealthShare
    {
        void on(ref SpellContext spell, const ref EffectDamage e)
        {
            if (e.effect == 0)
                spell.setAmount(cast(int)(cast(ulong) spell.maxHealth(e.target) * e.value / 100));
        }
    }

    /// In the jaws the rider pries them open and strikes down the throat: control set 1.
    @spell("spell_wrath_wyrm_jaws_bar") @spellIds(flyVisual)
    struct JawsBar
    {
        void on(ref SpellContext spell, const ref AuraApplied e)
        {
            if (e.effect == 0)
                spell.possessSpellSet(e.target, 1);
        }
    }

    /// Fatal Strike lands as far as the jaws are pried open: 5% for each Pry Jaws Open.
    @spell("spell_wrath_wyrm_fatal_strike") @spellIds(fatalStrike)
    struct FatalStrike
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            enum uint chancePerPry = 5;
            if (e.effect != 0)
                return;
            spell.consume();
            if (spell.random(100) < spell.auraStacks(e.caster, pryJaws) * chancePerPry)
                spell.castSpell(e.caster, fatalDamage, e.caster);
            else
                spell.signal(e.caster, strikeMissed);
        }
    }
}
