/**
 * The Headless Horseman of Hallow's End in the Scarlet Monastery's Graveyard (2.4.3).
 *
 * - Called: Call the Headless Horseman (11405), taken at the Pumpkin Shrine and handed in at the Loosely Turned Soil,
 *   has the player speak the rhyme and summon him (the world DB's quest end script, its second line mended by
 *   `sql/world/fixes/tbc/0013`); he rises from the soil (the Earth Explosion of the bunny beneath it), flies his path
 *   over the graveyard with his entrance and laugh (its points' scripts), lands at its end and comes for the one who
 *   called him. One Horseman at a time: a second one called while he is there goes again.
 * - Mounted: Horseman's Cleave every five seconds; from his second stage Conflagration at a player other than his
 *   victim every 15 to 20 seconds, with his words; from his third, on joining his head and each 35 to 40 seconds, the
 *   Summon Pumpkin Burst Delay that sows Pulsing Pumpkins about him ("Soldiers arise ..." as they come), each
 *   sprouting, fifteen seconds on, into a Pumpkin Fiend (Sprouting: Sprout Body, the Pumpkin Life Cycle's end). A
 *   player he kills is Jack-o'-Lanterned, and hears of it.
 * - A blow that would kill his body throws his head (the Head of the Horseman, summoned the first time): the head
 *   runs off about the graveyard, its words, its look and voice, while the body, unhorsed (Body Regen, its confusion
 *   and immunity; Horseman's Whirlwind from the second time), searches about, healing three percent a second. Struck
 *   below two thirds (then one third) of its health, the head goes back (Head Requests Body) and heals the body
 *   (Heal Body); healed whole, the body calls it back itself. Joined, his words, and his next stage.
 * - The head can die only in its third stage: then the body dies too (Body Leaves Combat), with his last words and
 *   his loot (the world DB's, the Horseman's), his wisp escaping; the head's Rain of Treats, and the head gone with it.
 *   Given up (a wipe), he and his head go.
 *
 * Facts from CMaNGOS-tbc's `boss_headless_horseman.cpp` (his stages and timers, the spells of each turn, the head's
 * thresholds, the two spell scripts), its `SpellEffects.cpp` (Sprouting), the world DB (his path and its scripts,
 * the quest's end script, the lines, the Pulsing Pumpkin's Squash Soul, the loot) and 2.4.3's Spell.dbc (each spell
 * cast below is there).
 * Done otherwise: the head is not thrown by its Head Repositions (a teleport to a place no target here names) but
 * runs from the body to a place within 18 yards; the head's thresholds are read from the blow's after-health (CMaNGOS:
 * before it); the Earth Explosion's bunny, which no spawn puts at the soil, is summoned for it; his wisp's escape is
 * the Shade of the Horseman's (Wisp Escape Missile). Not done: Sir Thomas (23904), whom no spawn, script or spell
 * of 2.4.3 names; "So eager you are, for my blood to spill ..." (-1189024), which CMaNGOS-tbc leaves unsaid too.
 */
module dmangos.content.headlesshorseman;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

/// The head's signals: thrown (from Send Head), back with the body (from Head Requests Body), called back by the
/// healed body, dead.
enum Tag headThrown = tag!"headlesshorseman.head_thrown", headBack = tag!"headlesshorseman.head_back",
    headCalled = tag!"headlesshorseman.head_called", headDead = tag!"headlesshorseman.head_dead";

private enum uint horseman = 23_682, head = 23_775, pulsingPumpkin = 23_694, earthBunny = 23_758,
    stage1 = 42_547, stage2 = 42_548, stage3 = 42_549, bodyHeadVisual = 42_413, sendHead = 42_399,
    whirlwind = 43_116, regenProc = 42_556, regen = 42_403, regenConfuse = 43_105, headVisual = 44_241,
    speaks = 43_129, requestBody = 43_101, healBody = 43_306;

/// His own auras that pulse: Summon Pumpkin Burst Delay (its Horseman's Summon eight seconds on), Horseman's Summon
/// (a Summon Pumpkin Missile each half second), Horseman's Whirlwind (Horseman's Whirl each second).
immutable SpellRule[] spellRules = [SpellRule(52_236, pulsesOnCreature: true),
    SpellRule(42_394, pulsesOnCreature: true), SpellRule(43_116, pulsesOnCreature: true)];

/// The Headless Horseman (see the module's comment).
@creature("boss_headless_horseman")
struct HeadlessHorseman
{
    /// His three stages on his horse, and the time his head is off.
    enum Phase : ubyte { one, two, three, headless }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "cleave", spell: 42_587, first: span(3000), every: span(5000),
          phases: inPhases(Phase.one, Phase.two, Phase.three) },
        // "Harken, cur! Tis you I spurn! Now feel... the burn!"
        { label: "conflagration", spell: 45_342, aim: Aim.randomPlayerNotVictim, first: span(20_000, 25_000),
          every: span(15_000, 20_000), say: 40_545, phases: inPhases(Phase.two) },
        { label: "pumpkins", spell: 52_236, aim: Aim.self, first: span(35_000, 40_000), every: span(35_000, 40_000),
          triggered: true, phases: inPhases(Phase.three) },
    ];
    Abilities!abilities casts;
    // own timers: the headless body's health looked at each second, for calling its head back once whole.
    enum Step : ubyte { healed }
    Schedule!Step steps;
    Phase mounted;      // the stage the head was thrown in
    EntityRef theHead;
    bool called;        // the head called back by the healed body

    void on(ref CreatureContext me, const ref Spawned e)
    {
        if (me.creatureNearby(horseman, 150)) // one at a time
            return me.despawn();
        foreach (aura; [stage1, bodyHeadVisual, 43_877, 42_432, 43_893]) // ..., OnKill Proc, Yell Timer, Laugh
            me.castSelf(aura, triggered: true);
        me.deathPrevention(on: true);
        me.reactState(Reaction.passive);
        me.flying(on: true);
        me.walkPath(0, run: true);
        // He rises from the soil: its Earth Explosion.
        if (const bunny = me.summon(earthBunny, me.location, 5000))
            me.castAs(bunny, 42_373, bunny, triggered: true);
    }

    /// His path's end: he lands, and comes for the one who called him.
    void on(ref CreatureContext me, const ref WaypointReached e)
    {
        if (e.path != 0 || e.point != 15)
            return;
        me.flying(on: false);
        me.unitFlags(UnitFlag.immuneToPlayer, set: false);
        me.reactState(Reaction.aggressive);
        auto foe = me.owner;
        if (!foe.isPlayer || !me.alive(foe) || me.distanceTo(foe) > 80)
            foe = me.playerNearby(80);
        if (foe)
            me.attack(foe);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (phase != Phase.headless && e.after == 0)
            throwHead(me);
    }

    /// His body beaten: the head thrown off, the body unhorsed.
    private void throwHead(ref CreatureContext me)
    {
        mounted = phase.now;
        if (!theHead || !me.alive(theHead))
            theHead = me.summon(head, me.location);
        me.castSpell(sendHead, theHead, triggered: true);
        if (mounted != Phase.one)
            me.castSelf(whirlwind, triggered: true);
        me.removeAura(me.self, bodyHeadVisual);
        foreach (aura; [regenProc, regen, regenConfuse])
            me.castSelf(aura, triggered: true);
        me.melee(on: false);
        called = false;
        phase.go(this, me, Phase.headless);
        steps.every(Step.healed, 1.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (phase == Phase.headless && !called && me.healthPercent >= 100)
        {
            called = true;
            me.signal(theHead, headCalled);
        }
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == headBack && phase == Phase.headless)
            rejoin(me);
        else if (e.id == headDead)
        {
            me.castSelf(43_805, triggered: true); // Body Leaves Combat
            me.deathPrevention(on: false);
            me.dieBeaten();
        }
    }

    /// His head back: his words, and his next stage.
    private void rejoin(ref CreatureContext me)
    {
        steps.cancel(Step.healed);
        foreach (aura; [regenConfuse, regen, regenProc, whirlwind])
            me.removeAura(me.self, aura);
        me.say(-1_189_023); // "Here's my body, fit and pure!  Now, your blackened souls I'll cure!"
        me.castSelf(bodyHeadVisual, triggered: true);
        me.melee(on: true);
        phase.go(this, me, mounted == Phase.one ? Phase.two : Phase.three);
    }

    void on(ref CreatureContext me, Entered!(Phase.two) e)
    {
        me.removeAura(me.self, stage1);
        me.castSelf(stage2, triggered: true);
    }

    void on(ref CreatureContext me, Entered!(Phase.three) e)
    {
        me.removeAura(me.self, stage2);
        if (!me.hasAura(me.self, stage3))
            me.castSelf(stage3, triggered: true);
        me.castSelf(52_236, triggered: true); // Summon Pumpkin Burst Delay
    }

    /// The pumpkins' Horseman's Summon: his call to them.
    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 42_394)
            me.say(-1_189_027); // "Soldiers arise, stand and fight! Bring victory at last to this fallen knight!"
    }

    /// A Pulsing Pumpkin sown: it sprouts, glows and grows.
    void on(ref CreatureContext me, const ref SpellSummoned e)
    {
        if (e.summoned.entry != pulsingPumpkin)
            return;
        me.castAs(e.summoned, 42_294, e.summoned, triggered: true); // Pumpkin Aura
        me.castAs(e.summoned, 42_280, e.summoned, triggered: true); // Pumpkin Life Cycle
        me.castAs(e.summoned, 42_281, e.summoned); // Sprouting
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (!e.victim.isPlayer)
            return;
        me.castSpell(44_185, e.victim, triggered: true); // Jack-o'-Lanterned!
        // "Your body lies beaten, battered and broken! Let my curse be your own, fate has spoken!"
        me.say(-1_189_028);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        steps.clear();
        me.say(-1_189_029); // "This end have I reached before.  What new adventure lies in store?"
        me.castSelf(43_034, triggered: true); // Wisp Escape Missile
        static if (isWotlk) // anybody may call him at his shrine, without a quest, but once
            if (const shrine = me.objectNearby(186_267, 250))
                me.objectUsable(shrine, false);
    }

    /// Given up: he goes, his head with him.
    void on(ref CreatureContext me, const ref Evaded e)
    {
        if (theHead)
            me.despawn(theHead);
        me.despawn();
    }
}

/// The Head of the Horseman (see the module's comment): it never fights; it dies only in its third stage.
@creature("boss_head_of_horseman")
struct HeadOfTheHorseman
{
    ubyte stage = 1;
    bool loose, dead;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.deathPrevention(on: true);
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
        me.melee(on: false);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == headThrown && !dead)
            thrown(me);
        else if (e.id == headCalled && loose)
            back(me, healing: false);
    }

    /// Thrown: its words, its look and voice; off about the graveyard.
    private void thrown(ref CreatureContext me)
    {
        import std.math : cos, sin, PI;

        loose = true;
        me.say(-1_189_025); // "Get over here, you idiot!"
        foreach (spell; [42_400, headVisual, speaks]) // Head Lands, ...
            me.castSelf(spell, triggered: true);
        me.unitFlags(UnitFlag.uninteractible, set: false);
        me.rooted(on: false);
        auto at = me.location;
        const angle = me.random(360) * PI / 180, yards = 8 + me.random(11);
        at.x += yards * cos(angle);
        at.y += yards * sin(angle);
        me.moveNow(at, 1);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (loose)
            me.wander(40);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!loose)
            return;
        if (stage >= 3)
        {
            if (e.after == 0)
                die(me);
            return;
        }
        if (e.after < (stage == 1 ? 67 : 34))
        {
            back(me, healing: true);
            ++stage;
        }
    }

    /// Back with the body (it asks for it), healing it unless called back healed.
    private void back(ref CreatureContext me, bool healing)
    {
        loose = false;
        quiet(me);
        me.castSpell(requestBody, me.owner, triggered: true);
        if (healing)
            me.castSpell(healBody, me.owner, triggered: true);
        me.castSpell(sendHead, me.owner, triggered: true);
    }

    /// Its third stage ended: the body dies with it; its Rain of Treats, and it goes.
    private void die(ref CreatureContext me)
    {
        dead = true;
        loose = false;
        me.castSelf(42_428, triggered: true); // Head Is Dead
        me.signal(me.owner, headDead);
        quiet(me);
        me.castSelf(43_344, triggered: true); // Rain of Treats
        me.despawn(31_000);
    }

    /// Its looks gone, held, out of reach.
    private void quiet(ref CreatureContext me)
    {
        foreach (aura; [headVisual, speaks])
            me.removeAura(me.self, aura);
        me.rooted(on: true);
        me.unitFlags(UnitFlag.uninteractible, set: true);
    }
}

/// Send Head (42399) at the head: it is thrown (CMaNGOS-tbc's `SendHead`; at the body, a look only).
@spell("spell_send_head")
struct SendHead
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect == 0 && e.target.entry == head)
            it.signal(e.target, headThrown);
    }
}

/// Head Requests Body (43101) at the body: the head is back on it.
@spell("spell_head_requests_body")
struct HeadRequestsBody
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect == 0 && e.target.entry == horseman)
            it.signal(e.target, headBack);
    }
}

/// Sprouting (42281, a Pulsing Pumpkin's): it bursts into a Pumpkin Fiend (Sprout Body), its life cycle over
/// (CMaNGOS-tbc's `SpellEffects.cpp`).
@spell("spell_headless_horseman_sprouting") @spellIds(42_281)
struct Sprouting
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect != 0)
            return;
        it.removeAura(e.target, 42_280); // Pumpkin Life Cycle
        it.removeAura(e.target, 42_294); // Pumpkin Aura
        it.castSpell(e.target, 42_285, e.target); // Sprout Body
        it.castSpell(e.target, 42_291, e.target); // Pumpkin Life Cycle Death
    }
}

unittest
{
    import dmangos.content.testhost : Driven;

    // The body beaten: its head thrown, unhorsed; the head back, his second stage.
    auto s = Driven!(dmangos.content.headlesshorseman).make("boss_headless_horseman");
    s.raise(Spawned());
    assert(s.host.did("cast 42547") && s.host.did("cast 42413"), "his first stage, his head on");
    s.raise(Damaged(s.host.player, 1000, 1, 0));
    assert(s.host.did("cast 42399") && s.host.did("cast 42403"), "his head thrown, unhorsed");
    s.raise(Signal(EntityRef.init, headBack));
    assert(s.host.did("say -1189023") && s.host.did("cast 42548"), "joined: his second stage");

    // The head: thrown, struck below two thirds, it goes back and heals the body.
    auto h = Driven!(dmangos.content.headlesshorseman).make("boss_head_of_horseman");
    h.raise(Spawned());
    h.raise(Signal(EntityRef.init, headThrown));
    assert(h.host.did("say -1189025") && h.host.did("cast 44241"), "its words and look");
    h.raise(Damaged(h.host.player, 1000, 70, 60));
    assert(h.host.did("cast 43101") && h.host.did("cast 43306"), "back, healing the body");
}
