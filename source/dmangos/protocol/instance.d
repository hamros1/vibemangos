/**
 * The 1.12 client's dungeon packets: the saved raid instances (docs/PROTOCOL.md).
 */
module dmangos.protocol.instance;

import dmangos.bytes;
import dmangos.protocol.packet : Packet;
import dmangos.serialization;
import dmangos.world.session.opcodes;
import dmangos.clientversion : isTbc, isWotlk;

static if (isWotlk)
/// `SMSG_UPDATE_INSTANCE_ENCOUNTER_UNIT` (3.3.5a, patch 3.3.0): `boss` takes a boss frame, the lowest `order` on top, or
/// (`engaged` false) leaves it.
Packet bossFrame(ulong boss, bool engaged, ubyte order)
{
    enum uint engage = 0, disengage = 1;
    ByteWriter w;
    w.put(engaged ? engage : disengage);
    w.putPackedGuid(boss);
    w.put(engaged ? order : ubyte(0));
    return Packet(Opcode.SMSG_UPDATE_INSTANCE_ENCOUNTER_UNIT, w.data);
}

/// One lockout in the Raid Info panel: a raid's, or (2.4.3) a heroic copy's.
struct RaidLockout
{
    uint map;
    uint instance;
    uint secondsLeft; /// till its reset
    ubyte difficulty; /// 3.3.5a: its difficulty (a raid's 0 to 3)
    bool extended;    /// 3.3.5a: its ID extended past the next reset (patch 3.2.0); `secondsLeft` counts to the one after
    bool expired;     /// 3.3.5a: its ID expired at the last reset, and may still be extended (patch 3.2.0)
}

/**
 * 3.3.5a's `CMSG_SET_SAVED_INSTANCE_EXTEND`: a saved ID extended or not, from the Raid Info panel: its map, its
 * difficulty, whether to extend it. TrinityCore 3.3.5 reads the difficulty as 32 bits, its older handler as 8: either
 * is taken (little-endian, its low byte comes first; the flag is last).
 */
struct SavedInstanceExtend
{
    uint map;
    @Remainder ubyte[] rest;

    /// Its difficulty (0 if the packet is short).
    ubyte difficulty() const pure nothrow @nogc @safe { return rest.length >= 2 ? rest[0] : 0; }
    /// Whether to extend it (false to take an extension back, or if the packet is short).
    bool extend() const pure nothrow @nogc @safe { return rest.length >= 2 && rest[$ - 1] != 0; }
}

unittest
{
    assert(SavedInstanceExtend(631, [3, 1]).difficulty == 3 && SavedInstanceExtend(631, [3, 1]).extend);
    assert(SavedInstanceExtend(631, [2, 0, 0, 0, 1]).difficulty == 2 && SavedInstanceExtend(631, [2, 0, 0, 0, 1]).extend);
    assert(!SavedInstanceExtend(631, [1, 0, 0, 0, 0]).extend && !SavedInstanceExtend(631, [1]).extend);
}

/**
 * `SMSG_RAID_INSTANCE_INFO`: the copies the player is saved to. Each: its map, the seconds to its reset and its
 * instance id (1.12: CMaNGOS classic `Player::SendRaidInfo`); 2.4.3 adds its place in the list (CMaNGOS-tbc). 3.3.5a:
 * map, difficulty, a 64-bit id, locked, extended, seconds (TrinityCore 3.3.5 `Player::SendRaidInfo`).
 */
Packet raidInstanceInfo(const RaidLockout[] lockouts)
{
    ByteWriter w;
    w.put(cast(uint) lockouts.length);
    foreach (i, l; lockouts)
    {
        static if (isWotlk)
        {
            w.put(l.map);
            w.put(uint(l.difficulty));
            w.put(ulong(l.instance));
            w.put(ubyte(!l.expired)); // locked
            w.put(ubyte(l.extended));
            w.put(l.secondsLeft);
        }
        else
        {
            w.put(l.map);
            w.put(l.secondsLeft);
            w.put(l.instance);
            static if (isTbc)
                w.put(cast(uint) i);
        }
    }
    return Packet(Opcode.SMSG_RAID_INSTANCE_INFO, w.data);
}

unittest
{
    const p = raidInstanceInfo([RaidLockout(409, 7, 3600)]);
    static if (isWotlk)
        enum size = 4 + 4 + 4 + 8 + 1 + 1 + 4;
    else static if (isTbc)
        enum size = 4 + 16;
    else
        enum size = 4 + 12;
    assert(p.body_.length == size);
}

/// `SMSG_RAID_INSTANCE_MESSAGE`: a raid's reset warning (`type`: 4 welcome, 1 hours, 2 minutes, 3 leave) on `map`,
/// `left` seconds before it.
Packet raidInstanceMessage(uint type, uint map, uint left)
{
    ByteWriter w;
    w.put(type);
    w.put(map);
    w.put(left);
    return Packet(Opcode.SMSG_RAID_INSTANCE_MESSAGE, w.data);
}

/// `SMSG_INSTANCE_RESET`: the player's copy of `map` was reset.
Packet instanceReset(uint map)
{
    ByteWriter w;
    w.put(map);
    return Packet(Opcode.SMSG_INSTANCE_RESET, w.data);
}

/**
 * `SMSG_UPDATE_INSTANCE_OWNERSHIP`: whether the player has dungeons it may reset. With a dungeon it left
 * (`lastInstance`), the client offers "Reset all instances" (baaronz/decomp `CGGameUI::CanResetInstance`).
 */
Packet instanceOwnership(bool owns)
{
    ByteWriter w;
    w.put(uint(owns));
    return Packet(Opcode.SMSG_UPDATE_INSTANCE_OWNERSHIP, w.data);
}

/// `SMSG_UPDATE_LAST_INSTANCE`: the dungeon the player just left (the client keeps it if it has no reset time).
Packet lastInstance(uint map)
{
    ByteWriter w;
    w.put(map);
    return Packet(Opcode.SMSG_UPDATE_LAST_INSTANCE, w.data);
}

/// `SMSG_INSTANCE_RESET_FAILED`: the copy of `map` could not be reset (`reason`: 0, players inside).
Packet instanceResetFailed(uint reason, uint map)
{
    ByteWriter w;
    w.put(reason);
    w.put(map);
    return Packet(Opcode.SMSG_INSTANCE_RESET_FAILED, w.data);
}

/// `SMSG_RAID_GROUP_ONLY`: out of the raid's group, sent home in `msLeft` (0: the countdown hidden), with `error`.
Packet raidGroupOnly(uint msLeft, uint error = 0)
{
    ByteWriter w;
    w.put(msLeft);
    w.put(error);
    return Packet(Opcode.SMSG_RAID_GROUP_ONLY, w.data);
}

/**
 * 3.3.5a `SMSG_INSTANCE_LOCK_WARNING_QUERY`: the player will be saved to the copy it came into, whose encounters
 * `done` (a bit each, `DungeonEncounter.dbc`'s) were won by others, in `milliseconds` unless it leaves; `extending` a
 * lock extension's (baaronz/decomp `Player_C.cpp`, its handler: `u32` time, `u32`, `u8`, to
 * `CGGameUI::SetInstanceLockTime`).
 */
Packet instanceLockWarning(uint milliseconds, uint done, bool extending)
{
    ByteWriter w;
    w.put(milliseconds);
    w.put(done);
    w.put(ubyte(extending));
    return Packet(Opcode.SMSG_INSTANCE_LOCK_WARNING_QUERY, w.data);
}

unittest
{
    const p = instanceLockWarning(60_000, 0b101, extending: false);
    assert(p.opcode == Opcode.SMSG_INSTANCE_LOCK_WARNING_QUERY);
    assert(p.body_ == [0x60, 0xEA, 0, 0, 0b101, 0, 0, 0, 0]);
}

/// 2.4.3: the player is now saved to the instance it is in (`SMSG_INSTANCE_SAVE_CREATED` 0: the client's
/// `INSTANCE_SAVED`, baaronz/decomp `Packet_SMSG_INSTANCE_SAVE_CREATED`; OregonCore sends it on a permanent bind).
Packet instanceSaveCreated()
{
    ByteWriter w;
    w.put(0u);
    return Packet(Opcode.SMSG_INSTANCE_SAVE_CREATED, w.data);
}
