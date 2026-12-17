/// The Steamvault on build 8606. Boss spell lists supply combat casts on both difficulties.
/// The two panels, repair waves and distiller race are described in Ten Ton Hammer (June
/// 2007) and WoWWiki revisions 1478856, 1479000 and 1630400.
module dmangos.content.steamvault;

import std.algorithm.searching : canFind;
import dmangos.scripting;
import dmangos.scripting.encounter : between, retry, where;

/// Warlord's Rage, the distiller's and Kalithresh's: his script casts its pulses and its end.
immutable SpellRule[] spellRules = [
    SpellRule(31_543, pulsesOnCreature: false), SpellRule(37_081, pulsesOnCreature: false),
];

private enum : uint { thespia = 17_797, steamrigger = 17_796, kalithresh = 17_798,
    waterElemental = 17_917, mechanic = 17_951, distiller = 17_954, mainDoor = 183_049 }
private enum bosses = [thespia, steamrigger, kalithresh];
private enum panels = [184_125u, 184_126u];
enum Tag usePanel = tag!"steamvault.use_panel", heroicMode = tag!"steamvault.heroic_mode",
    stopRage = tag!"steamvault.stop_rage";

@instance("instance_steam_vault")
struct Steamvault
{
    EncounterState[3] fights;
    bool[2] used;
    @transient EntityRef door;
    @transient EntityRef[2] controls;
    @transient EntityRef[] workers, guards, tanks;

    void on(ref InstanceContext c, const ref Asked e)
    {
        foreach (i, boss; bosses) if (e.id == boss) c.answer(fights[i]);
        if (e.id == heroicMode) c.answer(c.heroic);
    }
    void on(ref InstanceContext c, const ref ObjectLoaded e)
    {
        if (e.object.entry == mainDoor) door = e.object;
        else if (e.object.entry == panels[0]) controls[0] = e.object;
        else if (e.object.entry == panels[1]) controls[1] = e.object;
        else return;
        applyDoors(c);
    }
    private void applyDoors(ref InstanceContext c)
    {
        foreach (i, panel; controls)
        {
            if (!panel) continue;
            bool available = fights[i] == EncounterState.done && !used[i];
            c.objectFlags(panel, available ? 0 : ObjectFlag.noInteract, available ? ObjectFlag.noInteract : 0);
            if (used[i]) c.door(panel, true);
        }
        if (door) c.door(door, used[0] && used[1] && fights[2] != EncounterState.inProgress);
    }
    void on(ref InstanceContext c, const ref Signal e)
    {
        if (e.id != usePanel) return;
        foreach (i, panel; controls)
            if (e.from == panel && !used[i] && fights[i] == EncounterState.done)
            {
                used[i] = true;
                applyDoors(c);
                c.checkpoint();
            }
    }
    void on(ref InstanceContext c, const ref CreatureLoaded e)
    {
        switch (e.creature.entry)
        {
        case mechanic: if (e.summoned) workers ~= e.creature; break;
        case waterElemental:
            if (fights[0] == EncounterState.done) c.despawn(e.creature);
            else if (!guards.canFind(e.creature)) guards ~= e.creature;
            break;
        case distiller: if (!tanks.canFind(e.creature)) tanks ~= e.creature; break;
        default: break;
        }
    }
    private void state(ref InstanceContext c, uint entry, EncounterState value)
    {
        foreach (i, boss; bosses)
        {
            if (boss != entry || fights[i] == EncounterState.done) continue;
            fights[i] = value;
            if (entry == thespia && value == EncounterState.failed) c.respawnKilled(waterElemental);
            if (entry == thespia && value == EncounterState.done)
                foreach (g; guards) if (c.alive(g)) c.despawn(g); // Patch 2.1: surviving guards leave on her death.
            if (entry == steamrigger && value != EncounterState.inProgress)
            {
                foreach (w; workers) c.despawn(w);
                workers = null;
            }
            if (entry == kalithresh && value == EncounterState.failed)
                foreach (t; tanks)
                {
                    if (!c.alive(t)) c.respawnCreature(t);
                    c.unitFlags(t, UnitFlag.uninteractible);
                    c.removeAura(t, 31_543);
                }
            applyDoors(c);
            c.checkpoint();
        }
    }
    void on(ref InstanceContext c, const ref CreatureEngaged e)
    {
        state(c, e.creature.entry, EncounterState.inProgress);
        if (e.creature.entry == thespia)
            foreach (g; guards) if (c.alive(g)) c.attack(g, e.enemy);
    }
    void on(ref InstanceContext c, const ref CreatureDied e)
    {
        state(c, e.creature.entry, EncounterState.done);
    }
    void on(ref InstanceContext c, const ref CreatureEvaded e) { state(c, e.creature.entry, EncounterState.failed); }
    void on(ref InstanceContext c, const ref Restored e)
    {
        foreach (i, boss; bosses)
            if (fights[i] == EncounterState.inProgress)
                state(c, boss, c.entryKilled(boss) ? EncounterState.done : EncounterState.failed);
        applyDoors(c);
    }
}

@gameObject("go_main_chambers_access_panel")
struct AccessPanel
{
    void on(ref GameObjectContext go, const ref ObjectUsed e)
    {
        go.signalDungeon(usePanel);
        go.consume();
    }
}

@creature("boss_hydromancer_thespia")
struct Thespia
{
    bool secondCast;
    void on(ref CreatureContext me, const ref EnteredCombat e) { me.sayText(17_696 + me.random(3)); }
    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if ((e.spell != 25_033 && e.spell != 31_718) || secondCast) return;
        if (e.spell == 25_033 && me.random(2)) me.sayText(19_456);
        if (!me.askDungeon(heroicMode)) return;
        // Heroic clouds and winds each pick two players when the party offers a second target.
        secondCast = true;
        scope (exit) secondCast = false;
        auto target = me.selectTarget(Pick.random, PickFilter.player);
        if (target == e.target)
        {
            target = me.selectTarget(Pick.topThreat, PickFilter.player);
            if (target == e.target) target = me.selectTarget(Pick.topThreat, PickFilter.player, 1);
        }
        if (!target) target = e.target;
        if (target) me.castSpell(e.spell, target, triggered: true);
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer) me.sayText(17_701 + me.random(2));
    }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(17_704); }
}

// The three spell_target_position rows of the server-only Summon Gnome spells 31528–30.
private enum workshop = [Location(-316.101, -166.444, -7.667), Location(-348.497, -161.719, -7.667),
    Location(-331.162, -112.213, -7.667)];

@creature("boss_mekgineer_steamrigger")
struct Steamrigger
{
    enum Step : ubyte { extra }
    Schedule!Step steps;
    uint waves;
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(17_716 + me.random(4));
        if (me.askDungeon(heroicMode)) steps.every(Step.extra, 7.seconds);
    }
    void on(ref CreatureContext me, const ref Damaged e)
    {
        while (waves < 3 && e.after <= 75 - 25 * waves)
        {
            ++waves;
            me.sayText(14_602);
            foreach (spot; workshop) me.summon(mechanic, spot);
            // June 2007 guide counted four; July 2008 WoWWiki observed three to five.
            me.summon(mechanic, workshop[me.random(3)]);
        }
    }
    void on(ref CreatureContext me, Step step)
    {
        if (me.inCombat) me.summon(mechanic, workshop[me.random(3)]);
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer) me.sayText(17_720 + me.random(3));
    }
    void on(ref CreatureContext me, const ref Evaded e) { steps.clear(); waves = 0; }
    void on(ref CreatureContext me, const ref Died e) { steps.clear(); me.sayText(17_723); }
}

@creature("mob_steamrigger_mechanic")
struct SteamriggerMechanic
{
    enum Step : ubyte { approach, repair }
    Schedule!Step steps;
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.defensive);
        if (me.owner) steps.after(Step.approach, 100.msecs);
    }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        if (!me.owner) steps.after(Step.approach, 15.seconds); // ScriptDev2 estimate for the workshop's resident crew.
    }
    void on(ref CreatureContext me, const ref Evaded e) { steps.clear(); }
    void on(ref CreatureContext me, Step step)
    {
        auto boss = me.owner;
        if (!boss) boss = me.creatureNearby(steamrigger, 100);
        if (!boss || !me.alive(boss) || me.askDungeon(steamrigger) != EncounterState.inProgress) return;
        if (me.distanceTo(boss) > 15) // SpellRange.dbc row 11 for both Repairs
        {
            if (me.inCombat) me.moveNow(where(me, boss), 1);
            else me.follow(boss, 4);
            steps.after(Step.approach, 1.seconds);
            return;
        }
        me.follow(EntityRef.init);
        auto result = me.castSpell(me.askDungeon(heroicMode) ? 37_936 : 31_532, boss);
        steps.after(Step.repair, result == ActionResult.ok ? 25.seconds : retry);
    }
    void on(ref CreatureContext me, const ref Damaged e)
    {
        me.interrupt();
        steps.after(Step.repair, 4.seconds); // WoWWiki reports a 3–4 second reprieve on heroic.
    }
}

@creature("mob_naga_distiller")
struct Distiller
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.unitFlags(UnitFlag.uninteractible);
        me.melee(on: false);
        me.combatMovement(on: false);
        me.reactState(Reaction.passive);
    }
    void on(ref CreatureContext me, const ref Died e)
    {
        EntityRef[1] boss;
        if (me.creaturesNearby(kalithresh, 100, boss[])) me.signal(boss[0], stopRage);
    }
}

@creature("boss_warlord_kalithresh")
struct Kalithresh
{
    enum Step : ubyte { selectTank, pulse, finish }
    Schedule!Step steps;
    EntityRef draining;
    EntityRef[] used;
    static immutable Area[] areas = [around("greeting", 45, once: true)];
    Watched!areas watched;
    void on(ref CreatureContext me, Arrived!"greeting" e) { me.sayText(17_724); }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(17_726 + me.random(3));
        steps.after(Step.selectTank, between(me, 15_000, 20_000));
    }
    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat) return;
        if (step == Step.pulse)
        {
            if (draining && me.alive(draining)) me.castAs(draining, 37_076, me.self, triggered: true);
            return;
        }
        if (step == Step.finish)
        {
            if (draining && me.alive(draining))
            {
                me.castSelf(36_453, triggered: true);
                me.unitFlagsOf(draining, UnitFlag.uninteractible, set: true);
            }
            resume(me);
            return;
        }
        EntityRef[16] found;
        float nearest = float.max;
        foreach (t; found[0 .. me.creaturesNearby(distiller, 100, found[])])
        {
            const distance = me.distanceTo(t);
            if (!used.canFind(t) && me.alive(t) && distance < nearest)
            { draining = t; nearest = distance; }
        }
        if (!draining) return;
        used ~= draining;
        me.sayText(17_725);
        me.unitFlagsOf(draining, UnitFlag.uninteractible, set: false);
        steps.after(Step.selectTank, between(me, 35_000, 45_000));
        me.combatMovement(on: false);
        me.melee(on: false);
        me.moveNow(where(me, draining), 1);
    }
    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != 1 || !draining) return;
        me.face(draining);
        me.melee(on: true); // He keeps swinging while the distiller channels.
        me.castAs(draining, 31_543, me.self, triggered: true);
        me.castSelf(37_081, triggered: true);
        steps.every(Step.pulse, 3.seconds); // 31543 triggers 37076.
        steps.after(Step.finish, 12.seconds); // SpellDuration.dbc
    }
    private void resume(ref CreatureContext me)
    {
        steps.cancel(Step.pulse);
        draining = EntityRef.init;
        me.removeAura(me.self, 31_543);
        me.removeAura(me.self, 37_076);
        me.removeAura(me.self, 37_081);
        me.combatMovement(on: true);
        me.melee(on: true);
    }
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != stopRage || e.from != draining) return;
        steps.cancel(Step.finish);
        resume(me);
    }
    void on(ref CreatureContext me, const ref Evaded e) { steps.clear(); draining = EntityRef.init; used = null; }
    void on(ref CreatureContext me, const ref KilledUnit e) { if (e.victim.isPlayer) me.sayText(17_729); }
    void on(ref CreatureContext me, const ref Died e) { steps.clear(); me.sayText(17_730); }
}
