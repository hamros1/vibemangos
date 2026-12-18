#!/usr/bin/env python3
"""Compares a world database built by `tools/database.sh migrate-world` with tools/world/schema.py: the same tables,
and in each the same columns with the same types, nullability and primary key. Fails with each difference.

    tools/world/schema-check.py MARIADB [CONNECTION OPTIONS ...] DATABASE
"""
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import schema  # noqa: E402


def main():
    *client, database = sys.argv[1:]
    query = ("SELECT table_name, column_name, column_type, is_nullable, column_key FROM information_schema.columns "
             f"WHERE table_schema = '{database}' ORDER BY table_name, ordinal_position")
    rows = subprocess.run(client + ['--batch', '--skip-column-names', '-e', query], check=True, capture_output=True,
                          text=True).stdout.splitlines()
    built = {}
    for row in rows:
        table, column, sql, nullable, key = row.split('\t')
        built.setdefault(table, []).append((column, sql, nullable == 'YES', key == 'PRI'))
    missing = [name for name in schema.OWN if name not in built]
    # (the bookkeeping tables of the migrations 0001 and 0035, and of tools/world/edits.py)
    for name in ['dmangos_schema_version', 'dmangos_edit', 'dmangos_fix_applied', 'dmangos_world_catalog',
                 *schema.OWN]:
        built.pop(name, None)
    wanted = {t['name']: [(c['name'], c['sql'], c['null'], c['key']) for c in t['columns']] for t in schema.TABLES}
    triggers = {r for r in subprocess.run(client + ['--batch', '--skip-column-names', '-e', "SELECT trigger_name FROM "
                f"information_schema.triggers WHERE trigger_schema = '{database}'"], check=True, capture_output=True,
                text=True).stdout.split()}
    edits = {f'{t}_{event}_edit' for t in schema.EDITABLE for event in ('insert', 'update', 'delete')}
    problems = [f'{name}: built or named, not both' for name in sorted(triggers ^ edits)]
    problems += [f'{name}: our own table, not built' for name in missing]
    for name in sorted(set(built) | set(wanted)):
        if name not in built:
            problems.append(f'{name}: in schema.py, not built')
        elif name not in wanted:
            problems.append(f'{name}: built, not in schema.py')
        elif built[name] != wanted[name]:
            have, want = dict((c[0], c[1:]) for c in built[name]), dict((c[0], c[1:]) for c in wanted[name])
            for column in sorted(set(have) | set(want)):
                if have.get(column) != want.get(column):
                    problems.append(f'{name}.{column}: built {have.get(column)}, schema.py {want.get(column)}')
            if not any(p.startswith(name + '.') for p in problems) and [c[0] for c in built[name]] != [
                    c[0] for c in wanted[name]]:
                problems.append(f'{name}: its columns are in another order')
    for p in problems:
        print(p)
    if problems:
        sys.exit(1)
    print(f'{len(wanted)} tables as schema.py says')


if __name__ == '__main__':
    main()
