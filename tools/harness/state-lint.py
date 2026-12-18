#!/usr/bin/env python3
"""The player-state ratchet (docs/ROADMAP.md, the refactor's step 6).

Counts, in each world, content and script module outside its unittest blocks, the reaches into a player's database
row: `player.data.x`, `state.data.x` and `character.data.x`. The row is what loading and saving fill; the facts read often have
accessors on `Player` (`level`, `race`, `classId`, `gender`, `name`, `mapId`, `zone`, `lowGuid`), and the rest are
to be owned by a part. tools/harness/state-uses.txt records each module's count; one that reaches more fails, one
that reaches fewer is lowered: the run lowers its record itself, and `--write --allow-raise` alone raises one
(tools/harness/ratchet.py).

    tools/harness/state-lint.py [--write [--allow-raise]]
"""
import glob, os, re, sys

import deps
import ratchet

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
    now = {k: (n,) for k, n in counts().items()}
    recorded = ratchet.read_counts(RECORD)
    write = ratchet.count_writer('# Reaches into a player\'s database row (`player.data.x`) each module may have (tools/harness/state-lint.py): only ever lowered.')
    bad = ratchet.settle(RECORD, recorded, now, (0,), write)
    for name in sorted(now):
        n, was = now[name][0], recorded.get(name, (0,))[0]
        if n > was:
            print('%s: %d reaches into player.data, recorded %d: use Player\'s accessors, or the part that owns it' % (name, n, was))
    print('%d reaches into player.data (recorded %d)' % (sum(n for n, in now.values()), sum(n for n, in recorded.values())))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
