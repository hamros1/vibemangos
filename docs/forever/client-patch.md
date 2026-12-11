# The Forever client patch

A Forever realm's players need WoW Forever's spells and talent trees in their 1.12.1 client: its tooltips, its
talent frame and its spellbook are the client's own tables. They get them as one archive, `patch-4.MPQ`, put in the
client's `Data` directory. The client reads `patch-N.MPQ` files over its own archives (a higher N wins over a
lower one).

## What is in it

- `DBFilesClient\Spell.dbc`: 1.12's spells with Forever's changes. Some spells are new to 1.12: the classes' spells,
  the talents' spells, and the spells those trigger or quote. Multi-rank talents also get one spell per rank.
- `DBFilesClient\Talent.dbc`: Forever's trees, all 27 tabs.
- `DBFilesClient\SpellIcon.dbc`, and the icon textures 1.12 lacks, taken from the 2.4.3 and 3.3.5a clients.

## How it is made

The data is wago.tools exports of Forever (1.60.1.71346, product `wowf`) and Classic Era (1.15.9.71313), in
`~/dmangos-server/data-forever/db2/<build>/`. The trait tables (`Trait*.csv`) and `ManifestInterfaceData.csv`
(file ids to paths) were added on 2026-12-11, along with Era's `SpellTargetRestrictions`,
`SpellCastingRequirements`, `SpellAuraRestrictions`, `SpellXSpellVisual` and `SpellRadius`.

```sh
F=~/dmangos-server/data-forever/db2 O=/tmp/forever-patch
dmd -Isource -i=dmangos -of=clientpatch tools/clientpatch.d
python3 tools/forever/patch.py $F/1.60.1.71346 $F/era-1.15.9.71313 ~/dmangos-server/data/dbc $O
# the icons it lacked, from the 2.4.3 then the 3.3.5a archives (each client's load order; later ones win)
./clientpatch --extract $O/textures-wanted.txt $O/patch ARCHIVE... > $O/textures-missing.txt
python3 tools/forever/patch.py $F/1.60.1.71346 $F/era-1.15.9.71313 ~/dmangos-server/data/dbc $O --textures $O/patch
./clientpatch $O/patch-4.MPQ $O/patch
```

The icons are in the clients' locale archives (`locale-enUS.MPQ`, `patch-enUS*.MPQ`), not in `common.MPQ`.

The 2026-12-11 build is in `~/dmangos-server/data-forever/client-patch/`. Its counts:

- 6962 of 1.12's spells changed, 2716 of them in their texts.
- 2832 spells added, and 827 rank spells.
- 467 talents.
- 362 icons added. The 32 that neither older client has fall back to the spell's 1.12 icon, or to the question
  mark for a new spell.

## How each part is converted

- **Spell.dbc's layout.** The 173 fields are named in `tools/forever/spells.py`. The order comes from matching a spell
  table's columns against the client's own records, value for value.
- **The self-check.** `spells.py --check` converts Era's modern tables and compares the result with 1.12's records.
  On 21040 spells, every field agrees on at least 99% of them except nine. Those differ because the modern engine
  says a thing its own way, or because a missing row leaves a default:
  - the item subclass mask (55%; 0 or -1 for "any")
  - the effects' damage multipliers (79% and 85%; 0 or 1 in an unused effect)
  - the first effect (95%; modern renumbered summons and teleports, 41 and 42 as 28) and its item type (96.6%)
  - the stance bar order (96.6%), the duration (97.4%; "none" for 1.12's endless 21), CastUI (97.8%; not in the
    modern tables) and the proc chance (99.0%)
- **Spells 1.12 has.** These change only where Forever differs from Era. Both builds are modern, so the engine's own
  differences cancel out. A table with no Forever row for a spell changes nothing.
- **Effect values.** Forever stores the middle of a roll and its spread as a share of it. Fireball's 14 to 22 is
  stored as 18 and 0.444. The conversion gives back 1.12's dice: BasePoints 13, DieSides 9.
- **Talents.** These are Forever's trait trees, not its Talent table, which is left over from Era. Each class tree is
  three blocks of 4 columns by 7 rows: 1.12's grid, gated at 5 points a row within a block, 51 points in all.
  See `tools/forever/talents.py` and its report, [talents-2026-12-11.md](talents-2026-12-11.md).
- **Talent ranks.** A trait has one spell, and its ranks stack. Rank k is that spell with each effect's value k
  times. It keeps Era's rank spell id where Era had the talent with the same ranks, so characters' talents keep
  their meaning. Otherwise the rank gets a new id above Forever's.
- **Talent ids.** A talent keeps Era's id where Era had a talent in the same tab, tier and column.

## Not yet done

- **The client.** The patch has not been loaded in a 1.12.1 client yet.
- **Icon textures.** It is not known whether the client draws the 2.4.3 and 3.3.5a icon files. Both are BLP2, which
  1.12 reads.
- **Tooltip formulas.** Modern texts use `${...}` formulas, `$@spelldesc` and `$<var>` variables. The 1.12 client
  shows these raw.
- **The server.** The server's spells for a Forever realm still come from the world DB (`spell_override`). Step 2 of
  the plan builds them from the same conversion. The modern effects and auras that 1.12 lacks need our own
  implementations (step 3).
