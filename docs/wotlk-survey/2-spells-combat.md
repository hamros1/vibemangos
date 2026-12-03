# 3.3.5a survey 2: spells, auras, combat, pets, talents

Scope: what the `-version=ClientWotlk` build sends or reads for spell casting, auras, cooldowns, the combat log,
melee, pets, talents, action buttons, totems, Death Knight runes and runic power, power regeneration, shapeshift
forms and spell modifiers, measured against the 3.3.5a client (build 12340).

Sources, in priority order. (1) The client decompilation baaronz/decomp, cited as `file:function`. The paths are
under `WoW/Source/`: `Magic/MagicClient/Spell_C.cpp`, `Magic/SpellCast.cpp`, `Object/ObjectClient/Unit_C.cpp`,
`UnitCombat_C.cpp`, `UnitCombatLog_C.cpp`, `Player_C.cpp`, `Object/Unit.cpp`, `Ui/PetInfo.cpp`, `StableInfo.cpp`,
`TalentInfo.cpp`, `RuneInfo.cpp`, `GameUI.cpp` and `DB/Rec/SpellRec.h`. (2) TrinityCore 3.3.5 `Opcodes.h`, used
for opcode numbers and for the few packets whose handlers are missing from the decomp copy. CMaNGOS was not used.

Our side: `source/dmangos/protocol/{spell,combat,pet,client}.d`, `world/spells/casting.d` (`SpellTargets`,
`SpellCastResult`, `TargetFlags`), `world/session/charscreen.d`, `world/spells/aurahandlers.d`, `auras.d` and
`tbcspells.d`, and `world/combat/package.d` (`HitInfo`). Everything in this area builds the 2.4.3 layout under
`isTbc`, which is true for 3.3.5a too. Only the aura fields and the pet training points have a 3.3.5a branch.

How confident each finding is: **H** means read directly from a decomp handler or the client's send code. **M**
means inferred from the decomp plus TrinityCore. **L** means TrinityCore only, or the impact is a guess.

Opcodes: a script compared every opcode in our enum that belongs to this area against TrinityCore 3.3.5's
`Opcodes.h`. All of them match except two. 0x137 (`SMSG_UPDATE_AURA_DURATION` to us) is `SMSG_EQUIPMENT_SET_SAVED`
in 3.3.5a, and **we send it**. 0x147 (`SMSG_ATTACKSWING_NOTSTANDING`) is `SMSG_INSTANCE_LOCK_WARNING_QUERY`, but
we never send it. A few names differ from TrinityCore's (`SMSG_CAST_RESULT` is its `SMSG_CAST_FAILED`, and the
`ATTACK*` names), but their numbers match.

On crashes: nothing found here can crash the 3.3.5a client. Its readers stop at the end of the buffer and look up
spell ids before using them. On our side, a misparsed client packet that reads past its end throws
`PacketException`, and that disconnects the player (`world/session/package.d:784`). A few of the layouts below can
do that for some target masks.

---

## Prioritized summary

| # | Item | Impact | Conf |
|---|------|--------|------|
| 1 | `CMSG_CAST_SPELL` is `castCount u8, spellId u32, castFlags u8, targets[, trajectory]`. We read `spellId, castCount, targets`. | **Blocking**: every player cast gets a garbage spell id. | H |
| 2 | `SMSG_SPELL_START`/`GO`: the header is `castItem, caster, castCount u8, spellId u32, castFlags u32`. We send `spellId` before `castCount` and the flags as u16. | **Blocking**: no cast bars or visuals, and the client's pending cast never resolves. | H |
| 3 | `SMSG_CAST_FAILED` (0x130) is `castCount, spellId, reason[, u32, u32]`. We send `spellId, reason, castCount`. On top of that, **every `SpellCastResult` value is renumbered** in 3.3.5a. | **Blocking**: failures are not matched to the cast, and every error message is wrong. | H |
| 4 | `SpellTargets`: in 3.3.5a, source and destination locations carry a **packed transport guid before x,y,z**. Flags 0x80, 0x100 and 0x4000 carry no guid. Corpses use the shared object-guid slot. `GO` adds a u8 after the targets for a destination target. Both our reader and our writer use the 1.12 rules. | **Blocking** for ground-targeted spells (Blizzard, Flare, Volley). Some masks over-read and disconnect the player. | H |
| 5 | `CMSG_USE_ITEM` is `bag, slot, castCount, spellId u32, itemGuid u64, glyphSlot u32, castFlags u8, targets`. We read the 2.4.3 `bag, slot, spellCount, castCount, itemGuid, targets`. | **Blocking**: item use is misparsed. | H |
| 6 | `SMSG_INITIAL_SPELLS` uses a **u32** spell id plus a u16 slot, and the cooldown entries use a u32 spell id. We send u16 pairs. `SMSG_REMOVED_SPELL` and `SMSG_SUPERCEDED_SPELL` are u32, `SMSG_LEARNED_SPELL` is u32 plus a u16 slot. | **Blocking**: the spellbook is garbage from login, and new ranks from trainers break it further. | H |
| 7 | Auras: there is no `SMSG_AURA_UPDATE`/`_ALL` (0x496/0x495), and `sendDuration` sends 0x137, which the client reads as `SMSG_EQUIPMENT_SET_SAVED`. | **Blocking (display)**: no buffs or debuffs at all, the client's aura-effect checks are empty, and a wrong packet goes out on every aura. | H |
| 8 | There is no `SMSG_TALENTS_INFO` (0x4C0). The client takes talent ranks and unspent points only from it. | **Blocking**: the talent frame is empty, and the client always asks for rank 0, so only the first rank can ever be learned. There is no dual spec. | H |
| 9 | `SMSG_ACTION_BUTTONS` is a `u8 mode` followed by **144** u32. We send 132 u32 with no mode byte. `CMSG_SET_ACTION_BUTTON` slots run up to 143, and we cap at 132. | The action bars are not restored at login. | H |
| 10 | `SMSG_SPELL_FAILURE` and `SMSG_SPELL_FAILED_OTHER` (0x2A6, missing) are `packedGuid, castCount, spellId, reason`. We send no castCount. `CMSG_CANCEL_CAST` is `castCount u8, spellId`, and we read a u32. `SMSG_PET_CAST_FAILED` is `castCount, spellId, reason`. | Interrupted casts stay on screen for observers, cancel requests miss, and pet errors are lost. | H |
| 11 | Combat log layouts: `ATTACKERSTATEUPDATE` adds overkill, makes absorb and resist conditional on hitInfo, makes victimState a u8 and **renumbers the hitInfo bits**. `SPELLNONMELEEDAMAGELOG` adds overkill. `SPELLHEALLOG` adds overheal and absorb. `PERIODICAURALOG` adds overkill and crit to damage, and overheal, absorb and crit to heals. `SPELLDAMAGESHIELD` adds overkill. | Wrong numbers, schools and crits in the combat log and the floating text. Melee crits show as resists. | H |
| 12 | Pets: the `SMSG_PET_SPELLS` header and its cooldown entries, `CMSG_PET_CAST_SPELL` (castCount and castFlags), and `MSG_LIST_STABLED_PETS` (no loyalty) have changed. Pet talents, `SMSG_PET_LEARNED_SPELL`/`UNLEARNED`, `SMSG_PET_GUIDS` and `SMSG_PET_UPDATE_COMBO_POINTS` are missing. | **Blocking** for the pet bar, pet casts and the stable. | H |
| 13 | Spell modifiers use `EffectItemType` (columns 107 to 109) as the class mask, and the family flags are cut to 64 bits. 3.3.5a has `EffectSpellClassMaskA/B/C` (columns 122 to 130) and 96-bit family flags, and mod bits run 0 to 95. | Talent modifiers are wrong on the server and in tooltips. | H |
| 14 | Death Knight: there is no power 5 (runes) or 6 (runic power), and no `SMSG_RESYNC_RUNES`, `ADD_RUNE_POWER` or `CONVERT_RUNE`. The rune list in `START`/`GO`, `PLAYER_RUNE_REGEN_1..4`, `SpellRuneCost.dbc` and Spell.dbc column 226 are not handled. | Missing feature: Death Knights are unplayable. | H |
| 15 | There is no `SMSG_TOTEM_CREATED` (0x413). | The totem timer bar is missing and right-clicking a totem to destroy it does nothing. | H |
| 16 | We never set `UNIT_FIELD_FLAGS_2` 0x800, the `POWER_REGEN_*` fields or `SMSG_POWER_UPDATE`. | Bars move only on field updates. Rage and runic power decay do not display smoothly. | M |

---

## 1. Spell casting

| Packet / rule | 3.3.5a (source) | Ours (3.3.5a build) | Impact | Fix | Conf |
|---|---|---|---|---|---|
| `CMSG_CAST_SPELL` (0x12E) | `castCount u8, spellId u32, castFlags u8, targets`. When `castFlags & 2` (missile trajectory), the targets are followed by `pitch f32, speed f32` and a movement block written with `MSG_MOVE_STOP` (`Spell_C.cpp:Spell_C_SendCast`, around line 7790). | `ClientCastSpell`: `id u32, castCount u8, targets`. | Blocking | Add a 3.3.5a variant. Parse the trajectory tail, or at least skip it. | H |
| `CMSG_PET_CAST_SPELL` (0x1F0) | `petGuid u64, castCount u8, spellId u32, castFlags u8, targets[, trajectory]` (same function). | `ClientPetCastSpell`: `guid, spell, targets`. | Blocking for pet casts | Same as above. | H |
| `CMSG_USE_ITEM` | `bag u8, slot u8, castCount u8, spellId u32, itemGuid u64, glyphSlot u32, castFlags u8, targets` (same function). | `bag, slot, spellCount, castCount, itemGuid, targets`. | Blocking. Some masks disconnect. | Add a 3.3.5a variant, and keep `glyphSlot` for glyphs. | H |
| `CMSG_CANCEL_CAST` (0x12F) | `castCount u8, spellId u32` (`Spell_C_CancelSpell`). | `ClientSpellId{uint id}` | Cancel requests miss. Movement still interrupts the cast on the server. | Read `castCount` and then the spell. | H |
| Target mask (read and write) | `targetFlags u32`. A packed object guid when `& 0x18A02` (unit, enemy corpse, game object, ally corpse, minipet). An item guid when `& 0x1010`. **Source (0x20) and destination (0x40) are `packedGuid transport, x, y, z`**. A string when `& 0x2000` (`SpellCast.cpp:SpellGetCastTargets` and `WriteTargetInfo`). 0x80, 0x100 and 0x4000 carry no guid. | `SpellTargets.read` and `write` read a guid for 0x80 (unitEnemy) and 0x4000 (locked), write locations as floats only, and put the corpse guid last. | Blocking for ground-targeted spells. Possible over-read and disconnect. | Add 3.3.5a read and write paths. Location targets need a transport guid (0 when there is none). | H |
| `SMSG_SPELL_START` (0x131) | `castItem pg, caster pg, castCount u8, spellId u32, castFlags u32, castTime u32, targets`. Then optional blocks: `0x800` power left (u32), `0x200000` runes (`before u8, after u8`, plus a u8 cooldown for each rune spent), `0x20` ammo (`displayId u32, invType u32`), `0x4000000` immunities (`school u32, mech u32`) (`Packet_Group_30` and `OnSpellStartPacket`). | `castItem, caster, spellId, castCount, castFlags u16(0x2), castTime, targets` | Blocking | Reorder the header, widen the flags to u32, and use flag 0 (0x2 means "has trajectory" in 3.3.5a). Add the optional blocks as needed (ammo for Auto Shot and wands, runes for Death Knights). | H |
| `SMSG_SPELL_GO` (0x132) | Header as `START`, then `serverTime u32`. Hits: `u8` count and u64 guids. Misses: `u8` count, each `u64, u8 reason` plus a `u8` when the reason is 11 (reflect). Then the targets. Then the optional power (0x800), runes (0x200000), `elevation f32, delay u32` (0x20000), ammo (0x20) and `visual u32 u32` (0x80000) blocks. **If `targetFlags & 0x40`, a `u8` count follows**, then point targets if `& 0x80000` (`OnSpellGo`). | `castFlags u16(0x100)` before the time, castCount missing, and no u8 for destination targets. | Blocking | Reorder, use u32 flags, and append `u8 0` for destination targets. 0x100 is harmless. | H |
| `SMSG_CAST_FAILED` (0x130, our `SMSG_CAST_RESULT`) | `castCount u8, spellId u32, reason u8`, then up to two optional u32 (`Packet_SMSG_CAST_FAILED`). There is no success packet. | `spellId, reason, castCount[, extra]` | Blocking | Reorder. Our optional extras already fit (the reagent, focus and totem ids, and the two equipped-item fields). | H |
| `SpellCastResult` values | The 3.3.5a enum in `Magic/Types.h`: for example `NOT_READY` 67, `INTERRUPTED` 40, `REAGENTS` 100, `OUT_OF_RANGE` 97, `NO_POWER` 85, `UNKNOWN` 187, `AFFECTING_COMBAT` 1, `BAD_TARGETS` 12, `LINE_OF_SIGHT` 47. | 2.4.3's values. All 78 of ours differ. `trainingPoints` and `tooManySkills` do not exist in 3.3.5a. | Wrong error message for every failure. Codes 52 to 54 also cancel auto-repeat on the client. | Add a third value column (`isWotlk ? …`) taken from `Magic/Types.h`. | H |
| `SMSG_SPELL_FAILURE` (0x133) | `caster pg, castCount u8, spellId u32, reason u8` (`Packet_SMSG_SPELL_FAILURE`). | `caster pg, spellId, reason` | Interrupted casts are not cleared, and the spell id is read as garbage. | Add castCount. | H |
| `SMSG_SPELL_FAILED_OTHER` (0x2A6) | The same body, sent to observers (`Packet_SMSG_SPELL_FAILED_OTHER`). | Opcode missing | Others' cast bars freeze until the next update. | Send it next to `SPELL_FAILURE`. | H |
| `SMSG_PET_CAST_FAILED` (0x138) | `castCount u8, spellId u32, reason u8[, u32, u32]`. The pet comes from the player's charm or summon field (`Packet_SMSG_PET_CAST_FAILED`). | The 2.4.3 layout: spell, reason (castCount dropped). | Pet errors are lost. | Reorder. | H |
| `SMSG_SPELL_DELAYED` | `pg, delay i32` | Same | OK | None | H |
| `MSG_CHANNEL_START` / `UPDATE` | `pg caster, spell, ms` / `pg, ms` (the handler is declared but missing from the decomp copy, so this comes from TrinityCore). | Same | OK | None | L |
| `SMSG_UNIT_SPELLCAST_START`, `SMSG_RESUME_CAST_BAR` (0x14D), `SMSG_NOTIFY_DEST_LOC_SPELL_CAST` (0x48E), `SMSG_SPELL_UPDATE_CHAIN_TARGETS` (0x330), `SMSG_SET_PROJECTILE_POSITION` (0x4BF), `CMSG_UPDATE_PROJECTILE_POSITION` (0x4BE) | Exist in 3.3.5a (`Spell_C.cpp`). | None | Missing feature, optional. The projectile pair is needed for vehicle and trajectory spells. | Later, with vehicles. | M |
| Spell.dbc columns needed here | `AttributesEx5..7` (columns 9 to 11), two shapeshift words each, `RuneCostID` 226, `SpellMissileID` 227, `PowerDisplayID` 228, `SpellDifficultyID` 233 (offsets in `SpellRec.h`, with strings 17 columns wide). | Not loaded | `castFlags & 2` and the rune checks need them. | Add them to the `tbcspells.d` wotlk map. | H |

## 2. Auras (design: we have none)

| Packet / rule | 3.3.5a (source) | Ours | Impact | Fix | Conf |
|---|---|---|---|---|---|
| `SMSG_AURA_UPDATE` (0x496), `SMSG_AURA_UPDATE_ALL` (0x495) | `packedGuid unit`, then until the end of the packet: `slot u8, spellId u32`. When the spell id is not 0: `flags u8, level u8, stackCount u8`; `packedGuid caster` unless `flags & 0x08`; `maxDuration i32, remaining i32` if `flags & 0x20`. `_ALL` clears every slot first. A spell id of 0 removes the slot (`Unit_C.cpp:Packet_AuraUpdate`, `OnAuraUpdate`, `AuraData::Unpack`). | Not sent. The aura fields were removed (`auras.d` `clearSlot` and `setSlot` return). | Blocking display: no buff or debuff icons, aura tooltips, combat-log "gains" and "fades" lines, or client-side aura effects (`AddAuraEffect` feeds `m_auraEffectMask`, which the client uses for usability and power-regen checks). | See the design below. | H |
| Aura flags | `& 0x07` is the effect mask: **if it is 0, the client ignores the aura**. `0x08` means the caster is the unit itself, so no guid is sent. `0x10` is positive, `0x20` means durations follow, and `0x80` (`flags >> 7`) is harmful (`OnAuraUpdate`, `OnAuraAdded`). | none | | Always set the bits of the effects the aura has. | H (0x10 is M) |
| Slots | Slots are 0 to 254, and the client grows its array on demand (`AddAuraSlot`). There is no fixed buff/debuff split. | `maxAuras` 56 with a positive/negative split | Fine as it is. | It can stay. | H |
| `SMSG_UPDATE_AURA_DURATION` (0x137) | 0x137 is `SMSG_EQUIPMENT_SET_SAVED` (`id i32, packedGuid`, `EquipmentManager.cpp`). | `sendDuration` sends it on every aura application and refresh. | A wrong packet: it fires the equipment-set "saved" handler with garbage. | Under `isWotlk`, send `SMSG_AURA_UPDATE` for the slot instead, and remove the opcode from the 3.3.5a enum. | H |
| `CMSG_CANCEL_AURA` | `spellId u32` | Same | OK | None | H |

Design. Give `AuraSet` a 3.3.5a "visible slot" writer.

- On apply, refresh, stack change or charge change, send `AURA_UPDATE` with one entry to the unit's watchers and
  to the unit itself.
- On removal, send the slot with spell id 0.
- When a unit becomes visible to a player, send it `AURA_UPDATE_ALL`. This belongs in the same place that builds
  the create block.
- `level` is the caster's level.
- `stackCount` is the charges when the aura has charges, otherwise the stack.
- Durations are in milliseconds. Leave `0x20` off for auras that last until cancelled.
- Which auras to send: every non-passive one, plus passive ones with an area effect or an
  `ABILITY_IGNORE_AURASTATE` effect (the client checks those for usability).
- The UI shows harmful auras through `0x80` and helpful ones through `0x10`. Set exactly one of the two.
- `combat/unit.d:190` replicates aura presence from `UNIT_FIELD_AURA` and needs a list-based check in the 3.3.5a
  build. It is already gated, so this is a check only.

## 3. Cooldowns

| Packet / rule | 3.3.5a (source) | Ours | Impact | Fix | Conf |
|---|---|---|---|---|---|
| `SMSG_SPELL_COOLDOWN` (0x134) | `guid u64, flags u8` (1: start the global cooldown; 2: ignore cooldowns that wait for an event), then `{spellId u32, ms u32}` until the end. `ms` 0 means "use the spell's own time with modifiers" (`Packet_SMSG_SPELL_COOLDOWN`). The guid must be the player or the pet. | The 2.4.3 layout, the same | OK | None | H |
| `SMSG_COOLDOWN_EVENT`, `SMSG_CLEAR_COOLDOWN` | `spellId u32, guid u64` (`Packet_Group_31`) | Same | OK | None | H |
| `SMSG_MODIFY_COOLDOWN` (0x491) | `spellId, guid, delay i32` | Missing | Missing feature (talents that shorten cooldowns at runtime) | Optional | H |
| `SMSG_ITEM_COOLDOWN` | `itemGuid u64, spellId u32` | Same | OK | None | H |
| `SMSG_COOLDOWN_CHEAT` (0x1E1) | `guid u64` clears every cooldown | Missing | Missing: the GM `.cooldown` command does not refresh the client. | Optional | H |
| Cooldowns at login | See `SMSG_INITIAL_SPELLS` in section 7: u32 spell id, then `itemId u16, category u16, spellMs u32, catMs u32` (bit 31 of `catMs` means "on hold"). | u16 spell id | Blocking (misaligned) | As in section 7 | H |

## 4. Combat log and melee

| Packet / rule | 3.3.5a (source) | Ours | Impact | Fix | Conf |
|---|---|---|---|---|---|
| `SMSG_ATTACKERSTATEUPDATE` (0x14A) | `hitInfo u32, attacker pg, target pg, damage u32, overkill u32, count u8`, then `count × {schoolMask u32, f32, u32}`. Then `count × absorbed u32` **only if `hitInfo & 0x60`**, and `count × resisted u32` **only if `& 0x180`**. Then `victimState u8, u32, meleeSpellId u32`; `blocked u32` if `& 0x2000`; `rage u32` if `& 0x800000`; a debug block if `& 0x1` (`UnitCombat_C.cpp:ATTACKROUNDINFO::Unpack`). | The 2.4.3 layout: no overkill, absorb and resist always written, `victimState u32`, blocked always written. | Wrong melee damage, school and outcome on screen. | Add a 3.3.5a builder. | H |
| hitInfo bits | 3.3.5a: offhand 0x4, miss 0x10, full/partial absorb 0x20/0x40, full/partial resist 0x80/0x100, **crit 0x200**, block 0x2000, **glancing 0x10000, crushing 0x20000**, rage gained 0x800000 (`UnitCombatLog_C.cpp:UnitCombatLog` and `Unpack`). | `HitInfo`: crit 0x80, block 0x800, glancing 0x4000, crushing 0x8000, noAction 0x10000, resist 0x40 | Crits show as full resists, `noAction` shows as glancing. | Use per-version values. | H |
| `SMSG_SPELLNONMELEEDAMAGELOG` (0x250) | `target pg, caster pg, spell, damage, overkill u32, school u8 (mask), absorbed, resisted, periodic u8, u8, blocked, hitInfo u32 (crit 0x2, split 0x8, reflected source 0x10), debug u8` (`HandleSpellNonMeleeDamageLog`) | No overkill | Every field after `damage` is shifted by 4 bytes. | Insert overkill. | H |
| `SMSG_SPELLHEALLOG` (0x150) | `target pg, caster pg, spell, amount, overheal u32, absorbed u32, crit u8, u8` (`HandleSpellHealLog`) | `amount, crit, 0` | Wrong heal and crit numbers. | Add overheal and absorbed. | H |
| `SMSG_PERIODICAURALOG` (0x24E) | `target pg, caster pg, spell, count`, then per entry `auraType u32`. For aura 3 and 89: `damage, overkill, schoolMask, absorbed, resisted, crit u8`. For 8 and 20: `amount, overheal, absorbed, crit u8`. For 21 and 24: `power, amount`. For 64: `power, amount, f32` (`HandlePeriodicAuraLog`). | Damage: `amount, school, absorbed, 0`. Heal: `amount`. | Wrong damage-over-time and heal-over-time numbers. | Add the fields. | H |
| `SMSG_SPELLDAMAGESHIELD` (0x24F) | `u64 (shield owner), u64 (hurt unit), spell, damage, overkill u32, schoolMask` (`Player_C.cpp`) | No overkill | The school is read from the overkill position. | Insert overkill. | H |
| `SMSG_SPELLENERGIZELOG`, `SPELLLOGMISS`, `SPELLLOGEXECUTE`, `SPELLINSTAKILLLOG` (`caster u64, target u64, spell`), `SPELLDISPELLOG` (`pg, pg, spell, u8, count, {spell, u8}`), `PARTYKILLLOG`, `ENVIRONMENTAL_DAMAGE_LOG` (`u64, u8, u32×3`), `ATTACK_START` (`u64, u64`), `ATTACK_STOP` (`pg, pg, u32`), `AI_REACTION` | As read in `UnitCombatLog_C.cpp`, `Player_C.cpp` and `UnitCombat_C.cpp` | Same as our 2.4.3 layouts | OK | None | H |
| `SMSG_SPELLORDAMAGE_IMMUNE` (0x263), `SMSG_PROCRESIST` (0x260), `SMSG_DISPEL_FAILED`, `SMSG_SPELLSTEALLOG`, `SMSG_SPELLBREAKLOG` (0x14F), `SMSG_RESISTLOG` | Handlers exist (for example `IMMUNE`: `caster u64, target u64, spell, u8`). | Not sent | Missing combat-log lines. Optional. | Later | H |

## 5. Pets and stables

| Packet / rule | 3.3.5a (source) | Ours | Impact | Fix | Conf |
|---|---|---|---|---|---|
| `SMSG_PET_SPELLS` (0x179) | `pet u64`, and if it is not 0: `family u16, expiration u32, mode u32 (react u8 \| command u8<<8 \| flags u16<<16)`, then `10 × u32` actions, `u8` count with `u32` spells, `u8` count with `{spellId u32, category u16, ms u32, catMs u32 (bit31 means on hold)}` (`PetInfo.cpp:Packet_SMSG_PET_SPELLS`). | `guid, u32 0, react, command, u16 0`: 2 bytes short (no family). Cooldowns use a `u16` spell id. | Blocking: the pet bar is garbage. | Add a 3.3.5a header and u32 cooldown spell ids. | H |
| `MSG_LIST_STABLED_PETS` (0x26F) | `npc u64, numPets u8, numSlots u8`, then `{number u32, entry u32, level u32, name cstr, state u8}`. When `state & 2` is not set, the entry is the current pet (`StableInfo.cpp`). | Also writes `loyalty u32` | The stable list is misaligned after the first pet. | Drop loyalty for 3.3.5a, and send state 1 (active) or 2 (stabled). | H (L for `level u32`) |
| `SMSG_STABLE_RESULT` | Results 1, 8, 9, 10, 11 and 12 (`StableInfo.cpp`) | Same codes | OK, but check the values against ours. | | M |
| `CMSG_PET_ACTION`, `PET_SET_ACTION`, `PET_SPELL_AUTOCAST`, `PET_CANCEL_AURA`, `PET_STOP_ATTACK`, `PET_ABANDON`, `PET_RENAME` | Unchanged: `guid, u32, u64` and so on (`PetInfo.cpp`, `SpellBookFrame_Scripts.cpp`) | Same | OK | None | H |
| Pet talents | `SMSG_TALENTS_INFO` with `isPet` set to 1: `points u32, count u8, {talentId u32, rank u8}` (`TalentInfo.cpp:ReadPetTalents`). `CMSG_PET_LEARN_TALENT` (0x47A) is `petGuid, talentId, rank`. Also `CMSG_LEARN_PREVIEW_TALENTS_PET` (0x4C2) and `CMSG_PET_UNLEARN_TALENTS` (0x47B). | None | Missing feature | Add the opcodes and the talent data. | H |
| `SMSG_PET_LEARNED_SPELL` (0x499), `SMSG_PET_UNLEARNED_SPELL` (0x49A) | `spellId u32` gives the "Your pet has learned…" message (`PetInfo.cpp:Packet_Group_7`). | None | Missing message | Add | H |
| `SMSG_PET_GUIDS` (0x4AA), `SMSG_PET_UPDATE_COMBO_POINTS` (0x492) | `count u32, u64[]`; `pet pg, target pg, points u8` | None | Missing. `PET_GUIDS` is needed once a player has more than one pet. | Add | H |
| Training points, loyalty, `CMSG_PET_UNLEARN` | Gone in 3.3.5a. `SMSG_PET_UNLEARN_CONFIRM` is deprecated. | Training points are already gated. Loyalty is still sent in the stable list. | | Gate loyalty. | M |

## 6. Talents and dual spec

| Packet / rule | 3.3.5a (source) | Ours | Impact | Fix | Conf |
|---|---|---|---|---|---|
| `SMSG_TALENTS_INFO` (0x4C0) | `isPet u8`, then for a player: `unspent u32, specCount u8, activeSpec u8`, then per spec `{count u8, {talentId u32, rank u8}, glyphCount u8, glyph u16 ×n}` (`Player_C.cpp:Packet_SMSG_TALENTS_INFO`, `TalentInfo.cpp:ReadTalentGroups`). | None. Points go only to `PLAYER_CHARACTER_POINTS1`. | **Blocking for talents.** The client's talent ranks come only from this packet. Without it every talent looks unlearned, and `LearnTalent` sends `rank + 1` from -1, which is rank 0. | Send it at login, after learning, after a reset and on spec change. | H |
| `CMSG_LEARN_TALENT` (0x251) | `talentId u32, rank u32` (0-based) | Same | OK, once item 8 is done. | None | H |
| `CMSG_LEARN_PREVIEW_TALENTS` (0x4C1) | `count u32, {talentId u32, rank u32}` (`TalentInfo_Scripts.cpp`) | None | The client can be set to "preview talent changes" mode, and in that mode nothing is learned. | Add | H |
| `MSG_TALENT_WIPE_CONFIRM` | `guid u64, cost u32` | Same | OK, but resend `TALENTS_INFO` afterwards. | | H |
| Dual spec | 3.3.5a: up to 2 groups. The client reads 2 (`ReadTalentGroups(…, 2, …)`). There is no switch opcode: spells 63644 and 63645 use effect 162 to select the spec, and the dual-spec purchase uses effect 161. `SMSG_ACTION_BUTTONS` mode 1 restores the bars on a switch. Glyphs are per spec. | None | Missing feature | Plan it with glyphs. Store talents per spec in the database. | M |

## 7. Spellbook and action buttons

| Packet / rule | 3.3.5a (source) | Ours | Impact | Fix | Conf |
|---|---|---|---|---|---|
| `SMSG_INITIAL_SPELLS` (0x12A) | `u8`, `count u16`, `{spellId u32, slot u16}`, `count u16`, `{spellId u32, itemId u16, category u16, spellMs u32, catMs u32}` (`Player_C.cpp:Packet_SMSG_INITIAL_SPELLS`) | u16 spell and u16 slot. The cooldown spell id is u16. | Blocking: the spellbook is misaligned. Spell ids above 65535 cannot be sent at all. | Use u32 in the 3.3.5a build. | H |
| `SMSG_LEARNED_SPELL` (0x12B) | `spellId u32, slot u16` | `u32` | Minor: the client reads 2 bytes past the end. | Add `u16 0`. | H |
| `SMSG_REMOVED_SPELL` (0x203) | `spellId u32` | `u16` | Unlearned spells stay in the book. | Use u32. | H |
| `SMSG_SUPERCEDED_SPELL` (0x12C) | `old u32, new u32` | `u16, u16` | Trainer rank-ups corrupt the book and the bars. | Use u32. | H |
| `SMSG_ACTION_BUTTONS` (0x129) | `mode u8` (0: store, 1: apply, 2: mark pending), then `144 × u32` (`Packet_SMSG_ACTION_BUTTONS`). Apply only buttons whose spell is known or whose type nibble is not 0. | `132 × u32`, no mode byte | The bars are not applied at login. | Send `u8 1` and 144 buttons. Raise `maxActionButtons` to 144 for 3.3.5a. | H |
| `CMSG_SET_ACTION_BUTTON` | `slot u8, action u32` (`ActionBarFrame.cpp:SlotChanged`) | Same, but `button < 132` | Buttons 132 to 143 are dropped. | As above | H |

## 8. Totems

| Packet / rule | 3.3.5a (source) | Ours | Impact | Fix | Conf |
|---|---|---|---|---|---|
| `SMSG_TOTEM_CREATED` (0x413) | `slot u8, guid u64, duration u32, spellId u32` (`GameUI.cpp:MessageHandler`) | None | The totem timers are missing, and right-clicking a totem (which needs `m_totems[slot].guid`) does nothing. | Send it when a totem is summoned, and again with guid 0 on unsummon. | H |
| `CMSG_TOTEM_DESTROYED` (0x414) | `slot u8` (`GameUI.cpp`) | `ClientByte` | OK. The slot order is fire, earth, water, air, taken from `SummonProperties.Slot` minus 1. Check that ours matches. | | M |

## 9. Death Knight: runes and runic power

| Packet / rule | 3.3.5a (source) | Ours | Impact | Fix | Conf |
|---|---|---|---|---|---|
| Power types | 7 powers: 5 is runes, 6 is runic power. Runic power is stored ×10 and decays at 12.5 per second out of combat, which the client predicts (`Unit.cpp:GetPowerRegenBase`). | `Power` stops at happiness (0 to 4). | Missing feature | Add the runes and runic power powers, and `UNIT_FIELD_POWER7` and `MAXPOWER7`. | H |
| `SMSG_RESYNC_RUNES` (0x487) | `count u32`, then `{type u8, cooldown u8}` for each rune. The cooldown is the recharge progress scaled to 0..255 (`RuneInfo.cpp:ResyncRunes`). The default runes are B, B, U, U, F, F (types 0, 0, 1, 1, 2, 2). | None | Missing | Send it at login and on death. | H |
| `SMSG_ADD_RUNE_POWER` (0x488) | `mask u32` of runes made ready (`AddRunePower`) | None | Missing | | H |
| `SMSG_CONVERT_RUNE` (0x486) | `index u8, newType u8` (types 0 to 3, where 3 is death) | None | Missing | | H |
| Rune list in `START`/`GO` | `castFlags 0x200000`: `before u8, after u8`, plus a `u8` cooldown for each rune spent. The spell's `powerType` must be 5 for the client to use it (`OnSpellStartPacket`, `OnSpellGo`, `SetPredictedRunes`). | None | Missing | Add it with the rune costs. | H |
| Rune regeneration | The client computes each rune's recharge from `PLAYER_RUNE_REGEN_1..4` (a float rate per second; the base is 0.1, which is 10 seconds) by rune type (`ComputeRuneRechargeTime`). | The field is defined but never set. | Missing | Set `0.1 × haste`. | H |
| Rune costs and runic power gain | `SpellRuneCost.dbc` (blood, unholy, frost, runicPowerGain) via `RuneCostID` (Spell.dbc column 226) | Not loaded | Missing | Load the file and the column. | H |

## 10. Power and regeneration

| Packet / rule | 3.3.5a (source) | Ours | Impact | Fix | Conf |
|---|---|---|---|---|---|
| Client-predicted regeneration | Runs only when `UNIT_FIELD_FLAGS_2 & 0x800`. Base rates per second: rage -12.5 out of combat, focus +5, energy +10, runic power -12.5 out of combat. Mana uses `UNIT_FIELD_POWER_REGEN_FLAT_MODIFIER[p]`, and inside the 5-second rule `…_INTERRUPTED_…`. `PLAYER_FIELD_BYTES2` byte 2 bit `p` turns prediction off (`Unit_C.cpp:DoPowerRegen`). | No flag or fields set | Bars jump at each server tick instead of filling smoothly. Not wrong, only coarse. | Set the flag and the regen fields, matching our server rates. Otherwise leave it off. | H |
| `SMSG_POWER_UPDATE` (0x480), `SMSG_HEALTH_UPDATE` (0x47F) | `pg, powerType u8, value u32`; `pg, health u32` (`Packet_SMSG_POWER_UPDATE`) | None | Optional. Only useful together with prediction. | Optional | H |
| Power in `GO` (`castFlags 0x800`) | `power u32` (the power left). For mana it also starts the client's 5-second-rule timer (`SetManaRegenInterrupt`). | None | Only matters with prediction. | Optional | H |

## 11. Stances and shapeshift forms

| Packet / rule | 3.3.5a (source) | Ours | Impact | Fix | Conf |
|---|---|---|---|---|---|
| Form field | `UNIT_FIELD_BYTES_2` byte 3 (`Unit_C.cpp:GetShapeshiftForm`) | `shapeshiftFormField` follows `isTbc`, so it is correct. | OK | None | H |
| Form restrictions | Spell.dbc has two words each for `Stances` and `StancesNot` (columns 12 and 13, 14 and 15). | Only the first word is loaded | Forms 33 and up are lost (some 3.3.5a forms). | Load the second words. | M |

## 12. Spell modifiers

| Packet / rule | 3.3.5a (source) | Ours | Impact | Fix | Conf |
|---|---|---|---|---|---|
| `SMSG_SET_FLAT/PCT_SPELL_MODIFIER` (0x266, 0x267) | `bit u8, op u8, value i32` (`Packet_Group_32`). The bit runs 0 to 95, matched against the spell's 96-bit `m_spellClassMask` (`Spell_C_GetSpellModifiers`). | The layout is the same, but the bits come from `itemType[i]` (`EffectItemType`), and only bits 0 to 31 are used. | Talent modifiers apply to the wrong spells, both on the server (`modifiers.d`) and in client tooltips, costs and ranges. | In the wotlk map, read `EffectSpellClassMaskA/B/C` (columns 122 to 124, 125 to 127, 128 to 130) and `SpellFamilyFlags` as 3 × u32 (columns 209 to 211). Iterate bits 0 to 95. | H |
