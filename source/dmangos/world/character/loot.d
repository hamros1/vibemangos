/**
 * Loot: the loot tables, what a corpse drops, who may take what, and
 * the group's rolls.
 *
 * `LootStore`s hold the `*_loot_template` tables: per loot id, entries rolled each on their own
 * chance (references among them: another table's template, processed `maxcount` times), and groups
 * of which at most one entry drops. `Loot` is one corpse's drop: its money and items, the players who
 * may loot it (`owners`, by the group's loot method), and for each item who may still take it.
 * Packets go out through the `Looter`s it finds by guid, so this module knows no session or map.
 *
 * The loot methods: free for all, round robin (the current looter first; once it releases,
 * anyone), master loot (the master hands out what is over the threshold), group loot and need before
 * greed (items over the threshold are rolled for, a minute to choose). Quest drops are never shown
 * (there are no quests yet); random properties and suffixes are not generated
 * (`item_enchantment_template` is not loaded).
 */
module dmangos.world.character.loot;

import std.typecons : Flag, No, Yes;

import dmangos.protocol.loot : LootShown, lootAllPassed, lootClearMoney, lootError, lootMasterList, lootMoneyNotify,
    lootReleaseResponse, lootRemoved, lootResponse, lootRoll, lootRollWon, lootStartRoll;
import dmangos.protocol.packet : Packet;
import dmangos.world.character.enchantments : RandomEnchantment;
import dmangos.frozen : StaticMap;
import std.random : Random, uniform, uniform01;
import dmangos.bytes : ByteReader, ByteWriter, PacketException;
import dmangos.cluster.protocol : GroupLootRoll, QuestLootCheck;
import dmangos.serialization : LengthPrefix;
import dmangos.world.data.database : LootAwardKey, LootAwardResult;
import dmangos.world.session.opcodes : Opcode;
import dmangos.world.data.worlddata : ItemTemplate;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.world.data.worlddata : suffixFactorOf;

package(dmangos.world) LootAwardKey lootAwardKey(const ref GroupLootRoll award)
{
    return LootAwardKey(award.roll, award.loot, award.map, cast(uint) award.player, award.slot);
}

// ---------------------------------------------------------------------------
// The tables
// ---------------------------------------------------------------------------

/// A `*_loot_template` row (`LootStoreItem`).
struct LootStoreItem
{
    uint item;
    float chance = 100;        /// `ChanceOrQuestChance`, made positive
    bool needsQuest;           /// it was negative: a quest drop
    ubyte group;               /// `groupid`: 0 rolls on its own
    int mincountOrRef = 1;     /// negative: a reference to `reference_loot_template`
    ubyte maxCount = 1;        /// `maxcount`; for a reference, how many times it is processed
    uint condition;            /// `condition_id`

    /// Whether the entry drops this time, on its own chance (drop rates of 1).
    bool roll(ref Random random) const
    {
        if (chance >= 100)
            return true;
        return uniform01(random) * 100 < chance;
    }
}

/// One loot id's rows (`LootTemplate`): the entries rolled on their own, and the groups.
final class LootTemplate
{
    LootStoreItem[] entries;
    LootGroup[] groups;

    /// Adds a row: an entry of its own (group 0), or one of a group, chanced or of equal chance.
    void add(const LootStoreItem item)
    {
        if (item.group == 0)
        {
            entries ~= item;
            return;
        }
        if (groups.length < item.group)
            groups.length = item.group;
        auto group = &groups[item.group - 1];
        if (item.chance != 0)
            group.explicitlyChanced ~= item;
        else
            group.equalChanced ~= item;
    }
}

/// The quest drops of a template, its groups' included.
const(uint)[] questItems(const LootTemplate t)
{
    uint[] items;
    foreach (ref e; t.entries)
        if (e.needsQuest && e.mincountOrRef > 0)
            items ~= e.item;
    foreach (ref g; t.groups)
        foreach (list; [g.explicitlyChanced, g.equalChanced])
            foreach (ref e; list)
                if (e.needsQuest && e.mincountOrRef > 0)
                    items ~= e.item;
    return items;
}

/// A loot group: at most one of its entries drops.
struct LootGroup
{
    LootStoreItem[] explicitlyChanced; /// tried in random order against one roll
    LootStoreItem[] equalChanced;      /// when none of those: one of these
}

/// A loot table, by loot id (`LootStore`).
final class LootStore
{
    string table;
    LootTemplate[uint] templates;

    ///
    this(string table)
    {
        this.table = table;
    }

    /// The template of `id`; null if it has no rows.
    inout(LootTemplate) opIndex(uint id) inout
    {
        if (auto found = id in templates)
            return *found;
        return null;
    }

    /// Adds a row.
    void add(uint id, const LootStoreItem item)
    {
        templates.require(id, new LootTemplate).add(item);
    }
}

/// The loot tables this server uses.
struct LootStores
{
    LootStore creature;   /// `creature_loot_template`
    LootStore reference;  /// `reference_loot_template`
    LootStore gameObject; /// `gameobject_loot_template`
    LootStore item;       /// `item_loot_template`: what an item opened holds
    LootStore fishing;    /// `fishing_loot_template`: by area (or zone)
    LootStore skinning;   /// `skinning_loot_template`: a creature's skin (by `SkinningLootId`)
    LootStore pickpocketing; /// `pickpocketing_loot_template`: a creature's pockets (by `PickpocketLootId`)
    LootStore mail;       /// `mail_loot_template`: what a templated letter holds (by its template)
    LootStore disenchant; /// `disenchant_loot_template`: what an item disenchants into (by its `DisenchantID`)
    LootStore prospecting; /// 2.4.3's `prospecting_loot_template`: what ore is prospected into (by its entry)
    LootStore milling;    /// 3.3.5a's `milling_loot_template`: what an herb is milled into (by its entry)
    LootStore spell;      /// 3.3.5a's `spell_loot_template`: what a spell makes (by its id)

    /// Every store, empty (each named after its table: `creature_loot_template`, ...).
    static LootStores create()
    {
        LootStores stores;
        static foreach (member; __traits(allMembers, LootStores))
            static if (is(typeof(__traits(getMember, stores, member)) == LootStore))
                __traits(getMember, stores, member) = new LootStore(tableOf(member));
        return stores;
    }

    private static string tableOf(string member)
    {
        import std.uni : toLower;

        return toLower(member) ~ "_loot_template"; // `gameObject`: `gameobject_loot_template`
    }
    /// `item_enchantment_template`: the random properties an item of a `RandomProperty` may drop with.
    const(RandomEnchantment[])[uint] randomProperties;
    /// 2.4.3's `RandPropPoints.dbc`: a random suffix's factor (`suffixFactorOf`)
    const(uint[15])[uint] suffixPoints;
}

/// The columns every `*_loot_template` query selects, in `LootStoreItem` order after the id.
enum lootColumns = "loot_id, item_id, chance_percent, group_id, min_count_or_reference, max_count, condition_id";

/// A row from those columns.
LootStoreItem lootRow(uint item, float chanceOrQuestChance, uint group, int mincountOrRef, uint maxCount,
    uint condition) pure nothrow @nogc @safe
{
    LootStoreItem row;
    row.item = item;
    row.needsQuest = chanceOrQuestChance < 0;
    row.chance = chanceOrQuestChance < 0 ? -chanceOrQuestChance : chanceOrQuestChance;
    row.group = cast(ubyte) group;
    row.mincountOrRef = mincountOrRef;
    row.maxCount = cast(ubyte)(maxCount == 0 ? 1 : maxCount);
    row.condition = condition;
    return row;
}

// ---------------------------------------------------------------------------
// One drop
// ---------------------------------------------------------------------------

/// `LootMethod` as a corpse's loot applies it; `notGroup` is a single player's.
enum LootRule : ubyte
{
    freeForAll = 0,
    roundRobin = 1,
    masterLoot = 2,
    groupLoot = 3,
    needBeforeGreed = 4,
    notGroup = 5,
}

/// `LootSlotType`: what a looter may do with an item it is shown; `none`: it is not shown.
enum LootSlotType : ubyte
{
    normal = 0,
    view = 1,
    master = 2,
    reqs = 3,
    owner = 4, /// 3.3.5a: the looter's alone: no question of binding first (the client's `CGLootInfo`, LootFrame.cpp)
    none = 0xFF,
}

/// A blocked item's slot (locked, or under a roll): 2.4.3's `LOOT_SLOT_LOCKED` is 3, 1.12's 1 (CMaNGOS-tbc and
/// CMaNGOS-classic `LootMgr.h`).
enum LootSlotType lockedSlot = isTbc ? LootSlotType.reqs : LootSlotType.view;

/// `ClientLootType`
enum ClientLootType : ubyte
{
    corpse = 1,
    pickpocketing = 2,
    fishing = 3,
    disenchanting = 4,
}

/// `LootError`
enum LootError : ubyte
{
    didntKill = 0,
    tooFar = 4,
    badFacing = 5,
    locked = 6,
    notStanding = 8,
    stunned = 9,
    playerNotFound = 10,
    masterInvFull = 12,
    masterUniqueItem = 13,
    masterOther = 14,
}

/// `RollVote`
enum RollVote : ubyte
{
    pass = 0,
    need = 1,
    greed = 2,
    disenchant = 3,
    notEmittedYet = 4,
    notValid = 5,
}

/// A group roll's time: a minute to choose.
enum lootRollSeconds = 60;

/**
 * How long an award sent to another node may go unanswered. Then the loot's node records a refusal under the
 * award's token, unless the recipient recorded its own result first, and the item is unlocked.
 */
enum remoteAwardSeconds = 60;

/// The most items one loot holds.
enum maxLootItems = 16;

/// The item flag (`item_template.Flags`) by which every looter gets one.
enum uint itemFlagMultiDrop = 0x800;

/// What a looter is to the loot: a player whose client is shown it, and who takes items and money.
interface Looter
{
    /// Its guid.
    @property ulong looterGuid() const;

    /// The map it is on.
    @property uint looterMap() const;

    /// Sends it a packet.
    void deliver(Opcode opcode, const(ubyte)[] body_);

    /// ditto, a packet of `dmangos.protocol`
    void deliver(const Packet packet);

    /**
     * Stores `count` of `item` in its bags with the push result, or (with `sendError`) shows why not;
     * returns the `InventoryResult`, 0 if stored.
     */
    uint storeLoot(uint item, uint count, int randomPropertyId, Flag!"sendError" sendError);

    /// Money it took or was given its share of.
    void receiveMoney(uint copper);

    /// Its roll for item `item` came to `number`, on need or on greed (told as the roll ends).
    void rolled(uint item, bool need, uint number);

    /// The item of `entry` it just stored may go to `eligible` (raid loot trading: those who could have looted it).
    void lootTradeable(uint entry, const(ulong)[] eligible);

    /// Whether it could use the item (need before greed offers need only then).
    bool canUseItem(uint item);

    /// 2.4.3: whether it passes on every roll ("Pass on Loot": `CMSG_OPT_OUT_OF_LOOT`).
    bool passesOnLoot();

    /// Whether it may have one more of the item (not of a unique one it has).
    bool mayHoldMore(uint item);

    /// 3.3.5a: whether it may roll to disenchant the item (it disenchants, and its enchanting is high enough).
    bool mayDisenchant(uint item);
    /// Whether need before greed lets it need `item` (3.3.5a: patch 3.3.0's rules; before, whether it can use it).
    bool mayNeedItem(uint item);

    /// 3.3.5a: it won the item's roll to disenchant it: what the item disenchants into.
    void receiveDisenchanted(uint item);

    /// It looks into this loot now (`UNIT_FLAG_LOOTING`), or no longer.
    void lootWindow(ulong target, bool open);
}

/// A player's guid -> the looter, or null if it is not here.
alias FindLooter = Looter delegate(ulong guid);

private struct LootItemFields
{
    uint itemId;
    uint count;
    uint displayId;
    int randomPropertyId;
    uint suffixFactor;        /// 2.4.3: a random suffix's factor (the window shows its stats by it)
    ubyte slot;               /// `lootSlot`: its place in the window
    uint quality;
    uint condition;
    bool quest;               /// a quest drop
    bool freeForAll;          /// multi-drop: every looter takes one
    bool underThreshold;
    bool blocked;             /// being rolled for, or waiting for the master
    bool released;            /// the current looter let it go: anyone may take it
    bool currentLooterPass;   /// the current looter may not take it, so others may
    ulong winner;             /// an awarded item that only its winner may claim
    ulong remoteAward;        /// an outstanding award, locked until the receiver answers
    ulong remoteMasterTarget; /// selected recipient of an outstanding master award
    ushort remoteAwardNode;  /// the node that was sent the outstanding award
}

/// `LootItem`: an item in a drop.
final class LootItem
{
    LootItemFields fields;
    alias fields this;

    bool[ulong] allowed;      /// who may still take it
    private ulong awaitedAward;    // the `remoteAward` that `awardDeadline` is for (not handed off: restarts)
    private long awardDeadline;

    /// How `player` sees this item in the loot window, by the loot method: may take, may only view, or not at all.
    LootSlotType slotTypeFor(ulong player, const Loot loot) const
    {
        if (player !in allowed || (quest && player in loot.pendingQuestLoot))
            return LootSlotType.none;
        if (winner)
            return blocked ? lockedSlot : LootSlotType.normal;
        if (freeForAll)
            return LootSlotType.normal;
        if (loot.turnUntil && usesTurn(loot.rule))
            return LootSlotType.none;
        if (condition && !quest)
        {
            final switch (loot.rule)
            {
            case LootRule.notGroup:
            case LootRule.freeForAll:
                return LootSlotType.normal;
            case LootRule.roundRobin:
            case LootRule.groupLoot:
            case LootRule.needBeforeGreed:
            case LootRule.masterLoot:
                if (!underThreshold && loot.rule == LootRule.masterLoot)
                    break;
                if (blocked)
                    return lockedSlot;
                return released || currentLooterPass || loot.currentLooter == player ? LootSlotType.normal
                    : LootSlotType.none;
            }
        }
        final switch (loot.rule)
        {
        case LootRule.freeForAll:
        case LootRule.notGroup:
            return LootSlotType.normal;
        case LootRule.groupLoot:
        case LootRule.needBeforeGreed:
            if (blocked)
                return lockedSlot;
            return released || currentLooterPass || loot.currentLooter == player ? LootSlotType.normal
                : LootSlotType.none;
        case LootRule.masterLoot:
            if (underThreshold)
                return released || currentLooterPass || loot.currentLooter == player ? LootSlotType.normal
                    : LootSlotType.none;
            if (player == loot.masterLooter)
                return LootSlotType.master;
            return blocked ? lockedSlot : LootSlotType.none;
        case LootRule.roundRobin:
            return released || currentLooterPass || loot.currentLooter == player ? LootSlotType.normal
                : LootSlotType.none;
        }
    }

    bool usesTurn(LootRule rule) const
    {
        return !freeForAll && (rule == LootRule.roundRobin
            || (underThreshold && (rule == LootRule.groupLoot || rule == LootRule.needBeforeGreed)));
    }
}

/// `LootStatus`
enum LootStatus : uint
{
    notFullyLooted = 0x01,
    containGold = 0x02,
    containFreeForAll = 0x04,
    containReleasedItems = 0x08,
}

/// See the module documentation.
struct CoinRecipient
{
    ulong guid;
    ushort node;
    uint copper;
}

/// A split waiting for its durable write. Retries keep the original token and copper amounts.
struct CoinPayout
{
    ushort issuer;
    ulong token;
    @LengthPrefix!ubyte CoinRecipient[] recipients;
}

final class Loot
{
    immutable ulong target;      /// the corpse
    ClientLootType clientType = ClientLootType.corpse;
    uint gold;
    LootItem[] items;
    LootRule rule = LootRule.notGroup;
    ubyte threshold = 2;         /// uncommon (green)
    ulong currentLooter;         /// round robin's (and below the threshold) turn
    bool remoteTurns;            /// remote members can claim ordinary shared items
    private long turnUntil;      /// while the authoritative turn is outstanding
    ulong masterLooter;
    bool masterStartsRemote;     /// the eligible master was on another node when the loot was made
    ulong remoteTapper;         /// the solo owner was on another node when the loot was made
    bool[ulong] owners;          /// members with local loot rights, including a master who may move here
    bool[ulong] looking;         /// whose window is open
    bool fake;                   /// an empty window, shown once
    bool[ulong] opened;          /// who has opened it
    bool haveItemOverThreshold;
    LootRoll[ubyte] rolls;
    ushort[ulong] remoteMembers;  /// nearby party members simulated on other nodes
    bool hasRemoteQuestDrops;
    private bool[ulong] pendingQuestLoot;
    private ulong questCheckSequence;
    private long questCheckUntil;
    private void delegate() deferredQuestChecks; // after a migrated loot object is on the map
    uint rollMap;
    ulong delegate() nextRoll;
    bool delegate(ushort, const ref GroupLootRoll) sendRemoteRoll;
    ushort delegate(ulong) remoteMemberNode; /// current simulation of an initially eligible remote member
    LootAwardResult delegate(const ref LootAwardKey) loadRemoteAward;
    /// Records a refusal under the award's token unless a result is there already, then reads the result.
    LootAwardResult delegate(const ref LootAwardKey) expireRemoteAward;
    ushort localAwardNode;
    private long checkAwardsAt;
    private long nextRecoveredOffer;
    void delegate(ushort, ulong, Opcode, const(ubyte)[]) tellRemoteRoller;
    ushort delegate(ulong) coinNode; /// where a remote member can receive a share now
    ushort coinIssuer;
    ulong delegate() nextCoinPayout;
    bool delegate(const ref CoinPayout) saveCoinPayout;
    void delegate(const ref CoinPayout) notifyCoinRecipients;
    private CoinPayout pendingCoins;
    private bool checked;        // the rolls are started

    /// The players by guid, for packets and items.
    FindLooter find;
    /// Told when what some viewer sees of the corpse (lootable or not) may have changed.
    void delegate() changed;
    /// Told when nobody has anything left to take.
    void delegate() lootedForAll;
    /// A lockout reward persists the spent slot together with the inventory award.
    uint delegate(Looter, LootItem, Flag!"sendError") storeReward;
    /// Write the current state before exposing a roll, a vote or an award to another session.
    bool delegate() checkpoint;
    /// Told first when a looter releases it (a disenchanted item's loot: what is left goes into the bags).
    void delegate(Looter) beforeRelease;

    ///
    this(ulong target, FindLooter find)
    {
        this.target = target;
        this.find = find;
    }

    // The rolled contents and rights are independent of the window open on a particular session.
    private struct HandoffItem
    {
        LootItemFields fields;
        @LengthPrefix!ubyte ulong[] allowed;
    }

    private struct HandoffMember
    {
        ulong guid;
        ushort node;
    }

    private struct HandoffVote
    {
        ulong guid;
        RollVote vote;
        ubyte number;
    }

    private struct HandoffRoll
    {
        ubyte slot;
        long endTime;
        bool started;
        ulong serial;
        @LengthPrefix!ubyte HandoffVote[] votes;
    }

    private struct HandoffState
    {
        ClientLootType clientType;
        uint gold;
        LootRule rule;
        ubyte threshold;
        ulong currentLooter;
        bool remoteTurns;
        long turnUntil;
        ulong masterLooter;
        bool masterStartsRemote;
        ulong remoteTapper;
        bool fake;
        bool haveItemOverThreshold;
        bool hasRemoteQuestDrops;
        ulong questCheckSequence;
        long questCheckUntil;
        uint rollMap;
        bool checked;
        @LengthPrefix!ubyte ulong[] owners;
        @LengthPrefix!ubyte ulong[] opened;
        @LengthPrefix!ubyte ulong[] pendingQuestLoot;
        @LengthPrefix!ubyte HandoffMember[] remoteMembers;
        @LengthPrefix!ubyte HandoffItem[] items;
        @LengthPrefix!ubyte HandoffRoll[] rolls;
    }

    package(dmangos.world) void saveHandoff(ref ByteWriter writer, const LootItem claimed = null, ulong looter = 0,
        bool withCoinPayout = false) const
    {
        import std.algorithm.mutation : remove;
        import dmangos.serialization : serialize;

        HandoffState state = {
            clientType: clientType, gold: gold, rule: rule, threshold: threshold, currentLooter: currentLooter,
            remoteTurns: remoteTurns, turnUntil: turnUntil, masterLooter: masterLooter,
            masterStartsRemote: masterStartsRemote, remoteTapper: remoteTapper, fake: fake,
            haveItemOverThreshold: haveItemOverThreshold, hasRemoteQuestDrops: hasRemoteQuestDrops,
            questCheckSequence: questCheckSequence, questCheckUntil: questCheckUntil, rollMap: rollMap, checked: checked,
            owners: owners.keys, opened: opened.keys, pendingQuestLoot: pendingQuestLoot.keys,
        };
        foreach (guid, node; remoteMembers)
            state.remoteMembers ~= HandoffMember(guid, node);
        foreach (item; items)
        {
            auto eligible = item.allowed.keys;
            if (item is claimed)
                eligible = item.freeForAll ? eligible.remove!(guid => guid == looter) : null;
            state.items ~= HandoffItem(item.fields, eligible);
        }
        foreach (slot, roll; rolls)
        {
            if (!roll.started)
                continue;
            HandoffRoll saved = {slot: slot, endTime: roll.endTime, started: roll.started, serial: roll.serial};
            foreach (guid, vote; roll.votes)
                saved.votes ~= HandoffVote(guid, vote.vote, vote.number);
            state.rolls ~= saved;
        }
        serialize(writer, state);
        if (withCoinPayout)
            serialize(writer, pendingCoins);
    }

    package(dmangos.world) static Loot loadHandoff(ulong target, ref ByteReader reader, bool withCoinPayout = false)
    {
        import dmangos.serialization : deserialize;

        const state = deserialize!HandoffState(reader);
        if (state.items.length > maxLootItems || state.rolls.length > maxLootItems)
            throw new PacketException("too many loot items in a handoff");
        auto result = new Loot(target, null);
        if (withCoinPayout)
            result.pendingCoins = deserialize!CoinPayout(reader);
        result.clientType = state.clientType;
        result.gold = state.gold;
        result.rule = state.rule;
        result.threshold = state.threshold;
        result.currentLooter = state.currentLooter;
        result.remoteTurns = state.remoteTurns;
        result.turnUntil = state.turnUntil;
        result.masterLooter = state.masterLooter;
        result.masterStartsRemote = state.masterStartsRemote;
        result.remoteTapper = state.remoteTapper;
        result.fake = state.fake;
        result.haveItemOverThreshold = state.haveItemOverThreshold;
        result.hasRemoteQuestDrops = state.hasRemoteQuestDrops;
        result.questCheckSequence = state.questCheckSequence;
        result.questCheckUntil = state.questCheckUntil;
        result.rollMap = state.rollMap;
        result.checked = state.checked;
        foreach (guid; state.owners)
            result.owners[guid] = true;
        foreach (guid; state.opened)
            result.opened[guid] = true;
        foreach (guid; state.pendingQuestLoot)
            result.pendingQuestLoot[guid] = true;
        foreach (ref member; state.remoteMembers)
            result.remoteMembers[member.guid] = member.node;
        foreach (ref saved; state.items)
        {
            if (saved.fields.slot >= maxLootItems || result.itemInSlot(saved.fields.slot) !is null)
                throw new PacketException("invalid item slot in a loot handoff");
            auto item = new LootItem;
            item.fields = saved.fields;
            foreach (guid; saved.allowed)
                item.allowed[guid] = true;
            result.items ~= item;
        }
        foreach (ref saved; state.rolls)
        {
            auto item = result.itemInSlot(saved.slot);
            if (item is null || saved.slot in result.rolls)
                throw new PacketException("invalid roll slot in a loot handoff");
            auto roll = new LootRoll(result, item);
            roll.endTime = saved.endTime;
            roll.started = saved.started;
            roll.serial = saved.serial;
            foreach (ref vote; saved.votes)
                roll.votes[vote.guid] = LootRoll.Vote(vote.vote, vote.number);
            result.rolls[saved.slot] = roll;
        }
        return result;
    }

    // -------------------------------------------------------------------
    // Filling
    // -------------------------------------------------------------------

    /**
     * Rolls the template's entries and groups into items; `allowedFor` says whether
     * an owner may have an item, `meets` whether the owner or its
     * group meets a condition while rolling.
     */
    void fill(const LootTemplate template_, const LootStores stores, const ref StaticMap!(uint, ItemTemplate) protos,
        ref Random random, bool delegate(uint condition) meets, bool delegate(ulong player, const LootItem) allowedFor)
    {
        process(template_, stores, protos, random, meets);
        foreach (owner, _; owners)
            foreach (item; items)
            {
                if (allowedFor is null || allowedFor(owner, item))
                    item.allowed[owner] = true;
            }
        // Which items wait for a roll or the master.
        foreach (item; items)
        {
            if (item.freeForAll || item.quest || item.quality < threshold)
                item.underThreshold = true;
            else if (rule == LootRule.masterLoot)
            {
                if (masterStartsRemote)
                    item.allowed[masterLooter] = true; // check any condition once the master arrives
                if (masterLooter == 0 || masterLooter !in item.allowed)
                    item.blocked = true;
            }
            else if (rule == LootRule.groupLoot || rule == LootRule.needBeforeGreed)
                item.blocked = true;
            if (remoteTurns && item.usesTurn(rule) && !item.quest && !item.condition)
                foreach (guid, _; remoteMembers)
                    item.allowed[guid] = true;
            item.currentLooterPass = currentLooter != 0 && currentLooter !in item.allowed;
        }
    }

    /// Check the rights reserved for a master who started on another node.
    void checkMasterConditions(scope bool delegate(uint) meets)
    {
        bool removed;
        foreach (item; items)
            if (item.condition && item.slotTypeFor(masterLooter, this) == LootSlotType.master && !meets(item.condition))
            {
                item.allowed.remove(masterLooter);
                item.blocked = true;
                removed = true;
            }
        if (removed && changed !is null)
            changed();
    }

    /// Seed provisional rights before sending any checks. A check can only remove a right.
    void beginQuestLootChecks(uint map, ulong delegate() nextSequence,
        bool delegate(ushort, const ref QuestLootCheck) send)
    {
        if (!remoteMembers.length || send is null)
            return;
        foreach (item; items)
            if (item.quest)
            {
                hasRemoteQuestDrops = true;
                foreach (guid, _; remoteMembers)
                    item.allowed[guid] = true;
                item.currentLooterPass = currentLooter !in item.allowed;
            }
        if (!hasRemoteQuestDrops)
            return;
        questCheckSequence = nextSequence();
        questCheckUntil = nowSeconds() + 5;
        foreach (guid, _; remoteMembers)
            pendingQuestLoot[guid] = true;
        sendPendingQuestChecks(map, send);
    }

    /// A new owner reissues checks that were still in flight at the time of the snapshot.
    package(dmangos.world) void resumeQuestLootChecks(uint map, bool delegate(ushort, const ref QuestLootCheck) send)
    {
        if (send !is null && pendingQuestLoot.length)
            deferredQuestChecks = () => sendPendingQuestChecks(map, send);
    }

    private void sendPendingQuestChecks(uint map, bool delegate(ushort, const ref QuestLootCheck) send)
    {
        uint[maxLootItems] entries;
        foreach (item; items)
            if (item.quest)
                entries[item.slot] = item.itemId;
        foreach (guid; pendingQuestLoot.keys)
        {
            const message = QuestLootCheck(map, target, guid, questCheckSequence, false, 0, entries[]);
            if (!send(remoteMembers[guid], message))
                recheckQuestLooter(guid, (const LootItem) => false);
        }
    }

    /// Validate rights against a player's current quest log without restoring a consumed slot.
    bool recheckQuestLooter(ulong guid, scope bool delegate(const LootItem) needs)
    {
        bool changed = pendingQuestLoot.remove(guid);
        foreach (item; items)
            if (item.quest && guid in item.allowed && !needs(item))
            {
                item.allowed.remove(guid);
                if (currentLooter == guid)
                    item.currentLooterPass = true;
                changed = true;
            }
        return changed;
    }

    void acceptQuestLootCheck(ushort peer, const ref QuestLootCheck reply)
    {
        if (reply.sequence != questCheckSequence || reply.player !in pendingQuestLoot
            || remoteMembers.get(reply.player, 0) != peer)
            return;
        const eligible = reply.eligible;
        if (recheckQuestLooter(reply.player, (const LootItem item) => (eligible & (1u << item.slot)) != 0))
            refreshQuestLoot();
    }

    private void refreshQuestLoot()
    {
        if (lootedForEveryone())
        {
            sendReleaseForAll();
            if (lootedForAll !is null)
                lootedForAll();
        }
        else
            refreshOpenWindows();
        if (changed !is null)
            changed();
    }

    /// Ordinary slots stay locked while the coordinator picks their looter.
    void waitForTurn(ulong fallback)
    {
        import dmangos.cluster.services : ServiceHost;

        currentLooter = fallback;
        turnUntil = nowSeconds() + ServiceHost.giveUpAfter.total!"seconds";
    }

    void finishTurn(ulong selected)
    {
        if (!turnUntil)
            return; // a stale answer cannot change who may take an already visible item
        turnUntil = 0;
        if (selected)
            currentLooter = selected;
        foreach (item; items)
            item.currentLooterPass = currentLooter !in item.allowed;
        refreshOpenWindows();
        if (changed !is null)
            changed();
    }

    private void refreshOpenWindows()
    {
        foreach (guid; looking.keys)
            if (auto looter = find(guid))
            {
                if (canLoot(guid))
                    looter.deliver(contentFor(guid));
                else
                    sendReleaseFor(looter);
            }
    }

    /// Rolls a template's entries and groups, following references `maxcount` times.
    private void process(const LootTemplate template_, const LootStores stores, const ref StaticMap!(uint, ItemTemplate) protos,
        ref Random random, bool delegate(uint) meets)
    {
        foreach (ref entry; template_.entries)
        {
            if (entry.condition && meets !is null && !meets(entry.condition))
                continue;
            if (!entry.roll(random))
                continue;
            if (entry.mincountOrRef < 0)
            {
                if (auto referenced = stores.reference is null ? null : stores.reference[-entry.mincountOrRef])
                    foreach (_; 0 .. entry.maxCount)
                        process(referenced, stores, protos, random, meets);
            }
            else
                add(entry, protos, random, stores.randomProperties, stores.suffixPoints);
        }
        foreach (ref group; template_.groups)
        {
            const chosen = rollGroup(group, random, meets);
            if (chosen is null)
                continue;
            if (chosen.mincountOrRef > 0)
                add(*chosen, protos, random);
            else if (auto referenced = stores.reference is null ? null : stores.reference[-chosen.mincountOrRef])
                foreach (_; 0 .. chosen.maxCount)
                    process(referenced, stores, protos, random, meets);
        }
    }

    /// Rolls a group: one of its entries, or none.
    private const(LootStoreItem)* rollGroup(return scope ref const LootGroup group, ref Random random,
        bool delegate(uint) meets)
    {
        import std.random : randomShuffle;

        if (group.explicitlyChanced.length)
        {
            auto order = new const(LootStoreItem)*[group.explicitlyChanced.length];
            foreach (i, ref entry; group.explicitlyChanced)
                order[i] = &entry;
            randomShuffle(order, random);
            float chance = uniform01(random) * 100;
            foreach (entry; order)
            {
                if (entry.condition && meets !is null && !meets(entry.condition))
                    continue;
                if (entry.chance >= 100)
                    return entry;
                chance -= entry.chance;
                if (chance < 0)
                    return entry;
            }
        }
        if (group.equalChanced.length)
        {
            auto order = new const(LootStoreItem)*[group.equalChanced.length];
            foreach (i, ref entry; group.equalChanced)
                order[i] = &entry;
            randomShuffle(order, random);
            foreach (entry; order)
            {
                if (has(entry.item) && uniform(0, 2, random)) // already dropped: half a chance to pick another
                    continue;
                if (entry.condition && meets !is null && !meets(entry.condition))
                    continue;
                return entry;
            }
        }
        return null;
    }

    /// One more item, `mincount` to `maxcount` of it.
    private void add(const ref LootStoreItem entry, const ref StaticMap!(uint, ItemTemplate) protos, ref Random random,
        const(RandomEnchantment[][uint]) properties = null, const(uint[15][uint]) suffixPoints = null)
    {
        import dmangos.world.character.enchantments : chooseRandomProperty;

        if (items.length >= maxLootItems)
            return;
        auto item = new LootItem;
        item.itemId = entry.item;
        item.slot = cast(ubyte) items.length;
        item.count = entry.maxCount > entry.mincountOrRef ? uniform!"[]"(entry.mincountOrRef, entry.maxCount, random)
            : entry.mincountOrRef;
        item.quest = entry.needsQuest;
        item.condition = entry.condition;
        if (const proto = entry.item in protos)
        {
            item.displayId = proto.displayId;
            item.quality = proto.details.quality;
            item.freeForAll = (proto.flags & itemFlagMultiDrop) != 0;
            item.underThreshold = item.quality < threshold;
            // It drops with its random property, so the window shows it.
            if (proto.randomProperty)
                item.randomPropertyId = chooseRandomProperty(properties.get(proto.randomProperty, null), random);
            else if (proto.randomSuffix) // (2.4.3's: as a negative id, with its factor)
            {
                item.randomPropertyId = -cast(int) chooseRandomProperty(properties.get(proto.randomSuffix, null), random);
                item.suffixFactor = suffixFactorOf(*proto, suffixPoints);
            }
        }
        if (!item.underThreshold)
            haveItemOverThreshold = true;
        items ~= item;
    }

    /// Whether an item of `itemId` is in the loot.
    bool has(uint itemId) const
    {
        foreach (item; items)
            if (item.itemId == itemId)
                return true;
        return false;
    }

    /// The money, between `minAmount` and `maxAmount`.
    void generateMoney(uint minAmount, uint maxAmount, ref Random random)
    {
        if (maxAmount == 0)
            return;
        if (maxAmount <= minAmount)
            gold = maxAmount;
        else if (maxAmount - minAmount < 32_700)
            gold = uniform!"[]"(minAmount, maxAmount, random);
        else
            gold = uniform!"[]"(minAmount >> 8, maxAmount >> 8, random) << 8;
    }

    // -------------------------------------------------------------------
    // Rights
    // -------------------------------------------------------------------

    /// The `LootStatus` flags for `player`: money left, items it may still take, and of what kind.
    uint statusFor(ulong player) const
    {
        uint status;
        if (fake && opened.length == 0)
            return LootStatus.notFullyLooted; // a fake loot: shown once, empty
        if (gold && player in owners)
            status |= LootStatus.containGold;
        foreach (item; items)
        {
            if (item.slotTypeFor(player, this) == LootSlotType.none)
                continue;
            status |= LootStatus.notFullyLooted;
            if (item.freeForAll)
                status |= LootStatus.containFreeForAll;
            if (item.released)
                status |= LootStatus.containReleasedItems;
        }
        return status;
    }

    /// Whether nothing is left for `player`.
    bool lootedFor(ulong player) const
    {
        return statusFor(player) == 0;
    }

    /// Whether nothing is left for any of the owners still here.
    bool lootedForEveryone()
    {
        if (checkpoint !is null)
        {
            import std.algorithm.searching : any;

            // Eligible players can be offline or loading into a recovered copy.
            return !gold && !items.any!(item => item.allowed.length || item.remoteAward);
        }
        if ((masterStartsRemote && canLoot(masterLooter)) || (remoteTapper && canLoot(remoteTapper)))
            return false;
        foreach (item; items)
        {
            if (item.quest && hasRemoteQuestDrops)
                foreach (guid, _; remoteMembers)
                    if (guid in item.allowed)
                        return false;
            if (item.remoteMasterTarget)
                return false;
            if (item.winner && item.winner in item.allowed)
                return false;
            if (item.usesTurn(rule))
            {
                if (turnUntil && item.allowed.length)
                    return false;
                if (remoteTurns)
                    foreach (guid, _; remoteMembers)
                        if (item.slotTypeFor(guid, this) == LootSlotType.normal)
                            return false;
            }
        }
        foreach (owner, _; owners)
            if (find(owner) !is null && !lootedFor(owner))
                return false;
        return true;
    }

    /// Whether `player` may open it now (the corpse sparkles for it).
    bool canLoot(ulong player) const
    {
        foreach (item; items)
        {
            if (item.winner == player && !item.blocked && player in item.allowed)
                return true;
            if (item.quest && item.slotTypeFor(player, this) == LootSlotType.normal)
                return true;
        }
        if (player !in owners && !(remoteTurns && player in remoteMembers))
            return false;
        const status = statusFor(player);
        if (status == 0)
            return false;
        if (status & (LootStatus.containGold | LootStatus.containFreeForAll))
            return true;
        if (rule == LootRule.notGroup || rule == LootRule.freeForAll)
            return true;
        if (haveItemOverThreshold)
        {
            if (rule == LootRule.masterLoot && player == masterLooter)
                return true;
            if (rule != LootRule.masterLoot && rule != LootRule.roundRobin)
                return true;
        }
        return (status & LootStatus.containReleasedItems) || player == currentLooter;
    }

    /// Whether the corpse can have personalized loot visibility on replicas.
    bool replicatesLootView() const
    {
        return hasRemoteQuestDrops || masterStartsRemote || remoteTapper != 0;
    }

    /// Who sees a loot cursor on a replica before moving to the corpse's node.
    ulong[] replicaLooters() const
    {
        ulong[] eligible;
        const includeMaster = masterStartsRemote && canLoot(masterLooter);
        if (includeMaster)
            eligible ~= masterLooter;
        const includeTapper = remoteTapper != 0 && canLoot(remoteTapper);
        if (includeTapper)
            eligible ~= remoteTapper;
        if (hasRemoteQuestDrops)
            foreach (guid, _; remoteMembers)
            {
                if ((includeMaster && guid == masterLooter) || (includeTapper && guid == remoteTapper))
                    continue;
                foreach (item; items)
                    if (item.quest && item.slotTypeFor(guid, this) == LootSlotType.normal)
                    {
                        eligible ~= guid;
                        break;
                    }
            }
        return eligible;
    }

    /// The item in window slot `slot`; null if none.
    LootItem itemInSlot(uint slot)
    {
        foreach (item; items)
            if (item.slot == slot)
                return item;
        return null;
    }

    // -------------------------------------------------------------------
    // Looting
    // -------------------------------------------------------------------

    /// Opens the window for `looter`, or closes it if it may not loot.
    void showContentTo(Looter looter)
    {
        const guid = looter.looterGuid;
        if (items.length && !canLoot(guid))
            return sendReleaseFor(looter);
        opened[guid] = true;
        if (rule == LootRule.masterLoot)
        {
            if (guid == masterLooter)
                sendMasterList(looter);
        }
        else if (rule != LootRule.notGroup && !checked)
            groupCheck();
        looking[guid] = true;
        looter.lootWindow(target, open: true);
        looter.deliver(contentFor(guid));
    }

    /// `SMSG_LOOT_RESPONSE`'s body for `player`.
    Packet contentFor(ulong player) const
    {
        LootShown[] shown;
        foreach (item; items)
        {
            auto type = item.slotTypeFor(player, this);
            if (isWotlk && rule == LootRule.notGroup && type == LootSlotType.normal)
                type = LootSlotType.owner;
            if (type != LootSlotType.none)
                shown ~= LootShown(item.slot, item.itemId, item.count, item.displayId, item.randomPropertyId, type,
                    item.suffixFactor);
        }
        return lootResponse(target, clientType, player in owners ? gold : 0u, shown);
    }

    /// Closes `looter`'s window.
    void sendReleaseFor(Looter looter)
    {
        looter.deliver(lootReleaseResponse(target));
        looking.remove(looter.looterGuid);
        looter.lootWindow(target, open: false);
    }

    /// Closes every window open on the loot.
    void sendReleaseForAll()
    {
        foreach (guid; looking.keys)
            if (auto looter = find(guid))
                sendReleaseFor(looter);
            else
                looking.remove(guid);
    }

    /// The slot empties in the windows open on it (only `looter`'s for a free-for-all item).
    private void notifyItemRemoved(const LootItem item, Looter looter)
    {
        const removed = lootRemoved(item.slot);
        if (item.freeForAll)
            return looter.deliver(removed);
        foreach (guid; looking.keys)
            if (auto other = find(guid))
                other.deliver(removed);
            else
                looking.remove(guid);
    }

    /**
     * Puts `item` into `looter`'s bags; the windows lose it. If it does not fit, it is
     * that looter's to take later. Returns the `InventoryResult`.
     */
    uint sendItem(Looter looter, LootItem item, Flag!"sendError" sendError = Yes.sendError, bool disenchanted = false)
    {
        const guid = looter.looterGuid;
        if (disenchanted) // 3.3.5a's disenchant roll won: what it disenchants into instead
            looter.receiveDisenchanted(item.itemId);
        const result = disenchanted ? 0 : storeReward is null
            ? looter.storeLoot(item.itemId, item.count, item.randomPropertyId, sendError)
            : storeReward(looter, item, sendError);
        if (result != 0)
        {
            item.blocked = false;
            if (!item.winner)
                currentLooter = guid;
            item.released = false;
            return result;
        }
        notifyItemRemoved(item, looter);
        if (!disenchanted && owners.length > 1)
            looter.lootTradeable(item.itemId, owners.keys);
        if (item.freeForAll)
            item.allowed.remove(guid);
        else
            item.allowed = null;
        if (lootedForEveryone())
        {
            sendReleaseForAll();
            if (lootedForAll !is null)
                lootedForAll();
        }
        else if (lootedFor(guid))
            sendReleaseFor(looter);
        if (changed !is null)
            changed();
        return 0;
    }

    /// Give a master loot slot to an eligible member whose inventory is on another node.
    bool sendRemoteMasterAward(ulong recipient, LootItem item)
    {
        // The same members as a local assignment: whoever may still take the item, or a remote party member
        // near the kill. Any other player online elsewhere is not a recipient.
        if (recipient !in item.allowed && recipient !in remoteMembers)
            return false;
        const node = rollMemberNode(recipient);
        if (!node || sendRemoteRoll is null)
            return false;
        const message = GroupLootRoll(GroupLootRoll.Action.masterAward, rollMap, target, recipient,
            nextRoll(), item.slot, item.itemId, item.count, item.randomPropertyId, item.condition);
        item.remoteAward = message.roll;
        item.remoteMasterTarget = recipient;
        item.remoteAwardNode = node;
        item.blocked = true;
        if (checkpoint !is null && !checkpoint())
            return true; // retry the original assignment when the database becomes available
        if (sendRemoteRoll(node, message))
            return true;
        item.remoteAward = 0;
        item.remoteMasterTarget = 0;
        item.remoteAwardNode = 0;
        item.blocked = false;
        if (checkpoint !is null)
            checkpoint();
        return false;
    }

    /// Resume an award when the recipient's connection or its reply did not survive a handoff.
    private void recoverRemoteAwards(long now)
    {
        if (loadRemoteAward is null || now < checkAwardsAt)
            return;
        checkAwardsAt = now + 2;
        foreach (item; items)
        {
            if (!item.remoteAward)
                continue;
            const recipient = item.remoteMasterTarget ? item.remoteMasterTarget : item.winner;
            auto message = GroupLootRoll(item.remoteMasterTarget ? GroupLootRoll.Action.masterAward
                : GroupLootRoll.Action.award, rollMap, target, recipient, item.remoteAward, item.slot,
                item.itemId, item.count, item.randomPropertyId, item.condition);
            const key = lootAwardKey(message);
            if (item.awaitedAward != item.remoteAward)
            {
                item.awaitedAward = item.remoteAward;
                item.awardDeadline = now + remoteAwardSeconds;
            }
            auto outcome = loadRemoteAward(key);
            // No answer (the recipient logged out, or left the map): the token's row decides once and for all,
            // so a copy of the award that arrives late finds it and stores nothing.
            // A claim is not an outcome: the recipient took the token, but its item may not be written (its worker
            // crashed first). The award is sent again, and the recipient stores it under its own claim.
            if (!outcome.decided && now >= item.awardDeadline && expireRemoteAward !is null)
                outcome = expireRemoteAward(key);
            if (outcome.decided)
            {
                message.action = GroupLootRoll.Action.result;
                message.stored = !outcome.error;
                message.inventoryError = outcome.error;
                remoteAwardResult(item.remoteAwardNode, message);
                continue;
            }
            const node = find(recipient) !is null ? localAwardNode : rollMemberNode(recipient);
            if (node)
            {
                item.remoteAwardNode = node;
                sendRemoteRoll(node, message);
            }
        }
    }

    bool hasPendingRemoteAward(const ref GroupLootRoll message)
    {
        if (auto item = itemInSlot(message.slot))
            return (message.action == GroupLootRoll.Action.masterAward) == (item.remoteMasterTarget != 0)
                && item.remoteAward == message.roll && message.player == (item.remoteMasterTarget
                ? item.remoteMasterTarget : item.winner) && message.item == item.itemId && message.count == item.count
                && message.randomProperty == item.randomPropertyId && message.condition == item.condition;
        return false;
    }

    /// Show the master why an assignment was rejected.
    void notifyMasterAwardError(uint result)
    {
        import dmangos.world.character.inventory : InventoryResult;

        if (result)
            if (auto master = find(masterLooter))
            {
                const error = result == InventoryResult.inventoryFull ? LootError.masterInvFull
                    : result == InventoryResult.cantCarryMoreOfThis ? LootError.masterUniqueItem : LootError.masterOther;
                master.deliver(lootError(target, error));
            }
    }

    /// The receiving node confirms storage or unlocks the item following a definitive failure.
    void remoteAwardResult(ushort peer, const ref GroupLootRoll message)
    {
        auto item = itemInSlot(message.slot);
        if (item is null || !item.remoteAward || item.remoteAward != message.roll || item.remoteAwardNode != peer)
            return;
        const masterAward = item.remoteMasterTarget != 0;
        if (message.player != (masterAward ? item.remoteMasterTarget : item.winner))
            return;
        item.remoteAward = 0;
        item.remoteMasterTarget = 0;
        item.remoteAwardNode = 0;
        item.blocked = false;
        if (message.stored)
        {
            item.allowed = null;
            notifyItemRemoved(item, null); // a remote award is never free-for-all
            if (lootedForEveryone())
            {
                sendReleaseForAll();
                if (lootedForAll !is null)
                    lootedForAll();
            }
        }
        else if (masterAward)
            notifyMasterAwardError(message.inventoryError);
        if (changed !is null)
            changed();
    }

    /**
     * Hands out the money, shared among the owners in a group "as evenly as possible" (WoWWiki "Loot", 2006): the
     * copper left over a copper each, the looter's first, then by guid (docs/FORMULAS.md "Group loot").
     */
    void sendGold(Looter looter)
    {
        if (gold == 0 || looter.looterGuid !in owners)
            return;
        const grouped = rule != LootRule.notGroup || coinNode !is null || checkpoint !is null;
        auto recipients = pendingCoins.token ? pendingCoins.recipients : grouped ? divideGold(looter) : null;
        if (!pendingCoins.token && saveCoinPayout !is null)
        {
            import std.algorithm.searching : any;

            if (checkpoint !is null || recipients.any!(recipient => recipient.node != 0))
                pendingCoins = CoinPayout(coinIssuer, nextCoinPayout(), recipients);
        }
        if (pendingCoins.token && ((checkpoint !is null && !checkpoint())
            || saveCoinPayout is null || !saveCoinPayout(pendingCoins)))
            return; // the loot keeps its exact payout for the next attempt, including after a handoff
        const copper = gold;
        gold = 0;
        foreach (guid; looking.keys)
            if (auto other = find(guid))
                other.deliver(lootClearMoney());
        if (pendingCoins.token)
        {
            if (notifyCoinRecipients !is null)
                notifyCoinRecipients(pendingCoins);
            pendingCoins = CoinPayout.init;
        }
        else if (grouped)
        {
            foreach (ref recipient; recipients)
                if (auto local = recipient.guid == looter.looterGuid ? looter : find(recipient.guid))
                    grantLootCoinShare(local, recipient.copper);
        }
        else
            grantSoleCoins(looter, copper);
        if (lootedFor(looter.looterGuid))
            release(looter);
        else if (changed !is null)
            changed();
    }

    private CoinRecipient[] divideGold(Looter looter)
    {
        import std.algorithm.sorting : sort;

        const self = looter.looterGuid;
        CoinRecipient[] recipients = [CoinRecipient(self)];
        auto eligible = owners.keys;
        if (coinNode !is null)
            foreach (guid, _; remoteMembers)
                if (guid !in owners)
                    eligible ~= guid;
        foreach (guid; eligible)
            if (guid != self)
            {
                if (find(guid) !is null)
                    recipients ~= CoinRecipient(guid);
                else if (coinNode !is null)
                    if (const node = coinNode(guid))
                        recipients ~= CoinRecipient(guid, node);
            }
        recipients[1 .. $].sort!((a, b) => a.guid < b.guid);
        const base = cast(uint)(gold / recipients.length), extra = gold % recipients.length;
        foreach (i, ref recipient; recipients)
            recipient.copper = base + uint(i < extra);
        return recipients;
    }

    /// `looter` releases a corpse's loot: the window closes; the current looter lets its items go to the others.
    void release(Looter looter)
    {
        if (beforeRelease !is null)
            beforeRelease(looter);
        const guid = looter.looterGuid;
        if (guid == currentLooter)
            foreach (item; items)
                if (!item.blocked && !item.released && !item.winner && !(turnUntil && item.usesTurn(rule)))
                    item.released = true;
        if (guid in looking)
            sendReleaseFor(looter);
        else
            looter.lootWindow(target, open: false);
        if (fake || lootedForEveryone())
        {
            sendReleaseForAll();
            if (lootedForAll !is null)
                lootedForAll();
        }
        if (changed !is null)
            changed();
    }

    // -------------------------------------------------------------------
    // Rolls and the master
    // -------------------------------------------------------------------

    /// The rolls for the blocked items start on the first open.
    void groupCheck()
    {
        checked = true;
        LootRoll[] started;
        foreach (guid, _; owners)
        {
            if (find(guid) is null)
                continue;
            foreach (item; items)
            {
                if (!item.blocked || item.slot in rolls || guid !in item.allowed)
                    continue;
                auto roll = new LootRoll(this, item);
                rolls[item.slot] = roll;
                if (roll.tryToStart(nowSeconds(), announce: false))
                    started ~= roll;
                else
                    rolls.remove(item.slot);
            }
        }
        if (checkpoint !is null)
            checkpoint();
        foreach (roll; started)
            roll.announceStart();
    }

    /// A returning player can answer the original, still pending roll.
    package(dmangos.world) void resumeRollsFor(ulong guid)
    {
        if (auto looter = find(guid))
            foreach (roll; rolls)
            {
                const vote = guid in roll.votes;
                const remaining = roll.endTime - nowSeconds();
                if (roll.started && remaining > 0 && vote !is null && vote.vote == RollVote.notEmittedYet)
                    looter.deliver(lootStartRoll(target, roll.item.slot,
                        roll.item.itemId, roll.item.randomPropertyId, cast(uint) remaining * 1000, roll.item.suffixFactor,
                        looter.looterMap, roll.item.count, looter.mayDisenchant(roll.item.itemId),
                        rule != LootRule.needBeforeGreed || looter.mayNeedItem(roll.item.itemId)));
            }
    }

    package(dmangos.world) void resumeRemoteRolls()
    {
        if (rolls.length && sendRemoteRoll !is null)
            nextRecoveredOffer = nowSeconds();
    }

    /// The master can arrive after another member opened the loot, or reopen it after a handoff.
    private void sendMasterList(Looter master)
    {
        ulong[] present;
        foreach (guid, _; owners)
            if (find(guid) !is null)
                present ~= guid;
        if (sendRemoteRoll !is null)
            foreach (guid, _; remoteMembers)
                if (guid !in owners || find(guid) is null)
                    present ~= guid;
        master.deliver(lootMasterList(present));
    }

    /// The clock rolls time out by (Unix seconds); replaceable for tests.
    long delegate() clock;

    private long nowSeconds()
    {
        import std.datetime.systime : Clock;

        return clock !is null ? clock() : Clock.currTime.toUnixTime;
    }

    /// Rolls whose time is up, or that everyone voted on, end.
    void update()
    {
        const now = nowSeconds();
        if (turnUntil && now >= turnUntil)
            finishTurn(0);
        if (pendingQuestLoot.length && now >= questCheckUntil)
        {
            foreach (guid; pendingQuestLoot.keys)
                recheckQuestLooter(guid, (const LootItem) => false);
            refreshQuestLoot();
        }
        if (deferredQuestChecks !is null)
        {
            auto check = deferredQuestChecks;
            deferredQuestChecks = null;
            if (pendingQuestLoot.length)
                check();
        }
        recoverRemoteAwards(now);
        if (nextRecoveredOffer && now >= nextRecoveredOffer)
        {
            nextRecoveredOffer = rolls.length ? now + 1 : 0;
            foreach (slot; rolls.keys)
                if (auto roll = slot in rolls)
                    (*roll).resendRemoteOffers(now);
        }
        foreach (slot; rolls.keys)
            if (rolls[slot].update(now))
                rolls.remove(slot);
    }

    /// `player` chose for the item in `slot`.
    /// The item rolled for in `slot` (0: no roll there).
    uint rollItem(uint slot) const
    {
        if (slot <= ubyte.max)
            if (auto roll = cast(ubyte) slot in rolls)
                return (*roll).item.itemId;
        return 0;
    }

    void vote(Looter player, uint slot, RollVote choice)
    {
        if (slot > ubyte.max)
            return;
        auto roll = cast(ubyte) slot in rolls;
        if (roll is null)
            return;
        if ((*roll).vote(player.looterGuid, choice) && (*roll).update(nowSeconds()))
            rolls.remove(cast(ubyte) slot);
    }

    void remoteVote(ushort peer, const ref GroupLootRoll message)
    {
        if ((remoteMembers.get(message.player, 0) != peer && rollMemberNode(message.player) != peer)
            || (message.choice > RollVote.greed && message.choice != RollVote.notValid))
            return;
        auto roll = message.slot in rolls;
        if (roll is null || (*roll).serial != message.roll || !message.roll)
            return;
        if ((*roll).vote(message.player, cast(RollVote) message.choice) && (*roll).update(nowSeconds()))
            rolls.remove(message.slot);
    }

    private ushort rollMemberNode(ulong guid)
    {
        const initial = remoteMembers.get(guid, 0);
        if ((initial || checkpoint !is null) && remoteMemberNode !is null)
            if (const current = remoteMemberNode(guid))
                return current;
        return initial;
    }
}

/// A group roll: the owners who may take an item over the threshold roll need, greed or pass for it.
final class LootRoll
{
    private Loot loot;
    private LootItem item;
    private struct Vote
    {
        RollVote vote;
        ubyte number;
    }

    private Vote[ulong] votes;
    private long endTime;
    private bool started;
    private ulong serial;

    ///
    this(Loot loot, LootItem item)
    {
        this.loot = loot;
        this.item = item;
    }

    /// Starts the roll if more than one owner may take it; otherwise it is no longer held.
    bool tryToStart(long now, bool announce = true)
    {
        if (item.quest)
            return false;
        item.blocked = true;
        uint players;
        foreach (guid, _; loot.owners)
        {
            if (loot.find(guid) is null || guid !in item.allowed)
            {
                votes[guid] = Vote(RollVote.notValid);
                continue;
            }
            votes[guid] = Vote(RollVote.notEmittedYet);
            ++players;
        }
        if (!item.freeForAll && loot.sendRemoteRoll !is null && (loot.remoteMembers.length || loot.checkpoint !is null))
        {
            serial = loot.nextRoll();
            foreach (guid, _; loot.remoteMembers)
                if (guid !in votes)
                {
                    votes[guid] = Vote(RollVote.notEmittedYet);
                    ++players;
                }
        }
        if (players > 1)
        {
            foreach (guid, ref v; votes) // 2.4.3: those who pass on all loot pass (CMaNGOS-tbc `Group::StartLootRoll`)
                if (v.vote == RollVote.notEmittedYet)
                    if (auto local = loot.find(guid))
                        // (3.3.5a: and those who may have no more of it: AzerothCore issue 16261's video)
                        if (local.passesOnLoot() || (isWotlk && !local.mayHoldMore(item.itemId)))
                            v.vote = RollVote.pass;
            // Need before greed: "'Pass' is automatically selected for party members who can't use an item"
            // (WoWWiki "Loot", 2006-10): they get no roll window, only their pass (docs/FORMULAS.md "Group loot").
            // 3.3.5a: all may greed, need only some (`Looter.mayNeedItem`, patch 3.3.0).
            if (!isWotlk && loot.rule == LootRule.needBeforeGreed)
                foreach (guid, ref v; votes)
                    if (v.vote == RollVote.notEmittedYet)
                        if (auto local = loot.find(guid))
                            if (!local.canUseItem(item.itemId))
                                v.vote = RollVote.pass;
            endTime = now + lootRollSeconds;
            started = true;
            if (announce)
                announceStart();
            return true;
        }
        item.underThreshold = true;
        item.blocked = false;
        return false;
    }

    private void announceStart()
    {
        sendStartRoll();
        foreach (guid, vote; votes)
            if (vote.vote == RollVote.pass && loot.find(guid) !is null)
                sendRoll(guid, 128, 128, autoPass: true);
    }

    private void toVoters(const Packet packet)
    {
        const opcode = packet.opcode;
        const body_ = packet.body_;
        foreach (guid, v; votes)
            if (v.vote != RollVote.notValid)
            {
                if (auto looter = loot.find(guid))
                    looter.deliver(opcode, body_);
                else if (loot.tellRemoteRoller !is null)
                    if (const node = loot.rollMemberNode(guid))
                        loot.tellRemoteRoller(node, guid, opcode, body_);
            }
    }

    /// `SMSG_LOOT_START_ROLL`, to those who choose (not those passed for them: need before greed).
    private void sendStartRoll()
    {
        foreach (guid, v; votes)
        {
            if (v.vote != RollVote.notEmittedYet)
                continue;
            if (auto looter = loot.find(guid))
                looter.deliver(lootStartRoll(loot.target, item.slot, item.itemId,
                    item.randomPropertyId, lootRollSeconds * 1000, item.suffixFactor, looter.looterMap, item.count,
                    looter.mayDisenchant(item.itemId), loot.rule != LootRule.needBeforeGreed
                    || looter.mayNeedItem(item.itemId)));
            else if (const node = guid in loot.remoteMembers)
            {
                const message = remoteMessage(GroupLootRoll.Action.offer, guid);
                if (!loot.sendRemoteRoll(*node, message))
                    votes[guid].vote = RollVote.pass;
            }
        }
    }

    private void resendRemoteOffers(long now)
    {
        if (!started || !serial || now >= endTime)
            return;
        foreach (guid; votes.keys)
            if (votes[guid].vote == RollVote.notEmittedYet && loot.find(guid) is null)
                if (const node = loot.rollMemberNode(guid))
                {
                    const message = remoteMessage(GroupLootRoll.Action.offer, guid);
                    loot.sendRemoteRoll(node, message);
                }
    }

    private GroupLootRoll remoteMessage(GroupLootRoll.Action action, ulong guid) const
    {
        return GroupLootRoll(action, loot.rollMap, loot.target, guid, serial, item.slot, item.itemId, item.count,
            item.randomPropertyId, item.condition, loot.rule == LootRule.needBeforeGreed);
    }

    /// `SMSG_LOOT_ROLL`: what one player chose (and rolled), or was passed for (`autoPass`).
    private void sendRoll(ulong player, uint number, uint type, bool autoPass = false)
    {
        toVoters(lootRoll(loot.target, item.slot, player, item.itemId, item.randomPropertyId, number, type, autoPass,
            item.suffixFactor));
    }

    /// `player` chose need, greed or pass; the group sees it. False if it may not vote.
    bool vote(ulong player, RollVote choice)
    {
        auto v = player in votes;
        if (!started || v is null || v.vote != RollVote.notEmittedYet)
            return false;
        if (choice == RollVote.notValid)
        {
            v.vote = choice; // the remote owner checked the item's condition
            if (loot.checkpoint !is null)
                loot.checkpoint();
            return true;
        }
        if (loot.rule == LootRule.needBeforeGreed && choice != RollVote.pass)
            if (auto looter = loot.find(player))
                if (!looter.canUseItem(item.itemId))
                    return false; // passed for it
        if (choice == RollVote.disenchant) // 3.3.5a's, by one here who may (`mayDisenchant`)
        {
            auto looter = loot.find(player);
            if (!isWotlk || looter is null || !looter.mayDisenchant(item.itemId))
                return false;
        }
        v.vote = choice;
        if (choice != RollVote.pass)
            v.number = cast(ubyte) uniform!"[]"(1, 100);
        if (loot.checkpoint !is null)
            loot.checkpoint();
        switch (choice)
        {
        case RollVote.pass:
            sendRoll(player, 128, 128);
            break;
        case RollVote.need:
            sendRoll(player, 0, 0);
            break;
        case RollVote.greed:
            sendRoll(player, 128, 2);
            break;
        case RollVote.disenchant:
            sendRoll(player, 128, 3);
            break;
        default:
            return false;
        }
        return true;
    }

    /// True when the roll is over (everyone chose, or the time is up).
    bool update(long now)
    {
        ulong winner;
        bool any;
        if (started && (allVoted(winner, any) || now >= endTime))
        {
            started = false;
            finish(winner, any);
            return true;
        }
        return false;
    }

    /// Whether everyone voted, and who won: need beats greed, then the higher number.
    private bool allVoted(out ulong winner, out bool any)
    {
        uint notVoted;
        bool someoneNeeds;
        ubyte best;
        uint tied; // (those with the best number so far: each as likely to win)
        void consider(ulong guid, ubyte number)
        {
            if (!any || number > best)
            {
                winner = guid;
                best = number;
                tied = 1;
                any = true;
            }
            else if (number == best && uniform(0, ++tied) == 0)
                winner = guid;
        }

        foreach (guid, v; votes)
            switch (v.vote)
            {
            case RollVote.need:
                if (!someoneNeeds) // (the greedy are out)
                {
                    someoneNeeds = true;
                    any = false;
                }
                consider(guid, v.number);
                break;
            case RollVote.greed:
            case RollVote.disenchant:
                if (!someoneNeeds)
                    consider(guid, v.number);
                break;
            case RollVote.notEmittedYet:
                ++notVoted;
                break;
            default:
                break;
            }
        return notVoted == 0;
    }

    /// The roll ends: the winner gets it; if nobody wanted it, anyone may take it.
    private void finish(ulong winner, bool any)
    {
        item.blocked = false;
        if (!any)
        {
            toVoters(lootAllPassed(loot.target, item.slot, item.itemId, item.randomPropertyId, item.suffixFactor));
            item.released = true;
        }
        else
        {
            const won = votes[winner];
            foreach (guid, v; votes)
                switch (v.vote)
                {
                case RollVote.pass:
                    break;
                case RollVote.notEmittedYet:
                case RollVote.notValid:
                    sendRoll(guid, 128, 128);
                    break;
                case RollVote.greed, RollVote.disenchant:
                    if (won.vote == RollVote.need)
                        break;
                    goto default;
                default:
                    sendRoll(guid, v.number, v.vote);
                    if (auto looter = loot.find(guid))
                        looter.rolled(item.itemId, v.vote == RollVote.need, v.number);
                    break;
                }
            toVoters(lootRollWon(loot.target, item.slot, item.itemId, item.randomPropertyId, winner, won.number,
                won.vote, item.suffixFactor));
            item.winner = winner;
            item.allowed = null;
            item.allowed[winner] = true;
            if (auto looter = loot.find(winner))
                loot.sendItem(looter, item, Yes.sendError, won.vote == RollVote.disenchant);
            else if (const node = loot.rollMemberNode(winner))
            {
                if (serial && loot.sendRemoteRoll !is null)
                {
                    item.blocked = true;
                    item.remoteAward = serial;
                    item.remoteAwardNode = node;
                    const message = remoteMessage(GroupLootRoll.Action.award, winner);
                    if (loot.checkpoint !is null && !loot.checkpoint())
                        return;
                    if (!loot.sendRemoteRoll(node, message))
                    {
                        item.blocked = false;
                        item.remoteAward = 0;
                        item.remoteAwardNode = 0;
                    }
                }
            }
        }
        if (loot.changed !is null)
            loot.changed();
    }
}

/// Group recipients see the same coin notification whether they are local or remote.
void grantLootCoinShare(Looter looter, uint copper)
{
    if (copper)
        looter.receiveMoney(copper);
    tellLootCoinShare(looter, copper);
}

/// The coins of a looter in no group. 3.3.5a's client is told of them (TrinityCore 3.3.5 `HandleLootMoneyOpcode`).
private void grantSoleCoins(Looter looter, uint copper)
{
    looter.receiveMoney(copper);
    static if (isWotlk)
        looter.deliver(lootMoneyNotify(copper, sole: true));
}

package(dmangos.world) void tellLootCoinShare(Looter looter, uint copper)
{
    looter.deliver(lootMoneyNotify(copper));
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

/// An unconfirmed split keeps the same payout token and shares when the corpse moves.
unittest
{
    auto looter = new TestLooter(7);
    auto loot = new Loot(50, (ulong guid) => guid == 7 ? looter : null);
    loot.rule = LootRule.groupLoot;
    loot.owners[7] = true;
    loot.remoteMembers[8] = 2;
    loot.gold = 11;
    loot.coinIssuer = 1;
    loot.coinNode = (ulong guid) => guid == 8 ? ushort(2) : ushort(0);
    loot.nextCoinPayout = () => 42UL;
    loot.saveCoinPayout = (const ref CoinPayout plan) => false;
    loot.sendGold(looter);
    assert(loot.gold == 11 && looter.money == 0);

    ByteWriter writer;
    loot.saveHandoff(writer, null, 0, withCoinPayout: true);
    auto reader = ByteReader(writer.data);
    auto moved = Loot.loadHandoff(loot.target, reader, withCoinPayout: true);
    assert(reader.empty);
    moved.find = loot.find;
    moved.saveCoinPayout = (const ref CoinPayout plan) {
        assert(plan.issuer == 1 && plan.token == 42 && plan.recipients == [CoinRecipient(7, 0, 6), CoinRecipient(8, 2, 5)]);
        return true;
    };
    uint notifications;
    moved.notifyCoinRecipients = (const ref CoinPayout) { ++notifications; };
    moved.sendGold(looter);
    moved.sendGold(looter);
    assert(!moved.gold && notifications == 1 && !looter.money);
}

version (unittest)
{
    /// A looter that keeps what it is sent.
    final class TestLooter : Looter
    {
        ulong guid;
        Opcode[] got;
        const(ubyte)[][] bodies;
        uint[] stored;
        uint money;
        bool full;
        bool windowOpen;
        bool cannotUse;  /// `canUseItem` says no
        bool enchanter;  /// `mayDisenchant` says yes
        uint[] disenchanted;

        this(ulong guid)
        {
            this.guid = guid;
        }

        @property ulong looterGuid() const
        {
            return guid;
        }

        @property uint looterMap() const
        {
            return 0;
        }

        void deliver(Opcode opcode, const(ubyte)[] body_)
        {
            got ~= opcode;
            bodies ~= body_.dup;
        }

        void deliver(const Packet packet) { deliver(packet.opcode, packet.body_); }

        uint storeLoot(uint item, uint count, int randomPropertyId, Flag!"sendError" sendError)
        {
            if (full)
                return 50; // EQUIP_ERR_INVENTORY_FULL
            stored ~= item;
            return 0;
        }

        void lootTradeable(uint entry, const(ulong)[] eligible) {}

        void rolled(uint item, bool need, uint number) {}

        void receiveMoney(uint copper)
        {
            money += copper;
        }

        bool canUseItem(uint item)
        {
            return !cannotUse;
        }

        bool mayNeedItem(uint item)
        {
            return !cannotUse;
        }

        bool mayDisenchant(uint item)
        {
            return enchanter;
        }

        void receiveDisenchanted(uint item)
        {
            disenchanted ~= item;
        }

        bool passesOnLoot()
        {
            return false;
        }

        bool mayHoldMore(uint item)
        {
            return true;
        }

        void lootWindow(ulong target, bool open)
        {
            windowOpen = open;
        }
    }
}

/// Entries roll on their own chance, a group gives at most one, references are followed.
unittest
{
    auto stores = LootStores.create();
    stores.creature.add(1, lootRow(100, 100, 0, 1, 1, 0));    // always
    stores.creature.add(1, lootRow(101, 0.0001f, 0, 1, 1, 0)); // never, in practice
    stores.creature.add(1, lootRow(102, 50, 1, 1, 1, 0));     // group 1: one of these two
    stores.creature.add(1, lootRow(103, 50, 1, 1, 1, 0));
    stores.creature.add(1, lootRow(0, 100, 0, -7, 2, 0));     // reference 7, twice
    stores.reference.add(7, lootRow(200, 100, 0, 3, 3, 0));   // three of it
    stores.creature.add(1, lootRow(300, -100, 0, 1, 1, 0));   // a quest drop
    StaticMap!(uint, ItemTemplate) protos;
    foreach (id; [100u, 101, 102, 103, 200, 300])
    {
        ItemTemplate t;
        t.entry = id;
        t.displayId = id + 1000;
        protos[id] = t;
    }
    auto random = Random(42);
    foreach (_; 0 .. 50)
    {
        auto loot = new Loot(1, (ulong guid) => cast(Looter) null);
        loot.owners[7] = true;
        loot.fill(stores.creature[1], stores, protos, random, null,
            (ulong player, const LootItem item) => !item.quest);
        uint[uint] count;
        foreach (item; loot.items)
            ++count[item.itemId];
        assert(count.get(100, 0) == 1 && 101 !in count);
        assert(count.get(102, 0) + count.get(103, 0) == 1, "one of the group");
        assert(count.get(200, 0) == 2 && loot.items[0].count == 1);
        foreach (item; loot.items)
            if (item.itemId == 200)
                assert(item.count == 3);
        // The quest drop is there but nobody may see it.
        foreach (item; loot.items)
            if (item.itemId == 300)
                assert(item.slotTypeFor(7, loot) == LootSlotType.none);
    }
}

/// A single player's loot: shown, the money and items taken, and then it is looted.
unittest
{
    auto looter = new TestLooter(7);
    auto loot = new Loot(1, (ulong guid) => guid == 7 ? cast(Looter) looter : null);
    loot.owners[7] = true;
    loot.currentLooter = 7;
    auto item = new LootItem;
    item.itemId = 100;
    item.count = 1;
    item.allowed[7] = true;
    loot.items ~= item;
    loot.gold = 25;
    bool done;
    loot.lootedForAll = () { done = true; };
    assert(loot.canLoot(7) && !loot.canLoot(8));

    loot.showContentTo(looter);
    assert(looter.got == [Opcode.SMSG_LOOT_RESPONSE] && looter.windowOpen);
    const response = looter.bodies[0];
    assert(response[8] == ClientLootType.corpse && response[9] == 25 && response[13] == 1, "25 copper, one item");
    loot.sendGold(looter);
    assert(looter.money == 25 && loot.gold == 0 && !done);
    loot.sendItem(looter, item);
    assert(looter.stored == [100] && done && !looter.windowOpen && loot.lootedFor(7));
}

/// Round robin: the current looter first; once it releases, the others.
unittest
{
    auto a = new TestLooter(1), b = new TestLooter(2);
    auto loot = new Loot(9, (ulong guid) => guid == 1 ? cast(Looter) a : guid == 2 ? b : null);
    loot.rule = LootRule.roundRobin;
    loot.owners[1] = true;
    loot.owners[2] = true;
    loot.currentLooter = 1;
    auto item = new LootItem;
    item.itemId = 100;
    item.underThreshold = true;
    item.allowed[1] = true;
    item.allowed[2] = true;
    loot.items ~= item;
    assert(loot.canLoot(1) && !loot.canLoot(2));
    loot.showContentTo(a);
    loot.release(a);
    assert(loot.canLoot(2) && item.slotTypeFor(2, loot) == LootSlotType.normal);
}

/// Group loot: an item over the threshold is rolled for; need beats greed.
unittest
{
    auto a = new TestLooter(1), b = new TestLooter(2);
    auto loot = new Loot(9, (ulong guid) => guid == 1 ? cast(Looter) a : guid == 2 ? b : null);
    long now = 1000;
    loot.clock = () => now;
    loot.rule = LootRule.groupLoot;
    loot.owners[1] = true;
    loot.owners[2] = true;
    loot.currentLooter = 1;
    auto item = new LootItem;
    item.itemId = 100;
    item.quality = 2;
    item.blocked = true;
    item.allowed[1] = true;
    item.allowed[2] = true;
    loot.items ~= item;
    loot.haveItemOverThreshold = true;
    assert(loot.canLoot(2), "anyone may open it to see what is rolled for");
    loot.showContentTo(b);
    assert(a.got == [Opcode.SMSG_LOOT_START_ROLL] && item.slotTypeFor(2, loot) == lockedSlot);
    loot.vote(a, 0, RollVote.greed);
    loot.vote(b, 0, RollVote.need);
    assert(b.stored == [100] && a.stored.length == 0, "need wins");
    import std.algorithm.searching : canFind;

    assert(a.got.canFind(Opcode.SMSG_LOOT_ROLL_WON) && loot.rolls.length == 0);

    // Nobody answers: after a minute, it is anyone's.
    auto other = new LootItem;
    other.itemId = 101;
    other.quality = 3;
    other.slot = 1;
    other.blocked = true;
    other.allowed[1] = true;
    other.allowed[2] = true;
    loot.items ~= other;
    auto roll = new LootRoll(loot, other);
    assert(roll.tryToStart(now));
    loot.rolls[1] = roll;
    now += 61;
    loot.update();
    assert(loot.rolls.length == 0 && other.released && !other.blocked);
}

/// A group's money "as evenly as possible": 10 copper among three, 4 to the looter and 3 to each of the others; none
/// lost (it was 3 each, a copper gone).
unittest
{
    auto a = new TestLooter(1), b = new TestLooter(2), c = new TestLooter(3);
    auto loot = new Loot(9, (ulong guid) => guid == 1 ? cast(Looter) a : guid == 2 ? b : guid == 3 ? c : null);
    loot.rule = LootRule.groupLoot;
    foreach (guid; [1UL, 2, 3])
        loot.owners[guid] = true;
    loot.currentLooter = 2;
    loot.gold = 10;
    loot.sendGold(b);
    assert(b.money == 4 && a.money == 3 && c.money == 3);
    loot.gold = 11;
    loot.sendGold(c);
    assert(c.money == 3 + 4 && a.money == 3 + 4 && b.money == 4 + 3, "the looter, then by guid");
}

/**
 * Patch 3.3.0's need before greed, beyond being able to use it: "pure melee will be unable to roll on spell power
 * items, and classes are limited to their dominant armor type" (a cloak is anyone's cloth). Whether class `classId`
 * may need `item`.
 */
bool needableBy(ubyte classId, const ref ItemTemplate item) pure nothrow @nogc @safe
{
    import dmangos.world.core.defines : ItemClass;

    enum ubyte cloak = 16;
    enum uint spellPower = 45; // ITEM_MOD_SPELL_POWER
    // cloth 1, leather 2, mail 3, plate 4, by class (warrior .. druid; 10 none)
    static immutable ubyte[12] dominant = [0, 4, 4, 3, 2, 1, 4, 3, 1, 1, 0, 2];
    if (item.itemClass == ItemClass.armor && item.subClass >= 1 && item.subClass <= 4 && item.inventoryType != cloak
            && classId < dominant.length && item.subClass != dominant[classId])
        return false;
    if (classId == 1 || classId == 4 || classId == 6) // warrior, rogue, death knight: pure melee
        foreach (ref stat; item.details.stats)
            if (stat.type == spellPower && stat.value > 0)
                return false;
    return true;
}

unittest
{
    import dmangos.world.core.defines : ItemClass;

    ItemTemplate mail = {itemClass: ItemClass.armor, subClass: 3, inventoryType: 5};
    assert(needableBy(3, mail) && needableBy(7, mail), "a hunter's, a shaman's");
    assert(!needableBy(2, mail) && !needableBy(5, mail), "not a paladin's (plate), nor a priest's");
    ItemTemplate cape = {itemClass: ItemClass.armor, subClass: 1, inventoryType: 16};
    assert(needableBy(1, cape), "a cloak: anyone's");
    ItemTemplate staff = {itemClass: ItemClass.weapon, subClass: 10};
    staff.details.stats[0].type = 45;
    staff.details.stats[0].value = 50;
    assert(needableBy(11, staff) && !needableBy(1, staff) && !needableBy(6, staff), "spell power: not pure melee's");
}

/// Need before greed: those who cannot use the item are passed for it, with no roll window, and may not roll; the
/// others roll.
unittest
{
    import std.algorithm.searching : canFind;

    auto a = new TestLooter(1), b = new TestLooter(2);
    b.cannotUse = true;
    auto loot = new Loot(9, (ulong guid) => guid == 1 ? cast(Looter) a : guid == 2 ? b : null);
    long now = 1000;
    loot.clock = () => now;
    loot.rule = LootRule.needBeforeGreed;
    loot.owners[1] = true;
    loot.owners[2] = true;
    loot.currentLooter = 1;
    auto item = new LootItem;
    item.itemId = 100;
    item.quality = 2;
    item.blocked = true;
    item.allowed[1] = true;
    item.allowed[2] = true;
    loot.items ~= item;
    auto roll = new LootRoll(loot, item);
    assert(roll.tryToStart(now));
    loot.rolls[0] = roll;
    assert(a.got == [Opcode.SMSG_LOOT_START_ROLL, Opcode.SMSG_LOOT_ROLL], "a's window, and b's pass");
    assert(!b.got.canFind(Opcode.SMSG_LOOT_START_ROLL) && b.got == [Opcode.SMSG_LOOT_ROLL]);
    assert(b.bodies[0][$ - 1] == 1, "an automatic pass");
    loot.vote(b, 0, RollVote.greed);
    assert(loot.rolls.length == 1, "b's greed refused");
    loot.vote(a, 0, RollVote.greed);
    assert(a.stored == [100] && b.stored.length == 0 && loot.rolls.length == 0, "a's alone");
}

/// A handoff keeps the first vote and the original roll deadline, with one award to its winner.
unittest
{
    auto a = new TestLooter(1), b = new TestLooter(2);
    Looter find(ulong guid) { return guid == a.guid ? a : guid == b.guid ? b : null; }
    auto loot = new Loot(9, &find);
    long now = 1000;
    loot.clock = () => now;
    loot.rule = LootRule.groupLoot;
    loot.owners[1] = loot.owners[2] = true;
    auto item = new LootItem;
    item.itemId = 100;
    item.count = 1;
    item.quality = 2;
    item.allowed[1] = item.allowed[2] = true;
    loot.items ~= item;
    auto roll = new LootRoll(loot, item);
    assert(roll.tryToStart(now));
    loot.rolls[0] = roll;
    loot.vote(a, 0, RollVote.need);
    assert(a.stored.length == 0 && b.stored.length == 0);

    ByteWriter writer;
    loot.saveHandoff(writer);
    auto reader = ByteReader(writer.data);
    auto restored = Loot.loadHandoff(loot.target, reader);
    restored.find = &find;
    restored.clock = () => now;
    assert(!reader.remaining && restored.itemInSlot(0).blocked);
    assert(restored.rolls[0].votes[a.guid].vote == RollVote.need);
    restored.vote(a, 0, RollVote.pass); // a duplicate vote cannot reverse the original need
    now += lootRollSeconds - 1;
    restored.update();
    assert(a.stored.length == 0 && b.stored.length == 0 && restored.rolls.length == 1);
    ++now;
    restored.update();
    restored.vote(b, 0, RollVote.need);
    assert(a.stored == [100] && b.stored.length == 0 && !restored.rolls.length);
    assert(restored.itemInSlot(0).allowed.length == 0);
}

/// A pending remote quest-rights request is sent again after a clean handoff, within its original time.
unittest
{
    foreach (expired; [false, true])
    {
        auto recipient = new TestLooter(8);
        auto loot = new Loot(100, (ulong who) => who == 8 ? cast(Looter) recipient : null);
        long now = 1000;
        loot.clock = () => now;
        loot.remoteMembers[8] = 4;
        auto item = new LootItem;
        item.itemId = 42;
        item.count = 1;
        item.quest = true;
        loot.items ~= item;
        uint sent;
        bool check(ushort peer, const ref QuestLootCheck request)
        {
            assert(peer == 4 && request.map == 1 && request.loot == 100 && request.player == 8
                && request.sequence == 4000 && request.items[0] == 42 && !request.reply);
            ++sent;
            return true;
        }
        loot.beginQuestLootChecks(1, () => 4000UL, &check);
        assert(sent == 1 && !loot.canLoot(8));
        ByteWriter writer;
        loot.saveHandoff(writer);
        auto reader = ByteReader(writer.data);
        auto arrived = Loot.loadHandoff(100, reader);
        arrived.find = loot.find;
        arrived.clock = loot.clock;
        arrived.resumeQuestLootChecks(1, &check);
        assert(sent == 1);
        now += expired ? 5 : 1;
        arrived.update();
        assert(sent == (expired ? 1 : 2) && !arrived.canLoot(8));
        const reply = QuestLootCheck(1, 100, 8, 4000, true, 1);
        arrived.acceptQuestLootCheck(5, reply);
        assert(!arrived.canLoot(8), "only the originally queried player's node can confirm the quest");
        arrived.acceptQuestLootCheck(4, reply);
        assert(arrived.canLoot(8) == !expired);
        if (!expired)
        {
            assert(arrived.sendItem(recipient, arrived.itemInSlot(0)) == 0);
            arrived.acceptQuestLootCheck(4, reply);
            arrived.update();
            assert(!arrived.canLoot(8) && recipient.stored == [42] && sent == 2);
        }
    }
}
