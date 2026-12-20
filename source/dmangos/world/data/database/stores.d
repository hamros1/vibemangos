/**
 * What `WorldDatabase` offers, split by what it keeps: an interface per aggregate (accounts, characters, items, mail,
 * guilds, instances, ...). `WorldDatabase` is all of them; code that needs one part can take that part alone.
 * The records they read and write are in `dmangos.world.data.database`; the write markers (`Queued`, `Immediate`,
 * `DatabaseRead`, `OwnedBy`, `Replaces`) say how `dmangos.world.core.writebehind` carries each out.
 */
module dmangos.world.data.database.stores;

import dmangos.world.data.database;
import dmangos.cluster.protocol : ScriptQuestCredit;
import dmangos.world.combat.honorweek : HonorWeekEntry;
import dmangos.cluster.services : ServiceKind;
import std.typecons : Nullable;

import dmangos.world.gm.access : GmAccess;
import dmangos.world.character.calendarstore : CalendarEventRecord, CalendarInviteRecord;
import dmangos.world.character.store : AchievementRecords, CharacterOwner, DeleteOptions, EquipmentSetRecord,
    GroupMemberRecord, GroupRecord, GuidCounters, ItemRefundRecord, NameInfo;
import dmangos.world.creatures.linking : CreatureLink;
import dmangos.world.spells : SpellData;
import dmangos.world.creatures.motion : MotionType, WaypointNode;
import dmangos.world.creatures.creature : CreatureSpawn;
import dmangos.world.objects.gameobject : GameObjectSpawn;
import dmangos.world.character.inventory : ItemChange, ItemRecord;
import dmangos.world.creatures.npcdata : TrainerSpell, VendorItem;
import dmangos.world.data.worldcatalog : WorldCatalogKey, WorldCatalogVersion;
import dmangos.world.character.quests : QuestData, QuestStatus;
import dmangos.world.character.reputation : ReputationRecord;
import dmangos.world.social.auctionhouse : AuctionRecord;
import dmangos.world.character.player : CharacterData, CharacterProgress, HomeBind, tutorialFields;
import dmangos.world.data.worlddata : AreaTriggerTeleport, GameTele;
import dmangos.world.character.playercreate : NewCharacter;


/// The login database's accounts as a world server sees them: logons, bans, GM roles, mutes, and what the client keeps
/// per account (tutorials, saved settings).
interface AccountStore
{
    /// The account named `username`, or null.
    @DatabaseRead Nullable!WorldAccount findAccount(string username);

    @DatabaseRead GmAccess gmAccessFor(uint accountId);

    @Immediate @DatabaseWrite bool changeGmRole(uint accountId, string role, bool grant);

    /// Whether the account or the address has a ban in force.
    @DatabaseRead bool isBanned(uint accountId, string ip);

    /// Logs the connection in `account_logons`, with the world server as its source.
    @Queued void recordLogon(uint accountId, string ip);

    /// Characters on every realm, from `realmcharacters`.
    @DatabaseRead uint accountCharacterTotal(uint accountId);

    /// Whether the account has its `character_tutorial` row.
    @DatabaseRead bool hasTutorialData(uint accountId);

    /// Sets `realmcharacters.numchars` for this realm.
    @Queued void setRealmCharacterCount(uint accountId, uint realmId, uint count);

    /// Saves the account's tutorial flags.
    @Queued void saveTutorials(uint accountId, const uint[tutorialFields] tutorials);

    /// `account.mutetime`: chat is off until `until` (Unix time); 0 lifts it.
    @Queued void setMuteTime(uint accountId, long until);

    /// The client's saved settings of `type` (macros, key bindings, ...): the account's (`account_data`) or,
    /// `perCharacter`, the character's (`character_account_data`); `owner` the account or character.
    @Queued void saveAccountData(bool perCharacter, uint owner, uint type, long time, const(ubyte)[] data);

    @DatabaseRead const(ubyte)[] accountData(bool perCharacter, uint owner, uint type); /// ditto

    /// When each type of the client's saved settings was saved (Unix time; 0: none), the account's or the
    /// character's (3.3.5a's `SMSG_ACCOUNT_DATA_TIMES`).
    @DatabaseRead uint[8] accountDataTimes(bool perCharacter, uint owner);
}

/// Characters as rows: the character list, creation, names, deletion, who plays one (online, the stream that writes
/// it), and what GM commands change of an offline one.
interface CharacterStore
{
    /// The account's characters on this realm, by guid.
    @DatabaseRead CharacterRecord[] characters(uint accountId);

    /// Next free character, item and mail ids.
    @DatabaseRead GuidCounters highestGuids();

    /// Whether a character already has this (normalized) name.
    @DatabaseRead bool nameTaken(string name);

    /// Commits the character, its name and its starting records together.
    @Immediate @DatabaseWrite NameChangeResult createNamedCharacter(const ref NewCharacter character,
        bool insertTutorialData, scope bool delegate() canWrite);

    /// Changes the character and its name claim together, freeing the previous name.
    @Immediate @DatabaseWrite NameChangeResult renameNamedCharacter(uint guid, string oldName, string newName,
        scope bool delegate() canWrite);

    /// Characters on this realm.
    @DatabaseRead uint realmCharacterCount(uint accountId);

    /// Races of the account's characters on this realm, in table order.
    @DatabaseRead ubyte[] characterRaces(uint accountId);

    /// The spells the account's characters on this realm know (3.4.3's account-wide mounts and companions).
    @DatabaseRead uint[] accountSpells(uint accountId);

    /// The quests the account's characters on this realm were rewarded for (the Classic realms' account-wide
    /// attunements).
    @DatabaseRead uint[] accountRewardedQuests(uint accountId);

    /// The items the account's characters on this realm hold, worn, carried or banked, by entry (ditto).
    @DatabaseRead uint[] accountItems(uint accountId);

    /// How many of this realm's characters of `level` and up are of each race (the faction balance restriction).
    @DatabaseRead uint[ubyte] raceCounts(ubyte level);

    /// The class and level of each of the account's characters on this realm (3.3.5a's Death Knight rules).
    @DatabaseRead ubyte[2][] characterClassLevels(uint accountId);

    /// Replays character creation from older write logs.
    @Queued void saveNewCharacter(const ref NewCharacter character, bool insertTutorialData);

    /// The account, name and level of a character, or null.
    @DatabaseRead Nullable!CharacterOwner characterOwner(uint guid);

    /// Deletes (or unlinks) a character and everything that belongs to it.
    @Immediate void deleteCharacter(uint guid, uint accountId, DeleteOptions options, uint delegate() nextMailId);

    /// Marks a character (and its account, on this realm) as online or offline.
    @Queued void setOnline(uint guid, uint accountId, bool online, uint realmId);

    /**
     * The character `guid` is played by the node writing as `stream` from now on (`OwnedBy`): queued, so it is
     * written before that node's saves of it and after the earlier owner's (which settled them before the handoff).
     */
    @Queued void claimCharacter(uint guid, uint stream);

    /// The stream whose queued claim has reached the database, or zero when there is no claim yet.
    @DatabaseRead uint characterWriteStream(uint guid);

    /// At start-up: marks every character and account of this realm as offline.
    @Queued void markAllOffline(uint realmId);

    /**
     * ditto, for a cluster's node, as others may have players on already: those this node, writing as `stream`, played
     * last (`claimCharacter`), or the server alone before the realm was a cluster (stream `realmId << 16`).
     */
    @Queued void markOfflineOf(uint stream, uint realmId);

    /// A character's race and account; [0, 0] if it does not exist.
    @DatabaseRead uint[2] characterRaceAccount(uint guid);

    /// Name, race, gender and class of a character, or null.
    @DatabaseRead Nullable!NameInfo nameInfo(uint guid);

    /// The guid of the character called `name`, or 0.
    @DatabaseRead uint characterGuid(string name);

    @DatabaseRead GmNameReview[] gmNamesToReview();

    @Immediate @DatabaseWrite bool gmMarkNameForChange(uint guid, string name);

    /// Replays a rename from older write logs.
    @Queued void renameCharacter(uint guid, string newName);

    /// Sets flags in an offline character's `at_login` (a rename asked for: `.character forcerename`).
    @Queued void addAtLoginFlags(uint guid, uint flags);

    /// Moves a character that is not online (`.summon` of an offline player).
    @Queued void moveOfflineCharacter(uint guid, uint map, float x, float y, float z, uint zone);

    /// The characters of races in `raceMask` (and, `quest` not 0, rewarded for it): a game event's letters' receivers.
    @DatabaseRead uint[] charactersFor(uint raceMask, uint quest);

    /// The level a character was last saved at; 0 if there is none.
    @DatabaseRead ubyte characterLevel(uint guid);
}

/// A character's own state as it plays: what logging in reads, and the saves of where it is, its spells, skills,
/// quests, auras, cooldowns, reputation and corpse.
interface ProgressStore
{
    /// Everything logging in reads about a character, or null if there is no such character.
    @DatabaseRead Nullable!CharacterData loadCharacter(uint guid);

    /// Stores the home a character without one gets.
    @Queued void insertHomeBind(uint guid, const HomeBind bind);

    /// The hearthstone's new place.
    @Queued void updateHomeBind(uint guid, const HomeBind bind);

    /// Saves where a character is and what changed while it played.
    @Queued @OwnedBy("progress.guid") @Replaces void saveProgress(const ref CharacterProgress progress);

    /// Sets (or, with action 0, clears) an action bar button.
    @Queued @OwnedBy("guid") void setActionButton(uint guid, ubyte button, uint action, ubyte type);

    /// A player's corpse (its row replaces any earlier one).
    @Queued void saveCorpse(const ref CorpseRecord corpse);

    /// The player's corpse is gone.
    @Queued void deleteCorpse(uint player);

    /// The player's corpse, if it has one.
    @DatabaseRead Nullable!CorpseRecord loadCorpse(uint player);

    /// The player's auras, replacing those saved before.
    @Queued @OwnedBy("player") @Replaces void saveAuras(uint player, const(AuraRecord)[] auras);

    /// Marks applied before this hunter's latest death belong to an earlier lifetime.
    @Queued @OwnedBy("player") void advanceHunterMarkLife(uint player);

    @DatabaseRead uint loadHunterMarkLife(uint player);

    /// `characters.resettalents_cost` and `resettalents_time`: what the last talent reset cost, and when.
    @Queued @OwnedBy("player") void saveTalentReset(uint player, uint cost, long time);

    /// 3.3.5a's barber: `characters.playerBytes` and `playerBytes2`, the appearance bought.
    @Queued @OwnedBy("player") void saveAppearance(uint player, uint playerBytes, uint playerBytes2);

    /// ditto
    @DatabaseRead void loadTalentReset(uint player, out uint cost, out long time);

    /// `character_spell_cooldown`: the player's cooldowns still running, all of them (the old rows go).
    @Queued @OwnedBy("player") @Replaces void saveCooldowns(uint player, const(CooldownRecord)[] cooldowns);

    /// ditto, as saved
    @DatabaseRead CooldownRecord[] loadCooldowns(uint player);

    @DatabaseRead string loadPlayerSummons(uint player);

    @Queued @Replaces void savePlayerSummons(uint player, string state);

    /// Update position and active effects atomically when they describe the same transition.
    @Queued @OwnedBy("progress.guid") void savePlayerRecovery(const ref CharacterProgress progress, string state);

    /// `dmangos_gm_session`: a gateway login's GM toggles, for its recovery after a crash (hex; empty: none).
    @DatabaseRead string loadGmSession(uint player);

    /// ditto; empty deletes the row
    @Queued @Replaces void saveGmSession(uint player, string state);

    /// The player's saved auras.
    @DatabaseRead AuraRecord[] loadAuras(uint player);

    /// The player's reputation: these factions' rows replaced.
    @Queued @OwnedBy("player") void saveReputation(uint player, const(ReputationRecord)[] rows);

    /// The player's `character_reputation` rows.
    @DatabaseRead ReputationRecord[] loadReputation(uint player);

    /// The quests that changed (a status of none, never rewarded, deletes the row).
    @Queued @OwnedBy("player") void saveQuestStatus(uint player, const(QuestStatus)[] quests);

    /// 2.4.3: the dungeon difficulty the player chose (`characters.dungeon_difficulty`: 0 normal, 1 heroic).
    @DatabaseRead ubyte loadDungeonDifficulty(uint player);

    /// ditto, chosen
    @Queued @OwnedBy("player") void saveDungeonDifficulty(uint player, ubyte difficulty);

    /// 3.3.5a: the raid difficulty the player chose (`characters.raid_difficulty`: 0 ten players, 1 twenty-five).
    @DatabaseRead ubyte loadRaidDifficulty(uint player);

    /// ditto, chosen
    @Queued @OwnedBy("player") void saveRaidDifficulty(uint player, ubyte difficulty);

    /// One spell learned, or changed (a higher rank made it inactive).
    @Queued @OwnedBy("guid") void saveSpell(uint guid, uint spell, bool active, bool disabled);

    /// A spell forgotten: its row is deleted.
    @Queued @OwnedBy("guid") void deleteSpell(uint guid, uint spell);

    /// One skill's value and maximum; a `max` of 0 removes it.
    @Queued @OwnedBy("guid") void saveSkill(uint guid, uint skill, uint value, uint max);
}

/// What a character collects beside its progress: achievements, glyphs, equipment sets, dual specialization, transmog
/// appearances and the Legacy System's.
interface CollectionStore
{
    /// `dmangos_equipment_set`: 3.3.5a's equipment sets of `player`, in index order.
    @DatabaseRead EquipmentSetRecord[] loadEquipmentSets(uint player);

    /// ditto: one saved, in place of the one at its index
    @Queued @OwnedBy("player") void saveEquipmentSet(uint player, const ref EquipmentSetRecord set);

    /// ditto: the one at `index` gone
    @Queued @OwnedBy("player") void deleteEquipmentSet(uint player, uint index);

    /// `dmangos_character_glyph`: 3.3.5a's glyphs of `player`, by slot.
    @DatabaseRead uint[6] loadGlyphs(uint player);

    /// ditto: the one in `slot` (0: none)
    @Queued @OwnedBy("player") void saveGlyph(uint player, uint slot, uint glyph);

    /// `dmangos_appearance`: the appearances (item entries) `owner` collected: an account, or on a Hardcore realm a
    /// character (`dmangos.world.character.transmog`).
    @DatabaseRead uint[] loadTransmogLooks(uint owner);

    /// ditto: one more, collected by `player`
    @Queued @OwnedBy("player") void saveTransmogLook(uint player, uint owner, uint entry);

    /// `dmangos_legacy`: the Legacy Challenges and boss kills of `account` (`dmangos.world.character.legacy`), on a
    /// Hardcore realm (`hardcoreOnly`) the ones earned on Hardcore alone.
    @DatabaseRead uint[] loadLegacy(uint account, bool hardcoreOnly);

    /// ditto: one more, earned by `player`
    @Queued @OwnedBy("player") void saveLegacy(uint player, uint account, uint id, bool hardcore);

    /// `dmangos_talent_group`: 3.3.5a's dual specialization of `player` (`Talents.groupsState`; null: one group).
    @DatabaseRead string loadTalentGroups(uint player);

    /// ditto
    @Queued @OwnedBy("player") @Replaces void saveTalentGroups(uint player, string state);

    /// `dmangos_achievement`, `dmangos_achievement_progress`: 3.3.5a's achievements of `player`, and its criteria.
    @DatabaseRead AchievementRecords loadAchievements(uint player);

    /// ditto: one earned
    @Queued @OwnedBy("player") void saveAchievement(uint player, uint achievement, uint date);

    /// ditto: a criterion's progress
    @Queued @OwnedBy("player") void saveCriterion(uint player, uint criteria, ulong counter, uint date);
}

/// Items: a character's inventory with the money that paid for it, trades, items outside any inventory (in the mail,
/// wrapped), their texts and looks, refunds.
interface ItemStore
{
    /// `dmangos_item_look`: the looks `player` gave its items, each an item's guid and the entry it shows.
    @DatabaseRead uint[2][] loadItemLooks(uint player);

    /// ditto: one item's (0: its own again)
    @Queued @OwnedBy("player") void saveItemLook(uint player, uint item, uint entry);

    /// `dmangos_item_refund`: 3.3.5a's refundable item `item`'s purchase (`ItemRefundRecord.init`: not refundable).
    @DatabaseRead ItemRefundRecord loadItemRefund(uint item);

    /// ditto, bought by `player`
    @Queued @OwnedBy("player") void saveItemRefund(uint player, uint item, uint money, uint extendedCost, uint played);

    /// ditto, no longer refundable
    @Queued @OwnedBy("player") void deleteItemRefund(uint player, uint item);

    /// An item gone with its mail (`item_instance`).
    @Queued void deleteLooseItem(uint guid);

    /// `item_text`: a body.
    @Queued void saveItemText(uint id, string text);

    /// ditto; empty if there is none.
    @DatabaseRead string itemText(uint id);

    /// An item kept outside any inventory (in the mail), as `item_instance` with its owner to be.
    @Queued void saveLooseItem(const ref ItemRecord item, uint owner);

    /// ditto, to take it back out; null if there is none.
    @DatabaseRead Nullable!ItemRecord looseItem(uint guid);

    /// A wrapped item's own entry and flags (`character_gifts`): kept, read back (found: true), and dropped.
    @Queued void saveGift(uint owner, uint item, uint entry, uint flags);

    /// ditto
    @DatabaseRead bool loadGift(uint item, out uint entry, out uint flags);

    /// ditto
    @Queued void deleteGift(uint item);

    /**
     * Inventory changes with the money and `playerBytes2` (the bank bag slots bought) that
     * paid for them, in one transaction: each item's `character_inventory` and
     * `item_instance` rows written or deleted.
     */
    @Queued @OwnedBy("owner") void saveInventory(uint owner, uint money, uint playerBytes2, const(ItemChange)[] changes);

    /// Commits both sides of a trade. A repeated token is the same settlement.
    @Immediate @DatabaseWrite bool settleTrade(string token, const ref InventorySettlement first,
        const ref InventorySettlement second, scope bool delegate() canWrite);
}

/// Loot paid out once: awards, coin shares, group loot turns, and what an award leaves of a chest, corpse or pocket.
interface LootStore
{
    @DatabaseRead GroupLootRotation loadGroupLootRotation(uint group, ushort node, ulong drop);

    @Immediate @DatabaseWrite bool recordGroupLootRotation(uint group, ushort node, ulong drop, const ref GroupLootRotation turn, long now);

    /// Deposits every group share together, identified by the original drop's immutable payout token.
    @Immediate @DatabaseWrite bool saveLootCoinSplit(ushort issuer, ulong token, const(LootCoinCredit)[] shares);

    @DatabaseRead uint[] pendingLootCoinPlayers();

    /**
     * Adds the player's unpaid credits to `wallet`, the online session's live purse, saves the sum as the
     * character's money and marks the credits paid in the same transaction. The saved money is never the
     * older `characters.money`, which may not yet hold what the session spent.
     */
    @Immediate @DatabaseWrite LootCoinRedemption redeemLootCoins(uint player, uint wallet, long now);

    /// Commits the inventory award and the remaining chest loot together.
    @Queued void saveChestAward(uint owner, uint money, uint playerBytes2, const(ItemChange)[] changes,
        const InstanceChestRecord chest);

    /// Commits the inventory award and the remaining corpse loot together.
    @Queued void saveCorpseAward(uint owner, uint money, uint playerBytes2, const(ItemChange)[] changes,
        const InstanceCorpseRecord corpse);

    @Queued void savePickpocketAward(uint owner, uint money, uint playerBytes2, const(ItemChange)[] changes,
        const PickpocketRecord pocket);

    @DatabaseRead LootAwardResult loadLootAward(const ref LootAwardKey key);

    /**
     * Takes the award's token for its recipient before the item is made: records it claimed (`lootAwardClaimed`),
     * unless a result (the loot's node expiring it) is already recorded. True when this call recorded it.
     */
    @Immediate @DatabaseWrite bool claimLootAward(const ref LootAwardKey key, long now);

    /**
     * The loot's node gives up on an unanswered award: records it refused, unless a result is already recorded or
     * the recipient's claim is younger than `lootAwardClaimSeconds` (its item may still be written).
     */
    @Queued @DatabaseWrite void expireLootAward(const ref LootAwardKey key, long now);

    /**
     * Records the result and any new inventory rows in the same transaction. Stored (`error` 0): only over the
     * recipient's claim, and the rows are saved only when this call turned the claim into stored. Refused: over
     * the claim, or where nothing is recorded.
     */
    @Queued void saveLootAward(const ref LootAwardKey key, ubyte error, long now, uint money, uint playerBytes2,
        const(ItemChange)[] changes);
}

/// The mail.
interface MailStore
{
    /// A mail sent: the mail and its item row.
    @Queued void sendMail(const ref MailRecord mail);

    /// Commits the sender's balance and mail. Each inventory change removes an attachment from the sender's bags.
    @Immediate @DatabaseWrite bool settlePlayerMail(string token, const ref InventorySettlement sender,
        const ref MailRecord mail, string body, scope bool delegate() canWrite);

    /// The player's mail, delivered or not, oldest first (`_LoadMail`).
    @DatabaseRead MailRecord[] loadMail(uint receiver);

    /// One mail by id, if it exists.
    @DatabaseRead Nullable!MailRecord mailById(uint id);

    /// A mail's money, cash on delivery, flags and item (`_SaveMail`'s update).
    @Queued void updateMail(const ref MailRecord mail);

    /// The mail and its item row are gone.
    @Queued void deleteMail(uint id);

    /// The mail whose time is up by `now` (Unix time), oldest first.
    @DatabaseRead MailRecord[] expiredMail(long now);
}

/// The auction houses.
interface AuctionStore
{
    /// A new auction.
    @Queued void insertAuction(const ref AuctionRecord auction);

    /// List a loose item and its auction together, including after a retry of the same listing ID.
    @Immediate @DatabaseWrite bool postAuctionLot(const ref AuctionRecord auction, const ref ItemRecord item);

    /// The auctions of house `houseId` (0: of every house).
    @DatabaseRead AuctionRecord[] loadAuctions(uint houseId);

    /// The auction `id`, if it is still there.
    @DatabaseRead Nullable!AuctionRecord auctionById(uint id);

    /// Change the expected auction, payment, escrow and mail together. A stale bid returns false.
    @Immediate @DatabaseWrite bool settleAuction(string token, const ref AuctionSettlement settlement,
        scope bool delegate() canWrite);

    /// The auctions over by `now` (Unix time).
    @DatabaseRead AuctionRecord[] expiredAuctions(long now);

    /// The highest auction id in use.
    @DatabaseRead uint maxAuctionId();

    /// Commits the deposit, inventory changes, loose item and listing together.
    @Immediate @DatabaseWrite bool settleAuctionListing(string token, const ref InventorySettlement seller,
        const ref ItemRecord item, const ref AuctionRecord auction, scope bool delegate() canWrite);
}

/// Guilds, their banks (2.4.3) and charters.
interface GuildStore
{
    /// Whether the character leads a guild.
    @DatabaseRead bool isGuildLeader(uint guid);

    /// Every guild, with its ranks and members; one guild alone.
    @DatabaseRead GuildRecord[] loadGuilds();

    /// ditto
    @DatabaseRead Nullable!GuildRecord loadGuild(uint id);

    @DatabaseRead ulong guildRevision();

    @Immediate @DatabaseWrite ulong commitGuildChange(scope bool delegate(WorldDatabase db, ulong revision) change);

    /// Reserves a guild ID. A stale invitation must never point at a guild created later.
    @Immediate @DatabaseWrite uint nextGuildId();

    /// A guild's own row (name, leader, emblem, texts), written whole (created if new).
    @Queued void saveGuild(const ref GuildRecord guild);

    /// Its ranks, all of them (the old rows go).
    @Queued void saveGuildRanks(uint guild, const(GuildRankRecord)[] ranks);

    /// A member's row (created if new).
    @Queued void saveGuildMember(uint guild, uint member, uint rank, string publicNote, string officerNote);

    /// A member gone.
    @Queued void deleteGuildMember(uint member);

    /// An event of the guild's log, in its place (`logGuid`: the row there before goes).
    @Queued void saveGuildEvent(uint guild, const ref GuildEventRecord event);

    /// A guild gone: its rows, ranks, members and log.
    @Queued void deleteGuild(uint guild);

    /// 2.4.3: the guild bank's gold.
    @Queued void saveGuildBankMoney(uint guild, ulong money);

    /// 2.4.3: a guild bank tab, bought or changed.
    @Queued void saveGuildBankTab(uint guild, const ref GuildBankTabRecord tab);

    /// 2.4.3: what a member has taken of the guild bank today.
    @Queued void saveGuildMemberBank(uint guild, uint member, const ref GuildMemberBank bank);

    /// 2.4.3: a line of the guild bank's log.
    @Queued void saveGuildBankEvent(uint guild, const ref GuildBankEventRecord event);

    /// 2.4.3: an item put in (or changed in) a guild bank slot: its `item_instance` row, owned by nobody.
    @Queued void saveGuildBankItem(uint guild, const ref GuildBankItemRecord item);

    /// 2.4.3: a guild bank slot emptied (the item's own row stays: it went somewhere, or `deleteLooseItem`).
    @Queued void deleteGuildBankItem(uint guild, ubyte tab, ubyte slot);

    /// The petition (charter) of item `petition`, with its signers; null if none.
    @DatabaseRead Nullable!PetitionRecord loadPetition(uint petition);

    /// A new charter of `owner`'s (its older ones of that type go).
    @Queued void createPetition(uint owner, uint petition, string name, uint type);

    /// 2.4.3: a charter renamed (`MSG_PETITION_RENAME`).
    @Queued void renamePetition(uint petition, string name);

    /// A signature; whether an account signed a petition already.
    @Queued void signPetition(uint owner, uint petition, uint player, uint account);

    /// ditto
    @DatabaseRead bool accountSignedPetition(uint account, uint petition);

    /// A charter turned in or gone.
    @Queued void deletePetition(uint petition);

    /// A character's own charters of `type` and its signatures of such go (it joined a guild, or such a team).
    @Queued void deletePetitionsOf(uint player, uint type);

    /// A guild's name in the database (`.guild rename`: what the next start loads).
    @Queued void renameGuild(uint guildId, string name);
}

/// 2.4.3's arena teams and the rated matches' results.
interface ArenaStore
{
    /// 2.4.3: every arena team, with its stats and members.
    @DatabaseRead ArenaTeamRecord[] loadArenaTeams();

    /// ditto: one team alone
    @DatabaseRead Nullable!ArenaTeamRecord loadArenaTeam(uint id);

    /// 2.4.3: reserves an arena team's id.
    @Immediate @DatabaseWrite uint nextArenaTeamId();

    /// 2.4.3: an arena team's row and its stats, written whole (created if new).
    @Queued void saveArenaTeam(const ref ArenaTeamRecord team);

    /// 2.4.3: a member's row (created if new).
    @Queued void saveArenaTeamMember(uint team, const ref ArenaTeamMemberRecord member);

    /// 2.4.3: a member gone.
    @Queued void deleteArenaTeamMember(uint team, uint member);

    /// 2.4.3: a team gone, with its stats and members.
    @Queued void deleteArenaTeam(uint team);

    /// 2.4.3: a rated match's result for a team of this realm (written once: false if it was already).
    @Immediate @DatabaseWrite bool publishArenaResult(const ref ArenaResultRecord result);

    /// 2.4.3: the results not applied yet.
    @DatabaseRead ArenaResultRecord[] pendingArenaResults();

    /// 2.4.3: a result applied to its team.
    @Queued void markArenaResultApplied(uint realm, uint match, uint team);

    /// 2.4.3: a player's forfeit of a rated match, for a team of this realm (written once: false if it was already).
    @Immediate @DatabaseWrite bool publishArenaForfeit(const ref ArenaForfeitRecord forfeit);

    /// 2.4.3: the forfeits not applied yet.
    @DatabaseRead ArenaForfeitRecord[] pendingArenaForfeits();

    /// 2.4.3: a forfeit applied to its player.
    @Queued void markArenaForfeitApplied(uint realm, uint match, uint player);
}

/// Friends and ignored players, groups, and 3.3.5a's calendar.
interface SocialStore
{
    /// `character_social`: the player's friends and ignored players.
    @DatabaseRead SocialRow[] loadSocial(uint player);

    /// ditto: one row, written (flags 0: deleted)
    @Queued void saveSocial(uint player, uint other, ubyte flags);

    /// ditto: 2.4.3's note on a friend (`other`'s row kept, its flags too)
    @Queued void saveSocialNote(uint player, uint other, string note);

    /// Whether `player` ignores `other`.
    @DatabaseRead bool isIgnoring(uint player, uint other);

    /// Every group with its members.
    @DatabaseRead GroupRecord[] loadGroups();

    /// The `groups` row of a new group.
    @Queued void createGroup(const ref GroupRecord group);

    /// The `groups` columns that change after creation.
    @Queued void updateGroup(const ref GroupRecord group);

    /// Deletes a group and its members.
    @Queued void deleteGroup(uint groupId);

    /// A member joins a group.
    @Queued void addGroupMember(uint groupId, const GroupMemberRecord member);

    /// A member's assistant flag and sub-group.
    @Queued void updateGroupMember(const GroupMemberRecord member);

    /// A member leaves its group.
    @Queued void removeGroupMember(uint guid);

    /// 3.3.5a's calendar (`dmangos.world.character.calendarstore`): the events `player` made or is invited to and
    /// those of its `guild` (0: none), each with the player's own invitation only.
    @DatabaseRead CalendarEventRecord[] calendarEvents(uint player, uint guild);

    /// ditto: one event with all its invitations; its id 0 if there is none
    @DatabaseRead CalendarEventRecord calendarEvent(uint id);

    /// A new event of the calendar with its invitations; returns its id.
    @Immediate @DatabaseWrite uint addCalendarEvent(const ref CalendarEventRecord event);

    /// ditto: an event changed (not its invitations)
    @Queued void saveCalendarEvent(const ref CalendarEventRecord event);

    /// ditto: an event gone, with its invitations
    @Queued void deleteCalendarEvent(uint id);

    /// ditto: an invitation made or changed
    @Queued void saveCalendarInvite(uint event, const ref CalendarInviteRecord invite);

    /// ditto: an invitation gone
    @Queued void deleteCalendarInvite(uint event, uint invitee);

    /// ditto: the events over `before` gone, and what deleted characters, disbanded guilds and left guilds leave
    @Queued void purgeCalendar(long before);
}

/// Pets and the stable.
interface PetStore
{
    /// `character_pet` and `pet_spell`: every pet of `owner`, in id order.
    @DatabaseRead PetRecord[] loadPets(uint owner);

    /// A pet's row and spells, written whole.
    @Queued void savePet(const ref PetRecord pet);

    /// A taxi dismisses its rider's pet and settles the inventory, including any reagent returned, together.
    @Queued @OwnedBy("owner") void saveTaxiPetDismissal(uint owner, uint money, uint playerBytes2,
        const(ItemChange)[] changes, const PetRecord pet);

    /// A pet moved to another slot.
    @Queued void setPetSlot(uint owner, uint pet, uint slot);

    /// A pet gone for good (abandoned): its row, spells, auras and cooldowns.
    @Queued void deletePet(uint owner, uint pet);

    /// `characters.stable_slots`: how many stable slots the player bought.
    @DatabaseRead uint loadStableSlots(uint player);

    /// ditto
    @Queued void saveStableSlots(uint player, uint slots);

    /// A pet's auras that last (`pet_aura`), all of them (the old rows go); and those saved.
    @Queued void savePetAuras(uint pet, const(AuraRecord)[] auras);

    /// ditto
    @DatabaseRead AuraRecord[] loadPetAuras(uint pet);

    /// A pet's cooldowns still running (`pet_spell_cooldown`: spell, Unix time ready), all of them; and those saved.
    @Queued void savePetCooldowns(uint pet, const(ulong[2])[] cooldowns);

    /// ditto
    @DatabaseRead ulong[2][] loadPetCooldowns(uint pet);
}

/// Honor and its week, and battlegrounds: a player's, a match's checkpoints, results and rewards.
interface PvpStore
{
    /// What the player has of honor: its honor columns and `character_honor_cp` rows.
    @DatabaseRead HonorRecord loadHonor(uint player);

    /// The player's `character_battleground_data` row (none: all 0).
    @DatabaseRead BattlegroundData loadBattlegroundData(uint player);

    /// The player's `character_battleground_data` row replaced (deleted if the player is in no copy and came from nowhere).
    @Queued void saveBattlegroundData(uint player, const BattlegroundData data);

    /// A battle's scoreboard kept (`Battleground.ScoreStatistics`): its row, and each player's under its id.
    @Queued void savePvpStats(const PvpStatsBattleground battle, const(PvpStatsPlayer)[] players);

    /**
     * The player's honor: the columns, and the honor gained since the
     * last save (`character_honor_cp` rows added).
     */
    @Queued void saveHonor(uint player, const HonorColumns columns, const(HonorPointRecord)[] added);

    /// Save a Wrath character's honor, retaining the current season's points and titles after a rollover.
    @Queued void saveWrathHonor(uint player, const HonorColumns columns, const(HonorPointRecord)[] added,
        ArenaSeasonStamp arenaSeason);

    /// Arena Points reset for every character when the next Wrath arena season opens.
    @Queued void resetArenaPoints();

    /// `saved_variables.NextMaintenanceDate`: the next maintenance day; 0 if never set.
    @DatabaseRead uint nextHonorMaintenance();

    /// ditto
    @Queued void setNextHonorMaintenance(uint day);

    /// The day of the oldest honorable `character_honor_cp` row; 0 if none.
    @DatabaseRead uint oldestHonorDay();

    /// The standing's input: each player's honorable honor and kills on days from `from` until `until`.
    @DatabaseRead HonorWeekEntry[] honorWeek(uint from, uint until);

    /// A player's rating after a week, and with `setStanding` its place in last week's standing.
    @Queued void setHonorRating(uint player, float rating, uint standing, bool setStanding);

    /// Every player's place in last week's standing back to none.
    @Queued void clearHonorStandings();

    /// The kills of rows before `day` added to the stored totals, and the rows deleted.
    @Queued void foldHonorPoints(uint day);

    @DatabaseRead BattlegroundCheckpoint[] loadBattlegroundCheckpoints(uint realm, uint map, long since);

    @Immediate @DatabaseWrite bool saveBattlegroundCheckpoint(uint realm, uint map, const ref BattlegroundCheckpoint checkpoint);

    /// ditto, and the rewards its objectives gave since the last one, in the same transaction: both or neither.
    @Immediate @DatabaseWrite bool saveBattlegroundCheckpoint(uint realm, uint map, const ref BattlegroundCheckpoint checkpoint,
        const(BattlegroundEventReward)[] rewards);

    @Immediate @DatabaseWrite bool publishBattlegroundResult(uint realm, uint match, const PvpStatsBattleground result,
        const(PvpStatsPlayer)[] scores, const(BattlegroundReward)[] rewards, bool keepStatistics);

    @DatabaseRead BattlegroundReward[] pendingBattlegroundRewards();

    @Immediate @DatabaseWrite bool payBattlegroundReward(const ref BattlegroundReward reward, const ref BattlegroundPayment payment);

    @DatabaseRead BattlegroundEventReward[] pendingBattlegroundEventRewards();

    /// Pays `reward` once: false if it was paid already (or is not there).
    @Immediate @DatabaseWrite bool payBattlegroundEventReward(const ref BattlegroundEventReward reward,
        const ref BattlegroundPayment payment);
}

/// Dungeon instances: the copies, the binds to them, what is dead in them, their fights, resets and the instance limit.
interface InstanceStore
{
    /// The dungeon instances that exist (`instance`), their binds and what is dead or used up in them.
    @DatabaseRead InstanceRecords loadInstances();

    /// An instance made (`instance`): its map, and (a raid's) when it resets (Unix time; 0: when empty).
    @Queued void saveInstance(uint id, uint map, long resetTime, ubyte difficulty);

    /// An instance reset: its row, binds and respawn rows go.
    @Queued void deleteInstance(uint id);

    /// `instance.data`: its dungeon script's state.
    @Queued void saveInstanceData(uint id, string data);

    /// Commits the encounter state and its newly spawned rewards together.
    @Queued void saveInstanceRewards(uint id, string data, const(InstanceChestRecord)[] chests);

    /// 3.3.5a: the Titan Rune protocol begun in a copy (`deleteInstance` removes it with the copy).
    @Queued void saveTitanRune(const TitanRuneRecord rune);

    @DatabaseRead DungeonFightCheckpoint[] loadDungeonFights(uint instance);

    @Queued void saveDungeonFight(uint instance, const DungeonFightCheckpoint fight);

    @Queued void deleteDungeonFight(uint instance, uint spawn);

    /// The map of instance `id`; uint.max if there is no such instance.
    @DatabaseRead uint instanceMapOf(uint id);

    /// A character's binds as saved (`character_instance`): map -> instance.
    @DatabaseRead uint[uint] instanceBindsOf(uint player);

    /// `character_instance` (`group` false, `owner` a character) or `group_instance` (`owner` a leader).
    @Queued void saveInstanceBind(bool group, uint owner, uint instance, bool permanent);

    /// Realm-wide rolling instance history, kept in the realm's shared character database.
    @DatabaseRead bool instanceLimitReached(uint account, uint instance, long now);

    @Immediate @DatabaseWrite bool admitInstance(uint account, uint instance, long now);

    /// A character's bind to an instance revoked (`character_instance`).
    @Queued void deleteInstanceBind(uint guid, uint instance);

    /// 3.3.5a: a character's bind to `instance` extended (1), expired (2) or neither (0: the row goes).
    @Queued void saveBindExtension(uint guid, uint instance, ubyte state);

    /// The groups' binds to `instance` gone (`group_instance`): it reset, a player's extension carrying it on.
    @Queued void deleteGroupInstanceBinds(uint instance);

    /// A creature (or game object) spawn dead (used up) in an instance until `until` (`creature_respawn`, `gameobject_respawn`).
    @Queued void saveInstanceRespawn(bool gameObject, uint spawnGuid, uint instance, long until);

    /// A creature spawn of an instance alive again (its `creature_respawn` row goes).
    @Queued void deleteInstanceRespawn(uint spawnGuid, uint instance);

    /// The raids' next resets (`instance_reset`: Unix time, by map); and one's change.
    @DatabaseRead long[uint] loadRaidResets();

    /// ditto
    @Queued void saveRaidReset(uint map, long time);
}

/// What a realm's world keeps across restarts: respawns, pools, chests and corpses with loot left, pickpockets, game
/// events and server-wide states.
interface WorldStateStore
{
    /// Locks this state before changing its related rows inside the caller's transaction.
    @DatabaseRead string lockedWorldState(uint id);

    /// A dead creature comes back at `respawnTime` (0: forget it).
    @Queued void saveCreatureRespawn(uint spawnGuid, long respawnTime);

    /// The persisted choices for this realm's single-choice world creature pools, keyed by pool.
    @DatabaseRead CreaturePoolState[uint] loadCreaturePoolStates(uint realm);

    /// Claim the initial row (revision 0) or update the expected revision. A stale owner cannot renew it.
    @Immediate @DatabaseWrite bool updateCreaturePoolState(uint realm, uint pool, ulong revision, uint spawn, long due,
        const InstanceCorpseRecord corpse = InstanceCorpseRecord.init);

    @DatabaseRead GameObjectPoolState[uint] loadGameObjectPoolStates(uint realm);

    @Immediate @DatabaseWrite bool updateGameObjectPoolState(uint realm, uint pool, const ref GameObjectPoolState state,
        uint exhaustedChest = 0);

    /// Every creature that is dead now: spawn guid -> when it comes back (Unix time).
    @DatabaseRead long[uint] loadCreatureRespawns();

    /// A used-up game object comes back at `respawnTime` (0: it is back).
    @Queued void saveGameObjectRespawn(uint spawnGuid, long respawnTime);

    /// Every game object used up now: spawn guid -> when it comes back (Unix time).
    @DatabaseRead long[uint] loadGameObjectRespawns();

    @Queued void saveInstanceChest(const InstanceChestRecord chest);

    @DatabaseRead InstanceChestRecord[] loadOutdoorChests();

    @DatabaseRead InstanceChestRecord loadOutdoorChest(uint spawn);

    /// Retire the original chest and record its respawn together.
    @Queued void finishOutdoorChest(uint spawn, long respawnAt);

    @Queued void finishScriptedOutdoorChest(uint realm, ulong actor, uint spawn);

    /// When recording a native creature's death, commit its respawn deadline with the corpse.
    @Queued void saveInstanceCorpse(const InstanceCorpseRecord corpse, long respawnAt);

    @Queued void deleteInstanceCorpse(uint instance, uint spawn);

    /// Deletes the outdoor corpses that expired before `before` (Unix time): nothing restores them any more.
    @Queued void purgeExpiredOutdoorCorpses(long before);

    @DatabaseRead InstanceCorpseRecord[] loadOutdoorCorpses();

    @DatabaseRead PickpocketRecord loadPickpocket(uint instance, uint spawn);

    @Queued void savePickpocket(const PickpocketRecord pocket);

    /// The game events on when last looked (`game_event_status`), and one's change.
    @DatabaseRead ushort[] gameEventStatus();

    /// ditto
    @Queued void setGameEventStatus(ushort event, bool on);

    /// A server-wide state's saved text (`world_state`, by its id: 1 the war effort), empty if none; and its change.
    @DatabaseRead string worldState(uint id);

    /// ditto
    @Queued @Replaces void saveWorldState(uint id, string data);
}

/// Scripts' state kept across a crash: quest actors, outdoor scripts and their summons and world states, script quest
/// credits, summons offered.
interface ScriptStateStore
{
    @DatabaseRead PartySummonCheckpoint loadPartySummonOffer(uint player);

    @Immediate @DatabaseWrite bool publishPartySummonOffer(uint player, ulong sequence, string state);

    @Immediate @DatabaseWrite bool consumePartySummonOffer(uint player, ulong sequence);

    @Queued void deletePartySummonOffer(uint player);

    @DatabaseRead QuestActorCheckpoint[] loadQuestActors(uint realm);

    @Queued void saveQuestActor(uint realm, const QuestActorCheckpoint actor);

    @Queued void deleteQuestActor(uint realm, ulong actor);

    @DatabaseRead OutdoorScriptCheckpoint[] loadOutdoorScripts(uint realm);

    @Immediate @DatabaseWrite bool beginOutdoorScript(uint realm, const ref OutdoorScriptCheckpoint script);

    @Immediate @DatabaseWrite bool advanceOutdoorScript(uint realm, ushort origin, ulong sequence, uint cursor, bool finished,
        const(OutdoorQuestUpdate)[] updates = null, const(QuestActorCheckpoint)[] summons = null,
        const(OutdoorScriptCheckpoint)[] relays = null, const(OutdoorSummonRequest)[] forwards = null,
        const(OutdoorWorldState)[] worldStates = null, const(ScriptQuestCredit)[] credits = null);

    @Immediate @DatabaseWrite bool enqueueScriptQuestCredit(uint realm, const ref ScriptQuestCredit credit);

    @DatabaseRead ScriptQuestCredit[] pendingScriptQuestCredits(uint realm);

    @Immediate @DatabaseWrite bool consumeScriptQuestCredit(uint realm, const ref ScriptQuestCredit credit, const(QuestStatus)[] quests);

    @DatabaseRead OutdoorWorldState[] loadOutdoorWorldStates(uint realm);

    @Queued @DatabaseWrite void saveOutdoorWorldState(uint realm, const ref OutdoorWorldState state);

    @DatabaseRead OutdoorSummonRequest[] loadOutdoorSummons(uint realm);

    @Immediate @DatabaseWrite bool enqueueOutdoorSummon(uint realm, const ref OutdoorSummonRequest request);

    @DatabaseRead bool outdoorSummonsPending(uint realm, ushort origin, ulong sequence);

    @Immediate @DatabaseWrite bool commitOutdoorSummon(uint realm, const ref OutdoorSummonRequest request,
        const ref QuestActorCheckpoint actor, const(OutdoorScriptCheckpoint)[] relays, uint chest = 0);

    @Immediate @DatabaseWrite bool commitOutdoorDespawn(uint realm, const ref OutdoorSummonRequest request, ulong actor, uint chest = 0,
        long respawnAt = 0);

    @Immediate @DatabaseWrite bool retireOutdoorSummon(uint realm, const ref OutdoorSummonRequest request);
}

/// What the nodes of a realm share and fence: the services' checkpoints and the counters each reserves a range of.
interface ClusterStore
{
    /// Reserve a disjoint range above both the previous reservation and the supplied floor.
    @Immediate @DatabaseWrite ulong reserveGameplaySequences(uint realm, ushort node, ulong floor, uint count);

    /// The first counter in a new reserved block of temporary object IDs, or null if fenced.
    @Immediate @DatabaseWrite Nullable!ulong reserveTemporaryCounters(uint realm, uint count);

    /// Last durable service state for this realm. The revision fences subsequent writes.
    @DatabaseRead ServiceCheckpoint loadServiceCheckpoint(ServiceKind kind, uint realm);

    @Immediate @DatabaseWrite bool saveServiceCheckpoint(ServiceKind kind, uint realm, const ref ServiceCheckpoint checkpoint);
}

/// The world database's spawns that game masters add, move and delete.
interface SpawnStore
{
    /// A saved `creature` spawn, with its ID allocated by the world database.
    @Immediate @DatabaseWrite uint createCreatureSpawn(const ref CreatureSpawn spawn);

    /// A saved spawn with a direct creature entry.
    @DatabaseRead Nullable!CreatureSpawn savedCreatureSpawn(uint guid);

    @Immediate @DatabaseWrite bool saveSpawnWaypoints(uint spawn, MotionType mode, const(WaypointNode)[] nodes);

    @Immediate @DatabaseWrite bool saveGmSpawnLink(uint follower, const ref CreatureLink link);

    @Immediate @DatabaseWrite bool addGmNpcSpell(uint list, uint spell, int target, uint repeatMs);

    @Immediate @DatabaseWrite bool setGmTransportPeriod(uint entry, uint period);

    /// Direct creature spawn rows added above a node's initial world-data snapshot.
    @DatabaseRead CreatureSpawn[] savedCreatureSpawnsAfter(uint guid);

    /// An explicit spawn ID, including replays of writes queued by older releases.
    @Queued void insertCreatureSpawn(const ref CreatureSpawn spawn);

    /// A spawn a GM deleted.
    @Queued void deleteCreatureSpawn(uint guid);

    /// Confirm the world row is gone before the map drops the saved spawn.
    @Immediate @DatabaseWrite bool eraseSavedSpawn(uint guid, bool gameObject);

    /// A saved `gameobject` spawn, with its ID allocated by the world database.
    @Immediate @DatabaseWrite uint createGameObjectSpawn(const ref GameObjectSpawn spawn);

    /// Save a game object's transform while keeping the rest of its row.
    @Immediate @DatabaseWrite bool updateGameObjectPlacement(const ref GameObjectSpawn spawn);

    /// A saved spawn with a direct game-object entry.
    @DatabaseRead Nullable!GameObjectSpawn savedGameObjectSpawn(uint guid);

    /// Direct game-object spawn rows added above a node's initial world-data snapshot.
    @DatabaseRead GameObjectSpawn[] savedGameObjectSpawnsAfter(uint guid);

    /// The saved transforms on a map, including rows whose entry comes from a spawn group.
    @DatabaseRead GameObjectSpawn[] savedGameObjectSpawnsOnMap(uint map);

    /// A saved game object at its existing ID, including replays of queued writes.
    @Queued void insertGameObjectSpawn(const ref GameObjectSpawn spawn);

    /// A game object spawn a GM deleted.
    @Queued void deleteGameObjectSpawn(uint guid);

    /// A game master's change of a `creature` row (where, its respawn times, its wandering, its movement): false if
    /// it is not saved; replicated (`creatureSpawn`).
    @Immediate @DatabaseWrite bool updateCreatureSpawn(const ref CreatureSpawn spawn);
}

/// The world database's templates and tables read again or changed while running: quests, trainers, vendors, creatures'
/// looks, teleports, `.lookup`, the catalog's versions.
interface TemplateStore
{
    /// A creature's quest a GM added or removed: `creature_questrelation` (`start`) or `creature_involvedrelation`.
    @Queued void insertQuestRelation(bool start, uint entry, uint quest);

    /// ditto
    @Queued void deleteQuestRelation(bool start, uint entry, uint quest);

    /// A creature template's scale a GM fixed (`creature_template.Scale`).
    @Queued void updateCreatureScale(uint entry, float scale);

    @Immediate @DatabaseWrite bool insertTrainerLesson(uint entry, uint spell, uint cost, ubyte requiredLevel);

    @DatabaseRead TrainerSpell[] loadTrainerLessons(uint entry,
        const SpellData spells);

    @DatabaseRead QuestData loadQuestCatalog();

    @Immediate @DatabaseWrite QuestData reloadQuestCatalog();

    /// A vendor's ware a GM added (`npc_vendor`: unlimited, in `slot`) or removed.
    @Queued void insertVendorItem(uint entry, uint item);

    /// ditto
    @Queued void deleteVendorItem(uint entry, uint item);

    /// Ids and names in a world table whose name contains `text` (`.lookup`), at most `limit`.
    @DatabaseRead LookupResult[] lookup(LookupTable table, string text, uint limit);

    /// `game_tele`: adds a place (`.recall add`), or deletes one by name; false if there was none.
    @Queued void addTeleport(const GameTele tele);

    /// ditto
    @Immediate @DatabaseWrite bool deleteTeleport(string name);

    /// `script_tunable`: the scripts' numbers changed from their defaults, by key (docs/SCRIPTING.md, "Tunable
    /// numbers"); none in a database before migration 8.
    @DatabaseRead string[string] loadScriptTunables();

    /// `areatrigger_teleport` and `game_tele`, read again (`.server reloadtable`).
    @DatabaseRead AreaTriggerTeleport[] loadAreaTriggerTeleports();

    /// ditto
    @DatabaseRead GameTele[] loadTeleports();

    @DatabaseRead WorldCatalogVersion[] worldCatalogVersions();

    @Queued void markWorldCatalogReload(WorldCatalogKey key);

    @DatabaseRead VendorItem[] loadVendorItems(uint entry);

    @DatabaseRead uint[] loadCreatureQuestRelations(bool start, uint entry);

    @DatabaseRead Nullable!float loadCreatureScale(uint entry);

    /// A creature template's faction and its four models (`creatureLook` in the catalog journal).
    @DatabaseRead Nullable!(uint[5]) loadCreatureLook(uint entry);

    /// A game master's change of a template's faction and model (every model the one given), replicated.
    @Immediate @DatabaseWrite bool updateCreatureLook(uint entry, uint faction, uint model);
}

/// GM tickets and bug reports.
interface GmStore
{
    /// A bug report or suggestion from a client (`bugreport`).
    @Queued void saveBugReport(string type, string content);

    /// GM tickets (`gm_tickets`): every ticket, the open ones only (`closed` too with `all`).
    @DatabaseRead TicketRecord[] tickets(bool all);

    /// A new ticket; returns its id.
    @Immediate @DatabaseWrite uint addTicket(TicketRecord ticket);

    /// A ticket's text changed, at `now`.
    @Queued void updateTicketText(uint id, string text, long now);

    /// A ticket removed (closed, kept); or deleted for good.
    @Queued void closeTicket(uint id);

    @Queued void deleteTicket(uint id); /// ditto
}
