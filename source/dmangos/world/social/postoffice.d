/**
 * Mail and auctions settled outside a session: mail posted (by the game, a script, the auction house), auctions
 * over settled once a minute, old mail returned or deleted once an hour, by one node of the cluster
 * (`WorldContext.postOffice`).
 */
module dmangos.world.social.postoffice;

import core.time : MonoTime;
import dmangos.world.social.auctionhouse;
import dmangos.world.data.database : AuctionDelivery, AuctionSettlement, MailRecord;
import dmangos.clientversion : isTbc, isWotlk;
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
        notifyMailDelivered(mail);
    }

    package MailRecord addressMail(MailRecord mail, uint delay)
    {
        mail.id = ids.nextMailId();
        mail.deliverTime = env.unixTime + delay;
        mail.expireTime = mail.deliverTime + (mail.cod ? 3 : 30) * 24 * 60 * 60;
        return mail;
    }

    package void notifyMailDelivered(const ref MailRecord mail)
    {
        if (mail.deliverTime <= env.unixTime)
            players.deliverTo(mail.receiver, receivedMail());
    }

    /**
     * A mail from the auction house of `a` (the house as its sender): its subject
     * says what happened; `money`, the auctioned item (handed to the receiver) and a body as given.
     * A note with neither money nor item comes an hour later.
     */
    package void prepareAuctionMail(ref AuctionSettlement settlement, uint receiver, const ref AuctionRecord a,
        AuctionMail what, uint money, Flag!"withItem" withItem, string body = null)
    {
        static if (!isTbc)
            if (auctionBot.owns(receiver))
                return;
        auto m = auctionLetter(receiver, a, what, money);
        if (body.length)
            m.itemTextId = ids.nextMailId();
        if (withItem && a.itemGuid)
        {
            settlement.itemRecipient = receiver;
            m.items = [MailItem(a.itemGuid, a.itemEntry)];
        }
        // An hour on: a letter of no item nor money; 2.4.3's sale (patch 2.2.0: "Auction House sale mails are delayed
        // one hour").
        const delayed = (!withItem && !money) || (isTbc && what == AuctionMail.successful);
        settlement.deliveries ~= AuctionDelivery(addressMail(m, delayed ? 60 * 60 : 0), body);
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

    /// The seller receives the bid and deposit less the cut, and the buyer receives the item.
    package void prepareAuctionSale(ref AuctionSettlement settlement, const ref AuctionRecord a)
    {
        import std.format : format;

        const house = auctionHouse(a.houseId);
        const cut = house is null ? 0 : a.cut(*house, env.settings.rateAuctionCut);
        prepareAuctionMail(settlement, a.owner, a, AuctionMail.successful, a.bid + a.deposit - cut, No.withItem,
            format!"%16x:%s:%s:%s:%s"(a.bidder, a.bid, a.buyout, a.deposit, cut));
        prepareAuctionMail(settlement, a.bidder, a, AuctionMail.won, 0, Yes.withItem,
            format!"%16x:%s:%s"(a.owner, a.bid, a.buyout));
    }

    package bool commitAuction(const ref AuctionSettlement settlement)
    {
        import std.uuid : randomUUID;

        return env.worldDatabase.settleAuction(randomUUID().toString(), settlement, &env.canWrite);
    }

    package void auctionSoldCommitted(const ref AuctionRecord a)
    {
        players.deliverTo(a.owner, ownerNotification(a, sold: true));
        players.deliverTo(a.bidder, bidderNotification(a, won: true));
    }

    package void outbidRefundCommitted(const ref AuctionRecord old)
    {
        players.deliverTo(old.bidder, bidderNotification(old, won: false));
    }

    package void auctionMailCommitted(const ref AuctionSettlement settlement)
    {
        foreach (ref delivery; settlement.deliveries)
            notifyMailDelivered(delivery.mail);
    }

    /// The auctions over are settled (here only on the coordinator, or alone).
    package void settleAuctions()
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;

        foreach (ref a; env.worldDatabase.expiredAuctions(env.unixTime))
        {
            AuctionSettlement settlement;
            settlement.expected = a;
            const lost = a.itemGuid && env.worldDatabase.looseItem(a.itemGuid).isNull;
            if (lost) // nothing to hand over: the auction closes, a bidder's gold goes back
            {
                warning!"expired auction %s: its item %s is missing"(a.id, a.itemGuid);
                if (a.bid)
                    prepareAuctionMail(settlement, a.bidder, a, AuctionMail.cancelledToBidder, a.bid, No.withItem);
            }
            else if (a.bid)
                prepareAuctionSale(settlement, a);
            else
                prepareAuctionMail(settlement, a.owner, a, AuctionMail.expired, 0, Yes.withItem);
            try
            {
                if (!commitAuction(settlement))
                    continue;
            }
            catch (DatabaseException error)
            {
                warning!"cannot settle expired auction %s: %s"(a.id, error.msg);
                continue;
            }
            if (lost)
            {
                if (a.bid)
                    outbidRefundCommitted(a);
            }
            else if (a.bid)
                auctionSoldCommitted(a);
            else
                players.deliverTo(a.owner, ownerNotification(a, sold: false));
            auctionMailCommitted(settlement);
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
            static if (isWotlk) // the calendar's events go a month after their day (TrinityCore 3.3.5, as it starts)
                env.worldDatabase.purgeCalendar(env.unixTime - 30 * 24 * 60 * 60);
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
