/**
 * The 1.12 client's auction packets: the window, its lists, results and notifications (docs/PROTOCOL.md).
 */
module dmangos.protocol.auction;

import dmangos.bytes;
import dmangos.protocol.packet : Packet;
import dmangos.serialization;
import dmangos.protocol.opcodes;
import dmangos.clientversion : isTbc, isWotlk;

/// `AuctionError`
enum AuctionError : uint
{
    ok = 0,
    inventory = 1,
    database = 2,
    notEnoughMoney = 3,
    itemNotFound = 4,
    higherBid = 5,
    bidIncrement = 7,
    bidOwn = 10,
}

/// `AuctionAction`
enum AuctionAction : uint
{
    started = 0,
    removed = 1,
    bidPlaced = 2,
}

/// An auction's bid, as a command's result tells it.
struct AuctionBid
{
    uint bidder; /// low guid
    uint bid;
    uint outBid; /// the least a new bid adds
}

/// `SMSG_AUCTION_COMMAND_RESULT`: how an auction command went.
Packet auctionCommandResult(uint id, AuctionAction action, AuctionError error, uint inventoryError = 0,
    const(AuctionBid)* auction = null)
{
    ByteWriter w;
    w.put(id);
    w.put(cast(uint) action);
    w.put(cast(uint) error);
    if (error == AuctionError.ok && action == AuctionAction.bidPlaced && auction !is null)
        w.put(auction.outBid);
    else if (error == AuctionError.inventory)
        w.put(inventoryError);
    else if (error == AuctionError.higherBid && auction !is null)
    {
        w.put(ulong(auction.bidder));
        w.put(auction.bid);
        w.put(auction.outBid);
    }
    return Packet(Opcode.SMSG_AUCTION_COMMAND_RESULT, w.data);
}

/// `MSG_AUCTION_HELLO`: auctioneer `guid`'s window, on house `house`.
Packet auctionHello(ulong guid, uint house)
{
    ByteWriter w;
    w.put(guid);
    w.put(house);
    static if (isWotlk)
        w.put(ubyte(1)); // 3.3.5a: open (without it the window does not: the client's `Packet_MSG_AUCTION_HELLO`)
    return Packet(Opcode.MSG_AUCTION_HELLO, w.data);
}

/// Which auction list.
enum AuctionList : ubyte
{
    search,
    owner,
    bidder,
}

/// One auction line, its time left counted from `now`.
private void writeAuctionLine(Auction)(ref ByteWriter w, const ref Auction a, long now, uint suffixFactor)
{
    w.put(a.id);
    w.put(a.itemEntry);
    // 2.4.3: the six enchantments shown (permanent, temporary, three sockets, the sockets' bonus), each with its time
    // and charges; a flags word after the charges (CMaNGOS-tbc and OregonCore `BuildAuctionInfo`)
    const enchantments = a.enchantmentFields;
    static if (isTbc)
        foreach (field; enchantments[0 .. (isWotlk ? 7 : 6) * 3]) // 3.3.5a also shows the prismatic socket.
            w.put(cast(uint) field);
    else
        w.put(cast(uint) enchantments[0]); // permanent enchantment
    w.put(a.randomPropertyId);
    w.put(suffixFactor); // what a suffix ("of the Tiger") multiplies its stats by (OregonCore `BuildAuctionInfo`)
    w.put(a.itemCount);
    w.put(0u); // charges
    static if (isTbc)
        w.put(0u); // flags
    w.put(ulong(a.owner));
    w.put(a.startBid);
    w.put(a.outBid);
    w.put(a.buyout);
    w.put(cast(uint)((a.expireTime > now ? a.expireTime - now : 0) * 1000));
    w.put(ulong(a.bidder));
    w.put(a.bid);
}

/// `SMSG_AUCTION_LIST_RESULT`, `SMSG_AUCTION_OWNER_LIST_RESULT`, `SMSG_AUCTION_BIDDER_LIST_RESULT`: the auctions
/// shown, and how many there are in all; `suffixFactorOf` gives an item's suffix factor (none: 0). An auction here and
/// below: as `dmangos.world.social.auctionhouse.AuctionRecord` has it.
Packet auctionListResult(Auction)(AuctionList list, const(Auction)[] shown, uint total, long now,
    scope uint delegate(const ref Auction) suffixFactorOf = null)
{
    ByteWriter w;
    w.put(cast(uint) shown.length);
    foreach (ref a; shown)
        writeAuctionLine(w, a, now, suffixFactorOf is null ? 0 : suffixFactorOf(a));
    w.put(total);
    static if (isTbc)
        w.put(300u); // 2.4.3 (2.3.0's): the delay before a full search may be asked again (CMaNGOS-tbc)
    static immutable Opcode[AuctionList.max + 1] opcodes = [Opcode.SMSG_AUCTION_LIST_RESULT,
        Opcode.SMSG_AUCTION_OWNER_LIST_RESULT, Opcode.SMSG_AUCTION_BIDDER_LIST_RESULT];
    return Packet(opcodes[list], w.data);
}

/// `SMSG_AUCTION_BIDDER_NOTIFICATION`: won it (`won`), or outbid on it.
Packet bidderNotification(Auction)(const ref Auction a, bool won)
{
    ByteWriter w;
    w.put(a.houseId);
    w.put(a.id);
    w.put(ulong(a.bidder));
    w.put(won ? 0u : a.bid);
    w.put(won ? 0u : a.outBid);
    w.put(a.itemEntry);
    w.put(a.randomPropertyId);
    return Packet(Opcode.SMSG_AUCTION_BIDDER_NOTIFICATION, w.data);
}

/// `SMSG_AUCTION_OWNER_NOTIFICATION`: sold (`sold`), a new bid on it (with its bidder), or expired (no bid).
Packet ownerNotification(Auction)(const ref Auction a, bool sold, float mailDelay = 0)
{
    ByteWriter w;
    w.put(a.id);
    w.put(a.bid);
    w.put(sold ? 0u : a.outBid);
    w.put(sold ? 0UL : ulong(a.bidder));
    w.put(a.itemEntry);
    w.put(a.randomPropertyId);
    static if (isWotlk)
        w.put(mailDelay); // seconds until a sale's mail comes
    return Packet(Opcode.SMSG_AUCTION_OWNER_NOTIFICATION, w.data);
}

/// `SMSG_AUCTION_REMOVED_NOTIFICATION`: the auction bid on was cancelled.
Packet removedNotification(Auction)(const ref Auction a)
{
    ByteWriter w;
    w.put(a.id);
    w.put(a.itemEntry);
    w.put(a.randomPropertyId);
    return Packet(Opcode.SMSG_AUCTION_REMOVED_NOTIFICATION, w.data);
}

unittest
{
    static struct Auction
    {
        uint id, itemEntry, itemCount;
        int randomPropertyId;
        uint owner, startBid, outBid, buyout;
        long expireTime;
        uint bidder, bid;
        int[] enchantmentFields;
    }
    const empty = auctionListResult(AuctionList.owner, cast(Auction[]) null, 3, 0).body_;
    assert(empty[0 .. 8] == [0, 0, 0, 0, 3, 0, 0, 0]);
    auto fields = new int[(isWotlk ? 7 : 6) * 3];
    fields[0 .. 7] = [2564, 0, 0, 123, 6000, 3, 2734];
    const listing = Auction(enchantmentFields: fields);
    auto packet = ByteReader(auctionListResult(AuctionList.search, [listing], 1, 0).body_);
    assert(packet.read!uint == 1);
    packet.read!uint; // auction ID
    packet.read!uint; // item entry
    assert(packet.read!uint == 2564);
    static if (isTbc)
    {
        assert(packet.read!uint == 0 && packet.read!uint == 0);
        assert(packet.read!uint == 123 && packet.read!uint == 6000 && packet.read!uint == 3);
        assert(packet.read!uint == 2734);
    }
}

/// `CMSG_AUCTION_SELL_ITEM`
struct ClientAuctionSellItem
{
    ulong auctioneer;
    static if (isWotlk)
    {
        /// 3.3.5a: the items (several stacks of one item sold as one: only the first is taken here) and their counts
        /// (the client's `CGAuctionHouse::SellNextItem`)
        @LengthPrefix!uint AuctionSellStack[] stacks;
    }
    else
        ulong itemGuid;
    uint bid;
    uint buyout;
    uint minutes;

    static if (isWotlk)
    {
        /// The item sold: the first stack's (none: 0).
        @property ulong itemGuid() const
        {
            return stacks.length ? stacks[0].itemGuid : 0;
        }
    }
}

/// An item and how many of it, in 3.3.5a's `CMSG_AUCTION_SELL_ITEM`.
struct AuctionSellStack
{
    ulong itemGuid;
    uint count;
}

/// `CMSG_AUCTION_REMOVE_ITEM`
struct ClientAuctionRemoveItem
{
    ulong auctioneer;
    uint id;
}

/// `CMSG_AUCTION_PLACE_BID`
struct ClientAuctionPlaceBid
{
    ulong auctioneer;
    uint id;    /// the auction's
    uint price; /// the bid, or the buyout
}

/**
 * 3.3.5a's `SMSG_AUCTION_LIST_PENDING_SALES`: the sold auctions whose money is still in the post. None: a sale's money
 * is mailed when it sells. The client asks with the owner's list and shows that list only once both are answered
 * (baaronz/decomp `CGAuctionHouse`, `Packet_SMSG_AUCTION_LIST_PENDING_SALES`: two queries pending).
 */
Packet auctionPendingSales()
{
    ByteWriter w;
    w.put(0u); // count
    return Packet(Opcode.SMSG_AUCTION_LIST_PENDING_SALES, w.data);
}

/// `CMSG_AUCTION_LIST_OWNER_ITEMS`
struct ClientAuctionListOwnerItems
{
    ulong auctioneer;
    uint listFrom;
}

/// `CMSG_AUCTION_LIST_BIDDER_ITEMS`: the auctions bid on, those the client knows were outbid first.
struct ClientAuctionListBidderItems
{
    ulong auctioneer;
    uint listFrom;
    @LengthPrefix!uint uint[] outbid;
}

/// The columns a search is sorted by (the client's `CGAuctionHouse::SortTypeToName`).
enum AuctionColumn : ubyte
{
    level, quality, buyoutThenBid, duration, status, name, minimumBidBuyout, seller, bid, quantity, buyout
}

/// One of the columns of a search, the first the most weighty.
struct AuctionSort
{
    AuctionColumn by;
    bool reversed;
}

/// `CMSG_AUCTION_LIST_ITEMS`: the search.
struct ClientAuctionListItems
{
    ulong auctioneer;
    uint listFrom;
    @CString string name;
    ubyte levelMin, levelMax;
    uint slot, itemClass, subClass, quality; /// `uint.max`: any
    ubyte usable;
    static if (isTbc)
    {
        ubyte getAll; /// 2.3.0's: the whole house at once (not given: the first page is)
        @LengthPrefix!ubyte AuctionSort[] sort; /// 2.0's columns (`Script_QueryAuctionItems`)
    }
}

/// A search: from 2.4.3 on, the whole house asked for at once and the columns it is sorted by stand at its end.
static if (isTbc)
unittest
{
    import dmangos.bytes : ByteWriter;
    import dmangos.serialization : deserialize;

    ByteWriter w;
    w.put(7UL); // the auctioneer
    w.put(50u);
    w.putCString("Copper");
    foreach (ubyte level; [10, 20])
        w.put(level);
    foreach (_; 0 .. 4)
        w.put(uint.max);
    foreach (ubyte field; [1, 0, 2, 8, 1, 5, 0])
        w.put(field);
    auto reader = ByteReader(w.data);
    const search = deserialize!ClientAuctionListItems(reader);
    assert(search.listFrom == 50 && search.name == "Copper" && search.levelMax == 20 && search.usable == 1);
    assert(!search.getAll && search.sort == [AuctionSort(AuctionColumn.bid, true), AuctionSort(AuctionColumn.name, false)]);
    assert(reader.empty);
}
