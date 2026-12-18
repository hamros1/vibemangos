#!/usr/bin/env python3
"""The inline-import ratchet (docs/ROADMAP.md, "Names that say what they are": `imported!` only where a cycle needs it).

Counts, in each module, the inline imports (`imported!"dmangos.x".Name`): a type or function named inline, with its
module, where a module-level `import dmangos.x : Name;` says the same once at the top. Keep one only where a
module-level import cannot be used (an import cycle the runtime refuses: a module with a static constructor; a name
the module means otherwise). tools/harness/imported-uses.txt records each module's count: more fails, fewer is
lowered: the run lowers its record itself, and `--write --allow-raise` alone raises one (tools/harness/ratchet.py).

    tools/harness/imported-lint.py [--write [--allow-raise]]
"""
import glob, os, re, sys

import deps
import ratchet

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
    now = {k: (n,) for k, n in counts().items()}
    recorded = ratchet.read_counts(RECORD)
    write = ratchet.count_writer('# Per module: inline imports, imported!"..." (tools/harness/imported-lint.py): only ever lowered.')
    bad = ratchet.settle(RECORD, recorded, now, (0,), write)
    for name in sorted(now):
        n, was = now[name][0], recorded.get(name, (0,))[0]
        if n > was:
            print('%s: %d inline imports, recorded %d: import the name at the top of the module' % (name, n, was))
    print('%d inline imports (recorded %d)' % (sum(n for n, in now.values()), sum(n for n, in recorded.values())))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
