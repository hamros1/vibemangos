#!/usr/bin/env python3
"""The update-field ratchet (docs/ROADMAP.md, "Names that say what they are": accessors for the update fields).

Counts, in each module, the update fields read and written raw by their constant (`values.get!UNIT_FIELD_X`,
`values.set!UNIT_FIELD_X(...)`), outside `dmangos.world.objects` (where the fields are kept). A field game code reads
often gets a named accessor on `UpdateValues` (`health`, `setHealth`, `mana`, `power(which)`, `level`,
`factionTemplate`, `unitFlags`; the flag helpers `hasAnyFlag`, `addFlags`, `removeFlags`): a raw use of one of those
fields fails at once (`NAMED` below), and the other raw uses are recorded per module in
tools/harness/fields-uses.txt, where more fails and fewer lowers it:
the run lowers its record itself, and `--write --allow-raise` alone raises one (tools/harness/ratchet.py).

    tools/harness/fields-lint.py [--write]
"""
import glob, os, re, sys

import deps
import ratchet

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
    found, named = scan()
    now = {k: (n,) for k, n in found.items()}
    recorded = ratchet.read_counts(RECORD)
    write = ratchet.count_writer('# Per module: update fields read or written raw by their constant '
                                 '(tools/harness/fields-lint.py): only ever lowered.')
    bad = ratchet.settle(RECORD, recorded, now, (0,), write) or bool(named)
    for line in named:
        print(line)
    for name in sorted(now):
        n, was = now[name][0], recorded.get(name, (0,))[0]
        if n > was:
            print('%s: %d raw field uses, recorded %d: use or add a named accessor on UpdateValues' % (name, n, was))
    print('%d raw field uses (recorded %d)' % (sum(n for n, in now.values()), sum(n for n, in recorded.values())))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
