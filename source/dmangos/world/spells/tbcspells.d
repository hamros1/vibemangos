/**
 * The spells of the 2.4.3 build: from the client's Spell.dbc, where 1.12's server reads them from the world
 * database's `spell_template` (CMaNGOS's TBC-DB leaves that table empty: docs/VERSIONS.md). Each record becomes a
 * row with the columns a `spell_template` query names, in its order (`spellDbcRows`), so the loaders' conversions
 * (`Row.as`) take it as they take a database row.
 *
 * The columns: Spell.dbc of build 8606, 216 fields, as CMaNGOS-tbc's `SpellEntry` numbers them (`tbcSpellColumns`).
 * What 2.4.3's file has differently: the school is a mask (`SchoolMask`; the school is its lowest bit), the family
 * flags are two columns (one 64-bit value), the name is the first of 16 locales. `AttributesServerside` is the
 * emulator's own, 0 here.
 */
module dmangos.world.spells.tbcspells;

import dmangos.mysql.connection : Row;

/// A Spell.dbc column: where it is, and how it is read.
struct SpellColumn
{
    uint column;
    char kind; /// 'u' unsigned, 's' signed, 'f' float, 't' text, 'q' a 64-bit value over two columns, 'm' the school from
               /// the school mask, 'z' none (0)
}

/// The `spell_template` columns the server reads, by name: where 2.4.3's Spell.dbc has each.
immutable SpellColumn[string] tbcSpellColumns;

shared static this()
{
    SpellColumn[string] c;
    void one(string name, uint column, char kind = 'u') { c[name] = SpellColumn(column, kind); }
    void three(string name, uint first, char kind = 'u')
    {
        foreach (i; 0 .. 3)
            one(name ~ cast(char)('1' + i), first + i, kind);
    }
    one("Id", 0); one("Category", 1); one("Dispel", 3); one("Mechanic", 4); one("Attributes", 5);
    one("AttributesEx", 6); one("AttributesEx2", 7); one("AttributesEx3", 8); one("AttributesEx4", 9);
    one("Stances", 12); one("StancesNot", 13); one("Targets", 14); one("TargetCreatureType", 15);
    one("RequiresSpellFocus", 16); one("FacingCasterFlags", 17); one("CasterAuraState", 18); one("TargetAuraState", 19); one("CastingTimeIndex", 22);
    one("RecoveryTime", 23); one("CategoryRecoveryTime", 24); one("InterruptFlags", 25); one("AuraInterruptFlags", 26);
    one("ChannelInterruptFlags", 27); one("ProcFlags", 28); one("ProcChance", 29); one("ProcCharges", 30);
    one("MaxLevel", 31); one("BaseLevel", 32); one("SpellLevel", 33); one("DurationIndex", 34); one("PowerType", 35);
    one("ManaCost", 36); one("ManaCostPerlevel", 37); one("ManaPerSecond", 38); one("ManaPerSecondPerLevel", 39);
    one("RangeIndex", 40); one("Speed", 41, 'f'); one("StackAmount", 43); one("Totem1", 44); one("Totem2", 45);
    foreach (i; 0 .. 8)
    {
        one("Reagent" ~ cast(char)('1' + i), 46 + i, 's');
        one("ReagentCount" ~ cast(char)('1' + i), 54 + i);
    }
    one("EquippedItemClass", 62, 's'); one("EquippedItemSubClassMask", 63, 's');
    three("Effect", 65); three("EffectDieSides", 68, 's'); three("EffectBaseDice", 71);
    three("EffectDicePerLevel", 74, 'f'); three("EffectRealPointsPerLevel", 77, 'f'); three("EffectBasePoints", 80, 's');
    three("EffectMechanic", 83); three("EffectImplicitTargetA", 86); three("EffectImplicitTargetB", 89);
    three("EffectRadiusIndex", 92); three("EffectApplyAuraName", 95); three("EffectAmplitude", 98);
    three("EffectMultipleValue", 101, 'f'); three("EffectChainTarget", 104); three("EffectItemType", 107);
    three("EffectMiscValue", 110, 's'); three("EffectTriggerSpell", 116); three("EffectPointsPerComboPoint", 119, 'f');
    one("SpellVisual", 122); one("SpellIconID", 124); one("SpellName", 127, 't'); one("ManaCostPercentage", 195);
    one("StartRecoveryCategory", 196); one("StartRecoveryTime", 197); one("MaxTargetLevel", 198);
    one("SpellFamilyName", 199); one("SpellFamilyFlags", 200, 'q'); one("MaxAffectedTargets", 202); one("DmgClass", 203);
    one("PreventionType", 204); three("DmgMultiplier", 206, 'f'); one("School", 215, 'm');
    one("AttributesServerside", 0, 'z');
    tbcSpellColumns = cast(immutable) c;
}

/// The fields of 2.4.3's Spell.dbc.
enum uint tbcSpellFields = 216;

/// The column names a `SELECT a, b, ... FROM spell_template` query reads, in order.
string[] queryColumns(string query) pure @safe
{
    import std.algorithm.iteration : map, splitter;
    import std.array : array;
    import std.string : indexOf, strip;

    const from = query.indexOf(" FROM ");
    return query[7 .. from].splitter(',').map!(c => c.strip).array;
}

/**
 * Spell.dbc's records (`data`, the whole file) as rows of `query`'s columns: what a `spell_template` query would
 * have read. A column the file has not (and that is not one of the converted ones) is an error at once.
 */
Row[] spellDbcRows(const(ubyte)[] data, string query)
{
    import std.conv : to;
    import std.exception : enforce;
    import std.format : format;
    import dmangos.dbc : DbcException;

    static uint word(const(ubyte)[] d, size_t at) { return d[at] | d[at + 1] << 8 | d[at + 2] << 16 | d[at + 3] << 24; }
    enforce!DbcException(data.length >= 20 && word(data, 0) == 0x43424457, "Spell.dbc: not a DBC file");
    const count = word(data, 4), fields = word(data, 8), size = word(data, 12), stringSize = word(data, 16);
    enforce!DbcException(fields == tbcSpellFields && size == fields * 4,
        format!"Spell.dbc: %s fields of %s bytes, not 2.4.3's %s"(fields, size, tbcSpellFields));
    const stringsAt = 20 + cast(size_t) count * size;
    enforce!DbcException(data.length >= stringsAt + stringSize, "Spell.dbc: truncated");
    const columns = queryColumns(query);
    SpellColumn[] plan;
    foreach (name; columns)
    {
        auto c = name in tbcSpellColumns;
        enforce!DbcException(c !is null, "Spell.dbc: no 2.4.3 column for spell_template." ~ name);
        plan ~= *c;
    }
    Row[] rows;
    rows.reserve(count);
    foreach (r; 0 .. count)
    {
        const at = 20 + cast(size_t) r * size;
        uint field(uint i) { return word(data, at + i * 4); }
        auto values = new string[plan.length];
        foreach (i, c; plan)
            final switch (c.kind)
            {
            case 'u':
                values[i] = field(c.column).to!string;
                break;
            case 's':
                values[i] = (cast(int) field(c.column)).to!string;
                break;
            case 'f':
                values[i] = (*cast(float*) &[field(c.column)][0]).to!string;
                break;
            case 'q':
                values[i] = (field(c.column) | ulong(field(c.column + 1)) << 32).to!string;
                break;
            case 'm':
            {
                import core.bitop : bsf;

                const mask = field(c.column);
                values[i] = (mask ? bsf(mask) : 0).to!string;
                break;
            }
            case 't':
            {
                const offset = stringsAt + field(c.column);
                size_t end = offset;
                while (end < data.length && data[end] != 0)
                    ++end;
                values[i] = (cast(const(char)[]) data[offset .. end]).idup;
                break;
            }
            case 'z':
                values[i] = "0";
                break;
            }
        rows ~= Row.of(values);
    }
    return rows;
}

unittest
{
    assert(queryColumns("SELECT Id, SpellName, School FROM spell_template") == ["Id", "SpellName", "School"]);
    assert(tbcSpellColumns["EffectBasePoints2"] == SpellColumn(81, 's'));
    assert(tbcSpellColumns["SpellFamilyFlags"].kind == 'q' && tbcSpellColumns["School"].column == 215);
}
