plate('Character', 'inventory', 'Items', { src: 'world/character/inventory.d world/character/itemhandlers.d', doc: 'ARCHITECTURE.md', see: 'loot writes vendors' })
.flow('Moving one item', `
c 0,0 Client drags :client
q 1,0 canStore / canEquip? :ask
m 2,0 store, equip, swap :hot
u 3,0 Tell client|one update
d 3,1 Save rows + gold|one transaction :db
e 1,1 Error shown :stop
c > q
q > m : yes
q > e : no
m > u
m > d
`)
.flow('A position is one number', `
p 0,0 ushort
h 1,-0.5 High byte|which bag
l 1,0.5 Low byte|which slot
p > h
p > l
`);
plate('Character', 'stats', 'Stats', { src: 'world/character/stats.d world/character/player.d', doc: 'FORMULAS.md', see: 'inventory auras melee' })
.flow('Added up again after every change', `
b 0,0 Race, class, level
i 0,1 Worn items
a 0,2 Auras, talents
s 1,1 stats.d :hot
h 2,0 Health, mana
c 2,1 Crit, dodge, parry
d 2,2 Damage, armor
b > s
i > s
a > s
s > h
s > c
s > d
`);
plate('Character', 'experience', 'Experience', { src: 'world/character/experience.d world/character/loothandlers.d world/character/exploration.d', doc: 'ARCHITECTURE.md', see: 'loot quests damage' })
.flow('Three ways up', `
k 0,0 Kill
q 0,1 Quest
e 0,2 New area
g 1,0 Share in group
r 2,0 Rested bonus
x 3,1 giveXP :hot
l 4,1 Level up?|stats, talents
k > g
g > r
r > x
q > x
e > x
x > l
`);
plate('Character', 'loot', 'Loot', { src: 'world/character/loot.d world/character/loothandlers.d', doc: 'ARCHITECTURE.md', see: 'experience groups inventory' })
.flow('A corpse is filled', `
d 0,0 Creature dies
t 1,0 Loot table
e 2,-1 Entries|each rolls alone
g 2,0 Groups|at most one
r 2,1 References|another table
l 3,0 Loot :hot
d > t
t > e
t > g
t > r
e > l
g > l
r > l
`)
.flow('Who may take it', `
l 0,2 Loot :hot
f 1,0 Free for all
r 1,1 Round robin
m 1,2 Master
g 1,3 Group loot
n 1,4 Need before greed
a 2,0 Anyone
t 2,1 Whose turn, then all
h 2,2 Master hands out
w 2,3.5 Roll, 60 s
l > f
l > r
l > m
l > g
l > n
f > a
r > t
m > h
g > w
n > w
`);
plate('Character', 'quests', 'Quests', { src: 'world/character/quests.d world/character/questhandlers.d', doc: 'ARCHITECTURE.md', see: 'npcs experience scripts' })
.flow('States of one quest', `
n 0,0 Not taken :state
i 1,0 In log :state
c 2,0 Complete :state
r 3,0 Rewarded :state
f 1,1 Failed :state
n > i : accept
i > c : goals met
c > r : hand in
i > f : time out, died
i > n : abandon
`)
.flow('What counts', `
k 0,0 Kill
i 0,1 Item gained
u 0,2 Object used
s 0,3 Script credit
l 1,1.5 Quest log|counters :hot
c 2,1.5 All full? :ask
d 3,1.5 Complete
k > l
i > l
u > l
s > l
l > c
c > d : yes
`);
plate('Character', 'talents', 'Talents and skills', { src: 'world/character/talenthandlers.d world/character/professions.d world/character/enchanting.d', doc: 'GAMEPLAY.md', see: 'stats spells' })
.roll('Learning a talent needs', `
A point|level 10 up
Its class
5 per row|points above
What it needs|learned first
Learned!|old rank goes
`)
.roll('Crafting needs', `
Recipe|known
Focus near|anvil, fire
Tools|in bags
Reagents|in bags
Made!|skill may rise
`);
plate('Character', 'npcs', 'Talking to NPCs', { src: 'world/creatures/npcdata.d world/creatures/npchandlers.d world/data/conditions.d', doc: 'ARCHITECTURE.md', see: 'quests vendors scripts' })
.flow('Gossip', `
h 0,1 Hello :client
n 1,1 Near enough,|has the flag? :ask
s 2,0 Script menu >scripts
m 2,1 Options whose|condition fits
t 3,0 Trainer
v 3,1 Vendor >vendors
q 3,2 Quests >quests
b 3,3 Bank, inn, flight >taxi
h > n
n > s : script
n > m : yes
m > t
m > v
m > q
m > b
`);
plate('Character', 'vendors', 'Vendors', { src: 'world/character/itemhandlers.d world/character/durability.d', doc: 'ARCHITECTURE.md', see: 'inventory npcs' })
.flow('Gold and goods', `
p 0,1 Player :client
b 1,0 Buy
s 1,1 Sell
r 1,2 Repair
l 2,0 Limited stock|kept per creature
k 2,1 Buyback slots
d 2,2 Durability back
p > b : gold
p > s : item
p > r : gold
b > l
s > k
k > p : bought back
r > d
`);
plate('Character', 'reputation', 'Reputation', { src: 'world/character/reputation.d world/character/reputationhandlers.d', doc: 'ARCHITECTURE.md', see: 'quests vendors' })
.flow('A gain spreads', `
k 0,0 Kill
q 0,1 Quest
c 1,0.5 change() :hot
s 2,0 Spillover|allied factions
r 2,1 New rank?
w 3,1 War or peace
t 3,0 Tell client
k > c
q > c
c > s
c > r
r > w
s > t
w > t
`);
plate('Character', 'death', 'Player death', { src: 'world/character/death.d world/character/corpse.d', doc: 'ARCHITECTURE.md', see: 'damage maps' })
.flow('Back to life', `
a 0,0 Alive :state
c 1.2,0 Corpse :state
g 2.4,0 Ghost :state
a > c : health 0
c > g : release|or 6 minutes
g > a : corpse, healer, spell
c > a : resurrected
`);
plate('Character', 'taxi', 'Flights', { src: 'world/character/taxihandlers.d world/character/taxi.d', doc: 'GAMEPLAY.md', see: 'movement' })
.flow('A flight', `
t 0,0 Talk: node known
p 1,0 Pay
m 2,0 Mount
f 3,0 Fly, 32 yards/s :hot
l 4,0 Land
d 3,1 Place saved|as it goes :db
t > p : choose
p > m
m > f
f > l
f > d
d ~> f : log back in
`);
