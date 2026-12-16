#!/usr/bin/env python3
"""The script style ratchet (docs/SCRIPTING.md, "Writing a boss").

Scripts are to use the framework's declared parts, not their older hand-made forms. Per content module this counts:

  numbered  signals and questions sent by a number a module picked (an id under 1000, a literal or a member of a
            numbered enum; an `...Encounter` enum's index, which numbers the dungeon's saved states, is not counted): `signal`, `signalDungeon`, `signalObjects`, `askDungeon`. Use a tag
            (`enum Tag x = tag!"dungeon.what"`). Questions about an encounter by its creature's entry are fine.
  timers    creature scripts that cast spells from a `Schedule` (hand-made timers). Use declared abilities
            (`Ability[]`, `Abilities!`) and phases.
  sight     handlers of `UnitInSight` that measure a distance. Use a watched area (`Watched!`).
  digits    whole numbers of five digits or more written without `_` between the thousands (`41305`: `41_305`).
  constants the API's own constants declared again (`enum uint immuneToNpc = 0x200`: `UnitFlag.immuneToNpc`) or their
            values written out (`setFaction(35)`: `Faction.friendly`).

A script that keeps its own for a reason says so inside it: a comment `// own timers: <reason>` or
`// own sight: <reason>`; it is not counted. tools/harness/script-style-uses.txt records each module's counts; a
count above its record fails, as does a module not recorded with any; a count below is reported, to lower the
record. `--write` records them as they are.

    tools/harness/script-style-lint.py [--write]
"""
import glob, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.join(HERE, '..', '..')
CONTENT = os.path.join(REPO, 'source', 'dmangos', 'content')
RECORD = os.path.join(HERE, 'script-style-uses.txt')
KINDS = ('numbered', 'timers', 'sight', 'digits', 'constants')

ENUM = re.compile(r'enum\s*(\w+)?\s*(?::\s*\w+)?\s*\{([^}]*)\}', re.S)
SENDS = re.compile(r'\b(?:signal|signalDungeon|signalObjects|askDungeon)\s*\(')


def numbered_values(text):
    """The members of the module's anonymous or typed enums with their values (implicit ones counted on)."""
    values = {}
    for enum_name, body in ENUM.findall(text):
        # An encounter's index numbers the dungeon's saved states (and its arrays): a number, rightly.
        if enum_name.endswith('Encounter') or enum_name in ('Step', 'Phase', 'Point', 'Pick', 'Who', 'Aim'):
            continue
        body = re.sub(r'//[^\n]*', '', body)
        last = -1
        for part in body.split(','):
            part = part.strip()
            m = re.match(r'^(\w+)\s*(?:=\s*(-?(?:0x[0-9A-Fa-f_]+|[0-9_]+))\s*)?$', part)
            if not m:
                last = None
                continue
            name, value = m.group(1), m.group(2)
            if value is not None:
                last = int(value.replace('_', ''), 0)
            elif last is not None:
                last += 1
            if last is not None:
                values[name] = last
                if enum_name:
                    values[enum_name + '.' + name] = last
    return values


def call_args(text, start):
    """The arguments of the call whose `(` is at `start`, split at its top-level commas."""
    depth, args, cur = 0, [], ''
    for ch in text[start:]:
        if ch in '([':
            depth += 1
            if depth == 1:
                continue
        elif ch in ')]':
            depth -= 1
            if depth == 0:
                args.append(cur.strip())
                return args
        elif ch == ',' and depth == 1:
            args.append(cur.strip())
            cur = ''
            continue
        cur += ch
    return args


def count_numbered(text):
    values = numbered_values(text)
    n = 0
    for m in SENDS.finditer(text):
        name = m.group(0).split('(')[0].strip()
        args = call_args(text, m.end() - 1)
        if not args or not args[0]:
            continue
        # The id: signal(to, id, ...), signalObjects(entry, id, ...); signalDungeon(id, ...), askDungeon(id)
        i = 1 if name in ('signal', 'signalObjects') else 0
        if len(args) <= i:
            continue
        ident = args[i]
        if re.fullmatch(r'-?\d+', ident):
            value = int(ident)
        elif re.fullmatch(r'[\w.]+', ident) and '.'.join(ident.split('.')[-2:]) in values:
            value = values['.'.join(ident.split('.')[-2:])]  # `Gnomeregan.Signals.emi`: by `Signals.emi`
        else:
            continue
        if 0 < value < 1000:
            n += 1
    return n


def scripts(text):
    """(kind attribute line, body) of each top-level script struct."""
    lines = text.split('\n')
    out = []
    for i, line in enumerate(lines):
        if not re.match(r'^@(?:creature|instance|gameObject)\(', line):
            continue
        j = i
        while j < len(lines) and not lines[j].startswith('{'):
            j += 1
        k = j + 1
        while k < len(lines) and lines[k] != '}':
            k += 1
        out.append((line, '\n'.join(lines[j:k + 1])))
    return out


def count_timers(text):
    n = 0
    for head, body in scripts(text):
        if head.startswith('@creature') and 'Schedule!' in body and re.search(r'\bcast(?:Spell|Self)\s*\(', body) \
                and '// own timers:' not in body:
            n += 1
    return n


def count_sight(text):
    n = 0
    for _, body in scripts(text):
        for m in re.finditer(r'const ref UnitInSight \w+\)\s*\{', body):
            handler = body[m.end():m.end() + 600]
            if 'distanceTo(' in handler.split('\n    }')[0] and '// own sight:' not in body:
                n += 1
    return n


# Comments and strings, blanked before counting what the code itself says.
NOT_CODE = re.compile(r'//[^\n]*|/\*.*?\*/|/\+.*?\+/|`[^`]*`|r"[^"]*"|"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'', re.S)
UNGROUPED = re.compile(r'(?<![\w.])\d{5,}[uUlL]*(?![\w.])')
OWN_CONSTANT = re.compile(r'\b(?:uninteractible|immuneToNpc|immuneToPlayers?|notAttackable)\s*=\s*[0x1-9]'
                          r'|\bsetFaction(?:Of)?\((?:[^(),]+, )?(?:14|16|35)\)')


def code_of(text):
    return NOT_CODE.sub(lambda m: re.sub(r'[^\n]', ' ', m.group(0)), text)


def counts():
    out = {}
    for path in sorted(glob.glob(os.path.join(CONTENT, '*.d'))):
        rel = os.path.relpath(path, os.path.join(REPO, 'source', 'dmangos'))
        text = open(path, errors='replace').read()
        code = code_of(text)
        c = dict(numbered=count_numbered(text), timers=count_timers(text), sight=count_sight(text),
                 digits=len(UNGROUPED.findall(code)),
                 constants=len(OWN_CONSTANT.findall(code)))
        if any(c.values()):
            out[rel] = c
    return out


def read_record():
    recorded = {}
    if os.path.exists(RECORD):
        for line in open(RECORD):
            if line.startswith('#') or not line.strip():
                continue
            parts = line.split()
            recorded[parts[0]] = {k: int(v) for k, v in zip(parts[1::2], parts[2::2])}
    return recorded


def main():
    now = counts()
    if '--write' in sys.argv:
        with open(RECORD, 'w') as f:
            f.write('# Old script forms per content module (tools/harness/script-style-lint.py): only ever lowered.\n')
            for rel, c in sorted(now.items()):
                f.write(rel + ''.join(' %s %d' % (k, c[k]) for k in KINDS) + '\n')
        print('recorded %d modules' % len(now))
        return 0
    recorded = read_record()
    failed = False
    for rel, c in sorted(now.items()):
        for k in KINDS:
            was = recorded.get(rel, {}).get(k, 0)
            if c[k] > was:
                failed = True
                print('%s: %d %s, recorded %d (docs/SCRIPTING.md, "Writing a boss")' % (rel, c[k], k, was))
    for rel, c in sorted(recorded.items()):
        for k in KINDS:
            n = now.get(rel, {}).get(k, 0)
            if n < c.get(k, 0):
                print('%s: %s down to %d from %d: lower its record (--write)' % (rel, k, n, c.get(k, 0)))
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
