/**
 * 3.3.5a's calendar in the characters database: the events players made and who is invited to them (tables
 * `dmangos_calendar_event` and `dmangos_calendar_invite`, made at start). An invitation is known by its event and whom
 * it invites. Statements only: what may be done is `dmangos.world.social.calendarhandlers`'.
 */
module dmangos.world.character.calendarstore;

import dmangos.mysql : MySqlConnection, Row;

/// An event of the calendar.
struct CalendarEventRecord
{
    uint id;
    uint creator;          /// low guid
    uint guild;            /// the guild whose event or announcement it is, or 0
    string title, description;
    ubyte type;
    int dungeon = -1;
    uint flags;            /// `CalendarFlag`
    long date, lockDate;   /// Unix time
    CalendarInviteRecord[] invites;

    /// A copy of its own (its invitations not shared).
    CalendarEventRecord copy() const
    {
        CalendarEventRecord c;
        foreach (i, ref field; this.tupleof)
            static if (is(typeof(c.tupleof[i]) == CalendarInviteRecord[]))
                c.tupleof[i] = field.dup;
            else
                c.tupleof[i] = field;
        return c;
    }

    /// The invitation of `player`; null if it has none.
    inout(CalendarInviteRecord)* inviteOf(uint player) inout
    {
        foreach (ref i; invites)
            if (i.invitee == player)
                return &i;
        return null;
    }
}

/// An invitation to one.
struct CalendarInviteRecord
{
    uint invitee, sender;  /// low guids
    ubyte status, rank;    /// `CalendarStatus`, `CalendarRank`
    long responseDate;     /// Unix time, 0 never
    string note;
    // Of the invited character, read with it:
    ubyte level;
    uint guild;
}

/// See the module documentation.
final class CalendarStatements
{
    private MySqlConnection characters;

    ///
    this(MySqlConnection characters)
    {
        this.characters = characters;
    }

    /// The tables made, if they are not there.
    void prepare()
    {
        characters.execute!("CREATE TABLE IF NOT EXISTS dmangos_calendar_event ("
            ~ "id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY, creator INT UNSIGNED NOT NULL, "
            ~ "guild INT UNSIGNED NOT NULL, title VARCHAR(255) NOT NULL, description VARCHAR(1023) NOT NULL, "
            ~ "type TINYINT UNSIGNED NOT NULL, dungeon INT NOT NULL, flags INT UNSIGNED NOT NULL, "
            ~ "date BIGINT NOT NULL, lock_date BIGINT NOT NULL, KEY (creator), KEY (guild), KEY (date)) "
            ~ "ENGINE=InnoDB DEFAULT CHARSET=utf8mb3")();
        characters.execute!("CREATE TABLE IF NOT EXISTS dmangos_calendar_invite ("
            ~ "event INT UNSIGNED NOT NULL, invitee INT UNSIGNED NOT NULL, sender INT UNSIGNED NOT NULL, "
            ~ "status TINYINT UNSIGNED NOT NULL, moderation TINYINT UNSIGNED NOT NULL, response_date BIGINT NOT NULL, "
            ~ "note VARCHAR(255) NOT NULL, PRIMARY KEY (event, invitee), KEY (invitee)) "
            ~ "ENGINE=InnoDB DEFAULT CHARSET=utf8mb3")();
    }

    private enum eventColumns = "SELECT e.id, e.creator, e.guild, e.title, e.description, e.type, e.dungeon, e.flags, "
        ~ "e.date, e.lock_date FROM dmangos_calendar_event e ";
    private enum inviteColumns = "SELECT i.invitee, i.sender, i.status, i.moderation, i.response_date, i.note, "
        ~ "c.level, IFNULL(g.guildid, 0) FROM dmangos_calendar_invite i JOIN characters c ON c.guid = i.invitee "
        ~ "LEFT JOIN guild_member g ON g.guid = i.invitee ";

    private static CalendarEventRecord eventFrom(const ref Row row)
    {
        CalendarEventRecord e;
        e.id = row.get!uint(0);
        e.creator = row.get!uint(1);
        e.guild = row.get!uint(2);
        e.title = row.get!string(3);
        e.description = row.get!string(4);
        e.type = row.get!ubyte(5);
        e.dungeon = row.get!int(6);
        e.flags = row.get!uint(7);
        e.date = row.get!long(8);
        e.lockDate = row.get!long(9);
        return e;
    }

    private static CalendarInviteRecord inviteFrom(const ref Row row)
    {
        return CalendarInviteRecord(row.get!uint(0), row.get!uint(1), row.get!ubyte(2), row.get!ubyte(3),
            row.get!long(4), row.get!string(5), row.get!ubyte(6), row.get!uint(7));
    }

    /// See `WorldDatabase.calendarEvents`.
    CalendarEventRecord[] events(uint player, uint guild)
    {
        CalendarEventRecord[] found;
        foreach (row; characters.query!(eventColumns ~ "WHERE e.creator = ? OR (e.guild <> 0 AND e.guild = ?) "
                ~ "OR e.id IN (SELECT event FROM dmangos_calendar_invite WHERE invitee = ?) ORDER BY e.id")(player,
                guild, player))
            found ~= eventFrom(row);
        foreach (ref e; found)
            foreach (row; characters.query!(inviteColumns ~ "WHERE i.event = ? AND i.invitee = ?")(e.id, player))
                e.invites ~= inviteFrom(row);
        return found;
    }

    /// See `WorldDatabase.calendarEvent`.
    CalendarEventRecord event(uint id)
    {
        foreach (row; characters.query!(eventColumns ~ "WHERE e.id = ?")(id))
        {
            auto e = eventFrom(row);
            foreach (invite; characters.query!(inviteColumns ~ "WHERE i.event = ? ORDER BY i.invitee")(id))
                e.invites ~= inviteFrom(invite);
            return e;
        }
        return CalendarEventRecord.init;
    }

    /// See `WorldDatabase.addCalendarEvent`.
    uint add(const ref CalendarEventRecord e)
    {
        uint id;
        characters.transaction({
            characters.execute!("INSERT INTO dmangos_calendar_event (creator, guild, title, description, type, dungeon, "
                ~ "flags, date, lock_date) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)")(e.creator, e.guild, e.title,
                e.description, uint(e.type), e.dungeon, e.flags, e.date, e.lockDate);
            id = characters.query!"SELECT LAST_INSERT_ID()"()[0].get!uint(0);
            foreach (ref i; e.invites)
                saveInvite(id, i);
        });
        return id;
    }

    /// See `WorldDatabase.saveCalendarEvent`.
    void save(const ref CalendarEventRecord e)
    {
        characters.execute!("UPDATE dmangos_calendar_event SET title = ?, description = ?, type = ?, dungeon = ?, "
            ~ "flags = ?, date = ?, lock_date = ? WHERE id = ?")(e.title, e.description, uint(e.type), e.dungeon,
            e.flags, e.date, e.lockDate, e.id);
    }

    /// See `WorldDatabase.deleteCalendarEvent`.
    void remove(uint id)
    {
        characters.transaction({
            characters.execute!"DELETE FROM dmangos_calendar_event WHERE id = ?"(id);
            characters.execute!"DELETE FROM dmangos_calendar_invite WHERE event = ?"(id);
        });
    }

    /// See `WorldDatabase.saveCalendarInvite`.
    void saveInvite(uint event, const ref CalendarInviteRecord i)
    {
        characters.execute!("REPLACE INTO dmangos_calendar_invite (event, invitee, sender, status, moderation, "
            ~ "response_date, note) VALUES (?, ?, ?, ?, ?, ?, ?)")(event, i.invitee, i.sender, uint(i.status),
            uint(i.rank), i.responseDate, i.note);
    }

    /// See `WorldDatabase.deleteCalendarInvite`.
    void removeInvite(uint event, uint invitee)
    {
        characters.execute!"DELETE FROM dmangos_calendar_invite WHERE event = ? AND invitee = ?"(event, invitee);
    }

    /// See `WorldDatabase.purgeCalendar`.
    void purge(long before)
    {
        characters.transaction({
            characters.execute!"DELETE FROM dmangos_calendar_event WHERE date < ?"(before);
            characters.execute!("DELETE FROM dmangos_calendar_event WHERE guild <> 0 "
                ~ "AND guild NOT IN (SELECT guildid FROM guild)")();
            characters.execute!("DELETE FROM dmangos_calendar_event "
                ~ "WHERE creator NOT IN (SELECT guid FROM characters)")();
            characters.execute!("DELETE FROM dmangos_calendar_invite "
                ~ "WHERE event NOT IN (SELECT id FROM dmangos_calendar_event) "
                ~ "OR invitee NOT IN (SELECT guid FROM characters)")();
            // who signed up for a guild's event and left the guild
            characters.execute!("DELETE i FROM dmangos_calendar_invite i "
                ~ "JOIN dmangos_calendar_event e ON e.id = i.event AND e.guild <> 0 AND e.creator <> i.invitee "
                ~ "LEFT JOIN guild_member g ON g.guid = i.invitee AND g.guildid = e.guild "
                ~ "WHERE i.sender = i.invitee AND g.guid IS NULL")();
        });
    }
}
