# A. Wire and enum values: versioned somewhere, used raw elsewhere

Scope: every `isTbc`-versioned wire value or constant, then a grep of `source/dmangos` for its 1.12 values, local
copies and comment-only names, plus opcodes that have more than one builder. The working tree was read as it is,
including the owner's uncommitted spirit-healer fix in death.d, map.d and npchandlers.d, which I take as done.
CMaNGOS-tbc sources were fetched to `scratchpad/aw/src/`, and the 2.4.3 DBCs were read from
`~/dmangos-server/data-2.4.3/dbc`.

Severity: **High** = the client misparses a packet, or a core service is broken. **Medium** = wrong behaviour or
display that players notice often. **Low** = rare, latent, or cosmetic.

---

## Findings

### 1. [Medium, sure] A pet's `SMSG_SPELL_COOLDOWN` has no 2.4.3 flags byte (two builders, only one versioned)
- `source/dmangos/protocol/pet.d:151` `petSpellCooldown` writes `guid, spell, recoveryMs`.
- Its sibling `protocol/spell.d:326` `spellCooldown` already does `static if (isTbc) w.put(ubyte(0)); // 2.4.3: flags`.
- Caller: `world/creatures/petai.d:288`. It runs on every pet cast that has a recovery time.
- 2.4.3 layout: u64 guid, **u8 flags**, then u32 spell and u32 ms. Sources: CMaNGOS-tbc `Creature.cpp:3333`
  (`uint8(SPELL_COOLDOWN_FLAG_INCLUDE_GCD)`) and `Pet.cpp:1605`; also docs/tbc-survey/2-spells.md B1, which names
  both builders. Only the player one was fixed.
- Impact: the 2.4.3 client takes the spell id's low byte as the flags. It then reads a shifted spell id and duration
  and runs one byte past the end. Pet action-bar cooldowns are wrong or garbage on every pet spell.
- Fix: in `petSpellCooldown`, add `static if (isTbc) w.put(ubyte(1));` after the guid (CMaNGOS sends
  INCLUDE_GCD here), or build it through `spellCooldown(pet, [SpellLockout(spell, ms)])` with a flags argument. The
  unittest at `petai.d:27` pins the 1.12 bytes and needs a 2.4.3 branch.

### 2. [Low–Medium, sure] `CastRefusal.badTargets = 0x0A` is a local copy of 1.12's SpellCastResult
- `source/dmangos/scripting/api.d:1704-1707`: `enum CastRefusal : ubyte { badTargets = 0x0A, }`.
- It is cast to the versioned enum at `world/spells/spellhandlers.d:2697`: `return cast(SpellCastResult) refusal;`.
- In 2.4.3, 0x0A is `SPELL_FAILED_BAD_IMPLICIT_TARGETS` and `BAD_TARGETS` is 0x0B. Our own versioned enum says
  this: `world/spells/casting.d:44-45` (`badImplicitTargets = isTbc ? 0x0A : 0x09`,
  `badTargets = isTbc ? 0x0B : 0x0A`). CMaNGOS-tbc `SpellDefines.h` agrees.
- Users: every spell script that calls `it.refuse()`: `content/hinterlands.d:226`, `worldspells.d:149`,
  `feralas.d:382`, `scourgeinvasion.d:205`, and others.
- Impact: in 2.4.3 a refused scripted cast shows the "no target" text, not "Invalid target". The cast is still
  refused, so only the text is wrong.
- Fix: `badTargets = imported!"dmangos.world.spells.casting".SpellCastResult.badTargets`. If `scripting` must not
  import the world, map the value at the cast in `spellhandlers.d:2697` instead
  (`refusal == CastRefusal.badTargets ? SpellCastResult.badTargets : ...`).

### 3. [Low, sure; 1.12 build bug found along the way] AQ20 Andorov's `npcFlagVendor = 0x80` is 2.4.3's bit
- `source/dmangos/content/ruinsofahnqiraj.d:653`: `enum : uint { npcFlagGossip = 1, npcFlagVendor = 0x80 }`, used
  at :744 `me.npcFlags(npcFlagGossip | npcFlagVendor)`.
- 0x80 is `UNIT_NPC_FLAG_VENDOR` in 2.4.3 (`NpcFlag.vendor = isTbc ? 0x80 : 0x4`, `npchandlers.d:25`). In 1.12,
  0x80 is the **innkeeper** bit (CMaNGOS-classic `NPCFlags`: VENDOR 0x4, INNKEEPER 0x80).
- Impact: in the 1.12 build, Andorov becomes an innkeeper rather than a vendor after his event, so his shop never
  opens. In 2.4.3 it is right only by chance. It is the same class of bug as the spirit healer, in the other
  direction.
- Fix: `me.npcFlags(NpcFlag.gossip | NpcFlag.vendor)` (or a versioned constant in the scripting API).

### 4. [Low, sure that it is open] Locked loot items are sent as `LootSlotType.view` (1): 1.12's LOCKED, not 2.4.3's
- `source/dmangos/world/character/loot.d:201-208`: `normal 0, view 1, master 2, reqs 3, none 4`. This has no
  `isTbc`. `slotTypeFor` (`loot.d:323-373`) returns `view` for blocked items and items under a roll, and
  `contentFor` (`loot.d:1088-1097`) puts it on the wire.
- 2.4.3: CMaNGOS-tbc `LootMgr.h` has `LOOT_SLOT_LOCKED = LOOT_SLOT_REQS` (3); CMaNGOS-classic has
  `= LOOT_SLOT_VIEW` (1). The value 4 is OWNER in 2.4.3, but `none` is filtered before the wire, so 4 is safe.
- Impact: in 2.4.3 the loot window shows a locked or rolling item as "view only" and not with the lock marker.
  Clicks do nothing either way, so this is display only. This is docs/tbc-survey/2-spells.md K2, still open.
- Fix: add a `locked = isTbc ? 3 : 1` member and return it where `slotTypeFor` returns `view` for `blocked`.

### 5. [Low, sure that it is open] `SMSG_ITEM_PUSH_RESULT` has no 2.4.3 trailing inventory count
- `source/dmangos/protocol/item.d:197` `ServerItemPushResult` ends at `count`. It is sent from
  `itemhandlers.d:107` and `loothandlers.d:890` on every item gained.
- 2.4.3: CMaNGOS-tbc `Player.cpp:12317` and OregonCore `Player.cpp:12099` add `uint32 GetItemCount(entry)` last.
  The second builder, `debugItemPushResult` (`item.d:261`), says it is "laid out as 2.4.3", but it is a GM tool
  and not the real layout either.
- Impact: the client reads 4 bytes past the end on every loot or quest item, so the "x/y" item counter is wrong.
  This is docs/tbc-survey/3-npc-items.md C7, still open.
- Fix: add `static if (isTbc) uint totalCount;` and fill it at both call sites.

### 6. [Low, latent] `knowsNode`/`learnNode` cap node ids at 1.12's mask size: `8 * 32`
- `source/dmangos/world/character/taxi.d:37` and `:45`: `if (id == 0 || id > 8 * 32) return false;`.
- The mask is `uint[taxiMaskSize]`, which is 16 words (512 nodes) in 2.4.3 (`core/defines.d:122`).
- The highest node id in today's 2.4.3 `TaxiNodes.dbc` is 220 (I checked the DBC), so nothing breaks now. This is a
  local copy of the 1.12 constant, and it would silently refuse any node above 256.
- Fix: `id > taxiMaskSize * 32`.

### 7. [Low, cosmetic] The 1.12 example config pins `max_player_level: 60` and the 1.12 builds
- `config/worldserver.example.json:10-11,64` and `config/authserver.example.json:6`. These override the versioned
  defaults (`core/config.d:66,229`) if they are copied for a 2.4.3 realm. `tools/setup-local.sh:51` copies this
  file. The 2.4.3 harness (`tools/harness/tbc-login.sh:29`) writes its own config without these keys, so it is not
  affected.
- Fix: drop these keys from the example, or add a 2.4.3 example.

### 8. [Info] Smaller items, no player impact
- `world/spells/aurahandlers.d:503`: `enum uint unitFlagMount = 0x08000000;` is a local copy inside a TBC-only
  block, and its value is right. `UnitFlags` (`core/defines.d:156`) names the same bit only as `aurasVisible`.
  Suggest adding `UnitFlags.mount` so the bit has one versioned name.
- `gm/help.d:147` `.dismount` sets `UNIT_FIELD_MOUNTDISPLAYID` to 0 without clearing 2.4.3's `UNIT_FLAG_MOUNT`.
  This is GM-only; the aura stays in 1.12 as well.
- Tests that hard-code 1.12 NPC bits: `death.d:990` (`0x20u`), `guildhandlers.d:1081` (`0x200 | 0x400`),
  `core/context.d:3200` (`4 | 4096`), `dbscripts.d:2965` (`0x80`). The `-version=ClientTbc` build does not run
  unittests (check.sh:74 is `-o-`), so nothing fails today. They would mislead if 2.4.3 unittests were ever run.
  No production code relies on these values.
- `questhandlers.d:650,870,882,900` pass `0x2` to `giverNear`, and `npchandlers.d:263` declares
  `enum uint gossipFlag = 0x1`. These are raw literals, but gossip (0x1) and questGiver (0x2) are the same in both
  versions. For consistency, use `NpcFlag.questGiver` and `NpcFlag.gossip`.

---

## Checked and fine (no 1.12 literal or local copy in production code)
- **NpcFlag**: every `UNIT_NPC_FLAGS` read and write. Content scripts use only gossip (1) and questGiver (2), apart
  from finding 3. `dbscripts` `modifyNpcFlags` and `gossip_menu_option.npc_option_npcflag` take DB values, which
  are 2.4.3's in TBC-DB. `offersOption` uses `NpcFlag`. The spirit healer fix is in the tree.
- **SpellCastResult**: no `cast(SpellCastResult)` other than finding 2, and no raw codes. All four result builders
  in `protocol/spell.d` take the enum. The pet path (`petCastFailed`) is versioned. No ordering comparisons.
- **ChatType / ChatTag**: the only cast is the client's CMSG read (`queries.d:223`). Every `SMSG_MESSAGECHAT` is
  built in `protocol/chat.d` from the enum. `chatTag` returns the enum. No raw 3.
- **DialogStatus**: one builder (`protocol/quest.d:20`, a u8 in 2.4.3). `dialogStatus` uses only enum members, and
  the `>` order still holds with 2.4.3's values (6 < 7 < 8).
- **CharacterResponse / CharNameResult**: charscreen.d uses only enum members, and the rename success maps to 0
  under `isTbc`. No raw codes in `protocol/charscreen.d`.
- **PartyResult**: only the enum is used (`groupservice.d`, `grouphandlers.d`).
- **GroupUpdate**: one builder per opcode (`protocol/group.d`). The mask, status word and aura-mask widths are
  versioned. No raw 0x400 or 0x1FF800.
- **TargetFlags/TargetMask**: read and written only through `SpellTargets` (`casting.d:224-275`). The only
  `cast(ushort) TargetFlags` uses are in unittests and tests/.
- **Inventory slots**: no raw 63/69/81/97 in production. Bank-bag buying is bounded by `bankBagSlotEnd -
  bankBagSlotStart`. Buyback fields are indexed from `buybackSlotStart`. The TBC field table has 56/14/64 bank,
  bank-bag and keyring guids (`updatefields.d:398-404`). The keyring size is versioned.
- **Enchantment slots**: every `ITEM_FIELD_ENCHANTMENT` index goes through `fieldsPerSlot` or the enum.
  `visibleEnchantments` is derived from the field table (11 in 2.4.3). Storage uses `enchantmentSlots * 3`.
  `property0 = 8` matches CMaNGOS-tbc (`PROP_ENCHANTMENT_SLOT_2`). Mail and auction write 6×3 under `isTbc`.
- **Bag families**: everything goes through `inBagFamily`. `tradehandlers.d:363 bagFamily == 0` works in both
  versions. Gem, mining and leatherworking bags are under `isTbc`.
- **Aura slots and flags**: `maxAuras` and `maxPositiveAuras` are used everywhere. The flags are 8-bit with the
  CMaNGOS-tbc bits (`SpellAuraDefines.h`: effects 1/2/4, NOT_CASTER 0x08, CANCELABLE 0x10). No 48, 32 or 16
  literal for aura slots.
- **Quest log**: every access goes through `questLogField` / `questLogStride` / `questCounterBits` /
  `maxQuestLogSize`, including `gm/quest.d:311`.
- **Bytes fields**: the form and vis flags go through `shapeshiftFormField/Byte` and `visFlagsByte`. Byte 0
  (stand) and byte 1 (loyalty) are the same in both versions. BYTES_2 byte 1 is 0x10 (creature), 0x28 (player and
  guardian) or `petByte2Flags`; all match 2.4.3's debuff limit.
- **aurasVisible**: set only under `!isTbc` (`auras.d:572`).
- **HighGuid.moTransport**: all uses go through the enum. No raw 0x8000 guid.
- **MovementFlags**: no raw movement-flag hex outside movement.d in production. The one copy is
  `moveorders.d:549` in a unittest (0x10000000, the same in both versions).
- **MoveType / speeds**: arrays are sized `MoveType.max + 1`, and the create block uses `createBlockSpeedOrder`.
- **reputationListSize, maxActionButtons, numMessageTypes, taxiMaskSize**: no raw 64/128/120/0x33C, apart from
  finding 6.
- **Update-field indices**: no numeric field indices outside updatefields.d. The GM `.modify` commands take field
  names.
- **School**: every damage line goes through `schoolOnWire` (combat.d:31,95,139 and spell.d:145). Spell.dbc's
  SchoolMask is converted in `tbcspells.d`.
- **Weather**: one builder (`protocol/worldstate.d:69`), versioned.
- **Auctions**: lengths and deposit go through `minAuctionTime` / `auctionLengths`.
- **maxPlayerLevel**: every runtime use reads `env.settings.maxPlayerLevel`. The raw `level >= 60` / `< 60` in
  honor.d and experience.d are game rules (rules slice), not this value.
- **GuildRight.all**: used only through the enum.
- **Opcodes with more than one builder**: SMSG_SPELL_COOLDOWN (finding 1) and SMSG_ITEM_PUSH_RESULT (finding 5)
  differ. The rest are a struct plus a function that are both versioned, or one function with `static if` branches:
  SMSG_LOG_XPGAIN, SMSG_TRANSFER_ABORTED/PENDING, SMSG_INITIALIZE_FACTIONS, SMSG_GROUP_*, SMSG_LOOT_RESPONSE,
  SMSG_PET_NAME_*, SMSG_MONSTER_MOVE, SMSG_FRIEND_LIST, MSG_INSPECT_HONOR_STATS and SMSG_BATTLEFIELD_STATUS. The
  unversioned `ServerTransferAborted` struct (`teleport.d:50`) is never sent.
