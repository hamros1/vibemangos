# What TBC Classic and Wrath Classic changed, and what we can take

Two halves:
- **Class and spell changes:** from the games' own tables, against our clients' DBC files, in this directory:
  - `tbc-classic-2.5.4.md`
  - `tbc-anniversary-2.5.6.md`
  - `wrath-classic-3.4.5.md`
  - `wrath-titan-3.80.2.md`

  They are made by `tools/forever/diff.py` and `tools/forever/dbc2csv.py`.
- **System and content rules:** below, from Blizzard's patch notes and the wikis, 2026-12-10. Items marked
  "(uncertain)" rest on one fan source.

Tags:
- **server**: works on the unmodified 2.4.3 / 3.3.5a client.
- **partial**: the server can do it, but the client's tooltip or UI won't match.
- **client**: needs UI or art these clients lack.

## Class and spell changes

**TBC Classic and TBC Anniversary.** Few balance changes; the content was re-released, not redesigned:
- **The cross-faction seals.** Alliance gets Seal of the Martyr and Horde gets Seal of Corruption, as new ids
  (348700, 348704). **Server:** the other faction can be taught 2.4.3's own Seal of Blood (31892) or Seal of
  Vengeance (31801) instead. The behaviour is the same and the client already knows the spells.
- Spiritual Attunement is learned at 18 instead of 66.
- The rest is mostly attribute-flag differences of the modern engine.

**Wrath Classic 3.4.5.** Number changes on a few spells per class (druid, warlock and paladin the most) and a few new
spells. Many "reworks" are the modern engine's format, not balance (see the note at the top of the survey).

**Wrath Titan 3.80.2.** A real rebalance, with numbers in every class. Examples:
- Enrage and Blood Frenzy doubled.
- The Art of War 13/25%.
- Last Stand on a 3-minute cooldown.
- Sweeping Strikes 10 charges.

It also has new talents, such as Retribution's Light's Verdict and Beseech the Light.
- **Partial:** our 3.3.5a server reads spells from the client's Spell.dbc, so number changes need a server-side
  override, and the tooltips keep the old values.
- **Client:** new talents need a patched client, as for Forever.

## System and content rules

### TBC Classic (2.5.x) and TBC Anniversary (2.5.5/2.5.6)

| Change | Tag |
|---|---|
| Content phases (P1 Kara/Gruul/Mag ... P5 Sunwell), attunements doable early | server |
| Tuning "harder by default": later boss nerfs not applied | server |
| Sunwell: no attunement, all six bosses from the start | server |
| 2.5.4: no Hyjal/BT attunement, heroic keys at Honored | server |
| Extra tier tokens from earlier tiers' bosses (2, then 3) | 2.4.3's own data: Gruul's and Magtheridon's Lairs, Serpentshrine Cavern and Tempest Keep bosses already drop three, the count Classic reached in 2.5.3 |
| Badge catch-up: Badges from Kazzak, Doomwalker, Kara/Gruul/Mag/SSC/TK; their loot BoE; Primal Nether / Nether Vortex not soulbound | server |
| All heroic bosses may drop epic gems; epic JC designs at Indormi | server: gems `heroic_epic_gem_percent`; the designs are 2.4.3's own: Indormi (23437) sells the 26 whose item data asks for Scale of the Sands (Friendly to Revered), the other 8 drop |
| Seal of Blood / Vengeance for both factions (see above) | server |
| Drums: Tinnitus debuff, one Leatherworker's drums per group (uncertain whether 2.4.3 has the spell) | server / partial |
| No spell batching | server |
| Outland buffs removed on entering an instance | server |
| Profession-only enchants and gems stop working when the profession is dropped | server |
| Level 65 for Shattered Halls and Steamvault; Expert Riding for Botanica, Mechanar, Arcatraz; level 70 for heroics | server |
| Less XP with a large level gap in the group; harder-to-kite dungeon mobs (anti-boost) | server |
| Arena: roster twice the bracket; banned items (Mind Quickening Gem, Nigh-Invulnerability Belt, ...) | server (partial: no tooltip) |
| Season 4 personal-rating requirements per slot | server |
| Same-faction battlegrounds (except Alterac Valley) | server: `same_faction_battleground_seconds` (free-for-all inside, as the arenas; the client still shows each player's own faction) |
| Level-58 boost | server: `character_boost` (`.character boost`; 70 on 3.3.5a) |
| 2-hour trade of raid loot among eligible looters | partial on 2.4.3 (no timer tooltip; check the trade window) |
| Limited-supply recipes unlimited; cooking/fishing dailies from launch | server: recipes `unlimited_vendor_recipes`; the dailies are 2.4.3's own, open from the start |
| **Anniversary:** account-wide attunements; alts' heroic keys at Friendly | server |
| **Anniversary:** raid-wide Bloodlust/Heroism, Sated reset on kill or wipe | partial (tooltip says party) |
| **Anniversary:** arena 1500 start with a weekly paid reset; rating only for shoulders/weapons; cheaper PvP gear; dampening | server: 1500 is 2.4.3's own; shoulders and weapons by `arena_rating_by_slot` in the Anniversary preset. Not built: the paid reset and dampening (Blizzard's PTR notes for them are gone; only players' reports remain) |
| **Anniversary:** more Terocone nodes, faster respawn | server |
| **Anniversary:** instant same-account mail (we already have it), Services channel, guild-leader dethrone, faction-balance lock | server |
| Dual spec on 2.4.3 (and 1.12: Anniversary realms, WoW Forever) | server: `dual_spec_level` (40), `dual_spec_gold` (50), bought and switched at a class trainer (no UI) |
| Buff-cap removal, Edit Mode, retail UI | client |

### Wrath Classic (3.4.x)

| Change | Tag |
|---|---|
| **Titan Rune dungeons** (Alpha/Beta/Gamma), started from a device at a heroic: enemies +30/40/70% damage and +100% up to +880% health by rune; per-dungeon rune affixes; tiered loot (Naxx-10/Ulduar-10/ToC-25 quality), Sidereal Essence, Defiler's Scourgestones, a role buff from a Warden | server, partial: Alpha and Beta, with 3.3.5a's own aura and loot (`titan_rune_protocol`); Gamma, the affixes and the new items need reused ids |
| Emblem economy: heroics drop the previous tier's emblem, the daily the current; weekly raid quest 10 Frost + 5 Triumph; 10 and 25 drop the same emblem | server |
| Naxxramas tuned up; Ulduar at its pre-nerf tuning | server |
| Higher item levels for Ulduar and Conquest items and Season 6 | partial (the client's item cache) |
| ToC: Normal and Heroic share a lockout and can be switched; no prerequisite for Grand Crusader | server (switching: partial, uncertain) |
| ICC: all wings open; the 5% buff every 2 weeks up to 30%; easier Shadowfrost Shards | server |
| Onyxia at 80, with Zidormi for the old one | server |
| Cooldowns and Sated reset at an encounter's end (except Army, Lay on Hands, elementals, ...) | server |
| First Death Knight per account without a level-55 character | server |
| Arena without teams (personal rating only) | server: `teamless_arena` (partial: the UI is team-based, so each player's rating shows as a team of its own) |
| Wintergrasp as a queued, instanced battle | partial (heavy) |
| Anti-boost: XP penalty, slow- and CC-immune mobs when boosted, pickpocket cap | server |
| Mount speed by riding skill; flying mounts on the ground; Titansteel and the cloth cooldowns removed; account-wide mounts and pets (taught at login) | server (partial: tooltips) |
| Collections UI | client |

### Wrath Titan Reforged (China, 3.80)

A raid rush over Classic, TBC and Wrath:
- One random raid each week, at a single 25-player difficulty, rescaled to 80.
- Unified currency (Titanic Ember and Fragment).
- World bosses whose loot scales with the number of players.
- No resilience; faster levelling.

| Change | Tag |
|---|---|
| Weekly raid rotation, dynamic world-boss loot, currency unification, XP rate | server (not built: warcraft.wiki.gg and Icy Veins report the shape (a random raid each week, Titan Embers in place of the emblems) but not the world-boss loot scaling, the ember amounts or the XP rate) |
| Old raids rescaled to 80 | server (large; not built: no numbers for the rescale) |
| Redesigned tier sets, new currencies | client (partial with reused items) |

## The most valuable for us

1. Account-wide attunements and alts' heroic keys at Friendly (2.4.3).
2. Titan Rune dungeons (3.3.5a).
3. The emblem economy (Wrath) and badge catch-up (TBC).
4. Encounter-end resets: raid-wide Bloodlust with Sated reset, cooldowns.
5. Anti-boost and anti-bot rules.
6. The arena rule package.
7. Raid access and lockout rules (Sunwell, ICC, ToC).
8. A phase framework, with attunements dropped in later phases.
9. Loot trading on 2.4.3.
10. The realm conveniences:
    - Services channel, dethrone, faction lock
    - first DK per account
    - account-wide mounts on 3.3.5a
    - riding-skill speeds

## Built (opt-in: `classic_changes` in the world configuration)

Every rule is off unless switched on. You can switch rules on one by one, or with a `preset`:
- `tbc-classic` and `tbc-anniversary` on 2.4.3
- `wrath-classic` on 3.3.5a

| Key | Rule | Client |
|---|---|---|
| `services_channel` | Every character joins "Services" at login. The server owns the channel: no owner, no password, joins not announced. | 1.12, 2.4.3, 3.3.5a |
| `guild_dethrone_days` | The guild's highest-ranked member to log in takes over from a master who has been offline that many days; the old master becomes an officer. Presets use 90 (retail's figure). | all |
| `faction_balance_percent` | On a PvP realm, a faction above this share of the realm's level 10+ characters takes no new character from an account without one of that faction there. Presets use 60 (our figure; Blizzard published none). | all |
| `death_knight_without_level` | Death Knight creation without a level-55 character; still one per realm. | 3.3.5a |
| `account_mounts` | At login, every mount and companion another character of the account knows on the realm, if this character's race and class may have it (class mounts excluded). | 3.3.5a |
| `raid_wide_bloodlust` | Bloodlust and Heroism reach the whole raid in range and leave a 10-minute Sated. A Sated player takes no other, until a boss is killed or wiped on; that also readies Bloodlust and Heroism again. 2.4.3 has no Sated spell, so the server keeps it unseen. | 2.4.3 |
| `encounter_reset_cooldown_minutes` | When a boss is killed or wiped on, cooldowns of at least this many minutes (the spell's own or its category's) end. Blizzard confirms "long cooldowns" reset at encounter end but gives no figure; the preset's 3 minutes is ours. | 3.3.5a |
| `dungeon_entry_rules` | Entry needs level 65 for the Shattered Halls and the Steamvault, and Expert Riding for the Botanica, the Mechanar and the Arcatraz. Only fan sites report this rule; Blizzard's notes don't mention it. | 2.4.3 |
| `profession_ring_enchants` | The enchanter-only ring enchants (Striking, Spellpower, Healing Power, Stats) work only while the wearer knows Enchanting. Only fan sites report this rule. | 2.4.3 |
| `boost_xp_level_gap`, `boost_xp_percent` | A group kill in a dungeon or raid gives a member this many levels or more below the group's highest member only `boost_xp_percent` of its share. Blizzard only said "greatly reduced", with no figures; the presets' gap of 10 levels and 10% are ours. | all |
| `boost_crowd_control_immunity` | A dungeon creature tapped by a group whose levels are `boost_xp_level_gap` or more apart ignores crowd control and slows (charm, disorient, fear, root, sleep, snare, stun, freeze, knockout, polymorph, banish, shackle, horror, daze, sap) until it resets. The only source is players' reports; Blizzard gave no details. | all |
| `pickpockets_per_hour` | At most this many pickpockets an hour per character, counted since login; beyond that the game answers "already pickpocketed". The Wrath preset's 300 is our figure; no number was ever published. | all |
| `same_faction_battleground_seconds` | Same-faction battlegrounds, per Blizzard's 2021 forum posts: the two factions are matched first. If a side's first group has waited this many seconds and the other faction is too few for a team, later groups of the waiting faction fill the other side and play from its base. Everyone in such a copy is free-for-all, as in the arenas: each team's raid stays friendly. Alterac Valley never mixes. The TBC Classic preset waits 120 seconds; Blizzard said only "a short time". | all |
| `unlimited_vendor_recipes` | A vendor's limited-supply recipe is sold without limit and binds when bought, so it can't be resold. This was Burning Crusade Classic's launch rule, as Blizzard's clarification was reported (we have no Blizzard post of it). Any other source of such a recipe binds it too. The TBC Classic preset turns it on. | all |
| `heroic_epic_gem_percent` | Each heroic dungeon boss drops one of the six raw epic gems at this percent, from 2.5.3's notes: "All dungeon bosses now have a chance to drop epic gems in Heroic difficulty". The figure is ours; Blizzard gave none. The TBC Classic preset uses 5%. | 2.4.3 |
| `character_boost` | `.character boost` takes the selected player to 58 (2.4.3) or 70 (3.3.5a), with the contents of Blizzard's announcements. 2.4.3 gets green gear, four Huge Brown Sacks, Apprentice Riding and the race's mount; not for blood elves or draenei. 3.3.5a gets green gear, four Draenic Leather Packs, Expert Riding, the race's epic mount and its side's Golden Gryphon or Tawny Wind Rider; not for Death Knights. Both raise weapon skills to the level and give flight paths (Azeroth's; on 3.3.5a Outland's too) and some gold. Ours: the gear is the best green of fixed stats from quests or loot for the class's usual role, within ten levels; plate or mail and the weapons are taught; Defense rises too; the gold is 20 or 100; the race's capital goes to Friendly. The character stays where it is. Both presets turn it on. | 2.4.3, 3.3.5a |
| `titan_rune_protocol`, `titan_rune_players`, `titan_rune_health_percent`, `titan_rune_damage_percent` | Titan Rune dungeons. A Mysterious Device stands at every Wrath heroic's entrance (`import-trinity.py` places it). Once everyone in the dungeon has used it, and at least `titan_rune_players` (5, as on Wrath Classic), the protocol begins: 1 Alpha, 2 Beta. Its creatures take Emergency Mode (3.3.5a's own aura) at the protocol's health and damage. Each boss also drops one more epic, from 10-player Naxxramas and Sartharion (Alpha) or 10-player Ulduar (Beta). The defaults: Alpha +100% health and +30% damage, Beta +40% damage, as players reported them; Beta's +200% health is ours. The Wrath preset turns on Beta. Not built: each dungeon's own rune effects, Gamma, Sidereal Essence and the Scourgestones (no 3.3.5a items for them). A protocol ends at a restart. | 3.3.5a |
| `icecrown_buff_percent`, `icecrown_buff_ramp_start` | Inside Icecrown Citadel, Hellscream's Warsong (Horde) or Strength of Wrynn (Alliance) at 5% to 30%: 3.3.5a's own spells. With a ramp start (Unix time), the buff grows as on Wrath Classic: 5% from that day, then 5% more every two weeks, up to 30%. The preset leaves it off, because only the realm knows its start. | 3.3.5a |
| `account_attunements` | An entry's quest, item or heroic key held by any of the account's characters counts for all of them (TBC Anniversary). The account's quests and items are read at login. On our 2.4.3 world this covers the heroic keys, the Caverns of Time chain, Magisters' Terrace heroic, Onyxia's amulet, and the Molten Core, Blackwing Lair and Naxxramas quests. Alts buying heroic keys at Friendly isn't built: with the keys shared, no alt needs one. | all |
| `content_phase` | Burning Crusade Classic's phases, 1 to 5. What's not out yet can't be entered: SSC and TK from phase 2, Hyjal and the Black Temple from 3, Zul'Aman from 4, the Sunwell and Magisters' Terrace from 5. The heroic keys need no phase rule: our 2.4.3 data already sells them at Honored, as 2.5.4 did. The attunements that Classic dropped in later phases (Karazhan's key, SSC/TK, Hyjal/BT) aren't in our world's entry data, so every phase plays as if they were already dropped. | 2.4.3 |
| `badge_catch_up` | Doom Lord Kazzak and Doomwalker drop this many Badges of Justice. The preset's 2 is our figure. The rest of Classic's catch-up is already in 2.4.3's own data: every raid boss drops badges, the world bosses' loot is Bind on Equip, and Primal Nether and Nether Vortex don't bind. | 2.4.3 |
| `arena_item_bans` | In an arena, the items patch 2.5.3 barred can't be used and their procs don't fire: Mind Quickening Gem, Nigh Invulnerability Belt, Gnomish Net-o-Matic Projector, Dazzling Longsword, Silent Fang, Skull of Impending Doom. Using one gives "can't do that right now". | 2.4.3 |
| `arena_rating_by_slot`, `arena_rating_shoulders`, `_weapons`, `_head`, `_chest`, `_legs`, `_other` | An item bought with arena points asks the personal rating of its slot instead of the data's own; 0 means none. Classic's Season 1 asked only shoulders (2000) and weapons (1850, later 1700); its Season 4 beta notes gave shoulders 2200, weapons 2050, head 1700, chest 1600, legs 1550. The Anniversary preset sets weapons to 1700 (Blizzard, February 2026: "PvP weapons ... only require 1700 rating") and shoulders to 2000 (Classic's Season 1; Blizzard gave no Anniversary figure). The client's tooltip still shows its own data's requirement. | 2.4.3 |
| `teamless_arena` | 3.3.5a, Wrath Classic's arena without teams: any group of the right size queues rated, and each player is rated on its own. Its matchmaking rating is the members' average. Since the client's arena interface shows teams, each player at the level cap gets a one-person team of each size at login, called "Name 2v2" (and so on). Its rating is the player's, results move it against the other side's rating, and the week's points come from it (10 games). No charters are sold and nobody can be invited. In a match, a side shows its leader's team name. |
| `raid_loot_trading` | An item that binds on pickup, looted from a creature in a dungeon or raid by a group, may be traded for two hours to another member who could have looted it. Meanwhile the client sees it unbound, while the server still keeps it from mail, auction and the guild bank. A server restart ends the window. 3.3.5a's own loot-trading packets aren't used, so the 3.3.5a client shows no timer. | all |
| `riding_skill_mount_speed` | Mounts run and fly as fast as the riding skill allows: 60/100% ground; 150/280% flying; a 310% mount keeps 310%. Flying mounts can be used, and run, where flying is not allowed, except in Dalaran's no-fly area and Wintergrasp. | 3.3.5a |

An encounter ends when a boss dies, or when a boss that was fought resets. A boss is a dungeon or raid creature of boss rank, or one that binds the copy when killed. The encounter's own script is not asked.

Unlearning any profession now re-reckons the stats of what is worn. Without that, an enchanter's or jewelcrafter's own enchants kept working until the next change of gear; this applies to 3.3.5a's own requirements too.

Raid access (step 7 in the list above):
- **Sunwell all open, ICC all wings open:** already so on our servers. No Sunwell or ICC encounter scripts exist, so nothing gates them.
- **ToC Normal and Heroic sharing a lockout and switching:** waits for Trial of the Crusader's scripts. Without them, a heroic copy plays the same as a normal one.

- **Onyxia at level 80:** already so on 3.3.5a. Her level-80 encounter is patch 3.2.2's own (she is level 83 in our world); Wrath Classic only delayed it to 3.4.2. The level-60 version through Zidormi isn't built: 3.3.5a has no data for it.
- **ToC's shared lockout:** Blizzard's 3.4.2 notes give the rule. Normal and Heroic share a lockout and may be swapped within the same raid size, even boss by boss. 10 and 25 stay separate. The requirement to clear Normal before Heroic was removed, and our server never had it. Building the rule still waits for ToC's scripts.

Not built, for lack of any definition:
- "Outland buffs purged on entering an instance": no source names the buffs.
- Anniversary's "more Terocone nodes, faster respawn": the developer note (relayed from the TBC Anniversary PTR
  announcement) gives no numbers or places.
- Wrath Classic's "Naxxramas tuned up": the developer update (June 2022) says only that its monsters' health and
  damage go up; no number was published.

Already so, with no rule needed:
- TBC Classic's "cooking and fishing dailies from launch": 2.4.3's data has them, and `content_phase` gates only the
  raids, so they are there from the start.

Titansteel, Ebonweave, Moonshroud and Spellweave: neither the 3.3.5a client data nor our server has a cooldown for them (the original's was server-side). 3.4.3's "no cooldown, made anywhere" is therefore already how they behave. The original cooldown is a fidelity gap to close, with this rule kept as its switch.
