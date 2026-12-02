# Slice B: 1.12 world assumptions that are false in 2.4.3

Read-only audit of world/, protocol/, auth/, cluster/, data/ (HEAD bfca49e1 plus the uncommitted working tree).
2.4.3 values come from the 2.4.3 DBC files (read with a small Python reader), TBC-DB (`tbcmangos`), and CMaNGOS-tbc
(Player.cpp, DBCStores.cpp, SpellMgr.cpp, DBCStructure.h, BattleGround.h, Creature.cpp).

Severity: CRITICAL = a core 2.4.3 feature can't be used at all; HIGH = wrong for every player who meets it; MEDIUM = wrong
in a common situation; LOW = cosmetic, GM-only, or a gap that is already tracked.

---

## B1. CRITICAL: Blood Elves and Draenei can't be created (or loaded)

- `world/data/clientdata.d:23` `enum uint playableRaceMask = 0xFF;` ("the eight playable 1.12 races").
- `world/data/worlddata.d:1499` `foreach (ubyte race; 1 .. 9)` (the `playercreateinfo_skills` expansion).

How `playableRaceMask` drops races 10 and 11 in a 2.4.3 build:
- `clientdata.d:977` skips every `CharSections` row for races 10 and 11, and `clientdata.d:983` skips every
  `CharacterFacialHairStyles` row. So `validateAppearance` (`playercreate.d:1284-1297`) finds no skin. `createCharacter`
  (`session/charscreen.d:126`) then returns `CHAR_CREATE_FAILED` before anything else runs.
- `worlddata.d:1463` `playable()` skips the `playercreateinfo` rows for races 10 and 11. TBC-DB has 12 of them, on map 530,
  zones 3431 and 3526. So even with appearance fixed, `CharacterBuilder.create` (`playercreate.d:336`) logs "no
  playercreateinfo" and fails. `loadAbilities` (`playercreate.d:414`) also returns false for any existing BE or Draenei
  character.
- `worlddata.d:1496` and `:1499` drop their skill rows: Thalassian, the Draenei language 759, racial skills and weapon
  skills. `pvp.d:299` (`enemyStart`) never treats Eversong, Azuremyst or Sunstrider as an enemy start zone.

docs/tbc-survey/6-rules-data.md §2 says "our creation is mask/DBC driven: no race limits found". That is wrong, and the
2.4.3 load generator didn't catch it because it always creates a human warrior (`loadgen/bot.d:282`).

**Impact:** neither new race can be made in 2.4.3. **Fix:**
- `playableRaceMask = isTbc ? 0x6FF : 0xFF` (races 1–8, 10 and 11; 9 Goblin is not playable).
- In `worlddata.d:1499`, iterate over the bits of `playableRaceMask` (or `1 .. 12`).
- Add a BE or Draenei create to the 2.4.3 bot.

**Sure:** very (traced through the code; the TBC-DB rows are confirmed).

## B2. HIGH: kill XP in the Blood Elf and Draenei starting zones gets Outland's +235

`world/character/loothandlers.d:978` `value.outland = entry.expansion >= 1;` uses Map.dbc's `addon` alone. Map 530 has
addon 1, so every kill on map 530 counts as Burning Crusade content, Eversong and Azuremyst included.

CMaNGOS-tbc `GetContentLevelsForMapAndZone` first maps the zone to its virtual map
(`GetVirtualMapForMapAndZone`: WorldMapArea.dbc `virtual_map_id`). In the 2.4.3 file:
- These zones have virtual map 0 or 1: Eversong 3430, Ghostlands 3433, Silvermoon 3487, Isle of Quel'Danas 4080 (map 0);
  Azuremyst 3524, Bloodmyst 3525, the Exodar 3557 (map 1). They are "content 1-60", so +45.
- Only the real Outland zones (virtual map -1) get +235.

We don't load WorldMapArea.dbc at all.

**Impact:**
- A level 1 BE or Draenei gets (5+235)/(5+45) = 4.8× kill XP, and 3.7× at level 5. Their first 20 levels go by in
  minutes.
- The same `outland` flag drives anything else keyed on content level.

**Fix:**
- Load WorldMapArea.dbc (format `xinxxxxxi`: area id, virtual map).
- Add `virtualMap(map, zone)`.
- Set `outland` from the virtual map's `expansion`, using the victim's zone.

**Sure:** very (read from the DBC; CMaNGOS-tbc DBCStores.cpp:747-770).

## B3. HIGH: flying mounts and Flight Form work in Azeroth (no flying-area check)

2.4.3 flying is allowed only where the virtual map is a continent with addon ≥ 1:
- The spells carry AttributesEx4 0x04000000 (`SPELL_ATTR_EX4_ONLY_FLYING_AREAS`). There are 53 such spells in the 2.4.3
  Spell.dbc, among them 32235/32243 (gryphon and wind rider) and 33943/40120 (Flight Form).
- CMaNGOS-tbc `SpellMgr::GetSpellAllowedInLocationError`: `v_map = GetVirtualMapForMapAndZone`, then
  `if (!mapEntry || mapEntry->addon < 1 || !mapEntry->IsContinent()) return SPELL_FAILED_REQUIRES_AREA`, where
  `IsContinent` is 0, 1 or 530.

Our spell code has no such check:
- `world/spells` has no `REQUIRES_AREA` or flying-area test.
- `moveorders.d:309` grants `canFly` whenever a fly or fly-mount aura is present.

The same function also enforces Spell.dbc's `AreaId` and EX6 not-in-raid. Neither exists here; they belong to the spells
slice.

**Impact:** players can mount up and fly over Stormwind, Orgrimmar, Quel'Danas (virtual map 0) and every 1.12 map. That
skips terrain, quests and world content, and unbinds the PvP map. **Fix:** a cast check implementing the rule above,
needing B2's virtual map. **Sure:** very that the server doesn't check it. Medium on how much the 2.4.3 client stops on
its own (it may grey the button out in some places; the server must still refuse).

## B4. HIGH (until 2.4.3 terrain exists) / MEDIUM (after): all of map 530 reads as "Eversong Woods"

`world/data/clientdata.d:971` reads:

```d
if (area.zone == 0 && area.mapId != 0 && area.mapId != 1)
    areaFlagByMap.require(area.mapId, area.exploreFlag);
```

This is the 1.12 "only 0 and 1 are continents" rule. For map 530 it keeps the lowest zone id with that map: Eversong
Woods 3430 (explore flag 1581). `Terrain.areaFlag` (`terrain.d:689`) falls back to it wherever there's no tile, and
`knows()` (`terrain.d:592`) then says true. CMaNGOS-tbc (DBCStores.cpp:286) excludes 530:
`area->mapid != 0 && area->mapid != 1 && area->mapid != 530`.

**Impact:** `data-2.4.3` has no maps today (TBC-PLAN phase 1 #11), so every point of map 530 reads as zone Eversong
Woods (team Horde). That covers Hellfire, Shattrath and Azuremyst:
- Alliance players are PvP-flagged across all of Outland on PvP realms, and on every realm once B1 is fixed (Eversong
  becomes a Horde start zone).
- Zone channels say "General - Eversong Woods".
- Exploration credits Eversong, and weather and world states are Eversong's.
- `knows()` stops the "unknown point" fallbacks from working.

After extraction it still applies to every point off the tiles. **Fix:** `!isContinent` with `isContinent` including 530
(see B6). **Sure:** very (the DBC shows 3430 is first).

## B5. MEDIUM: new 2.4.3 characters start with no flight paths

`world/character/playercreate.d:387-388` reads `result.taxiMask[0] = raceEntry.startingTaxiMask;`. The 2.4.3 ChrRaces.dbc
has no such column: `chrRacesFormat`'s TBC string puts `z` (no column, left 0) there, `clientdata.d:104`. So every 2.4.3
character starts with no taxi nodes.

CMaNGOS-tbc `PlayerTaxi::InitTaxiNodesForLevel` (Player.cpp:276-306) hard-codes them:
- per race: Human 2, Orc and Troll 23, Dwarf and Gnome 6, Night Elf 26 and 27, Undead 11, Tauren 22, Blood Elf 82,
  Draenei 94;
- per team: Alliance 100 (Honor Hold), Horde 99 (Thrallmar);
- 213 (Shattered Sun Staging Area, 2.4).

**Impact:** a new 2.4.3 character doesn't know its capital's flight master. Arriving through the Dark Portal, it doesn't
know Honor Hold or Thrallmar. **Fix:** under `isTbc`, set those nodes (bit n-1) instead of the DBC column. They fit in
our 8 mask words. **Sure:** high.

## B6. MEDIUM: Outland's world pools aren't durable; `isContinent` is 1.12's

- `world/creatures/pools.d:36` `if (spawn.map == 0 || spawn.map == 1)`
- `world/objects/pools.d:34` `if ((spawn.map == 0 || spawn.map == 1) && spawn.respawnSeconds >= 0)`

Only pools on maps 0 and 1 get durable choices and deadlines (`creature_pool_state` and the game object equivalent). Every
open-world pool on 530 is left to the non-durable chooser: rare spawns, Fel Iron and Adamantite veins, herbs, chests.

**Impact:**
- Their placement and respawn deadlines don't survive a restart or a region handoff.
- In a cluster that splits map 530 across nodes, two nodes can decide the same pool independently. This is the bug class
  the durable pools were written to prevent on 0 and 1.

Same assumption, harmless today:
- `world/data/clientdata.d:518-521` `isContinent` is `mapId == 0 || mapId == 1` (unused, but wrong for 2.4.3; CMaNGOS-tbc
  includes 530).
- `world/main.d:783` counts only 0 and 1 as continents in its log line.

**Fix:**
- `isContinent`: `mapId == 0 || mapId == 1 || (isTbc && mapId == 530)`.
- The pools: test `client.maps.lookup(map)` for `!isDungeon && !isBattleground`, or use `isContinent`.

**Sure:** high on the code; medium on how often it bites outside a cluster.

## B7. MEDIUM: no sanctuary: Shattrath is a PvP zone

The 2.4.3 AreaTable has `AREA_FLAG_SANCTUARY` 0x800 on Shattrath 3703 (flags 0x4D28), Aldor Rise, Scryer's Tier, Lower
City, Terrace of Light and the Stair of Destiny. No 1.12 area has it.

CMaNGOS-tbc `Player::UpdateZone` (Player.cpp:7237-7247) handles it:
- in a zone flagged sanctuary: `SetPvPSanctuary(true)` (PLAYER_FLAGS 0x10000), `UpdatePvP(false, true)`, and the FFA flag
  is cleared;
- `IsPvPSanctuary` then forbids attacks.

Ours:
- `pvp.d:72-73` only stops *enforcing* PvP for team 6.
- Nothing sets or tests the sanctuary flag (`PlayerFlags` has no 0x10000), and a flagged player stays flagged.

**Impact:** PvP-flagged players fight in Shattrath, and FFA-realm players are free-for-all there. **Fix:** in
`exploration.updateZone`, under `isTbc`: on a 0x800 zone, set PLAYER_FLAGS 0x10000, unflag and drop FFA, and make the
attack check refuse targets that have it. **Sure:** high on the gap. It is a 2.x feature with no 2.4.3 handling.

## B8. MEDIUM: battleground brackets: level 70 shares Warsong Gulch's 60–69 bracket

`world/instances/bgqueue.d:93` `enum uint bracketCount = 6`, and `bracketOf` clamps to `bracketCount - 1`. CMaNGOS-tbc
`MAX_BATTLEGROUND_BRACKETS` is 7 (BattleGround.h:183-186). TBC-DB `battleground_template`: WSG MinLvl 10, MaxLvl 70.

| BG | min | 2.4.3 brackets | ours |
|---|---|---|---|
| WSG | 10 | 10-19 … 60-69, 70 (7) | (70-10)/10 = 6 clamps to 5, so 70 joins 60-69 |
| AB | 20 | (6) | fine |
| AV | 51 | 51-60, 61-70 | fine |

**Impact:** level 70s are queued and matched with level 60–69s in WSG. **Fix:**
- `bracketCount = isTbc ? 7 : 6`.
- The arrays sized by it are in the saved queue checkpoint (`bgqueue.d:177-180`), so version the checkpoint.

**Sure:** high.

## B9. LOW (tracked): the Draenei language is missing

`world/session/opcodes.d:741-766`: `Language` has no `LANG_DRAENEI = 35`, and `languageSkills` has no 35 → 759. 2.4.3
also adds 36 (Zombie), 37 (Gnomish Binary) and 38 (Goblin Binary).

**Impact:**
- `chathandlers.d:256` answers a Draenei speaking Draenei in a channel with "Unknown language".
- `learnGmLanguages` (`player.d:1115`) skips it.

TBC-PLAN phase 3 lists it. **Fix:** add the members under `isTbc`. **Sure:** very.

## B10. LOW: Blood Elf and Draenei mount trainers refuse silently

`world/creatures/npchandlers.d:698`:

```d
static immutable uint[9] texts = [0, 5861, 5863, 5865, 5862, 624, 5864, 4881, 5816];
```

This table is indexed by race. For races 10 and 11 the index is out of range, so `refusal == 0` and the function returns
false with no gossip. CMaNGOS-tbc (Creature.cpp:1049-1050) answers Blood Elf 5862 and Draenei 5864.

An aside, for both versions: CMaNGOS also lets an exalted player train with another race's mount trainer
(Creature.cpp:1029-1033). We don't. That's worth checking against a primary source for 1.12.

**Fix:** use `uint[12]` with `[10] = 5862, [11] = 5864`. **Sure:** high.

## B11. LOW (tracked): arenas and Eye of the Storm missing from the map and battleground tables

- `MapType` (`clientdata.d:527-533`) has no 4 = arena. Arena maps 559, 562 and 572 count as neither dungeon nor
  battleground, so as open world:
  - `main.d:755` doesn't mark them `whole`;
  - a teleport there enters the one shared map.
- `BattlegroundType` and `battlegroundMaps` (`bgqueue.d:31-40`) and `battlegroupMaps` (`battlegrouplease.d:8`) stop at
  AB. EotS (type 7, map 566) is absent, and the battleground power-ups (`gameobject.d:414`) list 489 and 529 only.

The loaders skip the unknown rows safely (`worlddata.d:930`, `:937`). These are phase 4 features, already listed
(survey 4 §192, 5 §398, 6 §367). **Fix:** add arena to `MapType` now, so the maps are instanced rather than shared.
**Sure:** very.

## B12. LOW: GM skill commands give new skills a maximum of 300

`world/gm/admin.d:852` and `world/gm/staff.d:263` use `applySkill(skill, 1, 300)` for a skill the target lacks. In
2.4.3 professions reach 375 (Master tier). GM-only; the trainer path is SkillTiers-driven and fine. **Fix:** take the
maximum from SkillTiers, or use `isTbc ? 375 : 300`. **Sure:** high; impact low.

## B13. INFO: the auth's default `allowed_builds` has no 8606

`auth/config.d:38` defaults to `[5875, 6005, 6141]`. A 2.4.3 realm needs 8606 configured, and `~/dmangos-server/authserver.json`
has no `allowed_builds` key, so it takes this default. Config only. **Fix:** add 8606 to the default, or document it.

---

## Checked and fine

- **Levels:**
  - `max_player_level` defaults to 70 under `isTbc` (`config.d:229`). XP, rest, pet XP, quest money at the cap and
    exploration all use it.
  - `PLAYER_FIELD_MAX_LEVEL` 70 matches CMaNGOS-tbc's expansion maximum.
  - Grey level, zero difference, quest XP divisors, armor above 59 and keyring: all `isTbc`-switched.
  - The `level*5` weapon and defense skill caps, and talent points `level-9`, are the same rule.
  - `worlddata.maxLevel` is 255.
  - Melee crit and dodge use the 2.4.3 game tables.
- **Skills:**
  - Profession and riding maxima come from SkillTiers.dbc (375 tier present). Riding 762 is a "rank" skill.
  - Jewelcrafting is category-driven.
  - Languages at 300 are the same rule in 2.4.3.
  - `playableClassMask` (no 6, no 10) is right for 2.4.3.
- **Races elsewhere:**
  - Team comes from ChrRaces everywhere (`teamForRace`). Factions and reputation come from Faction.dbc masks
    (`maskOf(race)`).
  - Quest `RequiredRaces` and item `AllowableRace` use `1 << (race-1)`.
  - The who list's `1 << race` is the client's encoding.
  - The cluster's replication mask allows race ≤ 32.
  - The GM race-name tables have 12 entries.
  - CharStartOutfit has the same layout in 2.4.3 (106 rows include races 10 and 11).
- **Maps:**
  - Transports are data-driven; `transports.d`'s map 0/1 tests are unit tests only.
  - The cluster's region partition is driven by Map.dbc (`isDungeon || isBattleground`); service maps are `0xFFFF0000+`.
  - Graveyards, homebinds and starts come from the world database.
  - Raid resets: no `data-2.4.3/instance-resets.csv`, so `instance_template.reset_delay` is used.
  - Map.dbc `expansion` reads 1 for 530, 532 and 540 (checked against the file).
- **Zones:**
  - Capitals rest through AREA_FLAG_CAPITAL 0x100, which Shattrath, Silvermoon and the Exodar all carry in 2.4.3.
  - Enforced PvP keys on AreaTable team (2, 4, 6 as in 2.4.3).
  - The FFA arena flag is 0x80.
  - The war effort's `capitalZones` and world PvP's EPL and Silithus ids are 1.12 content (Outland world PvP is a missing
    feature, not a wrong value).
- **Exploration:** our 64 explored-zone words against 2.4.3's 128: the highest 2.4.3 explore flag is 1768, which is under
  64×32, so nothing is lost.
- **Honor:** the 1.12 rank formulas (`honor.d:210` `level >= 60`) are skipped under `isTbc` (`honor.d:595`). 2.4.3
  honor is a tracked phase 4 feature.
- **Tracked elsewhere, not repeated:** ghost entrances (2.4.3 reads -1; TBC-PLAN phase 3 says to take them from Map.dbc),
  the 16-word taxi mask (phase 2), creature expansion stats, and the missing 530 terrain (phase 1 #11).
