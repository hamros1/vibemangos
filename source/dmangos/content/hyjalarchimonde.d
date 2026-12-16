/// Battle for Mount Hyjal (map 534): Archimonde at Nordrassil.
///
/// Facts from CMaNGOS-tbc's `boss_archimonde` (his timers, choices, places and epilogue), 2.4.3's Spell.dbc (each
/// spell below is there unless said) and broadcast_text (each line).
/// - Come to Nordrassil, he drains the World Tree (his words the first time). Pulled, his words; Grip of the Legion,
///   Air Burst at a player but his victim (his words), Fear, Doomfire Strike (his words: a Doomfire after a target
///   wandering eight yards each second); Finger of Death at a player while none is in his reach. Each player dying
///   in the fight charges him with its soul, a colour by its class; every ten seconds a charge of his is spent at the
///   raid (Soul Charge). Ten minutes on, or led out of Nordrassil, Hand of Death (his words) and the fight lost.
/// - At 10% his words; to the tree, Protection of Elune: the Ancient Wisps (four every 2.4 seconds) at him while he
///   strikes at them; forty seconds on he dies.
/// (Done in the script, as 2.4.3 or this engine has it not: his charges counted here (a stack each); the Ancient
/// Wisps summoned here (2.4.3 has not Summon Wisp) on a 70-yard circle; his death (2.4.3 has not Suicide); the
/// Doomfire Target's steps without a collision check.)
module dmangos.content.hyjalarchimonde;

import dmangos.scripting;
import dmangos.content.hyjal : soulCharge;

private enum uint ancientWisp = 17_946, doomfire = 18_095, channelTarget = 22_418;

@creature("boss_archimonde")
struct Archimonde
{
    enum Phase : ubyte { one, epilogue }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "grip", spell: 31_972, aim: Aim.randomPlayer, first: span(5000, 25_000), every: span(5000, 25_000),
          phases: inPhases(Phase.one) },
        { label: "airBurst", spell: 32_014, aim: Aim.randomPlayerNotVictim, first: span(25_000, 40_000),
          every: span(30_000), phases: inPhases(Phase.one) },
        { label: "fear", spell: 31_970, aim: Aim.self, first: span(42_000, 50_000), every: span(42_000, 50_000),
          phases: inPhases(Phase.one) },
        { label: "doomfire", spell: 31_903, aim: Aim.self, first: span(15_000), every: span(10_000, 15_000),
          phases: inPhases(Phase.one) },
        { label: "handOfDeath", spell: 35_354, aim: Aim.self, first: span(600_000), every: span(1000),
          phases: inPhases(Phase.one) },
    ];
    Abilities!abilities casts;
    // own timers: the tree's drain five seconds after he comes; a look each two seconds at his leash, each ten for a
    // player beyond his reach (Finger of Death), a soul charge spent each ten (the first at five); the epilogue's
    // wisps (2.5 seconds, then each 2.4), his blows at them, his death forty seconds on.
    enum Step : ubyte { drain, leash, finger, charge, wisps, strike, death }
    Schedule!Step steps;
    Location start;
    bool introSaid, leashed;
    ubyte[3] charges; // yellow (32045), red (32052), green (32051)
    uint stage;

    private static immutable uint[3] chargeAuras = [32_045, 32_052, 32_051];
    private static immutable uint[3] chargeSpells = [32_054, 32_053, 32_057];

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.deathPrevention(on: true);
        steps.after(Step.drain, 5.seconds);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        phase.go(this, me, Phase.one);
        leashed = false;
        charges[] = 0;
        stage = 0;
        me.combatMovement(on: true);
        me.melee(on: true);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(18_257);
        start = me.location;
        steps.after(Step.leash, 2.seconds);
        steps.after(Step.finger, 10.seconds);
        steps.after(Step.charge, 5.seconds);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        static immutable uint[3] words = [18_264, 18_265, 18_266];
        if (e.victim.isPlayer)
            me.sayText(words[me.random(3)]);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != soulCharge) // a player of the fight died: its soul charges him, a colour by its class
            return;
        const player = EntityRef(cast(ulong) cast(uint) e.value);
        size_t colour;
        switch (me.classOf(player))
        {
        case 5, 2, 9: colour = 1; break; // priest, paladin, warlock: red
        case 8, 4, 1: colour = 0; break; // mage, rogue, warrior: yellow
        default: colour = 2; break; // druid, shaman, hunter: green
        }
        me.castAs(player, chargeAuras[colour], me.self, triggered: true);
        ++charges[colour];
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 32_014) // Air Burst
            me.sayText(me.random(2) ? 18_261 : 17_636);
        else if (e.spell == 31_903) // Doomfire Strike
            me.sayText(me.random(2) ? 18_263 : 18_262);
        else if (e.spell == 39_314) // (Finger of Death's cool-up): Finger of Death if still none is in his reach
        {
            if (!nearestInReach(me))
                if (const prey = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(31_984, prey);
        }
        else if (e.spell == 35_354) // Hand of Death: the fight lost
        {
            if (!leashed)
                me.sayText(14_990);
            me.evade();
        }
        foreach (i, spell; chargeSpells) // a charge spent
            if (e.spell == spell && charges[i] && --charges[i] == 0)
                me.removeAura(me.self, chargeAuras[i]);
    }

    private bool nearestInReach(ref CreatureContext me)
    {
        const nearest = me.selectTarget(Pick.nearest, PickFilter.player);
        return !nearest || me.inMeleeReach(nearest);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (phase != Phase.one || !e.crossed(10))
            return;
        // The epilogue: his words, to the tree, Protection of Elune.
        phase.go(this, me, Phase.epilogue);
        me.sayText(14_991);
        me.playSound(10_843);
        me.interrupt();
        me.melee(on: false);
        me.combatMovement(on: false);
        me.moveNow(Location(5595.692, -3464.627, 1576.467), 0, run: true);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != 0 || phase != Phase.epilogue || stage)
            return;
        me.castSelf(38_528, triggered: true); // Protection of Elune
        stage = 1;
        me.playSound(11_731, music: true);
        me.faceAngle(4.768496);
        steps.after(Step.wisps, 2500.msecs);
        steps.after(Step.strike, 0.msecs);
        steps.after(Step.death, 40.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.drain: // the World Tree drained; his words the first time
            me.removeAura(me.self, 32_045);
            me.removeAura(me.self, 32_052);
            me.removeAura(me.self, 32_051);
            if (const tree = me.creatureNearby(channelTarget, 200))
                if (me.castSpell(39_140, tree, triggered: true) == ActionResult.ok && !introSaid)
                {
                    introSaid = true;
                    me.sayText(20_432);
                }
            break;
        case Step.leash: return leash(me);
        case Step.finger:
            if (phase == Phase.one && !nearestInReach(me))
                me.castSelf(39_314);
            steps.after(Step.finger, 10.seconds);
            break;
        case Step.charge:
            foreach (i, n; charges)
                if (n)
                {
                    me.castSelf(chargeSpells[i]);
                    break;
                }
            steps.after(Step.charge, 10.seconds);
            break;
        case Step.wisps: // four Ancient Wisps on a 70-yard circle, at him (2.4.3 has not Summon Wisp)
            import std.math : cos, sin, PI;

            const at = me.location;
            foreach (k; 0 .. 4)
            {
                const a = me.random(360) * PI / 180;
                me.summon(ancientWisp, Location(at.x + 70 * cos(a), at.y + 70 * sin(a), at.z), 0, me.self);
            }
            steps.after(Step.wisps, 2400.msecs);
            break;
        case Step.strike: // Finger of Death at the wisps
            me.castSelf(stage++ == 1 || me.random(3) == 0 ? 39_369 : 32_111);
            steps.after(Step.strike, 1500.msecs);
            break;
        case Step.death: // (2.4.3 has not Suicide)
            steps.clear();
            me.castSelf(32_124, triggered: true); // Denouement Wisp
            me.deathPrevention(on: false);
            me.die();
            break;
        }
    }

    /// Led out of Nordrassil: Hand of Death now (his words).
    private void leash(ref CreatureContext me)
    {
        if (phase != Phase.one)
            return;
        const at = me.location;
        const away = (at.x - start.x) * (at.x - start.x) + (at.y - start.y) * (at.y - start.y) >= 155f * 155f;
        const boxed = start.x > 5381.371 && start.x < 5534.752 && start.y > -3587.244 && start.y < -3507.099;
        if (away || boxed)
        {
            leashed = true;
            casts.reset!"handOfDeath"(0);
            me.sayText(18_266);
            return;
        }
        steps.after(Step.leash, 2.seconds);
    }
}

/// A Doomfire's target: eight yards on each second, turned by a quarter at random; its Doomfire after it.
@creature("npc_doomfire_targeting")
struct DoomfireTargeting
{
    // own timers: its first step 1.5 seconds on, then each second.
    enum Step : ubyte { wander }
    Schedule!Step steps;
    EntityRef fire;
    float facing = 0;
    bool started;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
        facing = me.location.orientation;
        steps.after(Step.wander, 1500.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        import std.math : cos, sin;

        if (!started) // its Doomfire (Doomfire Strike's other summon): burning, after it
        {
            started = true;
            fire = me.creatureNearby(doomfire, 10);
            if (fire)
            {
                me.castAs(fire, 32_074, fire, triggered: true); // Doomfire Spawn
                me.castAs(fire, 31_945, fire, triggered: true); // Doomfire
            }
        }
        facing += (cast(int) me.random(3) - 1) * 0.785402f;
        const at = me.location;
        const next = Location(at.x + 8 * cos(facing), at.y + 8 * sin(facing), at.z, facing);
        me.moveNow(next, 1, run: true);
        if (fire && me.alive(fire))
            me.moveCreature(fire, next, 1, run: true);
        steps.after(Step.wander, 1.seconds);
    }
}
