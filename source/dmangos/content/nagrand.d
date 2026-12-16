/**
 * Nagrand: Lump beaten till he gives up ("Not On My Watch!", 9918); the ancestors' credit markers ("A Visit With The
 * Ancestors", 10085); Gurgthock's Ring of Blood (9962, 9967, 9970, 9972, 9973, 9977); Reth'hedron the Subduer
 * ("Subdue the Subduer", 11090).
 *
 * Facts from CMaNGOS-tbc's `nagrand.cpp` and its world map hooks for the Ring of Blood (`world_outland.cpp`), the
 * world DB (the quests' start scripts, menus, paths, texts) and 2.4.3's Spell.dbc. Done here: the Ring of Blood's
 * foes watched by Gurgthock himself (a look each second: his quests again once his foe is gone); Abyssal Toss's dummy
 * (41283), its target's Abyssal Impact;
 * Reth'hedron's flight by his path's three points (in the fight). Not done: a Ring of Blood foe gone without dying
 * failing its quest (a script cannot tell a despawn from a death).
 */
module dmangos.content.nagrand;

import dmangos.scripting;

/// Lump: below 30% he gives up and sits, a minute friendly (the world DB's menu then gives the credit).
@creature("mob_lump")
struct Lump
{
    static immutable Ability[] abilities = [
        { label: "spearThrow", spell: 32_248, aim: Aim.victim, first: span(2000), every: span(20_000) },
    ];
    Abilities!abilities casts;
    // own timers: his minute friendly.
    enum Step : ubyte { unfriendly }
    Schedule!Step steps;
    bool friendly;

    void on(ref CreatureContext me, const ref Reset e)
    {
        if (!friendly)
            return;
        me.setFaction(Faction.friendly);
        me.standState(StandState.sit);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.removeAura(me.self, 16_093); // Self Visual - Sleep Until Cancelled
        me.standState(StandState.stand);
        me.say(me.random(2) ? -1_000_190 : -1_000_191, e.enemy); // "In Nagrand, food hunt ogre!", "You taste good ..."
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (friendly || !e.crossed(30))
            return;
        friendly = true;
        me.deathPrevention(on: true);
        me.say(-1_000_192); // "OK, OK! Lump give up!"
        me.evade();
        steps.after(Step.unfriendly, 60.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        friendly = false;
        me.deathPrevention(on: false);
        me.setFaction(1711); // (his own)
        me.standState(StandState.stand);
    }
}

/// A credit marker of "A Visit With The Ancestors": a player of the quest near, its credit and a vision's whisper.
@creature("npc_creditmarker_visit_with_ancestors")
struct VisitWithAncestors
{
    enum uint quest = 10_085, vision = 18_904;
    static immutable Area[] areas = [around("visit", 30)];
    Watched!areas watched;
    private static immutable uint[5] whispers = [16_011, 16_010, 16_007, 16_009, 16_008];
    // own timers: whom it credited, forgotten in five minutes (one may take the quest again).
    enum Step : ubyte { forget }
    Schedule!Step steps;
    ulong[32] credited; // players given this marker's credit (once each)

    void on(ref CreatureContext me, Arrived!"visit" e)
    {
        const marker = me.entryOf(me.self);
        if (me.questStatus(e.unit, quest) != QuestProgress.incomplete)
            return;
        foreach (ref g; credited)
        {
            if (g == e.unit.guid)
                return;
            if (g == 0)
            {
                g = e.unit.guid;
                break;
            }
        }
        if (!steps.pending(Step.forget))
            steps.after(Step.forget, 300.seconds);
        me.killCredit(e.unit, marker);
        Location here;
        me.locationOf(me.self, here);
        here.orientation = 0;
        if (const v = me.summon(vision, here, 30_000))
            me.sayAs(v, whispers[me.random(whispers.length)], e.unit); // "It is a beacon. ...", ...
    }

    void on(ref CreatureContext me, Step step) { credited[] = 0; }
}

/// Gurgthock: his quest taken, the fight is on (the world DB's start scripts bring the foe) and he gives no other
/// till the foe is gone (slain, or out of the ring).
@creature("npc_gurthock")
struct Gurgthock
{
    private static immutable uint[6] quests = [9962, 9967, 9970, 9972, 9973, 9977];
    private static immutable uint[6] foes = [18_398, 18_399, 18_400, 18_401, 18_402, 18_069];
    enum Location ring = Location(-707.214f, 7877.495f, 45.191f);
    // own timers: a look each second at the fight (CMaNGOS-tbc's world map hooks).
    enum Step : ubyte { watch }
    Schedule!Step steps;
    EntityRef fighter, foe;
    uint quest;
    ubyte waited;

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        if (quest == 0)
            return; // (his menu and his quests)
        me.consume();
        GossipMenu none;
        me.sendGossip(e.player, 9395, none); // "Get out of my way, $r. ..."
    }

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        foreach (i, q; quests)
            if (q == e.quest)
            {
                quest = q;
                fighter = e.player;
                foe = EntityRef.init;
                waited = 0;
                me.npcFlags(1); // (his menu, no quests)
                steps.after(Step.watch, 1.seconds);
            }
    }

    void on(ref CreatureContext me, Step step)
    {
        const which = foeOf(quest);
        if (!foe)
        {
            foe = me.creatureNearby(which, 80);
            if (!foe && ++waited > 40) // (none came)
                return over(me);
            return cast(void) steps.after(Step.watch, 1.seconds);
        }
        Location at;
        if (!me.locationOf(foe, at) || !me.alive(foe)) // (its time up, or slain)
            return over(me);
        if (distance(at, ring) > 50)
            me.despawn(foe); // (it left the ring)
        steps.after(Step.watch, 1.seconds);
    }

    private uint foeOf(uint q) const
    {
        foreach (i, one; quests)
            if (one == q)
                return foes[i];
        return 0;
    }

    private static float distance(Location a, Location b)
    {
        import std.math : sqrt;

        return sqrt((a.x - b.x) ^^ 2 + (a.y - b.y) ^^ 2 + (a.z - b.z) ^^ 2);
    }

    private void over(ref CreatureContext me)
    {
        quest = 0;
        foe = fighter = EntityRef.init;
        me.restoreNpcFlags();
    }
}

/// Reth'hedron the Subduer: Cripple, Shadow Bolt, Abyssal Toss at a victim out of reach; he cannot die: below 10% he
/// flees along his path, his words, and at its end the quest's credit for the players about.
@creature("npc_rethhedron")
struct Rethhedron
{
    enum uint target = 23_416;
    static immutable Ability[] abilities = [
        { label: "cripple", spell: 41_281, aim: Aim.victim, first: span(5000, 9000), every: span(20_000, 30_000),
          when: check("fighting") },
        { label: "shadowBolt", spell: 41_280, aim: Aim.victim, first: span(1000, 3000), every: span(3000, 5000),
          when: check("fighting") },
    ];
    Abilities!abilities casts;
    // own timers: Abyssal Toss (at a victim out of reach, half a second to two after each), his end after his path.
    enum Step : ubyte { toss, gone }
    Schedule!Step steps;
    bool yelled, finished;

    private void reset(ref CreatureContext me)
    {
        yelled = finished = false;
        me.deathPrevention(on: true);
        me.reactState(Reaction.aggressive);
        me.combatMovement(on: true);
        me.melee(on: true);
        me.rangedMode(on: true, 30);
    }
    void on(ref CreatureContext me, const ref Spawned e) { reset(me); }
    void on(ref CreatureContext me, const ref Reset e) { reset(me); }

    void on(ref CreatureContext me, const ref EnteredCombat e) { steps.after(Step.toss, 1.seconds); }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (finished)
            return;
        if (!yelled && e.crossed(40))
        {
            yelled = true;
            me.say(-1_000_966); // "I WILL CRUSH YOU LIKE A GNAT!"
        }
        if (!e.crossed(10))
            return;
        finished = true; // he flees
        me.interrupt();
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
        me.melee(on: false);
        me.moveNow(flight[0], 1, run: false);
    }

    private static immutable Location[3] flight = [Location(-1505.55f, 9770.33f, 200.328f),
        Location(-1531.0f, 9802.71f, 199.038f), Location(-1557.93f, 9834.34f, 200.949f)];

    /// Fleeing, he casts nothing.
    bool fighting(ref CreatureContext me) { return !finished; }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.gone)
            return me.despawn();
        if (finished || !me.inCombat)
            return;
        const v = me.victim;
        Location at;
        if (v && !me.inMeleeReach(v) && me.locationOf(v, at))
        {
            at.orientation = 0;
            if (const t = me.summon(target, at, 30_000))
            {
                if (me.castSpell(41_283, t) == ActionResult.ok) // Abyssal Toss
                {
                    me.playSound(10_667);
                    return cast(void) steps.after(Step.toss, (500 + me.random(1501)).msecs);
                }
                me.despawn(t);
            }
        }
        steps.after(Step.toss, 1.seconds);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (!finished || e.point < 1 || e.point > 3)
            return;
        if (e.point == 1)
            me.say(-1_000_967); // "You will regret this, mortal! Reth'hedron will return... ..."
        if (e.point < 3)
            me.moveNow(flight[e.point], e.point + 1, run: false);
        else
        {
            me.castSelf(41_340, triggered: true); // Reth'hedron Quest Complete
            me.castSelf(41_339, triggered: true); // Cosmetic - Legion Ring Purple Lightning (Self)
            steps.after(Step.gone, 2.seconds);
        }
    }
}

/// Abyssal Toss (41283, a dummy): its target, Reth'hedron's Target, casts Abyssal Impact where it lands.
@spell("spell_abyssal_toss") @spellIds(41_283)
struct AbyssalToss
{
    void on(ref SpellContext s, const ref EffectHit e) { s.castSpell(e.target, 41_284, e.target); }
}
