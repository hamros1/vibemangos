/**
 * The spells 3.3.5a's server knows and its client does not (`server_spell`): lost quest items given back, summons,
 * quest credits. Each is told as the fields of the client's Spell.dbc it sets, and read as a file of that form
 * (`dmangos.world.spells.tbcspells`).
 */
module dmangos.world.spells.serverspells;

import dmangos.log;
import dmangos.mysql : DatabaseException, MySqlConnection;
import dmangos.world.spells.tbcspells : tbcSpellFields;

/// Field `field` of spell `spell` is `value`.
struct ServerSpellField
{
    uint spell, field, value;
}

/// The world database's server-side spells as a Spell.dbc, without those `known` to the client.
package(dmangos.world) const(ubyte)[] serverSpells(MySqlConnection world, scope bool delegate(uint id) known)
{
    enum noSuchTable = 1146; // (a world database from before it)
    ServerSpellField[] fields;
    try
        foreach (row; world.query!"SELECT spell_id, field, value FROM server_spell ORDER BY spell_id, field"())
            if (!known(row.get!uint(0)))
                fields ~= ServerSpellField(row.get!uint(0), row.get!uint(1), row.get!uint(2));
    catch (DatabaseException e)
        if (e.code != noSuchTable)
            throw e;
    return spellFile(fields);
}

/// A Spell.dbc of `fields` (by spell), all else 0, its texts empty.
const(ubyte)[] spellFile(const(ServerSpellField)[] fields)
{
    import std.bitmanip : nativeToLittleEndian;

    uint[] words;
    uint last;
    foreach (f; fields)
    {
        if (!words.length || f.spell != last)
        {
            words.length += tbcSpellFields;
            words[$ - tbcSpellFields] = last = f.spell;
        }
        if (f.field < tbcSpellFields)
            words[$ - tbcSpellFields + f.field] = f.value;
    }
    enum uint magic = 0x4342_4457; // "WDBC"
    const uint count = cast(uint)(words.length / tbcSpellFields);
    ubyte[] file;
    file.reserve(21 + words.length * 4);
    foreach (word; [magic, count, tbcSpellFields, cast(uint)(tbcSpellFields * 4), 1u])
        file ~= nativeToLittleEndian(word)[];
    foreach (word; words)
        file ~= nativeToLittleEndian(word)[];
    file ~= 0; // (the one text: "")
    if (count)
        info!"loaded %s spells of the server's alone"(count);
    return file;
}

unittest
{
    import dmangos.clientversion : isTbc, isWotlk;
    import dmangos.world.spells.tbcspells : spellDbcRows;

    static if (isTbc)
    {
        enum uint attributes = isWotlk ? 4 : 5, effect = isWotlk ? 71 : 65;
        const file = spellFile([ServerSpellField(7, attributes, 0x40),
            ServerSpellField(7, effect, 24), ServerSpellField(9, attributes, 1)]);
        auto rows = spellDbcRows(file, "SELECT id, attributes, effect_1 FROM spell_template");
        assert(rows.length == 2 && rows[0].get!uint(0) == 7 && rows[0].get!uint(1) == 0x40 && rows[0].get!uint(2) == 24);
        assert(rows[1].get!uint(0) == 9 && rows[1].get!uint(2) == 0);
        assert(!spellDbcRows(spellFile(null), "SELECT id FROM spell_template").length);
    }
}
