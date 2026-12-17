/// Black Temple (map 564): High Warlord Naj'entus, Supremus, the Shade of Akama, Gurtogg Bloodboil, Mother Shahraz,
/// Teron Gorefiend, the Reliquary of Souls, the Illidari Council.
///
/// Facts from CMaNGOS-tbc's `instance_black_temple`, `boss_najentus` and `boss_supremus` (its spell code for the
/// Needle Spine and the Naj'entus Spine), and 2.4.3's Spell.dbc (each spell below is there unless said) and
/// broadcast_text (each line).
/// - The instance keeps each fight.
/// - High Warlord Naj'entus: his words; Needle Spine every 3 seconds (its spine at up to three players near, none
///   impaled); Impaling Spine every 20 at a player not his victim (one of two lines), leaving a Naj'entus Spine at
///   the player (2.4.3 has not the spell that places it: placed by the instance), which a player takes up (Create
///   Naj'entus Spine; Remove Impaling Spine ends the impaling) and hurls at him; Tidal Shield every minute, his
///   spines held, until a hurled spine breaks it: Tidal Burst (one of three lines), his spines again in 20 and 10
///   seconds; Berserk at eight minutes (his words); Double Attack always; his room's leash (gone from it below x
///   300).
/// - Supremus: each minute between his two ways. At first Hateful Strike every 1.2 seconds at the healthiest in his
///   reach but his victim (else his victim). Then the ground cracks (Snare Self, threat forgotten): his gaze on one
///   player every ten seconds (its emote, Charge; that player his victim whatever the threat), Volcanic Eruption under
///   a player but him every 3-6 seconds, each volcano erupting. Molten Punch every 15-20 seconds, its stalker in
///   Molten Flame after a player; Berserk at fifteen minutes. (2.4.3 has not his Hateful Strike primer nor his Random
///   Target: done in his script.)
/// - Gurtogg Bloodboil: +20% Hit Chance and Acidic Wound always; a minute in his first way (Bloodboil on the five
///   players farthest from him every 11 seconds, Arcing Smash, Bewildering Strike, Eject, Fel-Acid Breath at a player
///   in his reach but the two most hated), then half a minute of Fel Rage on a player but those two: that player
///   taunts him, grows and is all he sees (Insignificance), a Fel Geyser beneath; Arcing Smash, Eject, Fel-Acid Breath
///   and Charge at that one; back, its threat gone. Berserk at ten minutes; his room's leash (gone from it below y
///   140).
/// - Mother Shahraz: Saber Lash always; a beam every 20 seconds (Sinful, Sinister, Vile or Wicked, never the same
///   twice running; one of three lines), each tick at a random player; a Prismatic Aura of six every 15 seconds;
///   Silencing Shriek every 30; Fatal Attraction every 22-40 seconds once three fight her: up to three players but
///   her tanks to one spot and bound, each second the bond's blast while another bound stands within 20 yards
///   (750 more each tick to the fourth), the bond gone from one alone; under 10% Random Periodic, every beam at once
///   (her words); Berserk at ten minutes (the same words).
/// - Teron Gorefiend: Doom Blossoms (each floats a few yards off, then a Shadow Bolt at a player every 1.2 seconds),
///   Crushing Shadows, Incinerate at one but his victim; Shadow of Death at a player but his victim and the marked:
///   when it runs out the player's Vengeful Spirit rises with four Shadowy Constructs (each after a player with
///   Atrophy), the player immune and in the spirit (Spiritual Vengeance); Berserk at ten minutes; his leash; his words
///   once as a player first comes in (area trigger 4665). (Not done: Shadow of Death keeping the player alive, and
///   lasting through blows: its end is timed in his script.)
/// - The Reliquary of Souls: players near wake it (or near one of its sight's triggers,
///   `dmangos.content.blacktempletrash`); three essences in turn, each still for 3.5 seconds then at the
///   nearest player: Suffering (Aura of Suffering, Enrage, Soul Drain), Desire (Aura of Desire: half of each blow back
///   on its striker; Rune Shield, Deaden, Spirit Shock every two seconds); each at 1 health back to the Reliquary
///   (its two lines), gone; then 21 Enslaved Souls, three every 2.4 seconds (Soul Release as each dies), the next
///   essence 41 seconds on; Anger last (Aura of Anger, Soul Scream, Spite; Seethe
///   when taunted), whose death wins the fight. An essence lost: all begins again.
/// - The Shade of Akama (CMaNGOS-tbc's `boss_shade_of_akama`): six Ashtongue Channelers hold it (Shade Soul Channel).
///   Asked, Akama walks to his place, and 3.5 seconds on channels at it (Akama Soul Channel: he cannot move); the two
///   generators send Ashtongue Sorcerers (every 25 seconds, each to 20 yards of the Shade, channelling at it),
///   Defenders (every 30, to Akama) and a wave of three (every 45, at Akama). Its channelers and sorcerers dead, the
///   Shade goes to Akama and fights him, all its eyes on him (Threat, Fixate); he fights back (Destructive Poison,
///   Chain Lightning; his words under 15%). Its death wins the fight: Akama frees his people (his Soul Retrieve, three
///   lines, fourteen Broken kneeling and hailing him) and the Ashtongue of the temple are friendly. Akama falling
///   (his words) loses it: all back, he answers again five minutes on (CMaNGOS-tbc: he comes back after five
///   minutes). (Not done: the Shade nearing him slowly as its channelers die; it goes once all are dead.)
/// - The Illidari Council (CMaNGOS-tbc's `illidari_council`): four members of one health, the council's: each blow
///   and heal at a member its too (Shared Rule), every 2.5 seconds each member a quarter of it (Empyreal
///   Equivalency), at the start each one's most a quarter of its most (Empyreal Balance); one struck, all four fight
///   (one of their words); Berserk on all at fifteen minutes (their words in turn); its death all four's (their
///   words). Gathios: a seal (Command or Blood in turn) and its Judgement, an aura (Chromatic Resistance or Devotion
///   in turn), a blessing on another member, Consecration, Hammer of Justice at a player beyond his reach. Zerevor
///   (at range, no swings): Arcane Bolt, Dampen Magic, Blizzard, Flamestrike, Arcane Explosion with players near.
///   Malande (at range): Empowered Smite, Circle of Healing, Divine Wrath, Reflective Shield. Veras: Vanish (his
///   words) with Deadly Strike, its Deadly Poison at a random player, run out its Envenom, his hate forgotten; back
///   by his Vanish teleport. Their hall's leash (gone from it below x 620). (Not done: Reflective Shield's half of
///   what it takes back at the striker; Balance of Power, which absorbs nothing in CMaNGOS-tbc either; 2.4.3 has not
///   Quiet Suicide: the four die.)
module dmangos.content.blacktemple;

import dmangos.scripting;
import dmangos.scripting.phases : noMoves;

enum : uint
{
    najentus = 22_887, supremus = 22_898, najentusSpine = 185_584, supremusVolcano = 23_085, punchStalker = 23_095,
    bloodboil = 22_948, shahraz = 22_947, teron = 22_871, doomBlossom = 23_123, shadowyConstruct = 23_111,
    reliquaryOfSouls = 22_856, essenceSuffering = 23_418, essenceDesire = 23_419, essenceAnger = 23_420,
    enslavedSoul = 23_469, worldTrigger = 23_472,
    shadeOfAkama = 22_841, akamaShade = 23_191, ashChanneler = 23_421, creatureGenerator = 23_210, ashSorcerer = 23_215,
    ashDefender = 23_216, ashElementalist = 23_523, ashRogue = 23_318, ashSpiritbinder = 23_524, ashBroken = 23_319,
    shadeTrigger = 23_351,
}

enum Tag spineDropped = tag!"blacktemple.spine_dropped"; /// an Impaling Spine landed: the player's guid
enum Tag spinesCleared = tag!"blacktemple.spines_cleared"; /// Naj'entus reset: his spines gone
enum Tag shadeReady = tag!"blacktemple.shade_ready"; /// Akama ready again after a loss: the channelers back
enum Tag teronIntro = tag!"blacktemple.teron_intro"; /// a player came into Teron Gorefiend's hall (to him)
enum Tag reliquaryWake = tag!"blacktemple.reliquary_wake"; /// a player near a trigger of its sight (to the Reliquary)

enum Fight : ubyte { najentus, supremus, bloodboil, shahraz, teron, reliquary, shade, council, illidan }

/// The fight of a creature of `entry`; -1 if none.
int fightOf(uint entry)
{
    switch (entry)
    {
    case najentus: return Fight.najentus;
    case supremus: return Fight.supremus;
    case bloodboil: return Fight.bloodboil;
    case shahraz: return Fight.shahraz;
    case teron: return Fight.teron;
    case essenceSuffering, essenceDesire, essenceAnger: return Fight.reliquary; // (the Anger's death wins it)
    case shadeOfAkama: return Fight.shade;
    case illidariCouncil, gathios, zerevor, malande, veras: return Fight.council; // (the council's death wins it)
    case 22_917: return Fight.illidan; // Illidan Stormrage (`dmangos.content.blacktempleillidan`)
    default: return -1;
    }
}

@instance("instance_black_temple")
struct BlackTemple
{
    EncounterState[Fight.max + 1] fights;
    @transient EntityRef[16] spines;
    @transient ubyte spineCount;
    @transient EntityRef[64] ashtongue; // the temple's Ashtongue, friendly once the Shade of Akama died
    @transient ubyte ashtongueCount;
    @transient bool channelersBack;
    @transient EntityRef summitGate; // the gate to the Temple Summit, open once the council died
    @transient EntityRef[2] summitDoors; // the summit's doors, shut while Illidan fights

    void on(ref InstanceContext copy, const ref Restored e)
    {
        foreach (ref fight; fights)
            if (fight == EncounterState.inProgress)
                fight = EncounterState.notStarted;
    }

    void on(ref InstanceContext copy, const ref PlayerEntered e)
    {
        // Channelers slain before the copy was loaded again: without them the Shade would be free at once.
        if (!channelersBack && fights[Fight.shade] == EncounterState.notStarted)
            copy.respawnKilled(ashChanneler);
        channelersBack = true;
    }

    /// The temple's Ashtongue (CMaNGOS-tbc's list) friendly once the Shade of Akama died.
    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        import std.algorithm.searching : canFind;

        static immutable uint[7] entries = [22_844, 22_845, 22_846, 22_847, 22_848, 22_849, 23_374];
        if (e.summoned || !entries[].canFind(e.creature.entry))
            return;
        if (ashtongueCount < ashtongue.length && !ashtongue[0 .. ashtongueCount].canFind(e.creature))
            ashtongue[ashtongueCount++] = e.creature;
        if (fights[Fight.shade] == EncounterState.done)
            copy.setFaction(e.creature, 1820);
    }

    /// The summit's gate open once the council died (Akama's opening of it with the spirits not done); its doors
    /// shut while Illidan fights.
    void on(ref InstanceContext copy, const ref ObjectLoaded e)
    {
        if (e.object.entry == 185_905)
        {
            summitGate = e.object;
            copy.door(e.object, open: fights[Fight.council] == EncounterState.done);
        }
        else if (e.object.entry == 186_261 || e.object.entry == 186_262)
        {
            summitDoors[e.object.entry - 186_261] = e.object;
            copy.door(e.object, open: fights[Fight.illidan] != EncounterState.inProgress);
        }
    }

    private void summitDoorsOpen(ref InstanceContext copy, bool open)
    {
        foreach (door; summitDoors)
            if (door)
                copy.door(door, open);
    }

    void on(ref InstanceContext copy, const ref Asked e)
    {
        const fight = fightOf(e.id);
        if (fight >= 0)
            copy.answer(fights[fight]);
    }

    private void set(ref InstanceContext copy, int fight, EncounterState state)
    {
        if (fight < 0 || fights[fight] == EncounterState.done || fights[fight] == state)
            return;
        fights[fight] = state;
        copy.checkpoint();
    }

    void on(ref InstanceContext copy, const ref CreatureEngaged e)
    {
        set(copy, fightOf(e.creature.entry), EncounterState.inProgress);
        if (fightOf(e.creature.entry) == Fight.illidan)
            summitDoorsOpen(copy, open: false);
    }

    void on(ref InstanceContext copy, const ref CreatureEvaded e)
    {
        set(copy, fightOf(e.creature.entry), EncounterState.failed);
        if (fightOf(e.creature.entry) == Fight.illidan)
            summitDoorsOpen(copy, open: true);
    }

    void on(ref InstanceContext copy, const ref CreatureDied e)
    {
        set(copy, fightOf(e.creature.entry), EncounterState.done);
        if (fightOf(e.creature.entry) == Fight.illidan)
            summitDoorsOpen(copy, open: true);
        else if (e.creature.entry == illidariCouncil && summitGate)
            copy.door(summitGate, open: true);
        if (e.creature.entry == shadeOfAkama)
            foreach (ashtongueOne; ashtongue[0 .. ashtongueCount])
                copy.setFaction(ashtongueOne, 1820);
    }

    /// A Naj'entus Spine where the impaled player stands (the player's guid, a player's being its low part); all
    /// of them gone as he resets.
    void on(ref InstanceContext copy, const ref Signal e)
    {
        if (e.id == spineDropped)
        {
            Location at;
            if (!copy.locationOf(EntityRef(cast(ulong) cast(uint) e.value), at))
                return;
            const spine = copy.summonObject(najentusSpine, at);
            if (spine && spineCount < spines.length)
                spines[spineCount++] = spine;
        }
        else if (e.id == spinesCleared)
        {
            foreach (spine; spines[0 .. spineCount])
                copy.despawnObject(spine);
            spineCount = 0;
        }
        else if (e.id == shadeReady) // Akama ready again: the Shade's channelers back
            copy.respawnKilled(ashChanneler);
    }
}

@creature("boss_najentus")
struct Najentus
{
    enum Phase : ubyte { normal, shielded }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "berserk", spell: 26_662, aim: Aim.self, first: span(480_000), say: 20_922 },
        { label: "tidalShield", spell: 39_872, aim: Aim.self, first: span(60_000), every: span(60_000) },
        { label: "impalingSpine", spell: 39_837, aim: Aim.randomPlayerNotVictim, first: span(20_000),
          every: span(20_000), phases: inPhases(Phase.normal) },
        { label: "needleSpine", spell: 39_992, aim: Aim.self, first: span(10_000), every: span(3000),
          phases: inPhases(Phase.normal) },
    ];
    Abilities!abilities casts;
    // own timers: his room's leash, looked at each second.
    enum Step : ubyte { leash }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        Reset nothing;
        on(me, nothing);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        phase.go(this, me, Phase.normal);
        steps.clear();
        if (!me.hasAura(me.self, 19_818))
            me.castSelf(19_818, triggered: true); // Double Attack
        me.signalDungeon(spinesCleared);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(21_085);
        if (!me.hasAura(me.self, 19_818)) // (as he spawned it may not have taken)
            me.castSelf(19_818, triggered: true);
        steps.after(Step.leash, 1.seconds);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(me.random(2) ? 21_092 : 21_091);
    }

    void on(ref CreatureContext me, const ref Died e) { me.sayText(21_093); }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 39_837) // Impaling Spine: his words, and the spine where it landed
        {
            me.sayText(me.random(2) ? 21_089 : 21_090);
            if (e.target.isPlayer)
                me.signalDungeon(spineDropped, cast(int) cast(uint) e.target.guid);
        }
        else if (e.spell == 39_872) // Tidal Shield: his spines held
            phase.go(this, me, Phase.shielded);
    }

    /// A hurled spine breaks his shield.
    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != 39_948 || !me.hasAura(me.self, 39_872)) // Hurl Spine
            return;
        me.removeAura(me.self, 39_872);
        me.castSelf(39_878, triggered: true); // Tidal Burst
        static immutable uint[3] lines = [21_088, 21_087, 21_095];
        me.sayText(lines[me.random(3)]);
        unshielded(me);
    }

    /// His shield broken, or run out (45 seconds).
    void on(ref CreatureContext me, const ref AuraRemoved e)
    {
        if (e.spell == 39_872)
            unshielded(me);
    }

    private void unshielded(ref CreatureContext me)
    {
        if (phase != Phase.shielded)
            return;
        phase.go(this, me, Phase.normal);
        casts.reset!"impalingSpine"(20_000);
        casts.reset!"needleSpine"(10_000);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (me.location.x < 300) // (CMaNGOS-tbc's leash: out of his room, x below 300)
            me.evade();
        else
            steps.after(Step.leash, 1.seconds);
    }
}

/// Needle Spine Targeting (39992): the needle (39835) at up to three players near, none impaled.
@spell("spell_needle_spine_targeting") @spellIds(39_992)
struct NeedleSpineTargeting
{
    void on(ref SpellContext it, const ref TargetChecked e)
    {
        it.keepAtMost(3);
        if (!e.target.isPlayer || it.hasAura(e.target, 39_837))
            it.exclude();
    }

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.castSpell(e.caster, 39_835, e.target);
    }
}

/// A Naj'entus Spine taken up: the spine itself (its use's Create Naj'entus Spine), and the impaling of the one it
/// was in over (Remove Impaling Spine).
@gameObject("go_najentus_spine")
struct NajentusSpine
{
    void on(ref GameObjectContext go, const ref ObjectUsed e)
    {
        go.castSpell(e.player, 39_977, e.player, triggered: true);
    }
}

/// Remove Impaling Spine (39977): its Impaling Spine gone.
@spell("spell_remove_impaling_spine") @spellIds(39_977)
struct RemoveImpalingSpine
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.removeAura(e.target, 39_837);
    }
}

@creature("boss_supremus")
struct Supremus
{
    enum Phase : ubyte { tank, gaze }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "berserk", spell: 45_078, aim: Aim.self, first: span(900_000) },
    ];
    Abilities!abilities casts;
    // own timers: the phases each minute, Hateful Strike's target (the healthiest in his reach but his victim: no
    // ability's aim), the gaze's target every ten seconds, Molten Punch and Volcanic Eruption with what they summon
    // (2.4.3 has not his Hateful Strike primer nor his Random Target: done here).
    enum Step : ubyte { phaseSwitch, settle, hateful, punch, stalker, eruption, volcano, newTarget }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Reset e)
    {
        phase.go(this, me, Phase.tank);
        steps.clear();
        me.fixate(EntityRef.init);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.phaseSwitch, 60.seconds);
        steps.after(Step.hateful, 5.seconds);
        steps.after(Step.punch, (11_000 + me.random(3701)).msecs);
    }

    void on(ref CreatureContext me, const ref Died e) { clearSummons(me); }

    void on(ref CreatureContext me, const ref Evaded e) { clearSummons(me); }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.phaseSwitch: switchPhase(me); break;
        case Step.settle: // a moment held, then on
            me.combatMovement(on: true);
            me.melee(on: true);
            if (phase.now == Phase.gaze)
                steps.after(Step.newTarget, 0.msecs);
            break;
        case Step.hateful: // the healthiest in his reach but his victim (else his victim)
            if (phase.now == Phase.tank)
            {
                hatefulStrike(me);
                steps.after(Step.hateful, 1200.msecs);
            }
            break;
        case Step.punch: // Molten Punch: its stalker, set on its way a moment on
            me.castSelf(40_126);
            steps.after(Step.stalker, 200.msecs);
            steps.after(Step.punch, (15_000 + me.random(5001)).msecs);
            break;
        case Step.stalker: // each new stalker in molten flame, after a player but his victim (else his victim)
            EntityRef[8] stalkers;
            foreach (stalker; stalkers[0 .. me.creaturesNearby(punchStalker, 60, stalkers[])])
                if (!me.hasAura(stalker, 40_980))
                {
                    const target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
                    const chased = target ? target : me.victim;
                    me.castAs(stalker, 40_980, stalker, triggered: true); // Molten Flame
                    if (chased)
                    {
                        me.attack(stalker, chased);
                        me.addThreat(stalker, chased, 1_000_000);
                    }
                }
            break;
        case Step.eruption: // a volcano under a player but his victim
            if (phase.now != Phase.gaze)
                break;
            const target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
            if (target && me.castSpell(40_276, target) == ActionResult.ok)
                steps.after(Step.volcano, 200.msecs);
            steps.after(Step.eruption, (3000 + me.random(3001)).msecs);
            break;
        case Step.volcano: // each new volcano erupting (its geysers)
            EntityRef[24] volcanoes;
            foreach (volcano; volcanoes[0 .. me.creaturesNearby(supremusVolcano, 100, volcanoes[])])
                if (!me.hasAura(volcano, 40_117))
                    me.castAs(volcano, 40_117, volcano, triggered: true);
            break;
        case Step.newTarget: // his gaze on a player
            if (phase.now != Phase.gaze)
                break;
            const target = me.selectTarget(Pick.random, PickFilter.player);
            if (target)
            {
                me.fixate(target);
                me.castSpell(41_581, target, triggered: true); // Charge
                me.sayText(21_959);
            }
            steps.after(Step.newTarget, 10.seconds);
            break;
        }
    }

    /// Each minute: the ground cracks and his gaze on one player at a time, with his volcanoes; or back to his
    /// victim with Hateful Strike. Threat forgotten either way; a moment and a half held.
    private void switchPhase(ref CreatureContext me)
    {
        if (phase.now == Phase.tank)
        {
            me.castSelf(41_922, triggered: true); // Snare Self
            me.sayText(21_018);
            phase.go(this, me, Phase.gaze);
            steps.after(Step.eruption, 6.seconds);
        }
        else
        {
            me.removeAura(me.self, 41_922);
            me.fixate(EntityRef.init);
            me.sayText(21_019);
            phase.go(this, me, Phase.tank);
            steps.after(Step.hateful, 5.seconds);
        }
        me.resetThreat();
        me.combatMovement(on: false);
        me.melee(on: false);
        steps.after(Step.settle, 1500.msecs);
        steps.after(Step.phaseSwitch, 60.seconds);
    }

    private void hatefulStrike(ref CreatureContext me)
    {
        EntityRef[40] found;
        EntityRef best;
        uint most;
        foreach (who; found[0 .. me.threatList(found[])])
            if (who != me.victim && me.inMeleeReach(who) && me.healthOf(who) > most)
            {
                most = me.healthOf(who);
                best = who;
            }
        if (!best && me.victim && me.inMeleeReach(me.victim))
            best = me.victim;
        if (best)
            me.castSpell(41_926, best, triggered: true);
    }

    private void clearSummons(ref CreatureContext me)
    {
        me.fixate(EntityRef.init);
        static immutable uint[2] theirs = [supremusVolcano, punchStalker];
        foreach (entry; theirs)
        {
            EntityRef[24] found;
            foreach (add; found[0 .. me.creaturesNearby(entry, 150, found[])])
                me.despawn(add);
        }
    }
}

@creature("boss_gurtogg_bloodboil")
struct GurtoggBloodboil
{
    enum Phase : ubyte { one, felRage }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "berserk", spell: 27_680, aim: Aim.self, first: span(600_000) },
        { label: "bloodboil", spell: 42_005, aim: Aim.self, first: span(11_000), every: span(11_000),
          phases: inPhases(Phase.one) },
        { label: "arcingSmash", spell: 40_457, aim: Aim.self, first: span(19_000), every: span(10_000),
          phases: inPhases(Phase.one) },
        { label: "arcingSmash2", spell: 40_599, aim: Aim.self, first: span(10_000), every: span(10_000),
          phases: inPhases(Phase.felRage) },
        { label: "bewilderingStrike", spell: 40_491, aim: Aim.victim, first: span(15_000), every: span(20_000),
          phases: inPhases(Phase.one) },
        { label: "eject", spell: 40_486, aim: Aim.victim, first: span(10_000), every: span(15_000),
          phases: inPhases(Phase.one) },
        { label: "eject2", spell: 40_597, aim: Aim.victim, first: span(10_000), every: span(15_000),
          phases: inPhases(Phase.felRage) },
        { label: "felAcid2", spell: 40_595, aim: Aim.victim, first: span(12_000, 15_000), every: span(7000, 23_000),
          phases: inPhases(Phase.felRage) },
        { label: "charge", spell: 40_602, aim: Aim.victim, first: span(2000, 5000), every: span(10_000, 15_000),
          phases: inPhases(Phase.felRage) },
    ];
    Abilities!abilities casts;
    // own timers: his two ways, a minute and half a minute; Fel-Acid Breath's target in the first (a player in his
    // reach but the two most hated: no ability's aim); his room's leash (y below 140), looked at each second.
    enum Step : ubyte { phaseSwitch, felAcid, leash }
    Schedule!Step steps;
    EntityRef raging;

    void on(ref CreatureContext me, const ref Reset e)
    {
        phase.go(this, me, Phase.one);
        steps.clear();
        raging = EntityRef.init;
        auras(me);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(21_740);
        auras(me);
        steps.after(Step.phaseSwitch, 60.seconds);
        steps.after(Step.felAcid, (8000 + me.random(15_001)).msecs);
        steps.after(Step.leash, 1.seconds);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(me.random(2) ? 21_741 : 21_742);
    }

    // (his death cry, "Aaaahrg...", and one of his two enrage lines, "<babbling>", are sounds only: neither is in
    // 2.4.3's broadcast_text)
    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 27_680 && me.random(2))
            me.sayText(21_745);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.phaseSwitch:
            switchPhase(me);
            break;
        case Step.felAcid: // a player in his reach but the two most hated (his victim if there is none)
            if (phase.now == Phase.one)
            {
                EntityRef target = me.victim;
                EntityRef[40] found;
                const n = me.threatList(found[]);
                if (n >= 2)
                {
                    EntityRef[40] fit;
                    uint k;
                    foreach (who; found[0 .. n])
                        if (who.isPlayer && who != found[0] && who != found[1] && me.inMeleeReach(who))
                            fit[k++] = who;
                    if (k)
                        target = fit[me.random(k)];
                }
                if (target)
                    me.castSpell(40_508, target);
            }
            steps.after(Step.felAcid, (7000 + me.random(16_001)).msecs);
            break;
        case Step.leash:
            if (me.location.y < 140) // (CMaNGOS-tbc's leash: out of his room, y below 140)
                me.evade();
            else
                steps.after(Step.leash, 1.seconds);
            break;
        }
    }

    /// His +20% Hit Chance and Acidic Wound.
    private void auras(ref CreatureContext me)
    {
        if (!me.hasAura(me.self, 43_689))
            me.castSelf(43_689, triggered: true);
        if (!me.hasAura(me.self, 40_484))
            me.castSelf(40_484, triggered: true);
    }

    /// A minute in his first way, half a minute in Fel Rage: on a player but the two most hated, who taunts him,
    /// grows, and is all he sees (Insignificance on the rest), a Fel Geyser under that player; then back, that
    /// player's threat gone.
    private void switchPhase(ref CreatureContext me)
    {
        if (phase.now == Phase.one)
        {
            const target = me.selectTarget(Pick.random, PickFilter.player, 2);
            if (!target)
            {
                steps.after(Step.phaseSwitch, 1.seconds);
                return;
            }
            raging = target;
            me.castSelf(40_594, triggered: true); // Fel Rage
            me.sayText(me.random(2) ? 21_743 : 21_744);
            static immutable uint[4] onPlayer = [40_604, 40_616, 41_625, 46_787];
            foreach (spell; onPlayer)
                me.castSpell(spell, target, triggered: true);
            me.castAs(target, 40_603, me.self, triggered: true); // Taunt Gurtogg
            me.castSelf(40_618, triggered: true); // Insignificance
            me.removeAura(me.self, 40_484);
            me.castSelf(40_591, triggered: true); // Fel Geyser
            me.castSpell(40_569, target, triggered: true); // its summons
            phase.go(this, me, Phase.felRage);
            steps.after(Step.phaseSwitch, 30.seconds);
        }
        else
        {
            auras(me);
            me.castSelf(40_591, triggered: true);
            if (raging)
                me.modifyThreat(raging, -100);
            raging = EntityRef.init;
            phase.go(this, me, Phase.one);
            casts.reset!"bloodboil"(10_000);
            casts.reset!"arcingSmash"(10_000);
            casts.reset!"bewilderingStrike"(28_000);
            casts.reset!"eject"(30_000);
            steps.after(Step.felAcid, (8000 + me.random(15_001)).msecs);
            steps.after(Step.phaseSwitch, 60.seconds);
        }
    }
}

@creature("npc_fel_geyser")
struct FelGeyser
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.castSelf(40_593, triggered: true); // Fel Geyser (its blast)
        me.castSelf(40_031, triggered: true); // Birth - No Visual
    }
}

/// Bloodboil (42005): the five players farthest from him.
@spell("spell_bloodboil") @spellIds(42_005)
struct Bloodboil
{
    void on(ref SpellContext it, const ref TargetChecked e)
    {
        if (!e.target.isPlayer)
            return it.exclude();
        const from = it.location(e.caster);
        const mine = from.distanceSq(it.location(e.target));
        EntityRef[40] near;
        uint farther;
        foreach (who; near[0 .. it.playersNear(e.caster, 100, near[])])
            if (who != e.target && from.distanceSq(it.location(who)) > mine)
                ++farther;
        if (farther >= 5)
            it.exclude();
    }
}

@creature("boss_mother_shahraz")
struct MotherShahraz
{
    static immutable Ability[] abilities = [
        { label: "berserk", spell: 45_078, aim: Aim.self, first: span(600_000), say: 21_357 },
        { label: "shriek", spell: 40_823, aim: Aim.self, first: span(30_000), every: span(30_000) },
    ];
    Abilities!abilities casts;
    // own timers: her beams every 20 seconds, never the same twice running; a Prismatic Aura of six at random every 15
    // seconds (an ability's spell is fixed); Fatal Attraction once three are on her threat list; under 10% every
    // beam at once.
    enum Step : ubyte { beam, prismatic, attraction }
    Schedule!Step steps;
    ubyte beam;
    bool frenzied;

    static immutable uint[4] beams = [40_862, 40_863, 40_865, 40_866]; // Sinful, Sinister, Vile, Wicked Periodic
    static immutable uint[6] prismatics = [40_880, 40_882, 40_883, 40_891, 40_896, 40_897];

    void on(ref CreatureContext me, const ref Reset e)
    {
        steps.clear();
        beam = cast(ubyte) me.random(4);
        frenzied = false;
        me.removeAura(me.self, 40_867);
        foreach (b; beams)
            me.removeAura(me.self, b);
        if (!me.hasAura(me.self, 40_816))
            me.castSelf(40_816, triggered: true); // Saber Lash
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(21_769);
        if (!me.hasAura(me.self, 40_816))
            me.castSelf(40_816, triggered: true);
        steps.after(Step.beam, 15.seconds);
        steps.after(Step.prismatic, 15.seconds);
        steps.after(Step.attraction, (22_000 + me.random(7001)).msecs);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(me.random(2) ? 21_774 : 21_776);
    }

    void on(ref CreatureContext me, const ref Died e) { me.sayText(21_777); }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (frenzied || !e.crossed(10))
            return;
        frenzied = true;
        foreach (b; beams)
            me.removeAura(me.self, b);
        me.castSelf(40_867, triggered: true); // Random Periodic
        me.sayText(21_357);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.beam: // another of her four beams, a line of three
            if (frenzied)
                break;
            foreach (b; beams)
                me.removeAura(me.self, b);
            beam = cast(ubyte)((beam + 1 + me.random(3)) % 4);
            if (me.castSelf(beams[beam], triggered: true) == ActionResult.ok)
                me.sayText(21_770 + me.random(3));
            steps.after(Step.beam, 20.seconds);
            break;
        case Step.prismatic:
            me.castSelf(prismatics[me.random(6)]);
            steps.after(Step.prismatic, 15.seconds);
            break;
        case Step.attraction: // Fatal Attraction, once three are on her threat list
            EntityRef[3] three;
            if (me.threatList(three[]) >= 3 && me.castSelf(40_869) == ActionResult.ok)
            {
                static immutable uint[3] lines = [21_766, 21_768, 21_768]; // (CMaNGOS-tbc: the second line twice)
                me.sayText(lines[me.random(3)]);
                steps.after(Step.attraction, (22_000 + me.random(18_001)).msecs);
            }
            else
                steps.after(Step.attraction, 1.seconds);
            break;
        }
    }
}

/// Her beams (Sinful, Sinister, Vile, Wicked Periodic, and under 10% Random Periodic): each tick the beam at a
/// random player she fights.
@spell("spell_shahraz_beam_periodic") @spellIds(40_862, 40_863, 40_865, 40_866, 40_867)
struct ShahrazBeamPeriodic
{
    void on(ref SpellContext it, const ref AuraTicked e)
    {
        it.consume();
        static immutable uint[4] beamOf = [40_827, 40_859, 40_860, 40_861];
        EntityRef[40] players;
        const n = cast(uint) it.playersNear(e.target, 100, players[]);
        if (!n)
            return;
        const which = it.spellId == 40_867 ? it.random(4) : it.spellId == 40_862 ? 0 : it.spellId == 40_863 ? 1
            : it.spellId == 40_865 ? 2 : 3;
        it.castSpell(e.target, beamOf[which], players[it.random(n)], triggered: true);
    }
}

/// Fatal Attraction (40869): up to three players near, not those her Saber Lash marks (her tanks); each to the same
/// spot and bound (41001).
@spell("spell_fatal_attraction") @spellIds(40_869)
struct FatalAttraction
{
    void on(ref SpellContext it, const ref TargetChecked e)
    {
        it.keepAtMost(3);
        if (!e.target.isPlayer || it.hasAura(e.target, 43_690))
            it.exclude();
    }

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.target.isPlayer)
            it.castSpell(e.caster, 41_001, e.target, triggered: true);
    }
}

/// Fatal Attraction's bond (41001): each second, with another bound within 20 yards, its blast (40871) the stronger
/// each tick up to the fourth (750 each); alone, the bond is gone.
@spell("spell_fatal_attraction_bond") @spellIds(41_001)
struct FatalAttractionBond
{
    void on(ref SpellContext it, const ref AuraTicked e)
    {
        EntityRef[40] near;
        bool other;
        foreach (who; near[0 .. it.playersNear(e.target, 20, near[])])
            if (it.hasAura(who, 41_001))
                other = true;
        if (!other)
            return cast(void) it.removeAura(e.target, 41_001);
        const int[3] values = [cast(int)((e.tick < 4 ? e.tick : 4) * 750), 0, 0];
        it.castCustom(e.target, 40_871, e.target, values);
    }
}

@creature("boss_teron_gorefiend")
struct TeronGorefiend
{
    static immutable Ability[] abilities = [
        { label: "berserk", spell: 45_078, aim: Aim.self, first: span(600_000) },
        { label: "doomBlossom", spell: 40_188, aim: Aim.self, first: span(5000, 10_000), every: span(35_000) },
        { label: "crushingShadows", spell: 40_243, aim: Aim.self, first: span(22_000), every: span(10_000, 26_000) },
        { label: "incinerate", spell: 40_239, aim: Aim.randomNotVictim, first: span(20_000, 30_000),
          every: span(20_000, 50_000) },
    ];
    Abilities!abilities casts;
    // own timers: Shadow of Death at a player but his victim and those already marked (no ability's aim), again
    // 30-50 seconds after it lands, each second until it can; its end 55 seconds on (here its 2.4.3 absorb of 100
    // breaks at the first blows: CMaNGOS-tbc's absorbs nothing), two marks at most at once; his room's leash.
    enum Step : ubyte { shadowOfDeath, rise0, rise1, leash }
    Schedule!Step steps;
    EntityRef[2] marked;
    ubyte nextMark;
    bool introDone;

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != teronIntro || introDone || me.inCombat)
            return;
        introDone = true;
        me.sayText(21_098); // "I was the first you know. For me the wheel of death has spun many times. ..."
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        steps.clear();
        marked[] = EntityRef.init;
        nextMark = 0;
        clearSummons(me);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(21_097);
        steps.after(Step.shadowOfDeath, 10.seconds);
        steps.after(Step.leash, 1.seconds);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(me.random(2) ? 21_099 : 21_100);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.sayText(21_106);
        me.castSelf(41_999, triggered: true); // Shadow of Death Remove
        me.castSelf(44_659, triggered: true); // Destroy All Spirits
        clearSummons(me);
    }

    void on(ref CreatureContext me, const ref Evaded e)
    {
        me.castSelf(44_659, triggered: true);
        clearSummons(me);
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 40_188 && me.random(2)) // Doom Blossom: now and then one of two lines
            me.sayText(me.random(2) ? 21_102 : 21_101);
        else if (e.spell == 40_243 && me.random(2)) // Crushing Shadows
            me.sayText(me.random(2) ? 21_103 : 21_104);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.shadowOfDeath:
            EntityRef[40] found, fit;
            uint k;
            foreach (who; found[0 .. me.threatList(found[])])
                if (who.isPlayer && who != me.victim && !me.hasAura(who, 40_251))
                    fit[k++] = who;
            const target = k ? fit[me.random(k)] : EntityRef.init;
            if (target && me.castSpell(40_251, target) == ActionResult.ok)
            {
                marked[nextMark] = target;
                steps.after(nextMark ? Step.rise1 : Step.rise0, 55.seconds);
                nextMark ^= 1;
                me.sayText(me.random(2) ? 21_103 : 21_104);
                steps.after(Step.shadowOfDeath, (30_000 + me.random(20_001)).msecs);
            }
            else
                steps.after(Step.shadowOfDeath, 1.seconds);
            break;
        case Step.rise0:
        case Step.rise1:
            rise(me, marked[step == Step.rise1]);
            break;
        case Step.leash: // (CMaNGOS-tbc's: out of his hall, x below 512.8 and y above 402.8)
            const at = me.location;
            if (at.x < 512.8f && at.y > 402.8f)
                me.evade();
            else
                steps.after(Step.leash, 1.seconds);
            break;
        }
    }

    /// Shadow of Death's end on `player`: its spirit rises (Summon Spirit) with four Shadowy Constructs beside, the
    /// player immune (Possess Spirit Immune) and in the spirit (Spiritual Vengeance).
    private void rise(ref CreatureContext me, EntityRef player)
    {
        static immutable uint[7] casts = [40_266, 40_270, 41_948, 41_949, 41_950, 40_282, 40_268];
        me.removeAura(player, 40_251);
        foreach (spell; casts)
            me.castAs(player, spell, player, triggered: true);
    }

    /// His Doom Blossoms and the Shadowy Constructs of the players he marked.
    private void clearSummons(ref CreatureContext me)
    {
        EntityRef[40] found;
        foreach (entry; [doomBlossom, shadowyConstruct])
            foreach (who; found[0 .. me.creaturesNearby(entry, 200, found[])])
                me.despawn(who);
    }
}

/// Area trigger 4665, at Teron Gorefiend's hall: he speaks to the first player come in, once, alive.
@areaTrigger("at_teron_gorefiend")
struct AtTeronGorefiend
{
    void on(ref AreaTriggerContext at, const ref TriggerEntered e)
    {
        if (const him = at.creatureNear(teron, e.at, 150))
            at.signal(him, teronIntro);
    }
}

@creature("npc_doom_blossom")
struct DoomBlossom
{
    // own timers: a Shadow Bolt at a random player every 1.2 seconds once it has floated to its place (or after
    // four seconds).
    enum Step : ubyte { bolt }
    Schedule!Step steps;
    bool bolting;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        import std.math : cos, sin;

        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
        me.zoneCombat();
        auto at = me.location;
        const angle = me.random(360) * 3.14159f / 180;
        at.x += 8 * cos(angle);
        at.y += 8 * sin(angle);
        me.moveNow(at, 1, run: false); // (its Summon Blossom Move Target's place: a few yards off)
        steps.after(Step.bolt, 4.seconds);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == 1 && !bolting)
        {
            steps.clear();
            steps.after(Step.bolt, 0.seconds);
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        bolting = true;
        if (!me.inCombat)
            me.zoneCombat();
        EntityRef[40] near; // (CMaNGOS-tbc: a random player it fights; it fights all in the zone)
        if (const n = cast(uint) me.playersNear(100, near[]))
            me.castSpell(40_185, near[me.random(n)]);
        steps.after(Step.bolt, 1200.msecs);
    }
}

@creature("npc_shadow_construct")
struct ShadowyConstruct
{
    // own timers: a moment still, then after a player he fights with a great deal of threat; Atrophy at its victim
    // every 2.5 seconds within reach.
    enum Step : ubyte { hunt, atrophy }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.castSelf(40_326, triggered: true); // Shadowy Construct
        me.castSelf(40_334, triggered: true); // Shadow Strikes
        me.reactState(Reaction.defensive);
        me.combatMovement(on: false);
        steps.after(Step.hunt, 1500.msecs);
        steps.after(Step.atrophy, 2500.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.hunt: // a random player of Teron's (CMaNGOS-tbc: of his threat list; here those near)
            EntityRef[40] near;
            const n = cast(uint) me.playersNear(100, near[]);
            if (n)
            {
                const target = near[me.random(n)];
                me.combatMovement(on: true);
                me.addThreat(target, 100_000);
                me.attack(target);
                me.zoneCombat();
            }
            break;
        case Step.atrophy:
            if (me.victim && me.inMeleeReach(me.victim) && me.castSpell(40_327, me.victim) == ActionResult.ok)
                steps.after(Step.atrophy, 2500.msecs);
            else
                steps.after(Step.atrophy, 500.msecs);
            break;
        }
    }
}

// ---------------------------------------------------------------------------------------------------------------------
// Reliquary of Souls
// ---------------------------------------------------------------------------------------------------------------------

enum Tag essenceHome = tag!"blacktemple.essence_home"; /// an essence came back to the Reliquary: its entry
enum Tag essenceFled = tag!"blacktemple.essence_fled"; /// an essence or a soul lost its fight: all again
enum Tag soulReleased = tag!"blacktemple.soul_released"; /// an Enslaved Soul died

@creature("boss_reliquary_of_souls")
struct ReliquaryOfSouls
{
    enum Phase : ubyte { idle, suffering, desire, anger, done }
    // own timers: a look each second for players come near; four seconds on the first essence; three souls every
    // 2.4 seconds up to 21, the next essence 41 seconds after its last came back.
    enum Step : ubyte { look, submerge, souls }
    Schedule!Step steps;
    Phase phase;
    ubyte summoned, released;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        Reset nothing;
        on(me, nothing);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        phase = Phase.idle;
        summoned = released = 0;
        steps.clear();
        me.removeAura(me.self, 28_819);
        me.standState(StandState.sleep);
        me.combatMovement(on: false);
        me.reactState(Reaction.passive);
        if (me.askDungeon(essenceAnger) == EncounterState.done) // (won before the copy was loaded again)
        {
            phase = Phase.done;
            me.standState(StandState.dead);
            return;
        }
        clearSouls(me);
        steps.after(Step.look, 1.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.look: // a player within 40 yards: the event begins (or near a trigger of its sight: `Signal`)
            EntityRef[1] near;
            if (phase == Phase.idle && me.playersNear(40, near[]))
                wake(me);
            else if (phase == Phase.idle)
                steps.after(Step.look, 1.seconds);
            break;
        case Step.submerge: // the souls gone, the next essence up, it sinks
            static immutable uint[3] essences = [41_488, 41_493, 41_496];
            if (phase < Phase.suffering || phase > Phase.anger)
                break;
            clearSouls(me);
            me.castSelf(essences[phase - Phase.suffering], triggered: true);
            me.castSelf(28_819, triggered: true); // Submerge Visual
            break;
        case Step.souls:
            // Summon Enslaved Soul (41537): a World Trigger within 28 yards casts 41538, the soul at it.
            EntityRef[80] triggers;
            if (const n = cast(uint) me.creaturesNearby(worldTrigger, 28, triggers[]))
                foreach (i; 0 .. 3)
                {
                    const at = triggers[me.random(n)];
                    me.castAs(at, 41_538, at, triggered: true);
                }
            summoned += 3;
            if (summoned < 21)
                steps.after(Step.souls, 2400.msecs);
            break;
        }
    }

    private void wake(ref CreatureContext me)
    {
        phase = Phase.suffering;
        steps.cancel(Step.look);
        me.standState(StandState.stand);
        steps.after(Step.submerge, 4.seconds);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == reliquaryWake && phase == Phase.idle)
            wake(me);
        else if (e.id == essenceHome && phase >= Phase.suffering && phase < Phase.anger)
        {
            phase = cast(Phase)(phase + 1);
            summoned = released = 0;
            me.removeAura(me.self, 28_819);
            steps.clear();
            steps.after(Step.souls, 1.seconds);
            steps.after(Step.submerge, 41.seconds);
        }
        else if (e.id == soulReleased)
            ++released; // (CMaNGOS-tbc: the next essence four seconds sooner once all 21 died; not done)
        else if (e.id == essenceFled && phase != Phase.idle && phase != Phase.done)
        {
            Reset nothing;
            on(me, nothing);
        }
        else if (e.id == essenceAngerDied)
        {
            phase = Phase.done;
            steps.clear();
            me.standState(StandState.dead);
        }
    }

    private void clearSouls(ref CreatureContext me)
    {
        EntityRef[40] found;
        foreach (soul; found[0 .. me.creaturesNearby(enslavedSoul, 200, found[])])
            me.despawn(soul);
    }
}

enum Tag essenceAngerDied = tag!"blacktemple.essence_anger_died"; /// the Essence of Anger died: the Reliquary done

/// What the three essences share: still for three and a half seconds, then at the nearest player (gone if none);
/// lost, it is gone and the Reliquary begins again; its room's leash (gone from it above x 660.9 and y 66.9).
mixin template Essence()
{
    // own timers: its wake, and its leash, looked at each second.
    enum Step : ubyte { wake, leash, spiritShock }
    Schedule!Step steps;
    bool home;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        static if (prevented)
            me.deathPrevention(on: true);
        steps.after(Step.wake, 3500.msecs);
        steps.after(Step.leash, 1.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.wake:
            me.reactState(Reaction.aggressive);
            me.zoneCombat();
            if (const target = me.selectTarget(Pick.nearest, PickFilter.player))
                me.attack(target);
            else
                flee(me);
            break;
        case Step.leash:
            const at = me.location;
            if (at.x > 660.9f && at.y > 66.8902f)
                return flee(me);
            steps.after(Step.leash, 1.seconds);
            break;
        case Step.spiritShock:
            static if (__traits(hasMember, typeof(this), "spiritShock"))
                spiritShock(me);
            break;
        }
    }

    void on(ref CreatureContext me, const ref Evaded e) { flee(me); }

    void on(ref CreatureContext me, const ref EnteredCombat e) { entered(me); }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            killed(me);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        static if (__traits(hasMember, typeof(this), "died"))
            died(me);
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        static if (__traits(hasMember, typeof(this), "spellHit"))
            spellHit(me, e.spell);
    }

    private void flee(ref CreatureContext me)
    {
        if (const reliquary = me.creatureNearby(reliquaryOfSouls, 200))
            me.signal(reliquary, essenceFled);
        me.despawn(me.self);
    }

    static if (prevented)
    {
        /// At 1 health: its fight over, it goes back to the Reliquary (its line), its line there, and is gone.
        void on(ref CreatureContext me, const ref Damaged e)
        {
            static if (__traits(hasMember, typeof(this), "damaged"))
                damaged(me, e);
            if (home || e.after > 0)
                return;
            home = true;
            steps.clear();
            me.interrupt();
            static immutable uint[5] own = [41_292, 41_296, 41_350, 41_431, 41_305];
            foreach (aura; own)
                me.removeAura(me.self, aura);
            me.unitFlags(UnitFlag.uninteractible);
            me.reactState(Reaction.passive);
            me.combatMovement(on: false);
            me.sayText(recapLine);
            Location at;
            if (const reliquary = me.creatureNearby(reliquaryOfSouls, 200))
                if (me.locationOf(reliquary, at))
                    return me.moveNow(at, 1, run: true);
            me.despawn(me.self);
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point != 1 || !home)
                return;
            me.sayText(afterLine);
            if (const reliquary = me.creatureNearby(reliquaryOfSouls, 200))
                me.signal(reliquary, essenceHome, cast(int) me.self.entry);
            me.despawn(me.self);
        }
    }
}

@creature("boss_essence_of_suffering")
struct EssenceOfSuffering
{
    enum prevented = true, recapLine = 21_764, afterLine = 21_765;
    mixin Essence;
    static immutable Ability[] abilities = [
        { label: "enrage", spell: 41_305, aim: Aim.self, first: span(45_000), every: span(45_000), say: 21_763 },
        { label: "soulDrain", spell: 41_303, aim: Aim.self, first: span(30_000), every: span(22_000) },
    ];
    Abilities!abilities casts;

    private void entered(ref CreatureContext me)
    {
        me.sayText(21_759);
        me.castSelf(41_292, triggered: true); // Aura of Suffering
        me.castSelf(41_296, triggered: true); // Essence of Suffering Passive
    }

    private void killed(ref CreatureContext me) { me.sayText(me.random(2) ? 21_761 : 21_762); }
}

@creature("boss_essence_of_desire")
struct EssenceOfDesire
{
    enum prevented = true, recapLine = 21_757, afterLine = 21_758;
    mixin Essence;
    static immutable Ability[] abilities = [
        { label: "runeShield", spell: 41_431, aim: Aim.self, first: span(10_000, 15_000), every: span(15_000) },
        { label: "deaden", spell: 41_410, aim: Aim.victim, first: span(15_000), every: span(30_000), say: 21_755 },
    ];
    Abilities!abilities casts;

    private void entered(ref CreatureContext me)
    {
        me.sayText(21_752);
        me.castSelf(41_350); // Aura of Desire
        steps.after(Step.spiritShock, (5000 + me.random(5001)).msecs);
    }

    private void killed(ref CreatureContext me)
    {
        static immutable uint[3] lines = [21_753, 21_754, 21_756];
        me.sayText(lines[me.random(3)]);
    }

    /// Aura of Desire: half of each blow back on its striker (41352).
    private void damaged(ref CreatureContext me, const ref Damaged e)
    {
        if (e.attacker && e.amount >= 2)
            me.castCustom(e.attacker, 41_352, e.attacker, [cast(int)(e.amount / 2), 0, 0]);
    }

    /// Spirit Shock at its victim each two seconds (five after an interrupt: 2.4.3's chain of them).
    private void spiritShock(ref CreatureContext me)
    {
        if (home)
            return;
        const ok = me.victim && me.castSpell(41_426, me.victim) == ActionResult.ok;
        steps.after(Step.spiritShock, ok ? 2.seconds : 500.msecs);
    }
}

@creature("boss_essence_of_anger")
struct EssenceOfAnger
{
    enum prevented = false;
    mixin Essence;
    static immutable Ability[] abilities = [
        { label: "soulScream", spell: 41_545, aim: Aim.self, first: span(10_000), every: span(10_000) },
        { label: "spite", spell: 41_376, aim: Aim.self, first: span(20_000), every: span(20_000), say: 21_751 },
    ];
    Abilities!abilities casts;

    private void entered(ref CreatureContext me)
    {
        me.sayText(21_746);
        me.castSelf(41_337); // Aura of Anger
    }

    private void killed(ref CreatureContext me) { me.sayText(21_748); }

    private void died(ref CreatureContext me)
    {
        me.sayText(21_750);
        if (const reliquary = me.creatureNearby(reliquaryOfSouls, 200))
            me.signal(reliquary, essenceAngerDied);
    }

    /// Taunted: Seethe (its emote).
    private void spellHit(ref CreatureContext me, uint spell)
    {
        import std.algorithm.searching : canFind;

        // Taunt, Growl, Challenging Shout and Roar, Righteous Defense's taunt, Mocking Blow's ranks
        static immutable uint[] taunts = [355, 6795, 1161, 5209, 31_790, 694, 7400, 7402, 20_559, 20_560, 25_266];
        if (taunts.canFind(spell))
        {
            me.castSelf(41_364, triggered: true);
            me.sayText(21_878);
        }
    }
}

@creature("npc_enslaved_soul")
struct EnslavedSoul
{
    // own timers: two seconds still, then at a random player near.
    enum Step : ubyte { wake }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.castSelf(41_535, triggered: true); // Enslaved Soul Passive
        steps.after(Step.wake, 2.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        me.reactState(Reaction.aggressive);
        EntityRef[40] near;
        if (const n = cast(uint) me.playersNear(100, near[]))
            me.attack(near[me.random(n)]);
        me.zoneCombat();
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.castSelf(41_542, triggered: true); // Soul Release
        if (const reliquary = me.creatureNearby(reliquaryOfSouls, 200))
            me.signal(reliquary, soulReleased);
    }
}

enum Tag shadeBegin = tag!"blacktemple.shade_begin"; /// Akama channels: the generators begin
enum Tag shadeEngaged = tag!"blacktemple.shade_engaged"; /// the Shade at Akama: the generators stop, sorcerers gone
enum Tag shadeEnded = tag!"blacktemple.shade_ended"; /// won or lost: the generators stop, their summons gone
enum Tag shadeArrived = tag!"blacktemple.shade_arrived"; /// the Shade reached Akama (to Akama)
enum Tag shadeDied = tag!"blacktemple.shade_died"; /// the Shade died (to Akama)
enum Tag shadeFailed = tag!"blacktemple.shade_failed"; /// Akama fell (to the Shade): back as it was
enum Tag brokenKneel = tag!"blacktemple.broken_kneel"; /// a Broken kneels to Akama
enum Tag brokenHail = tag!"blacktemple.broken_hail"; /// a Broken hails Akama, his

/// Akama at the Shade of Akama: asked, to his place, his channel at the Shade; the fight with it; his people freed.
@creature("npc_akama_shade")
struct AkamaShade
{
    enum Phase : ubyte { idle, walking, channel, combat, epilogue, done, failed }
    private enum wipeResets = false; // (his phase outlasts his fights with the Shade's comers)
    Phases!(Phase, noMoves!Phase, wipeResets) phase;
    static immutable Ability[] abilities = [
        { label: "destructivePoison", spell: 40_874, aim: Aim.victim, first: span(15_000), every: span(15_000),
          phases: inPhases(Phase.combat) },
        { label: "chainLightning", spell: 39_945, aim: Aim.victim, first: span(10_000), every: span(10_000),
          phases: inPhases(Phase.combat) },
    ];
    Abilities!abilities casts;
    // own timers: 3.5 seconds at his place before his channel; his walk to his people half a second after his fight
    // ends; the epilogue's lines (CMaNGOS-tbc's dialogue); five minutes after a loss before he answers again.
    enum Step : ubyte { channel, walkOut, free1, free2, free3, brokenFree1, brokenFree2, again }
    Schedule!Step steps;
    bool lowHealthSaid, retrieving;
    EntityRef[14] broken;

    private static immutable Location place = Location(517.4877, 400.7993, 112.7837);
    private static immutable Location outro = Location(469.597443, 402.264404, 118.537);
    /// The Broken: where each comes from, and where it goes.
    private static immutable float[2][14] brokenFrom = [[501.5699, 337.8271], [499.0937, 337.9894],
        [496.8722, 338.0152], [532.5723, 344.6454], [532.5565, 346.8792], [532.5491, 348.6840], [521.8465, 393.1343],
        [521.9014, 395.6381], [522.2610, 397.7423], [522.2963, 402.3578], [521.9184, 404.6848], [522.4290, 406.5160],
        [495.9472, 463.3625], [498.3421, 463.8384]];
    private static immutable float[2][14] brokenTo = [[476.2499, 369.0865], [473.3224, 368.4310],
        [479.1774, 369.7420], [491.9286, 383.0433], [490.0695, 380.6888], [493.1895, 385.7655], [488.3535, 395.3652],
        [487.5005, 392.4891], [488.5529, 398.3586], [491.8618, 403.2035], [491.7784, 400.2046], [491.9451, 406.2023],
        [479.1884, 434.8635], [478.1014, 433.3450]];

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.deathPrevention(on: true);
        Reset nothing;
        on(me, nothing);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        lowHealthSaid = false;
        me.combatMovement(on: false);
        me.setFaction(0);
        if (phase == Phase.epilogue) // (out of his fight: on to his people, as his evade is over)
        {
            steps.after(Step.walkOut, 500.msecs);
            return;
        }
        if (phase == Phase.done)
            return;
        if (phase != Phase.failed)
            phase.go(this, me, Phase.idle);
        me.npcFlags(phase == Phase.idle ? 1 : 0); // UNIT_NPC_FLAG_GOSSIP
        if (!me.hasAura(me.self, 34_189))
            me.castSelf(34_189, triggered: true); // Stealth
    }

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        me.consume();
        GossipMenu menu;
        if (phase == Phase.idle && me.askDungeon(shadeOfAkama) != EncounterState.done)
            menu.add(GossipIcon.chat, "I'm ready, Akama.", 1); // (broadcast_text 21522)
        me.sendGossip(e.player, 10_866, menu);
    }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        me.consume();
        me.closeGossip(e.player);
        if (e.action != 1 || phase != Phase.idle)
            return;
        me.removeAura(me.self, 34_189);
        me.npcFlags(0);
        phase.go(this, me, Phase.walking);
        me.moveNow(place, 1, run: false);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == 1 && phase == Phase.walking)
        {
            phase.go(this, me, Phase.channel);
            steps.after(Step.channel, 3500.msecs);
        }
        else if (e.point == 2 && phase == Phase.epilogue && !retrieving)
        {
            // Akama Soul Retrieve at the Shade's trigger, which channels Akama Soul Expel back (2.4.3's force cast)
            retrieving = true;
            const shade = me.creatureNearby(shadeTrigger, 100);
            if (shade)
            {
                me.face(shade);
                me.castSpell(40_902, shade);
                me.castAs(shade, 40_927, me.self, triggered: true);
            }
            steps.after(Step.free1, 15_500.msecs);
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.channel: // Akama Soul Channel (he still), his faction for the fight, the channelers open to blows
            const shade = me.creatureNearby(shadeOfAkama, 150);
            if (!shade)
                break;
            me.setFaction(1868);
            me.castSpell(40_447, shade);
            EntityRef[8] found;
            foreach (channeler; found[0 .. me.creaturesNearby(ashChanneler, 150, found[])])
                me.unitFlagsOf(channeler, UnitFlag.uninteractible, set: false);
            tellGenerators(me, shadeBegin);
            break;
        case Step.walkOut:
            if (!retrieving)
                me.moveNow(outro, 2, run: false);
            break;
        case Step.free1:
            me.sayText(21_342);
            foreach (i, ref one; broken)
            {
                one = me.summon(ashBroken, Location(brokenFrom[i][0], brokenFrom[i][1], 112.8673), 600_000);
                if (one)
                    me.moveCreature(one, Location(brokenTo[i][0], brokenTo[i][1], 112.7838), 1);
            }
            steps.after(Step.free2, 10.seconds);
            break;
        case Step.free2:
            me.sayText(21_343);
            steps.after(Step.free3, 10.seconds);
            break;
        case Step.free3:
            me.sayText(21_344);
            steps.after(Step.brokenFree1, 15.seconds);
            break;
        case Step.brokenFree1: // the nearest Broken hails him, and all kneel
            if (const first = me.creatureNearby(ashBroken, 35))
                me.sayAs(first, 21_350);
            foreach (one; broken)
                if (one)
                    me.signal(one, brokenKneel);
            steps.after(Step.brokenFree2, 5.seconds);
            break;
        case Step.brokenFree2:
            foreach (one; broken)
                if (one)
                    me.signal(one, brokenHail);
            phase.go(this, me, Phase.done);
            break;
        case Step.again:
            phase.go(this, me, Phase.idle);
            me.npcFlags(1);
            me.signalDungeon(shadeReady);
            break;
        }
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == shadeArrived && phase == Phase.channel)
        {
            phase.go(this, me, Phase.combat);
            me.interrupt(); // (his channel's stun and its aura on the Shade are lasting auras here: gone with it)
            me.removeAura(me.self, 40_447);
            me.removeAura(e.from, 40_447);
            me.reactState(Reaction.aggressive);
            me.combatMovement(on: true);
            me.attack(e.from);
            me.castSpell(40_607, e.from, triggered: true); // Fixate (its eyes on him: done in the Shade's script)
            casts.reset!"destructivePoison"(15_000);
            casts.reset!"chainLightning"(10_000);
            tellGenerators(me, shadeEngaged);
        }
        else if (e.id == shadeDied && (phase == Phase.combat || phase == Phase.channel))
        {
            phase.go(this, me, Phase.epilogue);
            steps.clear();
            tellGenerators(me, shadeEnded);
            me.interrupt();
            me.combatMovement(on: false);
            me.setFaction(0);
            me.moveNow(outro, 2, run: false);
        }
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (phase == Phase.combat && !lowHealthSaid && e.crossed(15))
        {
            lowHealthSaid = true;
            me.sayText(21_784);
        }
        if (e.after > 0 || (phase != Phase.channel && phase != Phase.combat))
            return;
        // Fallen: the fight lost, all back as it was.
        me.sayText(21_785);
        phase.go(this, me, Phase.failed);
        steps.clear();
        tellGenerators(me, shadeEnded);
        if (const shade = me.creatureNearby(shadeOfAkama, 150))
            me.signal(shade, shadeFailed);
        me.interrupt();
        me.setHealthPercent(100);
        me.evade();
        steps.after(Step.again, 300.seconds);
    }

    private void tellGenerators(ref CreatureContext me, Tag what)
    {
        EntityRef[4] found;
        foreach (generator; found[0 .. me.creaturesNearby(creatureGenerator, 150, found[])])
            me.signal(generator, what);
    }
}

/// The Shade of Akama: held while channelled at; Akama's channel come, it goes to him once its channelers and the
/// sorcerers at it are dead, and fights him alone; its death his.
@creature("boss_shade_of_akama")
struct ShadeOfAkama
{
    // own timers: once Akama's channel reaches it, a look each second for those who hold it.
    enum Step : ubyte { held }
    Schedule!Step steps;
    bool free;

    private static immutable Location atAkama = Location(512.4877, 400.8283, 112.7837);

    void on(ref CreatureContext me, const ref Spawned e)
    {
        Reset nothing;
        on(me, nothing);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        free = false;
        steps.clear();
        me.combatMovement(on: false);
        me.reactState(Reaction.passive);
        me.unitFlags(UnitFlag.uninteractible);
        me.emoteState(64); // EMOTE_STATE_STUN
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell == 40_447 && !free) // Akama Soul Channel
            steps.after(Step.held, 1.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        // Held while a channeler lives, or a sorcerer at its place. (2.4.3's Shade Soul Channel is no channel here:
        // its aura outlives its caster, so its holders are counted.)
        EntityRef[8] found;
        if (me.creaturesNearby(ashChanneler, 80, found[]) || me.creaturesNearby(ashSorcerer, 25, found[]))
        {
            steps.after(Step.held, 1.seconds);
            return;
        }
        free = true;
        while (me.hasAura(me.self, 40_401) && me.removeAura(me.self, 40_401) == ActionResult.ok) {}
        while (me.hasAura(me.self, 40_520) && me.removeAura(me.self, 40_520) == ActionResult.ok) {} // (their slows)
        me.unitFlags(UnitFlag.uninteractible, set: false);
        me.emoteState(0);
        me.moveNow(atAkama, 1, run: true);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        const akama = me.creatureNearby(akamaShade, 60);
        if (e.point != 1 || !free || !akama)
            return;
        me.reactState(Reaction.aggressive);
        me.combatMovement(on: true);
        me.attack(akama);
        me.castSelf(41_602, triggered: true); // Threat: Akama's on it
        me.fixate(akama); // (Fixate, Akama's on it: its eyes on him)
        me.signal(akama, shadeArrived);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.summon(shadeTrigger, me.location, 600_000); // (Summon Shade of Akama Trigger, 40955)
        if (const akama = me.creatureNearby(akamaShade, 150))
            me.signal(akama, shadeDied);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != shadeFailed)
            return;
        if (me.inCombat)
            return me.evade();
        me.sendHome();
        Reset nothing;
        on(me, nothing);
    }
}

/// An Ashtongue Channeler: five seconds after it comes, Shade Soul Channel at the Shade; open to blows only once
/// Akama channels.
@creature("mob_ashtongue_channeler")
struct AshtongueChanneler
{
    // own timers: its channel five seconds after it comes, again each second until it takes.
    enum Step : ubyte { channel }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.unitFlags(UnitFlag.uninteractible);
        steps.after(Step.channel, 5.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        const shade = me.creatureNearby(shadeOfAkama, 80);
        if (!shade || me.castSpell(40_401, shade) != ActionResult.ok)
            steps.after(Step.channel, 1.seconds);
    }
}

/// An Ashtongue Sorcerer: it does not fight (its generator sends it to channel at the Shade).
@creature("mob_ashtongue_sorcerer")
struct AshtongueSorcerer
{
    void on(ref CreatureContext me, const ref Spawned e) { me.reactState(Reaction.passive); }
}

/// A Creature Generator of the Shade's hall: once Akama channels, Ashtongue Sorcerers (the south one) or Defenders
/// (the north one), and waves of three.
@creature("npc_creature_generator")
struct CreatureGenerator
{
    // own timers: its summoning spells' cooldowns (Summon Ashtongue Sorcerer 25 seconds, Summon Ashtongue Defender
    // 30, Ashtongue Wave B 45), the first three seconds after Akama's channel.
    enum Step : ubyte { sorcerer, defender, wave }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e) { me.reactState(Reaction.passive); }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == shadeBegin)
        {
            steps.clear();
            steps.after(me.location.y > 400 ? Step.defender : Step.sorcerer, 3.seconds);
            steps.after(Step.wave, 3500.msecs);
        }
        else if (e.id == shadeEngaged || e.id == shadeEnded)
        {
            steps.clear();
            static immutable uint[5] all = [ashSorcerer, ashDefender, ashElementalist, ashRogue, ashSpiritbinder];
            foreach (entry; e.id == shadeEngaged ? all[0 .. 1] : all[])
            {
                EntityRef[40] found;
                foreach (one; found[0 .. me.creaturesNearby(entry, 150, found[])])
                    me.despawn(one);
            }
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        const at = me.location;
        final switch (step)
        {
        case Step.sorcerer: // to 20 yards of the Shade, on the way from here
            Location shadeAt;
            const sorcerer = me.summon(ashSorcerer, at);
            const shade = me.creatureNearby(shadeOfAkama, 150);
            if (sorcerer && shade && me.locationOf(shade, shadeAt))
                me.moveCreature(sorcerer, toward(shadeAt, at, 20), 1, run: true);
            steps.after(Step.sorcerer, 25.seconds);
            break;
        case Step.defender: // to Akama, then at him
            Location akamaAt;
            const defender = me.summon(ashDefender, at);
            const akama = me.creatureNearby(akamaShade, 150);
            if (defender && akama && me.locationOf(akama, akamaAt))
                me.moveCreature(defender, toward(akamaAt, at, 3), 2, run: true);
            steps.after(Step.defender, 30.seconds);
            break;
        case Step.wave: // an Elementalist, a Rogue, a Spiritbinder, at Akama
            const akama = me.creatureNearby(akamaShade, 150);
            static immutable uint[3] wave = [ashElementalist, ashRogue, ashSpiritbinder];
            foreach (i, entry; wave)
                me.summon(entry, Location(at.x + 2.0f * (cast(int) i - 1), at.y, at.z), 0, akama);
            steps.after(Step.wave, 45.seconds);
            break;
        }
    }

    void on(ref CreatureContext me, const ref SummonedArrived e)
    {
        if (e.point == 1)
        {
            if (const shade = me.creatureNearby(shadeOfAkama, 150))
                me.castAs(e.summoned, 40_401, shade); // Shade Soul Channel
        }
        else if (e.point == 2)
        {
            if (const akama = me.creatureNearby(akamaShade, 150))
                me.attack(e.summoned, akama);
        }
    }

    /// `yards` from `from` toward `to`.
    private static Location toward(Location from, Location to, float yards)
    {
        import std.math : sqrt;

        const dx = to.x - from.x, dy = to.y - from.y;
        const d = sqrt(dx * dx + dy * dy);
        return d < 0.1f ? from : Location(from.x + dx / d * yards, from.y + dy / d * yards, from.z);
    }
}

/// An Ashtongue Broken freed by Akama: it kneels to him, then hails him, his.
@creature("npc_ashtongue_broken")
struct AshtongueBroken
{
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == brokenKneel)
        {
            if (const akama = me.creatureNearby(akamaShade, 80))
                me.face(akama);
            me.standState(StandState.kneel);
        }
        else if (e.id == brokenHail)
        {
            me.sayText(21_348);
            me.setFaction(1820);
        }
    }
}

enum : uint
{
    gathios = 22_949, zerevor = 22_950, malande = 22_951, veras = 22_952, illidariCouncil = 23_426,
    councilVoice = 23_499,
}

enum Tag councilBegin = tag!"blacktemple.council_begin"; /// a member fights: the council's fight begins
enum Tag councilReset = tag!"blacktemple.council_reset"; /// a member home: all of the council back
enum Tag councilEnd = tag!"blacktemple.council_end"; /// the council's health gone: all four die

/// The council's members.
private static immutable uint[4] councilMembers = [gathios, veras, malande, zerevor];

/// The Illidari Council: the four members' one health. Each blow at a member is Shared Rule's to it, each heal the
/// other Shared Rule's; every 2.5 seconds Empyreal Equivalency gives each member a quarter of its health; at the
/// start Empyreal Balance a quarter of its most. Its death the four members'.
@creature("mob_illidari_council")
struct IllidariCouncil
{
    // own timers: Empyreal Equivalency every 2.5 seconds, the first 2-3 seconds into the fight.
    enum Step : ubyte { balance }
    Schedule!Step steps;
    bool begun, ended;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
    }

    void on(ref CreatureContext me, Step step)
    {
        me.castSelf(41_333, triggered: true); // Empyreal Equivalency
        steps.after(Step.balance, 2500.msecs);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == councilBegin && !begun)
        {
            begun = true;
            me.castSelf(41_499, triggered: true); // Empyreal Balance
            steps.after(Step.balance, (2000 + me.random(1001)).msecs);
            if (const voice = me.creatureNearby(councilVoice, 100))
                me.signal(voice, councilBegin);
        }
        else if (e.id == councilReset && begun && !ended)
        {
            begun = false;
            steps.clear();
            me.setHealthPercent(100);
            if (const voice = me.creatureNearby(councilVoice, 100))
                me.signal(voice, councilReset);
        }
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        ended = true;
        steps.clear();
        foreach (entry; councilMembers)
            if (const member = me.creatureNearby(entry, 100))
                me.signal(member, councilEnd);
        if (const voice = me.creatureNearby(councilVoice, 100))
            me.signal(voice, councilReset);
    }
}

/// The council's voice: one of the four's words as the fight begins; at fifteen minutes Berserk on all four, and
/// their words in turn.
@creature("mob_blood_elf_council_voice_trigger")
struct CouncilVoice
{
    // own timers: Berserk fifteen minutes into the fight; CMaNGOS-tbc's dialogue after it (2, 6, 5 seconds).
    enum Step : ubyte { berserk, veras, malande, zerevor }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == councilBegin)
        {
            // (each member's line by broadcast_text's runs: 21734 Gathios, 21698 Veras, 21711 Malande, 21724
            // Zerevor; CMaNGOS-tbc has Gathios's and Veras's swapped)
            static immutable uint[4] aggro = [21_734, 21_698, 21_711, 21_724];
            const which = me.random(4);
            if (const member = me.creatureNearby(councilMembers[which], 100))
                me.sayAs(member, aggro[which]);
            steps.clear();
            steps.after(Step.berserk, 900.seconds);
        }
        else if (e.id == councilReset)
            steps.clear();
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.berserk:
            foreach (entry; councilMembers)
                if (const member = me.creatureNearby(entry, 100))
                    me.castAs(member, 45_078, member, triggered: true);
            say(me, gathios, 21_960);
            steps.after(Step.veras, 2.seconds);
            break;
        case Step.veras:
            say(me, veras, 21_704);
            steps.after(Step.malande, 6.seconds);
            break;
        case Step.malande:
            say(me, malande, 21_717);
            steps.after(Step.zerevor, 5.seconds);
            break;
        case Step.zerevor:
            say(me, zerevor, 21_732); // (Zerevor's last line of his run; CMaNGOS-tbc's text is sound only)
            break;
        }
    }

    private void say(ref CreatureContext me, uint entry, uint text)
    {
        if (const member = me.creatureNearby(entry, 100))
            me.sayAs(member, text);
    }
}

/// What the four members share: each blow and heal goes to the council (Shared Rule), they do not die of blows; all
/// fight together; home, all go back; the council's death theirs (2.4.3 has not Quiet Suicide: they die); its hall's
/// leash (gone from it below x 620); their words at a kill and at death.
mixin template CouncilMember()
{
    // own timers: its hall's leash, looked at each second (and its own, `Own`).
    Schedule!Own own;
    bool homeSent;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.deathPrevention(on: true);
        static if (__traits(hasMember, typeof(this), "spawned"))
            spawned(me);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        own.clear();
        static if (__traits(hasMember, typeof(this), "reset"))
            reset(me);
        if (homeSent)
            return;
        homeSent = true;
        if (const council = me.creatureNearby(illidariCouncil, 100))
            me.signal(council, councilReset);
        foreach (entry; councilMembers)
            if (entry != me.self.entry)
                if (const member = me.creatureNearby(entry, 100))
                    me.signal(member, councilReset);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        homeSent = false;
        me.zoneCombat();
        if (const council = me.creatureNearby(illidariCouncil, 100))
            me.signal(council, councilBegin);
        foreach (entry; councilMembers)
            if (entry != me.self.entry)
                if (const member = me.creatureNearby(entry, 100))
                    me.signal(member, councilBegin);
        own.after(Own.leash, 1.seconds);
        static if (__traits(hasMember, typeof(this), "entered"))
            entered(me);
    }

    void on(ref CreatureContext me, Own step)
    {
        if (step == Own.leash)
        {
            if (me.location.x < 620)
                return me.evade();
            own.after(Own.leash, 1.seconds);
        }
        else
            ownStep(me, step);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == councilBegin && !me.inCombat)
            me.zoneCombat();
        else if (e.id == councilReset && me.inCombat)
        {
            homeSent = true;
            me.evade();
        }
        else if (e.id == councilEnd)
        {
            me.deathPrevention(on: false);
            me.die();
        }
    }

    /// A blow: the council's as well (Shared Rule).
    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (e.amount)
            if (const council = me.creatureNearby(illidariCouncil, 100))
                me.castCustom(me.self, 41_342, council, [cast(int) e.amount, 0, 0]);
    }

    /// A heal: the council's as well (Shared Rule).
    void on(ref CreatureContext me, const ref CreatureHealed e)
    {
        if (e.amount)
            if (const council = me.creatureNearby(illidariCouncil, 100))
                me.castCustom(me.self, 41_343, council, [cast(int) e.amount, 0, 0]);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(slayLine);
    }

    void on(ref CreatureContext me, const ref Died e) { me.sayText(deathLine); }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        static if (__traits(hasMember, typeof(this), "castFinished"))
            castFinished(me, e.spell);
    }
}

@creature("boss_gathios_the_shatterer")
struct GathiosTheShatterer
{
    enum slayLine = 21_735, deathLine = 21_737;
    enum Own : ubyte { leash, seal, judgement, aura, blessing, hammer }
    mixin CouncilMember;
    static immutable Ability[] abilities = [
        { label: "consecration", spell: 41_541, aim: Aim.self, first: span(10_000), every: span(30_000, 35_000) },
    ];
    Abilities!abilities casts;
    bool commandNext, chromaticNext;

    private void reset(ref CreatureContext me)
    {
        commandNext = me.random(2) == 0; // (the first seal and aura at random)
        chromaticNext = me.random(2) == 0;
    }

    // own timers: a seal at once, Judgement 12-18 seconds after it, the next seal 2-7 after that (each the other
    // seal); an aura 5-6 seconds in, then every 30 (each the other); a blessing on another member every 30-38;
    // Hammer of Justice at a player beyond his reach every 20 seconds, the first at 10.
    private void entered(ref CreatureContext me)
    {
        own.after(Own.seal, 0.msecs);
        own.after(Own.aura, (5000 + me.random(1001)).msecs);
        own.after(Own.blessing, (19_000 + me.random(7001)).msecs);
        own.after(Own.hammer, 10.seconds);
    }

    private void ownStep(ref CreatureContext me, Own step)
    {
        final switch (step)
        {
        case Own.leash: break;
        case Own.seal:
            me.castSelf(commandNext ? 41_469 : 41_459); // Seal of Command, Seal of Blood
            commandNext = !commandNext;
            own.after(Own.judgement, (12_000 + me.random(6001)).msecs);
            break;
        case Own.judgement:
            if (me.victim)
                me.castSpell(41_467, me.victim); // Judgement (its seal's, in its script)
            own.after(Own.seal, (2000 + me.random(5001)).msecs);
            break;
        case Own.aura:
            me.castSelf(chromaticNext ? 41_453 : 41_452); // Chromatic Resistance Aura, Devotion Aura
            chromaticNext = !chromaticNext;
            own.after(Own.aura, 30.seconds);
            break;
        case Own.blessing: // on Zerevor, Malande, or Veras unless he has vanished
            EntityRef[3] others;
            uint n;
            foreach (entry; [zerevor, malande, veras])
                if (const member = me.creatureNearby(entry, 100))
                    if (entry != veras || !me.hasAura(member, 41_476))
                        others[n++] = member;
            if (n)
                me.castSpell(me.random(2) ? 41_451 : 41_450, others[me.random(n)]);
            own.after(Own.blessing, (30_000 + me.random(8001)).msecs);
            break;
        case Own.hammer:
            const target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notInMelee);
            const thrown = target && me.castSpell(41_468, target) == ActionResult.ok;
            own.after(Own.hammer, thrown ? 20.seconds : 1.seconds);
            break;
        }
    }
}

@creature("boss_high_nethermancer_zerevor")
struct HighNethermancerZerevor
{
    enum slayLine = 21_725, deathLine = 21_729;
    enum Own : ubyte { leash }
    mixin CouncilMember;
    static immutable Ability[] abilities = [
        { label: "arcaneBolt", spell: 41_483, aim: Aim.victim, first: span(3000), every: span(3000) },
        { label: "dampenMagic", spell: 41_478, aim: Aim.self, first: span(2000), every: span(110_000) },
        { label: "blizzard", spell: 41_482, aim: Aim.randomPlayer, first: span(10_000, 20_000),
          every: span(12_000, 24_000) },
        { label: "flamestrike", spell: 41_481, aim: Aim.randomPlayer, first: span(10_000, 20_000),
          every: span(14_000, 34_000) },
        { label: "arcaneExplosion", spell: 41_524, aim: Aim.self, first: span(13_000), every: span(5000, 15_000),
          when: enemiesWithin(10) },
    ];
    Abilities!abilities casts;

    private void spawned(ref CreatureContext me)
    {
        me.melee(on: false);
        me.rangedMode(on: true, 30);
    }

    private void ownStep(ref CreatureContext me, Own step) {}
}

@creature("boss_lady_malande")
struct LadyMalande
{
    enum slayLine = 21_712, deathLine = 21_715;
    enum Own : ubyte { leash }
    mixin CouncilMember;
    static immutable Ability[] abilities = [
        { label: "empoweredSmite", spell: 41_471, aim: Aim.victim, first: span(0), every: span(2000, 3000) },
        { label: "circleOfHealing", spell: 41_455, aim: Aim.self, first: span(20_000), every: span(20_000) },
        { label: "divineWrath", spell: 41_472, aim: Aim.randomPlayer, first: span(10_000, 18_000),
          every: span(16_000, 36_000) },
        { label: "reflectiveShield", spell: 41_475, aim: Aim.self, first: span(26_000, 32_000),
          every: span(36_000, 42_000) },
    ];
    Abilities!abilities casts;

    private void spawned(ref CreatureContext me) { me.rangedMode(on: true, 20); }

    private void ownStep(ref CreatureContext me, Own step) {}
}

@creature("boss_veras_darkshadow")
struct VerasDarkshadow
{
    enum slayLine = 21_699, deathLine = 21_703;
    enum Own : ubyte { leash }
    mixin CouncilMember;
    static immutable Ability[] abilities = [
        { label: "vanish", spell: 41_476, aim: Aim.self, first: span(10_000), every: span(55_000), say: 21_707 },
    ];
    Abilities!abilities casts;

    /// Vanish: Deadly Strike with it.
    private void castFinished(ref CreatureContext me, uint spell)
    {
        if (spell == 41_476)
            me.castSelf(41_480, triggered: true); // Deadly Strike
    }

    private void ownStep(ref CreatureContext me, Own step) {}
}

/// Empyreal Equivalency (41333): each member a quarter of the council's health.
@spell("spell_empyreal_equivalency") @spellIds(41_333)
struct EmpyrealEquivalency
{
    void on(ref SpellContext it, const ref EffectHit e) { it.setHealth(e.target, it.health(e.caster) / 4); }
}

/// Empyreal Balance (41499): each member's most health a quarter of the council's.
@spell("spell_empyreal_balance") @spellIds(41_499)
struct EmpyrealBalance
{
    void on(ref SpellContext it, const ref EffectHit e) { it.setMaxHealth(e.target, it.maxHealth(e.caster) / 4); }
}

/// Gathios's Judgement (41467): his seal's judgement at his victim (its third effect's value), the seal gone.
@spell("spell_judgement_gathios") @spellIds(41_467)
struct JudgementGathios
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        // Seal of Command: Judgement of Command (41470); Seal of Blood: Judgement of Blood (41461)
        if (it.hasAura(e.caster, 41_469))
        {
            it.removeAura(e.caster, 41_469);
            it.castSpell(e.caster, 41_470, e.target);
        }
        else if (it.hasAura(e.caster, 41_459))
        {
            it.removeAura(e.caster, 41_459);
            it.castSpell(e.caster, 41_461, e.target);
        }
    }
}

/// Veras's Vanish (41476): as it goes, he is back by his Vanish teleport (41479).
@spell("spell_veras_vanish") @spellIds(41_476)
struct VerasVanish
{
    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0)
            it.castSpell(e.target, 41_479, e.target);
    }
}

/// Deadly Strike (41480): each tick Deadly Poison at a random player near him.
@spell("spell_veras_deadly_poison") @spellIds(41_480)
struct VerasDeadlyStrike
{
    void on(ref SpellContext it, const ref AuraTicked e)
    {
        it.consume();
        EntityRef[40] players;
        if (const n = cast(uint) it.playersNear(e.target, 100, players[]))
            it.castSpell(e.target, 41_485, players[it.random(n)]);
    }
}

/// Deadly Poison (41485): as it runs out, Envenom at its player from Veras, who forgets all he hated.
@spell("spell_veras_deadly_poison_tick") @spellIds(41_485)
struct VerasDeadlyPoisonTick
{
    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect != 0 || !e.expired || !e.caster)
            return;
        it.castSpell(e.caster, 41_487, e.target);
        EntityRef[40] players;
        foreach (player; players[0 .. it.playersNear(e.caster, 100, players[])])
            it.modifyThreat(e.caster, player, -100);
    }
}
