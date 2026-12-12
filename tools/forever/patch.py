#!/usr/bin/env python3
"""The Forever ruleset's client files: 1.12's Spell.dbc, Talent.dbc and SpellIcon.dbc changed to WoW Forever's.

- A spell 1.12 has: its own record, with every field Forever changed against Classic Era (both modern builds, so the
  modern engine's own ways of saying a thing cancel out) set to Forever's (`spells.convert` of each). A table Forever
  has no row of for the spell changes nothing (the exports leave some out). Changed texts replace the English ones.
- A spell 1.12 lacks: converted whole, when it is a class's (in a class skill line), a talent's, or one such a spell
  triggers or quotes in its text (`$12345s1`), and so on.
- A talent of several ranks: Forever has one spell whose ranks stack; 1.12 wants a spell per rank. Rank 1 is that
  spell; rank k is it with each effect's value of Forever's curve at k (TraitDefinitionEffectPoints), the other
  effects of a talent with curves as they are, every effect's value k times for a talent without (Classic Era's
  rank spell's id where the talent was Era's with those ranks, a new id above Forever's otherwise).
- Talent.dbc is Forever's trees (`talents.py`), all 27 tabs.
- SkillLineAbility.dbc and the teaching spells: what Forever's class trainers teach (`trainers.py`).
- Ids: the 1.12 client names a spell in 16 bits in places (its spellbook at login), so every spell past 65535
  (Forever's new ones, from 1.2 million up, and our rank spells) is renumbered from 1.12's last id up, everywhere
  the patch names it (`renumber`; OUT_DIR/forever-ids.csv is the map).

- Icons: 1.12's SpellIcon row of the texture, or a new row for one we ship (TBC's and Wrath's icons, out of those
  clients' archives); a texture neither has keeps the spell's 1.12 icon (a new spell: the question mark).

    tools/forever/patch.py FOREVER_DB2 ERA_DB2 ONE_TWELVE_DBC OUT_DIR [--textures DIR]

writes the patch's files under OUT_DIR/patch (DBFilesClient/{Spell,Talent,SpellIcon,SpellRange,SpellDuration,
SpellRadius}.dbc; `--textures` is where
`clientpatch --extract` put the icons, OUT_DIR/patch as well), OUT_DIR/spell-ids.csv (each rank spell made: talent,
rank, spell), OUT_DIR/spell-masks.csv (the 128-bit class masks, for the realm's data directory: the server's
`ClientData.spellMasks`), OUT_DIR/overrides.csv (every override, `write_overrides`), OUT_DIR/textures-wanted.txt
(the icons it lacked) and OUT_DIR/unknown-mechanics.md
(the effects and auras the server has no meaning for yet). `tools/clientpatch.d` packs OUT_DIR/patch.
"""

import csv
import os
import shutil
import re
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import spells as S  # noqa: E402
import talents as T  # noqa: E402
import trainers  # noqa: E402

# Which modern table each field comes from: a field changes only where Forever has that table's row for the spell.
FIELD_TABLES = {}
for table, fields in {
    "misc": ["School", "Attributes0", "Attributes1", "Attributes2", "Attributes3", "Attributes4", "CastingTimeIndex",
             "DurationIndex", "RangeIndex", "Speed", "SpellIconID", "ActiveIconID"],
    "categories": ["Category", "Dispel", "Mechanic", "StartRecoveryCategory", "DmgClass", "PreventionType"],
    "shapeshift": ["Stances", "StancesNot", "StanceBarOrder"],
    "targets": ["Targets", "TargetCreatureType", "MaxTargetLevel", "MaxAffectedTargets"],
    "requirements": ["RequiresSpellFocus", "MinFactionId", "MinReputation", "RequiredAuraVision"],
    "aura_restrictions": ["CasterAuraState", "TargetAuraState"],
    "cooldowns": ["RecoveryTime", "CategoryRecoveryTime", "StartRecoveryTime"],
    "interrupts": ["InterruptFlags", "AuraInterruptFlags", "ChannelInterruptFlags"],
    "aura_options": ["ProcFlags", "ProcChance", "ProcCharges", "StackAmount"],
    "levels": ["MaxLevel", "BaseLevel", "SpellLevel"],
    "power": ["PowerType", "ManaCost", "ManaCostPerLevel", "ManaPerSecond", "ManaCostPercentage"],
    "class_options": ["ModalNextSpell", "SpellFamilyName", "SpellFamilyFlags0", "SpellFamilyFlags1"],
    "reagents": ["Reagent%d" % i for i in range(8)] + ["ReagentCount%d" % i for i in range(8)],
    "equipped": ["EquippedItemClass", "EquippedItemSubClassMask", "EquippedItemInventoryTypeMask"],
}.items():
    for field in fields:
        FIELD_TABLES[field] = table
EFFECT_FIELDS = ("Effect", "EffectDieSides", "EffectBaseDice", "EffectRealPointsPerLevel", "EffectBasePoints",
                 "EffectMechanic", "EffectImplicitTargetA", "EffectImplicitTargetB", "EffectRadiusIndex",
                 "EffectApplyAuraName", "EffectAmplitude", "EffectMultipleValue", "EffectChainTarget",
                 "EffectItemType", "EffectMiscValue", "EffectTriggerSpell", "EffectPointsPerComboPoint",
                 "DmgMultiplier")
DICE = ("EffectDieSides", "EffectBaseDice", "EffectBasePoints")
# The same thing said two ways by the two builds: (field, Era's, Forever's). An aura with no end is duration 21 in
# 1.12 and Era, 0 on Forever's passives.
SAME = {("DurationIndex", 21, 0)}
REFERENCE = re.compile(r"\$(\d{2,7})[a-zA-Z]")


def signed(word):
    return word - (1 << 32) if word >> 31 else word


def roll(record, n):
    """Effect `n`'s lowest and highest value."""
    points = signed(record[S.INDEX["EffectBasePoints%d" % n]])
    die, dice = record[S.INDEX["EffectDieSides%d" % n]], record[S.INDEX["EffectBaseDice%d" % n]]
    return (points + dice, points + max(die, dice)) if die or dice else (points, points)


def changed_fields(spell, era, forever):
    """The fields of `spell` Forever changed against Era: (era record, forever record, names)."""
    a = S.convert(spell, era, [0] * 173, None)
    b = S.convert(spell, forever, [0] * 173, None)
    names = []
    for field, table in FIELD_TABLES.items():
        i = S.INDEX[field]
        if a[i] != b[i] and spell in getattr(forever, table) and (field, a[i], b[i]) not in SAME:
            names.append(field)
    for n in range(3):
        if n not in era.effects[spell] and n not in forever.effects[spell]:
            continue
        for field in EFFECT_FIELDS:
            if field in DICE:
                continue
            if a[S.INDEX["%s%d" % (field, n)]] != b[S.INDEX["%s%d" % (field, n)]]:
                names.append("%s%d" % (field, n))
        if roll(a, n) != roll(b, n):
            names += ["%s%d" % (field, n) for field in DICE]
    return a, b, names


def scaled(record, ranks):
    """`record` (rank 1) at `ranks` ranks: each effect's value that many times."""
    r = list(record)
    for n in range(3):
        low, high = roll(record, n)
        if low == high == 0:
            continue
        low, high = low * ranks, high * ranks
        r[S.INDEX["EffectBaseDice%d" % n]] = 1
        r[S.INDEX["EffectDieSides%d" % n]] = high - low + 1
        r[S.INDEX["EffectBasePoints%d" % n]] = (low - 1) & 0xFFFFFFFF
    return r


def trait_points(forever_dir):
    """Each trait definition's effect values by rank (TraitDefinitionEffectPoints: a curve of rank to value, all
    "set" in Forever's data): {definition: {effect index: {rank: value}}}."""
    curves = {}
    for row in T.rows(forever_dir, "CurvePoint"):
        curves.setdefault(row["CurveID"], {})[round(float(row["Pos_0"]))] = float(row["Pos_1"])
    points = {}
    for row in T.rows(forever_dir, "TraitDefinitionEffectPoints"):
        if row["OperationType"] == "0" and row["CurveID"] in curves:
            points.setdefault(row["TraitDefinitionID"], {})[int(row["EffectIndex"])] = curves[row["CurveID"]]
    return points


def ranked(record, rank, curves):
    """`record` (rank 1 as Forever's spell has it) at `rank`: an effect with a curve has the curve's value there
    (Weaponmaster's crit 1% to 5%, where the spell says 5); a talent with curves keeps its other effects as they are
    (Improved Expose Armor's "when cast with 5 Combo Points", Improved Ghost Wolf's spell ids); one without, its
    values `rank` times (`scaled`). The client's values are whole numbers: a fraction is rounded (Gore Drinker's 0.5%
    of health is 1)."""
    r = list(record) if curves else scaled(record, rank)
    for n, curve in curves.items():
        if n < 3 and rank in curve:
            value = int(curve[rank] + (0.5 if curve[rank] >= 0 else -0.5))
            r[S.INDEX["EffectBaseDice%d" % n]] = 1
            r[S.INDEX["EffectDieSides%d" % n]] = 1
            r[S.INDEX["EffectBasePoints%d" % n]] = (value - 1) & 0xFFFFFFFF
    return r


def float_word(text):
    return struct.unpack("<I", struct.pack("<f", float(text or 0)))[0]


def index_tables(spell_dbc, forever_dir, dbc_dir):
    """1.12's SpellRange, SpellDuration and SpellRadius with the rows the spells name that 1.12 lacks (Forever's
    ranges, durations and radii past 1.12's), from Forever's tables; a range keeps its hostile one, 1.12's only."""
    tables = {}
    for table, fields in (("SpellRange", ["RangeIndex"]), ("SpellDuration", ["DurationIndex"]),
                          ("SpellRadius", ["EffectRadiusIndex%d" % n for n in range(3)])):
        dbc = S.Dbc(os.path.join(dbc_dir, table + ".dbc"))
        have = {r[0] for r in dbc.records}
        wanted = {r[S.INDEX[f]] for r in spell_dbc.records for f in fields} - have - {0}
        rows = {int(x["ID"]): x for x in T.rows(forever_dir, table)}
        for index in sorted(wanted & set(rows)):
            x = rows[index]
            if table == "SpellRange":
                name_flags = dbc.records[1][12]
                name = [dbc.add(x["DisplayName_lang"])] + [0] * 7 + [name_flags]
                short = [dbc.add(x["DisplayNameShort_lang"])] + [0] * 7 + [name_flags]
                limits = [float_word(x["RangeMin_0"]), float_word(x["RangeMax_0"]), int(x["Flags"])]
                record = [index] + limits + name + short
            elif table == "SpellDuration":
                record = [index, int(x["Duration"]) & 0xFFFFFFFF, int(x["DurationPerLevel"]) & 0xFFFFFFFF,
                          int(x["MaxDuration"]) & 0xFFFFFFFF]
            else:
                record = [index, float_word(x["Radius"]), float_word(x["RadiusPerLevel"]), float_word(x["RadiusMax"])]
            dbc.records.append(record)
        tables[table] = dbc
    return tables


def class_masks(spell, forever):
    """`spell`'s class masks in Forever's data, as unsigned words: its family flags' four, then each effect's four;
    None if it has none."""
    words = [int(forever.class_options.get(spell, {}).get("SpellClassMask_%d" % i) or 0) & 0xFFFFFFFF
             for i in range(4)]
    for n in range(3):
        x = forever.effects[spell].get(n, {})
        words += [int(x.get("EffectSpellClassMask_%d" % i) or 0) & 0xFFFFFFFF for i in range(4)]
    return words if any(words) else None


# Rules Blizzard's server runs in code that 1.12's fields can say, by Forever's id: the fields' values.
# - Weaponmaster's sword "chance to trigger an extra attack" on "successful melee attacks": 1.12's Sword
#   Specialization's proc flags (melee swings and abilities that hit); its rule rolls the chance
#   (`dmangos.world.spells.foreverrules`)
# - Master of Defense's "while a shield is equipped": 1.12's Redoubt's equipped shield
# - Missile Barrage's buff is for "your next Arcane Missiles spell": one charge, which the cast spends (its modifiers')
# - Hack and Slash, on 1.12's Sword Specialization's records, "depending on the weapon": any weapon, its rule rolling
#   the extra attack's chance (theirs is 1%, a sword's alone)
# - Venom's "Causes your Shank ability to ...": a melee ability's hit (1.12's proc flag 0x10), its rule taking Shank
# - Quick Getaway's "after Sapping a target": likewise, its rule taking Sap
SERVER_FIELDS = {1290261: {"ProcFlags": 0x14, "ProcChance": 100},
                 1310316: {"EquippedItemClass": 4, "EquippedItemSubClassMask": 0x40},
                 400589: {"ProcCharges": 1},
                 13960: {"ProcChance": 100, "EquippedItemSubClassMask": 0},
                 1329328: {"ProcFlags": 0x10, "ProcChance": 100},
                 1310728: {"ProcFlags": 0x10, "ProcChance": 100}}
# Talents whose proc chance is an effect's value (the effect's index), each rank's own: Bloodthrill's "a $s1%
# chance", Master of Defense's "a $m1% chance", Winter's Chill's "a $m2% chance" (their ProcChance is 100). And those
# whose proc is 1.12's (tools/forever/worlddb.py kept_effects) at Forever's ProcChance of 100, which fired every time:
# Setup's "$m1% chance" (15% to 45%), Blood Frenzy's "$m1% chance" (50%), Improved Starfire's "$s2% chance" (its own
# proc's), Reckoning's "$m1% chance after Blocking" (its 2.5 times after a crit is not yet built).
# Forever spells no talent, trainer or tooltip names, that the server casts: Gore Drinker's buff (its heal, the buff's
# trigger, follows), Lone Wolf's buff (shown while the talent counts: foreverrules.loneWolfShown).
SERVER_CAST = (1323969, 1310684)
# Ditto, added after the first: each later one's ids after all the others', in the order here, so none of theirs
# moves. Seal of Fury's shield (Light's Fury: "Absorbs $s1 damage", the caster's amount; foreverpaladin).
LATER_SERVER_CAST = (1310927,)

# Buffs Forever hides (0x80, SPELL_ATTR_HIDDEN_CLIENTSIDE in 1.12's too) as its client shows them its own way (a spell
# activation overlay, Ice Lance's button aglow), which 1.12's has not: in 1.12 they show as buffs. Fingers of Frost.
SHOWN_BUFFS = (400669,)
HIDDEN_CLIENTSIDE = 0x80

# Spells a rule's rank needs that neither build has, cloned from 1.12's (its id, the fields it changes); `worlddb.py`
# finds each by its source and fields (`clone_of`): Improved Counterspell rank 1's "Silences the target for
# ${$m1/1000} sec" (2000) as 1.12's Counterspell - Silenced (18469, 4 sec) for 2 sec (SpellDuration.dbc's 39), and
# Entrapment's ranks 1 to 4 "for ${$m1/1000} sec" as its 19185 (5 sec) for 1 to 4 sec (36, 39, 27, 35).
CLONES = [(18469, {"DurationIndex": 39})] + [(19185, {"DurationIndex": n}) for n in (36, 39, 27, 35)]
# Focused Fire (Beast Mastery): "Increases all damage you and your pet deal by $s1% while your pet is active", a dummy:
# its ranks' pet auras (`worlddb.PET_AURAS`), Spirit Bond's (24529: an area aura of the pet's, on its owner too)
# made all damage done more by 1% and 2% (79, every school), hidden.
FOCUSED_FIRE = [{"EffectApplyAuraName0": 79, "EffectMiscValue0": 127, "EffectBasePoints0": n - 1, "EffectAmplitude0": 0,
                 "Effect1": 0, "EffectApplyAuraName1": 0, "Attributes0": 0x50080} for n in (1, 2)]
CLONES += [(24529, fields) for fields in FOCUSED_FIRE]


def add_clones(spell_dbc, remap):
    """Appends `CLONES` to `spell_dbc` at the first free ids past the renumbered ones and the trainers' spells."""
    by_id = {r[0]: r for r in spell_dbc.records}
    next_id = max(i for i in by_id if i < 0x10000) + 1
    for source, fields in CLONES:
        record = list(by_id[source])
        record[0] = next_id
        for field, value in fields.items():
            record[S.INDEX[field]] = value
        spell_dbc.records.append(record)
        next_id += 1


# 1.12's spells Forever lacks that stand in for one of its own, with its class masks: Remorseless Attacks rank 2's buff
# (14149) for Forever's one (14143, Mutilate's crit too)
MASK_STAND_INS = {14149: 14143}

CHANCE_FROM_EFFECT = {1289682: 0, 1310316: 0, 11180: 1, 13983: 0, 16958: 0, 16850: 1, 20177: 0, 440529: 1,
                      1310532: 0}

# The 1.12 client's packets name a spell in 16 bits in places (the spellbook at login, cooldowns, a superseded spell).
LAST_ID = 0xFFFF
ID_TOKEN = re.compile(r"(\$(?:@[a-z]+)?)(\d{5,7})")
OVERRIDE_SPELL = 332  # aura: base points the spell that replaces the misc value's


def is_seal_judgement(record, n):
    """Whether effect `n` is a seal's judgement: a paladin's (family 10) third effect, a dummy aura (4) whose amount
    is the judgement's spell, as 1.12's seals have it (the server casts it at Judgement: Seal of Fury's 1311650)."""
    return n == 2 and record[S.INDEX["SpellFamilyName"]] == 10 and record[S.INDEX["EffectApplyAuraName2"]] == 4


def renumber(spell_dbc, talent_records, masks, rank_rows, first_free, later=frozenset()):
    """Every spell past `LAST_ID` (Forever's new ones, ours), renumbered from `first_free` (past 1.12's last) up, the
    ids in use skipped, in every place that names it: its record, triggers, an override aura's spell, a seal's
    judgement, the texts (`$1279976m1`), the talents' ranks, the masks and rank rows; those in `later` are left for a
    later call. The map, Forever's id to the client's."""
    used = {r[0] for r in spell_dbc.records}
    remap, free = {}, first_free
    for record in sorted(spell_dbc.records, key=lambda r: r[0]):
        if record[0] > LAST_ID and record[0] not in later:
            while free in used:
                free += 1
            remap[record[0]] = free
            used.add(free)
    if free > LAST_ID:
        raise SystemExit("more spells than 16-bit ids")
    texts = {}
    for record in spell_dbc.records:
        record[0] = remap.get(record[0], record[0])
        for n in range(3):
            trigger = S.INDEX["EffectTriggerSpell%d" % n]
            record[trigger] = remap.get(record[trigger], record[trigger])
            if record[S.INDEX["EffectApplyAuraName%d" % n]] == OVERRIDE_SPELL or is_seal_judgement(record, n):
                points = S.INDEX["EffectBasePoints%d" % n]
                record[points] = remap.get(record[points] + 1, record[points] + 1) - 1
        for name in S.STRINGS:
            field = S.INDEX[name + "0"]
            if record[field] not in texts:
                old = spell_dbc.text(record[field])
                new = ID_TOKEN.sub(lambda m: m.group(1) + str(remap.get(int(m.group(2)), int(m.group(2)))), old)
                texts[record[field]] = record[field] if new == old else spell_dbc.add(new)
            record[field] = texts[record[field]]
    for record in talent_records:
        record[4:13] = [remap.get(s, s) for s in record[4:13]]
    for spell in list(masks):
        masks[remap.get(spell, spell)] = masks.pop(spell)
    rank_rows[:] = [(talent, rank, remap.get(spell, spell)) for talent, rank, spell in rank_rows]
    return remap


def keeps_own(field, value, focus_ids):
    """Whether a 1.12 spell keeps its own `field` where Forever's is `value`: a modern spell's none where 1.12's
    engine reads one (a radius: a trap's or a portal's distance in front of the caster, `spells.convert`; a base
    level, which 1.12's scales a spell's value by: War Stomp's 45 is 0), or a spell focus 1.12 has not (Forever's new
    crafting stations, 2248 to 2265: 105 recipes)."""
    if field.startswith("EffectRadiusIndex") or field in ("BaseLevel", "SpellLevel"):
        return value == 0
    return field == "RequiresSpellFocus" and value != 0 and value not in focus_ids


# Forever's spells new to 1.12 have no 1.12 SpellVisual (its are SpellXSpellVisual's, a modern table): each gets a
# 1.12 spell's that looks like it, by that spell's name (its class's, if it has one). A new rank of a 1.12 spell
# (Slam, Conflagrate, Holy Shock) takes its own name's.
VISUAL_STAND_INS = {
    "Lacerate": "Rake", "Primal Bite": "Ferocious Bite", "Revive": "Rebirth", "Shifting Power": "Moonfire",
    "Wild Growth": "Rejuvenation", "Sniper Shot": "Aimed Shot", "Strider Kick": "Wing Clip", "Summon Hawk": "Call Pet",
    "Arcane Blast": "Arcane Missiles", "Arcane Wrath": "Arcane Missiles", "Frostfire Bolt": "Fireball",
    "Ice Lance": "Frostbolt", "Light's Vigil": "Holy Light", "Oath of Light": "Seal of Light",
    "Seal of Fury": "Seal of Command", "Swift Judgement": "Judgement", "Templar's Bulwark": "Divine Protection",
    "Chastise": "Smite", "Contingency Plan": "Power Word: Shield", "Dark Sacrifice": "Devouring Plague",
    "Divine Grace": "Renew", "Penance": "Holy Fire", "Prayer of Mending": "Renew", "Death Mark": "Expose Armor",
    "Mutilate": "Backstab", "Shank": "Sinister Strike", "Call of the Ancestors": "Stoneskin Totem",
    "Call of the Elements": "Stoneskin Totem", "Call of the Spirits": "Stoneskin Totem", "Fire Nova": "Fire Nova Totem",
    "Rage of the Farseer": "Elemental Mastery", "Riptide": "Healing Wave", "Totemic Call": "Purge",
    "Water Shield": "Lightning Shield", "Bane of Havoc": "Curse of Agony", "Incinerate": "Searing Pain",
    "Wrack": "Drain Life", "Reckless Swings": "Recklessness", "Spearing Strike": "Mortal Strike",
    "Victory Rush": "Overpower",
}


def stand_in_visuals(spell_dbc, dbc_dir):
    """Gives each spell 1.12 lacks that has no SpellVisual its stand-in's (`VISUAL_STAND_INS`), or the visual of
    1.12's spell of its own name. Returns how many it gave one, and the names it found none for."""
    base = S.Dbc(os.path.join(dbc_dir, "Spell.dbc"))
    ids = {r[0] for r in base.records}
    family, visual, name = S.INDEX["SpellFamilyName"], S.INDEX["SpellVisual"], S.INDEX["Name0"]
    by_name = {}
    for r in sorted(base.records, key=lambda r: r[0]):  # (the last rank's)
        if r[visual]:
            by_name[(base.text(r[name]), r[family])] = r[visual]
            by_name.setdefault((base.text(r[name]), None), r[visual])
    given, missing = 0, set()
    for r in spell_dbc.records:
        if r[0] in ids or r[visual]:
            continue
        own = spell_dbc.text(r[name])
        want = VISUAL_STAND_INS.get(own, own)
        found = by_name.get((want, r[family])) or by_name.get((want, None))
        if found:
            r[visual] = found
            given += 1
        elif own in VISUAL_STAND_INS:
            missing.add(own)
    return given, sorted(missing)


# The flag fields whose bits a modern client gave meanings 1.12's has not.
FLAG_FIELDS = ["Attributes%d" % n for n in range(5)] + ["InterruptFlags", "AuraInterruptFlags",
                                                        "ChannelInterruptFlags"]


def known_flags(spell_dbc, dbc_dir):
    """Clears from every spell the bits of `FLAG_FIELDS` no 1.12 spell has: Forever's meanings, which the 1.12 client
    reads as its own or not at all (AttributesEx2's 0x100, on 325 of them, Ice Lance and Execute among them, greys a
    spell out in its spellbook and the client casts it never: "Spell not ready yet"). Returns how many it changed."""
    used = {f: 0 for f in FLAG_FIELDS}
    for record in S.Dbc(os.path.join(dbc_dir, "Spell.dbc")).records:
        for f in FLAG_FIELDS:
            used[f] |= record[S.INDEX[f]]
    changed = 0
    for record in spell_dbc.records:
        before = list(record)
        for f in FLAG_FIELDS:
            record[S.INDEX[f]] &= used[f]
        changed += record != before
    return changed


def unknown_mechanics(spell_dbc, base_ids, out):
    """The effect and aura ids of the patch's changed and new spells that the server has no meaning for
    (`dmangos.world.spells.ids`), with up to three spells each: a markdown table, step 3's list."""
    from collections import Counter, defaultdict

    ids = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "source", "dmangos", "world",
                            "spells", "ids.d")).read()
    effects, auras = ids[ids.index("enum SpellEffect"):ids.index("enum AuraType")], ids[ids.index("enum AuraType"):]
    known = {"effect": {int(x) for x in re.findall(r"= (\d+),", effects)},
             "aura": {int(x) for x in re.findall(r"= (\d+),", auras[:auras.index("\n}")])}}
    uses, examples = Counter(), defaultdict(list)
    for record in spell_dbc.records:
        if base_ids.get(record[0]) == record:
            continue
        for n in range(3):
            for kind, field in (("effect", "Effect%d"), ("aura", "EffectApplyAuraName%d")):
                value = record[S.INDEX[field % n]]
                if value and value not in known[kind]:
                    uses[(kind, value)] += 1
                    if len(examples[(kind, value)]) < 3:
                        examples[(kind, value)].append("%s (%d)" % (spell_dbc.text(record[S.INDEX["Name0"]]),
                                                                    record[0]))
    with open(out, "w") as f:
        f.write("| id | uses | spells |\n|---|---|---|\n")
        for (kind, value), count in uses.most_common():
            f.write("| %s %d | %d | %s |\n" % (kind, value, count, ", ".join(examples[(kind, value)])))


def write_overrides(path, forever, remap, have):
    """OUT_DIR/overrides.csv: every override (aura 332) of the patch's spells, `giver,replaced,replacement` by the
    patch's ids, the ones past a record's third effect too (Turn Evil's of Turn Undead's second and third ranks: a
    1.12 record has room for three effects). The realm's data directory carries it (datadir.py), the server's
    `ClientData.extraOverrides`."""
    rows = set()
    for spell in set(forever.effects) | set(forever.later_effects):
        giver = remap.get(spell, spell)
        for x in list(forever.effects[spell].values()) + list(forever.later_effects[spell].values()):
            if x["EffectAura"] != str(OVERRIDE_SPELL) or x["Effect"] != "6":
                continue
            replaced, replacement = int(x["EffectMiscValue_0"]), int(float(x["EffectBasePointsF"] or 0))
            row = (giver, remap.get(replaced, replaced), remap.get(replacement, replacement))
            if all(s in have for s in row):
                rows.add(row)
    with open(path, "w") as f:
        f.write("# tools/forever/patch.py: giver, replaced, replacement (aura 332, every effect of it)\n")
        f.writelines("%d,%d,%d\n" % row for row in sorted(rows))
    return len(rows)


def main():
    if len(sys.argv) not in (5, 7) or (len(sys.argv) == 7 and sys.argv[5] != "--textures"):
        raise SystemExit(__doc__)
    forever_dir, era_dir, dbc_dir, out = sys.argv[1:5]
    textures = sys.argv[6] if len(sys.argv) == 7 else None
    forever, era = S.Tables(forever_dir), S.Tables(era_dir)
    spell_dbc = S.Dbc(os.path.join(dbc_dir, "Spell.dbc"))
    icons = S.Icons(dbc_dir, textures)
    by_id = {r[0]: r for r in spell_dbc.records}
    originals = {r[0]: list(r) for r in spell_dbc.records}

    # Spells 1.12 has.
    focus_ids = {r[0] for r in S.Dbc(os.path.join(dbc_dir, "SpellFocusObject.dbc")).records}
    texts = 0
    changed = 0
    for spell, record in by_id.items():
        if spell not in forever.misc or spell not in era.misc:
            continue
        _, theirs, names = changed_fields(spell, era, forever)
        if any(f in ("SpellIconID", "ActiveIconID") for f in names):
            theirs = S.convert(spell, forever, record, None, icons)
        for field in names:
            if not keeps_own(field, theirs[S.INDEX[field]], focus_ids):
                record[S.INDEX[field]] = theirs[S.INDEX[field]]
        changed += bool(names)
        for field, table, column in (("Name0", "name", "Name_lang"), ("Rank0", "text", "NameSubtext_lang"),
                                     ("Description0", "text", "Description_lang"),
                                     ("Tooltip0", "text", "AuraDescription_lang")):
            ours = getattr(forever, table).get(spell, {}).get(column, "")
            if ours != getattr(era, table).get(spell, {}).get(column, ""):
                record[S.INDEX[field]] = spell_dbc.add(ours)
                texts += 1

    # The talents, and the spells 1.12 lacks.
    tabs, nodes, problems = T.load(forever_dir, era_dir)
    T.assign_ids(tabs, era_dir)
    era_ranks = {}
    for row in T.rows(era_dir, "Talent"):
        ranks = [int(row["SpellRank_%d" % i]) for i in range(9) if row["SpellRank_%d" % i] != "0"]
        if ranks:
            era_ranks[ranks[0]] = ranks
    wanted = set(SERVER_CAST) | set(LATER_SERVER_CAST)
    for talents in tabs.values():
        for talent in talents:
            wanted.add(talent.spell)
    # A class's spells are those of its skill lines (SkillLine category 7); Forever's data also carries Season of
    # Discovery's runes and soul engravings, which none teaches.
    class_lines = {row["ID"] for row in T.rows(forever_dir, "SkillLine") if row["CategoryID"] == "7"}
    for row in T.rows(forever_dir, "SkillLineAbility"):
        if row["SkillLine"] in class_lines and int(row["Spell"]) not in by_id and int(row["Spell"]) in forever.misc:
            wanted.add(int(row["Spell"]))
    # From these and from 1.12's own spells as Forever has them (Blizzard's tooltip quotes its tick, 1279976).
    queue = list(wanted) + [spell for spell in by_id if spell in forever.misc]
    late_overrides = set()
    while queue:
        spell = queue.pop()
        more = {signed(int(x["EffectTriggerSpell"])) for x in forever.effects[spell].values()}
        more |= {int(float(x["EffectBasePointsF"] or 0)) for x in forever.effects[spell].values()
                 if x["EffectAura"] == str(OVERRIDE_SPELL)}
        # (an override past the third effect, which overrides.csv gives the server: its replacement, numbered last)
        late = {int(float(x["EffectBasePointsF"] or 0)) for x in forever.later_effects[spell].values()
                if x["EffectAura"] == str(OVERRIDE_SPELL)}
        late_overrides |= late - set(by_id) - wanted
        more |= late
        text = forever.text.get(spell, {})
        for column in ("Description_lang", "AuraDescription_lang"):
            more |= {int(m) for m in REFERENCE.findall(text.get(column, ""))}
        for other in more:
            if other > 0 and other in forever.misc and other not in wanted:
                wanted.add(other)
                queue.append(other)
    added = 0
    for spell in sorted(wanted):
        if spell not in by_id:
            record = S.convert(spell, forever, [0] * 173, spell_dbc, icons)
            spell_dbc.records.append(record)
            by_id[spell] = record
            added += 1

    for spell, fields in SERVER_FIELDS.items():
        for field, value in fields.items():
            by_id[spell][S.INDEX[field]] = value

    next_id = max(int(x) for x in forever.name) + 1
    talent_records, rank_rows = [], []
    points = trait_points(forever_dir)
    for talents in tabs.values():
        for talent in talents:
            first = by_id.get(talent.spell)
            if first is None:
                problems.append("talent %d: spell %d in neither build" % (talent.id, talent.spell))
                continue
            ids = [talent.spell]
            curves = points.get(talent.definition, {})
            base = list(first)
            if curves:
                first[:] = ranked(base, 1, curves)
            if talent.spell in CHANCE_FROM_EFFECT:
                first[S.INDEX["ProcChance"]] = roll(first, CHANCE_FROM_EFFECT[talent.spell])[0]
            reuse = era_ranks.get(talent.spell, [])
            for rank in range(2, talent.ranks + 1):
                spell = reuse[rank - 1] if len(reuse) == talent.ranks else 0
                if not spell:
                    spell, next_id = next_id, next_id + 1
                record = ranked(base, rank, curves)
                if talent.spell in CHANCE_FROM_EFFECT:
                    record[S.INDEX["ProcChance"]] = roll(record, CHANCE_FROM_EFFECT[talent.spell])[0]
                record[0] = spell
                if spell in by_id:
                    by_id[spell][:] = record
                else:
                    spell_dbc.records.append(record)
                    by_id[spell] = record
                ids.append(spell)
                rank_rows.append((talent.id, rank, spell))
            need = nodes[talent.prerequisite] if talent.prerequisite else None
            talent_records.append([talent.id, talent.tab, talent.tier, talent.column] + ids + [0] * (9 - len(ids))
                                  + [need.id if need else 0, 0, 0, need.ranks - 1 if need else 0, 0, 0, 0, 0])

    # The class masks of the spells: Forever's are 128 bits, the server's world database's 64 (the realm's data
    # directory takes them: `ClientData.spellMasks`). A rank spell has its first rank's.
    masks = {}
    for record in spell_dbc.records:
        words = class_masks(record[0], forever)
        if words:
            masks[record[0]] = words
    for talent_id, rank, spell in rank_rows:
        first = [t.spell for ts in tabs.values() for t in ts if t.id == talent_id][0]
        if first in masks:
            masks[spell] = masks[first]
    for spell, stand_in in MASK_STAND_INS.items():
        masks[spell] = masks[stand_in]
    # The spells only the server casts (`SERVER_CAST`, and what they trigger) take the last ids, past the trainers'
    # rank spells and the clones, so that adding one moves no id a character may have learned; so do the
    # replacements of overrides past a record's third effect (`late_overrides`: Turn Evil's).
    def with_triggers(spells):
        return set(spells) | {r[S.INDEX["EffectTriggerSpell%d" % n]] for r in spell_dbc.records
                              if r[0] in spells for n in range(3)}
    appended = [with_triggers([spell]) for spell in LATER_SERVER_CAST]
    appended_all = set().union(*appended)
    later = with_triggers(SERVER_CAST) | late_overrides | appended_all
    remap = renumber(spell_dbc, talent_records, masks, rank_rows, max(originals) + 1, later)
    abilities, trainer_problems = trainers.add(spell_dbc, talent_records, remap, forever_dir, dbc_dir, out)
    problems += trainer_problems
    add_clones(spell_dbc, remap)
    remap.update(renumber(spell_dbc, talent_records, masks, rank_rows,
                          max(r[0] for r in spell_dbc.records if r[0] <= LAST_ID) + 1, late_overrides | appended_all))
    remap.update(renumber(spell_dbc, talent_records, masks, rank_rows,  # (after the server's: none of theirs moves)
                          max(r[0] for r in spell_dbc.records if r[0] <= LAST_ID) + 1, appended_all))
    for k, spells in enumerate(appended):  # (each after the others, in LATER_SERVER_CAST's order)
        remap.update(renumber(spell_dbc, talent_records, masks, rank_rows,
                              max(r[0] for r in spell_dbc.records if r[0] <= LAST_ID) + 1,
                              set().union(*appended[k + 1:])))
    with open(os.path.join(out, "forever-ids.csv"), "w", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["forever", "client"])
        writer.writerows(sorted(remap.items()))
    with open(os.path.join(out, "spell-masks.csv"), "w") as f:
        f.write("# tools/forever/patch.py: spell, family flags' four words, each effect's four\n")
        f.writelines(",".join(str(w) for w in [spell] + words) + "\n" for spell, words in sorted(masks.items()))
    write_overrides(os.path.join(out, "overrides.csv"), forever, remap, {r[0] for r in spell_dbc.records})
    talent_dbc = S.Dbc(os.path.join(dbc_dir, "Talent.dbc"))
    # The client takes each tab's talents as one run of records (its talent frame's list starts again where the tab id
    # changes: 0x4F2C00), so they go by tab, as 1.12's file has them.
    talent_dbc.records = sorted(talent_records, key=lambda r: (r[1], r[2], r[3], r[0]))
    directory = os.path.join(out, "patch", "DBFilesClient")
    os.makedirs(directory, exist_ok=True)
    spell_dbc.records.sort(key=lambda r: r[0])
    flags_cleared = known_flags(spell_dbc, dbc_dir)
    shown = {remap.get(spell, spell) for spell in SHOWN_BUFFS}
    for r in spell_dbc.records:
        if r[0] in shown:
            r[S.INDEX["Attributes0"]] &= ~HIDDEN_CLIENTSIDE
    visuals, no_visual = stand_in_visuals(spell_dbc, dbc_dir)
    problems += ["%s: no stand-in visual" % n for n in no_visual]
    for name, dbc in [("Spell", spell_dbc), ("Talent", talent_dbc), ("SpellIcon", icons.dbc),
                      ("SkillLineAbility", abilities)] \
            + list(index_tables(spell_dbc, forever_dir, dbc_dir).items()):
        with open(os.path.join(directory, name + ".dbc"), "wb") as f:
            f.write(dbc.bytes())
    # The interface files the patch adds (`ui/`): 1.12's FrameXML.toc, loading Dmangos.lua as well (its slash commands,
    # sent to the server as its dot commands: /makgora).
    shutil.copytree(os.path.join(os.path.dirname(os.path.abspath(__file__)), "ui"), os.path.join(out, "patch"),
                    dirs_exist_ok=True)
    unknown_mechanics(spell_dbc, originals, os.path.join(out, "unknown-mechanics.md"))
    with open(os.path.join(out, "textures-wanted.txt"), "w") as f:
        f.writelines(path + ".blp\n" for path in sorted(icons.wanted))
    with open(os.path.join(out, "spell-ids.csv"), "w", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["talent", "rank", "spell"])
        writer.writerows(rank_rows)
    print("spells: %d of 1.12's changed, %d texts, %d added, %d rank spells, %d renumbered; talents: %d; icons: %d "
          "(%d lacked); flags 1.12 lacks cleared on %d; %d visuals given" % (changed, texts, added, len(rank_rows), len(remap),
                                                           len(talent_records), len(icons.dbc.records),
                                                           len(icons.wanted), flags_cleared, visuals))
    for problem in problems:
        print("problem:", problem)


if __name__ == "__main__":
    main()
