# 2.4.3 survey, slice 2: spells and combat on the wire

Sources (downloaded to `scratchpad/tbc-survey/s2/{tbc,classic,oc}/`): CMaNGOS-tbc `Spells/Spell.cpp`, `SpellHandler.cpp`,
`SpellAuras.cpp`, `SpellEffects.cpp`, `Spell(Aura|Effect|Target)Defines.h`, `SpellDefines.h`, `Entities/Unit.cpp|h`,
`Player.cpp`, `Pet.cpp`, `PetHandler.cpp`, `NPCHandler.cpp`, `Loot/LootMgr.cpp|h`, `LootHandler.cpp`,
`Combat/CombatHandler.cpp`, `DuelHandler.cpp`, `Server/Opcodes.h|cpp`; the same files from CMaNGOS-classic (to see what
changed); OregonCore `Spell.cpp|h`, `SpellHandler.cpp`, `SpellAuras.cpp`, `SpellAuraDefines.h`, `Unit.cpp`,
`Player.cpp`, `Pet(Handler).cpp`, `SpellEffects.cpp`, `SharedDefines.h` as the cross-check. Where OregonCore disagrees
it is said. Nothing in our code under `source/dmangos/protocol/{spell,combat,pet,duel,experience,loot}.d` or the spell,
combat, pet and loot handlers branches on `isTbc` yet, except the combo points packet (`spellhandlers.d:4304`) and the
Spell.dbc loader (`spells/package.d:466`).

Sizes: S < 1 h, M = a few hours, L = a day or more.

## A. Cast packets (client and server)

### A1. Spell target mask is 32 bits (SpellCastTargets)
- **ours**: `world/spells/casting.d:196-258` `SpellTargets.read/write`: `ushort mask`; read: unit guid for
  `unit|unitEnemy`, GO for `gameObject|locked`, item, src, dest, string, corpse; write: guid for
  `unit|corpseEnemy|gameObject|locked|corpseAlly`.
- **2.4.3**: CMaNGOS-tbc `Spell.cpp` `SpellCastTargets::read` `data >> m_targetMask` with `uint32 m_targetMask`
  (`Spell.h:182`; classic `uint16`, `Spell.h:175`); `write` `data << uint32(m_targetMask)`. New flag
  `TARGET_FLAG_UNIT_MINIPET = 0x10000` reads/writes a unit packed guid (`SpellTargetDefines.h:141`). OregonCore agrees on
  uint32 (`Spell.h:179`) and 0x10000 (`TARGET_FLAG_UNK2`), but reads a GO guid for 0x80 where CMaNGOS reads a unit guid
  (`TARGET_FLAG_UNIT_ENEMY`): the cores disagree on 0x80; CMaNGOS's reading matches ours.
- **impact**: every packet that carries targets is misread in both directions: CMSG_CAST_SPELL, CMSG_USE_ITEM,
  CMSG_PET_CAST_SPELL (targets lost, wrong flags; a flag that reads floats/strings past the end throws
  `PacketException` = disconnect, `session/package.d:775`) and SMSG_SPELL_START/GO (the client reads 2 bytes too many:
  garbled cast bar / spell visuals, crash risk). **crash/disconnect**. **S** (`static if` on the mask type + 0x10000).
- Also (both versions, harmless): CMaNGOS (both) does not write a guid for `TARGET_FLAG_LOCKED` alone; ours writes the
  GO guid (trailing bytes, the unit test at `protocol/spell.d:203` asserts it).

### A2. CMSG_CAST_SPELL has a cast count byte
- **ours**: `protocol/spell.d:427` `ClientCastSpell { uint id; SpellTargets targets; }`, handler
  `spellhandlers.d:248`.
- **2.4.3**: `uint32 spellId, uint8 cast_count, targets` (CMaNGOS-tbc `SpellHandler.cpp:330-388`
  `HandleCastSpellOpcode`; OregonCore `SpellHandler.cpp:285` same). The count must be kept and echoed in
  SMSG_CAST_RESULT and SMSG_SPELL_START (`Spell::m_cast_count`).
- **impact**: with A1 the mask is read from the count byte: targeted spells lose their target; some masks disconnect.
  **crash/disconnect**. **S**.

### A3. CMSG_USE_ITEM has a cast count and the item guid
- **ours**: `protocol/spell.d:434` `ClientUseItem { ubyte bag, slot; ubyte spellCount; SpellTargets targets; }`,
  handler `spellhandlers.d:495`.
- **2.4.3**: `uint8 bag, uint8 slot, uint8 spell_index, uint8 cast_count, uint64 itemGuid, targets` (CMaNGOS-tbc
  `SpellHandler.cpp:40`; OregonCore `SpellHandler.cpp:48` same).
- **impact**: the targets are read from the cast count and the item guid: every item use (food, potions,
  hearthstone) is garbage, mostly a disconnect. **crash/disconnect**. **S**.

### A4. SMSG_CAST_RESULT layout (and no success packet)
- **ours**: `protocol/spell.d:18` `castResultPacket`: `uint32 spell, uint8 status (0 ok / 2 fail), [uint8 result,
  params]`; success sent with status 0 (32 call sites).
- **2.4.3**: (`SMSG_CAST_FAILED` in OregonCore, same opcode 0x130) `uint32 spell, uint8 result, uint8 cast_count,
  params`; nothing sent on success (CMaNGOS-tbc `Spell.cpp:4317` `SendCastResult`: `if (result == SPELL_CAST_OK)
  return`; OregonCore `Spell.cpp:3049`). Params by result (tbc): REQUIRES_SPELL_FOCUS u32 focus; NOT_READY u32 when
  `SPELL_ATTR_COOLDOWN_ON_EVENT`; REQUIRES_AREA u32 area (new); TOTEMS u32 each; TOTEM_CATEGORY u32 each (new);
  EQUIPPED_ITEM_CLASS / _MAINHAND / _OFFHAND u32 class, u32 subclass mask; NEED_EXOTIC_AMMO u32; NEED_MORE_ITEMS u32,
  u32; PREVENTED_BY_MECHANIC u32; REAGENTS u32 item; MIN_SKILL u32. A passive spell's failure is DONT_REPORT; spells
  with `SPELL_ATTR_EX2_DO_NOT_REPORT_SPELL_FAILURE` report DONT_REPORT.
- **impact**: a successful cast reads as result 0 = `SPELL_FAILED_AFFECTING_COMBAT` ("You are in combat") after every
  cast; failures show the wrong text (status byte read as result: 2 = ALREADY_AT_FULL_MANA). **wrong display**.
  Also (both versions): `_MAINHAND` sends no params where CMaNGOS sends class and mask. **S**.

### A5. SpellCastResult renumbered
- **ours**: `casting.d:19` `enum SpellCastResult : ubyte` with 1.12 values.
- **2.4.3**: CMaNGOS-tbc `SpellDefines.h:289-457` (OregonCore `SharedDefines.h:1227-1358` agrees on the samples
  checked). 24 codes inserted, so almost every value moves. Our members, 1.12 -> 2.4.3:

| ours | 1.12 | 2.4.3 | | ours | 1.12 | 2.4.3 |
|---|---|---|---|---|---|---|
| affectingCombat | 00 | 00 | | notStanding | 3E | 41 |
| alreadyAtFullHealth | 01 | 01 | | notTrading | 40 | 43 |
| alreadyAtFullPower | 02 | 03 | | notWhileGhost | 42 | 45 |
| alreadyHaveCharm | 04 | 05 | | noAmmo | 43 | 46 |
| alreadyHaveSummon | 05 | 06 | | noChargesRemain | 44 | 47 |
| alreadyOpen | 06 | 07 | | noComboPoints | 46 | 49 |
| auraBounced | 07 | 08 | | noPet | 4C | 4F |
| badImplicitTargets | 09 | 0A | | noPower | 4D | 50 |
| badTargets | 0A | 0B | | nothingToDispel | 4E | 51 |
| cantBeDisenchanted | 0C | 0D | | onlyOutdoors | 55 | 58 |
| cantCastOnTapped | 0E | 10 | | onlyShapeshift | 56 | 59 |
| casterAuraState | 12 | 14 | | onlyStealthed | 57 | 5A |
| casterDead | 13 | 15 | | outOfRange | 59 | 5C |
| chestInUse | 15 | 17 | | pacified | 5A | 5D |
| confused | 16 | 18 | | reagents | 5C | 5F |
| dontReport | 17 | 19 | | requiresSpellFocus | 5E | 61 |
| equippedItemClass | 19 | 1B | | silenced | 60 | 63 |
| equippedItemClassMainhand | 1A | 1C | | spellInProgress | 61 | 64 |
| error | 1C | 1E | | stunned | 64 | 67 |
| fizzle | 1D | 1F | | targetsDead | 65 | 68 |
| fleeing | 1E | 20 | | targetAffectingCombat | 66 | 69 |
| highLevel | 20 | 22 | | targetAuraState | 67 | 6A |
| interrupted | 23 | 25 | | targetEnemy | 69 | 6C |
| itemGone | 26 | 28 | | targetFriendly | 6B | 6E |
| itemNotFound | 27 | 29 | | targetNotDead | 6E | 72 |
| itemNotReady | 28 | 2A | | targetNotLooted | 70 | 74 |
| lineOfSight | 2A | 2C | | targetNoPockets | 72 | 76 |
| lowLevel (LOWLEVEL) | 2B | 2D | | targetUnskinnable | 74 | 78 |
| lowCastLevel (LOW_CASTLEVEL) | 2C | 2E | | tooClose | 76 | 7A |
| moving | 2E | 30 | | tooManyOfItem | 77 | 7B |
| notBehind | 33 | 35 | | totems | 78 | 7D |
| notFishable | 34 | 36 | | trainingPoints | 79 | 7E |
| notInfront | 36 | 39 | | tryAgain | 7A | 7F |
| notKnown | 38 | 3B | | unitNotInfront | 7C | 81 |
| notMounted | 39 | 3C | | noEdibleCorpses | 86 | 8B |
| notOnTaxi | 3A | 3D | | tooManySkills | 89 | 8E |
| notReady | 3C | 3F | | unknown | 91 | A8 |
| notShapeshift | 3D | 40 | | | | |

  New in 2.4.3 (none in ours): ALREADY_AT_FULL_MANA, CANT_BE_DISENCHANTED_SKILL, NOT_FLYING,
  TARGET_IS_PLAYER_CONTROLLED, TOTEM_CATEGORY, NOT_IN_ARENA, NOT_ON_SHAPESHIFT, NOT_ON_STEALTHED,
  NOT_ON_DAMAGE_IMMUNE, NOT_ON_MOUNTED, TOO_SHALLOW, TARGET_NOT_IN_SANCTUARY, TARGET_IS_TRIVIAL, BM_OR_INVISGOD,
  EXPERT_RIDING_REQUIREMENT, ARTISAN_RIDING_REQUIREMENT, NOT_IDLE, NOT_INACTIVE, PARTIAL_PLAYTIME, NO_PLAYTIME,
  NOT_IN_BATTLEGROUND, ONLY_IN_ARENA, TARGET_LOCKED_TO_RAID_INSTANCE, PVP_CHECK.
- **impact**: every failure text wrong (SMSG_CAST_RESULT, SMSG_SPELL_FAILURE, pet cast failures). **wrong display**.
  **S** (the enum's values `isTbc ? a : b`, as the char create codes in `opcodes.d:667` do).

### A6. SMSG_SPELL_START
- **ours**: `protocol/spell.d:53`: packed caster, packed caster, u32 spell, u16 flags (0x2), u32 cast time, targets.
- **2.4.3**: packed item-or-caster, packed caster, u32 spell, **u8 cast_count**, u16 cast flags, u32 timer, targets
  (u32 mask), [ammo: u32 displayId, u32 inventoryType if CAST_FLAG_AMMO] (CMaNGOS-tbc `Spell.cpp:4397`; OregonCore
  `Spell.cpp:3129-3138` same). Classic has no count byte (`classic Spell.cpp:3945`).
- **impact**: every cast bar the client sees is misparsed. **crash/disconnect risk**. **S**.

### A7. SMSG_SPELL_GO
- **ours**: `protocol/spell.d:66`: packed, packed, u32 spell, u16 flags (0x100), u8 hit count + u64 each, u8 miss
  count + (u64, u8 miss) each, targets.
- **2.4.3**: packed item-or-caster, packed caster, u32 spell, u16 flags, **u32 timestamp** (the map's ms time;
  OregonCore `getMSTime()`), hits, misses, targets (u32 mask), ammo (CMaNGOS-tbc `Spell.cpp:4434`, OregonCore
  `Spell.cpp:3168-3179`). Miss entry: u64 guid, u8 miss, **+ u8 reflect result when the miss is REFLECT (11)**
  (`Spell.cpp:4632`; also classic `Spell.cpp:4162`, so ours is wrong in 1.12 too).
- **impact**: every spell's visual and combat log is misparsed. **crash/disconnect risk**. **S**.

### A8. Ammo on ranged casts (both versions)
- **ours**: `castFlagAmmo` defined (`casting.d:182`) and never set; no ammo block written.
- **2.4.3**: CAST_FLAG_AMMO (0x20) when the spell needs ammo, then u32 ammo display, u32 inventory type
  (`Spell::WriteAmmoToPacket`, `Spell.cpp:4482`), in START and GO. Classic does the same.
- **impact**: no projectile visual on Auto Shot/Shoot. **wrong display**. **S**.

### A9. SMSG_SPELL_FAILURE / SMSG_SPELL_FAILED_OTHER
- **ours**: `protocol/spell.d:96` SPELL_FAILURE: packed guid, u32 spell, u8 result. FAILED_OTHER never sent (not in
  `opcodes.d`).
- **2.4.3**: SPELL_FAILURE identical (result renumbered, A5). Then SMSG_SPELL_FAILED_OTHER (0x2A6): **packed** caster,
  u32 spell (CMaNGOS-tbc `Spell.cpp:4643-4660`; OregonCore `Spell.cpp:3398-3406`); 1.12 writes a full guid there
  (`classic Spell.cpp:4186`).
- **impact**: identical apart from the result codes; others may keep seeing the cast bar. **wrong display**. **S**.

### A10. SMSG_PET_CAST_FAILED for a pet's cast
- **ours**: `pethandlers.d:2030` sends `castResultPacket` (SMSG_CAST_RESULT) for a pet's refused cast.
- **2.4.3**: SMSG_PET_CAST_FAILED (0x138): u32 spell, u8 result, params, **no cast count** (`Spell.cpp:4325`, the
  `isPetCastResult` branch).
- **impact**: the pet refusal shows on the player's cast result with the wrong layout. **wrong display**. **S**.

### A11. MSG_CHANNEL_START / MSG_CHANNEL_UPDATE carry the caster
- **ours**: `protocol/spell.d:322,331`: u32 spell, u32 ms / u32 ms; to the caster only.
- **2.4.3**: **packed caster guid** first, then the same; sent to everyone around (CMaNGOS-tbc `Spell.cpp:4662,4714`
  `SendMessageToSet`; OregonCore `Spell.cpp:3418,3445` same). 1.12: no guid, to the caster
  (`classic Spell.cpp:4240,4313`).
- **impact**: channel bars misparsed (spell read as guid). **wrong display / crash risk**. **S**.

### A12. SMSG_SPELL_DELAYED guid packed
- **ours**: `protocol/spell.d:313`: u64 guid, u32 ms.
- **2.4.3**: **packed** guid, u32 ms (CMaNGOS-tbc `Spell.cpp:7485`, OregonCore `Spell.cpp:5752`); 1.12 full guid.
- **impact**: pushback misparsed. **wrong display**. **S**.

## B. Cooldowns

### B1. SMSG_SPELL_COOLDOWN has a flags byte
- **ours**: `protocol/spell.d:294` `spellCooldown` (u64 guid, then u32 spell, u32 ms each) and `protocol/pet.d:139`
  `petSpellCooldown`.
- **2.4.3**: u64 guid, **u8 flags** (0 none, 1 `SPELL_COOLDOWN_FLAG_INCLUDE_GCD`), then (u32 spell, u32 ms) each
  (CMaNGOS-tbc `Player.cpp:22377,22586`, `Pet.cpp:1605`; OregonCore `Player.cpp:10418,17976`, `Pet.cpp:1251` same).
- **impact**: school lockouts and pet cooldowns misparsed. **wrong display**. **S**.

### B2. Identical
SMSG_ITEM_COOLDOWN (u64 item, u32 spell), SMSG_COOLDOWN_EVENT (u32 spell, u64 guid), SMSG_CLEAR_COOLDOWN (u32 spell,
u64 guid), SMSG_INITIAL_SPELLS (u8 0, u16 count, (u16 spell, u16 0) each, u16 count, (u16 spell, u16 item, u16
category, u32 ms, u32 category ms) each; permanent cooldown: spell ms 1, category ms |= 0x80000000) - checked
against CMaNGOS-tbc `Player.cpp:3130-3190`, `20095`, `22040`, `22481`.

## C. Auras

### C1. 56 aura slots, 40 of them positive
- **ours**: `spells/auras.d:25` `maxAuras = 48, maxPositiveAuras = 32` (not per version).
- **2.4.3**: `MAX_AURAS 56`, `MAX_POSITIVE_AURAS 40` (CMaNGOS-tbc `SpellAuraDefines.h:22`, OregonCore
  `SpellAuraDefines.h:21` agree). Our tbc update field table already has 56/14/14/14 (`updatefields.d:149-152`).
- **impact**: our debuffs in slots 32..39 show as **buffs** in the 2.4.3 frame; buffs cap at 32. **wrong display**. **S**.

### C2. UNIT_FIELD_AURAFLAGS is a byte a slot, new flag meanings
- **ours**: `auras.d:546,605` `setBits!UNIT_FIELD_AURAFLAGS(…, 4, flags)`: 4 bits a slot; flags positive 0x04 |
  cancelable 0x01, negative 0x08 (`auras.d:56`).
- **2.4.3**: 8 bits a slot (`index = slot / 4; byte = (slot % 4) * 8`). CMaNGOS-tbc `SpellAuras.cpp:8567`: bits 0x01,
  0x02, 0x04 = effect 0/1/2 present, 0x08 `AFLAG_NOT_CASTER` (the target cast it on itself), 0x10 cancelable
  (positive and not `SPELL_ATTR_NO_AURA_CANCEL`). OregonCore (`SpellAuras.cpp:1074`, `SpellAuraDefines.h:26`)
  writes constants: positive 0x1F, negative 0x09. The cores agree on the layout and cancelable = 0x10, differ in the
  rest; CMaNGOS's is the derived one.
- **impact**: wrong flags in the wrong bits for every slot past the first of each field: right-click cancel wrong,
  icons misplaced. **wrong display**. **S**. AURALEVELS and AURAAPPLICATIONS are unchanged (8 bits, count - 1).

### C3. SMSG_SET_EXTRA_AURA_INFO family (new in 2.4.3)
- **ours**: nothing (only SMSG_UPDATE_AURA_DURATION, `protocol/spell.d:367`, which is identical: u8 slot, u32 ms).
- **2.4.3**: to the caster, for its auras on any target (target frame timers): SMSG_SET_EXTRA_AURA_INFO (0x3A4):
  packed target, u8 slot, u32 spell, i32 max duration, u32 remaining (CMaNGOS-tbc `SpellAuras.cpp:8695`,
  `BuildAuraDurationToCaster`; OregonCore `SpellAuras.cpp:821` same but u32 max). _NEED_UPDATE (0x3A5) same layout on
  refresh; SMSG_CLEAR_EXTRA_AURA_INFO (0x3A6): packed target, u32 spell, when the caster's aura goes. Not sent when
  `SPELL_ATTR_EX5_DO_NOT_DISPLAY_DURATION` (AttributesEx5, which our Spell.dbc loader does not read: E3).
  SMSG_INIT_EXTRA_AURA_INFO (0x3A3) is unused by both cores.
- **impact**: no timers on the caster's own debuffs on other units. **feature missing**. **M**.

### C4. Aura states 10..19 (new)
- **ours**: `spells/aurastate.d:16` states 1..7.
- **2.4.3**: CMaNGOS-tbc `SharedDefines.h` adds 10 victory rush / hunter crit, 11 crit, 12 faerie fire, 13 35%
  health, 14 conflagrate, 15 swiftmend, 16 deadly poison, 17 forbearance, 18 weakened soul, 19 hypothermia, and
  `CasterAuraStateNot`/`TargetAuraStateNot` columns (Spell.dbc 20, 21; not read by `tbcspells.d`).
- **impact**: Victory Rush, Swiftmend, Conflagrate, Forbearance/Weakened Soul checks missing. **feature missing**. **M**.

## D. Combat log packets

### D1. School is a mask in every damage line
- **ours**: `protocol/spell.d:115` SPELLNONMELEEDAMAGELOG `u8 school` (index); `protocol/combat.d:25`
  ATTACKERSTATEUPDATE `u32 school` (index, `MeleeDamage.school`); `combat.d:121` PERIODICAURALOG (periodic damage)
  `u32 school` (index); `combat.d:87` SPELLDAMAGESHIELD `u32 school`.
- **2.4.3**: the school **mask** (1 << school; a few TBC spells have more than one bit) in all four
  (CMaNGOS-tbc `Unit.cpp:6288` `schoolMask`, `6546` `line.damageSchoolMask`, `6363` `GetSpellSchoolMask`, `2453`
  `SchoolMask`; OregonCore `Unit.cpp:4843,4921,1986` same). 1.12 writes the index (`classic Unit.cpp:6160`
  `GetFirstSchoolInMask`). `tbcspells.d` turns Spell.dbc's mask into an index ('m'), so the mask is lost for multi-
  school spells.
- **impact**: physical (index 0) arrives as mask 0: wrong colour/school words in the log and floating text; fire
  (index 2) arrives as mask 2 = holy. **wrong display**. **S** (plus keeping the mask: S).

### D2. SMSG_SPELLDAMAGESHIELD gains the spell id
- **ours**: `protocol/combat.d:81`: u64 victim, u64 attacker, u32 damage, u32 school.
- **2.4.3**: u64 victim, u64 attacker, **u32 spell**, u32 damage, u32 school mask (CMaNGOS-tbc `Unit.cpp:2448`,
  OregonCore `Unit.cpp:1981` agree).
- **impact**: Thorns/Retribution Aura lines garbled. **wrong display**. **S**.

### D3. SMSG_SPELLHEALLOG gains a byte
- **ours**: `protocol/spell.d:127`: packed target, packed caster, u32 spell, u32 amount, u8 crit.
- **2.4.3**: + **u8 0** at the end (CMaNGOS-tbc `Unit.cpp:7444`, OregonCore `Unit.cpp:8023`).
- **impact**: the client reads one byte past the end. **harmless/crash risk** (2.4.3 is strict about short reads in
  some handlers). **S**.

### D4. SMSG_SPELLDISPELLOG gains the dispelling spell and per-aura flags
- **ours**: `protocol/combat.d:92`: packed target, packed caster, u32 count, u32 spell each (matches 1.12,
  `classic SpellEffects.cpp:2583`).
- **2.4.3**: packed target, packed caster, **u32 dispel spell, u8 0**, u32 count, (u32 spell, **u8 0 dispelled / 1
  cleansed**) each (CMaNGOS-tbc `SpellEffects.cpp:4413`; OregonCore `SpellEffects.cpp:3894` same).
- **impact**: dispel log garbled. **wrong display**. **S**.

### D5. SMSG_SPELLINSTAKILLLOG gains the caster
- **ours**: `protocol/spell.d:339`: u64 target, u32 spell.
- **2.4.3**: **u64 caster** (0 for a GO), u64 target, u32 spell (CMaNGOS-tbc `SpellEffects.cpp:244`; OregonCore
  `SpellEffects.cpp:289` agree).
- **impact**: instakill log misparsed. **wrong display**. **S**.

### D6. SMSG_PERIODICAURALOG
- **ours**: `protocol/combat.d:108`. Layout otherwise identical to 2.4.3 (`Unit.cpp:6352`) except the school mask
  (D1). Also (both versions): `PERIODIC_DAMAGE_PERCENT` falls to our `default` (power, amount) where both cores write
  the damage layout (damage, school, absorb, resist). Aura type numbers used here (3, 8, 20, 21, 24, 64, 89) are
  unchanged.

### D7. Identical (checked)
SMSG_SPELLNONMELEEDAMAGELOG apart from the school mask (packed, packed, u32 spell, u32 damage, u8 school, u32 absorb,
i32 resist, u8 periodic, u8 0, u32 blocked, u32 hit flags, u8 debug=0; hit flags SPELL_HIT_TYPE_* unchanged),
SMSG_SPELLENERGIZELOG, SMSG_SPELLLOGMISS (u32 spell, u64 caster, u8 0, u32 1, u64 target, u8 miss), SMSG_SPELLLOGEXECUTE
(packed caster, u32 spell, u32 effects, (u32 effect, u32 targets, data); packed guids in tbc as we write them),
SMSG_ATTACKERSTATEUPDATE apart from the school mask (HitInfo values we use are the same: tbc only names 0x200, 0x400,
0x1000, 0x2000 blood spurt, 0x20000, 0x40000 we do not send; VictimState unchanged), SMSG_ATTACKSTART (u64, u64),
SMSG_ATTACKSTOP (packed, packed, u32), SMSG_ATTACKSWING_NOTINRANGE/BADFACING/DEADTARGET/CANT_ATTACK (empty),
SMSG_CANCEL_COMBAT, SMSG_ENVIRONMENTALDAMAGELOG (u64, u8, u32, u32, i32), SMSG_PARTYKILLLOG (u64, u64),
SMSG_AI_REACTION (u64, u32), SMSG_DURABILITY_DAMAGE_DEATH (empty), SMSG_FEIGN_DEATH_RESISTED, SMSG_CANCEL_AUTO_REPEAT
(empty in tbc; packed guid only from 3.x), SMSG_PLAY_SPELL_VISUAL / IMPACT (u64, u32), SMSG_SET_FLAT/PCT_SPELL_MODIFIER
(u8 bit, u8 op, i32; SpellModOp 3/12/23 are EFFECT1/2/3 in tbc, which `modifiers.d:15` already uses),
SMSG_SPELLORDAMAGE_IMMUNE and SMSG_PROCRESIST (u64, u64, u32, u8; we send neither in either version), MissInfo
(`SpellMissInfo` 0..11 unchanged), CMSG_ATTACKSWING / ATTACKSTOP / SETSHEATHED (`CombatHandler.cpp` byte-identical).

### D8. Combat-log packets 2.4.3 has that we never send (also mostly absent in our 1.12)
SMSG_SPELLBREAKLOG (0x14F, new: packed victim, packed dealer, u32 breaking spell, u8 0, u32 count, (u32 spell, u8
!positive) each; CMaNGOS-tbc `Unit.cpp:1018`, when damage breaks CC) **S**; SMSG_SPELLSTEALLOG (0x333, with Spellsteal:
same layout as D4) **S**; SMSG_DISPEL_FAILED (tbc adds u32 dispel spell after the two guids, `SpellEffects.cpp:4453`)
**S**; SMSG_SPELLORDAMAGE_IMMUNE, SMSG_PROCRESIST (unchanged layouts) **S**; SMSG_SPELL_UPDATE_CHAIN_TARGETS (u64
caster, u32 spell, u32 count, u64 each; sent for `SPELL_ATTR_EX_IS_CHANNELED`) **S**.

## E. Spell data and dispatch (effects, auras, targets)

### E1. How ours dispatches
- Effects: `spells/ids.d:20` `enum SpellEffect` (1.12, 0..129). `effects.d:116` `doneBy` returns false for any
  value above `SpellEffect.max` (so 2.4.3's 130..153 are skipped silently, logged as "not done" by `notDone`), then a
  `final switch` (`effects.d:185`) that is only reached for members. No crash.
- Auras: `ids.d:180` `enum AuraType` (0..191). Aura handlers use plain `switch` with `default` (`auraapplication.d:416`,
  `aurahandlers.d:626,660,1281`); an unknown type still applies an aura (icon) and does nothing. Immunity bit sets hold
  aura types < 256 (`combat/package.d:328`), so 256..261 are ignored.
- Targets: `ids.d:380` `enum ImplicitTarget` (0..63); no `final switch` over it; unknown targets select nothing.

### E2. Summons moved to effect 28 + SummonProperties.dbc
- **2.4.3**: effects 41, 42, 73, 74, 87, 88, 89, 90, 93, 97, 112 are **unused** (CMaNGOS-tbc `SpellEffects.cpp:104-175`
  "old SPELL_EFFECT_SUMMON_*"); every summon (guardians, wild, totems, critters, possessed, demons) is effect 28
  `SPELL_EFFECT_SUMMON` with `EffectMiscValueB` = SummonProperties.dbc id (Group, Title (totem), Slot (1-4 totem
  slots, critter), Flags) (`Spell::EffectSummonType`, `SpellEffects.cpp:3880`).
- **ours**: `effects.d:716` handles 28 as a guardian (`summonGuardianEffect`); totems (`effects.d:338`, effects 74,
  87-90), wild (41), critters (97), possessed (73), demons (112) are keyed on the old numbers.
  `tbcspells.d` does not read `EffectMiscValueB` (columns 113-115), and SummonProperties.dbc is not loaded (no
  reference in the source).
- **impact**: in 2.4.3 every totem is a guardian, companions are guardians, Eye of Kilrogg does not possess.
  **feature broken**. **L** (load the DBC + the column, one dispatcher by properties).

### E3. Spell.dbc columns not read by `tbcspells.d`
AttributesEx5 (10), AttributesEx6 (11), CasterAuraStateNot (20), TargetAuraStateNot (21), EquippedItemInventoryTypeMask
(64), EffectMiscValueB (113-115), TotemCategory (212-213, the 2.4.3 tool requirement: most profession spells use it
instead of Totem1/2), AreaId (214), the school mask as a mask (215). **S** for the columns; the rules using them are
counted in their entries (C3, C4, E2, A4).

### E4. Spell effects in 2.4.3 that 1.12 lacks (all skipped by ours, E1)
126 STEAL_BENEFICIAL_BUFF (Spellsteal) **M**; 127 PROSPECTING **S** (+ `prospecting_loot_template`); 130
REDIRECT_THREAT (Misdirection) **M**; 131 PLAY_SOUND, 132 PLAY_MUSIC **S**; 133 UNLEARN_SPECIALIZATION **S**; 134
KILL_CREDIT_GROUP **S**; 135 CALL_PET (CMaNGOS: null) -; 136 HEAL_PCT, 137 ENERGIZE_PCT **S**; 138 LEAP_BACK **S**; 139
CLEAR_QUEST (unused); 140 FORCE_CAST, 141 FORCE_CAST_WITH_VALUE, 142 TRIGGER_SPELL_WITH_VALUE **S**; 143
APPLY_AREA_AURA_OWNER **S**; 144 KNOCKBACK_FROM_POSITION, 145 PULL_TOWARDS_DEST **S**; 147 QUEST_FAIL **S**; 149
CHARGE_DEST **S**; 151 TRIGGER_SPELL_2 (ritual of summoning) **S**; 152 SUMMON_RAF_FRIEND -; 153 CREATE_PET **S**. Plus
E2 (28 with properties). (CMaNGOS-tbc `SpellEffectDefines.h`, `SpellEffects.cpp:189-216`.)

### E5. Aura types 192..261 (new; none dispatched by ours)
192 MOD_MELEE_RANGED_HASTE, 193 HASTE_ALL, 196 MOD_COOLDOWN, 197 MOD_ATTACKER_SPELL_AND_WEAPON_CRIT_CHANCE, 198
MOD_ALL_WEAPON_SKILLS, 199 MOD_INCREASES_SPELL_PCT_TO_HIT, 200 MOD_XP_PCT, 201 FLY, 202 IGNORE_COMBAT_RESULT, 203-205
MOD_ATTACKER_MELEE/RANGED/SPELL_CRIT_DAMAGE (resilience), 206-211 MOD_FLIGHT_SPEED (6 kinds), 212
MOD_RANGED_ATTACK_POWER_OF_STAT_PERCENT, 213 MOD_RAGE_FROM_DAMAGE_DEALT, 215 ARENA_PREPARATION, 216 HASTE_SPELLS, 218
HASTE_RANGED, 219 MOD_MANA_REGEN_FROM_STAT, 220 MOD_RATING_FROM_STAT, 221 DETAUNT, 223/225 RAID_PROC_FROM_CHARGE
(Prayer of Mending), 226 PERIODIC_DUMMY, 227 PERIODIC_TRIGGER_SPELL_WITH_VALUE, 228 DETECT_STEALTH, 229
MOD_AOE_DAMAGE_AVOIDANCE, 230 MOD_INCREASE_MAX_HEALTH, 231 PROC_TRIGGER_SPELL_WITH_VALUE, 232
MECHANIC_DURATION_MOD, 234 MECHANIC_DURATION_MOD_NOT_STACK, 235 MOD_DISPEL_RESIST, 237/238
MOD_SPELL_DAMAGE/HEALING_OF_ATTACK_POWER, 239 MOD_SCALE_2, 240 MOD_EXPERTISE, 241 FORCE_MOVE_FORWARD, 243
FACTION_OVERRIDE, 244 COMPREHEND_LANGUAGE, 247 MIRROR_IMAGE, 248 MOD_COMBAT_RESULT_CHANCE, 250
MOD_INCREASE_HEALTH_2, 251 MOD_ENEMY_DODGE, 261 PHASE (others unnamed). Below 192 the names are the same in both
CMaNGOS trees (189 MOD_RATING exists in 1.12's list and is used by 2.4.3 items). Sizes: haste family M, flight
(201, 206-211) M with the movement slice, ratings/expertise/resilience (189, 203-205, 220, 240) L with the stats
slice, Prayer of Mending M, the rest S each. (CMaNGOS-tbc `SpellAuraDefines.h`.)

### E6. Implicit targets 64..93 (new)
64-71 LOCATION_UNIT_FRONT/BACK/RIGHT/LEFT/FRONT_RIGHT/BACK_RIGHT/BACK_LEFT/FRONT_LEFT, 72-75 random side/circumference
around caster or unit, 76 LOCATION_CHANNEL_TARGET_DEST, 77 UNIT_CHANNEL_TARGET, 78-85 compass points, 86 RANDOM_SIDE,
87 CURRENT_REFERENCE, 88 ENUM_UNITS_SCRIPT_AOE_AT_DYNOBJ_LOC, 89 LOCATION_TRAJECTORY, 90 UNIT_CASTER_COMPANION, 91
RANDOM_CIRCUMFERENCE, 92 UNIT_CASTER_SUMMONER, 93 CORPSE_ENEMY_NEAR_CASTER (CMaNGOS-tbc `SpellTargetDefines.h`).
**M** in total (mostly positions).

### E7. Other enums checked
Unchanged: SpellMissInfo, Mechanics, DispelType, SpellSchools, SpellDmgClass, PreventionType, Powers,
WeaponAttackType, Aura/Spell/Channel interrupt flags, proc-ex flags; ProcFlags adds 0x01000000 DEATH. Changed:
DiminishingGroup (Dragon's Breath, Unstable Affliction silence, knockout+polymorph+sap, blind+cyclone merged; rules,
`spells/diminishing.d`) **S**; ShapeshiftForm adds FLIGHT 0x1D, FLIGHT_EPIC 0x1B **S** with E5.

## F. Spellbook packets

Identical (checked against CMaNGOS-tbc `Player.cpp:3247-3693`): SMSG_LEARNED_SPELL (u32), SMSG_REMOVED_SPELL (u16),
SMSG_SUPERCEDED_SPELL (u16, u16; 2.4.3 spell ids stay below 65536), SMSG_INITIAL_SPELLS (B2), MSG_TALENT_WIPE_CONFIRM
(u64, u32), CMSG_LEARN_TALENT (u32, u32), CMSG_CANCEL_AURA (u32), CMSG_CANCEL_CAST (u32 only in 2.4.3; both cores),
CMSG_CANCEL_CHANNELLING (u32), CMSG_CANCEL_AUTO_REPEAT_SPELL (empty), CMSG_UNLEARN_SKILL (u32).

## G. Pets

### G1. SMSG_PET_NAME_QUERY_RESPONSE has a declined-names byte
- **ours**: `protocol/pet.d:55`: found: u32 number, cstring, u32 timestamp.
- **2.4.3**: + **u8 declined** (0, or 1 and five cstrings) (CMaNGOS-tbc `PetHandler.cpp:485-496`; OregonCore
  `PetHandler.cpp:388-400`). Not found (u32, u8 0, u32 0, u8 0) is ours already.
- **impact**: short read. **harmless/crash risk**. **S**.

### G2. SMSG_PET_NAME_INVALID has a body
- **ours**: `protocol/pet.d:109`: empty.
- **2.4.3**: u32 reason (PetNameInvalidReason, values as 1.12's enum), cstring name, u8 declined (+5 names)
  (CMaNGOS-tbc `PetHandler.cpp:875`).
- **impact**: the rename dialog reads nothing. **wrong display**. **S**.

### G3. CMSG_PET_RENAME has a declined-names tail
- **ours**: `protocol/pet.d:164` reads guid and name; the trailing byte is ignored (no failure).
- **2.4.3**: u64 guid, cstring name, u8 isDeclined, [5 cstrings] (CMaNGOS-tbc `PetHandler.cpp:626-654`).
- **impact**: **harmless** unless declined names are wanted (Russian clients). **S**.

### G4. Identical (checked against CMaNGOS-tbc `Player.cpp:17862-17982`, `Pet.cpp`, `PetHandler.cpp`, `NPCHandler.cpp`)
SMSG_PET_SPELLS (u64, u32 0, u8 react, u8 command, u16 0, 10 u32 buttons, u8 n + u32 each, u8 n + (u16, u16, u32, u32)
each; action button packing and ACT_* states unchanged), SMSG_PET_SPELLS empty form, SMSG_PET_MODE (u64, u32),
SMSG_PET_TAME_FAILURE (u8), SMSG_PET_ACTION_FEEDBACK (u8), SMSG_PET_BROKEN, SMSG_PET_UNLEARN_CONFIRM (u64, u32),
MSG_LIST_STABLED_PETS, SMSG_STABLE_RESULT, CMSG_PET_ACTION, CMSG_PET_SET_ACTION, CMSG_PET_SPELL_AUTOCAST,
CMSG_PET_CANCEL_AURA, CMSG_PET_NAME_QUERY, CMSG_PET_STOP_ATTACK, CMSG_PET_ABANDON, CMSG_PET_UNLEARN, the stable
CMSGs. CMSG_PET_CAST_SPELL (u64, u32, targets) is identical apart from the 32-bit mask (A1). PET_CAST_FAILED: A10.
Pet cooldowns: B1.

## H. Totems (new in 2.4.3)
- SMSG_TOTEM_CREATED (0x412): u8 slot, u64 totem guid, u32 duration ms, u32 spell (CMaNGOS-tbc
  `SpellEffects.cpp:7071`; for a GO in a slot: 0, 0). CMSG_TOTEM_DESTROYED (0x413): u8 slot -> unsummon
  (`SpellHandler.cpp:599`). Neither opcode is in our `opcodes.d`.
- **impact**: no totem timers, right-click destroy does nothing. **feature missing**. **S** after E2.

## I. Duel
Identical (CMaNGOS `DuelHandler.cpp` byte-identical between classic and tbc; packets checked in `Player.cpp`,
`SpellEffects.cpp`): SMSG_DUEL_REQUESTED (u64 flag, u64 challenger), SMSG_DUEL_COUNTDOWN (u32), SMSG_DUEL_OUTOFBOUNDS,
SMSG_DUEL_INBOUNDS (empty), SMSG_DUEL_COMPLETE (u8), SMSG_DUEL_WINNER (u8, cstring, cstring), CMSG_DUEL_ACCEPTED,
CMSG_DUEL_CANCELLED (u64).

## J. Experience

### J1. SMSG_LOG_XPGAIN ends with a Recruit-a-Friend byte
- **ours**: `protocol/experience.d:274` `ServerLogXpGain` (u64, u32, u8 kind) and `:308` `killXpGain` (u64, u32, u8 0,
  u32, float).
- **2.4.3**: the same then **u8 recruitAFriend** in both forms (CMaNGOS-tbc `Player.cpp:2783-2792`, OregonCore
  `Player.cpp:2366-2375`).
- **impact**: short read on every experience gain. **harmless/crash risk**. **S**.

### J2. Identical
SMSG_LEVELUP_INFO (u32 level, u32 health, 5 u32 powers, 5 u32 stats), SMSG_EXPLORATION_EXPERIENCE (u32, u32),
SMSG_SET_REST_START (u32).

## K. Loot

### K1. Random suffix
- **ours**: `protocol/loot.d:257,320,336,351,363` write u32 0 for the random suffix (LOOT_RESPONSE item, START_ROLL,
  ROLL, ALL_PASSED, ROLL_WON).
- **2.4.3**: the item's suffix factor there, and `randomPropertyId` negative for a suffix (CMaNGOS-tbc
  `LootMgr.cpp:2718` `li.randomSuffix`, `649-743`). 1.12 has no suffixes (CMaNGOS-classic writes 0).
- **impact**: "of the Bandit"-style items show without stats until looted. **wrong display**. **S** (with the item
  slice's random suffix generation).

### K2. Loot slot type 4 and LOCKED
- **ours**: `character/loot.d:201` `LootSlotType.none = 4` (internal).
- **2.4.3**: 4 = `LOOT_SLOT_OWNER` (no binding confirmation, single looter), `LOOT_SLOT_LOCKED = REQS (3)` (1.12:
  `= VIEW (1)`) (CMaNGOS-tbc `LootMgr.h:57-65`).
- **impact**: if `none` ever reaches the wire it means "owner" in 2.4.3; locked items show "view" instead of the
  requirement error. **harmless/wrong display**. **S**.

### K3. New in 2.4.3
SMSG_LOOT_LIST (0x3F8: u64 loot guid, packed master looter or u8 0, packed round-robin looter or u8 0; CMaNGOS-tbc
`LootMgr.cpp:2082`) - the looter icons on the target frame **S**. CMSG_OPT_OUT_OF_LOOT (0x408: u32 on; may arrive before login, `STATUS_AUTHED`; CMaNGOS-tbc
`GroupHandler.cpp:896` only logs it) - "pass on loot" (2.4.0 rule already in VERSIONS.md) **S**.

### K4. Identical (checked, CMaNGOS-tbc `LootMgr.cpp`, `LootHandler.cpp` recv-identical to classic)
SMSG_LOOT_RESPONSE header (u64, u8 type, u32 gold, u8 n; item u8 slot, u32 id, u32 count, u32 display, u32 suffix, i32
property, u8 slot type) and its error form, SMSG_LOOT_RELEASE_RESPONSE, SMSG_LOOT_REMOVED, SMSG_LOOT_CLEAR_MONEY,
SMSG_LOOT_MONEY_NOTIFY, SMSG_LOOT_MASTER_LIST, SMSG_LOOT_START_ROLL (vote mask 0x0F; NBG drops need), SMSG_LOOT_ROLL,
SMSG_LOOT_ROLL_WON, SMSG_LOOT_ALL_PASSED, LootError, ClientLootType, RollVote; CMSG_LOOT, LOOT_MONEY,
AUTOSTORE_LOOT_ITEM, LOOT_RELEASE, LOOT_MASTER_GIVE, LOOT_ROLL, OPEN_ITEM.

## L. Client opcodes 2.4.3 sends in this area that we do not handle
CMSG_TOTEM_DESTROYED 0x413 (H, S); CMSG_OPT_OUT_OF_LOOT 0x408 (S); CMSG_CANCEL_MOUNT_AURA 0x375 (dismount from the
buff, S); CMSG_CANCEL_GROWTH_AURA 0x29B (also 1.12; CMaNGOS does nothing); CMSG_CANCEL_TEMP_ENCHANTMENT 0x379
(u32 slot: weapon buff removal, S - item slice may claim it); CMSG_GET_MIRRORIMAGE_DATA 0x400 (nothing in 2.4.3
uses it; ignore). The rest of the area's CMSGs are handled (`@Handles` list checked against CMaNGOS-tbc `Opcodes.cpp`).

## M. New 2.4.3 features in this area we have nothing for
Cast count echo (A2/A4/A6) S; caster-side aura timers (C3) M; totem bar (H) S; SummonProperties summons (E2) L;
Spellsteal (E4 126 + D8) M; Misdirection (130) M; Prospecting (127) S; haste auras (E5) M; flying auras and forms
(E5, E7) M; combat ratings/expertise/resilience auras (E5) L (stats slice); new aura states (C4) M; spell break log
(D8) S; loot looter icons and opt-out (K3) S; random suffix on loot (K1) S; declined pet names (G1-G3) S; arena
preparation aura (215) S with arenas.

## Summary
1. Every cast is broken on the wire: the target mask is u32 (A1), CMSG_CAST_SPELL and CMSG_USE_ITEM gain a cast count (and the item guid), SPELL_START gains the count, SPELL_GO a timestamp; these disconnect or misparse (S each, about a day together with tests).
2. SMSG_CAST_RESULT drops the status byte (a success now reads "You are in combat"), adds the cast count, and the whole SpellCastResult enum is renumbered (+24 codes); channel/delay/cooldown/failed-other packets gain packed guids or a flags byte.
3. Combat log: schools become masks (melee, spell, periodic, damage shield), damage shield/instakill/dispel/heal logs gain fields; auras use 56/40 slots and byte-wide new flags, so debuffs currently show as buffs; caster aura timers (SET_EXTRA_AURA_INFO) are new.
4. Data/dispatch: effects 130+, auras 192+, targets 64+ are silently skipped (no crash); all summons (totems, companions, guardians) moved to effect 28 + SummonProperties.dbc (L), and the loader lacks EffectMiscValueB, TotemCategory, AttributesEx5/6, aura-state-not.
5. Pets, duels, loot and spellbook packets are almost all identical: only pet name query/invalid (declined names), LOG_XPGAIN's trailing byte, loot random suffix, totem bar, loot list/opt-out are new or changed.
