/**
 * The battleground queues and the queue opcodes' answers, as a cluster service (docs/SERVICES.md).
 *
 * Players of any node queue for a battleground of a type (Alterac Valley, Warsong Gulch, Arathi
 * Basin) in the bracket of their level. Waiting players are kept as groups (a player alone is a group
 * of one), in the order they joined, per type, bracket and team. When a running copy of the
 * battleground has room, the first groups that fit are invited to it; when enough of both teams wait
 * (`battleground_template.MinPlayersPerTeam`), a new copy is made for them. An invitation lasts 80 s, with a reminder at
 * 60 s; accepting it (`CMSG_BATTLEFIELD_PORT`) gives the player's node what it needs to send the player
 * in. The copies themselves run on the node hosting their map (`dmangos.world.instances.battleground`), which
 * tells the queue who leaves and how the copy is doing.
 *
 * Invitations fill greedily (the first groups that fit), and premade groups get no matching of
 * their own (none waits for an opposing premade).
 *
 * A player may wait in up to three queues (`queueSlots`), each a slot the client
 * shows; the queue keeps them, and what it tells a player (`SMSG_BATTLEFIELD_STATUS`,
 * `SMSG_BATTLEFIELD_LIST`) goes to the player's node. On a planned move the queue state follows
 * the service, including its running copies and pending invitations.
 */
module dmangos.world.instances.bgqueue;

import core.time : Duration, MonoTime, hnsecs, minutes, msecs, seconds;

import dmangos.bytes : ByteWriter;
import dmangos.cluster.services : Call, Service, ServiceKind;
import dmangos.world.session.opcodes : Opcode;
import dmangos.world.cluster.servicecheckpoint : RealmServiceCheckpoint;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.battleground : ArenaStatus, battlefieldList, battlefieldStatus, groupJoinedBattleground;
import dmangos.protocol.packet : Packet;
import dmangos.serialization : Optional;
import dmangos.world.social.arenateam : arenaTypes;
import std.typecons : Flag, No, Yes;

/// A battleground type: the index of `BattlemasterList.dbc` and of `battleground_template`.
enum BattlegroundType : ubyte
{
    none = 0,
    alteracValley = 1,
    warsongGulch = 2,
    arathiBasin = 3,
    nagrandArena = 4,     /// 2.4.3's arenas (`BattlemasterList.dbc`)
    bladesEdgeArena = 5,
    allArenas = 6,        /// what an arena battlemaster queues for: a match goes to one of the three
    eyeOfTheStorm = 7,    /// 2.4.3
    ruinsOfLordaeron = 8,
    strandOfTheAncients = 9, /// 3.3.5a's
    dalaranSewers = 10,      /// 3.3.5a's arenas
    ringOfValor = 11,        /// (not yet played: its start is its lifts')
    /// 3.3.5a's Random Battleground (patch 3.3.3; `BattlemasterList.dbc` 32, `randomWireId`): a queue whose matches
    /// go to one of its battlegrounds (`randomPool`), as `allArenas`' to one of the arenas
    randomBattleground = 12,
    isleOfConquest = 13, /// 3.3.5a's (patch 3.2.0; `BattlemasterList.dbc` 30, `isleWireId`)
}

/// The types each version knows (an array's length).
enum uint battlegroundTypeCount = isWotlk ? 14
    : isTbc ? 9 : 4;

/// 3.3.5a: the Random Battleground's number in the client (`BattlemasterList.dbc`).
enum uint randomWireId = 32;
/// ditto: the Isle of Conquest's
enum uint isleWireId = 30;

/// 3.3.5a: the battlegrounds a Random Battleground match may go to: `BattlemasterList.dbc` 32's maps, and the level it takes ("only available for level 80 characters").
immutable BattlegroundType[] randomPool = [BattlegroundType.alteracValley, BattlegroundType.warsongGulch,
    BattlegroundType.arathiBasin, BattlegroundType.eyeOfTheStorm, BattlegroundType.strandOfTheAncients,
    BattlegroundType.isleOfConquest];
/// ditto
enum uint randomLevel = 80;

/// Each type's map.
immutable uint[battlegroundTypeCount] battlegroundMaps = () {
    uint[battlegroundTypeCount] maps;
    static if (isWotlk)
        maps = [0, 30, 489, 529, 559, 562, 0, 566, 572, 607, 617, 0, 0, 628];
    else static if (isTbc)
        maps = [0, 30, 489, 529, 559, 562, 0, 566, 572];
    else
        maps = [0, 30, 489, 529];
    return maps;
}();

/// The arenas a match may go to, one at random (`BattlemasterList.dbc` 6's maps: 2.4.3's three; 3.3.5a's Dalaran
/// Sewers besides, the Ring of Valor not yet).
immutable BattlegroundType[] arenaMaps = [BattlegroundType.nagrandArena, BattlegroundType.bladesEdgeArena,
    BattlegroundType.ruinsOfLordaeron] ~ (isWotlk
    ? [BattlegroundType.dalaranSewers] : []);

/// Whether `type` is an arena (or the queue for them).
bool isArena(BattlegroundType type) pure nothrow @nogc @safe
{
    return type == BattlegroundType.nagrandArena || type == BattlegroundType.bladesEdgeArena
        || type == BattlegroundType.allArenas || type == BattlegroundType.ruinsOfLordaeron
        || type == BattlegroundType.dalaranSewers || type == BattlegroundType.ringOfValor;
}

/// The rated arena queue's rating window, and how long a team waits before it is matched with any (CMaNGOS-tbc's
/// `Arena.MaxRatingDifference` and `Arena.RatingDiscardTimer` defaults: Blizzard never published its own).
enum uint arenaRatingWindow = 150;
/// ditto
enum Duration arenaRatingDiscard = 10.minutes;

/**
 * How the client names a battleground: 1.12 by its map; 2.4.3 by its `BattlemasterList.dbc` id, which is the type
 * (AV 1, WSG 2, AB 3: CMaNGOS-tbc `BattleGroundTypeId`).
 */
uint battlegroundWireId(BattlegroundType type) pure nothrow @nogc @safe
{
    if (isWotlk && type == BattlegroundType.randomBattleground)
        return randomWireId;
    if (isWotlk && type == BattlegroundType.isleOfConquest)
        return isleWireId;
    return isTbc ? type : battlegroundMaps[type];
}

/// ditto: the battleground the client named; `none` if it is none
BattlegroundType battlegroundOfWireId(uint id) pure nothrow @nogc @safe
{
    if (isWotlk && id == randomWireId)
        return BattlegroundType.randomBattleground;
    if (isWotlk && id == isleWireId)
        return BattlegroundType.isleOfConquest;
    if (isWotlk && id == BattlegroundType.isleOfConquest)
        return BattlegroundType.none; // (our number, not the client's)
    static if (isTbc)
        return id > 0 && id < battlegroundMaps.length && (battlegroundMaps[id] || id == BattlegroundType.allArenas)
            ? cast(BattlegroundType) id : BattlegroundType.none;
    else
        return battlegroundOfMap(id);
}

/// The battleground on map `map`; `none` if it is none.
BattlegroundType battlegroundOfMap(uint map) pure nothrow @nogc @safe
{
    foreach (i, m; battlegroundMaps)
        if (m == map && m && i) // (a type of no map, `allArenas`, is no map's)
            return cast(BattlegroundType) i;
    return BattlegroundType.none;
}

/// A row of `battleground_template`.
struct BattlegroundTemplate
{
    ubyte id;
    uint minPerTeam;
    uint maxPerTeam;
    ubyte minLevel;
    ubyte maxLevel;
    uint[2] startLocations;    /// `world_safe_locs` ids: the Alliance's, the Horde's
    float startMaxDistance = 0;
    uint skinLoot;             /// `PlayerSkinReflootId`
    ubyte[2][bracketCount] brackets; /// 3.3.5a: its brackets' lowest and highest levels (PvpDifficulty.dbc), or none
    ubyte bracketsKnown;             /// how many of `brackets` there are (0: ten levels each)
}

/// Where a player (or a copy) stands, as `SMSG_BATTLEFIELD_STATUS` says it.
enum BattlegroundStatus : ubyte
{
    none = 0,
    waitQueue = 1,  /// waiting in a queue
    waitJoin = 2,   /// invited, or (a copy) made and not started
    inProgress = 3,
    waitLeave = 4,  /// (a copy) over: its players leave
}

/// Level brackets of a battleground (ten levels each), and queues a player may wait in at once.
/// (2.4.3 has seven: level 70 is a bracket of its own, CMaNGOS-tbc `MAX_BATTLEGROUND_BRACKETS`; 3.3.5a's come from
/// PvpDifficulty.dbc, up to sixteen: an arena's are five levels each)
enum uint bracketCount = isWotlk ? 16 : isTbc ? 7 : 6,
    queueSlots = 3;

/// The slots a player may use: 3.3.5a's two (patch 3.2.2: "no more than two Battlegrounds at a time"; TrinityCore
/// 3.3.5's `PLAYER_MAX_BATTLEGROUND_QUEUES`), in records of three all the same.
enum size_t usableSlots = isWotlk ? 2 : queueSlots;

/// How long an invitation lasts, and when the invited are reminded (with 20 seconds left). 3.3.5a's 40 seconds: patch
/// 3.2.2's "reduced to 40 seconds when not already in a Battleground" (its 20 seconds for one already in one is not
/// told apart here).
enum Duration inviteTime = (isWotlk ? 40 : 80).seconds, remindAfter = (isWotlk ? 20 : 60).seconds;

/// Invited players whose waits make the average wait.
enum uint waitSamples = 10;

/// The bracket of `level`: ten levels each from the minimum, the last holding the rest.
ubyte bracketOf(const ref BattlegroundTemplate t, uint level) pure nothrow @nogc @safe
{
    foreach_reverse (i; 0 .. t.bracketsKnown)
        if (level >= t.brackets[i][0])
            return cast(ubyte) i;
    if (level < t.minLevel)
        return 0;
    const b = (level - t.minLevel) / 10;
    return cast(ubyte)(b >= bracketCount ? bracketCount - 1 : b);
}

/// The lowest and the highest level of bracket `b` of `t`.
ubyte[2] bracketLevels(const ref BattlegroundTemplate t, uint b) pure nothrow @nogc @safe
{
    if (b < t.bracketsKnown)
        return t.brackets[b];
    const low = t.minLevel + 10 * b, high = low + 9;
    return [cast(ubyte) low, cast(ubyte)(b + 1 >= bracketCount || high > t.maxLevel ? t.maxLevel : high)];
}

/// Whether a player of `level` may queue for it (asked at the battlemaster).
bool levelAllowed(const ref BattlegroundTemplate t, uint level) pure nothrow @nogc @safe
{
    return level >= t.minLevel && level <= t.maxLevel;
}


/// See the module documentation.
final class BattlegroundQueue
{
    import dmangos.world.instances.ratedarenaqueue : RatedArenaQueue;

    mixin RatedArenaQueue;
    /// Sends a packet to a player, on the node it was last heard from (if not found nearer).
    void delegate(ulong guid, ushort node, Opcode opcode, const(ubyte)[] body_) deliver;
    /// Looks up the player's current node, including any move since its last queue command.
    ushort delegate(ulong guid) currentNode;
    /// A new copy's instance id (the cluster's); false if none can be had now.
    bool delegate(out uint id) newInstanceId;
    MonoTime delegate() clock;
    /// 2.4.3: a player left a rated match's invitation (declined, ran out, logged out): its forfeit, to be written to
    /// the team's realm. Null: not written (tests, a queue with no database).
    void delegate(const imported!"dmangos.world.data.database".ArenaForfeitRecord) forfeited;
    /// `battleground_template`, by type.
    BattlegroundTemplate[ubyte] templates;
    /// Testing (`.debug bg`): one player of either team makes a copy.
    bool testing;
    /// 2.4.3's arena testing (`.arena testing`): every arena match is one against one, rated teams of any rating.
    bool arenaTesting;
    /// Same-faction battlegrounds (`classic_changes.same_faction_battleground_seconds`): after this long, waiting
    /// groups fill the other faction's short side (`sameFactionSides`); zero: never.
    Duration sameFactionAfter;

    /// Where a player is with one of its queue slots.
    enum Stage : ubyte { queued, invited, inside }

    /// A queue slot: a type queued for, and how far it got.
    struct Ticket
    {
        BattlegroundType type;
        Stage stage;
        uint instance;   /// invited to or inside
        Waiting group;   /// while waiting or invited
        ubyte team;      /// inside, for retries of the accepted invitation
        ubyte arenaType; /// 2.4.3: an arena queue's size (2, 3, 5); the queue is `allArenas` and this
    }

    /// Players who queued together.
    static final class Waiting
    {
        ulong[] players;
        ubyte team;           /// 0 the Alliance, 1 the Horde
        BattlegroundType type;
        ubyte bracket;
        uint desired;         /// the client instance id asked for; 0 any
        MonoTime joined;
        uint invitedTo;       /// 0: not invited
        MonoTime inviteEnds;
        bool reminded;
        ubyte arenaType;      /// 2.4.3: an arena group's size (0: a battleground's)
        bool rated;           /// ... for a rated match, as arena team `arenaTeam` (of the first player's realm)
        uint arenaTeam;
        uint rating;          /// the rating it is matched by
    }

    /// A copy of a battleground, as the queue knows it.
    struct Running
    {
        uint instance;
        BattlegroundType type;
        ubyte bracket;
        uint clientId;          /// the number players see
        uint[2] invited;        /// invited and inside, by team
        BattlegroundStatus status;
        MonoTime made;
        ulong mapEpoch;         /// the map grant which reported the live copy
        ArenaMatch arena;       /// 2.4.3: an arena's match (`arenaType` 0: a battleground)
        bool random;            /// 3.3.5a: a Random Battleground match, filled from that queue's bracket `randomBracket`
        ubyte randomBracket;

        /// The queue it takes its players from, and that queue's bracket.
        BattlegroundType queue() const pure nothrow @nogc @safe
        {
            return arena.arenaType ? BattlegroundType.allArenas : random ? BattlegroundType.randomBattleground : type;
        }
        /// ditto
        ubyte queueBracket() const pure nothrow @nogc @safe { return random ? randomBracket : bracket; }
    }

    /// An arena match: its size, whether rated, and each side's team (gold 0, green 1) and rating.
    struct ArenaMatch
    {
        ubyte arenaType;
        bool rated;
        uint[2] teams;
        uint[2] ratings;
        uint[2] realms;  /// each team's realm
    }

    private
    {
        Ticket[queueSlots][ulong] tickets;
        ushort[ulong] nodes;
        MonoTime[ulong] lostNodes; // keyed by realm ID and node ID
        Waiting[][2][bracketCount][battlegroundTypeCount] waiting; // [type][bracket][team]
        Running[uint] running;
        uint[waitSamples][bracketCount][2][battlegroundTypeCount] waitTimes; // [type][team][bracket]
        uint[bracketCount][2][battlegroundTypeCount] waitNext;
        RealmServiceCheckpoint durable;
    }

    // Group references in tickets become one-based indexes into the ordered group list.
    private static struct SavedGroup
    {
        ulong[] players;
        ubyte team;
        BattlegroundType type;
        ubyte bracket;
        uint desired;
        long joined;
        uint invitedTo;
        long inviteEnds;
        bool reminded;
    }

    private static struct SavedTicket
    {
        BattlegroundType type;
        Stage stage;
        uint instance;
        uint group;
        ubyte team;
    }

    private static struct SavedPlayer
    {
        ulong guid;
        ushort node;
        SavedTicket[queueSlots] slots;
    }

    private static struct SavedCopy
    {
        uint instance;
        BattlegroundType type;
        ubyte bracket;
        uint clientId;
        uint[2] invited;
        BattlegroundStatus status;
        long made;
    }

    private static struct SavedQueue
    {
        SavedGroup[] groups;
        SavedPlayer[] players;
        SavedCopy[] copies;
        SavedLostNode[] lost;
        typeof(waitTimes) waitTimes_;
        typeof(waitNext) waitNext_;
        bool testing;
    }

    private static struct SavedLostNode
    {
        ulong key;
        long deadline;
    }

    /// 2.4.3's arena state, after the map epochs (a queue saved before has none): each group's (in the groups'
    /// order), each player's slots' sizes (in the players' order), each arena copy's match.
    private static struct SavedArena
    {
        static struct Group
        {
            ubyte arenaType;
            bool rated;
            uint arenaTeam, rating;
        }

        static struct Copy
        {
            uint instance;
            ArenaMatch match;
        }

        Group[] groups;
        ubyte[queueSlots][] slots;
        Copy[] copies;
    }

    private static struct SavedMapEpoch
    {
        uint instance;
        ulong epoch;
    }

    /// Capture the queue for a handoff. Times are offsets in 100 ns units from this node's clock.
    private ubyte[] saveState() const
    {
        import dmangos.plaindata : encode;

        const now = clock();
        SavedQueue state;
        uint[const(Waiting)] groupIds;
        foreach (ref byBracket; waiting)
            foreach (ref byTeam; byBracket)
                foreach (list; byTeam)
                    foreach (g; list)
                    {
                        state.groups ~= SavedGroup(g.players.dup, g.team, g.type, g.bracket, g.desired,
                            (g.joined - now).total!"hnsecs", g.invitedTo,
                            g.invitedTo ? (g.inviteEnds - now).total!"hnsecs" : 0, g.reminded);
                        groupIds[g] = cast(uint) state.groups.length;
                    }
        foreach (guid, ref slots; tickets)
        {
            SavedPlayer player;
            player.guid = guid;
            player.node = currentNode is null ? 0 : currentNode(guid);
            if (!player.node)
                player.node = nodes.get(guid, 0);
            foreach (i, ref slot; slots)
                player.slots[i] = SavedTicket(slot.type, slot.stage, slot.instance,
                    slot.group is null ? 0 : groupIds[slot.group], slot.team);
            state.players ~= player;
        }
        foreach (ref copy; running)
            state.copies ~= SavedCopy(copy.instance, copy.type, copy.bracket, copy.clientId, copy.invited,
                copy.status, (copy.made - now).total!"hnsecs");
        foreach (key, deadline; lostNodes)
            state.lost ~= SavedLostNode(key, (deadline - now).total!"hnsecs");
        state.waitTimes_ = waitTimes;
        state.waitNext_ = waitNext;
        state.testing = testing;
        ubyte[] bytes;
        encode(bytes, state);
        SavedMapEpoch[] epochs;
        foreach (ref copy; running)
            if (copy.mapEpoch)
                epochs ~= SavedMapEpoch(copy.instance, copy.mapEpoch);
        encode(bytes, epochs);
        SavedArena arena;
        foreach (ref byBracket; waiting)
            foreach (ref byTeam; byBracket)
                foreach (list; byTeam)
                    foreach (g; list)
                        arena.groups ~= SavedArena.Group(g.arenaType, g.rated, g.arenaTeam, g.rating);
        foreach (guid, ref slots; tickets)
        {
            ubyte[queueSlots] sizes;
            foreach (i, ref slot; slots)
                sizes[i] = slot.arenaType;
            arena.slots ~= sizes;
        }
        foreach (ref copy; running)
            if (copy.arena.arenaType)
                arena.copies ~= SavedArena.Copy(copy.instance, copy.arena);
        encode(bytes, arena);
        encode(bytes, arenaTesting);
        SavedMapEpoch[] randomCopies; // 3.3.5a's Random Battleground matches: each its queue bracket (as `epoch`)
        foreach (ref copy; running)
            if (copy.random)
                randomCopies ~= SavedMapEpoch(copy.instance, copy.randomBracket);
        encode(bytes, randomCopies);
        const closedRealms = ratedSeasonClosed.keys;
        encode(bytes, closedRealms);
        return bytes;
    }

    /// Restore a fresh queue using this node's clock, templates and callbacks.
    private void restoreState(const(ubyte)[] bytes, Duration elapsed = Duration.zero)
    {
        import dmangos.plaindata : decode;

        if (!bytes.length)
            return;
        SavedQueue state;
        decode(bytes, state);
        tickets = null;
        nodes = null;
        running = null;
        lostNodes = null;
        waiting = typeof(waiting).init;
        const now = clock() - elapsed;
        auto groups = new Waiting[state.groups.length + 1];
        foreach (i, ref saved; state.groups)
        {
            auto g = new Waiting;
            g.players = saved.players;
            g.team = saved.team;
            g.type = saved.type;
            g.bracket = saved.bracket;
            g.desired = saved.desired;
            g.joined = now + saved.joined.hnsecs;
            g.invitedTo = saved.invitedTo;
            if (g.invitedTo)
                g.inviteEnds = now + saved.inviteEnds.hnsecs;
            g.reminded = saved.reminded;
            waiting[g.type][g.bracket][g.team] ~= g;
            groups[i + 1] = g;
        }
        foreach (ref player; state.players)
        {
            Ticket[queueSlots] slots;
            foreach (i, ref slot; player.slots)
                slots[i] = Ticket(slot.type, slot.stage, slot.instance, groups[slot.group], slot.team);
            tickets[player.guid] = slots;
            nodes[player.guid] = player.node;
        }
        foreach (ref copy; state.copies)
            running[copy.instance] = Running(copy.instance, copy.type, copy.bracket, copy.clientId, copy.invited,
                copy.status, now + copy.made.hnsecs);
        if (bytes.length) // queues saved before map-owner reconciliation have no grant stamps
        {
            SavedMapEpoch[] epochs;
            decode(bytes, epochs);
            foreach (ref stamp; epochs)
                if (auto copy = stamp.instance in running)
                    copy.mapEpoch = stamp.epoch;
        }
        if (bytes.length) // queues saved before arenas have none
        {
            SavedArena arena;
            decode(bytes, arena);
            foreach (i, ref a; arena.groups)
                if (i + 1 < groups.length)
                {
                    groups[i + 1].arenaType = a.arenaType;
                    groups[i + 1].rated = a.rated;
                    groups[i + 1].arenaTeam = a.arenaTeam;
                    groups[i + 1].rating = a.rating;
                }
            foreach (i, ref player; state.players)
                if (i < arena.slots.length)
                    foreach (j, size; arena.slots[i])
                        tickets[player.guid][j].arenaType = size;
            foreach (ref c; arena.copies)
                if (auto copy = c.instance in running)
                    copy.arena = c.match;
        }
        if (bytes.length) // (saved before arena testing: off)
            decode(bytes, arenaTesting);
        SavedMapEpoch[] randomCopies;
        if (bytes.length) // (saved before the Random Battleground: none)
            decode(bytes, randomCopies);
        foreach (ref r; randomCopies)
            if (auto copy = r.instance in running)
            {
                copy.random = true;
                copy.randomBracket = cast(ubyte) r.epoch;
            }
        ratedSeasonClosed = null;
        if (bytes.length)
        {
            uint[] offseason;
            decode(bytes, offseason);
            foreach (realm; offseason)
                ratedSeasonClosed[realm] = true;
        }
        foreach (ref lost; state.lost)
            lostNodes[lost.key] = now + lost.deadline.hnsecs;
        waitTimes = state.waitTimes_;
        waitNext = state.waitNext_;
        testing = state.testing;
    }

    /// Players waiting or invited in all queues.
    @property size_t queuedPlayers() const
    {
        size_t n;
        foreach (ref byBracket; waiting)
            foreach (ref byTeam; byBracket)
                foreach (list; byTeam)
                    foreach (g; list)
                        n += g.players.length;
        return n;
    }

    /// The copies known.
    @property const(Running[uint]) copies() const
    {
        return running;
    }

    /// The slots of player `guid`.
    const(Ticket)[] ticketsOf(ulong guid) const
    {
        if (auto t = guid in tickets)
            return (*t)[];
        return null;
    }

    /**
     * A player joins at a battlemaster (its node has checked it may: no Deserter): queues
     * it for `type`, in the bracket of `level`, as `team` (0 the Alliance). Silent if it already waits
     * for that type or has no free slot.
     */
    void join(ulong guid, ushort node, ubyte team, uint level, BattlegroundType type, uint desired)
    {
        const t = type in templates;
        if (t is null || team > 1 || isArena(type))
            return;
        nodes[guid] = node;
        if (const refused = randomConflict(guid, type))
            return send(guid, groupJoinedBattleground(-cast(int) refused));
        tickets.require(guid, (Ticket[queueSlots]).init);
        int slot = -1;
        foreach (i, ref s; tickets[guid][0 .. usableSlots])
        {
            if (s.type == type)
                return; // already queued
            if (s.type == BattlegroundType.none && slot < 0)
                slot = cast(int) i;
        }
        if (slot < 0)
            return; // all its slots used
        auto g = new Waiting;
        g.players = [guid];
        g.team = team;
        g.type = type;
        g.bracket = bracketOf(*t, level);
        g.desired = desired;
        g.joined = clock();
        waiting[type][g.bracket][team] ~= g;
        tickets[guid][slot] = Ticket(type, Stage.queued, 0, g);
        send(guid, battlefieldStatus(slot, type, 0, BattlegroundStatus.waitQueue, averageWait(type, team, g.bracket), 0));
        update(type, g.bracket);
    }

    /// The `SMSG_GROUP_JOINED_BATTLEGROUND` results the queue decides (the others are the group's node's).
    enum JoinError : ubyte
    {
        ok = 0,
        memberAlreadyInQueue = 6,
        allQueuesUsed = 8,
        arenaSeasonClosed = 255, /// Handled by the arena battlemaster before a wire error is sent.
        inRandomQueue = 14,  /// 3.3.5a: "Can't do that while in a Random Battleground queue" (TrinityCore 3.3.5's
        inOtherQueue = 15,   /// ERR_IN_RANDOM_BG, ERR_IN_NON_RANDOM_BG, negated in SMSG_GROUP_JOINED_BATTLEGROUND)
    }

    /**
     * 3.3.5a (patch 3.3.3): "players may not queue for specific Battlegrounds and a random Battleground simultaneously":
     * the refusal of `guid` joining `type`, else `ok`.
     */
    private JoinError randomConflict(ulong guid, BattlegroundType type) const
    {
        if (auto mine = guid in tickets)
            foreach (ref s; (*mine)[0 .. usableSlots])
                if (isWotlk && s.type != BattlegroundType.none && s.type != type)
                {
                    if (s.type == BattlegroundType.randomBattleground)
                        return JoinError.inRandomQueue;
                    if (type == BattlegroundType.randomBattleground)
                        return JoinError.inOtherQueue;
                }
        return JoinError.ok;
    }

    /**
     * A group joins at a battlemaster (its node has checked size, faction, levels and Deserter):
     * its members queue as one, in the bracket of `level`, unless one already waits for `type` or has
     * no free slot. Each is told its slot and `SMSG_GROUP_JOINED_BATTLEGROUND`.
     */
    JoinError joinGroup(const(ulong)[] players, const(ushort)[] playerNodes, ubyte team, uint level,
        BattlegroundType type, uint desired)
    {
        const t = type in templates;
        if (t is null || team > 1 || players.length == 0 || isArena(type))
            return JoinError.ok;
        foreach (p; players)
        {
            if (slotOf(p, type) >= 0)
                return JoinError.memberAlreadyInQueue;
            if (const refused = randomConflict(p, type))
                return refused;
            if (auto mine = p in tickets)
            {
                bool free;
                foreach (ref s; (*mine)[0 .. usableSlots])
                    free = free || s.type == BattlegroundType.none;
                if (!free)
                    return JoinError.allQueuesUsed;
            }
        }
        auto g = new Waiting;
        g.players = players.dup;
        g.team = team;
        g.type = type;
        g.bracket = bracketOf(*t, level);
        g.desired = desired;
        g.joined = clock();
        waiting[type][g.bracket][team] ~= g;
        foreach (i, p; players)
        {
            nodes[p] = i < playerNodes.length ? playerNodes[i] : 0;
            tickets.require(p, (Ticket[queueSlots]).init);
            int slot = -1;
            foreach (j, ref s; tickets[p][0 .. usableSlots])
                if (s.type == BattlegroundType.none && slot < 0)
                    slot = cast(int) j;
            tickets[p][slot] = Ticket(type, Stage.queued, 0, g);
            send(p, battlefieldStatus(slot, type, 0, BattlegroundStatus.waitQueue, averageWait(type, team, g.bracket), 0));
            send(p, groupJoinedBattleground(cast(int) battlegroundWireId(type)));
        }
        update(type, g.bracket);
        return JoinError.ok;
    }

    /**
     * 2.4.3: players join an arena queue of `arenaType` (2, 3, 5) at an arena battlemaster, alone or as their group
     * (`asGroup`), for a skirmish or (`rated`) as arena team `arenaTeam` of their realm, matched by `rating`. Their node
     * has checked the group (its size, its members in the team, Deserter); the queue checks their slots.
     */
    JoinError joinArena(const(ulong)[] players, const(ushort)[] playerNodes, ubyte team, uint level, ubyte arenaType,
        bool rated, uint arenaTeam, uint rating, bool asGroup)
    {
      static if (!isTbc)
        return JoinError.ok;
      else
      {
        enum type = BattlegroundType.allArenas;
        const t = type in templates;
        if (t is null || team > 1 || players.length == 0 || !arenaType)
            return JoinError.ok;
        if (rated && (cast(uint)(players[0] >> 32) in ratedSeasonClosed))
            return JoinError.arenaSeasonClosed;
        foreach (p; players)
        {
            if (slotOf(p, type, arenaType) >= 0)
                return JoinError.memberAlreadyInQueue;
            if (auto mine = p in tickets)
            {
                bool free;
                foreach (ref slot; (*mine)[0 .. usableSlots])
                    free = free || slot.type == BattlegroundType.none;
                if (!free)
                    return JoinError.allQueuesUsed;
            }
        }
        auto g = new Waiting;
        g.players = players.dup;
        g.team = team;
        g.type = type;
        g.bracket = bracketOf(*t, level);
        g.joined = clock();
        g.arenaType = arenaType;
        g.rated = rated;
        g.arenaTeam = arenaTeam;
        g.rating = rating;
        waiting[type][g.bracket][team] ~= g;
        foreach (i, p; players)
        {
            nodes[p] = i < playerNodes.length ? playerNodes[i] : 0;
            tickets.require(p, (Ticket[queueSlots]).init);
            int slot = -1;
            foreach (j, ref s; tickets[p][0 .. usableSlots])
                if (s.type == BattlegroundType.none && slot < 0)
                    slot = cast(int) j;
            tickets[p][slot] = Ticket(type, Stage.queued, 0, g, 0, arenaType);
            send(p, battlefieldStatus(slot, type, 0,
                BattlegroundStatus.waitQueue, averageWait(type, team, g.bracket), 0, alliance: false, arenaOf(arenaType, 0, g)));
            if (asGroup)
                send(p, groupJoinedBattleground(cast(int) battlegroundWireId(type)));
        }
        updateArena(g.bracket, arenaType, rated);
        return JoinError.ok;
      }
    }

    /// What `port` answers: where the player goes, if it goes.
    struct Entry
    {
        bool enter;
        uint instance;
        ubyte team;
        BattlegroundType type;    /// the copy's (an arena's map, not the queue's `allArenas`)
        bool requiresLiveCopy;
        ArenaMatch arena;         /// 2.4.3: an arena's match
    }

    /**
     * `CMSG_BATTLEFIELD_PORT`: player `guid` accepts (`enter`) its invitation to `type`, or leaves
     * that queue. Accepted, the player stays counted in the copy; the answer says which.
     */
    Entry port(ulong guid, ushort node, BattlegroundType type, bool enter, ubyte arenaType = 0)
    {
        nodes[guid] = node;
        const slot = slotOf(guid, type, arenaType);
        if (slot < 0)
            return Entry.init;
        auto ticket = &tickets[guid][slot];
        if (!enter)
        {
            if (ticket.stage == Stage.inside)
                return Entry.init; // leaving a copy is the copy's (`CMSG_LEAVE_BATTLEFIELD`)
            forfeitIfRated(guid, slot);
            leaveQueue(guid, slot, Yes.tell);
            forgetIfIdle(guid);
            return Entry.init;
        }
        if (ticket.stage == Stage.inside && ticket.instance in running)
        {
            const copy = running[ticket.instance];
            return Entry(true, ticket.instance, ticket.team, copy.type,
                copy.mapEpoch || copy.status >= BattlegroundStatus.inProgress, copy.arena);
        }
        if (ticket.stage != Stage.invited)
            return Entry.init;
        auto copy = ticket.instance in running;
        if (copy is null)
        {
            leaveQueue(guid, slot, Yes.tell);
            forgetIfIdle(guid);
            return Entry.init;
        }
        const team = ticket.group.team;
        removeFromGroup(guid, ticket.group);
        *ticket = Ticket(type, Stage.inside, copy.instance, null, team, arenaType);
        send(guid, battlefieldStatus(slot, type, copy.clientId, BattlegroundStatus.inProgress, 0,
            sinceMs(copy.made), team == 0, arenaOf(copy.arena.arenaType, copy.instance)));
        return Entry(true, copy.instance, team, copy.type, copy.mapEpoch || copy.status >= BattlegroundStatus.inProgress,
            copy.arena);
    }

    /// The client asks for its queues: every slot's state, sent again.
    void status(ulong guid, ushort node)
    {
        nodes[guid] = node;
        auto mine = guid in tickets;
        // The 1.12 client clears its objective columns on an empty-slot packet, even
        // for another slot. Clear stale slots before announcing the active match.
        foreach (uint i; 0 .. queueSlots)
            if (mine is null || (*mine)[i].type == BattlegroundType.none)
                send(guid, battlefieldStatus(i, BattlegroundType.none, 0, BattlegroundStatus.none));
        if (mine is null)
            return;
        const now = clock();
        foreach (i, const ref t; *mine)
        {
            if (t.type == BattlegroundType.none)
                continue;
            final switch (t.stage)
            {
            case Stage.queued:
                send(guid, battlefieldStatus(cast(uint) i, t.type, 0, BattlegroundStatus.waitQueue,
                    averageWait(t.type, t.group.team, t.group.bracket), sinceMs(t.group.joined), alliance: false, arenaOf(t.arenaType, 0, t.group)));
                break;
            case Stage.invited:
                const left = t.group.inviteEnds > now ? (t.group.inviteEnds - now).total!"msecs" : 0;
                send(guid, battlefieldStatus(cast(uint) i, t.type, clientIdOf(t.instance),
                    BattlegroundStatus.waitJoin, cast(uint) left, 0, alliance: false, arenaOf(t.arenaType, t.instance, t.group)));
                break;
            case Stage.inside:
                sendMatchStatus(guid, cast(uint) i, t);
                break;
            }
        }
    }

    private void sendMatchStatus(ulong guid, uint slot, const ref Ticket ticket)
    {
        if (auto copy = ticket.instance in running)
            send(guid, battlefieldStatus(slot, ticket.type, copy.clientId, BattlegroundStatus.inProgress,
                0, sinceMs(copy.made), ticket.team == 0, arenaOf(ticket.arenaType, ticket.instance)));
    }

    /// The player logged out: it leaves every queue (a copy it is in keeps it a while).
    void logout(ulong guid)
    {
        auto mine = guid in tickets;
        if (mine is null)
            return;
        foreach (i, ref t; *mine)
            if (t.type != BattlegroundType.none && t.stage != Stage.inside)
            {
                forfeitIfRated(guid, cast(int) i);
                leaveQueue(guid, cast(int) i, No.tell);
            }
        forgetIfIdle(guid);
    }

    /// Give connections and presence from a moving player time to reach this host.
    void nodeLost(uint realm, ushort node)
    {
        lostNodes[(cast(ulong) realm << 16) | node] = clock() + nodeLossGrace;
    }

    private Duration nodeLossGrace = 5.seconds;

    /// The `SMSG_BATTLEFIELD_LIST`: the copies of `type` in the bracket of `level`.
    void list(ulong guid, ushort node, ulong battlemaster, BattlegroundType type, uint level, bool fromPvpPanel = false)
    {
        const t = type in templates;
        if (t is null)
            return;
        nodes[guid] = node;
        const bracket = bracketOf(*t, level);
        uint[] ids;
        foreach (ref copy; running)
            if (copy.type == type && copy.bracket == bracket && copy.status < BattlegroundStatus.waitLeave && !copy.random)
                ids ~= copy.clientId;
        import std.algorithm.sorting : sort;

        ids.sort();
        send(guid, battlefieldList(battlemaster, type, ids, fromPvpPanel));
    }

    /**
     * From the copy's node: player `guid` of `team` left copy
     * `instance`. Its slot is free again, and so is its place in the copy.
     */
    void left(uint instance, ulong guid, ubyte team)
    {
        auto copy = instance in running;
        if (auto mine = guid in tickets)
            foreach (i, ref t; *mine)
                if (t.stage == Stage.inside && t.instance == instance)
                {
                    if (copy !is null && team < 2 && copy.invited[team])
                        --copy.invited[team];
                    send(guid, battlefieldStatus(cast(uint) i, t.type, 0, BattlegroundStatus.none));
                    t = Ticket.init;
                }
        forgetIfIdle(guid);
        if (copy !is null && copy.status < BattlegroundStatus.waitLeave)
            update(copy.queue, copy.queueBracket);
    }

    /// From the copy's node: copy `instance` started, ended (`waitLeave`) or closed (`none`).
    void changed(uint instance, BattlegroundStatus status, ulong mapEpoch = 0)
    {
        auto copy = instance in running;
        if (copy is null)
            return;
        if (status == BattlegroundStatus.none)
        {
            const type = copy.queue, bracket = copy.queueBracket;
            const arenaType = copy.arena.arenaType;
            running.remove(instance);
            foreach (guid; tickets.keys)
            {
                const slot = slotOf(guid, type, arenaType);
                if (slot < 0 || tickets[guid][slot].instance != instance)
                    continue;
                leaveQueue(guid, slot, Yes.tell, No.refill);
                forgetIfIdle(guid);
            }
            update(type, bracket);
            return;
        }
        copy.status = status;
        copy.mapEpoch = mapEpoch;
    }

    /// Reconcile the queue with the copy IDs the current map owner actually restored.
    private bool reconcileMap(BattlegroundType type, ulong epoch, const(BattlegroundChanged)[] live)
    {
        import dmangos.log : info;

        bool changed_;
        foreach (ref match; live)
            if (auto copy = match.instance in running)
                if (copy.type == type && copy.mapEpoch < epoch
                    && match.status >= BattlegroundStatus.waitJoin && match.status <= BattlegroundStatus.waitLeave)
                {
                    changed(match.instance, cast(BattlegroundStatus) match.status, epoch);
                    changed_ = true;
                }
        foreach (instance; running.keys)
        {
            auto copy = &running[instance];
            if (copy.type == type && copy.mapEpoch < epoch
                && (copy.mapEpoch || copy.status >= BattlegroundStatus.inProgress))
            {
                info!"battleground: copy %s was interrupted by loss of its map host"(instance);
                changed(instance, BattlegroundStatus.none);
                changed_ = true;
            }
        }
        return changed_;
    }

    /// From the copy's node, before it closes an empty copy: how many may still come (invited).
    uint invited(uint instance) const
    {
        if (auto copy = instance in running)
        {
            uint waitingFor;
            foreach (ref byTeam; waiting[copy.queue][copy.queueBracket])
                foreach (g; byTeam)
                    if (g.invitedTo == instance)
                        waitingFor += cast(uint) g.players.length;
            return waitingFor;
        }
        return 0;
    }

    /**
     * `.battleground forcestart`: a copy for whoever waits, in every
     * queue, however few.
     */
    void forceStart()
    {
        const was = testing;
        testing = true;
        scope (exit)
            testing = was;
        foreach (type; [1, 2, 3] ~ (isWotlk ? [cast(int) BattlegroundType.randomBattleground] : null))
            foreach (bracket; 0 .. bracketCount)
                if (waiting[type][bracket][0].length || waiting[type][bracket][1].length)
                    update(cast(BattlegroundType) type, cast(ubyte) bracket);
        refreshArenas();
    }

    /// 2.4.3: every arena queue's turn.
    void refreshArenas()
    {
        static if (isTbc)
            foreach (bracket; 0 .. bracketCount)
                foreach (arenaType; arenaTypes)
                    foreach (rated; [false, true])
                        updateArena(cast(ubyte) bracket, arenaType, rated);
    }

    /// The queue's own time: invitations reminded of and run out.
    void tick()
    {
        const now = clock();
        Waiting[] expired;
        foreach (ref byBracket; waiting)
            foreach (ref byTeam; byBracket)
                foreach (list; byTeam)
                    foreach (g; list)
                    {
                        if (!g.invitedTo)
                            continue;
                        if (now >= g.inviteEnds)
                            expired ~= g;
                        else if (!g.reminded && now >= g.inviteEnds - (inviteTime - remindAfter))
                        {
                            g.reminded = true; // the reminder of the invitation
                            foreach (p; g.players)
                            {
                                const slot = slotOf(p, g.type, g.arenaType);
                                if (slot >= 0)
                                    send(p, battlefieldStatus(slot, g.type, clientIdOf(g.invitedTo),
                                        BattlegroundStatus.waitJoin, cast(uint)(inviteTime - remindAfter).total!"msecs", 0, alliance: false, arenaOf(g.arenaType, g.invitedTo, g)));
                            }
                        }
                    }
        foreach (g; expired) // invitations not accepted in time
            foreach (p; g.players.dup)
            {
                const slot = slotOf(p, g.type, g.arenaType);
                if (slot >= 0)
                {
                    forfeitIfRated(p, slot);
                    leaveQueue(p, slot, Yes.tell);
                }
                forgetIfIdle(p);
            }
        foreach (key; lostNodes.keys)
            if (lostNodes[key] <= now)
            {
                pruneLostNode(cast(uint)(key >> 16), cast(ushort) key);
                lostNodes.remove(key);
            }
        // Same-faction battlegrounds: a wait that ran long matches without a new join.
        if (sameFactionAfter > Duration.zero)
            foreach (type, ref byBracket; waiting)
                foreach (bracket, ref byTeam; byBracket)
                    if (byTeam[0].length || byTeam[1].length)
                        update(cast(BattlegroundType) type, cast(ubyte) bracket);
    }

private:
    void pruneLostNode(uint realm, ushort node)
    {
        bool[bracketCount][battlegroundTypeCount] vacated;
        foreach (guid; nodes.keys)
        {
            if (guid >> 32 != realm || nodes[guid] != node)
                continue;
            if (const online = currentNode is null ? 0 : currentNode(guid))
            {
                nodes[guid] = online;
                continue;
            }
            nodes.remove(guid);
            if (auto mine = guid in tickets)
                foreach (i, ref t; *mine)
                    if (t.type != BattlegroundType.none && t.stage != Stage.inside)
                    {
                        vacated[t.type][t.group.bracket] = true;
                        leaveQueue(guid, cast(int) i, No.tell, No.refill);
                    }
            forgetIfIdle(guid);
        }
        foreach (type, byBracket; vacated)
            foreach (bracket, changed; byBracket)
                if (changed)
                    update(cast(BattlegroundType) type, cast(ubyte) bracket);
    }

    void send(ulong guid, const Packet packet)
    {
        if (deliver !is null)
            deliver(guid, nodes.get(guid, 0), packet.opcode, packet.body_);
    }

    /// What a status says of arena queue `arenaType` (none for a battleground's): rated, and the match's map.
    ArenaStatus arenaOf(ubyte arenaType, uint instance,
        const Waiting g = null) const
    {
        typeof(return) a;
        if (!arenaType)
        {
            if (auto copy = instance in running) // a Random Battleground match's map, once it has one
                if (copy.random)
                    a.map = battlegroundMaps[copy.type];
            return a;
        }
        a.arenaType = arenaType;
        if (auto copy = instance in running)
        {
            a.rated = copy.arena.rated;
            a.map = battlegroundMaps[copy.type];
        }
        else if (g !is null)
            a.rated = g.rated;
        return a;
    }

    int slotOf(ulong guid, BattlegroundType type, ubyte arenaType = 0) const
    {
        if (auto mine = guid in tickets)
            foreach (i, ref t; *mine)
                if (t.type == type && t.arenaType == arenaType)
                    return cast(int) i;
        return -1;
    }

    uint clientIdOf(uint instance) const
    {
        if (auto copy = instance in running)
            return copy.clientId;
        return 0;
    }

    uint sinceMs(MonoTime from)
    {
        return cast(uint)(clock() - from).total!"msecs";
    }

    void forgetIfIdle(ulong guid)
    {
        if (auto mine = guid in tickets)
        {
            foreach (ref t; *mine)
                if (t.type != BattlegroundType.none)
                    return;
            tickets.remove(guid);
            nodes.remove(guid);
        }
    }

    /// The player leaves a queue: slot `slot` emptied, the player told.
    /// 2.4.3: player `guid`, invited to a rated match in `slot` and leaving it, forfeits: told to `forfeited`.
    void forfeitIfRated(ulong guid, int slot)
    {
        import dmangos.world.data.database : ArenaForfeitRecord;

        const ticket = tickets[guid][slot];
        auto g = ticket.group;
        if (forfeited is null || ticket.stage != Stage.invited || g is null || !g.rated || !g.invitedTo || g.team > 1)
            return;
        auto copy = g.invitedTo in running;
        if (copy is null || !copy.arena.rated)
            return;
        const side = g.team;
        forfeited(ArenaForfeitRecord(copy.arena.realms[side], copy.instance, copy.arena.teams[side], cast(uint) guid,
            copy.arena.ratings[1 - side]));
    }

    void leaveQueue(ulong guid, int slot, Flag!"tell" tell, Flag!"refill" refill = Yes.refill)
    {
        auto ticket = &tickets[guid][slot];
        const type = ticket.type;
        auto g = ticket.group;
        if (g !is null)
        {
            if (g.invitedTo)
                if (auto copy = g.invitedTo in running)
                    if (copy.invited[g.team])
                        --copy.invited[g.team]; // a place in it again
            removeFromGroup(guid, g);
        }
        *ticket = Ticket.init;
        if (tell)
        {
            send(guid, battlefieldStatus(slot, type, 0, BattlegroundStatus.none));
            // Declining or dropping another queue also clears the active scoreboard at the client.
            foreach (i, const ref t; tickets[guid])
                if (t.type != BattlegroundType.none && t.stage == Stage.inside)
                    sendMatchStatus(guid, cast(uint) i, t);
        }
        if (refill && g !is null)
        {
            if (g.arenaType)
                updateArena(g.bracket, g.arenaType, g.rated);
            else
                update(type, g.bracket);
        }
    }

    void removeFromGroup(ulong guid, Waiting g)
    {
        import std.algorithm.mutation : remove;
        import std.algorithm.searching : countUntil;

        const i = g.players.countUntil(guid);
        if (i >= 0)
            g.players = g.players.remove(i);
        if (g.players.length == 0)
        {
            auto list = &waiting[g.type][g.bracket][g.team];
            const j = (*list).countUntil!(x => x is g);
            if (j >= 0)
                *list = (*list).remove(j);
        }
    }

    /// The average wait: once ten were invited, the average of their waits.
    uint averageWait(BattlegroundType type, ubyte team, ubyte bracket) const
    {
        const samples = waitTimes[type][team][bracket];
        if (samples[waitSamples - 1] == 0)
            return 0;
        ulong sum;
        foreach (s; samples)
            sum += s;
        return cast(uint)(sum / waitSamples);
    }

    /// Invites a waiting group to a copy.
    void invite(Waiting g, ref Running copy)
    {
        const now = clock();
        g.invitedTo = copy.instance;
        g.inviteEnds = now + inviteTime;
        g.reminded = false;
        copy.invited[g.team] += cast(uint) g.players.length;
        auto next = &waitNext[g.type][g.team][g.bracket];
        waitTimes[g.type][g.team][g.bracket][*next] = cast(uint)(now - g.joined).total!"msecs";
        *next = (*next + 1) % waitSamples;
        foreach (p; g.players)
        {
            const slot = slotOf(p, g.type, g.arenaType);
            if (slot < 0)
                continue;
            tickets[p][slot].stage = Stage.invited;
            tickets[p][slot].instance = copy.instance;
            send(p, battlefieldStatus(slot, g.type, copy.clientId, BattlegroundStatus.waitJoin,
                cast(uint) inviteTime.total!"msecs", 0, alliance: false, arenaOf(g.arenaType, copy.instance, g)));
        }
    }

    /// A queue's turn: running copies filled, then a new one made if enough wait.
    void update(BattlegroundType type, ubyte bracket)
    {
        if (isWotlk && type == BattlegroundType.randomBattleground)
            return updateRandom(bracket);
        const t = type in templates;
        if (t is null || isArena(type)) // (an arena's queue is `updateArena`'s; its copies take nobody new)
            return;
        auto lists = &waiting[type][bracket];
        // Running copies with room first, the oldest made first.
        foreach (instance; runningOf(type, bracket))
            if (!running[instance].random)
                fillCopy(*lists, running[instance], *t);
        // A new copy: both teams' first groups, up to enough of each.
        if (sameFactionAfter > Duration.zero && type != BattlegroundType.alteracValley)
            sameFactionSides(*lists, testing ? 1 : t.minPerTeam);
        Waiting[][2] pools;
        uint instance;
        if (!chooseSides(*lists, *t, pools) || newInstanceId is null || !newInstanceId(instance) || instance == 0)
            return; // too few, or no id now: tried again on the next change
        running[instance] = Running(instance, type, bracket, freeClientId(type, bracket), [0, 0],
            BattlegroundStatus.waitJoin, clock());
        foreach (team; 0 .. 2)
            foreach (g; pools[team])
                invite(g, running[instance]);
    }

    /**
     * 3.3.5a: the Random Battleground's turn (patch 3.3.3): its matches with room filled from its queue, then, if
     * enough wait for any of `randomPool`'s battlegrounds (by each one's template), a new match on one of those at
     * random. Its players are not told which until they are invited (the map, to go there).
     */
    void updateRandom(ubyte bracket)
    {
      static if (isWotlk)
      {
        import std.algorithm.sorting : sort;
        import std.random : uniform;

        auto lists = &waiting[BattlegroundType.randomBattleground][bracket];
        foreach (instance; running.keys.sort)
            if (running[instance].random && running[instance].randomBracket == bracket)
                if (const t = running[instance].type in templates)
                    fillCopy(*lists, running[instance], *t);
        BattlegroundType[] ready;
        Waiting[][2][] sides;
        foreach (type; randomPool)
            if (const t = type in templates)
            {
                Waiting[][2] pools;
                if (chooseSides(*lists, *t, pools))
                {
                    ready ~= type;
                    sides ~= pools;
                }
            }
        uint instance;
        if (!ready.length || newInstanceId is null || !newInstanceId(instance) || instance == 0)
            return;
        const pick = uniform(0, ready.length), type = ready[pick], b = bracketOf(templates[type], randomLevel);
        running[instance] = Running(instance, type, b, freeClientId(type, b), [0, 0], BattlegroundStatus.waitJoin,
            clock(), 0, ArenaMatch.init, random: true, randomBracket: bracket);
        foreach (team; 0 .. 2)
            foreach (g; sides[pick][team])
                invite(g, running[instance]);
      }
    }

    /// Copy `copy`'s room on each team, by template `t`, filled from `lists`' groups that fit, the oldest first.
    private void fillCopy(ref Waiting[][2] lists, ref Running copy, const ref BattlegroundTemplate t)
    {
        if (copy.status != BattlegroundStatus.waitJoin && copy.status != BattlegroundStatus.inProgress)
            return;
        foreach (team; 0 .. 2)
        {
            uint room = copy.invited[team] < t.maxPerTeam ? t.maxPerTeam - copy.invited[team] : 0;
            foreach (g; lists[team])
            {
                if (room == 0)
                    break;
                if (g.invitedTo || (g.desired && g.desired != copy.clientId) || g.players.length > room)
                    continue;
                invite(g, copy);
                room -= cast(uint) g.players.length;
            }
        }
    }

    /// A new copy's sides from `lists`, by template `t`: each team's first groups, up to enough; false if too few.
    private bool chooseSides(ref Waiting[][2] lists, const ref BattlegroundTemplate t, out Waiting[][2] pools)
    {
        const least = testing ? 1 : t.minPerTeam;
        uint[2] counts;
        foreach (team; 0 .. 2)
            foreach (g; lists[team])
            {
                if (counts[team] >= least)
                    break;
                if (g.invitedTo || g.desired || counts[team] + g.players.length > t.maxPerTeam)
                    continue;
                pools[team] ~= g;
                counts[team] += cast(uint) g.players.length;
            }
        return testing ? counts[0] + counts[1] > 0 : counts[0] >= least && counts[1] >= least;
    }

    /**
     * 2.4.3: an arena queue's turn (size `arenaType`, rated or not): two sides matched and sent to a new match on
     * one of the three arenas, the first side gold, the second green.
     *
     * A skirmish's side is groups of one faction (the oldest first) of exactly the size; the two sides may be of
     * either faction, and of any realm of the battlegroup. A rated match is two teams, the one that waited longest
     * against the first other whose rating is within `arenaRatingWindow` of its, or any once either waited
     * `arenaRatingDiscard` (CMaNGOS-tbc `BattleGroundQueueItem::Update`).
     */
    void updateArena(ubyte bracket, ubyte arenaType, bool rated)
    {
      static if (isTbc)
      {
        import std.algorithm.sorting : sort;
        import std.random : uniform;

        enum q = BattlegroundType.allArenas;
        if (q !in templates)
            return;
        const size = testing || arenaTesting ? 1 : arenaType;
        Waiting[][2] byFaction;
        foreach (team; 0 .. 2)
            foreach (g; waiting[q][bracket][team])
                if (!g.invitedTo && g.arenaType == arenaType && g.rated == rated)
                    byFaction[team] ~= g;
        Waiting[][] sides;
        if (rated)
            sides = ratedPair(byFaction[0] ~ byFaction[1]);
        else
        {
            foreach (team; 0 .. 2)
                sides ~= completeSides(byFaction[team], size);
            sides.sort!((a, b) => a[0].joined < b[0].joined);
        }
        if (sides.length < 2)
            return;
        uint instance;
        if (newInstanceId is null || !newInstanceId(instance) || instance == 0)
            return;
        const map = arenaMaps[uniform(0, arenaMaps.length)];
        ArenaMatch match;
        match.arenaType = arenaType;
        match.rated = rated;
        foreach (i; 0 .. 2)
        {
            match.teams[i] = sides[i][0].arenaTeam;
            match.ratings[i] = sides[i][0].rating;
            match.realms[i] = cast(uint)(sides[i][0].players[0] >> 32);
        }
        running[instance] = Running(instance, map, bracket, freeClientId(map, bracket), [0, 0],
            BattlegroundStatus.waitJoin, clock(), 0, match);
        foreach (ubyte side; 0 .. 2)
            foreach (g; sides[side])
            {
                moveToSide(g, side);
                invite(g, running[instance]);
            }
      }
    }

    /**
     * Sides of exactly `size` players from `pool` (one faction's groups, in the order they joined): each the earliest
     * groups that add up to it, searched in join order (a group that would not fit with the older ones is matched
     * with others), among the first `searchDepth` groups left.
     */
    static Waiting[][] completeSides(Waiting[] pool, uint size)
    {
        enum searchDepth = 24;
        Waiting[][] sides;
        Waiting[] left = pool.dup;
        while (true)
        {
            Waiting[] chosen;
            bool find(size_t from, uint count)
            {
                if (count == size)
                    return true;
                foreach (i; from .. left.length < searchDepth ? left.length : searchDepth)
                    if (count + left[i].players.length <= size)
                    {
                        chosen ~= left[i];
                        if (find(i + 1, count + cast(uint) left[i].players.length))
                            return true;
                        chosen = chosen[0 .. $ - 1];
                    }
                return false;
            }
            if (size == 0 || !find(0, 0))
                return sides;
            sides ~= chosen.dup;
            Waiting[] rest;
            foreach (g; left)
            {
                bool taken;
                foreach (c; chosen)
                    taken = taken || c is g;
                if (!taken)
                    rest ~= g;
            }
            left = rest;
        }
    }

    /// Two rated teams to meet: the longest waiting and the first other in its window (see `updateArena`).
    Waiting[][] ratedPair(Waiting[] pool)
    {
        import std.algorithm.sorting : sort;

        pool.sort!((a, b) => a.joined < b.joined);
        const now = clock();
        foreach (i, a; pool)
            foreach (b; pool[i + 1 .. $])
            {
                if (a.arenaTeam == b.arenaTeam && a.players[0] >> 32 == b.players[0] >> 32)
                    continue;
                const diff = a.rating > b.rating ? a.rating - b.rating : b.rating - a.rating;
                if (diff <= arenaRatingWindow || now - a.joined >= arenaRatingDiscard
                    || now - b.joined >= arenaRatingDiscard || testing || arenaTesting)
                    return [[a], [b]];
            }
        return null;
    }

    /// An arena group put on `side` (0 gold, 1 green): its list in the queue is its side's from now on.
    /**
     * Same-faction battlegrounds (`dmangos.world.instances.samefaction`): when a side's first group has waited
     * `sameFactionAfter` and that side has enough for both teams while the other has too few for one, its later
     * groups (that want no particular copy) move over until the other side has enough. The first groups stay home.
     */
    void sameFactionSides(ref Waiting[][2] lists, uint least)
    {
        static uint free(const Waiting[] list)
        {
            uint n;
            foreach (g; list)
                if (!g.invitedTo && !g.desired)
                    n += cast(uint) g.players.length;
            return n;
        }

        const now = clock();
        foreach (ubyte team; 0 .. 2)
        {
            const ubyte other = cast(ubyte) (1 - team);
            uint theirs = free(lists[other]);
            if (theirs >= least || free(lists[team]) < least + (least - theirs))
                continue;
            Waiting[] moving;
            uint kept;
            foreach (g; lists[team])
            {
                if (g.invitedTo || g.desired)
                    continue;
                if (kept < least)
                {
                    if (kept == 0 && now - g.joined < sameFactionAfter)
                        break; // the first has not waited long enough
                    kept += cast(uint) g.players.length;
                    continue;
                }
                moving ~= g;
                theirs += cast(uint) g.players.length;
                if (theirs >= least)
                    break;
            }
            if (theirs < least)
                continue;
            foreach (g; moving)
                moveToSide(g, other);
            return;
        }
    }

    void moveToSide(Waiting g, ubyte side)
    {
        import std.algorithm.mutation : remove;
        import std.algorithm.searching : countUntil;

        if (g.team == side)
            return;
        auto from = &waiting[g.type][g.bracket][g.team];
        const j = (*from).countUntil!(x => x is g);
        if (j >= 0)
            *from = (*from).remove(j);
        g.team = side;
        waiting[g.type][g.bracket][side] ~= g;
    }

    uint[] runningOf(BattlegroundType type, ubyte bracket)
    {
        import std.algorithm.sorting : sort;

        uint[] ids;
        foreach (id, ref copy; running)
            if (copy.type == type && copy.bracket == bracket)
                ids ~= id;
        ids.sort();
        return ids;
    }

    /// The number the client shows for a new copy: the lowest not taken by a copy of its type and bracket.
    uint freeClientId(BattlegroundType type, ubyte bracket)
    {
        bool[uint] taken;
        foreach (ref copy; running)
            if (copy.type == type && copy.bracket == bracket)
                taken[copy.clientId] = true;
        uint id = 1;
        while (id in taken)
            ++id;
        return id;
    }
}

// --- the service --------------------------------------------------------------------------------

/// A player's request to the queues, with what they need of it.
struct BattlegroundJoin
{
    ulong guid;
    ushort node;
    ubyte team;
    ubyte level;
    ubyte type;
    uint desired;
}

/// A group's request to queue: its members and their nodes.
struct BattlegroundGroupJoin
{
    ulong[] players;
    ushort[] nodes;
    ubyte team;
    ubyte level;
    ubyte type;
    uint desired;
}

/// 2.4.3: `.arena testing`'s request.
struct BattlegroundArenaTesting
{
    bool on;
}

/// 2.4.3: players' request to queue for an arena (`BattlegroundQueue.joinArena`).
struct BattlegroundArenaJoin
{
    ulong[] players;
    ushort[] nodes;
    ubyte team;
    ubyte level;
    ubyte arenaType;
    bool rated;
    uint arenaTeam;
    uint rating;
    bool asGroup;
}

/// What `BattlegroundQueueHost.joinGroup` answers: 0, or an `SMSG_GROUP_JOINED_BATTLEGROUND` result.
struct BattlegroundJoinResult
{
    ubyte error;
}

/// Arena team IDs are local to the realm encoded in the queue's player GUIDs.
struct QueuedArenaTeam
{
    uint realm;
    uint team;
}

struct ArenaSeasonQueue
{
    uint realm;
    bool open;
}

/// ditto
struct BattlegroundPort
{
    ulong guid;
    ushort node;
    ubyte type;
    bool enter;
    ubyte arenaType; /// 2.4.3: an arena queue's size
}

/// What `BattlegroundQueueHost.port` answers.
struct BattlegroundEntry
{
    bool enter;
    uint instance;
    ubyte team;
    ubyte type;
    bool requiresLiveCopy;
    BattlegroundQueue.ArenaMatch arena; /// 2.4.3: an arena's match
}

/// A player's request about all its slots (`status`, `logout`).
struct BattlegroundPlayer
{
    ulong guid;
    ushort node;
}

/// A battlemaster or PvP panel list request.
struct BattlegroundList
{
    ulong guid;
    ushort node;
    ulong battlemaster;
    ubyte type;
    ubyte level;
    @Optional bool fromPvpPanel;
}

/// From a copy's node: a player left it.
struct BattlegroundLeft
{
    uint instance;
    ulong guid;
    ubyte team;
}

/// From a copy's node: its status changed.
struct BattlegroundChanged
{
    uint instance;
    ubyte status;
    ulong mapEpoch;
}

/// The copies recovered by the new holder of a battleground map's fencing token.
struct BattlegroundMapRecovered
{
    uint map;
    ulong epoch;
    BattlegroundChanged[] live;
}

struct BattlegroundMapRecoveryReply
{
    bool received;
}

/// A copy, asked about.
struct BattlegroundInstance
{
    uint instance;
}

/// 3.3.5a: whether a copy is a Random Battleground match.
struct BattlegroundRandomMatch
{
    bool random;
}

/// How many are invited to a copy and not in it yet.
struct BattlegroundInvited
{
    uint count;
}

/// A snapshot of the battlegroup queue coordinator's live state.
struct BattlegroundQueueStats
{
    uint queuedPlayers;
    uint activeMatches;
}

/// The queues as a cluster service: on the node the cluster places it on.
@Service(ServiceKind.battlegroundQueue)
struct BattlegroundQueueHost
{
    import dmangos.world.core.context : WorldContext;

    BattlegroundQueue queue;
    private WorldContext context;

    bool clockOwner = true;

    this(BattlegroundQueue queue, const(ubyte)[] state, bool clockOwner = true, WorldContext context = null)
    {
        import core.time : msecs;

        this.queue = queue;
        this.context = context;
        this.clockOwner = clockOwner;
        if (context !is null)
            queue.sameFactionAfter = context.config.classicChanges.sameFactionBattlegroundSeconds.seconds;
        if (!clockOwner)
            return;
        if (context !is null && context.config.cluster.enabled)
        {
            const config = context.config.cluster;
            queue.nodeLossGrace = (cast(long) config.leaseMs + config.failureTimeoutMs).msecs + 30.seconds;
        }
        queue.durable = RealmServiceCheckpoint(context, ServiceKind.battlegroundQueue);
        ushort previousNode;
        Duration elapsed;
        const recovered = queue.durable.load(!state.length, previousNode, elapsed);
        if (state.length)
            queue.restoreState(state);
        else if (recovered.length)
        {
            import dmangos.log : warning;

            try
            {
                queue.restoreState(recovered, elapsed);
                if (context.battlegroup is null)
                    queue.nodeLost(0, previousNode);
                else
                    context.battlegroup.queueHostLost(previousNode);
            }
            catch (Exception error)
                warning!"battleground queues: could not restore the saved service state: %s"(error.msg);
        }
    }

    ubyte[] saveState() const
    {
        return queue.saveState();
    }

    ///
    @Call void join(const ref BattlegroundJoin r)
    {
        queue.join(r.guid, r.node, r.team, r.level, cast(BattlegroundType) r.type, r.desired);
        queue.durable.save(Yes.changed, &queue.saveState);
    }

    ///
    @Call BattlegroundJoinResult joinGroup(const ref BattlegroundGroupJoin r)
    {
        const error = queue.joinGroup(r.players, r.nodes, r.team, r.level, cast(BattlegroundType) r.type, r.desired);
        queue.durable.save(Yes.changed, &queue.saveState);
        return BattlegroundJoinResult(error);
    }

    ///
    @Call BattlegroundEntry port(const ref BattlegroundPort r)
    {
        const e = queue.port(r.guid, r.node, cast(BattlegroundType) r.type, r.enter, r.arenaType);
        queue.durable.save(Yes.changed, &queue.saveState);
        return BattlegroundEntry(e.enter, e.instance, e.team, e.type, e.requiresLiveCopy, e.arena);
    }

    /// 2.4.3: arena testing on or off (`.arena testing`); the queues matched again.
    @Call void arenaTesting(const ref BattlegroundArenaTesting r)
    {
        queue.arenaTesting = r.on;
        queue.refreshArenas();
        queue.durable.save(Yes.changed, &queue.saveState);
    }

    /// 2.4.3: what arena match copy `instance` is (its node asks when it makes it).
    @Call BattlegroundQueue.ArenaMatch arenaMatch(const ref BattlegroundInstance r)
    {
        if (auto copy = r.instance in queue.running)
            return copy.arena;
        return BattlegroundQueue.ArenaMatch.init;
    }

    /// 3.3.5a: whether copy `instance` is a Random Battleground match (its node asks when it makes it).
    @Call BattlegroundRandomMatch randomMatch(const ref BattlegroundInstance r)
    {
        const copy = r.instance in queue.running;
        return BattlegroundRandomMatch(copy !is null && copy.random);
    }

    /// 2.4.3: see `BattlegroundQueue.joinArena`.
    @Call BattlegroundJoinResult joinArena(const ref BattlegroundArenaJoin r)
    {
        const error = queue.joinArena(r.players, r.nodes, r.team, r.level, r.arenaType, r.rated, r.arenaTeam, r.rating,
            r.asGroup);
        queue.durable.save(Yes.changed, &queue.saveState);
        return BattlegroundJoinResult(error);
    }

    /// Whether this rated team is waiting for a match or still has outstanding invitations.
    @Call bool arenaTeamQueued(const ref QueuedArenaTeam team)
    {
        return queue.arenaTeamQueued(team.realm, team.team);
    }

    @Call bool arenaSeasonQueue(const ref ArenaSeasonQueue request)
    {
        return queue.arenaSeasonAvailable(request.realm, request.open);
    }

    ///
    @Call void status(const ref BattlegroundPlayer r)
    {
        queue.status(r.guid, r.node);
    }

    ///
    @Call void logout(const ref BattlegroundPlayer r)
    {
        queue.logout(r.guid);
        queue.durable.save(Yes.changed, &queue.saveState);
    }

    ///
    @Call void list(const ref BattlegroundList r)
    {
        queue.list(r.guid, r.node, r.battlemaster, cast(BattlegroundType) r.type, r.level, r.fromPvpPanel);
    }

    ///
    @Call void left(const ref BattlegroundLeft r)
    {
        queue.left(r.instance, r.guid, r.team);
        queue.durable.save(Yes.changed, &queue.saveState);
    }

    ///
    @Call void changed(const ref BattlegroundChanged r)
    {
        auto copy = r.instance in queue.running;
        if (copy is null || r.status > BattlegroundStatus.waitLeave)
            return;
        if (context !is null && context.cluster.battlegroundMapEpoch !is null)
            if (!r.mapEpoch || context.cluster.battlegroundMapEpoch(battlegroundMaps[copy.type]) != r.mapEpoch)
                return;
        queue.changed(r.instance, cast(BattlegroundStatus) r.status, r.mapEpoch);
        queue.durable.save(Yes.changed, &queue.saveState);
    }

    @Call BattlegroundMapRecoveryReply mapRecovered(const ref BattlegroundMapRecovered r)
    {
        const type = battlegroundOfMap(r.map);
        if (!type || context is null || context.cluster.battlegroundMapEpoch is null
            || !r.epoch || context.cluster.battlegroundMapEpoch(r.map) != r.epoch || !context.canWrite())
            return BattlegroundMapRecoveryReply(false);
        if (queue.reconcileMap(type, r.epoch, r.live))
            queue.durable.save(Yes.changed, &queue.saveState);
        return BattlegroundMapRecoveryReply(true);
    }

    ///
    @Call BattlegroundInvited invited(const ref BattlegroundInstance r)
    {
        return BattlegroundInvited(queue.invited(r.instance));
    }

    /// Reads the aggregate queue and match counts without changing queue state.
    @Call BattlegroundQueueStats stats(const ref BattlegroundPlayer)
    {
        uint matches;
        foreach (ref copy; queue.copies)
            if (copy.status < BattlegroundStatus.waitLeave)
                ++matches;
        return BattlegroundQueueStats(cast(uint) queue.queuedPlayers, matches);
    }

    ///
    @Call void forceStart(const ref BattlegroundInstance)
    {
        queue.forceStart();
        queue.durable.save(Yes.changed, &queue.saveState);
    }

    void tick(Duration)
    {
        if (!clockOwner)
            return;
        queue.tick();
        queue.durable.save(No.changed, &queue.saveState);
    }
}

// --- tests ----------------------------------------------------------------------------------------

version (unittest)
{
    private struct Sent
    {
        ulong guid;
        Opcode opcode;
        const(ubyte)[] body_;

        /// `SMSG_BATTLEFIELD_STATUS`'s status, if it has one.
        uint status() const
        {
            import dmangos.bytes : ByteReader;

            auto r = ByteReader(body_);
            r.read!uint;
            static if (isTbc)
            {
                if (r.read!ulong == 0)
                    return 0;
                r.read!uint;
                r.read!ubyte;
            }
            else
            {
                if (r.read!uint == 0)
                    return 0;
                r.read!ubyte;
                r.read!uint;
            }
            return r.read!uint;
        }
    }

    private BattlegroundQueue testQueue(ref MonoTime now, ref Sent[] sent)
    {
        auto q = new BattlegroundQueue;
        q.templates[BattlegroundType.warsongGulch] = BattlegroundTemplate(2, 2, 3, 10, 60, [769, 770], 75, 0);
        q.clock = () => now;
        uint next = 100;
        q.newInstanceId = (out uint id) { id = next++; return true; };
        q.deliver = (ulong guid, ushort, Opcode op, const(ubyte)[] b) { sent ~= Sent(guid, op, b.dup); };
        return q;
    }
}

// Same-faction battlegrounds: four Horde players alone in Warsong Gulch's queue wait; once the first has waited the
// realm's seconds, the last two fill the Alliance's side and a copy is made; without the rule they wait on.
unittest
{
    import core.time : seconds;

    foreach (rule; [false, true])
    {
        auto now = MonoTime.currTime;
        Sent[] sent;
        auto q = testQueue(now, sent);
        if (rule)
            q.sameFactionAfter = 120.seconds;
        foreach (ulong guid; 1 .. 5)
            q.join(guid, 1, 1, 15, BattlegroundType.warsongGulch, 0);
        assert(q.copies.length == 0, "no Alliance: no copy");
        now += 60.seconds;
        q.tick();
        assert(q.copies.length == 0, "not long enough");
        now += 61.seconds;
        q.tick();
        assert(q.copies.length == (rule ? 1 : 0), "after two minutes, with the rule");
        if (rule)
        {
            assert(q.ticketsOf(1)[0].group.team == 1 && q.ticketsOf(2)[0].group.team == 1, "the first stay Horde");
            assert(q.ticketsOf(3)[0].group.team == 0 && q.ticketsOf(4)[0].group.team == 0, "the last fill the Alliance's side");
            assert(q.ticketsOf(4)[0].stage == BattlegroundQueue.Stage.invited);
        }
    }
}

// 2.4.3: a 2v2 skirmish of four players alone, two of each faction: two sides of one faction each, sent to an arena,
// each player's slot keyed by the size (a 3v3 skirmish queue is another slot). Two rated teams far apart wait; one
// within the window is matched; the accepted entry names the arena's map and the match.
unittest
{
    static if (isTbc)
    {
        auto now = MonoTime.currTime;
        Sent[] sent;
        auto q = testQueue(now, sent);
        alias AA = BattlegroundType.allArenas;
        q.templates[AA] = BattlegroundTemplate(6, 0, 2, 10, 70);
        assert(q.joinArena([1], [1], 0, 70, 2, false, 0, 0, false) == BattlegroundQueue.JoinError.ok);
        q.joinArena([2], [1], 1, 70, 2, false, 0, 0, false);
        q.joinArena([3], [1], 0, 70, 3, false, 0, 0, false);
        assert(q.copies.length == 0, "one of each faction: no side of two yet");
        q.joinArena([4], [1], 0, 70, 2, false, 0, 0, false);
        assert(q.copies.length == 0, "a side of two Alliance players, nobody against them");
        q.joinArena([5, 6], [1, 1], 1, 70, 2, false, 0, 0, true);
        assert(q.copies.length == 1, "two sides of two: a match");
        const copy = q.copies[100];
        assert(isArena(copy.type) && copy.type != AA && copy.arena.arenaType == 2 && !copy.arena.rated);
        assert(q.ticketsOf(3)[0].stage == BattlegroundQueue.Stage.queued, "the 3v3 player waits on");
        assert(q.ticketsOf(1)[0].arenaType == 2 && q.ticketsOf(1)[0].stage == BattlegroundQueue.Stage.invited);
        assert(q.joinArena([1], [1], 0, 70, 2, false, 0, 0, false)
            == BattlegroundQueue.JoinError.memberAlreadyInQueue);
        const e = q.port(5, 1, AA, true, 2);
        assert(e.enter && e.instance == 100 && e.type == copy.type && e.arena.arenaType == 2);
        assert(q.port(1, 1, AA, true, 3).enter == false, "not the 3v3 queue's");

        // Rated 3v3: 1500 and 1800 are too far apart; a 1620 team meets the 1500 one, the oldest.
        q.joinArena([11, 12, 13], [1, 1, 1], 0, 70, 3, true, 7, 1500, true);
        q.joinArena([21, 22, 23], [1, 1, 1], 1, 70, 3, true, 8, 1800, true);
        assert(q.copies.length == 1);
        assert(q.arenaTeamQueued(0, 7));
        q.joinArena([31, 32, 33], [1, 1, 1], 0, 70, 3, true, 9, 1620, true);
        assert(q.copies.length == 2);
        const rated = q.copies[101];
        assert(rated.arena.rated && rated.arena.teams == [7, 9] && rated.arena.ratings == [1500, 1620]);
        assert(q.ticketsOf(21)[0].stage == BattlegroundQueue.Stage.queued);
        // Past the discard time the 1800 team meets anyone: a 1200 team.
        now += arenaRatingDiscard;
        q.joinArena([41, 42, 43], [1, 1, 1], 1, 70, 3, true, 10, 1200, true);
        assert(q.copies.length == 3 && q.copies[102].arena.teams == [8, 10]);
        // Its saved state comes back with its arenas.
        auto restored = testQueue(now, sent);
        restored.templates[AA] = q.templates[AA];
        restored.restoreState(q.saveState());
        assert(restored.copies[101].arena == rated.arena && restored.ticketsOf(3)[0].arenaType == 3);
        // Leaving a rated match's invitation forfeits it: against the other team's rating; a skirmish's does not.
        import dmangos.world.data.database : ArenaForfeitRecord;

        ArenaForfeitRecord[] forfeits;
        q.forfeited = (const f) { forfeits ~= f; };
        q.port(6, 1, AA, false, 2);
        assert(forfeits.length == 0, "a skirmish");
        q.port(12, 1, AA, false, 3);
        assert(forfeits == [ArenaForfeitRecord(0, 101, 7, 12, 1620)], "team 7's player, against the 1620 team");
        q.logout(32);
        assert(forfeits.length == 2 && forfeits[1].team == 9 && forfeits[1].opponentRating == 1500, "logged out");
        now += inviteTime;
        q.tick();
        assert(forfeits.length == 12, "the invitations run out: the first match's four others, the second's six");
        assert(!q.arenaTeamQueued(0, 7));
    }
}

// The rated team stays locked during invitations, including when only one invited player remains.
unittest
{
    BattlegroundQueue.Waiting[][2][bracketCount] brackets;
    auto group = new BattlegroundQueue.Waiting;
    group.type = BattlegroundType.allArenas;
    group.arenaType = 2;
    group.arenaTeam = 7;
    group.players = [0x100000001UL, 0x100000002UL];
    brackets[0][0] ~= group;

    alias queued = BattlegroundQueue.ratedTeamWaiting;
    assert(!queued(brackets, 1, 7), "a skirmish does not lock the team");
    group.rated = true;
    assert(queued(brackets, 1, 7));
    assert(!queued(brackets, 2, 7) && !queued(brackets, 1, 8));
    group.invitedTo = 10;
    group.players = group.players[1 .. $];
    assert(queued(brackets, 1, 7));
    brackets[0][0] = null;
    assert(!queued(brackets, 1, 7));
}

// The rated team stays locked while its match runs: its group left the waiting list as the last player went in.
unittest
{
    BattlegroundQueue.Running[uint] copies;
    BattlegroundQueue.Running match;
    match.arena.arenaType = 2;
    match.arena.teams = [7, 9];
    match.arena.realms = [1, 1];
    copies[10] = match;

    alias fighting = BattlegroundQueue.ratedTeamFighting;
    assert(!fighting(copies, 1, 7), "a skirmish does not lock the team");
    copies[10].arena.rated = true;
    assert(fighting(copies, 1, 7) && fighting(copies, 1, 9), "both teams of a rated match");
    assert(!fighting(copies, 2, 7) && !fighting(copies, 1, 8), "not another realm's team 7, nor another team");
    copies.remove(10);
    assert(!fighting(copies, 1, 7), "free again once the match's copy closes");
}

// Brackets of ten levels from the minimum; the last open-ended.
unittest
{
    const ws = BattlegroundTemplate(2, 5, 10, 10, 60);
    assert(bracketOf(ws, 10) == 0 && bracketOf(ws, 19) == 0 && bracketOf(ws, 20) == 1 && bracketOf(ws, 60) == 5);
    const av = BattlegroundTemplate(1, 20, 40, 51, 60);
    assert(bracketOf(av, 51) == 0 && bracketOf(av, 60) == 0 && bracketOf(av, 40) == 0);
    assert(!levelAllowed(av, 50) && levelAllowed(av, 51));
    assert(battlegroundOfMap(489) == BattlegroundType.warsongGulch && battlegroundOfMap(0) == BattlegroundType.none);
}

// Enough of both teams make a copy; their invitations; accepting; the rest fill it; a late one waits.
unittest
{
    auto now = MonoTime.currTime;
    Sent[] sent;
    auto q = testQueue(now, sent);
    alias WS = BattlegroundType.warsongGulch;
    q.join(1, 1, 0, 15, WS, 0);
    assert(sent.length == 1 && sent[0].status == BattlegroundStatus.waitQueue);
    q.join(2, 1, 0, 15, WS, 0);
    q.join(3, 2, 1, 15, WS, 0);
    assert(q.copies.length == 0, "one Horde player is not enough");
    q.join(4, 2, 1, 16, WS, 0);
    assert(q.copies.length == 1, "two of each: a copy");
    size_t invites;
    foreach (s; sent)
        invites += s.status == BattlegroundStatus.waitJoin;
    assert(invites == 4);
    // A level-25 player is of another bracket: not this copy's.
    q.join(5, 1, 0, 25, WS, 0);
    assert(q.ticketsOf(5)[0].stage == BattlegroundQueue.Stage.queued);
    // Room for one more of each: a fifth Alliance player of the bracket is invited at once.
    q.join(6, 1, 0, 11, WS, 0);
    assert(q.ticketsOf(6)[0].stage == BattlegroundQueue.Stage.invited);
    q.join(7, 1, 0, 11, WS, 0);
    assert(q.ticketsOf(7)[0].stage == BattlegroundQueue.Stage.queued, "the Alliance side is full (3)");

    const e = q.port(1, 1, WS, true);
    assert(e.enter && e.instance == 100 && e.team == 0);
    assert(q.ticketsOf(1)[0].stage == BattlegroundQueue.Stage.inside);
    assert(sent[$ - 1].status == BattlegroundStatus.inProgress);
    q.status(1, 1);
    assert(sent[$ - 3].status == BattlegroundStatus.none && sent[$ - 2].status == BattlegroundStatus.none
        && sent[$ - 1].status == BattlegroundStatus.inProgress, "the client keeps its objective columns");
    alias AB = BattlegroundType.arathiBasin;
    q.templates[AB] = BattlegroundTemplate(3, 2, 3, 10, 60);
    q.join(1, 1, 0, 15, AB, 0);
    assert(sent[$ - 1].status == BattlegroundStatus.waitQueue);
    q.port(1, 1, AB, false);
    assert(sent[$ - 2].status == BattlegroundStatus.none && sent[$ - 1].status == BattlegroundStatus.inProgress,
        "dropping a different queue restores the active scoreboard");
    assert(q.invited(100) == 4, "four invited (two of each, and the late fifth), not in yet");
    // Declining frees the place: the waiting seventh is invited.
    q.port(2, 1, WS, false);
    assert(q.ticketsOf(2) is null && q.ticketsOf(7)[0].stage == BattlegroundQueue.Stage.invited);
    // Leaving the copy frees a place too, and the slot.
    q.left(100, 1, 0);
    assert(q.ticketsOf(1) is null && q.copies[100].invited[0] == 2);
    q.left(100, 1, 0);
    assert(q.copies[100].invited[0] == 2, "a repeated departure cannot free another player's place");
}

// Invitations: reminded at 60 s, gone at 80 s; three slots at most; logging out leaves the queues.
unittest
{
    auto now = MonoTime.currTime;
    Sent[] sent;
    auto q = testQueue(now, sent);
    q.templates[BattlegroundType.arathiBasin] = BattlegroundTemplate(3, 8, 15, 20, 60, [890, 889], 75, 0);
    q.templates[BattlegroundType.alteracValley] = BattlegroundTemplate(1, 20, 40, 51, 60, [611, 610], 100, 1);
    q.testing = true;
    q.join(1, 1, 0, 60, BattlegroundType.warsongGulch, 0);
    assert(q.ticketsOf(1)[0].stage == BattlegroundQueue.Stage.invited, "testing: one player makes a copy");
    sent = null;
    now += 61.seconds;
    q.tick();
    assert(sent.length == 1 && sent[0].status == BattlegroundStatus.waitJoin, "reminded");
    q.tick();
    assert(sent.length == 1, "once");
    now += 20.seconds;
    q.tick();
    assert(q.ticketsOf(1) is null && sent[$ - 1].status == 0, "the invitation ran out");

    q.testing = false;
    q.join(2, 1, 0, 60, BattlegroundType.warsongGulch, 0);
    q.join(2, 1, 0, 60, BattlegroundType.arathiBasin, 0);
    q.join(2, 1, 0, 60, BattlegroundType.alteracValley, 0);
    q.join(2, 1, 0, 60, BattlegroundType.warsongGulch, 0);
    assert(q.ticketsOf(2).length == 3 && q.queuedPlayers == 3);
    q.logout(2);
    assert(q.ticketsOf(2) is null && q.queuedPlayers == 0);
}

// Hand a live queue to a service host with a different monotonic clock.
unittest
{
    import std.algorithm.searching : find;

    import dmangos.bytes : ByteReader;
    import dmangos.cluster.services : ServiceHost;

    auto now = MonoTime.currTime;
    auto otherNow = now + 3600.seconds;
    Sent[] sent;
    alias WS = BattlegroundType.warsongGulch;
    alias AV = BattlegroundType.alteracValley;
    alias Stage = BattlegroundQueue.Stage;
    enum kind = ServiceKind.battlegroundQueue;
    auto from = new ServiceHost;
    auto to = new ServiceHost;
    auto q = testQueue(now, sent);
    q.templates[AV] = BattlegroundTemplate(1, 20, 40, 51, 60);
    from.host(BattlegroundQueueHost(q, null));
    to.provide!BattlegroundQueueHost((const(ubyte)[] state) {
        auto destination = testQueue(otherNow, sent);
        destination.templates[AV] = q.templates[AV];
        return BattlegroundQueueHost(destination, state);
    });

    q.join(2, 2, 0, 60, AV, 0);
    q.joinGroup([1UL, 2], [1, 2], 0, 60, WS, 0);
    now += 10.seconds;
    q.joinGroup([3UL, 4], [2, 2], 1, 60, WS, 0);
    const inside = q.port(1, 1, WS, true);
    assert(inside.enter);
    q.join(5, 2, 0, 60, WS, 0);
    q.joinGroup([6UL, 7], [1, 2], 0, 60, WS, 1);
    q.joinGroup([8UL, 9], [2, 1], 0, 60, WS, 1);
    q.changed(inside.instance, BattlegroundStatus.inProgress);
    now += 61.seconds;
    q.tick();
    assert(q.invited(inside.instance) == 4);

    const state = from.stop(kind);
    sent = null;
    assert(!from.hosts(kind) && to.start(kind, state));
    auto moved = to.local!BattlegroundQueueHost().queue;
    assert(sent.length == 0);
    assert(moved.ticketsOf(1)[0].stage == Stage.inside);
    assert(moved.ticketsOf(2)[0].type == AV && moved.ticketsOf(2)[1].stage == Stage.invited);
    assert(moved.ticketsOf(6)[0].group is moved.ticketsOf(7)[0].group);
    assert(moved.nodes[7] == 2);
    assert(moved.waitTimes == q.waitTimes && moved.waitNext == q.waitNext);
    assert(moved.copies[inside.instance].status == BattlegroundStatus.inProgress);
    assert(moved.copies[inside.instance].invited == [3, 2]);
    assert(moved.sinceMs(moved.copies[inside.instance].made) == 61_000);
    assert(moved.invited(inside.instance) == 4);

    moved.tick();
    assert(sent.length == 0, "already-sent reminders stay sent");
    moved.status(2, 2);
    assert(sent.length == queueSlots);
    auto invitations = sent.find!(p => p.status == BattlegroundStatus.waitJoin);
    assert(invitations.length);
    auto invite = ByteReader(invitations[0].body_);
    assert(invite.read!uint == 1, "the invitation stays in the same client slot");
    invite.skip(isTbc ? 21 : 13); // (2.4.3: the word, the copy, rated, status, map)
    assert(invite.read!uint == 19_000, "the client sees the invitation time remaining");
    const accepted = moved.port(2, 2, WS, true);
    assert(accepted.enter && accepted.instance == inside.instance && accepted.team == 0);

    otherNow += 18.seconds;
    moved.tick();
    assert(moved.invited(inside.instance) == 3, "invitations still valid before the deadline");
    otherNow += 1.seconds;
    moved.tick();
    assert(moved.invited(inside.instance) == 0, "invitations expire at the original remaining time");
    moved.left(inside.instance, 1, 0);
    assert(moved.ticketsOf(6)[0].stage == Stage.invited && moved.ticketsOf(7)[0].stage == Stage.invited);
    assert(moved.ticketsOf(8)[0].stage == Stage.queued, "the first waiting group refills the running copy");
}

// A worker loss removes disconnected players and refills the copy, even across realm-scoped node IDs.
unittest
{
    import dmangos.world.cluster.battlegroup : realmPlayerGuid;

    auto now = MonoTime.currTime;
    Sent[] sent;
    auto q = testQueue(now, sent);
    alias WS = BattlegroundType.warsongGulch;
    const dead = realmPlayerGuid(1, 1), moved = realmPlayerGuid(1, 2), otherRealm = realmPlayerGuid(2, 1);
    const waiting = realmPlayerGuid(1, 3), horde = realmPlayerGuid(2, 2);
    q.currentNode = (ulong guid) => guid == moved ? ushort(3) : ushort(0);
    q.join(dead, 2, 0, 60, WS, 0);
    q.join(moved, 2, 0, 60, WS, 0);
    q.join(otherRealm, 2, 0, 60, WS, 0);
    q.join(horde, 1, 1, 60, WS, 0);
    q.forceStart();
    q.join(waiting, 1, 0, 60, WS, 0);
    const instance = q.ticketsOf(moved)[0].instance;
    assert(instance && q.ticketsOf(waiting)[0].stage == BattlegroundQueue.Stage.queued);
    q.nodeLost(1, 2);
    now += 4.seconds;
    q.tick();
    assert(q.ticketsOf(dead).length, "give a replacement link or presence time to report");
    now += 1.seconds;
    q.tick();
    assert(!q.ticketsOf(dead).length);
    assert(q.ticketsOf(moved)[0].instance == instance && q.nodes[moved] == 3);
    assert(q.ticketsOf(otherRealm)[0].instance == instance);
    assert(q.ticketsOf(waiting)[0].instance == instance && q.copies[instance].invited[0] == 3);
    q.changed(instance, BattlegroundStatus.none);
    assert(!q.ticketsOf(otherRealm).length && !q.ticketsOf(waiting).length && !q.ticketsOf(moved).length);
}

// Recover without a service handoff. The queue remembers an acceptance whose reply was lost.
unittest
{
    import std.algorithm.searching : find;

    import dmangos.bytes : ByteReader;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;

    void clustered(ref WorldConfig config) { config.cluster.nodeId = 1; }
    auto db = newDatabase();
    auto previous = newCreationContext(db, &clustered), replacement = newCreationContext(db, &clustered);
    previous.nodeId = 1;
    replacement.nodeId = 2;
    previous.cluster.regionOwnerAround = (uint, Position, float) => ushort(1);
    replacement.cluster.regionOwnerAround = (uint, Position, float) => ushort(2);
    auto now = MonoTime.currTime;
    auto later = now;
    previous.clock = () => now;
    replacement.clock = () => later;
    Sent[] sent;
    alias WS = BattlegroundType.warsongGulch;
    auto original = testQueue(now, sent);
    auto first = BattlegroundQueueHost(original, null, true, previous);
    foreach (ref request; [BattlegroundJoin(1, 1, 0, 60, WS, 0), BattlegroundJoin(2, 3, 0, 60, WS, 0),
        BattlegroundJoin(3, 3, 1, 60, WS, 0), BattlegroundJoin(4, 4, 1, 60, WS, 0)])
        first.join(request);
    const port = BattlegroundPort(3, 3, WS, true);
    const accepted = first.port(port);
    assert(accepted.enter && accepted.team == 1);

    later += 20.seconds;
    auto recovered = testQueue(later, sent);
    auto second = BattlegroundQueueHost(recovered, null, true, replacement);
    const retried = second.port(port);
    assert(retried == accepted && recovered.copies[accepted.instance].invited == [2, 2]);
    sent = null;
    recovered.status(4, 4);
    assert(sent.length == queueSlots);
    auto invitations = sent.find!(p => p.status == BattlegroundStatus.waitJoin);
    assert(invitations.length);
    auto invite = ByteReader(invitations[0].body_);
    invite.skip(17);
    const remaining = invite.read!uint;
    assert(remaining >= 59_000 && remaining <= 61_000, "outage time counts against the invitation");
    later += 5.seconds;
    second.tick(5.seconds);
    assert(recovered.ticketsOf(1).length, "keep the invitation through the gateway's recovery window");
    const rest = recovered.nodeLossGrace - 5.seconds;
    later += rest;
    second.tick(rest);
    assert(!recovered.ticketsOf(1).length && recovered.ticketsOf(2)[0].instance == accepted.instance);
    assert(recovered.copies[accepted.instance].invited == [1, 2]);
}

/// A map grant closes lost battles and preserves restored copies and unused invitations.
unittest
{
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;

    auto now = MonoTime.currTime;
    Sent[] sent;
    auto world = newCreationContext(newDatabase());
    ulong epoch = 10;
    world.cluster.battlegroundMapEpoch = (uint map) => map == battlegroundMaps[BattlegroundType.warsongGulch] ? epoch : 0UL;
    auto original = testQueue(now, sent);
    auto host = BattlegroundQueueHost(original, null, true, world);
    enum type = BattlegroundType.warsongGulch;
    uint make(uint player, ubyte level)
    {
        original.join(player, 1, 0, level, type, 0);
        original.forceStart();
        return original.ticketsOf(player)[0].instance;
    }
    const lost = make(1, 20), drained = make(2, 40), unused = make(3, 60);
    foreach (ref status; [BattlegroundChanged(lost, BattlegroundStatus.waitJoin, epoch),
        BattlegroundChanged(drained, BattlegroundStatus.inProgress, epoch)])
        host.changed(status);
    assert(original.port(1, 1, type, true).requiresLiveCopy);

    ++epoch;
    auto recovered = testQueue(now, sent);
    auto successor = BattlegroundQueueHost(recovered, original.saveState(), true, world);
    const map = battlegroundMaps[type];
    const staleReport = BattlegroundMapRecovered(map, epoch - 1);
    assert(!successor.mapRecovered(staleReport).received);
    auto newest = BattlegroundChanged(unused, BattlegroundStatus.inProgress, epoch - 1);
    host.changed(newest);
    assert(original.copies[unused].status == BattlegroundStatus.waitJoin);
    const report = BattlegroundMapRecovered(map, epoch, [BattlegroundChanged(drained, BattlegroundStatus.inProgress)]);
    assert(successor.mapRecovered(report).received);
    assert(lost !in recovered.copies && !recovered.ticketsOf(1).length);
    assert(recovered.copies[drained].mapEpoch == epoch);
    assert(recovered.ticketsOf(2)[0].instance == drained);
    assert(recovered.port(3, 1, type, true) == BattlegroundQueue.Entry(true, unused, 0, type, false));
    newest.mapEpoch = epoch;
    successor.changed(newest);

    auto movedAgain = testQueue(now, sent);
    auto finalHost = BattlegroundQueueHost(movedAgain, recovered.saveState(), true, world);
    assert(finalHost.mapRecovered(report).received);
    assert(movedAgain.copies[unused].status == BattlegroundStatus.inProgress,
        "a retried report from the same grant leaves new live copies alone after a queue move");
}

// The battlemaster's list: the copies of the player's bracket, by the numbers players see.
unittest
{
    import dmangos.bytes : ByteReader;

    auto now = MonoTime.currTime;
    Sent[] sent;
    auto q = testQueue(now, sent);
    q.testing = true;
    q.join(1, 1, 0, 60, BattlegroundType.warsongGulch, 0);
    q.port(1, 1, BattlegroundType.warsongGulch, true);
    sent = null;
    q.list(9, 1, 0xF130_0000_0000_0001, BattlegroundType.warsongGulch, 60);
    auto r = ByteReader(sent[0].body_);
    assert(sent[0].opcode == Opcode.SMSG_BATTLEFIELD_LIST);
    assert(r.read!ulong == 0xF130_0000_0000_0001 && r.read!uint == 489 && r.read!ubyte == 0);
    assert(r.read!uint == 1 && r.read!uint == 1);
    sent = null;
    q.list(9, 1, 0, BattlegroundType.warsongGulch, 15);
    assert(ByteReader(sent[0].body_[13 .. $]).read!uint == 0, "none in the 10-19 bracket");
}

/// Recover the running copy and keep unused invites when the queue is restored first.
unittest
{
    auto now = MonoTime.currTime;
    Sent[] sent;
    auto queue = testQueue(now, sent);
    enum type = BattlegroundType.warsongGulch;
    queue.join(10, 1, 0, 20, type, 0);
    queue.forceStart();
    const played = queue.port(10, 1, type, true);
    assert(played.enter);
    queue.changed(played.instance, BattlegroundStatus.inProgress);
    queue.join(20, 1, 0, 40, type, 0);
    queue.forceStart();
    const invited = queue.ticketsOf(20)[0].instance;
    assert(invited && invited != played.instance);

    auto recovered = testQueue(now, sent);
    recovered.restoreState(queue.saveState(), 12.seconds);
    recovered.reconcileMap(type, 2, [BattlegroundChanged(played.instance, BattlegroundStatus.inProgress, 2)]);
    assert(recovered.ticketsOf(10)[0].instance == played.instance && played.instance in recovered.copies);
    const entry = recovered.port(20, 1, type, true);
    assert(entry.enter && entry.instance == invited);
}

