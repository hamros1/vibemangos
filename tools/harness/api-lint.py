#!/usr/bin/env python3
"""The script API freeze (docs/SCRIPTING.md, "The API is frozen").

Scripts (dmangos.content, and any later expansion's) build on dmangos.scripting alone. This records its public
surface, as the compiler describes it (`dmd -X`: every public declaration's kind, type and default arguments, enum
members' values), in tools/harness/script-api.txt. What a declaration mixes in, and what an interface takes from its
bases, is read as its own. A recorded declaration that is gone or changed fails: a change
that can break a script is made on purpose, by recording it (`--write`) with the scripts it breaks fixed. A new
declaration fails too, until recorded: it breaks nothing, but once recorded it is kept like the rest.

    tools/harness/api-lint.py [--write]
"""
import glob, json, os, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, '..', '..'))
RECORD = os.path.join(HERE, 'script-api.txt')
SKIP = {'testscripts.d'}  # the framework's own test scripts


def surface():
    modules = sorted(f for f in glob.glob(os.path.join(REPO, 'source', 'dmangos', 'scripting', '*.d'))
                     if os.path.basename(f) not in SKIP)
    with tempfile.TemporaryDirectory() as tmp:
        out = os.path.join(tmp, 'api.json')
        run = subprocess.run(['dmd', '-o-', '-X', '-Xf=' + out, '-version=Have_dmangos', '-Isource'] + modules,
                             cwd=REPO, capture_output=True, text=True)
        if run.returncode != 0:
            sys.exit('api-lint: the scripting package does not compile:\n' + run.stderr[-2000:])
        described = json.load(open(out))
    lines = set()
    interfaces = {}  # by full name

    def find(members, path):
        for m in members:
            if m.get('kind') == 'interface':
                interfaces[path + '.' + m['name']] = m
            find(m.get('members', []), path + '.' + m.get('name', ''))

    for module in described:
        find(module.get('members', []), module['name'])

    def walk(members, path):
        for m in members:
            if m.get('kind') == 'mixin':
                walk(m.get('members', []), path)
                continue
            if m.get('protection', 'public') in ('private', 'package') or m.get('kind') in ('import', 'static import'):
                continue
            name = m.get('name', '')
            if not name or name.startswith('__'):
                continue
            here = path + '.' + name
            sig = [m['kind']]
            if 'deco' in m:
                sig.append(m['deco'])
            elif 'originalType' in m:
                sig.append(m['originalType'])
            if 'value' in m:
                sig.append('= ' + str(m['value']))
            for p in m.get('parameters', []):
                part = '%s:%s' % (p.get('name', ''), p.get('deco', p.get('type', p.get('kind', ''))))
                if 'default' in p:
                    part += '=' + str(p['default'])
                sig.append(part)
            if 'base' in m:
                sig.append(': ' + m['base'])
            if m.get('interfaces'):
                sig.append(': ' + ', '.join(m['interfaces']))
            lines.add('%s %s' % (here, ' '.join(sig)))
            walk(m.get('members', []), here)
            if m['kind'] == 'interface':
                for base in m.get('interfaces', []):
                    walk(interfaces.get(base, {}).get('members', []), here)

    for module in described:
        walk(module.get('members', []), module['name'])
    return lines


def main():
    now = surface()
    if '--write' in sys.argv:
        with open(RECORD, 'w') as f:
            f.write('# The script API\'s public surface (tools/harness/api-lint.py): a line gone or changed breaks scripts.\n')
            for line in sorted(now):
                f.write(line + '\n')
        print('%d declarations of the script API recorded' % len(now))
        return 0
    recorded = {l.rstrip('\n') for l in open(RECORD) if l.strip() and not l.startswith('#')}
    gone = sorted(recorded - now)
    new = sorted(now - recorded)
    for line in gone:
        print('gone or changed: ' + line)
    for line in new:
        print('new: ' + line)
    print('the script API: %d declarations (recorded %d; %d gone or changed, %d new)' % (len(now), len(recorded), len(gone), len(new)))
    if gone:
        print('a change that can break scripts: if it is meant, fix the scripts and record it (tools/harness/api-lint.py --write)')
    elif new:
        print('new declarations: record them (tools/harness/api-lint.py --write)')
    return 1 if gone or new else 0


if __name__ == '__main__':
    sys.exit(main())
