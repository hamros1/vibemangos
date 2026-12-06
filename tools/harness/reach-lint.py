"""The Character reach-back ratchet (design audit C1, docs/DESIGN-AUDIT.md).

A part of a character (a class holding a `Character`, under any name and any spelling of the type) should take what
it needs at construction, not reach back into the whole Character. This records, for each world module outside its
unittest blocks, the set of Character's members it reaches through what it holds (tools/harness/deps.py), and apart
from them those it reaches in its constructors (wiring). A member reached that is not recorded fails, though as many
others were given up; a recorded one no longer reached is reported, to lower the line. `--write` records them.

    tools/harness/reach-lint.py [--write]
"""
import glob, os, sys

import deps

HERE = os.path.dirname(os.path.abspath(__file__))
RECORD = os.path.join(HERE, 'reach-uses.txt')
SPELLING = deps.type_spelling('Character', 'dmangos.world.character')


def reaches():
    members = deps.class_members('Character')
    found = {}
    for path in sorted(glob.glob(os.path.join(deps.SOURCE, 'world', '**', '*.d'), recursive=True)):
        name = os.path.relpath(path, deps.SOURCE)
        if '/tests/' in path or name == 'world/character/package.d':
            continue
        text = deps.read_source(path)
        held = deps.holders(text, SPELLING)
        if not held:
            continue
        wiring, used = deps.uses(text, held, members)
        if wiring or used:
            found[name] = (used, wiring)
    return found


def main():
    now = reaches()
    if '--write' in sys.argv:
        deps.write_record(RECORD, 'The Character members each part reaches', now)
        print('%d parts, %d members reached recorded' % (len(now), sum(len(u) for u, _ in now.values())))
        return 0
    recorded = deps.read_record(RECORD)
    worse, better = deps.compare(now, recorded, 'Character', 'hand it what it needs instead')
    for line in worse + better:
        print(line)
    print('%d parts reach %d members of Character, %d at construction (recorded %d, %d)'
          % (len(now), sum(len(u) for u, _ in now.values()), sum(len(w) for _, w in now.values()),
             sum(len(u) for u, _ in recorded.values()), sum(len(w) for _, w in recorded.values())))
    return 1 if worse or better else 0


if __name__ == '__main__':
    sys.exit(main())
