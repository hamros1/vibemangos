/**
 * The guild packets of the 1.12 client (docs/PROTOCOL.md): the guild's query, info, roster, events and command
 * results; invitations; charters (petitions); the tabard designer.
 */
module dmangos.protocol.guild;

import dmangos.serialization;
import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.protocol.opcodes : Opcode;
import dmangos.clientversion : isTbc, isWotlk;
import std.typecons : Flag;

/// The guild command a `SMSG_GUILD_COMMAND_RESULT` answers.
enum GuildCommand : uint
{
    create = 0x00,
    invite = 0x01,
    quit = 0x03,
    founder = 0x0E,
}

/// The errors of `SMSG_GUILD_COMMAND_RESULT`.
enum GuildError : uint
{
    noMoreInGuild = 0x00,
    internal = 0x01,
    alreadyInGuild = 0x02,
    alreadyInGuildS = 0x03,
    invitedToGuild = 0x04,
    alreadyInvitedS = 0x05,
    nameInvalid = 0x06,
    nameExistsS = 0x07,
    leaderLeave = 0x08,
    permissions = 0x08,
    notInGuild = 0x09,
    notInGuildS = 0x0A,
    playerNotFoundS = 0x0B,
    notAllied = 0x0C,
    rankTooHighS = 0x0D,
    rankTooLowS = 0x0E,
}

/// The events of `SMSG_GUILD_EVENT`.
enum GuildEvent : ubyte
{
    promotion = 0x00,
    demotion = 0x01,
    motd = 0x02,
    joined = 0x03,
    left = 0x04,
    removed = 0x05,
    leaderIs = 0x06,
    leaderChanged = 0x07,
    disbanded = 0x08,
    tabardChange = 0x09,
    signedOn = 0x0C,
    signedOff = 0x0D,
}

/// What a guild's event log records (`GuildEventLogTypes`). The 1.12 client has no way to ask for it: it is the
/// server's, kept in `guild_eventlog` as CMaNGOS keeps it (who invited whom, joined, was promoted or demoted, removed, left).
enum GuildEventLogType : ubyte
{
    invitePlayer = 1,
    joinGuild = 2,
    promotePlayer = 3,
    demotePlayer = 4,
    uninvitePlayer = 5,
    leaveGuild = 6,
}

/// The fewest and the most ranks a guild has.
enum uint minRanks = 5, maxRanks = 10;

/// The events a guild's log keeps (`GUILD_EVENTLOG_MAX_RECORDS`, and `Guild.EventLogRecordsCount`'s only value): the
/// rows are a ring of so many places.
enum uint guildEventLogMax = 100;

/// `SMSG_GUILD_COMMAND_RESULT`: `command` on `text` came to `result`.
Packet guildCommandResult(GuildCommand command, string text, GuildError result)
{
    ByteWriter w;
    w.put(cast(uint) command);
    w.putCString(text);
    w.put(cast(uint) result);
    return Packet(Opcode.SMSG_GUILD_COMMAND_RESULT, w.data);
}

/// `SMSG_GUILD_EVENT`: `event` with up to three strings, and a guid (0: none).
Packet guildEvent(GuildEvent event, const(string)[] strings, ulong guid = 0)
{
    ByteWriter w;
    w.put(cast(ubyte) event);
    w.put(cast(ubyte) strings.length);
    foreach (s; strings)
        w.putCString(s);
    if (guid)
        w.put(guid);
    return Packet(Opcode.SMSG_GUILD_EVENT, w.data);
}

/// `SMSG_GUILD_QUERY_RESPONSE`: the guild's name, ten rank names, its tabard (`record`: a guild's `id`, `name`,
/// `ranks`' `name`s and `emblem`, as `dmangos.world.data.database.GuildRecord` has them).
Packet guildQueryResponse(Guild)(const ref Guild record)
{
    ByteWriter w;
    w.put(record.id);
    w.putCString(record.name);
    foreach (i; 0 .. maxRanks)
        w.putCString(i < record.ranks.length ? record.ranks[i].name : "");
    foreach (part; record.emblem)
        w.put(part);
    return Packet(Opcode.SMSG_GUILD_QUERY_RESPONSE, w.data);
}

/// `SMSG_GUILD_INFO`: the guild's name, when it was founded, its members and their accounts.
Packet guildInfo(string name, uint day, uint month, uint year, uint members, uint accounts)
{
    ByteWriter w;
    w.putCString(name);
    static if (isWotlk) // one packed date (the client's `WowTime`); the weekday and time of day are not shown
        w.put((year - 2000) << 24 | (month - 1) << 20 | (day - 1) << 14);
    else
    {
        w.put(day);
        w.put(month);
        w.put(year);
    }
    w.put(members);
    w.put(accounts);
    return Packet(Opcode.SMSG_GUILD_INFO, w.data);
}

/// A member as `guildRoster` lists them.
struct RosterMember
{
    ulong guid;
    bool online;
    string name;
    uint rank;
    ubyte level, classId;
    uint zone;
    float daysOffline; /// sent only for a member offline
    string publicNote, officerNote;
    ubyte gender;       /// 2.4.3 shows it
}

/// `SMSG_GUILD_ROSTER`: the message of the day, the guild's info, its ranks' rights, its members.
Packet guildRoster(string motd, string info, const(uint)[] rankRights, const(RosterMember)[] members,
    const(uint[13])[] rankBank = null)
{
    ByteWriter w;
    w.put(cast(uint) members.length);
    w.putCString(motd);
    w.putCString(info);
    w.put(cast(uint) rankRights.length);
    foreach (i, rights; rankRights)
    {
        w.put(rights);
        // 2.4.3: the rank's gold a day from the guild bank, and each of its six tabs' rights and items a day
        // (CMaNGOS-tbc and OregonCore `Guild::Roster`)
        static if (isTbc)
        {
            foreach (word; i < rankBank.length ? rankBank[i] : (uint[13]).init)
                w.put(word);
        }
    }
    foreach (ref m; members)
    {
        w.put(m.guid);
        w.put(cast(ubyte) m.online);
        w.putCString(m.name);
        w.put(m.rank);
        w.put(m.level);
        w.put(m.classId);
        static if (isTbc)
            w.put(m.gender);
        w.put(m.zone);
        if (!m.online)
            w.put(m.daysOffline);
        w.putCString(m.publicNote);
        w.putCString(m.officerNote);
    }
    return Packet(Opcode.SMSG_GUILD_ROSTER, w.data);
}

/// `SMSG_GUILD_INVITE`: `inviter` asks this player into `guild`.
Packet guildInvite(string inviter, string guild)
{
    ByteWriter w;
    w.putCString(inviter);
    w.putCString(guild);
    return Packet(Opcode.SMSG_GUILD_INVITE, w.data);
}

/// `SMSG_GUILD_DECLINE`: `who` declined the invitation.
Packet guildDecline(string who)
{
    ByteWriter w;
    w.putCString(who);
    return Packet(Opcode.SMSG_GUILD_DECLINE, w.data);
}

/// `SMSG_PETITION_SHOWLIST`: the petitioner `npc`'s one charter: its item, model, price and signatures needed.
Packet petitionShowList(ulong npc, uint charter, uint displayId, uint cost, uint signsNeeded)
{
    ByteWriter w;
    w.put(npc);
    w.put(ubyte(1));
    w.put(uint(1));
    w.put(charter);
    w.put(displayId);
    w.put(cost);
    w.put(uint(isTbc ? 0 : 1)); // (2.4.3's guild charter: 0, CMaNGOS-tbc and OregonCore)
    w.put(signsNeeded);
    return Packet(Opcode.SMSG_PETITION_SHOWLIST, w.data);
}

/// `SMSG_PETITION_SHOW_SIGNATURES`: charter `charter` (of low guid `charterLow`), its owner and its signers.
Packet petitionShowSignatures(ulong charter, ulong owner, uint charterLow, const(ulong)[] signers)
{
    ByteWriter w;
    w.put(charter);
    w.put(owner);
    w.put(charterLow);
    w.put(cast(ubyte) signers.length);
    foreach (s; signers)
    {
        w.put(s);
        w.put(uint(0));
    }
    return Packet(Opcode.SMSG_PETITION_SHOW_SIGNATURES, w.data);
}

/**
 * `SMSG_PETITION_QUERY_RESPONSE`: what charter `charterLow` says: its owner, the guild's (or 2.4.3's arena team's)
 * name, the signatures needed. `arenaType`: 0 for a guild's charter, else the arena team's size.
 */
Packet petitionQueryResponse(uint charterLow, ulong owner, string name, uint signsNeeded, uint arenaType = 0)
{
    ByteWriter w;
    w.put(charterLow);
    w.put(owner);
    w.putCString(name);
    w.put(ubyte(0));
    // 2.4.3: the signatures needed twice, then 0, and at the end whether it is an arena team's (CMaNGOS-tbc and
    // OregonCore `SendPetitionQueryOpcode`)
    static if (isWotlk)
    {
        // the client's `CGPetition::Unpack` (baaronz/decomp): then deadline, issue, guild, classes, races, a u16,
        // the levels, the choices and ten empty texts, an id and the kind
        w.put(signsNeeded);
        w.put(signsNeeded);
        foreach (_; 0 .. 5)
            w.put(uint(0));
        w.put(ushort(0));
        foreach (_; 0 .. 3)
            w.put(uint(0));
        foreach (_; 0 .. 10)
            w.put(ubyte(0));
        w.put(uint(0));
        w.put(uint(arenaType != 0)); // 0: a guild's, 1: an arena team's
        return Packet(Opcode.SMSG_PETITION_QUERY_RESPONSE, w.data);
    }
    else
    {
    static if (isTbc)
    {
        w.put(signsNeeded);
        w.put(signsNeeded);
        w.put(arenaType); // (an arena charter's size: the client tells its charters apart by it)
    }
    else
    {
        w.put(uint(1));
        w.put(signsNeeded);
        w.put(signsNeeded);
    }
    foreach (_; 0 .. 4)
        w.put(uint(0));
    w.put(ushort(0));
    foreach (_; 0 .. 4)
        w.put(uint(0));
    static if (isTbc)
        w.put(uint(arenaType != 0)); // 0: a guild's, 1: an arena team's
    return Packet(Opcode.SMSG_PETITION_QUERY_RESPONSE, w.data);
    }
}

/// `SMSG_PETITION_SIGN_RESULTS`: `signer` signing `charter` came to `result`.
Packet petitionSignResults(ulong charter, ulong signer, uint result)
{
    ByteWriter w;
    w.put(charter);
    w.put(signer);
    w.put(result);
    return Packet(Opcode.SMSG_PETITION_SIGN_RESULTS, w.data);
}

/// `MSG_PETITION_DECLINE`: `who` declined to sign.
Packet petitionDecline(ulong who)
{
    ByteWriter w;
    w.put(who);
    return Packet(Opcode.MSG_PETITION_DECLINE, w.data);
}

/// `SMSG_TURN_IN_PETITION_RESULTS`
Packet turnInPetitionResults(uint result)
{
    ByteWriter w;
    w.put(result);
    return Packet(Opcode.SMSG_TURN_IN_PETITION_RESULTS, w.data);
}

/// `MSG_TABARDVENDOR_ACTIVATE`: the tabard designer `npc`'s window.
Packet tabardVendorActivate(ulong npc)
{
    ByteWriter w;
    w.put(npc);
    return Packet(Opcode.MSG_TABARDVENDOR_ACTIVATE, w.data);
}

/// `MSG_SAVE_GUILD_EMBLEM`: saving the emblem came to `result`.
Packet saveGuildEmblem(uint result)
{
    ByteWriter w;
    w.put(result);
    return Packet(Opcode.MSG_SAVE_GUILD_EMBLEM, w.data);
}

unittest
{
    assert(guildEvent(GuildEvent.motd, ["Hello"]).body_ == [2, 1, 'H', 'e', 'l', 'l', 'o', 0]);
    static struct Rank { string name; }
    static struct Guild { uint id; string name; Rank[] ranks; uint[5] emblem; }
    Guild r;
    r.id = 7;
    r.name = "Knights";
    const q = guildQueryResponse(r);
    assert(q.opcode == Opcode.SMSG_GUILD_QUERY_RESPONSE && q.body_[4 .. 12] == cast(const(ubyte)[]) "Knights\0");
}

/// `CMSG_GUILD_QUERY`
struct ClientGuildQuery
{
    uint id;
}

/// `CMSG_GUILD_CREATE`, `CMSG_GUILD_INVITE`, `CMSG_GUILD_REMOVE`, `CMSG_GUILD_LEADER`, `CMSG_GUILD_ADD_RANK`
struct ClientGuildName
{
    @CString string name;
}

/// `CMSG_PETITION_BUY`
struct ClientPetitionBuy
{
    ulong npc;
    uint unused;
    ulong unused2;
    @CString string name;
    /// 2.4.3: the charter chosen (1 a guild's; at an arena organizer 1, 2, 3 for 2v2, 3v3, 5v5), after zeros
    /// (CMaNGOS-tbc and OregonCore `HandlePetitionBuyOpcode`)
    @Remainder ubyte[] rest;

    /// ditto
    @property uint index() const
    {
        import dmangos.bytes : ByteReader;

        static if (isWotlk)
        {
            // 3.3.5a: a text, seven words, a half word, three words, ten texts, then the index (the client's
            // `CGPetition::Pack`, baaronz/decomp)
            auto r = ByteReader(rest);
            try
            {
                r.readCString();
                r.readBytes(7 * 4 + 2 + 3 * 4);
                foreach (_; 0 .. 10)
                    r.readCString();
                return r.read!uint;
            }
            catch (Exception)
                return 0;
        }
        else
        {
            enum offset = 10 * 4 + 2 + 1;
            if (rest.length < offset + 4)
                return 0;
            auto r = ByteReader(rest[offset .. $]);
            return r.read!uint;
        }
    }
}

/// `CMSG_PETITION_QUERY`
struct ClientPetitionQuery
{
    uint unused; // the guild: the charter's low guid
    ulong charter;
}

/// `CMSG_OFFER_PETITION`
struct ClientOfferPetition
{
    static if (isTbc)
        uint unknown; /// 2.4.3 (CMaNGOS-tbc and OregonCore `HandleOfferPetitionOpcode`)
    ulong charter;
    ulong target;
}

/// `CMSG_GUILD_RANK`
struct ClientGuildRank
{
    uint id;
    uint rights;
    @CString string name;
    static if (isTbc)
    {
        uint bankMoneyPerDay;  /// 2.4.3: the gold (copper) a day from the bank
        uint[12] tabs;         /// ditto: each tab's rights, then its items a day
    }
}

/// `CMSG_GUILD_BANKER_ACTIVATE` (2.4.3)
struct ClientGuildBankerActivate
{
    ulong vault;
    ubyte unknown;
}

/// `CMSG_GUILD_BANK_QUERY_TAB` (2.4.3)
struct ClientGuildBankQueryTab
{
    ulong vault;
    ubyte tab;
    ubyte unknown;
}

/// `CMSG_GUILD_BANK_DEPOSIT_MONEY`, `CMSG_GUILD_BANK_WITHDRAW_MONEY` (2.4.3)
struct ClientGuildBankMoney
{
    ulong vault;
    uint money;
}

/// `CMSG_GUILD_BANK_BUY_TAB` (2.4.3)
struct ClientGuildBankBuyTab
{
    ulong vault;
    ubyte tab;
}

/// `CMSG_GUILD_BANK_UPDATE_TAB` (2.4.3)
struct ClientGuildBankUpdateTab
{
    ulong vault;
    ubyte tab;
    @CString string name;
    @CString string icon;
}

/// `MSG_GUILD_BANK_LOG_QUERY`, `MSG_QUERY_GUILD_BANK_TEXT` (2.4.3): a tab (6 for the gold's log)
struct ClientGuildBankTab
{
    ubyte tab;
}

/// `CMSG_GUILD_BANK_SWAP_ITEMS` (2.4.3): bank to bank, or bank and bags; what follows depends on which
/// (`dmangos.world.social.guildbank.SwapRequest`).
struct ClientGuildBankSwapItems
{
    ulong vault;
    ubyte bankToBank;
    @Remainder ubyte[] rest;
}

/// `CMSG_SET_GUILD_BANK_TEXT` (2.4.3)
struct ClientSetGuildBankText
{
    ubyte tab;
    @CString @MaxLength(500) string text;
}

/// `CMSG_GUILD_INFO_TEXT`
struct ClientGuildInfoText
{
    @CString @MaxLength(500) string text;
}

/// `CMSG_GUILD_MOTD`: left out, the message of the day cleared.
struct ClientGuildMotd
{
    @Optional @CString string motd;
}

/// `CMSG_GUILD_SET_PUBLIC_NOTE`, `CMSG_GUILD_SET_OFFICER_NOTE`
struct ClientGuildNote
{
    @CString string name;
    @CString @MaxLength(31) string note;
}

/// `MSG_SAVE_GUILD_EMBLEM`: the emblem's style and colour, its border's style and colour, the background's colour.
struct ClientSaveGuildEmblem
{
    ulong vendor;
    uint[5] emblem;
}

// 2.4.3's guild bank (CMaNGOS-tbc `Guild::DisplayGuildBank*`, `HandleGuildPermissions`).

/**
 * `MSG_GUILD_EVENT_LOG_QUERY` (2.4.3): the newest hundred events, oldest first, each its type, who did it, to whom
 * (not for a joining or a leaving), the new rank (a promotion's or a demotion's) and its age in seconds (the 3.3.5a
 * client's `Packet_MSG_GUILD_EVENT_LOG_QUERY`, baaronz/decomp; CMaNGOS-tbc's `DisplayGuildEventLog` alike).
 * `events`: rows as `dmangos.world.data.database.GuildEventRecord` has them.
 */
Packet guildEventLog(Event)(const(Event)[] events, long now)
{
    if (events.length > guildEventLogMax)
        events = events[$ - guildEventLogMax .. $];
    ByteWriter w;
    w.put(cast(ubyte) events.length);
    foreach (ref e; events)
    {
        w.put(e.type);
        w.put(ulong(e.player1)); // (a player's guid: its low guid)
        if (e.type != GuildEventLogType.joinGuild && e.type != GuildEventLogType.leaveGuild)
            w.put(ulong(e.player2));
        if (e.type == GuildEventLogType.promotePlayer || e.type == GuildEventLogType.demotePlayer)
            w.put(e.newRank);
        w.put(cast(uint)(now > e.time ? now - e.time : 0));
    }
    return Packet(Opcode.MSG_GUILD_EVENT_LOG_QUERY, w.data.dup);
}

/// `MSG_GUILD_PERMISSIONS`: the player's rank and its rights, its gold left today, the tabs bought, and each of the
/// six tabs' rights and items left today.
Packet guildPermissions(uint rank, uint rights, uint moneyLeft, ubyte tabs, const uint[6] tabRights,
    const uint[6] slotsLeft)
{
    ByteWriter w;
    w.put(rank);
    w.put(rights);
    w.put(moneyLeft);
    w.put(tabs);
    foreach (i; 0 .. 6)
    {
        w.put(tabRights[i]);
        w.put(slotsLeft[i]);
    }
    return Packet(Opcode.MSG_GUILD_PERMISSIONS, w.data);
}

/// `MSG_GUILD_BANK_MONEY_WITHDRAWN`: the gold the player may still take today.
Packet guildBankMoneyLeft(uint left)
{
    ByteWriter w;
    w.put(left);
    return Packet(Opcode.MSG_GUILD_BANK_MONEY_WITHDRAWN, w.data);
}

/// An item in a guild bank slot as `SMSG_GUILD_BANK_LIST` shows it.
struct GuildBankSlotView
{
    ubyte slot;
    uint entry;             /// 0: empty
    int randomProperty;
    uint suffixFactor;
    ubyte count;
    uint permanentEnchantment;
    ubyte charges;
    uint[3] gems;           /// each socket's gem's enchantment (0: none)
}

/**
 * `SMSG_GUILD_BANK_LIST`: the bank's gold, tab `tab`, the items the player may take from it today; the tabs' names and
 * icons (`tabs` non-null); its 98 slots (`slots` non-null), each empty unless listed.
 */
Packet guildBankList(ulong money, ubyte tab, uint slotsLeft, const(string[2])[] tabs, Flag!"withTabs" withTabs,
    const(GuildBankSlotView)[] slots, Flag!"withSlots" withSlots)
{
    ByteWriter w;
    w.put(money);
    w.put(tab);
    w.put(slotsLeft);
    w.put(ubyte(withTabs));
    if (withTabs)
    {
        w.put(cast(ubyte) tabs.length);
        foreach (ref t; tabs)
        {
            w.putCString(t[0]);
            w.putCString(t[1]);
        }
    }
    if (!withSlots)
    {
        w.put(ubyte(0));
        return Packet(Opcode.SMSG_GUILD_BANK_LIST, w.data);
    }
    enum ubyte slotCount = 98;
    w.put(slotCount);
    foreach (ubyte i; 0 .. slotCount)
    {
        const(GuildBankSlotView)* item;
        foreach (ref s; slots)
            if (s.slot == i && s.entry)
                item = &s;
        w.put(i);
        w.put(item is null ? 0u : item.entry);
        if (item is null)
            continue;
        static if (isWotlk)
            w.put(uint(0)); // its flags
        w.put(item.randomProperty);
        if (item.randomProperty)
            w.put(item.suffixFactor);
        static if (isWotlk)
            w.put(uint(item.count));
        else
            w.put(item.count);
        w.put(item.permanentEnchantment);
        w.put(item.charges);
        ubyte gems;
        foreach (g; item.gems)
            if (g)
                ++gems;
        w.put(gems);
        foreach (ubyte socket, g; item.gems)
            if (g)
            {
                w.put(socket);
                w.put(g);
            }
    }
    return Packet(Opcode.SMSG_GUILD_BANK_LIST, w.data);
}

/// `MSG_QUERY_GUILD_BANK_TEXT`: a tab's text.
Packet guildBankTabText(ubyte tab, string text)
{
    ByteWriter w;
    w.put(tab);
    w.putCString(text);
    return Packet(Opcode.MSG_QUERY_GUILD_BANK_TEXT, w.data);
}

/// `MSG_GUILD_BANK_LOG_QUERY`: tab `tab`'s log (6: the gold's), its lines' ages counted from `now` (Unix time);
/// `events`: rows as `dmangos.world.data.database.GuildBankEventRecord` has them.
Packet guildBankLog(Event)(ubyte tab, const(Event)[] events, long now)
{
    enum ubyte moveItem = 3, moveItem2 = 7, moneyTab = 6;
    ByteWriter w;
    w.put(tab);
    ubyte count;
    foreach (ref e; events)
        if (e.tab == tab)
            ++count;
    w.put(count);
    foreach (ref e; events)
        if (e.tab == tab)
        {
            w.put(e.type);
            w.put(cast(ulong) e.player); // a player's guid (its high part 0)
            w.put(e.itemOrMoney);
            if (tab != moneyTab)
            {
                static if (isWotlk)
                    w.put(uint(e.count));
                else
                    w.put(e.count);
                if (e.type == moveItem || e.type == moveItem2)
                    w.put(e.destTab);
            }
            w.put(cast(uint)(now - e.time));
        }
    return Packet(Opcode.MSG_GUILD_BANK_LOG_QUERY, w.data);
}
