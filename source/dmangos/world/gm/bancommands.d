/**
 * Bans looked up (`.ban list`, `.ban info`): those in force, of accounts and of addresses; an account's history,
 * found by its name or one of its characters'.
 *
 * Each command is a function here taking a `GmCall` (`dmangos.world.gm.call`); the services it uses are its
 * parameters. The catalog (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.bancommands;

import std.format : format;

import dmangos.auth.database : BanRecord, LoginDatabase;
import dmangos.world.data.database : WorldDatabase;
import dmangos.world.gm.call;
import dmangos.world.gm.commands;

/// A ban's line: its target, when, how long, by whom, why.
private string banLine(const ref BanRecord ban, long now, bool showTarget)
{
    const until = ban.expiresAt == ban.bannedAt ? "permanent"
        : ban.expiresAt <= now ? "expired " ~ dateTimeString(ban.expiresAt)
        : "until " ~ dateTimeString(ban.expiresAt);
    return format!"%s%s, %s, by %s: %s%s"(showTarget ? ban.target ~ ": " : "", dateTimeString(ban.bannedAt), until,
        ban.bannedBy, ban.reason.length ? ban.reason : "no reason", ban.active ? "" : " (lifted)");
}

/// `.ban list [accounts|ips]`: the bans in force (both kinds without an argument).
Result handleBanListCommand(GmCall gm, LoginDatabase logins, Nullable!string which)
{
    const kind = which.isNull ? "" : which.get;
    if (kind.length && kind != "accounts" && kind != "ips")
        return Result.syntax;
    size_t shown;
    if (kind != "ips")
    {
        gm.ok("Accounts banned");
        foreach (ref ban; logins.accountBansInForce())
        {
            gm.info(banLine(ban, gm.unixTime, showTarget: true));
            ++shown;
        }
    }
    if (kind != "accounts")
    {
        gm.ok("Addresses banned");
        foreach (ref ban; logins.ipBansInForce())
        {
            gm.info(banLine(ban, gm.unixTime, showTarget: true));
            ++shown;
        }
    }
    if (shown == 0)
        gm.say("No bans in force.");
    return Result.done;
}

/// `.ban info <account|character>`: an account's bans, lifted or not (found by its name, or a character's).
Result handleBanInfoCommand(GmCall gm, LoginDatabase logins, WorldDatabase database, string name)
{
    import dmangos.world.core.names : normalizedName;

    uint account;
    string accountName;
    const found = logins.findAccount(name);
    if (!found.isNull)
    {
        account = found.get.id;
        accountName = found.get.username;
    }
    else
    {
        const owner = database.characterOwner(database.characterGuid(normalizedName(name)));
        if (owner.isNull)
        {
            gm.fail(format!"No account or character %s."(name));
            return Result.done;
        }
        account = owner.get.account;
        accountName = format!"of %s"(name);
    }
    const bans = logins.accountBanHistory(account);
    gm.ok(format!"Bans of account %s"(accountName));
    foreach (ref ban; bans)
        gm.info(banLine(ban, gm.unixTime, showTarget: false));
    if (bans.length == 0)
        gm.say("None.");
    return Result.done;
}
