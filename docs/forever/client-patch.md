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

## The realm's world database and data

A Forever realm is a 1.12 realm with its own world database and its own data directory:

- **Spells.** The 1.12 server reads its spells from the world database's `spell_override`, not from Spell.dbc.
  `tools/forever/worlddb.py ~/dmangos-server/data/dbc $O/patch/DBFilesClient > forever-spells.sql` writes the
  patch's spells as SQL against a classic world database: an UPDATE of the changed columns (the server-only ones
  are kept), an INSERT for each new spell. On 2026-12-11 that was 7551 updates and 3099 inserts. The harness's
  `foreverworld` is `classicworld` with them.
- **Data directory.** The data directory has the patch's `Spell.dbc`, `Talent.dbc` and `SpellIcon.dbc` in `dbc/`,
  and 1.12's own files for the rest. The server reads its talents from there.

The server's own loaders read both: `WorldData.load` on `foreverworld` with such a directory reads 25473 spells
(Battle Shout at Forever's 9, Fireball's 0.2 a level), and `ClientData` reads 467 talents in 27 tabs.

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
- **The server's mechanics.** The modern effects and auras that 1.12 lacks need our own implementations (step 3; the
  list is below).

## Step 3's list: the modern effects and auras the patch's spells use

These are the effect and aura ids that Forever's changed and new class spells use and that the server has no meaning
for (`dmangos.world.spells.ids` knows 1.12's, 2.4.3's and 3.3.5a's). They are counted over effect slots, with up to
three spells each. Some of them are 1.12 spells Forever rebuilt on these, such as Blizzard as an area trigger
(179) and the rogue poisons (360). Until the server has them, it skips those effects (`doneBy` in `dmangos.world.spells.effects`), so the spells that use them do part of their work or none.
The list also counts the Season of Discovery rune spells the Forever build still carries (ids 4xxxxx), since every
new spell of a class family goes into the patch.

| id | uses | spells |
|---|---|---|
| aura 332 | 320 | Improved Ghost Wolf (16262), Improved Ghost Wolf (16262), Improved Ghost Wolf (16287) |
| aura 674 | 86 | Frost Armor (168), Devotion Aura (465), Inner Fire (588) |
| aura 319 | 53 | Mind Control (605), Enslave Demon (1098), Slice and Dice (5171) |
| effect 179 | 34 | Blizzard (10), Volley (1510), Flare (1543) |
| effect 360 | 25 | Deadly Poison (2823), Deadly Poison II (2824), Crippling Poison (3408) |
| aura 598 | 8 | Mental Dexterity (415140), Careful Aim (1223984), Mental Dexterity (1335432) |
| effect 252 | 6 | Shadowstrike (399985), Shadowstep (406754), Teleport: Dalaran (1297659) |
| aura 342 | 6 | Rage of the Farseer (425336), 1.60.0 - Item - Tier 1 - Druid - Feral 2P Bonus - Haste (1300934), 1.60.0 - Item - Tier 1 - Hunter 2P Bonus - Haste (1300945) |
| effect 329 | 6 | Revive (437138), Revive (1237948), Revive (1237949) |
| aura 310 | 5 | Avoidance (415431), Avoidance (427743), Avoidance (440594) |
| aura 580 | 5 | Careful Aim (1223984), Careful Aim (1335485), Careful Aim (1335486) |
| aura 466 | 3 | Bear Form (Passive) (1178), Dire Bear Form (Passive) (9635), Moonkin Form (Passive) (24905) |
| aura 608 | 3 | Wrath (429139), Despair (431670), S03 - Item - T1 - Druid - Feral 4P Bonus (455872) |
| aura 601 | 3 | Improved Hammer of Wrath (429152), Libram of Wrath (470271), Totem of Conductive Currents (470272) |
| aura 395 | 3 | Charge (438538), Destructor's Devastation (461761), Destructor's Devastation (462160) |
| aura 383 | 2 | No Steps Puzzle Aura (421041), Path of no Steps (421063) |
| effect 328 | 2 | Redirect (438045), Combo! (1226868) |
| aura 330 | 2 | Chronostatic Preservation (443369), Strand of Fate (1231601) |
| aura 673 | 2 | Thick Hide (1306459), (DNT) Mod Resistance by Bonus Defense (1322299) |
| aura 668 | 1 | Defensive Stance (71) |
| aura 418 | 1 | Distilled Wisdom (17627) |
| aura 588 | 1 | Pain Suppression (402004) |
| aura 436 | 1 | Kajaric Icon (413839) |
| aura 328 | 1 | Consumed By Rage (425418) |
| aura 361 | 1 | Serrated Blades (461327) |
| aura 635 | 1 | Enchanted Flare (1221416) |
| aura 317 | 1 | Templar (1240574) |
| aura 560 | 1 | Overpower (1282733) |
| aura 528 | 1 | Shieldsworn (1328551) |
