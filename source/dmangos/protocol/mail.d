/**
 * The mail packets of the 1.12 client (docs/PROTOCOL.md): the mailbox's list and results, a letter's text, new mail.
 */
module dmangos.protocol.mail;

import dmangos.serialization;
import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.world.social.mailhandlers : MailAction, MailError;
import dmangos.world.session.opcodes : Opcode;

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
    uint itemGuid;     /// 2.4.3 names it (its low guid)
    uint suffixFactor; /// 2.4.3: its random suffix's factor
    string body_;      /// 3.3.5a: the letter's text, listed with it
}

/// `SMSG_MAIL_LIST_RESULT`: the letters in the mailbox.
Packet mailList(const(MailShown)[] letters)
{
    static if (imported!"dmangos.clientversion".isWotlk)
    {
        // 3.3.5a: how many letters there are, then how many are listed (the client's `Packet_SMSG_MAIL_LIST_RESULT`)
        ByteWriter w;
        w.put(cast(uint) letters.length);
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
    static if (imported!"dmangos.clientversion".isTbc)
        foreach (ref m; letters)
            writeTbcLetter(w, m);
    else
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
        w.put(m.suffixFactor);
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

/**
 * A letter as 2.4.3 lists it (CMaNGOS-tbc `HandleGetMailList`): its size first; the sender; the money, text and
 * flags before the subject; then its items, each with the six enchantments shown (none kept here).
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
    l.put(ubyte(m.itemEntry ? 1 : 0));
    if (m.itemEntry)
    {
        l.put(ubyte(0)); // its place in the letter
        l.put(m.itemGuid);
        l.put(m.itemEntry);
        foreach (_; 0 .. 6 * 3)
            l.put(0u);
        l.put(m.randomPropertyId);
        l.put(m.suffixFactor);
        l.put(m.itemCount);
        l.put(0u); // charges
        l.put(m.maxDurability);
        l.put(m.durability);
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
    l.put(ubyte(m.itemEntry ? 1 : 0));
    if (m.itemEntry)
    {
        l.put(ubyte(0)); // its place in the letter
        l.put(m.itemGuid);
        l.put(m.itemEntry);
        foreach (_; 0 .. 7 * 3)
            l.put(0u);
        l.put(m.randomPropertyId);
        l.put(m.suffixFactor);
        l.put(uint(m.itemCount));
        l.put(0u); // charges
        l.put(m.maxDurability);
        l.put(m.durability);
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
    static if (imported!"dmangos.clientversion".isTbc)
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

/// `CMSG_ITEM_TEXT_QUERY`
struct ClientItemTextQuery
{
    static if (imported!"dmangos.clientversion".isWotlk)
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
    static if (imported!"dmangos.clientversion".isTbc)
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
