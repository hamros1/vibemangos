#!/usr/bin/env python3
"""Our own creatures' world database rows (from 9,100,002, below the game masters' 10,000,000), each a banker's row
(Olivia Burnside, Karus) for its looks and faction, in Stormwind's and Orgrimmar's banks. Gossip only: the server gives
the menus (npchandlers). The bankers stand in the same places in 1.12, 2.4.3 and 3.3.5a.

- Transmogrifiers, for a realm with transmog on any client (`transmog`, or a Forever realm;
  dmangos.world.character.transmog). Blizzard's deep dive recap (news.blizzard.com/en-us/article/24303313) puts one
  "in certain cities"; ours stand where players' guides put Blizzard's, six yards in front of a banker, facing the
  counter.
- Group Finder boards, a Forever realm's (dmangos.world.social.groupfinder): three yards beside the transmogrifier.

    tools/world/own_npcs.py | mariadb ... WORLD_DATABASE

Applied to a live world database, the edit triggers keep the rows through a re-import (tools/world/edits.py).
"""

# entry (the server's `transmogrifiers`, `boards`), the banker whose row it takes, name, title, map, x, y, z, facing
NPCS = [(9100002, 2455, "Aldric Vane", "Transmogrifier", 0, -8929.90, 615.70, 99.606, 3.59),
        (9100003, 3309, "Groma Threadhook", "Transmogrifier", 1, 1621.58, -4377.83, 11.814, 0.30),
        (9100004, 2455, "Merrin Halloway", "Group Finder", 0, -8928.61, 613.00, 99.606, 3.59),
        (9100005, 3309, "Sarok Callfinder", "Group Finder", 1, 1620.70, -4374.95, 11.814, 0.30)]


def rows():
    """Our creatures' `creature_def` and `creature_spawn` rows (`NPCS`), each spawn the def's id."""
    out = []
    for entry, look, name, title, map_id, x, y, z, facing in NPCS:
        out += ["DROP TEMPORARY TABLE IF EXISTS transmogrifier;",
                "CREATE TEMPORARY TABLE transmogrifier AS SELECT * FROM creature_def WHERE id = %d;" % look,
                "UPDATE transmogrifier SET id = %d, name = '%s', subname = '%s', npc_flags = 1, "
                "gossip_menu_id = 0, script_name = '';" % (entry, name, title),
                "DELETE FROM creature_def WHERE id = %d;" % entry,
                "INSERT INTO creature_def SELECT * FROM transmogrifier;",
                "DROP TEMPORARY TABLE transmogrifier;",
                "DELETE FROM creature_spawn WHERE id = %d;" % entry,
                "INSERT INTO creature_spawn (id, def_id, map, x, y, z, orientation, wander_distance, movement_type) "
                "VALUES (%d, %d, %d, %.2f, %.2f, %.3f, %.2f, 0, 0);" % (entry, entry, map_id, x, y, z, facing)]
    return out


if __name__ == "__main__":
    print("\n".join(rows()))
