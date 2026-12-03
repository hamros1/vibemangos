plate('Data', 'static', 'Static data', { src: 'world/data/clientdata.d world/data/worlddata.d dbc.d frozen.d', doc: 'ARCHITECTURE.md', see: 'worlddb extract' })
.flow('Read once, then frozen', `
d 0,-0.5 DBC files :file
w 0,1.2 World database :db
c 1,-0.5 ClientData|layout checked|while compiling
t 1,1.2 WorldData
f 2.2,0.5 Frozen memory|fast, never moves :hot
s 3.4,0.5 Every system reads
d > c
w > t
c > s : read
t > f : freezeAll
f > s
`);
plate('Data', 'extract', 'From the game client', { src: 'extractor/main.d extractor/maps.d extractor/vmaps.d extractor/mmaps.d mpq/archive.d', doc: 'CLIENT-DATA.md', see: 'terrain static' })
.flow('The extractor', `
m 0,1 MPQ archives :file
d 1,0 DBC tables
a 1,1 ADT tiles
b 1,2 Buildings
o 2,0 dbc/ :file
p 2,1 maps/ :file
v 2,2 vmaps/ :file
n 3,1.5 mmaps/ :file
m > d
m > a
m > b
d > o : copied
a > p : heights, water
b > v : collision trees
p > n : Recast
v > n
`);
plate('Data', 'worlddb', 'Our world database', { src: 'world/data/worlddata.d', doc: 'WORLD-DB-PROPOSAL.md', see: 'static versions' })
.flow('How it is built (being converted)', `
c 0,0 Classic-DB :db
t 0,1 TBC-DB :db
n 0,2 TrinityCore 3.3.5|planned :db
s 1,1 schema.py|one layout
i 2,1 import.py :hot
x 3,0 classicworld :db
y 3,1 tbcworld :db
z 3,2 wotlkworld|planned :db
c > s : mapped
t > s : mapped
n ~> s : to do
s > i
i > x : rows counted
i > y
i ~> z
`);
plate('Data', 'writes', 'Saving', { src: 'world/core/writebehind.d world/cluster/fencing.d mysql/connection.d', doc: 'ARCHITECTURE.md', see: 'leases tick' })
.flow('The game never waits for a save', `
g 0,0 Game loop
q 1,0 Queue|numbered
t 2,0 Writer thread :hot
l 2,1 write_log|flushed to disk :file
d 3,0 Database|+ its number :db
f 3,1 Refused: kept aside :file
g > q : returns at once
q > t : in order
t > l : first
t > d : then
t > f : bad value
`)
.flow('After a crash', `
s 0,0 Start
l 1,0 Read write_log :file
n 2,0 Number already|in database? :ask
k 3,-0.5 Skip
w 3,0.5 Write it
s > l
l > n
n > k : yes
n > w : no
`)
.flow('Database away', `
t 0,0 Try :state
w 1.4,0 Wait :state
o 1.4,1 Written :state
t > w : fails
w > t : 0.25 s, doubling|up to 5 s
t > o : works
`);
