/**
 * 3.3.5a's calendar (`dmangos.world.social.calendarhandlers`) from its packets: an event made and someone invited who
 * answers, is made a moderator and is told when it is called off; a guild's event signed up for; and what may not be
 * done.
 */
module dmangos.world.tests.wrathcalendar;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import dmangos.bytes : ByteReader, ByteWriter;
import dmangos.protocol.calendar : CalendarError, CalendarFlag, CalendarRank, CalendarStatus;
import dmangos.world.character.achievements : packedTime;
import dmangos.world.character.calendarstore : CalendarEventRecord;
import dmangos.world.data.database.memory : MemoryWorldDatabase;
import dmangos.world.core.context : WorldContext;
import dmangos.world.objects.movement : Position;
import dmangos.world.session.opcodes : Opcode;
import dmangos.world.tests.testclient;
import dmangos.world.tests.testdata;

private ubyte[] packed(Args...)(Args args)
{
    ByteWriter w;
    foreach (a; args)
        static if (is(typeof(a) : string))
            w.putCString(a);
        else
            w.put(a);
    return w.data.dup;
}

private ubyte[] newEvent(string title, uint date, uint flags)
{
    return packed(title, "Bring potions", ubyte(0), ubyte(0), 100u, -1, date, 0u, flags, 0u);
}

/// The result codes and the opcodes of what `c` was sent since it was last read.
private struct Heard
{
    Opcode[] opcodes;
    uint[] errors;

    bool has(Opcode o) const
    {
        import std.algorithm.searching : canFind;

        return opcodes.canFind(o);
    }
}

private Heard heard(ref TestClient c)
{
    Heard h;
    foreach (p; c.read())
    {
        h.opcodes ~= cast(Opcode) p.opcode;
        if (p.opcode == Opcode.SMSG_CALENDAR_COMMAND_RESULT)
            h.errors ~= ByteReader(p.body_[$ - 4 .. $]).read!uint;
    }
    return h;
}

private ulong inviteId(uint event, uint player) { return ulong(event) << 32 | player; }

unittest
{
    auto db = newDatabase();
    auto context = newCreationContext(db);
    const at = Position(-8949.95f, -132.49f, 83.53f);
    auto maker = loggedIn(context, db, 7, "Anduin", at);
    auto friend = loggedIn(context, db, 8, "Jaina", at);
    auto stranger = loggedIn(context, db, 9, "Varian", at);
    auto foe = loggedIn(context, db, 10, "Thrall", at, race: 2);
    const tomorrow = packedTime(context.unixTime + 86_400), past = packedTime(context.unixTime - 86_400);
    heard(maker), heard(friend), heard(stranger);

    // one in the past, or a guild's with no guild: refused
    maker.write(Opcode.CMSG_CALENDAR_ADD_EVENT, newEvent("Late", past, 0));
    maker.write(Opcode.CMSG_CALENDAR_ADD_EVENT, newEvent("Guild", tomorrow, CalendarFlag.guildEvent));
    maker.write(Opcode.CMSG_CALENDAR_ADD_EVENT, newEvent("", tomorrow, 0));
    assert(heard(maker).errors == [uint(CalendarError.eventPassed), CalendarError.notInGuild, CalendarError.needsTitle]);

    maker.write(Opcode.CMSG_CALENDAR_ADD_EVENT, newEvent("Molten Core", tomorrow, 0));
    assert(heard(maker).has(Opcode.SMSG_CALENDAR_SEND_EVENT) && db.calendarRows.length == 1);
    const id = db.calendarRows.keys[0];
    assert(db.calendarRows[id].inviteOf(7).rank == CalendarRank.owner);
    // another at once: too soon
    maker.write(Opcode.CMSG_CALENDAR_ADD_EVENT, newEvent("Again", tomorrow, 0));
    assert(heard(maker).errors == [uint(CalendarError.internal)]);

    void invite(ref TestClient c, string name)
    {
        c.write(Opcode.CMSG_CALENDAR_EVENT_INVITE, packed(ulong(id), 0UL, name, ubyte(0), ubyte(0)));
    }

    invite(stranger, "Jaina");
    assert(heard(stranger).errors == [uint(CalendarError.eventInvalid)], "not the stranger's event to see");
    invite(maker, "Nobody");
    invite(maker, "Thrall");
    invite(maker, "jaina");
    invite(maker, "Jaina");
    assert(heard(maker).errors == [uint(CalendarError.playerNotFound), CalendarError.notAllied,
        CalendarError.alreadyInvited]);
    assert(heard(friend).has(Opcode.SMSG_CALENDAR_EVENT_INVITE_ALERT));

    friend.write(Opcode.CMSG_CALENDAR_GET_NUM_PENDING, null);
    foreach (p; friend.read())
        if (p.opcode == Opcode.SMSG_CALENDAR_SEND_NUM_PENDING)
            assert(ByteReader(p.body_).read!uint == 1, "one invitation waits");
    friend.write(Opcode.CMSG_CALENDAR_REMOVE_EVENT, packed(ulong(id), 0UL, 0u));
    assert(heard(friend).errors == [uint(CalendarError.permissions)]);
    friend.write(Opcode.CMSG_CALENDAR_EVENT_RSVP, packed(ulong(id), inviteId(id, 8), uint(CalendarStatus.accepted)));
    assert(heard(friend).has(Opcode.SMSG_CALENDAR_CLEAR_PENDING_ACTION));
    assert(heard(maker).has(Opcode.SMSG_CALENDAR_EVENT_STATUS));
    assert(db.calendarRows[id].inviteOf(8).status == CalendarStatus.accepted);

    ByteWriter w;
    w.putPackedGuid(friend.session.state.guid);
    const who = w.data.dup;
    maker.write(Opcode.CMSG_CALENDAR_EVENT_MODERATOR_STATUS,
        who ~ packed(ulong(id), inviteId(id, 8), inviteId(id, 7), uint(CalendarRank.moderator)));
    assert(db.calendarRows[id].inviteOf(8).rank == CalendarRank.moderator);
    // a moderator changes the event, and takes no one's own away from its creator
    friend.write(Opcode.CMSG_CALENDAR_UPDATE_EVENT, packed(ulong(id), inviteId(id, 8), "Onyxia", "", ubyte(0),
        ubyte(0), 100u, -1, tomorrow, 0u, 0u));
    assert(db.calendarRows[id].title == "Onyxia" && db.calendarRows[id].invites.length == 2);
    assert(heard(maker).has(Opcode.SMSG_CALENDAR_EVENT_UPDATED_ALERT));
    ByteWriter creator;
    creator.putPackedGuid(maker.session.state.guid);
    friend.write(Opcode.CMSG_CALENDAR_EVENT_REMOVE_INVITE,
        creator.data.dup ~ packed(inviteId(id, 7), inviteId(id, 8), ulong(id)));
    assert(heard(friend).errors == [uint(CalendarError.deleteCreatorFailed)]);

    // called off: the invited hear it and get a letter
    maker.write(Opcode.CMSG_CALENDAR_REMOVE_EVENT, packed(ulong(id), 0UL, 0u));
    assert(heard(friend).has(Opcode.SMSG_CALENDAR_EVENT_REMOVED_ALERT) && db.calendarRows.length == 0);
    const letters = db.loadMail(8);
    assert(letters.length == 1 && letters[0].messageType == 5 && db.loadMail(7).length == 0);
}

/// A guild's event: its members hear of it and sign up; no one else sees it.
unittest
{
    import dmangos.auth.accounts : AccountLevel;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    const at = Position(-8949.95f, -132.49f, 83.53f);
    auto maker = loggedIn(context, db, 7, "Anduin", at, AccountLevel.administrator);
    auto member = loggedIn(context, db, 8, "Jaina", at);
    auto stranger = loggedIn(context, db, 9, "Varian", at);
    maker.write(Opcode.CMSG_GUILD_CREATE, packed("Knights"));
    maker.write(Opcode.CMSG_GUILD_INVITE, packed("Jaina"));
    member.write(Opcode.CMSG_GUILD_ACCEPT, null);
    assert(context.guilds.of(8) !is null);
    heard(maker), heard(member), heard(stranger);

    maker.write(Opcode.CMSG_CALENDAR_ADD_EVENT,
        newEvent("Naxxramas", packedTime(context.unixTime + 86_400), CalendarFlag.guildEvent));
    assert(db.calendarRows.length == 1);
    const id = db.calendarRows.keys[0];
    assert(db.calendarRows[id].guild == context.guilds.of(7).id);
    assert(heard(member).has(Opcode.SMSG_CALENDAR_EVENT_INVITE_ALERT));
    assert(!heard(stranger).has(Opcode.SMSG_CALENDAR_EVENT_INVITE_ALERT));

    stranger.write(Opcode.CMSG_CALENDAR_EVENT_SIGNUP, packed(ulong(id), ubyte(0)));
    assert(heard(stranger).errors == [uint(CalendarError.eventInvalid)]);
    maker.write(Opcode.CMSG_CALENDAR_EVENT_INVITE, packed(ulong(id), 0UL, "Jaina", ubyte(0), ubyte(1)));
    assert(heard(maker).errors == [uint(CalendarError.noGuildInvites)]);
    member.write(Opcode.CMSG_CALENDAR_EVENT_SIGNUP, packed(ulong(id), ubyte(0)));
    assert(db.calendarRows[id].inviteOf(8).status == CalendarStatus.signedUp);
    assert(heard(maker).has(Opcode.SMSG_CALENDAR_EVENT_INVITE));

    db.purgeCalendar(context.unixTime + 2 * 86_400);
    assert(db.calendarRows.length == 0, "long past: gone");
}
