/**
 * The Isle of Conquest's rules (3.3.5a; patch 3.2.0): two keeps, 40 a side.
 *
 * Each side has 300 reinforcements and loses one with each of its dead; the side without any loses, and so does the
 * side whose commander dies. Three gates close each keep, opened for the sortie and broken by siege weapons, bombs or
 * guns; one broken opens the way to the commander and lets the keep's own graveyard be taken. Five bases lie between
 * the keeps: a flag clicked is contested for a minute, then held; the side that held it before may click it back.
 * The refinery and the quarry each give a reinforcement and a little honor every 45 seconds, and 15% siege damage;
 * the docks glaive throwers and catapults, the workshop demolishers, a siege engine and seaforium, the hangar the
 * side's gunship, which flies its round over the enemy's keep (Warcraft Wiki "Isle of Conquest"; the world states,
 * places, texts and times are TrinityCore 3.3.5's `BattlegroundIC`, the gunships' rounds `TaxiPathNode.dbc`'s).
 *
 * The map's battleground events: each base's flag and spirit guide (0 to 6, `NodeState`), and by side the docks'
 * engines (7), the workshop's (8) and its bombs (9), and the hangar's portals and captain (11); the gates' open leaves
 * (10); the commanders (12 the Alliance's, 13 the Horde's).
 */
module dmangos.world.instances.isleofconquest;

import core.time : Duration, minutes, seconds;
import std.typecons : No, Yes;

import dmangos.clientversion : isWotlk;
import dmangos.world.core.map : MapObject;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.instances.battleground;
import dmangos.world.instances.battlegroundstate : BattlegroundState;
import dmangos.world.instances.strand : driven, siegeFactions;
import dmangos.world.objects.buildings : BuildingState, setSelectable;
import dmangos.world.objects.gameobject : GameObject, goStateActive;
import dmangos.world.objects.instancefleet : InstanceVessel;
import dmangos.world.objects.movement : Position;
import dmangos.world.session.opcodes : ChatType;

/// The bases, in the order of their events.
enum Node : ubyte
{
    refinery,
    quarry,
    docks,
    hangar,
    workshop,
    allianceKeep,
    hordeKeep,
}

/// How many bases.
enum size_t nodeCount = Node.max + 1;

/// A base's flag (its event's second number).
enum NodeState : ubyte
{
    neutral,
    contestedAlliance,
    contestedHorde,
    heldAlliance,
    heldHorde,
}

/// What each base is: its graveyard (0: none), its flags and world states by `NodeState`, and what is said as it is
/// assaulted, defended, and taken by each side (`broadcast_text`).
struct NodeFacts
{
    uint graveyard;
    uint[5] flags, states;
    uint textAssaulted, textDefended;
    uint[2] textTaken;
}

/// ditto
immutable NodeFacts[nodeCount] nodes = [
    {0, [195_343, 195_340, 195_342, 195_339, 195_341], [4311, 4315, 4312, 4314, 4313], 35_377, 35_378,
        [35_379, 35_380]},
    {0, [195_338, 195_335, 195_337, 195_334, 195_336], [4306, 4310, 4307, 4309, 4308], 35_373, 35_374,
        [35_375, 35_376]},
    {1480, [195_157, 195_154, 195_156, 195_153, 195_155], [4301, 4305, 4302, 4304, 4303], 35_365, 35_366,
        [35_367, 35_368]},
    {1481, [195_158, 195_144, 195_145, 195_132, 195_130], [4296, 4300, 4297, 4299, 4298], 35_369, 35_370,
        [35_371, 35_372]},
    {1482, [195_133, 195_150, 195_152, 195_149, 195_151], [4294, 4228, 4293, 4229, 4230], 35_278, 35_286,
        [35_279, 35_280]},
    {1485, [0, 195_397, 195_399, 195_396, 195_398], [4341, 4342, 4343, 4339, 4340], 35_461, 35_459, [35_463, 35_466]},
    {1486, [0, 195_392, 195_394, 195_391, 195_393], [4346, 4347, 4348, 4344, 4345], 35_462, 35_460, [35_464, 35_465]},
];

/// Where a side without a graveyard wakes.
immutable uint[2] lastGraveyards = [1483, 1484];

/// A keep's gate: its object, its event as it breaks, its world states closed and broken, and what is said of it.
struct KeepGate
{
    uint entry, event, stateClosed, stateBroken, text;
}

/// Each keep's gates: front, west, east.
immutable KeepGate[3][2] keepGates = [
    [{195_700, 22_080, 4328, 4323, 35_410}, {195_699, 22_082, 4327, 4324, 35_412},
        {195_698, 22_078, 4326, 4325, 35_414}],
    [{195_494, 22_079, 4317, 4322, 35_409}, {195_496, 22_081, 4318, 4321, 35_411},
        {195_495, 22_083, 4319, 4320, 35_413}],
];

/// The events after the bases' own.
enum ubyte eventDockEngines = 7, eventWorkshopEngines = 8, eventBombs = 9, eventGateLeaves = 10, eventHangar = 11,
    eventCommanders = 12;

/// The commanders and the portcullises, by whose keep.
immutable uint[2] npcCommanders = [34_924, 34_922], goPortcullises = [195_452, 195_223];
/// The engines of war: the docks' and the workshop's, the keeps' guns, the gunships' guns by side.
enum uint npcDemolisher = 34_775, npcCatapult = 34_793, npcKeepCannon = 34_944;
/// ditto
immutable uint[2] npcGlaiveThrowers = [34_802, 35_273], npcSiegeEngines = [34_776, 35_069],
    npcGunshipCannons = [34_929, 34_935];

/// The gunships, their berth's event (`TaxiPathNode.dbc`), and where on the deck the hangar's portals lead.
immutable uint[2] goGunships = [195_121, 195_276], gunshipBerths = [22_011, 22_014];
/// ditto
immutable Position[2] deckPlaces = [Position(11.7f, 0.03f, 20.62f, 3.21f), Position(7.31f, -0.1f, 34.51f, 3.16f)];
/// The hangar's portals by side, and the keeps' teleporters and their glow.
immutable uint[2] goHangarPortals = [195_320, 195_326];

/// The refinery's and the quarry's siege damage, the gunship's parachute, an engine of war destroyed, and inside a keep
/// whose gates all stand.
immutable uint[2] spellHoldings = [68_719, 68_720];
/// ditto
enum uint spellGunshipParachute = 66_656, spellParachute = 66_657, spellEngineDestroyed = 68_357, spellBackDoor = 68_502;
/// Inside the Alliance's keep, and the Horde's.
immutable uint[2] triggersInside = [5555, 5535];

/// World states: the reinforcements (shown), and each side's.
immutable uint[2] stateShown = [4221, 4222], stateReinforcements = [4226, 4227];

/// How long a flag is contested; how often the refinery and the quarry pay; how long the gates stand open; how long
/// the siege engine is built.
enum Duration contestedTime = 1.minutes, holdingTime = 45.seconds, sortieTime = 20.seconds, buildTime = 3.minutes;

/// Each side's reinforcements; and how many payments of the refinery or the quarry (12 honor at level 80) are a bonus
/// honor unit; the commander's death in those units (500).
enum uint reinforcementsAtStart = 300, paymentsToAUnit = 10, honorCommander = 4;

/// The scoreboard's own columns.
enum size_t scoreAssaulted = 0, scoreDefended = 1;

/// The side a flag shows; `holds`: past contest.
bool flagSide(NodeState state, out Side side, out bool holds) pure nothrow @nogc @safe
{
    if (state == NodeState.neutral)
        return false;
    side = state == NodeState.contestedAlliance || state == NodeState.heldAlliance ? Side.alliance : Side.horde;
    holds = state >= NodeState.heldAlliance;
    return true;
}

/// What `clicker` makes of a flag in `state` that `before` held before its contest (`defended`: taken back); the same
/// state if it is its own side's.
NodeState clicked(NodeState state, NodeState before, Side clicker, out bool defended) pure nothrow @nogc @safe
{
    Side shown;
    bool holds;
    if (flagSide(state, shown, holds) && shown == clicker)
        return state;
    const held = cast(NodeState)(NodeState.heldAlliance + clicker);
    defended = !holds && state != NodeState.neutral && before == held;
    return defended ? held : cast(NodeState)(NodeState.contestedAlliance + clicker);
}

/// See the module documentation.
final class IsleRules : BattlegroundRules
{
    NodeState[nodeCount] node;
    NodeState[nodeCount] heldBefore; /// as its contest began
    Duration[nodeCount] contested;   /// what is left of it
    int[2] reinforcements;
    bool[3][2] broken;               /// the keeps' gates
    private
    {
        bool gatesShut;
        Duration fought, sinceSweep, untilPaid = holdingTime;
        Duration[2] built;           // the workshop's siege engine
        uint[2] payments;
        InstanceVessel[2] gunships;  // (built again where the battle is taken up)
    }

    override void transferState(ref BattlegroundState state)
    {
        state.transfer(node, heldBefore, contested, reinforcements, broken, gatesShut, fought, sinceSweep, untilPaid,
            built, payments);
    }

    override void reset(Battleground copy)
    {
        node[Node.allianceKeep] = NodeState.heldAlliance;
        node[Node.hordeKeep] = NodeState.heldHorde;
        foreach (ubyte side; 0 .. 2)
        {
            reinforcements[side] = reinforcementsAtStart;
            copy.setWorldState(stateShown[side], 1);
            copy.setWorldState(stateReinforcements[side], reinforcementsAtStart);
            foreach (ref gate; keepGates[side])
            {
                copy.setWorldState(gate.stateClosed, 1);
                copy.setWorldState(gate.stateBroken, 0);
            }
        }
        foreach (ubyte n; 0 .. nodeCount)
            show(copy, n);
        copy.spawnEvent(eventGateLeaves, 0, Yes.spawn);
        graveyards(copy);
    }

    override void countdown(Battleground copy, Duration left)
    {
        sweep(copy, 1.seconds);
    }

    override void started(Battleground copy)
    {
        sweep(copy, 1.seconds);
    }

    override void tick(Battleground copy, Duration elapsed)
    {
        import dmangos.world.instances.bgqueue : BattlegroundStatus;

        if (copy.status != BattlegroundStatus.inProgress)
            return;
        fought += elapsed;
        if (!gatesShut && fought >= sortieTime)
        {
            gatesShut = true;
            copy.spawnEvent(eventGateLeaves, 0, No.spawn);
        }
        foreach (ubyte n; 0 .. nodeCount)
        {
            Side side;
            bool holds;
            if (!flagSide(node[n], side, holds) || holds)
                continue;
            contested[n] -= elapsed;
            if (contested[n] <= Duration.zero)
                taken(copy, n, side);
        }
        untilPaid -= elapsed;
        if (untilPaid <= Duration.zero)
        {
            untilPaid += holdingTime;
            pay(copy);
        }
        built[] += elapsed;
        fly(copy);
        parachutes(copy);
        sweep(copy, elapsed);
    }

    static if (isWotlk)
        override bool achievementHolds(Battleground copy, uint criterion, ulong player)
        {
            const m = player in copy.members;
            if (m is null)
                return false;
            const side = cast(ubyte) m.team;
            if (criterion == 12_060 || criterion == 12_061) // "Resource Glut"
                return holds(Node.refinery, side) && holds(Node.quarry, side);
            if (criterion < 12_062 || criterion > 12_065) // "Mine"
                return false;
            foreach (ubyte n; Node.refinery .. Node.allianceKeep)
                if (!holds(n, side))
                    return false;
            return true;
        }

    override void playerKilled(Battleground copy, ulong victim, ulong killer)
    {
        import dmangos.world.instances.bgqueue : BattlegroundStatus;

        const m = victim in copy.members;
        if (m is null || copy.status != BattlegroundStatus.inProgress)
            return;
        reinforcements[m.team] -= 1;
        copy.setWorldState(stateReinforcements[m.team], reinforcements[m.team]);
        if (reinforcements[m.team] < 1)
            copy.end(Battleground.winnerOf(opposite(m.team)));
    }

    override void creatureKilled(Battleground copy, uint entry, ulong killer)
    {
        import dmangos.world.instances.bgqueue : BattlegroundStatus;

        if (copy.status != BattlegroundStatus.inProgress)
            return;
        foreach (ubyte side, commander; npcCommanders)
            if (entry == commander)
            {
                const victor = opposite(sideOf(side));
                copy.rewardHonorToTeam(honorCommander, victor);
                return copy.end(Battleground.winnerOf(victor));
            }
        if (engineOfWar(entry))
            if (auto who = copy.participant(killer))
                who.battlegroundCast(spellEngineDestroyed);
    }

    override bool objectUsed(Battleground copy, ulong who, GameObject go)
    {
        import dmangos.world.instances.bgqueue : BattlegroundStatus;

        auto m = who in copy.members;
        const entry = go.spawn.entry;
        const able = m !is null && copy.status == BattlegroundStatus.inProgress && copy.memberAlive(who);
        foreach (ubyte side, portal; goHangarPortals)
            if (entry == portal)
            {
                if (able && m.team == side)
                    board(copy, who, sideOf(side));
                return true;
            }
        foreach (ubyte n, ref facts; nodes)
            foreach (flag; facts.flags)
                if (flag && entry == flag)
                {
                    if (able && entry == facts.flags[node[n]] && reachable(n))
                        click(copy, n, who, m.team);
                    return true;
                }
        return false;
    }

    override bool eventHappened(Battleground copy, uint event, ulong player, ulong target)
    {
        import dmangos.world.instances.bgqueue : BattlegroundStatus;

        foreach (ubyte side, ref keep; keepGates)
            foreach (i, ref gate; keep)
                if (event == gate.event)
                {
                    if (copy.status == BattlegroundStatus.inProgress && !broken[side][i])
                    {
                        broken[side][i] = true;
                        copy.setWorldState(gate.stateClosed, 0);
                        copy.setWorldState(gate.stateBroken, 1);
                        copy.announce(gate.text, chatOf(opposite(sideOf(side))), player);
                        copy.spawnEvent(cast(ubyte)(eventCommanders + side), 0, Yes.spawn);
                        sweep(copy, 1.seconds);
                        copy.objectiveChanged();
                    }
                    return true;
                }
        return false;
    }

    /// "Back Door Job": into the enemy's keep while its gates stand.
    override bool areaTrigger(Battleground copy, ulong who, uint trigger)
    {
        import dmangos.world.instances.bgqueue : BattlegroundStatus;

        const m = who in copy.members;
        foreach (ubyte side, inside; triggersInside)
            if (trigger == inside)
            {
                if (m !is null && m.team != side && copy.status == BattlegroundStatus.inProgress && !open(side))
                    if (auto intruder = copy.participant(who))
                        intruder.battlegroundCast(spellBackDoor);
                return true;
            }
        return false;
    }

    /// An engine of war driven away stays its driver's.
    override bool spares(Battleground copy, MapObject o)
    {
        auto c = cast(Creature) o;
        return c !is null && engineOfWar(c.template_.entry) && driven(c);
    }

private:
    static ChatType chatOf(Side side) pure nothrow @nogc @safe
    {
        return side == Side.alliance ? ChatType.CHAT_MSG_BG_SYSTEM_ALLIANCE : ChatType.CHAT_MSG_BG_SYSTEM_HORDE;
    }

    static bool engineOfWar(uint entry) pure nothrow @nogc @safe
    {
        return entry == npcDemolisher || entry == npcCatapult || entry == npcGlaiveThrowers[0]
            || entry == npcGlaiveThrowers[1] || entry == npcSiegeEngines[0] || entry == npcSiegeEngines[1];
    }

    /// Whether a gate of `side`'s keep is broken.
    bool open(ubyte side) const pure nothrow @nogc @safe
    {
        return broken[side][0] || broken[side][1] || broken[side][2];
    }

    /// Whether the flag of `n` may be clicked: a keep's only once a gate of it is broken.
    bool reachable(ubyte n) const pure nothrow @nogc @safe
    {
        return n < Node.allianceKeep || open(cast(ubyte)(n - Node.allianceKeep));
    }

    bool holds(ubyte n, ubyte side) const pure nothrow @nogc @safe
    {
        return node[n] == NodeState.heldAlliance + side;
    }

    void show(Battleground copy, ubyte n)
    {
        copy.spawnEvent(n, node[n], Yes.spawn);
        foreach (i, state; nodes[n].states)
            copy.setWorldState(state, i == node[n]);
    }

    /// Each held graveyard its side's; a side without one wakes in its last.
    void graveyards(Battleground copy)
    {
        static immutable uint[2] links = [teamAllianceLink, teamHordeLink];
        bool[2] has;
        foreach (ubyte n, ref facts; nodes)
        {
            if (!facts.graveyard)
                continue;
            uint link = teamInvalidLink;
            foreach (ubyte side; 0 .. 2)
                if (holds(n, side))
                {
                    link = links[side];
                    has[side] = true;
                }
            copy.graveyardTeams[facts.graveyard] = link;
        }
        foreach (ubyte side; 0 .. 2)
            copy.graveyardTeams[lastGraveyards[side]] = has[side] ? teamInvalidLink : links[side];
    }

    void click(Battleground copy, ubyte n, ulong who, Side team)
    {
        bool defended;
        const next = clicked(node[n], heldBefore[n], team, defended);
        if (next == node[n])
            return;
        if (!defended && (node[n] == NodeState.neutral || node[n] >= NodeState.heldAlliance))
            heldBefore[n] = node[n];
        const was = node[n];
        node[n] = next;
        contested[n] = defended ? Duration.zero : contestedTime;
        show(copy, n);
        graveyards(copy);
        copy.addScore(who, defended ? scoreDefended : scoreAssaulted);
        copy.announce(defended ? nodes[n].textDefended : nodes[n].textAssaulted, chatOf(team), who);
        if (defended)
            gained(copy, n, team);
        else if (was >= NodeState.heldAlliance)
            lost(copy, n, opposite(team));
        sweep(copy, 1.seconds);
        copy.objectiveChanged();
    }

    /// `n` contested long enough: `side`'s.
    void taken(Battleground copy, ubyte n, Side side)
    {
        node[n] = cast(NodeState)(NodeState.heldAlliance + side);
        contested[n] = Duration.zero;
        show(copy, n);
        graveyards(copy);
        copy.announce(nodes[n].textTaken[side], chatOf(side));
        gained(copy, n, side);
        sweep(copy, 1.seconds);
        copy.objectiveChanged();
    }

    /// What `n` gives `side`.
    void gained(Battleground copy, ubyte n, Side side)
    {
        switch (n)
        {
        case Node.docks:
            copy.spawnEvent(eventDockEngines, side, Yes.spawn);
            break;
        case Node.workshop:
            if (copy.activeEvents.get(eventWorkshopEngines, eventNone) != side)
                built[side] = Duration.zero;
            copy.spawnEvent(eventWorkshopEngines, side, Yes.spawn);
            copy.spawnEvent(eventBombs, side, Yes.spawn);
            break;
        case Node.hangar:
            copy.spawnEvent(eventHangar, side, Yes.spawn);
            break;
        default:
        }
    }

    /// What `side` loses with `n` as it is contested; its engines of war stay until the other side has its own.
    void lost(Battleground copy, ubyte n, Side side)
    {
        if (n == Node.hangar)
            copy.spawnEvent(eventHangar, side, No.spawn);
        else if (n == Node.workshop)
            copy.spawnEvent(eventBombs, side, No.spawn);
    }

    /// The refinery and the quarry: a reinforcement and a tenth of an honor unit each.
    void pay(Battleground copy)
    {
        foreach (ubyte n; [Node.refinery, Node.quarry])
            foreach (ubyte side; 0 .. 2)
                if (holds(n, side))
                {
                    reinforcements[side] += 1;
                    copy.setWorldState(stateReinforcements[side], reinforcements[side]);
                    if (++payments[side] % paymentsToAUnit == 0)
                        copy.rewardHonorToTeam(1, sideOf(side));
                }
    }

    /// The gunships: each at its berth by the hangar, and on its round while its side holds that.
    void fly(Battleground copy)
    {
        foreach (ubyte side; 0 .. 2)
        {
            if (gunships[side] is null)
                gunships[side] = copy.berthShip(goGunships[side], gunshipBerths[side], [npcGunshipCannons[side]]);
            if (gunships[side] is null)
                continue;
            gunships[side].tick();
            if (holds(Node.hangar, side))
                gunships[side].depart(gunshipBerths[side]); // (no more than one round at a time)
        }
    }

    void board(Battleground copy, ulong who, Side side)
    {
        import dmangos.world.character : Character;

        auto player = cast(Character) copy.participant(who);
        if (player !is null && gunships[side] !is null && gunships[side].land(player, deckPlaces[side]))
            copy.participant(who).battlegroundCast(spellGunshipParachute);
    }

    /// Who jumped from a gunship opens its parachute two seconds into the fall.
    void parachutes(Battleground copy)
    {
        import dmangos.world.objects.movement : MovementFlags;

        foreach (guid, ref m; copy.members)
        {
            auto player = copy.onlinePlayerOf(guid);
            auto who = copy.participantOnline(guid);
            if (player is null || who is null || !who.battlegroundHasAura(spellGunshipParachute))
                continue;
            const movement = player.state.movement;
            if (movement.transportGuid || !(movement.flags & MovementFlags.fallingFar) || movement.fallTime < 2000)
                continue;
            who.battlegroundRemoveAura(spellGunshipParachute);
            who.battlegroundCast(spellParachute);
        }
    }

    /// Each second: what each side's holdings give its players, and the state of every gate, gun, engine and flag (one
    /// that came since, or back, has its template's).
    void sweep(Battleground copy, Duration elapsed)
    {
        import dmangos.world.instances.bgqueue : BattlegroundStatus;

        sinceSweep += elapsed;
        if (sinceSweep < 1.seconds)
            return;
        sinceSweep = Duration.zero;
        const on = copy.status == BattlegroundStatus.inProgress;
        if (on)
            foreach (guid, ref m; copy.members)
                if (copy.memberAlive(guid))
                    if (auto who = copy.participantOnline(guid))
                        foreach (ubyte n, spell; spellHoldings)
                        {
                            const due = holds(n, m.team);
                            if (due == who.battlegroundHasAura(spell))
                                continue;
                            if (due)
                                who.battlegroundHoldAura(spell);
                            else
                                who.battlegroundRemoveAura(spell);
                        }
        copy.refit(c => refitCreature(copy, c), go => refitObject(copy, go, on));
    }

    bool refitCreature(Battleground copy, Creature c)
    {
        import dmangos.world.core.defines : UnitFlags;

        const entry = c.template_.entry;
        ubyte side;
        bool ready = true;
        if (entry == npcKeepCannon)
            side = c.spawn.x < 800 ? Side.alliance : Side.horde;
        else if (entry == npcGunshipCannons[0] || entry == npcGunshipCannons[1])
        {
            side = entry == npcGunshipCannons[1];
            ready = holds(Node.hangar, side);
        }
        else if (engineOfWar(entry))
        {
            const event = copy.eventOf(c);
            if (event[0] == eventNone || driven(c))
                return false;
            side = event[1];
            if (entry == npcSiegeEngines[side])
                ready = built[side] >= buildTime;
        }
        else
            return false;
        const held = UnitFlags.immuneToPlayer | UnitFlags.uninteractible;
        const flags = c.values.unitFlags;
        return c.values.setSide(ready ? flags & ~held : flags | held, siegeFactions[side]);
    }

    bool refitObject(Battleground copy, GameObject go, bool on)
    {
        import std.algorithm.searching : canFind;

        // The doors shown over the gates as they open for the sortie, the keeps' teleporters and their glow.
        static immutable uint[] leaves = [195_491, 195_703], teleporters = [195_313, 195_314, 195_315, 195_316],
            glows = [195_701, 195_702];
        const entry = go.spawn.entry;
        const opened = go.goState == goStateActive;
        foreach (ubyte side, ref keep; keepGates)
        {
            foreach (i, ref gate; keep)
                if (entry == gate.entry)
                {
                    const want = broken[side][i] ? BuildingState.destroyed
                        : gatesShut ? BuildingState.damaged : BuildingState.intact;
                    if (go.buildingState >= want)
                        return false;
                    copy.setBuilding(go, want);
                    return true;
                }
            if (entry == goPortcullises[side] && open(side) && !opened)
            {
                go.setDoorOpen(open: true);
                return true;
            }
        }
        if (on && !opened && (leaves.canFind(entry) || glows.canFind(entry)))
        {
            go.setDoorOpen(open: true);
            return true;
        }
        if (teleporters.canFind(entry))
            return setSelectable(go, on);
        if (entry == nodes[Node.allianceKeep].flags[NodeState.heldAlliance])
            return setSelectable(go, open(Side.alliance));
        if (entry == nodes[Node.hordeKeep].flags[NodeState.heldHorde])
            return setSelectable(go, open(Side.horde));
        if (entry == goBombs)
            return go.values.setObjectFaction(siegeFactions[copy.activeEvents.get(eventBombs, 0) & 1]);
        return false;
    }
}

/// The workshop's seaforium bombs.
enum uint goBombs = 195_237;

unittest
{
    bool defended;
    with (NodeState)
    {
        assert(clicked(neutral, neutral, Side.horde, defended) == contestedHorde && !defended);
        assert(clicked(contestedHorde, neutral, Side.horde, defended) == contestedHorde, "its own");
        assert(clicked(contestedHorde, neutral, Side.alliance, defended) == contestedAlliance && !defended);
        assert(clicked(contestedHorde, heldAlliance, Side.alliance, defended) == heldAlliance && defended);
        assert(clicked(heldAlliance, neutral, Side.horde, defended) == contestedHorde && !defended);
    }
}
