/// Sunwell Plateau (map 580): Felmyst, and the Eredar Twins.
///
/// Facts from CMaNGOS-tbc's `boss_felmyst` and `boss_eredar_twins` (their timers and choices, with its spell code for
/// the fog, Encapsulate and the twins' Dark Flame), 2.4.3's Spell.dbc (each spell below is there but Summon Shadow
/// Images, whose images the script summons) and broadcast_text (each line, by its `script_texts` row).
/// - Felmyst rises from Madrigosa's body (her words) and circles the courtyard; pulled, she lands before her foe:
///   Noxious Fumes, Cleave, Corrosion (her words), Gas Nova, Encapsulate at a random player; each minute she takes
///   off (her words): two Demonic Vapors at random players, chasing them, trailing shadow and the Unyielding Dead; then
///   three breaths across the courtyard (her deep breath), each leaving a Fog of Corruption spreading along its line,
///   the fog turning a player within to her side (whom her Soul Sever kills as she lands); then down again; Berserk at
///   ten minutes; a wipe, she again half a minute on, circling.
/// - The twins: Lady Sacrolash (Confounding Blow, Shadow Blades, Shadow Nova at a player not her victim, Shadow Images
///   at random players: Dark Strike or Shadowfury) and Grand Warlock Alythess at range (Blaze, Pyrogenics, Flame
///   Sear, Conflagration at a player not her victim); their shadow and fire marking those struck (Dark Touched,
///   Flame Touched), both together their Dark Flame; one dead, the other takes her power (Empower: her sister's
///   spell in place of her own) with her words; Enrage at six minutes; their words as a player enters their hall.
/// (Not done: the fog charm's own healing and speed (45726 is cast: its parts are the spell's), the first twin's lack
/// of
/// loot, Felmyst's landing at her foe's side (at the courtyard's middle). Done in the script, as this engine has it
/// not: the Demonic Vapors (beside a random player: the forced cast of 45391), the fog's spread from trigger to
/// trigger,
/// its charm from Felmyst, Encapsulate's stun, the Dark Flame marks
/// (their proc auras' work: by the spells that land), the Shadow Images.)
module dmangos.content.sunwellfelmyst;

import core.time : Duration;
import dmangos.scripting;
import dmangos.content.sunwell;
import dmangos.content.sunwellkalecgos : killed;

// Felmyst ------------------------------------------------------------------------------------------------------------

/// Her flight's places: the flight triggers on each side (left, the north; right, the south), and the three world
/// triggers on each, whence her breaths go across.
private immutable Location[2] flightTriggers = [Location(1468.38f, 730.267f, 60.083f, 4.675057f),
    Location(1458.17f, 501.295f, 60.083f, 1.58825f)];
private immutable Location[3][2] breathPlaces = [
    [Location(1494.76f, 705.00f, 50.08f), Location(1469.94f, 704.24f, 50.08f), Location(1446.54f, 702.57f, 50.08f)],
    [Location(1492.82f, 515.67f, 50.08f), Location(1467.22f, 516.32f, 50.08f), Location(1441.64f, 520.52f, 50.08f)]];
private immutable Location[2] landPlaces = [Location(1476.77f, 665.094f, 20.6423f),
    Location(1469.93f, 557.009f, 22.6317f)];

@creature("boss_felmyst")
struct Felmyst
{
    enum Phase : ubyte { ground, air }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "berserk", spell: 26_662, aim: Aim.self, first: span(600_000), say: 25_642 },
        { label: "encapsulate", spell: 45_661, aim: Aim.randomPlayer, first: span(20_000, 30_000),
          every: span(30_000, 45_000), phases: inPhases(Phase.ground) },
        { label: "corrosion", spell: 45_866, aim: Aim.victim, first: span(13_000, 16_000), every: span(32_000, 40_000),
          say: 25_638, phases: inPhases(Phase.ground) },
        { label: "cleave", spell: 19_983, aim: Aim.victim, first: span(5000, 14_000), every: span(15_000, 29_000),
          phases: inPhases(Phase.ground) },
        { label: "gasNova", spell: 45_855, aim: Aim.self, first: span(18_000, 20_000), every: span(22_000, 27_000),
          phases: inPhases(Phase.ground) },
    ];
    Abilities!abilities casts;
    ubyte stage;      // her appearance's
    ubyte vapors, breaths, side, lane;
    bool landed;
    // own timers: her appearance; landing at her foe; each minute her takeoff; the air phase's steps (rise, vapors,
    // the breath's waits); her landing's.
    enum Step : ubyte { appear, landing, takeoff, rise, vapor, prebreath, breath, standUp }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        const lost = me.askDungeon(SunwellQuestion.fight + SunwellEncounter.felmyst) == EncounterState.failed;
        prepare(me);
        if (lost)
        {
            me.flying(on: true);
            me.walkPath(0, run: true);
            return;
        }
        me.standState(StandState.sleep);
        me.unitFlags(UnitFlag.immuneToPlayer);
        stage = 0;
        steps.after(Step.appear, 5.seconds);
    }

    private void prepare(ref CreatureContext me)
    {
        me.castSelf(45_068, triggered: true); // Felblaze Visual
        me.combatMovement(on: false);
        me.melee(on: false);
        me.deathPrevention(on: false);
        me.reactState(Reaction.defensive);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        landed = false;
        steps.cancel(Step.takeoff);
        steps.cancel(Step.landing);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        phase.go(this, me, Phase.ground);
        me.castSelf(45_918, triggered: true); // Soul Sever
        me.moveNow(Location(1483.703f, 623.2387f, 28.17801f), 8, run: true);
    }

    void on(ref CreatureContext me, const ref KilledUnit e) { killed(me, e, 25_640, 25_641); }
    void on(ref CreatureContext me, const ref Died e)
    {
        me.say(-1_580_042); // "Kil'jaeden will... prevail!"
        dropFog(me);
        endVapors(me);
        steps.clear();
    }

    void on(ref CreatureContext me, const ref Evaded e)
    {
        dropFog(me);
        endVapors(me);
        steps.clear();
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        switch (e.point)
        {
        case 1: // at her circling's start
            me.unitFlags(UnitFlag.immuneToPlayer, set: false);
            me.walkPath(0, run: true);
            break;
        case 8: // down before the raid
            me.emote(130); // land
            me.flying(on: false);
            steps.after(Step.landing, 3.seconds);
            break;
        case 4: // risen
            steps.after(Step.vapor, 5.seconds);
            break;
        case 5: // at her side
            steps.after(Step.prebreath, 5.seconds);
            break;
        case 6: // at her lane's head
            if (breaths == 3)
                return me.moveNow(landPlaces[side], 3, run: true);
            ++breaths;
            me.say(-1_580_107); // "%s takes a deep breath."
            steps.after(Step.breath, 4.seconds);
            break;
        case 7: // across
            me.removeAura(me.self, 45_495);
            side ^= 1;
            me.moveNow(flightTriggers[side], 5, run: true);
            break;
        case 3: // landed
            phase.go(this, me, Phase.ground);
            me.deathPrevention(on: false);
            me.emote(130);
            me.flying(on: false);
            steps.after(Step.standUp, 2500.msecs);
            break;
        default:
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.appear: return appear(me);
        case Step.landing:
            me.combatMovement(on: true);
            me.melee(on: true);
            me.castSelf(47_002, triggered: true); // Noxious Fumes
            if (const who = me.selectTarget(Pick.nearest, PickFilter.player))
                me.attack(who);
            steps.after(Step.takeoff, 60.seconds);
            break;
        case Step.takeoff:
            if (me.casting)
                return cast(void) steps.after(Step.takeoff, 1.seconds);
            phase.go(this, me, Phase.air);
            me.emote(254); // liftoff
            me.combatMovement(on: false);
            me.melee(on: false);
            me.flying(on: true);
            me.say(-1_580_040); // "I am stronger than ever before!"
            me.deathPrevention(on: true);
            vapors = breaths = 0;
            steps.after(Step.rise, 5.seconds);
            break;
        case Step.rise:
            Location at;
            me.locationOf(me.self, at);
            me.moveNow(Location(at.x, at.y, at.z + 20), 4, run: true);
            break;
        case Step.vapor:
            // Summon Demonic Vapor (45391: a random player made to summon it beside itself, 45392).
            if (const who = me.selectTarget(Pick.random, PickFilter.player))
            {
                Location at;
                me.locationOf(who, at);
                me.summon(demonicVapor, Location(at.x + 2, at.y, at.z, at.orientation), 10_000);
            }
            if (++vapors < 2)
                return cast(void) steps.after(Step.vapor, 11.seconds);
            side = cast(ubyte) me.random(2);
            me.moveNow(flightTriggers[side], 5, run: true);
            break;
        case Step.prebreath:
            lane = cast(ubyte) me.random(3);
            me.moveNow(breathPlaces[side][lane], 6, run: true);
            break;
        case Step.breath:
            static immutable uint[3] strafes = [45_586, 45_622, 45_623]; // Trigger Top, Middle, Bottom Strafe
            dropFog(me);
            me.castSelf(45_495, triggered: true); // Speed Burst
            me.castSelf(strafes[lane], triggered: true);
            me.moveNow(breathPlaces[side ^ 1][lane], 7, run: true);
            break;
        case Step.standUp:
            me.combatMovement(on: true);
            me.melee(on: true);
            if (const who = me.victim)
                me.attack(who);
            steps.after(Step.takeoff, 60.seconds);
            break;
        }
    }

    private void appear(ref CreatureContext me)
    {
        final switch (stage++)
        {
        case 0:
            me.standState(StandState.stand);
            steps.after(Step.appear, 2500.msecs);
            break;
        case 1:
            me.emote(254); // liftoff
            me.say(-1_580_036); // "Glory to Kil'jaeden! Death to all who oppose!"
            steps.after(Step.appear, 1.seconds);
            break;
        case 2:
            me.flying(on: true);
            steps.after(Step.appear, 7500.msecs);
            break;
        case 3:
            me.moveTo(Location(1489.438f, 651.615f, 44.65125f), 1, run: true);
            break;
        }
    }

    /// Her vapors go with her.
    private static void endVapors(ref CreatureContext me)
    {
        EntityRef[4] near;
        foreach (one; near[0 .. me.creaturesNearby(demonicVapor, 250, near[])])
            me.despawn(one);
    }

    /// The fog goes from the courtyard's triggers.
    private static void dropFog(ref CreatureContext me)
    {
        EntityRef[64] near;
        foreach (one; near[0 .. me.creaturesNearby(largeTrigger, 200, near[])])
            me.removeAura(one, 45_582); // Fog of Corruption
    }
}

@creature("npc_demonic_vapor")
struct DemonicVapor
{
    EntityRef prey; // the player it came beside
    // own timers: it chases a second and a half after it came.
    enum Step : ubyte { chase }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
        me.melee(on: false);
        me.deathPrevention(on: true);
        me.castSelf(45_411, triggered: true); // Demonic Vapor (its trail, its shadow about)
        me.castSelf(45_388, triggered: true); // Demonic Vapor Beam (to Felmyst)
        prey = me.playerNearby(5);
        steps.after(Step.chase, 1500.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        me.reactState(Reaction.aggressive);
        me.zoneCombat();
        me.combatMovement(on: true);
        auto who = prey;
        if (!who || !me.alive(who))
            who = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
        if (who)
        {
            me.addThreat(who, 1_000_000);
            me.attack(who);
        }
    }
}

/// The strafes and the fog's spread (45585, 45586, 45622, 45623, 45633, 45635): on the courtyard's triggers along its
/// line, the nearest not yet fogged (45585, three at most); each, its moment over, fogged and passing it on its row.
@spell("spell_trigger_strafe")
struct TriggerStrafe
{
    void on(ref SpellContext s, const ref TargetChecked e)
    {
        if (e.target == e.caster || s.hasAura(e.target, 45_582))
            return s.exclude();
        if (s.spellId == 45_585)
            s.keepAtMost(3);
    }

    void on(ref SpellContext s, const ref AuraEnded e)
    {
        if (e.effect != 0 || !s.creatureNearby(e.target, felmyst, 300))
            return;
        s.castSpell(e.target, 45_582, e.target, triggered: true); // Fog of Corruption
        const next = s.spellId == 45_622 || s.spellId == 45_633 ? 45_633
            : s.spellId == 45_623 || s.spellId == 45_635 ? 45_635 : 45_585;
        s.castSpell(e.target, next, e.target, triggered: true);
    }
}

/// Fog of Corruption's touch (45714, cast at Felmyst by a player in the fog): she takes that player.
@spell("spell_fog_of_corruption")
struct FogOfCorruption
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.caster.isPlayer && e.target.entry == felmyst)
            s.castSpell(e.target, 45_717, e.caster, triggered: true); // Fog of Corruption (her charm)
    }
}

/// Her charm (45717): its weakening (45726) while it holds.
@spell("spell_fog_of_corruption_charm")
struct FogCharm
{
    void on(ref SpellContext s, const ref AuraApplied e)
    {
        if (e.effect == 0)
            s.castSpell(e.target, 45_726, e.target, triggered: true);
    }

    void on(ref SpellContext s, const ref AuraEnded e)
    {
        if (e.effect == 0)
            s.removeAura(e.target, 45_726);
    }
}

/// Soul Sever (45918): those her fog holds die.
@spell("spell_soul_sever")
struct SoulSever
{
    void on(ref SpellContext s, const ref TargetChecked e)
    {
        if (!s.hasAura(e.target, 45_717))
            s.exclude();
    }

    void on(ref SpellContext s, const ref EffectHit e)
    {
        s.castSpell(e.target, 45_917, e.target, triggered: true); // Soul Sever (its death)
    }
}

/// Encapsulate (45661): its target held up, striking those about (45665) while it lasts.
@spell("spell_encapsulate")
struct Encapsulate
{
    void on(ref SpellContext s, const ref AuraApplied e)
    {
        if (e.effect == 1)
            s.castSpell(e.target, 45_665, e.target, triggered: true);
    }

    void on(ref SpellContext s, const ref AuraEnded e)
    {
        if (e.effect == 1)
            s.removeAura(e.target, 45_665);
    }
}

// The Eredar Twins ---------------------------------------------------------------------------------------------------

/// A spell of the twins landed on `target`: its mark (Dark Touched for shadow, Flame Touched for fire), or with the
/// other's mark both gone into Dark Flame.
private void touch(ref SpellContext s, EntityRef target, bool shadow)
{
    if (!target.isPlayer || s.hasAura(target, 45_345)) // Dark Flame
        return;
    const other = shadow ? 45_348 : 45_347; // Flame Touched, Dark Touched
    if (s.hasAura(target, other))
    {
        s.removeAura(target, other);
        s.castSpell(target, 45_345, target, triggered: true);
    }
    else
        s.castSpell(target, shadow ? 45_347 : 45_348, target, triggered: true);
}

/// The twins' shadow (Confounding Blow, Shadow Blades, Shadow Nova, the images' Shadowfury and Dark Strike).
@spell("spell_dark_flame_shadow_aura") @spellIds(45_256, 45_248, 45_329, 45_270, 45_271)
struct DarkFlameShadow
{
    void on(ref SpellContext s, const ref SpellLanded e)
    {
        if (!e.missed && s.spellId != 45_343)
            touch(s, e.target, shadow: true);
    }
}

/// The twins' fire (Conflagration and its burst, Blaze's fire).
@spell("spell_dark_flame_fire_aura") @spellIds(45_342, 46_768, 45_246)
struct DarkFlameFire
{
    void on(ref SpellContext s, const ref SpellLanded e)
    {
        if (!e.missed && s.spellId != 47_300)
            touch(s, e.target, shadow: false);
    }
}

/// Blaze (45235): its fire where it strikes (45236), and its mark.
@spell("spell_blaze_twins")
struct BlazeTwins
{
    void on(ref SpellContext s, const ref SpellLanded e)
    {
        if (e.missed)
            return;
        s.castSpell(e.target, 45_236, e.target, triggered: true); // Blaze (its trap)
        touch(s, e.target, shadow: false);
    }
}

/// Flame Sear (46771): five at random, never the one she fights; marked.
@spell("spell_flame_sear") @spellIds(46_771)
struct FlameSear
{
    void on(ref SpellContext s, const ref TargetChecked e)
    {
        if (e.target == s.victimOf(e.caster))
            s.exclude();
        s.keepAtMost(5);
    }

    void on(ref SpellContext s, const ref SpellLanded e)
    {
        if (!e.missed)
            touch(s, e.target, shadow: false);
    }
}

/// A twin's pick for her nova: a player of her sister's foes (her own, her sister gone) not her own victim, the
/// second to seventh most hated (`first` the least skipped), or any player.
private EntityRef novaTarget(ref CreatureContext me, uint first)
{
    const skip = first + me.random(7 - first);
    if (const who = me.selectTarget(Pick.topThreat, PickFilter.player | PickFilter.notVictim, skip))
        return who;
    return me.selectTarget(Pick.random, PickFilter.player);
}

/// A twin brought to nothing: she dies (her sister, if alive, takes her power).
private void twinFalls(ref CreatureContext me, const ref Damaged e, bool empowered, uint sister)
{
    if (empowered || !broughtDown(me, e))
        return;
    if (const other = me.creatureNearby(sister, 200))
        me.signal(other, sisterDied);
    me.deathPrevention(on: false);
    me.die();
}

/// Her sister died: she takes her power, with her words.
private void empower(ref CreatureContext me, ref bool empowered, int line)
{
    if (empowered)
        return;
    empowered = true;
    me.say(line);
    me.interrupt();
    me.castSelf(45_366, triggered: true); // Empower
    me.deathPrevention(on: false);
}

@creature("boss_alythess")
struct Alythess
{
    static immutable Ability[] abilities = [
        { label: "enrage", spell: 46_587, aim: Aim.self, first: span(360_000), every: span(360_000), say: 25_517 },
        { label: "pyrogenics", spell: 45_230, aim: Aim.self, first: span(20_000, 27_000), every: span(20_000, 27_000) },
        { label: "blaze", spell: 45_235, aim: Aim.victim, first: span(1000), every: span(3000) },
        { label: "flameSear", spell: 46_771, aim: Aim.self, first: span(10_000), every: span(11_000, 15_000) },
    ];
    Abilities!abilities casts;
    bool empowered;
    static immutable Beat[] intro = [
        { at: 0, say: -1_580_044, by: sacrolash }, // "Misery...confusion...mistrust. These are the hallmarks."
        { at: 1000, say: -1_580_045 },              // "Depravity...hatred...chaos. These are the pillars."
    ];
    Sequence!(intro, "intro") scene;
    // own timers: Conflagration (Shadow Nova, empowered).
    enum Step : ubyte { conflagration }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e) { const Reset r; on(me, r); }

    void on(ref CreatureContext me, const ref Reset e)
    {
        me.deathPrevention(on: true);
        me.melee(on: false);
        me.rangedMode(on: true, 30);
        if (!me.hasAura(me.self, 45_457)) // Fireform
            me.castSelf(45_457, triggered: true);
        empowered = false;
        steps.clear();
    }

    void on(ref CreatureContext me, const ref EnteredCombat e) { steps.after(Step.conflagration, 15.seconds); }
    void on(ref CreatureContext me, const ref KilledUnit e) { killed(me, e, 25_514, 25_515); }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == twinsIntro)
            return scene.start();
        if (e.id == sisterDied)
            empower(me, empowered, -1_580_059); // "Sacrolash!"
    }

    void on(ref CreatureContext me, const ref Damaged e) { twinFalls(me, e, empowered, sacrolash); }
    void on(ref CreatureContext me, const ref Died e) { me.say(-1_580_062); } // "Der'ek... manul."

    void on(ref CreatureContext me, Step step)
    {
        const target = novaTarget(me, 1);
        if (!target || me.casting || me.castSpell(empowered ? 45_329 : 45_342, target) != ActionResult.ok)
            return cast(void) steps.after(Step.conflagration, 1.seconds); // (again once she may)
        // "... directs Shadow Nova at $n.", "... Conflagration ..."
        me.say(empowered ? -1_580_117 : -1_580_118, target);
        if (!empowered)
            me.say(-1_580_058); // "Fire to the aid of shadow!"
        steps.after(Step.conflagration, 35.seconds);
    }
}

@creature("boss_sacrolash")
struct Sacrolash
{
    static immutable Ability[] abilities = [
        { label: "enrage", spell: 46_587, aim: Aim.self, first: span(360_000), every: span(360_000), say: 25_521 },
        { label: "confoundingBlow", spell: 45_256, aim: Aim.victim, first: span(25_000, 27_000),
          every: span(25_000, 27_000) },
        { label: "shadowBlades", spell: 45_248, aim: Aim.self, first: span(10_000, 11_000),
            every: span(10_000, 11_000) },
    ];
    Abilities!abilities casts;
    bool empowered;
    // own timers: Shadow Nova (Conflagration, empowered); her Shadow Images; a look at her hall each second.
    enum Step : ubyte { nova, images, leash }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e) { const Reset r; on(me, r); }

    void on(ref CreatureContext me, const ref Reset e)
    {
        me.deathPrevention(on: true);
        foreach (aura; [42_459u, 45_455u]) // Dual Wield, Shadowform
            if (!me.hasAura(me.self, aura))
                me.castSelf(aura, triggered: true);
        empowered = false;
        steps.clear();
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.nova, 35.seconds);
        steps.after(Step.images, 10.seconds);
        steps.after(Step.leash, 1.seconds);
    }

    void on(ref CreatureContext me, const ref KilledUnit e) { killed(me, e, 25_519, 25_520); }
    void on(ref CreatureContext me, const ref Damaged e) { twinFalls(me, e, empowered, alythess); }
    void on(ref CreatureContext me, const ref Died e) { me.say(-1_580_056); } // "I... fade."

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == sisterDied)
            empower(me, empowered, -1_580_053); // "Alythess! Your fire burns within me!"
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.nova:
            const target = novaTarget(me, 0);
            if (!target || me.casting || me.castSpell(empowered ? 45_342 : 45_329, target) != ActionResult.ok)
                return cast(void) steps.after(Step.nova, 1.seconds); // (again once she may)
            me.say(empowered ? -1_580_118 : -1_580_117, target);
            if (!empowered)
                me.say(-1_580_052); // "Shadow to the aid of fire!"
            steps.after(Step.nova, 35.seconds);
            break;
        case Step.images: // Summon Shadow Images (45258, not in 2.4.3's Spell.dbc): three, at random players
            foreach (i; 0 .. 3)
                if (const who = me.selectTarget(Pick.random, PickFilter.player))
                {
                    Location at;
                    if (me.locationOf(who, at))
                        me.summon(shadowImage, Location(at.x + 3, at.y, at.z), 15_000);
                }
            steps.after(Step.images, (10_000 + me.random(10_001)).msecs);
            break;
        case Step.leash:
            Location at;
            if (me.locationOf(me.self, at) && ((at.x < 1800 && at.y < 580) || (at.x > 1832 && at.y > 670)))
                return me.evade();
            steps.after(Step.leash, 1.seconds);
            break;
        }
    }
}

@creature("npc_shadow_image")
struct ShadowImage
{
    bool fury; // Shadowfury, else Dark Strike
    ubyte strikes;
    // own timers: its strike each second (its fury when close); its end three seconds after its last.
    enum Step : ubyte { strike, end }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        fury = me.random(6) == 0;
        me.castSelf(45_263, triggered: true); // Shadow Image Visual
        me.zoneCombat();
        if (const who = me.selectTarget(Pick.random, PickFilter.player))
        {
            me.resetThreat();
            me.addThreat(who, 1_000_000);
            me.attack(who);
        }
        steps.after(Step.strike, 500.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.end)
            return me.die();
        const victim = me.victim;
        if (fury)
        {
            if (victim && me.distanceTo(victim) <= 5 && me.castSelf(45_270) == ActionResult.ok) // Shadowfury
                return cast(void) steps.after(Step.end, 3.seconds);
        }
        else if (victim && me.castSpell(45_271, victim) == ActionResult.ok) // Dark Strike
        {
            if (me.random(10) == 0)
                if (const other = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
                    me.castSpell(45_273, other, triggered: true); // Shadowstep
            if (++strikes == 2)
                return cast(void) steps.after(Step.end, 3.seconds);
        }
        steps.after(Step.strike, fury ? 500.msecs : 1.seconds);
    }
}
