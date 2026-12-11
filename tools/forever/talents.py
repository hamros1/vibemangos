#!/usr/bin/env python3
"""WoW Forever's talent trees laid out as 1.12's Talent.dbc lays them out.

Forever keeps its trees in the modern trait tables (TraitTree, TraitNode, TraitNodeEntry, TraitDefinition,
TraitEdge, TraitCond; wago.tools exports of 1.60.1.71346), not in its Talent table, which still names Classic Era's
rank spells (839 of its 1357 are gone from Forever's spells). A class's tree is one trait tree of three blocks side by
side (the three tabs), each block four columns by seven rows 600 units apart: 1.12's grid. Its point gates (TraitCond,
5 more points a row, within the block; 51 points in all, TraitCurrency 3820) are 1.12's rules, so each node is a
talent at (tab, tier, column), its MaxRanks its ranks, and an edge of type 2 its prerequisite (the earlier talent at
its full ranks). A trait has one spell for all its ranks (the ranks stack); 1.12 wants a spell per rank, which the
spell conversion makes.

The tabs are 1.12's own (TalentTab.dbc): a block is the tab most of its spells were on in Classic Era's Talent table.

    tools/forever/talents.py FOREVER_DB2_DIR ERA_DB2_DIR [REPORT.md]
"""

import csv
import os
import sys
from collections import Counter, defaultdict

# The class trees: those whose points are the talent currency.
TALENT_CURRENCY = "3820"
# A block's first column (x) and first row (y); the step between columns and rows.
BLOCK_X = (1020, 5020, 9080)
FIRST_Y = 2130
STEP = 600
# TraitEdge.Type of a prerequisite.
EDGE_REQUIRED = "2"


def rows(directory, table):
    with open(os.path.join(directory, table + ".csv"), newline="") as f:
        return list(csv.DictReader(f))


class Talent:
    """A node as a 1.12 talent."""

    def __init__(self, node, tab, tier, column, spell, ranks):
        self.node, self.tab, self.tier, self.column, self.spell, self.ranks = node, tab, tier, column, spell, ranks
        self.prerequisite = None  # the node of the talent it needs at its full ranks
        self.id = 0  # its Talent.dbc id, given by `assign_ids`
        self.definition = ""  # its TraitDefinition's id


def place(x, y):
    """A node's block, column and row; None if it is off the grid."""
    for block, start in enumerate(BLOCK_X):
        column = round((x - start) / STEP)
        if 0 <= column < 4 and abs(x - start - column * STEP) <= 20:
            tier = round((y - FIRST_Y) / STEP)
            if 0 <= tier < 7 and abs(y - FIRST_Y - tier * STEP) <= 20:
                return block, column, tier
    return None


def load(forever, era):
    """The class trees' talents by 1.12 tab id, and the problems found (off-grid nodes, unplaced blocks)."""
    trees = {x["TraitTreeID"] for x in rows(forever, "TraitTreeXTraitCurrency")
             if x["TraitCurrencyID"] == TALENT_CURRENCY}
    definitions = {x["ID"]: x for x in rows(forever, "TraitDefinition")}
    entries = {x["ID"]: x for x in rows(forever, "TraitNodeEntry")}
    node_entries = defaultdict(list)
    for x in rows(forever, "TraitNodeXTraitNodeEntry"):
        node_entries[x["TraitNodeID"]].append(entries[x["TraitNodeEntryID"]])
    era_tab = {}
    for x in rows(era, "Talent"):
        for i in range(9):
            if x["SpellRank_%d" % i] != "0":
                era_tab[int(x["SpellRank_%d" % i])] = int(x["TabID"])

    # A tree of the currency with not one node on the grid is no class's (1058: nine nodes of a mage draft).
    on_grid = Counter(x["TraitTreeID"] for x in rows(forever, "TraitNode") if x["TraitTreeID"] in trees
                      and place(int(x["PosX"]), int(x["PosY"])))
    problems = ["tree %s: none of its nodes on the grid, left out" % tree for tree in sorted(trees - set(on_grid))]
    trees &= set(on_grid)
    blocks = defaultdict(list)  # (tree, block) -> talents
    nodes = {}
    for node in rows(forever, "TraitNode"):
        if node["TraitTreeID"] not in trees:
            continue
        spot = place(int(node["PosX"]), int(node["PosY"]))
        if spot is None:
            problems.append("node %s of tree %s off the grid at %s,%s" % (node["ID"], node["TraitTreeID"],
                                                                         node["PosX"], node["PosY"]))
            continue
        if len(node_entries[node["ID"]]) != 1:
            problems.append("node %s: %d entries (1.12 has no choices)" % (node["ID"], len(node_entries[node["ID"]])))
            continue
        entry = node_entries[node["ID"]][0]
        block, column, tier = spot
        talent = Talent(node["ID"], 0, tier, column, int(definitions[entry["TraitDefinitionID"]]["SpellID"]),
                        int(entry["MaxRanks"]))
        talent.definition = entry["TraitDefinitionID"]
        blocks[(node["TraitTreeID"], block)].append(talent)
        nodes[node["ID"]] = talent

    for edge in rows(forever, "TraitEdge"):
        if edge["Type"] == EDGE_REQUIRED and edge["RightTraitNodeID"] in nodes and edge["LeftTraitNodeID"] in nodes:
            nodes[edge["RightTraitNodeID"]].prerequisite = edge["LeftTraitNodeID"]

    tabs = {}
    for (tree, block), talents in sorted(blocks.items()):
        votes = Counter(era_tab[t.spell] for t in talents if t.spell in era_tab)
        if not votes:
            problems.append("tree %s block %d: no spell of Classic Era's talents to place it" % (tree, block))
            continue
        tab = votes.most_common(1)[0][0]
        if tab in tabs:
            problems.append("tree %s block %d: tab %d twice" % (tree, block, tab))
            continue
        for talent in talents:
            talent.tab = tab
        tabs[tab] = sorted(talents, key=lambda t: (t.tier, t.column))
    return tabs, nodes, problems


def assign_ids(tabs, era):
    """Talent ids: Classic Era's where its talent of that tab sits at the same tier and column (a client's saved
    layouts and our characters' talents keep meaning the same), new ones above 1.12's otherwise."""
    era_ids = {(int(x["TabID"]), int(x["TierID"]), int(x["ColumnIndex"])): int(x["ID"]) for x in rows(era, "Talent")}
    next_id = max(era_ids.values()) + 1
    for talents in tabs.values():
        for talent in talents:
            talent.id = era_ids.get((talent.tab, talent.tier, talent.column), 0)
            if not talent.id:
                talent.id, next_id = next_id, next_id + 1


def report(tabs, nodes, problems, forever, out):
    names = {x["ID"]: x["Name_lang"] for x in rows(forever, "SpellName")}
    tab_names = {int(x["ID"]): x["Name_lang"] for x in rows(forever, "TalentTab")}
    out.write("# WoW Forever's talents as 1.12 talents\n\nGenerated by `tools/forever/talents.py`: each tab's talents "
              "by tier and column, ranks, the spell all ranks are built from, and the talent it needs.\n\n")
    for problem in problems:
        out.write("- problem: %s\n" % problem)
    for tab, talents in sorted(tabs.items()):
        out.write("\n## %s (tab %d)\n\n| tier | column | talent | ranks | spell | needs |\n|---|---|---|---|---|---|\n"
                  % (tab_names.get(tab, "?"), tab))
        for t in talents:
            need = nodes[t.prerequisite] if t.prerequisite else None
            out.write("| %d | %d | %s | %d | %d | %s |\n" % (t.tier + 1, t.column + 1, names.get(str(t.spell), "?"),
                                                           t.ranks, t.spell, names.get(str(need.spell), "?") if need
                                                           else ""))


def main():
    if len(sys.argv) not in (3, 4):
        raise SystemExit(__doc__)
    tabs, nodes, problems = load(sys.argv[1], sys.argv[2])
    assign_ids(tabs, sys.argv[2])
    if len(sys.argv) == 4:
        with open(sys.argv[3], "w") as out:
            report(tabs, nodes, problems, sys.argv[1], out)
    print("%d tabs, %d talents, %d problems" % (len(tabs), sum(len(t) for t in tabs.values()), len(problems)))
    for problem in problems:
        print(problem)


if __name__ == "__main__":
    main()
