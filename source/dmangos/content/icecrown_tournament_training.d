/// The aspirants' mounts and the three Argent Tournament training targets.
module dmangos.content.icecrown_tournament_training;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint meleeTarget = 33_229, rangedTarget = 33_243, chargeTarget = 33_272;
    private enum uint thrust = 62_544, shieldButton = 62_575, shieldImpact = 62_626;
    private enum uint chargeButton = 62_960, chargeImpact = 62_874, counterattack = 62_709;
    private enum uint rangedDefend = 62_719, chargeDefend = 64_100, vulnerable = 62_665;
    private enum uint meleeCredit = 33_341, rangedCredit = 33_339, chargeCredit = 33_340;
    private enum uint summonHawkstrider = 63_791, summonSteed = 63_792, summonCharger = 63_663, ride = 63_151;
    private enum uint onTournamentMount = 63_034;

    immutable SpellRule[] spellRules = [SpellRule(summonHawkstrider, summonsWildCreature: true),
        SpellRule(summonSteed, summonsWildCreature: true), SpellRule(summonCharger, summonsWildCreature: true)];

    @creature("npc_wrath_argent_tournament_riding_mount")
    struct TournamentMount
    {
        void on(ref CreatureContext me, const ref VehiclePassengerChanged e)
        {
            if (e.seat != 0)
                return;
            if (e.boarded)
                me.castAs(e.player, onTournamentMount, e.player, triggered: true);
            else
            {
                me.removeAura(e.player, onTournamentMount);
                if (me.owner == e.player)
                    me.despawn(5_000);
            }
        }
    }

    @spell("spell_wrath_tournament_stabled_mount") @spellIds(summonHawkstrider, summonSteed, summonCharger)
    struct StabledMount
    {
        private bool canRide(ref SpellContext spell, EntityRef player)
        {
            if (!player.isPlayer || spell.vehicleOf(player))
                return false;
            enum ubyte mainHand = 15;
            const lance = spell.equippedItem(player, mainHand);
            return lance == 46_069 || lance == 46_070 || lance == 46_106;
        }

        void on(ref SpellContext spell, const ref CastChecked e)
        {
            if (!canRide(spell, e.caster))
                spell.refuse(CastRefusal.badTargets);
        }

        void on(ref SpellContext spell, const ref SummonMade e)
        {
            if (canRide(spell, e.caster))
                spell.castSpell(e.caster, ride, e.summon);
            if (spell.vehicleOf(e.caster) != e.summon)
                spell.despawn(e.summon);
        }
    }

    @spell("spell_wrath_tournament_shield_breaker") @spellIds(shieldButton)
    struct ShieldBreaker
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect == 0 && (e.target.entry == rangedTarget || e.target.entry == chargeTarget))
            {
                spell.consume();
                spell.castSpell(e.caster, shieldImpact, e.target);
            }
        }
    }

    @spell("spell_wrath_tournament_training_charge") @spellIds(chargeButton)
    struct TrainingCharge
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect == 0 && e.target.entry == chargeTarget)
            {
                spell.consume();
                spell.castSpell(e.caster, chargeImpact, e.target);
            }
        }
    }

    @creature("npc_wrath_argent_jousting_practice_targets")
    struct PracticeTarget
    {
        enum Step : ubyte { restoreDefend, restoreHealth }
        Schedule!Step sequence;
        uint shield;
        ubyte maximum;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.unitFlags(UnitFlag.stunned);
            me.deathPrevention(on: true);
            if (me.self.entry == rangedTarget)
            {
                shield = rangedDefend;
                maximum = 3;
            }
            else if (me.self.entry == chargeTarget)
            {
                shield = chargeDefend;
                maximum = 1;
            }
            if (shield)
                restoreDefend(me, maximum);
        }

        void on(ref CreatureContext me, const ref Damaged e) { sequence.after(Step.restoreHealth, 100.msecs); }

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            const player = e.caster.isPlayer ? e.caster : me.passengerIn(e.caster, 0);
            if (!player.isPlayer || !me.vehicleOf(player))
                return;
            if (me.self.entry == meleeTarget && e.spell == thrust)
            {
                me.killCredit(player, meleeCredit);
                me.castSpell(counterattack, me.vehicleOf(player), triggered: true);
            }
            else if (shield && e.spell == shieldImpact)
            {
                const stacks = me.auraStacks(me.self, shield);
                if (stacks)
                {
                    restoreDefend(me, stacks - 1);
                    if (stacks == 1)
                        me.castSelf(vulnerable, triggered: true);
                }
                else if (me.self.entry == rangedTarget)
                    me.killCredit(player, rangedCredit);
                sequence.after(Step.restoreDefend, 7.seconds);
            }
            else if (me.self.entry == chargeTarget && e.spell == chargeImpact && !me.hasAura(me.self, shield))
                me.killCredit(player, chargeCredit);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.restoreHealth)
            {
                me.setOwnHealth(me.maxHealth());
                return;
            }
            me.removeAura(me.self, vulnerable);
            restoreDefend(me, maximum);
        }

        private void restoreDefend(ref CreatureContext me, uint stacks)
        {
            me.removeAura(me.self, shield);
            foreach (layer; 0 .. stacks)
                me.castSelf(shield, triggered: true);
        }
    }
}
