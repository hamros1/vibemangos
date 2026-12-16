/// The Horn of the Frostbrood and the Vanquisher's quest-only vehicle abilities.
module dmangos.content.acherus_frostbrood;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint endToAllThings = 12_779, vanquisher = 28_670;
    private enum uint summonVanquisher = 53_173, mountVanquisher = 52_196;
    private enum uint devour = 53_110, grabbed = 53_111;

    // This vehicle summon encodes a ride spell in the amount field.
    immutable SpellRule[] spellRules = [SpellRule(summonVanquisher, summonsWildCreature: true)];

    @spell("spell_wrath_acherus_frostbrood") @spellIds(summonVanquisher)
    struct Caller
    {
        private bool canRide(ref SpellContext spell, EntityRef player)
        {
            return player.isPlayer && !spell.vehicleOf(player)
                && spell.questStatus(player, endToAllThings) == QuestProgress.incomplete;
        }

        void on(ref SpellContext spell, const ref CastChecked e)
        {
            if (!canRide(spell, e.caster))
                spell.refuse(CastRefusal.badTargets);
        }

        void on(ref SpellContext spell, const ref SummonMade e)
        {
            if (canRide(spell, e.caster))
                spell.castSpell(e.caster, mountVanquisher, e.summon);
            if (spell.vehicleOf(e.caster) != e.summon)
                spell.despawn(e.summon);
        }
    }

    @creature("npc_wrath_acherus_frostbrood")
    struct Vanquisher
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.melee(on: false);
            me.reactState(Reaction.passive);
            me.scriptedCharm(on: true);
        }

        void on(ref CreatureContext me, const ref VehiclePassengerChanged e)
        {
            if (!e.boarded && e.seat == 0)
                me.despawn(5_000);
        }
    }

    @spell("spell_wrath_acherus_devour_humanoid") @spellIds(devour)
    struct DevourHumanoid
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect == 0 && e.caster.entry == vanquisher && (e.target.entry == 29_102 || e.target.entry == 29_103)
                    && spell.passengerIn(e.caster, 0).isPlayer)
            {
                spell.consume();
                spell.castSpell(e.target, grabbed, e.caster);
            }
        }
    }
}
