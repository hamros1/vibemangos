# 3.3.5a class spells: behaviour against their tooltips (audit 2026-12-10)

**Scope.** Every class spell of 3.3.5a (build 12340) that needs a rule from the server, checked against what the
server does:
- **How they were found:** 5,675 spells from the class skill lines (SkillLineAbility) and Talent.dbc, plus one level
  of triggered spells. Of these, 1,418 rows have a dummy (3) or script (77) effect, a dummy (4) or periodic-dummy
  (226) aura, or an effect or aura number the engine never handles.
- **How they were judged:** each spell against its own Spell.dbc tooltip and aura text, and its values. Patch notes
  came next where a tooltip gave no number. The decomp and TrinityCore were used only as a last resort, and each place
  that does says so.
- **Method:** a script first matched the client data against the engine's effect and aura handlers. Five read-only
  passes then checked the spells, two classes each.
- **What it rests on:** every finding comes from reading the code. None was seen in a game. Four headline findings
  were re-checked by hand (Mind Flay, Slam, Conflagrate's flag, Earth Shield's ranks).
- **Not counted:** the extraction also picks up mounts, professions and another class's spells through shared skill
  lines. These were skipped.

Paths are relative to `source/dmangos/world`.

## Status

The owner asked for all of these to be fixed (2026-12-10). Fixed so far:

- **C1** (attack power): 3.3.5a takes an effect's amount from its own tooltip's formula, where that formula has
  the attack power in it (`spells/tooltipformula.d`). This covers 253 effects: shots, stings, poisons, finishing
  moves by combo point, judgements, diseases, Rend, Concussion Blow, Shockwave and others. The 2.4.3 attack-power
  rules no longer apply in 3.3.5a. Ferocious Bite now spends at most 30 extra energy, at $f1 + AP/410 a point.
- **C2** (level-80 ranks):
  - Rows added, each checked against Spell.dbc (same name and rank) and the item data: Holy Shock 6-7, Holy Nova
    8-9, Lightning Shield 10-11, Earth Shield 4-5, and the Demonic and Fel Healthstones with their Improved
    Healthstone variants.
  - Execute is now a 3.3.5a rule for all nine ranks: $m1 + AP×0.2, plus at most 30 extra rage at F1 a tenth.
    Sudden Death keeps its $s2 rage.
  - Life Tap is now a 3.3.5a rule for all eight ranks: $m1 + Spirit×1.5 health into ($m1 + spell power×0.5)×mult
    mana, where mult is Improved Life Tap's.
  - The old Execute scripts are 2.4.3-only.
- **C4/C5** (periodic effects):
  - Aura 227 (Mind Flay) keeps its period.
  - Spells with "start periodic at apply" (AttributesEx5 0x200: Penance, Explosive Shot, Killing Spree) tick at
    once, haste included.
  - Periodic dummies that now tick (`auras.ticksAsDummy`, `ClassRules.periodicDummyTick`):
    - Explosive Shot: its blast for the formula's amount.
    - Frenzied Regeneration: up to 10 rage a second into health.
    - Hysteria: its health cost.
    - Chains of Ice: its slow thaws.
    - Killing Spree: a random enemy within 10 yards each tick, and its damage buff.
  - Astral Shift, Mirror Image and Prey on the Weak are left for the talent batches.
- **C6** (family flags):
  - `isSeal` knows 3.3.5a's seals, not their damage over time or strikes.
  - Conflagrate uses 3.3.5a's flag and takes Immolate or Shadowflame. It deals $s2% of the burn's whole damage at
    once and $s3% over its duration. Glyph of Conflagrate leaves the burn in place.
- **C7** (percent absorbs, `spells/percentshields.d`):
  - Anti-Magic Shell: 75% of spell damage, up to 50% of health, with a fifth of what it took back as runic power.
  - Anti-Magic Zone: 75%, up to 10,000.
  - Will of the Necropolis: the whole hit's share below 35%.
  - Ardent Defender: the part of the hit below 35%. A killing blow is taken whole and the paladin healed by
    defense, once every 2 minutes.
  - The runic power amount and the defense scaling are TrinityCore 3.3.5's facts; the tooltips give neither.
- **C8** (procs, `spells/wotlkprocs.d`):
  - Killing Machine: 1-5 procs a minute by rank.
  - Lock and Load: $s1% on Freezing Trap, Freezing Arrow or Frost Trap, $s2% on Immolation Trap, Explosive Trap
    or Black Arrow ticks, with a 22-second cooldown.
  - Blade Barrier: only while both Blood Runes are on cooldown.
  - Entrapment: Frost Trap only (its 3.3.5a tooltip).
  - Immolation Trap's 3.3.5a effect (flag 0x20000 in its third word) and Freezing Trap now count as traps going off.
- **C9** (effects):
  - Enemy area auras (`spells/enemyareas.d`): Totem of Wrath's debuff and the bosses' auras of that kind, renewed
    every second on enemies in range.
  - Titan's Grip: two-handed axes, maces and swords in either hand. The 10% damage penalty comes with the talent
    batch.
  - Feral Charge - Cat: leaps behind its target.
  - Call of the Elements, Ancestors and Spirits: cast the known totems on their four totem-bar buttons, paying the
    mana for all of them first.
- **C3** (2.4.3 rules missing from 3.3.5a). The 3.3.5a-only rules live in `spells/wotlkclassrules.d`:
  - Now shared with 2.4.3, with 3.3.5a's new ranks where it has them: Shiv, Improved Sprint, Spiritual Attunement,
    Shadow Word: Death's backlash, Improved Drain Soul, Quick Recovery.
  - Lightning Overload: its 3.3.5a ranks, at the talent's proc chance.
  - Envenom: ($m1-1) + AP×0.09 a dose. Steady Shot: the ammo's damage too; its RAP share comes from C1's formula.
  - Soul Leech: 3.3.5a's flags (Conflagrate moved, Chaos Bolt added). Improved Soul Leech: $s1% mana to the
    warlock and its demon, with a $s2% chance of Replenishment.
  - Replenishment (57669): the 10 members of the group here with the least of their mana, 1% of maximum mana every
    5 seconds. It comes from Judgements of the Wise, Vampiric Touch (on Mind Blast damage) and Improved Soul Leech.
  - Judgements of the Wise: on a damaging judgement, Replenishment and $31930s1% of base mana.
  - Vampiric Touch dispelled: 8 ticks' damage to its target (64085).
  - Improved Leader of the Pack: on a crit, $s1% of health to the holder, once in 6 seconds. The druid also gets
    $s2% of its mana.
  - Seals of Vengeance and Corruption: every attack applies their damage over time ((0.013×SPH + 0.025×AP) a tick),
    plus the weapon strike at 5 stacks. Seals of Blood and the Martyr: their strike and its health cost.
  - Kill Command: three charges of 58914 on the pet. Each special attack gains 20% a charge and spends one.
- **C10**: the rows carry 2.4.3 ids.
  - Shatter: 3.3.5a's 17/34/50% for its three ranks.
  - Fire Ward and Frost Ward reflect by Molten Shields' $s1%. Frost Warding no longer reflects.
  - Soul Leech, Unstable Affliction, Blizzard and Kill Command are covered by C3 and the existing rules.
  - Corruption and Sentry Totem have no 3.3.5a rule; they are left for the talent batches.
- **C11** (no spell power): the zeros are Blizzard's own. WotLK Classic's client data (3.4.0) has them too, so
  their server gave these by script. 3.3.5a now gives them the shares players measured in 3.x (WoWWiki's and
  Elitist Jerks' tables). TrinityCore 3.3.5's data agrees, as a check only. Used only where Spell.dbc has 0
  (`casting.scriptedCoefficient`):
  - Over time, a tick's share: Corruption 0.2, Shadow Word: Pain 0.1829, Immolate's burn 0.13.
  - Direct: Haunt 0.4793, Prayer of Mending's heal 0.8068.
  - Shields: Power Word: Shield 0.8068, Ice Barrier and Mana Shield 0.8053, Fire Ward and Frost Ward 0.1, Shadow
    Ward 0.3.
  - No shield took spell power before, in any version. 3.3.5a's do now (`auraCast`): healing power for the
    priest's and paladin's, the school's spell power for the others. Sacred Shield gets Spell.dbc's 0.429 (TrinityCore
    has 0.75; the client's data comes first).
  - 2.4.3's shields still take no spell power. Blizzard's TBC Anniversary data has 0 for them as well. This is a
    separate 2.4.3 finding.
- **Broken core abilities**, first batch (`spells/wotlkclassrules.d` unless named):
  - Warrior: Slam strikes (50782 for the rank's amount). Shattering Throw removes Divine Shield, Ice Block and
    Hand of Protection (mechanic 29), then lands. Vigilance gives 3% less damage taken and a tenth of the holder's
    threat to the warrior, and the holder being struck readies Taunt.
  - Paladin:
    - Judgements of Light, Wisdom and Justice keep the seal and apply their debuff, one per paladin. The seal's own
      strike follows its tooltip.
    - The Light and Wisdom debuffs heal 2% of health or give 2% of base mana, 15 times a minute by the attacker's
      swing.
    - Seal of Righteousness strikes for $MWS×(0.022 AP + 0.044 SPH).
    - Blessing of Sanctuary: 3% less damage taken and +10% Strength and Stamina (`tooltipeffects`), and 2% mana on a
      block, parry or dodge.
    - Sacred Shield's absorb, once in 6 seconds, by the paladin. Beacon of Light copies the paladin's heals.
    - The 2.4.3 Blessing of Light rule no longer reads Sanctuary.
  - Hunter: Readiness (both versions; 3.3.5a keeps Bestial Wrath cooling). Master's Call frees the pet and its
    target. Call Stabled Pet opens the stable anywhere (aura 292).
  - Rogue: Shadow Dance lets its openers ignore stealth (aura 275). Hunger for Blood needs a bleed. Honor Among
    Thieves gives a combo point at the talent's chance, once a second.
  - Priest: Vampiric Embrace heals the priest and party from single-target shadow damage. Divine Aegis. Grace's
    healing bonus (aura 283). Rapture's mana when Power Word: Shield breaks or is dispelled, once in 12 seconds.
  - Shaman: Fire Nova by the fire totem. Hex, and any aura 60, both pacifies and silences. Tidal Force's three
    stacks, one spent per critical heal.
  - Mage: Summon Water Elemental (permanent under its glyph). Fingers of Frost: the proc on chill effects, and two
    spells treated as against a frozen target (Shatter's crit, Ice Lance's triple damage). Arcane Potency.
    Incanter's Absorption.
- **Broken core abilities**, second batch:
  - Druid:
    - Savage Roar's 62071, for as long as the finisher's points give.
    - Survival Instincts' health, lost when it ends.
    - Starfall: two stars a second at random enemies within its reach. Ten seconds, "Maximum 20 stars"; the two a
      second is our reading of the 20.
    - Eclipse: Solar after a Starfire crit at the talent's chance, Lunar after a Wrath crit at 0.6 of it. Each has
      its own 30 seconds, and neither comes while the other lasts.
    - Living Seed: planted by the four heals' crits, and blooms at the next blow to its holder.
    - Tree of Life: 34123's own 6% and 5420's mana cost, instead of 2.4.3's Spirit formula.
  - Warlock:
    - Metamorphosis' passives in form 22: 54817, and 54879's crit reduction. 54879's aura 275 lets the warlock's
      spells be cast in the form.
    - Demonic Circle: Teleport goes to the circle, and fails without one. No range limit, since the tooltips name
      none.
    - Demonic Pact: the pet's 53646. Its crit gives the party 48090 for the talent's percent of the warlock's fire
      or shadow power, once in 20 seconds.
    - Demonic Empowerment: each demon's own.
  - Death knight:
    - Mark of Blood: each blow of the marked heals its victim 4% of its maximum health. Up to 20 blows; the heal
      needs the death knight on the map.
    - Threat of Thassarian: each strike's off-hand twin of the same rank, at the talent's chance.
    - Frost Presence's 61261 (Stamina).
    - Blood Presence's 63611: heals 4% of the damage dealt, only against targets that give experience or honor.
    - Crypt Fever and Ebon Plague: renewed on the target at each tick of the death knight's diseases (from the first
      tick, not the landing). Aura 284 adds its percent to disease damage taken; Ebon Plague's dummy adds the magic
      share (`tooltipeffects`).
  - Left: Raise Ally, which needs a player to control a ghoul. No such control exists here.
- **Unhandled auras**, first batch. 60, 275, 283, 284 and 292 came with the abilities above.
  - **262:** spells in its class mask skip their caster and target aura-state checks. Sudden Death's Execute and
    Taste for Blood's Overpower each spend its one charge. With misc 1 (Juggernaut, Warbringer) Charge also works in
    combat.
  - **263:** no class spell outside its class mask (Bladestorm, Killing Spree). Items and potions still work.
  - **290:** adds its percent to melee, ranged and spell crit (Combat Expertise).
  - **50:** multiplies the whole critical heal (Touched by the Light).
  - **253:** chance to block twice the amount (Critical Block).
  - **195:** spells in its class mask ignore absorbs (Chaos Bolt). Remote area hits aren't covered, but Chaos Bolt
    isn't an area spell.
  - **274:** shots in its class mask use no ammunition (Lock and Load, Wild Quiver).
  - **256:** spells in its class mask need no reagents (Decimation's Soul Fire).
  - **245 / 246:** harmful auras of the matching dispel type are shorter on the holder (Mage Armor, Master
    Poisoner, Pure of Heart).
    - Fixed alongside: the shortened duration used to be thrown away when diminishing returns applied.
  - **267:** harmful auras of its schools don't land (Anti-Magic Shell).
  - **178:** debuffs of its dispel type are resisted at its chance (Sacred Cleansing).
  - **229:** less damage taken from area spells (Feint), from players' and creatures' area spells alike.
  - **287:** chance to deflect magic spells (Deterrence).
  - **254 / 278:** disarm the off hand (with the shield) or the ranged weapon (Dismantle, Disarm, Psychic Horror).
    The weapon drops out of the stats, off-hand swings stop, and spells needing it fail. The client's
    `UNIT_FIELD_FLAGS_2` disarm bits aren't sent yet.
  - **Left:** 75 (cosmetic language), 272 (Maelstrom's swing reset; minor), 279 (Mirror Image's look), 310 (pets'
    area damage; done since, Avoidance), and 271 as a charge (Stormstrike; done since, with the shaman talents).
- **Talents ("Wrong" lists)**, warrior, paladin and hunter. Items fixed by the causes and batches above aren't
  repeated here.
  - Warrior:
    - Charge gives its dummy's rage.
    - Bloodthirst heals 1% of maximum health per hit, instead of its proc's flat 30.
    - Deep Wounds: 16/32/48%.
    - Damage Shield: the block value's share at the attacker (59653).
    - Gag Order silences from Shield Bash and Heroic Throw.
    - Unrelenting Assault: Overpower on a casting player.
    - Improved Spell Reflection's party reflect (done since): 59725's aura on the $s2 closest party members within
      20 yards.
  - Paladin:
    - Heart of the Crusader's debuff on judging.
    - Righteous Vengeance: 61840 for its share of a crit, split over its ticks.
    - Sheath of Light: 54203 for its share of a critical heal.
    - Divine Storm heals the three most hurt within 30 yards for 25% of its damage, split between them.
    - Divine Purpose: Hand of Freedom's chance to break stuns.
    - Judgement of Command no longer halves 3.3.5a's strike (2.4.3's rule).
    - Ardent Defender is the C7 percent shield.
    - Sanctified Wrath (done since): 57318 at $s3 while Avenging Wrath lasts; 194 passes that share of the victim's
      absorbs, 269 bypasses that share of its damage reductions (the attacker's `reductionIgnored`).
  - Hunter:
    - Misdirection and Tricks of the Trade: the first damaging attack starts the follow-up (35079 for 4 s, 59628 for
      6 s, plus 57933's +15% on the ally) and ends the original.
    - Pet auras by tooltip (`talentPetAuras`): Ferocious Inspiration, Kindred Spirits, Invigoration (its mana at the
      pet's critical special attack).
    - Hunting Party gives Replenishment.
    - Chimera Shot refreshes the hunter's sting, with Serpent's 40% and Scorpid's disarm (once a minute).
    - Done since: Chimera Shot at a Viper Sting restores 60% of a full sting's drain (53358); Animal Handler's
      68361 on the pet at the rank's $s2; Improved Mend Pet's cleanse (3.3.5a's are dummies of misc 4086, not
      override scripts); Rapid Recuperation's 56654 and 58882 with Rapid Killing, their ticks' mana by share.
    - Black Arrow's +6% was the caster's own already: `fromCasterFactor` counts only the hunter's 271.
- **Talents ("Wrong" lists)**, rogue, priest and mage (first part).
  - Rogue:
    - Cut to the Chase refreshes Slice and Dice to its 5-point duration.
    - Deadly Brew applies Crippling Poison.
    - Prey on the Weak: 58670 while the target's health share is below the rogue's, checked by the talent's
      2-second dummy tick.
    - Overkill: 58427 while stealthed, and 20 s after.
    - Preparation resets 3.3.5a's five abilities (without Premeditation), and with its glyph Blade Flurry, Dismantle
      and Kick too.
    - Already right since C3: Eviscerate's range and Rupture's attack power, from the tooltip formulas.
    - Master Poisoner (done since): its debuff 45176 is in no 3.3.5a Spell.dbc, so a rogue's poison on the target
      adds the rank's $s1 to anyone's spell and ability crit there (`masterPoisoned`). Left: plain swings.
  - Priest:
    - Empowered Renew and Improved Devouring Plague: their share of the total at once (63544, 63675).
    - Improved Mind Blast's Mind Trauma in Shadowform.
    - Test of Faith on direct heals at or below 50% health; on a player's heal-over-time ticks too (done since).
    - Improved Flash Heal's crit at or below 50% health.
    - Pain and Suffering refreshes Shadow Word: Pain.
  - Mage:
    - Shatter was already 17/34/50 (C3).
    - Torment the Weak against slowed targets (aura 33).
    - Burnout's extra mana on the crit of a spell with a direct effect.
    - Left: Shattered Barrier (no hook where Ice Barrier breaks), Fiery Payback. Both done since: see "mage
      leftovers" under Status.
- **Talents ("Wrong" lists)**, shaman.
  - Stormstrike's charges: each of the shaman's Nature hits it raises spends one, and the last ends it (any aura
    271 with charges: `UnitRef.spendFromCasterCharges`). A Forever realm's Stormstrike spends them the same way.
  - Ancestral Awakening: 52752 for its share of a critical Healing Wave, Lesser Healing Wave or Riptide, at the
    group or raid member within 40 yards with the lowest health share.
  - Improved Water Shield: the shield's orb at its chance on a critical heal (Healing Wave and Riptide whole,
    Lesser Healing Wave 0.6 of it, Chain Heal 0.3). No orb is spent.
  - Static Shock: a Lightning Shield orb at the target at its chance on a melee hit or ability, spending a charge.
  - Lava Lash: +$s2% with a Flametongue Weapon on the off hand.
  - Earthliving Weapon procs at 20% (each enchantment's amount; the passive's data says 100), plus Blessing of the
    Eternals' $s2% on a target at or under 35% health.
  - Healing Stream Totem heals: its 3.3.5a tick (52041) is a dummy that nothing handled, so the totem never
    healed. It now casts 52042 for the tick's amount, plus Restorative Totems' $s2%
    (`spells/wotlktotems.d`). The heal doesn't take the shaman's spell power yet.
  - 3.3.5a's own totem ranks stood without their auras: the world database had no spells for 34 totems
    (Healing Stream VII to IX, Searing VIII to X, Magma VI and VII, Mana Spring VI to VIII, Totem of Wrath II to IV,
    and more). They now come from TrinityCore's `creature_template_spell` (`import-trinity.py`'s `totem_spells`).
  - Storm, Earth and Fire: 64695 at its chance as an Earthbind Totem stands. Earthen Power: 59566 at its chance at
    each pulse.
  - Frozen Power: 63685 at its chance from Frost Shock at 15 yards or more ($63685s1).
  - Lava Flows: 64694 (rank 2: 65263, rank 3: 65264) when the shaman's Flame Shock is dispelled.
  - Left: Sentry Totem's sight (no remote view of a totem).
- **Talents ("Wrong" lists)**, warlock.
  - Drain Mana and Viper Sting take $m1% of the target's maximum mana a tick, at most twice that share of the
    caster's.
  - Decimation procs only at a target at or below $s2% health. Its Soul Fire was already shard-free (256).
  - Demonic Knowledge: its share of the demon's Stamina plus Intellect, not 35696's flat 12, as on 2.4.3.
  - Haunt: 48210 heals the warlock for $s2% of Haunt's damage when it ends or is dispelled.
  - Siphon Life: 63106 for its share of each Corruption hit. Fel Synergy: 54181 at the pet for its share of the
    warlock's spell damage, at its chance.
  - Everlasting Affliction: Drain Life, Drain Soul, Shadow Bolt and Haunt only; its 47422 refreshes Corruption.
  - Fire and Brimstone: Incinerate and Chaos Bolt +$s1% at a target with the warlock's Immolate.
  - Improved Fear: Nightmare (60946, 60947) when Fear ends.
  - Soul Siphon counts for Drain Soul too. Soul Link takes an enslaved demon, as on 2.4.3.
  - Already right: Chaos Bolt ignores absorbs (195); Improved Drain Soul (C3).
  - Avoidance (310, done after): a pet's area damage from creatures by its amount, beside 229.
  - Left: Improved Demonic Tactics (the pet's crit isn't the owner's share).
- **Talents ("Wrong" lists)**, druid (first part).
  - Furor: in Cat Form the druid keeps up to $s1 energy, instead of 2.4.3's 40-energy roll. Bear Form's rage roll
    stays.
  - Lifebloom blooms by its stacks, and the druid gets back half the spell's cost a stack (64372).
  - Wild Growth: the whole party or raid within its reach, at most $s3 (5): its target, then the lowest health
    shares. Its ticks decline by the Forever realm's formula (TrinityCore's estimate; the tooltip gives no
    numbers).
  - Nourish: +20% with the druid's Rejuvenation, Regrowth, Lifebloom or Wild Growth on the target.
  - Already right since C1: Ferocious Bite.
- **Talents ("Wrong" lists)**, druid (second part).
  - Master Shapeshifter: 48418, 48420, 48421, 48422 for $s1 in Bear, Cat, Moonkin and Tree of Life Form, gone
    with the form.
  - Survival of the Fittest: 62069 for $s3% armor from items in Bear and Dire Bear Form.
  - King of the Jungle: 51185 for $s1% damage while Enrage lasts; 51178 for $s2 energy with Tiger's Fury.
  - Rend and Tear: Maul and Shred +$s1% on a bleeding target, Ferocious Bite's crit +$s2% there.
  - Improved Faerie Fire: +$s1% crit for damage spells on a target with Faerie Fire.
  - Improved Insect Swarm: Wrath +$s1% at the druid's Insect Swarm, Starfire's crit +$s2% at its Moonfire.
  - Revitalize: a Rejuvenation or Wild Growth tick gives its holder energy, rage, mana ($48542s1%) or runic power at
    the talent's chance.
  - Predatory Strikes and Heart of the Wild's form parts (done after): their helper spells (24868, 24899, 24900) are
    in no 3.3.5a Spell.dbc, so the stats take them: $s1% of the level and $s2% of the weapon's feral and own attack
    power in Cat, Bear and Dire Bear Form; Heart of the Wild's $s2% stamina in bear, attack power in cat.
  - Improved Moonkin Form's haste (done after): its rank's 50170, 50171 or 50172, party area auras, while in Moonkin
    Form. Brambles' daze on Barkskin was right already: its $s3 is a chance-of-success modifier on Barkskin's own
    proc of 50411.
  - Left: Brambles on the Treants (no data names how they get 50419),
    Lifebloom's bloom on a dispel from a creature.
- **Talents ("Wrong" lists)**, death knight (first part).
  - Found on the way: no Death Knight could be created or log in, as the playable class mask left out class 6, so its
    create rows, skills and level stats were dropped at load. The mask has it on 3.3.5a now.
  - Annihilation: Obliterate keeps the diseases at $s1%.
  - Glacier Rot, Merciless Combat, Improved Icy Touch, Tundra Stalker and Rage of Rivendare: their factors at a
    target with the death knight's diseases, below 35%, or for Icy Touch.
  - Necrosis: $s1% of a swing as Shadow (51460). Blood-Caked Blade: 50463 at its proc chance, +12.5% weapon damage
    for each disease.
  - Unholy Blight: Death Coil's victim takes $s1% of its damage over 50536's ticks.
- **Mage leftovers.**
  - Shattered Barrier: an Ice Barrier spent or dispelled casts 55080 at the talent's proc chance.
  - Fiery Payback: its 44440 and 44441 (state 13) are on only below 35% health, checked every tick; its disarm
    procs (64349, 64350) only below 35% health too.
- **Talents ("Wrong" lists)**, death knight (second part).
  - Improved Blood and Frost Presence: 63611's heal and 61261's stamina at the talents' $s1 in the other presences.
  - Sudden Doom: a landed Blood Strike or Heart Strike casts the best known Death Coil at its proc chance.
  - Vendetta (50181, $s1% of maximum health) and Butchery (50163, its runic power) on a kill worth experience or
    honor.
  - Icebound Fortitude: 10 below its $s3, then 0.15 for each point of defense over 400 (TrinityCore's formula; the
    client gives none); its glyph's floor of $58625s1.
  - Strangulate: 32747's interrupt at a creature. Death Grip: 49560's taunt at a creature it pulls.
  - Wandering Plague: a disease tick, at the melee crit chance, deals $s1% of it around the target (50526).
  - Butchery's runic power in combat (done since): its aura 85's amount every 5 seconds, in tenths.
  - Left: Ravenous Dead's ghoul share, Wandering Plague sparing crowd control,
    Blood Boil's diseased bonus (no number in the client), Dancing Rune Weapon and the Gargoyle, the ghoul's
    Explode. (Tundra Stalker's and Rage of Rivendare's masks leave out the diseases: no tick bonus is right.)

## Causes behind many findings

| # | Cause | Effect | Where |
|---|---|---|---|
| C1 | **No attack power in any 3.3.5a spell damage or tick.** `attackPowerTerm` and `tickAttackPower` are compiled out of 3.3.5a, and `bonusCoefficient` reads only the DBC spell-power multiplier. | Every tooltip `$AP` or `$RAP` share is lost. This hits Serpent Sting, Arcane Shot, Kill Shot, Explosive Shot, Volley, Black Arrow, Envenom, Intercept, Revenge, Heroic Throw, Concussion Blow, Shockwave, the Judgements, Exorcism, Hammer of Wrath, Holy Wrath, Avenger's Shield, Seal of Righteousness and Seal of Light, Blood Plague and Frost Fever (under 10% of their damage), and Anti-Magic Zone. | spells/classspells.d:749-750, :1448; spells/casting.d:409-415 |
| C2 | **Rank tables stop at 2.4.3.** | The level-80 ranks do nothing: Execute ranks 8-9, Holy Shock 6-7, Holy Nova 8-9, Lightning Shield 10-11, Earth Shield 4-5, Create Healthstone 7-8, Life Tap 57946. | classspells.d:195-207; tbcclassrules.d:887; warlockrules.d:81-84; `spell_script` rows |
| C3 | **2.4.3 rules compiled out of 3.3.5a with nothing in their place.** | Shiv, Improved Sprint, Kill Command, Lightning Overload, Soul Leech, SW:Death backlash, Vampiric Touch's mana, Judgements of the Wise, Spiritual Attunement, Seal of Vengeance's proc, Improved Leader of the Pack, Improved Drain Soul, Quick Recovery, Steady Shot, Envenom. | `static if (isTbc && !isWotlk)` / `!isWotlk` throughout |
| C4 | **Periodic dummy auras (226) never tick.** Only Death and Decay and 2.4.3's Aspect of the Viper do. | Explosive Shot, Killing Spree, Frenzied Regeneration, Hysteria, Chains of Ice's thaw, Astral Shift, Mirror Image, Prey on the Weak. | auras.d:1212-1216; aurahandlers.d:1613 |
| C5 | **Aura 227 (periodic trigger with a value) gets no period.** Its tick is also aimed at the aura's holder. | Mind Flay deals no damage. | auras.d:1202-1221; aurahandlers.d:1584-1600 |
| C6 | **Family flags moved in 3.3.5a, but rules still test 2.4.3's.** | Conflagrate (now word 1 `0x800000`) never consumes Immolate. `isSeal` misses Seals of Vengeance, Corruption, Light and Wisdom, so Judgement fails with them up. | classspells.d:102, :606-609, :757-762 |
| C7 | **Absorb auras (69) absorb their raw amount as points.** | Anti-Magic Shell absorbs 75 points, then drops. The same goes for Anti-Magic Zone, Will of the Necropolis and Ardent Defender. | combat/unit.d:373-416 |
| C8 | **The 3.3.5a proc table lacks Death Knight rows and most new talents.** These proc at the DBC's chance (often 100), with no rate per minute or cooldown. | Killing Machine, Blade Barrier, Lock and Load. | procs.d:218-224 |
| C9 | **Effects listed as "3.3.5a's not done yet".** | `jumpDest` (Feral Charge – Cat), `titanGrip`, `castButton` (Call of the Elements), `applyAreaAuraEnemy` (Totem of Wrath's debuff). | effects.d:98-108 |
| C10 | **Script names in `spell_script` with no script behind them.** | spell_corruption, spell_unstable_affliction, spell_soul_leech, spell_blizzard, spell_shatter_mage, spell_fire_ward_mage, spell_kill_command, spell_sentry_totem. | content/spells.d has six spell scripts |
| C11 | **Damage over time with no `EffectBonusMultiplier`** (found while fixing: Corruption, Shadow Word: Pain, Immolate's burn are 0 in Spell.dbc; their tooltips give no spell power). 3.3.5a takes spell power only from that column. | These get no spell power at all. | spells/casting.d:409-415 |

## Aura numbers with no handler

| Aura | Needed by |
|---|---|
| 60 (pacify and silence; named, unhandled) | Hex, Dispersion |
| 75 (forced language) | Curse of Tongues, Metamorphosis (cosmetic) |
| 178 (debuff resistance) | Sacred Cleansing |
| 195 (cannot be absorbed) | Chaos Bolt |
| 229 (area damage taken) | Feint, Enveloping Shadows, Predatory Instincts |
| 245 (harmful magic durations) | Mage Armor |
| 246 (curse, disease and poison durations) | Pure of Heart, Master Poisoner |
| 253 (critical block) | Critical Block |
| 254 (off-hand and shield disarm) | Dismantle |
| 256 (no reagent) | Decimation (Soul Fire with no shard) |
| 262 (ignore a caster aura state) | Sudden Death, Taste for Blood, Juggernaut, Warbringer, Fingers of Frost |
| 263 (abilities only) | Bladestorm, Killing Spree |
| 267 (immune to harmful magic auras) | Anti-Magic Shell |
| 272 (ignore melee reset) | Maelstrom Weapon (minor) |
| 274 (no ammo used) | Wild Quiver, Lock and Load |
| 275 (ignore shapeshift or stealth requirement) | Shadow Dance, Warbringer, Metamorphosis |
| 278 (ranged disarm) | Disarm, Dismantle, Psychic Horror, Fiery Payback |
| 279 (Mirror Image setup) | Mirror Image |
| 283 (healing received from the caster) | Grace |
| 284 (disease damage taken) | Crypt Fever, Ebon Plague |
| 287 (deflect spells) | Deterrence |
| 290 (critical chance; outside the enum) | Combat Expertise |
| 292 (open the stable) | Call Stabled Pet |
| 310 (pet's area damage taken; outside the enum) | Avoidance |
| 50 (3.3.5a: critical healing amount; the enum still has 1.12's name) | Touched by the Light |

Aura 271 (damage taken from the caster) is handled by its number, but not as a charge (Stormstrike's four charges).
Black Arrow and Noxious Stings need it as the caster's own.

## By class: broken (the main effect is missing)

Each list is sorted by impact on a player. "Wrong" findings (a number or condition off, a part missing) follow under
each class.

**Warrior.**
- **Broken:**
  - Slam (all ranks; dummy only: no damage)
  - Execute ranks 8-9 (no `spell_script` row)
  - Sudden Death and Taste for Blood (262)
  - Shattering Throw (script effect: no rule)
  - Titan's Grip (C9)
  - Vigilance (no rule: no damage reduction, threat transfer or Taunt reset)
- **Wrong:**
  - Execute ranks 1-7: no $AP×0.2, no 30-rage cap
  - Charge gives no rage (its e1 dummy)
  - Concussion Blow and Shockwave deal about 0 damage (their AP share is a dummy)
  - Bloodthirst's heal: a flat 30, not 1% of maximum health
  - Deep Wounds: 2.4.3's 20/40/60%, not 16/32/48%
  - Warbringer and Juggernaut (262, 275)
  - Damage Shield; Critical Block (253); Gag Order; Improved Spell Reflection; Unrelenting Assault
  - Bladestorm doesn't lock other abilities (263); Disarm doesn't disarm the ranged weapon (278)

**Paladin.**
- **Broken:**
  - Judgements of Justice and Wisdom (script effect: no rule)
  - the Judgement debuffs (never applied; their heals and mana are flat)
  - Seal of Righteousness (3.3.5a's amount is 0, so every hit adds 0)
  - Seals of Vengeance and Corruption (no proc rule; not seals to `isSeal`; missing from the seal `spell_group`)
  - Holy Shock ranks 6-7
  - Blessing of Sanctuary (no rule; its dummy is even read as Blessing of Light's)
  - Sacred Shield
  - Beacon of Light
- **Wrong:**
  - Judgement of Light consumes the seal (2.4.3) and applies no debuff
  - Seals of Light and Wisdom aren't `isSeal`; Seal of Light's heal is about 0 (C1)
  - Ardent Defender: 7-20 absorbed once, no cheat-death
  - Divine Storm's heal; Judgement of Command's stun condition (2.4.3) and AP
  - Judgements of the Wise, Spiritual Attunement (C3)
  - Heart of the Crusader; Righteous Vengeance; Sheath of Light's heal over time; Touched by the Light (aura 50)
  - Combat Expertise (290); Pure of Heart (246); Sanctified Wrath; Divine Purpose; Sacred Cleansing (178)

**Hunter.**
- **Broken:**
  - Explosive Shot (C4: no damage)
  - Steady Shot (3.3.5a skips its rule: $m1 only, no weapon damage)
  - Kill Command (C3)
  - Readiness (no rule)
  - Master's Call
  - Call Stabled Pet (292)
- **Wrong:**
  - Serpent Sting and Volley lack their RAP share (C1)
  - Black Arrow's +6% (271)
  - Chimera Shot: the sting refresh and sting effects are missing
  - Misdirection: redirects for its full 30 s, never 35079's next attack + 4 s
  - Ferocious Inspiration's raid aura is never applied
  - Improved Mend Pet's cleanse (its aura is now a dummy)
  - Lock and Load: procs at 100% with no cooldown; no ammo saving (274)
  - Deterrence doesn't deflect spells (287)
  - Animal Handler; Kindred Spirits; Hunting Party; Invigoration; Rapid Recuperation's Rapid Killing half
  - Focused Fire's crit half; Wild Quiver's ammo

**Rogue.**
- **Broken:**
  - Shiv (C3: the energy is spent and nothing happens)
  - Improved Sprint (C3)
  - Shadow Dance (275: openers still need stealth)
  - Killing Spree (C4, 263)
  - Hunger for Blood
  - Honor Among Thieves (no rule for 52916)
- **Wrong:**
  - Eviscerate adds AP×0.03 per point, not the tooltip's 0.03-0.07 range
  - Rupture's AP per tick (0.01-0.03 against 0.015-0.0375)
  - Envenom (C3: no AP, no dose consumption)
  - Tricks of the Trade: no +15%; redirects for the full 30 s
  - Feint and Enveloping Shadows (229)
  - Cut to the Chase; Prey on the Weak; Deadly Brew; Overkill
  - Master Poisoner: its 45176 is not in 3.3.5a; 246
  - Dismantle (254, 278); Quick Recovery (C3)
  - Preparation's mask also resets Premeditation; its glyph has no rule

**Priest.**
- **Broken:**
  - Mind Flay (C5: no damage)
  - Vampiric Embrace (3.3.5a's self-buff is never read)
  - Shadow Word: Death's backlash (C3)
  - Divine Aegis; Grace (283); Rapture
  - Holy Nova ranks 8-9 heal nothing
- **Wrong:**
  - Penance: 2 bolts not 3 (AttributesEx5 0x200, "start periodic at apply", is read nowhere)
  - Vampiric Touch: no Replenishment, no dispel damage
  - Dispersion: no mana or snare removal; aura 60
  - Divine Hymn and Hymn of Hope reach every friend, not 3
  - Improved Mind Blast, Pain and Suffering, Test of Faith, Improved Flash Heal, Empowered Renew, Improved Devouring
    Plague, Renewed Hope, Borrowed Time's spell power (Power Word: Shield may have no spell power at all: unverified)
  - Shadow Affinity's mana; Improved Shadowform; Body and Soul's cleanse; Psychic Horror's ranged disarm

**Shaman.**
- **Broken:**
  - Earth Shield ranks 4-5 (C2; no spell power on the heal)
  - Lightning Shield ranks 10-11 (C2)
  - Fire Nova (all ranks; the dummy hits `flametongue()` and returns false)
  - Hex doesn't stop attacking or casting (aura 60)
  - Lightning Overload (C3)
  - Call of the Elements, Ancestors and Spirits (C9)
  - Tidal Force; Totem of Wrath's debuff (C9); Astral Shift (C4)
- **Wrong:**
  - Stormstrike's bonus never spends its 4 charges
  - Ancestral Awakening; Improved Water Shield; Static Shock; Lava Lash's Flametongue bonus
  - Restorative Totems; Storm, Earth and Fire's root; Earthen Power; Frozen Power; Lava Flows; Blessing of the Eternals
  - Sentry Totem's sight (C10)

**Mage.**
- **Broken:**
  - Summon Water Elemental (its dummy never casts 70907/70908: no pet)
  - Fingers of Frost (262)
  - Arcane Potency; Incanter's Absorption
- **Wrong:**
  - Shatter: 2.4.3's 10/20/30, not 17/34/50
  - Frost Warding: reflects, not negate-and-return-mana; Fire Ward gets nothing
  - Mage Armor (245); Focus Magic's crit reward
  - Mirror Image's images cast nothing
  - Torment the Weak; Shattered Barrier; Burnout's mana cost; Fiery Payback's ranged disarm
  - The 2.4.3 and 3.3.5a ranks of Blizzard, Arcane Missiles and Rain of Fire show a debuff icon on the target

**Warlock.**
- **Broken:**
  - Conflagrate (C6: doesn't consume Immolate; a flat 60 a tick)
  - Metamorphosis (its form refuses the warlock's own spells; its passives are never applied; 275)
  - Life Tap rank 8 (C2), and every rank's formula (no Spirit term; spell power on the health side)
  - Create Healthstone ranks 7-8 (C2)
  - Demonic Circle
  - Soul Leech (C3); Demonic Pact; Demonic Empowerment
- **Wrong:**
  - Drain Mana drains 3 a tick, not a percent of maximum mana
  - Decimation: no health check; Soul Fire still uses a shard (256)
  - Demonic Knowledge: a flat 12 (its share is 2.4.3-only)
  - Haunt's return heal; Siphon Life; Everlasting Affliction; Fire and Brimstone
  - Chaos Bolt is absorbable (195)
  - Fel Synergy; Improved Demonic Tactics; Improved Fear; Improved Drain Soul (C3)
  - Soul Siphon skips Drain Soul; Soul Link skips enslaved demons
  - Avoidance (310)

**Druid.**
- **Broken:**
  - Frenzied Regeneration (C4)
  - Savage Roar (62071 never cast)
  - Survival Instincts
  - Starfall (50288 never cast)
  - Feral Charge – Cat (C9: no leap)
  - Eclipse; Living Seed
  - Tree of Life's aura is harmful: 2.4.3's formula reads 3.3.5a's "-20% mana" as Spirit-scaled negative healing for the
    party
- **Wrong:**
  - Ferocious Bite: 2.4.3's formula (all energy, 0.03 AP)
  - Rip: 5 points capped at 4
  - Predatory Strikes and Heart of the Wild: their 2.4.3 helper spells are not in 3.3.5a
  - Improved Leader of the Pack (C3)
  - Furor: 2.4.3's 40-energy roll
  - Lifebloom: no mana back; it blooms on dispel only from players
  - Wild Growth isn't capped at 5 and doesn't decline
  - Nourish's +20%
  - King of the Jungle, Rend and Tear, Improved Moonkin Form, Improved Faerie Fire, Improved Insect Swarm, Survival of
    the Fittest's armor, Brambles, Predatory Instincts (229), Master Shapeshifter, Revitalize

**Death Knight** (the work of 2026-12-10 checks out: the disease strikes, Pestilence, Raise Dead, Death Pact, Corpse
Explosion, Hungering Cold, Army of the Dead, Death and Decay, Death Coil, the runes).
- **Broken:**
  - Blood Plague and Frost Fever without attack power (C1)
  - Anti-Magic Shell (C7, 267, no runic power); Anti-Magic Zone (C7)
  - Will of the Necropolis (C7)
  - Mark of Blood
  - Threat of Thassarian (no off-hand strikes)
  - Blood Presence's heal; Frost Presence's stamina
  - Raise Ally
  - Crypt Fever and Ebon Plague (284; no raid debuff)
- **Wrong:**
  - Chains of Ice: no Frost Fever; no thaw (C4)
  - Hysteria's self-damage (C4)
  - Killing Machine and Blade Barrier proc too freely (C8)
  - Icebound Fortitude's defense share
  - Annihilation (Obliterate always consumes the diseases)
  - Improved Blood and Frost Presence
  - Sudden Doom, Necrosis, Blood-Caked Blade, Unholy Blight, Wandering Plague, Glacier Rot, Improved Icy Touch,
    Vendetta, Butchery, Ravenous Dead, Merciless Combat, Tundra Stalker, Rage of Rivendare
  - Dancing Rune Weapon's copies and Summon Gargoyle's strikes (unverified)
  - Strangulate's interrupt; Death Grip's taunt (49560)
  - Blood Boil's diseased bonus; the ghoul's Explode

## Counts

| Class | Spell groups checked | OK | Harmless | Problems |
|---|---|---|---|---|
| Warrior | 28 | 7 | 1 | 21 |
| Paladin | 29 | 3 | 2 | 24 |
| Hunter | 33 | 5 | 6 | 22 |
| Rogue | 25 | 1 | 5 | 19 |
| Priest | 28 | 3 | 2 | 23 (+3 outside the list) |
| Shaman | 24 | 2 | 2 | 20 (+1) |
| Mage | 24 | 6 | 6 | 13 (+1) |
| Warlock | 37 | 8 | 4 | 25 (+1) |
| Druid | 24 (+9 core) | 4 | 2 | 20 (+5) |
| Death Knight | 51 | 15 | 8 | 28 (+8) |

## Suggested order

1. **The causes first,** since each fixes many spells at once:
   - C1: attack power by each tooltip's share, as 3.3.5a's rule
   - C2: rank tables taken from the client's own spell chains, not lists
   - C5 and C4: aura 227's period, and ticking periodic-dummy auras through a per-spell tick rule
   - C6: family flags per version
   - C7: absorbs by percent with a cap
2. **The broken core abilities:** Slam, Execute, Mind Flay, Steady Shot, Explosive Shot, Conflagrate, the seals and
   Judgements, Water Elemental, Shiv, Fire Nova, Earth Shield and Lightning Shield, Life Tap, Healthstones,
   Frenzied Regeneration, Savage Roar, Starfall, Anti-Magic Shell.
3. **The unhandled auras,** by how many spells need each: 262, 275, 278, 229, 246, 60, 283, 284, 267.
4. **Then the talents,** class by class.
