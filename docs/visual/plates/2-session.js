plate('Connection', 'login', 'Logging in', { src: 'auth/session.d crypto/srp6.d auth/throttle.d auth/realms.d', doc: 'ARCHITECTURE.md', see: 'packet enter' })
.seq('The password never travels', `
c=Client | a=Login server | d=Login database
c > a : account name
a > d : banned? locked? salt, verifier
d > a : row (unknown name: a fake one)
a > c : challenge (salt, B)
c . mix password + salt
c > a : proof (A, M1)
a . check M1
a > d : store session key
a > c : proof (M2)
c > a : realm list?
a > c : realms, addresses
`)
.flow('States', `
w 0,0 Waiting|for a name :state
p 1,0 Waiting|for proof :state
r 1,1 Waiting for|reconnect proof :state
o 2,0 Logged in :state
x 2,-1 Closed :stop
w > p : name
w > r : reconnect
p > o : proof right
r > o : proof right
p > x : proof wrong
o > o : realm list
`);
plate('Connection', 'packet', 'A packet', { src: 'net/server.d net/dispatch.d world/session/crypt.d world/session/package.d serialization.d', doc: 'ARCHITECTURE.md', see: 'login updates' })
.flow('In and out', `
i 0,0 Socket bytes
h 1,0 Decrypt header|collect body
q 2,0 Right state? :ask
r 3,0 Read into struct
n 4,0 handleXxx() :hot
ig 2,-1 Ignored :stop
dc 3,-1 Disconnected :stop
o 0,1 Socket bytes
e 1,1 Encrypt header
b 2,1 Output buffer
s 3,1 ServerXxx struct
i > h
h > q : command
q > r : yes
q > ig : no
r > dc : too short
r > n
n > s : answer
s > b : body
b > e
e > o
`)
.flow('Session states', `
a 0,0 Waiting for login :state
c 1,0 Character screen :state
w 2,0 In world :state
x 1,1 Closed :stop
a > c : key ok
c > w : pick character
w > c : log out
a > x : refused
w > x : disconnect|(saved first)
`);
plate('Connection', 'enter', 'Entering the world', { src: 'world/session/charscreen.d world/character/playercreate.d world/character/store.d', doc: 'ARCHITECTURE.md', see: 'maps inventory updates' })
.flow('From the list to the ground', `
c 0,0 Pick character :client
l 1,0 Load rows
r 2,0 Relearn|default spells
b 3,0 Build player|items, stats, fields
p 3,1 Send login packets
u 2,1 Create blocks|items + player
m 1,1 Join the map :hot >maps
o 0,1 Marked online :db
c > l
l > r
r > b
b > p
p > u
u > m
m > o
`);
plate('Connection', 'updates', 'What the client is told', { src: 'world/objects/package.d world/objects/updatefields.d protocol/update.d', doc: 'ARCHITECTURE.md', see: 'maps packet' })
.flow('A changed field reaches each viewer', `
s 0,1 Health changes :hot
d 1,1 Field marked|as changed
e 2,1 End of map tick
me 3,0 Self|everything
gm 3,1 Group|real health
st 3,2 Stranger|health in %
z 4,1 Packed once,|sent to all alike
s > d
d > e
e > me : private
e > gm : party
e > st : public
me > z
gm > z
st > z
`);
