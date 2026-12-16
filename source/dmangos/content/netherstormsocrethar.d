/**
 * Netherstorm, Socrethar's Seat: the Deathblow to the Legion (10409). A player on the quest at the seat calls
 * Adyen the Lightwarden, Exarch Orelis and Anchorite Karja; asked, they walk up to Socrethar (the Wrath Lords step
 * aside a minute), offer him his chance to repent, and meet Kaylaan the Lost, turned; Socrethar empowers him and he
 * fights them; brought down, he stuns them all (Kaylan's Wrath) and High Priestess Ishanah comes; she offers herself
 * for him, Socrethar strikes her down, Kaylaan turns back, raises her and is struck down himself; then Socrethar
 * fights them, and his death is the quest's event. Adyen's death fails it.
 *
 * Facts from CMaNGOS-tbc's `netherstorm.cpp` (`at_socrethar_seat`, `npc_adyen_the_lightwarden`, `npc_kaylaan_the_lost`:
 * places, beats, lines; its spell code for Wrath of Socrethar and Cancel Power of the Legion), the world DB (the
 * paths of Adyen, Kaylaan, Ishanah and the Wrath Lords; texts) and 2.4.3's Spell.dbc (each spell cast below is there).
 * Done here, as this engine has them not: Wrath of Socrethar's dummy (35598, 35600: its target feigns death,
 * Permanent Feign Death), Cancel Power of the Legion's (35597), Resurrection lifting Ishanah's feigned death, Adyen's
 * menu by Socrethar's state (the database's instance condition 8215 on a continent). Done otherwise: CMaNGOS-tbc's
 * menu shows its texts the wrong way about (Socrethar alive: the "skirmish" text and the option); here alive gives
 * "It is time to face Socrethar" and the option. Orelis and Karja walk with Adyen to their places rather than follow
 * him, and keep their quests; Ishanah walks her path point by point (no script of her own); Socrethar's and the
 * Wrath Lords' gestures and turns are not played (no script call for another's emote or facing); the credit and the
 * failure go to the player and those near on the quest; Adyen's leash is not lifted.
 */
module dmangos.content.netherstormsocrethar;

import dmangos.scripting;

enum Tag deathblowBegins = tag!"netherstorm.deathblow_begins", kaylaanArrived = tag!"netherstorm.kaylaan_arrived",
    kaylaanStep = tag!"netherstorm.kaylaan_step", kaylaanSpoke = tag!"netherstorm.kaylaan_spoke",
    kaylaanYields = tag!"netherstorm.kaylaan_yields", kaylaanToIshanah = tag!"netherstorm.kaylaan_to_ishanah",
    kaylaanAtIshanah = tag!"netherstorm.kaylaan_at_ishanah";

private enum uint quest = 10_409, adyenEntry = 18_537, ishanahEntry = 18_538, orelisEntry = 19_466,
    karjaEntry = 19_467, socretharEntry = 20_132, kaylaanEntry = 20_794, wrathLord = 20_929;
private enum uint feignDeath = 29_266, powerOfTheLegion = 35_596;

/// A player's guid is its low part only (`EntityRef.isPlayer`): it fits a signal's value.
private int carry(EntityRef player) { return cast(int) cast(uint) player.guid; }

/// Socrethar's Seat: a player on the quest calls Adyen, unless he is already there.
@areaTrigger("at_socrethar_seat")
struct AtSocretharSeat
{
    void on(ref AreaTriggerContext c, const ref TriggerEntered e)
    {
        if (c.questStatus(e.player, quest) != QuestProgress.incomplete || c.creatureNear(adyenEntry, e.at, 300))
            return;
        if (const adyen = c.summon(adyenEntry, Location(4805.796f, 3774.112f, 210.6172f, 5.550147f), 3_600_000))
            c.signal(adyen, deathblowBegins, carry(e.player));
    }
}

/**
 * Adyen the Lightwarden at the seat (the one in Shattrath keeps his menu): he leads the Deathblow, and speaks and acts
 * for those in it with no script of their own (Socrethar, Orelis, Karja, Ishanah).
 */
@creature("npc_adyen_the_lightwarden")
struct AdyenTheLightwarden
{
    static immutable Ability[] abilities = [
        { label: "hammer", spell: 13_005, aim: Aim.victim, first: span(20_000), every: span(30_000) },
        { label: "crusaderStrike", spell: 14_518, aim: Aim.victim, first: span(10_000), every: span(15_000) },
    ];
    Abilities!abilities casts;
    // own timers: the Deathblow's beats (CMaNGOS-tbc's), and a look each second at Socrethar in his last fight.
    enum Step : ubyte
    {
        repentAnswer, faith, meet, kaylaanSteps, hate2, hate3, adyen, clear, empower, slay, kaylaanYes,
        kneel, offer1, offer2, refuse, wrath, turn, raise, lifted, sickening, wrath2, fight, watch,
    }
    Schedule!Step steps;
    EntityRef player, orelis, karja, kaylaan, ishanah;
    ubyte ishanahPoint;
    bool atSeat, started, over;

    private EntityRef socrethar(ref CreatureContext me) { return me.creatureNearby(socretharEntry, 250); }

    void on(ref CreatureContext me, const ref Signal e)
    {
        switch (e.id)
        {
        case deathblowBegins:
            if (atSeat)
                return;
            atSeat = true;
            player = EntityRef(cast(uint) e.value);
            me.setFaction(EscortFaction.neutralNeutralActive);
            me.npcFlags(1);
            orelis = me.summon(orelisEntry, Location(4804.807f, 3775.562f, 210.6171f, 5.532694f), 3_600_000);
            karja = me.summon(karjaEntry, Location(4803.637f, 3773.844f, 210.6176f, 5.602507f), 3_600_000);
            me.setFactionOf(orelis, EscortFaction.neutralNeutralActive);
            me.setFactionOf(karja, EscortFaction.neutralNeutralActive);
            break;
        case kaylaanArrived:
            me.sayOther(orelis, -1_001_258, player); // "How... how could you?!"
            steps.after(Step.kaylaanSteps, 6500.msecs);
            break;
        case kaylaanSpoke: steps.after(Step.hate2, 9.seconds); break;
        case kaylaanYields: ishanahComes(me); break;
        case kaylaanAtIshanah: steps.after(Step.raise, 1.seconds); break;
        default: break;
        }
    }

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        if (!atSeat)
            return; // (Shattrath's Adyen: his own menu)
        me.consume();
        const s = socrethar(me);
        const ready = s && me.alive(s) && !started;
        GossipMenu menu;
        if (ready)
            menu.add(GossipIcon.chat, "I'm ready, Adyen.", 1); // (broadcast 18591)
        // "It is time to face Socrethar, $N. Are you ready?" / "It looks like there's a skirmish up ahead, $n. ..."
        me.sendGossip(e.player, ready ? 10_210 : 10_268, menu, withQuests: false);
        if (!s || !me.alive(s))
            leave(me, 10_000);
    }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        if (!atSeat)
            return;
        me.consume();
        me.closeGossip(e.player);
        if (e.action == 1)
            start(me);
    }

    private void start(ref CreatureContext me)
    {
        const s = socrethar(me);
        if (started || !s || !me.alive(s))
            return;
        started = true;
        me.unitFlagsOf(s, UnitFlag.immuneToPlayer);
        me.setFaction(EscortFaction.neutralFriendActive);
        me.setFactionOf(orelis, EscortFaction.neutralFriendActive);
        me.setFactionOf(karja, EscortFaction.neutralFriendActive);
        me.moveCreature(orelis, Location(4923.0f, 3837.0f, 211.5f), 1);
        me.moveCreature(karja, Location(4924.5f, 3832.5f, 211.5f), 1);
        // The two Wrath Lords in the way step aside a minute (their paths: 1 and 2).
        static immutable Location[2] lordsAt = [Location(4888.8f, 3778.5f, 207.0f), Location(4854.9f, 3821.9f, 207.1f)];
        EntityRef[12] lords;
        const n = me.creaturesNearby(wrathLord, 150, lords[]);
        foreach (uint path, at; lordsAt)
        {
            EntityRef nearest;
            float best = 25;
            foreach (l; lords[0 .. n])
            {
                Location there;
                if (me.locationOf(l, there) && there.distanceSq(at) < best)
                {
                    best = there.distanceSq(at);
                    nearest = l;
                }
            }
            if (nearest)
                me.walkPathOf(nearest, path + 1);
        }
        me.walkPath(1);
        me.npcFlags(0);
    }

    void on(ref CreatureContext me, const ref WaypointReached e)
    {
        if (e.path != 1 || e.point != 8 || !started)
            return;
        me.follow(EntityRef.init); // (his walk ends)
        // "We're here for you, lost brother. It is custom to offer you a chance to repent ..."
        me.say(-1_001_254, player);
        steps.after(Step.repentAnswer, 6500.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        const s = socrethar(me);
        final switch (step)
        {
        case Step.repentAnswer:
            me.sayOther(s, -1_001_255, player); // "Do not make me laugh. Is this the mighty Aldor army ..."
            steps.after(Step.faith, 6500.msecs);
            break;
        case Step.faith:
            me.say(-1_001_256, player); // "We may be few, Socrethar, but our faith is strong. ..."
            kaylaan = me.summon(kaylaanEntry, Location(4955.793f, 3926.349f, 208.391f, 4.570264f), 3_600_000);
            steps.after(Step.meet, 6500.msecs);
            break;
        case Step.meet:
            me.sayOther(s, -1_001_257, player); // "Yes, let us settle this. Before we begin, however, ..."
            break;
        case Step.kaylaanSteps: me.signal(kaylaan, kaylaanStep); break;
        case Step.hate2:
            me.sayOther(kaylaan, -1_001_260, player); // "I turned that hate on the Illidari and the Burning Legion..."
            steps.after(Step.hate3, 9.seconds);
            break;
        case Step.hate3:
            me.sayOther(kaylaan, -1_001_261, player); // "Once the hatred in my heart became focused, ..."
            steps.after(Step.adyen, 6.seconds);
            break;
        case Step.adyen:
            me.say(-1_001_262, player); // "Socrethar is clouding your mind, Kaylaan! You do not mean these words! ..."
            steps.after(Step.clear, 7.seconds);
            break;
        case Step.clear:
            me.sayOther(kaylaan, -1_001_263, player); // "You are wrong, Adyen. My mind has never been clearer."
            steps.after(Step.empower, 6.seconds);
            break;
        case Step.empower:
            me.castAs(s, powerOfTheLegion, kaylaan);
            steps.after(Step.slay, 3500.msecs);
            break;
        case Step.slay:
            me.sayOther(s, -1_001_264, player); // "Slay these dogs, Kaylaan! Earn your place in the Burning Legion!"
            me.setFactionOf(kaylaan, Faction.monster);
            Location at;
            me.attack(kaylaan, me.locationOf(player, at) ? player : me.self);
            const EntityRef[3] team = [me.self, orelis, karja];
            foreach (who; team)
                me.attack(who, kaylaan);
            break;
        case Step.kaylaanYes:
            me.sayOther(kaylaan, -1_001_266, player); // "Yes... master."
            break;
        case Step.kneel:
            me.standStateOf(kaylaan, StandState.kneel);
            steps.after(Step.offer1, 500.msecs);
            break;
        case Step.offer1:
            me.sayOther(ishanah, -1_001_268, kaylaan); // "The Light wants its lost son back, Socrethar."
            steps.after(Step.offer2, 7.seconds);
            break;
        case Step.offer2:
            me.sayOther(ishanah, -1_001_269, player); // "I offer myself in exchange. ..."
            steps.after(Step.refuse, 7500.msecs);
            break;
        case Step.refuse:
            me.sayOther(s, -1_001_270, player); // "You foolish old hag... Why would I do that ..."
            steps.after(Step.wrath, 3.seconds);
            break;
        case Step.wrath:
            me.castAs(s, 35_598, ishanah); // Wrath of Socrethar
            steps.after(Step.turn, 7500.msecs);
            break;
        case Step.turn:
            me.castAs(kaylaan, 35_597, kaylaan, triggered: true); // Cancel Power of the Legion
            me.sayOther(kaylaan, -1_001_271, player); // "No! What have I done?"
            me.setFactionOf(kaylaan, EscortFaction.neutralFriendPassive);
            me.standStateOf(kaylaan, StandState.stand);
            me.signal(kaylaan, kaylaanToIshanah);
            break;
        case Step.raise:
            me.castAs(kaylaan, 35_599, ishanah); // Resurrection
            steps.after(Step.lifted, 4500.msecs);
            steps.after(Step.sickening, 6.seconds);
            break;
        case Step.lifted: me.removeAura(ishanah, feignDeath); break;
        case Step.sickening:
            me.sayOther(s, -1_001_273, kaylaan); // "Oh, please! This is sickening; ..."
            steps.after(Step.wrath2, 6.seconds);
            break;
        case Step.wrath2:
            me.castAs(s, 35_600, kaylaan); // Wrath of Socrethar
            steps.after(Step.fight, 3500.msecs);
            break;
        case Step.fight:
            me.unitFlagsOf(s, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            me.attack(s, ishanah);
            const EntityRef[3] team = [me.self, orelis, karja];
            foreach (who; team)
                me.attack(who, s);
            steps.every(Step.watch, 1.seconds);
            break;
        case Step.watch:
            if (s && me.alive(s))
                return;
            steps.clear();
            end(me);
            break;
        }
    }

    /// Kaylaan brought down and home: Ishanah comes, and Socrethar urges him on.
    private void ishanahComes(ref CreatureContext me)
    {
        ishanah = me.summon(ishanahEntry, ishanahPath[0], 3_600_000);
        me.setFactionOf(ishanah, EscortFaction.neutralNeutralActive);
        me.unitFlagsOf(ishanah, UnitFlag.immuneToNpc);
        ishanahPoint = 1;
        me.moveCreature(ishanah, ishanahPath[1], 1, run: true);
        me.sayOther(socrethar(me), -1_001_265, kaylaan); // "What are you waiting for? Finish them, young one. ..."
        steps.after(Step.kaylaanYes, 7.seconds);
    }

    static immutable Location[8] ishanahPath = [Location(4866.2f, 3799.02f, 199.141f, 0.4680258f),
        Location(4881.33f, 3806.67f, 198.982f), Location(4894.2f, 3814.93f, 205.527f),
        Location(4909.89f, 3824.38f, 211.524f), Location(4923.28f, 3827.54f, 211.499f),
        Location(4933.63f, 3830.12f, 211.443f), Location(4935.65f, 3831.15f, 211.486f),
        Location(4940.16f, 3835.83f, 211.487f)];

    void on(ref CreatureContext me, const ref SummonedArrived e)
    {
        if (e.summoned != ishanah || over)
            return;
        if (++ishanahPoint < ishanahPath.length) // she walks from her seventh point
            return cast(void) me.moveCreature(ishanah, ishanahPath[ishanahPoint], ishanahPoint,
                run: ishanahPoint < 7);
        me.unitFlagsOf(ishanah, UnitFlag.immuneToNpc, set: false);
        me.sayOther(kaylaan, -1_001_267, player); // "Teacher..."
        steps.after(Step.kneel, 6.seconds);
    }

    private void end(ref CreatureContext me)
    {
        if (over)
            return;
        over = true;
        forEachOnQuest(me, (p) { me.groupQuestEvent(p, quest); });
        leave(me, 60_000);
    }

    private void forEachOnQuest(ref CreatureContext me, scope void delegate(EntityRef p) act)
    {
        EntityRef[40] near;
        foreach (p; near[0 .. me.playersNear(150, near[])])
            if (me.questStatus(p, quest) == QuestProgress.incomplete)
                act(p);
    }

    private void leave(ref CreatureContext me, uint ms)
    {
        const EntityRef[4] others = [orelis, karja, ishanah, kaylaan];
        foreach (who; others)
            if (who)
                me.despawn(who, ms);
        me.despawn(ms);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        if (!atSeat || over)
            return;
        over = true;
        steps.clear();
        forEachOnQuest(me, (p) { me.failQuest(p, quest); });
        if (const s = socrethar(me))
        {
            me.unitFlagsOf(s, UnitFlag.immuneToPlayer, set: false);
            me.unitFlagsOf(s, UnitFlag.immuneToNpc);
        }
        const EntityRef[4] others = [orelis, karja, ishanah, kaylaan];
        foreach (who; others)
            if (who)
                me.despawn(who);
    }
}

/**
 * Kaylaan the Lost: walks down to Socrethar and kneels; steps up to speak; empowered, he fights (Heal, Avenger's
 * Shield, Holy Slam, Burning Light) and cannot die: brought down, he stuns all near (Kaylan's Wrath) and goes back.
 * Turned again, he goes to Ishanah, shields himself and raises her.
 */
@creature("npc_kaylaan_the_lost")
struct KaylaanTheLost
{
    static immutable Ability[] abilities = [
        { label: "heal", spell: 37_569, aim: Aim.self, first: span(0), every: span(15_000), when: healthBelow(50) },
        { label: "avengersShield", spell: 37_554, aim: Aim.victim, first: span(0), every: span(15_000),
          when: check("shieldRange") },
        { label: "holySlam", spell: 37_572, aim: Aim.victim, first: span(10_000), every: span(30_000) },
        { label: "burningLight", spell: 37_552, aim: Aim.victim, first: span(2000), every: span(15_000) },
    ];
    Abilities!abilities casts;
    bool yielded, home;

    bool shieldRange(ref CreatureContext me)
    {
        const d = me.distanceTo(me.victim);
        return d >= 8 && d <= 30;
    }

    private EntityRef adyen(ref CreatureContext me) { return me.creatureNearby(adyenEntry, 150); }

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.spellList(uint.max);
        me.deathPrevention(on: true);
        me.walkPath(1);
    }

    void on(ref CreatureContext me, const ref WaypointReached e)
    {
        if (e.path != 1 || e.point != 6)
            return;
        me.follow(EntityRef.init);
        me.standState(StandState.kneel);
        me.signal(adyen(me), kaylaanArrived);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == kaylaanStep)
        {
            me.standState(StandState.stand);
            me.moveTo(Location(4940.221f, 3847.434f, 211.5027f), 1);
        }
        else if (e.id == kaylaanToIshanah)
            me.moveTo(Location(4941.518f, 3837.293f, 211.5089f), 2);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == 1)
        {
            // "My heart has been filled with hate since our sworn enemies were allowed into our city. ..."
            me.say(-1_001_259);
            me.faceAngle(3.837011f);
            me.signal(adyen(me), kaylaanSpoke);
        }
        else if (e.point == 2)
        {
            me.castSelf(13_874, triggered: true); // Divine Shield
            me.say(-1_001_272); // "Light grant me strength!"
            me.signal(adyen(me), kaylaanAtIshanah);
        }
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (yielded || ulong(e.amount) + 1 < me.healthOf(me.self))
            return;
        yielded = true;
        me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
        me.castSelf(35_614, triggered: true); // Kaylan's Wrath
        me.evade();
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        if (!yielded || home)
            return;
        home = true;
        me.signal(adyen(me), kaylaanYields);
    }
}

/// Wrath of Socrethar (35598 at Ishanah, 35600 at Kaylaan): its target feigns death.
@spell("spell_wrath_of_socrethar") @spellIds(35_598, 35_600)
struct WrathOfSocrethar
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.target)
            s.castSpell(e.target, feignDeath, e.target); // Permanent Feign Death
    }
}

/// Cancel Power of the Legion (35597): Kaylaan is himself again.
@spell("spell_cancel_power_of_the_legion") @spellIds(35_597)
struct CancelPowerOfTheLegion
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.target)
            s.removeAura(e.target, powerOfTheLegion);
    }
}
