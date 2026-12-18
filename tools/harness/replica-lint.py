#!/usr/bin/env python3
"""The replica ratchet (docs/CLUSTER.md, "Receiving"): gameplay does not handle another node's object by its class.

Counts, in each module, two things: the casts to `Replica`, and every other mention of the class or reach through a
`UnitRef`'s `.replica`. `Map.observedUnit`, `Map.anyUnit` and `Map.observedUnitsNear` give a unit of another node as
a `UnitRef`, and `UnitRef.node` or `Map.nodeOf` the node to send to. The replicas' own modules (world/cluster), tests
and imports are not counted. tools/harness/replica-uses.txt records each module's counts: more fails, fewer lowers
the record, and `--write --allow-raise` alone raises one (tools/harness/ratchet.py).

    tools/harness/replica-lint.py [--write [--allow-raise]]
"""
import glob, os, re, sys

import deps
import ratchet

HERE = os.path.dirname(os.path.abspath(__file__))
RECORD = os.path.join(HERE, 'replica-uses.txt')
CAST = re.compile(r'\bcast\s*\(\s*(?:const\s*\(?\s*)?(?:imported!"[^"]*"\s*\.\s*|imported!\s*\.\s*)?Replica\s*\)')
MENTION = re.compile(r'\bReplica\b|\.\s*replica\b')
IMPORT = re.compile(r'^\s*(?:(?:public|private|static)\s+)*import\b[^;]*;', re.M)


def counts():
    found = {}
    for path in sorted(glob.glob(os.path.join(deps.SOURCE, '**', '*.d'), recursive=True)):
        name = os.path.relpath(path, deps.SOURCE)
        if name.startswith(('world/cluster/', 'world/tests/')):
            continue
        text = IMPORT.sub('', deps.strip(deps.read_source(path)))
        casts = len(CAST.findall(text))
        mentions = len(MENTION.findall(CAST.sub('', text)))
        if casts or mentions:
            found[name] = (casts, mentions)
    return found


def main():
    now = counts()
    recorded = ratchet.read_counts(RECORD, 2)
    write = ratchet.count_writer('# Per module: casts to Replica, other uses of the class (tools/harness/replica-lint.py): only ever lowered.')
    bad = ratchet.settle(RECORD, recorded, now, (0, 0), write)
    if bad:
        folded, was = ratchet.fold(now), ratchet.fold(recorded)
        for name in sorted(folded):
            n, w = folded[name], was.get(name, (0, 0))
            if n[0] > w[0] or n[1] > w[1]:
                print('%s: %d casts to Replica and %d other uses, recorded %d and %d: take the unit as a UnitRef '
                      '(Map.observedUnit), its node from UnitRef.node or Map.nodeOf' % (name, *n, *w))
    print('%d casts to Replica, %d other uses (recorded %d, %d)' % (
        *(sum(v[i] for v in now.values()) for i in (0, 1)), *(sum(v[i] for v in recorded.values()) for i in (0, 1))))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
