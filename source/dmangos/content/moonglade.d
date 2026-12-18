/**
 * Moonglade: "Nightmare Manifests" (8736). Keeper Remulos leads the player to the lake shore and
 * conjures a rift; Eranikus, Tyrant of the Dream, comes out of it and sends the Nightmare's
 * phantasms at Nighthaven, the Nighthaven defenders against them; then he lands and fights. Worn
 * down, Tyrande Whisperwind and the priestesses of Elune come, and at a fifth of his health he is
 * redeemed: the quest is done.
 */
module dmangos.content.moonglade;

import dmangos.scripting;

/// Signals between Remulos and Eranikus.
struct Nightmare
{
    enum Tag stopWaves = tag!"moonglade.nightmare.stop_waves";
    enum Tag redeemed = tag!"moonglade.nightmare.redeemed";
    enum Tag remulosFell = tag!"moonglade.nightmare.remulos_fell";
}

/// Creatures and places of the event.
private enum : uint
{
    remulos = 11_832,
    eranikusTyrant = 15_491,
    eranikusRedeemed = 15_628,
    nightmarePhantasm = 15_629,
    tyrande = 15_633,
    elunePriestess = 15_634,
    nighthavenDefender = 15_495,
}

private static immutable Location[4] eranikusAt = [
    Location(7881.72f, -2651.23f, 493.29f, 0.40f), // where he comes
    Location(7929.86f, -2574.88f, 505.35f),        // over the village
    Location(7912.98f, -2568.99f, 488.71f),        // where he lands to fight
    Location(7906.57f, -2565.63f, 488.39f),        // redeemed
];
private static immutable Location[3] tyrandeAt = [
    Location(7948.89f, -2575.58f, 490.05f, 3.03f), // where she comes
    Location(7888.32f, -2566.25f, 487.02f),        // where she heals
    Location(7901.83f, -2565.24f, 488.04f),        // before Eranikus
];

/**
 * Keeper Remulos: leads the player to the shore, talks with Eranikus, and holds Nighthaven against
 * the phantasms, wave after wave, with the defenders; Healing Touch, Rejuvenation, Regrowth and
 * Starfire in a fight.
 */
@creature("npc_keeper_remulos")
struct KeeperRemulos
{
    enum uint questNightmareManifests = 8736, factionCenarionCircle = 996, maxShadows = 3, maxDefenders = 10,
        maxWaves = 10, pvpFlag = 0x1000;
    enum : uint { spellHealingTouch = 23_381, spellRegrowth = 20_665, spellRejuvenation = 20_664,
        spellStarfire = 21_668,
        spellDragonHover = 18_430 }
    enum : int
    {
        sayIntro1 = -1_000_669, sayIntro2 = -1_000_670, sayIntro3 = -1_000_671, sayIntro4 = -1_000_672,
        sayIntro5 = -1_000_673,
        emoteSummonEranikus = -1_000_674, sayEranikusSpawn = -1_000_675, sayTaunt1 = -1_000_676,
        emoteEranikusLaugh = -1_000_677,
        sayEranikusTaunt2 = -1_000_678, sayTaunt3 = -1_000_679, sayEranikusTaunt4 = -1_000_680,
        emoteEranikusAttack = -1_000_681,
        sayDefend1 = -1_000_682, sayDefend2 = -1_000_683, sayEranikusShadows = -1_000_684, sayDefend3 = -1_000_685,
        sayEranikusAttack1 = -1_000_686, sayOutro1 = -1_000_704, sayOutro2 = -1_000_705,
    }

    /// What a line of the scene does besides being said.
    enum Act : ubyte { none, intro3, conjure, eranikusComes, flyOff, faceEranikus, holdTheVillage }
    /// A line: who says it (Remulos, or Eranikus), what it does, and the next after `delayMs` (0: the scene waits).
    static struct Line
    {
        int text;
        bool byEranikus;
        Act act;
        uint delayMs;
    }

    private static immutable Line[] scene = [
        Line(0, false, Act.intro3, 14_000),
        Line(sayIntro4, false, Act.none, 12_000),
        Line(sayIntro5, false, Act.none, 5000),
        Line(0, false, Act.conjure, 13_000),
        Line(sayEranikusSpawn, true, Act.eranikusComes, 11_000),
        Line(sayTaunt1, false, Act.none, 5000),
        Line(emoteEranikusLaugh, true, Act.none, 3000),
        Line(sayEranikusTaunt2, true, Act.none, 10_000),
        Line(sayTaunt3, false, Act.none, 12_000),
        Line(sayEranikusTaunt4, true, Act.none, 6000),
        Line(emoteEranikusAttack, true, Act.none, 7000),
        Line(0, false, Act.flyOff, 0),                         // 11: on to the village
        Line(sayDefend2, false, Act.faceEranikus, 6000),       // 12: at the village
        Line(sayEranikusShadows, true, Act.none, 4000),
        Line(sayDefend3, false, Act.holdTheVillage, 0),
    ];
    enum size_t atTheVillage = 12;

    private static immutable Location[6] shadowsAt = [
        Location(7832.78f, -2604.57f, 489.29f), Location(7826.68f, -2538.46f, 489.30f),
        Location(7811.48f, -2573.20f, 488.49f),
        Location(7888.32f, -2566.25f, 487.02f), Location(7946.12f, -2577.10f, 489.97f),
        Location(7963.00f, -2492.03f, 487.84f),
    ];
    private static immutable Location[2] defendersAt = [Location(7868.226f, -2556.95f, 487.07f),
        Location(7867.39f, -2578.96f, 486.95f)];

    enum Step : ubyte { line, wave, heal, starfire, outro, watch }
    Schedule!Step steps;
    Escort escort = { despawnAfterMs: 3000 }; // (time for `Step.watch` to send Eranikus off)
    size_t next;
    ubyte waves, outro;
    bool firstWave;
    EntityRef eranikus;
    EntityRef[maxDefenders] defenders;

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != questNightmareManifests || escort.active)
            return;
        next = waves = outro = 0;
        firstWave = true;
        eranikus = EntityRef.init;
        defenders[] = EntityRef.init;
        escort.start(me, e.player, e.quest, true);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        const point = escort.reached(me, e);
        if (point == uint.max)
            return;
        switch (point + 1)
        {
        case 1:
            me.say(sayIntro1, escort.player);
            me.unitFlags(pvpFlag); // friendly players' spells may reach him now
            break;
        case 2:
            me.say(sayIntro2);
            break;
        case 14:
            escort.paused = true;
            next = 0;
            steps.after(Step.line, 1.msecs);
            break;
        case 18:
            escort.paused = true;
            next = atTheVillage;
            steps.after(Step.line, 1.msecs);
            break;
        case 19:
            escort.paused = true;
            break;
        default:
            break;
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.line:
            if (next >= scene.length)
                return;
            const line = scene[next++];
            if (line.text)
            {
                if (line.byEranikus)
                    me.sayOther(eranikus, line.text);
                else
                    me.say(line.text);
            }
            act(me, line.act);
            if (line.delayMs)
                steps.after(Step.line, line.delayMs.msecs);
            break;
        case Step.wave:
            wave(me);
            break;
        case Step.heal:
            if (!me.inCombat)
                return;
            static immutable uint[3] heals = [spellHealingTouch, spellRejuvenation, spellRegrowth];
            me.castSelf(heals[me.random(3)]);
            steps.after(Step.heal, 10.seconds);
            break;
        case Step.starfire:
            if (!me.inCombat)
                return;
            const target = me.randomTarget();
            steps.after(Step.starfire, target && me.castSpell(spellStarfire, target) == ActionResult.ok ? 20.seconds
                : 2.seconds);
            break;
        case Step.watch:
            if (escort.active)
                break;
            // The escort failed, and he goes alive: Eranikus is not to stay over the lake.
            steps.clear();
            me.signal(eranikus, Nightmare.remulosFell);
            break;
        case Step.outro:
            if (outro++ == 0)
            {
                me.say(sayOutro1);
                steps.after(Step.outro, 3.seconds);
            }
            else
            {
                me.say(sayOutro2);
                escort.active = false;
                me.despawn(3000);
            }
            break;
        }
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.heal, 10.seconds);
        steps.after(Step.starfire, 25.seconds);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.from != eranikus)
            return;
        if (e.id == Nightmare.stopWaves)
            steps.cancel(Step.wave);
        else if (e.id == Nightmare.redeemed && escort.active)
        {
            me.groupQuestEvent(escort.player, questNightmareManifests);
            foreach (d; defenders)
                if (d && me.alive(d))
                    me.despawn(d);
            me.unitFlags(pvpFlag, set: false);
            steps.cancel(Step.watch);
            steps.after(Step.outro, 3.seconds);
        }
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        foreach (ref d; defenders) // (fallen, or its time up: the next wave brings another)
            if (d == e.summoned)
                d = EntityRef.init;
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        if (eranikus)
            me.signal(eranikus, Nightmare.remulosFell);
        me.unitFlags(pvpFlag, set: false);
        escort.fail(me);
        steps.clear();
    }

    private void act(ref CreatureContext me, Act what)
    {
        final switch (what)
        {
        case Act.none:
            break;
        case Act.intro3:
            me.say(sayIntro3, escort.player);
            break;
        case Act.conjure:
            // The Conjure Dream Rift: Eranikus comes, hovering.
            eranikus = me.summon(eranikusTyrant, eranikusAt[0]);
            me.unitFlagsOf(eranikus, UnitFlag.immuneToNpc | UnitFlag.immuneToPlayer);
            me.castAs(eranikus, spellDragonHover, eranikus, triggered: true);
            steps.every(Step.watch, 500.msecs);
            break;
        case Act.eranikusComes:
            me.sayOther(eranikus, emoteSummonEranikus);
            break;
        case Act.flyOff:
            me.say(sayDefend1, escort.player);
            me.removeAura(eranikus, spellDragonHover);
            me.moveCreature(eranikus, eranikusAt[1], 1, run: true);
            escort.paused = false;
            break;
        case Act.faceEranikus:
            me.face(eranikus);
            break;
        case Act.holdTheVillage:
            escort.paused = true;
            me.setFaction(factionCenarionCircle);
            steps.after(Step.wave, 5.seconds);
            break;
        }
    }

    /// A wave of phantasms (the first also inside the houses), and defenders for the fallen.
    private void wave(ref CreatureContext me)
    {
        if (firstWave)
        {
            firstWave = false;
            foreach (at; shadowsAt[0 .. maxShadows])
                phantasm(me, at);
            me.sayOther(eranikus, sayEranikusAttack1);
        }
        if (waves < maxWaves)
        {
            const spot = me.random(10) < 7 ? maxShadows : maxShadows + 1 + me.random(2);
            foreach (_; 0 .. maxShadows)
                phantasm(me, near(me, shadowsAt[spot], 10));
            foreach (i, ref d; defenders)
                if (!d || !me.alive(d))
                    d = me.summon(nighthavenDefender, near(me, defendersAt[i % 2], 3), 3 * 60_000);
            ++waves;
        }
        if (waves >= maxWaves)
            me.moveCreature(eranikus, eranikusAt[2], 2); // he lands, to fight
        else
            steps.after(Step.wave, (20 + me.random(11)).seconds);
    }

    private void phantasm(ref CreatureContext me, Location at)
    {
        const p = me.summon(nightmarePhantasm, at, 3 * 60_000);
        me.setFactionOf(p, Faction.monster);
        me.attack(p, me.self);
        // A defender takes it on.
        foreach (d; defenders)
            if (d && me.alive(d) && me.attack(d, p) == ActionResult.ok)
                break;
    }

    private static Location near(ref CreatureContext me, Location at, int radius)
    {
        const span = 2 * radius + 1;
        return Location(at.x + (cast(int) me.random(span) - radius), at.y + (cast(int) me.random(span) - radius), at.z);
    }
}

/**
 * Eranikus, Tyrant of the Dream: over the village until the phantasms are spent, then he lands and
 * fights (Acid Breath, Noxious Breath, Shadow Bolt Volley), not moving from his place. Worn down,
 * Tyrande comes, then the priestesses; at a fifth of his health he is redeemed and the fight ends.
 */
@creature("boss_eranikus")
struct Eranikus
{
    enum : uint { spellAcidBreath = 24_839, spellNoxiousBreath = 24_818, spellShadowboltVolley = 25_586,
        spellArcaneChanneling = 23_017, spellDragonHover = 18_430, spellEranikusRedeemed = 25_846, maxPriestesses = 7 }
    enum : int
    {
        sayAttack2 = -1_000_687, sayAttack3 = -1_000_688, sayKill = -1_000_706, sayTyrandeAppear = -1_000_689,
        sayTyrandeHeal = -1_000_690, sayTyrandeForgiven1 = -1_000_691, sayTyrandeForgiven2 = -1_000_692,
        sayTyrandeForgiven3 = -1_000_693, sayDefeat1 = -1_000_694, sayDefeat2 = -1_000_695, sayDefeat3 = -1_000_696,
        emoteRedeem = -1_000_697, emoteTyrandeKneel = -1_000_698, sayTyrandeRedeemed = -1_000_699,
        sayRedeemed1 = -1_000_700,
        sayRedeemed2 = -1_000_701, sayRedeemed3 = -1_000_702, sayRedeemed4 = -1_000_703,
    }
    enum uint pointLand = 2, pointRedeemed = 3, emoteLand = 293;

    enum Step : ubyte { acidBreath, noxiousBreath, volley, tyrandeHeals, tyrandeForgives, redeem }
    Schedule!Step steps;
    ubyte nextCheck = 85, redemption;
    bool redeemed;
    EntityRef tyrandeRef, remulosRef;
    EntityRef[maxPriestesses] priestesses;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.combatMovement(on: false);
        me.deathPrevention(on: true); // he is redeemed, not killed
        remulosRef = me.owner;
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == pointLand)
        {
            me.unitFlags(UnitFlag.immuneToNpc | UnitFlag.immuneToPlayer, set: false);
            me.say(sayAttack2);
            me.removeAura(me.self, spellDragonHover);
            me.emote(emoteLand);
            if (remulosRef)
                me.attack(remulosRef);
        }
        else if (e.point == pointRedeemed)
        {
            me.say(sayRedeemed1);
            steps.after(Step.redeem, 11.seconds);
        }
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        if (redeemed)
            return;
        steps.after(Step.acidBreath, 10.seconds);
        steps.after(Step.noxiousBreath, 3.seconds);
        steps.after(Step.volley, 5.seconds);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.say(sayKill);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == Nightmare.remulosFell && !redeemed)
            leave(me);
    }

    void on(ref CreatureContext me, const ref Evaded e)
    {
        if (!redeemed)
            leave(me);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        while (!redeemed && nextCheck && e.after < nextCheck)
            check(me);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.acidBreath:
            if (me.inCombat && !redeemed)
                steps.after(step, me.castSelf(spellAcidBreath) == ActionResult.ok ? 15.seconds : 1.seconds);
            break;
        case Step.noxiousBreath:
            if (me.inCombat && !redeemed)
                steps.after(step, me.castSelf(spellNoxiousBreath) == ActionResult.ok ? 30.seconds : 1.seconds);
            break;
        case Step.volley:
            if (me.inCombat && !redeemed)
                steps.after(step, me.castSelf(spellShadowboltVolley) == ActionResult.ok ? 25.seconds : 1.seconds);
            break;
        case Step.tyrandeHeals:
            me.sayOther(tyrandeRef, sayTyrandeHeal);
            me.moveCreature(tyrandeRef, tyrandeAt[2], 1, run: true);
            steps.after(Step.tyrandeForgives, 4.seconds);
            break;
        case Step.tyrandeForgives:
            me.castAs(tyrandeRef, spellArcaneChanneling, tyrandeRef);
            me.sayOther(tyrandeRef, sayTyrandeForgiven1);
            break;
        case Step.redeem:
            redemptionStep(me);
            break;
        }
    }

    /// The fight's turns, as his health falls.
    private void check(ref CreatureContext me)
    {
        switch (nextCheck)
        {
        case 85:
            me.say(sayAttack3);
            me.sayOther(me.summon(tyrande, tyrandeAt[0], 1000), sayTyrandeAppear);
            nextCheck = 75;
            break;
        case 75:
            me.say(sayAttack3);
            nextCheck = 50;
            break;
        case 50:
            tyrandeRef = me.summon(tyrande, tyrandeAt[0]);
            me.moveCreature(tyrandeRef, tyrandeAt[1], 0, run: true);
            steps.after(Step.tyrandeHeals, 8.seconds);
            nextCheck = 35;
            break;
        case 35:
            foreach (ref p; priestesses)
            {
                const at = tyrandeAt[0];
                p = me.summon(elunePriestess,
                    Location(at.x + (cast(int) me.random(21) - 10), at.y + (cast(int) me.random(21) - 10), at.z));
                me.attack(p, me.self); // in the fight, to heal
            }
            me.say(sayDefeat1);
            nextCheck = 31;
            break;
        case 31:
            me.sayOther(tyrandeRef, sayTyrandeForgiven2);
            nextCheck = 27;
            break;
        case 27:
            me.sayOther(tyrandeRef, sayTyrandeForgiven3);
            nextCheck = 25;
            break;
        case 25:
            me.say(sayDefeat2);
            nextCheck = 20;
            break;
        case 20:
            me.say(sayDefeat3);
            nextCheck = 0;
            redeem(me);
            break;
        default:
            nextCheck = 0;
            break;
        }
    }

    private void redeem(ref CreatureContext me)
    {
        redeemed = true;
        steps.clear();
        if (remulosRef)
            me.signal(remulosRef, Nightmare.stopWaves);
        foreach (p; priestesses)
            if (p && me.alive(p))
                me.despawn(p);
        me.reactState(Reaction.passive);
        me.evade(); // the fight is over
        me.changeEntry(eranikusRedeemed);
        redemption = 0;
        steps.after(Step.redeem, 5.seconds);
    }

    private void redemptionStep(ref CreatureContext me)
    {
        switch (redemption++)
        {
        case 0:
            me.sayOther(tyrandeRef, emoteTyrandeKneel);
            me.say(emoteRedeem);
            me.standState(StandState.dead);
            steps.after(Step.redeem, 5.seconds);
            break;
        case 1:
            me.sayOther(tyrandeRef, sayTyrandeRedeemed);
            steps.after(Step.redeem, 6.seconds);
            break;
        case 2:
            me.castSelf(spellEranikusRedeemed);
            steps.after(Step.redeem, 5.seconds);
            break;
        case 3:
            me.standState(StandState.stand);
            me.moveTo(eranikusAt[3], pointRedeemed);
            break;
        case 4:
            me.say(sayRedeemed2);
            steps.after(Step.redeem, 11.seconds);
            break;
        case 5:
            me.say(sayRedeemed3);
            steps.after(Step.redeem, 13.seconds);
            break;
        case 6:
            me.say(sayRedeemed4);
            steps.after(Step.redeem, 7.seconds);
            break;
        default:
            if (tyrandeRef)
                me.despawn(tyrandeRef, 9000);
            if (remulosRef)
                me.signal(remulosRef, Nightmare.redeemed);
            me.emote(2); // bow
            me.despawn(2000);
            break;
        }
    }

    /// The event failed: he and his helpers go.
    private void leave(ref CreatureContext me)
    {
        foreach (p; priestesses)
            if (p && me.alive(p))
                me.despawn(p);
        if (tyrandeRef)
            me.despawn(tyrandeRef);
        steps.clear();
        me.despawn(1);
    }
}

unittest
{
    import dmangos.content.testing;
    alias self = dmangos.content.moonglade;

    // Remulos: the shore scene, the village, the waves; Eranikus lands.
    auto r = Driven!self("npc_keeper_remulos", remulos, 19);
    r.raise(QuestAccepted(hero, KeeperRemulos.questNightmareManifests));
    r.walkTo(13);
    r.run(60_000);
    assert(r.host.did("summon 15491") && r.host.did("say 15491 -1000675"));
    r.run(40_000);
    assert(r.host.did("move 15491 1") && r.host.did("move 14"), "on to the village");
    r.walkTo(17);
    r.run(11_000);
    assert(r.host.did("say -1000685") && r.host.did("faction 996"));
    r.run(6000);
    assert(r.host.did("summon 15629") && r.host.did("summon 15495"));
    r.run(400_000);
    assert(r.host.did("move 15491 2"), "the waves spent, he lands");
    r.raise(Signal(r.host.summoned[0], Nightmare.redeemed));
    r.run(7000);
    assert(r.host.did("group event 8736") && r.host.did("say -1000705"));

    // The players gone during the scene: Eranikus is sent off.
    auto lost = Driven!self("npc_keeper_remulos", remulos, 19);
    lost.raise(QuestAccepted(hero, KeeperRemulos.questNightmareManifests));
    lost.walkTo(13);
    lost.run(60_000);
    assert(!lost.host.did("signal 15491 moonglade.nightmare.remulos_fell 0"));
    lost.host.distance = 200;
    lost.run(2000);
    assert(lost.host.did("signal 15491 moonglade.nightmare.remulos_fell 0") && lost.host.did("despawn"));

    // Eranikus: the fight's turns as his health falls, and his redemption at a fifth.
    auto e = Driven!self("boss_eranikus", eranikusTyrant);
    e.host.owner = creatureRef(remulos);
    e.raise(Spawned());
    e.raise(MovementDone(Eranikus.pointLand));
    assert(e.host.did("attack 15491 11832") && e.host.did("say -1000687"));
    e.host.fighting = true;
    e.raise(EnteredCombat(hero));
    e.raise(Damaged(hero, 1000, 100, 60));
    assert(e.host.did("say -1000688") && e.host.summons == 1);
    e.raise(Damaged(hero, 1000, 60, 19));
    assert(e.host.did("say -1000696") && e.host.did("become 15628") && e.host.summons == 9);
    e.host.fighting = false;
    e.run(21_000);
    assert(e.host.did("cast 25846") && e.host.did("move 3"));
    e.raise(MovementDone(Eranikus.pointRedeemed));
    e.run(45_000);
    assert(e.host.did("say -1000703") && e.host.did("signal 11832 moonglade.nightmare.redeemed 0") && e.host.did("despawn"));
}
