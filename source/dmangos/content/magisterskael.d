/// Magisters' Terrace: Kael'thas Sunstrider, his phoenixes, Arcane Spheres and Flame Strikes.
///
/// Facts from CMaNGOS-tbc's `boss_felblood_kaelthas` (his timers, phases and lines; its spell code for Gravity
/// Lapse, Clear Flight, Flame Strike and the beam's end), the world DB (his centre: `spell_target_position`) and
/// 2.4.3's
/// Spell.dbc (each spell cast below is there, and each line in `script_text` or `broadcast_text`).
/// - His words as a player first comes near, out of reach till they end.
/// - Above half: Fireball, a Phoenix (his words), Flame Strike at a player (his words); on heroic Shock Barrier each
///   minute and Pyroblast two seconds on.
/// - At half, to his centre, still; then Gravity Lapse over and over: each player thrown up at one of five places
///   about him, flying and hurt each second (his words, first and later); four and a half seconds on three Arcane
///   Spheres, a second and a half on his beams for thirty seconds; their end clears the flight, and Power Feedback
///   stuns him ten seconds (his words) before the next.
/// - Brought down: his last words and gestures, and his death. A wipe: he goes, back half a minute on.
/// - A Phoenix burns those near and itself; dead, an egg, which hatches it again in 15 seconds if not broken. An
///   Arcane Sphere chases a player of his, pulsing, for thirty seconds. A Flame Strike falls five seconds after it is
///   marked.
/// (Done in the script, as this engine has it not: a creature's own periodic trigger auras (Burn, Arcane Sphere
/// Passive), Gravity Lapse's and Clear Flight's script effects, the Flame Strike's fall at its mark's end, the
/// phoenix's egg (no script in CMaNGOS-tbc), his death after his last words (3617, which 2.4.3 has not).)
module dmangos.content.magisterskael;

import dmangos.scripting;

enum : uint { flameStrikeMark = 24_666, phoenix = 24_674, phoenixEgg = 24_675, arcaneSphere = 24_708 }

private enum float ownFacing = 4.75f;

@creature("boss_felblood_kaelthas")
struct Kaelthas
{
    enum Phase : ubyte { fire, lapse }
    static immutable Ability[] abilities = [
        { label: "fireball", spell: 44_189, heroicSpell: 46_164, aim: Aim.victim, first: span(0),
            every: span(2000, 3000),
          phases: inPhases(Phase.fire) },
        { label: "phoenix", spell: 44_194, aim: Aim.self, first: span(10_000), every: span(45_000), say: 25_388,
          phases: inPhases(Phase.fire) }, // "Vengeance burns!"
        { label: "flameStrike", spell: 44_192, heroicSpell: 46_162, aim: Aim.randomPlayer, first: span(25_000),
          every: span(15_000, 25_000), say: 25_389, phases: inPhases(Phase.fire) }, // "Felomin Ashal!"
        { label: "shockBarrier", spell: 46_165, aim: Aim.self, first: span(60_000), every: span(60_000),
          when: check("heroicMode"), phases: inPhases(Phase.fire) },
    ];
    Abilities!abilities casts;
    Phases!Phase phase;
    static immutable Area[] areas = [around("intro", 55, once: true)];
    Watched!areas watched;
    // own timers: his words as players come (and their pauses); Pyroblast two seconds after Shock Barrier; the
    // Gravity Lapse cycle's beats; a Flame Strike's fall five seconds after its mark; a look each second at the eggs
    // (each hatches in 15); his last words' gestures.
    enum Step : ubyte
    {
        intro1, intro2, intro3, introEnd, pyroblast, lapse, spheres, beams, strikeFalls, eggs, outro1, outro2, outro3,
        outro4, outroEnd,
    }
    Schedule!Step steps;
    bool introStarted, introDone, firstLapse, dying;
    EntityRef[4] marks;     // Flame Strike marks to fall
    EntityRef[8] eggs;      // phoenix eggs, and their seconds
    ubyte[8] eggAge;

    private void reset(ref CreatureContext me)
    {
        me.spellList(uint.max);
        foreach (s; [Step.pyroblast, Step.lapse, Step.spheres, Step.beams, Step.strikeFalls, Step.eggs])
            steps.cancel(s);
        phase.go(this, me, Phase.fire);
        firstLapse = true;
        dying = false;
        me.deathPrevention(on: true);
        me.rangedMode(on: true, 20);
        me.combatMovement(on: true);
        me.melee(on: true);
        me.reactState(introDone ? Reaction.aggressive : Reaction.passive);
        despawnSummons(me);
    }
    void on(ref CreatureContext me, const ref Spawned e) { reset(me); }
    void on(ref CreatureContext me, const ref Reset e) { reset(me); }

    bool heroicMode(ref CreatureContext me) { return me.heroic; }

    void on(ref CreatureContext me, Arrived!"intro" e)
    {
        if (introStarted)
            return;
        introStarted = true;
        me.unitFlags(UnitFlag.immuneToPlayer);
        steps.after(Step.intro1, 5500.msecs);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e) { steps.after(Step.eggs, 1.seconds); }

    void on(ref CreatureContext me, const ref Evaded e)
    {
        despawnSummons(me);
        me.despawn(); // (back half a minute on: his copy's)
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        switch (e.spell)
        {
        case 46_165: // Shock Barrier
            steps.after(Step.pyroblast, 2.seconds);
            break;
        case 44_192, 46_162: // Flame Strike: its mark's five seconds
            EntityRef[8] found;
            foreach (one; found[0 .. me.creaturesNearby(flameStrikeMark, 80, found[])])
                if (!me.hasAura(one, 44_191))
                    foreach (ref slot; marks)
                        if (!slot || !me.alive(slot))
                        {
                            slot = one;
                            me.castAs(one, 44_191, one, triggered: true); // (its mark)
                            break;
                        }
            steps.after(Step.strikeFalls, 5.seconds);
            break;
        case 44_218: // Gravity Lapse - Center Teleport
            me.combatMovement(on: false);
            me.melee(on: false);
            phase.go(this, me, Phase.lapse);
            steps.after(Step.lapse, 0.seconds);
            break;
        case 44_224: // Gravity Lapse: each player thrown up about him
            me.say(firstLapse ? -1_585_026 : -1_585_028); // "I'll turn your world... upside... down.", "Do not get..."
            firstLapse = false;
            lapse(me);
            me.faceAngle(ownFacing);
            steps.after(Step.spheres, 4500.msecs);
            break;
        default:
        }
    }

    /// Gravity Lapse's script effect: each player teleported to one of five places about him (by its order), flying,
    /// and hurt each second.
    private void lapse(ref CreatureContext me)
    {
        static immutable uint[5] places = [44_219, 44_220, 44_221, 44_222, 44_223];
        EntityRef[40] fighting;
        uint k;
        foreach (who; fighting[0 .. me.threatList(fighting[])])
        {
            if (!who.isPlayer)
                continue;
            me.castSpell(places[k++ % 5], who, triggered: true);
            me.castAs(who, 44_227, who, triggered: true); // Gravity Lapse (flight)
            me.castAs(who, me.heroic ? 44_226 : 49_887, who, triggered: true); // Gravity Lapse (its harm)
        }
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (dying)
            return;
        if (ulong(e.amount) + 1 >= me.healthOf(me.self))
            return outro(me);
        if (phase.now == Phase.fire && e.crossed(50))
            me.castSelf(44_218, triggered: true); // Gravity Lapse - Center Teleport
    }

    /// Gravity Lapse over: the players fly no more, nor are hurt by it.
    private void land(ref CreatureContext me)
    {
        me.castSelf(44_232, triggered: true); // Clear Flight
        EntityRef[40] fighting;
        foreach (who; fighting[0 .. me.threatList(fighting[])])
            foreach (aura; [44_227u, 44_226u, 49_887u])
                me.removeAura(who, aura);
    }

    /// His beams' end: the flight cleared, then Power Feedback (his words), then the next Gravity Lapse.
    void on(ref CreatureContext me, const ref AuraRemoved e)
    {
        if (dying)
            return;
        if (e.spell == 44_251) // Gravity Lapse Beam Visual Periodic
        {
            land(me);
            me.say(-1_585_027); // "Master, grant me strength."
            me.castSelf(me.heroic ? 47_109 : 44_233, triggered: true); // Power Feedback
        }
        else if (e.spell == 44_233 || e.spell == 47_109)
            steps.after(Step.lapse, 0.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.intro1:
            me.emoteState(1); // (talking)
            me.say(-1_585_023); // "Don't look so smug! ..."
            steps.after(Step.intro2, 15.seconds);
            break;
        case Step.intro2:
            me.emote(11); // (laughs)
            steps.after(Step.intro3, 5.seconds);
            break;
        case Step.intro3:
            me.say(-1_585_030); // "Oh no, he was merely an instrument, ..."
            steps.after(Step.introEnd, 15_500.msecs);
            break;
        case Step.introEnd:
            introDone = true;
            me.emoteState(0);
            me.unitFlags(UnitFlag.immuneToPlayer, set: false);
            me.reactState(Reaction.aggressive);
            break;
        case Step.pyroblast:
            if (me.inCombat && me.castSpell(36_819, me.victim) == ActionResult.ok) // Pyroblast
                me.sayText(20_775); // "%s begins to cast Pyroblast!"
            break;
        case Step.lapse:
            if (!me.inCombat || dying)
                break;
            if (me.casting || me.castSelf(44_224) != ActionResult.ok) // Gravity Lapse
                steps.after(Step.lapse, 500.msecs);
            break;
        case Step.spheres:
            me.faceAngle(ownFacing);
            foreach (i; 0 .. 3)
                me.castSelf(44_265, triggered: true); // Summon Arcane Sphere
            steps.after(Step.beams, 1500.msecs);
            break;
        case Step.beams:
            me.castSelf(44_251, triggered: true); // Gravity Lapse Beam Visual Periodic
            me.melee(on: true);
            break;
        case Step.strikeFalls:
            foreach (ref one; marks)
                if (one && me.alive(one) && me.hasAura(one, 44_191))
                {
                    me.castAs(one, me.heroic ? 46_163 : 44_190, one, triggered: true); // Flame Strike
                    me.despawn(one, 9000);
                    one = EntityRef.init;
                }
            break;
        case Step.eggs:
            hatch(me);
            if (me.inCombat)
                steps.after(Step.eggs, 1.seconds);
            break;
        case Step.outro1: me.castSelf(48_348, triggered: true); steps.after(Step.outro2, 2500.msecs); break;
        case Step.outro2: me.castSelf(48_349, triggered: true); steps.after(Step.outro3, 2500.msecs); break;
        case Step.outro3: me.castSelf(48_350, triggered: true); steps.after(Step.outro4, 2500.msecs); break;
        case Step.outro4: me.castSelf(48_350, triggered: true); steps.after(Step.outroEnd, 1500.msecs); break;
        case Step.outroEnd:
            me.unitFlags(UnitFlag.uninteractible, set: false);
            me.deathPrevention(on: false);
            me.die();
            break;
        }
    }

    /// Each egg 15 seconds old and not broken hatches its phoenix again.
    private void hatch(ref CreatureContext me)
    {
        EntityRef[8] found;
        foreach (one; found[0 .. me.creaturesNearby(phoenixEgg, 100, found[])])
        {
            size_t free = eggs.length;
            bool known;
            foreach (i, egg; eggs)
            {
                known |= egg == one;
                if (!egg && free == eggs.length)
                    free = i;
            }
            if (!known && free < eggs.length)
            {
                eggs[free] = one;
                eggAge[free] = 0;
            }
        }
        foreach (i, ref egg; eggs)
        {
            if (!egg)
                continue;
            if (!me.alive(egg))
            {
                egg = EntityRef.init;
                continue;
            }
            if (++eggAge[i] < 15)
                continue;
            Location at;
            if (me.locationOf(egg, at))
                if (const bird = me.summon(phoenix, at))
                    me.castAs(bird, 44_196, bird, triggered: true); // Rebirth
            me.despawn(egg);
            egg = EntityRef.init;
        }
    }

    /// Brought down: his last words and gestures, then his death.
    private void outro(ref CreatureContext me)
    {
        dying = true;
        me.interrupt();
        despawnSummons(me);
        foreach (s; [Step.lapse, Step.spheres, Step.beams, Step.pyroblast, Step.eggs])
            steps.cancel(s);
        me.removeAura(me.self, 44_251);
        land(me);
        me.melee(on: false);
        me.reactState(Reaction.passive);
        me.unitFlags(UnitFlag.uninteractible);
        me.say(-1_585_029); // "My demise accomplishes nothing! ..."
        me.faceAngle(ownFacing);
        steps.after(Step.outro1, 1200.msecs);
    }

    private void despawnSummons(ref CreatureContext me)
    {
        static immutable uint[4] summoned = [flameStrikeMark, phoenix, phoenixEgg, arcaneSphere];
        EntityRef[16] found;
        foreach (entry; summoned)
            foreach (one; found[0 .. me.creaturesNearby(entry, 150, found[])])
                me.despawn(one);
        marks[] = EntityRef.init;
        eggs[] = EntityRef.init;
    }
}

/// A Phoenix: burning, at a player; dead, its egg.
@creature("mob_phoenix")
struct Phoenix
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.castSelf(44_197, triggered: true); // Burn
        me.zoneCombat();
        if (const who = me.selectTarget(Pick.random, PickFilter.player))
            me.attack(who);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.castSelf(44_199, triggered: true); // Ember Blast
        Location at;
        me.locationOf(me.self, at);
        me.summon(phoenixEgg, at, 16_000);
        me.despawn(1000);
    }
}

/// Burn (44197): each tick its fire about the phoenix, and a twentieth of its own health (CMaNGOS-tbc's core).
@spell("spell_phoenix_burn") @spellIds(44_197)
struct PhoenixBurn
{
    void on(ref SpellContext s, const ref AuraTicked e)
    {
        s.consume();
        s.castSpell(e.target, 44_198, e.target);
        s.damage(e.target, s.maxHealth(e.target) / 20);
    }
}

/// An Arcane Sphere: chases a player Kael'thas fights, pulsing, another every 5-15 seconds; gone in thirty.
@creature("mob_arcane_sphere")
struct ArcaneSphere
{
    // own timers: its next player; its end.
    enum Step : ubyte { chase, end }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.castSelf(44_263, triggered: true); // Arcane Sphere Passive
        me.zoneCombat();
        steps.after(Step.chase, (1000 + me.random(1001)).msecs);
        steps.after(Step.end, 30.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.end)
            return me.die();
        if (const who = me.selectTarget(Pick.random, PickFilter.player))
        {
            me.addThreat(who, 1_000_000);
            me.attack(who);
        }
        steps.after(Step.chase, (5000 + me.random(10_001)).msecs);
    }
}

/// Arcane Sphere Passive (44263): each tick its pulse.
@spell("spell_arcane_sphere_passive") @spellIds(44_263)
struct ArcaneSpherePassive
{
    void on(ref SpellContext s, const ref AuraTicked e)
    {
        s.consume();
        s.castSpell(e.target, 44_264, e.target);
    }
}
