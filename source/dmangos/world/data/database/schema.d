/**
 * The versions of the server's databases (docs/SETUP.md, "Upgrading a realm's databases").
 *
 * The world database is built by `tools/database.sh migrate-world` from sql/world/schema/: the server only checks it
 * is new enough (`requireWorldSchema`). The characters and login databases are the server's to change: each start
 * runs their migrations below that the database has not recorded, under a named lock, so that the nodes of a cluster
 * starting at once change a shared database one at a time.
 */
module dmangos.world.data.database.schema;

import dmangos.clientversion : clientVersion, isTbc, isWotlk;
import dmangos.log : info;
import dmangos.mysql : MySqlConnection;

/// The newest of sql/world/schema/NNNN-*.sql: what this build reads (tools/harness/schema-lint.py checks they agree).
enum uint worldSchemaVersion = 36;

/// Refuses a world database older than `worldSchemaVersion`, naming the migrations it lacks.
void requireWorldSchema(MySqlConnection world)
{
    import std.format : format;

    const known = world.query!("SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = DATABASE() "
        ~ "AND table_name = 'dmangos_schema_version'")();
    if (known[0].get!uint(0) == 0)
        throw new Exception("the world database has no dmangos_schema_version: it was not built by "
            ~ "tools/database.sh migrate-world (docs/WORLD-DB-PROPOSAL.md)");
    const have = world.query!"SELECT IFNULL(MAX(version), 0) FROM dmangos_schema_version"()[0].get!uint(0);
    if (have >= worldSchemaVersion)
        return;
    string missing;
    foreach (number; have + 1 .. worldSchemaVersion + 1)
        missing ~= format!"%s%04d"(missing.length ? ", " : "", number);
    throw new Exception(format!("the world database is at schema version %s, this server needs %s: it lacks "
        ~ "sql/world/schema/ %s (run tools/database.sh migrate-world on it)")(have, worldSchemaVersion, missing));
}

/// One change of a database's schema. Its statements are run again after a crash part way, so each must be safe to
/// run twice (`IF NOT EXISTS`).
struct Migration
{
    uint number; /// from 1, in order, none skipped
    string name;
    string[] statements;
}

/**
 * The characters database's migrations, this client version's statements. A database from before them has the
 * tables of the first already, made at start-up: its `IF NOT EXISTS` finds them, and it is recorded as done.
 */
immutable Migration[] characterMigrations = [
    Migration(1, "the server's own tables, as made at start-up before migrations", characterBaseline()),
    Migration(2, "3.3.5a: a heroic dungeon copy's Titan Rune protocol (`dmangos.world.instances.titanrunes`)", titanRunes()),
    Migration(3, "caster lifetime of a saved Hunter's Mark", [
        "ALTER TABLE characters ADD COLUMN IF NOT EXISTS hunter_mark_life INT UNSIGNED NOT NULL DEFAULT 0",
        "ALTER TABLE character_aura ADD COLUMN IF NOT EXISTS caster_life INT UNSIGNED NOT NULL DEFAULT 0",
        "ALTER TABLE pet_aura ADD COLUMN IF NOT EXISTS caster_life INT UNSIGNED NOT NULL DEFAULT 0",
    ]),
];

/// The login database's.
immutable Migration[] loginMigrations = [
    Migration(1, "the battlegroup hosts' lease", [
        "CREATE TABLE IF NOT EXISTS d_battlegroup_host (battlegroup VARBINARY(128) NOT NULL PRIMARY KEY, "
            ~ "topology VARBINARY(1024) NOT NULL, host_slot TINYINT UNSIGNED NOT NULL DEFAULT 0, "
            ~ "owner_token BIGINT UNSIGNED NOT NULL DEFAULT 0, "
            ~ "expires_at DATETIME(6) NOT NULL DEFAULT '1970-01-01 00:00:00') ENGINE=InnoDB",
    ]),
];

/// Brings the login and characters databases up to `loginMigrations` and `characterMigrations`.
void migrateRealmDatabases(MySqlConnection login, MySqlConnection characters)
{
    migrateLoginDatabase(login);
    migrate!characterMigrations(characters, "characters");
}

/// Brings the login database up to `loginMigrations`.
void migrateLoginDatabase(MySqlConnection login)
{
    migrate!loginMigrations(login, "login");
}

/**
 * Runs each of `steps` the database has not recorded for this client version and `part`, in order, recording each
 * in `dmangos_migration`. The named lock, the database's own, makes a second server starting at once wait, then
 * find the steps done. A database may be shared by client versions (a login database is): each records its own.
 */
private void migrate(alias steps)(MySqlConnection db, string part)
{
    import std.exception : enforce;

    enum lock = "CONCAT('dmangos_schema.', DATABASE())";
    const got = db.query!("SELECT GET_LOCK(" ~ lock ~ ", 600)")();
    enforce(got.length && !got[0].isNull(0) && got[0].get!uint(0) == 1,
        "the " ~ part ~ " database: another server held its schema lock for ten minutes");
    scope (exit)
        db.query!("SELECT RELEASE_LOCK(" ~ lock ~ ")")();
    db.execute!("CREATE TABLE IF NOT EXISTS dmangos_migration (part VARCHAR(16) NOT NULL, "
        ~ "client TINYINT UNSIGNED NOT NULL, version INT UNSIGNED NOT NULL, name VARCHAR(255) NOT NULL, "
        ~ "applied TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP, PRIMARY KEY (part, client, version)) ENGINE=InnoDB "
        ~ "COMMENT='dmangos: the migrations of the server''s own (dmangos.world.data.database.schema) carried out'")();
    const uint client = clientVersion;
    const have = db.query!"SELECT IFNULL(MAX(version), 0) FROM dmangos_migration WHERE part = ? AND client = ?"(
        part, client)[0].get!uint(0);
    static foreach (step; steps)
        if (step.number > have)
        {
            info!"the %s database: migration %s, %s"(part, step.number, step.name);
            static foreach (statement; step.statements)
                db.execute!statement();
            db.execute!"INSERT INTO dmangos_migration (part, client, version, name) VALUES (?, ?, ?, ?)"(part, client,
                step.number, step.name);
        }
}

// Numbered from 1, none skipped or repeated.
static assert({
    foreach (steps; [characterMigrations, loginMigrations])
        foreach (i, ref step; steps)
            if (step.number != i + 1)
                return false;
    return true;
}());

// With DMANGOS_MIGRATION_TEST=library|connection, a scratch database made from sql/classiccharacters.sql (and
// sql/tbc-characters.sql for 2.4.3 and 3.3.5a): the migrations on it, as the characters and the login database, twice
// and from two connections. The second run finds them done.
unittest
{
    import dmangos.mysql : ConnectionInfo;
    import std.array : split;
    import std.process : environment;

    const named = environment.get("DMANGOS_MIGRATION_TEST");
    if (named is null)
        return;
    const parts = named.split("|");
    auto first = new MySqlConnection(ConnectionInfo.parse(parts[1]), parts[0]);
    auto second = new MySqlConnection(ConnectionInfo.parse(parts[1]), parts[0]);
    scope (exit)
    {
        first.close();
        second.close();
    }
    migrateRealmDatabases(first, first);
    migrateRealmDatabases(second, second);
    const uint client = clientVersion;
    const done = first.query!("SELECT part, COUNT(*) FROM dmangos_migration WHERE client = ? GROUP BY part "
        ~ "ORDER BY part")(client);
    assert(done.length == 2 && done[0].get!string(0) == "characters" && done[1].get!string(0) == "login");
    assert(done[0].get!uint(1) == characterMigrations.length && done[1].get!uint(1) == loginMigrations.length);
    foreach (made; ["dmangos_write_applied", "dmangos_character_name", "d_battlegroup_host"])
        assert(first.query!("SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = DATABASE() "
            ~ "AND table_name = ?")(made)[0].get!uint(0) == 1, made);
    static if (isWotlk)
        assert(first.query!("SELECT COUNT(*) FROM information_schema.columns WHERE table_schema = DATABASE() "
            ~ "AND table_name = 'characters' AND column_name = 'known_titles_3'")()[0].get!uint(0) == 1);
}

// The first migration of the characters database: every table and column the server made at start-up before it had
// migrations (2026-12-18), for this client version. Split by what keeps them.

private string[] characterBaseline()
{
    return baselineCharacters() ~ baselineWorldState() ~ baselineRewards() ~ baselineByVersion();
}

/// `CREATE TABLE IF NOT EXISTS name (columns) ENGINE=InnoDB` and `rest`.
private string table(string name, string columns, string rest = null)
{
    return "CREATE TABLE IF NOT EXISTS " ~ name ~ " (" ~ columns ~ ") ENGINE=InnoDB" ~ (rest.length ? " " ~ rest : "");
}

// The characters' own: names, guilds, social notes, transmog, the Legacy System, the write ledger.
private string[] baselineCharacters()
{
    return [
        // the names in use, one row each: a unique key arbitrates concurrent claims
        table("dmangos_character_name", "name VARCHAR(12) NOT NULL, guid INT UNSIGNED NOT NULL, PRIMARY KEY (name), "
            ~ "KEY (guid)", "DEFAULT CHARSET=utf8mb3 COLLATE=utf8mb3_general_ci "
            ~ "COMMENT='dmangos: the character names in use, claimed one statement at a time'"),
        "ALTER TABLE dmangos_character_name ADD COLUMN IF NOT EXISTS "
            ~ "claimed_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP",
        table("dmangos_guild_revision", "id TINYINT UNSIGNED NOT NULL, revision BIGINT UNSIGNED NOT NULL, "
            ~ "last_guild INT UNSIGNED NOT NULL, PRIMARY KEY (id)"),
        // 2.4.3's notes on friends (`character_social.note`, as the cores' 2.4.3 schemas have it)
        "ALTER TABLE character_social ADD COLUMN IF NOT EXISTS note VARCHAR(48) NOT NULL DEFAULT ''",
        table("dmangos_player_summons", "player INT UNSIGNED NOT NULL PRIMARY KEY, "
            ~ "state MEDIUMTEXT CHARACTER SET ascii NOT NULL"),
        table("dmangos_gm_session", "player INT UNSIGNED NOT NULL PRIMARY KEY, "
            ~ "state TEXT CHARACTER SET ascii NOT NULL"),
        table("dmangos_party_summon_offer", "player INT UNSIGNED NOT NULL PRIMARY KEY, "
            ~ "sequence BIGINT UNSIGNED NOT NULL, state TEXT CHARACTER SET ascii NOT NULL"),
        table("dmangos_equipment_set", "player INT UNSIGNED NOT NULL, set_index TINYINT UNSIGNED NOT NULL, "
            ~ "name VARCHAR(64) NOT NULL, icon VARCHAR(128) NOT NULL, items TEXT CHARACTER SET ascii NOT NULL, "
            ~ "PRIMARY KEY (player, set_index)"),
        table("dmangos_character_glyph", "player INT UNSIGNED NOT NULL, slot TINYINT UNSIGNED NOT NULL, "
            ~ "glyph INT UNSIGNED NOT NULL, PRIMARY KEY (player, slot)"),
        table("dmangos_talent_group", "player INT UNSIGNED NOT NULL PRIMARY KEY, "
            ~ "state TEXT CHARACTER SET ascii NOT NULL"),
        table("dmangos_item_refund", "item INT UNSIGNED NOT NULL PRIMARY KEY, player INT UNSIGNED NOT NULL, "
            ~ "money INT UNSIGNED NOT NULL, extended_cost INT UNSIGNED NOT NULL, played INT UNSIGNED NOT NULL, "
            ~ "KEY (player)"),
        table("dmangos_achievement", "player INT UNSIGNED NOT NULL, achievement INT UNSIGNED NOT NULL, "
            ~ "date INT UNSIGNED NOT NULL, PRIMARY KEY (player, achievement)"),
        table("dmangos_achievement_progress", "player INT UNSIGNED NOT NULL, criteria INT UNSIGNED NOT NULL, "
            ~ "counter BIGINT UNSIGNED NOT NULL, date INT UNSIGNED NOT NULL, PRIMARY KEY (player, criteria)"),
        // transmog's looks and the Legacy System's
        table("dmangos_appearance", "owner INT UNSIGNED NOT NULL, entry INT UNSIGNED NOT NULL, "
            ~ "PRIMARY KEY (owner, entry)"),
        table("dmangos_item_look", "item INT UNSIGNED NOT NULL PRIMARY KEY, player INT UNSIGNED NOT NULL, "
            ~ "entry INT UNSIGNED NOT NULL, KEY (player)"),
        table("dmangos_legacy", "account INT UNSIGNED NOT NULL, id INT UNSIGNED NOT NULL, "
            ~ "hardcore TINYINT UNSIGNED NOT NULL, PRIMARY KEY (account, id, hardcore)"),
        table("dmangos_temporary_counter", "realm INT UNSIGNED NOT NULL, next_counter BIGINT UNSIGNED NOT NULL, "
            ~ "PRIMARY KEY (realm)"),
        table("dmangos_item_settlement", "token CHAR(36) CHARACTER SET ascii COLLATE ascii_bin PRIMARY KEY"),
        // the write ledger (`WorldDatabase.applying`) and who writes each character
        table("`dmangos_character_owner`", "`guid` INT UNSIGNED NOT NULL, `stream` INT UNSIGNED NOT NULL, "
            ~ "PRIMARY KEY (`guid`)",
            "DEFAULT CHARSET=utf8 COMMENT='dmangos: the write stream that plays each character'"),
        table("`dmangos_write_applied`", "`stream` INT UNSIGNED NOT NULL, `seq` BIGINT UNSIGNED NOT NULL, "
            ~ "PRIMARY KEY (`stream`)",
            "DEFAULT CHARSET=utf8 COMMENT='dmangos: the newest write of each stream carried out'"),
    ];
}

// What a realm's world keeps across restarts: pools, instances, scripts, the services' checkpoints.
private string[] baselineWorldState()
{
    string[] s = [
        table("dmangos_creature_pool", "realm INT UNSIGNED NOT NULL, pool INT UNSIGNED NOT NULL, "
            ~ "spawn INT UNSIGNED NOT NULL, due BIGINT NOT NULL, revision BIGINT UNSIGNED NOT NULL, "
            ~ "PRIMARY KEY (realm, pool)"),
        table("dmangos_gameobject_pool", "realm INT UNSIGNED NOT NULL, pool INT UNSIGNED NOT NULL, "
            ~ "revision BIGINT UNSIGNED NOT NULL, placements MEDIUMTEXT CHARACTER SET ascii NOT NULL, "
            ~ "PRIMARY KEY (realm, pool)"),
        table("dmangos_instance_chest", "instance INT UNSIGNED NOT NULL, spawn INT UNSIGNED NOT NULL, "
            ~ "expires_at BIGINT NOT NULL, loot MEDIUMTEXT CHARACTER SET ascii NOT NULL, "
            ~ "PRIMARY KEY (instance, spawn)"),
        table("dmangos_instance_corpse", "instance INT UNSIGNED NOT NULL, spawn INT UNSIGNED NOT NULL, "
            ~ "expires_at BIGINT NOT NULL, state MEDIUMTEXT CHARACTER SET ascii NOT NULL, "
            ~ "PRIMARY KEY (instance, spawn), KEY (expires_at)"),
        table("dmangos_instance_extend", "guid INT UNSIGNED NOT NULL, instance INT UNSIGNED NOT NULL, "
            ~ "state TINYINT UNSIGNED NOT NULL, PRIMARY KEY (guid, instance), KEY (instance)"),
        table("dmangos_pickpocket", "instance INT UNSIGNED NOT NULL, spawn INT UNSIGNED NOT NULL, "
            ~ "restock_at BIGINT NOT NULL, loot MEDIUMTEXT CHARACTER SET ascii NOT NULL, "
            ~ "PRIMARY KEY (instance, spawn)"),
        table("dmangos_quest_actor", "realm INT UNSIGNED NOT NULL, actor BIGINT UNSIGNED NOT NULL, "
            ~ "map INT UNSIGNED NOT NULL, home BIGINT UNSIGNED NOT NULL, player BIGINT UNSIGNED NOT NULL, "
            ~ "saved_at BIGINT NOT NULL, state MEDIUMTEXT CHARACTER SET ascii NOT NULL, PRIMARY KEY (realm, actor)"),
        table("dmangos_dungeon_fight", "instance INT UNSIGNED NOT NULL, spawn INT UNSIGNED NOT NULL, "
            ~ "state MEDIUMTEXT CHARACTER SET ascii NOT NULL, PRIMARY KEY (instance, spawn)"),
        table("dmangos_script_credit", "realm INT UNSIGNED NOT NULL, origin SMALLINT UNSIGNED NOT NULL, "
            ~ "sequence BIGINT UNSIGNED NOT NULL, player INT UNSIGNED NOT NULL, kind TINYINT UNSIGNED NOT NULL, "
            ~ "quest INT UNSIGNED NOT NULL, rewarder BIGINT UNSIGNED NOT NULL, applied BOOLEAN NOT NULL DEFAULT FALSE, "
            ~ "PRIMARY KEY (realm, origin, sequence), KEY pending (realm, applied, sequence), KEY (player)"),
        table("dmangos_gameplay_sequence", "realm INT UNSIGNED NOT NULL, node SMALLINT UNSIGNED NOT NULL, "
            ~ "reserved BIGINT UNSIGNED NOT NULL, PRIMARY KEY (realm, node)"),
        table("dmangos_outdoor_script", "realm INT UNSIGNED NOT NULL, origin SMALLINT UNSIGNED NOT NULL, "
            ~ "sequence BIGINT UNSIGNED NOT NULL, map INT UNSIGNED NOT NULL, home BIGINT UNSIGNED NOT NULL, "
            ~ "`cursor` INT UNSIGNED NOT NULL, state TEXT CHARACTER SET ascii NOT NULL, "
            ~ "PRIMARY KEY (realm, origin, sequence)"),
        table("dmangos_outdoor_world_state", "realm INT UNSIGNED NOT NULL, map INT UNSIGNED NOT NULL, "
            ~ "id INT UNSIGNED NOT NULL, value INT NOT NULL, PRIMARY KEY (realm, map, id)"),
        table("dmangos_outdoor_summon", "realm INT UNSIGNED NOT NULL, origin SMALLINT UNSIGNED NOT NULL, "
            ~ "sequence BIGINT UNSIGNED NOT NULL, `cursor` INT UNSIGNED NOT NULL, ordinal INT UNSIGNED NOT NULL, "
            ~ "map INT UNSIGNED NOT NULL, home BIGINT UNSIGNED NOT NULL, state TEXT CHARACTER SET ascii NOT NULL, "
            ~ "actor BIGINT UNSIGNED NOT NULL DEFAULT 0, kind TINYINT UNSIGNED NOT NULL DEFAULT 0, "
            ~ "PRIMARY KEY (realm, origin, sequence, `cursor`, ordinal)"),
        "ALTER TABLE dmangos_outdoor_summon ADD COLUMN IF NOT EXISTS kind TINYINT UNSIGNED NOT NULL DEFAULT 0",
        table("dmangos_bg_match_checkpoint", "realm INT UNSIGNED NOT NULL, map INT UNSIGNED NOT NULL, "
            ~ "instance INT UNSIGNED NOT NULL, revision BIGINT UNSIGNED NOT NULL, saved_at BIGINT NOT NULL, "
            ~ "state LONGTEXT NOT NULL, PRIMARY KEY (realm, instance), KEY recent (realm, map, saved_at)"),
    ];
    // the services' (`checkpointedServices`): a service added there needs a migration with its table
    foreach (name; ["dmangos_channel_checkpoint", "dmangos_bg_queue_checkpoint", "dmangos_weather_checkpoint",
            "dmangos_group_checkpoint", "dmangos_war_effort_checkpoint"])
        s ~= table(name, "realm INT UNSIGNED NOT NULL, revision BIGINT UNSIGNED NOT NULL, saved_at BIGINT NOT NULL, "
            ~ "node SMALLINT UNSIGNED NOT NULL, state LONGTEXT NOT NULL, PRIMARY KEY (realm)");
    return s;
}

// Rewards and loot, each paid once: battlegrounds', arenas', loot's.
private string[] baselineRewards()
{
    return [
        table("dmangos_bg_result", "realm INT UNSIGNED NOT NULL, instance INT UNSIGNED NOT NULL, "
            ~ "winner TINYINT UNSIGNED NOT NULL, bracket TINYINT UNSIGNED NOT NULL, type TINYINT UNSIGNED NOT NULL, "
            ~ "scores LONGTEXT NOT NULL, PRIMARY KEY (realm, instance)"),
        table("dmangos_bg_reward", "realm INT UNSIGNED NOT NULL, instance INT UNSIGNED NOT NULL, "
            ~ "player INT UNSIGNED NOT NULL, reward TEXT NOT NULL, paid BOOLEAN NOT NULL DEFAULT FALSE, "
            ~ "PRIMARY KEY (realm, instance, player), KEY pending (paid, player)"),
        // an objective's rewards during the match: a table of their own, so the final rewards' rows stay as they are
        table("dmangos_bg_event_reward", "realm INT UNSIGNED NOT NULL, instance INT UNSIGNED NOT NULL, "
            ~ "event BIGINT UNSIGNED NOT NULL, player INT UNSIGNED NOT NULL, reward TEXT NOT NULL, "
            ~ "paid BOOLEAN NOT NULL DEFAULT FALSE, PRIMARY KEY (realm, instance, event, player), "
            ~ "KEY pending (paid, player)"),
        table("dmangos_arena_result", "realm INT UNSIGNED NOT NULL, instance INT UNSIGNED NOT NULL, "
            ~ "team INT UNSIGNED NOT NULL, won TINYINT UNSIGNED NOT NULL, rating_change INT NOT NULL, "
            ~ "opponent_rating INT UNSIGNED NOT NULL, players TEXT NOT NULL, "
            ~ "applied TINYINT UNSIGNED NOT NULL DEFAULT 0, PRIMARY KEY (realm, instance, team)",
            "COMMENT='dmangos: 2.4.3 rated arena results, written by the match, applied by the team''s realm'"),
        table("dmangos_arena_forfeit", "realm INT UNSIGNED NOT NULL, instance INT UNSIGNED NOT NULL, "
            ~ "player INT UNSIGNED NOT NULL, team INT UNSIGNED NOT NULL, opponent_rating INT UNSIGNED NOT NULL, "
            ~ "applied TINYINT UNSIGNED NOT NULL DEFAULT 0, PRIMARY KEY (realm, instance, player)",
            "COMMENT='dmangos: 2.4.3 rated arena invitations left, written by the queue, applied by the team''s "
            ~ "realm'"),
        table("dmangos_group_loot_turn", "id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT, group_id INT UNSIGNED NOT NULL, "
            ~ "node SMALLINT UNSIGNED NOT NULL, drop_token BIGINT UNSIGNED NOT NULL, "
            ~ "assigned BIGINT UNSIGNED NOT NULL, "
            ~ "next_looter BIGINT UNSIGNED NOT NULL, member_order VARCHAR(448) NOT NULL, recorded_at BIGINT NOT NULL, "
            ~ "PRIMARY KEY (id), UNIQUE KEY drop_identity (group_id, node, drop_token), "
            ~ "KEY group_order (group_id, id), KEY group_expiry (group_id, recorded_at)"),
        table("dmangos_loot_coin", "issuer SMALLINT UNSIGNED NOT NULL, token BIGINT UNSIGNED NOT NULL, "
            ~ "player INT UNSIGNED NOT NULL, copper INT UNSIGNED NOT NULL, paid_at BIGINT NOT NULL DEFAULT 0, "
            ~ "PRIMARY KEY (issuer, token, player), KEY pending_player (player, paid_at), "
            ~ "KEY paid_at (paid_at, player)"),
        table("dmangos_loot_award", "token BIGINT UNSIGNED NOT NULL, loot BIGINT UNSIGNED NOT NULL, "
            ~ "map_id INT UNSIGNED NOT NULL, slot TINYINT UNSIGNED NOT NULL, player INT UNSIGNED NOT NULL, "
            ~ "result TINYINT UNSIGNED NOT NULL, recorded_at BIGINT NOT NULL, "
            ~ "PRIMARY KEY (token, loot, map_id, slot, player), KEY player_age (player, recorded_at)"),
    ];
}

// 3.3.5a: a row by dungeon copy, gone with it (`InstanceStatements.deleteInstance`); none on the others.
private string[] titanRunes()
{
    static if (isWotlk)
        return [table("dmangos_titan_rune", "instance INT UNSIGNED NOT NULL, level TINYINT UNSIGNED NOT NULL, "
            ~ "health INT UNSIGNED NOT NULL, damage INT UNSIGNED NOT NULL, PRIMARY KEY (instance)")];
    else
        return null;
}

// What only 2.4.3 and 3.3.5a have.
private string[] baselineByVersion()
{
    string[] s;
    static if (isTbc)
        s ~= "ALTER TABLE dmangos_guild_revision ADD COLUMN IF NOT EXISTS "
            ~ "last_arena_team INT UNSIGNED NOT NULL DEFAULT 0";
    static if (isWotlk)
        s ~= [
            // the raid difficulty: a player's, a group's
            "ALTER TABLE characters ADD COLUMN IF NOT EXISTS raid_difficulty TINYINT UNSIGNED NOT NULL DEFAULT 0",
            "ALTER TABLE `groups` ADD COLUMN IF NOT EXISTS raid_difficulty TINYINT UNSIGNED NOT NULL DEFAULT 0",
            // the Dungeon Finder's groups: their dungeon (its slot); each member's role, and random dungeon (or 0)
            "ALTER TABLE `groups` ADD COLUMN IF NOT EXISTS dungeon_slot INT UNSIGNED NOT NULL DEFAULT 0, "
                ~ "ADD COLUMN IF NOT EXISTS dungeon_flags TINYINT UNSIGNED NOT NULL DEFAULT 0",
            "ALTER TABLE group_member ADD COLUMN IF NOT EXISTS dungeon_role TINYINT UNSIGNED NOT NULL DEFAULT 0, "
                ~ "ADD COLUMN IF NOT EXISTS dungeon_random INT UNSIGNED NOT NULL DEFAULT 0",
            // titles past bit 63 (`CharTitles.dbc` bit indexes to 191: `PLAYER__FIELD_KNOWN_TITLES`' six words)
            "ALTER TABLE characters ADD COLUMN IF NOT EXISTS known_titles_2 BIGINT UNSIGNED NOT NULL DEFAULT 0, "
                ~ "ADD COLUMN IF NOT EXISTS known_titles_3 BIGINT UNSIGNED NOT NULL DEFAULT 0, "
                ~ "ADD COLUMN IF NOT EXISTS bonus_battle_win_day INT UNSIGNED NOT NULL DEFAULT 0",
            // the calendar (`dmangos.world.character.calendarstore`)
            table("dmangos_calendar_event", "id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY, "
                ~ "creator INT UNSIGNED NOT NULL, guild INT UNSIGNED NOT NULL, title VARCHAR(255) NOT NULL, "
                ~ "description VARCHAR(1023) NOT NULL, type TINYINT UNSIGNED NOT NULL, dungeon INT NOT NULL, "
                ~ "flags INT UNSIGNED NOT NULL, date BIGINT NOT NULL, lock_date BIGINT NOT NULL, KEY (creator), "
                ~ "KEY (guild), KEY (date)", "DEFAULT CHARSET=utf8mb3"),
            table("dmangos_calendar_invite", "event INT UNSIGNED NOT NULL, invitee INT UNSIGNED NOT NULL, "
                ~ "sender INT UNSIGNED NOT NULL, status TINYINT UNSIGNED NOT NULL, "
                ~ "moderation TINYINT UNSIGNED NOT NULL, "
                ~ "response_date BIGINT NOT NULL, note VARCHAR(255) NOT NULL, PRIMARY KEY (event, invitee), "
                ~ "KEY (invitee)", "DEFAULT CHARSET=utf8mb3"),
        ];
    return s;
}
