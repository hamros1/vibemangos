#!/usr/bin/env python3
"""A modern client's spells (its DB2 tables, as wago.tools exports them) as 1.12 Spell.dbc records.

1.12's Spell.dbc is one record of 173 32-bit fields a spell. Its layout (`FIELDS`) is the order the 1.12 client's
file has them in, found by matching a spell table's columns against the client's own records value for value. The
modern client splits a spell over twenty tables (SpellMisc, SpellEffect, SpellPower, ...); `convert` puts them back
together. Classic Era's tables (1.15.9) are the check: converted, they give 1.12's own records back, field for
field, wherever Era did not change the spell (`--check`).

Icons are by file in the modern tables (a file id, ManifestInterfaceData's path) and by SpellIcon.dbc row in 1.12:
the row with that path, or a new row (`Icons`). Visuals keep the base record's (1.12's ids are not the modern ones).

    tools/forever/spells.py --check MODERN_DB2_DIR ONE_TWELVE_DBC_DIR
"""

import csv
import os
import struct
import sys
from collections import defaultdict

# 1.12 Spell.dbc's fields, in order: a name, or a (name, count) run.
FIELDS = [
    "Id", "School", "Category", "CastUI", "Dispel", "Mechanic", ("Attributes", 5), "Stances", "StancesNot", "Targets",
    "TargetCreatureType", "RequiresSpellFocus", "CasterAuraState", "TargetAuraState", "CastingTimeIndex",
    "RecoveryTime", "CategoryRecoveryTime", "InterruptFlags", "AuraInterruptFlags", "ChannelInterruptFlags",
    "ProcFlags", "ProcChance", "ProcCharges", "MaxLevel", "BaseLevel", "SpellLevel", "DurationIndex", "PowerType",
    "ManaCost", "ManaCostPerLevel", "ManaPerSecond", "ManaPerSecondPerLevel", "RangeIndex", "Speed", "ModalNextSpell",
    "StackAmount", ("Totem", 2), ("Reagent", 8), ("ReagentCount", 8), "EquippedItemClass",
    "EquippedItemSubClassMask", "EquippedItemInventoryTypeMask", ("Effect", 3), ("EffectDieSides", 3),
    ("EffectBaseDice", 3), ("EffectDicePerLevel", 3), ("EffectRealPointsPerLevel", 3), ("EffectBasePoints", 3),
    ("EffectMechanic", 3), ("EffectImplicitTargetA", 3), ("EffectImplicitTargetB", 3), ("EffectRadiusIndex", 3),
    ("EffectApplyAuraName", 3), ("EffectAmplitude", 3), ("EffectMultipleValue", 3), ("EffectChainTarget", 3),
    ("EffectItemType", 3), ("EffectMiscValue", 3), ("EffectTriggerSpell", 3), ("EffectPointsPerComboPoint", 3),
    "SpellVisual", "SpellVisual2", "SpellIconID", "ActiveIconID", "SpellPriority", ("Name", 9), ("Rank", 9),
    ("Description", 9), ("Tooltip", 9), "ManaCostPercentage", "StartRecoveryCategory", "StartRecoveryTime",
    "MaxTargetLevel", "SpellFamilyName", ("SpellFamilyFlags", 2), "MaxAffectedTargets", "DmgClass", "PreventionType",
    "StanceBarOrder", ("DmgMultiplier", 3), "MinFactionId", "MinReputation", "RequiredAuraVision",
]
INDEX = {}
for field in FIELDS:
    name, count = field if isinstance(field, tuple) else (field, 1)
    for i in range(count):
        INDEX[name if count == 1 else "%s%d" % (name, i)] = len(INDEX)
assert len(INDEX) == 173
FLOATS = {"Speed"} | {"%s%d" % (n, i) for n in ("EffectRealPointsPerLevel", "EffectMultipleValue",
                                                 "EffectPointsPerComboPoint", "DmgMultiplier", "EffectDicePerLevel")
                      for i in range(3)}
STRINGS = ("Name", "Rank", "Description", "Tooltip")  # 8 locales and a flags field each; enUS first
# Modern ids for 1.12's own effects and auras, from the two builds' data: where Forever has one of these on a spell's
# effect, Classic Era had the 1.12 id there, with the same misc value (an armor buff's aura 22 with misc 1, armor,
# is 674 with misc 1 in 253 effects; melee haste 138 is 319 in 321; a temporary enchant 54 is 360, the enchant
# kept). The meanings are read from that data, not from a modern client's names.
MODERN_EFFECTS = {360: 54, 329: 113}
# An effect whose id says another thing by its misc value: an energize (30) of power 4, the modern engine's combo
# points, is 1.12's add combo points (80, misc 0), as 1.12's records of the same 63 effects (Backstab, Sinister
# Strike, Claw) have it. 1.12's power 4 is a pet's happiness.
MODERN_EFFECT_MISC = {(30, 4): (80, 0)}
MODERN_AURAS = {674: 22, 319: 138, 274: 158, 270: 87, 272: 150, 268: 182, 580: 212, 598: 268, 342: 192, 418: 35,
                588: 235, 310: 229}
# Forever's ids up to 316 that 3.3.5a has with another meaning, which the server would take: 274 is 1.12's shield
# block value 158 (the Block Value enchants, whose 1.12 records have 158 with the same values), 270 damage taken 87
# (Kidney Shot, Shadow Weaving: the same school masks), 272 block value percent 150 (Shield Specialization), 268
# armor from intellect 182 (Arcane Resilience: Forever's misc is the stat, 3, 1.12's the armor's school mask, 1).
# Forever's attack power of a stat's percent, ranged 580 and melee 598 (Careful Aim, Mental Dexterity: Intellect's),
# are 2.4.3's 212 and 3.3.5a's 268, which the server reads in every build (`Player.computeDerived`); melee and ranged
# attack speed 342 (Cold Eye's slow, Minor Haste, Rage of the Farseer) is 2.4.3's 192 (`AuraSet.attackTimeFactor`);
# maximum power 418 (Distilled Wisdom's 2000 mana: its misc the power, 0) is 1.12's 35, as 1.12's flask has it.
# Blood Fury's spell power percent (317) has no 1.12 aura: the server reads it (`AuraType.modSpellPowerPercent`).
# Dispel resistance 588 (Pain Suppression's 65%) is 2.4.3's 235; a creature's area damage taken 310 (Avoidance, a
# pet's) is 3.3.5a's 229 (Feint's), whose misc is the schools: all of them.
MODERN_AURA_MISC = {268: 1, 310: 127}
# ditto for an effect's two targets: a party around the caster (1.12's 20) is 132 and 31 (5 effects, Prayer of
# Healing's), a raid's class (61) is 153 (5, the Greater Blessings'), enemies in the area at the destination (28) is 87
# and 16 (28 effects); a corpse to raise (121: Revive) is none, as Resurrection's; a cone of enemies (104:
# Shockwave) is 1.12's (24). Revive's resurrect (329) is 1.12's (113).
MODERN_TARGETS = {(132, 31): (20, 0), (153, 0): (61, 0), (87, 16): (28, 0), (121, 0): (0, 0), (104, 0): (24, 0)}
# A channel's target (77: Penance, Regeneration) is 1.12's friend (21) for a heal, its enemy (6) else, as 1.12's
# channels have them (Mind Flay, Tranquility's ticks).
CHANNEL_TARGET, TARGET_FRIEND, HEAL = 77, 21, 10
# 1.12's mechanics end at 27 (SpellMechanic.dbc); a modern one past it (Sap's 30) leaves 1.12's of the spell.
LAST_MECHANIC = 27


def old_mechanic(mechanic, own):
    """Forever's `mechanic` as 1.12's, the spell's `own` where 1.12 has no such mechanic."""
    return mechanic if mechanic <= LAST_MECHANIC else own


def old_prevention(prevention, defense):
    """Forever's prevention type, a mask (1 silence, 2 pacify, 4 a third), as 1.12's one value: what silences a
    spell (1), what pacifies a blow (2: melee and ranged, `defense` 2 and 3) where its mask has both."""
    if prevention <= 2:
        return prevention
    return 2 if prevention & 2 and defense in (2, 3) else 1 if prevention & 1 else 2 if prevention & 2 else 0
# 1.12's combo points are on the enemy: its add-combo-points effect (80) aims at it (6), which the server adds them to
# (none at the caster). Forever's are the player's, aimed at the caster (1): Sinister Strike's, Boot Knife's.
ADD_COMBO_POINTS, TARGET_SELF, TARGET_ENEMY = 80, 1, 6


def number(text):
    """A CSV value as the 32-bit word the DBC stores (floats by their bits)."""
    if text in ("", None):
        return 0
    if any(c in text for c in ".eE") and not text.lstrip("-").isdigit():
        return struct.unpack("<I", struct.pack("<f", float(text)))[0]
    return int(text) & 0xFFFFFFFF


def word_of_float(text):
    return struct.unpack("<I", struct.pack("<f", float(text or 0)))[0]


class Dbc:
    """A DBC file: its records and string block."""

    def __init__(self, path):
        with open(path, "rb") as f:
            data = f.read()
        count, self.fields, size, strings = struct.unpack("<4I", data[4:20])
        self.records = [list(struct.unpack("<%dI" % self.fields, data[20 + i * size:20 + (i + 1) * size]))
                        for i in range(count)]
        self.strings = bytearray(data[20 + count * size:])

    def text(self, offset):
        return self.strings[offset:self.strings.index(0, offset)].decode("utf-8", "replace")

    def add(self, value):
        if not value:
            return 0
        offset = len(self.strings)
        self.strings += value.encode("utf-8") + b"\0"
        return offset

    def bytes(self):
        out = struct.pack("<4s4I", b"WDBC", len(self.records), self.fields, self.fields * 4, len(self.strings))
        for record in self.records:
            out += struct.pack("<%dI" % self.fields, *record)
        return out + bytes(self.strings)


class Tables:
    """A build's spell tables, by spell id (the base difficulty's rows)."""

    def __init__(self, directory):
        self.directory = directory

        def by_spell(table, key="SpellID"):
            path = os.path.join(directory, table + ".csv")
            out = {}
            if not os.path.exists(path):
                return out
            with open(path, newline="") as f:
                for row in csv.DictReader(f):
                    if row.get("DifficultyID", "0") == "0":
                        out.setdefault(int(row[key]), row)
            return out

        self.name = by_spell("SpellName", "ID")
        self.text = by_spell("Spell", "ID")
        self.misc = by_spell("SpellMisc")
        self.levels = by_spell("SpellLevels")
        self.power = by_spell("SpellPower")
        self.cooldowns = by_spell("SpellCooldowns")
        self.categories = by_spell("SpellCategories")
        self.interrupts = by_spell("SpellInterrupts")
        self.aura_options = by_spell("SpellAuraOptions")
        self.class_options = by_spell("SpellClassOptions")
        self.targets = by_spell("SpellTargetRestrictions")
        self.requirements = by_spell("SpellCastingRequirements")
        self.aura_restrictions = by_spell("SpellAuraRestrictions")
        self.equipped = by_spell("SpellEquippedItems")
        self.reagents = by_spell("SpellReagents")
        self.shapeshift = by_spell("SpellShapeshift")
        self.effects = defaultdict(dict)
        self.later_effects = defaultdict(dict)  # past the third, which a 1.12 record has no room for
        with open(os.path.join(directory, "SpellEffect.csv"), newline="") as f:
            for row in csv.DictReader(f):
                if row["DifficultyID"] == "0":
                    index = int(row["EffectIndex"])
                    (self.effects if index < 3 else self.later_effects)[int(row["SpellID"])][index] = row
        for spell in list(self.later_effects):
            compact_effects(self.effects[spell], self.later_effects[spell])
        self.icon_paths = {}
        path = os.path.join(directory, "ManifestInterfaceData.csv")
        if os.path.exists(path):
            with open(path, newline="") as f:
                for row in csv.DictReader(f):
                    self.icon_paths[int(row["ID"])] = (row["FilePath"] + row["FileName"]).rsplit(".", 1)[0].lower()


# A modern aura that says again what another effect of its spell says: armor from items (466) beside the armor
# percent (142, misc 1: armor) of the same amount, which 1.12's records have (Bear Form's, Moonkin Form's passives).
# Where a spell has more effects than a 1.12 record's three, it gives its place to the next (Bear Form's attack power,
# 99; Moonkin Form's Arcane and Nature damage, 79). Only these form passives, which no tooltip quotes, have one.
ITEM_ARMOR, ARMOR_PERCENT = 466, 142


def compact_effects(first, later):
    """`first` (a spell's effects 0 to 2, by index) without a slot `ITEM_ARMOR` repeats, `later`'s next in its place
    (and out of `later`)."""
    def says(x):
        return x["EffectAura"], round(float(x["EffectBasePointsF"] or 0))
    for n in range(3):
        x = first.get(n)
        if (x and later and int(x["EffectAura"]) == ITEM_ARMOR
                and any(says(y) == (str(ARMOR_PERCENT), says(x)[1]) for y in first.values() if y is not x)):
            for k in range(n, 2):
                if k + 1 in first:
                    first[k] = first[k + 1]
            first[2] = later.pop(min(later))


class Icons:
    """1.12 SpellIcon.dbc rows by texture path (lower case, no extension), and the rows of textures we ship: those
    under `textures` (a directory of `<path>.blp`, `clientpatch --extract`'s). The others are `wanted`."""

    def __init__(self, dbc_dir, textures=None):
        self.dbc = Dbc(os.path.join(dbc_dir, "SpellIcon.dbc"))
        self.by_path = {self.dbc.text(r[1]).lower(): r[0] for r in self.dbc.records}
        self.textures, self.wanted = textures, set()
        self.unknown = self.by_path.get("interface\\icons\\inv_misc_questionmark", 1)

    def of(self, path):
        """The row of `path`: 1.12's, or a new one for a texture we ship; None for one we lack (and 0 for none)."""
        if not path:
            return 0
        if path not in self.by_path:
            texture = os.path.join(self.textures or "", path.replace("\\", "/") + ".blp")
            if not self.textures or not os.path.exists(texture):
                self.wanted.add(path)
                return None
            self.by_path[path] = max(r[0] for r in self.dbc.records) + 1
            self.dbc.records.append([self.by_path[path], self.dbc.add(path)])
        return self.by_path[path]


def school(mask):
    """1.12's school (an index) from a modern school mask."""
    mask = int(mask or 0) or 1  # none: physical
    return (mask & -mask).bit_length() - 1


def convert(spell, tables, base, strings, icons=None):
    """`spell`'s record: `base` (1.12's record of that id, or zeros) with every field the modern tables have set."""
    r = list(base) if base else [0] * 173

    def put(field, value):
        r[INDEX[field]] = value & 0xFFFFFFFF if isinstance(value, int) else value

    put("Id", spell)
    m = tables.misc.get(spell)
    if m:
        put("School", school(m["SchoolMask"]))
        for i in range(5):
            put("Attributes%d" % i, number(m["Attributes_%d" % i]))
        put("CastingTimeIndex", number(m["CastingTimeIndex"]))
        put("DurationIndex", number(m["DurationIndex"]))
        put("RangeIndex", number(m["RangeIndex"]))
        put("Speed", word_of_float(m["Speed"]))
        if icons is not None:
            # A texture we lack: the spell's own (1.12's), or the question mark.
            for field, column in (("SpellIconID", "SpellIconFileDataID"), ("ActiveIconID", "ActiveIconFileDataID")):
                icon = icons.of(tables.icon_paths.get(int(m[column])))
                put(field, icon if icon is not None else r[INDEX[field]] or icons.unknown)
    c = tables.categories.get(spell, {})
    put("Category", number(c.get("Category")))
    put("Dispel", number(c.get("DispelType")))
    put("Mechanic", old_mechanic(number(c.get("Mechanic")), r[INDEX["Mechanic"]]))
    put("StartRecoveryCategory", number(c.get("StartRecoveryCategory")))
    put("DmgClass", number(c.get("DefenseType")))
    put("PreventionType", old_prevention(number(c.get("PreventionType")), number(c.get("DefenseType"))))
    s = tables.shapeshift.get(spell, {})
    put("Stances", number(s.get("ShapeshiftMask_0")))
    put("StancesNot", number(s.get("ShapeshiftExclude_0")))
    put("StanceBarOrder", number(s["StanceBarOrder"]) if s else 0xFFFFFFFF)
    t = tables.targets.get(spell, {})
    put("Targets", number(t.get("Targets")))
    put("TargetCreatureType", number(t.get("TargetCreatureType")))
    put("MaxTargetLevel", number(t.get("MaxTargetLevel")))
    put("MaxAffectedTargets", number(t.get("MaxTargets")))
    q = tables.requirements.get(spell, {})
    put("RequiresSpellFocus", number(q.get("RequiresSpellFocus")))
    put("MinFactionId", number(q.get("MinFactionID")))
    put("MinReputation", number(q.get("MinReputation")))
    put("RequiredAuraVision", number(q.get("RequiredAuraVision")))
    a = tables.aura_restrictions.get(spell, {})
    put("CasterAuraState", number(a.get("CasterAuraState")))
    put("TargetAuraState", number(a.get("TargetAuraState")))
    d = tables.cooldowns.get(spell, {})
    put("RecoveryTime", number(d.get("RecoveryTime")))
    put("CategoryRecoveryTime", number(d.get("CategoryRecoveryTime")))
    put("StartRecoveryTime", number(d.get("StartRecoveryTime")))
    i = tables.interrupts.get(spell, {})
    put("InterruptFlags", number(i.get("InterruptFlags")))
    put("AuraInterruptFlags", number(i.get("AuraInterruptFlags_0")))
    put("ChannelInterruptFlags", number(i.get("ChannelInterruptFlags_0")))
    o = tables.aura_options.get(spell, {})
    put("ProcFlags", number(o.get("ProcTypeMask_0")))
    put("ProcChance", number(o["ProcChance"]) if o else 101)  # 1.12's "always" with no options
    put("ProcCharges", number(o.get("ProcCharges")))
    put("StackAmount", number(o.get("CumulativeAura")))
    lv = tables.levels.get(spell, {})
    put("MaxLevel", number(lv.get("MaxLevel")))
    put("BaseLevel", number(lv.get("BaseLevel")))
    put("SpellLevel", number(lv.get("SpellLevel")))
    p = tables.power.get(spell, {})
    put("PowerType", number(p.get("PowerType")))
    put("ManaCost", number(p.get("ManaCost")))
    put("ManaCostPerLevel", number(p.get("ManaCostPerLevel")))
    put("ManaPerSecond", number(p.get("ManaPerSecond")))
    put("ManaCostPercentage", number(p.get("PowerCostPct")))
    k = tables.class_options.get(spell, {})
    put("ModalNextSpell", number(k.get("ModalNextSpell")))
    put("SpellFamilyName", number(k.get("SpellClassSet")))
    put("SpellFamilyFlags0", number(k.get("SpellClassMask_0")))
    put("SpellFamilyFlags1", number(k.get("SpellClassMask_1")))
    g = tables.reagents.get(spell, {})
    for n in range(8):
        put("Reagent%d" % n, number(g.get("Reagent_%d" % n)))
        put("ReagentCount%d" % n, number(g.get("ReagentCount_%d" % n)))
    e = tables.equipped.get(spell)
    put("EquippedItemClass", number(e["EquippedItemClass"]) if e else 0xFFFFFFFF)
    put("EquippedItemSubClassMask", number(e["EquippedItemSubclass"]) if e else 0)
    put("EquippedItemInventoryTypeMask", number(e["EquippedItemInvTypes"]) if e else 0)
    for n in range(3):
        x = tables.effects[spell].get(n)
        if not x:
            for name in ("Effect", "EffectDieSides", "EffectBaseDice", "EffectBasePoints", "EffectMechanic",
                         "EffectImplicitTargetA", "EffectImplicitTargetB", "EffectRadiusIndex", "EffectApplyAuraName",
                         "EffectAmplitude", "EffectChainTarget", "EffectItemType", "EffectMiscValue",
                         "EffectTriggerSpell"):
                put("%s%d" % (name, n), 0)
            for name in ("EffectRealPointsPerLevel", "EffectMultipleValue", "EffectPointsPerComboPoint"):
                put("%s%d" % (name, n), 0)
            put("DmgMultiplier%d" % n, word_of_float("1"))
            continue
        if "EffectDieSides" in x:
            # Era's tables keep 1.12's dice: a roll of BasePoints + 1 .. BasePoints + DieSides.
            die, points = number(x["EffectDieSides"]), number(x["EffectBasePoints"])
        else:
            # Forever's keep the middle of the roll (BasePointsF) and its spread as a share of it (Variance):
            # Fireball's 14 to 22 is 18 and 0.444.
            # The middle is rounded (Righteous Flame's 1 to 6 is 3 and 1.667): the spread in points first.
            middle = round(float(x["EffectBasePointsF"] or 0))
            spread = round(abs(middle) * float(x.get("Variance") or 0))
            low = middle - spread // 2
            die, points = spread + 1, (low - 1) & 0xFFFFFFFF
        effect, aura = number(x["Effect"]), number(x["EffectAura"])
        effect_misc = MODERN_EFFECT_MISC.get((effect, number(x["EffectMiscValue_0"])))
        old_effect = effect_misc[0] if effect_misc else MODERN_EFFECTS.get(effect, effect)
        put("Effect%d" % n, old_effect)
        put("EffectDieSides%d" % n, die)
        put("EffectBaseDice%d" % n, 1 if die else 0)
        put("EffectBasePoints%d" % n, points)  # (already a word)
        put("EffectRealPointsPerLevel%d" % n, word_of_float(x["EffectRealPointsPerLevel"]))
        put("EffectMechanic%d" % n, old_mechanic(number(x["EffectMechanic"]), r[INDEX["EffectMechanic%d" % n]]))
        targets = (number(x["ImplicitTarget_0"]), number(x["ImplicitTarget_1"]))
        targets = MODERN_TARGETS.get(targets, targets)
        if targets[0] == CHANNEL_TARGET:
            targets = (TARGET_FRIEND if old_effect == HEAL else TARGET_ENEMY, targets[1])
        if old_effect == ADD_COMBO_POINTS and targets[0] == TARGET_SELF:
            targets = (TARGET_ENEMY, targets[1])
        put("EffectImplicitTargetA%d" % n, targets[0])
        put("EffectImplicitTargetB%d" % n, targets[1])
        # A modern effect has a radius for each of its targets; 1.12's one is the area's, which is the second target's
        # where the first is the caster (Arcane Explosion's and Frost Nova's 22 and 15: radius 0, then 13). Where it has
        # none, 1.12's stays: a trap's or a portal's distance in front of the caster (47), which modern ones lack.
        put("EffectRadiusIndex%d" % n, number(x["EffectRadiusIndex_0"]) or number(x["EffectRadiusIndex_1"])
            or r[INDEX["EffectRadiusIndex%d" % n]])
        put("EffectApplyAuraName%d" % n, MODERN_AURAS.get(aura, aura))
        put("EffectAmplitude%d" % n, number(x["EffectAuraPeriod"]))
        put("EffectMultipleValue%d" % n, word_of_float(x["EffectAmplitude"]))
        put("EffectChainTarget%d" % n, number(x["EffectChainTargets"]))
        put("EffectItemType%d" % n, number(x["EffectItemType"]))
        put("EffectMiscValue%d" % n, effect_misc[1] if effect_misc
            else MODERN_AURA_MISC.get(aura, number(x["EffectMiscValue_0"])))
        put("EffectTriggerSpell%d" % n, number(x["EffectTriggerSpell"]))
        put("EffectPointsPerComboPoint%d" % n, word_of_float(x["EffectPointsPerResource"]))
        put("DmgMultiplier%d" % n, word_of_float(x["EffectChainAmplitude"]))
    if strings is not None:
        texts = {"Name": tables.name.get(spell, {}).get("Name_lang", ""),
                 "Rank": tables.text.get(spell, {}).get("NameSubtext_lang", ""),
                 "Description": tables.text.get(spell, {}).get("Description_lang", ""),
                 "Tooltip": tables.text.get(spell, {}).get("AuraDescription_lang", "")}
        for name, value in texts.items():
            put(name + "0", strings.add(value))
    return r


def check(modern_dir, dbc_dir):
    """Era's tables converted against 1.12's records: the share of spells each field agrees on."""
    tables = Tables(modern_dir)
    spells = Dbc(os.path.join(dbc_dir, "Spell.dbc"))
    names = {v: k for k, v in INDEX.items()}
    agree, total = defaultdict(int), 0
    for record in spells.records:
        if record[0] not in tables.misc:
            continue
        total += 1
        ours = convert(record[0], tables, [0] * 173, None)
        for i in range(173):
            if names[i].rstrip("012345678") in STRINGS or names[i] in ("SpellVisual", "SpellVisual2", "SpellIconID",
                                                                        "ActiveIconID", "SpellPriority", "Totem0",
                                                                        "Totem1", "ManaPerSecondPerLevel"):
                continue
            agree[i] += ours[i] == record[i]
    print("%d spells of 1.12's in the modern tables" % total)
    for i in sorted(agree, key=lambda i: agree[i]):
        if agree[i] < total:
            print("  %-32s %6.2f%%" % (names[i], 100.0 * agree[i] / total))


if __name__ == "__main__":
    if len(sys.argv) == 4 and sys.argv[1] == "--check":
        check(sys.argv[2], sys.argv[3])
    else:
        raise SystemExit(__doc__)
