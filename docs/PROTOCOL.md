# The client protocol seam

dmangos serves the 1.12.1 client (build 5875). Later client versions (2.4.3, 3.3.5) are meant to be added beside it
in this one codebase, not in a fork: the engine, the cluster, the scripting and the harness are the same for all of
them. What differs by client version is kept behind a seam. This document says where the seam is and the rules
that keep it. 1.12 is the reference build; 2.4.3 and 3.3.5a build from the same source (`-version=ClientTbc`,
`-version=ClientWotlk`; docs/VERSIONS.md).

## What differs by client version

- **Packets:** opcode numbers, packet layouts, the movement block, the auth handshake; on the login server, the
  logon proof's reply, the realm list's entries and the builds (`dmangos.protocol.grunt`, the login protocol).
- **Update fields:** each field's slot and size (`updatefields.d`, generated per build). Game code already reaches
  fields by name only (`get!UNIT_FIELD_HEALTH`), so a second build is a second table.
- **Client data:** the DBC formats (`clientdata.d`'s format strings).
- **Database schemas:** CMaNGOS-classic's columns; tbc and wotlk differ (docs/VERSIONS.md compares 1.12 and 2.4.3).
- **Rules:** what changed between patches (docs/FORMULAS.md and RULES-AUDIT.md say which patch each source covers).
- **Content:** the scripts of each expansion's places, as modules on the one script API (docs/SCRIPTING.md).

## The packet rule

Game code says *what* to tell a client; the protocol package says *how*, in bytes.

- A server packet is built by a function of `dmangos.protocol` that takes game values and returns a `Packet`: its
  opcode and its body together. Game code hands the `Packet` to a sink (`deliver`, `sendToObservers`, ...).
- Game code does not name server opcodes and does not write packet bytes (`ByteWriter`) itself.
- A client packet is read by a parser of `dmangos.protocol` into a typed request; handlers take the request.

So a second client version is a second implementation of the protocol package's functions, with the same
signatures. How a realm picks its client version is decided when the second version is added.

## Migration

The packets move group by group (chat, combat log, spells, movement, loot, quests, ...), each group one verified
commit that changes no bytes: the tests and chaos scenarios, which read the 1.12 bytes, prove it. A group is done
when no game module names its opcodes. Once all are done, `check.sh` enforces the rule (as it enforces that no
engine module imports a script module).

**Where a packet lives:** in the module of its subject (spells, items, chat, movement, queries, ...), never in the
module of where it is first sent (the login, a GM command). The first move kept `world/session/packets.d`'s sections and
so had a "GM" module holding a learned spell and an item pushed, and a "login" one holding the initial spells and the
factions; they were regrouped by subject (2026-11-29): `query` (names, items, creatures, game objects, the time),
`client` (action buttons and bars, tutorials, the zone), `update` (object updates, an object destroyed), `unit`
(stand state, the selection), `reputation`, `instance` (saved raids), `auction`; `login` keeps only what the login
sequence alone sends.

**Enforced** (2026-11-29): no game module sends a server opcode itself (`tools/harness/protocol-lint.py`, run by
`check.sh`): every server packet is built by `dmangos.protocol`. An opcode compared (`== Opcode.X`, `case
Opcode.X:`) is a client packet tested, and stays until the typed requests. A ratchet keeps the `ByteWriter`s outside
the package from growing (tools/harness/protocol-uses.txt, only ever lowered): most are state serialized for a
handoff or a checkpoint, not packets, and go to typed structs with the persistence work (docs/DESIGN-AUDIT.md, C3).
(Client opcodes, `CMSG_*`, are the typed requests' step.)

**Client requests.** A handler takes its request as a struct of the subject's protocol module (`ClientGuildName`,
`ClientMailAction`, ...), deserialized by the dispatcher (`dmangos.net.dispatch`), not a `ByteReader`: so the layout
of what a client sends is the protocol's too. `@MaxLength(n)` bounds a client's string, `@Optional` marks the fields
it may leave out at the end (`dmangos.serialization`). One struct serves the requests of one shape (a mail acted on,
a quest at a quest giver); a field a client may leave out and whose absence means something is `@Optional
Nullable!T`; a layout that depends on what came before has its own `read` (`readsItself`: a pet's one or two
buttons). Enforced (2026-11-30): no game handler takes a `ByteReader` (`protocol-lint.py`); the login server's
handlers read theirs, its protocol being `dmangos.protocol.grunt`'s alone. A request too short for its struct is
malformed, and the session disconnects it, as before for any read past the end. Still in `dmangos.world`: the spell
targets' layout (`SpellTargets.read`, world/spells/casting.d), the movement block's (world/objects/movement.d).

Done so far:

- chat (`dmangos.protocol.chat`: `SMSG_MESSAGECHAT`);
- spells (`dmangos.protocol.spell`: `SMSG_CAST_RESULT`, `SMSG_SPELL_START`, `SMSG_SPELL_GO`, `SMSG_SPELL_FAILURE`,
  and the combat log's `SMSG_SPELLNONMELEEDAMAGELOG`, `SMSG_SPELLHEALLOG`, `SMSG_SPELLENERGIZELOG`,
  `SMSG_SPELLLOGEXECUTE`, `SMSG_SPELLLOGMISS`);
- melee and the rest of the combat log (`dmangos.protocol.combat`: `SMSG_ATTACKERSTATEUPDATE`, `SMSG_ATTACKSTART`,
  `SMSG_ATTACKSTOP`, the four `SMSG_ATTACKSWING_*` errors, `SMSG_SPELLDAMAGESHIELD`, `SMSG_SPELLDISPELLOG`,
  `SMSG_PERIODICAURALOG`, `SMSG_ENVIRONMENTALDAMAGELOG`, `SMSG_PARTYKILLLOG`, `SMSG_DURABILITY_DAMAGE_DEATH`);
- loot (`dmangos.protocol.loot`: the window, its errors, slots and coins taken, the master's list, the rolls);
- object updates (`update`: the update packet's blocks, the movement part, `UpdateData` and `UpdatePacket` with its
  compression, moved from world/objects/package.d, which imports them publicly; `UpdatePacket.packet` chooses the plain or the
  compressed opcode), the values part of a block (`writeValues`: `UpdateValues` says which slots a viewer is told,
  as a mask, the protocol writes them) and a walk's spline in a create block (`writeSplineCreate`, from
  world/objects/spline.d). What the update packets still take from the build is its field table (`updatefields.d`,
  generated: each field's slot and size), the one table per build of "What differs by client version";
- the scattered rest: the honor inspection, a zone attacked and the defense channel (`battleground`), the talent
  reset and a feign death resisted (`spell`), the spirit healer, the raid's group check (`instance`, moved from
  world/character/homebind.d), a pet's mode, a rename (`charscreen`), a page or spawn animation (`gameobject`), combat
  cancelled, and the structs already there for the gossip's end, the cinematic, the summons, the stand state and
  the server message; a `WorldSession` takes a `Packet`;
- trading (a new `trade` module), the meeting stone (`group`, its structs moved from world/social/meetingstone.d), item
  cooldowns and timers (`item`), the weather (`worldstate.weather`; world/events/weather.d hands out `Packet`s);
- chat channels (`channel`: a channel's notices, `channelNotify`, moved from world/social/channel.d, and its member list), a
  quest shared (`quest.questPushResult`), an aura's duration and the talents' spell modifiers (`spell`);
- flight masters (a new `taxi` module) and reputation (`reputation`: the list, a faction shown, standings changed,
  the forced reactions);
- the casting's own packets (`spell`: a school's lockout, a cast pushed back, a channel's start and updates, an
  instant kill, cooldowns cleared and begun, auto-repeat stopped) and game objects (a new `gameobject` module: a
  custom animation, fishing's misses);
- what a player in the world asks and is told (world/session/inworld.d): page texts and item names (`query`), reading an
  item (`item`), dungeon resets (`instance`), account data (`client`), a mount's rearing and inspection (`unit`),
  text emotes (`chat`), the GM tickets (a new `ticket` module), and every movement relayed to onlookers
  (`movement.movementRelay`);
- teleports (`dmangos.protocol.teleport`: a refusal, a crossing's loading screen; the near teleport's order and what
  others see of it are `movement`'s), death (`dmangos.protocol.death`: the corpse, its reclaim delay, a resurrection
  offered, skinning), the mirror timers (`dmangos.protocol.environment`) and a raid's reset warning (`instance`);
- groups (`dmangos.protocol.group`: the group list as a member sees it, the leader, removal and disbanding, the raid
  target icons, the ready check, and the member stats, moved from world/social/group.d);
- mail (`dmangos.protocol.mail`: the mailbox's list and results, a letter's text, new mail) and auctions
  (`dmangos.protocol.auction`: the window, its lists (one encoding of an auction line), results and notifications);
- battlegrounds (`dmangos.protocol.battleground`: the queue's status and list, a group's joining, players joining
  and leaving, the scoreboard from its rows, the minimap's positions from the rules' marks, honor gained, the
  spirit healer's pulse); the queue sends `Packet`s;
- pets (`dmangos.protocol.pet`: the bar and spellbook, the name, the stable, the results of taming, feeding,
  renaming and untraining), a creature's reaction (`aiReaction`, combat) and the client's control of a unit
  (`clientControlUpdate`, movement);
- friends and ignores (`dmangos.protocol.social`: the two lists, a friend's status);
- movement (`dmangos.protocol.movement`): game code names what happens, a `MoveOrder` (root, water walk, feather
  fall, hover, and their ends), a `SplineMode` (a creature's), a `MoveType`'s speed, a walk under way or a stop;
  the module chooses the opcodes (the orders, the acknowledgements a handler takes, what others are told) and lays
  out the bytes, so another client version's movement is another implementation of this module. The create
  block's movement (`writeSplineCreate`, `MovementInfo.write`) is still `dmangos.world`'s;
- world states, sounds and notifications (`dmangos.protocol.worldstate`: a zone's world states and a change of
  one, a sound or music, a notification); a `GroupDirectory.deliverTo` of a `Packet`;
- duels (`dmangos.protocol.duel`: the challenge, the countdown, the bounds, the end and its winner), and every
  one-shot emote as `packet(ServerEmote(...))` (duels, critical wounds, waypoints, scripts, players' emotes);
- guilds (`dmangos.protocol.guild`: the guild's query, info, roster, events and command results; invitations;
  charters; the tabard designer);
- quests (`dmangos.protocol.quest`: a giver's mark, list, details, request and reward; the log's query and updates;
  the refusals). Item display ids reach it through a lookup the caller passes, so the package needs no world data.

The typed packet structs (client requests and `ServerPacket`s) are the package's too (moved 2026-11-29, as they
were): `dmangos.protocol.session` (the auth handshake, the keep-alive), `charscreen`, `login`, `inworld`, `players`,
`teleport`, `group`, `channel`, `gm`, `framing`, `npc`, `item` and `experience`. `dmangos.world.session.packets` imports
them publicly while game modules name them there. A `ServerPacket` becomes a `Packet` by
`dmangos.protocol.packet.packet` (`MSG_RANDOM_ROLL`); the game modules that still name such a packet's opcode or
write its bytes move to a builder function of its group, group by group.
