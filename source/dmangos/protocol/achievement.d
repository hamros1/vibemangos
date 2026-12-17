/**
 * 3.3.5a's achievement messages, as its client reads them (`Packet_SMSG_ALL_ACHIEVEMENT_DATA`,
 * `Packet_SMSG_ACHIEVEMENT_EARNED`, `Packet_SMSG_CRITERIA_UPDATE`, `Packet_SMSG_RESPOND_INSPECT_ACHIEVEMENTS`,
 * baaronz/decomp `AchievementInfo.cpp`). A date is the packed time (`gameTimeBits`); a criterion's counter is written
 * as a packed guid.
 */
module dmangos.protocol.achievement;

import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.world.session.opcodes : Opcode;

/// An achievement earned, and when.
struct EarnedAchievement
{
    uint id;
    uint date;
}

/// A criterion's progress, and when it last moved.
struct CriterionProgress
{
    uint id;
    ulong counter;
    uint date;
    uint elapsed;   /// of a timed one: seconds since its time began
    bool inTime;    /// ditto: done in time, its clock stops
}

private void putCriterion(ref ByteWriter w, ulong player, const ref CriterionProgress c)
{
    w.putPackedGuid(c.counter);
    w.putPackedGuid(player);
    w.put(uint(c.inTime)); // flags (1: a timed one done, TrinityCore 3.3.5's `SendCriteriaUpdate`)
    w.put(c.date);
    w.put(c.elapsed);
    w.put(0u);
}

private void putLists(ref ByteWriter w, ulong player, const(EarnedAchievement)[] earned,
    const(CriterionProgress)[] progress)
{
    foreach (a; earned)
    {
        w.put(a.id);
        w.put(a.date);
    }
    w.put(-1);
    foreach (ref c; progress)
    {
        w.put(c.id);
        putCriterion(w, player, c);
    }
    w.put(-1);
}

/// `SMSG_ALL_ACHIEVEMENT_DATA`: the player's achievements and criteria, at login, each list ending with -1.
Packet allAchievementData(ulong player, const(EarnedAchievement)[] earned, const(CriterionProgress)[] progress)
{
    ByteWriter w;
    putLists(w, player, earned, progress);
    return Packet(Opcode.SMSG_ALL_ACHIEVEMENT_DATA, w.data);
}

/// `SMSG_RESPOND_INSPECT_ACHIEVEMENTS`: another player's, for the inspect frame.
Packet inspectAchievements(ulong player, const(EarnedAchievement)[] earned, const(CriterionProgress)[] progress)
{
    ByteWriter w;
    w.putPackedGuid(player);
    putLists(w, player, earned, progress);
    return Packet(Opcode.SMSG_RESPOND_INSPECT_ACHIEVEMENTS, w.data);
}

/// `SMSG_ACHIEVEMENT_EARNED`: `player` earned `id` (its toast and its glow; `silent` neither).
Packet achievementEarned(ulong player, uint id, uint date, bool silent = false)
{
    ByteWriter w;
    w.putPackedGuid(player);
    w.put(id);
    w.put(date);
    w.put(uint(silent));
    return Packet(Opcode.SMSG_ACHIEVEMENT_EARNED, w.data);
}

/// `SMSG_CRITERIA_UPDATE`: one criterion's progress.
Packet criteriaUpdate(ulong player, const CriterionProgress c)
{
    ByteWriter w;
    w.put(c.id);
    putCriterion(w, player, c);
    return Packet(Opcode.SMSG_CRITERIA_UPDATE, w.data);
}

/// `SMSG_CRITERIA_DELETED`: a criterion's progress is none again (it failed, or its time is up).
Packet criteriaDeleted(uint id)
{
    ByteWriter w;
    w.put(id);
    return Packet(Opcode.SMSG_CRITERIA_DELETED, w.data);
}

unittest
{
    const p = achievementEarned(0x05, 6, 0x0A0B0C0D);
    assert(p.opcode == Opcode.SMSG_ACHIEVEMENT_EARNED);
    assert(p.body_ == [0x01, 0x05, 6, 0, 0, 0, 0x0D, 0x0C, 0x0B, 0x0A, 0, 0, 0, 0]);
    const all = allAchievementData(0x05, [EarnedAchievement(6, 1)], [CriterionProgress(34, 10, 2)]);
    assert(all.body_ == [6, 0, 0, 0, 1, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF,
        34, 0, 0, 0, 0x01, 10, 0x01, 0x05, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF]);
}

/// `CMSG_QUERY_INSPECT_ACHIEVEMENTS`: the player whose achievements the inspect frame shows.
struct ClientQueryInspectAchievements
{
    import dmangos.serialization : PackedGuid;

    @PackedGuid ulong guid;
}
