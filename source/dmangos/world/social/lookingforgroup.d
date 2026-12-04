/**
 * 2.4.3's Looking For Group tool: who looks for a group, and for what. The client's own interface (FrameXML
 * LFGFrame.lua) is the source for what a player sets: three wishes ("I'm looking for a group for:"), one "Looking For
 * More" for its group, a comment, and two switches, auto join and auto fill, which work for dungeons and heroic
 * dungeons only (`AUTO_JOIN_TOOLTIP`: "Only works for dungeons"). The list a player browses is of its own faction.
 *
 * A wish is one number: the entry in `LFGDungeons.dbc` (bits 0-15) and its type (bits 24-31): 1 a dungeon, 2 a raid,
 * 3 a quest, 4 a zone, 5 a heroic dungeon (OregonCore, CMaNGOS-tbc). The client's list shows at most 50
 * (`MAX_LFGS_FROM_SERVER`) and how many there are in all.
 *
 * The list here is plain data with no world in it. The group service (`dmangos.world.social.groupservice`, on the
 * coordinator in a cluster) keeps it, takes the players' commands and answers them.
 */
module dmangos.world.social.lookingforgroup;

/// A wish's type (`LFGDungeons.dbc`'s `TypeID`, and the client's dropdown).
enum LfgType : ubyte
{
    none = 0,
    dungeon = 1,
    raid = 2,
    quest = 3,
    zone = 4,
    heroicDungeon = 5,
}

/// The most rows the client takes (`MAX_LFGS_FROM_SERVER`).
enum maxListed = 50;

/// A wish as the client sends it: entry and type in one number.
struct LfgSlot
{
    uint data;

    /// The wish of `type` for `entry`.
    static LfgSlot of(LfgType type, uint entry) pure nothrow @nogc @safe
    {
        return LfgSlot((entry & 0xFFFF) | (uint(type) << 24));
    }

    @property LfgType type() const pure nothrow @nogc @safe { return cast(LfgType)(data >> 24); }
    @property uint entry() const pure nothrow @nogc @safe { return data & 0xFFFF; }

    /// No wish: no type, or no entry.
    @property bool empty() const pure nothrow @nogc @safe { return type == LfgType.none || entry == 0; }

    /// Whether auto join and auto fill work for it: a dungeon or a heroic dungeon.
    @property bool automatic() const pure nothrow @nogc @safe
    {
        return !empty && (type == LfgType.dungeon || type == LfgType.heroicDungeon);
    }

    /// The same wish (bits 16-23 aside).
    bool sameAs(LfgSlot other) const pure nothrow @nogc @safe
    {
        return !empty && type == other.type && entry == other.entry;
    }
}

///
@safe unittest
{
    const deadmines = LfgSlot.of(LfgType.dungeon, 6);
    assert(deadmines.data == 0x0100_0006 && deadmines.entry == 6 && deadmines.type == LfgType.dungeon);
    assert(deadmines.automatic && !LfgSlot.of(LfgType.raid, 177).automatic && !LfgSlot(0).automatic);
    assert(LfgSlot.of(LfgType.heroicDungeon, 146).automatic);
    assert(deadmines.sameAs(LfgSlot(0x0100_0006 | 0x00AB_0000)), "bits 16-23 are not part of it");
    assert(!LfgSlot(0).sameAs(LfgSlot(0)), "no wish matches nothing");
}

/// One player in the tool.
struct LfgEntry
{
    ulong guid;
    uint team;             /// its faction (`Team`): the list is of one faction
    LfgSlot[3] wishes;     /// looking for a group for these
    LfgSlot more;          /// looking for more for its group
    string comment;
    bool autoJoin;         /// auto join: put in a group looking for more for one of its wishes
    bool autoFill;         /// auto fill: players looking for a group for its "more" put in its group

    /// Whether it looks for a group (any wish set).
    @property bool lookingForGroup() const pure nothrow @nogc @safe
    {
        foreach (w; wishes)
            if (!w.empty)
                return true;
        return false;
    }

    /// Whether it looks for more.
    @property bool lookingForMore() const pure nothrow @nogc @safe { return !more.empty; }

    /// Whether the automatic search runs for it (the client's searching eye): auto join with a dungeon wish, or auto
    /// fill with a dungeon "more".
    @property bool queued() const pure nothrow @nogc @safe
    {
        if (autoFill && more.automatic)
            return true;
        if (autoJoin)
            foreach (w; wishes)
                if (w.automatic)
                    return true;
        return false;
    }

    /// Whether it matters still: a wish, a "more", or a switch on.
    @property bool active() const pure nothrow @nogc @safe
    {
        return lookingForGroup || lookingForMore || autoJoin || autoFill || comment.length;
    }
}

/// A row of the list: a player, and whether it is listed for looking for more (else for a group).
struct LfgListed
{
    const(LfgEntry)* entry;
    bool forMore;
}

/// Everyone in the tool.
struct LookingForGroupList
{
    LfgEntry[] entries;

    /// The player's entry, or null.
    inout(LfgEntry)* find(ulong guid) inout pure nothrow @nogc @trusted // (into the array, not a copy)
    {
        foreach (ref e; entries)
            if (e.guid == guid)
                return &e;
        return null;
    }

    /// The player's entry, made if it has none.
    LfgEntry* entryOf(ulong guid, uint team) pure nothrow @safe
    {
        if (auto e = find(guid))
        {
            e.team = team;
            return e;
        }
        entries ~= LfgEntry(guid, team);
        return &entries[$ - 1];
    }

    /// The player out of the tool (logged out).
    void remove(ulong guid) pure nothrow @safe
    {
        import std.algorithm.mutation : remove;

        foreach (i, ref e; entries)
            if (e.guid == guid)
            {
                entries = entries.remove(i);
                return;
            }
    }

    /// An entry that no longer matters, gone.
    void forgetIfIdle(ulong guid) pure nothrow @safe
    {
        if (auto e = find(guid))
            if (!e.active)
                remove(guid);
    }

    /**
     * The rows for a player of faction `team` browsing `wish`: who looks for a group for it, then who looks for more
     * for it, in the order they came; at most `maxListed`. `total`: how many there are in all. A player in a group
     * (`inGroup`) is not listed as looking for a group: the client lets nobody in a party look for one
     * (`LFG_DISABLED_PARTY_TOOLTIP`).
     */
    LfgListed[] list(LfgSlot wish, uint team, scope bool delegate(ulong) inGroup, out size_t total) const
        @trusted // (ditto)
    {
        LfgListed[] rows;
        void add(const(LfgEntry)* e, bool forMore)
        {
            ++total;
            if (rows.length < maxListed)
                rows ~= LfgListed(e, forMore);
        }

        foreach (ref e; entries)
            if (e.team == team && !inGroup(e.guid))
                foreach (w; e.wishes)
                    if (w.sameAs(wish))
                    {
                        add(&e, false);
                        break;
                    }
        foreach (ref e; entries)
            if (e.team == team && e.more.sameAs(wish))
                add(&e, true);
        return rows;
    }
}

/// A match of the automatic search: `joiner` goes into the group of `leader`, for `wish`.
struct LfgMatch
{
    ulong joiner, leader;
    LfgSlot wish;
}

/**
 * What the automatic search finds now. Each player with auto fill on and a dungeon "more" (`LfgSlot.automatic`),
 * who leads its group or has none (`mayLead`), takes players of its faction with auto join on, in no group
 * (`inGroup`), who wish for that dungeon: the ones who came first, as many as its group has room for (`room`). A
 * player is matched once.
 */
LfgMatch[] matches(const ref LookingForGroupList tool, scope bool delegate(ulong) inGroup,
    scope bool delegate(ulong) mayLead, scope uint delegate(ulong) room)
{
    LfgMatch[] found;
    bool taken(ulong guid)
    {
        foreach (m; found)
            if (m.joiner == guid)
                return true;
        return false;
    }

    foreach (ref filler; tool.entries)
    {
        if (!filler.autoFill || !filler.more.automatic || taken(filler.guid) || !mayLead(filler.guid))
            continue;
        uint left = room(filler.guid);
        foreach (ref joiner; tool.entries)
        {
            if (left == 0)
                break;
            if (joiner.guid == filler.guid || joiner.team != filler.team || !joiner.autoJoin || taken(joiner.guid)
                || inGroup(joiner.guid))
                continue;
            foreach (w; joiner.wishes)
                if (w.sameAs(filler.more))
                {
                    found ~= LfgMatch(joiner.guid, filler.guid, filler.more);
                    --left;
                    break;
                }
        }
    }
    return found;
}

///
unittest
{
    LookingForGroupList tool;
    const deadmines = LfgSlot.of(LfgType.dungeon, 6), zone = LfgSlot.of(LfgType.zone, 12);
    auto leader = tool.entryOf(1, 469);
    leader.more = deadmines;
    leader.autoFill = true;
    foreach (ulong guid; 2 .. 8)
    {
        auto e = tool.entryOf(guid, 469);
        e.wishes[1] = deadmines;
        e.autoJoin = guid != 3; // 3 has not switched auto join on
    }
    tool.entryOf(8, 67).wishes[0] = deadmines; // the Horde
    tool.find(8).autoJoin = true;
    ulong[] grouped = [4];
    bool inGroup(ulong guid) { foreach (g; grouped) if (g == guid) return true; return false; }
    bool mayLead(ulong) { return true; }
    uint room(ulong) { return 2; }
    auto found = matches(tool, &inGroup, &mayLead, &room);
    assert(found == [LfgMatch(2, 1, deadmines), LfgMatch(5, 1, deadmines)],
        "the first two who switched auto join on, in no group, of the same faction; room for two");

    // A zone is not searched automatically; nor is a group whose leader is someone else.
    tool.find(1).more = zone;
    assert(matches(tool, &inGroup, &mayLead, &room).length == 0);
    tool.find(1).more = deadmines;
    bool notLeader(ulong) { return false; }
    assert(matches(tool, &inGroup, &notLeader, &room).length == 0);
}

///
unittest
{
    LookingForGroupList tool;
    const deadmines = LfgSlot.of(LfgType.dungeon, 6), ragefire = LfgSlot.of(LfgType.dungeon, 4);
    tool.entryOf(1, 469).wishes[0] = deadmines;
    tool.entryOf(2, 469).wishes[2] = deadmines;
    tool.entryOf(3, 67).wishes[0] = deadmines; // the Horde
    tool.entryOf(4, 469).more = deadmines;
    tool.entryOf(5, 469).wishes[1] = ragefire;
    size_t total;
    auto rows = tool.list(deadmines, 469, (ulong) => false, total);
    assert(total == 3 && rows.length == 3);
    assert(rows[0].entry.guid == 1 && !rows[0].forMore && rows[1].entry.guid == 2 && rows[2].entry.guid == 4
        && rows[2].forMore, "who looks for a group, then who looks for more; one faction");

    foreach (ulong guid; 10 .. 70)
        tool.entryOf(guid, 469).wishes[0] = ragefire;
    rows = tool.list(ragefire, 469, (ulong) => false, total);
    assert(rows.length == maxListed && total == 61, "50 rows, and how many in all");

    // The automatic search: dungeons only, and only with the switch on.
    auto e = tool.find(1);
    assert(!e.queued);
    e.autoJoin = true;
    assert(e.queued);
    e.wishes[0] = LfgSlot.of(LfgType.zone, 12);
    assert(!e.queued, "a zone: no auto join");

    // An entry with nothing set is forgotten; the switches alone keep it.
    e.wishes[0] = LfgSlot(0);
    tool.forgetIfIdle(1);
    assert(tool.find(1) !is null);
    e = tool.find(1);
    e.autoJoin = false;
    tool.forgetIfIdle(1);
    assert(tool.find(1) is null);
}
