/// The Gunship Battle's player-controlled deck cannons and their heat and freeze spells.
module dmangos.content.icecrowncannons;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint blastAlliance = 69_399, blastHorde = 70_172;
    private enum uint incinerateAlliance = 70_174, incinerateHorde = 69_401;
    private enum uint heatDrain = 69_470, overheat = 69_487, freeze = 69_705, rideCannon = 70_510;

    immutable SpellRule[] spellRules = [
        SpellRule(incinerateAlliance, paysVehicleEnergy: true),
        SpellRule(incinerateHorde, paysVehicleEnergy: true),
    ];

    @creature("npc_wrath_icecrown_gunship_cannon")
    struct GunshipCannon
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.combatMovement(on: false);
            me.rooted(on: true);
            me.setPower(me.self, Power.energy, 0);
            me.castSelf(heatDrain, triggered: true);
        }
    }

    @spell("spell_icecrown_cannon_shot")
    @spellIds(blastAlliance, blastHorde, incinerateAlliance, incinerateHorde)
    struct CannonShot
    {
        void on(ref SpellContext s, const ref CastChecked e)
        {
            if (s.hasAura(e.caster, overheat) || s.hasAura(e.caster, freeze))
                s.refuse();
        }

        void on(ref SpellContext s, const ref SpellFinished e)
        {
            const capacity = s.maxPower(e.caster, Power.energy);
            if (capacity <= 0)
                return;
            if (s.spellId == incinerateAlliance || s.spellId == incinerateHorde)
                s.setPower(e.caster, Power.energy, 0);
            else if (s.power(e.caster, Power.energy) >= capacity)
                s.castSpell(e.caster, overheat, e.caster);
        }
    }

    @spell("spell_icecrown_incinerating_blast_damage")
    @spellIds(69_402, 70_175)
    struct IncineratingBlastDamage
    {
        void on(ref SpellContext s, const ref EffectDamage e)
        {
            if (e.effect == 1)
            {
                import std.algorithm.comparison : max;

                const extraHeat = max(0, s.power(e.caster, Power.energy));
                s.setAmount(e.value + extraHeat * extraHeat * 8);
            }
        }
    }

    @spell("spell_icecrown_cannon_vent_heat")
    @spellIds(heatDrain, overheat)
    struct VentHeat
    {
        void on(ref SpellContext s, const ref AuraTicked e)
        {
            import std.algorithm.comparison : max;

            if (e.effect || (s.spellId == heatDrain && s.hasAura(e.target, overheat)))
                return;
            const released = s.spellId == overheat ? 10 : 1;
            s.setPower(e.target, Power.energy, max(0, s.power(e.target, Power.energy) - released));
        }
    }

    @spell("spell_icecrown_cannon_below_zero")
    @spellIds(freeze)
    struct BelowZero
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (e.target.entry != 36_838 && e.target.entry != 36_839)
                s.exclude();
        }

        void on(ref SpellContext s, const ref AuraApplied e)
        {
            s.removeAura(e.target, rideCannon); // Removing Control Vehicle puts its rider out.
        }
    }

    @spell("spell_icecrown_ride_cannon")
    @spellIds(rideCannon)
    struct RideCannon
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (s.hasAura(e.target, freeze))
                s.exclude();
        }
    }
}
