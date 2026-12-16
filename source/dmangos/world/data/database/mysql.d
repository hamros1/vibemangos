/// `WorldDatabase` on MySQL: see `dmangos.world.data.database`.
module dmangos.world.data.database.mysql;

import dmangos.world.data.database;
import dmangos.cluster.protocol : ScriptQuestCredit;
import dmangos.world.combat.honorweek : HonorWeekEntry;
import dmangos.cluster.services : ServiceKind;
import std.typecons : Nullable, nullable;

import dmangos.crypto.srp6 : sessionKeyLength;
import dmangos.mysql : DatabaseException, MySqlConnection, TransactionLost;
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
import dmangos.world.creatures.npcdata : VendorItem, readVendorItems;
import dmangos.world.data.worldcatalog : WorldCatalog, WorldCatalogJournal, WorldCatalogKey, WorldCatalogVersion;
import dmangos.world.character.quests : QuestStatus;
import dmangos.world.character.reputation : ReputationRecord;
import dmangos.world.social.auctionhouse : AuctionRecord;
import dmangos.world.character.player : CharacterData, CharacterProgress, HomeBind, tutorialFields;
import dmangos.world.data.worlddata : AreaTriggerTeleport, areaTriggerTeleportQuery, creatureSpawnQuery, GameTele,
    gameObjectSpawnFromRow, gameObjectSpawnQuery, gameTeleQuery;
import dmangos.world.character.playercreate : NewCharacter;
import dmangos.world.character.calendarstore : CalendarEventRecord, CalendarInviteRecord, CalendarStatements;

import dmangos.auth.staffroles : staffAccess, changeStaffRole, defaultRoleGrants;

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
    private CalendarStatements calendarRows;
    private bool temporaryCounterReady;
    private WorldCatalogJournal catalog;
    // In `applying`'s transaction: the writes to the login database held back until it commits (`setMuteTime`).
    private bool deferringLogin;
    private void delegate()[] afterCommit;

    /// The spells the account's characters on this realm know (Classic rules: `dmangos.world.core.classicchanges`).
    uint[] accountSpells(uint accountId)
    {
        uint[] spells;
        foreach (row; characterDb.query!("SELECT DISTINCT s.spell FROM character_spell s JOIN characters c "
            ~ "ON c.guid = s.guid WHERE c.account = ?")(accountId))
            spells ~= row.get!uint(0);
        return spells;
    }

    /// The quests the account's characters on this realm were rewarded for (ditto).
    uint[] accountRewardedQuests(uint accountId)
    {
        uint[] quests;
        foreach (row; characterDb.query!("SELECT DISTINCT q.quest FROM character_queststatus q JOIN characters c "
            ~ "ON c.guid = q.guid WHERE c.account = ? AND q.rewarded <> 0")(accountId))
            quests ~= row.get!uint(0);
        return quests;
    }

    /// The items the account's characters on this realm hold, by entry (ditto).
    uint[] accountItems(uint accountId)
    {
        uint[] items;
        foreach (row; characterDb.query!("SELECT DISTINCT i.item_template FROM character_inventory i JOIN characters c "
            ~ "ON c.guid = i.guid WHERE c.account = ?")(accountId))
            items ~= row.get!uint(0);
        return items;
    }

    /// How many of this realm's characters of `level` and up are of each race (ditto).
    uint[ubyte] raceCounts(ubyte level)
    {
        uint[ubyte] counts;
        foreach (row; characterDb.query!"SELECT race, COUNT(guid) FROM characters WHERE level >= ? GROUP BY race"(level))
            counts[row.get!ubyte(0)] = row.get!uint(1);
        return counts;
    }

    ///
    this(MySqlConnection login, MySqlConnection characterDb, MySqlConnection world)
    in (login !is null && characterDb !is null && world !is null)
    {
        this.login = login;
        this.characterDb = characterDb;
        this.world = world;
        this.statements = new CharacterStatements(characterDb, login);
        this.catalog = WorldCatalogJournal(world);
        this.calendarRows = new CalendarStatements(characterDb);
    }

    // 3.3.5a's calendar (`dmangos.world.character.calendarstore`).
    ubyte characterLevel(uint guid)
    {
        const rows = characterDb.query!"SELECT level FROM characters WHERE guid = ?"(guid);
        return rows.length ? rows[0].get!ubyte(0) : 0;
    }
    CalendarEventRecord[] calendarEvents(uint player, uint guild) { return calendarRows.events(player, guild); }
    CalendarEventRecord calendarEvent(uint id) { return calendarRows.event(id); }
    uint addCalendarEvent(const ref CalendarEventRecord event) { return calendarRows.add(event); }
    void saveCalendarEvent(const ref CalendarEventRecord event) { calendarRows.save(event); }
    void deleteCalendarEvent(uint id) { calendarRows.remove(id); }
    void saveCalendarInvite(uint event, const ref CalendarInviteRecord i) { calendarRows.saveInvite(event, i); }
    void deleteCalendarInvite(uint event, uint invitee) { calendarRows.removeInvite(event, invitee); }
    void purgeCalendar(long before) { calendarRows.purge(before); }

    /// Transmog's tables (`loadTransmogLooks`, `loadItemLooks`) and the Legacy System's (`loadLegacy`), added at each
    /// start.
    private void prepareTransmog()
    {
        characterDb.execute!("CREATE TABLE IF NOT EXISTS dmangos_appearance (owner INT UNSIGNED NOT NULL, "
            ~ "entry INT UNSIGNED NOT NULL, PRIMARY KEY (owner, entry)) ENGINE=InnoDB")();
        characterDb.execute!("CREATE TABLE IF NOT EXISTS dmangos_item_look (item INT UNSIGNED NOT NULL PRIMARY KEY, "
            ~ "player INT UNSIGNED NOT NULL, entry INT UNSIGNED NOT NULL, KEY (player)) ENGINE=InnoDB")();
        characterDb.execute!("CREATE TABLE IF NOT EXISTS dmangos_legacy (account INT UNSIGNED NOT NULL, "
            ~ "id INT UNSIGNED NOT NULL, hardcore TINYINT UNSIGNED NOT NULL, PRIMARY KEY (account, id, hardcore)) "
            ~ "ENGINE=InnoDB")();
    }

    uint[] loadLegacy(uint account, bool hardcoreOnly)
    {
        uint[] ids;
        foreach (row; characterDb.query!"SELECT DISTINCT id FROM dmangos_legacy WHERE account = ? AND hardcore >= ?"(
                account, hardcoreOnly ? 1 : 0))
            ids ~= row.get!uint(0);
        return ids;
    }

    void saveLegacy(uint, uint account, uint id, bool hardcore)
    {
        characterDb.execute!"INSERT IGNORE INTO dmangos_legacy (account, id, hardcore) VALUES (?, ?, ?)"(account, id,
            hardcore ? 1 : 0);
    }

    uint[] loadTransmogLooks(uint owner)
    {
        uint[] entries;
        foreach (row; characterDb.query!"SELECT entry FROM dmangos_appearance WHERE owner = ?"(owner))
            entries ~= row.get!uint(0);
        return entries;
    }

    void saveTransmogLook(uint, uint owner, uint entry)
    {
        characterDb.execute!"INSERT IGNORE INTO dmangos_appearance (owner, entry) VALUES (?, ?)"(owner, entry);
    }

    uint[2][] loadItemLooks(uint player)
    {
        uint[2][] rows;
        foreach (row; characterDb.query!"SELECT item, entry FROM dmangos_item_look WHERE player = ?"(player))
            rows ~= [row.get!uint(0), row.get!uint(1)];
        return rows;
    }

    void saveItemLook(uint player, uint item, uint entry)
    {
        if (entry)
            characterDb.execute!("INSERT INTO dmangos_item_look (item, player, entry) VALUES (?, ?, ?) "
                ~ "ON DUPLICATE KEY UPDATE player = VALUES(player), entry = VALUES(entry)")(item, player, entry);
        else
            characterDb.execute!"DELETE FROM dmangos_item_look WHERE item = ?"(item);
    }

    void prepareLedger()
    {
        statements.prepareSchema();
        prepareTemporaryCounters();
        prepareTransmog();
        static if (isWotlk)
            calendarRows.prepare();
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
                    statements.saveInstanceRespawn(gameObject: false, corpse.spawn, corpse.instance, respawnAt);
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

    bool saveGmSpawnLink(uint follower, const ref CreatureLink link)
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
        const SpellData spells)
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

    private bool itemSettlementsReady, auctionSettlementReady, mailSettlementReady;

    private void requireInnoDb(string tables)()
    {
        const incompatible = characterDb.query!("SELECT table_name FROM information_schema.tables "
            ~ "WHERE table_schema = DATABASE() AND table_name IN (" ~ tables ~ ") AND engine <> 'InnoDB' LIMIT 1")();
        if (incompatible.length)
            throw new DatabaseException("item settlement requires InnoDB for " ~ incompatible[0].get!string(0));
    }

    private void prepareAuctionSettlement()
    {
        if (auctionSettlementReady)
            return;
        requireInnoDb!"'auction'"();
        auctionSettlementReady = true;
    }

    private void prepareMailSettlement()
    {
        if (mailSettlementReady)
            return;
        requireInnoDb!"'mail', 'mail_items', 'item_text'"();
        mailSettlementReady = true;
    }

    private bool commitItemSettlement(string token, scope bool delegate() canWrite, scope bool delegate() changes)
    {
        if (!canWrite())
            return false;
        if (!itemSettlementsReady)
        {
            requireInnoDb!"'characters', 'character_inventory', 'item_instance'"();
            characterDb.execute!("CREATE TABLE IF NOT EXISTS dmangos_item_settlement ("
                ~ "token CHAR(36) CHARACTER SET ascii COLLATE ascii_bin PRIMARY KEY) ENGINE=InnoDB")();
            itemSettlementsReady = true;
        }
        TransactionLost uncertain;
        foreach (_; 0 .. 2)
        {
            bool saved = true;
            try
            {
                characterDb.transactionOnce({
                    // This token exists on retry only if the whole settlement was saved.
                    if (!characterDb.execute!"INSERT IGNORE INTO dmangos_item_settlement (token) VALUES (?)"(token))
                        return;
                    saved = changes();
                    if (!saved) // The auction's expected bid changed. No settlement was applied.
                        characterDb.execute!"DELETE FROM dmangos_item_settlement WHERE token = ?"(token);
                    if (!canWrite())
                        throw new DatabaseException("the item settlement lost its write lease");
                });
                if (saved)
                    forgetSettlement(token);
                return saved;
            }
            catch (TransactionLost error)
                uncertain = error;
            catch (DatabaseException error)
                throw uncertain is null ? error : uncertain;
        }
        throw uncertain;
    }

    /// Its outcome is known, so nobody asks for the token again. Left behind by a lost connection, it does no harm.
    private void forgetSettlement(string token)
    {
        import dmangos.log : warning;

        try
            characterDb.execute!"DELETE FROM dmangos_item_settlement WHERE token = ?"(token);
        catch (DatabaseException error) // (the settlement itself is saved)
            warning!"cannot clear item settlement %s: %s"(token, error.msg);
    }

    override bool settleTrade(string token, const ref InventorySettlement first, const ref InventorySettlement second,
        scope bool delegate() canWrite)
    {
        import std.algorithm.iteration : filter;
        import std.array : array;

        return commitItemSettlement(token, canWrite, {
            // Both donors' rows must be gone before either recipient's rows are written (the item GUID stays).
            foreach (side; [&first, &second])
                statements.saveInventory(side.owner, side.money, side.playerBytes2,
                    side.changes.filter!(c => c.state == ItemState.removed).array);
            foreach (side; [&first, &second])
                statements.saveInventory(side.owner, side.money, side.playerBytes2,
                    side.changes.filter!(c => c.state != ItemState.removed).array);
            return true;
        });
    }

    override bool settleAuctionListing(string token, const ref InventorySettlement seller, const ref ItemRecord item,
        const ref AuctionRecord auction, scope bool delegate() canWrite)
    {
        prepareAuctionSettlement();
        return commitItemSettlement(token, canWrite, {
            statements.saveInventory(seller.owner, seller.money, seller.playerBytes2, seller.changes);
            statements.saveLooseItem(item, seller.owner);
            statements.insertAuction(auction);
            return true;
        });
    }

    override bool settleAuction(string token, const ref AuctionSettlement settlement, scope bool delegate() canWrite)
    {
        prepareAuctionSettlement();
        prepareMailSettlement();
        return commitItemSettlement(token, canWrite, {
            const ref old = settlement.expected;
            const bid = settlement.nextBid;
            const changed = bid ? statements.bidOnAuction(old.id, old.bidder, old.bid, settlement.nextBidder, bid)
                : characterDb.execute!("DELETE FROM auction WHERE id = ? AND buyguid = ? AND lastbid = ? "
                    ~ "AND itemguid = ?")(old.id, old.bidder, old.bid, old.itemGuid) == 1;
            if (!changed)
                return false;
            if (settlement.payment.owner)
            {
                const ref payment = settlement.payment;
                statements.saveInventory(payment.owner, payment.money, payment.playerBytes2, payment.changes);
            }
            if (!bid)
                transferAuctionItem(old.itemGuid, settlement.itemRecipient);
            foreach (ref delivery; settlement.deliveries)
                saveSettlementMail(delivery.mail, delivery.body);
            return true;
        });
    }

    override bool settlePlayerMail(string token, const ref InventorySettlement sender, const ref MailRecord mail,
        string body, scope bool delegate() canWrite)
    {
        prepareMailSettlement();
        return commitItemSettlement(token, canWrite, {
            statements.saveInventory(sender.owner, sender.money, sender.playerBytes2, sender.changes);
            foreach (ref change; sender.changes)
                statements.saveLooseItem(change.record, mail.receiver);
            saveSettlementMail(mail, body);
            return true;
        });
    }

    private void saveSettlementMail(const ref MailRecord mail, string body)
    {
        if (mail.itemTextId)
            statements.saveItemText(mail.itemTextId, body);
        statements.sendMailRecord(mail);
    }

    private void transferAuctionItem(uint item, uint receiver)
    {
        if (!receiver)
            return statements.deleteLooseItem(item);
        if (!characterDb.query!"SELECT guid FROM item_instance WHERE guid = ? FOR UPDATE"(item).length)
            throw new DatabaseException("the auction item is missing");
        characterDb.execute!"UPDATE item_instance SET owner_guid = ? WHERE guid = ?"(receiver, item);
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

    private enum modelColumns = isTbc ? ["display_id_1", "display_id_2", "display_id_3",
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

    private bool nameTransactionsReady;

    private NameChangeResult commitCharacterName(scope bool delegate() canWrite,
        scope NameChangeResult delegate() change)
    {
        if (!canWrite())
            return NameChangeResult.unavailable;
        if (!nameTransactionsReady)
        {
            if (characterDb.query!("SELECT table_name FROM information_schema.tables WHERE table_schema = DATABASE() "
                    ~ "AND engine <> 'InnoDB' AND table_name IN ('dmangos_character_name', 'characters', "
                    ~ "'character_inventory', 'item_instance', 'character_spell', 'character_action', "
                    ~ "'character_skills', 'character_tutorial') LIMIT 1")().length)
                throw new DatabaseException("character name changes require transactional character tables");
            nameTransactionsReady = true;
        }
        NameChangeResult result;
        characterDb.transaction({
            result = change();
            if (!canWrite())
                throw new DatabaseException("the character name change lost its write lease");
        });
        return result;
    }

    NameChangeResult createNamedCharacter(const ref NewCharacter character, bool insertTutorialData,
        scope bool delegate() canWrite)
    {
        return commitCharacterName(canWrite, {
            const existing = statements.owner(character.guid);
            if (!existing.isNull) // A retry after the first COMMIT succeeded.
                return existing.get.account == character.account && existing.get.name == character.name
                    ? NameChangeResult.saved : NameChangeResult.unavailable;
            if (!statements.claimName(character.name, character.guid))
                return NameChangeResult.taken;
            statements.saveNew(character, insertTutorialData);
            return NameChangeResult.saved;
        });
    }

    NameChangeResult renameNamedCharacter(uint guid, string oldName, string newName, scope bool delegate() canWrite)
    {
        return commitCharacterName(canWrite, {
            const rows = characterDb.query!"SELECT name FROM characters WHERE guid = ? AND account <> 0 FOR UPDATE"(guid);
            if (!rows.length)
                return NameChangeResult.unavailable;
            const current = rows[0].get!string(0);
            if (current == newName) // A retry after the first COMMIT succeeded.
                return NameChangeResult.saved;
            if (oldName.length && current != oldName)
                return NameChangeResult.unavailable;
            if (!statements.claimName(newName, guid))
                return NameChangeResult.taken;
            statements.renameCharacter(guid, newName);
            return NameChangeResult.saved;
        });
    }

    void saveNewCharacter(const ref NewCharacter character, bool insertTutorialData)
    {
        if (createNamedCharacter(character, insertTutorialData, () => true) != NameChangeResult.saved)
            throw new DatabaseException("the queued character creation could not recover its name claim");
    }

    void renameCharacter(uint guid, string newName)
    {
        if (renameNamedCharacter(guid, null, newName, () => true) != NameChangeResult.saved)
            throw new DatabaseException("the queued character rename could not recover its name claim");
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
