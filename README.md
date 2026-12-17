# dmangos

A World of Warcraft server written in D, for three clients from one codebase:
**1.12.x** (Classic), **2.4.3** (The Burning Crusade) and **3.3.5a** (Wrath of the Lich King).

## Highlights

- **Three clients, one codebase.** One build per client version: 1.12.1/1.12.2/1.12.3 (5875, 6005, 6141), 2.4.3 (8606)
  and 3.3.5a (12340). One login server serves them all.
- **One world, several processes.** The world is split into regions owned by different nodes. Players and creatures
  cross between nodes with no loading screen, and a standby takes over if the coordinator dies.
  [Clustering](docs/CLUSTER.md)
- **Characters that survive crashes.** Each character's database rows have a single owner (fenced). Characters move
  between nodes as snapshots and are saved often. Chaos tests kill nodes mid-play and check nothing is lost or duplicated.
- **Rules from primary sources.** Formulas and behaviour come from client data, patch notes and client decompilation.
  Other emulators are used to cross-check, not copied.
- **Our own world database.** It has a versioned schema with migrations. Importers bring in CMaNGOS's Classic and
  TBC databases and TrinityCore's for Northrend.
- **A scripting API for content.** Bosses, dungeons, events and NPCs are D scripts against a stable API of about 2,000
  declarations. [Scripting](docs/SCRIPTING.md)
- **Checked on every change:**
  - unit tests and tests on real client data;
  - headless client bots that log in to each version;
  - chaos runs;
  - ratcheting lints (module length, raw update-field use, bare bool arguments, and more).

## Where gameplay stands

### 1.12.x: playable

- **Characters:** every class and talent tree, professions, quests and reputations.
- **Instances and PvP:**
  - Every dungeon, with saved instance copies and raid lockouts.
  - Raids: Molten Core, Onyxia, Blackwing Lair, Zul'Gurub, both Ahn'Qiraj raids and Naxxramas.
  - Battlegrounds: Warsong Gulch, Arathi Basin and Alterac Valley, with the honor and rank system.
- **World events:** the Scourge Invasion and the Ahn'Qiraj war effort.
- **Social:** groups, raids, guilds, chat channels, mail, trade, the auction house (with an auction bot) and GM tickets.
- **Open:** a few rule gaps tracked in the [rules audit](docs/RULES-AUDIT.md) and [spell coverage](docs/SPELLS.md).

### 2.4.3: playable, content gaps

- **Systems in place:**
  - flying mounts;
  - gems and sockets;
  - heroic dungeons;
  - arenas, arena teams and scheduled season payouts;
  - Eye of the Storm;
  - daily quests, Netherwing races and Brewfest;
  - the TBC honor system.
- **Protocol:** nearly complete (250 of the 270 client opcodes OregonCore handles).
- **World data:** imported from CMaNGOS-tbc with gameplay fixes, and terrain for Outland and every instance.
- **Scripted dungeons:**
  - Hellfire Ramparts, the Blood Furnace and the Shattered Halls;
  - the Slave Pens, the Underbog and the Steamvault;
  - the Mana-Tombs, the Auchenai Crypts, the Sethekk Halls and the Shadow Labyrinth;
  - the Mechanar, the Botanica and the Arcatraz;
  - Old Hillsbrad, the Black Morass and the Magisters' Terrace.
- **Scripted raids:** Karazhan, Gruul's Lair, Magtheridon's Lair, Serpentshrine Cavern, the Eye, Hyjal Summit,
  Black Temple, Zul'Aman and Sunwell Plateau.
- **World PvP:** Hellfire Peninsula, Zangarmarsh, Terokkar Forest and Halaa.
- **Season 4 rewards:** standard ladder titles are available. The Brutal Gladiator title and mount require data
  beyond the stock 2.4.3 client and the current world import.
- See the [historical 2.4.3 audit](docs/tbc-survey/audit-2026-12-08.md).

### 3.3.5a: playable, in testing

- **Systems in place:**
  - Northrend, with phasing, vehicles and flying;
  - Death Knights, from the Ebon Hold quest line to Acherus;
  - talents, glyphs, dual specs and hunter pet talents;
  - achievements, the calendar, heirlooms and equipment sets;
  - the Dungeon Finder;
  - Wintergrasp, Strand of the Ancients and Isle of Conquest.
- **Scripted dungeons:** all of Northrend's, from Utgarde Keep to the Halls of Reflection.
- **Scripted raids:** Naxxramas, the Obsidian Sanctum, the Eye of Eternity, the Vault of Archavon, Ulduar, the Trial of
  the Crusader, Icecrown Citadel and the Ruby Sanctum.
- **Open:** some Northrend quest and creature scripts, and boss details. Much of it has been tested only by automated
  tests, not yet in play.
- Known faults against other emulators' recent fixes: [upstream fixes](docs/upstream-fixes-2026-12-17.md)

## Getting started

The [setup guide](docs/SETUP.md) takes a fresh checkout to a first login on a 1.12 realm (a two-node cluster). It needs:

- the [CMaNGOS Classic-DB](https://github.com/cmangos/classic-db) world database;
- client data extracted from your own 1.12.x client.

## Running on several machines

One realm can be spread over several machines. Each runs the same `worldserver` program as a **node**. The nodes share
one realm ID and one database server, and divide the world between them. Players see a single realm.

```text
 players ──► authserver (3724)
    │
    └──────► node 1, 10.0.0.1 ◄──► node 2, 10.0.0.2 ◄──► node 3, 10.0.0.3     (all nodes link to each other)
                     └───────────────────┴───────────────────┘
                            MariaDB, 10.0.0.10 (one for all)
```

1. Put the same build, the same client data (`data_dir`) and a `worldserver.json` on each machine.
2. In each config, point the three databases at the shared server and keep the same `realm_id`.
3. Give each node its own place in the `cluster` object. Node 2 of a three-node cluster that survives losing any one
   node:

   ```json
   "cluster": {
       "node_id": 2,
       "name": "my-realm",
       "key": "<the same long random secret on every node>",
       "listen_address": "10.0.0.2",
       "listen_port": 9000,
       "advertise_address": "10.0.0.2",
       "client_address": "203.0.113.2:8085",
       "voters": [
           {"node_id": 1, "address": "10.0.0.1:9000"},
           {"node_id": 2, "address": "10.0.0.2:9000"},
           {"node_id": 3, "address": "10.0.0.3:9000"}
       ],
       "vote_file": "run/node2.vote"
   }
   ```

4. Create the `run` directory for the vote file, then start `authserver` on one machine and `worldserver` on each.
   `.cluster status` in game shows the nodes.

New logins go to the node with the fewest players, and busy parts of the world move to idle nodes by themselves.

Nodes prove to each other that they know the `key`; `openssl rand -hex 32` makes a good one. Their traffic is not
encrypted, so **keep the cluster port (9000) and the database on a private network** or a WireGuard one. The [full
walkthrough](docs/CLUSTER.md#setting-up-several-machines) covers the database user, the firewall, gateways, adding and
stopping nodes, and what happens when a machine dies.

## Using the server

| I want to… | Where to look |
|---|---|
| Install, start, or fix a local server | [Setup](docs/SETUP.md) |
| Change a setting or manage accounts | [Configuration](docs/CONFIGURATION.md) |
| Run in-game admin commands | [GM commands](docs/COMMANDS.md) |
| Try a cluster on one computer, with a terminal for each machine | [Cluster lab](docs/CLUSTER.md#a-cluster-on-one-computer) |
| Run nodes on separate machines, use a gateway, or configure failover | [Several machines](docs/CLUSTER.md#setting-up-several-machines) · [Clustering](docs/CLUSTER.md) |
| Check features, known gaps, and upcoming work | [Gameplay](docs/GAMEPLAY.md) · [Roadmap](docs/ROADMAP.md) |
| See extraction modes and file formats | [Client data](docs/CLIENT-DATA.md) |

## Developing dmangos

| Topic | Where to look |
|---|---|
| Build for development and run tests | [Developer guide](docs/DEVELOPING.md) |
| Follow a packet or find the relevant code | [Architecture](docs/ARCHITECTURE.md) · [Source layout](docs/SOURCE-LAYOUT.md) · [Glossary](docs/GLOSSARY.md) |
| Understand design and D conventions | [Design](docs/DESIGN.md) · [D conventions](docs/DLANG.md) |
| Work on cluster services or gameplay scripts | [Cluster services](docs/SERVICES.md) · [Scripting](docs/SCRIPTING.md) |
| Diagnose spell support or game rules | [Spell coverage](docs/SPELLS.md) · [Formulas](docs/FORMULAS.md) · [Rules audit](docs/RULES-AUDIT.md) |
| Add or compare client versions | [Versions](docs/VERSIONS.md) · [Protocol](docs/PROTOCOL.md) |
| Run or compare load tests | [Benchmarks](docs/BENCHMARKS.md) |

## License

The code is licensed under [AGPL-3.0-or-later](LICENSE). See [Notices](NOTICE.md) for third-party licenses and
[Provenance](PROVENANCE.md) for the sources used by each module.
