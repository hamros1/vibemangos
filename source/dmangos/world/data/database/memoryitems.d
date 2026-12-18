/// Settlement operations for the in-memory character database used by tests.
module dmangos.world.data.database.memoryitems;

import std.algorithm.iteration : filter;
import std.array : array;
import dmangos.mysql : DatabaseException;
import dmangos.world.character.inventory : ItemRecord, ItemState;
import dmangos.world.data.database : AuctionSettlement, InventorySettlement, MailRecord;
import dmangos.world.social.auctionhouse : AuctionRecord;

package mixin template MemoryItemSettlements()
{
    private bool[string] itemSettlements;

    override bool settleTrade(string token, const ref InventorySettlement first, const ref InventorySettlement second,
        scope bool delegate() canWrite)
    {
        if (!canWrite())
            return false;
        if (token in itemSettlements)
            return true;
        foreach (side; [&first, &second])
            saveInventory(side.owner, side.money, side.playerBytes2,
                side.changes.filter!(c => c.state == ItemState.removed).array);
        foreach (side; [&first, &second])
            saveInventory(side.owner, side.money, side.playerBytes2,
                side.changes.filter!(c => c.state != ItemState.removed).array);
        itemSettlements[token] = true;
        return true;
    }

    override bool settleAuctionListing(string token, const ref InventorySettlement seller, const ref ItemRecord item,
        const ref AuctionRecord auction, scope bool delegate() canWrite)
    {
        if (!canWrite())
            return false;
        if (token in itemSettlements)
            return true;
        saveInventory(seller.owner, seller.money, seller.playerBytes2, seller.changes);
        saveLooseItem(item, seller.owner);
        insertAuction(auction);
        itemSettlements[token] = true;
        return true;
    }

    override bool settlePlayerMail(string token, const ref InventorySettlement sender, const ref MailRecord mail,
        string body, scope bool delegate() canWrite)
    {
        if (!canWrite())
            return false;
        if (token in itemSettlements)
            return true;
        saveInventory(sender.owner, sender.money, sender.playerBytes2, sender.changes);
        foreach (ref change; sender.changes)
            saveLooseItem(change.record, mail.receiver);
        if (mail.itemTextId)
            saveItemText(mail.itemTextId, body);
        sendMail(mail);
        itemSettlements[token] = true;
        return true;
    }

    bool settleAuction(string token, const ref AuctionSettlement settlement, scope bool delegate() canWrite)
    {
        if (!canWrite())
            return false;
        if (token in itemSettlements)
            return true;
        const ref old = settlement.expected;
        const bid = settlement.nextBid;
        auto current = old.id in auctions;
        if (current is null || current.bidder != old.bidder || current.bid != old.bid || current.itemGuid != old.itemGuid)
            return false;
        if (bid)
        {
            current.bidder = settlement.nextBidder;
            current.bid = bid;
        }
        else
        {
            if (settlement.itemRecipient && (old.itemGuid in looseItems) is null)
                throw new DatabaseException("the auction item is missing");
            auctions.remove(old.id);
            if (!settlement.itemRecipient)
                deleteLooseItem(old.itemGuid);
        }
        const ref payment = settlement.payment;
        if (payment.owner)
            saveInventory(payment.owner, payment.money, payment.playerBytes2, payment.changes);
        foreach (ref delivery; settlement.deliveries)
        {
            if (delivery.mail.itemTextId)
                saveItemText(delivery.mail.itemTextId, delivery.body);
            sendMail(delivery.mail);
        }
        itemSettlements[token] = true;
        return true;
    }
}

/// `WorldDatabase.markOfflineOf` in memory.
package mixin template MemoryOnlineMarks()
{
    void markOfflineOf(uint stream, uint realmId)
    {
        foreach (guid; online.keys)
        {
            const owner = characterOwners.get(guid, realmId << 16);
            if (owner == stream || owner == realmId << 16)
                online.remove(guid);
        }
    }
}

/// `ItemStore` in memory.
package mixin template MemoryItemStore()
{
    void saveGift(uint owner, uint item, uint entry, uint flags) { giftRows[item] = [entry, flags]; }
    bool loadGift(uint item, out uint entry, out uint flags)
    {
        if (auto g = item in giftRows)
        {
            entry = (*g)[0];
            flags = (*g)[1];
            return true;
        }
        return false;
    }
    void deleteGift(uint item) { giftRows.remove(item); }

    void saveInventory(uint owner, uint money, uint playerBytes2, const(ItemChange)[] changes)
    {
        foreach (change; changes)
            final switch (change.state)
            {
            case ItemState.new_, ItemState.changed:
                looseItems.remove(change.record.guid);
                itemRows[change.record.guid] = cast(ItemRecord) change.record;
                itemOwners[change.record.guid] = owner;
                break;
            case ItemState.removed:
                looseItems.remove(change.record.guid);
                itemRows.remove(change.record.guid);
                itemOwners.remove(change.record.guid);
                break;
            case ItemState.unchanged:
                break;
            }
        moneySaves[owner] = [money, playerBytes2];
        if (auto c = owner in characterRows)
        {
            c.money = money;
            c.playerBytes2 = playerBytes2;
        }
    }
    void deleteLooseItem(uint guid) { looseItems.remove(guid); itemRows.remove(guid); }
    void saveItemText(uint id, string text) { itemTexts[id] = text; }
    string itemText(uint id) { return itemTexts.get(id, null); }
    void saveLooseItem(const ref ItemRecord item, uint owner) { looseItems[item.guid] = item; itemRows[item.guid] = item; }
    Nullable!ItemRecord looseItem(uint guid)
    {
        if (auto item = guid in looseItems)
            return Nullable!ItemRecord(*item);
        return Nullable!ItemRecord.init;
    }
    uint[2][] loadItemLooks(uint player)
    {
        uint[2][] rows;
        foreach (item, entry; itemLooks.get(player, null))
            rows ~= [item, entry];
        return rows;
    }
    void saveItemLook(uint player, uint item, uint entry)
    {
        if (entry)
            itemLooks[player][item] = entry;
        else if (auto looks = player in itemLooks)
            (*looks).remove(item);
    }

    ItemRefundRecord loadItemRefund(uint item) { return itemRefunds.get(item, ItemRefundRecord.init); }

    void saveItemRefund(uint player, uint item, uint money, uint extendedCost, uint played)
    {
        itemRefunds[item] = ItemRefundRecord(player, money, extendedCost, played);
    }

    void deleteItemRefund(uint player, uint item) { itemRefunds.remove(item); }
}

/// `MailStore` in memory.
package mixin template MemoryMailStore()
{
    void sendMail(const ref MailRecord mail)
    {
        if (mail.id in mails) // as the database's primary key does
            throw new DatabaseException("duplicate mail id");
        mails[mail.id] = sortedItems(mail.dup);
    }

    /// A letter's items as the database reads them back: by guid.
    private static MailRecord sortedItems(MailRecord mail)
    {
        import std.algorithm.sorting : sort;

        mail.items.sort!((a, b) => a.guid < b.guid);
        return mail;
    }

    MailRecord[] loadMail(uint receiver)
    {
        import std.algorithm.sorting : sort;

        MailRecord[] found;
        foreach (ref m; mails)
            if (m.receiver == receiver)
                found ~= m.dup;
        found.sort!((a, b) => a.id < b.id);
        return found;
    }
    Nullable!MailRecord mailById(uint id)
    {
        if (auto m = id in mails)
            return Nullable!MailRecord(m.dup);
        return Nullable!MailRecord.init;
    }
    void updateMail(const ref MailRecord mail)
    {
        // as the database does: these columns, and its items as they are now
        if (auto m = mail.id in mails)
        {
            m.money = mail.money;
            m.cod = mail.cod;
            m.checked = mail.checked;
            m.expireTime = mail.expireTime;
            m.items = mail.dup.items;
            *m = sortedItems(*m);
        }
    }
    void deleteMail(uint id) { mails.remove(id); }
    MailRecord[] expiredMail(long now)
    {
        import std.algorithm.sorting : sort;

        MailRecord[] found;
        foreach (ref m; mails)
            if (m.expireTime < now)
                found ~= m.dup;
        found.sort!((a, b) => a.expireTime != b.expireTime ? a.expireTime < b.expireTime : a.id < b.id);
        return found;
    }
}

/// `AuctionStore` in memory.
package mixin template MemoryAuctionStore()
{
    void insertAuction(const ref AuctionRecord auction)
    {
        if (auction.id in auctions) // as the database's primary key does
            throw new DatabaseException("duplicate auction id");
        auctions[auction.id] = auction;
    }

    bool postAuctionLot(const ref AuctionRecord auction, const ref ItemRecord item)
    {
        if (auto existing = auction.id in auctions)
            return existing.itemGuid == item.guid;
        saveLooseItem(item, auction.owner);
        insertAuction(auction);
        return true;
    }

    AuctionRecord[] loadAuctions(uint houseId)
    {
        import std.algorithm.sorting : sort;

        AuctionRecord[] found;
        foreach (ref a; auctions)
            if (houseId == 0 || a.houseId == houseId)
            {
                auto listing = a;
                // as the database's join does: its item's, or none
                const item = a.itemGuid in itemRows;
                listing.enchantments = item ? item.enchantments : "";
                found ~= listing;
            }
        found.sort!((a, b) => a.id < b.id);
        return found;
    }
    Nullable!AuctionRecord auctionById(uint id)
    {
        if (auto a = id in auctions)
        {
            auto listing = *a;
            listing.enchantments = ""; // (the database reads them with the listings alone)
            return Nullable!AuctionRecord(listing);
        }
        return Nullable!AuctionRecord.init;
    }
    AuctionRecord[] expiredAuctions(long now)
    {
        AuctionRecord[] found;
        foreach (ref a; auctions)
            if (a.expireTime <= now)
            {
                found ~= a;
                found[$ - 1].enchantments = ""; // (ditto)
            }
        return found;
    }
    uint maxAuctionId()
    {
        uint highest;
        foreach (id, _; auctions)
            if (id > highest)
                highest = id;
        return highest;
    }
}
