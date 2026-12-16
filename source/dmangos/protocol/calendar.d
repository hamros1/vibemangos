/**
 * 3.3.5a's calendar packets: the events players make, their invitations and their answers (layouts: TrinityCore 3.3.5's
 * `CalendarPackets.cpp`; the calendar itself, with its holidays and lockouts, the client's
 * `PH_SMSG_CALENDAR_SEND_CALENDAR`, baaronz/decomp Calendar.cpp). Dates go as packed times (`secsToTimeBitFields`).
 */
module dmangos.protocol.calendar;

import dmangos.bytes : ByteWriter;
import dmangos.protocol.instance : RaidLockout;
import dmangos.protocol.packet : Packet;
import dmangos.serialization : CString, LengthPrefix, PackedGuid;
import dmangos.world.session.opcodes : Opcode;

/// How an invitation stands.
enum CalendarStatus : ubyte
{
    invited,
    accepted,
    declined,
    confirmed,
    out_,
    standby,
    signedUp,
    notSignedUp,
    tentative,
    removed,
}

/// What an invited player may do with the event.
enum CalendarRank : ubyte
{
    player,
    moderator,
    owner,
}

/// An event's flags.
enum CalendarFlag : uint
{
    allAllowed = 0x001,
    invitesLocked = 0x010,
    withoutInvites = 0x040, /// a guild's announcement
    guildEvent = 0x400,
}

/// Why a calendar command failed (`SMSG_CALENDAR_COMMAND_RESULT`).
enum CalendarError : uint
{
    none = 0,
    guildEventsExceeded = 1,
    eventsExceeded = 2,
    permissions = 5,
    eventInvalid = 6,
    notInvited = 7,
    internal = 8,
    notInGuild = 9,
    alreadyInvited = 10,     /// (names the player)
    playerNotFound = 11,
    notAllied = 12,
    ignoringYou = 13,        /// (names the player)
    invitesExceeded = 14,
    needsTitle = 19,
    eventPassed = 20,
    eventLocked = 21,
    deleteCreatorFailed = 22,
    noInvite = 29,
    noGuildInvites = 38,
}

/// An event as the packets tell it.
struct CalendarEventInfo
{
    ulong id;
    ulong creator;     /// a guid
    uint guild;        /// its guild (a guild's event or announcement), or 0
    string title, description;
    ubyte type;        /// 0 a raid, 1 a dungeon, 2 PvP, 3 a meeting, 4 other
    int dungeon = -1;  /// `LFGDungeons.dbc`'s, -1 for none
    uint date, lockDate; /// packed
    uint flags;        /// `CalendarFlag`
}

/// An invitation as the packets tell it.
struct CalendarInviteInfo
{
    ulong id, event;
    ulong invitee, sender; /// guids
    ubyte level;
    CalendarStatus status;
    CalendarRank rank;
    bool guildMember;      /// of the event's guild
    uint responseDate;     /// packed
    string note;
}

/// The most invitations an event takes.
enum uint calendarMostInvites = 100;

// ---------------------------------------------------------------------------------------------------
// From the client
// ---------------------------------------------------------------------------------------------------

/// `CMSG_CALENDAR_GET_EVENT`
struct ClientCalendarGetEvent
{
    ulong event;
}

/// `CMSG_CALENDAR_GUILD_FILTER`: the guild's members of these levels and ranks asked for, to invite them.
struct ClientCalendarGuildFilter
{
    uint minLevel, maxLevel, lowestRank;
}

/// `CMSG_CALENDAR_COMPLAIN`: whose invitation is spam, and which.
struct ClientCalendarComplain
{
    ulong player, event, invite;
}

/// `CMSG_CALENDAR_ARENA_TEAM`
struct ClientCalendarArenaTeam
{
    uint team;
}

/// An invitation made with its event.
struct CalendarFirstInvite
{
    @PackedGuid ulong guid;
    ubyte status, rank;
}

/// `CMSG_CALENDAR_ADD_EVENT`
struct ClientCalendarAddEvent
{
    @CString string title;
    @CString string description;
    ubyte type, repeats;
    uint mostInvites;
    int dungeon;
    uint date, lockDate, flags;
    @LengthPrefix!uint CalendarFirstInvite[] invites;
}

/// `CMSG_CALENDAR_UPDATE_EVENT`
struct ClientCalendarUpdateEvent
{
    ulong event, invite;
    @CString string title;
    @CString string description;
    ubyte type, repeats;
    uint mostInvites;
    int dungeon;
    uint date, lockDate, flags;
}

/// `CMSG_CALENDAR_REMOVE_EVENT`
struct ClientCalendarRemoveEvent
{
    ulong event, invite;
    uint flags;
}

/// `CMSG_CALENDAR_COPY_EVENT`
struct ClientCalendarCopyEvent
{
    ulong event, invite;
    uint date;
}

/// `CMSG_CALENDAR_EVENT_INVITE`: `creating`: the event is not made yet.
struct ClientCalendarInvite
{
    ulong event, invite;
    @CString string name;
    ubyte creating, guildEvent;
}

/// `CMSG_CALENDAR_EVENT_RSVP`
struct ClientCalendarAnswer
{
    ulong event, invite;
    uint status;
}

/// `CMSG_CALENDAR_EVENT_SIGNUP`
struct ClientCalendarSignUp
{
    ulong event;
    ubyte tentative;
}

/// `CMSG_CALENDAR_EVENT_REMOVE_INVITE`
struct ClientCalendarRemoveInvite
{
    @PackedGuid ulong guid;
    ulong invite, ownInvite, event;
}

/// `CMSG_CALENDAR_EVENT_STATUS` and `CMSG_CALENDAR_EVENT_MODERATOR_STATUS`
struct ClientCalendarSetStatus
{
    @PackedGuid ulong guid;
    ulong event, invite, ownInvite;
    uint status;
}

// ---------------------------------------------------------------------------------------------------
// To the client
// ---------------------------------------------------------------------------------------------------

/// The calendar's raids' base date: the raid resets are told from it (TrinityCore 3.3.5's constant, the cores' estimate).
enum uint calendarRaidOrigin = 1_135_753_200; // 2005-12-28 07:00

/// A raid's resets on the calendar: every `periodSeconds`, the first `offsetSeconds` past `calendarRaidOrigin`.
struct CalendarRaidReset
{
    uint map;
    uint periodSeconds;
    uint offsetSeconds;
}

/**
 * `SMSG_CALENDAR_SEND_CALENDAR`: the player's invitations and events; the server's Unix time and its packed date, the
 * player's lockouts (map, difficulty, seconds left, instance id), the raids' base date and their resets (map, period,
 * offset), and no holidays: the client keeps Holidays.dbc's then (it clears its holidays only for a list).
 */
Packet calendar(uint serverNow, uint packedDate, const RaidLockout[] lockouts = null,
    const CalendarRaidReset[] resets = null, const CalendarInviteInfo[] invites = null,
    const CalendarEventInfo[] events = null)
{
    ByteWriter w;
    w.put(cast(uint) invites.length);
    foreach (ref i; invites)
    {
        w.put(i.event);
        w.put(i.id);
        w.put(ubyte(i.status));
        w.put(ubyte(i.rank));
        w.put(ubyte(i.guildMember));
        w.putPackedGuid(i.sender);
    }
    w.put(cast(uint) events.length);
    foreach (ref e; events)
    {
        w.put(e.id);
        w.putCString(e.title);
        w.put(uint(e.type));
        w.put(e.date);
        w.put(e.flags);
        w.put(e.dungeon);
        w.putPackedGuid(e.creator);
    }
    w.put(serverNow);
    w.put(packedDate);
    w.put(cast(uint) lockouts.length);
    foreach (l; lockouts)
    {
        w.put(l.map);
        w.put(uint(l.difficulty));
        w.put(l.secondsLeft);
        w.put(ulong(l.instance));
    }
    w.put(calendarRaidOrigin);
    w.put(cast(uint) resets.length);
    foreach (r; resets)
    {
        w.put(r.map);
        w.put(r.periodSeconds);
        w.put(r.offsetSeconds);
    }
    w.put(0u); // holidays
    return Packet(Opcode.SMSG_CALENDAR_SEND_CALENDAR, w.data);
}

/// Why an event is sent whole.
enum CalendarSent : ubyte
{
    asked,
    made,
    copied,
}

/// `SMSG_CALENDAR_SEND_EVENT`: one event with everyone invited.
Packet calendarEvent(CalendarSent why, const CalendarEventInfo e, const CalendarInviteInfo[] invites)
{
    ByteWriter w;
    w.put(ubyte(why));
    w.putPackedGuid(e.creator);
    w.put(e.id);
    w.putCString(e.title);
    w.putCString(e.description);
    w.put(e.type);
    w.put(ubyte(0)); // it repeats: never
    w.put(calendarMostInvites);
    w.put(e.dungeon);
    w.put(e.flags);
    w.put(e.date);
    w.put(e.lockDate);
    w.put(e.guild);
    w.put(cast(uint) invites.length);
    foreach (ref i; invites)
    {
        w.putPackedGuid(i.invitee);
        w.put(i.level);
        w.put(ubyte(i.status));
        w.put(ubyte(i.rank));
        w.put(ubyte(i.guildMember));
        w.put(i.id);
        w.put(i.responseDate);
        w.putCString(i.note);
    }
    return Packet(Opcode.SMSG_CALENDAR_SEND_EVENT, w.data);
}

/// `SMSG_CALENDAR_EVENT_INVITE`: someone invited (`event` 0: to the event being made).
Packet calendarInvited(const CalendarInviteInfo i, bool pending)
{
    ByteWriter w;
    w.putPackedGuid(i.invitee);
    w.put(i.event);
    w.put(i.event ? i.id : 0UL);
    w.put(i.level);
    w.put(ubyte(i.status));
    w.put(ubyte(i.guildMember));
    if (i.guildMember)
        w.put(i.responseDate);
    w.put(ubyte(pending));
    return Packet(Opcode.SMSG_CALENDAR_EVENT_INVITE, w.data);
}

/// `SMSG_CALENDAR_EVENT_INVITE_ALERT`: an invitation came.
Packet calendarInviteAlert(const CalendarEventInfo e, const CalendarInviteInfo i)
{
    ByteWriter w;
    w.put(e.id);
    w.putCString(e.title);
    w.put(e.date);
    w.put(e.flags);
    w.put(uint(e.type));
    w.put(e.dungeon);
    w.put(i.id);
    w.put(ubyte(i.status));
    w.put(ubyte(i.rank));
    w.putPackedGuid(e.creator);
    w.putPackedGuid(i.sender);
    return Packet(Opcode.SMSG_CALENDAR_EVENT_INVITE_ALERT, w.data);
}

/// `SMSG_CALENDAR_EVENT_STATUS`: someone answered, or was given a status.
Packet calendarAnswered(const CalendarEventInfo e, const CalendarInviteInfo i, bool own)
{
    ByteWriter w;
    w.putPackedGuid(i.invitee);
    w.put(e.id);
    w.put(e.date);
    w.put(e.flags);
    w.put(ubyte(i.status));
    w.put(ubyte(own));
    w.put(i.responseDate);
    return Packet(Opcode.SMSG_CALENDAR_EVENT_STATUS, w.data);
}

/// `SMSG_CALENDAR_EVENT_INVITE_REMOVED`
Packet calendarInviteRemoved(const CalendarEventInfo e, ulong invitee)
{
    ByteWriter w;
    w.putPackedGuid(invitee);
    w.put(e.id);
    w.put(e.flags);
    w.put(ubyte(1));
    return Packet(Opcode.SMSG_CALENDAR_EVENT_INVITE_REMOVED, w.data);
}

/// `SMSG_CALENDAR_EVENT_INVITE_REMOVED_ALERT`: to the one whose invitation went.
Packet calendarInviteRemovedAlert(const CalendarEventInfo e)
{
    ByteWriter w;
    w.put(e.id);
    w.put(e.date);
    w.put(e.flags);
    w.put(ubyte(CalendarStatus.removed));
    return Packet(Opcode.SMSG_CALENDAR_EVENT_INVITE_REMOVED_ALERT, w.data);
}

/// `SMSG_CALENDAR_EVENT_MODERATOR_STATUS_ALERT`: someone's `rank` changed.
Packet calendarRankChanged(const CalendarEventInfo e, ulong invitee, CalendarRank rank)
{
    ByteWriter w;
    w.putPackedGuid(invitee);
    w.put(e.id);
    w.put(ubyte(rank));
    w.put(ubyte(1));
    return Packet(Opcode.SMSG_CALENDAR_EVENT_MODERATOR_STATUS_ALERT, w.data);
}

/// `SMSG_CALENDAR_EVENT_UPDATED_ALERT`: the event changed; `before` was its date.
Packet calendarUpdated(const CalendarEventInfo e, uint before, bool own)
{
    ByteWriter w;
    w.put(ubyte(own));
    w.put(e.id);
    w.put(before);
    w.put(e.flags);
    w.put(e.date);
    w.put(e.type);
    w.put(e.dungeon);
    w.putCString(e.title);
    w.putCString(e.description);
    w.put(ubyte(0)); // it repeats: never
    w.put(calendarMostInvites);
    w.put(e.lockDate);
    return Packet(Opcode.SMSG_CALENDAR_EVENT_UPDATED_ALERT, w.data);
}

/// `SMSG_CALENDAR_EVENT_REMOVED_ALERT`
Packet calendarEventRemoved(const CalendarEventInfo e, bool own)
{
    ByteWriter w;
    w.put(ubyte(own));
    w.put(e.id);
    w.put(e.date);
    return Packet(Opcode.SMSG_CALENDAR_EVENT_REMOVED_ALERT, w.data);
}

/// `SMSG_CALENDAR_CLEAR_PENDING_ACTION`
Packet calendarActionDone()
{
    return Packet(Opcode.SMSG_CALENDAR_CLEAR_PENDING_ACTION, null);
}

/// `SMSG_CALENDAR_SEND_NUM_PENDING`: how many invitations wait for an answer.
Packet calendarPending(uint count)
{
    ByteWriter w;
    w.put(count);
    return Packet(Opcode.SMSG_CALENDAR_SEND_NUM_PENDING, w.data);
}

/**
 * `SMSG_CALENDAR_COMMAND_RESULT`: the command, the event's and a player's names, and the result (baaronz/decomp
 * `Packet_SMSG_CALENDAR_COMMAND_RESULT`).
 */
Packet calendarResult(CalendarError error, string player = null)
{
    ByteWriter w;
    w.put(1u);
    w.putCString("");
    w.putCString(player);
    w.put(uint(error));
    return Packet(Opcode.SMSG_CALENDAR_COMMAND_RESULT, w.data);
}

/// Someone the calendar may invite.
struct CalendarCandidate
{
    ulong guid;
    ubyte level;
}

/// `SMSG_CALENDAR_FILTER_GUILD` and `SMSG_CALENDAR_ARENA_TEAM`: those asked for.
Packet calendarCandidates(const CalendarCandidate[] found, bool arenaTeam)
{
    ByteWriter w;
    w.put(cast(uint) found.length);
    foreach (ref c; found)
    {
        w.putPackedGuid(c.guid);
        w.put(c.level);
    }
    return Packet(arenaTeam ? Opcode.SMSG_CALENDAR_ARENA_TEAM : Opcode.SMSG_CALENDAR_FILTER_GUILD, w.data);
}

unittest
{
    import dmangos.bytes : ByteReader;

    auto p = calendar(1000, 7, [RaidLockout(533, 42, 3600, 1)], [CalendarRaidReset(533, 604_800, 3600)]);
    auto r = ByteReader(p.body_);
    assert(r.read!uint == 0 && r.read!uint == 0 && r.read!uint == 1000 && r.read!uint == 7);
    assert(r.read!uint == 1 && r.read!uint == 533 && r.read!uint == 1 && r.read!uint == 3600 && r.read!ulong == 42);
    assert(r.read!uint == calendarRaidOrigin && r.read!uint == 1);
    assert(r.read!uint == 533 && r.read!uint == 604_800 && r.read!uint == 3600 && r.read!uint == 0 && r.empty);
}
