# 2.4.3 survey, slice 1: movement and the world

Repo state: HEAD `ae9fcbfc`. The references were downloaded to `scratchpad/w1/`: CMaNGOS-tbc and CMaNGOS-classic
(`tbc_*`, `cl_*`: Unit.cpp/.h, Object.h, MovementHandler, packet_builder, MoveSplineFlag.h, TaxiHandler, Taxi.cpp,
Player.cpp/.h, WorldSession.cpp, Weather.cpp/.h, QueryHandler, Creature.cpp/.h, Corpse, GameObject, DynamicObject,
ObjectGuid.h, SpellAuras, SpellEffects, Opcodes.h/.cpp) and OregonCore (`or_*`: Object.cpp, MovementHandler,
packet_builder, Opcodes.cpp, QueryHandler, WorldSession). When I say "both cores", I mean CMaNGOS-tbc and OregonCore.

Ordered by severity. Impact codes: **crash** = crash or disconnect, **display** = wrong display, **missing** =
feature missing, **harmless**.

---

## A. Differences, high impact

### A1. MovementInfo on a transport: 2.4.3 adds the transport time
- **ours**: `world/objects/movement.d:136` (read) and `:164` (write). With `onTransport` set, we read and write the
  guid (uint64) and the offset (4 floats), and nothing else.
- **2.4.3**: guid u64, offset x/y/z/o, then **u32 t_time**. After that come the pitch, fallTime, jump and spline
  elevation as before. Sources: CMaNGOS-tbc `MovementInfo::Read/Write` (Unit.cpp:222-310); classic has no t_time.
- **impact**: **crash/display**. On a ship, zeppelin or elevator, every client move is misparsed. The transport time
  is read as fallTime, which can cause fall damage on MSG_MOVE_FALL_LAND. Every following field shifts by 4 bytes, so
  the jump data is garbage. Each relay we send to other 2.4.3 clients is 4 bytes short and shifted. Their clients
  misread it: the player jitters on the boat, or the client errors. The same struct goes into create blocks, so a
  player on a ship seen at creation is affected too.
- **size**: S. Add `uint transportTime` under `static if (tbc)` in both read and write.

### A2. Shapeshift form is in the wrong byte; vis/misc flags moved
- **ours**:
  - `spells/aurahandlers.d:586` writes the form to `UNIT_FIELD_BYTES_1` byte 2.
  - These read it from there: `character/player.d:1227`, `talenthandlers.d:363`, `spellhandlers.d:2735`,
    `taxihandlers.d:173,248`.
  - `spells/auras.d:583-584` puts "untrackable" in `UNIT_FIELD_BYTES_1` byte 3.
- **2.4.3**:
  - `UNIT_FIELD_BYTES_1` = [0] stand state, [1] pet loyalty/talent points, **[2] vis flags** (ghost 0x01, creep 0x02,
    untrackable 0x04), **[3] misc flags** (always stand 0x01, fly anim 0x02).
  - `UNIT_FIELD_BYTES_2` = [0] sheath, [1] debuff limit, [2] pet flags (rename 0x01, abandon 0x02), **[3] shapeshift
    form**.
  - Source: CMaNGOS-tbc Unit.h:71-150 (`UNIT_BYTES_*_OFFSET_*`, `UnitVisFlags`, `UnitMiscFlags`). Classic has the form
    at BYTES_1[2] and the vis flags at BYTES_1[3]; its own comment says "shapeshift form in tbc" at BYTES_2[3].
- **impact**: **display**. In 2.4.3 every form id is read as vis flags. Cat (1), battle stance (17) and bear (5) set
  GHOST; bear and stealth (30) also set UNTRACKABLE/CREEP. Players in a stance or form can look like ghosts or be
  untrackable to others. The client's own form logic gets no form, so stance and form action bars and the stealth bar
  are wrong. Untrackable never works.
- Ghosts: CMaNGOS-tbc `BuildPlayerRepop` sets BYTES_1[3] = ALWAYS_STAND (Player.cpp:4611) and clears it on
  resurrection.
- **size**: M. Add a version-chosen accessor for "form" (BYTES_2[3] in 2.4.3) and for the vis/misc bytes, then update
  the callers and tests.

### A3. NPC weapons: the virtual item info bytes moved
- **ours**: `creatures/creature.d:629-635`. INFO_0 = class | subclass<<8 | material<<16 | inventoryType<<24, and
  INFO_1 = sheath.
- **2.4.3**: INFO_0 = class, subclass, **unk0** (`item_template.Unk0`), material. INFO_1 = **inventoryType** (byte 0),
  **sheath** (byte 1). Source: CMaNGOS-tbc Creature.h:563-569 and `Creature::SetVirtualItem` (Creature.cpp:2899-2904).
  The classic layout is ours.
- **impact**: **display**. NPC weapons get the wrong attach point or are hidden: a shield shows as a weapon, the sheath
  is wrong, a bow is held as a sword. This is the likeliest reason NPCs look "odd".
- **size**: S for the byte layout. It is M if TBC-DB's `creature_equip_template` holds item entries rather than raw
  display/info, in which case the loader must look up the item.

### A4. SMSG_GAMEOBJECT_QUERY_RESPONSE: 2.4.3 adds two strings and the size
- **ours**: `world/session/queries.d:167-186`. Entry, type, display, name, 3 empty names, icon, data[24].
- **2.4.3**: entry, type, displayId, name, 3×u8 0, **IconName cstr, castBarCaption/openingText cstr, closingText/unk
  cstr**, data[24] u32, **float size**. Both cores agree: CMaNGOS-tbc QueryHandler.cpp:257-266 and OregonCore
  QueryHandler.cpp:232-241.
- **impact**: **display**. The client reads the data block 2 bytes off and the size past the end, so it gets 0 or
  garbage. Game objects can come out with the wrong size, even zero (invisible), with wrong data such as lock or
  quest IDs, and with odd click behaviour. This is the likeliest reason objects are odd or invisible.
- **size**: S. TBC-DB has `size` and `CastBarCaption` columns.
- Not my file but the same story: **SMSG_CREATURE_QUERY_RESPONSE** (`queries.d:141-164`). 2.4.3 adds IconName (a
  cstr after the subname), sends **4 display ids** instead of 1 id + a u16 civilian, then float health multiplier,
  float power multiplier and u8 racial leader. Both cores agree. Without it the client reads the type flags from the
  icon string position, so names, types, elite frames and cursors are wrong. Reported here because it explains odd
  NPCs; the query slice owns it.

### A5. CMSG_SUMMON_RESPONSE: 2.4.3 adds an "agree" byte
- **ours**: `protocol/teleport.d:106` `ClientSummonResponse { ulong summoner; }`, used by
  `objects/rituals.d:488-489`. Its comment says "1.12 sends nothing when it declines", so any response is taken as
  accept.
- **2.4.3**: guid u64, **u8 agree**. Sources: CMaNGOS-tbc `HandleSummonResponseOpcode` (`SummonIfPossible(agree, …)`)
  and OregonCore MovementHandler.cpp:584-585.
- **impact**: **display/behaviour**. Clicking "Decline" summons the player anyway.
- **size**: S.

### A6. Ships: the MO_TRANSPORT high guid is 0x1FC0 in 2.4.3
- **ours**: `world/objects/package.d:36` `moTransport = 0x8000`, used by `transports.d:352,527` and `update.d:212`.
- **2.4.3**: `HIGHGUID_MO_TRANSPORT = 0x1FC0` ("blizz 1FC0"). Classic has 0x8000. `HIGHGUID_TRANSPORT` (the GO
  elevator type) is 0xF120, against classic's 0x6000, but both CMaNGOS cores create elevators as plain 0xF110 GOs as
  we do. Source: CMaNGOS-tbc ObjectGuid.h:65-70.
- **impact**: **display/crash risk**. The 2.4.3 client gets its object type from the high guid. A ship guid it does
  not know can mean the ship is not shown or not ridable, and the transport guid in movement then names an unknown
  object.
- **size**: S. Use `isTbc ? 0x1FC0 : 0x8000` and check `highGuidOf` users.

### A7. SMSG_SHOWTAXINODES and the taxi mask: 16 words in 2.4.3
- **ours**: `protocol/taxi.d:28-37` `const uint[8] mask`, `character/playercreate.d:66` `taxiMaskSize = 8`, and
  `store.d:153`, which loads at most 8 words.
- **2.4.3**: `TaxiMaskSize 16`, so `AppendTaximaskTo` writes 16 u32. Sources: CMaNGOS-tbc DBCStructure.h:1420 and
  Taxi.cpp:322. The rest of the packet (u32 1, guid, curloc) is the same.
- **impact**: **display**. The flight map reads 32 bytes past the end, and Outland nodes with an id ≥ 256 can never be
  learned or flown to.
- **size**: M. It touches the packet, the character data, the DB text column and the cheat command.

### A8. SMSG_MONSTER_MOVE linear path: 2.4.3 sends offsets from the midpoint, one per point
- **ours**: `protocol/movement.d:240-252`. Count = offsets kept + 1, the destination, then for each middle point
  `destination − point`. Offsets under √0.5 yd are **skipped**.
- **2.4.3**: count = `pointCount − 3` (the real points after the start), the destination, then for **every** middle
  point `packXYZ(middle − point)` with `middle = (start + destination)/2`. Nothing is skipped. CMaNGOS-tbc
  `WriteLinearPath` (packet_builder.cpp) and OregonCore packet_builder.cpp:73-91 are identical.
  - Cores disagree for 1.12: CMaNGOS-classic uses destination-relative offsets with skipping, which is ours.
  - Both 2.4.3 cores use the midpoint.
- The common part (start, id, facing type and value, flags | Runmode, duration) and the Catmull-Rom/flying path
  (count + raw points) are the same as ours.
- **impact**: **display**. Creatures walking paths with 3 or more points (waypoints, mmap paths, chases around
  corners) go through wrong intermediate points or zig-zag. Two-point moves are not affected.
- **size**: S. Needs checking with a real client.

### A9. Flying (flying mounts, flight form, can-fly) is missing
- **ours**:
  - There is no MoveOrder for can-fly. The opcode enum lacks SMSG_MOVE_SET_CAN_FLY 0x343, SMSG_MOVE_UNSET_CAN_FLY
    0x344, CMSG_MOVE_SET_CAN_FLY_ACK 0x345, CMSG_MOVE_SET_FLY 0x346, MSG_MOVE_START_ASCEND 0x359, MSG_MOVE_STOP_ASCEND
    0x35A, MSG_MOVE_START_DESCEND 0x3A7, MSG_MOVE_UPDATE_CAN_FLY 0x3AD, SMSG_SPLINE_MOVE_SET_FLYING 0x421,
    SMSG_SPLINE_MOVE_UNSET_FLYING 0x422, SMSG_SPLINE_SET_FLIGHT_SPEED 0x385 and SMSG_SPLINE_SET_FLIGHT_BACK_SPEED
    0x386.
  - `movementOpcodes` (opcodes.d:764-780, with `static assert(length == 21)`) therefore has no ascend or descend.
  - The speed check (`movementhandlers.d:283`) allows only max(run, swim).
- **2.4.3**:
  - `Unit::SetCanFly` (Unit.cpp:13215) sends a counted order to a player: packed guid + u32 counter on
    SMSG_MOVE_SET_CAN_FLY/UNSET.
  - For a creature it sends packed guid on SMSG_SPLINE_MOVE_SET_FLYING/UNSET.
  - The ack is CMSG_MOVE_SET_CAN_FLY_ACK: guid u64, counter, MovementInfo, u32 applied (same as the other flag acks),
    relayed as MSG_MOVE_UPDATE_CAN_FLY with packed guid + MovementInfo. Sources: `HandleMoveFlagChangeOpcode` and
    OregonCore `HandleMoveFlyModeChangeAckOpcode`.
  - CMSG_MOVE_SET_FLY and CMSG_MOVE_CHNG_TRANSPORT are taken as movement but **not relayed**
    (`HandleMovementOpcodes`).
  - START/STOP_ASCEND and START_DESCEND are ordinary relayed moves. Both cores agree on all of these opcodes.
  - Auras 201 (FLY) and 206-211 (flight speed) call SetCanFly (SpellAuras.cpp:4473-4484, 6464).
- **impact**: **missing**. Flying mounts and flight form do not work. Ascend/descend packets are ignored, so others
  see no vertical start or stop. A player who does fly would fail the speed check and be put back.
- **size**: L for the whole feature: the order and ack, the relay, the auras, the speed check using flight speed when
  the flying flag is set, fall/landing while flying, and flyable-area rules (Outland map 530 only, AreaTable flags).
  The opcodes and relay alone are S.

### A10. SMSG_TRANSFER_ABORTED: 2.4.3 adds the map
- **ours**: `protocol/teleport.d:112-115` sends only `u8 reason`. `ServerTransferAborted` (`:50-54`) is the same.
- **2.4.3**:
  - u32 mapId, u8 reason.
  - For `TRANSFER_ABORT_INSUF_EXPAN_LVL` (6) and `TRANSFER_ABORT_DIFFICULTY` (7), plus u8 arg (expansion or
    difficulty).
  - Reasons 0-3 and 5 have no extra byte. Any other reason gets u8 0.
  - Source: CMaNGOS-tbc `WorldSession::SendTransferAborted` (WorldSession.cpp:1134-1156), reasons in Player.h:615-621.
    Classic is u8 only.
- **impact**: **display**. The client reads 5 bytes from a 1-byte packet, so the "instance is full" and similar
  messages are wrong or missing.
- **size**: S. Pass the map in; add reasons 6 and 7.

### A11. SMSG_WEATHER: 2.4.3 sends a state, not a type, and no sound
- **ours**: `protocol/worldstate.d:69-77` sends u32 type (0-3), float grade, **u32 sound**, u8 0.
- **2.4.3**: u32 **WeatherState**, float grade, u8 0. The state comes from type and grade (`GetWeatherState`, CMaNGOS-tbc
  Weather.cpp:238-277):

  | weather | grade < 0.40 | grade < 0.70 | otherwise |
  |---|---|---|---|
  | rain | 3 | 4 | 5 |
  | snow | 6 | 7 | 8 |
  | sandstorm | 22 | 41 | 42 |

  - Fine is 0; any grade < 0.27 also gives fine.
  - Thunders is 86 and black rain is 90.
  - Source: Weather.h:39-50.
- **impact**: **display**. Weather shows as the wrong kind or not at all: type 1 "rain" is not a valid state.
- **size**: S. `events/weather.d:150` builds it.

---

## B. Differences, lower impact

### B1. Create block: the low and high guid values
- **ours**: `protocol/update.d:129-134`. The low guid of a non-living object is `cast(uint) guid`; for a GO this
  includes the low byte of its entry at bits 24-31. The high guid is `cast(uint)(guid >> 32)`: 0xF110EEEE for a GO,
  0x40000000 for an item, 0xF1010000 for a corpse.
- **2.4.3**: both cores write the high guid as the **16-bit** high part (0xF110, 0x4000, 0xF101): CMaNGOS-tbc
  `GetObjectGuid().GetHigh()` and OregonCore `GUID_HIPART`.
  - Low guid: CMaNGOS-tbc writes the 24-bit counter.
  - OregonCore writes the low 32 bits, entry byte included, which is ours.
  - **Cores disagree on the low guid.**
  - The constants for units and players (0xB, 0x15/0x8) and the 0 high value for living objects match.
- **impact**: **harmless**, as far as known. Sources: CMaNGOS-tbc Object.cpp:312-357, OregonCore Object.cpp:383-424.
- **size**: S. Change the high part to `guid >> 48`.

### B2. UPDATEFLAG_HAS_ATTACKING_TARGET is never written
- **ours**: `update.d:91-92` passes 0x04 through to the wire but never writes its packed guid.
- **2.4.3**: a packed guid of the victim follows the high guid (Object.cpp:359-366). Classic is the same.
- **impact**: **harmless today**, since no caller sets `attackingTarget`. It becomes a crash trap if one ever does.
- **size**: S. Assert or implement.

### B3. CMSG_MOVE_SPLINE_DONE
- **ours**: `taxihandlers.d:156` ignores the body. Fine.
- **2.4.3**: MovementInfo, then u32 counter. 1.12 had an extra u32.
- **impact**: **harmless**.

### B4. SMSG_RAID_INSTANCE_INFO entries
- **ours**: `protocol/instance.d:15-19` sends count 0 only, since binds are not kept.
- **2.4.3**: each entry is mapId, resetTime, instanceId, **u32 index**. The index is new; classic has 3 u32s. Source:
  CMaNGOS-tbc Player.cpp:16569-16583.
- **impact**: **harmless now**. Needed once binds exist.
- **size**: S.

### B5. Leaving a transport
- **2.4.3**: the client sends `ONTRANSPORT` with an **empty transport guid** and the world position as the offset.
  CMaNGOS-tbc clears the flag and the transport data (`ProcessMovementInfo`, MovementHandler.cpp:870-876). Classic does
  not.
- **ours**: `movementhandlers.d` `takeMovement` treats it as "on transport". It skips the speed check and relays it
  with guid 0 to others.
- **impact**: **display**, minor.
- **size**: S.

### B6. UNIT_FIELD_BYTES_2 byte 1: works by coincidence
- **ours**: `creature.d:1858` (0x10 "auras" flag), `player.d:1480` (0x08 | 0x20), `pethandlers.d:38` (0x08 | 0x10),
  `guardians.d:27` (0x08 | 0x20).
- **2.4.3**: this byte is the **debuff limit**: 16 for creatures, 40 for anything player-controlled (Creature.cpp:530,
  Player.cpp:809).
  - Creatures get 0x10 = 16 and players and guardians get 0x28 = 40, so both are right by luck.
  - Pets get 0x18 = 24, which should be 40.
- **impact**: **display**. Pets show at most 24 debuffs.
- **size**: S. Name the values per version.

### B7. Pet rename/abandon flags and UNIT_FLAG 0x08000000
- 1.12 puts pet rename/abandon in UNIT_FLAG 0x10/0x20. In 2.4.3 those bits mean evading/preparation, and
  rename/abandon move to BYTES_2[2] (0x01/0x02).
- 1.12 `aurasVisible` (0x08000000) is MOUNT in 2.4.3.
- **impact**: **display**, for pets and Detect Magic targets.
- **size**: S. This belongs to the pet/spell slices; noted for completeness.

### B8. Time sync is sent once only
- **ours**: `charscreen.d:531` sends one `SMSG_TIME_SYNC_REQ(0)`. The response is taken and not used
  (`charscreen.d:48`).
- **2.4.3**: CMaNGOS-tbc sends it again after 5 s and then every 10 s (WorldSession.cpp:544-549, 1348-1359). It resets
  the counter and resends on every add to a map, far teleports included (Player.cpp:19905-19906).
- **impact**: **harmless/display**. Client-time drift goes unchecked. Relayed movement timestamps are server times, so
  others' interpolation can be a little off.
- **size**: S.

### B9. UNIT_FIELD_BYTES_1[3] for ghosts
- See A2. 2.4.3 sets ALWAYS_STAND on release and clears it on resurrection.
- **impact**: **display**. A ghost can sit.
- **size**: S.

### B10. NPC flags (cross-slice)
- **ours**: `npchandlers.d:19-36` uses the 1.12 values.
- **2.4.3**:
  - gossip 0x1, questgiver 0x2, trainer 0x10 (class trainer 0x20, profession 0x40), vendor 0x80 (ammo 0x100, food
    0x200, poison 0x400, reagent 0x800), repair 0x1000.
  - flightmaster 0x2000, spirit healer 0x4000, spirit guide 0x8000, innkeeper 0x10000, banker 0x20000, petitioner
    0x40000, tabard 0x80000.
  - battlemaster 0x100000, auctioneer 0x200000, stable 0x400000, guild banker 0x800000.
- TBC-DB stores the 2.4.3 values, so every NPC-type check is wrong. A flight master (0x2000) is taken as a stable
  master. This is the NPC slice's, but it explains NPCs that are "odd" to talk to.

---

## C. Checked and identical (2.4.3 = 1.12 = ours)

### Update packets
- SMSG_UPDATE_OBJECT / SMSG_COMPRESSED_UPDATE_OBJECT framing: u32 count, u8 hasTransport, blocks; over 100 bytes it is
  zlib-compressed with a u32 raw size first. The out-of-range block (type 4, u32 n, packed guids) and the block types
  0-5 are the same.
- The values block is the same: u8 mask words, the mask, then the values.
- Create block for living objects:
  - Flags: 0x70 for units and other players, 0x71 for self. This matches CMaNGOS-tbc Unit `HIGHGUID|LIVING|HAS_POSITION`.
  - 8 speeds in the order walk, run, runBack, swim, swimBack, flight, flightBack, turn.
  - The spline create part is the same (flags, facing, timePassed, duration, id, nodes, points, final destination).
    Our extra start point, a 1.12 crash workaround, is harmless.
- Create block for GOs, corpses and dynamic objects:
  - Flags 0x58: lowGuid | highGuid | hasPosition.
  - Ship GOs add 0x02 and the u32 transport time last.
- SMSG_DESTROY_OBJECT: u64 guid.
- The movement flag values (Object.h:726-757) match `MovementFlags`. flags2 is u8. The pitch is read when swimming or
  flying. The jump data comes with FALLING 0x1000 and the spline elevation with 0x04000000.

### Movement orders, acks and relays
- SMSG_FORCE_MOVE_ROOT/UNROOT, SMSG_MOVE_WATER_WALK/LAND_WALK, SMSG_MOVE_FEATHER_FALL/NORMAL_FALL and
  SMSG_MOVE_SET_HOVER/UNSET_HOVER are packed guid + u32 counter.
- SMSG_FORCE_*_SPEED_CHANGE is packed guid, counter, float, with the run-only u8 already done.
- The ack layouts are the same:
  - CMSG_FORCE_*_SPEED_CHANGE_ACK: u64 guid, counter, MovementInfo, float.
  - The root/unroot acks and CMSG_MOVE_KNOCK_BACK_ACK: guid, counter, MovementInfo.
  - The water walk, feather fall and hover acks: guid, counter, MovementInfo, u32.
- The relays are the same:
  - MSG_MOVE_SET_*_SPEED: packed guid, MovementInfo, float.
  - MSG_MOVE_ROOT/UNROOT and MSG_MOVE_WATER_WALK/FEATHER_FALL/HOVER: packed guid, MovementInfo.
  - MSG_MOVE_KNOCK_BACK: + cos, sin, xy, z.
- SMSG_MOVE_KNOCK_BACK: packed guid, counter, cos, sin, h, -v.
- SMSG_SPLINE_MOVE_ROOT/UNROOT/WATER_WALK/LAND_WALK/FEATHER_FALL/NORMAL_FALL/SET_HOVER/UNSET_HOVER are packed guid
  only. SMSG_SPLINE_SET_WALK/RUN_SPEED is packed guid + float.
- SMSG_MONSTER_MOVE: the common part and the stop form (pos, id, u8 1); the spline flag values (MoveSplineFlag.h is
  the same as 1.12).
- MSG_MOVE_TELEPORT_ACK: from the server, packed guid, counter, MovementInfo; from the client, u64 guid, counter,
  time. MSG_MOVE_TELEPORT is the same.
- SMSG_CLIENT_CONTROL_UPDATE and CMSG_SET_ACTIVE_MOVER (u64) are the same.

### Teleports
- SMSG_TRANSFER_PENDING: map, plus a ship's entry and the current map. SMSG_NEW_WORLD: map, x, y, z, o.
- MSG_MOVE_WORLDPORT_ACK is empty.
- CMSG_AREATRIGGER, CMSG_WORLD_TELEPORT, SMSG_AREA_TRIGGER_MESSAGE and SMSG_SUMMON_REQUEST (guid, area, ms) are the
  same.

### Taxi
- SMSG_TAXINODE_STATUS, SMSG_NEW_TAXI_PATH and SMSG_ACTIVATETAXIREPLY are the same.
- CMSG_ACTIVATETAXI, CMSG_ACTIVATETAXIEXPRESS, CMSG_TAXINODE_STATUS_QUERY and CMSG_TAXIQUERYAVAILABLENODES are the
  same.

### Death
- MSG_CORPSE_QUERY (both forms), SMSG_CORPSE_RECLAIM_DELAY, SMSG_RESURRECT_REQUEST and SMSG_PLAYER_SKINNED are the
  same.
- CMSG_RESURRECT_RESPONSE, CMSG_RECLAIM_CORPSE and CMSG_SPIRIT_HEALER_ACTIVATE are the same. CMSG_REPOP_REQUEST adds a
  u8 in 2.4.3; our handler takes no body, which is fine.
- The corpse create flags and the CORPSE_FIELD_BYTES_1/2 content are the same.
- SMSG_DURABILITY_DAMAGE_DEATH is the same.

### World
- SMSG_UPDATE_WORLD_STATE is the same. SMSG_INIT_WORLD_STATES with the area is already done.
- SMSG_PLAY_SOUND, SMSG_PLAY_MUSIC and SMSG_NOTIFICATION are the same.
- SMSG_START_MIRROR_TIMER and SMSG_STOP_MIRROR_TIMER are the same.

### Instances
- SMSG_RAID_INSTANCE_MESSAGE, SMSG_INSTANCE_RESET, SMSG_INSTANCE_RESET_FAILED and SMSG_RAID_GROUP_ONLY are the same.
- CMSG_RESET_INSTANCES and CMSG_REQUEST_RAID_INFO are the same.

### Game objects
- SMSG_GAMEOBJECT_CUSTOM_ANIM, SMSG_GAMEOBJECT_PAGETEXT, SMSG_GAMEOBJECT_SPAWN_ANIM_OBSOLETE, SMSG_FISH_NOT_HOOKED
  and SMSG_FISH_ESCAPED are the same.
- CMSG_GAMEOBJ_USE and CMSG_GAMEOBJECT_QUERY (request) are the same.
- The GAMEOBJECT_* field layout is the same in both tables.

### Units
- SMSG_STANDSTATE_UPDATE, CMSG_STANDSTATECHANGE and SMSG_MOUNTSPECIAL_ANIM are the same.
- UNIT_FIELD_FLAGS and UNIT_DYNAMIC_FLAGS values are the same, apart from B7.
- The BYTES_0 layout, BYTES_1[0..1] and BYTES_2[0] are the same.

### Opcode numbers
- Every opcode we define in this area has the same number in CMaNGOS-tbc Opcodes.h; I compared all of them.

---

## D. Client opcodes 2.4.3 sends in this area that we do not handle

| opcode | what the cores do | size |
|---|---|---|
| MSG_MOVE_START_ASCEND 0x359, MSG_MOVE_STOP_ASCEND 0x35A, MSG_MOVE_START_DESCEND 0x3A7 | ordinary moves, relayed (not in our enum) | S |
| CMSG_MOVE_SET_FLY 0x346 | taken as a move, not relayed | S |
| CMSG_MOVE_CHNG_TRANSPORT 0x38D | taken as a move (boarding or leaving), not relayed | S |
| CMSG_MOVE_SET_CAN_FLY_ACK 0x345 | flag ack, relayed as MSG_MOVE_UPDATE_CAN_FLY | S (with A9) |
| CMSG_FORCE_FLIGHT_SPEED_CHANGE_ACK, CMSG_FORCE_FLIGHT_BACK_SPEED_CHANGE_ACK | already in `speedAckOpcodes`; check only | - |
| MSG_SET_DUNGEON_DIFFICULTY 0x329 (client to server) | u32 mode: sets the normal/heroic choice; group leader only; not inside an instance | M |
| CMSG_CANCEL_MOUNT_AURA 0x375 | removes the mount auras (right-click dismount) | S |
| CMSG_MOVE_TIME_SKIPPED 0x2CE, CMSG_MOVE_NOT_ACTIVE_MOVER 0x2D1, CMSG_FAR_SIGHT | not handled in 1.12 either; not new | - |
| CMSG_SET_TAXI_BENCHMARK_MODE 0x389 | debug only | harmless |
| CMSG_TIME_SYNC_RESP | handled (taken, not used) | - |

---

## E. 2.4.3 features in this area we have nothing for

| feature | size |
|---|---|
| Flying: mounts, flight form, can-fly order and ack, flight speed auras 206-211, aura 201, SMSG_SPLINE_MOVE_SET_FLYING for creatures, flyable-area rules, the speed check, falls while flying | L |
| Heroic difficulty: per-difficulty instance binds and lockouts, MSG_SET_DUNGEON_DIFFICULTY handling, SMSG_INSTANCE_DIFFICULTY on map change, TRANSFER_ABORT_DIFFICULTY, `areatrigger_teleport` heroic keys and quests, heroic resets (daily heroic, raid schedule) | L |
| The raid info index field and the new instance packets: SMSG_UPDATE_LAST_INSTANCE, SMSG_INSTANCE_SAVE_CREATED, SMSG_RESET_FAILED_NOTIFY (u32 map, new in 2.4.3) | S |
| SMSG_DEATH_RELEASE_LOC: the spirit healer's position on the minimap after release (u32 map, x, y, z; −1 to clear) | S |
| Periodic time sync and its clock delta | S |
| Outland world states: outdoor PvP (Hellfire, Zangarmarsh, Terokkar, Nagrand, Halaa), shown with SMSG_INIT_WORLD_STATES and SMSG_UPDATE_WORLD_STATE | L |
| Creature flying-anim misc flag (BYTES_1[3] 0x02) and SMSG_SPLINE_SET_SWIM/FLIGHT/TURN speeds for creatures (`splineSpeed` asserts walk/run only) | S |
| SMSG_MONSTER_MOVE_TRANSPORT (creatures on ships) | M |
| CMSG_CANCEL_MOUNT_AURA | S |

---

## Summary
1. Crash or misparse class: on transports, MovementInfo lacks 2.4.3's u32 transport time (A1). Fix this first; it
   breaks every ship or elevator ride and every relay to others.
2. Why NPCs and objects look odd: shapeshift form and vis flags are in the wrong bytes (A2: stances and forms show as
   ghosts), NPC weapon info bytes moved (A3), and the GO and creature query responses lack 2.4.3's strings, size and
   display ids (A4). TBC-DB's npc flags are read with 1.12 meanings (B10).
3. Wrong layouts, all S: CMSG_SUMMON_RESPONSE's agree byte (declining summons you, A5), the ship high guid 0x1FC0
   (A6), SMSG_TRANSFER_ABORTED's map (A10), and SMSG_WEATHER's state with no sound (A11). Two are M or S: the 16-word
   taxi mask (A7, M) and midpoint-relative monster-move offsets (A8, S).
4. Missing features: flying, which is L (the can-fly order and ack, ascend/descend and other new opcodes, the flight
   speed check), and heroic difficulty with binds, which is L.
5. Identical and needing no work: update framing, create flags, speeds order, spline create, orders, acks and relays,
   teleport, death, mirror timers, world states, instance messages and GO animations. Opcode numbers in this area all
   match.
