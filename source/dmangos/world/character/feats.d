/**
 * 3.3.5a: the achievement criteria's conditions that only the server can judge and that no dungeon's script or
 * battleground's rules know (`Achievements`, kinds 11 and 18): a killing made from a gun, a rider brought down, a kiss
 * with the right perfume on. Each is what its achievement's text asks.
 */
module dmangos.world.character.feats;

import dmangos.clientversion : isWotlk;
import dmangos.world.character.achievements : CountedOn;
import dmangos.world.character.player : PlayerState;
import dmangos.world.combat.unit : UnitKind;
import dmangos.world.core.map : Map;

/// The criteria judged here.
private immutable uint[] feats = [3929, 3931, 4227, 12_859, 6800, 7625, 7628, 7703, 7704, 9798, 12_068, 12_183];

/// Whether criterion `criterion` is judged here.
bool isFeat(uint criterion) pure nothrow @safe
{
    import std.algorithm.searching : canFind;

    return feats.canFind(criterion);
}

/// Whether criterion `criterion` (`isFeat`) holds for `player` on `map`, for what is counted (`on`).
bool featHolds(uint criterion, PlayerState player, Map map, CountedOn on)
{
    static if (isWotlk)
    {
        // Strand's cannon, the Isle's keep cannon and glaive throwers, Wintergrasp's tower cannon
        enum uint strandCannon = 27_894, keepCannon = 34_944, towerCannon = 28_366;
        enum uint glaiveThrower = 34_802, glaiveThrowerHorde = 35_273;
        const drives = vehicleOf(player, map);
        switch (criterion)
        {
        case 3929, 3931, 4227, 12_859: // "Flirt With Disaster": "put on your best perfume"
            foreach (aura; player.auras.list)
                if (aura.spell.id >= 70_233 && aura.spell.id <= 70_235)
                    return true;
            return false;
        case 6800: // "The Sickly Gazelle": "before they dismount"
            return mounted(on);
        case 7625, 7628: // "Artillery Veteran", "Artillery Expert"
            return drives == strandCannon;
        case 7703: // "Didn't Stand a Chance": "kill 20 mounted players using a tower cannon"
            return drives == towerCannon && mounted(on);
        case 7704: // "Vehicular Gnomeslaughter"
            return drives != 0;
        case 9798: // "Tilted!": a mounted duel at the Argent Tournament's rings
            return player.area == 4658 || (player.area >= 4669 && player.area <= 4673);
        case 12_068: // "Mowed Down"
            return drives == keepCannon;
        case 12_183: // "Glaive Grave"
            return drives == glaiveThrower || drives == glaiveThrowerHorde;
        default:
        }
    }
    return false;
}

// Whether what is counted is a player on its mount.
private bool mounted(CountedOn on)
{
    import dmangos.world.objects.updatefields : UNIT_FIELD_MOUNTDISPLAYID;

    return on.target && on.target.kind == UnitKind.player
        && on.target.session.state.values.get!UNIT_FIELD_MOUNTDISPLAYID != 0;
}

// The entry of the vehicle `player` sits in (0: none).
private uint vehicleOf(PlayerState player, Map map)
{
    import dmangos.world.objects : HighGuid, highGuidOf;

    const guid = player.movement.transportGuid;
    if (map is null || highGuidOf(guid) != HighGuid.vehicle)
        return 0;
    auto vehicle = map.creatureAt(guid);
    return vehicle is null || vehicle.seating is null || vehicle.seating.seatOf(player.guid) < 0 ? 0
        : vehicle.template_.entry;
}
