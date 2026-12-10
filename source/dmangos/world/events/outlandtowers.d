/**
 * 2.4.3's world PvP towers in Outland: Hellfire Peninsula's three, Zangarmarsh's two beacons, Terokkar Forest's five
 * spirit towers (world PvP's `towers`, after the Eastern Plaguelands' four). Their rules are world PvP's
 * (events/worldpvp.d); the sources are given with each.
 */
module dmangos.world.events.outlandtowers;

import dmangos.clientversion : isTbc;
import dmangos.world.events.worldpvp;

/// Hellfire Peninsula (2.4.3, map 530): The Overlook, the Stadium and Broken Hill. Their capture points (182174,
/// 182173, 182175: the same rules but 240 and 600 seconds), their map states (`AreaPOI.dbc`: neutral, the Alliance's,
/// the Horde's; the progressing and contested looks show the holder's), "Hellfire Fortifications"' credit (quests
/// 10106, 10110), their capture events (data 8 and 9), their texts (`broadcast_text`), their banners ("Tower Banners,
/// N/W/S") and their looks (`GameObjectArtKit.dbc`: `Hellfire_PVPFlags_{North,West,South}FortFlags{N,A,H}`).
enum TowerInfo[] hellfireTowers = isTbc ? [
    TowerInfo("The Overlook", 182_174, -184.889f, 3476.93f, 38.205f, [2482, 2480, 2481, 2480, 2481, 2480, 2481],
        19_028, [11_396, 11_395], [14_841, 14_842], zoneHellfirePeninsula, 530, hellfireRules, hellfireBar, [0, 0, 0],
        182_525, [63, 62, 61], 100),
    TowerInfo("The Stadium", 182_173, -290.016f, 3702.42f, 56.6729f, [2472, 2471, 2470, 2471, 2470, 2471, 2470],
        19_029, [11_388, 11_387], [14_843, 14_844], zoneHellfirePeninsula, 530, hellfireRules, hellfireBar, [0, 0, 0],
        183_515, [69, 67, 68], 100),
    TowerInfo("Broken Hill", 182_175, -471.462f, 3451.09f, 34.6432f, [2485, 2483, 2484, 2483, 2484, 2483, 2484],
        19_032, [11_404, 11_403], [14_845, 14_846], zoneHellfirePeninsula, 530, hellfireRules, hellfireBar, [0, 0, 0],
        183_514, [66, 65, 64], 100),
] : [];

/// Zangarmarsh (2.4.3): the East and the West Beacon. Their capture points (182522, 182523: a 60-yard radius, 300 to
/// 600 s, an 80% neutral band, each its own bar), their map states (`AreaPOI.dbc`) and the frame's (`WorldStateUI.dbc`
/// 153 to 158, by holder), their capture events (data 8 and 9); no quest credit, no text, no other banners.
enum TowerInfo[] zangarmarshBeacons = isTbc ? [
    TowerInfo("East Beacon", 182_522, 336.466f, 7340.26f, 41.4984f, [2646, 2644, 2645, 2644, 2645, 2644, 2645], 0,
        [11_805, 11_804], [0, 0], zoneZangarmarsh, 530, beaconRules, [2527, 2528, 2529], [2560, 2558, 2559], 0,
        [0, 0, 0], 0, [0, 0, 0]),
    TowerInfo("West Beacon", 182_523, 303.243f, 6841.36f, 40.1245f, [2652, 2650, 2651, 2650, 2651, 2650, 2651], 0,
        [11_807, 11_806], [0, 0], zoneZangarmarsh, 530, beaconRules, [2533, 2534, 2535], [2557, 2555, 2556], 0,
        [0, 0, 0], 0, [0, 0, 0]),
] : [];

/// Terokkar Forest (2.4.3): the Bone Wastes' five spirit towers. Their capture points (183104, 183411 .. 183414: a
/// 75-yard radius, superiority counted to 10, 60 to 120 s, an 80% neutral band, one bar), their map states
/// (`AreaPOI.dbc`), their capture events (data 8 and 9) and texts (`broadcast_text` 18285, 18286); no credit, no banners.
enum TowerInfo[] spiritTowers = isTbc ? [
    spiritTower(183_104, -3081.65f, 5335.03f, 17.1853f, [2681, 2683, 2682], [12_226, 12_225]),
    spiritTower(183_411, -2939.90f, 4788.73f, 18.9870f, [2686, 2684, 2685], [12_497, 12_496]),
    spiritTower(183_412, -3174.94f, 4440.97f, 16.2281f, [2690, 2688, 2689], [12_486, 12_487]),
    spiritTower(183_413, -3603.31f, 4529.15f, 20.9077f, [2696, 2694, 2695], [12_499, 12_498]),
    spiritTower(183_414, -3812.37f, 4899.30f, 17.7249f, [2693, 2691, 2692], [12_501, 12_500]),
] : [];

private TowerInfo spiritTower(uint point, float x, float y, float z, uint[3] looks, uint[2] events)
{
    const n = looks[0], a = looks[1], h = looks[2];
    return TowerInfo("Spirit Tower", point, x, y, z, [n, a, h, a, h, a, h], 0, events, [18_285, 18_286],
        zoneTerokkarForest, 530, CaptureRules(75, 1, 10, 60, 120, 80), [2623, 2625, 2624], [0, 0, 0], 0, [0, 0, 0], 0);
}
