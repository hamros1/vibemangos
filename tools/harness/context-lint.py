#!/usr/bin/env python3
"""The WorldContext ratchet (docs/ARCHITECTURE.md, "Dependencies").

Counts, in each world and script module outside its unittest blocks, the uses of the world context (`context.`,
`me.context.`, `world.context.`): what a module reaches through the context it holds instead of taking what it needs
in its constructor. tools/harness/context-uses.txt records the count of each module. A module that uses it more than
recorded fails; one that uses it less is reported, to lower its line (or drop it at 0). `--write` records the counts
as they are.

    tools/harness/context-lint.py [--write]
"""
import glob, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.join(HERE, '..', '..')
RECORD = os.path.join(HERE, 'context-uses.txt')
USE = re.compile(r'\bcontext\.\w')


def body(text):
    """The text without its unittest blocks."""
    out, depth, inside, started = [], 0, False, False
    for line in text.split('\n'):
        if not inside and re.match(r'^\s*unittest\b', line):
            inside, depth, started = True, 0, False
        if inside:
            depth += line.count('{') - line.count('}')
            started = started or '{' in line
            if started and depth <= 0:
                inside = False
            continue
        if not line.strip().startswith(('//', '*', '/*')):
            out.append(line)
    return '\n'.join(out)


def counts():
    found = {}
    pattern = os.path.join(REPO, 'source', 'dmangos', '{world,scripts,script}', '*.d')
    for path in sorted(glob.glob(pattern.replace('{world,scripts,script}', 'world'))
                       + glob.glob(pattern.replace('{world,scripts,script}', 'scripts'))
                       + glob.glob(pattern.replace('{world,scripts,script}', 'script'))):
        name = os.path.relpath(path, os.path.join(REPO, 'source', 'dmangos'))
        base = os.path.basename(path)
        if base.startswith('real') or 'test' in base or base == 'context.d':
            continue
        n = len(USE.findall(body(open(path).read())))
        if n:
            found[name] = n
    return found


def main():
    now = counts()
    if '--write' in sys.argv:
        with open(RECORD, 'w') as f:
            f.write('# The world context uses each module may have (tools/harness/context-lint.py): only ever lowered.\n')
            for name, n in sorted(now.items()):
                f.write('%s %d\n' % (name, n))
        print('%d modules, %d uses recorded' % (len(now), sum(now.values())))
        return 0
    recorded = {}
    for line in open(RECORD):
        if line.strip() and not line.startswith('#'):
            name, n = line.split()
            recorded[name] = int(n)
    worse = [(name, n, recorded.get(name, 0)) for name, n in now.items() if n > recorded.get(name, 0)]
    better = [(name, now.get(name, 0), n) for name, n in recorded.items() if now.get(name, 0) < n]
    for name, n, was in sorted(worse):
        print('%s: %d uses of the world context, recorded %d: take what it needs in its constructor instead' % (name, n, was))
    for name, n, was in sorted(better):
        print('%s: %d uses of the world context, recorded %d: lower its line in context-uses.txt' % (name, n, was))
    print('%d modules use the world context, %d uses (recorded %d)' % (len(now), sum(now.values()), sum(recorded.values())))
    return 1 if worse or better else 0


if __name__ == '__main__':
    sys.exit(main())
