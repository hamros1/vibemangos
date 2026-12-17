/// `WorldDatabase` in memory, for tests: see `dmangos.world.data.database`.
module dmangos.world.data.database.memory;

import dmangos.world.data.database;
import dmangos.world.data.database.memoryitems : MemoryItemSettlements;
import dmangos.cluster.protocol : ScriptQuestCredit;
import dmangos.world.combat.honorweek : HonorWeekEntry;
import dmangos.cluster.services : ServiceKind;
import std.algorithm.iteration : filter, map;
import std.array : array;
import std.typecons : Nullable, nullable;
import std.uni : sicmp, toLower;

import dmangos.crypto.srp6 : sessionKeyLength;
import dmangos.mysql : DatabaseException, MySqlConnection;
import dmangos.world.gm.access : GmAccess;
import dmangos.auth.accounts : canonicalAccountName, decodeBigNumberHex;
import dmangos.world.character.store : CharacterOwner, CharacterStatements, DeleteOptions, EquipmentSetRecord,
    GuidCounters, ItemRefundRecord, NameInfo;
import dmangos.world.character.store : AchievementRecords;
import dmangos.clientversion : isTbc;
import dmangos.world.creatures.linking : CreatureLink;
import dmangos.world.spells : SpellData;
public import dmangos.world.character.store : GroupMemberRecord, GroupRecord;
import dmangos.world.objects.movement : Position;
import dmangos.world.creatures.motion : MotionType, WaypointNode;
import dmangos.world.creatures.creature : CreatureSpawn;
import dmangos.world.objects.gameobject : GameObjectSpawn;
import dmangos.world.character.inventory : ItemChange, ItemRecord, ItemState;
import dmangos.world.creatures.npcdata : VendorItem, readVendorItems;
import dmangos.world.data.worldcatalog : WorldCatalog, WorldCatalogJournal, WorldCatalogKey, WorldCatalogVersion;
import dmangos.world.character.quests : QuestStatus;
import dmangos.world.character.reputation : ReputationRecord;
import dmangos.world.social.auctionhouse : AuctionRecord;
import dmangos.world.character.player : CharacterData, CharacterProgress, HomeBind, tutorialFields;
import dmangos.world.data.worlddata : AreaTriggerTeleport, areaTriggerTeleportQuery, creatureSpawnQuery, GameTele,
    gameObjectSpawnFromRow, gameObjectSpawnQuery, gameTeleQuery;
import dmangos.world.character.playercreate : NewCharacter;
import dmangos.world.character.calendarstore : CalendarEventRecord, CalendarInviteRecord;

import dmangos.auth.staffroles : staffAccess, changeStaffRole, defaultRoleGrants;

/// A `WorldDatabase` for tests.
final class MemoryWorldDatabase : WorldDatabase, WriteLedger
{
    ulong[uint] appliedWrites; /// `WriteLedger`: by stream

    void prepareLedger() {}
    ulong appliedUpTo(uint stream) { return appliedWrites.get(stream, 0); }

    void applying(uint stream, ulong seq, scope void delegate() work, scope void delegate() beforeCommit)
    {
        if (appliedWrites.get(stream, 0) >= seq)
            return; // carried out already (`WriteLedger.applying`)
        beforeCommit(); // nothing to roll back: what it refuses is not carried out
        work(); // a write that throws records nothing
        appliedWrites[stream] = seq;
    }

    bool writesFor(uint stream, uint character)
    {
        const claimed = character in characterOwners;
        return claimed is null || *claimed == stream;
    }

    void claimCharacter(uint guid, uint stream) { characterOwners[guid] = stream; }

    uint[uint] characterOwners; /// the stream that plays each character (`claimCharacter`)

    WorldAccount[string] accounts;        /// by canonical name
    CharacterRecord[][uint] characterLists; /// by account id
    bool[uint] bannedAccounts;
    bool[string] bannedAddresses;
    string[] logons;
    NewCharacter[uint] saved;      /// characters created through `saveNewCharacter`, by guid
    uint[uint] realmCounts;        /// `realmcharacters.numchars` for this realm, by account
    uint[uint] otherRealmCounts;   /// characters on other realms, by account
    bool[uint] tutorialRows;       /// accounts with a `character_tutorial` row
    bool[uint] guildLeaders;
    uint[] deleted;
    CharacterData[uint] loadable;     /// what `loadCharacter` returns, by guid
    HomeBind[uint] homeBinds;         /// inserted home binds, by guid
    bool[uint] online;                /// characters marked online
    CharacterProgress[] progressSaves;
    uint[4][] actionButtonWrites;     /// guid, button, action, type
    uint[tutorialFields][uint] tutorialSaves; /// by account
    GroupRecord[uint] groups;         /// `groups` and `group_member`, by group id
    private struct SavedLootTurn
    {
        ushort node;
        ulong drop;
        GroupLootRotation rotation;
        long at;
    }
    private SavedLootTurn[][uint] groupLootTurns;
    private struct LootCoinKey
    {
        ushort issuer;
        ulong token;
        uint player;
    }
    private struct SavedLootCoin
    {
        uint copper;
        long paidAt;
    }
    private SavedLootCoin[LootCoinKey] lootCredits;
    long[uint] muteTimes;             /// by account id
    bool[uint][uint] spellRows;       /// guid -> spells learned through `saveSpell`
    uint[2][uint][uint] skillRows;    /// guid -> skill -> value, max
    ItemRecord[uint] itemRows;        /// item guid -> the item, as saved
    uint[uint] itemOwners;            /// item guid -> owner
    uint[2][uint] moneySaves;         /// guid -> money and playerBytes2, as `saveInventory` last saved them
    LookupResult[][LookupTable] lookupRows; /// what `lookup` searches
    GameTele[] teleportRows;          /// `game_tele`
    AreaTriggerTeleport[] areaTriggerRows;

    void setMuteTime(uint accountId, long until)
    {
        muteTimes[accountId] = until;
        foreach (ref account; accounts)
            if (account.id == accountId)
                account.muteTime = until;
    }

    uint characterGuid(string name)
    {
        foreach (list; characterLists)
            foreach (record; list)
                if (sicmp(record.name, name) == 0)
                    return record.guid;
        foreach (guid, c; loadable)
            if (sicmp(c.name, name) == 0)
                return guid;
        return 0;
    }

    string[2][] bugReports;
    const(ubyte)[][string] accountDataRows;
    void saveAccountData(bool perCharacter, uint owner, uint type, long time, const(ubyte)[] data)
    {
        import std.format : format;

        accountDataRows[format!"%s:%s:%s"(perCharacter, owner, type)] = data.idup;
    }
    const(ubyte)[] accountData(bool perCharacter, uint owner, uint type)
    {
        import std.format : format;

        return accountDataRows.get(format!"%s:%s:%s"(perCharacter, owner, type), null);
    }
    uint[8] accountDataTimes(bool perCharacter, uint owner) { return (uint[8]).init; }
    void saveBugReport(string type, string content) { bugReports ~= [type, content]; }
    uint[2][uint] giftRows; /// by item: its entry and flags
    void saveGift(uint owner, uint item, uint entry, uint flags) { giftRows[item] = [entry, flags]; }
    bool loadGift(uint item, out uint entry, out uint flags)
    {
        if (auto g = item in giftRows)
        {
            entry = (*g)[0];
            flags = (*g)[1];
            return true;
        }
        return false;
    }
    void deleteGift(uint item) { giftRows.remove(item); }
    long[uint] raidResetRows;
    long[uint] loadRaidResets() { return raidResetRows.dup; }
    void saveRaidReset(uint map, long time) { raidResetRows[map] = time; }
    AuraRecord[][uint] petAuraRows;
    ulong[2][][uint] petCooldownRows;
    void savePetAuras(uint pet, const(AuraRecord)[] auras) { petAuraRows[pet] = auras.dup; }
    AuraRecord[] loadPetAuras(uint pet) { return petAuraRows.get(pet, null).dup; }
    void savePetCooldowns(uint pet, const(ulong[2])[] cooldowns) { petCooldownRows[pet] = cooldowns.dup; }
    ulong[2][] loadPetCooldowns(uint pet) { return petCooldownRows.get(pet, null).dup; }
    string[uint] worldStateRows;
    string worldState(uint id) { return worldStateRows.get(id, null); }
    void saveWorldState(uint id, string data) { worldStateRows[id] = data; }

    private ServiceCheckpoint[uint][ServiceKind] serviceCheckpoints;
    ServiceCheckpoint loadServiceCheckpoint(ServiceKind kind, uint realm)
    {
        import std.algorithm.searching : canFind;

        assert(checkpointedServices.canFind(kind), "no checkpoint table for this service"); // as the database's
        return serviceCheckpoints.get(kind, null).get(realm, ServiceCheckpoint.init);
    }

    bool saveServiceCheckpoint(ServiceKind kind, uint realm, const ref ServiceCheckpoint checkpoint)
    {
        if (loadServiceCheckpoint(kind, realm).revision != checkpoint.revision)
            return false;
        serviceCheckpoints[kind][realm] = checkpoint;
        ++serviceCheckpoints[kind][realm].revision;
        return true;
    }
    private BattlegroundCheckpoint[uint][uint][uint] battlegroundCheckpoints;
    BattlegroundCheckpoint[] loadBattlegroundCheckpoints(uint realm, uint map, long since)
    {
        import std.algorithm.searching : startsWith;

        BattlegroundCheckpoint[] rows;
        foreach (row; battlegroundCheckpoints.get(realm, null).get(map, null))
            if (row.state.length && (row.at >= since || row.state.startsWith("F:")))
                rows ~= row;
        return rows;
    }
    bool saveBattlegroundCheckpoint(uint realm, uint map, const ref BattlegroundCheckpoint checkpoint)
    {
        return saveBattlegroundCheckpoint(realm, map, checkpoint, null);
    }

    bool saveBattlegroundCheckpoint(uint realm, uint map, const ref BattlegroundCheckpoint checkpoint,
        const(BattlegroundEventReward)[] rewards)
    {
        auto refRows = &battlegroundCheckpoints.require(realm, null).require(map, null);
        if (refRows.get(checkpoint.instance, BattlegroundCheckpoint.init).revision != checkpoint.revision)
            return false;
        (*refRows)[checkpoint.instance] = checkpoint;
        ++(*refRows)[checkpoint.instance].revision;
        foreach (ref reward; rewards)
            battlegroundEventRewards.require([reward.reward.realm, reward.reward.match, reward.event,
                reward.reward.player], cast(BattlegroundEventReward) reward);
        return true;
    }

    /// Event rewards not yet paid, by realm, match, event and player.
    BattlegroundEventReward[ulong[4]] battlegroundEventRewards;
    private bool[ulong[4]] paidBattlegroundEvents;

    BattlegroundEventReward[] pendingBattlegroundEventRewards()
    {
        BattlegroundEventReward[] pending;
        foreach (key, ref reward; battlegroundEventRewards)
            if (key !in paidBattlegroundEvents)
                pending ~= reward;
        return pending;
    }

    bool payBattlegroundEventReward(const ref BattlegroundEventReward reward, const ref BattlegroundPayment payment)
    {
        const ulong[4] key = [reward.reward.realm, reward.reward.match, reward.event, reward.reward.player];
        if (key !in battlegroundEventRewards || key in paidBattlegroundEvents)
            return false;
        paidBattlegroundEvents[key] = true;
        if (payment.quests.length)
            saveQuestStatus(reward.reward.player, payment.quests);
        saveReputation(reward.reward.player, payment.reputation);
        if (reward.reward.honor)
            saveHonor(reward.reward.player, loadHonor(reward.reward.player).columns,
                [HonorPointRecord(0, reward.reward.player, reward.reward.honor, reward.reward.honorDay, 1)]);
        return true;
    }

    private bool[uint[2]] publishedBattlegroundResults;
    private BattlegroundReward[uint[3]] battlegroundRewards;

    bool publishBattlegroundResult(uint realm, uint match, const PvpStatsBattleground result,
        const(PvpStatsPlayer)[] scores, const(BattlegroundReward)[] rewards, bool keepStatistics)
    {
        const uint[2] key = [realm, match];
        if (key in publishedBattlegroundResults)
            return true;
        publishedBattlegroundResults[key] = true;
        foreach (ref reward; rewards)
            battlegroundRewards[[realm, match, reward.player]] = cast(BattlegroundReward) reward;
        if (keepStatistics)
            savePvpStats(result, scores);
        return true;
    }

    BattlegroundReward[] pendingBattlegroundRewards() { return battlegroundRewards.values; }

    bool payBattlegroundReward(const ref BattlegroundReward reward, const ref BattlegroundPayment payment)
    {
        if (!battlegroundRewards.remove([reward.realm, reward.match, reward.player]))
            return false;
        if (payment.inventory.length)
            saveInventory(reward.player, payment.money, payment.playerBytes, payment.inventory);
        if (payment.mail.id)
        {
            saveLooseItem(payment.mailedItem, reward.player);
            sendMail(payment.mail);
        }
        saveReputation(reward.player, payment.reputation);
        if (reward.honor)
            saveHonor(reward.player, loadHonor(reward.player).columns,
                [HonorPointRecord(0, reward.player, reward.honor, reward.honorDay, 1)]);
        return true;
    }
    bool[ushort] gameEventStatusRows;
    ushort[] gameEventStatus() { return gameEventStatusRows.keys; }
    void setGameEventStatus(ushort event, bool on)
    {
        if (on)
            gameEventStatusRows[event] = true;
        else
            gameEventStatusRows.remove(event);
    }
    uint[] charactersFor(uint raceMask, uint quest)
    {
        uint[] found;
        foreach (guid, ref c; loadable)
            if (c.race && (raceMask & (1u << (c.race - 1))))
                if (quest == 0 || (guid in questRows && quest in questRows[guid] && questRows[guid][quest].rewarded))
                    found ~= guid;
        return found;
    }
    ubyte characterLevel(uint guid)
    {
        return cast(ubyte) loadable.get(guid, CharacterData.init).level;
    }
    CalendarEventRecord[uint] calendarRows; /// by id
    CalendarEventRecord calendarEvent(uint id)
    {
        auto e = calendarRows.get(id, CalendarEventRecord.init);
        e.invites = e.invites.map!(delegate CalendarInviteRecord(i) { // what a join reads of the character
            if (auto c = i.invitee in loadable)
                i.level = cast(ubyte) c.level;
            foreach (guild, ref g; guildRows)
                foreach (ref m; g.members)
                    if (m.guid == i.invitee)
                        i.guild = guild;
            return i;
        }).array;
        return e;
    }
    CalendarEventRecord[] calendarEvents(uint player, uint guild)
    {
        CalendarEventRecord[] found;
        foreach (id; calendarRows.keys)
        {
            auto e = calendarEvent(id);
            e.invites = e.invites.filter!(i => i.invitee == player).array;
            if (e.creator == player || (e.guild && e.guild == guild) || e.invites.length)
                found ~= e;
        }
        return found;
    }
    uint addCalendarEvent(const ref CalendarEventRecord event)
    {
        CalendarEventRecord e = event.copy;
        e.id = cast(uint) calendarRows.length + 1;
        calendarRows[e.id] = e;
        return e.id;
    }
    void saveCalendarEvent(const ref CalendarEventRecord event)
    {
        if (auto e = event.id in calendarRows)
        {
            auto invites = e.invites;
            *e = event.copy;
            e.invites = invites;
        }
    }
    void deleteCalendarEvent(uint id) { calendarRows.remove(id); }
    void saveCalendarInvite(uint event, const ref CalendarInviteRecord invite)
    {
        deleteCalendarInvite(event, invite.invitee);
        if (auto e = event in calendarRows)
            e.invites ~= invite;
    }
    void deleteCalendarInvite(uint event, uint invitee)
    {
        if (auto e = event in calendarRows)
            e.invites = e.invites.filter!(i => i.invitee != invitee).array;
    }
    void purgeCalendar(long before)
    {
        foreach (id; calendarRows.keys)
            if (calendarRows[id].date < before)
                calendarRows.remove(id);
    }
    TicketRecord[] ticketRows;
    TicketRecord[] tickets(bool all)
    {
        return ticketRows.filter!(t => all || !t.closed).array;
    }
    uint addTicket(TicketRecord ticket)
    {
        ticket.id = cast(uint) ticketRows.length + 1;
        ticketRows ~= ticket;
        return ticket.id;
    }
    void updateTicketText(uint id, string text, long now)
    {
        foreach (ref t; ticketRows)
            if (t.id == id)
                t.text = text;
    }
    void closeTicket(uint id)
    {
        foreach (ref t; ticketRows)
            if (t.id == id)
                t.closed = true;
    }
    void deleteTicket(uint id)
    {
        import std.algorithm.mutation : remove;

        foreach (i, t; ticketRows)
            if (t.id == id)
            {
                ticketRows = ticketRows.remove(i);
                return;
            }
    }

    void moveOfflineCharacter(uint guid, uint map, float x, float y, float z, uint zone)
    {
        if (auto c = guid in loadable)
        {
            c.map = map;
            c.zone = zone;
            c.position = Position(x, y, z, c.position.orientation);
        }
    }

    string[uint] guildRenames; /// `renameGuild`'s writes, by guild

    void renameGuild(uint guildId, string name)
    {
        guildRenames[guildId] = name;
    }

    void addAtLoginFlags(uint guid, uint flags)
    {
        foreach (ref list; characterLists)
            foreach (ref record; list)
                if (record.guid == guid)
                    record.atLogin |= flags;
        if (auto c = guid in loadable)
            c.atLogin |= flags;
    }

    GmNameReview[] gmNamesToReview()
    {
        GmNameReview[] names;
        foreach (guid, ref row; loadable)
            if (row.account && !(row.atLogin & 1))
                names ~= GmNameReview(guid, row.name);
        return names;
    }

    bool gmMarkNameForChange(uint guid, string name)
    {
        if (auto row = guid in loadable)
            if (row.name == name && !(row.atLogin & 1))
            {
                addAtLoginFlags(guid, 1);
                return true;
            }
        return false;
    }

    void renameCharacter(uint guid, string newName)
    {
        foreach (n, owner; nameClaims.dup)
            if (owner == guid && n != newName.toLower)
                nameClaims.remove(n);
        foreach (ref list; characterLists)
            foreach (ref record; list)
                if (record.guid == guid)
                {
                    record.name = newName;
                    record.atLogin &= ~1u;
                }
        if (auto c = guid in loadable)
            c.name = newName;
    }

    void saveSpell(uint guid, uint spell, bool active, bool disabled)
    {
        spellRows[guid][spell] = true;
    }

    void deleteSpell(uint guid, uint spell)
    {
        if (auto spells = guid in spellRows)
            (*spells).remove(spell);
    }

    void saveSkill(uint guid, uint skill, uint value, uint max)
    {
        if (max)
            skillRows[guid][skill] = [value, max];
        else if (auto skills = guid in skillRows)
            (*skills).remove(skill);
    }

    void saveInventory(uint owner, uint money, uint playerBytes2, const(ItemChange)[] changes)
    {
        foreach (change; changes)
            final switch (change.state)
            {
            case ItemState.new_, ItemState.changed:
                looseItems.remove(change.record.guid);
                itemRows[change.record.guid] = cast(ItemRecord) change.record;
                itemOwners[change.record.guid] = owner;
                break;
            case ItemState.removed:
                looseItems.remove(change.record.guid);
                itemRows.remove(change.record.guid);
                itemOwners.remove(change.record.guid);
                break;
            case ItemState.unchanged:
                break;
            }
        moneySaves[owner] = [money, playerBytes2];
    }

    void saveChestAward(uint owner, uint money, uint playerBytes2, const(ItemChange)[] changes,
        const InstanceChestRecord chest)
    {
        saveInventory(owner, money, playerBytes2, changes);
        saveInstanceChest(chest);
    }

    mixin MemoryItemSettlements;

    void saveCorpseAward(uint owner, uint money, uint playerBytes2, const(ItemChange)[] changes,
        const InstanceCorpseRecord corpse)
    {
        saveInventory(owner, money, playerBytes2, changes);
        saveInstanceCorpse(corpse, 0);
    }

    void savePickpocketAward(uint owner, uint money, uint playerBytes2, const(ItemChange)[] changes,
        const PickpocketRecord pocket)
    {
        saveInventory(owner, money, playerBytes2, changes);
        savePickpocket(pocket);
    }

    private LootAwardResult[LootAwardKey] lootAwards;
    private long[LootAwardKey] lootAwardTimes;

    LootAwardResult loadLootAward(const ref LootAwardKey key)
    {
        return lootAwards.get(key, LootAwardResult.init);
    }

    bool claimLootAward(const ref LootAwardKey key, long now)
    {
        if (key in lootAwards)
            return false;
        lootAwards[key] = LootAwardResult(true, lootAwardClaimed);
        lootAwardTimes[key] = now;
        return true;
    }

    void expireLootAward(const ref LootAwardKey key, long now)
    {
        import dmangos.world.character.inventory : InventoryResult;

        if (auto recorded = key in lootAwards)
        {
            if (recorded.claimed && lootAwardTimes.get(key, 0) <= now - lootAwardClaimSeconds)
                *recorded = LootAwardResult(true, InventoryResult.itemNotFound);
        }
        else
            lootAwards[key] = LootAwardResult(true, InventoryResult.itemNotFound);
    }

    void saveLootAward(const ref LootAwardKey key, ubyte error, long now, uint money, uint playerBytes2,
        const(ItemChange)[] changes)
    {
        auto recorded = key in lootAwards;
        if (error)
        {
            if (recorded is null)
                lootAwards[key] = LootAwardResult(true, error);
            else if (recorded.claimed)
                *recorded = LootAwardResult(true, error);
        }
        else if (recorded !is null && recorded.claimed)
        {
            *recorded = LootAwardResult(true, 0);
            saveInventory(key.player, money, playerBytes2, changes);
        }
    }

    LookupResult[] lookup(LookupTable table, string text, uint limit)
    {
        import std.algorithm.searching : canFind;
        LookupResult[] found;
        foreach (row; lookupRows.get(table, null))
            if (found.length < limit && row.name.toLower.canFind(text.toLower))
                found ~= row;
        return found;
    }

    void addTeleport(const GameTele tele)
    {
        teleportRows ~= tele;
        markWorldCatalogReload(WorldCatalogKey(WorldCatalog.teleports, 0));
    }

    bool deleteTeleport(string name)
    {
        import std.algorithm.mutation : remove;

        const before = teleportRows.length;
        teleportRows = teleportRows.remove!(t => t.name == name);
        if (teleportRows.length == before)
            return false;
        markWorldCatalogReload(WorldCatalogKey(WorldCatalog.teleports, 0));
        return true;
    }

    AreaTriggerTeleport[] loadAreaTriggerTeleports()
    {
        return areaTriggerRows.dup;
    }

    string[string] tunableRows; /// `script_tunable`

    string[string] loadScriptTunables()
    {
        return tunableRows.dup;
    }

    GameTele[] loadTeleports()
    {
        return teleportRows.dup;
    }

    private ulong[WorldCatalogKey] savedCatalogVersions;

    WorldCatalogVersion[] worldCatalogVersions()
    {
        WorldCatalogVersion[] versions;
        foreach (key, revision; savedCatalogVersions)
            versions ~= WorldCatalogVersion(key, revision, false);
        return versions;
    }

    void markWorldCatalogReload(WorldCatalogKey key)
    {
        ++savedCatalogVersions.require(key, 0);
    }

    VendorItem[] loadVendorItems(uint entry)
    {
        VendorItem[] result;
        foreach (ref row; vendorRows)
            if (row[0] == entry)
                result ~= VendorItem(row[1], 0, 0, cast(uint) result.length, 0);
        return result;
    }

    uint[] loadCreatureQuestRelations(bool start, uint entry)
    {
        uint[] quests;
        foreach (ref row; questRelationRows)
            if (row[0] == uint(start) && row[1] == entry)
                quests ~= row[2];
        return quests;
    }

    Nullable!float loadCreatureScale(uint entry)
    {
        if (auto scale = entry in creatureScales)
            return nullable(*scale);
        return Nullable!float.init;
    }

    GroupRecord[] loadGroups()
    {
        return groups.values;
    }

    GroupLootRotation loadGroupLootRotation(uint group, ushort node, ulong drop)
    {
        auto turns = groupLootTurns.get(group, null);
        foreach (ref turn; turns)
            if (turn.node == node && turn.drop == drop)
                return turn.rotation;
        if (!turns.length)
            return GroupLootRotation.init;
        const last = turns[$ - 1].rotation;
        return GroupLootRotation(last.nextLooter, 0, last.order);
    }

    bool recordGroupLootRotation(uint group, ushort node, ulong drop, const ref GroupLootRotation turn, long now)
    {
        import std.algorithm.mutation : remove;

        if (group !in groups || loadGroupLootRotation(group, node, drop).assigned)
            return false;
        auto turns = groupLootTurns.get(group, null).remove!(turn => turn.at < now - 120);
        groupLootTurns[group] = turns ~ SavedLootTurn(node, drop, GroupLootRotation(turn.nextLooter, turn.assigned, turn.order.dup), now);
        return true;
    }

    bool saveLootCoinSplit(ushort issuer, ulong token, const(LootCoinCredit)[] shares)
    {
        foreach (ref share; shares)
        {
            const key = LootCoinKey(issuer, token, share.player);
            if (share.copper && key !in lootCredits)
                lootCredits[key] = SavedLootCoin(share.copper);
        }
        return true;
    }

    uint[] pendingLootCoinPlayers()
    {
        bool[uint] players;
        foreach (key, ref credit; lootCredits)
            if (!credit.paidAt)
                players[key.player] = true;
        return players.keys;
    }

    LootCoinRedemption redeemLootCoins(uint player, uint wallet, long now)
    {
        import dmangos.world.core.money : Copper;

        auto character = player in loadable;
        if (character is null)
            return LootCoinRedemption.init;
        Copper credited;
        foreach (key, ref credit; lootCredits)
            if (key.player == player && !credit.paidAt)
            {
                credited = credited + Copper(credit.copper);
                credit.paidAt = now;
            }
        const saved = moneySaves.get(player, [character.money, character.playerBytes2]);
        const money = (Copper(wallet) + credited).amount;
        if (credited)
            saveInventory(player, money, saved[1], null);
        return LootCoinRedemption(true, money, credited.amount);
    }

    void createGroup(const ref GroupRecord group)
    {
        groupLootTurns.remove(group.id);
        GroupRecord row = cast(GroupRecord) group;
        row.members = null;
        groups[group.id] = row;
    }

    void updateGroup(const ref GroupRecord group)
    {
        auto row = &groups[group.id];
        auto members = row.members;
        *row = cast(GroupRecord) group;
        row.members = members;
    }

    void deleteGroup(uint groupId)
    {
        groupLootTurns.remove(groupId);
        groups.remove(groupId);
    }

    void addGroupMember(uint groupId, const GroupMemberRecord member)
    {
        groups[groupId].members ~= member;
    }

    void updateGroupMember(const GroupMemberRecord member)
    {
        foreach (ref group; groups)
            foreach (ref m; group.members)
                if (m.guid == member.guid)
                    m = member;
    }

    void removeGroupMember(uint guid)
    {
        import std.algorithm.mutation : remove;

        foreach (ref group; groups)
            group.members = group.members.remove!(m => m.guid == guid);
    }

    Nullable!CharacterData loadCharacter(uint guid)
    {
        if (auto c = guid in loadable)
            return nullable(*c);
        return Nullable!CharacterData.init;
    }

    void updateHomeBind(uint guid, const HomeBind bind)
    {
        homeBinds[guid] = bind;
    }

    void insertHomeBind(uint guid, const HomeBind bind)
    {
        homeBinds[guid] = bind;
    }

    void setOnline(uint guid, uint accountId, bool isOnline, uint realmId)
    {
        if (isOnline)
            online[guid] = true;
        else
            online.remove(guid);
    }

    void markAllOffline(uint realmId)
    {
        online = null;
    }

    void markOfflineOf(uint stream, uint realmId)
    {
        foreach (guid; online.keys)
        {
            const owner = characterOwners.get(guid, realmId << 16);
            if (owner == stream || owner == realmId << 16)
                online.remove(guid);
        }
    }

    void saveProgress(const ref CharacterProgress progress)
    {
        progressSaves ~= progress;
    }

    void setActionButton(uint guid, ubyte button, uint action, ubyte type)
    {
        actionButtonWrites ~= [guid, uint(button), action, uint(type)];
    }

    void saveTutorials(uint accountId, const uint[tutorialFields] tutorials)
    {
        tutorialSaves[accountId] = tutorials;
    }

    CorpseRecord[uint] corpses;      /// by player
    AuraRecord[][uint] auraRows;     /// by player
    QuestStatus[uint][uint] questRows; /// by player, then quest
    MailRecord[uint] mails;          /// by id
    string[uint] itemTexts;          /// `item_text`
    ItemRecord[uint] looseItems;     /// items in the mail, by guid
    long[uint] creatureRespawns;     /// by spawn guid
    long[uint] gameObjectRespawns;   /// by spawn guid
    AuctionRecord[uint] auctions;    /// `auction`, by id
    ReputationRecord[uint][uint] reputationRows; /// `character_reputation`: by player, then faction
    HonorRecord[uint] honorRows;                 /// the honor columns and `character_honor_cp`, by player
    BattlegroundData[uint] battlegroundRows;     /// `character_battleground_data`, by player
    PvpStatsBattleground[] pvpStatsRows;         /// `pvpstats_battlegrounds`, in order (the id: the index + 1)
    PvpStatsPlayer[][] pvpStatsPlayerRows;       /// `pvpstats_players`, by battle (ditto)
    void savePvpStats(const PvpStatsBattleground battle, const(PvpStatsPlayer)[] players)
    {
        pvpStatsRows ~= battle;
        pvpStatsPlayerRows ~= players.dup;
    }
    uint nextMaintenance;                        /// `saved_variables.NextMaintenanceDate`

    void saveCorpse(const ref CorpseRecord c) { corpses[c.player] = c; }
    void saveAuras(uint player, const(AuraRecord)[] auras) { auraRows[player] = auras.dup; }
    CooldownRecord[][uint] cooldownRows; /// by player
    long[2][uint] talentResets; /// by player: cost, time
    uint[2][uint] appearances;  /// by player: `playerBytes`, `playerBytes2` a barber set
    GuildRecord[uint] guildRows; /// by id
    private ulong guildVersion = 1;
    private uint lastGuildId;
    ulong guildRevision() { return guildVersion; }
    ulong commitGuildChange(scope bool delegate(WorldDatabase db, ulong revision) change)
    {
        if (change(this, guildVersion))
            ++guildVersion;
        return guildVersion;
    }
    GuildRecord[] loadGuilds()
    {
        GuildRecord[] records;
        foreach (id, ref record; guildRows)
            records ~= loadGuild(id).get;
        return records;
    }
    Nullable!GuildRecord loadGuild(uint id)
    {
        if (auto g = id in guildRows)
        {
            GuildRecord copy = *g;
            copy.ranks = g.ranks.dup;
            copy.members = g.members.dup;
            copy.events = g.events.dup;
            foreach (ref m; copy.members)
                if (auto c = m.guid in loadable)
                {
                    m.name = c.name;
                    m.level = cast(ubyte) c.level;
                    m.classId = c.classId;
                    m.account = c.account;
                }
            return nullable(copy);
        }
        return Nullable!GuildRecord.init;
    }
    uint nextGuildId()
    {
        foreach (k, _; guildRows)
            if (k > lastGuildId)
                lastGuildId = k;
        return ++lastGuildId;
    }
    void saveGuild(const ref GuildRecord guild)
    {
        auto g = &guildRows.require(guild.id, GuildRecord.init);
        auto ranks = g.ranks, members = g.members, events = g.events;
        auto tabs = g.bankTabs, bankEvents = g.bankEvents, bankItems = g.bankItems;
        *g = cast(GuildRecord) guild;
        g.ranks = ranks;
        g.members = members;
        g.events = events;
        g.bankTabs = tabs;
        g.bankEvents = bankEvents;
        g.bankItems = bankItems;
    }
    void saveGuildRanks(uint guild, const(GuildRankRecord)[] ranks)
    {
        if (auto g = guild in guildRows)
            g.ranks = ranks.dup;
    }
    void saveGuildMember(uint guild, uint member, uint rank, string publicNote, string officerNote)
    {
        deleteGuildMember(member);
        if (auto g = guild in guildRows)
            g.members ~= GuildMemberRecord(member, rank, publicNote, officerNote);
    }
    void deleteGuildMember(uint member)
    {
        foreach (ref g; guildRows)
            g.members = g.members.filter!(m => m.guid != member).array;
    }
    void deleteGuild(uint guild) { guildRows.remove(guild); }
    void saveGuildBankMoney(uint guild, ulong money)
    {
        if (auto g = guild in guildRows)
            g.bankMoney = money;
    }
    void saveGuildBankTab(uint guild, const ref GuildBankTabRecord tab)
    {
        if (auto g = guild in guildRows)
        {
            if (tab.id >= g.bankTabs.length)
                g.bankTabs.length = tab.id + 1;
            g.bankTabs[tab.id] = tab;
        }
    }
    void saveGuildMemberBank(uint guild, uint member, const ref GuildMemberBank bank)
    {
        if (auto g = guild in guildRows)
            foreach (ref m; g.members)
                if (m.guid == member)
                    m.bank = bank;
    }
    void saveGuildBankEvent(uint guild, const ref GuildBankEventRecord event)
    {
        if (auto g = guild in guildRows)
            g.bankEvents ~= event;
    }
    void saveGuildBankItem(uint guild, const ref GuildBankItemRecord item)
    {
        deleteGuildBankItem(guild, item.tab, item.slot);
        if (auto g = guild in guildRows)
            g.bankItems ~= item;
        itemRows[item.item.guid] = item.item;
        looseItems[item.item.guid] = item.item;
    }
    void deleteGuildBankItem(uint guild, ubyte tab, ubyte slot)
    {
        if (auto g = guild in guildRows)
            g.bankItems = g.bankItems.filter!(i => i.tab != tab || i.slot != slot).array;
    }
    void saveGuildEvent(uint guild, const ref GuildEventRecord event)
    {
        if (auto g = guild in guildRows)
            g.events = g.events.filter!(e => e.logGuid != event.logGuid).array ~ event;
    }
    PetitionRecord[uint] petitionRows; /// by charter item
    uint[uint][uint] petitionAccounts; /// petition -> signer -> account
    Nullable!PetitionRecord loadPetition(uint petition)
    {
        if (auto p = petition in petitionRows)
        {
            PetitionRecord copy = *p;
            copy.signers = p.signers.dup;
            return nullable(copy);
        }
        return Nullable!PetitionRecord.init;
    }
    void createPetition(uint owner, uint petition, string name, uint type)
    {
        foreach (id, p; petitionRows.dup)
            if (p.owner == owner && p.type == type)
                deletePetition(id);
        petitionRows[petition] = PetitionRecord(petition, owner, name, null, type);
    }
    void renamePetition(uint petition, string name)
    {
        if (auto p = petition in petitionRows)
            p.name = name;
    }
    void signPetition(uint owner, uint petition, uint player, uint account)
    {
        if (auto p = petition in petitionRows)
        {
            p.signers ~= player;
            petitionAccounts.require(petition, null)[player] = account;
        }
    }
    bool accountSignedPetition(uint account, uint petition)
    {
        foreach (_, a; petitionAccounts.get(petition, null))
            if (a == account)
                return true;
        return false;
    }
    void deletePetition(uint petition)
    {
        petitionRows.remove(petition);
        petitionAccounts.remove(petition);
    }
    void deletePetitionsOf(uint player, uint type)
    {
        foreach (id, p; petitionRows.dup)
            if (p.owner == player && p.type == type)
                deletePetition(id);
        foreach (ref p; petitionRows)
            if (p.type == type)
                p.signers = p.signers.filter!(s => s != player).array;
    }
    ArenaTeamRecord[uint] arenaTeamRows; /// by id
    private uint lastArenaTeamId;
    ArenaTeamRecord[] loadArenaTeams()
    {
        ArenaTeamRecord[] records;
        foreach (id, ref _; arenaTeamRows)
            records ~= loadArenaTeam(id).get;
        return records;
    }
    Nullable!ArenaTeamRecord loadArenaTeam(uint id)
    {
        if (auto t = id in arenaTeamRows)
        {
            ArenaTeamRecord copy = *t;
            copy.members = t.members.dup;
            foreach (ref m; copy.members)
                if (auto c = m.guid in loadable)
                {
                    m.name = c.name;
                    m.classId = c.classId;
                }
            return nullable(copy);
        }
        return Nullable!ArenaTeamRecord.init;
    }
    uint nextArenaTeamId()
    {
        foreach (k, _; arenaTeamRows)
            if (k > lastArenaTeamId)
                lastArenaTeamId = k;
        return ++lastArenaTeamId;
    }
    void saveArenaTeam(const ref ArenaTeamRecord team)
    {
        auto t = &arenaTeamRows.require(team.id, ArenaTeamRecord.init);
        auto members = t.members;
        *t = cast(ArenaTeamRecord) team;
        t.members = members;
    }
    void saveArenaTeamMember(uint team, const ref ArenaTeamMemberRecord member)
    {
        if (auto t = team in arenaTeamRows)
        {
            foreach (ref m; t.members)
                if (m.guid == member.guid)
                {
                    m = member;
                    return;
                }
            t.members ~= member;
        }
    }
    void deleteArenaTeamMember(uint team, uint member)
    {
        if (auto t = team in arenaTeamRows)
            t.members = t.members.filter!(m => m.guid != member).array;
    }
    void deleteArenaTeam(uint team) { arenaTeamRows.remove(team); }
    ArenaResultRecord[] arenaResultRows;
    bool[ulong[3]] arenaResultsApplied;
    bool publishArenaResult(const ref ArenaResultRecord result)
    {
        foreach (ref r; arenaResultRows)
            if (r.realm == result.realm && r.match == result.match && r.team == result.team)
                return false;
        auto copy = cast(ArenaResultRecord) result;
        copy.players = result.players.dup;
        arenaResultRows ~= copy;
        return true;
    }
    ArenaResultRecord[] pendingArenaResults()
    {
        ArenaResultRecord[] pending;
        foreach (ref r; arenaResultRows)
            if ([ulong(r.realm), r.match, r.team] !in arenaResultsApplied)
                pending ~= r;
        return pending;
    }
    void markArenaResultApplied(uint realm, uint match, uint team)
    {
        arenaResultsApplied[[ulong(realm), match, team]] = true;
    }
    ArenaForfeitRecord[] arenaForfeitRows;
    bool[ulong[3]] arenaForfeitsApplied;
    bool publishArenaForfeit(const ref ArenaForfeitRecord forfeit)
    {
        foreach (ref f; arenaForfeitRows)
            if (f.realm == forfeit.realm && f.match == forfeit.match && f.player == forfeit.player)
                return false;
        arenaForfeitRows ~= forfeit;
        return true;
    }
    ArenaForfeitRecord[] pendingArenaForfeits()
    {
        ArenaForfeitRecord[] pending;
        foreach (ref f; arenaForfeitRows)
            if ([ulong(f.realm), f.match, f.player] !in arenaForfeitsApplied)
                pending ~= f;
        return pending;
    }
    void markArenaForfeitApplied(uint realm, uint match, uint player)
    {
        arenaForfeitsApplied[[ulong(realm), match, player]] = true;
    }
    ubyte[uint][uint] socialRows; /// by player, then the other character
    string[uint][uint] socialNotes; /// ditto
    SocialRow[] loadSocial(uint player)
    {
        SocialRow[] rows;
        foreach (other, flags; socialRows.get(player, null))
            rows ~= SocialRow(other, flags, socialNotes.get(player, null).get(other, ""));
        return rows;
    }
    void saveSocial(uint player, uint other, ubyte flags)
    {
        if (flags)
            socialRows.require(player, null)[other] = flags;
        else
        {
            if (auto rows = player in socialRows)
                (*rows).remove(other);
            if (auto notes = player in socialNotes)
                (*notes).remove(other);
        }
    }
    void saveSocialNote(uint player, uint other, string note)
    {
        if (other in socialRows.get(player, null))
            socialNotes.require(player, null)[other] = note;
    }
    bool isIgnoring(uint player, uint other)
    {
        return (socialRows.get(player, null).get(other, 0) & 2) != 0;
    }
    void saveTalentReset(uint player, uint cost, long time) { talentResets[player] = [cost, time]; }
    void saveAppearance(uint player, uint playerBytes, uint playerBytes2) { appearances[player] = [playerBytes, playerBytes2]; }
    void loadTalentReset(uint player, out uint cost, out long time)
    {
        if (auto r = player in talentResets)
        {
            cost = cast(uint)(*r)[0];
            time = (*r)[1];
        }
    }
    void saveCooldowns(uint player, const(CooldownRecord)[] cooldowns) { cooldownRows[player] = cooldowns.dup; }
    CooldownRecord[] loadCooldowns(uint player) { return cooldownRows.get(player, null).dup; }
    PetRecord[uint] petRows;    /// by pet number
    uint[uint] stableSlotRows;  /// by player
    PetRecord[] loadPets(uint owner)
    {
        import std.algorithm.sorting : sort;

        PetRecord[] found;
        foreach (ref p; petRows)
            if (p.owner == owner)
            {
                found ~= p;
                found[$ - 1].spells = p.spells.dup;
            }
        found.sort!((a, b) => a.id < b.id);
        return found;
    }
    void savePet(const ref PetRecord pet)
    {
        auto copy = cast(PetRecord) pet;
        copy.spells = pet.spells.dup;
        petRows[pet.id] = copy;
    }
    void setPetSlot(uint owner, uint pet, uint slot)
    {
        if (auto p = pet in petRows)
            if (p.owner == owner)
                p.slot = slot;
    }
    void deletePet(uint owner, uint pet)
    {
        if (auto p = pet in petRows)
            if (p.owner == owner)
                petRows.remove(pet);
    }
    uint loadStableSlots(uint player) { return stableSlotRows.get(player, 0); }
    void saveStableSlots(uint player, uint slots) { stableSlotRows[player] = slots; }
    AuraRecord[] loadAuras(uint player) { return auraRows.get(player, null).dup; }
    void saveReputation(uint player, const(ReputationRecord)[] rows)
    {
        foreach (ref r; rows)
            reputationRows.require(player, null)[r.faction] = r;
    }
    ReputationRecord[] loadReputation(uint player) { return reputationRows.get(player, null).values; }
    HonorRecord loadHonor(uint player) { return honorRows.get(player, HonorRecord.init); }
    BattlegroundData loadBattlegroundData(uint player) { return battlegroundRows.get(player, BattlegroundData.init); }
    void saveBattlegroundData(uint player, const BattlegroundData data)
    {
        if (data == BattlegroundData.init)
            battlegroundRows.remove(player);
        else
            battlegroundRows[player] = data;
    }
    void saveHonor(uint player, const HonorColumns columns, const(HonorPointRecord)[] added)
    {
        auto record = &honorRows.require(player, HonorRecord.init);
        record.columns = columns;
        record.points ~= added;
    }
    uint nextHonorMaintenance() { return nextMaintenance; }
    void setNextHonorMaintenance(uint day) { nextMaintenance = day; }
    uint oldestHonorDay()
    {
        import dmangos.world.combat.honor : dateOfHonorDay;

        uint oldest;
        foreach (ref r; honorRows)
            foreach (ref p; r.points)
                if (p.type == 1 && (oldest == 0 || dateOfHonorDay(p.date) < dateOfHonorDay(oldest)))
                    oldest = p.date;
        return oldest;
    }
    HonorWeekEntry[] honorWeek(uint from, uint until)
    {
        import dmangos.world.combat.honor : dateOfHonorDay;

        HonorWeekEntry[] found;
        foreach (guid, ref r; honorRows)
        {
            HonorWeekEntry e;
            e.guid = guid;
            e.storedRating = r.columns.storedRating;
            foreach (ref c; characterLists)
                foreach (ref ch; c)
                    if (ch.guid == guid)
                        e.race = ch.race;
            bool any;
            foreach (ref p; r.points)
                if (p.type == 1 && dateOfHonorDay(p.date) >= dateOfHonorDay(from) && dateOfHonorDay(p.date) < dateOfHonorDay(until))
                {
                    any = true;
                    e.honor += p.honor;
                    e.kills += p.victimType == 3 || p.victimType == 4;
                }
            if (any)
                found ~= e;
        }
        return found;
    }
    void setHonorRating(uint player, float rating, uint standing, bool setStanding)
    {
        auto r = &honorRows.require(player, HonorRecord.init);
        r.columns.storedRating = rating;
        if (setStanding)
            r.columns.standing = standing;
    }
    void clearHonorStandings()
    {
        foreach (ref r; honorRows)
            r.columns.standing = 0;
    }
    void foldHonorPoints(uint day)
    {
        import dmangos.world.combat.honor : dateOfHonorDay;

        foreach (ref r; honorRows)
        {
            typeof(r.points) kept;
            foreach (ref p; r.points)
            {
                if (dateOfHonorDay(p.date) >= dateOfHonorDay(day))
                {
                    kept ~= p;
                    continue;
                }
                if (p.victimType == 3 || p.victimType == 4)
                {
                    if (p.type == 1)
                        ++r.columns.storedHonorableKills;
                    else
                        ++r.columns.storedDishonorableKills;
                }
            }
            r.points = kept;
        }
    }
    void saveQuestStatus(uint player, const(QuestStatus)[] quests)
    {
        foreach (ref q; quests)
            questRows.require(player, null)[q.quest] = q;
    }
    void sendMail(const ref MailRecord mail) { mails[mail.id] = mail.dup; }
    MailRecord[] loadMail(uint receiver)
    {
        import std.algorithm.sorting : sort;

        MailRecord[] found;
        foreach (ref m; mails)
            if (m.receiver == receiver)
                found ~= m.dup;
        found.sort!((a, b) => a.id < b.id);
        return found;
    }
    Nullable!MailRecord mailById(uint id)
    {
        if (auto m = id in mails)
            return Nullable!MailRecord(m.dup);
        return Nullable!MailRecord.init;
    }
    void updateMail(const ref MailRecord mail) { mails[mail.id] = mail.dup; }
    void deleteMail(uint id) { mails.remove(id); }
    MailRecord[] expiredMail(long now)
    {
        import std.algorithm.sorting : sort;

        MailRecord[] found;
        foreach (ref m; mails)
            if (m.expireTime < now)
                found ~= m.dup;
        found.sort!((a, b) => a.expireTime < b.expireTime);
        return found;
    }
    void deleteLooseItem(uint guid) { looseItems.remove(guid); itemRows.remove(guid); }
    void saveItemText(uint id, string text) { itemTexts[id] = text; }
    string itemText(uint id) { return itemTexts.get(id, null); }
    void saveLooseItem(const ref ItemRecord item, uint owner) { looseItems[item.guid] = item; itemRows[item.guid] = item; }
    Nullable!ItemRecord looseItem(uint guid)
    {
        if (auto item = guid in looseItems)
            return Nullable!ItemRecord(*item);
        return Nullable!ItemRecord.init;
    }
    uint[2] characterRaceAccount(uint guid)
    {
        if (auto c = guid in loadable)
            return [c.race, c.account];
        return [0, 0];
    }
    void deleteCorpse(uint player) { corpses.remove(player); }
    Nullable!CorpseRecord loadCorpse(uint player)
    {
        if (auto c = player in corpses)
            return Nullable!CorpseRecord(*c);
        return Nullable!CorpseRecord.init;
    }
    void saveCreatureRespawn(uint spawnGuid, long respawnTime)
    {
        if (respawnTime)
        {
            creatureRespawns[spawnGuid] = respawnTime;
            pockets.remove([0, spawnGuid]);
        }
        else
            creatureRespawns.remove(spawnGuid);
    }
    long[uint] loadCreatureRespawns() { return creatureRespawns.dup; }

    private CreaturePoolState[uint][uint] creaturePoolStates;
    private GameObjectPoolState[uint][uint] gameObjectPoolStates;

    CreaturePoolState[uint] loadCreaturePoolStates(uint realm) { return creaturePoolStates.get(realm, null).dup; }

    bool updateCreaturePoolState(uint realm, uint pool, ulong revision, uint spawn, long due,
        const InstanceCorpseRecord corpse = InstanceCorpseRecord.init)
    {
        auto states = realm in creaturePoolStates;
        const previous = states is null ? null : pool in *states;
        if ((previous is null ? 0 : previous.revision) != revision)
            return false;
        creaturePoolStates[realm][pool] = CreaturePoolState(spawn, due, revision + 1);
        if (due)
            pockets.remove([0, spawn]);
        if (corpse.spawn)
            saveInstanceCorpse(corpse, 0);
        return true;
    }

    GameObjectPoolState[uint] loadGameObjectPoolStates(uint realm)
    {
        GameObjectPoolState[uint] copies;
        foreach (pool, state; gameObjectPoolStates.get(realm, null))
            copies[pool] = GameObjectPoolState(state.revision, state.placements.dup);
        return copies;
    }

    bool updateGameObjectPoolState(uint realm, uint pool, const ref GameObjectPoolState state, uint exhaustedChest = 0)
    {
        if (gameObjectPoolStates.get(realm, null).get(pool, GameObjectPoolState.init).revision != state.revision)
            return false;
        gameObjectPoolStates[realm][pool] = GameObjectPoolState(state.revision + 1, state.placements.dup);
        if (exhaustedChest)
        {
            import std.algorithm.mutation : remove;

            instanceRows.chests = instanceRows.chests.remove!(row => row.instance == 0 && row.spawn == exhaustedChest);
        }
        return true;
    }
    InstanceRecords instanceRows;    /// what the instance methods keep
    InstanceRecords loadInstances() { return instanceRows; }
    void saveInstance(uint id, uint map, long resetTime, ubyte difficulty)
    {
        instanceRows.instances ~= InstanceRecord(id, map, resetTime, null, difficulty);
    }
    ubyte[uint] dungeonDifficulties; /// what the dungeon difficulty methods keep
    ubyte loadDungeonDifficulty(uint player) { return dungeonDifficulties.get(player, 0); }
    void saveDungeonDifficulty(uint player, ubyte difficulty) { dungeonDifficulties[player] = difficulty; }
    ubyte[uint] raidDifficulties; /// `characters.raid_difficulty`
    ubyte loadRaidDifficulty(uint player) { return raidDifficulties.get(player, 0); }
    void saveRaidDifficulty(uint player, ubyte difficulty) { raidDifficulties[player] = difficulty; }
    void saveInstanceData(uint id, string data)
    {
        foreach (ref r; instanceRows.instances)
            if (r.id == id)
                r.data = data;
    }

    void saveInstanceChest(const InstanceChestRecord chest)
    {
        foreach (ref row; instanceRows.chests)
            if (row.instance == chest.instance && row.spawn == chest.spawn)
            {
                row = chest;
                return;
            }
        instanceRows.chests ~= chest;
    }

    InstanceChestRecord[] loadOutdoorChests()
    {
        return instanceRows.chests.filter!(row => !row.instance).array;
    }

    InstanceChestRecord loadOutdoorChest(uint spawn)
    {
        foreach (ref row; instanceRows.chests)
            if (!row.instance && row.spawn == spawn)
                return row;
        return InstanceChestRecord.init;
    }

    void finishOutdoorChest(uint spawn, long respawnAt)
    {
        saveGameObjectRespawn(spawn, respawnAt);
        deleteOutdoorChest(spawn);
    }

    void finishScriptedOutdoorChest(uint realm, ulong actor, uint spawn)
    {
        deleteOutdoorChest(spawn);
        deleteQuestActor(realm, actor);
    }

    private void deleteOutdoorChest(uint spawn)
    {
        import std.algorithm.mutation : remove;

        instanceRows.chests = instanceRows.chests.remove!(row => row.instance == 0 && row.spawn == spawn);
    }

    void saveInstanceCorpse(const InstanceCorpseRecord corpse, long respawnAt)
    {
        if (respawnAt)
        {
            if (corpse.instance)
                saveInstanceRespawn(gameObject: false, corpse.spawn, corpse.instance, respawnAt);
            else
                saveCreatureRespawn(corpse.spawn, respawnAt);
        }
        foreach (ref row; instanceRows.corpses)
            if (row.instance == corpse.instance && row.spawn == corpse.spawn)
            {
                row = corpse;
                return;
            }
        instanceRows.corpses ~= corpse;
    }

    void deleteInstanceCorpse(uint instance, uint spawn)
    {
        import std.algorithm.mutation : remove;

        instanceRows.corpses = instanceRows.corpses.remove!(r => r.instance == instance && r.spawn == spawn);
    }

    void purgeExpiredOutdoorCorpses(long before)
    {
        import std.algorithm.mutation : remove;

        instanceRows.corpses = instanceRows.corpses.remove!(r => !r.instance && r.expiresAt < before);
    }

    InstanceCorpseRecord[] loadOutdoorCorpses()
    {
        return instanceRows.corpses.filter!(row => !row.instance).array;
    }

    private PickpocketRecord[uint[2]] pockets;
    private QuestActorCheckpoint[ulong][uint] questActors;
    private OutdoorScriptCheckpoint[ulong][ushort][uint] outdoorScripts;
    private string[uint] playerSummons;
    private PartySummonCheckpoint[uint] partySummonOffers;

    PartySummonCheckpoint loadPartySummonOffer(uint player)
    {
        return partySummonOffers.get(player, PartySummonCheckpoint.init);
    }

    bool publishPartySummonOffer(uint player, ulong sequence, string state)
    {
        if (loadPartySummonOffer(player).sequence >= sequence)
            return false;
        partySummonOffers[player] = PartySummonCheckpoint(sequence, state);
        return true;
    }

    bool consumePartySummonOffer(uint player, ulong sequence)
    {
        auto offer = player in partySummonOffers;
        if (offer is null || offer.sequence != sequence || !offer.state.length)
            return false;
        offer.state = null;
        return true;
    }

    void deletePartySummonOffer(uint player) { partySummonOffers.remove(player); }

    string loadPlayerSummons(uint player) { return playerSummons.get(player, null); }

    uint[6][uint] glyphs; /// `dmangos_character_glyph`, by player

    uint[6] loadGlyphs(uint player) { return glyphs.get(player, (uint[6]).init); }

    bool[uint][uint] transmogAppearances; /// `dmangos_appearance`, by owner
    uint[uint][uint] itemLooks;   /// `dmangos_item_look`, by player, then item
    uint[] loadTransmogLooks(uint owner) { return transmogAppearances.get(owner, null).keys; }
    void saveTransmogLook(uint, uint owner, uint entry) { transmogAppearances[owner][entry] = true; }
    bool[uint][uint][2] legacyRows; /// `dmangos_legacy`: by not Hardcore and Hardcore, then account
    uint[] loadLegacy(uint account, bool hardcoreOnly)
    {
        auto ids = legacyRows[1].get(account, null).keys;
        return hardcoreOnly ? ids : ids ~ legacyRows[0].get(account, null).keys;
    }
    void saveLegacy(uint, uint account, uint id, bool hardcore) { legacyRows[hardcore][account][id] = true; }
    uint[2][] loadItemLooks(uint player)
    {
        uint[2][] rows;
        foreach (item, entry; itemLooks.get(player, null))
            rows ~= [item, entry];
        return rows;
    }
    void saveItemLook(uint player, uint item, uint entry)
    {
        if (entry)
            itemLooks[player][item] = entry;
        else if (auto looks = player in itemLooks)
            (*looks).remove(item);
    }

    string[uint] talentGroups; /// `dmangos_talent_group`, by player

    string loadTalentGroups(uint player) { return talentGroups.get(player, null); }

    ItemRefundRecord[uint] itemRefunds; /// `dmangos_item_refund`, by item

    ItemRefundRecord loadItemRefund(uint item) { return itemRefunds.get(item, ItemRefundRecord.init); }

    void saveItemRefund(uint player, uint item, uint money, uint extendedCost, uint played)
    {
        itemRefunds[item] = ItemRefundRecord(player, money, extendedCost, played);
    }

    void deleteItemRefund(uint player, uint item) { itemRefunds.remove(item); }

    AchievementRecords[uint] achievements; /// `dmangos_achievement` and its progress, by player

    AchievementRecords loadAchievements(uint player)
    {
        auto records = achievements.get(player, AchievementRecords.init);
        return AchievementRecords(records.earned.dup, records.counters.dup, records.moved.dup);
    }

    void saveAchievement(uint player, uint achievement, uint date)
    {
        achievements.require(player).earned[achievement] = date;
    }

    void saveCriterion(uint player, uint criteria, ulong counter, uint date)
    {
        auto records = &achievements.require(player);
        records.counters[criteria] = counter;
        records.moved[criteria] = date;
    }

    void saveTalentGroups(uint player, string state)
    {
        if (state.length)
            talentGroups[player] = state;
        else
            talentGroups.remove(player);
    }

    void saveGlyph(uint player, uint slot, uint glyph)
    {
        if (player !in glyphs)
            glyphs[player] = (uint[6]).init;
        glyphs[player][slot] = glyph;
    }

    EquipmentSetRecord[uint][uint] equipmentSets; /// `dmangos_equipment_set`, by player and index

    EquipmentSetRecord[] loadEquipmentSets(uint player)
    {
        import std.algorithm : sort;

        EquipmentSetRecord[] sets;
        if (auto mine = player in equipmentSets)
            sets = mine.values;
        sets.sort!((a, b) => a.index < b.index);
        return sets;
    }

    void saveEquipmentSet(uint player, const ref EquipmentSetRecord set) { equipmentSets[player][set.index] = set; }

    void deleteEquipmentSet(uint player, uint index)
    {
        if (auto mine = player in equipmentSets)
            (*mine).remove(index);
    }

    string[uint] gmSessions; /// `dmangos_gm_session`
    string loadGmSession(uint player) { return gmSessions.get(player, null); }

    void saveGmSession(uint player, string state)
    {
        if (state.length)
            gmSessions[player] = state;
        else
            gmSessions.remove(player);
    }

    void savePlayerSummons(uint player, string state)
    {
        if (state.length)
            playerSummons[player] = state;
        else
            playerSummons.remove(player);
    }

    void savePlayerRecovery(const ref CharacterProgress progress, string state)
    {
        saveProgress(progress);
        savePlayerSummons(progress.guid, state);
    }

    OutdoorScriptCheckpoint[] loadOutdoorScripts(uint realm)
    {
        OutdoorScriptCheckpoint[] scripts;
        foreach (origin; outdoorScripts.get(realm, null))
            foreach (script; origin.byValue)
            {
                script.waitingForSummons = outdoorSummonsPending(realm, script.origin, script.sequence);
                scripts ~= script;
            }
        return scripts;
    }

    bool beginOutdoorScript(uint realm, const ref OutdoorScriptCheckpoint script)
    {
        auto scripts = &outdoorScripts.require(realm, null).require(script.origin, null);
        if (script.sequence in *scripts)
            return false;
        (*scripts)[script.sequence] = script;
        return true;
    }

    bool advanceOutdoorScript(uint realm, ushort origin, ulong sequence, uint cursor, bool finished,
        const(OutdoorQuestUpdate)[] updates = null, const(QuestActorCheckpoint)[] summons = null,
        const(OutdoorScriptCheckpoint)[] relays = null, const(OutdoorSummonRequest)[] forwards = null,
        const(OutdoorWorldState)[] worldStates = null, const(ScriptQuestCredit)[] credits = null)
    {
        auto scripts = origin in outdoorScripts.get(realm, null);
        if (scripts is null)
            return false;
        auto script = sequence in *scripts;
        if (script is null || script.cursor != cursor)
            return false;
        checkSummonRelays(realm, relays);
        if (finished)
            (*scripts).remove(sequence);
        else
            ++script.cursor;
        foreach (ref update; updates)
            saveQuestStatus(update.player, update.quests);
        foreach (ref summon; summons)
            saveQuestActor(realm, summon);
        foreach (ref relay; relays)
            beginOutdoorScript(realm, relay);
        foreach (ref request; forwards)
            outdoorSummons[realm] ~= request;
        foreach (ref state; worldStates)
            saveOutdoorWorldState(realm, state);
        foreach (ref credit; credits)
            enqueueScriptQuestCredit(realm, credit);
        return true;
    }

    private struct StoredScriptCredit
    {
        ScriptQuestCredit credit;
        bool applied;
    }
    private StoredScriptCredit[ulong[3]] scriptCredits;

    bool enqueueScriptQuestCredit(uint realm, const ref ScriptQuestCredit credit)
    {
        const ulong[3] key = [realm, credit.origin, credit.sequence];
        scriptCredits.require(key, StoredScriptCredit(credit));
        return true;
    }

    ScriptQuestCredit[] pendingScriptQuestCredits(uint realm)
    {
        import std.algorithm.sorting : sort;
        ScriptQuestCredit[] pending;
        foreach (key, ref row; scriptCredits)
            if (key[0] == realm && !row.applied)
                pending ~= row.credit;
        pending.sort!((a,b) => a.sequence < b.sequence);
        return pending;
    }

    bool consumeScriptQuestCredit(uint realm, const ref ScriptQuestCredit credit, const(QuestStatus)[] quests)
    {
        const ulong[3] key = [realm, credit.origin, credit.sequence];
        auto row = key in scriptCredits;
        if (row is null || row.applied || row.credit.player != credit.player || row.credit.kind != credit.kind
                || row.credit.quest != credit.quest || row.credit.rewarder != credit.rewarder)
            return false;
        saveQuestStatus(cast(uint) credit.player, quests);
        row.applied = true;
        return true;
    }

    private ulong[ushort][uint] gameplayReserved;
    ulong reserveGameplaySequences(uint realm, ushort node, ulong floor, uint count)
    {
        import std.algorithm.comparison : max;
        auto first = max(gameplayReserved.get(realm, null).get(node, 0), floor) + 1;
        gameplayReserved[realm][node] = first + count - 1;
        return first;
    }

    private OutdoorWorldState[ulong][uint] outdoorWorldStates;

    OutdoorWorldState[] loadOutdoorWorldStates(uint realm)
    {
        return outdoorWorldStates.get(realm, null).values;
    }

    void saveOutdoorWorldState(uint realm, const ref OutdoorWorldState state)
    {
        outdoorWorldStates[realm][(ulong(state.map) << 32) | state.id] = state;
    }

    private OutdoorSummonRequest[][uint] outdoorSummons;

    private void checkSummonRelays(uint realm, const(OutdoorScriptCheckpoint)[] relays)
    {
        foreach (ref relay; relays)
            if (relay.sequence in outdoorScripts.get(realm, null).get(relay.origin, null))
                throw new imported!"dmangos.mysql".DatabaseException("summon relay checkpoint already exists");
    }

    OutdoorSummonRequest[] loadOutdoorSummons(uint realm)
    {
        auto requests = outdoorSummons.get(realm, null).dup;
        foreach (ref request; requests)
            request.checkpoint = questActors.get(realm, null).get(request.actor, QuestActorCheckpoint.init);
        return requests;
    }

    bool enqueueOutdoorSummon(uint realm, const ref OutdoorSummonRequest request)
    {
        import std.algorithm.searching : any;

        if (!outdoorSummons.get(realm, null).any!(r => r.sameRequest(request)))
            outdoorSummons[realm] ~= request;
        return true;
    }

    bool outdoorSummonsPending(uint realm, ushort origin, ulong sequence)
    {
        import std.algorithm.searching : any;

        return outdoorSummons.get(realm, null).any!(r => r.origin == origin && r.sequence == sequence);
    }

    bool commitOutdoorSummon(uint realm, const ref OutdoorSummonRequest request,
        const ref QuestActorCheckpoint actor, const(OutdoorScriptCheckpoint)[] relays, uint chest = 0)
    {
        foreach (ref pending; outdoorSummons.get(realm, null))
            if (pending.sameRequest(request) && !pending.actor)
            {
                checkSummonRelays(realm, relays);
                pending.actor = actor.actor;
                if (chest)
                    deleteOutdoorChest(chest);
                saveQuestActor(realm, actor);
                foreach (ref relay; relays)
                    beginOutdoorScript(realm, relay);
                return true;
            }
        return false;
    }

    bool commitOutdoorDespawn(uint realm, const ref OutdoorSummonRequest request, ulong actor, uint chest = 0,
        long respawnAt = 0)
    {
        import dmangos.world.objects : counterOf;

        foreach (ref pending; outdoorSummons.get(realm, null))
            if (pending.sameRequest(request) && !pending.actor)
            {
                pending.actor = actor;
                if (chest)
                    deleteOutdoorChest(chest);
                deleteQuestActor(realm, actor);
                if (respawnAt)
                    saveGameObjectRespawn(counterOf(actor), respawnAt);
                return true;
            }
        return false;
    }

    bool retireOutdoorSummon(uint realm, const ref OutdoorSummonRequest request)
    {
        import std.algorithm.mutation : remove;
        import std.algorithm.searching : countUntil;

        if (auto requests = realm in outdoorSummons)
        {
            const index = (*requests).countUntil!(r => r.sameRequest(request) && r.actor == request.actor);
            if (index >= 0)
            {
                *requests = (*requests).remove(cast(size_t) index);
                return true;
            }
        }
        return false;
    }

    QuestActorCheckpoint[] loadQuestActors(uint realm) { return questActors.get(realm, null).values; }
    void saveQuestActor(uint realm, const QuestActorCheckpoint actor) { questActors[realm][actor.actor] = actor; }
    void deleteQuestActor(uint realm, ulong actor)
    {
        if (auto actors = realm in questActors)
            (*actors).remove(actor);
    }

    private DungeonFightCheckpoint[uint][uint] dungeonFights;
    DungeonFightCheckpoint[] loadDungeonFights(uint instance) { return dungeonFights.get(instance, null).values; }
    void saveDungeonFight(uint instance, const DungeonFightCheckpoint fight) { dungeonFights[instance][fight.spawn] = fight; }
    void deleteDungeonFight(uint instance, uint spawn)
    {
        if (auto fights = instance in dungeonFights)
            (*fights).remove(spawn);
    }

    PickpocketRecord loadPickpocket(uint instance, uint spawn)
    {
        return pockets.get([instance, spawn], PickpocketRecord.init);
    }

    void savePickpocket(const PickpocketRecord pocket)
    {
        pockets[[pocket.instance, pocket.spawn]] = pocket;
    }

    uint instanceMapOf(uint id)
    {
        foreach (ref r; instanceRows.instances)
            if (r.id == id)
                return r.map;
        return uint.max;
    }

    uint[uint] instanceBindsOf(uint player)
    {
        uint[uint] binds;
        foreach (ref b; instanceRows.binds)
            if (!b.group && b.owner == player)
            {
                const m = instanceMapOf(b.instance);
                if (m != uint.max)
                    binds[m] = b.instance;
            }
        return binds;
    }
    void deleteInstance(uint id)
    {
        instanceRows.instances = instanceRows.instances.filter!(r => r.id != id).array;
        instanceRows.binds = instanceRows.binds.filter!(b => b.instance != id).array;
        instanceRows.respawns = instanceRows.respawns.filter!(r => r.instance != id).array;
        instanceRows.chests = instanceRows.chests.filter!(r => r.instance != id).array;
        instanceRows.corpses = instanceRows.corpses.filter!(r => r.instance != id).array;
        instanceRows.extensions = instanceRows.extensions.filter!(r => r.instance != id).array;
        dungeonFights.remove(id);
        foreach (key; pockets.keys)
            if (key[0] == id)
                pockets.remove(key);
    }
    private import dmangos.world.core.context : InstanceEntry;
    private InstanceEntry[][uint] instanceEntries;

    bool instanceLimitReached(uint account, uint instance, long now)
    {
        import dmangos.world.core.context : tooManyInstances, withinTheHour;

        return tooManyInstances(withinTheHour(instanceEntries.get(account, null), now), instance);
    }

    bool admitInstance(uint account, uint instance, long now)
    {
        import std.algorithm.searching : canFind;
        import dmangos.world.core.context : InstanceEntry, tooManyInstances, withinTheHour;

        assert(instance);
        auto recent = withinTheHour(instanceEntries.get(account, null), now);
        if (tooManyInstances(recent, instance))
            return false;
        if (!recent.canFind!(e => e.instance == instance))
            recent ~= InstanceEntry(instance, now);
        instanceEntries[account] = recent;
        return true;
    }
    void saveInstanceBind(bool group, uint owner, uint instance, bool permanent)
    {
        instanceRows.binds ~= InstanceBindRecord(group, owner, instance, permanent);
    }
    void saveInstanceRespawn(bool gameObject, uint spawnGuid, uint instance, long until)
    {
        instanceRows.respawns ~= InstanceRespawnRecord(gameObject, spawnGuid, instance, until);
        if (!gameObject)
            pockets.remove([instance, spawnGuid]);
    }
    void deleteInstanceRespawn(uint spawnGuid, uint instance)
    {
        import std.algorithm.mutation : remove;

        instanceRows.respawns = instanceRows.respawns.remove!(r => !r.gameObject && r.spawnGuid == spawnGuid
            && r.instance == instance);
    }
    CreatureSpawn[uint] creatureSpawnRows;     /// what `insertCreatureSpawn` wrote, by guid
    GameObjectSpawn[uint] gameObjectSpawnRows; /// ditto, game objects
    private uint lastCreatureSpawn, lastGameObjectSpawn;
    private ulong[uint] temporaryCounters;
    uint createCreatureSpawn(const ref CreatureSpawn spawn)
    {
        CreatureSpawn row = spawn;
        while (++lastCreatureSpawn in creatureSpawnRows) {}
        row.guid = lastCreatureSpawn;
        insertCreatureSpawn(row);
        return row.guid;
    }
    Nullable!ulong reserveTemporaryCounters(uint realm, uint count)
    {
        const first = temporaryCounters.get(realm, 0);
        temporaryCounters[realm] = first + count;
        return nullable!ulong(first);
    }
    Nullable!CreatureSpawn savedCreatureSpawn(uint guid)
    {
        if (auto row = guid in creatureSpawnRows)
            return nullable(*row);
        return Nullable!CreatureSpawn.init;
    }
    WaypointNode[][uint] waypointRows;

    bool saveSpawnWaypoints(uint spawn, MotionType mode, const(WaypointNode)[] nodes)
    {
        auto creature = spawn in creatureSpawnRows;
        if (creature is null)
            return false;
        creature.movementType = mode;
        waypointRows[spawn] = nodes.dup;
        return true;
    }

    CreatureLink[uint] gmSpawnLinks;

    bool saveGmSpawnLink(uint follower, const ref CreatureLink link)
    {
        if (!follower || follower == link.masterGuid || follower !in creatureSpawnRows
            || (link.masterGuid && (link.masterGuid !in creatureSpawnRows
                || creatureSpawnRows[link.masterGuid].map != creatureSpawnRows[follower].map)))
            return false;
        bool[uint] visited;
        for (uint next = link.masterGuid; next; next = gmSpawnLinks.get(next, CreatureLink.init).masterGuid)
        {
            if (next == follower || next in visited)
                return false;
            visited[next] = true;
        }
        gmSpawnLinks[follower] = link;
        return true;
    }

    bool addGmNpcSpell(uint list, uint spell, int target, uint repeatMs) { return false; }
    bool setGmTransportPeriod(uint entry, uint period) { return false; }

    CreatureSpawn[] savedCreatureSpawnsAfter(uint guid)
    {
        CreatureSpawn[] spawns;
        foreach (id, ref row; creatureSpawnRows)
            if (id > guid && row.entry)
                spawns ~= row;
        return spawns;
    }
    void insertCreatureSpawn(const ref CreatureSpawn s) { creatureSpawnRows[s.guid] = s; }
    void deleteCreatureSpawn(uint guid) { creatureSpawnRows.remove(guid); }
    bool eraseSavedSpawn(uint guid, bool gameObject)
    {
        if (gameObject)
            deleteGameObjectSpawn(guid);
        else
            deleteCreatureSpawn(guid);
        return true;
    }
    uint[3][] questRelationRows; /// (start, entry, quest) that `insertQuestRelation` wrote and are not deleted
    void insertQuestRelation(bool start, uint entry, uint quest)
    {
        questRelationRows ~= [start, entry, quest];
        markWorldCatalogReload(WorldCatalogKey(start ? WorldCatalog.questStarter : WorldCatalog.questFinisher, entry));
    }
    void deleteQuestRelation(bool start, uint entry, uint quest)
    {
        import std.algorithm.mutation : remove;

        questRelationRows = questRelationRows.remove!(r => r == [uint(start), entry, quest]);
        markWorldCatalogReload(WorldCatalogKey(start ? WorldCatalog.questStarter : WorldCatalog.questFinisher, entry));
    }
    float[uint] creatureScales; /// what `updateCreatureScale` wrote, by entry
    uint[5][uint] creatureLooks; /// what `updateCreatureLook` wrote, by entry
    Nullable!(uint[5]) loadCreatureLook(uint entry)
    {
        if (auto look = entry in creatureLooks)
            return nullable(*look);
        return Nullable!(uint[5]).init;
    }
    bool updateCreatureLook(uint entry, uint faction, uint model)
    {
        creatureLooks[entry] = [faction, model, 0, 0, 0];
        markWorldCatalogReload(WorldCatalogKey(WorldCatalog.creatureLook, entry));
        return true;
    }
    bool updateCreatureSpawn(const ref CreatureSpawn spawn)
    {
        if (auto row = spawn.guid in creatureSpawnRows)
        {
            *row = spawn;
            markWorldCatalogReload(WorldCatalogKey(WorldCatalog.creatureSpawn, spawn.guid));
            return true;
        }
        return false;
    }
    void updateCreatureScale(uint entry, float scale)
    {
        creatureScales[entry] = scale;
        markWorldCatalogReload(WorldCatalogKey(WorldCatalog.creatureScale, entry));
    }
    uint[2][] vendorRows; /// what `insertVendorItem` wrote (entry, item), less what `deleteVendorItem` removed
    uint[3][ulong] trainerLessonRows;

    bool insertTrainerLesson(uint entry, uint spell, uint cost, ubyte requiredLevel)
    {
        const key = (ulong(entry) << 32) | spell;
        if (key in trainerLessonRows)
            return false;
        trainerLessonRows[key] = [spell, cost, requiredLevel];
        markWorldCatalogReload(WorldCatalogKey(WorldCatalog.trainer, entry));
        return true;
    }

    imported!"dmangos.world.creatures.npcdata".TrainerSpell[] loadTrainerLessons(uint entry,
        const SpellData spells)
    {
        import dmangos.world.creatures.npcdata : TrainerSpell, trainerLesson;

        TrainerSpell[] result;
        foreach (key, lesson; trainerLessonRows)
            if (key >> 32 == entry)
                result ~= trainerLesson(spells, lesson[0], lesson[1], lesson[2]);
        return result;
    }

    imported!"dmangos.world.character.quests".QuestData questCatalog;
    imported!"dmangos.world.character.quests".QuestData loadQuestCatalog() { return questCatalog; }
    imported!"dmangos.world.character.quests".QuestData reloadQuestCatalog()
    {
        if (questCatalog !is null)
            markWorldCatalogReload(WorldCatalogKey(WorldCatalog.quests, 0));
        return questCatalog;
    }

    void insertVendorItem(uint entry, uint item)
    {
        vendorRows ~= [entry, item];
        markWorldCatalogReload(WorldCatalogKey(WorldCatalog.vendor, entry));
    }
    void deleteVendorItem(uint entry, uint item)
    {
        import std.algorithm.mutation : remove;

        vendorRows = vendorRows.remove!(r => r == [entry, item]);
        markWorldCatalogReload(WorldCatalogKey(WorldCatalog.vendor, entry));
    }
    uint createGameObjectSpawn(const ref GameObjectSpawn spawn)
    {
        GameObjectSpawn row = spawn;
        while (++lastGameObjectSpawn in gameObjectSpawnRows) {}
        row.guid = lastGameObjectSpawn;
        insertGameObjectSpawn(row);
        return row.guid;
    }
    bool updateGameObjectPlacement(const ref GameObjectSpawn spawn)
    {
        auto row = spawn.guid in gameObjectSpawnRows;
        if (row is null)
            return false;
        row.x = spawn.x;
        row.y = spawn.y;
        row.z = spawn.z;
        row.orientation = spawn.orientation;
        row.rotation = spawn.rotation;
        return true;
    }
    Nullable!GameObjectSpawn savedGameObjectSpawn(uint guid)
    {
        if (auto row = guid in gameObjectSpawnRows)
            return nullable(*row);
        return Nullable!GameObjectSpawn.init;
    }
    GameObjectSpawn[] savedGameObjectSpawnsAfter(uint guid)
    {
        GameObjectSpawn[] spawns;
        foreach (id, ref row; gameObjectSpawnRows)
            if (id > guid && row.entry)
                spawns ~= row;
        return spawns;
    }
    GameObjectSpawn[] savedGameObjectSpawnsOnMap(uint map)
    {
        GameObjectSpawn[] spawns;
        foreach (ref row; gameObjectSpawnRows)
            if (row.map == map)
                spawns ~= row;
        return spawns;
    }
    void insertGameObjectSpawn(const ref GameObjectSpawn s) { gameObjectSpawnRows[s.guid] = s; }
    void deleteGameObjectSpawn(uint guid) { gameObjectSpawnRows.remove(guid); }
    void deleteInstanceBind(uint guid, uint instance)
    {
        instanceRows.binds = instanceRows.binds.filter!(b => b.group || b.owner != guid || b.instance != instance).array;
    }
    void saveBindExtension(uint guid, uint instance, ubyte state)
    {
        instanceRows.extensions = instanceRows.extensions.filter!(r => r.guid != guid || r.instance != instance).array
            ~ (state ? [BindExtensionRecord(guid, instance, state)] : null);
    }
    void deleteGroupInstanceBinds(uint instance)
    {
        instanceRows.binds = instanceRows.binds.filter!(b => !b.group || b.instance != instance).array;
    }
    void insertAuction(const ref AuctionRecord auction) { auctions[auction.id] = auction; }

    bool postAuctionLot(const ref AuctionRecord auction, const ref ItemRecord item)
    {
        if (auto existing = auction.id in auctions)
            return existing.itemGuid == item.guid;
        saveLooseItem(item, auction.owner);
        insertAuction(auction);
        return true;
    }

    AuctionRecord[] loadAuctions(uint houseId)
    {
        import std.algorithm.sorting : sort;

        AuctionRecord[] found;
        foreach (ref a; auctions)
            if (houseId == 0 || a.houseId == houseId)
            {
                auto listing = a;
                if (auto item = a.itemGuid in itemRows)
                    listing.enchantments = item.enchantments;
                found ~= listing;
            }
        found.sort!((a, b) => a.id < b.id);
        return found;
    }
    Nullable!AuctionRecord auctionById(uint id)
    {
        if (auto a = id in auctions)
            return Nullable!AuctionRecord(*a);
        return Nullable!AuctionRecord.init;
    }
    AuctionRecord[] expiredAuctions(long now)
    {
        AuctionRecord[] found;
        foreach (ref a; auctions)
            if (a.expireTime <= now)
                found ~= a;
        return found;
    }
    uint maxAuctionId()
    {
        uint highest;
        foreach (id, _; auctions)
            if (id > highest)
                highest = id;
        return highest;
    }
    void saveGameObjectRespawn(uint spawnGuid, long respawnTime)
    {
        if (respawnTime)
            gameObjectRespawns[spawnGuid] = respawnTime;
        else
            gameObjectRespawns.remove(spawnGuid);
    }
    long[uint] loadGameObjectRespawns() { return gameObjectRespawns.dup; }

    Nullable!NameInfo nameInfo(uint guid)
    {
        if (auto c = guid in loadable)
            return nullable(NameInfo(c.name, c.race, c.gender, c.classId));
        return Nullable!NameInfo.init;
    }

    GuidCounters highestGuids()
    {
        uint highest;
        foreach (list; characterLists)
            foreach (record; list)
                if (record.guid > highest)
                    highest = record.guid;
        uint instance;
        foreach (r; instanceRows.instances)
            if (r.id > instance)
                instance = r.id;
        foreach (realm; battlegroundCheckpoints)
            foreach (map; realm)
                foreach (id, _; map)
                    if ((id & 0x7FFF_FFFF) > instance)
                        instance = id & 0x7FFF_FFFF;
        uint pet;
        foreach (id, _; petRows)
            if (id > pet)
                pet = id;
        return GuidCounters(highest + 1, 1, 1, 1, instance + 1, pet + 1);
    }

    /// The names claimed (`claimName`), lower case: the character each is for.
    uint[string] nameClaims;

    bool claimName(string name, uint guid)
    {
        import std.uni : toLower;

        if (const owner = name.toLower in nameClaims)
            return *owner == guid;
        if (const owner = characterGuid(name))
            if (owner != guid)
                return false;
        nameClaims[name.toLower] = guid;
        return true;
    }

    bool nameTaken(string name) { return characterGuid(name) != 0; }

    uint accountCharacterTotal(uint accountId)
    {
        return realmCounts.get(accountId, 0) + otherRealmCounts.get(accountId, 0);
    }

    uint realmCharacterCount(uint accountId)
    {
        return cast(uint) characterLists.get(accountId, null).length;
    }

    ubyte[2][] characterClassLevels(uint accountId)
    {
        ubyte[2][] all;
        foreach (record; characterLists.get(accountId, null))
            all ~= [record.classId, record.level];
        return all;
    }

    uint[] accountSpells(uint accountId)
    {
        bool[uint] all;
        foreach (record; characterLists.get(accountId, null))
            foreach (spell, _; spellRows.get(record.guid, null))
                all[spell] = true;
        return all.keys;
    }

    uint[] accountRewardedQuests(uint accountId)
    {
        bool[uint] all;
        foreach (record; characterLists.get(accountId, null))
            foreach (quest, ref status; questRows.get(record.guid, null))
                if (status.rewarded)
                    all[quest] = true;
        return all.keys;
    }

    uint[] accountItems(uint accountId)
    {
        bool[uint] owners, all;
        foreach (record; characterLists.get(accountId, null))
            owners[record.guid] = true;
        foreach (guid, owner; itemOwners)
            if (owner in owners)
                if (const item = guid in itemRows)
                    all[item.entry] = true;
        return all.keys;
    }

    uint[ubyte] raceCounts(ubyte level)
    {
        uint[ubyte] counts;
        foreach (list; characterLists)
            foreach (record; list)
                if (record.level >= level)
                    counts[record.race]++;
        return counts;
    }

    ubyte[] characterRaces(uint accountId)
    {
        import std.algorithm.iteration : map;
        import std.array : array;

        return characterLists.get(accountId, null).map!(record => record.race).array;
    }

    bool hasTutorialData(uint accountId)
    {
        return (accountId in tutorialRows) !is null;
    }

    void saveNewCharacter(const ref NewCharacter character, bool insertTutorialData)
    {
        saved[character.guid] = cast(NewCharacter) character;
        with (character)
            characterLists[account] ~= CharacterRecord(guid: guid, name: name, race: race, classId: classId,
                gender: gender, playerBytes: playerBytes, playerBytes2: playerBytes2, level: cast(ubyte) level,
                map: map, x: x, y: y, z: z, atLogin: atLogin, equipmentCache: equipmentCacheText);
        if (insertTutorialData)
            tutorialRows[character.account] = true;
    }

    NameChangeResult createNamedCharacter(const ref NewCharacter character, bool insertTutorialData,
        scope bool delegate() canWrite)
    {
        if (!canWrite() || !characterOwner(character.guid).isNull)
            return NameChangeResult.unavailable;
        if (!claimName(character.name, character.guid))
            return NameChangeResult.taken;
        saveNewCharacter(character, insertTutorialData);
        return NameChangeResult.saved;
    }

    NameChangeResult renameNamedCharacter(uint guid, string oldName, string newName, scope bool delegate() canWrite)
    {
        auto owner = characterOwner(guid);
        if (!canWrite() || owner.isNull || owner.get.name != oldName)
            return NameChangeResult.unavailable;
        if (!claimName(newName, guid))
            return NameChangeResult.taken;
        renameCharacter(guid, newName);
        return NameChangeResult.saved;
    }

    void setRealmCharacterCount(uint accountId, uint realmId, uint count)
    {
        realmCounts[accountId] = count;
    }

    Nullable!CharacterOwner characterOwner(uint guid)
    {
        foreach (account, list; characterLists)
            foreach (record; list)
                if (record.guid == guid)
                    return nullable(CharacterOwner(account, record.name, record.level));
        if (auto c = guid in loadable)
            return nullable(CharacterOwner(c.account, c.name, cast(ubyte) c.level));
        return Nullable!CharacterOwner.init;
    }

    bool isGuildLeader(uint guid)
    {
        return (guid in guildLeaders) !is null;
    }

    void deleteCharacter(uint guid, uint accountId, DeleteOptions options, uint delegate() nextMailId)
    {
        foreach (n, owner; nameClaims.dup)
            if (owner == guid)
                nameClaims.remove(n);

        if (options.method != 1) // as the database does: an unpaid battleground reward goes with its character
        {
            foreach (key; scriptCredits.keys)
                if (scriptCredits[key].credit.player == guid)
                    scriptCredits.remove(key);
            foreach (key; battlegroundRewards.keys)
                if (key[2] == guid)
                    battlegroundRewards.remove(key);
            foreach (key; battlegroundEventRewards.keys)
                if (key[3] == guid)
                    battlegroundEventRewards.remove(key);
        }
        auto list = accountId in characterLists;
        if (list is null)
            return;
        *list = (*list).filter!(record => record.guid != guid).array;
        deleted ~= guid;
    }

    Nullable!WorldAccount findAccount(string username)
    {
        if (auto account = canonicalAccountName(username) in accounts)
            return nullable(*account);
        return Nullable!WorldAccount.init;
    }

    GmAccess[uint] gmAccessRows;

    GmAccess gmAccessFor(uint accountId) { return gmAccessRows.get(accountId, GmAccess.init); }
    bool changeGmRole(uint accountId, string role, bool grant)
    {
        import std.algorithm.mutation : remove;
        import std.algorithm.searching : canFind;

        if (!defaultRoleGrants(role).length)
            return false;
        auto access = gmAccessFor(accountId);
        if (grant && !access.roles.canFind(role))
            access.roles ~= role;
        else if (!grant)
        {
            if (!access.roles.canFind(role))
                return false;
            access.roles = access.roles.dup.remove!(name => name == role);
        }
        access.grants = null;
        foreach (name; access.roles)
            foreach (capability; defaultRoleGrants(name))
                if (!access.grants.canFind(capability))
                    access.grants ~= capability;
        gmAccessRows[accountId] = access;
        return true;
    }

    bool isBanned(uint accountId, string ip)
    {
        return (accountId in bannedAccounts) !is null || (ip in bannedAddresses) !is null;
    }

    void recordLogon(uint accountId, string ip)
    {
        import std.conv : to;

        logons ~= accountId.to!string ~ "@" ~ ip;
    }

    CharacterRecord[] characters(uint accountId)
    {
        return characterLists.get(accountId, null);
    }
}
