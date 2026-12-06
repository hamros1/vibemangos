# 2.4.3 gameplay audit, 2026-12-05

What is missing or wrong in 2.4.3's ordinary gameplay. Dungeon and raid scripts are not covered here. Six read-only
audits covered six areas: classes and spells; combat and formulas; world and travel; items and economy; quests,
social and PvP; protocol. Their sources:
- the 2.4.3 client's DBCs;
- patch notes 2.0.1–2.4.3 (warcraft.wiki.gg; Wowpedia refused automated fetches);
- CMaNGOS-tbc, OregonCore and SunstriderCore, as a cross-check only.

Each finding gives its place in our code. "Verified" means its auditor read the code. A **✔** means it was also
re-checked against the code after the audits. Sizes: S under an hour, M a day or so, L several days.

**Source** marks where a rule's number or value comes from:
- **patch**: a patch note.
- **DBC**: the client's data.
- **core**: a reference server only. Find a primary source first ([[fidelity-sources-first]]).

The audits of 2026-12-02 (audit-A, audit-B, audit-C and the six surveys) are mostly fixed. Their open items are
folded in below.

## Status

Fixed:
- 1.1, 1.2, 1.4, 1.6, 1.7, 1.9, 1.10; 1.8 but Misdirection and Pain Suppression's threat part.
- 2.1–2.3, 2.5–2.23 (2.21: the seals were right; the Felguard and leftovers fixed; 2.7's crit cap is 30%, by
  patch 3.0.3's "from 30% to 33%"; 2.9's PvP cap stays 10 s, unconfirmed either way). 2.12's cap is Blizzard's TBC
  Classic figure (5,000); 2.23 is wrong in 1.12 too (patch 1.9.0 linked a side's houses) and is fixed in every version.
- 3.4, 3.5, 3.7, 3.8, 3.9, 3.13.
- 3.10: friend notes, report AFK, opt out of loot, channel member counts, complaints, surveys (2.4.3; 3.3.5a's 0x06B
  is still retired, so its notes wait).
- 3.11: item links. 3.12: `SMSG_MOTD`, the sheet's mana regeneration and spell penetration.
- 1.5: commands 2, 6, 16, 17, 21, 25, 26, 30, 34, 38, 42, 48, 54 (34 fails the quest for the player only; 16 is heard
  near the source, not map-, zone- or area-wide).

- 2026-12-06: 1.3 (pet scaling: the shares are the cores' estimate, OregonCore's), 1.8's Misdirection threat and
  Soulshatter, 2.4 (TBC Anniversary's own coefficients, `tools/fetch-coefficients.py`, which hold the area and hybrid
  rules; the downranking factor is the cores' estimate), 3.6 (the caster's `SMSG_SET_EXTRA_AURA_INFO`).

- 1.8 done: Pain Suppression has no threat effect in 2.4.3's Spell.dbc (it reduces damage taken only).
- 1.5: commands 13 (activate: doors, buttons, traps, custom animations; goobers are left), 27 (game object lock
  state), 41 (respawn), 43 (reset a door or button) and 47 (interrupt) too.
- 3.1: the Eye of the Storm (`instances/eyeofthestorm.d`): four towers taken by standing at them (the capture
  points' radius, band and times from their objects; the bar's speed between them our reading), resources every two
  seconds (1, 2, 5, 10), the flag (75, 85, 100, 500 by towers held), 2,000 to win (3.3.5a 1,600); the tick, the flag's
  ten seconds and the honor intervals the cores' estimate.

- 3.10's main tank and main assist (`MSG_PARTY_ASSIGNMENT`; member flags 0x02 and 0x04, the cores' estimate for
  2.4.3; kept in `groups`; cluster protocol 144).

- 3.11: creature and game object icon names and game object cast bar captions (migration 20, from TBC-DB and
  TrinityCore), the character screen's enchantment glow.

- 3.12: the death release location, the spellsteal log, dispel failures (the cores' layouts).

- 3.11's locked loot slot (3 in 2.4.3).

- 3.12's loot list (`SMSG_LOOT_LIST`: a group's corpse names its master looter and the member whose turn it is).
  Its monster moves: a flyer's already carry the flying spline flag; a creature riding a platform moves with it by
  heartbeats and walks no spline there, so the transport monster move has nothing to tell yet.

- 1.5's commands 37 (move dynamic: to the target, or a random point around it), 39 (hover), 44 (a new template,
  as EventAI's) and 52 (the creature's top gossip menu; a stand-in on another node keeps its template's), the cores'
  rules.

- 1.11 done (every ability it names), by their tooltips: Earth Shield's heal on each blow taken, Lifebloom's
  bloom as it ends, Steady Shot (base weapon damage, a fifth of the ranged attack power, more at a dazed target),
  Envenom (the caster's Deadly Poison doses, one a combo point), Ice Lance's triple damage at a frozen target,
  Incinerate's more under Immolate, Arcane Blast's stacking aura, Second Wind at another's stun or root, Shamanistic
  Rage's mana (30% of the attack power a blow), Unstable Affliction's backlash at its dispeller (a player
  warlock's), Thrill of the Hunt, The Beast Within, Righteous Defense,
  Molten Fury, Soul Leech, Master of Subtlety, Kill Command, Seal of Vengeance's and Seal of Blood's procs and
  their judgements (31804 by Holy Vengeance's stacks; 31898 and its cost: 2.21's seals), Tree of Life's party aura,
  Vampiric Touch's party mana (34919, of the priest's shadow damage to its target), Mangle's 30% more to Shred and
  bleeds, Aspect of the Viper's mana (scaled by the mana missing: our reading of its tooltip), Lightning Overload,
  Seed of Corruption's explosion (on a creature; a seeded player's damage is not counted yet), Reflective Shield (its
  share of what Power Word: Shield absorbs from a melee swing or a spell, as 33619 at the attacker), Prayer of Mending
  (its heal at the first damage, then a jump to a group member within its radius, a charge fewer; the jumps are cast
  by the one struck, so the priest's one-target rule holds only for the first). Earth Shield's heal and Lifebloom's
  bloom are their holder's casts (the cores cast them as the shaman's and the druid's).

- 3.3 in part: the draenei's, blood elves' and Shattrath's guards (the Aldor and Scryer guards don't banish the
  other order's players); the towns' air force (`npc_air_force_bots`, 618 spawns: alarm bots, guard posts and trip
  wires call flying guards on a player their side is at war with; pairs and numbers the cores' estimate); Ammen
  Vale's draenei survivors, Bloodmyst's webbed creatures, Terokkar's Netherweb victims (the cores' lists and odds),
  Shadowmoon's Dragonmaw peons ("A Slow Death") and disobedient peons (the Booterang), nether rays, Apexis flayers,
  burster worms (not their dive beside a victim out of reach), Quel'Danas' Shattered Sun marksmen and warriors (not
  the marksmen's practice shots), Dawnblade blood knights (not their sparring), Razorthorn ravagers (not charmed).
  Blade's Edge's Evergrove druids and Bloodmaul dire wolves, Shadowmoon's mature and enslaved Netherwing drakes.
  Escorts: Kayra Longmane, Akuno, Magwin, the Nagrand captives, Isla Starmane, Earthmender Wilda (not the water
  spirits following her), Bessy, the Skyguard prisoners (its path joined partway: `Escort.start`'s `from`), Drijya
  (the pylons' smoke: `CreatureContext.respawnObjectsNear`), the domesticated felboars and their Tuber Whistle
  (`SpellContext.creatureNearby`). Thirty-five of the 105 unwritten script names; the rest are events (the Headless
  Horseman's fires, the Black Temple's battle fighters, the Sun's Reach reclamation) and one-offs. 1.5's command 51 (14 rows) changes a CMaNGOS formation's shape or spread; ours are
  fixed by `spawn_group_formation`, so it stays open.

- 3.2 in part, in world PvP's cluster service beside the Eastern Plaguelands' towers, each capture point by its own
  template's data (radius, superiority, times, neutral band, bar):
  - Hellfire Peninsula's three towers: `AreaPOI.dbc`'s map states, `WorldStateUI.dbc`'s counts and bar, "Hellfire
    Fortifications"' credit, their banners' art kits, Hellfire Superiority while a side holds all three (its reach
    into the citadel's dungeons is the cores' estimate).
  - Zangarmarsh's beacons, and Twin Spire Ruins: the field scouts' battle standards while a side holds both
    (`CONDITION_PVP_SCRIPT` on their gossip), planted at the ruins' banner, which turns the graveyard (969), the banners
    and Twin Spire Blessing to the side.
  - Terokkar's five spirit towers: held six hours by a side that takes all five (warcraft.wiki.gg), Blessing of
    Auchindoun meanwhile in the forest and its dungeons, the frame's counts or time left.

Open: 1.5's 51 (formation commands on spawn groups, 14 steps); the rest of 1.11; 3.2's Halaa; 3.3.

## 1. Blocks play, or badly wrong in ordinary play

| # | finding | our code | 2.4.3 | size | source |
|---|---|---|---|---|---|
| 1.1 | **Aura states 10–19 are never set.** Kill Command, Victory Rush, Rampage, Conflagrate, Swiftmend and Envenom can never be cast. ✔ | `spells/aurastate.d:16-24` knows states 1–7; `spellhandlers.d:2583-2593` checks the DBC's state | caster state 10 (Kill Command, Victory Rush), 11 (Rampage); target state 14 (Conflagrate), 15 (Swiftmend), 16 (Envenom), 13 | M | DBC |
| 1.2 | **Gems', meta gems' and suffixes' equip spells use 1.12's enchant slots.** A gem in socket 1 gives no equip spell; 218 items have their meta socket there. A meta gem in socket 2 or 3 gives its spell with its condition unchecked. Suffix equip spells (slots 6–10) are lost. ✔ | `character/talenthandlers.d:317` `[0, 1, 3, 4, 5]`; stats use 2.4.3's 11 slots and conditions (`player.d:1423`) | 130 of 259 gems and 19 of 21 meta gems are equip spells | S | DBC |
| 1.3 | **No pet scaling.** Pets are far too weak at 70. ✔ (no code for 34902 etc.) | `pets/pet.d:372-438` | Passive spells 34902–34904, 34947, 34956… give the pet a share of its owner's stamina, armor, attack power and spell damage | M | the amounts: core (survey 6 §5) |
| 1.4 | **The Orb of Translocation (Silvermoon ↔ Undercity) does nothing**, nor do six more orbs. Blood Elves have no other way to the Eastern Kingdoms. ✔ | no handler for 35727, 35376, 25140, 25143, 25650, 25652, 29128, 29129; the teleports (35730, 25649…) have destinations | each orb's script effect casts its teleport | S | the orb-to-teleport mapping: core |
| 1.5 | **About 25 database script commands are skipped**, so quests that use them stop half-way. ✔ (counted in tbcworld) | `creatures/dbscripts.d:2311-2403` `default:` | used in tbcworld: 2 field set (29), 13 activate object (157), 16 sound (72), 17 create item (43), 21 active (645), 25 run (343), 26 attack (70), 27 GO lock (19), 30 taxi (12), 34 terminate on condition (67), 37 move dynamic (39), 38 mail (81), 39 hover (46), 41 respawn (16), 42 equipment (161), 43, 44, 47, 48, 51, 52, 54, 6 | M–L | core (the command list) |
| 1.6 | **Hunter ranged attack power counts agility twice.** ✔ | `character/stats.d:390` `l*2 + agi*2 - 10`, every version | 1 per agility point | S | patch 2.0.1 |
| 1.7 | **Battleground bonus honor at 70 is about 9 times too high** (a Warsong capture gives 396). ✔ | `instances/battleground.d:143-150` uses 1.12's `rankOneHonorAt` (198 from 60, `combat/honor.d:226`) | about 21 a unit at 70 | S | core; source the amount |
| 1.8 | **Class spells whose effect is unhandled do nothing:** Spellsteal (126), Misdirection (130), Pain Suppression and Soulshatter (125), Totemic Call (110). Shadowstep doesn't teleport (target 65). | `spells/effects.d:60-77`; `spellhandlers.d:5373` | Spell.dbc | S–M each | DBC |
| 1.9 | **Talent modifier ops 24 and 28 are never applied**, so about 17 talents do nothing (Empowered Fireball/Frostbolt/Corruption…, Contagion, Vile Poisons, Sanctified Seals…). | `spells/modifiers.d:40,42` | Spell.dbc | S | DBC |
| 1.10 | **AttributesEx5/Ex6 and the "not" aura states are not read.** The PvP trinket (42292) and Barkskin are refused under a stun. Stealth works under Faerie Fire, Ice Block under Hypothermia, Divine Shield under Forbearance. Haste doesn't shorten channels. | `spells/tbcspells.d:129-152`; `spellhandlers.d:2719-2745` | Ex5 0x8 (usable stunned), 0x2000; CasterAuraStateNot 12, 17, 19 | S–M | DBC |
| 1.11 | **Talents and abilities that need code are missing.** | none of these ids appear outside `gm/learn.d` | Spell.dbc dummy and proc auras | L in all | DBC; amounts partly core |

The spells in 1.11, by class:
- **Paladin:** Seal of Blood and Seal of Vengeance procs; Judgement of Vengeance; Righteous Defense.
- **Druid:** Lifebloom's bloom; Mangle's +30%; Tree of Life's aura.
- **Shaman:** Earth Shield; Lightning Overload; Shamanistic Rage.
- **Priest:** Prayer of Mending; Vampiric Touch; Reflective Shield.
- **Warlock:** Seed of Corruption; Incinerate; Unstable Affliction's backlash; Soul Leech.
- **Hunter:** Steady Shot; Aspect of the Viper's mana; Kill Command's pet attack; Thrill of the Hunt; The Beast Within.
- **Mage:** Arcane Blast; Ice Lance on frozen targets; Molten Fury.
- **Rogue:** Envenom; Master of Subtlety.
- **Warrior:** Second Wind.

## 2. Wrong rules

| # | finding | our code | 2.4.3 | size | source |
|---|---|---|---|---|---|
| 2.1 | Flying isn't taken away on leaving a flying area. You can fly through the Dark Portal into Azeroth, after a portal, or into a battleground or arena. | `character/moveorders.d:316-326`; no area-change aura check | auras the new area refuses are removed on each area change | S | patch 2.0.1/2.0.3 |
| 2.2 | Flight Form's and Swift Flight Form's speed passives (33948/34764, 40121/40122) are never applied | `spells/classspells.d:821` `formPassives` | the form casts them | S | DBC tooltips; likely |
| 2.3 | Water Elemental and Shadowfiend become permanent, saved pets | `spells/tbcspells.d:149`; `pets/pethandlers.d:1062-1094` | timed: 45 s and 15 s | S–M | DBC |
| 2.4 | Spell power coefficients use 1.12's formula: no AoE or hybrid split, absorbs get none, no downranking penalty | `spells/casting.d:382-405` | 2.x rules | M | core; source them |
| 2.5 | Spell haste doesn't shorten the global cooldown, so a hasted caster's casts are refused ✔ | `spellhandlers.d:998-999, 2617` | down to 1 s | S | patch 2.4.0 |
| 2.6 | Spell haste doesn't affect channelled spells | `spellhandlers.d:1250-1267` | it does | S–M | patch 2.1.0 |
| 2.7 | Resilience: no reduction of damage over time; none of mana drains (2× the crit reduction); its crit-damage cap is 25%, not 30% | `combat/package.d:751, 757-761, 1035` | | S | blue post; patch 2.4.0; patch 3.0.3's "from 30%" |
| 2.8 | Glancing damage uses the uncapped weapon skill; wand classes glance 45% against bosses | `combat/package.d:722-725, 950-953` | the capped skill | S | patch 2.0.1; the chance: core |
| 2.9 | Diminishing returns: the PvP cap is 10 s, not 12 s; Turn Evil and Unstable Affliction's silence have none; triggered roots (Frostbite, Improved Hamstring) share Frost Nova's group | `spells/diminishing.d:71, 162-185, 205` | | S | patches 2.0.1, 2.3.0, 2.4.0 |
| 2.10 | Ranged hit rating is ignored, and melee hit rating counts for ranged attacks; the off hand uses the main hand's expertise | `character/player.d:721, 726` | separate ratings | S | DBC |
| 2.11 | A player with resurrection sickness still gives honor | `combat/honor.d:627-628` | worth no honor | S | patch 2.4.0 |
| 2.12 | No cap on arena points (our comment says the cores have none; CMaNGOS-tbc caps at 5,000) | `combat/honor.d:544-549` | 5,000 | S | core; source it |
| 2.13 | Quests that reward honor pay none: 16 quests, among them the battleground dailies and mark turn-ins. The title and suggested players aren't shown, and the daily limit gives the wrong refusal. | `protocol/quest.d:322-554`; no column | `RewHonorableKills` | S–M | TBC-DB |
| 2.14 | Personal arena rating on extended costs is always refused, so gladiator gear can't be bought | `character/itemhandlers.d:587-588` | the best of the player's teams | S | core |
| 2.15 | Mail carries one item | `social/mailhandlers.d:132-142` | 12, with 30c postage each | M | patch 2.3.0 (likely) |
| 2.16 | Professions: disenchanting ignores the enchanting skill; prospecting checks neither skill nor 5 ore; enchants have no item-level floor; ring enchants can be cast through trade | `character/professions.d:267-323`; `social/tradehandlers.d:495-509` | `RequiredDisenchantSkill`, ore `RequiredSkillRank`, Spell `baseLevel`, SpellItemEnchantment flag 1 | S each | DBC |
| 2.17 | No alchemy discoveries or specialist extra yields (tables not imported) | absent | TBC-DB `skill_discovery_template` (17), `skill_extra_item_template` (160) | M | TBC-DB |
| 2.18 | Alterac Valley keeps the 1.12 rules | `instances/alterac.d` (no `isTbc`) | 600 reinforcements, 4-minute captures | M | patch 2.3.0 |
| 2.19 | Arenas: no Shadow Sight orbs (event 253); cooldowns not reset on entry | `instances/arena.d` | orbs at 90 s; cooldowns ≤ 15 min reset | S–M | warcraft.wiki.gg; core |
| 2.20 | Arcane Torrent restores no mana or energy | no dummy handler for 28730, 25046 | per Mana Tap charge | S | DBC |
| 2.21 | Seals' judgements: Seal of Vengeance judges 31803, Seal of Blood a spell 2.4.3 lacks; Demonic Sacrifice has no Felguard; leftover 1.12 ids (Enrage 25503, Pyroclasm flags, hidden debuffs) | `classspells.d:691, 726-741, 1511`; `tooltipeffects.d:53-58`; `auras.d:218` | | S | DBC |
| 2.22 | Addon messages are dropped, so addons can't talk to each other | `social/chathandlers.d:94` | relayed to party, raid, guild, battleground and whisper | S | |
| 2.23 | Each city's auction house has its own listings | `social/auctionhandlers.d:69-75` | a faction's capitals share one | S | likely; source it |

## 3. Missing features and client display

| # | finding | size |
|---|---|---|
| 3.1 | **Eye of the Storm** isn't playable (`instances/bgqueue.d:43`). Its data is there (map 566). | L |
| 3.2 | **Outland world PvP:** Hellfire towers, Zangarmarsh beacons, Terokkar spirit towers, Halaa | L |
| 3.3 | **Outland and new-zone scripted NPCs:** 107 script names on map 530, 2 written. Escorts and events are quest steps. | L |
| 3.4 | **Raid Info is always empty**; binds exist. Needs 2.4.3's 4th field. ✔ (`social/grouphandlers.d:254`) | S |
| 3.5 | **Quest marks go stale:** the batch status query (0x416 in 2.4.3) is handled only for 3.3.5a | S (likely) |
| 3.6 | Debuff timers on other units (`SMSG_*_EXTRA_AURA_INFO`) are never sent | M |
| 3.7 | Totem bar: `SMSG_TOTEM_CREATED` is never sent ✔ | S |
| 3.8 | Inspect: the talent tab is empty (`SMSG_INSPECT_TALENT`); other-faction players are refused even in Shattrath | S–M |
| 3.9 | Account data times are sent as zeros, so settings aren't restored on a new machine | S |
| 3.10 | Main tank and assist, friend notes, report AFK, opt out of loot, channel member counts, complaints, surveys | S each |
| 3.11 | Server-written item links use 1.12's form; locked loot shows as 1.12's view slot; creature icon names, game object cast bars and the character screen's weapon glow are empty | S |
| 3.12 | Display and log packets: death release location, flying-creature and transport monster moves, spell break/steal/dispel-failed logs, `SMSG_MOTD`, loot list, the character sheet's mana regeneration and spell penetration | S–M |
| 3.13 | Example configs: level cap 60, and auth accepts only 1.12 builds (`auth/config.d:38`) | S |

## Not covered

- **The real client:** nothing ran on it. Points it alone can answer:
  - the quest-mark refresh (3.5);
  - shapeshift models (whether the server must set the display id);
  - monster path offsets;
  - login failure codes.
- **Not compared with the cores:** the update object's values block, party member stats, group list, pet spells,
  trade status, auction lists, battleground and arena packet bodies, and the periodic aura log.
- **Not audited:**
  - threat;
  - the 2.4.0 rule that "non-self % haste spells no longer stack";
  - the XP table row by row;
  - Outland weather;
  - rare-spawn pools;
  - need/greed rules;
  - recipe completeness;
  - old PvP-rank items' requirements.
- **Unclear:** whether haste shortens the global cooldown in 2.4.3. Patch 2.4.0 says so; the classes auditor doubted it.
