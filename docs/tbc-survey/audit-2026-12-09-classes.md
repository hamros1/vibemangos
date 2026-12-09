# 2.4.3 class spell audit, 2026-12-09

Nine read-only audits, one per class, each read every spell a level 1-70 character of its class can learn,
talent or get from a pet line (the 2.4.3 client's SkillLineAbility, Talent and Spell.dbc), and checked our code
for each effect, aura, proc, modifier and amount. The spec for each rule is the client's own data and tooltip
text, then the patch notes 2.0.1-2.4.3; OregonCore (the only reference core with class code in our clones) was a
cross-check only, and where it is wrong or missing too the finding says so. Findings are the auditors'; each is
re-checked against the code before it is fixed. Sizes: S under an hour, M a few hours. H high, M medium, L low.
A `?` marks one the auditor could not confirm.

Cross-class roots (one fix covers several):
- Server-side spells: 2.4.3 loads Spell.dbc only, so the cores' database spells are absent: 18350 (Rampage,
  Blazing Speed, Nature's Guardian, Improved Leader of the Pack, Moonkin mana), Flametongue's passives, 35729
  (Cloak of Shadows), 41967 (Shadowfiend), 35009 (Invisibility), 24868 (Predatory Strikes), 25503 (Enrage).
- Damage over time: ticks ignore stacks (Lacerate, Lifebloom, Deadly Poison) and every percent factor (Mangle).
- Absorbs get no spell power (Power Word: Shield, Ice Barrier, Mana Shield, the wards).
- "Only one target at a time" (AttributesEx5 0x20) is never enforced (Polymorph, Fear, Banish, Sap, Cyclone).
- Creature-cast party targets (20, 33) fall back to the enemy or the totem (Ferocious Inspiration, Mana Tide).
- Taken-spell procs on players get no spell (Nether Protection); poisons and chance-on-hit only from swings.
- Normalized weapon damage (effect 121) is not normalized.
- Patch 2.4.0: "Spell haste now reduces the global cooldown on spells, down to a minimum of 1 second": ours
  does, but only for magic-class spells (Arcane Missiles, Evocation are damage class 0).

## Status

Fixed (2026-12-09): Cold Snap (no longer resets itself), Reflective Shield ranks 4-5, Careful Aim counted once,
Heart of the Wild's bear Stamina, Swiftmend's 6 Regrowth ticks, Illumination's 60%, Backlash's one charge,
Misdirection (all the threat, a charge an attack), Ice Lance and Molten Fury on the whole damage, Unbridled Wrath
and the warrior's Mace Specialization by rate a minute (the world database's rates: no primary source), Master
of Subtlety's six seconds, Preparation's six abilities, Victory Rush's attack power, the warrior stance
passives, Hemorrhage's and Mangle (Cat)'s combo point, Combat Potency's off-hand proc.

Fixed in the second batch: bleeds by effect mechanic, periodic damage and heals by stacks and the caster's
damage factors (Mangle the greatest, not the product), the 18350 dummy triggers (Rampage, Blazing Speed, Nature's
Guardian, Leader of the Pack's heal), Spiritual Attunement, Shadow Word: Death's backlash, Predatory Strikes,
Enrage's armor, Ardent Defender below 35% only, Improved Blizzard's chill, Ignite rolling its remainder, Cloak of
Shadows' cleanse, Fear Ward used up, Aspect of the Viper's level term, Expose Weakness by Agility, Bestial
Wrath's and The Beast Within's immunities, Seal of Righteousness' 2.4.3 formula and Improved Seal of
Righteousness' mask, one judgement per paladin, the Greater Blessings' raid-and-class target, Anger
Management's rage, Molten Armor melee only (Molten Shields: half the ranged and spell hits), Consume Magic's
dispel, Curse of Doom rank 2, Weapon Mastery's dodge, Shield Slam's sure dispel, Prayer of Mending healing with the priest's power.

Also in it: the attack power the tooltips add (Arcane Shot, Mongoose Bite, Rake, Explosive Trap; the ticks of Rake,
Serpent Sting, Immolation Trap and Rend), Hunter's Mark's growth by ranged hits and Improved Hunter's Mark's melee
share, attackers' attack power against a target on melee blows too (Expose Weakness, Hunter's Mark), Ferocious
Inspiration, weapon abilities' crits on creatures counted (Rampage, Kill Command), Devastate's Sunder Armor and its
damage by Sunders, normalized weapon damage, the off hand's blows (Whirlwind, Mutilate) only with a weapon there,
Mutilate's half more against the poisoned and Cold Blood spent on it, spells of one target at a time (Polymorph,
Fear, Banish...), Pain Suppression's dispel resistance, Lifebloom's bloom when dispelled, the global cooldown
hastened for spells of no damage class paid in mana, shots' cast times by ranged haste and melee casts by none.

Fixed in the third batch: Sanctified Judgement's mana, Crusader Strike and melee hits refreshing the judgements,
Blessed Life's halved damage, Holy Shield's damage factors and threat, Judgement of the Crusader's "up to" by the
spell's coefficient, the Shadowfiend's mana and its attack at once, Invisibility's invisibility after its fade,
Arcane Power's and Elemental Precision's Ice Lance, Spellsteal keeping a longer buff, Auto Shot held through a cast
or channel, Demonic Knowledge by the demon's Stamina and Intellect, Seed of Corruption on players, Improved Drain
Soul's mana, Soul Siphon by afflictions, Mana Feed, the Master Healthstone and the Soulwell's improved stones,
Inferno's meteor, stun and enslaved Infernal, Devour Magic's heal, Soul Link and the pet auras on an enslaved
demon, Rockbiter's damage a second, Flametongue Weapon by its proc's amount and the weapon's speed, Windfury
Weapon's two attacks with its extra attack power, totems' party spells (Mana Tide, Tremor, the cleansing totems),
Totemic Mastery's radius on totem pulses, Searing Totem at enemy players, Grounding Totem's redirect, the elemental
totems' elementals, weapon procs and poisons on ability hits, Shiv, Cheat Death (no longer an absorb), Vigor's
energy, Gouge's facing.

Fixed in the fourth batch: Vanish and Improved Sprint breaking snares as well as roots, Surprise Attacks' finishers
never dodged, Quick Recovery's energy back on a finisher that failed to hit, Dirty Deeds' damage below 35% health,
Spell Reflection on players' spells (sent back, its charge spent only by a reflect), Intervene taking the next
swing at its target, Improved Feign Death's resist, Auto Shot spending charged modifiers (Rapid Killing),
Concussion's third rank on Flame Shock's ticks, the shaman's Dual Wield Specialization only while dual wielding.

Left, no primary source found for the amount: Earth Shield's and the absorbs' spell power, Life Tap's spell
power, Garrote's attack power, Cheating Death's resilience-based reduction, Shiv's energy by speed, Windfury's
cooldown, Improved Weapon Totems, Moonkin Form's mana, Victory Rush's consumption, Pain Suppression's threat, Holy
Shield's and Seal of Command's spell power, Berserker Rage, Fear's break chance, Lifebloom's bloom healing power
(its tooltip: the target "heals themself"), Entrapment on Snake Trap (its effect only summons), Predatory
Instincts' area damage, Arcane Potency's crit on a missile, Kill Command's owner modifiers. The Shadowfiend's 250% is the
cores' figure.

## Warrior
- H1 stance passives 21156/7376/7381 never applied (formPassives druid only; aurahandlers.d:893) S
- H2 Unbridled Wrath 12322.. & Mace Spec 12284.. (warrior+rogue) flat 100% chance: flatChanceProcs physicalclasses.d:16, procs.d:356 skip PPM S
- H3 Devastate 20243/30016/30022: no Sunder applied, no per-stack bonus M
- H4 Victory Rush 34428 flat 45 not 45% AP; Victorious not consumed (classspells.d:676) S
- H5 Whirlwind offhand 44949 fires for everyone w/ mainhand (checks.d:179 triggered skip; weaponSpellDamage spellhandlers.d:3501 no offhand) S-M
- H6 Rampage 29801/30030/30033 never stacks: trigger 18350 absent in 2.4.3 S
- H7 Spell Reflection 23920 only creature spells (reflectsSpell from creatures/casting.d:1607); charge consumed by melee M
- H8 Intervene 3411 aura 111 redirect unhandled M
- M Anger Management 12296 power regen only mana (player.d:1918) S
- M Weapon Mastery dodge aura 248 unread S
- M Berserker Rage extra rage on damage taken missing (no primary number) S
- M Shield Slam dispel 50% (1.12) auraapplication.d:709 S
- L crit-taken rage from noncrit dmg (combat/package.d:1080); dodge/parry rage (combathandlers.d:391)
- L? Defiance expertise 45471 rebuild; Classic Era threat values applied to tbc (spells/package.d:394,581)

## Paladin
- H Greater Blessings target 61 not area (targeting.d:207; spellhandlers.d:2365 caster stands in) — also 1.12 M
- H judgements not refreshed by melee/Crusader Strike 35395 M
- H Ardent Defender 31850.. casterAuraState 13 not checked (talenthandlers.d:317, auras.d:794); Dirty Deeds same S
- H Seal of Righteousness 2.4.3 tooltip formula (classspells.d:2349); spell power 0; Imp SoR mask 0x8000400 vs ==0x400 (classspells.d:2364) M
- H Spiritual Attunement 31785/33776 missing (10% of effective heal received) S
- M Illumination 100% not 60% (classspells.d:2134); Divine Illumination halving S
- M Holy Shield no SP, Imp HS dmg mod ignored, holy dmg mods ignored, threat 1.2 vs 1.35 (effecthandlers.d:478) S-M
- M Blessed Life 31828.. missing (31934 absent) S
- M Sanctified Judgement 31876.. 31930 never cast S
- M one judgement per paladin not enforced (ExclusiveKind classspells.d:108) S
- M JotC full flat bonus to every holy hit incl ticks (damage.d:672) S-M
- M Seal of Command no SP (spellhandlers.d:3493) S
- M? judgements alwaysHits (classspells.d:1124, :745) — no primary source
- L Pure of Heart aura 178 unused; Fanaticism under RF; Seal of Blood self-dmg approx; Crusader Strike not normalized (combat/package.d:997)

## Priest
- H SW:Death backlash 32409 missing S
- H Shadowfiend: 41967 absent (use 28305 proc -> 34650 energize, x2.5 core); doesn't attack (pethandlers.d:1080); no SP M
- H Reflective Shield ranks 4,5 (33204/33205) missing at combat/unit.d:431 S
- H Prayer of Mending heals w/ struck player's bonus (classspells.d:2628) M
- H Fear Ward never consumed: procEx immune never raised (casting.d:831) S-M
- M PW:Shield/absorbs no +healing bonus (2.0.10 20%, 2.3.0 more; 30% core) S-M
- M Pain Suppression 44416 threat not cast; aura 235 dispel resist unread (audit 1.8 wrongly closed) S
- M Consume Magic 32676 dispels nothing, unconditional mana S
- L? Power Infusion refused with Arcane Power (classspells.d:614) — 1.12 rule

## Mage (full report: classaudit/mage/report.md)
- H Cold Snap resets own CD (classspells.d:983, resetCooldowns except=0) S
- H Ice Lance frozen check via AuraState field never set; use frozenForSpellCrit (classspells.d:551,714); triple applied pre-SP S
- H Invisibility 66: 35009 absent; cast 32612 at fade end; threat drop S-M
- H Improved Blizzard: Blizzard ground aura 4 dummy in 2.4.3; 42208 procs 11185 -> scriptProc (classspells.d:2504) map 836/988/989 -> 12484-12486 S
- M absorbs no SP (Ice Barrier, Mana Shield, wards; patch 2.4.0) — shared with priest PW:S S
- M Molten Fury pre-SP, direct only (classspells.d:649) — shared "base-only" issue with Ice Lance S
- M Blazing Speed 31641/2: 18350 absent -> 31643 (same 18350 as warrior Rampage!) S
- M single-target flag AttributesEx5 0x20 not enforced (Polymorph, Slow, all classes) M
- M Molten Armor procs on ranged/spells always; should be melee only, 50% w/ Molten Shields S
- M Ignite doesn't roll (classspells.d:2235) S
- L GCD haste only damage class magic (spellhandlers.d:3337) — Arcane Missiles/Evocation class 0 S
- L? Arcane Power/Elemental Precision masks miss Ice Lance (tooltipmasks.d)
- L? Spellsteal overwrites longer buff (patch 2.4.0) (auraapplication.d:789)
- L? Arcane Potency charge spent at cast end, travel spells
- GCD ruling: patch 2.4.0 "Spell haste now reduces the global cooldown on spells, down to a minimum of 1 second" — ours matches except finding L

## Hunter (working files classaudit/hunter/)
- H AP terms missing: Arcane Shot RAP*0.15, Serpent Sting RAP*0.1 total, Immolation Trap RAP*0.1, Explosive Trap RAP*0.1 direct, Mongoose AP*0.2 (tooltip formulas) M
- H Misdirection 34477: eff 130 bp 0 -> 0% moved (effects.d:301, ai.d:716); 3 charges never spent S
- H Auto Shot fires during casts/channels (autorepeat.d:70-146) M
- M Steady/Aimed cast time uses spell haste not ranged haste (spellhandlers.d:~877); melee casts too S
- M Hunter's Mark ramp; aura 165 melee AP attacker bonus never read; Imp HM override scripts 5236-5240 M
- M Expose Weakness 34501 flat 25 not 25% agility S
- M-H Ferocious Inspiration 34456 target 20 -> enemy (creatures/casting.d:1081 targetsFor) S
- M Bestial Wrath/Beast Within immunities 24395/24396/24397/26592 not cast S
- M Careful Aim RAP counted twice (player.d:1570 & 1597) S
- M normalized weapon damage eff 121 not normalized (all classes; ranged 2.8, 1h 2.4, 2h 3.3, dagger 1.7) M
- M weapon-ability crits on creatures don't landedCrit (spellhandlers.d:~3553) -> Kill Command, Rampage S
- M Aspect of the Viper level term amount[1] dummy effect =0 (aurahandlers.d:1600) S
- L-M Kill Command 34027 ignores Focused Fire crit/owner mods (creatures/casting.d:1589) S
- L Improved Feign Death resist mod ignored (effecthandlers.d:317) S
- L Rapid Killing charge not spent by Auto Shot (triggered) S
- L Entrapment misses Snake Trap mask (physicalclasses.d:111) S
- L? Steady Shot weapon part raw/no ammo; pet happiness only white swings

## Warlock (notes classaudit/warlock/)
- H Backlash 34936 no charge -> 8 s of instants; force 1 charge like 17941 (classspells.d:1534); check 34754, 22008 S
- H Demonic Knowledge 35696 flat 12 not % of pet sta+int (creatures/petauras.d:183) S-M
- H Seed of Corruption never detonates on players (unit.d:723, classspells.d:1637 creature only; Character.sufferDamage) M
- M Improved Drain Soul: 2.4.3 trigger 0, energize 18371 amount = talent E2 % max mana (classspells.d:1933) S
- M Soul Siphon override scripts 4992/4993 (leechTick auraapplication.d:563) S
- M Mana Feed 30326-8 (Life Tap, Drain Mana -> pet 32553) S
- M taken-spell procs on players pass null spell (character/package.d:692; procs.d:132) -> Nether Protection, any school-filtered taken proc M
- M Curse of Doom rank 2 30910 on players + Doomguard 18662 never (classspells.d:610,1636,1645 legacySummonEffect) S
- M Master Healthstone 27230 (classspells.d:1954); Soulwell 181621 ignores Imp HS (34149/34150) S
- M Life Tap/Dark Pact spell power (content/spells.d:25 directCoefficient 0 for dummy) — 0.8/0.96 core only S
- M single-target AttributesEx5 0x20 (Fear, Banish, Polymorph, Hibernate, Shackle) — dup mage M
- M? Inferno: no 22699/20310/20882 M
- L Devour Magic heal 19658; Soul Link on enslaved demon (petauras.d:389)
- L? Fear breaks on any tick (unit.d:791); Seed explosion counts to other seeds; Shadow Mastery mask vs Drain Soul

## Shaman (notes classaudit/shaman/)
- Root: server-side spells missing in 2.4.3: 10400,15567-9,16311-3 (Flametongue passives), 18350, 32184/32186, 25545/8351
- H Windfury Weapon: aura 33757.. dummy unhandled; enchant->rank 283:33757 284:33756 525:33755 1669:33754 2636:33727; 2 attacks 25504 MH / 33750 OH; bp = extra AP M
- H Flametongue Weapon: equip spells missing -> nothing casts 8026..25488 (classspells.d:1168 unreached) M
- H Rockbiter: dummy bp = DPS; enchants type 6 ignored (enchantments.d:125) M
- H Mana Tide/Tremor/Poison/Disease Cleansing totems: creature targetsFor no target 20/33 (creatures/casting.d:1081) — same as Ferocious Inspiration M
- H Grounding Totem aura 96 SPELL_MAGNET unhandled M
- H Fire/Earth Elemental Totem 2894/2062 no elemental (spawning.d:166) S-M
- M Earth Shield 379 no healing power, holder's crit; single-target aura M
- M Nature's Guardian 30881.. (18350) S
- M Improved Weapon Totems 29192/3 dummies S-M
- M Searing Totem never attacks players (spawning.d:236) S
- M Totemic Mastery/Earth's Grasp radius not applied to pulses (pethandlers.d:2482, creatures/casting.d:1124) S
- M Improved Fire Totems partial S
- L Concussion r3 16106 mask 0; DW Spec unconditional hit; totem only first creature spell (Stoneclaw stun 39796); sentry totem

## Druid
- H periodic ticks ignore stacks (auraapplication.d:487 periodicTick, aurahandlers.d:1628 selfTick) — Lacerate, Lifebloom, Deadly Poison, Holy Vengeance S
- H Mangle (Cat) no combo point (34071) S
- H Mangle +30% / all percent factors missing on DoT ticks (auraapplication.d:501, aurahandlers.d:1680) — all classes M
- H Predatory Strikes 24868 absent (classspells.d:1214): 150% level AP in Cat/Bear/Dire/Moonkin S
- H/M bleed armor exemption only spell-level mechanic; Rake/Lacerate mechanic on effect (auraapplication.d:427, aurahandlers.d:1436) S
- M Rake AP (tooltip: initial AP/100, DoT AP*0.06 total); Swipe, Lacerate, Pounce Bleed AP (core only) S
- M Lifebloom bloom: not on dispel; cast as holder; no healing bonus (aurahandlers.d:688) S
- M Swiftmend Regrowth 7 ticks vs 6 (classspells.d:1707) S
- M Heart of the Wild bear stamina 10% vs 20% (classspells.d:1235) S
- M Improved Leader of the Pack 34299 (18350) S
- M Moonkin melee mana (18350) -> 33926 S
- M Enrage armor 25503 absent (classspells.d:1008) S
- M Mangle debuffs multiply (auras.d:1081) S
- M? form passives not taught: 5419 travel speed, 5420 tree, 24864/24867, 47179/47180 — check spell_learn_spell
- L Cyclone/Hibernate single-target; Predatory Instincts aura 160 unread
- Unverified (DB): spell_affect rows for many druid talents; spell_proc rows (Omen etc.)

## Rogue (full report classaudit/rogue/report.md)
- H Combat Potency proc flag 0x800000 offhand hit missing (aurahandlers.d:48 ProcFlag; combathandlers.d:441) S
- H poisons/chance-on-hit only from white swings (combathandlers.d:432,745) — all classes S-M
- H Mutilate: offhand rolled with MH (spellhandlers.d:3501); +50% vs poisoned; triggered casts never spend charges (spellhandlers.d:3138,3163) -> Cold Blood permanent M
- H Hemorrhage no combo point S
- H Shiv 5938 dummy -> 5940, sure offhand poison, energy by speed M
- H Cloak of Shadows 35729 absent: remove harmful effects S
- H Cheat Death absorb shield deletes talent (unit.d:381) -> chance at killing blow, 10% hp, 45182, 31231 cd M
- H Master of Subtlety 31665 permanent; 31666 6 s timer (classspells.d:1561) S
- H Preparation resets all (content/spells.d:62) -> mask 0x26000000860 (tooltip list) S
- M Vigor flat aura 35 energy (player.d:1548, stats.d:338); Vanish 18461 absent snares; Improved Sprint 30918; Surprise Attacks aura 202; Quick Recovery refund; Dirty Deeds 6427..; Garrote AP; masks (Vile Poisons, Find Weakness, Ruthlessness, Remorseless, Shadowstep, Master Poisoner, Seal Fate); Gouge facing backwards (checks.d:394); Sap single target
- L Enveloping Shadows aura 160; aura 178; 44373 no mask; Mace Spec crit dmg (combat/package.d:304)
