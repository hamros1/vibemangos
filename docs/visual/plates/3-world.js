plate('World', 'maps', 'Maps and sight', { src: 'world/core/map.d world/core/grid.d store.d world/core/spawner.d', doc: 'ARCHITECTURE.md', see: 'terrain movement spawns' })
.flow('A player walks', `
m 0,1 Player moves :hot
c 1,0 New cell?|66.67 yards
t 1,2 10 yards since|last look? :ask
l 2,0 Load its spawns >spawns
n 2,2 Who is within|100 yards?
i 3,1 New: create block
o 3,2 Same: nothing
g 3,3 Gone: out of range
m > c
m > t
c > l : first visit
t > n : yes
n > i
n > o
n > g
`)
.flow('A cell', `
u 0,0 Unloaded :state
l 1.4,0 Loaded :state
u > l : player comes near
l > u : nobody near,|no fight, no corpse
`)
.flow('How far a message goes', `
p 0,1 Player :hot
s 1,0 Say: 25 yards
e 1,1 Emote: 25 yards
y 1,2 Yell: 300 yards
v 1,3 Moves: all who see
p > s
p > e
p > y
p > v
`);
plate('World', 'movement', 'Player movement', { src: 'world/session/movementhandlers.d world/character/moveorders.d world/character/teleport.d', doc: 'ARCHITECTURE.md', see: 'maps creature-move' })
.seq('Walking', `
c=Client | s=Server | o=Others
c > s : MSG_MOVE_*
s . check speed, fall
s > o : same move, plus who
s ~> c : too far? put back
`)
.seq('Teleport to another map', `
c=Client | s=Server | m=New map
s > c : transfer pending
s . leave old map
s > c : new world
c . loading screen
c > s : ready
s > c : login packets
s > m : player added
`);
plate('World', 'terrain', 'Ground, walls, water', { src: 'world/core/terrain.d vmap/maptree.d vmap/bih.d navigation.d mapfile.d', doc: 'ARCHITECTURE.md', see: 'extract creature-move' })
.flow('Three questions, three files', `
q1 0,0 How high? :ask
q2 0,1 Can I see it? :ask
q3 0,2 How do I get there? :ask
m 1,0 maps|128 x 128 squares :file
v 1,1 vmaps|buildings, doodads :file
n 1,2 mmaps|walkable mesh :file
a 2,0 Ground or floor
b 2,1 Ray hits a wall?
c 2,2 Up to 74 corners
d 3,1 + doors, lifts >gameobjects
q1 > m
q2 > v
q3 > n
m > a
v ~> a : floors
v > b
n > c
d > b
`);
plate('World', 'spawns', 'Spawns and respawns', { src: 'world/core/spawner.d world/objects/pools.d world/creatures/deaths.d world/creatures/factory.d world/objects/factory.d', doc: 'ARCHITECTURE.md', see: 'maps events' })
.roll('A spawn comes up unless...', `
Lent|to another node
Dead|or waiting
Event off|not its time
Group|not chosen
Pool|not rolled
Made!|level, model
`)
.flow('Death and return', `
a 0,0 Alive :state
d 1,0 Dead|corpse :state
g 2,0 Gone :state
r 2,1 Respawn time|saved :db
a > d : killed
d > r
d > g : corpse timer
g > a : time reached|cell loaded
`);
plate('World', 'gameobjects', 'Game objects', { src: 'world/objects/gameobject.d world/objects/gameobjecthandlers.d world/objects/respawns.d', doc: 'ARCHITECTURE.md', see: 'loot spawns transports' })
.flow('Using one', `
u 0,1 Player uses it :hot
s 1,1 Script first? :ask
k 2,1 What type?
d 3.6,-0.5 Door: opens
c 3.6,0.5 Chest: loot >loot
g 3.6,1.5 Goober: quest, event
t 3.6,2.5 Trap: casts
x 1,0 Script answers >scripts
u > s
s > x : consumes
s > k : no
k > d
k > c
k > g
k > t
`)
.flow('Its life', `
r 0,0 Ready :state
a 1,0 Activated :state
j 2,0 Just deactivated :state
z 3,0 Removed :state
r > a : used
a > j : timer
j > r : reset
j > z : used up
z > r : respawn
`);
plate('World', 'transports', 'Ships and lifts', { src: 'world/objects/ships.d world/objects/transports.d world/objects/elevators.d', doc: 'ARCHITECTURE.md', see: 'movement gameobjects' })
.flow('The clock says where', `
w 0,0 Wall clock
p 1,0 Taxi path schedule
m 2,0 Which map? :ask
s 3,0 Same: show to all
n 3,1 Other: move ship
c 4,1 Passengers cross too
w > p
p > m
m > s
m > n
n > c
`);
plate('World', 'events', 'World events', { src: 'world/events/gameevents.d world/events/wareffort.d world/events/scourge.d world/events/worldpvp.d world/events/weather.d', doc: 'GAMEPLAY.md', see: 'spawns services' })
.flow('A holiday', `
c 0,0 Clock
e 1,0 In its window? :ask
s 2,-0.5 On: its spawns in
h 2,0.5 Off: its spawns out
c > e : start, length
e > s : yes
e > h : no
`)
.flow("The Ahn'Qiraj war effort", `
g 0,0 Gathering|30 counters :state
t 1,0 Carrying|5 days :state
b 2,0 The gong :state
w 3,0 War|10 hours :state
d 4,0 Done :state
g > t : all full
t > b
b > w : rung
w > d
`)
.flow('A plaguelands tower', `
h 0,0 Horde|end 0 :state
n 1.3,0 Neutral band :state
a 2.6,0 Alliance|end 100 :state
n > h : more Horde near
n > a : more Alliance near
a > n : pushed back
h > n : pushed back
`)
.flow('Weather', `
t 0,0 Every 10 minutes
s 1,0 Season's chances
r 2,0 Rain, snow,|storm or fine
p 3,0 Players in zone
t > s
s > r : roll
r > p : told
`);
