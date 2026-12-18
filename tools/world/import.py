#!/usr/bin/env python3
"""Builds one of our world databases from a CMaNGOS-family one (Classic-DB, TBC-DB) on the same MariaDB server
(docs/WORLD-DB-PROPOSAL.md, step B).

    tools/world/import.py SOURCE TARGET [--replace] [--dump FILE.sql[.gz]] [--fixes NAME] [--forget-edits] -- MARIADB [CONNECTION OPTIONS ...]

With `--dump`, SOURCE is first made from an upstream dump (an existing SOURCE is replaced): the way an upstream release
comes in. Without it, SOURCE is an existing database (a realm's current one).
With `--fixes`, sql/world/fixes/NAME/*.sql are applied to TARGET afterwards, in order, and recorded in its
`dmangos_fix_applied` (tools/world/fixes.py).

TARGET is created by the migrations (`tools/database.sh migrate-world`) and filled from SOURCE, table by table, as
tools/world/schema.py says: each column from the first of its upstream columns SOURCE has (converted where the schema
gives a conversion), or its default where SOURCE has none of them (1.12 has no heroic modes). SOURCE is only read.
An existing TARGET is refused unless `--replace`, which drops it first. What game masters edited in it is put back on
the fresh one (tools/world/edits.py), unless `--forget-edits`. Each table's rows are counted against its
upstream's: a row lost or added fails the import.
"""
import glob
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import edits  # noqa: E402
import fixes as world_fixes  # noqa: E402
import schema  # noqa: E402

REPO = os.path.join(HERE, '..', '..')

from importer_maps import LOOT, SCRIPTS  # noqa: E402


class Db:
    def __init__(self, client):
        self.client = client

    def run(self, sql, database=None):
        args = self.client + ['--batch', '--skip-column-names', '--skip-force']
        sql = 'SET @dmangos_importing = 1;\n' + sql  # (what the importer writes is no game master's edit)
        if database:
            args.append(database)
        result = subprocess.run(args, input=sql, capture_output=True, text=True)
        if result.returncode:
            sys.exit(f'FAIL: {result.stderr.strip()}\n  in: {sql[:300]}')
        return [line.split('\t') for line in result.stdout.splitlines()]

    def value(self, sql, database=None):
        return self.run(sql, database)[0][0]


def quote(name):
    return '`' + name.replace('`', '``') + '`'


def select_list(table, source_columns, kind=None, step=None, flavor=None):
    """The target columns filled, and the SELECT expressions for them (none for a column left to its default). A
    column whose upstream unit differs by database (`expr_by`, by FLAVOR: the fixes' name, `classic` or `tbc`) needs
    the flavor."""
    names, exprs = [], []
    for c in table['columns']:
        if c['name'] in ('source', 'kind') and kind is not None:
            names.append(c['name'])
            exprs.append(f"'{kind}'")
            continue
        if step is not None and c['name'] in ('step', schema.NUMBERED.get(table['name'], [None])[0]):
            names.append(c['name'])
            exprs.append(step)
            continue
        have = [s for s in c['src'] if s in source_columns]
        if not have:
            if not c['null'] and c['default'] is None:
                sys.exit(f"FAIL: {table['name']}.{c['name']} has no upstream column here, and no default")
            continue  # its default: a column this version does not have
        names.append(c['name'])
        if 'expr_by' in c and flavor is None:
            sys.exit(f"FAIL: {table['name']}.{c['name']}'s unit differs by upstream: say which with --fixes")
        exprs.append(c.get('expr_by', {}).get(flavor) or c.get('expr') or quote(have[0]))
    return names, exprs


def load_dump(db, client, dump, source):
    """SOURCE, replaced by the upstream dump `dump` (plain or gzip)."""
    import gzip
    import re
    import shutil
    opener = gzip.open if dump.endswith('.gz') else open
    # A dump that switches databases would load somewhere else than SOURCE: refused before anything loads.
    switching = re.compile(rb'^\s*(USE|CREATE\s+DATABASE|CREATE\s+SCHEMA|DROP\s+DATABASE|DROP\s+SCHEMA)\b', re.I)
    with opener(dump, 'rb') as f:
        for line in f:
            if switching.match(line):
                sys.exit(f'FAIL: {dump} names a database ({line[:60]!r}): load it by hand into {source}')
    db.run(f'DROP DATABASE IF EXISTS {quote(source)}')
    db.run(f'CREATE DATABASE {quote(source)}')
    loader = subprocess.Popen(client + ['--batch', '--skip-force', source], stdin=subprocess.PIPE)
    with opener(dump, 'rb') as f:
        shutil.copyfileobj(f, loader.stdin, 1 << 20)  # (decompressed: a gzip file's descriptor is the raw bytes)
    loader.stdin.close()
    if loader.wait():
        sys.exit(f'FAIL: {dump} did not load into {source}')
    print(f'{source}: loaded from {dump}')


def main():
    if '--' not in sys.argv:
        sys.exit(__doc__)
    split = sys.argv.index('--')
    args, client = sys.argv[1:split], sys.argv[split + 1:]
    replace = '--replace' in args
    forget = '--forget-edits' in args
    args = [a for a in args if a not in ('--replace', '--forget-edits')]
    dump = fixes = None
    if '--fixes' in args:
        at = args.index('--fixes')
        fixes = args[at + 1]
        del args[at:at + 2]
    if '--dump' in args:
        at = args.index('--dump')
        dump = args[at + 1]
        del args[at:at + 2]
    if len(args) != 2 or not client:
        sys.exit(__doc__)
    source, target = args
    db = Db(client)
    if dump:
        load_dump(db, client, dump, source)

    upstream = {}
    for table, column in db.run(f"SELECT table_name, column_name FROM information_schema.columns "
                                f"WHERE table_schema = '{source}'"):
        upstream.setdefault(table, set()).add(column)
    if not upstream:
        sys.exit(f'FAIL: no database {source}, or it has no tables')
    exists = db.run(f"SELECT COUNT(*) FROM information_schema.schemata WHERE schema_name = '{target}'")[0][0] != '0'
    if exists and not replace:
        sys.exit(f'FAIL: {target} exists (--replace drops it first)')
    kept = None if forget else edits.save(db, target)
    if forget:
        db.run(f'DROP DATABASE IF EXISTS {quote(target + "_edits")}')
    if exists:
        db.run(f'DROP DATABASE {quote(target)}')
    mariadb_dir = os.path.dirname(client[0])
    subprocess.run([os.path.join(REPO, 'tools', 'database.sh'), 'migrate-world', target] + client[1:], check=True,
                   env=dict(os.environ, PATH=mariadb_dir + os.pathsep + os.environ.get('PATH', '')) if mariadb_dir else None)

    failures = []
    for table in schema.TABLES:
        if table['name'] == 'loot':
            parts = [(up, kind, None) for up, kind in LOOT.items()]
        elif table['name'] == 'db_script':
            parts = [(up, kind, 'ROW_NUMBER() OVER (PARTITION BY `id` ORDER BY `delay`, `priority`, `position_`)')
                     for up, kind in SCRIPTS.items()]
        else:
            number = schema.NUMBERED.get(table['name'])
            parts = [(table['upstream'], None, number and
                      f'ROW_NUMBER() OVER (PARTITION BY `{number[1]}` ORDER BY '
                      f'{quote(number[2]) + ", " if number[2] else ""}`position_`) - 1')]
        for up, kind, step in parts:
            if up not in upstream:
                continue  # a table this version does not have (1.12's prospecting)
            names, exprs = select_list(table, upstream[up], kind, step, fixes)
            rows = f'{quote(source)}.{quote(up)}'
            if step:  # steps of one moment run in the order upstream's table holds them: kept as their number
                rows = f'(SELECT u.*, @position := @position + 1 AS `position_` FROM {rows} u, (SELECT @position := 0) z) s'
            db.run(f"INSERT INTO {quote(target)}.{quote(table['name'])} ({', '.join(map(quote, names))}) "
                   f"SELECT {', '.join(exprs)} FROM {rows}")
            want = db.value(f'SELECT COUNT(*) FROM {quote(source)}.{quote(up)}')
            where = f" WHERE {quote('source' if table['name'] == 'loot' else 'kind')} = '{kind}'" if kind else ''
            have = db.value(f"SELECT COUNT(*) FROM {quote(target)}.{quote(table['name'])}{where}")
            if want != have:
                failures.append(f"{table['name']} from {up}: {have} rows, upstream {want}")
    for name in schema.OWN:  # our own tables' rows, a game master's work among them
        if name in upstream:
            names = ', '.join(map(quote, sorted(upstream[name])))
            db.run(f'REPLACE INTO {quote(target)}.{quote(name)} ({names}) SELECT {names} FROM {quote(source)}.{quote(name)}')
    for f in failures:
        print('FAIL:', f)
    if failures:
        sys.exit(1)
    if fixes:
        for path in sorted(glob.glob(os.path.join(REPO, 'sql', 'world', 'fixes', fixes, '*.sql'))):
            db.run(world_fixes.recorded(fixes, path), target)  # (tools/world/fixes.py)
    if kept:
        edits.put_back(db, kept, target)
    rows = db.value(f"SELECT SUM(table_rows) FROM information_schema.tables WHERE table_schema = '{target}'")
    print(f'{target}: {len(schema.TABLES)} tables from {source} (about {rows} rows)')


if __name__ == '__main__':
    main()
