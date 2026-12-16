/**
 * Riding the Red Rocket: the torpedoes at Venture Bay's dock, fuelled with Element 115 and steered into the other
 * side's lumber ship.
 * The seeking pulse (49331, 49332) reaches a ship's marker within its range; the marker answers (49257 the
 * Alliance's, 49372 the Horde's), the torpedo goes off and its rider has the credit. Its fuse burns 40 seconds.
 */
module dmangos.content.grizzlyhills_warhead;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint rocketAlliance = 12_437, rocketHorde = 12_432, element115 = 37_664;
    private enum uint fuse = 49_107, riderFuse = 49_181, seeking = 49_331, seekingMine = 49_332, detonate = 49_250;
    private enum uint allianceShip = 27_688, hordeShip = 27_702;
    private enum uint allianceShipHit = 49_257, hordeShipHit = 49_372;
    private enum uint allianceShipCredit = 49_340, hordeShipCredit = 49_510;
    private enum uint parachute = 66_154;

    // The rider is their target, where the data says the caster's master; the creature's own aura seeks.
    immutable SpellRule[] spellRules = [
        SpellRule(riderFuse, explicitTargetEffects: 1),
        SpellRule(allianceShipCredit, explicitTargetEffects: 1),
        SpellRule(hordeShipCredit, explicitTargetEffects: 1),
        SpellRule(detonate, explicitTargetEffects: 1),
        SpellRule(seeking, pulsesOnCreature: true),
    ];

    @creature("npc_wrath_rocket_propelled_warhead")
    struct PropelledWarhead
    {
        enum Step : ubyte { watchWater, burnOut }
        Schedule!Step steps;
        EntityRef rider;
        bool launched, spent;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            rider = EntityRef.init;
            launched = spent = false;
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.scriptedCharm(on: true);
        }

        private bool mayRide(ref CreatureContext me, EntityRef player)
        {
            return !rider && !spent && me.itemCount(player, element115)
                && (me.questStatus(player, rocketAlliance) == QuestProgress.incomplete
                    || me.questStatus(player, rocketHorde) == QuestProgress.incomplete);
        }

        void on(ref CreatureContext me, const ref SpellClicked e)
        {
            if (!mayRide(me, e.player))
                me.consume();
        }

        void on(ref CreatureContext me, const ref VehiclePassengerChanged e)
        {
            if (e.boarded && !rider && !spent)
            {
                rider = e.player;
                me.takeItem(rider, element115); // the ride's reagent
                me.castSelf(fuse, triggered: true);
                me.castSpell(riderFuse, rider, triggered: true);
                me.castSelf(seeking, triggered: true);
                steps.every(Step.watchWater, 500.msecs);
                steps.after(Step.burnOut, 40.seconds);
            }
            else if (!e.boarded && e.player == rider)
            {
                steps.clear();
                me.removeAura(rider, riderFuse);
                me.removeAura(me.self, seeking);
                spent = true;
                me.despawn(500);
            }
        }

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (!rider || spent || (e.spell != allianceShipHit && e.spell != hordeShipHit))
                return;
            me.castSpell(e.spell == allianceShipHit ? allianceShipCredit : hordeShipCredit, rider, triggered: true);
            explode(me);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.burnOut)
                explode(me);
            else if (me.inWater)
                launched = true;
            else if (launched) // driven ashore or out of the water
                explode(me);
        }

        private void explode(ref CreatureContext me)
        {
            if (spent)
                return;
            spent = true;
            steps.clear();
            me.castSpell(detonate, rider, triggered: true);
            me.despawn(2_000);
        }
    }

    /// The rider is thrown clear of the blast.
    @spell("spell_wrath_warhead_detonate") @spellIds(detonate)
    struct WarheadDetonate
    {
        private enum float thrown = 15, throwSpeed = 20;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            import std.math : cos, sin;

            if (e.effect != 0 || spell.vehicleOf(e.target) != e.caster)
                return;
            spell.consume();
            Location back = spell.location(e.caster);
            back.x -= thrown * cos(back.orientation);
            back.y -= thrown * sin(back.orientation);
            spell.castSpell(e.target, parachute, e.target);
            spell.leapFromVehicle(e.target, back, throwSpeed);
        }
    }

    /// A lumber ship's marker, found by a seeking torpedo, says whose ship it is.
    @creature("npc_wrath_venture_bay_lumberboat")
    struct Lumberboat
    {
        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell == seekingMine)
                me.castSpell(me.self.entry == allianceShip ? allianceShipHit : hordeShipHit, e.caster, triggered: true);
        }
    }
}
