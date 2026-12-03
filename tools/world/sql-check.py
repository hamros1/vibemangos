#!/usr/bin/env python3
"""Asks our world database whether it understands every world statement the server can make, without running any.

    tools/world/sql-check.py STATEMENTS DATABASE -- MARIADB [CONNECTION OPTIONS ...]

STATEMENTS is the compiler's output with `-version=DumpSql` (mysql/connection.d prints each statement as `SQL| ...`).
A statement on one of our tables is PREPAREd on DATABASE, parameters and all; one that still names an upstream table
we renamed is a failure too. Says how many it checked and how many it left alone (the other databases').
"""
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import schema  # noqa: E402
from translate import TABLES  # noqa: E402

split = sys.argv.index('--')
statements, database = sys.argv[1:split]
client = sys.argv[split + 1:] + ['--batch', '--skip-column-names', '--force', database]
ours = {t['name'] for t in schema.TABLES} | {'dmangos_gm_waypoint', 'dmangos_gm_spawn_link', 'quest_spawn_phase'}
renamed = {up for up, t in TABLES.items() if up != t[0] and up not in ours}
AT = re.compile(r'\b(?:FROM|JOIN|INTO|UPDATE)\s+`?([A-Za-z_0-9]+)', re.I)
world, old, other = [], [], 0
for line in sorted(set(l[5:].strip() for l in open(statements) if l.startswith('SQL| '))):
    named = set(AT.findall(line))
    if named & renamed:
        old.append(line)
    elif named & ours:
        world.append(line)
    else:
        other += 1
sql = ''
for i, s in enumerate(world):
    text = s.replace('\\', '\\\\').replace("'", "''")
    sql += f"PREPARE s{i} FROM '{text}';\nSELECT 'ok', {i};\nDEALLOCATE PREPARE s{i};\n"
problems = []
run = subprocess.run(client, input=sql, capture_output=True, text=True)
for m in re.finditer(r'ERROR \d+ \(\w+\) at line (\d+): (.*)', run.stderr):
    at = int(m.group(1)) - 1
    if at % 3 == 0 and at // 3 < len(world):
        problems.append((world[at // 3], m.group(2)))
for s in old:
    print(f'OLD NAME: {s[:260]}')
for s, why in problems:
    print(f'REFUSED: {why}\n    {s[:400]}')
answered = run.stdout.count('ok\t')
if answered != len(world):
    print(f'only {answered} of {len(world)} statements were answered: {run.stderr[-300:]}')
print(f'{len(world)} world statements: {len(problems)} refused; {len(old)} still with an old name; {other} for other databases')
sys.exit(1 if problems or old or answered != len(world) else 0)
