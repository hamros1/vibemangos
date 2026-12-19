/**
 * Chat channels as a cluster service (docs/SERVICES.md; first docs/CLUSTER.md).
 *
 * A channel's members may be simulated by any node, so the channels' state lives in one place: the
 * `ChannelService` hosted by the node the cluster placed the channels service on (`ChannelsHost`;
 * standalone, the one server). Every channel command a player gives (joining, leaving, talking,
 * moderating, logging out, changing zone) becomes a `ChannelCommand` with what the channels need of
 * the player, and a call of the service's `run`: on its node a direct call, from another the command
 * as bytes (`dmangos.cluster.services`). What a channel tells a member goes to the node simulating it
 * (`DeliverTo`), found by presence, or the node its last command came from. The service moves like a
 * region and carries its channel state on a clean handoff.
 */
module dmangos.world.social.channelservice;

import std.typecons : Flag, No, Yes;

import dmangos.protocol.packet : Packet;

public import dmangos.cluster.protocol : ChannelOp; // a cluster message's field

import dmangos.cluster.protocol : ChannelCommand;
import dmangos.cluster.services : Call, Service, ServiceKind;
import dmangos.world.social.channel;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.core.context : WorldContext;
import dmangos.world.core.online : OnlinePlayer;
import dmangos.protocol.opcodes : Language, Opcode;


/// `op` on `channel`, by `who`.
ChannelCommand channelCommand(const OnlinePlayer who, ChannelOp op, string channel, string arg = null,
    Language language = Language.LANG_UNIVERSAL)
{
    import dmangos.world.combat.honor : rankInfo;
    import dmangos.protocol.updatefields : PLAYER_BYTES_3;

    const p = who.state;
    return ChannelCommand(p.guid, p.data.name, p.data.race, who.allowsStaff("staff.support"), p.chatTag, op, channel, arg,
        cast(uint) language, rankInfo(p.values.getByte!PLAYER_BYTES_3(3)).visualRank, p.lookingForGroupListed);
}

/// A channel command for the channels service, and the node it came from.
struct ChannelCall
{
    ChannelCommand command;
    ushort via;
}

/// The channels as a cluster service: the node it is placed on runs every channel command.
@Service(ServiceKind.channels)
struct ChannelsHost
{
    ChannelService channels;

    ubyte[] saveState() const
    {
        return channels.saveState();
    }

    void tick(imported!"core.time".Duration)
    {
        channels.checkpoint(No.changed);
    }

    /// A player's channel command.
    @Call void run(const ref ChannelCall call)
    {
        channels.run(call.command, call.via);
    }
}

/// See the module documentation.
final class ChannelService : MemberDirectory
{
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    private WorldEnvironment env; /// what it runs on (docs/ARCHITECTURE.md, "Dependencies")

    /// The channels of each team.
    ChannelManagers channels;

    import dmangos.world.character : PlayerDirectory;
    import dmangos.world.cluster.hooks : ClusterHooks;
    import dmangos.world.cluster.servicecheckpoint : RealmServiceCheckpoint;

    private
    {
        PlayerDirectory players;
        ClusterHooks cluster;
        Member[ulong] members;    // players who gave a command, while in a channel
        RealmServiceCheckpoint durable;
    }

    private static struct SavedMember
    {
        ulong guid;
        string name;
        ubyte race;
        bool moderatesAll;
        byte pvpRank;
        ushort node;
    }

    private static struct SavedState
    {
        SavedChannel[] alliance, horde;
        SavedMember[] members;
    }

    ///
    this(WorldContext context, ClusterHooks cluster, const ClientData client, ChannelSettings settings,
        const(ubyte)[] state = null)
    {
        this.env = context;
        this.cluster = cluster;
        this.players = context;
        channels.alliance = new Channels(this, client, settings);
        channels.horde = settings.crossFaction ? channels.alliance : new Channels(this, client, settings);
        import core.time : Duration;

        auto checkpoint = RealmServiceCheckpoint(context, ServiceKind.channels);
        ushort previousNode;
        Duration age;
        const recovered = checkpoint.load(!state.length, previousNode, age);
        if (state.length)
            restoreState(state);
        else if (recovered.length)
        {
            import dmangos.log : warning;

            try
            {
                restoreState(recovered);
                nodeLost(previousNode);
            }
            catch (Exception error)
                warning!"channels: could not restore the saved service state: %s"(error.msg);
        }
        durable = checkpoint;
    }

    private void restoreState(const(ubyte)[] state)
    {
        import dmangos.plaindata : decode;

        if (!state.length)
            return;
        SavedState saved;
        decode(state, saved);
        channels.alliance.restoreState(saved.alliance);
        if (channels.horde !is channels.alliance)
            channels.horde.restoreState(saved.horde);
        foreach (ref row; saved.members)
        {
            auto member = new Member(players, env, cluster, row.guid, row.name, row.race, row.moderatesAll, row.node);
            member.pvpRank_ = row.pvpRank;
            members[row.guid] = member;
        }
    }

    private void checkpoint(Flag!"changed" changed)
    {
        durable.save(changed, () => saveState());
    }

    private ubyte[] saveState() const
    {
        import dmangos.plaindata : encode;

        SavedState saved;
        saved.alliance = channels.alliance.saveState();
        if (channels.horde !is channels.alliance)
            saved.horde = channels.horde.saveState();
        foreach (member; members)
            if (hasMembership(member.guid))
                saved.members ~= SavedMember(member.guid, member.name, member.race, member.moderatesAll,
                    member.pvpRank, member.node);
        ubyte[] bytes;
        encode(bytes, saved);
        return bytes;
    }

    private bool hasMembership(ulong guid) const
    {
        return channels.alliance.channelsOf(guid).length || channels.horde.channelsOf(guid).length;
    }

    /// Runs a command that came from node `via` (this node's own id for its own players).
    void run(const ChannelCommand c, ushort via)
    {
        import std.algorithm.comparison : among;

        const couldChange = c.op != ChannelOp.leaveAll || hasMembership(c.guid);
        scope (success)
            if (couldChange && !c.op.among(ChannelOp.say, ChannelOp.forcedSay, ChannelOp.list, ChannelOp.owner,
                    ChannelOp.invite))
                checkpoint(Yes.changed);
        auto who = memberFor(c, via);
        auto set = channels.forTeam(env.clientData.teamForRace(c.race));
        Channel named()
        {
            return set.find(c.channel, who);
        }

        final switch (c.op)
        {
        case ChannelOp.join:
            return set.getOrCreate(c.channel).join(who, c.arg);
        case ChannelOp.leave:
            if (auto channel = named())
                channel.leave(who);
            set.leftChannel(c.channel);
            return forgetIfIdle(who);
        case ChannelOp.list:
            if (auto channel = named())
                channel.sendList(who);
            return;
        case ChannelOp.memberCount:
            if (auto channel = named())
                channel.sendMemberCount(who);
            return;
        case ChannelOp.password:
            if (auto channel = named())
                channel.setPassword(who, c.arg);
            return;
        case ChannelOp.owner:
            if (auto channel = named())
                channel.sendOwner(who);
            return;
        case ChannelOp.announcements:
            if (auto channel = named())
                channel.toggleAnnouncements(who);
            return;
        case ChannelOp.moderate:
            if (auto channel = named())
                channel.toggleModeration(who);
            return;
        case ChannelOp.setOwner:
            if (auto channel = named())
                channel.setOwner(who, c.arg);
            return;
        case ChannelOp.moderator:
        case ChannelOp.unmoderator:
            if (auto channel = named())
                channel.setModeFlags(who, c.arg, MemberFlags.moderator, c.op == ChannelOp.moderator);
            return;
        case ChannelOp.mute:
        case ChannelOp.unmute:
            if (auto channel = named())
                channel.setModeFlags(who, c.arg, MemberFlags.muted, c.op == ChannelOp.mute);
            return;
        case ChannelOp.invite:
            if (auto channel = named())
                channel.invite(who, c.arg);
            return;
        case ChannelOp.kick:
        case ChannelOp.ban:
            if (auto channel = named())
                channel.kickOrBan(who, c.arg, c.op == ChannelOp.ban);
            return;
        case ChannelOp.unban:
            if (auto channel = named())
                channel.unban(who, c.arg);
            return;
        case ChannelOp.say:
            if (auto channel = named())
                channel.say(who, c.arg, cast(Language) c.language, c.chatTag);
            return;
        case ChannelOp.forcedSay:
            if (auto channel = set.find(c.channel, null))
                channel.forcedSay(c.guid, c.arg, c.chatTag);
            return;
        case ChannelOp.leaveLookingForGroup:
            set.leaveLookingForGroup(who);
            return forgetIfIdle(who);
        case ChannelOp.leaveAll:
            set.leaveAll(who);
            members.remove(c.guid);
            return;
        case ChannelOp.zoneChanged:
            set.zoneChanged(who, c.arg);
            return forgetIfIdle(who);
        }
    }

    /// Node `node` was lost: its players leave their channels, as if they had logged out.
    void nodeLost(ushort node)
    {
        Member[] gone;
        foreach (m; members)
        {
            if (m.node != node)
                continue;
            if (players.onlinePlayer(m.guid) !is null)
                m.node = env.node;
            else if (auto moved = players.remotePlayer(m.guid))
                m.node = moved.node;
            else
                gone ~= m;
        }
        foreach (m; gone)
        {
            channels.forTeam(env.clientData.teamForRace(m.race)).leaveAll(m);
            members.remove(m.guid);
        }
        if (gone.length)
            checkpoint(Yes.changed);
    }

    /// Players remembered (those in a channel, and the last to give a command).
    @property size_t remembered() const
    {
        return members.length;
    }

    /// `MemberDirectory`: a player online on any node.
    ChannelMember member(ulong guid)
    {
        if (auto known = guid in members)
            return *known;
        if (auto local = players.onlinePlayer(guid))
        {
            const p = local.state;
            return new Member(players, env, cluster, guid, p.data.name, p.data.race, false, env.node);
        }
        if (auto remote = players.remotePlayer(guid))
            return new Member(players, env, cluster, guid, remote.entry.name, remote.entry.race, false, remote.node);
        return null;
    }

    /// ditto
    ChannelMember member(string name)
    {
        if (auto local = players.onlinePlayer(name))
            return member(local.state.guid);
        if (auto remote = players.remotePlayer(name))
            return member(remote.entry.guid);
        return null;
    }

private:
    Member memberFor(const ref ChannelCommand c, ushort via)
    {
        if (auto known = c.guid in members)
        {
            known.update(c, via);
            return *known;
        }
        auto m = new Member(players, env, cluster, c.guid, c.name, c.race, c.moderateAll, via);
        m.update(c, via);
        members[c.guid] = m;
        return m;
    }

    void forgetIfIdle(Member who)
    {
        if (channels.forTeam(env.clientData.teamForRace(who.race)).channelsOf(who.guid).length == 0)
            members.remove(who.guid);
    }
}

/// A player as a channel member: its messages go to its node, wherever that is now.
private final class Member : ChannelMember
{
    import dmangos.world.character : PlayerDirectory;
    import dmangos.world.cluster.hooks : ClusterHooks;
    import dmangos.world.core.worldenvironment : WorldEnvironment;

    immutable ulong guid_;
    private
    {
        PlayerDirectory players;
        WorldEnvironment env;
        ClusterHooks cluster;
        string name_;
        ubyte race_;
        bool moderatesAll_;
        bool lookingForGroup_;
        byte pvpRank_;
        ushort node;              // where its last command came from
    }

    this(PlayerDirectory players, WorldEnvironment env, ClusterHooks cluster, ulong guid, string name, ubyte race,
        bool moderatesAll, ushort node)
    {
        this.players = players;
        this.env = env;
        this.cluster = cluster;
        guid_ = guid;
        name_ = name;
        race_ = race;
        moderatesAll_ = moderatesAll;
        this.node = node;
    }

    @property byte pvpRank() const
    {
        return pvpRank_;
    }

    void update(const ref ChannelCommand c, ushort via)
    {
        name_ = c.name;
        race_ = c.race;
        moderatesAll_ = c.moderateAll;
        pvpRank_ = c.pvpRank;
        lookingForGroup_ = c.lookingForGroup;
        node = via;
    }

    @property ulong guid() const { return guid_; }
    @property string name() const { return name_; }
    @property ubyte race() const { return race_; }
    @property bool moderatesAll() const { return moderatesAll_; }
    @property bool lookingForGroup() const { return lookingForGroup_; }

    void deliver(Opcode opcode, const(ubyte)[] body_)
    {
        if (auto local = players.onlinePlayer(guid_))
            return local.deliver(opcode, body_);
        if (cluster.deliverRemote is null)
            return;
        if (auto remote = players.remotePlayer(guid_))
            node = remote.node; // presence follows it between nodes
        if (node != env.node)
            cluster.deliverRemote(node, guid_, cast(ushort) opcode, body_);
    }

    void deliver(const Packet packet) { deliver(packet.opcode, packet.body_); }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

/// Players of two nodes in one channel, served by the coordinator; a lost node's players leave.
unittest
{
    import dmangos.cluster.protocol : PresenceEntry;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.nodeId = 1;
    struct Sent { ushort node; ulong guid; ushort opcode; ubyte code; }
    Sent[] sent;
    context.cluster.deliverRemote = (ushort node, ulong guid, ushort opcode, const(ubyte)[] body_) {
        sent ~= Sent(node, guid, opcode, body_[0]);
    };
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(0, 0, 0));
    anduin.read();
    auto service = context.channelService;

    // Anduin, here, joins; Jaina, on node 2, joins too: both hear of each other.
    service.run(channelCommand(anduin.session.character, ChannelOp.join, "Club"), 1);
    anduin.read();
    context.remotePlayers.presence(2, Yes.full, [PresenceEntry(0x40, "Jaina", 9, 1, 8, 10, 1, 12, 0, 0, "")], null);
    auto jaina = ChannelCommand(0x40, "Jaina", 1, false, 0, ChannelOp.join, "club", "", 0);
    service.run(jaina, 2);
    assert(sent.length == 1 && sent[0] == Sent(2, 0x40, Opcode.SMSG_CHANNEL_NOTIFY, ChatNotify.youJoined));
    assert(anduin.read()[0].body_[0] == ChatNotify.joined);

    // Jaina talks: Anduin hears it here, Jaina's copy goes to node 2.
    sent = null;
    auto say = ChannelCommand(0x40, "Jaina", 1, false, 0, ChannelOp.say, "Club", "hello", 7);
    service.run(say, 2);
    assert(anduin.read()[0].opcode == Opcode.SMSG_MESSAGECHAT);
    assert(sent.length == 1 && sent[0].opcode == Opcode.SMSG_MESSAGECHAT);

    // The owner, Anduin, makes Jaina a moderator by name: found through presence.
    service.run(channelCommand(anduin.session.character, ChannelOp.moderator, "Club", "jaina"), 1);
    assert(service.channels.alliance.find("Club", null).flagsOf(0x40) & MemberFlags.moderator);

    // The player's former node is lost after she handed off. Her channel membership survives.
    context.remotePlayers.presence(3, Yes.full, [PresenceEntry(0x40, "Jaina", 9, 1, 8, 10, 1, 12, 0, 0, "")], null);
    anduin.read();
    context.presenceLost(2);
    assert(service.channels.alliance.find("Club", null).isOn(0x40) && !anduin.read().length);

    // The current node is lost: Jaina leaves the channel, which Anduin is told.
    context.presenceLost(3);
    assert(!service.channels.alliance.find("Club", null).isOn(0x40));
    assert(anduin.read()[0].body_[0] == ChatNotify.left);

    // Anduin logs out: the channel goes, and nobody is remembered.
    service.run(channelCommand(anduin.session.character, ChannelOp.leaveAll, null), 1);
    assert(service.channels.alliance.count == 0 && service.remembered == 0);
}

/// A replacement host loads the last checkpoint and clears the failed node's disconnected member.
unittest
{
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
    assert(previous.services.start(ServiceKind.channels));
    auto service = previous.channelService;
    auto departing = ChannelCommand(10, "Uther", 1, false, 0, ChannelOp.leaveAll, "Side", "", 0);
    service.run(departing, 1);
    assert(!db.loadServiceCheckpoint(ServiceKind.channels, previous.config.realmId).revision);
    departing.op = ChannelOp.join;
    service.run(departing, 1);
    const joined = db.loadServiceCheckpoint(ServiceKind.channels, previous.config.realmId);
    departing.op = ChannelOp.leaveAll;
    service.run(departing, 1);
    const left = db.loadServiceCheckpoint(ServiceKind.channels, previous.config.realmId);
    assert(left.revision == joined.revision + 1 && service.channels.alliance.find("Side", null) is null);
    service.run(departing, 1);
    assert(db.loadServiceCheckpoint(ServiceKind.channels, previous.config.realmId) == left);

    auto disconnected = ChannelCommand(7, "Anduin", 1, false, 0, ChannelOp.join, "Club", "", 0);
    auto surviving = ChannelCommand(8, "Jaina", 1, false, 0, ChannelOp.join, "Club", "", 0);
    service.run(disconnected, 1);
    service.run(surviving, 3);
    disconnected.op = ChannelOp.password;
    disconnected.arg = "secret";
    service.run(disconnected, 1);
    const snapshot = db.loadServiceCheckpoint(ServiceKind.channels, previous.config.realmId);
    assert(snapshot.node == 1 && snapshot.revision && snapshot.state.length);
    previous.services.release(ServiceKind.channels);

    assert(replacement.services.start(ServiceKind.channels));
    auto recovered = replacement.channelService;
    auto club = recovered.channels.alliance.find("Club", null);
    assert(club !is null && !club.isOn(7) && club.isOn(8) && club.ownerOf == 8);
    auto visitor = ChannelCommand(9, "Tirion", 1, false, 0, ChannelOp.join, "Club", "", 0);
    recovered.run(visitor, 3);
    assert(!club.isOn(9), "the checkpoint kept the channel password");
    const advanced = db.loadServiceCheckpoint(ServiceKind.channels, previous.config.realmId);
    assert(advanced.node == 2 && advanced.revision > snapshot.revision);
    service.checkpoint(Yes.changed);
    assert(db.loadServiceCheckpoint(ServiceKind.channels, previous.config.realmId) == advanced, "the old host cannot overwrite recovery");
}

/// Players keep listening and channel controls survive when the channels service changes nodes.
unittest
{
    import dmangos.cluster.protocol : ServiceCall, ServiceReply;
    import dmangos.cluster.services : ServiceKind;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.packets : ClientChannelPassword;
    import dmangos.world.tests.testclient;

    // Two nodes, each its own world; the channels run on node 2.
    auto dbA = newDatabase(), dbB = newDatabase();
    auto a = newCreationContext(dbA), b = newCreationContext(dbB);
    a.nodeId = 1;
    b.nodeId = 2;
    a.services.stopAll();
    a.services.self = 1;
    b.services.self = 2;
    ushort host = 2;
    a.services.placement = b.services.placement = (ServiceKind) => host;
    a.services.sendCall = (ushort node, const ref ServiceCall c) { b.services.receiveCall(1, c); return true; };
    b.services.sendReply = (ushort node, const ref ServiceReply r) { a.services.receiveReply(2, r); return true; };
    b.services.sendCall = (ushort node, const ref ServiceCall c) { a.services.receiveCall(2, c); return true; };
    a.services.sendReply = (ushort node, const ref ServiceReply r) { b.services.receiveReply(1, r); return true; };
    // What node 2's channels tell node 1's players goes there (`DeliverTo`).
    b.cluster.deliverRemote = (ushort node, ulong guid, ushort opcode, const(ubyte)[] body_) {
        if (auto who = a.onlinePlayer(guid))
            who.deliver(cast(Opcode) opcode, body_);
    };
    a.cluster.deliverRemote = (ushort node, ulong guid, ushort opcode, const(ubyte)[] body_) {
        assert(node == 2);
        if (auto who = b.onlinePlayer(guid))
            who.deliver(cast(Opcode) opcode, body_);
    };

    auto anduin = loggedIn(a, dbA, 7, "Anduin", Position(0, 0, 0));
    auto jaina = loggedIn(b, dbB, 8, "Jaina", Position(0, 0, 0));
    anduin.read();
    jaina.read();
    assert(a.channelService is null && b.channelService !is null, "only node 2 hosts the channels");

    anduin.write(Opcode.CMSG_JOIN_CHANNEL, ClientChannelPassword("Club", ""));
    const joined = anduin.read();
    assert(joined.length && joined[0].opcode == Opcode.SMSG_CHANNEL_NOTIFY && joined[0].body_[0] == ChatNotify.youJoined,
        "the join ran on node 2 and its answer came back to node 1's player");
    jaina.write(Opcode.CMSG_JOIN_CHANNEL, ClientChannelPassword("Club", ""));
    jaina.read();
    anduin.read();
    // Node 2's player speaks: node 1's hears it.
    import dmangos.protocol.opcodes : ChatType;

    jaina.write(Opcode.CMSG_MESSAGECHAT, chatBody(ChatType.CHAT_MSG_CHANNEL, "hello across", "Club"));
    bool heard;
    foreach (p; anduin.read())
        heard = heard || p.opcode == Opcode.SMSG_MESSAGECHAT;
    assert(heard, "said on node 2, heard on node 1");

    b.remotePlayers.presence(1, Yes.full, [imported!"dmangos.cluster.protocol".PresenceEntry(
        7, "Anduin", 9, 1, 8, 10, 1, 12, 0, 0, "")], null);
    auto service = b.channelService;
    service.run(channelCommand(anduin.session.character, ChannelOp.password, "Club", "secret"), 1);
    service.run(channelCommand(anduin.session.character, ChannelOp.moderator, "Club", "Jaina"), 1);
    service.run(channelCommand(anduin.session.character, ChannelOp.moderate, "Club"), 1);
    auto uther = loggedIn(b, dbB, 9, "Uther", Position(0, 0, 0));
    service.run(channelCommand(uther.session.character, ChannelOp.join, "Club", "secret"), 2);
    service.run(channelCommand(anduin.session.character, ChannelOp.ban, "Club", "Uther"), 1);
    uther.read();
    anduin.read();
    jaina.read();

    const state = b.services.stop(ServiceKind.channels);
    host = 1;
    assert(a.services.start(ServiceKind.channels, state));
    assert(b.channelService is null);
    auto club = a.channelService.channels.alliance.find("CLUB", null);
    assert(club !is null && club.ownerOf == 7 && club.isOn(8) && (club.flagsOf(8) & MemberFlags.moderator),
        "the moved service keeps its owner, members and moderators");
    assert(a.channelService.remembered == 2 && !anduin.read().length && !jaina.read().length);

    jaina.write(Opcode.CMSG_MESSAGECHAT, chatBody(ChatType.CHAT_MSG_CHANNEL, "hello after handoff", "Club"));
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_MESSAGECHAT));
    assert(opcodesOf(jaina.read()).canFind(Opcode.SMSG_MESSAGECHAT));
    uther.write(Opcode.CMSG_JOIN_CHANNEL, ClientChannelPassword("Club", "secret"));
    assert(!club.isOn(9) && uther.read()[0].body_[0] == ChatNotify.banned);
    auto visitor = loggedIn(a, dbA, 10, "Tirion", Position(0, 0, 0));
    visitor.write(Opcode.CMSG_JOIN_CHANNEL, ClientChannelPassword("Club", ""));
    assert(!club.isOn(10) && visitor.read()[0].body_[0] == ChatNotify.wrongPassword);
}
