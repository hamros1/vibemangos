/**
 * Mail from a game master (`.send`): a letter, an item or money to any character, online or not, delivered at once
 * as a player's mail is (the receiver online on any node is told).
 *
 * Each command is a function here taking a `GmCall` (`dmangos.world.gm.call`); the services it uses are its
 * parameters. The catalog (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.mailcommands;

import std.format : format;

import dmangos.world.core.idsource : IdSource;
import dmangos.world.data.database : MailRecord, WorldDatabase;
import dmangos.world.gm.call;
import dmangos.world.gm.commands;
import dmangos.world.data.database : MailItem;
import dmangos.world.social.postoffice : PostOffice;

/// A letter from the game master to `receiver`, with `body` (if any), sent now.
private MailRecord letter(GmCall gm, IdSource ids, WorldDatabase database, uint receiver, string subject,
    string body)
{
    MailRecord mail;
    mail.sender = gm.self.state.lowGuid;
    mail.receiver = receiver;
    mail.subject = subject;
    if (body.length)
    {
        mail.itemTextId = ids.nextMailId();
        database.saveItemText(mail.itemTextId, body);
    }
    return mail;
}

/// `.send mail <player> <text>`: a letter to a character.
Result handleSendMailCommand(GmCall gm, IdSource ids, WorldDatabase database, PostOffice post,
    NamedCharacter to, Rest text)
{
    if (text.length == 0)
        return Result.syntax;
    auto mail = letter(gm, ids, database, to.lowGuid, text.length > 60 ? text[0 .. 60] : text, text);
    post.postMail(mail, 0);
    gm.ok(format!"Mail sent to %s."(to.name));
    gm.log(format!"mailed %s: %s"(to.name, text));
    return Result.done;
}

/// `.send items <player> <item> [count]`: items mailed to a character, a stack a letter. The item is its entry or
/// its link.
Result handleSendItemsCommand(GmCall gm, IdSource ids, WorldDatabase database, PostOffice post, NamedCharacter to,
    ItemEntry item, uint count = 1)
{
    import dmangos.world.character.inventory : Item;

    if (count == 0)
        return Result.syntax;
    const proto = item.entry in gm.worldData.items;
    const stack = proto.stackable > 1 ? proto.stackable : 1;
    uint left = count, letters;
    while (left)
    {
        const here = left < stack ? left : stack;
        auto made = new Item(ids.nextItemGuid(), proto, ids.playerGuid(to.lowGuid));
        made.count = here;
        const record = made.record;
        database.saveLooseItem(record, to.lowGuid);
        auto mail = letter(gm, ids, database, to.lowGuid, proto.details.name, "");
        mail.items ~= MailItem(record.guid, record.entry);
        post.postMail(mail, 0);
        left -= here;
        ++letters;
    }
    gm.ok(format!"Mailed %s x%s to %s (%s letter(s))."(proto.details.name, count, to.name, letters));
    gm.log(format!"mailed %s x%s to %s"(item.entry, count, to.name));
    return Result.done;
}

/// `.send money <player> <copper>`: money mailed to a character.
Result handleSendMoneyCommand(GmCall gm, IdSource ids, WorldDatabase database, PostOffice post,
    NamedCharacter to, uint copper)
{
    if (copper == 0)
        return Result.syntax;
    auto mail = letter(gm, ids, database, to.lowGuid, "Money", "");
    mail.money = copper;
    post.postMail(mail, 0);
    gm.ok(format!"Mailed %s copper to %s."(copper, to.name));
    gm.log(format!"mailed %s copper to %s"(copper, to.name));
    return Result.done;
}
