#!/usr/bin/env python3
"""Our transmogrifiers' world database rows, for a realm with transmog on any client (`transmog`, or a Forever realm;
dmangos.world.character.transmog). Blizzard's deep dive recap (news.blizzard.com/en-us/article/24303313) puts a
transmogrifier "in certain cities". Ours, of our own names: one in Stormwind's bank and one in Orgrimmar's, where
players' guides put Blizzard's, each a banker's row (Olivia Burnside, Karus) for its looks and faction, six yards in
front of a banker, facing the counter. Gossip only: the server gives the menu (npchandlers). The bankers stand in the
same places in 1.12, 2.4.3 and 3.3.5a.

    tools/world/transmogrifiers.py | mariadb ... WORLD_DATABASE

Applied to a live world database, the edit triggers keep the rows through a re-import (tools/world/edits.py).
"""

# entry (the server's `transmogrifiers`), the banker whose row it takes, name, map, x, y, z, facing
TRANSMOGRIFIERS = [(9100002, 2455, "Aldric Vane", 0, -8929.90, 615.70, 99.606, 3.59),
                   (9100003, 3309, "Groma Threadhook", 1, 1621.58, -4377.83, 11.814, 0.30)]


def rows():
    """Our transmogrifiers' `creature_def` and `creature_spawn` rows (`TRANSMOGRIFIERS`), each spawn the def's id."""
    out = []
    for entry, look, name, map_id, x, y, z, facing in TRANSMOGRIFIERS:
        out += ["DROP TEMPORARY TABLE IF EXISTS transmogrifier;",
                "CREATE TEMPORARY TABLE transmogrifier AS SELECT * FROM creature_def WHERE id = %d;" % look,
                "UPDATE transmogrifier SET id = %d, name = '%s', subname = 'Transmogrifier', npc_flags = 1, "
                "gossip_menu_id = 0, script_name = '';" % (entry, name),
                "DELETE FROM creature_def WHERE id = %d;" % entry,
                "INSERT INTO creature_def SELECT * FROM transmogrifier;",
                "DROP TEMPORARY TABLE transmogrifier;",
                "DELETE FROM creature_spawn WHERE id = %d;" % entry,
                "INSERT INTO creature_spawn (id, def_id, map, x, y, z, orientation, wander_distance, movement_type) "
                "VALUES (%d, %d, %d, %.2f, %.2f, %.3f, %.2f, 0, 0);" % (entry, entry, map_id, x, y, z, facing)]
    return out


if __name__ == "__main__":
    print("\n".join(rows()))
