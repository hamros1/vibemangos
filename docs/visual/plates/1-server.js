plate('Server', 'server', 'The whole server', { src: 'world/main.d auth/main.d world/core/context.d', doc: 'ARCHITECTURE.md', see: 'tick packet cluster' })
.flow('Every part, and the way through it', `
cl 0,1 Game client :client
au 1,0 Login server >login
ldb 2,0 Login database :db
ws 1,1 Session|one per client >packet
ch 2,1 Character|the player in game >enter
map 3,1 Map|who is where >maps
cr 4,0 Creatures >ai
go 4,1 Game objects >gameobjects
sp 4,2 Spells >spells
so 2,2 Social|groups, guilds, mail >groups
wr 3,2 Writer thread >writes
cdb 3,3 Character database :db
st 3,0 Static data|read once >static
cl > au : name, proof
au > ldb : account
cl > ws : packets
ws > ch : commands
ch > map : moves
map > cr : ticks
map > go : ticks
ch > so : asks
ch > sp : casts
ch > wr : saves
wr > cdb : writes
st ~> cr : templates
`);
plate('Server', 'tick', 'The tick', { src: 'net/server.d world/core/context.d world/core/map.d', doc: 'ARCHITECTURE.md', see: 'maps ai writes' })
.flow('One thread, every 50 ms', `
so 0,0 Sockets|read and write
m 1,0 1 Maps
d 2,0 2 Deaths
w 3,0 3 World
p 1,1 Players first :hot
o 1,2 Then creatures|and objects
dr 2,1 Tell the dungeon script
rs 2,2 Set respawn time
wl 3,1 Weather, scripts,|respawns
we 3,2 Auctions 1/min|old mail 1/hour
so > m : 50 ms
m > d
d > w
m > p
p > o
d > dr
dr > rs
w > wl
wl > we
w > so : next
`)
.flow('Who ticks', `
a 0,0 Ticking :state
r 1.3,-0.6 Resting|idle :state
s 1.3,0.6 Asleep|timer wheel :state
w 2.7,0 Woken :hot
a > r : nothing to do
a > s : waiting a while
r > w : touched
s > w : time is up
`);
plate('Server', 'versions', 'Three game versions', { src: 'clientversion.d world/session/opcodes.d world/objects/updatefields.d', doc: 'VERSIONS.md', see: 'static packet' })
.flow('One source, one build each', `
s 0,1 Same D source
a 1,0 Classic build
b 1,1 ClientTbc build
c 1,2 ClientWotlk build
x 2,0 1.12.1 client :client
y 2,1 2.4.3 client :client
z 2,2 3.3.5a client :client
s > a : default
s > b : isTbc
s > c : isWotlk
a > x : 5875
b > y : 8606
c > z : 12340
`);
