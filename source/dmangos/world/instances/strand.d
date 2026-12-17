/**
 * The Strand of the Ancients' rules (3.3.5a; patch 3.0.2): one side storms the other's keep from the sea, then they
 * change places.
 *
 * The attackers come by two ships, which sail a minute before the battle and land as it begins. Six gates stand
 * between the beach and the Titan Relic: the green and the blue, then the red and the purple, then the yellow, then
 * the relic's own chamber. Demolishers and seaforium break them. A graveyard's flag may be taken once a gate before it
 * is broken; the east and west graveyards' goblins then open shop with two demolishers each. The relic touched ends
 * the round. The first round lasts ten minutes at the most, the second as long as the first took: whoever took the
 * relic faster wins, and neither if neither took it (Warcraft Wiki "Strand of the Ancients"; the world states, the
 * places and the times are TrinityCore 3.3.5's `BattlegroundSA`, the ships' way the client's
 * `TransportAnimation.dbc`).
 *
 * The map's battleground events: the round's (0: whose attack, 0 the Alliance's, 1 the Horde's) gates, guns, beach
 * demolishers, seaforium and first spirit guides; each gate's light and its defenders' portal (1 to 5, the gate's
 * number and one more); each graveyard's flag and spirit guide (6 to 8: whose it is); the goblins' shops (9, 10).
 */
module dmangos.world.instances.strand;

import dmangos.world.instances.battlefeats;
import core.time : Duration, minutes, MonoTime, seconds;
import std.typecons : Flag, No, Yes;

import dmangos.clientversion : isWotlk;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.instances.battleground;
import dmangos.world.instances.battlegroundstate : BattlegroundState;
import dmangos.world.objects.buildings : setSelectable;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.world.objects.movement : Position;
import dmangos.world.session.opcodes : ChatType;

/// The gates, in the order of their events.
enum Gate : ubyte
{
    green,
    yellow,
    blue,
    red,
    purple,
    ancient,
}

/// How many gates.
enum size_t gateCount = Gate.max + 1;

/// A gate's look on the map (its world state's value).
enum GateState : ubyte
{
    whole = 1,
    damaged,
    destroyed,
}

/// What each gate is: its object, its world state, its events (`building` data 9 and 14) and what is said of it
/// (`broadcast_text`), and where its portal takes a defender, behind it.
struct GateFacts
{
    uint entry, state, damagedEvent, destroyedEvent, textDamaged, textDestroyed;
    Position behind;
}

/// ditto
immutable GateFacts[gateCount] gates = [
    {190_722, 3623, 19_041, 19_046, 29_297, 29_307, Position(1389.06f, 102.94f, 34.57f, 2.16f)},
    {190_727, 3638, 19_044, 19_049, 29_300, 29_304, Position(1043.52f, -87.85f, 87.2f, 2.97f)},
    {190_724, 3620, 19_040, 19_045, 29_296, 29_308, Position(1441.08f, -240.59f, 35.35f, 4.03f)},
    {190_726, 3617, 19_042, 19_047, 29_298, 29_306, Position(1227.89f, -235.46f, 60.11f, 3.4f)},
    {190_723, 3614, 19_043, 19_048, 29_299, 29_305, Position(1193.76f, 69.94f, 58.13f, 2.5f)},
    {192_549, 3849, 19_836, 19_837, 33_072, 33_073},
];

/// The graveyards that change hands, in the order of their events.
enum Yard : ubyte
{
    right, /// the east one
    left,  /// the west one
    center, /// the south one
}

/// What each graveyard is: its place (`WorldSafeLocs.dbc`), each side's flag and world state, and what is said as a
/// side takes it.
struct YardFacts
{
    uint graveyard;
    uint[2] flags, states, textTaken;
    uint textOpen; /// its goblin's (0: none)
}

/// ditto
immutable YardFacts[Yard.max + 1] yards = [
    {1347, [191_306, 191_305], [3636, 3632], [29_925, 29_928], 30_230},
    {1346, [191_308, 191_307], [3635, 3633], [29_926, 29_929], 30_229},
    {1348, [191_310, 191_309], [3637, 3634], [29_927, 29_930]},
];

/// The graveyards that do not: the attackers' on the beach, the defenders' last.
enum uint graveyardBeach = 1350, graveyardLast = 1349;

/// The events.
enum ubyte eventRound = 0, eventPortals = 1, eventYards = 6, eventShops = 9;

/// The relic, its event, the defenders' portals, and each side's two ships: the south one, the north one.
enum uint goRelic = 192_834, eventRelic = 22_097, goPortal = 192_819;
/// ditto
immutable uint[2][2] goShips = [[193_182, 193_185], [193_184, 193_183]];
/// Where the ships lie at anchor, and how they are turned; the Horde's lie deeper.
immutable Position[2] anchorages = [Position(2679.7f, -826.89f, 3.71f, 5.784f), Position(2574, 981.26f, 2.6f, 0.808f)];
/// ditto
immutable float[4][2] headings = [[0, 0, 1, 0.0002f], [0, 0, 1, 0.00001f]];
/// ditto
enum float hordeDraft = -3.75f;

/// The guns on the walls and the demolishers.
enum uint npcCannon = 27_894, npcDemolisher = 28_781, npcRigger = 29_260, npcRigspark = 29_262;
/// The factions of each side's guns, demolishers and objects.
immutable uint[2] siegeFactions = [1732, 1735];

/// On each ship's deck, the beach once they have landed, and where the defenders gather.
immutable Position[2] decks = [Position(2682.94f, -830.37f, 15, 2.895f), Position(2577, 980.26f, 15, 0.807f)];
/// ditto
enum Position landing = Position(1600.38f, -106.26f, 8.87f, 3.78f), keep = Position(1209.7f, -65.16f, 70.1f, 0);
/// Whoever is still out here when the battle begins has missed the landing.
enum float openSea = 1750;

/// World states: the clock (shown; its minutes, tens of seconds, seconds), who attacks, and the sides' tokens.
enum uint stateClock = 3564, stateMinutes = 3559, stateTens = 3560, stateSeconds = 3561;
/// ditto
immutable uint[2] attackStates = [4352, 4353], defenceTokens = [3630, 3631];
/// ditto
immutable uint[2][2] attackTokens = [[3627, 3626], [3628, 3629]];

/// The relic taken, by side; the first round over; the second's minute and half minute.
immutable uint[2] textRelicTaken = [28_944, 28_945];
/// ditto
enum uint textRoundOver = 28_989, textSecondMinute = 29_448, textSecondHalf = 29_449, textBegun = 28_844;

/// Sounds, by the attackers' side: a gate struck, broken; a graveyard taken.
immutable uint[2] soundStruck = [15_912, 15_911], soundBroken = [15_909, 15_910], soundYard = [8212, 8174];

/// "The round has ended": everyone stunned a moment, and the seaforium they carry gone.
enum uint spellEndOfRound = 52_459, spellRemoveSeaforium = 59_077;

/// A round's longest, the second round's countdown, and the ships' departure before the first.
enum Duration roundLength = 10.minutes, breakLength = 65.seconds, sailingTime = 60.seconds;

/// The scoreboard's own columns.
enum size_t scoreDemolishers = 0, scoreGates = 1;

/// Who won: `times` the rounds took, `first` who attacked in the first.
Winner strandWinner(const Duration[2] times, Side first) pure nothrow @nogc @safe
{
    if (times[0] == times[1])
        return Winner.none;
    return Battleground.winnerOf(times[0] < times[1] ? first : opposite(first));
}

/// Whether what lies behind some gates may be touched: the graveyards' flags behind the first two, the south one's
/// behind the next two besides, the relic behind them all.
bool wayOpen(const ref GateState[gateCount] gate, bool south, bool relic) pure nothrow @nogc @safe
{
    bool down(Gate g) { return gate[g] == GateState.destroyed; }

    if (!down(Gate.green) && !down(Gate.blue))
        return false;
    if ((south || relic) && !down(Gate.red) && !down(Gate.purple))
        return false;
    return !relic || (down(Gate.yellow) && down(Gate.ancient));
}

/// See the module documentation.
final class StrandRules : BattlegroundRules
{
    Side attackers;
    bool[2] demolisherLost;         /// whether a side lost one of its demolishers
    Side firstAttackers;
    ubyte round;          /// 0 and 1
    bool resting;         /// between the rounds
    Duration left;        /// of the round, or of the rest
    Duration[2] times = [roundLength, roundLength]; /// what each round took
    GateState[gateCount] gate = GateState.whole;
    ulong[2] ships;
    private
    {
        bool sailed, saidHalf;
        Duration sinceSweep;
    }

    override void transferState(ref BattlegroundState state)
    {
        state.transfer(attackers, firstAttackers, round, resting, left, times, gate, ships, sailed, saidHalf);
    }

    override void reset(Battleground copy)
    {
        import std.random : uniform;

        attackers = firstAttackers = sideOf(uniform(0, 2));
        left = roundLength;
        copy.setWorldState(stateClock, 0);
        prepare(copy);
    }

    override void countdown(Battleground copy, Duration until)
    {
        anchor(copy);
        if (until <= sailingTime)
            sail(copy);
        sweep(copy, 1.seconds);
    }

    override void started(Battleground copy)
    {
        begin(copy);
    }

    /// On a ship, or in the keep.
    override void playerArrived(Battleground copy, ulong guid)
    {
        anchor(copy);
        place(copy, guid, No.fresh);
    }

    override void tick(Battleground copy, Duration elapsed)
    {
        import dmangos.world.instances.bgqueue : BattlegroundStatus;

        if (copy.status != BattlegroundStatus.inProgress)
            return;
        left -= elapsed;
        sweep(copy, elapsed);
        if (resting)
        {
            if (left <= 30.seconds && !saidHalf)
            {
                saidHalf = true;
                copy.announce(textSecondHalf, ChatType.CHAT_MSG_BG_SYSTEM_NEUTRAL);
            }
            if (left > Duration.zero)
                return;
            copy.announce(textBegun, ChatType.CHAT_MSG_BG_SYSTEM_NEUTRAL);
            left = times[0]; // no longer than the first round took
            return begin(copy);
        }
        if (left <= Duration.zero)
            return roundOver(copy, taken: false);
        showClock(copy);
    }

    override bool eventHappened(Battleground copy, uint event, ulong player, ulong target)
    {
        import dmangos.world.instances.bgqueue : BattlegroundStatus;

        if (copy.status != BattlegroundStatus.inProgress || resting)
            return false;
        if (event == eventRelic)
        {
            auto m = player in copy.members;
            if (m !is null && m.team == attackers && copy.memberAlive(player)
                && wayOpen(gate, south: true, relic: true))
                roundOver(copy, taken: true);
            return true;
        }
        foreach (ubyte n, ref facts; gates)
            if (event == facts.damagedEvent || event == facts.destroyedEvent)
            {
                struck(copy, cast(Gate) n, event == facts.destroyedEvent, player);
                return true;
            }
        return false;
    }

    override bool objectUsed(Battleground copy, ulong who, GameObject go)
    {
        import dmangos.world.instances.bgqueue : BattlegroundStatus;

        auto m = who in copy.members;
        const entry = go.spawn.entry;
        if (entry == goPortal)
        {
            if (m !is null && m.team != attackers && copy.memberAlive(who))
                copy.move(who, behindNearest(go.position));
            return true;
        }
        foreach (ubyte n, ref yard; yards)
            if (entry == yard.flags[0] || entry == yard.flags[1])
            {
                if (m !is null && m.team == attackers && copy.status == BattlegroundStatus.inProgress && !resting
                    && copy.memberAlive(who) && entry != yard.flags[attackers]
                    && wayOpen(gate, south: n == Yard.center, relic: false))
                    take(copy, cast(Yard) n, who);
                return true;
            }
        return false;
    }

    static if (isWotlk)
        override bool achievementHolds(Battleground copy, uint criterion, ulong player)
        {
            import std.algorithm.searching : canFind;

            const m = player in copy.members;
            if (m is null)
                return false;
            if (criterion == 7626 || criterion == 7634) // "Not Even a Scratch"
                return !demolisherLost[m.team];
            if (criterion == 7636 || criterion == 7740) // "Defense of the Ancients": "without losing any walls"
                return m.team != attackers && !gate[].canFind(GateState.destroyed);
            return false;
        }

    override void creatureKilled(Battleground copy, uint entry, ulong killer)
    {
        if (entry == npcDemolisher)
            demolisherLost[attackers] = true;
        if (entry == npcDemolisher && killer in copy.members)
            copy.addScore(killer, scoreDemolishers);
    }

    /// Neither side ahead until a round is done: the one who holds the keep.
    override Winner prematureWinner(Battleground copy)
    {
        return Winner.none;
    }

    /// The winner a bonus honor unit, both two for the map.
    override void ending(Battleground copy, Winner winner)
    {
        if (winner == Winner.alliance)
            copy.rewardHonorToTeam(1, Side.alliance);
        else if (winner == Winner.horde)
            copy.rewardHonorToTeam(1, Side.horde);
        foreach (ubyte side; 0 .. 2)
            copy.rewardHonorToTeam(2, sideOf(side));
    }

private:
    /// Everything as a round of `attackers` begins: the gates whole, the graveyards the defenders'.
    void prepare(Battleground copy)
    {
        const defenders = opposite(attackers);
        gate[] = GateState.whole;
        foreach (ref facts; gates)
            copy.setWorldState(facts.state, GateState.whole);
        foreach (ubyte side; 0 .. 2)
        {
            copy.setWorldState(attackStates[side], side == attackers);
            copy.setWorldState(defenceTokens[side], side == defenders);
            foreach (token; attackTokens[side])
                copy.setWorldState(token, side == attackers);
        }
        copy.graveyardTeams[graveyardBeach] = link(attackers);
        copy.graveyardTeams[graveyardLast] = link(defenders);
        foreach (ubyte shop; 0 .. 2)
            copy.spawnEvent(cast(ubyte)(eventShops + shop), 0, No.spawn);
        copy.spawnEvent(eventRound, attackers, Yes.spawn);
        foreach (ubyte n; 0 .. gateCount - 1)
            copy.spawnEvent(cast(ubyte)(eventPortals + n), 0, Yes.spawn);
        foreach (ubyte n; 0 .. yards.length)
            hold(copy, n, defenders);
        foreach (ship; ships)
            if (ship)
                copy.removeObject(ship);
        ships[] = 0;
        sailed = saidHalf = false;
        sinceSweep = Duration.zero;
    }

    /// The flag, the spirit guide and the world states of graveyard `n`, `side`'s.
    void hold(Battleground copy, ubyte n, Side side)
    {
        copy.graveyardTeams[yards[n].graveyard] = link(side);
        copy.spawnEvent(cast(ubyte)(eventYards + n), side, Yes.spawn);
        foreach (ubyte k; 0 .. 2)
            copy.setWorldState(yards[n].states[k], k == side);
    }

    static uint link(Side side) pure nothrow @nogc @safe
    {
        return side == Side.alliance ? teamAllianceLink : teamHordeLink;
    }

    /// The attackers' ships at anchor, once the map is there.
    void anchor(Battleground copy)
    {
        foreach (i, ref ship; ships)
            if (!ship || (!sailed && copy.objectAt(ship) is null)) // (a battle taken up elsewhere: its ships anew)
            {
                Position at = anchorages[i];
                if (attackers == Side.horde)
                    at.z += hordeDraft;
                ship = copy.placeObject(goShips[attackers][i], at, headings[i]);
            }
    }

    void sail(Battleground copy)
    {
        if (sailed)
            return;
        sailed = true;
        foreach (ship; ships)
            copy.sail(ship);
    }

    void place(Battleground copy, ulong guid, Flag!"fresh" fresh)
    {
        import std.random : uniform;

        const m = guid in copy.members;
        if (m is null)
            return;
        copy.move(guid, m.team != attackers ? keep : sailed ? landing : decks[uniform(0, 2)], fresh);
    }

    /// The round begins: the clock runs, the demolishers on the beach may be had, and nobody is left at sea.
    void begin(Battleground copy)
    {
        resting = false;
        anchor(copy);
        sail(copy);
        copy.setWorldState(stateClock, 1);
        showClock(copy);
        sweep(copy, 1.seconds);
        static if (isWotlk) // (its relic against the clock: "Storm the Beach")
            battleEvent(copy, attackers == Side.alliance ? 23_748 : 21_702);
        foreach (guid, ref m; copy.members)
            if (m.team == attackers)
                if (auto who = copy.onlinePlayerOf(guid))
                    if (who.state.position.x > openSea)
                        copy.move(guid, landing);
    }

    void showClock(Battleground copy)
    {
        const whole = left > Duration.zero ? cast(uint) left.total!"seconds" : 0;
        copy.setWorldState(stateMinutes, whole / 60);
        copy.setWorldState(stateTens, whole % 60 / 10);
        copy.setWorldState(stateSeconds, whole % 10);
    }

    /// `g` struck hard, or `broken`.
    void struck(Battleground copy, Gate g, bool broken, ulong by)
    {
        if (gate[g] == GateState.destroyed || (!broken && gate[g] == GateState.damaged))
            return;
        gate[g] = broken ? GateState.destroyed : GateState.damaged;
        copy.setWorldState(gates[g].state, gate[g]);
        copy.announce(broken ? gates[g].textDestroyed : gates[g].textDamaged, ChatType.CHAT_MSG_BG_SYSTEM_NEUTRAL, by);
        copy.playSound((broken ? soundBroken : soundStruck)[attackers]);
        if (!broken)
            return;
        if (g != Gate.ancient)
            copy.spawnEvent(cast(ubyte)(eventPortals + g), 0, No.spawn);
        if (by in copy.members)
        {
            copy.addScore(by, scoreGates);
            // The first of each pair of gates is worth honor, the second opens nothing more.
            static immutable Gate[gateCount] pair = [Gate.blue, Gate.yellow, Gate.green, Gate.purple, Gate.red,
                Gate.ancient];
            if (pair[g] == g || gate[pair[g]] != GateState.destroyed)
                copy.rewardHonorTo(by, 1);
        }
        sweep(copy, 1.seconds);
    }

    /// `who` takes graveyard `yard` for the attackers; its goblin opens.
    void take(Battleground copy, Yard yard, ulong who)
    {
        hold(copy, yard, attackers);
        copy.announce(yards[yard].textTaken[attackers], ChatType.CHAT_MSG_BG_SYSTEM_NEUTRAL, who);
        copy.playSound(soundYard[attackers]);
        if (yards[yard].textOpen)
        {
            copy.spawnEvent(cast(ubyte)(eventShops + yard), 0, Yes.spawn);
            copy.announce(yards[yard].textOpen, ChatType.CHAT_MSG_BG_SYSTEM_NEUTRAL);
        }
        sweep(copy, 1.seconds);
    }

    /// The round ends: the relic `taken`, or its time gone. The sides change places, or it is over.
    void roundOver(Battleground copy, bool taken)
    {
        times[round] = taken ? (round ? times[0] : roundLength) - left : roundLength;
        copy.setWorldState(stateClock, 0);
        static if (isWotlk)
            if (taken)
                relicTaken(copy, attackers);
        if (taken)
            copy.announce(textRelicTaken[attackers], attackers == Side.alliance
                ? ChatType.CHAT_MSG_BG_SYSTEM_ALLIANCE : ChatType.CHAT_MSG_BG_SYSTEM_HORDE);
        foreach (ubyte side; 0 .. 2)
        {
            copy.castOnTeam(spellRemoveSeaforium, sideOf(side));
            copy.castOnTeam(spellEndOfRound, sideOf(side));
        }
        if (round)
            return copy.end(strandWinner(times, firstAttackers));
        round = 1;
        resting = true;
        left = breakLength;
        attackers = opposite(attackers);
        prepare(copy);
        // (the ships wait for nobody now: they are at the beach)
        anchor(copy);
        sail(copy);
        foreach (guid; copy.members.keys)
            place(copy, guid, Yes.fresh);
        copy.announce(textRoundOver, ChatType.CHAT_MSG_BG_SYSTEM_NEUTRAL);
        copy.announce(textSecondMinute, ChatType.CHAT_MSG_BG_SYSTEM_NEUTRAL);
        copy.objectiveChanged();
    }

    /// Each second: every gun, demolisher and object its side's (one that came back has its template's faction); the
    /// demolishers on the beach nobody's before the battle; the flags and the relic to be touched once the way is open.
    void sweep(Battleground copy, Duration elapsed)
    {
        import dmangos.world.core.defines : UnitFlags;
        import dmangos.world.instances.bgqueue : BattlegroundStatus;

        sinceSweep += elapsed;
        if (sinceSweep < 1.seconds)
            return;
        sinceSweep = Duration.zero;
        const waiting = resting || copy.status != BattlegroundStatus.inProgress;
        const ours = siegeFactions[attackers], theirs = siegeFactions[opposite(attackers)];
        copy.refit((Creature c) {
            const entry = c.template_.entry;
            if ((entry != npcCannon && entry != npcDemolisher) || driven(c))
                return false;
            const faction = entry == npcDemolisher ? ours : theirs;
            const flags = c.values.unitFlags, held = UnitFlags.spawning | UnitFlags.uninteractible;
            const want = entry == npcDemolisher && waiting ? flags | held : flags & ~held;
            return c.values.setSide(want, faction);
        }, (GameObject go) {
            const entry = go.spawn.entry;
            uint faction;
            bool touched = true, open;
            if (entry == goPortal)
                faction = theirs, touched = false;
            else if (entry == goRelic)
                faction = ours, open = wayOpen(gate, south: true, relic: true);
            else if (entry == goSeaforium)
                faction = ours, touched = false;
            else
            {
                foreach (n, ref yard; yards)
                    if (entry == yard.flags[0] || entry == yard.flags[1])
                        faction = ours, open = wayOpen(gate, south: n == Yard.center, relic: false);
                if (!faction)
                    return false;
            }
            const changed = touched && setSelectable(go, open);
            return go.values.setObjectFaction(faction) || changed;
        });
    }

    /// Where the portal of the gate nearest to `at` leads.
    static Position behindNearest(Position at) pure nothrow @nogc @safe
    {
        Position best = keep;
        float near = float.max;
        foreach (ref facts; gates[0 .. Gate.ancient])
        {
            const d = (facts.behind.x - at.x) ^^ 2 + (facts.behind.y - at.y) ^^ 2;
            if (d < near)
            {
                near = d;
                best = facts.behind;
            }
        }
        return best;
    }
}

/// The seaforium heaps.
enum uint goSeaforium = 190_753;

/// Whether someone sits in `c`.
package bool driven(const Creature c) pure nothrow @nogc @safe
{
    if (c.seating !is null)
        foreach (passenger; c.seating.passengers)
            if (passenger)
                return true;
    return false;
}

unittest
{
    assert(strandWinner([4.minutes, 4.minutes + 1.seconds], Side.alliance) == Winner.alliance, "the first was faster");
    assert(strandWinner([4.minutes, 3.minutes], Side.alliance) == Winner.horde);
    assert(strandWinner([roundLength, 9.minutes], Side.horde) == Winner.alliance, "only the second took it");
    assert(strandWinner([roundLength, roundLength], Side.horde) == Winner.none, "neither took it");

    GateState[gateCount] gate = GateState.whole;
    assert(!wayOpen(gate, south: false, relic: false));
    gate[Gate.blue] = GateState.destroyed;
    assert(wayOpen(gate, south: false, relic: false) && !wayOpen(gate, south: true, relic: false));
    gate[Gate.purple] = GateState.destroyed;
    assert(wayOpen(gate, south: true, relic: false) && !wayOpen(gate, south: true, relic: true));
    gate[Gate.yellow] = GateState.destroyed;
    assert(!wayOpen(gate, south: true, relic: true), "the chamber still stands");
    gate[Gate.ancient] = GateState.destroyed;
    assert(wayOpen(gate, south: true, relic: true));
}
