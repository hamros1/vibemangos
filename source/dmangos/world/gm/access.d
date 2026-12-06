/**
 * In-game role inspection and administration.
 *
 * `.access`: one's own roles and capabilities, and roles granted to and revoked from accounts.
 *
 * Each command is a function here taking a `GmCall` (`dmangos.world.gm.call`); the services it uses are its
 * parameters. The catalog (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.access;

import dmangos.world.gm.call;

public import dmangos.auth.staffroles : GmAccess;
import dmangos.world.data.database : WorldDatabase;

/// The account's staff access; none if the database cannot be read.
GmAccess readGmAccess(WorldDatabase database, uint accountId)
{
    import dmangos.log : warning;
    import dmangos.mysql : DatabaseException;

    try
        return database.gmAccessFor(accountId);
    catch (DatabaseException error)
    {
        warning!"Could not read GM access for account %s: %s"(accountId, error.msg);
        return GmAccess.init;
    }
}

import std.algorithm.searching : canFind;
import std.array : join;
import std.format : format;
import dmangos.mysql : DatabaseException;

/// `.access status`: this player's roles and capabilities.
Result handleGmAccessInfoCommand(ref GmCall gm)
{
    const access = gm.self.gmAccess;
    gm.ok("Staff access");
    gm.say("Roles: " ~ (access.roles.length ? access.roles.join(", ") : "None"));
    if (access.grants.canFind("*"))
        gm.say("Capabilities: All");
    else if (access.grants.length)
        foreach (capability; access.grants)
            gm.info(capability);
    else
        gm.say("Capabilities: None");
    return Result.done;
}

/// `.access grant <account> <role>`.
Result handleGmAccessGrantCommand(ref GmCall gm, WorldDatabase database, string username, string role)
{
    return changeGmRole(gm, database, username, role, true);
}

/// `.access revoke <account> <role>`.
Result handleGmAccessRevokeCommand(ref GmCall gm, WorldDatabase database, string username, string role)
{
    return changeGmRole(gm, database, username, role, false);
}

/// Grants (or revokes) `role` for the account `username` in the login database.
private Result changeGmRole(ref GmCall gm, WorldDatabase database, string username, string role, bool grant)
{
    try
    {
        const target = database.findAccount(username);
        if (target.isNull)
        {
            gm.fail(format!"Account %s was not found."(username));
            return Result.done;
        }
        const name = target.get.username;
        if (!gm.canWrite || !database.changeGmRole(target.get.id, role, grant))
        {
            gm.fail(format!"Could not %s %s for %s."(grant ? "grant" : "revoke", role, name));
            return Result.done;
        }
        const done = grant ? "granted" : "revoked";
        gm.log(format!"role %s %s for %s"(role, done, name));
        gm.ok(format!"Role %s %s for %s."(role, done, name));
    }
    catch (DatabaseException)
        gm.fail("The login database could not update the role.");
    return Result.done;
}
