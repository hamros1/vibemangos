/**
 * Bans looked up (`.ban list`, `.ban info`): those in force, of accounts and of addresses; an account's history,
 * found by its name or one of its characters'.
 *
 * Each command's action is a function here taking first the player who typed it (`gm`); the catalog
 * (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.bancommands;

import std.format : format;

import dmangos.auth.database : BanRecord;
import dmangos.world.character : Character;
import dmangos.world.gm.commands;

/// A ban's line: its target, when, how long, by whom, why.
private string banLine(Character gm, const ref BanRecord ban, bool showTarget)
{
    const until = ban.expiresAt == ban.bannedAt ? "permanent"
        : ban.expiresAt <= gm.env.unixTime ? "expired " ~ dateTimeString(ban.expiresAt)
        : "until " ~ dateTimeString(ban.expiresAt);
    return format!"%s%s, %s, by %s: %s%s"(showTarget ? ban.target ~ ": " : "", dateTimeString(ban.bannedAt), until,
        ban.bannedBy, ban.reason.length ? ban.reason : "no reason", ban.active ? "" : " (lifted)");
}

/// `.ban list [accounts|ips]`: the bans in force (both kinds without an argument).
bool handleBanListCommand(Character gm, Nullable!string which)
{
    const kind = which.isNull ? "" : which.get;
    if (kind.length && kind != "accounts" && kind != "ips")
        return false;
    auto logins = gm.logins.loginDatabase;
    size_t shown;
    if (kind != "ips")
    {
        gm.greenSystemMessage("Accounts banned");
        foreach (ref ban; logins.accountBansInForce())
        {
            gm.blueSystemMessage(gm.banLine(ban, true));
            ++shown;
        }
    }
    if (kind != "accounts")
    {
        gm.greenSystemMessage("Addresses banned");
        foreach (ref ban; logins.ipBansInForce())
        {
            gm.blueSystemMessage(gm.banLine(ban, true));
            ++shown;
        }
    }
    if (shown == 0)
        gm.systemMessage("No bans in force.");
    return true;
}

/// `.ban info <account|character>`: an account's bans, lifted or not (found by its name, or a character's).
bool handleBanInfoCommand(Character gm, string name)
{
    import dmangos.world.core.names : normalizedName;

    auto logins = gm.logins.loginDatabase;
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
        const owner = gm.env.worldDatabase.characterOwner(gm.env.worldDatabase.characterGuid(normalizedName(name)));
        if (owner.isNull)
        {
            gm.redSystemMessage(format!"No account or character %s."(name));
            return true;
        }
        account = owner.get.account;
        accountName = format!"of %s"(name);
    }
    const bans = logins.accountBanHistory(account);
    gm.greenSystemMessage(format!"Bans of account %s"(accountName));
    foreach (ref ban; bans)
        gm.blueSystemMessage(gm.banLine(ban, false));
    if (bans.length == 0)
        gm.systemMessage("None.");
    return true;
}
