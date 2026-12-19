/// Shadow Labyrinth, build 8606. The March 2007 Ten Ton Hammer guide describes these encounters.
/// Blackheart's five inciters (CMaNGOS-tbc's `dummy_blackheart_the_inciter`) stand still and fight nobody themselves:
/// each holds its player's Incite Chaos charm. (Not done: their threat-swapping and dummy nukes, which keep CMaNGOS's
/// charmed players fighting; here the charm's own AI does.)
module dmangos.content.shadowlabyrinth;

import core.time : Duration;
import dmangos.scripting;
import dmangos.scripting.encounter : where, retry;
import dmangos.scripting.phases : noMoves;

private enum
    : uint { hellmaw = 18_731, blackheart = 18_667, vorpil = 18_732, ritualist = 18_794, portal = 19_224,
    traveler = 19_226 }
private enum uint murmur = 18_708;
private enum bosses = [hellmaw, blackheart, vorpil, murmur];
private enum Tag released = tag!"shadowlabyrinth.hellmaw_released";
private enum Tag checkChains = tag!"shadowlabyrinth.check_chains";
private enum Tag incitePlayer = tag!"shadowlabyrinth.incite_player";
private enum Tag murmurPlaced = tag!"shadowlabyrinth.murmur_placed";
private enum Tag murmurHallOpen = tag!"shadowlabyrinth.murmur_hall_open";
private enum Tag gatherAtTouch = tag!"shadowlabyrinth.gather_at_touch";
private enum : uint { refectory = 183_296, screamingHall = 183_295 }

@instance("instance_shadow_labyrinth")
struct Labyrinth
{
    EncounterState[bosses.length] fights;
    bool hallOpen;
    @transient EntityRef ambassador, refectoryDoor, hallDoor, murmurRef;
    @transient EntityRef[] voids;
    // The Screaming Hall Door's world placement, watched from both sides.
    static immutable Area[] areas = [areaAt("hallApproach", Location(-156.503, -313.760, 17.019), 35)];
    Watched!areas watched;

    void on(ref InstanceContext c, const ref Asked e)
    {
        if (e.id == released) c.answer(c.allPlacementsKilled(ritualist));
        if (e.id == murmurHallOpen) c.answer(hallOpen);
        foreach (i, id; bosses) if (id == e.id) c.answer(fights[i]);
    }
    void on(ref InstanceContext c, const ref ObjectLoaded e)
    {
        if (e.object.entry == refectory) refectoryDoor = e.object;
        else if (e.object.entry == screamingHall) hallDoor = e.object;
        else return;
        doors(c);
    }
    private void doors(ref InstanceContext c)
    {
        if (refectoryDoor) c.door(refectoryDoor, fights[1] == EncounterState.done);
        if (hallDoor) c.door(hallDoor, hallOpen);
    }
    void on(ref InstanceContext c, Arrived!"hallApproach" e) { openHall(c); }
    private void openHall(ref InstanceContext c)
    {
        if (hallOpen || fights[2] != EncounterState.done) return;
        hallOpen = true;
        if (hallDoor) c.door(hallDoor, true);
        if (murmurRef) c.signal(murmurRef, murmurHallOpen);
    }
    void on(ref InstanceContext c, const ref CreatureLoaded e)
    {
        const id = e.creature.entry;
        if (id == hellmaw) ambassador = e.creature;
        if (id == murmur)
        {
            murmurRef = e.creature;
            c.signal(e.creature, murmurPlaced);
            if (hallOpen) c.signal(e.creature, murmurHallOpen);
        }
        if (e.summoned && (id == portal || id == traveler))
        {
            voids ~= e.creature;
            if (id == portal) c.castSpell(e.creature, 33_569, e.creature, triggered: true);
        }
    }
    void on(ref InstanceContext c, const ref CreatureDied e)
    {
        if (e.creature.entry == ritualist && ambassador && c.allPlacementsKilled(ritualist))
            c.signal(ambassador, checkChains);
        state(c, e.creature.entry, EncounterState.done);
    }
    private void state(ref InstanceContext c, uint id, EncounterState value)
    {
        foreach (i, boss; bosses)
        {
            if (id != boss || fights[i] == EncounterState.done) continue;
            fights[i] = value;
            if (id == vorpil && value != EncounterState.inProgress)
            {
                auto old = voids;
                voids = null;
                foreach (add; old) c.despawn(add);
                EntityRef[5] players;
                foreach (who; players[0 .. c.players(players[])])
                    if (watched.isInside(0, who))
                    {
                        openHall(c);
                        break;
                    }
            }
            doors(c);
            c.checkpoint();
        }
    }
    void on(ref InstanceContext c, const ref CreatureEngaged e)
    {
        state(c, e.creature.entry, EncounterState.inProgress);
    }
    void on(ref InstanceContext c, const ref CreatureEvaded e) { state(c, e.creature.entry, EncounterState.failed); }
    void on(ref InstanceContext c, const ref Restored e)
    {
        foreach (i, id; bosses) if (fights[i] == EncounterState.inProgress)
            state(c, id, c.entryKilled(id) ? EncounterState.done : EncounterState.failed);
        doors(c);
    }
}

@creature("boss_ambassador_hellmaw")
struct Ambassador
{
    enum Phase : ubyte { bound, free }
    // own timers: The one-shot check reads completed ritual kills after the chamber loads.
    enum Step : ubyte { chains }
    Phases!(Phase, noMoves!Phase, false) phase;
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
        me.castSelf(30_231, triggered: true);
        steps.after(Step.chains, 100.msecs);
    }
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == checkChains) phase.go(this, me, Phase.free);
    }
    void on(ref CreatureContext me, Step step)
    {
        if (me.askDungeon(released)) phase.go(this, me, Phase.free);
    }
    void on(ref CreatureContext me, Entered!(Phase.free) e)
    {
        me.removeAura(me.self, 30_231);
        me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
        me.reactState(Reaction.aggressive);
        me.walkPath(0);
    }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText([17_860u, 17_861u, 17_863u][me.random(3)]);
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer) me.sayText(17_864 + me.random(2));
    }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(17_866); }
}

@spell("spell_incite_chaos") @spellIds(33_676)
struct InciteChaos
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.caster.entry == blackheart && e.target.isPlayer)
            it.signal(e.caster, incitePlayer, cast(int) e.target.guid);
    }
}

@creature("boss_blackheart_the_inciter")
struct Blackheart
{
    enum Phase : ubyte { fighting, inciting }
    enum Step : ubyte { release }
    Phases!(Phase, noMoves!Phase, false) phase;
    Schedule!Step steps;
    EntityRef[5] controllers, victims;

    void on(ref CreatureContext me, const ref EnteredCombat e) { me.sayText(me.random(2) ? 17_563 : 17_565); }
    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 33_707) me.resetThreat();
        if (e.spell == 33_676) phase.go(this, me, Phase.inciting);
    }
    void on(ref CreatureContext me, Entered!(Phase.inciting) e)
    {
        me.sayText(16_433);
        me.pauseSpellList(true);
        me.melee(on: false);
        me.combatMovement(on: false);
        me.resetThreat();
        me.holdCombat(on: true); // the charmed are no enemies of his: none may be left to fight
        steps.after(Step.release, 15.seconds); // Incite Chaos Charm, SpellDuration.dbc.
    }
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != incitePlayer) return;
        const target = EntityRef(cast(uint) e.value);
        foreach (i, ref controller; controllers)
        {
            if (victims[i] == target) return;
            if (controller) continue;
            // Each invisible Inciter has a different hostile faction in creature_def.
            controller = me.summon(19_300 + cast(uint)i, where(me, target));
            if (controller)
            {
                victims[i] = target;
                me.castAs(controller, 33_684, target, triggered: true);
            }
            return;
        }
    }
    void on(ref CreatureContext me, Left!(Phase.inciting) e)
    {
        steps.clear();
        foreach (i, controller; controllers)
        {
            if (!controller) continue;
            me.removeAura(victims[i], 33_684);
            me.despawn(controller);
        }
        controllers[] = EntityRef.init;
        victims[] = EntityRef.init;
        me.pauseSpellList(false);
        me.melee(on: true);
        me.combatMovement(on: true);
        me.holdCombat(on: false);
    }
    void on(ref CreatureContext me, Step step)
    {
        phase.go(this, me, Phase.fighting);
        me.zoneCombat(); // those released are his enemies again
    }
    void on(ref CreatureContext me, const ref Evaded e) { phase.go(this, me, Phase.fighting); }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer) me.sayText(me.random(2) ? 17_573 : 19_528);
    }
    void on(ref CreatureContext me, const ref Died e)
    {
        phase.go(this, me, Phase.fighting);
        me.sayText(17_569);
    }
}

/// An invisible inciter of Blackheart's, holding one player's Incite Chaos charm: it stays where it came and fights
/// nobody.
@creature("dummy_blackheart_the_inciter")
struct Inciter
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
        me.melee(on: false);
    }
}

@tunables("boss_grandmaster_vorpil")
struct VorpilNumbers
{
    @source("ScriptDev2 estimate for the first Void Traveler") Duration firstTraveler = 11.seconds;
    @source("ScriptDev2 estimate for the first interval between travelers") Duration interval = 15.seconds;
    @source("ScriptDev2 estimate for acceleration between waves") Duration reduction = 1500.msecs;
    @source("ScriptDev2 estimate for the shortest interval") Duration fastest = 5.seconds;
    @source("ScriptDev2 estimate for the distance at which a traveler sacrifices itself") float sacrificeRange = 3;
}

@creature("boss_grandmaster_vorpil")
struct Vorpil
{
    enum Phase : ubyte { fighting, drawingShadows }
    // own timers: The traveler interval accelerates, and Rain of Fire follows a database-driven Draw Shadows.
    enum Step : ubyte { traveler, rain }
    static immutable Area[] areas = [around("greeting", 50, once: true)];
    Watched!areas watched;
    Phases!Phase phase;
    Schedule!Step steps;
    Duration interval;
    Location platform;

    void on(ref CreatureContext me, Arrived!"greeting" e) { me.say(-1_555_028); }
    void on(ref CreatureContext me, const ref Spawned e) { platform = me.location; }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(17_868 + me.random(3));
        // Build 8606 has the first portal spell. The world records all five portal destinations.
        foreach (spell; [33_566u, 33_614u, 33_615u, 33_567u, 33_616u])
        {
            Location at;
            if (me.spellDestination(spell, at))
                me.summon(portal, at);
        }
        auto n = tuned!VorpilNumbers;
        interval = n.interval;
        steps.after(Step.traveler, n.firstTraveler);
    }
    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell != 33_563) return;
        phase.go(this, me, Phase.drawingShadows);
    }
    void on(ref CreatureContext me, Entered!(Phase.drawingShadows) e)
    {
        me.combatMovement(on: false);
        me.pauseSpellList(true);
        me.teleport(platform); // Vorpil's placement is the centre of the altar.
        EntityRef[40] threats;
        foreach (target; threats[0 .. me.threatList(threats[])])
            if (target.isPlayer && me.alive(target)) me.teleport(target, platform);
        steps.after(Step.rain, 1.seconds); // Draw Shadows has a one-second stun.
    }
    void on(ref CreatureContext me, Left!(Phase.drawingShadows) e)
    {
        me.pauseSpellList(false);
        me.combatMovement(on: true);
    }
    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat) return;
        if (me.casting) { steps.after(step, retry); return; }
        if (step == Step.rain)
        {
            if (me.castSelf(me.heroic ? 39_363 : 33_617) != ActionResult.ok)
                steps.after(step, retry);
            else
                phase.go(this, me, Phase.fighting);
            return;
        }
        if (me.castSelf(33_582 + me.random(5), triggered: true) != ActionResult.ok) { steps.after(step,
            retry); return; }
        me.sayText(17_867);
        steps.after(step, interval);
        auto n = tuned!VorpilNumbers;
        interval = interval - n.reduction > n.fastest ? interval - n.reduction : n.fastest;
    }
    void on(ref CreatureContext me, const ref Evaded e)
    {
        steps.clear();
        phase.go(this, me, Phase.fighting);
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer) me.sayText(17_871 + me.random(2));
    }
    void on(ref CreatureContext me, const ref Died e) { steps.clear(); me.sayText(17_873); }
}

@creature("npc_void_traveler")
struct Traveler
{
    // own timers: The traveler checks its distance to Vorpil before sacrificing itself.
    enum Step : ubyte { approach }
    Schedule!Step steps;
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.melee(on: false);
        me.combatMovement(on: false);
        steps.after(Step.approach, 100.msecs);
    }
    void on(ref CreatureContext me, Step step)
    {
        auto boss = me.owner;
        if (!boss || !me.alive(boss)) { me.despawn(); return; }
        if (me.distanceTo(boss) <= tuned!VorpilNumbers.sacrificeRange)
        {
            me.castSelf(33_846, triggered: true);
            me.castSpell(me.heroic ? 39_364 : 33_783, boss, triggered: true);
            me.despawn();
            return;
        }
        me.moveNow(where(me, boss), 1, true);
        steps.after(step, retry);
    }
}

@creature("boss_murmur")
struct Murmur
{
    // own timers: these introductory casts run out of combat, after the Screaming Hall Door opens.
    enum Step : ubyte { suppression, wrath }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.combatMovement(on: false);
        me.setHealthPercent(40);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        me.setHealthPercent(40);
        if (me.askDungeon(murmurHallOpen))
            steps.every(Step.wrath, 3.seconds);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e) { steps.clear(); }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == murmurHallOpen && !me.inCombat && !steps.pending(Step.wrath))
        {
            steps.after(Step.suppression, 1.seconds);
            steps.every(Step.wrath, 3.seconds);
            return;
        }
        if (e.id == murmurPlaced && !me.inCombat)
            me.setHealthPercent(40);
        if (e.id != gatherAtTouch) return;
        const touched = EntityRef(cast(uint) e.value);
        Location at;
        if (!me.locationOf(touched, at)) return;
        EntityRef[40] enemies;
        foreach (target; enemies[0 .. me.threatList(enemies[])])
            if (target != touched && target.isPlayer && me.alive(target))
                me.teleport(target, at);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (me.inCombat)
            return;
        if (step == Step.suppression)
        {
            me.castSelf(33_332, triggered: true);
            return;
        }
        // The Cabal troops in the chamber beyond the Screaming Hall Door.
        EntityRef[32] nearby;
        EntityRef victim;
        uint eligible;
        foreach (entry; [18_632u, 18_634, 18_638, 18_639])
            foreach (target; nearby[0 .. me.creaturesNearby(entry, 98, nearby[])])
            {
                Location at;
                if (!me.alive(target) || !me.locationOf(target, at) || at.y >= -386)
                    continue;
                if (!me.random(++eligible))
                    victim = target;
            }
        if (victim)
            me.castSpell(33_331, victim, triggered: true);
    }
}

@spell("spell_murmur_chamber_attacks") @spellIds(33_331, 33_332)
struct MurmurChamberAttacks
{
    void on(ref SpellContext it, const ref TargetChecked e)
    {
        if (e.target.isPlayer || it.inCombat(e.target))
            it.exclude();
    }
}

// Cast cadence, including the melee and enemy-count conditions, comes from the spell lists.
@spell("spell_murmur_sonic_boom_cast") @spellIds(33_923, 38_796)
struct SonicBoomCast
{
    void on(ref SpellContext it, const ref CastStarted e) { it.sayBroadcast(e.caster, 18_799); }

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.castSpell(e.caster, it.spellId == 38_796 ? 38_795 : 33_666, e.caster);
    }
}

@spell("spell_murmur_sonic_boom_damage") @spellIds(33_666, 38_795)
struct SonicBoomDamage
{
    void on(ref SpellContext it, const ref EffectDamage e)
    {
        // The build 8606 direct effect has no base damage. The 2007 encounter account gives 70% of full health.
        it.setAmount(cast(int)(cast(ulong) it.maxHealth(e.target) * 70 / 100));
    }
}

immutable SpellRule[] spellRules = [
    SpellRule(33_711, areaOneAtRandom: true), SpellRule(38_794, areaOneAtRandom: true),
    SpellRule(33_684, npcCharmControlsPlayer: true), SpellRule(33_686, harmsFriendsAround: true),
    // Both Ritualist Arcane Missiles channels put their periodic aura on the victim in build 8606.
    SpellRule(33_832, channelPulseEffect: 0), SpellRule(38_263, channelPulseEffect: 0),
];

@spell("spell_murmurs_touch") @spellIds(33_711, 38_794)
struct MurmursTouch
{
    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (it.spellId == 38_794 && e.effect == 0 && e.target.isPlayer)
            it.signal(e.caster, gatherAtTouch, cast(int) e.target.guid);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.expired && e.effect == 0 && it.health(e.target))
            it.castSpell(e.target, 33_686, e.target);
    }
}

@spell("spell_thundering_storm") @spellIds(39_365)
struct ThunderingStorm
{
    void on(ref SpellContext it, const ref TargetChecked e)
    {
        // The spell list requires an enemy beyond 25 yards. The client tooltip also bounds each hit to 100.
        const distance = it.location(e.caster).distanceSq(it.location(e.target));
        if (distance <= 25 * 25 || distance > 100 * 100)
            it.exclude();
    }
}
