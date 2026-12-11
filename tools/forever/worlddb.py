#!/usr/bin/env python3
"""The Forever realm's spells in its world database: `spell_override` rows from the client patch's Spell.dbc.

The 1.12 server reads its spells from the world database's `spell_override` (`tools/world/schema.py` names each
column's Spell.dbc field), not from the client's files. A Forever realm's world database is a classic one with
the patch's changes. For each spell whose record in the patch's Spell.dbc differs from 1.12's, this writes SQL:
- an UPDATE of the columns whose fields changed; the server-only columns (FacingCasterFlags, MiscValueB,
  AttributesServerside) are left as they are
- an INSERT for a spell 1.12 lacks

    tools/forever/worlddb.py ONE_TWELVE_DBC_DIR PATCH_DBC_DIR > forever-spells.sql
"""

import os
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


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    base = S.Dbc(os.path.join(sys.argv[1], "Spell.dbc"))
    patched = S.Dbc(os.path.join(sys.argv[2], "Spell.dbc"))
    table = [t for t in schema.TABLES if t["name"] == "spell_override"][0]
    columns = [c for c in table["columns"] if c.get("src") and c["src"][0] not in SERVER_ONLY
               and (c["src"][0] in ("School", "SpellFamilyFlags") or field_of(c["src"][0]))]
    old = {r[0]: r for r in base.records}
    updates = inserts = 0
    print("-- tools/forever/worlddb.py: the Forever client patch's spells")
    for record in patched.records:
        before = old.get(record[0])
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
    sys.stderr.write("%d spells changed, %d added\n" % (updates, inserts))


if __name__ == "__main__":
    main()
