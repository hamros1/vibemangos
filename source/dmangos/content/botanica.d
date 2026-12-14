/// The Botanica (map 553): High Botanist Freywinn, Thorngrin the Tender, Laj and Warp Splinter.
///
/// Facts from CMaNGOS-tbc's `boss_high_botanist_freywinn`, `boss_thorngrin`, `boss_laj` and `boss_warp_splinter`
/// (their timers and lines), the world DB (their spell lists' timers, the places of Sacrifice, Teleport Self, the thorn
/// summons and the saplings: `spell_target_position`) and 2.4.3's Spell.dbc (each spell cast below is there).
/// - Freywinn: a seedling about every five seconds (one of four: White, Green, Blue, Red); Tree Form from 30 seconds,
///   then every 75: his words, three Frayer Protectors and Tranquility; the three dead, his Tree Form ends. His seedlings
///   again once it ends (CMaNGOS-tbc keeps his tree list till he resets).
/// - Thorngrin: Hellfire with his words, Sacrifice at a player not his victim, Enrage; his words at 50% and 20%, and
///   as a player first comes in his sight.
/// - Laj: Allergic Reaction, Thrash, Teleport Self (home), and four seconds on a Thorn Lasher or Flayer at each of two
///   places with his emote; one of five colours every 25-40 seconds, immune to its school (the colours are serverside
///   spells 2.4.3 has not: his model and immunity set here, CMaNGOS-tbc's models). Allergic Reaction spreads to
///   players only.
/// - Warp Splinter: War Stomp, Arcane Volley, Summon Saplings: six saplings at their places and his words; his
///   Ancestral Life drains those still alive 25 seconds on (each stops, and goes four seconds after).
/// - Commander Sarannis's Arcane Devastation takes Arcane Resonance off its target.
/// (Not here: the Bloodwarder groups' walk in as players come, which names spawn groups this world has not; the Blue
/// Seedling's Bind Feet, 34781, and the thorn summons' Root Self, 23973, which 2.4.3 has not.)
module dmangos.content.botanica;

import dmangos.scripting;

enum : uint
{
    freywinn = 17975, warpSplinter = 17977, thorngrin = 17978, laj = 17980, sapling = 19949, frayerProtector = 19953,
}

// High Botanist Freywinn --------------------------------------------------------------------------------------------

@creature("boss_high_botanist_freywinn")
struct Freywinn
{
    static immutable Ability[] abilities = [
        { label: "treeForm", spell: 34551, aim: Aim.self, first: span(30_000), every: span(75_000) },
    ];
    Abilities!abilities casts;
    // own timers: a seedling of the four every five seconds out of Tree Form (CMaNGOS-tbc's 5-second cooldown on the
    // other three); Tranquility a second into Tree Form; a look each second for his Frayer Protectors.
    enum Step : ubyte { seedling, tranquility, frayers }
    Schedule!Step steps;
    bool tree;      // in Tree Form
    bool frayersUp; // his protectors came

    private void reset(ref CreatureContext me)
    {
        me.spellList(uint.max); // (his own timers instead of his template's list)
        steps.clear();
        tree = frayersUp = false;
    }
    void on(ref CreatureContext me, const ref Spawned e) { reset(me); }
    void on(ref CreatureContext me, const ref Reset e) { reset(me); }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(19944); // "What are you doing?  These specimens are very delicate!"
        steps.after(Step.seedling, 5.seconds);
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell != 34551)
            return;
        me.sayText(me.random(2) ? 19948 : 19947); // "Nature bends to my will....", "Endorel anuminor!"
        me.castSelf(34557, triggered: true); // Summon Frayer Protector (three)
        tree = true;
        frayersUp = false;
        steps.cancel(Step.seedling);
        steps.after(Step.tranquility, 1.seconds);
        steps.after(Step.frayers, 1.seconds);
    }

    void on(ref CreatureContext me, const ref AuraRemoved e)
    {
        if (e.spell != 34551 || !tree)
            return;
        tree = false;
        steps.cancel(Step.frayers);
        if (me.inCombat)
            steps.after(Step.seedling, 5.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat)
            return;
        final switch (step)
        {
        case Step.seedling: // Plant White, Green, Blue or Red Seedling
            static immutable uint[4] seedlings = [34759, 34761, 34762, 34763];
            const ok = !me.casting && me.castSelf(seedlings[me.random(4)]) == ActionResult.ok;
            steps.after(Step.seedling, ok ? 5.seconds : 1.seconds);
            break;
        case Step.tranquility:
            if (me.castSelf(34550) != ActionResult.ok) // Tranquility
                steps.after(Step.tranquility, 1.seconds);
            break;
        case Step.frayers:
            EntityRef[8] found;
            size_t alive;
            foreach (one; found[0 .. me.creaturesNearby(frayerProtector, 60, found[])])
                if (me.alive(one))
                    ++alive;
            frayersUp |= alive > 0;
            if (frayersUp && !alive) // all three dead: his Tree Form ends
            {
                me.interrupt();
                me.removeAura(me.self, 34551);
                break;
            }
            steps.after(Step.frayers, 1.seconds);
            break;
        }
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer) // "Your life cycle is now concluded.", "You will feed the worms."
            me.sayText(me.random(2) ? 19946 : 19945);
    }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(19949); } // "The specimens... must be preserved."
}

// Thorngrin the Tender ----------------------------------------------------------------------------------------------

@creature("boss_thorngrin")
struct Thorngrin
{
    static immutable Ability[] abilities = [
        { label: "hellfire", spell: 34659, heroicSpell: 39131, aim: Aim.self, first: span(4500, 12_500),
          every: span(16_000, 24_000) },
        { label: "sacrifice", spell: 34661, aim: Aim.randomPlayerNotVictim, first: span(7000, 12_000),
          every: span(22_000, 34_000), say: 20015 }, // "Your life will be mine!"
        { label: "enrage", spell: 34670, aim: Aim.self, first: span(15_000, 30_000), every: span(22_000, 40_000) },
    ];
    Abilities!abilities casts;
    static immutable Area[] areas = [around("greeting", 75, once: true)];
    Watched!areas watched;
    bool half, fifth;

    private void reset(ref CreatureContext me)
    {
        me.spellList(uint.max);
        half = fifth = false;
    }
    void on(ref CreatureContext me, const ref Spawned e) { reset(me); }
    void on(ref CreatureContext me, const ref Reset e) { reset(me); }

    void on(ref CreatureContext me, Arrived!"greeting" e) { me.sayText(16961); } // "Welcome my brothers! ..."

    void on(ref CreatureContext me, const ref EnteredCombat e) { me.sayText(20012); } // "What aggravation is this? ..."

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 34659 || e.spell == 39131) // "I'll incinerate you!", "Scream while you burn!"
            me.sayText(me.random(2) ? 20018 : 20017);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!half && e.crossed(50))
        {
            half = true;
            me.sayText(20016); // "I revel in your pain!"
        }
        if (!fifth && e.crossed(20))
        {
            fifth = true;
            me.sayText(20013); // "You seek a prize, eh? How about death?"
        }
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(20014); // "I hate to say I told you so..."
    }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(20019); } // "You won't... get far."
}

// Laj ---------------------------------------------------------------------------------------------------------------

@creature("boss_laj")
struct Laj
{
    static immutable Ability[] abilities = [
        { label: "allergicReaction", spell: 34697, aim: Aim.victim, first: span(8500, 30_000),
          every: span(21_000, 32_000) },
        { label: "teleportSelf", spell: 34673, aim: Aim.self, first: span(17_000, 26_000), every: span(25_000, 33_000) },
        { label: "thrash", spell: 3391, aim: Aim.self, first: span(3600, 5000), every: span(10_000, 24_000) },
    ];
    Abilities!abilities casts;
    // own timers: his colour every 25-40 seconds (from 30); his thorns four seconds after he teleports home.
    enum Step : ubyte { colour, thorns }
    Schedule!Step steps;
    uint immune; // the school mask of his colour

    /// His colours: model and the school he is immune to (arcane, fire, frost, nature, shadow).
    private static immutable uint[2][5] colours = [[14213, 1 << 6], [13110, 1 << 2], [14112, 1 << 4],
        [14214, 1 << 3], [13109, 1 << 5]];
    private enum uint ownModel = 13109;

    private void reset(ref CreatureContext me)
    {
        me.spellList(uint.max);
        steps.clear();
        colour(me, ownModel, 0);
        me.combatMovement(on: true);
        me.melee(on: true);
        despawnThorns(me);
    }
    void on(ref CreatureContext me, const ref Spawned e) { reset(me); }
    void on(ref CreatureContext me, const ref Reset e) { reset(me); }
    void on(ref CreatureContext me, const ref Died e) { despawnThorns(me); }

    void on(ref CreatureContext me, const ref EnteredCombat e) { steps.after(Step.colour, 30.seconds); }

    private void colour(ref CreatureContext me, uint model, uint school)
    {
        if (immune)
            me.schoolImmunity(immune, on: false);
        immune = school;
        if (school)
            me.schoolImmunity(school, on: true);
        me.display(model);
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell != 34673)
            return;
        me.combatMovement(on: false); // (home, still, till his thorns come)
        me.melee(on: false);
        steps.after(Step.thorns, 4.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat)
            return;
        final switch (step)
        {
        case Step.colour:
            const which = colours[me.random(5)];
            colour(me, which[0], which[1]);
            steps.after(Step.colour, (25_000 + me.random(15_001)).msecs);
            break;
        case Step.thorns: // a Thorn Lasher or Flayer at each place
            me.castSelf(me.random(2) ? 34682 : 34681, triggered: true);
            me.castSelf(me.random(2) ? 34685 : 34684, triggered: true);
            me.sayText(10755); // "%s emits a strange noise."
            me.combatMovement(on: true);
            me.melee(on: true);
            break;
        }
    }

    private void despawnThorns(ref CreatureContext me)
    {
        static immutable uint[2] thorns = [19919, 19920]; // Thorn Lasher, Thorn Flayer
        EntityRef[8] found;
        foreach (entry; thorns)
            foreach (one; found[0 .. me.creaturesNearby(entry, 100, found[])])
                me.despawn(one);
    }
}

/// Allergic Reaction's spread (34700): to players only (CMaNGOS-tbc's `spell_allergic_reaction`).
@spell("spell_allergic_reaction") @spellIds(34700)
struct AllergicReaction
{
    void on(ref SpellContext s, const ref TargetChecked e)
    {
        if (!e.target.isPlayer)
            s.exclude();
    }
}

// Warp Splinter -----------------------------------------------------------------------------------------------------

@creature("boss_warp_splinter")
struct WarpSplinter
{
    static immutable Ability[] abilities = [
        { label: "stomp", spell: 34716, aim: Aim.self, first: span(6000, 7000), every: span(17_000, 38_000) },
        { label: "arcaneVolley", spell: 36705, heroicSpell: 39133, aim: Aim.self, first: span(12_000, 14_500),
          every: span(16_000, 38_000) },
        { label: "saplings", spell: 34741, aim: Aim.self, first: span(25_000, 35_000), every: span(37_000, 55_000) },
    ];
    Abilities!abilities casts;

    private void reset(ref CreatureContext me)
    {
        me.spellList(uint.max);
        despawnSaplings(me);
    }
    void on(ref CreatureContext me, const ref Spawned e) { reset(me); }
    void on(ref CreatureContext me, const ref Reset e) { reset(me); }
    void on(ref CreatureContext me, const ref Evaded e) { despawnSaplings(me); }

    void on(ref CreatureContext me, const ref EnteredCombat e) { me.sayText(20024); } // "Who disturbs this sanctuary?"

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell != 34741)
            return;
        static immutable uint[6] places = [34727, 34731, 34733, 34734, 34736, 34739]; // a sapling at each
        foreach (spell; places)
            me.castSelf(spell, triggered: true);
        me.sayText(me.random(2) ? 20022 : 18376); // "Maybe this is not-- No, we fight! ...", "Children, come to me!"
    }

    private void despawnSaplings(ref CreatureContext me)
    {
        EntityRef[16] found;
        foreach (one; found[0 .. me.creaturesNearby(sapling, 100, found[])])
            me.despawn(one);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer) // "You must die! But wait: this does not-- ...", "What am I doing? Why do I..."
            me.sayText(me.random(2) ? 20026 : 20025);
    }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(20028); } // "So... confused. Do not... belong here."
}

/// Summon Saplings (34741): its one tick, at 25 seconds, Ancestral Life (a creature's own periodic trigger, which
/// this engine pulses only for channels).
@spell("spell_summon_saplings") @spellIds(34741)
struct SummonSaplings
{
    void on(ref SpellContext s, const ref AuraTicked e) { s.castSpell(e.target, 34742, e.target); }
}

/// A sapling: into the fight at once; Ancestral Life's drain stops it, and it goes four seconds on.
@creature("mob_warp_splinter_treant")
struct Sapling
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.zoneCombat();
        if (const who = me.selectTarget(Pick.nearest, PickFilter.player))
            me.attack(who);
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != 34742) // Ancestral Life
            return;
        me.combatMovement(on: false);
        me.melee(on: false);
        me.castSelf(36704, triggered: true); // Moonfire Visual
        me.despawn(4000);
    }
}

// Commander Sarannis ------------------------------------------------------------------------------------------------

/// Arcane Devastation (34799): Arcane Resonance off the one it hits.
@spell("spell_arcane_devastation") @spellIds(34799)
struct ArcaneDevastation
{
    void on(ref SpellContext s, const ref SpellLanded e)
    {
        if (!e.missed)
            s.removeAura(e.target, 34794);
    }
}
