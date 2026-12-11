/**
 * Crowd control on a creature, on the real data: each kind a player puts on a creature in a fight (root, stun, fear,
 * polymorph, snare, silence), cast by a level 60 character of the class that has it, at a creature it then stands
 * 15 yards from. Each kind is held to what the tooltips say and what a fight needs:
 *
 * $(UL
 *   $(LI held, it does not evade, nor go home: Frost Nova's freeze once made a creature that could not reach its
 *     victim evade, so the mage's next spell "evaded" (fixed in dmangos.world.creatures.ai: a rooted creature does
 *     not count as unable to reach));
 *   $(LI the effect lasts as long as its tooltip says, and then ends;)
 *   $(LI free again, it comes back at its attacker;)
 *   $(LI damage breaks what its tooltip says it breaks ("Any damage caused will revive the target": Polymorph), and
 *     not what is unbroken by damage (a stun).))
 *
 * The spells are 1.12's (their tooltips at their first rank); the tests run only with `DMANGOS_REAL_DATA`, in the
 * 1.12 build.
 */
module dmangos.world.tests.realrules_crowdcontrol;

import std.typecons : Flag, No, Yes;

version (unittest):

version (ClientTbc) {} else version (ClientWotlk) {} else:

import core.time : msecs;
import std.format : format;
import std.math : sqrt;

import dmangos.world.character : Character;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.objects.movement : Position;
import dmangos.world.spells.casting : SpellCastResult;
import dmangos.world.tests.realspelltests : classMageId, haveRealData, RealWorld;
import dmangos.world.tests.testclient;

private enum ubyte classPaladinId = 2, classPriestId = 5, classWarlockId = 9;
private enum uint frostNova = 122, hammerOfJustice = 853, psychicScream = 8122, fear = 5782, polymorph = 118,
    frostbolt = 116, silence = 15_487, fireBlast = 2136;

/// One kind of crowd control: who casts it, at the creature or around themselves, and its tooltip's duration.
private struct Control
{
    string name;
    ubyte classId;
    uint spell;
    bool aroundSelf; /// cast on oneself, it takes the creatures near (Frost Nova, Psychic Scream)
    int lastsMs;     /// its tooltip's duration
    bool holds;      /// the creature cannot come at its victim while it lasts (root, stun, fear, polymorph)
}

private immutable Control[] controls = [
    Control("root (Frost Nova)", classMageId, frostNova, aroundSelf: true, lastsMs: 8000, holds: true),
    Control("stun (Hammer of Justice)", classPaladinId, hammerOfJustice, aroundSelf: false, lastsMs: 3000, holds: true),
    Control("fear (Psychic Scream)", classPriestId, psychicScream, aroundSelf: true, lastsMs: 8000, holds: true),
    Control("fear (Fear)", classWarlockId, fear, aroundSelf: false, lastsMs: 10_000, holds: true),
    Control("polymorph (Polymorph)", classMageId, polymorph, aroundSelf: false, lastsMs: 20_000, holds: true),
    Control("snare (Frostbolt)", classMageId, frostbolt, aroundSelf: false, lastsMs: 5000, holds: false),
    Control("silence (Silence)", classPriestId, silence, aroundSelf: false, lastsMs: 5000, holds: false),
];

/// A fight with a creature (a Kobold Vermin, made hardy) under `control`, as far as the creature gets.
private struct ControlFight
{
    RealWorld* w;
    TestClient who;
    Character me;
    Creature it;
    const(Control)* control;
    int sinceLanded; /// ms since the control landed

    void tick(int ms)
    {
        foreach (_; 0 .. ms / 100)
        {
            sinceLanded += 100;
            w.now += 100.msecs;
            who.session.update(100.msecs);
            w.context.map(0).update(100.msecs);
        }
        who.read();
    }

    float distance() const
    {
        const a = me.state.position, b = it.position;
        return sqrt((a.x - b.x) ^^ 2 + (a.y - b.y) ^^ 2);
    }

    @property bool held()
    {
        return it.auras.find(control.spell) !is null;
    }

    string what(string happened)
    {
        return format!"%s: %s (in combat %s, evading %s, home %s, %.1f yards)"(control.name, happened,
            it.ai.inCombat, it.ai.evading, it.ai.runningHome, distance());
    }

    /// The control cast and landed, its caster then 15 yards off.
    void start(ref RealWorld world, uint guid, const(Control)* which)
    {
        w = &world;
        control = which;
        who = w.character(guid, format!"Ctrl%s"(cast(char)('a' + guid % 26)), which.classId, 60,
            [which.spell, fireBlast]);
        me = cast(Character) who.session.character;
        me.state.movement.position.orientation = 0; // facing the creature, two yards east
        it = cast(Creature) w.context.map(0).findObject(w.enemy(who));
        it.values.setMaxHealth(100_000u);
        it.values.setHealth(100_000u);
        const result = which.aroundSelf ? w.cast_(who, which.spell) : w.castAt(who, which.spell, it.guid);
        assert(result == SpellCastResult.ok, what(format!"not cast: %s"(result)));
        foreach (_; 0 .. 20) // its cast time (1.5 s at most)
            if (!held)
                tick(100);
        assert(held, what("did not land"));
        sinceLanded = 0;
        tick(500); // the creature in the fight
        assert(it.ai.inCombat, what("the creature is not fighting"));
        const at = it.position;
        me.state.movement.position = Position(at.x - 15, at.y, at.z, 0);
        w.context.map(0).relocated(me);
    }
}

unittest
{
    if (!haveRealData())
        return;
    auto w = RealWorld.make();
    foreach (i, ref control; controls)
    {
        ControlFight f;
        f.start(w, cast(uint)(560 + i), &control);
        // Held (or hindered) for most of its time: fighting on, not evading, not going home.
        while (f.sinceLanded < control.lastsMs - 500)
        {
            f.tick(500);
            assert(f.held, f.what(format!"ended early, %s ms in"(f.sinceLanded)));
            assert(f.it.ai.inCombat && !f.it.ai.runningHome, f.what("gave up the fight"));
            if (control.holds)
                assert(!f.it.ai.evading, f.what("evades while it cannot help it"));
        }
        // It ends on time: within a second of its tooltip's duration.
        f.tick(control.lastsMs + 1000 - f.sinceLanded);
        assert(!f.held, f.what("lasts past its tooltip's time"));
        // Free: it comes back at its attacker.
        const before = f.distance();
        f.tick(1500);
        assert(f.it.ai.inCombat && !f.it.ai.evading, f.what("free again, it does not fight"));
        assert(f.distance() < before - 2 || f.distance() < 6, f.what(format!"free again, it does not come (was %.1f)"(
            before)));
    }
}

/// Damage: Polymorph's target revives at any damage ("Any damage caused will revive the target"); Hammer of
/// Justice's stun holds through it.
unittest
{
    if (!haveRealData())
        return;
    auto w = RealWorld.make();
    foreach (i, spell; [polymorph, hammerOfJustice])
    {
        size_t row;
        foreach (k, ref c; controls)
            if (c.spell == spell)
                row = k;
        ControlFight f;
        f.start(w, cast(uint)(580 + i), &controls[row]);
        // 15 yards: near enough for Fire Blast (20), taught to each caster here as a damage to break with; after
        // the global cooldown (1.5 s: the control's cast began it), still within Hammer of Justice's 3 s.
        f.tick(1000);
        assert(f.held, f.what("ended before the damage"));
        const result = f.w.castAt(f.who, fireBlast, f.it.guid);
        assert(result == SpellCastResult.ok, f.what(format!"Fire Blast not cast: %s"(result)));
        f.tick(500);
        if (spell == polymorph)
            assert(!f.held, f.what("damage did not break it"));
        else
            assert(f.held, f.what("damage broke it"));
    }
}
