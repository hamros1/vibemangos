#!/usr/bin/env python3
"""The bare-bool ratchet (docs/ROADMAP.md, readability step 4: arguments that say what they are).

Counts, in each module, the literal `true`/`false` passed as a call's argument (`endChannel(false)`): a reader cannot
tell what it means without the callee's signature. A `Flag!"name"` parameter (`endChannel(No.cancelled)`) or a small
enum says it at the call. Assignments, returns, comparisons and named arguments (`alreadySaved: true`) are not
counted, nor are `assert`s. tools/harness/bools-uses.txt records each module's count: more fails, fewer is reported,
and the run lowers its record itself, and `--write --allow-raise` alone raises one (tools/harness/ratchet.py).

    tools/harness/bools-lint.py [--write [--allow-raise]]
"""
import glob, os, re, sys

import deps
import ratchet

HERE = os.path.dirname(os.path.abspath(__file__))
RECORD = os.path.join(HERE, 'bools-uses.txt')
# `(true)`, `(x, false)`, `(true, x)`: a literal standing as a whole argument, not after `name:`.
ARG = re.compile(r'(?<=[(,])\s*(true|false)\s*(?=[,)])')
# `while (true)`, `if (false)`: a condition, not an argument.
CONDITION = re.compile(r'\b(while|if|for)\s*\(\s*$')


def counts():
    found = {}
    for path in sorted(glob.glob(os.path.join(deps.SOURCE, '**', '*.d'), recursive=True)):
        text = deps.strip(deps.read_source(path))
        n = 0
        for m in ARG.finditer(text):
            line_start = text.rfind('\n', 0, m.start()) + 1
            line = text[line_start:m.start()]
            if re.search(r'\b(assert|enforce)\s*\(', line):
                continue
            if CONDITION.search(text[max(0, m.start() - 40):m.start()]):
                continue
            n += 1
        if n:
            found[os.path.relpath(path, deps.SOURCE)] = n
    return found


def main():
    now = {k: (n,) for k, n in counts().items()}
    recorded = ratchet.read_counts(RECORD)
    write = ratchet.count_writer('# Per module: literal true/false passed as a call argument (tools/harness/bools-lint.py): only ever lowered.')
    bad = ratchet.settle(RECORD, recorded, now, (0,), write)
    for name in sorted(now):
        n, was = now[name][0], recorded.get(name, (0,))[0]
        if n > was:
            print('%s: %d bare true/false arguments, recorded %d: give the parameter a `Flag!"name"` or an enum' % (name, n, was))
    print('%d bare true/false arguments (recorded %d)' % (sum(n for n, in now.values()), sum(n for n, in recorded.values())))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
