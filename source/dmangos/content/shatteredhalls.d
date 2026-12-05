/// The Shattered Halls on build 8606. July 2008 WoWWiki recorded the four converts, the
/// 20% Dark Spin, O'mrogg's target switches and Blade Dance's 30-second recovery.
/// The world spell lists supply the warlock's and ogre's combat clocks. The converts'
/// 90-second deadline and Bleed cooldown are OregonCore estimates; the period reports
/// give the timeout behavior but no stopwatch measurement. Dialogue pauses, the eight dance
/// stops and the assassins' placements and initial delay are estimates cross-checked with SD2.
module dmangos.content.shatteredhalls;

import std.algorithm.searching : canFind;
import core.time : Duration;
import dmangos.scripting;
import dmangos.scripting.encounter : between, retry;

private enum : uint { warlock = 16807, ogre = 16809, chief = 16808, convert = 17083,
    fissure = 17471, leftHead = 19523, rightHead = 19524, marker = 20709, assassin = 17695 }
enum Tag heroicMode = tag!"shatteredhalls.heroic_mode", peonHit = tag!"shatteredhalls.peon_hit",
    peonDied = tag!"shatteredhalls.peon_died", executeConvert = tag!"shatteredhalls.execute_convert",
    resetConverts = tag!"shatteredhalls.reset_converts";
private enum platform = Location(179, 289, -8);

@instance("instance_shattered_halls")
struct ShatteredHalls
{
    enum Step : ubyte { armFissure }
    Schedule!Step steps;
    @transient EntityRef[] fissures;
    EncounterState[3] fights;
    EntityRef[] converts;
    @transient EntityRef nethekurse, executioner;
    @transient EntityRef[2] doors;

    private int index(uint entry)
    {
        switch (entry)
        {
        case warlock: return 0;
        case ogre: return 1;
        case chief: return 2;
        default: return -1;
        }
    }
    void on(ref InstanceContext copy, const ref Asked e)
    {
        const i = index(e.id);
        if (i >= 0) copy.answer(fights[i]);
        else if (e.id == heroicMode) copy.answer(copy.heroic);
    }
    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        if (e.creature.entry == 17301 && copy.heroic)
        {
            executioner = e.creature;
            if (fights[2] == EncounterState.done) copy.unitFlags(executioner, UnitFlag.uninteractible | UnitFlag.notAttackable, false);
        }
        if (e.creature.entry == fissure && e.summoned)
        {
            fissures ~= e.creature;
            steps.after(Step.armFissure, 100.msecs);
        }
        if (e.creature.entry == warlock) nethekurse = e.creature;
        if (e.creature.entry != convert || converts.canFind(e.creature)) return;
        Location at;
        if (copy.locationOf(e.creature, at) && at.distanceSq(platform) < 40*40)
            converts ~= e.creature;
    }
    void on(ref InstanceContext copy, Step step)
    {
        foreach (c; fissures) copy.castSpell(c, 30497);
        fissures = null;
    }
    void on(ref InstanceContext copy, const ref ObjectLoaded e)
    {
        if (e.object.entry != 182539 && e.object.entry != 182540) return;
        doors[e.object.entry - 182539] = e.object;
        // The entrance also opens with its lock or from the sewers before the kill.
        if (fights[0] == EncounterState.done) copy.door(e.object, true);
    }
    void on(ref InstanceContext copy, const ref CreatureEngaged e)
    {
        const i = index(e.creature.entry);
        if (i >= 0) fights[i] = EncounterState.inProgress;
        else if (fights[0] != EncounterState.done && converts.canFind(e.creature))
        {
            fights[0] = EncounterState.inProgress;
            copy.signal(nethekurse, peonHit);
        }
        else return;
        copy.checkpoint();
    }
    void on(ref InstanceContext copy, const ref CreatureDied e)
    {
        const i = index(e.creature.entry);
        if (i >= 0)
        {
            fights[i] = EncounterState.done;
            if (i == 0) foreach (d; doors) copy.door(d, true);
            if (i == 2 && executioner) copy.unitFlags(executioner, UnitFlag.uninteractible | UnitFlag.notAttackable, false);
        }
        else if (fights[0] != EncounterState.done && converts.canFind(e.creature))
        {
            int remaining;
            foreach (c; converts)
                if (c != e.creature && copy.alive(c)) ++remaining;
            copy.signal(nethekurse, peonDied, remaining);
            if (!remaining) copy.attack(nethekurse, copy.alive(e.killer) ? e.killer : copy.anyPlayer());
        }
        else return;
        copy.checkpoint();
    }
    void on(ref InstanceContext copy, const ref CreatureEvaded e)
    {
        auto i = index(e.creature.entry);
        if (i < 0)
        {
            if (!converts.canFind(e.creature) || fights[0] != EncounterState.inProgress) return;
            if (copy.alive(copy.victimOf(nethekurse))) return;
            foreach (c; converts)
                if (c != e.creature && copy.alive(c) && copy.alive(copy.victimOf(c))) return;
            i = 0;
        }
        if (fights[i] != EncounterState.inProgress) return;
        fights[i] = EncounterState.failed;
        if (i == 0)
        {
            foreach (c; converts)
            {
                copy.respawnCreature(c);
                copy.signal(c, resetConverts);
            }
            copy.signal(nethekurse, resetConverts);
        }
        copy.checkpoint();
    }
    void on(ref InstanceContext copy, const ref Restored e)
    {
        foreach (i, entry; [warlock, ogre, chief])
            if (fights[i] == EncounterState.inProgress)
            {
                fights[i] = copy.entryKilled(entry) ? EncounterState.done : EncounterState.failed;
                if (i == 0 && fights[i] == EncounterState.failed)
                    foreach (c; converts) copy.respawnCreature(c);
            }
        copy.checkpoint();
    }
}

@creature("mob_fel_orc_convert")
struct Convert
{
    enum Step : ubyte { bleed }
    Schedule!Step steps;
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == executeConvert) me.die();
        if (e.id == resetConverts && me.inCombat) me.evade();
    }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        if (me.random(5) == 0) me.sayText(16697 + me.random(7));
        steps.after(Step.bleed, 3.seconds);
    }
    void on(ref CreatureContext me, Step step)
    {
        if (me.inCombat) steps.after(step, me.castSpell(30478) == ActionResult.ok ? 15.seconds : retry);
    }
}

@creature("boss_grand_warlock_nethekurse")
struct Nethekurse
{
    enum Step : ubyte { taunt, execute, cleave, fissure, coil }
    Schedule!Step steps;
    int dead;
    bool heroic, spinning, started;

    private void reset(ref CreatureContext me)
    {
        steps.clear();
        dead = 0;
        spinning = started = false;
        me.reactState(Reaction.defensive);
        me.rooted(false);
        me.melee(true);
        me.combatMovement(true);
        // Dark Spin's health condition is part of this encounter's phase transition.
        me.spellList(uint.max);
    }
    void on(ref CreatureContext me, const ref Spawned e) { reset(me); }
    void on(ref CreatureContext me, const ref Reset e) { reset(me); }
    void on(ref CreatureContext me, const ref UnitInSight e)
    {
        if (!started && e.unit.isPlayer && me.distanceTo(e.unit) < 45 && !me.inCombat)
        {
            started = true;
            steps.after(Step.taunt, 1.seconds);
        }
    }
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (me.inCombat) return;
        if (e.id == resetConverts) { reset(me); return; }
        if (e.id == peonHit)
        {
            enum lines = [15569u, 15575u, 15573u, 15572u];
            me.sayText(lines[me.random(4)]);
            if (!steps.pending(Step.execute)) steps.after(Step.execute, 90.seconds);
        }
        if (e.id == peonDied)
        {
            enum lines = [15579u, 15584u, 15582u];
            me.sayText(lines[me.random(3)]);
            dead = 4 - e.value;
            if (dead == 4) me.reactState(Reaction.aggressive);
        }
    }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(dead == 4 ? 15589 : dead ? 15595 : 15594);
        heroic = me.askDungeon(heroicMode) != 0;
        steps.clear();
        steps.after(Step.cleave, 5.seconds);
        steps.after(Step.fissure, 8.seconds);
        steps.after(Step.coil, 20.seconds);
    }
    private void torture(ref CreatureContext me, Step step)
    {
        EntityRef[8] peers;
        const count = me.creaturesNearby(convert, 40, peers[]);
        if (!count) return;
        if (step == Step.execute)
        {
            foreach (c; peers[0 .. count]) me.signal(c, executeConvert);
            return;
        }
        const which = me.random(3);
        me.sayText([14130u,14132u,14148u][which]);
        const target = peers[me.random(cast(uint)count)];
        if (which == 0) me.castAs(target, 30735, target, true);
        else if (which == 1) me.castSpell(30741, target, true);
        else me.castSpell(30744, target, true);
        steps.after(step, between(me, 30000, 35000));
    }
    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat) { if (step == Step.taunt || step == Step.execute) torture(me, step); return; }
        if (spinning) return;
        final switch (step)
        {
        case Step.taunt, Step.execute: break;
        case Step.cleave:
            steps.after(step, me.castSpell(heroic ? 35953 : 30495) == ActionResult.ok ? between(me, 6000, 8500) : retry);
            break;
        case Step.coil:
            steps.after(step, me.castSpell(30500, me.randomTarget()) == ActionResult.ok ? between(me, 15000, 20000) : retry);
            break;
        case Step.fissure:
            steps.after(step, me.castSpell(30496, me.randomTarget()) == ActionResult.ok ? between(me, 7500, 15000) : retry);
            break;
        }
    }
    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (spinning || !e.after || !e.crossed(20)) return;
        spinning = true;
        me.interrupt();
        me.combatMovement(false);
        me.rooted(true);
        me.castSelf(30502, true);
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer) me.sayText(16863 + me.random(4));
    }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(16862); }
}

@creature("mob_omrogg_heads")
struct TalkingHead
{
    enum Step : ubyte { lastLine }
    Schedule!Step steps;
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.melee(false);
    }
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == rightHead) steps.after(Step.lastLine, 2.seconds);
    }
    void on(ref CreatureContext me, Step step) { me.sayText(16925); me.despawn(3000); }
}

@creature("boss_warbringer_omrogg")
struct Omrogg
{
    enum Step : ubyte { maul, blast, change, fear, clap, reply, retort, slayReply }
    Schedule!Step steps;
    EntityRef left, right;
    uint reply, retort;
    bool heroic, secondBlast, reversed;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        heroic = me.askDungeon(heroicMode) != 0;
        // The spell-list clocks include the dummy Beatdown. Synchronize its threat change
        // and the heads' dialogue with the successful cast.
        me.spellList(uint.max);
        auto at = me.location;
        at.z += 4;
        left = me.summon(leftHead, at);
        right = me.summon(rightHead, at);
        const line = me.random(3);
        me.sayAs(left, [14046u,14048u,19842u][line]);
        reply = [14047u,16916u,16919u][line];
        reversed = false;
        retort = 0;
        steps.after(Step.reply, 2500.msecs);
        steps.after(Step.maul, 25.seconds);
        steps.after(Step.change, 30.seconds);
        steps.after(Step.fear, 8.seconds);
        steps.after(Step.clap, 15.seconds);
    }
    private void tradeTargets(ref CreatureContext me)
    {
        auto other = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
        if (!other) return;
        me.resetThreat();
        me.addThreat(other, 1);
        me.attack(other);
        const line = me.random(4);
        reversed = line == 1;
        me.sayAs(reversed ? right : left, [16898u,16901u,16895u,14043u][line]);
        reply = [16899u,16902u,16896u,14044u][line];
        retort = [16900u,16903u,16917u,14045u][line];
        steps.after(Step.reply, 2500.msecs);
    }
    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat) return;
        final switch (step)
        {
        case Step.maul:
            if (me.castSelf(heroic ? 36056 : 30598) != ActionResult.ok) { steps.after(step, retry); break; }
            me.sayText(16402);
            secondBlast = false;
            // Build 8606 has an 18-second periodic trigger on Maul. The server-only
            // child 30620 has no client row. Period guides report a second wave shortly after.
            steps.after(Step.blast, 18.seconds);
            steps.after(step, 40.seconds);
            break;
        case Step.blast:
            if (me.castSelf(30600) != ActionResult.ok) { steps.after(step, retry); break; }
            // Five seconds between waves is an OregonCore estimate.
            if (!secondBlast) { secondBlast = true; steps.after(step, 5.seconds); }
            break;
        case Step.change:
            if (me.castSelf(30618) != ActionResult.ok) { steps.after(step, retry); break; }
            tradeTargets(me);
            steps.after(step, between(me, 25000, 40000));
            break;
        case Step.fear:
            steps.after(step, me.castSelf(30584) == ActionResult.ok ? between(me, 15000, 35000) : retry);
            break;
        case Step.clap:
            steps.after(step, me.castSelf(30633) == ActionResult.ok ? between(me, 15000, 30000) : retry);
            break;
        case Step.reply:
            me.sayAs(reversed ? left : right, reply);
            if (retort) steps.after(Step.retort, 2500.msecs);
            break;
        case Step.retort: me.sayAs(reversed ? right : left, retort); break;
        case Step.slayReply: me.sayAs(right, 16923); break;
        }
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (!e.victim.isPlayer) return;
        if (me.random(2)) me.sayAs(right, 16921);
        else { me.sayAs(left, 16922); steps.after(Step.slayReply, 2500.msecs); }
    }
    void on(ref CreatureContext me, const ref Evaded e)
    {
        steps.clear();
        me.despawn(left);
        me.despawn(right);
    }
    void on(ref CreatureContext me, const ref Died e)
    {
        steps.clear();
        me.sayAs(left, 16924);
        me.despawn(left, 3000);
        me.signal(right, rightHead);
    }
}

/// Kargath's numbers that period accounts and ScriptDev2 disagree on, or that are estimates (`.tune show
/// boss_warchief_kargath_bladefist`).
@tunables("boss_warchief_kargath_bladefist")
struct BladefistNumbers
{
    @source("period account (warcraft.wiki.gg oldid 3848340); ScriptDev2: 45 s") Duration firstDance = 30.seconds;
    @source("LittleWigs 2008 timer") Duration danceEvery = 30.seconds;
    @source("estimate: eight points, as ScriptDev2") uint dancePoints = 8;
    @source("estimate: period runs record guards coming faster") uint firstGuardSeconds = 20;
    @source("estimate") uint lastGuardSeconds = 8;
}

@creature("boss_warchief_kargath_bladefist")
struct Bladefist
{
    enum Step : ubyte { dance, charge, strike, guards, assassins }
    Schedule!Step steps;
    EntityRef[] points, adds;
    EntityRef destination;
    uint strikes, guardInterval;
    bool heroic;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        heroic = me.askDungeon(heroicMode) != 0;
        me.castSelf(19818, true);
        me.sayText([17614u,17616u,17617u][me.random(3)]);
        steps.after(Step.assassins, 5.seconds);
        steps.after(Step.guards, 30.seconds);
        steps.after(Step.dance, tuned!BladefistNumbers.firstDance);
        guardInterval = tuned!BladefistNumbers.firstGuardSeconds;
    }
    private void beginDance(ref CreatureContext me)
    {
        EntityRef[40] targets;
        const count = me.creaturesNearby(marker, 60, targets[]);
        if (!count) { steps.after(Step.dance, 1.seconds); return; }
        points = targets[0 .. count].dup;
        strikes = 0;
        me.melee(false);
        me.combatMovement(false);
        steps.after(Step.charge, 0.msecs);
    }
    private void chargePoint(ref CreatureContext me)
    {
        // The target creatures are map placements. SD2 estimates eight different points per dance.
        const i = me.random(cast(uint)points.length);
        destination = points[i];
        points[i] = points[$-1];
        points.length--;
        Location at;
        if (me.locationOf(destination, at))
        {
            if (me.castSpell(30751, destination, true) != ActionResult.ok)
                me.moveNow(at, 1);
            steps.after(Step.strike, 400.msecs);
        }
        else nextPoint(me);
    }
    private void nextPoint(ref CreatureContext me)
    {
        if (++strikes < tuned!BladefistNumbers.dancePoints && points.length) { steps.after(Step.charge, 500.msecs); return; }
        me.combatMovement(true);
        me.melee(true);
        if (heroic)
            if (auto target = me.selectTarget(Pick.farthest, PickFilter.player)) me.castSpell(25821, target);
        steps.after(Step.dance, tuned!BladefistNumbers.danceEvery);
    }
    private void sendGuard(ref CreatureContext me)
    {
        enum guards = [17621u, 17622u, 17623u];
        auto portal = me.creatureNearby(17611, 150);
        Location at;
        if (!me.locationOf(portal, at)) at = Location(337, -84, 2);
        if (auto guard = me.summon(guards[me.random(3)], at, 24000, me.randomTarget())) adds ~= guard;
        steps.after(Step.guards, guardInterval.seconds);
        // Period runs record increasingly frequent guards; the ramp's ends are estimates.
        if (guardInterval > tuned!BladefistNumbers.lastGuardSeconds) --guardInterval;
    }
    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat) return;
        final switch (step)
        {
        case Step.dance: beginDance(me); break;
        case Step.charge: chargePoint(me); break;
        case Step.strike:
            if (me.moving && me.distanceTo(destination) > 5) { steps.after(step, 100.msecs); break; }
            me.castSelf(30739, true);
            nextPoint(me);
            break;
        case Step.guards: sendGuard(me); break;
        case Step.assassins:
            foreach (x; [275.1f, 184.2f])
                foreach (y; [-76.3f,-92.3f])
                    if (auto guard = me.summon(assassin, Location(x,y,2.3f), 0)) adds ~= guard;
            break;
        }
    }
    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        import std.algorithm.mutation : remove;
        adds = adds.remove!(c => c == e.summoned);
    }
    private void finish(ref CreatureContext me)
    {
        steps.clear();
        const retiring = adds;
        adds = points = null;
        foreach (c; retiring) me.despawn(c);
        me.combatMovement(true);
        me.melee(true);
    }
    void on(ref CreatureContext me, const ref Evaded e) { finish(me); me.sayText(18367); }
    void on(ref CreatureContext me, const ref Died e) { finish(me); me.sayText(17621); }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer) me.sayText(17619 + me.random(2));
    }
}
