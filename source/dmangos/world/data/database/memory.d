/// `WorldDatabase` in memory, for tests: see `dmangos.world.data.database`.
module dmangos.world.data.database.memory;

import dmangos.world.data.database;
import dmangos.world.data.database.memoryaccounts : MemoryAccountStore, MemoryGmStore;
import dmangos.world.data.database.memorycharacters : MemoryCharacterStore;
import dmangos.world.data.database.memoryguilds : MemoryArenaStore, MemoryGuildStore;
import dmangos.world.data.database.memoryinstances : MemoryInstanceStore;
import dmangos.world.data.database.memoryitems : MemoryAuctionStore, MemoryItemSettlements, MemoryItemStore,
    MemoryMailStore, MemoryOnlineMarks;
import dmangos.world.data.database.memoryloot : MemoryLootStore;
import dmangos.world.data.database.memoryprogress : MemoryCollectionStore, MemoryProgressStore;
import dmangos.world.data.database.memorypvp : MemoryPvpStore;
import dmangos.world.data.database.memorysocial : MemoryPetStore, MemorySocialStore;
import dmangos.world.data.database.memoryworld : MemorySpawnStore, MemoryTemplateStore;
import dmangos.world.data.database.memoryworldstate : MemoryClusterStore, MemoryScriptStateStore,
    MemoryWorldStateStore;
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
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.world.creatures.linking : CreatureLink;
import dmangos.world.spells : SpellData;
public import dmangos.world.character.store : GroupMemberRecord, GroupRecord;
import dmangos.world.objects.movement : Position;
import dmangos.world.creatures.motion : MotionType, WaypointNode;
import dmangos.world.creatures.creature : CreatureSpawn;
import dmangos.world.objects.gameobject : GameObjectSpawn;
import dmangos.world.character.inventory : ItemChange, ItemRecord, ItemState;
import dmangos.world.creatures.npcdata : TrainerSpell, VendorItem, readVendorItems;
import dmangos.world.data.worldcatalog : WorldCatalog, WorldCatalogJournal, WorldCatalogKey, WorldCatalogVersion;
import dmangos.world.character.quests : QuestData, QuestStatus;
import dmangos.world.character.reputation : ReputationRecord;
import dmangos.world.social.auctionhouse : AuctionRecord;
import dmangos.world.character.player : CharacterData, CharacterProgress, HomeBind, tutorialFields;
import dmangos.world.data.worlddata : AreaTriggerTeleport, areaTriggerTeleportQuery, creatureSpawnQuery, GameTele,
    gameObjectSpawnFromRow, gameObjectSpawnQuery, gameTeleQuery;
import dmangos.world.character.playercreate : NewCharacter, NewSkill, NewSpell;
import dmangos.world.character.quests : QuestState;
import dmangos.world.data.worlddata : CreateAction;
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
    CharacterData[uint] loadable;     /// what `loadCharacter` returns, by guid (a test's; before `characterRows`)
    CharacterData[uint] characterRows; /// `characters` rows this database made (`saveNewCharacter`), by guid
    NewSpell[uint][uint] spellSaves;  /// guid -> spell -> its `character_spell` row
    CreateAction[ubyte][uint] actionRows; /// guid -> button -> its `character_action` row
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

    string[2][] bugReports;
    const(ubyte)[][string] accountDataRows;
    uint[2][uint] giftRows; /// by item: its entry and flags
    long[uint] raidResetRows;
    AuraRecord[][uint] petAuraRows;
    ulong[2][][uint] petCooldownRows;
    string[uint] worldStateRows;

    private ServiceCheckpoint[uint][ServiceKind] serviceCheckpoints;
    private BattlegroundCheckpoint[uint][uint][uint] battlegroundCheckpoints;

    /// Event rewards not yet paid, by realm, match, event and player.
    BattlegroundEventReward[ulong[4]] battlegroundEventRewards;
    private bool[ulong[4]] paidBattlegroundEvents;

    private bool[uint[2]] publishedBattlegroundResults;
    private BattlegroundReward[uint[3]] battlegroundRewards;
    bool[ushort] gameEventStatusRows;
    CalendarEventRecord[uint] calendarRows; /// by id
    TicketRecord[] ticketRows;

    string[uint] guildRenames; /// `renameGuild`'s writes, by guild


    private LootAwardResult[LootAwardKey] lootAwards;
    private long[LootAwardKey] lootAwardTimes;

    string[string] tunableRows; /// `script_tunable`

    private ulong[WorldCatalogKey] savedCatalogVersions;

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
    uint nextMaintenance;                        /// `saved_variables.NextMaintenanceDate`
    CooldownRecord[][uint] cooldownRows; /// by player
    long[2][uint] talentResets; /// by player: cost, time
    uint[2][uint] appearances;  /// by player: `playerBytes`, `playerBytes2` a barber set
    GuildRecord[uint] guildRows; /// by id
    private ulong guildVersion = 1;
    private uint lastGuildId;
    PetitionRecord[uint] petitionRows; /// by charter item
    uint[uint][uint] petitionAccounts; /// petition -> signer -> account
    ArenaTeamRecord[uint] arenaTeamRows; /// by id
    private uint lastArenaTeamId;
    ArenaResultRecord[] arenaResultRows;
    bool[ulong[3]] arenaResultsApplied;
    ArenaForfeitRecord[] arenaForfeitRows;
    bool[ulong[3]] arenaForfeitsApplied;
    ubyte[uint][uint] socialRows; /// by player, then the other character
    string[uint][uint] socialNotes; /// ditto
    PetRecord[uint] petRows;    /// by pet number
    uint[uint] stableSlotRows;  /// by player

    private CreaturePoolState[uint][uint] creaturePoolStates;
    private GameObjectPoolState[uint][uint] gameObjectPoolStates;
    InstanceRecords instanceRows;    /// what the instance methods keep
    ubyte[uint] dungeonDifficulties; /// what the dungeon difficulty methods keep
    ubyte[uint] raidDifficulties; /// `characters.raid_difficulty`

    private PickpocketRecord[uint[2]] pockets;
    private QuestActorCheckpoint[ulong][uint] questActors;
    private OutdoorScriptCheckpoint[ulong][ushort][uint] outdoorScripts;
    private string[uint] playerSummons;
    private PartySummonCheckpoint[uint] partySummonOffers;

    uint[6][uint] glyphs; /// `dmangos_character_glyph`, by player

    bool[uint][uint] transmogAppearances; /// `dmangos_appearance`, by owner
    uint[uint][uint] itemLooks;   /// `dmangos_item_look`, by player, then item
    bool[uint][uint][2] legacyRows; /// `dmangos_legacy`: by not Hardcore and Hardcore, then account

    string[uint] talentGroups; /// `dmangos_talent_group`, by player

    ItemRefundRecord[uint] itemRefunds; /// `dmangos_item_refund`, by item

    AchievementRecords[uint] achievements; /// `dmangos_achievement` and its progress, by player

    EquipmentSetRecord[uint][uint] equipmentSets; /// `dmangos_equipment_set`, by player and index

    string[uint] gmSessions; /// `dmangos_gm_session`

    private struct StoredScriptCredit
    {
        ScriptQuestCredit credit;
        bool applied;
    }
    private StoredScriptCredit[ulong[3]] scriptCredits;

    private ulong[ushort][uint] gameplayReserved;

    private OutdoorWorldState[ulong][uint] outdoorWorldStates;

    private OutdoorSummonRequest[][uint] outdoorSummons;

    private DungeonFightCheckpoint[uint][uint] dungeonFights;
    private import dmangos.world.core.context : InstanceEntry;
    private InstanceEntry[][uint] instanceEntries;
    CreatureSpawn[uint] creatureSpawnRows;     /// what `insertCreatureSpawn` wrote, by guid
    GameObjectSpawn[uint] gameObjectSpawnRows; /// ditto, game objects
    private uint lastCreatureSpawn, lastGameObjectSpawn;
    private ulong[uint] temporaryCounters;
    WaypointNode[][uint] waypointRows;

    CreatureLink[uint] gmSpawnLinks;
    uint[3][] questRelationRows; /// (start, entry, quest) that `insertQuestRelation` wrote and are not deleted
    float[uint] creatureScales; /// what `updateCreatureScale` wrote, by entry
    uint[5][uint] creatureLooks; /// what `updateCreatureLook` wrote, by entry
    uint[2][] vendorRows; /// what `insertVendorItem` wrote (entry, item), less what `deleteVendorItem` removed
    uint[3][ulong] trainerLessonRows;

    QuestData questCatalog;

    /// The names claimed (`claimName`), lower case: the character each is for.
    uint[string] nameClaims;

    GmAccess[uint] gmAccessRows;

    // The stores' methods, a module each (or two), by `dmangos.world.data.database.stores`' interfaces.
    mixin MemoryItemSettlements;
    mixin MemoryOnlineMarks;
    mixin MemoryAccountStore;
    mixin MemoryGmStore;
    mixin MemoryCharacterStore;
    mixin MemoryProgressStore;
    mixin MemoryCollectionStore;
    mixin MemoryItemStore;
    mixin MemoryMailStore;
    mixin MemoryAuctionStore;
    mixin MemoryLootStore;
    mixin MemoryGuildStore;
    mixin MemoryArenaStore;
    mixin MemorySocialStore;
    mixin MemoryPetStore;
    mixin MemoryPvpStore;
    mixin MemoryInstanceStore;
    mixin MemoryWorldStateStore;
    mixin MemoryScriptStateStore;
    mixin MemoryClusterStore;
    mixin MemorySpawnStore;
    mixin MemoryTemplateStore;
}
