/// Karazhan's heights: Prince Malchezaar on the Netherspace terrace.
///
/// Facts from CMaNGOS-tbc's `boss_prince_malchezaar`, checked against OregonCore's, and 2.4.3's Spell.dbc (each spell
/// below is there, and in 3.3.5a's). The infernals' Hellfire and the axes' changing of targets are the DB's event AI.
/// - First (above 60%): Enfeeble every 30 seconds, Shadow Nova five seconds after it, Shadow Word: Pain on his
///   victim every 20 seconds.
/// - Below 60% he takes up his axes, swinging half again as fast (2.4 to 1.6 seconds): Sunder Armor and Thrash,
///   Enfeeble and Shadow Nova still.
/// - Below 30% he throws them (they fight on their own), Amplify Damage, Shadow Word: Pain at random and Shadow Nova
///   every 30 seconds, his infernals coming faster.
/// - Infernals throughout: every 45-50 seconds, every 15-20 below 30%; each burns where it lands for three minutes.
/// - Enfeeble takes five players near, never his victim (CMaNGOS's `SetMaxAffectedTargets(5)`: the client sets no
///   limit), each left at one health, healing no use; as it ends, each has the health it had.
///
/// Approximation: the infernals land about him rather than where the Infernal Relays (30834-30836, server-side
/// spells in neither client) aim them.
module dmangos.content.karazhantop;

import core.time : Duration;
import dmangos.scripting;

enum : uint { netherspiteInfernal = 17_646, malchezaarsAxes = 17_650 }

@creature("boss_malchezaar")
struct Malchezaar
{
    enum Phase : ubyte { first, axes, last }
    static immutable Move!Phase[] moves = [
        { from: Phase.first, to: Phase.axes, when: healthBelow(60) },
        { from: Phase.axes, to: Phase.last, when: healthBelow(30) },
    ];
    Phases!(Phase, moves) phase;
    static immutable Ability[] abilities = [
        { label: "enfeeble", spell: 30_843, aim: Aim.self, first: span(30_000), every: span(30_000),
          phases: inPhases(Phase.first, Phase.axes) },
        { label: "nova", spell: 30_852, aim: Aim.self, first: span(35_500), every: span(30_000),
          phases: inPhases(Phase.first, Phase.axes) },
        { label: "pain", spell: 30_854, aim: Aim.victim, first: span(20_000), every: span(20_000),
          phases: inPhases(Phase.first) },
        { label: "sunder", spell: 30_901, aim: Aim.victim, first: span(5000, 10_000), every: span(10_000, 18_000),
          phases: inPhases(Phase.axes) },
        { label: "thrash", spell: 3391, aim: Aim.victim, first: span(6000, 8000), every: span(6000, 8000),
          phases: inPhases(Phase.axes) },
        { label: "lastNova", spell: 30_852, aim: Aim.self, first: span(10_000), every: span(30_000),
          phases: inPhases(Phase.last) },
        { label: "amplify", spell: 39_095, aim: Aim.randomPlayer, first: span(5000), every: span(20_000, 30_000),
          phases: inPhases(Phase.last) },
        { label: "lastPain", spell: 30_898, aim: Aim.randomPlayer, first: span(5000), every: span(20_000),
          phases: inPhases(Phase.last) },
    ];
    Abilities!abilities casts;
    // own timers: his infernals, which no spell of the client's places (CMaNGOS's relays are server-side).
    enum Step : ubyte { infernal }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Reset e)
    {
        me.equip(0, 0, 0); // (his hands empty until his axes)
        me.attackTimePercent(100);
        steps.clear();
    }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(15_127); // "Madness has brought you here to me..."
        steps.after(Step.infernal, 20.seconds);
    }
    void on(ref CreatureContext me, Entered!(Phase.axes) e)
    {
        me.interrupt();
        me.castSelf(30_857, triggered: true); // Wield Axes
        me.equip(23_996, 23_996);               // Malchezaar's axes (CMaNGOS's `EQUIP_ID_AXE`)
        me.attackTimePercent(67);             // 2400 to 1600 ms (3.3.5a's 2000 to 1333)
        me.sayText(15_341);
    }
    void on(ref CreatureContext me, Entered!(Phase.last) e)
    {
        me.interrupt();
        me.castSelf(30_891, triggered: true); // Summon Axes
        me.castSelf(41_624, triggered: true); // (Enfeeble's end, for all)
        me.equip(0, 0, 0);
        me.attackTimePercent(100);
        me.sayText(15_342);
        steps.cancel(Step.infernal);
        steps.after(Step.infernal, 15.seconds);
    }
    void on(ref CreatureContext me, Step step)
    {
        const last = phase == Phase.last;
        steps.after(Step.infernal, ((last ? 15_000 : 45_000) + me.random(5001)).msecs);
        import std.math : cos, sin, PI;

        const angle = me.random(360) * PI / 180, reach = 8 + me.random(20);
        auto at = me.location;
        at.x += reach * cos(angle);
        at.y += reach * sin(angle);
        if (me.summon(netherspiteInfernal, at, 180_000))
            me.sayText(me.random(2) ? 15_343 : 15_344);
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        static immutable uint[3] lines = [15_124, 15_125, 15_126];
        me.sayText(lines[me.random(3)]);
    }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(15_123); }
}

/// Enfeeble (30843): five players near, never its caster's victim, each left at one health while it lasts and given
/// back what it had as it ends.
@spell("spell_enfeeble") @spellIds(30_843)
struct Enfeeble
{
    void on(ref SpellContext it, const ref TargetChecked e)
    {
        it.keepAtMost(5);
        if (!e.target.isPlayer || e.target == it.victimOf(e.caster))
            it.exclude();
    }
    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect != 0)
            return;
        it.setAuraValue(e.target, 30_843, it.health(e.target));
        it.setHealth(e.target, 1);
    }
    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0 && e.value > 0 && it.health(e.target)) // (not at its death)
            it.setHealth(e.target, e.value);
    }
}

/// Enfeeble's end (41624): its Enfeeble goes.
@spell("spell_enfeeble_removal") @spellIds(41_624)
struct EnfeebleRemoval
{
    void on(ref SpellContext it, const ref EffectHit e) { it.removeAura(e.target, 30_843); }
}
