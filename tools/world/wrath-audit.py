#!/usr/bin/env python3
"""Compares our 3.3.5a world with TrinityCore's and CMaNGOS's, and with the scripts this server has.

    wrath-audit.py OURS TRINITY CMANGOS [--write] [--show CHECK] -- CLIENT [ARGUMENT...]

CLIENT is the MariaDB client with its connection arguments. A finding is a line "check key" and means: look here. What
is known and waits, or is meant so, stands in wrath-audit-known.txt; a finding that does not stand there fails the
check, so that an import or a fix cannot lose something unseen; a known one no longer found fails too ("passes now":
take it off the list), so that the list only shrinks. --write records what there is now. --show prints one
check's findings with their names. Only what both references agree on counts, for each of them lacks things of its own.
"""
import argparse
import collections
import pathlib
import re
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
KNOWN = HERE / "wrath-audit-known.txt"
SOURCE = HERE.parent.parent / "source" / "dmangos"
SERVED = re.compile(r"@(?:creature|gameObject|instance|areaTrigger|item|spell|scriptedEvent|world)\(([^)]*)\)")
NEAR = 1.0  # yards within which two of a kind stand on one spot


class World:
    def __init__(self, client, name):
        self.client, self.name = client, name

    def rows(self, sql):
        run = subprocess.run([*self.client, "-N", "-B", self.name, "-e", sql], capture_output=True, text=True)
        if run.returncode:
            sys.exit(f"{self.name}: {run.stderr.strip()}")
        return [line.split("\t") for line in run.stdout.splitlines()]

    def pairs(self, sql):
        return {(int(a), int(b)) for a, b in self.rows(sql)}

    def names(self, sql):
        return {row[0].lower() for row in self.rows(sql)}


def served_names():
    names = set()
    for path in SOURCE.rglob("*.d"):
        for found in SERVED.finditer(path.read_text()):
            names |= set(re.findall(r'"(\w+)"', found[1]))
    return names


def served_by_id():
    """The spell scripts that name their spells themselves (`@spellIds`, `@tbcSpellIds`, `@wrathSpellIds`)."""
    attributes = re.compile(r"(?:@\w+(?:\([^()]*\))?\s*)+")
    names = set()
    for path in SOURCE.rglob("*.d"):
        for found in attributes.finditer(path.read_text()):
            if re.search(r"@(?:spellIds|tbcSpellIds|wrathSpellIds)\(", found[0]):
                names |= set(re.findall(r'"(\w+)"', found[0]))
    return names


def unserved(ours):
    """Creatures that stand in the world, whose script nobody wrote and whom no rows move either."""
    served = served_names()
    for entry, script, name in ours.rows(
            "SELECT d.id, d.script_name, d.name FROM creature_def d WHERE d.script_name <> '' AND d.script_name <> 'rule_driven' "
            "AND d.id IN (SELECT def_id FROM creature_spawn) AND d.id NOT IN (SELECT creature_def_id FROM creature_ai_event) "
            "AND d.id NOT IN (SELECT owner FROM creature_rule WHERE kind = 'creature')"):
        if script not in served:
            yield entry, f"{name} ({script})"


def unused(ours):
    """3.3.5a scripts of the server's that no row of the world names: nothing ever runs them."""
    named = set()
    for table in ("creature_def", "gameobject_def", "item_def", "instance_template", "world_template", "spell_script",
                  "event_script", "area_trigger_script", "achievement_criterion_condition"):
        named |= ours.names(f"SELECT DISTINCT script_name FROM {table}")
    for name in sorted(served_names() - served_by_id()):
        if "_wrath_" in name and name.lower() not in named:
            yield name, ""


def on_one_spot(ours, cmangos):
    """Two of the same creature on one spot, neither an event's nor a group's, nor wandering apart, where CMaNGOS has fewer."""
    theirs = collections.defaultdict(list)
    for entry, where, x, y, z in cmangos.rows("SELECT id, map, position_x, position_y, position_z FROM creature"):
        theirs[where, entry].append((float(x), float(y), float(z)))

    def both_have(where, entry, spot):
        return sum(max(abs(a - b) for a, b in zip(spot, other)) < NEAR for other in theirs[where, entry]) > 1

    cells = collections.defaultdict(list)
    for guid, entry, where, x, y, z, mask, phase, name in ours.rows(
            "SELECT s.id, s.def_id, s.map, s.x, s.y, s.z, s.spawn_mask, s.phase_mask, d.name FROM creature_spawn s "
            "JOIN creature_def d ON d.id = s.def_id WHERE s.movement_type <> 1 AND s.id NOT IN (SELECT creature_spawn_id FROM game_event_creature) "
            "AND s.id NOT IN (SELECT spawn_id FROM spawn_group_spawn)"):
        x, y, z = float(x), float(y), float(z)
        for other, ox, oy, oz, omask, ophase in [
                o for dx in (-1, 0, 1) for dy in (-1, 0, 1)
                for o in cells.get((where, entry, int(x // NEAR) + dx, int(y // NEAR) + dy), ())]:
            if max(abs(x - ox), abs(y - oy), abs(z - oz)) < NEAR and int(mask) & omask and int(phase) & ophase \
                    and not both_have(where, entry, (x, y, z)):
                yield f"{other}+{guid}", f"{name} ({entry}) on map {where} at {x:.0f} {y:.0f}"
        cells[where, entry, int(x // NEAR), int(y // NEAR)].append((guid, x, y, z, int(mask), int(phase)))


def missing(ours, trinity, cmangos, own_sql, trinity_sql, cmangos_sql):
    """Pairs both references have and we do not."""
    both = trinity.pairs(trinity_sql) & cmangos.pairs(cmangos_sql)
    for a, b in sorted(both - ours.pairs(own_sql)):
        yield f"{a}/{b}", ""


def checks(ours, trinity, cmangos):
    def placed(ours_table, their_table, also=""):
        return lambda: missing(ours, trinity, cmangos, f"SELECT DISTINCT map, def_id FROM {ours_table}{also}",
                               *[f"SELECT DISTINCT map, id FROM {their_table}"] * 2)

    one_of_several = (" UNION SELECT s.map, e.creature_def_id FROM creature_spawn_entry e "
                      "JOIN creature_spawn s ON s.id = e.creature_spawn_id")

    def quest_table(own, trinitys, mangos):
        return lambda: missing(ours, trinity, cmangos, f"SELECT DISTINCT {own[1]}, {own[2]} FROM {own[0]}",
                               f"SELECT DISTINCT id, quest FROM {trinitys} WHERE quest NOT IN "
                               "(SELECT entry FROM disables WHERE sourceType = 1)",
                               f"SELECT DISTINCT id, quest FROM {mangos}")

    places = lambda: ((name.replace(" ", "_"), "") for name in sorted(
        trinity.names("SELECT name FROM game_tele") & cmangos.names("SELECT name FROM game_tele")
        - ours.names("SELECT name FROM teleport_location")))
    return {
        "unserved-script": lambda: unserved(ours),
        "unused-script": lambda: unused(ours),
        "two-on-one-spot": lambda: on_one_spot(ours, cmangos),
        "creature-not-on-map": placed("creature_spawn", "creature", one_of_several),
        "object-not-on-map": placed("gameobject_spawn", "gameobject"),
        "quest-giver": quest_table(QUEST_TABLES[0], "creature_queststarter", "creature_questrelation"),
        "quest-finisher": quest_table(QUEST_TABLES[1], "creature_questender", "creature_involvedrelation"),
        "object-quest-giver": quest_table(QUEST_TABLES[2], "gameobject_queststarter", "gameobject_questrelation"),
        "object-quest-finisher": quest_table(QUEST_TABLES[3], "gameobject_questender", "gameobject_involvedrelation"),
        "recall-place": places,
    }


QUEST_TABLES = [("quest_starter_creature", "creature_def_id", "quest_id"),
                ("quest_finisher_creature", "creature_def_id", "quest_id"),
                ("quest_starter_gameobject", "gameobject_def_id", "quest_id"),
                ("quest_finisher_gameobject", "gameobject_def_id", "quest_id")]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("worlds", nargs=3, metavar=("OURS", "TRINITY", "CMANGOS"), help="the three databases")
    parser.add_argument("--write", action="store_true")
    parser.add_argument("--show")
    if "--" not in sys.argv:
        parser.error("the database client belongs behind --")
    split = sys.argv.index("--")
    options = parser.parse_args(sys.argv[1:split])
    worlds = [World(sys.argv[split + 1:], name) for name in options.worlds]
    known = set(KNOWN.read_text().split("\n")) - {""} if KNOWN.exists() else set()
    found, new, kinds = set(), [], checks(*worlds)
    for check in [options.show] if options.show else kinds:
        for key, what in kinds[check]():
            line = f"{check} {key}"
            found.add(line)
            if options.show:
                print(line, what)
            elif line not in known:
                new.append(f"{line} {what}".rstrip())
    if options.show:
        return 0
    if options.write:
        KNOWN.write_text("".join(f"{line}\n" for line in sorted(found)))
    counts = collections.Counter(line.split()[0] for line in found)
    gone = sorted(known - found)
    print("; ".join(f"{check} {counts[check]}" for check in kinds), f"; {len(gone)} known ones are gone", sep="")
    if options.write:
        return 0
    for line in gone[:40]:
        print(f"passes now, take it off {KNOWN.name}: {line}")
    if new:
        print("\n".join(new[:40]))
        print(f"{len(new)} new findings: fix them, or record them with --write if they are meant so")
    return 1 if new or gone else 0


if __name__ == "__main__":
    sys.exit(main())
