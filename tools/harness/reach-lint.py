"""The Character reach-back ratchet (design audit C1, docs/DESIGN-AUDIT.md).

A part of a character (a class holding a `Character`, under any name and any spelling of the type) should take what
it needs at construction, not reach back into the whole Character. This records, for each world module outside its
unittest blocks, the set of Character's members it reaches through what it holds (tools/harness/deps.py), and apart
from them those it reaches in its constructors (wiring). A member reached that is not recorded fails, though as many
others were given up; a recorded one no longer reached is dropped:
the run lowers its record itself, and `--write --allow-raise` alone raises one (tools/harness/ratchet.py).

The player's other parts a part calls are fields of it marked `@peer` (dmangos.world.character.roles): its
dependencies, named in one place. They are not reaches, but a set to keep small all the same: peer-uses.txt records
each module's, by the same rules.

    tools/harness/reach-lint.py [--write [--allow-raise]]
"""
import glob, os, re, sys

import deps
import ratchet

HERE = os.path.dirname(os.path.abspath(__file__))
RECORD = os.path.join(HERE, 'reach-uses.txt')
PEER_RECORD = os.path.join(HERE, 'peer-uses.txt')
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


def peers():
    """{module: (its `@peer` fields' names, none)}; a part's marked block or a single field."""
    found = {}
    for path in sorted(glob.glob(os.path.join(deps.SOURCE, 'world', '**', '*.d'), recursive=True)):
        text = deps.read_source(path)
        named = set()
        for m in re.finditer(r'^    @peer private\s+(\{([^}]*)\}|[^;{]*;)', text, re.M):
            named |= set(re.findall(r'(\w+)\s*;', m.group(1)))
        if named:
            found[os.path.relpath(path, deps.SOURCE)] = (named, set())
    return found


def main():
    now = ratchet.fold(reaches())
    recorded = ratchet.fold(deps.read_record(RECORD))
    write = lambda path, record: deps.write_record(path, 'The Character members each part reaches', record)
    bad = ratchet.settle(RECORD, recorded, now, (set(), set()), write)
    worse, _ = deps.compare(now, recorded, 'Character', 'hand it what it needs instead')
    for line in worse:
        print(line)
    print('%d parts reach %d members of Character, %d at construction (recorded %d, %d)'
          % (len(now), sum(len(u) for u, _ in now.values()), sum(len(w) for _, w in now.values()),
             sum(len(u) for u, _ in recorded.values()), sum(len(w) for _, w in recorded.values())))
    handed, known = ratchet.fold(peers()), ratchet.fold(deps.read_record(PEER_RECORD))
    write = lambda path, record: deps.write_record(path, 'The other parts of the player each part calls (`@peer`)', record)
    new = ratchet.settle(PEER_RECORD, known, handed, (set(), set()), write)
    if new:
        print('a part calls a peer not recorded for it: call less, or put the work where the peer is')
    print('%d parts call %d peers (recorded %d)' % (len(handed), sum(len(u) for u, _ in handed.values()),
                                                  sum(len(u) for u, _ in known.values())))
    return 1 if bad or new else 0


if __name__ == '__main__':
    sys.exit(main())
