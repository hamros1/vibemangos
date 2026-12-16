/// Magtheridon's Lair (map 544): Magtheridon, caged, and his five Hellfire Channelers.
///
/// Facts from CMaNGOS-tbc's `instance_magtheridons_lair` and `boss_magtheridon` (its spell lists 1725601, 1725701
/// and 1725702 in the world database), and 2.4.3's Spell.dbc (each spell below is there, and in 3.3.5a's, but for
/// Debris's targeting and summoning, 30629 and 30630: server-side, done here by the script).
/// - Caged, he taunts every ninety seconds. A channeler set upon closes the door: his bonds weaken; a minute on he is
///   nearly free; a minute after, or once the five are dead, he breaks free, and the cubes may be used.
/// - The channelers: Shadow Bolt Volley, Fear, Burning Abyssal, Dark Mending on the most hurt of them; dying, Soul
///   Transfer strengthens the rest.
/// - Magtheridon: Cleave, Blaze (where a Target Trigger stands), Quake (seven seconds unmoving, now and then throwing
///   those near), Blast Nova every 55 seconds, Berserk at twenty minutes. A Manticron Cube's user channels at the
///   trigger above it, which grasps him; five grasps cage him, ending his Blast Nova. A user's grasp ending, Mind
///   Exhaustion keeps the cube from it.
/// - Under 30% he brings the hall down: the columns fall, then Debris Knockdown; from then Debris falls where a player
///   stood, ten seconds after its warning.
/// - Wiped, the living go home and the dead channelers come back thirty seconds on.
module dmangos.content.magtheridonslair;

import core.time : Duration;
import dmangos.scripting;

enum : uint
{
    magtheridon = 17_257, channeler = 17_256, abyssal = 17_454, raidTrigger = 17_376,
    cube = 181_713, hallDoor = 183_847, hallFx = 184_653,
}
/// The six columns that fall as the hall comes down.
private immutable uint[6] columns = [184_634, 184_635, 184_636, 184_637, 184_638, 184_639];
/// The hall's middle (CMaNGOS's leash: 55 yards from it).
private immutable Location hallMiddle = Location(-16.683, 2.34519, -0.3);

enum Tag bondsWeaken = tag!"magtheridonslair.bonds_weaken", nearlyFree = tag!"magtheridonslair.nearly_free",
    breakFree = tag!"magtheridonslair.break_free", hallFalls = tag!"magtheridonslair.hall_falls";

/// Whether `at` is beyond the hall's leash.
private bool beyondLeash(Location at)
{
    return at.distanceSq2d(hallMiddle) > 55.0f * 55.0f;
}

@instance("instance_magtheridons_lair")
struct MagtheridonsLair
{
    enum Step : ubyte { bonds, taunt, channelersBack }
    Schedule!(Step, 3) steps;
    EncounterState fight;                      /// Magtheridon's (only its end is kept)
    @transient EncounterState channelers;      /// the channelers' (CMaNGOS keeps neither)
    @transient ubyte bondsStage;
    @transient EntityRef magtheridonRef, doorRef;
    @transient EntityRef[] cubes, fallen;
    @transient bool reloaded; // the copy made again from its save

    void on(ref InstanceContext copy, const ref Restored e) { reloaded = true; }

    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        enum uint inCombat = 0x0008_0000; // (UNIT_FLAG_IN_COMBAT)
        if (e.creature.entry != magtheridon)
            return;
        magtheridonRef = e.creature;
        if (fight == EncounterState.done)
            return;
        steps.after(Step.taunt, 90.seconds);
        if (!reloaded || copy.unitFlagsOf(e.creature) & inCombat)
            return;
        // The fight cut short by a restart: he is caged again, and needs his channelers for another.
        reloaded = false;
        failed(copy);
    }

    void on(ref InstanceContext copy, const ref ObjectLoaded e)
    {
        import std.algorithm.searching : canFind;

        if (e.object.entry == hallDoor)
        {
            doorRef = e.object;
            copy.door(e.object, open: channelers != EncounterState.inProgress);
        }
        else if (e.object.entry == cube)
        {
            cubes ~= e.object;
            if (fight != EncounterState.inProgress)
                copy.objectFlags(e.object, ObjectFlag.noInteract);
        }
        else if (e.object.entry == hallFx || columns[].canFind(e.object.entry))
            fallen ~= e.object;
    }

    void on(ref InstanceContext copy, const ref Asked e)
    {
        if (e.id == magtheridon)
            copy.answer(fight);
        else if (e.id == channeler)
            copy.answer(channelers);
    }

    void on(ref InstanceContext copy, const ref CreatureEngaged e)
    {
        const ready = fight == EncounterState.notStarted || fight == EncounterState.failed;
        if (e.creature.entry != channeler || channelers == EncounterState.inProgress || !ready)
            return;
        channelers = EncounterState.inProgress;
        if (doorRef)
            copy.door(doorRef, open: false);
        if (magtheridonRef)
            copy.signal(magtheridonRef, bondsWeaken);
        bondsStage = 0;
        steps.after(Step.bonds, 60.seconds);
    }

    void on(ref InstanceContext copy, const ref CreatureDied e)
    {
        if (e.creature.entry == magtheridon)
        {
            fight = EncounterState.done;
            channelers = EncounterState.done;
            if (doorRef)
                copy.door(doorRef, open: true);
            steps.clear();
            copy.checkpoint();
        }
        else if (e.creature.entry == channeler && channelers == EncounterState.inProgress && magtheridonRef)
        {
            EntityRef[5] alive;
            if (!copy.creaturesNear(hallMiddle, channeler, 80, alive[]))
                release(copy); // the five dead: he breaks free at once (as on TBC Classic)
        }
    }

    void on(ref InstanceContext copy, const ref CreatureEvaded e)
    {
        if ((e.creature.entry == magtheridon || e.creature.entry == channeler)
            && (channelers == EncounterState.inProgress || fight == EncounterState.inProgress))
            failed(copy);
    }

    /// Signalled by Magtheridon as he brings the hall down: the columns fall.
    void on(ref InstanceContext copy, const ref Signal e)
    {
        if (e.id == hallFalls) // (from Magtheridon: below 30%)
            foreach (part; fallen)
                copy.useObject(part);
    }

    void on(ref InstanceContext copy, Step step)
    {
        final switch (step)
        {
        case Step.bonds:
            if (channelers != EncounterState.inProgress || fight == EncounterState.inProgress)
                return;
            if (bondsStage++ == 0)
            {
                if (magtheridonRef)
                    copy.sayText(magtheridonRef, 13_690); // "%s is nearly free of his bonds!"
                steps.after(Step.bonds, 60.seconds);
            }
            else
                release(copy);
            break;
        case Step.taunt:
            if (fight == EncounterState.done || !magtheridonRef || !copy.alive(magtheridonRef))
                return;
            if (channelers != EncounterState.inProgress && fight != EncounterState.inProgress)
                copy.sayText(magtheridonRef, 17_339 + copy.random(6)); // "Wretched, meddling insects! ..."
            steps.after(Step.taunt, 90.seconds);
            break;
        case Step.channelersBack:
            copy.respawnKilled(channeler);
            break;
        }
    }

    /// He breaks free: his fight begins, and the cubes may be used.
    private void release(ref InstanceContext copy)
    {
        if (fight == EncounterState.inProgress)
            return;
        fight = EncounterState.inProgress;
        steps.cancel(Step.bonds);
        if (magtheridonRef)
            copy.signal(magtheridonRef, breakFree);
        foreach (c; cubes)
            copy.objectFlags(c, 0, ObjectFlag.noInteract);
    }

    /// A wipe: the door opens, the hall stands again, the cubes rest, the abyssals go; the dead channelers come back
    /// in thirty seconds.
    private void failed(ref InstanceContext copy)
    {
        fight = channelers = EncounterState.failed;
        steps.cancel(Step.bonds);
        if (doorRef)
            copy.door(doorRef, open: true);
        foreach (part; fallen)
            copy.door(part, open: false);
        foreach (c; cubes)
            copy.objectFlags(c, ObjectFlag.noInteract);
        EntityRef[16] found;
        foreach (a; found[0 .. copy.creaturesNear(hallMiddle, abyssal, 100, found[])])
            copy.despawn(a);
        steps.after(Step.channelersBack, 30.seconds);
        steps.after(Step.taunt, 90.seconds);
    }
}

@creature("boss_magtheridon")
struct Magtheridon
{
    enum Phase : ubyte { caged, free, collapse, last }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "berserk", spell: 27_680, aim: Aim.self, first: span(1_200_000), every: span(1_200_000), say: 2384,
          when: check("ready") },
        { label: "blastNova", spell: 30_616, aim: Aim.self, first: span(55_000), every: span(55_000), say: 18_739,
          when: check("ready") },
        { label: "quake", spell: 30_657, aim: Aim.victim, first: span(40_000), every: span(50_000),
          when: check("ready") },
        { label: "blaze", spell: 30_541, aim: Aim.self, first: span(10_000, 15_000), every: span(10_000, 15_000),
          when: check("ready") },
        { label: "cleave", spell: 30_619, aim: Aim.victim, first: span(8000, 15_000), every: span(8000, 12_000),
          when: check("ready") },
    ];
    Abilities!abilities casts;
    // own timers: his attack after breaking free, the quake's stillness, the hall's fall, Debris (its server-side
    // spells: a player's place, a warning there, the fall ten seconds on), the leash.
    enum Step : ubyte { attack, quakeOver, fall, knockdown, debris, debrisFalls0, debrisFalls1, leash }
    Schedule!Step steps;
    bool quaking;
    EntityRef[2] debrisAt; /// the triggers of the Debris now falling
    ubyte debrisNext;

    /// Neither still from a quake nor bringing the hall down.
    bool ready(ref CreatureContext me) { return !quaking && phase.now != Phase.collapse; }

    void on(ref CreatureContext me, const ref Reset e)
    {
        phase.go(this, me, Phase.caged);
        quaking = false;
        steps.clear();
        me.combatMovement(on: true);
        me.melee(on: true);
        me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.uninteractible, set: true);
        me.reactState(Reaction.passive);
        if (!me.hasAura(me.self, 30_205))
            me.castSelf(30_205, triggered: true); // Shadow Cage (its look, caged)
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == bondsWeaken)
            me.sayText(13_689); // "%s's bonds begin to weaken!"
        else if (e.id == breakFree && phase.now == Phase.caged)
        {
            phase.go(this, me, Phase.free);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.uninteractible, set: false);
            me.removeAura(me.self, 30_205);
            me.zoneCombat();
            me.resetThreat();
            me.sayText(13_691); // "%s breaks free!"
            me.emote(15); // (a roar)
            me.sayText(17_346); // "I... am... unleashed!"
            steps.after(Step.attack, 3.seconds);
            steps.after(Step.leash, 1.seconds);
        }
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (phase.now != Phase.free || e.after >= 30)
            return;
        phase.go(this, me, Phase.collapse);
        me.sayText(17_336); // "I will not be taken so easily! Let the walls of this prison tremble... and fall!"
        me.emoteState(1); // (talking)
        me.melee(on: false);
        me.combatMovement(on: false);
        steps.after(Step.fall, 5.seconds);
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell != 30_657)
            return;
        quaking = true; // still while the ground shakes
        me.combatMovement(on: false);
        me.melee(on: false);
        steps.after(Step.quakeOver, 7.seconds);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(17_349); // "Did you think me weak? Soft? Who is the weak one now?"
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.sayText(17_347); // "The Legion will consume you all!"
        foreach (d; debrisAt)
            if (d)
                me.despawn(d);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.attack:
            me.reactState(Reaction.aggressive);
            me.zoneCombat(); // (passive since a wipe, he did not hear the first call)
            break;
        case Step.quakeOver:
            quaking = false;
            if (phase.now != Phase.collapse)
            {
                me.combatMovement(on: true);
                me.melee(on: true);
            }
            break;
        case Step.fall:
            me.emoteState(0);
            me.castSelf(36_455, triggered: true); // Camera Shake
            me.signalDungeon(hallFalls); // the columns fall
            steps.after(Step.knockdown, 8.seconds);
            break;
        case Step.knockdown:
            me.castSelf(36_449, triggered: true); // Debris Knockdown
            phase.go(this, me, Phase.last);
            me.melee(on: true);
            me.combatMovement(on: true);
            steps.after(Step.debris, (10_000 + me.random(5001)).msecs);
            break;
        case Step.debris:
            debris(me);
            steps.after(Step.debris, (10_000 + me.random(10_001)).msecs);
            break;
        case Step.debrisFalls0, Step.debrisFalls1:
            if (const at = debrisAt[step - Step.debrisFalls0])
                me.castAs(at, 30_631, at, triggered: true); // Debris
            break;
        case Step.leash:
            if (beyondLeash(me.location))
                me.evade();
            else
                steps.after(Step.leash, 1.seconds);
            break;
        }
    }

    /// Debris: where a player stands, its warning (30632); ten seconds on, as the warning ends (its spell's
    /// duration), it falls (30631).
    private void debris(ref CreatureContext me)
    {
        const who = me.selectTarget(Pick.random, PickFilter.player);
        Location at;
        if (!who || !me.locationOf(who, at))
            return;
        const slot = debrisNext++ % debrisAt.length;
        debrisAt[slot] = me.summon(raidTrigger, at, 12_000);
        if (!debrisAt[slot])
            return;
        me.castAs(debrisAt[slot], 30_632, debrisAt[slot], triggered: true);
        steps.after(slot ? Step.debrisFalls1 : Step.debrisFalls0, 10.seconds);
    }
}

@creature("mob_hellfire_channeler")
struct HellfireChanneler
{
    static immutable Ability[] abilities = [
        { label: "fear", spell: 30_530, aim: Aim.random, first: span(15_000, 40_000), every: span(20_000, 45_000) },
        { label: "abyssal", spell: 30_511, aim: Aim.random, first: span(11_000, 50_000), every: span(60_000, 80_000) },
        { label: "volley", spell: 30_510, aim: Aim.self, first: span(8000, 19_000), every: span(11_000, 22_000) },
    ];
    Abilities!abilities casts;
    // own timers: its channel at Magtheridon out of a fight; Dark Mending on the most hurt of them (no ability's aim
    // is a friend); the leash.
    enum Step : ubyte { grasp, mending, leash }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Reset e)
    {
        steps.clear();
        steps.after(Step.grasp, 5.seconds);
    }
    void on(ref CreatureContext me, const ref Spawned e) { steps.after(Step.grasp, 5.seconds); }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.interrupt();
        steps.cancel(Step.grasp);
        steps.after(Step.mending, (5000 + me.random(14_001)).msecs);
        steps.after(Step.leash, 1.seconds);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.castSelf(30_531, triggered: true); // Soul Transfer
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.grasp: // Shadow Grasp, at him while caged
            if (!me.inCombat && !me.casting)
                if (const him = me.creatureNearby(magtheridon, 60))
                    me.castSpell(30_207, him);
            break;
        case Step.mending:
            mending(me);
            break;
        case Step.leash:
            if (beyondLeash(me.location))
                me.evade();
            else
                steps.after(Step.leash, 1.seconds);
            break;
        }
    }

    /// Dark Mending on the most hurt of the channelers below half health, itself among them.
    private void mending(ref CreatureContext me)
    {
        EntityRef[5] found;
        EntityRef hurt;
        uint lowest = 50;
        foreach (who; found[0 .. me.creaturesNearby(channeler, 40, found[])] ~ [me.self])
        {
            const percent = me.healthPercentOf(who);
            if (percent > 0 && percent < lowest)
            {
                lowest = percent;
                hurt = who;
            }
        }
        if (hurt && me.castSpell(30_528, hurt) == ActionResult.ok)
            steps.after(Step.mending, (11_000 + me.random(10_001)).msecs);
        else
            steps.after(Step.mending, 2.seconds);
    }
}

@gameObject("go_manticron_cube")
struct ManticronCube
{
    EntityRef lastUser;

    /// Its user channels Shadow Grasp at the trigger above it, if Magtheridon is free and alive, the user not
    /// exhausted, and its last user's channel over.
    void on(ref GameObjectContext it, const ref ObjectUsed e)
    {
        it.consume();
        if (it.hasAura(e.player, 44_032) || lastUser && it.hasAura(lastUser, 30_410))
            return;
        if (it.askDungeon(magtheridon) != EncounterState.inProgress || !it.creatureNearby(magtheridon, 100))
            return;
        // (within two yards: Debris falls from a trigger of the same kind, where a player stood)
        if (const trigger = it.creatureNearby(raidTrigger, 2))
            if (it.castSpell(e.player, 30_410, trigger, triggered: false) == ActionResult.ok)
                lastUser = e.player;
    }
}

/// A cube's Shadow Grasp (30410): on the trigger, its own grasp at Magtheridon (30166, a channel kept while the
/// trigger lives and holds it), the fifth caging him (30168), ending what he channels; it ending, the trigger's grasp
/// and the cage go, and its user is exhausted (44032).
@spell("spell_shadow_grasp_cube") @spellIds(30_410)
struct ShadowGraspCube
{
    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect != 0)
            return;
        const him = it.creatureNearby(e.target, magtheridon, 100);
        if (!him)
            return;
        it.castSpell(e.target, 30_166, him);
        if (it.auraCount(him, 30_166) >= 5 && !it.hasAura(him, 30_168))
        {
            it.interrupt(him); // his Blast Nova
            it.castSpell(him, 30_168, him);
            it.sayBroadcast(him, 17_348); // "Not again! Not again..."
        }
    }
    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0)
        {
            it.interrupt(e.target);
            if (const him = it.creatureNearby(e.target, magtheridon, 100))
                it.removeAura(him, 30_168);
        }
        else if (e.effect == 1)
            it.castSpell(e.target, 44_032, e.target);
    }
}

/// Shadow Cage (30168): ten seconds by its spell; it holds again while the five grasps do.
@spell("spell_shadow_cage_magtheridon") @spellIds(30_168)
struct ShadowCage
{
    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0 && e.expired && it.auraCount(e.target, 30_166) >= 5)
            it.castSpell(e.target, 30_168, e.target);
    }
}

/// Quake's pulses (30658): one in nine throws those near (30571).
@spell("spell_quake_magtheridon") @spellIds(30_658)
struct QuakeMagtheridon
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (it.random(9) == 0)
            it.castSpell(e.caster, 30_571, EntityRef.init);
    }
}

/// Blaze (30541): each Target Trigger it reaches sets a Blaze down where it stands (30542).
@spell("spell_blaze_magtheridon") @spellIds(30_541)
struct BlazeMagtheridon
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.castSpell(e.target, 30_542, e.target);
    }
}
