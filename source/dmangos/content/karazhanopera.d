/// Karazhan's Opera: Barnes and the evening's play, one of three drawn for the copy (`Karazhan.play`).
///
/// Facts from CMaNGOS-tbc's `npc_barnes`, `bosses_opera` and `instance_karazhan::DoPrepareOperaStage`, checked
/// against OregonCore's, and 2.4.3's Spell.dbc (each spell below is there, and in 3.3.5a's). The actors' spells are
/// their spell lists (Dorothee 1753501, Julianne 1753401, Romulo 1753301, the Wolf 1752101, the Crone 1816801).
/// - Barnes, once Moroes is dead, asks whether one is an actor; told to begin, he says so, walks to the stage in his
///   tuxedo (the left stage door opening), introduces the play under a spotlight, walks back (the door closing) and
///   the play begins: its actors and its scenery appear and the curtain rises.
/// - The Wizard of Oz: Dorothee speaks at 2 seconds and fights at 12, Roar at 17, the Strawman at 27, Tinhead at 37;
///   Dorothee calls Tito 36.5 seconds into the fight. When all four are dead the Crone comes, speaks at 6 seconds and
///   fights at 9 with her three cyclones.
/// - Red Riding Hood: the Grandmother is asked three things; at the third she is the Big Bad Wolf, who fights two
///   seconds later and picks Red Riding Hood (30769, his spell list's: Little Red Riding Hood on a random player).
/// - Romulo and Julianne: Julianne fights at 9 seconds. Brought down she drinks poison and seems dead; Romulo comes
///   12 seconds later. Brought down he seems dead; 10 seconds later she rises, with Undying Love for him. Then
///   either brought down seems dead for 10 seconds: if the other seems dead too then, both die (the play is won),
///   else it rises at full health.
/// - A wipe sends the actors off; Barnes may be asked again.
///
/// The Wolf goes only for Red Riding Hood while she wears it (`spell_red_riding_hood_fixate`, tbcspellsc.d).
/// Approximations: the Crone's cyclones stand where they come instead of following the first, the Wolf's death sound
/// is left out, and the pair's "Suicide While Dead" (30966, not in the 2.4.3 or 3.3.5a client) is a plain death.
module dmangos.content.karazhanopera;

import core.time : Duration;
import dmangos.scripting;
import dmangos.content.karazhan : operaPlay;

enum Tag operaState = tag!"karazhan.opera_state", operaDoor = tag!"karazhan.opera_door",
    operaBegin = tag!"karazhan.opera_begin", operaCue = tag!"karazhan.opera_cue",
    operaNow = tag!"karazhan.opera_now", seemsDead = tag!"karazhan.seems_dead", risen = tag!"karazhan.risen",
    reviveRomulo = tag!"karazhan.revive_romulo", dieTogether = tag!"karazhan.die_together",
    wolfNow = tag!"karazhan.wolf_now";

enum : uint
{
    dorothee = 17_535, roar = 17_546, tinhead = 17_547, strawman = 17_543, crone = 18_168, grandmother = 17_603,
    bigBadWolf = 17_521, julianne = 17_534, romulo = 17_533, tito = 17_548, cyclone = 18_412, spotlight = 19_525,
}
/// Every actor of the three plays.
immutable uint[] operaActors = [dorothee, roar, tinhead, strawman, crone, grandmother, bigBadWolf, julianne, romulo,
    tito, cyclone];

// ---------------------------------------------------------------------------------------------------------------
// Barnes
// ---------------------------------------------------------------------------------------------------------------

@creature("npc_barnes")
struct Barnes
{
    // own timers: his walk to the stage and back, and his introduction's pauses (no casts).
    enum Step : ubyte { walk, line }
    Schedule!Step steps;
    ubyte next;     /// the point of his walk he goes to next (0-9)
    ubyte line;     /// the introduction's next line
    ubyte play;
    bool walking;
    EntityRef light;

    private enum uint ready = 1, begin = 2;
    /// His walk (`script_waypoint` 16812), its pause at each point (ms).
    private static immutable Location[10] path = [Location(-10868.3, -1779.8, 90.5), Location(-10875.6, -1779.6, 90.5),
        Location(-10887.4, -1779.3, 90.5), Location(-10894.6, -1780.7, 90.5), Location(-10895.0, -1782.0, 90.5),
        Location(-10894.6, -1780.7, 90.5), Location(-10887.4, -1779.3, 90.5), Location(-10875.6, -1779.6, 90.5),
        Location(-10868.3, -1779.8, 90.5), Location(-10866.8, -1781.0, 90.5)];
    private static immutable uint[10] pauses = [2500, 0, 0, 0, 0, 0, 0, 0, 5000, 2000];
    /// Each play's introduction: its lines and the pause after each (ms).
    private static immutable uint[4][3] lines = [[14_118, 15_362, 15_363, 15_364], [14_057, 15_359, 15_360, 15_361],
        [14_118, 15_365, 15_366, 15_367]];
    private static immutable uint[4][3] linePauses = [[6000, 18_000, 9000, 15_000], [6000, 10_000, 14_000, 15_000],
        [5000, 7000, 14_000, 14_000]];

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        me.consume();
        if (walking || me.askDungeon(operaState) == EncounterState.inProgress)
            return;
        GossipMenu menu;
        if (me.askDungeon(15_687) != EncounterState.done) // Moroes lives
            return me.sendGossip(e.player, 8969, menu);
        switch (me.askDungeon(operaState))
        {
        case EncounterState.done:
            return me.sendGossip(e.player, 10_471, menu);
        case EncounterState.failed:
            static immutable uint[3] wipeTexts = [8981, 8975, 8982];
            const which = me.askDungeon(operaPlay);
            menu.add(GossipIcon.chat, "We are ready to try again.", begin);
            return me.sendGossip(e.player, wipeTexts[which >= 1 && which <= 3 ? which - 1 : 2], menu);
        default:
            menu.add(GossipIcon.chat, "I'm not an actor.", ready);
            return me.sendGossip(e.player, 8970, menu);
        }
    }
    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        me.consume();
        if (e.action == ready)
        {
            GossipMenu menu;
            menu.add(GossipIcon.chat, "Ok, I'll give it a try, then.", begin);
            return me.sendGossip(e.player, 8971, menu);
        }
        me.closeGossip(e.player);
        const state = me.askDungeon(operaState);
        if (e.action != begin || walking || state == EncounterState.inProgress || state == EncounterState.done)
            return;
        me.sayText(14_056); // "Splendid. I'm going to get the audience ready. Break a leg!"
        walking = true;
        next = 0;
        line = 0;
        play = cast(ubyte) me.askDungeon(operaPlay);
        if (play < 1 || play > 3)
            play = 3;
        me.moveTo(path[0], 1);
    }
    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (!walking || e.point != next + 1)
            return;
        switch (next)
        {
        case 0:
            me.castSelf(32_616, triggered: true); // Barnes Tuxedo Transform
            me.signalDungeon(operaDoor, 1);
            break;
        case 4: // the stage: the introduction, under a spotlight
            light = me.summon(spotlight, Location(-10895.27, -1782.626, 90.55984, 3.769911));
            steps.after(Step.line, Duration.zero);
            return;
        case 8:
            me.signalDungeon(operaDoor, 0);
            break;
        case 9:
            walking = false;
            me.signalDungeon(operaBegin);
            return;
        default:
            break;
        }
        steps.after(Step.walk, pauses[next].msecs);
    }
    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.line)
        {
            if (line < 4)
            {
                me.sayText(lines[play - 1][line]);
                steps.after(Step.line, linePauses[play - 1][line++].msecs);
                return;
            }
            if (light)
                me.despawn(light);
        }
        ++next;
        me.moveTo(path[next], next + 1);
    }
}

// ---------------------------------------------------------------------------------------------------------------
// The actors
// ---------------------------------------------------------------------------------------------------------------

/// An actor waits for its cue under the stage's protection, then leaves it and takes on the room.
private struct Cue
{
    static void wait(ref CreatureContext me)
    {
        me.unitFlags(UnitFlag.immuneToPlayer);
        me.reactState(Reaction.passive);
    }
    static void enter(ref CreatureContext me)
    {
        me.unitFlags(UnitFlag.immuneToPlayer, set: false);
        me.reactState(Reaction.aggressive);
        me.zoneCombat();
        if (const nearest = me.selectTarget(Pick.nearest, PickFilter.player))
            me.attack(nearest);
    }
}

/// The common part of an actor of Oz: its cue after `afterMs`, and its aggro, slay and death lines.
private mixin template OzActor(uint afterMs, uint aggroLine, uint slayLine, uint deathLine)
{
    // own timers: an actor's entrance after its cue (no cast).
    enum Step : ubyte { enter, intro }
    Schedule!Step steps;
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != operaCue)
            return;
        Cue.wait(me);
        steps.after(Step.enter, afterMs.msecs);
        cued(me);
    }
    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.enter)
            Cue.enter(me);
        else
            introduced(me);
    }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        static if (aggroLine)
            me.sayText(aggroLine);
        enteredCombat(me);
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        static if (slayLine)
            me.sayText(slayLine);
    }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(deathLine); }
}

@creature("boss_dorothee")
struct Dorothee
{
    static immutable Ability[] abilities = [
        { label: "tito", spell: 31_014, aim: Aim.self, first: span(36_500), say: 15_066 },
    ];
    Abilities!abilities casts;
    mixin OzActor!(12_000, 0, 0, 15_068) actor;
    alias on = actor.on;
    private void enteredCombat(ref CreatureContext me) {}
    private void cued(ref CreatureContext me) { steps.after(Step.intro, 2.seconds); }
    private void introduced(ref CreatureContext me) { me.sayText(15_067); }
    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        if (e.summoned.entry == tito)
            me.sayText(15_069); // Tito's death
    }
}

@creature("boss_roar")
struct Roar
{
    mixin OzActor!(17_000, 19_276, 15_131, 15_133) actor;
    alias on = actor.on;
    private void enteredCombat(ref CreatureContext me) {}
    private void cued(ref CreatureContext me) {}
    private void introduced(ref CreatureContext me) {}
}

@creature("boss_strawman")
struct Strawman
{
    mixin OzActor!(27_000, 19_277, 15_136, 15_135) actor;
    alias on = actor.on;
    private void enteredCombat(ref CreatureContext me) { me.castSelf(31_073, triggered: true); } // Conflagrate proc
    private void cued(ref CreatureContext me) {}
    private void introduced(ref CreatureContext me) {}
}

@creature("boss_tinhead")
struct Tinhead
{
    mixin OzActor!(37_000, 19_278, 15_156, 15_155) actor;
    alias on = actor.on;
    private void enteredCombat(ref CreatureContext me) {}
    private void cued(ref CreatureContext me) {}
    private void introduced(ref CreatureContext me) {}
    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 31_086) // Rust
            me.sayText(14_361);
    }
}

@creature("boss_crone")
struct Crone
{
    // own timers: her intro line and entrance after her cue (no cast).
    enum Step : ubyte { intro, enter }
    Schedule!Step steps;
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != operaCue)
            return;
        me.castSelf(32_339, triggered: true); // Fiery Broom Proc
        Cue.wait(me);
        steps.after(Step.intro, 6.seconds);
        steps.after(Step.enter, 9.seconds);
    }
    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.intro)
            me.sayText(me.random(2) ? 15_050 : 15_332);
        else
            Cue.enter(me);
    }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        static immutable Location[3] places = [Location(-10908.86, -1773.627, 90.55865, 5.833215),
            Location(-10910.79, -1771.201, 90.56122, 0.3642556), Location(-10907.68, -1778.651, 90.56018, 2.44127)];
        foreach (at; places)
            if (const wind = me.summon(cyclone, at))
            {
                me.castAs(wind, 32_334, wind, triggered: true); // Cyclone
                me.castAs(wind, 32_332, wind, triggered: true); // its visual
            }
    }
    void on(ref CreatureContext me, const ref KilledUnit e) { me.sayText(15_051); }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(15_052); }
}

// Red Riding Hood -----------------------------------------------------------------------------------------------

@creature("npc_grandmother")
struct Grandmother
{
    void on(ref CreatureContext me, const ref GossipHello e)
    {
        me.consume();
        GossipMenu menu;
        menu.add(GossipIcon.chat, "Oh, grandmother, what big ears you have.", 1);
        me.sendGossip(e.player, 9009, menu);
    }
    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        me.consume();
        GossipMenu menu;
        switch (e.action)
        {
        case 1:
            menu.add(GossipIcon.chat, "Oh, grandmother, what big eyes you have.", 2);
            return me.sendGossip(e.player, 9010, menu);
        case 2:
            menu.add(GossipIcon.chat, "Oh, grandmother, what phat lewts you have.", 3);
            return me.sendGossip(e.player, 9011, menu);
        default:
            me.closeGossip(e.player);
            me.signalDungeon(wolfNow); // (her copy puts the Wolf in her place: hers would go with her)
        }
    }
}

@creature("boss_bigbadwolf")
struct BigBadWolf
{
    // own timers: he fights two seconds after he shows himself (no cast).
    enum Step : ubyte { enter }
    Schedule!Step steps;
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != operaCue)
            return;
        me.sayText(14_212); // "The better to own you with!"
        me.reactState(Reaction.defensive);
        steps.after(Step.enter, 2.seconds);
    }
    void on(ref CreatureContext me, Step step) { Cue.enter(me); }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(15_153);
    }
}

/// Pick Red Riding Hood (30769): Little Red Riding Hood on a random player it fights, and the Wolf's line.
@spell("spell_pick_red_ridding_hood") @spellIds(30_769)
struct PickRedRidingHood
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        EntityRef[40] near;
        EntityRef[40] players;
        size_t count;
        foreach (unit; near[0 .. it.enemiesNear(e.caster, 40, near[])])
            if (unit.isPlayer)
                players[count++] = unit;
        if (!count)
            return;
        it.castSpell(e.caster, 30_768, players[it.random(cast(uint) count)]);
        it.sayBroadcast(e.caster, 14_213); // "Run away little girl, run away!"
    }
}

// Romulo and Julianne -------------------------------------------------------------------------------------------

/// What Romulo and Julianne share: seeming dead (and rising), and knowing whether the other seems so.
private struct Lover
{
    bool seemingDead, otherSeemsDead;

    void fall(ref CreatureContext me, uint partner)
    {
        seemingDead = true;
        me.interrupt();
        me.standState(StandState.dead);
        me.unitFlags(UnitFlag.uninteractible);
        me.combatMovement(on: false);
        me.melee(on: false);
        me.pauseSpellList(on: true);
        if (const other = me.creatureNearby(partner, 100))
            me.signal(other, seemsDead, 1);
    }
    void rise(ref CreatureContext me, uint partner)
    {
        seemingDead = false;
        me.standState(StandState.stand);
        me.unitFlags(UnitFlag.uninteractible, set: false);
        me.setHealthPercent(100);
        me.resetThreat();
        me.combatMovement(on: true);
        me.melee(on: true);
        me.pauseSpellList(on: false);
        if (const other = me.creatureNearby(partner, 100))
            me.signal(other, seemsDead, 0);
    }
    /// Ten seconds after falling with both on stage: both die if the other seems dead too, else it rises.
    bool bothDown(ref CreatureContext me, uint partner)
    {
        if (!otherSeemsDead)
            return false;
        if (const other = me.creatureNearby(partner, 100))
            me.signal(other, dieTogether);
        me.deathPrevention(on: false);
        me.die();
        return true;
    }
    /// Whether this blow (told before it lands) brings it down: death prevention leaves it at 1 health.
    static bool broughtDown(ref CreatureContext me, const ref Damaged e) { return e.amount >= me.healthOf(me.self); }
}

@creature("boss_julianne")
struct Julianne
{
    // own timers: Romulo's coming and her rising follow her seeming death (no casts but her own revival).
    enum Step : ubyte { callRomulo, riseAgain, enter }
    Schedule!Step steps;
    Lover love;
    bool both; /// Romulo has come and fallen once: both are on stage

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == operaCue)
        {
            me.deathPrevention(on: true);
            Cue.wait(me);
            steps.after(Step.enter, 9.seconds);
        }
        else if (e.id == seemsDead)
            love.otherSeemsDead = e.value != 0;
        else if (e.id == reviveRomulo && love.seemingDead)
        {
            love.rise(me, romulo); // she rises, and raises him with Undying Love
            if (const him = me.creatureNearby(romulo, 100))
                me.castSpell(30_951, him, triggered: true);
            me.sayText(15_073);
            both = true;
        }
        else if (e.id == dieTogether)
        {
            me.deathPrevention(on: false);
            me.die();
        }
    }
    void on(ref CreatureContext me, const ref EnteredCombat e) { me.sayText(15_070); }
    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (love.seemingDead || !Lover.broughtDown(me, e))
            return;
        if (!both)
        {
            me.interrupt();
            me.castSelf(30_907, triggered: true); // Drink Poison
            me.sayText(15_072);
            love.fall(me, romulo);
            steps.after(Step.callRomulo, 12.seconds);
            return;
        }
        me.sayText(15_074);
        love.fall(me, romulo);
        steps.after(Step.riseAgain, 10.seconds);
    }
    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.enter)
            return Cue.enter(me);
        if (step == Step.callRomulo)
        {
            if (const him = me.summon(romulo, Location(-10893.62, -1760.78, 90.55, 4.76)))
                me.signal(him, operaNow);
            return;
        }
        if (!love.bothDown(me, romulo))
            love.rise(me, romulo);
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(15_071);
    }
}

@creature("boss_romulo")
struct Romulo
{
    // own timers: his rising after he seems dead (no casts).
    enum Step : ubyte { revived, riseAgain }
    Schedule!Step steps;
    Lover love;
    bool both;

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == operaNow)
        {
            me.deathPrevention(on: true);
            Cue.enter(me);
        }
        else if (e.id == seemsDead)
            love.otherSeemsDead = e.value != 0;
        else if (e.id == dieTogether)
        {
            me.deathPrevention(on: false);
            me.die();
        }
    }
    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell == 30_951 && love.seemingDead) // Julianne's Undying Love
            love.rise(me, julianne);
    }
    void on(ref CreatureContext me, const ref EnteredCombat e) { me.sayText(15_075); }
    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (love.seemingDead || !Lover.broughtDown(me, e))
            return;
        love.fall(me, julianne);
        if (!both)
        {
            both = true;
            me.sayText(15_078);
            steps.after(Step.revived, 10.seconds);
        }
        else
            steps.after(Step.riseAgain, 10.seconds);
    }
    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.revived)
        {
            if (const her = me.creatureNearby(julianne, 100))
                me.signal(her, reviveRomulo);
            return;
        }
        if (!love.bothDown(me, julianne))
        {
            love.rise(me, julianne);
            me.sayText(15_077);
        }
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(15_076);
    }
}
