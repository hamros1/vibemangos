# Developing dmangos

For a first login, start with [Set up dmangos](SETUP.md). This guide covers development builds,
code changes and testing. Use the [source layout](SOURCE-LAYOUT.md) to find a module, and the
[glossary](GLOSSARY.md) for what `character`, `state`, `context`, `map` and the other common names are.

## Toolchain

```sh
source ~/dlang/dmd-2.114.0/activate   # DMD 2.114, dub 1.43
dub test                               # every module's unittests
dub build -c authserver                # or worldserver, extractor; add -b release-fast for optimized builds
```

Building also needs `g++` and `make`: dub first runs `thirdparty/Makefile`, which compiles Recast and
Detour (recastnavigation 1.6.0, vendored there) and the C interface to them
(`thirdparty/dmnav/dmnav.cpp`) into `thirdparty/build/libdmnav.a`. A plain `dmd` build of the tests
links it with `thirdparty/build/libdmnav.a -L-lstdc++`.

The login server, extractor and load generator compile the D modules they import. The world server
and `dub test` include the full source tree.

To check movement maps by hand, `tools/navpath.d` loads a map's tiles and prints the way between two
points (how to build it is in its header):

```sh
navpath /path/to/data 1 1007.8 -4446.2 11.2 1629.4 -4373.4 31.3   # Durotar into Orgrimmar, by the gate
```

The databases use the CMaNGOS Classic schema. See [database setup](SETUP.md#3-import-the-database-and-write-the-configs)
for a fresh install and [live tests](#live-tests-against-real-data) for the scripted client.

## Recipes

### Handle a new client packet

1. **Opcode.** Add it to `world/session/opcodes.d`, in value order, with the
   opcode's conventional upper-case name (`CMSG_...`, `SMSG_...`, `MSG_...`) and its value in the
   1.12 client's protocol.
2. **Layout.** Add the packet struct to its group in `protocol/` (docs/PROTOCOL.md). A client packet is a plain struct:

   ```d
   /// `CMSG_SET_SELECTION`
   struct ClientSetSelection
   {
       ulong guid;
   }
   ```

   If the layout depends on the contents (like movement or chat), give the struct a
   `static T read(ref ByteReader)`, and the dispatcher will use it.
3. **Handler.** Write it in the handler group of its area, e.g. `inworld.d` for the
   miscellaneous in-world packets (queries, settings, chat):

   ```d
   @Handles(Opcode.CMSG_SET_SELECTION, WorldState.inWorld)
   void handleSetSelection(const ClientSetSelection request)
   {
       ...
   }
   ```

   The method name must start with `handle`. Use one `@Handles` with an array to serve several
   opcodes, and add an `Opcode` parameter to tell them apart.
4. **Test.** Add a test that drives it through `TestClient` (see `inworld.d`'s tests).

### Send a new server packet

```d
/// `SMSG_STANDSTATE_UPDATE`
struct ServerStandStateUpdate
{
    mixin ServerPacket!(Opcode.SMSG_STANDSTATE_UPDATE);
    ubyte state;
}
...
send(ServerStandStateUpdate(1));
```

* **Fixed size:** add `static assert(wireSize!ServerX == n);` with the packet's size on the wire.
* **Variable layout:** declare a `@Remainder ubyte[] body_` and build the body in a function, as
  `queries.d` does for item queries and chat.

### Add a handler group

A new area of a player in the world (spells, groups, guilds) is a part of `Character`: a final class in the area's
directory, holding its handlers and its own state, which takes what it needs when it is made. `Mailbox`
(`world/social/mailhandlers.d`) is the model:

```d
/// The mailbox: letters sent, read and taken.
final class Mailbox
{
    private Character me;
    private WorldEnvironment env;
    private PostOffice postOffice;
    private uint delegate() nextMailId;

    this(Character me, WorldEnvironment env, PostOffice postOffice, uint delegate() nextMailId) { ... }

    @Handles(Opcode.CMSG_GET_MAIL_LIST, WorldState.inWorld)
    void handleGetMailList(const ClientGuid request) { ... }
}
```

Then make it in `Character`'s constructor (`mailbox = new Mailbox(this, env, context.postOffice, &ids.nextMailId)`),
add a field for it, and name the field in `Character`'s `PacketDispatch` list, which routes the packets of its
`@Handles` methods (a handler of the character screen goes to `WorldSession` instead).

Its constructor's parameters are its dependencies, in plain sight in review. What it still reaches through `me` is
recorded by `tools/harness/reach-lint.py`: each part's set of `Character`'s members is in
tools/harness/reach-uses.txt (those reached in its constructor apart), and may only shrink. Do not add a `mixin template` to `Character`: a mixin sees and can
change everything the character has, and the ones left are being made parts (docs/DESIGN-AUDIT.md, C1).

### Read another DBC file

In `world/data/clientdata.d`:

1. Declare the record struct, with fields in file order.
2. Write its format string, one letter per field of the file. The store checks at compile time that
   the struct matches the format, and at load time that the file matches both.
3. Add a `DbcStore!(Entry, format)` member, and add its `"member:FileName"` to the list in
   `ClientData.load`.
4. Make sure the extractor writes the file. It copies every DBC, so it normally does.

Take the layout from the file itself, not from a published format string: those are not always
right. `CharStartOutfit` is often described with one 4-byte field where the file has four 1-byte
fields, and only a loader that does not check record sizes gets away with it. Ours checks, so a
wrong format fails at load time.

### Read another world table

Add a query to `WorldData.load` (or to `SpellData.load` for spell tables):

```d
foreach (row; world.queryAs!(Row, "SELECT a, b, c FROM table")())   // Row: a struct, fields in column order
    ...
```

For wide tables, follow `itemDetailColumns` in `worlddata.d`: a CTFE table of
column → field pairs that the loader is generated from. Validate the rows as they load: skip
(and log) a row that names a template, item or spell that does not exist, rather than failing later.

### Read or write the characters database

1. Declare the method in the `WorldDatabase` interface (`world/data/database/package.d`).
2. Write the SQL in `CharacterStatements` (`world/character/store.d`), against the schema's columns
   exactly (the rows must stay readable by any server on the same schema), and forward to it from
   `MySqlWorldDatabase` (`database/mysql.d`).
3. Implement it in `MemoryWorldDatabase` (`database/memory.d`), so tests can see what was written.

### Change an object's fields

```d
player.values.setHealth(newHealth);
player.values.setPower(Power.rage, newRage);
player.values.addFlags!UNIT_FIELD_FLAGS(UnitFlags.pvp);
player.values.set!UNIT_FIELD_STAT0(Stat.stamina, 22);   // a field without a named accessor
flushPlayerChanges();     // a values block with exactly the changed fields
```

The fields game code reads most have named accessors on `UpdateValues` (`health`, `maxHealth`,
`mana`, `power(which)`, `level`, `factionTemplate`, `unitFlags`, each with its `set...`), and flags
are changed by name with `hasAnyFlag!F`, `addFlags!F` and `removeFlags!F`. Use them: a raw
`get!`/`set!` of a named field fails the check, and the other raw uses are counted
(`tools/harness/fields-lint.py`). A field read often enough deserves an accessor. For a raw use,
the field name decides the type, and a mismatch doesn't compile. Integers go to `int_` fields,
floats to `float_` fields, `ulong` to guids. An index may run on into the following fields if they
have the same type, and a contract checks that. To show an object to *another* player, send
`seenByEveryone` (plus `seenByOwner` for its owner) instead of `seenBySelf`.

### Write a GM command

Write the command as a function in the `world/gm/` module for its area, and register it in
`commandtable.d`. A command takes a `GmCall` (`world/gm/call.d`), never the whole `Character`:

```d
/// `.guild disband`: the selected player's guild is disbanded.
@needs(Target.guildMember)
Result handleGuildDisbandCommand(GmCall gm)
{
    const guildName = gm.target.guild.current().name;
    gm.ok(format!"Disbanded Guild: %s"(guildName));
    gm.target.gmDisbandGuild();
    return Result.done;
}
```

* `@needs(Target.x)` says what the command acts on (`player`, `playerOrSelf`, `otherPlayer`,
  `guildMember`, `creature`, `gameObject`). The dispatcher finds it before the command runs and puts
  it in `gm.target`, `gm.creature` or `gm.object`; if it is missing, the player is told what to select.
* Answer with `gm.ok` (it worked), `gm.fail` (it did not, and why), `gm.info` and `gm.say`. Every
  command is written to the GM log with its words and selection; `gm.log` adds what it changed.
* A service the command uses is a parameter (`WorldDatabase database`, `PlayerDirectory players`,
  `Guilds guilds`, ...; the list is `GmServices`). The dispatcher passes it in, so the signature
  shows everything the command touches.
* The other parameters are read from the typed words by their types. A type can read and check
  itself: `Period` (`1d2h`), `NamedPlayer`, `NamedCharacter`, `ItemEntry` (an entry or a
  shift-clicked link).
* Return `Result.done`, or `Result.syntax` to show the command's help.
* `gm.self` is the GM's own `Character`, for commands about the GM itself. Each use is counted
  (`tools/harness/gmcall-lint.py`), so prefer a target, a service or a `GmCall` member.

The catalog supplies the in-game usage, permission checks and generated reference. For example,
this is the action for `.wp move`.

```d
action("movehere", permit("world.waypoints"), "handleWaypointMoveHereCommand", "<point>",
    "Move a draft point to your position.", "move"),
```

The last argument is the preferred spelling. The original name stays in existing permission
paths, so `.wp move` uses `command.waypoint movehere`. Use `shortcut` to link to an action in
another group. Use the narrowest named capability that covers the action.

The dispatch code converts arguments to the handler’s parameter types. A default value makes an
argument optional. An omitted `Nullable` argument is null. `Rest` takes the rest of the line and
`OnOff` accepts `on` or `off`. Return false to show usage, or send a message and return true if
the input is valid but the action cannot run.

Use `greenSystemMessage`, `redSystemMessage` and `blueSystemMessage` for command feedback.
`chatstyle.d` owns the color palette and item and player link formatting.

Run `python3 tools/commands_doc.py` after editing the catalog.

### Write a script

Scripts are D structs in `source/dmangos/content/` (one module per dungeon or area; a new module is
added to `scriptModules` in `content/package.d`). docs/SCRIPTING.md has the design.

```d
import dmangos.scripting;

@creature("boss_example")                        // creature_template.ScriptName
struct Example
{
    enum Step : ubyte { bolt }                   // its own steps
    Schedule!Step steps;                         // timers are data: saved with the rest
    ubyte phase;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.every(Step.bolt, 8.seconds);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (phase == 0 && e.crossed(50))
        {
            phase = 1;
            me.say(-1000123);                    // a script_texts row
        }
    }

    void on(ref CreatureContext me, Step step)   // a step is due
    {
        me.castSpell(12345);                     // at its victim, by the usual rules
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        this = Example.init;                     // home after a fight it gave up
    }
}
```

Rules the build enforces: every `on` takes the context of its kind and one of its events (or a
step of one of its schedules), every schedule's steps have an `on`, no name is served twice, and the
state holds only values (numbers, enums, strings, arrays, structs, `EntityRef`s; mark caches
`@transient`). Keep entities as `EntityRef`, never as anything else: the context resolves them when
used. Test a script with the world in memory (`scripttests.d` has a boss and a dungeon).

### Teleport a player

Call `teleportTo(map, Position(x, y, z, o))` (`world/character/teleport.d`). It checks the destination and,
for another map, the map's entrance requirements; it returns false if the player may not go.
Never set `player.data.map` yourself: the client must load the map first.

### Reach a group or channel

`context.groups.of(guid)` is the player's group (null if none). `group.broadcast(opcode, body)`
sends to every member online, `group.updatePlayerOutOfRange(this, GroupUpdate.x)` sends member
stats to those who do not see the player. `context.channelsFor(this).find(name, this)` is a
channel the player may talk in.

### Add a configuration key

1. Add a field to `WorldConfig` (`world/core/config.d`), with `@JsonName("snake_case")`, its default,
   and a documentation comment saying what it does and in what unit.
2. Add it to `config/worldserver.example.json` and to the table in the README.

## Writing for a reader

The code should read without a tool to explain it. The [glossary](GLOSSARY.md) lists the common names.

* **Names say what a thing is.** A map is `map`, the world context `context`, a player's saved state `state`
  (a `PlayerState`), the player in the world `character`. When a name means something else here, rename it.
* **Doc comments are sentences.** Say what the function does, and in what unit: "Starts the cast, or answers
  the client why not." rather than "cast start; reason". Name what "it" and "its" stand for when the sentence
  before does not. Use `ditto` only for an overload or a getter/setter pair right after the documented one.
* **Sources are named in full.** Name a fact's source: "1.12's `Spell.dbc`", "WoWWiki 'Death', 2006-07". A
  rule only the reference cores give is "the cores' estimate". Name the core when one is cited
  (CMaNGOS `Player::SendRaidInfo`).
* **Arguments say what they are.** A `bool` parameter is a `Flag!"name"` (`endChannel(No.cancelled)`) or
  a small enum, a spell id a named constant, a field a named accessor (`values.health`).
* **Imports go at the top** (`import dmangos.protocol.packet : Packet;`). Use `imported!"..."` only where a
  module-level import cannot work.
* **Commit messages** say what changed and why, in sentences, for a reader who did not see the work.

The ratchets in `check.sh` count what can be counted (bare `true`/`false`, raw field reads, inline imports, long
functions and modules) and only let the counts fall: each run lowers a record whose count fell (commit the
record with the change), and `--write` refuses to raise one unless also given `--allow-raise`, for a raise the owner
agreed to (tools/harness/ratchet.py). The script API (`api-lint.py --write`) may still grow.

## Testing

### Unit tests

`dub test` runs every module's tests: 156 modules. Session tests use
`world/tests/testclient.d`. Importing it gives you a scripted client (`TestClient`), a pre-filled
in-memory database (`newDatabase`), contexts (`newContext`, `newCreationContext`),
`authenticate`, and for tests in the world `loggedIn` (an account and a character, logged in),
`chatBody`, `opcodesOf` and `bodyOf`. To let time pass, replace `context.clock`, as the movement
check's test does.

The client keeps what its update packets told it of objects' fields (`TestClient.view`, decoded from
the client's format, not with `objects/package.d`). `assertSeesItself` checks that the client sees every field
of its own player as the server holds it. `loggedIn` checks it after login. Call it after anything
that changes the player (the quest test does, after each step): a test of the server's values alone
missed that the quest log never reached the client. From the live server, `testclient.py`'s
`questlog[:ID]` shows the log as the client has it.

### The test harness

`tools/harness/` holds what every change goes through, against a private MariaDB with its own copy of
the databases (so load tests never touch a dev server's characters):

```sh
tools/harness/setup.sh SOURCE_DATADIR   # once: copies a stopped MariaDB data directory, writes configs
tools/harness/check.sh --fast [MODULE ...]  # before each push ("Test tiers" below): every module compiled for
                                        # each client version, the unit and real-data tests of the modules named
                                        # (all if none; a name or a prefix, dmangos.world.tests.realscripts_raids,
                                        # dmangos.cluster.), and unoptimized servers in $DMANGOS_HARNESS/fastbin
tools/harness/check.sh                  # the full check, once a merged wave of work: --fast's stages, release
                                        # builds (`-b release-fast`), the spell audit, the edits check, then the
                                        # cluster regression, the 2.4.3 and 3.3.5a logins and the 3.3.5a smoke
                                        # tests. `dub build -b release` for benchmarks.
tools/harness/check.sh --quick          # the full check without the regression, the logins and the smoke tests
WORLDSERVER=~/.cache/dmangos-harness/fastbin/worldserver AUTHSERVER=~/.cache/dmangos-harness/fastbin/authserver \
    python3 tools/harness/chaos.py -j 4 [CASE ...]  # chaos cases four at a time against the fast servers
tools/harness/regression.sh             # two nodes, 250 bots in a crowd while regions split and merge
python3 tools/harness/quorum.py         # three voters and a gateway, with clients connected during failover
python3 tools/harness/realms.py         # sign into two clusters through one login server and check isolation
python3 tools/harness/named_objects.py  # named spells and a clean handoff of saved spawns and a corpse
python3 tools/harness/named_objects.py --abrupt  # kill the worker and check the original respawn deadline
python3 tools/harness/group_loot.py     # two clients roll from separate nodes and only the winner receives the item
python3 tools/harness/group_loot.py --migrate-member  # vote from the original prompt after moving to a third node
tools/harness/bench.sh LABEL crowd 500  # one benchmark run (docs/BENCHMARKS.md), report in LABEL.md
tools/harness/db.sh start|stop|status
# The full check also runs tools/harness/spell-audit.py: every spell a player can learn (trainers, starting
# spells, talents, what they trigger) against what the server does; it fails on an effect left undone or an aura
# type the code never names, unless tools/harness/spell-audit-known.txt lists it with its reason.
```

The checks size themselves to the machine's free memory, not its cores: a unit-test compiler takes up
to 4 GB and the world server's release build 6 GB, so `check.sh` runs as many compilers as
`MemAvailable` allows (`CHECK_JOBS` overrides) and the real-data tests in up to 12 processes of about
1 GB (`CHECK_REAL_SHARDS`). Only one check on the machine builds at a time: every build holds
`flock` on `$XDG_RUNTIME_DIR/dmangos-build.lock` (`DMANGOS_BUILD_LOCK`), so checks in several
worktrees queue their compilers instead of running the machine out of memory together. The test
binary's runner (`source/dmangos/testrunner.d`) takes `DMANGOS_TEST_MODULES`, `DMANGOS_TEST_SHARD=i/n`
and `DMANGOS_TEST_TIMES=FILE` (each module's seconds). Every requested module name or prefix must
match a module with tests before the runner applies the shard filter.
Sessions checking at once from several worktrees each set `DMANGOS_BUILD_DIR` (their test
binary and fast servers) and share the harness's database; the cluster regression uses fixed ports
and schemas, so only one full check runs at a time.

The harness lives in `~/.cache/dmangos-harness` (`DMANGOS_HARNESS`). It needs an unpacked MariaDB
(`MARIADB_ROOT`, by default the dev server's in `~/dmangos-server/mariadb`) and extracted client data
(`CLIENT_DATA`, used read-only). It tests one client version (`DMANGOS_CLIENT_VERSION`, 1.12, the only one yet;
docs/VERSIONS.md), which names its three databases, the schemas the cluster tests make fresh copies of, and the
default client data. Its MariaDB listens on a private socket only and runs without grant tables. The regression requires all bots in the world at the end and both nodes still running.
It fails on crashes, lease lapses and writes refused by lease fencing. It records lease and write
failures in `regression/lease-failures.log` before the deliberate shutdown. Runs with at least
250 bots, 180 seconds of load and 60 seconds of idle time also require a region split, a region
merge and a player handoff. Set `EXPECT_BALANCING=1` to check these events in a shorter run or
`EXPECT_BALANCING=0` to skip those assertions.

### Test tiers

Three tiers, each a superset of the one before; times on the owner's machine with `CHECK_JOBS=2` (the gate's).

| Tier | When | What | Time |
|---|---|---|---|
| `check.sh --fast` | each batch, before a push | the source lints and ratchets (about 20 s), the unit tests of 1.12, 2.4.3 and 3.3.5a (each version's build of every module with `-unittest`, in groups of about 50 modules: 1.5 to 2 minutes each, where 1.12's alone took 10 minutes a module at a time; the 2.4.3 and 3.3.5a runs about 10 s each), the Forever patch, the 2.4.3 and 3.3.5a world servers compiled and their client data loaded, the world schema, the 3.3.5a world audit, the statement check, the 2.4.3 encounters, the world import, the real-data tests and unoptimized servers | about 11 minutes |
| `check.sh` (full) | once a merged wave of work | all of `--fast`, with release builds instead, the edits check and the spell audit, then the cluster regression (about 5 minutes), a 2.4.3 and a 3.3.5a client logging in (about 1.5 minutes each) and the 3.3.5a smoke tests, the quest and dungeon walks among them (`wrath-smoke.sh`, about 7 minutes) | about 32 minutes |
| `chaos.py` | after the full check, for a wave touching the cluster or persistence (crash recovery, handoff, saves) | the 37 crash and partition cases, four at once ("Cluster chaos suite") | about 19 minutes |

`--quick` is the full check without its last four stages. A stage whose data is missing (the 2.4.3 or 3.3.5a client
data, a reference database) says it skipped. The 2.4.3 and 3.3.5a unit tests leave out the modules listed in
`tools/harness/version-tests-known.txt`, whose tests still assume 1.12 (its layouts, formulas, or the test client,
which speaks 1.12); each of those is run alone too, and one that passes now fails the check until it is taken off.
Every other known-failure list works the same way ("passes now": take it off): the quest and dungeon walks', the
3.3.5a world audit's, the Forever validation's and the spell audit's fail on it; the two real-data sweeps'
(`realspell-known.txt`, `realnpc-known.txt`) only print it, as their outcomes can move with the random rolls.

### Cluster chaos suite

After harness setup and a release build, run the opt-in suite with
`python3 tools/harness/chaos.py`. It runs the quorum partition and heal, coordinator kill, paused
battlegroup host, gateway checkpoint retry, departure retry, lease lapse arrival, worker rejoin,
stall release, gateway return, C'Thun recovery, Sapphiron recovery, Four Horsemen recovery,
Kel'Thuzad recovery, Stratholme recovery, Ragnaros and Majordomo recovery, Zul'Gurub recovery,
Ahn'Qiraj recovery (the Bug Trio, the Twin Emperors, Ouro, Viscidus, Rajaxx's army), loot award
crash, migration stall, standby login and standby bundle cases against isolated fixtures. Use
`--repeat 3` to check repeatability. Each case prints the harness directory containing its process
logs and uses fresh login and character schemas.

Run the partition alone with `python3 tools/harness/quorum_partition.py`. Its loopback TCP
proxy cuts voter links between the two groups while the minority coordinator, its worker,
and the nonvoting gateway stay connected. The case checks that minority regions move to
the majority after release, the original gateway client recovers from its durable checkpoint,
and the old owners rejoin without overwriting the replacement's progress. The proxy runs
without firewall changes or elevated privileges.

Run `python3 tools/harness/departure_retry.py` to hold a gateway player's character row in a
second MariaDB session while the client disconnects. The worker's save keeps timing out, so it
must keep the departure until the row is free, then report it once, after the save; the same
account then logs in and speaks at once, while the gateway hands it to the worker, and must be
answered. The cluster runs with the default failure timeout and lease: the
stalled database must cost the worker neither a link nor its lease. It sets the server's
`innodb_lock_wait_timeout` to one second for its run and restores it afterwards.

Run `python3 tools/harness/lease_lapse_arrival.py` to drop the worker lease frames between the
coordinator and one worker at the proxy, so only that worker's lease lapses, in the same term and
with every link up. A gateway client sends chat during the handoff and receives its reply when
the lease returns. The test then lets the lease lapse again while that player is active. The same
worker must restore the character and answer chat on the original client connection.

Run `python3 tools/harness/worker_rejoin.py` to stop (`SIGSTOP`) the worker simulating a gateway
player until the coordinator drops it and the gateway restores the player elsewhere. Resumed, the
old process must be refused, wait for its own lease to lapse, and join again as a new incarnation
while the player plays on.

Run `python3 tools/harness/stall_release.py` to stall one worker's database with a held row, as
`departure_retry.py` does, in a cluster whose `database_stall_release_seconds` is 8. A stall shorter
than that must release nothing, and neither must one of every node's database (each node's row of
`dmangos_write_applied` held) that lasts longer. Held past the limit while the others write, the
worker must be fenced out: the gateway restores its player on another worker as last saved (the change
made during the stall rolled back), where it speaks and is answered, and the worker joins again as a new
incarnation. It sets `innodb_lock_wait_timeout` to one second for its run and restores it afterwards.

Run `python3 tools/harness/gateway_return.py` to chat through the gateway across a hand-off: the
client says a numbered line every 50 ms and ports to ground of its map another worker simulates, while
the proxy delays the gateway's frames to its first worker by 600 ms. The lines that reach that worker
after the player left must come back to the gateway (both log it) and, with the rest, be answered
once each, in the order said.

Run `python3 tools/harness/sapphiron_recovery.py --phase air` (or `ground`, or `birth`) to kill the
Naxxramas worker during Sapphiron's fight. Three scripted raid members on a gateway spring his
birth. The test then checks that their original sockets come back to the same copy with one
Sapphiron and his saved phase and timers. The air phase also checks the same ice block, a member
still frozen, and a single breath that spares the member behind the block. The test's
`waitactions:` steps send members where the frozen member's block gives cover.
[Sapphiron's crash points](CLUSTER.md#sapphirons-crash-points) has the details.

Run `python3 tools/harness/horsemen_recovery.py --phase kills` (or `wipe`) to kill the Naxxramas
worker during the Four Horsemen's fight. Three scripted raid members on a gateway slay Gothik and
come into the Horsemen's room. `kills` crashes after two horsemen fell, then after the last. It
checks the slain stay dead with their spirits, the survivors' health and mark timers, the members'
marks, the door, and one chest. `wipe` crashes after a wipe and checks the four are home and can
be fought again. [The Four Horsemen's crash points](CLUSTER.md#the-four-horsemens-crash-points)
has the details.
Run `python3 tools/harness/kelthuzad_recovery.py --phase waves` (or `guardians`) to kill the
Naxxramas worker during Kel'Thuzad's fight. Three scripted raid members on a gateway step on the
trigger in his chamber. The test checks that their original sockets come back to the same copy
with the same Kel'Thuzad, his living minions or guardians, and his saved timers: the next wave or
guardian comes when the saved timer says, once. The waves case then has the raid leave his chamber
(a wipe) and kills the worker again; the guardians case shackles a guardian first and kills him
after. The guardians case waits out his 5:25 first phase, so it takes about seven minutes.
[Kel'Thuzad's crash points](CLUSTER.md#kelthuzads-crash-points) has the details.

Run `python3 tools/harness/stratholme_recovery.py --phase ramstein` (or `ysida`) to kill the
Stratholme worker while its summoned encounters live. Two scripted party members on a gateway bring
out Ramstein, then the undead and the Black Guards, or open the Baron's run with Ysida caged. The test
checks that their original sockets come back to the same copy with the same summons, the slain still
dead, the Baron's door opening with the last guard, and Ysida taking "Dead Man's Plea" in after a
crash. [Stratholme's crash points](CLUSTER.md#stratholmes-crash-points) has the details.
Run `python3 tools/harness/ragnaros_recovery.py --phase fight` (or `wipe`) to kill the Molten Core
worker during Ragnaros' fight. The test rewrites the copy's saved state with the runes doused and
Majordomo's fight won, and kills the worker once to bring it in. Three scripted raid members on a
gateway then ask Majordomo, who summons Ragnaros. `fight` checks that the original sockets come back
to the same Ragnaros at his health, that he submerges on his saved timer and that his death stays
recorded after another crash. `wipe` crashes after a wipe and checks that Majordomo summons him anew.
`--phase majordomo` rewrites the state with Majordomo not yet fought, crashes in his fight with three
of his guards slain, and checks that the same Majordomo and five guards come back and that he submits.
The fight case waits out his first three minutes, so it takes about six minutes.
[Ragnaros' crash points](CLUSTER.md#ragnaros-crash-points) has the details.

Run `python3 tools/harness/zulgurub_recovery.py --phase arlokk` (or `mandokir`) to kill the
Zul'Gurub worker during Arlokk's fight, or as Mandokir comes down from his perch. `arlokk` checks the
same Arlokk at her health, her forcefield shut and her prowlers, and after her death and another
crash the forcefield open and the gong calling no Arlokk. `mandokir` checks that he comes down again
and fights. [Zul'Gurub's crash points](CLUSTER.md#zulgurubs-crash-points) has the details.
Run `python3 tools/harness/ahnqiraj_recovery.py --phase trio` (or `twins`, `ouro`, `viscidus` or
`army`) to kill the worker of an Ahn'Qiraj raid. In the Temple, `trio` crashes with Lord Kri
devoured and checks that the same Yauj and Vem come back without him and that the last of them dies,
then crashes again after her death. `twins` crashes just after the Twin Emperors' pull and checks
that they come back fighting with the door to them shut, and that their deaths open both doors.
`ouro` crashes just after the raid's approach wakes Ouro from his sand and checks that the same Ouro
fights on, then crashes again after his death and checks that neither he nor his sand comes back. In
the Ruins, `army` crashes in the third of the army's waves and checks that the same General Andorov
comes back where he fights and that the waves go on from there to Rajaxx. The army case waits for
Andorov's walk to the gates, so it takes about six minutes. [The Ahn'Qiraj raids' crash
points](CLUSTER.md#the-ahnqiraj-raids-crash-points) has the details.

Run `python3 tools/harness/loot_award_crash.py` to kill (`SIGKILL`) a party member's worker after
it claims a remote loot award, while a second MariaDB session locks the member's inventory so the
item's write waits. The award must stay claimed, not stored. The gateway restores the member on
another worker, and the award sent again must store exactly one copy of the prize.

Run `python3 tools/harness/migration_stall.py` to teleport a gateway player to the other continent,
simulated by another worker, while a second MariaDB session holds the character's row. The old worker
must not wait for the save: the player leaves it at once, and the next worker holds the arrival, with no
link timeout and no lease lapse. Once the row is free, the save is written, the player arrives there, and
it plays on.

Run `python3 tools/harness/migration_sender_lost.py` for the same move with the old worker killed
(`SIGKILL`) while the next one holds the arrival for its save. The next worker must see the old one gone,
wait for its lease and the margin to run out, then load the player from the database; the player plays on.

The three set `innodb_lock_wait_timeout` to one second for their run, as `departure_retry.py` does.
Run `python3 tools/harness/standby_login.py` in single-standby mode (a coordinator, its standby, two
workers): while an account plays on one worker, the coordinator is killed and the account logs in on the
other at once. Watching both workers' logs every 50 ms, the case fails if the second login enters the
world before the first has left it; the standby must evict the first, and the second must play.

Run `python3 tools/harness/standby_bundle.py` in single-standby mode with a gateway: a gateway player
plays on a worker, the proxy holds that worker's frames to the coordinator for two seconds, the worker is
stopped cleanly (it drains), and the coordinator is killed as soon as the worker has sent its releases.
The test compares the original and resent bundles byte for byte and checks that each region
arrives once with its original object count. The worker must keep its lease through the takeover, and
the standby must grant it nothing: the player moves on to the standby, saved, not restored from its checkpoint. On the
original connection the NPC's GUID must still be visible after the chat reply. The test also checks for duplicate appearances.

Run `python3 tools/harness/battleground_recovery.py --cross-realm --map arathi` to kill the
active match worker and check the same match's objectives, scoreboard and PvP on its standby.
Both scripted clients verify that Stables still shows a single pickup, then one walks onto it
and checks that its buff fires and the object disappears.

### Live tests against real data

For two players, run two clients at once: one listening, one acting.

```sh
python3 tools/testclient.py 3724 tester PASS login:Me listen:2 accept listen:3 join:Club listen:5 logout &
python3 tools/testclient.py 3724 tester2 PASS2 login:Other invite:Me listen:3 party:hi join:Club chan:Club:yo whisper:me:psst logout
```

A game master can try teleports and commands alone:

```sh
python3 tools/testclient.py 3724 tester PASS login:Me "cmd:.recall port goldshire" cmd:.gps \
    "cmd:.worldport 0 -11208.5 1685.34 25.76" trigger:78 "cmd:.cheat triggerpass" trigger:78 logout
```

The client answers teleports by itself, as the real one does.

A battleground, alone (`.battleground forcestart` makes a copy for whoever waits; a GM account gets
no Deserter for leaving): at the Orgrimmar battlemaster for Warsong Gulch,

```sh
python3 tools/testclient.py 3724 tester PASS login:Me "cmd:.worldport 1 1985 -4794 56" bgjoin:3890:489 \
    "cmd:.battleground forcestart" bgport:489:1 pvplog listen:5 bgleave:489 logout
```

Trading and moving items, next to a vendor with repairs (Andrew Krighton in Goldshire):

```sh
python3 tools/testclient.py 3724 tester PASS login:Me listen:2 move:-9463:88:58.3 npc:2046 vendor \
    buy:1201 inv equip:27 sell:27 buyback:0 split:25:30:5 destroy:30 tobank:23 frombank:39 repair inv logout
```

`inv` prints the items as the client knows them, so a slot pointing at an item the client was
never sent, or one it was told to forget, fails the run.

Creature movement: listening in Goldshire prints every `SMSG_MONSTER_MOVE` (`[monster moves]`, with
its start, destination, point count and duration) and, for creatures that come into sight mid-walk,
the walk in their create block (`[walking]`). The second login shows the latter: the cells are
loaded and their creatures under way.

```sh
python3 tools/testclient.py 3724 tester PASS login:Me listen:25 logout
```

Pets: a hunter (with Tame Beast, Dismiss Pet and Call Pet learned) tames the nearest Mottled Boar in
the Valley of Trials, sends it at a Scorpid Worker, dismisses it and calls it back. `[pet spells]`
prints the bar as each `SMSG_PET_SPELLS` gives it; `pet:` presses a button of it (`attack` at the
creature last `target`ed), `petname:N` asks for pet number N's name, `petrename:`, `petabandon`, and
`stablelist:`, `buystableslot:`, `stablepet:`, `unstable:` take a stable master's entry.

```sh
python3 tools/testclient.py 3724 tester PASS login:Hunter listen:2 approach:3098:8 cast:1515:3098 listen:22 \
    target:3124 pet:attack listen:10 cast:2641 listen:6 cast:883 listen:3 logout
```


`tools/testclient.py` is a scripted 1.12.1 client written in Python, independent of the D code
(see its header for the actions):

```sh
python3 tools/testclient.py 3724 tester PASSWORD create:Probe:1:1 login:Probe query move:1:2:3 say:hi logout delete:Probe
```

It checks the update packet structure on its own: the mask sizes against the client's field
counts, that every slot points at an object the client was sent, and that no byte is left over.

You need running servers with the databases and extracted DBCs. `~/dmangos-server` (outside the
repo) has that set up: a portable MariaDB, its start and stop scripts, and a test account. To build such
a setup from scratch without root:

* Use `apt-get download` with `dpkg -x` to unpack `libmariadb3`, `mariadb-server-core` and
  `mariadb-client-core`, then run `mariadbd --no-defaults` with a private data directory and
  socket.
* Import the [fresh-install SQL and world archive](SETUP.md#3-import-the-database-and-write-the-configs) with
  `tools/database.sh install sql/local/classicmangos.sql.gz --socket=/path/to/mysql.sock`.
* Extract the DBCs with `bin/extractor -i CLIENT -o DATA` and point `data_dir` at `DATA`.
* Create accounts with `bin/authserver --config ... account create NAME PASSWORD`.

Restart the servers after rebuilding. Right after a start, the realm shows as offline for up to
5 seconds, until the login server's next realm list refresh.

### Load tests

`bin/loadgen` (`dub build -c loadgen`) logs in hundreds of headless clients and makes them play;
`tools/bench.sh` starts a fresh server, runs one scenario and appends the report. Point both at a
test copy of the databases: the generator creates accounts, writes session keys and moves
characters. docs/BENCHMARKS.md has the scenarios, the baseline and how to read the numbers.

```sh
CONFIG=bench.json WORLD=127.0.0.1:8085 LOGIN_DB=... CHARACTER_DB=... WORLD_DB=... \
    tools/bench.sh crowd 250 --duration 60 --warmup 10
```

To see exactly what a client is sent, one bot can say chat commands and print every packet it
receives:
* `--commands` takes commands separated by `;`, said `--command-seconds` apart. The bots' accounts
  become administrators.
* `--trace` prints each packet with its opcode, its length and its first bytes.

For example, retracing a player's way across the nodes of a cluster:

```sh
bin/loadgen --world 127.0.0.1:8085 --login-db ... --character-db ... --world-db ... --bots 1 \
    --prefix PROBE --scenario idle --chat 0 --warmup 1 --duration 40 --trace \
    --commands ".recall port orgrimmar;.recall port gmisland;.recall port orgrimmar;.mod speed 5"
```

Without `perf`, `tools/gdb-sample.py` profiles by sampling: gdb runs the server (built with `-g`)
and records the main thread's stack whenever the server is interrupted, and
`tools/gdb-summary.py` counts the functions. While a load test runs:

```sh
SAMPLE_OUT=samples.txt gdb -q -batch -x tools/gdb-sample.py --args $PWD/bin/worldserver -c bench.json &
while kill -INT "$(pgrep -f "^$PWD/bin/worldserver")"; do sleep 0.1; done &   # stop it when done
touch samples.txt.stop      # then interrupt once more: gdb detaches
python3 tools/gdb-summary.py samples.txt
```

A server slower than it should be says where: a loop iteration over 500 ms is logged with its
time split between receiving, the tick and sending; a tick over 500 ms with its time in players and
maps; and a single packet over 200 ms with its opcode.

### A local cluster

Start with the [two-node local setup](SETUP.md#4-start-the-servers). For a three-node failover
test, make three world server configs and give each a `cluster` object
with its own `node_id` (1, 2, 3) and `listen_port` (9000, 9001, 9002), all with
`"coordinator": "127.0.0.1:9000"`, and `metrics_interval_seconds` at 10 to see the links in the log.
Node 1 is the coordinator. Give one other node `"standby": true` and it takes over when the
coordinator dies (`kill -9` the coordinator to see it); `kill` (SIGTERM) a member to see it drain
its regions to the others first (docs/CLUSTER.md).

```sh
for n in 1 2 3; do bin/worldserver -c node$n.json > node$n.log 2>&1 & done
grep -h "cluster:" node*.log
```

Every node serves clients on its own world port (`say:`, `yell:` and `whisper:` in the test client
show speech crossing nodes). `tools/testclient.py` normally connects where the
realm list points (the coordinator steers it to the least busy node); `WORLD=127.0.0.1:38086` in its
environment connects it to a given node instead.

`kill -9` a member to see it leave the view at once, `kill -STOP` one to see it dropped after
`failure_timeout_ms`, and start a second process with a node's id (on another port) to see the
older one fenced. docs/research/CLUSTER-HISTORY.md records what each stage of the cluster was tested with.

### The real client

Point `realmlist.wtf` at 127.0.0.1. If the client hangs on the loading screen, the last update
packet was wrong. Check `logs/worldserver.log`, then run `tools/testclient.py`'s `login` action on
the same character: its parser points at the broken block.

## Pitfalls found so far

* **Character's mixins share one namespace.** A member that `Character` defines itself silently hides a
  mixin's member of the same name, and two mixins defining the same name collide only where it is used.
  `tools/harness/mixin-names.py` (run by `check.sh`) reports any name defined twice. A mixin method
  that implements one of `Character`'s interfaces needs no forwarder: give it the interface's name
  and make it `public`.

These are facts about the database, its data and the 1.12 client that the code relies on, and
that cost time to find.

* **`character_spell` does not hold default spells**, or spells taught by skills. They are learned
  again at every login. Load only `character_spell`, and the spellbook comes up nearly empty.
* **Update field types matter on the wire.** The five stats, their bonus fields and resistances
  are integers on the wire, even where the server computes them as floats. Attack times are
  integers too. `PLAYER_FIELD_MOD_DAMAGE_DONE_PCT` is sent as a float, though field tables often
  list it as an integer. `updatefields.d` encodes all of this.
* **Visibility:** health is `DYNAMIC` (strangers see a percentage), money and inventory are
  `PRIVATE`, and item durability and stack size are `OWNER_ONLY`.
* **Update packets** over 100 bytes are zlib-compressed (`SMSG_COMPRESSED_UPDATE_OBJECT`, prefixed
  with the plain size). A values block always carries the full field mask (41 words for a player),
  so even a one-field change is usually compressed.
* **The player's own create block** is `CREATE_OBJECT2` with flags `SELF | ALL | LIVING |
  HAS_POSITION` (0x71). Items are `CREATE_OBJECT` with `ALL`. The items come before the player.
* **Movement:** client→server movement packets carry no guid. When relaying them to others, put
  the mover's packed guid first. The transport guid inside `MovementInfo` is a full `uint64` in
  1.12, not packed.
* **Inventory:** `character_inventory.bag` is the *bag item's guid*, not a slot. Load with
  `ORDER BY bag` so bags exist before their contents. `PLAYER_FIELD_INV_SLOT_HEAD` continues over
  bags, backpack, bank, buyback and keyring: 113 guids in a row.
* **`CharStartOutfit.dbc`**: race, class, gender and outfit are 4 separate bytes.
* **`SMSG_MESSAGECHAT` starts with a one-byte chat type**, though `CMSG_MESSAGECHAT` sends it as a
  uint32. The first version wrote four bytes. That passed its own unit test, but the independent
  Python decoder caught it.
* **Field constants share offsets across object types** (`ITEM_FIELD_SPELL_CHARGES` and
  `UNIT_FIELD_TARGET` are both 16). D shares a template instance between alias arguments of equal
  value, so `set!(alias field)` could not tell them apart. That's why field constants are
  `UpdateFieldId` values carrying their table row.
* **Not every `MSG_MOVE_*` is a move.** `MSG_MOVE_TELEPORT_ACK` and `MSG_MOVE_WORLDPORT_ACK` are
  the client's answers to teleports, and `MSG_MOVE_TELEPORT` is sent to others. `movementOpcodes`
  leaves them out; adding them to `Opcode` would otherwise route them to the movement handler.
* **A far teleport makes the client forget every object.** After `MSG_MOVE_WORLDPORT_ACK` the
  server sends most of the login packets again, and the player's create block with its items.
* **Area trigger positions come from `AreaTrigger.dbc`**, and a trigger counts within its radius
  plus 5 yards. Test positions should be taken from the file: a made-up one 13 yards off is
  ignored.
* **Group health views:** health is `DYNAMIC`, so joining or leaving a group changes what members
  in sight see without any field changing. `groupChanged` sends those values on purpose,
  as a forced update of the health fields.
* **The client sends `MSG_MOVE_TELEPORT_ACK` with a full 8-byte guid**, not a packed one; the
  server's `MSG_MOVE_TELEPORT_ACK` has a packed one.
* **Packets for another player are sent by the server loop.** A session that delivers to another
  (chat, moves, group updates, GM commands) only queues the bytes; `TcpServer.run` collects every
  session's output on each pass. It used to collect it only when that client sent something, which
  delayed everything an idle player should see until its next ping. Scripted clients that keep
  sending hide that kind of bug, so live tests should include a client that only listens.
* **`.modify` field types:** the typed setters reject a float for an integer field at compile
  time, so a `modifiableFields` row with the wrong field does not compile.
* **Update field offsets are absolute.** `updatefields.d` gives every field its
  slot from the start of the object (`UNIT_NPC_FLAGS` is slot 0x93); some tools and posts give them
  relative to the type's start. The Python client's debug prints once added `OBJECT_END` twice.
* **Creature health comes from `creature_template_classlevelstats`**, times the template's
  `HealthMultiplier`, not from `MinLevelHealth`. The latter is used only without a stats row.
* **`creature.id` can be 0**: the spawn takes an entry from `creature_spawn_entry` or its spawn
  group. Pools and spawn groups decide which spawns are up; spawning every row gives several copies
  of rare creatures and thousands of extra herbs and veins.
* **Logging out takes 20 seconds** for player accounts. Session tests log out at once because
  `newCreationContext` sets `instant_logout` to 0; the tick test sets it back.
* **Ids** come from `MAX(id) + 1` at start-up for standalone servers, which each require
  their own characters database. Cluster nodes share a characters database and receive
  blocks of IDs from their coordinator.
* **Client builds:** 5875, 6005 and 6141 share the world protocol. The login protocol differs
  slightly. See the [protocol notes](CONFIGURATION.md#protocol-notes).
