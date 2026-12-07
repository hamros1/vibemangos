#!/usr/bin/env python3
"""The inline-import ratchet (docs/ROADMAP.md, "Names that say what they are": `imported!` only where a cycle needs it).

Counts, in each module, the inline imports (`imported!"dmangos.x".Name`): a type or function named inline, with its
module, where a module-level `import dmangos.x : Name;` says the same once at the top. Keep one only where a
module-level import cannot be used (an import cycle the runtime refuses: a module with a static constructor; a name
the module means otherwise). tools/harness/imported-uses.txt records each module's count: more fails, fewer is
reported, to lower its line. `--write` records them as they are.

    tools/harness/imported-lint.py [--write]
"""
import glob, os, re, sys

import deps

HERE = os.path.dirname(os.path.abspath(__file__))
RECORD = os.path.join(HERE, 'imported-uses.txt')
USE = re.compile(r'\bimported!"')


def counts():
    found = {}
    for path in sorted(glob.glob(os.path.join(deps.SOURCE, '**', '*.d'), recursive=True)):
        text = deps.strip(deps.read_source(path))
        n = len(USE.findall(text))
        if n:
            found[os.path.relpath(path, deps.SOURCE)] = n
    return found


def main():
    now = counts()
    if '--write' in sys.argv:
        with open(RECORD, 'w') as f:
            f.write('# Per module: inline imports, imported!"..." (tools/harness/imported-lint.py): '
                    'only ever lowered.\n')
            for name, n in sorted(now.items()):
                f.write('%s %d\n' % (name, n))
        print('%d modules, %d inline imports recorded' % (len(now), sum(now.values())))
        return 0
    recorded = {}
    with open(RECORD) as f:
        for line in f:
            if line.strip() and not line.startswith('#'):
                name, n = line.split()
                recorded[name] = int(n)
    bad = False
    for name in sorted(set(now) | set(recorded)):
        n, was = now.get(name, 0), recorded.get(name, 0)
        if n > was:
            print('%s: %d inline imports, recorded %d: import the name at the top of the module' % (name, n, was))
            bad = True
        elif n < was:
            print('%s: %d inline imports, recorded %d: lower its line (--write)' % (name, n, was))
            bad = True
    print('%d inline imports (recorded %d)' % (sum(now.values()), sum(recorded.values())))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
