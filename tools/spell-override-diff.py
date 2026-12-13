#!/usr/bin/env python3
"""Where the 1.12 world database's `spell_override` (CMaNGOS-classic's `spell_template`, an edited copy of the client's
spells) differs from the 1.12.1 client's own Spell.dbc: per column, how many spells differ, and which.

    tools/spell-override-diff.py MYSQL_COMMAND... -- SPELL_DBC [--column NAME] [--limit N]

MYSQL_COMMAND is a mariadb client invocation for the world database that takes `-B -N -e QUERY`.
Server-side columns with no Spell.dbc field (`facing_caster_flags`, `effect_misc_value_b_*`, `attributes_serverside`)
are counted where they are not zero; spells Spell.dbc lacks (the emulator's own) are listed apart.
"""
import struct, subprocess, sys

# 1.12.1 Spell.dbc field index of each `spell_override` column (CMaNGOS-classic's DBCStructure SpellEntry order).
FIELDS = {
    'id': 0, 'category': 2, 'dispel': 4, 'mechanic': 5, 'attributes': 6, 'attributes_ex': 7, 'attributes_ex_2': 8,
    'attributes_ex_3': 9, 'attributes_ex_4': 10, 'stances': 11, 'stances_not': 12, 'targets': 13,
    'target_creature_type': 14, 'requires_spell_focus': 15, 'caster_aura_state': 16, 'target_aura_state': 17,
    'casting_time_index': 18, 'recovery_time': 19, 'category_recovery_time': 20, 'interrupt_flags': 21,
    'aura_interrupt_flags': 22, 'channel_interrupt_flags': 23, 'proc_flags': 24, 'proc_chance': 25,
    'proc_charges': 26, 'max_level': 27, 'base_level': 28, 'spell_level': 29, 'duration_index': 30,
    'power_type': 31, 'mana_cost': 32, 'mana_cost_per_level': 33, 'mana_per_second': 34,
    'mana_per_second_per_level': 35, 'range_index': 36, 'speed': 37, 'stack_amount': 39,
    'equipped_item_class': 58, 'equipped_item_sub_class_mask': 59, 'spell_visual': 115, 'spell_icon_id': 117,
    'spell_name': 120, 'mana_cost_percentage': 156, 'start_recovery_category': 157, 'start_recovery_time': 158,
    'max_target_level': 159, 'spell_family_name': 160, 'spell_family_flags': 161, 'max_affected_targets': 163,
    'damage_class': 164, 'prevention_type': 165,
}
for i in (1, 2):
    FIELDS['totem_%d' % i] = 39 + i
for i in range(1, 9):
    FIELDS['reagent_%d' % i] = 41 + i
    FIELDS['reagent_count_%d' % i] = 49 + i
PER_EFFECT = {'effect': 61, 'effect_die_sides': 64, 'effect_base_dice': 67, 'effect_dice_per_level': 70,
              'effect_real_points_per_level': 73, 'effect_base_points': 76, 'effect_mechanic': 79,
              'effect_implicit_target_a': 82, 'effect_implicit_target_b': 85, 'effect_radius_index': 88,
              'effect_apply_aura_name': 91, 'effect_amplitude': 94, 'effect_multiple_value': 97,
              'effect_chain_target': 100, 'effect_item_type': 103, 'effect_misc_value': 106,
              'effect_trigger_spell': 109, 'effect_points_per_combo_point': 112, 'damage_multiplier': 167}
for name, base in PER_EFFECT.items():
    for i in range(3):
        FIELDS['%s_%d' % (name, i + 1)] = base + i
FLOATS = {37, 70, 71, 72, 73, 74, 75, 97, 98, 99, 112, 113, 114, 167, 168, 169}
SERVER_ONLY = ['facing_caster_flags', 'effect_misc_value_b_1', 'effect_misc_value_b_2', 'effect_misc_value_b_3',
               'attributes_serverside']


def read_dbc(path):
    data = open(path, 'rb').read()
    assert data[:4] == b'WDBC'
    records, fields, size, strings = struct.unpack('<4I', data[4:20])
    body = data[20:20 + records * size]
    table = data[20 + records * size:]
    spells = {}
    for r in range(records):
        raw = body[r * size:(r + 1) * size]
        ints = struct.unpack('<%dI' % fields, raw)
        floats = struct.unpack('<%df' % fields, raw)
        row = list(ints)
        for f in FLOATS:
            row[f] = floats[f]
        row[120] = table[ints[120]:table.index(b'\0', ints[120])].decode('utf-8', 'replace')
        row[161] = ints[161] | ints[162] << 32  # SpellFamilyFlags, a 64-bit mask
        spells[ints[0]] = row
    return spells


def same(column, ours, theirs):
    if FIELDS[column] in FLOATS:
        a, b = float(ours), float(theirs)
        return abs(a - b) <= 1e-4 * max(1.0, abs(a), abs(b))  # (the database's are decimal: relative)
    if column == 'spell_name':
        return ours == theirs
    mask = 0xFFFFFFFFFFFFFFFF if column == 'spell_family_flags' else 0xFFFFFFFF  # (-1 is 0xFFFFFFFF in Spell.dbc)
    return int(float(ours)) & mask == int(theirs) & mask


def main(argv):
    split = argv.index('--')
    mysql, rest = argv[:split], argv[split + 1:]
    dbc_path = rest[0]
    only = rest[rest.index('--column') + 1] if '--column' in rest else None
    limit = int(rest[rest.index('--limit') + 1]) if '--limit' in rest else 12
    columns = list(FIELDS) + ['school_mask'] + SERVER_ONLY
    out = subprocess.run(mysql + ['-B', '-N', '-e', 'SELECT %s FROM spell_override' % ', '.join(columns)],
                         check=True, capture_output=True, text=True).stdout
    dbc = read_dbc(dbc_path)
    differs = {c: [] for c in columns}
    own = []
    for line in out.splitlines():
        values = dict(zip(columns, line.split('\t')))
        spell = int(values['id'])
        row = dbc.get(spell)
        if row is None:
            own.append((spell, values['spell_name']))
            continue
        for c in FIELDS:
            if not same(c, values[c], row[FIELDS[c]]):
                differs[c].append((spell, row[120], values[c], row[FIELDS[c]]))
        if int(values['school_mask']) != 1 << row[1]:
            differs['school_mask'].append((spell, row[120], values['school_mask'], 1 << row[1]))
        for c in SERVER_ONLY:
            if values[c] not in ('0', '0.0', ''):
                differs[c].append((spell, row[120], values[c], '-'))
    if only:
        for spell, name, ours, theirs in differs[only]:
            print('%6d %-40s ours %s, Spell.dbc %s' % (spell, name[:40], ours, theirs))
        return
    touched = {d[0] for c in columns for d in differs[c]}
    print('%d spells in spell_override, %d differ from Spell.dbc somewhere; %d are not in Spell.dbc'
          % (len(out.splitlines()), len(touched), len(own)))
    for c in sorted(columns, key=lambda c: -len(differs[c])):
        if differs[c]:
            sample = ', '.join('%d %s' % (d[0], d[1][:24]) for d in differs[c][:limit])
            print('%-32s %5d  %s' % (c, len(differs[c]), sample))
    print('not in Spell.dbc:', ', '.join('%d %s' % s for s in own))


if __name__ == '__main__':
    main(sys.argv[1:])
