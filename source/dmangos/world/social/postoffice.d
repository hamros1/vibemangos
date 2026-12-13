/**
 * Mail and auctions settled outside a session: mail posted (by the game, a script, the auction house), auctions
 * over settled once a minute, old mail returned or deleted once an hour, by one node of the cluster
 * (`WorldContext.postOffice`).
 */
module dmangos.world.social.postoffice;

import core.time : MonoTime;
import dmangos.world.social.auctionhouse;
import dmangos.world.data.database : MailRecord;
import dmangos.clientversion : isTbc;
import dmangos.protocol.auction : bidderNotification, ownerNotification;
import dmangos.protocol.mail : receivedMail;
import dmangos.world.data.database : MailItem;
import dmangos.world.social.auctionbot : AuctionBot;
import std.typecons : Flag, No, Yes;

/// See the module documentation.
final class PostOffice
{
    import dmangos.world.social.group : GroupDirectory;
    import dmangos.world.core.idsource : IdSource;
    import dmangos.world.core.worldenvironment : WorldEnvironment;

    private WorldEnvironment env;
    private IdSource ids;
    private GroupDirectory players;
    static if (!isTbc)
        private AuctionBot auctionBot;

    /// The post: what it runs on (`env`), where mail ids come from (`ids`), and how a player on any node is told
    /// (`players`).
    this(WorldEnvironment env, IdSource ids, GroupDirectory players)
    {
        this.env = env;
        this.ids = ids;
        this.players = players;
        static if (!isTbc)
            auctionBot = new AuctionBot(env, ids, players, this);
    }

    /**
     * Posts a letter: into the database, delivered after `delay` seconds; the
     * receiver, if online on any node and it is delivered now, hears of it.
     */
    void postMail(MailRecord mail, uint delay)
    {
        import dmangos.world.session.opcodes : Opcode;

        mail = addressMail(mail, delay);
        env.worldDatabase.sendMail(mail);
        if (delay == 0)
            players.deliverTo(mail.receiver, receivedMail());
    }

    private MailRecord addressMail(MailRecord mail, uint delay)
    {
        mail.id = ids.nextMailId();
        mail.deliverTime = env.unixTime + delay;
        mail.expireTime = mail.deliverTime + (mail.cod ? 3 : 30) * 24 * 60 * 60;
        return mail;
    }

    /**
     * A mail from the auction house of `a` (the house as its sender): its subject
     * says what happened; `money`, the auctioned item (handed to the receiver) and a body as given.
     * A note with neither money nor item comes an hour later.
     */
    void auctionMail(uint receiver, const ref AuctionRecord a, AuctionMail what, uint money, Flag!"withItem" withItem,
        string body = null)
    {
        static if (!isTbc)
            if (auctionBot.owns(receiver))
            {
                // The bot's: server gold and stock nobody should collect. Its item goes; its gold is not made.
                if (withItem && a.itemGuid)
                    env.worldDatabase.deleteLooseItem(a.itemGuid);
                return;
            }
        auto m = auctionLetter(receiver, a, what, money);
        if (body.length)
        {
            m.itemTextId = ids.nextMailId();
            env.worldDatabase.saveItemText(m.itemTextId, body);
        }
        if (withItem && a.itemGuid)
        {
            m.items = [MailItem(a.itemGuid, a.itemEntry)];
            auto item = env.worldDatabase.looseItem(a.itemGuid);
            if (!item.isNull)
                env.worldDatabase.saveLooseItem(item.get, receiver); // now the receiver's
        }
        // An hour on: a letter of no item nor money; 2.4.3's sale (patch 2.2.0: "Auction House sale mails are delayed
        // one hour").
        const delayed = (!withItem && !money) || (isTbc && what == AuctionMail.successful);
        postMail(m, delayed ? 60 * 60 : 0);
    }

    private static MailRecord auctionLetter(uint receiver, const ref AuctionRecord auction, AuctionMail what,
        uint money)
    {
        enum ubyte mailAuction = 2, stationeryAuction = 62;
        enum uint checkCopied = 0x04;
        MailRecord mail;
        mail.messageType = mailAuction;
        mail.stationery = stationeryAuction;
        mail.sender = auction.houseId;
        mail.receiver = receiver;
        mail.subject = auctionMailSubject(auction, what);
        mail.money = money;
        mail.checked = checkCopied;
        return mail;
    }

    /// The house of an auction (Stormwind's if it is not known).
    const(AuctionHouseEntry)* auctionHouse(uint houseId)
    {
        auto house = env.clientData.auctionHouses.lookup(houseId);
        return house !is null ? house : env.clientData.auctionHouses.lookup(1);
    }

    /**
     * An auction won, once it is out of the table: the seller gets the bid and its
     * deposit back less the house's cut, the buyer the item, and both hear of it if they are
     * online.
     */
    void auctionSold(const ref AuctionRecord a)
    {
        import std.format : format;
        import dmangos.world.session.opcodes : Opcode;

        const house = auctionHouse(a.houseId);
        const cut = house is null ? 0 : a.cut(*house, env.settings.rateAuctionCut);
        players.deliverTo(a.owner, ownerNotification(a, sold: true));
        auctionMail(a.owner, a, AuctionMail.successful, a.bid + a.deposit - cut, No.withItem,
            format!"%16x:%s:%s:%s:%s"(a.bidder, a.bid, a.buyout, a.deposit, cut));
        players.deliverTo(a.bidder, bidderNotification(a, won: true));
        auctionMail(a.bidder, a, AuctionMail.won, 0, Yes.withItem, format!"%16x:%s:%s"(a.owner, a.bid, a.buyout));
    }

    /// An auction expired: nobody bid; the item goes back to the seller.
    void auctionExpired(const ref AuctionRecord a)
    {
        import dmangos.world.session.opcodes : Opcode;

        players.deliverTo(a.owner, ownerNotification(a, sold: false));
        auctionMail(a.owner, a, AuctionMail.expired, 0, Yes.withItem);
    }

    /// Outbid: the bid of `old` (the auction as it was) back to its bidder.
    void auctionOutbid(const ref AuctionRecord old)
    {
        announceOutbid(old);
        auctionMail(old.bidder, old, AuctionMail.outbidded, old.bid, No.withItem);
    }

    /// Prepare the same refund before committing it with an automated bid.
    package MailRecord outbidRefund(const ref AuctionRecord old)
    {
        return addressMail(auctionLetter(old.bidder, old, AuctionMail.outbidded, old.bid), 0);
    }

    /// Notify the outbid bidder after an automated bid and its refund have both committed.
    package void outbidRefundCommitted(const ref AuctionRecord old)
    {
        announceOutbid(old);
        players.deliverTo(old.bidder, receivedMail());
    }

    private void announceOutbid(const ref AuctionRecord old)
    {
        players.deliverTo(old.bidder, bidderNotification(old, won: false));
    }

    /// The auctions over are settled (here only on the coordinator, or alone).
    package void settleAuctions()
    {
        foreach (ref a; env.worldDatabase.expiredAuctions(env.unixTime))
        {
            if (!env.worldDatabase.deleteAuction(a.id, a.bid))
                continue; // settled meanwhile (bought out)
            if (a.bid)
                auctionSold(a);
            else
                auctionExpired(a);
        }
    }

    package MonoTime lastAuctionCheck, lastMailCheck;

    /**
     * Each tick, on one node: auctions over are settled once a minute, first at the first tick, and old mail once an
     * hour. (Not `now - init`: MonoTime counts from the machine's start, so that is its uptime, and an hour's check
     * would wait for the first hour after a reboot.)
     */
    void update(MonoTime now)
    {
        import core.time : minutes, seconds;

        if (lastAuctionCheck == MonoTime.init || now - lastAuctionCheck >= 60.seconds)
        {
            lastAuctionCheck = now;
            settleAuctions();
        }
        if (lastMailCheck == MonoTime.init || now - lastMailCheck >= 60.minutes)
        {
            lastMailCheck = now;
            settleOldMail();
        }
        static if (!isTbc)
            auctionBot.update(now);
    }

    /**
     * Old mail: a player's letter with an item, not returned or paid for
     * before, goes back to its sender for 30 days more; every other one whose time is up is deleted,
     * with its item and its body.
     */
    package void settleOldMail()
    {
        enum uint checkReturned = 0x02, checkCodPayment = 0x08;
        foreach (ref m; env.worldDatabase.expiredMail(env.unixTime))
        {
            env.worldDatabase.deleteMail(m.id);
            // "After the expiry period the mail is returned to the sender" with its item or money; the auction
            // house's and NPCs' is discarded (WoWWiki "Mail", 2006-11; docs/FORMULAS.md "Mail").
            if ((m.items.length || m.money) && m.messageType == 0 && m.sender
                && !(m.checked & (checkReturned | checkCodPayment)))
            {
                MailRecord back;
                back.money = m.money;
                back.sender = m.receiver;
                back.receiver = m.sender;
                back.subject = m.subject;
                back.itemTextId = m.itemTextId;
                back.items = m.items.dup;
                back.checked = checkReturned;
                foreach (ref carried; back.items)
                    if (auto item = env.worldDatabase.looseItem(carried.guid))
                        env.worldDatabase.saveLooseItem(item.get, back.receiver);
                postMail(back, 0);
                continue;
            }
            foreach (ref carried; m.items)
                env.worldDatabase.deleteLooseItem(carried.guid);
        }
    }
}
