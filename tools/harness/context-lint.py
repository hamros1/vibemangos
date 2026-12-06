#!/usr/bin/env python3
"""The WorldContext ratchet (docs/ARCHITECTURE.md, "Dependencies").

Records, for each world and script module outside its unittest blocks, the set of the world context's members
(its services) it reaches: through a member of type WorldContext under any name (`context`, `world`, `host`), a local
copying one, or a `context` reached through another (`me.context.groups`) (tools/harness/deps.py). Those reached in
a constructor are wiring, kept apart. A member reached that is not recorded fails, though as many others were given
up; a recorded one no longer reached is reported, to lower the line. `--write` records them.

    tools/harness/context-lint.py [--write]
"""
import glob, os, sys

import deps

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
        if base.startswith('real') or 'test' in base or base == 'context.d':
            continue
        text = deps.read_source(path)
        wiring, used = deps.uses(text, deps.holders(text, SPELLING), members, chained=('context',))
        if wiring or used:
            found[name] = (used, wiring)
    return found


def main():
    now = counts()
    if '--write' in sys.argv:
        deps.write_record(RECORD, 'The world context members each module reaches', now)
        print('%d modules, %d members recorded' % (len(now), sum(len(u) for u, _ in now.values())))
        return 0
    recorded = deps.read_record(RECORD)
    worse, better = deps.compare(now, recorded, 'the world context\'s', 'take what it needs in its constructor instead')
    for line in worse + better:
        print(line)
    print('%d modules use the world context: %d members, %d at construction (recorded %d, %d)'
          % (len(now), sum(len(u) for u, _ in now.values()), sum(len(w) for _, w in now.values()),
             sum(len(u) for u, _ in recorded.values()), sum(len(w) for _, w in recorded.values())))
    return 1 if worse or better else 0


if __name__ == '__main__':
    sys.exit(main())
