#!/usr/bin/env python3
"""The GM command ratchet (docs/ROADMAP.md, the refactor's step 6: `GmCall`).

Counts, in each module of world/gm/, the commands still in the old form (`bool handle...Command(Character gm, ...)`,
which hands a command the whole `Character` of the player who typed it; the new form takes `GmCall gm`,
`dmangos.world.gm.call`), and the reaches through `gm.self` into that `Character` (`gm.self.x`) the new form still
makes: what a command needs should come as a target (`@needs`), a service parameter or a `GmCall` member.
tools/harness/gmcall-uses.txt records each module's two counts; more fails, fewer is reported, to lower its line.
`--write` records them as they are.

    tools/harness/gmcall-lint.py [--write]
"""
import glob, os, re, sys

import deps

HERE = os.path.dirname(os.path.abspath(__file__))
RECORD = os.path.join(HERE, 'gmcall-uses.txt')
OLD = re.compile(r'^\s*(?:package(?:\([\w.]+\))?\s+)?bool\s+handle\w*Command\s*\(\s*Character\s+\w+', re.M)
SELF = re.compile(r'\bgm\s*\.\s*self\b')


def counts():
    found = {}
    for path in sorted(glob.glob(os.path.join(deps.SOURCE, 'world', 'gm', '*.d'))):
        text = deps.read_source(path)
        n = (len(OLD.findall(text)), len(SELF.findall(text)))
        if any(n):
            found[os.path.relpath(path, deps.SOURCE)] = n
    return found


def main():
    now = counts()
    if '--write' in sys.argv:
        with open(RECORD, 'w') as f:
            f.write('# Per module: GM commands still taking `Character gm`, and reaches through `gm.self` '
                    '(tools/harness/gmcall-lint.py): only ever lowered.\n')
            for name, (old, self_) in sorted(now.items()):
                f.write('%s %d %d\n' % (name, old, self_))
        print('%d modules: %d old-form commands, %d gm.self reaches recorded'
              % (len(now), sum(n[0] for n in now.values()), sum(n[1] for n in now.values())))
        return 0
    recorded = {}
    with open(RECORD) as f:
        for line in f:
            if line.strip() and not line.startswith('#'):
                name, old, self_ = line.split()
                recorded[name] = (int(old), int(self_))
    bad = False
    for name in sorted(set(now) | set(recorded)):
        n, was = now.get(name, (0, 0)), recorded.get(name, (0, 0))
        for i, what, advice in ((0, 'commands take `Character gm`', 'a command takes `GmCall gm` (dmangos.world.gm.call)'),
                                (1, 'reaches through `gm.self`', 'use a target (`@needs`), a service parameter or a GmCall member')):
            if n[i] > was[i]:
                print('%s: %d %s, recorded %d: %s' % (name, n[i], what, was[i], advice))
                bad = True
            elif n[i] < was[i]:
                print('%s: %d %s, recorded %d: lower its line (--write)' % (name, n[i], what, was[i]))
                bad = True
    print('%d old-form commands (recorded %d), %d gm.self reaches (recorded %d)'
          % (sum(n[0] for n in now.values()), sum(n[0] for n in recorded.values()),
             sum(n[1] for n in now.values()), sum(n[1] for n in recorded.values())))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
