/**
 * The world packets of the 1.12 client for entering the world (docs/PROTOCOL.md). Moved as they were from
 * `dmangos.world.session.packets`, which imports them publicly while the game modules still name them there.
 */
module dmangos.protocol.login;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : Packet, ServerPacket;
import dmangos.serialization;
import dmangos.world.session.crypt : HeaderCrypt, serverHeaderLength;
import dmangos.world.session.opcodes;
import dmangos.clientversion : isWotlk;
import dmangos.protocol.achievement : allAchievementData;
import dmangos.protocol.instance : RaidLockout;
import dmangos.world.session.packets; // the other groups' types, while they move

// ---------------------------------------------------------------------------
// Entering the world
// ---------------------------------------------------------------------------

/// `SMSG_LOGIN_VERIFY_WORLD`: the client starts loading the map.
struct ServerLoginVerifyWorld
{
    mixin ServerPacket!(Opcode.SMSG_LOGIN_VERIFY_WORLD);
    uint map;
    float x = 0;
    float y = 0;
    float z = 0;
    float orientation = 0;
}

/// Account data types.
enum accountDataTypes = 8;

/// `SMSG_ACCOUNT_DATA_TIMES`: an MD5 per account data type; zero means "none stored".
struct ServerAccountDataTimes
{
    mixin ServerPacket!(Opcode.SMSG_ACCOUNT_DATA_TIMES);
    ubyte[16][accountDataTypes] digests;
}

/**
 * 3.3.5a's `SMSG_ACCOUNT_DATA_TIMES`: the server's time, a byte, the mask of the types it names, then when each was
 * saved. The client takes it only at exactly that length, else it never loads its settings, key bindings among them
 * (`Packet_SMSG_ACCOUNT_DATA_TIMES`, baaronz/decomp). Account-wide types 0, 2, 4 (mask 0x15); a character's 1, 3, 5,
 * 6, 7 (0xEA).
 */
Packet accountDataTimes(uint now, uint mask, const uint[accountDataTypes] times)
{
    import dmangos.bytes : ByteWriter;

    ByteWriter w;
    w.put(now);
    w.put(ubyte(1));
    w.put(mask);
    foreach (type, time; times)
        if (mask & (1u << type))
            w.put(time);
    return Packet(Opcode.SMSG_ACCOUNT_DATA_TIMES, w.data.dup);
}

/// `SMSG_EXPECTED_SPAM_RECORDS`
struct ServerExpectedSpamRecords
{
    mixin ServerPacket!(Opcode.SMSG_EXPECTED_SPAM_RECORDS);
    @LengthPrefix!uint CStringValue[] records;
}

/// A null-terminated string as an array element.
struct CStringValue
{
    @CString string text;
}

/// `SMSG_LOGIN_SETTIMESPEED`
struct ServerLoginSetTimeSpeed
{
    mixin ServerPacket!(Opcode.SMSG_LOGIN_SETTIMESPEED);
    uint gameTime;              /// the game time, packed into the client's date bit fields
    float speed = 0.01666667f;  /// game minutes per real second, as the client expects
    static if (isWotlk)
        uint timeZoneHours; /// 3.3.5a: and the hours of its time zone; without it the client drops the packet as
                            /// malformed and never sets its game time (`Packet_SMSG_LOGIN_SETTIMESPEED`, baaronz/decomp)
}

/// `SMSG_TRIGGER_CINEMATIC`: the race's intro.
struct ServerTriggerCinematic
{
    mixin ServerPacket!(Opcode.SMSG_TRIGGER_CINEMATIC);
    uint sequence;
}


// 2.4.3's own login packets (CMaNGOS-tbc `HandlePlayerLogin`, `SendInitialPacketsBeforeAddToMap`).

/// `MSG_SET_DUNGEON_DIFFICULTY`: the dungeon difficulty (0 normal), and whether its player is in a group.
Packet dungeonDifficulty(uint difficulty, bool inGroup)
{
    ByteWriter w;
    w.put(difficulty);
    w.put(uint(1));
    w.put(uint(inGroup));
    return Packet(Opcode.MSG_SET_DUNGEON_DIFFICULTY, w.data);
}

/// 3.3.5a's `MSG_SET_RAID_DIFFICULTY`: the raid difficulty (0 ten players, 1 twenty-five), and whether its player is
/// in a group (as `dungeonDifficulty`; TrinityCore 3.3.5 `Player::SendRaidDifficulty`).
Packet raidDifficulty(uint difficulty, bool inGroup)
{
    ByteWriter w;
    w.put(difficulty);
    w.put(uint(1));
    w.put(uint(inGroup));
    return Packet(Opcode.MSG_SET_RAID_DIFFICULTY, w.data);
}

/**
 * 3.3.5a: what its interface waits for at login: the achievements and criteria (`SMSG_ALL_ACHIEVEMENT_DATA`; none:
 * each list ending with -1), the raid difficulty (`raidDifficulty`), the client cache's version
 * (`WorldData.clientCacheVersion`) (TrinityCore 3.3.5 `Player::SendInitialPacketsBeforeAddToMap`).
 */
Packet[] wotlkLoginExtras(uint cacheVersion, uint raidDifficulty = 0, bool inGroup = false,
    Packet achievements = Packet.init)
{
    ByteWriter cache;
    cache.put(cacheVersion);
    if (achievements.opcode != Opcode.SMSG_ALL_ACHIEVEMENT_DATA)
        achievements = allAchievementData(0, null, null);
    return [achievements, .raidDifficulty(raidDifficulty, inGroup), Packet(Opcode.SMSG_CLIENTCACHE_VERSION, cache.data)];
}

/**
 * 3.3.5a's `SMSG_CALENDAR_COMMAND_RESULT` refusing a calendar command: "This system is currently disabled" (result 24;
 * the command, the event's and a player's names, and the result: baaronz/decomp `Packet_SMSG_CALENDAR_COMMAND_RESULT`).
 */
Packet calendarDisabled()
{
    ByteWriter w;
    w.put(0u);         // the command
    w.putCString("");  // the event's name
    w.putCString("");  // a player's
    w.put(24u);        // ERR_SYSTEM_DISABLED
    return Packet(Opcode.SMSG_CALENDAR_COMMAND_RESULT, w.data);
}

/// 3.3.5a's `SMSG_CALENDAR_SEND_NUM_PENDING`: no calendar invitations wait (there is no calendar yet).
Packet calendarPendingNone()
{
    ByteWriter w;
    w.put(0u);
    return Packet(Opcode.SMSG_CALENDAR_SEND_NUM_PENDING, w.data);
}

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
 * 3.3.5a's `SMSG_CALENDAR_SEND_CALENDAR`: no invitations or events; the server's Unix time and its packed date, the
 * player's lockouts (map, difficulty, seconds left, instance id), the raids' base date and their resets (map, period,
 * offset), and no holidays: the client keeps Holidays.dbc's then (the client's `PH_SMSG_CALENDAR_SEND_CALENDAR`,
 * baaronz/decomp Calendar.cpp, clears its holidays only for a list).
 */
Packet calendar(uint serverNow, uint packedDate, const RaidLockout[] lockouts = null,
    const CalendarRaidReset[] resets = null)
{
    ByteWriter w;
    w.put(0u); // invitations
    w.put(0u); // events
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

/// 3.3.5a's `SMSG_UI_TIME`: the server's Unix time, which timer world states count from (decomp
/// CGWorldStateInfo.cpp, audit 3.25).
Packet uiTime(uint unixTime)
{
    ByteWriter w;
    w.put(unixTime);
    return Packet(Opcode.SMSG_UI_TIME, w.data);
}

/// 2.4.3's `SMSG_MOTD`: the message of the day, its lines' count, then each (CMaNGOS-tbc `SendMotd`).
Packet motd(const(string)[] lines)
{
    ByteWriter w;
    w.put(cast(uint) lines.length);
    foreach (line; lines)
        w.putCString(line);
    return Packet(Opcode.SMSG_MOTD, w.data);
}

unittest
{
    assert(motd(["Hi", "x"]).body_ == [2, 0, 0, 0, 'H', 'i', 0, 'x', 0]);
}

/// `SMSG_FEATURE_SYSTEM_STATUS` (2.2.0): complaints enabled (and ignoring the complained-of), voice chat off.
Packet featureSystemStatus()
{
    return Packet(Opcode.SMSG_FEATURE_SYSTEM_STATUS, [ubyte(2), ubyte(0)]);
}

/// `SMSG_INSTANCE_DIFFICULTY`: the difficulty of the map the player is on.
Packet instanceDifficulty(uint difficulty)
{
    ByteWriter w;
    w.put(difficulty);
    w.put(uint(0));
    return Packet(Opcode.SMSG_INSTANCE_DIFFICULTY, w.data);
}

/// `SMSG_SEND_UNLEARN_SPELLS`: the spells to unlearn (none).
Packet unlearnSpells()
{
    return Packet(Opcode.SMSG_SEND_UNLEARN_SPELLS, [ubyte(0), 0, 0, 0]);
}

/// `SMSG_REALM_SPLIT` (2.4.3): the answer to `CMSG_REALM_SPLIT`: the client's number back, the realm not split (0),
/// and a date (CMaNGOS-tbc's, OregonCore's).
Packet realmSplit(uint asked)
{
    ByteWriter w;
    w.put(asked);
    w.put(uint(0));
    w.putCString("01/01/01");
    return Packet(Opcode.SMSG_REALM_SPLIT, w.data);
}

/// `SMSG_TIME_SYNC_REQ` (2.4.3): the server asks the client's clock, the `counter`th time (CMaNGOS-tbc, OregonCore and
/// SunstriderCore send it once the player is on its map, then every 10 seconds).
Packet timeSyncRequest(uint counter)
{
    ByteWriter w;
    w.put(counter);
    return Packet(Opcode.SMSG_TIME_SYNC_REQ, w.data);
}

/// `SMSG_TITLE_EARNED` (2.4.3): the title of bit `bitIndex` learned (`earned`) or lost (CMaNGOS-tbc `Player::SetTitle`).
Packet titleEarned(uint bitIndex, bool earned)
{
    ByteWriter w;
    w.put(bitIndex);
    w.put(uint(earned));
    return Packet(Opcode.SMSG_TITLE_EARNED, w.data);
}
