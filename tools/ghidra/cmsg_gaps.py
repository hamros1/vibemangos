"""Client messages a client sends (each function's first 32-bit put of a constant, by PUT) against the opcodes our
server knows. usage: cmsg_gaps.py CALLS PUT NAMES_H OURS_DUMP"""
import re, sys
calls, put, names_h, ours = sys.argv[1:5]
names = {}
for m in re.finditer(r"\b((?:SMSG|CMSG|MSG)_\w+)\s*=\s*(0x[0-9A-Fa-f]+)", open(names_h).read()):
    names.setdefault(int(m.group(2), 16), m.group(1))
our_values = {int(v, 16) for n, v in re.findall(r"^(\w+) (0x[0-9A-F]+)$", open(ours).read(), re.M)}
first = {}
for line in open(calls):
    caller, at, tgt, rest = (line.rstrip("\n").split(" ", 3) + [""])[:4]
    if tgt != put:
        continue
    ops = re.findall(r"(?:^| )(\d+):(.*?):([IF])([0-9a-f]+)(?= \d+:|$)", rest)
    pushes = sorted((int(n), int(v, 16)) for n, d, k, v in ops if k == "I" and d == "push")
    if pushes and (caller not in first or at < first[caller][0]):
        first[caller] = (at, pushes[0][1])
sent = {}
for caller, (at, op) in first.items():
    if names.get(op, "").startswith(("CMSG_", "MSG_")):
        sent.setdefault(op, at)
print("%d client opcodes sent" % len(sent))
for op in sorted(sent):
    if op not in our_values:
        print("0x%03X %-45s at %s" % (op, names[op], sent[op]))
