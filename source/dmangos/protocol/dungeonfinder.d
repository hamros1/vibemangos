/**
 * 3.3.5a's Dungeon Finder packets, as the client reads and writes them (baaronz/decomp `LFGPacketHandler`,
 * `CGLookingForGroup::ParseBlackList`, `ParsePartyInfo`; docs/wotlk-survey/dungeon-finder-wire.md).
 *
 * A dungeon is named by its slot: `LFGDungeons.dbc`'s id (bits 0-23) and its type (bits 24-31).
 */
module dmangos.protocol.dungeonfinder;

import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.world.session.opcodes : Opcode;

/// An item a dungeon's reward gives: the item, how it looks (its display), how many.
struct DungeonRewardItem
{
    uint item;
    uint display;
    uint count;
}

/// A random dungeon's reward as the frame shows it: whether today's first was had, and what this one gives.
struct DungeonReward
{
    uint slot;
    bool done;                      /// today's first random dungeon is done (what follows is the further one's)
    uint money;
    uint xp;
    uint variableMoney, variableXp; /// paid per stranger in the group (none in 3.3.5a's data)
    const(DungeonRewardItem)[] items;
}

/// A dungeon the player may not join, and why (`LFG_INSTANCE_INVALID_CODES`, the client's LFGFrame.lua).
struct DungeonLock
{
    uint slot;
    uint reason;
}

/// Why a dungeon is closed to a player: the reasons the client names (LFGFrame.lua's `LFG_INSTANCE_INVALID_CODES`;
/// any other is "unspecified").
enum LockReason : uint
{
    expansionTooLow = 1,
    levelTooLow = 2,
    levelTooHigh = 3,
    gearTooLow = 4,
    gearTooHigh = 5,
    raidLocked = 6,       /// saved to a copy of it (a heroic dungeon's lockout)
    questNotCompleted = 1022,
    missingItem = 1025,
}

private void putLocks(ref ByteWriter w, const(DungeonLock)[] locks)
{
    w.put(cast(uint) locks.length);
    foreach (lock; locks)
    {
        w.put(lock.slot);
        w.put(lock.reason);
    }
}

/// `SMSG_LFG_PLAYER_INFO`: the random dungeons' rewards, then the dungeons closed to the player.
Packet lfgPlayerInfo(const(DungeonReward)[] rewards, const(DungeonLock)[] locks)
{
    ByteWriter w;
    w.put(cast(ubyte) rewards.length);
    foreach (ref reward; rewards)
    {
        w.put(reward.slot);
        w.put(ubyte(reward.done));
        w.put(reward.money);
        w.put(reward.xp);
        w.put(reward.variableMoney);
        w.put(reward.variableXp);
        w.put(cast(ubyte) reward.items.length);
        foreach (item; reward.items)
        {
            w.put(item.item);
            w.put(item.display);
            w.put(item.count);
        }
    }
    putLocks(w, locks);
    return Packet(Opcode.SMSG_LFG_PLAYER_INFO, w.data);
}

/// A group member's closed dungeons.
struct MemberLocks
{
    ulong guid;
    const(DungeonLock)[] locks;
}

/// `SMSG_LFG_PARTY_INFO`: the dungeons closed to each other member of the group.
Packet lfgPartyInfo(const(MemberLocks)[] members)
{
    ByteWriter w;
    w.put(cast(ubyte) members.length);
    foreach (ref member; members)
    {
        w.put(member.guid);
        putLocks(w, member.locks);
    }
    return Packet(Opcode.SMSG_LFG_PARTY_INFO, w.data);
}

unittest
{
    static immutable items = [DungeonRewardItem(47241, 62992, 2)];
    const p = lfgPlayerInfo([DungeonReward(261 | 6 << 24, false, 148000, 0, 0, 0, items)],
        [DungeonLock(205 | 5 << 24, LockReason.levelTooLow)]);
    assert(p.opcode == Opcode.SMSG_LFG_PLAYER_INFO);
    const(ubyte)[] want = [1, 5, 1, 0, 6, 0, 0x20, 0x42, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // one reward
        1, 0x89, 0xB8, 0, 0, 0x10, 0xF6, 0, 0, 2, 0, 0, 0, // its item
        1, 0, 0, 0, 205, 0, 0, 5, 2, 0, 0, 0]; // one lock
    assert(p.body_ == want);
    const q = lfgPartyInfo([MemberLocks(2, [DungeonLock(205 | 5 << 24, LockReason.raidLocked)])]);
    assert(q.body_ == [1, 2, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 205, 0, 0, 5, 6, 0, 0, 0]);
}
