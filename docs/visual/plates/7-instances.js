plate('Creatures', 'ai', 'Creature AI', { src: 'world/creatures/ai.d world/creatures/eventai.d world/creatures/senses.d world/creatures/linking.d', doc: 'ARCHITECTURE.md', see: 'threat scripts creature-move' })
.flow('What drives it', `
c 0,1 Creature
q 1,1 Has a D script? :ask
d 2,0 D script >scripts
e 2,1 EventAI rows :db
n 2,2 Just fights
a 3,1 CreatureAI :hot
m 4,0 Move >creature-move
s 4,1 Cast >spells
w 4,2 Swing >melee
c > q
q > d : yes
q > e : rows exist
q > n : neither
d > a
e > a
n > a
a > m
a > s
a > w
`)
.flow('Packs', `
m 0,0 Master :hot
s 1.5,0 Linked creature
m > s : I am attacked: join
s > m : I am attacked: help
`);
plate('Creatures', 'creature-move', 'Creature movement', { src: 'world/creatures/motion.d world/objects/spline.d navigation.d', doc: 'ARCHITECTURE.md', see: 'terrain ai' })
.flow('Decide once, tell once', `
g 0,0.5 Generator|wander, waypoints,|chase, home
p 1,0.5 Path :ask
n 2,0 Mesh: corners >terrain
l 2,1 No mesh: straight
s 3,0.5 Spline :hot
c 4,0 Clients draw it
f 4,1 Server follows|every 400 ms
g > p
p > n
p > l
n > s
l > s
s > c : one message
s > f
`);
plate('Creatures', 'scripts', 'Scripts', { src: 'scripting/registry.d scripting/state.d scripting/schedule.d scripting/api.d world/creatures/scripthost/package.d', doc: 'SCRIPTING.md', see: 'ai dungeons' })
.flow('A wall between script and server', `
s 0,0 Boss script|a plain struct
x 1,0 Context
h 2,0 Host interface
c 3,0 Server rules :hot
e 1,1 Event|hit, died, step
p 0,1 Schedule|steps as data
d 2,1 State bytes
b 3,1 Database, or|next node :db
s > x : castSpell(...)
x > h
h > c : checked
c > e : raises
e > s : on(...)
s > p : every 9 s
s > d : saved
d > b
`)
.flow('Found while compiling', `
u 0,0 @creature("name")
r 1,0 Registry|sorted table
n 2,0 ScriptName row :db
m 3,0 Match at start-up
u > r : static foreach
r > m
n > m
`);
plate('Instances', 'dungeons', 'Dungeons', { src: 'world/instances/dungeons.d world/instances/scripthost.d', doc: 'ARCHITECTURE.md', see: 'scripts regions' })
.flow('Which copy?', `
e 0,0 Entrance
k 1,0 Level, key, quest? :ask
b 2,0 Bound already? :ask
o 3,-0.5 That copy
n 3,0.5 New copy
s 4,0 Copy :hot
d 4,1 Dead, script,|binds :db
x 1,1 Refused :stop
e > k
k > b : yes
k > x : no
b > o : yes
b > n : no
o > s
n > s
s > d : saved
`)
.flow('Life of a copy', `
r 0,0 Running :state
e 1.3,0 Empty :state
g 2.6,0 Unloaded :state
r > e : last one leaves
e > r : someone enters
e > g : delay over
`);
plate('Instances', 'battlegrounds', 'Battlegrounds', { src: 'world/instances/bgqueue.d world/instances/battleground.d world/instances/warsong.d world/instances/arathi.d world/instances/alterac.d world/instances/arena.d', doc: 'SERVICES.md', see: 'services pvp' })
.seq('Into a match', `
p=Player | q=Queue service | b=Match node
p > q : join
q . enough of both sides
q > p : invited (80 s)
p > q : accept
q > p : which node, copy
p > b : moves there
b . 2 minute countdown
b > p : doors open
b . fight
b > p : over, 2 minutes
b > p : sent back
`)
.flow('How to win', `
w 0,0 Warsong Gulch
a 0,1 Arathi Basin
v 0,2 Alterac Valley
r 0,3 Arena (2.4.3 on)
w1 1.3,0 3 flags
a1 1.3,1 2000 resources
v1 1.3,2 Kill the general
r1 1.3,3 Last side alive
w > w1
a > a1
v > v1
r > r1
`);
plate('Instances', 'meetingstone', 'Meeting stones', { src: 'world/social/meetingstone.d', doc: 'GAMEPLAY.md', see: 'groups dungeons' })
.flow('Filling a party (1.12)', `
p 0,0 Player at stone :client
r 1,0 Roles|from class
q 2,0 Waiting
m 3,0 Once a second:|match
f 4,-0.5 Join a party|that needs you
n 4,0.5 5 alone:|new party
p > r
r > q
q > m
m > f
m > n
`);
