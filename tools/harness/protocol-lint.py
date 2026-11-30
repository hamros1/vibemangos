#!/usr/bin/env python3
"""The packet ratchet (docs/PROTOCOL.md, "The packet rule").

Counts, in each world, script and login-server module outside its tests, two things:

- the server opcodes it sends (`Opcode.SMSG_*`, `Opcode.MSG_*` named, not compared: `== Opcode.X`, `!= Opcode.X`,
  `case Opcode.X:` test what came, a client's `MSG_*` included). These belong to the protocol package
  (`dmangos.protocol`): none is allowed (the packet rule, docs/PROTOCOL.md).
- its handlers that take a `ByteReader` (the game's): a client's packet is read into a request struct of the
  protocol package by the dispatcher. None is allowed.
- its `ByteWriter`s: a packet built by hand, or (most of those left) state serialized for a handoff or a
  checkpoint, which goes to typed structs with the persistence work. tools/harness/protocol-uses.txt records each
  module's count; a module with more fails, one with fewer lowers its line.

`--write` records the writers as they are.

    tools/harness/protocol-lint.py [--write]
"""
import glob, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.join(HERE, '..', '..')
SOURCE = os.path.join(REPO, 'source', 'dmangos')
RECORD = os.path.join(HERE, 'protocol-uses.txt')
OPCODE = re.compile(r'(?<!@Handles\()(?<!== )(?<!!= )(?<!case )\bOpcode\.(?:SMSG|MSG)_\w+')  # a handler's or a test's is the client's
WRITER = re.compile(r'\bByteWriter\b')
RAW_HANDLER = re.compile(r'void handle\w+\(ref ByteReader\b')  # a game handler reading its packet by hand
USE = re.compile(OPCODE.pattern + '|' + WRITER.pattern)
EXEMPT = {'world/session/opcodes.d'}  # the opcode numbers themselves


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
    for part in ('world', 'content', 'scripting', 'scripts', 'script', 'auth'):
        for path in sorted(glob.glob(os.path.join(SOURCE, part, '**', '*.d'), recursive=True)):
            name = os.path.relpath(path, SOURCE)
            base = os.path.basename(path)
            if name in EXEMPT or base.startswith('real') or 'test' in base:
                continue
            text = body(open(path).read())
            raw = len(RAW_HANDLER.findall(text)) if part != 'auth' else 0  # the login server's own protocol
            found[name] = (len(OPCODE.findall(text)), len(WRITER.findall(text)), raw)
    return found


def main():
    now = counts()
    sent = {name: n[0] for name, n in now.items() if n[0]}
    writers = {name: n[1] for name, n in now.items() if n[1]}
    for name, n in sorted(sent.items()):
        print('%s: sends %d server opcode(s) itself: build the packet in dmangos.protocol' % (name, n))
    raw = {name: n[2] for name, n in now.items() if n[2]}
    for name, n in sorted(raw.items()):
        print('%s: %d handler(s) read their packet from a ByteReader: take a request struct of dmangos.protocol'
              % (name, n))
    sent.update(raw)
    if '--write' in sys.argv:
        with open(RECORD, 'w') as f:
            f.write('# Packet writers (ByteWriter) each module may have outside dmangos.protocol '
                    '(tools/harness/protocol-lint.py): only ever lowered.\n')
            for name, n in sorted(writers.items()):
                f.write('%s %d\n' % (name, n))
        print('%d modules, %d writers recorded' % (len(writers), sum(writers.values())))
        return 1 if sent else 0
    recorded = {}
    for line in open(RECORD):
        if line.strip() and not line.startswith('#'):
            name, n = line.split()
            recorded[name] = int(n)
    worse = [(name, n, recorded.get(name, 0)) for name, n in writers.items() if n > recorded.get(name, 0)]
    better = [(name, writers.get(name, 0), n) for name, n in recorded.items() if writers.get(name, 0) < n]
    for name, n, was in sorted(worse):
        print('%s: %d packet writers, recorded %d: build the packet in dmangos.protocol (or the state as a typed struct)'
              % (name, n, was))
    for name, n, was in sorted(better):
        print('%s: %d packet writers, recorded %d: lower its line in protocol-uses.txt' % (name, n, was))
    print('%d modules send opcodes themselves (none allowed); %d modules write bytes, %d writers (recorded %d)'
          % (len(sent), len(writers), sum(writers.values()), sum(recorded.values())))
    return 1 if sent or worse or better else 0


if __name__ == '__main__':
    sys.exit(main())
