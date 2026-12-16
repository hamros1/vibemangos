/// Zul'Aman (map 568): the four first bosses: Akil'zon, Nalorakk, Jan'alai and Halazzi.
///
/// Facts from CMaNGOS-tbc's `boss_akilzon`, `boss_nalorakk`, `boss_janalai` and `boss_halazzi` (their timers and
/// choices, with its spell code for Electrical Storm, Hatch Eggs, Fire Bomb and Surge), 2.4.3's Spell.dbc (each spell
/// below is there) and broadcast_text (each line; one is script_text's).
/// - Akil'zon: Static Disruption and Gust of Wind at a player not his victim, Call Lightning at it; his storm: the sky
///   darkens, and 8.5 seconds on Electrical Storm lifts a player in its eye, the storm striking all others harder each
///   second; each minute his eagles (eight at most) swooping at players; Berserk at ten minutes; beyond his platform
///   he goes home.
/// - Nalorakk: Brutal Swipe, Mangle and Surge (at one beyond his reach, his words) as a troll; each 45 seconds a bear
///   for 30 (his words): Lacerating Slash, Rend Flesh, Deafening Roar; Berserk; beyond his ramp he goes home.
/// - Jan'alai: Flame Breath; his hatchers every 90 seconds to the eggs, each hatching more of them each time, and
///   their hatchlings at the raid; at 35% all eggs hatch (his words); every 30 seconds, from 55, his fire bombs: at the
///   middle, all pulled to him, walls of fire about, bombs falling around and bursting; Enrage at 20% or five
///   minutes; Berserk; out of his hall he goes home.
/// - Halazzi: Frenzy and Saber Lash (his words); at 75%, 50% and 25% his lynx's spirit splits from him (Transfigure,
///   his words): he as a troll with Lightning Totems and Earth or Flame Shock, the lynx (Lynx Flurry, Shred Armor);
///   either low, they join (his words) with that health; at the last both his ways, and he can die; Berserk.
/// (Not done: the eagles' paths (none in the world DB): they keep their places. Done in the script, as this engine
/// has it not: Electrical Storm's growing strikes, its eye; the eggs hatched (Hatch Eggs, Hatch All Eggs), the bombs
/// set and burst (Fire Bomb), all pulled to Jan'alai; the hatchers summoned at their paths' heads (the spells' place
/// is CMaNGOS-tbc's script target, which this world has not).)
module dmangos.content.zulamanbosses;

import core.time : Duration;
import dmangos.scripting;
import dmangos.content.zulaman : storm, waveCleared, waveReset, wavesGone, bearWave;

/// It says one of two lines at a player it kills.
private void killed(ref CreatureContext me, const ref KilledUnit e, uint first, uint second)
{
    if (e.victim.isPlayer)
        me.sayText(me.random(2) ? second : first);
}

// Akil'zon -----------------------------------------------------------------------------------------------------------

private immutable Location[8] eaglePlaces = [Location(355.3323f, 1410.864f, 91.63957f, 5.856256f),
    Location(356.3942f, 1419.819f, 91.7244f, 4.567829f), Location(369.0859f, 1378.073f, 91.78802f, 0.4234844f),
    Location(362.5441f, 1379.941f, 91.75828f, 5.741418f), Location(396.0498f, 1398.616f, 91.4911f, 4.309737f),
    Location(394.6324f, 1394.008f, 91.79617f, 1.772357f), Location(385.948f, 1430.281f, 92.62734f, 3.174874f),
    Location(381.914f, 1433.974f, 91.65897f, 6.053235f)];

@creature("boss_akilzon")
struct Akilzon
{
    static immutable Ability[] abilities = [
        { label: "staticDisruption", spell: 43_622, aim: Aim.randomPlayerNotVictim, first: span(7000, 14_000),
          every: span(7000, 14_000) },
        { label: "callLightning", spell: 43_661, aim: Aim.victim, first: span(15_000, 25_000),
          every: span(15_000, 25_000) },
        { label: "gustOfWind", spell: 43_621, aim: Aim.randomPlayerNotVictim, first: span(20_000, 30_000),
          every: span(20_000, 30_000) },
        { label: "berserk", spell: 45_078, aim: Aim.self, first: span(600_000), say: 23_236 },
    ];
    Abilities!abilities casts;
    EntityRef[8] eagles;
    // own timers: his storm (the sky, then the storm 8.5 seconds on, its end), his eagles each minute, a look at his
    // platform each second.
    enum Step : ubyte { sky, storm, calm, eagles, leash }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(23_235); // "I be da predator! You da prey..."
        steps.after(Step.sky, 42.seconds);
        steps.after(Step.eagles, 62.seconds);
        steps.after(Step.leash, 1.seconds);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        foreach (ref one; eagles)
            if (one)
            {
                me.despawn(one);
                one = EntityRef.init;
            }
        clearSky(me);
        steps.clear();
    }

    void on(ref CreatureContext me, const ref KilledUnit e) { killed(me, e, 23_233, 23_234); }
    void on(ref CreatureContext me, const ref Died e)
    {
        me.sayText(23_232); // "You can't... kill... me spirit!"
        clearSky(me);
        steps.clear();
    }

    /// The sky clear again, if it darkened for a storm.
    private void clearSky(ref CreatureContext me)
    {
        if (steps.pending(Step.storm) || steps.pending(Step.calm))
            me.signalDungeon(storm, 0);
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        foreach (ref one; eagles)
            if (one == e.summoned)
                one = EntityRef.init;
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.sky:
            me.signalDungeon(storm, 1);
            steps.after(Step.storm, 8500.msecs);
            steps.after(Step.sky, (54_000 + me.random(6001)).msecs);
            break;
        case Step.storm:
            if (const who = me.selectTarget(Pick.random, PickFilter.player))
                if (me.castSpell(43_648, who) == ActionResult.ok) // Electrical Storm
                    me.sayText(23_603); // "An electrical storm appears!"
            steps.after(Step.calm, 8.seconds);
            break;
        case Step.calm:
            me.signalDungeon(storm, 0);
            break;
        case Step.eagles:
            if (me.random(2))
                me.sayText(23_931); // "Feed, me bruddahs!"
            else
                me.say(-1_568_028); // "Come, and join me bruddahs!"
            foreach (i, ref one; eagles)
                if (!one || !me.alive(one))
                    one = me.summon(24_858, eaglePlaces[i]); // Soaring Eagle
            steps.after(Step.eagles, 60.seconds);
            break;
        case Step.leash:
            Location at;
            if (me.locationOf(me.self, at) && at.x < 336.259f)
                return me.evade();
            steps.after(Step.leash, 1.seconds);
            break;
        }
    }
}

@creature("mob_soaring_eagle")
struct SoaringEagle
{
    // own timers: its swoop, again 2-12 seconds after it lands.
    enum Step : ubyte { swoop }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.flying(on: true);
        me.combatMovement(on: false);
        me.melee(on: false);
        me.zoneCombat();
        steps.after(Step.swoop, (4000 + me.random(8001)).msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (const who = me.selectTarget(Pick.random, PickFilter.player))
            if (me.castSpell(44_732, who) == ActionResult.ok) // Eagle Swoop
                me.playSound(12_196);
        steps.after(Step.swoop, (2000 + me.random(10_001)).msecs);
    }
}

/// Electrical Storm (43648): its eye about the one it lifts (Electrical Storm's area, 44007), and each second the
/// storm striking all but those in the eye, 800 more each time (CMaNGOS-tbc's periodic trigger).
@spell("spell_akilzon_electrical_storm") @spellIds(43_648)
struct ElectricalStorm
{
    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 0)
            it.castSpell(e.target, 44_007, e.target);
    }

    void on(ref SpellContext it, const ref AuraTicked e)
    {
        if (e.effect != 1)
            return;
        it.consume();
        it.castCustom(e.caster, 43_657, e.target, [cast(int)(800 * e.tick), 0, 0]);
    }
}

/// Electrical Storm's strike (43657): never at one in its eye.
@spell("spell_akilzon_electrical_storm_strike") @spellIds(43_657)
struct ElectricalStormStrike
{
    void on(ref SpellContext it, const ref TargetChecked e)
    {
        if (it.hasAura(e.target, 44_007) || it.hasAura(e.target, 43_648))
            it.exclude();
    }
}

// Nalorakk -----------------------------------------------------------------------------------------------------------

/// Where he waits with each pack, how near a player sets it on, and his words.
private immutable Location[4] packPlaces = [Location(16.9616f, 1414.6f, 11.9265f, 6.231f),
    Location(-52.46344f, 1419.698f, 27.29911f, 0), Location(-80.22266f, 1375.835f, 40.75975f, 1.570796f),
    Location(-79.59927f, 1300.431f, 48.5325f, 1.570796f)];
private immutable uint[4] packWords = [22_144, 22_146, 22_151, 22_155];

@creature("boss_nalorakk")
struct Nalorakk
{
    enum Phase : ubyte { troll, bear }
    static immutable Move!Phase[] moves = [
        { from: Phase.troll, to: Phase.bear, after: 45_000 },
        { from: Phase.bear, to: Phase.troll, after: 30_000 },
    ];
    Phases!(Phase, moves) phase;
    static immutable Ability[] abilities = [
        { label: "brutalSwipe", spell: 42_384, aim: Aim.victim, first: span(12_000), every: span(7000, 15_000),
          phases: inPhases(Phase.troll) },
        { label: "mangle", spell: 42_389, aim: Aim.victim, first: span(15_000), every: span(3000, 15_000),
          phases: inPhases(Phase.troll) },
        { label: "surge", spell: 42_402, aim: Aim.randomPlayerBeyondReach, first: span(20_000),
          every: span(15_000, 32_500), say: 23_167, phases: inPhases(Phase.troll) },
        { label: "laceratingSlash", spell: 42_395, aim: Aim.victim, first: span(5000, 8000), every: span(20_000),
          phases: inPhases(Phase.bear) },
        { label: "rendFlesh", spell: 42_397, aim: Aim.victim, first: span(6000, 10_000), every: span(6000, 10_000),
          phases: inPhases(Phase.bear) },
        { label: "deafeningRoar", spell: 42_398, aim: Aim.self, first: span(15_000, 25_000),
          every: span(15_000, 20_000), phases: inPhases(Phase.bear) },
        { label: "berserk", spell: 45_078, aim: Aim.self, first: span(600_000), say: 23_170 },
    ];
    Abilities!abilities casts;
    static immutable Area[] areas = [around("pack0", 45, outOfCombat: true), around("pack1", 37, outOfCombat: true),
        around("pack2", 35, outOfCombat: true), around("pack3", 60, outOfCombat: true)];
    Watched!areas watched;
    ubyte pack;      // the pack he waits with
    bool packSent;
    // own timers: a look at his ramp each second in a fight.
    enum Step : ubyte { leash }
    Schedule!Step steps;

    void on(ref CreatureContext me, Arrived!"pack0" e) { near(me, 0); }
    void on(ref CreatureContext me, Arrived!"pack1" e) { near(me, 1); }
    void on(ref CreatureContext me, Arrived!"pack2" e) { near(me, 2); }
    void on(ref CreatureContext me, Arrived!"pack3" e) { near(me, 3); }

    /// A player near enough to the pack `which` he waits with: his words, the pack at them.
    private void near(ref CreatureContext me, ubyte which)
    {
        if (packSent || pack != which)
            return;
        packSent = true;
        me.sayText(packWords[pack]);
        me.signalDungeon(bearWave);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == waveReset)
            packSent = false;
        else if (e.id == waveCleared && e.value < 3)
        {
            me.sayText(22_145); // "Mua-ha-ha!"
            me.moveNow(packPlaces[e.value + 1], 1, run: true);
        }
        else if (e.id == waveCleared)
            pack = 4;
        else if (e.id == wavesGone && !me.inCombat)
        {
            pack = cast(ubyte) e.value;
            me.teleport(packPlaces[pack < 4 ? pack : 3]);
            if (pack < 4)
                await(me);
        }
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != 1 || pack >= 3)
            return;
        ++pack;
        await(me);
    }

    /// At his pack's place: a player already there sets it on.
    private void await(ref CreatureContext me)
    {
        me.faceAngle(packPlaces[pack].orientation);
        packSent = false;
        static immutable ubyte[4] reach = [45, 37, 35, 60]; // (as his areas)
        if (me.playerNearby(reach[pack])) // one already there
            near(me, pack);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(23_166); // "You be dead soon enough!"
        steps.after(Step.leash, 1.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        Location at;
        if (me.locationOf(me.self, at) && at.y > 1378.009f)
            return me.evade();
        steps.after(Step.leash, 1.seconds);
    }

    void on(ref CreatureContext me, Entered!(Phase.bear) e)
    {
        me.interrupt();
        if (me.castSelf(42_377, triggered: true) == ActionResult.ok) // Shape of the Bear
        {
            me.sayText(24_263); // "%s transforms into a bear!"
            me.sayText(23_168); // "You call on da beast, you gonna get more dan you bargain for!"
        }
        me.equip(0);
    }

    void on(ref CreatureContext me, Entered!(Phase.troll) e)
    {
        me.restoreEquipment();
        if (me.inCombat)
            me.sayText(23_169); // "Make way for da Nalorakk!"
    }

    void on(ref CreatureContext me, const ref KilledUnit e) { killed(me, e, 23_171, 23_172); }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(23_173); } // "I... be waitin' on da udda side...."
}

/// Surge (42402): its caster's melee held through the charge (44960).
@spell("spell_surge_nalorakk") @spellIds(42_402)
struct SurgeNalorakk
{
    void on(ref SpellContext it, const ref SpellCast e) { it.castSpell(e.caster, 44_960, e.caster); }
}

// Jan'alai -----------------------------------------------------------------------------------------------------------

private enum uint dragonhawkEgg = 23_817, fireBomb = 23_920, hatcherRight = 23_818, hatcherLeft = 24_504;
private immutable Location janalaiCenter = Location(-34.316f, 1149.64f, 19.155f, 3.119f);

@creature("boss_janalai")
struct Janalai
{
    static immutable Ability[] abilities = [
        { label: "flameBreath", spell: 43_140, aim: Aim.randomPlayer, first: span(8000), every: span(8000) },
        { label: "enrage", spell: 44_779, aim: Aim.self, first: span(300_000), when: check("notEnraged") },
        { label: "lowEnrage", spell: 44_779, aim: Aim.self, first: span(0), when: check("lowAndNotEnraged") },
        { label: "hatchAll", spell: 43_144, aim: Aim.self, first: span(0), say: 22_838, when: check("hatchAllNow") },
        { label: "berserk", spell: 47_008, aim: Aim.self, first: span(600_000), say: 23_588 },
    ];
    Abilities!abilities casts;
    bool enraged, hatchedAll;
    EntityRef[2] hatchers;
    EntityRef[64] bombs;
    ubyte bombCount, bombTicks;
    // own timers: his hatchers (10 seconds in, then each 90), his fire bombs (55 seconds in, then each 30: one each
    // tenth of a second for five, their burst 3.5 seconds on), a look at his hall each second.
    enum Step : ubyte { hatchers, bombs, bomb, burst, leash }
    Schedule!Step steps;

    bool notEnraged(ref CreatureContext me) { return !enraged; }
    bool lowAndNotEnraged(ref CreatureContext me) { return !enraged && me.healthPercentOf(me.self) <= 20; }
    bool hatchAllNow(ref CreatureContext me) { return !hatchedAll && me.healthPercentOf(me.self) <= 35; }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(23_590); // "Spirits of da wind be your doom!"
        steps.after(Step.hatchers, 10.seconds);
        steps.after(Step.bombs, 55.seconds);
        steps.after(Step.leash, 1.seconds);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        enraged = hatchedAll = false;
        foreach (one; bombs[0 .. bombCount])
            me.despawn(one);
        bombCount = 0;
        foreach (ref one; hatchers)
            if (one)
            {
                me.despawn(one);
                one = EntityRef.init;
            }
        steps.clear();
    }

    void on(ref CreatureContext me, const ref KilledUnit e) { killed(me, e, 23_585, 23_586); }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(23_587); } // "Zul'jin... got a surprise for you...."

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 44_779)
            enraged = true;
        else if (e.spell == 43_144) // Hatch All Eggs: every egg left
        {
            hatchedAll = true;
            EntityRef[64] eggs;
            foreach (egg; eggs[0 .. me.creaturesNearby(dragonhawkEgg, 100, eggs[])])
                me.castAs(egg, 42_493, egg, triggered: true); // Summon Dragonhawk Hatchling (the egg gone)
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.hatchers: return callHatchers(me);
        case Step.bombs: return fireBombs(me);
        case Step.bomb: return dropBomb(me);
        case Step.burst: return burst(me);
        case Step.leash:
            Location at;
            if (me.locationOf(me.self, at) && (at.x > -8 || at.x < -57))
                return me.evade();
            steps.after(Step.leash, 1.seconds);
            break;
        }
    }

    private void callHatchers(ref CreatureContext me)
    {
        steps.after(Step.hatchers, 90.seconds);
        if (hatchedAll)
            return;
        EntityRef[1] egg;
        if (!me.creaturesNearby(dragonhawkEgg, 100, egg[]))
            return;
        me.sayText(23_528); // "Where ma hatcha? Get to work on dem eggs!"
        // Summon Amani'shi Hatcher (43962 right, 45340 left): at the head of its path, from the west stair.
        static immutable uint[2] entries = [hatcherRight, hatcherLeft];
        static immutable Location[2] from = [Location(-57.5f, 1147.6f, 18.71f, 0),
            Location(-57.5f, 1153.6f, 18.71f, 0)];
        foreach (i; 0 .. 2)
            if (!hatchers[i] || !me.alive(hatchers[i]))
                hatchers[i] = me.summon(entries[i], from[i]);
    }

    /// His fire bombs: at the middle, all pulled to him, the walls of fire, bombs a tenth of a second for five.
    private void fireBombs(ref CreatureContext me)
    {
        steps.after(Step.bombs, 30.seconds);
        me.teleport(janalaiCenter); // Teleport to Center
        if (me.castSelf(42_621, triggered: true) != ActionResult.ok) // Fire Bomb (its channel)
            return;
        me.sayText(23_589); // "I burn ya now!"
        EntityRef[40] players;
        foreach (i, one; players[0 .. me.playersNear(100, players[])]) // Summon All Players
        {
            import std.math : cos, sin;

            const angle = i * 0.7f;
            me.teleport(one, Location(janalaiCenter.x + 3 * cos(angle), janalaiCenter.y + 3 * sin(angle),
                janalaiCenter.z));
        }
        EntityRef[4] walls;
        foreach (one; walls[0 .. me.creaturesNearby(21_252, 60, walls[])])
            me.castAs(one, 43_113, one, triggered: true); // Fire Wall
        bombCount = bombTicks = 0;
        steps.after(Step.bomb, 100.msecs);
    }

    /// A bomb about the middle: 5 yards one time in twenty, 10 in ten, 15 in six and two thirds, 20 in five, 25 and
    /// 30 each one in four (CMaNGOS-tbc's 42622-42627).
    private void dropBomb(ref CreatureContext me)
    {
        import std.math : cos, sin, PI;

        const roll = me.random(100);
        const radius = roll < 5 ? 5 : roll < 15 ? 10 : roll < 30 ? 15 : roll < 50 ? 20 : roll < 75 ? 25 : 30;
        const angle = me.random(360) * PI / 180;
        const at = Location(janalaiCenter.x + radius * cos(angle), janalaiCenter.y + radius * sin(angle),
            janalaiCenter.z);
        const bomb = me.summon(fireBomb, at, 60_000);
        if (bomb && bombCount < bombs.length)
        {
            bombs[bombCount++] = bomb;
            me.castSpell(42_628, bomb, triggered: true); // Fire Bomb (thrown)
            me.castAs(bomb, 42_629, bomb, triggered: true); // its visual
        }
        if (++bombTicks < 50)
            return cast(void) steps.after(Step.bomb, 100.msecs);
        me.interrupt(); // the channel's end
        me.removeAura(me.self, 42_621);
        steps.after(Step.burst, 3500.msecs);
    }

    private void burst(ref CreatureContext me)
    {
        foreach (one; bombs[0 .. bombCount])
            if (me.alive(one))
            {
                me.removeAura(one, 42_629);
                me.castAs(one, 42_630, one, triggered: true); // Fire Bomb (its burst)
                me.despawn(one, 3000);
            }
        bombCount = 0;
    }
}

/// Its paths' last points, to the right (path 1, the eggs south) and the left (path 2).
private immutable ubyte[3] hatcherPathEnds = [0, 9, 8];

@creature("npc_amanishi_hatcher")
struct AmanishiHatcher
{
    ubyte count = 1; // eggs each Hatch Eggs, one more each time to five
    bool hatching, rightSide;
    // own timers: its Hatch Eggs, each 4.5 seconds from a second after it reaches the eggs.
    enum Step : ubyte { hatch }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
        rightSide = me.entryOf(me.self) == hatcherRight;
        if (!eggsOn(me, rightSide))
            rightSide = !rightSide;
        me.walkPath(rightSide ? 1 : 2, run: true);
    }

    /// Whether eggs are left on that side (south of y 1100: the right).
    private bool eggsOn(ref CreatureContext me, bool right, EntityRef[] into = null)
    {
        EntityRef[64] eggs;
        size_t n;
        foreach (egg; eggs[0 .. me.creaturesNearby(dragonhawkEgg, 120, eggs[])])
        {
            Location at;
            if (me.locationOf(egg, at) && (at.y <= 1100) == right)
            {
                if (n < into.length)
                    into[n] = egg;
                ++n;
            }
        }
        return n > 0;
    }

    void on(ref CreatureContext me, const ref WaypointReached e)
    {
        if (e.point == (e.path <= 2 ? hatcherPathEnds[e.path] : 1))
        {
            Location at; // there it stays
            me.locationOf(me.self, at);
            me.moveTo(at, 50);
            hatching = true;
            steps.after(Step.hatch, 1.seconds);
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        if (!hatching)
            return;
        EntityRef[5] eggs;
        if (!eggsOn(me, rightSide, eggs[0 .. count]))
        {
            hatching = false;
            if (!eggsOn(me, !rightSide)) // all hatched: at the raid
            {
                me.reactState(Reaction.aggressive);
                me.combatMovement(on: true);
                me.zoneCombat();
                return;
            }
            rightSide = !rightSide;
            return me.walkPath(rightSide ? 3 : 4, run: true); // to the other side's eggs
        }
        me.castSelf(42_471); // Hatch Eggs
        foreach (egg; eggs[0 .. count])
            if (egg)
                me.castAs(egg, 42_493, egg, triggered: true); // Summon Dragonhawk Hatchling (the egg gone)
        if (count < 5)
            ++count;
        steps.after(Step.hatch, 4500.msecs);
    }
}

// Halazzi -----------------------------------------------------------------------------------------------------------

private enum uint spiritOfTheLynx = 24_143, halazziTroll = 24_144;
private enum Tag reunite = tag!"zulaman.reunite"; /// from his lynx, low

@creature("boss_halazzi")
struct Halazzi
{
    enum Phase : ubyte { single, totem, last }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "frenzy", spell: 43_139, aim: Aim.self, first: span(16_000), every: span(16_000),
          phases: inPhases(Phase.single, Phase.last) },
        { label: "saberLash", spell: 43_267, aim: Aim.victim, first: span(20_000), every: span(20_000),
          phases: inPhases(Phase.single, Phase.last) },
        { label: "totem", spell: 43_302, aim: Aim.self, first: span(12_000), every: span(20_000),
          phases: inPhases(Phase.totem, Phase.last) },
        { label: "berserk", spell: 45_078, aim: Aim.self, first: span(600_000) },
    ];
    Abilities!abilities casts;
    ubyte splits = 3; // the splits to come
    bool splitting;
    EntityRef lynx;
    // own timers: Earth or Flame Shock, in his troll ways (10 seconds in, then each 10-14); a look at his hall each
    // second.
    enum Step : ubyte { shock, leash }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e) { me.deathPrevention(on: true); }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(23_612); // "Get on ya knees and bow.... to da fang and claw!"
        steps.after(Step.leash, 1.seconds);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        splits = 3;
        splitting = false;
        me.deathPrevention(on: true);
        if (lynx)
            me.despawn(lynx);
        lynx = EntityRef.init;
        steps.clear();
    }

    void on(ref CreatureContext me, const ref Evaded e)
    {
        me.castSelf(43_311, triggered: true); // Transform (back)
        me.changeEntry(23_577);
    }

    void on(ref CreatureContext me, const ref KilledUnit e) { killed(me, e, 23_613, 23_614); }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(23_611); } // "Chaga... choka'jinn."

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (phase == Phase.totem)
        {
            if (e.after < 20)
                join(me);
        }
        else if (!splitting && splits && e.after <= 25 * splits)
        {
            splitting = true; // (before the cast: a triggered one ends in it)
            me.sayText(22_963); // "I fight wit' untamed spirit...."
            if (me.castSelf(43_142, triggered: true) != ActionResult.ok) // Transfigure
                splitting = false;
        }
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 43_267) // Saber Lash
            me.sayText(me.random(2) ? 23_616 : 23_615); // "Me gonna carve ya now!", "You gonna leave in pieces!"
        else if (e.spell == 45_078) // Berserk
            me.say(-1_568_039); // "Whatch you be doing? Pissin' yourselves..."
        if (e.spell != 43_142 || !splitting) // Transfigure: his spirit out of him
            return;
        splitting = false;
        Location at;
        me.locationOf(me.self, at);
        lynx = me.summon(spiritOfTheLynx, Location(at.x + 3, at.y, at.z, at.orientation));
        if (lynx)
            me.signal(lynx, reunite);
        me.changeEntry(halazziTroll);
        phase.go(this, me, Phase.totem);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == reunite && phase == Phase.totem)
            join(me);
    }

    /// He and his lynx one again, at a quarter of his health a split left.
    private void join(ref CreatureContext me)
    {
        static immutable uint[4] spells = [0, 43_272, 43_271, 43_145]; // Transform to Halazzi, by the splits left
        if (me.castSelf(spells[splits], triggered: true) != ActionResult.ok)
            return;
        me.sayText(22_964); // "Spirit, come back to me!"
        me.changeEntry(23_577);
        if (lynx)
            me.despawn(lynx);
        lynx = EntityRef.init;
        me.setHealthPercent(25 * splits);
        --splits;
        phase.go(this, me, splits ? Phase.single : Phase.last);
    }

    void on(ref CreatureContext me, Entered!(Phase.totem) e) { steps.after(Step.shock, 10.seconds); }
    void on(ref CreatureContext me, Entered!(Phase.single) e) { steps.cancel(Step.shock); }
    void on(ref CreatureContext me, Entered!(Phase.last) e)
    {
        me.deathPrevention(on: false);
        steps.after(Step.shock, 10.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.leash)
        {
            Location at;
            if (me.locationOf(me.self, at) && (at.x < 307 || at.y < 1055))
                return me.evade();
            return cast(void) steps.after(Step.leash, 1.seconds);
        }
        if (const who = me.selectTarget(Pick.random, PickFilter.player))
            me.castSpell(me.random(2) ? 43_305 : 43_303, who); // Earth Shock, Flame Shock
        steps.after(Step.shock, (10_000 + me.random(4001)).msecs);
    }
}

@creature("boss_spirit_lynx")
struct SpiritOfTheLynx
{
    static immutable Ability[] abilities = [
        { label: "lynxFlurry", spell: 43_290, aim: Aim.self, first: span(10_000, 20_000), every: span(20_000, 30_000) },
        { label: "shredArmor", spell: 43_243, aim: Aim.victim, first: span(4000), every: span(4000) },
    ];
    Abilities!abilities casts;
    EntityRef halazziRef;
    bool asked;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.deathPrevention(on: true);
        me.zoneCombat();
        if (const near = me.selectTarget(Pick.nearest, PickFilter.player))
            me.attack(near);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != reunite)
            return;
        halazziRef = e.from;
        me.castSpell(43_615, halazziRef, triggered: true); // Halazzi Lynx (its tie to him)
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!asked && e.after < 10 && halazziRef)
        {
            asked = true;
            me.signal(halazziRef, reunite);
        }
    }
}

@creature("npc_corrupted_lightning_totem")
struct CorruptedLightningTotem
{
    static immutable Ability[] abilities = [
        { label: "lightning", spell: 43_301, aim: Aim.randomPlayer, first: span(0), every: span(2000) },
    ];
    Abilities!abilities casts;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.combatMovement(on: false);
        me.melee(on: false);
        me.zoneCombat();
    }
}
