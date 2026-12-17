/// Wyrmrest Temple's drake patrol and the Azure Dragonshrine objective.
module dmangos.content.dragonblight_wyrmrest;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint defending = 12_372, gossipCast = 49_213, summonDrake = 49_207, saddle = 49_256;
    private enum uint renew = 49_263, destabilize = 49_367, destabilized = 49_370, shrineCredit = 27_698;
    private enum float shrineRange = 80;
    private enum uint greet = 29_966, warning = 28_879;

    // The summon encodes its riding spell in the base points. It places one defender.
    immutable SpellRule[] spellRules = [
        SpellRule(summonDrake, summonsWildCreature: true),
        SpellRule(destabilize, pulsesOnCreature: false), // (`shrinePulse`)
    ];

    @creature("npc_wrath_wyrmrest_defender")
    struct WyrmrestDefender
    {
        enum Step : ubyte { board, rearmWarning, shrinePulse }
        Schedule!Step sequence;
        EntityRef rider, shrine;
        bool warned;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            rider = me.owner;
            if (!rider.isPlayer)
                return;
            me.reactState(Reaction.passive);
            me.npcFlags(0);
            me.flying(on: true);
            me.scriptedCharm(on: true);
            sequence.after(Step.board, 500.msecs);
        }

        void on(ref CreatureContext me, const ref GossipHello e)
        {
            me.consume();
            GossipMenu choices;
            if (!rider && me.questStatus(e.player, defending) == QuestProgress.incomplete && !me.vehicleOf(e.player))
                choices.add(GossipIcon.chat, "I am ready to defend the temple.", 1);
            me.sendGossip(e.player, choices.options.length ? 12_899 : 13_018, choices, withQuests: false);
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            me.consume();
            if (e.action == 1 && !rider && me.questStatus(e.player, defending) == QuestProgress.incomplete
                    && !me.vehicleOf(e.player))
                me.castAs(e.player, gossipCast, e.player, triggered: true);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.rearmWarning)
            {
                warned = false;
                return;
            }
            if (step == Step.shrinePulse)
            {
                if (shrine && me.vehicleOf(rider) == me.self && me.distanceTo(shrine) <= shrineRange)
                    me.castSpell(destabilized, shrine, triggered: true);
                shrine = EntityRef.init;
                return;
            }
            me.castAs(rider, saddle, me.self, triggered: true);
            if (me.vehicleOf(rider) != me.self)
                me.despawn(1000);
        }

        void on(ref CreatureContext me, const ref VehiclePassengerChanged e)
        {
            if (e.player != rider)
                return;
            if (e.boarded)
            {
                me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
                me.whisperText(greet, rider);
            }
            else
                me.despawn(5000);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!warned && rider && e.crossed(30))
            {
                warned = true;
                me.whisperText(warning, rider);
            }
        }

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell == renew && warned)
                sequence.after(Step.rearmWarning, 20.seconds);
        }

        void on(ref CreatureContext me, const ref CreatureCastFinished e)
        {
            if (e.spell != destabilize || !rider || me.vehicleOf(rider) != me.self)
                return;
            shrine = me.creatureNearby(shrineCredit, shrineRange);
            if (shrine)
                sequence.after(Step.shrinePulse, 3.seconds);
        }
    }

    @spell("spell_wrath_wyrmrest_patrol_start") @spellIds(gossipCast)
    struct WyrmrestPatrolStart
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect == 0 && e.target.isPlayer && !spell.vehicleOf(e.target))
            {
                spell.consume();
                spell.castSpell(e.target, summonDrake, e.target);
            }
        }
    }

    @spell("spell_wrath_wyrmrest_destabilized") @spellIds(destabilized)
    struct DestabilizedShrine
    {
        void on(ref SpellContext spell, const ref SpellFinished e)
        {
            if (e.target.entry == shrineCredit)
                if (const rider = spell.passengerIn(e.caster, 0))
                    if (rider.isPlayer)
                        spell.killCredit(rider, shrineCredit);
        }
    }
}
