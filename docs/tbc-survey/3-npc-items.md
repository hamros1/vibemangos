# 2.4.3 survey, slice 3: NPCs, quests, items, economy on the wire

Repo state read: HEAD `0685cc0f` (2026-12-02). References downloaded to
`scratchpad/tbc3/{tbc,classic,oregon}/` (CMaNGOS-tbc master, CMaNGOS-classic master, OregonCore master).
Unless a line says otherwise, the "2.4.3" layout is CMaNGOS-tbc and OregonCore agrees with it.

Impact key: **crash/disconnect**, **broken** (the feature doesn't work: misparsed packet or wrong rule),
**wrong display**, **feature missing**, **harmless**.

---

## A. Queries

### A1. SMSG_CREATURE_QUERY_RESPONSE: 1.12 layout
- **Ours:** `world/session/queries.d:141-164` (`creatureQueryResponse`) writes name, 3 empty names, subName, typeFlags,
  type, family, rank, 0, petSpellDataId, **one** model id, **uint16 civilian**.
- **2.4.3:** CMaNGOS-tbc `QueryHandler.cpp HandleCreatureQueryOpcode`: name, 3×"", subName, **IconName (cstring, new
  2.3.0)**, typeFlags, type, family, rank, uint32 0, petSpellDataId, **DisplayId[4]**, **float HealthMultiplier, float
  PowerMultiplier, uint8 RacialLeader**. There's no civilian field.
- **Impact:** wrong display. Everything after subName is one byte off, because the missing IconName is read out of
  typeFlags, so the type, family, rank, models and the elite dragon come out wrong. TBC-DB has `IconName`
  (`creature_template`, tbc only), and our creature loader reads it as `0` for Civilian.
- **Size:** S (the loader already reads DisplayId1..4 into `modelIds`. It also needs IconName,
  HealthMultiplier, PowerMultiplier and RacialLeader).

### A2. SMSG_GAMEOBJECT_QUERY_RESPONSE: 1.12 layout
- **Ours:** `queries.d:167-183`: entry, type, displayId, name, 3×"", IconName `""`, data[24].
- **2.4.3:** CMaNGOS-tbc `HandleGameObjectQueryOpcode`: … IconName, **OpeningText (cstring, 2.0.3)**, **ClosingText
  (cstring)**, data[24], **float size**. OregonCore agrees.
- **Impact:** broken / wrong display. The client reads the first two data words as strings, so every object's data
  is shifted (lock ids, page texts, chest loot, quest flags, chair heights, door states) and its size is garbage.
- **Size:** S (`IconName`, `OpeningText` and `ClosingText` are in TBC-DB `gameobject_template`. The template already has `size`).
- **Doc:** docs/VERSIONS.md's table lists only `OpeningText` and `ClosingText` as tbc-only in `gameobject_template`.
  `IconName` is tbc-only too (classic's schema has no such column).

### A3. SMSG_NAME_QUERY_RESPONSE: trailing declined-names byte missing
- **Ours:** `protocol/query.d:22` `ServerNameQueryResponse`: guid, name, realm cstring, race, gender, class (uint32 each).
- **2.4.3:** CMaNGOS-tbc `QueryHandler.cpp SendNameQueryResponse` (OregonCore `SendNameQueryOpcode` agrees): the
  same fields, then **uint8 hasDeclined** (0), and when it is 1, five declined-name cstrings.
- **Impact:** harmless to wrong display. The client reads one byte past the end. Chat names work in the live
  test, so the read seems to be tolerated, but appending the 0 is the fix.
- **Size:** S.

### A4. SMSG_QUERY_TIME_RESPONSE: daily reset missing
- **Ours:** `protocol/query.d:70`: uint32 unix time.
- **2.4.3:** CMaNGOS-tbc `SendQueryTimeResponse`: unix time, then **uint32 seconds until the next daily quest reset**.
- **Impact:** wrong display (the quest log's daily-reset timer). **Size:** S (a constant until dailies exist).

### A5. SMSG_PET_NAME_QUERY_RESPONSE: declined byte; name empty if default
- **Ours:** `protocol/pet.d:55`: number, name, timestamp.
- **2.4.3:** CMaNGOS-tbc `PetHandler.cpp SendPetNameQuery`: number, name (**empty when it equals the creature's own
  name**), timestamp, then **uint8 declined (0 or 1 + 5 strings)**. The "no pet" case (number, 0, 0u, 0) is unchanged.
- **Impact:** harmless to wrong display. **Size:** S.

### A6. SMSG_ITEM_QUERY_SINGLE_RESPONSE: done, two small differences
- **Ours:** `queries.d:16-133`. The 2.4.3 fields are present, sent as zeros.
- **Differences from CMaNGOS-tbc `HandleItemQuerySingleOpcode`:**
  - TBC sends the real **SubClass for consumables** (2.x knows potion, elixir, flask, food, bandage and so on).
    Ours forces 0 (classic's rule), which loses the client's consumable category.
  - TBC sends RequiredReputationRank unconditionally. Ours zeroes it without a faction, which is harmless.
  - RandomSuffix, TotemCategory, Socket[3]{color, content}, socketBonus, GemProperties, RequiredDisenchantSkill,
    ArmorDamageModifier and Duration are hard-coded to 0/-1. The loader has to read them from TBC-DB
    `item_template` (columns listed in G1).
- **Impact:** wrong display (tooltips show no sockets, gem colours or durations). **Size:** S for the
  subclass, M for loading the columns.

### A7. Checked identical (queries)
SMSG_NPC_TEXT_UPDATE (`ServerNpcTextUpdate`, identical in both cores, and TBC-DB `npc_text` has the same
columns), SMSG_PAGE_TEXT_QUERY_RESPONSE, SMSG_ITEM_NAME_QUERY_RESPONSE, CMSG_ITEM_NAME_QUERY (uint32 entry +
uint64 guid in **both**, so ours reading only the entry is fine), SMSG_ITEM_TEXT_QUERY_RESPONSE,
CMSG_CREATURE_QUERY/CMSG_GAMEOBJECT_QUERY (entry + guid), CMSG_NAME_QUERY, CMSG_PAGE_TEXT_QUERY,
SMSG_PLAYED_TIME (4+4 in CMaNGOS-tbc), MSG_CORPSE_QUERY (not my slice, same wire).

---

## B. NPC services

### B1. Trainers: TBC-DB lists the learned spell itself, so our loader drops almost every TBC trainer row
- **Ours:** `creatures/npcdata.d:294-315` `trainerLesson` returns `TrainerSpell.init` (the row is dropped) unless
  `effect[0] == learnSpell`, because 1.12's DB lists the *teaching* spell (classic `npc_trainer_template` (11, 797…)).
  `npchandlers.d:798-840` `sendTrainerList` also takes `triggerSpell = spell(trainerSpell.spell).triggerSpell[0]` for
  the chain and the primary-profession check.
- **2.4.3:** TBC-DB `npc_trainer_template` rows are the real spells (for example (10, 100) Charge, 772 Rend, 6673 Battle
  Shout). CMaNGOS-tbc `ObjectMgr.cpp` (around line 9596) sets `learnedSpell = {spell}` and adds the
  `EffectTriggerSpell` **only** when the spell has a LEARN_SPELL effect targeting none or the caster (profession
  "cast" spells, so `IsCastable()`). `NPCHandler.cpp SendTrainerSpellHelper` uses `learnedSpell[1] ?: learnedSpell[0]`
  for the chain and profession checks. The required spells become `!IsCastable && chain ? (prev ? prev : req) : 0` and
  `!IsCastable && chain && prev ? req : 0`, the **reverse of classic's req-first order**. `HandleTrainerBuySpellOpcode`
  casts when `IsCastable`, else `learnSpell(spellId)`.
- **Wire:** `SMSG_TRAINER_LIST` (38 bytes per spell), `CMSG_TRAINER_BUY_SPELL` and `SMSG_TRAINER_BUY_SUCCEEDED` are
  **identical**.
- **Impact:** broken (trainers show nearly empty lists). **Size:** M (versioned `trainerLesson`, learned-spell
  semantics and the chain order).

### B2. SMSG_LIST_INVENTORY: ExtendedCost per item missing; 150 items
- **Ours:** `protocol/npc.d:180` `VendorListItem` is 7 uint32. `npchandlers.d:968` caps the list at 128.
- **2.4.3:** CMaNGOS-tbc `ItemHandler.cpp SendListInventory`: 8 uint32 per item, the **ExtendedCost** last. Only
  `MAX_VENDOR_ITEMS` 150 (`Creature.h`) appears in the code; classic's is 128.
- **Impact:** broken. The client misreads every item after the first. **Size:** S for the wire. The rule is G2.

### B3. Vendor purchase rules: ExtendedCost (honor, arena points, items) not enforced
- **Ours:** `npc_vendor.ExtendedCost` is not read. Buying checks only the gold price.
- **2.4.3:** `ItemExtendedCost.dbc` (honor points, arena points, up to 5 items with counts, personal arena rating).
  CMaNGOS-tbc `Player::BuyItemFromVendor` checks and takes them, with EQUIP_ERR_NOT_ENOUGH_HONOR_POINTS (69),
  NOT_ENOUGH_ARENA_POINTS (70), VENDOR_MISSING_TURNINS (68) and PERSONAL_ARENA_RATING_TOO_LOW (80).
- **Impact:** an economy exploit and a missing feature. Honor, arena and badge gear could be bought for its gold
  price. **Size:** M (needs the honor and arena currency fields from the honor slice).

### B4. CMSG_REPAIR_ITEM: guild-bank byte
- **Ours:** `protocol/item.d:119` `ClientRepairItem` reads npc and item.
- **2.4.3:** a trailing **uint8 guildBank** (CMaNGOS-tbc `HandleRepairItemOpcode`). Ours ignores the extra byte,
  so this is safe.
- **Impact:** harmless (guild-bank repair is a missing feature). **Size:** S to read the byte. The guild bank is
  outside this slice.

### B5. Bank, binder, spirit healer, tabard: wire identical
Checked identical: SMSG_SHOW_BANK, CMSG_BANKER_ACTIVATE, CMSG_BUY_BANK_SLOT / SMSG_BUY_BANK_SLOT_RESULT (codes
unchanged), CMSG_BINDER_ACTIVATE, SMSG_BINDER_CONFIRM, SMSG_PLAYERBOUND, SMSG_BINDPOINTUPDATE,
SMSG_TRAINER_BUY_SUCCEEDED (bind, 3286), SMSG_SPIRIT_HEALER_CONFIRM, CMSG_SPIRIT_HEALER_ACTIVATE,
SMSG_AREA_SPIRIT_HEALER_TIME, MSG_TABARDVENDOR_ACTIVATE, MSG_SAVE_GUILD_EMBLEM, SMSG_GOSSIP_POI,
SMSG_GOSSIP_COMPLETE, SMSG_PLAY_SPELL_IMPACT. The bank's **slot counts** changed (C1).

### B6. Gossip (already done): menuId sent as 0
- **Ours:** `npchandlers.d:384-393, 418-427` and `gameobjecthandlers.d:620` build `ServerGossipMessage` **without
  setting `menuId`**, so 0 is sent, and the client's echoed `menuId` is ignored.
- **2.4.3:** CMaNGOS-tbc sends `mGossipMenu.GetMenuId()` and passes the echoed id to `OnGossipSelect`.
- **Impact:** harmless today, because the server tracks the menu itself. It matters once scripts key on menu id. **Size:** S.

---

## C. Inventory, items, enchantments

### C1. Player slot layout: bank 28, bank bags 7, buyback and keyring moved, keyring 32
- **Ours:** `world/core/defines.d:113-117`: bank items 39..63, bank bags 63..69, buyback 69..81, keyring 81..97
  (`playerSlots = 97`). They're used everywhere in `character/inventory.d`, store and handlers.
- **2.4.3:** CMaNGOS-tbc `Player.h` (around line 562): bank items **39..67** (28), bank bags **67..74** (7), buyback
  **74..86**, keyring **86..118** (32). `tbcUpdateFields` already has 56 + 14 + 24 + 64 field slots
  (`updatefields.d:400-403`). Field index = INV_SLOT_HEAD + 2·slot, so with classic numbers, bank slot 24 lands in a
  bank-bag field, bank bags land in bank slots, buyback lands in a bank bag, and the keyring lands in buyback.
- **Impact:** broken (the bank, buyback and keyring show the wrong items, and items may vanish or duplicate on save
  with TBC slot numbers in `character_inventory`). Buying the 7th bank bag slot is refused (`slot > 6`).
- **Size:** M (versioned constants, and audit literal 39/63/69/81/97 uses and tests).

### C2. Keyring size by level
- **Ours:** `inventory.d:61-72` `keyringSlotsAt`: 4/8/12 by level (1.11.0 notes).
- **2.4.3:** CMaNGOS-tbc `Player::GetMaxKeyringSize()` = `KEYRING_SLOT_END - KEYRING_SLOT_START` = 32 at every level.
  OregonCore does the same. (Not cross-checked against patch notes; a rule question for the owner.)
- **Impact:** wrong display / rule. **Size:** S.

### C3. BagFamily is a bit mask in 2.4.3, an enum value in 1.12
- **Ours:** `inventory.d:49-50` `bagFamilyArrows = 1 … bagFamilyKeys = 9`, compared with `==`
  (`inventory.d:248-260, 1214, 1251, 2202`). `tradehandlers.d:363` tests `bagFamily == 0`.
- **2.4.3:** `ItemPrototype.h` `BAG_FAMILY_MASK_*`: arrows 0x1, bullets 0x2, soul shards 0x4, leatherworking 0x8,
  herbs 0x20, enchanting 0x40, engineering 0x80, **keys 0x100**, gems 0x200, mining 0x400… `Item.cpp ItemCanGoIntoBag`
  tests `BagFamily & mask`, and TBC-DB `item_template.BagFamily` holds masks. 2.4.3 also uses the gem (5),
  mining (6) and leatherworking (7) container subclasses.
- **Impact:** broken (keys never go to the keyring, soul shards (4) don't fit soul bags, herbs (0x20) don't fit herb
  bags, and the new bag types accept nothing). **Size:** S to M.

### C4. Enchantment slots: 7 become 11, renumbered
- **Ours:** `character/enchantments.d:21-29` (`property0 = 3`, `enchantmentSlots = 7`), `playercreate.d:68`
  `maxEnchantmentSlot = 7`, `store.d:3101` (the enchantments column written as 21 numbers).
- **2.4.3:** `Item.h EnchantmentSlot`: perm 0, temp 1, **socket 2-4, bonus 5**, MAX_INSPECTED 6, prop 6..10, MAX 11.
  `ITEM_FIELD_ENCHANTMENT` has 33 fields (already in tbcUpdateFields). `Item::SetItemRandomProperties` puts a random
  **property** in slots 8..10 and a random **suffix** in 6..8. TBC `item_instance` holds 33 enchantment numbers.
- **Impact:** broken (random-property enchantments land in socket slots and show as gems, and the character DB
  round-trips 21 of 33). **Size:** M.

### C5. SMSG_INVENTORY_CHANGE_FAILURE: required level moved to the end
- **Ours:** `protocol/item.d:137-152`: result, **[requiredLevel if CANT_EQUIP_LEVEL_I]**, item guid, item2 guid,
  bag slot.
- **2.4.3:** CMaNGOS-tbc `Player::SendEquipError`: result, item guid, item2 guid, uint8 slot, **then** uint32
  requiredLevel for CANT_EQUIP_LEVEL_I. For EVENT_AUTOEQUIP_BIND_CONFIRM (81) it's slot 0, then uint64 0, uint32 0,
  uint64 0. OregonCore agrees (requiredLevel last, "new 2.4.0").
- **Impact:** wrong display (the "requires level" error shows a garbage level, and the wrong item is unlocked).
  **Size:** S.

### C6. InventoryResult codes 67-81 added
- **Ours:** `inventory.d` `InventoryResult` (0-66 match the CMaNGOS-tbc enum, **no renumbering**).
- **2.4.3:** adds 67 ITEM_UNIQUE_EQUIPABLE … 72 MAIL_BOUND_ITEM, 76 UNIQUE_EQUIPPABLE_SOCKETED, 77 TOO_MUCH_GOLD,
  78 NOT_DURING_ARENA_MATCH, **79 CANNOT_TRADE_THAT**, 80 rating, 81 AUTOEQUIP_BIND_CONFIRM. CMaNGOS-tbc uses 79 for
  untradeable or conjured auction items (ours `auctionhandlers.d:119-122` uses ITEM_NOT_FOUND).
- **Impact:** harmless (only the error text differs). **Size:** S.

### C7. SMSG_ITEM_PUSH_RESULT: trailing inventory count
- **Ours:** `protocol/item.d:197` `ServerItemPushResult`: … randomPropertyId, count.
- **2.4.3:** CMaNGOS-tbc `Player::SendNewItem` adds **uint32 GetItemCount(entry)** (the total in bags and bank)
  last. OregonCore agrees.
- **Impact:** wrong display (the loot/quest item counter). **Size:** S. (`debugItemPushResult`,
  `item.d:261`, claims to be "laid out as 2.4.3" but isn't the 2.4.3 layout either; it's a GM debug tool, which is harmless.)

### C8. Sockets and gems: no implementation
CMSG_SOCKET_GEMS (0x347: item guid + 3 gem guids), the socket bonus (BONUS_ENCHANTMENT_SLOT), meta-gem
activation (`ToggleMetaGemsActive`, GemProperties.dbc, SpellItemEnchantmentCondition.dbc), unique-equipped gems,
prospecting (`prospecting_loot_template`), and TotemCategory for tools. **Feature missing. Size: L.**

### C9. CMSG_CANCEL_TEMP_ENCHANTMENT (0x379)
Right-clicking the temporary-enchant buff removes it (uint32 equipment slot). **Feature missing. Size: S.**

### C10. Item/inventory packets checked identical
SMSG_BUY_ITEM, SMSG_BUY_FAILED (BuyResult unchanged), SMSG_SELL_ITEM (SellResult gains 7
VENDOR_DOESNT_BUY_THIS_ITEM, unused), CMSG_BUY_ITEM, CMSG_BUY_ITEM_IN_SLOT, CMSG_SELL_ITEM, CMSG_BUYBACK_ITEM,
CMSG_SWAP_ITEM / SWAP_INV_ITEM / SPLIT / AUTOEQUIP / AUTOSTORE / AUTOBANK / DESTROY / WRAP / READ_ITEM,
SMSG_READ_ITEM_OK/FAILED, SMSG_ITEM_COOLDOWN, SMSG_ITEM_TIME_UPDATE, SMSG_ITEM_ENCHANT_TIME_UPDATE (temp slot is 1
in both), SMSG_SET_PROFICIENCY, SMSG_OPEN_CONTAINER, SMSG_DURABILITY_DAMAGE_DEATH, SMSG_GAMEOBJECT_PAGETEXT.
(SMSG_ENCHANTMENTLOG changed to packed guids in 2.4.3, but we send it in neither version.)

---

## D. Quests

### D1. Quest log slots: 4 fields per slot and 25 slots
- **Ours:** stride **3** hard-coded everywhere: `character/questhandlers.d:123, 131-133, 139, 149, 1211, 1225,
  1349, 1449, 1491`; `character/player.d:1017-1027` (load); `gm/quest.d:312`; `tests/questruletests.d:172`. Counters
  are 6 bits each with the state in the high byte (`setSlotCounter`, `setSlotState`). `character/quests.d:12`
  `maxQuestLogSize = 20`.
- **2.4.3:** CMaNGOS-tbc `Player.h` (around line 490): `MAX_QUEST_OFFSET 4`, QUEST_ID 0, **QUEST_STATE 1 (flags word:
  1 complete, 2 failed)**, **QUEST_COUNTS 2 (four 8-bit counters, `SetByteValue`)**, QUEST_TIME 3. `QuestDef.h`
  `MAX_QUEST_LOG_SIZE 25`. tbcUpdateFields already has `PLAYER_QUEST_LOG_n_1..4`.
- **Impact:** broken. From slot 2 on, the client's quest log reads quest ids out of other fields: wrong quests,
  wrong progress, and completion never shown. **Size:** M (one helper for base, state and counter; version the
  stride, the counter width and 20/25; and the tests).

### D2. Quest giver status: uint8 in 2.4.3, and renumbered
- **Ours:** `protocol/quest.d:18` sends **uint32** status. `character/quests.d:63-73` `DialogStatus`: available 5,
  rewardOld 6, reward2 7 (yellow ?). `questhandlers.d:451-494` and `prepareMenu` (536-543) pick from those, and
  `next > result` relies on the order.
- **2.4.3:** CMaNGOS-tbc `GossipDef.cpp SendQuestGiverStatus`: guid + **uint8**. OregonCore agrees. `QuestDef.h`:
  1 unavailable, 2 chat, 3 incomplete, 4 reward_rep (blue ?), **5 AVAILABLE_REP (blue !, daily)**, **6 AVAILABLE
  (yellow !)**, 7 REWARD2 (no minimap dot), **8 REWARD (yellow ?, minimap dot)**. CMaNGOS-tbc
  `HandleQuestgiverStatusQueryOpcode` returns REWARD (8) for a completed quest and AVAILABLE_REP for dailies.
- **Impact:** wrong display, maybe worse. The trailing 3 bytes are misread, an available quest (5) shows as a blue
  daily "!", and a finished quest (7) has no minimap dot. The same values are the icons of quests in
  SMSG_GOSSIP_MESSAGE and SMSG_QUESTGIVER_QUEST_LIST. **Size:** S.

### D3. SMSG_QUESTGIVER_STATUS_MULTIPLE / CMSG_QUESTGIVER_STATUS_MULTIPLE_QUERY (0x416/0x417)
- **Ours:** neither opcode is in the enum, and there's no handler.
- **2.4.3:** CMaNGOS-tbc `Player::SendQuestGiverStatusMultiple`: uint32 count, then per visible quest giver
  (guid, **uint8** status). It's sent after quest state changes (`Player.cpp:13570`) and on the client's query.
- **Impact:** wrong display (marks over givers don't refresh after accepting or finishing quests unless every
  giver is re-sent). **Size:** S.

### D4. SMSG_QUESTGIVER_QUEST_DETAILS
- **Ours:** `protocol/quest.d:63-96`: guid, id, title, details, objectives, activateAccept, [choice items, items,
  money], rewSpell, emote count, (emote, delay)…
- **2.4.3:** CMaNGOS-tbc `GossipDef.cpp SendQuestGiverQuestDetails`: … activateAccept, **uint32 SuggestedPlayers**,
  [choice, items, money], **uint32 honor×10** (`10*hk_honor_at_level(level, RewHonorableKills)`), rewSpell,
  **uint32 rewSpellCast**, **uint32 CharTitle**, emote count, (emote, delay). The cores disagree on the title:
  CMaNGOS-tbc sends `GetCharTitleBitIndex()`, OregonCore sends `GetCharTitleId()`, and OregonCore sends delay 0 and
  all 4 emote slots.
- **Impact:** broken (rewards, spell and emotes misparsed, so the details window is wrong). **Size:** S.

### D5. SMSG_QUESTGIVER_OFFER_REWARD
- **Ours:** `quest.d:128-156`: … title, text, enableNext, emotes, choice, items, money, rewSpell, rewSpellCast.
- **2.4.3:** CMaNGOS-tbc `SendQuestGiverOfferReward`: … enableNext, **SuggestedPlayers**, emotes, choice, items,
  money, **honor×10, uint32 0x08**, rewSpell, rewSpellCast, **CharTitle (bit index)**. OregonCore has the same
  fields (it sends 0 for SuggestedPlayers and the title).
- **Impact:** broken (rewards misparsed, so the turn-in window can't be completed correctly). **Size:** S.

### D6. SMSG_QUESTGIVER_REQUEST_ITEMS
- **Ours:** `quest.d:99-125`: … emote delay, emote, closeOnCancel, money, items, **0x02, 0/3, 4, 8, 0x10** (5
  words).
- **2.4.3:** CMaNGOS-tbc `SendQuestGiverRequestItems`: … delay, emote, closeOnCancel, **SuggestedPlayers**, money,
  items, then **0/3, 4, 8, 0x10** (4 words: classic's leading 0x02 is gone). OregonCore agrees.
- **Impact:** broken (the complete button state is read from the wrong word). **Size:** S.
- **Side note (1.12):** CMaNGOS-classic sends 4 trailing words (0x02, 0/3, 4, 8). Ours sends a fifth (0x10), which is
  harmless trailing data but worth a check against a 1.12 source.

### D7. SMSG_QUEST_QUERY_RESPONSE
- **Ours:** `quest.d:158-206`: id, method, level, zoneOrSort, type, repFaction, repValue, 0, 0, nextInChain, money,
  moneyMaxLevel, rewSpell, srcItem, flags, rewards…
- **2.4.3:** CMaNGOS-tbc `QuestHandler.cpp HandleQuestQueryOpcode`: id, method, **int32** level, zoneOrSort, type,
  **SuggestedPlayers**, repFaction, repValue, 0, 0, nextInChain, money, moneyMaxLevel, rewSpell, **rewSpellCast**,
  **honor** (not ×10), srcItem, flags, **CharTitleId**, rewards… OregonCore agrees (flags `& 0xFFFF`).
- **Impact:** broken (the quest log shows garbage rewards and objectives). **Size:** S.

### D8. SMSG_QUESTGIVER_QUEST_COMPLETE
- **Ours:** `quest.d:242-261`: quest, 3, xp, money, count, (id, count)…
- **2.4.3:** CMaNGOS-tbc `Player::SendQuestReward`: quest, 3, xp, money, **uint32 honor (2.3.0)**, count, items.
  OregonCore agrees (it sends honor 0). Also: CMaNGOS-tbc sends `count = GetRewItemsCount()` and loops that many,
  writing (0, 0) for an empty id. Ours leaves empties out.
- **Impact:** broken (the reward chat lines are misparsed). **Size:** S.

### D9. Quest data the loader ignores (TBC-DB `quest_template`)
`SuggestedPlayers` (both schemas have it but our loader doesn't read it, and D4-D7 need it), `CharTitleId`,
`RewMaxRepValue1..5`, **`RewFactionFlags`** (missing from docs/VERSIONS.md's table), `RewHonorableKills`.
`QuestLevel` is signed (-1: the player's level; ours already treats ≤0 that way). The QuestFlags 2.x bits are
DAILY 0x1000, PVP 0x2000 (flags PvP on accept) and UNAVAILABLE 0x4000. **Size:** S to load. The rules are D10.

### D10. Quest rules that 2.4.3 adds
- Honor reward (RewHonorableKills → honor points at the player's level) on completion: needs the 2.4.3 honor system. M.
- Title reward (CharTitleId → PLAYER_FIELD_KNOWN_TITLES bit, CMSG_SET_TITLE): M.
- Reputation caps (RewMaxRepValue): S.
- **Daily quests**: flag 0x1000, 25 per day (INVALIDREASON_DAILY_QUESTS_REMAINING 26), `character_queststatus_daily`,
  PLAYER_FIELD_DAILY_QUESTS_1 update fields, the reset (and A4's timer), AVAILABLE_REP status: M to L.
- Source items with BIND_QUEST_ITEM destroyed on reward (CMaNGOS-tbc `HandleQuestgiverChooseRewardOpcode` adds this): S.
- New quest-invalid reasons: 7 ALREADY_DONE, 18, 26, 27. Our `questInvalid` wire is the same. S.

### D11. Quest packets checked identical
SMSG_QUESTGIVER_QUEST_LIST (level int32, same bytes), SMSG_QUESTGIVER_QUEST_INVALID, SMSG_QUESTGIVER_QUEST_FAILED,
SMSG_QUESTLOG_FULL, SMSG_QUESTUPDATE_COMPLETE, SMSG_QUESTUPDATE_FAILED(TIMER), SMSG_QUESTUPDATE_ADD_KILL,
SMSG_QUESTUPDATE_ADD_ITEM, SMSG_QUEST_CONFIRM_ACCEPT, MSG_QUEST_PUSH_RESULT, and every quest client packet (diff of
every `recv_data >>` in CMaNGOS classic and tbc `QuestHandler.cpp`: none changed). The SMSG_GOSSIP_MESSAGE quest
item has the same layout (icons follow D2).

---

## E. Auction house

### E1. Auction list line: 6 enchantment triples and an extra word
- **Ours:** `protocol/auction.d:54-70` `writeAuctionLine`: id, entry, **one** perm enchant, randomProp, suffix,
  count, charges, owner, …
- **2.4.3:** CMaNGOS-tbc `AuctionHouseMgr.cpp AuctionEntry::BuildAuctionInfo`: id, entry, **6 × (enchant id,
  duration, charges)** (MAX_INSPECTED_ENCHANTMENT_SLOT: perm, temp, 3 sockets, bonus), randomProp, suffixFactor,
  count, charges, **uint32 flags (0)**, owner guid, startbid, outbid, buyout, ms left, bidder guid, bid. OregonCore
  agrees.
- **Impact:** broken (every listing after the first is misparsed). **Size:** S.

### E2. List results: trailing "next search delay"
- **Ours:** `auction.d:74-84`: count, lines, total.
- **2.4.3:** SMSG_AUCTION_LIST_RESULT, _OWNER_LIST_RESULT and _BIDDER_LIST_RESULT each end with **uint32 300**
  (CMaNGOS-tbc; "2.3.0 delay for next isFull request"). OregonCore sends 0 there.
- **Impact:** wrong display. **Size:** S.

### E3. CMSG_AUCTION_LIST_ITEMS: sort columns
- **Ours:** `auction.d` `ClientAuctionListItems` stops at `usable`.
- **2.4.3:** … usable, **uint8 isFull, uint8 sortCount, sortCount × (uint8 column, uint8 reversed)** (CMaNGOS-tbc
  `HandleAuctionListItems`; OregonCore reads the same bytes as "unk, unkCnt, pairs"). The server sorts
  (`AuctionSorter`, MAX_AUCTION_SORT 12) and, when isFull, lists everything.
- **Impact:** wrong display (unsorted results, sort clicks do nothing; the trailing bytes are ignored safely).
  **Size:** M (the sorter).

### E4. Auction durations 12/24/48 h; deposit
- **Ours:** `social/auctionhouse.d:15` `minAuctionTime = 2 h`; `auctionhandlers.d:111` accepts ×1, ×4, ×12;
  deposit = base × (seconds / 2 h).
- **2.4.3:** CMaNGOS-tbc `AuctionHouseMgr.h` `MIN_AUCTION_TIME (12*HOUR)`, with ×1, ×2 and ×4 accepted.
  `GetAuctionDeposit` = sellPrice × count × (time / 12 h) × depositPercent **× 3** / 100 (the same per-hour rate as
  classic). The wiki's 2.3.0 note (12/24/48) is in docs/VERSIONS.md.
- **Impact:** broken (every TBC client sell is rejected, because 720/1440/2880 minutes aren't accepted). **Size:** S.

### E5. Auction packets checked identical
MSG_AUCTION_HELLO, SMSG_AUCTION_COMMAND_RESULT (same switch, AuctionError codes unchanged),
SMSG_AUCTION_BIDDER_NOTIFICATION, SMSG_AUCTION_OWNER_NOTIFICATION, SMSG_AUCTION_REMOVED_NOTIFICATION,
CMSG_AUCTION_SELL_ITEM, CMSG_AUCTION_REMOVE_ITEM, CMSG_AUCTION_PLACE_BID, CMSG_AUCTION_LIST_OWNER_ITEMS,
CMSG_AUCTION_LIST_BIDDER_ITEMS. (`auctionHouseFormat` is already versioned, `social/auctionhouse.d:61`.)

---

## F. Mail and trade

### F1. CMSG_SEND_MAIL: item list replaces the single guid
- **Ours:** `protocol/mail.d` `ClientSendMail`: … stationery, unused, **ulong item**, money, cod.
- **2.4.3:** CMaNGOS-tbc `MailHandler.cpp HandleSendMail`: … unk1, unk2, **uint8 itemCount (≤12), itemCount ×
  (uint8 slot, uint64 guid)**, money, COD, **uint64 0, uint8 0**. Postage = 30 × items (min 30). Bound items give
  MAIL_ERR_EQUIP_ERROR + EQUIP_ERR_MAIL_BOUND_ITEM (72), and more than 12 gives MAIL_ERR_TOO_MANY_ATTACHMENTS (18).
- **Impact:** broken (`item` is read from the count, slot and part of the guid, so money and COD are garbage; mail
  with or without items goes wrong). **Size:** M (multiple attachments through the post office and the character
  store).

### F2. SMSG_MAIL_LIST_RESULT: 2.4.3 per-mail layout
- **Ours:** `mail.d:49-80`: id, type, sender, subject, textId, 0, stationery, entry, perm enchant, randProp, suffix,
  count, charges, maxDur, dur, money, cod, flags, days, template.
- **2.4.3:** CMaNGOS-tbc `HandleGetMailList`: uint8 mailCount, then per mail: **uint16 size**, uint32 id, uint8
  type, sender (uint64 player / uint32 entry / uint32 0 for MAIL_ITEM), **COD, textId, package (0), stationery,
  money, flags, float days, templateId, subject cstring**, **uint8 itemCount**, per item: uint8 index, uint32 guid
  low, entry, **6 × (enchant, duration, charges)**, randProp, suffix, uint8 count, charges, maxDur, dur. 50 mails
  at most.
- **Impact:** broken (the mailbox is misparsed). **Size:** S for one item, M with F1.

### F3. Mail client packets with an extra field
CMSG_MAIL_TAKE_ITEM gains **uint32 item guid low** (which item of the letter). CMSG_MAIL_DELETE gains uint32
templateId, and CMSG_MAIL_RETURN_TO_SENDER gains uint64 sender. Ours (`ClientMailAction`) reads guid + id and ignores
the rest, which is safe, but take-item must use the given guid once F1 lands. **Size:** S.

### F4. MSG_QUERY_NEXT_MAIL_TIME
- **Ours:** `mail.d:92`: float only.
- **2.4.3:** CMaNGOS-tbc `HandleQueryNextMailTime`: unread: uint32 0 (float), **uint32 count, up to 3 × (uint64
  sender guid, uint32 sender id, uint32 type, uint32 stationery, float 0)**. None: float -86400, **uint32 0**.
- **Impact:** wrong display (the "new mail from" tooltip). **Size:** S.

### F5. SMSG_TRADE_STATUS: OPEN_WINDOW carries the trade id
- **Ours:** `protocol/trade.d:13-26`: only beginTrade and closeWindow carry data.
- **2.4.3:** CMaNGOS-tbc `SendTradeStatus`: OPEN_WINDOW (2) + **uint32 tradeId (0)**, WRONG_REALM (22) + uint8 slot.
  OregonCore agrees ("added in 2.4.0"). TradeStatus numbers are unchanged.
- **Impact:** broken or wrong display (the trade window reads a missing id). **Size:** S.

### F6. SMSG_TRADE_STATUS_EXTENDED: trade id and socket enchantments
- **Ours:** `trade.d:43-70`: byte, slots, slots, money, spell, 7 × (slot + 15 words).
- **2.4.3:** CMaNGOS-tbc `SendUpdateTrade`: uint8 traderSide, **uint32 tradeId**, clientStateIndex,
  serverStateIndex, money, spell, then per slot: uint8 slot + entry, display, count, wrapped, giftCreator(8),
  perm enchant, **3 socket enchants**, creator(8), charges, suffix, randProp, lockId, maxDur, dur (18 words for an
  empty slot). OregonCore agrees on both additions.
- **Impact:** broken (both trade windows misparsed). **Size:** S.

### F7. Trade and mail checked identical
SMSG_SEND_MAIL_RESULT (layout, MAIL_ERR codes 0-6, 15, 19 the same, 18 new), SMSG_RECEIVED_MAIL,
SMSG_ITEM_TEXT_QUERY_RESPONSE, mail stationery ids (41 default, 61 GM, 62 auction, 64, 65), CMSG_MAIL_MARK_AS_READ,
CMSG_MAIL_TAKE_MONEY, CMSG_MAIL_CREATE_TEXT_ITEM, every trade client packet (CMSG_INITIATE/BEGIN/ACCEPT(state
index)/UNACCEPT/CANCEL/SET_TRADE_ITEM/CLEAR/SET_GOLD, none changed). 2.4.3 is like 1.12 except that item mail to
another account is delayed 1 h and same-account mail is instant (by owner choice, already ours).

---

## G. Petitions (guild and arena charters)

### G1. SMSG_PETITION_QUERY_RESPONSE
- **Ours:** `protocol/guild.d:152-168`: low, owner, name, 0, **1, signs, signs**, 4×0, u16, 4×0.
- **2.4.3:** CMaNGOS-tbc `PetitionsHandler.cpp SendPetitionQueryOpcode`: low, owner, name, uint8 0, then guild:
  **9, 9, 0** (arena: type-1, type-1, type), 4×0, u16 0, 4×0, **uint32 0 guild / 1 arena** (one more word).
- **Impact:** wrong display (the charter's signature count). **Size:** S.

### G2. SMSG_PETITION_SHOWLIST
- **Ours:** `guild.d:121-133`: npc, 1, (1, charter, display, cost, **1**, signs).
- **2.4.3:** CMaNGOS-tbc `SendPetitionShowList`: the 5th word is **0** for the guild charter. Arena petitioners
  list 3 charters (23560/23561/23562, 80/120/200 g, signatures 2/3/5).
- **Impact:** harmless for guilds, feature missing for arenas. **Size:** S.

### G3. CMSG_OFFER_PETITION: leading uint32
- **Ours:** `guild.d:251` `ClientOfferPetition`: charter guid, target guid.
- **2.4.3:** CMaNGOS-tbc `HandleOfferPetitionOpcode`: **uint32 junk**, petition guid, player guid.
- **Impact:** broken (offering a charter to sign fails, because both guids are misread). **Size:** S.

### G4. CMSG_PETITION_BUY: arena index
The layout is the same as 1.12's (npc, u32, u64, name, 10×u32, u16, u8, **uint32 clientIndex**, u32). Ours reads up
to the name, which is fine for guilds. Arena charters need clientIndex (1/2/3 for 2v2/3v3/5v5), level 70 and the
cost. **Feature missing. Size:** M (with the arena slice: `petition.type`, turn-in creating an arena team).

### G5. MSG_PETITION_RENAME (0x2C1)
Renaming a charter (guid, new name; the reply echoes it). **Feature missing. Size:** S.

Checked identical: SMSG_PETITION_SHOW_SIGNATURES, SMSG_PETITION_SIGN_RESULTS, MSG_PETITION_DECLINE,
SMSG_TURN_IN_PETITION_RESULTS, CMSG_PETITION_SHOWLIST, CMSG_PETITION_SHOW_SIGNATURES, CMSG_PETITION_QUERY,
CMSG_PETITION_SIGN (guid + u8), CMSG_TURN_IN_PETITION.

---

## H. Loader columns ignored (TBC-DB vs our loaders)

| table | TBC column | needed for |
|---|---|---|
| `item_template` | `RandomSuffix` | A6, random suffix items (ItemRandomSuffix.dbc not loaded) |
| `item_template` | `TotemCategory` | A6, tool requirements (TotemCategory.dbc) |
| `item_template` | `socketColor_1..3`, `socketContent_1..3`, `socketBonus`, `GemProperties` | A6, C8 |
| `item_template` | `RequiredDisenchantSkill`, `DisenchantID` | A6, disenchant (2.0.1 skill rule) |
| `item_template` | `ArmorDamageModifier` | A6, armor |
| `item_template` | `Duration`, `ExtraFlags`, `FoodType`, `unk0` (-1, the query's 4th word) | A6 |
| `item_template` | `BagFamily` (now a mask) | C3 |
| `npc_vendor` | `ExtendedCost` | B2, B3 |
| `npc_trainer(_template)` | (same columns, different meaning: the learned spell) | B1 |
| `quest_template` | `SuggestedPlayers` (read by neither build), `CharTitleId`, `RewMaxRepValue1..5`, `RewFactionFlags`, `RewHonorableKills` | D4-D10 |
| `creature_template` | `IconName`, `HealthMultiplier`/`PowerMultiplier`/`RacialLeader` in the query | A1 |
| `gameobject_template` | `IconName`, `OpeningText`, `ClosingText` | A2 |

---

## I. Client opcodes 2.4.3 sends in this area that we don't handle (and the enum lacks)

| opcode | what | size |
|---|---|---|
| CMSG_QUESTGIVER_STATUS_MULTIPLE_QUERY 0x416 (→ SMSG_..._MULTIPLE 0x417) | refresh every giver's mark | S |
| CMSG_QUESTGIVER_QUEST_AUTOLAUNCH 0x187 | no-op in CMaNGOS-tbc | S |
| CMSG_SOCKET_GEMS 0x347 | socketing | L (C8) |
| CMSG_CANCEL_TEMP_ENCHANTMENT 0x379 | remove a temporary enchant | S |
| MSG_PETITION_RENAME 0x2C1 | rename charter | S |
| CMSG_GUILD_BANKER_ACTIVATE and CMSG_GUILD_BANK_* / MSG_GUILD_BANK_* | guild bank (guild slice) | L |
| CMSG_SET_TITLE | choose a title (quest/PvP rewards) | S, plus titles M |
| CMSG_ARENA_TEAM_* / MSG_INSPECT_ARENA_TEAMS | arena teams from charters (arena slice) | L |

Handled opcodes whose 2.4.3 payload grew: CMSG_SEND_MAIL (F1, breaks), CMSG_OFFER_PETITION (G3, breaks),
CMSG_AUCTION_LIST_ITEMS (E3, extra ignored), CMSG_MAIL_TAKE_ITEM / DELETE / RETURN_TO_SENDER (F3, extra ignored),
CMSG_REPAIR_ITEM (B4, extra ignored), CMSG_GOSSIP_SELECT_OPTION (done). CMSG_ITEM_QUERY_SINGLE (done).

## J. 2.4.3 features in this area we have nothing for
- Gems, sockets, meta gems, socket bonus, prospecting, jewelcrafting (QUEST_TRSKILL 14): **L**
- Extended costs (honor, arena points, badges as currency): **M** (+ honor/arena currency fields)
- Daily quests (limit, reset, status, DB table): **M-L**
- Titles from quests (and the known-titles field): **M**
- Arena charters (3 petitions, team creation): **M** (with arena teams **L**)
- Guild bank (incl. repair from guild bank): **L**
- Multi-item mail (12 attachments): **M**
- Random suffix items (ItemRandomSuffix.dbc, suffix factor): **M**
- Auction sorting and the "list all" (isFull) search: **M**
- Heroic dungeon keys and `areatrigger_teleport` heroic columns (other slice): n/a here

## K. Not checked in this slice
Loot packets (SMSG_LOOT_RESPONSE item layout, rolls): another slice's. Pet stable (MSG_LIST_STABLED_PETS): pet slice.

---

## Summary
1. Every quest giver packet (details, offer reward, request items, query, complete, status) has a 2.4.3 layout we
   don't send. Status is uint8 and renumbered (available 6, reward 8), and the quest log uses 4 fields per slot and 25 slots.
2. Trainers break on data: TBC-DB lists learned spells, which our `trainerLesson` drops. Vendor lists lack
   ExtendedCost, so the client misparses them, and the cost isn't enforced.
3. Inventory constants are 1.12's (bank 24→28 slots, 6→7 bags, buyback and keyring moved, keyring 32). BagFamily is
   a mask and enchantment slots go 7→11 (sockets 2-4), so the bank, keyring and random enchants break.
4. Creature and game object query responses lack IconName, Opening and Closing texts, 4 models, multipliers and size.
   Auction lines, mail list, send mail, trade window and petition offer and query all have 2.4.3 layouts to add.
5. About 25 S fixes cover the wire. The M/L items are slot constants, enchant slots, multi-item mail, auction sorting,
   ExtendedCost, dailies and titles, sockets and gems, arena charters and the guild bank.
