/**
 * Blade's Edge Mountains: the nether drakes of Fizit's Temporal Phase Modulator and Nihil the Banished ("What Came
 * First, the Drake or the Egg?", 10609); Daranelle's analysis of the Lashh'an spell ("Scratches", 10556); the
 * Bloodmaul ogres drawn to a keg ("Getting the Bladespire Tanked", 10512; "Bladespire Kegger", 10545); the light
 * orbs trapped ("Trapping the Light Fantastic", 10674; "Gather the Orbs", 10859); the Legion obelisks of the Anger
 * Camp and their Doomcryer ("You're Fired!", 10821); the bird spirit; Grishna's prophecies ("Whispers of the Raven
 * God", 10607); Vindicator Vuuleen's whisper; the frequency scanners ("Gauging the Resonant Frequency", 10594);
 * Death's Door's fel cannons and warp-gates ("Fire At Will!", 10911); the spirit prisoner of the Bladespire
 * ("Prisoner of the Bladespire", 10724); the Deadsoul Orbs' flight.
 *
 * Facts from CMaNGOS-tbc's `blades_edge_mountains.cpp` (its entries, places, timers and lines), the world DB
 * (spawns, texts, paths, the ogres' and orb triggers' EventAI) and 2.4.3's Spell.dbc (each spell cast below is
 * there). Done here, as 2.4.3 has not the spells: the frequency scanner's summons (37392, 37373: its aura generator's
 * rule is the scanner's cast refused within 25 yards of a scanner, any player's), the warp-gates' fires (49910-49912:
 * the objects placed by the gate). The Raven God's prophecies and Vuuleen's whisper come each time a player walks in
 * (no count of a credit is asked for); Vuuleen whispers only to a player who never took her quest.
 * Not done: the warp-gates' health in the zone's frame (world states 2880, 2881: no world state of the open world
 * here), the credit of a gate shared with its gunner's group (the gunner's own), the Nether Drake Egg trap (its
 * spell, 37574, is not in 2.4.3, and nothing places it), the Legion Flak Cannon of CMaNGOS's file (no row names it).
 */
module dmangos.content.bladesedge;

import dmangos.scripting;

/// Of `places`, the index of the one nearest `at` (on the ground).
package size_t nearestOf(const Location[] places, Location at)
{
    size_t best;
    float bestSq = float.max;
    foreach (i, p; places)
    {
        const d = (p.x - at.x) ^^ 2 + (p.y - at.y) ^^ 2;
        if (d < bestSq)
        {
            bestSq = d;
            best = i;
        }
    }
    return best;
}

/// The squared distance on the ground between two places.
private float groundSq(Location a, Location b) { return (a.x - b.x) ^^ 2 + (a.y - b.y) ^^ 2; }

enum : uint { netherWhelp = 20_021, adolescentDrake = 21_817, matureDrake = 21_820, protoDrake = 21_821,
    nihil = 21_823 }

/// A nether drake: the Temporal Phase Modulator turns it into another of its age, at random; Nihil the Banished
/// speaks of his freedom and flies off.
@creature("mobs_nether_drake")
struct NetherDrake
{
    static immutable Ability[] abilities = [
        { label: "intangible", spell: 36_513, aim: Aim.self, first: span(15_000), every: span(15_000, 30_000) },
        { label: "manaBurn", spell: 38_884, aim: Aim.randomManaUser, first: span(10_000), every: span(8000, 16_000) },
        { label: "arcaneBlast", spell: 38_881, aim: Aim.victim, first: span(7500), every: span(2500, 7500) },
    ];
    Abilities!abilities casts;
    // own timers: Nihil's words, five seconds apart.
    enum Step : ubyte { speech }
    Schedule!Step steps;
    ubyte line;
    bool talking;

    private void reset(ref CreatureContext me)
    {
        if (!me.hasAura(me.self, 36_630))
            me.castSelf(36_630, triggered: true); // Resistances
    }
    void on(ref CreatureContext me, const ref Spawned e) { reset(me); }
    void on(ref CreatureContext me, const ref Reset e) { reset(me); }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != 37_573 || !e.caster.isPlayer) // Temporal Phase Modulator
            return;
        const current = me.entryOf(me.self);
        if (current == nihil)
        {
            me.say(-1_000_173); // "NOOOOooooooo......"
            talking = false;
            steps.clear();
            me.reactState(Reaction.aggressive);
        }
        static immutable uint[4] ages = [protoDrake, adolescentDrake, matureDrake, nihil];
        uint next = ages[me.random(4)];
        while (next == current)
            next = ages[me.random(4)];
        me.castSelf(35_426, triggered: true); // Arcane Explosion Visual
        me.changeEntry(next);
        if (next != nihil)
            return cast(void) me.attack(e.caster);
        me.evade();
        me.reactState(Reaction.passive);
        talking = true;
        line = 0;
        steps.after(Step.speech, 3.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (!talking)
            return;
        static immutable int[4] words = [
            -1_000_169, // "Muahahahaha! You fool! You've released me from my banishment ..."
            -1_000_170, // "All of Draenor shall quake beneath my feet! ..."
            -1_000_171, // "Where shall I begin? I cannot bother myself with a worm such as yourself. ..."
            -1_000_172, // "No doubt the fools that banished me are long dead. I shall take wing ..."
        ];
        if (line < words.length)
        {
            me.say(words[line++]);
            steps.after(Step.speech, 5.seconds);
            return;
        }
        talking = false;
        me.unitFlags(UnitFlag.uninteractible);
        me.flying(on: true);
        const at = me.location;
        me.moveTo(Location(at.x + 50, at.y, at.z + 50), 1);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == 1 && me.entryOf(me.self) == nihil)
            me.despawn();
    }
}

/// Daranelle: a player under the Lashh'an spell comes near; she analyses it (Dispelling Analysis).
@creature("npc_daranelle")
struct Daranelle
{
    void on(ref CreatureContext me, const ref UnitInSight e)
    {
        // own sight: the spell on the player is what she looks for, within ten yards.
        if (!e.unit.isPlayer || !me.hasAura(e.unit, 36_904) || me.distanceTo(e.unit) > 10)
            return;
        me.say(-1_000_174, e.unit); // "Good, $n, you are under the spell's influence. I must analyze it quickly, ..."
        me.castSpell(37_028, e.unit);
    }
}

/// Dispelling Analysis: the Lashh'an spell taken off, its kaliri totem gone (Despawn Kaliri Totem).
@spell("spell_dispelling_analysis") @spellIds(37_028)
struct DispellingAnalysis
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.effect != 0 || !e.target.isPlayer)
            return;
        s.removeAura(e.target, 36_904);
        s.castSpell(e.target, 37_013, e.target, triggered: true);
    }
}

/// Despawn Kaliri Totem: each kaliri totem it reaches goes.
@spell("spell_despawn_kaliri_totem") @spellIds(37_013)
struct DespawnKaliriTotem
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.target.entry == 21_468)
            s.despawn(e.target);
    }
}

/// The Bloodmaul Brutebane Stout's trigger: the nearest sober ogre comes running to the keg, drinks (its EventAI,
/// told by the trigger) and the player who set it down is credited.
@creature("npc_bloodmaul_stout_trigger")
struct BloodmaulStout
{
    static immutable uint[9] ogres = [19_995, 19_998, 20_334, 20_723, 20_726, 20_730, 20_731, 20_732, 21_296];
    // own timers: a look for a thirsty ogre each second (five while there is none), then whether it came.
    enum Step : ubyte { look, arrived }
    Schedule!Step steps;
    EntityRef ogre;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        steps.after(Step.look, 1.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.look)
            return look(me);
        Location at;
        if (!me.locationOf(ogre, at) || !me.alive(ogre)) // (gone, or slain)
        {
            ogre = EntityRef.init;
            return cast(void) steps.after(Step.look, 1.seconds);
        }
        if (me.distanceTo(ogre) > 3.5f)
            return cast(void) steps.after(Step.arrived, 500.msecs);
        me.aiEvent(ogre, 5); // (its EventAI: it kneels, drinks, is drunk)
        if (me.owner.isPlayer)
            me.killCredit(me.owner, 21_241);
        me.despawn(2000);
    }

    private void look(ref CreatureContext me)
    {
        EntityRef best;
        float bestDistance = float.max;
        EntityRef[16] found;
        foreach (entry; ogres)
            foreach (o; found[0 .. me.creaturesNearby(entry, 30, found[])])
                if (!me.hasAura(o, 35_240) && me.distanceTo(o) < bestDistance) // Bloodmaul Intoxication
                {
                    best = o;
                    bestDistance = me.distanceTo(o);
                }
        if (!best)
            return cast(void) steps.after(Step.look, 5.seconds);
        ogre = best;
        me.moveCreature(ogre, me.location, 1, run: true);
        static immutable int[3] words = [
            -1_000_156, // "Bloodmaul Brew? Me favorite!"
            -1_000_207, // "Mmm. Me thirsty!"
            -1_000_208, // "Ohh, look! Bloodmaul Brew! Mmmm..."
        ];
        me.sayOther(ogre, words[me.random(3)]);
        steps.after(Step.arrived, 500.msecs);
    }
}

/// The Multi-Spectrum Light Trap and the Orb Collecting Totem: a light orb within 20 yards is drawn in; caught, it
/// is gone, and so is the trap, its owner credited.
@creature("npc_light_orb_collector")
struct LightOrbCollector
{
    enum uint orbEntry = 20_771, credit = 21_929;
    // own timers: a look each second for an orb, then each half second whether it came.
    enum Step : ubyte { look, pull, caught }
    Schedule!Step steps;
    EntityRef orb;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        steps.after(Step.look, 1.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.look:
            orb = me.creatureNearby(orbEntry, 20);
            steps.after(orb ? Step.pull : Step.look, orb ? 2.seconds : 1.seconds);
            break;
        case Step.pull:
            if (me.moveCreature(orb, me.location, 1, run: true) == ActionResult.ok)
                steps.after(Step.caught, 500.msecs);
            else
                steps.after(Step.look, 1.seconds);
            break;
        case Step.caught:
            Location at;
            if (!me.locationOf(orb, at) || !me.alive(orb)) // (gone, another's perhaps)
                return cast(void) steps.after(Step.look, 1.seconds);
            if (me.distanceTo(orb) > 3.5f)
                return cast(void) steps.after(Step.caught, 500.msecs);
            me.despawn(orb);
            if (me.owner.isPlayer)
                me.killCredit(me.owner, credit);
            me.despawn();
            break;
        }
    }
}

/// The Anger Camp's invisible bunny: the five Legion obelisks used, the beams rise one by one and after thirty
/// seconds the Doomcryer comes; two minutes on all is as it was.
@creature("npc_obelisk_trigger")
struct ObeliskTrigger
{
    static immutable uint[5] obelisks = [185_193, 185_195, 185_196, 185_197, 185_198];
    static immutable Location[5] obeliskAt = [Location(2965.75f, 4835.25f, 277.95f),
        Location(2923.37f, 4840.36f, 278.55f), Location(2834.39f, 4856.67f, 277.63f),
        Location(2942.30f, 4752.28f, 285.55f), Location(2898.92f, 4759.29f, 277.41f)];
    enum uint beamBunny = 20_736, doomcryer = 19_963, greenBeam = 35_846;
    // own timers: a look at the obelisks each second; a beam each five, the Doomcryer after thirty; two minutes on,
    // all again.
    enum Step : ubyte { check, rearm }
    Schedule!Step steps;
    uint heldMs;
    bool came;

    void on(ref CreatureContext me, const ref Spawned e) { reset(me); }

    private void reset(ref CreatureContext me)
    {
        foreach (entry; obelisks)
            if (const o = me.objectNearby(entry, 100))
                me.resetObject(o);
        heldMs = 0;
        came = false;
        steps.clear();
        steps.every(Step.check, 1.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.rearm)
            return reset(me);
        uint active;
        foreach (entry; obelisks)
            if (const o = me.objectNearby(entry, 100))
                active += me.objectActive(o);
        if (active < obelisks.length || came)
            return;
        heldMs += 1000;
        EntityRef[8] bunnies;
        const n = me.creaturesNearby(beamBunny, 100, bunnies[]);
        if (heldMs % 5000 == 0)
            foreach (b; bunnies[0 .. n])
            {
                Location at;
                if (!me.locationOf(b, at) || me.hasAura(b, greenBeam))
                    continue;
                if (groundSq(obeliskAt[nearestOf(obeliskAt[], at)], at) > 9)
                    continue; // (not one standing on an obelisk)
                me.castAs(b, greenBeam, me.self, triggered: true);
                break;
            }
        if (heldMs < 30_000)
            return;
        const here = me.location;
        if (const d = me.summon(doomcryer, Location(here.x, here.y, 283.65f, 0.32f), 60_000))
            me.moveCreature(d, Location(2882.60f, 4818.73f, 282.0f), 1);
        foreach (b; bunnies[0 .. n])
            me.removeAura(b, greenBeam);
        came = true;
        steps.cancel(Step.check);
        steps.after(Step.rearm, 120.seconds);
    }
}

/// A bird spirit: flies to the nearest Bloodmaul Taskmaster, back to whoever called it, and goes.
@creature("npc_bird_spirit")
struct BirdSpirit
{
    // own timers: two seconds at each end of its flight.
    enum Step : ubyte { back, leave }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        Location at;
        if (const t = me.creatureNearby(22_160, 45))
            if (me.locationOf(t, at))
                return me.moveTo(at, 1, run: true);
        steps.after(Step.back, 2.seconds);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        steps.after(e.point == 1 ? Step.back : Step.leave, 2.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        Location at;
        if (step == Step.back && me.locationOf(me.owner, at))
            me.moveTo(at, 2, run: true);
        else
            me.despawn();
    }
}

/// Grishna's four places: a player understanding Ravenspeech sees the Vision of the Raven God there, hears its
/// prophecy whispered by the Voice of the Raven God, and is credited.
@areaTrigger("mobs_grishna_arrakoa")
struct RavenGodProphecy
{
    enum uint quest = 10_607, voice = 21_851, vision = 21_861;

    void on(ref AreaTriggerContext at, const ref TriggerEntered e)
    {
        uint credit;
        int words;
        Location place;
        switch (e.trigger)
        {
        case 4613: credit = 22_798; place = Location(3779.987f, 6729.603f, 180.498f, 5.7149f);
            words = -1_015_012; // "From the darkest night shall rise again the raven, ..."
            break;
        case 4615: credit = 22_799; place = Location(3629.286f, 6542.140f, 155.005f, 2.56267f);
            words = -1_015_013; // "Steel your minds and guard your thoughts. ..."
            break;
        case 4616: credit = 22_800; place = Location(3736.950f, 6640.749f, 133.675f, 3.33629f);
            words = -1_015_014; // "The old blood will flow once again with the coming of the raven, ..."
            break;
        case 4617: credit = 22_801; place = Location(3572.574f, 6669.196f, 128.455f, 5.6229f);
            words = -1_015_015; // "The raven was struck down once for flying too high, unready. ..."
            break;
        default: return;
        }
        if (at.healthPercentOf(e.player) == 0 || !at.hasAura(e.player, 37_642) // Understanding Ravenspeech
            || at.questStatus(e.player, quest) != QuestProgress.incomplete)
            return;
        const v = at.creatureNear(voice, Location(3697.3f, 6702.3f, 132.8f), 200);
        if (!v || !at.summon(vision, place, 6000))
            return;
        at.say(v, words, e.player);
        at.killCredit(e.player, credit);
    }
}

/// Before the Bladespire's cave: Vindicator Vuuleen, caged, whispers to a player who never took her quest.
@areaTrigger("at_vindicator_vuuleen")
struct VuuleensWhisper
{
    void on(ref AreaTriggerContext at, const ref TriggerEntered e)
    {
        if (at.questStatus(e.player, 10_516) != QuestProgress.none)
            return;
        if (const v = at.creatureNear(21_277, Location(2533.8f, 6458.4f, -3.1f), 30))
            at.say(v, 18_922, e.player); // "Psst, $r, up here near the entrance. I'm in the cage. Hurry!"
    }
}

enum uint frequencyScanner = 21_760;

/// The Oscillating Frequency Scanner: its top bunny's beam, and its Oscillation Field each two seconds.
@creature("npc_frequency_scanner")
struct FrequencyScanner
{
    // own timers: its field, cast again each two seconds (it lasts three).
    enum Step : ubyte { field }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        if (const top = me.summon(21_759, me.location, 210_000)) // (Summon Top Bunny Caster, 37392: not in 2.4.3)
            me.castAs(top, 37_418, top, triggered: true); // Top Bunny Beam
        steps.every(Step.field, 1.msecs, 2.seconds);
    }

    void on(ref CreatureContext me, Step step) { me.castSelf(37_408, triggered: true); } // Oscillation Field
}

/// The Oscillating Frequency Scanner placed (37390): not within 25 yards of another (its aura generator's rule).
@spell("spell_oscillating_frequency_scanner") @spellIds(37_390)
struct PlaceFrequencyScanner
{
    void on(ref SpellContext s, const ref CastChecked e)
    {
        EntityRef[1] found;
        if (s.creaturesNearby(e.caster, frequencyScanner, 25, found[]))
            s.refuse();
    }
}

/// The Oscillation Field: a player in the fields of five scanners has gauged the resonant frequency.
@spell("spell_oscillation_field") @spellIds(37_408)
struct OscillationField
{
    void on(ref SpellContext s, const ref AuraApplied e)
    {
        EntityRef[5] found;
        if (e.target.isPlayer && s.creaturesNearby(e.target, frequencyScanner, 40, found[]) >= 5)
            s.questEvent(e.target, 10_594);
    }
}

/// The Top Bunny Beam: its visual each tick (a creature's own periodic trigger does not pulse here).
@spell("spell_top_bunny_beam") @spellIds(37_418)
struct TopBunnyBeam
{
    void on(ref SpellContext s, const ref AuraTicked e)
    {
        s.consume();
        s.castSpell(e.target, 37_697, e.target);
    }
}

enum Tag gateStruck = tag!"bladesedge.gate_struck";

/// Death's Door's Fel Cannon: a player's Naturalized Ammunition possesses it, aimed at its warp-gate; left alone it
/// fires Fel Cannon Blasts at those who attack it.
@creature("npc_fel_cannon")
struct FelCannon
{
    static immutable Ability[] abilities = [
        { label: "blast", spell: 36_242, aim: Aim.victim, first: span(1000), every: span(2500), when: check("free") },
    ];
    Abilities!abilities casts;
    bool possessed;

    bool free(ref CreatureContext me) { return !possessed; }

    private void reset(ref CreatureContext me)
    {
        me.combatMovement(on: false);
        if (!possessed)
            me.unitFlags(UnitFlag.uninteractible);
    }
    void on(ref CreatureContext me, const ref Spawned e) { reset(me); }
    void on(ref CreatureContext me, const ref Reset e) { reset(me); }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != 39_219) // Death's Door Fel Cannon
            return;
        possessed = true;
        me.unitFlags(UnitFlag.uninteractible, set: false);
        if (const t = me.creatureNearby(22_495, 100))
            me.face(t);
    }

    void on(ref CreatureContext me, const ref AuraRemoved e)
    {
        if (e.spell != 39_219)
            return;
        possessed = false;
        me.unitFlags(UnitFlag.uninteractible);
        me.evade();
    }

    /// Its warp-gate destroyed: its gunner's credit (the player possessing it, or the one standing by it).
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != gateStruck)
            return;
        auto gunner = me.owner;
        if (!gunner.isPlayer)
            gunner = me.playerNearby(15);
        if (gunner)
            me.killCredit(gunner, e.value ? 22_504 : 22_503); // South Kill Bunny, North Kill Bunny
    }
}

/// A warp-gate of Death's Door: seven hits of its cannon's Artillery set it on fire, smoking, then ablaze, and
/// destroy it; while it is struck, an Unstable Fel-Imp each three seconds runs at the cannon.
@creature("npc_warp_gate")
struct WarpGate
{
    static immutable Location[14] fires = [
        Location(2199.255f, 5474.860f, 153.578f), Location(2185.102f, 5470.938f, 164.374f),
        Location(2185.104f, 5484.197f, 154.817f), Location(2188.340f, 5476.629f, 155.069f),
        Location(2194.513f, 5481.483f, 164.991f), Location(2178.581f, 5477.184f, 157.264f),
        Location(2188.340f, 5476.629f, 155.069f),
        Location(1982.273f, 5331.832f, 153.952f), Location(1987.307f, 5307.395f, 169.677f),
        Location(1980.868f, 5325.251f, 169.290f), Location(1981.730f, 5315.390f, 156.600f),
        Location(1989.396f, 5322.008f, 155.384f), Location(1973.351f, 5299.629f, 155.395f),
        Location(1981.730f, 5315.390f, 156.600f)];
    static immutable Location[2] impAt = [Location(2188.340f, 5476.629f, 155.069f, 5.259f),
        Location(1981.730f, 5315.390f, 156.600f, 0.262f)];
    enum uint unstableImp = 22_474, smallFire = 185_317, smoke = 185_318, bigFire = 185_319;
    // own timers: an imp each three seconds while it is struck.
    enum Step : ubyte { imp }
    Schedule!Step steps;
    EntityRef cannon;
    EntityRef[8] imps;
    ubyte hits;

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        foreach (ref i; imps)
            if (i == e.summoned) // (dead, or its time up)
                i = EntityRef.init;
    }

    private uint side(ref CreatureContext me) { return me.entryOf(me.self) == 22_471 ? 0 : 1; }

    void on(ref CreatureContext me, const ref Spawned e) { me.combatMovement(on: false); }

    private void reset(ref CreatureContext me)
    {
        foreach (ref i; imps)
            if (i)
            {
                me.despawn(i, 100);
                i = EntityRef.init;
            }
        hits = 0;
        cannon = EntityRef.init;
        steps.clear();
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != 39_221 || hits >= 7) // Artillery on the Warp-Gate
            return;
        if (!hits)
        {
            cannon = e.caster;
            steps.every(Step.imp, 3.seconds);
        }
        const at = fires[side(me) * 7 + hits];
        me.summonObject(hits == 3 ? smoke : hits == 6 ? bigFire : smallFire, at, hits == 3 ? 20 : 60);
        if (++hits < 7)
            return;
        me.signal(cannon, gateStruck, side(me));
        if (const b = me.creatureNearby(22_502, 30))
            me.castAs(b, 30_934, b, triggered: true); // Explosion
        reset(me);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (!me.alive(cannon) || !me.hasAura(cannon, 39_219))
            return reset(me);
        foreach (ref i; imps)
            if (!me.alive(i))
            {
                i = me.summon(unstableImp, impAt[side(me)], 20_000);
                me.unitFlagsOf(i, UnitFlag.uninteractible | UnitFlag.immuneToPlayer, set: false);
                me.attack(i, cannon);
                break;
            }
    }
}

/// The Spirit freed by the Spirit's Whistle: at its cage Leokk opens it (the world DB's movement script); then it
/// goes back to its rescuer and fades.
@creature("npc_spirit_prisoner_of_bladespire")
struct SpiritPrisoner
{
    // own timers: four seconds at the cage (the movement script's beat whose AI event reaches no script here).
    enum Step : ubyte { leave }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref WaypointReached e)
    {
        if (e.point == 1)
            steps.after(Step.leave, 4.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        Location at;
        if (me.locationOf(me.owner, at))
            me.moveTo(at, 1);
        else
            me.despawn();
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == 1)
            me.despawn();
    }
}

/// A Deadsoul Orb: flies from marker to marker of the next kind to its orb trigger, which hears of it (its
/// EventAI), and goes.
@creature("npc_deadsoul_orb")
struct DeadsoulOrb
{
    uint point;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        point = 1;
        onward(me);
    }

    private void onward(ref CreatureContext me)
    {
        if (point == 6)
            return me.moveTo(Location(2809.716f, 5250.526f, 274.4666f), 6, run: true);
        static immutable uint[5] markers = [20_851, 20_852, 20_853, 20_855, 20_856];
        Location at;
        const m = me.creatureNearby(markers[point - 1], 95);
        if (m && me.locationOf(m, at))
            me.moveTo(at, point);
        else
            me.despawn(3000);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != point)
            return;
        if (point == 6)
        {
            if (const t = me.creatureNearby(20_666, 15)) // Orb Trigger 01
                me.aiEvent(t, 5);
            return me.despawn();
        }
        ++point;
        onward(me);
    }
}

unittest
{
    import dmangos.content.testhost : Driven, creatureRef;

    // A Deadsoul Orb: from marker to marker; at the last place its orb trigger hears of it.
    auto m = Driven!(dmangos.content.bladesedge).make("npc_deadsoul_orb");
    foreach (entry; [20_851, 20_852, 20_853, 20_855, 20_856, 20_666])
    {
        m.host.nearby[entry] = creatureRef(entry);
        m.host.located[creatureRef(entry).guid] = Location(2800, 5250, 274);
    }
    m.raise(Spawned());
    foreach (point; 1 .. 7)
    {
        assert(m.host.lastPoint == point);
        m.raise(MovementDone(point));
    }
    assert(m.host.did("ai event 20666 5"));
}
