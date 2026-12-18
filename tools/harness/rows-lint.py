#!/usr/bin/env python3
"""The positional-column ratchet (the 2026-12-18 architecture audit: database reads by name).

Counts, in each module, the reads of a database row's column by its number (`row.get!uint(3)`): a SELECT whose
columns are reordered, or one added before it, makes such a read take the wrong column, silently. A struct read by
`MySqlConnection.select` (its fields name the columns, `@Column` where the name differs) or `queryAs` (the columns in
the struct's order, next to it) says which column each value is. Reads of a variable named `values` (the update
fields') are not rows'. tools/harness/rows-uses.txt records each module's count: more fails, fewer is reported, and
the run lowers its record itself, and `--write --allow-raise` alone raises one (tools/harness/ratchet.py).

    tools/harness/rows-lint.py [--write [--allow-raise]]
"""
import glob, os, re, sys

import deps
import ratchet

HERE = os.path.dirname(os.path.abspath(__file__))
RECORD = os.path.join(HERE, 'rows-uses.txt')
# `row.get!uint(3)`, `rows[0].get!(ubyte)(0)`, `r.get!string(1)`: a column by its number.
READ = re.compile(r'([\w\]\)]+)\s*\.\s*get\s*!\s*(?:\(\s*[^()]*\)|[\w.]+(?:\[\s*\w*\s*\])*)\s*\(\s*\d+\s*\)')


def counts():
    found = {}
    for path in sorted(glob.glob(os.path.join(deps.SOURCE, '**', '*.d'), recursive=True)):
        text = deps.strip(deps.read_source(path))
        n = sum(1 for m in READ.finditer(text) if not m.group(1).endswith('values'))
        if n:
            found[os.path.relpath(path, deps.SOURCE)] = n
    return found


def main():
    now = {k: (n,) for k, n in counts().items()}
    recorded = ratchet.read_counts(RECORD)
    write = ratchet.count_writer('# Per module: database row columns read by their number (tools/harness/rows-lint.py): only ever lowered.')
    bad = ratchet.settle(RECORD, recorded, now, (0,), write)
    for name in sorted(now):
        n, was = now[name][0], recorded.get(name, (0,))[0]
        if n > was:
            print('%s: %d columns read by number, recorded %d: read a struct (`select!`, `@Column`) instead' % (name, n, was))
    print('%d columns read by number (recorded %d)' % (sum(n for n, in now.values()), sum(n for n, in recorded.values())))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
