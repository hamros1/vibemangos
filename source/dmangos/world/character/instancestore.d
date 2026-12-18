/**
 * The instance rows of the characters database (`instance`, its binds `character_instance`, `group_instance`, 3.3.5a's
 * `dmangos_instance_extend`), the raids' resets (`instance_reset`) and an instance's rows going: their reading and
 * writing for `CharacterStatements` (`dmangos.world.character.store`), which hands these calls on.
 */
module dmangos.world.character.instancestore;

import dmangos.clientversion : isTbc, isWotlk;
import dmangos.mysql : MySqlConnection;
import dmangos.world.data.database : BindExtensionRecord, TitanRuneRecord;

/// See the module documentation.
final class InstanceStatements
{
    private MySqlConnection characters;
    private bool extensionsReady, titanRunesReady;

    ///
    this(MySqlConnection characters)
    {
        this.characters = characters;
    }

    /// See `WorldDatabase.instanceBindsOf`.
    uint[uint] instanceBindsOf(uint player)
    {
        uint[uint] binds;
        foreach (row; characters.query!("SELECT i.map, c.instance FROM character_instance c JOIN instance i "
                ~ "ON i.id = c.instance WHERE c.guid = ?")(player))
            binds[row.get!uint(0)] = row.get!uint(1);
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
        const rows = characters.query!"SELECT map FROM instance WHERE id = ?"(id);
        return rows.length ? rows[0].get!uint(0) : uint.max;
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
            prepareExtensions();
            characters.execute!"DELETE FROM dmangos_instance_extend WHERE instance = ?"(id);
            prepareTitanRunes();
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
            prepareExtensions();
            foreach (row; characters.query!"SELECT guid, instance, state FROM dmangos_instance_extend"())
                found ~= BindExtensionRecord(row.get!uint(0), row.get!uint(1), cast(ubyte) row.get!uint(2));
        }
        return found;
    }

    /// 3.3.5a: the Titan Rune protocols begun in dungeon copies; none on other versions.
    TitanRuneRecord[] loadTitanRunes()
    {
        TitanRuneRecord[] found;
        static if (isWotlk)
        {
            prepareTitanRunes();
            foreach (row; characters.query!"SELECT instance, level, health, damage FROM dmangos_titan_rune"())
                found ~= TitanRuneRecord(row.get!uint(0), cast(ubyte) row.get!uint(1), row.get!uint(2), row.get!uint(3));
        }
        return found;
    }

    /// See `WorldDatabase.saveTitanRune`.
    void saveTitanRune(const TitanRuneRecord rune)
    {
        prepareTitanRunes();
        characters.execute!"REPLACE INTO dmangos_titan_rune (instance, level, health, damage) VALUES (?, ?, ?, ?)"(
            rune.instance, rune.level, rune.health, rune.damage);
    }

    /// See `WorldDatabase.saveBindExtension`.
    void saveBindExtension(uint guid, uint instance, ubyte state)
    {
        prepareExtensions();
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
        foreach (row; characters.query!"SELECT mapid, resettime FROM instance_reset"())
            found[row.get!uint(0)] = row.get!long(1);
        return found;
    }

    /// See `WorldDatabase.saveRaidReset`.
    void saveRaidReset(uint map, long time)
    {
        characters.execute!"REPLACE INTO instance_reset (mapid, resettime) VALUES (?, ?)"(map, time);
    }

    private void prepareExtensions()
    {
        if (extensionsReady)
            return;
        characters.execute!("CREATE TABLE IF NOT EXISTS dmangos_instance_extend (guid INT UNSIGNED NOT NULL, "
            ~ "instance INT UNSIGNED NOT NULL, state TINYINT UNSIGNED NOT NULL, PRIMARY KEY (guid, instance), "
            ~ "KEY (instance)) ENGINE=InnoDB")();
        extensionsReady = true;
    }

    // Made on first use (an older realm's database has no such table): a row by copy, gone with it (`deleteInstance`).
    private void prepareTitanRunes()
    {
        if (titanRunesReady)
            return;
        characters.execute!("CREATE TABLE IF NOT EXISTS dmangos_titan_rune (instance INT UNSIGNED NOT NULL, "
            ~ "level TINYINT UNSIGNED NOT NULL, health INT UNSIGNED NOT NULL, damage INT UNSIGNED NOT NULL, "
            ~ "PRIMARY KEY (instance)) ENGINE=InnoDB")();
        titanRunesReady = true;
    }
}
