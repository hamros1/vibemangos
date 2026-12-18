/**
 * What the world server reads and writes in the login (`realmd`) and
 * `characters` databases, which have the CMaNGOS-classic schema.
 *
 * `WorldDatabase` is what they offer, with the records it reads and writes (this module);
 * `MySqlWorldDatabase` runs the statements on MySQL (`dmangos.world.data.database.mysql`);
 * `MemoryWorldDatabase` stands in for it in tests (`dmangos.world.data.database.memory`).
 */
module dmangos.world.data.database;

/// A player's inventory changes and balance after a completed exchange.
struct InventorySettlement
{
    uint owner, money, playerBytes2;
    ItemChange[] changes;
}

/// A durable auction letter and its optional item text.
struct AuctionDelivery
{
    MailRecord mail;
    string body;
}

/// Update the expected bid, or close the auction when nextBid is zero.
struct AuctionSettlement
{
    AuctionRecord expected;
    uint nextBidder, nextBid;
    InventorySettlement payment;
    uint itemRecipient; /// Zero on closure when the auction bot takes the item out of circulation.
    AuctionDelivery[] deliveries;
}

/// Whether a character's name and data were committed.
enum NameChangeResult : ubyte
{
    unavailable, taken, saved
}

public import dmangos.world.data.database.memory : MemoryWorldDatabase;
public import dmangos.world.data.database.mysql : loginSourceMangosd, MySqlWorldDatabase, MySqlWorldDatabaseBase;

import dmangos.cluster.protocol : ScriptQuestCredit;
import dmangos.world.combat.honorweek : HonorWeekEntry;
import dmangos.cluster.services : ServiceKind;
import std.typecons : Nullable, nullable;

import dmangos.crypto.srp6 : sessionKeyLength;
import dmangos.mysql : DatabaseException, MySqlConnection;
import dmangos.world.gm.access : GmAccess;
import dmangos.auth.accounts : canonicalAccountName, decodeBigNumberHex;
import dmangos.world.character.calendarstore : CalendarEventRecord, CalendarInviteRecord;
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

import dmangos.auth.staffroles : staffAccess, changeStaffRole, defaultRoleGrants;

struct GmNameReview
{
    uint guid;
    string name;
}

/// The parts of an `account` row a world session needs.
struct WorldAccount
{
    uint id;
    string username;
    ubyte[sessionKeyLength] sessionKey;
    bool hasSessionKey;  /// False unless `sessionkey` holds a full 80-digit key.
    bool locked;
    string lockedIp;
    string os;           /// As recorded by the login server: "Win" or "OSX".
    string platform;     /// "x86" or "PPC"
    long muteTime;       /// `account.mutetime`: chat is off until this Unix time
}

/// One row of the character list query, in its column order.
struct CharacterRecord
{
    uint guid;
    string name;
    ubyte race;
    ubyte classId;
    ubyte gender;
    uint playerBytes;
    uint playerBytes2;
    ubyte level;
    uint zone;
    uint map;
    float x = 0;
    float y = 0;
    float z = 0;
    uint guildId;
    uint playerFlags;
    uint atLogin;
    uint petEntry;
    uint petModel;
    uint petLevel;
    string equipmentCache;
}

/// See the module documentation.
/// A `corpse` row.
struct CorpseRecord
{
    uint player;
    float x = 0, y = 0, z = 0, orientation = 0;
    uint map;
    long time;          /// when the spirit was released
    ubyte type;         /// a `CorpseType`
}

/// The last saved realm service state and the node that hosted it.
/// The services saved in checkpoints (`WorldDatabase.saveServiceCheckpoint`): each has its table.
enum checkpointedServices = [ServiceKind.channels, ServiceKind.battlegroundQueue, ServiceKind.weather,
    ServiceKind.groupQueue, ServiceKind.warEffort];

struct ServiceCheckpoint
{
    ulong revision;
    long at;
    ushort node;
    string state;
}

/// One durable match. An empty state retires the copy while reserving its instance ID.
struct BattlegroundCheckpoint
{
    uint instance;
    ulong revision;
    long at;
    string state;
}

/// The next round-robin recipient, or the original answer for a retried drop.
struct GroupLootRotation
{
    ulong nextLooter;
    ulong assigned;
    const(ulong)[] order;
}

struct LootCoinCredit
{
    uint player;
    uint copper;
}

struct LootCoinRedemption
{
    bool valid;
    uint wallet;
    uint copper;
}

/// The same award can reach a player again after either simulation changes workers.
struct LootAwardKey
{
    ulong token, loot;
    uint map, player;
    ubyte slot;
}

/**
 * `dmangos_loot_award.result` while a recipient's claim waits for its item to be written: the token is the
 * recipient's, but the award is not decided until the item's rows and the result commit together (`saveLootAward`).
 */
enum ubyte lootAwardClaimed = 0xff;

/**
 * How long a claim whose item was never written holds the award before the loot's node may record a refusal over
 * it (`expireLootAward`): far beyond any write a worker can still make under its lease.
 */
enum long lootAwardClaimSeconds = 600;

struct LootAwardResult
{
    bool recorded;
    ubyte error;

    /// The award is settled: stored, or refused. A recipient's claim alone is not.
    bool decided() const
    {
        return recorded && error != lootAwardClaimed;
    }

    /// The recipient took the token, but its item is not written yet.
    bool claimed() const
    {
        return recorded && error == lootAwardClaimed;
    }
}

/// An item a letter carries (a `mail_items` row).
struct MailItem
{
    uint guid;
    uint entry;
}

/// A `mail` row and its items (`mail_items`: 1.12's letter carries at most one, 2.4.3's twelve).
struct MailRecord
{
    uint id;
    ubyte messageType;     /// who sent it: 0 a player
    ubyte stationery = 41;
    uint templateId;
    uint sender;
    uint receiver;
    string subject;
    uint itemTextId;       /// the body, in `item_text`
    long expireTime;
    long deliverTime;
    uint money;
    uint cod;
    uint checked;          /// the `mail.checked` flags (read, returned, ...)
    MailItem[] items;

    /// A copy of its own (its items not shared).
    MailRecord dup() const
    {
        MailRecord copy;
        foreach (i, ref field; this.tupleof)
        {
            static if (is(typeof(field) == const(MailItem[])))
                copy.tupleof[i] = field.dup;
            else
                copy.tupleof[i] = field;
        }
        return copy;
    }
}

/// A `character_spell_cooldown` row: when a spell (and its category) are ready again, Unix time.
struct CooldownRecord
{
    uint spell;
    long spellExpires;    /// 0: no cooldown of its own
    uint category;
    long categoryExpires; /// 0: no category cooldown
    uint item;            /// the item it was cast from (its cooldown is the item's)
}

/// A `guild_rank` row.
struct GuildRankRecord
{
    uint id;
    string name;
    uint rights;
    // 2.4.3's guild bank (`guild_rank.BankMoneyPerDay`, `guild_bank_right`)
    uint bankMoneyPerDay;   /// the gold (copper) a member of it may take a day
    uint[6] tabRights;      /// each tab's rights (`GuildBankRight`)
    uint[6] tabSlotsPerDay; /// each tab's items a member of it may take a day
}

/// 2.4.3: what a guild member has taken of the guild bank today (`guild_member.Bank*`): when its day began (in
/// minutes) and what is left of it, for the gold and for each tab.
struct GuildMemberBank
{
    uint moneyDayStart, moneyLeft;
    uint[6] tabDayStart, slotsLeft;
}

/// 2.4.3: a guild bank tab (`guild_bank_tab`).
struct GuildBankTabRecord
{
    ubyte id;
    string name, icon, text;
}

/// 2.4.3: an item in a guild bank's slot (`guild_bank_item`, its `item_instance` row owned by nobody).
struct GuildBankItemRecord
{
    ubyte tab, slot;
    imported!"dmangos.world.character.inventory".ItemRecord item;
}

/// 2.4.3: a line of a guild bank's log (`guild_bank_eventlog`): a tab's items, or (tab 6) its gold.
struct GuildBankEventRecord
{
    uint logGuid;
    ubyte tab;          /// 6: the gold's log
    ubyte type;         /// `GuildBankEventType`
    uint player;        /// low guid
    uint itemOrMoney;   /// the item's entry, or the copper
    ubyte count;
    ubyte destTab;
    long time;
}

/// A `guild_member` row, with what `characters` says of the member.
struct GuildMemberRecord
{
    uint guid;
    uint rank;
    string publicNote, officerNote;
    string name;
    ubyte level, classId;
    uint zone;
    long logoutTime;
    uint account;
    GuildMemberBank bank; /// 2.4.3's
}

/// A `guild_eventlog` row (CMaNGOS's `GuildEventLogEntry`): who did what to whom, and when.
struct GuildEventRecord
{
    uint logGuid;   /// its place in the guild's ring of rows (1 to 99, then 0)
    ubyte type;     /// `GuildEventLogType`
    uint player1;   /// who did it (low guid)
    uint player2;   /// to whom (0: nobody)
    ubyte newRank;  /// a promotion's or demotion's new rank
    long time;      /// Unix time
}

/// A `guild` row with its ranks and members.
struct GuildRecord
{
    uint id;
    string name;
    uint leader;
    uint[5] emblem; /// style, colour, border style, border colour, background colour
    string info, motd;
    long created;
    GuildRankRecord[] ranks;
    GuildMemberRecord[] members;
    GuildEventRecord[] events; /// its event log, the oldest first (the newest 100)
    // 2.4.3's guild bank
    ulong bankMoney;                    /// `guild.BankMoney`
    GuildBankTabRecord[] bankTabs;      /// the tabs bought, in order
    GuildBankEventRecord[] bankEvents;  /// its log, the oldest first
    GuildBankItemRecord[] bankItems;    /// the items in its tabs
}

/// A `petition` (a guild charter, or 2.4.3's arena team charter) and its `petition_sign`s.
struct PetitionRecord
{
    uint petition; /// the charter item's guid
    uint owner;
    string name;
    uint[] signers;
    uint type = guildPetitionType; /// 2.4.3's `petition.type`: a guild's, or the arena team's size (2, 3, 5)
}

/// The `petition.type` of a guild charter (CMaNGOS-tbc's 9; 1.12 has only these).
enum uint guildPetitionType = 9;

/// 2.4.3: an `arena_team_member` of an arena team, with its name and class (`characters`).
struct ArenaTeamMemberRecord
{
    uint guid;
    uint gamesWeek, winsWeek, gamesSeason, winsSeason;
    uint personalRating;
    string name;
    ubyte classId;
}

/**
 * 2.4.3: a rated arena match's result for one team, written by the match's node to the team's realm
 * (`dmangos_arena_result`) and applied there once (`WorldDatabase.markArenaResultApplied`).
 */
struct ArenaResultRecord
{
    uint realm, match;    /// the realm of the match's node, and its copy
    uint team;
    bool won;
    int change;           /// the team's rating's
    uint opponentRating;  /// the other team's, before the match (each player's own rating moves against it)
    uint[] players;       /// the team's players who fought (low guids)
}

/**
 * 2.4.3: a player who left a rated arena match's invitation (declined it, let it run out, logged out). Written by the
 * queue to the team's realm (`dmangos_arena_forfeit`) and applied there once: the player's own rating lost against
 * the other team's, and a game counted; the team's own rating stays (CMaNGOS-tbc and TrinityCore 3.3.5
 * `BattleGroundQueue::RemovePlayer`, `ArenaTeam::MemberLost`).
 */
struct ArenaForfeitRecord
{
    uint realm, match;    /// the realm of the queue's match, and its copy
    uint team;
    uint player;          /// low guid
    uint opponentRating;  /// the other team's
}

/// 2.4.3: an `arena_team`, its `arena_team_stats` and its members.
struct ArenaTeamRecord
{
    uint id;
    string name;
    uint captain;    /// low guid
    ubyte type;      /// 2, 3 or 5
    uint[5] emblem;  /// background colour, emblem style, emblem colour, border style, border colour
    uint rating;
    uint gamesWeek, winsWeek, gamesSeason, winsSeason;
    uint rank;
    ArenaTeamMemberRecord[] members;
}

/// A `character_social` row of a player: another character, and whether it is a friend or ignored.
struct SocialRow
{
    uint other;
    ubyte flags; /// `SocialFlag` bits
    string note; /// 2.4.3's note on a friend
}

/// A `character_pet` row with its `pet_spell` rows.
struct PetRecord
{
    uint id;                  /// the pet number
    uint entry;
    uint owner;
    uint modelId;
    uint createdBySpell;
    ubyte type;               /// `PetType`
    uint level = 1;
    uint exp;
    ubyte reactState;
    int loyaltyPoints;
    uint loyalty;
    uint xpForNextLoyalty;
    int trainingPoints;
    string name = "Pet";
    bool renamed;
    uint slot;                /// a `PetSlot`: 0 out with its owner, 1 and 2 stabled, 100 not in a slot
    uint health;
    uint mana;
    uint happiness;
    long saveTime;
    string actionBar;         /// `abdata`: type and action of each of the ten buttons
    string teachSpells;       /// `teachspelldata`
    uint resetCost;           /// `resettalents_cost`: what its last untraining cost
    long resetTime;           /// `resettalents_time`: when (Unix time)
    PetSpellRecord[] spells;
}

/// A `pet_spell` row: a spell the pet knows, and its autocast state (an `ActiveState`).
struct PetSpellRecord
{
    uint spell;
    ubyte active;
}

/// A `character_aura` row.
struct AuraRecord
{
    ulong caster;
    uint spell;
    uint stacks = 1;
    int[3] amount;       /// `basepointsN`: the effects' amounts
    int[3] periodTimer;  /// `periodictimeN`: until each next tick
    int maxDuration;
    int remaining;       /// `remaintime`: -1 until cancelled
    uint effectMask;     /// `effIndexMask`
    uint charges;        /// Remaining proc charges. Older rows have zero.
}

/// An `instance` row.
struct InstanceRecord
{
    uint id;
    uint map;
    long resetTime; /// Unix time; 0 for a dungeon that resets when it has been empty a while
    string data;    /// its dungeon script's state (docs/SCRIPTING.md); empty if none
    ubyte difficulty; /// 2.4.3's `instance.difficulty`: 1 for a heroic copy
}

/// A `character_instance` or `group_instance` row.
struct InstanceBindRecord
{
    bool group;     /// `group_instance` (`owner` the group's leader); else `character_instance`
    uint owner;
    uint instance;
    bool permanent;
}

/// A `creature_respawn` or `gameobject_respawn` row of an instance.
struct InstanceRespawnRecord
{
    bool gameObject;
    uint spawnGuid;
    uint instance;
    long until;
}

/// The only selected placement of a single-choice world creature pool and when it may roll again.
struct CreaturePoolState
{
    uint spawn;
    long due;
    ulong revision;
}

struct GameObjectPoolPlacement
{
    uint spawn;
    long due;
}

/// Every selected placement in one outdoor object pool, including any waiting to respawn.
struct GameObjectPoolState
{
    ulong revision;
    GameObjectPoolPlacement[] placements;
}

/// The rolled contents and expiry of one scripted reward chest in a lockout.
struct InstanceChestRecord
{
    uint instance, spawn;
    long expiresAt;
    string loot;
}

/// An unexpired creature corpse and its original loot. Instance zero means an outdoor spawn.
struct InstanceCorpseRecord
{
    uint instance, spawn;
    long expiresAt;
    string state;
}

/// One living creature's rolled pockets, or the deadline when its emptied pockets refill.
struct PickpocketRecord
{
    uint instance, spawn;
    long restockAt;
    string loot;
}

/// A live quest escort or follower and the temporary creatures it owns in its region.
struct QuestActorCheckpoint
{
    uint map;
    ulong actor, home, player;
    long savedAt;
    string state;
}

/// A living native creature in a specific copy of a dungeon or raid.
struct DungeonFightCheckpoint
{
    uint spawn;
    string state;
}

/// The next unclaimed step of a delayed script on an outdoor region.
struct OutdoorScriptCheckpoint
{
    ushort origin;
    ulong sequence;
    uint map, cursor;
    ulong home;
    string state;
    bool waitingForSummons;
}

/// A database-script variable shared by the workers of an outdoor map in one realm.
struct OutdoorWorldState
{
    uint map, id;
    int value;
}

enum OutdoorSummonKind : ubyte { creature, gameObject, openable, scriptedObject, scriptedDespawn, relay, staticDespawn }

/// A durable summon routed by destination cell, with a receipt after the actor commits.
struct OutdoorSummonRequest
{
    ushort origin;
    ulong sequence;
    uint cursor, ordinal, map;
    ulong home;
    string state;
    ulong actor;
    QuestActorCheckpoint checkpoint;
    OutdoorSummonKind kind;

    bool sameRequest(const ref OutdoorSummonRequest other) const
    {
        return origin == other.origin && sequence == other.sequence && cursor == other.cursor && ordinal == other.ordinal;
    }
}

/// Quest rows advanced by one durable outdoor script step.
struct OutdoorQuestUpdate
{
    uint player;
    const(QuestStatus)[] quests;
}

/// A gateway player's latest summon request, including a consumed request's sequence.
struct PartySummonCheckpoint
{
    ulong sequence;
    string state;
}

/// A `character_honor_cp` row: honor from a kill or another source, on a day.
struct HonorPointRecord
{
    ubyte victimType;  /// the victim's `TypeId` (3 a creature, 4 a player; 0 no victim)
    uint victim;       /// a player's guid, a creature's entry
    float honor = 0;
    uint date;         /// `(year - 1900) << 16 | day of the year`, as the honor tables count days
    ubyte type;        /// 1 honorable, 2 dishonorable
}

/// The honor columns of `characters`.
struct HonorColumns
{
    uint highestRank;       /// `honor_highest_rank`
    uint standing;          /// `honor_standing`: last week's place
    float storedRating = 0; /// `stored_honor_rating`: the rank points
    int storedDishonorableKills;
    int storedHonorableKills;
    uint honorCurrency;     /// 2.4.3's `honor_currency`: honor points to spend (sql/tbc-characters.sql)
    uint arenaCurrency;     /// 2.4.3's `arena_currency`
    ulong knownTitles;      /// 2.4.3's `known_titles`: a bit each (`CharTitles.dbc`'s bit index)
    uint chosenTitle;       /// 2.4.3's `chosen_title`: the bit index of the title shown, 0 for none
    ulong[2] moreTitles;    /// 3.3.5a's `known_titles_2`, `known_titles_3`: bits 64 to 191
    /// 3.3.5a's `bonus_battle_win_day`: the honor day of its last Random Battleground or Call to Arms win (patch
    /// 3.3.3: the day's first is worth more)
    uint bonusWinDay;
}

/**
 * `BGData`, as `character_battleground_data` keeps it: the battleground copy a player is in (0: none),
 * its team there, and where it came from (where it goes back to).
 */
struct BattlegroundData
{
    uint instance;
    ubyte type;     /// a `BattlegroundType`
    ubyte team;     /// 0 the Alliance, 1 the Horde
    uint joinMap;
    float joinX = 0, joinY = 0, joinZ = 0, joinO = 0;
}

/// A `pvpstats_battlegrounds` row: a battle over (`winner` as the scoreboard says it: 0 the Horde, 1 the Alliance,
/// 2 nobody; `bracket` the bracket's lowest level / 10; `type` the `BattlegroundType`); its id is the table's own.
struct PvpStatsBattleground
{
    ubyte winner;
    ubyte bracket;
    ubyte type;
}

/// A `pvpstats_players` row: one player's score in it (`attr` the battleground's own columns, the first five).
struct PvpStatsPlayer
{
    uint guid;
    uint killingBlows, deaths, honorableKills, bonusHonor;
    uint[5] attr;
}

struct BattlegroundReputation
{
    uint faction;
    int amount;
}

/// Earned when the result becomes durable. The key is scoped to the recipient's home database.
struct BattlegroundReward
{
    uint realm, match, player;
    uint markSpell, honor, honorDay;
    BattlegroundReputation[] reputation;
}

/**
 * A reward an objective gives during a match (a flag captured, a tower or a mine taken, a captain slain): written with
 * the match checkpoint that records the objective (`WorldDatabase.saveBattlegroundCheckpoint`), and paid once
 * (`payBattlegroundEventReward`), to a player online or, crash-offline, when it returns. `event` is unique within the
 * match: the checkpoint's revision and the reward's place in it.
 */
struct BattlegroundEventReward
{
    BattlegroundReward reward; /// its honor and reputation (no mark)
    ulong event;
    uint castSpell;            /// a quest's credit cast on the player (`Battleground.castOnTeam`), or 0
    uint killCredit;           /// a quest's kill credit (`Battleground.killCreditToTeam`), or 0
}

/// The prepared writes for one reward. These are applied together with its receipt.
struct BattlegroundPayment
{
    uint money, playerBytes;
    ItemChange[] inventory;
    ItemRecord mailedItem;
    MailRecord mail;
    ReputationRecord[] reputation;
    QuestStatus[] quests; /// the quest log's changed rows, with a quest credit the reward gave
}

/// What `loadHonor` gives.
struct HonorRecord
{
    HonorColumns columns;
    HonorPointRecord[] points;
}

/**
 * A write that replaces everything an earlier call of the method with the same key wrote (the key: its
 * first argument, or that argument's `guid`), so a queued earlier one need not be written
 * (`dmangos.world.core.writebehind`).
 */
struct Replaces
{
}

/**
 * On a write of one character's own state (its progress, auras, spells, inventory): the character it is, as an
 * expression over the method's parameters (`"player"`, `"progress.guid"`). The writer carries it out only while
 * the character is its stream's (`WriteLedger.writesFor`, in the write's transaction): a node that lost the
 * character, or the replay of its log after another node took the character, writes none of it (docs/CLUSTER.md,
 * "Characters fenced in the database"). Writes a node makes for a character it does not play (loot awarded to a
 * member elsewhere, mail) are not marked.
 */
struct OwnedBy
{
    string character;
}

/// A database method that returns or fills in data without changing durable game state.
struct DatabaseRead
{
}

/// A write that returns a value and must still respect the node's write lease.
struct DatabaseWrite
{
}

/**
 * How a write of `WorldDatabase` is carried out behind the game loop (`dmangos.world.core.writebehind`): queued, written
 * later by the writer's thread in the order made (`Queued`), or carried out at once, after the queue (`Immediate`).
 * Every method but a `DatabaseRead` says which: a signature change cannot move a write between the two unseen. A
 * `Queued` one must be queueable (it returns nothing, its arguments plain data passed in: `canQueue`); the build
 * fails otherwise.
 */
struct Queued
{
}

/// ditto
struct Immediate
{
}

/**
 * Where the writer behind the game loop (`dmangos.world.core.writebehind`) records which of its writes the
 * database has, so that writing its log again after a crash skips them: the table `dmangos_write_applied`
 * in the characters database, one row per stream of writes (a server, or a node of a cluster), holding the
 * number of the newest write carried out. The row is updated in the transaction of the write itself, so
 * the two are committed together or not at all.
 *
 * Statements a write makes on the login or world database are not in that transaction: they may be made
 * twice after a crash, and are written so that this does no harm.
 */
interface WriteLedger
{
    /// Readies the rows the writes rely on (its tables are the characters database's migrations). Throws if it cannot.
    void prepareLedger();

    /// The number of the newest write of `stream` carried out (0: none).
    ulong appliedUpTo(uint stream);

    /**
     * Runs `work` (one write) and records write `seq` of `stream` as carried out, in one transaction.
     * `beforeCommit` runs last in that transaction, just before its commit: if it throws, the transaction
     * is rolled back (nothing of the write is in the database) and the exception goes on to the caller.
     *
     * A write `seq` the stream has already carried out is not carried out again: the connection runs a transaction
     * again whole when it loses the reply to its `COMMIT` (`MySqlConnection.transaction`), which the server may
     * have committed. The stream's number is read, and locked, in the same transaction.
     */
    void applying(uint stream, ulong seq, scope void delegate() work, scope void delegate() beforeCommit);

    /**
     * In `applying`'s work: whether `stream` may write `character`'s own state, the character being its, or no
     * stream's yet (`WorldDatabase.claimCharacter`). Holds the claim until the transaction ends, so that another
     * stream's claim waits for it.
     */
    bool writesFor(uint stream, uint character);
}

/// A `gm_tickets` row: a player's request for help.
struct TicketRecord
{
    uint id;
    uint player;      /// `author_guid`
    string name;      /// `author_name`
    uint level;
    uint map;
    float x = 0, y = 0, z = 0;
    string text;
    long created;     /// Unix time
    bool closed;      /// removed by a GM or the player (`state` 1); kept until deleted permanently
}

/// What `loadInstances` reads.
struct InstanceRecords
{
    InstanceRecord[] instances;
    InstanceBindRecord[] binds;
    InstanceRespawnRecord[] respawns;
    InstanceChestRecord[] chests;
    InstanceCorpseRecord[] corpses;
    BindExtensionRecord[] extensions;
    TitanRuneRecord[] titanRunes;
}

/// 3.3.5a: a `dmangos_titan_rune` row: the Titan Rune protocol begun in a heroic dungeon's copy
/// (`dmangos.world.instances.titanrunes`), with the health and damage it gave, so a restart or another node keeps it.
struct TitanRuneRecord
{
    uint instance;
    ubyte level;  /// 1 Alpha, 2 Beta
    uint health;  /// the creatures' health, in percent more
    uint damage;  /// ... and their damage
}

/// 3.3.5a: a `dmangos_instance_extend` row: a character's saved instance ID extended (1) or expired (2) (patch 3.2.0).
struct BindExtensionRecord
{
    uint guid;
    uint instance;
    ubyte state;
}

interface WorldDatabase
{
    /// The account named `username`, or null.
    @DatabaseRead Nullable!WorldAccount findAccount(string username);

    @DatabaseRead GmAccess gmAccessFor(uint accountId);
    @Immediate @DatabaseWrite bool changeGmRole(uint accountId, string role, bool grant);

    /// Whether the account or the address has a ban in force.
    @DatabaseRead bool isBanned(uint accountId, string ip);

    /// Logs the connection in `account_logons`, with the world server as its source.
    @Queued void recordLogon(uint accountId, string ip);

    /// The account's characters on this realm, by guid.
    @DatabaseRead CharacterRecord[] characters(uint accountId);

    // --- character creation and deletion ---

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

    /// Characters on every realm, from `realmcharacters`.
    @DatabaseRead uint accountCharacterTotal(uint accountId);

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

    /// Whether the account has its `character_tutorial` row.
    @DatabaseRead bool hasTutorialData(uint accountId);

    /// Replays character creation from older write logs.
    @Queued void saveNewCharacter(const ref NewCharacter character, bool insertTutorialData);

    /// Sets `realmcharacters.numchars` for this realm.
    @Queued void setRealmCharacterCount(uint accountId, uint realmId, uint count);

    /// The account, name and level of a character, or null.
    @DatabaseRead Nullable!CharacterOwner characterOwner(uint guid);

    /// Whether the character leads a guild.
    @DatabaseRead bool isGuildLeader(uint guid);

    /// Deletes (or unlinks) a character and everything that belongs to it.
    @Immediate void deleteCharacter(uint guid, uint accountId, DeleteOptions options, uint delegate() nextMailId);

    // --- entering and leaving the world ---

    /// Everything logging in reads about a character, or null if there is no such character.
    @DatabaseRead Nullable!CharacterData loadCharacter(uint guid);

    /// Stores the home a character without one gets.
    @Queued void insertHomeBind(uint guid, const HomeBind bind);

    /// The hearthstone's new place.
    @Queued void updateHomeBind(uint guid, const HomeBind bind);

    /// Marks a character (and its account, on this realm) as online or offline.
    @Queued void setOnline(uint guid, uint accountId, bool online, uint realmId);

    /**
     * The character `guid` is played by the node writing as `stream` from now on (`OwnedBy`): queued, so it is
     * written before that node's saves of it and after the earlier owner's (which settled them before the handoff).
     */
    @Queued void claimCharacter(uint guid, uint stream);

    /// At start-up: marks every character and account of this realm as offline.
    @Queued void markAllOffline(uint realmId);

    /**
     * ditto, for a cluster's node, as others may have players on already: those this node, writing as `stream`, played
     * last (`claimCharacter`), or the server alone before the realm was a cluster (stream `realmId << 16`).
     */
    @Queued void markOfflineOf(uint stream, uint realmId);

    /// Saves where a character is and what changed while it played.
    @Queued @OwnedBy("progress.guid") @Replaces void saveProgress(const ref CharacterProgress progress);

    /// Sets (or, with action 0, clears) an action bar button.
    @Queued @OwnedBy("guid") void setActionButton(uint guid, ubyte button, uint action, ubyte type);

    /// Saves the account's tutorial flags.
    @Queued void saveTutorials(uint accountId, const uint[tutorialFields] tutorials);

    /// A player's corpse (its row replaces any earlier one).
    @Queued void saveCorpse(const ref CorpseRecord corpse);

    /// The player's corpse is gone.
    @Queued void deleteCorpse(uint player);

    /// The player's corpse, if it has one.
    @DatabaseRead Nullable!CorpseRecord loadCorpse(uint player);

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

    /// The player's auras, replacing those saved before.
    @Queued @OwnedBy("player") @Replaces void saveAuras(uint player, const(AuraRecord)[] auras);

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

    /// `character_social`: the player's friends and ignored players.
    @DatabaseRead SocialRow[] loadSocial(uint player);
    /// ditto: one row, written (flags 0: deleted)
    @Queued void saveSocial(uint player, uint other, ubyte flags);
    /// ditto: 2.4.3's note on a friend (`other`'s row kept, its flags too)
    @Queued void saveSocialNote(uint player, uint other, string note);
    /// Whether `player` ignores `other`.
    @DatabaseRead bool isIgnoring(uint player, uint other);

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

    /// `character_pet` and `pet_spell`: every pet of `owner`, in id order.
    @DatabaseRead PetRecord[] loadPets(uint owner);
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
    /// `dmangos_item_look`: the looks `player` gave its items, each an item's guid and the entry it shows.
    @DatabaseRead uint[2][] loadItemLooks(uint player);
    /// ditto: one item's (0: its own again)
    @Queued @OwnedBy("player") void saveItemLook(uint player, uint item, uint entry);
    /// `dmangos_legacy`: the Legacy Challenges and boss kills of `account` (`dmangos.world.character.legacy`), on a
    /// Hardcore realm (`hardcoreOnly`) the ones earned on Hardcore alone.
    @DatabaseRead uint[] loadLegacy(uint account, bool hardcoreOnly);
    /// ditto: one more, earned by `player`
    @Queued @OwnedBy("player") void saveLegacy(uint player, uint account, uint id, bool hardcore);
    /// `dmangos_talent_group`: 3.3.5a's dual specialization of `player` (`Talents.groupsState`; null: one group).
    @DatabaseRead string loadTalentGroups(uint player);
    /// ditto
    @Queued @OwnedBy("player") @Replaces void saveTalentGroups(uint player, string state);
    /// `dmangos_item_refund`: 3.3.5a's refundable item `item`'s purchase (`ItemRefundRecord.init`: not refundable).
    @DatabaseRead ItemRefundRecord loadItemRefund(uint item);
    /// ditto, bought by `player`
    @Queued @OwnedBy("player") void saveItemRefund(uint player, uint item, uint money, uint extendedCost, uint played);
    /// ditto, no longer refundable
    @Queued @OwnedBy("player") void deleteItemRefund(uint player, uint item);
    /// `dmangos_achievement`, `dmangos_achievement_progress`: 3.3.5a's achievements of `player`, and its criteria.
    @DatabaseRead AchievementRecords loadAchievements(uint player);
    /// ditto: one earned
    @Queued @OwnedBy("player") void saveAchievement(uint player, uint achievement, uint date);
    /// ditto: a criterion's progress
    @Queued @OwnedBy("player") void saveCriterion(uint player, uint criteria, ulong counter, uint date);
    @DatabaseRead string loadPlayerSummons(uint player);
    @Queued @Replaces void savePlayerSummons(uint player, string state);
    /// Update position and active effects atomically when they describe the same transition.
    @Queued @OwnedBy("progress.guid") void savePlayerRecovery(const ref CharacterProgress progress, string state);
    /// `dmangos_gm_session`: a gateway login's GM toggles, for its recovery after a crash (hex; empty: none).
    @DatabaseRead string loadGmSession(uint player);
    /// ditto; empty deletes the row
    @Queued @Replaces void saveGmSession(uint player, string state);
    @DatabaseRead PartySummonCheckpoint loadPartySummonOffer(uint player);
    @Immediate @DatabaseWrite bool publishPartySummonOffer(uint player, ulong sequence, string state);
    @Immediate @DatabaseWrite bool consumePartySummonOffer(uint player, ulong sequence);
    @Queued void deletePartySummonOffer(uint player);
    /// A pet's row and spells, written whole.
    @Queued void savePet(const ref PetRecord pet);
    /// A pet moved to another slot.
    @Queued void setPetSlot(uint owner, uint pet, uint slot);
    /// A pet gone for good (abandoned): its row, spells, auras and cooldowns.
    @Queued void deletePet(uint owner, uint pet);
    /// `characters.stable_slots`: how many stable slots the player bought.
    @DatabaseRead uint loadStableSlots(uint player);
    /// ditto
    @Queued void saveStableSlots(uint player, uint slots);

    /// The player's saved auras.
    @DatabaseRead AuraRecord[] loadAuras(uint player);

    /// The player's reputation: these factions' rows replaced.
    @Queued @OwnedBy("player") void saveReputation(uint player, const(ReputationRecord)[] rows);

    /// The player's `character_reputation` rows.
    @DatabaseRead ReputationRecord[] loadReputation(uint player);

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

    // --- the honor week (`dmangos.world.combat.honorweek`) ---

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

    /// The quests that changed (a status of none, never rewarded, deletes the row).
    @Queued @OwnedBy("player") void saveQuestStatus(uint player, const(QuestStatus)[] quests);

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

    /// A character's race and account; [0, 0] if it does not exist.
    @DatabaseRead uint[2] characterRaceAccount(uint guid);

    /// Every creature that is dead now: spawn guid -> when it comes back (Unix time).
    @DatabaseRead long[uint] loadCreatureRespawns();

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

    /// A used-up game object comes back at `respawnTime` (0: it is back).
    @Queued void saveGameObjectRespawn(uint spawnGuid, long respawnTime);

    /// Every game object used up now: spawn guid -> when it comes back (Unix time).
    @DatabaseRead long[uint] loadGameObjectRespawns();

    /// The dungeon instances that exist (`instance`), their binds and what is dead or used up in them.
    @DatabaseRead InstanceRecords loadInstances();

    /// An instance made (`instance`): its map, and (a raid's) when it resets (Unix time; 0: when empty).
    @Queued void saveInstance(uint id, uint map, long resetTime, ubyte difficulty);

    /// 2.4.3: the dungeon difficulty the player chose (`characters.dungeon_difficulty`: 0 normal, 1 heroic).
    @DatabaseRead ubyte loadDungeonDifficulty(uint player);

    /// ditto, chosen
    @Queued @OwnedBy("player") void saveDungeonDifficulty(uint player, ubyte difficulty);

    /// 3.3.5a: the raid difficulty the player chose (`characters.raid_difficulty`: 0 ten players, 1 twenty-five).
    @DatabaseRead ubyte loadRaidDifficulty(uint player);

    /// ditto, chosen
    @Queued @OwnedBy("player") void saveRaidDifficulty(uint player, ubyte difficulty);

    /// An instance reset: its row, binds and respawn rows go.
    @Queued void deleteInstance(uint id);

    /// `instance.data`: its dungeon script's state.
    @Queued void saveInstanceData(uint id, string data);

    /// 3.3.5a: the Titan Rune protocol begun in a copy (`deleteInstance` removes it with the copy).
    @Queued void saveTitanRune(const TitanRuneRecord rune);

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
    @DatabaseRead QuestActorCheckpoint[] loadQuestActors(uint realm);
    @Queued void saveQuestActor(uint realm, const QuestActorCheckpoint actor);
    @Queued void deleteQuestActor(uint realm, ulong actor);
    @DatabaseRead DungeonFightCheckpoint[] loadDungeonFights(uint instance);
    @Queued void saveDungeonFight(uint instance, const DungeonFightCheckpoint fight);
    @Queued void deleteDungeonFight(uint instance, uint spawn);
    @DatabaseRead OutdoorScriptCheckpoint[] loadOutdoorScripts(uint realm);
    @Immediate @DatabaseWrite bool beginOutdoorScript(uint realm, const ref OutdoorScriptCheckpoint script);
    @Immediate @DatabaseWrite bool advanceOutdoorScript(uint realm, ushort origin, ulong sequence, uint cursor, bool finished,
        const(OutdoorQuestUpdate)[] updates = null, const(QuestActorCheckpoint)[] summons = null,
        const(OutdoorScriptCheckpoint)[] relays = null, const(OutdoorSummonRequest)[] forwards = null,
        const(OutdoorWorldState)[] worldStates = null, const(ScriptQuestCredit)[] credits = null);
    @Immediate @DatabaseWrite bool enqueueScriptQuestCredit(uint realm, const ref ScriptQuestCredit credit);
    @DatabaseRead ScriptQuestCredit[] pendingScriptQuestCredits(uint realm);
    @Immediate @DatabaseWrite bool consumeScriptQuestCredit(uint realm, const ref ScriptQuestCredit credit, const(QuestStatus)[] quests);
    /// Reserve a disjoint range above both the previous reservation and the supplied floor.
    @Immediate @DatabaseWrite ulong reserveGameplaySequences(uint realm, ushort node, ulong floor, uint count);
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

    /// The map of instance `id`; uint.max if there is no such instance.
    @DatabaseRead uint instanceMapOf(uint id);

    /// A character's binds as saved (`character_instance`): map -> instance.
    @DatabaseRead uint[uint] instanceBindsOf(uint player);

    /// `character_instance` (`group` false, `owner` a character) or `group_instance` (`owner` a leader).
    @Queued void saveInstanceBind(bool group, uint owner, uint instance, bool permanent);

    /// Realm-wide rolling instance history, kept in the realm's shared character database.
    @DatabaseRead bool instanceLimitReached(uint account, uint instance, long now);
    @Immediate @DatabaseWrite bool admitInstance(uint account, uint instance, long now);

    /// A saved `creature` spawn, with its ID allocated by the world database.
    @Immediate @DatabaseWrite uint createCreatureSpawn(const ref CreatureSpawn spawn);

    /// The first counter in a new reserved block of temporary object IDs, or null if fenced.
    @Immediate @DatabaseWrite Nullable!ulong reserveTemporaryCounters(uint realm, uint count);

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

    /// A creature's quest a GM added or removed: `creature_questrelation` (`start`) or `creature_involvedrelation`.
    @Queued void insertQuestRelation(bool start, uint entry, uint quest);
    /// ditto
    @Queued void deleteQuestRelation(bool start, uint entry, uint quest);

    /// A creature template's scale a GM fixed (`creature_template.Scale`).
    @Queued void updateCreatureScale(uint entry, float scale);

    @Immediate @DatabaseWrite bool insertTrainerLesson(uint entry, uint spell, uint cost, ubyte requiredLevel);
    @DatabaseRead imported!"dmangos.world.creatures.npcdata".TrainerSpell[] loadTrainerLessons(uint entry,
        const SpellData spells);
    @DatabaseRead imported!"dmangos.world.character.quests".QuestData loadQuestCatalog();
    @Immediate @DatabaseWrite imported!"dmangos.world.character.quests".QuestData reloadQuestCatalog();

    /// A vendor's ware a GM added (`npc_vendor`: unlimited, in `slot`) or removed.
    @Queued void insertVendorItem(uint entry, uint item);
    /// ditto
    @Queued void deleteVendorItem(uint entry, uint item);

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

    /// Name, race, gender and class of a character, or null.
    @DatabaseRead Nullable!NameInfo nameInfo(uint guid);

    /// Every group with its members.
    @DatabaseRead GroupRecord[] loadGroups();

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

    // --- what GM commands change ---

    /// `account.mutetime`: chat is off until `until` (Unix time); 0 lifts it.
    @Queued void setMuteTime(uint accountId, long until);

    /// The guid of the character called `name`, or 0.
    @DatabaseRead uint characterGuid(string name);

    @DatabaseRead GmNameReview[] gmNamesToReview();
    @Immediate @DatabaseWrite bool gmMarkNameForChange(uint guid, string name);

    /// Replays a rename from older write logs.
    @Queued void renameCharacter(uint guid, string newName);

    /// A guild's name in the database (`.guild rename`: what the next start loads).
    @Queued void renameGuild(uint guildId, string name);

    /// Sets flags in an offline character's `at_login` (a rename asked for: `.character forcerename`).
    @Queued void addAtLoginFlags(uint guid, uint flags);

    /// Moves a character that is not online (`.summon` of an offline player).
    @Queued void moveOfflineCharacter(uint guid, uint map, float x, float y, float z, uint zone);

    /// A bug report or suggestion from a client (`bugreport`).
    @Queued void saveBugReport(string type, string content);

    /// A wrapped item's own entry and flags (`character_gifts`): kept, read back (found: true), and dropped.
    @Queued void saveGift(uint owner, uint item, uint entry, uint flags);
    /// ditto
    @DatabaseRead bool loadGift(uint item, out uint entry, out uint flags);
    /// ditto
    @Queued void deleteGift(uint item);

    /// The raids' next resets (`instance_reset`: Unix time, by map); and one's change.
    @DatabaseRead long[uint] loadRaidResets();
    /// ditto
    @Queued void saveRaidReset(uint map, long time);

    /// A pet's auras that last (`pet_aura`), all of them (the old rows go); and those saved.
    @Queued void savePetAuras(uint pet, const(AuraRecord)[] auras);
    /// ditto
    @DatabaseRead AuraRecord[] loadPetAuras(uint pet);

    /// A pet's cooldowns still running (`pet_spell_cooldown`: spell, Unix time ready), all of them; and those saved.
    @Queued void savePetCooldowns(uint pet, const(ulong[2])[] cooldowns);
    /// ditto
    @DatabaseRead ulong[2][] loadPetCooldowns(uint pet);

    /// The game events on when last looked (`game_event_status`), and one's change.
    @DatabaseRead ushort[] gameEventStatus();
    /// ditto
    @Queued void setGameEventStatus(ushort event, bool on);

    /// The characters of races in `raceMask` (and, `quest` not 0, rewarded for it): a game event's letters' receivers.
    @DatabaseRead uint[] charactersFor(uint raceMask, uint quest);

    /// A server-wide state's saved text (`world_state`, by its id: 1 the war effort), empty if none; and its change.
    @DatabaseRead string worldState(uint id);
    /// ditto
    @Queued @Replaces void saveWorldState(uint id, string data);

    /// The client's saved settings of `type` (macros, key bindings, ...): the account's (`account_data`) or,
    /// `perCharacter`, the character's (`character_account_data`); `owner` the account or character.
    @Queued void saveAccountData(bool perCharacter, uint owner, uint type, long time, const(ubyte)[] data);
    @DatabaseRead const(ubyte)[] accountData(bool perCharacter, uint owner, uint type); /// ditto
    /// When each type of the client's saved settings was saved (Unix time; 0: none), the account's or the
    /// character's (3.3.5a's `SMSG_ACCOUNT_DATA_TIMES`).
    @DatabaseRead uint[8] accountDataTimes(bool perCharacter, uint owner);

    /// 3.3.5a's calendar (`dmangos.world.character.calendarstore`): the events `player` made or is invited to and
    /// those of its `guild` (0: none), each with the player's own invitation only.
    @DatabaseRead CalendarEventRecord[] calendarEvents(uint player, uint guild);
    /// ditto: one event with all its invitations; its id 0 if there is none
    @DatabaseRead CalendarEventRecord calendarEvent(uint id);
    /// The level a character was last saved at; 0 if there is none.
    @DatabaseRead ubyte characterLevel(uint guid);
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

    /// GM tickets (`gm_tickets`): every ticket, the open ones only (`closed` too with `all`).
    @DatabaseRead TicketRecord[] tickets(bool all);
    /// A new ticket; returns its id.
    @Immediate @DatabaseWrite uint addTicket(TicketRecord ticket);
    /// A ticket's text changed, at `now`.
    @Queued void updateTicketText(uint id, string text, long now);
    /// A ticket removed (closed, kept); or deleted for good.
    @Queued void closeTicket(uint id);
    @Queued void deleteTicket(uint id); /// ditto

    /// One spell learned, or changed (a higher rank made it inactive).
    @Queued @OwnedBy("guid") void saveSpell(uint guid, uint spell, bool active, bool disabled);

    /// A spell forgotten: its row is deleted.
    @Queued @OwnedBy("guid") void deleteSpell(uint guid, uint spell);

    /// One skill's value and maximum; a `max` of 0 removes it.
    @Queued @OwnedBy("guid") void saveSkill(uint guid, uint skill, uint value, uint max);

    /**
     * Inventory changes with the money and `playerBytes2` (the bank bag slots bought) that
     * paid for them, in one transaction: each item's `character_inventory` and
     * `item_instance` rows written or deleted.
     */
    @Queued @OwnedBy("owner") void saveInventory(uint owner, uint money, uint playerBytes2, const(ItemChange)[] changes);

    /// Commits both sides of a trade. A repeated token is the same settlement.
    @Immediate @DatabaseWrite bool settleTrade(string token, const ref InventorySettlement first,
        const ref InventorySettlement second, scope bool delegate() canWrite);

    /// Commits the deposit, inventory changes, loose item and listing together.
    @Immediate @DatabaseWrite bool settleAuctionListing(string token, const ref InventorySettlement seller,
        const ref ItemRecord item, const ref AuctionRecord auction, scope bool delegate() canWrite);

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
    /// A game master's change of a `creature` row (where, its respawn times, its wandering, its movement): false if
    /// it is not saved; replicated (`creatureSpawn`).
    @Immediate @DatabaseWrite bool updateCreatureSpawn(const ref CreatureSpawn spawn);

    /// Last durable service state for this realm. The revision fences subsequent writes.
    @DatabaseRead ServiceCheckpoint loadServiceCheckpoint(ServiceKind kind, uint realm);
    @Immediate @DatabaseWrite bool saveServiceCheckpoint(ServiceKind kind, uint realm, const ref ServiceCheckpoint checkpoint);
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

/// The world tables `.lookup` searches.
enum LookupTable
{
    quest,
    creature,
    gameObject,
    spell,
}

/// One `.lookup` match.
struct LookupResult
{
    uint id;
    string name;
}
