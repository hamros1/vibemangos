/**
 * The login database: everything the login server reads and writes.
 *
 * `LoginDatabase` describes operations rather than tables. Its production
 * implementation is `MySqlLoginDatabase`, which works on an unmodified
 * CMaNGOS `realmd` schema. `MemoryLoginDatabase` keeps the same data in
 * associative arrays with the same rules, so the protocol tests run without
 * a server.
 */
module dmangos.auth.database;

import std.algorithm.iteration : filter;
import std.algorithm.searching : canFind;
import std.algorithm.sorting : sort;
import std.array : array;
import std.conv : to;
import std.datetime.systime : Clock;
import std.exception : enforce;
import std.typecons : Nullable, nullable;

import dmangos.crypto.srp6 : sessionKeyLength;
import dmangos.auth.accounts;
import dmangos.auth.realms : RealmRecord;

import dmangos.auth.staffroles : GmAccess, defaultRoleGrants;

/// Name recorded in `banned_by` for automatic bans.
enum autoBanAuthor = "dmangos realmd";

/// See the module documentation.
/// The login database, as a role of the world context (the moderation commands reach it through a character).
interface LoginHost
{
    ///
    LoginDatabase loginDatabase();
}

/// A ban as the moderation commands show it: what was banned (an account's name, an address), when, until when (the
/// same: for good), by whom, why, and whether it is still on (not lifted).
struct BanRecord
{
    string target;
    long bannedAt, expiresAt;
    string bannedBy, reason;
    bool active = true;
}

///
interface LoginDatabase
{
    /// The account named `username` (case-insensitive), with its current ban state.
    Nullable!Account findAccount(string username);

    /// Whether `ip` has an active entry in `ip_banned`.
    bool isIpBanned(string ip);

    /// Stores the session key after a successful login, resets `failed_logins` and logs to `account_logons`.
    void recordLogin(uint accountId, in ubyte[sessionKeyLength] sessionKey, string ip, ClientDetails client);

    /// Increments `failed_logins`. Returns: the new count.
    uint recordFailedLogin(uint accountId);

    /// Bans an account. `seconds` = 0 bans permanently.
    void banAccount(uint accountId, uint seconds, string bannedBy, string reason);

    /// Lifts every active ban on an account.
    void unbanAccount(uint accountId, string unbannedBy);

    /// Bans an IP address. `seconds` = 0 bans permanently.
    void banIp(string ip, uint seconds, string bannedBy, string reason);

    /// Removes every ban on an IP address.
    void unbanIp(string ip);

    /// Every ban of an account, lifted or not, the newest first.
    BanRecord[] accountBanHistory(uint accountId);

    /// The account bans in force (each with its account's name), the newest first.
    BanRecord[] accountBansInForce();

    /// The address bans in force, the newest first.
    BanRecord[] ipBansInForce();

    /// The `realmlist` rows that are not flagged invalid.
    RealmRecord[] loadRealms();

    /// `realmcharacters.numchars` per realm id for an account.
    ubyte[uint] characterCounts(uint accountId);

    /// Creates an account. Throws if the name is invalid or taken.
    Account createAccount(string username, string password, string role = null);

    /// Replaces an account's salt and verifier.
    void setPassword(string username, string password);

    GmAccess staffAccessFor(uint accountId);
    bool changeRole(string username, string role, bool grant);

    /// Every account, by id.
    Account[] listAccounts();
}

/// Checks shared by every implementation of `createAccount`/`setPassword`.
void validateNewCredentials(string username, string password)
{
    enforce(isValidAccountName(username), "account names must be 1-16 characters long");
    enforce(isValidPassword(password), "passwords must be 1-16 characters long");
}

/// A `LoginDatabase` held in memory, following the same rules as the MySQL tables.
class MemoryLoginDatabase : LoginDatabase
{
    private static struct BanRow
    {
        long bannedAt;
        long expiresAt;
        bool active = true;
        string bannedBy, reason;

        bool permanent() const pure nothrow @nogc @safe
        {
            return expiresAt == bannedAt;
        }

        bool inForce(long now) const pure nothrow @nogc @safe
        {
            return active && (permanent || expiresAt > now);
        }
    }

    private
    {
        Account[string] accounts;   // by canonical name
        BanRow[][uint] accountBans; // by account id
        BanRow[][string] ipBans;    // by address
        ubyte[uint][uint] characters; // account id -> realm id -> count
        uint nextId = 1;
    }

    /// The realm rows `loadRealms` returns. Tests fill this directly.
    RealmRecord[] realms;

    /// Login records, newest last, as `account_logons` would hold them.
    string[] logons;

    /// The clock used for bans. Tests may replace it.
    long delegate() @safe now;

    invariant (nextId > accounts.length, "ids are allocated past every existing account");

    this()
    {
        now = () @safe => Clock.currTime.toUnixTime;
    }

    Nullable!Account findAccount(string username)
    {
        auto account = canonicalAccountName(username) in accounts;
        if (account is null)
            return Nullable!Account.init;

        Account result = *account;
        result.ban = BanState.none;
        foreach (ban; accountBans.get(result.id, null))
        {
            if (!ban.inForce(now()))
                continue;
            if (ban.permanent)
                result.ban = BanState.banned;
            else if (result.ban == BanState.none)
                result.ban = BanState.suspended;
        }
        return nullable(result);
    }

    bool isIpBanned(string ip)
    {
        return ipBans.get(ip, null).canFind!(ban => ban.inForce(now()));
    }

    void recordLogin(uint accountId, in ubyte[sessionKeyLength] sessionKey, string ip, ClientDetails client)
    {
        auto account = byId(accountId);
        account.sessionKey = sessionKey.dup;
        account.failedLogins = 0;
        logons ~= account.username ~ "@" ~ ip ~ " (" ~ client.locale ~ " " ~ client.os ~ " " ~ client.platform ~ ")";
    }

    uint recordFailedLogin(uint accountId)
    {
        return ++byId(accountId).failedLogins;
    }

    void banAccount(uint accountId, uint seconds, string bannedBy, string reason)
    {
        const at = now();
        accountBans[accountId] ~= BanRow(at, at + seconds, true, bannedBy, reason);
    }

    void unbanAccount(uint accountId, string unbannedBy)
    {
        foreach (ref ban; accountBans.get(accountId, null))
            ban.active = false;
    }

    void banIp(string ip, uint seconds, string bannedBy, string reason)
    {
        const at = now();
        ipBans[ip] ~= BanRow(at, at + seconds, true, bannedBy, reason);
    }

    void unbanIp(string ip)
    {
        ipBans.remove(ip);
    }

    BanRecord[] accountBanHistory(uint accountId)
    {
        import std.algorithm.sorting : sort;

        BanRecord[] bans;
        foreach (ban; accountBans.get(accountId, null))
            bans ~= BanRecord(byId(accountId).username, ban.bannedAt, ban.expiresAt, ban.bannedBy, ban.reason, ban.active);
        bans.sort!((a, b) => a.bannedAt > b.bannedAt);
        return bans;
    }

    BanRecord[] accountBansInForce()
    {
        import std.algorithm.sorting : sort;

        BanRecord[] bans;
        foreach (id, list; accountBans)
            foreach (ban; list)
                if (ban.inForce(now()))
                    bans ~= BanRecord(byId(id).username, ban.bannedAt, ban.expiresAt, ban.bannedBy, ban.reason);
        bans.sort!((a, b) => a.bannedAt > b.bannedAt);
        return bans;
    }

    BanRecord[] ipBansInForce()
    {
        import std.algorithm.sorting : sort;

        BanRecord[] bans;
        foreach (ip, list; ipBans)
            foreach (ban; list)
                if (ban.inForce(now()))
                    bans ~= BanRecord(ip, ban.bannedAt, ban.expiresAt, ban.bannedBy, ban.reason);
        bans.sort!((a, b) => a.bannedAt > b.bannedAt);
        return bans;
    }

    RealmRecord[] loadRealms()
    {
        return realms.filter!(realm => (realm.realmflags & 1) == 0).array;
    }

    ubyte[uint] characterCounts(uint accountId)
    {
        return characters.get(accountId, null).dup;
    }

    /// Sets `realmcharacters.numchars`, which the world server maintains in a real deployment.
    void setCharacterCount(uint accountId, uint realmId, ubyte count)
    {
        characters[accountId][realmId] = count;
    }

    /// Locks an account to an IP address (`account.locked`/`lockedIp`).
    void lockAccount(string username, string ip)
    {
        auto account = byName(username);
        account.locked = true;
        account.lockedIp = ip;
    }

    /// Replaces an account's stored credentials, as if the `s`/`v` columns had been corrupted.
    void breakCredentials(string username)
    {
        byName(username).credentialsValid = false;
    }

    private GmAccess[uint] accessByAccount;

    Account createAccount(string username, string password, string role = null)
    {
        validateNewCredentials(username, password);
        immutable name = canonicalAccountName(username);
        enforce(name !in accounts, "account '" ~ name ~ "' already exists");

        const credentials = makeCredentials(name, password);
        Account account;
        account.id = nextId++;
        account.username = name;
        enforce(!role.length || defaultRoleGrants(role).length, "Unknown staff role.");
        account.salt = credentials.salt;
        account.verifier = credentials.verifier;
        account.credentialsValid = true;
        accounts[name] = account;
        if (role.length)
            changeRole(name, role, true);
        return account;
    }

    void setPassword(string username, string password)
    {
        validateNewCredentials(username, password);
        auto account = byName(username);
        const credentials = makeCredentials(account.username, password);
        account.salt = credentials.salt;
        account.verifier = credentials.verifier;
        account.credentialsValid = true;
    }

    GmAccess staffAccessFor(uint accountId)
    {
        return accessByAccount.get(accountId, GmAccess.init);
    }

    bool changeRole(string username, string role, bool grant)
    {
        import std.algorithm.mutation : remove;
        import std.algorithm.searching : canFind;

        if (!defaultRoleGrants(role).length)
            return false;
        const id = byName(username).id;
        auto access = staffAccessFor(id);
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
        accessByAccount[id] = access;
        return true;
    }

    Account[] listAccounts()
    {
        auto all = accounts.values;
        all.sort!((a, b) => a.id < b.id);
        return all;
    }

    private Account* byName(string username)
    {
        auto account = canonicalAccountName(username) in accounts;
        enforce(account !is null, "no account named '" ~ canonicalAccountName(username) ~ "'");
        return account;
    }

    private Account* byId(uint id)
    {
        foreach (ref account; accounts)
            if (account.id == id)
                return &account;
        throw new Exception("no account with id " ~ id.to!string);
    }
}

unittest
{
    import std.exception : assertThrown;

    long clock = 1000;
    auto db = new MemoryLoginDatabase;
    db.now = () @safe => clock;

    const thrall = db.createAccount("Thrall", "Lok'tar", "game-master");
    assert(thrall.username == "THRALL" && thrall.id == 1 && thrall.credentialsValid);
    assert(!db.findAccount("thrall").isNull);
    assert(db.findAccount("jaina").isNull);
    assertThrown(db.createAccount("THRALL", "other"));
    assertThrown(db.createAccount("x", ""));

    // Temporary bans expire; permanent ones (expires_at = banned_at) do not; unbanning lifts both.
    db.banAccount(thrall.id, 60, "test", "test");
    assert(db.findAccount("thrall").get.ban == BanState.suspended);
    clock += 61;
    assert(db.findAccount("thrall").get.ban == BanState.none);
    db.banAccount(thrall.id, 0, "test", "test");
    clock += 1_000_000;
    assert(db.findAccount("thrall").get.ban == BanState.banned);
    db.unbanAccount(thrall.id, "test");
    assert(db.findAccount("thrall").get.ban == BanState.none);

    db.banIp("1.2.3.4", 10, "test", "test");
    assert(db.isIpBanned("1.2.3.4") && !db.isIpBanned("4.3.2.1"));
    clock += 11;
    assert(!db.isIpBanned("1.2.3.4"));

    assert(db.recordFailedLogin(thrall.id) == 1);
    assert(db.recordFailedLogin(thrall.id) == 2);
    ubyte[sessionKeyLength] key = 9;
    db.recordLogin(thrall.id, key, "10.0.0.1", ClientDetails("enUS", "Win", "x86"));
    assert(db.findAccount("thrall").get.failedLogins == 0);
    assert(db.findAccount("thrall").get.sessionKey == key[]);

    db.realms = [RealmRecord(1, "Live"), RealmRecord(2, "Hidden", "127.0.0.1", 8085, 0, 0x01)];
    assert(db.loadRealms().length == 1, "realms flagged invalid (0x01) are never loaded");
}

/// Bans listed: those in force (an expired or lifted one not), and an account's whole history, the newest first.
unittest
{
    auto db = new MemoryLoginDatabase;
    long clock = 1000;
    db.now = () @safe => clock;
    const a = db.createAccount("ALICE", "secret").id, b = db.createAccount("BOB", "secret").id;
    db.banAccount(a, 60, "GM", "spam");
    clock = 1100;
    db.banAccount(a, 0, "GM", "again");
    db.banAccount(b, 3600, "GM", "botting");
    db.unbanAccount(b, "GM");
    db.banIp("10.0.0.1", 0, "GM", "proxy");
    const inForce = db.accountBansInForce();
    assert(inForce.length == 1 && inForce[0].target == "ALICE" && inForce[0].reason == "again", "expired, lifted: not");
    const history = db.accountBanHistory(a);
    assert(history.length == 2 && history[0].reason == "again" && history[1].reason == "spam");
    assert(!db.accountBanHistory(b)[0].active);
    assert(db.ipBansInForce().length == 1 && db.ipBansInForce()[0].target == "10.0.0.1");
}
