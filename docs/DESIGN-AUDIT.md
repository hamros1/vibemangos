# Design audit: abstraction and elegance (2026-11-29)

A read-only review of the code for missing abstractions, duplication, drift between copies and overlong functions,
in four areas: spells, the world core, persistence and the cluster, gameplay systems and scripts. Tests were left
out. What was already planned is not repeated here: the world context's remaining uses (docs/ARCHITECTURE.md), packets
built outside `dmangos.protocol` (docs/PROTOCOL.md), the cluster hooks' null checks, and the persistence changes
(an owner check in the database, a move that waits at the next node, more frequent saves).

Each finding: where, what is wrong, the abstraction that fixes it, payoff / risk / size. Line numbers are as of
commit 713e022. Counts marked ✓ were checked again by hand.

## A. Bugs and drift the audit found (fix first)

Copies of one rule that have already come apart; each is a behaviour difference, not only a style issue.

1. **A creature's timed cast loses its custom values.** `creatures/casting.d:808`: `updateCasting` calls
   `go(..., CustomValues.init, ...)`; `prepareCast` (612) never kept `custom` for a cast with a cast time. ✓
   Fix: keep the pending cast as the `SpellCast` struct the player already uses (`go(ref SpellCast)`), which holds
   it. Small, low risk. **Fixed** (2026-11-30): the pending cast keeps its values (`castCustom`), handed over with
   the cast to another node (cluster protocol 132); a test in creatures/casting.d fails without it.
2. **Stealth and invisibility: three versions of "hidden".** `map.d:203` counts `MOD_STEALTH` or
   `MOD_INVISIBILITY`; the once-a-second re-check (`map.d:1255`) only `MOD_STEALTH` ✓; the one-way slot
   (`map.d:3421`) adds ghosts and invisible GMs. The slot field `ghost` means "seen one way". Fix: one
   `seenOneWay(const Player)`, the field renamed. Small. **Fixed** (2026-11-30): `hiddenByAura` and `seenOneWay` in
   map.d serve all three; the slot's field is `oneWay`; the re-check covers invisibility (a test fails without it).
3. **Traps spring by three copies with different rearm times.** `traps.d:56` and `effecthandlers.d:807` rearm after
   4 s by default, `traps.d:88` after 1 s ✓. Fix: a typed `TrapData.of(template)` and
   `GameObject.spendTrapCharge(now, defaultCooldown)`, the default decided once (and sourced). Small. **Fixed**
   (2026-11-30): `GameObject.springTrapCharge` for all three; the default, `trapDefaultCooldown`, is 4 s: no 1.12
   source gives it, CMaNGOS's `GameObject::Update` waits 4, the world traps' 1 s had no source.
4. **Crowd control as unit flags: the player's and the creature's rules differ.** The creature recomputes all six
   flags from its auras (`creature.d:972-998`, honouring `PREVENTS_FLEEING`); the player sets them one aura at a
   time (`aurahandlers.d:743-770`, `crowdControlFlag` at 884); "feared" is written out in three places
   (`creature.d:979`, `creatures/ai.d:459`, `crowdcontrol.d:174`) ✓. Fix: `ControlState.of(const ref AuraSet)` with
   `unitFlags()` and `stopsCasting()`, for both. Medium (also the movement auras: below, B5). **Fixed** in part
   (2026-11-30): `AuraSet.crowdControlFlags` and `feared` serve both; a player's flags are worked out again from all
   its auras at each change, and a player's fear is held off by `PREVENTS_FLEEING` as a creature's was (a test). The
   movement auras (B5) are kept apart: a player's are counted move orders it acknowledges, a creature's spline
   modes, so only a three-row table could be shared.
5. **Periodic ticks resolve differently by who bears the aura.** A creature's leech on a player
   (`aurahandlers.d:1261-1277`) and mana leech (1310-1332) are written again beside the general
   `auraapplication.leechTick`/`manaLeechTick`, without the heal modifier, combat entry, damage procs or threat; the
   heal/energize ticks exist twice with different caps. Fix: one `periodicTick(ref Caster, UnitRef bearer, ...)`.
   Medium risk (numbers change where the copies differ). **Fixed** in part (2026-11-30): a creature's leech and mana leech on a player,
   the creature here, go through `auraapplication.leechTick`/`manaLeechTick` as any caster's (combat entry, threat,
   damage procs, the heal back by the heal rules; a physical drain less armor first). Numbers change as CMaNGOS's
   single tick would have them. The heal and energize ticks' caps are left.
6. **Effect categories are hand lists that disagree.** The weapon-damage sets (`creatures/casting.d:45`, 1347,
   `spellhandlers.d:4788`, 4803 without `weaponPercentDamage`, `spells/casting.d:506`) and the "deals damage" sets
   (`harmlessHitProcs` vs `landedWithoutDamageProcs`). Fix: a `spelltraits` module of compile-time tables
   (`spells/effects.d:127` already builds one), each divergence decided once. Low risk. **In part** (2026-11-30): the
   weapon-damage set is `isWeaponDamage` (spells/ids.d), used by the six copies. The one divergence, decided: a
   player's spell of normalized weapon damage at an enemy on another node is handed off like the other three
   (it was left out of `isPlayerHandoffSpell`, though the same weapon damage code serves all four). The two
   "deals damage" proc sets are one `dealsDamage` too: a harmful spell of environmental damage procs as its hits,
   not as one dealing none (it was missing there).
7. **Hostility is computed about six ways,** some group-aware and some not (`Caster.hostileTo`,
   `classspells.hostileTo`, `spellEnemy`, `enemyPlayer`, `assistable`, inline `canAttack` with `sameGroup` in
   `checkTarget`): a cast's hit roll and its proc checks can disagree about one target. Fix: one
   `SpellRelation spellRelation(UnitRef)` on `Caster`. Medium. **In part** (2026-11-30): the two `hostileTo` (the caster's, the class
   spells') are group-aware as the target checks are, so a group member in a free-for-all is no enemy to a hit
   roll or a proc either. One `spellRelation` is left.
8. **The far teleport leaves the world by a different list.** `leaveWorld` (`inworld.d:78`), the far branch of
   `teleportTo` (`teleport.d:299`) and `migrateTo` (`inworld.d:331`) each call their own subset of the parts'
   leave steps; the far teleport skips three (`dueling.end`, `releaseNpcCharm`, `taxi.onLeave`): to check whether on
   purpose. (The structural fix is C1.) **Fixed** (2026-11-30): it ended the duel already; not on purpose, the other
   three: an NPC's charm released, a flight ended, a Silithyst dropped, before the player leaves the map.
9. **"Can I send" means two things in the cluster bridge.** `ClusterNode.sendTo` does not check a closing link;
   12 bridge wrappers do; `sendPeriodicResult` and `sendScriptQuestCredit` call `sendTo` directly. Fix:
   `ClusterNode.trySend` and one generic bridge `send`. Low risk; one explicit decision. **Fixed** (2026-11-30):
   `ClusterNode.canSend` / `trySend` (linked, not closing). Decision: a sender with a fallback (the 13 wrappers that
   return whether it went, and the mind vision request) uses `trySend`; one without (a periodic result, a script's
   quest credit, replication) keeps `sendTo`, as a closing link's queue may still be flushed.
10. **Schema creation is scattered, with a transaction hazard kept by memory.** About 28 `prepare*` in two styles
    (eager in `prepareLedger`, lazy with ready flags at each method; some both, some neither). A lazy `CREATE
    TABLE` reached from a queued write would commit the write ledger's transaction; a failed `prepareLedger` only
    turns the ledger off. Fix: one `immutable SchemaTable[]` applied at start-up before the writer, a failure
    stopping it. Low-medium risk, a safety gain. **Fixed** in part (2026-11-30): the writer makes every table of the
    characters database before its first write (`CharacterStatements.prepareSchema`, from `prepareLedger`), and a
    failure stops the server, as without its ledger a write would be neither recorded nor fenced by its character.
    The world catalog's and the battlegroup lease's tables (other databases) are still made where used. **Fixed**
    (2026-12-18): numbered migrations made at start-up before anything reads the database, under a named lock
    (`dmangos.world.data.database.schema`); the world catalog's table is the world migration 0035's.

## B. Mechanical, high payoff, low risk

1. **Spell attribute bits are magic numbers** declared at each use: the channelled bits `0x04 | 0x40` 15 times ✓,
   `noImmunities = 0x20000000` defined 7 times ✓, 133 local `enum uint x = 0x...`; `preventionType == 1`,
   `spellFamilyName == 11` beside existing enums; "is a player's guid" as `guid <= uint.max` 13 times ✓. Fix:
   `SpellAttr`/`SpellAttrEx..Ex3` enums and predicates on `SpellInfo` (`isChannelled`, `ignoresImmunities`, ...),
   `isPlayerGuid`. About 150 sites. **In part** (2026-11-30): `SpellInfo.isChannelled` and `ignoresImmunities`
   (every channelled and no-immunities test), `isPlayerGuid` (all 15; a guid of 0 is not a player's, where three
   tests without a zero check counted it as one); `usesRangedSlot` (declared twice under two names) and
   `noResurrectTimer` (twice). The other bits, declared once each with their client name beside them, are left.
2. **Flag constants redeclared** instead of their enums: creature extra flags (8 places), NPC flags beside `NpcFlag`
   (3), spawn flags, `releaseTimer`, `skillUnarmed`; class ids beside `PlayerClass`; the team links 469/67 three
   times. Fix: `CreatureExtraFlag`, `SpawnFlag`, and the existing enums used. **In part** (2026-11-30): `CreatureExtraFlag`
   (creature.d), its eight local copies gone. The team factions 469/67: `allianceTeamFaction`, `hordeTeamFaction`
   and `teamFaction(Team)` beside `Team` (clientdata.d), for the conditions, graveyards, battlegrounds, world PvP.
3. **Raid script kit copied into 7 modules:** `where`, `between` and `retry = 400.msecs` each 7 times ✓; the
   `encounterOf` string mixin in four diverged versions. Fix: `dmangos.scripting.encounter` (helpers, an `Interval`,
   one encounter component; watch the script layout fingerprint). **In part** (2026-11-30): `where`, `between` and `retry` are
   `dmangos.scripting.encounter`'s, imported by the seven raids. The four `encounterOf` mixins are left.
4. **"Cast, else retry" by hand about 121 times** in the scripts. Fix: `Schedule.retry(step, result, onOk,
   onFail = 400.msecs)` and `castAtRandomPlayer(spell)`. **Kept** (2026-11-30): most are one line already
   (`steps.after(step, cast == ok ? next : retry)`); a helper would save little.
5. **The movement auras (water walk, feather fall, hover) as two hand lists** (player `moveorders.d:257-282`, creature
   `creature.d:930`). Fix: one `movementAuras` table, with A4.
6. **`Position` has no geometry:** three private `distanceSquared`, one `distance` that returns the square
   (`scourgelayout.d:37`), about 21 inline `(a.x - b.x) ^^ 2`. Fix: `distanceSq`, `distanceSq2d` on `Position`.
   **Done** (2026-11-30): on `Position` and the scripts' `Location`; 96 written-out distances use them. Those on
   other types (database rows, vectors, cluster messages) are left as they are.
7. **`GameObjectTemplate.data[24]` read by raw index about 100 times.** Fix: typed views (`TrapData`, chest, goober,
   door) as `RitualData.of` already does, and `type` as `GameObjectType`. **In part** (2026-11-30):
   `GameObjectTemplate.trap` (`TrapData`) and `.chest` (`ChestData`), used where those fields were read by index
   (traps, gathering, exhausted chests, recovery); the door's, goober's and the other types' are left. **Done**
   (2026-12-01): every type the server reads has a view, its members named and ordered as CMaNGOS's `GameObjectInfo`
   union (mangos-classic `GameObject.h`): `door`, `button`, `questGiver`, `chair`, `spellFocus`, `goober`,
   `transport`, `camera`, `moTransport` (`ShipData`), `spellCaster`, `meetingStone`, `fishingHole`; no engine code
   reads the data by index (the tests and two data fixes write it). An elevator's `pause` and `startOpen` were read one
   index too high (data1, data2; they are data0, data1): every elevator's are 0 in the data, so nothing changes now.
8. **`MySqlWorldDatabase` forwards 149 methods by hand** where its siblings (`fencing.d`, `writebehind.d`) generate
   theirs. Fix: a forwarding mixin over the interface; the record structs into their own module. About 300 lines.
   **Done** in part (2026-11-30): `MySqlWorldDatabase` is `AutoImplement` over `MySqlWorldDatabaseBase`, which
   keeps only the methods doing more than one statement's work; 186 forwarders gone. The records stay.
9. **The six id kinds spelled out as fields** (`GuidCounters`, `IdReport`, six `raise` calls twice). Fix: arrays
   indexed by `IdKind` (wire-compatible: plaindata writes static arrays without a length).
10. **Smaller:** `AuraSet.has` and `hasType` are one query under two names (**done**: `has`); `fighter()`'s aura tail is written for
    players and creatures alike (**done** in part: `Fighter.stealthFrom` beside `invisibilityFrom` and
    `attackerChancesFrom`, for both); the battleground exit portals and early winners are copied (3 and 2 times; the portals **done**: `Battleground.exitPortal`);
    `scriptGiveItem` copies `giveItem` (**done**: it calls it); "active ban" SQL in the login and world servers (**done**: `banInForceSql` and its parts, auth/accounts.d); `Creature` takes a
    `MotionWorld` and casts it to `Map` 12 times (5 for a method the interface has). **In part** (2026-11-30): the four
    casts made only to flush the creature call `MotionWorld.flushCreature`; the rest need the map itself.

## C. Structural (larger, one part at a time)

1. **Character's parts have no common lifecycle.** The leave sequences (A8), save and load lists that do not mirror
   each other, and about 20 handoff write/read pairs that must stay in order across `migrateTo` and `arrive`;
   `private` does not bind across the mixins. Fix: an interface `CharacterPart { leaving(Departure); save(); load();
   writeHandoff(); readHandoff(); }` in one declared order, the stateful mixins (spells, pets, loot, death) made
   part classes. High payoff, high risk: one part at a time. **In part** (2026-11-30): the saved records beside the
   character's row are one list (`character/records.d`: `Record`, each record's read and save in one `final switch`
   each, so neither can be left out), read in its order at login (in three groups, as its packets need them) and at
   an arrival (all at once; an arrival read the auras before the cooldowns, login the cooldowns first), and saved by
   the periodic save and on leaving (two lists before). Logging out and a far teleport end the same things through one `leaveMap` (an NPC's charm, a flight, a Silithyst, loot, spells, a trade, a duel, the pet, a companion), in one order. What a move to another node carries after its header is one list too (`Carried` in `session/inworld.d`: 16 parts, each part's write and read one `final switch` each, read in three stages around entering the world), the bytes unchanged. The 24 part classes reach back into Character through `me` for 238 distinct members (rituals and the surroundings 20 each, the taxi 19): `tools/harness/reach-lint.py` holds each part's count and names, only ever lowered, until each takes what it needs at construction. Death is a part now (`Character.death`, the pilot): its timer, corpse and offered resurrection its own, its 37 members of Character in the record (their names the list of what to hand it). Loot is the second (`Character.looting`, 24 members; Character keeps the four `Looter` methods as one-line forwards; `conditionMet(uint)` went to the NPC services beside its overload). Lifecycle interfaces were not added: the three tables (`Record`, `Leaving`, `Carried`) already give each sequence one order the compiler checks, and an interface would rename methods without removing a table. The battleground mixin is the third (`Character.battlefield`, `Battlefield`: 36 members). (2026-12-01) Every mixin but the lifecycle is a part now: the effects, NPC services, quests, script hooks, auras,
   class rules, pets and their auras, spells, the physical classes, honor, bags, the GM commands and targets, and from
   the in-world mixin the chat, tickets, queries, client settings, movement and a GM's session; 53 part classes,
   Character's own names down from 1 081 to 118. Three mixins stay: logging in (`CharacterLogin`), the saved records
   (`SavedRecords`) and the in-world lifecycle (arriving, moving between nodes, leaving, logging out: 33 members). What
   every part uses on the player stays Character's (`inventory`, `flushInventory`, the system messages, `gmLog`, the
   selection). Then the world services Character held for its parts (the context and its roles, groups, the cluster
   hooks, ids, ships, scripts, dungeons, battlegrounds...) went to each part at construction, and state only one part
   uses moved into it (the GM's cheats to `gmSession`, the flood counters to `chat`, the zone checks to `explorer`,
   the movement checkpoint to `movement`, the order counter and a spell's pull to `moveOrders`, the teleport under way
   to `travel`): the parts reach 623 members of Character (were 796). What they still reach is the player itself
   (`player`, `deliver`, `map`, `flushPlayerChanges`) and each other (`me.spells`, `me.auras`): Character is the
   registry the parts find each other through, and handing each part its peers would need a second construction
   step for the cycles (spells and auras use each other) without removing a dependency. The visibility pass tried
   each part member as `private`, then as `package`, with every module compiled with its unittests: 37 are private,
   135 `package`; the other 583 are used from other modules through the part, the parts' API to each other. **Done**
   as far as it goes; the record still only lowers.
2. **The cluster's message dispatch is a 513-line if-chain** ✓ (47 `if (type == MessageType.X)` ✓ in
   `ClusterNode.received`; also `replicate` and `session`), and a replication message is written in about five
   places (the handler interface's 45 methods, 12 send wrappers, 20 receive forwarders). Fix: dispatch generated from
   `messageStructs!()` with a receive attribute (the sender rules as its values), as `net/dispatch.d` does for client
   opcodes; control-plane messages stay hand-written. Goes with the single-node cluster work. **In part**
   (2026-11-30): the 18 messages that only go to the replication handler carry `@ToReplication` and are dispatched
   from `messageStructs!()` (cluster/node.d); the rest of the chain, which checks more than "is there a handler",
   stays.
3. **Hand-rolled positional serialization of handoffs and recovery state:** the player handoff (`inworld.d:365-542`,
   17 `ArrivalAction` fields one by one, the header re-parsed twice), spell and pet recovery headers (about 12
   places), three encoders mixed. Fix: `HandoffHeader`, `RecoveryHeader`, `ChannelSnapshot` structs through
   `plaindata` (whose layout check catches two builds that disagree). **In part** (2026-11-30): the player handoff's header is two plain-data structs around its movement
   block (`HandoffAccount`, `HandoffCarried`: the arrival action, the dungeon entry, the client, the speeds), one
   `encode` and one `decode` for some 90 lines written and read by hand (cluster protocol 133). The parts' own
   handoffs after it, and the spell and pet recovery headers, are left.
4. **Rows mapped by position 202 times** in `character/store.d` though a typed `select!` with `@Column` exists; the aura
   tables' load and save differ (plain `INSERT` without a transaction for characters, `INSERT IGNORE` in one for
   pets); "replace an owner's rows" hand-written five times. Fix: `@Column` records, `replaceOwned!(T, table,
   owner)`, `scalar!`. Table by table, tested on the real database. Goes with the persistence work. **In part**
   (2026-11-30): the character's and the pet's auras are replaced by one `replaceAuras`, in a transaction, a
   duplicate row skipped (a character's was inserted plainly: one duplicate refused the whole save).
5. **Overlong functions doing several jobs:** player `go` (`spellhandlers.d:2989`, 565 lines; its target selection a
   185-line chain), creature `go` (374), `teleportTo` (251, with `transferAbortNotFound` declared five times beside
   `TransferAbortReason`), `updateVisibility` (217), `executeScriptCommand` (390, a `uint` command beside the
   `ScriptCommand` enum), `ClusterNode.updateOwnership` (130, four jobs), `Writer.run` (150, five levels deep),
   `handleMessageChat` (140, four switches over the chat type), `bringPet` (140, 12 parameters). Fix: split by phase
   on one context struct each; **In part** (2026-12-01): the player's `go` is nine phases on a `GoState` (`checkGo`,
   `payForCast`, `findNamedCreatures`, `pickTargets`, `targetsOf`, `rollHits`, `commitCast`, `showCast`, `applyEffects`,
   `goOnChanneling`, `finishCast`); the player and creature `go` share their target resolution first (duplicated blocks
   listed in the spells review: named-creature routing, aura-effect masks, display targets, miss logs). **Done**
   (2026-12-01) for the list above: the creature `go` is nine phases on a `CreatureGo` (`aimChannel` .. `finishGo`);
   `executeScriptCommand` dispatches to one function per command (`talkCommand` ..) taking a `ScriptCall` by value;
   `teleportTo` is `mayGo`, `enterOnHost`, `moveToOwner`, `pickInstance`, `teleportNear`, `teleportFar` (the five
   aborts one `refuse`); `updateVisibility` is `updateEye`, `updatePlayerSight`, `updateObjectSight`;
   `handleMessageChat` is `flooding`, `muted`, `spokenLanguage`, `sendChat`; `Writer.run` is `takeBatch`, `writeOne`,
   `abandon`, `batchDone`; `updateOwnership` is `coordinate`, `announceRegions`, `forgetAnsweredReleases`,
   `sendReleases`; `bringPet` was under the limit already. `tools/harness/length-lint.py` holds the 29 functions still
   over 120 lines (tools/harness/length-uses.txt, only lowered; a new one fails). The longest left are tables, not
   sequences: `applyEffect` (one short arm per effect), `ClusterNode.received` (the message dispatch, C2) and the
   world's `main`.
6. **Battleground teams are bare `ubyte`s with opposite encodings** (team 0 = Alliance, winner 0 = Horde), 52
   parameters, about 75 side-indexed arrays; Arathi Basin keeps its bases as parallel arrays and writes the contest
   transition three times. Fix: `enum Team`, `Winner`, `PerTeam!T`, a shared `CapturePoint` (keeping the stored
   layout). **In part** (2026-11-30): `Winner` (the Horde 0, as the scoreboard has it) and `Side` (the Alliance 0, the
   copies' index; `dmangos.world.data.clientdata.Team` is a third encoding) type the winner everywhere and the
   team in `Battleground`'s and Warsong Gulch's calls, a stored or indexed byte converted by `sideOf`. Left: the
   queue's message structs (a cluster protocol change), Alterac's owners (a third value, neutral), the per-team
   arrays and Arathi Basin's bases.
7. **Hidden fields as implicit parameters** (`effectCustom`, `procAuraSpell`, `castCombo`), saved and restored
   differently by each path. Fix: pass `ref const SpellCast` to the class hooks.
8. **Smaller structural:** two proc engines (creatures' has no cooldown or PPM; docs/SPELLS.md already says so);
   three chain-jump algorithms; crash checkpoint requests as ten bespoke signals; GM commands' target selection by
   hand 77 times (the dispatcher could inject `Selected!Creature`); per-command traits of `dbscripts` spread over
   three switches; the region handover's state over five maps; `PlayerMessage.opcode` meaning three things;
   `MemoryWorldDatabase` (2 000 lines of test double) in a production module.

## D. High risk: only with a reason

- `ClusterNode`'s role state and its two election mechanisms in one flat field list (29 `quorumId` branches; the
  legacy standby takeover beside quorum terms). A `CoordinatorState` and an authority-source interface would help,
  and dropping the legacy standby path (if quorum mode supersedes it) is the largest simplification; that is the
  owner's call.
- Merging the cluster bridge's six per-account maps into one record.

## Looked at and justified

`applyEffect`'s exhaustive `final switch`; `stacksAcrossCasters` (a rules table mirroring its source); `UnitRef`'s
switches (the one-unit-core design); the fencing and queued-write machinery (generated, checked at compile time); the
quorum pre-filter; one ordered `PlayerMessage` stream; the GM command catalog and Naxxramas' door table; the quest
arrays (they mirror the 1.12 schema).
