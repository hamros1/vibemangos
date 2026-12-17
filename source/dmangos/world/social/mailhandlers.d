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
 */
module dmangos.world.social.mailhandlers;

import std.typecons : Flag, No, Yes;
import dmangos.world.social.chatstyle : redSystemLine;

import dmangos.protocol.packet : ClientGuid;

import dmangos.protocol.mail : ClientItemTextQuery, ClientMailAction, ClientSendMail;

import dmangos.world.core.money : Copper;
import dmangos.world.character.inventory : savedEnchantments;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.world.character.inventory : Item;
import dmangos.protocol.mail : ClientMailTakeItem, itemTextByItem, itemTextQueryResponse, queryNextMailTime;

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

/// 3.3.5a's "Account-bound items can only be given to your own characters" (TrinityCore 3.3.5 `EQUIP_ERR_NOT_SAME_ACCOUNT`).
enum uint equipErrorNotSameAccount = 82;

/**
 * 3.3.5a: whether `item` is bound to its account (an heirloom: `ITEM_FLAG_IS_BOUND_TO_ACCOUNT`, 0x08000000), so it
 * may be mailed, bound, to the sender's own characters (TrinityCore 3.3.5 `HandleSendMail`); never traded.
 */
bool accountBound(const Item item)
{
    static if (isWotlk)
        return item.proto !is null && (item.proto.flags & 0x0800_0000) != 0;
    else
        return false;
}

/// Bits of a letter's `checked` column.
enum uint mailRead = 0x01, mailReturned = 0x02, mailCopied = 0x04, mailCodPayment = 0x08, mailHasBody = 0x10;

/// The item template of the Plain Letter a body is copied to.
enum uint mailBodyItem = 8383;

/// The postage of a letter: 30 copper; 2.4.3's, 30 an item it carries (the cores' count: CMaNGOS-tbc
/// `HandleSendMail`).
enum uint postage = 30;

/// 2.4.3: the most items a letter carries.
enum maxMailItems = isTbc ? 12 : 1;

/// The most money a letter can carry: what a purse can hold (`Copper.max`).
enum uint maxMailMoney = int.max;

/// See the module documentation.
final class Mailbox
{
    import dmangos.world.character : Character;
    import dmangos.world.session : Handles, WorldState;

    import dmangos.world.social.postoffice : PostOffice;
    import dmangos.world.core.worldenvironment : WorldEnvironment;

    private Character me;
    private WorldEnvironment env;
    private PostOffice postOffice;
    private uint delegate() nextMailId;
    private void delegate() settlementUncertain;

    /// `me`'s mailbox: what it runs on (`env`), the post that delivers (`postOffice`), and where mail ids come from.
    this(Character me, WorldEnvironment env, PostOffice postOffice, uint delegate() nextMailId,
        void delegate() settlementUncertain)
    {
        this.me = me;
        this.env = env;
        this.postOffice = postOffice;
        this.nextMailId = nextMailId;
        this.settlementUncertain = settlementUncertain;
    }

    import dmangos.world.core.money : Copper;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.log : info;
    import dmangos.world.data.clientdata : Team;
    import dmangos.world.data.database : MailItem, MailRecord;
    import dmangos.world.core.defines : nullBag, nullSlot;
    import dmangos.world.objects.gameobject : GameObject;
    import dmangos.world.character.inventory : InventoryResult, Item, ItemPosCount, ItemState;
    import dmangos.world.social.mailhandlers;
    import dmangos.world.core.names : normalizePlayerName;
    import dmangos.world.session.opcodes;
    import dmangos.world.objects.updatefields;

package(dmangos.world):
    /// Whether `guid` is a mailbox (game object type 19) within reach.
    bool nearMailbox(ulong guid)
    {
        enum uint typeMailbox = 19;
        auto box = cast(GameObject) me.map.findObject(guid);
        if (box is null || box.template_.type != typeMailbox)
            return false;
        const a = me.state.position, b = box.position;
        return a.distanceSq(b) <= 10.0f ^^ 2;
    }

    /// Tells the client how a mail action went.
    void sendMailResult(uint mailId, MailAction action, MailError error, uint equipError = 0, uint itemGuid = 0,
        uint itemCount = 0)
    {
        me.deliver(imported!"dmangos.protocol.mail".sendMailResult(mailId, action, error, equipError, itemGuid, itemCount));
    }

    /**
     * Posts a letter: into the database, delivered after `delay` seconds; the
     * receiver, if online here and it is delivered now, hears of it.
     */
    package(dmangos.world) void postMail(MailRecord mail, uint delay)
    {
        postOffice.postMail(mail, delay);
    }

    /// The player sends a letter: checked, paid for, and posted.
    @Handles(Opcode.CMSG_SEND_MAIL, WorldState.inWorld)
    void handleSendMail(const ClientSendMail request)
    {
        const mailbox = request.mailbox;
        string receiverName = request.receiver;
        const subject = request.subject, body = request.body_;
        ulong[] itemGuids; // 2.4.3's letter carries up to 12
        static if (isTbc)
        {
            foreach (ref attached; request.items)
                itemGuids ~= attached.guid;
        }
        else if (request.item)
            itemGuids ~= request.item;
        const money = request.money, cod = request.cashOnDelivery;
        if (!nearMailbox(mailbox) || receiverName.length == 0)
            return;
        if (me.state.selfFound) // (Hardcore's Self-Found: no mail with players)
            return me.deliver(redSystemLine("Self-Found players cannot send mail."));
        if (itemGuids.length > maxMailItems)
            return sendMailResult(0, MailAction.send, MailError.tooManyAttachments);
        const receiver = normalizePlayerName(receiverName) ? env.worldDatabase.characterGuid(receiverName) : 0;
        if (receiver == 0)
            return sendMailResult(0, MailAction.send, MailError.recipientNotFound);
        if (receiver == me.state.lowGuid)
            return sendMailResult(0, MailAction.send, MailError.cannotSendToSelf);
        // As money: a uint sum near uint.max would wrap, and a wrapped sum would pass this check for free.
        const cost = Copper(money) + Copper(postage * cast(uint)(itemGuids.length > 1 ? itemGuids.length : 1));
        if (money > maxMailMoney || !me.state.canAfford(cost))
            return sendMailResult(0, MailAction.send, MailError.notEnoughMoney);
        const raceAccount = env.worldDatabase.characterRaceAccount(receiver);
        if (env.clientData.teamForRace(cast(ubyte) raceAccount[0]) != env.clientData.teamForRace(me.state.race)
            && !me.isStaff)
            return sendMailResult(0, MailAction.send, MailError.notYourTeam);
        if (env.worldDatabase.loadMail(receiver).length > 100)
            return sendMailResult(0, MailAction.send, MailError.recipientCapReached);
        Item[] items;
        foreach (k, guid; itemGuids)
        {
            import std.algorithm.searching : canFind;

            auto item = me.trading.itemByGuid(guid);
            if (item !is null && accountBound(item) && raceAccount[1] != me.account.id)
                return sendMailResult(0, MailAction.send, MailError.equipError, equipErrorNotSameAccount);
            if (item is null || !me.trading.canBeTraded(item, accountBound(item)) || item.values[ITEM_FIELD_DURATION]
                    || itemGuids[0 .. k].canFind(guid))
                return sendMailResult(0, MailAction.send, MailError.attachmentInvalid);
            items ~= item;
        }
        MailRecord mail;
        mail.sender = me.state.lowGuid;
        mail.receiver = receiver;
        mail.subject = subject;
        mail.money = money;
        mail.cod = items.length == 0 ? 0 : cod;
        mail.checked = body.length ? mailHasBody : mailCopied;
        if (body.length)
            mail.itemTextId = nextMailId();
        // Anniversary realms deliver mail between characters on the same account immediately.
        const delay = items.length && raceAccount[1] != me.account.id ? env.settings.mailDeliveryDelay : 0;
        commitPlayerMail(postOffice.addressMail(mail, delay), items, body, cost);
    }

    private void commitPlayerMail(MailRecord mail, Item[] items, string body, Copper cost)
    {
        import dmangos.mysql : DatabaseException, TransactionLost;
        import dmangos.world.character : AlreadySaved, InventorySave;
        import dmangos.world.character.inventory : ItemChange;
        import dmangos.world.data.database : InventorySettlement;
        import std.uuid : randomUUID;

        InventorySettlement payment = {owner: me.state.lowGuid, money: (me.state.money - cost).amount,
            playerBytes2: me.state.values[PLAYER_BYTES_2]};
        foreach (item; items)
        {
            auto record = item.record;
            mail.items ~= MailItem(record.guid, record.entry);
            record.bag = 0;
            payment.changes ~= ItemChange(ItemState.removed, record);
        }
        me.flushInventory();
        try
        {
            if (!env.worldDatabase.settlePlayerMail(randomUUID().toString(), payment, mail, body, &env.canWrite))
                return sendMailResult(0, MailAction.send, MailError.internalError);
        }
        catch (TransactionLost error)
        {
            settlementUncertain();
            throw error;
        }
        catch (DatabaseException error)
        {
            sendMailResult(0, MailAction.send, MailError.internalError);
            throw error;
        }
        foreach (item; items)
            me.state.inventory.destroy(item.bagSlot, item.slot);
        me.state.pay(cost);
        me.flushInventory(InventorySave(AlreadySaved()));
        sendMailResult(0, MailAction.send, MailError.ok);
        postOffice.notifyMailDelivered(mail);
        info!"%s: '%s' mailed %s (items %s, %s copper, %s on delivery)"(me.remoteAddress, me.state.name,
            mail.receiver, mail.items, mail.money, mail.cod);
    }

    /// Whether `mail` is another player's letter to a Self-Found player, who takes nothing from one.
    bool fromPlayerToSelfFound(const ref MailRecord mail)
    {
        return me.state.selfFound && mail.messageType == 0 && mail.sender != me.state.lowGuid;
    }

    /// The player's letter `id`, delivered; null otherwise.
    MailRecord* deliveredMail(uint id)
    {
        auto found = env.worldDatabase.mailById(id);
        if (found.isNull || found.get.receiver != me.state.lowGuid || found.get.deliverTime > env.unixTime)
            return null;
        auto mail = new MailRecord;
        *mail = found.get;
        return mail;
    }

    /// The player opens its mailbox: the delivered letters, 50 at most.
    @Handles(Opcode.CMSG_GET_MAIL_LIST, WorldState.inWorld)
    void handleGetMailList(const ClientGuid request)
    {
        if (!nearMailbox(request.guid))
            return;
        const now = env.unixTime;
        import dmangos.protocol.mail : mailList, MailItemShown, MailShown;

        MailShown[] shown;
        size_t total;
        foreach (ref m; env.worldDatabase.loadMail(me.state.lowGuid))
        {
            if (m.deliverTime > now)
                continue;
            if (++total > 50)
                continue; // counted, not listed
            MailItemShown[] items;
            foreach (ref carried; m.items)
            {
                const item = env.worldDatabase.looseItem(carried.guid);
                if (item.isNull)
                    continue;
                const proto = item.get.entry in env.worldData.items;
                items ~= MailItemShown(carried.guid, item.get.entry, cast(uint) item.get.randomPropertyId,
                    proto is null || item.get.randomPropertyId >= 0 ? 0u : env.worldData.suffixFactor(*proto),
                    item.get.count, proto is null ? 0u : proto.maxDurability, item.get.durability,
                    savedEnchantments(item.get.enchantments));
            }
            shown ~= MailShown(m.id, m.messageType, m.sender, m.subject, m.itemTextId, uint(m.stationery), items,
                m.money, m.cod, m.checked, cast(float)(m.expireTime - now) / (24 * 60 * 60), m.templateId);
            static if (isWotlk) // 3.3.5a shows the body in the list
                shown[$ - 1].body_ = m.itemTextId ? env.worldDatabase.itemText(m.itemTextId) : "";
        }
        me.deliver(mailList(shown, total));
    }

    /// The player takes a letter's money.
    @Handles(Opcode.CMSG_MAIL_TAKE_MONEY, WorldState.inWorld)
    void handleMailTakeMoney(const ClientMailAction request)
    {
        if (!nearMailbox(request.mailbox))
            return;
        auto mail = deliveredMail(request.id);
        if (mail is null || fromPlayerToSelfFound(*mail))
            return sendMailResult(request.id, MailAction.moneyTaken, MailError.internalError);
        if (ulong(me.state.money.amount) + mail.money > Copper.max.amount) // the purse cannot hold it: it stays in the letter
            return isTbc ? sendMailResult(request.id, MailAction.moneyTaken, MailError.equipError, InventoryResult.tooMuchGold)
                : sendMailResult(request.id, MailAction.moneyTaken, MailError.internalError);
        sendMailResult(request.id, MailAction.moneyTaken, MailError.ok);
        me.state.receive(Copper(mail.money));
        mail.money = 0;
        env.worldDatabase.updateMail(*mail);
        me.flushInventory(Yes.moneyChanged);
    }

    /// The player takes a letter's item: into the bags; cash on delivery paid, and mailed to the sender.
    @Handles(Opcode.CMSG_MAIL_TAKE_ITEM, WorldState.inWorld)
    void handleMailTakeItem(const ClientMailTakeItem request)
    {
        import std.algorithm.mutation : remove;

        if (!nearMailbox(request.mailbox))
            return;
        auto mail = deliveredMail(request.id);
        // Which: 2.4.3 names it; 1.12's letter has one.
        size_t which = 0;
        static if (isTbc)
            if (mail !is null)
                while (which < mail.items.length && mail.items[which].guid != request.item)
                    which++;
        if (mail is null || which >= mail.items.length || fromPlayerToSelfFound(*mail))
            return sendMailResult(request.id, MailAction.itemTaken, MailError.internalError);
        if (!me.state.canAfford(Copper(mail.cod)))
            return sendMailResult(request.id, MailAction.itemTaken, MailError.notEnoughMoney);
        const takenGuid = mail.items[which].guid;
        const record = env.worldDatabase.looseItem(takenGuid);
        const proto = record.isNull ? null : record.get.entry in env.worldData.items;
        if (proto is null)
            return sendMailResult(request.id, MailAction.itemTaken, MailError.internalError);
        auto item = Item.load(record.get, proto, me.state.guid);
        ItemPosCount[] dest;
        ubyte bagSlot;
        const result = me.state.inventory.canStore(nullBag, nullSlot, dest, item, No.swap, bagSlot);
        if (result != InventoryResult.ok)
            return sendMailResult(request.id, MailAction.itemTaken, MailError.equipError, result);
        if (!dest.length)
            return sendMailResult(request.id, MailAction.itemTaken, MailError.internalError);
        if (mail.cod)
        {
            MailRecord payment;
            payment.sender = me.state.lowGuid;
            payment.receiver = mail.sender;
            payment.subject = mail.subject;
            payment.money = mail.cod;
            payment.checked = mailCodPayment;
            postMail(payment, 0);
            me.state.pay(Copper(mail.cod));
            mail.cod = 0;
        }
        // 2.4.3 and 3.3.5a: the taken item named by its low guid, which the client finds in the letter by
        // (`CGMailInfo::RemoveItem`, baaronz/decomp; CMaNGOS-tbc `HandleMailTakeItem`); 1.12 its entry.
        const count = item.count;
        const named = isTbc ? takenGuid : item.entry;
        // A loose item has no inventory row. If it merges completely, its original item row must be deleted.
        if (me.state.inventory[dest[$ - 1].pos] is null)
            item.state = ItemState.new_;
        me.state.inventory.store(dest, item);
        mail.items = mail.items.remove(which);
        env.worldDatabase.updateMail(*mail);
        me.flushInventory(Yes.moneyChanged);
        sendMailResult(request.id, MailAction.itemTaken, MailError.ok, 0, named, count);
    }

    /// The player read a letter.
    @Handles(Opcode.CMSG_MAIL_MARK_AS_READ, WorldState.inWorld)
    void handleMailMarkAsRead(const ClientMailAction request)
    {
        if (!nearMailbox(request.mailbox))
            return;
        if (auto mail = deliveredMail(request.id))
        {
            // "if you read the mail, it'll only last for 3 days" (WoWWiki "Mail", 2006-11; docs/FORMULAS.md "Mail").
            // 2.4.3 keeps it its 30 days (2.1.3; CMaNGOS-tbc `HandleMailMarkAsRead` leaves its expiry alone).
            enum long readLasts = 3 * 24 * 60 * 60;
            static if (!isTbc)
                if (!(mail.checked & mailRead) && mail.expireTime > env.unixTime + readLasts)
                    mail.expireTime = env.unixTime + readLasts;
            mail.checked |= mailRead;
            env.worldDatabase.updateMail(*mail);
        }
    }

    /// The player deletes a letter: not one with cash on delivery.
    @Handles(Opcode.CMSG_MAIL_DELETE, WorldState.inWorld)
    void handleMailDelete(const ClientMailAction request)
    {
        if (!nearMailbox(request.mailbox))
            return;
        if (auto mail = deliveredMail(request.id))
        {
            if (mail.cod)
                return sendMailResult(request.id, MailAction.deleted, MailError.internalError);
            env.worldDatabase.deleteMail(request.id);
        }
        sendMailResult(request.id, MailAction.deleted, MailError.ok);
    }

    /// The player returns a letter: back to its sender with what is still in it.
    @Handles(Opcode.CMSG_MAIL_RETURN_TO_SENDER, WorldState.inWorld)
    void handleMailReturnToSender(const ClientMailAction request)
    {
        if (!nearMailbox(request.mailbox))
            return;
        auto mail = deliveredMail(request.id);
        if (mail is null)
            return sendMailResult(request.id, MailAction.returnedToSender, MailError.internalError);
        env.worldDatabase.deleteMail(request.id);
        if (mail.messageType == 0 && mail.sender)
        {
            MailRecord back;
            back.sender = me.state.lowGuid;
            back.receiver = mail.sender;
            back.subject = mail.subject;
            back.itemTextId = mail.itemTextId;
            back.money = mail.money;
            back.items = mail.items.dup;
            back.checked = mailReturned;
            foreach (ref carried; back.items)
                if (auto item = env.worldDatabase.looseItem(carried.guid))
                    env.worldDatabase.saveLooseItem(item.get, back.receiver);
            postMail(back, 0); // "Return mail arrives immediately" (WoWWiki "Mail", 2006-11)
        }
        sendMailResult(request.id, MailAction.returnedToSender, MailError.ok);
    }

    /// The player makes a letter's body an item: the body copied as a Plain Letter.
    @Handles(Opcode.CMSG_MAIL_CREATE_TEXT_ITEM, WorldState.inWorld)
    void handleMailCreateTextItem(const ClientMailAction request)
    {
        if (!nearMailbox(request.mailbox))
            return;
        auto mail = deliveredMail(request.id);
        if (mail is null || mail.itemTextId == 0)
            return sendMailResult(request.id, MailAction.madePermanent, MailError.internalError);
        ItemPosCount[] dest;
        const result = me.state.inventory.canStoreNew(nullBag, nullSlot, dest, mailBodyItem, 1);
        if (result != InventoryResult.ok)
            return sendMailResult(request.id, MailAction.madePermanent, MailError.equipError, result);
        if (auto letter = me.state.inventory.storeNew(dest, mailBodyItem))
        {
            letter.textId = mail.itemTextId;
            letter.values.set!ITEM_FIELD_CREATOR(ulong(mail.sender));
        }
        mail.checked |= mailCopied;
        env.worldDatabase.updateMail(*mail);
        me.flushInventory();
        sendMailResult(request.id, MailAction.madePermanent, MailError.ok);
    }

    /// The client asks for an item text: a body (of a letter, or of a Plain Letter).
    @Handles(Opcode.CMSG_ITEM_TEXT_QUERY, WorldState.inWorld)
    void handleItemTextQuery(const ClientItemTextQuery request)
    {
        static if (isWotlk) // asked for by the letter (one of the player's own)
        {
            auto letter = me.state.inventory.byGuid(request.item);
            const textId = letter is null ? 0 : letter.textId;
            const text = textId ? env.worldDatabase.itemText(textId) : null;
            me.deliver(itemTextByItem(request.item, textId != 0, text));
        }
        else
        {
            const text = env.worldDatabase.itemText(request.textId);
            me.deliver(itemTextQueryResponse(request.textId, text));
        }
    }

    /// The client asks when mail comes next: 0 if there is unread mail, else a day ago.
    @Handles(Opcode.MSG_QUERY_NEXT_MAIL_TIME, WorldState.inWorld)
    void handleQueryNextMailTime()
    {
        const now = env.unixTime;
        bool unread;
        foreach (ref m; env.worldDatabase.loadMail(me.state.lowGuid))
            if (m.deliverTime > now)
                postOffice.awaitMail(me.state.lowGuid, m.deliverTime); // (it was sent while the player was away)
            else if (!(m.checked & mailRead))
                unread = true;
        me.deliver(queryNextMailTime(unread));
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
    import dmangos.protocol.mail : MailAttachment;
    import dmangos.world.core.defines : nullBag, nullSlot;
    import dmangos.world.cluster.fencing : FencedDatabase;
    import dmangos.world.objects.gameobject : GameObject;
    import dmangos.world.character.inventory : InventoryResult, ItemPosCount;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8941, -140, 83));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8939, -140, 83));
    anduin.read();
    jaina.read();
    auto a = cast(PlayerState) anduin.session.state, j = cast(PlayerState) jaina.session.state;
    const mailbox = makeGuid(HighGuid.gameObject, 32349, 26880);
    assert(cast(GameObject) context.map(0).findObject(mailbox) !is null);
    ItemPosCount[] dest;
    assert(a.inventory.canStoreNew(nullBag, nullSlot, dest, itemJerky, 5) == InventoryResult.ok);
    auto jerky = a.inventory.storeNew(dest, itemJerky);
    a.receive(Copper(100));

    auto send = ClientSendMail(mailbox: mailbox, receiver: "jaina", subject: "Supper", body_: "Eat well.",
        stationery: 41, money: 10);
    static if (isTbc)
        send.items = [MailAttachment(0, jerky.fullGuid)];
    else
        send.item = jerky.fullGuid;
    anduin.session.character.flushInventory(Yes.moneyChanged);
    anduin.read();
    context.database = new FencedDatabase(db, () => false);
    anduin.write(Opcode.CMSG_SEND_MAIL, send);
    auto refused = ByteReader(bodyOf(anduin.read(), Opcode.SMSG_SEND_MAIL_RESULT));
    refused.skip(2 * uint.sizeof);
    assert(refused.read!uint == MailError.internalError);
    assert(a.money == Copper(100) && a.inventory.count(itemJerky) == 5 && db.itemOwners[jerky.guid] == a.lowGuid);
    assert(db.loadMail(j.lowGuid).length == 0 && db.moneySaves[a.lowGuid][0] == 100);
    context.database = db;

    anduin.write(Opcode.CMSG_SEND_MAIL, send);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_SEND_MAIL_RESULT));
    assert(a.money == Copper(60) && a.inventory.count(itemJerky) == 0, "the postage, the money and the jerky are gone");
    assert(jerky.guid !in db.itemOwners && !db.looseItem(jerky.guid).isNull && db.moneySaves[a.lowGuid][0] == 60);

    // Money near uint.max: money + postage wraps to almost nothing in 32 bits. Refused, nothing taken or sent.
    {
        const greedy = ClientSendMail(mailbox: mailbox, receiver: "jaina", subject: "Gold", stationery: 41,
            money: uint.max - postage + 1); // + 30 is 0 in 32 bits
        const mailsBefore = db.loadMail(j.data.guid).length;
        anduin.write(Opcode.CMSG_SEND_MAIL, greedy);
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
        auto r = ByteReader(bodyOf(jaina.read(), Opcode.SMSG_MAIL_LIST_RESULT));
        static if (isWotlk)
            r.read!uint; // total
        uint[] ids;
        foreach (_; 0 .. r.read!ubyte)
        {
            static if (isTbc)
            {
                auto letter = ByteReader(r.readBytes(r.read!ushort - ushort.sizeof));
                ids ~= letter.read!uint;
            }
            else
            {
                ids ~= r.read!uint;
                r.read!ubyte;
                r.read!ulong;
                r.readCString();
                r.readBytes(4 * 3 + 4 * 4 + 1 + 4 * 6 + 4 + 4);
            }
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
    {
        // 2.4.3 names the item taken
        auto take = onMail(ids[0]);
        static if (isTbc)
        {
            ByteWriter which;
            which.put(db.mails[ids[0]].items[0].guid);
            take ~= which.data;
        }
        jaina.write(Opcode.CMSG_MAIL_TAKE_ITEM, take);
    }
    jaina.read();
    assert(j.money == Copper(10) && j.inventory.count(itemJerky) == 5, "her jerky and money now");
    assert(db.itemOwners[jerky.guid] == j.lowGuid && db.looseItem(jerky.guid).isNull, "the item has a carried row");

    static if (!isWotlk)
    {
        const textId = db.mails[ids[0]].itemTextId;
        jaina.write(Opcode.CMSG_ITEM_TEXT_QUERY, ClientItemTextQuery(textId));
        auto r = ByteReader(bodyOf(jaina.read(), Opcode.SMSG_ITEM_TEXT_QUERY_RESPONSE));
        assert(r.read!uint == textId && r.readCString() == "Eat well.");
    }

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
    import dmangos.world.objects.gameobject : GameObject;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8941, -140, 83));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8939, -140, 83));
    anduin.read();
    jaina.read();
    auto a = cast(PlayerState) anduin.session.state, j = cast(PlayerState) jaina.session.state;
    const mailbox = makeGuid(HighGuid.gameObject, 32349, 26880);
    assert(cast(GameObject) context.map(0).findObject(mailbox) !is null);
    a.receive(Copper(100));
    anduin.write(Opcode.CMSG_SEND_MAIL,
        ClientSendMail(mailbox: mailbox, receiver: "jaina", subject: "Coins", stationery: 41, money: 10));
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
    static if (isTbc)
        assert(after.expireTime == mails[0].expireTime, "reading preserves the original expiry");
    else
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
    import dmangos.world.data.database : MailItem, MailRecord;
    import dmangos.world.character.inventory : ItemRecord;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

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
    auto withSword = MailRecord(901, 0, 41, 0, 7, 8, "a sword", 0, past, past, 0, 0, 0, [MailItem(5001, itemSword)]);
    auto note = MailRecord(902, 0, 41, 0, 7, 8, "hello", 0, past, past, 0, 0, 0);
    auto coins = MailRecord(903, 0, 41, 0, 7, 8, "coins", 0, past, past, 25, 0, 0);
    db.sendMail(withSword);
    db.sendMail(note);
    db.sendMail(coins);
    context.update(now);
    auto mine = db.loadMail(7);
    assert(db.mailById(901).isNull && db.mailById(902).isNull, "both gone from the receiver");
    // Money comes back too ("returned to the sender", WoWWiki "Mail"); it was lost.
    assert(mine.canFind!(m => m.money == 25 && m.checked == mailReturned), "the coins back to their sender");
    mine = mine.filter!(m => m.items.length).array;
    assert(mine.length == 1 && mine[0].items == [MailItem(5001, itemSword)] && mine[0].checked == mailReturned, "the sword back to its sender");
    foreach (m; db.loadMail(7))
        if (!m.items.length)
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
