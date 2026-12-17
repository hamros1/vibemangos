/**
 * Razorfen Downs (map 129): the gong that calls Tuten'kash (three rings: eight Tomb Fiends, four
 * Tomb Reavers, then Tuten'kash himself, each wave to be slain before the gong rings again), and
 * Belnistrasz, who is escorted to the idol for "Extinguishing the Idol" (quest 3525) and holds a
 * ritual there for four minutes while the quilboar come in waves; his brazier, to which the quest
 * is turned in, appears when it is over.
 */
module dmangos.content.razorfendowns;

import dmangos.scripting;

/// Creatures and objects of the downs.
enum : uint
{
    tombFiend = 7349,
    tombReaver = 7351,
    tutenKash = 7355,
    belnistrasz = 8516,
    witheredBattleBoar = 7333,
    witheredQuilguard = 7329,
    geomancer = 7335,
    plaguemaw = 7356,
    gong = 148_917,
    brazier = 152_097,
}

/// The gong's event (`scripted_event_id`: event_go_tutenkash_gong).
enum uint gongEvent = 3130;

/// What the downs remember: the waves called, and whether Tuten'kash is dead (`instance.data`).
@instance("instance_razorfen_downs")
struct RazorfenDowns
{
    struct Signals
    {
        enum Tag ritualOver = tag!"razorfendowns.razorfen_downs.ritual_over";
    }

    ubyte wave;      /// waves called so far
    bool tutenKashDead;
    /// The wave under way. Not in this layout: its creatures are kept in the copy's checkpoint till slain, and each
    /// comes back into the pack as it comes back into the world (`CreatureLoaded`).
    @transient Pack!8 summoned;
    @transient EntityRef gongRef;

    /// The corridors they come from, by turns.
    static immutable Location[2] corridors = [
        Location(2484.83f, 811.11f, 43.40f, 1.67f), Location(2546.03f, 902.77f, 47.16f, 5.04f),
    ];
    static immutable uint[3] waveEntry = [tombFiend, tombReaver, tutenKash];
    static immutable ubyte[3] waveSize = [8, 4, 1];

    void on(ref InstanceContext downs, const ref ObjectLoaded e)
    {
        if (e.object.entry == gong)
        {
            gongRef = e.object;
            if (summoned.alive == 0 && !tutenKashDead)
                downs.objectFlags(e.object, 0, ObjectFlag.noInteract);
        }
    }

    void on(ref InstanceContext downs, const ref EventHappened e)
    {
        if (e.event != gongEvent || tutenKashDead || summoned.alive > 0 || wave >= waveEntry.length)
            return;
        summoned.clear();
        foreach (i; 0 .. waveSize[wave])
        {
            Location at = corridors[i % 2];
            at.x += (cast(int) downs.random(9) - 4) * 0.5f;
            at.y += (cast(int) downs.random(9) - 4) * 0.5f;
            if (const made = downs.summon(waveEntry[wave], at, 0, e.source))
            {
                summoned.add(made);
                downs.checkpointCreature(made); // a crash must not take the wave, nor the boss of the lockout
            }
        }
        ++wave;
        if (e.target)
            gongRef = e.target;
        if (gongRef)
            downs.objectFlags(gongRef, ObjectFlag.noInteract);
    }

    /// A wave under way, and Tuten'kash called and alive, come back from the checkpoint: the gong waits for them.
    /// Tuten'kash a save does not have (an older one's) the gong calls again; a wave it does not have (an older save),
    /// the gong may call the next.
    void on(ref InstanceContext downs, const ref Restored e)
    {
        if (tutenKashDead || wave == 0)
            return;
        if (downs.hasSavedCreature(waveEntry[wave - 1]))
            downs.waitForPlayer();
        else if (wave == waveEntry.length)
            wave = cast(ubyte)(waveEntry.length - 1);
    }

    /// One of the wave under way, back from the checkpoint (or brought by a handoff): in the pack again, and the gong
    /// silent till the wave is slain.
    void on(ref InstanceContext downs, const ref CreatureLoaded e)
    {
        if (!e.summoned || tutenKashDead || wave == 0 || e.creature.entry != waveEntry[wave - 1])
            return;
        if (!summoned.has(e.creature) && downs.alive(e.creature))
            summoned.add(e.creature);
        downs.checkpointCreature(e.creature);
        if (gongRef)
            downs.objectFlags(gongRef, ObjectFlag.noInteract);
    }

    /// Tuten'kash, kept by the checkpoint but not brought back: the gong may call him again.
    void on(ref InstanceContext downs, const ref CreatureEvaded e)
    {
        if (e.creature.entry == tutenKash && !tutenKashDead && !downs.alive(e.creature))
        {
            wave = cast(ubyte)(waveEntry.length - 1);
            if (gongRef)
                downs.objectFlags(gongRef, 0, ObjectFlag.noInteract);
        }
    }

    void on(ref InstanceContext downs, const ref CreatureDied e)
    {
        if (e.creature.entry == tutenKash)
            tutenKashDead = true;
        if (summoned.has(e.creature))
            downs.releaseCheckpointActor(e.creature); // slain, it stays slain
        if (summoned.died(e.creature) && summoned.allDead && !tutenKashDead && gongRef)
            downs.objectFlags(gongRef, 0, ObjectFlag.noInteract); // it may be rung again
    }

    void on(ref InstanceContext downs, const ref Signal e)
    {
        if (e.id == Signals.ritualOver)
            downs.spawnObjects(brazier, 3600);
    }
}

/// Belnistrasz: see the module documentation.
@creature("npc_belnistrasz")
struct Belnistrasz
{
    enum uint quest = 3525;
    enum : int
    {
        sayReady = -1_129_005, sayStartRitual = -1_129_006, sayAggro1 = -1_129_007, sayAggro2 = -1_129_008,
        say3Min = -1_129_009, say2Min = -1_129_010, say1Min = -1_129_011, sayFinish = -1_129_012,
    }
    enum : uint { fireball = 9053, frostNova = 11_831, idolShutdown = 12_774, idolRoomShake = 12_816 }

    /// Where the quilboar come in.
    static immutable Location[3] spawners = [
        Location(2582.79f, 954.392f, 52.4821f, 3.78736f), Location(2569.42f, 956.380f, 52.2732f, 5.42797f),
        Location(2570.62f, 942.393f, 53.7433f, 0.71558f),
    ];

    enum Step : ubyte { ritual, fireball, frostNova, watch, wave }
    Schedule!Step steps;
    Escort escort;
    ubyte ritualPhase, wavesCalled;
    bool inRitual, spoke;
    Location home; /// where he set off from

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != quest || escort.active)
            return;
        home = me.location;
        ritualPhase = 0;
        escort.start(me, e.player, quest, true);
        me.say(sayReady, e.player);
        me.setFaction(EscortFaction.neutralNeutralActive); // FACTION_ESCORT_N_NEUTRAL_ACTIVE
        steps.every(Step.watch, 1.seconds);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (escort.reached(me, e) + 1 == 24) // the database's points count from 1
        {
            escort.paused = true;
            inRitual = true;
            ritualPhase = 0;
            steps.after(Step.ritual, 1.seconds);
        }
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        if (inRitual)
        {
            if (!spoke)
                me.say(me.random(2) ? sayAggro1 : sayAggro2, e.enemy);
            spoke = true;
            return;
        }
        steps.every(Step.fireball, 1.seconds, 2500.msecs);
        steps.every(Step.frostNova, 6.seconds, 12.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.fireball:
            if (me.inCombat && !inRitual)
                me.castSpell(fireball);
            break;
        case Step.frostNova:
            if (me.inCombat && !inRitual)
                me.castSpell(frostNova);
            break;
        case Step.ritual:
            if (escort.active)
                ritual(me);
            break;
        case Step.wave:
            if (inRitual && escort.active)
                wave(me);
            break;
        case Step.watch:
            if (escort.active || me.inCombat)
                break;
            steps.cancel(Step.watch);
            if (ritualPhase <= lastPhase) // not done: abandoned
                giveUp(me);
            break;
        }
    }

    /// Left alone before the idol is shut down: the ritual stops, and he is back where he may be asked again.
    private void giveUp(ref CreatureContext me)
    {
        steps.clear();
        inRitual = spoke = false;
        me.removeAura(me.self, idolShutdown);
        me.setFaction(0);
        me.teleport(home);
        me.sendHome();
    }

    enum ubyte lastPhase = 5;

    /// One phase of the ritual; the next follows after its time (its times as seen on Classic).
    private void ritual(ref CreatureContext me)
    {
        static immutable uint[lastPhase] waitMs = [60_000, 62_000, 62_000, 61_000, 3000];
        static immutable int[lastPhase] lines = [sayStartRitual, say3Min, say2Min, say1Min, sayFinish];
        const phase = ritualPhase++;
        if (phase < lastPhase)
        {
            if (phase == 0)
            {
                me.castSelf(idolShutdown);
                wavesCalled = 0;
                wave(me);
            }
            me.say(lines[phase], phase ? me.self : EntityRef.init);
            steps.after(Step.ritual, waitMs[phase].msecs);
        }
        else if (phase == lastPhase)
        {
            inRitual = false;
            me.groupQuestEvent(escort.player, quest);
            me.signalDungeon(RazorfenDowns.Signals.ritualOver);
            me.removeAura(me.self, idolShutdown);
            me.castSelf(idolRoomShake);
            escort.paused = false;
        }
    }

    /// Quilboar at one of the spawners: seven waves 36 seconds apart, and Plaguemaw the Rotting 11 seconds after the
    /// last.
    private void wave(ref CreatureContext me)
    {
        enum ubyte waves = 7;
        const at = spawners[me.random(3)];
        if (wavesCalled++ == waves)
        {
            me.summon(plaguemaw, at, 60_000, me.self);
            return;
        }
        foreach (_; 0 .. 1 + me.random(2))
            me.summon(witheredBattleBoar, at, 60_000, me.self);
        me.summon(witheredQuilguard, at, 60_000, me.self);
        me.summon(geomancer, at, 60_000, me.self);
        steps.after(Step.wave, wavesCalled < waves ? 36.seconds : 11.seconds);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        escort.fail(me);
        inRitual = false;
        steps.clear();
    }

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.setFaction(0);
    }
}

/// The gong of Razorfen Downs (`event_go_tutenkash_gong`): the dungeon's script calls the next wave or Tuten'kash
/// (`EventHappened`); the event's own script lets it through to it.
@scriptedEvent("event_go_tutenkash_gong")
struct TutenkashGongEvent
{
    void on(ref EventContext c, const ref EventStarted e) {}
}

unittest
{
    import dmangos.content.testing;

    alias self = dmangos.content.razorfendowns;
    auto downs = runInstance!self("instance_razorfen_downs");
    const ringer = playerRef(), theGong = objectRef(gong);
    downs.raise(ObjectLoaded(theGong));
    downs.raise(EventHappened(gongEvent, ringer, theGong));
    assert(downs.host.times("summon 7349") == 8 && downs.host.done("object flags 148917 +10 -0"));
    downs.raise(EventHappened(gongEvent, ringer, theGong));
    assert(downs.host.times("summon 7349") == 8, "not while the wave lives");
    foreach (spawn; 1 .. 9)
        downs.raise(CreatureDied(creatureRef(tombFiend, 1000 + spawn)));
    assert(downs.host.done("object flags 148917 +0 -10"));
    downs.raise(EventHappened(gongEvent, ringer, theGong));
    assert(downs.host.times("summon 7351") == 4);
    foreach (spawn; 9 .. 13)
        downs.raise(CreatureDied(creatureRef(tombReaver, 1000 + spawn)));
    downs.raise(EventHappened(gongEvent, ringer, theGong));
    assert(downs.host.times("summon 7355") == 1);
    downs.raise(CreatureDied(creatureRef(tutenKash, 1013)));
    downs.raise(EventHappened(gongEvent, ringer, theGong));
    assert(downs.host.times("summon 7355") == 1 && downs.state!RazorfenDowns.tutenKashDead);

    auto bel = runCreature!self("npc_belnistrasz", belnistrasz);
    foreach (i; 0 .. 25)
        bel.host.path ~= Waypoint(Location(i, 0, 0));
    bel.raise(QuestAccepted(playerRef, Belnistrasz.quest));
    foreach (point; 0 .. 24)
    {
        bel.host.walking = false;
        bel.raise(MovementDone(point));
        bel.run(250);
    }
    assert(!bel.host.done("move 24"), "the ritual holds him at point 24");
    bel.run(252_000);
    assert(bel.host.done("say -1129006") && bel.host.times("summon 7329") == 7, "seven waves");
    assert(bel.host.done("cast 12774") && bel.host.done("say -1129012") && bel.host.done("quest event 3525"));
    assert(bel.host.done("dungeon razorfendowns.razorfen_downs.ritual_over 0") && bel.host.done("unaura 12774")
        && bel.host.done("summon 7356"));
    bel.host.walking = false;
    bel.run(500);
    assert(bel.host.done("move 24"), "and on he goes");
}
