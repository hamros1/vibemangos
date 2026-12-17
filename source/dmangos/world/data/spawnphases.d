/// The placements in phases other than the normal world's alone (3.3.5a's; 2.4.3's one, the Bash'ir Phasing Device's
/// mana cells).
module dmangos.world.data.spawnphases;

import dmangos.log;
import dmangos.mysql : MySqlConnection;
import dmangos.world.objects : HighGuid, makeGuid;

/// Each such placement's phases, by its GUID without its entry.
package(dmangos.world) uint[ulong] loadSpawnPhaseMasks(MySqlConnection world)
{
    uint[ulong] masks;
    void load(string table)(HighGuid high)
    {
        foreach (row; world.query!("SELECT id, phase_mask FROM " ~ table ~ " WHERE phase_mask NOT IN (0, 1)")())
            masks[makeGuid(high, row.get!uint(0))] = row.get!uint(1);
    }

    load!"creature_spawn"(HighGuid.unit);
    load!"gameobject_spawn"(HighGuid.gameObject);
    if (masks.length)
        info!"loaded %s placements in other phases"(masks.length);
    return masks;
}
