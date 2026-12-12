# The Forever client patch

A Forever realm's players need WoW Forever's spells and talent trees in their 1.12.1 client: its tooltips, its
talent frame and its spellbook are the client's own tables. They get them as one archive, `patch-4.MPQ`, put in the
client's `Data` directory. The client reads `patch-N.MPQ` files over its own archives (a higher N wins over a
lower one).

## What is in it

- `DBFilesClient\Spell.dbc`: 1.12's spells with Forever's changes. It adds the spells new to 1.12 that a Forever
  character can get: those of the class skill lines and the talents, and the spells those, or 1.12's own spells as
  Forever has them, trigger or quote (Blizzard's tooltip quotes its tick, 1279976).
  Forever's data also carries Season of Discovery's runes and soul engravings; nothing teaches them, so they stay
  out. Multi-rank talents also get one spell per rank.
- `DBFilesClient\Talent.dbc`: Forever's trees, all 27 tabs.
- `DBFilesClient\SpellRange.dbc`, `SpellDuration.dbc` and `SpellRadius.dbc`: 1.12's own, with the rows the spells
  name that 1.12 lacks, from Forever's tables (27 range, 3 duration and 5 radius references). A range keeps its
  hostile distance, the only one 1.12 has.
- `DBFilesClient\SpellIcon.dbc`, and the icon textures 1.12 lacks, taken from the 2.4.3 and 3.3.5a clients.
- `Interface\FrameXML\FrameXML.toc` (1.12's, from its `patch.MPQ`) loading `Dmangos.lua` too (`tools/forever/ui`):
  slash commands the client sends the server as its dot commands, which every player may use: Hardcore's
  `/makgora [I Agree]`, the duel to the death, and `/selffound [on|leave]` (`dmangos.world.gm.hardcore`).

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

The client loads `patch.MPQ`, then every `patch-?.MPQ` (its pattern; under Wine in no set order). A client whose own
`patch-2.MPQ` carries Spell.dbc (RetroWoW's: 1.12's Spell.dbc and SkillLineAbility.dbc, the ones the patch is built
on) may load it after `patch-4.MPQ`: then the talents whose spells only the patch has (122 of 467) are missing from
the talent frame. Set such an archive aside while on a Forever realm (not under a `patch-?.MPQ` name).

The patch keeps only the flag bits 1.12's spells use (`known_flags`: Attributes to AttributesEx4 and the interrupt
flags). Forever's others are its modern client's meanings: AttributesEx2's 0x100, on 325 of its spells, made the 1.12
client grey Ice Lance and Fingers of Frost out in the spellbook and refuse to cast them ("Spell not ready yet").

A modern effect has a radius for each of its two targets; the patch takes the set one (Frost Nova's root and Arcane
Explosion keep their area: 463 effects had none), and where Forever has none, 1.12's stays (traps and portals: their
distance in front of the caster). The spells 1.12 lacks get a 1.12 spell's visual (`VISUAL_STAND_INS`: Ice Lance
Frostbolt's), as Forever's are a modern table's.

### Checking it: tools/forever/validate.py

```sh
python3 tools/forever/validate.py $O ~/dmangos-server/data/dbc   # known findings: tools/forever/validate-known.txt
```

It reads the built patch and finds, before a player does, the fields 1.12 or the server cannot read. The bugs it
was built from were each one of these: a radius that went to 0, a flag bit with a modern meaning, a hidden buff, a
zeroed base level.

- **ids**: an id over 0xFFFF, which the client cannot hold.
- **client** and **server**: a value no 1.12 spell uses (targets, school, power, dispel, mechanic, prevention) and
  the server has no case for. Effects, auras and targets are checked against the server's enums in `ids.d`, taking
  account of the world database's overrides (worlddb.py).
- **flags**: an attribute, interrupt or stance bit that no 1.12 spell has.
- **refs**: a duration, range, cast time, icon, visual, focus or radius row the client lacks, and a triggered spell
  that does not exist.
- **radius**: an area target with no radius.
- **zeroed**: a level, range, cast time, visual, icon or radius that 1.12 had and the patch lost.
- **visual**: a new castable spell with no visual.
- **talents**: tabs out of order, missing rank spells, an unknown tab.
- **shown**: a timed buff from a talent or rule that is hidden (attribute 0x80), so the player never sees it.
- **rules**: a spell id in `foreverrules.d` or a class's module (written with digit separators) that is neither
  mapped nor in the data.

With `--forever $F/1.60.1.71346`, four more checks look for what Forever's own server does that ours may not:

- **buffs**: a buff spell the patch leaves out whose text names a spell of the patch. Lone Wolf's "Damage
  increased by 15% while you have no pet" was one: Forever's server puts it on.
- **rule**: a talent whose effects only a server rule makes work (a dummy aura or effect) that no rule names.
- **override**: an override (aura 332) whose spells are not both in the patch.
- **effects**: a new spell's effect past its third, which a 1.12 record has no room for. Mutilate's fourth was its
  damage against poisoned targets.

Overrides past the third effect are not lost: `overrides.csv` lists every override, and the server reads it beside
the records (`ClientData.extraOverrides`). Turn Evil's overrides of Turn Undead's second and third ranks, Improved
Slam's, Metamorphosis' and Enhanced Restoration's are such. Their replacement spells take the last ids, after the
server-only spells, so that no id a character has saved moves.

A finding that is meant to stay goes in validate-known.txt, as `check spell name: reason`. The full check
(tools/harness/check.sh) builds the patch and runs the validator when the exports and 1.12's DBC files are on the
machine, and fails on any finding not listed there.

The 2026-12-11 build is in `~/dmangos-server/data-forever/client-patch/`. Its counts:

- 6789 of 1.12's spells changed, and 2716 texts.
- 1180 spells added, and 827 rank spells.
- 467 talents.
- 187 icons added. The 41 that neither older client has fall back to the spell's 1.12 icon, or to the question
  mark for a new spell.

## The realm's world database and data

A Forever realm is a 1.12 realm with its own world database and its own data directory:

- **Spells.** The 1.12 server reads its spells from the world database's `spell_override`, not from Spell.dbc.
  `tools/forever/worlddb.py ~/dmangos-server/data/dbc $O/patch/DBFilesClient > forever-spells.sql` writes the
  patch's spells as SQL against a classic world database: an UPDATE of the changed columns (the server-only ones
  are kept), an INSERT for each new spell. On 2026-12-11 that was 7353 updates and 1455 inserts. The harness's
  `foreverworld` is `classicworld` with them.
- **Ground areas.** Forever moved its ground area spells onto area triggers (effect 179): Blizzard, Volley, Rain of
  Fire, Hurricane, Flamestrike and Consecration. Each now puts a periodic dummy aura (226) on the caster, with the
  tick as its period, and its tooltip quotes the tick's own spell. 1.12 has the same spells as persistent area
  auras of periodic damage, which the server runs. Their server rows keep 1.12's effects and take Forever's
  numbers: the quoted spell's damage and per-level growth, the period, and Forever's direct damage where there is
  some (Flamestrike's). Volley, for one, ticks for 70 where 1.12's did 50. A spell with no tick to take (Flare)
  keeps 1.12's effects whole. That is 31 spells (`ground_area` in `worlddb.py`).
  Not built:
  - Consecration's "the first `$s3` enemies who enter take more" (its tick spell's second damage)
  - Flamestrike's "one per mage at a time"
- **Our own creatures.** A spell that summons a modern creature summons one of ours, numbered from 9,100,001 (below
  the game masters' 10,000,000). Summon Hawk's hawk (Forever's 264850) is ours: a carrion bird (Mountain Buzzard's
  row, display 410) at its hunter's level, with half a creature's health and damage. The dive's missile summons it
  at the enemy as a guardian (effect 42) for 18 sec. It fights the dive's enemy at once, and its blows add 22% of
  the hunter's ranged attack power, as a hunter's pet's do. The dive adds 4% of it (`$s4`, an effect past the third).
  Two hawks are out at most; a third sends the oldest away (`hawk` and `hawk_rows` in `worlddb.py`, the rules in
  `foreverrules.d`).
- **Dummies for 1.12's effects.** Blizzard's modern server runs many spells in code, so Forever's data has a
  dummy (effect 3, or aura 4) where 1.12 has a real effect. Examples:
  - a proc: Flurry, Enrage, Improved Shadow Bolt, Reckoning, Redoubt
  - a class script: Improved Tactical Mastery, Nightfall, Shatter
  - an energize: Relentless Strikes
  - a plain aura: Songflower Serenade, the Dire Maul buffs, Rallying Cry of the Dragonslayer

  On our server a dummy does nothing. So the server's row keeps 1.12's whole effect in each such slot, numbers
  included, since Forever's are in Blizzard's code; the rest of the record (proc chance and flags, costs,
  cooldowns) is Forever's. That is 140 spells (`kept_effects`). A rank spell of a talent whose rank count Forever
  changed has no 1.12 record: it takes the 1.12 rank as far along (rank r of n is 1.12's round(r·k/n) of k), so
  the warrior's Flurry's 3 ranks proc 1.12's ranks 1, 3 and 5 (`rank_stand_ins`: 10%, 20%, 30%, as Forever's). Where
  Forever's numbers differ from 1.12's, the talent's own rule is step 4's: the shaman's Flurry's buffs take its
  ranks' 6% to 30% (`BUFF_FROM_RANK`; see the other classes' below).
- **Data directory.** `tools/forever/datadir.py $O ~/dmangos-server/data TARGET` builds it:
  - links to 1.12's files, with the patch's six tables in `dbc/`
  - `spell-masks.csv`
  - Forever's own `procs.csv` and `coefficients.csv`, made by `tools/fetch-procs.py` and `fetch-coefficients.py`
    with Forever's build (1150 procs, 18495 spells' coefficients). Rank spells get their first rank's rows, and the
    ground areas get the tick spell's coefficient on 1.12's persistent area (Blizzard's 0.042 a tick).

  The server reads its talents, ranges, durations, radii, masks, procs and coefficients from there. Loading
  `foreverworld` with it, the server names 90 ids in the spells that mean nothing in 1.12: Forever's new mechanics
  below. Before the target translations it named 153.
- **Spell ids.** The 1.12 client names a spell in 16 bits in places: the spellbook it gets at login
  (`SMSG_INITIAL_SPELLS`), cooldowns, and `SMSG_SUPERCEDED_SPELL`. Forever's new spells start at 1.2 million, so
  `patch.py` renumbers every spell past 65535 from 1.12's last id (33392) up, skipping ids in use (1451 spells, last
  34835). It renumbers them everywhere the patch names them: records, triggers, aura 332's replacing spell, `$id`
  references in texts, talents, masks, and rank rows. `forever-ids.csv` is the map (Spearing Strike 1310222 is
  34427, the Blizzard tick 1279976 is 34301). `fetch-procs.py` and `fetch-coefficients.py` take it as a third
  argument, and `datadir.py` passes it. The closure also follows aura 332's replacing spells (Vanguard's three).
- **Class masks.** Forever's talents that change other spells (spell modifiers, auras 107 and 108, and the procs)
  pick their spells by class mask, and its masks are 128 bits. Of the patch's 3940 class spells, 385 use the second
  word, 300 the third and 200 the fourth; of 823 effects with a mask, 175, 87 and 73. The world database has 64 bits
  (the family flags, and `spell_affect`, whose `spell_id` is a smallint that cannot hold Forever's new ids).
  `patch.py` writes `spell-masks.csv`, which goes in the realm's data directory. It holds each spell's family flags
  and each effect's mask, four words each, for the 3739 spells with any; a rank spell gets its first rank's. The
  server reads it into `ClientData.spellMasks`, and its masks win over the database's: `SpellCastInfo` keeps the
  words past the first two in `spellFamilyFlags3` and `affectMask3`, which 3.3.5a uses for its third word.

- **Trainers.** Forever's new abilities were in the data but no trainer taught them. `trainers.py` picks what
  Forever's class trainers teach: the new class abilities warcraft.wiki.gg's "<Class> abilities (Forever)" pages
  give as "Trainer" (Forever's data does not say: the client shares its tables with another season's rune spells),
  and the later ranks of Forever's talents. Each ability's ranks, Forever's and 1.12's, form one chain, by Forever's
  `SupercedesSpell` and its levels (Slam's new rank at 20 before 1.12's at 30; Conflagrate's talent, its rank at 32,
  then 1.12's from 40). The patch gets their SkillLineAbility rows (a priest's racial spell its race's alone) and
  links, and a teaching spell for each rank without one (1.12's trainers list the spell that teaches it).
  `tools/forever/trainers.py OUT_DIR > forever-trainers.sql` gives every class trainer each rank at Forever's level
  and 1.12's price for the class at that level (a talent's rank a share of it, as 1.12's are: a twentieth, the
  rogue's a quarter, the shaman's whole), drops Curse of the Elements' 1.12 ranks (Forever's 20 to 50 replace
  them), and moves 10 other abilities to Forever's level (Righteous Fury 10, Shred 20, Berserker Rage 30). On
  2026-12-11: 127 ranks taught (Shank 24 and 44, Victory Rush 20, Frostfire Bolt 40, Arcane Blast 30 to 60, ...).
  The harness's `foreverworld` trainer tables are `classicworld`'s with that SQL.

The server's own loaders read both: `WorldData.load` on `foreverworld` with such a directory reads all of them
(23821 spells; Battle Shout at Forever's 9, Fireball's 0.2 a level), and `ClientData` reads 467 talents in 27 tabs.

## The realm's switch and talent rules

A realm plays Forever with `"forever": true` in its world configuration (1.12 only). It needs the data directory
`datadir.py` builds: the server refuses to start without its `forever-ids.csv`. The rules of the talents whose
data is a dummy for Blizzard's own code are in `dmangos.world.spells.foreverrules`, which names spells by Forever's
own ids (`ClientData.foreverSpell` maps them). The priest's, warlock's, paladin's, druid's and shaman's are in a
module each (`foreverpriest`, `foreverwarlock`, `foreverpaladin`, `foreverdruid`, `forevershaman`: pure rules, each
with its tooltip and tests); `foreverhooks` and a few calls in the damage, aura and effect code put them in play.
Not built, with why, in `tools/forever/validate-known.txt`: Oath of Light and Boundless Light (their data has no
amounts to go by), Improved Seal of Fury (its mana is a level formula the data lacks), Fire and Brimstone's unnamed
dummy, Spectral Wolf Pack, Shieldsworn (Holy Strike is not taught), the friendly ground areas
(Healing Rain, Efflorescence, Power Word: Barrier). Consecrated Ground counts every enemy in the Consecration, not
only the first ones in. Light's Vigil is one per paladin (not per party); Prayer of Mending, Light's Vigil and
Contingency Plan reach only the party members the holder's node simulates; Contingency Plan's "one per target" is
not counted.

- **Weaponmaster** (1290261, Arms): with an axe or a polearm in the main hand, crit chance; with a mace or a staff,
  that share of the victim's armor ignored (`Fighter.armorIgnoredPercent`); with a sword in the hand that struck,
  the chance of an extra attack, which is 1.12's Sword Specialization's (16459). `patch.py`'s `SERVER_FIELDS` gives
  it 1.12's Sword Specialization proc flags (melee hits) so the extra attack can proc; the rule rolls the chance.
- **Spearing Strike** (1310222, Arms): its weapon percent ($s2) gets as much again times its dummy ($s3) against a
  giant, a dragonkin or a mounted victim, and a mounted victim is dismounted: a player loses its mount's auras, a
  creature its mount model.
- **Bloodthrill** (1289682, Arms): its proc (each rank's chance, `CHANCE_FROM_EFFECT`) on a main hand blow at a
  victim with the warrior's own Rend opens Overpower as a dodge does. It casts nothing: its spell is the modern
  engine's (aura 560).
- **Vanguard** (1310317, Protection), and aura 332 ("override spell") for any class: Forever's replacement Charges
  (the patch's 34129 to 34131) are Charge's ranks with Defensive Stance added, and the 1.12 client checks the stance
  itself. So the spellbook the client has puts each replacement in its replaced spell's place while the giver is
  known (`SpellData.overrides`, read before the loader forgets the aura; `withOverrides`). It does that at login, as
  a spell is learned in the world (`SMSG_SUPERCEDED_SPELL`, and the learning packets name the replacement), and back
  on a talent reset (`Spellbook.restoreReplaced`). The character's saved spells keep 1.12's Charge.
- **Furious Precision** (1323963, Fury): its hit (`MOD_HIT_CHANCE`, both hands in 1.12) counts for the off hand
  alone (`Fighter.offHandHitBonus`).
- **Dual Wield Specialization** (23584, Fury): its second effect's dummy (10% to 50%) is that much more rage from
  each off hand swing, dodged and parried ones too.
- **Improved Berserker Rage** (20500, Fury): its rage is 1.12's proc (kept); its second effect's dummy is the chance
  (50%, 100%) that Berserker Rage removes every aura that slows or roots the warrior.
- **Tactical Mastery** (1310185, every warrior's at 14: "You retain up to $m1 Rage", 10) and **Improved Tactical
  Mastery** (12295, Arms: "an additional $s1", 5 to 15): the rage kept is their sum (`foreverRageKept`). Improved
  Tactical Mastery sits on 1.12's Tactical Mastery's ids, whose scripts kept 1.12's 5 a rank and nothing without
  the talent; it keeps Forever's dummies (`RULE_DUMMIES`).
- **Enrage** (12317, Fury): "$m1% increased Physical damage" (2% to 10%). Its ranks' kept procs trigger 1.12's
  buffs (12880, 14201 to 14204: 5% to 25%); each now has its rank's amount (`worlddb.py`'s `BUFF_FROM_RANK`).
- **Blood Craze** (16487, Fury): its proc (1.12's buffs, its ranks' 1% to 3% of health) at a crit taken or a blow of
  more than its second effect's 20% of maximum health (`bloodCrazeProcs`), where 1.12's was any crit.
- **Improved Whirlwind** (1310315, Fury): its cooldown from its data; "increases the damage it deals to the closest
  enemy by $s2%": its second effect at the closest enemy within Whirlwind's 8 yards (`improvedWhirlwindPercent`).
- **Gore Drinker** (1323967, Fury): after its listed abilities the server casts Forever's buff (1323969, added by
  patch.py's `SERVER_CAST` at the last ids, 64662: 3 charges, its proc Forever's heal 1323968, 64661) with 0.5% of
  maximum health a rank a blow, its trait's curve where the client's whole number says 1 (`goreDrinkerBuff`).
- **Lingering Rage** (1323964, Fury): out of combat, rage waits its first effect's value (2 to 10 seconds) before
  it decays. (Its proc is the modern engine's "leaving combat", which 1.12 has not: the regeneration reads it.)
- **Anger Management** (12296, Arms): out of combat, 30% less rage lost. That is its fourth effect in Forever's
  data, which 1.12's three-effect records cannot hold, so the rule names it (`angerManagementRageKept`).

The mage's, so far (Ice Lance and Arcane Wrath are no talents: the rules know their spells as the mage's of their
icons, 186 and 2218, which no other mage spell has):
- **Ice Lance** (1312002): its second effect's dummy, 300% more damage, on a target that a frost spell roots or
  stuns (Frost Nova, Freeze), as 2.4.3's Ice Lance's frozen target is.
- **Arcane Wrath** (1326079): its second effect's dummy, 5% of the caster's maximum mana as spell power for it,
  before its coefficient.
- **Fingers of Frost** (400647, Frost): a mage's spell that slows (a Chill effect) has the talent's second effect's
  chance (15%, 30%) to grant its buff (400669), holding the talent's first effect's number of spells (1, 2). Its class
  mask names none of the patch's spells, so the buff holds the mage's damage spells, as the tooltip's "your next
  spells": each is cast as if the target were Frozen (Ice Lance's damage, Shatter's crit) and spends one, a missile's
  as it lands (so Ice Lance's last charge still counts; 3.3.5a's Fingers of Frost spends the same way).
- **Fire Power** (11124, Fire): "$s1% per your Fire effects on the target, up to ${$s1*4}%" (1% to 3% each, four
  at most), counting the target's Fire auras of the caster (`firePowerFactor`, on the direct and periodic damage),
  not 1.12's flat 2% to 10% (its dummies kept: `RULE_DUMMIES`).
- **Shatter** (11170, Frost): 17%, 33%, 50% more crit against a frozen target. 1.12's script per rank (20%, 30%, 50%
  by the rank stand-ins) stays, with Forever's amount, which the rule takes (`AMOUNT_FROM_DUMMY`;
  `frozenTargetCritBonus`).
- **Improved Blizzard** (11185, Frost): its ranks' scripts pick 1.12's chills (12484 to 12486); each now slows by
  its rank's 15%, 25%, 40% (1.12's 30%, 50%, 65%; `SCRIPT_BUFFS`).
- **Improved Counterspell** (11255, Arcane): rank 2 keeps 1.12's 4 sec silence (18469); rank 1 triggers a copy of it
  with a 2 sec duration that patch.py adds (`CLONES`, id 64660; worlddb's `TRIGGER_CLONES`).
- **Winter's Chill** (11180, Frost): its proc chance is its second effect (20% to 100%: `CHANCE_FROM_EFFECT`).
  1.12's proc row takes every frost spell, so the rule takes Frostbolt and an Ice Lance under Fingers of Frost
  alone. Its debuff (12579) is aura 271, 20% more damage a stack from the caster's Cone of Cold, which spends it as
  it hits. Its "and it gains an additional $s3% of your spell damage": that Cone of Cold gains the debuff's second
  effect's 7% of the mage's spell power a stack (`wintersChillPower`).
- **Missile Barrage** (400588, Arcane): the rule rolls its chance by the spell, the talent's $m1 (20%, 40%) for
  Arcane Blast and half for Arcane Wrath, Fireball, Frostbolt and Frostfire Bolt. Its buff (400589) halves Arcane
  Missiles' channel and takes its whole cost (its modifiers), has one charge (`SERVER_FIELDS`: "your next Arcane
  Missiles spell"), and its second effect's -500 ms is taken off Arcane Missiles' tick period, so as many missiles
  fly in half the time (`auraapplication.hastened`).

- **Heating Up** (400624, Fire): a crit of Fireball, Frostfire Bolt, Fire Blast or Scorch grants a stack of its buff
  (400625: 25% off Pyroblast's cast time a stack, up to three), and Fire Blast's damage one more. Its one charge goes
  with Pyroblast: a modifier's charge is spent by the spells it changes, never by its proc flags (as 1.12's
  Presence of Mind's).

- **Frost Warding** (11189, Frost): "gives your Frost Ward a $s2% chance to negate the warded damage spell", where
  1.12's reflected Frost spells: a Frost damage spell at a player under Frost Ward is absorbed whole at its dummy
  effect's chance (10%, 20%), shown as an absorb, and no longer reflected (`ClassRules.wardedMiss`).

The rogue's, so far:
- **Hack and Slash** (13960, Combat; on 1.12's Sword Specialization's ids): Weaponmaster's way by the rogue's
  weapons. A dagger or a fist weapon has its first effect's crit (1% to 5%), a mace ignores its second's share of
  armor (3% to 15%), an axe or a sword has its third's chance of an extra attack (1.12's 16459). The patch opens
  1.12's sword-only weapon and 1% proc chance (`SERVER_FIELDS`), and `worlddb.py` keeps its dummies, where it had put
  back 1.12's extra attack proc in the first slot (`RULE_DUMMIES`).
- **Shank** (Forever's 1329283, a trainer's at 24 and 44) works from its data: its off-hand blow is 1.12's
  `SPELL_ATTR_EX3_REQ_OFFHAND`, its "cannot Miss" `SPELL_ATTR_EX3_IGNORE_HIT_RESULT`, both of which the server
  reads. **Venom** (1329328) casts its buff (1310703: poison damage and chance) at a Shank that landed
  (`venomBuffAt`; the patch gives the talent the proc flag of a melee ability's hit, `SERVER_FIELDS`). **Boot
  Knife** (1329286) procs at a Shank alone, at its first effect's 20% to 100% (`bootKnifeProcs`): its spell adds 2
  combo points and takes 10 energy off the next finisher.
- **Death Mark** (1316709, 1325756 to 1325758): its one tick deals what its rogue's blows on the target stored while
  it lasted (`deathMarkStores`, from `dealDamage` and the periodic ticks): 12% of each a combo point (its description
  variables' `$ratio`, which are not in the patch: wago.tools' SpellDescriptionVariables 1021), Garrote's and
  Rupture's twice, to a cap by its rank's tooltip formula (`deathMarkValues`; `$apm`, which no table defines, taken
  as 1). Coup de Grace (14162) raises the rate and the cap by its second effect.
- **Quick Getaway** (1310728, Subtlety): one more Sap target per its first effect (`sapTargets`), and its speed
  (34564, by its second effect's value) at a Sap that landed (`quickGetawayProcs`; the proc flag from
  `SERVER_FIELDS`). 1.12's own "Only 1 target may be sapped at a time" was not kept either: a second Sap now ends the
  first (`singleTargetLanded`, which held one target of 2.x's marked spells). Forever's Sap "Does not break Stealth"
  by its data (`AttributesEx` 0x20, which the server reads).
- **Improved Expose Armor** (14168): "refunds $m2 Combo Points when cast with $m3 Combo Points": its proc (aura
  231) refunds only at an Expose Armor that landed with 5 points spent (`exposeArmorRefunds`), after the finisher has
  spent its own (held, as Ruthlessness's point is).
- **Improved Poisons** (14113, Assassination): "a $m2% chance to not consume a charge": a poison's application keeps
  its charge on a roll under the second effect (`keepsPoisonCharge`). Poisons' charges are 1.12's too, which the
  server had not spent: each poison's spell names them in its tooltip ("115 charges"; Forever's "$m2 charges", its
  own: Instant 250, Deadly 240, Mind-numbing 225), read from Spell.dbc at load (`ClientData.enchantCharges`). Each
  application spends one, and the last empties the weapon's slot.

The other classes' numbers, so far, from their rank's own data (`worlddb.py`):
- **Flurry** (16256, the shaman's Enhancement): its buffs (1.12's 16257, 16277 to 16280) take its ranks' 6% to 30%.
- **Inspiration** (14892, Holy) and **Ancestral Healing** (16176, Restoration): their armor buffs take 8%, 17%, 25%.
- **Entrapment** (19184, Survival): its ranks root for 1 to 5 sec (1.12's all 5): ranks 1 to 4 trigger `patch.py`'s
  copies of 1.12's root (19185) for 1, 2, 3 and 4 sec (`CLONES`, `TRIGGER_CLONES`), rank 5 19185 itself.

Where `worlddb.py` puts 1.12's proc back for a dummy, the proc chance is Forever's, and Forever often moved the
chance into an effect with a ProcChance of 100: Setup's combo point, Blood Frenzy's rage and Reckoning's extra
attack came every time, and Improved Starfire stunned twice (1.12's proc put back beside its own). Their chances are
now their effects' (`CHANCE_FROM_EFFECT`), and Improved Starfire keeps Forever's effects (`RULE_DUMMIES`). Still
1.12's in what triggers them, against Forever's tooltips: Fire Power, Shatter, Enrage, Reckoning's crits, Blood
Craze, Blessed Recovery, Improved Shadow Bolt, Nightfall, Soul Siphon, Thick Hide, Overgrowth, Illumination,
Inspiration, Elemental Devastation, Vindication, Pyroclasm; each class's rules take them in turn.

Where Forever's server code holds a number 1.12's kept effect has its own (`worlddb.py`'s `forever_numbers`):
Relentless Strikes' 5 ranks restore energy at their "$m1% chance per Combo Point" (4% to 20%), where each had 1.12's
20%; Remorseless Attacks' buff gives rank 1's 20% (Forever's one buff, 14143, takes the talent's amount; its data
says 40), and rank 2's (1.12's 14149, 40%) takes 14143's mask, Mutilate's crit too (`patch.py`'s `MASK_STAND_INS`).

The talents with no proc row of 1.12's (Missile Barrage, Fingers of Frost, Heating Up) see a cast's end as a proc
too; their rules take a hit that landed alone, so each rolls once a cast.

Combo points: 1.12 keeps them on the enemy, and its add-combo-points effect (80) aims at it; Forever's aims at
the caster (its points are the player's), which the 1.12 server adds none to. The patch had carried that target into
1.12's own spells, so on a Forever realm Sinister Strike, Backstab, Gouge, Claw and Rake gave no combo points (83
effects). An add-combo-points effect at the caster is now aimed at the enemy (`spells.convert`), Forever's own
(Boot Knife's, Improved Expose Armor's refund) too.

Group buffs: Forever's Battle Shout, Arcane Brilliance, Gift of the Wild and the Prayers aim at target 56
(`TARGET_UNIT_CASTER_AREA_RAID`, the raid around the caster), not 1.12's party (20, 37), which the server took as no
area at all: they reached their caster alone. Target 56 as an effect's first is now the whole raid within its radius
(`SpellTargeting.areaTargets`), which 3.3.5a's own Battle Shout, Commanding Shout, Bloodlust and Gift of the Wild
needed too.

Aura 271, more damage taken from the aura's caster by the spells of its class mask, is 3.3.5a's
`SPELL_AURA_MOD_DAMAGE_FROM_CASTER`: the server now reads it on 1.12 too (none of 1.12's own spells have it), so
Forever's Hemorrhage (Rupture and Garrote) and Stormstrike have it as well. It counts by its stacks, which fixed
3.3.5a's Shadow Embrace and Razorice, which had counted one stack.

## The realm's world rules

These come from Blizzard's posts and hotfixes, not the client patch. `spells/foreverworld.d` and
`character/transmog.d` hold them.

- **World buffs in raids.** Entering a raid takes off 13 world buffs: Rallying Cry of the Dragonslayer, Warchief's
  Blessing, Songflower Serenade, Dire Maul's three, and Sayge's eight fortunes. Spirit of Zandalar stays
  (`raidTakenWorldBuffs`).
- **The Wildhammer Clan.** Dwarves can't declare war on it, the same as the other races in 1.12's data
  (`foreverForcesPeace`).
- **Class mounts.** Felsteed and Warhorse teach Apprentice Riding. Dreadsteed and Charger teach Journeyman Riding as
  well. A character who already has the mount learns it on mounting (`ridingWithMount`).
- **Transmogrification.**
  - **What Blizzard specifies:** the same armor or weapon type only; no high-level looks before 60; looks collected
    on loot (Poor and Common items) or when an item binds; collections account-wide, except on Hardcore, where each
    character has its own; the transmogrifier can switch it off.
  - **Our choices where Blizzard is silent:** two transmogrifiers of our own (`tools/world/own_npcs.py`), in
    Stormwind's and Orgrimmar's banks, and no price.
  - **Other realms:** transmog works on all three clients. Any realm can turn it on with the `transmog` setting;
    a Forever realm has it without.
  - **How it works:** 1.12 has no transmog window, so the gossip menu lists the worn items and then the looks
    collected for one (up to 30). Others see the look; the item's tooltip doesn't change.
  - **Not built:** a dungeon's Bind-on-Pickup Uncommon or Rare drop collected by every eligible looter. Only the
    one who takes it collects it.

- **Legacy Challenges.** These follow Blizzard's Legacy System post (news.blizzard.com/en-us/article/24307383).
  `.legacy` lists your Legacy Points and each challenge, and a system message announces each one you complete.
  - **Built:** 59 of the 65 challenges. Classes (27), Tradeskills (18), PvP ranks (5), and Exalted with 1.12's three
    battleground factions (3). Exploring the whole world map on one character, and the Lord Valthalak questline (2).
    The final boss of every dungeon in each of three level brackets (3), and Onyxia (1).
  - **Account-wide:** challenges count for the whole account. One earned on Hardcore counts everywhere; one earned
    elsewhere doesn't count on Hardcore. PvP challenges can't be earned on Hardcore.
  - **Our choices where Blizzard is silent:**
    - The dungeons in each bracket and their final bosses (`character/legacy.d`'s `brackets`). Each Scarlet
      Monastery and Dire Maul wing counts as its own dungeon, and either Stratholme side counts.
    - A boss kill counts for the account.
    - Characters made before the Legacy System are credited at their next login.
  - **Not built:**
    - A fourth battleground faction.
    - The Field of Honor quests.
    - Hyjal Summit and the Barrow Deeps, which 1.12 doesn't have.
    - The perks, because Blizzard published no numbers for them.

- **Group Finder.** Forever has Classic Era's Group Finder: players list themselves for an activity with a comment,
  others of the same faction browse the listings, and it forms no groups and teleports no one. 1.12 has no window
  for it, so a board's gossip menu stands in (`social/groupfinder.d`). The boards are our own NPCs, Merrin Halloway
  in the Stormwind bank and Sarok Callfinder in the Orgrimmar bank (`tools/world/own_npcs.py`).
  - **Listing yourself:** pick a category (Dungeons, Raids, Quests & Zones, PvP), then an activity for your level
    and faction (1.12's `LFGDungeons.dbc`), and type a comment in the box.
  - **Browsing:** pick a category and an activity to see who is listed for it. Picking someone tells them you'd like
    to join, with your name to click and whisper.
  - **Listings:** they're the Looking For Group tool's, kept cluster-wide by the group service. They're removed when
    you log out or take them down.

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
- **Talent ranks.** A trait has one spell, and its ranks stack. Most of Forever's talents give each rank's values
  by a curve (TraitDefinitionEffectPoints and CurvePoint: 672 effects): Weaponmaster's crit is 1% to 5%, where its
  spell says 5, and Master of Defense's chance 50% and 100%, where its spell says 0. Rank k, the first included,
  takes the curve's value at k (`ranked`); another effect of a talent with curves keeps its value (Improved Expose
  Armor's "when cast with 5 Combo Points" had been 10 at rank 2, Improved Ghost Wolf's spell ids doubled, Illumination's
  50% of the cost 250% at rank 5); an effect of a talent without curves takes its value k times. A fraction is rounded:
  the client's values are whole (Gore Drinker's 0.5% of health is 1). A rank keeps Era's rank spell id where Era
  had the talent with the same ranks, so characters' talents keep their meaning. Otherwise it gets a new id above
  Forever's (renumbered below 65536, as above).
- **Server fields.** Some rules Blizzard's server runs in code fit 1.12's fields, and `SERVER_FIELDS` sets them:
  Weaponmaster's proc flags (1.12's Sword Specialization's, so its sword rule can proc), and Master of Defense's
  shield (1.12's Redoubt's equipped shield). Bloodthrill's and Master of Defense's proc chance is their first
  effect's value, each rank's own (`CHANCE_FROM_EFFECT`; their ProcChance is 100).
- **Talent ids.** A talent keeps Era's id where Era had a talent in the same tab, tier and column.

## Not yet done

- **The client.** The patch has not been loaded in a 1.12.1 client yet.
- **Icon textures.** It is not known whether the client draws the 2.4.3 and 3.3.5a icon files. Both are BLP2, which
  1.12 reads.
- **Spell power.** The tick spells carry their own spell power coefficients (`EffectBonusCoefficient`). The 1.12
  server's coefficients come from `coefficients.csv`, so a Forever realm's need their own.
- **Tooltip formulas.** Modern texts use `${...}` formulas, `$@spelldesc` and `$<var>` variables. The 1.12 client
  shows these raw.
- **The server's mechanics.** The modern effects and auras that 1.12 lacks need our own implementations (step 3; the
  list is below).

## Step 3's list: the modern effects and auras the patch's spells use

- **What `patch.py` translates.** Some modern ids are only 1.12's own rules under a new number. Where Forever has
  one of these on an effect, Classic Era had the 1.12 id there, with the same misc value. `spells.py` translates
  them back (`MODERN_EFFECTS`, `MODERN_AURAS`):
  - aura 674 is 1.12's 22, armor (253 effects)
  - aura 319 is 138, melee haste (321)
  - effect 360 is 54, a temporary enchant such as the rogue poisons
  - an energize (30) of power 4, the modern engine's combo points, is 1.12's add combo points (80): on 1.12, power 4
    is a pet's happiness, so Forever's Backstab, Sinister Strike and Claw gave none (`MODERN_EFFECT_MISC`; 63
    effects, the same as 1.12's records of those spells)
  - Forever ids up to 316 that 3.3.5a has with another meaning, which the server would take: 274 is 1.12's 158,
    shield block value (the Block Value enchants: they had lost their block); 270 is 87, damage taken (Kidney
    Shot, Shadow Weaving); 272 is 150, block value percent (Shield Specialization); 268 is 182, armor from
    intellect (Arcane Resilience; its misc the armor's school mask, 1, not the stat, 3). Forever's 280, a share of
    armor ignored (Mace Specialization, Serrated Blades), is 3.3.5a's meaning too, which 1.12's server reads only for
    a Forever realm (`Fighter.armorIgnoredPercent`, by the main hand's weapon). 290, all crit chance, is 3.3.5a's,
    which every version's server reads.
  - Forever's 232, a mechanic's duration (Iron Will's stuns and fears, Unyielding Faith), was read on 2.4.3 and
    3.3.5a only; 1.12's spells have none, so the server now reads it on every version
    (`auraapplication.mechanicDuration`).
  - the target pair 132/31 is 1.12's party around the caster, 20 (Prayer of Healing); 153 is a raid's class, 61
    (the Greater Blessings); 87/16 is the enemies in the area at the destination, 28 (`MODERN_TARGETS`)
- **What it cannot translate.** The rest are new mechanics. Blizzard, for one, is now a dummy, an area trigger (179)
  and an aura. `patch.py` writes them to `unknown-mechanics.md`: effect and aura ids the server has no meaning for
  (`dmangos.world.spells.ids`), counted over the changed and new spells' effect slots. The server skips those
  effects (`doneBy` in `dmangos.world.spells.effects`), so the spells that use them do part of their work or none.

The 2026-12-11 list (the ground areas above are left in it: the client still has them as area triggers):

| id | uses | spells |
|---|---|---|
| effect 179 | 33 | Blizzard (10), Volley (1510), Flare (1543) |
| aura 332 | 17 | Improved Ghost Wolf (16262), Improved Ghost Wolf (16262), Improved Ghost Wolf (16287) |
| aura 466 | 9 | Bear Form (Passive) (1178), Dire Bear Form (Passive) (9635), Toughness (12299) |
| aura 598 | 8 | Mental Dexterity (415140), Careful Aim (1223984), Mental Dexterity (1335432) |
| effect 329 | 5 | Revive (437138), Revive (1237948), Revive (1237949) |
| aura 580 | 5 | Careful Aim (1223984), Careful Aim (1335485), Careful Aim (1335486) |
| aura 342 | 3 | Cold Eye (1139), Minor Haste (13928), Rage of the Farseer (425336) |
| effect 203 | 2 | Spirit Bond (24529), Spirit Bond (1310725) |
| effect 252 | 2 | Shadowstrike (399985), Teleport: Dalaran (1297659) |
| aura 668 | 1 | Defensive Stance (71) |
| aura 299 | 1 | Draught of Tongues (2336) |
| aura 406 | 1 | Hanging Thread (17330) |
| aura 418 | 1 | Distilled Wisdom (17627) |
| aura 317 | 1 | Blood Fury (20572) |
| aura 588 | 1 | Pain Suppression (402004) |
| aura 310 | 1 | Avoidance (427743) |
| aura 560 | 1 | Overpower (1282733) |
| aura 428 | 1 | Spirit of the Spectral Wolf Pack (1323902) |
| aura 528 | 1 | Shieldsworn (1328551) |
