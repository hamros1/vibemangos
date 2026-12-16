/**
 * Shadowmoon Valley: the battle before the Black Temple. The Illidari (ravagers, Shadowhoof assassins, succubi,
 * shadowlords) and the Aldor and Scryers (Lightsworn Vindicators, Seasoned Magisters, Anchorite Caalen, Fyra
 * Dawnstar) fight with their own spells and words; the Black Temple Battle Sensor runs the battle: the Illidari groups
 * halt where they are ready, and one of them is sent at the Aldor and Scryers every two and a half minutes (sooner as
 * the Illidari fall), falling on the nearest; the Aldor and Scryers take their places in the rear, the front is filled
 * from them each half minute, and at Xi'ri's word (her gossip's script) Caalen or Fyra calls the charge and they storm
 * the temple's steps along their routes.
 *
 * Facts from CMaNGOS-tbc's `shadowmoon_valley.cpp` (its spells, timers and lines; its groups, routes and formation
 * places), the world DB (the fighters' paths and the scripts on them that tell the sensor, its formation markers) and
 * 2.4.3's Spell.dbc (each spell cast below is there). Done differently: the group sent is one of the ready ones at
 * random (its ravagers on the flanks seven times in ten), not CMaNGOS's fixed preferences; a fighter in a fight is
 * sent all the same, and goes once its fight is over; the Seasoned Magister keeps his distance by ranged mode.
 * Not done: the Illidari wandering where their attack ends (they stand), the Aldor's and Scryers' runs about the
 * field when they have nobody to fight (their path is in no world DB: they go in a minute and a half), the Battle Flow
 * Regulator's aura (what it does is not known), the Seasoned Magister's flight at 15%.
 */
module dmangos.content.shadowmoonbattle;

import dmangos.scripting;
import dmangos.scripting.phases : noMoves;

enum : uint { doomwalker = 17_711, formationMarker = 19_179, ravager = 22_857, assassin = 22_858, succubus = 22_860,
    vindicator = 22_861, caalen = 22_862, magister = 22_863, fyra = 22_864, battleSensor = 22_934,
    shadowlord = 22_988 }

/// The AI events of the battle's scripts (`AIEventType`): a death, CMaNGOS's EventAI A to F and its custom A and B.
private enum : uint { evDied = 0, evA = 5, evB = 6, evC = 8, evD = 9, evE = 10, evF = 11, evAttack = 1000,
    evHalt = 1001 }

/// The fighters of the battle: each kind's spells, and the words of some as they engage.
@creature("mob_bt_battle_fighter")
struct BlackTempleFighter
{
    enum Kind : ubyte { none, ravager, assassin, succubus, vindicator, caalen, magister, shadowlord }
    Phases!(Kind, noMoves!Kind) kind; // (set as each fight begins)
    static immutable Ability[] abilities = [
        { label: "cleave", spell: 15_496, aim: Aim.victim, first: span(4000, 7000), every: span(9500, 12_000),
          phases: inPhases(Kind.ravager) },
        { label: "cutDown", spell: 32_009, aim: Aim.victim, first: span(6000), every: span(14_000, 16_000),
          phases: inPhases(Kind.ravager) },
        { label: "shout", spell: 16_244, aim: Aim.self, first: span(8000), every: span(15_000, 18_000),
          phases: inPhases(Kind.ravager) }, // Demoralizing Shout
        { label: "debilitatingStrike", spell: 37_577, aim: Aim.victim, first: span(3500, 4000),
          every: span(10_000, 12_000), phases: inPhases(Kind.assassin) },
        { label: "sinisterStrike", spell: 14_873, aim: Aim.victim, first: span(6000, 8000), every: span(11_000, 18_000),
          phases: inPhases(Kind.assassin) },
        { label: "lashOfPain", spell: 32_202, aim: Aim.victim, first: span(2000, 4000), every: span(4000, 7000),
          phases: inPhases(Kind.succubus) },
        { label: "seduction", spell: 31_865, aim: Aim.victim, first: span(5000, 14_000), every: span(12_000, 18_000),
          phases: inPhases(Kind.succubus) },
        { label: "exorcism", spell: 33_632, aim: Aim.victim, first: span(3000, 12_000), every: span(15_000, 28_000),
          phases: inPhases(Kind.vindicator) },
        { label: "hammer", spell: 13_005, aim: Aim.victim, first: span(5000, 15_000), every: span(18_000, 24_000),
          phases: inPhases(Kind.vindicator) }, // Hammer of Justice
        { label: "smite", spell: 20_696, aim: Aim.victim, first: span(3000, 9000), every: span(8000, 13_000),
          phases: inPhases(Kind.caalen) }, // Holy Smite
        { label: "prayerOfHealing", spell: 35_943, aim: Aim.self, first: span(9000, 12_000),
          every: span(12_000, 15_000), phases: inPhases(Kind.caalen) },
        { label: "fireball", spell: 9053, aim: Aim.victim, first: span(0, 1000), every: span(3400, 4800),
          phases: inPhases(Kind.magister) },
        { label: "inferno", spell: 39_941, aim: Aim.victim, first: span(5000, 10_000), every: span(15_000, 25_000),
          phases: inPhases(Kind.shadowlord) },
        { label: "carrionSwarm", spell: 39_942, aim: Aim.victim, first: span(0, 2000), every: span(10_000, 12_000),
          phases: inPhases(Kind.shadowlord) },
        { label: "sleep", spell: 12_098, aim: Aim.victim, first: span(1500, 5000), every: span(10_000, 16_000),
          phases: inPhases(Kind.shadowlord) },
    ];
    Abilities!abilities casts;
    // own timers: the vindicator's Holy Light and Seal of Sacrifice at the most hurt of his side (no ability's aim
    // is a friend).
    enum Step : ubyte { holyLight, seal }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        if (me.entryOf(me.self) == magister)
            me.rangedMode(on: true, 30);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        Kind k;
        switch (me.entryOf(me.self))
        {
        case ravager: k = Kind.ravager; break;
        case assassin: k = Kind.assassin; break;
        case succubus: k = Kind.succubus; break;
        case vindicator: k = Kind.vindicator; break;
        case caalen: k = Kind.caalen; break;
        case magister: k = Kind.magister; break;
        case shadowlord: k = Kind.shadowlord; break;
        default: break;
        }
        kind.go(this, me, k);
        if (kind == Kind.vindicator)
        {
            if (me.random(10) == 0)
                me.say(-1_015_062, e.enemy); // "The enemy is upon us!  Stand your ground!"
            steps.after(Step.holyLight, (2500 + me.random(1501)).msecs);
            steps.after(Step.seal, (1000 + me.random(3001)).msecs);
        }
        else if (kind == Kind.magister && me.random(10) == 0)
        {
            static immutable int[3] words = [
                -1_015_063, // "Illidan's lapdogs!  Destroy them all!"
                -1_015_064, // "Come closer, demon!  Death awaits!"
                -1_015_065, // "I've a message for your master, scum!"
            ];
            me.say(words[me.random(3)], e.enemy);
        }
    }

    /// The most hurt of his side within 20 yards (himself too); nothing if none is hurt.
    private EntityRef mostHurt(ref CreatureContext me)
    {
        EntityRef best;
        uint lowest = 100;
        static immutable uint[4] side = [vindicator, caalen, magister, fyra];
        foreach (entry; side)
        {
            EntityRef[16] near;
            foreach (who; near[0 .. me.creaturesNearby(entry, 20, near[])])
                if (const p = me.healthPercentOf(who))
                    if (p < lowest)
                    {
                        lowest = p;
                        best = who;
                    }
        }
        if (me.healthPercentOf(me.self) < lowest)
            best = me.self;
        return best;
    }

    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat)
            return;
        const who = mostHurt(me);
        if (step == Step.holyLight)
        {
            if (who)
                me.castSpell(13_952, who); // Holy Light
            steps.after(Step.holyLight, (12_000 + me.random(6001)).msecs);
        }
        else if (who && me.castSpell(13_903, who) == ActionResult.ok) // Seal of Sacrifice
            steps.after(Step.seal, (30_000 + me.random(15_001)).msecs);
        else
            steps.after(Step.seal, 1.seconds);
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 12_098) // (Sleep: its victim forgotten for a while)
            me.modifyThreat(e.target, -90);
    }

    void on(ref CreatureContext me, const ref Evaded e) { steps.clear(); }
}

/// A formation of the Aldor and Scryers: its places (markers) and who holds each.
private struct Formation
{
    EntityRef[16] marker, holder;
    ubyte count;

    /// The place `who` holds or now takes (a free one at random); -1 if none is free.
    int claim(ref CreatureContext me, EntityRef who)
    {
        int free;
        foreach (i; 0 .. count)
        {
            if (holder[i] == who)
                return i;
            free += !holder[i];
        }
        if (!free)
            return -1;
        int pick = me.random(free);
        foreach (i; 0 .. count)
            if (!holder[i] && pick-- == 0)
            {
                holder[i] = who;
                return i;
            }
        return -1;
    }

    /// `who` leaves its place; false if it held none here.
    bool release(EntityRef who)
    {
        foreach (i; 0 .. count)
            if (holder[i] == who)
            {
                holder[i] = EntityRef.init;
                return true;
            }
        return false;
    }

    /// One of those holding places, at random; nothing if none.
    EntityRef anyHolder(ref CreatureContext me)
    {
        int held;
        foreach (i; 0 .. count)
            held += !!holder[i];
        if (!held)
            return EntityRef.init;
        int pick = me.random(held);
        foreach (i; 0 .. count)
            if (holder[i] && pick-- == 0)
                return holder[i];
        return EntityRef.init;
    }

    /// A marker found: one more place (if not known yet).
    void add(EntityRef m)
    {
        foreach (i; 0 .. count)
            if (marker[i] == m)
                return;
        if (count < marker.length)
            marker[count++] = m;
    }
}

/// The Black Temple Battle Sensor: told by the fighters' paths what they do (their AI events), it sends the Illidari's
/// attacks, places the Aldor and Scryers, fills their front and, at Xi'ri's word, sends them up the steps.
@creature("npc_bt_battle_sensor")
struct BattleSensor
{
    enum float midline = -3558; // west of it: the Scryers' side, and the left flank
    enum uint attackEvery = 150_000, frontSize = 8;
    // own timers: the Illidari attack's countdown each second (shortened as they die); the front filled each 30.
    enum Step : ubyte { tick, reinforce }
    Schedule!Step steps;
    Formation front, aldor, scryers;
    EntityRef caalenRef, fyraRef;
    EntityRef[7] leaders; // ravagers 1-4 (1 and 3 on the left flank), Shadowhoof 1-3
    ubyte ready; // their bits, the groups ready
    int attackIn = attackEvery;
    ubyte lightswornForward, magistersForward;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        steps.every(Step.tick, 1.seconds);
        steps.every(Step.reinforce, 30.seconds);
    }

    private bool westOf(ref CreatureContext me, EntityRef who)
    {
        Location at;
        return me.locationOf(who, at) && at.x < midline;
    }

    /// The formation markers within 300 yards: the front (south of y 540), the rear by side, Caalen's and Fyra's.
    private void findMarkers(ref CreatureContext me)
    {
        EntityRef[64] found;
        foreach (m; found[0 .. me.creaturesNearby(formationMarker, 300, found[])])
        {
            Location at;
            if (!me.locationOf(m, at) || at.y > 582.5f)
                continue;
            (at.y < 540 ? front : at.x < midline ? scryers : aldor).add(m);
        }
    }

    private int claim(ref CreatureContext me, ref Formation f, EntityRef who)
    {
        const i = f.claim(me, who);
        if (i >= 0)
            return i;
        findMarkers(me);
        return f.claim(me, who);
    }

    void on(ref CreatureContext me, const ref AiEvent e)
    {
        switch (e.from.entry)
        {
        case ravager, assassin: illidari(me, e.type, e.from, e.from.entry == assassin); break;
        case vindicator: formationEvent(me, e.type, e.from, aldor, lightswornForward); break;
        case magister: formationEvent(me, e.type, e.from, scryers, magistersForward); break;
        case caalen, fyra:
            auto leader = e.from.entry == caalen ? &caalenRef : &fyraRef;
            if (e.type == evDied)
                *leader = EntityRef.init;
            else if (e.type == evA)
            {
                me.pausePathOf(e.from, paused: true);
                *leader = e.from;
            }
            else if (e.type == evB && e.from.entry == fyra)
                me.despawn(e.from, 90_000);
            break;
        case battleSensor:
            if (e.type == evA)
            {
                const speaker = !fyraRef || (caalenRef && me.random(2)) ? caalenRef : fyraRef;
                me.sayOther(speaker, speaker == caalenRef
                    ? -1_015_032 // "Forward, vindicators!  Drive these demons from our sacred temple!"
                    : -1_015_031); // "Onward, Scryers!  Show Illidan's lackeys the temper of our steel!"
            }
            else if (e.type == evB)
                charge(me);
            break;
        default: break;
        }
    }

    /// A ravager's or an assassin's event.
    private void illidari(ref CreatureContext me, uint type, EntityRef from, bool shadowhoof)
    {
        switch (type)
        {
        case evDied: attackIn = attackIn * (shadowhoof ? 85 : 75) / 100; break;
        case evA, evB, evC, evD, evE, evF:
            static immutable byte[6] ravagers = [0, 1, 2, 3, -1, -2]; // ready (group), or a leader (left/right)
            static immutable byte[6] shadow = [4, 5, 6, -4, -5, -6]; // ready, or leader of group 1-3
            const i = type == evA ? 0 : type == evB ? 1 : type - evC + 2;
            const g = shadowhoof ? shadow[i] : ravagers[i];
            if (g >= 0)
            {
                me.pausePathOf(leaders[g], paused: true);
                ready |= 1 << g;
            }
            else if (shadowhoof)
                leaders[-g] = from;
            else
                leaders[(g == -1 ? 0 : 2) + !westOf(me, from)] = from;
            break;
        case evAttack: attackNearest(me, from); break;
        case evHalt: me.pausePathOf(from, paused: true); break;
        default: break;
        }
    }

    /// `attacker` falls on the nearest Lightsworn Vindicator or Seasoned Magister within 55 yards of it.
    private void attackNearest(ref CreatureContext me, EntityRef attacker)
    {
        Location from;
        if (!me.locationOf(attacker, from))
            return;
        EntityRef best;
        float bestSq = 55 * 55;
        static immutable uint[2] targets = [vindicator, magister];
        foreach (entry; targets)
        {
            EntityRef[32] near;
            foreach (who; near[0 .. me.creaturesNearby(entry, 250, near[])])
            {
                Location at;
                if (me.locationOf(who, at) && at.distanceSq(from) < bestSq)
                {
                    bestSq = at.distanceSq(from);
                    best = who;
                }
            }
        }
        if (best)
            me.attack(attacker, best);
    }

    /// A vindicator's (the Aldor's rear) or a magister's (the Scryers') event.
    private void formationEvent(ref CreatureContext me, uint type, EntityRef from, ref Formation rear,
        ref ubyte forward)
    {
        if (type == evDied)
        {
            if (front.release(from))
                --forward;
            else
                rear.release(from);
        }
        else if (type == evA)
        {
            const i = claim(me, rear, from);
            Location at;
            if (i >= 0 && me.locationOf(rear.marker[i], at))
                me.moveCreature(from, at, 0);
            else
                me.pausePathOf(from, paused: true);
        }
        else if (type == evB && (me.random(2) || !me.creatureNearby(doomwalker, 200)))
            me.despawn(from, 90_000);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.reinforce)
            return reinforce(me);
        attackIn -= 1000;
        if (attackIn > 0)
            return;
        attackIn = attackEvery;
        sendAttack(me);
    }

    /// The front filled to eight from the rear, the Aldor or the Scryers as there are fewer of them there.
    private void reinforce(ref CreatureContext me)
    {
        foreach (tries; 0 .. frontSize)
        {
            if (lightswornForward + magistersForward >= frontSize)
                return;
            const fromAldor = me.random(frontSize + lightswornForward - magistersForward + 1) < frontSize;
            auto rear = fromAldor ? &aldor : &scryers;
            const who = rear.anyHolder(me);
            if (!who)
                return;
            const i = claim(me, front, who);
            Location at;
            if (i < 0 || !me.locationOf(front.marker[i], at))
                return;
            me.moveCreature(who, at, 0, run: true);
            rear.release(who);
            if (fromAldor)
                ++lightswornForward;
            else
                ++magistersForward;
        }
    }

    /// One of the Illidari groups ready (when five are) goes at the enemy: its leader walks on.
    private void sendAttack(ref CreatureContext me)
    {
        import core.bitop : popcnt;

        if (popcnt(ready) < 5)
            return;
        enum ubyte flanks = 0b1100; // ravagers 3 and 4
        ubyte from = ready & flanks && (!(ready & ~flanks) || me.random(10) >= 3) ? ready & flanks : ready & ~flanks;
        int pick = me.random(popcnt(from));
        foreach (g; 0 .. 7)
            if (from & (1 << g) && pick-- == 0)
            {
                ready &= ~(1 << g);
                if (leaders[g])
                {
                    me.pausePathOf(leaders[g], paused: false);
                    me.despawn(leaders[g], 600_000);
                }
                leaders[g] = EntityRef.init;
                return;
            }
    }

    /// Xi'ri's word: the rear and the front up the steps along their routes, Caalen and Fyra leading.
    private void charge(ref CreatureContext me)
    {
        static void engage(ref CreatureContext me, ref Formation f, uint n, uint point)
        {
            foreach (i; 0 .. f.count)
                if (n && f.holder[i])
                {
                    me.walkPathFrom(f.holder[i], point, 0, run: true);
                    f.holder[i] = EntityRef.init;
                    --n;
                }
        }
        engage(me, scryers, 3, 0);
        engage(me, scryers, 3, 9);
        engage(me, scryers, 2, 0);
        engage(me, aldor, 2, 0);
        engage(me, aldor, 2, 6);
        engage(me, aldor, 4, 13);
        engage(me, front, 4, 3);
        engage(me, front, frontSize, 12);
        if (caalenRef)
            me.walkPathFrom(caalenRef, 0, 0, run: true);
        if (fyraRef)
            me.walkPathFrom(fyraRef, 0, 0, run: true);
        lightswornForward = magistersForward = 0;
    }
}
