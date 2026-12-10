/**
 * 3.3.5a's Lake Wintergrasp: a battle for its keep, fought in the open world every two and a half hours.
 *
 * $(B The clock.) One side holds the keep (`defender`). Two and a half hours after a battle ends the next begins, and
 * lasts thirty minutes (warcraft.wiki.gg "Wintergrasp": "Every 2 hours 30 minutes"; "defend Wintergrasp Keep for 30
 * minutes"); if the defenders hold it that long, they keep it. The state outlives a restart (the character
 * database's `world_state` row `wintergraspSaveId`): the times are Unix times.
 *
 * $(B The queue.) Fifteen minutes before a battle the queue opens (patch 3.2.0: "Queuing will begin 15 minutes before
 * each battle"): those of level 75 or more ("Level 75 is required to queue") in the zone are asked to join it, and
 * anyone may ask (the battlemasters, the frame). It takes 120 of each side ("up to 120 players from each faction").
 * When the battle begins, those queued are asked in (20 seconds to answer, as TrinityCore has it), and taken to their
 * side's camp if elsewhere; anyone else in the zone is put out ("Any players in the zone who have not been chosen
 * from the queue will be teleported out when the battle begins"), as is anyone who comes in during the battle
 * unasked. At its end those who fought are rewarded: Wintergrasp Victory (56902) or Defeat (58494), each honor and a
 * Wintergrasp Mark of Honor (3.3.5a Spell.dbc).
 *
 * $(B What it shows.) The zone's frame (WorldStateUI.dbc, area 4197): between battles "Next Battle" (a countdown to
 * world state 4354's Unix time) and who holds it (3802 the Horde, 3803 the Alliance: shown when 1); in battle "Time
 * Remaining" (to 3781's) and each side's vehicles. The holders' side has Essence of Wintergrasp in Northrend between
 * battles: data, a condition on those world states (tools/world/import-trinity.py `essence_of_wintergrasp`), as is
 * the Vault of Archavon's door.
 *
 * Its state is part of world PvP's (`dmangos.world.events.worldpvp`): one truth in a cluster, moved by its service,
 * told to every node. This module is its rules; the nodes' part (the packets, the teleports) is the follower's.
 * Not yet: the keep's walls and towers, the workshops and their vehicles, the Titan Relic (so the attackers cannot
 * yet win), ranks and Tenacity.
 */
module dmangos.world.events.wintergrasp;

import dmangos.world.events.worldpvp : PvpTeam;

/// The zone, and its map (Northrend).
enum uint zoneWintergrasp = 4197, mapNorthrend = 571;
/// The battle's id in the battlefield manager's messages (the client only hands it back).
enum uint wintergraspBattle = 1;
/// Who may queue, and how many of each side.
enum uint wintergraspLevel = 75, wintergraspSideCap = 120;
/// The battle's length, the peace between, the queue's lead, the time to answer an invitation in: in seconds.
enum long battleSeconds = 30 * 60, peaceSeconds = 150 * 60, queueLead = 15 * 60, entrySeconds = 20;
/// The character database's `world_state` row it is saved in.
enum uint wintergraspSaveId = 4;
/// The spells at the end of a battle: for those who fought on the winning side, and the losing.
enum uint spellWintergraspVictory = 56902, spellWintergraspDefeat = 58494;

/// Its world states (WorldStateUI.dbc).
enum WintergraspWorldState : uint
{
    battleShown = 3710,      /// the battle's rows
    battleEnds = 3781,       /// ... its end (Unix time)
    hordeVehicles = 3490,    /// ... the Horde's vehicles, and how many it may have
    hordeVehicleCap = 3491,
    allianceVehicles = 3680, /// ... the Alliance's
    allianceVehicleCap = 3681,
    peaceShown = 3801,       /// the next battle's row
    nextBattle = 4354,       /// ... its start (Unix time)
    hordeHolds = 3802,       /// held by the Horde (between battles)
    allianceHolds = 3803,    /// held by the Alliance (ditto)
}

/// Where those put out go: Icecrown, just north of the lake (TrinityCore's `KickPosition`; warcraft.wiki.gg: "a
/// 'safe' area of Icecrown just north of Wintergrasp").
immutable float[4] ejectedTo = [5728.117f, 2714.346f, 697.733f, 0];
/// Where those who join from elsewhere go: the defenders into the keep; the attackers to their camp, the Horde's
/// north and the Alliance's south (TrinityCore's `OnPlayerJoinWar`).
immutable float[4] defendersEnter = [5345, 2842, 410, 3.14f];
immutable float[4][2] attackersEnter = [[5101.284f, 2186.564f, 373.549f, 3.812f], // the Alliance's
    [5025.857f, 3674.629f, 362.737f, 4.135f]];                                     // the Horde's

/// How a queue request went.
enum Queued : ubyte
{
    yes,     /// queued now, or already
    full,    /// its side has 120
    closed,  /// no battle soon
}

/// Wintergrasp's state: part of world PvP's, so plain data.
struct WintergraspState
{
    PvpTeam defender;    /// who holds the keep
    bool battling;       /// a battle is under way
    bool queueing;       /// ... or about to be: the queue is open
    long until;          /// when the battle ends (battling), else when the next begins (Unix time; 0: not yet set)
    uint battle;         /// the battle to come or under way, counted (what an invitation is for)
    ulong[][2] queued;   /// by side: queued for it (once it begins: in it, or asked in)

    /// A copy of its own (its queues too).
    WintergraspState dup() const pure nothrow @safe
    {
        WintergraspState copy = {defender, battling, queueing, until, battle, [queued[0].dup, queued[1].dup]};
        return copy;
    }

    /// The clock at `now` (Unix time): the queue opens, a battle begins, or one ends held by its defenders; whether
    /// it changed. The first time it sets the clock: the first battle two and a half hours on.
    bool advance(long now) pure nothrow @safe
    {
        if (!until)
        {
            until = now + peaceSeconds;
            battle = 1;
            return true;
        }
        if (!battling && !queueing && now >= until - queueLead && now < until)
            return queueing = true;
        if (now < until)
            return false;
        if (battling)
            finish(defender, now);
        else
        {
            battling = queueing = true;
            until = now + battleSeconds;
        }
        return true;
    }

    /// The battle ends at `now`, won by `winner`: it holds the keep, and the next battle is two and a half hours on.
    void finish(PvpTeam winner, long now) pure nothrow @safe
    {
        defender = winner;
        battling = queueing = false;
        until = now + peaceSeconds;
        ++battle;
        queued = [null, null];
    }

    /// `guid` of `team` asks to queue.
    Queued join(ulong guid, PvpTeam team) pure nothrow @safe
    {
        PvpTeam side;
        if (isQueued(guid, side))
            return Queued.yes;
        if (!queueing)
            return Queued.closed;
        if (queued[team].length >= wintergraspSideCap)
            return Queued.full;
        queued[team] ~= guid;
        return Queued.yes;
    }

    /// `guid` leaves the queue (or the battle); whether it was in it.
    bool leave(ulong guid) pure nothrow @safe
    {
        foreach (ref side; queued)
            foreach (i, g; side)
                if (g == guid)
                {
                    side = side[0 .. i] ~ side[i + 1 .. $];
                    return true;
                }
        return false;
    }

    /// Whether `guid` is queued (or in the battle), and on which side.
    bool isQueued(ulong guid, out PvpTeam team) const pure nothrow @nogc @safe
    {
        foreach (t, ref side; queued)
            foreach (g; side)
                if (g == guid)
                {
                    team = cast(PvpTeam) t;
                    return true;
                }
        return false;
    }

    /// Its world states, as the zone's frame shows them.
    uint[2][] worldStates() const pure nothrow @safe
    {
        alias S = WintergraspWorldState;
        const time = cast(uint) until;
        return [[S.battleShown, battling], [S.battleEnds, battling ? time : 0],
            [S.hordeVehicles, 0], [S.hordeVehicleCap, 0], [S.allianceVehicles, 0], [S.allianceVehicleCap, 0],
            [S.peaceShown, !battling && until], [S.nextBattle, battling ? 0 : time],
            [S.hordeHolds, !battling && until && defender == PvpTeam.horde],
            [S.allianceHolds, !battling && until && defender == PvpTeam.alliance]];
    }

    /// World state `id`'s value, if it is one of these (anywhere in Northrend: conditions read who holds it).
    bool worldState(uint id, out uint value) const pure nothrow @safe
    {
        foreach (field; worldStates())
            if (field[0] == id)
            {
                value = field[1];
                return true;
            }
        return false;
    }
}

unittest
{
    WintergraspState s;
    assert(s.advance(1000) && s.until == 1000 + peaceSeconds && !s.queueing && s.battle == 1);
    assert(s.join(7, PvpTeam.horde) == Queued.closed);
    assert(!s.advance(1000 + peaceSeconds - queueLead - 1));
    assert(s.advance(1000 + peaceSeconds - queueLead) && s.queueing && !s.battling);
    assert(s.join(7, PvpTeam.horde) == Queued.yes && s.join(7, PvpTeam.horde) == Queued.yes);
    foreach (ulong guid; 100 .. 100 + wintergraspSideCap)
        s.join(guid, PvpTeam.alliance);
    assert(s.join(99, PvpTeam.alliance) == Queued.full && s.queued[PvpTeam.horde] == [7]);
    uint value;
    assert(s.worldState(WintergraspWorldState.allianceHolds, value) && value == 1);
    // The battle: thirty minutes; the defenders hold the keep when it is over, and the queue empties.
    assert(s.advance(1000 + peaceSeconds) && s.battling && s.until == 1000 + peaceSeconds + battleSeconds);
    assert(s.worldState(WintergraspWorldState.allianceHolds, value) && value == 0);
    assert(s.worldState(WintergraspWorldState.battleEnds, value) && value == s.until);
    PvpTeam side;
    assert(s.leave(7) && !s.isQueued(7, side) && s.isQueued(100, side) && side == PvpTeam.alliance);
    assert(s.advance(s.until) && !s.battling && s.defender == PvpTeam.alliance && s.battle == 2);
    assert(s.queued[PvpTeam.alliance].length == 0);
    s.finish(PvpTeam.horde, 5000);
    assert(s.worldState(WintergraspWorldState.hordeHolds, value) && value == 1 && s.until == 5000 + peaceSeconds);
}
