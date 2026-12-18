/// The Botanica (map 553): High Botanist Freywinn, Thorngrin the Tender, Laj and Warp Splinter.
///
/// Facts from CMaNGOS-tbc's `boss_high_botanist_freywinn`, `boss_thorngrin`, `boss_laj` and `boss_warp_splinter`
/// (their timers and lines), the world DB (their spell lists' timers, the places of Sacrifice, Teleport Self, the thorn
/// summons and the saplings: `spell_target_position`) and 2.4.3's Spell.dbc (each spell cast below is there).
/// - Freywinn: a seedling about every five seconds (one of four: White, Green, Blue, Red); Tree Form from 30 seconds,
/// then every 75: his words, three Frayer Protectors and Tranquility; the three dead, his Tree Form ends. His seedlings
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
/// The entrance groups walk to their posts when players reach the thresholds in the hall.
/// The Blue Seedling's Bind Feet (34781) and the thorn summons' Root Self (23973) are absent from 2.4.3's spells.
module dmangos.content.botanica;

import dmangos.scripting;

enum : uint
{
    freywinn = 17_975, warpSplinter = 17_977, thorngrin = 17_978, laj = 17_980, sapling = 19_949,
    frayerProtector = 19_953,
}

private enum Tag moveToPost = tag!"botanica.move_to_post";

private struct BloodwarderRoute
{
    uint spawn;
    uint lastPoint;
}

private immutable BloodwarderRoute[][5] entranceRoutes = [
    [BloodwarderRoute(5_530_006, 4), BloodwarderRoute(5_530_019, 3)],
    [BloodwarderRoute(5_530_007, 2), BloodwarderRoute(5_530_008, 2)],
    [BloodwarderRoute(5_530_009, 4), BloodwarderRoute(5_530_010, 3)],
    [BloodwarderRoute(5_530_011, 2), BloodwarderRoute(5_530_012, 2), BloodwarderRoute(5_530_036, 2)],
    [BloodwarderRoute(5_530_026, 3), BloodwarderRoute(5_530_027, 2)],
];

@instance("instance_botanica")
struct Botanica
{
    enum Step : ubyte { watchEntrance }
    Schedule!Step steps;
    bool[entranceRoutes.length] groupMoved;

    void on(ref InstanceContext copy, const ref PlayerEntered e)
    {
        if (!steps.pending(Step.watchEntrance))
            steps.every(Step.watchEntrance, 1.seconds);
    }

    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        foreach (group, ref routes; entranceRoutes)
            if (groupMoved[group])
                sendToPost(copy, e.creature, routes);
    }

    void on(ref InstanceContext copy, Step step)
    {
        EntityRef[5] players;
        const present = copy.players(players[]);
        if (!present)
        {
            steps.cancel(step);
            return;
        }
        foreach (player; players[0 .. present])
        {
            Location at;
            if (!copy.locationOf(player, at))
                continue;
            const bool[entranceRoutes.length] reached = [at.y > 87.147f, at.y > 142.86f,
                at.y > 219.038f, at.x > -8.046f && at.y > 288.013f, at.x < -157.257f && at.y < 498.22f];
            foreach (group, passed; reached)
                if (passed && !groupMoved[group])
                {
                    groupMoved[group] = true;
                    EntityRef[40] guards;
                    foreach (guard; guards[0 .. copy.creaturesNear(at, 17_993, 150, guards[])])
                        sendToPost(copy, guard, entranceRoutes[group]);
                    foreach (steward; guards[0 .. copy.creaturesNear(at, 18_404, 150, guards[])])
                        sendToPost(copy, steward, entranceRoutes[group]);
                    copy.checkpoint();
                }
        }
    }

    private void sendToPost(ref InstanceContext copy, EntityRef creature, const(BloodwarderRoute)[] routes)
    {
        const spawn = cast(uint)(creature.guid & 0xFF_FFFF);
        foreach (ref route; routes)
            if (spawn == route.spawn)
                copy.signal(creature, moveToPost, route.lastPoint);
    }
}

@creature("npc_botanica_bloodwarder") @keepsDatabaseAi
struct BotanicaBloodwarder
{
    uint lastPoint;

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != moveToPost || lastPoint)
            return;
        lastPoint = cast(uint) e.value;
        me.walkPath();
    }

    void on(ref CreatureContext me, const ref WaypointReached e)
    {
        if (e.point == lastPoint)
            me.pausePathOf(me.self, paused: true);
    }
}

// High Botanist Freywinn --------------------------------------------------------------------------------------------

@creature("boss_high_botanist_freywinn")
struct Freywinn
{
    static immutable Ability[] abilities = [
        { label: "treeForm", spell: 34_551, aim: Aim.self, first: span(30_000), every: span(75_000) },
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
        me.sayText(19_944); // "What are you doing?  These specimens are very delicate!"
        steps.after(Step.seedling, 5.seconds);
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell != 34_551)
            return;
        me.sayText(me.random(2) ? 19_948 : 19_947); // "Nature bends to my will....", "Endorel anuminor!"
        me.castSelf(34_557, triggered: true); // Summon Frayer Protector (three)
        tree = true;
        frayersUp = false;
        steps.cancel(Step.seedling);
        steps.after(Step.tranquility, 1.seconds);
        steps.after(Step.frayers, 1.seconds);
    }

    void on(ref CreatureContext me, const ref AuraRemoved e)
    {
        if (e.spell != 34_551 || !tree)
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
            static immutable uint[4] seedlings = [34_759, 34_761, 34_762, 34_763];
            const ok = !me.casting && me.castSelf(seedlings[me.random(4)]) == ActionResult.ok;
            steps.after(Step.seedling, ok ? 5.seconds : 1.seconds);
            break;
        case Step.tranquility:
            if (me.castSelf(34_550) != ActionResult.ok) // Tranquility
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
                me.removeAura(me.self, 34_551);
                break;
            }
            steps.after(Step.frayers, 1.seconds);
            break;
        }
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer) // "Your life cycle is now concluded.", "You will feed the worms."
            me.sayText(me.random(2) ? 19_946 : 19_945);
    }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(19_949); } // "The specimens... must be preserved."
}

// Thorngrin the Tender ----------------------------------------------------------------------------------------------

@creature("boss_thorngrin")
struct Thorngrin
{
    static immutable Ability[] abilities = [
        { label: "hellfire", spell: 34_659, heroicSpell: 39_131, aim: Aim.self, first: span(4500, 12_500),
          every: span(16_000, 24_000) },
        { label: "sacrifice", spell: 34_661, aim: Aim.randomPlayerNotVictim, first: span(7000, 12_000),
          every: span(22_000, 34_000), say: 20_015 }, // "Your life will be mine!"
        { label: "enrage", spell: 34_670, aim: Aim.self, first: span(15_000, 30_000), every: span(22_000, 40_000) },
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

    void on(ref CreatureContext me, Arrived!"greeting" e) { me.sayText(16_961); } // "Welcome my brothers! ..."

    // "What aggravation is this? ..."
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(20_012);
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 34_659 || e.spell == 39_131) // "I'll incinerate you!", "Scream while you burn!"
            me.sayText(me.random(2) ? 20_018 : 20_017);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!half && e.crossed(50))
        {
            half = true;
            me.sayText(20_016); // "I revel in your pain!"
        }
        if (!fifth && e.crossed(20))
        {
            fifth = true;
            me.sayText(20_013); // "You seek a prize, eh? How about death?"
        }
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(20_014); // "I hate to say I told you so..."
    }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(20_019); } // "You won't... get far."
}

// Laj ---------------------------------------------------------------------------------------------------------------

@creature("boss_laj")
struct Laj
{
    static immutable Ability[] abilities = [
        { label: "allergicReaction", spell: 34_697, aim: Aim.victim, first: span(8500, 30_000),
          every: span(21_000, 32_000) },
        { label: "teleportSelf", spell: 34_673, aim: Aim.self, first: span(17_000, 26_000),
            every: span(25_000, 33_000) },
        { label: "thrash", spell: 3391, aim: Aim.self, first: span(3600, 5000), every: span(10_000, 24_000) },
    ];
    Abilities!abilities casts;
    // own timers: his colour every 25-40 seconds (from 30); his thorns four seconds after he teleports home.
    enum Step : ubyte { colour, thorns }
    Schedule!Step steps;
    uint immune; // the school mask of his colour

    /// His colours: model and the school he is immune to (arcane, fire, frost, nature, shadow).
    private static immutable uint[2][5] colours = [[14_213, 1 << 6], [13_110, 1 << 2], [14_112, 1 << 4],
        [14_214, 1 << 3], [13_109, 1 << 5]];
    private enum uint ownModel = 13_109;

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
        if (e.spell != 34_673)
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
            me.castSelf(me.random(2) ? 34_682 : 34_681, triggered: true);
            me.castSelf(me.random(2) ? 34_685 : 34_684, triggered: true);
            me.sayText(10_755); // "%s emits a strange noise."
            me.combatMovement(on: true);
            me.melee(on: true);
            break;
        }
    }

    private void despawnThorns(ref CreatureContext me)
    {
        static immutable uint[2] thorns = [19_919, 19_920]; // Thorn Lasher, Thorn Flayer
        EntityRef[8] found;
        foreach (entry; thorns)
            foreach (one; found[0 .. me.creaturesNearby(entry, 100, found[])])
                me.despawn(one);
    }
}

/// Allergic Reaction's spread (34700): to other players only, who do not have it yet.
@spell("spell_allergic_reaction") @spellIds(34_700)
struct AllergicReaction
{
    void on(ref SpellContext s, const ref TargetChecked e)
    {
        if (!e.target.isPlayer || e.target == e.caster || s.hasAura(e.target, 34_700))
            s.exclude();
    }
}

// Warp Splinter -----------------------------------------------------------------------------------------------------

@creature("boss_warp_splinter")
struct WarpSplinter
{
    static immutable Ability[] abilities = [
        { label: "stomp", spell: 34_716, aim: Aim.self, first: span(6000, 7000), every: span(17_000, 38_000) },
        { label: "arcaneVolley", spell: 36_705, heroicSpell: 39_133, aim: Aim.self, first: span(12_000, 14_500),
          every: span(16_000, 38_000) },
        { label: "saplings", spell: 34_741, aim: Aim.self, first: span(25_000, 35_000), every: span(37_000, 55_000) },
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

    void on(ref CreatureContext me, const ref EnteredCombat e) { me.sayText(20_024); } // "Who disturbs this sanctuary?"

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell != 34_741)
            return;
        static immutable uint[6] places = [34_727, 34_731, 34_733, 34_734, 34_736, 34_739]; // a sapling at each
        foreach (spell; places)
            me.castSelf(spell, triggered: true);
        me.sayText(me.random(2) ? 20_022 : 18_376); // "Maybe this is not-- No, we fight! ...", "Children, come to me!"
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
            me.sayText(me.random(2) ? 20_026 : 20_025);
    }
    // "So... confused. Do not... belong here."
    void on(ref CreatureContext me, const ref Died e)
    {
        me.sayText(20_028);
    }
}

/// Summon Saplings (34741): its one tick, at 25 seconds, Ancestral Life (a creature's own periodic trigger, which
/// this engine pulses only for channels).
@spell("spell_summon_saplings") @spellIds(34_741)
struct SummonSaplings
{
    void on(ref SpellContext s, const ref AuraTicked e)
    {
        s.consume();
        s.castSpell(e.target, 34_742, e.target);
    }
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
        if (e.spell != 34_742) // Ancestral Life
            return;
        me.combatMovement(on: false);
        me.melee(on: false);
        me.castSelf(36_704, triggered: true); // Moonfire Visual
        me.despawn(4000);
    }
}

// Commander Sarannis ------------------------------------------------------------------------------------------------

/// Arcane Devastation (34799): Arcane Resonance off the one it hits.
@spell("spell_arcane_devastation") @spellIds(34_799)
struct ArcaneDevastation
{
    void on(ref SpellContext s, const ref SpellLanded e)
    {
        if (!e.missed)
            s.removeAura(e.target, 34_794);
    }
}
