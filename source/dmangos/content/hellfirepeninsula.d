/**
 * Hellfire Peninsula: Aeranas freed of Avruu's orb ("Avruu's Orb", 9418); the Ancestral Spirit Wolf's walk to
 * Earthcaller Ryga ("A Spirit Guide", 9410); the Demoniac Scryer's buttresses and wardlings ("The Demoniac Scryer",
 * 10838); the wounded pilgrim's road to Falcon Watch (9375); the Fel Guard Hound at a boar's carcass ("Shizz Work",
 * 10629); Anchorite Barada's exorcism of Colonel Jules (10935); Magister Aledis spared ("Arelion's Secret", 10286);
 * the Living Flare at the gateway ("Blast the Gateway", 11516); Danath Trollbane's and Nazgrel's words for
 * Magtheridon's fall (11002, 11003); Vindicator Sedai's last stand ("The Seer's Relic", 9545); the Kaliri nests;
 * Zeth'Gor's gryphons ("Zeth'Gor Must Burn!", 10895).
 *
 * Facts from CMaNGOS-tbc's `hellfire_peninsula.cpp` (its points, timers, places and lines), the world DB (paths,
 * texts, spawns) and 2.4.3's Spell.dbc (each spell cast below is there). Done here, as this engine has them not:
 * Aeranas's turn and words (our altar's summon lost its spawn data), Colonel Jules's Darkness Released (39305, not
 * in 2.4.3: a summon of his own), the Prayer Beads (39371, a dummy), Break Kaliri Egg (29395, a script effect), the
 * Living Flare's stacks and its gateway's fires.
 * Not done: Trollbane's Command and Nazgrel's Fervor for the zone (a world state this engine has not).
 */
module dmangos.content.hellfirepeninsula;

import dmangos.scripting;
import std.math : cos, sin, PI;

private enum uint npcGossip = 1, npcQuestGiver = 2;

/// `at` moved `distance` yards toward `angle`.
private Location toward(Location at, float angle, float distance)
{
    return Location(at.x + distance * cos(angle), at.y + distance * sin(angle), at.z, angle);
}

/// Aeranas: summoned at the Haal'eshi Altar under Avruu's spell, he turns on the player; below 30% the spell
/// breaks, he goes home and gives the quest.
@creature("npc_aeranas")
struct Aeranas
{
    // own timers: his words and his turn after his summoning (the world DB's relay 17085), his freedom's beats.
    enum Step : ubyte { speak, turn, free, freeWords }
    Schedule!Step steps;
    bool freed;

    void on(ref CreatureContext me, const ref Spawned e) { steps.after(Step.speak, 4.seconds); }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (freed || me.healthPercentOf(me.self) >= 30)
            return;
        freed = true; // Avruu's magic broken
        me.setFaction(Faction.friendly);
        me.evade();
        steps.after(Step.free, 5.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.speak:
            me.sayText(13_448); // "Avruu's magic... it still controls me. You must fight me, mortal. ..."
            steps.after(Step.turn, 6.seconds);
            break;
        case Step.turn:
            if (!freed)
                me.setFaction(Faction.monster);
            break;
        case Step.free:
            me.npcFlags(npcQuestGiver);
            steps.after(Step.freeWords, 5.seconds);
            break;
        case Step.freeWords: me.sayText(13_447); break; // "Avruu's magic is broken! I'm free once again!"
        }
    }
}

/// The Ancestral Spirit Wolf: walks its path with the player who called it, to Earthcaller Ryga.
@creature("npc_ancestral_wolf")
struct AncestralWolf
{
    enum uint ryga = 17_123;
    Escort escort = { despawnAfterMs: 1000 };

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.castSelf(29_981, triggered: true); // Ancestral Spirit Wolf Buff Timer
        if (me.owner.isPlayer)
            escort.start(me, me.owner, 0);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        switch (escort.reached(me, e) + 1)
        {
        case 1: me.say(-1_000_496); break; // "%s lifts its head into the air, as if listening for something."
        case 3: me.say(-1_000_497); break; // "%s lets out a howl that rings across the mountains to the north ..."
        case 51:
            me.playSound(1018);
            if (const r = me.creatureNearby(ryga, 30))
                me.sayOther(r, -1_000_498); // "Welcome, kind spirit. What has brought you to us?"
            break;
        default: break;
        }
    }
}

/// The Demoniac Scryer: a buttress each 45 seconds (four), a Hellfire Wardling each 15 at it; then it is done, and
/// may possess the player.
@creature("npc_demoniac_scryer")
struct DemoniacScryer
{
    enum uint quest = 10_838, wardling = 22_259, buttress = 22_267;
    // own timers: its buttresses (45 seconds), its wardlings (15).
    enum Step : ubyte { buttress, demon }
    Schedule!Step steps;
    ubyte buttresses;
    bool complete;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        steps.after(Step.buttress, 45.seconds);
        steps.after(Step.demon, 15.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (complete)
            return;
        Location here;
        me.locationOf(me.self, here);
        if (step == Step.demon)
        {
            const at = toward(here, me.random(628) / 100.0f, 5 + me.random(16));
            if (const imp = me.summon(wardling, at, 5000))
            {
                me.castAs(imp, 7741, imp, triggered: true); // Summoned Demon
                me.attack(imp, me.self);
            }
            steps.after(Step.demon, 15.seconds);
            return;
        }
        if (buttresses >= 4)
        {
            complete = true;
            me.castSelf(38_691, triggered: true); // Magic Sucker Device Despawner
            EntityRef[16] found;
            foreach (imp; found[0 .. me.creaturesNearby(wardling, 30, found[])])
                me.despawn(imp);
            return;
        }
        static immutable float[4] angles = [0, 3 * PI / 2, PI / 2, PI];
        ++buttresses;
        auto at = toward(here, angles[buttresses - 1], 5);
        at.orientation = angles[buttresses - 1] + PI; // (facing the scryer)
        if (const b = me.summon(buttress, at, 600_000 - 45_000 * buttresses))
        {
            me.castAs(b, 38_719, b, triggered: true); // Buttress Appearance
            me.castAs(b, 38_721, me.self, triggered: true); // (its channel)
        }
        steps.after(Step.buttress, 45.seconds);
    }

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        me.consume();
        GossipMenu menu;
        if (complete && me.questStatus(e.player, quest) == QuestProgress.incomplete)
            menu.add(GossipIcon.chat, "Yes, Scryer. You may possess me.", 1); // (broadcast 20008)
        me.sendGossip(e.player, complete ? 10_643 : 10_659, menu);
    }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        me.consume();
        me.closeGossip(e.player);
        if (e.action == 1 && complete)
        {
            me.castSpell(38_708, e.player, triggered: true); // Demonaic Visitation
            me.sayText(20_154, e.player); // "Thank you for allowing me to visit, $n. ..."
        }
    }
}

/// The Wounded Blood Elf Pilgrim: led to Falcon Watch, ambushed twice on the way.
@creature("npc_wounded_blood_elf")
struct WoundedBloodElf
{
    enum uint quest = 9375, talonguard = 16_967, windwalker = 16_966, taleris = 17_015;
    Escort escort = { despawnAfterMs: 10_000 };
    // own timers: Taleris Dawngazer's beats as the pilgrim falls at Falcon Watch (the world DB's relay 10028).
    enum Step : ubyte { talerisSpeaks, talerisStands }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.unitFlags(UnitFlag.immuneToNpc);
        me.standState(StandState.stand);
    }

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != quest || escort.active)
            return;
        me.setFaction(EscortFaction.hordeNeutralPassive);
        me.unitFlags(UnitFlag.immuneToNpc, set: false);
        escort.start(me, e.player, e.quest);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        const p = escort.player;
        switch (escort.reached(me, e) + 1)
        {
        case 1: me.say(-1_000_117, p); break; // "Thank you for agreeing to help. Now, let's get out of here, $n!"
        case 14:
            me.faceAngle(3.7f);
            me.say(-1_000_118, p); // "Over there! They're following us!"
            me.summon(talonguard, Location(-983.206f, 4163.884f, 38.01043f, 0.72f), 10_000, me.self);
            me.summon(talonguard, Location(-985.732f, 4157.546f, 43.50933f, 0.80f), 10_000, me.self);
            break;
        case 20:
            me.say(-1_000_119, p); // "Allow me a moment to rest. ..."
            me.standState(StandState.kneel);
            break;
        case 21: me.standState(StandState.stand); break;
        case 22:
            me.say(-1_000_120, p); // "Did you hear something?"
            me.summon(windwalker, Location(-864.001f, 4253.191f, 43.8939f, 5.27f), 10_000, me.self);
            break;
        case 39: me.say(-1_000_121, p); break; // "Falcon Watch, at last! ..."
        case 40: me.standState(StandState.dead); break;
        case 41:
            me.groupQuestEvent(p, quest);
            if (const t = me.creatureNearby(taleris, 20))
            {
                me.standStateOf(t, StandState.kneel);
                steps.after(Step.talerisSpeaks, 3.seconds);
            }
            break;
        default: break;
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        const t = me.creatureNearby(taleris, 20);
        if (!t)
            return;
        if (step == Step.talerisSpeaks)
        {
            me.sayAs(t, 13_388); // "Another pilgrim has arrived! Bring water quickly, or we may lose her!"
            steps.after(Step.talerisStands, 10.seconds);
        }
        else
            me.standStateOf(t, StandState.stand);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (me.random(4) != 0)
            me.say(-1_000_122); // "You won't keep me from getting to Falcon Watch!"
    }

    void on(ref CreatureContext me, const ref Died e) { escort.fail(me); }
}

/// The Fel Guard Hound: told of a Deranged Helboar's death (Tell dog I just died!), it goes to the carcass and
/// leaves a Poodad there.
@creature("npc_fel_guard_hound")
struct FelGuardHound
{
    // own timers: the two seconds between its blood spurt and the poodad.
    enum Step : ubyte { poodad }
    Schedule!Step steps;
    bool busy;

    void on(ref CreatureContext me, const ref Spawned e) { me.reactState(Reaction.passive); }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        Location at;
        if (e.spell != 37_689 || busy || !me.locationOf(e.caster, at))
            return;
        busy = true;
        me.moveNow(at, 1, run: true);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != 1 || !busy)
            return;
        if (me.castSelf(37_692) == ActionResult.ok) // Fake Blood Spurt
            steps.after(Step.poodad, 2.seconds);
        else
            backToOwner(me);
    }

    void on(ref CreatureContext me, Step step)
    {
        me.castSelf(37_688, triggered: true); // Create Poodad
        backToOwner(me);
    }

    private void backToOwner(ref CreatureContext me)
    {
        busy = false;
        if (me.owner)
            me.follow(me.owner);
    }
}

/// Magister Aledis: made to fight by the player's question (the world DB's gossip script), he will not die; below
/// 20% he yields, gives his quest and goes in half a minute.
@creature("npc_magister_aledis")
struct MagisterAledis
{
    static immutable Ability[] abilities = [
        { label: "pyroblast", spell: 33_975, aim: Aim.victim, first: span(10_000, 14_000),
            every: span(18_000, 21_000) },
        { label: "frostNova", spell: 11_831, aim: Aim.self, first: span(3000, 9000), every: span(12_000, 16_000),
          when: check("playerNear") },
        { label: "fireball", spell: 20_823, aim: Aim.victim, first: span(1000), every: span(3000, 4000) },
    ];
    Abilities!abilities casts;
    bool spared;

    private void reset(ref CreatureContext me)
    {
        if (spared)
            return;
        me.combatMovement(on: true);
        me.rangedMode(on: true, 20);
        me.deathPrevention(on: false);
        me.reactState(Reaction.aggressive);
        me.npcFlags(npcGossip);
    }
    void on(ref CreatureContext me, const ref Spawned e) { reset(me); }
    void on(ref CreatureContext me, const ref Reset e) { reset(me); }

    bool playerNear(ref CreatureContext me)
    {
        const p = me.selectTarget(Pick.nearest, PickFilter.player);
        return p && me.distanceTo(p) <= 10;
    }

    void on(ref CreatureContext me, const ref EnteredCombat e) { me.deathPrevention(on: true); }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (spared || me.healthPercentOf(me.self) > 20)
            return;
        spared = true;
        me.setFaction(Faction.friendly);
        me.reactState(Reaction.passive);
        me.evade();
        me.npcFlags(npcQuestGiver);
        me.say(-1_001_172); // "Spare my life! I will tell you about Arelion's secret."
        me.despawn(30_000);
    }
}

/// The Living Flare: grows with each Incandescent Fel Spark slain near it (Fel Flareup), unstable at eight; then at
/// the gateway it blows up, the fires there burn a minute, and its owner's quest is done.
@creature("npc_living_flare")
struct LivingFlare
{
    enum uint quest = 11_516, trigger = 24_959, unstable = 24_958, largeFire = 187_084;
    // own timers: a look each second for the gateway, once unstable; its end four seconds after its blast.
    enum Step : ubyte { look, end }
    Schedule!Step steps;
    ubyte stacks;
    bool going;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.castSelf(44_880, triggered: true); // Living Flare Cosmetic
        me.reactState(Reaction.passive);
        if (me.owner)
            me.follow(me.owner);
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell == 44_877 && stacks < 8) // Living Flare Master
            me.castSelf(44_944, triggered: true); // Fel Flareup
        if (e.spell != 44_944 || ++stacks != 8)
            return;
        me.castSelf(44_943, triggered: true); // Quest - Living Flare - Unstable
        me.changeEntry(unstable);
        me.removeAura(me.self, 44_880);
        me.castSelf(46_196, triggered: true); // Unstable Living Flare Cosmetic
        me.say(-1_001_214); // "%s becomes unstable with brimming energy!"
        steps.after(Step.look, 1.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.end)
            return me.despawn();
        if (going)
            return;
        if (!me.creatureNearby(trigger, 50))
            return cast(void) steps.after(Step.look, 1.seconds);
        going = true;
        me.moveNow(Location(831.892f, 2511.94f, 292.0167f), 1);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != 1 || !going)
            return;
        me.castSelf(44_947, triggered: true); // Quest - Living Flare Complete
        if (me.owner.isPlayer)
            me.questEvent(me.owner, quest);
        me.say(-1_001_215); // "%s releases its energy, engulfing its surroundings in flames!"
        if (const t = me.creatureNearby(trigger, 100))
            me.castAs(t, 44_948, t, triggered: true); // Quest - Living Flare Detonator
        me.castSelf(46_225, triggered: true); // Cosmetic - Huge Explosion - Test
        me.removeAura(me.self, 46_196);
        me.respawnObjectsNear(largeFire, 40, 60);
        steps.after(Step.end, 4.seconds);
    }
}

/// Danath Trollbane and Nazgrel: Magtheridon's head handed in, their words to the zone, and his head on its pike
/// for two hours.
@creature("npc_danath_trollbane", "npc_nazgrel")
struct MagtheridonsFallen
{
    enum uint head = 184_640;
    // own timers: their two lines, two and eight seconds after the quest is handed in.
    enum Step : ubyte { first, second }
    Schedule!Step steps;
    EntityRef hero;
    bool yelling;

    private bool trollbane(ref CreatureContext me) { return me.entryOf(me.self) == 16_819; }

    void on(ref CreatureContext me, const ref QuestRewarded e)
    {
        if (yelling || e.quest != (trollbane(me) ? 11_002 : 11_003))
            return;
        yelling = true;
        hero = e.player;
        steps.after(Step.first, 2.seconds);
        steps.after(Step.second, 8.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.first)
            return cast(void) me.say(trollbane(me) ? -1_000_590 : -1_000_592, hero); // "... Magtheridon has fallen"
        me.say(trollbane(me) ? -1_000_591 : -1_000_593, hero); // "... strike at the fel orcs that remain! ..."
        me.respawnObjectsNear(head, 120, 7200);
        yelling = false;
    }
}

/// The Seer's Relic's vision (event 10745): Vindicator Sedai, unless there already.
@scriptedEvent("npc_vindicator_sedai")
struct SeersVision
{
    void on(ref EventContext c, const ref EventStarted e)
    {
        Location at;
        if (!e.source.isPlayer || !c.locationOf(e.source, at) || c.creatureNear(sedai, at, 100))
            return;
        c.consume();
        c.summon(sedai, Location(211.1362f, 4126.989f, 78.81913f, 2.281034f), 300_000);
    }
}

enum : uint { sedai = 17_404, krun = 17_405, magharEscort = 17_417, laughingSkull = 17_418, sedaiCredit = 17_413,
    sedaisCorpse = 16_852 }

/// Vindicator Sedai's vision: led by two Mag'har, kicked and left, ambushed by fel orcs he fights, then slain by
/// Krun at his own corpse.
@creature("npc_vindicator_sedai")
struct VindicatorSedai
{
    static immutable Ability[] abilities = [
        { label: "holyFire", spell: 17_141, aim: Aim.victim, first: span(25_000), every: span(25_000) },
        { label: "hammer", spell: 13_005, aim: Aim.victim, first: span(15_000), every: span(15_000) },
    ];
    Abilities!abilities casts;
    // own timers: the vision's beats (CMaNGOS-tbc's).
    enum Step : ubyte { kick, escortWords, kneel, escortsLeave, orcs, credit, rise, attack }
    Schedule!Step steps;
    EntityRef[2] escorts, orcs;
    Location corpseAt;
    bool fought;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.defensive);
        static immutable Location[2] from = [Location(216.0346f, 4125.61f, 80.22345f, 3.41032f),
            Location(214.1331f, 4123.221f, 79.6478f, 2.233855f)];
        static immutable Location[2] to = [Location(199.061f, 4142.329f, 75.14999f),
            Location(196.8983f, 4140.25f, 74.4968f)];
        foreach (i; 0 .. 2)
        {
            escorts[i] = me.summon(magharEscort, from[i], 300_000);
            me.moveCreature(escorts[i], to[i], 1);
        }
        me.moveTo(Location(196.6698f, 4143.903f, 74.37656f), 1);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        switch (e.point)
        {
        case 1:
            me.face(escorts[0]);
            steps.after(Step.kick, 2.seconds);
            break;
        case 2:
            me.face(orcs[0]);
            me.say(-1_015_069); // "Fel orcs!"
            steps.after(Step.attack, 1.seconds);
            break;
        case 3:
            if (const k = me.summon(krun, Location(225.445526f, 4120.721191f, 82.345039f, 2.443936f), 60_000))
            {
                me.unitFlagsOf(k, UnitFlag.immuneToNpc);
                me.moveCreature(k, Location(202.904419f, 4138.468262f, 76.176216f), 1, run: true);
            }
            me.say(-1_015_070); // "The cycle of bloodshed is unending... Is there nothing I can do?"
            me.sheath(Sheath.unarmed);
            me.standState(StandState.kneel);
            break;
        default: break;
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.kick:
            me.locationOf(me.self, corpseAt);
            if (const corpse = me.creatureNearby(sedaisCorpse, 10))
            {
                me.locationOf(corpse, corpseAt);
                me.face(corpse);
            }
            me.castAs(escorts[0], 30_460, me.self, triggered: true); // Kick
            steps.after(Step.escortWords, 2.seconds);
            break;
        case Step.escortWords:
            me.sayOther(escorts[1], -1_015_066); // "Do not return, draenei scum. ..."
            steps.after(Step.kneel, 1.seconds);
            break;
        case Step.kneel:
            me.sheath(Sheath.unarmed);
            me.standState(StandState.kneel);
            steps.after(Step.escortsLeave, 1.seconds);
            break;
        case Step.escortsLeave:
            me.moveCreature(escorts[0], Location(218.7385f, 4128.742f, 81.00686f), 2);
            me.moveCreature(escorts[1], Location(219.5054f, 4125.231f, 81.05459f), 2);
            steps.after(Step.orcs, 3.seconds);
            break;
        case Step.orcs:
            orcs[0] = me.summon(laughingSkull, Location(258.168854f, 4109.307617f, 91.63929f, 2.644194f), 60_000);
            orcs[1] = me.summon(laughingSkull, Location(256.429932f, 4105.59082f, 90.982086f, 2.734515f), 60_000);
            foreach (i; 0 .. 2)
            {
                me.attack(orcs[i], escorts[i]);
                me.attack(escorts[i], orcs[i]);
            }
            steps.after(Step.credit, 1.seconds);
            break;
        case Step.credit:
            if (const marker = me.creatureNearby(sedaiCredit, 30))
                if (const p = me.owner)
                {
                    me.killCredit(p, sedaiCredit);
                    me.groupQuestEvent(p, 9545);
                }
            me.say(-1_015_067); // "I've failed... peace is impossible."
            steps.after(Step.rise, 6.seconds);
            break;
        case Step.rise:
            me.standState(StandState.stand);
            me.say(-1_015_068); // "What in the Light's name...?"
            me.moveTo(Location(202.1543f, 4138.074f, 76.15149f), 2);
            break;
        case Step.attack:
            fought = true;
            if (orcs[1])
                me.attack(orcs[1]);
            break;
        }
    }

    void on(ref CreatureContext me, const ref Evaded e)
    {
        if (!fought)
            return;
        me.unitFlags(UnitFlag.immuneToPlayer);
        me.moveTo(corpseAt, 3);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        if (const marker = me.creatureNearby(sedaiCredit, 30))
            me.despawn(marker);
    }
}

/// Krun: walks to the kneeling Sedai, executes him, laughs and goes.
@creature("npc_krun")
struct Krun
{
    // own timers: his words and Execute a second after his arrival, his laugh, his going.
    enum Step : ubyte { execute, laugh, leave }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e) { me.reactState(Reaction.passive); }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == 1)
            me.moveTo(Location(193.358658f, 4149.128906f, 73.768143f), 2);
        else if (e.point == 2)
            steps.after(Step.execute, 1.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.execute:
            me.say(-1_015_071); // "You can die!"
            if (const s = me.creatureNearby(sedai, 15))
                me.castSpell(30_462, s, triggered: true); // Execute Sedai
            steps.after(Step.laugh, 2.seconds);
            break;
        case Step.laugh:
            me.emote(11);
            steps.after(Step.leave, 2.seconds);
            break;
        case Step.leave: me.despawn(); break;
        }
    }
}

/// The Mag'har who led Sedai, and the fel orcs who fall on them: they fight where they are, and go when it ends.
@creature("npc_maghar_escort", "npc_laughing_skull")
struct SedaisVisionFighters
{
    void on(ref CreatureContext me, const ref Spawned e) { me.reactState(Reaction.defensive); }

    void on(ref CreatureContext me, const ref Evaded e)
    {
        if (me.entryOf(me.self) == magharEscort && !me.creatureNearby(laughingSkull, 60))
            me.despawn();
    }
}

/// A Kaliri Nest: broken (Break Kaliri Egg), one of three kaliri comes out of it, and it goes.
@gameObject("go_kaliri_nest")
struct KaliriNest
{
    void on(ref GameObjectContext go, const ref ObjectUsed e)
    {
        const roll = go.random(100);
        const entry = roll < 10 ? 17_034 : roll < 60 ? 17_035 : 17_039; // female (10%), matriarch, male
        go.summon(entry, go.location, 120_000);
    }
}

enum : uint { southTower = 21_182, northTower = 22_401, forgeTower = 22_402, foothillTower = 22_403 }

/// The Smoke Beacon (36374) at one of Zeth'Gor's towers: the nearest bomber marker sends its gryphons.
@spell("spell_summon_smoke_beacon") @spellIds(36_374)
struct SummonSmokeBeacon
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        const t = e.target.entry;
        if (e.effect != 2 || (t != southTower && t != northTower && t != forgeTower && t != foothillTower))
            return;
        if (const marker = s.creatureNearby(e.target, 21_173, 250))
            s.signal(marker, t);
    }
}

/// Zeth'Gor's bomber marker: four gryphons, a second apart, each on one of its kind's paths over the tower.
@creature("npc_credit_marker_they_must_burn")
struct TheyMustBurn
{
    // own timers: its gryphons a second apart.
    enum Step : ubyte { bomber }
    Schedule!Step steps;
    EntityRef tower;
    ubyte sent;

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (tower)
            return;
        tower = me.creatureNearby(e.id, 250);
        sent = 0;
        if (tower)
            steps.after(Step.bomber, 1.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        Location at;
        if (!me.locationOf(tower, at))
            return cast(void)(tower = EntityRef.init);
        uint gryphon, paths;
        switch (tower.entry)
        {
        case southTower: gryphon = 21_170; paths = 4; break;
        case northTower: gryphon = 22_404; paths = 3; break;
        case forgeTower: gryphon = 22_405; paths = 1; break;
        default: gryphon = 22_406; paths = 4; break;
        }
        if (const g = me.summon(gryphon, at, 60_000))
            me.walkPathOf(g, me.random(paths));
        if (++sent < 4)
            steps.after(Step.bomber, 1.seconds);
        else
            tower = EntityRef.init;
    }
}

/// The Smoke Beacon: its smoke, eight puffs a second apart.
@gameObject("go_smoke_beacon")
struct SmokeBeacon
{
    // own timers: its puffs.
    enum Step : ubyte { puff }
    Schedule!Step steps;
    ubyte puffs;

    void on(ref GameObjectContext go, const ref Spawned e) { steps.after(Step.puff, 250.msecs); }

    void on(ref GameObjectContext go, Step step)
    {
        go.customAnim();
        if (++puffs < 8)
            steps.after(Step.puff, 1.seconds);
    }
}

unittest
{
    import dmangos.content.testhost : Driven, creatureRef;

    // A beacon at Zeth'Gor's south tower: four gryphons a second apart, each sent on a path.
    auto m = Driven!(dmangos.content.hellfirepeninsula).make("npc_credit_marker_they_must_burn");
    const tower = creatureRef(southTower);
    m.host.nearby[southTower] = tower;
    m.host.located[tower.guid] = Location(-1152, 2107, 83);
    m.raise(Spawned());
    m.raise(Signal(EntityRef.init, southTower));
    m.tick(4500);
    assert(m.host.did("summon 21170"));
    assert(m.host.did("path of 21170 0")); // (its path: random, here the first)
}
