/**
 * Shadowmoon Valley: the Battle of the Crimson Watch (10781: the Crystal Prison, Lord Illidan's waves, Torloth the
 * Magnificent); the Totem of Spirits' souls ("Spirits of Fire and Earth", 10458; "of Water", 10480; "of Air", 10481);
 * Shadowlord Deathwail and his Soulstealers at the Heart of Fury ("The Heart of Fury", 10836); Oronok Torn-heart's
 * fight with Cyrukh the Firelord and its end ("The Cipher of Damnation", 10588); the Veneratus spawn node ("Spirit
 * Hunter", 10512); Commanders Hobb's and Arcus's stand ("The Deadliest Trap Ever Laid", 11097 and 11101).
 *
 * Facts from CMaNGOS-tbc's `shadowmoon_valley.cpp` (its points, timers, places and lines), the world DB (paths,
 * texts, spawns) and 2.4.3's Spell.dbc (each spell cast below is there). Done differently: the Totem of Spirits
 * watches the spirits its Elemental Sieve holds and calls the soul of one that dies (this engine tells no script of
 * an aura going with its holder's death); a soul's credit goes through its event to the totem, which gives it its
 * owner; the Veneratus node looks each second for the Spirit Hunter (a player's guardian, which sight does not
 * report), not minding line of sight; Deathwail's event ends when no living player is within 120 yards of him (not
 * also when his Soulstealers' threat lists empty); Oronok's sons, whose spawn group the world DB has not, come at his
 * landing and leave as he takes off; his spells are those CMaNGOS names (its spell list is not in the world DB),
 * their timers its first ones; a failed Crimson Watch fails the quest of its starter only.
 * Not done: the Felfire Summoner's Summon Fel Fire (38375) and Oronok's speed (37246), in no 2.4.3 data; the first
 * wave's felguard and dreadlord looks; the defenders' rifles at the ready; the Soulstealers' attack on a pet's
 * owner (a pet does not start Deathwail's event). The battle before the Black Temple is in `shadowmoonbattle`.
 * The Dragonmaw races are in `netherwingraces`.
 */
module dmangos.content.shadowmoon;

import dmangos.scripting;

// Focused Bursts puts the aura on the NPC's victim. The opening and periodic triggers each choose one glare.
version (ClientTbc)
    immutable SpellRule[] spellRules = [
        SpellRule(36_414, channelPulseEffect: 0), SpellRule(38_985, channelPulseEffect: 0),
        SpellRule(36_448, triggerFromRandomEffect: true), SpellRule(36_475, triggerFromRandomEffect: true),
        SpellRule(38_986, triggerFromRandomEffect: true), SpellRule(38_987, triggerFromRandomEffect: true),
    ];

private enum uint npcGossip = 1;

/// A creature's place, or nowhere.
private Location placeOf(ref CreatureContext me, EntityRef who)
{
    Location at;
    me.locationOf(who, at);
    return at;
}

/// `at` moved `dx`, `dy` yards.
private Location offset(Location at, float dx, float dy)
{
    return Location(at.x + dx, at.y + dy, at.z, at.orientation);
}

// ---------------------------------------------------------------------------------------------------------------
// The Battle of the Crimson Watch
// ---------------------------------------------------------------------------------------------------------------

enum : uint { crimsonQuest = 10_781, illidan = 22_083, torloth = 22_076, marcus = 22_073 }
enum Tag crimsonStart = tag!"shadowmoon.crimson_start", crimsonLost = tag!"shadowmoon.crimson_lost",
    crimsonWon = tag!"shadowmoon.crimson_won", torlothHero = tag!"shadowmoon.torloth_hero";

/// The Crystal Prison: the quest taken from it, Lord Illidan's battle begins.
@gameObject("go_crystal_prison")
struct CrystalPrison
{
    void on(ref GameObjectContext go, const ref QuestAccepted e)
    {
        if (e.quest != crimsonQuest)
            return;
        if (const i = go.creatureNearby(illidan, 50))
            go.signal(i, crimsonStart, cast(int) e.player.guid);
    }
}

/// Lord Illidan Stormrage: four waves at the player who took the quest, each yelled seven seconds and sent ten
/// after the last is slain (soldiers, mind breakers, highlords, then Torloth); the battle lost when none who has the
/// quest is alive within 65 yards.
@creature("npc_lord_illidan_stormrage")
struct LordIllidan
{
    // own timers: each wave's yell and its coming after the last falls; a look every two seconds for the party.
    enum Step : ubyte { announce, wave, check }
    Schedule!Step steps;
    EntityRef hero;
    EntityRef[16] spawned;
    ubyte living, wave;

    static immutable Location[16] places = [
        Location(-4615.8556f, 1342.2532f, 139.9f, 1.612f), Location(-4598.9365f, 1377.3182f, 139.9f, 3.917f),
        Location(-4598.4697f, 1360.8999f, 139.9f, 2.427f), Location(-4589.3599f, 1369.1061f, 139.9f, 3.165f),
        Location(-4608.3477f, 1386.0076f, 139.9f, 4.108f), Location(-4633.1889f, 1359.8033f, 139.9f, 0.949f),
        Location(-4623.5791f, 1351.4574f, 139.9f, 0.971f), Location(-4607.2988f, 1351.6099f, 139.9f, 2.416f),
        Location(-4633.7764f, 1376.0417f, 139.9f, 5.608f), // the soldiers
        // breakers
        Location(-4600.2461f, 1369.1240f, 139.9f, 3.056f), Location(-4631.7808f, 1367.9459f, 139.9f, 0.020f),
        Location(-4600.2461f, 1369.1240f, 139.9f, 3.056f), Location(-4631.7808f, 1367.9459f, 139.9f, 0.020f),
        Location(-4615.5586f, 1353.0031f, 139.9f, 1.540f), Location(-4616.4736f, 1384.2170f, 139.9f, 4.971f), // lords
        Location(-4627.1240f, 1378.8752f, 139.9f, 2.544f), // Torloth
    ];
    static immutable ubyte[5] firsts = [0, 9, 11, 15, 16];
    static immutable uint[4] entries = [22_075, 22_074, 19_797, torloth];
    static immutable int[4] yells = [
        -1_000_536, // "What manner of fool dares stand before Illidan Stormrage? Soldiers, destroy these insects!"
        -1_000_537, // "You are no challenge for the Crimson Sigil. Mind breakers, end this nonsense!"
        -1_000_538, // "Run while you still can. The highlords come soon..."
        -1_000_539, // "Torloth, your master calls!"
    ];

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == crimsonStart && !hero)
        {
            hero = EntityRef(cast(ulong) cast(uint) e.value);
            wave = living = 0;
            if (const m = me.creatureNearby(marcus, 50))
                me.sayOther(m, -1_015_103, hero); // "Quickly, get to the middle of the platform! Illidan's fury ..."
            nextWave();
            steps.every(Step.check, 2.seconds);
        }
        else if (e.id == crimsonLost)
            end(me);
        else if (e.id == crimsonWon)
        {
            // "So you have defeated the Crimson Sigil. You now seek to challenge my rule? ..."
            me.say(-1_000_540, hero);
            end(me);
        }
    }

    private void nextWave()
    {
        steps.after(Step.announce, 7.seconds);
        steps.after(Step.wave, 10.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.announce: me.say(yells[wave]); break;
        case Step.wave:
            foreach (i; firsts[wave] .. firsts[wave + 1])
            {
                const torlothWave = entries[wave] == torloth;
                spawned[i] = me.summon(entries[wave], places[i], 30_000, torlothWave ? EntityRef.init : hero);
                if (torlothWave)
                    me.signal(spawned[i], torlothHero, cast(int) hero.guid);
                else if (spawned[i])
                    ++living;
            }
            ++wave;
            break;
        case Step.check:
            EntityRef[40] near;
            foreach (p; near[0 .. me.playersNear(65, near[])])
                if (me.questStatus(p, crimsonQuest) == QuestProgress.incomplete)
                    return;
            me.failQuest(hero, crimsonQuest);
            end(me);
            break;
        }
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        if (!hero || e.summoned.entry == torloth || living == 0)
            return;
        if (--living == 0 && wave < 4)
            nextWave();
    }

    private void end(ref CreatureContext me)
    {
        foreach (ref one; spawned)
        {
            if (one)
                me.despawn(one);
            one = EntityRef.init;
        }
        hero = EntityRef.init;
        steps.clear();
    }
}

/// Torloth the Magnificent: kneels and speaks with Illidan, then fights the player; his death wins the battle, his
/// leaving it loses it.
@creature("mob_torloth")
struct Torloth
{
    static immutable Ability[] abilities = [
        { label: "cleave", spell: 15_284, aim: Aim.victim, first: span(10_000), every: span(15_000) },
        { label: "shadowfury", spell: 39_082, aim: Aim.victim, first: span(18_000), every: span(20_000) },
        { label: "reflection", spell: 33_961, aim: Aim.self, first: span(25_000), every: span(30_000) },
    ];
    Abilities!abilities casts;
    static immutable Beat[] intro = [
        { at: 4000, say: -1_000_532, call: "kneel" }, // "At your command, my liege..."
        { at: 6000, say: -1_000_535, by: illidan }, // "Destroy them, Torloth. Let loose their blood like a river ..."
        { at: 13_000, say: -1_000_533 }, // "As you desire, Lord Illidan."
        { at: 16_000, call: "rise" },
        { at: 17_000, say: -1_000_534 }, // "For Lord Illidan, I would sacrifice even this magnificent physique. ..."
        { at: 24_000, call: "fight" },
    ];
    Sequence!(intro, "intro") scene;
    EntityRef hero;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.castSelf(37_119, triggered: true); // Spirit Particles (Spawn)
        me.castSelf(37_816, triggered: true); // Shadowform
        me.combatMovement(on: false);
        scene.start();
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == torlothHero)
            hero = EntityRef(cast(ulong) cast(uint) e.value);
    }

    void kneel(ref CreatureContext me) { me.standState(StandState.kneel); }

    void rise(ref CreatureContext me)
    {
        me.standState(StandState.stand);
        me.face(hero);
    }

    void fight(ref CreatureContext me)
    {
        me.combatMovement(on: true);
        me.setFaction(Faction.monster);
        me.unitFlags(UnitFlag.immuneToPlayer, set: false);
        if (!hero || me.attack(hero) != ActionResult.ok)
            lose(me);
    }

    private void lose(ref CreatureContext me)
    {
        me.signal(me.owner, crimsonLost);
        me.despawn();
    }

    void on(ref CreatureContext me, const ref Evaded e) { lose(me); }

    void on(ref CreatureContext me, const ref Died e)
    {
        if (hero)
            me.groupQuestEvent(hero, crimsonQuest);
        me.signal(me.owner, crimsonWon);
    }
}

// ---------------------------------------------------------------------------------------------------------------
// The Totem of Spirits
// ---------------------------------------------------------------------------------------------------------------

enum Tag soulCredit = tag!"shadowmoon.soul_credit";

/// A spirit's soul, the spell its capture casts, and the credit of its event (13513..13516).
private struct Element
{
    uint spirit, soul, captured, event, credit;
}

private immutable Element[4] elements = [
    { spirit: 21_050, soul: 21_073, captured: 36_025, event: 13_513, credit: 21_092 }, // earth
    { spirit: 21_061, soul: 21_097, captured: 36_115, event: 13_514, credit: 21_094 }, // fire
    { spirit: 21_059, soul: 21_109, captured: 36_170, event: 13_515, credit: 21_095 }, // water
    { spirit: 21_060, soul: 21_116, captured: 36_181, event: 13_516, credit: 21_096 }, // air
];

/// The Totem of Spirits: its Elemental Sieve each 2.5 seconds; a spirit it holds that dies gives up its soul, which
/// flies into the totem, captured, and its owner has the credit.
@creature("npc_totem_of_spirits")
struct TotemOfSpirits
{
    enum uint sieve = 36_035;
    // own timers: Elemental Sieve without a break (as CMaNGOS); a look each half second at the spirits it holds.
    enum Step : ubyte { sieve, watch }
    Schedule!Step steps;
    EntityRef[8] held;
    Location[8] heldAt;
    ubyte[8] heldKind;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        steps.every(Step.sieve, 2500.msecs);
        steps.every(Step.watch, 500.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.sieve)
            return cast(void) me.castSelf(sieve, triggered: true);
        foreach (i, ref one; held)
        {
            if (!one)
                continue;
            if (!me.alive(one))
                release(me, heldKind[i], heldAt[i]);
            else if (me.hasAura(one, sieve))
                continue;
            one = EntityRef.init;
        }
        foreach (k, element; elements)
        {
            EntityRef[8] found;
            foreach (spirit; found[0 .. me.creaturesNearby(element.spirit, 20, found[])])
                if (me.hasAura(spirit, sieve))
                    hold(me, spirit, cast(ubyte) k);
        }
        foreach (i, one; held) // (where each is, for its soul)
            if (one)
                me.locationOf(one, heldAt[i]);
    }

    private void hold(ref CreatureContext me, EntityRef spirit, ubyte kind)
    {
        foreach (one; held)
            if (one == spirit)
                return;
        foreach (i, ref one; held)
            if (!one)
            {
                one = spirit;
                heldKind[i] = kind;
                return;
            }
    }

    private void release(ref CreatureContext me, ubyte kind, Location at)
    {
        const soul = me.summon(elements[kind].soul, at, 10_000);
        if (!soul)
            return;
        auto above = placeOf(me, me.self);
        above.z += 4;
        me.moveCreature(soul, above, 1);
    }

    void on(ref CreatureContext me, const ref SummonedArrived e)
    {
        const entry = me.entryOf(e.summoned);
        foreach (element; elements)
            if (element.soul == entry)
                me.castAs(e.summoned, element.captured, me.self, triggered: true); // (its kind's) Soul Captured
        me.despawn(e.summoned, 1000);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != soulCredit || !me.owner.isPlayer)
            return;
        foreach (element; elements)
            if (element.event == e.value)
                me.killCredit(me.owner, element.credit);
    }
}

/// A soul captured (36025, 36115, 36170, 36181), at the totem: the totem casts its credit (its event).
@spell("spell_elemental_captured_credit")
struct ElementalCapturedCredit
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        static immutable uint[2][4] credits = [[36_025, 36_108], [36_115, 36_117], [36_170, 36_171], [36_181, 36_182]];
        foreach (c; credits)
            if (c[0] == s.spellId)
                s.castSpell(e.target, c[1], e.target); // (Earthen, Fiery, Watery, Airy) Soul Captured Credit
    }
}

/// A soul's credit (events 13513..13516), sent by the totem: the totem gives it its owner.
@scriptedEvent("event_spell_soul_captured_credit")
struct SoulCapturedCredit
{
    void on(ref EventContext c, const ref EventStarted e)
    {
        if (!e.source || e.source.isPlayer)
            return;
        c.consume();
        c.signal(e.source, soulCredit, cast(int) e.event);
    }
}

// ---------------------------------------------------------------------------------------------------------------
// Shadowlord Deathwail and the Heart of Fury
// ---------------------------------------------------------------------------------------------------------------

enum : uint { deathwail = 22_006, soulstealer = 22_061, heartTrigger = 22_058, deathwailTrigger = 22_096,
    retainer = 22_102, heartOfFury = 185_125 }
enum Tag stealerEngaged = tag!"shadowmoon.stealer_engaged", stealerHurt = tag!"shadowmoon.stealer_hurt",
    stealerDied = tag!"shadowmoon.stealer_died", stealerRelease = tag!"shadowmoon.stealer_release";

/// Shadowlord Deathwail: flying over the Heart of Fury while his Soulstealers channel; one attacked, all fall on the
/// attacker, his retainers come from the hall and the courtyard, his Fel Fireballs strike below; the last of them
/// slain, he comes down for the heart and fights.
@creature("npc_shadowlord_deathwail")
struct ShadowlordDeathwail
{
    static immutable Ability[] abilities = [
        { label: "shadowBolt", spell: 12_471, aim: Aim.victim, first: span(4000), every: span(4000, 8000) },
        { label: "volley", spell: 15_245, aim: Aim.victim, first: span(10_000), every: span(10_000, 20_000) },
        { label: "fear", spell: 27_641, aim: Aim.victim, first: span(8000, 13_000), every: span(20_000, 40_000) },
    ];
    Abilities!abilities casts;
    // own timers: Fel Fireball each six seconds, retainers each 100, a look for the party each two, his going five
    // minutes after a fight on the ground.
    enum Step : ubyte { fireball, retainers, check, leave }
    Schedule!Step steps;
    EntityRef hero;
    EntityRef[8] stealers;
    bool running, grounded;

    static immutable Location[10] descent = [
        Location(-3245.675f, 298.3688f, 171.9848f), Location(-3251.500f, 301.2324f, 167.3459f),
        Location(-3258.824f, 302.1381f, 162.9848f), Location(-3267.146f, 297.6195f, 157.9292f),
        Location(-3266.891f, 283.9230f, 155.4848f), Location(-3261.760f, 278.8767f, 150.5682f),
        Location(-3255.110f, 278.1188f, 147.8738f), Location(-3248.274f, 278.3419f, 143.6453f),
        Location(-3245.108f, 287.5689f, 142.7843f), Location(-3248.166f, 289.8274f, 139.0618f),
    ];
    /// Three retainers in the hall (paths 1-3), three outside (4-6), three in the hall again (1-3).
    static immutable Location[9] retainerPlaces = [
        Location(-3220.212f, 257.0669f, 139.0887f), Location(-3214.421f, 253.1379f, 139.1302f),
        Location(-3218.280f, 248.6299f, 139.1302f),
        Location(-3256.545f, 260.2362f, 137.1539f), Location(-3253.961f, 257.7454f, 137.1894f),
        Location(-3258.832f, 256.8369f, 137.1468f),
        Location(-3219.986f, 259.6718f, 139.0960f), Location(-3214.978f, 256.4007f, 139.1302f),
        Location(-3217.333f, 252.0130f, 139.1302f),
    ];

    void on(ref CreatureContext me, const ref Spawned e)
    {
        running = grounded = false;
        me.reactState(Reaction.passive);
        me.flying(on: true);
        me.deathPrevention(on: true);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == stealerEngaged && !running && !grounded)
        {
            running = true;
            hero = EntityRef(cast(ulong) cast(uint) e.value);
            stealers[] = EntityRef.init;
            foreach (s; stealers[0 .. me.creaturesNearby(soulstealer, 175, stealers[])])
                me.attack(s, hero);
            retainers(me, both: false);
            steps.every(Step.fireball, 6.seconds);
            steps.every(Step.retainers, 100.seconds);
            steps.every(Step.check, 2.seconds);
        }
        else if (e.id == stealerHurt && running && !grounded)
            retainers(me, both: true);
        else if (e.id == stealerDied && running && !grounded)
        {
            foreach (ref s; stealers)
                if (s == e.from || (s && !me.alive(s)))
                    s = EntityRef.init;
            foreach (s; stealers)
                if (s)
                    return;
            comeDown(me);
        }
    }

    private void retainers(ref CreatureContext me, bool both)
    {
        foreach (i; (both ? 0 : 6) .. (both ? 6 : 9))
            if (const r = me.summon(retainer, retainerPlaces[i], 180_000))
                me.walkPathOf(r, i % 6 + 1);
    }

    private void comeDown(ref CreatureContext me)
    {
        grounded = true;
        steps.clear();
        me.deathPrevention(on: false);
        me.say(-1_015_002); // "You will never get the Heart of Fury!  Its power belongs to Illidan!"
        me.moveTo(descent[0], 1);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (!grounded || e.point < 1 || e.point > descent.length)
            return;
        if (e.point < descent.length)
            return me.moveTo(descent[e.point], e.point + 1);
        me.say(-1_015_003); // "%s retrieves the Heart of Fury."
        me.flying(on: false);
        me.reactState(Reaction.aggressive);
        me.respawnObjectsNear(heartOfFury, 30, 300);
        if (const t = me.creatureNearby(heartTrigger, 175))
            me.despawn(t);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.fireball: // (its Felfire Summoner its own summon)
            if (const t = me.creatureNearby(deathwailTrigger, 175))
                me.castSpell(38_312, t, triggered: true); // Fel Fireball
            break;
        case Step.retainers: retainers(me, both: false); break;
        case Step.check:
            EntityRef[1] near;
            if (me.playersNear(120, near[]))
                return;
            foreach (ref s; stealers)
            {
                if (s && me.alive(s))
                    me.signal(s, stealerRelease);
                s = EntityRef.init;
            }
            running = false;
            hero = EntityRef.init;
            steps.clear();
            break;
        case Step.leave: me.despawn(); break;
        }
    }

    void on(ref CreatureContext me, const ref EnteredCombat e) { steps.cancel(Step.leave); }

    void on(ref CreatureContext me, const ref Evaded e)
    {
        if (grounded)
            steps.after(Step.leave, 300.seconds);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.say(-1_015_004); // "Master... I've failed you..."
        running = false;
    }
}

/// A Shadowmoon Soulstealer: channels where it stands; attacked by a player, it starts Deathwail's event, and its
/// wounds (60%, 20%) and death are his to know.
@creature("mob_shadowmoon_soulstealer")
struct ShadowmoonSoulstealer
{
    EntityRef lord;
    bool sixty, twenty;

    private void reset(ref CreatureContext me)
    {
        me.combatMovement(on: false);
        me.melee(on: false);
        me.reactState(Reaction.defensive);
        sixty = twenty = false;
    }
    void on(ref CreatureContext me, const ref Spawned e) { reset(me); }
    void on(ref CreatureContext me, const ref Reset e) { reset(me); }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        lord = me.creatureNearby(deathwail, 200);
        if (!lord || !e.enemy.isPlayer)
            return;
        me.signal(lord, stealerEngaged, cast(int) e.enemy.guid);
        me.reactState(Reaction.passive);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!lord)
            return;
        if (!sixty && e.crossed(60))
            sixty = true;
        else if (sixty && !twenty && e.crossed(20))
            twenty = true;
        else
            return;
        me.signal(lord, stealerHurt);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        if (lord)
            me.signal(lord, stealerDied);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == stealerRelease)
            me.evade();
    }
}

// ---------------------------------------------------------------------------------------------------------------
// Oronok Torn-heart and Cyrukh the Firelord
// ---------------------------------------------------------------------------------------------------------------

enum : uint { cipherQuest = 10_588, borak = 21_686, gromtor = 21_687, cyrukh = 21_181, torlok = 21_024,
    earthSpirit = 21_739, fireSpirit = 21_740 }

/// Oronok Torn-heart: flies in with the event of the Cipher of Damnation, lands with his sons, and at the player's
/// word goes up the ridge to Cyrukh, who comes at him; Cyrukh slain, he goes back to Earthmender Torlok, the redeemed
/// spirits speak, his sons give up their weapons, and they fly away.
@creature("npc_spawned_oronok_tornheart")
struct OronokTornheart
{
    static immutable Ability[] abilities = [
        { label: "chainLightning", spell: 16_006, aim: Aim.victim, first: span(15_000), every: span(12_000, 18_000) },
        { label: "earthbind", spell: 15_786, aim: Aim.self, first: span(10_000), every: span(40_000) },
        { label: "frostShock", spell: 12_548, aim: Aim.victim, first: span(20_000), every: span(15_000, 20_000) },
        { label: "healingWave", spell: 12_491, aim: Aim.self, first: span(8000), every: span(8000, 12_000),
          when: healthBelow(50) },
    ];
    Abilities!abilities casts;
    static immutable Beat[] epilogue = [
        { at: 0, call: "faceTorlok" },
        { at: 1000, say: -1_000_806 }, // "What say the elements, Torlok? I hear only silence."
        { at: 6000, say: -1_000_807, by: torlok }, // "I hear what you hear, brother. Look behind you..."
        { at: 11_000, call: "spirits" },
        { at: 16_000, say: -1_000_808 }, // "They are redeemed! Then we have won?"
        { at: 21_000, say: -1_000_809, by: earthSpirit }, // "It is now as it should be, shaman. You have done well."
        { at: 26_000, say: -1_000_810, by: fireSpirit, call: "mark" }, // "Yes... Well enough for the elements ..."
        // "Farewell, mortals... The earthmender knows what fire feels..."
        { at: 40_000, say: -1_000_811, by: earthSpirit },
        { at: 46_000, say: -1_000_812, call: "faceTorlok" }, // "We leave, then, Torlok. I have only one request..."
        { at: 46_000, say: -1_000_813 }, // "The Torn-heart men give their weapons to Earthmender Torlok."
        { at: 52_000, say: -1_000_814 }, // "Give these to the heroes that made this possible."
        { at: 54_000, call: "giveWeapons" },
        { at: 62_500, call: "mountUp" },
        { at: 63_500, call: "takeOff" },
    ];
    Sequence!(epilogue, "epilogue") ending;
    // own timers: Cyrukh rises from the lava 32 seconds after Oronok comes.
    enum Step : ubyte { cyrukh }
    Schedule!Step steps;
    EntityRef[2] sons;
    EntityRef firelord;
    bool firelordDead, ended;

    static immutable Location[5] marks = [
        Location(-3595.36f, 1869.78f, 47.24f), // ready
        Location(-3635.90f, 1860.94f, 52.93f), // the elements
        Location(-3660.46f, 1834.63f, 59.81f), // the fight
        Location(-3645.46f, 1824.87f, 50.69f), // Cyrukh's approach
        Location(-3599.71f, 1897.94f, 47.24f), // the epilogue
    ];

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.mount(17_721);
        me.flying(on: true);
        me.walkPath(1, run: true);
        steps.after(Step.cyrukh, 32.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        firelord = me.summon(cyrukh, Location(-3600.073f, 1799.803f, 39.70634f, 1.448623f), 300_000);
    }

    /// He (and his sons beside him) to mark `i`, arriving as point `i + 1`.
    private void go(ref CreatureContext me, size_t i)
    {
        me.moveTo(marks[i], cast(uint) i + 1, run: true);
        me.moveCreature(sons[0], offset(marks[i], 2, 2), 0, run: true);
        me.moveCreature(sons[1], offset(marks[i], -2, 2), 0, run: true);
    }

    void on(ref CreatureContext me, const ref WaypointReached e)
    {
        if (e.path == 2 && e.point == 5)
        {
            foreach (one; sons)
                if (one)
                    me.despawn(one);
            if (firelord)
                me.despawn(firelord);
            return me.despawn();
        }
        if (e.path != 1 || e.point != 31)
            return;
        me.mount(0);
        me.flying(on: false);
        const here = placeOf(me, me.self);
        sons[0] = me.summon(borak, offset(here, 2, 2), 300_000);
        sons[1] = me.summon(gromtor, offset(here, -2, 2), 300_000);
        go(me, 0);
        if (me.owner.isPlayer)
            // "You do not fight alone, $n! Together, we will banish this spawn of hellfire!"
            me.say(-1_000_803, me.owner);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        switch (e.point)
        {
        case 1:
            me.npcFlags(npcGossip);
            me.say(-1_000_804); // "We will fight when you are ready."
            break;
        case 2: go(me, 2); break;
        case 3:
            me.moveCreature(firelord, marks[3], 4, run: true);
            me.face(firelord);
            break;
        case 5: ending.start(); break;
        default: break;
        }
    }

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        if (me.questStatus(e.player, cipherQuest) != QuestProgress.incomplete)
            return;
        me.consume();
        GossipMenu menu;
        menu.add(GossipIcon.chat, "I am ready, Oronok. Let us destroy Cyrukh and free the elements!", 1); // (19307)
        me.sendGossip(e.player, 10_421, menu);
    }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        if (e.action != 1)
            return;
        me.consume();
        me.closeGossip(e.player);
        me.say(-1_000_805); // "We will set the elements free of your grasp by force!"
        me.npcFlags(0);
        go(me, 1);
    }

    void on(ref CreatureContext me, const ref SummonedArrived e)
    {
        if (e.summoned != firelord || e.point != 4)
            return;
        me.setFaction(EscortFaction.neutralFriendActive);
        foreach (s; sons)
            me.setFactionOf(s, EscortFaction.neutralFriendActive);
        me.unitFlagsOf(firelord, UnitFlag.immuneToPlayer, set: false);
        me.attack(firelord, me.self);
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        if (e.summoned != firelord)
            return;
        firelordDead = true;
        if (!me.inCombat)
            afterFight(me);
    }

    void on(ref CreatureContext me, const ref Reset e) { afterFight(me); }

    /// Cyrukh dead and the fight over: back to Torlok.
    private void afterFight(ref CreatureContext me)
    {
        if (!firelordDead || ended)
            return;
        ended = true;
        me.setFaction(Faction.friendly);
        me.unitFlags(UnitFlag.immuneToNpc);
        foreach (s; sons)
        {
            me.setFactionOf(s, Faction.friendly);
            me.unitFlagsOf(s, UnitFlag.immuneToNpc);
        }
        go(me, 4);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        if (firelordDead)
            foreach (s; sons)
                me.despawn(s);
    }

    void faceTorlok(ref CreatureContext me)
    {
        if (const t = me.creatureNearby(torlok, 25))
            me.face(t);
    }

    void spirits(ref CreatureContext me)
    {
        me.faceAngle(4.9f);
        static immutable Location[4] at = [
            Location(-3587.229f, 1892.889f, 47.32373f, 2.199115f),
            Location(-3598.681f, 1888.016f, 47.32373f, 1.692969f),
            Location(-3605.315f, 1884.477f, 47.32373f, 1.308997f),
            Location(-3591.871f, 1886.822f, 47.32373f, 1.850049f),
        ];
        static immutable uint[4] redeemed = [21_738, earthSpirit, fireSpirit, 21_741]; // air, earth, fire, water
        foreach (i; 0 .. 4)
            if (const s = me.summon(redeemed[i], at[i], 32_000))
                me.castAs(s, 25_035, s, triggered: true); // Elemental Spawn-in
    }

    void mark(ref CreatureContext me) { me.respawnObjectsNear(185_170, 50, 300); } // the Mark of Kael'thas

    void giveWeapons(ref CreatureContext me) { me.equip(0, 0, 0); }

    void mountUp(ref CreatureContext me)
    {
        me.mount(17_721);
        foreach (s; sons)
            me.despawn(s, 1000);
    }

    void takeOff(ref CreatureContext me)
    {
        me.flying(on: true);
        me.walkPath(2, run: true);
    }
}

// ---------------------------------------------------------------------------------------------------------------
// The Veneratus spawn node
// ---------------------------------------------------------------------------------------------------------------

/// A Veneratus Spawn Node: a player's Spirit Hunter within 40 yards calls out, and Veneratus the Many comes there
/// (one at a time: the nodes lie within 210 yards of each other); the node goes.
@creature("npc_veneratus_spawn_node")
struct VeneratusSpawnNode
{
    enum uint hunter = 21_332, veneratus = 20_427;
    // own timers: a look each second for the Spirit Hunter (a guardian, which sight does not report).
    enum Step : ubyte { look }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e) { steps.every(Step.look, 1.seconds); }

    void on(ref CreatureContext me, Step step)
    {
        const h = me.creatureNearby(hunter, 40);
        if (!h || me.creatureNearby(veneratus, 210))
            return;
        me.sayOther(h, -1_000_579); // "There! Destroy him! The Cipher must be recovered!"
        me.summon(veneratus, Location.init, 60_000);
        steps.clear();
        me.despawn();
    }
}

// ---------------------------------------------------------------------------------------------------------------
// The Deadliest Trap Ever Laid
// ---------------------------------------------------------------------------------------------------------------

/// A commander's side of the event: Hobb's (the Scryers', 0) or Arcus's (the Aldor's, 1).
private struct TrapSide
{
    uint quest, defender, skybreaker, lastPoint;
    int accept, start, win;
    float facing;
    uint readyEmote, startDelay;
    Location[10] defenders;
    Location[9] skybreakers;
}

private immutable TrapSide[2] trapSides = [
    { quest: 11_097, defender: 23_435, skybreaker: 23_440, lastPoint: 2,
      accept: -1_001_296, // "Defenders, show these mongrels the fury of a Scryer!"
      start: -1_001_297, // "Stand tall, soldiers. Show them no quarter!"
      win: -1_001_298, // "Victory to the Scryers! The Dragonmaw have been defeated!"
      facing: 5.340707f, readyEmote: 48, startDelay: 1000, // (ONESHOT_READYBOW)
      defenders: [
        Location(-4084.224f, 1066.301f, 31.44092f, 5.427974f), Location(-4077.014f, 1070.703f, 31.12169f, 5.375614f),
        Location(-4070.818f, 1074.806f, 31.39684f, 5.393067f), Location(-4063.517f, 1079.07f, 32.32865f, 5.462881f),
        Location(-4086.24f, 1060.344f, 31.0915f, 5.305801f), Location(-4078.464f, 1065.285f, 31.17392f, 5.358161f),
        Location(-4071.446f, 1070.082f, 30.65687f, 5.358161f), Location(-4064.422f, 1074.611f, 31.13296f, 5.323254f),
        Location(-4056.84f, 1079.573f, 32.50325f, 5.5676f), Location(-4074.189f, 1076.387f, 31.9625f, 5.358161f)],
      skybreakers: [
        Location(-4063.342f, 928.9622f, 82.92392f), Location(-4101.632f, 942.9062f, 58.77553f),
        Location(-3996.584f, 984.6102f, 39.35212f), Location(-4059.524f, 924.002f, 65.44735f),
        Location(-4037.429f, 946.7924f, 83.17754f), Location(-4088.804f, 925.6664f, 67.03867f),
        Location(-4037.43f, 934.6457f, 40.03371f), Location(-4079.224f, 931.5303f, 76.49546f),
        Location(-4108.912f, 938.1812f, 94.50812f)] },
    { quest: 11_101, defender: 23_453, skybreaker: 23_441, lastPoint: 6,
      accept: -1_001_293, // "The Dragonmaw must be stopped..."
      start: -1_001_294, // "Stand tall, soldiers. Show them no quarter!"
      win: -1_001_295, // "Victory to the Aldor! The Dragonmaw have been defeated!"
      facing: 2.949606f, readyEmote: 214, startDelay: 6000, // (STATE_READYRIFLE)
      defenders: [
        Location(-3094.992f, 662.7219f, -12.76196f, 2.583087f), Location(-3091.117f, 678.4016f, -16.35974f, 3.036873f),
        Location(-3088.423f, 684.4808f, -17.56973f, 3.141593f), Location(-3093.32f, 673.4081f, -15.20303f, 2.879793f),
        Location(-3085.618f, 692.2532f, -17.65626f, 3.089233f), Location(-3096.634f, 667.7632f, -13.79022f, 2.775074f),
        Location(-3083.601f, 687.3881f, -17.03627f, 3.089233f), Location(-3086.168f, 680.5683f, -15.94252f, 2.984513f),
        Location(-3088.57f, 674.317f, -14.89533f, 2.75762f), Location(-3091.114f, 668.1656f, -14.13708f, 2.740167f)],
      skybreakers: [
        Location(-3277.004f, 696.5723f, 35.61721f), Location(-2953.928f, 533.5043f, 92.35249f),
        Location(-3276.309f, 709.3771f, 25.12147f), Location(-2992.797f, 545.8665f, 70.36189f),
        Location(-3287.957f, 725.9796f, 51.60571f), Location(-3293.602f, 759.0432f, 44.21932f),
        Location(-3286.902f, 732.0245f, 27.88107f), Location(-3016.981f, 534.4969f, 21.01351f),
        Location(-3269.654f, 687.1747f, 33.11995f)] },
];

/// Commander Hobb (the Scryers) and Commander Arcus (the Aldor): the quest taken, ten defenders take their places,
/// he walks to his post and shoots at the Dragonmaw Skybreakers, nine at a time, each slain sent again, until thirty
/// have fallen (the quest's credit, his words, back home) or fifteen minutes are up, or he dies.
@creature("npc_commander_hobb", "npc_commander_arcus")
struct DeadliestTrapCommander
{
    static immutable Ability[] abilities = [
        { label: "aimedShot", spell: 38_370, aim: Aim.victim, first: span(5000), every: span(10_000) },
        { label: "multiShot", spell: 41_448, aim: Aim.victim, first: span(10_000), every: span(15_000) },
        { label: "shoot", spell: 41_440, aim: Aim.victim, first: span(0), every: span(3000) },
    ];
    Abilities!abilities casts;
    // own timers: the event's beats after the quest is taken and at his post (CMaNGOS-tbc's); its fifteen minutes.
    enum Step : ubyte { flags, words, walk, midWords, face, attack, home, fail }
    Schedule!Step steps;
    EntityRef hero;
    EntityRef[10] defenders;
    EntityRef[9] skybreakers;
    Location home;
    ubyte kills;

    private ref immutable(TrapSide) side(ref CreatureContext me) { return trapSides[me.entryOf(me.self) == 23_452]; }

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.locationOf(me.self, home);
        me.rangedMode(on: true, 30);
        me.melee(on: false);
    }

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != side(me).quest || hero)
            return;
        hero = e.player;
        kills = 0;
        foreach (i, at; side(me).defenders)
            defenders[i] = me.summon(side(me).defender, at);
        steps.after(Step.flags, 1.seconds);
        steps.after(Step.words, 2.seconds);
        steps.after(Step.walk, 4500.msecs);
    }

    void on(ref CreatureContext me, const ref WaypointReached e)
    {
        if (!hero || e.point != side(me).lastPoint)
            return;
        me.moveTo(placeOf(me, me.self), 50); // (there he stays)
        me.sheath(Sheath.ranged);
        steps.after(Step.fail, 900.seconds);
        steps.after(Step.midWords, 1.seconds);
        if (side(me).startDelay > 1000)
            steps.after(Step.face, 5.seconds);
        steps.after(Step.attack, side(me).startDelay.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.flags: me.npcFlags(0); break;
        case Step.words: me.say(side(me).accept, hero); break;
        case Step.walk: me.walkPath(0, run: true); break;
        case Step.midWords: me.say(side(me).start, hero); break;
        case Step.face: me.faceAngle(side(me).facing); break;
        case Step.attack:
            if (side(me).readyEmote == 48)
            {
                me.emote(48);
                me.faceAngle(side(me).facing);
            }
            else
                me.emoteState(side(me).readyEmote);
            foreach (i; 0 .. skybreakers.length)
                sendSkybreaker(me, i);
            break;
        case Step.home: me.moveTo(home, 1, run: true); break;
        case Step.fail:
            lose(me);
            me.despawn();
            break;
        }
    }

    private void sendSkybreaker(ref CreatureContext me, size_t i)
    {
        skybreakers[i] = me.summon(side(me).skybreaker, side(me).skybreakers[i]);
        if (skybreakers[i])
            me.walkPathOf(skybreakers[i], cast(uint) i);
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        if (!hero || e.gone || e.summoned.entry != side(me).skybreaker)
            return;
        if (++kills >= 30)
            return win(me);
        foreach (i, one; skybreakers)
            if (one == e.summoned)
                sendSkybreaker(me, i);
    }

    private void win(ref CreatureContext me)
    {
        me.groupQuestEvent(hero, side(me).quest);
        me.say(side(me).win, hero);
        if (me.inCombat)
            me.evade();
        steps.after(Step.home, 3.seconds);
        end(me);
    }

    private void lose(ref CreatureContext me)
    {
        me.say(-1_001_293, hero); // "The Dragonmaw must be stopped..."
        end(me);
    }

    private void end(ref CreatureContext me)
    {
        foreach (ref one; defenders)
        {
            if (one)
                me.despawn(one);
            one = EntityRef.init;
        }
        foreach (ref one; skybreakers)
        {
            if (one)
                me.despawn(one);
            one = EntityRef.init;
        }
        hero = EntityRef.init;
        me.sheath(Sheath.melee);
        me.emoteState(0);
        steps.cancel(Step.fail);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != 1 || hero)
            return;
        me.faceAngle(home.orientation);
        me.restoreNpcFlags();
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        if (hero)
            lose(me);
    }
}
