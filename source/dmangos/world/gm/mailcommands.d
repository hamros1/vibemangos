/**
 * Mail from a game master (`.send`): a letter, an item or money to any character, online or not, delivered at once
 * as a player's mail is (the receiver online on any node is told).
 *
 * Each command's action is a function here taking first the player who typed it (`gm`); the catalog
 * (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.mailcommands;

import std.format : format;

import dmangos.world.character : Character;
import dmangos.world.data.database : MailRecord;
import dmangos.world.gm.commands;

/// The character called `name` (online or not): its low guid; 0 after saying there is none.
private uint receiverNamed(Character gm, string name)
{
    import dmangos.world.core.names : normalizedName;

    const guid = gm.env.worldDatabase.characterGuid(normalizedName(name));
    if (guid == 0)
        gm.redSystemMessage(format!"Player %s not found."(name));
    return guid;
}

/// A letter from the game master to `receiver`, with `body` (if any), sent now.
private MailRecord letter(Character gm, uint receiver, string subject, string body)
{
    MailRecord mail;
    mail.sender = gm.player.data.guid;
    mail.receiver = receiver;
    mail.subject = subject;
    if (body.length)
    {
        mail.itemTextId = gm.ids.nextMailId();
        gm.env.worldDatabase.saveItemText(mail.itemTextId, body);
    }
    return mail;
}

/// `.send mail <player> <text>`: a letter to a character.
bool handleSendMailCommand(Character gm, string name, Rest text)
{
    if (text.length == 0)
        return false;
    const receiver = gm.receiverNamed(name);
    if (!receiver)
        return true;
    auto mail = gm.letter(receiver, text.length > 60 ? text[0 .. 60] : text, text);
    gm.mailbox.postMail(mail, 0);
    gm.greenSystemMessage(format!"Mail sent to %s."(name));
    gm.gmLog(format!"mailed %s: %s"(name, text));
    return true;
}

/// `.send items <player> <item-id> [count]`: items mailed to a character, a stack a letter.
bool handleSendItemsCommand(Character gm, string name, uint entry, uint count = 1)
{
    import dmangos.world.character.inventory : Item;

    const proto = entry in gm.env.worldData.items;
    if (proto is null)
    {
        gm.redSystemMessage(format!"No item %s."(entry));
        return true;
    }
    const receiver = gm.receiverNamed(name);
    if (!receiver || count == 0)
        return receiver != 0 ? false : true;
    const stack = proto.stackable > 1 ? proto.stackable : 1;
    uint left = count, letters;
    while (left)
    {
        const here = left < stack ? left : stack;
        auto item = new Item(gm.ids.nextItemGuid(), proto, gm.ids.playerGuid(receiver));
        item.count = here;
        const record = item.record;
        gm.env.worldDatabase.saveLooseItem(record, receiver);
        auto mail = gm.letter(receiver, proto.details.name, "");
        mail.items ~= imported!"dmangos.world.data.database".MailItem(record.guid, record.entry);
        gm.mailbox.postMail(mail, 0);
        left -= here;
        ++letters;
    }
    gm.greenSystemMessage(format!"Mailed %s x%s to %s (%s letter(s))."(proto.details.name, count, name, letters));
    gm.gmLog(format!"mailed %s x%s to %s"(entry, count, name));
    return true;
}

/// `.send money <player> <copper>`: money mailed to a character.
bool handleSendMoneyCommand(Character gm, string name, uint copper)
{
    if (copper == 0)
        return false;
    const receiver = gm.receiverNamed(name);
    if (!receiver)
        return true;
    auto mail = gm.letter(receiver, "Money", "");
    mail.money = copper;
    gm.mailbox.postMail(mail, 0);
    gm.greenSystemMessage(format!"Mailed %s copper to %s."(copper, name));
    gm.gmLog(format!"mailed %s copper to %s"(copper, name));
    return true;
}
