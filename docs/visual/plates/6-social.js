plate('Social', 'chat', 'Chat and channels', { src: 'world/social/chathandlers.d world/social/channel.d world/social/channelservice.d world/session/whisper.d', doc: 'ARCHITECTURE.md', see: 'services groups' })
.flow('Where words go', `
p 0,1.5 Player :client
s 1,0 Say, yell
w 1,1 Whisper
g 1,2 Party, raid, guild
c 1,3 Channel
m 2,0 Players in range >maps
n 2,1 Player's node
o 2,2 Each member
h 2,3 Channel service >services
p > s
p > w
p > g
p > c
s > m
w > n
g > o
c > h
h > o : members
`);
plate('Social', 'groups', 'Groups', { src: 'world/social/group.d world/social/groupservice.d world/social/grouphandlers.d world/social/grouprelay.d', doc: 'ARCHITECTURE.md', see: 'loot cluster' })
.seq('Inviting', `
a=Player A | g=Group service | b=Player B
a > g : invite B
g . checks
g > b : invited
b > g : accept
g . save rows
g > a : group list
g > b : group list
`)
.flow('Seeing each other', `
a 0,0 Member moves|or is hurt
q 1,0 In sight? :ask
u 2,-0.5 Normal update
s 2,0.5 Party stats message
a > q
q > u : yes
q > s : no
`);
plate('Social', 'guilds', 'Guilds', { src: 'world/social/guild.d world/social/guildhandlers.d world/social/guildbank.d', doc: 'GAMEPLAY.md', see: 'chat mail' })
.flow('Founding', `
c 0,0 Buy charter
s 1,0 9 signatures
t 2,0 Turn in
g 3,0 Guild :hot
r 4,-1 5 to 10 ranks
m 4,0 Members, notes
b 4,1 Bank (2.4.3 on)
c > s
s > t
t > g
g > r
g > m
g > b
`);
plate('Social', 'mail', 'Mail', { src: 'world/social/mailhandlers.d world/social/postoffice.d', doc: 'GAMEPLAY.md', see: 'auctions inventory' })
.flow('A letter', `
s 0,0 Sender|30 copper
d 1,0 mail table :db
w 2,-0.6 Other account's item:|1 hour
n 2,0.6 All else: now
r 3,0 Receiver
c 4,0 Pays on delivery? :ask
b 4,1.2 Money mailed back
s > d
d > w
d > n
w > r
n > r
r > c : takes item
c > b : yes
`);
plate('Social', 'auctions', 'Auctions', { src: 'world/social/auctionhouse.d world/social/auctionhandlers.d world/social/postoffice.d', doc: 'ARCHITECTURE.md', see: 'mail cluster' })
.flow('The table decides', `
s 0,0 Seller|pays deposit
t 1.2,0 auction table :db
b 2.5,0 Bidder
o 2.5,1 Old bidder
e 1.2,1 Once a minute:|settle ended
m 0,1 Mail >mail
s > t : list
b > t : bid, only if price|is still as seen
t > o : outbid, refunded
t > e : time out
e > m : item, gold
`);
plate('Social', 'trade', 'Trading', { src: 'world/social/tradehandlers.d', doc: 'GAMEPLAY.md', see: 'inventory' })
.seq('Two sides', `
a=Player A | s=Server | b=Player B
a > s : open (11 yards)
s > b : window
a > s : put item, gold
s > b : show it
b > s : accept
a > s : change something
s > b : acceptance taken back
a > s : accept
b > s : accept
s . both can pay and carry?
s > a : swapped, saved
s > b : swapped, saved
`);
plate('Social', 'gm', 'GM commands', { src: 'world/gm/commandtable.d world/gm/commands.d world/gm/targets.d auth/staffroles.d', doc: 'COMMANDS.md', see: 'chat' })
.flow('.command', `
t 0,0 Typed :client
l 1,0 Look up|exact, then short
p 2,0 Role allows? :ask
h 3,0 Run :hot
r 4,0 Target elsewhere:|their node
g 3,1 Audit log :file
x 2,1 Refused :stop
t > l
l > p
p > h : yes
p > x : no
h > r
h > g
`);
