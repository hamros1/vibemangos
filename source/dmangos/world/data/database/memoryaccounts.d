/**
 * `MemoryWorldDatabase`, the tests' `WorldDatabase`: accounts, GM tickets and bug reports. Mixed into that class,
 * these use its tables and its module's imports (`dmangos.world.data.database.memory`).
 */
module dmangos.world.data.database.memoryaccounts;

/// `AccountStore` in memory.
package mixin template MemoryAccountStore()
{
    void setMuteTime(uint accountId, long until)
    {
        muteTimes[accountId] = until;
        foreach (ref account; accounts)
            if (account.id == accountId)
                account.muteTime = until;
    }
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

    void saveTutorials(uint accountId, const uint[tutorialFields] tutorials)
    {
        tutorialSaves[accountId] = tutorials;
    }

    uint accountCharacterTotal(uint accountId)
    {
        return realmCounts.get(accountId, 0) + otherRealmCounts.get(accountId, 0);
    }

    bool hasTutorialData(uint accountId)
    {
        return (accountId in tutorialRows) !is null;
    }

    void setRealmCharacterCount(uint accountId, uint realmId, uint count)
    {
        realmCounts[accountId] = count;
    }

    Nullable!WorldAccount findAccount(string username)
    {
        if (auto account = canonicalAccountName(username) in accounts)
            return nullable(*account);
        return Nullable!WorldAccount.init;
    }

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
}

/// `GmStore` in memory.
package mixin template MemoryGmStore()
{
    void saveBugReport(string type, string content) { bugReports ~= [type, content]; }
    TicketRecord[] tickets(bool all)
    {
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
}
