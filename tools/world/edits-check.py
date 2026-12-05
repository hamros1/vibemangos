#!/usr/bin/env python3
"""Checks that a game master's edits outlive a re-import (tools/world/edits.py): edits a scratch database in each way,
imports it again, and looks for each edit, and for nothing else changed.

    tools/world/edits-check.py SOURCE SCRATCH FIXES -- MARIADB [CONNECTION OPTIONS ...]

SCRATCH is one of our databases, imported from SOURCE; it is edited and replaced. FIXES names SOURCE's kind (its
fixes, `classic` or `tbc`: tools/world/import.py's --fixes), which the import needs for its units.
"""
import importlib
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import schema  # noqa: E402

EDITS = """
UPDATE creature_spawn SET x = x + 5 WHERE id = {moved};
DELETE FROM creature_spawn WHERE id = {deleted};
INSERT INTO creature_spawn (def_id, map, x, y, z, orientation) SELECT def_id, 0, 1, 2, 3, 0 FROM creature_spawn WHERE id = {moved};
UPDATE creature_def SET scale = 7 WHERE id = {creature};
DELETE FROM creature_spawn_waypoint WHERE creature_spawn_id = {path} AND point > 1;
UPDATE vendor_item SET max_count = 77 WHERE creature_def_id = 66 AND item_id = 2901;
DELETE FROM vendor_item WHERE creature_def_id = 66 AND item_id = 2320;
INSERT INTO teleport_location (x, y, z, orientation, map, name) VALUES (1, 2, 3, 4, 0, 'EditsCheck');
INSERT INTO dmangos_gm_spawn_link (follower, leader) VALUES ({moved}, {path});
"""


def main():
    if len(sys.argv) < 6 or sys.argv[4] != '--':
        sys.exit(__doc__)
    source, scratch, fixes, client = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[5:]
    db = importlib.import_module('import').Db(client)

    def imported(*flags):
        subprocess.run([sys.executable, '-B', os.path.join(HERE, 'import.py'), source, scratch, '--replace', '--fixes', fixes,
                        *flags, '--',
                        *client], check=True, stdout=subprocess.DEVNULL)

    def contents():
        return {t: set(map(tuple, db.run(f'SELECT * FROM `{t}`', scratch)))
                for t in [*schema.EDITABLE, *schema.OWN, 'dmangos_edit']}

    imported('--forget-edits')
    plain = contents()
    if plain['dmangos_edit']:
        sys.exit('FAIL: the import noted edits of its own')
    ids = [r[0] for r in db.run('SELECT id FROM creature_spawn ORDER BY id LIMIT 2', scratch)]
    names = dict(moved=ids[0], deleted=ids[1], creature=db.value('SELECT MIN(id) FROM creature_def', scratch),
                 path=db.value('SELECT creature_spawn_id FROM creature_spawn_waypoint WHERE point = 2 LIMIT 1', scratch))
    # As a game master's: not through Db, whose writes are the importer's.
    subprocess.run(client + [scratch], input=EDITS.format(**names), text=True, check=True)
    edited = contents()
    if not any(int(r[0]) >= schema.FIRST_OWN['creature_spawn'] for r in edited['creature_spawn'] - plain['creature_spawn']):
        sys.exit('FAIL: an added spawn has a number upstream may take')
    for table in ('creature_spawn', 'creature_def', 'creature_spawn_waypoint', 'vendor_item', 'teleport_location',
                  'dmangos_gm_spawn_link', 'dmangos_edit'):
        if edited[table] == plain[table]:
            sys.exit(f'FAIL: the check edits nothing in {table}')
    for again in (1, 2):  # the edits put back are edits still
        imported()
        now = contents()
        wrong = [t for t in edited if now[t] != edited[t]]
        if wrong:
            t = wrong[0]
            sys.exit(f'FAIL: after import {again} differs: {wrong}; {t}: lost {list(edited[t] - now[t])[:2]}, '
                     f'new {list(now[t] - edited[t])[:2]}')
    # An import that died after dropping the database: its edits wait in SCRATCH_edits.
    edits = importlib.import_module('edits')
    edits.save(db, scratch)
    db.run(f'DROP DATABASE `{scratch}`')
    imported()
    if contents() != edited:
        sys.exit('FAIL: an import after one that died lost edits')
    # A database edited before there were triggers: its differences from a fresh import are marked.
    db.run('DELETE FROM dmangos_edit', scratch)
    fresh = scratch + '_fresh'
    subprocess.run([sys.executable, '-B', os.path.join(HERE, 'import.py'), source, fresh, '--replace', '--fixes', fixes,
                    '--forget-edits', '--', *client], check=True, stdout=subprocess.DEVNULL)
    subprocess.run([sys.executable, '-B', os.path.join(HERE, 'edits.py'), 'mark', scratch, fresh, '--', *client], check=True,
                   stdout=subprocess.DEVNULL)
    db.run(f'DROP DATABASE `{fresh}`')
    marked = contents()
    if marked['dmangos_edit'] != edited['dmangos_edit']:
        sys.exit(f"FAIL: marked {sorted(marked['dmangos_edit'] ^ edited['dmangos_edit'])[:6]} other than the triggers")
    print(f"{len(edited['dmangos_edit'])} edits kept over a re-import, a died import and a marking")


if __name__ == '__main__':
    main()
