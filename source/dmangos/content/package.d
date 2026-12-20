/**
 * The gameplay scripts (docs/SCRIPTING.md): one module per dungeon or area. A new module is added
 * to `scriptModules`; the server finds its scripts there at compile time.
 */
module dmangos.content;

import std.meta : AliasSeq;

static import dmangos.content.deadmines;
static import dmangos.content.ramparts;
static import dmangos.content.bloodfurnace;
static import dmangos.content.shatteredhalls;
static import dmangos.content.slavepens;
static import dmangos.content.ahune;
static import dmangos.content.underbog;
static import dmangos.content.steamvault;
static import dmangos.content.manatombs;
static import dmangos.content.mechanar;
static import dmangos.content.botanica;
static import dmangos.content.magistersterrace;
static import dmangos.content.magistersdelrissa;
static import dmangos.content.magisterskael;
static import dmangos.content.arcatraz;
static import dmangos.content.blackmorass;
static import dmangos.content.oldhillsbrad;
static import dmangos.content.karazhan;
static import dmangos.content.karazhanopera;
static import dmangos.content.karazhanlibrary;
static import dmangos.content.karazhantop;
static import dmangos.content.gruulslair;
static import dmangos.content.magtheridonslair;
static import dmangos.content.serpentshrine;
static import dmangos.content.blacktemple;
static import dmangos.content.blacktempleillidan;
static import dmangos.content.blacktempletrash;
static import dmangos.content.battlegrounds;
static import dmangos.content.brewfest;
static import dmangos.content.brewfestattack;
static import dmangos.content.childrensweek;
static import dmangos.content.hallowsend;
static import dmangos.content.headlesshorseman;
static import dmangos.content.holidays_crownchemical;
static import dmangos.content.holidays_loveisintheair;
static import dmangos.content.holidays_pilgrimsbounty;
static import dmangos.content.holidays_torches;
static import dmangos.content.holidays_shared;
static import dmangos.content.holidays_wrath;
static import dmangos.content.kruul;
static import dmangos.content.midsummer;
static import dmangos.content.hyjal;
static import dmangos.content.hyjalbosses;
static import dmangos.content.hyjalarchimonde;
static import dmangos.content.zulaman;
static import dmangos.content.zulamanbosses;
static import dmangos.content.zulamanprisoners;
static import dmangos.content.zulamanzuljin;
static import dmangos.content.sunwell;
static import dmangos.content.sunwellkalecgos;
static import dmangos.content.sunwellfelmyst;
static import dmangos.content.sunwellmuru;
static import dmangos.content.sunwellkiljaeden;
static import dmangos.content.theeye;
static import dmangos.content.karazhanterrace;
static import dmangos.content.karazhannetherspite;
static import dmangos.content.karazhanchess;
static import dmangos.content.auchenai;
static import dmangos.content.sethekk;
static import dmangos.content.shadowlabyrinth;
static import dmangos.content.westfall;
static import dmangos.content.spells;
static import dmangos.content.stormwind;
static import dmangos.content.ungoro;
static import dmangos.content.shadowfang;
static import dmangos.content.wailingcaverns;
static import dmangos.content.barrens; // Kalimdor scripts
static import dmangos.content.ashenvale;
static import dmangos.content.darkshore;
static import dmangos.content.desolace;
static import dmangos.content.durotar;
static import dmangos.content.dustwallow;
static import dmangos.content.felwood;
static import dmangos.content.feralas;
static import dmangos.content.thousandneedles;
static import dmangos.content.tanaris;
static import dmangos.content.teldrassil;
static import dmangos.content.stonetalon;
static import dmangos.content.silithus;
static import dmangos.content.winterspring;
static import dmangos.content.azshara;
static import dmangos.content.moonglade;
static import dmangos.content.redridge;
static import dmangos.content.arathi;
static import dmangos.content.lochmodan;
static import dmangos.content.silverpine;
static import dmangos.content.wetlands;
static import dmangos.content.elwynn;
static import dmangos.content.hinterlands;
static import dmangos.content.swamp;
static import dmangos.content.searinggorge;
static import dmangos.content.tirisfal;
static import dmangos.content.burningsteppes;
static import dmangos.content.blastedlands;
static import dmangos.content.stranglethorn;
static import dmangos.content.easternplaguelands;
static import dmangos.content.westernplaguelands;
static import dmangos.content.npcs;
static import dmangos.content.areatriggers;
static import dmangos.content.razorfenkraul;
static import dmangos.content.razorfendowns;
static import dmangos.content.gnomeregan;
static import dmangos.content.scarletmonastery;
static import dmangos.content.uldaman;
static import dmangos.content.zulfarrak;
static import dmangos.content.maraudon;
static import dmangos.content.blackfathomdeeps;
static import dmangos.content.sunkentemple;
static import dmangos.content.blackrockdepths;
static import dmangos.content.blackrockspire;
static import dmangos.content.stratholme;
static import dmangos.content.scholomance;
static import dmangos.content.diremaul;
static import dmangos.content.moltencore;
static import dmangos.content.onyxia;
static import dmangos.content.zulgurub;
static import dmangos.content.blackwinglair;
static import dmangos.content.ruinsofahnqiraj;
static import dmangos.content.templeofahnqiraj;
static import dmangos.content.templeofahnqiraj_ouro;
static import dmangos.content.naxxramas;
static import dmangos.content.naxxramas_feats;
static import dmangos.content.raidfeats;
static import dmangos.content.ulduarfeats;
static import dmangos.content.icecrownfeats;
static import dmangos.content.naxxramas_quarters;
static import dmangos.content.naxxramas_frostwyrm;
static import dmangos.content.icecrown;
static import dmangos.content.icecrowndeathwhisper;
static import dmangos.content.icecrowncannons;
static import dmangos.content.icecrowngunship;
static import dmangos.content.icecrownsaurfang;
static import dmangos.content.icecrownplagueworks;
static import dmangos.content.icecrownfestergut;
static import dmangos.content.icecrownrotface;
static import dmangos.content.icecrownputricide;
static import dmangos.content.icecrownputricideadds;
static import dmangos.content.icecrowncrimsonhall;
static import dmangos.content.icecrowncouncil;
static import dmangos.content.icecrownbloodqueen;
static import dmangos.content.icecrownfrostwing;
static import dmangos.content.icecrownsvalna;
static import dmangos.content.icecrowndreamwalker;
static import dmangos.content.icecrownsindragosa;
static import dmangos.content.icecrownthrone;
static import dmangos.content.icecrownlichking;
static import dmangos.content.icecrownthroneadds;
static import dmangos.content.icecrownfrostmourne;
static import dmangos.content.icecrownweeklies;
static import dmangos.content.icecrownshadowmourne;
static import dmangos.content.icecrowntrash;
static import dmangos.content.ulduar;
static import dmangos.content.ulduarleviathan;
static import dmangos.content.ulduarignis;
static import dmangos.content.ulduarrazorscale;
static import dmangos.content.ulduardeconstructor;
static import dmangos.content.ulduarkologarn;
static import dmangos.content.ulduarassembly;
static import dmangos.content.ulduarauriaya;
static import dmangos.content.ulduartrash;
static import dmangos.content.ulduarhodir;
static import dmangos.content.ulduarthorim;
static import dmangos.content.ulduarfreya;
static import dmangos.content.ulduarmimiron;
static import dmangos.content.ulduarvezax;
static import dmangos.content.ulduarkeepers;
static import dmangos.content.ulduaryogg;
static import dmangos.content.ulduaralgalon;
static import dmangos.content.ulduardescent;
static import dmangos.content.trialofcrusader;
static import dmangos.content.trialbeasts;
static import dmangos.content.trialjaraxxus;
static import dmangos.content.trialchampions;
static import dmangos.content.trialtwins;
static import dmangos.content.trialanubarak;
static import dmangos.content.obsidiansanctum;
static import dmangos.content.eyeofeternity;
static import dmangos.content.vaultofarchavon;
static import dmangos.content.rubysanctum;
static import dmangos.content.rubysanctumguards;
static import dmangos.content.rubysanctuminfernos;
static import dmangos.content.utgardekeep;
static import dmangos.content.utgardepinnacle;
static import dmangos.content.utgardepinnacle_fights;
static import dmangos.content.utgardepinnacle_skadi;
static import dmangos.content.nexus;
static import dmangos.content.nexus_fights;
static import dmangos.content.northrend_dungeonspells;
static import dmangos.content.oculus;
static import dmangos.content.oculus_fights;
static import dmangos.content.culling;
static import dmangos.content.culling_fights;
static import dmangos.content.hallsofstone;
static import dmangos.content.hallsofstone_fights;
static import dmangos.content.draktharonkeep;
static import dmangos.content.draktharon_fights;
static import dmangos.content.azjolnerub;
static import dmangos.content.azjolnerub_fights;
static import dmangos.content.hallsoflightning;
static import dmangos.content.hallsoflightning_fights;
static import dmangos.content.gundrak;
static import dmangos.content.gundrak_fights;
static import dmangos.content.violethold;
static import dmangos.content.violethold_fights;
static import dmangos.content.ahnkahet;
static import dmangos.content.ahnkahet_fights;
static import dmangos.content.ahnkahet_phases;
static import dmangos.content.forgeofsouls;
static import dmangos.content.forgeofsouls_fights;
static import dmangos.content.trialofchampion;
static import dmangos.content.trialofchampion_fights;
static import dmangos.content.pitofsaron;
static import dmangos.content.pitofsaron_fights;
static import dmangos.content.hallsofreflection;
static import dmangos.content.hallsofreflection_fights;
static import dmangos.content.boreantundra_rites;
static import dmangos.content.boreantundra_traps;
static import dmangos.content.boreantundra_questspells;
static import dmangos.content.boreantundra_amberledge;
static import dmangos.content.boreantundra_coldarra;
static import dmangos.content.boreantundra_wilds;
static import dmangos.content.northrend_questspells;
static import dmangos.content.howlingfjord_ring;
static import dmangos.content.howlingfjord_questspells;
static import dmangos.content.dragonblight_wyrmrest;
static import dmangos.content.dragonblight_dragonqueen;
static import dmangos.content.dragonblight_eligor;
static import dmangos.content.grizzlyhills_camps;
static import dmangos.content.grizzlyhills_emily;
static import dmangos.content.grizzlyhills_outhouse;
static import dmangos.content.grizzlyhills_warhead;
static import dmangos.content.zuldrak_recruits;
static import dmangos.content.frostbrood_skytalons;
static import dmangos.content.sholazar_helice;
static import dmangos.content.zuldrak_betrayal;
static import dmangos.content.ruledriven;
static import dmangos.content.zuldrak_gymer;
static import dmangos.content.tournament_duels;
static import dmangos.content.dragonblight_questspells;
static import dmangos.content.grizzlyhills_questspells;
static import dmangos.content.icecrown_questspells;
static import dmangos.content.isleofconquest;
static import dmangos.content.northrend_questcasts;
static import dmangos.content.sholazar_questspells;
static import dmangos.content.stormpeaks_questspells;
static import dmangos.content.zuldrak_questspells;
static import dmangos.content.zuldrak_alchemist;
static import dmangos.content.sholazar_taste_test;
static import dmangos.content.sholazar_waygate;
static import dmangos.content.stormpeaks_keystone;
static import dmangos.content.stormpeaks_wyrm;
static import dmangos.content.stormpeaks_passengers;
static import dmangos.content.dalaran_trespassers;
static import dmangos.content.grizzlyhills_frog;
static import dmangos.content.icecrown_spire;
static import dmangos.content.acherus_prison;
static import dmangos.content.acherus_duels;
static import dmangos.content.acherus_eye;
static import dmangos.content.acherus_koltira;
static import dmangos.content.acherus_frostbrood;
static import dmangos.content.acherus_dawn;
static import dmangos.content.icecrown_tournament_training;
static import dmangos.content.wintergrasp_spirit_guide;
static import dmangos.content.wintergrasp_people;
static import dmangos.content.childrensweek_northrend;
static import dmangos.content.professions;
static import dmangos.content.emeralddragons;
static import dmangos.content.worldobjects;
static import dmangos.content.guards;
static import dmangos.content.worldmaps;
// Spell scripts of items, quests and the world:
static import dmangos.content.worldspells;
static import dmangos.content.worldspellsa; // the world DB's spell_script names, classic, in three parts
static import dmangos.content.worldspellsb;
static import dmangos.content.worldspellsc;
static import dmangos.content.tbcworld; // 2.4.3's world spells
static import dmangos.content.tbcspellsa; // the world DB's spell_script names, 2.4.3, in four parts
static import dmangos.content.tbcspellsb;
static import dmangos.content.tbcspellsc;
static import dmangos.content.spellfades_tbc;
static import dmangos.content.spellhooks_tbc; // the hooks' second wave, 2.4.3's
static import dmangos.content.worldspellsd; // ditto, every version's
static import dmangos.content.wrathgadgets;
static import dmangos.content.worldeffects;
static import dmangos.content.wrathworld_effects;
static import dmangos.content.wrathworld_krolmir;
static import dmangos.content.northrend_services;
static import dmangos.content.howlingfjord_harpoons;
static import dmangos.content.icecrown_pinnacle;
static import dmangos.content.queldanas_thalorien;
static import dmangos.content.zalazane_tigers;
static import dmangos.content.acherus_courier;
static import dmangos.content.worldquestspells;
static import dmangos.content.wrathworld_quests;
static import dmangos.content.outland_objects; // 2.4.3's world triggers, objects and special creatures
static import dmangos.content.shattrath_guards; // Shattrath's guards of the two orders
static import dmangos.content.hellfirepeninsula;
static import dmangos.content.hellfireexorcism;
static import dmangos.content.zangarmarsh;
static import dmangos.content.terokkar;
static import dmangos.content.nagrand;
static import dmangos.content.netherstorm;
static import dmangos.content.netherstormultris;
static import dmangos.content.netherstormsocrethar;
static import dmangos.content.bladesedge;
static import dmangos.content.bladesedgeogrila;
static import dmangos.content.shartuul;
static import dmangos.content.bashirlanding;
static import dmangos.content.outlandmap; // Outland's continent script: its timed events
static import dmangos.content.shadowmoon;
static import dmangos.content.netherwingraces;
static import dmangos.content.shadowmoonbattle;
static import dmangos.content.outlandbosses;
static import dmangos.content.shattrath;
static import dmangos.content.eversong;
static import dmangos.content.ghostlands;
static import dmangos.content.queldanas;
static import dmangos.content.bloodmyst;
static import dmangos.content.mulgore;
static import dmangos.content.undercity;
static import dmangos.content.oldworld_tbc; // 2.4.3's old-world scripts
static import dmangos.content.itemeffects;
static import dmangos.content.itemeffects_wrath;
static import dmangos.content.itemgadgets;
static import dmangos.content.itemtoys;
static import dmangos.content.tamingrods;
static import dmangos.content.classscripts_wrath;
static import dmangos.content.classprocs_wrath;
static import dmangos.content.classseals_wrath;
static import dmangos.content.itemprocs;
static import dmangos.content.itemprocs_wrath;
static import dmangos.content.setbonuses;
static import dmangos.content.setbonuses_wrath;
static import dmangos.content.itemquests_wrath;
static import dmangos.content.scourgeinvasion;
static import dmangos.content.wareffort; // the war effort

/// Older instances served on Wrath's client and world data.
version (ClientWotlk) private alias wrathLegacyInstances = AliasSeq!(dmangos.content.auchenai, dmangos.content.bloodfurnace,
    dmangos.content.ramparts, dmangos.content.slavepens, dmangos.content.blackmorass, dmangos.content.karazhan,
    dmangos.content.karazhanopera,
    dmangos.content.karazhanlibrary, dmangos.content.karazhantop, dmangos.content.karazhanterrace,
    dmangos.content.karazhannetherspite, dmangos.content.karazhanchess);
else private alias wrathLegacyInstances = AliasSeq!();

version (ClientWotlk) private alias wrathLegacyOutland = AliasSeq!(dmangos.content.outlandbosses);
else private alias wrathLegacyOutland = AliasSeq!();

/// Every module holding scripts.
version (ClientTbc) private alias tbcInstances = AliasSeq!(
    dmangos.content.ramparts, dmangos.content.bloodfurnace, dmangos.content.shatteredhalls,
    dmangos.content.slavepens, dmangos.content.underbog, dmangos.content.steamvault,
    dmangos.content.manatombs, dmangos.content.auchenai, dmangos.content.sethekk, dmangos.content.shadowlabyrinth,
    dmangos.content.mechanar, dmangos.content.botanica, dmangos.content.arcatraz, dmangos.content.blackmorass,
    dmangos.content.oldhillsbrad, dmangos.content.karazhan, dmangos.content.karazhanopera,
    dmangos.content.karazhanlibrary, dmangos.content.karazhantop, dmangos.content.karazhanterrace,
    dmangos.content.karazhannetherspite, dmangos.content.karazhanchess, dmangos.content.gruulslair,
    dmangos.content.magtheridonslair, dmangos.content.serpentshrine, dmangos.content.theeye,
    dmangos.content.blacktemple, dmangos.content.blacktempleillidan, dmangos.content.blacktempletrash,
    dmangos.content.kruul, dmangos.content.hyjal,
    dmangos.content.hyjalbosses, dmangos.content.hyjalarchimonde, dmangos.content.zulaman,
    dmangos.content.zulamanbosses, dmangos.content.zulamanprisoners, dmangos.content.zulamanzuljin,
    dmangos.content.sunwell, dmangos.content.sunwellkalecgos, dmangos.content.sunwellfelmyst,
    dmangos.content.sunwellmuru, dmangos.content.sunwellkiljaeden, dmangos.content.magistersterrace,
    dmangos.content.magistersdelrissa, dmangos.content.magisterskael, dmangos.content.tbcworld,
    dmangos.content.hellfirepeninsula, dmangos.content.hellfireexorcism, dmangos.content.zangarmarsh,
    dmangos.content.terokkar, dmangos.content.nagrand, dmangos.content.netherstorm,
    dmangos.content.netherstormultris, dmangos.content.netherstormsocrethar, dmangos.content.bladesedge,
    dmangos.content.bladesedgeogrila, dmangos.content.shadowmoon, dmangos.content.netherwingraces,
        dmangos.content.shadowmoonbattle,
    dmangos.content.outlandbosses, dmangos.content.shattrath, dmangos.content.tbcspellsa, dmangos.content.tbcspellsb,
    dmangos.content.tbcspellsc, dmangos.content.spellfades_tbc, dmangos.content.eversong, dmangos.content.ghostlands,
    dmangos.content.queldanas, dmangos.content.bloodmyst, dmangos.content.mulgore, dmangos.content.undercity,
    dmangos.content.oldworld_tbc, dmangos.content.outland_objects, dmangos.content.spellhooks_tbc,
    dmangos.content.shattrath_guards, dmangos.content.shartuul, dmangos.content.bashirlanding, dmangos.content.outlandmap);
else private alias tbcInstances = AliasSeq!();

/// The holidays, of 2.4.3 and of 3.3.5a alike; and 3.3.5a's own.
version (ClientTbc) version = WithHolidays;
version (ClientWotlk) version = WithHolidays;
version (WithHolidays) private alias holidays = AliasSeq!(
    dmangos.content.ahune, dmangos.content.brewfest, dmangos.content.brewfestattack, dmangos.content.midsummer,
    dmangos.content.hallowsend, dmangos.content.headlesshorseman, dmangos.content.childrensweek,
    dmangos.content.holidays_pilgrimsbounty, dmangos.content.holidays_crownchemical,
    dmangos.content.holidays_loveisintheair, dmangos.content.holidays_torches, dmangos.content.holidays_shared,
    dmangos.content.holidays_wrath);
else private alias holidays = AliasSeq!();

alias scriptModules = AliasSeq!(tbcInstances, wrathLegacyInstances, wrathLegacyOutland, holidays,
    dmangos.content.scourgeinvasion, dmangos.content.deadmines,
    dmangos.content.westfall, dmangos.content.spells,
    dmangos.content.stormwind, dmangos.content.ungoro, dmangos.content.shadowfang,
    dmangos.content.wailingcaverns, dmangos.content.worldspellsd,
    dmangos.content.barrens, dmangos.content.ashenvale, dmangos.content.darkshore,
    dmangos.content.desolace, dmangos.content.durotar, dmangos.content.dustwallow,
    dmangos.content.felwood, dmangos.content.feralas, dmangos.content.thousandneedles,
    dmangos.content.tanaris, dmangos.content.teldrassil, dmangos.content.stonetalon, dmangos.content.silithus,
    dmangos.content.winterspring, dmangos.content.azshara, dmangos.content.moonglade,
    dmangos.content.redridge, dmangos.content.arathi, dmangos.content.lochmodan, dmangos.content.silverpine,
    dmangos.content.wetlands, dmangos.content.elwynn, dmangos.content.hinterlands, dmangos.content.swamp,
    dmangos.content.searinggorge,
    dmangos.content.tirisfal, dmangos.content.burningsteppes, dmangos.content.blastedlands,
    dmangos.content.stranglethorn, dmangos.content.easternplaguelands, dmangos.content.westernplaguelands,
    dmangos.content.npcs, dmangos.content.areatriggers, dmangos.content.battlegrounds,
    // Dungeon scripts:
    dmangos.content.razorfenkraul, dmangos.content.razorfendowns, dmangos.content.gnomeregan,
    dmangos.content.scarletmonastery, dmangos.content.uldaman, dmangos.content.zulfarrak, dmangos.content.maraudon,
    dmangos.content.blackfathomdeeps, dmangos.content.sunkentemple, dmangos.content.blackrockdepths,
    dmangos.content.blackrockspire, dmangos.content.stratholme, dmangos.content.scholomance, dmangos.content.diremaul,
    dmangos.content.moltencore, dmangos.content.onyxia, dmangos.content.zulgurub, dmangos.content.blackwinglair,
    dmangos.content.ruinsofahnqiraj, dmangos.content.templeofahnqiraj,
    dmangos.content.templeofahnqiraj_ouro, dmangos.content.naxxramas,
    dmangos.content.naxxramas_feats, dmangos.content.raidfeats, dmangos.content.ulduarfeats,
    dmangos.content.icecrownfeats,
    dmangos.content.naxxramas_quarters, dmangos.content.naxxramas_frostwyrm, dmangos.content.icecrown,
    dmangos.content.icecrowndeathwhisper, dmangos.content.icecrowncannons, dmangos.content.icecrowngunship,
    dmangos.content.icecrownsaurfang, dmangos.content.icecrownplagueworks, dmangos.content.icecrownfestergut,
    dmangos.content.icecrownrotface, dmangos.content.icecrownputricide, dmangos.content.icecrownputricideadds,
    dmangos.content.icecrowncrimsonhall, dmangos.content.icecrowncouncil, dmangos.content.icecrownbloodqueen,
    dmangos.content.icecrownfrostwing, dmangos.content.icecrownsvalna, dmangos.content.icecrowndreamwalker,
    dmangos.content.icecrownsindragosa, dmangos.content.icecrownthrone, dmangos.content.icecrownlichking,
    dmangos.content.icecrownthroneadds, dmangos.content.icecrownfrostmourne, dmangos.content.icecrownweeklies,
    dmangos.content.icecrownshadowmourne, dmangos.content.icecrowntrash, dmangos.content.rubysanctuminfernos,
    dmangos.content.ulduar, dmangos.content.ulduarleviathan, dmangos.content.ulduarignis,
    dmangos.content.ulduarrazorscale, dmangos.content.ulduardeconstructor, dmangos.content.ulduarkologarn,
    dmangos.content.ulduarassembly, dmangos.content.ulduarauriaya, dmangos.content.ulduartrash,
    dmangos.content.ulduarhodir, dmangos.content.ulduarthorim, dmangos.content.ulduarfreya,
    dmangos.content.ulduarmimiron, dmangos.content.ulduarvezax, dmangos.content.ulduarkeepers,
    dmangos.content.ulduaryogg, dmangos.content.ulduaralgalon, dmangos.content.ulduardescent,
    dmangos.content.trialofcrusader, dmangos.content.trialbeasts, dmangos.content.trialjaraxxus,
    dmangos.content.trialchampions, dmangos.content.trialtwins, dmangos.content.trialanubarak,
    dmangos.content.obsidiansanctum, dmangos.content.eyeofeternity, dmangos.content.vaultofarchavon,
    dmangos.content.rubysanctum, dmangos.content.rubysanctumguards,
    dmangos.content.utgardekeep,
    dmangos.content.utgardepinnacle, dmangos.content.utgardepinnacle_fights, dmangos.content.utgardepinnacle_skadi,
    dmangos.content.nexus, dmangos.content.nexus_fights, dmangos.content.northrend_dungeonspells,
    dmangos.content.oculus, dmangos.content.oculus_fights,
    dmangos.content.culling, dmangos.content.culling_fights,
    dmangos.content.hallsofstone, dmangos.content.hallsofstone_fights,
    dmangos.content.draktharonkeep, dmangos.content.draktharon_fights,
    dmangos.content.azjolnerub, dmangos.content.azjolnerub_fights,
    dmangos.content.hallsoflightning, dmangos.content.hallsoflightning_fights,
    dmangos.content.gundrak, dmangos.content.gundrak_fights,
    dmangos.content.violethold, dmangos.content.violethold_fights,
    dmangos.content.ahnkahet, dmangos.content.ahnkahet_fights, dmangos.content.ahnkahet_phases,
    dmangos.content.forgeofsouls, dmangos.content.forgeofsouls_fights,
    dmangos.content.trialofchampion, dmangos.content.trialofchampion_fights,
    dmangos.content.pitofsaron, dmangos.content.pitofsaron_fights,
    dmangos.content.hallsofreflection, dmangos.content.hallsofreflection_fights,
    dmangos.content.boreantundra_rites, dmangos.content.boreantundra_traps,
    dmangos.content.boreantundra_questspells, dmangos.content.boreantundra_amberledge,
    dmangos.content.boreantundra_coldarra, dmangos.content.boreantundra_wilds,
    dmangos.content.northrend_questspells, dmangos.content.howlingfjord_ring,
    dmangos.content.howlingfjord_questspells,
    dmangos.content.dragonblight_wyrmrest,
    dmangos.content.dragonblight_dragonqueen, dmangos.content.dragonblight_eligor,
    dmangos.content.grizzlyhills_emily, dmangos.content.grizzlyhills_camps,
    dmangos.content.grizzlyhills_outhouse, dmangos.content.grizzlyhills_warhead,
    dmangos.content.zuldrak_recruits,
    dmangos.content.frostbrood_skytalons, dmangos.content.sholazar_helice,
    dmangos.content.ruledriven, dmangos.content.zuldrak_betrayal, dmangos.content.zuldrak_gymer, dmangos.content.tournament_duels,
    dmangos.content.dragonblight_questspells,
    dmangos.content.grizzlyhills_questspells,
    dmangos.content.icecrown_questspells, dmangos.content.isleofconquest,
    dmangos.content.northrend_questcasts, dmangos.content.wrathgadgets, dmangos.content.wrathworld_effects,
    dmangos.content.worldquestspells,
    dmangos.content.wrathworld_quests,
    dmangos.content.wrathworld_krolmir,
    dmangos.content.northrend_services, dmangos.content.howlingfjord_harpoons,
    dmangos.content.icecrown_pinnacle, dmangos.content.queldanas_thalorien, dmangos.content.zalazane_tigers,
    dmangos.content.acherus_courier,
    dmangos.content.sholazar_questspells,
    dmangos.content.stormpeaks_questspells,
    dmangos.content.zuldrak_questspells,
    dmangos.content.zuldrak_alchemist, dmangos.content.sholazar_taste_test,
    dmangos.content.sholazar_waygate, dmangos.content.stormpeaks_keystone,
    dmangos.content.stormpeaks_wyrm, dmangos.content.stormpeaks_passengers, dmangos.content.dalaran_trespassers,
    dmangos.content.grizzlyhills_frog, dmangos.content.icecrown_spire,
    dmangos.content.acherus_prison, dmangos.content.acherus_duels,
    dmangos.content.acherus_eye, dmangos.content.acherus_koltira, dmangos.content.acherus_frostbrood,
    dmangos.content.acherus_dawn,
    dmangos.content.icecrown_tournament_training, dmangos.content.wintergrasp_spirit_guide,
    dmangos.content.wintergrasp_people, dmangos.content.childrensweek_northrend,
    dmangos.content.professions, dmangos.content.emeralddragons, dmangos.content.worldobjects,
    dmangos.content.guards, dmangos.content.worldmaps,
    // Spell scripts of items, quests and the world:
    dmangos.content.worldspells, dmangos.content.worldspellsa, dmangos.content.worldspellsb,
    dmangos.content.worldspellsc, dmangos.content.itemeffects, dmangos.content.itemeffects_wrath,
    dmangos.content.itemgadgets, dmangos.content.itemtoys, dmangos.content.tamingrods, dmangos.content.classscripts_wrath,
    dmangos.content.itemprocs, dmangos.content.worldeffects,
    dmangos.content.setbonuses, dmangos.content.setbonuses_wrath, dmangos.content.classprocs_wrath,
    dmangos.content.classseals_wrath,
    dmangos.content.itemprocs_wrath, dmangos.content.itemquests_wrath,
    // The war effort:
    dmangos.content.wareffort);
