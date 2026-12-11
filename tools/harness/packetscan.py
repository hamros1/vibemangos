#!/usr/bin/env python3
"""Looks through a play session's packet logs (a realm's `packet_log` directory: `time OPCODE hex`, the client's
packets marked `<`) for what a player sees go wrong without saying so: a blow or spell evaded or met with
immunity, a spell that landed for no damage, a cast the server refused, a creature that went home mid-fight.

    tools/harness/packetscan.py LOG_OR_DIR... [--all]

Prints each odd event (`file time: what`) and a count of each kind; `--all` also counts the ordinary outcomes, to
see the rates (dodges, misses, resists). The 1.12 layouts (docs/PROTOCOL.md); a 2.4.3 or 3.3.5a log is not read.
"""

import argparse
import collections
import os
import re
import struct
import sys

VICTIM_STATES = {0: "unaffected", 1: "normal", 2: "dodge", 3: "parry", 4: "interrupt", 5: "blocks", 6: "evades",
                 7: "is immune", 8: "deflects"}
SPELL_MISSES = {0: "none", 1: "miss", 2: "resist", 3: "dodge", 4: "parry", 5: "block", 6: "evade", 7: "immune",
                8: "immune", 9: "deflect", 10: "absorb", 11: "reflect"}
ODD_VICTIM = {"evades", "is immune", "deflects"}
HIT_MISS, HIT_CRIT = 0x10, 0x80  # 1.12's HITINFO_MISS, HITINFO_CRITICALHIT
ODD_MISS = {"evade", "immune", "deflect"}
# SMSG_CAST_RESULT's reasons a player does not cause by playing (the server's `SpellCastResult`, its 1.12 values):
# the rest (not ready, interrupted, out of range, no mana) are play.
ODD_CAST = {"badImplicitTargets", "badTargets", "casterAuraState", "error", "immune", "targetAuraState", "unknown",
            "spellUnavailable", "notKnown", "noComboPoints", "equippedItemClass", "reagents", "notShapeshift"}


def cast_results():
    """1.12's SpellCastResult names by value, from `dmangos.world.spells.casting`."""
    text = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "source", "dmangos", "world",
                             "spells", "casting.d")).read()
    body = text[text.index("enum SpellCastResult"):]
    body = body[:body.index("\n}")]
    return {int(value, 16): name for name, value in re.findall(r"(\w+) = [^,]*?: (0x[0-9A-Fa-f]+),", body)}


class Reader:
    def __init__(self, data):
        self.data, self.at = data, 0

    def u8(self):
        self.at += 1
        return self.data[self.at - 1]

    def u16(self):
        self.at += 2
        return struct.unpack_from("<H", self.data, self.at - 2)[0]

    def u32(self):
        self.at += 4
        return struct.unpack_from("<I", self.data, self.at - 4)[0]

    def f32(self):
        self.at += 4
        return struct.unpack_from("<f", self.data, self.at - 4)[0]

    def u64(self):
        self.at += 8
        return struct.unpack_from("<Q", self.data, self.at - 8)[0]

    def packed(self):
        mask, guid = self.u8(), 0
        for i in range(8):
            if mask & (1 << i):
                guid |= self.u8() << (8 * i)
        return guid


def who(guid):
    """A guid as the eye reads it: a creature's entry and counter, a player's counter."""
    high = guid >> 48
    if high in (0xF130, 0xF140):  # unit, pet
        return "creature %d (%d)" % ((guid >> 24) & 0xFFFFFF, guid & 0xFFFFFF)
    return "player %d" % (guid & 0xFFFFFFFF) if high == 0 else "0x%x" % guid


def scan(path, counts, show_all):
    me = None
    for line in open(path, errors="replace"):
        parts = line.split()
        if len(parts) < 2:
            continue
        stamp, opcode = parts[0], parts[1]
        data = bytes.fromhex(parts[2]) if len(parts) > 2 else b""
        r = Reader(data)
        where = "%s %s" % (os.path.basename(path), stamp)
        try:
            if opcode == "SMSG_LOGIN_VERIFY_WORLD":
                me = None
            elif opcode == "SMSG_ATTACKERSTATEUPDATE":
                info = r.u32()
                attacker, victim = r.packed(), r.packed()
                damage = r.u32()
                for _ in range(r.u8()):
                    r.u32(), r.f32(), r.u32(), r.u32(), r.u32()
                state = VICTIM_STATES.get(r.u32(), "?")
                counts["swing " + state] += 1
                if who(attacker).startswith("creature") and who(victim).startswith("player"):
                    counts["at players"] += 1
                    counts["at players crit"] += bool(info & HIT_CRIT)
                    counts["at players avoided"] += bool(info & HIT_MISS) or state in ("dodge", "parry", "blocks")
                if state in ODD_VICTIM:
                    print("%s: %s's swing at %s: %s" % (where, who(attacker), who(victim), state))
            elif opcode == "SMSG_SPELL_GO":
                r.packed()
                caster = r.packed()
                spell = r.u32()
                r.u16()
                for _ in range(r.u8()):
                    r.u64()
                for _ in range(r.u8()):
                    target, reason = r.u64(), SPELL_MISSES.get(r.u8(), "?")
                    counts["spell " + reason] += 1
                    if reason in ODD_MISS:
                        print("%s: %s's spell %d at %s: %s" % (where, who(caster), spell, who(target), reason))
            elif opcode == "SMSG_SPELLLOGMISS":
                spell, caster = r.u32(), r.u64()
                r.u8()
                for _ in range(r.u32()):
                    target, reason = r.u64(), SPELL_MISSES.get(r.u8(), "?")
                    counts["spell " + reason] += 1
                    if reason in ODD_MISS:
                        print("%s: %s's spell %d at %s: %s" % (where, who(caster), spell, who(target), reason))
            elif opcode == "SMSG_SPELLNONMELEEDAMAGELOG":
                target, caster = r.packed(), r.packed()
                spell, damage = r.u32(), r.u32()
                counts["spell damage"] += 1
                if damage == 0:
                    counts["spell damage 0"] += 1
                    print("%s: %s's spell %d at %s: 0 damage" % (where, who(caster), spell, who(target)))
            elif opcode == "SMSG_CAST_RESULT":
                spell, status = r.u32(), r.u8()
                if status:
                    name = CAST_RESULTS.get(r.u8(), "?")
                    counts["cast " + name] += 1
                    if name in ODD_CAST or name == "?":
                        counts["cast refused oddly"] += 1
                        print("%s: cast of %d refused: %s" % (where, spell, name))
        except (IndexError, struct.error):
            counts["unreadable " + opcode] += 1


CAST_RESULTS = cast_results()


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("paths", nargs="+")
    parser.add_argument("--all", action="store_true")
    args = parser.parse_args()
    counts = collections.Counter()
    for path in args.paths:
        files = sorted(os.path.join(path, f) for f in os.listdir(path)) if os.path.isdir(path) else [path]
        for f in files:
            scan(f, counts, args.all)
    odd = {k: v for k, v in counts.items() if any(w in k for w in ("evade", "immune", "deflect", " 0", "unreadable",
                                                                   "oddly"))}
    swings = counts["at players"]
    if swings >= 100:  # a level-matched mob crits about 5% and is avoided (missed, dodged) some 10%: far off, a skill
        crit, avoided = counts["at players crit"] / swings, counts["at players avoided"] / swings  # or rule is wrong
        if crit > 0.12 or avoided == 0:
            odd["swings at players: %d%% crits, %d%% avoided (a defense skill or chance gone wrong?)" % (
                crit * 100, avoided * 100)] = swings
    shown = counts if args.all else odd
    print("; ".join("%s %d" % kv for kv in sorted(shown.items())) or "nothing odd")


if __name__ == "__main__":
    sys.exit(main())
