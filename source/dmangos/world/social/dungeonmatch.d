/**
 * 3.3.5a's Dungeon Finder matching: which tickets of the queue (`dmangos.world.social.dungeonqueue`) make a group.
 *
 * Tickets are taken in the order they joined, so the one that has waited longest is matched first, with the first
 * tickets after it that fit: of its faction, a group of five at most together, with a dungeon open to all of them,
 * and roles that still make a group of one tank, one healer and three dealing damage (`rolesFill`). Five that fit
 * make a match; each member is given one of its roles (`assignRoles`).
 *
 * The search is bounded (`matchBudget` tickets looked at), so a long queue costs the coordinator a known amount each
 * second; what it does not reach waits for the next.
 */
module dmangos.world.social.dungeonmatch;

import dmangos.world.social.dungeonqueue;

/// A group of five.
enum size_t dungeonGroupSize = tanksWanted + healersWanted + damageWanted;

/// Tickets looked at in one search for a match, at most.
enum size_t matchBudget = 20_000;

/// Tickets that make a group: the members in a role each (in their tickets' order), and the dungeons (ids) open to
/// them all.
struct DungeonMatch
{
    ProposedMember[] members;
    uint[] dungeons;
}

/**
 * One role each of `roles` (`DungeonRole` bits) makes a group of one tank, one healer and three dealing damage:
 * `assigned` gets them (a tank first found, then a healer, as each member's roles allow). False if none does.
 */
bool assignRoles(const(ubyte)[] roles, ubyte[] assigned) pure nothrow @safe
in (assigned.length == roles.length)
{
    static immutable ubyte[3] order = [DungeonRole.tank, DungeonRole.healer, DungeonRole.damage];
    static immutable ubyte[3] wanted = [tanksWanted, healersWanted, damageWanted];
    ubyte[3] taken;
    bool place(size_t i)
    {
        if (i == roles.length)
            return taken == wanted;
        foreach (k, role; order)
            if ((roles[i] & role) && taken[k] < wanted[k])
            {
                ++taken[k];
                assigned[i] = role;
                if (place(i + 1))
                    return true;
                --taken[k];
            }
        return false;
    }
    return roles.length == dungeonGroupSize && place(0);
}

/// The first match in `tickets` (see the module documentation); false if none was found.
bool findMatch(const(DungeonTicket)[] tickets, out DungeonMatch match, size_t budget = matchBudget) pure nothrow @safe
{
    size_t[] chosen;
    ubyte[] roles;
    size_t looked;

    // A group already in its dungeon (a backfill) is one a match: not with another, nor with those who asked not
    // to be sent into a dungeon under way.
    bool underWayFits(const ref DungeonTicket t)
    {
        foreach (i; chosen)
            if ((t.backfill && (tickets[i].backfill || tickets[i].noPartial)) || (t.noPartial && tickets[i].backfill))
                return false;
        return true;
    }

    bool search(size_t from, const(uint)[] open)
    {
        if (roles.length == dungeonGroupSize)
        {
            auto assigned = new ubyte[](roles.length);
            if (!assignRoles(roles, assigned))
                return false;
            size_t k;
            foreach (i; chosen)
                foreach (ref m; tickets[i].members)
                    match.members ~= ProposedMember(m.guid, tickets[i].id, assigned[k++]);
            match.dungeons = open.dup;
            return true;
        }
        foreach (i; from .. tickets.length)
        {
            if (++looked > budget)
                return false;
            const t = &tickets[i];
            if (!t.waiting || !t.members.length || roles.length + t.members.length > dungeonGroupSize
                || (chosen.length && t.horde != tickets[chosen[0]].horde) || !underWayFits(*t))
                continue;
            const both = chosen.length ? common(open, t.dungeons) : t.dungeons;
            if (!both.length)
                continue;
            const before = roles.length;
            foreach (ref m; t.members)
                roles ~= cast(ubyte)(m.roles & groupRoles);
            ubyte[3] needs;
            if (rolesFill(roles, needs))
            {
                chosen ~= i;
                if (search(i + 1, both))
                    return true;
                chosen = chosen[0 .. $ - 1];
            }
            roles = roles[0 .. before].dup;
        }
        return false;
    }

    return search(0, null);
}

/// The ids in both.
private uint[] common(const(uint)[] a, const(uint)[] b) pure nothrow @safe
{
    uint[] both;
    foreach (id; a)
        foreach (other; b)
            if (id == other)
            {
                both ~= id;
                break;
            }
    return both;
}

unittest
{
    enum ubyte tank = DungeonRole.tank, healer = DungeonRole.healer, damage = DungeonRole.damage;
    ubyte[5] assigned;
    // A druid who can do anything takes what the others leave.
    assert(assignRoles([damage, tank | healer | damage, damage, tank, damage], assigned[])
        && assigned == [damage, healer, damage, tank, damage]);
    assert(!assignRoles([damage, damage, damage, damage, tank], assigned[]));

    static DungeonTicket ticket(uint id, const(uint)[] dungeons, const(ubyte)[] roles, bool horde = false)
    {
        DungeonTicket t;
        t.id = id;
        t.dungeons = dungeons.dup;
        t.horde = horde;
        foreach (i, r; roles)
            t.members ~= DungeonSeeker(id * 10 + i, r, 80, true);
        return t;
    }
    // A Horde party of a tank and two dealing damage, an Alliance healer who does not count for the Horde, two
    // waiting for another dungeon, and a healer: four for 202 or 203.
    auto tickets = [
        ticket(1, [202, 203], [tank, damage, damage], true),
        ticket(2, [202], [healer]),
        ticket(3, [205], [healer | damage], true),
        ticket(4, [203, 202], [healer], true),
        ticket(5, [205], [damage], true),
    ];
    DungeonMatch m;
    assert(!findMatch(tickets, m));
    tickets ~= ticket(6, [203], [damage | healer], true);
    assert(findMatch(tickets, m));
    assert(m.dungeons == [203] && m.members.length == 5);
    assert(m.members[3] == ProposedMember(40, 4, healer) && m.members[4] == ProposedMember(60, 6, damage));
    // A ticket in a proposal or a role check is not matched again.
    tickets[3].proposal = 1;
    assert(!findMatch(tickets, m));
    assert(!findMatch(tickets[0 .. 1], m) && !findMatch([], m));

    // A group in its dungeon short of a healer: not with one who will not go into a dungeon under way, nor with
    // another such group.
    auto more = [ticket(1, [202], [tank, damage, damage, damage]), ticket(2, [202], [healer]),
        ticket(3, [202], [healer])];
    more[0].backfill = more[2].backfill = true;
    more[1].noPartial = true;
    assert(!findMatch(more, m));
    more[1].noPartial = false;
    assert(findMatch(more, m) && m.members[4] == ProposedMember(20, 2, healer));
    more[1].proposal = 1;
    more[2] = ticket(3, [202], [healer, damage]);
    more[2].backfill = true;
    assert(!findMatch(more, m));
}
