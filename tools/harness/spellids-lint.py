#!/usr/bin/env python3
"""The spell-id ratchet (docs/SCRIPTING.md, "Where a spell's special case goes").

Counts, in each engine module (source/dmangos outside dmangos.content, the world's tests and unittest blocks), the
id-like literals: a 4 to 6 digit integer (`31_876`, `20467u`) after `case`, beside `==` or `!=`, or in a bracketed
list of plain numbers (`[11_189u, 28_332]`, `[[20154, 25742], ...]`; not a list of round amounts only, 10000, 9700).
What one spell does belongs in its `@spell` script; an id that only parameterises a rule belongs in the client's data
or a table; a real engine mechanic keeps its id as a named constant (`enum uint wiseMana = 31_930;`, not counted) with
a note on its source.
tools/harness/spellids-uses.txt records each module's count: more fails, fewer is reported, and the run lowers its
record itself, and `--write --allow-raise` alone raises one (tools/harness/ratchet.py).

    tools/harness/spellids-lint.py [--write [--allow-raise]] [--list MODULE]
"""
import glob, os, re, sys

import deps
import ratchet

HERE = os.path.dirname(os.path.abspath(__file__))
RECORD = os.path.join(HERE, 'spellids-uses.txt')
NUMBER = r'(?<![\w.])\d(?:_?\d){3,5}[uUL]*(?![\w.])'
CASE = re.compile(r'\bcase\b[^:;{}]*:')                       # `case 1, 2:` and `case 1: .. case 9:`
COMPARED = re.compile(r'(?:==|!=)\s*' + NUMBER + r'|' + NUMBER + r'\s*(?:==|!=)')
LIST = re.compile(r'\[([\d_uUL,\s]+)\]')                      # an innermost list of plain numbers
SKIPPED = ('content/', 'world/tests/', 'scripting/testscripts.d')


def uses(text):
    """The id-like literals of stripped `text`, as (offset, literal)."""
    found = {}
    for m in CASE.finditer(text):
        for n in re.finditer(NUMBER, m.group(0)):
            found[m.start() + n.start()] = n.group(0)
    for m in COMPARED.finditer(text):
        n = re.search(NUMBER, m.group(0))
        found[m.start() + n.start()] = n.group(0)
    for m in LIST.finditer(text):
        numbers = list(re.finditer(NUMBER, m.group(1)))
        if all(int(re.sub(r'[_uUL]', '', n.group(0))) % 100 == 0 for n in numbers):
            continue # (a table of amounts: 10000, 9700, ...)
        for n in numbers:
            found[m.start(1) + n.start()] = n.group(0)
    return sorted(found.items())


def counts():
    found = {}
    for path in sorted(glob.glob(os.path.join(deps.SOURCE, '**', '*.d'), recursive=True)):
        rel = os.path.relpath(path, deps.SOURCE)
        if rel.startswith(SKIPPED):
            continue
        n = len(uses(deps.read_source(path)))
        if n:
            found[rel] = n
    return found


def listing(module):
    path = os.path.join(deps.SOURCE, module)
    text = deps.read_source(path)
    for at, literal in uses(text):
        print('%s:%d: %s' % (module, text.count('\n', 0, at) + 1, literal))


def main():
    if '--list' in sys.argv:
        listing(sys.argv[sys.argv.index('--list') + 1])
        return 0
    now = {k: (n,) for k, n in counts().items()}
    recorded = ratchet.read_counts(RECORD)
    write = ratchet.count_writer('# Per engine module: spell-id-like literals in a case, a comparison or a list of '
                                 'numbers (tools/harness/spellids-lint.py): only ever lowered.')
    bad = ratchet.settle(RECORD, recorded, now, (0,), write)
    folded = ratchet.fold(now)
    for name in sorted(folded):
        n, was = folded[name][0], recorded.get(name, (0,))[0]
        if n > was:
            print('%s: %d id-like literals, recorded %d: a spell\'s own case goes to its @spell script, a rule\'s '
                  'ids to data, a mechanic\'s to a named constant (docs/SCRIPTING.md)' % (name, n, was))
    print('%d id-like literals in engine modules (recorded %d)' % (sum(n for n, in now.values()),
                                                                   sum(n for n, in recorded.values())))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
