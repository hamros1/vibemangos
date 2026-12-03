#!/usr/bin/env python3
"""What game masters edited in one of our world databases, kept over a re-import (docs/WORLD-DB-PROPOSAL.md, step D).

Triggers on the tables they edit write each edit in `dmangos_edit` (tools/world/schema.py, EDITABLE). The importer, about
to replace a database, saves the edited tables and our own (OWN) in TARGET_edits, and puts the edits back afterwards. An
import that dies in between leaves TARGET_edits, and the next one starts from it.

    tools/world/edits.py mark LIVE FRESH -- MARIADB [CONNECTION OPTIONS ...]

writes in LIVE's `dmangos_edit` every difference from FRESH, the same version just imported: the edits made before there
were triggers.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import schema  # noqa: E402


def _tables(db, database):
    return {r[0] for r in db.run(f"SELECT table_name FROM information_schema.tables WHERE table_schema = '{database}'")}


def _columns(db, database, table):
    return [r[0] for r in db.run("SELECT column_name FROM information_schema.columns WHERE table_schema = "
                                 f"'{database}' AND table_name = '{table}' ORDER BY ordinal_position")]


def _common(db, a, b, table):
    second = set(_columns(db, b, table))
    return [c for c in _columns(db, a, table) if c in second]


def _key(table, alias):
    return "CONCAT_WS(':', " + ', '.join(f'{alias}.`{k}`' for k in schema.EDITABLE[table]) + ')'


def _primary(table):
    return [c['name'] for t in schema.TABLES if t['name'] == table for c in t['columns'] if c['key']]


def save(db, target):
    """TARGET's edits in TARGET_edits, and its name; None if TARGET keeps none."""
    kept = target + '_edits'
    if 'complete' in _tables(db, kept):
        print(f'{kept}: the edits an earlier import had not put back yet')
        return kept
    have = _tables(db, target)
    if 'dmangos_edit' not in have:
        return None
    db.run(f'DROP DATABASE IF EXISTS `{kept}`')
    db.run(f'CREATE DATABASE `{kept}`')
    for table in ['dmangos_edit', *schema.EDITABLE, *schema.OWN]:
        if table in have:
            db.run(f'CREATE TABLE `{kept}`.`{table}` LIKE `{target}`.`{table}`')
            db.run(f'INSERT INTO `{kept}`.`{table}` SELECT * FROM `{target}`.`{table}`')
    db.run(f'CREATE TABLE `{kept}`.`complete` (`yes` int)')  # last: before it, TARGET has not been dropped
    return kept


def put_back(db, kept, target):
    """The edits of KEPT on the fresh TARGET; KEPT goes when all are there."""
    have = _tables(db, kept)
    done = gone = 0
    for table in schema.EDITABLE:
        if table not in have:
            continue
        names = _common(db, kept, target, table)
        listed = ', '.join(f'`{n}`' for n in names)
        whole = f"SELECT row_key FROM `{kept}`.dmangos_edit WHERE table_name = '{table}' AND column_name = ''"
        db.run(f'DELETE t FROM `{target}`.`{table}` t JOIN ({whole}) e ON e.row_key = {_key(table, "t")}', target)
        db.run(f'INSERT INTO `{target}`.`{table}` ({listed}) SELECT {", ".join(f"o.`{n}`" for n in names)} '
               f'FROM `{kept}`.`{table}` o JOIN ({whole}) e ON e.row_key = {_key(table, "o")}')
        done += int(db.value(f'SELECT COUNT(*) FROM ({whole}) e'))
        edited = [r[0] for r in db.run(f"SELECT DISTINCT column_name FROM `{kept}`.dmangos_edit WHERE table_name = "
                                       f"'{table}' AND column_name <> ''")]
        for column in edited:
            if column not in names:
                sys.exit(f'FAIL: {table}.{column} was edited and is no column now ({kept} keeps the edits)')
            rows = (f"`{kept}`.dmangos_edit e JOIN `{kept}`.`{table}` o ON e.row_key = {_key(table, 'o')} "
                    f"JOIN `{target}`.`{table}` t ON e.row_key = {_key(table, 't')} ")
            which = f"e.table_name = '{table}' AND e.column_name = '{column}' AND e.row_key NOT IN ({whole})"
            db.run(f'UPDATE {rows} SET t.`{column}` = o.`{column}` WHERE {which}')
            done += int(db.value(f'SELECT COUNT(*) FROM {rows} WHERE {which}'))
            missing = db.run(
                f"SELECT e.row_key FROM `{kept}`.dmangos_edit e WHERE {which} AND e.row_key NOT IN "
                f"(SELECT {_key(table, 't')} FROM `{target}`.`{table}` t)")
            for row in missing:
                print(f'NOT PUT BACK: {table} {row[0]} {column}: upstream has no such row any more')
                gone += 1
    for table in schema.OWN:
        if table in have:
            names = ', '.join(f'`{n}`' for n in _common(db, kept, target, table))
            db.run(f'DELETE FROM `{target}`.`{table}`')
            db.run(f'INSERT INTO `{target}`.`{table}` ({names}) SELECT {names} FROM `{kept}`.`{table}`')
    db.run(f'INSERT INTO `{target}`.dmangos_edit SELECT * FROM `{kept}`.dmangos_edit')
    db.run(f'DROP DATABASE `{kept}`')
    if done or gone:
        print(f'{target}: {done} edits put back, {gone} not')


def mark(db, live, fresh):
    total = 0
    for table, keys in schema.EDITABLE.items():
        names = _common(db, live, fresh, table)
        primary = _primary(table)
        on = ' AND '.join(f'a.`{k}` = b.`{k}`' for k in primary)
        note = f"INSERT IGNORE INTO `{live}`.dmangos_edit SELECT '{table}', "
        for one, other in ((live, fresh), (fresh, live)):
            db.run(f"{note}{_key(table, 'a')}, '' FROM `{one}`.`{table}` a LEFT JOIN `{other}`.`{table}` b ON {on} "
                   f'WHERE b.`{primary[0]}` IS NULL')
        for column in names:
            if column not in primary:
                db.run(f"{note}{_key(table, 'a')}, '{column if primary == keys else ''}' FROM `{live}`.`{table}` a "
                       f'JOIN `{fresh}`.`{table}` b ON {on} WHERE NOT (a.`{column}` <=> b.`{column}`)')
        count = int(db.value(f"SELECT COUNT(*) FROM `{live}`.dmangos_edit WHERE table_name = '{table}'"))
        if count:
            print(f'{table}: {count} edits')
        total += count
    print(f'{live}: {total} edits marked')


def main():
    if len(sys.argv) < 6 or sys.argv[1] != 'mark' or sys.argv[4] != '--':
        sys.exit(__doc__)
    import importlib
    mark(importlib.import_module('import').Db(sys.argv[5:]), sys.argv[2], sys.argv[3])


if __name__ == '__main__':
    main()
