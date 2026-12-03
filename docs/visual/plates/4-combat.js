plate('Combat', 'melee', 'Melee', { src: 'world/combat/package.d world/combat/combathandlers.d world/combat/unit.d world/combat/relations.d', doc: 'ARCHITECTURE.md', see: 'damage threat procs' })
.flow('One swing', `
t 0,0 Swing timer|runs out
q 1,0 In reach, facing,|may attack? :ask
r 2,0 One roll|1 to 10000
d 3,0 Weapon damage|minus armor
u 4,0 dealDamage :hot >damage
e 1,1 Swing error :stop
t > q
q > r : yes
q > e : no
r > d : hit
d > u
`)
.roll('The roll: first that fits wins (not to scale)', `
Miss
Dodge
Parry
Block
Glancing|player on creature
Crit
Crushing|creature on player
Normal
`);
plate('Combat', 'damage', 'Damage and death', { src: 'world/combat/unit.d world/character/death.d world/creatures/deaths.d', doc: 'ARCHITECTURE.md', see: 'melee spells experience death' })
.flow('One door for every wound', `
s 0,0 Swing
p 0,1 Spell
a 0,2 Aura tick
d 1,1 dealDamage :hot
pl 2,0 Player: rage, combat
cr 2,2 Creature: threat, tap >threat
pd 3,0 Player dies >death
cd 3,2 Creature dies
k 4,2 Reward the tapper >experience
s > d
p > d
a > d
d > pl
d > cr
pl > pd : health 0
cr > cd : health 0
cd > k
`);
plate('Combat', 'spells', 'Spells', { src: 'world/spells/spellhandlers.d world/spells/casting.d world/spells/effects.d world/spells/caster.d world/creatures/casting.d', doc: 'SPELLS.md', see: 'auras procs damage' })
.flow('The same seven stages for every caster', `
pl 0,0 Player
cr 0,1 Creature, pet, totem
c 1,0.5 1 Cast|checks, cast time
g 2,0.5 2 Go|pay the cost
t 3,0.5 3 Targets
h 4,0.5 4 Hit roll
e 4,1.6 5 Effects :hot
a 3,1.6 6 Auras >auras
p 2,1.6 7 Procs >procs
pl > c
cr > c
c > g
g > t
t > h
h > e : each hit
e > a
a > p
`)
.seq('What the client sees', `
c=Caster's client | s=Server | o=Everyone near
c > s : CMSG_CAST_SPELL
s . checkCast
s ~> c : refused: the reason
s > o : SPELL_START
s . cast time
s > o : SPELL_GO (hits, misses)
s . effects
s > o : damage log, auras
`);
plate('Combat', 'auras', 'Auras', { src: 'world/spells/auras.d world/spells/auraapplication.d world/spells/aurahandlers.d world/spells/diminishing.d world/spells/crowdcontrol.d', doc: 'ARCHITECTURE.md', see: 'spells procs' })
.flow('Life of a buff or debuff', `
n 0,0 applyAura :hot
s 1,0 Slot, stack,|or refresh
a 2,0 On :state
t 2,-1 Tick|damage, heal
x 3,0 Gone :state
f 1,1 Stats, speed,|shape
n > s
s > a
a > f : effect
a > t : period
a > x : time, dispel,|cancel, death
`)
.roll('Diminishing returns in PvP (15 s after it ends)', `
1st|full time
2nd|half
3rd|quarter
4th|immune
`)
.flow('Fear', `
f 0,0 Fear lands :hot
c 1,0 Client loses control
w 2,0 Server walks player|away, again, again
e 3,0 Aura ends
b 4,0 Control back
f > c
c > w
w > e
e > b
`);
plate('Combat', 'procs', 'Procs', { src: 'world/spells/procs.d world/creatures/procs.d', doc: 'SPELLS.md', see: 'auras melee' })
.roll('An aura procs only if all are true', `
Event fits|proc flags
Hit fits|crit, dodge...
Spell fits|school, family
Weapon|in hand
Cooldown|is over
Chance|rolls
Fires!|uses a charge
`);
plate('Combat', 'threat', 'Threat and leash', { src: 'world/creatures/ai.d', doc: 'ARCHITECTURE.md', see: 'ai damage' })
.flow('Who the creature hits', `
d 0,0 Damage, healing,|taunts
l 1,0 Threat list
v 2,0 Victim :hot
s 3,0 Chase and swing
d > l : adds
l > v : picks
v > s
s ~> l : unreachable 10 s:|leave that one
`)
.flow('States', `
i 0,0 Idle :state
f 1.2,0 Fighting :state
h 2.4,0 Running home :state
x 1.2,-1 Dead :state
i > f : sees an enemy
f > h : leash, no enemies
h > i : home, healed
f > x : killed
`);
plate('Combat', 'pvp', 'PvP and honor', { src: 'world/combat/pvp.d world/combat/honor.d world/combat/honorweek.d world/combat/duelhandlers.d', doc: 'ARCHITECTURE.md', see: 'battlegrounds damage' })
.flow('The PvP flag', `
n 0,0 Not flagged :state
f 1.8,0 Flagged :state
n > f : /pvp, enemy zone,|fighting a flagged player
f > n : 5 minutes after|all of that ends
`)
.flow('From kill to rank (1.12)', `
k 0,0 Honorable kill
h 1,0 Honor points|today's row :db
w 2,0 Week ends
s 3,0 Standing|in the faction
r 4,0 Rank
k > h : less per repeat
h > w : summed
w > s : sorted
s > r : decay + earning
`)
.seq('A duel', `
a=Player A | s=Server | b=Player B
a > s : Duel spell
s > b : accept?
b > s : yes
s . flag planted, 3 s
s > a : enemies now
s > b : enemies now
a > s : last blow
s . stop at 1 health
s > b : lost
`);
plate('Combat', 'pets', 'Pets', { src: 'world/creatures/pet.d world/creatures/petai.d world/creatures/pethandlers.d', doc: 'ARCHITECTURE.md', see: 'ai spells' })
.flow('Who decides', `
o 0,0.5 Owner :client
c 1,0 Command|attack, follow, stay
r 1,1 Reaction|passive, defend, attack
p 2,0.5 Pet AI :hot
f 3,-0.2 Follow
a 3,0.5 Attack
k 3,1.2 Autocast
o > c
o > r
c > p
r > p
p > f
p > a
p > k
`);
