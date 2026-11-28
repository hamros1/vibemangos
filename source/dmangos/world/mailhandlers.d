/**
 * Mail: the mailbox opcodes and posting letters.
 *
 * At a mailbox a player sends a letter to a character of its faction (30 copper), with an item,
 * money or cash on delivery; reads its letters (`mail`, newest last, 50 at most); takes their money
 * and items (paying what is due on delivery, which goes back to the sender by mail); copies a body
 * as a letter item; returns or deletes them. A letter with an item to another account
 * arrives an hour later (`mail_delivery_delay`); others at once, with "you have new mail" if the
 * receiver is online here. The database holds it all and is read each time, so a player sees its
 * mail whichever node simulates it.
 *
 * Not yet: letters expiring after their 30 days (or 3 with cash on delivery), mail from NPCs and
 * auctions, `.send mail` commands.
 */
module dmangos.world.mailhandlers;

import dmangos.world.money : Copper;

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
    attachmentInvalid = 19,
}

/// Bits of a letter's `checked` column.
enum uint mailRead = 0x01, mailReturned = 0x02, mailCopied = 0x04, mailCodPayment = 0x08, mailHasBody = 0x10;

/// The item template of the Plain Letter a body is copied to.
enum uint mailBodyItem = 8383;

/// The postage of a letter: 30 copper.
enum uint postage = 30;

/// The most money a letter can carry: what a purse can hold (`Copper.max`).
enum uint maxMailMoney = int.max;

/// See the module documentation.
final class Mailbox
{
    import dmangos.world.character : Character;
    import dmangos.world.session : Handles, WorldState;

    import dmangos.world.postoffice : PostOffice;
    import dmangos.world.worldenvironment : WorldEnvironment;

    private Character me;
    private WorldEnvironment env;
    private PostOffice postOffice;
    private uint delegate() nextMailId;

    /// `me`'s mailbox: what it runs on (`env`), the post that delivers (`postOffice`), and where mail ids come from.
    this(Character me, WorldEnvironment env, PostOffice postOffice, uint delegate() nextMailId)
    {
        this.me = me;
        this.env = env;
        this.postOffice = postOffice;
        this.nextMailId = nextMailId;
    }

    import dmangos.world.money : Copper;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.log : info;
    import dmangos.world.clientdata : Team;
    import dmangos.world.database : MailRecord;
    import dmangos.world.defines : nullBag, nullSlot;
    import dmangos.world.gameobject : GameObject;
    import dmangos.world.inventory : InventoryResult, Item, ItemPosCount;
    import dmangos.world.mailhandlers;
    import dmangos.world.names : normalizePlayerName;
    import dmangos.world.opcodes;
    import dmangos.world.updatefields;

package:
    /// Whether `guid` is a mailbox (game object type 19) within reach.
    bool nearMailbox(ulong guid)
    {
        enum uint typeMailbox = 19;
        auto box = cast(GameObject) me.map.findObject(guid);
        if (box is null || box.template_.type != typeMailbox)
            return false;
        const a = me.player.position, b = box.position;
        return (a.x - b.x) ^^ 2 + (a.y - b.y) ^^ 2 + (a.z - b.z) ^^ 2 <= 10.0f ^^ 2;
    }

    /// Tells the client how a mail action went.
    void sendMailResult(uint mailId, MailAction action, MailError error, uint equipError = 0, uint itemGuid = 0,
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
        me.deliver(Opcode.SMSG_SEND_MAIL_RESULT, w.data);
    }

    /**
     * Posts a letter: into the database, delivered after `delay` seconds; the
     * receiver, if online here and it is delivered now, hears of it.
     */
    package void postMail(MailRecord mail, uint delay)
    {
        postOffice.postMail(mail, delay);
    }

    /// The player sends a letter: checked, paid for, and posted.
    @Handles(Opcode.CMSG_SEND_MAIL, WorldState.inWorld)
    void handleSendMail(ref ByteReader reader)
    {
        const mailbox = reader.read!ulong;
        string receiverName = reader.readCString();
        const subject = reader.readCString(), body = reader.readCString(512 * 8);
        reader.read!uint; // stationery
        reader.read!uint;
        const itemGuid = reader.read!ulong;
        const money = reader.read!uint, cod = reader.read!uint;
        if (!nearMailbox(mailbox) || receiverName.length == 0)
            return;
        const receiver = normalizePlayerName(receiverName) ? env.worldDatabase.characterGuid(receiverName) : 0;
        if (receiver == 0)
            return sendMailResult(0, MailAction.send, MailError.recipientNotFound);
        if (receiver == me.player.data.guid)
            return sendMailResult(0, MailAction.send, MailError.cannotSendToSelf);
        // As money: a uint sum near uint.max would wrap, and a wrapped sum would pass this check for free.
        const cost = Copper(money) + Copper(postage);
        if (money > maxMailMoney || !me.player.canAfford(cost))
            return sendMailResult(0, MailAction.send, MailError.notEnoughMoney);
        const raceAccount = env.worldDatabase.characterRaceAccount(receiver);
        if (env.clientData.teamForRace(cast(ubyte) raceAccount[0]) != env.clientData.teamForRace(me.player.data.race)
            && !me.isStaff)
            return sendMailResult(0, MailAction.send, MailError.notYourTeam);
        if (env.worldDatabase.loadMail(receiver).length > 100)
            return sendMailResult(0, MailAction.send, MailError.recipientCapReached);
        Item item;
        if (itemGuid)
        {
            item = me.trading.itemByGuid(itemGuid);
            if (item is null || !me.trading.canBeTraded(item) || item.values[ITEM_FIELD_DURATION])
                return sendMailResult(0, MailAction.send, MailError.attachmentInvalid);
        }
        sendMailResult(0, MailAction.send, MailError.ok);
        me.player.pay(cost);
        MailRecord mail;
        mail.sender = me.player.data.guid;
        mail.receiver = receiver;
        mail.subject = subject;
        mail.money = money;
        mail.cod = item is null ? 0 : cod;
        mail.checked = body.length ? mailHasBody : mailCopied;
        if (body.length)
        {
            mail.itemTextId = nextMailId();
            env.worldDatabase.saveItemText(mail.itemTextId, body);
        }
        if (item !is null)
        {
            // Out of the sender's bags (its rows deleted), kept for the receiver until it takes it.
            auto record = item.record;
            mail.itemGuid = record.guid;
            mail.itemEntry = record.entry;
            me.player.inventory.destroy(item.bagSlot, item.slot);
            me.flushInventory(true);
            record.bag = 0;
            env.worldDatabase.saveLooseItem(record, receiver);
        }
        else
            me.flushInventory(true);
        // Anniversary realms deliver mail between characters on the same account immediately.
        const delay = item !is null && raceAccount[1] != me.account.id ? env.settings.mailDeliveryDelay : 0;
        postMail(mail, delay);
        info!"%s: '%s' mailed %s (item %s, %s copper, %s on delivery)"(me.remoteAddress, me.player.data.name, receiverName,
            mail.itemEntry, money, mail.cod);
    }

    /// The player's letter `id`, delivered; null otherwise.
    MailRecord* deliveredMail(uint id)
    {
        auto found = env.worldDatabase.mailById(id);
        if (found.isNull || found.get.receiver != me.player.data.guid || found.get.deliverTime > env.unixTime)
            return null;
        auto mail = new MailRecord;
        *mail = found.get;
        return mail;
    }

    /// The player opens its mailbox: the delivered letters, 50 at most.
    @Handles(Opcode.CMSG_GET_MAIL_LIST, WorldState.inWorld)
    void handleGetMailList(ref ByteReader reader)
    {
        if (!nearMailbox(reader.read!ulong))
            return;
        const now = env.unixTime;
        ByteWriter list;
        ubyte count;
        foreach (ref m; env.worldDatabase.loadMail(me.player.data.guid))
        {
            if (count >= 50)
                break;
            if (m.deliverTime > now)
                continue;
            list.put(m.id);
            list.put(m.messageType);
            if (m.messageType == 0)
                list.put(ulong(m.sender));
            else
                list.put(m.sender);
            list.putCString(m.subject);
            list.put(m.itemTextId);
            list.put(0u);
            list.put(uint(m.stationery));
            auto item = m.itemGuid ? env.worldDatabase.looseItem(m.itemGuid) : typeof(env.worldDatabase.looseItem(0)).init;
            const has = !item.isNull;
            list.put(has ? item.get.entry : 0u);
            list.put(0u); // permanent enchantment
            list.put(has ? cast(uint) item.get.randomPropertyId : 0u);
            list.put(0u); // suffix factor
            list.put(cast(ubyte)(has ? item.get.count : 0));
            list.put(0u); // charges
            const proto = has ? item.get.entry in env.worldData.items : null;
            list.put(proto is null ? 0u : proto.maxDurability);
            list.put(has ? item.get.durability : 0u);
            list.put(m.money);
            list.put(m.cod);
            list.put(m.checked);
            list.put(cast(float)(m.expireTime - now) / (24 * 60 * 60));
            list.put(m.templateId);
            ++count;
        }
        ByteWriter w;
        w.put(count);
        w.putBytes(list.data);
        me.deliver(Opcode.SMSG_MAIL_LIST_RESULT, w.data);
    }

    /// The player takes a letter's money.
    @Handles(Opcode.CMSG_MAIL_TAKE_MONEY, WorldState.inWorld)
    void handleMailTakeMoney(ref ByteReader reader)
    {
        const mailbox = reader.read!ulong, id = reader.read!uint;
        if (!nearMailbox(mailbox))
            return;
        auto mail = deliveredMail(id);
        if (mail is null)
            return sendMailResult(id, MailAction.moneyTaken, MailError.internalError);
        sendMailResult(id, MailAction.moneyTaken, MailError.ok);
        me.player.receive(Copper(mail.money));
        mail.money = 0;
        env.worldDatabase.updateMail(*mail);
        me.flushInventory(true);
    }

    /// The player takes a letter's item: into the bags; cash on delivery paid, and mailed to the sender.
    @Handles(Opcode.CMSG_MAIL_TAKE_ITEM, WorldState.inWorld)
    void handleMailTakeItem(ref ByteReader reader)
    {
        const mailbox = reader.read!ulong, id = reader.read!uint;
        if (!nearMailbox(mailbox))
            return;
        auto mail = deliveredMail(id);
        if (mail is null || mail.itemGuid == 0)
            return sendMailResult(id, MailAction.itemTaken, MailError.internalError);
        if (!me.player.canAfford(Copper(mail.cod)))
            return sendMailResult(id, MailAction.itemTaken, MailError.notEnoughMoney);
        const record = env.worldDatabase.looseItem(mail.itemGuid);
        const proto = record.isNull ? null : record.get.entry in env.worldData.items;
        if (proto is null)
            return sendMailResult(id, MailAction.itemTaken, MailError.internalError);
        auto item = Item.load(record.get, proto, me.player.guid);
        ItemPosCount[] dest;
        ubyte bagSlot;
        const result = me.player.inventory.canStore(nullBag, nullSlot, dest, item, false, bagSlot);
        if (result != InventoryResult.ok)
            return sendMailResult(id, MailAction.itemTaken, MailError.equipError, result);
        if (mail.cod)
        {
            MailRecord payment;
            payment.sender = me.player.data.guid;
            payment.receiver = mail.sender;
            payment.subject = mail.subject;
            payment.money = mail.cod;
            payment.checked = mailCodPayment;
            postMail(payment, 0);
            me.player.pay(Copper(mail.cod));
            mail.cod = 0;
        }
        const count = item.count, entry = item.entry;
        me.player.inventory.store(dest, item);
        mail.itemGuid = 0;
        mail.itemEntry = 0;
        env.worldDatabase.updateMail(*mail);
        me.flushInventory(true);
        sendMailResult(id, MailAction.itemTaken, MailError.ok, 0, entry, count);
    }

    /// The player read a letter.
    @Handles(Opcode.CMSG_MAIL_MARK_AS_READ, WorldState.inWorld)
    void handleMailMarkAsRead(ref ByteReader reader)
    {
        const mailbox = reader.read!ulong, id = reader.read!uint;
        if (!nearMailbox(mailbox))
            return;
        if (auto mail = deliveredMail(id))
        {
            // "if you read the mail, it'll only last for 3 days" (WoWWiki "Mail", 2006-11; docs/FORMULAS.md "Mail").
            enum long readLasts = 3 * 24 * 60 * 60;
            if (!(mail.checked & mailRead) && mail.expireTime > env.unixTime + readLasts)
                mail.expireTime = env.unixTime + readLasts;
            mail.checked |= mailRead;
            env.worldDatabase.updateMail(*mail);
        }
    }

    /// The player deletes a letter: not one with cash on delivery.
    @Handles(Opcode.CMSG_MAIL_DELETE, WorldState.inWorld)
    void handleMailDelete(ref ByteReader reader)
    {
        const mailbox = reader.read!ulong, id = reader.read!uint;
        if (!nearMailbox(mailbox))
            return;
        if (auto mail = deliveredMail(id))
        {
            if (mail.cod)
                return sendMailResult(id, MailAction.deleted, MailError.internalError);
            env.worldDatabase.deleteMail(id);
        }
        sendMailResult(id, MailAction.deleted, MailError.ok);
    }

    /// The player returns a letter: back to its sender with what is still in it.
    @Handles(Opcode.CMSG_MAIL_RETURN_TO_SENDER, WorldState.inWorld)
    void handleMailReturnToSender(ref ByteReader reader)
    {
        const mailbox = reader.read!ulong, id = reader.read!uint;
        if (!nearMailbox(mailbox))
            return;
        auto mail = deliveredMail(id);
        if (mail is null)
            return sendMailResult(id, MailAction.returnedToSender, MailError.internalError);
        env.worldDatabase.deleteMail(id);
        if (mail.messageType == 0 && mail.sender)
        {
            MailRecord back;
            back.sender = me.player.data.guid;
            back.receiver = mail.sender;
            back.subject = mail.subject;
            back.itemTextId = mail.itemTextId;
            back.money = mail.money;
            back.itemGuid = mail.itemGuid;
            back.itemEntry = mail.itemEntry;
            back.checked = mailReturned;
            if (back.itemGuid)
                if (auto item = env.worldDatabase.looseItem(back.itemGuid))
                    env.worldDatabase.saveLooseItem(item.get, back.receiver);
            postMail(back, 0); // "Return mail arrives immediately" (WoWWiki "Mail", 2006-11)
        }
        sendMailResult(id, MailAction.returnedToSender, MailError.ok);
    }

    /// The player makes a letter's body an item: the body copied as a Plain Letter.
    @Handles(Opcode.CMSG_MAIL_CREATE_TEXT_ITEM, WorldState.inWorld)
    void handleMailCreateTextItem(ref ByteReader reader)
    {
        const mailbox = reader.read!ulong, id = reader.read!uint;
        if (!nearMailbox(mailbox))
            return;
        auto mail = deliveredMail(id);
        if (mail is null || mail.itemTextId == 0)
            return sendMailResult(id, MailAction.madePermanent, MailError.internalError);
        ItemPosCount[] dest;
        const result = me.player.inventory.canStoreNew(nullBag, nullSlot, dest, mailBodyItem, 1);
        if (result != InventoryResult.ok)
            return sendMailResult(id, MailAction.madePermanent, MailError.equipError, result);
        if (auto letter = me.player.inventory.storeNew(dest, mailBodyItem))
        {
            letter.values.set!ITEM_FIELD_ITEM_TEXT_ID(mail.itemTextId);
            letter.values.set!ITEM_FIELD_CREATOR(ulong(mail.sender));
        }
        mail.checked |= mailCopied;
        env.worldDatabase.updateMail(*mail);
        me.flushInventory();
        sendMailResult(id, MailAction.madePermanent, MailError.ok);
    }

    /// The client asks for an item text: a body (of a letter, or of a Plain Letter).
    @Handles(Opcode.CMSG_ITEM_TEXT_QUERY, WorldState.inWorld)
    void handleItemTextQuery(ref ByteReader reader)
    {
        const textId = reader.read!uint;
        ByteWriter w;
        w.put(textId);
        w.putCString(env.worldDatabase.itemText(textId));
        me.deliver(Opcode.SMSG_ITEM_TEXT_QUERY_RESPONSE, w.data);
    }

    /// The client asks when mail comes next: 0 if there is unread mail, else a day ago.
    @Handles(Opcode.MSG_QUERY_NEXT_MAIL_TIME, WorldState.inWorld)
    void handleQueryNextMailTime()
    {
        const now = env.unixTime;
        bool unread;
        foreach (ref m; env.worldDatabase.loadMail(me.player.data.guid))
            if (m.deliverTime <= now && !(m.checked & mailRead))
                unread = true;
        ByteWriter w;
        w.put(unread ? 0.0f : -86_400.0f);
        me.deliver(Opcode.MSG_QUERY_NEXT_MAIL_TIME, w.data);
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

/**
 * Anduin mails Jaina jerky, 10 copper and a few words; it comes an hour later (another account);
 * she takes the money and the jerky, reads the words, and deletes the letter.
 */
unittest
{
    import core.time : hours, MonoTime;
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.world.defines : nullBag, nullSlot;
    import dmangos.world.gameobject : GameObject;
    import dmangos.world.inventory : InventoryResult, ItemPosCount;
    import dmangos.world.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.opcodes;
    import dmangos.world.player : Player;
    import dmangos.world.testclient;
    import dmangos.world.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8941, -140, 83));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8939, -140, 83));
    anduin.read();
    jaina.read();
    auto a = cast(Player) anduin.session.character, j = cast(Player) jaina.session.character;
    const mailbox = makeGuid(HighGuid.gameObject, 32349, 26880);
    assert(cast(GameObject) context.map(0).findObject(mailbox) !is null);
    ItemPosCount[] dest;
    assert(a.inventory.canStoreNew(nullBag, nullSlot, dest, itemJerky, 5) == InventoryResult.ok);
    auto jerky = a.inventory.storeNew(dest, itemJerky);
    a.receive(Copper(100));

    ByteWriter send;
    send.put(mailbox);
    send.putCString("jaina");
    send.putCString("Supper");
    send.putCString("Eat well.");
    send.put(41u);
    send.put(0u);
    send.put(jerky.fullGuid);
    send.put(10u);
    send.put(0u);
    send.put(0UL);
    send.put(ubyte(0));
    anduin.write(Opcode.CMSG_SEND_MAIL, send.data);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_SEND_MAIL_RESULT));
    assert(a.money == Copper(60) && a.inventory.count(itemJerky) == 0, "the postage, the money and the jerky are gone");

    // Money near uint.max: money + postage wraps to almost nothing in 32 bits. Refused, nothing taken or sent.
    {
        ByteWriter greedy;
        greedy.put(mailbox);
        greedy.putCString("jaina");
        greedy.putCString("Gold");
        greedy.putCString("");
        greedy.put(41u);
        greedy.put(0u);
        greedy.put(0UL);
        greedy.put(uint.max - postage + 1); // + 30 is 0 in 32 bits
        greedy.put(0u);
        greedy.put(0UL);
        greedy.put(ubyte(0));
        const mailsBefore = db.loadMail(j.data.guid).length;
        anduin.write(Opcode.CMSG_SEND_MAIL, greedy.data);
        anduin.read();
        assert(a.money == Copper(60), "nothing taken");
        assert(db.loadMail(j.data.guid).length == mailsBefore, "and no letter with money in it");
    }

    ubyte[] listRequest()
    {
        ByteWriter w;
        w.put(mailbox);
        return w.data.dup;
    }

    uint[] listed()
    {
        jaina.write(Opcode.CMSG_GET_MAIL_LIST, listRequest());
        auto reply = jaina.read();
        auto r = ByteReader(reply[$ - 1].body_);
        uint[] ids;
        foreach (_; 0 .. r.read!ubyte)
        {
            ids ~= r.read!uint;
            r.read!ubyte;
            r.read!ulong;
            r.readCString();
            r.readBytes(4 * 3 + 4 * 4 + 1 + 4 * 6 + 4 + 4);
        }
        return ids;
    }

    assert(listed().length == 0, "not yet: an hour for items to another account");
    now += 1.hours;
    const ids = listed();
    assert(ids.length == 1);

    ubyte[] onMail(uint id)
    {
        ByteWriter w;
        w.put(mailbox);
        w.put(id);
        return w.data.dup;
    }

    jaina.write(Opcode.CMSG_MAIL_TAKE_MONEY, onMail(ids[0]));
    jaina.write(Opcode.CMSG_MAIL_TAKE_ITEM, onMail(ids[0]));
    jaina.read();
    assert(j.money == Copper(10) && j.inventory.count(itemJerky) == 5, "her jerky and money now");

    const mail = db.mails[ids[0]];
    ByteWriter text;
    text.put(mail.itemTextId);
    text.put(ids[0]);
    text.put(0u);
    jaina.write(Opcode.CMSG_ITEM_TEXT_QUERY, text.data);
    auto words = jaina.read();
    auto r = ByteReader(words[0].body_);
    r.read!uint;
    assert(r.readCString() == "Eat well.");

    jaina.write(Opcode.CMSG_MAIL_DELETE, onMail(ids[0]));
    jaina.read();
    assert(ids[0] !in db.mails);
}

/**
 * Money with no item comes at once, to another account too ("One hour delivery if items are attached", WoWWiki
 * "Mail"; it took the hour); read, a letter's 30 days become 3.
 */
unittest
{
    import dmangos.bytes : ByteWriter;
    import dmangos.world.gameobject : GameObject;
    import dmangos.world.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.opcodes;
    import dmangos.world.player : Player;
    import dmangos.world.testclient;
    import dmangos.world.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8941, -140, 83));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8939, -140, 83));
    anduin.read();
    jaina.read();
    auto a = cast(Player) anduin.session.character, j = cast(Player) jaina.session.character;
    const mailbox = makeGuid(HighGuid.gameObject, 32349, 26880);
    assert(cast(GameObject) context.map(0).findObject(mailbox) !is null);
    a.receive(Copper(100));
    ByteWriter send;
    send.put(mailbox);
    send.putCString("jaina");
    send.putCString("Coins");
    send.putCString("");
    send.put(41u);
    send.put(0u);
    send.put(0UL);
    send.put(10u);
    send.put(0u);
    send.put(0UL);
    send.put(ubyte(0));
    anduin.write(Opcode.CMSG_SEND_MAIL, send.data);
    anduin.read();
    auto mails = db.loadMail(j.data.guid);
    assert(mails.length == 1 && mails[0].money == 10 && mails[0].deliverTime <= context.unixTime, "at once");
    assert(mails[0].expireTime >= context.unixTime + 29 * 24 * 60 * 60);
    ByteWriter read;
    read.put(mailbox);
    read.put(mails[0].id);
    jaina.write(Opcode.CMSG_MAIL_MARK_AS_READ, read.data);
    jaina.read();
    const after = db.loadMail(j.data.guid)[0];
    assert(after.expireTime <= context.unixTime + 3 * 24 * 60 * 60 && after.expireTime > context.unixTime, "3 days");
}

/**
 * Old mail: a player's letter with an item, its time up, goes back to its sender
 * (once); one with money too; one with neither, or already returned, is deleted with its item.
 */
unittest
{
    import core.time : MonoTime;
    import std.algorithm.iteration : filter;
    import std.algorithm.searching : canFind;
    import std.array : array;
    import dmangos.world.database : MailRecord;
    import dmangos.world.inventory : ItemRecord;
    import dmangos.world.testclient;
    import dmangos.world.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    const past = context.unixTime - 10;
    ItemRecord sword;
    sword.guid = 5001;
    sword.entry = itemSword;
    sword.count = 1;
    db.saveLooseItem(sword, 8);
    auto withSword = MailRecord(901, 0, 41, 0, 7, 8, "a sword", 0, past, past, 0, 0, 0, 5001, itemSword);
    auto note = MailRecord(902, 0, 41, 0, 7, 8, "hello", 0, past, past, 0, 0, 0, 0, 0);
    auto coins = MailRecord(903, 0, 41, 0, 7, 8, "coins", 0, past, past, 25, 0, 0, 0, 0);
    db.sendMail(withSword);
    db.sendMail(note);
    db.sendMail(coins);
    context.update(now);
    auto mine = db.loadMail(7);
    assert(db.mailById(901).isNull && db.mailById(902).isNull, "both gone from the receiver");
    // Money comes back too ("returned to the sender", WoWWiki "Mail"); it was lost.
    assert(mine.canFind!(m => m.money == 25 && m.checked == mailReturned), "the coins back to their sender");
    mine = mine.filter!(m => m.itemGuid).array;
    assert(mine.length == 1 && mine[0].itemGuid == 5001 && mine[0].checked == mailReturned, "the sword back to its sender");
    foreach (m; db.loadMail(7))
        if (!m.itemGuid)
            db.deleteMail(m.id);
    assert(!db.looseItem(5001).isNull);

    // Returned once already: next time it is deleted, with the sword.
    auto back = mine[0];
    db.deleteMail(back.id);
    back.expireTime = past;
    db.sendMail(back);
    import core.time : hours;

    now += 2.hours;
    context.update(now);
    assert(db.loadMail(7).length == 0 && db.loadMail(8).length == 0 && db.looseItem(5001).isNull, "deleted");
}
