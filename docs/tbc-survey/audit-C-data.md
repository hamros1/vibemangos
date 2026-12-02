# C. Data assumptions in production code (2.4.3 build)

Slice: hard-coded spell ids, family-flag tests, world ids, world-DB loaders, DBC formats.
Method: every 3-6 digit literal in `source/dmangos/world/**` (no tests, no unittest blocks) was looked up in
classic-DB `spell_template` and in 2.4.3 `Spell.dbc` (dumped by column map of `tbcspells.d`: Id 0, Effect 65..67,
EffectApplyAuraName 95..97, EffectTriggerSpell 116..118, EffectBasePoints 80..82, EffectMiscValue 110..112,
SpellIconID 124, SpellVisual 122, SpellName 127, Rank 144, SpellFamilyName 199, SpellFamilyFlags 200..201).
Ids were diffed by name, effects, aura types, family and flags. Every `ofFamily(..., mask)` /
`spellFamilyFlags & mask` test was checked by listing the spells of that family+mask in both files.
Scripts and dumps: `scratchpad/tbc-audit/{q,q.py,fam.py,diffids2.py,classic_full.tsv,tbc_full.tsv}`.

`docs/tbc-survey/6-rules-data.md` section 6 already says, in general, "342 class spells changed family flags, some
ids are other spells (12292, 12472, 11094/13043, 18371): class scripts need a version table". `classspells.d` and
`physicalclasses.d` have no `isTbc` at all. The findings below are the concrete rules that break, so each can be fixed
and tested; none of them is in the survey individually.

Severity: HIGH = a core class ability/talent does nothing or the wrong thing for every 2.4.3 player of that class;
MEDIUM = a talent/rank/aura rule is wrong; LOW = small, rare, or cosmetic.

---------------------------------------------------------------------------------------------------------------------

## HIGH

### H1. Sweeping Strikes is keyed on Death Wish's id in 2.4.3
`world/spells/classspells.d:1681-1682`
```d
enum uint sweepingStrikes = 12292, sweepingStrikesCreature = 18765, sweepingDamage = 12723, sweepingWeapon = 26654;
if (spell.id == sweepingStrikes || spell.id == sweepingStrikesCreature)
```
2.4.3 Spell.dbc: 12292 is **Death Wish** (auras 79/77/87, no dummy); the player's Sweeping Strikes is **12328**
(aura 4 dummy, icon 515), which in 1.12 was Death Wish. So in 2.4.3 `dummyProc` never matches the warrior's Sweeping
Strikes aura: no second blow, ever. (Death Wish's auras are not dummies, so nothing fires on it.)
Fix: `isTbc ? 12328 : 12292` (18765, 12723, 26654 are the same in both). Sure: high.

### H2. Cold Snap is keyed on Icy Veins' id in 2.4.3
`world/spells/classspells.d:663-667`
```d
enum uint coldSnap = 12472;
if (spell.id == coldSnap) { resetCooldowns(SpellFamily.mage, 1 << 4, 0); ...
```
2.4.3: 12472 is **Icy Veins** (auras 65/108, no dummy effect); Cold Snap is **11958** (effect 3 dummy; 11958 was
Ice Block in 1.12; 2.4.3's Ice Block is 45438). Cold Snap's dummy reaches `dummyEffect`, no case matches, the mage's
frost cooldowns are never reset. Fix: `isTbc ? 11958 : 12472`. Sure: high.

### H3. Bloodthirst and Shield Slam damage rules test 1.12's family flag
`world/spells/classspells.d:558-562`
```d
if (ofFamily(spell, SpellFamily.warrior, 0x2000000) && spell.casting.spellIconId == 38)   // Bloodthirst
    return damage * me.player.stats.attackPower / 100;
if (ofFamily(spell, SpellFamily.warrior, 0x2000000) && spell.casting.spellIconId == 413)  // Shield Slam
    return damage + cast(int) me.player.fighter.shieldBlock;
```
2.4.3 flags: Bloodthirst 23881..23894, 25251, 30335 = `0x40000000000`; Shield Slam 23922..25 = `0x20100000000`
(1.12: both had `0x2000000`; in 2.4.3 `0x2000000` is Mortal Strike only). Impact: Bloodthirst deals its base points
(45, a flat 45 damage) instead of 45% of attack power; Shield Slam loses the block value. Fix: test by the icon alone,
or `isTbc ? 0x40000000000 : 0x2000000` and `isTbc ? 0x20000000000 : 0x2000000` (CMaNGOS-tbc's `EffectSchoolDMG` uses
those). Sure: high (both checked in the DBC).

### H4. Seal of Blood is not a seal
`world/spells/classspells.d:90-93` (`isSeal`), used by `exclusiveKind` (122), Judgement (`paladinDummy` 715-735),
`auraChanged` (1084-1089: `AURA_STATE_JUDGEMENT`)
```d
return ofFamily(spell, SpellFamily.paladin, 0x000000000A000200);
```
2.4.3: Seal of Blood 31892 (and 38008) has flags `0x40000000000`, none of `0x0A000200`. (Seal of Vengeance 31801 has
`0x2000000`, so it passes.) Impact for every Horde (blood elf) paladin: Seal of Blood gives no Judgement aura state,
Judgement does nothing with it (the loop skips non-seals and returns), and it does not replace another seal, so it
stacks with Seal of Command/Righteousness. Fix: add `0x40000000000` to the mask under `isTbc` (TBC-DB's
`spell_group` 5 "Seal" lists 31892, 31895, 27155..27170, 31892: see M7). Sure: high.

### H5. Aspect of the Viper is not an aspect
`world/spells/classspells.d:130-132`
```d
if ((spell.casting.spellFamilyFlags & 0x380000) || spell.casting.spellIconId == aspectOfTheWildIcon)
    return ExclusiveKind.aspect;
```
2.4.3: Aspect of the Viper 34074 is hunter family, flags `0x4000000000000`, icon 2227. The others still match
(Hawk/Monkey/Cheetah/Pack by mask, Wild by icon 266, Beast by icon 1510). Impact: a hunter can hold Viper together
with Hawk (or any other aspect); in 2.4.3 one aspect at a time. Fix: add the Viper bit under `isTbc` (TBC-DB
`spell_group` 10 "Aspect" has 34074). Sure: high on the data, medium on how much players notice (it is a big DPS/mana
exploit in practice).

---------------------------------------------------------------------------------------------------------------------

## MEDIUM

### M1. Blessing of Light adds nothing to Holy Light or Flash of Light
`world/spells/classspells.d:1213-1217`
```d
enum ulong holyLightHeal = 0x4000, flashOfLightHeal = 0x2000; // 19968 (19980..19982), 19993
const which = ofFamily(spell, SpellFamily.paladin, holyLightHeal) ? 0 : ofFamily(spell, SpellFamily.paladin, flashOfLightHeal) ? 1 : 3;
```
In 1.12 the heal is a separate spell (19968, 19980..19982, 19993) with those flags. In 2.4.3 those spells do not exist
(Holy Light and Flash of Light heal directly, effect 10) and the casts carry `0x80000000` / `0x40000000`; nothing in
family 10 has `0x4000` or `0x2000`. So Blessing of Light (19977.., 27144, Greater 25890, 27145; still two dummy
auras 210/60 etc.) never adds. Fix: `isTbc ? 0x80000000 : 0x4000`, `isTbc ? 0x40000000 : 0x2000`. Sure: high.
(The `holyLightIcon`/`flashOfLightIcon` branch of `paladinDummy` 749-760 is harmless in 2.4.3: it only runs on a
script effect, which 2.4.3's heals have not.)

### M2. Wyvern Sting's poison never follows the sleep
`world/spells/classspells.d:1166`
```d
if (!target || !target.alive || !ofFamily(aura.spell, SpellFamily.hunter, 0x10000) || !aura.has(AuraType.modStun))
```
2.4.3: the sleeps 19386/24132/24133/27068 have `0x100000000000`; the poisons `0x10000000000`. No Wyvern Sting has
`0x10000` (left to Distracting/Tranquilizing Shot and Viper Sting). Impact: no Nature damage on waking. Also rank 4
(27068 -> 27069) is missing from `wyvernStingPoison` (183). Fix: `isTbc ? 0x100000000000 : 0x10000`, add rank 4. Sure:
high.

### M3. Nightfall never procs
`world/spells/classspells.d:1868-1880`
```d
enum int nightfall = 4309;
if (aura.misc(i) == nightfall) casts ~= Procs.ProcCast(shadowTrance, me.player.guid);
```
1.12's Nightfall 18094/18095 is an override-class-script aura (112) with misc 4309. In 2.4.3 both are a plain dummy
aura (4), misc 0, so `scriptProc` never sees it and `dummyProc` has no case for it. Impact: no Shadow Trance (instant
Shadow Bolt) for affliction warlocks. Fix: in 2.4.3, a `dummyProc` case for 18094/18095 casting 17941 (CMaNGOS-tbc
`HandleDummyAuraProc` does that). Sure: high on the data; the proc gating (procFlags of 18094 in 2.4.3) was not run.

### M4. Tactical Mastery keeps no rage on a stance change
`world/spells/physicalclasses.d:193-205`
```d
&& aura.misc(k) >= 831 && aura.misc(k) <= 835)
    kept = (aura.misc(k) - 830) * 50;
```
1.12: Tactical Mastery 12295/12676..12679 are override scripts 831..835. 2.4.3: 12295/12676/12677 are three ranks of a
dummy (effect 0 bp 5/10/15, plus two 108 modifiers), 12678 is "Stance Mastery" (dummy, bp 10), 12679 is gone. So in
2.4.3 `warriorStanceTaken` finds nothing and every stance change empties the rage bar. Fix: in 2.4.3 sum effect 0 of
the warrior's icon-139 spells (CMaNGOS-tbc's shapeshift handling does it that way, if memory serves; check before
copying). Sure: high that 2.4.3 keeps 0; medium on the exact 2.4.3 rule.

### M5. Shadowguard does nothing
`world/spells/classspells.d:643-653`
Shadowguard 18137..19312, 25477 trigger 28376 on a hit, as in 1.12; 28376 (the dummy whose effect `dummyEffect` turns
into the rank's damage spell) is **not in 2.4.3's Spell.dbc** and TBC-DB's `spell_template` is empty. `castCustom`
returns unknown, no damage. Rank 7 (25477 -> 28385) is also missing from `shadowguardDamage`. Fix: in 2.4.3 handle it
in `procTrigger` by the aura's own id (`rankSpell(shadowguardDamage, aura.spell.id)`), with rank 7. Sure: high.

### M6. Heart of the Wild doubles the form bonuses
`world/spells/classspells.d:831-839`
```d
heart = talent.simpleValue(0);
passives ~= FormPassive(heartBear, heart != 0, [heart, 0, 0]);
passives ~= FormPassive(heartCat, heart != 0, [heart, 0, 0]);
```
1.12: effect 0 (4..20%) is the form bonus. 2.4.3: effect 0 is the Intellect (4..20%, aura 137) and effect 1, a dummy
(bp 2..10%), is the form bonus ("Stamina increased by 10% in Bear; attack power by 10% in Cat"); the cat effect 24900
is aura 166 (attack power %) in 2.4.3. So a 5/5 druid gets 20% Stamina / 20% attack power instead of 10%. Fix:
`simpleValue(isTbc ? 1 : 0)`. Sure: high on the data.

### M7. 2.4.3 exclusivity groups have no handling (Molten Armor, Salvation, elemental shields, warlock armors, shouts)
`world/spells/classspells.d:112-146` (`exclusiveKind`)
- Mage armor mask `0x12000000`: 2.4.3's Molten Armor 30482/30482's ranks have `0x40000` -> Molten Armor stacks with
  Mage/Ice/Frost Armor.
- Blessing mask `0x10000000`: 2.4.3's Blessing of Salvation 1038 and Greater Blessing of Salvation 25895 have `0x100`
  (1.12: `0x10000100`) -> a paladin's Salvation and another of its blessings stand together on one target.
- No kind at all for 2.4.3's elemental shields (Lightning Shield, Water Shield 24398.., Earth Shield 974..; one at a
  time in 2.4.3), warlock armors (Fel Armor 28176/28189 beside Demon Armor), or shouts (Battle/Commanding Shout).
TBC-DB has the data: `spell_group` / `spell_group_spell` (24 groups, 616 spells: 5 Seal, 7 Blessing, 8 Aura, 9 Sting,
10 Aspect, 12 Curse, 13 Mage Armor incl. 30482, 14 Warlock Armor, 15 Elemental Shield, 17/18 Battle/Guardian Elixir,
19 Shout, 24 Mangle). It is not loaded (no reference in `source/`). Fix: in 2.4.3 load `spell_group(_spell)` and let
`exclusiveKind` read it (fixes H4, H5 too), or extend the masks under `isTbc`. Sure: high.

### M8. Rank tables stop at 1.12's ranks (ranks of levels 61-70 get no rule)
`world/spells/classspells.d:158-187, 644, 1446`; `rankSpell` returns 0 for an unknown rank, so the rule silently does
nothing. 2.4.3 ranks missing (talent/spell id -> its effect spell, all from Spell.dbc):
- Seal of Righteousness r9 27155 -> 27156 (no holy damage on swings at 70)
- Judgement of Light r5 27162 -> 27163; Judgement of Wisdom r4 27164 -> 27165 (no heal / mana for strikers)
- Holy Shock r4 27174 -> 27176/27175, r5 33072 -> 33073/33074 (the cast does nothing: neither blast nor heal)
- Bloodthirst r5 25251 -> 25252, r6 30335 -> 30339 (no healing aura)
- Lightning Shield r8 25469 -> 26371, r9 25472 -> 26372 (the charges deal no damage)
- Holy Nova r7 25331 -> 25329 (no party heal)
- Touch of Weakness r7 25461 -> 25460; Shadowguard r7 (M5); Wyvern Sting r4 (M2)
- Judgement of Command r6 27171 (`judgementOfCommandDamage`: full damage against unstunned targets)
- Create Healthstone r6 27230 (Master Healthstone 22103/22104/22105): `createHealthstone` returns false, no stone
Fix: add the rows under `isTbc` (or derive them from `spell_chain` + the trigger columns). Sure: high on the ids.

### M9. Predatory Strikes gives no attack power
`world/spells/classspells.d:816-828`: the passive cast is 24868, which is **not in 2.4.3's Spell.dbc** (2.4.3's
Predatory Strikes 16972/16974/16975 are still dummy auras "50/100/150% of your level"). Impact: feral druids lose
that attack power in 2.4.3. Fix: in 2.4.3 add the attack power in the stat computation from the talent's value
(CMaNGOS-tbc does it in `UpdateAttackPowerAndDamage`), since there is no spell to cast. Sure: high on the data.

---------------------------------------------------------------------------------------------------------------------

## LOW

- L1. `classspells.d:682-688` Enrage's armor reduction casts 25503, absent from 2.4.3's Spell.dbc: druids lose no
  armor while enraged (in the player's favour). Sure: high.
- L2. `classspells.d:1472, 1476` Pyroclasm tests warlock `0x20 | 0x40`; 2.4.3's Soul Fire is `0x8000000000` (1.12
  `0x40`), so Pyroclasm never stuns from Soul Fire. Fix: add the bit under `isTbc`. Sure: high.
- L3. `classspells.d:1142-1146` Curse of Doom's Doomguard: `effect[0] != SpellEffect.summonDemon` is always true in
  2.4.3: 18662 is effect 28 with SummonProperties 66 (group 0, title 0), which `legacySummonEffect` turns into 41
  (wild). The 1-in-20 Doomguard never comes. Fix: accept `summonWild` too, or the misc value alone. Sure: high.
- L4. `aurahandlers.d:759-761` Improved Sprint's purge keys on 30918 as an aura; in 2.4.3 30918 is a script effect
  (77) + dummy, no aura, so the talent removes no snares (CMaNGOS-tbc handles 30918 in `EffectScriptEffect`). Sure:
  high on the data; the script effect path for 30918 was not traced.
- L5. `classspells.d:1519-1536` Arcane Concentration's Blizzard-tick roll reads override scripts 1388..1392, which
  2.4.3's 11213/12574.. no longer have: no Clearcasting from Blizzard ticks (2.4.3 data procs it normally, if the
  proc system sees area ticks). Sure: medium.
- L6. `classspells.d:1013` slowTalents' 18310 (Improved Curse of Exhaustion) is gone in 2.4.3 and Permafrost's
  modifier moved from effect 2 (12) to effect 1 (3): the special case is simply inert; the generic modifier then lands
  on 2.4.3's slow (effect 0 of Frostbolt). Looks right by accident; noted so nobody "fixes" it the 1.12 way.
- L7. `auras.d:221-231` `hiddenTargetDebuff` lists 1.12 ranks only: 2.4.3's Blizzard 27085, Arcane Missiles 27075 /
  38699 / 38704, Rain of Fire 27212, Flamestrike 27086, Volley 27022, Consecration 27173 show a target icon. Cosmetic.
- L8. `npchandlers.d:697-699` mount trainers' refusal texts are indexed by race 1..8; 2.4.3's blood elf (10) and
  draenei (11) mount trainers fall to `refusal == 0` -> `isTrainerOf` returns false (no "you need to be exalted"
  text). Cosmetic.
- L9. `classspells.d:1422`/`combat/unit.d:804` comments say 18371 is Soul Siphon; in 2.4.3 it is Improved Drain
  Soul's mana return. Code is data-driven (2.4.3's Drain Soul has no trigger in effect 3), so harmless; comment only.
- L10. `diminishing.d:71` `procStuns` has no 2.4.3 entries for the triggered roots (Frostbite 12494, Improved Hamstring
  23694): in `tbcDrCategory` they fall into `immobilize` with Frost Nova instead of `triggerRoot`. Sure: medium (on
  how CMaNGOS-tbc decides "triggered").

---------------------------------------------------------------------------------------------------------------------

## Checked and fine (coverage)

Spell ids (same spell and same effect shape in both, or handled):
- `classspells.d`: Seal of Righteousness damage ids, Judgement 20271, Holy Shock 20473..20930/259xx, Ignite, Deep
  Wounds (talent still fam 4 / no flags / icon 243), Bloodthirst auras 23885..23888, Lightning Shield 26363..26370 and
  visual 37, Holy Nova 1-6, Touch of Weakness 1-6 and 28598, Blessed Recovery, Judgement of Command 20467..20966,
  Weakened Soul/Forbearance/Recently Bandaged, Swiftmend 18562 (+ `0x50`), Curse of Doom 603, Power Infusion/Arcane
  Power, Enrage 5229, Dire Bear 9634, Flametongue (`0x200000`, `0x400000000`, 10444, 16368), Leader of the Pack
  17007/24932, Moonkin Aura 24907, Travel Form 5419, Bear threat 21178, Furor 17056..17099, Improved Healthstone,
  Pyroclasm 18096/18073 (misc 2188/2189 kept), 18093, Hellfire 1949, Shatter (misc 849..913 kept), Improved Blizzard
  (836/988/989 kept), Molten Shields 11094/13043 (renamed from Improved Fire Ward, same 10/20% dummy), Frost Warding,
  Spirit of Redemption 20711/27827/27792/27795, Combustion, Magic Absorption, Master of Elements (icon 1920),
  Illumination (icon 241, 20272), Eye for an Eye, Retaliation 20230/20240, Blade Flurry, Vampiric Embrace, Shadow
  Trance 17941, Ruthlessness/Seal Fate, Relentless Strikes 14181, Frenzied Regeneration (icon 50, 22845),
  Berserking/Blood Fury (2.4.3's Blood Fury is no dummy: data-driven)/Cannibalize, Dreamwalker 4537 (misc).
- `physicalclasses.d`: Unbridled Wrath/Mace Specialization, Entrapment 19184..19388 (19389/19390 gone, harmless),
  Last Stand, Improved Sap 14093/Stealth 1784, Improved Mend Pet (misc 4086/4087 kept), Improved Scorpid Sting
  (2388..2390 kept, Scorpid `0x8000`), Pathfinding `0x200000`, trap effects `0x14`.
- `content/spells.d` world-wide scripts: bound by `spell_scripts`, which TBC-DB fills with the 2.4.3 ranks (Life Tap
  27222, Execute 25234/25236, Vanish 26889, Curse of Agony 27218); 31818, 20647, 14185 unchanged.
- Others: Tame Beast 1515/13481 (still channelled), Reincarnation 20608/21169/16184, Marksman Hit 12198, Unholy Aura
  17466, Life Tap modifier 28830 (2.4.3: a dummy, so no cost modifier; harmless), Improved Weapon Totems fix
  (`spells/package.d:194`, 29192: dummies in 2.4.3, so the 1.12 masks it sets are inert), meeting stone 23598 (2.4.3
  meaning, used on purpose), racial passives.
Family-flag tests confirmed by spell sets in both files: Conflagrate `0x200`/Immolate `0x4`, Ferocious Bite/Rip
`0x800000` (+ visual 6587), Rupture `0x100000`, Ambush `0x200`, Fire Ward `0x8`, Frost Ward `0x100`, PW:Shield `0x1`,
Rain of Fire `0x20`, Drain Mana `0x10`, Blizzard `0x80`, Regrowth `0x40`, Healing Wave `0x40`, Judgement of
Righteousness `0x400`, Stealth `0x400000`, Vanish `0x800`, Pounce `0x20000`, Eviscerate `0x20000`, Shield Slam's
dispel `0x100000000`, Sunder `0x4000` (2.4.3 adds Devastate, which applies no aura: harmless), Reincarnation `0x200`,
Tranquility `0x80`, Hammer of Wrath visual 7250, Holy Shield icon 453; `diminishing.d`'s 2.4.3 masks (Dragon's
Breath/Blast Wave `0x800000`, Kidney `0x200000`, Blind `0x1000000`, Freezing Trap `0x8`, Seduction `0x40000000`,
Cyclone `0x2000000000`, Hamstring `0x2`) and its ids.

World ids in engine code (both DBs): items 5863 Guild Charter, 8383 Plain Letter, 6948, 17030, wrapping 5042..5048,
21830/21831, healthstones 5509..5512, 9421, 19004..19013; game objects 21680 duel flag, 35591 bobber, 36727 summoning
portal, 175329; creatures 15384 world trigger (renamed "OLDWorld Trigger (DO NOT DELETE)", still there), 11859, 12861;
factions 469/67; trainer refusal `npc_text` ids (same broadcast texts in both); quest rep gates 5283/5284/5301/5302
(only applied when the DB leaves them 0).

World DB loaders: no table we read is missing in TBC-DB (except our own `dmangos_*` and `quest_spawn_phase`).
`spell_affect` (641 rows) and `spell_proc_event` have the same schema (64-bit masks) in both; `gossip_menu_option`'s
`npc_option_npcflag` holds 2.4.3 bits in TBC-DB and is tested against `UNIT_NPC_FLAGS` directly (no local copy);
option ids 100..102 are script-only rows. `GossipOption` 0..17/99 match. `creature_template.ExtraFlags` bit use is
the same CMaNGOS meaning in both (distribution checked). Quest flags used (0x1, 0x2, 0x8, 0x200, 0x400) are the same
in 2.4.3. Not loaded and needed by 2.4.3 features: `spell_group(_spell)` (M7), `spell_elixir`, prospecting /
discovery / extra-item tables (already in the survey 6-rules-data.md:285, 327-405).

DBC formats: every `@DbcFile` format (incl. `auctionHouseFormat`) has the 2.4.3 file's column count under `isTbc`;
the eight unversioned ones (CharSections 10, CharStartOutfit 41, SkillRaceClassInfo 8, EmotesText 19,
StableSlotPrices 2, Lock 33, TaxiPath 4, TransportAnimation 7, SpellCastTimes/SpellDuration 4, SpellRadius 4) have the
same count and layout in 2.4.3; ChrRaces' 70 vs 69 is the `z` (no column). SpellItemEnchantment's 2.4.3 format was
checked column by column against CMaNGOS-tbc's entry (GemID and EnchantmentCondition not read: gems, known).

Not covered here: generic flag enums (unit/player/item flags) outside the spell and NPC data (other slices),
encounter content scripts, and rule changes that are not a data id (e.g. 2.4.3's Seal of Righteousness formula).
