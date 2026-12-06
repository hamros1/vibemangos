/**
 * What the world server reads and writes in the login (`realmd`) and
 * `characters` databases, which have the CMaNGOS-classic schema.
 *
 * `MySqlWorldDatabase` runs the statements on MySQL.
 * `MemoryWorldDatabase` stands in for it in tests.
 */
module dmangos.world.data.database;

import dmangos.cluster.protocol : ScriptQuestCredit;
import dmangos.world.combat.honorweek : HonorWeekEntry;
import dmangos.cluster.services : ServiceKind;
import std.typecons : Nullable, nullable;

import dmangos.crypto.srp6 : sessionKeyLength;
import dmangos.mysql : DatabaseException, MySqlConnection;
import dmangos.world.gm.access : GmAccess;
import dmangos.auth.accounts : canonicalAccountName, decodeBigNumberHex;
import dmangos.world.character.store : CharacterOwner, CharacterStatements, DeleteOptions, EquipmentSetRecord,
    GuidCounters, ItemRefundRecord, NameInfo;
import dmangos.world.character.store : AchievementRecords;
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
    /// Makes the ledger's table if it is missing. Throws if it cannot.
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
    /**
     * Claims `name` for character `guid` in one statement: false if another character has it. A name checked with
     * `nameTaken` may be taken by another node, or another session here, before its character is written (behind
     * the game loop); the claim is what decides. Not queued: the answer is wanted at once. A deleted or unlinked
     * character's name is free; a renamed one's old name is freed by `renameCharacter`.
     */
    @Immediate @DatabaseWrite bool claimName(string name, uint guid);

    /// Characters on every realm, from `realmcharacters`.
    @DatabaseRead uint accountCharacterTotal(uint accountId);

    /// Characters on this realm.
    @DatabaseRead uint realmCharacterCount(uint accountId);

    /// Races of the account's characters on this realm, in table order.
    @DatabaseRead ubyte[] characterRaces(uint accountId);

    /// The class and level of each of the account's characters on this realm (3.3.5a's Death Knight rules).
    @DatabaseRead ubyte[2][] characterClassLevels(uint accountId);

    /// Whether the account has its `character_tutorial` row.
    @DatabaseRead bool hasTutorialData(uint accountId);

    /// Stores a newly created character (and, if asked, the account's empty tutorial row).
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

    /// A bid: true if the auction still had the bid `oldBid` of `oldBidder` (it now has the new one).
    @Immediate @DatabaseWrite bool bidOnAuction(uint id, uint oldBidder, uint oldBid, uint bidder, uint bid);

    /// Place the bid and, when there was a previous bidder, post its refund in the same transaction.
    @Immediate @DatabaseWrite bool bidOnAuctionAndRefund(const ref AuctionRecord old, uint bidder, uint bid,
        const ref MailRecord refund);

    /// The auction gone (sold, cancelled, expired): true if it was still there with the bid `bid`.
    @Immediate @DatabaseWrite bool deleteAuction(uint id, uint bid);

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

    @Immediate @DatabaseWrite bool saveGmSpawnLink(uint follower, const ref imported!"dmangos.world.creatures.linking".CreatureLink link);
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
        const imported!"dmangos.world.spells".SpellData spells);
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

    /// Gives an offline character a new name (`characters.name`).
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

/// `account_logons.loginSource` for connections to the world server.
enum uint loginSourceMangosd = 1;

/**
 * `WorldDatabase` on the MySQL login and characters databases: the methods that do more than one statement's work
 * here, the rest forwarded to the statements of the same name (`MySqlWorldDatabase`, generated).
 */
abstract class MySqlWorldDatabaseBase : WorldDatabase, WriteLedger
{
    private MySqlConnection login;
    private MySqlConnection characterDb;
    private MySqlConnection world;
    protected CharacterStatements statements;
    private bool temporaryCounterReady;
    private WorldCatalogJournal catalog;
    // In `applying`'s transaction: the writes to the login database held back until it commits (`setMuteTime`).
    private bool deferringLogin;
    private void delegate()[] afterCommit;

    ///
    this(MySqlConnection login, MySqlConnection characterDb, MySqlConnection world)
    in (login !is null && characterDb !is null && world !is null)
    {
        this.login = login;
        this.characterDb = characterDb;
        this.world = world;
        this.statements = new CharacterStatements(characterDb, login);
        this.catalog = WorldCatalogJournal(world);
    }

    void prepareLedger()
    {
        statements.prepareSchema();
        prepareTemporaryCounters();
        characterDb.execute!("CREATE TABLE IF NOT EXISTS `dmangos_character_owner` ("
            ~ "`guid` INT UNSIGNED NOT NULL, `stream` INT UNSIGNED NOT NULL, PRIMARY KEY (`guid`)"
            ~ ") ENGINE=InnoDB DEFAULT CHARSET=utf8 COMMENT='dmangos: the write stream that plays each character'")();
        characterDb.execute!("CREATE TABLE IF NOT EXISTS `dmangos_write_applied` ("
            ~ "`stream` INT UNSIGNED NOT NULL, `seq` BIGINT UNSIGNED NOT NULL, PRIMARY KEY (`stream`)"
            ~ ") ENGINE=InnoDB DEFAULT CHARSET=utf8 COMMENT='dmangos: the newest write of each stream carried out'")();
    }

    /**
     * The character tables the server writes whose engine takes no transaction (CMaNGOS ships them MyISAM): a write
     * to one is not rolled back when its lease lapses before the commit (audit 2026-12-01, C3).
     * `sql/character-innodb.sql` converts them.
     */
    string[] nonTransactionalTables()
    {
        string[] found;
        foreach (row; characterDb.query!("SELECT table_name FROM information_schema.tables WHERE table_schema = "
            ~ "DATABASE() AND engine <> 'InnoDB' AND table_name IN ('character_spell_cooldown', "
            ~ "'character_forgotten_skills', 'game_event_status')")())
            found ~= row.get!string(0);
        return found;
    }

    ulong appliedUpTo(uint stream)
    {
        auto rows = characterDb.query!"SELECT seq FROM dmangos_write_applied WHERE stream = ?"(stream);
        return rows.length ? rows[0].get!ulong(0) : 0;
    }

    /**
     * A write to the login database (an account's mute) is on another connection, which this transaction does not
     * hold: it is held back until the transaction commits, so that a write the fence refuses (`beforeCommit`) is not
     * left in the login database all the same (audit 2026-12-01, C4). One the commit took is written after it; a
     * transaction run again after its COMMIT's reply was lost, which finds itself carried out, writes the one the
     * committed run held back. (A crash between the commit and that write loses it: the moderation is done again;
     * it is never done by a writer the fence refused.)
     */
    void applying(uint stream, ulong seq, scope void delegate() work, scope void delegate() beforeCommit)
    {
        deferringLogin = true;
        afterCommit = null;
        scope (exit)
        {
            deferringLogin = false;
            afterCommit = null;
        }
        characterDb.transaction({
            // Already carried out: a transaction run again after its COMMIT's reply was lost, though it committed.
            auto applied = characterDb.query!"SELECT seq FROM dmangos_write_applied WHERE stream = ? FOR UPDATE"(stream);
            if (applied.length && applied[0].get!ulong(0) >= seq)
                return; // (what the committed run held back stays, to be written)
            afterCommit = null; // a run that did not commit held back nothing
            work();
            characterDb.execute!("INSERT INTO dmangos_write_applied (stream, seq) VALUES (?, ?) "
                ~ "ON DUPLICATE KEY UPDATE seq = VALUES(seq)")(stream, seq);
            beforeCommit();
        });
        deferringLogin = false;
        foreach (write; afterCommit)
            write();
    }

    bool writesFor(uint stream, uint character)
    {
        auto rows = characterDb.query!"SELECT stream FROM dmangos_character_owner WHERE guid = ? FOR UPDATE"(character);
        foreach (row; rows)
            return row.get!uint(0) == stream;
        return true; // no stream's yet
    }

    void claimCharacter(uint guid, uint stream)
    {
        characterDb.execute!("INSERT INTO dmangos_character_owner (guid, stream) VALUES (?, ?) "
            ~ "ON DUPLICATE KEY UPDATE stream = VALUES(stream)")(guid, stream);
    }

    Nullable!CharacterOwner characterOwner(uint guid) { return statements.owner(guid); }
    bool updateCreaturePoolState(uint realm, uint pool, ulong revision, uint spawn, long due,
        const InstanceCorpseRecord corpse = InstanceCorpseRecord.init)
    {
        if (!corpse.spawn && !due)
            return statements.updateCreaturePoolState(realm, pool, revision, spawn, due);
        bool changed;
        characterDb.transaction({
            changed = statements.updateCreaturePoolState(realm, pool, revision, spawn, due);
            if (!changed)
                return;
            if (due)
                statements.deletePickpocket(0, spawn);
            if (corpse.spawn)
                statements.saveInstanceCorpse(corpse);
        });
        return changed;
    }

    bool updateGameObjectPoolState(uint realm, uint pool, const ref GameObjectPoolState state, uint exhaustedChest = 0)
    {
        if (!exhaustedChest)
            return statements.updateGameObjectPoolState(realm, pool, state);
        bool changed;
        characterDb.transaction({
            changed = statements.updateGameObjectPoolState(realm, pool, state);
            if (changed)
                statements.deleteOutdoorChest(exhaustedChest);
        });
        return changed;
    }
    ulong commitGuildChange(scope bool delegate(WorldDatabase db, ulong revision) change)
    {
        return statements.commitGuildChange((ulong revision) => change(this, revision));
    }
    void savePlayerRecovery(const ref CharacterProgress progress, string state)
    {
        characterDb.transaction({
            statements.saveProgress(progress);
            statements.savePlayerSummons(progress.guid, state);
        });
    }
    void sendMail(const ref MailRecord mail) { statements.sendMailRecord(mail); }
    bool postAuctionLot(const ref AuctionRecord auction, const ref ItemRecord item)
    {
        bool posted;
        characterDb.transaction({
            auto existing = statements.auctionById(auction.id);
            if (!existing.isNull)
            {
                posted = existing.get.itemGuid == item.guid;
                return;
            }
            statements.saveLooseItem(item, auction.owner);
            statements.insertAuction(auction);
            posted = true;
        });
        return posted;
    }

    bool bidOnAuctionAndRefund(const ref AuctionRecord old, uint bidder, uint bid, const ref MailRecord refund)
    {
        bool placed;
        characterDb.transaction({
            const retry = placed;
            placed = statements.bidOnAuction(old.id, old.bidder, old.bid, bidder, bid);
            if (placed)
            {
                if (refund.id)
                    statements.sendMailRecord(refund);
            }
            else if (retry)
            {
                // COMMIT may have succeeded before its reply was lost.
                if (refund.id)
                    placed = !statements.mailById(refund.id).isNull;
                else
                {
                    auto current = statements.auctionById(old.id);
                    placed = !current.isNull && current.get.bidder == bidder && current.get.bid == bid;
                }
            }
        });
        return placed;
    }

    void finishOutdoorChest(uint spawn, long respawnAt)
    {
        characterDb.transaction({
            statements.saveGameObjectRespawn(spawn, respawnAt);
            statements.deleteOutdoorChest(spawn);
        });
    }
    void finishScriptedOutdoorChest(uint realm, ulong actor, uint spawn)
    {
        characterDb.transaction({
            statements.deleteOutdoorChest(spawn);
            statements.deleteQuestActor(realm, actor);
        });
    }
    void saveInstanceCorpse(const InstanceCorpseRecord corpse, long respawnAt)
    {
        if (respawnAt)
            characterDb.transaction({
                if (corpse.instance)
                    statements.saveInstanceRespawn(false, corpse.spawn, corpse.instance, respawnAt);
                else
                    statements.saveCreatureRespawn(corpse.spawn, respawnAt);
                statements.saveInstanceCorpse(corpse);
            });
        else
            statements.saveInstanceCorpse(corpse);
    }
    bool advanceOutdoorScript(uint realm, ushort origin, ulong sequence, uint cursor, bool finished,
        const(OutdoorQuestUpdate)[] updates = null, const(QuestActorCheckpoint)[] summons = null,
        const(OutdoorScriptCheckpoint)[] relays = null, const(OutdoorSummonRequest)[] forwards = null,
        const(OutdoorWorldState)[] worldStates = null, const(ScriptQuestCredit)[] credits = null)
    {
        // Always in a transaction, even alone: a lost reply to a bare claim would be retried on a new
        // connection, match no row (the first attempt moved the cursor) and read as claimed elsewhere.
        // A transaction rolls back on the lost connection and runs again whole, and `advanced` survives
        // a lost COMMIT reply.
        bool advanced;
        characterDb.transaction({
            if (!statements.advanceOutdoorScript(realm, origin, sequence, cursor, finished))
                return;
            foreach (ref update; updates)
                statements.saveQuestStatus(update.player, update.quests);
            foreach (ref summon; summons)
                statements.saveQuestActor(realm, summon);
            saveSummonRelays(realm, relays);
            foreach (ref request; forwards)
                statements.insertOutdoorSummon(realm, request);
            foreach (ref state; worldStates)
                statements.saveOutdoorWorldState(realm, state);
            foreach (ref credit; credits)
                statements.enqueueScriptQuestCredit(realm, credit);
            // Retain this on a retry if COMMIT succeeded but its response was lost.
            advanced = true;
        });
        return advanced;
    }

    private void saveSummonRelays(uint realm, const(OutdoorScriptCheckpoint)[] relays)
    {
        foreach (ref relay; relays)
            if (!statements.beginOutdoorScript(realm, relay))
                throw new imported!"dmangos.mysql".DatabaseException("summon relay checkpoint already exists");
    }

    bool enqueueScriptQuestCredit(uint realm, const ref ScriptQuestCredit credit)
    {
        statements.enqueueScriptQuestCredit(realm, credit);
        return true;
    }

    bool enqueueOutdoorSummon(uint realm, const ref OutdoorSummonRequest request)
    {
        statements.insertOutdoorSummon(realm, request);
        return true;
    }

    bool commitOutdoorSummon(uint realm, const ref OutdoorSummonRequest request,
        const ref QuestActorCheckpoint actor, const(OutdoorScriptCheckpoint)[] relays, uint chest = 0)
    {
        bool saved;
        characterDb.transaction({
            if (!statements.completeOutdoorSummon(realm, request, actor.actor))
                return;
            if (chest)
                statements.deleteOutdoorChest(chest);
            statements.saveQuestActor(realm, actor);
            saveSummonRelays(realm, relays);
            saved = true;
        });
        return saved;
    }

    bool commitOutdoorDespawn(uint realm, const ref OutdoorSummonRequest request, ulong actor, uint chest = 0,
        long respawnAt = 0)
    {
        import dmangos.world.objects : counterOf;

        bool removed;
        characterDb.transaction({
            if (!statements.completeOutdoorSummon(realm, request, actor))
                return;
            if (chest)
                statements.deleteOutdoorChest(chest);
            statements.deleteQuestActor(realm, actor);
            if (respawnAt)
                statements.saveGameObjectRespawn(counterOf(actor), respawnAt);
            removed = true;
        });
        return removed;
    }
    bool instanceLimitReached(uint account, uint instance, long now)
    {
        import dmangos.world.core.context : InstanceEntry, tooManyInstances;

        InstanceEntry[] entries;
        foreach (row; characterDb.query!("SELECT InstanceId, ExpireTime FROM account_instances_entered "
            ~ "WHERE AccountId = ? AND InstanceId <> 0 AND ExpireTime > ?")(account, now))
            entries ~= InstanceEntry(row.get!uint(0), row.get!long(1) - 3600);
        return tooManyInstances(entries, instance);
    }

    bool admitInstance(uint account, uint instance, long now)
    {
        assert(instance);
        bool allowed;
        characterDb.transaction({
            // Copy zero is never entered. Its row serializes simultaneous admissions for this account.
            characterDb.execute!("INSERT INTO account_instances_entered (AccountId, InstanceId, ExpireTime) "
                ~ "VALUES (?, 0, 0) ON DUPLICATE KEY UPDATE ExpireTime = 0")(account);
            characterDb.execute!("DELETE FROM account_instances_entered WHERE AccountId = ? AND InstanceId <> 0 "
                ~ "AND ExpireTime <= ?")(account, now);
            allowed = !instanceLimitReached(account, instance, now);
            if (allowed)
                characterDb.execute!("INSERT INTO account_instances_entered (AccountId, InstanceId, ExpireTime) "
                    ~ "VALUES (?, ?, ?) ON DUPLICATE KEY UPDATE ExpireTime = ExpireTime")(account, instance, now + 3600);
        });
        return allowed;
    }
    uint createCreatureSpawn(const ref CreatureSpawn s)
    {
        return worldSpawnId!"creature_spawn"(storeCreatureSpawn!true(s));
    }

    private void prepareTemporaryCounters()
    {
        if (temporaryCounterReady)
            return;
        characterDb.execute!("CREATE TABLE IF NOT EXISTS dmangos_temporary_counter ("
            ~ "realm INT UNSIGNED NOT NULL, next_counter BIGINT UNSIGNED NOT NULL, PRIMARY KEY (realm)"
            ~ ") ENGINE=InnoDB")();
        temporaryCounterReady = true;
    }

    Nullable!ulong reserveTemporaryCounters(uint realm, uint count)
    {
        prepareTemporaryCounters();
        ulong first;
        characterDb.transaction({
            characterDb.execute!("INSERT INTO dmangos_temporary_counter (realm, next_counter) VALUES (?, ?) "
                ~ "ON DUPLICATE KEY UPDATE next_counter = next_counter + VALUES(next_counter)")(realm, count);
            first = characterDb.query!"SELECT next_counter FROM dmangos_temporary_counter WHERE realm = ?"(realm)
                [0].get!ulong(0) - count;
        });
        return nullable!ulong(first);
    }

    Nullable!CreatureSpawn savedCreatureSpawn(uint guid)
    {
        const rows = world.queryAs!(CreatureSpawn, creatureSpawnQuery ~ " WHERE id = ? AND def_id <> 0")(guid);
        return rows.length ? nullable(cast(CreatureSpawn) rows[0]) : Nullable!CreatureSpawn.init;
    }

    bool saveSpawnWaypoints(uint spawn, MotionType mode, const(WaypointNode)[] nodes)
    {
        import std.math : isFinite;

        if (world.query!("SELECT COUNT(*) FROM information_schema.tables WHERE table_schema=DATABASE() "
            ~ "AND table_name IN ('creature_spawn', 'creature_spawn_waypoint') AND engine='InnoDB'")()[0].get!uint(0) != 2)
            return false;
        import std.algorithm.searching : canFind;
        const extended = world.query!("SELECT COUNT(*) FROM information_schema.tables WHERE table_schema=DATABASE() "
            ~ "AND table_name='dmangos_gm_waypoint' AND engine='InnoDB'")()[0].get!uint(0) != 0;
        if (!extended && nodes.canFind!(node => node.gait || node.emote || node.model))
            return false;
        bool saved;
        world.transaction({
            saved = false;
            if (!world.query!"SELECT id FROM creature_spawn WHERE id=? FOR UPDATE"(spawn).length)
                return;
            world.execute!"DELETE FROM creature_spawn_waypoint WHERE creature_spawn_id=?"(spawn);
            if (extended)
                world.execute!"DELETE FROM dmangos_gm_waypoint WHERE spawn=?"(spawn);
            foreach (ref node; nodes)
            {
                world.execute!("INSERT INTO creature_spawn_waypoint (creature_spawn_id, point, x, y, z, orientation, wait_ms, script_id) "
                    ~ "VALUES (?, ?, ?, ?, ?, ?, ?, ?)")(spawn, node.point, node.x, node.y, node.z,
                    node.orientation.isFinite ? node.orientation : 100.0f, node.delay, node.scriptId);
                if (node.gait || node.emote || node.model)
                    world.execute!("INSERT INTO dmangos_gm_waypoint (spawn,point,gait,emote,model) "
                        ~ "VALUES (?,?,?,?,?)")(spawn, node.point, cast(uint) node.gait, node.emote, node.model);
            }
            world.execute!"UPDATE creature_spawn SET movement_type=? WHERE id=?"(cast(uint) mode, spawn);
            saved = true;
        });
        return saved;
    }

    bool saveGmSpawnLink(uint follower, const ref imported!"dmangos.world.creatures.linking".CreatureLink link)
    {
        const leader = link.masterGuid;
        if (!follower || leader == follower)
            return false;
        bool saved;
        world.transaction({
            saved = false;
            if (!world.query!"SELECT leader FROM dmangos_gm_spawn_link WHERE follower=0 FOR UPDATE"().length)
                return;
            const found = world.query!("SELECT COUNT(*) FROM creature_spawn WHERE id=? OR (id=? "
                ~ "AND map=(SELECT map FROM creature_spawn WHERE id=?))")(follower, leader, follower);
            if (found[0].get!uint(0) != (leader ? 2 : 1))
                return;
            // Merge authored and original links in one read after acquiring the edit lock.
            uint[uint] masters;
            foreach (row; world.query!("SELECT c.creature_spawn_id, COALESCE(g.leader,c.master_creature_spawn_id) FROM creature_spawn_link c "
                ~ "LEFT JOIN dmangos_gm_spawn_link g ON g.follower=c.creature_spawn_id UNION "
                ~ "SELECT follower, leader FROM dmangos_gm_spawn_link WHERE follower<>0")())
                masters[row.get!uint(0)] = row.get!uint(1);
            bool[uint] visited;
            for (uint next = leader; next; next = masters.get(next, 0))
            {
                if (next == follower || next in visited)
                    return;
                visited[next] = true;
            }
            world.execute!("INSERT INTO dmangos_gm_spawn_link (follower,leader,flags,has_offset,distance,angle) "
                ~ "VALUES (?,?,?,?,?,?) ON DUPLICATE KEY UPDATE leader=VALUES(leader),flags=VALUES(flags),"
                ~ "has_offset=VALUES(has_offset),distance=VALUES(distance),angle=VALUES(angle)")(
                    follower, leader, link.flags, cast(uint) link.hasOffset, link.distance, link.angle);
            saved = true;
        });
        return saved;
    }

    bool addGmNpcSpell(uint list, uint spell, int target, uint repeatMs)
    {
        bool saved;
        world.transaction({
            saved = false;
            auto rows = world.query!("SELECT position, spell_id FROM creature_spell_list WHERE id=? "
                ~ "ORDER BY position FOR UPDATE")(list);
            if (!rows.length)
                return; // do not create a list which has no template binding
            foreach (row; rows)
                if (row.get!uint(1) == spell)
                    return;
            const position = rows[$ - 1].get!int(0);
            if (position == int.max)
                return;
            world.execute!("INSERT INTO creature_spell_list (id,position,spell_id,flags,combat_condition,target_id,"
                ~ "script_id,availability,probability,initial_min,initial_max,repeat_min,repeat_max,comment) "
                ~ "VALUES (?,?,?,0,-1,?,0,100,0,?,?,?,?, 'GM authored')")(
                    list, position + 1, spell, target, repeatMs, repeatMs, repeatMs, repeatMs);
            saved = true;
        });
        return saved;
    }

    bool setGmTransportPeriod(uint entry, uint period)
    {
        return world.execute!"UPDATE transport SET period=? WHERE gameobject_def_id=?"(period, entry) != 0
            || world.query!"SELECT gameobject_def_id FROM transport WHERE gameobject_def_id=?"(entry).length != 0;
    }

    CreatureSpawn[] savedCreatureSpawnsAfter(uint guid)
    {
        return world.queryAs!(CreatureSpawn, creatureSpawnQuery ~ " WHERE id > ? AND def_id <> 0")(guid);
    }

    void insertCreatureSpawn(const ref CreatureSpawn s) { storeCreatureSpawn!false(s); }

    private ulong storeCreatureSpawn(bool allocate)(const ref CreatureSpawn s)
    {
        import std.typecons : tuple;

        enum prefix = "INSERT INTO creature_spawn (id, def_id, map, x, y, z, orientation, "
            ~ "respawn_min_seconds, respawn_max_seconds, wander_distance, movement_type) VALUES (";
        enum remaining = ", ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)";
        const row = tuple(s.entry, s.map, s.x, s.y, s.z, s.orientation, s.respawnSeconds,
            s.respawnSecondsMax, s.wanderDistance, s.movementType);
        static if (allocate)
            return world.insert!(prefix ~ "NULL" ~ remaining)(row.expand);
        else
            return world.execute!(prefix ~ "?" ~ remaining)(s.guid, row.expand);
    }
    void deleteCreatureSpawn(uint guid) { world.execute!"DELETE FROM creature_spawn WHERE id = ?"(guid); }
    bool eraseSavedSpawn(uint guid, bool gameObject)
    {
        if (gameObject)
            deleteGameObjectSpawn(guid);
        else
            deleteCreatureSpawn(guid);
        return true;
    }
    void insertQuestRelation(bool start, uint entry, uint quest)
    {
        catalog.change(WorldCatalogKey(start ? WorldCatalog.questStarter : WorldCatalog.questFinisher, entry), {
            if (start)
                world.execute!"INSERT IGNORE INTO quest_starter_creature (creature_def_id, quest_id) VALUES (?, ?)"(entry, quest);
            else
                world.execute!"INSERT IGNORE INTO quest_finisher_creature (creature_def_id, quest_id) VALUES (?, ?)"(entry, quest);
        });
    }
    void deleteQuestRelation(bool start, uint entry, uint quest)
    {
        catalog.change(WorldCatalogKey(start ? WorldCatalog.questStarter : WorldCatalog.questFinisher, entry), {
            if (start)
                world.execute!"DELETE FROM quest_starter_creature WHERE creature_def_id = ? AND quest_id = ?"(entry, quest);
            else
                world.execute!"DELETE FROM quest_finisher_creature WHERE creature_def_id = ? AND quest_id = ?"(entry, quest);
        });
    }
    void updateCreatureScale(uint entry, float scale)
    {
        catalog.change(WorldCatalogKey(WorldCatalog.creatureScale, entry), {
            world.execute!"UPDATE creature_def SET scale = ? WHERE id = ?"(scale, entry);
        });
    }
    bool insertTrainerLesson(uint entry, uint spell, uint cost, ubyte requiredLevel)
    {
        bool inserted;
        catalog.change(WorldCatalogKey(WorldCatalog.trainer, entry), {
            inserted = world.execute!("INSERT IGNORE INTO trainer_spell (creature_def_id, spell_id, cost_copper, required_level) "
                ~ "VALUES (?, ?, ?, ?)")(entry, spell, cost, requiredLevel) != 0;
        });
        return inserted;
    }

    imported!"dmangos.world.creatures.npcdata".TrainerSpell[] loadTrainerLessons(uint entry,
        const imported!"dmangos.world.spells".SpellData spells)
    {
        import dmangos.world.creatures.npcdata : NpcData;
        return NpcData.loadTrainer(world, entry, spells);
    }

    imported!"dmangos.world.character.quests".QuestData loadQuestCatalog()
    {
        import dmangos.world.character.quests : QuestData;
        return QuestData.load(world);
    }

    imported!"dmangos.world.character.quests".QuestData reloadQuestCatalog()
    {
        auto snapshot = loadQuestCatalog();
        catalog.change(WorldCatalogKey(WorldCatalog.quests, 0));
        return snapshot;
    }

    void insertVendorItem(uint entry, uint item)
    {
        catalog.change(WorldCatalogKey(WorldCatalog.vendor, entry), {
            world.execute!("INSERT IGNORE INTO vendor_item (creature_def_id, item_id, max_count, restock_seconds, slot, condition_id) "
                ~ "SELECT ?, ?, 0, 0, COALESCE(MAX(slot), -1) + 1, 0 FROM vendor_item WHERE creature_def_id = ?")(
                    entry, item, entry);
        });
    }
    void deleteVendorItem(uint entry, uint item)
    {
        catalog.change(WorldCatalogKey(WorldCatalog.vendor, entry), {
            world.execute!"DELETE FROM vendor_item WHERE creature_def_id = ? AND item_id = ?"(entry, item);
        });
    }
    uint createGameObjectSpawn(const ref GameObjectSpawn s)
    {
        return worldSpawnId!"gameobject_spawn"(storeGameObjectSpawn!true(s));
    }

    bool updateGameObjectPlacement(const ref GameObjectSpawn s)
    {
        const changed = world.execute!("UPDATE gameobject_spawn SET x = ?, y = ?, z = ?, "
            ~ "orientation = ?, rotation_0 = ?, rotation_1 = ?, rotation_2 = ?, rotation_3 = ? WHERE id = ?")(
            s.x, s.y, s.z, s.orientation, s.rotation[0], s.rotation[1], s.rotation[2], s.rotation[3], s.guid);
        return changed != 0 || world.query!"SELECT id FROM gameobject_spawn WHERE id = ?"(s.guid).length != 0;
    }

    Nullable!GameObjectSpawn savedGameObjectSpawn(uint guid)
    {
        const rows = world.query!(gameObjectSpawnQuery ~ " WHERE id = ? AND def_id <> 0")(guid);
        return rows.length ? nullable(gameObjectSpawnFromRow(rows[0])) : Nullable!GameObjectSpawn.init;
    }

    GameObjectSpawn[] savedGameObjectSpawnsAfter(uint guid)
    {
        GameObjectSpawn[] spawns;
        foreach (ref row; world.query!(gameObjectSpawnQuery ~ " WHERE id > ? AND def_id <> 0")(guid))
            spawns ~= gameObjectSpawnFromRow(row);
        return spawns;
    }

    GameObjectSpawn[] savedGameObjectSpawnsOnMap(uint map)
    {
        GameObjectSpawn[] spawns;
        foreach (ref row; world.query!(gameObjectSpawnQuery ~ " WHERE map = ?")(map))
            spawns ~= gameObjectSpawnFromRow(row);
        return spawns;
    }

    void insertGameObjectSpawn(const ref GameObjectSpawn s) { storeGameObjectSpawn!false(s); }

    private ulong storeGameObjectSpawn(bool allocate)(const ref GameObjectSpawn s)
    {
        import std.typecons : tuple;

        enum prefix = "INSERT INTO gameobject_spawn (id, def_id, map, x, y, z, orientation, "
            ~ "rotation_0, rotation_1, rotation_2, rotation_3, respawn_min_seconds, respawn_max_seconds) VALUES (";
        enum remaining = ", ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)";
        const row = tuple(s.entry, s.map, s.x, s.y, s.z, s.orientation, s.rotation[0], s.rotation[1],
            s.rotation[2], s.rotation[3], s.respawnSeconds, s.respawnSeconds);
        static if (allocate)
            return world.insert!(prefix ~ "NULL" ~ remaining)(row.expand);
        else
            return world.execute!(prefix ~ "?" ~ remaining)(s.guid, row.expand);
    }

    private uint worldSpawnId(string table)(ulong id)
    {
        import dmangos.world.objects : temporaryCounterStart;

        if (id < temporaryCounterStart)
            return cast(uint) id;
        world.execute!("DELETE FROM " ~ table ~ " WHERE id = ?")(id);
        return 0;
    }
    void deleteGameObjectSpawn(uint guid) { world.execute!"DELETE FROM gameobject_spawn WHERE id = ?"(guid); }
    GmNameReview[] gmNamesToReview()
    {
        return characterDb.queryAs!(GmNameReview, "SELECT guid,name FROM characters "
            ~ "WHERE account<>0 AND online=0 AND (at_login & 1)=0 ORDER BY guid")();
    }

    bool gmMarkNameForChange(uint guid, string name)
    {
        return characterDb.execute!("UPDATE characters SET at_login=at_login|1 "
            ~ "WHERE guid=? AND BINARY name=? AND account<>0 AND online=0 AND (at_login&1)=0")(guid, name) != 0;
    }

    bool publishBattlegroundResult(uint realm, uint match, const PvpStatsBattleground result,
        const(PvpStatsPlayer)[] scores, const(BattlegroundReward)[] rewards, bool keepStatistics)
    {
        return statements.publishBattlegroundResult(realm, match, result, scores, rewards, keepStatistics);
    }

    bool saveBattlegroundCheckpoint(uint realm, uint map, const ref BattlegroundCheckpoint checkpoint,
        const(BattlegroundEventReward)[] rewards)
    {
        return statements.saveBattlegroundCheckpoint(realm, map, checkpoint, rewards);
    }

    void saveChestAward(uint owner, uint money, uint playerBytes2, const(ItemChange)[] changes,
        const InstanceChestRecord chest)
    {
        characterDb.transaction({
            statements.saveInventory(owner, money, playerBytes2, changes);
            statements.saveInstanceChest(chest);
        });
    }

    void saveCorpseAward(uint owner, uint money, uint playerBytes2, const(ItemChange)[] changes,
        const InstanceCorpseRecord corpse)
    {
        characterDb.transaction({
            statements.saveInventory(owner, money, playerBytes2, changes);
            statements.saveInstanceCorpse(corpse);
        });
    }

    void savePickpocketAward(uint owner, uint money, uint playerBytes2, const(ItemChange)[] changes,
        const PickpocketRecord pocket)
    {
        characterDb.transaction({
            statements.saveInventory(owner, money, playerBytes2, changes);
            statements.savePickpocket(pocket);
        });
    }

    void saveLootAward(const ref LootAwardKey key, ubyte error, long now, uint money, uint playerBytes2,
        const(ItemChange)[] changes)
    {
        statements.saveLootAward(key, error, now, money, playerBytes2, changes);
    }

    void setMuteTime(uint accountId, long until)
    {
        if (deferringLogin) // in a fenced transaction: once it commits (`applying`)
            afterCommit ~= () { login.execute!"UPDATE account SET mutetime = ? WHERE id = ?"(until, accountId); };
        else
            login.execute!"UPDATE account SET mutetime = ? WHERE id = ?"(until, accountId);
    }

    LookupResult[] lookup(LookupTable table, string text, uint limit)
    {
        const pattern = "%" ~ text ~ "%";
        final switch (table)
        {
        case LookupTable.quest:
            return world.queryAs!(LookupResult, "SELECT id, title FROM quest WHERE title LIKE ? "
                ~ "ORDER BY id LIMIT ?")(pattern, limit);
        case LookupTable.creature:
            return world.queryAs!(LookupResult, "SELECT id, name FROM creature_def WHERE name LIKE ? "
                ~ "ORDER BY id LIMIT ?")(pattern, limit);
        case LookupTable.gameObject:
            return world.queryAs!(LookupResult, "SELECT id, name FROM gameobject_def WHERE name LIKE ? "
                ~ "ORDER BY id LIMIT ?")(pattern, limit);
        case LookupTable.spell:
            return world.queryAs!(LookupResult, "SELECT id, spell_name FROM spell_override WHERE spell_name LIKE ? "
                ~ "ORDER BY id LIMIT ?")(pattern, limit);
        }
    }

    /// Adds a `game_tele` place.
    void addTeleport(const GameTele t)
    {
        catalog.change(WorldCatalogKey(WorldCatalog.teleports, 0), {
            world.execute!("INSERT INTO teleport_location (x, y, z, orientation, map, name) "
                ~ "VALUES (?, ?, ?, ?, ?, ?)")(t.x, t.y, t.z, t.orientation, t.map, t.name);
        });
    }

    /// Deletes the `game_tele` place called `name`; false if there is none.
    bool deleteTeleport(string name)
    {
        bool deleted;
        catalog.change(WorldCatalogKey(WorldCatalog.teleports, 0), {
            deleted = world.execute!"DELETE FROM teleport_location WHERE name = ?"(name) != 0;
        });
        return deleted;
    }

    AreaTriggerTeleport[] loadAreaTriggerTeleports()
    {
        return world.queryAs!(AreaTriggerTeleport, areaTriggerTeleportQuery)();
    }

    string[string] loadScriptTunables()
    {
        import dmangos.mysql : DatabaseException;

        string[string] values;
        try
            foreach (row; world.query!"SELECT `key`, `value` FROM script_tunable"())
                values[row.get!string(0)] = row.get!string(1);
        catch (DatabaseException e)
            if (e.code != 1146) // (a database before migration 8)
                throw e;
        return values;
    }

    GameTele[] loadTeleports()
    {
        return world.queryAs!(GameTele, gameTeleQuery)();
    }

    WorldCatalogVersion[] worldCatalogVersions()
    {
        return catalog.current();
    }

    void markWorldCatalogReload(WorldCatalogKey key)
    {
        catalog.change(key);
    }

    VendorItem[] loadVendorItems(uint entry)
    {
        return readVendorItems(world, entry);
    }

    uint[] loadCreatureQuestRelations(bool start, uint entry)
    {
        const rows = start ? world.query!"SELECT quest_id FROM quest_starter_creature WHERE creature_def_id = ? ORDER BY quest_id"(entry)
            : world.query!"SELECT quest_id FROM quest_finisher_creature WHERE creature_def_id = ? ORDER BY quest_id"(entry);
        uint[] quests;
        foreach (row; rows)
            quests ~= row.get!uint(0);
        return quests;
    }

    Nullable!float loadCreatureScale(uint entry)
    {
        const rows = world.query!"SELECT scale FROM creature_def WHERE id = ?"(entry);
        return rows.length ? nullable(rows[0].get!float(0)) : Nullable!float.init;
    }

    private enum modelColumns = imported!"dmangos.clientversion".isTbc ? ["display_id_1", "display_id_2", "display_id_3",
        "display_id_4"] : ["display_id_1", "display_id_2", "display_id_3", "display_id_4"];

    Nullable!(uint[5]) loadCreatureLook(uint entry)
    {
        const rows = world.query!("SELECT faction, " ~ modelColumns[0] ~ ", " ~ modelColumns[1] ~ ", " ~ modelColumns[2]
            ~ ", " ~ modelColumns[3] ~ " FROM creature_def WHERE id = ?")(entry);
        if (!rows.length)
            return Nullable!(uint[5]).init;
        uint[5] look;
        foreach (i; 0 .. 5)
            look[i] = rows[0].get!uint(i);
        return nullable(look);
    }

    bool updateCreatureLook(uint entry, uint faction, uint model)
    {
        catalog.change(WorldCatalogKey(WorldCatalog.creatureLook, entry), {
            world.execute!("UPDATE creature_def SET faction = ?, " ~ modelColumns[0] ~ " = ?, " ~ modelColumns[1]
                ~ " = 0, " ~ modelColumns[2] ~ " = 0, " ~ modelColumns[3] ~ " = 0 WHERE id = ?")(faction, model, entry);
        });
        return true;
    }

    bool updateCreatureSpawn(const ref CreatureSpawn s)
    {
        bool saved;
        catalog.change(WorldCatalogKey(WorldCatalog.creatureSpawn, s.guid), {
            world.execute!("UPDATE creature_spawn SET x = ?, y = ?, z = ?, orientation = ?, "
                ~ "respawn_min_seconds = ?, respawn_max_seconds = ?, wander_distance = ?, movement_type = ? WHERE id = ?")(s.x, s.y,
                s.z, s.orientation, s.respawnSeconds, s.respawnSecondsMax, s.wanderDistance, s.movementType, s.guid);
            saved = world.query!"SELECT id FROM creature_spawn WHERE id = ?"(s.guid).length != 0;
        });
        return saved;
    }

    void saveNewCharacter(const ref NewCharacter character, bool insertTutorialData)
    {
        statements.saveNew(character, insertTutorialData);
    }

    void setRealmCharacterCount(uint accountId, uint realmId, uint count)
    {
        login.transaction({
            login.execute!"DELETE FROM realmcharacters WHERE acctid = ? AND realmid = ?"(accountId, realmId);
            login.execute!"INSERT INTO realmcharacters (numchars, acctid, realmid) VALUES (?, ?, ?)"(count,
                accountId, realmId);
        });
    }

    private static struct AccountRow
    {
        uint id;
        string username;
        string sessionkey;
        string lockedIp;
        uint locked;
        string os;
        string platform;
        long mutetime;
    }

    Nullable!WorldAccount findAccount(string username)
    {
        const rows = login.queryAs!(AccountRow, "SELECT a.id, a.username, a.sessionkey, a.lockedIp, "
            ~ "a.locked, a.os, a.platform, a.mutetime FROM account a WHERE username = ?")(username);
        if (rows.length == 0)
            return Nullable!WorldAccount.init;

        const row = rows[0];
        WorldAccount account;
        account.id = row.id;
        account.username = row.username;
        account.locked = row.locked == 1;
        account.lockedIp = row.lockedIp;
        account.os = row.os;
        account.platform = row.platform;
        account.muteTime = row.mutetime;
        // Only a full 80-digit key is accepted: anything shorter (an empty string in
        // particular) would let a client compute the proof without knowing the key.
        if (row.sessionkey.length == 2 * sessionKeyLength)
        {
            const key = decodeBigNumberHex!sessionKeyLength(row.sessionkey);
            if (!key.isNull)
            {
                account.sessionKey = key.get;
                account.hasSessionKey = true;
            }
        }
        return nullable(account);
    }

    GmAccess gmAccessFor(uint accountId) { return staffAccess(login, accountId); }
    bool changeGmRole(uint accountId, string role, bool grant) { return changeStaffRole(login, accountId, role, grant); }

    bool isBanned(uint accountId, string ip)
    {
        import dmangos.auth.accounts : banInForceSql;

        return login.query!("SELECT 1 FROM account_banned WHERE account_id = ? AND active = 1 AND " ~ banInForceSql
            ~ " UNION SELECT 1 FROM ip_banned WHERE " ~ banInForceSql ~ " AND ip = ?")(accountId, ip).length > 0;
    }

    void recordLogon(uint accountId, string ip)
    {
        login.execute!("INSERT INTO account_logons(accountId, ip, loginTime, loginSource) "
            ~ "VALUES (?, ?, NOW(), ?)")(accountId, ip, loginSourceMangosd);
    }

    CharacterRecord[] characters(uint accountId)
    {
        return characterDb.queryAs!(CharacterRecord, "SELECT characters.guid, characters.name, characters.race, "
            ~ "characters.class, characters.gender, characters.playerBytes, characters.playerBytes2, "
            ~ "characters.level, characters.zone, characters.map, characters.position_x, characters.position_y, "
            ~ "characters.position_z, guild_member.guildid, characters.playerFlags, characters.at_login, "
            ~ "character_pet.entry, character_pet.modelid, character_pet.level, characters.equipmentCache "
            ~ "FROM characters LEFT JOIN character_pet ON characters.guid = character_pet.owner "
            ~ "AND character_pet.slot = ? "
            ~ "LEFT JOIN guild_member ON characters.guid = guild_member.guid "
            ~ "WHERE characters.account = ? ORDER BY characters.guid")(petSaveAsCurrent, accountId);
    }

    /// `character_pet.slot` of the pet currently with its owner.
    private enum uint petSaveAsCurrent = 0;
}

private enum forwardToStatements(C, alias fun) = "return statements." ~ __traits(identifier, fun) ~ "(args);";

/// See `MySqlWorldDatabaseBase`.
alias MySqlWorldDatabase = imported!"std.typecons".AutoImplement!(MySqlWorldDatabaseBase, forwardToStatements);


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
                if (record.name == name)
                    return record.guid;
        foreach (guid, c; loadable)
            if (c.name == name)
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
    TicketRecord[] ticketRows;
    TicketRecord[] tickets(bool all)
    {
        import std.algorithm.iteration : filter;
        import std.array : array;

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
        import std.uni : toLower;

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
                itemRows[change.record.guid] = cast(ItemRecord) change.record;
                itemOwners[change.record.guid] = owner;
                break;
            case ItemState.removed:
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
        import std.uni : toLower;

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
        import std.algorithm.iteration : filter;
        import std.array : array;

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
        import std.algorithm.iteration : filter;
        import std.array : array;

        if (auto g = guild in guildRows)
            g.bankItems = g.bankItems.filter!(i => i.tab != tab || i.slot != slot).array;
    }
    void saveGuildEvent(uint guild, const ref GuildEventRecord event)
    {
        import std.algorithm.iteration : filter;
        import std.array : array;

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
        import std.algorithm.iteration : filter;
        import std.array : array;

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
        import std.algorithm.iteration : filter;
        import std.array : array;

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
        import std.algorithm.iteration : filter;
        import std.array : array;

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
                saveInstanceRespawn(false, corpse.spawn, corpse.instance, respawnAt);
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
        import std.algorithm.iteration : filter;
        import std.array : array;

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
        import std.algorithm.iteration : filter;
        import std.array : array;

        instanceRows.instances = instanceRows.instances.filter!(r => r.id != id).array;
        instanceRows.binds = instanceRows.binds.filter!(b => b.instance != id).array;
        instanceRows.respawns = instanceRows.respawns.filter!(r => r.instance != id).array;
        instanceRows.chests = instanceRows.chests.filter!(r => r.instance != id).array;
        instanceRows.corpses = instanceRows.corpses.filter!(r => r.instance != id).array;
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

    imported!"dmangos.world.creatures.linking".CreatureLink[uint] gmSpawnLinks;

    bool saveGmSpawnLink(uint follower, const ref imported!"dmangos.world.creatures.linking".CreatureLink link)
    {
        if (!follower || follower == link.masterGuid || follower !in creatureSpawnRows
            || (link.masterGuid && (link.masterGuid !in creatureSpawnRows
                || creatureSpawnRows[link.masterGuid].map != creatureSpawnRows[follower].map)))
            return false;
        bool[uint] visited;
        for (uint next = link.masterGuid; next; next = gmSpawnLinks.get(next, imported!"dmangos.world.creatures.linking".CreatureLink.init).masterGuid)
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
        const imported!"dmangos.world.spells".SpellData spells)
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
        import std.algorithm.iteration : filter;
        import std.array : array;

        instanceRows.binds = instanceRows.binds.filter!(b => b.group || b.owner != guid || b.instance != instance).array;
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

    bool bidOnAuctionAndRefund(const ref AuctionRecord old, uint bidder, uint bid, const ref MailRecord refund)
    {
        if (!bidOnAuction(old.id, old.bidder, old.bid, bidder, bid))
            return false;
        if (refund.id)
            sendMail(refund);
        return true;
    }
    AuctionRecord[] loadAuctions(uint houseId)
    {
        import std.algorithm.sorting : sort;

        AuctionRecord[] found;
        foreach (ref a; auctions)
            if (houseId == 0 || a.houseId == houseId)
                found ~= a;
        found.sort!((a, b) => a.id < b.id);
        return found;
    }
    Nullable!AuctionRecord auctionById(uint id)
    {
        if (auto a = id in auctions)
            return Nullable!AuctionRecord(*a);
        return Nullable!AuctionRecord.init;
    }
    bool bidOnAuction(uint id, uint oldBidder, uint oldBid, uint bidder, uint bid)
    {
        auto a = id in auctions;
        if (a is null || a.bidder != oldBidder || a.bid != oldBid)
            return false;
        a.bidder = bidder;
        a.bid = bid;
        return true;
    }
    bool deleteAuction(uint id, uint bid)
    {
        auto a = id in auctions;
        if (a is null || a.bid != bid)
            return false;
        auctions.remove(id);
        return true;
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
        import std.uni : toLower, sicmp;

        if (const owner = name.toLower in nameClaims)
            return *owner == guid;
        foreach (list; characterLists)
            foreach (record; list)
                if (sicmp(record.name, name) == 0 && record.guid != guid)
                    return false;
        nameClaims[name.toLower] = guid;
        return true;
    }

    bool nameTaken(string name)
    {
        foreach (list; characterLists)
            foreach (record; list)
                if (record.name == name)
                    return true;
        return false;
    }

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
        CharacterRecord record;
        record.guid = character.guid;
        record.name = character.name;
        record.race = character.race;
        record.classId = character.classId;
        record.gender = character.gender;
        record.playerBytes = character.playerBytes;
        record.playerBytes2 = character.playerBytes2;
        record.level = cast(ubyte) character.level;
        record.map = character.map;
        record.x = character.x;
        record.y = character.y;
        record.z = character.z;
        record.atLogin = character.atLogin;
        record.equipmentCache = character.equipmentCacheText;
        characterLists[character.account] ~= record;
        if (insertTutorialData)
            tutorialRows[character.account] = true;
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
        import std.algorithm.iteration : filter;
        import std.array : array;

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

// A write carried out already (its transaction run again after the reply to its COMMIT was lost) is not carried out
// twice: an honor kill would be counted again, an item stored twice.
unittest
{
    auto db = new MemoryWorldDatabase;
    int ran;
    db.applying(3, 5, () { ++ran; }, () {});
    db.applying(3, 5, () { ++ran; }, () {});
    assert(ran == 1 && db.appliedUpTo(3) == 5, "write 5 carried out once");
    db.applying(3, 4, () { ++ran; }, () {});
    assert(ran == 1, "nor an older one");
    db.applying(3, 6, () { ++ran; }, () {});
    db.applying(4, 5, () { ++ran; }, () {});
    assert(ran == 3 && db.appliedUpTo(3) == 6 && db.appliedUpTo(4) == 5, "the next, and another stream's");
}

// A name is claimed once (any case); a rename frees the old name, a deletion the character's.
unittest
{
    auto db = new MemoryWorldDatabase;
    assert(db.claimName("Anduin", 1) && db.claimName("Anduin", 1), "its own claim again");
    assert(!db.claimName("ANDUIN", 2), "another character's, in any case");
    db.renameCharacter(1, "Varian");
    assert(db.claimName("Anduin", 2), "freed by the rename");
    db.deleteCharacter(2, 0, DeleteOptions.init, () => 0u);
    assert(db.claimName("anduin", 3), "freed by the deletion");
}

/// A mute in a fenced write goes to the login database only once the character database's transaction has
/// committed: one the fence refuses at the commit is never written there (audit 2026-12-01, C4). On the database
/// adapter itself, over the fake client library, whose log has every connection's statements in order.
unittest
{
    import std.algorithm.searching : canFind, countUntil, startsWith;
    import std.exception : assertThrown;
    import dmangos.mysql.connection : fakeConnection, fakeLog;

    auto db = new MySqlWorldDatabase(fakeConnection(), fakeConnection(), fakeConnection());
    fakeLog = null;
    assertThrown(db.applying(1, 5, { db.setMuteTime(7, 99); }, { throw new Exception("the lease lapsed"); }));
    assert(!fakeLog.canFind!(s => s.startsWith("UPDATE account SET mutetime")), "refused: not written");
    assert(fakeLog.canFind("ROLLBACK"));

    fakeLog = null;
    db.applying(1, 6, { db.setMuteTime(7, 99); }, {});
    const commit = fakeLog.countUntil("COMMIT"), mute = fakeLog.countUntil("UPDATE account SET mutetime = 99 WHERE id = 7");
    assert(commit >= 0 && mute > commit, "written after the commit");

    fakeLog = null;
    db.setMuteTime(7, 0); // not in a fenced write: at once
    assert(fakeLog == ["UPDATE account SET mutetime = 0 WHERE id = 7"]);
}
