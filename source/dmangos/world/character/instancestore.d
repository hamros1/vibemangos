/**
 * The instance rows of the characters database (`instance`, its binds `character_instance`, `group_instance`, 3.3.5a's
 * `dmangos_instance_extend`), the raids' resets (`instance_reset`) and an instance's rows going: their reading and
 * writing for `CharacterStatements` (`dmangos.world.character.store`), which hands these calls on.
 */
module dmangos.world.character.instancestore;

import dmangos.clientversion : byVersion, isTbc, isWotlk;
import dmangos.mysql : Column, MySqlConnection;
import dmangos.world.data.database : BindExtensionRecord, InstanceBindRecord, InstanceChestRecord, InstanceCorpseRecord,
    InstanceRecord, InstanceRecords, InstanceRespawnRecord, TitanRuneRecord;

/// See the module documentation.
final class InstanceStatements
{
    private MySqlConnection characters;

    ///
    this(MySqlConnection characters)
    {
        this.characters = characters;
    }

    /// See `WorldDatabase.loadInstances`.
    InstanceRecords loadInstances()
    {
        InstanceRecords all;
        foreach (row; characters.select!(InstanceRow, "FROM instance")())
            all.instances ~= InstanceRecord(row.id, row.map, row.resetTime, row.data, cast(ubyte) row.difficulty);
        foreach (row; characters.select!(InstanceBindRow!false, "FROM character_instance")())
            all.binds ~= row.toRecord();
        foreach (row; characters.select!(InstanceBindRow!true, "FROM group_instance")())
            all.binds ~= row.toRecord();
        foreach (row; characters.select!(InstanceRespawnRow, "FROM creature_respawn WHERE instance <> 0")())
            all.respawns ~= InstanceRespawnRecord(gameObject: false, row.guid, row.instance, row.until);
        foreach (row; characters.select!(InstanceRespawnRow, "FROM gameobject_respawn WHERE instance <> 0")())
            all.respawns ~= InstanceRespawnRecord(gameObject: true, row.guid, row.instance, row.until);
        foreach (row; characters.select!(InstanceLootRow!"loot", "FROM dmangos_instance_chest WHERE instance <> 0")())
            all.chests ~= InstanceChestRecord(row.instance, row.spawn, row.expiresAt, row.contents);
        foreach (row; characters.select!(InstanceLootRow!"state",
                "FROM dmangos_instance_corpse WHERE instance <> 0 AND expires_at > UNIX_TIMESTAMP()")())
            all.corpses ~= InstanceCorpseRecord(row.instance, row.spawn, row.expiresAt, row.contents);
        all.extensions = loadBindExtensions();
        all.titanRunes = loadTitanRunes();
        return all;
    }

    /// See `WorldDatabase.instanceBindsOf`.
    uint[uint] instanceBindsOf(uint player)
    {
        uint[uint] binds;
        foreach (row; characters.select!(BoundMapRow, "FROM character_instance c JOIN instance i "
                ~ "ON i.id = c.instance WHERE c.guid = ?")(player))
            binds[row.map] = row.instance;
        return binds;
    }

    /// See `WorldDatabase.saveInstance`.
    void saveInstance(uint id, uint map, long resetTime, ubyte difficulty)
    {
        static if (isTbc)
            characters.execute!("REPLACE INTO instance (id, map, resettime, encountersMask, data, difficulty) "
                ~ "VALUES (?, ?, ?, 0, '', ?)")(id, map, resetTime, difficulty);
        else
            characters.execute!"REPLACE INTO instance (id, map, resettime, encountersMask, data) VALUES (?, ?, ?, 0, '')"(
                id, map, resetTime);
    }

    /// See `WorldDatabase.instanceMapOf`.
    uint instanceMapOf(uint id)
    {
        const rows = characters.select!(InstanceMapRow, "FROM instance WHERE id = ?")(id);
        return rows.length ? rows[0].map : uint.max;
    }

    /// See `WorldDatabase.saveInstanceData`.
    void saveInstanceData(uint id, string data)
    {
        characters.execute!"UPDATE instance SET data = ? WHERE id = ?"(data, id);
    }

    /// See `WorldDatabase.deleteInstance`.
    void deleteInstance(uint id)
    {
        characters.execute!"DELETE FROM instance WHERE id = ?"(id);
        characters.execute!"DELETE FROM character_instance WHERE instance = ?"(id);
        characters.execute!"DELETE FROM group_instance WHERE instance = ?"(id);
        characters.execute!"DELETE FROM creature_respawn WHERE instance = ?"(id);
        characters.execute!"DELETE FROM gameobject_respawn WHERE instance = ?"(id);
        characters.execute!"DELETE FROM dmangos_instance_chest WHERE instance = ?"(id);
        characters.execute!"DELETE FROM dmangos_instance_corpse WHERE instance = ?"(id);
        characters.execute!"DELETE FROM dmangos_pickpocket WHERE instance = ?"(id);
        characters.execute!"DELETE FROM dmangos_dungeon_fight WHERE instance = ?"(id);
        static if (isWotlk)
        {
            characters.execute!"DELETE FROM dmangos_instance_extend WHERE instance = ?"(id);
            characters.execute!"DELETE FROM dmangos_titan_rune WHERE instance = ?"(id);
        }
    }

    /// See `WorldDatabase.saveInstanceBind`.
    void saveInstanceBind(bool group, uint owner, uint instance, bool permanent)
    {
        if (group)
            characters.execute!"REPLACE INTO group_instance (leaderGuid, instance, permanent) VALUES (?, ?, ?)"(owner,
                instance, permanent ? 1 : 0);
        else
            characters.execute!"REPLACE INTO character_instance (guid, instance, permanent) VALUES (?, ?, ?)"(owner,
                instance, permanent ? 1 : 0);
    }

    /// See `WorldDatabase.deleteInstanceBind`.
    void deleteInstanceBind(uint guid, uint instance)
    {
        characters.execute!"DELETE FROM character_instance WHERE guid = ? AND instance = ?"(guid, instance);
        static if (isWotlk)
            saveBindExtension(guid, instance, 0);
    }

    /// See `WorldDatabase.deleteGroupInstanceBinds`.
    void deleteGroupInstanceBinds(uint instance)
    {
        characters.execute!"DELETE FROM group_instance WHERE instance = ?"(instance);
    }

    /// 3.3.5a: the characters' binds extended or expired (patch 3.2.0); none on other versions.
    BindExtensionRecord[] loadBindExtensions()
    {
        BindExtensionRecord[] found;
        static if (isWotlk)
        {
            foreach (row; characters.select!(BindExtensionRow, "FROM dmangos_instance_extend")())
                found ~= BindExtensionRecord(row.guid, row.instance, cast(ubyte) row.state);
        }
        return found;
    }

    /// 3.3.5a: the Titan Rune protocols begun in dungeon copies; none on other versions.
    TitanRuneRecord[] loadTitanRunes()
    {
        TitanRuneRecord[] found;
        static if (isWotlk)
        {
            foreach (row; characters.select!(TitanRuneRow, "FROM dmangos_titan_rune")())
                found ~= TitanRuneRecord(row.instance, cast(ubyte) row.level, row.health, row.damage);
        }
        return found;
    }

    /// See `WorldDatabase.saveTitanRune`.
    void saveTitanRune(const TitanRuneRecord rune)
    {
        characters.execute!"REPLACE INTO dmangos_titan_rune (instance, level, health, damage) VALUES (?, ?, ?, ?)"(
            rune.instance, rune.level, rune.health, rune.damage);
    }

    /// See `WorldDatabase.saveBindExtension`.
    void saveBindExtension(uint guid, uint instance, ubyte state)
    {
        if (state)
            characters.execute!"REPLACE INTO dmangos_instance_extend (guid, instance, state) VALUES (?, ?, ?)"(guid,
                instance, state);
        else
            characters.execute!"DELETE FROM dmangos_instance_extend WHERE guid = ? AND instance = ?"(guid, instance);
    }

    /// See `WorldDatabase.loadRaidResets`.
    long[uint] loadRaidResets()
    {
        long[uint] found;
        foreach (row; characters.select!(RaidResetRow, "FROM instance_reset")())
            found[row.map] = row.resetTime;
        return found;
    }

    /// See `WorldDatabase.saveRaidReset`.
    void saveRaidReset(uint map, long time)
    {
        characters.execute!"REPLACE INTO instance_reset (mapid, resettime) VALUES (?, ?)"(map, time);
    }
}

private:

struct InstanceRow
{
    uint id, map;
    @Column("resettime") long resetTime;
    @Column("IFNULL(data, '')") string data;
    @Column(byVersion!("0", "difficulty", "difficulty")) uint difficulty;
}

struct InstanceBindRow(bool group)
{
    @Column(group ? "leaderGuid" : "guid") uint owner;
    uint instance, permanent;

    InstanceBindRecord toRecord() const
    {
        return InstanceBindRecord(group, owner, instance, permanent != 0);
    }
}

struct InstanceRespawnRow
{
    uint guid, instance;
    @Column("respawntime") long until;
}

struct InstanceLootRow(string column)
{
    uint instance, spawn;
    @Column("expires_at") long expiresAt;
    @Column(column) string contents;
}

struct BoundMapRow
{
    @Column("i.map") uint map;
    @Column("c.instance") uint instance;
}

struct InstanceMapRow
{
    uint map;
}

struct BindExtensionRow
{
    uint guid, instance, state;
}

struct TitanRuneRow
{
    uint instance, level, health, damage;
}

struct RaidResetRow
{
    @Column("mapid") uint map;
    @Column("resettime") long resetTime;
}
