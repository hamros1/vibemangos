/// Build 8606 spells and the imported Mana-Tombs spell lists and beacons.
/// Ten Ton Hammer's February 2007 Mana-Tombs guide describes the volley and Shaffar's beacon cycle.
module dmangos.content.manatombs;

import core.time : Duration;
import std.algorithm.searching : canFind;
import dmangos.scripting;
import dmangos.scripting.encounter : retry;

private enum : uint { pandemonius = 18341, tavarok = 18343, shaffar = 18344, beacon = 18431, apprentice = 18430 }
private enum bosses = [pandemonius, tavarok, shaffar];
private enum heroicMode = 100;

@instance("instance_mana_tombs")
struct ManaTombs
{
    EncounterState[3] fights;
    @transient EntityRef[] adds, originalBeacons;
    @transient EntityRef prince;

    void on(ref InstanceContext c, const ref Asked e)
    {
        if (e.id == heroicMode) c.answer(c.heroic);
        foreach (i, entry; bosses) if (e.id == entry) c.answer(fights[i]);
    }
    void on(ref InstanceContext c, const ref CreatureLoaded e)
    {
        if (e.creature.entry == shaffar) prince = e.creature;
        if (e.creature.entry == beacon && !e.summoned && !originalBeacons.canFind(e.creature))
            originalBeacons ~= e.creature;
        if (e.summoned && (e.creature.entry == beacon || e.creature.entry == apprentice))
        {
            adds ~= e.creature;
            if (prince)
                if (auto enemy = c.victimOf(prince)) c.attack(e.creature, enemy);
        }
    }
    private void state(ref InstanceContext c, uint entry, EncounterState value)
    {
        foreach (i, boss; bosses)
        {
            if (entry != boss || fights[i] == EncounterState.done) continue;
            fights[i] = value;
            if (entry == shaffar && value != EncounterState.inProgress)
            {
                foreach (add; adds) c.despawn(add);
                adds = null;
                if (value == EncounterState.failed)
                    foreach (b; originalBeacons) if (!c.alive(b)) c.respawnCreature(b);
            }
            c.checkpoint();
        }
    }
    void on(ref InstanceContext c, const ref CreatureEngaged e) { state(c, e.creature.entry, EncounterState.inProgress); }
    void on(ref InstanceContext c, const ref CreatureDied e) { state(c, e.creature.entry, EncounterState.done); }
    void on(ref InstanceContext c, const ref CreatureEvaded e) { state(c, e.creature.entry, EncounterState.failed); }
    void on(ref InstanceContext c, const ref Restored e)
    {
        foreach (i, entry; bosses) if (fights[i] == EncounterState.inProgress)
            state(c, entry, c.entryKilled(entry) ? EncounterState.done : EncounterState.failed);
    }
}

@tunables("boss_pandemonius")
struct PandemoniusNumbers
{
    @source("Ten Ton Hammer, 2007: five Void Blasts in one volley") uint blasts = 5;
    @source("estimate: one second between hits in the volley") Duration blastInterval = 1.seconds;
}

@creature("boss_pandemonius")
struct Pandemonius
{
    enum Step : ubyte { blast }
    Schedule!Step steps;
    uint spell, left;
    bool repeating;

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 32358 || e.spell == 38759) me.sayText(21067);
        if (repeating || (e.spell != 32325 && e.spell != 38760)) return;
        spell = e.spell;
        const count = tuned!PandemoniusNumbers.blasts;
        left = count ? count - 1 : 0;
        if (left) steps.after(Step.blast, tuned!PandemoniusNumbers.blastInterval);
    }
    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat || !left) return;
        auto who = me.selectTarget(Pick.random, PickFilter.player);
        repeating = true;
        scope(exit) repeating = false;
        if (who) me.castSpell(spell, who, true);
        if (--left) steps.after(step, tuned!PandemoniusNumbers.blastInterval);
    }
    void on(ref CreatureContext me, const ref EnteredCombat e) { me.sayText(17771 + me.random(3)); }
    void on(ref CreatureContext me, const ref KilledUnit e) { if (e.victim.isPlayer) me.sayText(17774 + me.random(2)); }
    void on(ref CreatureContext me, const ref Died e) { steps.clear(); me.sayText(17776); }
    void on(ref CreatureContext me, const ref Evaded e) { steps.clear(); left = 0; }
}

@tunables("boss_nexusprince_shaffar")
struct ShaffarNumbers
{
    @source("estimate from ScriptDev2, 16–20s on normal") Duration beaconEvery = 18.seconds;
    @source("estimate from ScriptDev2, heroic") Duration heroicBeaconEvery = 15.seconds;
    @source("estimate from ScriptDev2, 3–5s on normal") Duration boltEvery = 4.seconds;
    @source("estimate from ScriptDev2, 1–2s on heroic") Duration heroicBoltEvery = 1500.msecs;
    @source("estimate from ScriptDev2, 16–25s on normal") Duration novaEvery = 20.seconds;
    @source("estimate from ScriptDev2, 12–20s on heroic") Duration heroicNovaEvery = 16.seconds;
    @source("2007 dungeon guide lists Frost Nova and Blink; their sequence and delay are estimated") Duration blinkDelay = 1.seconds;
    @source("estimate from ScriptDev2 for the one-time approach line") float greetingDistance = 100;
}

@creature("boss_nexusprince_shaffar")
struct Shaffar
{
    enum Step : ubyte { bolt, nova, blink, summon }
    Schedule!Step steps;
    bool greeted, heroic;

    void on(ref CreatureContext me, const ref UnitInSight e)
    {
        if (!greeted && e.unit.isPlayer && me.distanceTo(e.unit) < tuned!ShaffarNumbers.greetingDistance)
        { greeted = true; me.sayText(17784); }
    }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        heroic = me.askDungeon(heroicMode) != 0;
        me.sayText(17780 + me.random(3));
        auto n = tuned!ShaffarNumbers;
        steps.after(Step.summon, heroic ? n.heroicBeaconEvery : n.beaconEvery);
        steps.after(Step.bolt, heroic ? n.heroicBoltEvery : n.boltEvery);
        steps.after(Step.nova, heroic ? n.heroicNovaEvery : n.novaEvery);
    }
    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat) return;
        ActionResult result;
        Duration delay;
        auto n = tuned!ShaffarNumbers;
        final switch (step)
        {
        case Step.summon:
            result = me.castSelf(32371);
            if (result == ActionResult.ok && me.random(4) == 0) me.sayText(17783);
            delay = heroic ? n.heroicBeaconEvery : n.beaconEvery;
            break;
        case Step.bolt:
            result = me.castSpell(me.random(2) ? 32363 : 32364, me.victim);
            delay = heroic ? n.heroicBoltEvery : n.boltEvery;
            break;
        case Step.nova:
            result = me.castSelf(32365);
            if (result == ActionResult.ok) steps.after(Step.blink, n.blinkDelay);
            delay = heroic ? n.heroicNovaEvery : n.novaEvery;
            break;
        case Step.blink:
            if (me.castSelf(34605) != ActionResult.ok) steps.after(step, retry);
            return;
        }
        steps.after(step, result == ActionResult.ok ? delay : retry);
    }
    void on(ref CreatureContext me, const ref KilledUnit e) { if (e.victim.isPlayer) me.sayText(17778 + me.random(2)); }
    void on(ref CreatureContext me, const ref Died e) { steps.clear(); me.sayText(17777); }
    void on(ref CreatureContext me, const ref Evaded e) { steps.clear(); }
}
