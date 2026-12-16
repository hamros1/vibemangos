/**
 * Ouro of the Temple of Ahn'Qiraj (map 531), his spawner, mounds and scarabs; the copy's side of his fight is in
 * `dmangos.content.templeofahnqiraj`.
 */
module dmangos.content.templeofahnqiraj_ouro;

import core.time : Duration;

import dmangos.scripting;
import dmangos.scripting.encounter : between, retry, where;
import dmangos.content.templeofahnqiraj;

/**
 * Ouro: comes out of the sand where his spawner is disturbed; Sweep, Sand Blast (forgetting those hit),
 * boulders at those out of reach; every ninety seconds (or when nobody stands by him) he burrows, mounds
 * of dirt chasing his foes, and surfaces under one of them; berserk below a fifth.
 */
@creature("boss_ouro")
struct Ouro
{
    enum : uint
    {
        doubleAttack = 18_941,
        sweep = 26_103,
        sandBlast = 26_102,
        boulder = 26_616,
        berserk = 26_615,
        birth = 26_586,
        groundRupture = 26_100,
        submergeVisual = 26_063,
    }
    enum Step : ubyte { emerge, attack, submerge, boulder, sandBlast, sweep, doubleAttack, noMelee, resurface }
    Schedule!Step steps;
    bool enraged, under;
    byte rangeChecks = -1;
    ubyte noMeleeCount;
    EntityRef[5] mounds;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.rooted(on: true);
        me.combatMovement(on: false);
        me.melee(on: false);
        steps.after(Step.emerge, 300.msecs); // before his fight begins: the copy saves him with it
        me.zoneCombat();
    }

    /// The copy saves him with his fight, as his phase or his timers change (a worker's crash resumes him there).
    private void checkpointMe(ref CreatureContext me)
    {
        me.signalDungeon(Aq40Signal.saveOuro);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.signalDungeon(Aq40Encounter.ouro, EncounterState.inProgress);
    }

    private void fightSteps(ref CreatureContext me)
    {
        if (!enraged) // berserk (a poison's work, perhaps, while he was under), he burrows no more
        {
            steps.after(Step.submerge, 90.seconds);
            steps.after(Step.noMelee, 2.seconds);
        }
        steps.after(Step.sandBlast, 25.seconds);
        steps.after(Step.sweep, 20.seconds);
        steps.after(Step.doubleAttack, between(me, 1000, 10_000));
        steps.after(Step.boulder, 1.seconds);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!enraged && e.after < 20 && me.castSelf(berserk) == ActionResult.ok)
        {
            enraged = true;
            steps.cancel(Step.submerge);
            steps.cancel(Step.noMelee);
            checkpointMe(me);
        }
    }

    /// Down into the sand: his mounds chase his foes; he comes up under one of them.
    private void burrow(ref CreatureContext me)
    {
        if (me.castSelf(submergeVisual) != ActionResult.ok)
            return;
        under = true;
        me.melee(on: false);
        me.unitFlags(UnitFlag.uninteractible, set: true);
        foreach (s; [Step.submerge, Step.noMelee, Step.sandBlast, Step.sweep, Step.boulder])
            steps.cancel(s);
        foreach (ref m; mounds)
            m = me.summon(npcDirtMound, me.location, 30_000, me.selectTarget(Pick.random, PickFilter.player));
        steps.after(Step.resurface, 30.seconds);
        checkpointMe(me);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.emerge:
            me.castSelf(birth);
            steps.after(Step.attack, 4.seconds);
            checkpointMe(me);
            break;
        case Step.attack:
            me.melee(on: true);
            me.unitFlags(UnitFlag.uninteractible, set: false);
            if (const target = me.selectTarget(Pick.nearest))
            {
                me.attack(target);
                me.castSpell(groundRupture, target);
            }
            fightSteps(me);
            checkpointMe(me);
            break;
        case Step.resurface:
            // Up under one of those his mounds chased.
            under = false;
            foreach (ref m; mounds)
                if (m)
                {
                    me.despawn(m);
                    m = EntityRef.init;
                }
            if (const prey = me.selectTarget(Pick.random, PickFilter.player))
                me.teleport(where(me, prey));
            me.resetThreat();
            steps.after(Step.emerge, 0.msecs);
            checkpointMe(me);
            break;
        case Step.submerge:
            burrow(me);
            break;
        case Step.sandBlast:
            if (me.castSelf(sandBlast) == ActionResult.ok)
            {
                if (const v = me.victim)
                    me.modifyThreat(v, -100);
                steps.after(step, 25.seconds);
            }
            else
                steps.after(step, retry);
            break;
        case Step.sweep:
            steps.after(step, me.castSelf(sweep) == ActionResult.ok ? 20.seconds : retry);
            break;
        case Step.doubleAttack:
            steps.after(step, me.castSelf(doubleAttack) == ActionResult.ok ? between(me, 7000, 13_000) : retry);
            break;
        case Step.boulder:
            uint next = 500;
            if (me.selectTarget(Pick.topThreat, PickFilter.inMelee))
                rangeChecks = -1;
            else if (++rangeChecks > 1)
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    if (me.castSpell(boulder, target) == ActionResult.ok)
                        next = 2500;
            steps.after(step, next.msecs);
            break;
        case Step.noMelee:
            if (me.selectTarget(Pick.topThreat, PickFilter.inMelee))
                noMeleeCount = 0;
            else if (++noMeleeCount >= 10)
            {
                noMeleeCount = 0;
                burrow(me);
                break;
            }
            steps.after(step, 1.seconds);
            break;
        }
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        steps.clear();
        foreach (ref m; mounds)
            if (m)
            {
                me.despawn(m);
                m = EntityRef.init;
            }
        me.signalDungeon(Aq40Encounter.ouro, EncounterState.failed);
        EntityRef[1] spawner;
        if (me.creaturesNearby(npcOuroSpawner, 100, spawner[]))
            me.signal(spawner[0], Aq40Signal.ouroGone);
        me.despawn();
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        steps.clear();
        me.signalDungeon(Aq40Encounter.ouro, EncounterState.done);
    }
}

/// The Ouro Spawner: the sand where Ouro sleeps. Disturbed, it brings him up and is still while he lives.
@creature("npc_ouro_spawner")
struct OuroSpawner
{
    bool summoned;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.combatMovement(on: false);
        me.melee(on: false);
    }

    /// A living player within 50 yards disturbs the sand (CMaNGOS's `MoveInLineOfSight`): the world data makes
    /// it one no player can strike, so coming near is the only way to begin his fight.
    void on(ref CreatureContext me, const ref UnitInSight e)
    {
        if (e.unit.isPlayer && me.alive(e.unit) && me.distanceTo(e.unit) <= 50)
            wake(me);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        wake(me);
    }

    private void wake(ref CreatureContext me)
    {
        if (summoned || me.askDungeon(Aq40Encounter.ouro) == EncounterState.done)
            return;
        summoned = true;
        me.summon(npcOuro, me.location);
        me.reactState(Reaction.passive);
        me.unitFlags(UnitFlag.uninteractible, set: true);
        me.evade();
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != Aq40Signal.ouroGone)
            return;
        summoned = false;
        me.reactState(Reaction.aggressive);
        me.unitFlags(UnitFlag.uninteractible, set: false);
    }
}

/// A Dirt Mound of Ouro's: chases one player after another while he is under the sand.
@creature("npc_ouro_mound")
struct OuroMound
{
    enum uint dirtmoundPassive = 26_092;
    enum Step : ubyte { pick }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        if (!me.hasAura(me.self, dirtmoundPassive))
            me.castSelf(dirtmoundPassive, triggered: true);
        steps.after(Step.pick, 1.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        me.zoneCombat();
        me.resetThreat();
        if (const target = me.selectTarget(Pick.random, PickFilter.player))
        {
            me.addThreat(target, 1_000_000);
            me.attack(target);
        }
        steps.after(step, between(me, 5000, 10_000));
    }

    void on(ref CreatureContext me, const ref Evaded e)
    {
        me.despawn(1000);
    }
}

/// An Ouro Scarab: waits a moment, then goes for someone at random.
@creature("npc_ouro_scarab")
struct OuroScarab
{
    enum Step : ubyte { attack }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.defensive);
        steps.after(Step.attack, 4.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        me.reactState(Reaction.aggressive);
        me.zoneCombat();
        if (const target = me.selectTarget(Pick.random))
        {
            me.addThreat(target, 1_000_000);
            me.attack(target);
        }
    }

    void on(ref CreatureContext me, const ref Evaded e)
    {
        me.despawn(1000);
    }
}

/// The Ouro Trigger: still and passive (Ouro's resurfacing is his own script's here).
@creature("npc_ouro_trigger")
struct OuroTrigger
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
    }
}
