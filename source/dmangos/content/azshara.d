/**
 * Azshara: the Spitelash naga's abilities (and their sheep's backfire for "Fragmented Magic",
 * 9364); the Felhound Tracker that sniffs out Azsharite for its master on "Azsharite" (3602);
 * Maws; and Azuregos, the blue dragon. From 2.4.3's world: Rizzle Sprysprocket and the Southfury moonstone
 * ("Chasing the Moonstone", 10994): the moonstone used, Rizzle comes, blackjacks the player and swims off down the
 * river with it, dropping depth charges, till the player catches her.
 *
 * Rizzle's facts from CMaNGOS-tbc's `azshara.cpp` (her beats, timers, menu line), the world DB (her path,
 * `script_waypoint` 23002; the texts) and 2.4.3's Spell.dbc. Done differently: her surrender is seen by her looking
 * each second for a player on the quest within 5 yards (her Periodic Check aura's own work); her depth charge goes
 * off once, at the first player near it, and is gone; handed the moonstone over, she goes half a minute on.
 */
module dmangos.content.azshara;

// And Loramus Thalipedes, who helps and tells his story (2744, 3141).

import dmangos.scripting;

/// The Spitelash naga: each kind with its abilities; polymorphed by a player on "Fragmented Magic", the sheep
/// backfires.
@creature("mobs_spitelashes")
struct Spitelash
{
    enum : uint { warrior = 6190, screamer = 6193, serpentGuard = 6194, siren = 6195, myrmidon = 6196 }
    enum uint questFragmentedMagic = 9364, spellPolymorphBackfire = 28_406;
    /// Whom an ability is cast at.
    enum Target : ubyte { random, victim, self }
    /// An ability of a kind: its spell, first after `firstMs` in a fight, then every `cooldownMs`.
    static struct Ability
    {
        uint entry, spell;
        Target target;
        uint firstMs, cooldownMs;
    }

    private static immutable Ability[8] abilities = [
        Ability(warrior, 6713, Target.victim, 4000, 10_000),       // Disarm
        Ability(screamer, 3589, Target.self, 7000, 15_000),        // Screech
        Ability(serpentGuard, 12_548, Target.victim, 7000, 13_000), // Frost Shock
        // Renew (on the siren: her friends' health is not known here)
        Ability(siren, 11_640, Target.self, 4000, 7000),
        Ability(siren, 6660, Target.random, 3000, 9000),           // Shoot
        Ability(siren, 12_551, Target.random, 7000, 10_000),        // Frost Shot
        Ability(siren, 11_831, Target.self, 10_000, 15_000),        // Frost Nova
        Ability(myrmidon, 11_976, Target.victim, 3000, 7000),       // Strike
    ];

    enum Step : ubyte { a0, a1, a2, a3, a4, a5, a6, a7, backfire }
    Schedule!Step steps;
    bool polymorphed;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        const entry = me.self.entry;
        foreach (i, a; abilities)
            if (a.entry == entry)
                steps.after(cast(Step) i, a.firstMs.msecs);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        steps.clear();
        polymorphed = false;
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        import std.algorithm.comparison : among;

        if (polymorphed || !e.caster.isPlayer || !e.spell.among(118, 12_824, 12_825, 12_826))
            return;
        if (me.questStatus(e.caster, questFragmentedMagic) != QuestProgress.incomplete)
            return;
        polymorphed = true;
        steps.after(Step.backfire, 5.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.backfire)
        {
            me.castSelf(spellPolymorphBackfire, triggered: true);
            me.despawn(1);
            return;
        }
        if (!me.inCombat)
            return;
        const a = abilities[step];
        EntityRef target;
        final switch (a.target)
        {
        case Target.self: target = me.self; break;
        case Target.victim: target = me.victim; break;
        case Target.random: target = me.randomTarget(); break;
        }
        const done = target && me.castSpell(a.spell, target) == ActionResult.ok;
        steps.after(step, done ? a.cooldownMs.msecs : 1.seconds);
    }
}

/**
 * The Felhound Tracker: its master on "Azsharite" roars at it, and it runs to the nearest Azsharite
 * crystal it smells, waits there twenty seconds, and comes back.
 */
@creature("npc_felhound_tracker")
struct FelhoundTracker
{
    enum uint questAzsharite = 3602, textEmoteRoar = 75, pointCrystal = 1;
    private static immutable uint[4] crystals = [152_620, 152_621, 152_622, 152_631];

    enum Step : ubyte { back }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref EmoteReceived e)
    {
        if (e.textEmote != textEmoteRoar || me.questStatus(e.player, questAzsharite) != QuestProgress.incomplete)
            return;
        foreach (entry; crystals)
        {
            Location at;
            const crystal = me.objectNearby(entry, 40);
            if (crystal && me.locationOf(crystal, at))
            {
                steps.cancel(Step.back);
                me.moveTo(Location(at.x + 2, at.y, at.z), pointCrystal, run: true);
                return;
            }
        }
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == pointCrystal)
            steps.after(Step.back, 20.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (const master = me.owner)
            me.follow(master);
    }
}

/// Maws: Thrash; Frenzy and Rampage, and Dark Water when nearly dead. Two and a half hours on, it goes.
@creature("boss_maws")
struct Maws
{
    enum : uint { spellThrash = 8876, spellFrenzy = 19_812, spellDarkWater = 25_743, spellRampage = 25_744 }
    enum : int { emoteFrenzyKill = -1_000_001, emoteMawsKill = -1_010_000 }

    enum Step : ubyte { frenzy, rampage, darkWater, leave }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.castSelf(spellThrash, triggered: true);
        steps.after(Step.leave, 150 * 60.seconds);
        me.walkPath(); // called up by the Arcanite Buoy, it swims its way (`MoveWaypoint`)
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        if (!me.hasAura(me.self, spellThrash))
            me.castSelf(spellThrash, triggered: true);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.frenzy, 25.seconds);
        steps.after(Step.rampage, (20 + me.random(101)).seconds);
        steps.after(Step.darkWater, 15.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        const low = me.healthPercent < 20;
        final switch (step)
        {
        case Step.frenzy:
            if (!me.inCombat)
                return;
            me.castSelf(spellFrenzy);
            me.say(emoteFrenzyKill);
            steps.after(Step.frenzy, (low ? 15 : 25).seconds);
            break;
        case Step.rampage:
            if (!me.inCombat)
                return;
            me.castSpell(spellRampage);
            steps.after(Step.rampage, (low ? 12 : 20 + me.random(101)).seconds);
            break;
        case Step.darkWater:
            if (!me.inCombat)
                return;
            if (low)
                me.castSelf(spellDarkWater);
            steps.after(Step.darkWater, 15.seconds);
            break;
        case Step.leave:
            me.say(emoteMawsKill);
            me.despawn(1);
            break;
        }
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.say(emoteMawsKill);
        steps.clear();
    }
}

/**
 * Azuregos: Mana Storm, Chill, Frost Breath, Reflection and Cleave; Arcane Vacuum pulls all to him.
 * His Mark of Frost stuns those he killed who come back. Out of a fight, he talks.
 */
@creature("boss_azuregos")
struct Azuregos
{
    enum : uint { spellArcaneVacuum = 21_147, spellMarkOfFrostAura = 23_184, spellManaStorm = 21_097,
        spellChill = 21_098,
        spellFrostBreath = 21_099, spellReflect = 22_067, spellCleave = 19_983 }
    enum int sayTeleport = -1_000_100;

    enum Step : ubyte { manaStorm, chill, frostBreath, teleport, reflect, cleave }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.castSelf(spellMarkOfFrostAura);
        me.npcFlags(0);
        steps.after(Step.manaStorm, (5 + me.random(13)).seconds);
        steps.after(Step.chill, (10 + me.random(21)).seconds);
        steps.after(Step.frostBreath, (2 + me.random(7)).seconds);
        steps.after(Step.teleport, 30.seconds);
        steps.after(Step.reflect, (15 + me.random(16)).seconds);
        steps.after(Step.cleave, 7.seconds);
    }

    void on(ref CreatureContext me, const ref Evaded e)
    {
        steps.clear();
        me.restoreNpcFlags();
    }

    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat)
            return;
        final switch (step)
        {
        case Step.manaStorm:
            retry(me, step, me.castSpell(spellManaStorm, me.randomTarget()), 18, 35);
            break;
        case Step.teleport:
            const ok = me.castSelf(spellArcaneVacuum);
            if (ok == ActionResult.ok)
                me.say(sayTeleport);
            retry(me, step, ok, 20, 30);
            break;
        case Step.chill:
            retry(me, step, me.castSelf(spellChill), 13, 25);
            break;
        case Step.frostBreath:
            retry(me, step, me.castSelf(spellFrostBreath), 10, 25);
            break;
        case Step.reflect:
            retry(me, step, me.castSelf(spellReflect), 20, 35);
            break;
        case Step.cleave:
            retry(me, step, me.castSpell(spellCleave), 7, 7);
            break;
        }
    }

    private void retry(ref CreatureContext me, Step step, ActionResult result, uint low, uint high)
    {
        steps.after(step, result == ActionResult.ok ? (low + me.random(high - low + 1)).seconds : 1.seconds);
    }
}


/**
 * Loramus Thalipedes: asked for help (2744) it is the quest's event; on
 * "Loramus" (3141) he tells his story page after page, the last answer the quest's event.
 */
@creature("npc_loramus_thalipedes")
struct LoramusThalipedes
{
    enum uint questCanYouHelpMe = 2744, questStory = 3141;
    enum : uint { help = 1, story = 2 }

    private static immutable uint[5] pages = [1813, 1814, 1815, 1816, 1817];
    private static immutable string[5] answers = ["Please continue", "I do not understand", "Indeed",
        "I will do this with or your help, Loramus", "Yes"];

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        me.consume();
        GossipMenu menu;
        if (me.questStatus(e.player, questCanYouHelpMe) == QuestProgress.incomplete)
            menu.add(GossipIcon.chat, "Can you help me?", help);
        if (me.questStatus(e.player, questStory) == QuestProgress.incomplete)
            menu.add(GossipIcon.chat, "Tell me your story", story);
        me.sendGossip(e.player, 0, menu);
    }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        me.consume();
        if (e.action == help)
        {
            me.closeGossip(e.player);
            return me.questEvent(e.player, questCanYouHelpMe);
        }
        // The story: actions 20 + page.
        const page = e.action == story ? 0 : e.action - 20;
        if (e.action == story || (e.action > 20 && page < pages.length))
        {
            GossipMenu menu;
            menu.add(GossipIcon.chat, answers[page], 21 + page);
            return me.sendGossip(e.player, pages[page], menu, false);
        }
        me.closeGossip(e.player);
        if (e.action == 20 + pages.length)
            me.questEvent(e.player, questStory);
    }
}

/**
 * Rizzle Sprysprocket: come at the moonstone, her demand, her escape into the river and her swim down it on her
 * path, a depth charge each 10 to 15 seconds; a player on the quest within 5 yards, she stops and gives up, and for
 * them, a menu to take the moonstone back.
 */
@creature("npc_rizzle_sprysprocket")
struct RizzleSprysprocket
{
    enum uint quest = 10_994, escape = 39_871, swimSpeed = 40_596, depthCharge = 39_907, giveMoonstone = 39_886;
    enum uint npcGossip = 1;
    // own timers: her three opening beats a second and a half apart, the depth charges, the look for her catcher.
    enum Step : ubyte { intro, charge, look, leave }
    Schedule!Step steps;
    uint point;
    ubyte introBeat;
    bool swimming, caught;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.npcFlags(0);
        steps.after(Step.intro, 1500.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.intro:
            if (introBeat == 0)
            {
                me.say(-1_000_351); // "You, there! Hand over that moonstone and nobody gets hurt!"
                me.say(-1_000_352); // "%s takes the Southfury moonstone and escapes into the river. Follow her!"
            }
            else if (introBeat == 1)
                me.castSelf(escape);
            else
            {
                me.castSelf(swimSpeed);
                swimming = true;
                swimTo(me, 0);
                steps.after(Step.charge, 10.seconds);
                steps.every(Step.look, 1.seconds);
                return;
            }
            ++introBeat;
            steps.after(Step.intro, 1500.msecs);
            break;
        case Step.charge:
            if (!caught)
                me.castSelf(depthCharge);
            steps.after(Step.charge, (10_000 + me.random(5001)).msecs);
            break;
        case Step.look:
            EntityRef[8] near;
            foreach (p; near[0 .. me.playersNearby(5, near[])])
                if (me.questStatus(p, quest) == QuestProgress.incomplete)
                {
                    surrender(me);
                    break;
                }
            break;
        case Step.leave: me.despawn(0); break;
        }
    }

    private void swimTo(ref CreatureContext me, uint index)
    {
        Waypoint w;
        point = index;
        if (me.waypointOf(0, index, w))
            me.moveTo(w.at, index, run: true);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (swimming && !caught && e.point == point)
            swimTo(me, point + 1);
    }

    private void surrender(ref CreatureContext me)
    {
        caught = true;
        steps.cancel(Step.look);
        me.moveTo(me.location, 1000); // (she stops where she swims)
        me.say(-1_000_355); // "All right, you win! I surrender! Just don't hurt me!"
        me.npcFlags(npcGossip);
    }

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        me.consume();
        GossipMenu menu;
        if (me.questStatus(e.player, quest) == QuestProgress.incomplete)
            menu.add(GossipIcon.chat, "Hand over the Southfury moonstone and I'll let you go.", 1);
        me.sendGossip(e.player, 0, menu);
    }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        me.consume();
        me.closeGossip(e.player);
        if (e.action != 1 || me.questStatus(e.player, quest) != QuestProgress.incomplete)
            return;
        me.castAs(e.player, giveMoonstone, e.player);
        steps.after(Step.leave, 30.seconds);
    }
}

/// Rizzle's depth charge: the first player within 5 yards of it is thrown back, and it is gone.
@creature("npc_depth_charge")
struct DepthCharge
{
    enum uint trap = 39_899;
    // own timers: a look for a player near it twice a second.
    enum Step : ubyte { look }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        steps.every(Step.look, 500.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        EntityRef[1] near;
        if (!me.playersNearby(5, near[]))
            return;
        steps.clear();
        me.castSpell(trap, near[0]);
        me.despawn(1000);
    }
}

/// The Southfury moonstone: used, Rizzle Sprysprocket comes by it and blackjacks the player. It is used as usual.
@gameObject("go_southfury_moonstone")
struct SouthfuryMoonstone
{
    enum uint rizzle = 23_002, blackjack = 39_865;

    void on(ref GameObjectContext it, const ref ObjectUsed e)
    {
        if (const r = it.summon(rizzle, it.location, 10 * 60_000)) // (a swim of some minutes; uncaught, she gets away)
            it.castSpell(r, blackjack, e.player);
    }
}

unittest
{
    import dmangos.content.kalimdortesting;
    alias self = dmangos.content.azshara;

    // A siren's abilities, on their timers.
    auto s = Driven!self("mobs_spitelashes", Spitelash.siren);
    s.host.fighting = true;
    s.raise(EnteredCombat(hero));
    s.run(10_000);
    assert(s.host.has("cast 11640") && s.host.has("cast 6660") && s.host.has("cast 12551") && s.host.has("cast 11831"));
    assert(!s.host.has("cast 6713"), "a warrior's");

    // The sheep backfires for a player on the quest.
    auto w = Driven!self("mobs_spitelashes", Spitelash.warrior);
    w.host.quests[Spitelash.questFragmentedMagic] = QuestProgress.incomplete;
    w.raise(SpellHit(hero, 118));
    w.run(5000);
    assert(w.host.has("cast 28406") && w.host.has("despawn"));

    auto a = Driven!self("boss_azuregos", 6109);
    a.host.fighting = true;
    a.raise(EnteredCombat(hero));
    a.run(31_000);
    assert(a.host.has("cast 21147") && a.host.has("say -1000100") && a.host.has("cast 19983"));
}

unittest
{
    import dmangos.content.kalimdortesting;
    alias self = dmangos.content.azshara;

    auto l = Driven!self("npc_loramus_thalipedes", 7783);
    l.host.quests[LoramusThalipedes.questStory] = QuestProgress.incomplete;
    l.raise(GossipHello(hero));
    assert(l.host.menu.length == 1);
    l.raise(GossipSelect(hero, 0, 0, l.host.menu[0].action));
    foreach (_; 0 .. 4)
        l.raise(GossipSelect(hero, 0, 0, l.host.menu[0].action));
    assert(l.host.menuText == 1817 && !l.host.has("event 3141"));
    l.raise(GossipSelect(hero, 0, 0, l.host.menu[0].action));
    assert(l.host.has("event 3141"));

    // Rizzle: her intro, her swim, her surrender to a player on the quest near her.
    import dmangos.content.testhost : TestDriven = Driven;
    auto rizzle = TestDriven!self.make("npc_rizzle_sprysprocket");
    rizzle.raise(Spawned());
    rizzle.tick(4600);
    assert(rizzle.host.did("say -1000351") && rizzle.host.did("cast 39871") && rizzle.host.did("cast 40596"));
    assert(rizzle.host.lastPoint == 0);
}
