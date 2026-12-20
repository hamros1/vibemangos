/**
 * EventAI's rows and the rules made of them (`dmangos.world.data.eventairules`) run side by side on one made-up fight:
 * the same casts at the same ones, the same lines and emotes, the same flights and phases, at the same moments (within
 * EventAI's half-second beat). The rows are real creatures' of 1.12 (`classicworld`), with their chances made sure and
 * their times made even, for the two interpreters' dice differ.
 */
module dmangos.world.tests.eventaiparity;

version (unittest):

import std.format : format;
import dmangos.content.testhost : creatureRef, TestCreature;
import dmangos.scripting.api;
import dmangos.scripting.rulebook : EventAiCastingHost, RuleBook, RuleEvent;
import dmangos.scripting.ruledriven : RuleRunner;
import dmangos.world.creatures.eventai;
import dmangos.world.data.eventairules : EventAiRules;

private enum ulong selfGuid = 1, victimGuid = 2;

/// What both sides see, and what they did ("cast 133 victim", "text 10", "phase 2") with when.
private final class Fight
{
    int now;
    bool fighting;
    uint health = 100, victimHealth = 100, victimMana = 100;
    float distance = 3;
    uint[uint][2] ownAuras, victimAuras; // each side's own
    string[][2] did;  // EventAI's, the rules'
    int[][2] at;

    void note(size_t side, string what)
    {
        did[side] ~= what;
        at[side] ~= now;
    }

    void castBy(size_t side, uint spell, bool atVictim)
    {
        note(side, format!"cast %s %s"(spell, atVictim ? "victim" : "self"));
        auto auras = atVictim ? &victimAuras[side] : &ownAuras[side];
        const stacks = (*auras).get(spell, 0);
        (*auras)[spell] = stacks < 5 ? stacks + 1 : 5;
    }
}

/// EventAI's side.
private final class Rows : Scripted
{
    Fight f;
    this(Fight f) { this.f = f; }

    uint healthPercent() { return f.health; }
    uint manaPercent() { return 100; }
    @property bool fighting() { return f.fighting; }
    bool hasOwnAura(uint spell) { return (spell in f.ownAuras[0]) !is null; }
    bool victimCasting() { return false; }
    ulong lowestHpFriendly(float, uint, bool, scope const(EventAiAction)[], out bool) { return 0; }
    void scriptSound(uint sound) { f.note(0, format!"sound %s"(sound)); }
    void scriptUnitFlags(ulong, uint flags, bool set) { f.note(0, format!"flags %s %s"(flags, set)); }
    void scriptMelee(bool on) { f.note(0, format!"melee %s"(on)); }
    void scriptRemoveAura(ulong, uint spell) { f.note(0, format!"unaura %s"(spell)); }
    void scriptInterruptChannel() { f.note(0, "interrupt channel"); }
    bool scriptSetSpellList(uint id) { f.note(0, format!"spell list %s"(id)); return true; }
    bool scriptSetImmunitySet(uint id) { f.note(0, format!"immunity set %s"(id)); return true; }
    void scriptDespawn(uint delay) { f.note(0, "despawn"); }
    void scriptDespawnSummon(ulong guid) {}
    void scriptDeathPrevention(bool on) { f.note(0, format!"death prevention %s"(on)); }
    void scriptReactState(uint state) { f.note(0, format!"react %s"(state)); }
    void scriptRelay(int, ulong) {}
    void scriptFaction(uint faction) { f.note(0, format!"faction %s"(faction)); }
    void scriptMorph(uint, uint) {}
    void scriptMount(uint, uint) {}
    void scriptSheath(uint) {}
    void scriptDie() { f.note(0, "die"); }
    void scriptZoneCombatPulse() {}
    void scriptInstanceData(uint, int) {}
    void scriptThreatPercent(ulong, int) {}
    void scriptUnitField(ulong, uint, uint) {}
    void scriptWalk(uint) {}
    void scriptFace(ulong, bool) {}
    void scriptImmobilized(bool, bool) {}
    bool scriptUpdateTemplate(uint) { return false; }
    void scriptQuestEvent(uint, ulong, bool) {}
    void scriptKillCredit(uint, ulong) {}
    void scriptThrowAiEvent(uint, float, ulong) {}
    bool scriptSummon(uint, ulong, uint, uint) { return false; }
    uint victimHealthPercent() { return f.fighting ? f.victimHealth : uint.max; }
    float victimDistance() { return f.distance; }
    ulong targetFor(int type, ulong invoker)
    {
        return type == EventTarget.self ? selfGuid : type == EventTarget.hostile ? (f.fighting ? victimGuid : 0)
            : type == EventTarget.actionInvoker ? invoker : 0;
    }
    bool scriptCast(uint spell, ulong target, uint flags, bool)
    {
        if ((flags & castAuraNotPresent) && auraStacks(target == victimGuid, spell))
            return false;
        f.castBy(0, spell, target == victimGuid);
        return true;
    }
    void scriptText(uint text, ulong) { f.note(0, format!"text %s"(text)); }
    void scriptEmote(uint emote) { f.note(0, format!"emote %s"(emote)); }
    void scriptStandState(uint state) { f.note(0, format!"stand %s"(state)); }
    bool scriptFlee() { f.note(0, "flee"); return true; }
    bool scriptRetreat() { f.note(0, "retreat"); return true; }
    void scriptCallForHelp(float) { f.note(0, "call for help"); }
    void scriptEvade() { f.note(0, "evade"); }
    void scriptAttack(ulong) {}
    void scriptCombatMovement(bool on) { f.note(0, format!"chase %s"(on)); }
    bool ranged;
    void scriptRangedMode(bool on, float distance) { ranged = on; f.note(0, format!"ranged %s %s"(on, distance)); }
    @property bool rangedMode() { return ranged; }
    uint auraStacks(bool onVictim, uint spell) { return (onVictim ? f.victimAuras : f.ownAuras)[0].get(spell, 0); }
    uint victimManaPercent() { return f.fighting ? f.victimMana : uint.max; }
    ulong crowdControlledFriend(float) { return 0; }
    ulong friendMissingBuff(uint, bool) { return 0; }
    ulong attackerWithin(float, float) { return 0; }
    bool besideVictim(bool) { return false; }
    bool victimUnreachable() { return false; }
    ulong moreTargetFor(int type, ulong invoker, uint, uint) { return 0; }
    void scriptRangedMovement(float, float) {}
    void scriptChangeMovement(uint, int, bool) {}
    void scriptPauseWaypoints(bool) {}
    bool spawnedIn(uint condition, uint) { return condition == 0; }
    bool conditionMet(uint, ulong) { return false; }
}

/// The rules' side: a test creature that sees the same fight.
private final class Ruled : TestCreature, EventAiCastingHost
{
    Fight f;
    RuleBook book;
    uint difficultyEntry;
    bool castAllowed = true, casting;
    uint castAttempts, observedCastFlags;
    this(Fight f, RuleBook book, uint entry)
    {
        this.f = f;
        this.book = book;
        me = creatureRef(entry);
    }

    override RuleBook hostRules() { return book; }
    override uint hostEntryOf(EntityRef who)
    {
        return who == me && difficultyEntry ? difficultyEntry : super.hostEntryOf(who);
    }

    override uint hostHealthPercent() { return f.health; }
    override bool hostInCombat() { return f.fighting; }
    override EntityRef hostVictim() { return f.fighting ? player : EntityRef.init; }
    override uint hostHealthPercentOf(EntityRef who) { return who == player ? f.victimHealth : f.health; }
    override int hostPowerOf(EntityRef who, ubyte kind) { return who == player && kind == 0 ? f.victimMana : -1; }
    override int hostMaxPowerOf(EntityRef who, ubyte kind) { return who == player && kind == 0 ? 100 : -1; }
    override float hostDistanceTo(EntityRef) { return f.distance; }
    override bool hostUnitTest(EntityRef, uint, uint, int) { return false; }
    override uint hostAuraStacks(EntityRef who, uint spell)
    {
        return (who == player ? f.victimAuras : f.ownAuras)[1].get(spell, 0);
    }
    override bool hostHasAura(EntityRef who, uint spell) { return hostAuraStacks(who, spell) > 0; }
    override bool hostCasting() { return casting; }
    bool scriptCast(uint spell, ulong target, uint flags, bool)
    {
        ++castAttempts;
        observedCastFlags = flags;
        const who = EntityRef(target);
        if (!castAllowed || ((flags & castAuraNotPresent) && hostHasAura(who, spell)))
            return false;
        f.castBy(1, spell, who == player);
        return true;
    }
    override ActionResult hostSayBroadcast(EntityRef, uint text, EntityRef)
    {
        f.note(1, format!"text %s"(text));
        return ActionResult.ok;
    }
    override void hostEmote(uint emote) { f.note(1, format!"emote %s"(emote)); }
    override void hostUnitFlags(uint flags, bool set) { f.note(1, format!"flags %s %s"(flags, set)); }
    override ActionResult hostEmoteOf(EntityRef, uint emote)
    {
        f.note(1, format!"emote %s"(emote));
        return ActionResult.ok;
    }
    override bool hostFlee() { f.note(1, "flee"); return true; }
    override void hostCallForHelp(float) { f.note(1, "call for help"); }
    override void hostRangedMode(bool on, float distance) { f.note(1, format!"ranged %s %s"(on, distance)); }
    override void hostMelee(bool on) { f.note(1, format!"melee %s"(on)); }
    override void hostCombatMovement(bool on) { f.note(1, format!"chase %s"(on)); }
    override void hostDespawn(uint) { f.note(1, "despawn"); }
    override void hostDie() { f.note(1, "die"); }
    override void hostEvade() { f.note(1, "evade"); }
    override void hostReactState(Reaction r) { f.note(1, format!"react %s"(cast(uint) r)); }
    override void hostSetFaction(uint faction) { f.note(1, format!"faction %s"(faction)); }
    override void hostDeathPrevention(bool on) { f.note(1, format!"death prevention %s"(on)); }
}

/**
 * Creature `entry`'s `rows` both ways through one fight: spawned, idle, a fight in which it and its victim lose
 * health, a player emotes at it, a spell hits it, its victim steps away and back, it kills someone; it evades and goes
 * home; a second fight in which it dies. Fails at the first thing one side did and the other did not, then.
 */
private Fight bothWays(uint entry, EventAiEvent[] rows, EventAiData data, int walkHomeMs = 0)
{
    even(rows);
    foreach (ref r; rows)
        r.creature = entry;
    data.byCreature[entry] = rows;
    auto book = (new EventAiRules(data, null)).forCreature(entry, 1);
    assert(book !is null, format!"creature %s: its rows are not said as rules"(entry));

    auto f = new Fight;
    auto rowsSide = new Rows(f);
    auto ai = new EventAI(rows, data);
    auto host = new Ruled(f, book, entry);
    auto me = CreatureContext(host);
    RuleRunner rules;
    const victim = host.player;
    uint[][2] phases;

    void both(scope void delegate() eventAi, scope void delegate() ruled)
    {
        eventAi();
        ruled();
    }

    rules.begin(me);
    void run(int until)
    {
        for (; f.now < until; f.now += 100)
        {
            ai.update(rowsSide, 100);
            rules.tick(me, 100);
            if (f.now % 500 == 0)
            {
                const p = ai.currentPhase, q = rules.currentPhase ? rules.currentPhase - 1 : 0;
                if (!phases[0].length || phases[0][$ - 1] != p)
                    phases[0] ~= p;
                if (!phases[1].length || phases[1][$ - 1] != q)
                    phases[1] ~= q;
            }
            if (f.fighting)
            {
                f.health = f.health > 2 ? f.health - (f.now % 300 == 0) : f.health;
                f.victimHealth = f.victimHealth > 5 ? f.victimHealth - (f.now % 400 == 0) : f.victimHealth;
                f.victimMana = f.victimMana > 5 ? f.victimMana - (f.now % 400 == 0) : f.victimMana;
            }
        }
    }

    void fight()
    {
        f.fighting = true;
        both(() => ai.combatStarted(rowsSide, victimGuid), () => rules.raise(me, RuleEvent.aggro, victim));
    }

    run(3000);
    fight();
    run(10_000);
    both(() => ai.receivedEmote(rowsSide, victimGuid, 78), () => rules.raise(me, RuleEvent.emote, victim, 78));
    run(12_000);
    both(() => ai.spellHit(rowsSide, victimGuid, 133, 4), () => rules.raise(me, RuleEvent.spellHit, victim, 133, 4));
    run(18_000);
    f.distance = 25;
    run(22_000);
    f.distance = 3;
    both(() => ai.killed(rowsSide, 9), () => rules.raise(me, RuleEvent.killed, EntityRef(9))); // (a player)
    run(33_000);
    f.fighting = false;
    f.health = f.victimHealth = f.victimMana = 100;
    f.victimAuras = typeof(f.victimAuras).init;
    both(() => ai.evaded(rowsSide), () => rules.raise(me, RuleEvent.evaded));
    f.now += walkHomeMs; // CreatureAI pauses both interpreters while it runs home.
    both(() => ai.reachedHome(rowsSide), () {
        rules.startOver(me);
        rules.raise(me, RuleEvent.reset);
        rules.raise(me, RuleEvent.reachedHome);
    });
    run(40_000);
    fight();
    run(55_000);
    f.fighting = false;
    both(() => ai.died(rowsSide, victimGuid), () => rules.died(me, victim));
    run(56_000);
    compare(f, phases, entry);
    return f;
}

/// `rows` made sure and even: each side's dice are its own, so their chances are 100, their times fixed, on EventAI's
/// beat; a text of one line.
private void even(EventAiEvent[] rows)
{
    foreach (ref r; rows)
    {
        r.chance = 100;
        if (r.type == EventType.timerInCombat || r.type == EventType.timerOutOfCombat || r.type == EventType.timerGeneric)
            r.params[1] = r.params[0];
        const timer = r.type == EventType.timerInCombat || r.type == EventType.timerOutOfCombat
            || r.type == EventType.timerGeneric;
        foreach (i; timer ? [0, 1, 2, 3] : [2, 3]) // (the times, not a spell)
            r.params[i] = r.params[i] / 500 * 500;
        if (r.type == EventType.timerInCombat || r.type == EventType.timerOutOfCombat || r.type == EventType.timerGeneric
            || r.type == EventType.hp || r.type == EventType.range || r.type == EventType.targetHp
            || r.type == EventType.targetMana || r.type == EventType.aura || r.type == EventType.missingAura
            || r.type == EventType.targetAura || r.type == EventType.targetMissingAura)
            r.params[3] = r.params[2];
        foreach (ref a; r.actions)
            if (a.type == ActionType.text)
                a.params[1] = a.params[2] = 0;
    }
}

/// Each thing done as often by both sides, each time within EventAI's beat of the other; and the same phases.
private void compare(Fight f, uint[][2] phases, uint entry)
{
    int[][string] when(size_t side)
    {
        int[][string] times;
        foreach (i, what; f.did[side])
            times[what] ~= f.at[side][i];
        return times;
    }

    const rowsDid = when(0), rulesDid = when(1);
    assert(rowsDid.length, format!"creature %s: its rows did nothing in the fight"(entry));
    foreach (what, times; rowsDid)
    {
        const other = rulesDid.get(what, null);
        assert(other.length == times.length, format!"creature %s: %s %s times by its rows, %s by its rules (%s, %s)"(
            entry, what, times.length, other.length, times, other));
        foreach (i, t; times)
            assert(t - other[i] <= 600 && other[i] - t <= 600, format!"creature %s: %s at %s by its rows, at %s by its rules"(
                entry, what, t, other[i]));
    }
    foreach (what, times; rulesDid)
        assert(what in rowsDid, format!"creature %s: %s by its rules only (%s)"(entry, what, times));
    assert(phases[0] == phases[1], format!"creature %s: its rows' phases %s, its rules' %s"(entry, phases[0], phases[1]));
}

@("EventAI idle delays restart at home after a walk, and generic one-shots stay spent")
unittest
{
    import std.algorithm.searching : count;

    auto data = new EventAiData;
    with (ActionType) with (EventType)
    {
        // Ivar's fixed two-second Foul Odor timer must wait until after the walk home.
        auto ivar = bothWays(1971, [row(197101, timerOutOfCombat, 0, 0, [0, 0, 0, 0], act(castSpell, 26047, 0)),
            row(197102, timerOutOfCombat, 0, 0, [2000, 2000, 0, 0], act(castSpell, 7667, 0))], data, 4000);
        foreach (side; 0 .. 2)
        {
            int[] odor;
            foreach (i, action; ivar.did[side])
                if (action == "cast 7667 self")
                    odor ~= ivar.at[side][i];
            assert(odor.length == 2 && odor[0] >= 1900 && odor[0] <= 2400
                && odor[1] >= 38_900 && odor[1] <= 39_400);
        }

        // Eliza drops her spawning flag once, even if a fight ends and she resets.
        auto eliza = bothWays(314, [row(31402, timerGeneric, 0, 0, [4000, 4000, 0, 0],
            act(removeUnitFlag, 256, EventTarget.self))], data, 2500);
        assert(eliza.did[0].count("flags 256 false") == 1);
    }
}

/// A row of `creature_ai_event`, as `classicworld` has it.
private EventAiEvent row(uint id, ubyte type, uint inverse, uint flags, int[4] when, EventAiAction[] actions...)
{
    EventAiEvent e = {id: id, type: type, inversePhaseMask: inverse, chance: 100, flags: flags};
    e.params[0 .. 4] = when;
    foreach (i, a; actions)
        e.actions[i] = a;
    return e;
}

private EventAiAction act(ubyte type, int a = 0, int b = 0, int c = 0) { return EventAiAction(type, [a, b, c]); }

@("an EventAI combat action waits for a successful cast by its target")
unittest
{
    enum entry = 40, spell = 133;
    enum flags = castForceTargetSelf | castTriggered | castAuraNotPresent;
    auto data = new EventAiData;
    data.byCreature[entry] = [row(4001, EventType.timerInCombat, 0, eventCombatAction, [500, 500, 5000, 5000],
        act(ActionType.castSpell, spell, EventTarget.hostile, flags), act(ActionType.emote, 66))];
    auto book = (new EventAiRules(data, null)).forCreature(entry, 1);
    assert(book !is null);
    auto f = new Fight;
    f.fighting = true;
    auto host = new Ruled(f, book, entry);
    auto me = CreatureContext(host);
    RuleRunner rules;
    rules.begin(me);

    host.casting = true;
    host.castAllowed = false;
    rules.tick(me, 500);
    assert(host.castAttempts == 1 && host.observedCastFlags == flags, "the EventAI cast sees its flags while busy");
    assert(f.did[1].length == 0, "a refused cast must leave its linked action pending");

    host.castAllowed = true;
    rules.tick(me, 499);
    assert(f.did[1].length == 0);
    rules.tick(me, 1);
    assert(f.did[1] == ["cast 133 victim", "emote 66"] && host.castAttempts == 2);
}

@("a translated creature uses its spawn, original entry and difficulty rows")
unittest
{
    enum uint original = 7, reshaped = 8, difficultyTemplate = 70, spawn = 1;
    auto data = new EventAiData;
    data.byCreature[original] = [
        row(1, EventType.aggro, 0, eventNormalOnly, [0, 0, 0, 0], act(ActionType.text, 100)),
        row(2, EventType.aggro, 0, eventHeroicOnly, [0, 0, 0, 0], act(ActionType.text, 200)),
    ];
    data.byCreature[reshaped] = [
        row(3, EventType.aggro, 0, 0, [0, 0, 0, 0], act(ActionType.text, 400)),
    ];
    data.bySpawn[spawn] = [row(4, EventType.aggro, 0, 0, [0, 0, 0, 0], act(ActionType.text, 300))];
    auto translated = new EventAiRules(data, null);

    void expectLines(uint entry, uint guid, bool heroic, string[] expected)
    {
        RuleBook book = translated.forCreature(entry, guid, heroic);
        assert(book !is null);
        auto f = new Fight;
        auto host = new Ruled(f, book, entry);
        host.difficultyEntry = heroic ? difficultyTemplate : entry;
        host.heroicCopy = heroic;
        auto me = CreatureContext(host);
        RuleRunner rules;
        rules.begin(me);
        rules.raise(me, RuleEvent.aggro, host.player);
        assert(f.did[1] == expected, format!"%s/%s/%s: %s"(entry, guid, heroic, f.did[1]));
    }

    expectLines(original, spawn, false, ["text 100", "text 300"]);
    expectLines(original, spawn, true, ["text 200", "text 300"]);
    expectLines(reshaped, spawn, true, ["text 400", "text 300"]);
    expectLines(original, spawn + 1, true, ["text 200"]);
    expectLines(original, spawn, false, ["text 100", "text 300"]);
}

unittest
{
    auto data = new EventAiData;
    data.textGroups[37] = [1832];
    with (ActionType) with (EventType)
    {
        // Kobold Miner 40: a line at the pull, Pierce Armor now and then.
        bothWays(40, [row(4001, aggro, 0, 0, [0, 0, 0, 0], act(text, 1868)),
            row(4002, timerInCombat, 0, 1025, [4000, 14100, 38000, 42000], act(castSpell, 6016, 1))], data);
        // Riverpaw Runt 97: flees at 15%, with its line.
        bothWays(97, [row(9701, aggro, 0, 0, [0, 0, 0, 0], act(text, 1871, 1870)),
            row(9702, hp, 0, 0, [15, 0, 0, 0], act(fleeForAssist), act(text, 1150))], data);
        // Shadowhide Slayer 431: Execute on a victim below 20%, once a fight.
        bothWays(431, [row(43101, targetHp, 0, 1024, [20, 0, 0, 0], act(castSpell, 7160, 1)),
            row(43102, hp, 0, 0, [15, 0, 0, 0], act(fleeForAssist), act(text, 1150))], data);
        // Murloc Netter 513: Sunder Armor in phase 1 until five stacks, then phase 2 until they are gone; Net.
        bothWays(513, [row(51301, aggro, 0, 0, [0, 0, 0, 0], act(setPhase, 1)),
            row(51302, range, 5, 1025, [0, 5, 5000, 9000], act(castSpell, 11_971, 1)),
            row(51303, targetAura, 5, 1, [11_971, 5, 5000, 5000], act(setPhase, 2)),
            row(51304, targetMissingAura, 3, 1, [11_971, 1, 5000, 5000], act(setPhase, 1)),
            row(51305, timerInCombat, 0, 1025, [11_000, 13_900, 20_500, 33_000], act(castSpell, 12_024, 1)),
            row(51306, hp, 0, 0, [15, 0, 0, 0], act(fleeForAssist), act(text, 1150)),
            row(51307, evade, 0, 0, [0, 0, 0, 0], act(setPhase, 0))], data);
        // Defias Pillager 589: keeps its distance from the start, a line from a group, Frost Armor when it lacks it.
        bothWays(589, [row(58901, spawned, 0, 0, [0, 0, 0, 0], act(setRangedMode, 2, 35)),
            row(58902, aggro, 0, 0, [0, 0, 0, 0], act(textNew, 0, 0, 37)),
            row(58903, hp, 0, 1024, [15, 0, 0, 0], act(fleeForAssist), act(text, 1150)),
            row(58904, missingAura, 0, 1, [12_544, 1, 15_000, 30_000], act(castSpell, 12_544, 0))], data);
        // Rotted One 948: its birth out of a fight, worms at its death.
        bothWays(948, [row(94801, timerOutOfCombat, 0, 0, [0, 0, 0, 0], act(castSpell, 26_047, 0)),
            row(94802, death, 0, 0, [0, 0, 0, 0], act(castSpell, 3428, 0, 3))], data);
        // Felslayer 3774: Mana Burn while its victim has mana.
        bothWays(3774, [row(377401, targetMana, 0, 1025, [100, 10, 21_700, 39_500], act(castSpell, 2691, 1))], data);
        // Highlord Omokk 9196: Enrage at 20%, a yell when he kills a player, Knock Away, lines now and then.
        bothWays(9196, [row(919601, hp, 0, 1024, [20, 0, 0, 0], act(castSpell, 8269, 0, 2), act(text, 2384)),
            row(919602, kill, 0, 1025, [0, 0, 1, 0], act(text, 1927)),
            row(919603, timerInCombat, 0, 1025, [12_000, 12_000, 18_000, 18_000], act(castSpell, 10_101, 1)),
            row(919604, timerInCombat, 0, 1025, [1000, 3000, 15_000, 25_000], act(text, 1925, 1926, 1927))], data);
        // General Marcus Jonathan 466 (without his rows' condition): answers a salute; a spell hits him.
        bothWays(466, [row(46601, receiveEmote, 0, 1, [78, 0, 0, 0], act(emote, 66)),
            row(46602, spellHit, 0, 1, [133, 0, 2000, 2000], act(text, 11_389))], data);
    }
}
