/// Hellfire Ramparts, map 543. Spell ids and effects are from build 8606, lines from broadcast_text.
/// July 2008 WoWWiki revisions 1446666, 3305863 and 2786169 describe Surge, Omor's first
/// Bane, the two landing thresholds and heroic airborne fireballs. Exact server timers and
/// flight coordinates absent from the period accounts are estimates cross-checked with ScriptDev2.
module dmangos.content.ramparts;

import core.time : Duration;
import dmangos.scripting;
import dmangos.scripting.encounter : between, retry;

private enum : uint { npcGargolmar = 17306, npcHerald = 17307, npcOmor = 17308, npcWatcher = 17309,
    npcSentry = 17517, npcNazan = 17536, npcVazruden = 17537, npcHound = 17540 }
private enum : uint { startFlight = 100, callDragon, resetFlight, heroicMode }
private enum uint immuneToPlayers = 0x100;

@instance("instance_ramparts")
struct Ramparts
{
    EncounterState gargolmar, omor, finale;
    EntityRef firstSentry;
    bool riderDead, dragonDead;
    @transient EntityRef herald, rider, omorBoss;
    @transient EntityRef[] omorPack;
    @transient bool recovering;

    void on(ref InstanceContext copy, const ref Asked e)
    {
        switch (e.id)
        {
        case heroicMode: copy.answer(copy.heroic); break;
        case npcGargolmar: copy.answer(gargolmar); break;
        case npcOmor: copy.answer(omor); break;
        case npcHerald: case npcVazruden: copy.answer(finale); break;
        default: break;
        }
    }

    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        switch (e.creature.entry)
        {
        case npcHerald:
            herald = e.creature;
            break;
        case npcVazruden:
            rider = e.creature;
            break;
        case npcOmor:
            omorBoss = e.creature;
            break;
        case npcHound:
            if (e.summoned && omor == EncounterState.inProgress)
            {
                copy.checkpointCreature(e.creature);
                omorPack ~= e.creature;
            }
            break;
        default: break;
        }
    }

    void on(ref InstanceContext copy, const ref Restored e)
    {
        if (gargolmar == EncounterState.inProgress)
            gargolmar = copy.entryKilled(npcGargolmar) ? EncounterState.done : EncounterState.failed;
        if (omor == EncounterState.inProgress)
        {
            if (copy.entryKilled(npcOmor))
                omor = EncounterState.done;
            else if (copy.hasSavedCreature(npcOmor))
            {
                recovering = true;
                copy.waitForPlayer();
            }
            else omor = EncounterState.failed;
        }
        // The airborne event starts over as a pair, including its sentries.
        if (finale == EncounterState.inProgress || firstSentry)
            resetFinale(copy);
    }

    void on(ref InstanceContext copy, const ref PlayerEntered e)
    {
        if (!recovering) return;
        recovering = false;
        if (omorBoss && copy.alive(omorBoss) && !copy.alive(copy.victimOf(omorBoss))) copy.attack(omorBoss, e.player);
        foreach (c; omorPack)
            if (copy.alive(c) && !copy.alive(copy.victimOf(c))) copy.attack(c, e.player);
    }

    private void endOmor(ref InstanceContext copy, EncounterState result)
    {
        omor = result;
        copy.releaseCheckpointActor(omorBoss);
        foreach (hound; omorPack)
        {
            copy.releaseCheckpointActor(hound);
            if (result == EncounterState.failed && copy.alive(hound)) copy.despawn(hound);
        }
        omorPack = null;
    }

    void on(ref InstanceContext copy, const ref CreatureEngaged e)
    {
        switch (e.creature.entry)
        {
        case npcOmor:
            omor = EncounterState.inProgress;
            copy.checkpointCreature(e.creature);
            break;
        case npcGargolmar:
            gargolmar = EncounterState.inProgress;
            copy.checkpoint();
            break;
        default: break;
        }
    }

    void on(ref InstanceContext copy, const ref CreatureDied e)
    {
        switch (e.creature.entry)
        {
        case npcGargolmar: gargolmar = EncounterState.done; break;
        case npcOmor: endOmor(copy, EncounterState.done); break;
        case npcHound:
            import std.algorithm.mutation : remove;
            omorPack = omorPack.remove!(h => h == e.creature);
            copy.releaseCheckpointActor(e.creature);
            break;
        case npcSentry:
            if (finale == EncounterState.inProgress || finale == EncounterState.done || firstSentry == e.creature)
                return;
            if (!firstSentry)
                firstSentry = e.creature;
            else
            {
                firstSentry = EntityRef.init;
                finale = EncounterState.inProgress;
                copy.signal(herald, startFlight);
            }
            break;
        case npcVazruden:
            if (finale != EncounterState.inProgress) return;
            riderDead = true;
            copy.signal(herald, callDragon);
            break;
        case npcHerald:
            if (finale != EncounterState.inProgress) return;
            dragonDead = true;
            break;
        default: return;
        }
        if (riderDead && dragonDead && finale == EncounterState.inProgress)
        {
            finale = EncounterState.done;
            copy.respawnObject(copy.heroic ? 185169 : 185168, 3600);
        }
        copy.checkpoint();
    }

    void on(ref InstanceContext copy, const ref Signal e)
    {
        if (e.id == callDragon && e.from == rider)
            copy.signal(herald, callDragon);
    }

    void on(ref InstanceContext copy, const ref CreatureEvaded e)
    {
        switch (e.creature.entry)
        {
        case npcGargolmar: gargolmar = EncounterState.failed; break;
        case npcOmor: endOmor(copy, EncounterState.failed); break;
        case npcSentry:
            if (!firstSentry) return;
            goto case npcHerald;
        case npcVazruden: case npcHerald:
            if (firstSentry || finale == EncounterState.inProgress) resetFinale(copy);
            return;
        default: return;
        }
        copy.checkpoint();
    }

    private void resetFinale(ref InstanceContext copy)
    {
        finale = EncounterState.failed;
        firstSentry = EntityRef.init;
        riderDead = dragonDead = false;
        if (rider && copy.alive(rider)) copy.despawn(rider);
        rider = EntityRef.init;
        copy.respawnKilled(npcSentry);
        copy.respawnKilled(npcHerald);
        if (herald && copy.alive(herald)) copy.signal(herald, resetFlight);
        copy.checkpoint();
    }
}

@creature("boss_watchkeeper_gargolmar")
struct Gargolmar
{
    enum Step : ubyte { wound, surge, overpower, retaliation }
    Schedule!Step steps;
    bool warned, called, heroic;

    void on(ref CreatureContext me, const ref UnitInSight e)
    {
        if (!warned && !me.inCombat && e.unit.isPlayer && me.distanceTo(e.unit) < 60)
        {
            warned = true;
            me.sayText(13999);
        }
    }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        heroic = me.askDungeon(heroicMode) != 0;
        me.sayText(17502 + me.random(3));
        steps.after(Step.wound, 0.msecs);
        steps.after(Step.surge, 4800.msecs);
        steps.after(Step.overpower, between(me, 3600, 14800));
    }
    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!called && e.after <= 40)
        {
            called = true;
            me.sayText(17498);
            EntityRef[2] watchers;
            foreach (watcher; watchers[0 .. me.creaturesNearby(npcWatcher, 40, watchers[])])
                me.castAs(watcher, 12039, me.self);
        }
        if (e.crossed(20)) steps.after(Step.retaliation, 0.msecs);
    }
    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat) return;
        ActionResult result;
        Duration delay;
        final switch (step)
        {
        case Step.wound:
            result = me.castSpell(heroic ? 36814 : 30641);
            delay = heroic ? 15800.msecs : between(me, 6100, 14600);
            break;
        case Step.surge:
            const target = me.selectTarget(Pick.farthest);
            result = target ? me.castSpell(34645, target) : ActionResult.notHere;
            if (result == ActionResult.ok) me.sayText(17499);
            delay = between(me, 12100, heroic ? 15700 : 25500);
            break;
        case Step.overpower:
            result = me.castSpell(32154);
            delay = between(me, 18100, 33700);
            break;
        case Step.retaliation:
            if (me.healthPercent > 20) return;
            result = me.castSelf(22857);
            delay = 30.seconds;
            break;
        }
        steps.after(step, result == ActionResult.ok ? delay : retry);
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer) me.sayText(17500 + me.random(2));
    }
    void on(ref CreatureContext me, const ref Evaded e)
    {
        steps.clear();
        called = false;
    }
}

@creature("boss_omor_the_unscarred")
struct Omor
{
    enum Step : ubyte { bolt, curse, hound, strike, whip, shield }
    Schedule!Step steps;
    bool heroic;
    EntityRef launched;
    float launchHeight;
    void on(ref CreatureContext me, const ref Spawned e) { me.combatMovement(false); }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        heroic = me.askDungeon(heroicMode) != 0;
        me.combatMovement(false);
        me.sayText(17633 + me.random(3));
        steps.after(Step.bolt, 0.msecs);
        steps.after(Step.curse, heroic ? 10.seconds : between(me, 12300, 23300));
        steps.after(Step.hound, between(me, 19600, 23100));
        steps.after(Step.strike, 25.seconds);
    }
    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (e.crossed(20)) steps.after(Step.shield, 1.seconds);
    }
    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat) return;
        ActionResult result;
        Duration delay;
        final switch (step)
        {
        case Step.bolt:
            result = me.castSpell(heroic ? 39297 : 30686);
            delay = me.inMeleeReach(me.victim) ? between(me, 6000, 10000) : between(me, 3000, 4000);
            break;
        case Step.curse:
            const target = me.selectTarget(Pick.random, PickFilter.player);
            result = target ? me.castSpell(heroic ? 37566 : 30695, target) : ActionResult.notHere;
            if (result == ActionResult.ok) me.sayText(17636);
            delay = heroic ? 15.seconds : between(me, 8000, 16000);
            break;
        case Step.hound:
            result = me.castSelf(30707);
            if (result == ActionResult.ok) me.sayText(17637);
            delay = between(me, 24100, 26900);
            break;
        case Step.strike:
            launched = me.selectTarget(Pick.topThreat, PickFilter.inMelee | PickFilter.player);
            Location at;
            result = launched && me.locationOf(launched, at) ? me.castSpell(30637, launched) : ActionResult.notHere;
            if (result == ActionResult.ok)
            {
                launchHeight = at.z;
                steps.after(Step.whip, 2500.msecs);
            }
            delay = between(me, 14000, 16000);
            break;
        case Step.whip:
            Location at;
            if (me.locationOf(launched, at) && at.z > launchHeight)
                me.castSpell(30638, launched);
            return;
        case Step.shield:
            if (me.healthPercent > 20) return;
            result = me.castSelf(31901);
            delay = 15.seconds;
            break;
        }
        steps.after(step, result == ActionResult.ok ? delay : retry);
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer) me.sayText(17631 + me.random(2));
    }
    void on(ref CreatureContext me, const ref Evaded e) { steps.clear(); }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(17630); }
}

@creature("boss_vazruden_herald")
struct Herald
{
    enum Phase : ubyte { patrol, approach, air, landing, ground }
    enum Step : ubyte { fireball, breath, roar, circle, drop }
    enum Point : uint { drop = 501, perch, ground }
    // ScriptDev2's reconstruction of the drop-off, flight circuit and landing on the platform.
    enum Location platform = Location(-1429.17f, 1749.13f, 81.26f);
    enum Location approach = Location(-1410.52f, 1740.59f, 89.06f);
    static immutable Location[3] perches = [Location(-1423.49f, 1710.40f, 103.71f),
        Location(-1375.36f, 1744.60f, 99.15f), Location(-1444.99f, 1752.96f, 98.20f)];
    Phase phase;
    Schedule!Step steps;
    uint perch;
    EntityRef airTarget;
    bool heroic;
    void on(ref CreatureContext me, const ref Spawned e)
    {
        patrol(me);
        // Both sentries can die before the Herald's cell loads.
        if (me.askDungeon(npcHerald) == EncounterState.inProgress) beginApproach(me);
    }

    private void beginApproach(ref CreatureContext me)
    {
        heroic = me.askDungeon(heroicMode) != 0;
        phase = Phase.approach;
        me.sayText(13981);
        me.moveNow(approach, Point.drop);
    }

    private void patrol(ref CreatureContext me)
    {
        phase = Phase.patrol;
        steps.clear();
        me.flying(true);
        me.reactState(Reaction.passive);
        me.combatMovement(false);
        me.melee(false);
        me.unitFlags(immuneToPlayers);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == startFlight && phase == Phase.patrol)
            beginApproach(me);
        else if (e.id == callDragon && phase == Phase.air)
            land(me);
        else if (e.id == resetFlight && phase != Phase.patrol)
        {
            me.changeEntry(heroic ? 18435 : npcHerald);
            patrol(me);
            if (me.inCombat) me.evade();
            me.walkPath();
        }
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (phase == Phase.approach && e.point == Point.drop)
            dropRider(me);
        else if (phase == Phase.air && e.point == Point.perch)
        {
            me.castSelf(30700, true);
            if (auto target = me.selectTarget(Pick.topThreat)) me.face(target);
            me.melee(true);
            // The normal rider lists Mark in creature_template_spells. His mark guides
            // the next shots while its 6-second client aura lasts. Its recast clock is unknown.
            if (!heroic)
                if (auto rider = me.creatureNearby(npcVazruden, 150))
                {
                    airTarget = me.selectTarget(Pick.random, PickFilter.player);
                    if (airTarget) me.castAs(rider, 30689, airTarget);
                }
        }
        else if (phase == Phase.landing && e.point == Point.ground)
        {
            phase = Phase.ground;
            me.flying(false);
            me.unitFlags(immuneToPlayers, false);
            me.reactState(Reaction.aggressive);
            me.combatMovement(true);
            me.melee(true);
            me.zoneCombat();
            if (auto target = me.playerNearby(150)) me.attack(target);
            steps.after(Step.fireball, between(me, 5200, 16500));
            steps.after(Step.breath, between(me, 8100, 19700));
            if (heroic) steps.after(Step.roar, 2.seconds);
        }
    }

    private void dropRider(ref CreatureContext me)
    {
        const target = me.playerNearby(150);
        // 30717 summons 17537; place the rider on the platform, below his flying mount.
        if (!target || !me.summon(npcVazruden, platform, 0, target))
        {
            steps.after(Step.drop, 1.seconds);
            return;
        }
        me.changeEntry(heroic ? 18432 : npcNazan);
        me.unitFlags(immuneToPlayers, false);
        me.combatMovement(false);
        me.melee(false);
        phase = Phase.air;
        me.reactState(Reaction.defensive);
        me.attack(target);
        me.zoneCombat();
        perch = 0;
        me.moveNow(perches[perch], Point.perch);
        steps.after(Step.circle, between(me, 25000, 35000));
        steps.after(Step.fireball, 1.seconds);
    }

    private void land(ref CreatureContext me)
    {
        phase = Phase.landing;
        me.melee(false);
        steps.clear();
        me.sayText(20472);
        me.moveNow(platform, Point.ground);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (phase == Phase.air && e.after <= 20) land(me);
    }

    void on(ref CreatureContext me, Step step)
    {
        ActionResult result;
        Duration delay;
        final switch (step)
        {
        case Step.drop: dropRider(me); return;
        case Step.circle:
            me.melee(false);
            perch = (perch + 1) % 3;
            me.moveNow(perches[perch], Point.perch);
            steps.after(step, between(me, 25000, 35000));
            return;
        case Step.fireball:
            const marked = phase == Phase.air && airTarget && me.hasAura(airTarget, 30689);
            const target = marked ? airTarget : me.selectTarget(phase == Phase.air ? Pick.random : Pick.topThreat);
            const spell = marked ? 30691 : phase == Phase.air ? (heroic ? 33794 : 33793) : (heroic ? 36920 : 34653);
            result = target ? me.castSpell(spell, target) : ActionResult.notHere;
            delay = phase == Phase.air ? (heroic ? 4.seconds : between(me, 2100, 7300)) : between(me, 7300, 13200);
            break;
        case Step.breath:
            result = me.castSpell(heroic ? 36921 : 30926);
            delay = between(me, 7300, 13200);
            if (result == ActionResult.ok && steps.remaining(Step.fireball) < 3000)
                steps.after(Step.fireball, 3.seconds);
            break;
        case Step.roar:
            result = me.castSelf(39427);
            delay = between(me, 40000, 50000);
            break;
        }
        steps.after(step, result == ActionResult.ok ? delay : retry);
    }
    void on(ref CreatureContext me, const ref Died e) { steps.clear(); }
}

@creature("boss_vazruden")
struct Vazruden
{
    enum Step : ubyte { revenge, slam }
    Schedule!Step steps;
    bool called, heroic;
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        heroic = me.askDungeon(heroicMode) != 0;
        me.sayText(17492 + me.random(3));
        me.castSelf(5301, true);
        steps.after(Step.revenge, between(me, 5500, 8400));
        // The normal template lists Shield Slam. No separate period timer is known;
        // space it between the rider's melee specials using the same repeat window.
        if (!heroic) steps.after(Step.slam, between(me, 11400, 14300));
    }
    void on(ref CreatureContext me, Step step)
    {
        if (me.inCombat)
            steps.after(step, me.castSpell(step == Step.slam ? 15655 : heroic ? 40392 : 19130) == ActionResult.ok ?
                between(me, 11400, 14300) : retry);
    }
    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!called && e.after <= 40)
        {
            called = true;
            me.signalDungeon(callDragon);
        }
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer) me.sayText(17495 + me.random(2));
    }
    void on(ref CreatureContext me, const ref Evaded e)
    {
        me.sayText(17491);
        steps.clear();
        called = false;
    }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(17497); }
}

/// The airborne fireball's script effect leaves fire where its victim stood. Ground fireballs
/// use the target-only dbscripts_on_spell rows 34653 and 36920 in the TBC world.
@spell("spell_vazruden_liquid_fire_script") @spellIds(30691)
struct LiquidFire
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect == 1 && e.target)
            it.castSpell(e.target, it.spellId == 33794 ? 30928 : 23971, e.target);
    }
}

// Liquid Fire patches and their momentary spell casters expire during the fight. Like the rider,
// they start afresh after a crash.
// Both periodic triggers target raid members around the afflicted player (Spell.dbc target 56).
immutable SpellRule[] spellRules = [
    SpellRule(30697, harmsFriendsAround: true), SpellRule(39298, harmsFriendsAround: true)
];

/// Repeated death notifications count once. Restoring a partial finale starts its sentries over.
unittest
{
    import dmangos.content.testing : TestInstance, creatureRef;
    auto host = new TestInstance;
    auto copy = InstanceContext(host);
    Ramparts run;
    auto first = CreatureDied(creatureRef(npcSentry));
    auto second = CreatureDied(creatureRef(npcSentry, 2));
    auto rider = CreatureDied(creatureRef(npcVazruden));
    Restored restored;
    run.on(copy, first);
    run.on(copy, first);
    assert(run.firstSentry == first.creature && run.finale == EncounterState.notStarted);
    run.on(copy, restored);
    assert(!run.firstSentry && run.finale == EncounterState.failed);
    run.on(copy, first);
    run.on(copy, second);
    run.on(copy, rider);
    assert(run.riderDead && run.finale == EncounterState.inProgress);
    run.on(copy, restored);
    assert(!run.riderDead && !run.dragonDead && run.finale == EncounterState.failed);
}
