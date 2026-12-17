/// The outdoor camps and their necropolises during the original Scourge Invasion; the Pallid Horrors and Patchwork
/// Terrors attacking Stormwind and the Undercity (CMaNGOS-tbc's `scourge_invasion.cpp`: its timers, the ring of
/// Flameshockers and its sizes, the lines; the world DB; each spell in 1.12's, 2.4.3's and 3.3.5a's Spell.dbc). Not
/// done: the cities' attacks themselves (their timer and spawn, CMaNGOS-tbc's world state, which this engine has not),
/// the storm over the city while one lives.
module dmangos.content.scourgeinvasion;

import dmangos.scripting;
import std.math : cos, PI, sin;

/// A necropolis's communique: its script sends it on.
immutable SpellRule[] spellRules = [SpellRule(28_395, pulsesOnCreature: false)];

/// An intact necropolis piece to its damaged self: keep this theme (`value`).
enum Tag keepTheme = tag!"scourgeinvasion.keep_theme";

private enum uint intact = 16_136, damaged = 16_172, engineer = 16_230, shadow = 16_143, finder = 16_356;
private immutable uint[3] spawners = [16_306,16_336,16_338], themes = [28_198,28_197,28_199];

@gameObject("scourge_invasion_go_circle")
struct GroundCircle
{
    void on(ref GameObjectContext it, const ref Spawned e)
    {
        if (!it.creatureNearby(intact, 3) && !it.creatureNearby(damaged, 3))
            it.summon(intact, it.location);
    }
}

@gameObject("scourge_invasion_go_necropolis")
struct FloatingNecropolis
{
    void on(ref GameObjectContext it, const ref Spawned e)
    {
        // The world data places both controllers alongside the model.
        if (const anchor = it.creatureNearby(16_401, 40))
            it.castSpell(anchor, 28_373, anchor);
    }
}

@creature("scourge_invasion_necrotic_shard")
struct Shard
{
    enum Step { wave, repair }
    Schedule!Step steps;
    long campaign;
    uint generation, theme, shadows;
    EntityRef[4] engineers;
    struct UsedFinder { ulong guid; uint nextWave; }
    UsedFinder[] usedFinders;
    uint wave;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        campaign = me.invasionCampaign(generation);
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
        me.melee(on: false);
        theme = me.random(3);
        me.castSelf(themes[theme], triggered: true);
        me.castSelf(28_346, triggered: true);
        steps.every(Step.wave, 2.seconds, 5.seconds);
        if (me.self.entry == damaged)
        {
            summonEngineers(me);
            steps.every(Step.repair, 3600.seconds);
        }
    }

    private void summonEngineers(ref CreatureContext me)
    {
        static immutable float[2][4] offsets = [[4,0], [0,4], [-4,0], [0,-4]];
        foreach (i, offset; offsets)
        {
            if (engineers[i]) me.despawn(engineers[i]);
            auto pos = me.location;
            pos.x += offset[0];
            pos.y += offset[1];
            engineers[i] = me.summon(engineer, pos);
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        uint current;
        if (!campaign || me.invasionCampaign(current) != campaign || generation != current)
        {
            foreach (npc; engineers) if (npc) me.despawn(npc);
            me.despawn(1);
            return;
        }
        if (step == Step.repair)
        {
            shadows = 0;
            me.setHealthPercent(100);
            summonEngineers(me);
            return;
        }
        ++wave;
        import std.algorithm.mutation : remove;
        usedFinders = usedFinders.remove!(f => f.nextWave <= wave);
        EntityRef[64] anchors;
        const count = me.creaturesNearby(finder, 60, anchors[]);
        if (!count) return;
        const attempts = 1 + me.random(3);
        foreach (_; 0 .. attempts)
        {
            const anchor = anchors[me.random(cast(uint) count)];
            import std.algorithm.searching : canFind;
            if (usedFinders.canFind!(f => f.guid == anchor.guid)) continue;
            Location pos;
            if (me.locationOf(anchor, pos))
            {
                me.summon(spawners[theme], pos, 10_000);
                usedFinders ~= UsedFinder(anchor.guid, wave + 30 + me.random(11));
            }
        }

    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell == 28_326)
            me.castSelf(28_449, triggered: true);
        if (e.spell == 28_056 && me.self.entry == damaged && e.caster.entry == shadow)
        {
            if (++shadows >= 4) me.die();
            else me.setHealthPercent(100 - 25 * shadows);
        }
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        if (me.self.entry == intact)
        {
            if (const next = me.summon(damaged, me.location))
                me.signal(next, keepTheme, theme);
        }
        else
        {
            foreach (npc; engineers) if (npc) me.despawn(npc);
            me.castSelf(28_681, triggered: true);
            if (const relay = me.creatureNearby(16_386, 200))
                me.castSpell(28_351, relay, triggered: true);
            me.campDefeated(campaign, generation);
        }
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.from.entry == intact && e.id == keepTheme && e.value >= 0 && e.value < 3)
        {
            me.removeAura(me.self, themes[theme]);
            theme = e.value;
            me.castSelf(themes[theme], triggered: true);
        }
    }
}

@creature("scourge_invasion_minion_spawner")
struct MinionSpawner
{
    enum Step { emerge }
    Schedule!Step steps;
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        steps.after(Step.emerge, (2 + me.random(4)).seconds);
    }
    void on(ref CreatureContext me, Step step)
    {
        static immutable uint[2][3] ordinary = [[16_298,16_141],[16_298,16_299],[16_141,16_299]];
        static immutable uint[2][3] rare = [[16_379,14_697],[16_379,16_380],[14_697,16_380]];
        foreach (i, entry; spawners)
            if (entry == me.self.entry)
            {
                const pool = me.random(100) == 0 ? rare[i] : ordinary[i];
                me.summon(pool[me.random(2)], me.location, 3_600_000);
                me.castSelf(28_234, triggered: true);
                me.despawn(500);
            }
    }
}

@creature("scourge_invasion_cultist_engineer")
struct Cultist
{
    bool used;
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.castSelf(28_132, triggered: true);
        me.castSelf(28_078, triggered: true); // Buttress Channel selects the nearby damaged shard by entry.
    }
    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        if (e.menu != 7166 || e.option != 0) return;
        me.consume();
        me.closeGossip(e.player);
        if (used || me.itemCount(e.player, 22_484) < 8 || !me.creatureNearby(damaged, 12)) return;
        used = true;
        if (!me.disruptEngineer(e.player))
        {
            used = false;
            return;
        }
        me.die();
    }
}

@spell("spell_summon_boss")
struct SummonBoss
{
    void on(ref SpellContext it, const ref CastChecked e)
    {
        if (!e.caster.isPlayer || e.target.entry != engineer) it.refuse();
    }
}

@creature("scourge_invasion_minion")
struct InvasionMinion
{
    enum Step { attack, fear }
    Schedule!Step steps;
    void on(ref CreatureContext me, const ref Spawned e)
    {
        if (me.self.entry == shadow)
        {
            static immutable uint[] taunts = [12_420,12_421,12_422,12_243];
            me.castSelf(10_389, triggered: true);
            me.sayText(taunts[me.random(4)]);
            if (me.owner.isPlayer) me.attack(me.owner);
            else if (const enemy = me.playerNearby(15)) me.attack(enemy);
        }
        else me.castSelf(28_330, triggered: true);
    }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.every(Step.attack, 4.seconds, me.self.entry == shadow ? 10.seconds : 30.seconds);
        if (me.self.entry == shadow) steps.every(Step.fear, 13.seconds, 22.seconds);
    }
    void on(ref CreatureContext me, Step step)
    {
        if (me.victim)
            me.castSpell(step == Step.fear ? 12_542 : me.self.entry == shadow ? 16_568 : 28_314, me.victim);
    }
    void on(ref CreatureContext me, const ref Died e)
    {
        if (me.self.entry == shadow)
        {
            if (const shard = me.creatureNearby(damaged, 120)) me.castSpell(28_056, shard, triggered: true);
        }
        else me.castSpell(28_323, e.killer, triggered: true);
    }
}

@creature("scourge_invasion_necropolis")
struct Necropolis
{
    enum Step { pulse }
    Schedule!Step steps;
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.flying(true);
        steps.every(Step.pulse, 5.seconds, 35.seconds);
    }
    void on(ref CreatureContext me, Step step) { me.castSelf(28_373, triggered: true); }
    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell == 28_367) me.castSelf(28_395, triggered: true);
    }
}

@creature("scourge_invasion_necropolis_relay")
struct Relay
{
    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell == 28_366) me.castSelf(28_326, triggered: true);
        else if (e.spell == 28_281) me.castSelf(28_365, triggered: true);
        else if (e.spell == 28_351 && e.caster.entry == damaged)
            if (const proxy = me.creatureNearby(16_398, 200)) me.castSpell(28_351, proxy, triggered: true);
    }
}

@creature("scourge_invasion_necropolis_proxy")
struct Proxy
{
    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell == 28_373) me.castSelf(28_366, triggered: true);
        else if (e.spell == 28_365) me.castSelf(28_367, triggered: true);
        else if (e.spell == 28_351 && e.caster.entry == 16_386)
            if (const health = me.creatureNearby(16_421, 250)) me.castSpell(28_351, health, triggered: true);
    }
}

@creature("scourge_invasion_necropolis_health")
struct NecropolisHealth
{
    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell == 28_351 && e.caster.entry == 16_398)
            me.castSelf(28_386, triggered: true);
    }
}

@creature("scourge_invasion_mouth")
struct Mouth
{
    enum Step { yell }
    Schedule!Step steps;
    void on(ref CreatureContext me, const ref Spawned e)
    {
        steps.after(Step.yell, (150 + me.random(3451)).seconds);
    }
    void on(ref CreatureContext me, Step step)
    {
        static immutable uint[] cries = [13_126,13_124,13_122,13_123];
        me.sayText(cries[me.random(4)]);
        steps.after(Step.yell, (150 + me.random(3451)).seconds);
    }
}

/// A Pallid Horror or Patchwork Terror attacking a capital: a ring of five to nine Flameshockers about it as it
/// comes (Minion Spawn-in) and its Aura of Fear; in a fight one of its eight cries to the whole city every 65 to 300
/// seconds (the first at five), Damage vs. Guards at its victim every 11 to 81, and every two seconds a Flameshocker
/// more beside a foe of its at random (30 at most). Dead, its Flameshockers go, a necrotic crystal comes in its place
/// (Faint in the Undercity, Cracked in Stormwind) and the city's leader, if near, gives thanks to the city.
@creature("npc_pallid_horror")
struct PallidHorror
{
    enum uint flameshocker = 16_383, aura = 28_313, spawnIn = 28_234;
    static immutable Ability[] abilities = [
        { label: "damageVsGuards", spell: 28_364, first: span(5000), every: span(11_000, 81_000), triggered: true },
    ];
    Abilities!abilities casts;
    // own timers: its cries (65 to 300 seconds) and its Flameshockers (every two), summons and words.
    enum Step : ubyte { cry, flameshocker }
    Schedule!Step steps;
    EntityRef[30] shockers;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.castSelf(aura, triggered: true);
        const here = me.location;
        const ring = 5 + me.random(5);
        foreach (i; 0 .. ring)
            if (const one = keep(me, me.summon(flameshocker, here, 3_600_000)))
            {
                me.castAs(one, spawnIn, one, triggered: true);
                me.followOf(one, me.self, 2.5f, cast(float) (2 * PI * i / ring + here.orientation));
            }
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        if (!me.hasAura(me.self, aura))
            me.castSelf(aura, triggered: true);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.cry, 5.seconds);
        steps.after(Step.flameshocker, 5.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat)
            return;
        if (step == Step.cry)
        {
            // "We come destroy puny ones!", "Kel'Thuzad say to tell you... DIE!", "Raaarrrrggghhh!  We come for you!",
            // "Hahaha, your guards no match for Scourge!", "What?  This not Naxxramas! ...", "You spare parts! ...",
            // "Why you run away? We make your corpse into Scourge.", "No worry, we find you."
            static immutable uint[8] cries = [12_325, 12_326, 12_327, 12_328, 12_329, 12_330, 12_342, 12_343];
            me.yellToZone(me.self, cries[me.random(8)]);
            steps.after(Step.cry, (65 + me.random(236)).seconds);
            return;
        }
        Location near;
        const foe = me.randomTarget;
        if (foe && me.locationOf(foe, near))
        {
            const angle = me.random(628) / 100.0f;
            near = Location(near.x + 5 * cos(angle), near.y + 5 * sin(angle), near.z, near.orientation);
            if (const one = keep(me, me.summon(flameshocker, near, 3_600_000)))
            {
                me.castAs(one, spawnIn, one, triggered: true);
                me.attack(one, foe);
            }
        }
        steps.after(Step.flameshocker, 2.seconds);
    }

    /// `one` kept among its Flameshockers, if there is room; nothing if not (and then it goes).
    private EntityRef keep(ref CreatureContext me, EntityRef one)
    {
        if (!one)
            return one;
        foreach (ref slot; shockers)
            if (!slot)
                return slot = one;
        me.despawn(one);
        return EntityRef.init;
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        foreach (ref slot; shockers)
            if (slot == e.summoned)
                slot = EntityRef.init;
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        steps.clear();
        foreach (ref slot; shockers)
            if (slot)
            {
                me.despawn(slot);
                slot = EntityRef.init;
            }
        const here = me.location;
        const undercity = here.x > 0; // the Undercity lies east of Stormwind, at positive x
        me.castSelf(undercity ? 28_699 : 28_424, triggered: true); // Summon Faint / Cracked Necrotic Crystal
        me.removeAura(me.self, aura);
        // Lady Sylvanas Windrunner: "The Scourge attack against my court has been eliminated. ...";
        // Highlord Bolvar Fordragon: "Good work, one and all!  The Scourge at the castle have been defeated."
        if (const leader = me.creatureNearby(undercity ? 10_181 : 1748, 100))
            me.yellToZone(leader, undercity ? 12_331 : 12_318);
    }
}

unittest
{
    import dmangos.content.testhost : Driven;

    auto m = Driven!(dmangos.content.scourgeinvasion).make("npc_pallid_horror");
    m.raise(Spawned());
    assert(m.host.did("cast 28313") && m.host.did("summon 16383") && m.host.did("cast as 16383 28234"), "its ring");
    m.host.fighting = true;
    m.raise(EnteredCombat(m.host.player));
    m.tick(5000);
    assert(m.host.did("zone yell 1 12325"), "a cry to the city");
    m.raise(Died());
    assert(m.host.did("cast 28699") && m.host.did("despawn other 16383"), "its crystal; its Flameshockers gone");
}
