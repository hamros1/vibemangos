#!/usr/bin/env python3
"""The Forever realm's spells in its world database: `spell_override` rows from the client patch's Spell.dbc.

The 1.12 server reads its spells from the world database's `spell_override` (`tools/world/schema.py` names each
column's Spell.dbc field), not from the client's files. A Forever realm's world database is a classic one with
the patch's changes. For each spell whose record in the patch's Spell.dbc differs from 1.12's, this writes SQL:
- an UPDATE of the columns whose fields changed; the server-only columns (FacingCasterFlags, MiscValueB,
  AttributesServerside) are left as they are
- an INSERT for a spell 1.12 lacks
The server's rows of the ground area spells Forever moved onto area triggers are 1.12's persistent area auras with
Forever's numbers (`ground_area`).

    tools/forever/worlddb.py ONE_TWELVE_DBC_DIR PATCH_DBC_DIR > forever-spells.sql
"""

import os
import re
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "world"))
import schema  # noqa: E402
import spells as S  # noqa: E402

# Upstream (spell_template) names that are not our field names: 1-based effects, the attribute words, ...
RENAMES = {"Attributes": "Attributes0", "AttributesEx": "Attributes1", "AttributesEx2": "Attributes2",
           "AttributesEx3": "Attributes3", "AttributesEx4": "Attributes4", "ManaCostPerlevel": "ManaCostPerLevel",
           "SpellName": "Name0"}
EFFECT_FIELDS = ("Effect", "EffectDieSides", "EffectBaseDice", "EffectDicePerLevel", "EffectRealPointsPerLevel",
                 "EffectBasePoints", "EffectMechanic", "EffectImplicitTargetA", "EffectImplicitTargetB",
                 "EffectRadiusIndex", "EffectApplyAuraName", "EffectAmplitude", "EffectMultipleValue",
                 "EffectChainTarget", "EffectItemType", "EffectMiscValue", "EffectTriggerSpell",
                 "EffectPointsPerComboPoint", "DmgMultiplier")
SERVER_ONLY = {"FacingCasterFlags", "AttributesServerside"} | {"EffectMiscValueB%d" % i for i in (1, 2, 3)}


def field_of(upstream):
    """Our Spell.dbc field for an upstream column name, or None."""
    if upstream in RENAMES:
        return RENAMES[upstream]
    # An array's upstream names count from 1, ours from 0 (EffectBasePoints1 is our EffectBasePoints0).
    if upstream[-1:].isdigit() and upstream[-1] != "0" and upstream[:-1] + "0" in S.INDEX:
        return upstream[:-1] + str(int(upstream[-1]) - 1)
    return upstream if upstream in S.INDEX else None


def value(record, dbc, column):
    """The SQL value of `column` (a schema column) for `record`."""
    upstream = column["src"][0]
    if upstream == "School":
        return str(1 << record[S.INDEX["School"]])
    if upstream == "SpellFamilyFlags":
        return str(record[S.INDEX["SpellFamilyFlags0"]] | record[S.INDEX["SpellFamilyFlags1"]] << 32)
    field = field_of(upstream)
    word = record[S.INDEX[field]]
    if field.rstrip("0123") in S.STRINGS:
        return "'%s'" % dbc.text(word).replace("\\", "\\\\").replace("'", "''")
    if field in S.FLOATS:
        return repr(round(struct.unpack("<f", struct.pack("<I", word))[0], 6))
    if column["sql"].startswith("int") and "unsigned" not in column["sql"]:
        return str(word - (1 << 32) if word >> 31 else word)
    return str(word)


AREA_TRIGGER, PERSISTENT_AREA_AURA, SCHOOL_DAMAGE, APPLY_AURA = 179, 27, 2, 6
PERIODIC_DAMAGE, PERIODIC_DUMMY = 3, 226
TICK = re.compile(r"\$(\d{5,7})[ms]1")


def ground_area(record, before, by_id, dbc):
    """The server's record of a ground area spell Forever moved onto an area trigger, or None for any other.

    Forever's Blizzard, Volley, Rain of Fire, Hurricane, Flamestrike and Consecration create an area trigger (179) and
    put a periodic dummy aura (226) on the caster, its period the tick; the tooltip quotes the tick's own spell
    (`$1279976m1`: Blizzard's frost damage a second). 1.12 has the same spells as a persistent area aura of periodic
    damage (27 with aura 3), which the server has: their 1.12 effects, with Forever's tick (the quoted spell's first
    damage, its per-level growth), its period, and Forever's direct damage where 1.12 has some (Flamestrike's).
    One with no tick to take (Flare) keeps 1.12's effects whole."""
    effects = [record[S.INDEX["Effect%d" % n]] for n in range(3)]
    if before is None or AREA_TRIGGER not in effects:
        return None
    area = [n for n in range(3) if before[S.INDEX["Effect%d" % n]] == PERSISTENT_AREA_AURA
            and before[S.INDEX["EffectApplyAuraName%d" % n]] == PERIODIC_DAMAGE]
    period = [record[S.INDEX["EffectAmplitude%d" % n]] for n in range(3)
              if record[S.INDEX["EffectApplyAuraName%d" % n]] == PERIODIC_DUMMY]
    tick = TICK.search(dbc.text(record[S.INDEX["Description0"]]))
    tick = by_id.get(int(tick.group(1))) if tick else None
    damage = [n for n in range(3) if tick and tick[S.INDEX["Effect%d" % n]] == SCHOOL_DAMAGE]
    server = list(record)
    for n in range(3):
        for field in EFFECT_FIELDS:
            server[S.INDEX["%s%d" % (field, n)]] = before[S.INDEX["%s%d" % (field, n)]]
        if before[S.INDEX["Effect%d" % n]] == SCHOOL_DAMAGE and record[S.INDEX["Effect%d" % n]] == SCHOOL_DAMAGE:
            for field in ("EffectBasePoints", "EffectDieSides", "EffectBaseDice", "EffectRealPointsPerLevel"):
                server[S.INDEX["%s%d" % (field, n)]] = record[S.INDEX["%s%d" % (field, n)]]
    if area and period and damage:
        for field in ("EffectBasePoints", "EffectDieSides", "EffectBaseDice", "EffectRealPointsPerLevel"):
            server[S.INDEX["%s%d" % (field, area[0])]] = tick[S.INDEX["%s%d" % (field, damage[0])]]
        server[S.INDEX["EffectAmplitude%d" % area[0]]] = period[0]
    return server


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    base = S.Dbc(os.path.join(sys.argv[1], "Spell.dbc"))
    patched = S.Dbc(os.path.join(sys.argv[2], "Spell.dbc"))
    table = [t for t in schema.TABLES if t["name"] == "spell_override"][0]
    columns = [c for c in table["columns"] if c.get("src") and c["src"][0] not in SERVER_ONLY
               and (c["src"][0] in ("School", "SpellFamilyFlags") or field_of(c["src"][0]))]
    old = {r[0]: r for r in base.records}
    by_id = {r[0]: r for r in patched.records}
    updates = inserts = areas = 0
    print("-- tools/forever/worlddb.py: the Forever client patch's spells")
    for record in patched.records:
        before = old.get(record[0])
        server = ground_area(record, before, by_id, patched)
        if server is not None:
            record, areas = server, areas + 1
        if before is None:
            names = ", ".join("`%s`" % c["name"] for c in columns)
            print("INSERT INTO spell_override (%s) VALUES (%s);" % (names, ", ".join(value(record, patched, c)
                                                                                      for c in columns)))
            inserts += 1
            continue
        changes = [c for c in columns if c["name"] != "id" and value(record, patched, c) != value(before, base, c)]
        if changes:
            print("UPDATE spell_override SET %s WHERE id = %d;" % (", ".join("`%s` = %s" % (c["name"], value(
                record, patched, c)) for c in changes), record[0]))
            updates += 1
    sys.stderr.write("%d spells changed, %d added; %d ground areas as 1.12's\n" % (updates, inserts, areas))


if __name__ == "__main__":
    main()
