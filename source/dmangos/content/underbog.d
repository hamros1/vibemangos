/// The Underbog. The February 2007 Ten Ton Hammer guide describes mushrooms, Foul
/// Spores at 20%, the hunter's traps, and the Stalker's suspension. Exact cooldowns
/// without a world spell list are estimates cross-checked against ScriptDev2.
/// Earthbinder Rayge's whisper (CMaNGOS-tbc's `at_earthbinder_rayge`): the first player by his trigger with Lost in
/// Action under way hears it, once a copy (CMaNGOS: every such player in the copy at that moment).
module dmangos.content.underbog;

import core.time : Duration;
import dmangos.scripting;
import dmangos.scripting.encounter : between, retry, where;

private enum : uint { hungarfen = 17_770, ghazan = 18_105, muselek = 17_826, stalker = 17_882,
    mushroom = 17_990, sporeStrider = 22_299, levitationTarget = 17_992 }
private enum bosses = [hungarfen, ghazan, muselek, stalker];
enum Tag heroicMode = tag!"underbog.heroic_mode", surface = tag!"underbog.surface";
private enum Tag raygeWhispers = tag!"underbog.rayge_whispers";
private enum uint rayge = 17_885, lostInAction = 9738;

@instance("instance_underbog")
struct Underbog
{
    EncounterState[4] fights;
    bool surfaced;
    @transient EntityRef hydra, bear, earthbinder;
    @transient bool raygeWhispered; // (CMaNGOS keeps it unsaved too)
    @transient EntityRef[] mushrooms, striders;

    void on(ref InstanceContext copy, const ref Asked e)
    {
        foreach (i, entry; bosses) if (e.id == entry) copy.answer(fights[i]);
        if (e.id == heroicMode) copy.answer(copy.heroic);
    }
    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        if (e.creature.entry == ghazan)
        {
            hydra = e.creature;
            if (surfaced && fights[1] != EncounterState.done) copy.walkPath(hydra, 1);
        }
        if (e.creature.entry == 17_827) bear = e.creature;
        if (e.creature.entry == rayge) earthbinder = e.creature;
        if (!e.summoned) return;
        if (e.creature.entry == mushroom) mushrooms ~= e.creature;
        if (e.creature.entry == sporeStrider) striders ~= e.creature;
    }
    void on(ref InstanceContext copy, const ref Signal e)
    {
        if (e.id == raygeWhispers && !raygeWhispered && earthbinder)
        {
            raygeWhispered = true;
            // "Psst! Hey, $c, over here to your left. ..."
            copy.sayText(earthbinder, 14_618, EntityRef(cast(uint) e.value));
        }
        if (e.id == surface && !surfaced && hydra && copy.walkPath(hydra, 1) == ActionResult.ok)
        {
            surfaced = true;
            copy.checkpoint();
        }
    }
    private void endAdds(ref InstanceContext copy, ref EntityRef[] adds)
    {
        foreach (c; adds) copy.despawn(c);
        adds = null;
    }
    private void state(ref InstanceContext copy, uint entry, EncounterState value)
    {
        foreach (i, boss; bosses)
        {
            if (boss != entry || fights[i] == EncounterState.done) continue;
            fights[i] = value;
            if (value != EncounterState.inProgress)
            {
                if (boss == hungarfen) endAdds(copy, mushrooms);
                if (boss == stalker) endAdds(copy, striders);
                if (boss == muselek && value == EncounterState.failed && bear)
                    copy.changeEntry(bear, copy.heroic ? 20_165 : 17_827);
            }
            copy.checkpoint();
        }
    }
    void on(ref InstanceContext c, const ref CreatureEngaged e)
    {
        state(c, e.creature.entry, EncounterState.inProgress);
    }
    void on(ref InstanceContext c, const ref CreatureEvaded e) { state(c, e.creature.entry, EncounterState.failed); }
    void on(ref InstanceContext c, const ref CreatureDied e) { state(c, e.creature.entry, EncounterState.done); }
    void on(ref InstanceContext c, const ref Restored e)
    {
        foreach (i, entry; bosses)
            if (fights[i] == EncounterState.inProgress)
                state(c, entry, c.entryKilled(entry) ? EncounterState.done : EncounterState.failed);
    }
}

@areaTrigger("at_ghazan_surface")
struct GhazanSurface
{
    void on(ref AreaTriggerContext at, const ref TriggerEntered e) { at.signalDungeon(surface); }
}

/// Earthbinder Rayge's trigger: his whisper to a player on Lost in Action.
@areaTrigger("at_earthbinder_rayge")
struct RaygeTrigger
{
    void on(ref AreaTriggerContext at, const ref TriggerEntered e)
    {
        const progress = at.questStatus(e.player, lostInAction);
        if (progress == QuestProgress.incomplete || progress == QuestProgress.complete)
            at.signalDungeon(raygeWhispers, cast(int) e.player.guid);
    }
}

@creature("boss_hungarfen")
struct Hungarfen
{
    enum Step : ubyte { sprout, geyser, spores }
    Schedule!Step steps;
    bool heroic;
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        heroic = me.askDungeon(heroicMode) != 0;
        steps.after(Step.sprout, 5.seconds);
        if (heroic) steps.after(Step.geyser, 10.seconds);
    }
    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (e.crossed(20)) steps.after(Step.spores, 0.msecs);
    }
    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat) return;
        final switch (step)
        {
        case Step.sprout:
            auto who = me.selectTarget(Pick.random, PickFilter.player);
            if (who) me.summon(mushroom, where(me, who), 45_000);
            steps.after(step, heroic ? 5.seconds : 10.seconds);
            break;
        case Step.geyser:
            auto who = me.selectTarget(Pick.random, PickFilter.player);
            steps.after(step, who && me.castSpell(38_739, who) == ActionResult.ok ? between(me, 10_000, 17_500)
                : retry);
            break;
        case Step.spores:
            if (me.castSelf(31_673) != ActionResult.ok) steps.after(step, retry);
            break;
        }
    }
    void on(ref CreatureContext me, const ref Evaded e) { steps.clear(); }
}

@creature("mob_underbog_mushroom")
struct UnderbogMushroom
{
    enum Step : ubyte { grow, burst, pulse, wither }
    Schedule!Step steps;
    uint pulses;
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.melee(on: false);
        me.combatMovement(on: false);
        me.rooted(on: true);
        steps.after(Step.grow, 1.seconds);
        steps.after(Step.burst, 15.seconds);
        steps.after(Step.wither, 20.seconds);
    }
    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.grow:
            if (!me.hasAura(me.self, 31_690)) me.castSelf(31_690, triggered: true);
            me.castSelf(31_698, triggered: true);
            steps.after(step, 3.seconds);
            break;
        case Step.burst:
            steps.cancel(Step.grow);
            me.castSelf(34_168, triggered: true);
            steps.after(Step.pulse, 3.seconds);
            break;
        case Step.pulse:
            // 34168 lasts 20 seconds and emits 31689 every three seconds.
            me.castSelf(31_689, triggered: true);
            if (++pulses < 6) steps.after(step, 3.seconds);
            break;
        case Step.wither:
            me.removeAura(me.self, 31_698);
            me.despawn(15_000);
            break;
        }
    }
}

@creature("boss_black_stalker")
struct BlackStalker
{
    enum Step : ubyte { chain, charge, levitate, suspend, striders }
    Schedule!Step steps;
    EntityRef raised;
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.chain, between(me, 0, 3000));
        steps.after(Step.charge, between(me, 33_200, 39_200));
        steps.after(Step.levitate, 15.seconds);
        if (me.askDungeon(heroicMode)) steps.after(Step.striders, between(me, 10_000, 15_000));
    }
    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat) return;
        Duration delay;
        ActionResult result = ActionResult.ok;
        final switch (step)
        {
        case Step.chain, Step.charge:
            auto who = me.selectTarget(Pick.random, PickFilter.player);
            result = who ? me.castSpell(step == Step.chain ? 31_717 : 31_715, who) : ActionResult.notHere;
            delay = step == Step.chain ? between(me, 12_000, 29_500) : between(me, 14_000, 16_000);
            break;
        case Step.levitate:
            raised = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
            result = raised ? me.castSpell(31_704, raised) : ActionResult.notHere;
            if (result == ActionResult.ok)
            {
                // The ten overhead targets are database spawns. Use the closest one
                // to the chosen player, an estimate of the single anchor selected by 31702.
                pullUp(me);
                steps.after(Step.suspend, 1.seconds);
            }
            delay = 20_500.msecs;
            break;
        case Step.suspend:
            if (raised && me.alive(raised)) me.castAs(raised, 31_719, raised, triggered: true);
            return;
        case Step.striders:
            foreach (_; 0 .. 3) me.castSelf(38_755, triggered: true);
            delay = between(me, 10_000, 15_000);
            break;
        }
        steps.after(step, result == ActionResult.ok ? delay : retry);
    }
    private void pullUp(ref CreatureContext me)
    {
        auto from = where(me, raised);
        EntityRef[16] anchors;
        EntityRef best;
        float nearest = float.max;
        foreach (c; anchors[0 .. me.creaturesNearby(levitationTarget, 100, anchors[])])
        {
            const squared = from.distanceSq(where(me, c));
            if (squared < nearest) { nearest = squared; best = c; }
        }
        if (best) me.castAs(best, 31_703, raised, triggered: true);
    }
    void on(ref CreatureContext me, const ref Evaded e) { steps.clear(); raised = EntityRef.init; }
}

@creature("boss_swamplord_muselek")
struct MuselEk
{
    enum Step : ubyte { weapon, bear, knock, defend, trap, aimed, watchAim }
    Schedule!Step steps;
    uint traps;
    bool withdrawing, aiming;

    private EntityRef claw(ref CreatureContext me)
    {
        EntityRef[1] bear;
        return me.creaturesNearby(17_827, 80, bear[]) && me.entryOf(bear[0]) != 17_894 ? bear[0] : EntityRef.init;
    }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(17_505 + me.random(3));
        if (auto c = claw(me)) me.attack(c, e.enemy);
        me.combatMovement(me.distanceTo(e.enemy) > 30);
        steps.after(Step.aimed, 500.msecs);
        steps.after(Step.weapon, between(me, 500, 1250));
        steps.after(Step.bear, between(me, 8000, 12_000));
        steps.after(Step.knock, between(me, 25_000, 30_000));
    }
    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (e.crossed(70)) ++traps;
        if (e.crossed(30)) ++traps;
        if (traps && !steps.pending(Step.trap)) steps.after(Step.trap, 100.msecs);
    }
    private void retreat(ref CreatureContext me)
    {
        import std.math : atan2, cos, sin;
        auto at = me.location, target = where(me, me.victim);
        const angle = atan2(at.y - target.y, at.x - target.x);
        at.x += 18 * cos(angle);
        at.y += 18 * sin(angle);
        withdrawing = true;
        me.combatMovement(on: false);
        me.moveNow(at, 1);
    }
    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == 1 && withdrawing)
        {
            withdrawing = false;
            steps.after(Step.aimed, 100.msecs);
        }
    }
    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat) return;
        Duration delay;
        ActionResult result;
        final switch (step)
        {
        case Step.aimed:
            // August 2008 WoWWiki rev. 1574167: an opponent in melee prevents the
            // shot, including a party member other than the hunter's current victim.
            if (withdrawing || me.selectTarget(Pick.nearest, PickFilter.inMelee) || me.casting
                || me.castSpell(31_623, me.victim) != ActionResult.ok)
            {
                steps.after(step, retry);
                return;
            }
            aiming = true;
            steps.after(Step.watchAim, 100.msecs);
            steps.after(step, 6.seconds); // Spell.dbc category recovery
            return;
        case Step.watchAim:
            if (me.casting && me.selectTarget(Pick.nearest, PickFilter.inMelee)) me.interrupt();
            aiming = me.casting;
            if (aiming) steps.after(step, 100.msecs);
            return;
        case Step.trap:
            if (withdrawing || me.castSpell(31_946, me.victim) != ActionResult.ok)
            { steps.after(step, retry); return; }
            me.castSelf(31_615, triggered: true);
            retreat(me);
            if (--traps) steps.after(step, 6.seconds);
            steps.after(Step.defend, between(me, 15_000, 20_000));
            return;
        case Step.weapon:
            if (withdrawing || aiming) { steps.after(step, retry); return; }
            me.combatMovement(me.distanceTo(me.victim) > 30);
            if (me.inMeleeReach(me.victim))
            {
                result = me.castSpell(31_566);
                delay = between(me, 6000, 9000);
            }
            else
            {
                result = me.castSpell(me.random(3) ? 22_907 : 34_974);
                delay = between(me, 2000, 4000);
            }
            break;
        case Step.bear:
            auto c = claw(me);
            if (!c) return;
            result = me.castSpell(34_662, c);
            delay = 25.seconds;
            break;
        case Step.knock: result = me.castSpell(18_813); delay = between(me, 16_000, 32_000); break;
        case Step.defend: result = me.castSelf(31_567); delay = between(me, 18_000, 26_000); break;
        }
        steps.after(step, result == ActionResult.ok ? delay : retry);
    }
    void on(ref CreatureContext me, const ref Evaded e)
    {
        steps.clear();
        traps = 0;
        withdrawing = aiming = false;
        me.combatMovement(on: true);
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer) me.sayText(17_508 + me.random(2));
    }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(17_510); }
}

@spell("spell_bear_command") @spellIds(34_662)
struct BearCommand
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.target.entry != 17_827) return;
        // The bear's own spell list drives Maul, Echoing Roar and Feral Charge.
        it.castSpell(e.target, 34_971, e.target);
        it.sayBroadcast(e.caster, 17_511);
    }
}

/// Spore Cloud's child affects an area. The mushroom emits it once per pulse,
/// regardless of how many players acquired the ground aura that tick.
@spell("spell_spore_cloud_underbog") @spellIds(34_168)
struct SporeCloud
{
    void on(ref SpellContext it, const ref AuraTicked e) { it.consume(); }
}

immutable SpellRule[] spellRules = [SpellRule(31_716, harmsFriendsAround: true)];
