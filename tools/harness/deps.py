"""What a module uses of a class it holds: the shared reading of the dependency ratchets (reach-lint.py, context-lint.py).

A module *holds* a class when it declares a member of that type (any name: `me`, `world`, `owner`; any spelling of
the type: `Character`, `dmangos.world.character.Character`, `imported!"dmangos.world.character".Character`), or a
local that copies such a member (`auto c = me;`). Its *uses* are the members of that class it reaches through one,
as a set of names (the class's own members and those of the mixin templates it mixes in, so a field of another type
that happens to share a holder's name does not count, nor a method the class lacks). The set is compared, not a
count: one member given up for another is a change. Uses inside a constructor (`this(...)`) are *wiring*, kept apart:
taking what a part needs at construction is the aim, not a reach-back.

    python3 -m unittest tools/harness/test_deps.py
"""
import glob, os, re

REPO = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..')
SOURCE = os.path.join(REPO, 'source', 'dmangos')


def strip(text):
    """`text` with comments and string literals blanked (newlines kept), so neither braces nor words in them count."""
    out, i, n = [], 0, len(text)
    while i < n:
        c, two = text[i], text[i:i + 2]
        if two == '//':
            j = text.find('\n', i)
            j = n if j < 0 else j
            out.append(' ' * (j - i))
            i = j
        elif two in ('/*', '/+'):
            j = text.find('*/' if two == '/*' else '+/', i + 2)
            j = n if j < 0 else j + 2
            out.append(_blank(text[i:j]))
            i = j
        elif c in '"`':
            j = i + 1
            while j < n and text[j] != c:
                j += 2 if (c == '"' and text[j] == '\\') else 1
            if c == '"' and text[i - 9:i] == 'imported!':
                out.append(text[i:j + 1])  # (a module name: part of a type's spelling)
            else:
                out.append(c + _blank(text[i + 1:j]) + c)
            i = j + 1
        else:
            out.append(c)
            i += 1
    return ''.join(out)


def _read(path):
    with open(path) as f:
        return f.read()


def read_source(path):
    """The text of module `path` the ratchets read: stripped, without its unittest blocks."""
    return without_unittests(strip(_read(path)))


def _blank(s):
    return ''.join('\n' if ch == '\n' else ' ' for ch in s)


def without_unittests(text):
    """`text` (stripped) without its `unittest` blocks."""
    out, i = [], 0
    for m in re.finditer(r'^\s*unittest\b', text, re.M):
        if m.start() < i:
            continue
        out.append(text[i:m.start()])
        i = _block_end(text, m.end())
    out.append(text[i:])
    return ''.join(out)


def _block_end(text, start):
    """Where the brace block that starts at or after `start` ends (past its closing brace)."""
    i = text.find('{', start)
    if i < 0:
        return len(text)
    depth = 0
    for k in range(i, len(text)):
        depth += {'{': 1, '}': -1}.get(text[k], 0)
        if depth == 0:
            return k + 1
    return len(text)


def type_spelling(name, module):
    """A pattern for every spelling of class `name` of module `module` (`dmangos.world.character`)."""
    return r'(?:%s\.|imported!"%s"\.)?%s\b' % (re.escape(module), re.escape(module), re.escape(name))


_ATTRS = r'(?:(?:private|protected|public|package(?:\([\w.]+\))?|static|const|immutable|shared|__gshared|final)\s+)*'


def holders(text, spelling):
    """The names `text` holds the class through: members declared of its type, and locals copying one."""
    names = set(re.findall(r'^[ \t]+' + _ATTRS + spelling + r'\s+(\w+)\s*(?:;|=)', text, re.M))
    while True:
        copies = set(re.findall(r'\b(?:auto|const|' + spelling + r')\s+(\w+)\s*=\s*(' + '|'.join(map(re.escape, names))
                                + r')\s*;', text)) if names else set()
        more = {alias for alias, _ in copies} - names
        if not more:
            return names
        names |= more


def class_members(name, sources=None):
    """The member names of class `name` (its body's own level, and the mixin templates it mixes in), in the source
    tree (or the texts `sources`)."""
    if sources is None:
        sources = [_read(path) for path in glob.glob(os.path.join(SOURCE, '**', '*.d'), recursive=True)]
    texts = {i: strip(text) for i, text in enumerate(sources)}
    for text in texts.values():
        m = re.search(r'^(?:final )?class %s\b' % re.escape(name), text, re.M)
        if m:
            body = _body(text, m.end())
            break
    else:
        raise ValueError('no class ' + name)
    found = _level_names(body)
    mixed = set(re.findall(r'^    mixin (?:imported!"[\w.]+"\.)?(\w+)\b', body, re.M))
    for text in texts.values():
        for m in re.finditer(r'^mixin template (\w+)\b', text, re.M):
            if m.group(1) in mixed:
                found |= _level_names(_body(text, m.end()))
    return found


def _body(text, start):
    i = text.find('{', start)
    return text[i + 1:_block_end(text, start) - 1]


_KEYWORDS = {'if', 'while', 'for', 'foreach', 'switch', 'return', 'with', 'catch', 'assert', 'this', 'delegate',
             'function', 'const', 'immutable', 'shared', 'scope', 'ref', 'auto', 'invariant', 'unittest', 'mixin'}


_TRANSPARENT = re.compile(r'(?:\bstatic\s+if\s*\(.*\)|\bversion\s*\(.*\)|\bdebug(?:\s*\(.*\))?|\belse|'
                          r'\b(?:private|public|protected|package(?:\([\w.]+\))?|static|final|override|@\w+)'
                          r'(?:\s*:)?)\s*$', re.S)


def _level_names(block):
    """The names declared at the block's own level: functions, fields, enum constants and aliases."""
    # Blocks that declare at the level they are in (`static if`, `version`, an attribute block) are seen through;
    # others (function bodies, nested types, initialisers) are skipped.
    flat, stack, since = [], [], 0
    for i, ch in enumerate(block):
        hidden = any(not seen for seen in stack)
        if ch == '{':
            head = block[since:i]
            stack.append(bool(_TRANSPARENT.search(head)))
            since = i + 1
            if not hidden:
                flat.append(';')
            continue
        if ch == '}':
            if stack:
                stack.pop()
            since = i + 1
            if not any(not seen for seen in stack):
                flat.append(';')
            continue
        if ch == ';':
            since = i + 1
        if not hidden:
            flat.append(ch)
    flat = ''.join(flat)
    names = set(re.findall(r'(\w+)\s*(?:\([^()]*(?:\([^()]*\)[^()]*)*\)\s*)?\(', flat))  # functions (templates too)
    names |= set(re.findall(r'(\w+)\s*(?:=[^;]*)?;', flat))  # fields, enum and alias names
    names |= set(re.findall(r'\b(?:enum|alias)\s+(\w+)', flat))
    names |= set(re.findall(r'(\w+)\s*,', flat))  # `int a, b;`
    return {n for n in names if not n[0].isdigit()} - _KEYWORDS


def uses(text, names, members, chained=()):
    """(wiring, others): the members of `members` reached as `<name>.<member>` for a holder name, inside the
    constructors and elsewhere; a `chained` name counts after a dot too (`me.context.groups`)."""
    wiring_spans = []
    for m in re.finditer(r'^\s*this\s*\(', text, re.M):
        wiring_spans.append((m.start(), _block_end(text, m.end())))
    wiring, others = set(), set()
    patterns = []
    if names:
        patterns.append(re.compile(r'(?<![\w.])(?:this\s*\.\s*(?:outer\s*\.\s*)?)?(?:%s)\s*\.\s*(\w+)'
                                   % '|'.join(map(re.escape, sorted(names)))))
    if chained:
        patterns.append(re.compile(r'\b(?:%s)\s*\.\s*(\w+)' % '|'.join(map(re.escape, sorted(chained)))))
    for m in (m for p in patterns for m in p.finditer(text)):
        member = m.group(1)
        if member not in members:
            continue
        inside = any(a <= m.start() < b for a, b in wiring_spans)
        (wiring if inside else others).add(member)
    return wiring, others


def read_record(path):
    """{module: (uses, wiring)} from a record file: `module N a b c | wiring x y`."""
    recorded = {}
    for line in _read(path).split('\n'):
        if not line.strip() or line.startswith('#'):
            continue
        head, _, wired = line.partition('|')
        fields = head.split()
        wired = wired.split()
        recorded[fields[0]] = (set(fields[2:]), set(wired[1:]) if wired[:1] == ['wiring'] else set(wired))
    return recorded


def write_record(path, title, now):
    with open(path, 'w') as f:
        f.write('# %s: only ever lowered. `module N members | wiring members` (tools/harness/deps.py)\n' % title)
        for name, (used, wired) in sorted(now.items()):
            f.write('%s %d %s' % (name, len(used), ' '.join(sorted(used))))
            if wired:
                f.write(' | wiring %s' % ' '.join(sorted(wired)))
            f.write('\n')


def compare(now, recorded, what, advice):
    """Lines for the members used that are not recorded (fail) and recorded ones no longer used (lower the line);
    whether anything differs."""
    worse, better = [], []
    for name in sorted(set(now) | set(recorded)):
        used, wired = now.get(name, (set(), set()))
        was_used, was_wired = recorded.get(name, (set(), set()))
        for kind, a, b in (('', used, was_used), (' at construction', wired, was_wired)):
            if a - b:
                worse.append('%s: uses %s %s%s, not recorded: %s'
                             % (name, what, ', '.join(sorted(a - b)), kind,
                                'record it (--write) if a part is handed it here' if kind else advice))
            if b - a:
                better.append('%s: no longer uses %s %s%s: lower its line (--write)'
                              % (name, what, ', '.join(sorted(b - a)), kind))
    return worse, better
