/**
 * 2.4.3's Looking For Group packets (docs/PROTOCOL.md; `dmangos.world.social.lookingforgroup`). The client's
 * requests are as OregonCore, SunstriderCore and CMaNGOS-tbc all read them. The list and the status messages follow
 * CMaNGOS-tbc, the one core that sends the status (OregonCore sends only the list). Where the cores differ, noted
 * at each.
 */
module dmangos.protocol.lfg;

import dmangos.serialization;
import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.world.session.opcodes : Opcode;

/// `MSG_LOOKING_FOR_GROUP` from the client: the list for a wish (its type and entry) asked for.
struct ClientLfgQuery
{
    uint type;
    uint entry;
    uint unknown; /// (every core ignores it)
}

/// `CMSG_SET_LOOKING_FOR_GROUP`: wish `slot` (0 to 2) set to `data` (entry | type << 24; 0: none).
struct ClientSetLookingForGroup
{
    uint slot;
    uint data;
}

/// `CMSG_SET_LOOKING_FOR_MORE`: the group's "more" set to `data` (entry | type << 24).
struct ClientSetLookingForMore
{
    uint data;
}

/// `CMSG_SET_LFG_COMMENT`
struct ClientLfgComment
{
    @CString string comment;
}

/// One player listed: who, its level and zone, whether it looks for more (else for a group), its three wishes (for
/// more: its "more", then none), its comment, and its group's other members with their levels.
struct LfgRow
{
    ulong guid;
    uint level;
    uint zone;
    bool forMore;
    uint[3] wishes;
    string comment;
    ulong[] members;
    uint[] memberLevels;
}

/**
 * `MSG_LOOKING_FOR_GROUP` to the client: the list for a wish. Its type and entry, how many rows follow, how many
 * there are in all, then each row. A level is 32 bits, as SunstriderCore and CMaNGOS-tbc write it (OregonCore
 * writes 8: to check with the real client).
 */
Packet lookingForGroupList(uint type, uint entry, const(LfgRow)[] rows, uint total)
{
    ByteWriter w;
    w.put(type);
    w.put(entry);
    w.put(cast(uint) rows.length);
    w.put(total);
    foreach (ref r; rows)
    {
        w.putPackedGuid(r.guid);
        w.put(r.level);
        w.put(r.zone);
        w.put(ubyte(r.forMore));
        foreach (wish; r.wishes)
            w.put(wish);
        w.putCString(r.comment);
        w.put(cast(uint) r.members.length);
        foreach (i, member; r.members)
        {
            w.putPackedGuid(member);
            w.put(i < r.memberLevels.length ? r.memberLevels[i] : 0u);
        }
    }
    return Packet(Opcode.MSG_LOOKING_FOR_GROUP, w.data);
}

/// `SMSG_LFG_UPDATE`: whether the automatic search runs (the client's searching eye), whether the player looks for a
/// group, whether for more; then its "more" if it does.
Packet lfgUpdate(bool queued, bool lookingForGroup, bool lookingForMore, uint more)
{
    ByteWriter w;
    w.put(ubyte(queued));
    w.put(ubyte(lookingForGroup));
    w.put(ubyte(lookingForMore));
    if (lookingForMore)
        w.put(more);
    return Packet(Opcode.SMSG_LFG_UPDATE, w.data);
}

/// `SMSG_LFG_UPDATE_LFG`: the player's three wishes (back in the world: the client asks nothing, it is told).
Packet lfgUpdateWishes(const uint[3] wishes)
{
    ByteWriter w;
    foreach (wish; wishes)
        w.put(wish);
    return Packet(Opcode.SMSG_LFG_UPDATE_LFG, w.data);
}

/// `SMSG_LFG_UPDATE_LFM`: whether the player looks for more, and for what.
Packet lfgUpdateMore(bool lookingForMore, uint more)
{
    ByteWriter w;
    w.put(ubyte(lookingForMore));
    if (lookingForMore)
        w.put(more);
    return Packet(Opcode.SMSG_LFG_UPDATE_LFM, w.data);
}

unittest
{
    const rows = [LfgRow(0x01, 60, 1519, false, [0x0100_0006, 0, 0], "tank", [0x02], [58])];
    const p = lookingForGroupList(1, 6, rows, 3);
    assert(p.opcode == Opcode.MSG_LOOKING_FOR_GROUP);
    const(ubyte)[] want = [1, 0, 0, 0, 6, 0, 0, 0, 1, 0, 0, 0, 3, 0, 0, 0, // the wish; one row; three in all
        0x01, 0x01, 60, 0, 0, 0, 0xEF, 0x05, 0, 0, 0, // packed guid 1; level 60; zone 1519; for a group
        6, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 't', 'a', 'n', 'k', 0, // the wishes; the comment
        1, 0, 0, 0, 0x01, 0x02, 58, 0, 0, 0]; // one other member: packed guid 2, level 58
    assert(p.body_ == want);
    assert(lfgUpdate(true, false, true, 0x0100_0006).body_ == [1, 0, 1, 6, 0, 0, 1]);
    assert(lfgUpdate(false, true, false, 0).body_ == [0, 1, 0]);
}

/**
 * 3.3.5a's `SMSG_LFG_DISABLED`, empty: the Dungeon Finder is off; the client clears its state and says "This system
 * is currently disabled" (baaronz/decomp `LFGPacketHandler`), where without an answer its frame waited.
 */
Packet lfgDisabled()
{
    return Packet(Opcode.SMSG_LFG_DISABLED, null);
}
