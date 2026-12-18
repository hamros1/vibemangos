"""What the ratchet lints share (tools/harness/*-lint.py and their *-uses.txt records): a record only goes down.

Every run lowers the record itself where the code went down (commit the record with the change), and fails on an
entry above its record. `--write` is the same run: it refuses to raise an entry, and says so, unless also given
`--allow-raise`, for a raise the owner agreed to; then it records the counts as they are and prints each raise loudly.

A record is {key: value}; a value is a tuple of counts (ints) or of sets (members reached). A key starts with a
module's file, relative to source/dmangos. A file a module mixes in (`mixin template X` there, `mixin X;` in the
host) counts as its host's, and `x/package.d` as `x.d` (the same module): a split by mixins or into a package moves
code, so it raises nothing (`fold`).
"""
import os, re, sys

WRITE = '--write' in sys.argv
ALLOW_RAISE = WRITE and '--allow-raise' in sys.argv


SOURCE = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'source', 'dmangos')
_hosts = None


def _module_file(path):
    return path[:-len('/package.d')] + '.d' if path.endswith('/package.d') else path


def hosts():
    """{a mixin template's file: the file of the module mixing it in}, both as record keys (`_module_file`)."""
    global _hosts
    if _hosts is None:
        defined, used = {}, {}
        for root, _, names in os.walk(SOURCE):
            for name in names:
                if not name.endswith('.d'):
                    continue
                full = os.path.join(root, name)
                path = _module_file(os.path.relpath(full, SOURCE))
                text = open(full, encoding='utf-8', errors='replace').read()
                for m in re.finditer(r'^\s*(?:(?:package|private|public|protected)(?:\([^)]*\))?\s+)*mixin\s+template\s+(\w+)', text, re.M):
                    defined[m.group(1)] = path
                for m in re.finditer(r'^\s*mixin\s+(\w+)\s*(?:!\s*\([^;]*\))?\s*;', text, re.M):
                    used.setdefault(m.group(1), set()).add(path)
        _hosts = {}
        for name, path in defined.items():
            users = used.get(name, set()) - {path}
            if len(users) == 1: # (a mixin used by several modules is shared code: it keeps its own entry)
                _hosts[path] = users.pop()
    return _hosts


def host(path):
    """The record key `path`'s entries count under: the module mixing it in, or its own."""
    path, seen = _module_file(path), set()
    while path in hosts() and path not in seen:
        seen.add(path)
        path = hosts()[path]
    return path


def fold(record, combine=None, own_file=lambda key: False):
    """`record` with each key's file read as its host module's (see the module comment); entries meeting on one key
    combine: counts add up (or `combine` them, e.g. `max`), sets join. A key `own_file` names keeps its file."""
    out = {}
    for key, value in record.items():
        first, _, rest = key.partition(' ')
        path = _module_file(first) if own_file(key) else host(first)
        key = path + (' ' + rest if rest else '')
        if key in out:
            value = tuple((a | b) if _is_set(a) else (combine or (lambda x, y: x + y))(a, b)
                          for a, b in zip(out[key], value))
        out[key] = tuple(value)
    return out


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


def settle(path, recorded, now, zero, write, combine=None, own_file=lambda key: False):
    """Lowers the record at `path` where `now` is below it (with `--write --allow-raise`: records `now`), through
    `write(path, record)`; prints what changed. Returns whether an entry stays above its record, which fails. Both are
    read by module first (`fold`, with `combine` and `own_file`)."""
    name = os.path.basename(path)
    recorded, now = fold(recorded, combine, own_file), fold(now, combine, own_file)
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
