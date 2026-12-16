/**
 * Quests of the Borean Tundra's open country: the robots and mechagnomes of the pools (Master and Servant, Re-Cursive,
 * Souls of the Decursed, Weakness to Lightning), Farmer Torp's kodos (Bring 'Em Back Alive) and the Alliance deserters
 * (Coward Delivery... Under 30 Minutes or it's Free). Timing and lines as TrinityCore has them.
 */
module dmangos.content.boreantundra_wilds;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_questspells : checkTarget;

    // -------------------------------------------------------------------
    // Tools for the dead machines
    // -------------------------------------------------------------------

    /// What a tool makes of a dead machine: what the player summons in its place, and what it counts as.
    private struct Salvage
    {
        uint tool, machine, summons, credit;
    }

    private enum uint injection = 45_980, soulcatcher = 46_485, screwdriver = 46_023;
    private enum uint mechagnome = 25_814, survivor = 25_773, freedSoul = 26_096, reprogrammed = 25_815;
    private immutable Salvage[] salvages = [
        Salvage(injection, mechagnome, 46_022, survivor),
        Salvage(soulcatcher, mechagnome, 0, freedSoul),
        Salvage(screwdriver, 25_752, 46_063, reprogrammed),
        Salvage(screwdriver, 25_753, 46_068, reprogrammed),
        Salvage(screwdriver, 25_758, 46_058, reprogrammed),
        Salvage(screwdriver, 25_792, 46_066, reprogrammed),
        Salvage(screwdriver, 25_793, 46_034, reprogrammed),
    ];

    @spell("spell_wrath_machine_salvage") @spellIds(injection, soulcatcher, screwdriver)
    struct MachineSalvage
    {
        void on(ref SpellContext it, const ref CastChecked e)
        {
            checkTarget(it, e);
            if (it.usedBy(e.target, it.spellId))
                it.refuse();
        }

        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            foreach (const ref s; salvages)
            {
                if (s.tool != it.spellId || s.machine != e.target.entry || it.usedBy(e.target, s.tool))
                    continue;
                it.markUsed(e.target, s.tool);
                if (s.summons)
                    it.castSpell(e.caster, s.summons, e.caster);
                it.killCredit(e.caster, s.credit);
                it.despawn(e.target);
            }
        }
    }

    /// A gnome of flesh and blood again: a word, and the transmatter takes it home.
    @creature("npc_wrath_fizzcrank_survivor")
    struct FizzcrankSurvivor
    {
        enum uint transmatter = 34_427, firstLine = 24_967, lines = 8;
        enum Step : ubyte { speak, vanish, gone }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e) { steps.after(Step.speak, 2.seconds); }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.speak:
                me.sayText(firstLine + me.random(lines), me.owner);
                steps.after(Step.vanish, 4.seconds);
                break;
            case Step.vanish:
                me.castSelf(transmatter);
                steps.after(Step.gone, 2.seconds);
                break;
            case Step.gone:
                me.despawn();
                break;
            }
        }
    }

    // -------------------------------------------------------------------
    // Weakness to Lightning
    // -------------------------------------------------------------------

    private enum uint creditFromPet = 46_444, cancelPower = 46_446, questComplete = 46_550;
    private enum uint powerOnRobot = 46_432, powerOnPlayer = 46_424;

    /// The robots' own spells count the kill for a player; a pet that killed one has its master told, and the power of
    /// the storm leaves a robot that gave up the fight and a player whose quest is done.
    @spell("spell_wrath_weakness_to_lightning") @spellIds(creditFromPet, cancelPower, questComplete)
    struct WeaknessToLightning
    {
        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            if (it.spellId == cancelPower)
                it.removeAura(e.caster, powerOnRobot);
            else if (it.spellId == questComplete)
                it.removeAura(e.target, powerOnPlayer);
            else if (e.target.isCreature)
                it.castSpell(e.target, e.value, e.target);
        }
    }

    // -------------------------------------------------------------------
    // Bring 'Em Back Alive
    // -------------------------------------------------------------------

    private enum uint deliverKodo = 45_877, kodoDelivered = 48_203, deliveredLine = 48_204;

    @spell("spell_wrath_deliver_kodo") @spellIds(deliverKodo, deliveredLine)
    struct DeliverKodo
    {
        static immutable uint[5] lines = [24_881, 24_882, 26_284, 26_285, 26_286];

        void on(ref SpellContext it, const ref EffectHit e)
        {
            if (it.spellId == deliveredLine)
                it.say(e.caster, lines[it.random(lines.length)]);
            else if (e.effect == 0)
                it.castSpell(e.caster, kodoDelivered, it.ownerOf(e.caster));
            it.consume();
        }
    }

    /// A sick kodo lies down until somebody puts the snaffle on it; delivered, it lets its rider off and goes.
    @creature("npc_wrath_infected_kodo")
    struct InfectedKodo
    {
        enum uint infection = 45_771, ejectPassengers = 50_630, cured = 24_885;

        void on(ref CreatureContext me, const ref EnteredCombat e) { me.standState(StandState.stand); }

        void on(ref CreatureContext me, const ref VehiclePassengerChanged e)
        {
            me.unitFlags(UnitFlag.immuneToNpc, set: !e.boarded);
            if (!e.boarded || !me.hasAura(me.self, infection))
                return;
            me.standState(StandState.stand);
            me.removeAura(me.self, infection);
            me.sayText(cured);
        }

        void on(ref CreatureContext me, const ref CreatureCastFinished e)
        {
            if (e.spell != deliverKodo)
                return;
            me.castSelf(ejectPassengers, triggered: true);
            me.despawn(500);
        }
    }

    // -------------------------------------------------------------------
    // Coward Delivery... Under 30 Minutes or it's Free
    // -------------------------------------------------------------------

    private enum uint flareGun = 45_958, escorting = 45_957, deserterDelivered = 45_981;
    private enum uint deserter = 25_761, callOfficer = 45_956;
    private enum float escortRange = 10; // of the aura the deserter wears (Escorting Alliance Deserter)

    /// The flare brings the officer only to one whose deserter is near.
    @spell("spell_wrath_signal_alliance") @spellIds(flareGun)
    struct SignalAlliance
    {
        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            if (e.effect != 0)
                return;
            EntityRef[16] near;
            foreach (who; near[0 .. it.creaturesNearby(e.caster, deserter, escortRange, near)])
                if (it.ownerOf(who) == e.caster)
                {
                    it.castSpell(e.caster, callOfficer, e.caster);
                    return;
                }
        }
    }

    @creature("npc_wrath_alliance_deserter")
    struct AllianceDeserter
    {
        enum Step : ubyte { mark }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e) { steps.after(Step.mark, 500.msecs); }

        void on(ref CreatureContext me, Step step)
        {
            me.castSelf(escorting, triggered: true);
            me.follow(me.owner);
        }
    }

    @creature("npc_wrath_valiance_keep_officer")
    struct ValianceKeepOfficer
    {
        enum uint takesHim = 24_966;
        enum Step : ubyte { speak, take }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e) { steps.after(Step.speak, 5.seconds); }

        void on(ref CreatureContext me, Step step)
        {
            const captor = me.owner;
            if (step == Step.speak)
            {
                me.face(captor);
                me.sayText(takesHim, captor);
                steps.after(Step.take, 5.seconds);
                return;
            }
            me.castSpell(deserterDelivered, captor, triggered: true);
            EntityRef[8] near;
            foreach (who; near[0 .. me.creaturesNearby(deserter, 60, near)])
                if (me.ownerOf(who) == captor)
                    me.despawn(who);
            me.despawn(15_000);
        }
    }
}
