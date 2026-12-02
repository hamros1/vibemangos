# 2.4.3 survey, slice 6: game rules and data

Primary sources: the 2.4.3 client's DBC files in `~/dmangos-server/data-2.4.3/dbc` (Spell.dbc 28,315 records,
the ten `gt*.dbc` tables, SummonProperties, ChrRaces, Map, Talent, SkillLineAbility), read with a small Python DBC
reader (scratchpad `tbc-survey/rules/*.py`). Cross-checks: CMaNGOS-tbc `master` (Player.cpp, Unit.cpp,
StatSystem.cpp, Formulas.h, SpellAuraDefines.h, SpellEffectDefines.h, SpellTargetDefines.h, SharedDefines.h,
SpellMgr.cpp/h, Pet.cpp, ItemPrototype.h, Item.h, AuctionHouseHandler.cpp, AuctionHouseMgr.cpp, QuestDef.cpp,
DBCStores.cpp, DBCStructure.h), against CMaNGOS-classic for what changed. The TBC-DB dump is
`sql/local/tbcmangos.sql.gz`.

Sizes: S < 1h, M = a few hours to a day, L = days. "Blocks" = blocks basic play (create, level, quest, fight,
use class basics, bank, vendor, auction) on a 2.4.3 realm.

## 0. The ones that block basic play (short list)

| # | what | size |
|---|---|---|
| 1 | `max_player_level` default 60, `PLAYER_FIELD_MAX_LEVEL` never set | S |
| 2 | every summon is effect 28 + SummonProperties in 2.4.3: totems, companions, Eye of Kilrogg, Inferno, Force of Nature, Water Elemental all go to our guardian handler | M |
| 3 | implicit targets 64..93 unknown: Blizzard (76), Arcane Missiles (77) and 33 other player spells do nothing | M |
| 4 | inventory slot layout (bank 28 slots, 7 bank bags, buyback 74..85, keyring 86..117) is 1.12's | M |
| 5 | enchantment slots: 11 in 2.4.3 (sockets 2..5, properties 6..10), ours 7 with properties at 3..5 | M |
| 6 | aura slots: 56 (40 positive) in 2.4.3, ours 48 (32): debuffs land in buff slots | S |
| 7 | auction durations 12/24/48 h: ours accepts only 2/8/24 h, so 12 h and 48 h auctions are dropped silently | S |
| 8 | creature stats: TBC-DB `creature_template_classlevelstats` has `BaseHealthExp1`/`BaseDamageExp1` chosen by `creature_template.Expansion`; we read Exp0 only, so Outland creatures have 1.12-curve health and damage | S |
| 9 | combat ratings on items (stat types 12..37) ignored; gt tables not loaded; 1.12 crit/dodge/regen fits used | L |
| 10 | no 2.4.3 terrain at all (`data-2.4.3` has only `dbc/`): no heights, areas, LOS, paths on any map; Blood Elf and Draenei start on map 530 | M (extractor) |
| 11 | class scripts keyed on 1.12 spell ids and family flags: 342 of 3,616 classed spells changed family flags, some ids are other spells in 2.4.3 | M-L |

## 1. Level cap, experience, rest

**Level cap.** ours: `world/core/config.d:229` `max_player_level = 60` (default for every build), used by
`gm/quest.d:501`, `questhandlers.d:1001`, `player.d:863` (rest), `pethandlers.d:414,1320,1362,1489`.
2.4.3: 70. A 2.4.3 build needs the default 70 (the harness config too). impact: feature missing (no XP past 60;
rest stops at 60). size S. Blocks.

**PLAYER_FIELD_MAX_LEVEL** (UNIT_END+0x534 in `tbcUpdateFields`): never written (grep: 0 uses). CMaNGOS-tbc sets it
to the config cap at login (`Player::InitStatsForLevel`). The client compares level to it to show the XP bar.
impact: wrong display (no XP bar, or one at max). size S.

**XP table.** ours: `player_xp_for_level` (`worlddata.d:697`, `xpForLevel` 610), data-driven: TBC-DB's table has
1..69 and the 2.3 reductions for 11..59 already. Identical code; data OK.

**Grey level.** ours: `character/experience.d:11` `grayLevel`: `level - 1 - level/5` for 40+ (47 at 60, 55 at 70).
2.4.3 (CMaNGOS-tbc Formulas.h `GetGrayLevel`): `<=39` same, `<=59` same, `>=60` `level - 9` (51 at 60, 61 at 70).
Feeds kills, honor and reputation. impact: wrong rule (grey too low at 60..70). size S.

**Kill XP base.** ours: `experience.d:56` `baseGain` `level*5 + 45`. 2.4.3 (Formulas.h `BaseGain`): `+45` for
content 1-60, `+235` for content 61-70 (`GetContentLevelsForMapAndZone`: map 530 / the expansion's maps and zones).
`GetZeroDifference` (17 at 60+), elite x2 / x2.5 in non-raid, group rate: identical. impact: Outland kills give
~1/3 too little XP. size S (needs the map's expansion: Map.dbc field 124 `addon`).

**Quest XP.** ours: `quests.d:233` `questXp`: `RewMoneyMaxLevel / 0.6` for every quest level. 2.4.3
(QuestDef.cpp `Quest::XPValue`): divisor 0.6 for q<=60, 1.2 / 2.4 / 3.6 / 4.8 / 6.0 for 61/62/63/64/65+; the
reduction steps 80/60/40/20/10% are the same (CMaNGOS-tbc rounds with `ceilf`, ours rounds to fives). impact: quests of
61+ give 2-10x too much XP. size S.

**Quest level signed** (`QuestLevel` -1 = player's level): ours `quests.d:94` `int questLevel`, `levelFor`:
identical handling. **Quest columns ignored**: `CharTitleId`, `RewMaxRepValue1..5`, `RewHonorableKills`
(`quests.d:355` query has none): titles, honor kills from quests missing. size S each (with their features).

**Rested XP.** ours `experience.d:163` (5% of a level per 8 h, 1.5 levels cap), `restedBonus` 176. CMaNGOS-tbc
identical; no 2.x patch note. Identical. Only the cap (`setRestBonus`, maxPlayerLevel) differs, see above.

**Exploration XP**: `exploration_basexp` (TBC-DB has to 70): data, identical code. But exploration needs the
terrain's area flags (section 13): no 2.4.3 terrain, so no exploration at all on 2.4.3. Blocks a feature.

## 2. New races (Blood Elf 10, Draenei 11)

- ChrRaces.dbc (2.4.3, 16 rows): BE team 1 (Horde), faction template 1610, models 15476/15475; Draenei team 7,
  1629, 16125/16126. Our `chrRacesFormat` reads them (`clientdata.d:104`); `teamForRace` (1157) by team id: works.
- TBC-DB `playercreateinfo`: race 10 classes 2,3,4,5,8,9 on map 530 zone 3431 (Sunstrider Isle); race 11 classes
  1,2,3,5,7,8 on map 530 zone 3526 (Ammen Vale). `playercreateinfo_*`, `player_levelstats` cover them. Our
  creation is mask/DBC driven (`playercreate.d:353,420`): no race limits found. CharStartOutfit.dbc (106 rows) in
  its 2.4.3 format. Identical code.
- Race name tables `gm/targets.d:289`, `gm/help.d:56` already have 12 entries. OK.
- **Draenei language** (LANG_DRAENEI = 35, skill 759): missing from `Language` / `languageSkills`
  (`session/opcodes.d:728-753`). Channel chat (`chathandlers.d:256`) answers "Unknown language." to a Draenei
  speaking Draenei; anything iterating `languageSkills` (`player.d:1092` learnGmLanguages) skips it. impact: wrong
  rule / chat refused. size S. Thalassian (10, skill 137) exists.
- **Starting zones on map 530**: no 2.4.3 terrain data (section 13). The characters enter (the harness bot does)
  but without heights/areas/LOS. Blocks BE/Draenei play quality, not login.
- Racials (Arcane Torrent, Mana Tap, Gift of the Naaru, Heroic Presence): ordinary spells; whether they work depends on
  section 6 (no new effect types among them found).

## 3. Stats, combat ratings, regeneration (gt tables)

None of the 10 `gt*.dbc` tables is loaded (CMaNGOS-tbc DBCStores.cpp loads all; ours: none, see section 15).
Values read from the 2.4.3 files (index `(class-1)*100 + level-1`; ratings `rating*100 + level-1`):

| table | L60 / L70 examples |
|---|---|
| gtChanceToMeleeCrit (agi per 1%) | warrior 20.0/33.0, rogue 28.2/40.0, hunter 33.2/40.0, paladin 19.5/25.0, mage 22.7/25.0, druid 20.3/25.0 |
| gtChanceToMeleeCritBase | warrior 1.14%, paladin 0.65, hunter -1.53, rogue -0.30, priest 3.18, shaman 1.67, mage 3.46, warlock 2.0, druid 0.96 |
| gtChanceToSpellCrit (int per 1%) | paladin 54.1/80, priest 66.2/80, mage 69.9/80, warlock 60.6/82.0, shaman 57.1/80, druid 61.0/80 |
| gtChanceToSpellCritBase | paladin 3.34, hunter 3.60, priest 1.24, shaman 2.20, mage 0.91, warlock 1.70, druid 1.85 |
| gtCombatRatings (rating per 1% / per point) | defense 1.5/2.365, dodge 12/18.92, parry 15/23.65, block 5/7.885, hit 10/15.77, spell hit 8/12.62, crit 14/22.08, resilience 25/39.42, haste 10/15.77, weapon skill & expertise 2.5/3.942 |
| gtOCTRegenHP (first 50 spirit) | warrior 0.625, rogue 0.357, paladin 0.263, hunter 0.2, priest 0.192, shaman 0.172, druid 0.139, warlock 0.128, mage 0.119/0.122 |
| gtRegenHPPerSpt (spirit past 50) | warrior 0.5, rogue 0.333, paladin/hunter 0.125, druid 0.0625, shaman 0.0714, warlock 0.0455, priest/mage 0.0417 |
| gtRegenMPPerSpt | casters 0.011 at 60, 0.0093 at 70 |
| gtOCTRegenMP | 0.25 casters (unused by CMaNGOS-tbc) |

**Melee crit from agility.** ours `character/stats.d:440` `agilityPerPercent`: 1.12 linear fit level 1..60
(20 agi a % for most at 60, rogue 29, hunter 53), no class base crit. 2.4.3 (Player.cpp
`GetMeleeCritFromAgility`): `base[class] + agi * gtChanceToMeleeCrit[class][level]`, both from the tables (hunter
33.2 at 60, not 53). impact: wrong crit at every level for 2.4.3. size S (load two tables, one formula).

**Dodge from agility.** ours `stats.d:474`: class base dodge table + `agi / agilityPerPercent(dodge)`.
2.4.3 (Player.cpp `GetDodgeFromAgility`): `agi * critRatio * {warrior 1.1, paladin 1, hunter 1.6, rogue 2, priest
1, shaman 1, mage 1, warlock 1, druid 1.7}`; base dodge from `StatSystem.cpp UpdateDodgePercentage` (+ dodge rating
/ `gtCombatRatings`, + defense rating's skill * 0.04). Cores' 2.x multipliers are CMaNGOS's own (no primary
source); OregonCore uses the same table. size S.

**Spell crit from intellect.** ours `spellhandlers.d:4585` `spellCrit()`: 1.12 base + Tseric's 60 point + CMaNGOS
fit. 2.4.3 (`GetSpellCritFromIntellect`): `base[class] + int * gtChanceToSpellCrit`. size S.

**Health regeneration.** ours `player.d:657-680` `healthRegenPerTick`: 1.12 class lines (e.g. warrior
`spirit*0.8+6` per 2 s); sitting x4/3 (`sittingHealthRegen`). 2.4.3 (Unit.cpp `OCTRegenHPPerSpirit`,
Player.cpp `RegenerateHealth`): `min(spirit,50)*gtOCTRegenHP + max(spirit-50,0)*gtRegenHPPerSpt` per tick,
sitting x1.5. size S.

**Mana regeneration (2.4.0).** ours `player.d:707` `spiritManaPerSecond`: 1.12 `spirit/5+15` (etc.) per 2 s.
2.4.3 (StatSystem.cpp `Player::UpdateManaRegen`): per second `sqrt(int) * spirit * gtRegenMPPerSpt[class][level]`
x `MOD_POWER_REGEN_PERCENT`; plus mp5 (`MOD_POWER_REGEN` /5) and `SPELL_AURA_MOD_MANA_REGEN_FROM_STAT` (219, new);
while casting: mp5 + the `MOD_MANA_REGEN_INTERRUPT` share (capped 100). The result is shown in
`PLAYER_FIELD_MOD_MANA_REGEN` and `_INTERRUPT` (never set by us). 2.2.0: a rate change first pays the elapsed part
of the tick at the old rate (`RegenerateAll(min(2000, m_regenTimer))`), ours does not. Five-second rule itself
(`manaSpent`, `player.d:691`): identical. size M (formula S, the two fields and the 2.2 partial tick S each).

**Combat ratings.** ours: none. Item stat types read are 0..7 only (`stats.d:30-39`); `stat_type` 12..37 (defense,
dodge, parry, block, hit x3, crit x3, hit/crit taken x6, haste x3, generic hit/crit/haste, resilience 35,
expertise 37) are dropped; aura 189 `MOD_RATING` has an enum member but no handler (grep: no use); 220
`MOD_RATING_FROM_STAT` unknown. `PLAYER_FIELD_COMBAT_RATING_1` (24 fields), `PLAYER_EXPERTISE`,
`PLAYER_OFFHAND_EXPERTISE`, `PLAYER_SPELL_CRIT_PERCENTAGE1` (7), `PLAYER_SHIELD_BLOCK`,
`PLAYER_FIELD_MOD_HEALING_DONE_POS`, `PLAYER_FIELD_MOD_TARGET_RESISTANCE` are never written. 2.4.3
(Player.cpp `ApplyRatingMod`, `UpdateRating`, `GetRatingMultiplier = 1/gtCombatRatings`): each rating feeds its
chance (dodge, parry, block, hit, crit, spell hit/crit), defense skill (`CR_DEFENSE_SKILL` adds skill), weapon skill
(mainhand/offhand/ranged ratings add to the skill used in the attack table), haste (attack time and cast time
percent mods), expertise (0.25% less dodge and parry per point; `UpdateExpertise`), resilience
(`CR_CRIT_TAKEN_*`: less chance to be crit; crit damage taken reduced by 2x that %, melee/ranged and spell; 2.2: DoT
damage reduced; 2.4: mana drain reduced). Outland gear is mostly ratings, so a 2.4.3 character's sheet and rolls
ignore most of its gear. impact: wrong rule everywhere past ~60. size L (one subsystem: rating store, the
fields, and every consumer: `combat/package.d` missChance/dodgeChance/parryChance/critChance,
`spellhandlers.d` spell hit/crit, `auras.d` attack/cast time factors). There is no armor penetration rating in 2.4.3
(that is 3.0); armor penetration is aura 123 (`MOD_TARGET_RESISTANCE`), as in 1.12.

**Armor reduction.** ours `combat/package.d:859` `0.1*armor/(8.5*L+40)`. 2.4.3 (Unit.cpp
`CalcArmorReducedDamage`): level above 59 becomes `L + 4.5*(L-59)` (the wiki's `A/(A+467.5L-22167.5)`), so armor is
worth less at 61..70. size S.

**Glancing.** ours `combat/package.d:696` `glanceChance` `10 + 2*difference` (wand users level-based <30);
2.4.3 (Unit.cpp `CalculateEffectiveGlanceChance`): `10 + 1*difference` (2.1.0 "far rarer"), wand users
`level + difference` below 30. Glance damage (`CalculateGlanceAmount`) uses the capped skill (2.0.1). size S.

**Rage from damage dealt (2.0.1).** ours `combat/package.d:1012` `rageReward` (1.12). 2.4.3 (Unit.cpp:964-975):
`RewardRage(damage, weaponSpeedHitFactor)` with hit factor 3.5 (MH) / 1.75 (OH), doubled on crit, times weapon
speed. size S.

**Crit, miss, dodge, parry, block vs skill**: the skill-gap shapes in `combat/package.d:600-740` match
CMaNGOS-tbc (`CalculateEffective*Chance`): identical apart from glance and the ratings/expertise inputs. Crit
suppression 1.8% vs +3 levels: identical. Defense cap for crit immunity at 70 (490) follows from the generic
`0.04 * gap`: identical once defense rating exists. Shield block value `str/20 - 1`: identical
(`Player::GetShieldBlockValue`).

**Weapon skill.** Racial weapon skills became expertise in 2.3.0: the 2.4.3 data has Human/Orc "Sword/Mace/Axe
Specialization" as aura 240 `MOD_EXPERTISE` (unknown to us). Weapon skill itself and `skillMaxForLevel` (5 a
level): identical.

## 4. Talents

- Talent.dbc 2.4.3: 21 fields, 5 ranks (CMaNGOS-tbc `TalentEntryfmt` identical to ours, `clientdata.d:465`),
  579 talents, rows to 9 (41-point talents). Points `level - 9` (`player.d:1604`: 61 at 70): identical.
- Talent reset price (`talenthandlers.d:153`): 1, 5, 10, +5 to 50 gold, -5/month: CMaNGOS-tbc
  `Player::resetTalentsCost` identical.
- Pet talents are 3.0, not 2.x: no pet talents in 2.4.3 (Pet.cpp still has loyalty, training points). Nothing to do.
- Talent spells whose ids moved: see section 6 (spell id re-use).

## 5. Pets

- Hunter pets: loyalty, training points, happiness all remain in 2.4.3 (CMaNGOS-tbc Pet.cpp:283-293, 755-819,
  `character_pet` columns `loyaltypoints, loyalty, trainpoint`): identical design.
- **Pet scaling (2.0.1).** ours: none (pets' stats from `pet_levelstats`/templates, `creatures/pet.d:494`). 2.4.3
  (Pet.cpp:1455-1481 `UpdateScalingAuras`): passive client spells cast on every pet: hunter 34902/34903/34904,
  warlock 34947/34956/34957/34958, Infernal/Doomguard 36186..36190, Water Elemental 35657..35660, Fire/Earth
  Elemental 35665..35676. Their amounts are 1 in Spell.dbc (aura 29 stat, 99 AP, 13 spell damage, 22 resistances);
  the core computes the shares of owner's stamina, intellect, AP, spell damage, armor, resistances. size M.
- Pet XP to 70, PETNEXTLEVELEXP at cap: follows the level-cap fix.
- Felguard (30146), Water Elemental (31687, effect 28 + SummonProperties 67 pet group): see section 6 summon.

## 6. The spell system (Spell.dbc 2.4.3 vs our ids, `spells/ids.d`)

Our enums (`ids.d`) stop at effect 129, aura 191, target 63; `knownOr` (`ids.d:455`) turns anything above into
`none` and counts it, so the spells below silently lose those effects.

**Numbering of the shared ranges.** CMaNGOS-classic vs CMaNGOS-tbc headers compared name by name: aura types
0..191 identical; implicit targets 0..63 identical; effects 0..129 identical except: 126 is
`STEAL_BENEFICIAL_BUFF` (Spellsteal), 127 `PROSPECTING`, and the summon split below. Proc flag bits identical
(tbc adds `PROC_FLAG_DEATH` 0x01000000).

**Summons (biggest).** In 2.4.3 effects 41, 42, 73, 74, 87, 88, 89, 90, 93, 97, 112 are not used by a single spell
(counted: 0 each); all 1,435 summon effects are effect 28 `SUMMON` with `EffectMiscValueB` (columns 113..115)
naming a SummonProperties.dbc row: (id, group, faction, type, slot, flags); e.g. 64 (703 spells: wild), 61 (318:
type 2 guardian), 41 (critter, type 5), 63/81/82/83 (totems, type 4, slots 1..4), 67 (pet group: Water
Elemental), 65/427/428 (controllable: Eye of Kilrogg). Ours: `effects.d:716` routes `SpellEffect.summon` to
`guardians.summonGuardianEffect`; totems (`effects.d:338`), critters (426), possessed (731), wild (231), demon
(545) only answer 1.12's split ids. `EffectMiscValueB` is not read at all (`tbcspells.d` has no column for it).
SummonProperties.dbc not loaded. 105 player-learned spells affected (all shaman totems, Eye of Kilrogg, Inferno,
Force of Nature, Water Elemental, Fire/Earth Elemental, companions). impact: feature broken (totems become
guardians, no totem slots, companions don't toggle). size M: read MiscValueB, load SummonProperties, dispatch by
type/group to the existing handlers. Blocks shaman play from level 4.

**New effects 130..153** (245 uses): FORCE_CAST 140 (117 spells), KILL_CREDIT_GROUP 134 (46: quests), CREATE_PET
153 (16), UNLEARN_SPECIALIZATION 133 (14), HEAL_PCT 136 (10), QUEST_FAIL 147, PULL_TOWARDS_DEST 145,
TRIGGER_SPELL_WITH_VALUE 142 (Prayer of Mending), APPLY_AREA_AURA_OWNER 143, ENERGIZE_PCT 137, LEAP_BACK 138,
REDIRECT_THREAT 130 (Misdirection), PLAY_SOUND 131, PLAY_MUSIC 132, CALL_PET 135, FORCE_CAST_WITH_VALUE 141,
KNOCKBACK_FROM_POSITION 144, CHARGE_DEST 149, TRIGGER_SPELL_2 151 (Ritual of Summoning), SUMMON_RAF_FRIEND 152.
Plus 126 Spellsteal, 127 Prospecting. impact: those spells do nothing (quest credit via 134 matters for questing).
size M (most are thin: 140/141/151 = cast spell on target; 134 = quest credit to group; 136/137 = %).

**New aura types 192..261** (in the data: 52 ids, ~400 uses; enum stops at 191). Most used: 226 PERIODIC_DUMMY
(85: Aspect of the Viper, Force of Nature), 207 MOD_FLIGHT_SPEED_MOUNTED (47: every flying mount), 193 HASTE_ALL
(46), 227 PERIODIC_TRIGGER_SPELL_WITH_VALUE (15), 234 MECHANIC_DURATION_MOD_NOT_STACK (15), 201 FLY (12: Flight
Form, Swift Flight Form), 240 MOD_EXPERTISE (12: weapon specializations, Defiance), 192 MOD_MELEE_RANGED_HASTE
(Bloodlust/Heroism), 197 attacker crit chance (Blessed Resilience, Judgement of the Crusader), 219
MOD_MANA_REGEN_FROM_STAT (Dreamstate, Unrelenting Storm), 232 MECHANIC_DURATION_MOD, 199 spell hit %, 216
HASTE_SPELLS (Curse of Tongues, Slow), 218 HASTE_RANGED, 237/238 spell damage/healing of AP, 203/204/205 crit damage
taken, 206..211 flight speeds, 212 RAP of stat, 213 rage from damage, 215 arena preparation, 221 detaunt, 223/225
raid proc from charge (Prayer of Mending), 228 detect stealth, 229 AOE avoidance, 230 max health, 231 proc trigger
with value, 235 dispel resist (Pain Suppression), 239 scale, 241 force move forward, 243 faction override, 244
comprehend language, 247 mirror image, 248 combat result chance, 250 health, 251 enemy dodge, 261 phase. 65
player-learned spells use one. impact: those auras do nothing (no flying at all; haste buffs inert). size L in
total; flight (201, 206..211) M, haste (192, 193, 216, 218) S-M, expertise (240) with ratings.

**New implicit targets 64..93** (281 uses): 72/73/74/75 random location (side/circumference), 76
LOCATION_CHANNEL_TARGET_DEST (37 spells, Blizzard all ranks), 77 UNIT_CHANNEL_TARGET (18, Arcane Missiles all ranks),
86 random side, 87 current reference (56), 88 script aoe at dynobj (11), 64..71 unit-relative locations, 90 caster
companion, 93 corpse enemy near caster. 35 player-learned spells (mage basics) affected. impact: Blizzard and Arcane
Missiles hit nothing. size M (76/77 S each).

**Spell.dbc columns not read** (`tbcspells.d:33-58` vs CMaNGOS-tbc `SpellEntry`): AttributesEx5 (col 10; e.g.
bit 3 usable while stunned 258 spells, bit 13 haste affects DoT 92, bit 15 153), AttributesEx6 (11; bit 17 239
spells), CasterAuraStateNot/TargetAuraStateNot (20, 21: 91 + 18 spells, e.g. Forbearance/Weakened Soul checks),
EquippedItemInventoryTypeMask (64), EffectMiscValueB (113..115: summons + 32 others), Rank (144), TotemCategory
(212..213: 952 spells, every shaman totem and profession tool now needs a TotemCategory item, Totem[] is used by 292
only), AreaId (214: 182 spells, area-restricted casts), MinFactionId/MinReputation (209/210, unused by cores). Our
1.12 attribute-bit meanings for Attributes..Ex4: same as CMaNGOS-tbc. impact: tool/totem requirements not
enforced (permissive), aura-state exclusions ignored, Ex5/Ex6 behaviours missing. size M.

**School mask.** `tbcspells.d` takes the lowest bit; 2.4.3 has 3 multi-school masks (40, 20, 127), no player
spell. harmless. size S.

**Family flags and spell ids (class scripts).** 1.12 Spell.dbc vs 2.4.3 Spell.dbc, same ids: of 3,616 spells
with family data 3,264 keep their flags, 342 changed (mage 163, warrior 58, paladin 31, priest 16...), 10 changed
family; 227 lost a 1.12 bit (Frostbolt 0x40180020 -> 0x180020, Polymorph 0xc1040000 -> 0x1000000, Swipe 0x800 ->
bit 52, Travel Form, Dispel Magic, Curse of Doom, Mind Soothe, Sleep...). Ids: 7,515 of 22,357 1.12 spell ids are not
in 2.4.3; some ids are other spells (12292 Sweeping Strikes -> Death Wish, 12472 Cold Snap -> Icy Veins, 13043/11094
Improved Fire Ward -> Molten Shields, 18371 Soul Siphon -> Drain Soul). Hard-coded ids in
`spells/classspells.d`: 278 1.12 spell ids, 33 absent in 2.4.3, 8 renamed; `spellhandlers.d` 12 absent of 55;
`diminishing.d` family flags still match (Frost Nova 0x40 kept, Roots 0x200, Frost Shock 0x80000000). impact:
wrong class rules (scripted effects fire on the wrong spells or never). size M-L (a version table of ids/flags for
every scripted rule).

**Spell power coefficients.** ours: `data/coefficients.csv` (1.12/Classic Era, `clientdata.d:753`) else the 1.12
formula (`casting.d:bonusCoefficient`). 2.4.3: no CSV in `data-2.4.3`; TBC-DB has no `spell_bonus_data`;
CMaNGOS-tbc computes `CalculateDefaultCoefficient` (SpellMgr.cpp:248, DoT/HoT split with 15 s / 3.5 s) and the
2.0.1 downranking penalty (`(spellLevel+11)/playerLevel`, the 20-level rule). A Classic-BCC/Anniversary export
(wago.tools, as `fetch-coefficients.py` does for Classic Era) would be the primary-source route. size M.

**Proc data.** `procs.csv` absent for 2.4.3, so `spell_proc_event` (TBC-DB has it) is used: OK. Proc flag bits
identical. 2.1.0 "kill-triggered effects also when the pet kills": rule change, S.

**Diminishing returns.** ours `spells/diminishing.d`: 1.12's six categories, 15 s window, mechanic/family based.
2.4.3 (SharedDefines.h `DiminishingGroup`, SpellMgr.cpp `GetDiminishingReturnsGroupForSpell`): 17 groups (control
stun, trigger stun, sleep, control root, trigger root, fear, charm, Dragon's Breath, Kidney Shot, Death Coil, UA
silence, knockout/polymorph/sap, blind/cyclone, disarm, freeze, banish) + `LIMITONLY`; every DR'd aura capped at
10 s in PvP (2.0.1; docs say 12 s: VERSIONS.md "crowd control lasts at most 12 s" - CMaNGOS-tbc uses 10 s,
`GetDiminishingReturnsLimitDuration`; worth a source check). size M.

**Aura slots.** ours `spells/auras.d:26` `maxAuras = 48, maxPositiveAuras = 32`. 2.4.3 (SpellAuraDefines.h,
UpdateFields `UNIT_FIELD_AURA` size 56): 56 and 40. Our debuffs go to slots 32..47, which the 2.4.3 client reads
as buffs 32..39 and debuffs 40..47. impact: wrong display (debuffs shown as buffs, 8 buff slots lost). size S
(two constants; the AURAFLAGS/LEVELS/APPLICATIONS byte arrays follow 56/4 = 14).

**Other spell rules (patch notes, VERSIONS.md):** spell haste reduces GCD to >= 1 s (2.4.0), HoTs of different
casters stack, battle/guardian elixirs (TBC-DB `spell_elixir` exists, not loaded), downranking (above). Listed in
VERSIONS.md; nothing done. size S-M each.

## 7. Items

**Inventory slots.** ours `core/defines.d:112-116`: bank items 39..62 (24), bank bags 63..68 (6), buyback 69..80,
keyring 81..96. 2.4.3 (CMaNGOS-tbc Player.h:569-593): bank items 39..66 (28), bank bags 67..73 (7), buyback 74..85,
keyring 86..117 (32). The update fields (`PLAYER_FIELD_BANK_SLOT_1` size 56, `BANKBAG` 14, `BUYBACK` 24, `KEYRING`
64) are already 2.4.3's, but our slot numbers index them 1.12-wise, and the client's CMSG_SWAP_ITEM/autostore use
2.4.3 numbers. `BankBagSlotPrices.dbc` has 12 rows. impact: bank, bank bags, vendor buyback, keyring broken
(items land in the wrong slots). size M (constants + character DB migration of `character_inventory.slot`). Blocks.

**Enchantment slots.** ours `character/enchantments.d:21-29`: 7 slots, properties at 3..5; `playercreate.d:68`
`maxEnchantmentSlot = 7`, `store.d:3101` saves 21 numbers. 2.4.3 (Item.h:153-168): 11 slots: perm 0, temp 1,
sockets 2..4, socket bonus 5, properties 6..10 (random suffix uses 6..8, random property 8..10);
`ITEM_FIELD_ENCHANTMENT` is 33 fields. impact: random-property items show/apply the wrong enchant; gems
impossible. size M. Blocks gear.

**Combat-rating stat types** 12..37: section 3.

**Sockets, gems, meta gems.** ours: nothing (`item_template` socketColor_1..3, socketContent, socketBonus,
GemProperties not read, `worlddata.d:148`). 2.4.3: GemProperties.dbc (263; enchant id, color), sockets in enchant
slots 2..4, bonus 5 when colors match, meta gem conditions SpellItemEnchantmentCondition.dbc (20 rows),
`SpellItemEnchantment` `GemID`/`EnchantmentCondition` (fields 32/33), CMSG_SOCKET_GEMS. size L.

**Random suffix.** ours: none (`RandomSuffix` column not read, ItemRandomSuffix.dbc and RandPropPoints.dbc not
loaded). 2.4.3: negative `randomPropertyId`, suffix factor from RandPropPoints by item level/quality/slot,
enchants in slots 6..8 with `amount * factor / 10000`. size M.

**ItemExtendedCost.** ours: `npc_vendor.ExtendedCost` not read; ItemExtendedCost.dbc (387 rows: honor, arena,
items, personal rating) not loaded. Badge/honor/arena vendors sell for gold or nothing. size M (with honor/arena
currencies).

**Other item_template columns ignored**: `TotemCategory` (item side of section 6), `RequiredDisenchantSkill`
(2.0.1 disenchant by skill), `ArmorDamageModifier`, `GemProperties`. Item proto counts (10 stats, 5 damages,
5 spells): identical.

**Keyring**: 32 slots (section above). **Bag families**: ItemBagFamily.dbc (gem bags, mining bags, keyring family
256) not loaded; `BagFamily` column read. size S.

## 8. Professions

- Jewelcrafting (SkillLine 755) and Prospecting (effect 127, `prospecting_loot_template` in TBC-DB, not loaded):
  nothing. size M (with gems).
- Skill maximum 375: our skill steps come from SkillTiers/SkillLineAbility generically (`playercreate.d:1059`),
  `max_primary_trade_skill` config; no hard 300 cap found except languages (300 is still right in 2.4.3).
  Identical. Riding is skill 762 in 2.4.3 with steps 75/150/225/300 (spells 33388/33391/34090/34091, effect 118):
  generic skill handling should do it.
- `skill_discovery_template`, `skill_extra_item_template` (TBC-DB) not loaded: alchemy discoveries/specialization
  procs missing. S each.
- 2.0.1 disenchant needs skill by item level (`RequiredDisenchantSkill`); 2.1.2 skinning never fails at full
  skill; 2.4.2 cooldowns 20 h / 3d20h: VERSIONS.md lists them. S each.
- Spell tool requirements via TotemCategory (section 6): permissive today.

## 9. Flying, Outland, maps

- **Flying.** Mount spells: aura 78 + 207 (`MOD_FLIGHT_SPEED_MOUNTED`, 47 spells; e.g. Golden Gryphon 32235
  bp 60) + 32; Flight Form 33943/40120: aura 36 form 29/27 + 201 FLY. Neither aura exists for us, so no
  `SMSG_MOVE_SET_CAN_FLY`, no flight speed (movement.d already has the flags and speed slots). Where flying is
  allowed: CMaNGOS-tbc checks the area (AreaTable flags, Outland only) at cast; spells' AreaId (214) not read.
  Druid flight form models: our forms set no display id (`aurahandlers.d:584 takeForm`), the 2.4.3 client needs the
  race's flight-form model from the server (CMaNGOS-tbc `GetModelForForm`). size M. Blocks flying (a 2.x core
  feature, not level 1 play).
- **Map 530 and terrain.** `~/dmangos-server/data-2.4.3` has only `dbc/`: no `maps/`, `vmaps/`, `mmaps/` for any
  map (the extractor reads 2.4.3 DBCs but not its terrain: VERSIONS.md). So on a 2.4.3 server `terrain.d` finds no
  tile anywhere: no heights (`invalidHeightValue`), area = the map's own, no LOS, no paths. Exploration, rest
  areas, zone-dependent rules, creature ground placement, fall checks degrade on every map, not just 530.
  size M (extractor: 2.4.3 ADT/WMO are the 1.12 formats plus new map ids; vmaps/mmaps generators then run).
- **Map.dbc 2.4.3 columns unused**: `ghost_entrance_map/x/y` (117..119) - our ghost entrance comes from
  `instance_template` and is `-1` on 2.4.3 (`worlddata.d:970`), but 2.4.3's own Map.dbc has it; `resetTimeRaid` /
  `resetTimeHeroic` (120/121) for instance resets (no `instance-resets.csv` for 2.4.3); `addon` (124) for the XP
  content level. size S each.

## 10. Honor, arenas, battlegrounds

- Honor: ours `combat/honor.d`, `honorweek.d` (1.12 ranks); `honor.d:595` shows today/yesterday kills only.
  2.4.3: honor currency (`PLAYER_FIELD_HONOR_CURRENCY`, cap 75,000), per kill `hk_honor_at_level` (Formulas.h:
  `ceil(-0.53177 + 0.59357*exp((L+23.54042)/26.07859))`), shared in group, instant since 2.4.0, no diminishing
  (2.4.0), lifetime kills field; character columns `totalHonorPoints, todayHonorPoints, yesterdayHonorPoints,
  totalKills, todayKills, yesterdayKills, arenaPoints` (VERSIONS.md). Grey level for honor changes too (section 1).
  size M-L.
- Arenas (teams, petitions with type, rating, points weekly distribution, `PLAYER_FIELD_ARENA_TEAM_INFO_1_1`,
  `PLAYER_FIELD_ARENA_CURRENCY`, arena maps 559/562/572, aura 215 arena preparation): nothing. size L.
- Battlegrounds: BattlemasterList.dbc (2.4.3) not loaded; Eye of the Storm (566) none; invitation 80 s (2.4.3)
  vs ours 120. size S (timer) / L (EotS).

## 11. Other 2.x features we have nothing for

| feature | data | size |
|---|---|---|
| heroic dungeons | `creature_template.HeroicEntry`, `areatrigger_teleport.heroic_key*`, Map.dbc resetTimeHeroic, `instance.difficulty`, `groups.difficulty` | L |
| daily quests | `QuestFlags` 0x1000 (ours knows 0x01..0x400, `quests.d:76`), 25 a day, `character_queststatus_daily`, `saved_variables.NextDailyQuestResetTime` | M |
| titles | CharTitles.dbc (40), `PLAYER_CHOSEN_TITLE`, `PLAYER__FIELD_KNOWN_TITLES`, `quest_template.CharTitleId`, CMSG_SET_TITLE, old PvP rank titles | M |
| guild bank | `guild_bank_*`, `guild.BankMoney`, rank rights | L |
| creature expansion stats | `creature_template.Expansion` + classlevelstats `*Exp1` (section 0 #8; `worlddata.d:991`) | S |
| mail level rewards | `mail_level_reward` (TBC-DB) | S |
| creature equipment raw / model race | `creature_equip_template_raw`, `creature_model_race` | S each |
| LFG | LFGDungeons.dbc | M |

## 12. Mail, auction, death

- **Auction durations.** ours `social/auctionhouse.d:15` `minAuctionTime = 2 h`, `auctionhandlers.d:111` accepts
  1x, 4x, 12x of it. 2.4.3 (AuctionHouseHandler.cpp:251-258, AuctionHouseMgr.h `MIN_AUCTION_TIME 12*HOUR`): the
  client sends 720/1440/2880 minutes; 1x, 2x, 4x of 12 h. Our check passes only 1440 (as 12x2 h) and drops the
  other two silently. **Deposit**: 2.4.3 `SellPrice * count * (time/12h) * depositPercent * 3 / 100`; ours
  `auctionhouse.d:115` `... * depositPercent/100 * (time/2h)` (same money for 24 h: 12 vs 4*3; but 12 h and 48 h
  differ). impact: auctions of 12 h / 48 h refused. size S. Blocks.
- **Read mail kept 30 days** (2.1.3): ours `mailhandlers.d:297` 3 days. size S.
- Auction cut, repair costs (DurabilityCosts 300 rows, 2.4.3 format), mail COD 3 days: identical.
- **Death.** Ghost entrance from Map.dbc (section 9); resurrection sickness, durability loss, spirit healer,
  corpse rules: no 2.x change found; identical.

## 13. World / character database (beyond docs/VERSIONS.md)

VERSIONS.md's tables are right; additions found:
- TBC-DB **does** have `spell_facing` (VERSIONS.md says the table is classic-only; the 2.4.3 build reads
  Spell.dbc `FacingCasterFlags` instead, `worlddata.d:1367`, which is fine).
- `creature_template_classlevelstats` has `BaseHealthExp1`, `BaseDamageExp1` (and `*OLD`): our loader reads Exp0
  (`worlddata.d:991`). Not in VERSIONS.md.
- TBC-DB tables not loaded beyond VERSIONS.md's list: `spell_elixir`, `prospecting_loot_template`,
  `skill_discovery_template`, `skill_extra_item_template`, `mail_level_reward`.
- Character DB: `character_inventory.slot` numbering and `item_instance` enchantments (33 numbers) change with
  sections 7; `character_pet` keeps loyalty/training (identical).

## 14. Shaman totems, druid forms (asked explicitly)

- Totems: section 6 (effect 28 + SummonProperties type 4, slot 1..4; TotemCategory items "Earth/Fire/Water/Air
  Totem" categories 2..5 instead of item ids). size M. Blocks shaman.
- Druid forms: SpellShapeshiftForm.dbc (2.4.3 format read) gives creature type; new forms 27 (Swift Flight), 29
  (Flight), 31 (Moonkin 2.x behaviour) need models and aura 201. Tree of Life (form 2, 2.0) works as a form; its
  healing aura uses 1.12 aura types. size S-M.

## 15. DBC files CMaNGOS-tbc loads that we don't

BattlemasterList, CharTitles, CreatureSpellData, GemProperties, all 10 gt tables, ItemBagFamily, ItemCondExtCosts,
ItemExtendedCost, ItemRandomSuffix, LFGDungeons, RandPropPoints, SpellFocusObject, SpellItemEnchantmentCondition,
SummonProperties, TotemCategory (plus display-only ones: CinematicCamera/Sequences, CreatureDisplayInfoExtra,
CreatureType, EmotesTextSound, GameObjectArtKit/DisplayInfo, GMSurvey*, GMTicketCategory, Item, ItemClass,
ItemDisplayInfo, Light, QuestSort, SoundEntries, SpellCategory, SpellVisual, WorldMapArea/Overlay). Every table
we do load has its 2.4.3 format (Talent and TalentTab checked again: match CMaNGOS-tbc DBCfmt.h).

## Checked and found identical

Aura type numbers 0..191; implicit targets 0..63; effects 0..129 except 126/127 and the summon split; proc flag
bits; talent points per level and talent DBC layout (5 ranks); talent reset cost; rested XP accrual and cap; XP zero
difference, elite and group factors; grey level below 60; quest XP decay steps; quest level -1; five-second rule
mechanics; shield block value; crit suppression vs +3; miss/dodge/parry/block skill-gap shapes; weapon skill
max 5 a level; language skills at 300; pet loyalty/training/happiness (kept in 2.4.3; pet talents are 3.0); item
proto counts (10 stats, 5 damages, 5 spells); race/team from ChrRaces; playercreateinfo for races 10/11;
auction cut; mail COD expiry; resurrection sickness and corpse rules; family flags of the diminishing-returns spells.

## Summary

1. Blocking for basic 2.4.3 play: level cap 60 (S), the summon rewrite to effect 28 + SummonProperties (M: all totems, companions, demon/elemental summons), targets 76/77 (Blizzard, Arcane Missiles) and 64..93 (M), inventory slot layout for bank/buyback/keyring (M), 11 enchantment slots (M), 56/40 aura slots (S), 12 h/48 h auctions refused (S), creature Exp1 stats ignored (S), no 2.4.3 terrain on any map incl. the BE/Draenei start on 530 (M, extractor).
2. Stats are 1.12 fits: none of the 10 gt tables is loaded; crit, dodge, spell crit, health and mana regen (2.4's sqrt(int)*spirit), armor above 59, glance, rage need the 2.4.3 tables/formulas (S each, M total). Combat ratings, expertise, resilience and haste ratings (item stat types 12..37, aura 189/240, 24 rating fields) are absent (L) and most Outland gear is ratings.
3. Spell data: 20 new effects (245 uses), 52 new aura types (~400 uses, incl. flying 201/206..211, haste 192/193/216/218, periodic dummy 226, expertise 240), 18 new targets (281 uses); Spell.dbc columns AttributesEx5/6, aura-state-not, EffectMiscValueB, TotemCategory (952 spells), AreaId unread; 342 classed spells changed family flags and some hard-coded ids are other spells in 2.4.3 (Sweeping Strikes id is Death Wish): class scripts need a version table (M-L).
4. Rules to switch per version (S each): grey level 60+ = level-9, kill XP +235 in Outland content, quest XP divisors for 61..65+, DR groups and the 10 s PvP cap, read mail 30 days, auction deposit by 12 h units, Draenei language 35, ghost entrance and reset times from Map.dbc, PLAYER_FIELD_MAX_LEVEL; pet scaling auras (M).
5. Features with nothing yet: honor currency and per-kill formula (M-L), arenas (L), heroic dungeons (L), daily quests (M), titles (M), guild bank (L), sockets/gems/meta gems and Jewelcrafting/Prospecting (L), random suffix (M), ItemExtendedCost vendors (M), flying mounts and flight form (M), spell coefficients without a 2.4.3 source (M).
