# Glossary

The names a reader meets in every module, what each one is, and where it lives. Paths are under
`source/dmangos/`. When code says `state`, `context` or `map`, it means the thing listed here; a
name that means something else is a bug in the name (docs/ROADMAP.md, "Names that say what they are").

## The player

| Name | Type | What it is | Where |
|---|---|---|---|
| `character` | `Character` | A player in the world on this node, from login (or arrival from another node) to logout (or leaving for another node). It owns the player's parts (`spells`, `quests`, `grouping`, `mailbox`, ...) and dispatches the packets of a player in the world to them. | `world/character/package.d` |
| `state` | `Player` | The player's saved state: its update fields (`values`), inventory, auras and its database row (`data`). `character.state`, `session.state`. The class will be renamed `PlayerState`. | `world/character/player.d` |
| `worldState` | `WorldState` | Where a connection is in the protocol: `awaitingAuth`, `characterScreen`, `inWorld`, `elsewhere` (simulated on another node), `closed`. Not the game's "world states" (the battleground scores the client shows), which are `setWorldState`. | `world/session/package.d` |
| `session`, `connection` | `WorldSession` | The client's connection: socket, encryption, account, authentication and the character screen. A `Character`'s `connection`. | `world/session/package.d` |
| `me` | `Character` | Inside a part of `Character` (`Mailbox`, `Spells`, ...): the character the part belongs to. | the parts, `world/character/`, `world/spells/`, ... |
| `gm` | `GmCall` | Inside a GM command: the call. Its answers (`ok`, `fail`), its target (`target`, `creature`, `object`), and `gm.self`, the GM's own `Character`. | `world/gm/call.d` |

## The world

| Name | Type | What it is | Where |
|---|---|---|---|
| `context` | `WorldContext` | One realm's world on this node: maps, sessions, services, the tick. Construction and tick order live here; game rules do not. | `world/core/context.d` |
| `env` | `WorldEnvironment` | The narrow view of the context a part is handed: `worldData`, `clientData`, `settings`, the time, the node, the database. | `world/core/worldenvironment.d` |
| `map` | `Map` | One map (or one dungeon copy of it): its players and objects in cells, who sees whom, the packets that follow. | `world/core/map.d` |
| `worldData` | `WorldData` | The static game data from the world database (creatures, items, quests, spawns, loot, ...), read once at start-up. | `world/data/worlddata.d` |
| `clientData` | `ClientData` | The client's DBC tables (spells, areas, factions, ...) and their indexes. | `world/data/clientdata.d` |
| `database` | `WorldDatabase` | Reads and writes of the characters database. `MemoryWorldDatabase` in tests. | `world/data/database.d` |
| `settings` | `WorldConfig` | The server's configuration file, read-only to the game. | `world/core/config.d` |

## Objects and units

| Name | Type | What it is | Where |
|---|---|---|---|
| `values`, `fields` | `UpdateValues` | An object's update fields, as the client sees them, with which changed. Read the common ones by name (`health`, `mana`, `level`, `unitFlags`, `addFlags!F`), the rest with `get!F`/`set!F`. | `world/objects/package.d` |
| `creature` | `Creature` | A creature simulated on this node, with its AI (`ai`, a `CreatureAI`). | `world/creatures/creature.d` |
| `Replica` | `Replica` | What this node shows of a creature or object another node simulates: seen and followed, never thinking or saved. | `world/cluster/replication.d` |
| `go`, `object` | `GameObject` | A game object: doors, chests, chairs, traps. | `world/objects/gameobject.d` |
| `unit` | `UnitRef` | A unit on a map, player or creature, as a small value: the rules of combat are written once against it. | `world/combat/unit.d` |
| `EntityRef` | `EntityRef` | An entity by guid, as scripts hold it: resolved only when used. | `scripting/api.d` |
| `Inhabitant` | `Inhabitant` | What a map knows of a player: its state, and a way to deliver a packet. `Character` implements it; tests implement it directly. | `world/core/map.d` |

## The cluster

| Name | What it is | Where |
|---|---|---|
| node | One world server process of a cluster. | `cluster/node.d` (`ClusterNode`) |
| coordinator | The node that admits members, divides the world into regions, grants leases and keeps the session directory. | docs/CLUSTER.md |
| region | A rectangle of map cells one node simulates. | `cluster/ownership.d` |
| lease | How long a node may act on its regions without hearing from the coordinator (`lease_ms`). A node whose lease lapses ends its sessions and writes nothing more. | docs/CLUSTER.md |
| owner | The node simulating a player: the owner of the region it stands in. | docs/CLUSTER.md |

## Scripts

| Name | What it is | Where |
|---|---|---|
| `me` | In a script handler, the script's own creature, object or area (`CreatureContext`, ...): `me.castSpell(...)`, `me.sayText(...)`. | `scripting/api.d`, docs/SCRIPTING.md |
| event | A typed struct a handler takes (`Arrived!"greeting"`, `QuestAccepted`, ...): `void on(ref CreatureContext me, QuestAccepted e)`. | `scripting/api.d` |
