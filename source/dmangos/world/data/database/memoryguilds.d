/**
 * `MemoryWorldDatabase`, the tests' `WorldDatabase`: guilds, their banks and charters, and arena teams. Mixed into
 * that class, these use its tables and its module's imports (`dmangos.world.data.database.memory`).
 */
module dmangos.world.data.database.memoryguilds;

/// `GuildStore` in memory.
package mixin template MemoryGuildStore()
{
    void renameGuild(uint guildId, string name)
    {
        guildRenames[guildId] = name;
    }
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
                if (const c = rosterCharacter(m.guid))
                {
                    m.name = c.name;
                    m.level = cast(ubyte) c.level;
                    m.classId = c.classId;
                    m.zone = c.zone;
                    m.logoutTime = c.logoutTime;
                    m.account = c.account;
                }
            return nullable(copy);
        }
        return Nullable!GuildRecord.init;
    }

    private const(CharacterData)* rosterCharacter(uint guid) const
    {
        if (const character = guid in loadable)
            return character;
        return guid in characterRows;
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
        if (auto g = guild in guildRows)
            g.bankItems = g.bankItems.filter!(i => i.tab != tab || i.slot != slot).array;
    }
    void saveGuildEvent(uint guild, const ref GuildEventRecord event)
    {
        if (auto g = guild in guildRows)
            g.events = g.events.filter!(e => e.logGuid != event.logGuid).array ~ event;
    }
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
        foreach (id, p; petitionRows.dup)
            if (p.owner == player && p.type == type)
                deletePetition(id);
        foreach (ref p; petitionRows)
            if (p.type == type)
                p.signers = p.signers.filter!(s => s != player).array;
    }

    bool isGuildLeader(uint guid)
    {
        return (guid in guildLeaders) !is null;
    }
}

/// `ArenaStore` in memory.
package mixin template MemoryArenaStore()
{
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
                if (const c = rosterCharacter(m.guid))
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
        if (auto t = team in arenaTeamRows)
            t.members = t.members.filter!(m => m.guid != member).array;
    }
    void deleteArenaTeam(uint team) { arenaTeamRows.remove(team); }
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
}
