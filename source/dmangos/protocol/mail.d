/**
 * The mail packets of the 1.12 client (docs/PROTOCOL.md): the mailbox's list and results, a letter's text, new mail.
 */
module dmangos.protocol.mail;

import dmangos.serialization;
import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet, ServerPacket;
import dmangos.protocol.opcodes : Opcode;
import dmangos.clientversion : isTbc, isWotlk;

/// What a mail result answers (`SMSG_SEND_MAIL_RESULT`).
enum MailAction : uint
{
    send = 0,
    moneyTaken = 1,
    itemTaken = 2,
    returnedToSender = 3,
    deleted = 4,
    madePermanent = 5,
}

/// How a mail action went (`SMSG_SEND_MAIL_RESULT`).
enum MailError : uint
{
    ok = 0,
    equipError = 1,
    cannotSendToSelf = 2,
    notEnoughMoney = 3,
    recipientNotFound = 4,
    notYourTeam = 5,
    internalError = 6,
    recipientCapReached = 15,
    tooManyAttachments = 18, /// 2.4.3's (CMaNGOS-tbc `MAIL_ERR_TOO_MANY_ATTACHMENTS`)
    attachmentInvalid = 19,
}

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

/// `SMSG_SHOW_MAILBOX` (3.3.5a): the client opens the mailbox window, its letters those of `mailbox` (a squire's).
static if (isWotlk)
    struct ServerShowMailbox
    {
        mixin ServerPacket!(Opcode.SMSG_SHOW_MAILBOX);
        ulong mailbox;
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
    MailItemShown[] items; /// 1.12 lists the first only
    uint money, cod, checked;
    float daysLeft = 0;
    uint templateId;
    string body_;      /// 3.3.5a: the letter's text, listed with it
}

/// An item of a letter as the mailbox lists it.
struct MailItemShown
{
    uint guid;         /// 2.4.3 names it (its low guid)
    uint entry;
    uint randomPropertyId;
    uint suffixFactor; /// 2.4.3: its random suffix's factor
    uint count;        /// (1.12 and 2.4.3 send it as a byte; 3.3.5a as a word)
    uint maxDurability, durability;
    /// Its enchantments as kept (`savedEnchantments`): id, time and charges a slot, the permanent one's first, then the
    /// temporary one's, the three sockets', their bonus' and 3.3.5a's prismatic socket's: as the list shows them.
    const(int)[] enchantments;

    /// Field `i` of those, 0 past the last kept.
    uint enchantmentField(size_t i) const pure nothrow @nogc @safe
    {
        return i < enchantments.length ? cast(uint) enchantments[i] : 0;
    }
}

unittest
{
    const item = MailItemShown(enchantments: [2564, 0, 0, 0, 0, 0, 2734]);
    assert(item.enchantmentField(0) == 2564 && item.enchantmentField(6) == 2734 && item.enchantmentField(20) == 0);
}

/// `SMSG_MAIL_LIST_RESULT`: the letters in the mailbox (`total`: how many there are, the listed ones and the rest).
Packet mailList(const(MailShown)[] letters, size_t total)
{
    static if (isWotlk)
    {
        // 3.3.5a: how many letters there are, then how many are listed (the client's `Packet_SMSG_MAIL_LIST_RESULT`;
        // with more than are listed it shows how many more)
        ByteWriter w;
        w.put(cast(uint) total);
        w.put(cast(ubyte) letters.length);
        foreach (ref m; letters)
            writeWotlkLetter(w, m);
        return Packet(Opcode.SMSG_MAIL_LIST_RESULT, w.data);
    }
    else
        return classicMailList(letters);
}

private Packet classicMailList(const(MailShown)[] letters)
{
    ByteWriter w;
    w.put(cast(ubyte) letters.length);
    static if (isTbc)
        foreach (ref m; letters)
            writeTbcLetter(w, m);
    else
    foreach (ref m; letters)
    {
        const item = m.items.length ? m.items[0] : MailItemShown.init;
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
        w.put(item.entry);
        w.put(item.enchantmentField(0)); // permanent enchantment
        w.put(item.randomPropertyId);
        w.put(item.suffixFactor);
        w.put(cast(ubyte) item.count);
        w.put(0u); // charges
        w.put(item.maxDurability);
        w.put(item.durability);
        w.put(m.money);
        w.put(m.cod);
        w.put(m.checked);
        w.put(m.daysLeft);
        w.put(m.templateId);
    }
    return Packet(Opcode.SMSG_MAIL_LIST_RESULT, w.data);
}

/**
 * A letter as 2.4.3 lists it (CMaNGOS-tbc `HandleGetMailList`): its size first; the sender; the money, text and
 * flags before the subject; then its items, each with the six enchantments shown.
 */
private void writeTbcLetter(ref ByteWriter w, const ref MailShown m)
{
    ByteWriter l;
    l.put(m.id);
    l.put(m.messageType);
    if (m.messageType == 0)
        l.put(ulong(m.sender));
    else
        l.put(m.sender);
    l.put(m.cod);
    l.put(m.itemTextId);
    l.put(0u); // the package
    l.put(m.stationery);
    l.put(m.money);
    l.put(m.checked);
    l.put(m.daysLeft);
    l.put(m.templateId);
    l.putCString(m.subject);
    l.put(cast(ubyte) m.items.length);
    foreach (k, ref item; m.items)
    {
        l.put(cast(ubyte) k); // its place in the letter
        l.put(item.guid);
        l.put(item.entry);
        foreach (i; 0 .. 6 * 3)
            l.put(item.enchantmentField(i));
        l.put(item.randomPropertyId);
        l.put(item.suffixFactor);
        l.put(cast(ubyte) item.count);
        l.put(0u); // charges
        l.put(item.maxDurability);
        l.put(item.durability);
    }
    w.put(cast(ushort)(l.data.length + 2));
    w.putBytes(l.data);
}

/**
 * A letter as 3.3.5a lists it: 2.4.3's without the text id, its body after the subject, each item with seven
 * enchantments, a 32-bit count and whether it may be taken (`Packet_SMSG_MAIL_LIST_RESULT`, baaronz/decomp;
 * TrinityCore 3.3.5 `MailListEntry`, `MailAttachedItem`).
 */
private void writeWotlkLetter(ref ByteWriter w, const ref MailShown m)
{
    ByteWriter l;
    l.put(m.id);
    l.put(m.messageType);
    if (m.messageType == 0)
        l.put(ulong(m.sender));
    else
        l.put(m.sender);
    l.put(m.cod);
    l.put(0u); // the package
    l.put(m.stationery);
    l.put(m.money);
    l.put(m.checked);
    l.put(m.daysLeft);
    l.put(m.templateId);
    l.putCString(m.subject);
    l.putCString(m.body_);
    l.put(cast(ubyte) m.items.length);
    foreach (k, ref item; m.items)
    {
        l.put(cast(ubyte) k); // its place in the letter
        l.put(item.guid);
        l.put(item.entry);
        foreach (i; 0 .. 7 * 3)
            l.put(item.enchantmentField(i));
        l.put(item.randomPropertyId);
        l.put(item.suffixFactor);
        l.put(uint(item.count));
        l.put(0u); // charges
        l.put(item.maxDurability);
        l.put(item.durability);
        l.put(ubyte(1)); // it may be taken
    }
    w.put(cast(ushort)(l.data.length + 2));
    w.putBytes(l.data);
}

/// 3.3.5a's `SMSG_ITEM_TEXT_QUERY_RESPONSE`: the text of `item`, or that it has none (the client's `ReceiveItemText`,
/// baaronz/decomp).
Packet itemTextByItem(ulong item, bool found, string text)
{
    ByteWriter w;
    w.put(ubyte(found ? 0 : 1));
    if (found)
    {
        w.put(item);
        w.putCString(text);
    }
    return Packet(Opcode.SMSG_ITEM_TEXT_QUERY_RESPONSE, w.data);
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
    static if (isTbc)
        w.put(0u); // 2.4.3: the senders of the mail waiting, up to three (none named here) (CMaNGOS-tbc)
    return Packet(Opcode.MSG_QUERY_NEXT_MAIL_TIME, w.data);
}

/// `SMSG_RECEIVED_MAIL`: a letter arrived.
Packet receivedMail()
{
    return Packet(Opcode.SMSG_RECEIVED_MAIL, [ubyte(0), 0, 0, 0]);
}

unittest
{
    assert(receivedMail().body_ == [0, 0, 0, 0]);
}

/// A mail acted on at a mailbox: `CMSG_MAIL_TAKE_MONEY`, `CMSG_MAIL_TAKE_ITEM`, `CMSG_MAIL_MARK_AS_READ`,
/// `CMSG_MAIL_DELETE`, `CMSG_MAIL_RETURN_TO_SENDER`, `CMSG_MAIL_CREATE_TEXT_ITEM`
struct ClientMailAction
{
    ulong mailbox;
    uint id; /// the mail's
}

/// `CMSG_MAIL_TAKE_ITEM`: a letter's item taken; 2.4.3 names which (its low guid: CMaNGOS-tbc `HandleMailTakeItem`).
struct ClientMailTakeItem
{
    ulong mailbox;
    uint id; /// the mail's
    static if (isTbc)
        uint item;
}

/// `CMSG_ITEM_TEXT_QUERY`
struct ClientItemTextQuery
{
    static if (isWotlk)
        ulong item; /// the letter's guid
    else
        uint textId;
}

/// `CMSG_SEND_MAIL`
struct ClientSendMail
{
    ulong mailbox;
    @CString string receiver;
    @CString string subject;
    @CString @MaxLength(512 * 8) string body_;
    uint stationery;
    uint unused;
    static if (isTbc)
        @LengthPrefix!ubyte MailAttachment[] items; /// 2.4.3: up to 12 (CMaNGOS-tbc `HandleSendMail`)
    else
        ulong item; /// 0: none
    uint money;
    uint cashOnDelivery;
}

/// One item a 2.4.3 letter carries: its place in the letter, and its guid.
struct MailAttachment
{
    ubyte slot;
    ulong guid;
}
