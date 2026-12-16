/**
 * Zangarmarsh: the Stormcrow Amulet's flight ("As the Crow Flies", 9718); Coosh'coosh's Lightning Bolt ("Crackin'
 * Some Skulls", 10009); Fhwoor's run for the Ark of Ssslith ("Fhwoor Smash!", 9729); the Frostbite of the naga's
 * Freezing Circle.
 *
 * Facts from CMaNGOS-tbc's `zangarmarsh.cpp` (its points, timers, places and lines), the world DB and 2.4.3's
 * Spell.dbc (each spell cast below is there). Done here, as this engine has it not: the Frostbite's turns, each
 * second of its Frostbite Rotate (its Periodic Trigger Dummy, 30023, is not in 2.4.3).
 * The Stormcrow's flight: its player unseen as it begins, a crow (17447) after, itself again at the end; Ysiel
 * Windsinger's whispers on the way (the world DB's relay 10205, its lines female ones) as CMaNGOS-tbc's; its credit
 * at the flight's end. Differently: Ysiel found within 300 yards of the player, not anywhere on the continent.
 */
module dmangos.content.zangarmarsh;

import dmangos.scripting;

/// The Stormcrow's flight's end (event 11225, at its path's last node): the quest's credit.
@scriptedEvent("event_taxi_stormcrow")
struct StormcrowFlight
{
    void on(ref EventContext c, const ref EventStarted e)
    {
        if (!e.source.isPlayer)
            return;
        c.consume();
        c.setDisplay(e.source, 0); // (a crow no more)
        if (c.questStatus(e.source, 9718) == QuestProgress.incomplete)
            c.questEvent(e.source, 9718);
    }
}

/// The Stormcrow Amulet (31606), its flight begun: its player unseen on the crow (17657), and Ysiel Windsinger's
/// whispers on the way (relay 10205); its moment over, a crow (17447) to the flight's end.
@spell("spell_stormcrow_amulet")
struct StormcrowAmulet
{
    enum uint ysiel = 17_841, unseen = 17_657, crow = 17_447;

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect != 1)
            return;
        it.setDisplay(e.caster, unseen);
        EntityRef[1] found;
        if (it.creaturesNearby(e.caster, ysiel, 300, found[]))
            it.relay(found[0], 10_205, e.caster);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 1)
            it.setDisplay(e.caster, crow);
    }
}

/// Coosh'coosh: turned on the player by the debt asked of him (the world DB's gossip script); Lightning Bolt.
@creature("npc_cooshcoosh")
struct CooshCoosh
{
    static immutable Ability[] abilities = [
        { label: "lightningBolt", spell: 9532, aim: Aim.victim, first: span(2000), every: span(5000) },
    ];
    Abilities!abilities casts;

    void on(ref CreatureContext me, const ref Reset e) { me.setFaction(Faction.friendly); } // (his own again)
}

/// Fhwoor: runs with the player for the Ark of Ssslith, through two ambushes (the second with Ssslith, whom he
/// waits for), and home.
@creature("npc_fhwoor")
struct Fhwoor
{
    enum uint quest = 9729, enchantress = 18_088, slavedriver = 18_089, ssslith = 18_154;
    static immutable Ability[] abilities = [
        { label: "stomp", spell: 31_277, aim: Aim.self, first: span(3000, 7000), every: span(9000, 15_000) },
        { label: "thundershock", spell: 31_964, aim: Aim.self, first: span(7000, 11_000),
          every: span(15_000, 20_000) },
    ];
    Abilities!abilities casts;
    Escort escort = { despawnAfterMs: 1000 };

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != quest || escort.active)
            return;
        me.say(-1_000_995, e.player); // "Fhwoor go now, $n. Get ark, come back."
        me.setFaction(EscortFaction.hordeNeutralActive);
        escort.start(me, e.player, e.quest, run: true);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        switch (escort.reached(me, e) + 1)
        {
        case 25: me.say(-1_000_996); break; // "Take moment... get ready."
        case 26:
            me.say(-1_000_997); // "We go!"
            escort.run = false;
            break;
        case 47:
            me.summon(enchantress, Location(526.12f, 8136.96f, 21.64f, 0.57f), 60_000);
            me.summon(slavedriver, Location(524.09f, 8138.67f, 21.49f, 0.58f), 60_000);
            me.summon(slavedriver, Location(526.93f, 8133.88f, 21.56f, 0.58f), 60_000);
            break;
        case 71:
            me.say(-1_000_998); // "Uh oh..."
            me.summon(ssslith, Location(162.91f, 8192.08f, 22.55f, 5.98f), 60_000, me.self);
            me.summon(enchantress, Location(162.34f, 8193.99f, 22.85f, 5.98f), 60_000, me.self);
            me.summon(slavedriver, Location(163.07f, 8187.04f, 22.71f, 0.10f), 60_000, me.self);
            escort.paused = true;
            break;
        case 72:
            me.say(-1_000_999); // "Ha ha, squishy naga!"
            escort.run = true;
            break;
        case 93: escort.run = false; break;
        case 94:
            me.say(-1_001_000); // "Fhwoor do good!"
            me.groupQuestEvent(escort.player, quest);
            break;
        default: break;
        }
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        if (e.summoned.entry == ssslith)
            escort.paused = false;
    }

    void on(ref CreatureContext me, const ref Died e) { escort.fail(me); }
}

/// The Frostbite: its rune (Frostbite Rotate); each second a sixth of a turn and its Frost Rings, before and
/// behind, three times; then its Freezing Circle, and it goes.
@creature("npc_frostbite")
struct Frostbite
{
    // own timers: Frostbite Rotate's seconds (its Periodic Trigger Dummy, 30023, not in 2.4.3).
    enum Step : ubyte { tick }
    Schedule!Step steps;
    ubyte tick;
    float facing = 0;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
        me.castSelf(34_748, triggered: true); // Frostbite Rotate
        Location here;
        if (me.locationOf(me.self, here))
            facing = here.orientation;
        steps.after(Step.tick, 1.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        import std.math : PI;

        if (tick < 3)
        {
            facing += PI / 3;
            if (facing > 2 * PI)
                facing -= 2 * PI;
            me.faceAngle(facing);
            me.castSelf(34_740, triggered: true); // Frost Ring (before)
            me.castSelf(34_746, triggered: true); // Frost Ring (behind)
        }
        else if (tick == 3)
            me.castSelf(34_779, triggered: true); // Freezing Circle
        else
            return me.despawn();
        ++tick;
        steps.after(Step.tick, 1.seconds);
    }
}
