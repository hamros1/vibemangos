# 2.4.3: what differs, and the order to do it in

A survey on 2026-12-02 compared every part of the server with the 2.4.3 cores: CMaNGOS-tbc, cross-checked with OregonCore
and SunstriderCore, plus the 2.4.3 client's own DBC files for the rules. Its six reports are in `docs/tbc-survey/`:

| report | covers |
|---|---|
| [1-world](tbc-survey/1-world.md) | movement, object updates, teleport, taxi, death, instances, world states, game objects |
| [2-spells](tbc-survey/2-spells.md) | spells and combat on the wire; spell effect, aura and target ids |
| [3-npc-items](tbc-survey/3-npc-items.md) | queries, gossip, trainers, vendors, quests, items, inventory, auction, mail, trade |
| [4-social-pvp](tbc-survey/4-social-pvp.md) | chat channels, guild, group, social, tickets, battlegrounds, arenas, session leftovers |
| [5-opcodes-enums](tbc-survey/5-opcodes-enums.md) | every opcode number and handler; every enum the client reads |
| [6-rules-data](tbc-survey/6-rules-data.md) | game rules and data: level 70, stats and ratings, spells' data, items, XP, maps |

Each entry there names our code (file:line), the 2.4.3 layout or rule and where it was read, its impact, and its size: S under
an hour, M a day or so, L several days.

**Clean, needs nothing:**
- **Opcodes:** every opcode number in the 2.4.3 build matches CMaNGOS-tbc.
- **Wire basics:** the packet framing, the update packet's framing and create flags, the speed and root orders and their
  acknowledgements, teleports, death and mirror timers.
- **Packet groups:** world states, instance messages, logout, account data, tutorials, guild query and events, raid icons and
  rolls.
- **Enums:** about 60 wire enums, among them inventory, buy and sell, mail, auction, trade, loot, guild, channel, taxi, duel,
  pet and trainer results.

The four phases below hold the rest.

## Phase 1: what crashes, disconnects or blocks basic play

Do these first, in roughly this order. Each is mostly S; the phase is about a week.

1. **Casting.** No spell works in 2.4.3 today:
   - What the client sends: the target mask is 32 bits. `CMSG_CAST_SPELL` gains a cast count byte, and `CMSG_USE_ITEM`
     gains that byte and the item's guid.
   - What we send back: `SMSG_SPELL_START` gains the cast count and `SMSG_SPELL_GO` a timestamp. `SMSG_CAST_RESULT` loses
     its status byte, so a success reads as "You are in combat".
   - The `SpellCastResult` enum is renumbered (about 75 values, 24 new).
   - Channel start and update, spell delayed and failed-other gain packed guids. The spell cooldown packet gains a flags
     byte. (2)
2. **NPC flags.** 12 bits of `NpcFlag` moved, so vendors, flight masters, banks, auctioneers and stables are refused on
   TBC-DB's NPCs. (5, 1-B10)
3. **Quests:**
   - Every quest giver packet has the 1.12 layout: details, offer reward, request items, quest query, complete, status.
   - The quest status is a byte, renumbered: available 6, reward 8.
   - The quest log is 25 slots of 4 fields; our code assumes 20 slots of 3 in about ten places. (3, 5)
4. **Trainers and vendors.** TBC-DB lists the learned spells themselves and `trainerLesson` drops those rows, so trainer
   lists come out nearly empty. Each vendor line gains an 8th word, the extended cost. (3)
5. **Inventory slots:**
   - The bank goes from 24 to 28 slots, and from 6 to 7 bags.
   - Buyback and the keyring move; the keyring has 32 slots.
   - `BagFamily` is a bit mask.
   - Enchantment slots go from 7 to 11 (sockets 2–4, random property moves 3→6). (3, 5, 6)
6. **Movement on transports.** `MovementInfo` lacks 2.4.3's transport time word, so every move on a ship or elevator is
   misread, and relayed 4 bytes short. The transport high guid is 0x1FC0. (1)
7. **What units look like:**
   - The shapeshift form moved to `UNIT_FIELD_BYTES_2` byte 3, and byte 2 of `BYTES_1` holds the vis flags.
   - `UnitFlags.aurasVisible` means "mounted" in 2.4.3.
   - The creature weapon info bytes moved.
   - Aura slots are 56, of them 40 positive, with a byte of flags each; ours are 48/32, so debuffs show as buffs.
   - The creature and game object query responses gain 2.4.3's strings, size, models and multipliers. (1, 2, 3, 5)
8. **Group.**
   - Party member stats have a 2-byte status and 8-byte aura masks; the pet bits moved. As it stands the client misreads
     it, a crash risk.
   - `SMSG_GROUP_LIST` gains a group guid, subgroups and the difficulty.
   - `PartyResult` is shifted by one from 3 up. (4, 5)
9. **Chat channels and battlegrounds:**
   - Joining or leaving a channel sends a channel id and two bytes before the name.
   - Battleground queueing uses BattlemasterList ids, not maps; `CMSG_BATTLEFIELD_PORT` is a new 9-byte layout.
   - The status and list packets carry an 8-byte battleground descriptor. (4)
10. **Level 70.** The level cap and `PLAYER_FIELD_MAX_LEVEL`; creature stats from the right expansion's columns (Outland
    creatures are far too weak today). Auctions of 12 and 48 hours are refused today. (6, 3)
11. **Maps for 2.4.3.** `data-2.4.3` has no maps, vmaps or mmaps for any map, Outland's 530 included, where Blood Elves
    and Draenei start. Run the extractor for them. (6)

## Phase 2: what the client shows wrong

Each item is S unless marked; the phase is a few days.

- **Who you meet:** the name query's declined-names byte; `SMSG_WHO`'s gender byte; the friend-added note; the guild
  roster's bank rights per rank and gender per member.
- **Results and codes:**
  - Name results 0x4A–0x57, with a successful rename 0x00.
  - `ChatTag` GM 3→4; the guild's all-rights value 0xDF1FF.
  - `SMSG_TRANSFER_ABORTED` with the map first.
  - `CMSG_SUMMON_RESPONSE`'s agree byte (declining summons you today).
- **World:**
  - Weather sends a state, not a type, and no sound.
  - The taxi mask is 16 words (M).
  - `SMSG_SET_FACTION_STANDING` starts with a float.
  - `MSG_PVP_LOG_DATA`: a type byte, damage and healing, no rank.
- **Combat log:**
  - The school is a mask in four packets.
  - The damage shield, instakill, dispel and heal logs gain fields.
  - `SMSG_LOG_XPGAIN` gains a trailing byte; loot gains the random suffix.
- **Economy:**
  - Auction lines: 6 enchantment triples, flags, the trailing 300.
  - Mail: several items per letter (M).
  - Trade: a trade id and socket enchantments.
  - Petitions: the leading word in the offer, and the query response.
- **Smaller packets:**
  - GM ticket create has no category byte.
  - The ready check is three opcodes.
  - The pet's debuff limit byte is 0x28.
  - The pet name query gains declined names.
- **Meeting stones** are summoning stones in 2.4.3: turn our meeting-stone queue off under `isTbc`.
- **Stubs:** cheap no-op handlers for the client opcodes that only need an answer or silence: voice, LFG auto-join,
  keep-alive, the multiple quest status query, destroying a totem, cancelling a mount or a temporary enchantment.

## Phase 3: rules that switch with the version

From the 2.4.3 DBC files first, and the cores to cross-check them. The phase is two to three weeks.

- **Stats.** Load the 10 gt tables: crit, dodge, spell crit, health and mana regen, armor above 59, glance, rage. 2.4's mana
  regen is sqrt(int)×spirit. S each.
- **XP and levels:**
  - The grey level is level−9 at 60 and up.
  - Kill XP gains +235 for Outland content.
  - Quest XP divisors change for quest levels 61–65 and up.
  - Rested XP.
- **Smaller rules:**
  - Diminishing returns: 17 groups and a 10 s PvP cap. Check this against a primary source, because VERSIONS.md says 12 s.
  - Read mail lasts 30 days; the auction deposit counts in 12-hour units.
  - The Draenei language (35).
  - The glance chance is 1% per point.
  - Ghost entrances and reset times can come from 2.4.3's own `Map.dbc`.
- **Spells' data:**
  - Read Spell.dbc's columns we skip: `EffectMiscValueB`, `TotemCategory`, AttributesEx5/6 and the aura-state-not columns.
  - Summons: every 2.4.3 summon is effect 28 with SummonProperties (totems, companions, guardians, Water Elemental) (M–L).
  - The 18 new targets: Blizzard and Arcane Missiles hit nothing today (M).
  - The 20 new effects and 52 new aura types, in the order their spells are used (L in all).
  - The class scripts: 342 class spells changed family flags, and some hard-coded ids are different spells in 2.4.3, so the
    scripts need a table per version (M–L).
  - Pet scaling auras (M). Pet loyalty and training points still exist in 2.4.3; pet talents do not (3.0).

**Status (2026-12-03).** Done: the gt tables (crit, dodge, spell crit, regen, armor, glance, rage), the grey level,
Outland kill XP, the quest XP divisors, rested XP (unchanged), the diminishing returns groups (the PvP cap is 10 s,
CMaNGOS-tbc's; still to check), read mail's 30 days, the auction lengths and deposit, the Draenei language, the ghost
entrances and reset times from Map.dbc, `EffectMiscValueB`, the summons through SummonProperties, the channelled
targets, the new effects and aura types as their spells come (`applyTbcEffect`, the auras named in `spells/ids.d`),
the class scripts' 2.4.3 ids and family flags found so far (`spells/classspells.d`). Not yet: pet scaling (the passive auras 34902 and the others, whose
amounts are a core's estimates: they want primary sources first), `TotemCategory` and AttributesEx5/6.

## Phase 4: 2.x's own features

Each is its own project. Roughly in the order players meet them:

| feature | size | status |
|---|---|---|
| flying (mounts, flight form, the can-fly order, ascend/descend) | M | done (phase 3) |
| combat ratings, expertise, resilience, haste | L | done, with MOD_RATING_FROM_STAT (220) and the attackers' crit damage auras (203–205) |
| sockets, gems, meta gems, Jewelcrafting, Prospecting | L | sockets and gems done (`CMSG_SOCKET_GEMS`, the sockets' bonus); a meta gem works while its condition holds (`SpellItemEnchantmentCondition.dbc`); Prospecting done; a unique item or gem is worn once (2.4.3's errors 67, 76) |
| random suffix items | M | done |
| extended cost vendors (honor, arena points, badges) | M | done; a personal arena rating is refused until arena teams exist |
| honor as a currency, no ranks | M–L | done; the kill formula is the two cores' estimate |
| daily quests | M | done |
| titles | M | done: known and chosen, a quest's title, the highest lifetime PvP rank's (CharTitles 1–28; patch 2.0.1: "Players may display their highest lifetime rank title"). The arena seasons' titles are a game master's to give (`.character settitle`) when a season ends |
| heroic difficulty, binds per difficulty | L | done: the difficulty (`MSG_SET_DUNGEON_DIFFICULTY`, the group's), heroic copies with their `spawnMask` and `HeroicEntry` templates, binds per difficulty, daily lockouts, the portal's level 70, keys and quest. A heroic copy resets as a normal dungeon's until a creature that binds dies there, then it is locked till its daily reset and those inside bound to it. A difficulty change reaches the group's members on every node (the group's broadcast, and its state) |
| arena teams, charters, queue, rating, points | L | teams and charters done: a charter bought from an arena organizer (80, 120, 200 gold), signed by one fewer than the team's size, turned in with its banner; the query, stats, roster, invitations (to a player on any node of the realm), leaving, removing, disbanding, a new captain, inspection; the members' team fields. The teams are kept with the guilds (one change at a time across a cluster), on their own realm. The queue and matches done: an arena battlemaster queues a 2v2, 3v3 or 5v5 skirmish (alone or as a group) or a rated match (the group as its team, by its rating or its members' average 150+ below); the queue is the battlegroup's, so sides of any faction and realm meet; a skirmish side is one faction's groups adding up to the size, a rated match two teams within 150 (any after 10 minutes: the cores' defaults). A match goes to Nagrand, Blade's Edge or the Ruins of Lordaeron: a minute's countdown under Arena Preparation, the side with nobody alive loses; no honor, no marks, no Deserter. A rated result moves both teams' ratings and their fighters' (Elo, K = 32), written to each team's realm and applied there; the scoreboard shows the teams' ratings. The weekly arena points done. Leaving a rated match's invitation (declining it, letting it run out, logging out) costs the player's own rating against the other team's and counts a game; the team's own rating stays (CMaNGOS-tbc and TrinityCore 3.3.5 agree; no Blizzard source found). Not yet: the arenas' own doors and buffs checked on the real client, a team kept from leaving while it is queued |
| guild bank | L | done: tabs bought and named, gold put in and taken (a rank's right and gold a day), items put in, taken (a rank's items a day per tab) and moved within the bank, each rank's rights per tab, the logs, the tabs' texts. Repairs paid from the bank's gold (the rank's repair right, its gold a day). A whole stack moved onto a different item in the bags, or the other way, trades places with it (both rights, and one of the day's items) |
| the LFG tool | L | the list, the wishes, "looking for more", the comment and the status done; auto join and auto fill (dungeons and heroic dungeons only, one faction, a leader or a player alone filling, the group made without an invitation) done; the LookingForGroup channel only for a listed player (staff exempt), who leaves it when no longer listed, done. To check with the real client: a row's level as 32 bits |

## To check with the real client

These are points where the cores disagree, or where only the client can say:
- Monster move path offsets: relative to the midpoint, one per point. Both 2.4.3 cores agree; the client has the last word.
- The `SMSG_CHARACTER_LOGIN_FAILED` codes: CMaNGOS-tbc uses 1–8; OregonCore defines 0x40 and up but never sends them.
- The diminishing returns PvP cap: 10 s or 12 s.

## How each phase is tested

The 2.4.3 load generator (`-version=ClientTbc`) runs at every full check. Each fix in phases 1 and 2 adds what it touches to
that bot's script: a cast, a gossip, a vendor, a quest. Each phase ends with a session on the real client.
