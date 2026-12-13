# Patch-notes sweep: version rules still on 1.12's numbers (2026-12-13)

These are rules that patches 2.0–3.3 changed, checked against code that might still run 1.12's numbers on 2.4.3 or
3.3.5a. Sources: patch notes as warcraft.wiki.gg and Engadget's "WoW Archivist" reprints give them, and the clients'
own data. Where a source is only a page summary and not the verbatim text, the item is marked "lead".

## Done

| Rule | Patch | Where |
|---|---|---|
| Breath: 60 s, 3 minutes on 3.3.5a | 3.0.2 | config.d `mirror_timer_breath_max` |
| Pushback: casts +0.5 s for the first two hits; channels −25% of their whole time for the first two; then nothing | 3.0.2 | casting.d `nextPushback` |
| Ghost and wisp speeds from their spells (3.3.5a: 50% and 75%) | 3.3.5a data | death.d `ghostSpeeds` |
| Quest sharing at any distance, not in battlegrounds | 3.0.2 | questhandlers.d `sharedHere` |
| Arena: buffs with 30 s or less left removed at the start, except Invisibility | 3.0.2 | arena.d `started` |
| Four stable slots (the client's StableSlotPrices.dbc) | 3.0.2 | pet.d `maxStableSlots` |
| A tamed beast more than five levels below the hunter comes up to five below | 3.0.2 | pethandlers.d `tameCreature` |
| Riding in the Temple of Ahn'Qiraj | 3.0.2 | import-trinity.py (instance_template 531) |
| Arathi Basin ends at 1600 (warning at 1400, TrinityCore's) | 3.2.0 | arathi.d (Eye of the Storm already had it) |
| Warsong Gulch: 20-minute timer; then most captures, a tie to the side that captured first, none: no winner | 3.2.0 | warsong.d `timeRunsOut` (world states 4247/4248, as the client's WorldStateUI.dbc shows) |
| Arena: no spells with a cooldown over 15 minutes (2.4.3) or of 10 minutes or more (3.3.5a) | 2.x, 3.3.0 | checks.d `usableInArena` |
| A hunter pet needs 5% of a player's experience (a quarter before, as the code had it) | 3.3.0 | pet.d `petXpDivisor` |
| Honorable Defender: +50% honor from kills within 25 yd of a base one's side holds (Arathi, Eye) | 3.2.0 | instances/honorabledefender.d; honor.d `MOD_HONOR_GAIN_PCT` |
| Low-level health and mana regeneration: twice at level 1, normal by 15 | 3.3.0 | player.d `lowLevelRegen` |
| Mage, priest and warlock melee glance like everyone's | 3.3.0 | combat `glanceAmount` |
| Creatures' blows from behind daze players (missing on every version until now); 3.3.5a: none at levels 1–5, half at 6–10 | 1.1.1, 1.2.0, 3.3.0 | combat `dazeChance`, ai.d `mayDaze`; remotespells.d `remoteDaze` for a creature on another node |

| Auction sale mails an hour late | 2.2.0 | postoffice.d `auctionMail` |
| No armor changed during an arena match (EQUIP_ERR_NOT_DURING_ARENA_MATCH); nor in combat on any version (the check had read a constant) | 2.2.0 | inventory.d `canEquip`, arena.d |
| Battleground and arena Dampening (74411, 74410): 10% less healing | 3.3.2 | battlefield.d `battlegroundArrived` |
| Arena start: rage and runic power to 0 | 3.0.8 | battlefield.d `arenaStartsHere` |
| Area damage capped at 10 targets' worth (each of N > 10 hit for 10/N); a player's direct school damage, its targets here and on other nodes counted (those on other nodes, rolled there, uncapped; creatures' casts, weapon-damage areas and ticks too) | 3.3.0 | damage.d `areaCapFactor` |
| Dead 50 times in a battleground: worth no honor for the rest of it | 2.4.0 | combathandlers.d (the copy's deaths) |
| No Need on a greed-only item (Flags2 0x100: Frozen Orbs); the roll window's need button stays offered | 3.3.3 | loothandlers.d `mayNeed` |
| No Marks of Honor from battlegrounds | 3.3.3 | battleground.d `markSpells` |
| Two battleground queues at a time (PLAYER_MAX_BATTLEGROUND_QUEUES) | 3.2.2 | bgqueue.d `usableSlots` |
| Battleground invitations of 40 seconds (20 for one already in a battleground: not told apart) | 3.2.2 | bgqueue.d `inviteTime` |
| Warsong Gulch: who drops a flag may not take it up again for 3 seconds (Recently Dropped Flag) | 2.3.0 | warsong.d |
| Warsong Gulch: both flags carried 10 minutes, Focused Assault on the carriers; 15, Brutal Assault | 2.4.0 | warsong.d `assault` |
| Instance lock extension: a saved ID extended outlasts the reset; an ordinary one expires at it (it locks no more, may be extended again till the next); an expired one goes. In `dmangos_instance_extend` | 3.2.0 | dungeons.d `extendLock`, `carriedPastReset`; grouphandlers.d `CMSG_SET_SAVED_INSTANCE_EXTEND` |
| Random Battleground: a queue (BattlemasterList 32, groups of 5, level 80) whose match goes to whichever of AV, WSG, AB, EotS enough wait for, at random; not with another queue at once (-14, -15); a win 30 kills' worth of honor and 25 arena points the day's first time, 15 after, a loss 5; the same for a Call to Arms battleground, once either way | 3.3.3 | bgqueue.d `updateRandom`; battleground.d `payBonusBattle`; honor.d `firstBonusWinToday` |
| Wintergrasp's queue: all wait until the battle begins, then 120 a side are chosen, level 80 first and at random; it stays open in battle and one leaving is replaced from it at once | 3.2.0 | wintergrasp.d `WintergraspQueue`; worldpvp.d `fillWintergrasp` |

## Already so

- 3.x in the client data: the ghost's run speed +50% (3.0.8: 8326's speed auras, read per version); racial mounts
  open to the faction (3.0.8: the items' allowable races 1101/690); Dungeon Deserter's 30 minutes (3.3.3: 71041);
  saved to a heroic copy only when inside at the kill (3.1.2: dungeons.d `lockHeroicCopy` binds the players there;
  raids bind on entry); hunter pets' 90% less area damage (3.3.0: Avoidance 65220 on skill line 270, the hunter
  pets' line, a family passive here).
- 2.x: crowd control capped at 12 s in PvP (diminishing.d `pvpCapOf`); Alterac Valley's 4-minute captures; 12
  items a letter; reputation discounts of 5% a rank from Friendly; 25 dailies a day; 16 debuff slots (2.4.3).

- Druids and shamans use items in forms: 3.3.5a's potions carry neither the not-shapeshifted bit nor a stance.
- Eye of the Storm at 1600 on 3.3.5a.
- Gathering never fails (3.1.0): RULES-AUDIT row `checkTarget / openLock`.
- Ground mounts swim without dismounting (3.1.0): 3.3.5a's ground mounts carry no "underwater cancels" aura
  interrupt flag (0x80), flying mounts do; the server goes by the flag.
- Badges and emblems to every eligible member (3.1.0): the emblems' item flag 0x800 (multi-drop) makes them free for
  all in loot.d.
- Mana from Intellect and Spirit 40% lower (3.1.0): 3.3.5a's mana comes from its own gtRegenMPPerSpt.
- Wintergrasp (3.0.8 to 3.3.0): three ranks, the siege vehicles' ranks (the engineers' gossip conditions), the
  factories not destructible, the saved time between battles (3.1.0), the southern workshops' capture.
- Mount cast time, Hearthstone cooldown, riding levels and costs: client spell data and trainer data, per version.

## Not done

- 3.2.2: "A new Battleground will not launch until the maximum number of players on each side are in the queue":
  left out on purpose (a small realm's battlegrounds would never start; the templates' minimums stay).

- Wintergrasp: the Vault of Archavon's bosses banishing themselves 10 minutes before a battle (3.1.0; the vault's
  bosses have no scripts here yet); 3.3.3's "internal balance system" needing 2 consecutive defenses (unsourced
  beyond a forum link: which numbers it moves is not known); Against the Odds and Industrial Warfare (3.2.0,
  achievement data).

- 3.3.3's Random Battleground: Strand of the Ancients and the Isle of Conquest are not in its pool (not played here).

- 3.3.3: honor from kills doubled: 3.3.5a's kill honor is TrinityCore 3.3.5's formula; whether it has the doubling in
  it is not known here. Raid buffs at 100 yards (3.3.3) and Silence diminishing returns (3.0.8): the first from the
  spells' radius data, the second there already (diminishing.d).

- Hunter traps arming in 1 s (3.0.2): a lead only, and 3.3.5a's trap objects say 2 s (data 7).
- Totem range 30 yd and all totems physical (3.0.2): leads; the totems' spells carry their radius.
- 3.1.0: the Hearthstone at 30 minutes (data); alternate-currency refunds within 2 hours; taunts sharing one
  diminishing category (no taunt diminishing returns exist yet; TrinityCore keeps them to creatures flagged for it).
- 3.2.0: Arathi and Eye capture time 8 s (the banner spell's cast); battleground experience for objectives (its
  amount unsourced; kills give none, as the patch says: battleground.d) and the opt-out; mounts' cast time (data);
  dodge and parry rating changes (data, gtCombatRatings); Replenishment 1% over 5 s (data).
- 3.3.0: knockbacks don't dismount (they don't on any version here; whether 1.12's and 2.4.3's should is
  unsourced); taunt diminishing returns (immune after 5,
  −35% each). (Knockbacks: "Knockbacks no longer dismount players", 3.3.0, as all versions here do.)
