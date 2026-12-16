/// Karazhan's Celestial Watch: Netherspite and the three nether portals' beams.
///
/// Facts from CMaNGOS-tbc's `boss_netherspite` and OregonCore's (whose choice of each beam's receiver is the plainer:
/// the living player between the portal and him, nearest the portal, else he), and 2.4.3's Spell.dbc (each spell
/// below is there, and in 3.3.5a's).
/// - A minute of portals: the three come (where CMaNGOS places them, the first time in its order, then shuffled),
///   Nether Burn about him, Empowerment ten seconds in, and from then each portal's beam every second; a Void Zone
///   under a player every 15 seconds.
/// - Each beam strengthens whom it reaches with a stack of its portal's buff: the red (Perseverence) a player's
///   health and his defense, making him the one Netherspite attacks; the green (Serenity) a player's healing; the blue
///   (Dominance) a player's spells. A player is reached only without another beam's buff and not exhausted by this
///   one: as a beam's buff ends, Nether Exhaustion (each its own) keeps that player from it a while.
/// - Then thirty seconds banished in shadow, the portals gone and his threat with them: Netherbreath at one at random
///   every six seconds, and his dummy nuke; then back, roaring, to the portals, his threat gone again.
/// - Nether Infusion after nine minutes.
///
/// - The portals stand where they come, fight nobody, and turn to face Netherspite each second (CMaNGOS-tbc's
///   `npc_netherspite_portal`).
///
/// Approximations: the beams are chosen by his script every second rather than by the portals' passive auras (the red
/// one's, 30396, is in neither client) and Portal Attunement; Face Random Target is left out.
module dmangos.content.karazhannetherspite;

import core.time : Duration;
import dmangos.scripting;

enum : uint
{
    netherspite = 15_689,
    serenityPortal = 17_367, dominancePortal = 17_368, perseverencePortal = 17_369,
}

/// Each portal's spells, by colour: red (Perseverence), green (Serenity), blue (Dominance).
private struct Colour
{
    uint portal, visual, playerBuff, bossBuff, playerBeam, bossBeam, exhaustion;
}

private immutable Colour[3] colours = [
    Colour(perseverencePortal, 30_487, 30_421, 30_466, 30_400, 30_465, 38_637),
    Colour(serenityPortal, 30_490, 30_422, 30_467, 30_401, 30_464, 38_638),
    Colour(dominancePortal, 30_491, 30_423, 30_468, 30_402, 30_463, 38_639),
];

/// Where the portals stand (CMaNGOS's `aPortalCoordinates`).
private immutable Location[3] portalPlaces = [
    Location(-11195.14, -1616.375, 278.3217, 6.230825), Location(-11108.13, -1602.839, 280.0323, 3.717551),
    Location(-11139.78, -1681.278, 278.3217, 1.396263)];

@creature("boss_netherspite")
struct Netherspite
{
    enum Phase : ubyte { portals, banished }
    static immutable Move!Phase[] moves = [
        { from: Phase.portals, to: Phase.banished, after: 60_000 },
        { from: Phase.banished, to: Phase.portals, after: 30_000 },
    ];
    Phases!(Phase, moves) phase;
    static immutable Ability[] abilities = [
        { label: "empowerment", spell: 38_549, aim: Aim.self, first: span(10_000), phases: inPhases(Phase.portals) },
        { label: "voidZone", spell: 37_063, aim: Aim.randomPlayer, first: span(15_000), every: span(15_000),
          phases: inPhases(Phase.portals) },
        { label: "netherbreath", spell: 38_523, aim: Aim.randomPlayer, first: span(5000), every: span(6000),
          phases: inPhases(Phase.banished) },
        { label: "dummyNuke", spell: 21_912, aim: Aim.randomPlayer, first: span(6000), every: span(2000),
          phases: inPhases(Phase.banished) },
        { label: "infusion", spell: 38_688, aim: Aim.self, first: span(540_000) },
    ];
    Abilities!abilities casts;
    // own timers: the beams, every second from ten seconds into each minute of portals (no passive aura of the
    // clients' casts the red one).
    enum Step : ubyte { beams }
    Schedule!Step steps;

    ubyte[3] order = [0, 1, 2]; /// which colour stands at each place
    @transient EntityRef[3] portals, receivers;

    void on(ref CreatureContext me, const ref Reset e)
    {
        order = [0, 1, 2];
        steps.clear();
        me.combatMovement(on: true);
        me.melee(on: true);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.castSelf(30_522, triggered: true); // Nether Burn
        openPortals(me);
    }

    void on(ref CreatureContext me, Entered!(Phase.banished) e)
    {
        closePortals(me);
        me.castSelf(38_542, triggered: true); // Shadowform (banished)
        me.removeAura(me.self, 38_549);         // Empowerment
        me.removeAura(me.self, 30_522);         // Nether Burn
        me.castSelf(38_684, triggered: true); // Netherspite Roar
        me.combatMovement(on: false);
        me.melee(on: false);
        me.sayText(19_877); // "%s goes into a nether-fed rage!"
        me.resetThreat();
    }

    void on(ref CreatureContext me, Entered!(Phase.portals) e)
    {
        if (!me.inCombat)
            return; // (back to the first phase at a fight's end)
        me.castSelf(30_522, triggered: true);
        me.removeAura(me.self, 38_542);
        me.castSelf(38_684, triggered: true);
        me.combatMovement(on: true);
        me.melee(on: true);
        me.sayText(19_880); // "%s cries out in withdrawal, opening gates to the nether."
        me.resetThreat();
        openPortals(me);
    }

    private void openPortals(ref CreatureContext me)
    {
        foreach (place, colour; order)
        {
            portals[colour] = me.summon(colours[colour].portal, portalPlaces[place]);
            if (portals[colour])
                me.castAs(portals[colour], colours[colour].visual, portals[colour], triggered: true);
        }
        foreach_reverse (i; 1 .. order.length) // shuffled for the next time (CMaNGOS's `std::shuffle`)
        {
            const j = me.random(cast(uint) i + 1);
            const t = order[i];
            order[i] = order[j];
            order[j] = t;
        }
        steps.after(Step.beams, 10.seconds);
    }

    private void closePortals(ref CreatureContext me)
    {
        steps.cancel(Step.beams);
        foreach (colour; 0 .. 3)
        {
            if (receivers[colour])
                me.removeAura(receivers[colour], receivers[colour] == me.self ? colours[colour].bossBeam
                    : colours[colour].playerBeam);
            receivers[colour] = EntityRef.init;
            if (portals[colour])
                me.despawn(portals[colour]);
            portals[colour] = EntityRef.init;
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        if (phase.now != Phase.portals)
            return;
        Location him;
        if (me.locationOf(me.self, him))
            foreach (colour; 0 .. 3)
                beam(me, colour, him);
        steps.after(Step.beams, 1.seconds);
    }

    /// Portal `colour`'s beam this second: to the player between it and him nearest it, else to him.
    private void beam(ref CreatureContext me, size_t colour, Location him)
    {
        const c = colours[colour];
        Location from;
        if (!portals[colour] || !me.locationOf(portals[colour], from))
            return;
        EntityRef[40] fighting;
        EntityRef to = me.self;
        float nearest = float.max;
        foreach (who; fighting[0 .. me.threatList(fighting[])])
        {
            Location at;
            if (!who.isPlayer || me.healthPercentOf(who) == 0 || me.hasAura(who, c.exhaustion)
                || !me.locationOf(who, at))
                continue;
            bool otherBeam;
            foreach (other; colours)
                otherBeam |= other.playerBuff != c.playerBuff && me.hasAura(who, other.playerBuff);
            float along;
            if (otherBeam || !onBeam(from, him, at, along) || along >= nearest)
                continue;
            nearest = along;
            to = who;
        }
        me.castAs(to, to == me.self ? c.bossBuff : c.playerBuff, to, triggered: true); // (its own: CMaNGOS's)
        if (to != receivers[colour])
        {
            if (receivers[colour])
                me.removeAura(receivers[colour], receivers[colour] == me.self ? c.bossBeam : c.playerBeam);
            receivers[colour] = to;
            me.castAs(portals[colour], to == me.self ? c.bossBeam : c.playerBeam, to, triggered: true);
        }
        if (colour == 0 && to != me.self && me.victim != to) // the red beam's player: his target
            me.addThreat(to, me.threatOf(me.victim) + 100_000);
    }

    /// Whether `at` stands on the line from `from` to `to` (within two and a half yards of it, between them), and how
    /// far along it from `from`.
    private static bool onBeam(Location from, Location to, Location at, out float along)
    {
        import std.math : sqrt;

        const dx = to.x - from.x, dy = to.y - from.y;
        const length = sqrt(dx * dx + dy * dy);
        if (length < 1)
            return false;
        along = ((at.x - from.x) * dx + (at.y - from.y) * dy) / length;
        const aside = ((at.x - from.x) * dy - (at.y - from.y) * dx) / length;
        return along > 0 && along < length && aside > -2.5f && aside < 2.5f;
    }

    void on(ref CreatureContext me, const ref Evaded e) { closePortals(me); }
    void on(ref CreatureContext me, const ref Died e) { closePortals(me); }
}

/// The beams' buffs (Perseverence, Serenity, Dominance on a player): as one ends, its Nether Exhaustion.
@spell("spell_nether_portal_buff") @spellIds(30_421, 30_422, 30_423)
struct NetherPortalBuff
{
    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect != 0 || !e.expired || !it.health(e.target))
            return;
        static immutable uint[3] exhaustion = [38_637, 38_638, 38_639];
        it.castSpell(e.target, exhaustion[it.spellId - 30_421], e.target);
    }
}

/// A nether portal: still, fighting nobody, facing Netherspite each second.
@creature("npc_netherspite_portal")
struct NetherspitePortal
{
    // own timers: a turn to him each second (the portal casts nothing of its own here: his script beams).
    enum Step : ubyte { face }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
        steps.every(Step.face, 1.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (const him = me.creatureNearby(netherspite, 100))
            me.face(him);
    }
}
