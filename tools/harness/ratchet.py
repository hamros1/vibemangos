"""What the ratchet lints share (tools/harness/*-lint.py and their *-uses.txt records): a record only goes down.

Every run lowers the record itself where the code went down (commit the record with the change), and fails on an
entry above its record. `--write` is the same run: it refuses to raise an entry, and says so, unless also given
`--allow-raise`, for a raise the owner agreed to; then it records the counts as they are and prints each raise loudly.

A record is {key: value}; a value is a tuple of counts (ints) or of sets (members reached).
"""
import os, sys

WRITE = '--write' in sys.argv
ALLOW_RAISE = WRITE and '--allow-raise' in sys.argv


def _is_set(part):
    return isinstance(part, (set, frozenset))


def _lower(a, b):
    return a & b if _is_set(a) else min(a, b)


def _above(a, b):
    return bool(a - b) if _is_set(a) else a > b


def _show(was, now):
    if _is_set(was):
        gone, added = sorted(was - now), sorted(now - was)
        return ' '.join(['-' + x for x in gone] + ['+' + x for x in added])
    return '%d -> %d' % (was, now)


def _kept(record):
    return {k: tuple(v) for k, v in record.items() if any(v)}


def settle(path, recorded, now, zero, write):
    """Lowers the record at `path` where `now` is below it (with `--write --allow-raise`: records `now`), through
    `write(path, record)`; prints what changed. Returns whether an entry stays above its record, which fails."""
    name = os.path.basename(path)
    above = [k for k in sorted(now) if any(_above(n, w) for n, w in zip(now[k], recorded.get(k, zero)))]
    if ALLOW_RAISE:
        new = _kept(now)
    else:
        new = _kept({k: tuple(_lower(w, n) for w, n in zip(v, now.get(k, zero))) for k, v in recorded.items()})
    old = _kept(recorded)
    if new != old:
        write(path, new)
        for k in sorted(set(new) | set(old)):
            was, is_ = old.get(k, zero), new.get(k, zero)
            if was != is_:
                change = '; '.join(_show(w, n) for w, n in zip(was, is_) if w != n)
                if any(_above(n, w) for n, w in zip(is_, was)):
                    print('RAISED in %s (--allow-raise): %s %s' % (name, k, change))
                else:
                    print('lowered in %s: %s %s (commit the record)' % (name, k, change))
    if above and ALLOW_RAISE:
        print('*** %s: %d entries RAISED by --allow-raise; only with the owner\'s agreement ***' % (name, len(above)))
        return False
    if above and WRITE:
        shown = ', '.join(above[:5]) + (' ...' if len(above) > 5 else '')
        print('%s: refused to raise %d entries (%s); change the code, or with the owner\'s agreement '
              'rerun with --write --allow-raise' % (name, len(above), shown))
    return bool(above)


def read_counts(path, width=1):
    """{key: (n, ...)} from lines `key n ...`, the key one word (width counts at the end)."""
    recorded = {}
    if os.path.exists(path):
        for line in open(path):
            if line.strip() and not line.startswith('#'):
                parts = line.split()
                recorded[' '.join(parts[:-width])] = tuple(int(x) for x in parts[-width:])
    return recorded


def count_writer(header):
    """A write(path, record) for records of `key n ...` lines under one header line."""
    def write(path, record):
        with open(path, 'w') as f:
            f.write(header + '\n')
            for key, v in sorted(record.items()):
                f.write('%s %s\n' % (key, ' '.join(str(n) for n in v)))
    return write
