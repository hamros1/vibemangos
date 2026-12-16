/**
 * 3.3.5a: the heroic dungeon's or 25-player raid's spell of those the client's `SpellDifficulty.dbc` does not pair (the
 * world database's `spell_difficulty`).
 */
module dmangos.world.data.largerspells;

import dmangos.mysql : DatabaseException, MySqlConnection;

/// Each such spell's larger version.
uint[uint] loadLargerSpells(MySqlConnection world)
{
    enum noSuchTable = 1146; // (a world database from before it)
    uint[uint] larger;
    try
        foreach (row; world.query!"SELECT spell_id, larger_spell_id FROM spell_difficulty"())
            larger[row.get!uint(0)] = row.get!uint(1);
    catch (DatabaseException e)
        if (e.code != noSuchTable)
            throw e;
    return larger;
}
