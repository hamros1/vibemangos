#!/usr/bin/env python3
"""The client version ratchet (docs/VERSIONS.md, "The rules seam").

Counts, in each module, its tests of the client version outside the seam: `static if` branches on `isTbc` or
`isWotlk` (the first count) and every other use of either (`isWotlk ? a : b`, `if (isTbc && ...)`: the second). What
differs by version belongs in a table of the seam instead: `dmangos.rules`'s `rules` (a limit, a formula) or
`byVersion!(classic, tbc, wotlk)` (a value), or, in a script, `tbcSpellIds`/`wrathSpellIds`. The seam itself
(dmangos.clientversion, dmangos.rules) is not counted, nor are imports. tools/harness/versions-uses.txt records each
module's counts: more fails, fewer is reported, and the run lowers its record itself, and `--write --allow-raise`
alone raises one (tools/harness/ratchet.py). The totals are also printed per package.

    tools/harness/versions-lint.py [--write [--allow-raise]]
"""
import collections, glob, os, re, sys

import deps
import ratchet

HERE = os.path.dirname(os.path.abspath(__file__))
RECORD = os.path.join(HERE, 'versions-uses.txt')
SEAM = {'clientversion.d', 'rules.d'}
TEST = re.compile(r'\b(isTbc|isWotlk)\b')
BRANCH = re.compile(r'\bstatic\s+if\s*\(')
IMPORT = re.compile(r'^\s*(?:(?:public|private|package|static)\s+)*import\b')


def counts():
    found = {}
    for path in sorted(glob.glob(os.path.join(deps.SOURCE, '**', '*.d'), recursive=True)):
        key = os.path.relpath(path, deps.SOURCE)
        if key in SEAM:
            continue
        branches = tests = 0
        for line in deps.strip(deps.read_source(path)).split('\n'):
            if IMPORT.match(line):
                continue
            uses = len(TEST.findall(line))
            if not uses:
                continue
            m = BRANCH.search(line)
            if m and TEST.search(line, m.end()):
                branches += 1
                uses -= 1
            tests += uses
        if branches or tests:
            found[key] = (branches, tests)
    return found


def main():
    now = counts()
    recorded = ratchet.read_counts(RECORD, width=2)
    write = ratchet.count_writer('# Per module: `static if` branches on isTbc/isWotlk, and their other uses, outside the '
                                 'rules seam (tools/harness/versions-lint.py): only ever lowered.')
    bad = ratchet.settle(RECORD, recorded, now, (0, 0), write)
    folded = ratchet.fold(recorded)
    for name, n in sorted(ratchet.fold(now).items()):
        was = folded.get(name, (0, 0))
        if n[0] > was[0] or n[1] > was[1]:
            print('%s: %d version branches and %d version tests, recorded %d and %d: put what differs in the rules seam '
                  '(dmangos.rules: `rules`, `byVersion!`)' % (name, n[0], n[1], was[0], was[1]))
    packages = collections.Counter()
    for name, (b, t) in now.items():
        packages[name.split('/')[0] if '/' in name else '.'] += b + t
    print('version tests by package: ' + ', '.join('%s %d' % kv for kv in packages.most_common()))
    print('%d version branches, %d other version tests (recorded %d, %d)' % (
        sum(b for b, _ in now.values()), sum(t for _, t in now.values()),
        sum(b for b, _ in recorded.values()), sum(t for _, t in recorded.values())))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
