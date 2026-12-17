/**
 * Friends and ignore lists: up to 50
 * friends and 25 ignored players a character, kept in `character_social` (flag 1 a friend, 2
 * ignored). The friend list shows who is online (zone, level, class, away or busy), here or on
 * another node of a cluster; a player's friends hear when it comes online and goes offline; an
 * ignored player's whispers are refused (`CHAT_MSG_IGNORED`) and its group invitations too.
 * Mixed into `dmangos.world.session.Character`.
 */
module dmangos.world.social;

import dmangos.protocol.social : ClientPlayerName;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.social : ClientAddFriend, contactList;


/// `SocialFlag`
enum SocialFlag : ubyte
{
    friend = 0x01,
    ignored = 0x02,
}

/// The most friends and ignored players a character may have.
enum uint friendLimit = 50, ignoreLimit = 25;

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

/// See the module documentation.
final class Contacts
{
    import dmangos.protocol.social : Friend, friendList, friendStatus, ignoreList;
    import dmangos.world.character : Character, PlayerDirectory;
    import dmangos.world.cluster.hooks : ClusterHooks;
    import dmangos.world.core.idsource : IdSource;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.session : Handles, WorldState;

    private Character me;

    // What it uses of the world, handed at construction.
    private ClusterHooks cluster;
    private WorldEnvironment env;
    private IdSource ids;
    private PlayerDirectory players;

    ///
    this(Character me, ClusterHooks cluster, WorldEnvironment env, IdSource ids, PlayerDirectory players)
    {
        this.me = me;
        this.cluster = cluster;
        this.env = env;
        this.ids = ids;
        this.players = players;
    }

    import dmangos.bytes : ByteReader;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.social : FriendInfo, friendLimit, FriendsResult, FriendStatus,
        ignoreLimit, SocialFlag;

    private ubyte[ulong] social; // guid -> `SocialFlag`s
    private string[ulong] notes; // 2.4.3's: guid -> its note
    /// A note's most (the cores' column's).
    private enum size_t noteLimit = 48;

    /// Loads the player's friends and ignored players.
    package(dmangos.world) void loadSocial()
    {
        import dmangos.world.objects : HighGuid, makeGuid;

        social = null;
        notes = null;
        foreach (row; env.worldDatabase.loadSocial(me.state.lowGuid))
        {
            social[ids.playerGuid(row.other)] |= row.flags; // rows of older servers may split them
            if (row.note.length)
                notes[ids.playerGuid(row.other)] = row.note;
        }
    }

    /// Whether this player ignores `guid` (see also `OnlinePlayer.ignores`).
    public bool ignores(ulong guid) const
    {
        return (social.get(guid, 0) & SocialFlag.ignored) != 0;
    }

    /// Whether `guid` is on this player's friend list.
    bool befriends(ulong guid) const
    {
        return (social.get(guid, 0) & SocialFlag.friend) != 0;
    }

    /// Sends the friend list and the ignore list.
    package(dmangos.world) void sendSocialLists()
    {
        Friend[] friends;
        ulong[] ignored;
        foreach (guid, flags; social)
        {
            if (flags & SocialFlag.friend)
                friends ~= Friend(guid, friendInfo(guid), notes.get(guid, ""));
            if (flags & SocialFlag.ignored)
                ignored ~= guid;
        }
        static if (isTbc)
            me.deliver(contactList(friends, ignored)); // one list in 2.4.3
        else
        {
            me.deliver(friendList(friends));
            me.deliver(ignoreList(ignored));
        }
    }

    /// A friend's state, here or on another node; offline if it is not online
    /// (or a game master hiding from this player).
    FriendInfo friendInfo(ulong guid)
    {
        import dmangos.world.character.player : PlayerFlags;
        import dmangos.world.character : Character;

        if (auto other = players.onlinePlayer(guid))
            if (other.state !is null && (!other.state.gmTagOn || me.isStaff))
            {
                const c = other.state;
                const status = c.hasFlag(PlayerFlags.afk) ? FriendStatus.afk
                    : c.hasFlag(PlayerFlags.dnd) ? FriendStatus.dnd : FriendStatus.online;
                return FriendInfo(status, c.data.zone, c.data.level, c.data.classId);
            }
        if (auto remote = players.remotePlayer(guid))
        {
            import dmangos.world.core.context : PresenceFlags;

            const e = remote.entry;
            if ((e.flags & PresenceFlags.gmTag) && !me.isStaff)
                return FriendInfo.init;
            const status = (e.flags & PresenceFlags.afk) ? FriendStatus.afk
                : (e.flags & PresenceFlags.dnd) ? FriendStatus.dnd : FriendStatus.online;
            return FriendInfo(status, e.zone, e.level, e.classId);
        }
        return FriendInfo.init;
    }

    @Handles(Opcode.CMSG_FRIEND_LIST, WorldState.inWorld)
    void handleFriendList()
    {
        sendSocialLists();
    }

    /// The player adds a friend: by name, of the player's faction (unless allowed), not itself, not twice.
    @Handles(Opcode.CMSG_ADD_FRIEND, WorldState.inWorld)
    void handleAddFriend(const ClientAddFriend request)
    {
        import dmangos.world.objects : HighGuid, makeGuid;
        import dmangos.world.core.names : normalizedName;

        const name = normalizedName(request.name);
        const low = name.length ? env.worldDatabase.characterGuid(name) : 0;
        if (low == 0)
            return me.deliver(friendStatus(FriendsResult.notFound, 0));
        const guid = ids.playerGuid(low);
        if (guid == me.state.guid)
            return me.deliver(friendStatus(FriendsResult.self, guid));
        if (befriends(guid))
            return me.deliver(friendStatus(FriendsResult.already, guid));
        const info = env.worldDatabase.nameInfo(low);
        if (!me.isStaff && !env.settings.allowTwoSideAddFriend && !info.isNull
            && env.clientData.teamForRace(info.get.race) != env.clientData.teamForRace(me.state.race))
            return me.deliver(friendStatus(FriendsResult.enemy, guid));
        if (countWith(SocialFlag.friend) >= friendLimit)
            return me.deliver(friendStatus(FriendsResult.listFull, guid));
        setSocial(guid, cast(ubyte)(social.get(guid, 0) | SocialFlag.friend));
        string note;
        static if (isTbc)
            setNote(guid, note = clipped(request.note));
        const state = friendInfo(guid);
        me.deliver(friendStatus(state.status != FriendStatus.offline
            ? FriendsResult.addedOnline : FriendsResult.addedOffline, guid, state, note));
    }

    /// 2.4.3: the player writes a friend's note (CMaNGOS-tbc `HandleSetContactNotesOpcode`).
    @Handles(Opcode.CMSG_SET_CONTACT_NOTES, WorldState.inWorld)
    void handleSetContactNotes(const imported!"dmangos.protocol.social".ClientSetContactNotes request)
    {
        static if (isTbc)
            if (befriends(request.guid))
                setNote(request.guid, clipped(request.note));
    }

    private void setNote(ulong guid, string note)
    {
        if (note.length)
            notes[guid] = note;
        else
            notes.remove(guid);
        env.worldDatabase.saveSocialNote(me.state.lowGuid, cast(uint) guid, note);
    }

    /// A note within its most, cut at a whole character.
    private static string clipped(string note)
    {
        import std.utf : stride;

        size_t end;
        while (end < note.length && end + stride(note, end) <= noteLimit)
            end += stride(note, end);
        return note[0 .. end].idup;
    }

    @Handles(Opcode.CMSG_DEL_FRIEND, WorldState.inWorld)
    void handleDelFriend(const ClientGuid request)
    {
        if (!befriends(request.guid))
            return;
        setSocial(request.guid, cast(ubyte)(social[request.guid] & ~SocialFlag.friend));
        me.deliver(friendStatus(FriendsResult.removed, request.guid));
    }

    /// The player ignores someone: by name, not itself, not twice.
    @Handles(Opcode.CMSG_ADD_IGNORE, WorldState.inWorld)
    void handleAddIgnore(const ClientPlayerName request)
    {
        import dmangos.world.objects : HighGuid, makeGuid;
        import dmangos.world.core.names : normalizedName;

        const name = normalizedName(request.name);
        const low = name.length ? env.worldDatabase.characterGuid(name) : 0;
        if (low == 0)
            return me.deliver(friendStatus(FriendsResult.ignoreNotFound, 0));
        const guid = ids.playerGuid(low);
        if (guid == me.state.guid)
            return me.deliver(friendStatus(FriendsResult.ignoreSelf, guid));
        if (ignores(guid))
            return me.deliver(friendStatus(FriendsResult.ignoreAlready, guid));
        if (countWith(SocialFlag.ignored) >= ignoreLimit)
            return me.deliver(friendStatus(FriendsResult.ignoreFull, guid));
        setSocial(guid, cast(ubyte)(social.get(guid, 0) | SocialFlag.ignored));
        me.deliver(friendStatus(FriendsResult.ignoreAdded, guid));
    }

    @Handles(Opcode.CMSG_DEL_IGNORE, WorldState.inWorld)
    void handleDelIgnore(const ClientGuid request)
    {
        if (!ignores(request.guid))
            return;
        setSocial(request.guid, cast(ubyte)(social[request.guid] & ~SocialFlag.ignored));
        me.deliver(friendStatus(FriendsResult.ignoreRemoved, request.guid));
    }

    /**
     * On a login or logout: the players who have this one as a friend
     * (here, and in a cluster on the other nodes) hear of it. A game master hiding is not announced.
     */
    package(dmangos.world) void announceToFriends(bool online)
    {
        import dmangos.world.character : Character;

        if (me.state.gmTagOn)
            return;
        const info = online ? friendInfoOfSelf() : FriendInfo.init;
        foreach (session; players.onlinePlayers)
            if (session !is me && session.state !is null)
                session.contacts.friendNews(me.state.guid, online, info);
        if (cluster.announceFriendElsewhere !is null)
            cluster.announceFriendElsewhere(me.state.guid, online, info.status, info.area, info.level, info.classId);
    }

    static if (isWotlk)
    {
        /// 3.3.5a: tells those on this node who have this player as a friend of its AFK or DND, or its new zone. (The
        /// older clients have no such news: they read it as they open the list, as do those on other nodes.)
        package(dmangos.world) void tellFriends(FriendsResult what)
        {
            if (me.state is null || me.state.gmTagOn)
                return;
            foreach (session; players.onlinePlayers)
                if (session !is me && session.state !is null && session.contacts.befriends(me.state.guid))
                    session.deliver(friendStatus(what, me.state.guid, friendInfoOfSelf()));
        }
    }

    /// A player came online or went offline: told if it is a friend of this one.
    public void friendNews(ulong guid, bool online, const FriendInfo info)
    {
        if (!befriends(guid))
            return;
        me.deliver(friendStatus(online ? FriendsResult.online : FriendsResult.offline,
            guid, info));
    }

    private FriendInfo friendInfoOfSelf()
    {
        import dmangos.world.character.player : PlayerFlags;

        const status = me.state.hasFlag(PlayerFlags.afk) ? FriendStatus.afk
            : me.state.hasFlag(PlayerFlags.dnd) ? FriendStatus.dnd : FriendStatus.online;
        return FriendInfo(status, me.state.zone, me.state.level, me.state.classId);
    }

    private uint countWith(SocialFlag flag)
    {
        uint n;
        foreach (flags; social)
            n += (flags & flag) != 0;
        return n;
    }

    private void setSocial(ulong guid, ubyte flags)
    {
        if (flags)
            social[guid] = flags;
        else
            social.remove(guid);
        env.worldDatabase.saveSocial(me.state.lowGuid, cast(uint) guid, flags);
        if (!(flags & SocialFlag.friend) && guid in notes)
            setNote(guid, null); // a friend no more (still ignored): no note
    }
}

/**
 * Two players: Anduin befriends Jaina (online), hears when she logs out and back in; she ignores him,
 * so his whispers and his invitation are refused. Names that are no one's, or his own, are refused.
 */
unittest
{
    import dmangos.bytes : ByteWriter;
    import core.time : seconds;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets : ClientGroupName, ClientGuid, ClientPlayerLogin;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    const at = Position(-8949.95f, -132.49f, 83.53f);
    auto anduin = loggedIn(context, db, 7, "Anduin", at);
    auto jaina = loggedIn(context, db, 8, "Jaina", at);
    anduin.read();
    jaina.read();
    const jainaGuid = makeGuid(HighGuid.player, 8), anduinGuid = makeGuid(HighGuid.player, 7);

    ubyte[] name(string n)
    {
        ByteWriter w;
        w.putCString(n);
        return w.data.dup;
    }

    ubyte[] friend(string n) // 2.4.3's carries a note
    {
        ByteWriter w;
        w.putCString(n);
        static if (isTbc)
            w.putCString("tank");
        return w.data.dup;
    }

    FriendsResult statusResult(TestClient* c)
    {
        foreach (p; c.read())
            if (p.opcode == Opcode.SMSG_FRIEND_STATUS)
                return cast(FriendsResult) p.body_[0];
        return FriendsResult.dbError;
    }

    anduin.write(Opcode.CMSG_ADD_FRIEND, friend("jaina"));
    assert(statusResult(&anduin) == FriendsResult.addedOnline);
    assert(db.loadSocial(7).length == 1, "saved");
    static if (isTbc) // 2.4.3's note, kept and rewritten
    {
        import dmangos.protocol.social : ClientSetContactNotes;

        assert(db.loadSocial(7)[0].note == "tank");
        anduin.write(Opcode.CMSG_SET_CONTACT_NOTES, ClientSetContactNotes(jainaGuid, "healer"));
        assert(db.loadSocial(7)[0].note == "healer");
    }
    anduin.write(Opcode.CMSG_ADD_FRIEND, friend("Jaina"));
    assert(statusResult(&anduin) == FriendsResult.already);
    anduin.write(Opcode.CMSG_ADD_FRIEND, friend("Anduin"));
    assert(statusResult(&anduin) == FriendsResult.self);
    anduin.write(Opcode.CMSG_ADD_FRIEND, friend("Nobody"));
    assert(statusResult(&anduin) == FriendsResult.notFound);

    // Her logout and login are announced to him.
    jaina.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    jaina.session.update(30.seconds); // the logout's wait (a player's)
    assert(statusResult(&anduin) == FriendsResult.offline, "she went offline");
    jaina.read();
    jaina.write(Opcode.CMSG_PLAYER_LOGIN, ClientPlayerLogin(8));
    jaina.read();
    assert(statusResult(&anduin) == FriendsResult.online, "back online");

    // She ignores him: his whisper is refused, as is his invitation.
    jaina.write(Opcode.CMSG_ADD_IGNORE, name("anduin"));
    assert(statusResult(&jaina) == FriendsResult.ignoreAdded);
    anduin.write(Opcode.CMSG_MESSAGECHAT, chatBody(ChatType.CHAT_MSG_WHISPER, "hello", "Jaina"));
    const refused = anduin.read();
    assert(refused.length == 1 && refused[0].opcode == Opcode.SMSG_MESSAGECHAT && refused[0].body_[0] == ChatType.CHAT_MSG_IGNORED);
    assert(jaina.read().length == 0, "she hears nothing");
    anduin.write(Opcode.CMSG_GROUP_INVITE, ClientGroupName("jaina"));
    assert(context.groups.invitationOf(jaina.session.state.guid) is null, "no invitation");

    // His list after a login of his own: she is there, online.
    anduin.write(Opcode.CMSG_FRIEND_LIST, null);
    foreach (p; anduin.read())
        if (p.opcode == Opcode.SMSG_FRIEND_LIST)
            assert(p.body_[0] == 1 && p.body_[9] == FriendStatus.online);
    jaina.write(Opcode.CMSG_DEL_IGNORE, ClientGuid(anduinGuid));
    assert(statusResult(&jaina) == FriendsResult.ignoreRemoved && db.loadSocial(8).length == 0);
    cast(void) jainaGuid;
}
