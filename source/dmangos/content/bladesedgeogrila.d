/**
 * Blade's Edge Mountains, about Ogri'la: the Apexis Relic's and the Apexis Monument's game of colours ("An Apexis
 * Relic", 11058; "The Relic's Emanation", 11080; the monument's Apexis Guardian); Vim'gol the Vile summoned in his
 * circles ("Grim(oire) Business", 10998); the Soulgrinder's ritual and Skulloc ("Into the Soulgrinder", 11000);
 * Mog'dorg the Wizened's crowning of the ogres' new king or queen, and the supplicants who come to kneel.
 *
 * Facts from CMaNGOS-tbc's `blades_edge_mountains.cpp` (its colours, timers, places and lines), the world DB (the
 * relic's gossip, the supplicants' relay and movement scripts, texts) and 2.4.3's Spell.dbc (each spell cast below is
 * there). Done differently: the game's beats are the bunny's own (three seconds and one, as its START timer's and
 * Pre-game timer's ticks are), not its auras' ticks; the monument's buff reaches the players within 20 yards of it,
 * grouped with its player or not; the supplicants' beats run from their arrival (the AI events of their movement
 * scripts reach no script here) and they kneel to Mog'dorg's hero, or to any player if he is gone; Mog'dorg's words
 * are broadcast 20957 and the supplicants' those near it (CMaNGOS's texts -1001181.. are in no world DB).
 * Not done: Ogre Force Reaction (39960, not in 2.4.3).
 */
module dmangos.content.bladesedgeogrila;

import dmangos.scripting;
import dmangos.content.bladesedge : nearestOf;

enum Tag simonStart = tag!"bladesedge.simon_start", simonPress = tag!"bladesedge.simon_press";

/// The Apexis colours' spells and sounds, in the game's order: blue, green, red, yellow.
private struct Colour
{
    uint push, introspection, sound, preGame, preGameLarge, start, end;
}

private static immutable Colour[4] colours = [
    Colour(40_244, 40_165, 11_588, 40_176, 41_113, 40_170, 40_283), // blue
    Colour(40_245, 40_055, 11_589, 40_177, 41_112, 40_171, 40_284), // green
    Colour(40_246, 40_166, 11_590, 40_178, 41_111, 40_169, 40_285), // red
    Colour(40_247, 40_167, 11_591, 40_179, 41_110, 40_172, 40_286), // yellow
];

/// The Simon Game Bunny of an Apexis Relic (or, large, of the Apexis Monument): it shows a longer row of colours each
/// level, and the player plays it back on the clusters around; ten levels at the relic, six at the monument.
@creature("npc_simon_game_bunny")
struct SimonGameBunny
{
    enum Stage : ubyte { inactive, levelPrepare, aiGame, playerPrepare, playerGame, levelFinished }
    // own timers: the game's beats, every three seconds and every second (its START and Pre-game timers' ticks).
    enum Step : ubyte { slow, fast }
    Schedule!Step steps;
    Stage stage;
    ubyte level, shown, played, idle;
    ubyte[10] row;
    EntityRef master;

    private bool large(ref CreatureContext me) { return me.entryOf(me.self) == 23_378; }

    void on(ref CreatureContext me, const ref Spawned e) { me.reactState(Reaction.passive); }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == simonStart && stage == Stage.inactive)
        {
            master = e.from.isPlayer ? e.from : me.playerNearby(30);
            level = 0;
            prepareLevel(me);
            stage = Stage.levelPrepare;
            steps.every(Step.slow, 3.seconds);
            steps.every(Step.fast, 1.seconds);
        }
        if (e.id == simonPress && stage == Stage.playerGame)
            press(me, e.from, e.value);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.slow)
        {
            if (stage == Stage.levelPrepare)
                stage = Stage.aiGame;
            else if (stage == Stage.levelFinished)
            {
                prepareLevel(me);
                stage = Stage.levelPrepare;
            }
            return;
        }
        switch (stage)
        {
        case Stage.aiGame:
            if (shown == level)
            {
                stage = Stage.playerPrepare;
                shown = 0;
                break;
            }
            row[shown] = cast(ubyte) me.random(4);
            me.castSelf(colours[row[shown]].push, triggered: true);
            me.playSound(colours[row[shown]].sound);
            ++shown;
            break;
        case Stage.playerPrepare:
            me.castSelf(40_436, triggered: true); // Level Start
            castAll(me, (ref const Colour c) => c.start);
            stage = Stage.playerGame;
            played = idle = 0;
            break;
        case Stage.playerGame:
            if (idle == 5) // five seconds with no press
                return fail(me);
            castAll(me, (ref const Colour c) => c.start);
            ++idle;
            break;
        default: break;
        }
    }

    private void castAll(ref CreatureContext me, uint function(ref const Colour) pick)
    {
        foreach (ref c; colours)
            me.castSelf(pick(c), triggered: true);
    }

    private void prepareLevel(ref CreatureContext me)
    {
        me.castSelf(level ? 40_387 : 40_494, triggered: true); // Game Start; switched ON
        const big = large(me);
        foreach (ref c; colours)
            me.castSelf(big ? c.preGameLarge : c.preGame, triggered: true);
        shown = 0;
        ++level;
    }

    private void press(ref CreatureContext me, EntityRef presser, int spell)
    {
        idle = 0;
        const c = colours[row[played]];
        if (spell == c.introspection)
        {
            me.castSelf(40_063, triggered: true); // Good Press
            me.castSelf(c.push, triggered: true);
            me.playSound(c.sound);
            if (++played < level)
                return cast(void) me.castSpell(large(me) ? 42_019 : 40_391, presser, triggered: true); // Game Tick
            played = 0;
            stage = Stage.levelFinished;
            return completeLevel(me);
        }
        me.castSpell(41_241, presser, triggered: true); // Bad Press
        if (!large(me) && !me.alive(presser))
            fail(me);
    }

    private void completeLevel(ref CreatureContext me)
    {
        castAll(me, (ref const Colour c) => c.end);
        if (large(me))
        {
            if (level != 6)
                return;
            buff(me, 40_310); // Apexis Vibrations
            me.castAs(master, 41_952, master, triggered: true); // Apexis Summoning: the guardian
            return endGame(me);
        }
        switch (level)
        {
        case 6: buff(me, 40_310); break; // Apexis Vibrations
        case 8: buff(me, 40_311); break; // Apexis Emanations
        case 10:
            buff(me, 40_312); // Apexis Enlightenment
            endGame(me);
            break;
        default: break;
        }
    }

    private void buff(ref CreatureContext me, uint spell)
    {
        if (!large(me))
            return cast(void) me.castSpell(spell, master, triggered: true);
        EntityRef[40] near;
        foreach (p; near[0 .. me.playersNear(20, near[])])
            me.castSpell(spell, p, triggered: true);
    }

    private void fail(ref CreatureContext me)
    {
        me.castSelf(40_437, triggered: true); // Game Failed
        if (large(me))
            me.castAs(master, 41_952, master, triggered: true);
        castAll(me, (ref const Colour c) => c.end);
        endGame(me);
    }

    private void endGame(ref CreatureContext me)
    {
        me.castSelf(40_495, triggered: true); // switched OFF
        me.playSound(11_758);
        me.removeAura(me.self, 39_993);
        steps.clear();
        stage = Stage.inactive;
        level = shown = played = idle = 0;
        master = EntityRef.init;
    }
}

/// The Simon Game START timer on the bunny: its game begins, for the player who started it.
@spell("spell_simon_game_start_timer") @spellIds(39_993)
struct SimonGameStart
{
    void on(ref SpellContext s, const ref AuraApplied e)
    {
        if (e.target.entry == 22_923 || e.target.entry == 23_378)
            s.signal(e.target, simonStart);
    }
}

/// Introspection, a cluster of a colour used: a press of that colour in the games of the bunnies within 15 yards (the
/// effect reaches here its player, not each bunny).
@spell("spell_introspection_simon_game") @spellIds(40_055, 40_165, 40_166, 40_167)
struct Introspection
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.effect != 1 || !e.caster.isPlayer)
            return;
        if (e.target.entry == 22_923 || e.target.entry == 23_378)
            return cast(void) s.signal(e.target, simonPress, s.spellId);
        EntityRef[8] near;
        size_t n = s.creaturesNearby(e.caster, 22_923, 15, near[]);
        n += s.creaturesNearby(e.caster, 23_378, 15, near[n .. $]);
        foreach (b; near[0 .. n])
            s.signal(b, simonPress, s.spellId);
    }
}

enum uint circleBunny = 23_040, vimgol = 22_911;

/// Vim'gol's five circles, in the circle bunnies' order, and each one's Population Tester.
private static immutable Location[5] circles = [Location(3304.4f, 4643.9f, 217), Location(3292.6f, 4619.9f, 217),
    Location(3261.9f, 4625.6f, 217), Location(3257.3f, 4653.8f, 217), Location(3279.4f, 4664.3f, 217)];
private static immutable uint[5] testers = [39_834, 39_851, 39_852, 39_853, 39_854];

/// The circle of a bunny here.
private size_t circleOf(Location at) { return nearestOf(circles[], at); }

/// A circle of Vim'gol's: every four seconds it marks the players standing in it (its Population Tester).
@creature("npc_vimgol_visual_bunny")
struct VimgolCircle
{
    // own timers: its tester each four seconds.
    enum Step : ubyte { test }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e) { steps.every(Step.test, 1.msecs, 4.seconds); }

    void on(ref CreatureContext me, Step step) { me.castSelf(testers[circleOf(me.location)], triggered: true); }
}

/// The Pentagram Beam: between circles both held by a player.
@spell("spell_vimgol_pentagram_beam") @spellIds(39_921)
struct PentagramBeam
{
    void on(ref SpellContext s, const ref TargetChecked e)
    {
        if (e.target == e.caster || e.target.entry != circleBunny || e.caster.entry != circleBunny)
            return s.exclude();
        const tester = testers[circleOf(s.location(e.target))];
        EntityRef[10] near;
        foreach (p; near[0 .. s.playersNear(e.target, 4, near[])])
            if (s.hasAura(p, tester))
                return;
        s.exclude();
    }
}

/// The middle of Vim'gol's circles: the five held, he comes; held while he grows, they break his Unholy Growth.
@creature("npc_vimgol_middle_bunny")
struct VimgolMiddle
{
    // own timers: a look at the circles each second, thirty seconds' rest after Vim'gol.
    enum Step : ubyte { scan }
    Schedule!Step steps;
    bool[5] held;
    bool summoned;
    ubyte beamIn = 5, skip;
    EntityRef him;

    void on(ref CreatureContext me, const ref Spawned e) { steps.every(Step.scan, 1.seconds); }

    /// Which circles a player near holds (their tester on him); how many.
    private uint look(ref CreatureContext me)
    {
        held[] = false;
        EntityRef[40] near;
        foreach (p; near[0 .. me.playersNear(30, near[])])
            foreach (i, t; testers)
                held[i] |= me.hasAura(p, t);
        uint n;
        foreach (h; held)
            n += h;
        return n;
    }

    /// The circle bunnies of the circles held.
    private size_t heldBunnies(ref CreatureContext me, ref EntityRef[5] into)
    {
        EntityRef[8] found;
        size_t n;
        foreach (b; found[0 .. me.creaturesNearby(circleBunny, 60, found[])])
        {
            Location at;
            if (me.locationOf(b, at) && held[circleOf(at)] && n < into.length)
                into[n++] = b;
        }
        return n;
    }

    void on(ref CreatureContext me, Step step)
    {
        EntityRef[5] bunnies;
        if (!summoned)
        {
            if (look(me) == 5)
            {
                him = me.summon(vimgol, me.location, 90_000);
                if (!him)
                    return;
                me.castAs(him, 7741, him, triggered: true); // Summoned Demon
                foreach (b; bunnies[0 .. heldBunnies(me, bunnies)])
                    me.castAs(b, 39_921, b, triggered: true); // Pentagram Beam
                me.sayAs(him, 20_773); // "You dare summon me?"
                summoned = true;
                held[] = false;
            }
            else if (--beamIn == 0)
            {
                foreach (b; bunnies[0 .. heldBunnies(me, bunnies)])
                    me.castAs(b, 39_921, b, triggered: true);
                beamIn = 5;
            }
            return;
        }
        if (!me.alive(him) || me.distanceTo(him) > 40)
        {
            summoned = false;
            steps.clear();
            steps.every(Step.scan, 30.seconds, 1.seconds);
            return;
        }
        if (++skip == 3)
        {
            foreach (b; bunnies[0 .. heldBunnies(me, bunnies)])
                me.castAs(b, 40_547, him, triggered: true); // Interrupt Unholy Growth
            skip = 0;
        }
        if (look(me) == 5)
            me.interrupt(him);
    }
}

/// Vim'gol the Vile: Shadow Bolt Volleys; at half his health he goes to the middle of his circles to grow (Unholy
/// Growth, which the circles held break), and dead he leaves his Vile Grimoire.
@creature("npc_vimgol")
struct Vimgol
{
    static immutable Ability[] abilities = [
        { label: "volley", spell: 40_070, aim: Aim.self, first: span(5000), every: span(5000) },
    ];
    Abilities!abilities casts;
    bool grown;

    void on(ref CreatureContext me, const ref Damaged e)
    {
        Location at;
        if (grown || !e.crossed(50))
            return;
        grown = true;
        const middle = me.creatureNearby(23_081, 60);
        if (!middle || !me.locationOf(middle, at))
            return;
        me.combatMovement(on: false);
        me.moveNow(at, 1);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != 1)
            return;
        me.castSelf(40_545); // Unholy Growth
        me.sayText(21_264); // "Now me grow bigger and crush you!"
        me.combatMovement(on: true);
    }

    void on(ref CreatureContext me, const ref Reset e) { grown = false; }

    void on(ref CreatureContext me, const ref Died e) { me.castSelf(39_862, triggered: true); } // the Vile Grimoire
}

/// Vim'gol's Cantation (event 14739): the Soulgrinder at its pool, unless one is near the player.
@scriptedEvent("event_into_the_soulgrinder")
struct IntoTheSoulgrinder
{
    void on(ref EventContext c, const ref EventStarted e)
    {
        Location at;
        if (!e.source.isPlayer || !c.locationOf(e.source, at) || c.creatureNear(soulgrinder, at, 20))
            return;
        c.consume();
        c.summon(soulgrinder, Location(3535.111f, 5590.628f, 0.386f, 0.7854f), 265_000);
    }
}

enum uint soulgrinder = 23_019, sunderedSpirit = 22_912, ritualBunny = 23_037, skulloc = 22_910;

/// The Soulgrinder: its ritual wakes the Sundered Spirits one by one, who fall on it; its beams grow Skulloc
/// Soulgrinder's shadow until he wakes. Its death fails its summoner's quest; Skulloc's ends it.
@creature("npc_soulgrinder")
struct Soulgrinder
{
    static immutable Location[25] spirits = [
        Location(3574.525f, 5624.78f, -9.746f, 5.707f), Location(3558.613f, 5543.979f, -2.241f, 0.995f),
        Location(3542.293f, 5546.184f, -2.308f, 5.096f), Location(3507.783f, 5607.564f, -2.116f, 2.147f),
        Location(3525.318f, 5624.862f, -5.341f, 0.279f), Location(3573.157f, 5592.371f, -4.615f, 2.985f),
        Location(3542.814f, 5622.923f, -3.887f, 0.192f), Location(3574.056f, 5574.628f, -5.578f, 0.279f),
        Location(3559.653f, 5559.587f, -2.850f, 3.019f), Location(3574.718f, 5609.495f, -3.285f, 1.326f),
        Location(3541.38f, 5559.73f, -2.666f, 2.827f), Location(3542.222f, 5573.395f, -2.644f, 4.276f),
        Location(3557.254f, 5591.203f, -2.994f, 3.019f), Location(3558.495f, 5577.132f, -3.076f, 3.892f),
        Location(3557.081f, 5612.431f, -4.562f, 1.518f), Location(3542.203f, 5608.064f, -3.378f, 0.157f),
        Location(3558.009f, 5626.0f, -5.146f, 3.857f), Location(3524.67f, 5608.019f, -3.321f, 2.042f),
        Location(3510.031f, 5575.792f, -1.806f, 4.904f), Location(3508.348f, 5589.707f, -0.896f, 1.623f),
        Location(3507.988f, 5561.777f, 1.994f, 2.810f), Location(3509.509f, 5625.191f, -4.462f, 0.070f),
        Location(3525.131f, 5573.122f, -1.623f, 6.126f), Location(3493.974f, 5594.064f, -0.037f, 2.670f),
        Location(3526.678f, 5560.159f, -0.802f, 0.942f)];
    static immutable Location[4] bunnyAt = [Location(3491.224f, 5529.023f, 17.143f, 6.196f),
        Location(3464.954f, 5564.684f, 17.9998f, 5.6723f), Location(3515.02f, 5524.39f, 16.8927f, 3.5605f),
        Location(3468.82f, 5581.41f, 17.5205f, 0.01745f)];
    // own timers: the ritual's beats (a spirit each six seconds, Skulloc's waking).
    enum Step : ubyte { spirit, attack, wake, done }
    Schedule!Step steps;
    EntityRef[25] spirit;
    EntityRef[4] bunny;
    EntityRef sk;
    ubyte woken, bunnies;
    ubyte attacker; // the spirit to set on it next

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        foreach (i, at; spirits)
            spirit[i] = me.summon(sunderedSpirit, at);
        steps.after(Step.spirit, 7.seconds);
    }

    private void beam(ref CreatureContext me)
    {
        if (const b = me.summon(ritualBunny, bunnyAt[bunnies]))
        {
            bunny[bunnies++] = b;
            me.castAs(b, 39_920, me.self); // Ritual Visual (beam)
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.spirit: nextSpirit(me); break;
        case Step.attack: me.attack(spirit[attacker], me.self); break;
        case Step.wake:
            me.sayOther(sk, -1_015_016); // "Argh! I will shred your soul and grind it to dust!"
            me.unitFlagsOf(sk, UnitFlag.immuneToPlayer | UnitFlag.uninteractible, set: false);
            steps.after(Step.done, 6.seconds);
            break;
        case Step.done:
            me.removeAura(sk, 39_947);
            me.interrupt();
            break;
        }
    }

    private void nextSpirit(ref CreatureContext me)
    {
        const s = spirit[woken];
        me.unitFlagsOf(s, UnitFlag.uninteractible | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
        me.castAs(s, 39_916, s, triggered: true); // Soulgrinder Ghost Transform
        me.castAs(s, 28_126, s, triggered: true); // Spirit Particles (purple)
        me.castAs(s, 17_321, s, triggered: true); // Spirit Spawn-in
        attacker = woken;
        steps.after(Step.attack, (2000 + me.random(2001)).msecs);
        switch (++woken)
        {
        case 2:
            beam(me);
            sk = me.summon(skulloc, Location(3478.563f, 5550.74f, 7.839f, 0.3665f), 300_000);
            me.castAs(sk, 39_943, sk, triggered: true); // Shadowform 1
            break;
        case 8, 14:
            beam(me);
            me.castAs(sk, woken == 8 ? 39_944 : 39_946, sk, triggered: true); // Shadowform 2, 3
            me.castAs(sk, 39_951, sk, triggered: true);
            break;
        case 20:
            beam(me);
            static immutable uint[3] shadows = [39_943, 39_944, 39_946];
            foreach (aura; shadows)
                me.removeAura(sk, aura);
            me.castAs(sk, 39_947, sk, triggered: true); // Shadowform 4
            me.castAs(sk, 39_951, sk, triggered: true);
            break;
        case 25:
            foreach (b; bunny[0 .. bunnies])
                me.interrupt(b);
            foreach (ref one; spirit)
                me.despawn(one);
            me.castSelf(39_914, triggered: true); // Scare Soulgrinder Ghost
            me.castAs(sk, 39_947, sk, triggered: true);
            me.castAs(sk, 39_951, sk, triggered: true);
            me.castSpell(39_920, sk);
            steps.cancel(Step.attack);
            steps.after(Step.wake, 4.seconds);
            return;
        default: break;
        }
        steps.after(Step.spirit, 6.seconds);
    }

    private void clearAway(ref CreatureContext me)
    {
        foreach (b; bunny[0 .. bunnies])
            me.despawn(b);
        bunnies = 0;
        foreach (one; spirit)
            if (one)
                me.despawn(one);
    }

    /// Its time up with the ritual undone (Skulloc has his own).
    void on(ref CreatureContext me, const ref Unsummoned e) { clearAway(me); }

    void on(ref CreatureContext me, const ref Died e)
    {
        clearAway(me);
        if (me.owner.isPlayer)
            me.failQuest(me.owner, 11_000);
        me.sayOther(sk, -1_015_017); // "Weak, little bugs! Your souls aren't worth eating..."
        me.despawn(sk);
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        if (e.summoned != sk || e.gone)
            return;
        clearAway(me);
        me.despawn();
    }
}

/// Mog'dorg the Wizened: Skulloc's soul handed in, he names the new king or queen of the ogres, and they come to
/// Ogri'la to kneel (the world DB's relay).
@creature("npc_mogdorg_the_wizened")
struct MogdorgTheWizened
{
    void on(ref CreatureContext me, const ref QuestRewarded e)
    {
        if (e.quest != 11_000)
            return;
        // "Now all Sons of Gruul dead! Now new $g king : queen; lead all ogres to Ogri'la!"
        me.sayText(20_957, e.player);
        me.relay(10_104, e.player);
    }
}

/// A Bloodmaul or Bladespire Supplicant at the crowning: it kneels with the rest, then makes merry (dances,
/// drinks, roars, cheers; a drummer drums), and kneels to the new king or queen who comes near.
@creature("npc_supplicant")
struct Supplicant
{
    enum Mood : ubyte { waiting, mingling, kneeling, drumming }
    // own timers: the crowning's beats from its arrival, and its merrymaking.
    enum Step : ubyte { faceKing, revel, kneel, rise, turn, drum, merry, drink, noise }
    Schedule!Step steps;
    static immutable Area[] areas = [around("king", 7)];
    Watched!areas watched;
    Mood mood;
    bool drummer, noisy, drinking;
    EntityRef king, lastFaced;

    void on(ref CreatureContext me, const ref WaypointReached e)
    {
        if (e.point != 1 || mood != Mood.waiting)
            return;
        const bloodmaul = me.entryOf(me.self) == 23_052;
        drummer = e.path == (bloodmaul ? 33 : 38);
        noisy = bloodmaul ? e.path == 18 || e.path == 34 || e.path == 41 || e.path == 52 : e.path == 5 || e.path == 53;
        steps.after(Step.faceKing, 25.seconds);
        steps.after(Step.revel, 62.seconds);
    }

    private EntityRef theKing(ref CreatureContext me)
    {
        if (!king)
            king = me.owner.isPlayer ? me.owner : me.playerNearby(80);
        return king;
    }

    private void sober(ref CreatureContext me)
    {
        me.emoteState(0);
        drinking = false;
        me.restoreEquipment();
        me.removeAura(me.self, 35_777);
    }

    void on(ref CreatureContext me, Arrived!"king" e)
    {
        if (mood != Mood.mingling || (theKing(me) && e.unit != king))
            return;
        sober(me);
        steps.cancel(Step.merry);
        steps.cancel(Step.turn);
        me.face(e.unit);
        static immutable uint[5] words = [
            20_959, // "Da $g king : queen;!"
            20_960, // "$G King : Queen; $n."
            20_962, // "$G Him : Her; look too pretty to be da ruler."
            20_964, // "Shh... quiet, it da new $g king : queen;."
            20_965, // "$G Him : Her; so tiny! How $g him : her; rule?"
        ];
        if (me.random(20) == 0)
            me.sayText(words[me.random(5)], e.unit);
        mood = Mood.kneeling;
        steps.after(Step.kneel, 1500.msecs);
    }

    void on(ref CreatureContext me, const ref EmoteReceived e)
    {
        if (theKing(me) && e.player != king)
            return;
        switch (e.textEmote)
        {
        case 34: me.emote(94); break; // dance
        case 101: me.emote(3); break; // wave
        case 75: me.emote(15); break; // roar
        case 72: me.sayText(20_929, e.player); break; // point: "What me do wrong, my $g king : queen;?"
        case 58: me.sayText(20_928, e.player); break; // kiss: "Aw, me not think it work out between us."
        case 3: me.sayText(20_925, e.player); break; // angry: "The %s cowers at the sight of his angered ..."
        case 39: // fart
            me.sayText(20_926, e.player); // "%s brushes up against $n and farts like only an ogre can."
            me.sayText(20_927, e.player); // "Me like to fart, too!"
            break;
        default: break;
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.faceKing: me.face(theKing(me)); break;
        case Step.revel:
            if (noisy)
                steps.after(Step.noise, (4000 + me.random(11_001)).msecs);
            if (drummer)
            {
                mood = Mood.drumming;
                me.equip(5301);
                steps.after(Step.drum, 1.msecs);
                break;
            }
            mood = Mood.mingling;
            steps.after(Step.turn, 1.msecs);
            steps.after(Step.merry, 1.msecs);
            break;
        case Step.kneel:
            me.standState(StandState.kneel);
            steps.after(Step.rise, 15.seconds);
            break;
        case Step.rise:
            me.standState(StandState.stand);
            mood = Mood.mingling;
            steps.after(Step.turn, 1200.msecs);
            steps.after(Step.merry, 5.seconds);
            break;
        case Step.turn: turn(me); break;
        case Step.drum:
            if (const d = me.creatureNearby(23_056, 10)) // Ogre Drum Bunny
                me.face(d);
            me.emote(402); // ONESHOT_CUSTOMSPELL01
            steps.after(Step.drum, (3600 + me.random(3701)).msecs);
            break;
        case Step.merry: merry(me); break;
        case Step.drink:
            if (!drinking)
                break;
            me.emote(92); // ONESHOT_EAT_NOSHEATHE
            steps.after(Step.drink, 1200.msecs);
            break;
        case Step.noise:
            me.playSound(11_627 + me.random(4));
            steps.after(Step.noise, (10_000 + me.random(27_001)).msecs);
            break;
        }
    }

    /// It faces another supplicant near (not the last it faced, if it can).
    private void turn(ref CreatureContext me)
    {
        me.emoteState(0);
        EntityRef[24] near;
        size_t n = me.creaturesNearby(23_052, 10, near[]);
        n += me.creaturesNearby(23_053, 10, near[n .. $]);
        if (n)
        {
            auto i = me.random(cast(uint) n);
            if (near[i] == lastFaced && n > 1)
                i = cast(uint)((i + 1) % n);
            lastFaced = near[i];
            me.face(lastFaced);
        }
        steps.after(Step.turn, (3600 + me.random(41_401)).msecs);
    }

    private void merry(ref CreatureContext me)
    {
        sober(me);
        switch (me.random(5))
        {
        case 0: me.emoteState(10); break; // STATE_DANCE
        case 1:
            me.equip(2703);
            me.castSelf(35_777, triggered: true); // Bloodmaul Intoxication Visual
            drinking = true;
            steps.after(Step.drink, 1.msecs);
            break;
        case 2:
            me.emote(15); // ONESHOT_ROAR
            if (me.random(5) == 0)
                me.playSound(402);
            break;
        case 3:
            me.emote(4); // ONESHOT_CHEER
            if (me.random(5) == 0)
                me.playSound(396);
            break;
        default: me.emote(1); break; // ONESHOT_TALK
        }
        steps.after(Step.merry, (4800 + me.random(11_201)).msecs);
    }
}

unittest
{
    import dmangos.content.testhost : Driven;

    // The relic's game: started, it prepares its first level; three seconds on it shows a colour, then waits for
    // the player; five idle seconds fail it.
    auto m = Driven!(dmangos.content.bladesedgeogrila).make("npc_simon_game_bunny");
    m.raise(Spawned());
    m.raise(Signal(EntityRef(7), simonStart));
    assert(m.host.did("cast 40494"));
    foreach (_; 0 .. 4)
        m.tick(1000);
    assert(m.host.did("cast 40244")); // (blue: `random` answers 0)
    foreach (_; 0 .. 9)
        m.tick(1000);
    assert(m.host.did("cast 40437"));
}
