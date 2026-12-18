# Proposal: our own world database

Status: **agreed 2026-12-03**, with the owner's decisions below. Steps A (the schema), B (the CMaNGOS importer) and C
(the loaders and tools) and D (game masters' edits) are done; E: the owner's test realms are switched, the live GM
server is not. F was done already (2.4.3 and 3.3.5a read Spell.dbc). G has begun: `tools/world/import-trinity.py` adds
the creatures, objects, items, loot, shops and trainers 2.4.3 lacks, quests and conversations (not those with conditions), and of behavior the plain spell rules.

## The owner's decisions (2026-12-03)

1. **A database per client version**, with one schema.
2. **Our own names**, not CMaNGOS's. The importers translate.
3. **Spells from the client's `Spell.dbc`** for 2.4.3 and 3.3.5a; `spell_template` only as overrides.
4. **GM edits:** left to us. They go in overlay tables that survive re-imports (section 5).
5. **Northrend from TrinityCore's world database**, translated by its own importer.
6. **This work comes before phase 2** of the 3.3.5a plan.
7. **Stay on MariaDB** for every database.

Because the names change, nothing is renamed in place. The new databases are built beside the old ones, and a realm
switches only when it loads the same content from the new one (the plan below).

The goal (the owner's words): our own world database, its structure the same or similar for every client (1.12.1,
2.4.3, 3.3.5a), without breaking anything.

## Where we are

Each realm reads a CMaNGOS world database: `classicmangos` (Classic-DB) for 1.12, and `tbcmangos` (TBC-DB) for 2.4.3.
The 3.3.5a test realm borrows `tbcmangos`, so it has no Northrend. The loaders
(`world/data/worlddata.d`, `world/data/database/`, about 7,000 lines) read about 100 of the tables.

The two databases are one schema family. Measured on our copies (`information_schema`, 2026-12-03):

- `classicmangos` has 190 tables and `tbcmangos` 184. Most tables exist in both. In only 17 of the shared tables do the
  columns differ.
- Nearly every difference is a column 2.4.3 adds:
  - heroic modes: `HeroicEntry`, `spawnMask`, the `heroic_key` columns of `areatrigger_teleport`;
  - sockets and gems: `item_template`'s 13 columns;
  - `ExtendedCost` (vendors), `RandomSuffix`, `CharTitleId`;
  - stat multipliers for creatures;
  - spell data 2.4.3's client has.
- A few are renames:
  - `ModelId1..4` → `DisplayId1..4`;
  - `modelid_other_team` → `modelid_alternative`;
  - `School` → `SchoolMask`.
- 1.12 only: `instance_template`'s ghost entrance (2.4.3 takes it from its client's `Map.dbc`) and `Civilian`.

The loaders bridge these with 14 `isTbc` switches that select columns or put constants in their place.

CMaNGOS's wotlk-db is the same family again (survey 4, docs/wotlk-survey/4-world-data-content.md). TrinityCore's 3.3.5
database is a different schema: about 150 tables to translate, and its boss scripts are C++.

What we keep in the world database ourselves:

- **Tables we add:**
  - `dmangos_*`: GM spawn links, GM waypoints, write fencing, temporary counters, the catalog;
  - `quest_spawn_phase`;
  - fixes (`sql/world/fixes/`).
- **GM edits to content tables:** the GM commands write straight into `creature`, `gameobject`, `npc_vendor`,
  `game_tele`, `creature_movement` and `creature_questrelation`. A fresh import of Classic-DB would lose them.

## The proposal

### 1. One schema, a database per client version

- **One schema, `dmangos-world`:** the same tables and the same columns for every client, defined once in
  `sql/world/schema/` with our own version number.
- **One database per client version**, holding that version's content: `classicworld`, `tbcworld`, `wotlkworld`. The
  content really differs between versions (an item's stats, a quest's rewards, a creature's level and spells), so the
  rows stay apart. The structure is the same, so one loader reads all three.

Why not one database for all three, each row marked with the versions it belongs to (as VMaNGOS does with patch
ranges)? Every changed row would be stored several times, every query would filter by version, and a mistake would
show one version's content to another. The gain would be shared editing of the rows that are the same, and the
importers give us most of that.

### 2. The schema is the union of what the three versions need

- **Union:** every table and column any of the three needs. A column a version does not have gets the value that means
  "none" for it. In CMaNGOS's names: `spawnMask` 1, `HeroicEntry` 0, `ExtendedCost` 0, the socket columns 0,
  `Expansion` 0.
- **One meaning, one column.** Where upstream names or encodes one thing differently by version, ours has one column in
  one encoding: a school as a mask, so the importer converts 1.12's `School` 2 into the mask 4.
- **What one version has from its client data** (2.4.3's ghost entrances in `Map.dbc`): the column stays for all
  three. Where the client data has the value, it wins, which is the "primary sources first" rule.
- **Names:** our own (the owner's decision 2), by the conventions in "Our names" below. The importers translate
  CMaNGOS's and TrinityCore's names into them.

The loaders then lose their `isTbc` column switches: the SQL is the same for every build. What differs per version is
the rule code that reads the columns, as now.

### 3. Server data only; client data from the client

The world database holds what the server knows and the client does not: spawns, loot, AI, scripts, vendors, quests'
server side. What the client's own files have (`Spell.dbc`, `Map.dbc`, `Item-sparse` where it exists) is read from
them, the primary source.

**Spells:**

- Today, 1.12 and the 3.3.5a test realm read `spell_template` from the database. The 3.3.5a realm reads 2.4.3's rows,
  and the log warns of 2,146 effect ids 1.12 does not have.
- 2.4.3's and 3.3.5a's spells should come from their `Spell.dbc` (the reader exists: `tbcspells.d`).
- `spell_template` stays only for what the client files lack (server-side spells, corrections), as rows layered over
  the DBC's.

This is a fidelity fix as much as a schema one. It is listed here because it decides what the schema carries.

### 4. Importers, not hand-kept databases

`tools/world/import.py` (planned with the arguments `VERSION DUMP`):

1. loads an upstream dump (Classic-DB, TBC-DB, wotlk-db) into a staging database;
2. moves it into a fresh database of our schema with SQL: renames, defaults, the 1.12 school conversion, nothing
   else;
3. applies our fixes (`sql/world/fixes/<version>/`, numbered, each run once);
4. replays our own content (see 5).

An upstream update is then a re-import, not a merge. There are three importers: CMaNGOS's Classic-DB and TBC-DB, which
are one family and share most of their code, and TrinityCore's 3.3.5 database for Northrend (decision 5). TrinityCore's
importer is the largest piece of work here: about 150 tables of another schema, and its C++ boss scripts are
references to rewrite from, not data.

### 5. Our own content survives a re-import

The database itself notes what game masters edit. Triggers on the tables they edit (`EDITABLE` in
`tools/world/schema.py`) write each edit in `dmangos_edit`: which row, and which column of it (or that the row was
added or deleted). The GM commands and the loaders stay as they are, and an edit made directly in SQL is noted too.

On a re-import, `tools/world/edits.py`:

1. saves the edited tables before the old database goes;
2. puts each edit back on the fresh one, column by column, so upstream's changes to the rest of a row come through;
3. prints each edit whose row upstream no longer has.

If an import dies halfway, the saved copy stays and the next import starts from it. What a game master adds is numbered
from 10,000,000, past upstream's numbers. Edits made before there were triggers are found once, with `edits.py mark`,
against a fresh import of the same version.

A shop shows its wares by `slot`. Before, a start-up showed them in the old table's order (by item number) and a reload
by slot: in 1.12, 2,571 wares moved place in their list. Script steps, greetings
and creature rules were compared and keep upstream's order. Other tables also come back in another order. Only some
of their loaders were read to see whether that matters.

### 6. Versioned, and checked

- **Version table:** `dmangos_schema_version` holds the schema's number. The server refuses to start on a database
  older than it needs, and says which migrations to run. It does not start half-working on missing columns.
- **Migrations:** schema changes are numbered files in `sql/world/schema/`, run in order by
  `tools/database.sh migrate-world`. Each change only adds: a new column has a default, a new table starts empty. A
  server one version behind therefore still runs on the migrated database, which matters for the cluster's nodes and
  the live GM server.
- **Check stage:** a new stage in `tools/harness/check.sh` builds each version's database from the schema and checks
  that every loader's query runs against it.

## Our names

The conventions, for the owner to see before the schema is written:

- **Case and form:** tables and columns are `snake_case`, and tables are singular nouns.
- **Definitions and placements:** a thing's definition and its placements in the world are named as such:
  `creature_template` → `creature_def`, `creature` → `creature_spawn`; the same for game objects (`gameobject_def`,
  `gameobject_spawn`) and items (`item_def`).
- **Units in the name:** `respawn_seconds`, `cast_time_ms`, `money_copper`, `radius_yards`. A bit set ends in `_flags`,
  and its bits are documented with the column.
- **Counts that differ by version:** numbered columns, as many as the version with the most has (a quest's required
  items: 4 in 1.12, 6 in TrinityCore's 3.3.5a data, so 6). A version fills the ones it has, and the rest are 0. That
  keeps one row per thing and the same columns for every client; a child table is used only for open-ended lists.
- **References name what they point to:** `creature_def_id`, `creature_spawn_id`, `quest_id`, `spell_id`, `loot_id`,
  not upstream's `entry`, `guid` and `id` that mean something else in every table.
- **One loot table:** the twelve `*_loot_template` tables have one structure, so they become one `loot` table keyed
  by its source (creature, game object, item, fishing, skinning, ...) and its id.
- **One script table:** the ten `dbscripts_on_*` tables likewise become one `db_script`, keyed by its kind, its id and
  its step (the command's place in its script, which upstream leaves to row order).
- **Our tables:** what CMaNGOS does not have keeps no prefix. The `dmangos_` prefix stays only on the tables that run
  the cluster (fencing, write replay, the catalog).

The schema is `tools/world/schema.py`: each of our tables and columns, its SQL type, and the upstream columns it comes
from (with a conversion where one is needed, such as 1.12's school index to a mask). `tools/world/schema-sql.py` writes
the first migration from it, `sql/world/schema/0001-initial.sql`. It covers every table and column the server reads
today: 124 tables and 1,225 columns.

## How it goes in without breaking anything

The old databases (`classicmangos`, `tbcmangos`) are not changed. The new ones are built beside them, and each realm
moves over only when it loads the same content from the new one. Each step is shippable alone.

| step | what | what could break, and the guard |
|---|---|---|
| A | The schema in `sql/world/schema/`, our names, the version table and the migration runner (`tools/database.sh migrate-world`). | Nothing runs on it yet. A check stage builds an empty database from it. |
| B | The CMaNGOS importer: `classicworld` from Classic-DB and `tbcworld` from TBC-DB, beside the old databases. | The old databases are untouched; no realm reads the new ones yet. Row counts are checked against upstream, table by table. |
| C | The loaders read our schema, with one query per table and no version switches. | A load-equality check: the server dumps what it loaded (every table, in a canonical form) from the old database through the old loaders and from the new one through the new loaders. The two dumps must match for each version before any realm switches. |
| D | The overlay for GM edits. Today's edits are moved into it by diffing each live database against a fresh import. | The move is checked by rebuilding: fresh import plus overlay must load the same as today's database. |
| E | Realms switch, one by one: the test realms, then the owner's. The live GM server only when the owner chooses. | The old database stays as it is, so going back is a config change. |
| F | 2.4.3's and 3.3.5a's spells from `Spell.dbc`, with `spell_template` as overrides. | The spell sweeps (`realspelltests`) and the learnable-spell check, on both builds. |
| G | The TrinityCore importer: `wotlkworld` from TrinityCore's 3.3.5 database, for the 3.3.5a realm. | The 3.3.5a login and real-data tests. |

Phase 2 of the 3.3.5a plan starts after step G (decision 6). The old loaders and their `isTbc` switches are deleted
once no realm reads an old database.

## Database engine: stay on MariaDB

The owner asked whether to move off MySQL. Recommendation: **no, not for any of the three databases now.** One
change is worth revisiting once the importers exist (below).

What MariaDB carries today:

- **Driver:** our own, `dmangos.mysql`, 870 lines over the C API, with compile-time checked queries. About 300
  statements use it.
- **Locking and durability:** the cluster's correctness rests on MariaDB's row locks and transactions, all built and
  chaos-tested against MariaDB's behaviour (docs/ARCHITECTURE.md, docs/CLUSTER.md):
  - `FOR UPDATE` and `FOR UPDATE WAIT 1` for guild revisions and character ownership;
  - the lease fencing (`dmangos_character_owner`);
  - the write-behind log's replay (`dmangos_write_applied`);
  - the GM catalog the nodes share (`dmangos_world_catalog`).
- **MySQL-only SQL:** about 80 statements (`ON DUPLICATE KEY`, `REPLACE INTO`, `INSERT IGNORE`, `UNIX_TIMESTAMP`,
  `FOR UPDATE WAIT`).
- **Upstream data:** every world database we import (Classic-DB, TBC-DB, wotlk-db, TrinityCore) ships as MySQL
  dumps.

The candidates:

| engine | what it would give | what it costs | verdict |
|---|---|---|---|
| PostgreSQL | Stricter SQL and types, better concurrency under heavy writes, transactional schema changes. | A new driver (libpq); the ~80 MySQL-only statements rewritten. Lock semantics differ (`NOWAIT`/`lock_timeout` for `WAIT 1`, other isolation defaults). Every fencing, handoff and crash-recovery chaos case must be proven again. Imports go through MySQL anyway. | A sound engine, but it fixes no problem we have. No. |
| SQLite | No server to run; a database is one file. | One writer at a time per file: the cluster's nodes share the characters database. No `FOR UPDATE`; the fencing would have to be rebuilt. | Not for login or characters. A candidate for the world database (below). |
| A key-value store (LMDB, RocksDB) | Very fast reads and writes. | No SQL: every query and every tool rewritten; no ad hoc inspection; the same multi-node problem. | No. |
| MySQL 8 instead of MariaDB | Nothing we use. | `FOR UPDATE WAIT n` is MariaDB's (MySQL has only `NOWAIT`); small dialect drift. | No: stay on MariaDB. |

**Worth revisiting later: the world database as a built file.** Once each world database is built by an importer
(step E), it is a product of the build, not something edited in place: read once at start-up into frozen memory
(`dmangos.frozen`), with the GM overlay layered on top. Its content could then ship as one SQLite file per version,
checksummed and versioned with the server. A single node would need no world database server.

The overlay and the catalog the nodes share would stay in MariaDB, since several nodes write them. That means two
drivers instead of one, so it is worth doing only if running the world database server becomes a real burden. It is a
decision for after step E, not part of this proposal.

## Boss scripts

The owner also asked about scripts. The answer is unchanged: the bosses are already D code (267 creature scripts in
`content/`), and EventAI and database scripts stay data, in the schema above. A TrinityCore C++ script is a reference
to rewrite from, as CMaNGOS's are, never something to import.

## The questions the owner answered

They are the decisions at the top: one database per version; our own names; spells from `Spell.dbc`; GM edits as an
overlay; Northrend from TrinityCore; before phase 2; MariaDB.
