/**
 * EventAI's rows (`creature_ai_event`, `dmangos.world.creatures.eventai`) said as rules (`creature_rule`,
 * `dmangos.scripting.rulebook`), so that one interpreter runs both: a creature whose every row a rule says the same way
 * gets those rules; one with a row no rule says yet keeps its EventAI, and `translate` names that row's want. The rows
 * stay the world's own (its fixes go on applying to them); the rules are made from them as they are read.
 *
 * What changes on the way: EventAI's phases run from 0 and a row names those it skips; a rule's run from 1 (0: none
 * set) and name those they run in. A creature with phases is therefore in its EventAI phase plus one, from its start
 * and after each evade. Each row's second and third actions are rules linked to the first. A row's repeat of none
 * (both 0) is half a second, EventAI's own beat. Texts become text groups of the creature's from `firstGroup`.
 */
module dmangos.world.data.eventairules;

import dmangos.scripting.rulebook;
import dmangos.world.creatures.eventai : ActionType, castAuraNotPresent, castForceTargetSelf, castInterruptPrevious,
    castTriggered, EventAiAction, eventCombatAction, eventHeroicOnly, eventNormalOnly, eventRepeatable, EventAiData, EventAiEvent,
    EventTarget, EventType;

/**
 * Whether this version's creatures run their EventAI as rules, those whose every row a rule says: off on each until
 * its creatures are seen to do the same both ways (`dmangos.world.tests.eventaiparity` is the start).
 */
enum bool eventAiAsRules = false;

/// The first text group of the lines made from EventAI's texts (above those of the database's rules).
enum uint firstGroup = 200;

/// A creature's EventAI as rules, and the text groups they say from.
struct Translated
{
    CreatureRule[] rules;
    uint[][uint] lines; /// broadcast texts by text group
}

/**
 * `events` (a creature's EventAI rows, or one spawn's with its creature's) as rules, the text groups numbered on from
 * `group` (which it moves on); null if done, else what the first row no rule says needs.
 */
string translate(const(EventAiEvent)[] events, const EventAiData data, ref uint group, out Translated said)
{
    import std.algorithm.searching : any;

    const phased = events.any!(e => e.inversePhaseMask != 0 || e.actions[].any!(a => a.type == ActionType.setPhase
        || a.type == ActionType.incPhase || a.type == ActionType.randomPhase || a.type == ActionType.randomPhaseRange));
    auto maker = Maker(data, phased, group);
    if (phased)
        maker.add(phaseOne(RuleEvent.started));
    foreach (ref e; events)
        if (const why = maker.row(e))
            return why;
    if (phased)
        maker.add(phaseOne(RuleEvent.evaded)); // (last: after the row's own evade rules, as EventAI)
    if (maker.rules.length > 64)
        return "more than 64 rules";
    group = maker.group;
    said = Translated(maker.rules, maker.lines);
    return null;
}

/// A rule that puts it in phase 1 (EventAI's 0) when `event` happens.
private CreatureRule phaseOne(RuleEvent event)
{
    CreatureRule r;
    r.event = event;
    r.action = RuleAction.setPhase;
    r.what[0] = 1;
    r.target = RuleTarget.self;
    return r;
}

private struct Maker
{
    const EventAiData data;
    bool phased;
    uint group;
    CreatureRule[] rules;
    uint[][uint] lines;

    void add(CreatureRule r)
    {
        r.id = cast(uint) rules.length + 1;
        rules ~= r;
    }

    /// One row: its event's rule with its first action, the others linked to it.
    string row(const ref EventAiEvent e)
    {
        CreatureRule head;
        if (const why = event(e, head))
            return why == skipped ? null : why;
        bool first = true;
        size_t last;
        foreach (i, ref a; e.actions)
            if (a.type != ActionType.none)
                last = i;
        foreach (i, ref a; e.actions)
        {
            if (a.type == ActionType.none)
                continue;
            CreatureRule r = first ? head : CreatureRule.init;
            if (!first)
                r.event = RuleEvent.link;
            if (const why = action(a, i == last, r))
                return why;
            if ((e.flags & eventCombatAction) && first)
            {
                // Its first action must go, or it waits and tries again: a cast or a flight can say so; the rest
                // always go.
                if (a.type == ActionType.castSpell || a.type == ActionType.fleeForAssist)
                    r.flags |= CreatureRule.untilDone;
                else if (!alwaysGoes(a))
                    return "a combat action that may fail, not a cast or a flight";
            }
            if (!first)
                rules[$ - 1].link = cast(uint) rules.length + 1;
            add(r);
            first = false;
        }
        return null;
    }

    private static bool alwaysGoes(const ref EventAiAction a)
    {
        switch (a.type)
        {
        case ActionType.emote, ActionType.sound, ActionType.autoAttack, ActionType.combatMovement, ActionType.setPhase,
            ActionType.incPhase, ActionType.evade, ActionType.callForHelp, ActionType.setStandState,
            ActionType.setReactState, ActionType.setFaction, ActionType.die, ActionType.zoneCombatPulse,
            ActionType.forceDespawn, ActionType.setDeathPrevention, ActionType.setRangedMode, ActionType.threatAllPct:
            return true;
        case ActionType.text:
            return a.params[0] > 0;
        default:
            return false;
        }
    }

    enum string skipped = "-"; // a row that never goes: nothing to say

    /// The rule of `e`'s event (without its action); `skipped` if it never goes.
    string event(const ref EventAiEvent e, ref CreatureRule r)
    {
        const p = e.params;
        static uint u(int v) { return v > 0 ? v : 0; }
        // A repeat of none is EventAI's next beat.
        static uint[2] again(int low, int high) { return low <= 0 && high <= 0 ? [500u, 500u] : [u(low), u(high)]; }

        if (e.flags & ~(eventRepeatable | eventNormalOnly | eventHeroicOnly | eventCombatAction))
            return "event flags of ranged or melee mode, or a random action";
        r.chance = cast(ubyte) (e.chance > 100 ? 100 : e.chance);
        r.flags = e.flags & (eventNormalOnly | eventHeroicOnly); // (the same bits as a rule's)
        if (e.inversePhaseMask)
            r.phases = ~e.inversePhaseMask; // (its phase p is the rule's p + 1: bit p)
        const repeats = (e.flags & eventRepeatable) != 0;
        bool timed = true; // an event that waits its repeat after it went
        with (EventType) switch (e.type)
        {
        case timerInCombat, timerOutOfCombat, timerGeneric:
            if (p[1] < p[0])
                return skipped; // (never set)
            r.event = e.type == timerInCombat ? RuleEvent.inCombat : e.type == timerOutOfCombat ? RuleEvent.outOfCombat
                : RuleEvent.always;
            r.when = [u(p[0]), u(p[1]), again(p[2], p[3])[0], again(p[2], p[3])[1], 0];
            if (e.type == timerGeneric)
                r.flags |= CreatureRule.keptThroughReset; // (EventAI's goes on through an evade)
            break;
        case hp, mana, targetHp, targetMana:
            r.event = e.type == hp ? RuleEvent.health : e.type == mana ? RuleEvent.mana
                : e.type == targetHp ? RuleEvent.victimHealth : RuleEvent.victimMana;
            r.when = [u(p[1]), u(p[0]), again(p[2], p[3])[0], again(p[2], p[3])[1], 0]; // (EventAI: most, least)
            break;
        case range:
            r.event = RuleEvent.victimDistance;
            r.when = [u(p[0]), u(p[1]), again(p[2], p[3])[0], again(p[2], p[3])[1], 0];
            break;
        case aggro, death, evade, spawned, reachedHome:
            if ((e.type == death || e.type == spawned) && p[0] > 0)
                return "a death or spawn event with a condition";
            r.event = e.type == aggro ? RuleEvent.aggro : e.type == death ? RuleEvent.died : e.type == evade
                ? RuleEvent.evaded : e.type == spawned ? RuleEvent.respawned : RuleEvent.reachedHome;
            timed = false;
            break;
        case kill:
            r.event = RuleEvent.killed;
            r.when = [u(p[0]), u(p[1]), p[2] == 1 ? 1 : 0, 0, 0];
            break;
        case spellHit:
            r.event = RuleEvent.spellHit;
            r.when = [u(p[0]), p[0] ? 0 : cast(uint) p[1], u(p[2]), u(p[3]), 0]; // (a spell, or schools)
            break;
        case spellHitTarget:
            if (p[0] <= 0)
                return "a hit of its spell by school";
            r.event = RuleEvent.spellHitOther;
            r.when = [u(p[0]), 0, u(p[2]), u(p[3]), 0];
            break;
        case targetCasting:
            r.event = RuleEvent.victimCasting;
            r.when = [again(p[0], p[1])[0], again(p[0], p[1])[1], 0, 0, 0];
            break;
        case summonedUnit, summonedJustDied:
            r.event = e.type == summonedUnit ? RuleEvent.summonedOne : RuleEvent.summonDied;
            r.when = [u(p[0]), u(p[1]), u(p[2]), 0, 0];
            break;
        case aura, targetAura, missingAura, targetMissingAura:
        {
            const missing = e.type == missingAura || e.type == targetMissingAura;
            if (missing && p[1] > 1)
                return "fewer than so many stacks of an aura";
            r.event = e.type == aura || e.type == missingAura ? RuleEvent.hasAura : RuleEvent.victimHasAura;
            r.when = [u(p[0]), missing ? 0 : (p[1] > 1 ? p[1] : 1), u(p[2]), u(p[3]), 0];
            break;
        }
        case receiveEmote:
            if (p[1] > 0)
                return "an emote with a condition";
            r.event = RuleEvent.emote;
            r.when[0] = u(p[0]);
            timed = false;
            break;
        default:
            import std.conv : to;

            return "event " ~ e.type.to!string;
        }
        // Once: a row that does not repeat, or whose repeat is never set (EventAI turns it off).
        const repeat = e.type == EventType.kill || e.type == EventType.targetCasting ? p[0 .. 2]
            : e.type == EventType.summonedUnit || e.type == EventType.summonedJustDied ? p[1 .. 3] : p[2 .. 4];
        if (!repeats || (timed && repeat[1] < repeat[0]))
            r.flags |= CreatureRule.once;
        return null;
    }

    /// Action `a` as `r`'s (`last`: the row's last).
    string action(const ref EventAiAction a, bool last, ref CreatureRule r)
    {
        const p = a.params;
        static uint u(int v) { return v > 0 ? v : 0; }
        r.target = RuleTarget.self;
        with (ActionType) switch (a.type)
        {
        case text, textNew, chancedText: return say(a, last, r);
        case emote: r.action = RuleAction.emote; r.what[0] = u(p[0]); return null;
        case randomEmote:
        {
            r.action = RuleAction.randomEmote;
            size_t n;
            foreach (v; p)
                if (v > 0)
                    r.what[n++] = v;
            return null;
        }
        case sound: r.action = RuleAction.sound; r.what[0] = u(p[0]); return null;
        case castSpell:
        {
            const flags = cast(uint) p[2];
            if (flags & ~(castInterruptPrevious | castTriggered | castAuraNotPresent | castForceTargetSelf))
                return "a cast forced or without melee when out of mana";
            if (const why = target(p[1], r))
                return why;
            if (r.target == RuleTarget.none)
                return "a cast at nobody";
            r.action = flags & castForceTargetSelf ? RuleAction.castOnSelf : RuleAction.castSpell;
            r.what[0] = u(p[0]);
            r.what[1] = flags & (castInterruptPrevious | castTriggered | castAuraNotPresent); // (the same bits)
            return null;
        }
        case autoAttack: r.action = RuleAction.autoAttack; r.what[0] = p[0] != 0; return null;
        case combatMovement: r.action = RuleAction.combatMovement; r.what[0] = p[0] != 0; return null;
        case setPhase: r.action = RuleAction.setPhase; r.what[0] = u(p[0]) + 1; return null;
        case incPhase:
            r.action = RuleAction.addPhase;
            r.what[0] = u(p[0]);
            r.what[1] = p[0] < 0 ? -p[0] : 0;
            return null;
        case randomPhase:
        {
            r.action = RuleAction.randomPhase;
            size_t n;
            foreach (v; p)
                if (v >= 0 && v <= 31)
                    r.what[n++] = v + 1;
            return n ? null : "a random phase of none";
        }
        case randomPhaseRange:
            if (p[1] < p[0] || p[1] > 31 || p[0] < 0)
                return "a random phase of none";
            r.action = RuleAction.randomPhaseRange;
            r.what[0] = p[0] + 1;
            r.what[1] = p[1] + 1;
            return null;
        case evade: r.action = RuleAction.evade; return null;
        case fleeForAssist: r.action = RuleAction.flee; return null;
        case callForHelp: r.action = RuleAction.callForHelp; r.what[0] = u(p[0]); return null;
        case die: r.action = RuleAction.die; return null;
        case zoneCombatPulse: r.action = RuleAction.zoneCombat; return null;
        case forceDespawn: r.action = RuleAction.despawn; r.what[0] = u(p[0]); return null;
        case setDeathPrevention: r.action = RuleAction.keepAlive; r.what[0] = p[0] != 0; return null;
        case setStandState: r.action = RuleAction.bytesOn; r.what[0] = u(p[0]); return null;
        case setReactState: r.action = RuleAction.react; r.what[0] = u(p[0]); return null;
        case setFaction: r.action = RuleAction.faction; r.what[0] = u(p[0]); return null;
        case setSheath: r.action = RuleAction.sheath; r.what[0] = u(p[0]); return null;
        case setInstanceData: r.action = RuleAction.dungeonData; r.what = [u(p[0]), cast(uint) p[1], 0, 0, 0, 0]; return null;
        case updateTemplate: r.action = RuleAction.changeEntry; r.what[0] = u(p[0]); return null;
        case threatAllPct:
            r.action = RuleAction.threatAll;
            r.what[0] = u(p[0]);
            r.what[1] = p[0] < 0 ? -p[0] : 0;
            return null;
        case setRangedMode:
            r.action = RuleAction.rangedMode;
            r.what[0] = p[0] ? (p[1] > 0 ? p[1] : 20) : 0;
            return null;
        case morph, mount:
            if (p[0] > 0)
                return "a look of another creature's";
            r.action = a.type == morph ? RuleAction.morph : RuleAction.mount;
            r.what[1] = u(p[1]);
            return null;
        case removeAurasFromSpell, threatSinglePct, questEvent, killedMonster, attackStart, setUnitFlag,
            removeUnitFlag:
        {
            // (whom it is done to: the first number of some, the second of others)
            const whom = a.type == removeAurasFromSpell || a.type == attackStart ? p[0] : p[1];
            if (const why = target(whom, r))
                return why;
            switch (a.type)
            {
            case removeAurasFromSpell: r.action = RuleAction.removeAura; r.what[0] = u(p[1]); break;
            case threatSinglePct:
                r.action = RuleAction.threat;
                r.what[0] = u(p[0]);
                r.what[1] = p[0] < 0 ? -p[0] : 0;
                break;
            case questEvent: r.action = RuleAction.questEvent; r.what[0] = u(p[0]); break;
            case killedMonster: r.action = RuleAction.killCredit; r.what[0] = u(p[0]); break;
            case attackStart: r.action = RuleAction.attack; break;
            default:
                r.action = a.type == setUnitFlag ? RuleAction.unitFlags : RuleAction.dropUnitFlags;
                r.what[0] = cast(uint) p[0];
                break;
            }
            return null;
        }
        default:
            import std.conv : to;

            return "action " ~ (cast(ActionType) a.type).to!string;
        }
    }

    /// A text action as `r`'s: its lines a text group of the creature's.
    private string say(const ref EventAiAction a, bool last, ref CreatureRule r)
    {
        const p = a.params;
        static uint u(int v) { return v > 0 ? v : 0; }
        uint[] said;
        if (a.type == ActionType.text)
        {
            // (EventAI's: the first; or one of the first two; or of all three if the second and third are set)
            if (p[0] <= 0)
                return "a text of none";
            said = [u(p[0])];
            if (p[1] > 0)
                said ~= p[2] > 0 ? [u(p[1]), u(p[2])] : [u(p[1])];
        }
        else if (a.type == ActionType.textNew)
            said = p[2] ? data.textGroups.get(p[2], null).dup : p[0] > 0 ? [u(p[0])] : null;
        else
        {
            if (!last)
                return "a chanced text before other actions";
            r.chance = cast(ubyte) ((r.chance ? r.chance : 100) * (p[0] > 100 ? 100 : u(p[0])) / 100); // (and its event's)
            said = p[1] <= 0 ? null : p[2] > 0 ? [u(p[1]), u(p[2])] : [u(p[1])];
        }
        if (!said.length)
            return "a text of none";
        r.action = RuleAction.simpleTalk;
        r.what[0] = textGroup(said);
        return null;
    }

    /// EventAI's target `type` as a rule's.
    private static string target(int type, ref CreatureRule r)
    {
        switch (type)
        {
        case EventTarget.self: r.target = RuleTarget.self; return null;
        case EventTarget.hostile: r.target = RuleTarget.victim; return null;
        case EventTarget.actionInvoker: r.target = RuleTarget.invoker; return null;
        case EventTarget.playerInvoker: r.target = RuleTarget.tappers; return null; // (the player behind the invoker)
        case EventTarget.spawner: r.target = RuleTarget.owner; return null;
        case EventTarget.none: r.target = RuleTarget.none; return null;
        default:
            import std.conv : to;

            // (a pick from its threat list: EventAI's looks at the spell's reach and aura, a rule's does not)
            return "target " ~ (cast(EventTarget) type).to!string;
        }
    }

    /// The text group of `texts`: one already made for the same, else a new one.
    private uint textGroup(uint[] texts)
    {
        foreach (g, ref some; lines)
            if (some == texts)
                return g;
        lines[group] = texts;
        return group++;
    }
}

/**
 * The rules of the creatures whose EventAI is said as rules (`translate`), made on first ask, over the database's own
 * rules (`base`, if it has any). `prepare` tells whether a creature has them.
 */
final class EventAiRules : RuleBook
{
    private const EventAiData data;
    private RuleBook base;
    private const(CreatureRule)[][uint] ofCreature, ofSpawn;
    private bool[uint] refusedCreature, refusedSpawn; // (asked, and not said)
    private uint[][ulong] texts;
    private uint[uint] nextGroup;                   // by creature: its next text group

    ///
    this(const EventAiData data, RuleBook base)
    {
        this.data = data;
        this.base = base;
    }

    private static ulong both(uint a, uint b) pure nothrow @nogc @safe { return ulong(a) << 32 | b; }

    /// Whether the EventAI of creature `entry` at spawn `guid` (its creature's rows and its spawn's) is said as rules.
    bool prepare(uint entry, uint guid)
    {
        const own = data.bySpawn.get(guid, null);
        if (own.length)
        {
            if (guid in ofSpawn)
                return true;
            if (guid in refusedSpawn)
                return false;
        }
        else if (entry in ofCreature)
            return true;
        else if (entry in refusedCreature)
            return false;
        auto group = nextGroup.get(entry, firstGroup);
        Translated said;
        const why = translate(data.byCreature.get(entry, null) ~ own, data, group, said);
        if (why !is null)
        {
            if (own.length)
                refusedSpawn[guid] = true;
            else
                refusedCreature[entry] = true;
            return false;
        }
        if (own.length)
            ofSpawn[guid] = said.rules;
        else
            ofCreature[entry] = said.rules;
        nextGroup[entry] = group;
        foreach (g, some; said.lines)
            texts[both(entry, g)] = some;
        return true;
    }

    /**
     * How many creatures' EventAI the rules say, of how many with any; and for the rest, how many each want stops
     * (for the log at start-up). Every creature's own rows (not spawns').
     */
    size_t[string] survey(out size_t said, out size_t all) const
    {
        size_t[string] wants;
        foreach (entry, events; data.byCreature)
        {
            uint group = firstGroup;
            Translated t;
            ++all;
            if (const why = translate(events, data, group, t))
                ++wants[why];
            else
                ++said;
        }
        return wants;
    }

    const(CreatureRule)[] rulesOf(uint creature, uint spawn)
    {
        if (auto own = spawn in ofSpawn)
            return *own;
        if (auto kind = creature in ofCreature)
            return *kind;
        return base is null ? null : base.rulesOf(creature, spawn);
    }

    const(uint)[] lines(uint creature, uint group)
    {
        if (group >= firstGroup)
            if (auto said = both(creature, group) in texts)
                return *said;
        return base is null ? null : base.lines(creature, group);
    }

    const(CreatureRule)[] trigger(uint id) { return base is null ? null : base.trigger(id); }
    const(CreatureRule)[] object(uint entry) { return base is null ? null : base.object(entry); }
    const(CreatureRule)[] list(uint id) { return base is null ? null : base.list(id); }
    const(CreatureRule)[] group(uint creature, uint group) { return base is null ? null : base.group(creature, group); }
}

/// A row's actions become linked rules; its phases a rule's, one higher; its texts a group of the creature's.
unittest
{
    import dmangos.world.creatures.eventai : EventAiAction;

    auto data = new EventAiData;
    EventAiEvent aggro = {id: 1, type: EventType.aggro, chance: 100};
    aggro.actions[0] = EventAiAction(ActionType.text, [10, 11, 0]);
    aggro.actions[1] = EventAiAction(ActionType.setPhase, [1, 0, 0]);
    EventAiEvent bolt = {id: 2, type: EventType.timerInCombat, chance: 100, inversePhaseMask: 1,
        flags: eventRepeatable | eventCombatAction, params: [1000, 2000, 0, 0, 0, 0]};
    bolt.actions[0] = EventAiAction(ActionType.castSpell, [133, EventTarget.hostile, castTriggered]);
    uint group = firstGroup;
    Translated t;
    assert(translate([aggro, bolt], data, group, t) is null);
    with (t)
    {
        assert(rules.length == 5, "its start, the aggro and its link, the bolt, its evade");
        assert(rules[0].event == RuleEvent.started && rules[0].what[0] == 1, "phase 0 is the rules' 1");
        assert(rules[1].event == RuleEvent.aggro && rules[1].action == RuleAction.simpleTalk && rules[1].link == 3);
        assert(rules[2].event == RuleEvent.link && rules[2].what[0] == 2, "phase 1 is 2");
        assert(lines[rules[1].what[0]] == [10, 11]);
        assert(rules[3].event == RuleEvent.inCombat && rules[3].phases == ~1u && rules[3].when[0 .. 4] == [1000, 2000,
            500, 500], "not in phase 0; a repeat of none is half a second");
        assert(rules[3].flags == CreatureRule.untilDone && rules[3].what[1] == 2 && rules[3].target == RuleTarget.victim);
        assert(rules[4].event == RuleEvent.evaded && rules[4].what[0] == 1);
    }
    assert(group == firstGroup + 1);

    EventAiEvent random = {id: 3, type: EventType.aggro, chance: 100, flags: 0x20};
    random.actions[0] = EventAiAction(ActionType.emote, [1, 0, 0]);
    assert(translate([random], data, group, t) !is null, "one action of three at random: not yet");
}
