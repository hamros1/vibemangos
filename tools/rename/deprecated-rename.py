#!/usr/bin/env python3
"""Renames what the compiler says is deprecated, at the places it says, until it says nothing.

A rename is made safe by the compiler: the declaration gets its new name, and the old one stays as a deprecated
alias (`deprecated("use state") alias character = state;`). This compiles every module on its own (as
tools/harness/build.sh's units do, with `-o-`: no code), in each client version, with column numbers; each
"Deprecation" naming one of the old names is a use, and at that line, from that column on, its first whole-word
occurrence of the old name becomes the new one. It repeats until no use is left (an expression a use hid may
show the next). Then the aliases can go.

    python3 tools/rename/deprecated-rename.py old=new [old=new ...]

Only names given are touched; other deprecations are left alone. Run it alone (one build at a time).
"""
import os, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

REPO = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..')
# The 1.12 build with its unit tests (as check.sh's units); the others as their servers are built (dub.json).
VERSIONS = [['-unittest'], ['-version=ClientTbc'], ['-version=ClientWotlk']]
DEPRECATION = re.compile(r'^(source/[^(]+)\((\d+),(\d+)\): Deprecation: (?:\w+ )*`?([\w.!()]+?)`? is deprecated', re.M)


def modules():
    out = []
    for root, _, files in os.walk(os.path.join(REPO, 'source')):
        for f in files:
            if f.endswith('.d') and f != 'main.d':
                out.append(os.path.relpath(os.path.join(root, f), REPO))
    return sorted(out)


def compile_one(path, version):
    r = subprocess.run(['dmd', '-o-', '-vcolumns', '-Isource'] + version + [path], cwd=REPO,
                       capture_output=True, text=True)
    return r.stdout + r.stderr


def compile_all(version):
    files = sorted(p for p in modules() + ['source/dmangos/world/main.d']
                   if '/auth/' not in p and '/extractor/' not in p and '/loadgen/' not in p)
    r = subprocess.run(['dmd', '-o-', '-vcolumns', '-version=Have_dmangos', '-Isource'] + version + files, cwd=REPO,
                       capture_output=True, text=True)
    return r.stdout + r.stderr


def uses(renames, jobs):
    found = set()
    errors = []
    for version in VERSIONS:
        if '-unittest' in version:  # each module alone, as check.sh's units
            with ThreadPoolExecutor(jobs) as pool:
                texts = list(pool.map(lambda p: compile_one(p, version), modules()))
        else:  # all at once, sorted, as the server builds (an import cycle compiles in that order only)
            texts = [compile_all(version)]
        for text in texts:
            if True:
                for m in DEPRECATION.finditer(text):
                    name = m.group(4).split('.')[-1]
                    if name in renames:
                        found.add((m.group(1), int(m.group(2)), int(m.group(3)), name))
                errors += [line for line in text.splitlines() if ': Error: ' in line]
    return found, sorted(set(errors))


CHAIN = re.compile(r'(?:\w+|\s*\.\s*|\((?:[^()]|\([^()]*\))*\)|\[[^\[\]]*\]|!\w+|!\([^()]*\))*')


def _blank_strings(text):
    """`text` with the insides of its string literals blanked (same length), so no name in one is matched."""
    return re.sub(r'"(?:[^"\\]|\\.)*"|`[^`]*`', lambda m: m.group(0)[0] + ' ' * (len(m.group(0)) - 2) + m.group(0)[-1],
                  text)


def where(text, start, name):
    """Where the deprecated `name` is in `text`: the compiler points at the start of the expression its member access
    is in (`a.b.name`: at `a`), so the first `.name` of the identifier chain that starts there; with none, a use
    without a receiver (inside the class) at the start itself."""
    text = _blank_strings(text)
    chain = CHAIN.match(text, start)
    end = chain.end() if chain else start
    doubled = re.compile(r'\.\s*%s\s*\.\s*(%s)\b' % (re.escape(name), re.escape(name))).search(text, start, end)
    if doubled:  # `a.spells.spells`: the inner one is a member of the outer one's type, the deprecated one
        return doubled.start(1)
    m = re.compile(r'\.\s*(%s)\b' % re.escape(name)).search(text, start, end)
    if m:
        return m.start(1)
    if re.match(r'%s\b' % re.escape(name), text[start:]):
        return start
    return None


def apply(found, renames):
    by_file = {}
    for path, line, col, name in found:
        by_file.setdefault(path, []).append((line, col, name))
    changed = 0
    for path, places in by_file.items():
        full = os.path.join(REPO, path)
        lines = open(full).read().split('\n')
        for line, col, name in sorted(set(places), key=lambda p: (p[0], -p[1])):
            text = lines[line - 1]
            at = where(text, col - 1, name)
            if at is None:
                print('%s(%d,%d): `%s` not found where the compiler points' % (path, line, col, name))
                continue
            lines[line - 1] = text[:at] + renames[name] + text[at + len(name):]
            changed += 1
        open(full, 'w').write('\n'.join(lines))
    return changed


def main():
    renames = dict(arg.split('=', 1) for arg in sys.argv[1:])
    jobs = int(os.environ.get('CHECK_JOBS', '6'))
    for round_ in range(1, 20):
        found, errors = uses(renames, jobs)
        if errors:
            print('\n'.join(errors[:20]))
            print('%d compile errors: fix them first' % len(errors))
            return 1
        if not found:
            print('no uses left after %d round(s)' % (round_ - 1))
            return 0
        print('round %d: %d uses renamed' % (round_, apply(found, renames)))
    return 1


if __name__ == '__main__':
    sys.exit(main())
