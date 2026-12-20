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
public import dmangos.world.data.database.stores;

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
    uint casterLife;     /// Death generation for a Classic Hunter's Mark.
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

/// The character database's durable arena season state and the ladder bits it awards.
enum uint arenaSeasonSaveId = 22;
enum ulong arenaLadderTitleMask = 15UL << 29;

/// The current arena season and the last reset of Arena Points, read with a character's honor.
struct ArenaSeasonStamp
{
    string events, pointsReset;
}

/// A pending save only needs the two encoded event IDs and the point reset number after the winner list.
ArenaSeasonStamp arenaSeasonStamp(string state) pure @safe
{
    import std.algorithm.comparison : min;
    import std.string : indexOf;

    const split = state.indexOf('|');
    const length = split < 0 ? state.length : cast(size_t) split;
    enum eventIdLength = 16;
    return ArenaSeasonStamp(state[0 .. min(length, eventIdLength)], split < 0 ? null : state[split + 1 .. $]);
}

/// Keep the current arena-owned fields when a player saves with a snapshot from before the rollover.
void keepArenaRollover(ref HonorColumns stale, const ref HonorColumns current, ArenaSeasonStamp before,
    ArenaSeasonStamp after)
    pure nothrow @nogc @safe
{
    enum ulong low = arenaLadderTitleMask | (1UL << 56);
    enum ulong high = (1UL << (132 - 128)) | (1UL << (134 - 128)) | (1UL << (142 - 128));
    if (before.pointsReset != after.pointsReset)
        stale.arenaCurrency = current.arenaCurrency;
    stale.knownTitles = (stale.knownTitles & ~low) | (current.knownTitles & low);
    stale.moreTitles[1] = (stale.moreTitles[1] & ~high) | (current.moreTitles[1] & high);
    bool seasonal(uint bit)
    {
        return bit < 64 ? (low & (1UL << bit)) != 0
            : bit >= 128 && bit < 192 && (high & (1UL << (bit - 128))) != 0;
    }
    if (seasonal(stale.chosenTitle) || seasonal(current.chosenTitle))
        stale.chosenTitle = current.chosenTitle;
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
    ArenaSeasonStamp arenaSeason; /// The season state seen with these columns on Wrath.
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

/**
 * Everything the world server reads and writes in the login and characters databases (and the world database's
 * parts it changes): every store of `dmangos.world.data.database.stores`. A caller that needs one part takes that
 * part's interface; the whole is what a server, the writer behind its game loop and the tests' fake implement.
 */
interface WorldDatabase : AccountStore, CharacterStore, ProgressStore, CollectionStore, ItemStore, LootStore, MailStore,
    AuctionStore, GuildStore, ArenaStore, SocialStore, PetStore, PvpStore, InstanceStore, WorldStateStore,
    ScriptStateStore, ClusterStore, SpawnStore, TemplateStore, GmStore
{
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
