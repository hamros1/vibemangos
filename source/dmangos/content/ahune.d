/// The Slave Pens: Ahune, the Frost Lord (the Midsummer Fire Festival), his Frozen Core and its ice spears.
///
/// Facts from CMaNGOS-tbc's `boss_ahune` (his timers, phases and places), the world DB (his minions' creature links)
/// and 2.4.3's Spell.dbc (each spell cast below is there):
/// - Summoned, he takes three seconds to rise, then fights the nearest. Pulled: Birth, Ahune's Shield, Spanky Hands
///   and the three shaman beam bunnies.
/// - On the ground: Cold Slap at the nearest player every three seconds, a Hailstone as he rises, two Coldwaves every
///   five to ten seconds, and from his second rising on a Frostwind for each time he has risen, every five to ten.
/// - Ninety seconds on he submerges (Submerge): forty seconds his Frozen Core may be struck; then he rises again
///   (Birth, Stand), the core out of reach once more.
/// - He and his core share their health, a blow to either taking it from both; the core's death is his (Suicide).
///   Dead, his loot (Summon Ahune's Loot Missile); gone after a wipe, his summons with him.
/// - The Frozen Core: Frozen Core Gets Hit; every six seconds an ice spear rises under a player of the fight (Ice
///   Spear Control Aura); each spear knocks back those on it two seconds on (Ice Spear Knockback, the spear's object
///   used) and is gone at five.
/// (Done in the script: the shared health (Synch Health's effect, a percent each way), the core's and the spear's
/// own periodic auras (Ice Spear Control Aura, Summon Ice Spear Knockback Delayer), which a creature's own do not
/// run. Not done: Ice Spear's visual 75498 and the achievement checks 61976 and 62043, which 2.4.3 has not; the
/// submerged phase's visuals (Stay Submerged, Ahune Self Stun: CMaNGOS's own note says they break it); his
/// minions' attack on a random player (their summons are spells, which no script hears; they fight as their AI
/// does).)
module dmangos.content.ahune;

import dmangos.scripting;
import dmangos.scripting.encounter : between;

private enum : uint
{
    ahune = 25_740, frozenCore = 25_865, iceSpearBunny = 25_985, iceSpear = 188_077,
    bunny1 = 25_964, bunny2 = 25_965, bunny3 = 25_966,
}

private immutable bunnyPlace = Location(-91.0969, -232.6422, 24.65563);

@creature("boss_ahune")
struct Ahune
{
    enum Phase : ubyte { ground, submerged }
    static immutable Move!Phase[] moves = [
        { from: Phase.ground, to: Phase.submerged, after: 90_000 },
        { from: Phase.submerged, to: Phase.ground, after: 40_000 },
    ];
    Phases!(Phase, moves) phase;
    static immutable Ability[] abilities = [
        { label: "coldSlap", spell: 46_145, aim: Aim.nearest, first: span(2000), every: span(3000),
          phases: inPhases(Phase.ground) },
        { label: "hailstone", spell: 45_951, aim: Aim.self, first: span(1000), phases: inPhases(Phase.ground) },
        { label: "coldwave", spell: 45_952, aim: Aim.self, first: span(5000, 10_000), every: span(5000, 10_000),
          phases: inPhases(Phase.ground) },
        { label: "frostwind", spell: 45_953, aim: Aim.self, first: span(20_000, 25_000), every: span(5000, 10_000),
          when: check("risenAgain"), phases: inPhases(Phase.ground) },
    ];
    Abilities!abilities casts;
    // own timers: the three seconds he takes to rise when summoned.
    enum Step : ubyte { rise }
    Schedule!Step steps;
    uint risings;     // how many times he rose from the water in this fight
    bool secondCast;  // the extra Coldwave or Frostwinds of a cast, cast at its end
    bool dying;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.combatMovement(on: false);
        me.reactState(Reaction.passive);
        me.melee(on: false);
        me.rooted(on: true);
        steps.after(Step.rise, 3.seconds);
    }

    /// Gone home after a wipe, he goes (his creature links bring the fight back with him).
    void on(ref CreatureContext me, const ref Reset e) { me.despawn(); }

    void on(ref CreatureContext me, Step step)
    {
        me.reactState(Reaction.aggressive);
        me.melee(on: true);
        if (const near = me.playerNearby(100))
            me.attack(near);
    }

    bool risenAgain(ref CreatureContext me) { return risings > 0; }

    private void bunnies(ref CreatureContext me)
    {
        foreach (entry; [bunny1, bunny2, bunny3])
            me.summon(entry, bunnyPlace, 85_000);
    }

    private EntityRef core(ref CreatureContext me) { return me.creatureNearby(frozenCore, 100); }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        risings = 0;
        dying = false;
        me.castSelf(37_745); // Birth
        foreach (aura; [45_954u, 46_146u]) // Ahune's Shield, [PH] Ahune Spanky Hands
            if (!me.hasAura(me.self, aura))
                me.castSelf(aura, triggered: true);
        bunnies(me);
    }

    void on(ref CreatureContext me, Entered!(Phase.submerged) e)
    {
        me.melee(on: false);
        me.castSelf(37_550, triggered: true); // Submerge
        if (const c = core(me))
            me.unitFlagsOf(c, UnitFlag.uninteractible | UnitFlag.immuneToPlayer, set: false);
    }

    void on(ref CreatureContext me, Left!(Phase.submerged) e)
    {
        if (!me.inCombat)
            return;
        ++risings;
        me.castSelf(37_745); // Birth
        me.castSelf(37_752, triggered: true); // Stand
        bunnies(me);
        if (const c = core(me))
            me.unitFlagsOf(c, UnitFlag.uninteractible | UnitFlag.immuneToPlayer, set: true);
        me.melee(on: true);
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (secondCast)
            return;
        secondCast = true;
        if (e.spell == 45_952) // Summon Minion 2: a second Coldwave
            me.castSelf(45_952, triggered: true);
        else if (e.spell == 45_953) // Summon Minion 3: a Frostwind for each rising
            foreach (k; 1 .. risings)
                me.castSelf(45_953, triggered: true);
        secondCast = false;
    }

    /// A blow to him takes the same share from his core.
    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (const c = core(me))
            me.setHealthPercent(e.after ? e.after : 1, c);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == coreDied && !dying)
        {
            dying = true;
            me.castSelf(45_254, triggered: true); // Suicide
        }
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.castSelf(me.heroic ? 46_623 : 45_941, triggered: true); // Summon Ahune's Loot Missile
        clear(me);
    }

    void on(ref CreatureContext me, const ref Evaded e) { clear(me); }

    private void clear(ref CreatureContext me)
    {
        EntityRef[8] found;
        foreach (entry; [bunny1, bunny2, bunny3, iceSpearBunny])
            foreach (one; found[0 .. me.creaturesNearby(entry, 150, found[])])
                me.despawn(one);
    }
}

private enum Tag coreDied = tag!"ahune.core_died";

/// Ahune's Frozen Core: still, out of reach but while he is under the water; it shares his health, raises ice
/// spears under his foes, and its death is his.
@creature("npc_frozen_core")
struct FrozenCore
{
    // own timers: Ice Spear Control Aura's six-second beat (a creature's own aura does not run).
    enum Step : ubyte { spear }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
        me.melee(on: false);
        me.rooted(on: true);
        foreach (aura; [46_810u, 46_371u]) // Frozen Core Gets Hit, Ice Spear Control Aura
            if (!me.hasAura(me.self, aura))
                me.castSelf(aura, triggered: true);
        steps.every(Step.spear, 6.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        const boss = me.creatureNearby(ahune, 100);
        if (!boss)
            return;
        EntityRef[40] players;
        const n = me.playersNear(80, players[]);
        Location at;
        if (n && me.locationOf(players[me.random(cast(uint) n)], at))
            me.summon(iceSpearBunny, at, 10_000);
    }

    /// A blow to the core takes the same share from Ahune.
    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (const boss = me.creatureNearby(ahune, 100))
            me.setHealthPercent(e.after ? e.after : 1, boss);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        if (const boss = me.creatureNearby(ahune, 150))
            me.signal(boss, coreDied);
    }
}

/// An ice spear's bunny: the spear rises there, knocks back those on it two seconds on, and is gone at five.
@creature("npc_ice_spear_bunny")
struct IceSpearBunny
{
    // own timers: Summon Ice Spear Knockback Delayer's half-second beats (the fourth and the tenth).
    enum Step : ubyte { knockback, gone }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
        me.melee(on: false);
        me.castSelf(46_369, triggered: true); // Summon Ice Spear Object
        steps.after(Step.knockback, 2.seconds);
        steps.after(Step.gone, 5.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.knockback)
        {
            me.castSelf(46_360); // Ice Spear Knockback
            if (const spear = me.objectNearby(iceSpear, 3))
                me.useObject(spear);
            return;
        }
        me.despawn();
    }
}
