#!/usr/bin/env python3
"""The world fixes (sql/world/fixes/FLAVOR/*.sql) a world database has, recorded in its `dmangos_fix_applied` (the
migration 0035): each file's name and the sha256 of its text.

    tools/world/fixes.py apply DATABASE FLAVOR -- MARIADB [CONNECTION OPTIONS ...]
        applies, in order, each file of FLAVOR not recorded, or recorded with other text (it was changed since: each
        file is safe to run again), and records it; stops at the first error
    tools/world/fixes.py baseline DATABASE FLAVOR -- ...
        records every file of FLAVOR as applied, running none: for a database known to have them all
    tools/world/fixes.py status DATABASE FLAVOR -- ...
        lists the files apply would run; fails if there are any
    tools/world/fixes.py rerun-check SOURCE FLAVOR [--in-place] -- ...
        copies SOURCE (a world database with FLAVOR's fixes) to dmangos_fixes_check and runs each file there twice:
        fails at the first that cannot be run again. --in-place runs them on SOURCE itself (a scratch database).

tools/database.sh apply-fixes and baseline-fixes call the first two; tools/world/import.py and import-trinity.py
record what they apply with `recorded`.
"""
import glob
import hashlib
import os
import re
import subprocess
import sys

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
FLAVORS = ('classic', 'tbc', 'wotlk')
SCRATCH = 'dmangos_fixes_check'


def files(flavor):
    """FLAVOR's fix files, in the order they are applied: (name as recorded, path)."""
    if flavor not in FLAVORS:
        sys.exit(f'FAIL: no fixes named {flavor} (one of {", ".join(FLAVORS)})')
    paths = sorted(glob.glob(os.path.join(REPO, 'sql', 'world', 'fixes', flavor, '*.sql')))
    return [(f'{flavor}/{os.path.basename(p)}', p) for p in paths]


def sha(path):
    with open(path, 'rb') as f:
        return hashlib.sha256(f.read()).hexdigest()


# 3.3.5a's placements a fix brings back may have stayed in TrinityCore's world (import-trinity.py's match_spawns): then
# the one there is kept.
PLACED = re.compile(r'^INSERT INTO (?=(creature_spawn|gameobject_spawn|pool_|game_event_)\w* ?\()', re.M)


def text(flavor, path):
    """The statements of the file at `path`, as they are applied."""
    with open(path) as f:
        sql = f.read()
    return PLACED.sub('INSERT IGNORE INTO ', sql) if flavor == 'wotlk' else sql


def record_sql(name, digest):
    return (f"\nREPLACE INTO dmangos_fix_applied (name, sha) VALUES ('{name}', '{digest}');\n")


def recorded(flavor, path):
    """The file at `path`, as it is applied, followed by the statement that records it: run as one, the record is made
    only when every statement before it succeeded."""
    return text(flavor, path) + record_sql(f'{flavor}/{os.path.basename(path)}', sha(path))


def run(client, database, sql):
    """Runs `sql` on `database`, stopping at its first error. Returns (ok, stdout or the error)."""
    result = subprocess.run(client + ['--batch', '--skip-column-names', '--skip-force', database],
                            input='SET @dmangos_importing = 1;\n' + sql, capture_output=True, text=True)
    return (result.returncode == 0, result.stdout if result.returncode == 0 else result.stderr.strip())


def query(client, database, sql):
    ok, out = run(client, database, sql)
    if not ok:
        sys.exit(f'FAIL: {database}: {out}')
    return [line.split('\t') for line in out.splitlines()]


def applied(client, database):
    have = query(client, database, "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = DATABASE() "
                                   "AND table_name = 'dmangos_fix_applied'")
    if have[0][0] == '0':
        sys.exit(f'FAIL: {database} has no dmangos_fix_applied: run tools/database.sh migrate-world {database} first')
    return dict(query(client, database, 'SELECT name, sha FROM dmangos_fix_applied'))


def pending(client, database, flavor):
    done = applied(client, database)
    return [(name, path, done.get(name)) for name, path in files(flavor) if done.get(name) != sha(path)]


def apply(client, database, flavor):
    todo = pending(client, database, flavor)
    for name, path, before in todo:
        ok, out = run(client, database, recorded(flavor, path))
        if not ok:
            sys.exit(f'FAIL: {name}: {out}\n(the files before it are applied and recorded)')
        print(f'{database}: applied {name}' + (' (changed since it was applied)' if before else ''))
    print(f'{database}: {len(todo)} of {len(files(flavor))} {flavor} fixes applied, the rest were recorded already')


def baseline(client, database, flavor):
    applied(client, database)
    entries = files(flavor)
    ok, out = run(client, database, ''.join(record_sql(name, sha(path)) for name, path in entries))
    if not ok:
        sys.exit(f'FAIL: {out}')
    print(f'{database}: {len(entries)} {flavor} fixes recorded as applied (none run)')


def status(client, database, flavor):
    todo = pending(client, database, flavor)
    for name, _, before in todo:
        print(f'{name}: ' + ('changed since it was applied' if before else 'not applied'))
    if todo:
        sys.exit(1)
    print(f'{database}: every {flavor} fix applied')


def rerun_check(client, source, flavor, in_place):
    database = source
    if not in_place:
        database = SCRATCH
        tables = [r[0] for r in query(client, source, "SELECT table_name FROM information_schema.tables "
                                                      "WHERE table_schema = DATABASE() AND table_type = 'BASE TABLE'")]
        copy = [f'DROP DATABASE IF EXISTS `{SCRATCH}`;', f'CREATE DATABASE `{SCRATCH}`;']
        for t in tables:
            copy.append(f'CREATE TABLE `{SCRATCH}`.`{t}` LIKE `{source}`.`{t}`;')
            copy.append(f'INSERT INTO `{SCRATCH}`.`{t}` SELECT * FROM `{source}`.`{t}`;')
        ok, out = run(client, source, '\n'.join(copy))
        if not ok:
            sys.exit(f'FAIL: copying {source}: {out}')
    for name, path in files(flavor):
        statements = text(flavor, path)
        for attempt in ('first', 'second'):
            ok, out = run(client, database, statements)
            if not ok:
                sys.exit(f'FAIL: {name} cannot be run again ({attempt} run on {database}): {out}')
    if not in_place:
        run(client, source, f'DROP DATABASE IF EXISTS `{SCRATCH}`')
    print(f'every {flavor} fix runs twice on {database}')


def main():
    if '--' not in sys.argv:
        sys.exit(__doc__)
    split = sys.argv.index('--')
    args, client = sys.argv[1:split], sys.argv[split + 1:]
    in_place = '--in-place' in args
    args = [a for a in args if a != '--in-place']
    if len(args) != 3 or not client or args[0] not in ('apply', 'baseline', 'status', 'rerun-check'):
        sys.exit(__doc__)
    command, database, flavor = args
    if command == 'apply':
        apply(client, database, flavor)
    elif command == 'baseline':
        baseline(client, database, flavor)
    elif command == 'status':
        status(client, database, flavor)
    else:
        rerun_check(client, database, flavor, in_place)


if __name__ == '__main__':
    main()
