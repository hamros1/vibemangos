/**
 * Eversong Woods and Silvermoon City: Kelerun Bloodmourn's trial and its Harbinger ("The Second Trial", 9686);
 * Apprentice Mirveda's unexpected result ("Unexpected Results", 8488); the Infused Crystal's defense ("Powering our
 * Defenses", 8490); the dragonhawk hatchlings' hopping about their nest; the Silvermoon guardians' turn.
 *
 * Facts from CMaNGOS-tbc's `eversong_woods.cpp` and `silvermoon_city.cpp` (points, timers, lines), the world DB
 * (spawns, texts; its quest-start script respawns the Harbinger) and 2.4.3's Spell.dbc (each spell cast below is
 * there). Done differently: the guardians the event generator turns are those within 45 yards of it, told apart by
 * the side of the street they stand on (CMaNGOS names them by string ids, which this world DB has not).
 */
module dmangos.content.eversong;

import dmangos.scripting;
import std.math : cos, sin, PI;

/// Kelerun's trial begun: the Harbinger of the Second Trial was used.
private enum Tag trialUsed = tag!"eversong.trial_used";

/**
 * Kelerun Bloodmourn: the quest taken, the player has a minute to use the Harbinger; then his four champions come
 * and fight the player one by one, 15 seconds apart, each with his words; the four slain, the trial is passed. The
 * player dead or gone more than 100 yards, it ends and the champions go.
 */
@creature("npc_kelerun_bloodmourn")
struct KelerunBloodmourn
{
    enum uint quest = 9686;
    static immutable uint[4] champions = [17_809, 17_810, 17_811, 17_812]; // Bloodwrath, Lightrend, Swiftblade, ...
    static immutable int[4] calls = [
        -1_000_319, // "Let the trial begin! Bloodwrath, attack!"
        -1_000_320, // "Champion Lightrend, make me proud!"
        -1_000_321, // "Show this upstart how a real Blood Knight fights, Swiftblade!"
        -1_000_322, // "Show $n the meaning of pain, Sunstriker!"
    ];
    static immutable Location[4] places = [Location(10_110.667f, -6628.059f, 4.100f, 2.708f),
        Location(10_093.919f, -6634.340f, 4.098f, 1.106f), Location(10_087.565f, -6617.282f, 4.098f, 5.887f),
        Location(10_104.807f, -6611.145f, 4.101f, 4.265f)];

    // own timers: the minute to use the Harbinger, the champions' 15 seconds, the look at the player each 2.5.
    enum Step : ubyte { timeOut, engage, check }
    Schedule!Step steps;
    EntityRef player;
    EntityRef[4] summoned;
    ubyte fought; /// the champions slain
    bool running, challengersCame;

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != quest || running)
            return;
        running = true;
        player = e.player;
        me.npcFlags(0);
        steps.after(Step.timeOut, 60.seconds);
        steps.every(Step.check, 2500.msecs);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != trialUsed || !running || challengersCame)
            return;
        challengersCame = true;
        foreach (i, entry; champions)
            if ((summoned[i] = me.summon(entry, places[i], 600_000)) != EntityRef.init)
                me.unitFlagsOf(summoned[i], UnitFlag.notAttackable);
        steps.after(Step.engage, 15.seconds);
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        if (!running || fought >= champions.length || e.summoned != summoned[fought] || e.gone)
            return;
        if (++fought == champions.length)
        {
            me.groupQuestEvent(player, quest);
            return end(me);
        }
        steps.after(Step.engage, 15.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.timeOut:
            if (!challengersCame)
                end(me);
            break;
        case Step.check:
            if (!me.alive(player) || me.distanceTo(player) > 100)
                end(me);
            break;
        case Step.engage:
            if (!me.alive(player))
                return end(me);
            me.say(calls[fought], player);
            me.unitFlagsOf(summoned[fought], UnitFlag.notAttackable, set: false);
            me.attack(summoned[fought], player);
            break;
        }
    }

    private void end(ref CreatureContext me)
    {
        foreach (ref c; summoned)
        {
            if (c)
                me.despawn(c, 1000);
            c = EntityRef.init;
        }
        steps.clear();
        running = challengersCame = false;
        fought = 0;
        player = EntityRef.init;
        me.restoreNpcFlags();
    }
}

/// The Harbinger of the Second Trial: used, it tells Kelerun his champions may come.
@gameObject("go_harbinger_second_trial")
struct HarbingerSecondTrial
{
    void on(ref GameObjectContext go, const ref ObjectUsed e)
    {
        if (const kelerun = go.creatureNearby(17_807, 30))
            go.signal(kelerun, trialUsed);
    }
}

/**
 * Apprentice Mirveda: the quest taken, she fights the Angershades and Gharsul her experiment brought, her Fireballs
 * at them; all three slain, the quest's event; she slain, it fails and they go.
 */
@creature("npc_apprentice_mirveda")
struct ApprenticeMirveda
{
    enum uint quest = 8488, gharsul = 15_958, angershade = 15_656;
    static immutable Ability[] abilities = [
        { label: "fireball", spell: 20_811, aim: Aim.victim, first: span(0), every: span(4000, 6000) },
    ];
    Abilities!abilities casts;
    EntityRef player;
    EntityRef[3] summoned;
    ubyte left; /// of them alive

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != quest || left)
            return;
        player = e.player;
        me.setFaction(EscortFaction.hordeNeutralActive);
        me.npcFlags(0);
        static immutable uint[3] entries = [angershade, gharsul, angershade];
        static immutable Location[3] at = [Location(8755.380f, -7131.521f, 35.310f, 3.664f),
            Location(8751.291f, -7131.166f, 35.328f, 3.817f), Location(8753.199f, -7125.975f, 35.320f, 3.926f)];
        foreach (i; 0 .. 3)
            if ((summoned[i] = me.summon(entries[i], at[i], 60_000, me.self)) != EntityRef.init)
                ++left;
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        if (!left)
            return;
        foreach (ref c; summoned)
            if (c == e.summoned)
            {
                c = EntityRef.init;
                if (--left == 0 && !e.gone && me.questStatus(player, quest) == QuestProgress.incomplete)
                    me.groupQuestEvent(player, quest);
                if (!left)
                    reset(me);
            }
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        if (left && me.questStatus(player, quest) == QuestProgress.incomplete)
            me.failQuest(player, quest);
        foreach (c; summoned)
            if (c)
                me.despawn(c);
        reset(me);
    }

    private void reset(ref CreatureContext me)
    {
        summoned[] = EntityRef.init;
        left = 0;
        player = EntityRef.init;
        me.setFaction(0);
        me.restoreNpcFlags();
    }
}

/**
 * The Infused Crystal: three Enraged Wraiths at once and three more 29 seconds on (sooner, ten seconds after the
 * first three are slain) come at it; a minute standing, it reactivates the runestone (its words), the player's
 * credit, and it goes.
 */
@creature("npc_infused_crystal")
struct InfusedCrystal
{
    enum uint wraith = 17_086;
    static immutable Location[6] places = [Location(8250.539f, -7239.028f, 139.710f, 0.898f),
        Location(8263.437f, -7181.188f, 139.410f, 5.237f), Location(8317.124f, -7210.098f, 140.106f, 3.022f),
        Location(8293.848f, -7179.062f, 138.669f, 4.153f), Location(8239.229f, -7207.673f, 139.120f, 0.061f),
        Location(8301.548f, -7247.548f, 139.974f, 1.829f)];

    // own timers: the two waves (a second, then 29 or ten after the first wave's fall), the minute it must stand.
    enum Step : ubyte { firstWave, secondWave, finish }
    Schedule!Step steps;
    ubyte slain;
    bool secondCame;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.combatMovement(on: false);
        steps.after(Step.firstWave, 1.seconds);
        steps.after(Step.finish, 60.seconds);
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        if (!e.gone && ++slain == 3 && !secondCame)
            steps.after(Step.secondWave, 10.seconds); // (the earlier of the two)
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.firstWave:
            foreach (at; places[0 .. 3])
                me.summon(wraith, at, 300_000, me.self);
            steps.after(Step.secondWave, 29.seconds);
            break;
        case Step.secondWave:
            if (secondCame)
                return;
            secondCame = true;
            foreach (at; places[3 .. 6])
                me.summon(wraith, at, 300_000, me.self);
            break;
        case Step.finish:
            me.say(-1_000_668); // "%s releases the last of its energies into the nearby runestone, ..."
            if (me.owner.isPlayer)
                me.killCredit(me.owner, 16_364);
            me.despawn(1000);
            break;
        }
    }
}

/// A dragonhawk hatchling: out of a fight it hops to a spot within two yards of its nest, 1.2 seconds after each.
@creature("npc_hatchling_movement")
struct HatchlingMovement
{
    // own timers: its pause between hops (CMaNGOS's exact 1.2 seconds).
    enum Step : ubyte { hop }
    Schedule!Step steps;
    Location nest;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        nest = me.location;
        steps.after(Step.hop, 1200.msecs);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == 1)
            steps.after(Step.hop, 1200.msecs);
    }

    void on(ref CreatureContext me, const ref Reset e) { steps.after(Step.hop, 1200.msecs); }

    void on(ref CreatureContext me, Step step)
    {
        if (me.inCombat)
            return;
        const angle = me.random(628) / 100.0f, range = me.random(200) / 100.0f;
        me.moveTo(Location(nest.x + range * cos(angle), nest.y + range * sin(angle), nest.z), 1);
    }
}

/**
 * Event Generator 001 (in Silvermoon City, at the Royal Exchange's street): every three minutes the guardians lining
 * the street, those not fighting, turn: each line toward the other, then both up the street.
 */
@creature("npc_event_generator_001")
struct EventGenerator001
{
    enum uint guardian = 16_222;
    // own timers: the guardians' turn every three minutes (the first five seconds after it came).
    enum Step : ubyte { turn }
    Schedule!Step steps;
    bool across; /// the next turn is toward the other line

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        across = false;
        steps.after(Step.turn, 5.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        EntityRef[16] found;
        foreach (g; found[0 .. me.creaturesNearby(guardian, 45, found[])])
        {
            Location at;
            if (!me.locationOf(g, at))
                continue;
            // The street's middle: the north-west line (CMaNGOS's TURN_1) on its near side.
            const northWest = 0.75f * at.x - 0.66f * at.y < 12_151;
            me.faceAngleOf(g, !across ? 4.014257f : northWest ? 5.585053f : 2.443461f);
        }
        across = !across;
        steps.after(Step.turn, 180.seconds);
    }
}

unittest
{
    import dmangos.content.testhost : Driven, creatureRef;

    // Kelerun: the quest, the Harbinger, his four champions one after another, the trial passed.
    auto kelerun = Driven!(dmangos.content.eversong).make("npc_kelerun_bloodmourn");
    kelerun.raise(QuestAccepted(kelerun.host.player, 9686));
    assert(kelerun.host.did("npc flags 0"));
    kelerun.raise(Signal(EntityRef.init, trialUsed));
    assert(kelerun.host.did("summon 17809") && kelerun.host.did("summon 17812"));
    kelerun.run(15_000);
    assert(kelerun.host.did("say -1000319") && kelerun.host.did("attack 17809 hero"));
    foreach (i; 1 .. 5)
    {
        kelerun.raise(SummonedDied(creatureRef(KelerunBloodmourn.champions[i - 1], i)));
        kelerun.run(15_000);
    }
    assert(kelerun.host.did("say -1000322") && kelerun.host.did("group event 9686"));
    assert(kelerun.host.did("npc flags back"));

    // Mirveda: her three slain, the event; the faction back.
    auto mirveda = Driven!(dmangos.content.eversong).make("npc_apprentice_mirveda");
    mirveda.raise(QuestAccepted(mirveda.host.player, 8488));
    assert(mirveda.host.did("summon 15958") && mirveda.host.did("faction 232"));
    foreach (low; 1 .. 4)
        mirveda.raise(SummonedDied(creatureRef(low == 2 ? 15_958 : 15_656, low)));
    assert(mirveda.host.did("group event 8488") && mirveda.host.did("npc flags back"));

    // The crystal: two waves and its minute.
    auto crystal = Driven!(dmangos.content.eversong).make("npc_infused_crystal");
    crystal.raise(Spawned());
    crystal.run(61_000);
    assert(crystal.host.log.length > 0 && crystal.host.did("say -1000668"));
    size_t wraiths;
    foreach (l; crystal.host.log)
        wraiths += l == "summon 17086";
    assert(wraiths == 6);
}
