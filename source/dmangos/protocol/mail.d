/**
 * The mail and auction packets of the 1.12 client (docs/PROTOCOL.md): the mailbox's list and results, a letter's text,
 * new mail; the auction window, its lists, results and notifications.
 */
module dmangos.protocol.mail;

import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.world.auctionhouse : AuctionAction, AuctionError, AuctionRecord;
import dmangos.world.mailhandlers : MailAction, MailError;
import dmangos.world.opcodes : Opcode;

/// `SMSG_SEND_MAIL_RESULT`: how a mail action went.
Packet sendMailResult(uint mailId, MailAction action, MailError error, uint equipError = 0, uint itemGuid = 0,
    uint itemCount = 0)
{
    ByteWriter w;
    w.put(mailId);
    w.put(cast(uint) action);
    w.put(cast(uint) error);
    if (error == MailError.equipError)
        w.put(equipError);
    else if (action == MailAction.itemTaken)
    {
        w.put(itemGuid);
        w.put(itemCount);
    }
    return Packet(Opcode.SMSG_SEND_MAIL_RESULT, w.data);
}

/// A letter as the mailbox lists it.
struct MailShown
{
    uint id;
    ubyte messageType; /// 0: from a player (its sender sent as a full guid)
    uint sender;
    string subject;
    uint itemTextId;
    uint stationery;
    uint itemEntry;
    uint randomPropertyId;
    ubyte itemCount;
    uint maxDurability, durability;
    uint money, cod, checked;
    float daysLeft = 0;
    uint templateId;
}

/// `SMSG_MAIL_LIST_RESULT`: the letters in the mailbox.
Packet mailList(const(MailShown)[] letters)
{
    ByteWriter w;
    w.put(cast(ubyte) letters.length);
    foreach (ref m; letters)
    {
        w.put(m.id);
        w.put(m.messageType);
        if (m.messageType == 0)
            w.put(ulong(m.sender));
        else
            w.put(m.sender);
        w.putCString(m.subject);
        w.put(m.itemTextId);
        w.put(0u);
        w.put(m.stationery);
        w.put(m.itemEntry);
        w.put(0u); // permanent enchantment
        w.put(m.randomPropertyId);
        w.put(0u); // suffix factor
        w.put(m.itemCount);
        w.put(0u); // charges
        w.put(m.maxDurability);
        w.put(m.durability);
        w.put(m.money);
        w.put(m.cod);
        w.put(m.checked);
        w.put(m.daysLeft);
        w.put(m.templateId);
    }
    return Packet(Opcode.SMSG_MAIL_LIST_RESULT, w.data);
}

/// `SMSG_ITEM_TEXT_QUERY_RESPONSE`: item text `textId` (a letter's body).
Packet itemTextQueryResponse(uint textId, string text)
{
    ByteWriter w;
    w.put(textId);
    w.putCString(text);
    return Packet(Opcode.SMSG_ITEM_TEXT_QUERY_RESPONSE, w.data);
}

/// `MSG_QUERY_NEXT_MAIL_TIME`: `unread` mail waits (0), or none (a day ago).
Packet queryNextMailTime(bool unread)
{
    ByteWriter w;
    w.put(unread ? 0.0f : -86_400.0f);
    return Packet(Opcode.MSG_QUERY_NEXT_MAIL_TIME, w.data);
}

/// `SMSG_RECEIVED_MAIL`: a letter arrived.
Packet receivedMail()
{
    return Packet(Opcode.SMSG_RECEIVED_MAIL, [ubyte(0), 0, 0, 0]);
}

/// `SMSG_AUCTION_COMMAND_RESULT`: how an auction command went.
Packet auctionCommandResult(uint id, AuctionAction action, AuctionError error, uint inventoryError = 0,
    const(AuctionRecord)* auction = null)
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
private void writeAuctionLine(ref ByteWriter w, const ref AuctionRecord a, long now)
{
    w.put(a.id);
    w.put(a.itemEntry);
    w.put(0u); // permanent enchantment
    w.put(a.randomPropertyId);
    w.put(0u); // suffix factor
    w.put(a.itemCount);
    w.put(0u); // charges
    w.put(ulong(a.owner));
    w.put(a.startBid);
    w.put(a.bid ? a.outBid : 0u);
    w.put(a.buyout);
    w.put(cast(uint)((a.expireTime > now ? a.expireTime - now : 0) * 1000));
    w.put(ulong(a.bidder));
    w.put(a.bid);
}

/// `SMSG_AUCTION_LIST_RESULT`, `SMSG_AUCTION_OWNER_LIST_RESULT`, `SMSG_AUCTION_BIDDER_LIST_RESULT`: the auctions
/// shown, and how many there are in all.
Packet auctionListResult(AuctionList list, const(AuctionRecord)[] shown, uint total, long now)
{
    ByteWriter w;
    w.put(cast(uint) shown.length);
    foreach (ref a; shown)
        writeAuctionLine(w, a, now);
    w.put(total);
    static immutable Opcode[AuctionList.max + 1] opcodes = [Opcode.SMSG_AUCTION_LIST_RESULT,
        Opcode.SMSG_AUCTION_OWNER_LIST_RESULT, Opcode.SMSG_AUCTION_BIDDER_LIST_RESULT];
    return Packet(opcodes[list], w.data);
}

/// `SMSG_AUCTION_BIDDER_NOTIFICATION`: won it (`won`), or outbid on it.
Packet bidderNotification(const ref AuctionRecord a, bool won)
{
    ByteWriter w;
    w.put(a.houseId);
    w.put(a.id);
    w.put(ulong(a.bidder));
    w.put(won ? 0u : a.bid);
    w.put(a.outBid);
    w.put(a.itemEntry);
    w.put(a.randomPropertyId);
    return Packet(Opcode.SMSG_AUCTION_BIDDER_NOTIFICATION, w.data);
}

/// `SMSG_AUCTION_OWNER_NOTIFICATION`: sold (`sold`), a new bid on it (with its bidder), or expired (no bid).
Packet ownerNotification(const ref AuctionRecord a, bool sold)
{
    ByteWriter w;
    w.put(a.id);
    w.put(a.bid);
    w.put(a.outBid);
    w.put(sold ? 0UL : ulong(a.bidder));
    w.put(a.itemEntry);
    w.put(a.randomPropertyId);
    return Packet(Opcode.SMSG_AUCTION_OWNER_NOTIFICATION, w.data);
}

/// `SMSG_AUCTION_REMOVED_NOTIFICATION`: the auction bid on was cancelled.
Packet removedNotification(const ref AuctionRecord a)
{
    ByteWriter w;
    w.put(a.id);
    w.put(a.itemEntry);
    w.put(a.randomPropertyId);
    return Packet(Opcode.SMSG_AUCTION_REMOVED_NOTIFICATION, w.data);
}

unittest
{
    assert(receivedMail().body_ == [0, 0, 0, 0]);
    assert(auctionListResult(AuctionList.owner, null, 3, 0).body_ == [0, 0, 0, 0, 3, 0, 0, 0]);
}
