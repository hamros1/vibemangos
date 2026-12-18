# Status and roadmap

## Open work

- **Gameplay coverage.** See the [spell audit](SPELLS.md) for class coverage and the
  [vanilla gameplay audit](<../reports/Remaining vanilla gameplay gaps.md>) for verified fixes and the open Gluth trigger.
- **Names that say what they are (now, before the refactor's step 6; the owner's decision, 2026-12-06).** An audit
  of names and chains found one name for several things and several names for one: `session.character` and
  `Inhabitant.character` are the state (`Player`), `session.inWorld` the `Character`; `world` a map (133
  parameters), the world context (47 fields), a `MapWorld` and a connection; `spells` a module, the spell table, its
  rows, a player's known ids and its casting part (`context.data.spells.spells.edit()`, 372 times); `data` the world's
  data (as `context.data`, 978, and `env.worldData`, 641), the database row and a node's; the context held as
  `context`, `world`, `lore` or `host`; 2,468 raw `values.get!`/`set!` in 132 modules; 1,999 inline
  `imported!"..."` types. Each rename is checked by the compiler (`tools/rename/deprecated-rename.py`: the old name a
  deprecated alias, its uses renamed where the compiler reports them), and ratcheted so the old spelling cannot come
  back. In order: (done 2026-12-06) `WorldSession.state` and `Character.state` → `worldState`; the state's accessor
  `state` (`Inhabitant`, `Character`, `WorldSession`), then `session.inWorld` → `session.character`; (done 2026-12-06) `Character.player` → `state`; (done 2026-12-06) `SpellData.spells` → `byId`, with
  `spell(id)`/`edit(id)`; the world's data `worldData` (done 2026-12-06: `WorldContext.data` gone); (done 2026-12-07) the client's data `clientData` everywhere (`context.client` gone; a test changing it
  says `editClientData`) and the context `context` only (done 2026-12-06 for fields: 16 `world`, `host`, `lore`), (done 2026-12-07) a map `map` (133 parameters
  and locals); (done 2026-12-07) accessors for the update fields game code reads (`health`, `mana`, `power`, `level`,
  `factionTemplate`, `unitFlags`, `addFlags!F`...: raw `get!`/`set!` 3,275 → 1,359), the rest counted
  (`tools/harness/fields-lint.py`); (done 2026-12-07) `Player` → `PlayerState`; (done 2026-12-07) `imported!` only where an
  import cycle needs it (2,226 → 364, `tools/harness/imported-lint.py`).
  Then, for a reader without help (each ratcheted where it can be counted):
  1. **Comments in full sentences:** doc comments that drop verbs and lean on "its", "ditto", "the cores'" rewritten
     in each file a rename step touches, and a style note in `docs/DEVELOPING.md` (commit messages too).
  2. **(Done 2026-12-07.) A glossary** (`docs/GLOSSARY.md`): the core objects once renamed (`Character`, `state`, `worldState`,
     `context`, `worldData`, `map`, `session`, `me` in scripts) and where each lives.
  3. **(Begun 2026-12-07: the scenario tests of spellhandlers.d, context.d, map.d and loothandlers.d in
     `world/tests/`; modules over 2,500 lines ratcheted in `tools/harness/length-lint.py`. 2026-12-08: `database.d`
     a package (`database/`: the interface, `mysql.d`, `memory.d`); `Battlefield` its own module; `SpellTargeting`
     and `SpellChannel` out of `Spells`, now 4,353 lines. Left over 2,500: `node.d`, whose long tests read its
     private state; `map.d` and `context.d`, one class each, which step 6 narrows.) Modules a reader can hold:** `spellhandlers.d` (8,739 lines, class `Spells`) split into checking, casting and
     effects, module and class names matching; `map.d`, `context.d`, `database.d`, `battleground.d` (4,000–5,000
     each) split along their parts; the long scenario `unittest`s of a split module moved into `world/tests/` (19% of
     all lines are unittest blocks); module length ratcheted.
  4. **(Begun 2026-12-07: 16 functions, `tools/harness/bools-lint.py` counts the rest. 2026-12-08: 446 calls given
     named arguments, `crit: true`, where the declaration's `bool` parameter is unambiguous; 1,344 left, mostly
     tests, content scripts and struct literals.) Arguments that say what they are:** bare `true`/`false` arguments (98 calls, `saveSpell(guid, spell, true,
     false)`) made `Flag!"..."` or small enums, counted.
  5. **(Mostly done 2026-12-08: engine code compares no spell id or item class as a bare number; the casts
     remain.) Named numbers:** spell ids written as numbers in engine code (245) moved to `dmangos.world.spells.ids`; item
     classes, proficiency kinds and the like enums; typed field accessors taking away most of the 3,559 `cast(...)`.
- **Narrow what code is handed, and give state its right owner (one refactor).** `Character` and `WorldContext`
  serve as service locators: a caller enters through a narrow-looking API, gets the whole player or world back, and
  picks its own database or changes another part's state. `WorldContext` keeps construction and tick order,
  `Character` the player's lifetime and packet dispatch; `InventoryOwner` and spells' `Caster` are the models. Each
  step is tested on its own; the lints become ratchets that are only lowered. In order:
  1. **(Done, 2026-12-06.) Correctness (before the surveys' remaining work):** `Groups` writes through the current (fenced) writer, not
     the database it was built with (cluster fencing replaces `context.database` after); proc provenance goes with
     the cast (`CustomValues.by`), not `ClassRules.procAuraSpell`, which a nested proc clears; the achievement index,
     3.3.5a's quest XP table and the transport clock belong to their world (two worlds on one thread, each order).
  2. **(Done, 2026-12-06: `tools/harness/deps.py`; the records now 682 members of Character in 61 parts, 493 of
     the context's in 73 modules, both more than the spellings counted.) Lints that track dependencies:** the set of members (and context services) each module uses, by resolved
     type, not a count of spellings; cases for qualified types, renamed fields, an equal-count swap, mixins; wiring at
     construction counted apart.
  3. **(Done, 2026-12-06: `Channels`; `world/character/spellbook.d`.) Small examples:** channel handlers on the `OnlinePlayer` role, a bound command delegate and a live setting;
     learning and forgetting spells one spellbook operation (now `GmActions.learn`) that trainers, talents, pets and
     GM commands call.
  4. **Guild transactions:** an explicit `GuildMutation` passed to the change, not `world.database` and
     `world.guilds` swapped for the whole world; arena results first. Chaos gate. (2026-12-06: `GuildMutation`, a
     change inside one joining it; arena results, forfeits and the week's points use it. The guild command handlers
     keep the swapping form: their change saves the player's inventory too (an item from the bank into the bags), in
     the same transaction, so they move with step 6's inventory coordinator.)
  5. **(Done, 2026-12-06: `world/instances/participant.d`.) Battlegrounds:** a participant lookup that does members' actions (the 19 casts back to `Character` go) and
     results published by realm id; the two-realm test checks which realm gets each reward.
  6. **What handlers are handed:** GM commands take a small `GmCall` (`world/gm/call.d`, 2026-12-06: the replies
     through `GmReplies`, so a console or a test can run a command; the target found from an `@needs` tag; a
     `Result`, not a `bool`; each area's services passed in as parameters, `GmServices`; parameter types that read
     and check themselves, `Period`, `NamedPlayer`, `ItemEntry`, as NexusForever's converters; every command a
     staff member runs logged by the dispatcher with its words and selection, where OpenTibia's scripts each log
     themselves and many forget), module by module from `guild.d`, the old form allowed until the last moves; the parts reaching most of `Character`
     (`spellhandlers.d`, `teleport.d`, `aurahandlers.d`, `pethandlers.d`, ...) are handed their parts; the world
     context's heaviest users (`battleground.d`, `bridge.d`) their services; `MapWorld`, `CreatureLore` and
     `WorldEnvironment` split into small interfaces their users own (2026-12-08: `MapWorld` is the sum of `MapNews`,
     `MapQuestions` and `MapSystems`; `CreatureLore` of
     `LoreData`, `LorePlayers`, `LoreDeeds`, `LoreScripts` and `LoreSystems`, no user narrowed yet: its users are
     the AI's mixins, sharing one field, and the spells through `Caster.lore`; `WorldEnvironment` is 11 members); instance chests remembered by the instance's
     owner, not written by respawns; durability a part (done 2026-12-08); inventory flushing one coordinator whose saving is a
     `SumType` (2026-12-08: `InventorySave`, flushed by `Character.flushInventory`); travel's far teleport owned in one place (found done: `dmangos.world.character.teleport`).
     (2026-12-18: `world/character/roles.d`: the parts hold the player by its roles, and name the parts they call as
     `@peer` fields; reaches into `Character` 753 -> 160, 306 peers named. Left: travel's far teleport, the GM call,
     the two object parts in `world.objects` (their peers would be imports of a higher layer), and parts that use
     one role of the three typed by it.)
     The player's three names: `OnlinePlayer` split into a few small roles (replies, access, lifecycle, perhaps
     identity), each user taking only the ones it calls, `OnlinePlayer` kept as their sum while users move;
     `Player`'s changes that carry a rule written in more than one place (money, reputation, quest status) made
     operations of one owner (money done 2026-12-08: `PlayerState.canAfford`/`pay`/`receive` everywhere but the
     loot-coin redemption, which sets the database's sum; reputation and quest status found already owned, by
     `Reputations.modifyReputation` and the quest part: outside tests nothing else writes them), as `Spellbook` is for spells (plain fields stay fields); last, the rename (`Player` the
     state, `Character` the logged-in player, `Inhabitant.character` a `Player`: e.g. `PlayerState` and
     `PlayerSession`), when fewer modules hold the types.
     Chains like `me.player.data.level` (3,110 `me.player.` in the world code): parts handed the state, not
     `Character`; `Player` read through accessors (`level`, `race`, `classId`, `gender`, `name`, `mapId`, `zone`,
     `lowGuid`; 2026-12-06, 836 reads moved), the database row (`data`) left to loading, saving and the parts that own
     a field, counted by `tools/harness/state-lint.py` (only lowered); raw `values.get!`/`set!` inside a few owners.
     Also (2026-12-06): `Character` built from real parts a reader can open, not mixins (125 names from 3 mixins
     defined in other files); a part taking several delegates (`Spellbook`'s `flush`, `nextItemGuid`, ...; 178
     delegate fields) handed one small named interface instead (2026-12-08: `Spellbook`, `Achievements` with
     `AchievementHolder`, `Summons`; no constructor takes three delegates now).
     Mixins (2026-12-08): `DbScriptRunner` is `WorldContext.dbScripts` and `ThreatDisplay` a part of the AI; they
     owned their state. The AI's other mixins (`CreatureCasting`, `CreatureEvents`, the pet AI, the script host)
     stay: they are one class's facets over one state (victim, threat, reaction, the cast under way), and together
     implement its `Scripted` and `CreatureHost` interfaces; as parts they would need those fields widened and the
     interfaces forwarded, more code for no less coupling. `Character`'s three (`CharacterLogin`, `SavedRecords`,
     `InWorldHandlers`) stay too: they hold no state, they are `Character`'s own methods in the files of their topic
     (logging in, the records read and saved, the in-world packets).
  7. **A creature knows its map:** 115 functions take `Map world`, and callers must `ai.bind(map)` first. Chaos gate.
     *Done (2026-12-08):* `Creature.map` is the map that holds it or last held it (set by `Map.hold`, migration,
     restore, and a script acting on a creature loading with its cell). `CreatureAI`'s 38 functions take no map, and
     `ai.bind` is gone, and so are the map parameters of its mixed-in parts (casting, petai, scripthost, senses) and
     of `Creature`'s aura functions. A `Map` parameter left in creatures/ is the world a
     function acts on (db scripts, lore, deaths), not a creature's own.

## Clustering

The [cross-node feature list](CLUSTER.md#what-crosses-nodes-feature-by-feature) records supported
behavior. The [spell routing guide](CLUSTER.md#spell-routing-limits) covers script-selected targets,
channels and summons. [Failure handling](CLUSTER.md#failure-handling) describes which changes resume
from a checkpoint when a process stops unexpectedly.

## Gameplay systems

The rest of this page records progress and gaps by subsystem. The [gameplay reference](GAMEPLAY.md)
describes how players use the systems available today.

## What works

| Area | State | Where |
|---|---|---|
| Login server | Complete: SRP6, reconnect, realm list, bans, throttling, account CLI | `auth/` |
| Client data extraction | DBC files, terrain as `.map` files, buildings and doodads as vmaps, movement maps (Recast) | `extractor/`, `mpq/`, `mapfile.d`, `vmap/` |
| Terrain | Ground heights, areas and liquids from the `.map` files and the vmaps (floors, bridges, roofs, the areas of buildings, indoors, line of sight); the server decides zones and areas, explored areas give experience | `world/core/terrain.d`, `vmap/`, `world/character/exploration.d` |
| World handshake | Complete: session key proof, header encryption, addons, ping | `world/session/package.d` |
| Character list, creation, deletion | Complete, incl. the creation checks, starting items and spells, and guild, group, auction and mail cleanup on delete | `world/session/charscreen.d`, `playercreate.d`, `character/store.d` |
| Entering the world | Character, inventory, skills, spellbook, action bars, stats with gear; the full login packet sequence | `world/session/charscreen.d`, `player.d`, `stats.d` |
| In the world | Movement saved, name, item, time and played-time queries, stand state, target selection, action buttons, tutorials, logout | `world/session/inworld.d` |
| Other players | A shared map per map id: players see each other within 100 yards (created, out of range, destroyed), movement and field changes are relayed, say/yell/emote/text emotes reach those in range, whispers reach anyone online, names of online players | `world/core/map.d`, `world/session/inworld.d`, `world/core/context.d` |
| Teleports | Near and far teleports with the client's acknowledgements, area trigger teleports with their entry checks (level, raid, items, quests), `worldport` | `world/character/teleport.d` |
| Groups | Parties and raids, saved and reloaded; invitations, leaders, assistants, sub-groups, kicks, loot settings, icons, ready checks, rolls, pings, member stats, group chat, real health for members; meeting stones (the looking-for-group queue, on the coordinator) | `world/social/group.d`, `world/social/grouphandlers.d`, `world/social/meetingstone.d` |
| Chat | Channels (built-in ones following the zone, custom ones with moderation), AFK/DND with replies and chat tags, raid warnings | `world/social/channel.d`, `world/social/channelhandlers.d`, `world/session/inworld.d` |
| GM system | Named staff roles, command-specific grants, role management, command discovery, and tools for moderation, testing, route editing and trainer lessons. [Command reference](COMMANDS.md) | `world/gm/commandtable.d`, `world/gm/commands.d`, `world/gm*.d` |
| Update loop | A 50 ms tick: 20-second logout, regeneration, rested XP in inns and capitals (and offline), periodic saves, timed shutdowns | `net/server.d`, `context.d`, `inworld.d`, `timer.d` |
| Creatures and game objects | Every spawn (with pools, spawn groups and game events), loaded per grid cell when players come near, with levels, health, models, equipment, mounts, emotes and their addons' auras (put on them as auras, not cast); creature and game object queries; `.npc info` | `creature.d`, `gameobject.d`, `map.d`, `worlddata.d` |
| Creature movement | Wandering (`spawndist`) and waypoint paths (`creature_movement`, `creature_movement_template`; round, or back and forth) with waits and facings; `SMSG_MONSTER_MOVE`; walks in create blocks; moving creatures change cell and come into and out of sight | `spline.d`, `motion.d`, `map.d` |
| NPC services | Gossip menus with their texts, conditions, map flags and scripts (`gossip_menu.script_id`, options' `action_script_id`; `box_money` is TBC's and unused, as in CMaNGOS classic); trainers (lists with each spell's state, lessons that teach spells, ranks and profession skills); innkeepers (binding the hearthstone); bankers (opening the bank); vendors' lists | `npchandlers.d`, `npcdata.d`, `conditions.d` |
| Inventory and trade | The inventory rules, shared by creation and the world: moving, swapping, splitting, equipping (two-handers, dual wield, quivers, unique items), bags, the bank and its bag slots, the keyring, destroying, ammo; buying (with vendors' limited stock), selling, buyback and repairs; every change saved at once with the money; reputation-gated items, item use checks, bind on use, charges, the equip cooldown, timed items, wear on hit, ammo damage and quiver haste | `inventory.d`, `itemhandlers.d`, `itemuse.d` |
| Movement checks | Speed checked against server-authorized run and swim speeds, including mounts and auras. Acknowledged pulls and knockbacks have a short directional allowance. Taxi routes are server-driven | `world/session/inworld.d` |
| Movement orders and environment | Speeds (auras, mounts, snares), roots, knockbacks, water walk, slow fall and hover ordered and shown to others on the client's acknowledgement; breath, fatigue, drowning, lava, falling damage; riding's rules (no casting but `ALLOW_WHILE_MOUNTED` spells, no melee, dismounted by game objects and mountless dungeons, the pet's bar greyed out) | `world/character/moveorders.d`, `world/character/environment.d`, `world/character/mounting.d` |

### Known gaps in what exists

* **Instances.** Crash recovery for an active multi-stage encounter depends on what its script
  checkpoints. Blackwing Lair has active recovery tests for Razorgore, Vaelastrasz, Firemaw,
  Ebonroc, Flamegor, Chromaggus, and Nefarian.
  The Suppression Room keeps disarmed device timers and Lashlayer's room-wide shutdown.
  Naxxramas has Gothik recovery tests for both the wave phase and the ground fight.
  It also has Sapphiron recovery tests for the birth window, the ground phase, the air phase
  with a player frozen before Frost Breath, the breath begun, a wipe followed by a crash, and
  his death. The [crash points](CLUSTER.md#sapphirons-crash-points) list what the clients saw.
  His blizzard (16474) comes at a player's feet and goes after a player of his choosing, its Chill
  (28534) chilling those it passes over; it is kept with his fight through a crash. A frozen player
  on a regular home logs in again with the auras of the last character save. A frozen gateway player
  who returns after he has landed, or to a fight that a restore failed, stays frozen until the aura
  ends.
  The Four Horsemen have recovery tests for a crash after two deaths, a crash after the last
  death, the last death saved with the checkpoint after it lost, and a wipe after two deaths
  followed by a crash. The [crash points](CLUSTER.md#the-four-horsemens-crash-points) list what
  the clients saw. Each mark's next stack strikes the player for shadow damage by the stacks
  (`28836`): none at one, 250 at two, 1000 at three, 3000 at four, then 1000 a stack. A marked
  player on a regular home logs in again with the marks of the last character save. A crash after a horseman's death reached the
  database but before the checkpoint written with it keeps him dead and loses his spirit, so his
  mark stops. Between checkpoints the survivors come back from the copy's last two-second save.
  One horseman giving up his fight while the others fight on fails the encounter and brings the
  slain back, as a wipe does.
  Kel'Thuzad has recovery tests for his opening waves, his guardian phase with a guardian shackled
  and five raiders in his Chains, a wipe in his first phase followed by a crash, and his death. The
  [crash points](CLUSTER.md#kelthuzads-crash-points) list what the clients saw. His second phase
  keeps a Shadow Fissure (16129) not yet erupted and a player's Frost Blast or Detonate Mana through
  a crash, their time paused with his fight; the blast strikes each second for 26% of the player's
  health and the detonation burns half their mana, as CMaNGOS has them. His first phase follows
  CMaNGOS's: at 4, 9 and 12 s nine soldiers, three abominations and a soul weaver idle in each of
  his seven alcoves; his waves (120 soldiers, 14 abominations, 14 soul weavers, ever faster) walk
  out to him and fight as they reach him; at 5:10 the alcoves' idle ones go and he speaks; at 5:25
  he fights. The chaos suite crashes Chains with six raiders. Open: which alcove a wave's minion
  comes from is CMaNGOS's spell scripts' choice (not read); here it is one at random, and the
  alcoves' minions call for aid as any do.
  Thaddius has recovery tests for a handoff during his adds' fight, a crash in the ten seconds before
  he wakes, the checkpoint after his adds' deaths lost, the second death's write lost, and his own
  fight: with an add slain, a fight saved as under way goes on with his door shut, and he wakes.
  Woken after a crash, he takes every player in the copy into his fight, as his waking does.
  Stratholme has recovery tests for Ramstein, the mindless undead and Black Guards, Ysida during and
  after the Baron's run, Timmy and the Postmaster. The [crash
  points](CLUSTER.md#stratholmes-crash-points) list what the clients saw. The undead postmen are
  kept until slain. Open: A lockout saved before this that had slain Timmy brings him again; one
  that had called the Postmaster has no place to call him to, so he is not brought. Ysida comes back
  where the checkpoint caught her, so she may stand in her cage's doorway rather than beside it.
  Razorfen Downs, Zul'Farrak (Gahz'rilla and the pyramid), Wailing Caverns, Gnomeregan and the
  Scarlet Monastery's Cathedral have recovery tests too. The waves before Tuten'kash are kept in the
  checkpoint: a crash brings the living back, and the gong waits for them. The pyramid's siege sends
  up the steps only Sandfury in the world, not those the checkpoint lost. Open: a lockout saved with
  Naralex awake because Lord Serpentis's EventAI set its instance data (before the signal was moved)
  keeps the disciple silent. Emi stays in the checkpoint after Grubbis's death until her stand is
  over: a crash before the northern tunnel's blast brings her back to finish it.
  Molten Core has Ragnaros recovery tests for his fight, his sons under the lava, a wipe followed by
  a crash, a crash between his summoning and his pull, and his death. The [crash
  points](CLUSTER.md#ragnaros-crash-points) list what the clients saw. Majordomo's fight is saved
  with his living guard: a crash brings the same Majordomo and guards back fighting. Ragnaros' death
  is checkpointed in the tick he dies, the writes before it settled, so only a crash within that
  tick brings him back alive, and then nothing that follows his death (his loot) was saved either.
  Magmadar's Lava Bombs are kept, with their time left, until they burn out.
  Zul'Gurub has recovery tests for Arlokk's fight, a crash before she comes, and her death, for
  Mandokir sent down from his perch, and for Thekal with a Zealot down. The [crash
  points](CLUSTER.md#zulgurubs-crash-points) list what the clients saw. Mandokir's Ohgan and chained
  spirits, Jeklik's bat riders and bats and Mar'li's hatchlings are kept with their fights: a crash
  brings them back, a spirit still revives the fallen, Ohgan's death still enrages him, and each
  boss's end sends away those it would. Jin'do's Delusions bring his Shades (CMaNGOS's spell
  scripts, not ported before), and his shades and totems are kept as they come and sent away when he
  dies or gives up his fight. Gahz'ranka and the Edge of Madness bosses, called with an item the
  raid spends, are kept in the checkpoint while they live: a crash brings the same boss back at his
  health.
  The Temple of Ahn'Qiraj has C'Thun recovery tests for the Eye's phase, the crash between the
  Eye's death and C'Thun's rise, a player in his stomach, and a wipe in his phase. It also has
  recovery tests for the Bug Trio with one devoured and after their end, the Twin Emperors pulled
  and not yet struck, Viscidus shattered, and Ouro just come up; the Ruins of Ahn'Qiraj for the
  army's third wave and Ossirian with his crystals placed. The [crash points](CLUSTER.md#the-
  ahnqiraj-raids-crash-points) list what the clients saw.
  Ouro's sand wakes as a living player comes within 50 yards (no player can strike it); the chaos
  suite's case crashes just after his rise and again after his death. Viscidus's case has the leader
  freeze and shatter him with frostbolts in bursts, crashes with two globs slain, and again after
  his death. His globs lost with a worker rejoin him rather than crawl back, so he rises at once
  with their health. A devoured royal comes back with its cell and goes again at once: clients see
  it appear and vanish. An emperor or royal not yet fighting when the checkpoint was written comes
  back out of combat and joins as the raid returns. A wave captain who charged but was never struck
  comes back home, and his wave charges again, with Rajaxx's yell. A captain whose cell no player's
  sight has loaded charges with nobody (crash or not), and the next wave follows five seconds later.
  The crystal by Ossirian's entrance is not kept: it is placed again as a player enters. Summons of
  the other bosses are lost in a crash (Moam's mana fiends, Ayamiss's swarmers and larvae, Buru's
  hatchlings, Skeram's images, Fankriss's spawn); each fight goes on without them, and Moam turns
  back from stone at the end of his 90 s. A boss crashed between his pull and the first blow comes
  back at home with his encounter in progress (Kurinnaxx, Moam, Buru, Ayamiss, Skeram, Sartura,
  Fankriss, Huhuran, Viscidus); the next pull or reset settles it, but Sartura's room no longer
  calls her until then. See [dungeon failover](CLUSTER.md#dungeons-and-battlegrounds) for coverage
  across instances.
* **GM commands.** The [command reference](COMMANDS.md#edit-a-route-or-trainer) documents native
  waypoint and trainer editing, NPC formations, battleground pause and quest catalog reload.
  The remaining unavailable entries require client support for later game features.

Outdoor database scripts share world-state variables by realm and map. Delayed steps commit
their variable changes with the script cursor, and ClassicDB's binary expressions can gate spawn
groups and creature casts. Server-driven creatures can follow checked water-surface routes
and use gravity and Slow Fall on descent.

Offline group leaders are replaced after `offline_group_leader_delay` seconds (300 by default,
0 disables it). Mixed-faction group members see one another as friendly when enabled. Channels
validate spoken languages, and the `staff.support` capability grants the language skills for the session.
Feign Death shows a timer and kills the hunter if an uninterrupted successful feign expires.

## Next milestones

The order follows dependencies: almost everything after milestone 2 needs a map with visibility
and an update loop.

### 1. Other players: done

Players see each other (`world/core/map.d`), teleport between maps (`world/character/teleport.d`), group up
(`world/social/group.d`), talk in channels (`world/social/channel.d`) and are checked for speed. See
ARCHITECTURE.md's sections on maps, teleports, groups, channels and commands, and the gaps
listed above. Ships and zeppelins: done (`transports.d`).

### 2. An update loop and timers: done

See ARCHITECTURE.md's "The update loop". Played time (total and at this level), auctions
settled once a minute, old mail once an hour, and weather (`world/events/weather.d`) are done; silent connections are dropped
by the event loop after `idle_timeout`.

### 3. Creatures and game objects: started

Spawned and visible, with queries (ARCHITECTURE.md, "Creatures and game objects"), and gossip,
trainers, innkeepers, bankers and vendors ("Talking to NPCs", and "Items" for trading), and
movement, flight masters and interactive objects. Traps, fishing and idle cell unloading are
implemented. See [NPCs, items and the world](GAMEPLAY.md#npcs-items-and-the-world) and
[questing and travel](GAMEPLAY.md#questing-and-travel).

### 4. Map data: started

Done: `.map` files and vmaps, extracted and read; zones and areas, explored areas. See
[Terrain](ARCHITECTURE.md#terrain). Movement maps provide paths around static geometry.
Door collision uses the model at its spawn transform. Elevator line of sight, passenger
movement, visibility and nearby floor probes follow the platform's animation, including
long tram routes. A creature route with a deck waypoint can use the movement map to reach the
landing, wait for the platform, and continue on the movement map after disembarking. The crossing
requires solid support and enough time before departure. An autonomous creature standing on an
animated game-object platform moves with it, including across a clean cluster handoff.

### 5. Inventory: done

See ARCHITECTURE.md's "Items" and the gaps above. What items do when used (food, potions,
hearthstones, opening bags of loot) comes with milestone 6's spells and loot.

### 6. Spells, auras and combat

The largest area. In order:

1. **Melee auto-attack: done** (`combat.d`, `combathandlers.d`, `relations.d`).
   Weapon and defense skills rise with use. Parry haste: done (`combat.parryHasted`; not for a creature with
   `CREATURE_EXTRA_FLAG_NO_PARRY_HASTEN`). PvP and cross-node melee are implemented. See the
   [cross-node combat paths](CLUSTER.md#what-crosses-nodes-feature-by-feature).
2. **Creatures fighting back: done** (`creatures/ai.d`), calling for help
   included, and EventAI scripts with creatures' spells, texts and fleeing (`eventai.d`,
   `creatures/casting.d`), and database scripts for quests, gossip and
   game objects (`dbscripts/`). Temporary summons (EventAI's and the scripts'). EventAI's morphs, mounts and
   instance data, and paths by id in scripts: done. Every event, action and target type the database's
   `creature_ai_scripts` uses: done (conditions of `EVENT_T_OOC_LOS` and `EVENT_T_DEATH` not looked at).
   Dungeon rules (no pursuit leash, those who come near join the fight, `AGGRO_ZONE`), auras lost on evade,
   creature spells scaled to the caster's level, threat from heals and buffs, pools rolled again at each
   respawn: done. Movement maps support chasing. Clusters share a seed for spawn pools and can
   [borrow helpers across nodes](CLUSTER.md#creature-assistance). Scripted summons keep their
   remaining lifetime through a clean handoff. Mana regeneration in combat remains open.
3. **Death: done** (`death.d`, `corpse.d`), resurrection sickness and battleground
   spirit guides included, and ghosts hidden from the living. Bones (an hour where a body was, bare; CMaNGOS's
   `Death.Bones` on): done. A clean cluster handoff preserves the player's death state and corpse
   reclaim deadline. The ghost's own auras still need implementation.
4. **Experience and loot: done** (`experience.d`, `loot.d`, `loothandlers.d`). Quest drops,
   skinning, pickpocketing and random properties are implemented. A cluster
   supports group loot rolls, coin splits, round-robin pickup, quest drops and Master Loot across
   nodes (docs/CLUSTER.md).
5. Spells, cooldowns and auras. **Casting and auras: done** (`spells/casting.d`, `spellhandlers.d`,
   `auras.d`, `aurahandlers.d`); creatures' spells come with their
   scripts (above), talents with milestone 7. Channelled spells, area, cone, party and chain targets, persistent area auras, missiles' flight, items'
   equip spells, spell and healing power (direct and over time), creatures' partial resists: done.
   Binary spells and resisted ticks, and resists against players: done. The effects and aura types of the
   classes' trainable spells beyond damage and healing (threat, taunts, charges, Blink, burns, drains and
   leeches, extra swings, Vanish, Feign Death, Fade, Distract, the hunters' traps, tracking, Hunter's Mark,
   regeneration's auras, Holy Shield, Blessing of Sacrifice; `effecthandlers.d`): done. Players'
   guardians (engineering dragonlings, dummies, the sheep; `guardians.d`), wild objects,
   and wear by spells (`durability.d`), Ritual of Summoning (`rituals.d`): done (meeting stones summon no one: patch 2.0.1's); a guardian's evade walks back to where it was summoned before it follows
   again. Eye of Kilrogg (`SUMMON_POSSESSED`), invisibility and its detection (an enemy who
   cannot see through it loses sight of the player), and traps hidden from those not in the
   hunter's group: done.
6. **Duels and trades: done** (`tradehandlers.d`, `duelhandlers.d`). Players fight players in
   melee and with spells where the relations allow (duelists,
   PvP-flagged enemies). The PvP flag (`pvp.d`): `/pvp`, enforced zones, contested players, free-for-all
   arenas, Honorless Target. Honor (`honor.d`): kills, dishonorable kills, racial leaders, ranks, the fields,
   inspecting, the weekly standing (`honorweek.d`), what ranks bring (rank items at vendors and to equip,
   price and repair discounts, the defense channels, the Halls, `CONDITION_PVP_RANK`), the `.honor`
   commands. Honor in battlegrounds and the off hand against players: done.
7. **Battlegrounds: started** (`bgqueue.d`, `battleground.d`).
   * Milestone A, queue and entry: **done**.
     * The queues are a cluster service, with brackets, three slots, invitations of 80 s and their
       reminder, and the average wait.
     * Battlemasters' lists, by hello or gossip.
     * Copies run on the node hosting the map, made when their first player comes in through the queue.
     * Teams' starts, the two-minute countdown, the scoreboard.
     * Leaving goes back to where the player was; leaving while the battle is on gives Deserter.
     * A player who logs out keeps their place for five minutes; one who comes back to a closed copy is
       sent back.
     * `.battleground forcestart` and `.battleground leave`.
   * Milestone B, the shared framework: **done** (`battleground.d`). Each battleground's rules plug into
     `BattlegroundRules`.
     * The spawn events and doors; world states; kills and deaths on the scoreboard.
     * The end: marks of honor, bonus honor and reputation to a team, two minutes before everyone leaves.
     * The premature end; battleground chat; spirit guides every 30 s; the copy's own graveyards.
     * Queueing as a group, across nodes.
   * Milestone C, Warsong Gulch: **done** (`warsong.d`): flags taken, dropped, returned, captured, three to
     win, the exit portals.
   * Milestone D, Arathi Basin: **done** (`arathi.d`): five bases, claims, assaults, defences, resources,
     2000 to win.
   * Alterac Valley has graveyards, towers, mines, captains, generals and defender armor upgrades.
     Both factions can deploy cavalry, order ground assaults, rescue Wing Commanders for air support,
     and escort their summoners to a ten-player ritual that calls Ivus or Lokholar.
   * Realms can share battleground queues, matches and team raids. [Battlegroup setup](CLUSTER.md#cross-realm-battlegrounds)
   * The scoreboard's columns, `WorldStateUI.dbc`'s (Alterac Valley's mines captured and leaders killed too), and
     the scores kept (`pvpstats_*`, `battleground_score_statistics`): done.
   * Planned queue service moves preserve queues and invitations, and running copies can still be
     refilled. After a queue host failure, a recent checkpoint restores the queue and active invitations.

* Spell casting with effects, auras (feeding `stats.d`), cooldowns and the attack swing loop.
* Creature AI, threat, death, loot, XP and level-up (stats recomputed for the new level).

### Quests

**Done** (`quests.d`, `questhandlers.d`): givers, the log, kill and item
objectives, rewards, saving, game objects and items as givers, sharing, exploration objectives,
timed quests, `questgiver_greeting`, quest scripts (`dbscripts_on_quest_*`). Next: escort quests
(with the D scripts' waypoint and gossip events), quest POIs.

**Scripting** (docs/SCRIPTING.md): the framework in D is done for creatures, dungeons, game objects,
spells, area triggers and scripted events (typed events, schedules as data, state saved by reflection,
migration, `instance.data`, gossip and quest events, script movement, the `Escort`, `Follower`, `Walk` and
`Pack` components, signals across nodes). Ported from CMaNGOS's ScriptDevAI (2026-11-19): the quest and
event scripts of Kalimdor's and the Eastern Kingdoms' zones, every five-player dungeon, and the raids
(Molten Core, Onyxia, Zul'Gurub, Blackwing Lair, both Ahn'Qiraj, Naxxramas), then the dungeons' and
raids' scripted events, the profession specializations, the Emerald Dragons, the Ahn'Qiraj opening, the
guards, world objects, item and world map scripts, and the Ahn'Qiraj war effort (its server-wide state a
cluster service, docs/SERVICES.md: phases, counters, piles, the capitals' world states, the gong); the server logs 444 script rows served. The spell
scripts of items, quests and the world (2026-11-20): 25 more of the 167 `spell_scripts` names (32 served), with
the cast check, cast start, aura heartbeat, aura end, tick end and target check events, players' transforms and
creatures' mana drains on players; and 32 item and holiday spells CMaNGOS's core scripts by id (`@spellIds`:
the Deviate Fish, the engineers' gadgets, the costumes, ...). Tribal death responses, Lunar Festival launcher
casts and rocket placement, and Harvest Silithid Egg's effect chances are covered. Riverpaw Death's recipient and
response are still unknown. The fireworks' placement offsets and the egg's chances use CMaNGOS estimates.
The remaining raid spell scripts are still open. Not yet
(about 20 names, each module's documentation and SCRIPTING.md say why): caravans and the Eastern Kingdoms'
world map script. The Venture Co. lookouts, Gallywix and Silixiz, on their guard against stealth, are done.
The original Scourge Invasion, the audited raid possession and mind-control interactions, and Heigan's floor
have dedicated tests. Gluth's Decimate trigger still needs a reference combat log.
The [dungeon and raid coverage audit](research/DUNGEON-SCRIPT-COVERAGE.md) records which maps use instance-wide
scripts or database combat AI and how the Dire Maul tribute, Suppression Room and Stone Keeper reset work.
Reputation is done (`reputation.d`, `reputationhandlers.d`): kills, quests,
spillover, war and peace, discounts, requirements, reactions forced by auras (`SMSG_SET_FORCED_REACTIONS`: the
disguises, the Corrupted Ashbringer's Scarlet Crusade). Reputation from spells (effect 103) and the PvP rank's
discount: done.

### Talents

**Done** (`talenthandlers.d`, `spells/modifiers.d`): learning ranks, passive auras,
the spell modifiers most talents are, unlearning them at a class trainer. The auras talents (and buffs)
use for stats and combat: crit, dodge, parry, block and hit chances; percentages of stats, health, power,
armor and resistances, attack power and the off hand's damage (`stats.d`); weapon and defense skill
bonuses; damage done and taken by school and by creature type, crit by creature type, threat
(`combat.d`'s `DamageMods`); the five-second rule and Meditation; resistance to a mechanic; spell power
from spirit (Spiritual Guidance); shield block value; lowering the target's resistances; modifiers with
charges (Clearcasting, Presence of Mind, Nature's Swiftness: spent by the cast they change); procs by
`spell_proc_event` (`procs.d`) and the talents whose procs or effects are code (`classspells.d`: Ignite,
Deep Wounds, Seal Fate, Ruthlessness, Illumination, Blessed Recovery, Nightfall, Combustion, Master of
Elements, Shatter, Frostbite and the other Add Target Triggers), and the override class scripts of Improved
Blizzard, Arcane Concentration and Pyroclasm. A creature's auras proc as it strikes and as it is struck (Thrash,
Frost Armor's chill on the one who strikes it), its addon's among them.

### Mail

**Done** (`mailhandlers.d`), auctions' mail and expiry included, quest and game event letters, and
`mail_level_reward`'s letter at a new level (TBC CMaNGOS's; only for templates a 1.12 client has, so none of the
classic database's TBC rows is sent).

### Auctions

**Done** (`auctionhouse.d`, `auctionhandlers.d`): selling, searching, bidding,
buyouts, cancelling, expiry, the mails, the houses' rates (`AuctionHouse.dbc`'s, and the server's own over them;
docs/FORMULAS.md). The optional 1.12.1 auction bot (`auctionbot.d`) stocks configured items and bids on player
auctions. Enable `auction_bot` in the world server configuration with a dedicated character's low GUID and the
house IDs to cover. With shared faction auctions, the bot uses house 1. Its stock entries specify `item`, `count`,
`start_bid` and `buyout` (copper per stack), and `max_bid_per_unit` (copper). A zero starting bid disables selling
that item. A zero per-unit limit disables bidding on it. The bot uses server-funded deposits and a copper budget
that resets each scan. Ordinary auction proceeds, returned lots and refunds go to the dedicated character's
mailbox. There is no `.auction` GM command.

### 7. Social and progression

* Friends and ignore lists (`social.d`) and guilds (`guild.d`, `guildhandlers.d`), the guild event log
  (`guild_eventlog`, kept for the server: the 1.12 client cannot ask for it): done. Like `grouphandlers.d`
  (mail, auctions and trade are done). The guild tabard needs nothing of the server: the client draws the
  wearer's guild's emblem (`SMSG_GUILD_QUERY_RESPONSE`), and the vendors' Guild Tabard (5976) is one item for all.
* Pets (`pet.d`, `petai.d`, `pethandlers.d`): taming, summoning, calling,
  dismissing, reviving, the bar and its commands, following and fighting, experience, renaming,
  abandoning, stables, saving. Loyalty and happiness over time and Feed Pet: done. The `.pet` GM commands and pet training (teaching spells, training points, the hunter
  learning a beast's abilities as it uses them): done. In 1.12.1, an ordered attack spell can send the pet
  into range to cast it. Hunter pets use enabled Charge, Dash or Dive while approaching an enemy. Creatures
  noticing pets on sight: done. The owner's death sends the pet
  away until the owner lives again: done.
* Quests: done (above).
* The GM command reference inventories legacy entries and the features they depend on.

### Earlier test failures

* **A rare stop in release builds.** It was seen twice on the test server, never reproduced, and
  never in a debug build:
  * the loop hung right after a Tame Beast channel ended;
  * the process exited silently after a kill and loot.
  The pattern suggests memory corruption or something the collector freed while still in use. Live
  tests run under gdb until one leaves a backtrace.
  DMD's optimizer has since been caught miscompiling one template (`frozenCopy!(float[3])`, without
  `-inline`; docs/BENCHMARKS.md): a miscompile is now a suspect too.
* **A start that stalled.** Once a benchmark's server stopped at start-up inside its third database
  connection (the world database) and never listened. The game loop also talks to the database
  synchronously (saves, pets, mail), so a stalled database call stalls the loop. That may explain the
  hang above. The [save writer](ARCHITECTURE.md#writes-behind-the-loop) now handles regular saves.

### Login server

Open items include `crcHash` file integrity, PIN/TOTP (`account.token`) and patch transfer.
