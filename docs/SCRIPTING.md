# Scripting

How gameplay that the database cannot describe (boss fights, dungeon doors and encounters, escort
quests, special spells, scripted objects and triggers) is written for dmangos, in D, with the
framework in `dmangos.scripting` and the scripts in `dmangos.content`.

Status: the framework with creature, dungeon (instance), game object, spell, area trigger, scripted
event, item and world map scripts, their persistence, gossip (menus of the database's or the script's
own) and quest events, script movement, escorts, and signals between scripts on different nodes is
implemented and tested. Command scripts are planned.

## Principles

1. **Scripts are bound to data by name.** The world database's `ScriptName` columns (the scripts
   answer to over 1,200 creature names, and game objects, area triggers, events and dungeons have them too) say which
   script serves which row. The schema stays as it is.
2. **Events are typed.** A handler takes one event struct; a misspelt event fails to compile, and a
   server need not raise an event no script handles.
3. **Scripts hold no pointers.** An object a script refers to may leave the map, or be simulated on
   another machine; a script holds an identity and asks for it to be resolved at the moment of use.
4. **All script state is plain data.** Timers, phases and components are fields of a struct, so a
   script's state can be saved, sent to another node with its creature, and (later) carried across a
   reload. No coroutines, fibers or closures hold state.
5. **One language.** D's templates and attributes give the concise declarations and generated glue a
   scripting language is usually used for, with static checking, no marshalling, and no second
   runtime or collector.

## The design

### The parts

| Layer | Package | What it is |
|---|---|---|
| Core | `dmangos.world`, `dmangos.cluster` | Simulation, rules, persistence, the cluster |
| Framework | `dmangos.scripting` | Registration, dispatch, schedules, state persistence, the script API and the *host* interfaces the core implements |
| Scripts | `dmangos.content` | Gameplay: one module per area or dungeon |
| Data | world database | `ScriptName` columns, `script_texts`; saved script state in `instance.data` |

The framework does not import the core: it declares what it needs as interfaces (`CreatureHost`,
`InstanceHost`), which the core implements. Scripts import only `dmangos.scripting` (their unit tests also the
world's test kit). A script therefore
cannot reach a `Creature`, a `Map` or a session: what it can do is exactly what the API offers, and
every operation goes through the same checks a player's action would.

### A script is a struct

```d
@creature("boss_mr_smite")
struct MrSmite
{
    enum Step : ubyte { slam, stomp, rearm }
    Schedule!Step steps;            // when to do what: plain data
    ubyte phase;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.say(sayAggro);
        steps.every(Step.slam, 9.seconds);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (phase == 0 && e.crossed(66)) ...
    }

    void on(ref CreatureContext me, Step step) { ... }   // a step of `steps` is due
}
```

* **Registration** is a UDA (`@creature`, `@instance`, ...) with the `ScriptName` of the rows it
  serves. `dmangos.content` lists its modules once; `ScriptRegistry` walks them with
  `static foreach` and `__traits(getAttributes)` at compile time and builds a table sorted by name.
  Two scripts with one name fail the build (a CTFE check). At start-up the world reports names in
  the database that no script serves and scripts no row uses.
* **Handlers are overloads of `on`** taking the context and one event struct. Which events a script
  handles is found at compile time; for each script type a table of function pointers is generated
  with `null` for events it ignores. Dispatch is: look up the handle's table, test one pointer,
  call. Each kind of script has its own context and event list, so a creature event cannot be sent
  to a dungeon script by mistake, and an `on` with a misspelt event type fails to compile.
* **Events are small value structs** built on the stack (`EnteredCombat { EntityRef enemy; }`,
  `Damaged { EntityRef attacker; uint amount; ubyte before, after; }`), passed by `ref const`.
  Raising one allocates nothing.

### State: owned by the framework, plain data, serializable

* A script's struct lives in a pool of its type (`ScriptPool!S`): fixed chunks of structs that are
  never moved, so a handler may spawn more scripted creatures while it runs. The entity holds an
  8-byte `ScriptHandle` (script id, slot, generation); a stale handle (the creature is gone, the
  slot reused) is detected by its generation.
* **Time is data.** A `Schedule!E` is a small fixed array of (step, due, repeat) in milliseconds of
  simulation time, advanced by the creature's own tick. A repeating step keeps its rhythm; beats
  missed in a long pause are not made up (the step runs once). Timelines are therefore not coroutines or
  fibers (whose stacks cannot be written to a database or sent to another node) and not closures
  (which capture pointers). A boss fight is a set of steps and a phase variable: plain data.
* **Persistence by reflection.** `saveScript`/`loadScript` serialize every field of the struct
  except those marked `@transient`, recursively, with a layout fingerprint computed at compile time
  from field names, types, and enum values. Existing saves load against matching layouts.
  Fields added at the end and marked `@appended` use their defaults when the saved layout ends
  before those fields. An unknown layout starts the script fresh.
  The same bytes move creatures between nodes and save dungeon scripts in `instance.data`.

### Entities are handles

Scripts never hold an object. They hold an `EntityRef` (the guid, stable across nodes and
migrations) and ask the context to act on it: `me.castSpell(spell, target)`, `me.healthPercentOf(who)`.
The context resolves the guid at the moment of the call, on this node, and refuses (with a result
code) what is not here or not allowed. Nothing a script keeps can dangle.

### Authority and the cluster

* **Scripts run where the simulation is.** Events are raised by the creature's AI, which only the
  owning node runs; replicas never run scripts, so replication never fires an event twice.
* **Migration carries the script.** A creature moving to another node with its region carries its
  script's state in its migration state; the new owner rebuilds the struct from it. Dungeon
  scripts move with their dungeon (`dungeonGained` reads `instance.data`).
* **Cross-node actions are messages** to the owner, through the cluster's existing links (the
  script signal, below), carrying the sender's identity and a sequence number so a resent message
  is applied once. A script cannot change an entity another node simulates directly: the context
  does not resolve replicas for writing.

### Kinds of scripts

| Kind | UDA | Bound by | Events (implemented / planned) |
|---|---|---|---|
| Creature | `@creature` | `creature_template.ScriptName` | spawned, reset, entered combat, damaged, killed a unit, died, evaded, spell hit, signal, steps, movement done, gossip hello and select, quest accepted and rewarded, a creature it summoned died (or went) or arrived where it sent it, a player in sight, a text emote at it, an aura of its gone (`AuraRemoved`: run out, dispelled, cancelled or taken away), gone alive (`Unsummoned`: its time up, its owner took it away); *summoned* |
| Dungeon | `@instance` | `instance_template.ScriptName` | creature or object loaded (summons too), creature died, signal, a creature engaged or evaded (an encounter's start and wipe), scripted event (`scripted_event_id`: a spell's or a goober's event), a player entered, an object used, a question asked (`Asked`, answered with `answer`), its state read back after a restart (`Restored`), steps of its own schedules |
| Game object | `@gameObject` | `gameobject_template.ScriptName` | used, signal, spawned (put in the world), a quest accepted from it, its trap set off (`TrapSprung`, refusable), its loot done with (`Looted`: a chest emptied), steps of its own schedules; *state changed* |
| Area trigger | `@areaTrigger` | `scripted_areatrigger` | entered |
| Scripted event | `@scriptedEvent` | `scripted_event_id` | started (`EventStarted`: a player's or a creature's `SEND_EVENT` spell, a goober's event), around the player who started it or is its target; then the dungeon's `EventHappened`, then `dbscripts_on_event` |
| Item | `@item` | `item_template.ScriptName` | used (`ItemUsed`; `consume` makes the use fail) |
| Spell | `@spell` | `spell_scripts`; `@spellIds` beside it: spells by id that no row names (CMaNGOS's core cases) | a dummy or script effect hit (a player's or a creature's cast), an aura applied (on a player, whoever cast it; on a creature), its periodic tick on a creature (the amount changeable), a player's cast checked (`CastChecked`, refusable) and started (`CastStarted`), a heartbeat of an aura on a player (`AuraHeartbeat`, every five seconds), an aura's end (`AuraEnded`, whether it ran out), a periodic tick on a player done (`AuraTickEnded`), a creature's spell, or a player's area, about to reach a target (`TargetChecked`, which may pass it over), an aura's proc on a player (`AuraProcced`: done by the script, refused, or left to its data) or at a blow on a creature, a player's cast going (`SpellCast`, before its hits: Execute) and where it landed (`SpellLanded`, hit or missed), its aura clicked off by a player (`AuraCancelling`, refusable: Sentry Totem's sight switched), a summon made (`SummonMade`), a destination chosen (`DestinationChosen`, movable), a creature's cast finished (`SpellFinished`); the class calls: a cast with its own amounts, power set, cooldowns ended, an effect's amount, spell power, the auras that affect the spell, the highest rank known cast; a creature's new entry and stand state, a player's class; a player's charm and equipment, a unit's level, a summon's following, a creature's hands, a place kept on an aura, a creature sent home, a corpse marked used, `UNIT_FIELD_FLAGS_2`, aura states, an unseen creature's watch, a threat list; a player's stat, reputation rank and `/roll`, an item given, what is left of an aura's amount, a creature's skin harvested, a recipe discovered; *a creature's cast checked, heartbeats of creatures' auras* |
| World map | `@world` | `world_template.ScriptName` (a continent) | a creature of it died (`summoned` says whether a script's), signal (`signalDungeon` on the continent), asked, steps of its own schedules; *player login/logout, level, zone change, world events* |
| Command | `@command` | its name | *a GM command of a script* |

Each kind adds a context type, an event list and a host interface; the registry, pools, schedules
and persistence are shared, so a new kind is a few dozen lines in the framework.

### Where a spell's special case goes

One rule for every spell, a class's, an item's or a boss's alike:

* **The engine** (`world/spells/`) holds what works from the client's data for every spell: the formulas (damage,
  healing, hit, crit, resistances, coefficients), the proc engine, the aura and effect machinery, and the generic
  class mechanics the data drives (forms, combo points, runes, totems, shapeshift bars, spell families' modifiers). It
  names no spell id unless that id is the data's own gap (a table the client lacks, like attack-power shares).
* **Content** (`content/`) holds what one spell does that the client's data cannot say: a dummy or script effect, an
  aura whose tooltip alone says what it does, a proc on a dummy aura, a talent or glyph that changes one spell. It is a
  `@spell` script with its ids in `@spellIds` (or a `SpellRule`), whichever class, item, quest or boss it belongs to.
  New scripts do not use `spell_script` rows: a missing row turns a script off silently. Older scripts that still do
  move their ids into the code when they are next edited.
* A per-spell change in the middle of a calculation (one spell's damage factor, a shorter cast) is content too, through
  the script API's hook for it. Where the API has no such hook yet, the engine keeps it in the class rules
  (`classspells.d`, `tbcclassrules.d`, `wotlkclassrules.d`, `glyphs.d`, `foreverrules.d` and their like) until the hook
  is added; those `case <spell id>` switches are the known outliers, and they only shrink.

* An id that only parameterises a rule is data: the client's where it has it, else one table for the rule. A talent's
  ranks are the client's (`Talent.dbc`): the engine names the first rank, and `ClassRules.talentAura(firstRank)` finds
  the one a player has. An engine mechanic's own spell is a named constant with a note on its source.
* A dummy aura's proc is `AuraProcced`: the script checks what set it off (`critical`, `avoided`, `family`,
  `familyFlags`) and casts with `castProc`, or says `refuse`. `castProc` casts once every aura's proc is decided, and
  reaches a target another node simulates; `castSpell` does neither.

Try the general rules from `Spell.dbc` first: most spells need neither.

### Rules the server asks a script module for

The server's own code names no boss, spell or quest of a script. What it must know that the data does
not say, the module that owns the spell or quest declares, and the server asks the framework:

* `immutable SpellRule[] spellRules` in a script module (`ScriptRuntime.rule(spell)`): a player's aura
  kept with its raid's crash checkpoint (`keptThroughCrash`), one that waits with its fight
  (`pausesWithFight`), one whose every tick is saved (`savedEachTick`), an area effect at the caster's
  friends and not the caster (`harmsFriendsAround`), triggered damage a spell deals to its own caster
  (`harmsCaster`), a creature's area that reaches only what its centre sees (`areaSeenFromCenter`: Frost Breath and the ice blocks) or one of those in it (`areaOneAtRandom`:
  Sand Trap), a creature's periodic trigger aura that does not cast its spell each tick, as every other
  does, because the creature's script casts it (`pulsesOnCreature: false`: Muru's Darkness; a spell's script that
  does the tick itself calls `consume` in `AuraTicked`). Naxxramas, Blackwing Lair and the Ruins of Ahn'Qiraj declare
  theirs.
* `immutable QuestRule[] questRules` (`ScriptRuntime.questRules`): a quest whose creature is told when
  another player helps (`aidWatcher`, `aidSignal`: Eris Havenfire's).
* `immutable VoiceRule[] voiceRules` (`ScriptRuntime.voice(creature)`): what a boss says at its pull, at a
  player it kills (with a pause between two) and at its death, as `broadcast_text` ids. A line of an ability,
  a phase or a scene is said by the script where that happens.
* A spell's own formula is its `@spell` script's: `EffectDamage` is raised before a creature's direct
  damage strikes, and `SpellContext.setAmount` sets it (General Rajaxx's Thundercrash, half the target's
  health).

`tools/harness/check.sh` fails if a module of `dmangos.world` other than a test imports a module of
`dmangos.content`. The class spells' ids still in the engine (`classspells.d` and its kin) are counted, module by
module, by `tools/harness/spellids-lint.py`, and the count only goes down ("Where a spell's special case goes").

### Components: the escort

Behaviour shared by many scripts is a *component*: a struct among the script's fields, not a base
class. The registry ticks any field with `tick(ref Context, int ms)` and `busy` along with the
script, so a component needs no wiring. `Escort` (`dmangos.scripting.escort`) is the first: started
with a player and a quest, it walks the creature's `script_waypoint` path (`moveTo` point by point,
waiting where the path says), takes its NPC flags away on the way, fails the quest when the player
dies or falls more than 50 yards behind, and may send the creature home when it is over. The script
passes it its `MovementDone`s and reacts to the points it reports (a line at Moonbrook, the quest's
event at the end). It can be paused (an ambush to fight off, a scene to play) and can run its points'
movement scripts (a sniffed path's scenery). Being data, an escort handed to another node goes on there; if the creature's
movement did not come along, the escort sends it on again.

`Follower` (`dmangos.scripting.follower`) is the
second component: a creature that follows its player (a lost cub, a sleepwalker) until its script
says it has arrived, and that fails the player's quest when the player dies or is left behind.

`Walk` (`dmangos.scripting.walk`) takes a creature along its path with nobody escorting it (a drunk to
the keg, a guard to his door); `Pack` (`dmangos.scripting.pack`) counts the creatures a dungeon script
watches together (the keepers of a ward, a wave's adds), so "the last one fell" survives a restart.

A handler of `GossipHello`, `GossipSelect`, `ObjectUsed`, `EffectHit`, `TriggerEntered`, `EventStarted` or (a
dungeon's) `EventHappened` may call `consume()` on its context: the script answered, and the
server's usual menu, use, database script or trigger does not follow. An event's own script that
leaves the work to its dungeon (most of them do: the dungeon holds the state) handles `EventStarted`
without consuming it; with no player near the event (a creature's cast at nobody) only the dungeon
hears of it.

### Game objects' and continents' own time

A game object script may keep schedules like a creature's: the world ticks the scripted objects whose
steps are pending (and only those), and an object hears `Spawned` once it is in the world, its cell
loaded (a bell watching the hour, a rift sending invaders). A trap's script can consume `TrapSprung` to
prevent activation or `TrapDisarmed` to replace the default removal with a rearm timer.

A world map script (`@world`) is a dungeon script for a continent: it has the same abilities
(`WorldMapContext` is an `InstanceContext`), hears the continent's creatures die and the signals its
creatures', objects' and triggers' scripts send with `signalDungeon`, and ticks. A node has one for each
continent it simulates a part of; its state is kept in memory only (CMaNGOS keeps none either), so a
wave half done when the server stops begins anew.

### Dungeon scripts

A database condition of type 18 raises `InstanceCondition` in the current copy. The script answers
with 1 when the condition holds. Dire Maul uses this for the tribute chest's loot tiers.

A dungeon's script is the copy's memory: which encounters are done (saved in `instance.data` after
every event), which doors are open (it opens them again as their objects load), and the events no
single creature owns: waves called by a gong, a ritual's timer, a boss who comes when six others
are dead. It acts on the copy's creatures and objects by their guids (summon, say, cast, attack,
walk, faction and flags, despawn; doors and object flags; spawning the dungeon's objects of an
entry), hears every creature of the copy engage, evade and die, and talks with the creatures' and
objects' own scripts through signals. The `creature_ai_scripts` "set instance data" action is a
signal to it too (its field the signal's id), so a dungeon script keeps the numbers of CMaNGOS's
`TYPE_*` for those and numbers its own signals from 100. It hears `ObjectLoaded` for the objects
database scripts spawn in the copy (a ritual's bell, a trap) as for those its cells load, and
`CreatureLoaded` for linked creatures a boss's wipe brings back (`creature_linking`'s respawn flags work
in copies too).

A copy's script made again from `instance.data` (the server restarted, or the copy was unloaded and is
entered again) hears `Restored` once, before any of its creatures or objects load. Scripts can reset
an interrupted fight by returning it to its starting state and opening the entrance. The Ring of
Law and the Tomb of the Seven save their living opponents with `checkpointCreature()`. A death handler uses
`checkpoint()` to flush the new wave state and remaining actors to the database on a cluster
worker. Progress needs no such call: when a handler or a timer's step of a dungeon's script changed a saved enum,
boolean or whole number (a fight's state, a wave's number, a mask of the slain), the engine asks for the checkpoint
itself (`dmangos.scripting.state.progressOf`). `checkpoint()` is for a change progress does not show: who is there
(`EntityRef`), or timers alone. A number a script counts down itself (a clock in milliseconds) is marked `@clock`,
or every step of it would be a checkpoint. The restore handler verifies the living opponents have all been saved and uses
`waitForPlayer()` to hold their timers for the party. The script rebuilds the encounter doors
and the Ring of Law's announcer on arrival.
The Dreadsteed ritual also registers spawned objects with `checkpointObject()` and selects its
database script IDs with `checkpointDatabaseScripts()`. `checkpointEvent()` queues an event's
database steps before the script saves its new phase, so recovery can resume its remaining steps.
During a planned move to another node, the copy keeps its creatures and fights and skips `Restored`.

### Vehicles' seats (3.3.5a)

A creature rides a vehicle creature as a player does: it is held in its seat, goes where the vehicle goes, and gets out
when it dies, or the vehicle dies or leaves (a vehicle's own accessory, its `minion`, goes with it). It boards

* by its own spell: an aura 236 (control vehicle) it casts on the vehicle seats it, in the seat the aura's amount less
  one names, or in any free one; the aura ends with the ride, the ride with the aura;
* by its script: `me.boardVehicle(vehicle, seat)`;
* by a spell's script: `spell.boardVehicle(rider, vehicle, seat)` (a giant's catch).

`me.leaveVehicle()` and `spell.leaveVehicle(rider)` let a rider out, player or creature; `leapFromVehicle(rider, at,
speed)` throws it to a point, in an arc. `vehicleOf` and `passengerIn` tell who rides what. `VehiclePassengerChanged` is
raised for players alone.

### Gossip menus of a script's own

A creature script builds a menu on the stack (`GossipMenu`, up to 16 options, each with an icon, its
text and an *action* number) and sends it under an `npc_text` id, with the creature's quests or
without. The option the player picks comes back as `GossipSelect` with its action, so a
conversation is a `switch` over actions. Spell and area trigger scripts are stateless: one instance
per spell or trigger, made on first use, holding nothing between calls that matters.

### A script beside its creature's own AI

A creature script replaces its creature's EventAI rows (`creature_ai_event`): the server runs one or the other, and
at start-up warns of the creatures that have both. A script that only adds to the creature (a menu, a quest's turn, a
look) and leaves its fight to those rows says so with `@keepsDatabaseAi` beside `@creature`; then both run, the script
first (CMaNGOS's like: a script with no `GetAI`). Overlord Runthak's and Major Mattingly's menus are such scripts: their
spells and heals stay in their rows. A script that fights by itself does not take it, or each cast happens twice.

### Signals across nodes

`signal` to a creature this node does not simulate (it sees its replica) becomes a `ScriptSignal`
message to the creature's node. Each carries its origin node and a sequence number
that only grows (it starts above anything an earlier run of the node sent), so a receiver drops a
signal resent after a reconnect; a creature that moved on meanwhile gets it passed on, at most
three times.

### Tunable numbers

A boss's numbers are what is most often wrong and most often changed: a first Blade Dance at 30 or 45
seconds, a wave timeout of 90 seconds or two minutes, an enrage at 20 or 25%. Many are estimates from
period accounts. They can be changed without a rebuild, while the script stays the one place they are
declared (`dmangos.scripting.tunables`).

* **Declared in the script, with their defaults and where they come from.** A struct marked
  `@tunables("name")` holds them, each field with its default and a `@source`; `tuned!T` gives the struct
  with the database's changes:

  ```d
  @tunables("boss_warchief_kargath_bladefist")
  struct BladefistNumbers
  {
      @source("period account; ScriptDev2: 45 s") Duration firstDance = 30.seconds;
      @source("estimate: eight points, as ScriptDev2") uint dancePoints = 8;
  }

  steps.after(Step.dance, tuned!BladefistNumbers.firstDance);
  ```

  A number's key is the struct's name and the field's: `boss_warchief_kargath_bladefist.firstDance`.
  Types: `Duration` (written `1500ms`, `30s`, `2min`), `int`, `uint`, `float`, `bool`. Two structs giving one
  key fail at start-up.
* **Changed in the world database.** `script_tunable` (key, value, comment; migration 8) holds the numbers
  changed from their defaults, one database per version as everything else. No upstream has the table: an
  import leaves it empty, and a change meant to last is a row in `sql/world/fixes/<version>/`, in git,
  applied after every import. A row whose key no script declares, or whose value does not read as its
  field's type, is reported at start-up and left out.
* **Read when used, not kept.** `tuned` reads the values in force (a copy per thread, rebuilt when they
  change); nothing of it is saved in a script's state, so a change takes effect at the next use.
* **Seen and changed in game.** `.tune show [key-start]` lists the numbers: the value, the default where
  changed, the source. `.tune set <key> <value>` changes one on this server until the next reload (not
  saved: for trying a value). `.tune reload` reads the table again; in a cluster every node follows (the
  world catalog journal).
* **What is not tunable:** spell ids, texts, logic. They stay code or their own tables.

### Writing a boss

A new or changed script uses the framework's declared parts, and the check holds it to them
(tools/harness/script-style-lint.py, against tools/harness/script-style-uses.txt: each module's count of the old
forms, only ever lowered):

| Instead of | Use |
|---|---|
| a `Schedule` whose steps cast spells ("cast X every N s") | declared abilities (`Ability[]`, `Abilities!`), below |
| a `phase` field and `if (phase == ...)` set-up | `Phases!` and `Entered!` / `Left!` |
| a signal or question by a number the module picks (`100`, `101`, ...) | a tag: `enum Tag x = tag!"dungeon.what"` |
| `UnitInSight` and `distanceTo` with a "greeted" flag | a watched area (`Watched!`, `Arrived!`) |
| a chain of steps that only speak | a sequence (`Sequence!`) |
| asking the dungeon whether it is heroic | `me.heroic` |

Its numbers come out tunable without more: abilities' intervals, areas' radii, sequences' pace. Its test (the
2.4.3 encounter party) looks for each cast and line: `sawCast`, `heard`.

A script that must keep its own form says why, inside it: `// own timers: <reason>` or `// own sight: <reason>`
(the Herald's air fireballs follow the rider's mark: hand-timed). When a change lowers a module's count, the run lowers
its record itself: commit it.

### How a script is written

One way for what can be written several ways. The lints hold what they can (`digits` and `constants` of
script-style-lint.py; bare booleans: bools-lint.py); the rest is for whoever writes and reviews.

* **Numbers** of five digits or more in groups: `41_305`, `-1_000_268`, `120_000`.
* **Named arguments** for a boolean: `castSelf(x, triggered: true)`, `melee(on: false)`, `unitFlags(x, set: false)`,
  `moveTo(at, 1, run: true)`.
* **Spells and texts** used more than once, or whose number says nothing, as a named constant of the struct; one used
  once may stand as a number with its name (or the line it says) in a comment.
* **The API's own constants**: `UnitFlag`, `Faction` (monster, hostile, friendly), `EscortFaction`, `EncounterState`;
  never their values, nor a second name for them. (The older dungeons keep their own `Fight` enums: their values are in
  saved copies.)
* **No creature** is `!who`, some creature is `who`: not a comparison with `EntityRef.init`.
* **Handlers**: one statement that fits the line may stand on it, `void on(...) { stmt; }`; otherwise the braces have
  their own lines. Lines are at most 120 characters; a comment too long to follow its code goes above it.
* **`Schedule!Step`** takes its room from the steps; a number only where a script needs more timers than steps.
* **A dungeon's context** is `copy`, a creature's `me`, a spell's `it`, in new scripts.
* **A fight's end** is in `Reset` (he gave up, and is home) and `Died`, and clears what the fight began: timers,
  summons, flags, immunities, held melee or movement. `Reset` is not raised at spawn: what a creature must be before
  its first fight goes in `Spawned` too.
* **`alive(who)`** is false for one that is gone as for one dead. A summon's death or leaving is told by
  `SummonedDied` (`gone`: it left unslain); a slot it held is freed there.
* **What a restart takes**: summons and timers' targets are not saved unless kept in a checkpoint. A dungeon's
  `Restored` turns a fight under way into one not begun, and brings back what that fight needs.
* **A quest's credit** from an escort or event goes to the group: `groupQuestEvent`.

### Declared abilities

Most of a boss script is timers: cast X every N seconds at target Y when Z, retry soon if the cast failed, a
different spell or interval on heroic. A creature script declares them instead, as a table the framework runs
(`dmangos.scripting.abilities`):

```d
@creature("boss_watchkeeper_gargolmar")
struct Gargolmar
{
    static immutable Ability[] abilities = [
        { label: "wound", spell: 30641, heroicSpell: 36814, first: span(0), every: span(6100, 14600),
          heroicEvery: span(15800) },
        { label: "surge", spell: 34645, aim: Aim.farthest, first: span(4800), every: span(12100, 25500),
          heroicEvery: span(12100, 15700), say: 17499 },
        { label: "overpower", spell: 32154, first: span(3600, 14800), every: span(18100, 33700) },
        { label: "retaliation", spell: 22857, aim: Aim.self, when: When(Who.self, UnitTest(12, 4, 20)),
          every: span(30000) },
    ];
    Abilities!abilities casts;   // a timer an ability: plain data, saved with the rest of the script

    // What is left is what is particular to him: his lines, and the watchers he calls at 40%.
}
```

The framework:

* starts each ability's timer at `first` on its first tick in combat, and stops them all out of combat;
* when one is due and its `when` holds, casts it at its `aim`, says its `say`, and sets it again after `every`
  (none: once); on heroic it uses `heroicSpell` and `heroicEvery` where given;
* when the cast is refused (out of range, silenced, no target), or `when` does not hold, looks again 400 ms later;
* takes several due at once in the table's order;
* keeps the timers running while the creature casts, as its database spell list's do;
* declares every interval a tunable number, under the script's first name:
  `boss_watchkeeper_gargolmar.surge.every` = `12s..20s` (or one value), `.first`, `.heroicEvery`.

`when` speaks the database spell lists' language: a unit condition's variable, comparison and value (`UnitTest`:
12 health percent, 13 mana percent, 33 casting, 35 channelling, 37 melee attackers, 39 yards from the creature, 76
an aura of the spell; comparisons 1 =, 2 !=, 3 <, 4 <=, 5 >, 6 >=), of the creature (`Who.self`), of the unit
aimed at (`Who.target`), or counted over the enemies it fights (`Who.enemies`, `countOp`, `count`). Shorthands:
`healthBelow`, `healthAbove`, `enemiesWithin`, `enemiesBeyond`, `noMeleeAttackers`, `targetLacks`, `heroicOnly`,
`normalOnly`, and `check("name")`: the script's member function `bool name(ref CreatureContext me)`, for anything
else.

What stays a handler: speech outside a cast, summons, doors, signals to the dungeon. A script may keep a `Schedule`
beside its abilities.

### Phases

A fight with phases declares them as an enum, keeps a field `Phases!(Phase, moves)` (the phase it is in and the
time in it: saved), and declares the moves between them (`dmangos.scripting.phases`):

```d
enum Phase : ubyte { patrol, approach, air, landing, ground }
static immutable Move!Phase[] moves = [
    { from: Phase.air, to: Phase.landing, when: When(Who.self, UnitTest(12, 4, 20)) }, // at 20% or less
];
Phases!(Phase, moves, false) phase;

void on(ref CreatureContext me, Entered!(Phase.landing) e) { me.sayText(20472); me.moveNow(platform, Point.ground); }
void on(ref CreatureContext me, Left!(Phase.air) e) { ... }
```

* A move is made after `after` milliseconds in `from`, or when `when` holds (as an ability's), only in a fight.
* The script makes others itself, from any handler: `phase.go(this, me, Phase.ground)`; `phase == Phase.air` tests.
* Each move raises `Left!(from)`, then `Entered!(to)`, on the script, where it handles them (or not).
* The enum's first member is where it starts. When a fight ends it goes back there through `Left`, so a phase's
  clean-up is not skipped; the third argument `false` keeps the phase instead, for a script that moves through
  phases out of combat and resets itself (the Herald). A creature back after a crash starts afresh, in the first.
* An ability names its phases (`phases: inPhases(Phase.ground)`): outside them its timer stands still, and on
  entering one from elsewhere it starts again at its `first`.
* An ability's `delays: "fireball", delayMs: 3000` makes another wait at least that long after its cast.

`.debug script` shows the phase and its time, and each ability's next cast. Hellfire Ramparts' Herald (Nazan) and
Vazruden are the example: the Herald's ground spells are abilities of his ground phase, his landing at 20% a
declared move, and his flight (the circuit of perches, fireballs guided by the rider's mark) a `Schedule`.

### Tags

Scripts send each other signals (`signal`, `signalDungeon`, the `Signal` event) and ask their dungeon questions
(`askDungeon`, the `Asked` event), each by a number. A module names them with tags instead of picking numbers
(`dmangos.scripting.tags`):

```d
enum Tag callDragon = tag!"ramparts.call_dragon", heroicMode = tag!"ramparts.heroic";

me.signalDungeon(callDragon);                                    // the rider, at 40%
void on(ref InstanceContext copy, const ref Signal e) { if (e.id == callDragon) ... }
case heroicMode: copy.answer(copy.heroic); break;               // in the dungeon's `Asked` switch
```

* A name is lower-case words, digits and `_`, parts joined by `.`: the dungeon first, then what it is.
* Its id is the name's hash, made when the script is compiled, with the top bit set: it never meets a creature
  entry (which dungeons answer questions about), a database condition's number, or a number picked before tags.
* A `Tag` converts to its id, so everything that takes a signal's or a question's number takes it, and the wire,
  saved state and checkpoints are unchanged.
* The runtime collects the tags its modules declare (module-level `enum Tag`), fails to start if two names share an
  id, and names an id: `tagName(id)` (`ramparts.call_dragon`, or the number if no module declares it).

Hellfire Ramparts is the example. Questions about an encounter keep the creature's entry
(`askDungeon(npcGargolmar)`); database conditions of type INSTANCE_SCRIPT keep their numbers.

### Watched areas

A script may watch places, and hear when players come into them and leave (`dmangos.scripting.areas`): a sphere
(or an upright cylinder, with `height`) around the creature, which moves with it, or at a fixed place. Creature
and dungeon scripts both may.

```d
static immutable Area[] areas = [
    around("greeting", 45, once: true),                                      // around the creature
    areaAt("bridge", Location(-1429, 1749, 81), 12, height: 5),              // a fixed place
];
Watched!areas watched;
void on(ref CreatureContext me, Arrived!"greeting" e) { me.sayText(17724); }
void on(ref CreatureContext me, Departed!"bridge" e) { ... }               // optional
```

* Twice a second it looks at the living players in each area: `Arrived!"label"` for each who came in, and, if the
  script handles it, `Departed!"label"` for each no longer there (gone out, dead, or off the map).
* `once`: after its first arrival it is watched no more. `outOfCombat`: a creature watches it only out of a fight.
* Who is inside is saved with the script. The radius is a tunable number, `<script name>.<label>.radius`.
* `.debug script` shows how many are inside each area.

Warlord Kalithresh's greeting (the Steam Vault) is the example. "In sight" (`UnitInSight`) stays for what must
answer at once, or hear of pets.

### Sequences

An intro, a scene, the end of an escort: a table of beats at times from its start, which a field plays when the
script starts it (`dmangos.scripting.sequences`):

```d
static immutable Beat[] ending = [
    { at: 2000, say: say1 },
    { at: 6000, say: say2 },
    { at: 11000, say: say3 },
    { at: 15000, call: "onward" },                       // void onward(ref CreatureContext me)
    { at: 21000, say: sayHornizz1, by: hornizz },        // Hornizz says it, if he is within 100 yards
    { at: 31000, say: sayHornizz2, by: hornizz },
];
Sequence!(ending, "ending") scene;
... scene.start();   // and scene.stop()
```

* A beat may say a `script_texts` line (`say`) or a broadcast text (`text`), play an emote (its own), cast a spell
  on the creature itself (`spell`, triggered), signal its dungeon (`signal`, a tag or a number, with `value`), and
  call a member function of the script (`call`), in that order.
* `by`: the entry of the creature within 100 yards that speaks; if none is there, its line is skipped.
* Where it is (the time in it, the next beat) is saved with the script. Its pace is a tunable number,
  `<script name>.<label>.pace`, a percent (100: as written; 200: twice as fast).
* `.debug script` shows the beat it is at.

Creature scripts only, for now. Melizza Brimbuzzle's escort ending (Desolace) is the example.

### Creatures that live by rules (3.3.5a)

Much of what Northrend's creatures do is a few plain rules: when this happens, do that to them. Those are rows, not
scripts: `creature_rule` (schema 31), with the terms a rule also needs in `creature_rule_condition` and the lines it
picks from in `creature_rule_text`. Their numbers and meanings are those of TrinityCore's `smart_scripts`, where the rows
come from; `dmangos.scripting.rulebook` names each one. A row's `kind` says whose it is: a `creature`'s, one `spawn`'s
(instead of its kind's), a game `object`'s, an area `trigger`'s, a `list` (steps one after another, begun by a rule) or a
`group` (creatures summoned together).

* A creature, object or trigger lives by its rules when its script is `rule_driven` (`dmangos.content.ruledriven`). Its
  `creature_ai_event` rows are then gone: it does one or the other.
* `dmangos.scripting.ruledriven.RuleRunner` runs a creature's rules; all its state is plain data, so it moves between
  nodes as any script's. `dmangos.scripting.objectrules` runs those of objects and area triggers.
* A rule's `setData` reaches another creature as a `Signal` whose id is `dataSignal` plus the field; a script of its own
  may listen for it.
* `tools/world/creature-rules.py` made `sql/world/fixes/wotlk/0082-creature-rules.sql`, from a list of creatures whose
  rules `creature_ai_event` could not say. To change one creature, add a later fix; what needs more than rules gets a
  script, as any other.

### Looking at a script in game

`.debug script` shows the selected creature's script and, in a dungeon, the dungeon's: the script's name
and struct, each schedule's pending steps soonest first with their seconds (and period), every other field
(`@transient` ones marked), and the tunable numbers whose keys begin with its name. The fields are read by
reflection (`inspectFields`), so a script needs nothing to be shown. Not yet shown: the last events it
received.

### Performance

* No allocation per event: events and contexts are stack values, handlers are function pointers,
  schedules are fixed arrays. A unit test asserts that a million dispatches allocate nothing.
* Pools keep one script type's states together (good locality when a type's creatures tick).
* A creature without a script pays one null test per hook.
* Lookups by name happen once, when a creature is made.

### Reloading

Scripts are compiled D, linked into the server. Hot reloading is not promised. What makes it
possible later is already in place: script state is serializable with a layout fingerprint, and
scripts reach the core only through interfaces. A reload would load a shared library exporting a
registry, save every live script's state with the old one, and load it with the new one
(fingerprints deciding what is kept). D runtime and GC integration of unloaded libraries is the
open question, and is to be designed before it is offered.

## Adding a capability

`CreatureHost` and `SpellHost` are made of small interfaces, one per kind of work (`CreatureMotionHost`,
`CreatureSpeechHost`, `SpellAuraHost`, ...), and `CreatureAI` implements them in the same parts
(`world/creatures/scripthost/`). A new thing a creature's script may ask for is:

1. a method `hostFoo` in the interface of its kind, documented there and marked `@forward` (`@forwardProperty` for a
   property): the context then has `foo` with the same parameters. Write the context's method out by hand only when it
   has default arguments or more to do than pass them on;
2. its implementation in the part of `world/creatures/scripthost/` of that kind.

The tests' fake creature (`dmangos.content.testhost.TestCreature`) answers with nothing what it does not know, so it
needs a line only when a test is to see the new action.

## The API is frozen

Scripts build on `dmangos.scripting` alone, and the scripts of a later expansion (docs/VERSIONS.md) are to build on
the same API. So its public surface is recorded: `tools/harness/api-lint.py` has the compiler describe every public
declaration of the framework (`dmd -X`: its kind, its type, its default arguments, an enum member's value) and
compares them with `tools/harness/script-api.txt`. The check fails when a recorded declaration is gone or changed,
and when a new one is not yet recorded. A change that breaks scripts is then made on purpose: the scripts it breaks
fixed, and the record written again (`--write`) in the same commit. An addition only needs recording.

## Background

A comparison of other scripting systems, made before the framework was designed, is archived in
docs/research/SCRIPTING-SURVEY.md. It is not needed to write or understand scripts.
