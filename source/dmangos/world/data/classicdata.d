/**
 * The Classic realms' rules that change the world's data (`dmangos.world.core.classicchanges`), applied once to it
 * at load, before it is frozen.
 */
module dmangos.world.data.classicdata;

import dmangos.world.character.loot : LootStoreItem;
import dmangos.world.core.classicchanges : ClassicChanges;
import dmangos.world.data.worlddata : WorldData;

/// 2.4.3's world bosses (Doom Lord Kazzak, Doomwalker) and Badge of Justice.
enum uint kazzak = 18_728, doomwalker = 17_711, badgeOfJustice = 29_434;

/**
 * `badge_catch_up` (Burning Crusade Classic): Kazzak and Doomwalker drop `badge_catch_up` Badges of Justice. (The
 * rest of the catch-up is 2.4.3's own data already: their loot binds when equipped, Primal Nether and Nether Vortex
 * do not bind.) Returns `data`.
 */
WorldData applyClassicData(WorldData data, const ref ClassicChanges rules)
{
    if (!rules.badgeCatchUp)
        return data;
    foreach (boss; [kazzak, doomwalker])
        if (const template_ = boss in data.creatureTemplates)
            if (template_.lootId)
            {
                LootStoreItem badges = {item: badgeOfJustice, mincountOrRef: rules.badgeCatchUp,
                    maxCount: cast(ubyte) rules.badgeCatchUp};
                data.loot.creature.add(template_.lootId, badges);
            }
    return data;
}
