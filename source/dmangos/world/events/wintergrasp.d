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
 * anyone may ask (the battlemasters, the frame). When the battle begins 120 of each side are chosen from it ("up to
 * 120 players from each faction"), level 80 first and at random (`WintergraspQueue`); it stays open, and whoever
 * leaves the battle is replaced from it. Those chosen are asked in (20 seconds to answer, as TrinityCore has it),
 * and taken to their side's camp if elsewhere; anyone else in the zone is put out ("Any players in the zone who have not been chosen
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
 *
 * $(B The keep.) Its walls, gates and four towers are the defenders', the three towers to the south the attackers'
 * (`wintergraspBuildings`): destructible buildings (`dmangos.world.objects.buildings`), whole again when a battle
 * begins. Each shows on the map by a world state (AreaPOI.dbc: nine icons each, a side's intact, damaged and
 * destroyed, the value 1 to 9). Should the defenders bring down all three southern towers, ten minutes come off the
 * battle; once the vault's gate is down the attackers may take the Titan Relic inside, and the keep with it.
 * Not yet: the workshops and their vehicles, ranks and Tenacity.
 */
module dmangos.world.events.wintergrasp;

import std.typecons : Flag;

import dmangos.clientversion : isWotlk;
import dmangos.world.objects.movement : Position;

import dmangos.world.events.worldpvp : CaptureRules, Holder, holderOf, PvpTeam, TowerInfo, TowerState;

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
/// "Victory in Wintergrasp" (the Alliance's, the Horde's: "Win a Wintergrasp battleground match ... You must have
/// participated in the battle"), credited to the winners in it as an event (`quest` special flag 2).
immutable uint[2] victoryQuests = [13_181, 13_183];
/// What a promotion tells the player (`broadcast_text`): "You have reached Rank 1: Corporal", "Rank 2: First
/// Lieutenant".
enum uint textCorporal = 30_650, textFirstLieutenant = 30_651;

/// The ranks of those in the battle (3.3.5a Spell.dbc): a Recruit on joining it; "Defeating 5 combatants ...
/// promoted you to the rank of Corporal", "Defeating 10 combatants ... First Lieutenant". Each kill a stack.
enum uint spellRecruit = 37795, spellCorporal = 33280, spellFirstLieutenant = 55629;
/// The kills (stacks) a rank holds before the next kill promotes: five as a Recruit, five more as a Corporal.
enum uint killsPerRank = 5;

/**
 * Its cannons (Wintergrasp Tower Cannon, a vehicle): a battle's alone, summoned for it by an event script (import
 * `wintergrasp_cannons`: the keep's walls' and towers', the southern towers'). One on a tower (within `cannonReach`)
 * is that tower's and goes when it falls; the keep's are the defenders', the southern towers' the attackers'
 * (`FactionTemplate.dbc` 1732 Alliance Generic, 1735 Horde Generic).
 */
enum uint cannonEntry = 28_366, cannonEvent = 4_197_200;
/// ditto
enum float cannonReach = 35;
/// ditto
immutable uint[2] sideFactions = [1732, 1735]; // by PvpTeam

/**
 * The side of a cannon at `cannon` (`at`: the buildings' places, by `wintergraspBuildings`; NaN: not known): a southern
 * tower's the attackers', any other the defenders'. False if its tower has fallen (it goes).
 */
bool cannonSide(const ref WintergraspState wg, Position cannon, const(Position)[] at, out PvpTeam side) pure nothrow @safe
{
    import std.algorithm.comparison : among;
    import dmangos.world.objects.buildings : BuildingState;

    side = wg.defender;
    foreach (i, b; at)
        if (i < wintergraspBuildings.length
            && wintergraspBuildings[i].kind.among(BuildingKind.keepTower, BuildingKind.southTower)
            && (b.x - cannon.x) ^^ 2 + (b.y - cannon.y) ^^ 2 <= cannonReach ^^ 2)
        {
            if (wg.building(i) == BuildingState.destroyed)
                return false;
            if (wintergraspBuildings[i].kind == BuildingKind.southTower)
                side = cast(PvpTeam)(1 - wg.defender);
        }
    return true;
}

/**
 * What it tells the zone (`broadcast_text`, a raid boss's emote, as TrinityCore 3.3.5's stalker; its towers by place:
 * the keep's NW 190221, SW 190373, SE 190377, NE 190378, the western Shadowsight, southern Winter's Edge, eastern
 * Flamewatch): a tower damaged, destroyed; a workshop attacked by a side, captured by it (by `workshopStates`, by
 * PvpTeam); the battle about to begin and begun; the fortress defended, captured (by PvpTeam).
 */
immutable uint[3][] towerTexts = [ // entry, damaged, destroyed
    [190_221, 31_232, 31_239], [190_373, 31_233, 31_238], [190_377, 31_234, 31_237], [190_378, 31_235, 31_236],
    [190_356, 31_248, 31_249], [190_357, 31_247, 31_250], [190_358, 31_246, 31_251]];
/// ditto
immutable uint[2][2][4] workshopTexts = [ // attacked, captured
    [[34_408, 34_409], [34_404, 34_406]], [[34_410, 34_411], [34_405, 34_407]],
    [[33_059, 33_060], [30_938, 30_940]], [[33_061, 33_062], [30_939, 30_941]]];
/// ditto
enum uint textBattleSoon = 30_960, textBattleBegins = 30_961;
/// ditto
immutable uint[2] textDefended = [31_403, 31_405], textCaptured = [27_817, 27_816];

/**
 * What changed from `before` to `now` tells the zone, in order: the queue open, the battle begun or ended (the keep
 * defended or captured), towers damaged or destroyed, workshops captured or (now nobody's) attacked by the other side.
 */
uint[] wintergraspTexts(const ref WintergraspState before, const ref WintergraspState now) pure nothrow @safe
{
    import dmangos.world.objects.buildings : BuildingState;

    uint[] texts;
    if (now.queueing && !now.battling && !before.queueing)
        texts ~= textBattleSoon;
    if (now.battling && !before.battling)
        texts ~= textBattleBegins;
    if (before.battling && !now.battling)
        texts ~= (now.defender == before.defender ? textDefended : textCaptured)[now.defender];
    if (!now.battling || !before.battling)
        return texts;
    foreach (i, b; wintergraspBuildings)
        foreach (t; towerTexts)
            if (t[0] == b.entry && now.building(i) != before.building(i))
            {
                if (now.building(i) == BuildingState.damaged)
                    texts ~= t[1];
                else if (now.building(i) == BuildingState.destroyed)
                    texts ~= t[2];
            }
    foreach (i, ref text; workshopTexts)
    {
        const was = before.workshopHolder(i), holder = now.workshopHolder(i);
        if (holder == was)
            continue;
        if (holder != Holder.none)
            texts ~= text[1][holder == Holder.alliance ? PvpTeam.alliance : PvpTeam.horde];
        else if (was != Holder.none) // (the side it was taken from is the one not attacking)
            texts ~= text[0][was == Holder.alliance ? PvpTeam.horde : PvpTeam.alliance];
    }
    return texts;
}

/**
 * What bringing a building down counts for (3.3.5a quests' creature credits): a southern tower "Southern Tower Kill"
 * (35074), to every defender in the battle; a wall, gate or tower of the keep "Vehicle Protected" (31284), to the
 * attackers within `siegeCreditReach` of it.
 */
enum uint southTowerCredit = 35_074, siegeCredit = 31_284;
/// ditto
enum float siegeCreditReach = 50;

/// The buildings (by `wintergraspBuildings`) brought down from `before` to `now`, in battle.
size_t[] wintergraspFallen(const ref WintergraspState before, const ref WintergraspState now) pure nothrow @safe
{
    import dmangos.world.objects.buildings : BuildingState;

    size_t[] fallen;
    if (now.battling && before.battling)
        foreach (i; 0 .. wintergraspBuildings.length)
            if (now.building(i) == BuildingState.destroyed && before.building(i) != BuildingState.destroyed)
                fallen ~= i;
    return fallen;
}

/// Its graveyards (`WorldSafeLocs.dbc`): the workshops', in the order of `workshopStates` ("Siege Factory (SE)",
/// "(SW)", "(Defense NE)", "(Defense NW)"), and the fortress's (East, West). The starting areas' keep their factions.
immutable uint[4] workshopGraveyards = [1333, 1334, 1329, 1330];
/// ditto
immutable uint[2] keepGraveyards = [1285, 1328];

/**
 * Its phases (3.3.5a Spell.dbc, `SPELL_AURA_PHASE`): in the zone, the defenders' control, "Horde Control Phase Shift"
 * (55773, phases 1 and 64) or "Alliance Control Phase Shift" (55774, 1 and 128), the keep's people theirs; in a
 * workshop's area (`AreaTable.dbc`, in the order of `workshopStates`) its holder's, "Horde Controls Factory Phase
 * Shift" (56618, 16) or "Alliance Controls Factory Phase Shift" (56617, 32), its engineer and spirit guide theirs.
 */
immutable uint[2] controlPhaseSpells = [55774, 55773]; // by PvpTeam
/// ditto
immutable uint[2] factoryPhaseSpells = [56617, 56618];
/// ditto
immutable uint[4] workshopAreas = [4612, 4611, 4538, 4539];

/// Tenacity (3.3.5a Spell.dbc: "Being outnumbered has increased your tenacity", 20 stacks at most), and the honor
/// it brings from five stacks, ten, fifteen: Great, Greater, Greatest Honor.
enum uint spellTenacity = 58549, maxTenacity = 20;
/// ditto: a siege vehicle's (59911), its side's stacks.
enum uint spellVehicleTenacity = 59911;
/// A siege vehicle's side, shown (3.3.5a Spell.dbc "Alliance Flag" 14268, "Horde Flag" 14267; TrinityCore 3.3.5 puts
/// them on its vehicles as they are built), by PvpTeam.
immutable uint[2] vehicleFlags = [14_268, 14_267];
immutable uint[3] tenacityHonor = [58555, 58556, 58557];
/// Tower Control ("additional damage for each tower controlled", 3 stacks): the attackers' a stack for each southern
/// tower standing, the defenders' one for each brought down.
enum uint spellTowerControl = 62064;

/// The zones of its registrars, whose texts count down to the next battle (`$4354k`): Dalaran, Shattrath, the capitals.
immutable uint[10] registrarZones = [4395, 3703, 1519, 1537, 1657, 3557, 1637, 1638, 1497, 3487];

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

/// What a building of the keep is.
enum BuildingKind : ubyte
{
    wall,
    keepTower,
    southTower, /// the attackers'
    gate,       /// the keep's
    vaultGate,  /// the last, before the Titan Relic
}

/// A building of Wintergrasp: its game object entry, its world state (AreaPOI.dbc), what it is.
struct WintergraspBuilding
{
    uint entry, worldState;
    BuildingKind kind;
}

/// The keep's buildings and the southern towers (3.3.5a AreaPOI.dbc: their world states and places; the entries are
/// TrinityCore 3.3.5's `WGGameObjectBuilding`, checked against the client's game object names).
immutable WintergraspBuilding[] wintergraspBuildings = [
    {190219, 3749, BuildingKind.wall}, {190220, 3750, BuildingKind.wall}, {191795, 3764, BuildingKind.wall},
    {191796, 3772, BuildingKind.wall}, {191799, 3762, BuildingKind.wall}, {191800, 3766, BuildingKind.wall},
    {191801, 3770, BuildingKind.wall}, {191802, 3751, BuildingKind.wall}, {191803, 3752, BuildingKind.wall},
    {191804, 3767, BuildingKind.wall}, {191806, 3769, BuildingKind.wall}, {191807, 3759, BuildingKind.wall},
    {191808, 3760, BuildingKind.wall}, {191809, 3761, BuildingKind.wall}, {190369, 3753, BuildingKind.wall},
    {190370, 3758, BuildingKind.wall}, {190371, 3754, BuildingKind.wall}, {190372, 3757, BuildingKind.wall},
    {190374, 3755, BuildingKind.wall}, {190376, 3756, BuildingKind.wall}, {191797, 3765, BuildingKind.wall},
    {191798, 3771, BuildingKind.wall}, {191805, 3768, BuildingKind.wall},
    {190221, 3711, BuildingKind.keepTower}, {190373, 3713, BuildingKind.keepTower},
    {190377, 3714, BuildingKind.keepTower}, {190378, 3712, BuildingKind.keepTower},
    {190356, 3704, BuildingKind.southTower}, {190357, 3705, BuildingKind.southTower},
    {190358, 3706, BuildingKind.southTower},
    {190375, 3763, BuildingKind.gate}, {191810, 3773, BuildingKind.vaultGate},
];

/// The workshops, by their world states (AreaPOI.dbc: Eastspark, Westspark, Sunken Ring, Broken Temple; the keep's
/// west and east): when a battle begins the two southern the attackers', the rest the defenders'.
immutable uint[6] workshopStates = [3703, 3702, 3701, 3700, 3698, 3699];
/// How many of the workshops are the attackers' when a battle begins (the first of `workshopStates`).
enum size_t southernWorkshops = 2;
/// The vehicles a side may have for each workshop it holds.
enum uint vehiclesPerWorkshop = 4;
/// The siege vehicles its workshops build (3.3.5a Spell.dbc, the Build spells' summons): Catapult, Demolisher, and
/// the Alliance's and the Horde's Siege Engines.
immutable uint[4] wintergraspVehicles = [27881, 28094, 28312, 32627];

/// The Titan Relic: the attackers' to take once the vault's gate is down.
enum uint titanRelic = 192829;
/// What the three southern towers down take off the battle (seconds).
enum long southTowersTime = 10 * 60;

/**
 * Patch 3.2.0's queue, kept by world PvP's service beside the state: those waiting for a place in the battle. Before
 * a battle all who queue wait; when it begins up to 120 of each side are chosen ("Level 80 players get higher
 * priority in the queue than lower level players. In addition, a random selection of queued players will be
 * taken"); during it one who queues has a free place at once or waits, and "as soon as a player leaves, a new one
 * will be chosen from the queue".
 */
struct WintergraspQueue
{
    /// One waiting, and its level.
    static struct Waiter
    {
        ulong guid;
        ubyte level;
    }

    /// By side.
    Waiter[][2] waiting;

    /// The level chosen first.
    enum uint priorityLevel = 80;

    /// Whether `guid` waits.
    bool has(ulong guid) const pure nothrow @nogc @safe
    {
        foreach (ref side; waiting)
            foreach (ref w; side)
                if (w.guid == guid)
                    return true;
        return false;
    }

    /// `guid`, of `level`, waits for a place on `team`'s side (once).
    void add(ulong guid, PvpTeam team, ubyte level) pure nothrow @safe
    {
        if (!has(guid) && team <= PvpTeam.max)
            waiting[team] ~= Waiter(guid, level);
    }

    /// `guid` waits no more; whether it waited.
    bool remove(ulong guid) pure nothrow @safe
    {
        foreach (ref side; waiting)
            foreach (i, ref w; side)
                if (w.guid == guid)
                {
                    side = side[0 .. i] ~ side[i + 1 .. $];
                    return true;
                }
        return false;
    }

    /**
     * The free places in `state`'s battle filled from those waiting, each side's: those of `priorityLevel` first, at
     * random among them (`pick(n)`: an index below `n`). Whether any was chosen.
     */
    bool fill(ref WintergraspState state, scope size_t delegate(size_t) @safe pick) @safe
    {
        bool chose;
        foreach (team; 0 .. 2)
            while (state.queued[team].length < wintergraspSideCap && waiting[team].length)
            {
                size_t[] first;
                foreach (i, ref w; waiting[team])
                    if (w.level >= priorityLevel)
                        first ~= i;
                const i = first.length ? first[pick(first.length)] : pick(waiting[team].length);
                state.queued[team] ~= waiting[team][i].guid;
                waiting[team] = waiting[team][0 .. i] ~ waiting[team][i + 1 .. $];
                chose = true;
            }
        return chose;
    }
}

unittest
{
    WintergraspState s;
    WintergraspQueue q;
    q.add(1, PvpTeam.horde, 79);
    q.add(2, PvpTeam.horde, 80);
    q.add(2, PvpTeam.horde, 80);
    q.add(3, PvpTeam.alliance, 75);
    assert(q.has(2) && q.waiting[PvpTeam.horde].length == 2, "once");
    s.queued[PvpTeam.horde] = new ulong[wintergraspSideCap - 1];
    assert(q.fill(s, (size_t n) => n - 1));
    assert(s.queued[PvpTeam.horde][$ - 1] == 2 && q.has(1) && !q.has(2), "one place: level 80 first");
    assert(s.queued[PvpTeam.alliance] == [3] && !q.has(3));
    assert(!q.fill(s, (size_t n) => 0), "no place left");
    assert(q.remove(1) && !q.remove(1) && !q.has(1));
}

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
    ubyte[] buildings;   /// by `wintergraspBuildings`: each one's `BuildingState` (none yet: all whole)
    ubyte[] workshopHolders; /// by `workshopStates`: each one's `Holder` in battle (its banner's; none: contested)
    uint[2] vehicles;    /// by side: its vehicles in the field (the nodes count them)

    /// A copy of its own (its queues too).
    WintergraspState dup() const pure nothrow @safe
    {
        WintergraspState copy = {defender, battling, queueing, until, battle, [queued[0].dup, queued[1].dup],
            buildings.dup, workshopHolders.dup, vehicles};
        return copy;
    }

    /// Building `index`'s state (`BuildingState`).
    ubyte building(size_t index) const pure nothrow @nogc @safe
    {
        return index < buildings.length ? buildings[index] : 0;
    }

    /**
     * Building `index` is now in `state` (in battle; its node saw it): whether that changed anything. The third
     * southern tower down takes ten minutes off the battle (not past `now`).
     */
    bool buildingChanged(size_t index, ubyte state, long now) pure nothrow @safe
    {
        import dmangos.world.objects.buildings : BuildingState;

        if (!battling || index >= wintergraspBuildings.length || state > BuildingState.max || building(index) == state)
            return false;
        if (buildings.length < wintergraspBuildings.length)
            buildings.length = wintergraspBuildings.length;
        buildings[index] = state;
        if (wintergraspBuildings[index].kind == BuildingKind.southTower && state == BuildingState.destroyed)
        {
            size_t down;
            foreach (i, b; wintergraspBuildings)
                down += b.kind == BuildingKind.southTower && building(i) == BuildingState.destroyed;
            if (down == 3)
                until = until - southTowersTime > now ? until - southTowersTime : now;
        }
        return true;
    }

    /// Whose its graveyards are (`closestGraveyard`'s `linkTeams`): the fortress's the defenders', a workshop's its
    /// holder's, closed while nobody holds it.
    void graveyardTeams(ref uint[uint] teams) const pure nothrow @safe
    {
        import dmangos.world.data.clientdata : allianceTeamFaction, hordeTeamFaction;

        static immutable uint[3] byHolder = [1, allianceTeamFaction, hordeTeamFaction]; // (1: nobody's, closed)
        foreach (id; keepGraveyards)
            teams[id] = byHolder[holderOf(defender)];
        foreach (i, id; workshopGraveyards)
            teams[id] = byHolder[workshopHolder(i)];
    }

    /// Who holds workshop `index` (between battles: the defenders, all).
    Holder workshopHolder(size_t index) const pure nothrow @nogc @safe
    {
        return battling && index < workshopHolders.length ? cast(Holder) workshopHolders[index] : holderOf(defender);
    }

    /// Workshop `index`'s banner is now `holder`'s (in battle); whether that changed it.
    bool setWorkshop(size_t index, Holder holder) pure nothrow @nogc @safe
    {
        if (!battling || index >= workshopHolders.length || workshopHolders[index] == holder)
            return false;
        workshopHolders[index] = holder;
        return true;
    }

    /// How many vehicles `team` may have: four for each workshop it holds, in battle.
    uint vehicleCap(PvpTeam team) const pure nothrow @nogc @safe
    {
        uint cap;
        if (battling)
            foreach (i; 0 .. workshopStates.length)
                cap += workshopHolder(i) == holderOf(team) ? vehiclesPerWorkshop : 0;
        return cap;
    }

    /// Whether `team` may build a vehicle: in battle, under its cap (its engineers' offer).
    bool mayBuild(PvpTeam team) const pure nothrow @nogc @safe
    {
        return battling && team <= PvpTeam.max && vehicles[team] < vehicleCap(team);
    }

    /// The world data's questions (`CONDITION_PVP_SCRIPT`): 0 and 1, whether that side may build a vehicle; 2, the
    /// queue is open and the battle not begun; 3 and 4, a battle for the Alliance's keep, for the Horde's.
    bool asked(uint question) const pure nothrow @nogc @safe
    {
        switch (question)
        {
        case 0, 1: return mayBuild(cast(PvpTeam) question);
        case 2: return queueing && !battling;
        case 3: return battling && defender == PvpTeam.alliance;
        case 4: return battling && defender == PvpTeam.horde;
        default: return false;
        }
    }

    /**
     * In battle, the side outnumbered and its Tenacity's stacks: four for each whole of the other side's number over
     * its own, at most twenty (`(more / fewer - 1) * 4`, the ratio itself: TrinityCore divides the counts as integers
     * first, so a side 1.9 times the other gives none). False for none.
     */
    bool tenacity(out PvpTeam team, out uint stacks) const pure nothrow @nogc @safe
    {
        const alliance = queued[PvpTeam.alliance].length, horde = queued[PvpTeam.horde].length;
        if (!battling || !alliance || !horde || alliance == horde)
            return false;
        const fewer = alliance < horde ? alliance : horde, more = alliance < horde ? horde : alliance;
        const raw = (cast(double) more / fewer - 1) * 4;
        stacks = raw >= maxTenacity ? maxTenacity : cast(uint) raw;
        team = alliance < horde ? PvpTeam.alliance : PvpTeam.horde;
        return stacks > 0;
    }

    /// The Tower Control stacks of a player of `team` in battle (0: none).
    uint towerControl(PvpTeam team) const pure nothrow @nogc @safe
    {
        import dmangos.world.objects.buildings : BuildingState;

        if (!battling)
            return 0;
        uint down, standing;
        foreach (i, b; wintergraspBuildings)
            if (b.kind == BuildingKind.southTower)
                (building(i) == BuildingState.destroyed ? down : standing) += 1;
        return team == defender ? down : standing;
    }

    /// Whether the attackers may take the relic: in battle, the vault's gate down.
    bool relicOpen() const pure nothrow @nogc @safe
    {
        import dmangos.world.objects.buildings : BuildingState;

        foreach (i, b; wintergraspBuildings)
            if (b.kind == BuildingKind.vaultGate)
                return battling && building(i) == BuildingState.destroyed;
        return false;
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
            buildings = null; // all whole again
            workshopHolders = new ubyte[workshopStates.length];
            workshopHolders[] = holderOf(defender);
            workshopHolders[0 .. southernWorkshops] = holderOf(cast(PvpTeam)(1 - defender));
            vehicles = [0, 0];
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
        buildings = null; // and rebuilt for the next
        workshopHolders = null;
        vehicles = [0, 0];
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
            [S.hordeVehicles, vehicles[PvpTeam.horde]], [S.hordeVehicleCap, vehicleCap(PvpTeam.horde)],
            [S.allianceVehicles, vehicles[PvpTeam.alliance]], [S.allianceVehicleCap, vehicleCap(PvpTeam.alliance)],
            [S.peaceShown, !battling && until], [S.nextBattle, battling ? 0 : time],
            [S.hordeHolds, !battling && until && defender == PvpTeam.horde],
            [S.allianceHolds, !battling && until && defender == PvpTeam.alliance]] ~ buildingStates();
    }

    /// The buildings' world states: the side whose it is (the keep the defenders', the southern towers the
    /// attackers'), and how it stands (AreaPOI.dbc's nine icons: the Horde's 4 to 6, the Alliance's 7 to 9).
    uint[2][] buildingStates() const pure nothrow @safe
    {
        import dmangos.world.objects.buildings : BuildingState;

        uint[2][] states;
        foreach (i, b; wintergraspBuildings)
        {
            const side = b.kind == BuildingKind.southTower ? cast(PvpTeam)(1 - defender) : defender;
            const state = building(i) == BuildingState.rebuilding ? BuildingState.intact : building(i);
            states ~= [b.worldState, (side == PvpTeam.horde ? 4 : 7) + state];
        }
        foreach (i, id; workshopStates) // (a workshop: intact, its holder's, or nobody's)
            states ~= [id, [1u, 7u, 4u][workshopHolder(i)]];
        return states;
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

unittest
{
    import dmangos.world.objects.buildings : BuildingState;

    WintergraspState s;
    s.defender = PvpTeam.alliance;
    s.advance(0);
    s.advance(peaceSeconds);
    assert(s.battling && !s.relicOpen);
    uint value;
    assert(s.worldState(3749, value) && value == 7, "a wall: the Alliance's, intact");
    assert(s.worldState(3704, value) && value == 4, "a southern tower: the Horde's");
    assert(!s.buildingChanged(0, BuildingState.intact, peaceSeconds), "no change");
    assert(s.buildingChanged(0, BuildingState.damaged, peaceSeconds) && s.worldState(3749, value) && value == 8);
    // The southern towers: the third down takes ten minutes off.
    const ends = s.until;
    foreach (i, b; wintergraspBuildings)
        if (b.kind == BuildingKind.southTower)
            s.buildingChanged(i, BuildingState.destroyed, peaceSeconds + 60);
    assert(s.until == ends - southTowersTime && s.worldState(3705, value) && value == 6);
    foreach (i, b; wintergraspBuildings)
        if (b.kind == BuildingKind.vaultGate)
            s.buildingChanged(i, BuildingState.destroyed, peaceSeconds + 60);
    assert(s.relicOpen);
    s.finish(PvpTeam.horde, peaceSeconds + 120);
    assert(!s.relicOpen && s.building(0) == BuildingState.intact);
    assert(!s.buildingChanged(0, BuildingState.destroyed, peaceSeconds + 130), "not between battles");
    assert(s.worldState(3749, value) && value == 4 && s.worldState(3704, value) == true && value == 7);
}

// Tenacity: by the ratio of the sides in the battle; Tower Control: by the southern towers.
unittest
{
    import dmangos.world.objects.buildings : BuildingState;

    WintergraspState s;
    s.defender = PvpTeam.alliance;
    s.advance(0);
    s.advance(peaceSeconds);
    PvpTeam team;
    uint stacks;
    s.queued = [[1, 2, 3, 4, 5, 6, 7, 8, 9, 10], [11, 12, 13, 14, 15, 16, 17, 18, 19]];
    assert(!s.tenacity(team, stacks), "ten to nine: none");
    s.queued[PvpTeam.horde] = s.queued[PvpTeam.horde][0 .. 5];
    assert(s.tenacity(team, stacks) && team == PvpTeam.horde && stacks == 4, "twice as many: four");
    s.queued[PvpTeam.horde] = s.queued[PvpTeam.horde][0 .. 4];
    assert(s.tenacity(team, stacks) && stacks == 6, "two and a half times: six (not four)");
    s.queued[PvpTeam.horde] = s.queued[PvpTeam.horde][0 .. 1];
    assert(s.tenacity(team, stacks) && stacks == maxTenacity);
    assert(s.towerControl(PvpTeam.horde) == 3 && s.towerControl(PvpTeam.alliance) == 0);
    foreach (i, b; wintergraspBuildings)
        if (b.kind == BuildingKind.southTower)
        {
            s.buildingChanged(i, BuildingState.destroyed, peaceSeconds);
            break;
        }
    assert(s.towerControl(PvpTeam.horde) == 2 && s.towerControl(PvpTeam.alliance) == 1);
}

// The workshops: in battle the attackers hold the two southern, and four vehicles a workshop.
unittest
{
    WintergraspState s;
    s.defender = PvpTeam.horde;
    assert(s.vehicleCap(PvpTeam.alliance) == 0 && !s.mayBuild(PvpTeam.alliance), "no battle");
    s.advance(0);
    s.advance(peaceSeconds);
    assert(s.vehicleCap(PvpTeam.alliance) == 8 && s.vehicleCap(PvpTeam.horde) == 16);
    uint value;
    assert(s.worldState(3703, value) && value == 7 && s.worldState(3698, value) && value == 4);
    assert(s.mayBuild(PvpTeam.alliance));
    s.vehicles[PvpTeam.alliance] = 8;
    assert(!s.mayBuild(PvpTeam.alliance) && s.worldState(WintergraspWorldState.allianceVehicles, value) && value == 8);
    assert(s.mayBuild(PvpTeam.horde));
    // A workshop's banner taken: the cap moves with it; contested, nobody's.
    assert(s.setWorkshop(2, Holder.alliance) && !s.setWorkshop(2, Holder.alliance));
    assert(s.vehicleCap(PvpTeam.alliance) == 12 && s.vehicleCap(PvpTeam.horde) == 12);
    assert(s.setWorkshop(3, Holder.none) && s.vehicleCap(PvpTeam.horde) == 8 && s.worldState(3700, value) && value == 1);
    uint[uint] teams;
    s.graveyardTeams(teams);
    assert(teams[1330] == 1 && teams[1329] == 469 && teams[1333] == 469 && teams[1285] == 67);
    s.finish(PvpTeam.horde, peaceSeconds + 60);
    assert(s.vehicles == [0, 0] && s.workshopHolder(0) == Holder.horde);
}

/**
 * The workshops and their banners (world PvP's towers, in the order of `workshopStates`): `anew` (a battle begins),
 * each banner at its holder's end (its count of captures kept: set, not taken); else each workshop its banner's
 * holder's. Whether a workshop changed hands.
 */
bool followWorkshopBanners(ref WintergraspState wg, TowerState[] banners, Flag!"anew" anew) pure nothrow @safe
{
    import dmangos.world.events.worldpvp : sliderAlliance, sliderHorde;

    bool changed;
    foreach (i, ref banner; banners)
    {
        if (!anew)
        {
            changed = wg.setWorkshop(i, banner.holder) || changed;
            continue;
        }
        const holder = wg.workshopHolder(i);
        banner = TowerState(holder == Holder.alliance ? sliderAlliance : sliderHorde, holder, 0, banner.taken);
    }
    return changed;
}

// A battle begins: the banners at their holders' ends; then a workshop follows its banner.
unittest
{
    import std.typecons : No, Yes;

    WintergraspState wg;
    wg.defender = PvpTeam.alliance;
    wg.advance(0);
    wg.advance(peaceSeconds);
    auto banners = new TowerState[workshopStates.length - southernWorkshops];
    banners[0].taken = 3;
    assert(!wg.followWorkshopBanners(banners, Yes.anew));
    assert(banners[0].holder == Holder.horde && banners[0].slider == 0 && banners[0].taken == 3);
    assert(banners[2].holder == Holder.alliance && banners[2].slider == 100);
    banners[2].holder = Holder.none;
    assert(wg.followWorkshopBanners(banners, No.anew) && wg.workshopHolder(2) == Holder.none);
    assert(!wg.followWorkshopBanners(banners, No.anew));
}

// A cannon's side: the keep's the defenders', a southern tower's the attackers', a fallen tower's none.
unittest
{
    import dmangos.world.objects.buildings : BuildingState;

    WintergraspState wg;
    wg.defender = PvpTeam.horde;
    auto at = new Position[wintergraspBuildings.length];
    at[] = Position(float.nan);
    size_t south;
    foreach (i, b; wintergraspBuildings)
        if (b.kind == BuildingKind.southTower)
            south = i;
    at[south] = Position(4400, 2820, 405);
    PvpTeam side;
    assert(wg.cannonSide(Position(5391, 3060, 419), at, side) && side == PvpTeam.horde, "on the keep's walls");
    assert(wg.cannonSide(Position(4420, 2840, 412), at, side) && side == PvpTeam.alliance, "on a southern tower");
    wg.buildings = new ubyte[wintergraspBuildings.length];
    wg.buildings[south] = BuildingState.destroyed;
    assert(!wg.cannonSide(Position(4420, 2840, 412), at, side), "its tower fallen");
}

// What the zone is told: the battle's turns, a tower's damage, a workshop's attack and capture.
unittest
{
    import dmangos.world.objects.buildings : BuildingState;

    WintergraspState before;
    before.defender = PvpTeam.horde;
    before.advance(0);
    auto now = before.dup;
    now.advance(peaceSeconds - queueLead);
    assert(wintergraspTexts(before, now) == [textBattleSoon]);
    before = now.dup;
    now.advance(peaceSeconds);
    assert(wintergraspTexts(before, now) == [textBattleBegins]);
    before = now.dup;
    foreach (i, b; wintergraspBuildings)
        if (b.entry == 190_357) // Winter's Edge
            now.buildingChanged(i, BuildingState.damaged, peaceSeconds);
    assert(!wintergraspFallen(before, now).length, "only damaged");
    now.setWorkshop(2, Holder.none); // the Sunken Ring, the Horde's: the Alliance attacks
    assert(wintergraspTexts(before, now) == [31_247, 33_059]);
    before = now.dup;
    now.setWorkshop(2, Holder.alliance);
    assert(wintergraspTexts(before, now) == [30_938]);
    before = now.dup;
    now.finish(PvpTeam.alliance, peaceSeconds + 60);
    assert(wintergraspTexts(before, now) == [textCaptured[PvpTeam.alliance]]);
}

// --- the workshops' banners: world PvP's towers ---

/// 3.3.5a: Wintergrasp's four workshops in the field, each its banner a capture point (190475 Sunken Ring's, 190487
/// Broken Temple's, 194959 Eastspark's, 194962 Westspark's: an 80-yard radius, 60 to 120 s, superiority to 3 or 5,
/// an 80% band, one bar, its capture events data 8 and 9). Taken only in battle; what the map shows of them is
/// Wintergrasp's (`WintergraspState.buildingStates`), and a side's workshops set its vehicles.
enum TowerInfo[] wintergraspWorkshopBanners = isWotlk ? [
    wintergraspBanner("Eastspark Workshop", 194_959, 4398.08f, 2356.5f, 376.19f, 3, [21_565, 21_563]),
    wintergraspBanner("Westspark Workshop", 194_962, 4390.78f, 3304.09f, 372.429f, 5, [21_562, 21_560]),
    wintergraspBanner("Sunken Ring Workshop", 190_475, 4949.34f, 2432.59f, 320.177f, 3, [19_610, 19_609]),
    wintergraspBanner("Broken Temple Workshop", 190_487, 4948.52f, 3342.34f, 376.875f, 5, [19_612, 19_611]),
] : [];

private TowerInfo wintergraspBanner(string name, uint point, float x, float y, float z, uint most, uint[2] events)
{
    return TowerInfo(name, point, x, y, z, [0, 0, 0, 0, 0, 0, 0], 0, events, [0, 0], zoneWintergrasp, mapNorthrend,
        CaptureRules(80, 1, most, 60, 120, 80), [3501, 3502, 3508], [0, 0, 0], 0, [0, 0, 0], 0, [0, 0, 0]);
}

// --- what world PvP's service is told and asked of it, and how it keeps it ---

/// 3.3.5a: a player asks to queue for Wintergrasp's battle (its side).
struct WintergraspQueueRequest
{
    ulong player;
    PvpTeam team;
    ubyte level; /// (level 80 goes first: `WintergraspQueue`)
}

/// ditto: how it went, and whether the battle is yet to begin.
struct WintergraspQueueReply
{
    Queued result;
    bool warmup;
}

/// ditto: it leaves the queue, or the battle.
struct WintergraspLeave
{
    ulong player;
}

/// ditto: building `index` of the keep (`wintergraspBuildings`) is now in `state` on the node that has it.
struct WintergraspBuildingReport
{
    uint index;
    ubyte state;
}

/// ditto: node `node`'s count of each side's siege vehicles in Wintergrasp.
struct WintergraspVehicleReport
{
    ushort node;
    uint[2] counts;
}

/// ditto: a player of `team` takes the Titan Relic.
struct WintergraspRelicTaken
{
    ulong player;
    PvpTeam team;
}

/// Wintergrasp's state as its `world_state` row keeps it: "2 " and its bytes in Base64 ("1 ", before its buildings: anew).
string savedWintergrasp(const ref WintergraspState state)
{
    import std.base64 : Base64;
    import dmangos.plaindata : encode;

    ubyte[] bytes;
    encode(bytes, state);
    return "2 " ~ Base64.encode(bytes).idup;
}

/// ditto, read back; unchanged if the row is empty or not one of these.
void restoreWintergrasp(string saved, ref WintergraspState state)
{
    import std.base64 : Base64;
    import dmangos.plaindata : decode;

    if (saved.length < 3 || saved[0 .. 2] != "2 ")
        return;
    try
    {
        const(ubyte)[] bytes = Base64.decode(saved[2 .. $]);
        WintergraspState loaded;
        decode(bytes, loaded);
        if (!bytes.length && loaded.defender <= PvpTeam.max)
            state = loaded;
    }
    catch (Exception error)
    {
        import dmangos.log : warning;

        warning!"Wintergrasp: its saved state could not be read (%s); it starts anew"(error.msg);
    }
}
