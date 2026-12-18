/**
 * Auctions at an auctioneer: the client's auction requests.
 *
 * An item put up (not bound, conjured or temporary) for 2, 8 or 24 hours costs a deposit, and
 * waits in its house (`dmangos.world.social.auctionhouse`) for bids of at least the start bid and 5% more
 * than the last; a bid at the buyout price, or the highest bid when the time is up, buys it: the
 * buyer gets the item by mail, the seller the price and the deposit less the house's cut. A
 * bidder outbid gets the bid back by mail. A seller may take the auction back (paying the cut of a
 * bid, which goes back to its bidder): the item comes back by mail. The lists (search, own
 * auctions, bids) show 50 at a time.
 */
module dmangos.world.social.auctionhandlers;

import std.typecons : Flag, No, Yes;
import dmangos.world.social.chatstyle : redSystemLine;

import dmangos.protocol.packet : ClientGuid;

import dmangos.protocol.auction : ClientAuctionListBidderItems, ClientAuctionListItems, ClientAuctionListOwnerItems,
    ClientAuctionPlaceBid, ClientAuctionRemoveItem, ClientAuctionSellItem;

import dmangos.world.core.money : Copper;
import dmangos.world.character.inventory : Item, ItemChange, ItemRecord, ItemState;
import dmangos.world.data.database : AuctionSettlement, InventorySettlement;
import dmangos.world.social.auctionhouse : AuctionRecord;
import dmangos.world.core.defines : ItemClass;
import dmangos.world.data.worlddata : ItemTemplate;
import dmangos.clientversion : isTbc, isWotlk;
static if (isTbc)
    import dmangos.protocol.auction : AuctionColumn, AuctionSort;
import dmangos.protocol.auction : AuctionBid, AuctionList, auctionCommandResult, auctionHello, auctionListResult,
    auctionPendingSales, ownerNotification, removedNotification;
import dmangos.world.social.group : GroupDirectory;
import dmangos.world.social.postoffice : PostOffice;

/// See the module documentation.
final class Auctioneer
{
    import dmangos.world.creatures.npchandlers : NpcServices;
    import dmangos.world.social.tradehandlers : Trading;
    import dmangos.world.character.roles : peer, PlayerSelf;
    import dmangos.world.character : Character;
    import dmangos.world.session : Handles, WorldState;

    import dmangos.world.core.worldenvironment : WorldEnvironment;

    private PlayerSelf me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        NpcServices npcs;
        Trading trading;
    }

    private WorldEnvironment env;

    private PostOffice postOffice;

    private GroupDirectory directory;

    private uint delegate() nextMailId;
    private void delegate() settlementUncertain;

    ///
    this(Character me, WorldEnvironment env, PostOffice postOffice, GroupDirectory directory, uint delegate() nextMailId,
        void delegate() settlementUncertain)
    {
        this.me = me;
        this.character = me;
        this.env = env;
        this.postOffice = postOffice;
        this.directory = directory;
        this.nextMailId = nextMailId;
        this.settlementUncertain = settlementUncertain;
    }

    import dmangos.world.core.money : Copper;
    import std.algorithm.searching : canFind;
    import std.uni : toLower;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.log : info;
    import dmangos.world.social.auctionhouse;
    import dmangos.world.character.inventory : InventoryResult, Item;
    import dmangos.world.creatures.npchandlers : NpcFlag;
    import dmangos.protocol.opcodes;
    import dmangos.protocol.updatefields;

    /// The house of an auctioneer near; null if none.
    const(AuctionHouseEntry)* auctionHouseOf(ulong auctioneer)
    {
        auto npc = npcs.interactable(auctioneer, NpcFlag.auctioneer);
        if (npc is null)
            return null;
        const factionTemplate = npc.npcValues.factionTemplate;
        uint houseId = 1;
        if (!env.settings.allowTwoSideInteractionAuction)
        {
            const t = env.clientData.factionTemplates.lookup(factionTemplate);
            houseId = auctionHouseFor(factionTemplate, t is null ? 0 : t.groupMask);
        }
        return postOffice.auctionHouse(houseId);
    }

    /// The listings of linked house `houseId`, those of its side's other cities' houses among them.
    AuctionRecord[] linkedAuctions(uint houseId)
    {
        import std.algorithm : filter;
        import std.array : array;

        return env.worldDatabase.loadAuctions(0).filter!(a => linkedHouse(a.houseId) == houseId).array;
    }

    /// Tells the client how an auction command went (`SMSG_AUCTION_COMMAND_RESULT`).
    void sendAuctionResult(uint id, AuctionAction action, AuctionError error, uint inventoryError = 0,
        const(AuctionRecord)* auction = null)
    {
        const bid = auction is null ? AuctionBid.init : AuctionBid(auction.bidder, auction.bid, auction.outBid);
        me.deliver(auctionCommandResult(id, action, error, inventoryError, auction is null ? null : &bid));
    }

    /// The player talks to an auctioneer: the auction window, with its house.
    @Handles(Opcode.MSG_AUCTION_HELLO, WorldState.inWorld)
    void handleAuctionHello(const ClientGuid request)
    {
        sendAuctionHello(request.guid);
    }

    /// The auction window of auctioneer `guid`, with its house.
    package(dmangos.world) void sendAuctionHello(ulong guid)
    {
        const house = auctionHouseOf(guid);
        if (house is null)
            return;
        if (me.state.selfFound) // (Hardcore's Self-Found)
            return me.deliver(redSystemLine("Self-Found players cannot use the auction house."));
        me.deliver(auctionHello(guid, house.houseId));
    }

    /// The player puts an item up for auction.
    @Handles(Opcode.CMSG_AUCTION_SELL_ITEM, WorldState.inWorld)
    void handleAuctionSellItem(const ClientAuctionSellItem request)
    {
        enum uint itemFlagConjured = 0x2;
        enum uint maxMoney = 0x7FFF_FFFF;
        if (!request.bid || !request.minutes)
            return;
        const house = auctionHouseOf(request.auctioneer);
        if (house is null)
            return;
        const seconds = request.minutes * 60;
        import std.algorithm.searching : canFind;
        if (!auctionLengths[].canFind!(n => n * minAuctionTime == seconds))
            return;
        if (!request.itemGuid)
            return;
        if (request.bid > maxMoney || request.buyout > maxMoney)
            return sendAuctionResult(0, AuctionAction.started, AuctionError.database);
        auto item = trading.itemByGuid(request.itemGuid);
        if (item is null || !trading.canBeTraded(item))
            return sendAuctionResult(0, AuctionAction.started, AuctionError.inventory, InventoryResult.itemNotFound);
        const proto = item.entry in env.worldData.items;
        if (proto is null || (proto.flags & itemFlagConjured) || item.values[ITEM_FIELD_DURATION])
            return sendAuctionResult(0, AuctionAction.started, AuctionError.inventory, InventoryResult.itemNotFound);
        // 3.3.5a: one auction of the counts asked of each stack listed (the client's "stack size" and "number of
        // stacks": one message a stack sold, gathered from as many as it takes; TrinityCore 3.3.5
        // `HandleAuctionSellItem`)
        static if (isWotlk)
        {
            const total = stacksOffered(request, item.entry);
            if (!total || total > (proto.stackable ? proto.stackable : 1)) // (one stack goes up: no more than it holds)
                return sendAuctionResult(0, AuctionAction.started, AuctionError.inventory, InventoryResult.itemNotFound);
            const whole = request.stacks.length == 1 && total == item.count; // (the one stack as it is)
        }
        else
            const total = item.count, whole = true;
        const deposit = Copper(auctionDeposit(*house, seconds, proto.details.sellPrice, total,
            env.settings.auctionRates));
        if (!me.state.canAfford(deposit))
            return sendAuctionResult(0, AuctionAction.started, AuctionError.notEnoughMoney);

        listAuction(request, *house, item, total, whole, seconds, deposit);
    }

    private void listAuction(const ref ClientAuctionSellItem request, const ref AuctionHouseEntry house, Item item,
        uint total, bool whole, uint seconds, Copper deposit)
    {
        import dmangos.mysql : DatabaseException, TransactionLost;
        import dmangos.world.character : AlreadySaved, InventorySave;
        import std.uuid : randomUUID;

        auto inventory = me.state.inventory;
        auto record = whole ? item.record : inventory.cloneOf(item, total).record;
        record.bag = 0;
        const a = auctionListing(nextMailId(), house.houseId, me.state.lowGuid, record, request.bid, request.buyout,
            env.unixTime + auctionDuration(seconds, env.settings.auctionRates), deposit.amount);
        ItemChange[] changes;
        if (whole)
            changes ~= ItemChange(ItemState.removed, item.record);
        else static if (isWotlk)
            foreach (ref stack; request.stacks)
            {
                auto remaining = trading.itemByGuid(stack.itemGuid).record;
                remaining.count -= stack.count;
                changes ~= ItemChange(remaining.count ? ItemState.changed : ItemState.removed, remaining);
            }
        const payment = InventorySettlement(me.state.lowGuid, (me.state.money - deposit).amount,
            me.state.values[PLAYER_BYTES_2], changes);
        me.flushInventory();
        try
        {
            if (!env.worldDatabase.settleAuctionListing(randomUUID().toString(), payment, record, a, &env.canWrite))
                return sendAuctionResult(0, AuctionAction.started, AuctionError.database);
        }
        catch (TransactionLost error)
        {
            settlementUncertain();
            throw error;
        }
        catch (DatabaseException error)
        {
            sendAuctionResult(0, AuctionAction.started, AuctionError.database);
            throw error;
        }

        me.state.pay(deposit);
        if (whole)
            inventory.destroy(item.bagSlot, item.slot);
        else static if (isWotlk)
            foreach (ref stack; request.stacks)
            {
                uint count = stack.count;
                inventory.destroyCount(trading.itemByGuid(stack.itemGuid), count);
            }
        me.flushInventory(InventorySave(AlreadySaved()));
        sendAuctionResult(a.id, AuctionAction.started, AuctionError.ok);
        info!"%s: '%s' put up %s x%s for auction %s (%s to %s, deposit %s)"(me.remoteAddress, me.state.name,
            a.itemEntry, a.itemCount, a.id, request.bid, request.buyout, deposit);
    }

    /// 3.3.5a: the count the stacks of `request` offer, each of `entry`, tradeable, no more than it holds, listed
    /// once; 0 if one is not.
    private uint stacksOffered(const ref ClientAuctionSellItem request, uint entry)
    {
        static if (isWotlk)
        {
            uint total;
            foreach (k, ref stack; request.stacks)
            {
                auto item = trading.itemByGuid(stack.itemGuid);
                if (item is null || item.entry != entry || !trading.canBeTraded(item) || !stack.count
                        || stack.count > item.count)
                    return 0;
                foreach (ref other; request.stacks[0 .. k])
                    if (other.itemGuid == stack.itemGuid)
                        return 0;
                total += stack.count;
            }
            return total;
        }
        else
            return 0;
    }

    /// The player bids on an auction, or buys it out.
    @Handles(Opcode.CMSG_AUCTION_PLACE_BID, WorldState.inWorld)
    void handleAuctionPlaceBid(const ClientAuctionPlaceBid request)
    {
        const auctioneer = request.auctioneer, id = request.id;
        uint price = request.price;
        if (!id || !price)
            return;
        const house = auctionHouseOf(auctioneer);
        if (house is null)
            return;
        auto found = env.worldDatabase.auctionById(id);
        if (found.isNull || linkedHouse(found.get.houseId) != house.houseId || found.get.owner == me.state.lowGuid)
            return sendAuctionResult(0, AuctionAction.bidPlaced, AuctionError.bidOwn);
        const a = found.get;
        // Not on an auction of another character of this account.
        if (env.worldDatabase.characterRaceAccount(a.owner)[1] == me.account.id)
            return sendAuctionResult(0, AuctionAction.bidPlaced, AuctionError.bidOwn);
        if (price <= a.bid)
            return sendAuctionResult(a.id, AuctionAction.bidPlaced, AuctionError.higherBid, 0, &a);
        if ((price < a.buyout || a.buyout == 0) && price < ulong(a.bid) + a.outBid)
            return sendAuctionResult(a.id, AuctionAction.bidPlaced, AuctionError.bidIncrement);
        if (price < a.startBid)
            return;
        // No more than the buyout; the same bidder pays only what it adds.
        if (a.buyout && price > a.buyout)
            price = a.buyout;
        const ownBid = a.bidder == me.state.lowGuid;
        const pays = Copper(price) - Copper(ownBid ? a.bid : 0);
        if (!me.state.canAfford(pays))
            return;
        const buyout = a.buyout && price >= a.buyout;
        AuctionRecord after = a;
        after.bidder = me.state.lowGuid;
        after.bid = price;
        AuctionSettlement settlement;
        settlement.expected = a;
        const outbid = a.bidder && !ownBid;
        if (outbid)
            postOffice.prepareAuctionMail(settlement, a.bidder, a, AuctionMail.outbidded, a.bid, No.withItem);
        if (buyout)
            postOffice.prepareAuctionSale(settlement, after);
        else
        {
            settlement.nextBidder = after.bidder;
            settlement.nextBid = after.bid;
        }
        if (!commitAuctionPayment(settlement, pays, AuctionAction.bidPlaced))
        {
            auto now = env.worldDatabase.auctionById(id);
            if (now.isNull)
                return sendAuctionResult(0, AuctionAction.bidPlaced, AuctionError.database);
            return sendAuctionResult(id, AuctionAction.bidPlaced, AuctionError.higherBid, 0, &now.get());
        }
        sendAuctionResult(a.id, AuctionAction.bidPlaced, AuctionError.ok, 0, &after);
        if (outbid)
            postOffice.outbidRefundCommitted(a.bidder, after);
        if (buyout)
        {
            postOffice.auctionSoldCommitted(after);
            info!"%s: '%s' bought out auction %s for %s"(me.remoteAddress, me.state.name, a.id, price);
        }
        else
            announceAuctionBid(directory, after);
        postOffice.auctionMailCommitted(settlement);
    }

    /// The seller takes an auction back; the item comes by mail.
    @Handles(Opcode.CMSG_AUCTION_REMOVE_ITEM, WorldState.inWorld)
    void handleAuctionRemoveItem(const ClientAuctionRemoveItem request)
    {
        const house = auctionHouseOf(request.auctioneer);
        if (house is null)
            return;
        auto found = env.worldDatabase.auctionById(request.id);
        if (found.isNull || found.get.owner != me.state.lowGuid)
            return sendAuctionResult(0, AuctionAction.removed, AuctionError.database);
        const a = found.get;
        const cut = Copper(a.bid ? a.cut(*house, env.settings.rateAuctionCut) : 0);
        if (!me.state.canAfford(cut))
            return;
        AuctionSettlement settlement;
        settlement.expected = a;
        if (a.bidder)
            postOffice.prepareAuctionMail(settlement, a.bidder, a, AuctionMail.cancelledToBidder, a.bid, No.withItem);
        postOffice.prepareAuctionMail(settlement, a.owner, a, AuctionMail.cancelled, 0, Yes.withItem);
        if (!commitAuctionPayment(settlement, cut, AuctionAction.removed))
            return sendAuctionResult(0, AuctionAction.removed, AuctionError.database); // bid on meanwhile
        if (a.bidder)
            directory.deliverTo(a.bidder, removedNotification(a));
        postOffice.auctionMailCommitted(settlement);
        sendAuctionResult(a.id, AuctionAction.removed, AuctionError.ok);
    }

    private bool commitAuctionPayment(ref AuctionSettlement settlement, Copper cost, AuctionAction action)
    {
        import dmangos.mysql : DatabaseException, TransactionLost;

        settlement.payment = InventorySettlement(me.state.lowGuid, (me.state.money - cost).amount,
            me.state.values[PLAYER_BYTES_2]);
        me.flushInventory();
        try
        {
            if (!postOffice.commitAuction(settlement))
                return false;
        }
        catch (TransactionLost error)
        {
            settlementUncertain();
            throw error;
        }
        catch (DatabaseException error)
        {
            sendAuctionResult(0, action, AuctionError.database);
            throw error;
        }
        me.state.pay(cost);
        me.flushPlayerChanges();
        return true;
    }

    /// The auctions' lines from `listFrom` on (50 at most): the count shown, the lines, and the total.
    void sendAuctionList(AuctionList list, const(AuctionRecord)[] auctions,
        uint listFrom)
    {
        const(AuctionRecord)[] shown;
        foreach (i, ref a; auctions)
            if (i >= listFrom && shown.length < auctionPageSize)
                shown ~= a;
        me.deliver(auctionListResult(list, shown, cast(uint) auctions.length, env.unixTime, &suffixFactorOf));
    }

    /// An auctioned item's suffix factor: its template's, for a random suffix ("of the Tiger"); else 0 (as mail).
    private uint suffixFactorOf(const ref AuctionRecord a)
    {
        const proto = a.itemEntry in env.worldData.items;
        return proto is null || a.randomPropertyId >= 0 ? 0 : env.worldData.suffixFactor(*proto);
    }

    /// The list of the player's own auctions.
    @Handles(Opcode.CMSG_AUCTION_LIST_OWNER_ITEMS, WorldState.inWorld)
    void handleAuctionListOwnerItems(const ClientAuctionListOwnerItems request)
    {
        const house = auctionHouseOf(request.auctioneer);
        const listFrom = request.listFrom;
        if (house is null)
            return;
        AuctionRecord[] mine;
        foreach (ref a; linkedAuctions(house.houseId))
            if (a.owner == me.state.lowGuid)
                mine ~= a;
        sendAuctionList(AuctionList.owner, mine, listFrom);
    }

    /// 3.3.5a: the sold auctions whose money is on its way, asked for with the player's own (none: see the packet).
    @Handles(Opcode.CMSG_AUCTION_LIST_PENDING_SALES, WorldState.inWorld)
    void handleAuctionListPendingSales(const ClientGuid request)
    {
        if (auctionHouseOf(request.guid) !is null)
            me.deliver(auctionPendingSales());
    }

    /// The auctions this player bid on (the outbid ones asked for first).
    @Handles(Opcode.CMSG_AUCTION_LIST_BIDDER_ITEMS, WorldState.inWorld)
    void handleAuctionListBidderItems(const ClientAuctionListBidderItems request)
    {
        const house = auctionHouseOf(request.auctioneer);
        const listFrom = request.listFrom, outbid = request.outbid;
        if (house is null)
            return;
        AuctionRecord[] wanted, mine;
        foreach (ref a; linkedAuctions(house.houseId))
        {
            if (outbid.canFind(a.id))
                wanted ~= a;
            if (a.bidder == me.state.lowGuid)
                mine ~= a;
        }
        // After the outbid ones: all of those are shown, then the page of bids.
        const(AuctionRecord)[] shown = wanted;
        uint total = cast(uint) shown.length;
        foreach (i, ref a; mine)
        {
            if (shown.length < auctionPageSize && total >= listFrom)
                shown ~= a;
            ++total;
        }
        me.deliver(auctionListResult(AuctionList.bidder, shown, total, env.unixTime, &suffixFactorOf));
    }

    /// The search.
    @Handles(Opcode.CMSG_AUCTION_LIST_ITEMS, WorldState.inWorld)
    void handleAuctionListItems(const ClientAuctionListItems request)
    {
        enum uint invTypeChest = 5, invTypeRobe = 20, any = uint.max;
        const house = auctionHouseOf(request.auctioneer);
        const listFrom = request.listFrom, name = request.name.toLower;
        const levelMin = request.levelMin, levelMax = request.levelMax;
        const slot = request.slot, itemClass = request.itemClass, subClass = request.subClass, quality = request.quality;
        const usable = request.usable;
        if (house is null)
            return;
        AuctionRecord[] found;
        foreach (ref a; linkedAuctions(house.houseId))
        {
            const proto = a.itemEntry in env.worldData.items;
            if (proto is null)
                continue;
            if (itemClass != any && proto.itemClass != itemClass)
                continue;
            if (subClass != any && proto.subClass != subClass)
                continue;
            if (slot != any && proto.inventoryType != slot && (slot != invTypeChest || proto.inventoryType != invTypeRobe))
                continue;
            if (quality != any && proto.details.quality < quality)
                continue;
            if ((levelMin && proto.requiredLevel < levelMin) || (levelMax && proto.requiredLevel > levelMax))
                continue;
            if (usable && (!character.canUseItem(a.itemEntry) || knowsRecipe(*proto)))
                continue;
            if (name.length && !proto.details.name.toLower.canFind(name))
                continue;
            found ~= a;
        }
        static if (isTbc)
            sortAuctions(found, request.sort);
        sendAuctionList(AuctionList.search, found, listFrom);
    }

    /// Whether the player knows what recipe `proto` teaches already (not "usable": there is nothing to learn).
    private bool knowsRecipe(const ref ItemTemplate proto)
    {
        import dmangos.world.spells.ids : SpellEffect;

        enum uint triggerLearnt = 6; // the item's spell is the one its "Learning" spell (483) teaches, from 2.0 on
        if (proto.itemClass != ItemClass.recipe)
            return false;
        foreach (ref of; proto.details.spells)
        {
            if (of.id && of.trigger == triggerLearnt)
                return me.state.hasSpell(of.id);
            if (const spell = env.worldData.spells.spell(of.id))
                foreach (i, effect; spell.effect)
                    if (effect == SpellEffect.learnSpell && spell.triggerSpell[i])
                        return me.state.hasSpell(spell.triggerSpell[i]);
        }
        return false;
    }

    static if (isTbc)
    /// Puts what a search found into the order of the client's columns, the first the most weighty.
    private void sortAuctions(AuctionRecord[] found, const(AuctionSort)[] columns)
    {
        import std.algorithm.comparison : cmp;
        import std.algorithm.sorting : sort;
        import std.algorithm.mutation : SwapStrategy;

        string[uint] sellers;
        foreach (ref column; columns)
            if (column.by == AuctionColumn.seller)
                foreach (ref a; found)
                    if (a.owner !in sellers)
                    {
                        const named = env.worldDatabase.nameInfo(a.owner);
                        sellers[a.owner] = named.isNull ? null : named.get.name;
                    }
        int compare(const ref AuctionRecord a, const ref AuctionRecord b)
        {
            foreach (ref column; columns)
                if (const way = column.by == AuctionColumn.seller ? cmp(sellers[a.owner], sellers[b.owner])
                        : compareAuctions(column.by, a, b, *(a.itemEntry in env.worldData.items),
                            *(b.itemEntry in env.worldData.items), me.state.lowGuid))
                    return column.reversed ? -way : way;
            return 0;
        }
        if (columns.length)
            found.sort!((ref a, ref b) => compare(a, b) < 0, SwapStrategy.stable);
    }
}

static if (isTbc)
/**
 * How `a` (an item `itemA`) and `b` stand to each other in column `by` of `viewer`'s search: below 0 if `a` comes first,
 * 0 if they are equal there. The client's own order of a page (baaronz/decomp, `CheckSortCriteria`): best quality first, the
 * viewer's own bids first, no level counting as level 1, names without case.
 */
private int compareAuctions(AuctionColumn by, const ref AuctionRecord a, const ref AuctionRecord b,
    const ref ItemTemplate itemA, const ref ItemTemplate itemB, uint viewer)
{
    import std.algorithm.comparison : max;
    import std.uni : icmp;

    static int order(T)(T x, T y)
    {
        return (x > y) - (x < y);
    }

    uint status(const ref AuctionRecord of)
    {
        return !of.bidder ? 0 : of.bidder == viewer ? 2 : 1;
    }

    switch (by)
    {
    case AuctionColumn.level: return order(max(itemA.requiredLevel, 1), max(itemB.requiredLevel, 1));
    case AuctionColumn.quality: return order(itemB.details.quality, itemA.details.quality);
    case AuctionColumn.buyoutThenBid:
        const byBuyout = order(a.buyoutOrPrice, b.buyoutOrPrice);
        return byBuyout ? byBuyout : order(a.price, b.price);
    case AuctionColumn.duration: return order(a.expireTime, b.expireTime);
    case AuctionColumn.status: return order(status(b), status(a));
    case AuctionColumn.name: return icmp(itemA.details.name, itemB.details.name);
    case AuctionColumn.minimumBidBuyout: return order(a.buyoutOrPrice, b.buyoutOrPrice);
    case AuctionColumn.bid: return order(a.price, b.price);
    case AuctionColumn.quantity: return order(a.itemCount, b.itemCount);
    case AuctionColumn.buyout: return order(a.buyout, b.buyout);
    default: return 0;
    }
}

/// A new listing in the ordinary auction table, from an item that is outside the seller's bags.
package AuctionRecord auctionListing(uint id, uint house, uint owner, const ref ItemRecord item, uint startBid,
    uint buyout, long expires, uint deposit)
{
    AuctionRecord auction;
    auction.id = id;
    auction.houseId = house;
    auction.itemGuid = item.guid;
    auction.itemEntry = item.entry;
    auction.itemCount = item.count;
    auction.randomPropertyId = item.randomPropertyId;
    auction.owner = owner;
    auction.startBid = startBid;
    auction.buyout = buyout;
    auction.expireTime = expires;
    auction.deposit = deposit;
    return auction;
}

/// The seller sees an ordinary bid from a player or from the auction bot.
package void announceAuctionBid(GroupDirectory directory,
    const ref AuctionRecord auction)
{
    directory.deliverTo(auction.owner, ownerNotification(auction, sold: false));
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

/**
 * Anduin puts his sword up; Jaina finds it and bids, Varian outbids her (her money comes back by
 * mail) and buys it out: he gets the sword by mail, Anduin the price and his deposit less the cut.
 * Another auction nobody bids on goes back to its seller when its time is up.
 */
unittest
{
    import core.time : MonoTime, seconds;
    import std.algorithm.iteration : filter;
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.dbc : buildDbc;
    import dmangos.clientversion : isTbc;
    import dmangos.protocol.auction : AuctionSellStack;
    import dmangos.world.social.auctionhouse;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.creatures.npchandlers : NpcFlag;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.protocol.opcodes;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    // Every house: 15% deposit, 5% cut.
    uint[] house(uint id)
    {
        auto row = new uint[auctionHouseFormat.length];
        row[0] = id;
        row[2] = 15;
        row[3] = 5;
        return row;
    }
    context.editClientData.auctionHouses = typeof(context.editClientData.auctionHouses).parse(buildDbc(auctionHouseFormat,
        [house(1), house(6), house(7)]), "AuctionHouse.dbc");
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8949.5f, -132, 83.53f));
    auto varian = loggedIn(context, db, 9, "Varian", Position(-8949.5f, -133, 83.53f));
    auto keeper = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    keeper.values.addFlags!UNIT_NPC_FLAGS(NpcFlag.auctioneer);
    auto seller = cast(PlayerState) anduin.session.state, first = cast(PlayerState) jaina.session.state,
        second = cast(PlayerState) varian.session.state;
    seller.receive(Copper(1000));
    anduin.session.character.storeLoot(itemSword, 1, 0, No.sendError);
    jaina.session.character.storeLoot(itemJerky, 1, 0, No.sendError);
    first.receive(Copper(1000));
    second.receive(Copper(1000));
    foreach (c; [&anduin, &jaina, &varian])
        c.read();

    // The window opens on the auctioneer's house.
    ByteWriter hello;
    hello.put(keeper.guid);
    anduin.write(Opcode.MSG_AUCTION_HELLO, hello.data);
    assert(opcodesOf(anduin.read()) == [Opcode.MSG_AUCTION_HELLO]);

    // At 15%, the 7-copper sword costs 4 copper for 8 hours in Vanilla, or 6 for 24 hours in TBC.
    import dmangos.world.character.inventory : Item;

    enum uint swordMinutes = (isTbc ? 24 : 8) * 60, swordDeposit = isTbc ? 6 : 4;
    enum uint jerkyMinutes = (isTbc ? 12 : 2) * 60;

    ClientAuctionSellItem listing(Item item, uint bid, uint buyout, uint minutes)
    {
        ClientAuctionSellItem request;
        request.auctioneer = keeper.guid;
        static if (isWotlk)
            request.stacks = [AuctionSellStack(item.fullGuid, item.count)];
        else
            request.itemGuid = item.fullGuid;
        request.bid = bid;
        request.buyout = buyout;
        request.minutes = minutes;
        return request;
    }

    Item sword;
    foreach (item; seller.inventory.all())
        if (item.entry == itemSword)
            sword = item;
    assert(sword !is null);
    const sell = listing(sword, 100, 500, swordMinutes);
    import dmangos.world.cluster.fencing : FencedDatabase;

    context.database = new FencedDatabase(db, () => false);
    anduin.write(Opcode.CMSG_AUCTION_SELL_ITEM, sell);
    assert(seller.inventory.byGuid(sword.fullGuid) is sword && seller.money == Copper(1000));
    assert(db.loadAuctions(0).length == 0 && db.itemOwners[sword.guid] == seller.lowGuid);
    anduin.read();
    context.database = db;
    anduin.write(Opcode.CMSG_AUCTION_SELL_ITEM, sell);
    assert(seller.inventory.count(itemSword) == 0 && seller.money == Copper(1000 - swordDeposit), "up, the deposit paid");
    const auctions = db.loadAuctions(0);
    assert(auctions.length == 1 && auctions[0].itemEntry == itemSword && auctions[0].deposit == swordDeposit);
    assert(auctions[0].expireTime == context.unixTime + swordMinutes * 60);
    assert(sword.guid !in db.itemOwners && sword.guid in db.looseItems && auctions[0].owner == seller.lowGuid);
    assert(db.moneySaves[seller.lowGuid][0] == 1000 - swordDeposit);
    const id = auctions[0].id;

    // Jaina's search finds it.
    ByteWriter search;
    search.put(keeper.guid);
    search.put(0u);
    search.putCString("");
    search.put(ubyte(0));
    search.put(ubyte(0));
    foreach (_; 0 .. 4)
        search.put(uint.max);
    search.put(ubyte(0));
    static if (isTbc)
        foreach (ubyte field; [0, 1, 8, 1]) // not the whole house; one column, the bids', the highest first
            search.put(field);
    jaina.read();
    jaina.write(Opcode.CMSG_AUCTION_LIST_ITEMS, search.data);
    auto got = jaina.read();
    assert(got.length == 1 && got[0].opcode == Opcode.SMSG_AUCTION_LIST_RESULT);
    auto r = ByteReader(got[0].body_);
    assert(r.read!uint == 1 && r.read!uint == id && r.read!uint == itemSword);

    ubyte[] bid(uint price)
    {
        ByteWriter w;
        w.put(keeper.guid);
        w.put(id);
        w.put(price);
        return w.data.dup;
    }

    // Anduin may not bid on his own; Jaina bids 100.
    anduin.write(Opcode.CMSG_AUCTION_PLACE_BID, bid(150));
    jaina.write(Opcode.CMSG_AUCTION_PLACE_BID, bid(100));
    assert(first.money == Copper(900) && db.auctionById(id).get.bidder == first.data.guid);
    assert(db.moneySaves[first.lowGuid][0] == 900);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_AUCTION_OWNER_NOTIFICATION), "the seller hears of the bid");
    // Varian's 104 is not 5% more; 200 is, and Jaina's 100 comes back by mail.
    varian.write(Opcode.CMSG_AUCTION_PLACE_BID, bid(104));
    assert(second.money == Copper(1000));
    varian.write(Opcode.CMSG_AUCTION_PLACE_BID, bid(200));
    assert(second.money == Copper(800) && db.auctionById(id).get.bid == 200);
    assert(db.moneySaves[second.lowGuid][0] == 800);
    assert(db.loadMail(first.data.guid).canFind!(m => m.money == 100 && m.messageType == 2
        && m.subject == auctionMailSubject(db.auctionById(id).get, AuctionMail.outbidded)));
    // Then he buys it out at 500, paying the 300 more.
    context.database = new FencedDatabase(db, () => false);
    varian.write(Opcode.CMSG_AUCTION_PLACE_BID, bid(500));
    assert(second.money == Copper(800) && db.moneySaves[second.lowGuid][0] == 800);
    assert(db.auctionById(id).get.bid == 200 && db.loadMail(second.lowGuid).length == 0
        && db.loadMail(seller.lowGuid).length == 0 && sword.guid in db.looseItems);
    context.database = db;
    varian.write(Opcode.CMSG_AUCTION_PLACE_BID, bid(500));
    assert(second.money == Copper(500) && db.auctionById(id).isNull, "bought out");
    assert(db.moneySaves[second.lowGuid][0] == 500);
    const soldAt = context.unixTime;
    assert(db.loadMail(second.data.guid).canFind!(m => m.items.length && m.items[0].entry == itemSword
        && m.deliverTime == soldAt), "the buyer receives the sword immediately");
    assert(db.loadMail(seller.data.guid).canFind!(m => m.money == 500 + swordDeposit - 25
        && m.deliverTime == soldAt + (isTbc ? 3600 : 0)), "the seller receives the proceeds");
    jaina.write(Opcode.CMSG_AUCTION_PLACE_BID, bid(500));
    assert(first.money == Copper(900) && db.loadMail(second.lowGuid).length == 1 && db.loadMail(seller.lowGuid).length == 1);

    // Jaina's jerky for the shortest listing: nobody bids, and it comes back.
    Item jerky;
    foreach (item; first.inventory.all())
        if (item.entry == itemJerky)
            jerky = item;
    jaina.write(Opcode.CMSG_AUCTION_SELL_ITEM, listing(jerky, 10, 0, jerkyMinutes));
    assert(db.loadAuctions(0).length == 1);

    // Cancel a second auction after a bid: the transaction returns both escrow and the placed bid.
    anduin.session.character.storeLoot(itemSword, 1, 0, No.sendError);
    auto replacement = seller.inventory.all().filter!(item => item.entry == itemSword).front;
    anduin.write(Opcode.CMSG_AUCTION_SELL_ITEM, listing(replacement, 100, 500, swordMinutes));
    const cancelAuction = db.loadAuctions(0)[$ - 1];
    ByteWriter offer;
    offer.put(keeper.guid);
    offer.put(cancelAuction.id);
    offer.put(200u);
    varian.write(Opcode.CMSG_AUCTION_PLACE_BID, offer.data);
    ByteWriter cancel;
    cancel.put(keeper.guid);
    cancel.put(cancelAuction.id);
    anduin.write(Opcode.CMSG_AUCTION_REMOVE_ITEM, cancel.data);
    assert(db.auctionById(cancelAuction.id).isNull && db.moneySaves[seller.lowGuid][0] == 1000 - 2 * swordDeposit - 10);
    assert(db.loadMail(seller.lowGuid).canFind!(m => m.items.length && m.items[0].guid == replacement.guid));
    assert(db.loadMail(second.lowGuid).canFind!(m => m.money == 200
        && m.subject == auctionMailSubject(cancelAuction, AuctionMail.cancelledToBidder)));

    now += (jerkyMinutes * 60 + 61).seconds;
    context.update(now);
    assert(db.loadAuctions(0).length == 0 && db.loadMail(first.data.guid).canFind!(m => m.items.length && m.items[0].entry == itemJerky),
        "expired: back by mail");
}
