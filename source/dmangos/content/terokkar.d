/**
 * Terokkar Forest: Unkor the Ruthless beaten till he talks ("Don't Kill the Fat One", 9889); the Hungry Nether Ray
 * fed on Blackwind Warp Chasers ("Hungry Nether Rays", 11093); Chief Archaeologist Letoll's dig ("Digging Through
 * Bones", 10922); Skywing's flight to Luanga and his curse's end ("Skywing", 10898); the Cenarion Sparrowhawk's raven
 * stones ("The Raven Stones", 10988); the Minions and Avatar of Terokk at Defender Grashna ("The Skettis Offensive",
 * 10879); the Draenei Tomb Guardian and the Vengeful Harbinger ("The Vengeful Harbinger", 10842).
 *
 * Facts from CMaNGOS-tbc's `terokkar_forest.cpp` (its points, timers, places and lines), the world DB (paths, texts,
 * the start and relay scripts around them) and 2.4.3's Spell.dbc (each spell cast below is there). Done here: the
 * Harbinger's and the Guardian's AI events of the world DB's scripts (which reach only EventAI here) as signals;
 * Skywing's cyclone without its channel (39167, not in 2.4.3). A Minion or the Avatar with no player of the quest
 * within 50 yards walks toward Grashna (they come 63 yards from him and have no path).
 */
module dmangos.content.terokkar;

import dmangos.scripting;

/// Unkor the Ruthless: below 30% he gives up, a minute friendly to hear the player out.
@creature("mob_unkor_the_ruthless")
struct UnkorTheRuthless
{
    static immutable Ability[] abilities = [
        { label: "pulverize", spell: 2676, aim: Aim.self, first: span(3000), every: span(9000) },
    ];
    Abilities!abilities casts;
    // own timers: his surrender a second after the quest's credit, his minute friendly.
    enum Step : ubyte { giveUp, unfriendly }
    Schedule!Step steps;
    bool beaten, friendly;

    void on(ref CreatureContext me, const ref Reset e)
    {
        if (friendly)
        {
            me.setFaction(Faction.friendly);
            me.standState(StandState.sit);
            return;
        }
        beaten = false;
        me.standState(StandState.stand);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (beaten || me.healthPercentOf(me.self) >= 30)
            return;
        beaten = true;
        me.castSelf(32_174, triggered: true); // QID 9889 (its event for the players near)
        steps.after(Step.giveUp, 1.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.giveUp)
        {
            if (!me.inCombat)
                return;
            me.say(-1_000_194); // "I give up! Please don't kill me!"
            friendly = true;
            me.evade();
            steps.after(Step.unfriendly, 60.seconds);
            return;
        }
        friendly = beaten = false;
        me.setFaction(45);
        me.standState(StandState.stand);
    }
}

/// The Hungry Nether Ray: its owner's Blackwind Warp Chaser slain near, it is fed (the credit) and eats.
@creature("npc_hungry_nether_ray")
struct HungryNetherRay
{
    enum uint warpChaser = 23_219;
    // own timers: its bites, two seconds apart, three seconds after it reaches the carcass.
    enum Step : ubyte { bite }
    Schedule!Step steps;
    ubyte bites;
    bool feeding;

    void on(ref CreatureContext me, const ref Spawned e) { me.reactState(Reaction.passive); }

    void on(ref CreatureContext me, const ref OwnerKilledUnit e)
    {
        Location at;
        if (feeding || e.victim.entry != warpChaser || me.distanceTo(e.victim) > 30 || !me.locationOf(e.victim, at))
            return;
        me.castSelf(41_427, triggered: true); // Lucille Feed Credit Trigger
        feeding = true;
        bites = 0;
        me.moveNow(at, 1);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == 1 && feeding)
            steps.after(Step.bite, 3.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (++bites == 3)
            me.say(-1_000_628); // "%s feeds on the freshly-killed warp chaser."
        if (bites == 5)
        {
            feeding = false;
            if (me.owner)
                me.follow(me.owner);
            return;
        }
        me.emote(35); // (bites)
        steps.after(Step.bite, 2.seconds);
    }
}

/// Chief Archaeologist Letoll: led to the dig with his researchers, he finds a drum, they bicker, a Bone Sifter comes
/// up at his drumming, and they go home.
@creature("npc_letoll")
struct Letoll
{
    enum uint quest = 10_922, researcher = 22_464, boneSifter = 22_466;
    Escort escort = { despawnAfterMs: 1000 };
    // own timers: the dig's lines, seven seconds apart (the first five seconds after it pauses).
    enum Step : ubyte { line }
    Schedule!Step steps;
    EntityRef[4] researchers;
    ubyte line;

    /// The dig's lines: who speaks (0 Letoll, n the n-th researcher), and what.
    private static immutable byte[14] speakers = [0, 0, 1, 0, 1, 0, 2, 3, 4, 5, 0, 1, 0, 0];
    private static immutable int[14] lines = [-1_000_516, -1_000_517, -1_000_518, -1_000_519, -1_000_520, -1_000_521,
        -1_000_522, -1_000_523, -1_000_524, -1_000_525, -1_000_526, -1_000_527, -1_000_528, -1_000_530];

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != quest || escort.active)
            return;
        me.say(-1_000_511, e.player); // "Aright, listen up! Form a circle around me and move out!"
        me.setFaction(EscortFaction.neutralNeutralPassive);
        escort.start(me, e.player, e.quest);
        line = 0;
        researchers[] = EntityRef.init;
        me.creaturesNearby(researcher, 25, researchers[]);
        import std.math : PI;

        foreach (i, r; researchers)
            if (r)
                me.followOf(r, me.self, 2.5f, PI / 4 - i * PI / 2); // (a ring about him)
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        const p = escort.player;
        switch (escort.reached(me, e) + 1)
        {
        case 1: me.say(-1_000_512, p); break; // "Aright, $r, just keep us safe from harm while we work. ..."
        case 2: me.say(-1_000_513, p); break; // "The dig site is just north of here."
        case 11: me.say(-1_000_514, p); break; // "We're here! Start diggin'!"
        case 13:
            me.say(-1_000_515, p); // "I think there's somethin' buried here, beneath the sand!"
            escort.paused = true;
            steps.after(Step.line, 5.seconds);
            break;
        case 14: escort.run = true; break;
        default: break;
        }
    }

    /// The `n`-th researcher alive within 20 yards (from 1), or the next one there.
    private EntityRef researcherFrom(ref CreatureContext me, size_t n)
    {
        foreach (i; (n ? n - 1 : 0) .. researchers.length)
            if (researchers[i] && me.alive(researchers[i]) && me.distanceTo(researchers[i]) <= 20)
                return researchers[i];
        return EntityRef.init;
    }

    void on(ref CreatureContext me, Step step)
    {
        if (!escort.active || line >= lines.length)
            return;
        if (me.inCombat)
            return cast(void) steps.after(Step.line, 7.seconds);
        const n = line++;
        const p = escort.player;
        if (speakers[n] == 0)
            me.say(lines[n], p);
        else if (const r = researcherFrom(me, speakers[n] - 1))
            me.sayOther(r, lines[n], p);
        if (n == 12) // "IN YOUR FACE! I told you there was somethin' here!"
        {
            Location here;
            me.locationOf(me.self, here);
            me.summon(boneSifter, here, 30_000, me.alive(p) ? p : me.self);
        }
        if (n == 13) // "%s picks up the drum."
        {
            me.say(-1_000_531, p); // "You've been a tremendous help, $r! ..."
            me.groupQuestEvent(p, quest);
            escort.paused = false;
            return;
        }
        steps.after(Step.line, 7.seconds);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        if (e.enemy.entry == boneSifter)
            me.say(-1_000_529, escort.player); // "Don't just stand there! Help $g him:her; out!"
    }

    void on(ref CreatureContext me, const ref Died e) { escort.fail(me); }
}

/// Skywing: led through Veil Shalas to Luanga the Imprisoner, whom he fights; then his curse breaks in a cyclone and
/// he takes his true shape.
@creature("npc_skywing")
struct Skywing
{
    enum uint quest = 10_898, luanga = 18_533;
    Escort escort = { despawnAfterMs: 1000 };
    // own timers: his cyclone's bursts, a tenth of a second apart.
    enum Step : ubyte { burst }
    Schedule!Step steps;
    ubyte bursts;

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != quest || escort.active)
            return;
        me.setFaction(EscortFaction.neutralNeutralPassive);
        me.say(-1_000_797); // "%s squawks and heads toward Veil Shalas. Hurry and follow!"
        escort.start(me, e.player, e.quest);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        switch (escort.reached(me, e) + 1)
        {
        case 6: me.say(-1_000_798); break; // "%s pauses briefly before the tree and then heads inside."
        case 36: me.say(-1_000_799); break; // "%s seems to be looking for something. He wants you to follow."
        case 60:
            me.say(-1_000_800); // "%s flies to the platform below! You'd better jump if you want to keep up. Hurry!"
            me.flying(on: true);
            break;
        case 63: me.flying(on: false); break;
        case 82:
            me.say(-1_000_801); // "%s bellows a loud squawk!"
            me.summon(luanga, Location(-3507.203f, 4084.619f, 92.947f, 0), 30_000, me.self);
            break;
        case 83:
            bursts = 0;
            steps.after(Step.burst, 100.msecs);
            break;
        case 84:
            me.say(-1_000_802); // "Free at last from that horrible curse! Thank you! ..."
            me.groupQuestEvent(escort.player, quest);
            break;
        default: break;
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        if (me.castSelf(39_166, triggered: true) == ActionResult.ok && ++bursts == 30) // Feathery Cyclone Burst
            me.castSelf(39_179, triggered: true); // Rilak the Redeemed (his shape)
        if (bursts < 50)
            steps.after(Step.burst, 100.msecs);
    }

    void on(ref CreatureContext me, const ref Died e) { escort.fail(me); }
}

/// The Cenarion Sparrowhawk: runs to each buried raven stone near, and finds it.
@creature("npc_cenarion_sparrowhawk")
struct CenarionSparrowhawk
{
    enum uint ravenStoneTrigger = 22_986, ravenStone = 185_541;
    // own timers: its surveys.
    enum Step : ubyte { survey }
    Schedule!Step steps;
    EntityRef found;
    bool surveyed;

    void on(ref CreatureContext me, const ref Spawned e) { start(me); }
    void on(ref CreatureContext me, const ref Reset e) { start(me); }

    private void start(ref CreatureContext me)
    {
        surveyed = false;
        me.say(-1_000_963); // "%s looks at you for a moment, then motions for you to follow."
        steps.after(Step.survey, 3.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (!surveyed)
            me.say(-1_000_964); // "%s surveys the ground for buried raven stones."
        surveyed = true;
        found = me.creatureNearby(ravenStoneTrigger, 80);
        Location at;
        if (!found || !me.locationOf(found, at))
            return me.despawn(10_000);
        me.moveTo(at, 1, run: true);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != 1 || !found)
            return;
        me.despawn(found);
        found = EntityRef.init;
        me.respawnObjectsNear(ravenStone, 5, 320);
        me.say(-1_000_965); // "%s locates a buried raven stone."
        steps.after(Step.survey, 5.seconds);
    }
}

enum uint grashna = 22_373, skettisOffensive = 10_879;

/// A Minion or the Avatar of Terokk: at a player of the quest within 50 yards; none, toward Defender Grashna.
private void attackQuester(ref CreatureContext me)
{
    if (me.inCombat)
        return;
    EntityRef[40] near;
    foreach (p; near[0 .. me.playersNearby(50, near[])])
        if (me.questStatus(p, skettisOffensive) == QuestProgress.incomplete)
            return cast(void) me.attack(p);
    Location at;
    if (const g = me.creatureNearby(grashna, 100))
        if (me.locationOf(g, at))
            me.moveTo(at, 1);
}

/// A Minion of Terokk: Terrifying Screech.
@creature("npc_minion_of_terokk")
struct MinionOfTerokk
{
    static immutable Ability[] abilities = [
        { label: "screech", spell: 38_021, aim: Aim.victim, first: span(4000), every: span(15_000) },
    ];
    Abilities!abilities casts;
    // own timers: a look each second for a player of the quest.
    enum Step : ubyte { look }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e) { steps.after(Step.look, 0.seconds); }

    void on(ref CreatureContext me, Step step)
    {
        attackQuester(me);
        steps.after(Step.look, 1.seconds);
    }
}

/// The Avatar of Terokk: Feather Burst; its death, Grashna's words and the quest's credit.
@creature("npc_avatar_of_terokk")
struct AvatarOfTerokk
{
    static immutable Ability[] abilities = [
        { label: "featherBurst", spell: 39_068, aim: Aim.victim, first: span(4000), every: span(12_000) },
    ];
    Abilities!abilities casts;
    // own timers: a look each second for a player of the quest.
    enum Step : ubyte { look }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e) { steps.after(Step.look, 0.seconds); }

    void on(ref CreatureContext me, Step step)
    {
        attackQuester(me);
        steps.after(Step.look, 1.seconds);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        const g = me.creatureNearby(grashna, 100);
        if (!g)
            return;
        me.sayOther(g, -1_001_228); // "The Avatar of Terokk has been defeated! Death to Terokk! Death to Skettis!"
        EntityRef[40] near;
        foreach (p; near[0 .. me.playersNearby(50, near[])])
            if (me.questStatus(p, skettisOffensive) == QuestProgress.incomplete)
                me.groupQuestEvent(p, skettisOffensive);
    }
}

enum uint tombGuardian = 22_285, harbinger = 21_638;
enum Tag harbingerFell = tag!"terokkar.harbinger_fell", harbingerTimedOut = tag!"terokkar.harbinger_timed_out";

/// The Draenei Tomb Guardian: the world DB walks it and its waves; it goes to the fallen Harbinger and strikes it.
@creature("npc_draenei_tomb_guardian")
struct DraeneiTombGuardian
{
    EntityRef harbingerRef;

    void on(ref CreatureContext me, const ref Spawned e) { me.castSelf(34_427, triggered: true); } // Ethereal Teleport

    void on(ref CreatureContext me, const ref Signal e)
    {
        Location at;
        if (e.id == harbingerFell && me.locationOf(e.from, at))
        {
            harbingerRef = e.from;
            me.moveNow(at, 1, run: false);
        }
        else if (e.id == harbingerTimedOut)
        {
            me.relay(10_068); // (its triggers, orb waypoints and cloud go)
            static immutable uint[3] summoned = [21_424, 21_636, harbinger];
            EntityRef[32] found;
            foreach (entry; summoned)
                foreach (one; found[0 .. me.creaturesNearby(entry, 100, found[])])
                    me.despawn(one);
            me.despawn();
        }
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != 1 || !harbingerRef)
            return;
        me.castSpell(37_226, harbingerRef, triggered: true); // Cosmetic - Chain Lightning (single)
        me.relay(10_062); // (it lies down and goes)
    }
}

/// The Vengeful Harbinger: it cannot die; brought down it lies still and calls the Guardian, whose lightning raises
/// it to its orb and its end (the world DB's paths and scripts); two minutes out of a fight, the event ends.
@creature("npc_vengeful_harbinger")
struct VengefulHarbinger
{
    // own timers: its two minutes out of a fight; its rise two seconds after the Guardian's lightning.
    enum Step : ubyte { timeout, rise }
    Schedule!Step steps;
    bool fallen;

    void on(ref CreatureContext me, const ref Spawned e) { steps.after(Step.timeout, 120.seconds); }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        Location here;
        if (me.locationOf(me.self, here) && here.y > 4428)
            return me.evade();
        if (fallen || ulong(e.amount) + 1 < me.healthOf(me.self))
            return;
        fallen = true;
        me.deathPrevention(on: true);
        me.evade();
        me.relay(10_063); // (it lies dead, out of reach)
        if (const g = me.creatureNearby(tombGuardian, 80))
            me.signal(g, harbingerFell);
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell == 37_226)
            steps.after(Step.rise, 2.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.rise)
        {
            me.castSelf(36_550, triggered: true); // Floating Drowned
            return me.walkPath(2);
        }
        if (me.inCombat || fallen)
            return cast(void) steps.after(Step.timeout, 120.seconds);
        const g = me.creatureNearby(tombGuardian, 100);
        if (g)
            me.signal(g, harbingerTimedOut);
        if (!g || me.distanceTo(g) > 25)
            me.despawn();
    }
}

unittest
{
    import dmangos.content.testhost : Driven, creatureRef;

    // Its owner's Blackwind Warp Chaser slain near: the credit, to the carcass, five bites (the third with its words).
    auto ray = Driven!(dmangos.content.terokkar).make("npc_hungry_nether_ray");
    ray.raise(Spawned());
    const chaser = creatureRef(HungryNetherRay.warpChaser);
    ray.host.distance = 10;
    ray.host.located[chaser.guid] = Location(1, 2, 3);
    ray.raise(OwnerKilledUnit(creatureRef(23_220)));
    assert(!ray.host.did("cast 41427"), "not for another creature");
    ray.raise(OwnerKilledUnit(chaser));
    assert(ray.host.did("cast 41427"));
    ray.raise(MovementDone(1));
    ray.tick(8000);
    assert(ray.host.did("say -1000628"));
}
