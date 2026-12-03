#!/usr/bin/env python3
"""Translates SQL written for CMaNGOS's world tables into our schema's names (docs/WORLD-DB-PROPOSAL.md, step C), by
tools/world/schema.py's mapping: each upstream table to ours, each of its columns to ours. A loot or script table
becomes the merged table with its kind in the WHERE clause.

    tools/world/translate.py compare OLD_DB NEW_DB OLD_LIST NEW_LIST -- MARIADB [CONNECTION OPTIONS ...]

pairs the statements of two `-version=DumpSql` listings, of the server before and after, and runs each pair on its
database: the rows must be the same (as sorted multisets, numbers as the server reads them). Nothing is skipped
silently: what has parameters is paired by its text only, and what has no pair is printed and fails.
"""
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import schema  # noqa: E402
from importer_maps import LOOT, SCRIPTS  # noqa: E402


def _mapping():
    tables = {}  # upstream table -> (ours, {upstream column: ours}, merged kind column or None, kind)
    for t in schema.TABLES:
        columns = {}
        for c in t['columns']:
            for s in c['src']:
                # a converted column is read back through its inverse, so the old SQL gets the old value
                columns.setdefault(s, c.get('inverse') or c['name'])
        if t['name'] == 'loot':
            for up, kind in LOOT.items():
                tables[up] = ('loot', columns, 'source', kind)
        elif t['name'] == 'db_script':
            for up, kind in SCRIPTS.items():
                tables[up] = ('db_script', columns, 'kind', kind)
        else:
            tables[t['upstream']] = (t['name'], columns, None, None)
    return tables


TABLES = _mapping()
WORD = re.compile(r'`?\b([A-Za-z_][A-Za-z0-9_]*)\b`?')
TABLE_AT = re.compile(r'\b(FROM|JOIN|INTO|UPDATE)\s+`?([a-z_0-9]+)`?(?:\s+(?:AS\s+)?(?!(?:JOIN|ON|WHERE|ORDER|GROUP|'
                      r'LIMIT|SET|VALUES|LEFT|INNER|USING|HAVING|UNION|STRAIGHT_JOIN)\b)([a-z]\w*))?', re.I)
KEYWORDS = {'where', 'join', 'on', 'order', 'group', 'limit', 'set', 'values', 'left', 'inner', 'using', 'having',
            'union', 'select', 'from', 'and', 'or', 'as'}


def tables_in(sql):
    """The upstream tables a statement names, with their aliases."""
    found = []
    for m in TABLE_AT.finditer(sql):
        name = m.group(2)
        alias = m.group(3) if m.group(3) and m.group(3).lower() not in KEYWORDS else None
        if name in TABLES:
            found.append((name, alias))
    return found


def translate(sql, context=None):
    """`sql` in our names. `context` names the upstream tables of a fragment that has no FROM of its own."""
    named = tables_in(sql) or [(t, None) for t in (context or [])]
    if not named:
        return sql
    columns = {}
    by_qualifier = {}  # a table's name or alias -> its columns, for `qualifier.column`
    for name, alias in named:
        ours, cols, _, _ = TABLES[name]
        for up, our in cols.items():
            columns.setdefault(up, our)
        by_qualifier[alias or name] = cols

    def word(m):
        token = m.group(1)
        start = m.start()
        # qualifier.column: the qualifier's own table's column
        prefix = re.search(r'([A-Za-z_]\w*)`?\.`?$', sql[:start])
        if prefix and prefix.group(1) in by_qualifier:
            return by_qualifier[prefix.group(1)].get(token, m.group(0))
        if token in TABLES:
            return TABLES[token][0]
        if token in columns:
            return columns[token]
        return m.group(0)

    out = WORD.sub(word, sql)
    # A merged table: its kind as a condition.
    for name, _ in named:
        ours, _, kind_column, kind = TABLES[name]
        if kind_column is None:
            continue
        condition = f"{kind_column} = '{kind}'"
        if re.search(r'\bWHERE\b', out, re.I):
            out = re.sub(r'\bWHERE\b', f'WHERE {condition} AND', out, count=1, flags=re.I)
        elif re.search(r'\b(GROUP BY|ORDER BY|LIMIT)\b', out, re.I):
            out = re.sub(r'\b(GROUP BY|ORDER BY|LIMIT)\b', rf'WHERE {condition} \1', out, count=1, flags=re.I)
        else:
            out = out.rstrip() + f' WHERE {condition}'
    return out


def _field(value):
    """A value as the server reads it: a number as a 32-bit float (decimal and float columns hold the same game
    value in different texts), anything else as it is."""
    import struct
    try:
        number = float(value)
    except ValueError:
        return value
    import math
    if not math.isfinite(number):  # (a text such as "inf", or NaN)
        return value
    if number == int(number) and abs(number) < 2 ** 53:
        return str(int(number))
    # 6 significant digits: how MariaDB sends a FLOAT column, so a FLOAT upstream and our DOUBLE (positions) agree
    try:
        return repr(struct.unpack('<f', struct.pack('<f', float(f'{number:.6g}')))[0])
    except OverflowError:  # beyond a 32-bit float (a 64-bit mask read as a number)
        return f'{number:.6g}'


def rows(client, database, sql):
    result = subprocess.run(client + ['--batch', '--skip-column-names', database], input=sql, capture_output=True,
                            text=True)
    if result.returncode:
        return None, result.stderr.strip()
    return sorted('\t'.join(_field(v) for v in line.split('\t')) for line in result.stdout.splitlines()), None


def statements_in(path):
    """The statements of a `-version=DumpSql` listing (mysql/connection.d)."""
    return sorted({line[5:].strip() for line in open(path) if line.startswith('SQL| ')})


def same(sql):
    """`sql` with its spacing and a script's two spellings of one order evened out, to pair old with new by."""
    sql = re.sub(r'\s+', ' ', sql).strip()
    sql = re.sub(r'\s*([,()=])\s*', r'\1', sql).replace('`', '')
    return sql.replace('ORDER BY id,delay,priority', 'ORDER BY id,step')


def compare(old_db, new_db, old_list, new_list, client):
    """Pairs each old world statement with the new one that is its translation, and runs both where neither has a
    parameter. Every statement is accounted for: compared, paired only (it has parameters), or not paired."""
    ours = {t['name'] for t in schema.TABLES}
    new = {same(s): s for s in statements_in(new_list) if set(re.findall(r'\b(?:FROM|JOIN|INTO|UPDATE)\s+`?(\w+)', s)) & ours}
    unpaired_new = dict(new)
    compared = with_parameters = 0
    differ, unpaired, absent = [], [], []
    for sql in statements_in(old_list):
        if not tables_in(sql):
            continue
        mine = new.get(same(translate(sql)))
        if mine is None:
            unpaired.append(sql)
            continue
        unpaired_new.pop(same(mine), None)
        if '?' in sql or not sql.upper().startswith('SELECT'):
            with_parameters += 1
            continue
        want, why = rows(client, old_db, sql.replace(' FOR UPDATE', ''))
        have, why_new = rows(client, new_db, mine.replace(' FOR UPDATE', ''))
        if why and "doesn't exist" in why and not why_new:
            absent.append(sql)  # a table the old database has not: nothing to compare with
            continue
        compared += 1
        if why or why_new or want != have:
            differ.append((sql, mine, why or why_new or f'{len(want)} rows before, {len(have)} now'))
    for sql, mine, why in differ:
        print(f'DIFFERS ({why}):\n  {sql[:300]}\n  {mine[:300]}')
    for sql in unpaired:
        print(f'OLD, NO PAIR: {sql[:420]}')
    for sql in unpaired_new.values():
        print(f'NEW, NO PAIR: {sql[:420]}')
    for sql in absent:
        print(f'NOT IN THE OLD DATABASE: {sql[:120]}')
    print(f'{compared} compared, {len(differ)} differ; {with_parameters} paired by text (they take parameters); '
          f'{len(unpaired)} old and {len(unpaired_new)} new without a pair')
    return not differ and not unpaired and not unpaired_new


def main():
    if len(sys.argv) > 1 and sys.argv[1] == 'compare' and '--' in sys.argv:
        split = sys.argv.index('--')
        sys.exit(0 if compare(*sys.argv[2:split], sys.argv[split + 1:]) else 1)
    for line in sys.stdin:
        print(translate(line.rstrip('\n')))


if __name__ == '__main__':
    main()
