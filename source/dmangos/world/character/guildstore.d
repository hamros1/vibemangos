/**
 * The rows of guilds and their banks, of petitions, and of arena teams with their results.
 * Mixed into `CharacterStatements` (`dmangos.world.character.store`), whose imports it uses.
 */
module dmangos.world.character.guildstore;

package mixin template GuildStore()
{
    /// See `WorldDatabase.loadGuilds`.
    GuildRecord[] loadGuilds()
    {
        GuildRecord[] guilds;
        foreach (row; characters.query!"SELECT guildid FROM guild"())
        {
            auto g = loadGuild(row.get!uint(0));
            if (!g.isNull)
                guilds ~= g.get;
        }
        return guilds;
    }

    /// See `WorldDatabase.loadGuild`.
    Nullable!GuildRecord loadGuild(uint id)
    {
        const rows = characters.query!("SELECT guildid, name, leaderguid, EmblemStyle, EmblemColor, BorderStyle, "
            ~ "BorderColor, BackgroundColor, IFNULL(info, ''), IFNULL(motd, ''), createdate FROM guild WHERE guildid = ?")(id);
        if (rows.length == 0)
            return Nullable!GuildRecord.init;
        const r = rows[0];
        GuildRecord g;
        g.id = r.get!uint(0);
        g.name = r.get!string(1);
        g.leader = r.get!uint(2);
        foreach (i; 0 .. 5)
            g.emblem[i] = r.get!uint(3 + i);
        g.info = r.get!string(8);
        g.motd = r.get!string(9);
        g.created = r.get!long(10);
        foreach (row; characters.query!"SELECT rid, rname, rights FROM guild_rank WHERE guildid = ? ORDER BY rid"(id))
            g.ranks ~= GuildRankRecord(row.get!uint(0), row.get!string(1), row.get!uint(2));
        foreach (row; characters.query!("SELECT m.guid, m.rank, IFNULL(m.pnote, ''), IFNULL(m.offnote, ''), c.name, "
                ~ "c.level, c.class, c.zone, c.logout_time, c.account FROM guild_member m JOIN characters c "
                ~ "ON c.guid = m.guid WHERE m.guildid = ?")(id))
            g.members ~= GuildMemberRecord(row.get!uint(0), row.get!uint(1), row.get!string(2), row.get!string(3),
                row.get!string(4), cast(ubyte) row.get!uint(5), cast(ubyte) row.get!uint(6), row.get!uint(7),
                row.get!long(8), row.get!uint(9));
        // The newest 100 events, put oldest first (`LoadGuildEventLogFromDB`).
        foreach_reverse (row; characters.query!("SELECT LogGuid, EventType, PlayerGuid1, PlayerGuid2, NewRank, "
                ~ "TimeStamp FROM guild_eventlog WHERE guildid = ? ORDER BY TimeStamp DESC, LogGuid DESC LIMIT 100")(id))
            g.events ~= GuildEventRecord(row.get!uint(0), cast(ubyte) row.get!uint(1), row.get!uint(2), row.get!uint(3),
                cast(ubyte) row.get!uint(4), row.get!long(5));
        static if (isTbc)
            loadGuildBank(g);
        return nullable(g);
    }

    /// 2.4.3: a guild's bank: its gold, tabs, rights by rank, members' takings today, log (the newest 25 of each).
    private void loadGuildBank(ref GuildRecord g)
    {
        foreach (row; characters.query!"SELECT BankMoney FROM guild WHERE guildid = ?"(g.id))
            g.bankMoney = row.get!ulong(0);
        foreach (row; characters.query!("SELECT TabId, TabName, TabIcon, IFNULL(TabText, '') FROM guild_bank_tab "
                ~ "WHERE guildid = ? ORDER BY TabId")(g.id))
            if (row.get!uint(0) == g.bankTabs.length)
                g.bankTabs ~= GuildBankTabRecord(cast(ubyte) row.get!uint(0), row.get!string(1), row.get!string(2),
                    row.get!string(3));
        foreach (row; characters.query!"SELECT rid, BankMoneyPerDay FROM guild_rank WHERE guildid = ?"(g.id))
            foreach (ref r; g.ranks)
                if (r.id == row.get!uint(0))
                    r.bankMoneyPerDay = row.get!uint(1);
        foreach (row; characters.query!"SELECT TabId, rid, gbright, SlotPerDay FROM guild_bank_right WHERE guildid = ?"(g.id))
            if (row.get!uint(0) < 6)
                foreach (ref r; g.ranks)
                    if (r.id == row.get!uint(1))
                    {
                        r.tabRights[row.get!uint(0)] = row.get!uint(2);
                        r.tabSlotsPerDay[row.get!uint(0)] = row.get!uint(3);
                    }
        foreach (row; characters.query!("SELECT guid, BankResetTimeMoney, BankRemMoney, BankResetTimeTab0, BankRemSlotsTab0, "
                ~ "BankResetTimeTab1, BankRemSlotsTab1, BankResetTimeTab2, BankRemSlotsTab2, BankResetTimeTab3, "
                ~ "BankRemSlotsTab3, BankResetTimeTab4, BankRemSlotsTab4, BankResetTimeTab5, BankRemSlotsTab5 "
                ~ "FROM guild_member WHERE guildid = ?")(g.id))
            foreach (ref m; g.members)
                if (m.guid == row.get!uint(0))
                {
                    m.bank.moneyDayStart = row.get!uint(1);
                    m.bank.moneyLeft = row.get!uint(2);
                    foreach (i; 0 .. 6)
                    {
                        m.bank.tabDayStart[i] = row.get!uint(3 + 2 * i);
                        m.bank.slotsLeft[i] = row.get!uint(4 + 2 * i);
                    }
                }
        foreach_reverse (row; characters.query!("SELECT LogGuid, TabId, EventType, PlayerGuid, ItemOrMoney, ItemStackCount, "
                ~ "DestTabId, TimeStamp FROM guild_bank_eventlog WHERE guildid = ? ORDER BY TimeStamp DESC, LogGuid DESC "
                ~ "LIMIT 175")(g.id))
            g.bankEvents ~= GuildBankEventRecord(row.get!uint(0), cast(ubyte) row.get!uint(1),
                cast(ubyte) row.get!uint(2), row.get!uint(3), row.get!uint(4), cast(ubyte) row.get!uint(5),
                cast(ubyte) row.get!uint(6), row.get!long(7));
        foreach (row; characters.query!("SELECT b.TabId, b.SlotId, i.guid, i.itemEntry, i.creatorGuid, i.giftCreatorGuid, "
                ~ "i.count, i.duration, i.charges, i.flags, i.enchantments, i.randomPropertyId, i.durability, i.itemTextId "
                ~ "FROM guild_bank_item b JOIN item_instance i ON i.guid = b.item_guid WHERE b.guildid = ?")(g.id))
        {
            GuildBankItemRecord b;
            b.tab = cast(ubyte) row.get!uint(0);
            b.slot = cast(ubyte) row.get!uint(1);
            b.item.guid = row.get!uint(2);
            b.item.entry = row.get!uint(3);
            b.item.creator = row.get!uint(4);
            b.item.giftCreator = row.get!uint(5);
            b.item.count = row.get!uint(6);
            b.item.duration = row.get!uint(7);
            b.item.charges = row.get!string(8);
            b.item.flags = row.get!uint(9);
            b.item.enchantments = row.get!string(10);
            b.item.randomPropertyId = row.get!int(11);
            b.item.durability = row.get!uint(12);
            b.item.textId = row.get!uint(13);
            g.bankItems ~= b;
        }
    }

    /// See `WorldDatabase.saveGuildBankItem`.
    void saveGuildBankItem(uint guild, const ref GuildBankItemRecord b)
    {
        static if (isTbc)
            characters.transaction({
                saveLooseItem(b.item, 0);
                characters.execute!("REPLACE INTO guild_bank_item (guildid, TabId, SlotId, item_guid, item_entry) "
                    ~ "VALUES (?, ?, ?, ?, ?)")(guild, b.tab, b.slot, b.item.guid, b.item.entry);
            });
    }

    /// See `WorldDatabase.deleteGuildBankItem`.
    void deleteGuildBankItem(uint guild, ubyte tab, ubyte slot)
    {
        static if (isTbc)
            characters.execute!"DELETE FROM guild_bank_item WHERE guildid = ? AND TabId = ? AND SlotId = ?"(guild,
                tab, slot);
    }

    /// See `WorldDatabase.nextGuildId`.
    uint nextGuildId()
    {
        prepareGuildRevision();
        uint next;
        characters.transaction({
            const rows = characters.query!"SELECT last_guild FROM dmangos_guild_revision WHERE id = 1 FOR UPDATE WAIT 1"();
            const highest = characters.query!"SELECT IFNULL(MAX(guildid), 0) FROM guild"()[0].get!uint(0);
            next = max(rows[0].get!uint(0), highest) + 1;
            characters.execute!"UPDATE dmangos_guild_revision SET last_guild = ? WHERE id = 1"(next);
        });
        return next;
    }

    private bool guildRevisionReady;

    /**
     * The rows the server keeps beside its tables, made at start-up by the writer before its first write
     * (`WriteLedger.prepareLedger`). The tables are the migrations' (`dmangos.world.data.database.schema`).
     */
    void prepareRows()
    {
        prepareGuildRevision();
        prepareCharacterNames();
    }

    /**
     * The names in use, one row each. A unique key arbitrates concurrent claims, which commit with the character.
     * Startup backfills existing names and frees old claims from before those writes were combined.
     */
    private void prepareCharacterNames()
    {
        characters.execute!("DELETE n FROM dmangos_character_name n LEFT JOIN characters c "
            ~ "ON c.guid = n.guid AND c.name = n.name "
            ~ "WHERE c.guid IS NULL AND n.claimed_at < NOW() - INTERVAL 1 DAY")();
        characters.execute!("INSERT IGNORE INTO dmangos_character_name (name, guid) "
            ~ "SELECT name, guid FROM characters WHERE name <> ''")();
    }

    /// Reserve the name in the transaction that creates or renames the character.
    bool claimName(string name, uint guid)
    {
        if (characters.query!"SELECT guid FROM characters WHERE name = ? AND guid <> ?"(name, guid).length)
            return false;
        characters.execute!"INSERT IGNORE INTO dmangos_character_name (name, guid) VALUES (?, ?)"(name, guid);
        const rows = characters.query!"SELECT guid FROM dmangos_character_name WHERE name = ? FOR UPDATE"(name);
        return rows.length && rows[0].get!uint(0) == guid;
    }

    private void prepareGuildRevision()
    {
        if (guildRevisionReady)
            return;
        characters.execute!("INSERT IGNORE INTO dmangos_guild_revision (id, revision, last_guild) "
            ~ "SELECT 1, 1, IFNULL(MAX(guildid), 0) FROM guild")();
        guildRevisionReady = true;
    }

    ulong guildRevision()
    {
        prepareGuildRevision();
        const rows = characters.query!"SELECT revision FROM dmangos_guild_revision WHERE id = 1"();
        return rows.length ? rows[0].get!ulong(0) : 0;
    }

    ulong commitGuildChange(scope bool delegate(ulong revision) change)
    {
        prepareGuildRevision();
        ulong revision;
        characters.transactionOnce({
            const rows = characters.query!"SELECT revision FROM dmangos_guild_revision WHERE id = 1 FOR UPDATE WAIT 1"();
            if (!rows.length)
                throw new DatabaseException("the guild revision row is missing");
            revision = rows[0].get!ulong(0);
            if (change(revision))
            {
                characters.execute!"UPDATE dmangos_guild_revision SET revision = revision + 1 WHERE id = 1"();
                ++revision;
            }
        });
        return revision;
    }

    /// See `WorldDatabase.saveGuild`.
    void saveGuild(const ref GuildRecord g)
    {
        characters.execute!("REPLACE INTO guild (guildid, name, leaderguid, EmblemStyle, EmblemColor, BorderStyle, "
            ~ "BorderColor, BackgroundColor, info, motd, createdate) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)")(g.id,
            g.name, g.leader, g.emblem[0], g.emblem[1], g.emblem[2], g.emblem[3], g.emblem[4], g.info, g.motd, g.created);
        static if (isTbc) // (the row replaced: its bank's gold written again)
            saveGuildBankMoney(g.id, g.bankMoney);
    }

    /// See `WorldDatabase.saveGuildBankMoney`.
    void saveGuildBankMoney(uint guild, ulong money)
    {
        static if (isTbc)
            characters.execute!"UPDATE guild SET BankMoney = ? WHERE guildid = ?"(money, guild);
    }

    /// See `WorldDatabase.saveGuildBankTab`.
    void saveGuildBankTab(uint guild, const ref GuildBankTabRecord tab)
    {
        static if (isTbc)
            characters.execute!("REPLACE INTO guild_bank_tab (guildid, TabId, TabName, TabIcon, TabText) "
                ~ "VALUES (?, ?, ?, ?, ?)")(guild, tab.id, tab.name, tab.icon, tab.text);
    }

    /// See `WorldDatabase.saveGuildMemberBank`.
    void saveGuildMemberBank(uint guild, uint member, const ref GuildMemberBank b)
    {
        static if (isTbc)
            characters.execute!("UPDATE guild_member SET BankResetTimeMoney = ?, BankRemMoney = ?, BankResetTimeTab0 = ?, "
                ~ "BankRemSlotsTab0 = ?, BankResetTimeTab1 = ?, BankRemSlotsTab1 = ?, BankResetTimeTab2 = ?, "
                ~ "BankRemSlotsTab2 = ?, BankResetTimeTab3 = ?, BankRemSlotsTab3 = ?, BankResetTimeTab4 = ?, "
                ~ "BankRemSlotsTab4 = ?, BankResetTimeTab5 = ?, BankRemSlotsTab5 = ? WHERE guildid = ? AND guid = ?")(
                b.moneyDayStart, b.moneyLeft, b.tabDayStart[0], b.slotsLeft[0], b.tabDayStart[1], b.slotsLeft[1],
                b.tabDayStart[2], b.slotsLeft[2], b.tabDayStart[3], b.slotsLeft[3], b.tabDayStart[4], b.slotsLeft[4],
                b.tabDayStart[5], b.slotsLeft[5], guild, member);
    }

    /// See `WorldDatabase.saveGuildBankEvent`.
    void saveGuildBankEvent(uint guild, const ref GuildBankEventRecord e)
    {
        static if (isTbc)
            characters.transaction({
                characters.execute!"DELETE FROM guild_bank_eventlog WHERE guildid = ? AND LogGuid = ? AND TabId = ?"(
                    guild, e.logGuid, e.tab);
                characters.execute!("INSERT INTO guild_bank_eventlog (guildid, LogGuid, TabId, EventType, PlayerGuid, "
                    ~ "ItemOrMoney, ItemStackCount, DestTabId, TimeStamp) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)")(guild,
                    e.logGuid, e.tab, e.type, e.player, e.itemOrMoney, e.count, e.destTab, e.time);
            });
    }

    /// See `WorldDatabase.saveGuildRanks`.
    void saveGuildRanks(uint guild, const(GuildRankRecord)[] ranks)
    {
        characters.transaction({
            characters.execute!"DELETE FROM guild_rank WHERE guildid = ?"(guild);
            foreach (ref r; ranks)
                characters.execute!"INSERT INTO guild_rank (guildid, rid, rname, rights) VALUES (?, ?, ?, ?)"(guild,
                    r.id, r.name, r.rights);
            static if (isTbc) // the bank's, by rank
            {
                characters.execute!"DELETE FROM guild_bank_right WHERE guildid = ?"(guild);
                foreach (ref r; ranks)
                {
                    characters.execute!"UPDATE guild_rank SET BankMoneyPerDay = ? WHERE guildid = ? AND rid = ?"(
                        r.bankMoneyPerDay, guild, r.id);
                    foreach (ubyte tab; 0 .. 6)
                        if (r.tabRights[tab] || r.tabSlotsPerDay[tab])
                            characters.execute!("INSERT INTO guild_bank_right (guildid, TabId, rid, gbright, SlotPerDay) "
                                ~ "VALUES (?, ?, ?, ?, ?)")(guild, tab, r.id, r.tabRights[tab], r.tabSlotsPerDay[tab]);
                }
            }
        });
    }

    /// See `WorldDatabase.saveGuildMember`.
    void saveGuildMember(uint guild, uint member, uint rank, string publicNote, string officerNote)
    {
        // (an upsert, not a replace: a member's guild bank columns stay)
        characters.execute!("INSERT INTO guild_member (guildid, guid, `rank`, pnote, offnote) VALUES (?, ?, ?, ?, ?) "
            ~ "ON DUPLICATE KEY UPDATE guildid = VALUES(guildid), `rank` = VALUES(`rank`), pnote = VALUES(pnote), "
            ~ "offnote = VALUES(offnote)")(guild, member, rank, publicNote, officerNote);
    }

    /// See `WorldDatabase.deleteGuildMember`.
    void deleteGuildMember(uint member)
    {
        characters.execute!"DELETE FROM guild_member WHERE guid = ?"(member);
    }

    /// See `WorldDatabase.saveGuildEvent`.
    void saveGuildEvent(uint guild, const ref GuildEventRecord e)
    {
        characters.transaction({
            characters.execute!"DELETE FROM guild_eventlog WHERE guildid = ? AND LogGuid = ?"(guild, e.logGuid);
            characters.execute!("INSERT INTO guild_eventlog (guildid, LogGuid, EventType, PlayerGuid1, PlayerGuid2, "
                ~ "NewRank, TimeStamp) VALUES (?, ?, ?, ?, ?, ?, ?)")(guild, e.logGuid, uint(e.type), e.player1,
                e.player2, uint(e.newRank), e.time);
        });
    }

    /// See `WorldDatabase.deleteGuild`.
    void deleteGuild(uint guild)
    {
        characters.transaction({
            characters.execute!"DELETE FROM guild WHERE guildid = ?"(guild);
            characters.execute!"DELETE FROM guild_rank WHERE guildid = ?"(guild);
            characters.execute!"DELETE FROM guild_member WHERE guildid = ?"(guild);
            characters.execute!"DELETE FROM guild_eventlog WHERE guildid = ?"(guild);
            static if (isTbc)
                characters.execute!("DELETE i FROM item_instance i JOIN guild_bank_item b ON b.item_guid = i.guid "
                    ~ "WHERE b.guildid = ?")(guild);
            static if (isTbc)
                static foreach (table; ["guild_bank_tab", "guild_bank_right", "guild_bank_eventlog", "guild_bank_item"])
                    characters.execute!("DELETE FROM " ~ table ~ " WHERE guildid = ?")(guild);
        });
    }

    /// See `WorldDatabase.loadPetition`.
    Nullable!PetitionRecord loadPetition(uint petition)
    {
        static if (isTbc)
            const rows = characters.query!"SELECT ownerguid, name, type FROM petition WHERE petitionguid = ?"(petition);
        else
            const rows = characters.query!"SELECT ownerguid, name FROM petition WHERE petitionguid = ?"(petition);
        if (rows.length == 0)
            return Nullable!PetitionRecord.init;
        PetitionRecord p;
        p.petition = petition;
        p.owner = rows[0].get!uint(0);
        p.name = rows[0].get!string(1);
        static if (isTbc)
            p.type = rows[0].get!uint(2);
        foreach (row; characters.query!"SELECT playerguid FROM petition_sign WHERE petitionguid = ?"(petition))
            p.signers ~= row.get!uint(0);
        return nullable(p);
    }

    /// See `WorldDatabase.createPetition`.
    void createPetition(uint owner, uint petition, string name, uint type)
    {
        characters.transaction({
            static if (isTbc)
            {
                foreach (row; characters.query!"SELECT petitionguid FROM petition WHERE ownerguid = ? AND type = ?"(owner,
                        type))
                    characters.execute!"DELETE FROM petition_sign WHERE petitionguid = ?"(row.get!uint(0));
                characters.execute!"DELETE FROM petition WHERE (ownerguid = ? AND type = ?) OR petitionguid = ?"(owner,
                    type, petition);
                characters.execute!"DELETE FROM petition_sign WHERE petitionguid = ?"(petition);
                characters.execute!"INSERT INTO petition (ownerguid, petitionguid, name, type) VALUES (?, ?, ?, ?)"(owner,
                    petition, name, type);
            }
            else
            {
                foreach (row; characters.query!"SELECT petitionguid FROM petition WHERE ownerguid = ?"(owner))
                    characters.execute!"DELETE FROM petition_sign WHERE petitionguid = ?"(row.get!uint(0));
                characters.execute!"DELETE FROM petition WHERE ownerguid = ? OR petitionguid = ?"(owner, petition);
                characters.execute!"DELETE FROM petition_sign WHERE petitionguid = ?"(petition);
                characters.execute!"INSERT INTO petition (ownerguid, petitionguid, name) VALUES (?, ?, ?)"(owner,
                    petition, name);
            }
        });
    }

    /// See `WorldDatabase.renamePetition`.
    void renamePetition(uint petition, string name)
    {
        characters.execute!"UPDATE petition SET name = ? WHERE petitionguid = ?"(name, petition);
    }

    /// See `WorldDatabase.signPetition`.
    void signPetition(uint owner, uint petition, uint player, uint account)
    {
        characters.execute!("INSERT INTO petition_sign (ownerguid, petitionguid, playerguid, player_account) "
            ~ "VALUES (?, ?, ?, ?)")(owner, petition, player, account);
    }

    /// See `WorldDatabase.accountSignedPetition`.
    bool accountSignedPetition(uint account, uint petition)
    {
        return characters.query!"SELECT 1 FROM petition_sign WHERE player_account = ? AND petitionguid = ?"(account,
            petition).length > 0;
    }

    /// See `WorldDatabase.deletePetition`.
    void deletePetition(uint petition)
    {
        characters.transaction({
            characters.execute!"DELETE FROM petition WHERE petitionguid = ?"(petition);
            characters.execute!"DELETE FROM petition_sign WHERE petitionguid = ?"(petition);
        });
    }

    /// See `WorldDatabase.deletePetitionsOf`.
    void deletePetitionsOf(uint player, uint type)
    {
        characters.transaction({
            static if (isTbc)
            {
                foreach (row; characters.query!"SELECT petitionguid FROM petition WHERE ownerguid = ? AND type = ?"(player,
                        type))
                    characters.execute!"DELETE FROM petition_sign WHERE petitionguid = ?"(row.get!uint(0));
                characters.execute!"DELETE FROM petition WHERE ownerguid = ? AND type = ?"(player, type);
                characters.execute!("DELETE s FROM petition_sign s JOIN petition p ON p.petitionguid = s.petitionguid "
                    ~ "WHERE s.playerguid = ? AND p.type = ?")(player, type);
            }
            else
            {
                foreach (row; characters.query!"SELECT petitionguid FROM petition WHERE ownerguid = ?"(player))
                    characters.execute!"DELETE FROM petition_sign WHERE petitionguid = ?"(row.get!uint(0));
                characters.execute!"DELETE FROM petition WHERE ownerguid = ?"(player);
                characters.execute!"DELETE FROM petition_sign WHERE playerguid = ?"(player);
            }
        });
    }

    /// See `WorldDatabase.loadArenaTeams`.
    ArenaTeamRecord[] loadArenaTeams()
    {
        ArenaTeamRecord[] teams;
        static if (isTbc)
            foreach (row; characters.query!"SELECT arenateamid FROM arena_team"())
            {
                auto t = loadArenaTeam(row.get!uint(0));
                if (!t.isNull)
                    teams ~= t.get;
            }
        return teams;
    }

    /// See `WorldDatabase.loadArenaTeam`.
    Nullable!ArenaTeamRecord loadArenaTeam(uint id)
    {
        static if (isTbc)
        {
            const rows = characters.query!("SELECT t.arenateamid, t.name, t.captainguid, t.type, t.BackgroundColor, "
                ~ "t.EmblemStyle, t.EmblemColor, t.BorderStyle, t.BorderColor, IFNULL(s.rating, 0), "
                ~ "IFNULL(s.games_week, 0), IFNULL(s.wins_week, 0), IFNULL(s.games_season, 0), "
                ~ "IFNULL(s.wins_season, 0), IFNULL(s.`rank`, 0) FROM arena_team t "
                ~ "LEFT JOIN arena_team_stats s ON s.arenateamid = t.arenateamid WHERE t.arenateamid = ?")(id);
            if (rows.length == 0)
                return Nullable!ArenaTeamRecord.init;
            const r = rows[0];
            ArenaTeamRecord t;
            t.id = r.get!uint(0);
            t.name = r.get!string(1);
            t.captain = r.get!uint(2);
            t.type = cast(ubyte) r.get!uint(3);
            foreach (i; 0 .. 5)
                t.emblem[i] = r.get!uint(4 + i);
            t.rating = r.get!uint(9);
            t.gamesWeek = r.get!uint(10);
            t.winsWeek = r.get!uint(11);
            t.gamesSeason = r.get!uint(12);
            t.winsSeason = r.get!uint(13);
            t.rank = r.get!uint(14);
            foreach (m; characters.query!("SELECT m.guid, m.played_week, m.wons_week, m.played_season, "
                    ~ "m.wons_season, m.personal_rating, c.name, c.class FROM arena_team_member m "
                    ~ "JOIN characters c ON c.guid = m.guid WHERE m.arenateamid = ?")(id))
                t.members ~= ArenaTeamMemberRecord(m.get!uint(0), m.get!uint(1), m.get!uint(2), m.get!uint(3),
                    m.get!uint(4), m.get!uint(5), m.get!string(6), cast(ubyte) m.get!uint(7));
            return nullable(t);
        }
        else
            return Nullable!ArenaTeamRecord.init;
    }

    /// See `WorldDatabase.nextArenaTeamId`.
    uint nextArenaTeamId()
    {
        prepareGuildRevision();
        uint next;
        static if (isTbc)
            characters.transaction({
                const rows = characters.query!("SELECT last_arena_team FROM dmangos_guild_revision WHERE id = 1 "
                    ~ "FOR UPDATE WAIT 1")();
                const highest = characters.query!"SELECT IFNULL(MAX(arenateamid), 0) FROM arena_team"()[0].get!uint(0);
                next = max(rows[0].get!uint(0), highest) + 1;
                characters.execute!"UPDATE dmangos_guild_revision SET last_arena_team = ? WHERE id = 1"(next);
            });
        return next;
    }

    /// See `WorldDatabase.saveArenaTeam`.
    void saveArenaTeam(const ref ArenaTeamRecord t)
    {
        static if (isTbc)
            characters.transaction({
                characters.execute!("REPLACE INTO arena_team (arenateamid, name, captainguid, type, BackgroundColor, "
                    ~ "EmblemStyle, EmblemColor, BorderStyle, BorderColor) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)")(t.id,
                    t.name, t.captain, uint(t.type), t.emblem[0], t.emblem[1], t.emblem[2], t.emblem[3], t.emblem[4]);
                characters.execute!("REPLACE INTO arena_team_stats (arenateamid, rating, games_week, wins_week, "
                    ~ "games_season, wins_season, `rank`) VALUES (?, ?, ?, ?, ?, ?, ?)")(t.id, t.rating, t.gamesWeek,
                    t.winsWeek, t.gamesSeason, t.winsSeason, t.rank);
            });
    }

    /// See `WorldDatabase.saveArenaTeamMember`.
    void saveArenaTeamMember(uint team, const ref ArenaTeamMemberRecord m)
    {
        static if (isTbc)
            characters.execute!("REPLACE INTO arena_team_member (arenateamid, guid, played_week, wons_week, "
                ~ "played_season, wons_season, personal_rating) VALUES (?, ?, ?, ?, ?, ?, ?)")(team, m.guid, m.gamesWeek,
                m.winsWeek, m.gamesSeason, m.winsSeason, m.personalRating);
    }

    /// See `WorldDatabase.deleteArenaTeamMember`.
    void deleteArenaTeamMember(uint team, uint member)
    {
        static if (isTbc)
            characters.execute!"DELETE FROM arena_team_member WHERE arenateamid = ? AND guid = ?"(team, member);
    }

    /// See `WorldDatabase.publishArenaResult`.
    bool publishArenaResult(const ref ArenaResultRecord r)
    {
        import std.algorithm.iteration : map;
        import std.array : join;
        import std.conv : to;

        return characters.execute!("INSERT IGNORE INTO dmangos_arena_result (realm, instance, team, won, "
            ~ "rating_change, opponent_rating, players) VALUES (?, ?, ?, ?, ?, ?, ?)")(r.realm, r.match, r.team,
            uint(r.won), r.change, r.opponentRating, r.players.map!(p => p.to!string).join(",")) > 0;
    }

    /// See `WorldDatabase.pendingArenaResults`.
    ArenaResultRecord[] pendingArenaResults()
    {
        import std.algorithm.iteration : filter, map, splitter;
        import std.array : array;
        import std.conv : to;

        ArenaResultRecord[] pending;
        foreach (row; characters.query!("SELECT realm, instance, team, won, rating_change, opponent_rating, players "
                ~ "FROM dmangos_arena_result WHERE applied = 0 ORDER BY realm, instance")())
            pending ~= ArenaResultRecord(row.get!uint(0), row.get!uint(1), row.get!uint(2), row.get!uint(3) != 0,
                row.get!int(4), row.get!uint(5), row.get!string(6).splitter(',').filter!(p => p.length)
                    .map!(p => p.to!uint).array);
        return pending;
    }

    /// See `WorldDatabase.markArenaResultApplied`.
    void markArenaResultApplied(uint realm, uint match, uint team)
    {
        characters.execute!"UPDATE dmangos_arena_result SET applied = 1 WHERE realm = ? AND instance = ? AND team = ?"(
            realm, match, team);
    }

    /// See `WorldDatabase.publishArenaForfeit`.
    bool publishArenaForfeit(const ref ArenaForfeitRecord f)
    {
        return characters.execute!("INSERT IGNORE INTO dmangos_arena_forfeit (realm, instance, player, team, "
            ~ "opponent_rating) VALUES (?, ?, ?, ?, ?)")(f.realm, f.match, f.player, f.team, f.opponentRating) > 0;
    }

    /// See `WorldDatabase.pendingArenaForfeits`.
    ArenaForfeitRecord[] pendingArenaForfeits()
    {
        ArenaForfeitRecord[] pending;
        foreach (row; characters.query!("SELECT realm, instance, team, player, opponent_rating "
                ~ "FROM dmangos_arena_forfeit WHERE applied = 0 ORDER BY realm, instance")())
            pending ~= ArenaForfeitRecord(row.get!uint(0), row.get!uint(1), row.get!uint(2), row.get!uint(3),
                row.get!uint(4));
        return pending;
    }

    /// See `WorldDatabase.markArenaForfeitApplied`.
    void markArenaForfeitApplied(uint realm, uint match, uint player)
    {
        characters.execute!"UPDATE dmangos_arena_forfeit SET applied = 1 WHERE realm = ? AND instance = ? AND player = ?"(
            realm, match, player);
    }

    /// See `WorldDatabase.deleteArenaTeam`.
    void deleteArenaTeam(uint team)
    {
        static if (isTbc)
            characters.transaction({
                static foreach (table; ["arena_team", "arena_team_stats", "arena_team_member"])
                    characters.execute!("DELETE FROM " ~ table ~ " WHERE arenateamid = ?")(team);
            });
    }
}
