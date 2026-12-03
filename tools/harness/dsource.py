"""What the harness's lints count of a D file: its production lines (tools/harness/*-lint.py)."""

import re

# A unittest block's first line. By default `unittest` and whatever follows it on the line; with `version_blocks`
# also `version (unittest)`, each alone on its line (with or without the brace).
_UNITTEST = re.compile(r'^\s*unittest\b')
_UNITTEST_OR_VERSION = re.compile(r'^\s*(unittest|version \(unittest\))\s*(\{\s*)?$')


def production_lines(text, version_blocks=False):
    """The text without its unittest blocks (and `version (unittest)` blocks with `version_blocks`) and its comment
    lines (`//`, `*`, `/*` first): what a lint counts. A block ends where its braces balance again."""
    start = _UNITTEST_OR_VERSION if version_blocks else _UNITTEST
    out, depth, inside, started = [], 0, False, False
    for line in text.split('\n'):
        if not inside and start.match(line):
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
