/**
 * The friends and ignore packets of the 1.12 client (docs/PROTOCOL.md): the two lists and a friend's status.
 */
module dmangos.protocol.social;

import dmangos.serialization;
import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.protocol.opcodes : Opcode;
import dmangos.clientversion : isTbc;

/// `FriendsResult`
enum FriendsResult : ubyte
{
    dbError = 0x00,
    listFull = 0x01,
    online = 0x02,
    offline = 0x03,
    notFound = 0x04,
    removed = 0x05,
    addedOnline = 0x06,
    addedOffline = 0x07,
    already = 0x08,
    self = 0x09,
    enemy = 0x0A,
    ignoreFull = 0x0B,
    ignoreSelf = 0x0C,
    ignoreNotFound = 0x0D,
    ignoreAlready = 0x0E,
    ignoreAdded = 0x0F,
    ignoreRemoved = 0x10,
    flagsChanged = 0x1A, /// 3.3.5a: the friend's AFK or DND (the client's `FriendList::HandleStatus`)
    areaChanged = 0x1B,  /// 3.3.5a: where it is now
}

/// `FriendStatus`
enum FriendStatus : ubyte
{
    offline = 0,
    online = 1,
    afk = 2,
    dnd = 4,
}

/// What a friend list says of an online friend.
struct FriendInfo
{
    FriendStatus status;
    uint area, level, classId;
}

/// `SMSG_FRIEND_STATUS`: `result` about `guid` (with its state when it is online).
Packet friendStatus(FriendsResult result, ulong guid, const FriendInfo info = FriendInfo.init, string note = "")
{
    ByteWriter w;
    w.put(cast(ubyte) result);
    w.put(guid);
    // 2.4.3: a friend just added has its note (CMaNGOS-tbc and OregonCore `SendFriendStatus`)
    static if (isTbc)
        if (result == FriendsResult.addedOnline || result == FriendsResult.addedOffline)
            w.putCString(note);
    if (result == FriendsResult.addedOnline || result == FriendsResult.online)
    {
        w.put(cast(ubyte) info.status);
        w.put(info.area);
        w.put(info.level);
        w.put(info.classId);
    }
    else if (result == FriendsResult.flagsChanged)
        w.put(cast(ubyte) info.status);
    else if (result == FriendsResult.areaChanged)
        w.put(info.area);
    return Packet(Opcode.SMSG_FRIEND_STATUS, w.data);
}

/// A friend as `friendList` shows it.
struct Friend
{
    ulong guid;
    FriendInfo info;
    string note; /// 2.4.3's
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
    const away = FriendInfo(FriendStatus.afk, 1519, 80, 1);
    assert(friendStatus(FriendsResult.flagsChanged, 5, away).body_ == [0x1A, 5, 0, 0, 0, 0, 0, 0, 0, 2]);
    assert(friendStatus(FriendsResult.areaChanged, 5, away).body_ == [0x1B, 5, 0, 0, 0, 0, 0, 0, 0, 0xEF, 5, 0, 0]);
    assert(ignoreList([1]).body_ == [1, 1, 0, 0, 0, 0, 0, 0, 0]);
}

/// A player as the who list shows it.
struct WhoShown
{
    string name, guild;
    uint level, classId, race, zone;
    ubyte gender; /// 2.4.3 shows it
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
        static if (isTbc)
            w.put(p.gender); // 2.4.3 (CMaNGOS-tbc and OregonCore `HandleWhoOpcode`)
        w.put(p.zone);
    }
    return Packet(Opcode.SMSG_WHO, w.data);
}

/// `CMSG_ADD_FRIEND`, `CMSG_ADD_IGNORE`
struct ClientPlayerName
{
    @CString string name;
}

/// `CMSG_ADD_FRIEND`: a name; 2.4.3's, a note too.
struct ClientAddFriend
{
    @CString string name;
    static if (isTbc)
        @CString string note; ///
}

/// 2.4.3's `CMSG_SET_CONTACT_NOTES`: a friend's note.
struct ClientSetContactNotes
{
    ulong guid;
    @CString string note;
}

/**
 * `SMSG_CONTACT_LIST` (2.4.3, on 1.12's `SMSG_FRIEND_LIST` number): friends and ignored players in one list, each with
 * its flags (1 friend, 2 ignored) and a note (a friend's; none for the ignored), a friend with its state. Its first field says which
 * lists it is (1 friends, 2 ignored, 4 muted): 7, all of them, as OregonCore and SunstriderCore send the whole list
 * (CMaNGOS-tbc names only those it has entries in).
 */
Packet contactList(const(Friend)[] friends, const(ulong)[] ignored)
{
    enum uint friendFlag = 0x1, ignoredFlag = 0x2;
    enum uint everyList = 0x7; // friends, ignored, muted: the whole list
    ByteWriter w;
    w.put(everyList);
    w.put(cast(uint)(friends.length + ignored.length));
    foreach (ref f; friends)
    {
        w.put(f.guid);
        w.put(friendFlag);
        w.putCString(f.note);
        w.put(cast(ubyte) f.info.status);
        if (f.info.status != FriendStatus.offline)
        {
            w.put(f.info.area);
            w.put(f.info.level);
            w.put(f.info.classId);
        }
    }
    foreach (guid; ignored)
    {
        w.put(guid);
        w.put(ignoredFlag);
        w.putCString("");
    }
    return Packet(Opcode.SMSG_FRIEND_LIST, w.data);
}

unittest
{
    const packet = contactList([Friend(7, FriendInfo(FriendStatus.offline))], [9]);
    assert(packet.body_ == [7, 0, 0, 0, 2, 0, 0, 0, 7, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0,
        9, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0]);
}
