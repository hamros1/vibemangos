/**
 * The loot packets of the 1.12 client (docs/PROTOCOL.md): the loot window, its errors, the slots and coins taken,
 * the master looter's list, and group loot's rolls.
 */
module dmangos.protocol.loot;

import dmangos.serialization;
import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.world.character.loot : ClientLootType, LootError, LootSlotType, lootRollSeconds, RollVote;
import dmangos.world.session.opcodes : Opcode;

/// An item a looter sees in the loot window (`lootResponse`).
struct LootShown
{
    ubyte slot;
    uint itemId;
    uint count;
    uint displayId;
    int randomPropertyId;
    LootSlotType type;
    uint suffixFactor; /// 2.4.3: a random suffix's factor
}

/// `SMSG_LOOT_RESPONSE`: the window on `target`'s loot, its coins (`gold`) and the items this looter sees.
Packet lootResponse(ulong target, ClientLootType type, uint gold, const(LootShown)[] items)
{
    ByteWriter w;
    w.put(target);
    w.put(cast(ubyte) type);
    w.put(gold);
    w.put(cast(ubyte) items.length);
    foreach (ref item; items)
    {
        w.put(item.slot);
        w.put(item.itemId);
        w.put(item.count);
        w.put(item.displayId);
        w.put(item.suffixFactor); // (2.4.3: CMaNGOS-tbc's `randomSuffix`, the factor)
        w.put(item.randomPropertyId);
        w.put(cast(ubyte) item.type);
    }
    return Packet(Opcode.SMSG_LOOT_RESPONSE, w.data);
}

/// `SMSG_LOOT_RESPONSE` with an error.
Packet lootError(ulong target, LootError error)
{
    ByteWriter w;
    w.put(target);
    w.put(ubyte(0));
    w.put(cast(ubyte) error);
    return Packet(Opcode.SMSG_LOOT_RESPONSE, w.data);
}

/**
 * 2.4.3's `SMSG_LOOT_LIST`: who loots corpse `target` (its portrait's loot marker): the master looter (0: none), the
 * member whose turn it is (CMaNGOS-tbc `Loot::SendAllowedLooter`; TrinityCore 3.3.5's alike, at 0x3F9).
 */
Packet lootList(ulong target, ulong master, ulong looter)
{
    ByteWriter w;
    w.put(target);
    w.putPackedGuid(master);
    w.putPackedGuid(looter);
    return Packet(Opcode.SMSG_LOOT_LIST, w.data);
}

/// `SMSG_LOOT_RELEASE_RESPONSE`: the window on `target`'s loot closes.
Packet lootReleaseResponse(ulong target)
{
    ByteWriter w;
    w.put(target);
    w.put(ubyte(1));
    return Packet(Opcode.SMSG_LOOT_RELEASE_RESPONSE, w.data);
}

/// `SMSG_LOOT_REMOVED`: the window's `slot` empties.
Packet lootRemoved(ubyte slot)
{
    return Packet(Opcode.SMSG_LOOT_REMOVED, [slot]);
}

/// `SMSG_LOOT_CLEAR_MONEY`: the window's coins are taken.
Packet lootClearMoney()
{
    return Packet(Opcode.SMSG_LOOT_CLEAR_MONEY, null);
}

/// `SMSG_LOOT_MONEY_NOTIFY`: the looter's share of the coins. 3.3.5a's tells whether they are all its own (`sole`).
Packet lootMoneyNotify(uint copper, bool sole = false)
{
    ByteWriter w;
    w.put(copper);
    static if (imported!"dmangos.clientversion".isWotlk)
        w.put(ubyte(sole));
    return Packet(Opcode.SMSG_LOOT_MONEY_NOTIFY, w.data);
}

/// `SMSG_LOOT_MASTER_LIST`: those the master looter may give an item to.
Packet lootMasterList(const(ulong)[] players)
{
    ByteWriter w;
    w.put(cast(ubyte) players.length);
    foreach (guid; players)
        w.put(guid);
    return Packet(Opcode.SMSG_LOOT_MASTER_LIST, w.data);
}

/// `SMSG_LOOT_START_ROLL`: a roll on `target`'s loot's `slot` (the item `item`) begins, for `ms`.
/// 3.3.5a's also names the viewer's map (its client drops a roll of another) and the item's count, and offers no
/// disenchanting, which the server does not do (`LootRollStart`, baaronz/decomp).
Packet lootStartRoll(ulong target, ubyte slot, uint item, int randomProperty, uint ms = lootRollSeconds * 1000,
    uint suffixFactor = 0, uint map = 0, uint count = 1, bool disenchant = false)
{
    ByteWriter w;
    w.put(target);
    static if (imported!"dmangos.clientversion".isWotlk)
        w.put(map);
    w.put(uint(slot));
    w.put(item);
    w.put(suffixFactor); // (2.4.3: a random suffix's factor)
    w.put(randomProperty);
    static if (imported!"dmangos.clientversion".isWotlk)
        w.put(count);
    w.put(ms);
    // The choices: pass, need, greed; 3.3.5a's disenchant (0x08) for one who may (2.4.3: 0x0F, as the cores send)
    w.put(ubyte(imported!"dmangos.clientversion".isWotlk ? 0x07 | (disenchant ? 0x08 : 0) : 0x0F));
    return Packet(Opcode.SMSG_LOOT_START_ROLL, w.data);
}

/// `SMSG_LOOT_ROLL`: `player` rolled `number` (or passed: `type`) for the item in `target`'s `slot`.
Packet lootRoll(ulong target, ubyte slot, ulong player, uint item, int randomProperty, uint number, uint type,
    bool autoPass, uint suffixFactor = 0)
{
    ByteWriter w;
    w.put(target);
    w.put(uint(slot));
    w.put(player);
    w.put(item);
    w.put(suffixFactor); // (2.4.3: a random suffix's factor)
    w.put(randomProperty);
    w.put(cast(ubyte) number);
    w.put(cast(ubyte) type);
    w.put(ubyte(autoPass));
    return Packet(Opcode.SMSG_LOOT_ROLL, w.data);
}

/// `SMSG_LOOT_ALL_PASSED`: nobody wanted the item in `target`'s `slot`.
Packet lootAllPassed(ulong target, ubyte slot, uint item, int randomProperty, uint suffixFactor = 0)
{
    ByteWriter w;
    w.put(target);
    w.put(uint(slot));
    w.put(item);
    static if (imported!"dmangos.clientversion".isWotlk) // the other way round (`LootRollAllPassed`)
    {
        w.put(randomProperty);
        w.put(suffixFactor);
    }
    else
    {
        w.put(suffixFactor); // (2.4.3: a random suffix's factor)
        w.put(randomProperty);
    }
    return Packet(Opcode.SMSG_LOOT_ALL_PASSED, w.data);
}

/// `SMSG_LOOT_ROLL_WON`: `winner` won the item in `target`'s `slot` with `number` (its `vote`).
Packet lootRollWon(ulong target, ubyte slot, uint item, int randomProperty, ulong winner, ubyte number, RollVote vote,
    uint suffixFactor = 0)
{
    ByteWriter w;
    w.put(target);
    w.put(uint(slot));
    w.put(item);
    w.put(suffixFactor); // (2.4.3: a random suffix's factor)
    w.put(randomProperty);
    w.put(winner);
    w.put(number);
    w.put(cast(ubyte) vote);
    return Packet(Opcode.SMSG_LOOT_ROLL_WON, w.data);
}

/// `CMSG_OPEN_ITEM`
struct ClientOpenItem
{
    ubyte bag;
    ubyte slot;
}
