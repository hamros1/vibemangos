#!/usr/bin/env python3
"""Checks the Forever client patch against what the 1.12 client and our server can read, so a field the conversion
got wrong fails the build instead of a player's evening (the mage's: a modern flag bit greying Ice Lance out, the
talents of a tab not in one run, Frost Nova's root with no radius, new spells with no visual, a buff hidden, base
levels zeroed).

    tools/forever/validate.py OUT_DIR ONE_TWELVE_DBC [--known FILE]

OUT_DIR is `patch.py`'s (its patch/DBFilesClient, forever-ids.csv, spell-masks.csv); ONE_TWELVE_DBC 1.12's own
tables, the reference. Each finding is a line `check spell detail`; those in FILE (tools/forever/validate-known.txt
by default: findings looked at and meant, each with why) are let through. Exits 1 on any other. With --forever (every
check run), a known line nothing is found for any more is named, to be taken out, and fails: the list only shrinks.

The checks:
- ids: every spell id in 16 bits (1.12's packets name a spell so in places).
- client: each target, school, power, damage class, dispel, prevention and mechanic of the client's record is one
  1.12's spells use (its mechanics: SpellMechanic.dbc's): the client aims a spell by its targets.
- server: each effect, aura and target of the server's record (`worlddb.server_records`: the patch's with the
  overrides) is one 1.12's spells use or one the server's `dmangos.world.spells.ids` names.
- flags: the attribute and interrupt words carry no bit 1.12's spells never set (a modern bit has another meaning
  there: AttributesEx2 0x100 greyed Ice Lance out).
- refs: each index into another table names a row of it (duration, range, cast time, radius, icon, visual, spell
  focus, stances), each triggered spell exists.
- radius: an effect aimed at an area has a radius (Frost Nova's root reached nobody without one).
- zeroed: a field the 1.12 engine reads that 1.12's record of the spell sets is not zero in ours (base level, spell
  level, range, cast time, visual, icon, an effect's radius) unless the effect itself went.
- visual: a new spell a player casts (taught, or a talent's) has a visual.
- talents: each tab's talents one run of records (the client's talent frame restarts at a tab change: 0x4F2C00), each
  rank a spell, each tab 1.12's.
- shown: a buff a talent or a server rule grants, timed and with an aura, is not hidden from the buff bar (0x80:
  Fingers of Frost's).
- rules: each spell id the server's Forever rules name (`foreverrules.d` and a class's `forever<class>.d`, Forever's
  ids past 65535) is in the id map, and each 1.12 id they name is a spell of the patch.

With `--forever DB2_DIR` (Forever's export, `patch.py`'s first argument; Era's beside it as era-*), two more, of
what Forever's client does that ours cannot:
- buffs: no Forever spell the patch leaves out has a buff text that names a spell of the patch (Lone Wolf's
  "Damage increased by $415370m1% while you have no pet": a buff Forever's server puts on, which ours did not).
- rule: a Forever talent whose effects only a server rule makes work (a dummy aura, 4; 333; a dummy effect, 3) is
  named by a rule: in foreverrules.d, a forever<class>.d or tools/forever/*.py, by its Forever id or the patch's.
  (332, an override, the server reads as data: SpellData.overrides.)
- override: each override (332) of a spell of the patch names spells the patch or 1.12 has, the replaced one and
  its replacement: the server drops an override whose spells are not both there.
- effects: a new spell of the patch has no effect past its third but an override (a 1.12 record has room for
  three; overrides.csv carries the overrides): Mutilate's fourth, its damage against the poisoned, went.
"""

import argparse
import csv
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import spells as S  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
I = S.INDEX

DOMAIN_FIELDS = ["School", "PowerType", "DmgClass", "Dispel", "Mechanic", "PreventionType"] + [
    "%s%d" % (f, n) for f in ("Effect", "EffectApplyAuraName", "EffectImplicitTargetA", "EffectImplicitTargetB",
                              "EffectMechanic") for n in range(3)]
FLAG_FIELDS = ["Attributes%d" % n for n in range(5)] + ["InterruptFlags", "AuraInterruptFlags",
                                                        "ChannelInterruptFlags", "Stances", "StancesNot"]
# The effects that aim at an area of these targets have a radius (1.12's own: radius 0 on under 2% of them).
AREA_TARGETS = {7, 8, 15, 16, 20, 24, 28, 30}
# The fields 1.12's engine reads that a modern record may leave 0.
KEEP_SET = ["BaseLevel", "SpellLevel", "RangeIndex", "CastingTimeIndex", "SpellVisual", "SpellIconID"]
TRIGGER_EFFECTS = {64}                   # SPELL_EFFECT_TRIGGER_SPELL
TRIGGER_AURAS = {23, 42, 231}            # periodic trigger, proc trigger, proc trigger with value
HIDDEN_CLIENTSIDE, PASSIVE = 0x80, 0x40
INFINITE_DURATION = 21


def server_ids():
    """The effect, aura and target ids `dmangos.world.spells.ids` names."""
    text = open(os.path.join(ROOT, "source", "dmangos", "world", "spells", "ids.d")).read()

    def enum(name):
        body = text[text.index("enum %s" % name):]
        # (a member named only by its number, `n299`, is a placeholder the enum's run needs: the server reads none)
        members = re.findall(r"(\w+) = (\d+)", body[:body.index("\n}")])
        return {int(v) for k, v in members if not re.fullmatch(r"n\d+", k)}
    return {"Effect": enum("SpellEffect"), "EffectApplyAuraName": enum("AuraType"),
            "EffectImplicitTargetA": enum("ImplicitTarget"), "EffectImplicitTargetB": enum("ImplicitTarget")}


def rule_modules():
    """The server's Forever rules: foreverrules.d, and a module per class (foreverpriest.d, ...)."""
    spells = os.path.join(ROOT, "source", "dmangos", "world", "spells")
    return [os.path.join(spells, f) for f in sorted(os.listdir(spells)) if f.startswith("forever") and f.endswith(".d")]


def rule_ids():
    """The spell ids the Forever rules' constants name (`enum uint`s; a spell id is written with digit separators,
    `16_459`, other numbers without): (Forever's, past 65535; 1.12's or the patch's, below)."""
    text = "".join(open(f).read() for f in rule_modules())
    big, small = set(), set()
    for m in re.finditer(r"enum uint(?:\[\d*\])? [^;]+;", text):
        for number in re.findall(r"\b\d{1,3}(?:_\d{3})+\b", m.group(0)):
            value = int(number.replace("_", ""))
            (big if value > 0xFFFF else small).add(value)
    return big, small


def same_kind(f, g):
    """Whether fields `f` and `g` take the same values: an effect's in any of its three, a target as A or B."""
    kind = lambda x: re.sub(r"(Target)[AB]", r"\1", x.rstrip("012"))  # noqa: E731
    return kind(f) == kind(g)


class Findings:
    def __init__(self, known):
        self.lines, self.known = [], known

    def add(self, check, spell, detail):
        self.lines.append("%s %d %s" % (check, spell, detail))

    def report(self, every_check):
        fresh = [l for l in self.lines if " ".join(l.split()[:2]) not in self.known]
        # (a known line nothing found any more: its spell was built; with every check run, named, to take it out)
        found = {" ".join(l.split()[:2]) for l in self.lines}
        gone = sorted(self.known - found) if every_check else []
        for key in gone:
            print("passes now, take it out of the known list: %s" % key)
        counts = {}
        for line in fresh:
            counts[line.split()[0]] = counts.get(line.split()[0], 0) + 1
        for line in fresh:
            print(line)
        print("validate: %d findings (%s), %d known" % (len(fresh), ", ".join(
            "%s %d" % kv for kv in sorted(counts.items())) or "none", len(self.lines) - len(fresh)))
        return 1 if fresh or gone else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("out_dir")
    parser.add_argument("dbc_dir")
    parser.add_argument("--forever", help="Forever's db2 export (its Spell, SpellName, SpellEffect csv files)")
    parser.add_argument("--known", default=os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                                         "validate-known.txt"))
    args = parser.parse_args()
    known = set()
    if os.path.exists(args.known):
        for line in open(args.known):
            if line.strip() and not line.startswith("#"):
                known.add(" ".join(line.split()[:2]))
    found = Findings(known)
    patched_dir = os.path.join(args.out_dir, "patch", "DBFilesClient")

    def table(name):
        own = os.path.join(patched_dir, name + ".dbc")
        return S.Dbc(own if os.path.exists(own) else os.path.join(args.dbc_dir, name + ".dbc"))

    patch, base = S.Dbc(os.path.join(patched_dir, "Spell.dbc")), S.Dbc(os.path.join(args.dbc_dir, "Spell.dbc"))
    old = {r[0]: r for r in base.records}
    by_id = {r[0]: r for r in patch.records}
    name = lambda r: patch.text(r[I["Name0"]])  # noqa: E731

    # ids, domain, flags
    domain = {f: {r[I[g]] for r in base.records for g in DOMAIN_FIELDS if same_kind(f, g)} for f in DOMAIN_FIELDS}
    mechanics = {0} | {r[0] for r in S.Dbc(os.path.join(args.dbc_dir, "SpellMechanic.dbc")).records}
    for f in DOMAIN_FIELDS:
        if "Mechanic" in f:
            domain[f] = mechanics
    serverside = server_ids()
    flags = {f: 0 for f in FLAG_FIELDS}
    for r in base.records:
        for f in FLAG_FIELDS:
            flags[f] |= r[I[f]]
    for r in patch.records:
        if r[0] > 0xFFFF:
            found.add("ids", r[0], name(r))
        for f in DOMAIN_FIELDS:  # the client's: it aims a spell by its targets, so only its own will do
            v = r[I[f]]
            if v not in domain[f] and (f.rstrip("012") not in serverside or "Target" in f):
                found.add("client", r[0], "%s %s=%d" % (name(r), f, v))
    import worlddb
    for _, r in worlddb.server_records(args.dbc_dir, patched_dir)[3]:
        for f in DOMAIN_FIELDS:  # the server's (its overrides: ground areas as 1.12's, kept effects, value procs)
            kind = f.rstrip("012")
            v = r[I[f]]
            if kind in serverside and v not in domain[f] and v not in serverside[kind]:
                found.add("server", r[0], "%s %s=%d" % (name(r), f, v))
        for f in FLAG_FIELDS:
            extra = r[I[f]] & ~flags[f]
            if extra:
                found.add("flags", r[0], "%s %s 0x%x" % (name(r), f, extra))

    # refs
    refs = {"DurationIndex": table("SpellDuration"), "RangeIndex": table("SpellRange"),
            "CastingTimeIndex": table("SpellCastTimes"), "SpellIconID": table("SpellIcon"),
            "ActiveIconID": table("SpellIcon"), "SpellVisual": table("SpellVisual"),
            "RequiresSpellFocus": table("SpellFocusObject")}
    rows = {f: {r[0] for r in t.records} for f, t in refs.items()}
    radii = {r[0] for r in table("SpellRadius").records}
    for r in patch.records:
        for f, ids in rows.items():
            if r[I[f]] and r[I[f]] not in ids:
                found.add("refs", r[0], "%s %s=%d" % (name(r), f, r[I[f]]))
        for n in range(3):
            if not r[I["Effect%d" % n]]:
                continue
            radius = r[I["EffectRadiusIndex%d" % n]]
            if radius and radius not in radii:
                found.add("refs", r[0], "%s EffectRadiusIndex%d=%d" % (name(r), n, radius))
            trigger = r[I["EffectTriggerSpell%d" % n]]
            if trigger and (r[I["Effect%d" % n]] in TRIGGER_EFFECTS or r[I["EffectApplyAuraName%d" % n]]
                            in TRIGGER_AURAS) and trigger not in by_id:
                found.add("refs", r[0], "%s EffectTriggerSpell%d=%d" % (name(r), n, trigger))
            # radius
            targets = {r[I["EffectImplicitTargetA%d" % n]], r[I["EffectImplicitTargetB%d" % n]]}
            if not radius and targets & AREA_TARGETS and not (r[0] in old and not old[r[0]][I[
                    "EffectRadiusIndex%d" % n]] and old[r[0]][I["Effect%d" % n]]):
                found.add("radius", r[0], "%s effect %d" % (name(r), n))

    # zeroed
    for r in patch.records:
        o = old.get(r[0])
        if o is None:
            continue
        for f in KEEP_SET:
            if o[I[f]] and not r[I[f]]:
                found.add("zeroed", r[0], "%s %s (1.12: %d)" % (name(r), f, o[I[f]]))
        for n in range(3):
            f = "EffectRadiusIndex%d" % n
            if o[I[f]] and not r[I[f]] and r[I["Effect%d" % n]]:
                found.add("zeroed", r[0], "%s %s (1.12: %d)" % (name(r), f, o[I[f]]))

    # visual
    taught = {r[2] for r in table("SkillLineAbility").records}
    talents = table("Talent")
    talent_spells = {s for t in talents.records for s in t[4:13] if s}
    for r in patch.records:
        if (r[0] not in old and not r[I["SpellVisual"]] and not r[I["Attributes0"]] & PASSIVE
                and (r[0] in taught or r[0] in talent_spells)
                and not any(r[I["Effect%d" % n]] == 36 for n in range(3))):  # (a trainer's teaching spell)
            found.add("visual", r[0], name(r))

    # talents
    tabs = {r[0] for r in S.Dbc(os.path.join(args.dbc_dir, "TalentTab.dbc")).records}
    seen, last = set(), None
    for t in talents.records:
        if t[1] != last:
            if t[1] in seen:
                found.add("talents", t[0], "tab %d's talents not in one run" % t[1])
            seen.add(t[1])
            last = t[1]
        if t[1] not in tabs:
            found.add("talents", t[0], "tab %d unknown" % t[1])
        for s in t[4:13]:
            if s and s not in by_id:
                found.add("talents", t[0], "rank spell %d missing" % s)

    # shown: the buffs talents trigger and the rules grant
    big, small = rule_ids()
    ids_map = {}
    for row in csv.reader(open(os.path.join(args.out_dir, "forever-ids.csv"))):
        if row and row[0].isdigit():
            ids_map[int(row[0])] = int(row[1])
    granted = {ids_map[i] for i in big if i in ids_map} | (small & set(by_id))
    for s in talent_spells:
        r = by_id.get(s)
        if r:
            granted |= {r[I["EffectTriggerSpell%d" % n]] for n in range(3) if r[I["EffectTriggerSpell%d" % n]]}
    for s in sorted(granted):
        r = by_id.get(s)
        if (r is not None and r[I["Attributes0"]] & HIDDEN_CLIENTSIDE and not r[I["Attributes0"]] & PASSIVE
                and r[I["DurationIndex"]] not in (0, INFINITE_DURATION)
                and any(r[I["EffectApplyAuraName%d" % n]] for n in range(3))
                and not (s in old and old[s][I["Attributes0"]] & HIDDEN_CLIENTSIDE)):
            found.add("shown", s, "%s hidden" % name(r))

    if args.forever:
        # (the talents, and the new spells the trainers teach: Seal of Fury's dummy is its own)
        forever_checks(found, args.forever, ids_map, talent_spells | {s for s in taught if s not in old})

    # rules
    for i in sorted(big):
        if i not in ids_map:
            found.add("rules", i, "Forever id not in forever-ids.csv")
    for i in sorted(small):
        if i not in by_id:
            found.add("rules", i, "no such spell in the patch")
    return found.report(every_check=bool(args.forever))


DUMMY_AURAS, DUMMY_EFFECT, APPLY_AURA, OVERRIDE = {4, 333}, 3, 6, 332  # (332: SpellData.overrides)


def forever_checks(found, forever_dir, ids_map, talent_spells):
    """The buffs and rule checks: what of Forever's the patch's records leave to its server (see the module's)."""
    def rows(table, folder=forever_dir):
        return csv.DictReader(open(os.path.join(folder, table + ".csv"), newline=""))

    era_dir = [os.path.join(os.path.dirname(forever_dir.rstrip("/")), d) for d in
               sorted(os.listdir(os.path.dirname(forever_dir.rstrip("/")))) if d.startswith("era-")]
    era = {int(r["ID"]) for r in rows("SpellName", era_dir[0])} if era_dir else set()
    names = {int(r["ID"]): r["Name_lang"] for r in rows("SpellName")}
    texts = {int(r["ID"]): (r["Description_lang"], r["AuraDescription_lang"]) for r in rows("Spell")}
    effects = {}
    for r in rows("SpellEffect"):
        effects.setdefault(int(r["SpellID"]), []).append(
            (int(r["Effect"]), int(r["EffectAura"]), int(r["EffectTriggerSpell"] or 0)))
    patched = set(ids_map)
    reference = re.compile(r"\$(?:@spell\w+)?(\d{4,7})")
    for spell, (desc, aura) in sorted(texts.items()):
        if spell in patched or spell in era or not aura:
            continue
        named = sorted({int(x) for x in reference.findall(desc + " " + aura)} & patched)
        if named:
            found.add("buffs", spell, "%s not in the patch; its buff text names %s" % (
                names.get(spell, "?"), ", ".join("%d %s" % (n, names.get(n, "?")) for n in named)))
    effect_rows = {}
    for r in rows("SpellEffect"):
        spell = int(r["SpellID"])
        if (spell in patched and spell not in era and r["DifficultyID"] == "0" and int(r["EffectIndex"]) >= 3
                and (r["Effect"], r["EffectAura"]) != (str(APPLY_AURA), str(OVERRIDE))):
            found.add("effects", spell, "%s: effect %s (%s, aura %s, %s) past the third, lost" % (
                names.get(spell, "?"), r["EffectIndex"], r["Effect"], r["EffectAura"], r["EffectBasePointsF"]))
        if r["Effect"] == str(APPLY_AURA) and r["EffectAura"] == str(OVERRIDE):
            effect_rows.setdefault(int(r["SpellID"]), []).append(
                (int(r["EffectMiscValue_0"]), int(float(r["EffectBasePointsF"]))))
    for spell in sorted(set(effect_rows) & patched):
        for replaced, replacement in effect_rows[spell]:
            lacking = [s for s in (replaced, replacement) if s not in patched and s not in era]
            if lacking:
                found.add("override", spell, "%s: %s not in the patch" % (names.get(spell, "?"), ", ".join(
                    "%d %s" % (s, names.get(s, "?")) for s in lacking)))
    sources = rule_modules() + [
        os.path.join(ROOT, "tools", "forever", f) for f in sorted(os.listdir(os.path.join(ROOT, "tools", "forever")))
        if f.endswith(".py") and f != "validate.py"]
    text = "".join(open(f).read() for f in sources)
    mentioned = {int(x.replace("_", "")) for x in re.findall(r"\b\d{1,3}(?:_\d{3})+\b|\b\d{5,7}\b", text)}
    back = {v: k for k, v in ids_map.items()}
    firsts = {back.get(s, s) for s in talent_spells}
    for spell in sorted(firsts):
        if spell in era or spell not in effects:
            continue
        own = effects[spell]
        if not any((e == APPLY_AURA and a in DUMMY_AURAS) or e == DUMMY_EFFECT for e, a, _ in own):
            continue
        ids = {spell, ids_map.get(spell)} | {t for _, _, t in own if t} | {ids_map.get(t) for _, _, t in own if t}
        if not ids & mentioned:
            found.add("rule", spell, "%s: no server rule names it" % names.get(spell, "?"))


if __name__ == "__main__":
    sys.exit(main())
