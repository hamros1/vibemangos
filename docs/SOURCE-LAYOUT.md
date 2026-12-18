# Source layout

One dub package. Module names follow the directories, as in dub and D-Scanner.

```
dub.json                    configurations: authserver, worldserver, extractor and loadgen
config/                     example configuration
sql/                        fresh-install schema and realm seed
docs/                       architecture, design, developer guide, roadmap
tools/testclient.py         scripted 1.12.1 client for live tests
tools/setup-local.sh        import fresh databases and generate a two-node server config
tools/clientpatch.d         packs client files (changed DBC tables) into a patch-N.MPQ for a realm's clients
source/dmangos/             code shared by every server
  bytes.d                     ByteReader / ByteWriter (little-endian, slicing, no copies)
  dbc.d                       DBC reader generated at compile time from per-file format strings; RawDbc for tools
  mpq/                        MPQ archives: crypt.d (tables, hashing), explode.d (PKWare DCL), archive.d (reader),
                              writer.d (client patches)
  serialization.d             UDA-driven packet (de)serializer and wireSize, generated at compile time
  json.d                      struct <-> JSON mapping by introspection (configuration)
  hex.d                       hex <-> bytes, usable in CTFE (hexLiteral!"...")
  log.d                       leveled logger with compile-time checked format strings
  timer.d                     IntervalTimer: periods of the update tick
  grid.d                      grid cells shared by maps, the spawn index and the cluster's regions
  crypto/                     SRP6, SHA-1 helpers, BigInt <-> little-endian, OS randomness
  mysql/                      run-time loaded MySQL C API binding; connection with compile-time checked queries
  net/                        epoll event loop, select elsewhere (server.d); compile-time packet dispatch (dispatch.d)
source/dmangos/protocol/    the client protocol (docs/PROTOCOL.md), a module per subject: packet.d (`Packet`: an opcode and
                              its body), session.d (auth handshake, keep-alive, logout), framing.d, charscreen.d, login.d,
                              chat.d, spell.d, combat.d, movement.d, update.d, unit.d, query.d, client.d, item.d, loot.d,
                              quest.d, npc.d, experience.d, reputation.d, group.d, guild.d, social.d, duel.d, pet.d,
                              mail.d, auction.d, battleground.d, instance.d, teleport.d, death.d, environment.d, ticket.d, gameobject.d, taxi.d, trade.d,
                              worldstate.d; grunt.d, the
                              login server's protocol; opcodes.d (opcode and result code values), crypt.d (header
                              encryption with the session key), updatefields.d (the client's update field table),
                              guid.d (guids and their high parts), movementinfo.d (movement info, flags and speeds)
source/dmangos/scripting/   the scripting framework (docs/SCRIPTING.md): api.d (handles, events, contexts,
                              host interfaces), registry.d (UDAs, compile-time discovery, generated dispatch,
                              pools), schedule.d (timers as data), state.d (state saved by reflection),
                              escort.d (the escort component), encounter.d (what the raid scripts share)
source/dmangos/content/     the gameplay scripts, one module per dungeon or area (deadmines.d, westfall.d,
                              stormwind.d, ungoro.d, shadowfang.d, wailingcaverns.d) and spells.d
source/dmangos/auth/        the login server
  main.d                      entry point: run the server, administer accounts
  session.d                   per-client protocol state machine (sans-I/O)
  accounts.d                  accounts; the s/v/sessionkey encoding of the account table; decoy credentials
  database.d                  LoginDatabase interface and an in-memory implementation for tests
  mysqldb.d                   LoginDatabase on the realm database
  config.d                    configuration and validation
  realms.d                    realmlist rules: build checks, security levels, categories, refresh
  throttle.d                  per-IP brute-force protection
source/dmangos/world/       the world server
  main.d                      entry point
  core/                       what the server is built on: configuration, the world context, maps
    terrain.d                   the .map files: ground heights, areas, liquids per tile, and zones from them
    writebehind.d               writes to the database from a thread of their own, through a log
    map.d                       players, creatures and game objects on a map: cells, sight, broadcasting,
                                the tick that moves creatures
    online.d                    OnlinePlayer and Directory: what groups and channels see of players
    defines.d                   shared game constants: classes, powers, item classes, slots
    names.d                     character name rules
    realm.d                     realmlist/uptime registration
    config.d, context.d         configuration; state shared by sessions
    contextmaps.d, contextscripts.d   parts of the context: what maps and scripts ask of it
    spawnbook.d, worldenvironment.d, idsource.d   roles a part takes instead of the whole context
  session/                    a client's connection and the player in the world
    package.d                   a client's connection: framing, encryption, handshake, ping, the character screen (sans-I/O)
    charscreen.d                handlers: character list, creation, deletion, entering the world
    inworld.d                   handlers: logout, movement and its check, queries, settings, chat, emotes
    scripthost.d                the player's session as the host of spell and area trigger scripts
    whisper.d                   whispers across a cluster
    packets.d                   the packet structs' old home: imports the protocol package's groups publicly
    addons.d                    addon list parsing and SMSG_ADDON_INFO
    queries.d                   item query and chat message bodies
  character/                  the player's character
    teleport.d                  handlers and TeleportTo: near and far teleports, area triggers
    itemhandlers.d              handlers: moving, equipping, banking and destroying items; buying, selling, repairs
    exploration.d               zones and areas from the map, explored areas, experience
    environment.d               breath, fatigue, lava, falling: mirror timers and environmental damage
    durability.d                wear by spells and death: points or shares, worn or carried (bags too)
    homebind.d                  out of a dungeon a minute after leaving its group (SMSG_RAID_GROUP_ONLY)
    mounting.d                  riding: casts refused mounted, no melee, dismounting for objects and dungeons
    moveorders.d                speed, root, knockback, water walk, slow fall, hover orders and their acknowledgements
    inventory.d                 items and bags, and the rules for storing, equipping, swapping, saving them
    package.d                   a character in the world: the player and every gameplay handler group
    death.d, corpse.d           dying, releasing, ghosts, the spirit healer, corpses and reclaiming them
    experience.d, loot.d        experience for kills and a group's share; loot tables, rolls, the loot window
    loothandlers.d              handlers: looting creatures, game objects and items; group loot
    quests.d, questhandlers.d   quest_template and its givers; the quest log, objectives, rewards, sharing
    reputation.d                factions' standings; reputationhandlers.d: changes, rewards
    talenthandlers.d            talents learned and reset
    taxi.d, taxihandlers.d      flight paths: the network, known nodes, flying
    charenum.d                  character list entries
    playercreate.d              character creation: skills, spells, starting items;
                                also the skills and spells re-learned at login
    player.d                    a character in the world: loading, item and player objects, saving
    stats.d                     derived stats: item bonuses, health, mana, armor, attack power, damage
    store.d                     character save and delete statements, incl. guild, group, auction, mail
    guildstore.d, servicestore.d   parts of store.d: guilds, petitions and arena teams; service and battleground checkpoints
    records.d                   the character's saved records beside its row: when each is read, how each is saved
  spells/                     spells and auras
    casting.d, spellhandlers.d  spell checks, targets and packets; casting, channels, effects, fishing
    auras.d, aurahandlers.d     auras: their fields, ticks, removal; applying them, cancelling them
    aurastate.d                 aura states (`UNIT_FIELD_AURASTATE`): what the client needs to allow a spell
    procs.d                     procs: what sets an aura off (`spell_proc_event`), and what it does
    classspells.d               the class abilities whose behaviour is code (CMaNGOS's spell-family cases)
    foreverrules.d              a WoW Forever realm's talent rules that its spell data leaves to code (Weaponmaster)
    package.d                   spell_template, spell chains, spell-learn links
    modifiers.d                 spell modifiers (most talents): flat and percent changes to spells of a family
    remotespells.d              spells between this node's units and those other nodes simulate (`WorldContext.remoteSpells`)
  combat/                     units, combat, PvP and honor
    unit.d                      the rules every unit shares: UnitRef (a player or a creature), dealDamage
    package.d, relations.d      melee formulas (the attack table, damage) and who may attack or help whom
    combathandlers.d            handlers: attack swings, melee against creatures and players, kills
  creatures/                  creatures, NPCs and pets
    npchandlers.d               handlers: gossip, NPC texts, trainers, innkeepers, bankers, vendors
    npcdata.d                   gossip menus, texts, trainer and vendor lists from the world database
    guardians.d                 a player's guardians (dragonlings, dummies, the sheep) and wild objects
    motion.d                    creature movement generators (idle, wander, waypoints) and waypoint paths
    creature.d                  creature_template/creature: the objects (game objects: objects/gameobject.d)
    ai.d                        creatures fighting: threat, chasing, evading, calling for help (CreatureAI)
    casting.d                   creatures casting, fleeing, and what their scripts do (mixed into CreatureAI)
    eventai.d                   EventAI: creature_ai_scripts events, phases and actions
    scripthost.d                a creature's D script: its events, schedules, state, and the host it acts through
    pet.d, petai.d              pets: types, action bar, stats, tables, packets; following and fighting (in CreatureAI)
    pethandlers.d               a player's pet: taming, summoning, saving, its bar's commands, stables
    dbscripts/                  dbscripts_on_*: script steps run by the world at their delays, by command family
    deaths.d                    creatures that died here: when each comes back, its corpse and loot kept for a crash (`WorldContext.deadCreatures`)
  objects/                    world objects, their updates and movement
    gameobject.d                gameobject_template/gameobject: the objects
    rituals.d                   Ritual of Summoning, the summons request and answer
    spline.d                    walks along a path in time, SMSG_MONSTER_MOVE and its create block part
    dynobject.d                 the spot of a persistent area aura (a dynamic object)
    gameobjecthandlers.d        handlers: using game objects (doors, chests, chairs, traps, quest objects)
    package.d                   update field values, SMSG_UPDATE_OBJECT blocks; the guids' functions, imported publicly
    movement.d                  the game's part of movement (jumps, pulls); imports the client's publicly
    ships.d                     the ships at sea, the transport clock, and elevators' homes and paths (`WorldContext.fleet`)
    scriptrunner.d              game objects' scripts: their events, ticks and host (`WorldContext.objectScripts`)
    respawns.d                  chests checkpointed and restored, game objects used up and respawning (`WorldContext.objectRespawns`)
  instances/                  battlegrounds and dungeons
    bgqueue.d                   the battleground queues (a cluster service): brackets, slots, invitations
    battleground.d              battleground copies and the players' battleground opcodes
    scripthost.d                a dungeon copy's D script, saved in instance.data
    dungeons.d                  the dungeon copies this node hosts, their saved state and the binds to them
                                (`WorldContext.dungeons`)
  events/                     world-wide events
    weather.d                   zones' weather from game_weather: its changes by season, SMSG_WEATHER
    wareffort.d                 the Ahn'Qiraj war effort, its service, and how a node follows it (`WorldContext.warEffortHere`)
  social/                     groups, guilds, chat, mail, auctions, trade
    grouphandlers.d             handlers: invitations, raids, loot settings, icons, ready checks, rolls
    meetingstone.d              the meeting stones' queue (looking for group): roles, matching, packets
    channelhandlers.d           handlers: chat channels
    chatstyle.d                 chat palettes and hyperlink formatting
    package.d                   friends and ignore lists
    guild.d, guildhandlers.d    guilds: ranks, members and packets; charters, invitations, roster, chat
    tradehandlers.d             trading between players (duels: combat/duelhandlers.d)
    channelservice.d, groupservice.d  channels and groups across a cluster
    mailhandlers.d              mail: sending, the mailbox, items and money, returns
    auctionhouse.d, auctionhandlers.d  auctions in the `auction` table; the auctioneer's handlers
    group.d                     groups: members, leaders, raids, the group list, member stats
    channel.d                   chat channels: members, owners, moderation, notices
    postoffice.d                mail posted outside a session, auctions over and old mail settled (`WorldContext.postOffice`)
    grouprelay.d                a group's loot, coins, quests and summons across nodes (`WorldContext.groupRelay`)
  gm/                         GM commands
    commandtable.d              command names, arguments, help and permission declarations
    commands.d                  shared command lookup, argument parsing and dispatch
    access.d                    staff role inspection and administration
    content.d                   saved creature links, AI tests and transport schedules
    actions.d                   shared actions for levels, speeds, items, skills and saving
    learn.d, cheat.d, guild.d, waypoint.d and the other modules here group commands by task: each a
                                function taking the player who typed the command first, not a part of Character
    state.d                     what a player's commands keep between one and the next (a waypoint draft, ...)
    instance.d                  GM commands: .instance
    quest.d                     GM commands: .quest (those quests support)
    debugging.d                 GM commands: debugging, .recall, .battleground
    targets.d                   what GM commands that name a player do to it, wherever it is simulated
    spawnediting.d              spawns game masters make, move and delete, saved to the world database (`WorldContext.spawnEditor`)
  data/                       client data and the world database
    conditions.d                the conditions table: requirements of menus, lessons and wares
    clientdata.d                DBC records and the indexes derived from them
    database.d                  login/characters database access; in-memory version for tests
    worlddata.d                 items, creatures, playercreateinfo_*, level stats from the world database
  cluster/                    the world server's side of the cluster
    replication.d               replicas of other nodes' creatures, game objects and players
    migration.d                 objects moving to another node with their region (their state)
    fencing.d                   a cluster node writes nothing once its lease has lapsed
    bridge.d                    replication between the maps and the cluster's links
    regionrecovery.d            regions moving to and from a node, and what it keeps for a crash and brings back (`WorldContext.recovery`)
    creatureloans.d             creatures lent across a region's border into a fight, and sent home (`WorldContext.loans`)
    migration.d                 objects saved as they leave a node and made again where they arrive (`WorldContext.migrants`)
  tests/                      test-only modules (dmangos.world.tests)
    pettests.d                  pets end to end (tests only)
    scripttests.d               the scripts in the world (tests only)
    testdata.d, testclient.d    test fixtures and a scripted client (unittest builds only)
  ../cluster/                 several world servers as one (docs/CLUSTER.md): config.d, protocol.d (framing,
                              messages), link.d (a link between nodes), node.d (membership, fencing, routing),
                              regions.d and ownership.d (regions, leases, ids), sessions.d (one login per account),
                              services.d (cluster services: docs/SERVICES.md)
  ../metrics.d                tick, event loop and GC measurements
  ../frozen.d                 static tables in memory the collector does not scan (StaticMap, the arena)
  ../plaindata.d              plain data: encoded as bytes, its layout described (writes, services)
  ../navigation.d             movement maps: Recast and Detour (thirdparty/) through a small C interface
  ../loadgen/                 the load generator: headless clients (bot.d) and scenarios (main.d)
source/dmangos/extractor/   the client data extractor: main.d, dbc.d (DBC files), maps.d (terrain to .map files),
                              vmaps.d and assembler.d (buildings and doodads to vmaps), mmaps.d (movement maps)
source/dmangos/vmap/        the vmap format and queries: math.d (vectors, boxes, rays), bih.d (the tree), model.d, maptree.d
```

Each program is a dub configuration with its own `main.d`, which the other configurations
exclude.
