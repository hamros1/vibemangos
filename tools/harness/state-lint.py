#!/usr/bin/env python3
"""The player-state ratchet (docs/ROADMAP.md, the refactor's step 6).

Counts, in each world, content and script module outside its unittest blocks, the reaches into a player's database
row: `player.data.x`, `state.data.x` and `character.data.x`. The row is what loading and saving fill; the facts read often have
accessors on `Player` (`level`, `race`, `classId`, `gender`, `name`, `mapId`, `zone`, `lowGuid`), and the rest are
to be owned by a part. tools/harness/state-uses.txt records each module's count; one that reaches more fails, one
that reaches fewer is reported, to lower its line. `--write` records them as they are.

    tools/harness/state-lint.py [--write]
"""
import glob, os, re, sys

import deps

HERE = os.path.dirname(os.path.abspath(__file__))
RECORD = os.path.join(HERE, 'state-uses.txt')
USE = re.compile(r'\b(?:player|character|state)\s*\.\s*data\s*\.\s*(?!length\b)\w')


def counts():
    found = {}
    for part in ('world', 'content', 'scripting'):
        for path in sorted(glob.glob(os.path.join(deps.SOURCE, part, '**', '*.d'), recursive=True)):
            name = os.path.relpath(path, deps.SOURCE)
            if '/tests/' in path:
                continue
            n = len(USE.findall(deps.read_source(path)))
            if n:
                found[name] = n
    return found


def main():
    now = counts()
    if '--write' in sys.argv:
        with open(RECORD, 'w') as f:
            f.write('# Reaches into a player\'s database row (`player.data.x`) each module may have '
                    '(tools/harness/state-lint.py): only ever lowered.\n')
            for name, n in sorted(now.items()):
                f.write('%s %d\n' % (name, n))
        print('%d modules, %d reaches recorded' % (len(now), sum(now.values())))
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
        print('%s: %d reaches into player.data, recorded %d: use Player\'s accessors, or the part that owns it' % (name, n, was))
    for name, n, was in sorted(better):
        print('%s: %d reaches into player.data, recorded %d: lower its line (--write)' % (name, n, was))
    print('%d modules reach into player.data %d times (recorded %d)' % (len(now), sum(now.values()), sum(recorded.values())))
    return 1 if worse or better else 0


if __name__ == '__main__':
    sys.exit(main())
