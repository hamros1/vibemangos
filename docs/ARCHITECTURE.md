# Architecture

dmangos is one dub package with these programs.

| Program | What it does | Entry point |
|---|---|---|
| `authserver` | the login server: SRP6 authentication, reconnects, the realm list | `source/dmangos/auth/main.d` |
| `worldserver` | the world server: characters and the simulation, standalone or as one node of a cluster | `source/dmangos/world/main.d` |
| `extractor` | client data from a 1.12 client: DBC files, terrain, vmaps, movement maps | `source/dmangos/extractor/main.d` |
| `loadgen` | headless clients for load tests | `source/dmangos/loadgen/main.d` |

They share the code directly under `source/dmangos/`. Each program is a dub configuration, and
each configuration excludes the other programs' `main.d` files.

The three databases use the CMaNGOS schema. Each standalone world server needs its own
characters database and allocates IDs from the database's maxima at startup. Nodes of a
cluster share a characters database and receive ID blocks from their coordinator.

## Source layout

See the [source layout reference](SOURCE-LAYOUT.md) for the module list.

```
source/dmangos/
  bytes.d  serialization.d  json.d  hex.d  log.d  dbc.d    shared building blocks
  crypto/                                                  SRP6, SHA-1, big numbers, random bytes
  mysql/                                                   the MySQL C API loaded at run time; checked queries
  net/                                                     the TCP server loop; compile-time packet dispatch
  mpq/                                                     MPQ archives: tables, hashing, PKWare explode
  vmap/                                                    buildings and doodads: vector math, the BIH tree, models, map trees
  script/                                                  the scripting framework (docs/SCRIPTING.md)
  scripts/                                                 the gameplay scripts written with it
  auth/                                                    the login server
  world/                                                   the world server
  extractor/                                               the client data extractor
```

The world server's modules, by layer:

| Layer | Modules |
|---|---|
| Protocol | `dmangos.protocol` (below: "Layers"): `opcodes` (values), `crypt` (header cipher), `updatefields`, the packets; in the world, `packets` (their old names), `queries` (variable layouts), `addons` |
| Session | `session` (framing, handshake), `character` (the player in the world), the handler groups `charscreen`, `inworld`, `teleport`, `grouphandlers`, `channelhandlers`, `npchandlers`, `itemhandlers`, `combathandlers`, `exploration`, and the GM system in `world/gm/` (`commands`, `commandtable`, `actions`, `access`, `help`, `staff`, `world`, `admin`, `instance`, `quest`, `debugging`, ...); `context` (shared state) |
| Game objects | `player` (a character in the world), `objects` (update packets), `movement`, `stats` |
| World | `map` (players and objects on a map, visibility, broadcasting), `grid` (cells), `terrain` (ground, areas, liquids), `creature`, `gameobject`, `online` (what groups and channels see of players), `group` (parties and raids), `channel` (chat channels), `context` (maps, the players online, groups, channels) |
| Game rules | `combat` (melee formulas: the attack table, damage, armor, reach), `relations` (who may attack whom), `inventory` (items and every rule for moving them), `playercreate` (new characters, and the spells relearned at login), `conditions`, `charenum` (character list), `names`, `defines` |
| Static data | `clientdata` (DBC files), `worlddata` (world database), `spells`; `dmangos.frozen` (tables outside the scanned heap) |
| Persistence | `database` (the interface, plus an in-memory version for tests), `store` (the SQL), `writebehind` (writes from a thread of their own, through a log), `fencing` (no writes once a cluster lease has lapsed) |
| Cluster | `bridge`, `replication`, `migration`, `channelservice`, `groupservice`, `whisper`, `gmtargets`, `bgqueue`; the cluster itself is `dmangos.cluster` (docs/CLUSTER.md) |
| Process | `main`, `config`, `realm` (the `realmlist` row) |
| Tests only | `testdata` (fixtures), `testclient` (a scripted client) |

## Layers

The packages, from the bottom up; a module imports from its own layer and those below it, never from one above:

| Layer | Units | What it is |
|---|---|---|
| base | `bytes`, `hex`, `json`, `log`, `timer`, `metrics`, `clientversion`, `plaindata`, `serialization`, `events`, `store`, `frozen`, `crypto`, `dbc`, `mapfile`, `mpq`, `testrunner`, `grid` | building blocks, no game rules in them (`grid`: the map cells and their keys) |
| io | `net`, `mysql`, `vmap`, `navigation` | the sockets, the database, geometry |
| protocol | `dmangos.protocol` | the wire: opcodes, packets, framing and the header cipher, update fields, guids, movement data, the codes packets carry |
| accounts, script API, cluster | `auth`, `scripting`, `cluster` | the account store the world reads; the script API (the world implements it, content uses it); the cluster's links, leases and messages (docs/CLUSTER.md), which the world uses and adapts (`world.cluster`) |
| world data | `world.data` | the client's and the world database's data, the database records |
| world core | `world.objects`, `world.core` | objects and their fields, maps, the context |
| world systems | `world.character`, `world.combat`, `world.creatures`, `world.spells`, `world.social`, `world.instances`, `world.events`, `world.vehicles`, `world.gm`, `world.session`, `world.cluster` | the rules and handlers; the world's side of the cluster |
| content | `content` | the scripts, written against `scripting` alone |
| programs, tools, tests | `world.main`, `auth.main`, `loadgen`, `extractor`, `world.tests` | what puts it together |

The protocol knows no game type. A packet that shows game state takes either plain values, a view struct the
protocol declares and the game fills (`CastNeeds`, `MirrorTimerBar`, `AuctionBid`), or the game's type as a template
parameter, named in the documentation and used by its members alone (`UpdateValues`, `MoveSpline`, a quest, a guild
record: `writeValues(Values)`, `MovementBlockOf!Spline`, `questDetails(Quest)`). The codes a packet carries
(`SpellCastResult`, `GuildError`, `HighGuid`, ...) are the protocol's; the game module that works with them imports
them publicly, so its users still find them there.

`tools/harness/layers-lint.py` keeps the order: it reads every module's imports (not its comments or strings, nor its
unittests and `version (unittest)` parts above the protocol, which may use a higher layer's test helpers), and tools/harness/layers-uses.txt records
the imports that go up a layer, per pair of units (`world.core->world.creatures 38`). A pair above its record fails,
one below has its line lowered by the run itself (tools/harness/ratchet.py); the protocol and the layers below it
have none, unittests included. `--show` lists every one by module.

## Dependencies

`WorldContext` (world/core/context.d) wires the node together: its maps, sessions, ids, update loop and the subsystems
(dungeons, the post office, dead creatures, region recovery, ...). It is not meant to be what every part reaches
through. A part takes what it uses when it is made, wired once where it is made, as roles the context implements:

| role | module | what it gives |
|---|---|---|
| `WorldEnvironment` | world/core/worldenvironment.d | the client's and the world's data, the settings, the time, the node, whether it may write and whether its writes are through, the database |
| `SpawnBook` | world/core/spawnbook.d | the spawns: their indexes, the factories and the spawner, the pools, when a dead one comes back |
| `PlayerDirectory` | world/character/package.d | the players here (by guid or name, all of them), and where another node's are |
| `MapDirectory` | world/core/map.d | a map, or a copy of one, by id |
| `IdSource` | world/core/idsource.d | new ids: item guids, mail ids, temporary counters, the gameplay sequence |
| `ScriptWorld` | world/core/scriptworld.d | the scripts of spells, area triggers, items and dungeons; database scripts; signals; conditions |
| `GroupDirectory` | world/social/group.d | a player's group view across nodes |
| `MapWorld` | world/core/mapworld.d | what a map tells its world (arrivals, deaths, traps) and asks it, and the subsystems acting on maps; what `Map.world` is |
| `CreatureLore` | world/creatures/lore.d | what a creature's AI and a spell's caster know of the world: the spells' and scripts' data, summons, signals, the subsystems spells reach (not a `MapWorld`: the import cycle through `creature.d` crashes dmd) |

Each accessor reads the context's current value, so a test's clock, a reloaded configuration and a fenced database
are seen at once. Beside the roles a part takes the services it calls, those the context makes once: a
`Character` holds the `Groups`, `RemoteSpells`, `Dungeons`, `ServiceHost`, `Ships`, `Battlegrounds`,
`DeadCreatures`, `GroupRelay`, `ScriptRuntime` and the world PvP and invasion followers; its parts take what they
use in their constructor (a `Mailbox` the environment, the `PostOffice` and where mail ids come from). The
subsystems hold the environment beside their context.

What the context did itself moves into services it makes and forwards to: `WorldConditions`
(world/data/worldconditions.d: the world states and world script conditions), `Summons` (world/spells/summons.d: summoned
creatures and game objects, pets' creatures), `ScriptLookup` (world/data/scriptlookup.d: the scripts of spells, area
triggers, events and items), `SpawnIndex` (world/objects/spawnindex.d: where each spawn is in the world data),
`Traps` (world/objects/traps.d: the traps players step near), `TicketDesk` (world/gm/ticketdesk.d: the GM tickets' state beside their
table), `ClusterHooks` (below).

Since 2026-12-01 the context's own work has its own classes too, each built in the context's constructor from what
it uses and reached as a field: `Sessions` (world/core/sessions.d: the node's sessions, the cluster node's
`SessionHandler`), `RemotePlayers` (world/core/remoteplayers.d: what other nodes say of their players, and the hints
that route to one until they do), `ScriptCredits` (world/core/scriptcredits.d: quest credit scripts on other nodes
gave), `CreatureFactory` and `GameObjectFactory` (world/creatures/factory.d, world/objects/factory.d: making them
from their spawns) and `Spawner` (world/core/spawner.d: which of a cell's spawns come up). Where a role declares one
of their methods (`changeEntry`, `spawnDataFor`, `remotePlayer`, `heardFrom`), the context keeps a one-line forward.

**What stays in the context, and why.** It is the composition root: it makes the subsystems and hands each its roles,
and it runs the tick's phases (`update`: maps, deaths, the world). Making a map (`makeMap`) stays with it: most of it
connects a new map and its dungeon script to a dozen subsystems, which is wiring. The roles' implementations stay
with it where they read the context's own tables (the players online, the maps): a class of their own would only
forward to it. A class is carved out when it is a subject someone would look for by name, not to lower a line
count.

The rules themselves (combat.d, experience.d, the spell formulas) take what they need as parameters, and stay so.

Left on the context on purpose: the composition (world/main.d), the cluster bridge (world/cluster/bridge.d), which
adapts the cluster to the world. The cluster hooks (the `send*`/`*Elsewhere` delegates main.d sets in a cluster,
each null when standalone) are one object, `ClusterHooks` (world/cluster/hooks.d), the context's `cluster`: a part
that sends elsewhere can take it like any other service. The guilds (replaced as a whole at each change) and the
player relay (set after start-up) are reached through the context too.

`tools/harness/context-lint.py` keeps the direction: tools/harness/context-uses.txt records the set of the context's
members (its services) each module reaches, outside its tests: through a member of type `WorldContext` under any
name (`context`, `world`, `host`) and any spelling of the type, a local copying one, or a `context` reached through
another (`me.context.groups`). Those reached in a constructor are wiring, recorded apart: taking a service at
construction is the aim. `check.sh` fails a module that reaches a member not recorded for it, though it gave up
another (a set, not a count); one that no longer reaches a recorded member has its line lowered by the run itself (tools/harness/ratchet.py).

`tools/harness/reach-lint.py` does the same for Character's parts (the classes holding a `Character` under any name:
the taxi, rituals, trading and the rest): tools/harness/reach-uses.txt records which of Character's members (its own,
and its mixins') each part reaches, and which at construction. A part should take what it needs when it is made, as
the context's users do (design audit C1). A part names the player `me` by its roles (`PlayerPresence`,
`PlayerReplies`, `PlayerAccess`). `PlayerInWorld` combines presence and replies. `ConnectedPlayer` adds connection
details, and `PlayerSelf` adds access.
The part marks the fields for the other parts it calls with `@peer`. The player hands them over once all its parts
exist, because parts can call each other both ways. The record in `tools/harness/peer-uses.txt` can only shrink. `character` is the
whole player, kept by a part that passes it on or needs a member no role has: what counts as a reach. Both read the source alike (`tools/harness/deps.py`, its cases tested in
`tools/harness/test_deps.py`): only names the class has count, so a field of another type under the same name does
not; comments, strings and unittest blocks do not.

## The life of a packet

Sessions do no I/O ("sans-I/O"). `net/server.d` owns the sockets. It hands each session the bytes
that arrived and takes back the bytes to send. This is why every unit test can play a whole client
conversation without a socket.

```
socket ──bytes──▶ WorldSession.receive
                    │ decrypt the 6-byte header once (crypt.d), wait for the whole body
                    ▼
                  dispatchPacket(opcode, state, reader)       generated by mixin PacketDispatch
                    │ switch over every @Handles opcode; check the session state
                    │ deserialize the body into the handler's parameter type
                    ▼
                  handleXxx(const ClientXxx request)          in session.d, or a handler group of Character
                    │ game logic; database calls through WorldDatabase
                    ▼
                  send(ServerXxx(...))                        serialize, frame, encrypt the header
                    ▼
socket ◀──bytes── WorldSession.takeOutput
```

A handler states what it wants, and the dispatcher provides it (see `net/dispatch.d`):

```d
@Handles(Opcode.CMSG_NAME_QUERY, WorldState.inWorld)
void handleNameQuery(const ClientNameQuery request) { ... }        // a deserialized packet

@Handles(movementOpcodes, WorldState.inWorld)                        // 21 opcodes, one handler
void handleMovement(const MovementInfo movement) { ... }             // a type that reads itself

@Handles(Opcode.CMSG_QUERY_TIME, WorldState.inWorld)
void handleQueryTime() { ... }                                       // no body needed
```

A malformed body throws `PacketException` from the deserializer, and the session disconnects. After
authentication, an opcode without a handler, or one that arrives in the wrong state, is ignored.

**Output.**
* A session frames what it sends into an `OutputBuffer`. The buffer keeps its own length and grows
  by doubling, so a packet costs a bounds check and a copy.
* The server takes the written bytes (`takeOutput`) and sends them.
* Once they are all sent, it gives the memory back (`ReusesOutput.returnOutput`). The session writes
  its next output into it, so a busy connection allocates nothing to send.
* One body serves every recipient of a broadcast, and only the header is encrypted per client.
* An object's changed fields are built into one update for everyone who sees them alike.
* Changes made during the map's tick go out once, at its end.
* A client that stops reading is disconnected once more than `max_pending_output_kb` waits for it.

### Session states

```
awaitingAuth ──CMSG_AUTH_SESSION ok──▶ characterScreen ──CMSG_PLAYER_LOGIN──▶ inWorld
     │                                     ▲     │                               │
     │ failure: reply, close               │     └── list / create / delete      │
     ▼                                     └────── CMSG_LOGOUT_REQUEST ──────────┘
   closed  ◀── disconnect from any state (in the world: the character is saved first)
```

The session's `invariant` enforces two rules: an authenticated session always encrypts, and a
character exists exactly while the session is in the world.

### Connection and character

A client's session is two objects:

* **`WorldSession`** (`session.d`) is the connection: the socket's bytes, framing and header
  encryption, the account, the protocol state above, the handshake and pings, and the character
  screen (`CharacterScreenHandlers`: list, create, delete, and the checks of a login). In a cluster
  it also relays: the client's own node forwards what the client sends to the node simulating its
  character, and a node simulating a player whose client is elsewhere holds a connection without a
  socket (`homeNode`).
* **`Character`** (`world/character/package.d`) is the player in the world: its `PlayerState`
  (`state`), and the parts that handle what the player does, each a class of its own (`spells`,
  `quests`, `grouping`, ...). It exists from login (or arriving from another node) to logout (or
  leaving for another node). The connection holds it (`session.character`); the map,
  the context's online players, groups and every other system know the `Character`. A packet the
  connection does not handle itself goes to its character (`Character.handlePacket`). A character
  reaches what is the connection's (the account, the protocol state, the address, sending a packet)
  through properties of the same names.

```d
final class Character : OnlinePlayer, Looter
{
    WorldSession connection;
    mixin PacketDispatch!Handles;   // the generated switch, for the character's own handlers
    ...                             // the player, its timers, the unit and looter methods
    mixin CharacterLogin;           // charscreen.d: entering the world after the login's checks
    mixin InWorldHandlers;          // inworld.d: logout, movement, queries, chat, emotes, settings
    mixin TeleportHandlers;         // teleport.d: teleportTo, the teleport acks, area triggers
    mixin GroupHandlers;            // grouphandlers.d: invitations, raids, loot settings, icons, rolls
    mixin ChannelHandlers;          // channelhandlers.d: chat channels
    mixin NpcHandlers;              // npchandlers.d: gossip, trainers, innkeepers, bankers, vendors
    mixin ItemHandlers;             // itemhandlers.d: moving, equipping, banking; buying, selling, repairs
    mixin CombatHandlers;           // combathandlers.d: the player's melee
    mixin DeathHandlers;            // death.d: dying, the ghost, the corpse, the spirit healer
    mixin LootHandlers;             // loothandlers.d: looting, kill experience, tapping
    mixin SpellHandlers;            // spellhandlers.d: casting, channels, spell effects
    mixin AuraHandlers;             // aurahandlers.d: what each aura does, and its ticks
    ...                             // quests,
                                    // exploration, social, guilds, pets, scripts,
                                    // and the GM commands (world/gm/)
}
```

A mixin template's members become members of the class. They can use the class's private state,
and the dispatcher finds their `@Handles` attributes like any others.

A domain that keeps to itself is a class the character owns instead, with the character's roles as `me`:
`Character.taxi` (taxihandlers.d: flight masters and the flight under way), `mailbox`, `trading`,
`dueling`, `talents` and others; `Character`'s `mixin PacketDispatch!(Handles, "taxi", ...)` names
them all, and that is how their handlers are routed. What they use of the character reads as
`me.state`, `me.map` and the like, what they use of its other parts as `auras`, `spells` (their `@peer` fields).
Beware `this` there: it is the part, not the character (`other is character`, not `other is this`). A new handler group is one of these.

## Static data

Everything is loaded once at start-up:

* **`ClientData`** reads DBC files with `DbcStore!(Entry, format)`. The store's reader is generated
  at compile time from a format string per file (`"nxixiix..."`: one letter per column), and the
  struct layout is checked against it at compile time. The indexes the server needs (sections by
  race and gender, skill abilities by spell, talent positions...) are built in `buildIndexes`.
* **`WorldData`** reads the world database: item templates, `playercreateinfo_*`, level stats, XP
  per level, model sizes, and spells (`SpellData`). `playercreateinfo_*` rows for a race and class
  that cannot be played are skipped.

Both are immutable after loading and are shared through `WorldContext`.

**Off the scanned heap (`dmangos.frozen`).** A collection marks everything
reachable, and the static tables were most of it.
* The largest tables are `StaticMap!(K, V)`: the item and creature templates, game object
  templates, models, creature addons, and spells and their chains.
* A `StaticMap` behaves as an associative array while the data loads. `freezeAll(data)` then copies
  each table into an arena from `malloc`, strings and arrays included, as an open-addressed table. The
  collector never sees the arena, so only plain data may go in (`isPlainData`), copied deep. Nothing
  in it may point into the collector's heap.
* Nothing moves once frozen, so a pointer to a template stays good, as with an associative array.
* A lookup gives a `const` value when the type has pointers. `edit(key)` changes one in place and
  registers it with the collector, so what it stores is kept alive (GM commands, tests). Keys added
  later go into a small associative array beside the table.
* `freezeAll` goes into the classes that say `enum holdsStaticData = true`. The test data is frozen
  too, so the tests read tables the way the server does.
* The collector marks on one thread (`rt_options` in `main.d`). On 32 cores the default, one thread
  per core, marked the same heap in 57 ms instead of 20.

## Databases

`WorldDatabase` is an interface with two implementations:

* `MySqlWorldDatabase` works on the login and characters databases. The SQL itself lives in
  `character/store.d`.
* `MemoryWorldDatabase` is a set of associative arrays that the tests inspect.

Queries are compile-time strings. `connection.d` splits them at `?` placeholders at compile time,
so a statement with the wrong number of arguments does not compile. `query!sql(args)` returns rows;
`queryAs!(T, sql)` maps each row onto a struct, field by field. Multi-statement writes run in
`transaction`, which rolls back through `scope (failure)`.

Ids (characters, items, mail) are allocated from `MAX(id) + 1` at start-up. The game loop is
single-threaded, so no locking is needed. In a cluster, members take ids in blocks from the
coordinator instead (docs/CLUSTER.md).

### Writes behind the loop

`writebehind.d` wraps the world server's `WorldDatabase`, so a slow
statement no longer stalls a tick. Like `fencing.d`, it is generated from the interface, so a new
method is handled without anyone remembering to.

* **Writes.** A method that returns nothing and takes plain data is a write:
  * Its arguments are encoded into bytes, it is queued, and the call returns at once.
  * A writer thread, with its own three connections, carries the queue out in order.
  * `deleteCharacter` (a delegate argument) and `loadTalentReset` (`out` arguments) cannot be queued.
    They run in the loop, as reads do. A test lists them, so a new one is noticed.
* **Reads.** Every other call first waits until the queue is written (`settle`), so it sees every
  write before it, as when writes were immediate. Reads are rare in play (log-ins, the mailbox, GM
  commands); the writer usually has little queued.
* **Coalescing.** `@Replaces` marks the writes that overwrite everything an earlier one with the same
  key wrote: a character's progress, auras and cooldowns. A queued older one is skipped, wherever it
  is in the queue: the newer one comes after it, so the end state is the same.
* **The log.** Before the writer carries out what it took from the queue, it appends it to
  `write_log` and flushes it to the disk. Each entry has a length, a CRC-32, the method's signature
  (its name and the layout of its arguments, hashed), the lease time, the write's number and the
  arguments. Once MySQL has them, the file is emptied. At start-up, what it still holds is written
  first, up to the first entry that is cut short or does not match its CRC.
  * A crash loses only what was queued and not yet logged: what came in while the writer wrote the
    batch before.
* **Exactly once.** Each write is numbered in its stream (one per realm and node). The writer carries
  it out in a transaction on the characters database that also sets the stream's row in
  `dmangos_write_applied` (a table dmangos adds, made at start-up if missing) to its number; the
  replay skips what that row says MySQL has. A write that inserts rows (honour kills) is so never
  written twice. Statements a write makes on the login or world database are outside that
  transaction; they are `UPDATE`s and the like, harmless if made twice, but not fenced either: a GM's mute
  (`setMuteTime`) made just as the lease lapses may land (the login database's `account` table is MyISAM,
  so no transaction would hold it back). Without the table (no right to create it), the server does not
  start (design audit A10).
* **When the database is away.** A write that fails because MySQL is unavailable (the connection
  lost or refused, a lock wait timeout, a deadlock) is tried again, the same one so that the order
  holds, after 0.25 s, then twice as long each time up to 5 s; the batch stays in the log meanwhile.
  The metrics line shows the retries and that the database is unavailable. Writes queue meanwhile; past
  200,000 waiting, the game waits for room. `settle` (reads, handovers) gives up once the writer has
  finished no write for 300 ms (a write held by a lock counts from when it began, before MySQL reports
  anything), or after a second of slow progress, and later calls return at once until the queue has
  emptied: however many reads and settles one action makes, the game loop stops for that long at most
  once per stall, well inside the cluster's failure timeout, so the node keeps its links and its lease;
  the loop also renews the writer's lease time every tick, so a write waiting for the database stays
  writable while the lease holds, and one made before a lapse is never written: the lease is asked before
  each write and again just before its transaction commits, so one held by a lock across the lapse is
  rolled back. Stopping the server while the database is away gives it 30 s, then leaves the unwritten
  writes in the log for the next start; a start-up replay waits up to two minutes for the database, then stops with the log kept.
* **Refused writes.** A write MySQL refuses outright (a bad value, a duplicate key) would be refused
  again: it is logged and kept in `<write_log>.failed` (the log's format), counted as dealt with, and
  the writer goes on. `settle` reports it to its callers.
* **Damaged write logs.** Startup replays the verified records up to the first unreadable record, then
  moves the complete original to `<write_log>.damaged-<uuid>`. The error reports the archive path,
  the last verified byte offset, and the reason replay stopped. An unknown header is archived whole.
* **Character names.** Creation and rename commit the name claim with the character data. Creation
  still updates the realm count in the login database after committing. Startup reclaims legacy name
  reservations older than a day if no character has that name and GUID. Older queued creation and
  rename records acquire their claim again when they replay.
* **Ordering.** In a cluster, saves are written before an account is released (`WorldContext.settleWrites`),
  because the next node loads the character from MySQL. A player moving to another node does not wait for
  them: the node it leaves sends where its writes stand (`HandoffWrites`, the writer's mark), and the node it
  goes to holds its arrival until they are written (`ClusterBridge.holdArrival`, docs/CLUSTER.md). `.reload`
  waits for them too.
* **Leases.** In a cluster each write carries the time until which the node's lease held when it was
  made. The writer drops a write it reaches after the newest such time, and so does the replay of the
  log at start-up, so a node that lost its regions never writes over their new owner. `fencing.d`
  wraps the database the same way and drops every write while the lease has lapsed.

## Entering the world

`charscreen.d: handlePlayerLogin` brings a character into the world:

1. **Load** the character and its rows (`store.loadCharacter`). Bind a home if it has none.
2. **Relearn** the default spells and the spells its skills teach
   (`CharacterBuilder.loadAbilities`). The characters database does not hold these; they are learned
   again at every login. That is why creation and login share the spell-learning code in
   `playercreate.d`.
3. **Build** the `PlayerState` (`player.d`): its `Inventory` with the item and bag objects (see
   "Items"), the derived stats (`stats.d`), and every update field.
4. **Send** the login packets (the README lists the sequence). The update packet that creates the items and the
   player ends the client's loading screen.
5. **Mark** the character online. Logging out or disconnecting saves its progress and marks it
   offline.

### Update fields and objects

The client knows objects only through their *update fields*: 1282 32-bit slots for a player, 48
for an item. `updatefields.d` holds the table of the 1.12.1 client's fields (offset, size, type,
who may see it), and everything else is derived from it at compile time:

* the `UNIT_FIELD_HEALTH`-style constants (a string mixin over the table);
* each object type's slot count (`fieldCount!(TypeId.player)`);
* per-slot type and visibility arrays.

`objects/package.d: UpdateValues` stores an object's slots, records which ones changed, and is written to
by field name:

```d
values.set!UNIT_FIELD_HEALTH(60);
values.set!UNIT_FIELD_STAT0(Stat.stamina, 22);   // element 2 of the five stats
values.set!UNIT_FIELD_MINDAMAGE(4.5f);
values.set!UNIT_FIELD_STAT0(22.5f);              // compile error: stats are integers
```

`writeCreate` and `writeChanges` send only the fields the viewer may see (`seenBySelf`,
`seenByGroup`, `seenByEveryone`, `seenByOwner`). A player looking
at itself sees its private fields, a group mate the group-only fields and real health, anyone else
the public fields with health in percent. `PlayerState` names these three views `Viewer.self`,
`groupMate` and `stranger`.

## Maps and visibility

`context.map(id)` creates a `Map` when its first player arrives; `context.map(id, instance)` is a
dungeon's copy (`Map.instanceId`), made by `instanceFor` from the group's or the player's bind, its
spawns loaded by `spawnCellIn` without those killed or used up in it, and dropped with its binds
when it has been empty for `instance_unload_delay_seconds`. A session's `instanceId` says which
copy it is on. In a cluster only the node hosting a dungeon (`hostsDungeon`: the owner of its one
region) chooses, makes, saves and resets its copies; instance ids come from the coordinator's
blocks (`IdKind.instance`), and a node that gains or loses a dungeon's region reads or forgets its
copies (`dungeonGained`, `dungeonLost`). A session joins its map in
`context.enterWorld` and leaves it in `context.leaveWorld`. The context also indexes the players
online by guid and by name, for name queries and whispers.

The map knows players through the `Inhabitant` interface, which `Character` implements:
`character` (the `PlayerState`), `deliver(opcode, body)` (frame and queue a packet) and
`appearanceFor(viewer)` (the create block a viewer gets). A body is serialized once and framed per
recipient, because each client's header encryption is different.

* **Slots.** Every player and object on a map has a slot in one `Store` (`dmangos.store`: slots with
  32-bit generations, so a stale reference finds nothing rather than a reused slot): its cell, where its visibility was last worked out, whether it ticks, the peers holding a
  replica of it, and who sees it. A guid is looked up once (`slotOf`); everything after goes by slot.
  Seeing is kept from both sides: a player's `known` (a bit per slot its client has) and an entity's
  `viewers` (the players whose clients have it). Sending to an object's viewers walks its viewers,
  never every player. A replica replaced by the real object (or a player arriving from another node)
  takes over its slot, so its viewers keep it without a new create block.
* **Cells.** Players are kept in square cells of 66.67 yards (`grid.d`). `near(position,
  range)` only looks at the cells in reach. A cell's spawns load when a player comes near it; a cell
  no player (here, or on a peer that wants its replicas) has been near for `grid_cleanup_delay_seconds`
  unloads (`unloadIdleCells`, every 10 seconds), unless one of its creatures is fighting or away in
  a busy cell, or it holds a player's corpse. The dead keep their saved respawn times.
* **Seeing is symmetric.** Within `visibility_distance` (100 yards), two players see each other.
  When that starts, each gets the other's create block, built by `PlayerState.createForOthers`: public
  fields only, and health in percent. When it ends, each gets an
  out-of-range block. When one leaves the world, the others get `SMSG_DESTROY_OBJECT`.
* **Arriving.** A player's create block exists in two versions, a stranger's view and a group
  member's (`Inhabitant.appearanceKind`); each is built and compressed once per visibility update and
  the same bytes go to everyone who gets it. The blocks a newcomer receives go out batched, up to
  32 KB per packet before compression, at zlib level 1 (`compression`).
* **Relocation.** Visibility is recomputed after a player has moved
  `visibility_relocation_lower_limit` (10) yards since the last time. Cells update on every move.
* **Broadcasts.** `sendToWatchers` reaches everyone who sees a player: its movement (the same
  `MSG_MOVE_*` opcode, with the mover's packed guid first) and one-shot emotes. Field changes go
  through `flushPlayerChanges`, which sends the private view to the player and, to each of
  `watchers`, the group view or the stranger's view. `sendInRange` reaches everyone within a
  distance, seen or not: say (25 yards), yell (300) and emotes (25).
* **Seen from anywhere.** A ship (`transports.d`'s `ShipObject`) is not in a cell: `Map.addEverywhere`
  shows it to every player on the map and to every player who arrives, and `removeEverywhere` takes it
  away. The context's `updateShips` works out from the wall clock which map each ship is on
  (`generatePath`'s schedule, `mapAt`), moves it between maps, and sends the players aboard (their
  movement says which transport they are on) across with it (`crossOnShip`).

## The update loop

`net/server.d` runs the world's tick every `update_interval` (50 ms) between socket events, on the
same thread, and logs a tick that takes longer than half a second.
`WorldContext.update` runs the tick in fixed phases, in order (`TickPhase`):

1. **Maps.** On each map, its players (`OnlinePlayer.update`) and then its creatures and game objects
   (`Map.update`). A map's own players and objects tick together: that is the unit a map's own
   thread will run. A player between two maps (a far teleport) ticks after the maps.
2. **Deaths.** Each creature that died since the last tick (`Map.creatureDeaths`, a typed event
   queue, `dmangos.events`) is told to its dungeon's script, and its respawn time is set
   (`creatureDied`). The kill's rewards are not here: they are the killer's, at once.
3. **World.** What belongs to no one map (below).

The shutdown countdown comes after. A tick over half a second logs how long each phase took.

On a map, an object that has nothing to do for a while leaves the tick. It returns when it has
something to do again:
* **Resting** (`Moving.resting`): idle and needing no ticks at all, until something wakes it
  (`Map.wake`).
* **Asleep** (`Idler.idleFor`, a creature waiting between wander walks, at a waypoint, or a corpse
  without loot waiting to go): on the map's timer wheel (`Map.sleep`: 256 buckets of 100 ms, longer
  sleeps going round again) until its time comes, or until woken.

Each object keeps the map clock's time of its last tick, so its next tick is given all the time
that passed, whether one tick's or a whole sleep's.

A character's `updateInWorld` keeps its periods in `IntervalTimer`s (`dmangos.timer`):

* the 20-second logout (`loggingOut`), which completes the logout when it runs out;
* regeneration every 2 seconds (`PlayerState.regenerate`);
* rest every second: leaving the inn's area trigger ends it, and every 10 seconds of resting adds
  rested XP; capitals rest by their `AreaTable` flag on zone updates;
* the periodic save.

The world phase runs what belongs to no one map: dungeon copies left empty unloading, database scripts under way
(`dbscripts/`), each zone's weather (`weather.d`: a change every 10 minutes, sent to the zone's
players, forgotten once nobody is in the zone), respawns that are due, auctions once a minute and
old mail once an hour.

Game time comes from `context.clock` (and `context.unixTime`, derived from it), so tests move time
by replacing the clock and calling `context.update`.

## Creatures and game objects

`WorldData.loadSpawns` reads `creature_template`, `gameobject_template` and their companion tables,
and decides which spawns exist: pool members are chosen (`PoolChooser`),
spawn groups choose members and entries (`SpawnGroups`), and spawns that belong to game events are
left out. The spawns are indexed by map and grid cell (`grid.d`).

A `Map` creates the objects of a cell the first time a player comes near it (`Spawner`, given by
the context, which picks a level and model and looks up equipment, addon and model data). Objects
are `MapObject`s: `Creature` (`creature.d`) and `GameObject` (`gameobject.d`), each with its own
update fields and create block. A player's client is told about the objects within the visibility
distance, a few dozen create blocks per packet, and they go out of range like players.

### Using game objects

A `GameObject` keeps a loot state (`GoLootState`): ready, activated (a door open, a goober
in use, a chest's loot open), just deactivated. It is a `Moving` for the map's tick only while
something is pending (a door's closing time, a goober's, a chest's despawn and loot rolls), and its
map flushes its fields and, when a consumable one is used up
(`gameObjectUsedUp`), removes it and tells the context, which saves its respawn time in
`gameobject_respawn` and makes it anew when that time comes (`gameObjectsDue`). It is a `PerViewer`
for `GAMEOBJECT_DYN_FLAGS`: a quest object (`WorldContext.isQuestObject`) sparkles for those whose
quests need it (`activatesFor`, asking the viewer's session). `gameobjecthandlers.d` is the
session's side: `CMSG_GAMEOBJ_USE` and `ObjectUse.use` (what using means for each type), the open-lock
spell effect (`canOpenLock` in `ObjectUse.checkTarget` at the cast's checks, `openLock` at its
effect, with `updateGatherSkill`), and a chest's loot (`ObjectUse.makeLoot`: the same `Loot` as a
corpse's, with `setLootRights` from the object's place).

### Creature movement

Three parts, with no class hierarchy of units:

* **The spline** (`spline.d`): `MoveSpline` is a walk along points at a speed, with the time of each
  point to the millisecond, followed by `update(ms)` and asked `position`. `monsterMove` and
  `monsterStop` build `SMSG_MONSTER_MOVE` (the destination, then the points before it as packed
  offsets), and `writeSplineCreate` the walk so far for a create block. Only linear paths:
  catmull-rom, cyclic and falling splines come with flying and knockbacks.
* **Launching** (`motion.d`: `launch`, `stopMoving`, `interruptMoving`, `followSpline`): the walk
  starts where the creature is (or where its current walk has got to), sets the walk mode, spline
  and forward flags, and goes to `sendToObservers`. The creature's position follows the walk every
  400 ms and at the end.
* **Generators** (`MovementGenerator`): chosen per spawn when the cell loads (`selectMovement`, from
  `creature.MovementType`; a waypoint creature without a path stands), started on the creature's
  first tick. `WanderMovement` wanders within the spawn's distance; `WaypointMovement` walks a path
  round and round, or back and forth, waiting and turning where the path says: a waypoint walk takes
  in the points after the next until it lasts six seconds, and is sent again 1.5 s before its end.
  `WaypointStore` holds the paths.
* **The map** ticks every `Moving` object (`Map.update`, with the time in whole milliseconds). One
  that moved changes cell, and after `visibility_relocation_lower_limit` yards the players it came
  near get its create block and those it left an out-of-range block (`updateObjectVisibility`). The
  map is the generators' `MotionWorld`: heights (the ground, or the water's surface) from its
  `Terrain`, packets, and random numbers.

**Movement maps (`navigation.d`).** They are built by the extractor (`-e 8`, `extractor/mmaps.d`) with
Recast and read by the server with Detour: recastnavigation 1.6.0 (zlib licence, see NOTICE.md),
vendored in `thirdparty/` and compiled by its Makefile, which dub runs before building. It is reached
through a small C interface, `thirdparty/dmnav/dmnav.cpp`.
* **The data.** Each 533-yard map tile is one mesh tile, built in 25 pieces of 80 cells. The
  triangles come from:
  * the terrain: four per square, around its centre, with holes left out and a strip of the
    neighbouring tiles so the edges meet;
  * the buildings and doodads the tile's vmap file lists.
  Ground under deeper water than a creature stands in is water, which walkers may cross.
* **Loading.** `Terrain` queues a tile's mesh when it loads its heights. Each tick adds queued ones
  for up to 3 ms (`Terrain.addPendingNavigation`): Detour linking a tile to its neighbours takes
  about 3 ms, while reading it takes about 0.1. An area coming into use loads many tiles at once,
  which made ticks of 44 ms. Until a tile's mesh is added, units there walk straight.
* **Using it.** With `launch(..., generatePath)`, a walk from one point to another follows the
  corners `Map.pathBetween` finds. Chasing, returning home, fleeing, wandering, point moves and pets
  use it. Waypoint routes stay as the database draws them. A path has at most 74 corners. An end that cannot be
  reached gives the way to the nearest place to it.
* **Unreachable targets.** When a chase's way ends out of melee reach of the victim (on a rock, a
  ledge, across water), the creature evades every attack. If that lasts 10 s, it gives up: it goes
  home if the victim was its only enemy, otherwise it leaves that one be and turns to another
  (`CreatureAI.updateReachability`). It stops players from killing creatures from where they
  cannot answer.
  * `evading` covers both the timer and running home.
  * `runningHome` is running home only: a creature that is running home cannot be attacked.
* **Fallback.** Where there is no mesh, or an end is off it, the walk is straight. A wander's end is
  always put on the ground (`allowedPositionZ`), so creatures do not walk through hills.
* **Not yet:**
  * liquid surfaces as meshes (swimmers path over the ground beneath);
  * game objects' models (doors);
  * a query per map thread, once maps have threads.

## Scripts

docs/SCRIPTING.md is the design. In the code: `dmangos.scripting` does not import the world; it
declares `CreatureHost` and `InstanceHost`, which `CreatureAI` (through the `CreatureScripting`
mixin and its parts, `world/creatures/scripthost/`) and `InstanceScript` implement. `WorldContext` builds the `ScriptRuntime` from
`dmangos.content.scriptModules` at start-up, gives each creature made the script its `ScriptName`
names (instead of its EventAI), and makes an `InstanceScript` with each dungeon copy whose map has
one. `CreatureAI` raises the events at the moments its EventAI would hear of (combat, damage, kills, death,
evading, home, spells hitting it) and ticks the schedules in its update; a creature with steps
pending keeps ticking out of combat. A creature's script state is written at the end of
`Creature.saveState` and read in `loadState`, so a region handover carries it. `WorldContext.objectLeft`
(called by the map) frees a creature's script state when it leaves the map for good, and dropping a dungeon copy
frees its scripts. `InstanceScript.raise` saves the dungeon script's state (hex, after
`dmangos-script:`) in `instance.data` whenever an event changed it. Game objects get their script
in `makeGameObject`; `ObjectUse.use` raises `ObjectUsed` through `WorldContext.gameObjectUsed`
(one reused `GameObjectHost`) before the usual use, and a game object's script state ends its
`saveState`. The session raises `GossipHello`/`GossipSelect` before the usual gossip, and
`QuestAccepted`/`QuestRewarded` after the quest is taken or rewarded, through
`CreatureAI.raiseFrom`. A script's `moveTo` is a `PointMovement` whose arrival raises
`MovementDone`; during a fight it waits as the creature's out-of-combat movement. Spell scripts run
from `doEffect` (dummy and script effects, before the spell's database script) and area trigger
scripts from `handleAreaTrigger` (before the trigger's quest, inn or teleport); both act through
the session (`SessionScripting`, whose nested `ScriptHost` implements `SpellHost` and
`AreaTriggerHost`). A creature's dummy and script effects run its spell's script through the
creature (`CreatureScripting.spellEffectScript`, its nested `CastHost`); a player's aura on a
creature raises `AuraApplied` and, on each periodic tick, `AuraTicked`, whose amount the script may
change. `WorldContext.signalCreature` delivers a signal here or sends a `ScriptSignal`
to the node whose replica of the creature is here; `scriptSignalArrived` applies one once.

## Melee

Three modules, split by what they depend on:

* `combat.d` holds the melee formulas as pure functions of two `Fighter`s: the attack table
  (`rollMeleeOutcome`, one roll through miss, dodge, parry, block, glance, crit and crush, each chance
  from weapon and defense skills and levels), the damage (`calculateMeleeDamage`:
  weapon damage, armor, the outcome's effect), reach and facing, rage, and the packets. A `Fighter` is
  a snapshot of a player (`PlayerState.fighter`) or a creature (`Creature.fighter`): level, skills, damage,
  chances, armor, position. The formulas never see a session or a map, so the tests drive them with
  hand-made fighters and fixed rolls.
* `relations.d` decides who may attack or help whom, by the rules the client itself applies:
  faction template reactions, a player's base reputations, `canAttack`.
* `unit.d` is the rules every unit shares (docs/DESIGN.md). A `UnitRef` is a unit on a map,
  a player (its session) or a creature, as a small value made where needed (`Map.unit`,
  `Map.unitOf`); its methods branch on the kind with `final switch`, so each rule handles both kinds.
  `dealDamage` is the one way damage reaches a unit, from a swing, a spell or
  an aura's tick, whoever deals it. A player suffers it in `Character.takeBlow` (standing up, rage,
  the combat state, a duel's last blow, death); a creature fights back and takes it as threat, is
  tapped for the player the blow is credited to (a pet's owner for a pet's), and its death is that
  player's kill, a pet's death its owner's, any other just a death (`Map.creatureDeath`).
* `combathandlers.d` is the session's side: the attack opcodes, `Attack` and `AttackStop`, the swing
  loop each tick (`updateMelee`, with the attack timers and swing errors), the swing itself (its roll,
  the attacker's rage and skills), and `takeBlow`.

* `creatures/ai.d` is the creature's side: `CreatureAI` with its threat list, combat timers and
  leash, chasing and going home. It sees whatever it fights as a `UnitRef` (a player or
  another creature: a pet) and its `Map` (units by guid, line of sight, field
  updates, waking a resting creature). The map
  calls `moveInLineOfSight` for the creatures a player sees when it moves, and for the players who
  see a creature when it moves. A creature with something to do (a fight, the way home, health or
  mana to regain, a cast, a script that runs out of combat) does not rest, so the map keeps ticking it.
* `dynobject.d` is a dynamic object: the spot of a persistent area aura as the clients see it; the
  caster's session (`spellhandlers.d`) ticks the aura's damage in it and removes it.
* `dbscripts/` runs database scripts, one file per family of commands: the `dbscripts_on_*` steps
  (`DbScriptData`, by table and script id, in delay and priority order) and `DbScripts`, a part
  of `WorldContext` (`dbScripts`) that keeps the scripts under way (`startScript`; quest, gossip and game object
  handlers start them), runs each step when its delay is reached in the world's tick, resolves its
  sources, targets and buddies on the map, and carries out its command through the creature's AI
  (texts, emotes, casts), the player's session (quest credit, casts) or the map (flags, game objects).
* `eventai.d` is a creature's EventAI, without the creature: the `creature_ai_scripts` rows
  (`EventAiData`, by entry and by spawn), and `EventAI`, one per scripted creature, with each event's
  timer, its phase, and the checks, chances and repeats. It acts through the `Scripted` interface,
  which `CreatureAI` implements; the AI calls it at its moments (combat starting, a kill, death,
  evading, home) and in its update. `creatures/casting.d` is that implementation, mixed into
  `CreatureAI`: a creature's casts (`castSpell`: checks, cast time, `go` with the targets, whose effects
  are the shared pipeline's: docs/SPELLS.md), fleeing, and the actions' texts, emotes and target choice.
  What it needs of the world's data (spells, the client's tables, broadcast texts, listen ranges) comes
  from the `WorldContext` itself (`lore`), handed to a scripted creature as it is made (null in a test's map);
  as a caster it is a `Caster` (`spellCaster`); a friend (a heal) never rolls to be missed. The area
  ones are found with `Map.playersNear`, texts go out with `Map.sendInRange`.

## Pets

A pet is a creature with an owner (`Creature.petOwner`) and a `PetState` (`Creature.petData`,
`pet.d`): its number, type, command, action bar and spells. Three modules:

* `pet.d` is what every pet shares and touches nothing live: the action bar's ten packed buttons and
  their `abdata` form, `petStats` (a pet's stats at a level: a pure function of the template, level
  and `pet_levelstats` row), the world tables (`PetData`) and the
  packets.
* `petai.d` is `PetAI`, a mixin of `CreatureAI` beside `CreatureCasting`: a creature with an owner
  runs `petUpdate` instead of the threat-list fight. It has a victim but no threat list and never
  evades; it follows its owner, holds where it was told to stay, attacks on command, assists its
  owner unless passive, and autocasts. It reuses the creature's chase and swing.
* A pet fights through `dmangos.world.combat.unit` like any unit: a creature's swing at a pet and a pet's at
  a creature are `dealDamage`. A blow from a pet taps its victim for the owner, its kill is the
  owner's (`killedCreature`), and a dead pet is its owner's (`ownPetDied`).
* `pethandlers.d` is the owner's side, mixed into the session: the spell effects (tame, summon,
  dismiss, revive) and their cast checks, `bringPet` (a pet loaded from `character_pet` or made new:
  the creature from `WorldContext.makePetCreature`, with a `HIGHGUID_PET` guid made at
  construction), saving by slot, the bar's opcodes, the stables, and the moments the pet
  leaves and returns (logout, teleports, a move to another node, login).

The map shows a pet's owner-only fields (its experience, training points) to its owner in
`flushObjectChanges`.

## Spells

docs/SPELLS.md is the design: one pipeline for every caster. `spells.d` loads `spell_template`
(`SpellInfo`, with what casting needs in `SpellInfo.casting`), `spells/casting.d` holds what needs no caster:
cast targets (`SpellTargets`), cast times, durations, ranges and radii from the DBCs, `effectValue` (base
points, per level, dice), `powerCost`, the spell hit table, and the packets.

The stages written once, over `caster.d`'s `Caster` (a player, or a creature: a pet's and a totem's casts
are a creature's) and `UnitRef` targets:

* `spells/effects.d`: the hit roll (`rollHit`) and the effect stage, `applyEffect`, the one `final switch`
  over `SpellEffect`; `doneBy` says which effects a kind of caster does (the NPC sweep names its "not done"
  failures by it).
* `spells/damage.d`: spell damage (`spellDamage`: the caster's spell power, modifiers and crit, the
  victim's auras, armor or resistance, shields, the log, `dealDamage`, the procs), heals, energize, burns,
  drains, leeches.
* `spells/auraapplication.d`: an aura's amounts and duration, its application to a unit, its periodic ticks done for
  whoever cast it, dispels.
* `spells/persistentareas.d` (persistent areas), `spells/spawning.d` (wild objects, totems), `spells/landing.d` (a charge's
  end).

What stays a kind's own: `spellhandlers.d` is the character's side (the cast opcodes, the cast in progress
(`generic`) and the one for the next swing (`nextSwing`), cooldowns by spell and category and the global
one, `checkCast`, `go`: cooldowns, cost, reagents, combo points, the targets, `SMSG_SPELL_GO`), with
`effecthandlers.d` (threat, taunts, leaps, traps), `classspells.d` and `physicalclasses.d` (class rules)
and `procs.d`; `creatures/casting.d` is the creature's (its cast flags, cast time, mana, its targets and
weapon rolls, its script's notifications, its persistent areas and totems).

## Auras

`auras.d` is a unit's `AuraSet`: applying (slot, refresh, stacks), removing, the aura fields, the
countdown of durations and periodic timers (`update` returns the ticks and the expired), and the
sums stats and speeds are made of. Players and creatures each have one. A cast's aura is put on a unit by
`auraapplication.applyAura`, whoever cast it; what it does then is the target's: `aurahandlers.d` for a player
(`auraEffects`: stats through `StatInputs.auras` and `refreshEquipmentStats`, speeds, roots, forms,
mounts; its own ticks; the interrupt flags), `Creature.receiveAura` and `refreshLook` for a creature (its
transform), and `Creature.refreshAuraMovement` (its slows, roots and stuns, on its next tick). An aura's
periodic damage on a creature taps and kills like any spell (`UnitRef.auraTick`, `auraapplication.periodicTick`).
When a player caster hands off, the target's node keeps ticking the aura with its original caster GUID
and settles the kill there. A player's shields absorb damage before it lands
(`absorbDamage`); damage shields strike back at melee attackers (`damageShields`); `procAuras` fires the
auras that trigger a spell on an event (`ProcFlag`), and a spell a proc casts sets off no procs.

## Quests

`quests.d` is the data: `Quest` (a `quest_template` row with what is derived from it on load), the
starters and enders by creature entry, the exclusive groups, `questXp`, and a character's
`QuestStatus`. A `PlayerState` keeps its `questStatus` by quest; its quest log is the
`PLAYER_QUEST_LOG_*` fields (`loadQuestLog` at login and arrival). `questhandlers.d` is the
session's side: who may take a quest and the dialog status, the quest giver packets, accepting,
completing, rewarding, and the objectives (`killedMonster` from the kill's rewards,
`questItemsChanged` from every inventory save, `hasQuestForItem` for loot).

## PvP

`pvp.d` keeps the PvP flags: what sets them, their timers, a zone's enforced areas, and combat
between players. Who may then attack whom is `relations.canAttack`: an
enemy player only if they are flagged (the target's flag decides), or both are in a free-for-all area.

* **The flag** (`UNIT_FLAG_PVP`). These set it, and each restarts a 5-minute timer:
  * `/pvp` (`CMSG_TOGGLE_PVP`, `PLAYER_FLAGS_PVP_DESIRED`);
  * an enforced zone: an enemy capital on any realm, and enemy and contested land on a PvP realm
    (`game_type` 1, 8 or 16);
  * hits between players outside duels: the attacker of a flagged player, and the victim of a
    flagged attacker;
  * healing a flagged player who is in combat.

  The timer only runs while none of these holds, and the flag goes when it runs out. The wish and
  the free-for-all flag do not outlast a logout.
* **Contested** (`PLAYER_FLAGS_CONTESTED_PVP`, 30 s out of combat). Attacking a flagged player makes
  you contested. A contested zone's guards (faction templates with flag `0x1000`) are then your
  enemies.
* **Free-for-all** (`PLAYER_FLAGS_FFA_PVP`): in areas flagged as arenas (the Gurubashi Arena), and
  everywhere on a free-for-all realm.
* **Pets.** A pet carries its owner's PvP flag. Its `Relating` carries the owner's player flags
  (`Creature.controllerPlayerFlags`), so the owner's flag decides whether it may attack a player.
  Creatures of factions that assist players (template flag `0x800`) are flagged from their spawn.
* **Honorless Target.** Arriving in an enforced zone by teleport or flight casts Honorless Target
  (2479) on the player: a kill of them gives no honour.
* **Not yet:** harmful spells that deal no damage (debuffs) do not flag yet; only damage and healing
  do.

## Honor

`honor.d` gives honour for kills, keeps a character's honour rows and totals, and holds the formulas
for points and ranks.

* **Kills.** A kill of an enemy player gives honour (`honorableKillPoints`) unless the victim is grey
  to the killer or an Honorless Target. The amount:
  * grows with the killer's level and the victim's rank;
  * falls by a tenth for each kill of the same victim that day, nothing from the tenth;
  * is capped at 400 and divided among the killer's living group members within 74 yards.

  A grey civilian creature of the other side that is flagged for PvP costs rank points at once
  (`dishonorableKillPoints`). A racial leader gives 398 to each member near the kill. Each gain sends
  `SMSG_PVP_CREDIT`.
* **Rows.** Each gain is a `character_honor_cp` row of the day. Kills and honour for today,
  yesterday, this week and last week, and lifetime kills, are counted from the rows and the stored
  columns. They are shown in the `PLAYER_FIELD_*_KILLS` and `_CONTRIBUTION` fields; the rank goes in
  `PLAYER_BYTES_3`, the highest rank in `PLAYER_FIELD_BYTES` and the rank bar in
  `PLAYER_FIELD_BYTES2`.
* **Ranks.** Rank points give the rank: Private or Scout below 2,000, then one rank per 5,000, up to
  Grand Marshal or High Warlord from 60,000, and four negative ranks below 0.
* **Saving.** `saveHonor` writes the columns and the new rows with the character's other saves.
* **Inspecting.** `MSG_INSPECT_HONOR_STATS` answers for a player within 28 yards who may not be
  attacked.
* **The week** (`honorweek.d`). It runs on `honor_maintenance_day`, checked at start-up and every 10 minutes. Only the realm's
  speaker runs it: the standalone server, or a cluster's coordinator, or the standby that takes over.
  * Each finished week since the last run is reckoned once.
  * In each faction, players with at least `min_honor_kills` kills that week stand in order of honour.
    The week's breakpoints give each place rank points, and the player's rating becomes the old one
    decayed by a fifth plus the earning (half the loss when it shrinks, at most 2,500 a week).
  * Last week's place goes into `honor_standing`.
  * Rows of weeks before last week are folded into the stored kill totals and deleted. Last week's
    rows stay, for its fields.
  * Online players then load their honour again, so no save of theirs overwrites the new values.
  * A week's earning is counted once, and the weeks reckoned are those since the last maintenance
    (not worked out from the rows left), so a restart never reckons a week twice.
* **What ranks bring.**
  * Items with a `RequiredHonorRank` cannot be equipped, used or bought below it. The highest rank
    reached counts, and buying also needs the item's level.
  * 10% more off at vendors friendly to the player's side, from visual rank 3.
  * 5% off repairs at PvP-flagged vendors from rank byte 6, and 10% from 8.
  * LocalDefense needs no negative rank, WorldDefense a visual rank of 11. The rank travels with
    channel commands across a cluster.
  * The Hall of Champions and the Hall of Legends need a visual rank of 6.
  * `CONDITION_PVP_RANK` is checked against the internal rank.
* **GM commands** (see "Chat commands"):
  * `.honor addpoints` adds honour with no victim;
  * `.honor addkills` only prints its messages, having no victim;
  * `.honor pvpcredit` sends the packet;
  * the two daily updates return false.
* **Days** are stored as `(year - 1900) << 16 | day of the year`, the schema's format. Arithmetic on
  them goes through the calendar, because subtracting 7 from such a number breaks across a new year.
* **Not yet:**
  * sharing PvP honour with group members on nodes other than the killer's;
  * Honorless Target's own effects beyond its presence.

## Reputation

`reputation.d` is reputation without the session: a `Reputation` per player (`PlayerState.reputation`,
made by `makePlayer` from `character_reputation`) holds each reputation-list faction's
`FactionState` (standing above the race's and class's base, flags), and does the changes:
`change` with spillover, war and peace on rank changes, visibility, the client's war and inactive
settings, loading and the rows to save (`takeChanged`). What changed is noted (`needSend`, `made`)
for `reputationhandlers.d` to send (`SMSG_SET_FACTION_VISIBLE`, `SMSG_SET_FACTION_STANDING`, and
`SMSG_INITIALIZE_FACTIONS` at login). The handlers also give the rewards (`rewardKillReputation`
from `rewardAtKill`, `rewardQuestReputation` from `rewardQuest`, scaled by `reputationGain`: less for
grey kills and low quests, and the rates), the price discount, and the standing a quest asks for. The relations read a
player's `Reputation` through `Relating.reputation`: its rank decides how a creature's faction
template sees it, its wars how it sees reputation factions.

## Auctions and mail

`auctionhouse.d` defines the auction record, deposits, cuts, and the linked houses.
`auctionhandlers.d` reads listings from MySQL and validates client requests. Listing creation
commits the deposit and escrow with the new listing. Bids and closures match the last observed bid
and commit the payment, refunds, and final deliveries together. `PostOffice.settleAuctions` handles
expiry once a minute on the coordinator or standalone server. The mail ID counter also supplies
auction IDs.

Player mail commits postage, the removal of attachments from the sender's inventory, and the
letter with its attachments together. Each attachment keeps its item GUID and uses the recipient
as its owner in `item_instance`. Claiming an attachment adds its inventory row or deletes its loose
item row if it merges into another stack. A settlement token lets the database retry a committed
send or auction operation after a lost reply.

## Death

`death.d` holds the graveyard choice (`closestGraveyard`, over `WorldData.graveyards` keyed by
area, zone or map and `WorldSafeLocs.dbc`) and the reclaim delay as pure functions, and the
`DeathHandlers` session mixin: dying (`playerDied`, from a creature's swing), releasing
(`buildPlayerRepop`, `repopAtGraveyard`), the ghost's look and speeds (`setGhost`, by hand until
there are auras), reclaiming, the spirit healer, the corpse query, the six-minute release timer, and
death at login and logout. A `PlayerState.deathState` (alive, corpse, ghost) is the server's own; the
client learns it from health 0 and `PLAYER_FLAGS_GHOST`, which is saved. `corpse.d`'s `Corpse` is
a plain `MapObject` the map shows like any other (`Map.addObject`, `removeObject`); `Map.objectVisibleTo`
hides spirit healers and guides from the living.

A dead creature keeps its place in the map's tick until its corpse timer runs out
(`Creature.corpseTimer`); then `Map.corpseExpired` takes it off the map. The context keeps
the respawn times (`respawnAt`, by spawn guid, saved in `creature_respawn`): a cell loading skips
spawns still dead, and once a second the creatures whose time has come are made anew where their
cell is loaded.

## Experience and loot

`experience.d` is experience for kills (what a creature is worth to a player of a level, and how a
group shares it) as pure functions. `loot.d` holds the loot tables (`LootStore`,
`LootTemplate`: entries, groups and references, loaded into `WorldData.loot`) and one drop, `Loot`:
its money and `LootItem`s, the owners, and per item who may still take it, with slot types,
statuses and rights (`canLoot`) by loot method, and the group's rolls (`LootRoll`). It knows
players only as `Looter`s found by guid (the session implements the interface: packets, storing an
item, money, the looting flag), so its tests drive it with plain objects.

`loothandlers.d` is the session's side: tapping (`tap`, from a swing's damage), the kill's rewards
(`rewardKill`: the tapper's group's experience, then the loot, `prepareBodyLoot` with
`setLootRights` for who may loot and whose turn it is), and the loot opcodes. A creature's tapped and
lootable dynamic flags differ by viewer: `Creature` is a `PerViewer`, whose `fieldFor` the map
applies to each viewer's copy of its create block and value updates (`Map.personalize`,
`flushObjectChanges`, `refreshViewers` when only the rights changed).

Creature combat numbers come from `selectLevel` (health, mana, armor, attack power and damage at the
creature's level, from `creature_template_classlevelstats`, `BaseDamageExp0` included, or else the
template's own); players' chances from `stats.meleeChances`.

## Talking to NPCs

`npcdata.d` loads what NPCs say and offer (`gossip_menu`, `gossip_menu_option`, `npc_text` and
`npc_text_broadcast_text`, `broadcast_text`, `npc_gossip`, `points_of_interest`,
`trainer_greeting`, `npc_trainer` and its templates, `npc_vendor` and its templates) into
`WorldData.npcs`, and `conditions.d` evaluates the `conditions` those rows name (`ConditionEntry`,
for the types this server has the data for; the others are never met).

`npchandlers.d` (`NpcHandlers`, mixed into the session) builds, sends and answers gossip menus: the
menu is built from the NPC's options whose condition
and NPC flag fit, shown with the `npc_text` whose condition is the highest one met, and its
options open submenus, map flags, the trainer or vendor list, the bank, or the hearthstone binding.
Options for services that do not exist yet are left out. `interactableNpc` finds the NPC a player
may use: it must be on the map, have the flag asked for, and stand within
5 yards plus both combat reaches.

A trainer's lesson learns the spell through the same `CharacterBuilder` that creates
characters: `loadAbilities` loads what the character knows (its saved spell rows, kept current in
`CharacterData.spells`, and its skills), then `learnInWorld` learns the spell and returns the new
abilities, the packets to send (`SMSG_LEARNED_SPELL`, or `SMSG_SUPERCEDED_SPELL` when a rank
replaces another) and the rows to save.

## Terrain

The map's line-of-sight check includes loaded doors and continuously animated elevators when the
vmap directory has the extractor's game-object model list. A door's current state controls whether
it blocks. For elevators with a path in `TransportAnimation.dbc`, the shared transport clock places
the mesh between the current keyframes. Each map copy indexes small swept areas by cell and keeps
one entry per mesh for larger sweeps. Long rays test the loaded meshes directly.
Replicas use the same geometry, the replicated door state and the shared transport clock.
While an elevator or its replica is loaded, the server uses the same animation to update its
passengers between movement packets. The client receives the platform's stationary coordinates
and the transport time so it can animate the platform locally.
The map uses the animated position for visibility and selects replica recipients from the
platform's current cell. The spawn cell still determines ownership. On an active map, the owning
node keeps the homes of long horizontal routes loaded so a tram can reach its other end even
when nobody is near its spawn.

A waypoint on the deck identifies the lift route. The server recognizes that point at a scheduled
stop even while the platform is away. A complete dry-land movement-map path can take the creature
around obstacles to a landing. It stays there until the deck and the static floor support the
crossing and the platform has time to spare. Once aboard, the creature rides until it can reach
its next waypoint from a landing.

The extractor (`extractor/maps.d`) turns each map's ADT tiles into `.map` files (version "z1.4"),
whose layout `mapfile.d` holds for both sides. `world/core/terrain.d` reads them: `GridMap` is one
533-yard tile, and `Terrain` a map's tiles, read the first time anything asks
about them. `WorldContext.terrain(map)` keeps one per map.

Buildings and doodads come from the vmaps (`vmap/`): the extractor
writes each model's collision triangles and every placement (`extractor/vmaps.d`), the assembler
builds bounding interval hierarchies over a map's placements, each model's groups and each group's
triangles (`extractor/assembler.d`, `vmap/bih.d`), and `vmap/maptree.d` loads a map's tree and its
tiles' placements as the terrain's tiles load. `Terrain.heightStatic` is the building surface or
the terrain the point stands on. `buildingArea` finds the building group a point
is in, which gives indoors and outdoors and, through `WMOAreaTable.dbc`, the areas inside buildings;
`isInLineOfSight` casts a ray through the placed models. The math is in `float` (`vmap/math.d`);
the files are version "VMAP_7.0".

A tile has 128 x 128 squares, each with four corner heights and a centre height; a height lookup
finds the triangle of the square the point is in and solves its plane. Each of the tile's 16 x 16 cells holds an `AreaTable.dbc` explore flag, which
`ClientData.areaByFlag` turns into the area, and the area into its zone. Liquids give a level and
whether a point is above, in or under them.

For a creature already swimming, a generated path between submerged points uses both endpoints'
depths. The map samples the route through the liquid and checks it against static and dynamic
geometry. If the straight route is blocked, it tries a complete path on the movement map's
water polygons, raises the corners above the floor and checks the resulting route again.
Swimmers use their swim speed and include height when checking melee reach.

`exploration.d` uses them: the zone is the server's, checked once a second and
after the client's `CMSG_ZONEUPDATE`; every 100 ms of movement, an area entered for the first time
sets its `PLAYER_EXPLORED_ZONES` bit and gives experience by the area's level
(`exploration_basexp`, `rate_xp_explore`). `giveXP` gives experience, with level-ups.

## Items

`inventory.d` is the item code: `Item` and `Bag` as one `Item` class (a bag has `contents`), and
`Inventory`, a character's items with the functions that check and change them. A position is a
`ushort`, as the client's packets give it: the bag in the high byte (`inventorySlotBag0` for the
character's own slots, else the slot of a worn or banked bag), the slot in the low byte.

```d
ItemPosCount[] dest;
if (inventory.canStoreNew(nullBag, nullSlot, dest, itemJerky, 10) == InventoryResult.ok)  // where would 10 go?
    inventory.storeNew(dest, itemJerky);                                                   // put them there
const error = inventory.swap(src, dst);                                                    // or why not
```

The checks (`canStore`, `canBank`, `canEquip`, `canUnequip`, `canUse`) only read; the changes
(`store`, `equip`, `remove`, `destroy`, `split`, `swap`, the buyback slots) are applied by the
caller once a check passes. What the rules ask about the owner (level, class, race,
skills, spells, dual wield) comes through the `InventoryOwner` interface, which `CharacterBuilder`
and `PlayerState` both implement: character creation equips and stores its starting items with the same
rules a player in the world is held to.

The inventory keeps two lists of what changed:

* **For the client:** items to create, items whose fields changed, items to forget. The owner's
  own fields (slot guids, what others see worn, buyback prices) are written into the player's
  `UpdateValues` directly. `itemhandlers.d: flushInventory` sends them all in one update: new and
  changed items first, then the player's fields that point at them, then the
  items gone.
* **For the database:** each item is new, changed or removed since the last save; `takeChanges`
  turns that queue into `character_inventory` and `item_instance` rows, which `saveInventory` writes
  in one transaction with the money. Every request is saved as it happens, not only with the
  periodic save, so a crash can neither undo a purchase nor return a sold item. Sold items wait in the
  buyback slots without rows, and are written again if bought back.

`itemhandlers.d` (`ItemHandlers`) is the character's side: moving, splitting, equipping, destroying
and banking items, ammo, bank bag slots, and the vendor's side: buying (limited stock is kept per
creature), selling, buyback and repairs (`DurabilityCosts.dbc` and `DurabilityQuality.dbc`). After a
change to what is worn, the player's stats are worked out again (`PlayerState.refreshEquipmentStats`).

## Teleports

`teleport.d: teleportTo` moves a player. On the same map it is a near teleport: the
player is at the destination at once, the client gets `MSG_MOVE_TELEPORT_ACK` and those around
`MSG_MOVE_TELEPORT`. To another map it is a far teleport:

```
server: SMSG_TRANSFER_PENDING, takes the player off its map, SMSG_NEW_WORLD
client: loads the map, MSG_MOVE_WORLDPORT_ACK
server: the world's login packets, the player's create block, the player added to the map
```

The session's `teleporting` field is the semaphore: until the client's answer, movement packets
are ignored. From the order on, the character's map and position are the destination's, so a
logout halfway saves the destination. `transferring` (between the two halves of a far teleport)
shows group members as "zone out" and keeps chat from reaching the old map.

Area triggers, GM commands, the movement check (which puts a cheater back) and `worldport` all
end in `teleportTo`. A map entrance is checked with `lockStatus`: level, raid group, items, quests handed in (`character_queststatus.rewarded`).

## Groups

`group.d` has `Groups`, the registry, and `Group`. Groups are loaded at start-up with their offline
members, so a member who logs in is put back in its group. `Group`'s methods (adding and removing
members, changing the leader, disbanding, converting to a raid, sending the list, ...) each write
their rows and tell the members online. `GroupService` (`groupservice.d`) runs every group command
with its checks; in a cluster one node runs it and the others mirror the groups (docs/CLUSTER.md).

Groups and channels reach players through `online.d`: an `OnlinePlayer` is an `Inhabitant` with
its staff capabilities, whether it is transferring, and `groupChanged()`. The `Directory` (the
context) finds players by guid or name, and says whether two see each other. When a player joins
or leaves a group, `groupChanged` updates its leader flag and sends both ways the health views that
changed. Members that do not see each other get
`SMSG_PARTY_MEMBER_STATS`: everything on joining and logging in, then the position every
`visibility_relocation_lower_limit` yards, the zone on zone changes, and the status on `/afk`.

## Channels

`channel.d` has `Channel` and `Channels`: one set per faction, or one shared set.
A channel exists while somebody is in it. Built-in channels are recognized by the patterns of
`ChatChannels.dbc` ("General - %s"). They have no owner, announce nobody, and follow the zone: on
`CMSG_ZONEUPDATE` a player in "General - Elwynn Forest" is moved to "General - Westfall". Every reply
is an `SMSG_CHANNEL_NOTIFY`, built by `notice(type, channel, extra...)`. `ChannelService`
(`channelservice.d`) runs every channel command; in a cluster it is a cluster service
(docs/CLUSTER.md).

## Chat commands

The [GM command reference](COMMANDS.md) covers setup, roles and command syntax.

* `commandtable.d` declares each action’s arguments, description, permission and preferred name.
  `commands.d` uses the same lookup for execution, help and group menus. It resolves exact names
  before existing abbreviations and converts arguments from the handler’s parameter types.
* Shortcuts point to the original permission path in the catalog. The login server and world
  workers read named roles and capabilities from the same login database through
  `auth/staffroles.d`. Accounts combine the grants of their assigned roles. Workers
  refresh access before dispatch and after handoff.
* Commands live in `world/gm/`, in modules named for their duties (`learn.d`, `cheat.d`, `guild.d`,
  `ticket.d`, `waypoint.d`, ...). Each takes a `GmCall` (`call.d`): its answers and the GM log, the
  target its `@needs` tag names, and its services as parameters. `actions.d` holds reusable gameplay
  actions. `targets.d` routes supported remote commands to the target player's worker.
  `chatstyle.d` formats colors and hyperlinks for both local and remote chat.
* `gmLog` records audited actions in the configured `gm_command_log` file. The reference is
  generated by `tools/commands_doc.py`.

## Testing

* **Unit tests** are in every module (`dub test`). Session tests run complete conversations with
  `testclient.d`'s scripted client, which holds its own half of the header cipher. Fixtures in
  `testdata.d` follow the real 1.12 ids, so the game logic runs its real code paths.
* **Live tests** use `tools/testclient.py` against running servers on real databases and real
  client data. Its update packet parser is written independently of the D code.

See [DEVELOPING.md](DEVELOPING.md) for how to run both.
