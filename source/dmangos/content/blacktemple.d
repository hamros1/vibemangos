/// Black Temple (map 564): High Warlord Naj'entus, Supremus.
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
module dmangos.content.blacktemple;

import dmangos.scripting;

enum : uint
{
    najentus = 22887, supremus = 22898, najentusSpine = 185584,
}

enum Tag spineDropped = tag!"blacktemple.spine_dropped"; /// an Impaling Spine landed: the player's guid
enum Tag spinesCleared = tag!"blacktemple.spines_cleared"; /// Naj'entus reset: his spines gone

enum Fight : ubyte { najentus, supremus }

/// The fight of a creature of `entry`; -1 if none.
int fightOf(uint entry)
{
    switch (entry)
    {
    case najentus: return Fight.najentus;
    case supremus: return Fight.supremus;
    default: return -1;
    }
}

@instance("instance_black_temple")
struct BlackTemple
{
    EncounterState[Fight.max + 1] fights;
    @transient EntityRef[16] spines;
    @transient ubyte spineCount;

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
    }

    void on(ref InstanceContext copy, const ref CreatureEvaded e)
    {
        set(copy, fightOf(e.creature.entry), EncounterState.failed);
    }

    void on(ref InstanceContext copy, const ref CreatureDied e)
    {
        set(copy, fightOf(e.creature.entry), EncounterState.done);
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
    }
}

@creature("boss_najentus")
struct Najentus
{
    enum Phase : ubyte { normal, shielded }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "berserk", spell: 26662, aim: Aim.self, first: span(480_000), say: 20922 },
        { label: "tidalShield", spell: 39872, aim: Aim.self, first: span(60_000), every: span(60_000) },
        { label: "impalingSpine", spell: 39837, aim: Aim.randomPlayerNotVictim, first: span(20_000),
          every: span(20_000), phases: inPhases(Phase.normal) },
        { label: "needleSpine", spell: 39992, aim: Aim.self, first: span(10_000), every: span(3000),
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
        if (!me.hasAura(me.self, 19818))
            me.castSelf(19818, triggered: true); // Double Attack
        me.signalDungeon(spinesCleared);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(21085);
        if (!me.hasAura(me.self, 19818)) // (as he spawned it may not have taken)
            me.castSelf(19818, triggered: true);
        steps.after(Step.leash, 1.seconds);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(me.random(2) ? 21092 : 21091);
    }

    void on(ref CreatureContext me, const ref Died e) { me.sayText(21093); }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 39837) // Impaling Spine: his words, and the spine where it landed
        {
            me.sayText(me.random(2) ? 21089 : 21090);
            if (e.target.isPlayer)
                me.signalDungeon(spineDropped, cast(int) cast(uint) e.target.guid);
        }
        else if (e.spell == 39872) // Tidal Shield: his spines held
            phase.go(this, me, Phase.shielded);
    }

    /// A hurled spine breaks his shield.
    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != 39948 || !me.hasAura(me.self, 39872)) // Hurl Spine
            return;
        me.removeAura(me.self, 39872);
        me.castSelf(39878, triggered: true); // Tidal Burst
        static immutable uint[3] lines = [21088, 21087, 21095];
        me.sayText(lines[me.random(3)]);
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
@spell("spell_needle_spine_targeting") @spellIds(39992)
struct NeedleSpineTargeting
{
    void on(ref SpellContext it, const ref TargetChecked e)
    {
        it.keepAtMost(3);
        if (!e.target.isPlayer || it.hasAura(e.target, 39837))
            it.exclude();
    }

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.castSpell(e.caster, 39835, e.target);
    }
}

/// A Naj'entus Spine taken up: the spine itself (its use's Create Naj'entus Spine), and the impaling of the one it
/// was in over (Remove Impaling Spine).
@gameObject("go_najentus_spine")
struct NajentusSpine
{
    void on(ref GameObjectContext go, const ref ObjectUsed e)
    {
        go.castSpell(e.player, 39977, e.player, triggered: true);
    }
}

/// Remove Impaling Spine (39977): its Impaling Spine gone.
@spell("spell_remove_impaling_spine") @spellIds(39977)
struct RemoveImpalingSpine
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.removeAura(e.target, 39837);
    }
}
