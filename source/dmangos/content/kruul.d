/**
 * Highlord Kruul, the Burning Legion's herald of the Dark Portal's opening (2.4.3): his two Hands of the Highlord, his
 * infernaling summoners and their Infernal Hounds, his fight.
 *
 * Facts from CMaNGOS-tbc's `boss_highlord_kruul.cpp` (his timers, his formation, the summoner's pace, the hounds'
 * cap), the world DB (his lines) and 2.4.3's Spell.dbc (each spell cast below is there).
 * - Come, he says one of his two greetings, his two Hands of the Highlord follow at his sides (15 yards, behind him
 *   to the left and right), and he makes an infernaling summoner (Create Infernaling Summoner), again every six
 *   minutes; after four to six hours alive he says his farewell and goes five seconds on.
 * - A summoner, 15 seconds after it comes and then every 30 to 45, brings an Infernal Hound (while fewer than 15 are
 *   near), which comes in flames (Infernaling Spawn-in), burns (Immolation) and wanders 25 yards about.
 * - In a fight: Capture Soul at the pull and one of his three war cries (or none, one time in four); Cleave at 7
 *   seconds and every 8 to 12; Shadow Bolt Volley at 3 to 12 and every 5 to 30; Thunderclap at 16 to 20 and every 10
 *   to 14; Void Bolt at his victim at 30 and every 15 to 28; Mark of Kazzak at a mana user at 25 and every 20;
 *   Twisted Reflection at a player not his victim at 33 and every 15; Kazzak's Assault, while he fights no player,
 *   at 10 to 18 and every 20 to 30; at 90 seconds Berserk with his frenzy, and from then a volley every second (his
 *   Berserk's own volley, a periodic aura on himself, which this engine does not pulse for a creature). A player he
 *   kills hears his taunt.
 * Mark of Kazzak's burst is `spell_mark_of_lord_kazzak`'s (Blasted Lands). Not done: his coming and going by the
 * world's state (CMaNGOS-tbc's `CUSTOM_EVENT_HIGHLORD_KRUUL_DIED`; the world DB spawns him nowhere).
 */
module dmangos.content.kruul;

import dmangos.scripting;
import std.math : PI;

private enum uint kruul = 18_338, hand = 19_214, hound = 19_207, maxHounds = 15;

/// Highlord Kruul: his hands, summoners and farewell out of a fight; his abilities in one.
@creature("boss_highlord_kruul")
struct HighlordKruul
{
    enum Phase : ubyte { fighting, berserk }
    static immutable Move!Phase[] moves = [{ from: Phase.fighting, to: Phase.berserk, after: 90_000 }];
    Phases!(Phase, moves) phase;

    static immutable Ability[] abilities = [
        { label: "cleave", spell: 20_691, first: span(7000), every: span(8000, 12_000) },
        { label: "volley", spell: 21_341, aim: Aim.self, first: span(3000, 12_000), every: span(5000, 30_000),
          phases: inPhases(Phase.fighting) }, // Shadow Bolt Volley
        { label: "berserkVolley", spell: 21_341, aim: Aim.self, first: span(1000), every: span(1000),
          phases: inPhases(Phase.berserk) },
        { label: "thunderclap", spell: 26_554, aim: Aim.self, first: span(16_000, 20_000),
          every: span(10_000, 14_000) },
        { label: "voidBolt", spell: 21_066, first: span(30_000), every: span(15_000, 28_000) },
        { label: "mark", spell: 21_056, aim: Aim.randomManaUser, first: span(25_000), every: span(20_000) },
        { label: "reflection", spell: 21_063, aim: Aim.randomPlayerNotVictim, first: span(33_000),
          every: span(15_000) }, // Twisted Reflection
        { label: "assault", spell: 33_512, aim: Aim.self, first: span(10_000, 18_000), every: span(20_000, 30_000),
          when: check("fightsNoPlayer") }, // Kazzak's Assault
    ];
    Abilities!abilities casts;

    // own timers: his summoners every six minutes and his going after four to six hours, in a fight or out of one.
    enum Step : ubyte { summoner, leave }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.spellList(uint.max);
        // "Azeroth has cowered too long under our shadow! ...", "Your fate is sealed, Azeroth! ..."
        me.say(me.random(2) ? -1_015_073 : -1_015_074);
        Location here;
        me.locationOf(me.self, here);
        foreach (angle; [220, 140]) // behind him, to the left and the right
            if (const one = me.summon(hand, here))
                me.followOf(one, me.self, 15, cast(float) (angle * PI / 180));
        me.castSelf(33_536); // Create Infernaling Summoner
        steps.every(Step.summoner, (6 * 60).seconds);
        steps.after(Step.leave, (4 * 3_600_000 + me.random(2 * 3_600_000 + 1)).msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.summoner)
        {
            me.castSelf(33_536);
            return;
        }
        me.say(-1_015_079); // "Hah!  This place is not yet worthy of my infliction!"
        me.despawn(5000);
    }

    /// Whether his victim is no player (Kazzak's Assault slays what is not one).
    bool fightsNoPlayer(ref CreatureContext me) { return me.victim && !me.victim.isPlayer; }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.castSelf(21_053, triggered: true); // Capture Soul
        static immutable int[3] cries = [-1_015_075, -1_015_076, -1_015_077]; // "Cower, little worms! ...", ...
        const cry = me.random(4); // one time in four, none
        if (cry < 3)
            me.say(cries[cry]);
    }

    void on(ref CreatureContext me, Entered!(Phase.berserk) e)
    {
        me.castSelf(21_340); // Berserk
        me.say(-1_000_002); // "%s goes into a frenzy!"
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.say(-1_015_078, e.victim); // "Your own strength feeds me, $n!"
    }
}

/// An Infernal Hound: it comes in flames, burns and wanders about where it came.
@creature("npc_infernal_hound")
struct InfernalHound
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.castSelf(33_543, triggered: true); // Infernaling Spawn-in
        me.castSelf(19_483, triggered: true); // Immolation
        me.wander(25);
    }

    void on(ref CreatureContext me, const ref Reset e) { me.castSelf(19_483, triggered: true); }
}

/// An infernaling summoner: while Kruul is near, an Infernal Hound 15 seconds after it comes and every 30 to 45,
/// fewer than 15 about.
@gameObject("go_infernaling_summoner")
struct InfernalingSummoner
{
    // own timers: a game object's pace, no fight of its own.
    enum Step : ubyte { summon }
    Schedule!Step steps;

    void on(ref GameObjectContext it, const ref Spawned e) { steps.after(Step.summon, 15.seconds); }

    void on(ref GameObjectContext it, Step step)
    {
        EntityRef[maxHounds] found;
        if (!it.creatureNearby(kruul, 100) || it.creaturesNearby(hound, 100, found[]) >= maxHounds)
        {
            steps.after(Step.summon, 15.seconds);
            return;
        }
        it.summon(hound, it.location);
        steps.after(Step.summon, (30_000 + it.random(15_001)).msecs);
    }
}

unittest
{
    import dmangos.content.testhost : Driven;
    import std.conv : to;

    auto k = Driven!(dmangos.content.kruul).make("boss_highlord_kruul");
    k.raise(Spawned());
    assert(k.host.did("summon 19214") && k.host.did("follow of 19214") && k.host.did("cast 33536"), "his hands");
    k.host.fighting = true;
    k.raise(EnteredCombat(k.host.player));
    assert(k.host.did("cast 21053"), "Capture Soul");
    k.tick(40_000);
    foreach (spell; [20_691, 21_341, 26_554, 21_066])
        assert(k.host.did("cast " ~ spell.to!string), spell.to!string);
    assert(!k.host.did("cast 21340"), "not berserk yet");
    k.tick(51_000);
    assert(k.host.did("cast 21340") && k.host.did("say -1000002"), "berserk");
}
