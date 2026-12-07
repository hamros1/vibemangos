#!/usr/bin/env python3
"""The update-field ratchet (docs/ROADMAP.md, "Names that say what they are": accessors for the update fields).

Counts, in each module, the update fields read and written raw by their constant (`values.get!UNIT_FIELD_X`,
`values.set!UNIT_FIELD_X(...)`), outside `dmangos.world.objects` (where the fields are kept). A field game code reads
often gets a named accessor on `UpdateValues` (`health`, `setHealth`, `mana`, `power(which)`, `level`,
`factionTemplate`, `unitFlags`; the flag helpers `hasAnyFlag`, `addFlags`, `removeFlags`): a raw use of one of those
fields fails at once (`NAMED` below), and the other raw uses are recorded per module in
tools/harness/fields-uses.txt, where more fails and fewer is reported, to lower its line. `--write` records them as
they are.

    tools/harness/fields-lint.py [--write]
"""
import glob, os, re, sys

import deps

HERE = os.path.dirname(os.path.abspath(__file__))
RECORD = os.path.join(HERE, 'fields-uses.txt')
RAW = re.compile(r'\.\s*(get|set)\s*!\s*\(?\s*([A-Z][A-Z0-9_]+)\b\s*\)?(\s*\()?')
# The fields with a named accessor, and the forms of a raw use that the accessor covers.
NAMED = {'UNIT_FIELD_HEALTH', 'UNIT_FIELD_MAXHEALTH', 'UNIT_FIELD_LEVEL', 'UNIT_FIELD_FACTIONTEMPLATE',
         'UNIT_FIELD_POWER1', 'UNIT_FIELD_MAXPOWER1'}
KEPT = os.path.join('world', 'objects') + os.sep


def scan():
    counts, named = {}, []
    for path in sorted(glob.glob(os.path.join(deps.SOURCE, '**', '*.d'), recursive=True)):
        name = os.path.relpath(path, deps.SOURCE)
        if name.startswith(KEPT):
            continue
        text = deps.strip(deps.read_source(path))
        n = 0
        for m in RAW.finditer(text):
            n += 1
            if m.group(2) in NAMED:
                line = text.count('\n', 0, m.start()) + 1
                named.append('%s:%d: %s!%s has a named accessor on UpdateValues' % (name, line, m.group(1), m.group(2)))
        if n:
            counts[name] = n
    return counts, named


def main():
    now, named = scan()
    if '--write' in sys.argv:
        with open(RECORD, 'w') as f:
            f.write('# Per module: update fields read or written raw by their constant (tools/harness/fields-lint.py): '
                    'only ever lowered.\n')
            for name, n in sorted(now.items()):
                f.write('%s %d\n' % (name, n))
        print('%d modules, %d raw field uses recorded' % (len(now), sum(now.values())))
        for line in named:
            print(line)
        return 1 if named else 0
    recorded = {}
    with open(RECORD) as f:
        for line in f:
            if line.strip() and not line.startswith('#'):
                name, n = line.split()
                recorded[name] = int(n)
    bad = bool(named)
    for line in named:
        print(line)
    for name in sorted(set(now) | set(recorded)):
        n, was = now.get(name, 0), recorded.get(name, 0)
        if n > was:
            print('%s: %d raw field uses, recorded %d: use or add a named accessor on UpdateValues' % (name, n, was))
            bad = True
        elif n < was:
            print('%s: %d raw field uses, recorded %d: lower its line (--write)' % (name, n, was))
            bad = True
    print('%d raw field uses (recorded %d)' % (sum(now.values()), sum(recorded.values())))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
