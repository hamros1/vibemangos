/**
 * The 1.12 client's trade packets (docs/PROTOCOL.md): the trade's state, and what each side's window shows.
 */
module dmangos.protocol.trade;

import dmangos.serialization;
import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.protocol.opcodes : Opcode;
import dmangos.clientversion : isTbc;

/// The trade statuses the client knows (`SMSG_TRADE_STATUS`).
enum TradeStatus : uint
{
    busy = 0,
    beginTrade = 1,
    openWindow = 2,
    tradeCanceled = 3,
    tradeAccept = 4,
    busy2 = 5,
    noTarget = 6,
    backToTrade = 7,
    tradeComplete = 8,
    tradeRejected = 9,
    targetTooFar = 10,
    wrongFaction = 11,
    closeWindow = 12,
    ignoreYou = 14,
    youStunned = 15,
    targetStunned = 16,
    youDead = 17,
    targetDead = 18,
    youLogout = 19,
    targetLogout = 20,
}

/// `SMSG_TRADE_STATUS`: the trade's state; with `trader` when it begins, the result when the window closes.
Packet tradeStatus(TradeStatus status, ulong trader = 0, uint result = 0, bool targetResult = false)
{
    ByteWriter w;
    w.put(cast(uint) status);
    if (status == TradeStatus.beginTrade)
        w.put(trader);
    else if (isTbc && status == TradeStatus.openWindow)
        w.put(0u); // 2.4.3 (2.4.0's): the trade's id (CMaNGOS-tbc and OregonCore `SendTradeStatus`)
    else if (status == TradeStatus.closeWindow)
    {
        w.put(result);
        w.put(ubyte(targetResult));
        w.put(0u);
    }
    return Packet(Opcode.SMSG_TRADE_STATUS, w.data);
}

/// An item in a trade window (all zero: an empty slot).
struct TradeItemShown
{
    uint entry, displayId, count;
    ulong giftCreator;
    int enchantment;
    ulong creator;
    uint charges;
    uint randomPropertiesId;
    uint lockId;
    uint maxDurability, durability;
    bool wrapped;         /// a gift's wrapping
    uint[3] gems;         /// 2.4.3: its sockets' enchantments
    uint suffixFactor;    /// its random suffix's factor (`ITEM_FIELD_PROPERTY_SEED`)
}

/**
 * `SMSG_TRADE_STATUS_EXTENDED`: one side's window (`traderSide`: the other's), its money, the spell to be cast on the slot
 * not traded, and its slots. `changesAsked` counts what that side's client asked to change: the client drops a view of its
 * own side older than its last change. `offerVersion` is the number of the offer, which the other client names when
 * it accepts (baaronz/decomp, `Packet_SMSG_TRADE_STATUS_EXTENDED` and `Trade_C_AcceptTrade`). Both start at 1.
 */
Packet tradeStatusExtended(bool traderSide, uint changesAsked, uint offerVersion, uint money, uint spell,
    const(TradeItemShown)[] items)
{
    ByteWriter w;
    w.put(ubyte(traderSide));
    static if (isTbc)
        w.put(0u); // 2.4.3: the trade's id (CMaNGOS-tbc and OregonCore `SendUpdateTrade`)
    w.put(changesAsked);
    w.put(offerVersion);
    w.put(money);
    w.put(spell);
    foreach (i, ref item; items)
    {
        w.put(cast(ubyte) i);
        w.put(item.entry);
        w.put(item.displayId);
        w.put(item.count);
        w.put(uint(item.wrapped)); // (the 3.3.5a client's `Packet_SMSG_TRADE_STATUS_EXTENDED`, baaronz/decomp)
        w.put(item.giftCreator);
        w.put(item.enchantment);
        static if (isTbc)
            foreach (gem; item.gems)
                w.put(gem); // 2.4.3: its three sockets' gems
        w.put(item.creator);
        w.put(item.charges);
        w.put(item.suffixFactor);
        w.put(item.randomPropertiesId);
        w.put(item.lockId);
        w.put(item.maxDurability);
        w.put(item.durability);
    }
    return Packet(Opcode.SMSG_TRADE_STATUS_EXTENDED, w.data);
}

/// `CMSG_SET_TRADE_ITEM`
struct ClientSetTradeItem
{
    ubyte tradeSlot;
    ubyte bag;
    ubyte slot;
}

/// `CMSG_ACCEPT_TRADE`
struct ClientAcceptTrade
{
    uint offerVersion; /// the other side's offer as this client last saw it
}

/// `CMSG_CLEAR_TRADE_ITEM`
struct ClientClearTradeItem
{
    ubyte tradeSlot;
}

/// `CMSG_SET_TRADE_GOLD`
struct ClientSetTradeGold
{
    uint money;
}
