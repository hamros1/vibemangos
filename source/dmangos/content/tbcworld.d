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
@spell("spell_orb_of_translocation") @spellIds(35_727, 35_376, 25_650, 25_652, 25_140, 25_143, 29_128, 29_129)
struct OrbOfTranslocation
{
    static uint teleportOf(uint orb) pure nothrow @nogc @safe
    {
        switch (orb)
        {
        case 35_727: return 35_730; // the Undercity to Silvermoon
        case 35_376: return 25_649; // Silvermoon to the Undercity
        case 25_650: return 30_140; // down
        case 25_652: return 30_141; // up
        case 25_140: return 32_568; // up
        case 29_129: return 32_569; // down
        case 29_128: return 32_571;
        case 25_143: return 32_572;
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
    assert(OrbOfTranslocation.teleportOf(35_727) == 35_730 && OrbOfTranslocation.teleportOf(35_376) == 25_649);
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
            me.castAs(g, guardsMark, e.unit, triggered: true);
        marked = e.unit;
        steps.after(Step.check, 25.seconds);
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        if (e.summoned == guard) // (dead, or its time up)
            guard = EntityRef.init;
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
        me.castSelf(healed, triggered: true);
        steps.after(Step.thank, 5.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step != Step.thank)
            return;
        me.removeAura(me.self, hurt);
        if (const pick = me.random(7)) // (one time in seven, nothing)
            me.say(firstThanks + cast(int) pick - 1, healer);
        me.moveTo(Location(-4115.054f, -13_754.83f, 73.509f), 1, run: true);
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
            const by = e.killer.isPlayer ? e.killer : me.ownerOf(e.killer);
            if (by.isPlayer)
                me.killCredit(by, researcher);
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
        const by = e.killer.isPlayer ? e.killer : me.ownerOf(e.killer);
        if (!by.isPlayer || me.questStatus(by, takenInTheNight) != QuestProgress.incomplete)
            return;
        if (me.random(4) == 0)
        {
            me.summon(freedWarrior, me.location, 60_000);
            me.killCredit(by, freedWarrior);
        }
        else
            me.summon(victims[me.random(cast(uint) victims.length)], me.location, 60_000);
    }
}

/**
 * A Dragonmaw peon of Shadowmoon Valley ("A Slow Death", 11020): served poisoned mutton (40468, its dummy at the
 * peon), it walks to the mutton (185893) half a second on, says one of five lines, eats two seconds after arriving
 * (its mutton put away, the eat emote), and dies three seconds after that, to the player's credit (23209). Times and
 * texts are the cores' estimate (ScriptDevAI's `npc_dragonmaw_peon`).
 */
@creature("npc_dragonmaw_peon")
struct DragonmawPeon
{
    // own timers: a scene's pauses, not abilities in a fight
    enum Step : ubyte { walk, eat, poisoned }
    enum uint servingMutton = 40_468, mutton = 185_893, credit = 23_209, emoteEat = 7;
    enum int firstLine = -1_000_656; // (five lines: up from this)
    enum uint atMutton = 1;

    Schedule!Step steps;
    EntityRef server;

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != servingMutton || server || !e.caster.isPlayer)
            return;
        server = e.caster;
        steps.after(Step.walk, 500.msecs);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != atMutton || !server)
            return;
        me.say(firstLine + cast(int) me.random(5), server);
        steps.after(Step.eat, 2.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.walk:
            Location at;
            const food = me.objectNearby(mutton, 30);
            if (food && me.locationOf(food, at))
                me.moveTo(at, atMutton);
            else
                server = EntityRef.init;
            return;
        case Step.eat:
            me.equip(0);
            me.emote(emoteEat);
            steps.after(Step.poisoned, 3.seconds);
            return;
        case Step.poisoned:
            if (server)
                me.killCredit(server, credit);
            me.die();
            return;
        }
    }
}

/**
 * A disobedient Dragonmaw peon of Shadowmoon Valley (the Booterang, 40742): idle and angry it grows defiant
 * (40735) every six to ten seconds out of a fight, now and then grumbling (one time in five each line); struck by a
 * player's Booterang it says one of six lines, faces the player, is cleared (40762) and made harmless (faction 62),
 * and three seconds on walks to its work post (23308, within 60 yards) and gets back to work: the player's credit
 * (23311), a working peon (22252) that leaves in a minute and a half. In a fight it kicks and sunders. Times, texts
 * and odds are the cores' estimate (ScriptDevAI's `npc_disobedient_dragonmaw_peon`); the cores' credit goes to the
 * player's group too, ours to the player.
 */
@creature("npc_disobedient_dragonmaw_peon")
struct DisobedientDragonmawPeon
{
    // own timers: out of a fight (its temper, a pause before it walks), not abilities in one
    enum Step : ubyte { angry, toWork }
    enum uint booterang = 40_742, lazy_ = 40_732, defiant = 40_735, clearAll = 40_762, whacked = 62;
    enum uint workPost = 23_308, credit = 23_311, workingPeon = 22_252, emoteWorking = 233, atWork = 1;
    enum int idle1 = -1_001_285, idle2 = -1_001_286, firstBooterang = -1_001_292; // (six: up from this)

    static immutable Ability[] abilities = [
        { label: "kick", spell: 34_802, first: span(5000, 10_000), every: span(12_000, 24_000) },
        { label: "sunder", spell: 15_572, first: span(3000, 9000), every: span(12_000, 18_000) },
    ];
    Abilities!abilities casts;
    Schedule!Step steps;
    EntityRef booted;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        steps.after(Step.angry, me.hasAura(me.self, lazy_) ? 0.seconds : (6000 + me.random(4001)).msecs);
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != booterang || !e.caster.isPlayer || booted)
            return;
        booted = e.caster;
        me.say(firstBooterang + cast(int) me.random(6), booted);
        me.face(booted);
        me.castSelf(clearAll, triggered: true);
        me.setFaction(whacked);
        steps.cancel(Step.angry);
        steps.after(Step.toWork, 3.seconds);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == atWork && booted)
            backToWork(me);
    }

    /// At its post (or where it stands, with none near): the credit, and the peon goes back to work.
    void backToWork(ref CreatureContext me)
    {
        if (const post = me.creatureNearby(workPost, 10))
            me.face(post);
        me.killCredit(booted, credit);
        booted = EntityRef.init;
        me.changeEntry(workingPeon);
        me.emoteState(emoteWorking);
        me.despawn(90_000);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.angry:
            if (!me.inCombat && !booted)
            {
                me.castSelf(defiant);
                if (const pick = me.random(5))
                {
                    if (pick == 1)
                        me.say(idle2);
                }
                else
                    me.say(idle1);
            }
            steps.after(Step.angry, (6000 + me.random(4001)).msecs);
            return;
        case Step.toWork:
            Location at;
            const post = me.creatureNearby(workPost, 60);
            if (post && me.locationOf(post, at))
            {
                Location here = me.location;
                const dx = here.x - at.x, dy = here.y - at.y;
                const d = (dx * dx + dy * dy) ^^ 0.5f;
                if (d > 5)
                    at = Location(at.x + dx / d * 5, at.y + dy / d * 5, at.z);
                me.moveTo(at, atWork);
            }
            else
                backToWork(me);
            return;
        }
    }
}

/**
 * A nether ray: Nether Shock (35334) at once and every five seconds; Drain Mana (17008) at a victim with mana, two
 * seconds in and every ten to fifteen; Tail Sting (36659) at one without, nine to eleven seconds in and every sixteen
 * to seventeen. Spells and times are the cores' estimate (ScriptDevAI's `npc_nether_ray`); "with mana" is ours, by
 * class (a warrior or a rogue has none).
 */
@creature("npc_nether_ray")
struct NetherRay
{
    static immutable Ability[] abilities = [
        { label: "shock", spell: 35_334, first: span(0), every: span(5000) },
        { label: "drain", spell: 17_008, first: span(2000), every: span(10_000, 15_000),
          when: check("victimHasMana") },
        { label: "sting", spell: 36_659, first: span(9000, 11_000), every: span(16_000, 17_000),
          when: check("victimHasNoMana") },
    ];
    Abilities!abilities casts;

    bool victimHasMana(ref CreatureContext me)
    {
        enum ubyte warrior = 1, rogue = 4;
        const c = me.classOf(me.victim);
        return c != warrior && c != rogue;
    }

    bool victimHasNoMana(ref CreatureContext me)
    {
        return !victimHasMana(me);
    }
}

/**
 * An Apexis flayer of Blade's Edge: in a fight Rend (13443) and Shred Armor (40770); out of one, every fifteen to
 * twenty seconds it goes to the nearest crystal (19656, within 15 yards) and strikes it four times (33334, 2.4
 * seconds apart), then wanders home. Spells and times are the cores' estimate (ScriptDevAI's `npc_apexis_flayer`,
 * from its EventAI's).
 */
@creature("npc_apexis_flayer")
struct ApexisFlayer
{
    // own timers: out of a fight (its idle strikes at a crystal), not abilities in one
    enum Step : ubyte { idle, strike }
    enum uint crystal = 19_656, unarmed = 33_334, atCrystal = 1;

    static immutable Ability[] abilities = [
        { label: "rend", spell: 13_443, first: span(8300, 13_300), every: span(22_000, 26_000) },
        { label: "shred", spell: 40_770, first: span(4200, 6200), every: span(28_100, 31_600) },
    ];
    Abilities!abilities casts;
    Schedule!Step steps;
    uint strikes;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        steps.after(Step.idle, (15_000 + me.random(5001)).msecs);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        strikes = 0;
        steps.cancel(Step.strike);
        steps.after(Step.idle, (15_000 + me.random(5001)).msecs);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == atCrystal && !me.inCombat)
            steps.after(Step.strike, 1.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (me.inCombat)
            return;
        final switch (step)
        {
        case Step.idle:
            Location at;
            const near = me.creatureNearby(crystal, 15);
            if (near && me.locationOf(near, at))
                me.moveTo(at, atCrystal);
            else
                steps.after(Step.idle, (15_000 + me.random(5001)).msecs);
            return;
        case Step.strike:
            if (strikes++ < 4)
            {
                me.castSelf(unarmed);
                steps.after(Step.strike, 2400.msecs);
                return;
            }
            strikes = 0;
            me.sendHome();
            steps.after(Step.idle, (15_000 + me.random(5001)).msecs);
            return;
        }
    }
}

/**
 * The Shattered Sun Offensive's marksmen and warriors on the Isle of Quel'Danas: each, as it comes into the world,
 * takes one of four looks (a blood elf or a draenei, a man or a woman: its relay script's transforms, by the Sun's
 * Reach phase); a marksman neither moves nor strikes in a fight (it shoots). The relays and odds are the cores'
 * estimate (ScriptDevAI's `npc_shattered_sun_marksman`, `npc_shattered_sun_warrior`); the marksmen's practice
 * shots at the targets, which their relay scripts' facing starts, are not here.
 */
@creature("npc_shattered_sun_marksman", "npc_shattered_sun_warrior")
struct ShatteredSunFighter
{
    enum uint marksman = 24_938;
    static immutable int[4] marksmanLooks = [2_493_801, 2_493_802, 2_493_803, 2_493_804];
    static immutable int[4] warriorLooks = [2_511_502, 2_511_501, 2_511_504, 2_511_503];

    void on(ref CreatureContext me, const ref Spawned e)
    {
        const isMarksman = me.entryOf(me.self) == marksman;
        if (isMarksman)
        {
            me.combatMovement(on: false);
            me.melee(on: false);
        }
        me.relay((isMarksman ? marksmanLooks : warriorLooks)[me.random(4)]);
    }
}

/**
 * A Dawnblade blood knight of the Isle of Quel'Danas: Seal of Wrath (45095) on itself, Judgement of Wrath (45337)
 * at its victim while sealed, Holy Light (13952) on itself below half health. Spells and times are the cores'
 * estimate (ScriptDevAI's `npc_dawnblade_blood_knight`); theirs heals the most hurt friend and spends the seal with
 * the judgement, and the knights of Dawnstar Village spar with each other, which is not here.
 */
@creature("npc_dawnblade_blood_knight")
struct DawnbladeBloodKnight
{
    enum uint sealOfWrath = 45_095;

    static immutable Ability[] abilities = [
        { label: "seal", spell: sealOfWrath, aim: Aim.self, first: span(5000, 10_000), every: span(15_000, 25_000) },
        { label: "judgement", spell: 45_337, first: span(10_000, 20_000), every: span(25_000, 30_000),
          when: check("sealed") },
        { label: "heal", spell: 13_952, aim: Aim.self, first: span(0), every: span(16_000, 24_000),
          when: healthBelow(50) },
    ];
    Abilities!abilities casts;

    bool sealed(ref CreatureContext me)
    {
        return me.hasAura(me.self, sealOfWrath);
    }
}

/// A charmed Razorthorn ravager is sent to dig (`spell_razorthorn_root` to its script).
enum Tag razorthornDig = tag!"razorthorn.dig";

/**
 * A Razorthorn ravager: Rend (13443) and Ravage (33781). Spells and times are the cores'
 * estimate (ScriptDevAI's `npc_razorthorn_ravager`). Charmed (the Razorthorn Flayer Gland's), sent by Expose Razorthorn
 * Root to dig: to the Razorthorn Dirt Mound within 20 yards (187073), where it digs up a Razorthorn Root (Summon
 * Razorthorn Root, 44941), the mound gone, with a blow of its paws; two seconds on, back at its master's side.
 */
@creature("npc_razorthorn_ravager")
struct RazorthornRavager
{
    // own timers: its dig at the mound, half a second after it arrives, and its rest two seconds after
    enum Step : ubyte { dig, done }
    enum uint mound = 187_073, summonRoot = 44_941, moundPoint = 1, attackUnarmed = 35;

    static immutable Ability[] abilities = [
        { label: "rend", spell: 13_443, first: span(10_000, 15_000), every: span(15_000, 20_000) },
        { label: "ravage", spell: 33_781, first: span(5000, 9000), every: span(8000, 12_000) },
    ];
    Abilities!abilities casts;
    Schedule!Step steps;
    EntityRef digAt; // the mound it goes to dig; none when it is not digging

    void on(ref CreatureContext me, const ref AiEvent e)
    {
        Location at;
        if (e.type != razorthornDig || digAt || !me.owner)
            return;
        const found = me.objectNearby(mound, 20);
        if (!found || !me.locationOf(found, at))
            return;
        digAt = found;
        me.scriptedCharm(on: true); // its master's orders wait while it digs
        me.moveNow(at, moundPoint, run: true);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == moundPoint && digAt)
            steps.after(Step.dig, 500.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.dig:
            if (me.objectNearby(mound, 5) != digAt)
                return done(me);
            me.castSelf(summonRoot, triggered: true);
            me.useUpObject(digAt);
            me.emote(attackUnarmed);
            steps.after(Step.done, 2.seconds);
            break;
        case Step.done:
            return done(me);
        }
    }

    private void done(ref CreatureContext me)
    {
        digAt = EntityRef.init;
        me.scriptedCharm(on: false);
    }
}

/// Expose Razorthorn Root (44935, a charmed Razorthorn ravager's): the ravager goes to dig (`razorthornDig`).
@spell("spell_razorthorn_root")
struct ExposeRazorthornRoot
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.target.isCreature)
            it.aiEvent(e.target, razorthornDig, e.target);
    }
}

/**
 * Outland's burster worms (crust bursters, tunnelers, sand worms, bone sifters and their kin): unseen in the ground
 * (Submerged, 37751, and their kind's bore passive) until a fight, when they burst out (Stand, 37752; Crust Burst,
 * 33922) and two seconds on can be struck and bite. Rooted, they Bore (32738) at once and every 45 seconds (not the
 * marauding bursters, sand worms, Fulgorge or greater crust bursters), spit their poison at a player out of reach,
 * enrage (tunnelers, Nethermine bursters) or sweep (sand worms). Spells, kinds and times are the cores' estimate
 * (ScriptDevAI's `npc_burster_worm`); theirs also dive and come up beside a victim who keeps out of reach, which is
 * not here.
 */
@creature("npc_burster_worm")
struct BursterWorm
{
    // own timers: its emergence, a pause before it bites, not an ability
    enum Step : ubyte { emerged }
    enum uint submerged = 37_751, stand = 37_752, crustBurst = 33_922, submergeVisual = 33_928;
    enum : uint
    {
        crustBurster = 16_844, maraudingBurster = 16_857, tunneler = 16_968, sandWorm = 17_075, fulgorge = 18_678,
        greaterCrustBurster = 21_380, boneCrawler = 21_849, haishulud = 22_038, boneSifter = 22_466,
        matureBoneSifter = 22_482, nethermineBurster = 23_285,
    }

    static immutable Ability[] abilities = [
        { label: "bore", spell: 32_738, first: span(5000), every: span(45_000), when: check("bores") },
        { label: "enrage", spell: 32_714, aim: Aim.self, first: span(12_000, 17_000), every: span(12_000, 17_000),
          when: check("enrages") },
        { label: "sweep", spell: 30_732, first: span(5000, 15_000), every: span(15_000, 25_000),
            when: check("sweeps") },
        { label: "spit", spell: 31_747, aim: Aim.randomPlayer, first: span(4000), every: span(2500),
          when: check("spitsPoison") },
        { label: "poison spit", spell: 32_330, aim: Aim.randomPlayer, first: span(4000), every: span(2500),
          when: check("spitsFulgorge") },
        { label: "worm blast", spell: 31_378, aim: Aim.randomPlayer, first: span(4000), every: span(2500),
          when: check("blasts") },
    ];
    Abilities!abilities casts;
    Schedule!Step steps;

    uint kind(ref CreatureContext me) { return me.entryOf(me.self); }

    /// Its kind's bore passive (unseen in the ground).
    uint borePassive(ref CreatureContext me)
    {
        switch (kind(me))
        {
        case crustBurster, maraudingBurster, fulgorge: return 34_038;
        case haishulud: return 38_885;
        case boneCrawler, boneSifter, matureBoneSifter: return 37_989;
        default: return 29_147;
        }
    }

    void submerge(ref CreatureContext me)
    {
        me.combatMovement(on: false);
        me.melee(on: false);
        me.castSelf(submerged, triggered: true);
        const passive = borePassive(me);
        if (!me.hasAura(me.self, passive))
            me.castSelf(passive, triggered: true);
    }

    void on(ref CreatureContext me, const ref Spawned e) { submerge(me); }
    void on(ref CreatureContext me, const ref Reset e) { submerge(me); }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.removeAura(me.self, submergeVisual);
        me.removeAura(me.self, borePassive(me));
        me.removeAura(me.self, submerged);
        me.castSelf(stand, triggered: true);
        me.castSelf(crustBurst, triggered: true);
        steps.after(Step.emerged, 2.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        me.unitFlags(UnitFlag.uninteractible, set: false);
        me.melee(on: true);
    }

    bool outOfReach(ref CreatureContext me) { return me.victim && !me.inMeleeReach(me.victim); }

    bool bores(ref CreatureContext me)
    {
        const k = kind(me);
        return k != maraudingBurster && k != sandWorm && k != fulgorge && k != greaterCrustBurster;
    }
    bool enrages(ref CreatureContext me) { return kind(me) == tunneler || kind(me) == nethermineBurster; }
    bool sweeps(ref CreatureContext me) { return kind(me) == sandWorm; }
    bool spitsPoison(ref CreatureContext me) { return kind(me) != fulgorge && kind(me) != sandWorm && outOfReach(me); }
    bool spitsFulgorge(ref CreatureContext me) { return kind(me) == fulgorge && outOfReach(me); }
    bool blasts(ref CreatureContext me) { return kind(me) == sandWorm && outOfReach(me); }
}

/**
 * An Evergrove druid of Blade's Edge, called by a player's Druid Signal (38782): as a crow (38776) it follows the
 * player; when the player is within 5 yards it lands and its relay script (10074) turns it back into a druid who
 * offers its quests. Two minutes on, or when the player who called it takes a quest of it, its relay (10075) says
 * farewell and turns it back into a crow, and it flies home and goes. Spells, the relays and times are the cores'
 * estimate (ScriptDevAI's `npc_evergrove_druid`); the relay's two AI events (take off, fly home), which our
 * relays send to EventAI only, are this script's own steps at their times (6 and 14 seconds).
 */
@creature("npc_evergrove_druid")
struct EvergroveDruid
{
    // own timers: a scene (its stay, its leaving), not abilities in a fight
    enum Step : ubyte { leave, takeOff, flyHome, gone }
    enum uint druidSignal = 38_782, crow = 38_776;
    enum int landing = 10_074, leaving = 10_075;

    static immutable Area[] areas = [around("landing", 5)];
    Watched!areas watched;
    Schedule!Step steps;
    EntityRef summoner;
    bool landed;

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != druidSignal || summoner || !e.caster.isPlayer)
            return;
        summoner = e.caster;
        me.castSelf(crow);
        me.unitFlags(UnitFlag.uninteractible, set: false);
        me.follow(summoner, 1, 0);
    }

    void on(ref CreatureContext me, Arrived!"landing" e)
    {
        if (landed || !summoner || e.unit != summoner)
            return;
        landed = true;
        me.follow(EntityRef.init); // (it stops following)
        me.flying(false);
        me.relay(landing, summoner);
        steps.after(Step.leave, 120.seconds);
    }

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (landed && e.player == summoner && steps.pending(Step.leave))
        {
            steps.cancel(Step.leave);
            leave(me);
        }
    }

    void leave(ref CreatureContext me)
    {
        me.relay(leaving, summoner);
        steps.after(Step.takeOff, 6.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.leave: return leave(me);
        case Step.takeOff:
            me.flying(true);
            steps.after(Step.flyHome, 8.seconds);
            return;
        case Step.flyHome:
            me.sendHome();
            steps.after(Step.gone, 20.seconds);
            return;
        case Step.gone:
            me.despawn();
            return;
        }
    }
}

/**
 * A mature Netherwing drake of Shadowmoon Valley ("Kindness", 10804): a player's carcass (Place Carcass, 38439)
 * brings it down a second on to the nearest Flayer carcass (185155, within 100 yards); it eats there seven seconds,
 * then is sated (Just Eaten, 38502), thanks the player and gives its credit (22131), and takes to the air again. In a
 * fight: Netherbreath (38467) and Intangible Presence (36513). Spells, texts and times are the cores' estimate
 * (ScriptDevAI's `mob_mature_netherwing_drake`); theirs also uses the carcass up, which is not here.
 */
@creature("mob_mature_netherwing_drake")
struct MatureNetherwingDrake
{
    // own timers: a meal's pauses, not abilities in a fight
    enum Step : ubyte { toCarcass, eaten }
    enum uint placeCarcass = 38_439, justEaten = 38_502, carcass = 185_155, credit = 22_131, emoteEat = 35;
    enum int thanks = -1_000_175;
    enum uint atCarcass = 1;

    static immutable Ability[] abilities = [
        { label: "netherbreath", spell: 38_467, first: span(5000), every: span(9000, 13_000) },
        { label: "presence", spell: 36_513, first: span(12_000), every: span(12_000, 16_000) },
    ];
    Abilities!abilities casts;
    Schedule!Step steps;
    EntityRef feeder;

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != placeCarcass || !e.caster.isPlayer || feeder || me.hasAura(me.self, justEaten))
            return;
        feeder = e.caster;
        steps.after(Step.toCarcass, 1.seconds);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != atCarcass || !feeder)
            return;
        me.flying(false);
        me.emote(emoteEat);
        steps.after(Step.eaten, 7.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.toCarcass:
            Location at;
            const food = me.objectNearby(carcass, 100);
            if (food && me.locationOf(food, at))
                me.moveTo(at, atCarcass);
            else
                feeder = EntityRef.init;
            return;
        case Step.eaten:
            me.castSelf(justEaten, triggered: true);
            me.say(thanks, feeder);
            me.face(feeder);
            me.killCredit(feeder, credit);
            feeder = EntityRef.init;
            me.flying(true);
            me.sendHome();
            return;
        }
    }
}

/**
 * An enslaved Netherwing drake of Shadowmoon Valley (Force of Nelt, 10854): struck by the Force of Nelt-a-ku
 * (38762) it growls, turns on its masters (faction 1840, the cores' guess; a Dragonmaw subjugator within 20 yards
 * attacked), and two and a half seconds on, out of a fight, gives the player the Force of Nelt-a-ku's credit spell
 * (38775) and flies off to its escape point (21348, within 50 yards; else 25 yards up nearby), where it goes. Spells,
 * texts and times are the cores' estimate (ScriptDevAI's `mob_enslaved_netherwing_drake`).
 */
@creature("mob_enslaved_netherwing_drake")
struct EnslavedNetherwingDrake
{
    // own timers: its escape, not an ability in a fight
    enum Step : ubyte { flyOff }
    enum uint forceOfNelt = 38_762, freed = 38_775, freeFaction = 1840, subjugator = 21_718, escape = 21_348;
    enum int growl = -1_015_001;
    enum uint away = 1;

    Schedule!Step steps;
    EntityRef freer;

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != forceOfNelt || !e.caster.isPlayer || freer)
            return;
        freer = e.caster;
        me.say(growl);
        me.setFaction(freeFaction);
        if (const master = me.creatureNearby(subjugator, 20))
            me.attack(master);
        steps.after(Step.flyOff, 2500.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (me.inCombat)
        {
            steps.after(Step.flyOff, 1.seconds);
            return;
        }
        me.castSpell(freed, freer, triggered: true);
        Location at;
        const point = me.creatureNearby(escape, 50);
        if (!point || !me.locationOf(point, at))
        {
            at = me.location;
            at.x += cast(float) me.random(41) - 20;
            at.y += cast(float) me.random(41) - 20;
            at.z += 25;
        }
        me.flying(true);
        me.moveTo(at, away, run: true);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == away && freer)
            me.despawn();
    }
}

/**
 * A Bloodmaul dire wolf of Blade's Edge (Rina's Diminution Powder, 36310): dusted by a player, it gives the
 * player's credit (21176), is made harmless (faction 35) and stops fighting, and a minute on is itself again.
 * In a fight: Rend (13443). Spells and times are the cores' estimate (ScriptDevAI's `npc_bloodmaul_dire_wolf`);
 * theirs also clears its damage over time.
 */
@creature("npc_bloodmaul_dire_wolf")
struct BloodmaulDireWolf
{
    // own timers: how long it stays harmless, not an ability in a fight
    enum Step : ubyte { unfriendly }
    enum uint powder = 36_310, credit = 21_176, harmless = 35;

    static immutable Ability[] abilities = [
        { label: "rend", spell: 13_443, first: span(8000, 10_000), every: span(34_000, 36_000) },
    ];
    Abilities!abilities casts;
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != powder || steps.pending(Step.unfriendly))
            return;
        if (e.caster.isPlayer)
            me.killCredit(e.caster, credit);
        me.evade(); // (out of the fight first, then harmless)
        me.setFaction(harmless);
        steps.after(Step.unfriendly, 60.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        me.setFaction(0); // (its own faction again)
    }
}

/**
 * Kayra Longmane of Zangarmarsh ("Escape from Umbrafen", 9752): kneeling, she rises when a player takes her quest
 * and walks out with them; Umbrafen slavebinders (18042) cut her off twice on the way (points 5 and 18, two each),
 * and at the refuge (27) she thanks the player and their group. Points, texts and places are the cores' estimate
 * (ScriptDevAI's `npc_kayra_longmane`); that the slavebinders fall on her is our reading.
 */
@creature("npc_kayra_longmane")
struct KayraLongmane
{
    enum uint quest = 9752, slavebinder = 18_042;
    enum int start = -1_001_243, ambush = -1_001_244, keepMoving = -1_001_245, ahead = -1_001_246,
        almost = -1_001_247, thanks = -1_001_248, cutOff = -1_001_249;
    static immutable Location[2] first = [Location(-916.4861, 5355.635, 18.25233, 5.0),
        Location(-918.9288, 5358.43, 18.05894, 5.0)];
    static immutable Location[2] second = [Location(-668.2899, 5382.913, 22.32479, 5.0),
        Location(-669.2795, 5386.802, 23.01249, 5.0)];

    Escort escort = { despawnAfterMs: 10_000 };

    void on(ref CreatureContext me, const ref Spawned e) { me.standState(StandState.kneel); }

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != quest || escort.active)
            return;
        me.say(start, e.player);
        me.setFaction(EscortFaction.neutralFriendActive);
        me.standState(StandState.stand);
        escort.start(me, e.player, e.quest);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        const point = escort.reached(me, e);
        if (point == uint.max)
            return;
        switch (point + 1) // (the path's own numbers)
        {
        case 5:
            me.say(ambush, escort.player);
            foreach (at; first)
                me.summon(slavebinder, at, 30_000, me.self);
            break;
        case 6:
            me.say(keepMoving);
            escort.run = true;
            break;
        case 17: me.say(ahead, escort.player); break;
        case 18:
            foreach (i, at; second)
            {
                const binder = me.summon(slavebinder, at, 30_000, me.self);
                if (i == 0)
                    me.sayOther(binder, cutOff);
            }
            break;
        case 19: me.say(almost); break;
        case 27:
            me.say(thanks, escort.player);
            me.groupQuestEvent(escort.player, quest);
            break;
        default: break;
        }
    }

    void on(ref CreatureContext me, const ref Died e) { escort.fail(me); }
}

/**
 * Akuno of Terokkar ("Escaping the Tomb", 10887): he leads the player out of the tomb; Cabal skirmishers (21661)
 * fall on him at points 6 (one) and 15 (two), he runs on from 16 and at 19 sends the player on to Mekeda, to their
 * and their group's credit. In a fight: Chain Lightning (39945). Points, texts, places and times are the cores'
 * estimate (ScriptDevAI's `npc_akuno`).
 */
@creature("npc_akuno")
struct Akuno
{
    enum uint quest = 10_887, skirmisher = 21_661;
    enum int start = -1_000_477, first = -1_000_478, more = -1_000_479, notSoEasily = -1_000_480, farewell = -1_000_481;

    static immutable Ability[] abilities = [
        { label: "chain lightning", spell: 39_945, first: span(1000), every: span(7000, 14_000) },
    ];
    Abilities!abilities casts;
    Escort escort = { despawnAfterMs: 5000 };

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != quest || escort.active)
            return;
        me.standState(StandState.stand);
        me.setFaction(EscortFaction.neutralNeutralActive);
        me.say(start, e.player);
        escort.start(me, e.player, e.quest);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        const point = escort.reached(me, e);
        if (point == uint.max)
            return;
        switch (point + 1) // (the path's own numbers)
        {
        case 6:
            me.say(first);
            me.summon(skirmisher, me.location, 25_000, me.self);
            break;
        case 15:
            me.say(more);
            me.sayOther(me.summon(skirmisher, Location(-2895.525879, 5336.431641, -11.8), 25_000, me.self),
                notSoEasily);
            me.summon(skirmisher, Location(-2890.60498, 5331.938965, -11.282), 25_000, me.self);
            break;
        case 16: escort.run = true; break;
        case 19:
            me.say(farewell, escort.player);
            me.groupQuestEvent(escort.player, quest);
            break;
        default: break;
        }
    }

    void on(ref CreatureContext me, const ref Died e) { escort.fail(me); }
}

/**
 * Magwin of Azuremyst ("A Cry for Help", 9528): kneeling, she rises when a player takes her quest and leads them
 * home through the thicket; at point 34 she runs to her father Cowlen (17311), who greets her; she hugs him, thanks
 * the player (their and their group's credit there), and goes. Points and texts are the cores' estimate
 * (ScriptDevAI's `npc_magwin`); Cowlen's standing up, facing her and going back are not here.
 */
@creature("npc_magwin")
struct Magwin
{
    enum uint quest = 9528, cowlen = 17_311;
    enum int thisWay = -1_000_111, help = -1_000_112, destroyed = -1_000_113, father = -1_000_114,
        thank = -1_000_115, hug = -1_000_116, daughter = -1_000_184;

    Escort escort = { despawnAfterMs: 10_000 };

    void on(ref CreatureContext me, const ref Spawned e) { me.standState(StandState.kneel); }

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != quest || escort.active)
            return;
        me.setFaction(EscortFaction.allianceNeutralActive);
        escort.start(me, e.player, e.quest);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        if (escort.active && me.random(2))
            me.say(help);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        const point = escort.reached(me, e);
        if (point == uint.max)
            return;
        switch (point + 1) // (the path's own numbers)
        {
        case 1:
            me.standState(StandState.stand);
            me.say(thisWay, escort.player);
            me.face(escort.player);
            break;
        case 21: me.say(destroyed); break;
        case 34:
            escort.run = true;
            me.say(father);
            me.groupQuestEvent(escort.player, quest);
            break;
        case 35:
            if (const dad = me.creatureNearby(cowlen, 30))
                me.sayOther(dad, daughter);
            break;
        case 36: me.say(hug); break;
        case 37: me.say(thank, escort.player); break;
        default: break;
        }
    }

    void on(ref CreatureContext me, const ref Died e) { escort.fail(me); }
}

/**
 * The Mag'har (18210, "Totem of Kar'dash", 9868) and Kurenai (18209, 9879) captives of Nagrand: freed by the player
 * who takes their quest, they are ambushed at once by a Murkblood brute (18211) and raider (18203), again on their
 * way by a brute, putrifier (18202) and scavenger (18207), and at the road part from the player, to their and their
 * group's credit. In a fight: Chain Lightning (16006), Frost Shock (12548), Earthbind Totem (15786) below 85% health,
 * Healing Wave (12491) below 30%. Points, texts, places and times are the cores' estimate (ScriptDevAI's
 * `npc_nagrand_captive`).
 */
@creature("npc_nagrand_captive")
struct NagrandCaptive
{
    enum uint maghar = 18_210, questMaghar = 9868, questKurenai = 9879;
    enum uint brute = 18_211, raider = 18_203, putrifier = 18_202, scavenger = 18_207;
    enum int lookOut = -1_000_482, killStrong = -1_000_483, more = -1_000_484, killAll = -1_000_485,
        splitUp = -1_000_488, leave = -1_001_001, ambushed = -1_001_002, surrounded = -1_001_003,
        road = -1_001_004, farewell = -1_001_005;

    static immutable Ability[] abilities = [
        { label: "chain lightning", spell: 16_006, first: span(1000), every: span(7000, 14_000) },
        { label: "frost shock", spell: 12_548, first: span(6000), every: span(7500, 15_000) },
        { label: "earthbind", spell: 15_786, aim: Aim.self, first: span(0), every: span(10_000, 14_000),
          when: healthBelow(85) },
        { label: "heal", spell: 12_491, aim: Aim.self, first: span(0), every: span(5000), when: healthBelow(30) },
    ];
    Abilities!abilities casts;
    Escort escort = { despawnAfterMs: 5000 };

    bool isMaghar(ref CreatureContext me) { return me.entryOf(me.self) == maghar; }

    void on(ref CreatureContext me, const ref Spawned e)
    {
        if (isMaghar(me))
            me.standState(StandState.kneel);
    }

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if ((e.quest != questMaghar && e.quest != questKurenai) || escort.active)
            return;
        me.standState(StandState.stand);
        me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
        if (isMaghar(me))
        {
            me.setFaction(EscortFaction.hordeNeutralPassive);
            me.sayOther(me.summon(brute, Location(-1574.611, 8547.862, 2.08442, 2.32), 10_000, me.self), killStrong);
            me.summon(raider, Location(-1576.695, 8546.507, 2.084419, 1.902409), 10_000, me.self);
            me.say(lookOut);
        }
        else
        {
            me.setFaction(EscortFaction.allianceNeutralPassive);
            me.sayOther(me.summon(brute, Location(-1530.8, 8455.717, -4.019422, 0.084), 10_000, me.self), killStrong);
            me.summon(raider, Location(-1514.549, 8477.511, -4.015618, 4.43), 10_000, me.self);
            me.say(ambushed);
        }
        escort.start(me, e.player, e.quest);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        const point = escort.reached(me, e);
        if (point == uint.max)
            return;
        const maghar = isMaghar(me);
        switch (point + 1) // (the path's own numbers)
        {
        case 2: if (!maghar) me.say(leave); break;
        case 5: if (maghar) me.say(more); break;
        case 6:
            if (maghar)
                ambush(me, Location(-1496.662, 8508.388, 1.015174, 2.56), Location(-1494.623, 8505.492, 1.173438, 2.63),
                    Location(-1497.349, 8505.02, 1.1077, 2.56));
            break;
        case 8: if (!maghar) me.say(surrounded); break;
        case 9:
            if (!maghar)
                ambush(me, Location(-1417.57, 8516.55, 8.593721, 3.76), Location(-1411.089, 8507.651, 8.976571, 3.21),
                    Location(-1440.539, 8490.212, 6.207497, 1.03));
            break;
        case 10: if (!maghar) me.say(road); break;
        case 11: if (maghar) finish(me, splitUp); break;
        case 13: if (!maghar) finish(me, farewell); break;
        default: break;
        }
    }

    void ambush(ref CreatureContext me, Location bruteAt, Location putrifierAt, Location scavengerAt)
    {
        me.sayOther(me.summon(brute, bruteAt, 10_000, me.self), killAll);
        me.summon(putrifier, putrifierAt, 10_000, me.self);
        me.summon(scavenger, scavengerAt, 10_000, me.self);
    }

    void finish(ref CreatureContext me, int text)
    {
        me.say(text, escort.player);
        me.groupQuestEvent(escort.player, escort.quest);
        escort.run = true;
    }

    void on(ref CreatureContext me, const ref Died e) { escort.fail(me); }
}

/**
 * Isla Starmane of Terokkar ("Escape from Firewing Point!", 10051 Alliance, 10052 Horde): caged, she calls for help
 * now and then; a player who takes her quest opens her cage (182794) and she leads them out, a pause at 6, their and
 * their group's credit at 61, a wave at 67, and away in travel form (32447). In a fight: Entangling Roots (33844),
 * Moonfire (15798), Wrath (9739). Points, texts, spells and times are the cores' estimate (ScriptDevAI's
 * `npc_isla_starmane`, whose own note calls them unverified).
 */
@creature("npc_isla_starmane")
struct IslaStarmane
{
    // own timers: her calls from the cage, not abilities in a fight
    enum Step : ubyte { call }
    enum uint questAlliance = 10_051, questHorde = 10_052, cage = 182_794, travelForm = 32_447, emoteWave = 3;
    enum int letsGo = -1_000_632, ready = -1_000_633, doThis = -1_000_634;
    static immutable int[3] calls = [-1_000_629, -1_000_630, -1_000_631];

    static immutable Ability[] abilities = [
        { label: "roots", spell: 33_844, first: span(100), every: span(8000, 16_000) },
        { label: "moonfire", spell: 15_798, first: span(1600), every: span(6000, 12_000) },
        { label: "wrath", spell: 9739, first: span(2000), every: span(2000) },
    ];
    Abilities!abilities casts;
    Schedule!Step steps;
    Escort escort = { despawnAfterMs: 5000 };

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.unitFlags(UnitFlag.immuneToNpc, set: true);
        steps.after(Step.call, (20_000 + me.random(20_001)).msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (!escort.active)
            me.say(calls[me.random(3)]);
        steps.after(Step.call, (30_000 + me.random(30_001)).msecs);
    }

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if ((e.quest != questAlliance && e.quest != questHorde) || escort.active)
            return;
        me.setFaction(e.quest == questAlliance ? EscortFaction.allianceNeutralActive
            : EscortFaction.hordeNeutralActive);
        me.unitFlags(UnitFlag.immuneToNpc, set: false);
        me.say(letsGo);
        if (const door = me.objectNearby(cage, 10))
            me.useObject(door);
        escort.start(me, e.player, e.quest);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        const point = escort.reached(me, e);
        if (point == uint.max)
            return;
        switch (point + 1) // (the path's own numbers)
        {
        case 6: me.say(ready); break;
        case 7: me.say(doThis); break;
        case 61: me.groupQuestEvent(escort.player, escort.quest); break;
        case 67:
            me.face(escort.player);
            me.emote(emoteWave);
            break;
        case 68: me.castSelf(travelForm); break;
        default: break;
        }
    }

    void on(ref CreatureContext me, const ref Died e) { escort.fail(me); }
}

/**
 * Earthmender Wilda of Shadowmoon Valley ("Escape from Coilskar Cistern", 10451): held in the air, she comes down
 * when a player takes her quest and leads them out; Coilskar assassins (21044) fall on the player at seven points
 * and two at 16, she breaks the water prison (35933) at 14, and at the end gives their and their group's credit.
 * In a fight: Chain Lightning (16006), Frost Shock (12548), Healing Wave (12491) below 30%, now and then an
 * Earthbind Totem (15786) as it begins. Points, texts, spells and times are the cores' estimate (ScriptDevAI's
 * `npc_wilda`); the freed water spirits following her are not here.
 */
@creature("npc_wilda")
struct EarthmenderWilda
{
    enum uint quest = 10_451, assassin = 21_044, breakPrison = 35_933, earthbind = 15_786;
    enum int sense = -1_000_381, protect = -1_000_384, exit = -1_000_386, notFar = -1_000_389, thanks = -1_000_390;
    static immutable int[7] cries = [-1_000_385, -1_000_387, -1_000_388, -1_001_168, -1_001_169, -1_000_382,
        -1_000_383];

    static immutable Ability[] abilities = [
        { label: "chain lightning", spell: 16_006, first: span(2000), every: span(4000) },
        { label: "frost shock", spell: 12_548, first: span(1000), every: span(10_000) },
        { label: "heal", spell: 12_491, aim: Aim.self, first: span(0), every: span(15_000), when: healthBelow(30) },
    ];
    Abilities!abilities casts;
    Escort escort = { despawnAfterMs: 5000 };

    void on(ref CreatureContext me, const ref Spawned e) { me.flying(true); }

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != quest || escort.active)
            return;
        me.say(sense, e.player);
        me.setFaction(EscortFaction.neutralFriendActive);
        me.flying(false);
        escort.start(me, e.player, e.quest);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        if (me.random(10) < 3)
            me.castSelf(earthbind);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        const point = escort.reached(me, e);
        if (point == uint.max)
            return;
        switch (point + 1) // (the path's own numbers)
        {
        case 9, 27, 31, 33, 40, 44, 52: assassins(me, 1); break;
        case 14:
            me.say(protect, escort.player);
            me.castSelf(breakPrison);
            break;
        case 15: me.say(exit, escort.player); break;
        case 16: assassins(me, 2); break;
        case 41: me.say(notFar, escort.player); break;
        case 53:
            me.face(escort.player);
            me.say(thanks, escort.player);
            me.groupQuestEvent(escort.player, quest);
            break;
        default: break;
        }
    }

    void assassins(ref CreatureContext me, uint count)
    {
        foreach (i; 0 .. count)
        {
            auto at = me.location;
            at.x += cast(float) me.random(21) - 10;
            at.y += cast(float) me.random(21) - 10;
            me.summon(assassin, at, 10_000, escort.player);
        }
        const cry = me.random(cries.length + 2); // (one time in about five, nothing)
        if (cry < cries.length)
            me.say(cries[cry]);
    }

    void on(ref CreatureContext me, const ref Died e) { escort.fail(me); }
}

/**
 * Bessy of Netherstorm ("When the Cows Come Home", 10337): she moos and walks home with the player who takes her
 * quest; severed spirits (19881) rise at points 4 and 8, and at 13 Thadell (20464) greets her, to the player's and
 * their group's credit. Points, texts and places are the cores' estimate (ScriptDevAI's `npc_bessy`); that the
 * spirits fall on her (theirs walk their own paths) is our reading.
 */
@creature("npc_bessy")
struct Bessy
{
    enum uint quest = 10_337, spirit = 19_881, thadell = 20_464;
    enum int moo = -1_015_100, longMoo = -1_015_101, home = -1_015_102;

    Escort escort = { despawnAfterMs: 5000 };

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != quest || escort.active)
            return;
        me.setFaction(EscortFaction.neutralNeutralActive);
        me.say(moo);
        escort.start(me, e.player, e.quest);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        const point = escort.reached(me, e);
        if (point == uint.max)
            return;
        switch (point + 1) // (the path's own numbers)
        {
        case 4:
            me.say(longMoo);
            me.summon(spirit, Location(2438.142, 2200.449, 101.5952, 4.63704), 25_000, me.self);
            break;
        case 8: me.summon(spirit, Location(2279.846, 2188.402, 91.61183, 6.22683), 25_000, me.self); break;
        case 13:
            if (const farmer = me.creatureNearby(thadell, 20))
                me.sayOther(farmer, home);
            me.groupQuestEvent(escort.player, quest);
            break;
        default: break;
        }
    }

    void on(ref CreatureContext me, const ref Died e) { escort.fail(me); }
}

/**
 * The Tuber Whistle (36652) of Shadowmoon Valley: blown at a tuber node (21347), it calls the nearest domesticated
 * felboar within 40 yards of it there. The cores' estimate (ScriptDevAI's `spell_tuber_whistle`).
 */
@spell("spell_tuber_whistle")
struct TuberWhistle
{
    enum uint felboar = 21_195, heard = 1;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (!e.caster.isPlayer || !e.target)
            return;
        if (const boar = it.creatureNearby(e.target, felboar, 40))
            it.signal(boar, heard);
    }
}

/**
 * A domesticated felboar of Shadowmoon Valley: called by a player's Tuber Whistle it sniffs the air, runs to the
 * nearest tuber node (21347), digs there (33334, twice, two seconds apart), turns up a Shadowmoon tuber (36462)
 * and squeals, and two seconds on goes back. Spells, texts and times are the cores' estimate (ScriptDevAI's
 * `npc_domesticated_felboar`); ours runs to the node nearest it, theirs to the one whistled at, and the tuber
 * mound is not used up here.
 */
@creature("npc_domesticated_felboar")
struct DomesticatedFelboar
{
    // own timers: its digging, not abilities in a fight
    enum Step : ubyte { dig, tuber, back }
    enum uint node = 21_347, unarmed = 33_334, tuber = 36_462, heard = 1, atNode = 1;
    enum int sniff = -1_000_907, startDig = -1_000_908, squeal = -1_000_909;

    Schedule!Step steps;
    bool busy;

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != heard || busy || me.inCombat)
            return;
        Location at;
        const spot = me.creatureNearby(node, 45);
        if (!spot || !me.locationOf(spot, at))
            return;
        busy = true;
        me.say(sniff);
        me.moveTo(at, atNode, run: true);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != atNode || !busy)
            return;
        me.castSelf(unarmed);
        me.say(startDig);
        steps.after(Step.dig, 2.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.dig:
            me.castSelf(unarmed);
            steps.after(Step.tuber, 2.seconds);
            return;
        case Step.tuber:
            me.castSelf(tuber);
            me.say(squeal);
            steps.after(Step.back, 2.seconds);
            return;
        case Step.back:
            busy = false;
            me.sendHome();
            return;
        }
    }
}

/**
 * A Skyguard prisoner of Skettis ("Escape from Skettis", 11085): caged at one of three places (its path joins at
 * point 1, 20 or 34, by how high it is held), it is let out by the player who takes its quest and leads them away;
 * two Skettis wing guards (21644) fall on it on each part (13, 27, 38), and where its part ends (18, 32, 45) it
 * thanks the player, to their and their group's credit, and runs off. Points, texts, places and times are the cores'
 * estimate (ScriptDevAI's `npc_skyguard_prisoner`).
 */
@creature("npc_skyguard_prisoner")
struct SkyguardPrisoner
{
    enum uint quest = 11_085, cage = 185_952, wingGuard = 21_644, cageSummon = 41_147;
    enum int thanksForHelp = -1_001_006, keepMoving = -1_001_007, thanksAgain = -1_001_008;
    static immutable uint[3] cages = [41_136, 41_138, 41_141];
    static immutable int[4] guardCries = [-1_001_009, -1_001_010, -1_001_011, -1_001_012];

    Escort escort = { despawnAfterMs: 5000 };

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.castSelf(cages[me.random(3)], triggered: true);
        me.castSelf(cageSummon, triggered: true);
        me.unitFlags(UnitFlag.immuneToNpc, set: true);
    }

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != quest || escort.active)
            return;
        me.setFaction(EscortFaction.neutralNeutralActive);
        me.unitFlags(UnitFlag.immuneToNpc, set: false);
        const z = me.location.z;
        const from = z < 310 ? 19 : z < 320 ? 33 : 0; // (points 20, 34, 1)
        escort.start(me, e.player, e.quest, false, from);
        if (const door = me.objectNearby(cage, 10))
            me.useObject(door);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        const point = escort.reached(me, e);
        if (point == uint.max)
            return;
        switch (point + 1) // (the path's own numbers)
        {
        case 1, 20, 34: me.say(thanksForHelp, escort.player); break;
        case 13: guards(me, Location(-4179.043, 3081.007, 328.28, 4.51),
            Location(-4181.61, 3081.289, 328.32, 4.52)); break;
        case 27: guards(me, Location(-3653.75, 3750.8, 302.101, 2.11185),
            Location(-3649.91, 3754.08, 303.007, 2.3911)); break;
        case 38: guards(me, Location(-3680.32, 3318.81, 311.501, 1.55334),
            Location(-3677.91, 3317.93, 311.573, 1.48353)); break;
        case 14, 28, 39: me.say(keepMoving); break;
        case 18, 32, 45:
            me.say(thanksAgain, escort.player);
            escort.run = true;
            me.groupQuestEvent(escort.player, quest);
            break;
        case 19, 33, 46: me.despawn(); break;
        default: break;
        }
    }

    void guards(ref CreatureContext me, Location first, Location second)
    {
        foreach (at; [first, second])
            me.sayOther(me.summon(wingGuard, at, 60_000, me.self), guardCries[me.random(4)]);
    }

    void on(ref CreatureContext me, const ref Died e) { escort.fail(me); }
}

/**
 * Drijya of Netherstorm ("Sabotage the Warp-Gate!", 10310): he leads the player down to the warp gate and sets
 * charges at its three pylons (points 8, 13, 18), a wait each while the Legion comes at him from the teleporter
 * (six terror imps 20399, three Legion shocktroopers 20402, one Legion destroyer 20403); each pylon smokes when he is
 * done, at 20 the teleporter blows up (30934; its fire and smoke), and at the end he thanks the player, to their and
 * their group's credit. Points, texts, spells and times are the cores' estimate (ScriptDevAI's `npc_drijya`).
 */
@creature("npc_drijya")
struct Drijya
{
    // own timers: the Legion's waves at each pylon, not abilities in a fight
    enum Step : ubyte { wave, done }
    enum uint quest = 10_310, trigger = 20_296, explosion = 30_934, fire = 183_987, smoke = 183_988, emoteWork = 233;
    enum uint imp = 20_399, trooper = 20_402, destroyer = 20_403;
    enum int prepare = -1_000_968, brisk = -1_000_969, firstPylon = -1_000_970, keepThemOff = -1_000_971,
        pylonOne = -1_000_972, pylonTwo = -1_000_973, thatShouldDoIt = -1_000_974, getOut = -1_000_975,
        thanks = -1_000_976;

    Escort escort = { despawnAfterMs: 5000 };
    Schedule!Step steps;
    uint waveEntry, waveLeft;
    uint waveEveryMs;
    bool yelled;

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != quest || escort.active)
            return;
        me.setFaction(EscortFaction.neutralNeutralPassive);
        me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
        escort.start(me, e.player, e.quest);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        if (escort.paused && !yelled)
        {
            yelled = true;
            me.say(keepThemOff);
        }
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        const point = escort.reached(me, e);
        if (point == uint.max)
            return;
        switch (point + 1) // (the path's own numbers)
        {
        case 1:
            me.say(prepare, escort.player);
            escort.run = true;
            break;
        case 2: me.say(brisk); break;
        case 6: me.say(firstPylon); break;
        case 8: charge(me, imp, 6, 3500); break;
        case 13: charge(me, trooper, 3, 6000); break;
        case 18: charge(me, destroyer, 1, 0); break;
        case 9, 14, 19:
            me.face(escort.player);
            me.respawnObjectsNear(smoke, 10, 300);
            me.say(point + 1 == 9 ? pylonOne : point + 1 == 14 ? pylonTwo : thatShouldDoIt);
            me.emoteState(0);
            break;
        case 20:
            if (const at = me.creatureNearby(trigger, 40))
                me.castSpell(explosion, at, triggered: true);
            me.respawnObjectsNear(fire, 25, 300);
            me.respawnObjectsNear(smoke, 25, 300);
            break;
        case 21: me.say(getOut); break;
        case 24: escort.run = false; break;
        case 28:
            me.say(thanks, escort.player);
            me.groupQuestEvent(escort.player, quest);
            break;
        default: break;
        }
    }

    /// He works at a pylon a minute while `count` of `entry` come at him, the first in 15 seconds.
    void charge(ref CreatureContext me, uint entry, uint count, uint everyMs)
    {
        escort.paused = true;
        yelled = false;
        me.emoteState(emoteWork);
        waveEntry = entry;
        waveLeft = count;
        waveEveryMs = everyMs;
        steps.after(Step.wave, 15.seconds);
        steps.after(Step.done, 60.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.wave:
            Location at = me.location;
            if (const from = me.creatureNearby(trigger, 40))
                me.locationOf(from, at);
            me.summon(waveEntry, at, 60_000, me.self);
            if (--waveLeft)
                steps.after(Step.wave, waveEveryMs.msecs);
            return;
        case Step.done:
            escort.paused = false;
            return;
        }
    }

    void on(ref CreatureContext me, const ref Died e) { escort.fail(me); }
}
