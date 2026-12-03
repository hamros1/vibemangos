# 3.3.5a survey 3: items, quests, NPC services

What the `-version=ClientWotlk` build sends or reads in this area against what the 3.3.5a client expects. Everything
here is still 2.4.3's layout (`isTbc`) unless noted. Survey of 2026-12-03, at `19e93a68` plus the uncommitted
gossip-quest edits in `protocol/npc.d`, `protocol/quest.d` and `world/character/questhandlers.d`.

**Sources.** **D** = baaronz/decomp, the 3.3.5a client decompilation (paths under `WoW/Source/`; most handlers are in
`Object/ObjectClient/Player_C.cpp`, the caches in `DB/DBClient/DBCacheInstances.cpp`, `DBCache.h` and `Object/*.cpp`).
**TC** = TrinityCore `3.3.5` (`Server/Packets/*Packets.cpp`, `Entities/Creature/GossipDef.cpp`, `Entities/Player/Player.cpp`,
`Groups/Group.cpp`, `Handlers/*.cpp`). Confidence: **H** = D and TC agree, **M** = one source only, or the two name a
field differently, **L** = inferred.

**Opcodes.** I compared every opcode in this area in `world/session/opcodes.d` (as the 3.3.5a build resolves it) with
TC's `Opcodes.h`. None of the opcodes we already use has a different number. TC only renames some of them
(`SMSG_QUEST_GIVER_QUEST_DETAILS`, `SMSG_BIND_POINT_UPDATE`, ...). What's wrong is the packet layouts and the opcodes
we don't have at all (listed per subsystem).

**How the client fails.** `CDataStore::Get` past the end of a packet leaves the variable as it was and sets the
read cursor past the end. It does not fault (D `Engine/Source/Base/CDataStore.cpp` `FetchRead`). So a short or
misaligned packet gives wrong values, not a disconnect. The crashes come from counts that are read wrong and then
used as loop bounds into fixed stack arrays, `alloca` or struct arrays. The quest-giver dialogs, the item cache and
the quest cache all do that.

## Prioritized summary

| # | Packet | Impact | Fix (short) | Conf |
|---|---|---|---|---|
| 1 | `SMSG_QUESTGIVER_QUEST_DETAILS` | **crash.** The fields are misaligned, so `numChoices`, `numRewards` and `emoteCount` come out as garbage. These counts index `uint32[6]`/`[4]` stack arrays and size an `alloca` (D `CGPlayer_C::OnQuestGiverQuestDetails`). An NPC with a single quest opens this dialog directly, which is probably the NPC crash. | 3.3.5a layout (below) | H |
| 2 | `SMSG_QUESTGIVER_OFFER_REWARD` | **crash**, same way (D `OnQuestGiverOfferReward`) | 3.3.5a layout | H |
| 3 | `SMSG_QUESTGIVER_REQUEST_ITEMS` | **crash.** The missing `flags` shifts everything by one field, so `numItems` reads the first item id and overruns `itemIds[6]` (D `OnQuestGiverRequestItems`) | add `flags` | H |
| 4 | `SMSG_ITEM_QUERY_SINGLE_RESPONSE` | **corrupt item cache, possible crash.** No `flags2`, `statsCount`, scaling fields; 5 damages, not 2. The client reads `statsCount` = our first stat's value and loops `m_statType[10]` with no bound (D `Object/ItemStats.cpp`). Every item shows wrong stats, type and price. NPC weapons trigger it on sight, because 3.3.5a's virtual item field is the item entry. | 3.3.5a layout | H |
| 5 | `SMSG_QUEST_QUERY_RESPONSE` | **quest log garbage; can crash.** We send 42 numbers before the strings and 3.3.5a reads 65. The strings are then read from the middle of our text, and the objective/completion texts are read with an unbounded length (`0x7FFFFFFF`) into `char[256]`/`[2048]` buffers of a stack-local `QuestCache` (D `ReceiveQuest`, `QuestCache::Unpack`). | 3.3.5a layout; clamp objective texts to 255 and completion to 2047 | H |
| 6 | `SMSG_GOSSIP_MESSAGE` and `SMSG_QUESTGIVER_QUEST_LIST` quest lines | wrong text, a misread menu. **In progress** (uncommitted `flags` + `repeatable` edits). The client does not cap the gossip quest count at 32, so keep `capEntries`. | finish the edit | H |
| 7 | `PLAYER_QUEST_LOG_*` | **quest log wrong from slot 2 on**: 3.3.5a uses 5 words per slot (id, state, counters as 4×u16 over 2 words, timer), we use 4 | `questLogStride` = 5, counters 16-bit at words 2–3, timer at word 4 | H (TC `Player.h` offsets) |
| 8 | `SMSG_QUESTGIVER_STATUS` values | **wrong quest markers**: 3.3.5a's `QuestGiverStatus` runs 0..10 (e.g. available = 8, reward = 10); ours are 2.4.3's | a 3.3.5a mapping for markers only. Gossip icons must keep 3/4 = active. | H |
| 9 | `CMSG_BUY_ITEM`, `CMSG_BUY_ITEM_IN_SLOT` | **buying broken.** 3.3.5a adds the vendor slot (u32) and the count is u32. We read the count from the slot's low byte, and the bag guid of "in slot" from the wrong offset. | 3.3.5a structs | H |
| 10 | `CMSG_ACTIVATETAXIEXPRESS` | **multi-hop flights broken**: 3.3.5a sends guid, count, nodes with no `totalCost` | drop `totalCost` under `isWotlk` | H |
| 11 | `SMSG_CREATURE_QUERY_RESPONSE` | wrong data: what we send as `0, petSpellDataId` is read as the 2 kill credits; the 6 quest items and the movement id are missing | 3.3.5a layout | H |
| 12 | `SMSG_GAMEOBJECT_QUERY_RESPONSE` | wrong data: the 6 quest items after `size` are missing, so the client keeps whatever was in the record | append 6×u32 | H |
| 13 | `SMSG_LOOT_START_ROLL`, `SMSG_LOOT_ALL_PASSED` | **group rolls broken**: no `mapId` and `count` in START_ROLL; ALL_PASSED reads property before suffix | 3.3.5a layout | H |
| 14 | `CMSG_ITEM_TEXT_QUERY` / `SMSG_ITEM_TEXT_QUERY_RESPONSE` | **letters unreadable**: 3.3.5a asks by item guid (u64) and expects `u8 0, guid, text` | 3.3.5a layout; key the text by item | H |
| 15 | `SMSG_INVENTORY_CHANGE_FAILURE` | wrong text: the required level comes *after* the bag byte in 3.3.5a. `InventoryResult.none` (59) is `CANT_BE_DISENCHANTED` in 3.3.5a, which has `NONE` = 83. | reorder; per-version enum | H |
| 16 | `SMSG_QUESTGIVER_QUEST_COMPLETE` | wrong reward message: 3.3.5a = id, xp, money, honor, talents, arena. We send `0x03`, a count and items, so it shows "xp 3". | 3.3.5a layout | H |
| 17 | `ITEM_FIELD_ENCHANTMENT` slots | random properties land in the wrong slots: 3.3.5a has 12 slots (prismatic = 6, properties 7–11; random property → 9–11, suffix → 7–9), ours 11 with property0 = 8 | per-version `EnchantmentSlot` | H (TC `ItemDefines.h`) |
| 18 | `MSG_LIST_STABLED_PETS` | stable list wrong from the 1st pet on: 3.3.5a has no loyalty u32 | drop `loyalty` under `isWotlk` | H |
| 19 | Missing: `CMSG/SMSG_QUESTGIVER_STATUS_MULTIPLE*`, `CMSG/SMSG_QUEST_POI_QUERY*`, `CMSG/SMSG_QUERY_QUESTS_COMPLETED*`, `SMSG_QUESTGIVER_QUEST_FAILED`, equipment sets, item refund, barber shop, `SMSG_SOCKET_GEMS_RESULT`, `SMSG_ENCHANTMENTLOG`, `SMSG_LOOT_SLOT_CHANGED`/`ITEM_NOTIFY` | missing features (tables below) | new handlers | H |

The name query (`SMSG_NAME_QUERY_RESPONSE`, not in this area, the owner's lead): 3.3.5a = packed guid, u8 result
(0 = found), name, realm, **u8** race, **u8** gender, **u8** class, u8 declined (+5 strings). We send an unpacked guid
and u32 race/gender/class (TC `QueryPackets.cpp` `QueryPlayerNameResponse`; D `DBCacheInstances.cpp` `ReceiveName`). H.

## Caches: creature, game object, item, page, NPC text, quest

Every cache answer starts with `u32 id` (top bit = "no such record") and then the record (D `DBCache.h`
`AddItems`), except the quest and item-text answers. Queries: creature, game object, NPC text, page text and item
name send `id + requester guid`. Item and quest send `id` alone, and item text sends a u64 guid
(D `DBCache::SendSingleQuery`, `m_sendRequester`). All our client-side structs read correctly, because trailing
bytes are tolerated. The one exception is item text.

| Packet | 3.3.5a layout (source) | Ours (wotlk build) | Impact | Fix | Conf |
|---|---|---|---|---|---|
| `SMSG_CREATURE_QUERY_RESPONSE` | id; 4 names; subName; iconName; typeFlags; type; family; rank; **killCredit[2]**; displayId[4]; hpMod f; mpMod f; leader u8; **questItems[6]**; **movementId** (D `CreatureStats::Unpack`; TC `QueryCreatureResponse::Write`) | 2.4.3's: `0, petSpellDataId` where the kill credits go; nothing after `leader` | kill credit wrong; quest items and movement are garbage | send `killCredit1/2`; append 6 quest items (`creature_questitem`) and the movement id | H |
| `SMSG_GAMEOBJECT_QUERY_RESPONSE` | id; type; display; 4 names; icon; castBar; unk string; data[24]; size f; **questItems[6]** (D `GameObjectStats::Unpack`; TC) | ends at `size` | GO quest items are garbage | append 6×u32 (`gameobject_questitem`) | H |
| `SMSG_ITEM_QUERY_SINGLE_RESPONSE` | id; class; subClass; soundOverrideSubclass i32; 4 names; display; quality; **flags; flags2**; buy; sell; invType; class mask; race mask; ilvl; reqLevel; reqSkill; reqSkillRank; reqSpell; honorRank; cityRank; repFaction; repRank; maxCount i32; stackable i32; containerSlots; **statsCount; statsCount×(type, value)**; **scalingStatDistribution; scalingStatValue**; **2×(min f, max f, type)**; 7 resistances (armor first); delay; ammoType; rangedModRange f; 5×(spell, trigger, charges, cooldown, category, catCooldown); bonding; description; pageText; language; pageMaterial; startQuest; lockId; material; sheath; randomProperty; randomSuffix; block; itemSet; maxDurability; area; map; bagFamily; totemCategory; 3×(socketColor, socketContent); socketBonus; gemProperties; reqDisenchantSkill; armorDamageModifier f; duration; **itemLimitCategory; holidayId** (D `ItemStats_C::Unpack`; TC `QueryItemSingleResponse::Write`) | 2.4.3's: no flags2/statsCount/scaling; 10 fixed stat pairs; 5 damages; nothing after `duration` | every item wrong; `statsCount` is unbounded on the client (`m_statType[10]`) → struct, then heap, overrun | 3.3.5a branch in `queries.itemQueryResponse`: only the non-zero stats, at most 10; 2 damages; the new fields (0 when there is no data) | H |
| `SMSG_ITEM_NAME_QUERY_RESPONSE` | id; name; invType (D `ItemName.cpp`; TC `ItemHandler.cpp`) | same | ok | — | H |
| `SMSG_PAGE_TEXT_QUERY_RESPONSE` | id (top bit: none); text; next (D `PageTextCache.cpp`; TC) | same | ok | — | H |
| `SMSG_NPC_TEXT_UPDATE` | id; 8×(prob f, text0, text1, lang, 3×(delay, emote)) (D `NPCText.cpp`; TC) | same | ok | — | H |
| `SMSG_QUEST_QUERY_RESPONSE` | id; method; level; **minLevel**; sort; **infoId (type)**; suggested; **2×(repFaction, repValue)**; nextInChain; **xpId**; money; bonusMoney; displaySpell; spell (i32); honor; **honorMult f**; srcItem; flags; title; **playersSlain; talents; arena; repMask**; 4×(item, count); 6×(choice, count); **5 repFactions; 5 repValueIds; 5 repOverrides**; poiMap; poiX f; poiY f; poiPrio; title; objectives; details; endText; **completionText**; 4×(npcOrGo (GO: id\|0x80000000), count, **dropItem, dropCount**); **6×(reqItem, count)**; 4 objective texts (D `QuestCache::Unpack`, `ReceiveQuest` (no cache id prefix); TC `QueryQuestInfoResponse::Write`) | 2.4.3's: no minLevel/rep arrays/xp/talents; the required items sit in the "drop item" slots; no completion text; 4 item requirements, not 6 | quest log, objectives and tracker wrong; unbounded string reads can smash the stack | 3.3.5a branch; required items in the 6-slot block; clamp objective texts to 255 and completion to 2047 | H |
| `CMSG_ITEM_TEXT_QUERY` → `SMSG_ITEM_TEXT_QUERY_RESPONSE` | client: item guid u64. Server: u8 0 (found), guid, text; or u8 1 (D `ReceiveItemText`; TC `HandleItemTextQuery`) | reads `textId` u32; sends `textId, text` | letters show nothing (the client reads `textId`'s low byte as "not found") | 3.3.5a structs; look the text up by item guid | H |

## Gossip, NPC text, POI

| Packet | 3.3.5a layout | Ours | Impact | Fix | Conf |
|---|---|---|---|---|---|
| `SMSG_GOSSIP_MESSAGE` | guid; menuId; textId; count; ≤32×(index u32, icon u8, coded u8, boxMoney u32, text, boxText); count (**not capped by the client**); n×(quest, icon u32, level i32, **flags u32, repeatable u8**, title) (D `Ui/GossipInfo.cpp` `Packet_SMSG_GOSSIP_MESSAGE`; TC `GossipMessage::Write`) | options ok; quest lines get flags/repeatable from the uncommitted edit | misread menu without the edit | commit the edit; keep `capEntries` | H |
| `CMSG_GOSSIP_SELECT_OPTION` | guid; menuId; index; [code] (D `SelectGossipOption`) | same | ok | — | H |
| `SMSG_GOSSIP_POI` | flags; x f; y f; icon; importance; name (D `Packet_SMSG_GOSSIP_POI`) | same | ok | — | H |
| `SMSG_GOSSIP_COMPLETE` | empty | same | ok | — | H |
| `SMSG_NPC_WONT_TALK` (0x181) | — | not sent | none | optional | L |
| `UNIT_NPC_FLAGS` bits | 3.3.5a = 2.4.3's bits, plus 0x800000 guild banker, 0x1000000 spellclick, 0x4000000 mailbox (TC `UnitDefines.h`) | 2.4.3's | ok for what we use | — | M |

## Quests

| Packet | 3.3.5a layout | Ours | Impact | Fix | Conf |
|---|---|---|---|---|---|
| `SMSG_QUESTGIVER_QUEST_DETAILS` | giver; **informUnit u64**; id; title; details; objectives; **autoLaunched u8**; **flags**; suggested; **startCheat u8**; nChoices×(item, count, display); nRewards×(item, count, display); money; **xp**; honor; **honorMult f**; displaySpell; spell; title; **talents; arena; repMask; 5 repFaction; 5 repValue; 5 repOverride**; nEmotes×(**emote, delay**) (D `OnQuestGiverQuestDetails`; TC `QuestGiverQuestDetails::Write`) | 2.4.3's | **crash** (#1) | 3.3.5a branch in `quest.questDetails` | H |
| `SMSG_QUESTGIVER_REQUEST_ITEMS` | giver; id; title; text; emoteDelay; emote; autoLaunched u32; **flags**; suggested; money; n×(item, count, display) (≤6); 4 flags u32 (completable?3:0, 4, 8, 0x10) (D `OnQuestGiverRequestItems`; TC) | no `flags` | **crash** (#3) | insert `quest.flags` | H |
| `SMSG_QUESTGIVER_OFFER_REWARD` | giver; id; title; text; **autoLaunched u8; flags**; suggested; nEmotes×(delay, emote); choices; rewards; money; **xp**; honor; **honorMult f; unk u32**; displaySpell; spell; title; **talents; arena; repMask; 5×3 rep** (D `OnQuestGiverOfferReward`; TC) | 2.4.3's | **crash** (#2) | 3.3.5a branch | H |
| `SMSG_QUESTGIVER_QUEST_LIST` | giver; greeting; delay; emote; u8 count (client `titles[32]`, no cap); n×(quest, icon, level, **flags, repeatable u8**, title) (D `OnQuestGiverQuestList`) | edit in progress; we cap at 32 | ok with the edit | — | H |
| `SMSG_QUESTGIVER_STATUS` | guid; u8 status: 0 none, 1 unavailable, 2 low-level available, 3 low-level reward rep, 4 low-level available rep, 5 incomplete, 6 reward rep, 7 available rep, 8 available, 9 reward (no minimap dot), 10 reward (TC `QuestDef.h`; D `OnQuestGiverStatus` reads u8) | u8, 2.4.3's values (incomplete 3, available 6, ...) | wrong markers (#8) | map `DialogStatus` → 3.3.5a values for this packet only. Gossip quest icons are a separate thing: the client treats 3/4 as active (D `GetNumActiveQuests`). | H |
| `CMSG_QUESTGIVER_STATUS_MULTIPLE_QUERY` (0x417) → `SMSG_QUESTGIVER_STATUS_MULTIPLE` (0x418) | empty → u32 count; n×(guid, u8 status) (D `Player_C.cpp` 1889/11795, `OnQuestGiverStatusMultiple`; TC) | unhandled | markers not refreshed in bulk (the client sends this on login and on quest changes) | add both | H |
| `SMSG_QUESTGIVER_QUEST_COMPLETE` | id; xp; money; honor×10; talents; arena (D `OnQuestGiverQuestComplete`; TC `SendQuestReward`) | id; **0x03**; xp; money; honor; items | wrong reward chat (#16) | 3.3.5a layout | H |
| `SMSG_QUESTGIVER_QUEST_FAILED` (0x192) | id; reason u32 (D `OnQuestGiverQuestFailed`; TC) | not sent | the failure reason is not shown | add | H |
| `SMSG_QUESTGIVER_QUEST_INVALID` | u32 reason; values = ours (TC `QuestFailedReason`) | same | ok | — | H |
| `SMSG_QUESTUPDATE_ADD_KILL` | id; entry (GO \| 0x80000000); count; required; guid (D `Packet_Group_17`) | same | ok | — | H |
| `SMSG_QUESTUPDATE_ADD_ITEM` | TC sends it empty; D registers no handler for it | 8 bytes | none (ignored) | none needed | M |
| `SMSG_QUESTUPDATE_ADD_PVP_KILL` (0x46F) | id; count; required (TC; D Group_17 reads `count`) | missing | only for PvP-kill quests | add with that data | H |
| `SMSG_QUESTUPDATE_COMPLETE/FAILED/FAILEDTIMER`, `SMSG_QUESTLOG_FULL`, `SMSG_QUEST_CONFIRM_ACCEPT`, `MSG_QUEST_PUSH_RESULT` | as ours | same | ok | — | H |
| `CMSG_QUESTGIVER_QUERY_QUEST` / `ACCEPT_QUEST` | guid; id; + u8 respondToGiver / u32 startCheat (D Player_C 1801/1813) | guid; id (trailing ignored) | ok | — | H |
| `CMSG_QUEST_POI_QUERY` (0x1E3) → `SMSG_QUEST_POI_QUERY_RESPONSE` (0x1E4) | u32 n; n×quest → u32 n; n×(quest, u32 poiCount, POIs...) (TC `QueryHandler.cpp`) | missing | no map POIs; the client waits for an answer | answer every quest with poiCount 0 until there is `quest_poi` data | H |
| `CMSG_QUERY_QUESTS_COMPLETED` (0x500) → `SMSG_..._RESPONSE` (0x501) | → u32 n; n×quest (TC; D `AchievementInfo.cpp`) | missing | addons, achievement UI | add | H |
| `PLAYER_QUEST_LOG_x_y` | 25 slots × 5 words: id, state, counters (u64 = 4×u16), timer (TC `Player.h` `QUEST_*_OFFSET`, `MAX_QUEST_OFFSET 5`) | stride 4, 8-bit counters (`world/character/quests.d`) | quest log wrong (#7) | `isWotlk` stride/offsets | H |

## Vendors, trainers, bank, binder, spirit healer, tabard, stable

| Packet | 3.3.5a layout | Ours | Impact | Fix | Conf |
|---|---|---|---|---|---|
| `SMSG_LIST_INVENTORY` | vendor; u8 n (≤150); n×(slot, item, display, avail, price, durability, buyCount, extCost); empty → u8 error (D `OnListInventory`; TC `VendorInventory::Write`) | same | ok (`extCost` must be a 3.3.5a `ItemExtendedCost` id) | — | H |
| `CMSG_BUY_ITEM` | vendor; item; **vendorSlot u32; count u32**; u8 (D Player_C 6872; TC `BuyItem::Read`) | vendor; item; count u8; u8 | wrong count (#9) | 3.3.5a struct | H |
| `CMSG_BUY_ITEM_IN_SLOT` | vendor; item; **vendorSlot u32**; bag guid; slot u8; **count u32** (D 9838; TC) | vendor; item; bag; slot; count u8 | broken (#9) | 3.3.5a struct | H |
| `CMSG_SELL_ITEM` | vendor; item; **count u32** (D 1637; TC) | count u8 | ok up to 255 (trailing ignored) | widen | H |
| `SMSG_BUY_ITEM`, `SMSG_BUY_FAILED`, `SMSG_SELL_ITEM`, `CMSG_BUYBACK_ITEM` | as ours (D `OnBuySucceeded`/`OnBuyFailed`/`OnSellResponse`) | same | ok. D calls BUY_FAILED's u32 the item id; TC sends the vendor slot, as we do. | — | M |
| `SMSG_TRAINER_LIST` | guid; type; n; n×(spell, state u8, cost, talentCost, profCost, level u8, skill, skillRank, 3 req spells); greeting (D `OnTrainerList`; TC) | same, 38 bytes per spell | ok. Check that `spell` is the *learned* spell, as TC 3.3.5 sends it. | verify | H layout, L spell id |
| `SMSG_TRAINER_BUY_SUCCEEDED` | the client registers no handler (D Player_C `InitializeGame`) | sent | ignored | none needed | M |
| `SMSG_TRAINER_BUY_FAILED` | guid; spell; reason u32 (D Group_13) | — | check our sender | — | H |
| `SMSG_SHOW_BANK`, `SMSG_BUY_BANK_SLOT_RESULT`, `CMSG_BUY_BANK_SLOT`, `CMSG_AUTOBANK_ITEM`, `CMSG_AUTOSTORE_BANK_ITEM` | unchanged (D Group_9, 2460/2485) | same | ok | — | H |
| `SMSG_BINDER_CONFIRM`, `SMSG_PLAYERBOUND`, `SMSG_BINDPOINTUPDATE` | unchanged | same | ok | — | H |
| `SMSG_SPIRIT_HEALER_CONFIRM`, `SMSG_AREA_SPIRIT_HEALER_TIME`, `MSG_TABARDVENDOR_ACTIVATE` | unchanged | same | ok | — | H |
| `MSG_LIST_STABLED_PETS` | npc; u8 n; u8 slots; n×(number, entry, level, name, u8 state) (D `Ui/StableInfo.cpp`; TC `NPCHandler.cpp`) | + `loyalty` u32 per pet | wrong list (#18) | drop loyalty | H |

## Taxi

| Packet | 3.3.5a layout | Ours | Impact | Fix | Conf |
|---|---|---|---|---|---|
| `SMSG_SHOWTAXINODES` | u32 show; [guid; node]; mask as `m_nodeMaskSize` u64s, sized from 3.3.5a `TaxiNodes.dbc` (D `CGPlayer_C::ShowTaxiNodes`, `TaxiMapFrame.cpp`) | 16×u32 | ok while the client's mask is ≤ 8 u64 (TC sends 14 u32); extra bytes are ignored | node ids must be 3.3.5a's | M |
| `CMSG_ACTIVATETAXIEXPRESS` | guid; **count; nodes** (D Player_C 1963; TC `HandleActivateTaxiExpressOpcode`) | guid; totalCost; count; nodes | multi-hop flights broken (#10) | 3.3.5a struct | H |
| `CMSG_ACTIVATETAXI`, `SMSG_ACTIVATETAXIREPLY`, `SMSG_TAXINODE_STATUS`, `SMSG_NEW_TAXI_PATH` | unchanged | same | ok | — | H |

## Inventory, equipment, item misc

| Packet | 3.3.5a layout | Ours | Impact | Fix | Conf |
|---|---|---|---|---|---|
| `SMSG_INVENTORY_CHANGE_FAILURE` | u8 result; if ≠ 0: item1; item2; u8 bag; then **level** (for 1 and 87), or src bag guid + slot + dst bag guid (81), or limit category (84, 85, 89) (D Group_9; TC `InventoryChangeFailure::Write`) | level *before* the guids | wrong text (#15) | reorder; 3.3.5a enum (`NONE` = 83, `CANT_BE_DISENCHANTED` = 59, ...) | H |
| `SMSG_ITEM_PUSH_RESULT` | guid; received; created; show; u8 bag; slot; entry; suffix; prop; count; countHeld (D Group_9) | same | ok | — | H |
| `SMSG_ITEM_TIME_UPDATE`, `SMSG_ITEM_ENCHANT_TIME_UPDATE`, `SMSG_ITEM_COOLDOWN`, `SMSG_READ_ITEM_OK/FAILED`, `SMSG_SET_PROFICIENCY`, `SMSG_OPEN_CONTAINER`, `SMSG_DURABILITY_DAMAGE_DEATH` (empty) | unchanged (D Group_18, `Spell_C.cpp`, Group_14) | same | ok | — | H |
| `CMSG_SWAP_ITEM`, `SWAP_INV_ITEM`, `AUTOEQUIP_ITEM(_SLOT)`, `AUTOSTORE_BAG_ITEM`, `READ_ITEM`, `OPEN_ITEM`, `WRAP_ITEM`, `SET_AMMO`, `REPAIR_ITEM` | unchanged (D Player_C 9946–11215) | same | ok | — | H |
| `CMSG_SPLIT_ITEM`, `CMSG_DESTROYITEM` | count is u32 in 3.3.5a (TC `ItemPackets.h`) | u8 (+3 unknown bytes) | ok up to 255 | widen | M |
| `ITEM_FIELD_ENCHANTMENT` slots | 12: perm 0, temp 1, socket 2–4, bonus 5, **prismatic 6**, property 7–11; random property → 9–11, suffix → 7–9 (TC `ItemDefines.h`, `Item.cpp`) | 11 slots, property0 = 8 (`enchantments.d`) | random-property stats wrong (#17) | per-version slots | H |
| `CMSG_SOCKET_GEMS` → `SMSG_SOCKET_GEMS_RESULT` (0x50B) | item + 3 gem guids → item guid; 3 socket enchants; bonus enchant (TC `Item::SendUpdateSockets`; D Group_18 reads 4×u32) | request ok; result never sent | socket UI not refreshed | send the result | H |
| `SMSG_ENCHANTMENTLOG` (0x1D7) | packed target; packed caster; item; enchant (D `UnitCombatLog_C.cpp`; TC `ItemHandler.cpp`) | never sent (in any build) | no "X enchants Y" line | add | H |
| Equipment sets: `SMSG_EQUIPMENT_SET_LIST` (0x4BC), `CMSG_EQUIPMENT_SET_SAVE` (0x4BD), `SMSG_EQUIPMENT_SET_SAVED` (0x137), `CMSG_EQUIPMENT_SET_USE` (0x4D5), `SMSG_EQUIPMENT_SET_USE_RESULT` (0x4D6), `CMSG_DELETEEQUIPMENT_SET` (0x13E) | list: count; ≤10×(packed guid, id, name, icon, 19 packed item guids) (D `Ui/EquipmentManager.cpp`; TC) | missing. Our `SMSG_UPDATE_AURA_DURATION` shares 0x137 with `EQUIPMENT_SET_SAVED` (VERSIONS.md). | equipment manager unusable | new feature plus a table; send an empty list at login | H |
| Item refund: `CMSG_ITEM_REFUND_INFO` (0x4B3, D `CMSG_GET_ITEM_PURCHASE_DATA`: item guid), `SMSG_ITEM_REFUND_INFO_RESPONSE` (0x4B2: guid, money, honor, arena, 5×(item, count), u32 0, time left), `CMSG_ITEM_REFUND` (0x4B4), `SMSG_ITEM_REFUND_RESULT` (0x4B5) | D `OnRefundInfo`, `OnItemRefundResult`; TC `Player::SendRefundInfo`/`RefundItem` | missing | no refunds of extended-cost purchases | later | H |
| Barber: `SMSG_ENABLE_BARBER_SHOP` (0x427, empty), `CMSG_ALTER_APPEARANCE` (hair, colour, facial hair, skin or 0), `SMSG_BARBER_SHOP_RESULT` (0x428, u32) | D `Ui/BarberShop.cpp` | missing (needs the barber chair GO, type 32) | no barber | later | H |
| Inventory slots | 3.3.5a adds currency token slots 118–149 after the keyring (TC `Player.h`) | 2.4.3's | only matters for currency items | with currencies | M |

## Loot

| Packet | 3.3.5a layout | Ours | Impact | Fix | Conf |
|---|---|---|---|---|---|
| `SMSG_LOOT_RESPONSE` | guid; u8 type; if ≠ 0: gold; u8 n (≤18); n×(slot u8, item, count, display, suffix, prop, uiType u8); else u8 error (D `OnLootResponse`; TC `LootResponse::Write`) | same | ok | — | H |
| `SMSG_LOOT_MONEY_NOTIFY` | money; **u8 soleLooter** (D `OnLootMoneyNotify`; TC) | money only | the "your share" vs "you loot" wording is random | append the byte | H |
| `SMSG_LOOT_START_ROLL` | guid; **mapId**; slot; item; suffix; prop; **count**; time; u8 voteMask (D `LootRoll.cpp` 393–413; TC `Group::SendLootStartRoll`) | no mapId/count | roll window wrong (#13) | 3.3.5a layout. The mask `0x0F` offers disenchant, so handle vote 3. | H |
| `SMSG_LOOT_ALL_PASSED` | guid; slot; item; **prop; suffix** (D 472–476; TC) | suffix; prop | wrong item text | swap | H |
| `SMSG_LOOT_ROLL`, `SMSG_LOOT_ROLL_WON`, `SMSG_LOOT_MASTER_LIST`, `SMSG_LOOT_REMOVED`, `SMSG_LOOT_RELEASE_RESPONSE`, `SMSG_LOOT_CLEAR_MONEY` | unchanged (D `LootRoll.cpp` 326–339, 584–591) | same | ok | — | H |
| `SMSG_LOOT_SLOT_CHANGED` (0x4FD), `SMSG_LOOT_ITEM_NOTIFY` (0x164), `SMSG_LOOT_LIST` (0x3F9) | D `OnLootSlotChanged`, `OnLootItemNotify`; TC `Group::SendLooter` | missing | minor: looter display, round robin | later | H |

## Notes for the fix

- Items 1–5 are what a player hits on first contact with quest givers and items. Do them together with the gossip
  edit already in progress. Item 4 is the one that triggers without any dialog open, through creature virtual items.
- The quest fixes need 3.3.5a quest data: min level, reputation rewards, XP id, 6 item requirements, completion
  text. Until it is loaded, zeros are valid on the wire.
- `DialogStatus` serves both the marker packet and the gossip quest icons. 3.3.5a changes only the marker values,
  so map at send time rather than redefining the enum.
