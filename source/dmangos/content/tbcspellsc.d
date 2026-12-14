/**
 * 2.4.3's spell scripts of the world DB's third share (`spell_script` names from `spell_recharging_battery` to
 * `spell_whip_frenzy_horses`) that only a script can do: Outland's quest items (the Battery Recharging Blaster, the
 * Murloc Tagger, the Sparrowhawk Net, the diemetradon's tag, the Ultra Deconsolodation Zapper, the X-52 Rocket Helmet,
 * Toshley's transporter, the Shattrath flasks), its creatures' spells (burster worms under the ground and out of it, a
 * sleeper's flavour, Ring of Flame, Shadowy Disguise, Shape of the Beast, Soulbind, Storm Blink, the Dive of Tempest
 * Keep's hawks, Remote Toy, Spell Fury, Spell Absorption, Soul Scream, Whip Frenzy, the Big Bad Wolf's Little Red
 * Riding Hood), Brewfest's second mug, Teron Gorefiend's mark taken
 * off, M'uru's portals' light and his Void Sentinels' Shadow Pulse, Blade's Edge's Soaring, Hallow's End's Tricky
 * Treat, and the Midsummer Fire Festival's ribbon poles.
 *
 * Sources: what each spell is and does, 2.4.3's Spell.dbc (each id below is there); who casts it, the world DB
 * (`creature_ai_event`, `creature_spell_list`, `db_script`, `item_def`); what the spell's script does beyond its
 * record, CMaNGOS-tbc's script of that name (the behaviour reference: `netherstorm.cpp`, `terokkar_forest.cpp`,
 * `nagrand.cpp`, `bloodmyst_isle.cpp`, `shadowmoon_valley.cpp`, `blades_edge_mountains.cpp`, `item_scripts.cpp`,
 * `hallows_end.cpp`, `spell_scripts.cpp`, `boss_muru.cpp`, `boss_teron_gorefiend.cpp`, `black_templeScripts.cpp`,
 * `boss_reliquary_of_souls.cpp`, `sunwell_plateauScripts.cpp`, `karazhanScripts.cpp`, `boss_kaelthas.cpp`,
 * `shadow_labyrinth.cpp`, `midsummer_festival.cpp`).
 *
 * Done otherwise: the diemetradon's tag is refused while its aura is on the creature (CMaNGOS remembers the creature
 * hit until the aura goes: the same span); Soul Scream empties a rage user's rage as its damage strikes, not after
 * its hit (CMaNGOS's own note calls its order a workaround); Spell Absorption's charges are counted as its one tick
 * strikes (its proc of Chaotic Charge from spells, not abilities, is the engine's); Soaring takes the cannon's
 * channel off as its feather fall lands, not as the cast goes; a ribbon pole's show is chosen as its own aura ticks
 * and finds a dancer near (CMaNGOS: as its check's cast has a target). Estimates: Toshley's transporter's chance (the
 * cores': half the time, one of seven at random). Not done: the Ribbon Dance lengthened by three minutes a tick, up to
 * an hour (no script call sets an aura's time).
 */
module dmangos.content.tbcspellsc;

import dmangos.scripting;

// ---------------------------------------------------------------------------
// Outland's quest items
// ---------------------------------------------------------------------------

/**
 * Recharging Battery (34219, the Battery Recharging Blaster's, Netherstorm): only at a Phase
 * Hunter (18879) worn below 35% of its health; its drain run out with the hunter still that low, the hunter is a
 * Drained Phase Hunter (19595).
 */
@spell("spell_recharging_battery") @spellIds(34219)
struct RechargingBattery
{
    enum uint phaseHunter = 18_879, drainedPhaseHunter = 19_595;

    /// Whether `health` of `most` is below the 35% that the battery takes.
    static bool worn(uint health, uint most) pure nothrow @nogc @safe
    {
        return most && ulong(health) * 100 < ulong(most) * 35;
    }

    void on(ref SpellContext it, const ref CastChecked e)
    {
        if (!e.target || e.target.entry != phaseHunter || !worn(it.health(e.target), it.maxHealth(e.target)))
            it.refuse();
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0 && e.target.isCreature && worn(it.health(e.target), it.maxHealth(e.target)))
            it.changeEntry(e.target, drainedPhaseHunter);
    }
}

unittest
{
    assert(RechargingBattery.worn(34, 100) && !RechargingBattery.worn(35, 100) && !RechargingBattery.worn(1, 0));
}

/**
 * Tag Murloc (30877, the Murloc Tagger's, Bloodmyst Isle): on a Blacksilt Scout (17326) its
 * tagger tags it (the dummy, 30875), and it is a Tagged Blacksilt Scout (17654); the tag run out, the tagged scout is
 * gone.
 */
@spell("spell_tag_murloc") @spellIds(30877)
struct TagMurloc
{
    enum uint blacksiltScout = 17_326, taggedScout = 17_654, tagDummy = 30_875;

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 0 && e.target.entry == blacksiltScout && e.caster)
            it.castSpell(e.caster, tagDummy, e.target);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0 && e.target.entry == blacksiltScout) // (its guid's entry: the scout it was, tagged since)
            it.despawn(e.target);
    }
}

/// Tag Murloc's dummy (30875): the Blacksilt Scout it strikes is a Tagged Blacksilt Scout (17654).
@spell("spell_tag_murloc_dummy") @spellIds(30875)
struct TagMurlocDummy
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.target.entry == TagMurloc.blacksiltScout)
            it.changeEntry(e.target, TagMurloc.taggedScout);
    }
}

/**
 * The Sparrowhawk Net (39810, Nagrand): only at a Wild Sparrowhawk (22979); netted, the
 * hawk gives itself to its netter (Captured Sparrowhawk, 39812: the item).
 */
@spell("spell_sparrowhawk_net") @spellIds(39810)
struct SparrowhawkNet
{
    enum uint wildSparrowhawk = 22_979, captured = 39_812;

    void on(ref SpellContext it, const ref CastChecked e)
    {
        if (!e.target || e.target.entry != wildSparrowhawk)
            it.refuse();
    }

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect == 1 && e.target)
            it.castSpell(e.target, captured, e.caster);
    }
}

/**
 * Tag Greater Felfire Diemetradon (37851, Shadowmoon Valley): each diemetradon is tagged once: not at a creature that
 * wears the tag already (its two minutes), nor at a player.
 */
@spell("spell_tag_for_single_use") @spellIds(37851)
struct TagForSingleUse
{
    void on(ref SpellContext it, const ref CastChecked e)
    {
        if (!e.target.isCreature || it.hasAura(e.target, it.spellId))
            it.refuse();
    }
}

/// The Ultra Deconsolodation Zapper (36460, Netherstorm): each one its third effect reaches teleports away (Ethereal
/// Teleport, 34427).
@spell("spell_ultra_deconsolodation_zapper") @spellIds(36460)
struct UltraDeconsolodationZapper
{
    enum uint etherealTeleport = 34_427;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect == 2 && e.target)
            it.castSpell(e.target, etherealTeleport, e.target);
    }
}

/// To Infinity And Above (37896, the X-52 Rocket Helmet's): the flight over, its wearer floats down (Parachute, 37897).
@spell("spell_to_infinity_and_above") @spellIds(37896)
struct ToInfinityAndAbove
{
    enum uint parachute = 37_897;

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 2)
            it.castSpell(e.target, parachute, e.target);
    }
}

/**
 * The Ultrasafe Transporter: Toshley's Station (36941): half the time something goes amiss on the way, one of seven
 * at random: the soul split, evil (36900) or good (36901), bigger (36895) or smaller (36893), a goblin or a gnome of
 * the other side (36897 for the Alliance, 36899 for the Horde), a chicken (36940), an evil twin (23445).
 */
@spell("spell_toshleys_station_transporter") @spellIds(36941)
struct ToshleysStationTransporter
{
    static immutable uint[7] mishaps = [36_900, 36_901, 36_895, 36_893, 0, 36_940, 23_445];

    /// Whether `race` is the Alliance's (human, dwarf, night elf, gnome, draenei).
    static bool alliance(ubyte race) pure nothrow @nogc @safe
    {
        return race == 1 || race == 3 || race == 4 || race == 7 || race == 11;
    }

    void on(ref SpellContext it, const ref SpellCast e)
    {
        if (it.random(2))
            return;
        uint mishap = mishaps[it.random(mishaps.length)];
        if (!mishap)
            mishap = alliance(it.raceOf(e.caster)) ? 36_897 : 36_899;
        it.castSpell(e.caster, mishap, e.caster);
    }
}

unittest
{
    assert(ToshleysStationTransporter.alliance(11) && !ToshleysStationTransporter.alliance(10));
}

/**
 * The Shattrath flasks (Fortification 41609, Mighty Restoration 41610, Supreme Power 41611, Relentless Assault 41608):
 * each gives its own buff too (its second effect's); the flask gone, that buff goes with it.
 */
@spell("spell_shattrath_flasks") @spellIds(41609, 41610, 41611, 41608)
struct ShattrathFlasks
{
    /// The buff the flask `flask` gives (its second effect's trigger spell).
    static uint buffOf(uint flask) pure nothrow @nogc @safe
    {
        switch (flask)
        {
        case 41_609: return 41_607; // Fortification of Shattrath
        case 41_610: return 41_605; // Mighty Restoration of Shattrath
        case 41_611: return 41_604; // Supreme Power of Shattrath
        case 41_608: return 41_606; // Relentless Assault of Shattrath
        default: return 0;
        }
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0)
            if (const buff = buffOf(it.spellId))
                it.removeAura(e.target, buff);
    }
}

unittest
{
    assert(ShattrathFlasks.buffOf(41_611) == 41_604 && ShattrathFlasks.buffOf(1) == 0);
}

/// Tricky Treat (42919, Hallow's End): each tick of its periodic part upsets its eater's tummy (Upset Tummy, 42966).
@spell("spell_tricky_treat") @spellIds(42919)
struct TrickyTreat
{
    enum uint upsetTummy = 42_966;

    void on(ref SpellContext it, const ref AuraTickEnded e)
    {
        if (e.effect == 1)
            it.castSpell(e.target, upsetTummy, e.target);
    }
}

// ---------------------------------------------------------------------------
// The Midsummer Fire Festival's ribbon poles
// ---------------------------------------------------------------------------

/// The channels of a ribbon pole's dancers (Test Ribbon Pole Channel, three alike).
private immutable uint[3] ribbonChannels = [29_705, 29_726, 29_727];

/**
 * Test Ribbon Pole Channel (29705, 29726, 29727): a dancer at the pole dances (its periodic visual, 45406, while it
 * lasts), and each tick of it gives the Ribbon Dance (29175) if the dancer has it not.
 */
@spell("spell_test_ribbon_pole_channel") @spellIds(29705, 29726, 29727)
struct TestRibbonPoleChannel
{
    enum uint periodicVisual = 45_406, ribbonDance = 29_175;

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 1)
            it.castSpell(e.target, periodicVisual, e.target);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 1)
            it.removeAura(e.target, periodicVisual);
    }

    void on(ref SpellContext it, const ref AuraTickEnded e)
    {
        if (e.effect == 1 && !it.hasAura(e.target, ribbonDance))
            it.castSpell(e.target, ribbonDance, e.target);
    }
}

/**
 * Ribbon Pole Dancer Check Aura (45390, the pole's own): each tick the pole looks for its dancers (Ribbon Pole Dancer
 * Check, 45405); with one dancing within its 50 yards, a show of one of four at random: a ring of flowers (46971), a
 * big flame dancer (46827), a fire spiral (45422), fireworks (46830).
 */
@spell("spell_ribbon_pole_dancer_check_aura") @spellIds(45390)
struct RibbonPoleDancerCheckAura
{
    enum uint dancerCheck = 45_405;
    static immutable uint[4] shows = [46_971, 46_827, 45_422, 46_830];

    void on(ref SpellContext it, const ref AuraTicked e)
    {
        it.castSpell(e.target, dancerCheck, EntityRef.init);
        EntityRef[40] near;
        foreach (who; near[0 .. it.playersNear(e.target, 50, near[])])
            foreach (channel; ribbonChannels)
                if (it.hasAura(who, channel))
                    return cast(void) it.castSpell(e.target, shows[it.random(shows.length)], EntityRef.init);
    }
}

/// Ribbon Pole Dancer Check (45405): it reaches only those dancing at the pole.
@spell("spell_ribbon_pole_dancer_check") @spellIds(45405)
struct RibbonPoleDancerCheck
{
    void on(ref SpellContext it, const ref TargetChecked e)
    {
        foreach (channel; ribbonChannels)
            if (it.hasAura(e.target, channel))
                return;
        it.exclude();
    }
}

// ---------------------------------------------------------------------------
// Outland's creatures
// ---------------------------------------------------------------------------

/**
 * Submerged (37751): the burster worm that casts it is under the ground: its stand state the custom one, and not to be
 * touched (`npc_burster_worm`, tbcworld.d).
 */
@spell("spell_submerged") @spellIds(37751)
struct Submerged
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (!e.target.isCreature)
            return;
        it.standState(e.target, StandState.custom);
        it.unitFlags(e.target, UnitFlag.uninteractible);
    }
}

/// Stand (37752): out of the ground, it stands and may be touched again (burster worms, Ahune).
@spell("spell_stand") @spellIds(37752)
struct Stand
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (!e.target.isCreature)
            return;
        it.standState(e.target, StandState.stand);
        it.unitFlags(e.target, UnitFlag.uninteractible, set: false);
    }
}

/// Sleep Visual - Flavor (34664, cast on their walks by the world DB's sleepers): asleep while it lasts, standing after.
@spell("spell_sleep_visual_flavor") @spellIds(34664)
struct SleepVisualFlavor
{
    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 0 && e.target.isCreature)
            it.standState(e.target, StandState.sleep);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0 && e.target.isCreature)
            it.standState(e.target, StandState.stand);
    }
}

/// Ring of Flame (35831, Spellreaver Marathelle's): one who leaves its ring before it fades is set alight
/// (Immolation, 35995: its second effect's spell).
@spell("spell_ring_of_flame") @spellIds(35831)
struct RingOfFlame
{
    enum uint immolation = 35_995;

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0 && !e.expired && it.health(e.target))
            it.castSpell(e.target, immolation, e.target);
    }
}

/// Shadowy Disguise (32756, Terokkar Forest): gone, the look of its sex goes with it (38080 a man's, 38081 a woman's).
@spell("spell_shadowy_disguise") @spellIds(32756)
struct ShadowyDisguise
{
    enum uint male = 38_080, female = 38_081;

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0)
            it.removeAura(e.target, it.genderOf(e.target) == 0 ? male : female);
    }
}

/// Shape of the Beast (33499, a Cabal Zealot's): while it lasts, the beast's own aura (33949) too.
@spell("spell_shape_of_the_beast") @spellIds(33499)
struct ShapeOfTheBeast
{
    enum uint beast = 33_949;

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 0)
            it.castSpell(e.target, beast, e.target);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0)
            it.removeAura(e.target, beast);
    }
}

/// Soulbind (36153, Tormented Souls' and Kirin'Var ghosts'): its caster binds the one it strikes (36141, its value).
@spell("spell_soulbind") @spellIds(36153)
struct Soulbind
{
    enum uint bind = 36_141;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.target)
            it.castSpell(e.caster, bind, e.target);
    }
}

/// Storm Blink (39581, a Storm Fury's): its caster blinks to the one its first effect reaches (39582).
@spell("spell_storm_blink") @spellIds(39581)
struct StormBlink
{
    enum uint blink = 39_582;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect == 0 && e.target)
            it.castSpell(e.caster, blink, e.target);
    }
}

/// Dive (37156, Tempest Keep's phoenix-hawks'): the one it strikes is its caster's foe above all (a million threat).
@spell("spell_tk_dive") @spellIds(37156)
struct TkDive
{
    void on(ref SpellContext it, const ref EffectDamage e)
    {
        if (e.effect == 1 && e.target)
            it.addThreat(e.caster, e.target, 1_000_000);
    }
}

/// Soaring (Blade's Edge's flights: 37910, 37968, 37962, 36812): the cannon's channel (36801) goes as it carries its
/// flier off; landed, the flier is charged with Zephyrium (37108).
@spell("spell_soaring") @spellIds(37910, 37968, 37962, 36812)
struct Soaring
{
    enum uint cannonChannel = 36_801, zephyriumCharged = 37_108;

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 1)
            it.removeAura(e.target, cannonChannel);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 1)
            it.castSpell(e.target, zephyriumCharged, e.target, triggered: false);
    }
}

// ---------------------------------------------------------------------------
// Raids
// ---------------------------------------------------------------------------

/// Little Red Riding Hood (30753, the Big Bad Wolf's, Karazhan's opera): while it lasts, the Wolf goes only for its
/// wearer.
@spell("spell_red_riding_hood_fixate") @spellIds(30753)
struct RedRidingHoodFixate
{
    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 0 && e.caster.isCreature)
            it.fixate(e.caster, e.target);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0 && e.caster.isCreature)
            it.fixate(e.caster, EntityRef.init);
    }
}

/// Request Second Mug (47344, Brewfest): the one it asks sends its asker a second mug (Send Second Mug, 47339).
@spell("spell_request_second_mug") @spellIds(47344)
struct RequestSecondMug
{
    enum uint sendSecondMug = 47_339;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.target)
            it.castSpell(e.target, sendSecondMug, e.caster, triggered: false);
    }
}

/// Remote Toy (37027, Master Engineer Telonicus's, the Eye): each tick, one time in five, its bearer is stunned by the
/// toy (37029).
@spell("spell_remote_toy_trigger") @spellIds(37027)
struct RemoteToyTrigger
{
    enum uint toyStun = 37_029;

    void on(ref SpellContext it, const ref AuraTicked e)
    {
        if (!it.random(5))
            it.castSpell(e.target, toyStun, e.target);
    }
}

/// Whip Frenzy (29340, Karazhan's stable hands'): a horse whipped already is passed over.
@spell("spell_whip_frenzy_horses") @spellIds(29340)
struct WhipFrenzyHorses
{
    void on(ref SpellContext it, const ref TargetChecked e)
    {
        if (it.hasAura(e.target, it.spellId))
            it.exclude();
    }
}

/// Shadow of Death Remove (41999, Teron Gorefiend's at his death): Shadow of Death (40251) goes from each it reaches.
@spell("spell_shadow_of_death_remove") @spellIds(41999)
struct ShadowOfDeathRemove
{
    enum uint shadowOfDeath = 40_251;

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 0)
            it.removeAura(e.target, shadowOfDeath);
    }
}

/// Soul Scream (41545, the Essence of Desire's): a player it strikes loses all rage too.
@spell("spell_soul_scream") @spellIds(41545)
struct SoulScream
{
    void on(ref SpellContext it, const ref EffectDamage e)
    {
        if (e.effect == 0 && e.target.isPlayer)
            it.setPower(e.target, Power.rage, 0);
    }
}

/**
 * Spell Absorption (41034, a Shadowmoon Reaver's): its one tick, at its end, burns the mana about it (Chaotic
 * Retribution, 41039) by 2313 for each Chaotic Charge (41033) it took meanwhile; none, nothing.
 */
@spell("spell_spell_absorption") @spellIds(41034)
struct SpellAbsorption
{
    enum uint chaoticCharge = 41_033, retribution = 41_039;

    void on(ref SpellContext it, const ref AuraTicked e)
    {
        if (e.effect != 1)
            return;
        if (const charges = it.auraCount(e.target, chaoticCharge))
            it.castCustom(e.target, retribution, EntityRef.init, [e.amount * cast(int) charges, 0, 0]);
    }
}

/// Spell Fury (46102, a Shadowsword Fury Mage's): its mage casts while it lasts (its DB AI's events 5 and 6).
@spell("spell_spell_fury") @spellIds(46102)
struct SpellFury
{
    enum uint casterMode = 5, rangeMode = 6;

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 0)
            it.aiEvent(e.target, casterMode, e.target);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0)
            it.aiEvent(e.target, rangeMode, e.target);
    }
}

/// Shadow Pulse Periodic (46086, a Void Sentinel's own): each tick its pulse about it (46087), and 3750 of its own health.
@spell("spell_shadow_pulse_periodic") @spellIds(46086)
struct ShadowPulsePeriodic
{
    enum uint pulse = 46_087;

    void on(ref SpellContext it, const ref AuraTicked e)
    {
        it.castSpell(e.target, pulse, EntityRef.init);
        it.damage(e.target, 3750);
    }
}

/// Transform Visual Missile Periodic (46205, M'uru's portals' at his end): each tick one of its two lights at him
/// (46178, 46208).
@spell("spell_transform_visual_periodic") @spellIds(46205)
struct TransformVisualPeriodic
{
    void on(ref SpellContext it, const ref AuraTicked e)
    {
        it.castSpell(e.target, it.random(2) ? 46_178 : 46_208, EntityRef.init);
    }
}
