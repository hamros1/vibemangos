/**
 * 3.3.5a's calendar (patch 3.0.2: "Players can now use the calendar to plan events"): the events players make, for
 * friends or their guild, and who is invited and how they answer. As with letters the database holds it all and is read
 * each time, so a player sees its calendar on whatever node it plays; those an event concerns hear of a change at once
 * wherever they are online.
 *
 * Who hears what, the limits and the errors are TrinityCore 3.3.5's (`CalendarHandler.cpp`, `CalendarMgr.cpp`). It lets
 * anyone change any event it knows the number of; here only an event's creator and its moderators may, and only those
 * invited and the guild see it, as the client's own buttons have it.
 */
module dmangos.world.social.calendarhandlers;

import dmangos.clientversion : isWotlk;
import std.typecons : Yes;
import dmangos.protocol.calendar;
import dmangos.protocol.ticket : complainResult;
import dmangos.world.character.calendarstore : CalendarEventRecord, CalendarInviteRecord;

static if (isWotlk):

/// The most events a player has of its own, and a guild.
enum size_t mostOwnEvents = 30, mostGuildEvents = 100;

/// See the module documentation.
final class CalendarBook
{
    import dmangos.world.social.grouphandlers : Grouping;
    import dmangos.world.character.roles : peer, PlayerSelf;
    import dmangos.protocol.packet : Packet;
    import dmangos.world.character : Character;
    import dmangos.world.character.achievements : packedTime;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.core.names : normalizePlayerName;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.social.group : GroupDirectory;
    import dmangos.world.social.guild : Guild, Guilds;
    import dmangos.world.social.postoffice : PostOffice;

    private PlayerSelf me;
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        Grouping grouping;
    }
    import dmangos.world.core.idsource : IdSource;
    private IdSource ids; /// new ids
    private WorldContext context; // the calendar's raid resets, player guids and mail ids
    private WorldEnvironment env;
    private GroupDirectory directory;
    private PostOffice postOffice;
    private Guilds guilds;
    private long nextEventAt; /// Unix time: when the player may make another event

    ///
    this(Character me, WorldContext context, WorldEnvironment env, GroupDirectory directory, PostOffice postOffice,
        Guilds guilds)
    {
        this.me = me;
        this.context = context;
        this.ids = context;
        this.env = env;
        this.directory = directory;
        this.postOffice = postOffice;
        this.guilds = guilds;
    }

    // -----------------------------------------------------------------------
    // Looking
    // -----------------------------------------------------------------------

    /// The calendar opened: the player's events and invitations, its lockouts and the raids' resets.
    @Handles(Opcode.CMSG_CALENDAR_GET_CALENDAR, WorldState.inWorld)
    void handleCalendarGet()
    {
        CalendarInviteInfo[] invites;
        CalendarEventInfo[] events;
        foreach (ref e; env.worldDatabase.calendarEvents(me.state.lowGuid, ownGuild()))
        {
            events ~= shown(e);
            foreach (ref i; e.invites)
                invites ~= shown(e, i);
        }
        me.deliver(calendar(cast(uint) env.unixTime, packedTime(env.unixTime), grouping.lockouts(),
            context.dungeons.raidResetSchedule(), invites, events));
    }

    /// How many invitations wait for an answer.
    @Handles(Opcode.CMSG_CALENDAR_GET_NUM_PENDING, WorldState.inWorld)
    void handleCalendarPending()
    {
        uint waiting;
        foreach (ref e; env.worldDatabase.calendarEvents(me.state.lowGuid, ownGuild()))
            foreach (ref i; e.invites)
                if (i.status == CalendarStatus.invited || i.status == CalendarStatus.tentative
                    || i.status == CalendarStatus.notSignedUp)
                    ++waiting;
        me.deliver(calendarPending(waiting));
    }

    /// One event looked at.
    @Handles(Opcode.CMSG_CALENDAR_GET_EVENT, WorldState.inWorld)
    void handleCalendarEvent(const ClientCalendarGetEvent request)
    {
        CalendarEventRecord e;
        if (found(request.event, e))
            sendEvent(CalendarSent.asked, e);
    }

    /// The guild's members of some levels and ranks, to invite them.
    @Handles(Opcode.CMSG_CALENDAR_GUILD_FILTER, WorldState.inWorld)
    void handleGuildFilter(const ClientCalendarGuildFilter request)
    {
        auto g = guilds.of(me.state.lowGuid);
        if (g is null)
            return;
        CalendarCandidate[] candidates;
        foreach (ref m; g.members)
        {
            if (m.guid == me.state.lowGuid || m.level < request.minLevel || m.level > request.maxLevel
                || m.rank > request.lowestRank)
                continue;
            if (candidates.length >= calendarMostInvites)
                return refuse(CalendarError.invitesExceeded);
            candidates ~= CalendarCandidate(ids.playerGuid(m.guid), m.level);
        }
        me.deliver(calendarCandidates(candidates, false));
    }

    /// The members of one of the player's arena teams, to invite them.
    @Handles(Opcode.CMSG_CALENDAR_ARENA_TEAM, WorldState.inWorld)
    void handleArenaTeam(const ClientCalendarArenaTeam request)
    {
        auto team = guilds.arenaTeams.find(request.team);
        if (team is null || team.member(me.state.lowGuid) is null)
            return;
        CalendarCandidate[] candidates;
        foreach (ref m; team.members)
            if (m.guid != me.state.lowGuid)
                candidates ~= CalendarCandidate(ids.playerGuid(m.guid), 0);
        me.deliver(calendarCandidates(candidates, true));
    }

    // -----------------------------------------------------------------------
    // Making and changing events
    // -----------------------------------------------------------------------

    /// An event made, with its first invitations (a guild's announcement has none).
    @Handles(Opcode.CMSG_CALENDAR_ADD_EVENT, WorldState.inWorld)
    void handleAddEvent(const ClientCalendarAddEvent request)
    {
        const date = unixTimeOf(request.date);
        if (!mayMake(date, (request.flags & (CalendarFlag.guildEvent | CalendarFlag.withoutInvites)) != 0))
            return;
        if (request.title.length == 0)
            return refuse(CalendarError.needsTitle);
        CalendarEventRecord e;
        e.creator = me.state.lowGuid;
        e.flags = request.flags;
        e.guild = isGuilds(e) ? ownGuild() : 0;
        describe(e, request, date);
        if (!isAnnouncement(e))
        {
            e.invites ~= CalendarInviteRecord(e.creator, e.creator, CalendarStatus.confirmed, CalendarRank.owner,
                env.unixTime);
            foreach (ref i; request.invites)
                if (const invitee = invitable(i.guid, e))
                {
                    if (e.invites.length >= calendarMostInvites)
                        break;
                    e.invites ~= CalendarInviteRecord(invitee, e.creator, CalendarStatus.invited,
                        i.rank ? CalendarRank.moderator : CalendarRank.player);
                }
        }
        begin(e, CalendarSent.made);
    }

    /// An event copied to another day, with those invited to it.
    @Handles(Opcode.CMSG_CALENDAR_COPY_EVENT, WorldState.inWorld)
    void handleCopyEvent(const ClientCalendarCopyEvent request)
    {
        CalendarEventRecord e;
        if (!found(request.event, e))
            return;
        if (e.guild ? e.guild != ownGuild() : e.creator != me.state.lowGuid)
            return refuse(CalendarError.eventInvalid);
        const date = unixTimeOf(request.date);
        if (!mayMake(date, e.guild != 0))
            return;
        e.date = date;
        e.creator = me.state.lowGuid;
        foreach (ref i; e.invites)
        {
            const own = i.invitee == e.creator;
            i.sender = e.creator;
            i.status = own ? CalendarStatus.confirmed : CalendarStatus.invited;
            i.rank = own ? CalendarRank.owner : i.rank ? CalendarRank.moderator : CalendarRank.player;
            i.responseDate = own ? env.unixTime : 0;
        }
        if (!isAnnouncement(e) && e.inviteOf(e.creator) is null)
            e.invites ~= CalendarInviteRecord(e.creator, e.creator, CalendarStatus.confirmed, CalendarRank.owner,
                env.unixTime);
        begin(e, CalendarSent.copied);
    }

    /// An event changed by its creator or a moderator.
    @Handles(Opcode.CMSG_CALENDAR_UPDATE_EVENT, WorldState.inWorld)
    void handleUpdateEvent(const ClientCalendarUpdateEvent request)
    {
        CalendarEventRecord e;
        if (!found(request.event, e) || !mayModerate(e))
            return;
        const date = unixTimeOf(request.date);
        if (date < env.unixTime)
            return refuse(CalendarError.eventPassed);
        if (request.title.length == 0)
            return refuse(CalendarError.needsTitle);
        const before = packedTime(e.date);
        // whose event it is stays as it was made; the rest of its flags may change
        enum uint whose = CalendarFlag.guildEvent | CalendarFlag.withoutInvites;
        e.flags = (request.flags & ~whose) | (e.flags & whose);
        describe(e, request, date);
        env.worldDatabase.saveCalendarEvent(e);
        const info = shown(e);
        toConcerned(e, (uint player) => calendarUpdated(info, before, player == me.state.lowGuid));
    }

    /// An event called off by its creator or a moderator: those invited hear it, and get a letter.
    @Handles(Opcode.CMSG_CALENDAR_REMOVE_EVENT, WorldState.inWorld)
    void handleRemoveEvent(const ClientCalendarRemoveEvent request)
    {
        CalendarEventRecord e;
        if (!found(request.event, e) || !mayModerate(e))
            return;
        env.worldDatabase.deleteCalendarEvent(e.id);
        const info = shown(e);
        toConcerned(e, (uint player) => calendarEventRemoved(info, player == me.state.lowGuid));
        foreach (ref i; e.invites)
            if (i.invitee != me.state.lowGuid)
                postCancellation(e, i.invitee);
    }

    // -----------------------------------------------------------------------
    // Invitations
    // -----------------------------------------------------------------------

    /// Someone invited by name: to an event, or to the one being made (the client keeps the list until it is).
    @Handles(Opcode.CMSG_CALENDAR_EVENT_INVITE, WorldState.inWorld)
    void handleInvite(const ClientCalendarInvite request)
    {
        string name = request.name;
        if (!normalizePlayerName(name))
            return;
        CalendarEventRecord e;
        if (!request.creating && (!found(request.event, e) || !mayModerate(e)))
            return;
        const invitee = env.worldDatabase.characterGuid(name);
        if (!invitee)
            return refuse(CalendarError.playerNotFound);
        if (!allied(invitee))
            return refuse(CalendarError.notAllied);
        if (env.worldDatabase.isIgnoring(invitee, me.state.lowGuid))
            return refuse(CalendarError.ignoringYou, name);
        auto theirs = guilds.of(invitee);
        // a guild's event asks no one of the guild: they sign up
        const guildEvent = request.creating ? request.guildEvent != 0 : e.guild != 0;
        if (guildEvent && theirs !is null && theirs.id == (request.creating ? ownGuild() : e.guild))
            return refuse(CalendarError.noGuildInvites);
        if (e.inviteOf(invitee) !is null)
            return refuse(CalendarError.alreadyInvited, name);
        if (e.invites.length >= calendarMostInvites)
            return refuse(CalendarError.invitesExceeded);
        auto invite = CalendarInviteRecord(invitee, me.state.lowGuid, CalendarStatus.invited, CalendarRank.player);
        invite.level = env.worldDatabase.characterLevel(invitee);
        if (request.creating)
        {
            const info = shown(e, invite);
            return me.deliver(calendarInvited(info, true));
        }
        add(e, invite);
    }

    /// The player signs up for its guild's event.
    @Handles(Opcode.CMSG_CALENDAR_EVENT_SIGNUP, WorldState.inWorld)
    void handleSignUp(const ClientCalendarSignUp request)
    {
        CalendarEventRecord e;
        if (!found(request.event, e))
            return;
        if (!e.guild || isAnnouncement(e))
            return refuse(CalendarError.eventInvalid);
        if (e.guild != ownGuild())
            return refuse(CalendarError.notInGuild);
        if (locked(e))
            return refuse(CalendarError.eventLocked);
        if (e.inviteOf(me.state.lowGuid) !is null)
            return refuse(CalendarError.alreadyInvited, me.state.name);
        if (e.invites.length >= calendarMostInvites)
            return refuse(CalendarError.invitesExceeded);
        auto invite = CalendarInviteRecord(me.state.lowGuid, me.state.lowGuid,
            request.tentative ? CalendarStatus.tentative : CalendarStatus.signedUp, CalendarRank.player, env.unixTime);
        invite.level = cast(ubyte) me.state.level;
        invite.guild = ownGuild();
        add(e, invite);
        me.deliver(calendarActionDone());
    }

    /// The player answers its own invitation.
    @Handles(Opcode.CMSG_CALENDAR_EVENT_RSVP, WorldState.inWorld)
    void handleAnswer(const ClientCalendarAnswer request)
    {
        CalendarEventRecord e;
        if (!found(request.event, e))
            return;
        auto own = e.inviteOf(me.state.lowGuid);
        if (own is null)
            return refuse(CalendarError.noInvite);
        if (request.status == CalendarStatus.removed)
            return removeInvite(e, me.state.lowGuid);
        if (locked(e))
            return refuse(CalendarError.eventLocked);
        with (CalendarStatus)
            if (request.status != accepted && request.status != declined && request.status != tentative
                && request.status != signedUp)
                return;
        own.status = cast(ubyte) request.status;
        own.responseDate = env.unixTime;
        tellStatus(e, *own);
        me.deliver(calendarActionDone());
    }

    /// Someone's status set by the creator or a moderator (confirmed, on standby, ...).
    @Handles(Opcode.CMSG_CALENDAR_EVENT_STATUS, WorldState.inWorld)
    void handleStatus(const ClientCalendarSetStatus request)
    {
        CalendarEventRecord e;
        if (!found(request.event, e) || !mayModerate(e))
            return;
        auto invite = e.inviteOf(inviteeOf(request.invite));
        if (invite is null)
            return refuse(CalendarError.noInvite);
        if (request.status >= CalendarStatus.removed)
            return;
        invite.status = cast(ubyte) request.status;
        tellStatus(e, *invite);
        directory.deliverTo(ids.playerGuid(invite.invitee), calendarActionDone());
    }

    /// Someone made a moderator by the creator, or no longer one.
    @Handles(Opcode.CMSG_CALENDAR_EVENT_MODERATOR_STATUS, WorldState.inWorld)
    void handleModerator(const ClientCalendarSetStatus request)
    {
        CalendarEventRecord e;
        if (!found(request.event, e))
            return;
        if (e.creator != me.state.lowGuid)
            return refuse(CalendarError.permissions);
        auto invite = e.inviteOf(inviteeOf(request.invite));
        if (invite is null)
            return refuse(CalendarError.noInvite);
        if (invite.invitee == e.creator || request.status > CalendarRank.moderator)
            return;
        invite.rank = cast(ubyte) request.status;
        env.worldDatabase.saveCalendarInvite(e.id, *invite);
        auto told = calendarRankChanged(shown(e), ids.playerGuid(invite.invitee), cast(CalendarRank) invite.rank);
        toConcerned(e, (uint) => told);
    }

    /// An invitation taken back, or one's own thrown away.
    @Handles(Opcode.CMSG_CALENDAR_EVENT_REMOVE_INVITE, WorldState.inWorld)
    void handleRemoveInvite(const ClientCalendarRemoveInvite request)
    {
        CalendarEventRecord e;
        if (!found(request.event, e))
            return;
        const invitee = inviteeOf(request.invite);
        if (e.inviteOf(invitee) is null)
            return refuse(CalendarError.noInvite);
        if (invitee == e.creator)
            return refuse(CalendarError.deleteCreatorFailed);
        if (invitee == me.state.lowGuid || mayModerate(e))
            removeInvite(e, invitee);
    }

    /// Someone's invitations reported: logged for the game masters, and answered (the client's calendar waits for it).
    @Handles(Opcode.CMSG_CALENDAR_COMPLAIN, WorldState.inWorld)
    void handleComplain(const ClientCalendarComplain request)
    {
        import dmangos.log : info;

        info!"%s reports calendar spam from guid %s (event %s)"(me.state.name, request.player, request.event);
        me.deliver(complainResult(Yes.ofCalendar));
    }

    // -----------------------------------------------------------------------
    // What they share
    // -----------------------------------------------------------------------

private:

    uint ownGuild()
    {
        auto g = guilds.of(me.state.lowGuid);
        return g is null ? 0 : g.id;
    }

    void refuse(CalendarError why, string player = null)
    {
        me.deliver(calendarResult(why, player));
    }

    static bool isGuilds(const ref CalendarEventRecord e)
    {
        return (e.flags & (CalendarFlag.guildEvent | CalendarFlag.withoutInvites)) != 0;
    }

    static bool isAnnouncement(const ref CalendarEventRecord e)
    {
        return (e.flags & CalendarFlag.withoutInvites) != 0;
    }

    /// Closed to answers: its creator locked it, or its day is past.
    bool locked(const ref CalendarEventRecord e)
    {
        return (e.flags & CalendarFlag.invitesLocked) != 0 || e.date < env.unixTime;
    }

    /// The event `id`, if this player may see it; otherwise refused.
    bool found(ulong id, out CalendarEventRecord e)
    {
        if (id && id <= uint.max)
            e = env.worldDatabase.calendarEvent(cast(uint) id);
        const seen = e.id && (e.creator == me.state.lowGuid || e.inviteOf(me.state.lowGuid) !is null
            || (e.guild && e.guild == ownGuild()));
        if (!seen)
            refuse(CalendarError.eventInvalid);
        return seen;
    }

    /// Whether this player may change `e`: refused if not.
    bool mayModerate(const ref CalendarEventRecord e)
    {
        const own = e.inviteOf(me.state.lowGuid);
        const may = e.creator == me.state.lowGuid || (own !is null && own.rank >= CalendarRank.moderator);
        if (!may)
            refuse(CalendarError.permissions);
        return may;
    }

    /// Whether this player may make an event on `date` now: refused if not.
    bool mayMake(long date, bool forGuild)
    {
        import std.algorithm.searching : count;

        auto why = CalendarError.none;
        const guild = ownGuild();
        auto events = env.worldDatabase.calendarEvents(me.state.lowGuid, guild);
        if (date < env.unixTime)
            why = CalendarError.eventPassed;
        else if (forGuild && !guild)
            why = CalendarError.notInGuild;
        else if (forGuild && events.count!(e => e.guild == guild) >= mostGuildEvents)
            why = CalendarError.guildEventsExceeded;
        else if (!forGuild && events.count!(e => !e.guild && e.creator == me.state.lowGuid) >= mostOwnEvents)
            why = CalendarError.eventsExceeded;
        else if (env.unixTime < nextEventAt)
            why = CalendarError.internal;
        if (why != CalendarError.none)
            refuse(why);
        return why == CalendarError.none;
    }

    /// What `request` (an event made or changed) says of `e`.
    void describe(Request)(ref CalendarEventRecord e, const ref Request request, long date)
    {
        import std.algorithm.comparison : min;
        import std.utf : toUTF8, byDchar;
        import std.range : take;

        // as long as the client's own boxes let them be
        e.title = request.title.byDchar.take(31).toUTF8;
        e.description = request.description.byDchar.take(255).toUTF8;
        e.type = min(request.type, ubyte(4));
        e.dungeon = request.dungeon;
        e.date = date;
        e.lockDate = request.lockDate ? unixTimeOf(request.lockDate) : 0;
    }

    /// The new event kept, shown to its maker, and told to those invited (a guild's: to the guild).
    void begin(ref CalendarEventRecord e, CalendarSent why)
    {
        enum cooldown = 5; // seconds between two events made
        nextEventAt = env.unixTime + cooldown;
        e.id = env.worldDatabase.addCalendarEvent(e);
        e = env.worldDatabase.calendarEvent(e.id); // with its invited characters' levels and guilds
        sendEvent(why, e);
        const info = shown(e);
        if (e.guild)
        {
            CalendarInviteInfo none;
            none.sender = ids.playerGuid(e.creator);
            none.status = CalendarStatus.notSignedUp;
            auto alert = calendarInviteAlert(info, none);
            foreach (player; guildMembers(e.guild))
                if (player != e.creator && e.inviteOf(player) is null)
                    directory.deliverTo(ids.playerGuid(player), alert);
        }
        foreach (ref i; e.invites)
            if (i.invitee != e.creator)
                alertOf(e, i);
    }

    /// An invitation added to an event there is.
    void add(ref CalendarEventRecord e, CalendarInviteRecord invite)
    {
        env.worldDatabase.saveCalendarInvite(e.id, invite);
        e.invites ~= invite;
        auto told = calendarInvited(shown(e, invite), invite.sender != invite.invitee);
        toConcerned(e, (uint) => told);
        if (invite.sender != invite.invitee)
            alertOf(e, invite);
    }

    void alertOf(const ref CalendarEventRecord e, const ref CalendarInviteRecord i)
    {
        directory.deliverTo(ids.playerGuid(i.invitee), calendarInviteAlert(shown(e), shown(e, i)));
    }

    void tellStatus(const ref CalendarEventRecord e, const ref CalendarInviteRecord i)
    {
        env.worldDatabase.saveCalendarInvite(e.id, i);
        const info = shown(e), invite = shown(e, i);
        toConcerned(e, (uint player) => calendarAnswered(info, invite, player == i.invitee));
    }

    void removeInvite(ref CalendarEventRecord e, uint invitee)
    {
        if (invitee == e.creator)
            return refuse(CalendarError.deleteCreatorFailed);
        env.worldDatabase.deleteCalendarInvite(e.id, invitee);
        const info = shown(e);
        auto told = calendarInviteRemoved(info, ids.playerGuid(invitee));
        toConcerned(e, (uint) => told); // the one removed too: `e` still has the invitation
        if (!e.guild)
            directory.deliverTo(ids.playerGuid(invitee), calendarInviteRemovedAlert(info));
    }

    /// A packet to everyone the event concerns: the guild whose event it is, its creator and those invited.
    void toConcerned(const ref CalendarEventRecord e, scope Packet delegate(uint player) packet)
    {
        bool[uint] told;
        void tell(uint player)
        {
            if (player !in told)
                directory.deliverTo(ids.playerGuid(player), packet(player));
            told[player] = true;
        }
        tell(e.creator);
        foreach (player; guildMembers(e.guild))
            tell(player);
        foreach (ref i; e.invites)
            tell(i.invitee);
    }

    uint[] guildMembers(uint guild)
    {
        uint[] players;
        if (auto g = guild ? guilds.find(guild) : null)
            foreach (ref m; g.members)
                players ~= m.guid;
        return players;
    }

    /// The low guid of `guid`, a character that may be invited to the new event `e`; 0 if it may not.
    uint invitable(ulong guid, const ref CalendarEventRecord e)
    {
        import dmangos.world.objects : isPlayerGuid, lowGuid;

        if (!isPlayerGuid(guid))
            return 0;
        const player = lowGuid(guid);
        if (e.inviteOf(player) !is null || !allied(player)
            || env.worldDatabase.isIgnoring(player, me.state.lowGuid))
            return 0;
        return player;
    }

    /// Whether the character `player` exists and is of this player's side.
    bool allied(uint player)
    {
        const race = cast(ubyte) env.worldDatabase.characterRaceAccount(player)[0];
        return race && env.clientData.teamForRace(race) == env.clientData.teamForRace(me.state.race);
    }

    void sendEvent(CalendarSent why, const ref CalendarEventRecord e)
    {
        CalendarInviteInfo[] invites;
        foreach (ref i; e.invites)
            invites ~= shown(e, i);
        const info = shown(e);
        me.deliver(calendarEvent(why, info, invites));
    }

    /// A letter to `player`: the event was called off (the client makes its text of who did it, the title and the day).
    void postCancellation(const ref CalendarEventRecord e, uint player)
    {
        import std.conv : text;
        import dmangos.world.data.database : MailRecord;

        enum ubyte fromCalendar = 5;
        enum uint copied = 0x4, aboutCalendar = 0x100;
        MailRecord mail;
        mail.messageType = fromCalendar;
        mail.sender = e.id;
        mail.receiver = player;
        mail.subject = text(me.state.guid, ":", e.title);
        mail.itemTextId = ids.nextMailId();
        env.worldDatabase.saveItemText(mail.itemTextId, text(packedTime(e.date)));
        mail.checked = copied | aboutCalendar;
        postOffice.postMail(mail, 0);
    }

    CalendarEventInfo shown(const ref CalendarEventRecord e)
    {
        return CalendarEventInfo(e.id, ids.playerGuid(e.creator), e.guild, e.title, e.description, e.type,
            e.dungeon, packedTime(e.date), e.lockDate ? packedTime(e.lockDate) : 0, e.flags);
    }

    CalendarInviteInfo shown(const ref CalendarEventRecord e, const ref CalendarInviteRecord i)
    {
        enum long never = 946_684_800; // 2000-01-01: an invitation not answered yet
        return CalendarInviteInfo(ulong(e.id) << 32 | i.invitee, e.id, ids.playerGuid(i.invitee),
            ids.playerGuid(i.sender), i.level, cast(CalendarStatus) i.status, cast(CalendarRank) i.rank,
            e.guild && e.guild == i.guild, packedTime(i.responseDate ? i.responseDate : never), i.note);
    }

    /// Whom the invitation `id` invites: its number is its event's and the character's.
    static uint inviteeOf(ulong id)
    {
        return cast(uint) id;
    }
}

/// The Unix time of a packed one (`packedTime`), local; 0 if it names no day.
long unixTimeOf(uint packed) @safe
{
    import std.datetime.date : DateTime, DateTimeException;
    import std.datetime.systime : SysTime;

    try
        return SysTime(DateTime(2000 + (packed >> 24 & 0x1F), 1 + (packed >> 20 & 0xF), 1 + (packed >> 14 & 0x3F),
            packed >> 6 & 0x1F, packed & 0x3F)).toUnixTime;
    catch (DateTimeException)
        return 0;
}

unittest
{
    import dmangos.world.character.achievements : packedTime;

    const at = 1_800_000_000 / 60 * 60;
    assert(unixTimeOf(packedTime(at)) == at);
    assert(unixTimeOf(uint.max) == 0);
}
