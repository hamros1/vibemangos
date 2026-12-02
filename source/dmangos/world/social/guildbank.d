/**
 * 2.4.3's guild bank: its tabs, bought with the guild master's gold; its gold, put in by any member and taken by a
 * rank with the right, up to the rank's gold a day; each rank's rights on each tab; the bank's log; each tab's
 * text (CMaNGOS-tbc `GuildHandler.cpp` and `Guild::*Bank*`). Each change runs as a guild change (`GuildWriter`: one
 * at a time across a cluster, the player's purse written in the same transaction).
 *
 * The items in its tabs are not kept yet: the tabs show empty.
 */
module dmangos.world.social.guildbank;

import dmangos.world.data.database : GuildBankEventRecord, GuildMemberRecord, GuildRankRecord;
import dmangos.world.social.guild : Guild, GuildRank, GuildRight;

/// The tabs a guild bank may have, and the slots of each.
enum ubyte bankTabCount = 6, bankSlotCount = 98;
/// The log of the bank's gold, as the log query names it.
enum ubyte moneyLogTab = bankTabCount;
/// The lines kept of each tab's log, and of the gold's.
enum size_t bankLogLength = 25;
/// No limit: the guild master's gold and items a day (`WITHDRAW_MONEY_UNLIMITED`, `WITHDRAW_SLOT_UNLIMITED`).
enum uint unlimited = uint.max;

/// A rank's rights on a tab (`GuildBankRights`).
enum uint bankViewTab = 0x01, bankPutItem = 0x02, bankUpdateText = 0x04, bankFullRights = 0xFF;

/// 2.4.3's rank rights over the bank's gold (CMaNGOS-tbc `GuildRankRights`).
enum uint rightWithdrawRepair = 0x40000, rightWithdrawGold = 0x80000;

/// What a guild bank's log says happened (`GuildBankEventLogTypes`).
enum GuildBankEventType : ubyte
{
    depositItem = 1,
    withdrawItem = 2,
    moveItem = 3,
    depositMoney = 4,
    withdrawMoney = 5,
    repairMoney = 6,
    moveItem2 = 7,
}

/// The price of tab `index` in gold (`GetGuildBankTabPrice`); 0 past the last.
uint bankTabPrice(uint index) pure nothrow @nogc @safe
{
    static immutable uint[bankTabCount] prices = [100, 250, 500, 1000, 2500, 5000];
    return index < bankTabCount ? prices[index] : 0;
}

/// A day of a member's takings, in minutes (CMaNGOS-tbc counts them so).
private enum uint dayMinutes = 24 * 60;

/// The gold `member` may still take from its guild's bank today, at `minutes` (Unix time in minutes).
uint moneyLeft(const Guild g, const ref GuildMemberRecord member, uint minutes) pure nothrow @safe
{
    if (member.rank == GuildRank.master)
        return unlimited;
    if (minutes > member.bank.moneyDayStart + dayMinutes)
        return member.rank < g.ranks.length ? g.ranks[member.rank].bankMoneyPerDay : 0;
    return member.bank.moneyLeft;
}

/// The items `member` may still take from tab `tab` today (none from a tab it may not see).
uint slotsLeft(const Guild g, const ref GuildMemberRecord member, uint tab, uint minutes) pure nothrow @safe
{
    if (member.rank == GuildRank.master)
        return unlimited;
    if (tab >= bankTabCount || member.rank >= g.ranks.length || !(g.ranks[member.rank].tabRights[tab] & bankViewTab))
        return 0;
    if (minutes - member.bank.tabDayStart[tab] >= dayMinutes)
        return g.ranks[member.rank].tabSlotsPerDay[tab];
    return member.bank.slotsLeft[tab];
}

/// `member` takes `amount` of gold: its day begun again if over, what is left of it lessened.
void takeMoney(const Guild g, ref GuildMemberRecord member, uint amount, uint minutes) pure nothrow @safe
{
    const left = moneyLeft(g, member, minutes);
    if (left == unlimited)
        return;
    if (minutes > member.bank.moneyDayStart + dayMinutes)
        member.bank.moneyDayStart = minutes;
    member.bank.moneyLeft = left - amount;
}

/// A line for the bank's log, kept with the newest `bankLogLength` of its tab's (or the gold's).
GuildBankEventRecord logBankEvent(Guild g, ubyte tab, GuildBankEventType type, uint player, uint itemOrMoney,
    long now, ubyte count = 0, ubyte destTab = 0)
{
    uint last;
    size_t ofTab;
    foreach (ref e; g.bankEvents)
        if (e.tab == tab)
        {
            last = e.logGuid;
            ++ofTab;
        }
    auto e = GuildBankEventRecord(ofTab ? last + 1 : 0, tab, type, player, itemOrMoney, count, destTab, now);
    if (ofTab >= bankLogLength)
        foreach (i, ref old; g.bankEvents)
            if (old.tab == tab)
            {
                g.bankEvents = g.bankEvents[0 .. i] ~ g.bankEvents[i + 1 .. $];
                break;
            }
    g.bankEvents ~= e;
    return e;
}

unittest
{
    import dmangos.world.data.database : GuildRecord;

    auto g = new Guild(GuildRecord.init);
    g.ranks = Guild.defaultRanks();
    g.ranks[GuildRank.member].bankMoneyPerDay = 500;
    g.ranks[GuildRank.member].tabRights[0] = bankViewTab;
    g.ranks[GuildRank.member].tabSlotsPerDay[0] = 3;
    auto m = GuildMemberRecord(8, GuildRank.member);
    enum uint day1 = 1_000_000, laterThatDay = day1 + 60, nextDay = day1 + dayMinutes + 1;
    assert(moneyLeft(g, m, day1) == 500, "a new day: the rank's gold");
    takeMoney(g, m, 200, day1);
    assert(moneyLeft(g, m, laterThatDay) == 300);
    takeMoney(g, m, 300, laterThatDay);
    assert(moneyLeft(g, m, laterThatDay) == 0 && moneyLeft(g, m, nextDay) == 500, "spent, until the next day");
    assert(slotsLeft(g, m, 0, day1) == 3 && slotsLeft(g, m, 1, day1) == 0, "a tab it may not see: none");
    auto master = GuildMemberRecord(7, GuildRank.master);
    assert(moneyLeft(g, master, day1) == unlimited && slotsLeft(g, master, 5, day1) == unlimited);
    foreach (i; 0 .. 30)
        logBankEvent(g, moneyLogTab, GuildBankEventType.depositMoney, 7, i, i);
    logBankEvent(g, 0, GuildBankEventType.depositItem, 7, 2589, 30, 5);
    assert(g.bankEvents.length == bankLogLength + 1 && g.bankEvents[0].itemOrMoney == 5);
    assert(bankTabPrice(0) == 100 && bankTabPrice(5) == 5000 && bankTabPrice(6) == 0);
}

/// See the module documentation.
final class GuildBanking
{
    import dmangos.protocol.guild : ClientGuildBankBuyTab, ClientGuildBankerActivate, ClientGuildBankMoney,
        ClientGuildBankQueryTab, ClientGuildBankTab, ClientGuildBankUpdateTab, ClientSetGuildBankText;
    import dmangos.protocol.packet : Packet;
    import dmangos.world.character.player : Player;
    import dmangos.world.core.map : Map;
    import dmangos.world.core.money : Copper;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.data.database : GuildBankTabRecord;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.social.guildhandlers : Guilding;

    // What it uses of the player and the world, handed at construction.
    private WorldEnvironment env;
    private Guilding guild;
    private Player delegate() player_;
    private Map delegate() map_;
    private void delegate(const Packet) deliver;
    private void delegate() savePurse; /// the purse changed: written (`Character.flushInventory(true)`)

    ///
    this(WorldEnvironment env, Guilding guild, Player delegate() player, Map delegate() map,
        void delegate(const Packet) deliver, void delegate() savePurse)
    {
        this.env = env;
        this.guild = guild;
        player_ = player;
        map_ = map;
        this.deliver = deliver;
        this.savePurse = savePurse;
    }

    private @property Player player()
    {
        return player_();
    }

    private @property uint minutes()
    {
        return cast(uint)(env.unixTime / 60);
    }

    /// Whether `vault` is a guild vault within reach (`GetGameObjectIfCanInteractWith`, type 34).
    private bool nearVault(ulong vault)
    {
        import dmangos.world.objects.gameobject : GameObject, GameObjectType;

        auto go = cast(GameObject) map_().findObject(vault);
        return go !is null && go.template_.type == GameObjectType.guildBank
            && player.position.distanceSq(go.position) <= 10.0f ^^ 2;
    }

    /// The player's guild and its own row there; null if it has none.
    private Guild mine(out GuildMemberRecord* member)
    {
        auto g = guild.current();
        member = g is null ? null : g.member(cast(uint) player.data.guid);
        return member is null ? null : g;
    }

    /// The tabs' names and icons, as the bank list shows them.
    private static const(string[2])[] tabInfo(const Guild g)
    {
        string[2][] tabs;
        foreach (ref t; g.bankTabs)
            tabs ~= [t.name, t.icon];
        return tabs;
    }

    private void sendTabs(Guild g, const ref GuildMemberRecord m)
    {
        import dmangos.protocol.guild : guildBankList;

        deliver(guildBankList(g.bankMoney, 0, slotsLeft(g, m, 0, minutes), tabInfo(g), true, null, false));
    }

    private void sendTab(Guild g, const ref GuildMemberRecord m, ubyte tab)
    {
        import dmangos.protocol.guild : guildBankList;

        if (tab >= g.bankTabs.length || m.rank >= g.ranks.length
            || (m.rank != GuildRank.master && !(g.ranks[m.rank].tabRights[tab] & bankViewTab)))
            return;
        deliver(guildBankList(g.bankMoney, tab, slotsLeft(g, m, tab, minutes), null, false, null, true));
    }

    /// The bank's gold, to every member online (`DisplayGuildBankMoneyUpdate`).
    private void broadcastMoney(Guild g, const ref GuildMemberRecord m)
    {
        import dmangos.protocol.guild : guildBankList;

        guild.guildBroadcast(g, guildBankList(g.bankMoney, 0, slotsLeft(g, m, 0, minutes), null, false, null, false));
    }

    @Handles(Opcode.MSG_GUILD_PERMISSIONS, WorldState.inWorld)
    void handlePermissions()
    {
        import dmangos.protocol.guild : guildPermissions;

        GuildMemberRecord* m;
        auto g = mine(m);
        if (g is null || m.rank >= g.ranks.length)
            return;
        uint[6] rights, left;
        foreach (ubyte tab; 0 .. bankTabCount)
        {
            rights[tab] = m.rank == GuildRank.master && tab < g.bankTabs.length ? bankFullRights
                : g.ranks[m.rank].tabRights[tab];
            left[tab] = slotsLeft(g, *m, tab, minutes);
        }
        deliver(guildPermissions(m.rank, g.ranks[m.rank].rights, moneyLeft(g, *m, minutes),
            cast(ubyte) g.bankTabs.length, rights, left));
    }

    @Handles(Opcode.MSG_GUILD_BANK_MONEY_WITHDRAWN, WorldState.inWorld)
    void handleMoneyWithdrawn()
    {
        GuildMemberRecord* m;
        if (auto g = mine(m))
            deliver(imported!"dmangos.protocol.guild".guildBankMoneyLeft(moneyLeft(g, *m, minutes)));
    }

    @Handles(Opcode.CMSG_GUILD_BANKER_ACTIVATE, WorldState.inWorld)
    void handleBankerActivate(const ClientGuildBankerActivate request)
    {
        import dmangos.world.social.guild : GuildCommand, GuildError;

        if (!nearVault(request.vault))
            return;
        GuildMemberRecord* m;
        if (auto g = mine(m))
            return sendTabs(g, *m);
        guild.result(GuildCommand.create, "", GuildError.notInGuild);
    }

    @Handles(Opcode.CMSG_GUILD_BANK_QUERY_TAB, WorldState.inWorld)
    void handleQueryTab(const ClientGuildBankQueryTab request)
    {
        GuildMemberRecord* m;
        auto g = mine(m);
        if (g is null || !nearVault(request.vault) || request.tab >= g.bankTabs.length)
            return;
        deliver(imported!"dmangos.protocol.guild".guildBankMoneyLeft(moneyLeft(g, *m, minutes)));
        sendTab(g, *m, request.tab);
    }

    /// The guild master buys the next tab, with its own gold; it may use it fully.
    @Handles(Opcode.CMSG_GUILD_BANK_BUY_TAB, WorldState.inWorld)
    void handleBuyTab(const ClientGuildBankBuyTab request)
    {
        GuildMemberRecord* m;
        auto g = mine(m);
        if (g is null || !nearVault(request.vault) || request.tab != g.bankTabs.length || m.rank != GuildRank.master)
            return;
        const cost = Copper(bankTabPrice(request.tab) * 10_000);
        if (!cost.amount || !player.canAfford(cost))
            return;
        player.pay(cost);
        savePurse();
        g.bankTabs ~= GuildBankTabRecord(request.tab, "", "", "");
        env.worldDatabase.saveGuildBankTab(g.id, g.bankTabs[$ - 1]);
        g.ranks[GuildRank.master].tabRights[request.tab] = bankFullRights;
        g.ranks[GuildRank.master].tabSlotsPerDay[request.tab] = unlimited;
        env.worldDatabase.saveGuildRanks(g.id, g.ranks);
        guild.guildChanged(g);
        sendTabs(g, *m);
    }

    /// A tab's name and icon (the guild master's to give: the client offers it to nobody else).
    @Handles(Opcode.CMSG_GUILD_BANK_UPDATE_TAB, WorldState.inWorld)
    void handleUpdateTab(const ClientGuildBankUpdateTab request)
    {
        GuildMemberRecord* m;
        auto g = mine(m);
        if (g is null || !nearVault(request.vault) || request.tab >= g.bankTabs.length || !request.name.length
            || !request.icon.length || m.rank != GuildRank.master)
            return;
        g.bankTabs[request.tab].name = request.name;
        g.bankTabs[request.tab].icon = request.icon;
        env.worldDatabase.saveGuildBankTab(g.id, g.bankTabs[request.tab]);
        guild.guildChanged(g);
        sendTabs(g, *m);
        sendTab(g, *m, request.tab);
    }

    @Handles(Opcode.CMSG_GUILD_BANK_DEPOSIT_MONEY, WorldState.inWorld)
    void handleDepositMoney(const ClientGuildBankMoney request)
    {
        GuildMemberRecord* m;
        auto g = mine(m);
        if (g is null || !request.money || !nearVault(request.vault) || !g.bankTabs.length
            || !player.canAfford(Copper(request.money)))
            return;
        player.pay(Copper(request.money));
        savePurse();
        g.bankMoney += request.money;
        env.worldDatabase.saveGuildBankMoney(g.id, g.bankMoney);
        logMoney(g, GuildBankEventType.depositMoney, request.money);
        guild.guildChanged(g);
        sendTabs(g, *m);
        sendTab(g, *m, 0);
        broadcastMoney(g, *m);
    }

    /// A rank with the right takes gold, up to what is left of its day's; never more than a purse holds.
    @Handles(Opcode.CMSG_GUILD_BANK_WITHDRAW_MONEY, WorldState.inWorld)
    void handleWithdrawMoney(const ClientGuildBankMoney request)
    {
        GuildMemberRecord* m;
        auto g = mine(m);
        if (g is null || !request.money || !nearVault(request.vault) || !g.bankTabs.length
            || g.bankMoney < request.money || moneyLeft(g, *m, minutes) < request.money
            || (m.rank != GuildRank.master && !g.hasRight(m.rank, cast(GuildRight) rightWithdrawGold))
            || Copper.max.amount - player.money.amount < request.money)
            return;
        takeMoney(g, *m, request.money, minutes);
        env.worldDatabase.saveGuildMemberBank(g.id, m.guid, m.bank);
        g.bankMoney -= request.money;
        env.worldDatabase.saveGuildBankMoney(g.id, g.bankMoney);
        player.receive(Copper(request.money));
        savePurse();
        logMoney(g, GuildBankEventType.withdrawMoney, request.money);
        guild.guildChanged(g);
        deliver(imported!"dmangos.protocol.guild".guildBankMoneyLeft(moneyLeft(g, *m, minutes)));
        sendTabs(g, *m);
        sendTab(g, *m, 0);
        broadcastMoney(g, *m);
    }

    private void logMoney(Guild g, GuildBankEventType type, uint money)
    {
        const e = logBankEvent(g, moneyLogTab, type, cast(uint) player.data.guid, money, env.unixTime);
        env.worldDatabase.saveGuildBankEvent(g.id, e);
    }

    @Handles(Opcode.MSG_GUILD_BANK_LOG_QUERY, WorldState.inWorld)
    void handleLogQuery(const ClientGuildBankTab request)
    {
        GuildMemberRecord* m;
        auto g = mine(m);
        if (g is null || (request.tab >= g.bankTabs.length && request.tab != moneyLogTab))
            return;
        deliver(imported!"dmangos.protocol.guild".guildBankLog(request.tab, g.bankEvents, env.unixTime));
    }

    @Handles(Opcode.MSG_QUERY_GUILD_BANK_TEXT, WorldState.inWorld)
    void handleQueryText(const ClientGuildBankTab request)
    {
        GuildMemberRecord* m;
        auto g = mine(m);
        if (g !is null && request.tab < g.bankTabs.length)
            deliver(imported!"dmangos.protocol.guild".guildBankTabText(request.tab, g.bankTabs[request.tab].text));
    }

    /// A tab's text, by a rank whose rights on it say so; every member online sees it.
    @Handles(Opcode.CMSG_SET_GUILD_BANK_TEXT, WorldState.inWorld)
    void handleSetText(const ClientSetGuildBankText request)
    {
        GuildMemberRecord* m;
        auto g = mine(m);
        if (g is null || request.tab >= g.bankTabs.length || m.rank >= g.ranks.length
            || (m.rank != GuildRank.master && !(g.ranks[m.rank].tabRights[request.tab] & bankUpdateText)))
            return;
        g.bankTabs[request.tab].text = request.text;
        env.worldDatabase.saveGuildBankTab(g.id, g.bankTabs[request.tab]);
        guild.guildChanged(g);
        guild.guildBroadcast(g, imported!"dmangos.protocol.guild".guildBankTabText(request.tab, request.text));
    }
}

unittest
{
    import dmangos.world.core.money : Copper;
    import dmangos.world.data.database : GuildRecord;
    import dmangos.world.objects.gameobject : GameObjectSpawn, GameObjectTemplate, GameObjectType;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient : loggedIn, newCreationContext, newDatabase;

    auto db = newDatabase();
    GuildRecord record;
    record.id = 1;
    record.name = "Stormwind Guard";
    record.leader = 7;
    db.saveGuild(record);
    auto ranks = Guild.defaultRanks();
    ranks[GuildRank.member].rights |= rightWithdrawGold;
    ranks[GuildRank.member].bankMoneyPerDay = 300;
    db.saveGuildRanks(record.id, ranks);
    db.saveGuildMember(record.id, 7, GuildRank.master, "", "");
    db.saveGuildMember(record.id, 8, GuildRank.member, "", "");
    db.saveGuildMember(record.id, 11, GuildRank.initiate, "", "");
    auto context = newCreationContext(db);
    GameObjectTemplate vault = {entry: 9103, type: GameObjectType.guildBank, displayId: 3, name: "Guild Vault"};
    context.data.gameObjectTemplates[9103] = vault;
    context.data.gameObjectSpawns ~= GameObjectSpawn(91003, 9103, 0, -8950, -131, 83.53f);
    const at = Position(-8949.95f, -132.49f, 83.53f);
    auto anduin = loggedIn(context, db, 7, "Anduin", at);
    auto jaina = loggedIn(context, db, 8, "Jaina", at);
    auto thrall = loggedIn(context, db, 11, "Varian", at);
    anduin.read();
    jaina.read();
    thrall.read();
    auto box = context.objectFactory.make(context.data.gameObjectSpawns[$ - 1]);
    assert(box !is null, "the vault");
    context.map(0).addObject(box);
    assert(anduin.session.inWorld !is null && jaina.session.inWorld !is null && thrall.session.inWorld !is null);
    auto master = anduin.session.inWorld, member = jaina.session.inWorld, initiate = thrall.session.inWorld;
    assert(master.player !is null, "Anduin");
    assert(member.player !is null, "Jaina");
    assert(initiate.player !is null, "Varian");
    master.player.receive(Copper(2_000_000));
    member.player.receive(Copper(10_000));
    initiate.player.receive(Copper(10_000));
    auto g = context.guilds.find(record.id);
    assert(g !is null && g.member(8) !is null, "the guild, loaded");

    // (the handlers called as the 2.4.3 build dispatches them: the 1.12 build has not their opcodes)
    import dmangos.protocol.guild : ClientGuildBankBuyTab, ClientGuildBankMoney;

    auto money(uint amount) { return ClientGuildBankMoney(box.guid, amount); }

    jaina.session.inWorld.guildBank.handleDepositMoney(money(1000));
    assert(g.bankMoney == 0 && member.player.money == Copper(10_000), "no tab bought: no gold taken");
    master.guildBank.handleBuyTab(ClientGuildBankBuyTab(box.guid, 1));
    assert(g.bankTabs.length == 0, "the first tab first");
    member.guildBank.handleBuyTab(ClientGuildBankBuyTab(box.guid, 0));
    assert(g.bankTabs.length == 0, "the guild master's to buy");
    master.guildBank.handleBuyTab(ClientGuildBankBuyTab(box.guid, 0));
    assert(g.bankTabs.length == 1 && master.player.money == Copper(1_000_000) && db.loadGuild(1).get.bankTabs.length == 1,
        "100 gold, and saved");

    jaina.session.inWorld.guildBank.handleDepositMoney(money(1000));
    assert(g.bankMoney == 1000 && member.player.money == Copper(9000) && db.loadGuild(1).get.bankMoney == 1000);
    jaina.session.inWorld.guildBank.handleWithdrawMoney(money(400));
    assert(g.bankMoney == 1000, "over the rank's 300 a day");
    jaina.session.inWorld.guildBank.handleWithdrawMoney(money(200));
    assert(g.bankMoney == 800 && member.player.money == Copper(9200) && g.member(8).bank.moneyLeft == 100);
    jaina.session.inWorld.guildBank.handleWithdrawMoney(money(200));
    assert(g.bankMoney == 800, "100 left of today's");
    thrall.session.inWorld.guildBank.handleWithdrawMoney(money(1));
    assert(g.bankMoney == 800 && initiate.player.money == Copper(10_000), "an initiate has not the right");
    anduin.session.inWorld.guildBank.handleWithdrawMoney(money(800));
    assert(g.bankMoney == 0 && db.loadGuild(1).get.bankMoney == 0, "the guild master's is unlimited");
    assert(g.bankEvents.length == 3 && g.bankEvents[1].type == GuildBankEventType.withdrawMoney
        && g.bankEvents[1].itemOrMoney == 200, "the gold's log");

    master.player.movement.position = Position(-8900, -132.49f, 83.53f);
    master.player.receive(Copper(0));
    const before = master.player.money;
    anduin.session.inWorld.guildBank.handleDepositMoney(money(100));
    assert(g.bankMoney == 0 && master.player.money == before, "away from the vault");
}
