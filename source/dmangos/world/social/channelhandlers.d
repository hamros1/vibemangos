/**
 * The client's chat channel requests (join, leave, list, moderate). Each finds the channel in the
 * player's command to the channels, wherever they are kept
 * (`dmangos.world.social.channelservice`); `dmangos.world.social.channel` does the rest.
 */
module dmangos.world.social.channelhandlers;

import dmangos.clientversion : isTbc;
import dmangos.protocol.channel : ClientJoinChannel, ClientLeaveChannel, channelNotify;

/// See the module documentation.
final class Channels
{
    import dmangos.world.core.online : OnlinePlayer;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.world.social.channelservice : ChannelOp;

    /// Runs an operation on a channel where the channels are kept (`ChannelService`), as this player.
    alias Command = void delegate(ChannelOp op, string channel, string arg);

    // All it needs: the player in its role online (its replies, its staff access), its command to the channels,
    // and the GM client channel's name as the settings say now (a reload changes it).
    private OnlinePlayer me;
    private Command command;
    private string delegate() gmClientChannel;

    ///
    this(OnlinePlayer me, Command command, string delegate() gmClientChannel)
    {
        this.me = me;
        this.command = command;
        this.gmClientChannel = gmClientChannel;
    }

    import std.algorithm.searching : canFind;
    import std.uni : sicmp;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.social.channel;
    import dmangos.world.core.names : normalizedName;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets;

package(dmangos.world):
    /// Checks a channel name and password: names are cut at 128 characters, passwords are not.
    bool checkChannelName(ref string channel, string password)
    {
        if (channel.length > 128)
        {
            size_t end = 128;
            while (end > 0 && (channel[end] & 0xC0) == 0x80)
                --end; // (not inside a character)
            channel = channel[0 .. end];
        }
        if (password.length > 128)
        {
            me.deliver(channelNotify(ChatNotify.wrongPassword, channel));
            return false;
        }
        // Chat links and colours ('|') are for game masters.
        if (!me.isStaff && channel.canFind('|'))
        {
            me.deliver(channelNotify(ChatNotify.invalidName, channel));
            return false;
        }
        return true;
    }

    /// Runs `op` on `channel` where the channels are (`ChannelService`).
    void channelCommand(ChannelOp op, string channel, string arg = null)
    {
        command(op, channel, arg);
    }

    @Handles(Opcode.CMSG_JOIN_CHANNEL, WorldState.inWorld)
    void handleJoinChannel(const ClientJoinChannel request)
    {
        string name = request.channel;
        if (name.length == 0 || !checkChannelName(name, request.password))
            return;
        // The GM client channel (`gm_client_channel`): only accounts with permissions may join it.
        const gmChannel = gmClientChannel();
        if (gmChannel.length && sicmp(gmChannel, name) == 0 && !me.isStaff)
            return;
        channelCommand(ChannelOp.join, name, request.password);
    }

    @Handles(Opcode.CMSG_LEAVE_CHANNEL, WorldState.inWorld)
    void handleLeaveChannel(const ClientLeaveChannel request)
    {
        if (request.channel.length)
            channelCommand(ChannelOp.leave, request.channel);
    }

    @Handles(Opcode.CMSG_CHANNEL_LIST, WorldState.inWorld)
    void handleChannelList(const ClientChannelName request)
    {
        channelCommand(ChannelOp.list, request.channel);
    }

    /// 2.4.3: the chat options' channel pane asks for a channel's members as `CMSG_CHANNEL_LIST` does (TrinityCore
    /// 3.3.5 `HandleChannelDisplayListQuery`, the same list).
    @Handles(Opcode.CMSG_CHANNEL_DISPLAY_LIST, WorldState.inWorld)
    void handleChannelDisplayList(const ClientChannelName request)
    {
        channelCommand(ChannelOp.list, request.channel);
    }

    /// 2.4.3: how many are on a channel (CMaNGOS-tbc `HandleGetChannelMemberCount`).
    @Handles(Opcode.CMSG_GET_CHANNEL_MEMBER_COUNT, WorldState.inWorld)
    void handleGetChannelMemberCount(const ClientChannelName request)
    {
        static if (isTbc)
            if (request.channel.length)
                channelCommand(ChannelOp.memberCount, request.channel);
    }

    @Handles(Opcode.CMSG_CHANNEL_PASSWORD, WorldState.inWorld)
    void handleChannelPassword(const ClientChannelPassword request)
    {
        channelCommand(ChannelOp.password, request.channel, request.password);
    }

    @Handles(Opcode.CMSG_CHANNEL_OWNER, WorldState.inWorld)
    void handleChannelOwner(const ClientChannelName request)
    {
        channelCommand(ChannelOp.owner, request.channel);
    }

    @Handles(Opcode.CMSG_CHANNEL_ANNOUNCEMENTS, WorldState.inWorld)
    void handleChannelAnnouncements(const ClientChannelName request)
    {
        channelCommand(ChannelOp.announcements, request.channel);
    }

    @Handles(Opcode.CMSG_CHANNEL_MODERATE, WorldState.inWorld)
    void handleChannelModerate(const ClientChannelName request)
    {
        channelCommand(ChannelOp.moderate, request.channel);
    }

    /// The commands aimed at a player, told apart by their opcode.
    @Handles([Opcode.CMSG_CHANNEL_SET_OWNER, Opcode.CMSG_CHANNEL_MODERATOR, Opcode.CMSG_CHANNEL_UNMODERATOR,
        Opcode.CMSG_CHANNEL_MUTE, Opcode.CMSG_CHANNEL_UNMUTE, Opcode.CMSG_CHANNEL_INVITE, Opcode.CMSG_CHANNEL_KICK,
        Opcode.CMSG_CHANNEL_BAN, Opcode.CMSG_CHANNEL_UNBAN], WorldState.inWorld)
    void handleChannelTarget(const ClientChannelTarget request, Opcode opcode)
    {
        const target = normalizedName(request.target);
        if (target is null)
            return;
        ChannelOp op;
        switch (opcode)
        {
        case Opcode.CMSG_CHANNEL_SET_OWNER: op = ChannelOp.setOwner; break;
        case Opcode.CMSG_CHANNEL_MODERATOR: op = ChannelOp.moderator; break;
        case Opcode.CMSG_CHANNEL_UNMODERATOR: op = ChannelOp.unmoderator; break;
        case Opcode.CMSG_CHANNEL_MUTE: op = ChannelOp.mute; break;
        case Opcode.CMSG_CHANNEL_UNMUTE: op = ChannelOp.unmute; break;
        case Opcode.CMSG_CHANNEL_INVITE: op = ChannelOp.invite; break;
        case Opcode.CMSG_CHANNEL_KICK: op = ChannelOp.kick; break;
        case Opcode.CMSG_CHANNEL_BAN: op = ChannelOp.ban; break;
        case Opcode.CMSG_CHANNEL_UNBAN: op = ChannelOp.unban; break;
        default:
            assert(0, "every opcode of the @Handles list has a case");
        }
        channelCommand(op, request.channel, target);
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

version (unittest)
{
    import dmangos.world.tests.testclient;
}

/// Two players in a custom channel: joining, talking, the member list, and teams kept apart.
unittest
{
    import dmangos.world.social.channel : ChatNotify;
    import dmangos.world.session.opcodes : Language;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(0, 0, 0));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(5000, 0, 0));
    auto thrall = loggedIn(context, db, 9, "Thrall", Position(-5000, 0, 0), AccountLevel.player, raceOrc);
    anduin.read();

    anduin.write(Opcode.CMSG_JOIN_CHANNEL, ClientChannelPassword("Stormwind", ""));
    const joined = anduin.read();
    assert(joined[0].opcode == Opcode.SMSG_CHANNEL_NOTIFY && joined[0].body_[0] == ChatNotify.youJoined);
    jaina.write(Opcode.CMSG_JOIN_CHANNEL, ClientChannelPassword("stormwind", ""));
    assert(anduin.read()[0].body_[0] == ChatNotify.joined, "custom channels announce");
    jaina.read();

    // Far apart, they talk through the channel.
    jaina.write(Opcode.CMSG_MESSAGECHAT, chatBody(ChatType.CHAT_MSG_CHANNEL, "hi", "Stormwind"));
    const heard = anduin.read();
    assert(heard.length == 1 && heard[0].opcode == Opcode.SMSG_MESSAGECHAT
        && heard[0].body_[0] == ChatType.CHAT_MSG_CHANNEL);
    jaina.read();

    // A language is usable in a channel once learned. Racial languages are retained on the wire.
    jaina.write(Opcode.CMSG_MESSAGECHAT, chatBody(ChatType.CHAT_MSG_CHANNEL, "unlearned", "Stormwind",
        Language.LANG_DARNASSIAN));
    assert(anduin.read().length == 0);
    assert(bodyOf(jaina.read(), Opcode.SMSG_MESSAGECHAT)[0] == ChatType.CHAT_MSG_SYSTEM);
    assert(jaina.session.character.state.setSkill(113, 300, 300));
    jaina.write(Opcode.CMSG_MESSAGECHAT, chatBody(ChatType.CHAT_MSG_CHANNEL, "learned", "Stormwind",
        Language.LANG_DARNASSIAN));
    const translated = bodyOf(anduin.read(), Opcode.SMSG_MESSAGECHAT);
    assert(translated[0] == ChatType.CHAT_MSG_CHANNEL && translated[1] == Language.LANG_DARNASSIAN);
    jaina.read();

    // The list: Anduin (owner and moderator) and Jaina.
    jaina.write(Opcode.CMSG_CHANNEL_LIST, ClientChannelName("Stormwind"));
    const list = bodyOf(jaina.read(), Opcode.SMSG_CHANNEL_LIST);
    assert(list[0 .. 10] == "Stormwind\0" && list[11 .. 15] == [2, 0, 0, 0]);

    // The Horde has channels of its own with the same names.
    assert(thrall.session.character.state.setSkill(109, 300, 300));
    thrall.write(Opcode.CMSG_MESSAGECHAT, chatBody(ChatType.CHAT_MSG_CHANNEL, "lok'tar", "Stormwind", Language.LANG_ORCISH));
    assert(thrall.read()[0].body_[0] == ChatNotify.notMember && anduin.read().length == 0);

    // Kicking takes a moderator; Anduin owns the channel.
    jaina.write(Opcode.CMSG_CHANNEL_KICK, ClientChannelTarget("Stormwind", "anduin"));
    assert(jaina.read()[0].body_[0] == ChatNotify.notModerator);
    anduin.write(Opcode.CMSG_CHANNEL_KICK, ClientChannelTarget("Stormwind", "jaina"));
    assert(jaina.read()[0].body_[0] == ChatNotify.playerKicked);

    // Leaving, and logging out, empties the channel, which then goes away.
    anduin.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    assert(context.channelService.channels.alliance.count == 0);
}


/// GM language skills are visible to the client and remain temporary.
unittest
{
    import dmangos.world.session.opcodes : languageSkills;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto gm = loggedIn(context, db, 7, "Anduin", Position(0, 0, 0), AccountLevel.gameMaster);
    auto character = gm.session.character.state;
    foreach (skill; languageSkills)
        assert(character.skillValue(skill)[1] != 0);
    assert(character.data.skills.length == 0);
}

/// The GM client channel (`gm_client_channel`): a player's join of it is dropped, a game master's goes through.
unittest
{
    import dmangos.world.social.channel : ChatNotify;
    import dmangos.world.core.config : WorldConfig;

    auto db = newDatabase();
    auto context = newCreationContext(db, (ref WorldConfig settings) { settings.gmClientChannel = "GmChat"; });
    auto player = loggedIn(context, db, 7, "Anduin", Position(0, 0, 0));
    auto gm = loggedIn(context, db, 8, "Jaina", Position(5000, 0, 0), AccountLevel.gameMaster);
    player.read();
    gm.read();

    player.write(Opcode.CMSG_JOIN_CHANNEL, ClientChannelPassword("gmchat", ""));
    assert(player.read().length == 0);
    gm.write(Opcode.CMSG_JOIN_CHANNEL, ClientChannelPassword("GmChat", ""));
    const joined = gm.read();
    assert(joined.length && joined[0].opcode == Opcode.SMSG_CHANNEL_NOTIFY && joined[0].body_[0] == ChatNotify.youJoined);
}
