#!/usr/bin/env python3
"""The spells 3.3.5a's server knows and its client does not, which our world database casts (`server_spell`).

Reads TrinityCore's `spell_dbc` (database tdb335), the client's Spell.dbc, and what wotlkworld casts: rules, database
scripts, clicked creatures, AI events, quests. Writes the rows as SQL: each spell's fields of Spell.dbc that are not 0.

    tools/world/server-spells.py SPELL.DBC > sql/world/fixes/wotlk/0084-server-spells.sql
"""
import os, struct, subprocess, sys

HOME = os.path.expanduser('~')
CLIENT = [HOME + '/dmangos-server/mariadb/usr/bin/mariadb', '-S', HOME + '/.cache/dmangos-harness/run/mysql.sock',
          '-u', 'mangos', '-N', '-B']
# Spell.dbc's field of each spell_dbc column (build 12340); a list for three effects.
FIELDS = {'Dispel': 2, 'Mechanic': 3, 'Attributes': 4, 'AttributesEx': 5, 'AttributesEx2': 6, 'AttributesEx3': 7,
          'AttributesEx4': 8, 'AttributesEx5': 9, 'AttributesEx6': 10, 'AttributesEx7': 11, 'Stances': 12,
          'StancesNot': 14, 'Targets': 16, 'CastingTimeIndex': 28, 'AuraInterruptFlags': 32, 'ProcFlags': 34,
          'ProcChance': 35, 'ProcCharges': 36, 'MaxLevel': 37, 'BaseLevel': 38, 'SpellLevel': 39, 'DurationIndex': 40,
          'RangeIndex': 46, 'StackAmount': 49, 'EquippedItemClass': 68, 'EquippedItemSubClassMask': 69,
          'EquippedItemInventoryTypeMask': 70, 'MaxTargetLevel': 207, 'SpellFamilyName': 208, 'SpellFamilyFlags1': 209,
          'SpellFamilyFlags2': 210, 'SpellFamilyFlags3': 211, 'MaxAffectedTargets': 212, 'DmgClass': 213,
          'PreventionType': 214, 'AreaGroupId': 224, 'SchoolMask': 225}
EFFECTS = {'Effect': 71, 'EffectDieSides': 74, 'EffectRealPointsPerLevel': 77, 'EffectBasePoints': 80,
           'EffectMechanic': 83, 'EffectImplicitTargetA': 86, 'EffectImplicitTargetB': 89, 'EffectRadiusIndex': 92,
           'EffectApplyAuraName': 95, 'EffectAmplitude': 98, 'EffectMultipleValue': 101, 'EffectItemType': 107,
           'EffectMiscValue': 110, 'EffectMiscValueB': 113, 'EffectTriggerSpell': 116, 'DmgMultiplier': 216}
FIELDS.update({f'{name}{i + 1}': first + i for name, first in EFFECTS.items() for i in range(3)})
ANYWHERE = 13  # SpellRange.dbc's, for a spell that gives no range
CASTS = [
    "SELECT what_1 FROM creature_rule WHERE action IN (11, 75, 85, 86, 134)",
    "SELECT data_long_1 FROM db_script WHERE command = 15",
    "SELECT spell_id FROM spell_click",
    "SELECT source_spell FROM quest UNION SELECT reward_spell_cast FROM quest",
] + [f"SELECT action_{i}_param_1 FROM creature_ai_event WHERE action_{i}_type = 11" for i in (1, 2, 3)]


def ask(database, query):
    out = subprocess.run(CLIENT + [database, '-e', query], capture_output=True, text=True, check=True).stdout
    return [line.split('\t') for line in out.splitlines()]


def client_spells(path):
    data = open(path, 'rb').read()
    count, _, size, _ = struct.unpack('<4I', data[4:20])
    return {struct.unpack_from('<I', data, 20 + i * size)[0] for i in range(count)}


def word(kind, text):
    """The 32 bits of `text` in Spell.dbc."""
    if kind == 'float':
        value = float(text)
        return 0 if abs(value) > 1e6 else struct.unpack('<I', struct.pack('<f', value))[0]  # (-1e17: never set)
    return int(text) & 0xffffffff


def main():
    known = client_spells(sys.argv[1])
    columns = [(c[0], c[1]) for c in ask('tdb335', 'SHOW COLUMNS FROM spell_dbc')]
    theirs = {int(r[0]): r for r in ask('tdb335', 'SELECT * FROM spell_dbc')}
    wanted = sorted({int(r[0]) for q in CASTS for r in ask('wotlkworld', q)} - known - {0})
    rows, names, missing = [], {}, []
    while wanted:
        spell = wanted.pop(0)
        if spell in names or spell in known or spell == 0:
            continue
        if spell not in theirs:
            missing.append(spell)
            continue
        fields = {FIELDS[n]: word(k, v) for (n, k), v in zip(columns, theirs[spell]) if n in FIELDS}
        fields[46] = fields[46] or ANYWHERE
        names[spell] = theirs[spell][[c[0] for c in columns].index('SpellName')]
        rows += [(spell, f, v) for f, v in sorted(fields.items()) if v]
        wanted += [fields[116 + i] for i in range(3)]
    print("-- The spells 3.3.5a's server knows and its client does not, which this database casts: their fields of")
    print("-- Spell.dbc that are not 0. Written by tools/world/server-spells.py: change that, not this.")
    print('DELETE FROM `server_spell`;')
    for start in range(0, len(rows), 1000):
        print('INSERT INTO `server_spell` (`spell_id`, `field`, `value`) VALUES')
        print(',\n'.join('    (%d, %d, %d)' % r for r in rows[start:start + 1000]) + ';')
    print('%d spells, %d fields; nowhere: %s' % (len(names), len(rows), missing), file=sys.stderr)


if __name__ == '__main__':
    main()
