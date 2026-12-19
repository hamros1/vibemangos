/// Named result rows for the character database's guild and arena rosters.
module dmangos.world.character.guildrows;

import dmangos.mysql : Column;
import dmangos.world.character.inventory : ItemRecord;
import dmangos.world.data.database : ArenaTeamMemberRecord, ArenaTeamRecord, GuildBankEventRecord, GuildBankItemRecord,
    GuildBankTabRecord, GuildEventRecord, GuildMemberBank, GuildMemberRecord, GuildRankRecord, GuildRecord;

package(dmangos.world):

struct GuildIdRow
{
    @Column("guildid") uint id;
}

struct GuildRow
{
    @Column("guildid") uint id;
    string name;
    @Column("leaderguid") uint leader;
    @Column("EmblemStyle") uint emblemStyle;
    @Column("EmblemColor") uint emblemColor;
    @Column("BorderStyle") uint borderStyle;
    @Column("BorderColor") uint borderColor;
    @Column("BackgroundColor") uint backgroundColor;
    @Column("IFNULL(info, '')") string info;
    @Column("IFNULL(motd, '')") string motd;
    @Column("createdate") long created;

    GuildRecord toRecord() const
    {
        return GuildRecord(id, name, leader, [emblemStyle, emblemColor, borderStyle, borderColor, backgroundColor],
            info, motd, created);
    }
}

struct GuildRankRow
{
    @Column("rid") uint id;
    @Column("rname") string name;
    uint rights;

    GuildRankRecord toRecord() const
    {
        return GuildRankRecord(id, name, rights);
    }
}

struct GuildMemberRow
{
    @Column("m.guid") uint guid;
    @Column("m.rank") uint rank;
    @Column("IFNULL(m.pnote, '')") string publicNote;
    @Column("IFNULL(m.offnote, '')") string officerNote;
    @Column("c.name") string name;
    @Column("c.level") uint level;
    @Column("c.class") uint classId;
    @Column("c.zone") uint zone;
    @Column("c.logout_time") long logoutTime;
    @Column("c.account") uint account;

    GuildMemberRecord toRecord() const
    {
        return GuildMemberRecord(guid, rank, publicNote, officerNote, name, cast(ubyte) level, cast(ubyte) classId,
            zone, logoutTime, account);
    }
}

struct GuildEventRow
{
    @Column("LogGuid") uint logGuid;
    @Column("EventType") uint type;
    @Column("PlayerGuid1") uint player1;
    @Column("PlayerGuid2") uint player2;
    @Column("NewRank") uint newRank;
    @Column("TimeStamp") long time;

    GuildEventRecord toRecord() const
    {
        return GuildEventRecord(logGuid, cast(ubyte) type, player1, player2, cast(ubyte) newRank, time);
    }
}

struct GuildBankMoneyRow
{
    @Column("BankMoney") ulong money;
}

struct GuildBankTabRow
{
    @Column("TabId") uint id;
    @Column("TabName") string name;
    @Column("TabIcon") string icon;
    @Column("IFNULL(TabText, '')") string text;

    GuildBankTabRecord toRecord() const
    {
        return GuildBankTabRecord(cast(ubyte) id, name, icon, text);
    }
}

struct GuildBankRankMoneyRow
{
    @Column("rid") uint rank;
    @Column("BankMoneyPerDay") uint moneyPerDay;
}

struct GuildBankRightRow
{
    @Column("TabId") uint tab;
    @Column("rid") uint rank;
    @Column("gbright") uint rights;
    @Column("SlotPerDay") uint slotsPerDay;
}

struct GuildMemberBankRow
{
    uint guid;
    @Column("BankResetTimeMoney") uint moneyDayStart;
    @Column("BankRemMoney") uint moneyLeft;
    @Column("BankResetTimeTab0") uint tabStart0;
    @Column("BankRemSlotsTab0") uint slotsLeft0;
    @Column("BankResetTimeTab1") uint tabStart1;
    @Column("BankRemSlotsTab1") uint slotsLeft1;
    @Column("BankResetTimeTab2") uint tabStart2;
    @Column("BankRemSlotsTab2") uint slotsLeft2;
    @Column("BankResetTimeTab3") uint tabStart3;
    @Column("BankRemSlotsTab3") uint slotsLeft3;
    @Column("BankResetTimeTab4") uint tabStart4;
    @Column("BankRemSlotsTab4") uint slotsLeft4;
    @Column("BankResetTimeTab5") uint tabStart5;
    @Column("BankRemSlotsTab5") uint slotsLeft5;

    GuildMemberBank toRecord() const
    {
        return GuildMemberBank(moneyDayStart, moneyLeft, [tabStart0, tabStart1, tabStart2, tabStart3, tabStart4, tabStart5],
            [slotsLeft0, slotsLeft1, slotsLeft2, slotsLeft3, slotsLeft4, slotsLeft5]);
    }
}

struct GuildBankEventRow
{
    @Column("LogGuid") uint logGuid;
    @Column("TabId") uint tab;
    @Column("EventType") uint type;
    @Column("PlayerGuid") uint player;
    @Column("ItemOrMoney") uint itemOrMoney;
    @Column("ItemStackCount") uint count;
    @Column("DestTabId") uint destTab;
    @Column("TimeStamp") long time;

    GuildBankEventRecord toRecord() const
    {
        return GuildBankEventRecord(logGuid, cast(ubyte) tab, cast(ubyte) type, player, itemOrMoney, cast(ubyte) count,
            cast(ubyte) destTab, time);
    }
}

struct GuildBankItemRow
{
    @Column("b.TabId") uint tab;
    @Column("b.SlotId") uint slot;
    @Column("i.guid") uint guid;
    @Column("i.itemEntry") uint entry;
    @Column("i.creatorGuid") uint creator;
    @Column("i.giftCreatorGuid") uint giftCreator;
    @Column("i.count") uint count;
    @Column("i.duration") uint duration;
    @Column("i.charges") string charges;
    @Column("i.flags") uint flags;
    @Column("i.enchantments") string enchantments;
    @Column("i.randomPropertyId") int randomPropertyId;
    @Column("i.durability") uint durability;
    @Column("i.itemTextId") uint textId;

    GuildBankItemRecord toRecord() const
    {
        ItemRecord item = {guid: guid, entry: entry, creator: creator, giftCreator: giftCreator, count: count,
            duration: duration, charges: charges, flags: flags, enchantments: enchantments,
            randomPropertyId: randomPropertyId, durability: durability, textId: textId};
        return GuildBankItemRecord(cast(ubyte) tab, cast(ubyte) slot, item);
    }
}

struct ArenaTeamIdRow
{
    @Column("arenateamid") uint id;
}

struct ArenaTeamRow
{
    @Column("t.arenateamid") uint id;
    @Column("t.name") string name;
    @Column("t.captainguid") uint captain;
    @Column("t.type") uint type;
    @Column("t.BackgroundColor") uint backgroundColor;
    @Column("t.EmblemStyle") uint emblemStyle;
    @Column("t.EmblemColor") uint emblemColor;
    @Column("t.BorderStyle") uint borderStyle;
    @Column("t.BorderColor") uint borderColor;
    @Column("IFNULL(s.rating, 0)") uint rating;
    @Column("IFNULL(s.games_week, 0)") uint gamesWeek;
    @Column("IFNULL(s.wins_week, 0)") uint winsWeek;
    @Column("IFNULL(s.games_season, 0)") uint gamesSeason;
    @Column("IFNULL(s.wins_season, 0)") uint winsSeason;
    @Column("IFNULL(s.`rank`, 0)") uint rank;

    ArenaTeamRecord toRecord() const
    {
        return ArenaTeamRecord(id, name, captain, cast(ubyte) type,
            [backgroundColor, emblemStyle, emblemColor, borderStyle, borderColor], rating, gamesWeek, winsWeek,
            gamesSeason, winsSeason, rank);
    }
}

struct ArenaTeamMemberRow
{
    @Column("m.guid") uint guid;
    @Column("m.played_week") uint gamesWeek;
    @Column("m.wons_week") uint winsWeek;
    @Column("m.played_season") uint gamesSeason;
    @Column("m.wons_season") uint winsSeason;
    @Column("m.personal_rating") uint personalRating;
    @Column("c.name") string name;
    @Column("c.class") uint classId;

    ArenaTeamMemberRecord toRecord() const
    {
        return ArenaTeamMemberRecord(guid, gamesWeek, winsWeek, gamesSeason, winsSeason, personalRating, name,
            cast(ubyte) classId);
    }
}
