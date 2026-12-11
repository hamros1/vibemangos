#!/usr/bin/env python3
"""A Forever realm's data directory: 1.12's, with the client patch's tables and Forever's own server data.

- `dbc/`: 1.12's files (links), the patch's own in their place (`patch.py`'s OUT_DIR/patch/DBFilesClient).
- `spell-masks.csv`: the 128-bit class masks, and `forever-ids.csv`: Forever's ids of the renumbered spells
  (`patch.py`; the server's `ClientData.foreverSpell`, and it will not run a `forever` realm without it), and
  `overrides.csv`: every override of the patch's spells (`patch.py`; the server's `ClientData.extraOverrides`).
- `procs.csv` and `coefficients.csv`: Forever's SpellAuraOptions and SpellEffect (`tools/fetch-procs.py` and
  `tools/fetch-coefficients.py` with Forever's build), and two kinds of row added to them:
  - each rank spell the patch made gets its first rank's rows (the ranks stack one spell's)
  - each ground area the server runs as 1.12's persistent area aura (`worlddb.ground_area`) gets the tick spell's
    coefficient on that effect (Blizzard's 0.042 a tick, 1279976's), as Forever's rows describe its area trigger
- everything else: links to 1.12's (maps, vmaps, mmaps, ...).

    tools/forever/datadir.py PATCH_OUT_DIR ONE_TWELVE_DATA_DIR TARGET_DIR [BUILD]
"""

import csv
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import spells as S  # noqa: E402
import worlddb as W  # noqa: E402

BUILD = "1.60.1.71346"
TOOLS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")


def link_tree(source, target, own):
    """`target` as links to `source`'s entries, `own`'s files (name -> path) copied in their place."""
    os.makedirs(target, exist_ok=True)
    for name in sorted(os.listdir(source)):
        path = os.path.join(target, name)
        if name in own or os.path.lexists(path):
            continue
        os.symlink(os.path.abspath(os.path.join(source, name)), path)
    for name, path in own.items():
        with open(path, "rb") as f, open(os.path.join(target, name), "wb") as g:
            g.write(f.read())


def rows_of(path):
    """A data CSV's comment lines and rows."""
    comments, rows = [], []
    with open(path) as f:
        for line in f:
            (comments if line.startswith("#") else rows).append(line.rstrip("\n").split(","))
    return comments, rows


def write_rows(path, comments, rows):
    rows.sort(key=lambda r: [int(x) for x in r[:2]])
    with open(path, "w") as f:
        f.writelines(",".join(c) + "\n" for c in comments)
        f.writelines(",".join(r) + "\n" for r in rows)


def main():
    if len(sys.argv) not in (4, 5):
        raise SystemExit(__doc__)
    patch_out, base, target = sys.argv[1:4]
    build = sys.argv[4] if len(sys.argv) == 5 else BUILD
    patched_dir = os.path.join(patch_out, "patch", "DBFilesClient")
    os.makedirs(target, exist_ok=True)
    link_tree(os.path.join(base, "dbc"), os.path.join(target, "dbc"),
              {name: os.path.join(patched_dir, name) for name in os.listdir(patched_dir)})
    link_tree(base, target, {name: os.path.join(patch_out, name)
                             for name in ("spell-masks.csv", "forever-ids.csv", "overrides.csv")})
    for name in ("procs.csv", "coefficients.csv"):
        if os.path.islink(os.path.join(target, name)):
            os.remove(os.path.join(target, name))
    for tool in ("fetch-procs.py", "fetch-coefficients.py"):
        subprocess.run([sys.executable, os.path.join(TOOLS, tool), target, build,
                        os.path.join(patch_out, "forever-ids.csv")], check=True)

    with open(os.path.join(patch_out, "spell-ids.csv")) as f:
        ranks = list(csv.DictReader(f))
    patched = S.Dbc(os.path.join(patched_dir, "Spell.dbc"))
    by_id = {r[0]: r for r in patched.records}
    first_rank = {}  # rank spell -> its first rank, by the Talent.dbc rows
    talent_dbc = S.Dbc(os.path.join(patched_dir, "Talent.dbc"))
    for record in talent_dbc.records:
        for spell in record[5:13]:
            if spell:
                first_rank[spell] = record[4]

    # Rank spells: their first rank's rows.
    for name in ("procs.csv", "coefficients.csv"):
        path = os.path.join(target, name)
        comments, rows = rows_of(path)
        by_spell = {}
        for row in rows:
            by_spell.setdefault(int(row[0]), []).append(row)
        added = 0
        for spell, first in first_rank.items():
            if spell not in by_spell:
                for row in by_spell.get(first, []):
                    rows.append([str(spell)] + row[1:])
                    added += 1
        # Ground areas: the tick's coefficient on 1.12's persistent area aura.
        if name == "coefficients.csv":
            base_spells = {r[0]: r for r in S.Dbc(os.path.join(base, "dbc", "Spell.dbc")).records}
            for spell, record in by_id.items():
                server = W.ground_area(record, base_spells.get(spell), by_id, patched)
                tick = W.TICK.search(patched.text(record[S.INDEX["Description0"]])) if server else None
                if not tick:
                    continue
                coefficient = [row for row in by_spell.get(int(tick.group(1)), []) if row[2] == "2"]
                for n in range(3):
                    if (server[S.INDEX["Effect%d" % n]], server[S.INDEX["EffectApplyAuraName%d" % n]]) == (
                            W.PERSISTENT_AREA_AURA, W.PERIODIC_DAMAGE) and coefficient:
                        rows[:] = [row for row in rows if not (row[0] == str(spell) and row[1] == str(n))]
                        rows.append([str(spell), str(n), str(W.PERSISTENT_AREA_AURA), str(W.PERIODIC_DAMAGE),
                                     coefficient[0][4]])
                        added += 1
        write_rows(path, comments, rows)
        print("%s: %d rows added" % (name, added))
    print("%d rank spells" % len(ranks))


if __name__ == "__main__":
    main()
