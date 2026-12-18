/**
 * 2.4.3's guild bank: its tabs, bought with the guild master's gold; its gold, put in by any member and taken by a
 * rank with the right, up to the rank's gold a day; each rank's rights on each tab; the bank's log; each tab's
 * text (CMaNGOS-tbc `GuildHandler.cpp` and `Guild::*Bank*`). Each change runs as a guild change (`GuildWriter`: one
 * at a time across a cluster, the player's purse written in the same transaction).
 *
 * Its tabs' items: put in from the bags, taken out (as many a day as the rank's), moved within the bank (CMaNGOS-tbc
 * `HandleGuildBankSwapItems`); an item is kept as its `item_instance` row, owned by nobody, and a `guild_bank_item`
 * row. A whole stack moved onto a different item in the bags, or the other way, trades places with it.
 */
module dmangos.world.social.guildbank;

import std.typecons : Flag, No, Yes;

import dmangos.world.data.database : GuildBankEventRecord, GuildBankItemRecord, GuildMemberRecord, GuildRankRecord;
import dmangos.world.social.guild : Guild, GuildRank, GuildRight;
import std.algorithm.mutation : swap;
import dmangos.protocol.guild : guildBankLog, guildBankMoneyLeft, guildBankTabText;
import dmangos.protocol.item : inventoryChangeFailure;
import dmangos.world.character : Character;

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

/// `member` takes an item from tab `tab`: its day there begun again if over, what is left of it lessened.
void takeSlot(const Guild g, ref GuildMemberRecord member, uint tab, uint minutes) pure nothrow @safe
{
    const left = slotsLeft(g, member, tab, minutes);
    if (left == unlimited || tab >= bankTabCount)
        return;
    if (minutes - member.bank.tabDayStart[tab] >= dayMinutes)
        member.bank.tabDayStart[tab] = minutes;
    member.bank.slotsLeft[tab] = left ? left - 1 : 0;
}

/// What `CMSG_GUILD_BANK_SWAP_ITEMS` asks, read from the rest of its packet; false if it is short.
struct SwapRequest
{
    ubyte tab, slot;          /// the bank's slot (from, or to)
    ubyte destTab, destSlot;  /// bank to bank: where to
    uint entry;
    bool autoStore;           /// bank to bags: wherever there is room
    ubyte bag = 0xFF, bagSlot = 0xFF;
    bool toCharacter = true;
    ubyte split;              /// how many of the stack (0: all)

    static bool read(bool bankToBank, const(ubyte)[] bytes, out SwapRequest r)
    {
        import dmangos.bytes : ByteReader;

        auto reader = ByteReader(bytes);
        try
        {
            if (bankToBank)
            {
                r.destTab = reader.read!ubyte;
                r.destSlot = reader.read!ubyte;
                reader.read!uint;
                r.tab = reader.read!ubyte;
                r.slot = reader.read!ubyte;
                r.entry = reader.read!uint;
                reader.read!ubyte;
                r.split = reader.read!ubyte;
            }
            else
            {
                r.tab = reader.read!ubyte;
                r.slot = reader.read!ubyte;
                r.entry = reader.read!uint;
                r.autoStore = reader.read!ubyte != 0;
                if (r.autoStore)
                    reader.read!ubyte; // its count; then 1, 0
                else
                {
                    r.bag = reader.read!ubyte;
                    r.bagSlot = reader.read!ubyte;
                    r.toCharacter = reader.read!ubyte != 0;
                    r.split = reader.read!ubyte;
                }
            }
        }
        catch (Exception)
            return false;
        return true;
    }
}

/// The bank's item at `tab`, `slot`; null if the slot is empty.
inout(GuildBankItemRecord)* bankItemAt(inout Guild g, ubyte tab, ubyte slot) pure nothrow @trusted
{
    foreach (ref b; g.bankItems)
        if (b.tab == tab && b.slot == slot)
            return &b;
    return null;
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
    import dmangos.world.character.roles : PlayerSelf;
    import dmangos.protocol.guild : ClientGuildBankBuyTab, ClientGuildBankerActivate, ClientGuildBankMoney,
        ClientGuildBankQueryTab, ClientGuildBankTab, ClientGuildBankUpdateTab, ClientSetGuildBankText;
    import dmangos.protocol.packet : Packet;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.core.money : Copper;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.data.database : GuildBankTabRecord;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.social.guildhandlers : Guilding;

    // What it uses of the player and the world, handed at construction.
    private WorldEnvironment env;
    private Guilding guild;
    private PlayerSelf me;

    ///
    this(WorldEnvironment env, Guilding guild, Character me)
    {
        this.env = env;
        this.guild = guild;
        this.me = me;
    }

    private @property PlayerState player()
    {
        return me.state;
    }

    private void deliver(const Packet packet)
    {
        me.deliver(packet);
    }

    /// The purse changed: written.
    private void savePurse()
    {
        me.flushInventory(Yes.moneyChanged);
    }

    private @property uint minutes()
    {
        return cast(uint)(env.unixTime / 60);
    }

    /// Whether `vault` is a guild vault within reach (`GetGameObjectIfCanInteractWith`, type 34).
    private bool nearVault(ulong vault)
    {
        import dmangos.world.objects.gameobject : GameObject, GameObjectType;

        auto go = cast(GameObject) me.map.findObject(vault);
        return go !is null && go.template_.type == GameObjectType.guildBank
            && player.position.distanceSq(go.position) <= 10.0f ^^ 2;
    }

    /// The player's guild and its own row there; null if it has none.
    private Guild mine(out GuildMemberRecord* member)
    {
        auto g = guild.current();
        member = g is null ? null : g.member(cast(uint) player.lowGuid);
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

        deliver(guildBankList(g.bankMoney, 0, slotsLeft(g, m, 0, minutes), tabInfo(g), Yes.withTabs, null, No.withSlots));
    }

    /// Tab `tab`'s items as the bank list shows them.
    private const(imported!"dmangos.protocol.guild".GuildBankSlotView)[] slotViews(const Guild g, ubyte tab)
    {
        import std.algorithm.iteration : map, splitter;
        import std.array : array;
        import dmangos.log : warning;
        import std.conv : to, ConvException;
        import dmangos.protocol.guild : GuildBankSlotView;

        GuildBankSlotView[] views;
        foreach (ref b; g.bankItems)
            if (b.tab == tab)
            {
                auto v = GuildBankSlotView(b.slot, b.item.entry, b.item.randomPropertyId, 0,
                    cast(ubyte)(b.item.count > 255 ? 255 : b.item.count));
                uint[] words;
                try
                    words = b.item.enchantments.splitter.map!(w => w.to!uint).array;
                catch (ConvException)
                    warning!"guild %s bank: item %s's enchantments '%s' are not numbers; shown without"(g.id,
                        b.item.guid, b.item.enchantments);
                if (words.length)
                    v.permanentEnchantment = words[0];
                foreach (i; 0 .. 3)
                    if (words.length > (2 + i) * 3)
                        v.gems[i] = words[(2 + i) * 3];
                int charges;
                try
                    foreach (w; b.item.charges.splitter)
                    {
                        charges = w.to!int;
                        break;
                    }
                catch (ConvException)
                    warning!"guild %s bank: item %s's charges '%s' are not numbers; shown as 0"(g.id, b.item.guid,
                        b.item.charges);
                v.charges = cast(ubyte)(charges < 0 ? -charges : charges);
                if (b.item.randomPropertyId < 0)
                    if (const proto = b.item.entry in env.worldData.items)
                        v.suffixFactor = env.worldData.suffixFactor(*proto);
                views ~= v;
            }
        return views;
    }

    private void sendTab(Guild g, const ref GuildMemberRecord m, ubyte tab)
    {
        import dmangos.protocol.guild : guildBankList;

        if (tab >= g.bankTabs.length || m.rank >= g.ranks.length
            || (m.rank != GuildRank.master && !(g.ranks[m.rank].tabRights[tab] & bankViewTab)))
            return;
        deliver(guildBankList(g.bankMoney, tab, slotsLeft(g, m, tab, minutes), null, No.withTabs, slotViews(g, tab), Yes.withSlots));
    }

    /// The bank's gold, to every member online (`DisplayGuildBankMoneyUpdate`).
    private void broadcastMoney(Guild g, const ref GuildMemberRecord m)
    {
        import dmangos.protocol.guild : guildBankList;

        guild.guildBroadcast(g, guildBankList(g.bankMoney, 0, slotsLeft(g, m, 0, minutes), null, No.withTabs, null, No.withSlots));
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

    /// The guild's event log (2.3's guild panel): its last hundred events.
    @Handles(Opcode.MSG_GUILD_EVENT_LOG_QUERY, WorldState.inWorld)
    void handleEventLogQuery()
    {
        import std.datetime.systime : Clock;
        import dmangos.protocol.guild : guildEventLog;

        GuildMemberRecord* m;
        auto g = mine(m);
        if (g is null)
            return;
        deliver(guildEventLog(g.events, Clock.currTime.toUnixTime));
    }

    @Handles(Opcode.MSG_GUILD_BANK_MONEY_WITHDRAWN, WorldState.inWorld)
    void handleMoneyWithdrawn()
    {
        GuildMemberRecord* m;
        if (auto g = mine(m))
            deliver(guildBankMoneyLeft(moneyLeft(g, *m, minutes)));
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
        deliver(guildBankMoneyLeft(moneyLeft(g, *m, minutes)));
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
        deliver(guildBankMoneyLeft(moneyLeft(g, *m, minutes)));
        sendTabs(g, *m);
        sendTab(g, *m, 0);
        broadcastMoney(g, *m);
    }

    private void logMoney(Guild g, GuildBankEventType type, uint money)
    {
        const e = logBankEvent(g, moneyLogTab, type, cast(uint) player.lowGuid, money, env.unixTime);
        env.worldDatabase.saveGuildBankEvent(g.id, e);
    }

    /// A rank's rights on tab `tab` (the guild master's are full).
    private static uint rightsOn(const Guild g, const ref GuildMemberRecord m, ubyte tab)
    {
        if (m.rank == GuildRank.master)
            return bankFullRights;
        return m.rank < g.ranks.length && tab < bankTabCount ? g.ranks[m.rank].tabRights[tab] : 0;
    }

    /// Items moved between the bank and the bags, or within the bank.
    @Handles(Opcode.CMSG_GUILD_BANK_SWAP_ITEMS, WorldState.inWorld)
    void handleSwapItems(const imported!"dmangos.protocol.guild".ClientGuildBankSwapItems request)
    {
        import dmangos.world.character.inventory : InventoryResult, isInventoryPos;
        import dmangos.world.core.defines : nullBag, nullSlot;

        SwapRequest r;
        GuildMemberRecord* m;
        auto g = mine(m);
        if (g is null || !SwapRequest.read(request.bankToBank != 0, request.rest, r) || !nearVault(request.vault)
            || r.tab >= g.bankTabs.length)
            return;
        if (request.bankToBank)
        {
            if (r.destSlot >= bankSlotCount || r.slot >= bankSlotCount || r.destTab >= g.bankTabs.length
                || (r.destTab == r.tab && r.destSlot == r.slot))
                return;
            return moveInBank(g, *m, r);
        }
        if (r.slot >= bankSlotCount && r.slot != 0xFF)
            return;
        if (!(r.bag == nullBag && r.bagSlot == nullSlot) && !isInventoryPos(r.bag, r.bagSlot))
            return deliver(imported!"dmangos.protocol.packet".packet(imported!"dmangos.protocol.item"
                .inventoryChangeFailure(InventoryResult.none, levelError: false, 0, 0, 0, 0)));
        if (swapsWithBags(g, r))
            swapWithBags(g, *m, r);
        else if (r.toCharacter)
            withdrawItem(g, *m, r);
        else
            depositItem(g, *m, r);
    }

    /// Whether the move puts a whole bank stack and a whole bag stack of a different item in each other's places.
    private bool swapsWithBags(const Guild g, const SwapRequest r)
    {
        if (r.autoStore || r.slot >= bankSlotCount || r.split)
            return false;
        const there = bankItemAt(g, r.tab, r.slot);
        const item = player.inventory[r.bag, r.bagSlot];
        return there !is null && item !is null && there.item.entry != item.entry;
    }

    /// The bank's item at tab `r.tab`, slot `r.slot` and the bags' item at `r.bag`, `r.bagSlot` trade places: a
    /// withdrawal and a deposit at once, so the rank needs both rights, and a withdrawal is used up.
    private void swapWithBags(Guild g, ref GuildMemberRecord m, const SwapRequest r)
    {
        import dmangos.world.character.inventory : InventoryResult, Item, ItemPosCount;

        auto there = bankItemAt(g, r.tab, r.slot);
        auto mine = player.inventory[r.bag, r.bagSlot];
        if (!(rightsOn(g, m, r.tab) & bankViewTab) || !(rightsOn(g, m, r.tab) & bankPutItem)
            || slotsLeft(g, m, r.tab, minutes) == 0)
            return;
        if (mine.proto is null || mine.bound || (mine.isBag && !mine.isEmpty))
            return equipError(InventoryResult.cantTradeEquipBags);
        const proto = there.item.entry in env.worldData.items;
        if (proto is null)
            return;
        auto taken = Item.load(there.item, proto, player.guid);
        ItemPosCount[] dest;
        ubyte bagSlot;
        if (const refused = player.inventory.canStore(r.bag, r.bagSlot, dest, taken, Yes.swap, bagSlot))
            return equipError(refused);
        const takenEntry = there.item.entry, takenCount = there.item.count;
        const putEntry = mine.entry, putCount = mine.count;
        auto put = mine.record;
        player.inventory.destroy(r.bag, r.bagSlot);
        player.inventory.store(dest, taken);
        put.bag = 0;
        there.item = put;
        env.worldDatabase.saveGuildBankItem(g.id, *there);
        takeSlot(g, m, r.tab, minutes);
        env.worldDatabase.saveGuildMemberBank(g.id, m.guid, m.bank);
        savePurse();
        logItem(g, r.tab, GuildBankEventType.withdrawItem, takenEntry, takenCount);
        logItem(g, r.tab, GuildBankEventType.depositItem, putEntry, putCount);
        guild.guildChanged(g);
        sendTab(g, m, r.tab);
    }

    private void equipError(imported!"dmangos.world.character.inventory".InventoryResult result)
    {
        deliver(imported!"dmangos.protocol.packet".packet(inventoryChangeFailure(
            result, levelError: false, 0, 0, 0, 0)));
    }

    /// The bags' item at `bag`, `slot` into the bank (all, or `split` of it): an empty slot (or tab `tab`'s first
    /// with the same item and room, slot 0xFF), or onto a stack of the same item with room.
    private void depositItem(Guild g, ref GuildMemberRecord m, const SwapRequest r)
    {
        import dmangos.world.character.inventory : InventoryResult;

        if (!(rightsOn(g, m, r.tab) & bankPutItem))
            return;
        auto item = player.inventory[r.bag, r.bagSlot];
        if (item is null || item.proto is null || item.bound || (item.isBag && !item.isEmpty))
            return equipError(InventoryResult.cantTradeEquipBags);
        const count = r.split && r.split < item.count ? r.split : item.count;
        const stack = item.proto.stackable ? item.proto.stackable : 1;
        ubyte slot = r.slot;
        if (slot == 0xFF) // the first stack of it with room, else the first empty slot
        {
            foreach (ref b; g.bankItems)
                if (b.tab == r.tab && b.item.entry == item.entry && b.item.count + count <= stack)
                {
                    slot = b.slot;
                    break;
                }
            if (slot == 0xFF)
                foreach (ubyte s; 0 .. bankSlotCount)
                    if (bankItemAt(g, r.tab, s) is null)
                    {
                        slot = s;
                        break;
                    }
            if (slot == 0xFF)
                return equipError(InventoryResult.bankFull);
        }
        auto there = bankItemAt(g, r.tab, slot);
        if (there !is null && (there.item.entry != item.entry || there.item.count + count > stack))
            return equipError(InventoryResult.itemCantStack);
        const entry = item.entry;
        if (there !is null) // onto the stack: the bags' count goes
        {
            uint taking = count;
            player.inventory.destroyCount(item, taking);
            there.item.count += count;
            env.worldDatabase.saveGuildBankItem(g.id, *there);
        }
        else
        {
            GuildBankItemRecord put;
            put.tab = r.tab;
            put.slot = slot;
            if (count == item.count) // the item itself
            {
                put.item = item.record;
                player.inventory.destroy(item.bagSlot, item.slot);
            }
            else // a new stack of `count`
            {
                auto copy = player.inventory.cloneOf(item, count);
                if (copy is null)
                    return;
                put.item = copy.record;
                uint taking = count;
                player.inventory.destroyCount(item, taking);
            }
            put.item.bag = 0;
            g.bankItems ~= put;
            env.worldDatabase.saveGuildBankItem(g.id, put);
        }
        savePurse();
        logItem(g, r.tab, GuildBankEventType.depositItem, entry, count);
        guild.guildChanged(g);
        sendTab(g, m, r.tab);
    }

    /// The bank's item at tab `tab`, `slot` (all, or `split` of it) into the bags: at `bag`, `bagSlot`, or anywhere;
    /// one of the rank's items a day from that tab.
    private void withdrawItem(Guild g, ref GuildMemberRecord m, const SwapRequest r)
    {
        import dmangos.world.character.inventory : InventoryResult, Item, ItemPosCount;
        import dmangos.world.core.defines : nullBag, nullSlot;

        auto there = r.slot < bankSlotCount ? bankItemAt(g, r.tab, r.slot) : null;
        if (there is null || !(rightsOn(g, m, r.tab) & bankViewTab) || slotsLeft(g, m, r.tab, minutes) == 0)
            return;
        const proto = there.item.entry in env.worldData.items;
        if (proto is null)
            return;
        const count = r.split && r.split < there.item.count ? r.split : there.item.count;
        auto item = Item.load(there.item, proto, player.guid);
        if (count < there.item.count)
        {
            item = player.inventory.cloneOf(item, count);
            if (item is null)
                return;
        }
        ItemPosCount[] dest;
        ubyte bagSlot;
        const bag = r.autoStore ? nullBag : r.bag, slot = r.autoStore ? nullSlot : r.bagSlot;
        if (const refused = player.inventory.canStore(bag, slot, dest, item, No.swap, bagSlot))
            return equipError(refused);
        const whole = count == there.item.count;
        const bankGuid = there.item.guid, entry = there.item.entry, tab = r.tab, bankSlot = r.slot;
        auto stored = player.inventory.store(dest, item);
        if (whole)
        {
            g.bankItems = g.bankItems[0 .. there - &g.bankItems[0]] ~ g.bankItems[there - &g.bankItems[0] + 1 .. $];
            env.worldDatabase.deleteGuildBankItem(g.id, tab, bankSlot);
            if (stored is null || stored.fullGuid != item.fullGuid) // onto a stack in the bags: its own row goes
                env.worldDatabase.deleteLooseItem(bankGuid);
        }
        else
        {
            there.item.count -= count;
            env.worldDatabase.saveGuildBankItem(g.id, *there);
        }
        takeSlot(g, m, tab, minutes);
        env.worldDatabase.saveGuildMemberBank(g.id, m.guid, m.bank);
        savePurse();
        logItem(g, tab, GuildBankEventType.withdrawItem, entry, count);
        guild.guildChanged(g);
        sendTab(g, m, tab);
    }

    /// Within the bank: onto an empty slot (all, or `split`), onto a stack of the same item, or swapped with
    /// another item. From another tab it counts as one of the rank's items a day from that tab.
    private void moveInBank(Guild g, ref GuildMemberRecord m, const SwapRequest r)
    {
        auto from = bankItemAt(g, r.tab, r.slot);
        if (from is null || !(rightsOn(g, m, r.tab) & bankViewTab) || !(rightsOn(g, m, r.destTab) & bankPutItem))
            return;
        const otherTab = r.tab != r.destTab;
        if (otherTab && slotsLeft(g, m, r.tab, minutes) == 0)
            return;
        const proto = from.item.entry in env.worldData.items;
        if (proto is null)
            return;
        const stack = proto.stackable ? proto.stackable : 1;
        const count = r.split && r.split < from.item.count ? r.split : from.item.count;
        const entry = from.item.entry;
        auto to = bankItemAt(g, r.destTab, r.destSlot);
        if (to is null && count == from.item.count) // the whole stack to an empty slot
        {
            env.worldDatabase.deleteGuildBankItem(g.id, from.tab, from.slot);
            from.tab = r.destTab;
            from.slot = r.destSlot;
            env.worldDatabase.saveGuildBankItem(g.id, *from);
        }
        else if (to is null) // part of it to an empty slot: a new stack
        {
            import dmangos.world.character.inventory : Item;

            auto copy = player.inventory.cloneOf(Item.load(from.item, proto, player.guid), count);
            if (copy is null)
                return;
            from.item.count -= count;
            env.worldDatabase.saveGuildBankItem(g.id, *from);
            auto put = GuildBankItemRecord(r.destTab, r.destSlot, copy.record);
            put.item.bag = 0;
            g.bankItems ~= put;
            env.worldDatabase.saveGuildBankItem(g.id, put);
        }
        else if (to.item.entry == entry && to.item.count + count <= stack) // onto its stack
        {
            to.item.count += count;
            env.worldDatabase.saveGuildBankItem(g.id, *to);
            if (count == from.item.count)
            {
                const gone = from.item.guid;
                env.worldDatabase.deleteGuildBankItem(g.id, from.tab, from.slot);
                env.worldDatabase.deleteLooseItem(gone);
                const at = from - &g.bankItems[0];
                g.bankItems = g.bankItems[0 .. at] ~ g.bankItems[at + 1 .. $];
            }
            else
            {
                from.item.count -= count;
                env.worldDatabase.saveGuildBankItem(g.id, *from);
            }
        }
        else if (count == from.item.count && (!otherTab || rightsOn(g, m, r.destTab) & bankViewTab)) // swapped
        {
            swap(from.item, to.item);
            env.worldDatabase.saveGuildBankItem(g.id, *from);
            env.worldDatabase.saveGuildBankItem(g.id, *to);
        }
        else
            return;
        if (otherTab)
        {
            takeSlot(g, m, r.tab, minutes);
            env.worldDatabase.saveGuildMemberBank(g.id, m.guid, m.bank);
        }
        logItem(g, r.tab, GuildBankEventType.moveItem, entry, count, r.destTab);
        guild.guildChanged(g);
        sendTab(g, m, r.tab);
        if (otherTab)
            sendTab(g, m, r.destTab);
    }

    private void logItem(Guild g, ubyte tab, GuildBankEventType type, uint entry, uint count, ubyte destTab = 0)
    {
        const e = logBankEvent(g, tab, type, cast(uint) player.lowGuid, entry, env.unixTime,
            cast(ubyte)(count > 255 ? 255 : count), destTab);
        env.worldDatabase.saveGuildBankEvent(g.id, e);
    }

    /**
     * 2.4.3: a repair of `cost` paid from the guild bank's gold: by a rank with the right, out of its gold a day
     * and the bank's (CMaNGOS-tbc `Player::DurabilityRepair`). False: not paid (and not repaired).
     */
    bool payRepair(uint cost)
    {
        GuildMemberRecord* m;
        auto g = mine(m);
        if (g is null || g.bankMoney < cost || moneyLeft(g, *m, minutes) < cost
            || (m.rank != GuildRank.master && !g.hasRight(m.rank, cast(GuildRight) rightWithdrawRepair)))
            return false;
        takeMoney(g, *m, cost, minutes);
        env.worldDatabase.saveGuildMemberBank(g.id, m.guid, m.bank);
        g.bankMoney -= cost;
        env.worldDatabase.saveGuildBankMoney(g.id, g.bankMoney);
        return true;
    }

    /// ditto: the repairs paid, `total` in all: logged, the gold left today told.
    void repairsPaid(uint total)
    {
        GuildMemberRecord* m;
        auto g = mine(m);
        if (g is null)
            return;
        if (total)
        {
            logMoney(g, GuildBankEventType.repairMoney, total);
            guild.guildChanged(g);
        }
        deliver(guildBankMoneyLeft(moneyLeft(g, *m, minutes)));
    }

    @Handles(Opcode.MSG_GUILD_BANK_LOG_QUERY, WorldState.inWorld)
    void handleLogQuery(const ClientGuildBankTab request)
    {
        GuildMemberRecord* m;
        auto g = mine(m);
        if (g is null || (request.tab >= g.bankTabs.length && request.tab != moneyLogTab))
            return;
        deliver(guildBankLog(request.tab, g.bankEvents, env.unixTime));
    }

    @Handles(Opcode.MSG_QUERY_GUILD_BANK_TEXT, WorldState.inWorld)
    void handleQueryText(const ClientGuildBankTab request)
    {
        GuildMemberRecord* m;
        auto g = mine(m);
        if (g !is null && request.tab < g.bankTabs.length)
            deliver(guildBankTabText(request.tab, g.bankTabs[request.tab].text));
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
        guild.guildBroadcast(g, guildBankTabText(request.tab, request.text));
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
    ranks[GuildRank.member].tabRights[0] = bankViewTab | bankPutItem;
    ranks[GuildRank.member].tabSlotsPerDay[0] = 1;
    db.saveGuildRanks(record.id, ranks);
    db.saveGuildMember(record.id, 7, GuildRank.master, "", "");
    db.saveGuildMember(record.id, 8, GuildRank.member, "", "");
    db.saveGuildMember(record.id, 11, GuildRank.initiate, "", "");
    auto context = newCreationContext(db);
    GameObjectTemplate vault = {entry: 9103, type: GameObjectType.guildBank, displayId: 3, name: "Guild Vault"};
    context.worldData.gameObjectTemplates[9103] = vault;
    context.worldData.gameObjectSpawns ~= GameObjectSpawn(91003, 9103, 0, -8950, -131, 83.53f);
    const at = Position(-8949.95f, -132.49f, 83.53f);
    auto anduin = loggedIn(context, db, 7, "Anduin", at);
    auto jaina = loggedIn(context, db, 8, "Jaina", at);
    auto thrall = loggedIn(context, db, 11, "Varian", at);
    anduin.read();
    jaina.read();
    thrall.read();
    auto box = context.objectFactory.make(context.worldData.gameObjectSpawns[$ - 1]);
    assert(box !is null, "the vault");
    context.map(0).addObject(box);
    assert(anduin.session.character !is null && jaina.session.character !is null && thrall.session.character !is null);
    auto master = anduin.session.character, member = jaina.session.character, initiate = thrall.session.character;
    assert(master.state !is null, "Anduin");
    assert(member.state !is null, "Jaina");
    assert(initiate.state !is null, "Varian");
    master.state.receive(Copper(2_000_000));
    member.state.receive(Copper(10_000));
    initiate.state.receive(Copper(10_000));
    auto g = context.guilds.find(record.id);
    assert(g !is null && g.member(8) !is null, "the guild, loaded");

    // (the handlers called as the 2.4.3 build dispatches them: the 1.12 build has not their opcodes)
    import dmangos.protocol.guild : ClientGuildBankBuyTab, ClientGuildBankMoney;

    auto money(uint amount) { return ClientGuildBankMoney(box.guid, amount); }

    jaina.session.character.guildBank.handleDepositMoney(money(1000));
    assert(g.bankMoney == 0 && member.state.money == Copper(10_000), "no tab bought: no gold taken");
    master.guildBank.handleBuyTab(ClientGuildBankBuyTab(box.guid, 1));
    assert(g.bankTabs.length == 0, "the first tab first");
    member.guildBank.handleBuyTab(ClientGuildBankBuyTab(box.guid, 0));
    assert(g.bankTabs.length == 0, "the guild master's to buy");
    master.guildBank.handleBuyTab(ClientGuildBankBuyTab(box.guid, 0));
    assert(g.bankTabs.length == 1 && master.state.money == Copper(1_000_000) && db.loadGuild(1).get.bankTabs.length == 1,
        "100 gold, and saved");

    jaina.session.character.guildBank.handleDepositMoney(money(1000));
    assert(g.bankMoney == 1000 && member.state.money == Copper(9000) && db.loadGuild(1).get.bankMoney == 1000);
    jaina.session.character.guildBank.handleWithdrawMoney(money(400));
    assert(g.bankMoney == 1000, "over the rank's 300 a day");
    jaina.session.character.guildBank.handleWithdrawMoney(money(200));
    assert(g.bankMoney == 800 && member.state.money == Copper(9200) && g.member(8).bank.moneyLeft == 100);
    jaina.session.character.guildBank.handleWithdrawMoney(money(200));
    assert(g.bankMoney == 800, "100 left of today's");
    thrall.session.character.guildBank.handleWithdrawMoney(money(1));
    assert(g.bankMoney == 800 && initiate.state.money == Copper(10_000), "an initiate has not the right");
    anduin.session.character.guildBank.handleWithdrawMoney(money(800));
    assert(g.bankMoney == 0 && db.loadGuild(1).get.bankMoney == 0, "the guild master's is unlimited");
    assert(g.bankEvents.length == 3 && g.bankEvents[1].type == GuildBankEventType.withdrawMoney
        && g.bankEvents[1].itemOrMoney == 200, "the gold's log");

    // The items: put in (part of a stack, then the rest onto it), taken out (one a day for a member), moved.
    import dmangos.bytes : ByteWriter;
    import dmangos.protocol.guild : ClientGuildBankSwapItems;
    import dmangos.world.character.inventory : ItemPosCount;
    import dmangos.world.core.defines : nullBag, nullSlot;
    import dmangos.world.tests.testdata : itemJerky;

    ItemPosCount[] dest;
    assert(member.state.inventory.canStoreNew(nullBag, nullSlot, dest, itemJerky, 10) == 0);
    auto jerky = member.state.inventory.storeNew(dest, itemJerky);
    assert(jerky !is null && jerky.count == 10, "ten jerky in the bags");
    const carried = member.state.inventory.count(itemJerky);
    auto swapBytes(scope void delegate(ref ByteWriter) fill)
    {
        ByteWriter w;
        fill(w);
        return w.data.dup;
    }
    void deposit(InWorld)(InWorld who, ubyte slot, ubyte bag, ubyte bagSlot, ubyte split)
    {
        who.guildBank.handleSwapItems(ClientGuildBankSwapItems(box.guid, 0, swapBytes((ref ByteWriter w) {
            w.put(ubyte(0)); w.put(slot); w.put(itemJerky); w.put(ubyte(0)); w.put(bag); w.put(bagSlot);
            w.put(ubyte(0)); w.put(split); })));
    }
    void withdraw(InWorld)(InWorld who, ubyte slot, ubyte count)
    {
        who.guildBank.handleSwapItems(ClientGuildBankSwapItems(box.guid, 0, swapBytes((ref ByteWriter w) {
            w.put(ubyte(0)); w.put(slot); w.put(itemJerky); w.put(ubyte(1)); w.put(count); w.put(ubyte(1));
            w.put(ubyte(0)); })));
    }
    deposit(member, 5, jerky.bagSlot, jerky.slot, 4);
    assert(bankItemAt(g, 0, 5) !is null && bankItemAt(g, 0, 5).item.count == 4
        && member.state.inventory.count(itemJerky) == carried - 4, "four of the ten, a new stack");
    assert(bankItemAt(g, 0, 5).item.guid != jerky.guid, "a stack of its own");
    deposit(member, 5, jerky.bagSlot, jerky.slot, 0);
    assert(bankItemAt(g, 0, 5) !is null, "still there");
    assert(bankItemAt(g, 0, 5).item.count == 10 && member.state.inventory.count(itemJerky) == carried - 10,
        "the other six onto it");
    void move(ubyte from, ubyte to, ubyte split)
    {
        master.guildBank.handleSwapItems(ClientGuildBankSwapItems(box.guid, 1, swapBytes((ref ByteWriter w) {
            w.put(ubyte(0)); w.put(to); w.put(0u); w.put(ubyte(0)); w.put(from); w.put(itemJerky);
            w.put(ubyte(0)); w.put(split); })));
    }
    move(5, 9, 0);
    assert(bankItemAt(g, 0, 5) is null && bankItemAt(g, 0, 9) !is null && bankItemAt(g, 0, 9).item.count == 10,
        "moved within the tab");
    move(9, 12, 3);
    assert(bankItemAt(g, 0, 9).item.count == 7 && bankItemAt(g, 0, 12) !is null
        && bankItemAt(g, 0, 12).item.count == 3, "three split off");
    withdraw(member, 12, 0); // (stored anywhere: the whole stack, as the client asks it)
    assert(bankItemAt(g, 0, 12) is null && member.state.inventory.count(itemJerky) == carried - 7);
    withdraw(member, 9, 0);
    assert(bankItemAt(g, 0, 9).item.count == 7, "one item a day from that tab");
    const masterHad = master.state.inventory.count(itemJerky);
    withdraw(master, 9, 0);
    assert(bankItemAt(g, 0, 9) is null && master.state.inventory.count(itemJerky) == masterHad + 7
        && db.loadGuild(1).get.bankItems.length == 0, "all of it, by the guild master");

    // A whole stack and a different item in the bags trade places.
    import dmangos.world.tests.testdata : itemArrow;

    assert(master.state.inventory.canStoreNew(nullBag, nullSlot, dest, itemArrow, 20) == 0);
    auto arrows = master.state.inventory.storeNew(dest, itemArrow);
    deposit(master, 2, arrows.bagSlot, arrows.slot, 0);
    assert(bankItemAt(g, 0, 2) !is null && bankItemAt(g, 0, 2).item.entry == itemArrow, "the arrows put in");
    assert(master.state.inventory.canStoreNew(nullBag, nullSlot, dest, itemJerky, 1) == 0);
    auto stack = master.state.inventory.storeNew(dest, itemJerky);
    const stackCount = stack.count, jerkyHad = master.state.inventory.count(itemJerky);
    const arrowsHad = master.state.inventory.count(itemArrow);
    master.guildBank.handleSwapItems(ClientGuildBankSwapItems(box.guid, 0, swapBytes((ref ByteWriter w) {
        w.put(ubyte(0)); w.put(ubyte(2)); w.put(itemArrow); w.put(ubyte(0)); w.put(stack.bagSlot); w.put(stack.slot);
        w.put(ubyte(1)); w.put(ubyte(0)); })));
    assert(bankItemAt(g, 0, 2).item.entry == itemJerky && bankItemAt(g, 0, 2).item.count == stackCount,
        "the jerky in the bank's slot");
    assert(master.state.inventory.count(itemArrow) == arrowsHad + 20
        && master.state.inventory.count(itemJerky) == jerkyHad - stackCount, "the arrows in the bags");
    assert(db.loadGuild(1).get.bankItems.length == 1, "saved");
    withdraw(master, 2, 0);

    master.state.movement.position = Position(-8900, -132.49f, 83.53f);
    master.state.receive(Copper(0));
    const before = master.state.money;
    anduin.session.character.guildBank.handleDepositMoney(money(100));
    assert(g.bankMoney == 0 && master.state.money == before, "away from the vault");
}
