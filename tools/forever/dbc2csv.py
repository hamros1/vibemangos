#!/usr/bin/env python3
"""Our clients' spell tables (2.4.3's or 3.3.5a's DBC files) as the CSV tables `diff.py` reads.

The modern clients split Spell.dbc into tables (SpellMisc, SpellEffect, ...); this writes the same split, with the
modern tables' column names, from one of our clients' DBC directories, so that a Classic build (TBC Classic, Wrath
Classic) can be compared with the game it was made from. Spell.dbc's columns are where the server's own loader has
them (`dmangos.world.spells.tbcspells`: CMaNGOS-tbc's `SpellEntry` for 2.4.3's 216 fields, the client's `SpellRec`
for 3.3.5a's 234). Spell power coefficients are not in these files (they were the server's), so the CSVs have no
coefficient columns and `diff.py` compares none; nor are 2.4.3's effect class masks (`spell_affect`, the server's;
its EffectItemType carries some), nor an icon's file id (the DBC files have SpellIcon.dbc rows).

    tools/forever/dbc2csv.py DBC_DIR OUT_DIR
"""

import csv
import os
import struct
import sys


def load(path):
    """A DBC file's records (as unsigned words) and its string block reader."""
    with open(path, "rb") as f:
        data = f.read()
    if data[:4] != b"WDBC":
        raise SystemExit("%s: not a DBC file" % path)
    count, fields, size, strings = struct.unpack("<4I", data[4:20])
    records = [struct.unpack("<%dI" % fields, data[20 + i * size:20 + i * size + fields * 4]) for i in range(count)]
    block = data[20 + count * size:]

    def text(offset):
        end = block.index(b"\0", offset)
        return block[offset:end].decode("utf-8", "replace")
    return records, text, fields


def signed(word):
    return word - (1 << 32) if word & 0x80000000 else word


def real(word):
    return round(struct.unpack("<f", struct.pack("<I", word))[0], 6)


# Spell.dbc's columns by version (fields): name, rank, description; the rest as `dmangos.world.spells.tbcspells`.
LAYOUTS = {
    216: dict(category=1, dispel=3, mechanic=4, attributes=5, stances=12, stances_not=13, cast=22, recovery=23,
              category_recovery=24, interrupt=25, aura_interrupt=26, channel_interrupt=27, proc_flags=28,
              proc_chance=29, proc_charges=30, max_level=31, base_level=32, spell_level=33, duration=34,
              power_type=35, mana_cost=36, mana_per_level=37, mana_per_second=38, range=40, speed=41, stack=43,
              reagent=46, reagent_count=54, item_class=62, item_subclass=63, item_inventory=64, effect=65,
              die_sides=68, real_per_level=77, base_points=80, effect_mechanic=83, target_a=86, target_b=89,
              radius=92, aura=95, amplitude=98, chain=104, item_type=107, misc=110, misc_b=113, trigger=116,
              per_combo=119, class_mask=None, icon=124, name=127, rank=144, description=161, aura_description=178,
              mana_pct=195, start_category=196, start_recovery=197, family=199, family_flags=200, family_flags3=None,
              prevention=204, school=215),
    234: dict(category=1, dispel=2, mechanic=3, attributes=4, stances=12, stances_not=14, cast=28, recovery=29,
              category_recovery=30, interrupt=31, aura_interrupt=32, channel_interrupt=33, proc_flags=34,
              proc_chance=35, proc_charges=36, max_level=37, base_level=38, spell_level=39, duration=40,
              power_type=41, mana_cost=42, mana_per_level=43, mana_per_second=44, range=46, speed=47, stack=49,
              reagent=52, reagent_count=60, item_class=68, item_subclass=69, item_inventory=70, effect=71,
              die_sides=74, real_per_level=77, base_points=80, effect_mechanic=83, target_a=86, target_b=89,
              radius=92, aura=95, amplitude=98, chain=104, item_type=107, misc=110, misc_b=113, trigger=116,
              per_combo=119, class_mask=122, icon=133, name=136, rank=153, description=170, aura_description=187,
              mana_pct=204, start_category=205, start_recovery=206, family=208, family_flags=209, family_flags3=211,
              prevention=214, school=225),
}


def write(out, table, header, rows):
    with open(os.path.join(out, table + ".csv"), "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(header)
        w.writerows(rows)


def spells(dbc, out):
    records, text, fields = load(os.path.join(dbc, "Spell.dbc"))
    c = LAYOUTS.get(fields)
    if c is None:
        raise SystemExit("Spell.dbc: %d fields, neither 2.4.3's (216) nor 3.3.5a's (234)" % fields)
    names, descriptions, misc, levels, power, cooldowns, categories, auras, classes = [], [], [], [], [], [], [], [], []
    interrupts, shapeshift, equipped, reagents, effects = [], [], [], [], []
    for r in records:
        spell = r[0]
        names.append([spell, text(r[c["name"]])])
        descriptions.append([spell, text(r[c["rank"]]), text(r[c["description"]]), text(r[c["aura_description"]])])
        attributes = [r[c["attributes"] + k] for k in range(7)]  # (Attributes .. AttributesEx6)
        misc.append([spell] + attributes + [0] * 10 + [0, r[c["cast"]], r[c["duration"]], r[c["range"]],
                                                     r[c["school"]], real(r[c["speed"]]), r[c["icon"]]])
        levels.append([spell, 0, r[c["max_level"]], r[c["base_level"]], r[c["spell_level"]]])
        power.append([spell, 0, r[c["power_type"]], r[c["mana_cost"]], r[c["mana_per_level"]],
                      r[c["mana_per_second"]], r[c["mana_pct"]]])
        cooldowns.append([spell, 0, r[c["category_recovery"]], r[c["recovery"]], r[c["start_recovery"]]])
        categories.append([spell, 0, r[c["category"]], r[c["dispel"]], r[c["mechanic"]], r[c["prevention"]],
                           r[c["start_category"]]])
        auras.append([spell, 0, r[c["stack"]], r[c["proc_chance"]], r[c["proc_charges"]], r[c["proc_flags"]]])
        flags3 = r[c["family_flags3"]] if c["family_flags3"] else 0
        classes.append([spell, r[c["family"]], r[c["family_flags"]], r[c["family_flags"] + 1], flags3])
        interrupts.append([spell, 0, r[c["interrupt"]], r[c["aura_interrupt"]], r[c["channel_interrupt"]]])
        shapeshift.append([spell, r[c["stances"]], r[c["stances_not"]]])
        equipped.append([spell, signed(r[c["item_class"]]), r[c["item_inventory"]], signed(r[c["item_subclass"]])])
        reagents.append([spell] + [signed(r[c["reagent"] + k]) for k in range(8)]
                        + [r[c["reagent_count"] + k] for k in range(8)])
        for i in range(3):
            if not r[c["effect"] + i]:
                continue
            mask = [r[c["class_mask"] + 3 * i + k] for k in range(3)] if c["class_mask"] else []
            effects.append([spell, i, r[c["effect"] + i], r[c["aura"] + i], r[c["amplitude"] + i],
                            signed(r[c["base_points"] + i]), signed(r[c["die_sides"] + i]),
                            real(r[c["real_per_level"] + i]), real(r[c["per_combo"] + i]), r[c["chain"] + i],
                            r[c["effect_mechanic"] + i], r[c["item_type"] + i], r[c["trigger"] + i],
                            signed(r[c["misc"] + i]), signed(r[c["misc_b"] + i]), r[c["radius"] + i]] + mask
                           + [r[c["target_a"] + i], r[c["target_b"] + i]])
    write(out, "SpellName", ["ID", "Name_lang"], names)
    write(out, "Spell", ["ID", "NameSubtext_lang", "Description_lang", "AuraDescription_lang"], descriptions)
    write(out, "SpellMisc", ["SpellID"] + ["Attributes_%d" % k for k in range(17)]
          + ["DifficultyID", "CastingTimeIndex", "DurationIndex", "RangeIndex", "SchoolMask", "Speed",
             "SpellIconID"], misc)  # (an icon row, not the modern tables' file id: compared with none)
    write(out, "SpellLevels", ["SpellID", "DifficultyID", "MaxLevel", "BaseLevel", "SpellLevel"], levels)
    write(out, "SpellPower", ["SpellID", "OrderIndex", "PowerType", "ManaCost", "ManaCostPerLevel", "ManaPerSecond",
                              "PowerCostPct"], power)
    write(out, "SpellCooldowns", ["SpellID", "DifficultyID", "CategoryRecoveryTime", "RecoveryTime",
                                  "StartRecoveryTime"], cooldowns)
    write(out, "SpellCategories", ["SpellID", "DifficultyID", "Category", "DispelType", "Mechanic", "PreventionType",
                                   "StartRecoveryCategory"], categories)
    write(out, "SpellAuraOptions", ["SpellID", "DifficultyID", "CumulativeAura", "ProcChance", "ProcCharges",
                                    "ProcTypeMask_0"], auras)
    write(out, "SpellClassOptions", ["SpellID", "SpellClassSet", "SpellClassMask_0", "SpellClassMask_1",
                                     "SpellClassMask_2"], classes)
    write(out, "SpellInterrupts", ["SpellID", "DifficultyID", "InterruptFlags", "AuraInterruptFlags_0",
                                   "ChannelInterruptFlags_0"], interrupts)
    write(out, "SpellShapeshift", ["SpellID", "ShapeshiftMask_0", "ShapeshiftExclude_0"], shapeshift)
    write(out, "SpellEquippedItems", ["SpellID", "EquippedItemClass", "EquippedItemInvTypes", "EquippedItemSubclass"],
          equipped)
    write(out, "SpellReagents", ["SpellID"] + ["Reagent_%d" % k for k in range(8)]
          + ["ReagentCount_%d" % k for k in range(8)], reagents)
    write(out, "SpellEffect", ["SpellID", "EffectIndex", "Effect", "EffectAura", "EffectAuraPeriod",
                               "EffectBasePoints", "EffectDieSides", "EffectRealPointsPerLevel",
                               "EffectPointsPerResource", "EffectChainTargets", "EffectMechanic",
                               "EffectItemType" if c["class_mask"] else "EffectItemTypeOrMask",
                               "EffectTriggerSpell", "EffectMiscValue_0", "EffectMiscValue_1",
                               "EffectRadiusIndex_1",  # (the modern tables' maximum radius; their first, the least)
                               ] + (["EffectSpellClassMask_0", "EffectSpellClassMask_1", "EffectSpellClassMask_2"]
                                    if c["class_mask"] else [])  # (2.4.3's: the server's `spell_affect`)
          + ["ImplicitTarget_0", "ImplicitTarget_1"], effects)


def tables(dbc, out):
    """The skill lines, talents, classes and the index tables."""
    lines, text, _ = load(os.path.join(dbc, "SkillLine.dbc"))
    write(out, "SkillLine", ["ID", "CategoryID", "DisplayName_lang"], [[r[0], r[1], text(r[3])] for r in lines])
    ability, _, _ = load(os.path.join(dbc, "SkillLineAbility.dbc"))
    write(out, "SkillLineAbility", ["ID", "SkillLine", "Spell", "ClassMask"], [[r[0], r[1], r[2], r[4]]
                                                                              for r in ability])
    talents, _, _ = load(os.path.join(dbc, "Talent.dbc"))
    write(out, "Talent", ["ID", "TabID", "TierID", "ColumnIndex"] + ["SpellRank_%d" % k for k in range(9)],
          [[r[0], r[1], r[2], r[3]] + list(r[4:9]) + [0] * 4 for r in talents])
    tabs, text, fields = load(os.path.join(dbc, "TalentTab.dbc"))
    mask = 20 if fields == 23 else 21  # (2.4.3's 23 fields; 3.3.5a's 24 have the race mask first at 20)
    write(out, "TalentTab", ["ID", "Name_lang", "ClassMask"], [[r[0], text(r[1]), r[mask]] for r in tabs])
    classes, text, _ = load(os.path.join(dbc, "ChrClasses.dbc"))
    write(out, "ChrClasses", ["ID", "Name_lang"], [[r[0], text(r[4])] for r in classes])  # (both: the name at 4)
    durations, _, _ = load(os.path.join(dbc, "SpellDuration.dbc"))
    write(out, "SpellDuration", ["ID", "Duration"], [[r[0], signed(r[1])] for r in durations])
    casts, _, _ = load(os.path.join(dbc, "SpellCastTimes.dbc"))
    write(out, "SpellCastTimes", ["ID", "Base"], [[r[0], signed(r[1])] for r in casts])
    ranges, _, fields = load(os.path.join(dbc, "SpellRange.dbc"))
    high = 2 if fields < 40 else 3  # (2.4.3: min, max; 3.3.5a: min hostile, min friendly, max hostile)
    write(out, "SpellRange", ["ID", "RangeMax_0"], [[r[0], real(r[high])] for r in ranges])


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    dbc, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    spells(dbc, out)
    tables(dbc, out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
