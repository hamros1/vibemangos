#!/usr/bin/env python3
"""The function length ratchet (design audit C5, docs/DESIGN-AUDIT.md).

A function body over LIMIT lines usually does several jobs one after another; split it by phase (a state struct the
phases share, as the player's `go` has). This measures every function body in source/dmangos (outside the tests:
world/tests/, real*.d and unittest blocks) from its `{` to the matching `}`. tools/harness/length-uses.txt records each
longer function's length by its module and name. A function over LIMIT that is not recorded fails, as does a recorded
one that grew; one that shrank is reported, to lower its line (or drop it once under LIMIT). A module over MODULE_LIMIT lines is
recorded the same way, as `<module> (module)` (docs/ROADMAP.md, readability step 3: split it along its parts, or move
its scenario tests to world/tests/). `--write` records them as they are.

    tools/harness/length-lint.py [--write] [--all N]   (--all N: list every function of N lines or more)
"""
import glob, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.join(HERE, '..', '..')
RECORD = os.path.join(HERE, 'length-uses.txt')
LIMIT = 120
MODULE_LIMIT = 2500  # a module's lines, tests included: past this a reader cannot hold it (readability step 3)

ATTRS = re.compile(r'\b(?:package|private|public|protected|export)\s*\([^)]*\)|imported!"[^"]*"\.?|@\w+(?:\([^)]*\))?'
                   r'|\b(?:package|private|public|protected|static|final|override|abstract|extern\s*\([^)]*\)'
                   r'|nothrow|pure|@safe|@trusted|@system|@nogc|ref|auto|const|immutable|shared|inout|scope)\b')
NOT_FUNCTION = re.compile(r'^(?:if|else|for|foreach|foreach_reverse|while|switch|with|static|version|unittest|debug|'
                          r'synchronized|try|catch|finally|scope|do|final|case|default|return|in|out|invariant)\b')
AGGREGATE = re.compile(r'\b(?:class|struct|interface|enum|union|template)\b')


def functions(path):
    """(name, first line, body lines) of each function in the file."""
    L = open(path, errors='replace').read().split('\n')
    found = []
    unittest_until = -1
    for i, line in enumerate(L):
        m = re.match(r'^(\s*)\{\s*$', line)
        if not m or i == 0:
            continue
        indent = m.group(1)
        end = next((x for x in range(i + 1, len(L)) if L[x] == indent + '}'), None)
        if end is None:
            continue
        # the signature: up to the first line above at this indent that is not a contract (`in`, `out`, `do`) or a
        # template constraint (`if (...)`); its continuation lines are deeper
        j = i - 1
        while j > 0:
            here = L[j]
            at_indent = here.startswith(indent) and not here.startswith(indent + ' ') and here.strip() != ''
            if at_indent and not re.match(r'^(?:in|out|do|if)\b', here.strip()):
                break
            j -= 1
        sig = ' '.join(x.strip() for x in L[j:i])
        if re.match(r'^unittest\b', sig):
            unittest_until = max(unittest_until, end)
            continue
        if i < unittest_until:
            continue
        bare = ATTRS.sub(' ', sig).strip()
        if NOT_FUNCTION.match(bare) or AGGREGATE.search(bare.split('(')[0]) or '=' in bare.split('(')[0]:
            continue
        name = re.match(r'^[\w.!\[\]*,\s]*?\b(\w+)\s*(?:\([^()]*\))?\s*\(', bare)
        if name and name.group(1) not in ('if', 'while', 'foreach', 'switch', 'with', 'catch'):
            found.append((name.group(1), j + 1, end - i - 1))
    return found


def lengths(limit):
    out = {}
    for path in sorted(glob.glob(os.path.join(REPO, 'source', 'dmangos', '**', '*.d'), recursive=True)):
        rel = os.path.relpath(path, os.path.join(REPO, 'source', 'dmangos'))
        if rel.startswith('world/tests/') or os.path.basename(path).startswith('real') or os.path.basename(path).endswith('tests.d'):
            continue
        if limit == LIMIT:
            lines = open(path, errors='replace').read().count('\n')
            if lines > MODULE_LIMIT:
                out['%s (module)' % rel] = lines
        for name, line, n in functions(path):
            if n > limit:
                key = '%s %s' % (rel, name)
                out[key] = max(out.get(key, 0), n)
    return out


def main():
    if '--all' in sys.argv:
        n = int(sys.argv[sys.argv.index('--all') + 1])
        for key, v in sorted(lengths(n - 1).items(), key=lambda kv: -kv[1]):
            print(v, key)
        return 0
    now = lengths(LIMIT)
    if '--write' in sys.argv:
        with open(RECORD, 'w') as f:
            f.write('# Functions over %d lines, and modules over %d ("(module)") (tools/harness/length-lint.py): module, name, '
                    'length; only ever lowered.\n' % (LIMIT, MODULE_LIMIT))
            for key, n in sorted(now.items()):
                f.write('%s %d\n' % (key, n))
        print('%d functions over %d lines recorded' % (len(now), LIMIT))
        return 0
    recorded = {}
    for line in open(RECORD):
        if line.startswith('#') or not line.strip():
            continue
        module, name, n = line.split()
        recorded['%s %s' % (module, name)] = int(n)
    failed = False
    for key, n in sorted(now.items()):
        if key not in recorded:
            if key.endswith(' (module)'):
                print('%s: %d lines, over %d: split it along its parts' % (key, n, MODULE_LIMIT)); failed = True
            else:
                print('%s: %d lines, over %d: split it by phase' % (key, n, LIMIT)); failed = True
        elif n > recorded[key]:
            print('%s: %d lines, recorded %d: split it, not grow it' % (key, n, recorded[key])); failed = True
        elif n < recorded[key]:
            print('%s: %d lines, recorded %d: lower its line in length-uses.txt' % (key, n, recorded[key]))
    for key in sorted(set(recorded) - set(now)):
        print('%s: now %d lines or fewer: drop its line from length-uses.txt' % (key, LIMIT))
    print('%d functions over %d lines (recorded %d)' % (len(now), LIMIT, len(recorded)))
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
