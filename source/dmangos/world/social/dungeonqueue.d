/**
 * 3.3.5a's Dungeon Finder queue: who waits for which dungeons, in which roles.
 *
 * A player alone, or a group's leader for its group, joins for dungeons it chose or for a random one; each waits as
 * a ticket. A group first passes a role check: every member answers with its roles (the client asks them), and the
 * check fails if one declines, if it runs out of time (`roleCheckTime`), or if the roles cannot make a group of five
 * (one tank, one healer, three dealing damage: `rolesFill`). The dungeons a ticket waits for are those asked for
 * (a random dungeon standing for every dungeon of its `LFGDungeons.dbc` group, type and difficulty) that no member
 * is locked out of (each member's node sends its locks: `dmangos.world.social.dungeonfinder`).
 *
 * The roles a class may take are the client's (`CGLookingForGroup`'s `s_classRoles`): the client offers no others,
 * and a member's node drops any other before it answers.
 *
 * The queue is plain data with no world in it: the group service (`dmangos.world.social.groupservice`, on the
 * coordinator in a cluster) keeps it with its other queues, carries out what it decides, and tells the players.
 *
 * Tickets of one faction whose members together make a group of five, and who have a dungeon in common, are offered
 * it (`dmangos.world.social.dungeonmatch`): a proposal, which every member accepts or declines. One who declines, or
 * does not answer in time (`proposalTime`), leaves the queue with its ticket's other members; the other tickets wait
 * again, in their places.
 *
 * The role check's and the proposal's times are this server's choice: neither the client nor the period's sources
 * give one.
 */
module dmangos.world.social.dungeonqueue;

import dmangos.protocol.dungeonfinder : DungeonLock, QueueWait;
import dmangos.world.data.clientdata : LfgDungeonEntry, lfgListed, lfgSeasonal;
import dmangos.world.social.dungeonfinder : lfgRandomType;

/// A Dungeon Finder role, as bits (the client's: a leader's bit beside the three).
enum DungeonRole : ubyte
{
    none = 0,
    leader = 1,
    tank = 2,
    healer = 4,
    damage = 8,
}

/// The three roles a group is made of.
enum ubyte groupRoles = DungeonRole.tank | DungeonRole.healer | DungeonRole.damage;

/// The roles each class may take, by class id (`s_classRoles`: the leader's bit and warrior, paladin, hunter,
/// rogue, priest, death knight, shaman, mage, warlock, -, druid).
immutable ubyte[11] classRoles = [0x0B, 0x0F, 0x09, 0x09, 0x0D, 0x0B, 0x0D, 0x09, 0x09, 0x00, 0x0F];

/// `roles` without those `classId` may not take.
ubyte rolesForClass(ubyte classId, uint roles) pure nothrow @nogc @safe
{
    return classId >= 1 && classId <= classRoles.length ? cast(ubyte)(roles & classRoles[classId - 1]) : 0;
}

/// Dungeon Deserter (30 minutes, 3.3.5a's Spell.dbc): no queueing while it lasts.
enum uint spellDungeonDeserter = 71041;
/// Dungeon Cooldown (15 minutes): no random dungeon while it lasts.
enum uint spellDungeonCooldown = 71328;

/// A group of five: one tank, one healer, three dealing damage.
enum ubyte tanksWanted = 1, healersWanted = 1, damageWanted = 3;

/// How long a group's members have to answer its role check.
enum long roleCheckTime = 60 * 1000;

/// A vote to put a member out of a Dungeon Finder group: how many must agree, and in how long.
enum uint kickVotesNeeded = 3;
/// ditto
enum long kickVoteTime = 60 * 1000;

/// A Dungeon Finder group's state (`Group.dungeonFlags`, the client's): its dungeon is done.
enum ubyte dungeonDone = 0x2;

/// How long the players offered a dungeon have to accept it.
enum long proposalTime = 45 * 1000;

/**
 * Whether members of these roles can each take a different place in a group of five (one tank, one healer, three
 * dealing damage); `needs` gets what such a group would still want, the fewest found.
 */
bool rolesFill(const(ubyte)[] roles, out ubyte[3] needs) pure nothrow @nogc @safe
{
    bool found;
    ubyte[3] best = [ubyte.max, ubyte.max, ubyte.max];
    // Every way of giving each member one of its roles (at most five members, three roles each).
    void place(size_t i, ubyte tanks, ubyte healers, ubyte damage)
    {
        if (tanks > tanksWanted || healers > healersWanted || damage > damageWanted)
            return;
        if (i == roles.length)
        {
            const ubyte[3] left = [cast(ubyte)(tanksWanted - tanks), cast(ubyte)(healersWanted - healers),
                cast(ubyte)(damageWanted - damage)];
            if (!found || left[0] + left[1] + left[2] < best[0] + best[1] + best[2])
                best = left;
            found = true;
            return;
        }
        if (roles[i] & DungeonRole.tank)
            place(i + 1, cast(ubyte)(tanks + 1), healers, damage);
        if (roles[i] & DungeonRole.healer)
            place(i + 1, tanks, cast(ubyte)(healers + 1), damage);
        if (roles[i] & DungeonRole.damage)
            place(i + 1, tanks, healers, cast(ubyte)(damage + 1));
    }
    if (roles.length > tanksWanted + healersWanted + damageWanted)
        return false;
    place(0, 0, 0, 0);
    if (found)
        needs = best;
    return found;
}

/**
 * The dungeons `asked` stands for: each chosen one, and for a random dungeon the dungeons the Dungeon Finder lists
 * of its group, type of dungeon and difficulty (`rows`: `LFGDungeons.dbc`). Ids, not slots.
 */
uint[] dungeonsAsked(const(uint)[] asked, const(LfgDungeonEntry)[] rows) pure nothrow @safe
{
    uint[] dungeons;
    void add(uint id)
    {
        foreach (have; dungeons)
            if (have == id)
                return;
        dungeons ~= id;
    }
    foreach (slot; asked)
        foreach (ref row; rows)
        {
            if (row.slot != slot)
                continue;
            if (row.type != lfgRandomType)
            {
                add(row.id);
                continue;
            }
            foreach (ref dungeon; rows)
                if (dungeon.type != lfgRandomType && (dungeon.flags & lfgListed) && !(dungeon.flags & lfgSeasonal)
                    && dungeon.group == row.group && dungeon.difficulty == row.difficulty)
                    add(dungeon.id);
        }
    return dungeons;
}

/// Of `dungeons` (ids), those none of the locks (`DungeonLock.slot`) closes.
uint[] openTo(const(uint)[] dungeons, const(DungeonLock[])[] locks) pure nothrow @safe
{
    uint[] open;
    outer: foreach (id; dungeons)
    {
        foreach (memberLocks; locks)
            foreach (lock; memberLocks)
                if ((lock.slot & 0xFF_FFFF) == id)
                    continue outer;
        open ~= id;
    }
    return open;
}

/// Whether `asked` mixes random dungeons with chosen ones (the client asks for one or the other).
bool mixesRandom(const(uint)[] asked) pure nothrow @nogc @safe
{
    bool random, chosen;
    foreach (slot; asked)
        if (slot >> 24 == lfgRandomType)
            random = true;
        else
            chosen = true;
    return random && chosen;
}

/// What a join or a role check's answer says of the player, packed in `GroupCommand.number`: its roles (bits 0-7),
/// level (8-15), the join's two switches (16, 17), whether it is on random dungeon cooldown (18: its node cannot
/// tell whether its group asks for a random dungeon), and whether it is of the Horde (19).
struct DungeonAsk
{
    ubyte roles;
    ubyte level;
    bool noPartial;
    bool achievements;
    bool randomCooldown;
    bool horde;

    /// Packed.
    uint packed() const pure nothrow @nogc @safe
    {
        return roles | uint(level) << 8 | uint(noPartial) << 16 | uint(achievements) << 17
            | uint(randomCooldown) << 18 | uint(horde) << 19;
    }

    /// Unpacked.
    static DungeonAsk of(uint number) pure nothrow @nogc @safe
    {
        return DungeonAsk(cast(ubyte) number, cast(ubyte)(number >> 8), (number & 1 << 16) != 0,
            (number & 1 << 17) != 0, (number & 1 << 18) != 0, (number & 1 << 19) != 0);
    }
}

/// Whether `asked` has a random dungeon.
bool asksRandom(const(uint)[] asked) pure nothrow @nogc @safe
{
    foreach (slot; asked)
        if (slot >> 24 == lfgRandomType)
            return true;
    return false;
}

/// The slots asked for and the player's locks, as `GroupCommand.numbers`: how many slots, the slots, then each
/// lock's slot and reason.
uint[] dungeonNumbers(const(uint)[] asked, const(DungeonLock)[] locks) pure nothrow @safe
{
    uint[] numbers = [cast(uint) asked.length];
    numbers ~= asked;
    foreach (lock; locks)
        numbers ~= [lock.slot, lock.reason];
    return numbers;
}

/// ditto, read back; false if malformed.
bool readDungeonNumbers(const(uint)[] numbers, out uint[] asked, out DungeonLock[] locks) pure nothrow @safe
{
    if (numbers.length == 0 || numbers[0] > numbers.length - 1 || (numbers.length - 1 - numbers[0]) % 2)
        return false;
    asked = numbers[1 .. 1 + numbers[0]].dup;
    for (size_t i = 1 + numbers[0]; i < numbers.length; i += 2)
        locks ~= DungeonLock(numbers[i], numbers[i + 1]);
    return true;
}

/// A player in a ticket.
struct DungeonSeeker
{
    ulong guid;
    ubyte roles;          /// its roles (`DungeonRole` bits); none until it answers the role check
    ubyte level;
    bool answered;        /// it answered its group's role check (the one who joined has)
    DungeonLock[] locks;  /// the dungeons closed to it, as its node said
}

/// One player alone, or a group, waiting.
struct DungeonTicket
{
    uint id;
    uint group;              /// its group's id (0: a player alone)
    DungeonSeeker[] members; /// the first joined (a group's leader)
    uint[] asked;            /// the slots asked for, as the client sent them
    string comment;
    bool noPartial;          /// not into a dungeon already under way
    bool achievements;
    bool checking;           /// its role check is under way
    long checkLeftMs;        /// ... and has this long left
    long waitedMs;           /// in the queue this long (past its role check)
    uint[] dungeons;         /// what it waits for: dungeon ids open to every member
    bool horde;              /// its faction's
    uint proposal;           /// the proposal it is in (0: none)
    bool backfill;           /// a Dungeon Finder group, its dungeon not done, asking for more for it

    /// Whether it waits to be matched: past its role check, in no proposal.
    bool waiting() const pure nothrow @nogc @safe
    {
        return !checking && !proposal;
    }

    /// The member with `guid`, or null.
    inout(DungeonSeeker)* member(ulong guid) inout pure nothrow @nogc
    {
        foreach (ref m; members)
            if (m.guid == guid)
                return &m;
        return null;
    }

    /// Whether every member answered.
    bool allAnswered() const pure nothrow @nogc @safe
    {
        foreach (ref m; members)
            if (!m.answered)
                return false;
        return true;
    }

    /// The members' roles.
    ubyte[] roles() const pure nothrow @safe
    {
        ubyte[] all;
        foreach (ref m; members)
            all ~= m.roles;
        return all;
    }

    /// Each member's locks.
    const(DungeonLock[])[] locks() const pure nothrow @safe
    {
        const(DungeonLock[])[] all;
        foreach (ref m; members)
            all ~= m.locks;
        return all;
    }
}

/// A player offered a dungeon.
struct ProposedMember
{
    ulong guid;
    uint ticket;     /// its ticket's id
    ubyte role;      /// the one role it would take (`DungeonRole`)
    bool answered;
    bool accepted;
}

/// A dungeon offered to the members of some tickets, who together make a group.
struct DungeonProposal
{
    uint id;
    uint dungeon;             /// its id in `LFGDungeons.dbc`
    ProposedMember[] members; /// in their tickets' order
    long leftMs;              /// to accept it

    /// The member with `guid`, or null.
    inout(ProposedMember)* member(ulong guid) inout pure nothrow @nogc
    {
        foreach (ref m; members)
            if (m.guid == guid)
                return &m;
        return null;
    }

    /// Whether every member accepted.
    bool accepted() const pure nothrow @nogc @safe
    {
        foreach (ref m; members)
            if (!m.accepted)
                return false;
        return true;
    }

    /// The tickets with a member who has not answered.
    uint[] unanswered() const pure nothrow @safe
    {
        uint[] ids;
        foreach (ref m; members)
            if (!m.answered && (!ids.length || ids[$ - 1] != m.ticket))
                ids ~= m.ticket;
        return ids;
    }

    /// The tickets in it, each once, in order.
    uint[] tickets() const pure nothrow @safe
    {
        uint[] ids;
        foreach (ref m; members)
            if (!ids.length || ids[$ - 1] != m.ticket)
                ids ~= m.ticket;
        return ids;
    }
}

/// A vote in a Dungeon Finder group to put a member out (the members but it vote; the one who asked agrees).
struct KickVote
{
    uint group;
    ulong target;
    string reason;
    ulong[] voters;   /// who voted, in order
    bool[] agreed;    /// ... and how
    long leftMs;

    /// The votes that agree.
    uint agreeing() const pure nothrow @nogc @safe
    {
        uint count;
        foreach (yes; agreed)
            count += yes;
        return count;
    }

    /// `guid`'s vote: whether it voted, and how.
    bool voted(ulong guid, out bool agrees) const pure nothrow @nogc @safe
    {
        foreach (i, voter; voters)
            if (voter == guid)
            {
                agrees = agreed[i];
                return true;
            }
        return false;
    }
}

/**
 * How long the queue keeps players waiting, our own estimate: for each dungeon as asked for (a random dungeon's
 * id, or the first chosen), a running average of the waits of those found a group, by the role each got (a new
 * wait weighs a quarter), and of them all. Unknown (-1) until someone of that role has been placed.
 */
struct WaitTimes
{
    /// A dungeon's: the tank's, healer's, damage's and everyone's, in seconds.
    static struct Dungeon
    {
        uint id;
        int[4] seconds = [-1, -1, -1, -1];
    }

    Dungeon[] dungeons; /// (plain data, kept with the queue)

    /// One of `dungeon`'s waiting `waited` ms was placed in role `role` (`DungeonRole`).
    void record(uint dungeon, ubyte role, long waited) pure nothrow @safe
    {
        auto at = indexOf(dungeon);
        if (at == dungeons.length)
            dungeons ~= Dungeon(dungeon);
        const sample = cast(int)(waited / 1000);
        foreach (i; [roleIndex(role), 3])
            if (i < 4)
            {
                const time = dungeons[at].seconds[i];
                dungeons[at].seconds[i] = time < 0 ? sample : (time * 3 + sample) / 4;
            }
    }

    private size_t indexOf(uint dungeon) const pure nothrow @nogc @safe
    {
        foreach (i, ref d; dungeons)
            if (d.id == dungeon)
                return i;
        return dungeons.length;
    }

    /// The wait for `dungeon` told to a ticket whose members offered `roles` (one alone) or still need `needs`
    /// (tanks, healers, damage; a group): the quickest of one's roles, the slowest a group lacks.
    QueueWait estimate(uint dungeon, ubyte roles, const ubyte[3] needs, bool alone) const pure nothrow @safe
    {
        QueueWait wait;
        const at = indexOf(dungeon);
        if (at == dungeons.length)
            return wait;
        const times = dungeons[at].seconds;
        wait.tank = times[0];
        wait.healer = times[1];
        wait.damage = times[2];
        wait.average = times[3];
        foreach (i, role; [DungeonRole.tank, DungeonRole.healer, DungeonRole.damage])
        {
            const t = times[i];
            if (t < 0 || (alone ? !(roles & role) : !needs[i]))
                continue;
            if (wait.mine < 0 || (alone ? t < wait.mine : t > wait.mine))
                wait.mine = t;
        }
        return wait;
    }

    private static size_t roleIndex(ubyte role) pure nothrow @nogc @safe
    {
        return role & DungeonRole.tank ? 0 : role & DungeonRole.healer ? 1 : role & DungeonRole.damage ? 2 : 4;
    }
}

unittest
{
    WaitTimes times;
    ubyte[3] none;
    assert(times.estimate(261, DungeonRole.damage, none, alone: true) == QueueWait.init);
    times.record(261, DungeonRole.tank, 20_000);
    times.record(261, DungeonRole.damage, 600_000);
    times.record(261, DungeonRole.damage, 200_000);
    const wait = times.estimate(261, DungeonRole.tank | DungeonRole.damage, none, alone: true);
    assert(wait.tank == 20 && wait.healer == -1 && wait.damage == 500 && wait.mine == 20);
    assert(wait.average == ((20 * 3 + 600) / 4 * 3 + 200) / 4);
    // A group short of a tank and one dealing damage waits for the slower; one short of a healer, not known.
    assert(times.estimate(261, 0, [1, 0, 1], alone: false).mine == 500);
    assert(times.estimate(261, 0, [0, 1, 0], alone: false).mine == -1);
}

/// See the module documentation.
struct DungeonQueue
{
    DungeonTicket[] tickets;
    uint nextId = 1;
    DungeonProposal[] proposals;
    uint nextProposal = 1;
    KickVote[] kickVotes; /// at most one a group
    WaitTimes waits;

    /// The ticket `guid` is in, or null.
    inout(DungeonTicket)* ticketOf(ulong guid) inout pure nothrow @nogc
    {
        foreach (ref t; tickets)
            if (t.member(guid) !is null)
                return &t;
        return null;
    }

    /// The ticket with `id`, or null.
    inout(DungeonTicket)* ticket(uint id) inout pure nothrow @nogc
    {
        foreach (ref t; tickets)
            if (t.id == id)
                return &t;
        return null;
    }

    /// `t` added, under a new id (returned).
    uint add(DungeonTicket t) pure nothrow @safe
    {
        t.id = nextId++;
        if (nextId == 0)
            nextId = 1;
        tickets ~= t;
        return t.id;
    }

    /// Ticket `id` taken out; false if there was none.
    bool remove(uint id) pure nothrow @safe
    {
        foreach (i, ref t; tickets)
            if (t.id == id)
            {
                tickets = tickets[0 .. i] ~ tickets[i + 1 .. $];
                return true;
            }
        return false;
    }

    /// `ms` passed: the tickets' waits grow; returns the role checks that ran out of time (still queued, for
    /// the service to end), and `lateProposals` the proposals that did.
    uint[] update(long ms, out uint[] lateProposals) pure nothrow @safe
    {
        uint[] expired;
        foreach (ref t; tickets)
            if (t.checking)
            {
                t.checkLeftMs -= ms;
                if (t.checkLeftMs <= 0)
                    expired ~= t.id;
            }
            else
                t.waitedMs += ms;
        foreach (ref p; proposals)
        {
            p.leftMs -= ms;
            if (p.leftMs <= 0)
                lateProposals ~= p.id;
        }
        return expired;
    }

    /// The proposal with `id`, or null.
    inout(DungeonProposal)* proposal(uint id) inout pure nothrow @nogc
    {
        foreach (ref p; proposals)
            if (p.id == id)
                return &p;
        return null;
    }

    /// Dungeon `dungeon` offered to `members` (their tickets' members, in a role each), under a new id (returned):
    /// their tickets wait no more.
    uint propose(uint dungeon, ProposedMember[] members) pure nothrow
    {
        const id = nextProposal++;
        if (nextProposal == 0)
            nextProposal = 1;
        proposals ~= DungeonProposal(id, dungeon, members, proposalTime);
        foreach (ref m; members)
            if (auto t = ticket(m.ticket))
                t.proposal = id;
        return id;
    }

    /// Proposal `id` taken out: the tickets still queued in it wait again.
    void dropProposal(uint id) pure nothrow @safe
    {
        foreach (i, ref p; proposals)
            if (p.id == id)
            {
                proposals = proposals[0 .. i] ~ proposals[i + 1 .. $];
                break;
            }
        foreach (ref t; tickets)
            if (t.proposal == id)
                t.proposal = 0;
    }
}

unittest
{
    ubyte[3] needs;
    // A tank and two who can heal or deal damage: a healer and one dealing damage found, two more wanted.
    assert(rolesFill([DungeonRole.tank, DungeonRole.healer | DungeonRole.damage,
        DungeonRole.healer | DungeonRole.damage], needs) && needs == [0, 0, 2]);
    // Two tanks only: no group.
    assert(!rolesFill([DungeonRole.tank, DungeonRole.tank], needs));
    // Four dealing damage only: no group.
    assert(!rolesFill([DungeonRole.damage, DungeonRole.damage, DungeonRole.damage, DungeonRole.damage], needs));
    assert(rolesFill([], needs) && needs == [1, 1, 3]);
    assert(rolesForClass(3, 0x0E) == DungeonRole.damage && rolesForClass(11, 0x0F) == 0x0F);
    assert(rolesForClass(10, 0x0F) == 0 && rolesForClass(0, 0x0F) == 0);

    // A random dungeon stands for its group's listed dungeons of its difficulty.
    static LfgDungeonEntry row(uint id, uint type, uint difficulty, uint group, uint flags = lfgListed)
    {
        LfgDungeonEntry e;
        e.id = id;
        e.type = type;
        e.difficulty = difficulty;
        e.group = group;
        e.flags = flags;
        return e;
    }
    const rows = [row(261, lfgRandomType, 0, 4), row(202, 1, 0, 4), row(203, 1, 0, 4), row(205, 5, 1, 5),
        row(285, 1, 0, 4, lfgListed | lfgSeasonal), row(136, 1, 0, 2)];
    assert(dungeonsAsked([261 | 6 << 24], rows) == [202, 203]);
    assert(dungeonsAsked([136 | 1 << 24, 202 | 1 << 24, 202 | 1 << 24], rows) == [136, 202]);
    assert(mixesRandom([261 | 6 << 24, 202 | 1 << 24]) && !mixesRandom([202 | 1 << 24]));
    assert(openTo([202, 203], [[DungeonLock(203 | 1 << 24, 2)], []]) == [202]);

    DungeonQueue queue;
    DungeonTicket solo;
    solo.members = [DungeonSeeker(7, DungeonRole.damage, 80, true)];
    const a = queue.add(solo);
    DungeonTicket party;
    party.group = 3;
    party.members = [DungeonSeeker(8, DungeonRole.tank, 80, true), DungeonSeeker(9)];
    party.checking = true;
    party.checkLeftMs = roleCheckTime;
    const b = queue.add(party);
    assert(queue.ticketOf(9).id == b && queue.ticketOf(7).id == a && queue.ticketOf(1) is null);
    assert(!queue.ticket(b).allAnswered && queue.ticket(a).allAnswered);
    uint[] late;
    assert(queue.update(roleCheckTime - 1, late) == [] && queue.ticket(a).waitedMs == roleCheckTime - 1);
    assert(queue.update(1, late) == [b] && late == []);
    const offered = queue.propose(202, [ProposedMember(7, a, DungeonRole.damage)]);
    assert(!queue.ticket(a).waiting && queue.proposal(offered).tickets == [a] && !queue.proposal(offered).accepted);
    assert(queue.update(proposalTime, late) == [b] && late == [offered]);
    queue.dropProposal(offered);
    assert(queue.ticket(a).waiting && queue.proposal(offered) is null);
    assert(queue.remove(a) && !queue.remove(a) && queue.tickets.length == 1);

    const ask = DungeonAsk(DungeonRole.tank | DungeonRole.leader, 80, true, false, true, true);
    assert(DungeonAsk.of(ask.packed) == ask);
    uint[] asked;
    DungeonLock[] locks;
    assert(readDungeonNumbers(dungeonNumbers([261 | 6 << 24], [DungeonLock(205 | 5 << 24, 6)]), asked, locks)
        && asked == [261 | 6 << 24] && locks == [DungeonLock(205 | 5 << 24, 6)]);
    assert(!readDungeonNumbers([2, 1], asked, locks) && !readDungeonNumbers([0, 1], asked, locks)
        && !readDungeonNumbers([], asked, locks));
}
