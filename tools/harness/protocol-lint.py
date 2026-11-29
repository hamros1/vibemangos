#!/usr/bin/env python3
"""The packet ratchet (docs/PROTOCOL.md, "The packet rule").

Counts, in each world, script and login-server module outside its unittest blocks, what it does that belongs to the protocol
package (`dmangos.protocol`): the server opcodes it names (`Opcode.SMSG_*`, `Opcode.MSG_*`) and its packet writers
(`ByteWriter`). tools/harness/protocol-uses.txt records each module's count. A module with more than recorded fails;
one with fewer is reported, to lower its line (or drop it at 0). `--write` records the counts as they are. When every
count is 0 the rule is enforced outright.

    tools/harness/protocol-lint.py [--write]
"""
import glob, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.join(HERE, '..', '..')
SOURCE = os.path.join(REPO, 'source', 'dmangos')
RECORD = os.path.join(HERE, 'protocol-uses.txt')
USE = re.compile(r'(?<!@Handles\()\bOpcode\.(?:SMSG|MSG)_\w+|\bByteWriter\b')  # a handler's MSG_ is the client's
EXEMPT = {'world/opcodes.d'}  # the opcode numbers themselves


def body(text):
    """The text without its unittest blocks and comments."""
    out, depth, inside, started = [], 0, False, False
    for line in text.split('\n'):
        if not inside and re.match(r'^\s*(unittest|version \(unittest\))\s*(\{\s*)?$', line):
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


def counts():
    found = {}
    for part in ('world', 'scripts', 'script', 'auth'):
        for path in sorted(glob.glob(os.path.join(SOURCE, part, '*.d'))):
            name = os.path.relpath(path, SOURCE)
            base = os.path.basename(path)
            if name in EXEMPT or base.startswith('real') or 'test' in base:
                continue
            n = len(USE.findall(body(open(path).read())))
            if n:
                found[name] = n
    return found


def main():
    now = counts()
    if '--write' in sys.argv:
        with open(RECORD, 'w') as f:
            f.write('# Server opcodes and packet writers each module may have outside dmangos.protocol '
                    '(tools/harness/protocol-lint.py): only ever lowered.\n')
            for name, n in sorted(now.items()):
                f.write('%s %d\n' % (name, n))
        print('%d modules, %d uses recorded' % (len(now), sum(now.values())))
        return 0
    recorded = {}
    for line in open(RECORD):
        if line.strip() and not line.startswith('#'):
            name, n = line.split()
            recorded[name] = int(n)
    worse = [(name, n, recorded.get(name, 0)) for name, n in now.items() if n > recorded.get(name, 0)]
    better = [(name, now.get(name, 0), n) for name, n in recorded.items() if now.get(name, 0) < n]
    for name, n, was in sorted(worse):
        print('%s: %d server opcodes or packet writers, recorded %d: build the packet in dmangos.protocol instead'
              % (name, n, was))
    for name, n, was in sorted(better):
        print('%s: %d server opcodes or packet writers, recorded %d: lower its line in protocol-uses.txt'
              % (name, n, was))
    print('%d modules write packets themselves, %d uses (recorded %d)'
          % (len(now), sum(now.values()), sum(recorded.values())))
    return 1 if worse or better else 0


if __name__ == '__main__':
    sys.exit(main())
