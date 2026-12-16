/**
 * Netherstorm, Manaforge Ultris: Captain Saeed's charge on Dimensius the All-Devouring ("Dimensius the All-Devouring",
 * 10439): his men told to move out, the run up the forge, the wait for the player's word at its door, the charge,
 * Dimensius woken and fought, his hunger at three quarters (four Spawn of Dimensius feeding him while Shadow Rain
 * falls, till all four are dead), the victory and the Protectorate's teleport home.
 *
 * Facts from CMaNGOS-tbc's `netherstorm.cpp` (`npc_saeed`, `npc_dimensius`: points, timers, lines), the world DB
 * (Saeed's `script_waypoint`, gossip texts 10229 and 10232) and 2.4.3's Spell.dbc (each spell cast below is there).
 * Done here, as this engine has them not: Saeed's menu by where he is (the database's conditions on an escort's last
 * point), Teleport's dummy (35517: the caster goes a second on). Done otherwise: Saeed's men are not roared at or
 * stood ready (no script call plays another's emote); his credit goes to the player and those near on the quest.
 */
module dmangos.content.netherstormultris;

import dmangos.scripting;
import std.math : cos, sin, PI;

enum Tag dimensiusWake = tag!"netherstorm.dimensius_wake", dimensiusFight = tag!"netherstorm.dimensius_fight",
    dimensiusDown = tag!"netherstorm.dimensius_down";

private enum uint quest = 10_439, saeedEntry = 20_985, dimensiusEntry = 19_554, spawnOfDimensius = 21_780,
    avenger = 21_805, defender = 20_984, regenerator = 21_783, protectorate = 1807, teleportHome = 35_517;
private enum uint chargeOrder = 100, finishOrder = 101;

/**
 * Captain Saeed: told by the player, his men move out and he runs up Manaforge Ultris to its door; there he waits
 * for the player's word, charges on to Dimensius, wakes him and fights him; Dimensius dead, an avenger calls the
 * victory and all teleport home.
 */
@creature("npc_saeed")
struct CaptainSaeed
{
    static immutable Ability[] abilities = [
        { label: "cleave", spell: 15_496, aim: Aim.victim, first: span(4000, 7000), every: span(7000, 11_000) },
    ];
    Abilities!abilities casts;
    Escort escort = { despawnAfterMs: 5000 };
    // own timers: his orders' beats, held while he fights (CMaNGOS-tbc's); a look each second whether he still leads.
    enum Step : ubyte { roar, onward, charge, ready, laugh, wake, victory, teleport, watch }
    Schedule!Step steps;
    EntityRef[12] men;
    bool atDoor;

    void on(ref CreatureContext me, const ref Spawned e) { me.spellList(uint.max); }

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        me.consume();
        GossipMenu menu;
        const s = me.questStatus(e.player, quest);
        const taken = s == QuestProgress.incomplete || s == QuestProgress.complete;
        if (taken && !escort.active)
            menu.add(GossipIcon.chat, "I am that fleshling, Saeed. Let's go!", chargeOrder); // (broadcast 18639)
        else if (taken && atDoor)
            menu.add(GossipIcon.chat, "I am ready! Let's finish Dimensius!", finishOrder);
        // "Fleshling, I am Captain Saeed of the Protectorate ..." / "This is it, $N. We charge on your orders! ..."
        me.sendGossip(e.player, atDoor ? 10_232 : 10_229, menu, withQuests: false);
    }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        me.consume();
        me.closeGossip(e.player);
        if (e.action == chargeOrder && !escort.active)
        {
            me.say(-1_015_033, e.player); // "You heard the fleshling! MOVE OUT!"
            me.setFaction(protectorate);
            EntityRef[40] near;
            foreach (p; near[0 .. me.playersNear(100, near[])])
                if (me.questStatus(p, quest) == QuestProgress.incomplete)
                    me.killCredit(p, saeedEntry);
            escort.start(me, e.player, quest, run: true);
            escort.paused = true;
            size_t n;
            static immutable uint[3] kinds = [avenger, defender, regenerator];
            foreach (kind; kinds)
                n += me.creaturesNearby(kind, 30, men[n .. $]);
            foreach (m; men[0 .. n])
                me.setFactionOf(m, protectorate);
            steps.after(Step.roar, 3.seconds);
            steps.after(Step.watch, 1.seconds);
        }
        else if (e.action == finishOrder && atDoor)
        {
            me.npcFlags(0);
            atDoor = false;
            steps.after(Step.charge, 2.seconds);
        }
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        switch (escort.reached(me, e) + 1)
        {
        case 36:
            escort.paused = true;
            me.face(escort.player);
            me.say(-1_015_034, escort.player); // "Tell me when you are ready, $n. We will attack on your command."
            me.npcFlags(1);
            me.emoteState(27);
            atDoor = true;
            break;
        case 41:
            escort.paused = true;
            steps.after(Step.ready, 4.seconds);
            break;
        default: break;
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        if (me.victim) // (his orders wait while he fights)
            return cast(void) steps.after(step, 1.seconds);
        const dimensius = me.creatureNearby(dimensiusEntry, 40);
        final switch (step)
        {
        case Step.roar:
            me.emote(15);
            steps.after(Step.onward, 7.seconds);
            break;
        case Step.onward: escort.paused = false; break;
        case Step.charge:
            me.emoteState(0);
            me.emote(15);
            me.say(-1_015_035); // "It's now or never, soldiers! Let's do this! For K'aresh! For the Protectorate!"
            steps.after(Step.onward, 3.seconds);
            break;
        case Step.ready:
            me.say(-1_015_037); // "The time for your destruction has finally come, Dimensius!"
            me.emoteState(27);
            steps.after(Step.laugh, 2.seconds);
            break;
        case Step.laugh:
            if (dimensius)
                me.signal(dimensius, dimensiusWake);
            steps.after(Step.wake, 3.seconds);
            break;
        case Step.wake:
            if (dimensius)
            {
                me.signal(dimensius, dimensiusFight);
                me.attack(dimensius);
            }
            break;
        case Step.victory:
            if (const a = me.creatureNearby(avenger, 40))
                me.sayOther(a, -1_015_038, escort.player); // "We are victorious! Dimensius is no more! ..."
            steps.after(Step.teleport, 4.seconds);
            break;
        case Step.teleport:
            foreach (m; men)
                if (me.alive(m))
                    me.castAs(m, teleportHome, m);
            me.castSelf(teleportHome);
            break;
        case Step.watch:
            if (!escort.active)
            {
                steps.clear();
                return standDown(me);
            }
            steps.after(Step.watch, 1.seconds);
            break;
        }
    }

    /// The charge lost: his men stay, and are as before.
    private void standDown(ref CreatureContext me)
    {
        foreach (ref m; men)
            if (m)
            {
                me.setFactionOf(m, 0);
                m = EntityRef.init;
            }
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == dimensiusDown)
            steps.after(Step.victory, 3.seconds);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        escort.fail(me);
        standDown(me);
    }
}

/// Teleport (35517): the Protectorate's men go home, a second on.
@spell("spell_protectorate_teleport_home") @spellIds(teleportHome)
struct ProtectorateTeleportHome
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.target.isCreature)
            s.despawn(e.target, 1000);
    }
}

/**
 * Dimensius the All-Devouring: a cloud, beyond reach, till Saeed comes; woken, he never moves. At three quarters four
 * of his spawn feed him and Shadow Rain falls, a new rain each five seconds, till all four are dead; else Shadow
 * Spiral, Shadow Vault and Consume. Dead, Saeed hears of it.
 */
@creature("npc_dimensius")
struct Dimensius
{
    static immutable uint[5] rains = [37_399, 37_405, 37_397, 37_396, 37_409]; // Shadow Rain, its five widths
    static immutable Ability[] abilities = [
        { label: "spiral", spell: 37_500, aim: Aim.random, first: span(1000), every: span(3000, 4000),
          when: check("notFeeding") },
        { label: "vault", spell: 37_412, aim: Aim.random, first: span(5000, 10_000), every: span(20_000, 30_000),
          when: check("notFeeding") },
        { label: "consume", spell: 37_422, aim: Aim.victim, first: span(20_000, 30_000), every: span(20_000, 30_000),
          when: check("notFeeding") },
    ];
    Abilities!abilities casts;
    // own timers: a new Shadow Rain each five seconds while he is fed (CMaNGOS-tbc's).
    enum Step : ubyte { rain }
    Schedule!Step steps;
    EntityRef[4] spawn;
    ubyte spawnDead;
    bool hungered, feeding;

    bool notFeeding(ref CreatureContext me) { return !feeding; }

    private void reset(ref CreatureContext me)
    {
        me.spellList(uint.max);
        me.combatMovement(on: false);
        me.melee(on: true);
        me.display(20_011); // (a cloud)
        me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToNpc | UnitFlag.immuneToPlayer);
        hungered = feeding = false;
        spawnDead = 0;
        steps.clear();
        foreach (s; spawn)
            if (me.alive(s))
                me.despawn(s);
    }
    void on(ref CreatureContext me, const ref Spawned e) { reset(me); }
    void on(ref CreatureContext me, const ref Reset e) { reset(me); }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == dimensiusWake)
        {
            me.say(-1_015_036, e.from); // "%s laughs."
            me.display(0);
            me.unitFlags(UnitFlag.uninteractible, set: false);
        }
        else if (e.id == dimensiusFight)
        {
            me.unitFlags(UnitFlag.immuneToNpc | UnitFlag.immuneToPlayer, set: false);
            me.attack(e.from);
        }
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.say(-1_001_170); // "Time only has meaning to mortals, insect. Dimensius is infinite!"
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (hungered || !e.crossed(75))
            return;
        hungered = feeding = true;
        spawnDead = 0;
        me.say(-1_001_171); // "I hunger! Feed me the power of this forge, my children!"
        Location here;
        me.locationOf(me.self, here);
        foreach (i; 0 .. 4)
        {
            const angle = i * PI / 2;
            spawn[i] = me.summon(spawnOfDimensius, Location(here.x + 30 * cos(angle), here.y + 30 * sin(angle), here.z,
                angle + PI), 120_000);
            if (spawn[i])
                me.castAs(spawn[i], 37_450, me.self, triggered: true); // Dimensius Feeding
        }
        me.melee(on: false);
        steps.after(Step.rain, 5.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (!feeding)
            return;
        me.interrupt();
        me.castSelf(rains[me.random(rains.length)], triggered: true);
        steps.after(Step.rain, 5.seconds);
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        // (One whose time is up feeds him no more either; those a reset sends away come too late to count.)
        if (!feeding || e.summoned.entry != spawnOfDimensius || ++spawnDead < 4)
            return;
        feeding = false;
        steps.clear();
        me.interrupt();
        me.melee(on: true);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        if (const s = me.creatureNearby(saeedEntry, 40))
            me.signal(s, dimensiusDown);
    }
}
