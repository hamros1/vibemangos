/**
 * World PvP of patch 1.12 ("Drums of War"): the four towers of the Eastern Plaguelands, and the Silithyst of Silithus.
 *
 * $(B The towers.) Northpass, Crown Guard, Eastwall and Plaguewood each have a capture point (a game object of type
 * 29, its rules in its template's data): a slider from 0 (the Horde's end) to 100 (the Alliance's), starting in the
 * middle, with a neutral band of 20 around it. PvP-flagged players alive and seen within 80 yards push it toward their
 * end, as fast as their side outnumbers the other (one more: the whole length in 1200 seconds; five or more: in 480).
 * A side takes the tower when the slider leaves the neutral band toward its end; a tower held loses its holder when the
 * slider is pushed back into the band. Each tower's state is on the zone map (seven world states, `AreaPOI.dbc`), the
 * towers held in the zone's frame, and the slider in the capture bar of those in range. Taking a tower: those of its
 * side counted there get 189 bonus honor and the tower's quest credit; the banners turn to its side
 * (`GameObjectArtKit.dbc`); the zone's defense channel is told. Each side holding towers has Echoes of Lordaeron in the zone and in Stratholme, a rank per tower held.
 * Crown Guard's graveyard is its holder's; Northpass's shrine (Lordaeron's Blessing) is its holder's; Plaguewood's
 * capture brings the flight master William Kielar, Eastwall's a squad that marches on Northpass (their database
 * scripts, `dbscripts_on_event`).
 *
 * $(B Silithyst.) Geysers in Silithus give Silithyst (an aura) to a player who opens one; a carrier who dies (or
 * mounts, or loses it otherwise but at its camp) drops it as a mound anyone may pick up. Brought to its side's camp (an
 * area trigger), it is turned in: Traces of Silithyst, Cenarion Circle reputation, a bonus honor unit, the quest credit,
 * and a count for its side. The first side
 * to 200 has Cenarion Favor in Silithus and Ahn'Qiraj until the other side reaches 200; the counts then start again.
 *
 * The state is one truth in a cluster: the world PvP service (`WorldPvpHost`, docs/SERVICES.md) moves the sliders,
 * counts the Silithyst and announces every change (`WorldPvp`, the whole state) to every node. Each node reports the
 * players it simulates near each tower (they may stand on several nodes' ground), and follows what it hears
 * (`WorldPvpFollower`): world states, buffs, banners, graveyard, rewards, and the capture events on the node that
 * simulates the tower. Neither zone's state outlived a restart in 1.12 (warcraft.wiki.gg "The Silithyst Must Flow":
 * "A server reboot will reset the battle"), so it is not saved: it moves with the service, and starts anew otherwise.
 * The rules and their sources are in docs/FORMULAS.md ("World PvP").
 */
module dmangos.world.events.worldpvp;

import std.typecons : Flag, No, Yes;

import core.time : Duration, seconds;

import dmangos.cluster.services : Call, Service, ServiceKind;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.battleground : defenseMessage;
import dmangos.protocol.worldstate : updateWorldState;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.data.clientdata : WorldSafeLocsEntry;
import dmangos.world.spells.auraapplication : applyAura;
import dmangos.world.events.wintergrasp;

/// A side, as an index.
enum PvpTeam : ubyte
{
    alliance,
    horde,
}

/// Who holds a tower (or is favored by the Cenarion Circle): nobody, or a side.
enum Holder : ubyte
{
    none,
    alliance,
    horde,
}

/// The holder that is `team`.
Holder holderOf(PvpTeam team) pure nothrow @nogc @safe
{
    return team == PvpTeam.alliance ? Holder.alliance : Holder.horde;
}

/// The team that is `holder` (not `none`).
PvpTeam teamOf(Holder holder) pure nothrow @nogc @safe
in (holder != Holder.none)
{
    return holder == Holder.alliance ? PvpTeam.alliance : PvpTeam.horde;
}

// ---------------------------------------------------------------------------------------------------
// The towers of the Eastern Plaguelands
// ---------------------------------------------------------------------------------------------------

/// The zones (`AreaTable.dbc`): the Eastern Plaguelands, Stratholme (the dungeon), the Fungal Vale (an area of the first).
enum uint zoneEasternPlaguelands = 139, zoneStratholme = 2017, areaFungalVale = 2258;

/// The map the towers are on (the Eastern Kingdoms).
enum uint towersMap = 0;

/// The towers: the Eastern Plaguelands' four, and 2.4.3's three of Hellfire Peninsula.
enum Tower : ubyte
{
    northpass,
    crownGuard,
    eastwall,
    plaguewood,
    overlook,
    stadium,
    brokenHill,
    eastBeacon,
    westBeacon,
    spiritTower1,
    spiritTower2,
    spiritTower3,
    spiritTower4,
    spiritTower5,
    wintergraspEastspark,   /// 3.3.5a: Wintergrasp's workshops' banners, in the order of `workshopStates`
    wintergraspWestspark,
    wintergraspSunkenRing,
    wintergraspBrokenTemple,
}

/// How many (1.12: the Eastern Plaguelands' four).
enum towerCount = isWotlk ? 18 : isTbc ? 14 : 4;

/// What the zone map shows of a tower: one of its seven world states (`AreaPOI.dbc`'s descriptions) is 1.
enum TowerLook : ubyte
{
    neutral,
    allianceContested,   /// the Alliance's, the slider last pushed toward the Horde
    hordeContested,
    allianceProgressing, /// the Alliance's, the slider last pushed toward its end (not there yet)
    hordeProgressing,
    alliance,
    horde,
}

/// A tower: its capture point, its world states, its quest credit and its capture events.
struct TowerInfo
{
    string name;
    uint capturePoint;        /// `gameobject_template` (type 29, `Doodad_BattlefieldBanner_State_Base_Plaguelands0N`)
    float x, y, z;            /// the capture point's spawn
    uint[TowerLook.max + 1] lookStates; /// the map's world states, by `TowerLook`
    uint questCredit;         /// `<TXT>... Capture Quest Doodad`: "Establishing New Outposts", "Bolstering Our Defenses"
    uint[2] capturedEvent;    /// the capture point's data 8 and 9, by team: `dbscripts_on_event` run when it is taken
    uint[2] takenText;        /// `broadcast_text`: "... has been taken by the Alliance/Horde!", by team
    uint zone = zoneEasternPlaguelands; /// its zone
    uint map = towersMap;               /// its map
    CaptureRules rules;                 /// its capture point's
    uint[3] barStates = [stateBarShown, stateBarSlider, stateBarNeutral]; /// its capture bar's (data 2, 3, 13)
    uint[3] holderStates;               /// world states set while each `Holder` holds it (none: 0)
    uint banner = towerBanner;          /// its other banners' template
    uint[3] artKits = bannerArtKits;    /// its banners' looks, by `Holder` (the capture point's are `bannerArtKits`)
    float bannerReach = bannerRange;    /// how far from the capture point they stand
    uint[3] pointKits = bannerArtKits;  /// the capture point's looks, by `Holder` (none: left as it is)
}

/// The four (the capture points' templates and spawns, `AreaPOI.dbc`, `quest_template` 9664/9665, `broadcast_text`).
/// Plaguewood's "Horde, Contested" (2367) has no point of interest in the client's data; its number is the gap in its
/// run of states.
immutable TowerInfo[towerCount] towers = [
    TowerInfo("Northpass Tower", 181_899, 3181.08f, -4379.36f, 174.123f, [2352, 2362, 2363, 2364, 2365, 2372, 2373],
        17_696, [10_699, 10_698], [13_630, 13_635]),
    TowerInfo("Crown Guard Tower", 182_096, 1860.85f, -3731.23f, 196.716f, [2355, 2374, 2375, 2376, 2377, 2378, 2379],
        17_689, [10_705, 10_704], [13_632, 13_633]),
    TowerInfo("Eastwall Tower", 182_097, 2574.51f, -4794.89f, 144.704f, [2361, 2359, 2360, 2357, 2358, 2354, 2356],
        17_690, [10_691, 10_692], [13_631, 13_636]),
    TowerInfo("Plaguewood Tower", 182_098, 2962.71f, -3042.31f, 154.789f, [2353, 2366, 2367, 2368, 2369, 2370, 2371],
        17_698, [10_701, 10_700], [13_629, 13_634]),
] ~ hellfireTowers ~ zangarmarshBeacons ~ spiritTowers ~ wintergraspWorkshopBanners;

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

/// 3.3.5a: Wintergrasp's four workshops in the field, each its banner a capture point (190475 Sunken Ring's, 190487
/// Broken Temple's, 194959 Eastspark's, 194962 Westspark's: an 80-yard radius, 60 to 120 s, superiority to 3 or 5,
/// an 80% band, one bar, its capture events data 8 and 9). Taken only in battle; what the map shows of them is
/// Wintergrasp's (`WintergraspState.buildingStates`), and a side's workshops set its vehicles.
enum TowerInfo[] wintergraspWorkshopBanners = isWotlk ? [
    wintergraspBanner("Eastspark Workshop", 194_959, 4398.08f, 2356.5f, 376.19f, 3, [21_565, 21_563]),
    wintergraspBanner("Westspark Workshop", 194_962, 4390.78f, 3304.09f, 372.429f, 5, [21_562, 21_560]),
    wintergraspBanner("Sunken Ring Workshop", 190_475, 4949.34f, 2432.59f, 320.177f, 3, [19_610, 19_609]),
    wintergraspBanner("Broken Temple Workshop", 190_487, 4948.52f, 3342.34f, 376.875f, 5, [19_612, 19_611]),
] : [];

private TowerInfo wintergraspBanner(string name, uint point, float x, float y, float z, uint most, uint[2] events)
{
    return TowerInfo(name, point, x, y, z, [0, 0, 0, 0, 0, 0, 0], 0, events, [0, 0], zoneWintergrasp, mapNorthrend,
        CaptureRules(80, 1, most, 60, 120, 80), [3501, 3502, 3508], [0, 0, 0], 0, [0, 0, 0], 0, [0, 0, 0]);
}

private TowerInfo spiritTower(uint point, float x, float y, float z, uint[3] looks, uint[2] events)
{
    const n = looks[0], a = looks[1], h = looks[2];
    return TowerInfo("Spirit Tower", point, x, y, z, [n, a, h, a, h, a, h], 0, events, [18_285, 18_286],
        zoneTerokkarForest, 530, CaptureRules(75, 1, 10, 60, 120, 80), [2623, 2625, 2624], [0, 0, 0], 0, [0, 0, 0], 0);
}

/**
 * Terokkar's rules (warcraft.wiki.gg "Spirit Towers": a side that holds all five has them for six hours, then they
 * are neutral again): Blessing of Auchindoun meanwhile, in the forest and Auchindoun's dungeons (its tooltip: "Allows
 * the capture of Spirit Shards", which drop there: Shadow Labyrinth, Auchenai Crypts, Sethekk Halls, Mana-Tombs). The
 * texts when a side loses a tower (18288 the Alliance, 18287 the Horde). The frame (`WorldStateUI.dbc` 161, 162,
 * 168, 169): the towers each side holds (while 2620), or the side that has them and the time left (hours, tens of
 * minutes, minutes).
 */
enum uint zoneTerokkarForest = 3519;
/// ditto
enum uint terokkarLockSeconds = 6 * 60 * 60;
/// ditto
immutable uint[] auchindounZones = [3519, 3789, 3790, 3791, 3792];
/// ditto
enum uint spellBlessingOfAuchindoun = 33_377;
/// ditto
immutable uint[2] spiritTowerLostText = [18_288, 18_287];
/// ditto
enum uint stateSpiritCounts = 2620, stateSpiritAlliance = 2621, stateSpiritHorde = 2622, stateSpiritHours = 2509,
    stateSpiritTens = 2512, stateSpiritMinutes = 2510;
/// ditto
immutable uint[2] stateSpiritLocked = [2767, 2768];

/// The beacons' capture rules.
enum CaptureRules beaconRules = CaptureRules(60, 1, 5, 300, 600, 80);

/// Zangarmarsh's zone.
enum uint zoneZangarmarsh = 3521;

/**
 * Twin Spire Ruins: a side that holds both beacons gets a battle standard from its field scout (`gossip_menu` 7724,
 * 7722: `Battle Standard` 32430 the Alliance's, 32431 the Horde's) and plants it at the ruins' banner: the graveyard
 * (`WorldSafeLocs.dbc` 969, "Zangarmarsh, PvP GY") is the side's, closed while nobody's, and the side's players in the
 * zone have Twin Spire Blessing. Its banners show its holder (182529 nobody's, 182527 the Alliance's, 182528 the
 * Horde's); the map shows it (`AreaPOI.dbc`: 2647 .. 2649 by holder) and whether each scout gives a standard (2655,
 * 2658 the Alliance's and the Horde's when they do; 2656, 2657 when not).
 */
immutable uint[2] battleStandards = [32_430, 32_431];
/// ditto
enum uint twinSpireGraveyard = 969, spellTwinSpireBlessing = 33_779;
/// ditto
immutable uint[3] twinSpireBanners = [182_529, 182_527, 182_528];
/// ditto
immutable uint[3] stateTwinSpire = [2647, 2648, 2649];
/// ditto
immutable uint[2] stateScoutReady = [2655, 2658], stateScoutWaiting = [2656, 2657];

/// Hellfire's capture points' rules and bar (182173 .. 182175's data).
enum CaptureRules hellfireRules = CaptureRules(80, 1, 5, 240, 600, 20);
/// ditto
enum uint[3] hellfireBar = [2473, 2474, 2475];

/// Hellfire Peninsula's zone, and those of Hellfire Citadel's dungeons where Hellfire Superiority also holds (the
/// Ramparts, the Blood Furnace, the Shattered Halls, Magtheridon's Lair: the cores' estimate of its reach).
enum uint zoneHellfirePeninsula = 3483;
/// ditto
immutable uint[] hellfireSuperiorityZones = [3483, 3562, 3713, 3714, 3836];
/// Hellfire Superiority (+5% damage), by team, while its side holds all three.
immutable uint[2] hellfireSuperiority = [32_071, 32_049];
/// Hellfire's world states (`WorldStateUI.dbc` 140, 141): the towers each side holds, shown while 2490, 2489 are set.
enum uint stateHellfireAlliance = 2476, stateHellfireHorde = 2478, stateHellfireShownAlliance = 2490,
    stateHellfireShownHorde = 2489;


/// "All four towers are now in control of the Alliance/Horde!" (`broadcast_text`), by team.
immutable uint[2] allTowersText = [13_638, 13_637];

/**
 * The capture points' rules, their templates' data (all four the same): the radius (data 0), the least and the most
 * superiority that counts (14, 15), the time the slider takes over its whole length at the most and at the least (16,
 * 17), the neutral band's width in percent (12) and the slider's start (20).
 */
enum float captureRadius = 80;
/// ditto
enum uint minSuperiority = 1, maxSuperiority = 5;
/// ditto
enum uint minCaptureSeconds = 480, maxCaptureSeconds = 1200;
/// ditto
enum uint neutralPercent = 20;
/// ditto
enum float sliderStart = 50;
/// A capture point's rules (its template's data): the radius (0), the least and the most superiority that counts (14,
/// 15), the slider's whole length in seconds at the most and at the least (16, 17), the neutral band's width (12).
struct CaptureRules
{
    float radius = captureRadius;
    uint minSuperiority = .minSuperiority, maxSuperiority = .maxSuperiority;
    uint fastest = minCaptureSeconds, slowest = maxCaptureSeconds;
    uint neutral = neutralPercent;
}

/// The slider's ends: the Alliance's, the Horde's.
enum float sliderAlliance = 100, sliderHorde = 0;
/// The neutral band (50 ± 10).
enum float neutralLow = sliderStart - neutralPercent / 2, neutralHigh = sliderStart + neutralPercent / 2;

/// The zone's world states: the towers each side holds (`WorldStateUI.dbc` 136, 137), and the capture bar (138): shown,
/// the slider, the neutral band.
enum uint stateTowersAlliance = 2327, stateTowersHorde = 2328;
/// ditto
enum uint stateBarShown = 2426, stateBarSlider = 2427, stateBarNeutral = 2428;

/// Bonus honor to each of the side's players counted at a tower it takes (warcraft.wiki.gg "A Game of Towers").
enum uint captureHonor = 189;

/// The banners' looks (`GameObjectArtKit.dbc`: `BattlefieldBanner_State_Flag{H,A,N}_Plaguelands`), by holder.
immutable uint[3] bannerArtKits = [21, 2, 1];

/// The towers' other banners (`Tower Banner`, two at each tower), turned with the capture point.
enum uint towerBanner = 182_106;
/// How near its capture point a tower's banners stand.
enum float bannerRange = 60;

/// Echoes of Lordaeron, by team and towers held (1 to 4): the Alliance's (`INV_BannerPVP_02`), the Horde's (`_01`).
immutable uint[4][2] echoesOfLordaeron = [[11_413, 11_414, 11_415, 1386], [30_880, 30_683, 30_682, 29_520]];

/// Crown Guard Tower's graveyard (`WorldSafeLocs.dbc` "Eastern Plaguelands, Graveyard CG Tower").
enum uint crownGuardGraveyard = 927;

/// Northpass's shrine of Lordaeron's Blessing (`Lordaeron Shrine`), by team: its spawn (not in the world by default)
/// and its template (faction templates 1315, the Alliance's; 1314, the Horde's).
immutable uint[2] shrineSpawns = [80_005, 80_004];
/// ditto
immutable uint[2] shrineEntries = [181_682, 181_955];

/// The flight master Plaguewood's capture brings (`Spectral Gryphon Master`), and Eastwall's squads (a commander and
/// soldiers for the Alliance, a veteran and fighters for the Horde), whom a lost tower takes away.
enum uint williamKielar = 17_209;
/// ditto
immutable uint[2][2] eastwallSquads = [[17_635, 17_647], [17_995, 17_996]];
/// The flight master's faction by his side: his template's (84, the Alliance's: `FactionTemplate.dbc`), and its Horde
/// counterpart (83).
immutable uint[2] flightMasterFactions = [84, 83];

/// A tower's state: its slider, its holder, the way the slider last moved (1 toward the Alliance, -1 toward the Horde),
/// and how often it was taken (each taking rewarded once, wherever it is heard).
struct TowerState
{
    float slider = sliderStart;
    Holder holder;
    byte pushed;
    uint taken;

    /// What the map shows of it: nobody's in the neutral band; a side's beyond it, held at the end, progressing toward
    /// it, contested when the other side last pushed.
    TowerLook look() const pure nothrow @nogc @safe
    {
        final switch (holder)
        {
        case Holder.alliance:
            return slider >= sliderAlliance ? TowerLook.alliance
                : pushed < 0 ? TowerLook.allianceContested : TowerLook.allianceProgressing;
        case Holder.horde:
            return slider <= sliderHorde ? TowerLook.horde
                : pushed > 0 ? TowerLook.hordeContested : TowerLook.hordeProgressing;
        case Holder.none:
            return TowerLook.neutral;
        }
    }

    /// The slider as the capture bar shows it (a whole percent).
    uint shownSlider() const pure nothrow @nogc @safe
    {
        return cast(uint)(slider + 0.5f);
    }

    /**
     * `seconds` pass with `alliance` and `horde` players counted in range: the side that outnumbers the other by at
     * least `minSuperiority` pushes the slider, faster the more it does (up to `maxSuperiority`). What changed hands.
     */
    TowerChange advance(uint alliance, uint horde, double seconds, const CaptureRules rules = CaptureRules.init)
        pure nothrow @nogc @safe
    {
        const minSuperiority = rules.minSuperiority, maxSuperiority = rules.maxSuperiority;
        const slowest = rules.slowest, fastest = rules.fastest;
        const neutralLow = sliderStart - rules.neutral / 2.0f, neutralHigh = sliderStart + rules.neutral / 2.0f;
        TowerChange change;
        const lead = cast(long) alliance - cast(long) horde;
        const superiority = lead < 0 ? -lead : lead;
        if (superiority < minSuperiority || seconds <= 0)
            return change;
        const s = superiority > maxSuperiority ? maxSuperiority : superiority;
        const whole = slowest - double(slowest - fastest) * (s - minSuperiority) / (maxSuperiority - minSuperiority);
        const step = (sliderAlliance - sliderHorde) * seconds / whole;
        float next = slider + (lead > 0 ? step : -step);
        slider = next > sliderAlliance ? sliderAlliance : next < sliderHorde ? sliderHorde : next;
        pushed = lead > 0 ? 1 : -1;

        // Pushed back into the neutral band, it is nobody's; out of it, the side's it went toward.
        if ((holder == Holder.alliance && slider <= neutralHigh) || (holder == Holder.horde && slider >= neutralLow))
        {
            change.lost = holder;
            holder = Holder.none;
        }
        if (holder == Holder.none && (slider > neutralHigh || slider < neutralLow))
        {
            holder = slider > neutralHigh ? Holder.alliance : Holder.horde;
            change.taken = holder;
            ++taken;
        }
        return change;
    }
}

/// What a tower's `advance` did: the side that lost it, the side that took it (each `none` if not).
struct TowerChange
{
    Holder lost, taken;
}

// ---------------------------------------------------------------------------------------------------
// Silithyst
// ---------------------------------------------------------------------------------------------------

/// The zones where Cenarion Favor holds: Silithus, the Ahn'Qiraj raids (the temple, the ruins) and their gates (a zone
/// of its own in Silithus).
enum uint zoneSilithus = 1377, zoneTempleOfAhnQiraj = 3428, zoneRuinsOfAhnQiraj = 3429, zoneGatesOfAhnQiraj = 3478;

/// The map Silithus is on (Kalimdor).
enum uint silithusMap = 1;

/// The spells: carrying it (`Silithyst`), turned in (`Traces of Silithyst`), the winners' `Cenarion Favor`, and dropping
/// it (`Sillithus Flag Drop (DND)`: a mound, 181597, for three minutes).
enum uint spellSilithyst = 29_519, spellTracesOfSilithyst = 29_534, spellCenarionFavor = 30_754,
    spellSilithystDrop = 29_533;

/// The game objects that give it: a geyser (spawned, back after its respawn time), a mound (a carrier's drop).
enum uint silithystGeyser = 181_598, silithystMound = 181_597;

/// The camps' area triggers (`AreaTrigger.dbc` 4162 at the Alliance's flag stand, 4168 at the Horde's), by team.
immutable uint[2] turnInTriggers = [4162, 4168];

/// Their quest credit (`Silithus Dust Turnin Quest Doodad`, "Scouring the Desert" 9419 and 9422), by team.
immutable uint[2] turnInCredit = [17_090, 18_199];

/// Each turn-in's reward (warcraft.wiki.gg "The Silithyst Must Flow": "20 Cenarion Circle reputation, 1 Honor Point"):
/// reputation with faction 609, and a bonus honor unit at the player's level.
enum uint factionCenarionCircle = 609;
/// ditto
enum int silithystReputation = 20;
/// ditto
enum uint silithystHonorUnits = 1;

/// The turn-ins a side needs (warcraft.wiki.gg "The Silithyst Must Flow": "The first faction to collect 200").
enum uint silithystGoal = 200;

/// The world states (`WorldStateUI.dbc` 126, 127: "%2313w/%2317w", "%2314w/%2317w"): each side's count, the goal.
immutable uint[2] stateSilithystCollected = [2313, 2314];
/// ditto
enum uint stateSilithystGoal = 2317;

/**
 * The camps' announcers (`creature` 43205 Marshal Bluewall, 43204 General Kirika: "Scouring the Desert"'s givers), by
 * team, and where they stand; what each says as its side's count reaches a quarter, half and three quarters of the goal
 * (`broadcast_text` 13479 .. 13481 the Alliance's, 13476 .. 13478 the Horde's) and when it wins (13470, 13469).
 */
immutable uint[2] silithusAnnouncers = [17_080, 17_079];
/// ditto
immutable float[3][2] silithusAnnouncerAt = [[-7144.34f, 1377.83f, 3.26f], [-7573.79f, 769.70f, -17.66f]];
/// ditto
immutable uint[3][2] silithystProgressTexts = [[13_479, 13_480, 13_481], [13_476, 13_477, 13_478]];
/// ditto
immutable uint[2] silithystVictoryTexts = [13_470, 13_469];
/// "The Alliance (Horde) has collected 200 silithyst!" (`mangos_string` 1636, 1635: CMaNGOS's `LANG_OPVP_SI_CAPTURE_*`),
/// in Silithus's defense channel, by team.
immutable uint[2] silithystCapturedStrings = [1636, 1635];

/// Which of `silithystProgressTexts` a count of `collected` calls for (0 .. 2), or -1: a quarter, half, three quarters.
int silithystProgress(uint collected) pure nothrow @nogc @safe
{
    foreach (i, at; [silithystGoal / 4, silithystGoal / 2, silithystGoal - silithystGoal / 4])
        if (collected == at)
            return cast(int) i;
    return -1;
}

/// Silithus's race.
struct SilithusState
{
    uint[2] collected;   /// by team
    Holder favored;      /// the side that won the last race: Cenarion Favor is its
    uint races;          /// how many were won

    /// A turn-in for `team`: counted; at the goal the side is favored and a new race begins. Whether it won.
    bool turnIn(PvpTeam team) pure nothrow @nogc @safe
    {
        if (++collected[team] < silithystGoal)
            return false;
        favored = holderOf(team);
        collected = [0, 0];
        ++races;
        return true;
    }
}

// ---------------------------------------------------------------------------------------------------
// The whole state
// ---------------------------------------------------------------------------------------------------

/// World PvP's state: what the service keeps and announces, and every node follows. Plain data.
struct WorldPvp
{
    TowerState[towerCount] towers;
    SilithusState silithus;
    Holder twinSpire; /// Twin Spire Ruins' holder (2.4.3)
    Holder spiritLock; /// the side that holds Terokkar's spirit towers for now (2.4.3)
    uint spiritLockLeft; /// ditto, its seconds left
    WintergraspState wintergrasp; /// (3.3.5a)

    /// A copy of its own.
    WorldPvp dup() const pure nothrow @safe
    {
        WorldPvp copy = {towers, silithus, twinSpire, spiritLock, spiritLockLeft, wintergrasp.dup};
        return copy;
    }

    /// Whether `tower`'s slider may move: not a spirit tower while they are held.
    /// 3.3.5a: Wintergrasp's workshops and their banners (`followWorkshopBanners`); whether one changed hands.
    bool wintergraspWorkshops(Flag!"anew" anew) pure nothrow @safe
    {
        static if (isWotlk)
            return wintergrasp.followWorkshopBanners(towers[Tower.wintergraspEastspark .. $], anew);
        else
            return false;
    }

    bool capturable(size_t tower) const pure nothrow @nogc @safe
    {
        if (.towers[tower].zone == zoneWintergrasp) // Wintergrasp's workshops: in battle
            return wintergrasp.battling;
        return spiritLock == Holder.none || .towers[tower].zone != zoneTerokkarForest;
    }

    /// `seconds` of the spirit towers' hold pass: held when a side has all five, neutral again when it ends.
    /// Whether it changed (or the minutes shown did).
    bool spiritTowersPass(uint seconds) pure nothrow @nogc @safe
    {
        static if (isTbc)
        {
            if (spiritLock == Holder.none)
            {
                foreach (team; [PvpTeam.alliance, PvpTeam.horde])
                    if (held(team, zoneTerokkarForest) == towersIn(zoneTerokkarForest))
                    {
                        spiritLock = holderOf(team);
                        spiritLockLeft = terokkarLockSeconds;
                        return true;
                    }
                return false;
            }
            const minutes = (spiritLockLeft + 59) / 60;
            spiritLockLeft = seconds >= spiritLockLeft ? 0 : spiritLockLeft - seconds;
            if (spiritLockLeft == 0)
            {
                spiritLock = Holder.none;
                foreach (i, ref t; towers)
                    if (.towers[i].zone == zoneTerokkarForest)
                        t = TowerState.init;
                return true;
            }
            return (spiritLockLeft + 59) / 60 != minutes;
        }
        else
            return false;
    }

    /// Whether a player of `team` in `zone` has Blessing of Auchindoun.
    bool auchindoun(PvpTeam team, uint zone) const pure nothrow @nogc @safe
    {
        import std.algorithm.searching : canFind;

        return spiritLock == holderOf(team) && auchindounZones.canFind(zone);
    }

    /// Whether `team`'s field scout gives a battle standard: it holds both beacons, and not yet the ruins.
    bool standardsGiven(PvpTeam team) const pure nothrow @nogc @safe
    {
        static if (isTbc)
            return held(team, zoneZangarmarsh) == towersIn(zoneZangarmarsh) && twinSpire != holderOf(team);
        else
            return false;
    }

    /// A battle standard of `team` planted at the ruins: theirs if its scout gives them. Whether it changed.
    bool plant(PvpTeam team) pure nothrow @nogc @safe
    {
        if (!standardsGiven(team))
            return false;
        twinSpire = holderOf(team);
        return true;
    }

    /// The towers `team` holds in `zone`.
    uint held(PvpTeam team, uint zone = zoneEasternPlaguelands) const pure nothrow @nogc @safe
    {
        uint n;
        foreach (i, ref t; towers)
            n += .towers[i].zone == zone && t.holder == holderOf(team);
        return n;
    }

    /// The Hellfire Superiority a player of `team` in `zone` has (its side holds all three towers); 0 for none.
    uint superiority(PvpTeam team, uint zone) const pure nothrow @nogc @safe
    {
        import std.algorithm.searching : canFind;

        static if (isTbc)
            if (hellfireSuperiorityZones.canFind(zone)
                    && held(team, zoneHellfirePeninsula) == towersIn(zoneHellfirePeninsula))
                return hellfireSuperiority[team];
        return 0;
    }

    /// Whether `zone` is where Echoes of Lordaeron hold.
    static bool echoesZone(uint zone) pure nothrow @nogc @safe
    {
        return zone == zoneEasternPlaguelands || zone == zoneStratholme;
    }

    /// Whether `zone` is where Cenarion Favor holds.
    static bool favorZone(uint zone) pure nothrow @nogc @safe
    {
        return zone == zoneSilithus || zone == zoneTempleOfAhnQiraj || zone == zoneRuinsOfAhnQiraj
            || zone == zoneGatesOfAhnQiraj;
    }

    /// The rank of Echoes of Lordaeron a player of `team` has in `zone`; 0 for none.
    uint echoes(PvpTeam team, uint zone) const pure nothrow @nogc @safe
    {
        const n = held(team);
        return echoesZone(zone) && n ? echoesOfLordaeron[team][n - 1] : 0;
    }

    /// Whether a player of `team` in `zone` has Twin Spire Blessing.
    bool blessed(PvpTeam team, uint zone) const pure nothrow @nogc @safe
    {
        return isTbc && zone == zoneZangarmarsh && twinSpire == holderOf(team);
    }

    /// Whether a player of `team` in `zone` has Cenarion Favor.
    bool favor(PvpTeam team, uint zone) const pure nothrow @nogc @safe
    {
        return favorZone(zone) && silithus.favored == holderOf(team);
    }

    /// Whether game object spawn `guid` is one world PvP brings and takes away (Northpass's shrines).
    static bool follows(uint guid) pure nothrow @nogc @safe
    {
        return guid == shrineSpawns[0] || guid == shrineSpawns[1];
    }

    /// Whether such a spawn is in the world now: a shrine while its side holds Northpass.
    bool spawnUp(uint guid) const pure nothrow @nogc @safe
    {
        foreach (ubyte team, spawn; shrineSpawns)
            if (guid == spawn)
                return towers[Tower.northpass].holder == holderOf(cast(PvpTeam) team);
        return true;
    }

    /// Whether a Twin Spire Ruins banner of template `entry` is up: the one of its holder.
    bool twinSpireBannerUp(uint entry) const pure nothrow @nogc @safe
    {
        return twinSpireBanners[twinSpire] == entry;
    }

    /// Crown Guard's graveyard's team (`game_graveyard_zone.faction`: 469 the Alliance, 67 the Horde), or closed (1).
    uint crownGuardGraveyardTeam() const pure nothrow @nogc @safe
    {
        final switch (towers[Tower.crownGuard].holder)
        {
        case Holder.alliance:
            return imported!"dmangos.world.data.clientdata".allianceTeamFaction;
        case Holder.horde:
            return imported!"dmangos.world.data.clientdata".hordeTeamFaction;
        case Holder.none:
            return 1;
        }
    }

    /// The map states of `zone`'s towers: each state on if it is its tower's look (a state may serve several looks).
    uint[2][] towerLooks(uint zone) const pure @safe
    {
        uint[2][] states;
        foreach (i, ref t; towers)
        {
            if (.towers[i].zone != zone)
                continue;
            uint[uint] on;
            foreach (look, id; .towers[i].lookStates)
                on[id] = on.get(id, 0) | (t.look == look ? 1u : 0u);
            foreach (look, id; .towers[i].lookStates)
                if (auto v = id in on)
                {
                    states ~= [id, *v];
                    on.remove(id);
                }
            foreach (holder, id; .towers[i].holderStates)
                if (id)
                    states ~= [id, t.holder == holder ? 1u : 0u];
        }
        return states;
    }

    /// The capture bars of `zone`'s towers: the one of tower `near` (-1 for none) shown with its slider, the others
    /// hidden (a bar several towers share counted once).
    uint[2][] captureBars(uint zone, int near) const pure @safe
    {
        uint[2][] states;
        uint[] seen;
        foreach (i, ref info; .towers)
        {
            import std.algorithm.searching : canFind;

            if (info.zone != zone || seen.canFind(info.barStates[0]))
                continue;
            seen ~= info.barStates[0];
            const shown = near >= 0 && .towers[near].barStates[0] == info.barStates[0];
            const rules = shown ? .towers[near].rules : info.rules;
            states ~= [info.barStates[0], shown ? 1u : 0u];
            states ~= [info.barStates[1], shown ? towers[near].shownSlider : cast(uint) sliderStart];
            states ~= [info.barStates[2], rules.neutral];
        }
        return states;
    }

    /**
     * The world states a player in `zone` sees (`SMSG_INIT_WORLD_STATES`): in the Eastern Plaguelands the towers held,
     * every tower's map state, and the capture bar (shown at tower `near`, -1 for none); in Silithus the counts and the
     * goal. Elsewhere none.
     */
    uint[2][] worldStates(uint zone, int near) const pure @safe
    {
        uint[2][] states;
        if (isWotlk && zone == zoneWintergrasp)
            states ~= wintergrasp.worldStates() ~ captureBars(zone, near);
        else if (zone == zoneEasternPlaguelands)
        {
            states ~= [stateTowersAlliance, held(PvpTeam.alliance)];
            states ~= [stateTowersHorde, held(PvpTeam.horde)];
            states ~= towerLooks(zone) ~ captureBars(zone, near);
        }
        else if (isTbc && zone == zoneHellfirePeninsula)
        {
            states ~= [stateHellfireShownAlliance, 1u];
            states ~= [stateHellfireShownHorde, 1u];
            states ~= [stateHellfireAlliance, held(PvpTeam.alliance, zone)];
            states ~= [stateHellfireHorde, held(PvpTeam.horde, zone)];
            states ~= towerLooks(zone) ~ captureBars(zone, near);
        }
        else if (isTbc && zone == zoneZangarmarsh)
        {
            states ~= towerLooks(zone) ~ captureBars(zone, near);
            foreach (holder, id; stateTwinSpire)
                states ~= [id, twinSpire == holder ? 1u : 0u];
            foreach (team; [PvpTeam.alliance, PvpTeam.horde])
            {
                states ~= [stateScoutReady[team], standardsGiven(team) ? 1u : 0u];
                states ~= [stateScoutWaiting[team], standardsGiven(team) ? 0u : 1u];
            }
        }
        else if (isTbc && zone == zoneTerokkarForest)
        {
            states ~= towerLooks(zone) ~ captureBars(zone, near);
            states ~= [stateSpiritCounts, spiritLock == Holder.none ? 1u : 0u];
            states ~= [stateSpiritAlliance, held(PvpTeam.alliance, zone)];
            states ~= [stateSpiritHorde, held(PvpTeam.horde, zone)];
            foreach (team; [PvpTeam.alliance, PvpTeam.horde])
                states ~= [stateSpiritLocked[team], spiritLock == holderOf(team) ? 1u : 0u];
            const minutes = (spiritLockLeft + 59) / 60;
            states ~= [stateSpiritHours, minutes / 60];
            states ~= [stateSpiritTens, minutes % 60 / 10];
            states ~= [stateSpiritMinutes, minutes % 10];
        }
        else if (towersIn(zone))
            states ~= towerLooks(zone) ~ captureBars(zone, near);
        else if (zone == zoneSilithus)
        {
            states ~= [stateSilithystCollected[0], silithus.collected[0]];
            states ~= [stateSilithystCollected[1], silithus.collected[1]];
            states ~= [stateSilithystGoal, silithystGoal];
        }
        return states;
    }
}

/// The tower whose capture point is within `captureRadius` of (`x`, `y`, `z`) on `map`; -1 if none.
int towerInRange(uint map, float x, float y, float z) pure nothrow @nogc @safe
{
    foreach (i, ref t; towers)
        if (t.map == map && (t.x - x) ^^ 2 + (t.y - y) ^^ 2 + (t.z - z) ^^ 2 <= t.rules.radius ^^ 2)
            return cast(int) i;
    return -1;
}

/// How many towers `zone` has.
uint towersIn(uint zone) pure nothrow @nogc @safe
{
    uint n;
    foreach (ref t; towers)
        n += t.zone == zone;
    return n;
}

// --- tests: the rules ---

// A tower taken alone: one player's lead moves the slider the whole length in 1200 s, so out of the neutral band (10
// from the middle) in 120 s; five players' in 480 s (48 s out of the band). Taken there; the map shows it progressing
// to the end, held there.
unittest
{
    TowerState t;
    assert(t.look == TowerLook.neutral && t.holder == Holder.none);
    auto c = t.advance(1, 0, 119);
    assert(c == TowerChange.init && t.look == TowerLook.neutral, "still in the neutral band (59.9)");
    c = t.advance(1, 0, 2);
    assert(c.taken == Holder.alliance && t.holder == Holder.alliance && t.taken == 1);
    assert(t.look == TowerLook.allianceProgressing);
    c = t.advance(1, 0, 600 - 121 - 1);
    assert(c == TowerChange.init && t.slider < 100 && t.look == TowerLook.allianceProgressing, "a second short");
    c = t.advance(1, 0, 1);
    assert(c == TowerChange.init && t.look == TowerLook.alliance && t.taken == 1, "held at the end");

    TowerState five;
    five.advance(0, 7, 47);
    assert(five.holder == Holder.none && five.look == TowerLook.neutral);
    assert(five.advance(0, 5, 2).taken == Holder.horde && five.look == TowerLook.hordeProgressing,
        "five or more: 48 s");

    TowerState three; // three ahead: halfway between 1200 and 480, 840 s the whole length, 84 out of the band
    three.advance(4, 1, 83);
    assert(three.holder == Holder.none);
    assert(three.advance(4, 1, 2).taken == Holder.alliance);
}

// Even numbers hold it; the other side pushes a tower back (contested) and into the neutral band (lost), then on to
// its own end (taken).
unittest
{
    TowerState t;
    t.advance(1, 0, 600);
    assert(t.holder == Holder.alliance && t.taken == 1);
    assert(t.advance(3, 3, 1000) == TowerChange.init && t.slider == 100, "even: nothing moves");
    assert(t.advance(0, 0, 1000) == TowerChange.init, "nobody: nothing moves");
    assert(t.look == TowerLook.alliance);
    t.advance(0, 1, 12);
    assert(t.look == TowerLook.allianceContested && t.holder == Holder.alliance);
    t.advance(1, 0, 12);
    assert(t.look == TowerLook.alliance, "defended");
    auto c = t.advance(0, 1, 479);
    assert(c == TowerChange.init && t.look == TowerLook.allianceContested, "60.08: still the Alliance's");
    c = t.advance(0, 1, 2);
    assert(c.lost == Holder.alliance && c.taken == Holder.none && t.look == TowerLook.neutral);
    c = t.advance(0, 2, 2000);
    assert(c.taken == Holder.horde && t.slider == 0 && t.taken == 2 && t.look == TowerLook.horde);
}

// Echoes of Lordaeron by towers held, in the zone and Stratholme; the shrines and the graveyard follow their towers.
unittest
{
    WorldPvp w;
    assert(w.echoes(PvpTeam.alliance, zoneEasternPlaguelands) == 0);
    w.towers[Tower.eastwall].holder = Holder.horde;
    assert(w.echoes(PvpTeam.horde, zoneStratholme) == 30_880 && w.echoes(PvpTeam.alliance, zoneStratholme) == 0);
    assert(w.echoes(PvpTeam.horde, 1519) == 0, "Stormwind: none");
    foreach (ref t; w.towers)
        t.holder = Holder.horde;
    assert(w.echoes(PvpTeam.horde, zoneEasternPlaguelands) == 29_520 && w.held(PvpTeam.horde) == 4);
    assert(w.spawnUp(shrineSpawns[1]) && !w.spawnUp(shrineSpawns[0]) && w.spawnUp(12));
    assert(w.crownGuardGraveyardTeam == 67);
    w.towers[Tower.crownGuard].holder = Holder.none;
    assert(w.crownGuardGraveyardTeam == 1, "nobody's: closed");
}

// The world states: 2 + 28 + 3 in the Eastern Plaguelands, one map state of each tower on; 3 in Silithus.
unittest
{
    WorldPvp w;
    w.towers[Tower.plaguewood].holder = Holder.alliance;
    w.towers[Tower.plaguewood].slider = 100;
    auto states = w.worldStates(zoneEasternPlaguelands, Tower.plaguewood);
    assert(states.length == 33);
    uint[uint] byId;
    foreach (s; states)
        byId[s[0]] = s[1];
    assert(byId[stateTowersAlliance] == 1 && byId[stateTowersHorde] == 0);
    assert(byId[2370] == 1 && byId[2353] == 0 && byId[2352] == 1 && byId[2355] == 1 && byId[2361] == 1);
    assert(byId[stateBarShown] == 1 && byId[stateBarSlider] == 100 && byId[stateBarNeutral] == 20);
    assert(w.worldStates(zoneEasternPlaguelands, -1)[$ - 3] == [stateBarShown, 0u]);
    w.silithus.collected = [7, 9];
    assert(w.worldStates(zoneSilithus, -1) == [[2313u, 7u], [2314u, 9u], [2317u, 200u]]);
    assert(w.worldStates(12, -1).length == 0);
}

// Silithyst: the first side to 200 is favored, and a new race begins; the favor stays until the other side wins one.
unittest
{
    WorldPvp w;
    foreach (_; 0 .. 199)
        assert(!w.silithus.turnIn(PvpTeam.horde));
    w.silithus.turnIn(PvpTeam.alliance);
    assert(w.silithus.collected == [1, 199] && !w.favor(PvpTeam.horde, zoneSilithus));
    assert(w.silithus.turnIn(PvpTeam.horde) && w.silithus.collected == [0, 0] && w.silithus.races == 1);
    assert(w.favor(PvpTeam.horde, zoneSilithus) && w.favor(PvpTeam.horde, zoneTempleOfAhnQiraj)
        && w.favor(PvpTeam.horde, zoneGatesOfAhnQiraj));
    assert(!w.favor(PvpTeam.horde, 1637) && !w.favor(PvpTeam.alliance, zoneSilithus));
    foreach (_; 0 .. 200)
        w.silithus.turnIn(PvpTeam.alliance);
    assert(w.favor(PvpTeam.alliance, zoneRuinsOfAhnQiraj) && !w.favor(PvpTeam.horde, zoneSilithus));
}

// 2.4.3's Hellfire Peninsula: its towers move twice as fast (240 s to 600 s the whole length: 60 s out of the neutral
// band alone), its world states show the three, and holding all three gives Hellfire Superiority there and in the
// citadel's dungeons; the Eastern Plaguelands' count is apart.
static if (isTbc)
unittest
{
    WorldPvp w;
    assert(towersIn(zoneHellfirePeninsula) == 3 && towersIn(zoneEasternPlaguelands) == 4);
    assert(towerInRange(530, -190, 3470, 40) == Tower.overlook && towerInRange(0, -190, 3470, 40) == -1);
    auto t = &w.towers[Tower.stadium];
    t.advance(0, 1, 59, towers[Tower.stadium].rules);
    assert(t.holder == Holder.none);
    assert(t.advance(0, 1, 2, hellfireRules).taken == Holder.horde);
    assert(w.held(PvpTeam.horde, zoneHellfirePeninsula) == 1 && w.held(PvpTeam.horde) == 0);
    assert(w.superiority(PvpTeam.horde, zoneHellfirePeninsula) == 0);
    w.towers[Tower.overlook].holder = w.towers[Tower.brokenHill].holder = Holder.horde;
    assert(w.superiority(PvpTeam.horde, zoneHellfirePeninsula) == 32_049);
    assert(w.superiority(PvpTeam.horde, 3714) == 32_049, "the Shattered Halls");
    assert(w.superiority(PvpTeam.alliance, zoneHellfirePeninsula) == 0 && w.superiority(PvpTeam.horde, 139) == 0);

    uint[uint] byId;
    foreach (s; w.worldStates(zoneHellfirePeninsula, Tower.stadium))
        byId[s[0]] = s[1];
    assert(byId[stateHellfireHorde] == 3 && byId[stateHellfireAlliance] == 0 && byId[stateHellfireShownHorde] == 1);
    assert(byId[2470] == 1 && byId[2471] == 0 && byId[2472] == 0, "the Stadium: the Horde's");
    assert(byId[2485] == 0 && byId[2484] == 1, "Broken Hill: the Horde's");
    assert(byId[2473] == 1 && byId[2474] == 40 && byId[2475] == 20, "the bar: shown, past the neutral band");
    assert(w.worldStates(zoneHellfirePeninsula, -1).length == 3 * 3 + 4 + 3);
    assert(w.worldStates(zoneEasternPlaguelands, -1).length == 33, "the Eastern Plaguelands' unchanged");
}

// 2.4.3's Zangarmarsh: a beacon is taken past its 80% neutral band (alone: the whole length in 600 s, so 240 s from
// the middle); a side holding both gets battle standards and may plant one at Twin Spire Ruins, which
// stays its own when a beacon is lost; the frame shows each beacon's holder, the map the ruins' and the scouts'.
static if (isTbc)
unittest
{
    WorldPvp w;
    auto east = &w.towers[Tower.eastBeacon];
    east.advance(1, 0, 239, beaconRules);
    assert(east.holder == Holder.none);
    assert(east.advance(1, 0, 2, beaconRules).taken == Holder.alliance);
    assert(!w.standardsGiven(PvpTeam.alliance) && !w.plant(PvpTeam.alliance), "one beacon: no standard");
    w.towers[Tower.westBeacon].holder = Holder.alliance;
    assert(w.standardsGiven(PvpTeam.alliance) && !w.standardsGiven(PvpTeam.horde));
    assert(!w.plant(PvpTeam.horde) && w.twinSpire == Holder.none);
    assert(w.plant(PvpTeam.alliance) && w.twinSpire == Holder.alliance && !w.standardsGiven(PvpTeam.alliance));
    assert(w.blessed(PvpTeam.alliance, zoneZangarmarsh) && !w.blessed(PvpTeam.horde, zoneZangarmarsh)
        && !w.blessed(PvpTeam.alliance, zoneHellfirePeninsula));
    w.towers[Tower.westBeacon].holder = Holder.horde;
    assert(w.twinSpire == Holder.alliance, "kept with a beacon lost");
    assert(w.twinSpireBannerUp(182_527) && !w.twinSpireBannerUp(182_529));

    uint[uint] byId;
    foreach (s; w.worldStates(zoneZangarmarsh, Tower.westBeacon))
        byId[s[0]] = s[1];
    assert(byId[2558] == 1 && byId[2560] == 0 && byId[2556] == 1, "the East the Alliance's, the West the Horde's");
    assert(byId[2533] == 1 && byId[2527] == 0 && byId[2535] == 80, "the West's bar shown");
    assert(byId[2648] == 1 && byId[2647] == 0 && byId[2655] == 0 && byId[2656] == 1 && byId[2657] == 1);
    assert(towerInRange(530, 336, 7340 + 59, 41) == Tower.eastBeacon && towerInRange(530, 336, 7340 + 61, 41) == -1,
        "60 yards");
}

// 2.4.3's Terokkar: a side holding all five spirit towers has them six hours (their sliders still), with Blessing of
// Auchindoun in the forest and its dungeons; then they are neutral. The frame counts them, or shows the time left.
static if (isTbc)
unittest
{
    WorldPvp w;
    assert(towersIn(zoneTerokkarForest) == 5);
    auto first = &w.towers[Tower.spiritTower1];
    first.advance(0, 1, 47, towers[Tower.spiritTower1].rules);
    assert(first.holder == Holder.none);
    assert(first.advance(0, 1, 2, towers[Tower.spiritTower1].rules).taken == Holder.horde, "past 90 in 48 s");
    assert(!w.spiritTowersPass(1) && w.capturable(Tower.spiritTower2));
    foreach (i; Tower.spiritTower2 .. Tower.spiritTower5 + 1)
        w.towers[i].holder = Holder.horde;
    assert(w.spiritTowersPass(1) && w.spiritLock == Holder.horde && w.spiritLockLeft == terokkarLockSeconds);
    assert(!w.capturable(Tower.spiritTower3) && w.capturable(Tower.overlook));
    assert(w.auchindoun(PvpTeam.horde, 3791) && w.auchindoun(PvpTeam.horde, zoneTerokkarForest));
    assert(!w.auchindoun(PvpTeam.alliance, zoneTerokkarForest) && !w.auchindoun(PvpTeam.horde, 3483));
    assert(!w.spiritTowersPass(30) && w.spiritTowersPass(30), "a minute shown less");

    uint[uint] byId;
    foreach (s; w.worldStates(zoneTerokkarForest, -1))
        byId[s[0]] = s[1];
    assert(byId[stateSpiritCounts] == 0 && byId[2768] == 1 && byId[2767] == 0);
    assert(byId[stateSpiritHours] == 5 && byId[stateSpiritTens] == 5 && byId[stateSpiritMinutes] == 9, "5:59");
    assert(byId[2682] == 1 && byId[2681] == 0);

    assert(w.spiritTowersPass(terokkarLockSeconds) && w.spiritLock == Holder.none);
    assert(w.towers[Tower.spiritTower1] == TowerState.init && w.held(PvpTeam.horde, zoneTerokkarForest) == 0);
    assert(!w.auchindoun(PvpTeam.horde, zoneTerokkarForest));
}

/// The tower in range: within 80 yards of its capture point.
unittest
{
    assert(towerInRange(0, 3181, -4379, 174) == Tower.northpass);
    assert(towerInRange(0, 3160, -4340, 135) == Tower.northpass, "below it, by the shrine");
    assert(towerInRange(0, 2574, -4794 + 81, 144.7f) == -1);
    assert(towerInRange(0, 1860, -3731, 196) == Tower.crownGuard);
    assert(towerInRange(1, 1860, -3731, 196) == -1, "another map");
}

// ---------------------------------------------------------------------------------------------------
// The service
// ---------------------------------------------------------------------------------------------------

/// A node's players counted at each tower: the request of `WorldPvpHost.present` (`counts[tower * 2 + team]`).
struct TowerPresence
{
    ushort node;
    uint[towerCount * 2] counts;
}

/// Silithyst turned in by a player of `team`.
struct SilithystTurnIn
{
    PvpTeam team;
}

/// A battle standard of `team` planted at Twin Spire Ruins.
struct StandardPlanted
{
    PvpTeam team;
}

/// Asking for the state as it stands.
struct WorldPvpQuery
{
    ushort node;
}

/**
 * World PvP as a cluster service (docs/SERVICES.md): the one place the sliders move and the Silithyst is counted.
 * Nodes report their players at the towers (`present`, when the counts change and every few seconds while any are
 * there); the service sums the reports it has had lately, moves the sliders once a second, and announces the whole
 * state (`WorldPvp`) at every change of what a client sees, and once a minute besides.
 */
@Service(ServiceKind.worldPvp)
struct WorldPvpHost
{
    WorldPvp state;
    void delegate(const ref WorldPvp) announce;   /// tells every node
    long delegate() clock;                        /// Unix time (3.3.5a: Wintergrasp's clock)
    void delegate(string) keepWintergrasp;        /// saves Wintergrasp's state, which outlives a restart

    /// A node's report counts for this long, unless renewed (its node may have gone).
    enum presenceLifetime = 15.seconds;
    /// Re-announced this often while nothing changes.
    enum announceEvery = 60.seconds;

    private struct Report
    {
        uint[towerCount * 2] counts;
        Duration age;
    }

    private Report[ushort] reports;
    private Duration sinceStep, sinceAnnounced;
    private double spiritCarry = 0; // the spirit towers' hold: the part of a second not yet passed

    /// Starting on its node: every node hears how it stands.
    void start()
    {
        tell();
    }

    /// A node's players at the towers.
    @Call void present(const ref TowerPresence p)
    {
        reports[p.node] = Report(p.counts, Duration.zero);
    }

    /// Silithyst turned in.
    @Call void silithyst(const ref SilithystTurnIn t)
    {
        if (t.team > PvpTeam.max)
            return;
        state.silithus.turnIn(t.team);
        tell();
    }

    /// A battle standard planted at Twin Spire Ruins: the ruins its side's, if its scout gives them.
    @Call void plantStandard(const ref StandardPlanted p)
    {
        if (p.team <= PvpTeam.max && state.plant(p.team))
            tell();
    }

    /// The state as it stands (a node starting).
    @Call WorldPvp current(const ref WorldPvpQuery)
    {
        return state;
    }

    /// 3.3.5a: a player of level 75 or more asks to queue for Wintergrasp's battle.
    @Call WintergraspQueueReply wintergraspQueue(const ref WintergraspQueueRequest r)
    {
        if (r.team > PvpTeam.max)
            return WintergraspQueueReply(Queued.closed);
        auto wintergrasp = &state.wintergrasp;
        PvpTeam side;
        const already = wintergrasp.isQueued(r.player, side);
        const result = wintergrasp.join(r.player, r.team);
        if (result == Queued.yes && !already)
            wintergraspChanged();
        return WintergraspQueueReply(result, !wintergrasp.battling);
    }

    /// ditto: it leaves the queue, or the battle.
    @Call void wintergraspLeave(const ref WintergraspLeave l)
    {
        if (state.wintergrasp.leave(l.player))
            wintergraspChanged();
    }

    /// ditto: a building of its keep changed (its node saw it): the map shows it; the southern towers may shorten
    /// the battle.
    @Call void wintergraspBuilding(const ref WintergraspBuildingReport r)
    {
        if (clock !is null && state.wintergrasp.buildingChanged(r.index, r.state, clock()))
            wintergraspChanged();
    }

    /// ditto: a node's siege vehicles: the sides' counts are every node's summed (a node not heard from for a while
    /// counts none).
    @Call void wintergraspVehicles(const ref WintergraspVehicleReport r)
    {
        vehicleReports[r.node] = VehicleReport(r.counts, Duration.zero);
        sumVehicles();
    }

    private struct VehicleReport
    {
        uint[2] counts;
        Duration age;
    }

    private VehicleReport[ushort] vehicleReports;

    private void sumVehicles()
    {
        uint[2] sum;
        if (!state.wintergrasp.battling) // none between battles: the last battle's reports are done with
            vehicleReports = null;
        foreach (ref r; vehicleReports)
            foreach (team; 0 .. 2)
                sum[team] += r.counts[team];
        if (sum != state.wintergrasp.vehicles)
        {
            state.wintergrasp.vehicles = sum;
            tell();
        }
    }

    /// ditto: the Titan Relic taken: the attackers win the keep, if its vault's gate is down.
    @Call void wintergraspRelic(const ref WintergraspRelicTaken t)
    {
        auto wintergrasp = &state.wintergrasp;
        PvpTeam side;
        if (clock is null || t.team > PvpTeam.max || t.team == wintergrasp.defender || !wintergrasp.relicOpen
            || !wintergrasp.isQueued(t.player, side) || side != t.team)
            return;
        wintergrasp.finish(t.team, clock());
        wintergraspChanged();
    }

    /// Once a second the sliders move by the players counted; and the state again, now and then.
    void tick(Duration elapsed)
    {
        static if (isWotlk)
        {
            const wasBattling = state.wintergrasp.battling;
            if (clock !is null && state.wintergrasp.advance(clock()))
            {
                if (!wasBattling && state.wintergrasp.battling)
                    state.wintergraspWorkshops(Yes.anew);
                wintergraspChanged();
            }
        }
        foreach (node; reports.keys)
            if ((reports[node].age += elapsed) > presenceLifetime)
                reports.remove(node);
        const reported = vehicleReports.length;
        foreach (node; vehicleReports.keys)
            if ((vehicleReports[node].age += elapsed) > presenceLifetime)
                vehicleReports.remove(node);
        if (vehicleReports.length != reported)
            sumVehicles();
        sinceAnnounced += elapsed;
        sinceStep += elapsed;
        if (sinceStep >= 1.seconds)
        {
            const seconds = sinceStep.total!"msecs" / 1000.0;
            sinceStep = Duration.zero;
            if (step(seconds))
                return tell();
        }
        if (sinceAnnounced >= announceEvery)
            tell();
    }

    /// Moving: the state goes along (the reports do not: the nodes renew them).
    ubyte[] saveState()
    {
        import dmangos.plaindata : encode;

        ubyte[] bytes;
        encode(bytes, state);
        return bytes;
    }

    /// The sliders move `seconds` on; whether a client would see a difference.
    private bool step(double seconds)
    {
        uint[towerCount * 2] sum;
        foreach (ref r; reports)
            foreach (i, n; r.counts)
                sum[i] += n;
        bool changed;
        foreach (i, ref t; state.towers)
        {
            if (!state.capturable(i))
                continue;
            const before = t;
            t.advance(sum[i * 2], sum[i * 2 + 1], seconds, .towers[i].rules);
            changed = changed || t.holder != before.holder || t.look != before.look
                || t.shownSlider != before.shownSlider;
        }
        static if (isWotlk) // Wintergrasp's workshops follow their banners
            changed = state.wintergraspWorkshops(No.anew) || changed;
        spiritCarry += seconds;
        const whole = cast(uint) spiritCarry;
        spiritCarry -= whole;
        return state.spiritTowersPass(whole) || changed;
    }

    /// Wintergrasp's state is kept, and told.
    private void wintergraspChanged()
    {
        if (keepWintergrasp !is null)
            keepWintergrasp(savedWintergrasp(state.wintergrasp));
        tell();
    }

    private void tell()
    {
        sinceAnnounced = Duration.zero;
        if (announce !is null)
            announce(state);
    }
}

// The service: the reports' sum moves the sliders, each visible change is told, reports age out, a move keeps it.
unittest
{
    import dmangos.cluster.services : ServiceHost;
    import dmangos.plaindata : decode;

    WorldPvp[] told;
    WorldPvpHost make(const(ubyte)[] saved)
    {
        WorldPvpHost h;
        if (saved.length)
            decode(saved, h.state);
        h.announce = (const ref WorldPvp w) { told ~= w.dup; };
        return h;
    }

    auto host = new ServiceHost;
    host.provide!WorldPvpHost(&make);
    host.start(ServiceKind.worldPvp);
    assert(told.length == 1);

    // Two nodes' Alliance players at Crown Guard, one Horde player: a lead of one.
    TowerPresence a = {node: 1}, b = {node: 2};
    a.counts[Tower.crownGuard * 2] = 1;
    b.counts[Tower.crownGuard * 2] = 1;
    b.counts[Tower.crownGuard * 2 + 1] = 1;
    host.call!(WorldPvpHost.present)(a);
    host.call!(WorldPvpHost.present)(b);
    host.tick(500.msecs);
    assert(told.length == 1, "half a second: nothing yet");
    host.tick(500.msecs);
    assert(told.length == 1, "a twelfth of a percent: the bar shows the same");
    foreach (_; 0 .. 11)
        host.tick(1.seconds);
    assert(told.length == 2 && told[$ - 1].towers[Tower.crownGuard].shownSlider == 51);
    foreach (_; 0 .. 600)
    {
        host.call!(WorldPvpHost.present)(a); // renewed, as the nodes do
        host.call!(WorldPvpHost.present)(b);
        host.tick(1.seconds);
    }
    assert(told[$ - 1].towers[Tower.crownGuard].holder == Holder.alliance && told[$ - 1].held(PvpTeam.alliance) == 1);

    // A second Horde player at node 2: even (two each). Node 1 goes quiet: after 15 seconds its player no longer
    // counts, and the Horde pushes the slider back.
    b.counts[Tower.crownGuard * 2 + 1] = 2;
    host.call!(WorldPvpHost.present)(a);
    foreach (_; 0 .. 15)
    {
        host.call!(WorldPvpHost.present)(b);
        host.tick(1.seconds);
    }
    assert(host.local!WorldPvpHost().state.towers[Tower.crownGuard].slider == 100, "even while node 1 counts");
    foreach (_; 0 .. 15)
    {
        host.call!(WorldPvpHost.present)(b);
        host.tick(1.seconds);
    }
    const t = host.local!WorldPvpHost().state.towers[Tower.crownGuard];
    assert(t.slider < 100 && t.holder == Holder.alliance && t.look == TowerLook.allianceContested);
    assert(told[$ - 1].towers[Tower.crownGuard].look == TowerLook.allianceContested, "told");

    // Silithyst: counted and told at once.
    const before = told.length;
    host.call!(WorldPvpHost.silithyst)(SilithystTurnIn(PvpTeam.horde));
    assert(told.length == before + 1 && told[$ - 1].silithus.collected == [0, 1]);

    // It moves to another node with its state.
    const saved = host.stop(ServiceKind.worldPvp);
    auto other = new ServiceHost;
    other.provide!WorldPvpHost(&make);
    other.start(ServiceKind.worldPvp, saved);
    WorldPvp seen;
    other.call!(WorldPvpHost.current)(WorldPvpQuery(2), (WorldPvp w) { seen = w; });
    assert(seen.silithus.collected == [0, 1] && seen.towers[Tower.crownGuard].holder == Holder.alliance);
}

version (unittest) private import core.time : msecs;

// ---------------------------------------------------------------------------------------------------
// A node following it
// ---------------------------------------------------------------------------------------------------

/**
 * What a node does with the state it hears (`WorldContext.worldPvp`): it keeps it; tells its players what changed in
 * their zone; turns the banners it simulates; rewards its players counted at a tower when it is taken, tells the zone,
 * and, if it simulates the tower's capture point, runs the capture's event and takes away what a lost tower brought.
 * Once a second it counts its players at the towers and reports them to the service.
 */
final class WorldPvpFollower
{
    import dmangos.world.character : Character;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    private WorldEnvironment env; /// what it runs on (docs/ARCHITECTURE.md, "Dependencies")

    import dmangos.world.core.context : WorldContext;

    private WorldContext context;
    /// The state as this node last heard it.
    WorldPvp state;
    private bool heardOnce;
    private uint[towerCount * 2] reported;
    private Duration sinceCounted, sinceReported;

    /// How often a node's counts are renewed while any are at a tower.
    enum reportEvery = 5.seconds;

    // Twin Spire Ruins' banners' spawns, by template (the world database's: found by template).
    private uint[uint] bannerSpawns;

    this(WorldContext context)
    {
        this.env = context;
        this.context = context;
        static if (isTbc)
            foreach (ref spawn; env.worldData.gameObjectSpawns)
                foreach (entry; twinSpireBanners)
                    if (spawn.entry == entry)
                        bannerSpawns[spawn.guid] = entry;
    }

    /// Whether game object spawn `guid` is one world PvP brings and takes away (Northpass's shrines, Twin Spire
    /// Ruins' banners).
    bool follows(uint guid) const
    {
        return WorldPvp.follows(guid) || (guid in bannerSpawns) !is null;
    }

    /// Whether such a spawn is in the world now.
    bool spawnUp(uint guid) const
    {
        if (const entry = guid in bannerSpawns)
            return state.twinSpireBannerUp(*entry);
        return state.spawnUp(guid);
    }

    /// The service's news: the state now.
    void heard(const ref WorldPvp now)
    {
        const before = state;
        state = now.dup;
        const first = !heardOnce;
        heardOnce = true;
        foreach (session; players)
            session.zonePvp.heard(before);
        bool holdersChanged = first;
        foreach (i, ref t; now.towers)
        {
            const was = before.towers[i];
            if (t.holder != was.holder)
                holdersChanged = true;
            if (first)
                continue;
            // (the spirit towers turning neutral at the end of their hold are not lost)
            const released = before.spiritLock != Holder.none && now.spiritLock == Holder.none
                && towers[i].zone == zoneTerokkarForest;
            if (was.holder != Holder.none && t.holder != was.holder && !released)
                towerLost(cast(Tower) i, teamOf(was.holder));
            if (t.taken != was.taken && t.holder != Holder.none)
                towerTaken(cast(Tower) i, teamOf(t.holder),
                    now.held(teamOf(t.holder), towers[i].zone) == towersIn(towers[i].zone));
        }
        if (holdersChanged || now.twinSpire != before.twinSpire)
        {
            dressBanners();
            context.worldPvpSpawnsChanged();
        }
        if (!first)
            silithystNews(before.silithus, now.silithus);
        static if (isWotlk)
            if (!first)
                wintergraspNews(before.wintergrasp, now.wintergrasp);
    }

    /// World PvP's service, on the node the cluster places it on: from the state it moved with, or anew (it was not
    /// saved in 1.12: a restart began it again); 3.3.5a's Wintergrasp from its row, which outlives a restart.
    package(dmangos.world) WorldPvpHost newHost(const(ubyte)[] moved)
    {
        import dmangos.plaindata : decode;

        WorldPvpHost host;
        if (moved.length)
            decode(moved, host.state);
        static if (isWotlk)
        {
            if (!host.state.wintergrasp.until)
                restoreWintergrasp(env.worldDatabase.worldState(wintergraspSaveId), host.state.wintergrasp);
            host.clock = () => env.unixTime;
            host.keepWintergrasp = (string text) { env.worldDatabase.saveWorldState(wintergraspSaveId, text); };
        }
        host.announce = (const ref WorldPvp w) { context.services.announce!WorldPvpHost(w); };
        return host;
    }

    // --- 3.3.5a: Wintergrasp, on this node ---

    // The battle each player here was last asked to queue for; when an unanswered invitation in (or a stay unasked
    // in the zone during a battle) runs out.
    private uint[ulong] askedToQueue;
    private long[ulong] answerBy, ejectAt;

    /// Wintergrasp changed: who holds it decides the Essence in Northrend; the queue's opening asks those in the zone;
    /// a battle's start asks those queued in and puts the others out; its end rewards those who fought.
    private void wintergraspNews(const ref WintergraspState before, const ref WintergraspState now)
    {
        import dmangos.protocol.battlefieldmgr : battlefieldEjected, battlefieldEntryInvite, EjectReason;

        const control = before.battling != now.battling || before.defender != now.defender;
        const began = now.battling && !before.battling, ended = before.battling && !now.battling;
        foreach (player; players)
        {
            const guid = player.state.guid;
            if (control && player.state.mapId == mapNorthrend)
                player.explorer.updateAreaSpells();
            PvpTeam side;
            if (began && now.isQueued(guid, side))
            {
                answerBy[guid] = env.unixTime + entrySeconds;
                player.deliver(battlefieldEntryInvite(wintergraspBattle, zoneWintergrasp,
                    cast(uint)(env.unixTime + entrySeconds)));
            }
            if (ended && before.isQueued(guid, side))
            {
                answerBy.remove(guid);
                if (player.state.zone == zoneWintergrasp)
                    castOnSelf(player, side == now.defender ? spellWintergraspVictory : spellWintergraspDefeat);
                player.deliver(battlefieldEjected(wintergraspBattle, EjectReason.closed, battling: false,
                    relocated: false));
                discharge(player);
            }
            wintergraspCheck(player);
        }
        if (ended)
        {
            ejectAt = null;
            askedToQueue = null;
        }
        if (began || ended)
            rebuildWintergrasp();
    }

    // The keep's buildings' spawns here (by `wintergraspBuildings`), and the state each was last seen in.
    private ulong[] buildingGuids;
    private ubyte[] buildingSeen;

    /// The keep's buildings this node has, found once: index and object.
    private auto wintergraspBuildingsHere()
    {
        import dmangos.world.objects : HighGuid, makeGuid;
        import dmangos.world.objects.gameobject : GameObject;

        if (buildingGuids is null)
        {
            buildingGuids = new ulong[wintergraspBuildings.length];
            buildingSeen = new ubyte[wintergraspBuildings.length];
            foreach (ref spawn; env.worldData.gameObjectSpawns)
                foreach (i, b; wintergraspBuildings)
                    if (spawn.entry == b.entry && spawn.map == mapNorthrend)
                        buildingGuids[i] = makeGuid(HighGuid.gameObject, spawn.entry, spawn.guid);
        }
        GameObject[] here = new GameObject[wintergraspBuildings.length];
        if (auto map = context.existingMap(mapNorthrend, 0))
            foreach (i, guid; buildingGuids)
                if (guid)
                    here[i] = map.gameObjectAt(guid);
        return here;
    }

    /// A battle begins or ends: the keep's buildings here whole again.
    private void rebuildWintergrasp()
    {
        import dmangos.world.objects.buildings : BuildingState, setBuildingState;

        auto map = context.existingMap(mapNorthrend, 0);
        foreach (i, building; wintergraspBuildingsHere())
            if (building !is null)
            {
                setBuildingState(building, BuildingState.intact, env.clientData, setHealth: true);
                buildingSeen[i] = BuildingState.intact;
                map.flushGameObject(building);
            }
    }

    // The siege vehicles last counted here, by side; seconds since.
    private uint[2] vehiclesHere;
    private uint sinceVehiclesCounted;

    /// Every five seconds in battle: this node's siege vehicles about the lake, by side (their faction's), told when
    /// changed (and now and then, or the service forgets this node's).
    private void countWintergraspVehicles()
    {
        import dmangos.world.combat.unit : UnitKind;
        import dmangos.world.objects.movement : Position;

        enum uint hordeGroup = 4; // `FACTION_MASK_HORDE` (FactionTemplate.dbc's groups: 2 the Alliance, 4 the Horde)

        if (!state.wintergrasp.battling || ++sinceVehiclesCounted % 5)
            return;
        uint[2] counts;
        PvpTeam outnumbered;
        uint tenacity;
        state.wintergrasp.tenacity(outnumbered, tenacity);
        if (auto map = context.existingMap(mapNorthrend, 0))
            foreach (c; map.creaturesNear(Position(4900, 2900, 400), 1100))
                foreach (entry; wintergraspVehicles)
                    if (c.template_.entry == entry && c.alive)
                    {
                        // its builder's side (its summoner), or else its faction's
                        auto builder = c.summon.summoner ? map.unit(c.summon.summoner) : typeof(map.unit(0)).init;
                        PvpTeam side;
                        if (builder.kind == UnitKind.player && builder.replica is null && builder.session !is null)
                            side = sideOf(builder.session);
                        else if (const faction = env.clientData.factionTemplates.lookup(c.values.factionTemplate))
                            side = (faction.groupMask | faction.friendGroupMask) & hordeGroup ? PvpTeam.horde
                                : PvpTeam.alliance;
                        else
                            continue;
                        ++counts[side];
                        keepVehicleTenacity(c, side == outnumbered ? tenacity : 0);
                    }
        if (counts == vehiclesHere && sinceVehiclesCounted % 30)
            return;
        vehiclesHere = counts;
        context.services.call!(WorldPvpHost.wintergraspVehicles)(WintergraspVehicleReport(env.node, counts));
    }

    /// A siege vehicle's Tenacity (59911, "increasing your health") at `want` stacks, as its side's fighters'. Put on
    /// it, not cast (the spell's target is the caster's pet: given as an aura, as TrinityCore's `SetAuraStack`).
    private void keepVehicleTenacity(Creature vehicle, uint want)
    {
        auto held = vehicle.auras.find(spellVehicleTenacity);
        if ((held is null ? 0 : held.stacks) == want)
            return;
        if (held !is null)
            vehicle.loseAura(held);
        auto map = vehicle.map;
        const spell = env.worldData.spells.spell(spellVehicleTenacity);
        if (spell is null || map is null)
            return;
        auto caster = vehicle.ai.spellCaster();
        foreach (_; 0 .. want)
            applyAura(caster, spell, 0, map.unitOf(vehicle), 0);
    }

    /// Each second in battle: a building here damaged or brought down since is told to the service.
    private void watchWintergraspBuildings()
    {
        if (!state.wintergrasp.battling)
            return;
        foreach (i, building; wintergraspBuildingsHere())
            if (building !is null && building.buildingState != buildingSeen[i])
            {
                buildingSeen[i] = building.buildingState;
                context.services.call!(WorldPvpHost.wintergraspBuilding)(
                    WintergraspBuildingReport(cast(uint) i, building.buildingState));
            }
    }

    /**
     * An honorable kill credited to `player`: in Wintergrasp's battle, one in it moves up its rank's stacks, and the
     * kill past a rank's five promotes it (a Recruit to Corporal, a Corporal to First Lieutenant).
     */
    package(dmangos.world) void wintergraspKill(Character player)
    {
        PvpTeam side;
        if (!state.wintergrasp.battling || player.state.zone != zoneWintergrasp
            || !state.wintergrasp.isQueued(player.state.guid, side))
            return;
        foreach (rank, next; [spellRecruit: spellCorporal, spellCorporal: spellFirstLieutenant])
            if (auto held = player.state.auras.find(rank))
            {
                if (held.stacks < killsPerRank)
                    return castOnSelf(player, rank);
                player.battlefield.removeAuraHere(rank);
                return castOnSelf(player, next);
            }
    }

    /// Tenacity (and its honor) for one fighting on the outnumbered side, Tower Control by the southern towers: as the
    /// battle stands, on `player` if `fighting` for `side`, else gone.
    private void keepWintergraspAuras(Character player, bool fighting, PvpTeam side)
    {
        PvpTeam outnumbered;
        uint tenacity;
        if (!fighting || !state.wintergrasp.tenacity(outnumbered, tenacity) || outnumbered != side)
            tenacity = 0;
        keepStacks(player, spellTenacity, tenacity);
        foreach (i, honor; tenacityHonor) // Great Honor from five stacks, Greater from ten, Greatest from fifteen
            keepStacks(player, honor, tenacity >= 5 * (i + 1) && (i + 1 == tenacityHonor.length || tenacity < 5 * (i + 2)));
        keepStacks(player, spellTowerControl, fighting ? state.wintergrasp.towerControl(side) : 0);
        keepWintergraspPhases(player);
    }

    /// The keep's phase in the zone, the defenders'; a workshop's in its area, its holder's (none while contested).
    private void keepWintergraspPhases(Character player)
    {
        const wg = &state.wintergrasp, inZone = player.state.zone == zoneWintergrasp;
        foreach (team, spell; controlPhaseSpells)
            keepStacks(player, spell, inZone && wg.defender == team);
        Holder workshop;
        foreach (i, area; workshopAreas)
            if (inZone && player.state.area == area)
                workshop = wg.workshopHolder(i);
        foreach (team, spell; factoryPhaseSpells)
            keepStacks(player, spell, workshop != Holder.none && teamOf(workshop) == team);
    }

    /// `player`'s aura of `spell` at `want` stacks (0: none).
    private void keepStacks(Character player, uint spell, uint want)
    {
        auto held = player.state.auras.find(spell);
        if ((held is null ? 0 : held.stacks) == want)
            return;
        if (held !is null)
            player.battlefield.removeAuraHere(spell);
        foreach (_; 0 .. want)
            castOnSelf(player, spell);
    }

    /// `player` in the battle (asked in, or there when it begins): a Recruit, if it has no rank yet.
    private void enlist(Character player)
    {
        foreach (rank; [spellRecruit, spellCorporal, spellFirstLieutenant])
            if (player.state.auras.find(rank) !is null)
                return;
        castOnSelf(player, spellRecruit);
    }

    /// The battle over: the ranks go.
    private void discharge(Character player)
    {
        foreach (rank; [spellRecruit, spellCorporal, spellFirstLieutenant])
            player.battlefield.removeAuraHere(rank);
    }

    /// A player takes the Titan Relic (its use): told to the service, which decides.
    package(dmangos.world) void takeTitanRelic(Character player)
    {
        PvpTeam side;
        if (!state.wintergrasp.relicOpen || !state.wintergrasp.isQueued(player.state.guid, side)
            || side == state.wintergrasp.defender)
            return;
        context.services.call!(WorldPvpHost.wintergraspRelic)(WintergraspRelicTaken(player.state.guid, side));
    }

    /// Each second for each player (`ZonePvp.check`), and on news: in Wintergrasp's zone while its queue is open, one
    /// of level 75 or more is asked to queue (once a battle); in a battle, one there unasked, or whose invitation
    /// in ran out unanswered, is put out (after ten seconds' warning).
    package(dmangos.world) void wintergraspCheck(Character player)
    {
        import dmangos.protocol.battlefieldmgr : battlefieldEjectPending, battlefieldQueueInvite;

        const wg = &state.wintergrasp;
        const guid = player.state.guid, now = env.unixTime;
        PvpTeam side;
        const queued = wg.isQueued(guid, side);
        keepWintergraspAuras(player, queued && wg.battling && player.state.zone == zoneWintergrasp, side);
        if (const by = guid in answerBy)
            if (now >= *by)
            {
                answerBy.remove(guid);
                context.services.call!(WorldPvpHost.wintergraspLeave)(WintergraspLeave(guid));
                if (player.state.zone == zoneWintergrasp)
                    ejectFromWintergrasp(player);
                return;
            }
        if (player.state.zone != zoneWintergrasp)
            return cast(void) ejectAt.remove(guid);
        if (wg.queueing && !queued && player.state.level >= wintergraspLevel
            && askedToQueue.get(guid, 0) != wg.battle)
        {
            askedToQueue[guid] = wg.battle;
            player.deliver(battlefieldQueueInvite(wintergraspBattle, !wg.battling));
        }
        if (!wg.battling || queued || player.isStaff)
            return cast(void) ejectAt.remove(guid);
        if (auto at = guid in ejectAt)
        {
            if (now >= *at)
                ejectFromWintergrasp(player);
            return;
        }
        ejectAt[guid] = now + 10;
        player.deliver(battlefieldEjectPending(wintergraspBattle, remove: false));
    }

    /// `player` asks to queue for Wintergrasp's battle; it is told how that went.
    package(dmangos.world) void queueForWintergrasp(Character player)
    {
        import dmangos.protocol.battlefieldmgr : battlefieldQueueResponse;

        if (player.state.level < wintergraspLevel)
            return;
        const guid = player.state.guid;
        context.services.call!(WorldPvpHost.wintergraspQueue)(WintergraspQueueRequest(guid, sideOf(player)),
            (WintergraspQueueReply r) {
                foreach (here; players)
                    if (here.state.guid == guid)
                        here.deliver(battlefieldQueueResponse(wintergraspBattle, zoneWintergrasp,
                            r.result == Queued.yes, r.result == Queued.full, r.warmup));
            });
    }

    /// `player` answered its invitation into the battle: in (taken to its side's place if elsewhere), or out of the
    /// queue (and the zone).
    package(dmangos.world) void answerWintergraspEntry(Character player, bool accepted)
    {
        import dmangos.protocol.battlefieldmgr : battlefieldEntered;
        import dmangos.world.objects.movement : Position;

        const guid = player.state.guid;
        PvpTeam side;
        if (!state.wintergrasp.battling || !state.wintergrasp.isQueued(guid, side) || (guid in answerBy) is null)
            return;
        answerBy.remove(guid);
        if (!accepted)
            return leaveWintergrasp(player);
        const attacking = side != state.wintergrasp.defender;
        player.deliver(battlefieldEntered(wintergraspBattle, invited: true, attacking: attacking,
            clearedAway: false));
        enlist(player);
        if (player.state.zone == zoneWintergrasp)
            return;
        const to = attacking ? attackersEnter[side] : defendersEnter;
        player.travel.commandTeleport(mapNorthrend, Position(to[0], to[1], to[2], to[3]));
    }

    /// `player` leaves Wintergrasp's queue (or its battle, and then the zone).
    package(dmangos.world) void leaveWintergrasp(Character player)
    {
        import dmangos.protocol.battlefieldmgr : battlefieldEjected, EjectReason;

        const guid = player.state.guid;
        answerBy.remove(guid);
        context.services.call!(WorldPvpHost.wintergraspLeave)(WintergraspLeave(guid));
        const battling = state.wintergrasp.battling;
        player.deliver(battlefieldEjected(wintergraspBattle, EjectReason.left, battling, relocated: false));
        discharge(player);
        if (battling && player.state.zone == zoneWintergrasp && !player.isStaff)
            ejectFromWintergrasp(player);
    }

    // Out of the zone, to Icecrown just north of it.
    private void ejectFromWintergrasp(Character player)
    {
        import dmangos.protocol.battlefieldmgr : battlefieldEjected, EjectReason;
        import dmangos.world.objects.movement : Position;

        ejectAt.remove(player.state.guid);
        player.deliver(battlefieldEjected(wintergraspBattle, EjectReason.closed, state.wintergrasp.battling,
            relocated: true));
        player.travel.commandTeleport(mapNorthrend, Position(ejectedTo[0], ejectedTo[1], ejectedTo[2], ejectedTo[3]));
    }

    // A spell `player` casts on itself, triggered (a reward's).
    private void castOnSelf(Character player, uint spellId)
    {
        import dmangos.world.spells.casting : SpellTargets, TargetFlags;

        if (const spell = env.worldData.spells.spell(spellId))
            player.spells.castSpell(spell, SpellTargets(TargetFlags.self, player.state.guid), Yes.triggered, 0);
    }

    // `player`'s side.
    private PvpTeam sideOf(Character player)
    {
        import dmangos.world.data.clientdata : Team;

        return env.clientData.teamForRace(player.state.race) == Team.horde ? PvpTeam.horde : PvpTeam.alliance;
    }

    /**
     * Silithus's count changed: at a quarter, half and three quarters of the goal the side's announcer says so; when a
     * side wins, its announcer cheers and the zone is told (`SMSG_DEFENSE_MESSAGE`), as vmangos's `DoSilithystYell` and
     * CMaNGOS's capture message have it. Each node does it with what it simulates (the announcer, the zone's players).
     */
    private void silithystNews(const ref SilithusState before, const ref SilithusState now)
    {
        if (now.races != before.races)
        {
            if (now.favored == Holder.none)
                return;
            const winner = teamOf(now.favored);
            announcerSays(winner, silithystVictoryTexts[winner]);
            zoneDefenseNotice(zoneSilithus, env.worldData.serverStrings.get(silithystCapturedStrings[winner], null));
            return;
        }
        foreach (team; [PvpTeam.alliance, PvpTeam.horde])
            if (now.collected[team] > before.collected[team])
                if (const i = silithystProgress(now.collected[team]) + 1)
                    announcerSays(team, silithystProgressTexts[team][i - 1]);
    }

    /// The camp's announcer of `team`, where this node simulates it, says `broadcast_text` `text`.
    private void announcerSays(PvpTeam team, uint text)
    {
        import dmangos.world.objects.movement : Position;

        auto map = context.existingMap(silithusMap);
        if (map is null)
            return;
        const at = silithusAnnouncerAt[team];
        foreach (c; map.creaturesNear(Position(at[0], at[1], at[2], 0), 10))
            if (c.template_.entry == silithusAnnouncers[team] && c.ai !is null)
                return c.ai.sayFor(text, 0);
    }

    /// Asks the service how it stands (a cluster node starting).
    void ask()
    {
        context.services.call!(WorldPvpHost.current)(WorldPvpQuery(env.node), (WorldPvp w) { heard(w); });
    }

    /// Each tick: once a second the players at the towers counted, and reported when the counts changed (or every
    /// few seconds while any are there).
    void tick(Duration elapsed)
    {
        sinceCounted += elapsed;
        sinceReported += elapsed;
        if (sinceCounted < 1.seconds)
            return;
        sinceCounted = Duration.zero;
        dressFlightMaster();
        static if (isWotlk)
        {
            watchWintergraspBuildings();
            countWintergraspVehicles();
        }
        uint[towerCount * 2] counts;
        foreach (session; players)
            if (session.zonePvp.counted)
                ++counts[session.zonePvp.tower * 2 + session.zonePvp.team];
        bool any;
        foreach (n; counts)
            any = any || n;
        if (counts == reported && !(any && sinceReported >= reportEvery))
            return;
        reported = counts;
        sinceReported = Duration.zero;
        context.services.call!(WorldPvpHost.present)(TowerPresence(env.node, counts));
    }

    /// The banner's look a game object of world PvP has now (its art kit); 0 for one that is none of its.
    uint artKitOf(uint entry, float x, float y, float z) const
    {
        foreach (i, ref t; towers)
        {
            if (entry == t.capturePoint)
                return t.pointKits[state.towers[i].holder];
            if (entry == t.banner && (t.x - x) ^^ 2 + (t.y - y) ^^ 2 + (t.z - z) ^^ 2 <= t.bannerReach ^^ 2)
                return t.artKits[state.towers[i].holder];
        }
        return 0;
    }

    /// The graveyards world PvP opens and closes (`closestGraveyard`'s `linkTeams`).
    const(uint[uint]) graveyardTeams() const
    {
        import dmangos.world.data.clientdata : allianceTeamFaction, hordeTeamFaction;

        uint[uint] teams = [crownGuardGraveyard: state.crownGuardGraveyardTeam];
        static if (isTbc)
            teams[twinSpireGraveyard] = state.twinSpire == Holder.alliance ? allianceTeamFaction
                : state.twinSpire == Holder.horde ? hordeTeamFaction : 1;
        static if (isWotlk)
            state.wintergrasp.graveyardTeams(teams);
        return teams;
    }

    // --- what follows from a change ---

    /// The sessions this node simulates (in the world).
    private auto players()
    {
        import dmangos.world.character : Character;

        Character[] found;
        foreach (c; context.onlinePlayers())
            if (c.state !is null)
                found ~= c;
        return found;
    }

    /// Turns the banners this node simulates on the towers' map to their holders' colours.
    private void dressBanners()
    {
        import dmangos.world.objects.gameobject : GameObject;
        import dmangos.world.objects.movement : Position;
        import dmangos.world.objects.updatefields : GAMEOBJECT_ARTKIT;

        foreach (ref t; towers)
        {
            auto map = context.existingMap(t.map);
            if (map is null)
                continue;
            foreach (o; map.objectsNear(Position(t.x, t.y, t.z, 0), t.bannerReach))
                if (auto go = cast(GameObject) o)
                {
                    const p = go.position;
                    const kit = artKitOf(go.spawn.entry, p.x, p.y, p.z);
                    if (kit && go.values.get!GAMEOBJECT_ARTKIT != kit)
                    {
                        go.values.set!GAMEOBJECT_ARTKIT(kit);
                        map.flushGameObject(go);
                    }
                }
        }
    }

    /// Plaguewood's flight master, where this node simulates him, serves the tower's holder.
    private void dressFlightMaster()
    {
        import dmangos.world.objects.movement : Position;
        import dmangos.world.objects.updatefields : UNIT_FIELD_FACTIONTEMPLATE;

        const holder = state.towers[Tower.plaguewood].holder;
        auto map = context.existingMap(towersMap);
        if (holder == Holder.none || map is null)
            return;
        const faction = flightMasterFactions[teamOf(holder)];
        const t = &towers[Tower.plaguewood];
        foreach (c; map.creaturesNear(Position(t.x, t.y, t.z, 0), 60))
            if (c.template_.entry == williamKielar && c.values.factionTemplate != faction)
            {
                c.factionTemplate = env.clientData.factionTemplates.lookup(faction);
                c.values.setFactionTemplate(faction);
                map.flushCreature(c);
            }
    }

    /// The capture point of `tower`, if this node simulates it.
    private auto capturePoint(Tower tower)
    {
        import dmangos.world.objects.gameobject : GameObject;
        import dmangos.world.objects.movement : Position;

        GameObject found;
        if (auto map = context.existingMap(towers[tower].map))
        {
            const t = &towers[tower];
            foreach (o; map.objectsNear(Position(t.x, t.y, t.z, 0), 5))
                if (auto go = cast(GameObject) o)
                    if (go.spawn.entry == t.capturePoint)
                        found = go;
        }
        return found;
    }

    /// `team` took `tower`: its players counted there rewarded, the zone told, and (where the capture point is
    /// simulated) its event run.
    private void towerTaken(Tower tower, PvpTeam team, bool all)
    {
        import dmangos.world.creatures.dbscripts : DbScriptType;

        const zone = towers[tower].zone;
        // (bonus honor at the Eastern Plaguelands' towers: Hellfire's give the quest credit alone)
        const honor = zone == zoneEasternPlaguelands ? captureHonor : 0;
        if (towers[tower].questCredit || honor)
            foreach (session; players)
                if (session.zonePvp.tower == tower && session.zonePvp.counted && session.zonePvp.team == team)
                    session.zonePvp.rewardCapture(towers[tower].questCredit, honor);
        defenseNotice(zone, towers[tower].takenText[team]);
        if (all && zone == zoneEasternPlaguelands)
            defenseNotice(zone, allTowersText[team]);
        if (auto go = capturePoint(tower))
            context.startScript(DbScriptType.event, towers[tower].capturedEvent[team], context.map(towers[tower].map),
                go.guid, 0);
    }

    /// `team` lost `tower`: what its capture brought goes (where it is simulated).
    private void towerLost(Tower tower, PvpTeam team)
    {
        import dmangos.world.objects.movement : Position;

        static if (isTbc)
            if (towers[tower].zone == zoneTerokkarForest)
                defenseNotice(zoneTerokkarForest, spiritTowerLostText[team]);
        auto map = context.existingMap(towersMap);
        if (map is null)
            return;
        void dismiss(const(uint)[] entries, Position around, float range)
        {
            ulong[] gone;
            foreach (c; map.creaturesNear(around, range))
                foreach (e; entries)
                    if (c.template_.entry == e)
                        gone ~= c.guid;
            foreach (guid; gone)
                map.removeObject(guid);
        }
        const t = &towers[tower];
        if (tower == Tower.plaguewood)
            dismiss([williamKielar], Position(t.x, t.y, t.z, 0), 60);
        else if (tower == Tower.eastwall) // the squad marches from Eastwall to Northpass: between them, and at both
            dismiss(eastwallSquads[team][], Position(2850, -4417, 90, 0), 600);
    }

    /// `broadcast_text` row `text` in `zone`'s defense channel, to this node's players in the zone.
    private void defenseNotice(uint zone, uint text)
    {
        import dmangos.world.creatures.npcdata : BroadcastText;

        const said = env.worldData.npcs.broadcastTexts.get(text, BroadcastText.init);
        if (said.maleText.length == 0 && said.femaleText.length == 0)
            return;
        zoneDefenseNotice(zone, said.text(false));
    }

    /// `words` in `zone`'s defense channel (`SMSG_DEFENSE_MESSAGE`: the zone, the text's length with its end, the
    /// text), to this node's players in the zone.
    private void zoneDefenseNotice(uint zone, string words)
    {
        import dmangos.bytes : ByteWriter;
        import dmangos.world.session.opcodes : Opcode;

        if (words.length == 0)
            return;
        const message = defenseMessage(zone, words);
        foreach (session; players)
            if (session.state.zone == zone)
                session.deliver(message);
    }
}

// Two nodes: the service runs on the first. The second asks how it stands, its players at Crown Guard are counted on
// the first (with the first's own), it hears the tower taken, and its turn-ins are counted there. Its report ages out
// when it stops renewing it (its node lost): the first's player alone then holds the slider.
unittest
{
    import dmangos.cluster.protocol : ServiceCall, ServiceNews, ServiceReply;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.tests.testclient : newDatabase;
    import dmangos.world.tests.testdata : testClientData, testWorldData;

    WorldContext node()
    {
        auto client = testClientData();
        WorldConfig config;
        config.logoutDelay = 0;
        return new WorldContext(config, newDatabase(), testWorldData(client), client);
    }

    auto a = node(), b = node();
    b.services.stopAll();
    a.services.self = a.nodeId = 1;
    b.services.self = b.nodeId = 2;
    a.services.placement = b.services.placement = (ServiceKind) => cast(ushort) 1;
    b.services.sendCall = (ushort, const ref ServiceCall c) { a.services.receiveCall(2, c); return true; };
    a.services.sendReply = (ushort, const ref ServiceReply r) { b.services.receiveReply(1, r); return true; };
    a.services.sendNews = (const ref ServiceNews n) { b.services.receiveNews(1, n); };

    a.services.local!WorldPvpHost().state.silithus.collected = [3, 4];
    b.worldPvp.ask();
    assert(b.worldPvp.state.silithus.collected == [3, 4], "asked");

    // An Alliance player at Crown Guard on a, two Horde players there on b: the Horde leads by one.
    TowerPresence onA = {node: 1}, onB = {node: 2};
    onA.counts[Tower.crownGuard * 2] = 1;          // an Alliance player on a
    onB.counts[Tower.crownGuard * 2 + 1] = 2;      // two Horde players on b
    foreach (_; 0 .. 200) // out of the neutral band at 120 s, and on
    {
        a.services.call!(WorldPvpHost.present)(onA);
        b.services.call!(WorldPvpHost.present)(onB);
        a.services.tick(1.seconds);
    }
    assert(a.worldPvp.state.towers[Tower.crownGuard].holder == Holder.horde, "counted together: a lead of one");
    assert(b.worldPvp.state.towers[Tower.crownGuard].holder == Holder.horde, "heard on b");
    assert(b.worldPvp.graveyardTeams[crownGuardGraveyard] == 67, "b's dead go to the Horde's graveyard");

    // b goes quiet: after its report ages out, a's Alliance player pushes the slider back.
    const slider = a.worldPvp.state.towers[Tower.crownGuard].slider;
    foreach (_; 0 .. 45) // 15 seconds more for b's last report, then 30 without it
    {
        a.services.call!(WorldPvpHost.present)(onA);
        a.services.tick(1.seconds);
    }
    assert(a.worldPvp.state.towers[Tower.crownGuard].slider > slider && b.worldPvp.state.towers[Tower.crownGuard]
        .look == TowerLook.hordeContested);

    b.services.call!(WorldPvpHost.silithyst)(SilithystTurnIn(PvpTeam.alliance));
    assert(a.worldPvp.state.silithus.collected == [4, 4] && b.worldPvp.state.silithus.collected == [4, 4]);
}

// ---------------------------------------------------------------------------------------------------
// A player's side
// ---------------------------------------------------------------------------------------------------

/// World PvP on the player's side: `Character` mixes it in.
final class ZonePvp
{
    import dmangos.world.character.reputationhandlers : Reputations;
    import dmangos.world.character : Character;
    import dmangos.cluster.services : ServiceHost;
    import dmangos.world.core.scriptworld : ScriptWorld;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.events.worldpvp : WorldPvpFollower;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private Character me;

    // What it uses of the world, handed at construction.
    private WorldEnvironment env;
    private ScriptWorld scripting;
    private ServiceHost services;
    private WorldPvpFollower worldPvp;

    ///
    this(Character me, WorldEnvironment env, ScriptWorld scripting, ServiceHost services, WorldPvpFollower worldPvp)
    {
        this.me = me;
        this.env = env;
        this.scripting = scripting;
        this.services = services;
        this.worldPvp = worldPvp;
    }

    import dmangos.world.events.worldpvp;

    /// The tower whose capture bar the player sees (in range of it), -1 for none; and whether it counts there (alive,
    /// flagged for PvP, seen: not stealthed or invisible).
    package(dmangos.world) int tower = -1;
    /// ditto
    package(dmangos.world) bool counted;
    // Whether it carried Silithyst at the last look, and where.
    private bool carriedSilithyst;

    /// The player's side.
    package(dmangos.world) @property PvpTeam team()
    {
        import dmangos.world.data.clientdata : Team;

        return env.clientData.teamForRace(me.state.race) == Team.horde ? PvpTeam.horde : PvpTeam.alliance;
    }

    /// World PvP's world states for this player in `zone` (`SMSG_INIT_WORLD_STATES`).
    package(dmangos.world) uint[2][] states(uint zone)
    {
        return worldPvp.state.worldStates(zone, tower >= 0 && towers[tower].zone == zone ? tower : -1);
    }

    package(dmangos.world) int conditionWorldState(uint id)
    {
        static if (isWotlk) // (who holds Wintergrasp: read all over Northrend)
        {
            uint value;
            if (worldPvp.state.wintergrasp.worldState(id, value))
                return cast(int) value;
        }
        foreach (field; states(me.state.zone))
            if (field[0] == id)
                return cast(int) field[1];
        return scripting.conditionMapWorldState(me.map, id);
    }

    /**
     * Each second (the zone check): the tower in range and the capture bar, the zones' buffs, and the Silithyst (the
     * PvP flag while it is carried; a mound where it was lost otherwise than at its camp).
     */
    package(dmangos.world) void check()
    {
        import dmangos.world.core.defines : UnitFlags;
        import dmangos.world.character.player : DeathState;
        import dmangos.world.spells.ids : AuraType;
        import dmangos.world.objects.updatefields : UNIT_FIELD_FLAGS;

        static if (isWotlk) // Wintergrasp's ranks: told of the player's kills
            if (me.honor.honorableKilled is null)
                me.honor.honorableKilled = () { worldPvp.wintergraspKill(me); };
        if (me.state is null)
            return;
        static if (isWotlk)
            worldPvp.wintergraspCheck(me);
        const p = me.state.position;
        const alive = me.state.deathState == DeathState.alive;
        const zone = me.state.zone;
        int near = towerInRange(me.state.mapId, p.x, p.y, p.z);
        if (near >= 0 && towers[near].zone != zone)
            near = -1;
        if (near != tower)
        {
            const before = states(zone);
            tower = near;
            sendWorldPvpChanges(before, states(zone));
        }
        const flying = me.state.values.hasAnyFlag!UNIT_FIELD_FLAGS(UnitFlags.taxiFlight);
        counted = near >= 0 && alive && me.pvp.isPvP && !flying && !me.state.auras.has(AuraType.modStealth)
            && !me.state.auras.has(AuraType.modInvisibility);
        buffs();

        const carrying = me.state.auras.find(spellSilithyst) !is null;
        if (carrying)
        {
            me.pvp.updatePvP(Yes.state);
            me.flushPlayerChanges();
        }
        else if (carriedSilithyst && me.state.zone == zoneSilithus)
            dropSilithyst(); // mounting (or stealth, an immunity) took it: it falls here
        carriedSilithyst = carrying;
    }

    /// The service's news: what changed in this player's zone, and its buffs.
    private void heard(const ref WorldPvp before)
    {
        const zone = me.state.zone;
        const tower = this.tower >= 0 && towers[this.tower].zone == zone ? this.tower : -1;
        sendWorldPvpChanges(before.worldStates(zone, tower), worldPvp.state.worldStates(zone, tower));
        buffs();
    }

    /// `SMSG_UPDATE_WORLD_STATE` for each state that differs.
    private void sendWorldPvpChanges(const(uint[2])[] before, const(uint[2])[] now)
    {
        import dmangos.world.core.map : packetBody;
        import dmangos.world.session.opcodes : Opcode;

        uint[uint] was;
        foreach (s; before)
            was[s[0]] = s[1];
        foreach (s; now)
            if (was.get(s[0], uint.max) != s[1])
                me.deliver(updateWorldState(s[0], s[1]));
    }

    /// Echoes of Lordaeron and Cenarion Favor as the state and the player's zone say: the rank it should have on (if
    /// alive), every other off.
    private void buffs()
    {
        import dmangos.world.character.player : DeathState;

        const state = &worldPvp.state;
        const team = this.team, zone = me.state.zone;
        const alive = me.state.deathState == DeathState.alive;
        const echoes = state.echoes(team, zone);
        foreach (ref ranks; echoesOfLordaeron)
            foreach (spell; ranks)
                if (spell != echoes && me.state.auras.find(spell) !is null)
                    me.battlefield.removeAuraHere(spell);
        if (echoes && alive && me.state.auras.find(echoes) is null)
            me.battlefield.castHere(echoes);
        const auchindoun = state.auchindoun(team, zone);
        const hasAuchindoun = me.state.auras.find(spellBlessingOfAuchindoun) !is null;
        if (hasAuchindoun && !auchindoun)
            me.battlefield.removeAuraHere(spellBlessingOfAuchindoun);
        else if (auchindoun && !hasAuchindoun && alive)
            me.battlefield.castHere(spellBlessingOfAuchindoun);
        const blessed = state.blessed(team, zone);
        const hasBlessing = me.state.auras.find(spellTwinSpireBlessing) !is null;
        if (hasBlessing && !blessed)
            me.battlefield.removeAuraHere(spellTwinSpireBlessing);
        else if (blessed && !hasBlessing && alive)
            me.battlefield.castHere(spellTwinSpireBlessing);
        const superiority = state.superiority(team, zone);
        foreach (spell; hellfireSuperiority)
            if (spell != superiority && me.state.auras.find(spell) !is null)
                me.battlefield.removeAuraHere(spell);
        if (superiority && alive && me.state.auras.find(superiority) is null)
            me.battlefield.castHere(superiority);
        const favor = state.favor(team, zone);
        const hasFavor = me.state.auras.find(spellCenarionFavor) !is null;
        if (hasFavor && !favor)
            me.battlefield.removeAuraHere(spellCenarionFavor);
        else if (favor && !hasFavor && alive)
            me.battlefield.castHere(spellCenarionFavor);
    }

    /// `team` took the tower the player was counted at: bonus honor and the quest credit.
    private void rewardCapture(uint questCredit, uint honor)
    {
        import dmangos.world.combat.honor : HonorType;

        if (honor)
            me.honor.addPoints(honor, HonorType.honorable);
        if (questCredit)
            me.quests.scriptKillCredit(questCredit, 0);
        me.flushPlayerChanges();
    }

    /**
     * A world PvP object used (before its usual use): a Silithyst geyser or mound gives the dust to a player in
     * Silithus without it (true: nothing happens otherwise); a Lordaeron Shrine serves its side only. Whether the use is
     * done with.
     */
    package(dmangos.world) bool objectUsed(imported!"dmangos.world.objects.gameobject".GameObject go)
    {
        const entry = go.spawn.entry;
        static if (isWotlk)
            if (entry == titanRelic)
            {
                worldPvp.takeTitanRelic(me);
                return true;
            }
        if (entry == silithystGeyser || entry == silithystMound)
        {
            if (me.state.zone != zoneSilithus || me.state.auras.find(spellSilithyst) !is null)
                return true;
            me.battlefield.castHere(spellSilithyst);
            if (me.state.auras.find(spellSilithyst) is null)
                return true;
            carriedSilithyst = true;
            me.pvp.updatePvP(Yes.state);
            me.flushPlayerChanges();
            return false; // the goober's own use follows: it is used up
        }
        foreach (team, shrine; shrineEntries)
            if (entry == shrine)
                return team != this.team;
        static if (isTbc)
            foreach (banner; twinSpireBanners)
                if (entry == banner)
                {
                    plantStandard();
                    return true;
                }
        return false;
    }

    /// At Twin Spire Ruins' banner: a battle standard the player carries is planted (if its side's scout gives them).
    private void plantStandard()
    {
        const team = this.team;
        if (me.state.auras.find(battleStandards[team]) is null || !worldPvp.state.standardsGiven(team))
            return;
        me.battlefield.removeAuraHere(battleStandards[team]);
        services.call!(WorldPvpHost.plantStandard)(StandardPlanted(team));
    }

    /// `CONDITION_PVP_SCRIPT` (world PvP's own: in `zone`, side `team`, 0 the Alliance, 1 the Horde): Zangarmarsh's
    /// asks whether the side's field scout gives a battle standard; Wintergrasp's whether the side may build a vehicle.
    package(dmangos.world) bool conditionPvpScript(uint zone, uint team)
    {
        static if (isWotlk) // Wintergrasp's: whether the side's engineers may build it a vehicle
            if (zone == zoneWintergrasp)
                return team <= PvpTeam.max && worldPvp.state.wintergrasp.mayBuild(cast(PvpTeam) team);
        return zone == zoneZangarmarsh && team <= PvpTeam.max && worldPvp.state.standardsGiven(cast(PvpTeam) team);
    }

    /// The player walked into an area trigger: at its side's camp, its Silithyst is turned in. Whether it was a
    /// camp's.
    package(dmangos.world) bool areaTrigger(uint id)
    {
        import dmangos.world.combat.honor : HonorType;

        import std.math : round;
        import dmangos.world.combat.honor : rankOneHonorAt;
        import dmangos.world.character.player : DeathState;

        const team = this.team;
        if (id != turnInTriggers[0] && id != turnInTriggers[1])
            return false;
        if (id != turnInTriggers[team] || me.state.deathState != DeathState.alive
                || me.state.auras.find(spellSilithyst) is null)
            return true;
        carriedSilithyst = false;
        me.battlefield.removeAuraHere(spellSilithyst);
        me.battlefield.castHere(spellTracesOfSilithyst);
        me.reputations.modifyReputation(factionCenarionCircle, me.reputations.reputationGain(Reputations.ReputationSource.spell, silithystReputation,
            factionCenarionCircle, 0));
        me.honor.addPoints(silithystHonorUnits * round(rankOneHonorAt(me.state.level)), HonorType.honorable);
        me.quests.scriptKillCredit(turnInCredit[team], 0);
        me.flushPlayerChanges();
        services.call!(WorldPvpHost.silithyst)(SilithystTurnIn(team));
        return true;
    }

    /**
     * The player leaves the world (logging out, or its connection lost) carrying Silithyst: it falls where the player
     * was, a mound for anyone, and goes from the player (its aura ends on leaving the world: `AuraInterruptFlags`
     * 0x80000; a lost connection must not keep it either).
     */
    package(dmangos.world) void leaving()
    {
        if (me.state is null || me.state.auras.find(spellSilithyst) is null)
            return;
        dropSilithyst();
        me.battlefield.removeAuraHere(spellSilithyst);
    }

    /// The player dies (before its auras go): its Silithyst falls where it does.
    package(dmangos.world) void died()
    {
        if (me.state.auras.find(spellSilithyst) !is null)
            dropSilithyst();
    }

    /// A mound of Silithyst where the player is, for anyone to pick up (its drop spell's).
    private void dropSilithyst()
    {
        carriedSilithyst = false;
        me.battlefield.castHere(spellSilithystDrop);
    }

    /**
     * Fungal Vale (1.12.1: "Players who die in the Fungal Vale will now port to the Crown Guard Tower graveyard if
     * their faction controls that tower"): the graveyard for a player who died in `area`, if world PvP decides it.
     */
    package(dmangos.world) const(WorldSafeLocsEntry)* graveyard(uint area)
    {
        if (area != areaFungalVale || worldPvp.state.towers[Tower.crownGuard].holder != holderOf(team))
            return null;
        return env.clientData.worldSafeLocs.lookup(crownGuardGraveyard);
    }
}
