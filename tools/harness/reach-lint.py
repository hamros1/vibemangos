"""The Character reach-back ratchet (design audit C1, docs/DESIGN-AUDIT.md).

A part of a character (a class holding `Character me`) should take what it needs at construction, not reach
back into the whole Character. This counts, in each world module that declares such a field, outside its unittest
blocks, the distinct members it reaches as `me.<member>`. tools/harness/reach-uses.txt records each module's count
and names. A module that reaches more members than recorded fails; one that reaches fewer is reported, to lower
its line. `--write` records them as they are.

    tools/harness/reach-lint.py [--write]
"""
import glob, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.join(HERE, '..', '..')
RECORD = os.path.join(HERE, 'reach-uses.txt')
FIELD = re.compile(r'^\s*(?:private\s+|package(?:\([\w.]+\))?\s+)?Character\s+me\s*;', re.M)
REACH = re.compile(r'\bme\.([A-Za-z_]\w*)')


def strip_unittests(text):
    """The text without its unittest blocks and comment lines (as context-lint.py reads it)."""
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


def reaches():
    found = {}
    for path in sorted(glob.glob(os.path.join(REPO, 'source', 'dmangos', 'world', '**', '*.d'), recursive=True)):
        name = os.path.relpath(path, os.path.join(REPO, 'source', 'dmangos'))
        if '/tests/' in path:
            continue
        text = strip_unittests(open(path).read())
        if not FIELD.search(text):
            continue
        found[name] = sorted(set(REACH.findall(text)))
    return found


def main():
    now = reaches()
    if '--write' in sys.argv:
        with open(RECORD, 'w') as f:
            f.write('# The Character members each part reaches as `me.x` (tools/harness/reach-lint.py): only ever lowered.\n')
            for name, members in sorted(now.items()):
                f.write('%s %d %s\n' % (name, len(members), ' '.join(members)))
        print('%d parts, %d members reached recorded' % (len(now), sum(len(m) for m in now.values())))
        return 0
    recorded = {}
    for line in open(RECORD):
        if line.strip() and not line.startswith('#'):
            fields = line.split()
            recorded[fields[0]] = (int(fields[1]), set(fields[2:]))
    worse, better = [], []
    for name, members in now.items():
        count, names = recorded.get(name, (0, set()))
        if len(members) > count:
            worse.append('%s: reaches %d members of Character, recorded %d (new: %s): hand it what it needs instead'
                         % (name, len(members), count, ', '.join(sorted(set(members) - names)) or '?'))
        elif len(members) < count:
            better.append('%s: reaches %d members of Character, recorded %d: lower its line in reach-uses.txt'
                          % (name, len(members), count))
    for name, (count, _) in recorded.items():
        if name not in now and count:
            better.append('%s: no longer a part reaching back (recorded %d): drop its line' % (name, count))
    for line in sorted(worse) + sorted(better):
        print(line)
    print('%d parts reach %d members of Character (recorded %d)'
          % (len(now), sum(len(m) for m in now.values()), sum(c for c, _ in recorded.values())))
    return 1 if worse or better else 0


if __name__ == '__main__':
    sys.exit(main())
