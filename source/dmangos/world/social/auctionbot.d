/**
 * Configured stock and bids for the 1.12.1 auction houses. The realm's post office runs the bot on the same
 * node that settles expired auctions. Ordinary auction rows and mail carry the results of its actions.
 */
module dmangos.world.social.auctionbot;

import core.time : MonoTime, seconds;
import dmangos.world.character.inventory : Item, bindQuestItem, bindWhenPickedUp;
import dmangos.world.core.config : AuctionBotConfig, AuctionBotStock;
import dmangos.world.core.defines : ItemClass;
import dmangos.world.core.idsource : IdSource;
import dmangos.world.core.money : Copper;
import dmangos.world.core.worldenvironment : WorldEnvironment;
import dmangos.world.data.database : AuctionDelivery, AuctionSettlement, MailRecord;
import dmangos.world.data.worlddata : ItemTemplate;
import dmangos.world.social.auctionhandlers : announceAuctionBid, auctionListing;
import dmangos.world.social.auctionhouse : AuctionHouseEntry, AuctionMail, AuctionRecord, auctionDeposit, auctionDuration;
import dmangos.world.social.group : GroupDirectory;
import dmangos.world.social.postoffice : PostOffice;
import std.typecons : No;

/// See the module documentation.
final class AuctionBot
{
    private WorldEnvironment env;
    private IdSource ids;
    private GroupDirectory players;
    private PostOffice postOffice;
    private MonoTime nextScan;
    private size_t firstHouse;
    private size_t[uint] stockCursor;

    this(WorldEnvironment env, IdSource ids, GroupDirectory players, PostOffice postOffice)
    {
        this.env = env;
        this.ids = ids;
        this.players = players;
        this.postOffice = postOffice;
    }

    /**
     * Whether `character` is the bot's. Auction mail to it is not sent: the gold and items the server gave the bot
     * would otherwise pile up in a mailbox anyone logged in as it could empty.
     */
    bool owns(uint character)
    {
        const settings = env.settings.auctionBot;
        return settings.enabled && character && character == settings.character;
    }

    /// Runs on the realm's auction settlement node.
    void update(MonoTime now)
    {
        import dmangos.log : warning;

        const settings = env.settings.auctionBot;
        if (!settings.enabled || !env.canWrite() || (nextScan != MonoTime.init && now < nextScan))
            return;
        nextScan = now + settings.interval.seconds;
        const account = env.worldDatabase.characterRaceAccount(settings.character)[1];
        if (!account)
        {
            warning!"auction bot: configured character %s does not exist"(settings.character);
            return;
        }

        const sharedHouse = env.settings.allowTwoSideInteractionAuction;
        const houses = sharedHouse ? [1u] : settings.houses;
        uint budget = settings.bidBudget, bids = settings.bidsPerScan;
        foreach (offset; 0 .. houses.length)
        {
            const houseId = houses[(firstHouse + offset) % houses.length];
            const house = env.clientData.auctionHouses.lookup(houseId);
            if (house is null)
                continue;
            const auctions = env.worldDatabase.loadAuctions(houseId);
            restock(settings, *house, auctions);
            placeBids(settings, account, auctions, budget, bids);
        }
        ++firstHouse;
    }

    private struct Lot
    {
        AuctionBotStock stock;
        const(ItemTemplate)* proto;
    }

    private void restock(const ref AuctionBotConfig settings, const ref AuctionHouseEntry house,
        const(AuctionRecord)[] auctions)
    {
        import std.algorithm.comparison : min;

        size_t active;
        foreach (ref auction; auctions)
            if (auction.owner == settings.character)
                ++active;
        if (active >= settings.listingsPerHouse || !settings.newListingsPerHouse)
            return;
        Lot[] supply;
        foreach (stock; settings.stock)
            if (stock.startBid)
                if (auto proto = stock.item in env.worldData.items)
                    if (canStock(*proto, stock.count))
                        supply ~= Lot(stock, proto);
        if (!supply.length)
            return;
        const target = min(settings.listingsPerHouse - active, settings.newListingsPerHouse);
        auto cursor = &stockCursor.require(house.houseId, size_t(0));
        foreach (_; 0 .. target)
        {
            auto lot = supply[*cursor % supply.length];
            ++*cursor;
            postListing(settings.character, house, lot, settings.hours * 60 * 60);
        }
    }

    private static bool canStock(const ref ItemTemplate proto, uint count)
    {
        enum itemFlagConjured = 0x2; // The same restriction as the player auction handler.
        return count && count <= (proto.stackable ? proto.stackable : 1)
            && proto.bonding != bindWhenPickedUp && proto.bonding != bindQuestItem && proto.itemClass != ItemClass.quest
            && !(proto.flags & itemFlagConjured) && !proto.duration && !proto.randomProperty && !proto.randomSuffix;
    }

    private void postListing(uint seller, const ref AuctionHouseEntry house, const ref Lot lot, uint seconds)
    {
        const rates = env.settings.auctionRates;
        const duration = auctionDuration(seconds, rates);
        if (!duration)
            return;
        auto item = new Item(ids.nextItemGuid(), lot.proto, ids.playerGuid(seller));
        item.count = lot.stock.count;
        const record = item.record;
        const deposit = auctionDeposit(house, seconds, lot.proto.details.sellPrice, item.count, rates);
        const listing = auctionListing(ids.nextMailId(), house.houseId, seller, record, lot.stock.startBid,
            lot.stock.buyout, env.unixTime + duration, deposit);
        env.worldDatabase.postAuctionLot(listing, record);
    }

    private void placeBids(const ref AuctionBotConfig settings, uint account, const(AuctionRecord)[] auctions,
        ref uint budget, ref uint bids)
    {
        if (!budget || !bids)
            return;
        uint[uint] unitLimits;
        foreach (stock; settings.stock)
            if (stock.maxBidPerUnit)
                unitLimits[stock.item] = stock.maxBidPerUnit;
        foreach (ref auction; auctions)
        {
            if (!budget || !bids)
                return;
            if (auction.owner == settings.character || auction.bidder == settings.character
                || auction.expireTime <= env.unixTime)
                continue;
            const limit = ulong(unitLimits.get(auction.itemEntry, 0)) * auction.itemCount;
            const price = auction.minimumBid;
            if (!price || price > limit || price > budget || price > Copper.max.amount
                || (auction.buyout && price >= auction.buyout))
                continue;
            const sellerAccount = env.worldDatabase.characterRaceAccount(auction.owner)[1];
            if (!sellerAccount || sellerAccount == account)
                continue;
            if (placeBid(auction, settings.character, cast(uint) price))
            {
                budget -= cast(uint) price;
                --bids;
            }
        }
    }

    private bool placeBid(const ref AuctionRecord old, uint bidder, uint price)
    {
        AuctionSettlement settlement = {expected: old, nextBidder: bidder, nextBid: price};
        if (old.bidder)
            postOffice.prepareAuctionMail(settlement, old.bidder, old, AuctionMail.outbidded, old.bid, No.withItem);
        if (!postOffice.commitAuction(settlement))
            return false;
        AuctionRecord latest = old;
        latest.bidder = bidder;
        latest.bid = price;
        if (old.bidder)
            postOffice.outbidRefundCommitted(old.bidder, latest);
        postOffice.auctionMailCommitted(settlement);
        announceAuctionBid(players, latest);
        return true;
    }
}

unittest
{
    import std.algorithm.searching : canFind;
    import std.format : format;
    import std.json : parseJSON;
    import dmangos.clientversion : isTbc;
    import dmangos.dbc : buildDbc;
    import dmangos.json : fromJson;
    import dmangos.world.character.player : CharacterData;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.social.auctionhouse : AuctionMail, auctionHouseFormat, auctionMailSubject;
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;
    import dmangos.world.tests.testdata : itemSword;

    static if (!isTbc)
    {
        auto db = newDatabase();
        auto world = newCreationContext(db);
        auto now = MonoTime.currTime;
        world.clock = () => now;
        auto house = new uint[auctionHouseFormat.length];
        house[0] = 1;
        house[2] = 5;
        house[3] = 5;
        world.editClientData.auctionHouses = typeof(world.editClientData.auctionHouses).parse(buildDbc(auctionHouseFormat, [house]),
            "AuctionHouse.dbc");
        enum bot = 7u, seller = 8u, previous = 9u, alt = 10u;
        foreach (id; [bot, seller, previous, alt])
        {
            CharacterData character;
            character.guid = id;
            character.account = id == alt ? bot : id;
            db.loadable[id] = character;
        }
        world.worldData.items.edit(itemSword).details.sellPrice = 100;
        const proto = &world.worldData.items[itemSword];
        AuctionRecord playerAuction(uint owner, uint start, uint buyout, uint bidder = 0, uint bid = 0)
        {
            auto item = new Item(world.nextItemGuid(), proto, owner);
            auto record = item.record;
            auto auction = auctionListing(world.nextMailId(), 1, owner, record, start, buyout, world.unixTime + 40, 5);
            auction.bidder = bidder;
            auction.bid = bid;
            assert(db.postAuctionLot(auction, record));
            return auction;
        }
        const offered = playerAuction(seller, 50, 0, previous, 100);
        const overBudget = playerAuction(seller, 45, 0);
        const onlyBuyout = playerAuction(seller, 25, 25);
        const ownAccount = playerAuction(alt, 25, 0);
        world.postOffice.update(now);
        assert(db.loadAuctions(1).length == 4 && db.auctionById(offered.id).get.bidder == previous);

        auto config = fromJson!WorldConfig(parseJSON(format!`{"auction_bot": {
            "enabled": true, "character": %s, "interval_seconds": 10, "listings_per_house": 2,
            "new_listings_per_house_per_scan": 1, "bid_budget_copper": 130,
            "stock": [{"item": %s, "start_bid": 200, "buyout": 300, "max_bid_per_unit": 120}]
        }}`(bot, itemSword)));
        config.validate();
        world.config.auctionBot = config.auctionBot;
        world.postOffice.update(now);
        const listings = db.loadAuctions(1);
        assert(listings.length == 5 && listings[$ - 1].owner == bot);
        const generated = listings[$ - 1];
        assert(generated.itemEntry == itemSword && generated.deposit == 20
            && generated.expireTime == world.unixTime + 8 * 60 * 60);
        assert(db.looseItem(generated.itemGuid).get.entry == itemSword);
        assert(db.auctionById(offered.id).get.bidder == bot && db.auctionById(offered.id).get.bid == 105);
        assert(db.auctionById(overBudget.id).get.bidder == 0);
        assert(db.auctionById(onlyBuyout.id).get.bidder == 0 && db.auctionById(ownAccount.id).get.bidder == 0);
        const refund = db.loadMail(previous);
        assert(refund.length == 1 && refund[0].money == 100
            && refund[0].subject == auctionMailSubject(offered, AuctionMail.outbidded));
        MailRecord staleRefund = refund[0].dup;
        staleRefund.id = world.nextMailId();
        const AuctionSettlement stale =
            {expected: offered, nextBidder: alt, nextBid: 110, deliveries: [AuctionDelivery(staleRefund)]};
        assert(!db.settleAuction("stale auction bid", stale, () => true) && db.mailById(staleRefund.id).isNull);

        world.postOffice.update(now + 9.seconds);
        assert(db.loadAuctions(1).length == 5);
        now += 10.seconds;
        world.postOffice.update(now);
        assert(db.loadAuctions(1).length == 6 && db.auctionById(generated.id).get.bidder == 0);
        assert(db.auctionById(overBudget.id).get.bidder == bot, "the next scan has a new bid budget");
        now += 51.seconds;
        world.postOffice.update(now);
        assert(db.loadAuctions(1).length == 2, "the normal auction settlement runs and the bot respects its listing cap");
        assert(db.loadMail(bot).length == 0 && db.looseItem(offered.itemGuid).isNull,
            "what the bot wins is not mailed to it: the item is gone");
        assert(db.loadMail(seller).canFind!(m => m.money == 105 + 5 - 5
            && m.subject == auctionMailSubject(offered, AuctionMail.successful)));
    }
}
