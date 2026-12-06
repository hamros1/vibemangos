/**
 * 2.4.3's world spells and objects that only a script can do: the Orbs of Translocation, whose spell (a script
 * effect, nothing else) sends its user on by a teleport of its own.
 */
module dmangos.content.tbcworld;

import dmangos.scripting;

/**
 * The Orbs of Translocation: each orb's spell, "Translocate" (a lone script effect), casts the teleport that goes
 * where the orb leads. Paired from the data: each orb's place (`gameobject_spawn`, its spell `data_10`) and each
 * teleport's destination (`spell_target_position`): the orb in the Undercity (35727) to Silvermoon (35730), the one
 * in Silvermoon (35376) to the Undercity (25649), and the four pairs of orbs that go up and down a tower, each to
 * the other's height. CMaNGOS-tbc's `EffectScriptEffect` pairs them alike.
 */
@spell("spell_orb_of_translocation") @spellIds(35727, 35376, 25650, 25652, 25140, 25143, 29128, 29129)
struct OrbOfTranslocation
{
    static uint teleportOf(uint orb) pure nothrow @nogc @safe
    {
        switch (orb)
        {
        case 35727: return 35730; // the Undercity to Silvermoon
        case 35376: return 25649; // Silvermoon to the Undercity
        case 25650: return 30140; // down
        case 25652: return 30141; // up
        case 25140: return 32568; // up
        case 29129: return 32569; // down
        case 29128: return 32571;
        case 25143: return 32572;
        default: return 0;
        }
    }

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect == 0 && e.target.isPlayer)
            if (const teleport = teleportOf(it.spellId))
                it.castSpell(e.target, teleport, e.target);
    }
}

unittest
{
    assert(OrbOfTranslocation.teleportOf(35727) == 35730 && OrbOfTranslocation.teleportOf(35376) == 25649);
    assert(OrbOfTranslocation.teleportOf(1) == 0);
}

/**
 * The "air force" of Outland's towns: alarm bots, guard posts and trip wires (none seen; the posts' factions are
 * ambient) that call a flying guard down on a player its side is at war with. Their pairs, kinds and numbers are
 * the cores' estimate (ScriptDevAI's `npc_air_force_bots`): an alarm bot or post within 50 yards calls its guard,
 * which marks the player (Guard's Mark, 38067) and attacks if the player is still there 25 seconds on (the cores'
 * comment; their code waits until the mark has 10 seconds left of its ten minutes); a trip wire within 15 yards
 * calls its guard, which attacks a player who is not flying. A guard comes 15 yards above its bot and goes six
 * minutes out of a fight; one still alive is called again.
 *
 * Who is the enemy (our reading; the bots themselves are ambient): a Horde player of an Alliance guard's (hated by
 * Stormwind), an Alliance player of a Horde guard's, and of a town's guard a player hostile with its faction (the
 * Consortium, the Scryers, the Aldor, Sporeggar, the Cenarion Expedition). Area 52's machines (faction 31, with no
 * reputation) have none.
 */
@creature("npc_air_force_bots")
struct AirForceBot
{
    enum Kind : ubyte { alarm, tripWire }
    enum Step : ubyte { check }
    static struct Post { uint bot, guard; Kind kind; uint faction; }

    enum uint guardsMark = 38_067, stormwind = 72, orgrimmar = 76;
    enum float alarmRange = 50, tripWireRange = 15, above = 15;
    enum uint guardMs = 360_000;

    static immutable Post[] posts = [
        Post(2614, 15_241, Kind.alarm, stormwind), Post(2615, 15_242, Kind.alarm, orgrimmar),
        Post(21_974, 21_976, Kind.alarm, 0), Post(21_993, 15_242, Kind.alarm, orgrimmar),
        Post(21_996, 15_241, Kind.alarm, stormwind), Post(21_997, 21_976, Kind.alarm, 0),
        Post(21_999, 15_241, Kind.tripWire, stormwind), Post(22_001, 15_242, Kind.tripWire, orgrimmar),
        Post(22_002, 15_242, Kind.tripWire, orgrimmar), Post(22_003, 15_241, Kind.tripWire, stormwind),
        Post(22_063, 21_976, Kind.tripWire, 0), Post(22_065, 22_064, Kind.alarm, 933),
        Post(22_066, 22_067, Kind.alarm, 934), Post(22_068, 22_064, Kind.tripWire, 933),
        Post(22_069, 22_064, Kind.alarm, 933), Post(22_070, 22_067, Kind.tripWire, 934),
        Post(22_071, 22_067, Kind.alarm, 934), Post(22_078, 22_077, Kind.alarm, 932),
        Post(22_079, 22_077, Kind.alarm, 932), Post(22_080, 22_077, Kind.tripWire, 932),
        Post(22_086, 22_085, Kind.alarm, 970), Post(22_087, 22_085, Kind.alarm, 970),
        Post(22_088, 22_085, Kind.tripWire, 970), Post(22_090, 22_089, Kind.alarm, stormwind),
        Post(22_124, 22_122, Kind.alarm, 942), Post(22_125, 22_122, Kind.alarm, 942),
        Post(22_126, 22_122, Kind.alarm, 942), // (the cores' table: an alarm, though its name says trip wire)
    ];

    Schedule!Step steps;
    EntityRef guard, marked;

    static const(Post)* postOf(uint entry) pure nothrow @nogc @trusted
    {
        foreach (i; 0 .. posts.length)
            if (posts[i].bot == entry)
                return &posts[i];
        return null;
    }

    /// Whether `player` is the enemy of `post`'s guard.
    static bool enemy(ref CreatureContext me, const ref Post post, EntityRef player)
    {
        if (post.faction == 0)
            return false;
        return me.standingOf(player, post.faction) <= Standing.hostile;
    }

    /// Its guard, called if it has none alive.
    EntityRef called(ref CreatureContext me, const ref Post post)
    {
        if (guard && me.alive(guard))
            return guard;
        auto at = me.location;
        at.z += above;
        return guard = me.summon(post.guard, at, guardMs);
    }

    static immutable Area[] areas = [around("alarm", alarmRange), around("wire", tripWireRange)];
    Watched!areas watched;

    /// A player came within a trip wire's reach: its guard, called, attacks the enemy on the ground.
    void on(ref CreatureContext me, Arrived!"wire" e)
    {
        const post = postOf(me.entryOf(me.self));
        if (post is null || post.kind != Kind.tripWire || !enemy(me, *post, e.unit))
            return;
        const g = called(me, *post);
        enum uint fly = 201, flightSpeedMounted = 207; // (`AuraType`s: in the air, by form or by mount)
        if (g && !me.hasAuraType(e.unit, fly) && !me.hasAuraType(e.unit, flightSpeedMounted))
            me.attack(g, e.unit);
    }

    /// A player came within an alarm's reach: its guard, called, marks the enemy, and looks again later.
    void on(ref CreatureContext me, Arrived!"alarm" e)
    {
        const post = postOf(me.entryOf(me.self));
        if (post is null || post.kind != Kind.alarm || !enemy(me, *post, e.unit) || steps.pending(Step.check))
            return;
        const g = called(me, *post);
        if (!g)
            return;
        if (!me.hasAura(e.unit, guardsMark))
            me.castAs(g, guardsMark, e.unit, true);
        marked = e.unit;
        steps.after(Step.check, 25.seconds);
    }

    /// Whoever was marked and has not gone: the guard attacks.
    void on(ref CreatureContext me, Departed!"alarm" e)
    {
        if (marked == e.unit)
            marked = EntityRef.init;
    }

    void on(ref CreatureContext me, Step step)
    {
        const post = postOf(me.entryOf(me.self));
        if (post is null || !marked || !me.alive(marked)) // (gone out of reach: `Departed`)
            return;
        if (guard && me.alive(guard) && me.hasAura(marked, guardsMark))
            me.attack(guard, marked);
    }
}

unittest
{
    assert(AirForceBot.postOf(2614).guard == 15_241 && AirForceBot.postOf(22_126).kind == AirForceBot.Kind.alarm);
    assert(AirForceBot.postOf(1) is null);
}

/**
 * The draenei survivors of Ammen Vale ("Rescue the Survivors!", 9283): lying hurt (35046) they ask a player near
 * for help, at most every 20 seconds; healed by Gift of the Naaru (28880: the quest counts the cast itself), one
 * stands, glows (28630), thanks the player five seconds on (or says nothing, one time in seven), and runs off to the
 * crash site. The ranges, times, texts and the place are the cores' estimate (ScriptDevAI's `npc_draenei_survivor`).
 */
@creature("npc_draenei_survivor")
struct DraeneiSurvivor
{
    // own timers: a rescue scene's pauses, not abilities in a fight
    enum Step : ubyte { helpAgain, thank }
    enum uint hurt = 35_046, giftOfTheNaaru = 28_880, healed = 28_630;
    enum int firstHelp = -1_001_225, firstThanks = -1_001_221; // (four asking, six thanking: down from these)

    static immutable Area[] areas = [around("help", 25, outOfCombat: true)];
    Watched!areas watched;
    Schedule!Step steps;
    bool saved;
    EntityRef healer;

    void on(ref CreatureContext me, Arrived!"help" e)
    {
        if (saved || steps.pending(Step.helpAgain))
            return;
        me.say(firstHelp + cast(int) me.random(4), e.unit);
        steps.after(Step.helpAgain, 20.seconds);
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != giftOfTheNaaru || saved)
            return;
        saved = true;
        healer = e.caster;
        me.standState(StandState.stand);
        me.castSelf(healed, true);
        steps.after(Step.thank, 5.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step != Step.thank)
            return;
        me.removeAura(me.self, hurt);
        if (const pick = me.random(7)) // (one time in seven, nothing)
            me.say(firstThanks + cast(int) pick - 1, healer);
        me.moveTo(Location(-4115.054f, -13_754.83f, 73.509f), 1, true);
        me.despawn(10_000);
    }
}

/**
 * A webbed creature of Bloodmyst Isle: cut down, it frees one of the expedition's researchers (17681, a third of
 * the time, and its credit to a player who freed it) or one of thirty creatures of the isle, gone 25 seconds out of
 * a fight. The lists and odds are the cores' estimate (ScriptDevAI's `mob_webbed_creature`).
 */
@creature("mob_webbed_creature")
struct WebbedCreature
{
    enum uint researcher = 17_681;
    static immutable uint[] beasts = [17_322, 17_661, 17_496, 17_522, 17_340, 17_352, 17_333, 17_524, 17_654,
        17_348, 17_339, 17_345, 17_353, 17_336, 17_550, 17_330, 17_701, 17_321, 17_325, 17_320, 17_683, 17_342,
        17_715, 17_334, 17_341, 17_338, 17_337, 17_346, 17_344, 17_327];

    void on(ref CreatureContext me, const ref Died e)
    {
        if (me.random(3) == 0)
        {
            me.summon(researcher, me.location, 25_000);
            if (e.killer.isPlayer)
                me.killCredit(e.killer, researcher);
        }
        else
            me.summon(beasts[me.random(cast(uint) beasts.length)], me.location, 25_000);
    }
}

/**
 * A Netherweb victim of Terokkar Forest: cut down by a player on "Taken in the Night" (10873), it frees a warrior
 * (22459, a quarter of the time, and its credit) or one of six creatures, gone in a minute. The odds and lists are
 * the cores' estimate (ScriptDevAI's `mob_netherweb_victim`).
 */
@creature("mob_netherweb_victim")
struct NetherwebVictim
{
    enum uint takenInTheNight = 10_873, freedWarrior = 22_459;
    static immutable uint[] victims = [18_470, 16_805, 21_242, 18_452, 22_482, 21_285];

    void on(ref CreatureContext me, const ref Died e)
    {
        if (!e.killer.isPlayer || me.questStatus(e.killer, takenInTheNight) != QuestProgress.incomplete)
            return;
        if (me.random(4) == 0)
        {
            me.summon(freedWarrior, me.location, 60_000);
            me.killCredit(e.killer, freedWarrior);
        }
        else
            me.summon(victims[me.random(cast(uint) victims.length)], me.location, 60_000);
    }
}
