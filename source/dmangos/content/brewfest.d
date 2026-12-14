/// Brewfest: Coren Direbrew in Blackrock Depths' Grim Guzzler, insulted ("Insult Coren Direbrew", 12062).
///
/// Facts from CMaNGOS-tbc's `boss_coren_direbrew` (its timers, places and choices), the world DB (his spawn, his
/// daughters' EventAI) and 2.4.3's Spell.dbc (each spell below is there) and broadcast_text (each line).
/// - Rewarded for the insult, he says so to the player, and two seconds on turns hostile (faction 736, players no
///   longer kept off him): the whole room's players his foes, the player who insulted him first; the Dark Iron
///   Antagonists within 50 yards with him.
/// - Direbrew's Disarm ten seconds in and every 15; every 15 from 15 seconds a mole machine (Summon Mole Machine
///   Minion Summoner) at a player at random, out of which a Direbrew Minion comes knocking those near back (its
///   Knockback) and fights.
/// - Below 66% his daughter Ilsa, below 33% Ursula, each come to his side (Port to Coren) at his foe; one gone while
///   he fights below her mark comes again.
/// - Dead, his minions, daughters and antagonists go; a wipe takes his minions and daughters, and he is friendly
///   again at home.
/// Done in the script, as the spell scripts of the world DB name them for others: the mole machine's target (Summon
/// Mole Machine Target Picker) and its minion (Summon Direbrew Minion, by the mole machine) are the script's.
/// Differently: each daughter's coming again is hers (CMaNGOS-tbc's Ursula gone lets Ilsa come again). Not done:
/// Direbrew's Disarm's growing (its precast aura's spell script, `spell_direbrew_disarm_precast`).
module dmangos.content.brewfest;

import dmangos.scripting;

private enum uint coren = 23_872, ilsa = 26_764, ursula = 26_822, antagonist = 23_795, minion = 26_776,
    insult = 12_062, hostile = 736;
private immutable ilsaComes = Location(889.1403, -130.9002, -49.660107, 5.427974),
    ursulaComes = Location(894.956, -127.81718, -49.659885, 5.270895);

/// Coren Direbrew: turned on his insulter; his disarm, his mole machines' minions and his daughters.
@creature("boss_coren_direbrew")
struct CorenDirebrew
{
    static immutable Ability[] abilities = [
        { label: "disarm", spell: 47_310, aim: Aim.self, first: span(10_000), every: span(15_000) }, // Direbrew's Disarm
        { label: "moleMachine", spell: 47_690, aim: Aim.randomPlayer, first: span(15_000), every: span(15_000),
          triggered: true }, // Summon Mole Machine Minion Summoner
    ];
    Abilities!abilities casts;
    // own timers: his turn two seconds after his words.
    enum Step : ubyte { turn }
    Schedule!Step steps;
    EntityRef insulter;
    EntityRef[16] summoned;
    bool ilsaHere, ursulaHere;

    void on(ref CreatureContext me, const ref QuestRewarded e)
    {
        if (e.quest != insult || me.inCombat || steps.pending(Step.turn))
            return;
        insulter = e.player;
        me.sayText(25_921, e.player); // "You'll pay for this insult, $c!"
        steps.after(Step.turn, 2.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        me.setFaction(hostile);
        me.unitFlags(UnitFlag.immuneToPlayer, set: false);
        me.zoneCombat();
        me.attack(insulter);
        EntityRef[16] found;
        foreach (one; found[0 .. me.creaturesNearby(antagonist, 50, found[])])
        {
            me.setFactionOf(one, hostile);
            me.unitFlagsOf(one, UnitFlag.immuneToPlayer, set: false);
            me.attack(one, insulter);
        }
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!ilsaHere && e.after < 66)
            ilsaHere = daughter(me, ilsa, ilsaComes);
        if (!ursulaHere && e.after < 33)
            ursulaHere = daughter(me, ursula, ursulaComes);
    }

    /// A daughter at his side, at his foe.
    private bool daughter(ref CreatureContext me, uint entry, Location at)
    {
        const one = me.summon(entry, at);
        if (!one)
            return false;
        keep(one);
        me.castAs(one, 52_850, me.self, triggered: true); // Port to Coren
        me.attack(one, me.victim);
        return true;
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        if (e.summoned.entry == ilsa)
            ilsaHere = false;
        else if (e.summoned.entry == ursula)
            ursulaHere = false;
    }

    /// The mole machine come up: its minion, knocking those near back, at the player.
    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        Location at;
        if (e.spell != 47_690 || !e.target || !me.locationOf(e.target, at))
            return;
        if (const one = me.summon(minion, at, 0, e.target))
        {
            keep(one);
            me.castAs(one, 50_313, one, triggered: true); // Summon Direbrew Minion, Knockback
        }
    }

    private void keep(EntityRef one)
    {
        foreach (ref slot; summoned)
            if (!slot)
            {
                slot = one;
                return;
            }
    }

    private void clear(ref CreatureContext me)
    {
        foreach (ref one; summoned)
            if (one)
            {
                me.despawn(one);
                one = EntityRef.init;
            }
        ilsaHere = ursulaHere = false;
    }

    void on(ref CreatureContext me, const ref Evaded e) { clear(me); }

    void on(ref CreatureContext me, const ref Reset e)
    {
        me.setFaction(0);
        me.unitFlags(UnitFlag.immuneToPlayer);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        clear(me);
        EntityRef[16] found;
        foreach (one; found[0 .. me.creaturesNearby(antagonist, 50, found[])])
            me.despawn(one);
    }
}

unittest
{
    import dmangos.content.testing;

    alias self = dmangos.content.brewfest;
    auto boss = runCreature!self("boss_coren_direbrew", coren);
    boss.host.fighting = false;
    boss.raise(QuestRewarded(playerRef, insult));
    assert(boss.host.done("text 25921"), "his words");
    boss.run(2000);
    assert(boss.host.done("faction 736") && boss.host.done("flags +0 -100") && boss.host.done("attack"), "he turns");
    boss.host.health = 60;
    boss.raise(Damaged(playerRef, 10, 70, 60));
    assert(boss.host.done("summon 26764") && boss.host.done("cast 26764 52850"), "Ilsa at his side");
    boss.raise(CreatureCastFinished(47_690, playerRef));
    assert(boss.host.done("summon 26776") && boss.host.done("cast 26776 50313"), "a minion from the mole machine");
    boss.raise(Died());
    assert(boss.host.done("despawn 26764") && boss.host.done("despawn 26776"), "his kin gone with him");
}
