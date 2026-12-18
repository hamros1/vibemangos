/// Black Temple (map 564): those who are not bosses. The Bonechewer Brawlers and Combatants sparring in the Den of
/// Mortal Delights, the Greater Shadowfiend, and the Reliquary of Souls's triggers.
///
/// Facts from CMaNGOS-tbc's `black_templeScripts.cpp` and `boss_reliquary_of_souls` (their timers, factions and
/// lines), the world DB (their spawns: two pairs of Bonechewers, the Reliquary's combat trigger and thirteen sight
/// triggers about its room) and 2.4.3's Spell.dbc (each spell below is there) and broadcast_text (each line).
/// - A Bonechewer Combatant, 25 seconds after it stands, takes on a Brawler within 30 yards: each takes a faction
///   set against the other's (1692, 1693) and they fight. A player striking the Combatant ends the bout: each
///   forgets the other and takes its own faction again. Either at 40% in a bout gives it up and goes home ("%s
///   expires from battle.", "%s arises to fight once more!"). Out of a bout the Brawler goes into a Frenzy every
///   21-28 seconds (its emote), the Combatant into a Combat Rage every 10; both Enrage at 30%.
/// - The Greater Shadowfiend: Shadowform about it; at its first blow the whole room's players its foes, one of them
///   at random by far the most hated.
/// - The Reliquary's triggers: its combat trigger stands still and fights nobody; a player within 30 yards of one of
///   its sight's triggers wakes the Reliquary (CMaNGOS-tbc: in the trigger's line of sight).
/// Differently: a bout begins again 25 seconds after each return home (CMaNGOS-tbc: once, 25 seconds after the
/// Combatant's spawn); the Combatant's bout ends at a player's blow rather than at a player on its threat list; the
/// combat trigger's leash (none in CMaNGOS-tbc) is the engine's.
module dmangos.content.blacktempletrash;

import dmangos.scripting;
import dmangos.content.blacktemple : reliquaryOfSouls, reliquaryWake;

private enum uint brawler = 23_222, combatant = 23_239;
private enum Tag boutBegins = tag!"blacktemple.bout_begins"; /// a Combatant takes on a Brawler (to the Brawler)
private enum Tag boutEnds = tag!"blacktemple.bout_ends"; /// a player came between them (to the Brawler)

/// A Bonechewer Brawler: a Combatant's partner in a bout; out of one, its Frenzy.
@creature("npc_bonechewer_brawler")
struct BonechewerBrawler
{
    static immutable Ability[] abilities = [
        { label: "frenzy", spell: 41_254, aim: Aim.self, first: span(7000, 14_000), every: span(21_000, 28_000),
          say: 24_143, when: check("outOfBout") }, // "%s goes into a killing frenzy!"
        { label: "enrage", spell: 8269, aim: Aim.self, when: When(Who.self, UnitTest(12, 4, 30)) },
    ];
    Abilities!abilities casts;
    bool sparring;

    bool outOfBout(ref CreatureContext me) { return !sparring; }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == boutBegins && !me.inCombat)
        {
            sparring = true;
            me.setFaction(1693);
            me.attack(e.from);
        }
        else if (e.id == boutEnds && sparring)
        {
            sparring = false;
            me.modifyThreat(e.from, -100);
            me.setFaction(0);
            casts.reset!"frenzy"(7000 + me.random(7001));
        }
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (sparring && e.crossed(40))
            me.evade();
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        if (sparring)
            me.setFaction(0);
        sparring = false;
        me.sayText(21_544); // "%s arises to fight once more!"
    }
}

/// A Bonechewer Combatant: its bouts with a Brawler; out of one, its Combat Rage.
@creature("npc_bonechewer_combatant")
struct BonechewerCombatant
{
    static immutable Ability[] abilities = [
        { label: "combatRage", spell: 41_251, aim: Aim.self, first: span(5000, 7000), every: span(10_000),
          when: check("outOfBout") },
        { label: "enrage", spell: 8269, aim: Aim.self, when: When(Who.self, UnitTest(12, 4, 30)) },
    ];
    Abilities!abilities casts;
    // own timers: its bout 25 seconds after it stands (and after each return home).
    enum Step : ubyte { bout }
    Schedule!Step steps;
    EntityRef partner;
    bool sparring;

    bool outOfBout(ref CreatureContext me) { return !sparring; }

    void on(ref CreatureContext me, const ref Spawned e) { steps.after(Step.bout, 25.seconds); }

    void on(ref CreatureContext me, Step step)
    {
        if (me.inCombat)
            return;
        partner = me.creatureNearby(brawler, 30);
        if (!partner)
            return;
        sparring = true;
        me.setFaction(1692);
        me.signal(partner, boutBegins);
        me.attack(partner);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!sparring)
            return;
        if (e.crossed(40))
            return me.evade();
        if (!e.attacker.isPlayer)
            return;
        sparring = false; // a player came between them
        me.signal(partner, boutEnds);
        me.modifyThreat(partner, -100);
        me.setFaction(0);
        casts.reset!"combatRage"(5000 + me.random(2001));
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        if (sparring)
            me.setFaction(0);
        sparring = false;
        me.sayText(21_543); // "%s expires from battle."
        steps.after(Step.bout, 25.seconds);
    }
}

/// The Greater Shadowfiend: in Shadowform; at its first blow all the room's players, one far the most hated.
@creature("npc_greater_shadowfiend")
struct GreaterShadowfiend
{
    void on(ref CreatureContext me, const ref Spawned e) { shadowform(me); }
    void on(ref CreatureContext me, const ref Reset e) { shadowform(me); }

    private void shadowform(ref CreatureContext me)
    {
        if (!me.hasAura(me.self, 34_429))
            me.castSelf(34_429); // Shadowform
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.zoneCombat();
        if (const prey = me.selectTarget(Pick.random, PickFilter.player))
            me.addThreat(prey, 100_000);
    }
}

/// The Reliquary's combat trigger: it stands still and fights nobody.
@creature("npc_reliquary_combat_trigger")
struct ReliquaryCombatTrigger
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
    }
}

/// A trigger of the Reliquary's sight: a living player within 30 yards wakes it.
@creature("npc_reliquary_LOS_aggro_trigger")
struct ReliquarySightTrigger
{
    static immutable Area[] areas = [around("sight", 30)];
    Watched!areas watched;

    void on(ref CreatureContext me, const ref Spawned e) { me.reactState(Reaction.passive); }

    void on(ref CreatureContext me, Arrived!"sight" e)
    {
        if (const reliquary = me.creatureNearby(reliquaryOfSouls, 120))
            me.signal(reliquary, reliquaryWake);
    }
}

unittest
{
    import dmangos.content.testing;

    alias self = dmangos.content.blacktempletrash;
    auto fighter = runCreature!self("npc_bonechewer_combatant", combatant);
    fighter.host.fighting = false;
    fighter.host.nearby[brawler] = creatureRef(brawler);
    fighter.raise(Spawned());
    fighter.run(25_000);
    assert(fighter.host.did("faction 1692") && fighter.host.did("signal 23222 blacktemple.bout_begins 0"), "a bout");
    fighter.raise(Damaged(playerRef, 10, 90, 89));
    assert(fighter.host.did("signal 23222 blacktemple.bout_ends 0") && fighter.host.did("faction 0"), "a player between");

    auto partner = runCreature!self("npc_bonechewer_brawler", brawler);
    partner.host.fighting = false;
    partner.raise(Signal(creatureRef(combatant), boutBegins));
    assert(partner.host.did("faction 1693") && partner.host.did("attack 23222 23239"));
    partner.raise(Damaged(creatureRef(combatant), 10, 45, 39));
    assert(partner.host.did("evade"), "at 40% the bout is given up");
    partner.raise(Reset());
    assert(partner.host.did("faction 0") && partner.host.did("text 21544"));
}
