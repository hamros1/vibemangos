"""Server messages a client registers handlers for, against the opcodes our server knows.

usage: opcode_gaps.py CALLS NAMES_H OPCODES_D [--target ADDR]
CALLS: DumpCallArgs.java's output; NAMES_H: a core's Opcodes.h (names only); OPCODES_D: our opcodes.d."""
import collections, re, sys

calls, names_h, ours_d = sys.argv[1:4]
target = sys.argv[sys.argv.index("--target") + 1] if "--target" in sys.argv else None
names = {}
for m in re.finditer(r"\b((?:SMSG|CMSG|MSG)_\w+)\s*=\s*(0x[0-9A-Fa-f]+)", open(names_h).read()):
    names.setdefault(int(m.group(2), 16), m.group(1))
# OPCODES_D: our opcodes.d (names), or a "NAME 0xVALUE" dump of this build's (values: a name of ours may differ)
text = open(ours_d).read()
ours = set(re.findall(r"^\s*((?:SMSG|CMSG|MSG)_\w+)\s*=", text, re.M))
our_values = {int(v, 16): n for n, v in re.findall(r"^(\w+) (0x[0-9A-F]+)$", text, re.M)}
ours |= set(our_values.values())

sites = collections.defaultdict(list)
for line in open(calls):
    caller, at, tgt, rest = (line.rstrip("\n").split(" ", 3) + [""])[:4]
    ops = re.findall(r"(?:^| )(\d+):(.*?):([IF])([0-9a-f]+)(?= \d+:|$)", rest)
    imms = [(int(n), dest, int(v, 16)) for n, dest, kind, v in ops if kind == "I"]
    funcs = [(int(n), dest, v) for n, dest, kind, v in ops if kind == "F"]
    if imms and funcs:
        sites[tgt].append((at, imms, funcs))
if target is None:
    for tgt, s in sorted(sites.items(), key=lambda kv: -len(kv[1]))[:8]:
        print(tgt, len(s), s[0])
    sys.exit()
handled = {}
for at, imms, funcs in sites[target]:
    # the opcode: the nearest small constant to the call; the handler: the nearest function address
    regs = [i for i in imms if i[1] == "ecx"] or imms  # (1.12's and 2.4.3's are fastcall: the opcode in ecx)
    handled[min(regs)[2]] = (min(funcs)[2], at)
print("%d opcodes with a handler" % len(handled))
for op in sorted(handled):
    name = names.get(op, "?")
    if name not in ours and op not in our_values:
        print("0x%03X %-45s handler %s (registered at %s)" % (op, name, *handled[op]))
