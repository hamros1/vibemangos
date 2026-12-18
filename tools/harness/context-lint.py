#!/usr/bin/env python3
"""The WorldContext ratchet (docs/ARCHITECTURE.md, "Dependencies").

Records, for each world and script module outside its unittest blocks, the set of the world context's members
(its services) it reaches: through a member of type WorldContext under any name (`context`, `world`, `host`), a local
copying one, or a `context` reached through another (`me.context.groups`) (tools/harness/deps.py). Those reached in
a constructor are wiring, kept apart. A member reached that is not recorded fails, though as many others were given
up; a recorded one no longer reached is dropped:
the run lowers its record itself, and `--write --allow-raise` alone raises one (tools/harness/ratchet.py).

    tools/harness/context-lint.py [--write [--allow-raise]]
"""
import glob, os, sys

import deps
import ratchet

HERE = os.path.dirname(os.path.abspath(__file__))
RECORD = os.path.join(HERE, 'context-uses.txt')
SPELLING = deps.type_spelling('WorldContext', 'dmangos.world.core.context')


def counts():
    members = deps.class_members('WorldContext')
    found = {}
    paths = []
    for part in ('world', 'content', 'scripting'):
        paths += glob.glob(os.path.join(deps.SOURCE, part, '**', '*.d'), recursive=True)
    for path in sorted(paths):
        name = os.path.relpath(path, deps.SOURCE)
        base = os.path.basename(path)
        if base.startswith('real') or 'test' in base or ratchet.host(name) == 'world/core/context.d': # (and its mixins)
            continue
        text = deps.read_source(path)
        wiring, used = deps.uses(text, deps.holders(text, SPELLING), members, chained=('context',))
        if wiring or used:
            found[name] = (used, wiring)
    return found


def main():
    now = counts()
    recorded = deps.read_record(RECORD)
    write = lambda path, record: deps.write_record(path, 'The world context members each module reaches', record)
    bad = ratchet.settle(RECORD, recorded, now, (set(), set()), write)
    worse, _ = deps.compare(now, recorded, 'the world context\'s', 'take what it needs in its constructor instead')
    for line in worse:
        print(line)
    print('%d modules use the world context: %d members, %d at construction (recorded %d, %d)'
          % (len(now), sum(len(u) for u, _ in now.values()), sum(len(w) for _, w in now.values()),
             sum(len(u) for u, _ in recorded.values()), sum(len(w) for _, w in recorded.values())))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
