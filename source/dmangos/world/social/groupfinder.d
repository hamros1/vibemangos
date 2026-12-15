/**
 * A Forever realm's Group Finder, as a board's gossip on 1.12, which has no Looking For Group window. Forever has
 * Classic Era's Group Finder (Blizzard's beta notes, 2026-10-08 and 10-16: "Group Finder postings", "the Looking For
 * Group UI ... eligibility statuses" of the dungeon list): players list themselves for an activity with a comment, and
 * others of their faction browse the listings ("Horde and Alliance players still cannot group together": "Choose Your
 * Ruleset"). It forms no groups and teleports no one.
 *
 * Ours: a board (our own creature, `boards`) in Stormwind and Orgrimmar. "List me" picks a category, then one of the
 * activities for the player's level and faction (1.12's `LFGDungeons.dbc`), and takes a comment (the gossip's code
 * box); "Browse" picks a category and an activity, and lists who is listed for it; picking one tells that player,
 * with the browser's name to click and whisper. The listings are the Looking For Group tool's (the group service's:
 * cluster-wide, gone at logout); the board's browse and pick go to it (`GroupOp.boardBrowse`, `boardPick`).
 */
module dmangos.world.social.groupfinder;

import std.format : format;
import dmangos.world.data.clientdata : ClassicLfgEntry, ClientData;

/// The boards, our own creatures (tools/world/own_npcs.py): Stormwind's, Orgrimmar's.
enum uint[2] boards = [9_100_004, 9_100_005];

/// The categories, as Classic Era's Group Finder has them, and their `LFGDungeons.dbc` types.
immutable string[4] categoryNames = ["Dungeons", "Raids", "Quests & Zones", "PvP"];
/// ditto
immutable uint[4] categoryTypes = [1, 2, 4, 5];

/// The most activities a menu shows (the gossip window's room).
enum maxShown = 30;

/// Category `category`'s activities, by level: those for a player of `level` and `team` (0 Horde, 1 Alliance) if
/// `eligibleOnly`, else all its faction's.
const(ClassicLfgEntry)*[] activities(const ClientData client, size_t category, uint level, uint team,
    bool eligibleOnly)
{
    import std.algorithm.sorting : sort;

    const(ClassicLfgEntry)*[] found;
    foreach (ref row; client.classicLfg.rows)
        if (row.type == categoryTypes[category] && (row.faction < 0 || row.faction == team)
            && (!eligibleOnly || (level >= row.minLevel && level <= row.maxLevel)))
            found ~= &row;
    found.sort!((a, b) => a.minLevel != b.minLevel ? a.minLevel < b.minLevel : a.id < b.id);
    return found.length > maxShown ? found[0 .. maxShown] : found;
}

/// An activity's option: its name and levels.
string activityText(const(ClassicLfgEntry)* row) pure @safe
{
    return row.minLevel == row.maxLevel ? format!"%s (%s)"(row.name, row.minLevel)
        : format!"%s (%s-%s)"(row.name, row.minLevel, row.maxLevel);
}

/// A listing's line in the browse menu.
string listingText(string name, uint level, string comment) pure @safe
{
    import std.algorithm.comparison : min;

    enum maxComment = 60;
    return comment.length ? format!"%s, level %s: %s"(name, level, comment[0 .. min($, maxComment)])
        : format!"%s, level %s"(name, level);
}

/// The activity of slot `data` (`LfgSlot`'s), or null.
const(ClassicLfgEntry)* activityOf(const ClientData client, uint data)
{
    return client is null ? null : client.classicLfg.lookup(data & 0xFFFF);
}

unittest
{
    assert(listingText("Anduin", 24, "") == "Anduin, level 24");
    assert(listingText("Anduin", 24, "need a healer") == "Anduin, level 24: need a healer");
    auto wc = new ClassicLfgEntry(1, "Wailing Caverns", 15, 28, 1, -1);
    auto ony = new ClassicLfgEntry(45, "Onyxia", 60, 60, 2, -1);
    assert(activityText(wc) == "Wailing Caverns (15-28)" && activityText(ony) == "Onyxia (60)");
}

/**
 * On a Forever realm, at a board: Anduin lists himself for Wailing Caverns with a comment; Varian, browsing it, sees
 * him and picks him, and Anduin is told Varian would like to join; at logout the listing is gone.
 */
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.clientversion : isTbc;
    import dmangos.dbc : buildDbc;
    import dmangos.protocol.npc : ClientGossipSelectOption, ServerGossipMessage;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.bytes : ByteReader;
    import dmangos.serialization : deserialize;
    import dmangos.world.creatures.creature : CreatureSpawn, CreatureTemplate;
    import dmangos.world.data.clientdata : classicLfgFormat;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.session.packets : ClientNpcGuid;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.editClientData.foreverIds[1] = 1;
    context.editClientData.classicLfg = typeof(context.editClientData.classicLfg).parse(buildDbc(classicLfgFormat,
        [[1u, 1, 0, 0, 0, 0, 0, 0, 0, 0, 15, 28, 1, uint.max]], cast(const(ubyte)[]) "\0Wailing Caverns\0"),
        "LFGDungeons.dbc");
    enum uint boardSpawn = 90_950;
    CreatureTemplate board = context.worldData.creatureTemplates[creatureBanker];
    board.entry = boards[0];
    context.worldData.creatureTemplates[boards[0]] = board;
    const at = Position(-8949.95f, -132.49f, 83.53f);
    context.worldData.creatureSpawns ~= CreatureSpawn(boardSpawn, boards[0], mapEasternKingdoms, -8948, -131, 83.5f);
    context.worldData.creatureCells[mapEasternKingdoms][cellKeyAt(-8948, -131)] ~=
        context.worldData.creatureSpawns.length - 1;
    const boardGuid = makeGuid(HighGuid.unit, boards[0], boardSpawn);
    auto anduin = loggedIn(context, db, 7, "Anduin", at, AccountLevel.player, raceHuman, 0, 20);
    auto varian = loggedIn(context, db, 8, "Varian", at, AccountLevel.player, raceHuman, 0, 22);
    anduin.read();
    varian.read();

    T packet(T)(const(ServerPacketRead)[] packets)
    {
        auto reader = ByteReader(bodyOf(packets, T.opcode));
        return deserialize!T(reader);
    }

    // A pick: the menu just sent (after a hello, if `hello`), and its option whose text has `text`; `code` the box's.
    void pick(ref TestClient who, string text, string code = null, bool hello = false)
    {
        if (hello)
            who.write(Opcode.CMSG_GOSSIP_HELLO, ClientNpcGuid(boardGuid));
        const menu = packet!ServerGossipMessage(who.read());
        foreach (i, item; menu.items)
            if (item.message.canFind(text))
            {
                ClientGossipSelectOption request;
                request.guid = boardGuid;
                request.option = cast(uint) i;
                request.code = cast(ubyte[]) (code ~ "\0").dup;
                static if (isTbc)
                    request.menuId = menu.menuId;
                return who.write(Opcode.CMSG_GOSSIP_SELECT_OPTION, request);
            }
        assert(false, "no option " ~ text);
    }
    bool told(ref TestClient who, string text)
    {
        return who.read().systemMessages.canFind!(line => line.canFind(text));
    }

    pick(anduin, "List me", null, hello: true);
    pick(anduin, "Dungeons");
    pick(anduin, "Wailing Caverns (15-28)", "need a healer");
    static if (isTbc)
        assert(anduin.read().canFind!(p => p.opcode == Opcode.SMSG_LFG_UPDATE && p.body_[1] == 1));
    else
        assert(told(anduin, "you are listed for Wailing Caverns"));

    pick(varian, "Browse", null, hello: true);
    pick(varian, "Dungeons");
    pick(varian, "Wailing Caverns");
    pick(varian, "Anduin, level 20: need a healer");
    assert(told(anduin, "would like to join your group for Wailing Caverns") , "the lister told");
    assert(told(varian, "Anduin has been told"));

    pick(anduin, "Take my Group Finder listing down", null, hello: true);
    static if (isTbc)
        assert(anduin.read().canFind!(p => p.opcode == Opcode.SMSG_LFG_UPDATE && p.body_[1] == 0));
    else
        assert(told(anduin, "your listing is taken down"));
    pick(varian, "Browse", null, hello: true);
    pick(varian, "Dungeons");
    pick(varian, "Wailing Caverns");
    assert(told(varian, "Nobody is listed"));
}
