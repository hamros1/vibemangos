plate('Cluster', 'cluster', 'Many servers, one world', { src: 'cluster/node.d cluster/link.d world/cluster/bridge.d', doc: 'CLUSTER.md', see: 'regions moves replicas services' })
.flow('Roles', `
c 0,1 Client :client
g 1,1 Gateway|holds the socket
a 2,0 Member|runs ground A
b 2,2 Member|runs ground B
k 3,1 Coordinator :hot
s 4,1 Standby
d 3,3 Databases :db
c > g : one connection
g > a : relays
g > b : relays
a > b : copies
k > a : grants
k > b : grants
k > s : copies
b > d : all save
`);
plate('Cluster', 'regions', 'Who runs which ground', { src: 'cluster/regions.d cluster/ownership.d world/cluster/regionrecovery.d', doc: 'CLUSTER.md', see: 'leases replicas' })
.flow('Cutting the world', `
w 0,0 All maps
c 1,0 Cells|66.67 yards
r 2,0 Regions|equal cost
n 3,0 Dealt to nodes
d 2,1 Dungeon map:|one region
s 2,2 Service:|one region
w > c
c > r : split the costliest
r > n
d > n
s > n
`)
.seq('Handing one over', `
o=Old owner | k=Coordinator | n=New owner
k > o : give it up
o . stop simulating
o . writes reach database
o > n : its creatures, objects
o > k : released
k > n : granted, new number
n . simulate
`)
.flow('Keeping the load even', `
m 0,0 Measure|every 10 s
q 1,0 Gap over|a quarter? :ask
v 2,-0.6 Move a region
s 2,0.6 Too hot:|split it
g 3,0 Cold halves:|merge
m > q
q > v : movable
q > s : too big
s ~> g : later
`);
plate('Cluster', 'leases', 'Who is allowed to act', { src: 'cluster/ownership.d world/cluster/fencing.d cluster/quorum.d', doc: 'CLUSTER.md', see: 'writes failure' })
.flow('A server may act only while its permit (lease) lasts', `
h 0,0 Heartbeat
e 1,0 Echoed? :ask
l 2,-0.5 Lease longer|until the next :state
x 2,0.5 Lease runs out :stop
s 3,0.5 Stops, writes nothing
g 4,0.5 +500 ms:|given to another
h > e
e > l : yes
e > x : no
x > s
s > g
`)
.roll('A save is written only if', `
Lease held|when made
Lease holds|before it starts
Owner row|is this node
Lease holds|before commit
Committed!
`);
plate('Cluster', 'replicas', 'Seeing across a border', { src: 'world/cluster/replication.d world/core/map.d', doc: 'CLUSTER.md', see: 'regions maps' })
.seq('A creature on the other side', `
p=Your player | a=Your node | b=Other node
p > a : walks near border
a > b : interested in these cells
b > a : create a copy
b > a : changed fields
b > a : walks
a > p : looks like any creature
b > a : remove the copy
`);
plate('Cluster', 'moves', 'A player changes server', { src: 'world/cluster/migration.d world/cluster/gatewaysessions.d world/cluster/bridge.d', doc: 'CLUSTER.md', see: 'leases regions' })
.seq('No loading screen', `
c=Client | h=Home node | o=Old owner | n=New owner
c > h : walks on
h > o : relayed
o . 25 yards into new ground
o . queue saves
o > n : movement, action, known objects
n . wait: old saves written
n . load, claim character
n > h : I have it now
h > n : relayed
n > h : the world
h > c : same world
`);
plate('Cluster', 'services', 'Services', { src: 'cluster/services.d world/social/channelservice.d world/instances/bgqueue.d world/events/wareffort.d', doc: 'SERVICES.md', see: 'regions chat battlegrounds' })
.flow('Call it by name', `
c 0,1 Any node
q 1,1 Where is it? :ask
h 2,0 Here: call it
e 2,1 Elsewhere: send
p 2,2 Nowhere: park
s 3,0.5 Service :hot
n 4,0.5 News to all nodes
c > q
q > h
q > e
q > p
h > s
e > s
s > n
p > q : each tick
`)
.roll('Which ones', `
Chat|channels
Battleground|queue
Group|queue
War effort
World PvP
Scourge|Invasion
Loot turns
Weather
`);
plate('Cluster', 'failure', 'When something dies', { src: 'cluster/node.d cluster/quorum.d world/cluster/gatewaysessions.d', doc: 'CLUSTER.md', see: 'leases writes moves' })
.seq('A member crashes', `
g=Gateway | m=Member | k=Coordinator | n=Other member
m . dies
k . link closed
k . wait: lease + 500 ms
k > n : its regions
k > g : approved owner
g > n : restore this player
n . load last save
n > g : world transfer
`)
.flow('The coordinator dies', `
k 0,0 Coordinator lost :stop
s 1,-0.5 Standby takes over
q 1,0.5 Or voters elect|majority
w 2,0 First lease:|grants nothing
g 3,0 Grants again
k > s
k > q
s > w
q > w
w > g
`)
.flow('A clean stop', `
d 0,0 Drain
r 1,0 Regions move away
p 2,0 Players move or|log out, saved
x 3,0 Stops, 20 s at most
d > r
r > p
p > x
`);
