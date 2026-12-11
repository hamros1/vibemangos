/**
 * The Classic realms' rules that change the world's data (`dmangos.world.core.classicchanges`), applied once to it
 * at load, before it is frozen.
 */
module dmangos.world.data.classicdata;

import dmangos.clientversion : isTbc;
import dmangos.world.character.loot : LootStoreItem;
import dmangos.world.core.classicchanges : ClassicChanges;
import dmangos.world.data.worlddata : WorldData;

/// 2.4.3's world bosses (Doom Lord Kazzak, Doomwalker) and Badge of Justice.
enum uint kazzak = 18_728, doomwalker = 17_711, badgeOfJustice = 29_434;

/**
 * The rules' changes to `data`; returns it.
 *
 * $(UL
 *   $(LI `badge_catch_up` (Burning Crusade Classic): Kazzak and Doomwalker drop `badge_catch_up` Badges of Justice.
 *        (The rest of the catch-up is 2.4.3's own data already: their loot binds when equipped, Primal Nether and
 *        Nether Vortex do not bind.))
 *   $(LI `unlimited_vendor_recipes` (Burning Crusade Classic): `unlimitedRecipes`.)
 *   $(LI `heroic_epic_gem_percent` (Burning Crusade Classic): `heroicEpicGems`.))
 */
WorldData applyClassicData(WorldData data, const ref ClassicChanges rules)
{
    if (rules.unlimitedVendorRecipes)
        unlimitedRecipes(data);
    static if (isTbc)
        if (rules.heroicEpicGemPercent)
            heroicEpicGems(data, rules.heroicEpicGemPercent);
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

/**
 * A vendor's recipe of limited supply is sold without limit, and binds when bought (bind on pickup), so it cannot be
 * sold on: Burning Crusade Classic's launch rule, as Blizzard's clarification was reported (Icy Veins' forum,
 * "Limited supply vendor recipes will be bind on pickup at launch"; players found Transmute: Primal Might unlimited on
 * the beta). Its other sources, if it has any, bind it too.
 */
private void unlimitedRecipes(WorldData data)
{
    import dmangos.world.character.inventory : bindWhenPickedUp;
    import dmangos.world.data.worlddata : ItemTemplate;

    enum uint recipe = 9;
    bool[uint] limited;
    foreach (lists; [&data.npcs.vendors, &data.npcs.vendorTemplates])
        foreach (_, ref wares; *lists)
            foreach (ref ware; wares)
                if (ware.maxCount)
                    if (const proto = ware.item in data.items)
                        if (proto.itemClass == recipe)
                        {
                            ware.maxCount = ware.incrTime = 0;
                            limited[ware.item] = true;
                        }
    foreach (item, _; limited)
    {
        ItemTemplate proto = data.items[item];
        proto.bonding = bindWhenPickedUp;
        data.items[item] = proto;
    }
}

/// 2.4.3's raw epic gems: Crimson Spinel, Empyrean Sapphire, Lionseye, Shadowsong Amethyst, Pyrestone, Seaspray
/// Emerald.
static immutable uint[6] epicGems = [32_227, 32_228, 32_229, 32_230, 32_231, 32_249];

/**
 * "All dungeon bosses now have a chance to drop epic gems in Heroic difficulty" (Burning Crusade Classic 2.5.3's
 * notes): each dungeon encounter's heroic creature (`instance_encounter`'s, through its `heroic_entry`) drops one of
 * `epicGems` at `percent` (ours: Blizzard gave no figure), a group of its own.
 */
static if (isTbc)
private void heroicEpicGems(WorldData data, uint percent)
{
    bool[uint] done;
    foreach (_, encounters; data.encounterCreatureById)
        foreach (encounter, boss; encounters)
            if (const heroic = boss in data.difficultyEntries[0])
                if (const template_ = *heroic in data.creatureTemplates)
                    if (template_.lootId && template_.lootId !in done)
                    {
                        done[template_.lootId] = true;
                        auto loot = data.loot.creature[template_.lootId];
                        const group = cast(ubyte) ((loot is null ? 0 : loot.groups.length) + 1);
                        foreach (gem; epicGems)
                        {
                            LootStoreItem row = {item: gem, chance: percent / cast(float) epicGems.length, group: group};
                            data.loot.creature.add(template_.lootId, row);
                        }
                    }
}
