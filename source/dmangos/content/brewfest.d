/// Brewfest: Coren Direbrew in Blackrock Depths' Grim Guzzler, insulted ("Insult Coren Direbrew", 12062); the
/// festival grounds' barkers, ticket redeemers and organizers greeting those who pass; the barking quests' credit
/// on a rented ram ("Bark for the Barleybrews!" and its kin); the keg relay ("There and Back Again" and the daily).
///
/// Facts from CMaNGOS-tbc's `boss_coren_direbrew` and `brewfest.cpp` (its timers, places, choices and the lines each
/// greeter picks from), the world DB (spawns, the daughters' EventAI, the area triggers) and 2.4.3's Spell.dbc (each
/// spell below is there) and broadcast_text (each line).
/// - Rewarded for the insult, he says so to the player, and two seconds on turns hostile (faction 736, players no
///   longer kept off him): the whole room's players his foes, the player who insulted him first; the Dark Iron
///   Antagonists within 50 yards with him.
/// - Direbrew's Disarm ten seconds in and every 15; every 15 from 15 seconds a mole machine (Summon Mole Machine
///   Minion Summoner) at a player at random, out of which a Direbrew Minion comes knocking those near back (its
///   Knockback) and fights.
/// - Below 66% his daughter Ilsa, below 33% Ursula, each come to his side (Port to Coren) at his foe; one gone while
///   he fights below her mark comes again.
/// - Dead, his minions, daughters and antagonists go; a wipe takes his minions and daughters, and he is friendly
///   again at home.
/// - A living player walking past a greeter's area trigger is greeted by it: one of its lines, with its gesture; a
///   ticket redeemer's second gesture three seconds on. Each greets again after its rest: a redeemer ten seconds, an
///   organizer thirty, a barker 30 to 120.
/// - On a rented racing ram, each of the four barking places of its side gives its credit (Brewfest - Barker Bunny
///   1 to 4: the line the player barks is the spell's).
/// - At the supplier (on Ramstein's Swift Work Ram, marked for it, no keg yet) the side's thrower there throws a keg
///   and the base camp is marked; back at the camp (the keg carried, marked for it) the side's thrower there takes
///   it, by the intro's throw on the quest or the daily's turn-in, and the supplier is marked again.
/// Done in the script, as the spell scripts of the world DB name them for others: the mole machine's target (Summon
/// Mole Machine Target Picker) and its minion (Summon Direbrew Minion, by the mole machine) are the script's.
/// Differently: each daughter's coming again is hers (CMaNGOS-tbc's Ursula gone lets Ilsa come again). Direbrew's
/// Disarm's growing is its spell scripts' (`dmangos.content.tbcspellsa`).
/// Differently: each daughter's coming again is hers (CMaNGOS-tbc's Ursula gone lets Ilsa come again); a greeter is
/// found by its area trigger near the trigger (40 yards), not from a continent's list. Not done: Direbrew's Disarm's
/// growing (its precast aura's spell script, `spell_direbrew_disarm_precast`); the keg tapping and the Dark Iron
/// attack (CMaNGOS-tbc's own are unfinished).
module dmangos.content.brewfest;

import dmangos.scripting;

private enum uint coren = 23_872, ilsa = 26_764, ursula = 26_822, antagonist = 23_795, minion = 26_776,
    insult = 12_062, hostile = 736;
private enum uint rentalRam = 43_883, workRam = 43_880, supplierMark = 44_069, baseCampMark = 44_070,
    hasKeg = 44_066;

/// A greeter's area trigger: the greeter there greets the player who walked in.
enum Tag greetPasser = tag!"brewfest.greet_passer";

private immutable ilsaComes = Location(889.1403, -130.9002, -49.660107, 5.427974),
    ursulaComes = Location(894.956, -127.81718, -49.659885, 5.270895);

/// Coren Direbrew: turned on his insulter; his disarm, his mole machines' minions and his daughters.
@creature("boss_coren_direbrew")
struct CorenDirebrew
{
    static immutable Ability[] abilities = [
        { label: "disarm", spell: 47_310, aim: Aim.self, first: span(10_000), every: span(15_000) }, // Direbrew's Disarm
        { label: "moleMachine", spell: 47_690, aim: Aim.randomPlayer, first: span(15_000), every: span(15_000),
          triggered: true }, // Summon Mole Machine Minion Summoner
    ];
    Abilities!abilities casts;
    // own timers: his turn two seconds after his words.
    enum Step : ubyte { turn }
    Schedule!Step steps;
    EntityRef insulter;
    EntityRef[16] summoned;
    bool ilsaHere, ursulaHere;

    void on(ref CreatureContext me, const ref QuestRewarded e)
    {
        if (e.quest != insult || me.inCombat || steps.pending(Step.turn))
            return;
        insulter = e.player;
        me.sayText(25_921, e.player); // "You'll pay for this insult, $c!"
        steps.after(Step.turn, 2.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        me.setFaction(hostile);
        me.unitFlags(UnitFlag.immuneToPlayer, set: false);
        me.zoneCombat();
        me.attack(insulter);
        EntityRef[16] found;
        foreach (one; found[0 .. me.creaturesNearby(antagonist, 50, found[])])
        {
            me.setFactionOf(one, hostile);
            me.unitFlagsOf(one, UnitFlag.immuneToPlayer, set: false);
            me.attack(one, insulter);
        }
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!ilsaHere && e.after < 66)
            ilsaHere = daughter(me, ilsa, ilsaComes);
        if (!ursulaHere && e.after < 33)
            ursulaHere = daughter(me, ursula, ursulaComes);
    }

    /// A daughter at his side, at his foe.
    private bool daughter(ref CreatureContext me, uint entry, Location at)
    {
        const one = me.summon(entry, at);
        if (!one)
            return false;
        keep(one);
        me.castAs(one, 52_850, me.self, triggered: true); // Port to Coren
        me.attack(one, me.victim);
        return true;
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        if (e.summoned.entry == ilsa)
            ilsaHere = false;
        else if (e.summoned.entry == ursula)
            ursulaHere = false;
    }

    /// The mole machine come up: its minion, knocking those near back, at the player.
    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        Location at;
        if (e.spell != 47_690 || !e.target || !me.locationOf(e.target, at))
            return;
        if (const one = me.summon(minion, at, 0, e.target))
        {
            keep(one);
            me.castAs(one, 50_313, one, triggered: true); // Summon Direbrew Minion, Knockback
        }
    }

    private void keep(EntityRef one)
    {
        foreach (ref slot; summoned)
            if (!slot)
            {
                slot = one;
                return;
            }
    }

    private void clear(ref CreatureContext me)
    {
        foreach (ref one; summoned)
            if (one)
            {
                me.despawn(one);
                one = EntityRef.init;
            }
        ilsaHere = ursulaHere = false;
    }

    void on(ref CreatureContext me, const ref Evaded e) { clear(me); }

    void on(ref CreatureContext me, const ref Reset e)
    {
        me.setFaction(0);
        me.unitFlags(UnitFlag.immuneToPlayer);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        clear(me);
        EntityRef[16] found;
        foreach (one; found[0 .. me.creaturesNearby(antagonist, 50, found[])])
            me.despawn(one);
    }
}

/// A greeter: its entry, its lines (`broadcast_text`), its gesture and a redeemer's second one, its rest between
/// greetings.
private struct Greeter
{
    uint entry;
    immutable(uint)[] lines;
    uint gesture, second, restMin, restMax;
}

private enum uint exclamation = 5, wave = 3, shy = 23, yes = 273, talk = 396;
private immutable Greeter[] greeters = [
    // Belbi Quikswitch: "Ooo, walk by again, cutie! ..." .. "What an impressive display of alluring ..."
    Greeter(23_710, [22_170, 22_171, 22_172, 22_173, 22_174, 22_175], exclamation, shy, 10_000, 10_000),
    // Blix Fixwidget: "Hey, hey sweet thing!  Looking good!" .. "Whoah!  Walk by again girl!"
    Greeter(24_495, [23_497, 23_498, 23_499, 23_500, 23_501, 23_502], talk, yes, 10_000, 10_000),
    // Ipfelkofer Ironkeg: "Ho there, and welcome to Brewfest!" .. "Hail, good $c! Welcome to Ironforge's annual ..."
    Greeter(24_710, [23_691, 23_692, 23_693], wave, 0, 30_000, 30_000),
    // Tapper Swindlekeg: "Hey there, and welcome to Brewfest. ..." .. "Hey hey, it's another $c! ..."
    Greeter(24_711, [23_698, 23_700, 23_701], wave, 0, 30_000, 30_000),
    // Ita Thunderbrew: "Thunderbrew, finest brewery in all the realms." .. "You look like you could use a cold one ..."
    Greeter(23_684, [22_135, 22_136, 22_137], talk, 0, 30_000, 120_000),
    // Maeve Barleybrew: "Barleybrew, finest brewery in Azeroth!" .. "The Barleybrews have always been leaders ..."
    Greeter(23_683, [22_132, 22_133, 22_134], talk, 0, 30_000, 120_000),
    // Gordok Brew Barker: "YOU WANT DRINK?!  WE GOT DRINK!" .. "YOU TRY DA' BEST, NOW TRY DA' REST!  OGRE BREW!!"
    Greeter(23_685, [22_138, 22_139, 22_140], talk, 0, 30_000, 120_000),
    // Drohn's Distillery Barker: "Hey you, the tall one... ..." .. "We drink for the Horde! ..."
    Greeter(24_492, [23_513, 23_514, 23_515, 23_516], talk, 0, 30_000, 120_000),
    // T'chali's Voodoo Brewery Barker: "Hey you!  T'chali's Voodoo Brewers ..." .. "T'chali's Voodoo Brewery has ..."
    Greeter(24_493, [23_517, 23_518, 23_519], talk, 0, 30_000, 120_000),
];

/// The greeter each area trigger belongs to (both of the Gordok barker's).
private immutable uint[2][] greeterTriggers = [
    [4718, 23_710], [4800, 24_495], [4820, 24_710], [4829, 24_711], [4712, 23_684], [4715, 23_683], [4716, 23_685],
    [4797, 23_685], [4798, 24_492], [4799, 24_493],
];

/// A Brewfest greeter (a barker, a ticket redeemer, an organizer): a passer-by its area trigger sends is greeted with
/// one of its lines and its gesture, unless it rests from the last.
@creature("npc_brewfest_barker")
struct BrewfestGreeter
{
    // own timers: its rest between greetings, a redeemer's second gesture three seconds on.
    enum Step : ubyte { rested, gesture }
    Schedule!Step steps;
    bool resting;

    void on(ref CreatureContext me, const ref AiEvent e)
    {
        if (e.type != greetPasser || resting || !e.invoker)
            return;
        foreach (ref g; greeters)
            if (g.entry == me.self.entry)
            {
                resting = true;
                me.emote(g.gesture);
                me.sayText(g.lines[me.random(cast(uint) g.lines.length)], e.invoker);
                steps.after(Step.rested, (g.restMin + me.random(g.restMax - g.restMin + 1)).msecs);
                if (g.second)
                    steps.after(Step.gesture, 3.seconds);
            }
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.rested)
            resting = false;
        else
            foreach (ref g; greeters)
                if (g.entry == me.self.entry)
                    me.emote(g.second);
    }
}

/// A greeter's area trigger: a living player walking in is greeted by the greeter there.
@areaTrigger("at_brewfest_barker")
struct BrewfestGreeterTrigger
{
    void on(ref AreaTriggerContext at, const ref TriggerEntered e)
    {
        at.consume();
        foreach (t; greeterTriggers)
            if (t[0] == e.trigger && at.healthPercentOf(e.player) > 0)
                if (const greeter = at.creatureNear(t[1], e.at, 40))
                    at.aiEvent(greeter, greetPasser, e.player);
    }
}

/// A barking place of a side's barking quests: on a rented racing ram, its credit (Brewfest - Barker Bunny 1 to 4).
@areaTrigger("at_brewfest_quest_barking")
struct BarkingPlace
{
    // The Horde's four places and the Alliance's, by the barker bunny each credits.
    private static immutable uint[2][] places = [
        [4801, 43_259], [4769, 43_259], [4802, 43_260], [4772, 43_260], [4803, 43_261], [4770, 43_261],
        [4804, 43_262], [4774, 43_262],
    ];

    void on(ref AreaTriggerContext at, const ref TriggerEntered e)
    {
        at.consume();
        if (!at.hasAura(e.player, rentalRam))
            return;
        foreach (p; places)
            if (p[0] == e.trigger)
                at.castSpell(e.player, p[1], e.player);
    }
}

/// The keg relay's supplier: marked for it, on the work ram and carrying no keg, a player is thrown a keg by the
/// side's thrower there (Bok Dropcertain, Flynn Firebrew), and the base camp is marked.
@areaTrigger("at_brewfest_receive_keg")
struct KegSupplier
{
    void on(ref AreaTriggerContext at, const ref TriggerEntered e)
    {
        at.consume();
        if (!at.hasAura(e.player, supplierMark))
            return;
        at.removeAura(e.player, supplierMark);
        if (at.hasAura(e.player, hasKeg) || !at.hasAura(e.player, workRam))
            return;
        const thrower = nearest(at, e.at, 24_527, 24_364); // Bok Dropcertain, Flynn Firebrew
        if (!thrower)
            return;
        at.castSpell(thrower, 43_660, e.player, triggered: false); // Brewfest - Throw Keg - DND
        at.castSpell(e.player, baseCampMark, e.player);
    }
}

/// The keg relay's base camp: marked for it, on the work ram with a keg, a player gives it to the side's thrower
/// there (Driz Tumblequick, Pol Amberstill): the intro's throw on "There and Back Again", else the daily's turn-in;
/// the supplier is marked again.
@areaTrigger("at_brewfest_send_keg")
struct KegBaseCamp
{
    void on(ref AreaTriggerContext at, const ref TriggerEntered e)
    {
        at.consume();
        if (!at.hasAura(e.player, baseCampMark))
            return;
        at.removeAura(e.player, baseCampMark);
        if (!at.hasAura(e.player, hasKeg) || !at.hasAura(e.player, workRam))
            return;
        const thrower = nearest(at, e.at, 24_510, 24_468); // Driz Tumblequick, Pol Amberstill
        if (!thrower)
            return;
        const intro = current(at, e.player, 11_122) || current(at, e.player, 11_412); // There and Back Again
        // Brewfest - Relay Race - Intro - Force - Player to throw- DND;
        // Brewfest - Daily - Relay Race - Player - Turn In - DND
        at.castSpell(thrower, intro ? 43_714 : 43_663, e.player, triggered: false);
        at.castSpell(e.player, supplierMark, e.player);
    }
}

/// Whether `player` is on `quest` (taken, not yet handed in).
private bool current(ref AreaTriggerContext at, EntityRef player, uint quest)
{
    const status = at.questStatus(player, quest);
    return status == QuestProgress.incomplete || status == QuestProgress.complete;
}

/// The Horde's thrower `horde` or the Alliance's `alliance` within 50 yards of the trigger.
private EntityRef nearest(ref AreaTriggerContext at, Location here, uint horde, uint alliance)
{
    if (const one = at.creatureNear(horde, here, 50))
        return one;
    return at.creatureNear(alliance, here, 50);
}

unittest
{
    import dmangos.content.testing;

    alias self = dmangos.content.brewfest;
    auto boss = runCreature!self("boss_coren_direbrew", coren);
    boss.host.fighting = false;
    boss.raise(QuestRewarded(playerRef, insult));
    assert(boss.host.done("text 25921"), "his words");
    boss.run(2000);
    assert(boss.host.done("faction 736") && boss.host.done("flags +0 -100") && boss.host.done("attack"), "he turns");
    boss.host.health = 60;
    boss.raise(Damaged(playerRef, 10, 70, 60));
    assert(boss.host.done("summon 26764") && boss.host.done("cast 26764 52850"), "Ilsa at his side");
    boss.raise(CreatureCastFinished(47_690, playerRef));
    assert(boss.host.done("summon 26776") && boss.host.done("cast 26776 50313"), "a minion from the mole machine");
    boss.raise(Died());
    assert(boss.host.done("despawn 26764") && boss.host.done("despawn 26776"), "his kin gone with him");
}

unittest
{
    import dmangos.content.testhost : creatureRef, Driven;

    // Ita Thunderbrew greets a passer-by, then rests ten seconds; her shy gesture three seconds on.
    auto g = Driven!(dmangos.content.brewfest).make("npc_brewfest_barker");
    g.host.me = creatureRef(23_710);
    g.raise(AiEvent(EntityRef.init, greetPasser, g.host.player));
    assert(g.host.did("emote 5") && g.host.did("text 22170"), "her greeting");
    g.tick(3000);
    assert(g.host.did("emote 23"), "her second gesture");
    g.host.log = null;
    g.raise(AiEvent(EntityRef.init, greetPasser, g.host.player));
    assert(!g.host.did("text 22170"), "resting");
}
