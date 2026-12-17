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
import dmangos.clientversion : isWotlk;
import dmangos.world.spells.ids : wotlkEffect;

/// A Spell.dbc column: where it is, and how it is read.
struct SpellColumn
{
    uint column;
    char kind; /// 'u' unsigned, 's' signed, 'f' float, 't' text, 'q' a 64-bit value over two columns, 'm' the school from
               /// the school mask, 'z' none (0),
               /// 'o' one where the column is not zero (3.3.5a's base dice: one with any die sides)
}

/// The `spell_template` columns the server reads, by name: where 2.4.3's Spell.dbc has each.
immutable SpellColumn[string] tbcSpellColumns;

/// A table of columns being made: by name.
private struct ColumnTable
{
    SpellColumn[string] c;

    void one(string name, uint column, char kind = 'u') { c[name] = SpellColumn(column, kind); }

    void three(string name, uint first, char kind = 'u')
    {
        foreach (i; 0 .. 3)
            one(name ~ '_' ~ cast(char)('1' + i), first + i, kind);
    }
}

shared static this()
{
    ColumnTable t;
    static if (isWotlk)
        wotlkColumns(t);
    else
        tbcColumns(t);
    t.one("attributes_serverside", 0, 'z');
    tbcSpellColumns = cast(immutable) t.c;
}

/// 3.3.5a's Spell.dbc (build 12340, 234 fields): each column where the client's `SpellRec` has it (baaronz/decomp
/// WoW/Source/DB/Rec/SpellRec.h; a localized string 17 columns), generated from it. Two shapeshift masks, three
/// family words, two visuals: the first ones. Neither dice field is left in 3.3.5a.
private void wotlkColumns(ref ColumnTable t)
{
    with (t)
    {
        one("id", 0, 'u');
        one("category", 1, 'u');
        one("dispel", 2, 'u');
        one("mechanic", 3, 'u');
        one("attributes", 4, 'u');
        one("attributes_ex", 5, 'u');
        one("attributes_ex_2", 6, 'u');
        one("attributes_ex_3", 7, 'u');
        one("attributes_ex_4", 8, 'u');
        one("attributes_ex_5", 9, 'u');
        one("attributes_ex_6", 10, 'u');
        one("caster_aura_state_not", 22, 'u');
        one("target_aura_state_not", 23, 'u');
        one("stances", 12, 'u');
        one("stances_not", 14, 'u');
        one("targets", 16, 'u');
        one("target_creature_type", 17, 'u');
        one("requires_spell_focus", 18, 'u');
        one("facing_caster_flags", 19, 'u');
        one("caster_aura_state", 20, 'u');
        one("target_aura_state", 21, 'u');
        one("casting_time_index", 28, 'u');
        one("recovery_time", 29, 'u');
        one("category_recovery_time", 30, 'u');
        one("interrupt_flags", 31, 'u');
        one("aura_interrupt_flags", 32, 'u');
        one("channel_interrupt_flags", 33, 'u');
        one("proc_flags", 34, 'u');
        one("proc_chance", 35, 'u');
        one("proc_charges", 36, 'u');
        one("max_level", 37, 'u');
        one("base_level", 38, 'u');
        one("spell_level", 39, 'u');
        one("duration_index", 40, 'u');
        one("power_type", 41, 'u');
        one("mana_cost", 42, 'u');
        one("mana_cost_per_level", 43, 'u');
        one("mana_per_second", 44, 'u');
        one("mana_per_second_per_level", 45, 'u');
        one("range_index", 46, 'u');
        one("speed", 47, 'f');
        one("stack_amount", 49, 'u');
        one("equipped_item_class", 68, 's');
        one("equipped_item_sub_class_mask", 69, 's');
        one("spell_visual", 131, 'u');
        one("spell_icon_id", 133, 'u');
        one("spell_name", 136, 't');
        one("mana_cost_percentage", 204, 'u');
        one("start_recovery_category", 205, 'u');
        one("start_recovery_time", 206, 'u');
        one("max_target_level", 207, 'u');
        one("spell_family_name", 208, 'u');
        one("spell_family_flags", 209, 'q');
        one("max_affected_targets", 212, 'u');
        one("damage_class", 213, 'u');
        one("prevention_type", 214, 'u');
        one("school_mask", 225, 'm');
        one("totem_1", 50); one("totem_2", 51);
        one("totem_category_1", 222); one("totem_category_2", 223);
        foreach (i; 0 .. 8) { one("reagent_" ~ cast(char)('1' + i), 52 + i, 's'); one("reagent_count_" ~ cast(char)('1' + i), 60 + i); }
        three("effect", 71, 'u');
        three("effect_die_sides", 74, 's');
        three("effect_real_points_per_level", 77, 'f');
        three("effect_base_points", 80, 's');
        three("effect_mechanic", 83, 'u');
        three("effect_implicit_target_a", 86, 'u');
        three("effect_implicit_target_b", 89, 'u');
        three("effect_radius_index", 92, 'u');
        three("effect_apply_aura_name", 95, 'u');
        three("effect_amplitude", 98, 'u');
        three("effect_multiple_value", 101, 'f');
        three("effect_chain_target", 104, 'u');
        three("effect_item_type", 107, 'u');
        three("effect_misc_value", 110, 's');
        three("effect_misc_value_b", 113, 's');
        three("effect_trigger_spell", 116, 'u');
        three("effect_points_per_combo_point", 119, 'f');
        three("damage_multiplier", 216, 'f');
        // 3.3.5a has neither column: an effect with die sides rolls from one (Power Word: Fortitude's 2 and one die
        // side, +3 Stamina; with none, its base points alone)
        three("effect_base_dice", 74, 'o'); three("effect_dice_per_level", 0, 'z');
        // An effect's class mask: three words each, from 122 (Improved Scorch's second: Scorch and Fireball in the
        // first, Frostfire Bolt in the second); the family's third word; the coefficients; the aura spells
        one("spell_family_flags_3", 211, 'u');
        foreach (i; 0 .. 3)
        {
            one("effect_class_mask_" ~ cast(char)('1' + i), 122 + 3 * i, 'q');
            one("effect_class_mask_3rd_" ~ cast(char)('1' + i), 124 + 3 * i, 'u');
        }
        three("effect_bonus_multiplier", 229, 'f');
        one("caster_aura_spell", 24); one("target_aura_spell", 25);
        one("rune_cost_id", 226, 'u'); // its runes and the runic power it gives (`SpellRuneCost.dbc`)
        one("exclude_caster_aura_spell", 26); one("exclude_target_aura_spell", 27);
    }
}

/// 2.4.3's Spell.dbc (build 8606, 216 fields).
private void tbcColumns(ref ColumnTable t)
{
    with (t)
    {
        one("id", 0); one("category", 1); one("dispel", 3); one("mechanic", 4); one("attributes", 5);
        one("attributes_ex", 6); one("attributes_ex_2", 7); one("attributes_ex_3", 8); one("attributes_ex_4", 9);
        one("attributes_ex_5", 10); one("attributes_ex_6", 11); one("caster_aura_state_not", 20); one("target_aura_state_not", 21);
        one("stances", 12); one("stances_not", 13); one("targets", 14); one("target_creature_type", 15);
        one("requires_spell_focus", 16); one("facing_caster_flags", 17); one("caster_aura_state", 18); one("target_aura_state", 19); one("casting_time_index", 22);
        one("recovery_time", 23); one("category_recovery_time", 24); one("interrupt_flags", 25); one("aura_interrupt_flags", 26);
        one("channel_interrupt_flags", 27); one("proc_flags", 28); one("proc_chance", 29); one("proc_charges", 30);
        one("max_level", 31); one("base_level", 32); one("spell_level", 33); one("duration_index", 34); one("power_type", 35);
        one("mana_cost", 36); one("mana_cost_per_level", 37); one("mana_per_second", 38); one("mana_per_second_per_level", 39);
        one("range_index", 40); one("speed", 41, 'f'); one("stack_amount", 43); one("totem_1", 44); one("totem_2", 45);
        one("totem_category_1", 212); one("totem_category_2", 213);
        foreach (i; 0 .. 8)
        {
            one("reagent_" ~ cast(char)('1' + i), 46 + i, 's');
            one("reagent_count_" ~ cast(char)('1' + i), 54 + i);
        }
        one("equipped_item_class", 62, 's'); one("equipped_item_sub_class_mask", 63, 's');
        three("effect", 65); three("effect_die_sides", 68, 's'); three("effect_base_dice", 71);
        three("effect_dice_per_level", 74, 'f'); three("effect_real_points_per_level", 77, 'f'); three("effect_base_points", 80, 's');
        three("effect_mechanic", 83); three("effect_implicit_target_a", 86); three("effect_implicit_target_b", 89);
        three("effect_radius_index", 92); three("effect_apply_aura_name", 95); three("effect_amplitude", 98);
        three("effect_multiple_value", 101, 'f'); three("effect_chain_target", 104); three("effect_item_type", 107);
        three("effect_misc_value", 110, 's'); three("effect_misc_value_b", 113, 's'); three("effect_trigger_spell", 116); three("effect_points_per_combo_point", 119, 'f');
        one("spell_visual", 122); one("spell_icon_id", 124); one("spell_name", 127, 't'); one("mana_cost_percentage", 195);
        one("start_recovery_category", 196); one("start_recovery_time", 197); one("max_target_level", 198);
        one("spell_family_name", 199); one("spell_family_flags", 200, 'q'); one("max_affected_targets", 202); one("damage_class", 203);
        one("prevention_type", 204); three("damage_multiplier", 206, 'f'); one("school_mask", 215, 'm');
        // (3.3.5a's only)
        one("spell_family_flags_3", 0, 'z');
        three("effect_class_mask", 0, 'z'); three("effect_class_mask_3rd", 0, 'z'); three("effect_bonus_multiplier", 0, 'z');
        one("caster_aura_spell", 0, 'z'); one("target_aura_spell", 0, 'z');
        one("exclude_caster_aura_spell", 0, 'z'); one("exclude_target_aura_spell", 0, 'z');
        one("rune_cost_id", 0, 'z');
    }
}

/// The fields of this build's Spell.dbc: 2.4.3's (or 3.3.5a's, 234).
enum uint tbcSpellFields = isWotlk ? 234 : 216;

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
 * The 1.12 effect a 2.4.3 summon is (`SPELL_EFFECT_SUMMON`, 28, with its `EffectMiscValueB` a SummonProperties.dbc
 * row: `group`, `title`, `slot`), so that the summons' handlers are 1.12's, by CMaNGOS-tbc's `EffectSummonType`:
 * pets (group 2) a pet; the controllable (3) possessed; else by the title: a totem in its slot (4), a companion (5),
 * a pet's or a guardian's (1, 2) a guardian, none a wild one. 0: none (an unknown row, left as it is).
 */
uint legacySummonEffect(uint group, uint title, uint slot) pure nothrow @nogc @safe
{
    enum uint groupPets = 2, groupControllable = 3;
    enum uint titleNone = 0, titlePet = 1, titleGuardian = 2, titleTotem = 4, titleCompanion = 5;
    if (group == groupPets)
        return 56;  // SPELL_EFFECT_SUMMON_PET
    if (group == groupControllable)
        return 73;  // SPELL_EFFECT_SUMMON_POSSESSED
    switch (title)
    {
    case titleNone: return 41;                                  // SPELL_EFFECT_SUMMON_WILD
    case titlePet, titleGuardian: return 42;                    // SPELL_EFFECT_SUMMON_GUARDIAN
    case titleTotem: return slot >= 1 && slot <= 4 ? 86 + slot : 74; // SPELL_EFFECT_SUMMON_TOTEM_SLOT1..4, or slotless
    case titleCompanion: return 97;                             // SPELL_EFFECT_SUMMON_CRITTER
    default: return 0;
    }
}

unittest
{
    assert(legacySummonEffect(1, 4, 2) == 88, "Earthbind Totem, the earth slot");
    assert(legacySummonEffect(1, 5, 5) == 97 && legacySummonEffect(3, 0, 0) == 73 && legacySummonEffect(2, 1, 0) == 56);
    assert(legacySummonEffect(0, 0, 0) == 41 && legacySummonEffect(1, 2, 0) == 42);
}

/**
 * Spell.dbc's records (`data`, the whole file) as rows of `query`'s columns: what a `spell_template` query would
 * have read. A column the file has not (and that is not one of the converted ones) is an error at once. With
 * SummonProperties.dbc (`summonProperties`, the whole file), a summon's `Effect` is its 1.12 kind
 * (`legacySummonEffect`).
 */
Row[] spellDbcRows(const(ubyte)[] data, string query, const(ubyte)[] summonProperties = null)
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
    // SummonProperties.dbc: id, group, faction, title, slot, flags
    uint[uint] summonEffects;
    if (summonProperties.length >= 20)
    {
        const propCount = word(summonProperties, 4), propSize = word(summonProperties, 12);
        foreach (p; 0 .. propCount)
        {
            const pa = 20 + cast(size_t) p * propSize;
            uint prop(uint i) { return word(summonProperties, pa + i * 4); }
            summonEffects[prop(0)] = legacySummonEffect(prop(1), prop(3), prop(4));
        }
    }
    // (3.3.5a's effect column is 71: its MiscValueB is at 113 as 2.4.3's)
    enum uint effectColumn = isWotlk ? 71 : 65, miscValueBColumn = 113,
        summonEffect = 28;
    Row[] rows;
    rows.reserve(count);
    foreach (r; 0 .. count)
    {
        const at = 20 + cast(size_t) r * size;
        uint field(uint i)
        {
            const value = word(data, at + i * 4);
            if (i >= effectColumn && i < effectColumn + 3 && value == summonEffect)
                if (const legacy = word(data, at + (miscValueBColumn + i - effectColumn) * 4) in summonEffects)
                    if (*legacy)
                        return *legacy;
            static if (isWotlk) // (its reused numbers, before the summons')
                if (i >= effectColumn && i < effectColumn + 3)
                    return wotlkEffect(value);
            return value;
        }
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
            case 'o':
                values[i] = field(c.column) ? "1" : "0";
                break;
            }
        rows ~= Row.of(values);
    }
    return rows;
}

/**
 * 3.3.5a: a summon of SummonProperties.dbc's vehicle group seats its summoner. Where its value names no spell to ride
 * with (Stampy's, the Skybreaker Cloudbuster's: 1), that is Ride Vehicle Hardcoded, as in TrinityCore and CMaNGOS.
 */
void nameVehicleRides(Spells)(Spells spells, const(ubyte)[] summonProperties)
{
    import dmangos.world.spells.ids : AuraType, SpellEffect;
    import std.algorithm.searching : canFind;

    enum uint groupVehicle = 4, rideHardcoded = 46_598;
    uint word(size_t at) { return *cast(const uint*) &summonProperties[at]; }
    bool[uint] vehicles;
    foreach (p; 0 .. word(4))
        if (word(20 + cast(size_t) p * word(12) + 4) == groupVehicle)
            vehicles[word(20 + cast(size_t) p * word(12))] = true;
    uint[2][] unnamed;
    foreach (id, ref const spell; spells.byId)
        foreach (uint i; 0 .. 3)
            if ((spell.effect[i] == SpellEffect.summonWild || spell.effect[i] == SpellEffect.summon)
                && cast(uint) spell.casting.miscValueB[i] in vehicles)
            {
                const ride = cast(uint) spell.simpleValue(i) in spells.byId;
                if (ride is null || !ride.casting.applyAuraName[].canFind(AuraType.controlVehicle))
                    unnamed ~= [id, i];
            }
    foreach (u; unnamed)
    {
        auto spell = spells.byId.edit(u[0]);
        spell.basePoints[u[1]] = rideHardcoded - 1;
        spell.baseDice[u[1]] = 1;
        spell.casting.dieSides[u[1]] = 1;
    }
}

unittest
{
    assert(queryColumns("SELECT id, spell_name, school_mask FROM spell_override") == ["id", "spell_name", "school_mask"]);
    assert(tbcSpellColumns["effect_base_points_2"] == SpellColumn(81, 's'));
    assert(tbcSpellColumns["spell_family_flags"].kind == 'q' && tbcSpellColumns["school_mask"].column == 215);
}
