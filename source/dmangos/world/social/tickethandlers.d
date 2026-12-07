/**
 * A player's GM tickets and bug reports.
 */
module dmangos.world.social.tickethandlers;

import std.typecons : Flag, No, Yes;

final class Tickets
{
    import dmangos.log : info;
    import std.format : format;
    import dmangos.protocol.chat : chatPacket;
    import dmangos.world.session.opcodes : ChatType, Language, Opcode;
    import dmangos.world.data.database : TicketRecord;
    import dmangos.protocol.ticket : ClientBug, ClientTicketCreate, ClientTicketUpdate;
    import dmangos.world.character : Character;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.gm.ticketdesk : TicketDesk;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private Character me;

    // What it uses of the world, handed at construction.
    private WorldContext context;
    private WorldEnvironment env;
    private TicketDesk ticketDesk;

    ///
    this(Character me, WorldContext context, WorldEnvironment env, TicketDesk ticketDesk)
    {
        this.me = me;
        this.context = context;
        this.env = env;
        this.ticketDesk = ticketDesk;
    }

    /// Says `text` in the GM channel (`gm_client_channel`): to everyone in it, or (`toAll` false) to this player only.
    package(dmangos.world) void ticketChannelSay(string text, Flag!"toAll" toAll)
    {
        import dmangos.world.social.channelservice : ChannelOp;

        const channel = env.settings.gmClientChannel;
        if (channel.length == 0)
            return;
        if (toAll)
            context.channelCommand(me, ChannelOp.forcedSay, channel, text);
        else
            me.deliver(chatPacket(ChatType.CHAT_MSG_CHANNEL, Language.LANG_UNIVERSAL, me.state.guid,
                text, 0, channel));
    }

    /// The player's open ticket, if any.
    private bool openTicket(uint playerLow, out TicketRecord ticket)
    {
        foreach (t; env.worldDatabase.tickets(false))
            if (t.player == playerLow)
            {
                ticket = t;
                return true;
            }
        return false;
    }

    private void ticketResult(imported!"dmangos.protocol.ticket".TicketAnswer answer, uint result)
    {
        me.deliver(imported!"dmangos.protocol.ticket".ticketResult(answer, result));
    }

    /**
     * 2.4.3: the player reports a spammer (`CMSG_COMPLAIN`: 0 a letter, 1 a chat message; the spammer's guid, then what
     * of it): logged for the game masters, and acknowledged (CMaNGOS-tbc `HandleComplainOpcode`). The client itself
     * ignores the spammer's chat, or deletes its letters.
     */
    @Handles(Opcode.CMSG_COMPLAIN, WorldState.inWorld)
    void handleComplain(ref imported!"dmangos.bytes".ByteReader request)
    {
        if (request.remaining >= 9)
        {
            const kind = request.read!ubyte;
            const spammer = request.read!ulong;
            info!"%s reports %s spam from guid %s"(me.state.name, kind == 0 ? "mail" : "chat", spammer);
        }
        me.deliver(imported!"dmangos.protocol.ticket".complainResult());
    }

    /// 2.4.3: a game master survey's answers (`CMSG_GMSURVEY_SUBMIT`): taken, kept nowhere (as the cores).
    @Handles(Opcode.CMSG_GMSURVEY_SUBMIT, WorldState.inWorld)
    void handleSurveySubmit(ref imported!"dmangos.bytes".ByteReader request)
    {
    }

    /**
     * The player asks for help: its pending ticket goes (closed), and a new one is made with its words and
     * where it stands; the GM channel hears of it ("GmTicket:1:id:level:name").
     */
    @Handles(Opcode.CMSG_GMTICKET_CREATE, WorldState.inWorld)
    void handleTicketCreate(const ClientTicketCreate request)
    {
        import std.format : format;

        enum uint createSuccess = 2;
        TicketRecord t;
        t.map = request.map;
        t.x = request.x;
        t.y = request.y;
        t.z = request.z;
        t.text = request.text;
        TicketRecord pending;
        if (openTicket(cast(uint) me.state.guid, pending))
            env.worldDatabase.closeTicket(pending.id);
        t.player = cast(uint) me.state.guid;
        t.name = me.state.name;
        t.level = me.state.level;
        t.created = env.unixTime;
        t.id = env.worldDatabase.addTicket(t);
        if (!t.id)
            return;
        ticketResult(imported!"dmangos.protocol.ticket".TicketAnswer.created, createSuccess);
        ticketChannelSay(format!"GmTicket:1:%s:%s:%s"(t.id, t.level, t.name), Yes.toAll);
    }

    /// The player changes its ticket's words; the GM channel hears of it ("GmTicket:7:id").
    @Handles(Opcode.CMSG_GMTICKET_UPDATETEXT, WorldState.inWorld)
    void handleTicketUpdate(const ClientTicketUpdate request)
    {

        enum uint updateSuccess = 4, updateError = 5;
        TicketRecord t;
        if (!openTicket(cast(uint) me.state.guid, t))
            return ticketResult(imported!"dmangos.protocol.ticket".TicketAnswer.textUpdated, updateError);
        env.worldDatabase.updateTicketText(t.id, request.text, env.unixTime);
        ticketResult(imported!"dmangos.protocol.ticket".TicketAnswer.textUpdated, updateSuccess);
        ticketChannelSay(format!"GmTicket:7:%s"(t.id), Yes.toAll);
    }

    /// The player takes its ticket back; the GM channel hears of it ("GmTicket:6:id").
    @Handles(Opcode.CMSG_GMTICKET_DELETETICKET, WorldState.inWorld)
    void handleTicketDelete()
    {

        enum uint ticketDeleted = 9;
        TicketRecord t;
        const had = openTicket(cast(uint) me.state.guid, t);
        if (had)
            env.worldDatabase.closeTicket(t.id);
        ticketResult(imported!"dmangos.protocol.ticket".TicketAnswer.deleted, ticketDeleted);
        if (had)
            ticketChannelSay(format!"GmTicket:6:%s"(t.id), Yes.toAll);
    }

    /// The client asks for the player's ticket: its words, and how long it has waited.
    @Handles(Opcode.CMSG_GMTICKET_GETTICKET, WorldState.inWorld)
    void handleTicketGet()
    {
        enum uint hasText = 6, noTicket = 10;
        TicketRecord t;
        if (!openTicket(cast(uint) me.state.guid, t))
            return ticketResult(imported!"dmangos.protocol.ticket".TicketAnswer.got, noTicket);
        const days = (env.unixTime - t.created) / 86_400.0f;
        me.deliver(imported!"dmangos.protocol.ticket".ticketText(hasText, cast(uint) t.id, t.text, days));
    }

    /// The client asks whether tickets are taken (`.gmTicket toggle`).
    @Handles(Opcode.CMSG_GMTICKET_SYSTEMSTATUS, WorldState.inWorld)
    void handleTicketSystemStatus()
    {
        ticketResult(imported!"dmangos.protocol.ticket".TicketAnswer.systemStatus, ticketDesk.on ? 1 : 0);
    }

    /// The client reports a bug or makes a suggestion: kept in `bugreport`.
    @Handles(Opcode.CMSG_BUG, WorldState.inWorld)
    void handleBug(const ClientBug request)
    {
        info!"%s: '%s' %s (%s)"(me.remoteAddress, me.state.name,
            request.suggestion ? "made a suggestion" : "reported a bug", request.type);
        env.worldDatabase.saveBugReport(request.type, request.content);
    }
}
