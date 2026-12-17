/**
 * The database's rules (`dmangos.scripting.rulebook`) of what is no creature: game objects (a cage opened, a shrine
 * prayed at) and area triggers. They mostly tell a creature near, credit a quest or bring someone in; a game object may
 * also run a list of steps, one after another.
 */
module dmangos.scripting.objectrules;

import dmangos.scripting.api;
import dmangos.scripting.rulebook;
import dmangos.scripting.ruledriven : dataSignal, listSignal, shareSignal;

private enum size_t most = 24;

/// Where a rule runs: whose it is, the player behind it, and the place it is at.
private struct Cause
{
    EntityRef self, player;
    Location at;
    uint keptAs; /// the number, plus one, the player is kept under (`keepTargets`)
}

/// Whether `r`'s conditions hold for the player behind it.
private bool holds(C)(ref C c, const ref CreatureRule r, EntityRef player)
{
    ubyte at;
    bool all = true, first = true;
    foreach (ref term; r.conditions)
    {
        if (!first && term.alternative != at)
        {
            if (all)
                return true;
            all = true;
        }
        first = false;
        at = term.alternative;
        bool so;
        const quest = term.values[0];
        switch (term.kind)
        {
        case 1: so = c.hasAura(player, quest); break;
        case 2: so = c.hasItem(player, quest); break;
        case 8: so = c.questStatus(player, quest) == QuestProgress.rewarded; break;
        case 9, 48: so = c.questStatus(player, quest) == QuestProgress.incomplete; break;
        case 14: so = c.questStatus(player, quest) == QuestProgress.none; break;
        case 28: so = c.questStatus(player, quest) == QuestProgress.complete; break;
        case 29: so = cast(bool) near(c, quest, term.values[1]); break;
        default: return false;
        }
        // (an objective's count under way: not yet so many, so a rule that asks for none yet, or not for all, runs)
        if (term.kind == 48 ? !so : so == term.negative)
            all = false;
    }
    return all;
}

private EntityRef near(ref GameObjectContext c, uint entry, float range)
{
    return c.creatureNearby(entry, range);
}

private EntityRef near(ref AreaTriggerContext c, uint entry, float range)
{
    return EntityRef.init; // (an area trigger asks about no creature)
}

private size_t creatures(C)(ref C c, const ref Cause cause, uint entry, float range, EntityRef[] into)
{
    static if (is(C == GameObjectContext))
        return c.creaturesNearby(entry, range, into);
    else
        return c.creaturesNear(cause.at, entry, range, into);
}

private size_t targetsOf(C)(ref C c, RuleTarget kind, const uint[4] whom, const ref Cause cause, EntityRef[] into)
{
    size_t one(EntityRef who)
    {
        into[0] = who;
        return who ? 1 : 0;
    }

    float range(uint given) { return given ? given : 100; }

    switch (kind)
    {
    case RuleTarget.self: return one(cause.self);
    case RuleTarget.invoker, RuleTarget.invokerGroup, RuleTarget.kept, RuleTarget.playersNear, RuleTarget.closestPlayer,
        RuleTarget.playersInRange:
        return one(cause.player);
    case RuleTarget.creature: return closest(c, cause, whom[1], 200, into);
    case RuleTarget.closestCreature: return closest(c, cause, whom[0], range(whom[1]), into);
    case RuleTarget.creaturesNear: return creatures(c, cause, whom[0], range(whom[1]), into);
    case RuleTarget.creaturesInRange: return creatures(c, cause, whom[0], range(whom[2]), into);
    case RuleTarget.object, RuleTarget.closestObject:
        static if (is(C == GameObjectContext))
            return kind == RuleTarget.object ? one(c.objectNearby(whom[1], 200))
                : one(c.objectNearby(whom[0], range(whom[1])));
        else
            return 0;
    default: return 0;
    }
}

private size_t closest(C)(ref C c, const ref Cause cause, uint entry, float range, EntityRef[] into)
{
    static if (is(C == GameObjectContext))
        into[0] = c.creatureNearby(entry, range);
    else
        into[0] = c.creatureNear(entry, cause.at, range);
    return into[0] ? 1 : 0;
}

/// Rule `r`'s action.
private void perform(C)(ref C c, const ref CreatureRule r, ref Cause cause)
{
    EntityRef[most] found;
    const targets = found[0 .. targetsOf(c, r.target, r.whom, cause, found[])];
    const player = cause.player;

    void tell(uint signal, int value)
    {
        foreach (t; targets)
            if (t.isCreature || t.isGameObject)
                c.signal(t, signal, value);
    }

    switch (r.action)
    {
    case RuleAction.keepTargets: cause.keptAs = r.what[0] + 1; break;
    case RuleAction.shareTargets:
        if (cause.keptAs == r.what[0] + 1 && player)
            tell(shareSignal + r.what[0], cast(int) cast(uint) player.guid);
        break;
    case RuleAction.setData: tell(dataSignal + r.what[0], r.what[1]); break;
    case RuleAction.runList: tell(listSignal + r.what[0], r.what[1]); break; // (its own list: `ObjectRules`)
    case RuleAction.killCredit: c.killCredit(player, r.what[0]); break;
    case RuleAction.questEvent, RuleAction.groupQuestEvent: c.questEvent(player, r.what[0]); break;
    case RuleAction.castOnSelf:
        foreach (t; targets)
            c.castSpell(t, r.what[0], t);
        break;
    case RuleAction.invokerCasts:
        foreach (t; targets)
            c.castSpell(player, r.what[0], t);
        break;
    case RuleAction.castByOthers:
        const uint[4] whose = [r.what[3], r.what[4], r.what[5], 0];
        EntityRef[most] casters;
        if (r.what[2] <= RuleTarget.max)
            foreach (by; casters[0 .. targetsOf(c, cast(RuleTarget) r.what[2], whose, cause, casters[])])
                foreach (t; targets)
                    c.castSpell(by, r.what[0], t);
        break;
    case RuleAction.summon:
        const ms = r.what[1] >= 5 ? 0 : r.what[2];
        if (r.target == RuleTarget.place)
            c.summon(r.what[0], r.at, ms, r.what[3] ? player : EntityRef.init);
        break;
    case RuleAction.attack:
        foreach (t; targets)
            c.attack(t, player);
        break;
    default:
        static if (is(C == GameObjectContext))
            performObject(c, r, targets, player);
        else if (r.action == RuleAction.teleport && player)
            c.teleport(player, r.at);
        break;
    }
}

private void performObject(ref GameObjectContext it, const ref CreatureRule r, const(EntityRef)[] targets,
    EntityRef player)
{
    switch (r.action)
    {
    case RuleAction.resetObject: it.open(open: false); break;
    case RuleAction.useObject:
        foreach (t; targets)
            if (t.isGameObject)
                it.open(t, open: true);
        break;
    case RuleAction.activateObject: it.open(open: true); break;
    case RuleAction.despawn:
        foreach (t; targets)
            if (t == it.self)
                it.usedUp();
        break;
    case RuleAction.emote:
        foreach (t; targets)
            if (t.isCreature)
                it.emote(t, r.what[0]);
        break;
    case RuleAction.talk:
        foreach (t; targets)
        {
            const lines = t.isCreature ? it.rules.lines(t.entry, r.what[0]) : null;
            if (lines.length)
                it.sayAs(t, lines[it.random(cast(uint) lines.length)], player);
        }
        break;
    case RuleAction.sound: it.playSound(r.what[0]); break;
    case RuleAction.summonObject:
        it.summonObject(r.what[0], r.target == RuleTarget.place ? r.at : it.location, r.what[1]);
        break;
    default: break;
    }
}

/// The rules of an area trigger a player walked into.
void runTrigger(ref AreaTriggerContext c, const ref TriggerEntered e)
{
    if (c.rules is null)
        return;
    const all = c.rules.trigger(e.trigger);
    auto cause = Cause(EntityRef.init, e.player, e.at);
    foreach (ref r; all)
        if (r.event != RuleEvent.link && holds(c, r, e.player))
        {
            perform(c, r, cause);
            for (const(CreatureRule)* next = linked(all, r); next !is null; next = linked(all, *next))
                perform(c, *next, cause);
        }
}

/// The rule `r` links to (a later one: no loop).
private const(CreatureRule)* linked(const(CreatureRule)[] all, const ref CreatureRule r)
{
    if (r.link > r.id)
        foreach (ref other; all)
            if (other.id == r.link && other.event == RuleEvent.link)
                return &other;
    return null;
}

/// The rules of a game object: a component of its script `rule_driven`, told of its events.
struct ObjectRules
{
    private uint list, listStep;
    private int listWait;
    private Cause listCause;

    @property bool busy() const pure nothrow @nogc @safe { return list != 0; }

    /// `event` happened, by `player`; `a` and `b` are its numbers.
    void raise(ref GameObjectContext it, RuleEvent event, EntityRef player, uint a = 0, uint b = 0)
    {
        if (it.rules is null)
            return;
        const all = it.rules.object(it.self.entry);
        auto cause = Cause(it.self, player, it.location);
        foreach (ref r; all)
        {
            if (r.event != event || (r.when[0] && r.when[0] != a) || !holds(it, r, player))
                continue;
            if ((event == RuleEvent.gossipChosen || event == RuleEvent.dataSet) && (r.when[0] != a || r.when[1] != b))
                continue;
            act(it, r, cause);
            for (const(CreatureRule)* next = linked(all, r); next !is null; next = linked(all, *next))
                act(it, *next, cause);
        }
    }

    private void act(ref GameObjectContext it, const ref CreatureRule r, ref Cause cause)
    {
        if (r.action != RuleAction.runList || r.target != RuleTarget.self)
            return perform(it, r, cause);
        const steps = it.rules.list(r.what[0]);
        if (list || !steps.length)
            return;
        list = r.what[0];
        listStep = 0;
        listWait = pause(it, steps[0]);
        listCause = cause;
        tick(it, 0);
    }

    private static int pause(ref GameObjectContext it, const ref CreatureRule step)
    {
        const spread = step.when[1] > step.when[0] ? it.random(step.when[1] - step.when[0] + 1) : 0;
        return step.when[0] + spread;
    }

    void tick(ref GameObjectContext it, int ms)
    {
        listWait -= ms;
        while (list && listWait <= 0)
        {
            const steps = it.rules.list(list);
            if (listStep >= steps.length)
            {
                list = 0;
                return;
            }
            const step = &steps[listStep++];
            if (listStep < steps.length)
                listWait += pause(it, steps[listStep]);
            if (holds(it, *step, listCause.player))
                perform(it, *step, listCause);
        }
    }
}
