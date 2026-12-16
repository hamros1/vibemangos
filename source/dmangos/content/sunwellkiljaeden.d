/// Sunwell Plateau (map 580): Kil'jaeden, the blue flight's help, and the end with Velen and Liadrin.
///
/// Facts from CMaNGOS-tbc's `boss_kiljaeden` (its timers, its words in order, its choices, with its spell code for
/// Armageddon, Darkness of Souls, Flame Dart, Shadow Spike, Sinister Reflection and the drakes), its world DB (the
/// places of the end), 2.4.3's Spell.dbc (each spell below is there) and broadcast_text (each line, by its
/// `script_texts` row).
/// - Kil'jaeden rises from the Sunwell (his words eleven seconds on), Kalecgos above it (his words 35 seconds on):
///   Soul Flay at his victim, Legion Lightning at a player, Fire Bloom, Shield Orbs (one at a time; at 85% two, at 55%
///   three; none at the last); Berserk at fifteen minutes.
/// - At 85%, 55% and 25%: his Sinister Reflections of a player (four, each with its class's ways, at that player),
///   Wing Sweeps, Shadow Spike; Kalecgos and Anveena's words, and Kalecgos's orbs ready (one, one, then all four);
///   then on with Darkness of Souls (its end: all struck, his words), Flame Dart, and from 55% Armageddon (fire
///   falling at players); at 25% Anveena gives herself (Sacrifice of Anveena: his weakness), Kalecgos's words.
/// - An Orb of the Blue Flight used: its user takes a blue drake (Power of the Blue Flight) and fights as one.
/// - A wipe: all back half a minute on (the Hands of the Deceiver, Anveena).
/// - His death: Kalecgos's farewell to Anveena; riftwalkers open a portal from Shattrath, soldiers come and kneel,
///   Velen and Liadrin come; Velen's words of M'uru's heart (the Core of Entropius lit, his channel ending as it comes
///   down), Liadrin's; the Sunwell
///   rekindled; all go.
/// (Not done: the Shield Orbs' and Kalecgos's circling, the end's walks (none in the world DB: straight to their
/// places); Breath: Haste's limit beside Bloodlust; the reflections' copied looks where the engine has no clone
/// aura. Done in the script, as this engine has it not: Armageddon's falls, Darkness of Souls's end, Flame Dart's
/// bursts, Shadow Spike's aim, the reflections, the drake's possession and end.)
module dmangos.content.sunwellkiljaeden;

import core.time : Duration;
import dmangos.scripting;
import dmangos.content.sunwell;
import dmangos.content.sunwellkalecgos : killed;

private immutable Location[3] orbPlaces = [Location(1721.7328f, 616.782f, 45.059704f, 4.106034f),
    Location(1694.8438f, 651.71295f, 28.45205f, 5.201988f), Location(1682.4557f, 609.28815f, 28.315763f, 0.031091f)];

/// One line of his transitions: who says it (0 Kil'jaeden, 1 Kalecgos, 2 Anveena; none if 0), what is done, and the
/// wait after it.
private struct Line
{
    ubyte who;
    int text;
    KjAction action;
    ushort waitMs;
}

private enum KjAction : ubyte
{
    none, reflection, sweep1, sweep2, shadowSpike, phaseDarkness, phaseArmageddon, orb, orbFromKalec, sweep3,
    sacrifice, phaseSacrifice, allOrbs,
}

private immutable Line[] toDarkness = [
    { action: KjAction.reflection, waitMs: 1000 }, { action: KjAction.sweep1, waitMs: 17_000 },
    { action: KjAction.shadowSpike, waitMs: 6000 },
    { who: 1, text: -1_580_081, waitMs: 5000 }, // "Anveena, you must awaken! This world needs you!"
    { who: 2, text: -1_580_082, waitMs: 6000 }, // "I serve only the master now."
    { who: 0, text: -1_580_077, action: KjAction.phaseDarkness }, // "I will not be denied! This world shall fall!"
    { who: 1, text: -1_580_091, action: KjAction.orb }, // "I will channel my powers into the orbs! Be ready!"
];
private immutable Line[] toArmageddon = [
    { action: KjAction.reflection, waitMs: 1000 }, { action: KjAction.sweep2, waitMs: 15_000 },
    { action: KjAction.shadowSpike, waitMs: 6500 },
    // "You must let go! You must become what you were always meant to be! ..."
    { who: 1, text: -1_580_083, waitMs: 7000 },
    { who: 2, text: -1_580_084, waitMs: 6000 }, // "But I'm... lost. I cannot find my way back."
    { who: 0, text: -1_580_078, action: KjAction.phaseArmageddon }, // "Do not harbor false hope! You cannot win!"
    { action: KjAction.orbFromKalec },
];
private immutable Line[] toSacrifice = [
    { action: KjAction.reflection, waitMs: 1000 }, { action: KjAction.sweep2, waitMs: 6000 },
    { action: KjAction.shadowSpike, waitMs: 10_000 },
    { who: 1, text: -1_580_085, waitMs: 2000 }, // "Anveena I love you! Focus on my voice! ..."
    { who: 2, text: -1_580_086, waitMs: 7500 }, // "Kalec... Kalec?"
    { who: 1, text: -1_580_087, waitMs: 5000 }, // "Yes Anveena! Let fate embrace you now!"
    { who: 2, text: -1_580_088, waitMs: 1000 }, // "The nightmare is over! The spell is broken! Goodbye Kalec, my love!"
    { who: 0, text: -1_580_079, action: KjAction.sweep3, waitMs: 6000 }, // "Aggghh! The powers of the Sunwell... ..."
    { action: KjAction.sacrifice, waitMs: 5500 },
    { action: KjAction.phaseSacrifice },
    { who: 1, text: -1_580_094, action: KjAction.allOrbs, waitMs: 5000 }, // "I have channeled all I can! ..."
    { who: 1, text: -1_580_090 }, // "Strike now heroes, while he is weakened! Vanquish the Deceiver!"
];

@creature("boss_kiljaeden")
struct Kiljaeden
{
    enum Phase : ubyte { inferno, darkness, armageddon, sacrifice, transition }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "berserk", spell: 26_662, aim: Aim.self, first: span(900_000) },
        { label: "soulFlay", spell: 45_442, aim: Aim.victim, first: span(1000), every: span(3000, 4000),
          phases: inPhases(Phase.inferno, Phase.darkness, Phase.armageddon, Phase.sacrifice) },
        { label: "legionLightning", spell: 45_664, aim: Aim.randomPlayer, first: span(2000, 5000),
          every: span(14_000, 18_000), phases: inPhases(Phase.inferno) },
        { label: "fireBloom", spell: 45_641, aim: Aim.self, first: span(6000, 10_000), every: span(20_000, 23_000),
          phases: inPhases(Phase.inferno) },
        { label: "legionLightningLater", spell: 45_664, aim: Aim.randomPlayer, first: span(10_000, 14_000),
          every: span(14_000, 18_000), phases: inPhases(Phase.darkness, Phase.armageddon, Phase.sacrifice) },
        { label: "fireBloomLater", spell: 45_641, aim: Aim.self, first: span(20_000, 22_000),
          every: span(20_000, 23_000), phases: inPhases(Phase.darkness, Phase.armageddon) },
        { label: "fireBloomLast", spell: 45_641, aim: Aim.self, first: span(6000, 22_000), every: span(20_000, 28_000),
          phases: inPhases(Phase.sacrifice) },
        { label: "darknessOfSouls", spell: 46_605, aim: Aim.self, first: span(45_000), every: span(45_000),
          phases: inPhases(Phase.darkness, Phase.armageddon) },
        { label: "darknessOfSoulsLast", spell: 46_605, aim: Aim.self, first: span(17_000), every: span(25_000),
          phases: inPhases(Phase.sacrifice) },
        { label: "flameDart", spell: 45_737, aim: Aim.self, first: span(20_000), every: span(16_000, 26_000),
          phases: inPhases(Phase.darkness, Phase.armageddon) },
        { label: "flameDartLast", spell: 45_737, aim: Aim.self, first: span(15_000, 20_000),
          every: span(16_000, 26_000), phases: inPhases(Phase.sacrifice) },
        { label: "armageddon", spell: 45_921, aim: Aim.self, first: span(21_000), every: span(25_000),
          phases: inPhases(Phase.armageddon) },
        { label: "armageddonLast", spell: 45_921, aim: Aim.self, first: span(6000), every: span(20_000),
          phases: inPhases(Phase.sacrifice) },
    ];
    Abilities!abilities casts;
    EntityRef kalec;
    EntityRef[3] shieldOrbs;
    ubyte maxOrbs = 1;
    ubyte at; // the line of the transition under way
    bool risen;
    // own timers: he fights eleven seconds after he rose; Kalecgos's words; Shield Orbs; his transitions' lines.
    enum Step : ubyte { rise, kalecWords, shieldOrb, line }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.combatMovement(on: false);
        me.melee(on: false);
        me.reactState(Reaction.passive);
        me.castSelf(47_113, triggered: true); // Knockback
        me.castSelf(46_548, triggered: true); // Swat
        me.castSelf(26_586, triggered: true); // Birth
        kalec = me.summon(kalecKJ, Location(1734.465f, 592.5678f, 142.3971f, 4.533074f));
        steps.after(Step.rise, 11.seconds);
        steps.after(Step.kalecWords, 35.seconds);
    }

    void on(ref CreatureContext me, const ref KilledUnit e) { killed(me, e, 25_549, 25_550); }

    void on(ref CreatureContext me, const ref Evaded e)
    {
        despawnOrbs(me);
        EntityRef[16] reflections;
        foreach (one; reflections[0 .. me.creaturesNearby(sinisterReflection, 200, reflections[])])
            me.despawn(one);
        me.castSelf(46_707, triggered: true); // Destroy All Drakes
        me.despawn();
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        despawnOrbs(me);
        steps.clear();
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        foreach (ref one; shieldOrbs)
            if (one == e.summoned)
                one = EntityRef.init;
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (phase == Phase.inferno && e.after < 85)
            transition(me, Phase.darkness);
        else if (phase == Phase.darkness && e.after < 55)
            transition(me, Phase.armageddon);
        else if (phase == Phase.armageddon && e.after < 25)
        {
            me.removeAura(me.self, 45_921);
            transition(me, Phase.sacrifice);
        }
    }

    private Phase next; // the phase his transition leads to

    private void transition(ref CreatureContext me, Phase to)
    {
        next = to;
        phase.go(this, me, Phase.transition);
        me.melee(on: false);
        at = 0;
        steps.cancel(Step.shieldOrb);
        steps.after(Step.line, 2.seconds);
    }

    private const(Line)[] lines() const
    {
        return next == Phase.darkness ? toDarkness : next == Phase.armageddon ? toArmageddon : toSacrifice;
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.rise:
            risen = true;
            me.reactState(Reaction.aggressive);
            me.unitFlags(UnitFlag.uninteractible, set: false);
            me.say(-1_580_069); // "The expendable have perished. So be it! ..."
            me.melee(on: true);
            me.zoneCombat();
            if (const who = me.selectTarget(Pick.nearest, PickFilter.player))
                me.attack(who);
            steps.after(Step.shieldOrb, 10.seconds);
            break;
        case Step.kalecWords:
            if (kalec)
            {
                me.sayOther(kalec, -1_580_080); // "You are not alone! The blue dragonflight shall help you ..."
                me.castAs(kalec, 45_670, kalec, triggered: true); // Arcane Bolt
            }
            break;
        case Step.shieldOrb:
            foreach (i, ref one; shieldOrbs[0 .. maxOrbs])
                if (!one || !me.alive(one))
                {
                    one = me.summon(shieldOrb, orbPlaces[i]);
                    break;
                }
            steps.after(Step.shieldOrb, 45.seconds);
            break;
        case Step.line:
            me.zoneCombat(); // (all the plateau his foes: CMaNGOS-tbc's zone combat, none fighting him lost)
            const line = lines()[at++];
            speak(me, line);
            act(me, line.action);
            if (at < lines().length)
                steps.after(Step.line, line.waitMs.msecs);
            break;
        }
    }

    private void speak(ref CreatureContext me, const ref Line line)
    {
        if (!line.text)
            return;
        if (line.who == 0)
            me.say(line.text);
        else if (const speaker = line.who == 1 ? kalec : me.creatureNearby(anveena, 100))
            me.sayOther(speaker, line.text);
    }

    private void act(ref CreatureContext me, KjAction action)
    {
        final switch (action)
        {
        case KjAction.none: break;
        case KjAction.reflection: return reflect(me);
        case KjAction.sweep1: me.castSelf(46_625, triggered: true); break; // Wing Sweep 1
        case KjAction.sweep2: me.castSelf(46_626, triggered: true); break; // Wing Sweep 2
        case KjAction.sweep3: me.castSelf(46_627); break;                  // Wing Sweep 3
        case KjAction.shadowSpike: me.castSelf(46_680); break;             // Shadow Spike
        case KjAction.phaseDarkness, KjAction.phaseArmageddon, KjAction.phaseSacrifice:
            phase.go(this, me, next);
            me.melee(on: true);
            me.equip(35_510); // (his blade)
            if (next != Phase.sacrifice)
            {
                ++maxOrbs;
                steps.after(Step.shieldOrb, 10.seconds);
            }
            break;
        case KjAction.orb: me.signalDungeon(orbActivate, 1); break;
        case KjAction.orbFromKalec:
            if (kalec) // "I have empowered another orb! Use it quickly!", "Another orb is ready! Make haste!"
                me.sayOther(kalec, me.random(2) ? -1_580_092 : -1_580_093);
            me.signalDungeon(orbActivate, 1);
            break;
        case KjAction.sacrifice:
            if (const her = me.creatureNearby(anveena, 100))
            {
                me.removeAura(her, 46_367); // Anveena's Prison
                me.castAs(her, 46_474, me.self, triggered: true); // Sacrifice of Anveena
                me.despawn(her, 3000);
            }
            break;
        case KjAction.allOrbs: me.signalDungeon(orbActivate, 4); break;
        }
    }

    /// Sinister Reflection: four of a player at that player, then his words and Wing Sweep.
    private void reflect(ref CreatureContext me)
    {
        const who = me.selectTarget(Pick.random, PickFilter.player);
        if (!who)
            return;
        Location at;
        me.locationOf(who, at);
        foreach (i; 0 .. 4) // Sinister Reflection (45891)
            if (const one = me.summon(sinisterReflection, Location(at.x + (i & 1 ? 3 : -3), at.y + (i & 2 ? 3 : -3),
                at.z, at.orientation)))
                me.signal(one, me.classOf(who));
        me.castAs(who, 45_785, who, triggered: true); // Sinister Reflection Clone
        me.say(me.random(2) ? -1_580_073 : -1_580_072); // "Who can you trust!", "The enemy is among you!"
        me.castSelf(next == Phase.darkness ? 46_626 : 46_625, triggered: true); // Wing Sweep
        if (next != Phase.darkness)
            me.castSelf(46_707, triggered: true); // Destroy All Drakes
    }

    private void despawnOrbs(ref CreatureContext me)
    {
        foreach (ref one; shieldOrbs)
            if (one)
            {
                me.despawn(one);
                one = EntityRef.init;
            }
    }
}

@creature("npc_shield_orb")
struct ShieldOrb
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
        me.castSelf(45_679, triggered: true); // Shadow Bolt
        me.zoneCombat();
    }
}

/// Darkness of Souls (46605): at its end all are struck (45657), and his words.
@spell("spell_darkness_of_souls")
struct DarknessOfSouls
{
    void on(ref SpellContext s, const ref AuraEnded e)
    {
        if (e.effect != 0 || !e.expired)
            return;
        s.castSpell(e.target, 45_657, e.target, triggered: true); // Darkness of a Thousand Souls
        s.say(e.target, -1_580_074 - cast(int) s.random(3)); // "Chaos!", "Destruction!", "Oblivion!"
    }
}

/// Flame Dart (45737, and its parts 45740, 45741): each struck bursts (45746).
@spell("spell_flame_dart_main")
struct FlameDartMain
{
    void on(ref SpellContext s, const ref SpellCast e)
    {
        s.castSpell(e.caster, 45_740, e.caster, triggered: true);
        s.castSpell(e.caster, 45_741, e.caster, triggered: true);
    }

    void on(ref SpellContext s, const ref EffectHit e) { burst(s, e); }
}

/// ditto
@spell("spell_flame_dart")
struct FlameDart
{
    void on(ref SpellContext s, const ref EffectHit e) { burst(s, e); }
}

private void burst(ref SpellContext s, const ref EffectHit e)
{
    if (e.effect == 1 && e.target.isPlayer)
        s.castSpell(e.target, 45_746, e.target, triggered: true); // Flame Dart Explosion
}

/// Armageddon (45921): each tick, by chance (one in three; one in two at the last), fire falls at a player.
@spell("spell_armageddon")
struct Armageddon
{
    void on(ref SpellContext s, const ref AuraTicked e)
    {
        s.consume();
        if (s.random(s.hasAura(e.target, 46_474) ? 2 : 3)) // (Anveena's sacrifice on him: the last)
            return;
        EntityRef[40] near;
        const count = s.playersNear(e.target, 100, near[]);
        if (count)
            s.summon(25_735, s.location(near[s.random(cast(uint) count)])); // Armageddon Target
    }
}

/// Shadow Spike (46680): each tick at a random player (46589).
@spell("spell_shadow_spike")
struct ShadowSpike
{
    void on(ref SpellContext s, const ref AuraTicked e)
    {
        s.consume();
        EntityRef[40] near;
        const count = s.playersNear(e.target, 100, near[]);
        if (count)
            s.castSpell(e.target, 46_589, near[s.random(cast(uint) count)], triggered: true);
    }
}

/// Power of the Blue Flight (45833, an orb's): the user takes a blue drake.
@spell("spell_power_of_the_blue_flight")
struct PowerOfTheBlueFlight
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.target.isPlayer)
            s.castSpell(e.target, 45_836, e.target, triggered: true); // Summon Blue Drake
    }
}

@creature("npc_power_blue_flight")
struct PowerOfTheBlueFlightDrake
{
    // own timers: its player takes it a moment after it came.
    enum Step : ubyte { possess }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e) { steps.after(Step.possess, 500.msecs); }

    void on(ref CreatureContext me, Step step)
    {
        const player = me.owner;
        if (!player || !player.isPlayer)
            return me.despawn();
        me.castAs(player, 45_838, player, triggered: true); // Possess Drake Immune
        me.castAs(player, 45_839, me.self, triggered: true); // Vengeance of the Blue Flight
    }
}

/// Vengeance of the Blue Flight (45839): at its end the player is itself again, the drake gone.
@spell("spell_vengeance_of_the_blue_flight")
struct VengeanceOfTheBlueFlight
{
    void on(ref SpellContext s, const ref AuraEnded e)
    {
        if (e.effect != 0)
            return;
        s.removeAura(e.caster, 45_838);
        s.despawn(e.target);
    }
}

/// Shield of the Blue (45848): its second ward (47314), and the fire on those in it gone.
@spell("spell_shield_of_the_blue")
struct ShieldOfTheBlue
{
    void on(ref SpellContext s, const ref SpellCast e) { s.castSpell(e.caster, 47_314, e.caster, triggered: true); }

    void on(ref SpellContext s, const ref AuraApplied e)
    {
        foreach (spell; [45_737u, 45_740u, 45_741u, 45_641u])
            s.removeAura(e.target, spell);
    }
}

// The reflections ----------------------------------------------------------------------------------------------------

/// A class's ways (`Classes`: 1 warrior ... 11 druid): two spells, how first and how often.
private struct Kit
{
    uint spell, first, firstMax, every, everyMax;
    KitAim aim;
}

private enum KitAim : ubyte
{
    victim,
    random, // at a random player without it
    heal,   // a heal, at the most hurt friend below half
}

private immutable Kit[2][12] kits = [
    [Kit.init, Kit.init],
    [Kit(17_207, 10_000, 15_000, 10_000, 15_000), Kit.init],                                   // warrior: Whirlwind
    [Kit(38_921, 10_000, 20_000, 10_000, 15_000), // paladin: Holy Shock, Hammer of Justice
        Kit(37_369, 15_000, 25_000, 10_000, 15_000, KitAim.random)],
    [Kit(40_652, 10_000, 10_000, 10_000, 10_000), Kit.init],                                   // hunter: Wing Clip
    [Kit(45_897, 10_000, 15_000, 10_000, 15_000), Kit.init],                                   // rogue: Hemorrhage
    [Kit(47_077, 5000, 10_000, 10_000, 15_000), Kit(47_079, 10_000, 10_000, 10_000, 10_000, KitAim.heal)], // priest
    [Kit.init, Kit.init],
    [Kit(47_071, 10_000, 15_000, 10_000, 15_000), Kit.init],                                   // shaman: Earth Shock
    [Kit(47_074, 2000, 5000, 3000, 6000), Kit.init],                                           // mage: Fireball
    [Kit(47_076, 10_000, 15_000, 10_000, 15_000), // warlock: Shadow Bolt, Curse of Agony
        Kit(46_190, 15_000, 15_000, 10_000, 10_000, KitAim.random)],
    [Kit.init, Kit.init],
    [Kit(47_072, 10_000, 10_000, 10_000, 10_000, KitAim.random), Kit.init],                   // druid: Moonfire
];

@creature("npc_sinister_reflection")
struct SinisterReflection
{
    ubyte klass;
    int[2] due;
    // own timers: it fights seven seconds after it came; its class's two spells, each second looked at.
    enum Step : ubyte { attack, ways }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.defensive);
        steps.after(Step.attack, 7.seconds);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == 0 || e.id >= kits.length)
            return;
        klass = cast(ubyte) e.id;
        foreach (i, kit; kits[klass])
            if (kit.spell)
                due[i] = kit.first + me.random(kit.firstMax - kit.first + 1);
        if (klass == 1 || klass == 2 || klass == 3 || klass == 4 || klass == 7)
            me.castSelf(42_459, triggered: true); // Dual Wield
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.attack:
            me.reactState(Reaction.aggressive);
            me.zoneCombat();
            if (const who = me.selectTarget(Pick.nearest, PickFilter.player))
                me.attack(who);
            steps.after(Step.ways, 1.seconds);
            break;
        case Step.ways:
            foreach (i, kit; kits[klass])
            {
                if (!kit.spell || (due[i] -= 1000) > 0)
                    continue;
                EntityRef target = kit.aim == KitAim.heal ? me.self : kit.aim == KitAim.random
                    ? me.selectTarget(Pick.random, PickFilter.player) : me.victim;
                if (target && (kit.aim != KitAim.random || !me.hasAura(target, kit.spell))
                    && me.castSpell(kit.spell, target) == ActionResult.ok)
                    due[i] = kit.every + me.random(kit.everyMax - kit.every + 1);
                else
                    due[i] = 1000 + me.random(4001);
            }
            steps.after(Step.ways, 1.seconds);
            break;
        }
    }
}

// The end ------------------------------------------------------------------------------------------------------------

/// The end's beats, after Kil'jaeden's death (each the wait before it).
private enum Outro : ubyte
{
    kalecLands, goodbye, riftwalkers, portals, inertPortal, sound1, sound2, arcanePortal, soldiersLeft, leftMove,
    soldiersRight, rightMove, rightKneel, velen, outro1, core, outro2, outro3, callEntropius, outro4, liadrinMoves,
    outro5, outro6, outro7, outro8, blazeToLight, coreMoves, outro9, outro10, outro11, outro12, velenLeaves, stand,
    groupsMove, velenGone, groupsGone,
}
private immutable ushort[Outro.max + 1] outroWaits = [35_000, 15_000, 5500, 500, 10_000, 2000, 1500, 15_000, 5000,
    6000, 5000, 11_000, 1000, 5500, 500, 24_000, 15_000, 13_000, 10_000, 20_000, 5000, 10_000, 15_000, 3000, 4000,
    8000, 5000, 14_000, 20_000, 8000, 4500, 500, 2000, 2000, 3000, 5000];

@creature("npc_kiljaeden_controller")
struct KiljaedenController
{
    ubyte at;
    EntityRef kalec, velenRef, liadrinRef, coreRef, portal;
    EntityRef[2] riftwalkers, dummies;
    EntityRef[10][2] soldiers;
    // own timers: the end's beats.
    enum Step : ubyte { beat }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e) { me.combatMovement(on: false); }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != outroBegins)
            return;
        kalec = me.creatureNearby(kalecKJ, 300);
        at = 0;
        steps.after(Step.beat, outroWaits[0].msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        const beat = cast(Outro) at++;
        play(me, beat);
        if (at <= Outro.max)
            steps.after(Step.beat, outroWaits[at].msecs);
    }

    private EntityRef come(ref CreatureContext me, uint entry, Location where)
    {
        const one = me.summon(entry, where);
        if (one)
            me.castAs(one, 12_980, one, triggered: true); // Simple Teleport
        return one;
    }

    private void play(ref CreatureContext me, Outro beat)
    {
        switch (beat)
        {
        case Outro.kalecLands:
            if (kalec)
                me.castAs(kalec, 46_473, kalec, triggered: true); // Teleport and Transform
            break;
        case Outro.goodbye: say(me, kalec, -1_580_089); break; // "Goodbye Anveena, my love. ..."
        case Outro.riftwalkers:
            riftwalkers[0] = come(me, riftwalker, Location(1690.75f, 645.534f, 28.0226f));
            riftwalkers[1] = come(me, riftwalker, Location(1716.35f, 619.105f, 28.1467f));
            dummies[0] = me.summon(portalDummy, Location(1719.10f, 659.446f, 28.8835f));
            dummies[1] = me.summon(portalDummy, Location(1734.19f, 640.066f, 29.0502f));
            break;
        case Outro.portals:
            foreach (i; 0 .. 2)
                if (riftwalkers[i] && dummies[i])
                    me.castAs(riftwalkers[i], 46_801, dummies[i], triggered: true); // Portal from Shattrath
            break;
        case Outro.inertPortal: portal = me.summon(inertPortal, Location(1725.47f, 650.94f, 30.3141f)); break;
        case Outro.sound1:
            foreach (ref one; dummies)
                if (one)
                    me.despawn(one);
            me.playSound(10_824);
            break;
        case Outro.sound2: me.playSound(9843); break;
        case Outro.arcanePortal:
            me.playSound(10_824);
            if (portal)
                me.castAs(portal, 42_047, portal, triggered: true); // Boss Arcane Portal State
            break;
        case Outro.soldiersLeft, Outro.soldiersRight:
            const side = beat == Outro.soldiersLeft ? 0 : 1;
            if (side == 1)
                kneel(me, 0);
            foreach (i, ref one; soldiers[side])
                one = come(me, soldier, Location(1722.0f - side * 12 + (i % 5) * 1.5f, 645.0f + side * 6 + i / 5 * 2,
                    28.13f));
            break;
        case Outro.leftMove, Outro.rightMove:
            const side = beat == Outro.leftMove ? 0 : 1;
            static immutable Location[2] places = [Location(1718.26f, 608.50726f, 28.050209f, 1.43117f),
                Location(1680.1309f, 649.1477f, 28.050209f, 0.331613f)];
            foreach (i, one; soldiers[side])
                if (one)
                    me.moveCreature(one, Location(places[side].x + (i % 5) * 2 - 4, places[side].y + i / 5 * 2,
                        places[side].z, places[side].orientation), 1);
            break;
        case Outro.rightKneel: kneel(me, 1); break;
        case Outro.velen:
            velenRef = come(me, velen, Location(1717.80f, 645.201f, 28.2202f));
            liadrinRef = come(me, liadrin, Location(1720.02f, 643.233f, 28.1335f));
            break;
        default: return playVelen(me, beat);
        }
    }

    /// The end's beats from Velen's first words.
    private void playVelen(ref CreatureContext me, Outro beat)
    {
        switch (beat)
        {
        case Outro.outro1: say(me, velenRef, -1_580_095); break; // "Mortal heroes - your victory here today ..."
        case Outro.core:
            coreRef = me.summon(entropiusCore, Location(1698.95f, 628.207f, 83.0036f));
            if (coreRef)
                me.castAs(coreRef, 46_819, coreRef, triggered: true); // Entropius Body
            break;
        // "As the Legion's final defeat draws ever-nearer, ..."
        case Outro.outro2: say(me, velenRef, -1_580_096); break;
        case Outro.outro3: say(me, velenRef, -1_580_097); break; // "Just as this day marks an ending, ..."
        case Outro.callEntropius:
            if (velenRef && coreRef)
            {
                me.castAs(velenRef, 46_818, coreRef, triggered: true); // Call Entropius
                me.moveCreature(coreRef, Location(1698.95f, 628.207f, 40.0f), 1);
            }
            break;
        case Outro.outro4: say(me, velenRef, -1_580_098); break; // "The creature Entropius, whom you were forced ..."
        case Outro.liadrinMoves:
            if (liadrinRef)
                me.moveCreature(liadrinRef, Location(1711.7444f, 636.9298f, 27.313908f), 0);
            break;
        case Outro.outro5: say(me, liadrinRef, -1_580_099); break; // "Our arrogance was unpardonable. ..."
        case Outro.outro6: say(me, velenRef, -1_580_100); break;   // "Then fortunate it is, ..."
        case Outro.outro7: say(me, liadrinRef, -1_580_101); break; // "Can it be?"
        case Outro.outro8: say(me, velenRef, -1_580_102); break;   // "Gaze now, mortals - upon the HEART OF M'URU! ..."
        case Outro.blazeToLight:
            if (coreRef)
            {
                me.castAs(coreRef, 46_821, coreRef, triggered: true); // Blaze to Light
                me.removeAura(coreRef, 46_819);
            }
            break;
        case Outro.coreMoves:
            if (coreRef)
                me.moveCreature(coreRef, Location(1698.95f, 628.207f, 30.0f), 2);
            break;
        case Outro.outro9: // "In time, the light and hope held within - will rebirth more than this mere fount ..."
            say(me, velenRef, -1_580_103);
            if (coreRef)
                me.castAs(coreRef, 46_822, coreRef, triggered: true); // Sunwell Ignition!
            break;
        case Outro.outro10: say(me, liadrinRef, -1_580_104); break; // "Blessed ancestors! I feel it... ..."
        case Outro.outro11: // "Salvation, young one. It waits for us all."
            say(me, velenRef, -1_580_105);
            if (liadrinRef)
                me.standStateOf(liadrinRef, StandState.kneel);
            break;
        case Outro.outro12: say(me, velenRef, -1_580_106); break; // "Farewell..."
        case Outro.velenLeaves:
            if (velenRef)
                me.moveCreature(velenRef, Location(1718.651f, 645.6887f, 28.05021f), 1);
            break;
        case Outro.stand:
            foreach (ref one; riftwalkers)
                if (one)
                    me.despawn(one);
            foreach (side; 0 .. 2)
                foreach (one; soldiers[side])
                    if (one)
                        me.standStateOf(one, StandState.stand);
            break;
        case Outro.groupsMove:
            static immutable Location[2] exits = [Location(1723.8624f, 642.50574f, 28.050207f),
                Location(1712.3164f, 654.0204f, 28.050207f)];
            foreach (side; 0 .. 2)
                foreach (one; soldiers[side])
                    if (one)
                        me.moveCreature(one, exits[side], 2);
            break;
        case Outro.velenGone:
            if (velenRef)
            {
                me.castAs(velenRef, 12_980, velenRef, triggered: true);
                me.despawn(velenRef, 1000);
            }
            if (portal)
                me.despawn(portal, 30_000);
            break;
        case Outro.groupsGone:
            foreach (side; 0 .. 2)
                foreach (one; soldiers[side])
                    if (one)
                        me.despawn(one);
            if (liadrinRef)
                me.despawn(liadrinRef);
            break;
        default: assert(0, "a beat before Velen's words: `play`'s");
        }
    }

    private void say(ref CreatureContext me, EntityRef speaker, int text)
    {
        if (speaker)
            me.sayOther(speaker, text);
    }

    private void kneel(ref CreatureContext me, size_t side)
    {
        foreach (one; soldiers[side])
            if (one)
                me.standStateOf(one, StandState.kneel);
    }
}

/// The Core of Entropius: hovering, fighting nobody; come down to its first point, Velen's channel (Call Entropius)
/// ends (CMaNGOS-tbc's `npc_core_of_entropius`; its Blaze to Light and the Sunwell's Ignition are the controller's
/// beats).
@creature("npc_core_of_entropius")
struct CoreOfEntropius
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.flying(on: true);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != 1)
            return;
        if (const prophet = me.creatureNearby(velen, 100))
            me.interrupt(prophet);
    }
}
