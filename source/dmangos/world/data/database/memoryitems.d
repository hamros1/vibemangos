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
