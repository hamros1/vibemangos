/**
 * The group rows of the characters database (`groups`, `group_member`, and this server's loot turns): their reading
 * and writing for `CharacterStatements` (`dmangos.world.character.store`), which reaches them as its own.
 */
module dmangos.world.character.groupstore;

import dmangos.clientversion : isTbc, isWotlk;
import dmangos.mysql : MySqlConnection;
import dmangos.world.character.store : GroupMemberRecord, GroupRecord;
import dmangos.world.data.database : GroupLootRotation;

/// See the module documentation.
final class GroupStatements
{
    private MySqlConnection characters;

    ///
    this(MySqlConnection characters)
    {
        this.characters = characters;
    }

    /// Every group with its members, and the names of both.
    GroupRecord[] loadGroups()
    {
        GroupRecord[] groups;
        size_t[uint] position;
        foreach (row; characters.query!("SELECT g.groupId, g.leaderGuid, g.mainTank, g.mainAssistant, g.lootMethod, "
            ~ "g.looterGuid, g.lootThreshold, g.icon1, g.icon2, g.icon3, g.icon4, g.icon5, g.icon6, g.icon7, g.icon8, "
            ~ "g.isRaid, c.name FROM `groups` g LEFT JOIN characters c ON c.guid = g.leaderGuid ORDER BY g.groupId")())
        {
            GroupRecord g;
            g.id = row.get!uint(0);
            g.leader = row.get!uint(1);
            g.mainTank = row.get!uint(2);
            g.mainAssistant = row.get!uint(3);
            g.lootMethod = cast(ubyte) row.get!uint(4);
            g.looter = row.get!uint(5);
            g.lootThreshold = cast(ubyte) row.get!uint(6);
            foreach (i; 0 .. 8)
                g.icons[i] = row.get!ulong(7 + i);
            g.isRaid = row.get!uint(15) != 0;
            g.leaderName = row.isNull(16) ? null : row.get!string(16);
            position[g.id] = groups.length;
            groups ~= g;
        }
        foreach (row; characters.query!("SELECT m.groupId, m.memberGuid, m.assistant, m.subgroup, c.name, "
            ~ (isWotlk ? "m.dungeon_role" : "0") ~ " FROM group_member m LEFT JOIN characters c ON c.guid = m.memberGuid "
            ~ "ORDER BY m.groupId")())
        {
            const member = GroupMemberRecord(row.get!uint(1), row.isNull(4) ? null : row.get!string(4),
                row.get!uint(2) != 0, cast(ubyte) row.get!uint(3), cast(ubyte) row.get!uint(5));
            if (auto at = row.get!uint(0) in position)
                groups[*at].members ~= member;
            else
                groups ~= GroupRecord(row.get!uint(0), 0, 0, 0, 0, 0, 0, (ulong[8]).init, isRaid: false, leaderName: null, members: [member]);
        }
        static if (isTbc)
            foreach (row; characters.query!("SELECT groupId, difficulty, "
                    ~ (isWotlk ? "raid_difficulty, dungeon_slot, dungeon_flags" : "0, 0, 0") ~ " FROM `groups`")())
                if (auto at = row.get!uint(0) in position)
                {
                    groups[*at].difficulty = cast(ubyte) row.get!uint(1);
                    groups[*at].raidDifficulty = cast(ubyte) row.get!uint(2);
                    groups[*at].dungeonSlot = row.get!uint(3);
                    groups[*at].dungeonFlags = cast(ubyte) row.get!uint(4);
                }
        return groups;
    }

    private bool groupLootTurnsReady;

    package void prepareGroupLootTurns()
    {
        if (groupLootTurnsReady)
            return;
        characters.execute!("CREATE TABLE IF NOT EXISTS dmangos_group_loot_turn ("
            ~ "id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT, group_id INT UNSIGNED NOT NULL, "
            ~ "node SMALLINT UNSIGNED NOT NULL, drop_token BIGINT UNSIGNED NOT NULL, assigned BIGINT UNSIGNED NOT NULL, "
            ~ "next_looter BIGINT UNSIGNED NOT NULL, member_order VARCHAR(448) NOT NULL, recorded_at BIGINT NOT NULL, PRIMARY KEY (id), "
            ~ "UNIQUE KEY drop_identity (group_id, node, drop_token), KEY group_order (group_id, id), "
            ~ "KEY group_expiry (group_id, recorded_at)) ENGINE=InnoDB")();
        groupLootTurnsReady = true;
    }

    GroupLootRotation loadGroupLootRotation(uint group, ushort node, ulong drop)
    {
        import dmangos.plaindata : decode;
        import std.base64 : Base64;

        prepareGroupLootTurns();
        foreach (row; characters.query!("SELECT next_looter, assigned FROM dmangos_group_loot_turn "
            ~ "WHERE group_id = ? AND node = ? AND drop_token = ?")(group, node, drop))
            return GroupLootRotation(row.get!ulong(0), row.get!ulong(1));
        foreach (row; characters.query!("SELECT next_looter, member_order FROM dmangos_group_loot_turn WHERE group_id = ? "
            ~ "ORDER BY id DESC LIMIT 1")(group))
        {
            const(ubyte)[] bytes = Base64.decode(row.get!string(1));
            ulong[] order;
            decode(bytes, order);
            return GroupLootRotation(row.get!ulong(0), 0, order);
        }
        return GroupLootRotation.init;
    }

    bool recordGroupLootRotation(uint group, ushort node, ulong drop, const ref GroupLootRotation turn, long now)
    {
        import dmangos.plaindata : encode;
        import std.base64 : Base64;

        prepareGroupLootTurns();
        ubyte[] bytes;
        encode(bytes, turn.order);
        const order = Base64.encode(bytes).idup;
        bool saved;
        characters.transaction({
            saved = characters.execute!("INSERT IGNORE INTO dmangos_group_loot_turn "
                ~ "(group_id, node, drop_token, assigned, next_looter, member_order, recorded_at) "
                ~ "SELECT groupId, ?, ?, ?, ?, ?, ? FROM `groups` WHERE groupId = ?")(
                    node, drop, turn.assigned, turn.nextLooter, order, now, group) == 1;
            if (saved)
                characters.execute!("DELETE FROM dmangos_group_loot_turn WHERE group_id = ? AND recorded_at < ?")(
                    group, now - 120);
        });
        return saved;
    }

    /// Saves a new group with its members.
    void createGroup(const ref GroupRecord g)
    {
        prepareGroupLootTurns();
        characters.transaction({
            characters.execute!"DELETE FROM `groups` WHERE groupId = ?"(g.id);
            characters.execute!"DELETE FROM group_member WHERE groupId = ?"(g.id);
            characters.execute!"DELETE FROM dmangos_group_loot_turn WHERE group_id = ?"(g.id);
            characters.execute!("INSERT INTO `groups` (groupId, leaderGuid, mainTank, mainAssistant, lootMethod, "
                ~ "looterGuid, lootThreshold, icon1, icon2, icon3, icon4, icon5, icon6, icon7, icon8, isRaid) "
                ~ "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)")(g.id, g.leader, g.mainTank,
                g.mainAssistant, g.lootMethod, g.looter, g.lootThreshold, g.icons[0], g.icons[1], g.icons[2],
                g.icons[3], g.icons[4], g.icons[5], g.icons[6], g.icons[7], g.isRaid ? 1 : 0);
            static if (isTbc)
                characters.execute!"UPDATE `groups` SET difficulty = ? WHERE groupId = ?"(g.difficulty, g.id);
            static if (isWotlk)
                characters.execute!("UPDATE `groups` SET raid_difficulty = ?, dungeon_slot = ?, dungeon_flags = ? "
                    ~ "WHERE groupId = ?")(g.raidDifficulty, g.dungeonSlot, g.dungeonFlags, g.id);
        });
    }

    /// The `groups` columns that change after creation (leader, raid, loot method, ...).
    void updateGroup(const ref GroupRecord g)
    {
        characters.execute!("UPDATE `groups` SET leaderGuid = ?, mainTank = ?, mainAssistant = ?, lootMethod = ?, "
            ~ "looterGuid = ?, lootThreshold = ?, isRaid = ? WHERE groupId = ?")(g.leader, g.mainTank, g.mainAssistant,
            g.lootMethod, g.looter, g.lootThreshold, g.isRaid ? 1 : 0, g.id);
        static if (isTbc)
            characters.execute!"UPDATE `groups` SET difficulty = ? WHERE groupId = ?"(g.difficulty, g.id);
        static if (isWotlk)
            characters.execute!("UPDATE `groups` SET raid_difficulty = ?, dungeon_slot = ?, dungeon_flags = ? "
                ~ "WHERE groupId = ?")(g.raidDifficulty, g.dungeonSlot, g.dungeonFlags, g.id);
    }

    /// Deletes a disbanded group and its members.
    void deleteGroup(uint groupId)
    {
        prepareGroupLootTurns();
        characters.transaction({
            characters.execute!"DELETE FROM `groups` WHERE groupId = ?"(groupId);
            characters.execute!"DELETE FROM group_member WHERE groupId = ?"(groupId);
            characters.execute!"DELETE FROM dmangos_group_loot_turn WHERE group_id = ?"(groupId);
        });
    }

    /// Adds a member to a group.
    void addGroupMember(uint groupId, const GroupMemberRecord m)
    {
        characters.execute!"INSERT INTO group_member (groupId, memberGuid, assistant, subgroup) VALUES (?, ?, ?, ?)"(
            groupId, m.guid, m.assistant ? 1 : 0, m.subGroup);
        static if (isWotlk)
            characters.execute!"UPDATE group_member SET dungeon_role = ? WHERE memberGuid = ?"(m.dungeonRole, m.guid);
    }

    /// A member's assistant flag and subgroup.
    void updateGroupMember(const GroupMemberRecord m)
    {
        characters.execute!"UPDATE group_member SET assistant = ?, subgroup = ? WHERE memberGuid = ?"(
            m.assistant ? 1 : 0, m.subGroup, m.guid);
        static if (isWotlk)
            characters.execute!"UPDATE group_member SET dungeon_role = ? WHERE memberGuid = ?"(m.dungeonRole, m.guid);
    }

    /// Removes a member from its group.
    void removeGroupMember(uint guid)
    {
        characters.execute!"DELETE FROM group_member WHERE memberGuid = ?"(guid);
    }
}
