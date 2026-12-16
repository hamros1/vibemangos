/// Build 8606 spells and the imported Mana-Tombs spell lists and beacons.
/// Ten Ton Hammer's February 2007 Mana-Tombs guide describes the volley and Shaffar's beacon cycle.
///
/// The stasis chambers and Cryo-Engineer Sha'heen, after CMaNGOS-tbc's `boss_yor` and `mana_tombsScripts` (their
/// lines, timers and places), the world DB (Sha'heen's `script_waypoint` path) and 2.4.3's Spell.dbc:
/// - A Mana-Tombs Stasis Chamber opened: its Ethereum Prisoner, held (C_C_D, the blue banish state), is freed as
///   Ambassador Pax'ivi: his thanks to the player, the player's Stasis Chambers credit (QID 10977), his warning eight
///   seconds on; he goes ten minutes later.
/// - Shaffar's Stasis Chamber opened: its prisoner (the purple banish state) is Yor, who two seconds on turns hostile
///   and attacks the player.
/// - Sha'heen, come: his teleport, his check of his body and his words to the player who brought him, the control
///   panel, then the quest. Someone Else's Hard Work Pays Off taken: his walk to the nether collectors, three attacks
///   to beat off on the way (theurgists and spellbinders, sorcerers and crypt raiders, two Nexus Terrors), his words at
///   each collector, a rest of half a minute near the end, then Shadow Lord Xiraxis: his words, his run to them, his
///   words with Sha'heen's, his attack; dead, Sha'heen's words, the party's credit, and Sha'heen runs out.
module dmangos.content.manatombs;

import core.time : Duration;
import std.algorithm.searching : canFind;
import dmangos.scripting;
import dmangos.scripting.encounter : retry;

private enum : uint { pandemonius = 18_341, tavarok = 18_343, shaffar = 18_344, beacon = 18_431, apprentice = 18_430 }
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
    void on(ref InstanceContext c, const ref CreatureEngaged e)
    {
        state(c, e.creature.entry, EncounterState.inProgress);
    }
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
        if (e.spell == 32_358 || e.spell == 38_759) me.sayText(21_067);
        if (repeating || (e.spell != 32_325 && e.spell != 38_760)) return;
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
        if (who) me.castSpell(spell, who, triggered: true);
        if (--left) steps.after(step, tuned!PandemoniusNumbers.blastInterval);
    }
    void on(ref CreatureContext me, const ref EnteredCombat e) { me.sayText(17_771 + me.random(3)); }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer) me.sayText(17_774 + me.random(2));
    }
    void on(ref CreatureContext me, const ref Died e) { steps.clear(); me.sayText(17_776); }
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
    @source("2007 dungeon guide lists Frost Nova and Blink; their sequence and delay are estimated")
    Duration blinkDelay = 1.seconds;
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
        { greeted = true; me.sayText(17_784); }
    }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        heroic = me.askDungeon(heroicMode) != 0;
        me.sayText(17_780 + me.random(3));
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
            result = me.castSelf(32_371);
            if (result == ActionResult.ok && me.random(4) == 0) me.sayText(17_783);
            delay = heroic ? n.heroicBeaconEvery : n.beaconEvery;
            break;
        case Step.bolt:
            result = me.castSpell(me.random(2) ? 32_363 : 32_364, me.victim);
            delay = heroic ? n.heroicBoltEvery : n.boltEvery;
            break;
        case Step.nova:
            result = me.castSelf(32_365);
            if (result == ActionResult.ok) steps.after(Step.blink, n.blinkDelay);
            delay = heroic ? n.heroicNovaEvery : n.novaEvery;
            break;
        case Step.blink:
            if (me.castSelf(34_605) != ActionResult.ok) steps.after(step, retry);
            return;
        }
        steps.after(step, result == ActionResult.ok ? delay : retry);
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer) me.sayText(17_778 + me.random(2));
    }
    void on(ref CreatureContext me, const ref Died e) { steps.clear(); me.sayText(17_777); }
    void on(ref CreatureContext me, const ref Evaded e) { steps.clear(); }
}

private enum : uint { prisoner = 22_927, yor = 22_930, paxivi = 22_928 }
private enum Tag freed = tag!"manatombs.freed";

/// A stasis chamber of the Mana-Tombs or Shaffar's: opened, it frees the prisoner it holds.
@gameObject("go_stasis_chamber_mana_tombs", "go_stasis_chamber_shaffar")
struct StasisChamber
{
    void on(ref GameObjectContext go, const ref ObjectUsed e)
    {
        if (const held = go.creatureNearby(prisoner, 2))
            go.signal(held, freed, cast(int) e.player.guid);
    }
}

/// An Ethereum Prisoner in a stasis chamber: Ambassador Pax'ivi in the Mana-Tombs' chamber, Yor in Shaffar's (the one
/// west of the tombs' middle, as CMaNGOS tells them apart).
@creature("npc_ethereum_prisoner_dungeon")
struct EthereumPrisoner
{
    // own timers: the credit half a second and the warning eight and a half after Pax'ivi's freeing; Yor's two
    // seconds before he attacks.
    enum Step : ubyte { credit, warning, attack }
    Schedule!Step steps;
    EntityRef freer;
    bool isYor, isFree;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        isYor = me.location.x <= 0;
        isFree = false;
        me.castSelf(35_465, triggered: true); // C_C_D
        me.castSelf(isYor ? 32_566 : 39_650, triggered: true); // Purple Banish State, Blue Banish State
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != freed || isFree)
            return;
        isFree = true;
        freer = EntityRef(cast(uint) e.value);
        me.removeAura(me.self, 35_465);
        me.removeAura(me.self, isYor ? 32_566 : 39_650);
        if (isYor)
        {
            me.changeEntry(yor);
            steps.after(Step.attack, 2.seconds);
            return;
        }
        me.changeEntry(paxivi);
        me.face(freer);
        me.sayText(20_633, freer); // "I... I am free! Ethereum were planning on torturing me ..."
        steps.after(Step.credit, 500.msecs);
        steps.after(Step.warning, 8500.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.credit:
            me.castAs(freer, 39_660, freer); // QID 10977: Stasis Chambers of the Mana-Tombs
            break;
        case Step.warning:
            me.sayText(20_634, freer); // "Know this, $r. Within Shaffar's chambers at the end of these tombs ..."
            me.despawn(600_000);
            break;
        case Step.attack:
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            me.setFaction(Faction.monster);
            if (me.alive(freer))
                me.attack(freer);
            break;
        }
    }
}

/// Cryo-Engineer Sha'heen: his arrival, then his walk to the nether collectors (Someone Else's Hard Work Pays Off).
@creature("npc_shaheen")
struct Shaheen
{
    enum uint quest = 10_218, xiraxis = 19_666;
    Escort escort = { despawnAfterMs: 0 };
    // own timers: his arrival's and his talk's beats (CMaNGOS's dialogue), Xiraxis's.
    enum Step : ubyte
    {
        teleport, checkBody, welcome, panel, ready, started, found, rest, readyToGo, xiraxis2, xiraxis3, xiraxisFights,
        right, thanks,
    }
    Schedule!Step steps;
    EntityRef villain;
    ubyte attackers; // of the attack being beaten off

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.rangedMode(on: true, 35);
        steps.after(Step.teleport, 0.seconds);
    }

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != quest || escort.active)
            return;
        escort.start(me, e.player, e.quest);
        me.sayText(17_246); // "This should't take very long. Just watch my back as I empty these nether collectors."
        steps.after(Step.started, 5.seconds);
    }

    private void ambush(ref CreatureContext me, uint entry, Location at, uint despawnMs, bool attacks)
    {
        if (me.summon(entry, at, despawnMs, attacks ? me.self : EntityRef.init))
            ++attackers;
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        switch (escort.reached(me, e) + 1)
        {
        case 8:
            escort.paused = true;
            me.sayText(17_249); // "Looking at these energy levels, Shaffar was set to make a killing!"
            ambush(me, 18_315, Location(-375.86, -129.16, -0.95, 4.82), 60_000, attacks: true);
            ambush(me, 18_315, Location(-370.67, -199.79, -0.95, 1.52), 60_000, attacks: true);
            ambush(me, 18_312, Location(-371.12, -129.07, -0.95, 4.82), 60_000, attacks: true);
            ambush(me, 18_312, Location(-375.18, -199.58, -0.95, 1.52), 60_000, attacks: true);
            break;
        case 9: me.sayText(17_251); break; // "That should do it..."
        case 14:
            me.sayText(17_252); // "Hrm, now where is the next collector?"
            steps.after(Step.found, 6.seconds);
            break;
        case 18:
            escort.paused = true;
            me.sayText(17_255); // "There can't be too many more of these collectors. Just keep me safe as I do my job."
            ambush(me, 18_313, Location(-278.17, -195.50, 0.68, 1.22), 60_000, attacks: true);
            ambush(me, 18_313, Location(-234.51, -197.03, -0.95, 1.92), 60_000, attacks: true);
            ambush(me, 18_311, Location(-282.28, -194.44, 0.44, 1.22), 60_000, attacks: true);
            ambush(me, 18_311, Location(-231.15, -194.53, -0.95, 1.52), 60_000, attacks: true);
            break;
        case 25:
            ambush(me, 19_307, Location(-37.30, -222.44, -0.33, 3.01), 240_000, attacks: false);
            ambush(me, 19_307, Location(-15.76, -225.36, 0.79, 2.93), 240_000, attacks: false);
            break;
        case 27:
            if (attackers)
                escort.paused = true;
            me.sayText(17_256); // "What do we have here? I thought you said the area was secure? ..."
            break;
        case 30:
            me.emoteState(69); // (working)
            steps.after(Step.rest, 12.seconds);
            break;
        case 31: me.sayText(17_261); break; // "Ok break time is OVER. Let's go!"
        case 41:
            escort.paused = true;
            villain = me.summon(xiraxis, Location(-47.10, -0.49, -0.95, 3.45), 60_000);
            if (villain)
            {
                me.sayAs(villain, 17_241); // "Bravo! Bravo! Good show... I couldn't convince you to work for me, ..."
                me.moveCreature(villain, Location(-67.49, -74.55, -0.86), 1, run: true);
            }
            break;
        case 42: me.groupQuestEvent(escort.player, quest); break;
        default: break;
        }
    }

    void on(ref CreatureContext me, const ref SummonedArrived e)
    {
        if (e.summoned == villain && e.point == 1)
        {
            // "Your plan was a good one, Sha'heen, and you would have gotten away with it ..."
            me.sayAs(villain, 17_243);
            steps.after(Step.xiraxis2, 6.seconds);
        }
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        if (!me.alive(me.self))
            return;
        if (e.summoned == villain)
        {
            me.emote(15); // (roars)
            steps.after(Step.right, 3.seconds);
            return;
        }
        if (attackers && --attackers == 0)
        {
            escort.paused = false;
            me.emoteState(0);
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.teleport:
            me.castSelf(34_427); // Ethereal Teleport
            me.npcFlags(0);
            steps.after(Step.checkBody, 1.seconds);
            break;
        case Step.checkBody:
            me.sayText(17_228); // "%s checks to make sure his body is intact."
            steps.after(Step.welcome, 3.seconds);
            break;
        case Step.welcome:
            if (me.owner && me.owner.isPlayer) // "You made it! Well done, $r. Now if you'll excuse me, ..."
                me.sayText(17_229, me.owner);
            steps.after(Step.panel, 5.seconds);
            break;
        case Step.panel:
            me.sayText(17_230); // "%s expertly manipulates the control panel."
            steps.after(Step.ready, 3.seconds);
            break;
        case Step.ready:
            me.sayText(17_231); // "Let's not waste any time! Take anything that isn't nailed down to the floor ..."
            me.emoteState(0);
            me.restoreNpcFlags();
            break;
        case Step.started: me.sayText(17_248); break; // "Fantastic! Let's move on, shall we?"
        case Step.found: me.sayText(17_254); break; // "Ah, there it is. Follow me, fleshling."
        case Step.rest:
            me.sayText(17_258); // "We're close to the exit. I'll let you rest for about thirty seconds, ..."
            me.emoteState(0);
            steps.after(Step.readyToGo, 20.seconds);
            break;
        case Step.readyToGo: me.sayText(17_260); break; // "Are you ready to go?"
        case Step.xiraxis2:
            me.sayText(17_263); // "Oh really? And what might that be?"
            steps.after(Step.xiraxis3, 4.seconds);
            break;
        case Step.xiraxis3:
            if (me.alive(villain))
                me.sayAs(villain, 17_244); // "Never underestimate the other ethereal's greed!"
            steps.after(Step.xiraxisFights, 3.seconds);
            break;
        case Step.xiraxisFights:
            if (!me.alive(villain))
                break;
            me.unitFlagsOf(villain, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            me.attack(villain, me.self);
            break;
        case Step.right:
            me.sayText(17_264); // "He was right, you know. I'll have to take that tag-line for my own... ..."
            steps.after(Step.thanks, 7.seconds);
            break;
        case Step.thanks:
            me.sayText(17_265); // "Thanks and good luck!"
            escort.run = true;
            escort.paused = false;
            break;
        }
    }

    void on(ref CreatureContext me, const ref Died e) { escort.fail(me); }
}
