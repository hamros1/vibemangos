#!/usr/bin/env python3
"""The layer ratchet (docs/ARCHITECTURE.md, "Layers").

Reads every module's imports (`import a.b : c;`, `import a.b, c.d;`, `imported!"a.b"`; in functions too, not in
comments, strings, unittests or `version (unittest)` parts, which may use a higher layer's test helpers, except in the
protocol and below) and puts each module in a unit: a top-level package of source/dmangos, or a subpackage of
`dmangos.world` (`world.core`, `world.spells`, ...; and the login server's main module). LAYERS orders the units from
the bottom up. An import from a unit to one in a higher layer is a back-edge; tools/harness/layers-uses.txt records
how many there are for each pair of units (`from->to n`). A pair above its record fails, one below lowers its line; a
pair not recorded has none allowed. The layers up to the protocol's have no back-edge at all, whatever the record says.

The run lowers its record itself, and `--write --allow-raise` alone raises one (tools/harness/ratchet.py).

    tools/harness/layers-lint.py [--write [--allow-raise]] [--show]   (--show: every back-edge, by module)
"""
import collections, glob, os, re, sys

from deps import _block_end, strip, without_unittests
import ratchet

HERE = os.path.dirname(os.path.abspath(__file__))
SOURCE = os.path.join(HERE, '..', '..', 'source', 'dmangos')
RECORD = os.path.join(HERE, 'layers-uses.txt')

# From the bottom up; units in one layer may import each other.
LAYERS = [
    ('base', 'bytes hex json log timer metrics clientversion rules plaindata serialization events store frozen crypto dbc '
             'mapfile mpq testrunner grid'),
    ('io', 'net mysql vmap navigation'),
    ('protocol', 'protocol'),
    ('accounts, script API, cluster', 'auth scripting cluster'),
    ('world data', 'world.data'),
    ('world core', 'world.objects world.core'),
    ('world systems', 'world.character world.combat world.creatures world.spells world.social world.instances '
                      'world.events world.vehicles world.gm world.session world.cluster'),
    ('content', 'content'),
    ('programs, tools, tests', 'world.main auth.main loadgen extractor world.tests'),
]
LEVEL = {unit: i for i, (_, units) in enumerate(LAYERS) for unit in units.split()}
CLEAN = LEVEL['protocol']  # this layer and those below: no back-edge, ever

IMPORT = re.compile(r'\bimport\s+([\w.\s,:=]+?)\s*;|imported!"([\w.]+)"')


def unit(module):
    """The unit of module `module` (`dmangos.world.spells.auras` -> `world.spells`)."""
    parts = module.split('.')[1:]
    if len(parts) > 1 and (parts[0] == 'world' or parts[:2] == ['auth', 'main']):
        return '.'.join(parts[:2])
    return parts[0]


def imported(text):
    """The dmangos modules `text` (stripped) imports, once per import."""
    for m in IMPORT.finditer(text):
        names = [m.group(2)] if m.group(2) else m.group(1).split(':')[0].split(',')
        for name in names:
            name = name.split('=')[-1].strip()
            if name.startswith('dmangos.'):
                yield name


TEST_VERSION = re.compile(r'^[ \t]*version\s*\(\s*unittest\s*\)', re.M)


def without_tests(text):
    """`text` (stripped) without its unittests and `version (unittest)` parts (a block, a function, or a declaration)."""
    text = without_unittests(re.sub(r'\)[ \t]*unittest\b', ')\nunittest', text))  # `version (linux) unittest`
    out, i = [], 0
    for m in TEST_VERSION.finditer(text):
        if m.start() < i:
            continue
        out.append(text[i:m.start()])
        brace, semicolon = text.find('{', m.end()), text.find(';', m.end())
        i = _block_end(text, m.end()) if 0 <= brace < semicolon or semicolon < 0 else semicolon + 1
    out.append(text[i:])
    return ''.join(out)


def module_of(path):
    name = os.path.relpath(path, SOURCE)[:-2].replace(os.sep, '.')
    return 'dmangos.' + (name[:-len('.package')] if name.endswith('.package') else name)


def back_edges():
    """{(from unit, to unit): [module, ...]}: each module of a higher layer a unit imports, once, listed by the first
    module importing it (code moving within a unit changes nothing; a new dependency counts)."""
    found = collections.defaultdict(list)
    seen = set()
    for path in sorted(glob.glob(os.path.join(SOURCE, '**', '*.d'), recursive=True)):
        me = unit(module_of(path))
        if me not in LEVEL:
            sys.exit('layers-lint: %s is in no layer: add its unit to LAYERS' % me)
        text = strip(open(path).read())
        for name in imported(text if LEVEL[me] <= CLEAN else without_tests(text)):
            to = unit(name)
            if to not in LEVEL:
                sys.exit('layers-lint: %s imports %s, in no layer: add its unit to LAYERS' % (path, name))
            if LEVEL[to] > LEVEL[me] and (me, name) not in seen:
                seen.add((me, name))
                found[(me, to)].append(os.path.relpath(path, SOURCE))
    return found


def main():
    edges = back_edges()
    now = {'%s->%s' % pair: (len(mods),) for pair, mods in edges.items()}
    recorded = ratchet.read_counts(RECORD)
    write = ratchet.count_writer('# Modules of a higher layer a unit imports, per pair of units (tools/harness/'
                                 'layers-lint.py, docs/ARCHITECTURE.md "Layers"): only ever lowered.')
    bad = ratchet.settle(RECORD, recorded, now, (0,), write)
    for (me, to), mods in sorted(edges.items()):
        key = '%s->%s' % (me, to)
        if len(mods) > recorded.get(key, (0,))[0] or LEVEL[me] <= CLEAN or '--show' in sys.argv:
            for mod, n in sorted(collections.Counter(mods).items()):
                print('%s: %d import(s) of %s, a higher layer than %s' % (mod, n, to, me))
    unclean = [key for key in now if LEVEL[key.split('->')[0]] <= CLEAN]
    if unclean:
        print('layers-lint: %s import upwards; the protocol and the layers below it may not' % ', '.join(unclean))
    print('%d back-edges between %d pairs of units (recorded %d)'
          % (sum(n for n, in now.values()), len(now), sum(n for n, in recorded.values())))
    return 1 if bad or unclean else 0


if __name__ == '__main__':
    sys.exit(main())
