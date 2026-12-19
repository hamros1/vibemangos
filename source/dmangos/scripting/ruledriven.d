/**
 * Runs a creature's rules (`dmangos.scripting.rulebook`): a component of the script `rule_driven`
 * (`dmangos.content.ruledriven`), which tells it every event. A rule whose event happens, in its phase, its conditions
 * met and its pause over, does its action to its targets, then the rule it links to. All it keeps is plain data.
 *
 * Not done, for want of a like here: taxi flights, a creature's own visibility, its corpse's time, its home moved, spawn
 * groups by number, cinematics.
 */
module dmangos.scripting.ruledriven;

import dmangos.scripting.api;
import dmangos.scripting.rulebook;
import dmangos.scripting.state : transient;

/// The signal a rule's `setData` is: this plus its field (`shareTargets`: the second, plus its number; a list another is
/// to run: the third, plus the list).
enum uint dataSignal = 0x5D00_0000, shareSignal = 0x5E00_0000, listSignal = 0x5F00_0000;

private enum uint maxRules = 64, maxFound = 24;
private enum uint pathPoint = 0x1000_0000; // a path's points among `moveTo`'s
private enum uint noPoint = 0x0FFF_FFFF;   // a move no rule waits for

/// Targets a rule found, or keeps for later ones.
private struct Found(size_t room)
{
    EntityRef[room] who;
    ubyte count;

    void add(EntityRef one) pure nothrow @nogc @safe
    {
        if (one && count < room)
            who[count++] = one;
    }

    inout(EntityRef)[] all() inout return pure nothrow @nogc @safe { return who[0 .. count]; }
}

private alias Targets = Found!maxFound;

private struct Kept
{
    uint id;
    Found!8 targets;
}

private struct Timer
{
    uint id;
    int left;
    uint[2] again;
    uint chance;
}

private struct Counter { uint id; int value; }

/// A walk along a table's path, point by point.
private struct PathWalk
{
    uint path, point;
    uint quest, despawnMs;
    int waitLeft;
    bool active, waiting, paused, run, repeat;
}

private struct Following
{
    uint endsAt, credit;
    bool event, active;
    int look;
    EntityRef leader;
}

/// See the module documentation.
struct RuleRunner
{
    private uint creature, spawn;   // whose rules
    private uint[maxRules] pause;   // ms until each may run (again)
    private ulong spent;            // rules done that happen once
    private uint phase;
    private Kept[4] kept;
    private Timer[4] timers;
    private Counter[4] counters;
    private EntityRef lastInvoker;
    private uint list, listStep;
    private int listWait;
    private ubyte listWhen;         // 0: runs on out of a fight, 1: in one, 2: always
    private EntityRef listInvoker;
    private uint spoke;             // the text group it said last, plus one, until `textOver`
    private int speechLeft;
    private PathWalk walk;
    private Following following;
    private Location home;
    private int moveHeld;           // ms until a movement held goes on
    private uint mortalAt;          // `keepAlive`
    private bool running, ticking;
    @transient private ubyte depth;
    @transient private bool refused; // the rule done last did not do it: no spell went, no flight (`untilDone`)

    /// The phase it is in (0: none).
    @property uint currentPhase() const pure nothrow @nogc @safe { return phase; }

    /// Whether it needs its creature's time.
    @property bool busy() const pure nothrow @nogc @safe
    {
        return ticking || list || spoke || walk.active || following.active || moveHeld > 0;
    }

    private const(CreatureRule)[] rules(ref CreatureContext me)
    {
        auto book = me.rules;
        if (book is null)
            return null;
        auto all = book.rulesOf(creature, spawn);
        return all.length > maxRules ? all[0 .. maxRules] : all;
    }

    /// It came into the world.
    void begin(ref CreatureContext me)
    {
        me.healthRegeneration(on: true);
        creature = me.entryOf(me.self);
        spawn = cast(uint) (me.self.guid & 0xFF_FFFF);
        home = me.location;
        startOver(me, first: true);
        raise(me, RuleEvent.started);
        raise(me, RuleEvent.created);
        raise(me, RuleEvent.respawned);
        if (const by = me.owner)
            raise(me, RuleEvent.summoned, by);
        raise(me, RuleEvent.reset);
    }

    /// Its fight is over and it is home (or it is told to start over).
    void startOver(ref CreatureContext me, bool first = false)
    {
        foreach (i, ref r; rules(me))
            if (first || !(r.flags & CreatureRule.keptThroughReset))
            {
                pause[i] = firstPause(me, r);
                spent &= ~(1UL << i);
            }
        ticking = true;
    }

    private static uint between(ref CreatureContext me, uint low, uint high)
    {
        return high > low ? low + me.random(high - low + 1) : low;
    }

    private static uint firstPause(ref CreatureContext me, const ref CreatureRule r)
    {
        switch (r.event)
        {
        case RuleEvent.inCombat, RuleEvent.outOfCombat, RuleEvent.always: return between(me, r.when[0], r.when[1]);
        case RuleEvent.creatureNear, RuleEvent.objectNear: return r.when[3];
        case RuleEvent.unitSeen, RuleEvent.seenInCombat: return 1000;
        default: return 0;
        }
    }

    // -----------------------------------------------------------------------
    // Events
    // -----------------------------------------------------------------------

    /// `event` happened, by `invoker`; `a` and `b` are its numbers (the spell, the quest, menu and option, ...).
    void raise(ref CreatureContext me, RuleEvent event, EntityRef invoker = EntityRef.init, uint a = 0, uint b = 0)
    {
        if (depth >= 6)
            return; // (two rules that set each other off)
        ++depth;
        scope (exit)
            --depth;
        foreach (i, ref r; rules(me))
            if (r.event == event && fits(me, r, invoker, a, b))
            {
                const again = cooldown(r);
                attempt(me, i, invoker, again[0], again[1]);
            }
    }

    /// Whether a rule of its answers a spell click with a spell.
    bool castsWhenClicked(ref CreatureContext me)
    {
        foreach (ref r; rules(me))
            if (r.event == RuleEvent.clicked
                && (r.action == RuleAction.invokerCasts || r.action == RuleAction.castOnSelf))
                return true;
        return false;
    }

    private static bool fits(ref CreatureContext me, const ref CreatureRule r, EntityRef invoker, uint a, uint b)
    {
        static bool any(uint wanted, uint given) { return !wanted || wanted == given; }

        with (RuleEvent) switch (r.event)
        {
        case spellHit: return any(r.when[0], a) && (!r.when[1] || (r.when[1] & b));
        case spellHitOther: return any(r.when[0], a);
        case questAccepted, questRewarded, emote, castDone, auraRemoved, summonGone, summonDied, summonedOne:
            return any(r.when[0], a);
        case dataSet, counterSet, gossipChosen, timer: return r.when[0] == a && (r.event == timer || r.when[1] == b);
        case waypoint, pathEnded, pathPaused, pathResumed, pathStopped: return any(r.when[0], a) && any(r.when[1], b);
        case movementDone: return (!r.when[0] || r.when[0] == 8) && r.when[1] == a; // (8: to a point)
        case textOver: return r.when[0] == a && any(r.when[1], b);
        case damaged: return a >= r.when[0] && (!r.when[1] || a <= r.when[1]);
        case killed:
            return r.when[2] ? invoker.isPlayer : any(r.when[3], invoker.entry);
        default: return true;
        }
    }

    /// Where an event's numbers hold the pause after its rule ran: from, to.
    private static uint[2] cooldown(const ref CreatureRule r) pure nothrow @nogc @safe
    {
        with (RuleEvent) switch (r.event)
        {
        case spellHit, spellHitOther, dataSet, counterSet, damaged: return [r.when[2], r.when[3]];
        case killed, boarded, unboarded: return [r.when[0], r.when[1]];
        case questAccepted, questRewarded, emote, summonedOne, castDone, auraRemoved, summonGone, summonDied:
            return [r.when[1], r.when[2]];
        default: return [0, 0];
        }
    }

    /// Rule `i` runs if it may: it is not spent, its phase is on, its pause over, its conditions hold.
    private void attempt(ref CreatureContext me, size_t i, EntityRef invoker, uint from, uint to, uint retry = 0)
    {
        const r = &rules(me)[i];
        if ((spent >> i & 1) || pause[i] || !inPhase(*r) || !ofThisMode(me, *r))
            return;
        if (!holds(me, *r, invoker))
        {
            pause[i] = from < retry ? from : retry;
            ticking = true;
            return;
        }
        pause[i] = between(me, from, to);
        ticking = true;
        if (r.flags & CreatureRule.once)
            spent |= 1UL << i;
        if (r.chance < 100 && me.random(100) >= r.chance)
            return;
        refused = false;
        perform(me, *r, invoker);
        if ((r.flags & CreatureRule.untilDone) && refused)
        {
            pause[i] = 500; // (again soon, as if it had not run)
            spent &= ~(1UL << i);
            return;
        }
        follow(me, *r, invoker);
    }

    /// The rules `r` links to, one after another.
    private void follow(ref CreatureContext me, const ref CreatureRule r, EntityRef invoker)
    {
        uint next = r.link;
        foreach (_; 0 .. maxRules)
        {
            if (!next)
                return;
            uint after;
            foreach (i, ref other; rules(me))
                if (other.id == next && other.event == RuleEvent.link && !(spent >> i & 1) && inPhase(other)
                    && holds(me, other, invoker))
                {
                    if (other.flags & CreatureRule.once)
                        spent |= 1UL << i;
                    if (other.chance < 100 && me.random(100) >= other.chance)
                        return;
                    perform(me, other, invoker);
                    after = other.link;
                    break;
                }
            next = after;
        }
    }

    private bool inPhase(const ref CreatureRule r) const pure nothrow @nogc @safe
    {
        return !r.phases || (phase && phase <= 32 && (r.phases >> (phase - 1) & 1));
    }

    /// A rule of a dungeon's normal (2) or heroic (4) mode alone.
    private static bool ofThisMode(ref CreatureContext me, const ref CreatureRule r)
    {
        const modes = r.flags & 0x1E;
        return !modes || (modes & (me.heroic ? 0x4 : 0x2)) != 0;
    }

    // -----------------------------------------------------------------------
    // Time
    // -----------------------------------------------------------------------

    /// Ticked with its script.
    void tick(ref CreatureContext me, int ms)
    {
        tickRules(me, ms);
        tickTimers(me, ms);
        tickList(me, ms);
        if (spoke && (speechLeft -= ms) <= 0)
        {
            const group = spoke - 1;
            spoke = 0;
            raise(me, RuleEvent.textOver, lastInvoker, group, creature);
        }
        if (moveHeld > 0 && (moveHeld -= ms) <= 0)
            me.pausePathOf(me.self, paused: false);
        tickWalk(me, ms);
        tickFollowing(me, ms);
    }

    private void tickRules(ref CreatureContext me, int ms)
    {
        const all = rules(me);
        const fighting = me.inCombat;
        bool more;
        foreach (i, ref r; all)
        {
            if (r.event == RuleEvent.link || (spent >> i & 1))
                continue;
            const polled = isPolled(r.event);
            if (polled)
                more = true;
            if (!inPhase(r) || (r.event == RuleEvent.inCombat && !fighting) || (r.event == RuleEvent.outOfCombat
                && fighting))
                continue;
            if (pause[i] > ms)
            {
                pause[i] -= ms;
                more = true;
                continue;
            }
            if (polled && r.action == RuleAction.castSpell && !r.eventAiCast && !(r.what[1] & 1) && me.casting)
                continue; // (it waits for the spell it casts)
            pause[i] = 0;
            if (polled)
                look(me, i, r, fighting);
        }
        ticking = more;
        foreach (ref t; timers)
            if (t.id)
                ticking = true;
    }

    private static bool isPolled(RuleEvent event) pure nothrow @nogc @safe
    {
        with (RuleEvent) switch (event)
        {
        case inCombat, outOfCombat, always, health, mana, victimDistance, unitSeen, seenInCombat, victimCasting,
            friendLacksBuff, hasAura, victimHasAura, friendHealth, creatureNear, objectNear, victimHealth,
            victimMana: return true;
        default: return false;
        }
    }

    /// A rule that looks for itself whether its event is there: it runs if so.
    private void look(ref CreatureContext me, size_t i, const ref CreatureRule r, bool fighting)
    {
        EntityRef who;
        uint[2] again = [r.when[2], r.when[3]];
        with (RuleEvent) switch (r.event)
        {
        case inCombat, outOfCombat, always: break;
        case health:
            if (!fighting || me.healthPercent < r.when[0] || me.healthPercent > r.when[1])
                return;
            break;
        case mana:
            const most = me.maxPower(me.self, Power.mana);
            const percent = most > 0 ? 100L * me.power(me.self, Power.mana) / most : 0;
            if (!fighting || most <= 0 || percent < r.when[0] || percent > r.when[1])
                return;
            break;
        case victimHealth, victimMana:
            who = me.victim;
            const percent = !who ? uint.max : r.event == victimHealth ? me.healthPercentOf(who) : manaPercentOf(me, who);
            if (!fighting || percent > 100 || percent < r.when[0] || percent > r.when[1])
                return;
            break;
        case victimDistance:
            who = me.victim;
            if (!who || me.distanceTo(who) < r.when[0] || me.distanceTo(who) > r.when[1])
                return;
            break;
        case victimCasting:
            enum uint isCasting = 33, equals = 1;
            who = me.victim;
            again = [r.when[0], r.when[1]];
            if (!who || !me.unitTest(who, isCasting, equals, 1))
                return;
            break;
        case hasAura, victimHasAura:
            who = r.event == hasAura ? me.self : me.victim;
            const stacks = who ? me.auraStacks(who, r.when[0]) : 0;
            if (!who || (r.when[1] ? stacks < r.when[1] : stacks > 0))
                return;
            break;
        case friendLacksBuff:
            who = me.self;
            if (me.hasAura(who, r.when[0]))
                return;
            break;
        case friendHealth:
            who = me.woundedFriend(40, r.when[1]);
            if (!fighting || !who || me.healthPercentOf(who) < r.when[0])
                return;
            break;
        case unitSeen, seenInCombat:
            if (fighting != (r.event == seenInCombat))
                return;
            who = closestPlayer(me, r.when[1]);
            if (!who)
            {
                pause[i] = 500;
                return;
            }
            if (again[1] < 500)
                again = [500, 500];
            break;
        case creatureNear, objectNear:
            who = r.event == creatureNear ? closest(me, r.when[1], r.when[2]) : me.objectNearby(r.when[1], r.when[2]);
            again = [r.when[3], r.when[3]];
            if (!who)
            {
                pause[i] = 500;
                return;
            }
            break;
        default: return;
        }
        attempt(me, i, who, again[0], again[1], 5000);
    }

    /// `who`'s mana in percent; `uint.max` if it has none.
    private static uint manaPercentOf(ref CreatureContext me, EntityRef who)
    {
        const most = me.maxPower(who, Power.mana);
        return most > 0 ? cast(uint) (100L * me.power(who, Power.mana) / most) : uint.max;
    }

    private void tickTimers(ref CreatureContext me, int ms)
    {
        foreach (ref t; timers)
        {
            if (!t.id || (t.left -= ms) > 0)
                continue;
            const id = t.id;
            if (t.again[1])
                t.left = between(me, t.again[0], t.again[1]);
            else
                t.id = 0;
            if (t.chance >= 100 || me.random(100) < t.chance)
                raise(me, RuleEvent.timer, EntityRef.init, id);
        }
    }

    // -----------------------------------------------------------------------
    // Lists: steps one after another
    // -----------------------------------------------------------------------

    private void startList(ref CreatureContext me, uint id, EntityRef invoker, uint when, bool replace)
    {
        if (list && !replace)
            return;
        const steps = me.rules.list(id);
        if (!steps.length)
            return;
        list = id;
        listStep = 0;
        listWhen = cast(ubyte) when;
        listInvoker = invoker;
        listWait = between(me, steps[0].when[0], steps[0].when[1]);
    }

    private void tickList(ref CreatureContext me, int ms)
    {
        if (!list || (listWhen == 0 && me.inCombat) || (listWhen == 1 && !me.inCombat))
            return;
        listWait -= ms;
        while (list && listWait <= 0)
        {
            const steps = me.rules.list(list);
            if (listStep >= steps.length)
            {
                list = 0;
                return;
            }
            const step = &steps[listStep++];
            const invoker = listInvoker;
            if (listStep < steps.length)
                listWait += between(me, steps[listStep].when[0], steps[listStep].when[1]);
            else
                list = 0; // (its last step may start another)
            if (holds(me, *step, invoker) && (step.chance >= 100 || me.random(100) < step.chance))
                perform(me, *step, invoker);
        }
    }

    // -----------------------------------------------------------------------
    // Conditions
    // -----------------------------------------------------------------------

    private bool holds(ref CreatureContext me, const ref CreatureRule r, EntityRef invoker)
    {
        if (!r.conditions.length)
            return true;
        ubyte at = r.conditions[0].alternative;
        bool all = true;
        foreach (ref c; r.conditions)
        {
            if (c.alternative != at)
            {
                if (all)
                    return true;
                all = true;
                at = c.alternative;
            }
            if (all && !termHolds(me, c, c.ofSelf ? me.self : invoker))
                all = false;
        }
        return all;
    }

    private static bool termHolds(ref CreatureContext me, const ref RuleCondition c, EntityRef who)
    {
        if (c.kind == 48) // an objective's count: its quest under way stands for "not yet so many"
        {
            const progress = me.questStatus(who, c.values[0]);
            return progress == QuestProgress.incomplete ? c.negative || !c.values[2]
                : progress == QuestProgress.complete && !c.negative;
        }
        bool known;
        const so = who && term(me, c, who, known);
        return known && so != c.negative;
    }

    private static bool term(ref CreatureContext me, const ref RuleCondition c, EntityRef who, out bool known)
    {
        const v = c.values;
        known = true;
        switch (c.kind)
        {
        case 1: return me.hasAura(who, v[0]);
        case 2: return who.isPlayer && me.itemCount(who, v[0]) >= (v[1] ? v[1] : 1);
        case 5: return who.isPlayer && (v[1] >> me.standingOf(who, v[0]) & 1);
        case 7: return who.isPlayer && me.skillOf(who, v[0]) >= v[1];
        case 8: return me.questStatus(who, v[0]) == QuestProgress.rewarded;
        case 9: return me.questStatus(who, v[0]) == QuestProgress.incomplete;
        case 12: return me.gameEventActive(v[0]);
        case 14: return me.questStatus(who, v[0]) == QuestProgress.none;
        case 15: return who.isPlayer && (v[0] >> (me.classOf(who) - 1) & 1);
        case 16: return who.isPlayer && (v[0] >> (me.raceOf(who) - 1) & 1);
        case 23: return me.areaId == v[0];
        case 25: return who.isPlayer && me.knowsSpell(who, v[0]);
        case 26: return true; // (a phase: it sees only those of its own)
        case 27: return compare(me.levelOf(who), v[0], v[1]);
        case 28: return me.questStatus(who, v[0]) == QuestProgress.complete;
        case 29: return cast(bool) closest(me, v[0], v[1]);
        case 30: return cast(bool) me.objectNearby(v[0], v[1]);
        case 31: return v[0] == 4 ? who.isPlayer : v[0] == 3 ? who.isCreature && (!v[1] || me.entryOf(who) == v[1])
            : who.isGameObject && (!v[1] || who.entry == v[1]); // (an object's type id)
        case 32: return (who.isPlayer && (v[0] & 0x10)) || (who.isCreature && (v[0] & 0x8)); // (a type mask)
        case 36: return me.alive(who);
        case 38: return compare(me.healthPercentOf(who), v[0], v[1]);
        case 47:
            enum uint[5] bit = [1, 8, 2, 32, 64]; // TrinityCore's mask, by our `QuestProgress`
            return (v[1] & bit[me.questStatus(who, v[0])]) != 0;
        default:
            known = false;
            return false;
        }
    }

    /// TrinityCore's `ComparisionType`.
    private static bool compare(uint is_, uint value, uint how) pure nothrow @nogc @safe
    {
        switch (how)
        {
        case 0: return is_ == value;
        case 1: return is_ > value;
        case 2: return is_ < value;
        case 3: return is_ >= value;
        default: return is_ <= value;
        }
    }

    // -----------------------------------------------------------------------
    // Targets
    // -----------------------------------------------------------------------

    private static EntityRef closest(ref CreatureContext me, uint entry, float range)
    {
        EntityRef[32] near;
        EntityRef best;
        float least = range > 0 ? range : 100;
        foreach (one; near[0 .. me.creaturesNearby(entry, least, near[])])
            if (me.distanceTo(one) <= least)
            {
                least = me.distanceTo(one);
                best = one;
            }
        return best;
    }

    private static EntityRef closestPlayer(ref CreatureContext me, float range)
    {
        EntityRef[32] near;
        EntityRef best;
        float least = range > 0 ? range : 100;
        foreach (one; near[0 .. me.playersNearby(least, near[])])
            if (me.distanceTo(one) <= least)
            {
                least = me.distanceTo(one);
                best = one;
            }
        return best;
    }

    /// The player behind `who`: itself, or whose pet, summon or mount it is.
    private static EntityRef playerOf(ref CreatureContext me, EntityRef who)
    {
        if (!who || who.isPlayer)
            return who;
        const owner = me.ownerOf(who);
        return owner.isPlayer ? owner : EntityRef.init;
    }

    private Targets targetsOf(ref CreatureContext me, RuleTarget kind, const uint[4] whom, EntityRef invoker)
    {
        Targets found;
        EntityRef[32] near;

        void within(size_t n, float least, float most)
        {
            foreach (one; near[0 .. n])
                if (me.distanceTo(one) >= least && me.distanceTo(one) <= most)
                    found.add(one);
        }

        final switch (kind)
        {
        case RuleTarget.none, RuleTarget.place: break;
        case RuleTarget.self: found.add(me.self); break;
        case RuleTarget.victim: found.add(me.victim); break;
        case RuleTarget.secondAggro: found.add(me.selectTarget(Pick.topThreat, filterOf(whom[1]), 1)); break;
        case RuleTarget.lastAggro: found.add(me.selectTarget(Pick.bottomThreat, filterOf(whom[1]))); break;
        case RuleTarget.random: found.add(me.selectTarget(Pick.random, filterOf(whom[1]))); break;
        case RuleTarget.randomNotVictim:
            found.add(me.selectTarget(Pick.random, filterOf(whom[1]) | PickFilter.notVictim));
            break;
        case RuleTarget.farthest: found.add(me.selectTarget(Pick.farthest, filterOf(whom[1]))); break;
        case RuleTarget.invoker, RuleTarget.invokerGroup: found.add(invoker ? invoker : lastInvoker); break;
        case RuleTarget.tappers: found.add(playerOf(me, invoker)); break;
        case RuleTarget.invokersVehicle: found.add(me.vehicleOf(invoker)); break;
        case RuleTarget.owner: found.add(me.owner); break;
        case RuleTarget.creaturesInRange: within(me.creaturesNearby(whom[0], whom[2], near[]), whom[1], whom[2]); break;
        case RuleTarget.creaturesNear:
            const range = whom[1] ? whom[1] : 100;
            within(me.creaturesNearby(whom[0], range, near[]), 0, range);
            break;
        case RuleTarget.creature: found.add(closest(me, whom[1], 200)); break;
        case RuleTarget.closestCreature: found.add(closest(me, whom[0], whom[1])); break;
        case RuleTarget.objectsInRange: within(me.objectsNearby(whom[0], whom[2], near[]), whom[1], whom[2]); break;
        case RuleTarget.objectsNear:
            foreach (one; near[0 .. me.objectsNearby(whom[0], whom[1] ? whom[1] : 100, near[])])
                found.add(one);
            break;
        case RuleTarget.object: found.add(me.objectNearby(whom[1], 200)); break;
        case RuleTarget.closestObject: found.add(me.objectNearby(whom[0], whom[1] ? whom[1] : 100)); break;
        case RuleTarget.playersInRange: within(me.playersNearby(whom[1], near[]), whom[0], whom[1]); break;
        case RuleTarget.playersNear: within(me.playersNearby(whom[0], near[]), 0, whom[0]); break;
        case RuleTarget.closestPlayer: found.add(closestPlayer(me, whom[0])); break;
        // (TrinityCore's: the nearest it may attack, or that is friendly to it, within the range; players only if asked)
        case RuleTarget.closestEnemy: found.add(me.nearestEnemy(whom[0] ? whom[0] : 100, whom[1] != 0)); break;
        case RuleTarget.closestFriend: found.add(me.nearestFriend(whom[0] ? whom[0] : 100, whom[1] != 0)); break;
        case RuleTarget.enemies: found.count = cast(ubyte) me.threatList(found.who[]); break;
        case RuleTarget.passengers:
            foreach (ubyte seat; 0 .. 8)
                if (!whom[0] || (whom[0] >> seat & 1))
                    found.add(me.passengerIn(me.self, seat));
            break;
        case RuleTarget.kept:
            foreach (ref k; kept)
                if (k.id == whom[0] + 1)
                    foreach (one; k.targets.all)
                        found.add(one);
            break;
        }
        return found;
    }

    private static uint filterOf(uint playersOnly) pure nothrow @nogc @safe
    {
        return playersOnly ? PickFilter.player : PickFilter.none;
    }

    private void keep(uint id, const(EntityRef)[] who)
    {
        Kept* slot = &kept[0];
        foreach_reverse (ref k; kept)
            if (!k.id)
                slot = &k;
        foreach (ref k; kept)
            if (k.id == id + 1)
                slot = &k;
        *slot = Kept(id + 1);
        foreach (one; who)
            slot.targets.add(one);
    }

    // -----------------------------------------------------------------------
    // Actions
    // -----------------------------------------------------------------------

    /// Rule `r`'s action, to its targets.
    private void perform(ref CreatureContext me, const ref CreatureRule r, EntityRef invoker)
    {
        if (invoker)
            lastInvoker = invoker;
        auto targets = targetsOf(me, r.target, r.whom, invoker);
        if (!doSpeech(me, r, targets.all, invoker) && !doSpells(me, r, targets.all, invoker)
            && !doMovement(me, r, targets.all, invoker) && !doFight(me, r, targets.all) && !doQuests(me, r, targets.all)
            && !doState(me, r, targets.all))
            doRules(me, r, targets.all, invoker);
    }

    private bool doSpeech(ref CreatureContext me, const ref CreatureRule r, const(EntityRef)[] targets,
        EntityRef invoker)
    {
        static uint oneOf(ref CreatureContext me, const uint[] some)
        {
            size_t n;
            while (n < some.length && some[n])
                ++n;
            return n ? some[me.random(cast(uint) n)] : 0;
        }

        switch (r.action)
        {
        case RuleAction.talk, RuleAction.simpleTalk:
            const hearer = playerOf(me, invoker ? invoker : lastInvoker);
            const others = r.action == RuleAction.simpleTalk || !r.what[2];
            EntityRef speaker = me.self, hears = hearer;
            foreach (t; targets)
                if (t.isCreature && others)
                    speaker = t;
                else if (t != me.self)
                    hears = t;
            const lines = me.rules.lines(speaker.entry, r.what[0]);
            if (lines.length)
                me.sayAs(speaker, lines[me.random(cast(uint) lines.length)], hears);
            if (r.action == RuleAction.talk)
            {
                spoke = r.what[0] + 1;
                speechLeft = r.what[1];
            }
            return true;
        case RuleAction.sound: me.playSound(r.what[0]); return true;
        case RuleAction.randomSound: me.playSound(oneOf(me, r.what[0 .. 5])); return true;
        case RuleAction.emote, RuleAction.randomEmote:
            const emote = r.action == RuleAction.emote ? r.what[0] : oneOf(me, r.what[]);
            foreach (t; targets)
                if (t.isCreature)
                    me.emoteOf(t, emote);
            return true;
        case RuleAction.emoteState: me.emoteState(r.what[0]); return true;
        case RuleAction.openMenu:
            foreach (t; targets)
                me.gossipMenu(t, r.what[0]);
            return true;
        case RuleAction.closeGossip:
            foreach (t; targets)
                me.closeGossip(t);
            return true;
        default: return false;
        }
    }

    private bool doSpells(ref CreatureContext me, const ref CreatureRule r, const(EntityRef)[] targets,
        EntityRef invoker)
    {
        if (r.eventAiCast)
        {
            refused = true;
            foreach (target; targets)
                refused &= !me.castFromEventAi(r.what[0], target, r.what[1]);
            return true;
        }

        enum uint interrupting = 0x1, triggered = 0x2, ifLacking = 0x20, standsToCast = 0x40;
        const spell = r.what[0];
        const at_once = (r.what[1] & triggered) != 0;

        bool wanted(EntityRef t) { return !(r.what[1] & ifLacking) || !me.hasAura(t, spell); }

        switch (r.action)
        {
        case RuleAction.castSpell:
            refused = true; // (until one goes: none with nobody to cast at)
            foreach (t; targets)
            {
                if (!wanted(t))
                    continue;
                if (r.what[1] & interrupting)
                    me.interrupt();
                const result = t == me.self ? me.castSelf(spell, at_once) : me.castSpell(spell, t, at_once);
                refused &= result != ActionResult.ok;
                if (r.what[1] & standsToCast)
                    me.combatMovement(on: result != ActionResult.ok);
            }
            return true;
        case RuleAction.castOnSelf:
            refused = true;
            foreach (t; targets)
                if (wanted(t))
                    refused &= me.castAs(t, spell, t, at_once || t.isPlayer) != ActionResult.ok;
            return true;
        case RuleAction.invokerCasts:
            foreach (t; targets)
                if (invoker && wanted(t))
                    me.castAs(invoker, spell, t, at_once || invoker.isPlayer);
            return true;
        case RuleAction.castByOthers:
            if (r.what[2] > RuleTarget.max)
                return true;
            const uint[4] whose = [r.what[3], r.what[4], r.what[5], 0];
            auto casters = targetsOf(me, cast(RuleTarget) r.what[2], whose, invoker);
            foreach (c; casters.all)
                foreach (t; targets)
                    if (wanted(t))
                        me.castAs(c, spell, t, at_once);
            return true;
        case RuleAction.removeAura:
            foreach (t; targets)
                if (spell)
                    me.removeAura(t, spell);
            return true;
        case RuleAction.interrupt:
            foreach (t; targets)
                if (t == me.self)
                    me.interrupt();
                else
                    me.interrupt(t);
            return true;
        default: return false;
        }
    }

    /// Where a rule with a point means: the point, or that far from its first target.
    private static bool placeOf(ref CreatureContext me, const ref CreatureRule r, const(EntityRef)[] targets,
        out Location at)
    {
        at = r.at;
        if (r.target == RuleTarget.place)
            return true;
        if (!targets.length || !me.locationOf(targets[0], at))
            return false;
        at.x += r.at.x;
        at.y += r.at.y;
        at.z += r.at.z;
        at.orientation += r.at.orientation;
        return true;
    }

    private bool doMovement(ref CreatureContext me, const ref CreatureRule r, const(EntityRef)[] targets,
        EntityRef invoker)
    {
        Location at;
        switch (r.action)
        {
        case RuleAction.walkPath: startWalk(me, r, targets, invoker); return true;
        case RuleAction.pausePath:
            walk.paused = true;
            walk.waitLeft = r.what[0];
            me.moveTo(me.location, noPoint);
            raise(me, RuleEvent.pathPaused, EntityRef.init, walk.point + 1, walk.path);
            return true;
        case RuleAction.resumePath: resumeWalk(me); return true;
        case RuleAction.stopPath: endWalk(me, failed: r.what[2] != 0, stopped: true); return true;
        case RuleAction.run: running = r.what[0] != 0; walk.run = running; return true;
        case RuleAction.moveTo, RuleAction.jump:
            if (placeOf(me, r, targets, at))
            {
                if (r.action == RuleAction.jump)
                    me.moveNow(at, noPoint);
                else
                    me.moveTo(at, r.what[0], running);
            }
            return true;
        case RuleAction.moveBy:
            import std.math : cos, sin;

            foreach (t; targets)
                if (me.locationOf(t, at)) // (the point's y is ahead, its x to the right)
                {
                    const o = at.orientation;
                    const there = Location(at.x + cos(o) * r.at.y + sin(o) * r.at.x,
                        at.y + sin(o) * r.at.y - cos(o) * r.at.x, at.z + r.at.z, o);
                    if (t == me.self)
                        me.moveTo(there, noPoint, running);
                    else
                        me.moveCreature(t, there, noPoint, running);
                }
            return true;
        case RuleAction.wander:
            foreach (t; targets)
                if (t == me.self)
                    me.wander(r.what[0]);
            return true;
        case RuleAction.face:
            if (r.target == RuleTarget.place)
                me.faceAngle(r.at.orientation);
            else if (r.target == RuleTarget.self)
                me.faceAngle(home.orientation);
            else if (targets.length)
                me.face(targets[0]);
            return true;
        case RuleAction.setHome: home = me.location; return true;
        case RuleAction.pauseMovement:
            me.pausePathOf(me.self, paused: true);
            moveHeld = r.what[1];
            return true;
        case RuleAction.follow: startFollowing(me, r, targets); return true;
        case RuleAction.root: me.rooted(on: r.what[0] != 0); return true;
        case RuleAction.fly: me.flying(on: r.what[0] != 0); return true;
        case RuleAction.teleport:
            foreach (t; targets)
                if (t == me.self)
                    me.teleport(r.at);
                else if (t.isPlayer)
                    me.teleport(t, r.at);
            return true;
        default: return false;
        }
    }

    private bool doFight(ref CreatureContext me, const ref CreatureRule r, const(EntityRef)[] targets)
    {
        switch (r.action)
        {
        case RuleAction.attack:
            if (targets.length)
                me.attack(targets[0]);
            return true;
        case RuleAction.threat:
            foreach (t; targets)
                me.modifyThreat(t, cast(int) r.what[0] - cast(int) r.what[1]);
            return true;
        case RuleAction.threatAll:
            me.modifyThreat(EntityRef.init, cast(int) r.what[0] - cast(int) r.what[1]);
            return true;
        case RuleAction.addThreat:
            foreach (t; targets)
                me.addThreat(t, float(r.what[0]) - float(r.what[1]));
            return true;
        case RuleAction.autoAttack: me.melee(on: r.what[0] != 0); return true;
        case RuleAction.combatMovement: me.combatMovement(on: r.what[0] != 0); return true;
        case RuleAction.rangedMode: me.rangedMode(on: r.what[0] > 0, r.what[0]); return true;
        case RuleAction.evade, RuleAction.stopCombat:
            if (me.inCombat)
                me.evade();
            else if (r.action == RuleAction.evade)
                me.evadeHome();
            return true;
        case RuleAction.stopAttack: me.resetThreat(); return true;
        case RuleAction.zoneCombat: me.zoneCombat(); return true;
        case RuleAction.callForHelp: me.callForHelp(r.what[0]); return true;
        case RuleAction.healthRegeneration: me.healthRegeneration(r.what[0] != 0); return true;
        case RuleAction.corpseTime: me.corpseSeconds(r.what[0]); return true;
        case RuleAction.phases:
            foreach (one; targets)
                me.phasesOf(one, r.what[0]);
            return true;
        case RuleAction.flee: refused = !me.flee(); return true;
        case RuleAction.keepAlive:
            mortalAt = r.what[0] | r.what[1];
            me.deathPrevention(on: mortalAt != 0);
            return true;
        case RuleAction.die: me.die(); return true;
        case RuleAction.kill:
            foreach (t; targets)
                if (t == me.self)
                    me.die();
                else
                    me.setHealthPercent(0, t);
            return true;
        case RuleAction.healthPercent:
            foreach (t; targets)
                me.setHealthPercent(r.what[0], t);
            return true;
        default: return false;
        }
    }

    private bool doQuests(ref CreatureContext me, const ref CreatureRule r, const(EntityRef)[] targets)
    {
        const together = r.target == RuleTarget.invokerGroup || r.target == RuleTarget.tappers;
        switch (r.action)
        {
        case RuleAction.questEvent, RuleAction.groupQuestEvent, RuleAction.killCredit, RuleAction.failQuest:
            foreach (t; targets)
            {
                const player = playerOf(me, t);
                if (!player)
                    continue;
                if (r.action == RuleAction.failQuest)
                    me.failQuest(player, r.what[0]);
                else if (r.action == RuleAction.killCredit)
                {
                    if (together)
                        me.groupKillCredit(player, r.what[0]);
                    else
                        me.killCredit(player, r.what[0]);
                }
                else if (together || r.action == RuleAction.groupQuestEvent)
                    me.groupQuestEvent(player, r.what[0]);
                else
                    me.questEvent(player, r.what[0]);
            }
            return true;
        case RuleAction.giveItem, RuleAction.takeItem:
            foreach (t; targets)
                if (t.isPlayer && r.action == RuleAction.giveItem)
                    me.giveItem(t, r.what[0], r.what[1]);
                else if (t.isPlayer)
                    me.takeItem(t, r.what[0], r.what[1]);
            return true;
        default: return false;
        }
    }

    private bool doState(ref CreatureContext me, const ref CreatureRule r, const(EntityRef)[] targets)
    {
        const on = r.what[0] != 0;

        void flag(uint which)
        {
            foreach (t; targets)
                if (t.isCreature)
                    me.unitFlagsOf(t, which, on);
        }

        switch (r.action)
        {
        case RuleAction.faction:
            foreach (t; targets)
                if (t == me.self)
                    me.setFaction(r.what[0]);
                else
                    me.setFactionOf(t, r.what[0]);
            return true;
        case RuleAction.morph: me.display(r.what[1]); return true;
        case RuleAction.mount: me.mount(r.what[1]); return true;
        case RuleAction.react: me.reactState(cast(Reaction) (r.what[0] > 2 ? 2 : r.what[0])); return true;
        case RuleAction.changeEntry: me.changeEntry(r.what[0]); return true;
        case RuleAction.sheath: me.sheath(cast(Sheath) (r.what[0] > 2 ? 0 : r.what[0])); return true;
        case RuleAction.equip: me.equip(r.what[2], r.what[3], r.what[4]); return true;
        case RuleAction.equipment: me.restoreEquipment(); return true;
        case RuleAction.npcFlags: me.npcFlags(r.what[0]); npcFlagsNow = r.what[0]; npcFlagsSet = true; return true;
        case RuleAction.addNpcFlags, RuleAction.dropNpcFlags:
            const now = npcFlagsSet ? npcFlagsNow : me.templateNpcFlags;
            npcFlagsNow = r.action == RuleAction.addNpcFlags ? now | r.what[0] : now & ~r.what[0];
            npcFlagsSet = true;
            me.npcFlags(npcFlagsNow);
            return true;
        case RuleAction.unitFlags, RuleAction.dropUnitFlags:
            foreach (t; targets)
                if (t == me.self)
                    me.unitFlags(r.what[0], r.action == RuleAction.unitFlags);
                else if (t.isCreature)
                    me.unitFlagsOf(t, r.what[0], r.action == RuleAction.unitFlags);
            return true;
        case RuleAction.immuneToPlayers: flag(UnitFlag.immuneToPlayer); return true;
        case RuleAction.immuneToNpcs: flag(UnitFlag.immuneToNpc); return true;
        case RuleAction.uninteractible: flag(UnitFlag.uninteractible); return true;
        case RuleAction.bytesOn, RuleAction.bytesOff:
            if (r.what[1] == 0)
                foreach (t; targets)
                    me.standStateOf(t, cast(StandState) (r.action == RuleAction.bytesOn ? r.what[0] : 0));
            return true;
        case RuleAction.setPower:
            foreach (t; targets)
                me.setPower(t, cast(Power) r.what[0], r.what[1]);
            return true;
        case RuleAction.despawn:
            if (!targets.length && r.target == RuleTarget.none)
                me.despawn(r.what[0]);
            foreach (t; targets)
                me.despawn(t, r.what[0]);
            return true;
        default: return false;
        }
    }

    private uint npcFlagsNow;
    private bool npcFlagsSet;

    private bool doRules(ref CreatureContext me, const ref CreatureRule r, const(EntityRef)[] targets,
        EntityRef invoker)
    {
        switch (r.action)
        {
        case RuleAction.setPhase: phase = r.what[0]; return true;
        case RuleAction.addPhase:
            phase = phase + r.what[0] > r.what[1] ? phase + r.what[0] - r.what[1] : 0;
            return true;
        case RuleAction.randomPhase:
            uint n;
            while (n < 6 && r.what[n])
                ++n;
            phase = n ? r.what[me.random(n)] : 0;
            return true;
        case RuleAction.randomPhaseRange: phase = between(me, r.what[0], r.what[1]); return true;
        case RuleAction.keepTargets: keep(r.what[0], targets); return true;
        case RuleAction.shareTargets:
            foreach (ref k; kept)
                if (k.id == r.what[0] + 1 && k.targets.count && k.targets.who[0].isPlayer)
                    foreach (t; targets)
                        me.signal(t, shareSignal + r.what[0], cast(int) cast(uint) k.targets.who[0].guid);
            return true;
        case RuleAction.setData:
            foreach (t; targets)
                if (t == me.self)
                    raise(me, RuleEvent.dataSet, me.self, r.what[0], r.what[1]);
                else if (t.isCreature)
                    me.signal(t, dataSignal + r.what[0], r.what[1]);
            return true;
        case RuleAction.dungeonData: me.signalDungeon(r.what[0], r.what[1]); return true;
        case RuleAction.counter: count(me, r); return true;
        case RuleAction.setTimer: setTimer(me, r); return true;
        case RuleAction.fireTimer: raise(me, RuleEvent.timer, invoker, r.what[0]); return true;
        case RuleAction.fireRandomTimer:
            raise(me, RuleEvent.timer, invoker, between(me, r.what[0], r.what[1]));
            return true;
        case RuleAction.dropTimer:
            foreach (ref t; timers)
                if (t.id == r.what[0])
                    t.id = 0;
            return true;
        case RuleAction.startOver: startOver(me); raise(me, RuleEvent.reset); return true;
        case RuleAction.runList, RuleAction.runRandomList, RuleAction.runListInRange:
            runList(me, r, targets, invoker);
            return true;
        default: return doSummons(me, r, targets, invoker);
        }
    }

    private void runList(ref CreatureContext me, const ref CreatureRule r, const(EntityRef)[] targets, EntityRef invoker)
    {
        enum uint always = 2;
        uint which = r.what[0], when = always;
        if (r.action == RuleAction.runList)
            when = r.what[1];
        else if (r.action == RuleAction.runListInRange)
            which = between(me, r.what[0], r.what[1]);
        else
        {
            uint n;
            while (n < 6 && r.what[n])
                ++n;
            which = n ? r.what[me.random(n)] : 0;
        }
        bool own = true;
        foreach (t; targets)
            if (t.isCreature && t != me.self)
            {
                me.signal(t, listSignal + which, when);
                own = false;
            }
        if (own)
            startList(me, which, invoker, when, replace: r.action == RuleAction.runList && r.what[2]);
    }

    private bool doSummons(ref CreatureContext me, const ref CreatureRule r, const(EntityRef)[] targets,
        EntityRef invoker)
    {
        // How long TrinityCore's kinds of stay (1 to 8) last: 5 to 8 until it dies, the others their time.
        void bring(const ref CreatureRule s, Location at, EntityRef enemy)
        {
            const ms = s.what[1] >= 5 ? 0 : s.what[2];
            if (const made = me.summon(s.what[0], at, ms, enemy))
            {
                if (!enemy)
                    me.noticePlayers(made);
                raise(me, RuleEvent.summonedOne, made, s.what[0]);
            }
        }

        Location at;
        switch (r.action)
        {
        case RuleAction.summon:
            if (r.target == RuleTarget.place)
                bring(r, r.at, r.what[3] ? invoker : EntityRef.init);
            foreach (t; targets)
                if (placeOf(me, r, (&t)[0 .. 1], at))
                    bring(r, at, r.what[3] ? invoker : EntityRef.init);
            return true;
        case RuleAction.summonGroup:
            foreach (ref s; me.rules.group(creature, r.what[0]))
                bring(s, s.at, r.what[1] ? invoker : EntityRef.init);
            return true;
        case RuleAction.summonObject:
            if (placeOf(me, r, targets, at))
                me.summonObject(r.what[0], at, r.what[1]);
            return true;
        case RuleAction.useObject:
            foreach (t; targets)
                if (t.isGameObject)
                    me.useObject(t);
            return true;
        case RuleAction.resetObject:
            foreach (t; targets)
                if (t.isGameObject)
                    me.resetObject(t);
            return true;
        case RuleAction.respawnObject:
            me.respawnObjectsNear(r.whom[0], r.whom[1] ? r.whom[1] : 100, r.what[0]);
            return true;
        default: return false;
        }
    }

    private void count(ref CreatureContext me, const ref CreatureRule r)
    {
        Counter* slot = &counters[0];
        foreach_reverse (ref c; counters)
            if (!c.id)
                slot = &c;
        foreach (ref c; counters)
            if (c.id == r.what[0])
                slot = &c;
        slot.value = r.what[2] || slot.id != r.what[0] ? r.what[1] : slot.value + r.what[1];
        slot.id = r.what[0];
        raise(me, RuleEvent.counterSet, EntityRef.init, slot.id, slot.value);
    }

    private void setTimer(ref CreatureContext me, const ref CreatureRule r)
    {
        Timer* slot = &timers[0];
        foreach_reverse (ref t; timers)
            if (!t.id)
                slot = &t;
        foreach (ref t; timers)
            if (t.id == r.what[0])
                slot = &t;
        *slot = Timer(r.what[0], between(me, r.what[1], r.what[2]), [r.what[3], r.what[4]],
            r.what[5] ? r.what[5] : 100);
        ticking = true;
    }

    /// A signal came: data set on it, or a target handed over. Whether it was one of these.
    bool signalled(ref CreatureContext me, const ref Signal e)
    {
        if ((e.id & 0xFF00_0000) == dataSignal)
            raise(me, RuleEvent.dataSet, e.from, e.id - dataSignal, e.value);
        else if ((e.id & 0xFF00_0000) == shareSignal)
        {
            const EntityRef[1] one = [EntityRef(cast(uint) e.value)];
            keep(e.id - shareSignal, one[]);
        }
        else if ((e.id & 0xFF00_0000) == listSignal)
            startList(me, e.id - listSignal, e.from, cast(uint) e.value, replace: true);
        else
            return false;
        return true;
    }

    // -----------------------------------------------------------------------
    // Paths, and following
    // -----------------------------------------------------------------------

    private void startWalk(ref CreatureContext me, const ref CreatureRule r, const(EntityRef)[] targets,
        EntityRef invoker)
    {
        enum uint escorted = 0xFF_FFFE; // (kept among the targets, as its number there)
        walk = PathWalk(r.what[1]);
        walk.run = running = r.what[0] != 0;
        walk.repeat = r.what[2] != 0;
        walk.quest = r.what[3];
        walk.despawnMs = r.what[4];
        walk.active = me.waypointCountOf(walk.path) > 0;
        if (walk.quest)
        {
            const EntityRef[1] one = [playerOf(me, targets.length ? targets[0] : invoker)];
            keep(escorted, one[]);
            me.npcFlags(0);
        }
        goOn(me);
    }

    private void goOn(ref CreatureContext me)
    {
        Waypoint w;
        walk.waiting = false;
        if (walk.active && me.waypointOf(walk.path, walk.point, w))
            me.moveTo(w.at, pathPoint + walk.point, walk.run);
        else
            walk.active = false;
    }

    private void resumeWalk(ref CreatureContext me)
    {
        if (!walk.paused)
            return;
        walk.paused = false;
        raise(me, RuleEvent.pathResumed, EntityRef.init, walk.point + 1, walk.path);
        if (!walk.waiting)
            goOn(me);
    }

    private void tickWalk(ref CreatureContext me, int ms)
    {
        if (!walk.active || me.inCombat)
            return;
        if (walk.paused)
        {
            if (walk.waitLeft > 0 && (walk.waitLeft -= ms) <= 0)
                resumeWalk(me);
            return;
        }
        if (!walk.waiting)
        {
            if (!me.moving) // (a fight or a cast broke it off)
                goOn(me);
            return;
        }
        if ((walk.waitLeft -= ms) > 0)
            return;
        if (++walk.point < me.waypointCountOf(walk.path))
            goOn(me);
        else
            endWalk(me, failed: false, stopped: false);
    }

    /// Its script's `MovementDone`.
    void arrived(ref CreatureContext me, uint point)
    {
        if (point < pathPoint)
        {
            raise(me, RuleEvent.movementDone, EntityRef.init, point);
            return;
        }
        if (!walk.active || point - pathPoint != walk.point || walk.waiting)
            return;
        Waypoint w;
        me.waypointOf(walk.path, walk.point, w);
        walk.waiting = true;
        walk.waitLeft = w.waitMs;
        raise(me, RuleEvent.waypoint, lastInvoker, walk.point + 1, walk.path);
    }

    private void endWalk(ref CreatureContext me, bool failed, bool stopped)
    {
        if (!walk.active)
            return;
        const done = walk;
        walk.active = false;
        if (done.quest)
        {
            me.restoreNpcFlags();
            const uint[4] whom = [0xFF_FFFE, 0, 0, 0];
            foreach (player; targetsOf(me, RuleTarget.kept, whom, EntityRef.init).all)
                if (failed)
                    me.groupFailQuest(player, done.quest);
                else
                    me.groupQuestEvent(player, done.quest);
        }
        if (failed)
            return;
        if (stopped)
            raise(me, RuleEvent.pathStopped, EntityRef.init, done.point + 1, done.path);
        raise(me, RuleEvent.pathEnded, EntityRef.init, done.point < me.waypointCountOf(done.path) ? done.point + 1
            : done.point, done.path);
        if (done.despawnMs)
            me.despawn(done.despawnMs);
        else if (done.repeat && !stopped && !walk.active)
        {
            walk = done;
            walk.point = 0;
            goOn(me);
        }
    }

    private void startFollowing(ref CreatureContext me, const ref CreatureRule r, const(EntityRef)[] targets)
    {
        if (!targets.length)
        {
            following = Following.init;
            me.follow(EntityRef.init);
            return;
        }
        enum float degree = 3.14159265f / 180;
        me.follow(targets[0], r.what[0] ? r.what[0] : 2.5f, r.what[1] * degree);
        following = Following(r.what[2], r.what[3], r.what[4] != 0, r.what[2] != 0, 1000, targets[0]);
    }

    private void tickFollowing(ref CreatureContext me, int ms)
    {
        if (!following.active || (following.look -= ms) > 0)
            return;
        following.look = 1000;
        if (!closest(me, following.endsAt, 6))
            return;
        const done = following;
        following = Following.init;
        me.follow(EntityRef.init);
        const player = playerOf(me, done.leader);
        if (player && done.credit)
        {
            if (done.event)
                me.groupQuestEvent(player, done.credit);
            else
                me.groupKillCredit(player, done.credit);
        }
        raise(me, RuleEvent.followDone, player);
        me.despawn(5000);
    }

    /// It died: an escort's quest fails.
    void died(ref CreatureContext me, EntityRef killer)
    {
        list = 0;
        raise(me, RuleEvent.died, killer);
        endWalk(me, failed: true, stopped: false);
        following = Following.init;
        spoke = 0;
    }
}
