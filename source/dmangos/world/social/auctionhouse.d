/**
 * Auction houses: what an auction is, the house an
 * auctioneer belongs to, deposits, cuts and bid increments, and the auction's line in the lists.
 *
 * The `auction` table is the auctions' one place (with their items in `item_instance`, as mail
 * keeps its items): every node of a cluster reads it for its players' searches, and changes rows
 * only when they are still as it saw them (a bid where the bid was, a removal where the bid was),
 * so that two nodes cannot both sell one auction. Expired auctions are settled by one node, the
 * coordinator (or the lone server). `dmangos.world.social.auctionhandlers` is the session's side.
 */
module dmangos.world.social.auctionhouse;

import dmangos.clientversion : isTbc;
public import dmangos.protocol.auction : AuctionError, AuctionAction;


/// The shortest auction: 2 hours; an auction lasts 1, 4 or 12 times as long. 2.4.3's: 12 hours, 1, 2 or 4 times
/// (CMaNGOS-tbc `MIN_AUCTION_TIME`).
enum uint minAuctionTime = (isTbc ? 12 : 2) * 60 * 60;
/// ditto: the lengths an auction may have, in `minAuctionTime`s
enum uint[3] auctionLengths = isTbc ? [1, 2, 4] : [1, 4, 12];

/// Auctions on one page of the client's list.
enum uint auctionPageSize = 50;

/// What an auction mail's subject says happened.
enum AuctionMail : uint
{
    outbidded = 0,
    won = 1,
    successful = 2,
    expired = 3,
    cancelledToBidder = 4,
    cancelled = 5,
}

/// An `AuctionHouse.dbc` row.
struct AuctionHouseEntry
{
    uint houseId;
    uint faction;
    uint depositPercent;
    uint cutPercent;
}

enum auctionHouseFormat = isTbc ? "niiixxxxxxxxxxxxxxxxx" : "niiixxxxxxxxx"; ///

/// An `auction` row.
struct AuctionRecord
{
    uint id;
    uint houseId;
    uint itemGuid;
    uint itemEntry;
    uint itemCount;
    int randomPropertyId;
    uint owner;        /// the seller's character guid
    uint buyout;       /// 0: none
    long expireTime;   /// Unix time
    uint bidder;       /// 0: no bid yet
    uint bid;
    uint startBid;
    uint deposit;
    string enchantments; /// Item-instance enchantments, loaded with the auction listings.

    /// The item's enchantment fields, as `enchantments` keeps them
    /// (`dmangos.world.character.inventory.savedEnchantments`).
    int[] enchantmentFields() const pure @safe
    {
        import dmangos.world.character.inventory : savedEnchantments;

        return savedEnchantments(enchantments);
    }

    /// The least a new bid adds (none before the first): 5% of the bid, rounded down to 5 copper below 1 silver and to
    /// two significant digits above, and 1 copper at least (measured on retail by CMaNGOS, classic 91df1d54).
    uint outBid() const pure nothrow @nogc @safe
    {
        if (!bid)
            return 0;
        const share = bid / 20;
        uint step = 5;
        if (share >= 100)
            for (step = 1; share / step >= 100; step *= 10) {}
        const rounded = share - share % step;
        return rounded ? rounded : 1;
    }

    /// What it goes for now: the highest bid, or the start bid before the first.
    uint price() const pure nothrow @nogc @safe
    {
        return bid ? bid : startBid;
    }

    /// Its buyout, or what it goes for now if it has none.
    uint buyoutOrPrice() const pure nothrow @nogc @safe
    {
        return buyout ? buyout : price;
    }

    /// The minimum accepted without buying out. Use a wide sum for items near the price cap.
    ulong minimumBid() const pure nothrow @nogc @safe
    {
        import std.algorithm.comparison : max;

        return max(startBid, ulong(bid) + outBid);
    }

    /// The house's share of the bid: its `cutPercent`, times the server's cut rate (`AuctionRates.cut`).
    uint cut(const ref AuctionHouseEntry house, float rate = 1) const pure nothrow @nogc @safe
    {
        return cast(uint)(house.cutPercent * cast(ulong) bid * rate / 100.0f);
    }
}

/**
 * The server's own rates over the houses' (`AuctionHouse.dbc`'s) percentages, as CMaNGOS's `Rate.Auction.Deposit`,
 * `Rate.Auction.Cut`, `Rate.Auction.Time` and `Auction.Deposit.Min`: 1, 1, 1 and none are the client's own numbers.
 */
struct AuctionRates
{
    float deposit = 1; /// the deposit, times this
    float cut = 1;     /// the cut, times this
    float time = 1;    /// how long an auction lasts, times this (the deposit is still the chosen duration's)
    uint depositMin;   /// the least deposit, in copper (before the deposit rate)
}

/**
 * The deposit: the house's percentage (`AuctionHouse.dbc`: 5 in the factions' houses, 25 in the goblins') of the
 * stack's sell price, "rounded first, and then multiplied" (WoWWiki "Auction House", 2006-10) by the two-hour spans
 * (1, 4 or 12 for 2, 8 or 24 hours); at least `rates.depositMin`, times `rates.deposit`. docs/FORMULAS.md, "Auction
 * houses" and "Auctions".
 */
uint auctionDeposit(const ref AuctionHouseEntry house, uint seconds, uint sellPrice, uint count,
    const AuctionRates rates = AuctionRates.init) pure nothrow @nogc @safe
{
    const base = cast(ulong) sellPrice * count * house.depositPercent / 100;
    // (2.4.3 counts 12-hour spans, three times the 1.12's two-hour rate each: CMaNGOS-tbc `GetAuctionDeposit`)
    ulong deposit = base * (seconds / minAuctionTime) * (isTbc ? 3 : 1);
    if (deposit < rates.depositMin)
        deposit = rates.depositMin;
    return cast(uint)(deposit * rates.deposit);
}

/// How long an auction put up for `seconds` lasts, by the time rate.
uint auctionDuration(uint seconds, const AuctionRates rates = AuctionRates.init) pure nothrow @nogc @safe
{
    return cast(uint)(seconds * rates.time);
}

/**
 * The auction house of an auctioneer of faction template `factionTemplate`: its side's, the Alliance's (Stormwind's,
 * 1) or the Horde's (Orgrimmar's, 6), or the goblins' neutral one (7); by the template's faction groups for others.
 * A side's cities share their listings since patch 1.9.0 (warcraft.wiki.gg "Auction House"; the cores' three houses);
 * their AuctionHouse.dbc rates are the same.
 */
uint auctionHouseFor(uint factionTemplate, uint factionGroupMask) pure nothrow @nogc @safe
{
    enum uint groupAlliance = 2, groupHorde = 4; // faction group masks
    switch (factionTemplate)
    {
    case 12: return 1;   // human
    case 29: return 6;   // orc, and generic for horde
    case 55: return 1;   // dwarf/gnome, and generic for alliance
    case 68: return 6;   // undead
    case 80: return 1;   // night elf
    case 104: return 6;  // trolls
    case 120: return 7;  // Booty Bay, neutral
    case 474: return 7;  // Gadgetzan, neutral
    case 534: return 1;  // Alliance generic
    case 855: return 7;  // Everlook, neutral
    default:
        if (factionGroupMask & groupAlliance)
            return 1;
        if (factionGroupMask & groupHorde)
            return 6;
        return 7;
    }
}

/// The linked house a listing of house `houseId` is shown at (`auctionHouseFor`): a city's, its side's.
uint linkedHouse(uint houseId) pure nothrow @nogc @safe
{
    return houseId >= 1 && houseId <= 3 ? 1 : houseId >= 4 && houseId <= 6 ? 6 : houseId;
}

/// The subject of an auction mail: `item:randomProperty:what`.
string auctionMailSubject(const ref AuctionRecord a, AuctionMail what)
{
    import std.format : format;

    return format!"%s:%s:%s"(a.itemEntry, a.randomPropertyId, cast(uint) what);
}

unittest
{
    const stormwind = AuctionHouseEntry(1, 12, 5, 5); // AuctionHouse.dbc: 5% deposit, 5% cut
    AuctionRecord a = {itemEntry: 2589, itemCount: 20, bid: 1000, buyout: 5000};
    assert(a.outBid == 50 && a.cut(stormwind) == 50);
    a.bid = 10;
    assert(a.outBid == 1, "a copper at least");
    a.bid = 0;
    assert(a.outBid == 0, "the first bid is the start bid");
    static immutable uint[2][] steps = [[99, 1], [199, 5], [1999, 95], [2000, 100], [12_345, 610], [987_654, 49_000]];
    foreach (step; steps)
    {
        a.bid = step[0];
        assert(a.outBid == step[1]);
    }
    // 5% of 260 is 13 copper. Vanilla charges it per 2 hours and TBC charges triple per 12 hours.
    enum linenDuration = (isTbc ? 24 : 8) * 60 * 60, longestDuration = (isTbc ? 48 : 24) * 60 * 60;
    assert(auctionDeposit(stormwind, linenDuration, 13, 20) == (isTbc ? 78 : 52));
    // One fish at 4 copper rounds down at the base rate. A stack of 20 pays at the longest duration.
    assert(auctionDeposit(stormwind, longestDuration, 4, 1) == 0
        && auctionDeposit(stormwind, longestDuration, 4, 20) == 48);
    assert(auctionHouseFor(12, 0) == 1 && auctionHouseFor(29, 0) == 6 && auctionHouseFor(120, 0) == 7);
    assert(auctionHouseFor(1, 2) == 1 && auctionHouseFor(2, 4) == 6 && auctionHouseFor(3, 0) == 7);
    // a side's cities share one house (patch 1.9.0)
    assert(auctionHouseFor(55, 0) == 1 && auctionHouseFor(80, 0) == 1 && auctionHouseFor(68, 0) == 6);
    assert(linkedHouse(3) == 1 && linkedHouse(4) == 6 && linkedHouse(7) == 7);
    assert(auctionMailSubject(a, AuctionMail.won) == "2589:0:1");

    // The server's rates: a doubled cut, a deposit at least 100 copper then halved, auctions half as long.
    const rates = AuctionRates(deposit: 0.5f, cut: 2, time: 0.5f, depositMin: 100);
    a.bid = 1000;
    assert(a.cut(stormwind, rates.cut) == 100);
    assert(auctionDeposit(stormwind, linenDuration, 13, 20, rates) == 50, "raised to the least, then halved");
    assert(auctionDeposit(stormwind, minAuctionTime, 1, 1, rates) == 50, "the least deposit, then halved");
    assert(auctionDuration(24 * 60 * 60, rates) == 12 * 60 * 60 && auctionDuration(7200) == 7200);
}
