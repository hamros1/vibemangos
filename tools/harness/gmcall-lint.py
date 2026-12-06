#!/usr/bin/env python3
"""The GM command ratchet (docs/ROADMAP.md, the refactor's step 6: `GmCall`).

Counts, in each module of world/gm/, the commands still in the old form: `bool handle...Command(Character gm, ...)`,
which hands the command the whole `Character` of the player who typed it. The new form takes `ref GmCall gm`
(`dmangos.world.gm.call`). tools/harness/gmcall-uses.txt records each module's count; one with more fails (a new
command must take a `GmCall`), one with fewer is reported, to lower its line. `--write` records them as they are.

    tools/harness/gmcall-lint.py [--write]
"""
import glob, os, re, sys

import deps

HERE = os.path.dirname(os.path.abspath(__file__))
RECORD = os.path.join(HERE, 'gmcall-uses.txt')
OLD = re.compile(r'^\s*(?:package(?:\([\w.]+\))?\s+)?bool\s+handle\w*Command\s*\(\s*Character\s+\w+', re.M)


def counts():
    found = {}
    for path in sorted(glob.glob(os.path.join(deps.SOURCE, 'world', 'gm', '*.d'))):
        n = len(OLD.findall(deps.read_source(path)))
        if n:
            found[os.path.relpath(path, deps.SOURCE)] = n
    return found


def main():
    now = counts()
    if '--write' in sys.argv:
        with open(RECORD, 'w') as f:
            f.write('# GM commands still taking `Character gm` in each module (tools/harness/gmcall-lint.py): '
                    'only ever lowered.\n')
            for name, n in sorted(now.items()):
                f.write('%s %d\n' % (name, n))
        print('%d modules, %d old-form commands recorded' % (len(now), sum(now.values())))
        return 0
    recorded = {}
    with open(RECORD) as f:
        for line in f:
            if line.strip() and not line.startswith('#'):
                name, n = line.split()
                recorded[name] = int(n)
    worse = [(n, now[n], recorded.get(n, 0)) for n in now if now[n] > recorded.get(n, 0)]
    better = [(n, now.get(n, 0), c) for n, c in recorded.items() if now.get(n, 0) < c]
    for name, n, was in sorted(worse):
        print('%s: %d commands take `Character gm`, recorded %d: a command takes `ref GmCall gm` '
              '(dmangos.world.gm.call)' % (name, n, was))
    for name, n, was in sorted(better):
        print('%s: %d commands take `Character gm`, recorded %d: lower its line (--write)' % (name, n, was))
    print('%d modules have %d commands in the old form (recorded %d)'
          % (len(now), sum(now.values()), sum(recorded.values())))
    return 1 if worse or better else 0


if __name__ == '__main__':
    sys.exit(main())
