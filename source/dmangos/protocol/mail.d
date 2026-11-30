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
    ulong item; /// 0: none
    uint money;
    uint cashOnDelivery;
}
