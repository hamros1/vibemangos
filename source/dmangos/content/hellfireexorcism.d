/**
 * Hellfire Peninsula: Anchorite Barada's exorcism of Colonel Jules ("The Exorcism of Colonel Jules", 10935).
 * Asked, Barada walks to Jules and prays; the demon in Jules answers, rises, vomits and looses darkness at her
 * (Darkness Released, which the Prayer Beads burn with Holy Fire, as they heal her); after their words Barada casts
 * the demon back, Jules lies down again, and he thanks the player (the kill credit). Barada dead, the quest fails.
 *
 * Facts from CMaNGOS-tbc's `npc_anchorite_barada` and `npc_colonel_jules` (its dialogue and its times, places and
 * hooks), the world DB (their paths, texts, menus) and 2.4.3's Spell.dbc. Darkness Released's summon (39305) is
 * not in 2.4.3: Jules summons it himself each two seconds of his threat, three at most (one less each 40 seconds).
 * The option's words are 20396's (the world DB's option points at another line).
 */
module dmangos.content.hellfireexorcism;

import dmangos.scripting;

enum : uint { barada = 22_431, jules = 22_432, darknessReleased = 22_507, foulPurge = 22_506, slimer = 22_505,
    lightningCloud = 22_508 }
private enum uint quest = 10_935;

private enum Act : ubyte
{
    none, walk, waitForBarada, kneel, commands, cloud, falters, threatens, upright, vomits, goesHome, castBack,
    resume,
}

/// A beat of the rite: who speaks (a text, or one of their pool), what is done, and the time to the next.
private struct Beat
{
    Act act;
    int barada;    // her text; 1: one of her pool
    int jules;     // his text; 1: one of his pool
    uint next;     // ms
}

private enum int pool = 1;

private static immutable Beat[] rite = [
    { barada: -1_000_981, next: 2500 },   // "It is time. The rite of exorcism will now commence..."
    { barada: -1_000_982, next: 3000 },   // "Prepare yourself. Do not allow the ritual to be interrupted ..."
    { act: Act.walk, next: 2000 },
    { act: Act.waitForBarada, jules: -1_000_983, next: 20_000 }, // "Keep away. The fool is mine."
    { next: 1500 },                       // (from her arrival at Jules)
    { act: Act.kneel, next: 2500 },
    { act: Act.commands, next: 8000 },
    { act: Act.cloud, next: 2000 },
    { barada: pool, next: 10_000 }, { jules: pool, next: 10_000 },
    { act: Act.falters, next: 2000 },
    { act: Act.threatens, next: 8000 },
    { barada: pool, next: 10_000 }, { barada: pool, next: 10_000 }, { barada: pool, next: 14_000 },
    { barada: pool, next: 24_000 }, { barada: pool, next: 3000 },
    { act: Act.commands, next: 4000 },
    { act: Act.upright, next: 3000 },
    { act: Act.vomits, next: 6000 },
    { jules: pool, next: 10_000 }, { barada: pool, next: 10_000 }, { jules: pool, next: 10_000 },
    { barada: pool, next: 10_000 },
    { jules: -1_000_991, next: 10_000 },  // "I see your ancestors, Anchorite! ..."
    { barada: -1_000_988, next: 10_000 }, // "Be cleansed with Light, human! ..."
    { jules: -1_000_992, next: 10_000 },  // "I will tear your soul into morsels ..."
    { barada: pool, next: 10_000 },
    { act: Act.goesHome, next: 5000 },
    { act: Act.castBack, barada: -1_000_986, next: 3000 }, // "Back! I cast you back... corrupter of faith! ..."
    { act: Act.resume },
];
private enum size_t afterArrival = 4; // the beat her arrival at Jules goes on with

private static immutable int[7] baradaPool = [-1_000_987, -1_015_009, -1_000_989, -1_015_010, -1_000_984,
    -1_015_005, -1_015_007];
private static immutable int[5] julesPool = [-1_000_990, -1_015_006, -1_015_008, -1_015_011, -1_000_985];

private static immutable Location[4] baradaPath = [
    Location(-708.55f, 2748.71f, 101.59f), Location(-710.80f, 2748.05f, 101.59f),
    Location(-706.96f, 2752.71f, 101.59f), Location(-707.21f, 2754.10f, 101.59f, 2.74f)];
private static immutable Location[7] julesPath = [
    Location(-713.75f, 2744.86f, 103.29f), Location(-713.39f, 2748.81f, 103.48f),
    Location(-708.58f, 2748.76f, 103.79f), Location(-708.24f, 2745.67f, 103.73f),
    Location(-710.87f, 2743.91f, 103.43f), Location(-710.50f, 2750.73f, 103.94f),
    Location(-710.21f, 2754.36f, 102.37f, 1.46219f)];

// What Barada tells Jules.
enum Tag julesGossipOff = tag!"exorcism.gossip_off", julesLevitates = tag!"exorcism.levitate",
    julesThreatens = tag!"exorcism.threatens", julesUpright = tag!"exorcism.upright",
    julesVomits = tag!"exorcism.vomits", julesGoesHome = tag!"exorcism.goes_home",
    julesExorcised = tag!"exorcism.exorcised", riteAborted = tag!"exorcism.abort";

/// Anchorite Barada: the rite, its beats and her path.
@creature("npc_anchorite_barada")
struct AnchoriteBarada
{
    // own timers: the rite's beats (CMaNGOS-tbc's dialogue), her thanks' half minute.
    enum Step : ubyte { beat, over }
    Schedule!Step steps;
    EntityRef player, julesRef;
    size_t beat;
    bool inProgress, complete;

    void on(ref CreatureContext me, const ref Spawned e) { me.standState(StandState.kneel); }

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        me.consume();
        GossipMenu menu;
        if (!inProgress && me.questStatus(e.player, quest) == QuestProgress.incomplete)
            menu.add(GossipIcon.chat, "I am ready, Anchorite. Let us begin the exorcism.", 1);
        me.sendGossip(e.player, 10_683, menu);
    }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        me.consume();
        me.closeGossip(e.player);
        if (e.action != 1 || inProgress)
            return;
        julesRef = me.creatureNearby(jules, 15);
        if (!julesRef)
            return;
        inProgress = true;
        complete = false;
        player = e.player;
        me.standState(StandState.stand);
        me.npcFlags(0);
        beat = 0;
        steps.after(Step.beat, 0.seconds);
    }

    /// The Prayer Beads heal her.
    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell == 39_371 && e.caster.isPlayer)
            me.castAs(e.caster, 39_322, me.self, triggered: true); // Heal Barada
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.over)
        {
            complete = false;
            return;
        }
        if (!inProgress)
            return;
        if (!me.alive(player) || me.questStatus(player, quest) != QuestProgress.incomplete)
            return abort(me);
        const b = rite[beat];
        if (b.barada)
            me.say(b.barada == pool ? baradaPool[me.random(baradaPool.length)] : b.barada, player);
        if (b.jules)
            me.sayOther(julesRef, b.jules == pool ? julesPool[me.random(julesPool.length)] : b.jules, player);
        act(me, b.act);
        if (++beat < rite.length)
            steps.after(Step.beat, b.next.msecs);
    }

    private void act(ref CreatureContext me, Act what)
    {
        final switch (what)
        {
        case Act.none, Act.waitForBarada: break;
        case Act.walk: me.moveTo(baradaPath[0], 1); break;
        case Act.kneel: me.standState(StandState.kneel); break;
        case Act.commands:
            me.castSelf(39_277); // Barada commands
            me.standState(StandState.kneel);
            break;
        case Act.cloud:
            me.summon(lightningCloud, Location(-709.8715f, 2756.557f, 113.6571f, 4.747295f), 200_000);
            break;
        case Act.falters:
            me.castSelf(39_278); // Barada falters
            me.standState(StandState.kneel);
            me.signal(julesRef, julesLevitates);
            break;
        case Act.threatens: me.signal(julesRef, julesThreatens); break;
        case Act.upright: me.signal(julesRef, julesUpright); break;
        case Act.vomits: me.signal(julesRef, julesVomits); break;
        case Act.goesHome: me.signal(julesRef, julesGoesHome); break;
        case Act.castBack:
            me.removeAura(me.self, 39_277);
            me.removeAura(me.self, 39_278);
            break;
        case Act.resume:
            me.standState(StandState.stand);
            me.moveTo(baradaPath[2], 3);
            break;
        }
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        switch (e.point)
        {
        case 1: me.moveTo(baradaPath[1], 2); break;
        case 2: // at Jules: her prayer begins
            me.face(julesRef);
            me.signal(julesRef, julesGossipOff);
            if (beat <= afterArrival)
            {
                steps.cancel(Step.beat);
                beat = afterArrival;
                steps.after(Step.beat, 0.seconds);
            }
            break;
        case 3: me.moveTo(baradaPath[3], 4); break;
        case 4: // back at her place: done
            me.face(julesRef);
            me.castSelf(39_321, triggered: true); // Heal Self
            me.standState(StandState.kneel);
            me.restoreNpcFlags();
            inProgress = false;
            complete = true;
            me.signal(julesRef, julesExorcised);
            steps.after(Step.over, 30.seconds);
            break;
        default: break;
        }
    }

    private void abort(ref CreatureContext me)
    {
        inProgress = false;
        steps.cancel(Step.beat);
        me.signal(julesRef, riteAborted);
        me.despawn(); // (back at her respawn, as she was)
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        if (!inProgress)
            return;
        inProgress = false;
        me.signal(julesRef, riteAborted);
        me.failQuest(player, quest);
    }
}

/// Colonel Jules: the demon's part in the rite, its darkness, and his thanks.
@creature("npc_colonel_jules")
struct ColonelJules
{
    // own timers: his darkness each two seconds of his threat (39305, not in 2.4.3) and its decay each 40; his thanks'
    // half minute.
    enum Step : ubyte { darkness, decay, thanked }
    Schedule!Step steps;
    ubyte darkness;
    bool looping, home, exorcised;

    void on(ref CreatureContext me, const ref Spawned e) { reset(me); }

    private void reset(ref CreatureContext me)
    {
        despawnSummons(me);
        darkness = 0;
        looping = home = false;
        me.flying(on: false);
        me.restoreNpcFlags();
        steps.cancel(Step.darkness);
        steps.after(Step.decay, 40.seconds);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        Location here;
        me.locationOf(me.self, here);
        if (e.id == julesGossipOff)
        {
            exorcised = false; // (a new rite)
            me.npcFlags(0);
        }
        else if (e.id == julesLevitates)
        {
            me.flying(on: true);
            me.moveTo(Location(here.x, here.y, here.z + 2), 10);
        }
        else if (e.id == julesThreatens)
        {
            me.castSelf(39_284, triggered: true); // Jules threatens
            steps.after(Step.darkness, 2.seconds);
        }
        else if (e.id == julesUpright)
        {
            me.interrupt();
            me.removeAura(me.self, 39_283);
            me.castSelf(39_294); // Jules goes upright
            me.castSelf(39_306, triggered: true); // Jules releases darkness
        }
        else if (e.id == julesVomits)
        {
            me.castSelf(39_295, triggered: true); // Jules vomits
            looping = true;
            me.moveTo(julesPath[0], 101);
        }
        else if (e.id == julesGoesHome)
        {
            despawnSummons(me);
            foreach (aura; [39_295u, 39_284u, 39_306u])
                me.removeAura(me.self, aura);
            looping = false;
            home = true;
            me.moveTo(julesPath[4], 105);
        }
        else if (e.id == julesExorcised)
        {
            exorcised = true;
            steps.after(Step.thanked, 30.seconds);
        }
        else if (e.id == riteAborted)
        {
            exorcised = false;
            foreach (aura; [39_295u, 39_284u, 39_306u, 39_294u])
                me.removeAura(me.self, aura);
            reset(me);
            me.moveTo(julesPath[6], 107);
            home = true;
        }
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == 10)
            me.faceAngle(3.1f);
        else if (looping && e.point >= 101 && e.point <= 105)
            me.moveTo(julesPath[e.point == 105 ? 0 : e.point - 100], e.point == 105 ? 101 : e.point + 1);
        else if (home && (e.point == 105 || e.point == 106))
            me.moveTo(julesPath[e.point - 100], e.point + 1);
        else if (home && e.point == 107)
        {
            me.flying(on: false);
            me.faceAngle(1.46213f);
            me.removeAura(me.self, 39_294);
            me.castSelf(39_283, triggered: true); // Jules goes prone
            reset(me);
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.decay)
        {
            if (darkness)
                --darkness;
            steps.after(Step.decay, 40.seconds);
            return;
        }
        if (step == Step.thanked)
        {
            exorcised = false;
            return;
        }
        if (!me.hasAura(me.self, 39_284))
            return;
        steps.after(Step.darkness, 2.seconds);
        const b = me.creatureNearby(barada, 15);
        if (darkness >= 3 || !b)
            return;
        Location here;
        me.locationOf(me.self, here);
        const angle = me.random(628) / 100.0f;
        import std.math : cos, sin;
        const at = Location(here.x + 4 * cos(angle), here.y + 4 * sin(angle), here.z - 2, angle);
        if (const d = me.summon(darknessReleased, at, 60_000, b))
            ++darkness;
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        if (e.summoned.entry == darknessReleased && darkness)
            --darkness;
    }

    private void despawnSummons(ref CreatureContext me)
    {
        static immutable uint[4] summoned = [darknessReleased, foulPurge, slimer, lightningCloud];
        EntityRef[16] found;
        foreach (entry; summoned)
            foreach (one; found[0 .. me.creaturesNearby(entry, 40, found[])])
                me.despawn(one);
    }

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        me.consume();
        GossipMenu none;
        const status = me.questStatus(e.player, quest);
        if (status == QuestProgress.complete)
            return me.sendGossip(e.player, 10_706, none);
        if (status != QuestProgress.incomplete)
            return me.sendGossip(e.player, 10_707, none);
        if (!me.creatureNearby(barada, 15))
            return me.closeGossip(e.player);
        if (!exorcised)
            return me.sendGossip(e.player, 10_707, none);
        me.killCredit(e.player, jules);
        me.sendGossip(e.player, 10_706, none);
    }
}

/// The Ritual Prayer Beads (39371, a dummy): at Barada a heal, at the darkness and its purges Holy Fire.
@spell("spell_ritual_prayer_beads") @spellIds(39_371)
struct RitualPrayerBeads
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.target.entry == darknessReleased || e.target.entry == foulPurge)
            s.castSpell(e.caster, 39_323, e.target); // Holy Fire
    }
}
