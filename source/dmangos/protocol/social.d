/**
 * The friends and ignore packets of the 1.12 client (docs/PROTOCOL.md): the two lists and a friend's status.
 */
module dmangos.protocol.social;

import dmangos.serialization;
import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.world.session.opcodes : Opcode;
import dmangos.world.social : FriendInfo, FriendsResult, FriendStatus;

/// `SMSG_FRIEND_STATUS`: `result` about `guid` (with its state when it is online).
Packet friendStatus(FriendsResult result, ulong guid, const FriendInfo info = FriendInfo.init)
{
    ByteWriter w;
    w.put(cast(ubyte) result);
    w.put(guid);
    if (result == FriendsResult.addedOnline || result == FriendsResult.online)
    {
        w.put(cast(ubyte) info.status);
        w.put(info.area);
        w.put(info.level);
        w.put(info.classId);
    }
    return Packet(Opcode.SMSG_FRIEND_STATUS, w.data);
}

/// A friend as `friendList` shows it.
struct Friend
{
    ulong guid;
    FriendInfo info;
}

/// `SMSG_FRIEND_LIST`: the friends, each with its state (where it is, its level and class, when online).
Packet friendList(const(Friend)[] friends)
{
    ByteWriter w;
    w.put(cast(ubyte) friends.length);
    foreach (ref f; friends)
    {
        w.put(f.guid);
        w.put(cast(ubyte) f.info.status);
        if (f.info.status != FriendStatus.offline)
        {
            w.put(f.info.area);
            w.put(f.info.level);
            w.put(f.info.classId);
        }
    }
    return Packet(Opcode.SMSG_FRIEND_LIST, w.data);
}

/// `SMSG_IGNORE_LIST`: the players ignored.
Packet ignoreList(const(ulong)[] ignored)
{
    ByteWriter w;
    w.put(cast(ubyte) ignored.length);
    foreach (guid; ignored)
        w.put(guid);
    return Packet(Opcode.SMSG_IGNORE_LIST, w.data);
}

unittest
{
    assert(friendStatus(FriendsResult.removed, 5).body_ == [cast(ubyte) FriendsResult.removed, 5, 0, 0, 0, 0, 0, 0, 0]);
    assert(ignoreList([1]).body_ == [1, 1, 0, 0, 0, 0, 0, 0, 0]);
}

/// A player as the who list shows it.
struct WhoShown
{
    string name, guild;
    uint level, classId, race, zone;
}

/// `SMSG_WHO`: the players shown, and how many matched.
Packet whoList(const(WhoShown)[] shown, uint matches)
{
    ByteWriter w;
    w.put(cast(uint) shown.length);
    w.put(matches);
    foreach (ref p; shown)
    {
        w.putCString(p.name);
        w.putCString(p.guild);
        w.put(p.level);
        w.put(p.classId);
        w.put(p.race);
        w.put(p.zone);
    }
    return Packet(Opcode.SMSG_WHO, w.data);
}

/// `CMSG_ADD_FRIEND`, `CMSG_ADD_IGNORE`
struct ClientPlayerName
{
    @CString string name;
}
