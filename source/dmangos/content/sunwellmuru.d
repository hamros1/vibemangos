/// Sunwell Plateau (map 580): M'uru and Entropius.
///
/// Facts from CMaNGOS-tbc's `boss_muru` (its timers and choices, with its spell code for the portals, Darkness and
/// Entropius's Negative Energy), 2.4.3's Spell.dbc (each spell below is there) and its world DB (the summons' places).
/// - M'uru comes once the twins died (until then not to be touched); pulled: Negative Energy about him each second,
///   a portal opened every half minute at one of the ten about him (a Void Sentinel through it five seconds on),
///   Darkness every 45 seconds and two seconds after it eight Dark Fiends about him; at 15 seconds and each minute
///   after, Shadowsword Berserkers and Fury Mages from both sides at the raid.
/// - Brought to nothing, all the portals open on him, and six seconds on he becomes Entropius (Negative Energy on
///   one more each 13 seconds, Black Hole: a Singularity at a player, pulling those near; Darkness: a void zone at a
///   player and a Dark Fiend from it).
/// - Dark Fiends chase a player and burst at its side; Singularities chase one for a while, one at a time.
/// (The portals' light on him at the end and the Void Sentinels' Shadow Pulse are their spells' scripts, tbcspellsc.d.
/// Not done: M'uru unseen before his time (he is there, not to be touched); the berserkers' and mages' paths to his
/// platform (none in the world DB: they run at the raid); a Dark Fiend's end by dispel. Done in the script, as this
/// engine has it
/// not: one portal at a time, its Void Sentinel; Darkness and its fiends; Negative Energy's growing count.)
module dmangos.content.sunwellmuru;

import core.time : Duration;
import dmangos.scripting;
import dmangos.content.sunwell;

/// Darkness's warning (45999): his script brings the Darkness after it.
immutable SpellRule[] spellRules = [SpellRule(45_999, pulsesOnCreature: false)];

/// The berserkers' (46037, 46040) and the mages' (46038, 46039) places, at both sides (their spells' places).
private immutable Location[6] elfPlaces = [Location(1726.47f, 709.432f, 71.2737f, 5.58505f),
    Location(1726.47f, 709.432f, 71.2737f, 5.58505f), Location(1908.77f, 550.668f, 71.3737f, 5.58505f),
    Location(1908.77f, 550.668f, 71.3737f, 5.58505f), Location(1725.76f, 709.81f, 71.2737f, 5.58505f),
    Location(1907.09f, 547.703f, 71.3737f, 5.58505f)];

@creature("boss_muru")
struct Muru
{
    bool shown, ending;
    // own timers: his first humanoids at 15 seconds, each minute after; Darkness each 45 seconds (its warning, three
    // seconds on the darkness, two after it the fiends: Darkness Periodic's chain); his change six seconds after he
    // is brought down, and his going a second after Entropius.
    enum Step : ubyte { humanoids, darknessWarning, darkness, fiends, entropius, gone }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        shown = me.askDungeon(SunwellQuestion.fight + SunwellEncounter.twins) == EncounterState.done;
        prepare(me);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        ending = false;
        steps.clear();
        prepare(me);
    }

    private void prepare(ref CreatureContext me)
    {
        me.combatMovement(on: false);
        me.melee(on: false);
        me.deathPrevention(on: true);
        me.unitFlags(UnitFlag.uninteractible, set: false);
        if (shown)
        {
            me.unitFlags(UnitFlag.notAttackable | UnitFlag.immuneToPlayer, set: false);
            me.reactState(Reaction.aggressive);
        }
        else
        {
            me.unitFlags(UnitFlag.notAttackable | UnitFlag.immuneToPlayer);
            me.reactState(Reaction.passive);
        }
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == muruComes && !shown)
        {
            shown = true;
            prepare(me);
        }
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.castSelf(45_994, triggered: true); // Open Portal Periodic
        me.castSelf(46_009, triggered: true); // Negative Energy Periodic
        me.holdFacing(on: true);
        steps.after(Step.humanoids, 15.seconds);
        steps.after(Step.darknessWarning, 45.seconds);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (ending || !broughtDown(me, e))
            return;
        ending = true;
        me.castSelf(46_177, triggered: true); // Open All Portals
        foreach (aura; [46_009u, 45_994u, 45_999u])
            me.removeAura(me.self, aura);
        foreach (s; [Step.humanoids, Step.darknessWarning, Step.darkness, Step.fiends])
            steps.cancel(s);
        me.unitFlags(UnitFlag.uninteractible);
        steps.after(Step.entropius, 6.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.humanoids: // Summon Blood Elves (46050, then each minute 46041)
            foreach (i, at; elfPlaces)
            {
                const who = me.selectTarget(Pick.random, PickFilter.player);
                me.summon(i < 4 ? 25_798 : 25_799, at, 0, who); // Shadowsword Berserker, Fury Mage
            }
            steps.after(Step.humanoids, 60.seconds);
            break;
        case Step.darknessWarning:
            me.castSelf(45_999, triggered: true); // Darkness Pre-effect
            steps.after(Step.darkness, 3.seconds);
            steps.after(Step.darknessWarning, 45.seconds);
            break;
        case Step.darkness:
            me.castSelf(45_996, triggered: true); // Darkness
            steps.after(Step.fiends, 2.seconds);
            break;
        case Step.fiends: // Summon Dark Fiend (46000-46007): eight about him
            foreach (i; 0 .. 8)
                me.castSelf(46_000 + i, triggered: true);
            break;
        case Step.entropius:
            me.castSelf(46_217, triggered: true); // Summon Entropius
            steps.after(Step.gone, 1.seconds);
            break;
        case Step.gone:
            me.deathPrevention(on: false);
            me.despawn();
            break;
        }
    }
}

/// Open Portal (45976): one of the portals about M'uru, at random.
@spell("spell_open_portal_muru") @spellIds(45_976)
struct OpenPortalMuru
{
    void on(ref SpellContext s, const ref TargetChecked e)
    {
        if (e.target.entry != portalTarget)
            return s.exclude();
        s.keepAtMost(1);
    }
}

/// Open All Portals (46177): each portal's light on M'uru.
@spell("spell_open_all_portals") @spellIds(46_177)
struct OpenAllPortals
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.target.entry == portalTarget)
            s.castSpell(e.target, 46_205, e.target, triggered: true); // Transform Visual Missile Periodic
    }
}

@creature("npc_portal_target")
struct PortalTarget
{
    // own timers: the Void Sentinel's summoner five seconds after the portal opened.
    enum Step : ubyte { sentinel }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != 45_976)
            return;
        me.castSelf(45_977, triggered: true); // Open Portal
        steps.after(Step.sentinel, 5.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        // Summon Void Sentinel Summoner (45978), and through it the sentinel (45988).
        Location at;
        me.locationOf(me.self, at);
        if (const summoner = me.summon(25_782, Location(at.x, at.y, at.z - 7, at.orientation), 10_000))
        {
            me.castAs(summoner, 45_989, summoner, triggered: true); // Void Sentinel Summoner Visual
            me.castAs(summoner, 45_988, summoner, triggered: true); // Summon Void Sentinel
        }
    }
}

@creature("boss_entropius")
struct Entropius
{
    static immutable Ability[] abilities = [
        { label: "blackHole", spell: 46_282, aim: Aim.randomPlayer, first: span(20_000), every: span(15_000, 30_000) },
        { label: "darkness", spell: 46_269, aim: Aim.randomPlayer, first: span(15_000), every: span(11_000, 30_000) },
    ];
    Abilities!abilities casts;
    // own timers: he fights three seconds after he came.
    enum Step : ubyte { attack }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
        me.castSelf(46_223, triggered: true); // (his coming)
        steps.after(Step.attack, 3.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        me.castSelf(46_284, triggered: true); // Negative Energy Periodic
        me.reactState(Reaction.aggressive);
        me.combatMovement(on: true);
        me.zoneCombat();
        if (const who = me.selectTarget(Pick.nearest, PickFilter.player))
            me.attack(who);
        else // (the raid fell as he came: never in combat, he would not evade)
            me.signalDungeon(muruLost);
    }
}

/// Entropius's Negative Energy (46284): each tick at one more each 13 ticks (46285 on each).
@spell("spell_entropius_negative_energy") @spellIds(46_284)
struct EntropiusNegativeEnergy
{
    void on(ref SpellContext s, const ref AuraTicked e)
    {
        s.consume();
        EntityRef[40] near;
        auto players = near[0 .. s.playersNear(e.target, 100, near[])];
        foreach (i; 0 .. e.tick / 13 + 1)
        {
            if (players.length == 0)
                break;
            const pick = s.random(cast(uint) players.length);
            s.castSpell(e.target, 46_285, players[pick], triggered: true); // Negative Energy
            players[pick] = players[$ - 1];
            players = players[0 .. $ - 1];
        }
    }
}

@creature("npc_darkness")
struct Darkness
{
    // own timers: its void zone four seconds on, its fiend seven.
    enum Step : ubyte { zone, fiend }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
        me.castSelf(46_265, triggered: true); // Void Zone Pre-effect Visual
        steps.after(Step.zone, 4.seconds);
        steps.after(Step.fiend, 7.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.zone:
            me.removeAura(me.self, 46_265);
            me.castSelf(46_262, triggered: true); // Void Zone Periodic
            break;
        case Step.fiend:
            me.castSelf(46_263, triggered: true); // Summon Dark Fiend
            break;
        }
    }
}

@creature("npc_singularity")
struct Singularity
{
    ubyte stage;
    // own timers: its forming (visuals, then its pull), its chase (another player each five seconds).
    enum Step : ubyte { form, chase }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        EntityRef[4] others; // one at a time
        foreach (one; others[0 .. me.creaturesNearby(25_855, 200, others[])])
            if (one != me.self)
                me.despawn(one, 1000);
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
        stage = 0;
        steps.after(Step.form, 1200.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.form:
            static immutable ushort[4] waits = [1200, 1200, 2400, 1200];
            switch (stage++)
            {
            case 0, 2: me.castSelf(46_242, triggered: true); break; // Black Hole Visual
            case 1: me.castSelf(46_247, triggered: true); break;    // Black Hole Visual (its growing)
            case 3:
                me.castSelf(46_228, triggered: true); // Black Hole Passive
                me.castSelf(46_235, triggered: true); // Black Hole Visual
                me.removeAura(me.self, 46_247);
                break;
            default:
                me.combatMovement(on: true);
                me.reactState(Reaction.aggressive);
                me.zoneCombat();
                me.despawn(11_000);
                return chase(me);
            }
            steps.after(Step.form, waits[stage - 1].msecs);
            break;
        case Step.chase: return chase(me);
        }
    }

    private void chase(ref CreatureContext me)
    {
        if (const who = me.selectTarget(Pick.random, PickFilter.player))
        {
            me.fixate(who);
            me.attack(who);
        }
        steps.after(Step.chase, 5.seconds);
    }
}

@creature("npc_dark_fiend")
struct DarkFiend
{
    EntityRef prey;
    bool burst;
    // own timers: it chases two seconds after it came; a look at its prey's distance each half second.
    enum Step : ubyte { chase, near }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
        me.deathPrevention(on: true);
        burst = false;
        steps.after(Step.chase, 2.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (burst)
            return;
        if (step == Step.chase || !prey || !me.alive(prey))
        {
            me.combatMovement(on: true);
            me.reactState(Reaction.aggressive);
            me.zoneCombat();
            prey = me.selectTarget(Pick.random, PickFilter.player);
            if (prey)
            {
                me.fixate(prey);
                me.attack(prey);
            }
        }
        else if (me.distanceTo(prey) <= 5 && me.castSpell(45_944, prey, triggered: true) == ActionResult.ok)
        {
            burst = true; // Dark Fiend (its burst): it is spent
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.combatMovement(on: false);
            me.unitFlags(UnitFlag.untargetable | UnitFlag.notAttackable);
            me.removeAura(me.self, 45_934);
            me.despawn(5000);
            return;
        }
        steps.after(Step.near, 500.msecs);
    }
}
