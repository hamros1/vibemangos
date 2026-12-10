#!/usr/bin/env python3
"""What WoW Forever changes in the classes' spells, from the game's own tables.

Reads two builds' DB2 tables as wago.tools exports them (CSV, one directory per build): Forever's (product `wowf`)
and Classic Era's (`wow_classic_era`), the classic Forever was made from. The classes' spells are those of their
skill lines (`SkillLine` category 7) and of their talents, with the spells those trigger. For each one, it reports:

- new: in Forever only;
- removed: a class spell of Classic Era that Forever's skill lines and talents no longer have;
- changed: the fields that differ, by table, as "field: era -> forever".

    tools/forever/diff.py FOREVER_DIR ERA_DIR [--class NAME] [--json OUT] [--markdown OUT]

The markdown survey sorts each class's changes into new spells, removed spells, number changes (values,
coefficients, costs, cooldowns, durations, cast times, ranges, levels, proc chances: durations, cast times and ranges
resolved from their tables) and reworks (an effect's type, aura, targets or trigger changed).
"""

import argparse
import csv
import json
import os
import sys
from collections import defaultdict

CLASS_SKILL_CATEGORY = 7
# Season of Discovery's runes: in Forever's tables, unnamed, none of its classes'
SKIPPED_SKILL_LINES = {"Engraving", "Runes"}

# Tables keyed by SpellID (one row per spell; DifficultyID 0 where it has one), and the fields compared.
PER_SPELL = {
    # (attribute words 0-4 are 1.12's Attributes .. AttributesEx4; the later ones are the modern client's)
    "SpellMisc": ["Attributes_%d" % i for i in range(5)] + ["CastingTimeIndex", "DurationIndex", "RangeIndex",
                                                             "SchoolMask", "Speed", "SpellIconFileDataID"],
    "SpellLevels": ["MaxLevel", "BaseLevel", "SpellLevel"],
    "SpellCooldowns": ["CategoryRecoveryTime", "RecoveryTime", "StartRecoveryTime"],
    "SpellCategories": ["Category", "DefenseType", "DispelType", "Mechanic", "PreventionType", "StartRecoveryCategory"],
    "SpellAuraOptions": ["CumulativeAura", "ProcChance", "ProcCharges", "ProcTypeMask_0", "ProcCategoryRecovery"],
    "SpellClassOptions": ["SpellClassSet", "SpellClassMask_0", "SpellClassMask_1", "SpellClassMask_2",
                          "SpellClassMask_3"],
    "SpellInterrupts": ["InterruptFlags", "AuraInterruptFlags_0", "ChannelInterruptFlags_0"],
    "SpellShapeshift": ["ShapeshiftMask_0", "ShapeshiftExclude_0"],
    "SpellEquippedItems": ["EquippedItemClass", "EquippedItemInvTypes", "EquippedItemSubclass"],
    "SpellReagents": ["Reagent_%d" % i for i in range(8)] + ["ReagentCount_%d" % i for i in range(8)],
    "SpellName": ["Name_lang"],
    "Spell": ["NameSubtext_lang", "Description_lang", "AuraDescription_lang"],
}
RUNE_POWERS = (5, 20, 21, 22)
POWER_FIELDS = ["PowerType", "ManaCost", "ManaCostPerLevel", "ManaPerSecond", "PowerCostPct"]
EFFECT_FIELDS = ["Effect", "EffectAura", "EffectAuraPeriod", "EffectAmplitude",
                 "EffectBonusCoefficient", "BonusCoefficientFromAP", "EffectChainTargets", "EffectMechanic",
                 "EffectPointsPerResource", "EffectRealPointsPerLevel", "EffectTriggerSpell", "EffectMiscValue_0",
                 "EffectMiscValue_1", "EffectRadiusIndex_0", "EffectRadiusIndex_1", "EffectSpellClassMask_0", "EffectSpellClassMask_1",
                 "EffectSpellClassMask_2", "ImplicitTarget_0", "ImplicitTarget_1", "EffectItemType"]


def rows(directory, table):
    path = os.path.join(directory, table + ".csv")
    if not os.path.exists(path):
        return []
    with open(path, newline="", encoding="utf-8") as f:
        return list(csv.DictReader(f))


def columns(directory, table):
    """The columns `table` has in this build (none if it has not the table)."""
    path = os.path.join(directory, table + ".csv")
    if not os.path.exists(path):
        return set()
    with open(path, newline="", encoding="utf-8") as f:
        return set(next(csv.reader(f), []))


class Build:
    """One build's spell tables, by spell."""

    def __init__(self, directory):
        self.columns = {table: columns(directory, table) for table in list(PER_SPELL) + ["SpellPower", "SpellEffect"]}
        self.per_spell = {}
        for table in PER_SPELL:
            by = {}
            for row in rows(directory, table):
                if row.get("DifficultyID", "0") != "0":
                    continue
                key = row.get("SpellID") or row.get("ID")  # (SpellName, Spell: by their ID)
                by[int(key)] = row
            self.per_spell[table] = by
        self.power = defaultdict(dict)
        for row in rows(directory, "SpellPower"):
            self.power[int(row["SpellID"])][int(row["OrderIndex"])] = row
        self.effects = defaultdict(dict)
        for row in rows(directory, "SpellEffect"):
            if row.get("DifficultyID", "0") == "0":
                self.effects[int(row["SpellID"])][int(row["EffectIndex"])] = row
        self.skill_lines = {int(r["ID"]): r for r in rows(directory, "SkillLine")}
        self.abilities = rows(directory, "SkillLineAbility")
        self.talents = rows(directory, "Talent")
        self.tabs = {int(r["ID"]): r for r in rows(directory, "TalentTab")}
        self.class_names = {int(r["ID"]): r["Name_lang"] for r in rows(directory, "ChrClasses")}
        self.durations = {int(r["ID"]): int(r["Duration"]) for r in rows(directory, "SpellDuration")}
        self.cast_times = {int(r["ID"]): int(r["Base"]) for r in rows(directory, "SpellCastTimes")}
        self.ranges = {int(r["ID"]): float(r["RangeMax_0"]) for r in rows(directory, "SpellRange")}

    def has(self, field):
        """Whether this build's tables have `field` (a `fields` key): one built from our DBC files has no spell
        power coefficients, for one."""
        if field.startswith("Effect["):
            column = field.split("].", 1)[1]
            return column in ("Value", "Radius") or column in self.columns["SpellEffect"]
        if field.startswith("SpellPower["):
            return field.split("].", 1)[1] in self.columns["SpellPower"]
        table, column = field.split(".", 1)
        return column in ("Duration", "CastTime", "Range") or column in self.columns.get(table, ())

    def name(self, spell):
        row = self.per_spell["SpellName"].get(spell)
        return row["Name_lang"] if row else "?"

    def rank(self, spell):
        row = self.per_spell["Spell"].get(spell)
        return row["NameSubtext_lang"] if row else ""

    def class_spells(self):
        """{spell: (class mask, where)} for the classes' skill lines and talents, and what those trigger."""
        found = {}
        for row in self.abilities:
            line = self.skill_lines.get(int(row["SkillLine"]))
            if (line is None or int(line["CategoryID"]) != CLASS_SKILL_CATEGORY
                    or line["DisplayName_lang"] in SKIPPED_SKILL_LINES):
                continue
            found[int(row["Spell"])] = (int(row["ClassMask"]), "skill:" + line["DisplayName_lang"])
        for row in self.talents:
            tab = self.tabs.get(int(row["TabID"]))
            mask = int(tab["ClassMask"]) if tab else 0
            where = "talent:%s:%s,%s" % (tab["Name_lang"] if tab else "?", row["TierID"], row["ColumnIndex"])
            for k in range(9):
                spell = int(row["SpellRank_%d" % k] or 0)
                if spell:
                    found[spell] = (mask, where)
        # what they trigger, a level deep
        for spell, (mask, where) in list(found.items()):
            for effect in self.effects.get(spell, {}).values():
                trigger = int(float(effect["EffectTriggerSpell"] or 0))
                if trigger and trigger not in found:
                    found[trigger] = (mask, "triggered by %d" % spell)
        return found

    def fields(self, spell):
        """{field: value} of `spell`, its tables' fields prefixed with the table."""
        out = {}
        for table, names in PER_SPELL.items():
            row = self.per_spell[table].get(spell)
            for n in names:
                out["%s.%s" % (table, n)] = norm(row.get(n, "") if row else "")
        # the indices as what they stand for (a table's row of the same values may have another id)
        out["SpellMisc.Duration"] = self.durations.get(out.pop("SpellMisc.DurationIndex"), 0)
        out["SpellMisc.CastTime"] = self.cast_times.get(out.pop("SpellMisc.CastingTimeIndex"), 0)
        out["SpellMisc.Range"] = norm(self.ranges.get(out.pop("SpellMisc.RangeIndex"), 0))
        # what a missing row means, alike in both builds: no duration (-1 or 0), level 0 or 1, the proc chance of a
        # spell that procs nothing
        if out["SpellMisc.Duration"] < 0:
            out["SpellMisc.Duration"] = 0
        for level in ("SpellLevels.BaseLevel", "SpellLevels.SpellLevel"):
            if out[level] == 1:
                out[level] = 0
        if not out["SpellAuraOptions.ProcTypeMask_0"]:
            out["SpellAuraOptions.ProcChance"] = 0
        # (the modern proc masks' top bit is theirs alone)
        out["SpellAuraOptions.ProcTypeMask_0"] &= 0x7FFFFFFF
        if out["SpellEquippedItems.EquippedItemClass"] == -1:  # (no item: -1 in the DBC files, no row in the tables)
            out["SpellEquippedItems.EquippedItemClass"] = 0
        for order, row in self.power.get(spell, {}).items():
            if norm(row.get("PowerType", "")) in RUNE_POWERS:
                continue  # (a Death Knight's runes: the modern tables' rows, 3.3.5a's SpellRuneCost.dbc)
            for n in POWER_FIELDS:
                out["SpellPower[%d].%s" % (order, n)] = norm(row.get(n, ""))
        for index, row in self.effects.get(spell, {}).items():
            for n in EFFECT_FIELDS:
                out["Effect[%d].%s" % (index, n)] = norm(row.get(n, ""))
            out["Effect[%d].Value" % index] = effect_range(row)
            # one radius: the tables put it in either column (the least's, the greatest's)
            radius = max(norm(row.get("EffectRadiusIndex_0", "")) or 0, norm(row.get("EffectRadiusIndex_1", "")) or 0)
            out.pop("Effect[%d].EffectRadiusIndex_0" % index, None)
            out.pop("Effect[%d].EffectRadiusIndex_1" % index, None)
            out["Effect[%d].Radius" % index] = radius
        return out


def effect_range(row):
    """An effect's value as "min..max" (or one number): Classic Era's base points and die (`EffectBasePoints` +
    1..`EffectDieSides`), Forever's average and spread (`EffectBasePointsF` * (1 -+ `Variance` / 2))."""
    if row.get("EffectDieSides") not in (None, ""):
        base, die = int(float(row["EffectBasePoints"] or 0)), int(float(row["EffectDieSides"] or 0))
        low, high = (base + 1, base + die) if die > 0 else (base, base)
    else:
        average, spread = float(row.get("EffectBasePointsF") or 0), float(row.get("Variance") or 0)
        low, high = round(average * (1 - spread / 2)), round(average * (1 + spread / 2))
    return str(low) if low == high else "%d..%d" % (low, high)


def norm(value):
    """A field's value compared: numbers as numbers (0 and empty alike), text as is."""
    if value in ("", None):
        return 0
    try:
        f = float(value)
    except ValueError:
        return value
    if f != int(f):
        return round(f, 6)
    n = int(f)
    return n - (1 << 32) if (1 << 31) <= n < (1 << 32) else n  # (a 32-bit word as the signed tables write it)


NUMBER_FIELDS = (".Value", ".Radius", "EffectBonusCoefficient", "BonusCoefficientFromAP", "EffectRealPointsPerLevel",
                 "EffectPointsPerResource", "EffectAuraPeriod", "EffectAmplitude", "EffectChainTargets", "ManaCost",
                 "PowerCostPct", "ManaPerSecond", "RecoveryTime", "CategoryRecoveryTime", "Duration", "CastTime",
                 "Range", "BaseLevel", "SpellLevel", "MaxLevel", "ProcChance", "ProcCharges", "CumulativeAura",
                 "Speed", "ReagentCount", "Reagent_")
REWORK_FIELDS = ("].Effect", "EffectAura", "ImplicitTarget", "EffectTriggerSpell", "EffectMiscValue",
                 "EffectSpellClassMask", "Attributes", "SchoolMask", "Mechanic", "DispelType", "ProcTypeMask",
                 "PowerType", "Shapeshift", "EquippedItem", "InterruptFlags", "Category")


def kind_of(field):
    if field.startswith("Spell.") or field.endswith("Name_lang") or "IconFile" in field:
        return "text"
    if any(f in field for f in NUMBER_FIELDS):
        return "numbers"
    if any(f in field for f in REWORK_FIELDS):
        return "rework"
    return "other"


def markdown(report, out, title, builds):
    """The per-class survey (see the module documentation)."""
    by_class = defaultdict(lambda: {"new": [], "removed": [], "numbers": [], "rework": []})
    for e in report["new"]:
        by_class[e["classes"]]["new"].append(e)
    for e in report["removed"]:
        by_class[e["classes"]]["removed"].append(e)
    for e in report["changed"]:
        kinds = defaultdict(dict)
        for k, v in e["changes"].items():
            kinds[kind_of(k)][k] = v
        if kinds["rework"]:
            by_class[e["classes"]]["rework"].append(dict(e, changes=dict(kinds["rework"], **kinds["numbers"])))
        elif kinds["numbers"] or kinds["other"]:
            by_class[e["classes"]]["numbers"].append(dict(e, changes=dict(kinds["numbers"], **kinds["other"])))
    with open(out, "w", encoding="utf-8") as f:
        f.write("# %s\n\n"
                "Generated by `tools/forever/diff.py` from the games' own tables: %s. Durations, cast times in\n"
                "milliseconds; ranges in yards. An effect's value is its range of rolls. Text and icon changes are\n"
                "left out. Where both builds are of the modern engine, a rework is Blizzard's; against our DBC\n"
                "files, some are the modern engine's own way of saying the same (a combo point's effect, a mount's\n"
                "speed), to be read with that in mind.\n\n" % (title, builds))
        f.write("| class | new | removed | numbers | reworked |\n|---|---|---|---|---|\n")
        order = sorted(by_class, key=lambda c: (c == "-" or "," in c, c))
        for c in order:
            g = by_class[c]
            f.write("| %s | %d | %d | %d | %d |\n" % (c if len(c) < 40 else "several", len(g["new"]),
                                                     len(g["removed"]), len(g["numbers"]), len(g["rework"])))
        for c in order:
            g = by_class[c]
            f.write("\n## %s\n" % (c if c != "-" else "No class (mounts, racials, triggered)"))
            f.write("\n### New\n\n")
            for e in g["new"]:
                text = " ".join(str(e.get("description", "")).split())
                f.write("- %d **%s** %s (%s): %s\n" % (e["spell"], e["name"], e["rank"], e["where"], text))
            f.write("\n### Removed\n\n")
            for e in g["removed"]:
                f.write("- %d %s %s (%s)\n" % (e["spell"], e["name"], e["rank"], e["where"]))
            for kind, title in (("numbers", "Numbers"), ("rework", "Reworked")):
                f.write("\n### %s\n\n" % title)
                for e in g[kind]:
                    changes = "; ".join("%s %s -> %s" % (k.replace("SpellMisc.", "").replace("Effect[", "e[")
                                                         .replace("SpellCooldowns.", "").replace("SpellLevels.", "")
                                                         .replace("SpellAuraOptions.", ""), x, y)
                                        for k, (x, y) in e["changes"].items())
                    f.write("- %d %s %s: %s\n" % (e["spell"], e["name"], e["rank"], changes))


def mask_classes(mask, names):
    return ",".join(names.get(i + 1, str(i + 1)) for i in range(32) if mask >> i & 1) or "-"


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("forever")
    parser.add_argument("era")
    parser.add_argument("--class", dest="klass", help="only this class (its name, e.g. Warrior)")
    parser.add_argument("--json", help="also write the whole diff as JSON here")
    parser.add_argument("--markdown", help="also write the per-class survey here")
    parser.add_argument("--title", default="WoW Forever's class changes against Classic Era")
    parser.add_argument("--builds", default="Forever 1.60.1.71346 against Classic Era 1.15.9.71313 (wago.tools "
                                            "exports)")
    args = parser.parse_args()

    forever, era = Build(args.forever), Build(args.era)
    names = forever.class_names or era.class_names
    now, before = forever.class_spells(), era.class_spells()
    report = {"new": [], "removed": [], "changed": []}
    for spell in sorted(set(now) | set(before)):
        mask, where = now.get(spell) or before.get(spell)
        classes = mask_classes(mask, names)
        if args.klass and args.klass not in classes.split(","):
            continue
        entry = {"spell": spell, "name": forever.name(spell) if spell in now else era.name(spell),
                 "rank": forever.rank(spell) or era.rank(spell), "classes": classes, "where": where}
        if spell not in era.per_spell["SpellName"]:
            entry["description"] = forever.fields(spell).get("Spell.Description_lang", "")
            report["new"].append(entry)
        elif spell not in now or spell not in forever.per_spell["SpellName"]:
            # (gone from Forever's tables: its talents are one spell for all their ranks, the old ranks deleted)
            report["removed"].append(entry)
        else:
            a, b = era.fields(spell), forever.fields(spell)
            changes = {k: [a.get(k, 0), b.get(k, 0)] for k in sorted(set(a) | set(b))
                       if a.get(k, 0) != b.get(k, 0) and era.has(k) and forever.has(k)}
            if changes:
                entry["changes"] = changes
                report["changed"].append(entry)
    for kind in ("new", "removed", "changed"):
        print("== %s: %d" % (kind, len(report[kind])))
        for e in report[kind]:
            print("%7d %s %s [%s] (%s)" % (e["spell"], e["name"], e["rank"], e["classes"], e["where"]))
            for k, (x, y) in e.get("changes", {}).items():
                if not k.startswith("Spell.") and not k.endswith("Name_lang"):
                    print("          %s: %s -> %s" % (k, x, y))
    if args.markdown:
        markdown(report, args.markdown, args.title, args.builds)
    if args.json:
        with open(args.json, "w", encoding="utf-8") as f:
            json.dump(report, f, indent=1, ensure_ascii=False)
    return 0


if __name__ == "__main__":
    sys.exit(main())
