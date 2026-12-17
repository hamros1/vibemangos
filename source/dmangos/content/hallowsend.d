/**
 * Hallow's End's village attacks (2.4.3): every four hours of the festival the Shade of the Horseman flies over
 * Goldshire, Kharanos, Azure Watch, Brill, Razor Hill and Falconwing Square, setting them on fire; the villagers'
 * buckets put the fires out, and then he lands to fight; slain, he leaves a Large Jack-o'-Lantern to smash.
 *
 * Facts from CMaNGOS-tbc's `shade_of_the_horseman.cpp` and `world_map_scripts.cpp` (the villages, where he comes from,
 * his paths' numbers and the points that end them, his timers, the four phases, the matrons' and orphans' texts by
 * phase, the conditions of the village quests), the world DB (his paths in `script_waypoint`, the lines, the
 * menus' texts) and 2.4.3's Spell.dbc (each spell cast below is there).
 * - The continents' scripts (`dmangos.content.worldmaps`; Outland's, `dmangos.content.outlandmap`) keep each
 *   village's phase (`VillageWatch`): all clear, the
 *   Shade come, landed, his defeat; they tell the matrons the minutes to the next attack (the hour divisible by four,
 *   while Hallow's End, game event 12, is on), and answer the quests' conditions: Stop the Fires! while he burns
 *   one's village, The Headless Horseman after his defeat there, the fire drills while he is not there.
 * - A village's matron, as an attack is due and he is not there yet, calls him; her menu tells of the phase and of
 *   who the Horseman is.
 * - The Shade: his ghostly look, mount and laugh, his words, his fly-in setting fires below him, then circling; at
 *   148 seconds a bombing run (his warning, Conflagration on a player near each 2.5 seconds), at 268 his last
 *   warning, at 388 his triumph (the village all clear again, and he leaves). All fires within 100 yards out (once
 *   he circles), Stop the Fires!' credit for those near, his words, his landing, and he fights: Cleave, and
 *   Conflagration at one of his foes. Dead, his laugh, the victory event, his wisp's escape, his words, and the
 *   Large Jack-o'-Lantern by the village's flame bunny for five minutes; then the village all clear.
 * - A fire, lit, grows each three seconds to its full size (twenty), dims, spreads each 2 to 45 seconds to the fires
 *   within 7 yards while the Shade is in the village (practice fires always), and after four and a half minutes
 *   dies down to smoke; a bucket's splash puts it out, the thrower's credit.
 * - The orphans cry and say their fears while he is there, laugh when he is not; their menus by phase.
 * - The Large Jack-o'-Lantern: smashed once an hour, its loot and the Victory buff.
 * Done differently: his own periodic spells (Start Fire, Conflagrate) and a fire's own Fire aura, which this engine
 * does not pulse for a creature's own aura, are its script's timers; a fire lit or spread to is told so by a signal
 * besides the spell (whose target test is a spell script); a fire's size shrinks all at once when it goes out (no
 * call takes one stack of an aura); a village is the one within 350 yards, not its area. Not done: the timer's world
 * state, the matrons' GM menu option, the spell scripts (buckets, laughter's sounds: other lists).
 */
module dmangos.content.hallowsend;

import dmangos.scripting;

/// A village's phase of the attack.
enum ShadePhase : ubyte { allClear, spawned, landed, victory }

/// A village the Shade attacks: its map, where its matron stands, where he comes from, his five paths' first
/// number (fly-in, circling, bombing, landing, leaving) and the points that end the fly-in, the bombing run and the
/// landing.
struct Village
{
    uint map;
    Location centre, shadeAt;
    ubyte paths, flyInEnd, bombingEnd, landingEnd;
}

/// Goldshire, Kharanos, Azure Watch (the Alliance's), Brill, Razor Hill, Falconwing Square (the Horde's).
static immutable Village[6] villages = [
    { 0, Location(-9430, 56, 57), Location(-9528.89f, -13.00f, 73.86f, 1.03f), 0, 33, 12, 4 },
    { 0, Location(-5622, -473, 397), Location(-5528.38f, -588.79f, 433.17f, 1.65f), 25, 21, 12, 8 },
    { 530, Location(-4187, -12_501, 44), Location(-4086.78f, -12718.13f, 52.91f, 2.02f), 20, 22, 11, 4 },
    { 0, Location(2240, 283, 35), Location(2345.15f, 255.90f, 64.03f, 3.41f), 15, 25, 18, 4 },
    { 1, Location(356, -4742, 10), Location(143.97f, -4824.72f, 19.11f, 0.52f), 5, 43, 13, 7 },
    { 530, Location(9516, -6815, 17), Location(9358.97f, -6712.82f, 53.87f, 5.64f), 10, 25, 14, 5 },
];
private enum size_t falconwing = 5;

/// The village within 350 yards of `at` (on `map`; uint.max: any), villages.length if none.
size_t villageAt(Location at, uint map = uint.max)
{
    foreach (i, ref v; villages)
        if ((map == uint.max || v.map == map) && v.centre.distanceSq2d(at) < 350f * 350f)
            return i;
    return villages.length;
}

/// The village phases' news to a continent's script (its value the village).
enum Tag shadeCame = tag!"hallowsend.shade_came";
enum Tag shadeLanded = tag!"hallowsend.shade_landed"; /// ditto
enum Tag shadeDefeated = tag!"hallowsend.shade_defeated"; /// ditto
enum Tag villageClear = tag!"hallowsend.village_clear"; /// ditto
/// The questions a continent's script answers: the asker's village's phase plus one; the minutes to the next attack.
enum Tag askPhase = tag!"hallowsend.phase";
enum Tag askClock = tag!"hallowsend.clock"; /// ditto
/// A fire is lit (by the Shade or a spreading fire).
enum Tag ignite = tag!"hallowsend.ignite";

private enum uint hallowsEnd = 12, shade = 23_543, fire = 23_537, flameBunny = 23_686, jackOLantern = 186_887,
    fireAura = 42_074, fireSize = 42_091, dimFire = 42_154;

/// The villages' phases, kept by a continent's script (`dmangos.content.worldmaps`), which hands it its signals,
/// questions and conditions.
struct VillageWatch
{
    ShadePhase[villages.length] phase;

    /// A signal of its own (`shadeCame` ... `villageClear`); false if not one.
    bool signal(ref WorldMapContext w, const ref Signal e)
    {
        const v = cast(size_t) e.value;
        if (v >= villages.length)
            return false;
        if (e.id == shadeCame)
            phase[v] = ShadePhase.spawned;
        else if (e.id == shadeLanded)
            phase[v] = ShadePhase.landed;
        else if (e.id == shadeDefeated)
            phase[v] = ShadePhase.victory;
        else if (e.id == villageClear)
            phase[v] = ShadePhase.allClear;
        else
            return false;
        return true;
    }

    /// Answers `askPhase` (the asker's village's phase plus one) and `askClock` (the minutes to the next attack,
    /// 240 down to 1, the hour divisible by four; 0 out of Hallow's End).
    void asked(ref WorldMapContext w, const ref Asked e)
    {
        if (e.id == askClock)
        {
            if (!w.gameEventActive(hallowsEnd))
                return;
            const minute = w.minuteOfDay;
            w.answer(60 - minute % 60 + 60 * (3 - minute / 60 % 4));
            return;
        }
        Location at;
        if (e.id != askPhase || !w.locationOf(e.from, at))
            return;
        const v = villageAt(at, w.mapId);
        if (v < villages.length)
            w.answer(phase[v] + 1);
    }

    /// The village quests' conditions (`INSTANCE_CONDITION_ID_FIRE_BRIGADE_PRACTICE_GOLDSHIRE` 18000 ...), for the
    /// player asking: the fire drills while the Shade is not in their village, Stop the Fires! while he burns it, The
    /// Headless Horseman after his defeat there.
    void condition(ref WorldMapContext w, const ref InstanceCondition e)
    {
        Location at;
        if (e.id < 18_000 || e.id > 18_009 || !w.locationOf(e.player, at))
            return;
        const v = villageAt(at, w.mapId);
        if (v >= villages.length)
            return;
        const horde = v >= 3, id = e.id - 18_000;
        bool holds;
        if (id < 6)
            holds = v == id && phase[v] != ShadePhase.spawned;
        else if (id < 8)
            holds = horde == (id == 7) && phase[v] == ShadePhase.spawned;
        else
            holds = horde == (id == 9) && phase[v] == ShadePhase.victory;
        if (holds)
            w.answer(1);
    }
}

/// The phase of the village `me` is in (the continent's answer); allClear if unknown.
private ShadePhase phaseHere(Ctx)(ref Ctx me)
{
    const answer = me.askDungeon(askPhase);
    return answer > 0 && answer <= ShadePhase.max + 1 ? cast(ShadePhase) (answer - 1) : ShadePhase.allClear;
}

/// A village's orphan matron (Masked 23973 of the Horde, Costumed 24519 of the Alliance): she calls the Shade as an
/// attack is due; her menu by the village's phase.
@creature("npc_orphan_matron")
struct OrphanMatron
{
    // own timers: the continent's attack clock, read once a minute (CMaNGOS-tbc's continent timer).
    enum Step : ubyte { clock }
    Schedule!Step steps;
    int lastClock;

    void on(ref CreatureContext me, const ref Spawned e) { steps.every(Step.clock, 60.seconds); }

    void on(ref CreatureContext me, Step step)
    {
        const left = me.askDungeon(askClock);
        const due = lastClock > 0 && left > lastClock; // the countdown began again
        lastClock = left;
        if (!due)
            return;
        const phase = phaseHere(me);
        const v = villageAt(me.location);
        if (phase == ShadePhase.spawned || phase == ShadePhase.landed || v >= villages.length)
            return;
        me.summon(shade, villages[v].shadeAt, 30 * 60_000);
    }

    /// Gone unbeaten (landed and left alone): the village is clear for the next attack.
    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        const phase = phaseHere(me);
        if (e.gone && (phase == ShadePhase.spawned || phase == ShadePhase.landed))
            me.signalDungeon(villageClear, cast(int) villageAt(me.location));
    }

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        me.consume();
        static immutable uint[4] masked = [11_473, 11_474, 11_475, 11_476], costumed = [11_143, 11_177, 11_145, 11_147];
        GossipMenu menu;
        menu.add(GossipIcon.chat, "Who is the Headless Horseman?", 1);
        const phase = phaseHere(me);
        me.sendGossip(e.player, me.self.entry == 24_519 ? costumed[phase] : masked[phase], menu);
    }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        if (e.menu != 0 || e.action != 1)
            return;
        me.consume();
        GossipMenu none;
        me.sendGossip(e.player, 11_590, none, withQuests: false);
    }
}

/// A Touring (23712) or Traveling (23971) Orphan: each 30 to 60 seconds afraid, crying, while the Shade is in the
/// village, laughing when he is not; its menu by the phase.
@creature("npc_orphan")
struct Orphan
{
    // own timers: its cries and laughter at its pace, no fight.
    enum Step : ubyte { act }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e) { steps.after(Step.act, (5 + me.random(11)).seconds); }

    void on(ref CreatureContext me, Step step)
    {
        const phase = phaseHere(me);
        if (phase == ShadePhase.spawned || phase == ShadePhase.landed)
        {
            // "What's happening?", "I want to go back to the orphanage!", "Matron!  Is that bad man going to eat us?",
            // "If my dad were alive, he would put out the fires!", "If my mom were alive, she would put out the fires!"
            me.say(-1_015_132 - cast(int) me.random(5));
            me.castSelf(43_323); // Human Child's Crying (the orcs' too)
        }
        else
            me.castSelf(me.self.entry == 23_712 ? 43_321 : 43_324); // Human or Orc Child's Laughter
        steps.after(Step.act, (30 + me.random(31)).seconds);
    }

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        me.consume();
        const touring = me.self.entry == 23_712;
        uint text;
        final switch (phaseHere(me))
        {
        case ShadePhase.allClear:
            text = touring ? 11_359 : 11_477;
            break;
        case ShadePhase.spawned, ShadePhase.landed:
            text = 11_356;
            break;
        case ShadePhase.victory:
            text = touring ? 11_358 : 11_479;
            break;
        }
        GossipMenu none;
        me.sendGossip(e.player, text, none, withQuests: false);
    }
}

/// The Shade of the Horseman over a village (see the module's comment).
@creature("npc_shade_of_the_horseman")
struct ShadeOfTheHorseman
{
    static immutable Ability[] abilities = [
        { label: "cleave", spell: 15_496, first: span(3000, 8000), every: span(5000, 12_000) },
        { label: "conflagration", spell: 42_869, aim: Aim.random, first: span(5000, 6000),
            every: span(10_000, 30_000) },
    ];
    Abilities!abilities casts;

    // own timers: his attack's (148, 268, 388 seconds), his Start Fire and Conflagrate auras' pulses (which do not
    // pulse on himself), his fires' test.
    enum Step : ubyte { startFire, firesOut, bombing, warning, fail, conflagrate }
    Schedule!Step steps;
    size_t village = villages.length;
    bool circling, landing;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.spellList(uint.max);
        village = villageAt(me.location);
        if (village >= villages.length)
            return;
        me.castSelf(42_575, triggered: true); // Climax Ghost Visual
        me.castSelf(44_738, triggered: true); // Shade Duration
        me.castSelf(43_884, triggered: true); // Maniacal Laugh, Delayed 17
        me.reactState(Reaction.passive);
        me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: true);
        me.flying(on: true);
        me.mount(22_653);
        // "Prepare yourselves, the bells have tolled! ..."
        me.say(-1_015_124);
        me.signalDungeon(shadeCame, cast(int) village);
        me.walkScriptPath(villages[village].paths);
        steps.every(Step.startFire, 1250.msecs);
        steps.after(Step.bombing, 148.seconds);
        steps.after(Step.warning, 268.seconds);
        steps.after(Step.fail, 388.seconds);
    }

    void on(ref CreatureContext me, const ref WaypointReached e)
    {
        if (village >= villages.length)
            return;
        const v = villages[village];
        if (e.path == v.paths && e.point == v.flyInEnd) // circle the village, set no more fires
        {
            circling = true;
            steps.cancel(Step.startFire);
            me.walkScriptPath(v.paths + 1);
            steps.after(Step.firesOut, 5.seconds);
        }
        else if (e.path == v.paths + 2 && e.point == 3) // the bombing run
            steps.every(Step.conflagrate, 2500.msecs);
        else if (e.path == v.paths + 2 && e.point == v.bombingEnd) // back to circling
        {
            steps.cancel(Step.conflagrate);
            me.walkScriptPath(v.paths + 1);
        }
        else if (e.path == v.paths + 3 && e.point == v.landingEnd) // landed: he fights
        {
            me.flying(on: false);
            me.mount(0);
            me.wander(5);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            me.reactState(Reaction.aggressive);
        }
        else if (e.path == v.paths + 4 && e.point == 7)
            me.despawn();
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.startFire:
            setFires(me);
            break;
        case Step.firesOut:
            if (landing)
                break;
            if (burning(me))
                steps.after(Step.firesOut, 2.seconds);
            else
                land(me);
            break;
        case Step.bombing:
            me.say(-1_015_125); // "The sky is dark.  The fire burns.  You strive in vain as Fate's wheel turns."
            if (circling)
                me.walkScriptPath(villages[village].paths + 2);
            break;
        case Step.warning:
            me.say(-1_015_126); // "The town still burns, a cleansing fire!  Time is short, I'll soon retire!"
            break;
        case Step.fail:
            fail(me);
            break;
        case Step.conflagrate:
            conflagrate(me);
            break;
        }
    }

    /// The fires below him not yet lit, lit (Start Fire's target test).
    private void setFires(ref CreatureContext me)
    {
        EntityRef[16] found;
        foreach (one; found[0 .. me.creaturesNearby(fire, 30, found[])])
            if (!me.hasAura(one, fireAura))
            {
                me.castSpell(42_142, one, triggered: true); // Start Fire trail
                me.signal(one, ignite);
            }
    }

    /// Whether a fire within 100 yards burns (All Fires Out Test).
    private bool burning(ref CreatureContext me)
    {
        EntityRef[64] found;
        foreach (one; found[0 .. me.creaturesNearby(fire, 100, found[])])
            if (me.hasAura(one, fireAura))
                return true;
        return false;
    }

    /// All fires out: Stop the Fires!' credit, his words, his landing.
    private void land(ref CreatureContext me)
    {
        landing = true;
        foreach (step; [Step.bombing, Step.warning, Step.fail, Step.conflagrate])
            steps.cancel(step);
        me.castSelf(42_242, triggered: true); // Quest Credit, 1
        me.say(-1_015_127); // "My flames have died, left not a spark. I shall send you myself, to the lifeless dark."
        me.signalDungeon(shadeLanded, cast(int) village);
        me.walkScriptPath(villages[village].paths + 3);
    }

    /// His time up: his triumph, the village all clear, and he leaves.
    private void fail(ref CreatureContext me)
    {
        if (landing)
            return;
        steps.clear();
        me.say(-1_015_131); // "Fire consumes! You've tried and failed.  Let there be no doubt, justice prevailed!"
        me.signalDungeon(villageClear, cast(int) village);
        if (village == falconwing)
            me.walkScriptPath(villages[village].paths + 4);
        else
            me.despawn();
    }

    /// A Conflagration from the sky at a player near.
    private void conflagrate(ref CreatureContext me)
    {
        EntityRef[16] found;
        const n = me.playersNearby(40, found[]);
        if (n == 0)
            return;
        const target = found[me.random(cast(uint) n)];
        me.say(-1_015_129); // "Harken, cur!  Tis you I spurn!  Now feel... the burn!" (its emote)
        me.say(-1_015_128, target); // (its yell)
        me.castSelf(48_149, triggered: true); // Horseman's Conflagration Sound
        me.castSpell(42_380, target, triggered: true);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        steps.clear();
        if (village < villages.length)
            me.signalDungeon(shadeDefeated, cast(int) village);
        me.castSelf(43_886, triggered: true); // Maniacal Laugh, Delayed 9
        me.castSelf(42_682, triggered: true); // Victory Event
        me.castSelf(43_034, triggered: true); // Wisp Escape Missile
        // "So eager you are, for my blood to spill. Yet to vanquish me, 'tis my head you must kill!"
        me.say(-1_015_130);
        Location at = me.location;
        if (const bunny = me.creatureNearby(flameBunny, 100))
            me.locationOf(bunny, at);
        me.summonObject(jackOLantern, at, 310); // its five minutes, and a little
    }
}

/// The Horseman's Conflagration: its tick is a share of the burning one's health, its value in hundredths.
@spell("spell_headless_horseman_conflagration") @spellIds(42_380)
struct HorsemanConflagration
{
    void on(ref SpellContext s, const ref AuraTicked e)
    {
        if (e.effect == 0)
            s.setAmount(cast(int) (ulong(s.maxHealth(e.target)) * e.amount / 100));
    }
}

/// A Headless Horseman fire (see the module's comment). It cannot die.
@creature("npc_headless_horseman_fire")
struct HorsemanFire
{
    // own timers: its Fire aura's three-second growth (which does not pulse on itself), its spreading, its dying down.
    enum Step : ubyte { grow, spread, shrink }
    Schedule!Step steps;
    ubyte size;
    bool lit, full, shrinking, practice;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.deathPrevention(on: true);
        me.spellList(uint.max);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == ignite)
            light(me);
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        switch (e.spell)
        {
        case 42_132, 42_079: // Start Fire, Spread Fire
            light(me);
            break;
        case 43_715: // Start Fire (Guard): a practice fire, always spreading
            practice = true;
            me.castSelf(42_075); // Visual - Large Fire
            light(me);
            break;
        case 42_114, 42_228, 42_348, 43_898: // Fire Extinguish
            if (!lit)
                break;
            putOut(me, smoke: false);
            if (e.caster.isPlayer)
                me.killCredit(e.caster, fire);
            break;
        default:
            break;
        }
    }

    /// CMaNGOS-tbc's AI events from the spell scripts: put out (1001), a practice fire (1002).
    void on(ref CreatureContext me, const ref AiEvent e)
    {
        if (e.type == 1001 && lit)
            putOut(me, smoke: false);
        else if (e.type == 1002)
        {
            practice = true;
            me.castSelf(42_075);
        }
    }

    private void light(ref CreatureContext me)
    {
        if (lit)
            return;
        lit = true;
        me.castSelf(42_176, triggered: true); // Invisible Campfire, Create
        me.castSelf(fireAura, triggered: true);
        me.castSelf(42_112, triggered: true); // Update Size
        steps.every(Step.grow, 3.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.grow:
            if (shrinking)
            {
                if (--size <= 1)
                    putOut(me, smoke: true);
                break;
            }
            if (full)
                break;
            me.castSelf(fireSize, triggered: true);
            if (++size >= 20)
            {
                full = true;
                me.castSelf(dimFire, triggered: true);
                steps.after(Step.shrink, 270.seconds);
                steps.after(Step.spread, (1 + me.random(3)).seconds);
            }
            break;
        case Step.spread:
            if (shrinking)
                break;
            if (practice || phaseHere(me) == ShadePhase.spawned)
            {
                me.castSelf(42_079, triggered: true); // Spread Fire
                EntityRef[8] found;
                foreach (one; found[0 .. me.creaturesNearby(fire, 7, found[])])
                    if (!me.hasAura(one, fireAura))
                        me.signal(one, ignite);
            }
            steps.after(Step.spread, (2 + me.random(44)).seconds);
            break;
        case Step.shrink:
            shrinking = true;
            break;
        }
    }

    /// Out: its auras gone, the campfire with them; smoke if it died down.
    private void putOut(ref CreatureContext me, bool smoke)
    {
        steps.clear();
        foreach (aura; [fireAura, fireSize, dimFire, 42_075])
            me.removeAura(me.self, aura);
        me.castSelf(42_178, triggered: true); // Invisible Campfire, Remove
        if (smoke)
            me.castSelf(42_355, triggered: true); // Smoke
        lit = full = shrinking = false;
        size = 0;
    }
}

/// The Large Jack-o'-Lantern the Shade leaves: smashed once an hour each (its loot and Victory!); five minutes on,
/// the village all clear.
@gameObject("go_large_jack_o_lantern")
struct LargeJackOLantern
{
    enum uint looted = 44_246;
    // own timers: its five minutes, the victory's end.
    enum Step : ubyte { clear }
    Schedule!Step steps;

    void on(ref GameObjectContext it, const ref Spawned e) { steps.after(Step.clear, 300.seconds); }

    void on(ref GameObjectContext it, Step step)
    {
        const v = villageAt(it.location);
        if (v < villages.length)
            it.signalDungeon(villageClear, cast(int) v);
    }

    void on(ref GameObjectContext it, const ref ObjectUsed e)
    {
        it.consume();
        GossipMenu menu;
        const smashed = it.hasAura(e.player, looted);
        if (!smashed)
            menu.add(GossipIcon.chat, "Smash the pumpkin!", 1);
        it.sendGossip(e.player, smashed ? 12_138 : 12_137, menu);
    }

    void on(ref GameObjectContext it, const ref GossipSelect e)
    {
        if (e.action != 1 || it.hasAura(e.player, looted))
            return;
        it.castSpell(e.player, 44_242, e.player, triggered: true); // Loot Large Jack-o'-Lantern
        it.castSpell(e.player, looted, e.player, triggered: true);
        it.castSpell(e.player, 42_265, e.player, triggered: true); // Victory!
        GossipMenu none;
        it.sendGossip(e.player, 60_003, none);
    }
}

unittest
{
    import dmangos.content.testhost : Driven;

    // The Shade over Goldshire: his fly-in, his circling once it ends, the fires' test, his landing.
    auto s = Driven!(dmangos.content.hallowsend).make("npc_shade_of_the_horseman");
    s.host.here = villages[0].shadeAt;
    s.raise(Spawned());
    assert(s.host.did("say -1015124") && s.host.did("script path 0") && s.host.did("cast 42575"), "he comes");
    s.raise(WaypointReached(0, 33));
    assert(s.host.did("script path 1"), "he circles");
    s.tick(5000);
    assert(s.host.did("cast 42242") && s.host.did("script path 3"), "no fire burns: he lands");
    s.raise(WaypointReached(3, 4));
    assert(s.host.did("wander 5"), "landed");
    s.raise(Died());
    assert(s.host.did("say -1015130"), "his last words");

    // A fire: lit, it grows.
    auto f = Driven!(dmangos.content.hallowsend).make("npc_headless_horseman_fire");
    f.raise(Spawned());
    f.raise(SpellHit(f.host.player, 42_132, 4));
    assert(f.host.did("cast 42074") && f.host.did("cast 42176"), "lit");
    f.tick(3000);
    assert(f.host.did("cast 42091"), "it grows");
    f.raise(SpellHit(f.host.player, 42_348, 16));
    assert(f.host.did("cast 42178"), "put out");
}
