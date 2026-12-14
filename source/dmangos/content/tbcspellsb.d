/**
 * 2.4.3's spell scripts that the world DB names (`spell_script`), the second part: quest items that turn their
 * creature (the Inoculating Crystal's owlkin, the Healing Salve's Mag'har grunt, the Fel Siphon's Felblood
 * Initiate, the Protovoltaic Magneto Collector's electromental, the Orb of Murloc Control's Greengill slaves), the
 * Mental Interference Rod's and the escort items' targets, Ogri'la's unstable flasks, the Power Circle; and
 * creatures' spells: the Coilskar Harpooner's mark, the Spectral Stable Hand's Healing Touch, Kael'thas's explosion
 * and the Sun's Reach shooters' answer.
 *
 * Sources: CMaNGOS-tbc's `azuremyst_isle.cpp`, `hellfire_peninsula.cpp`, `blades_edge_mountains.cpp`,
 * `isle_of_queldanas.cpp`, `netherstorm.cpp`, `item_scripts.cpp`, `spell_scripts.cpp`, `black_templeScripts.cpp`,
 * `karazhanScripts.cpp`, `boss_kaelthas.cpp` and `suns_reach_reclamation.cpp` (what each script does), the world DB
 * (`spell_script`, the creatures by entry, `broadcast_text`) and 2.4.3's Spell.dbc (each spell below is there).
 * Differently: the inoculated owlkin turns when its three seconds of Inoculate run out (the aura's one tick, at its
 * end); the Harpooner's Mark is renewed at each heartbeat of the mark (every five seconds, its own period); the
 * Magneto Collector turns only an Electromental.
 */
module dmangos.content.tbcspellsb;

import dmangos.scripting;

/**
 * Inoculate Nestlewood Owlkin (29528, the Inoculating Crystal): only at a Nestlewood Owlkin (16518); its three seconds
 * run out, it is an Inoculated Nestlewood Owlkin (16534), the player's credit for one, and it goes 15 seconds on.
 */
@spell("spell_inoculate_nestlewood_owlkin")
struct InoculateNestlewoodOwlkin
{
    enum uint owlkin = 16_518, inoculated = 16_534;

    void on(ref SpellContext it, const ref CastChecked e)
    {
        if (!e.target.isCreature || e.target.entry != owlkin)
            it.refuse();
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect != 0 || !e.expired || !e.target.isCreature || !it.changeEntryOf(e.target, inoculated))
            return;
        if (e.caster.isPlayer)
            it.killCredit(e.caster, inoculated);
        it.despawn(e.target, 15_000);
    }
}

/**
 * Quest - Healing Salve (29314, the Healing Salve): only at a Debilitated Mag'har Grunt (16847); its aura on the grunt,
 * the player's Quest - Healing Salve Dummy (29319) follows at it.
 */
@spell("spell_quest_healing_salve")
struct QuestHealingSalve
{
    enum uint debilitatedGrunt = 16_847, salveDummy = 29_319;

    void on(ref SpellContext it, const ref CastChecked e)
    {
        if (!e.target.isCreature || e.target.entry != debilitatedGrunt)
            it.refuse();
    }

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 0 && e.caster)
            it.castSpell(e.caster, salveDummy, e.target);
    }
}

/// Quest - Healing Salve Dummy (29319) gone from the grunt: it is a Mag'har Grunt (16846) again, on its feet, and goes
/// a minute on.
@spell("spell_quest_healing_salve_dummy")
struct QuestHealingSalveDummy
{
    enum uint grunt = 16_846;

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect != 0 || !e.target.isCreature || !it.changeEntryOf(e.target, grunt))
            return;
        it.standStateOf(e.target, StandState.stand);
        it.despawn(e.target, 60_000);
    }
}

/**
 * Quest - Fel Siphon Dummy (44936, the Fel Siphon): only at a Felblood Initiate (24918), who becomes an Emaciated
 * Felblood (24955) and says one of three things.
 */
@spell("spell_quest_fel_siphon_dummy")
struct QuestFelSiphonDummy
{
    enum uint initiate = 24_918, emaciated = 24_955;
    /// "What have you done?!", "My power... is gone!", "No... no... NO!!!!!"
    static immutable uint[3] siphoned = [23_994, 23_995, 23_996];

    void on(ref SpellContext it, const ref CastChecked e)
    {
        if (!e.target.isCreature || e.target.entry != initiate)
            it.refuse();
    }

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect != 0 || !e.target.isCreature || !it.changeEntryOf(e.target, emaciated))
            return;
        it.sayBroadcast(e.target, siphoned[it.random(cast(uint) siphoned.length)]);
    }
}

/// The Protovoltaic Magneto Collector (37136): an Electromental (21729) it holds is an Encased Electromental (21731).
@spell("spell_protovoltaic_magneto_collector")
struct ProtovoltaicMagnetoCollector
{
    enum uint electromental = 21_729, encased = 21_731;

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 0 && e.target.isCreature && e.target.entry == electromental)
            it.changeEntryOf(e.target, encased);
    }
}

/**
 * The Orb of Murloc Control (45109): each Greengill Slave (25084) it reaches gives the player its credit (Greengill
 * Slave Freed, at the player), is a Freed Greengill Slave (25085), and rages (Enrage).
 */
@spell("spell_orb_of_murloc_control")
struct OrbOfMurlocControl
{
    enum uint slave = 25_084, freed = 25_085, slaveFreed = 45_110, enrage = 45_111;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect != 0 || !e.target.isCreature || e.target.entry != slave)
            return;
        it.castSpell(e.target, slaveFreed, e.caster);
        it.changeEntryOf(e.target, freed);
        it.castSpell(e.target, enrage, e.target);
    }
}

/// Mental Interference (38915, the Mental Interference Rod): only at a Cyber-Rage Forgelord (16943) or an Ironspine
/// Forgelord (20928).
@spell("spell_mental_interference")
struct MentalInterference
{
    enum uint cyberRageForgelord = 16_943, ironspineForgelord = 20_928;

    void on(ref SpellContext it, const ref CastChecked e)
    {
        if (e.target && e.target.entry != cyberRageForgelord && e.target.entry != ironspineForgelord)
            it.refuse();
    }
}

/**
 * A spell its caster may not cast again while its own aura of it is on it: the Protectorate Demolitionist (35679) and
 * the Custodian of Time (34877), each an escort's summon whose aura lasts the escort.
 */
@spell("spell_prevent_spell_if_same_aura_on_caster")
struct PreventSpellIfSameAuraOnCaster
{
    void on(ref SpellContext it, const ref CastChecked e)
    {
        if (it.hasAura(e.caster, it.spellId))
            it.refuse();
    }
}

/**
 * The unstable flasks of Ogri'la (40567 .. 40576) and the Shattrath flasks (46837, 46839): the flask's own aura gone
 * (it holds only in Ogri'la and Tempest Keep), the buffs it gave go with it (its effects' triggered spells).
 */
@spell("spell_ogrila_flasks")
struct OgrilaFlasks
{
    private static struct Flask { uint flask; uint[2] buffs; }
    static immutable Flask[] flasks = [
        Flask(40_567, [40_577, 40_579]), Flask(40_568, [40_582, 0]), // the Bandit, the Elder
        Flask(40_572, [40_580, 0]), Flask(40_573, [40_586, 0]),      // the Beast, the Physician
        Flask(40_575, [40_587, 0]), Flask(40_576, [40_588, 40_763]), // the Soldier, the Sorcerer
        Flask(46_837, [46_838, 0]), Flask(46_839, [46_840, 0]),      // Pure Death, Blinding Light of Shattrath
    ];

    /// The buffs flask `spell` gives (Spell.dbc's triggers of its effects 1 and 2; 0: none).
    static uint[2] buffsOf(uint spell) pure nothrow @nogc @safe
    {
        foreach (f; flasks)
            if (f.flask == spell)
                return f.buffs;
        return [0, 0];
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect != 0)
            return;
        foreach (buff; buffsOf(it.spellId))
            if (buff)
                it.removeAura(e.target, buff);
    }
}

unittest
{
    assert(OgrilaFlasks.buffsOf(40_567) == [40_577, 40_579] && OgrilaFlasks.buffsOf(46_839) == [46_840, 0]);
    assert(OgrilaFlasks.buffsOf(1) == [0, 0]);
}

/**
 * The Power Circle (45043, a trinket's circle on the ground): its maker standing in it has Limitless Power (45044);
 * the circle's aura gone, so is that.
 */
@spell("spell_power_circle")
struct PowerCircle
{
    enum uint limitlessPower = 45_044;

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 0 && e.target && e.target == e.caster)
            it.castSpell(e.target, limitlessPower, e.target);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0 && e.target)
            it.removeAura(e.target, limitlessPower);
    }
}

/**
 * The Coilskar Harpooner's Harpooner's Mark (40084, two minutes on a player): the marked player draws the Dragon
 * Turtles near (Focused, 40085, five seconds) as it is marked and at each beat of the mark's five seconds.
 */
@spell("spell_harpooners_mark")
struct HarpoonersMark
{
    enum uint focused = 40_085;

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 1 && e.target)
            it.castSpell(e.target, focused, EntityRef.init);
    }

    void on(ref SpellContext it, const ref AuraHeartbeat e)
    {
        if (e.effect == 1 && e.target)
            it.castSpell(e.target, focused, EntityRef.init);
    }
}

/// The Spectral Stable Hand's Healing Touch (29339, at its horses): only a horse at half its health or less.
@spell("spell_healing_touch_horses")
struct HealingTouchHorses
{
    void on(ref SpellContext it, const ref TargetChecked e)
    {
        if (ulong(it.health(e.target)) * 2 > it.maxHealth(e.target))
            it.exclude();
    }
}

/**
 * Kael'thas's Kael Explodes (36092, aloft, his power gathered): he is stunned (Kael Stunned) and floats (Floating
 * Drowned) until his full power; his script takes both off then (`dmangos.content.theeye`). The cores' three sounds
 * are not played (a sound goes to one player here).
 */
@spell("spell_kael_explodes")
struct KaelExplodes
{
    enum uint stunned = 36_185, floating = 36_550;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect != 0 || !e.caster)
            return;
        it.castSpell(e.caster, stunned, e.caster);
        it.castSpell(e.caster, floating, e.caster);
    }
}

/**
 * The Sun's Reach Shoot (38858, the Shattered Sun's archers at the Dawnblade): a Dawnblade under Dawnblade Attack (45187)
 * it strikes shoots back (45189).
 */
@spell("spell_queldanas_shoot")
struct QuelDanasShoot
{
    enum uint dawnbladeAttack = 45_187, response = 45_189;

    void on(ref SpellContext it, const ref EffectDamage e)
    {
        if (e.effect == 0 && e.target.isCreature && e.caster && it.hasAura(e.target, dawnbladeAttack))
            it.castSpell(e.target, response, e.caster, triggered: false);
    }
}

/**
 * Pain Suppression (33206): "Instantly reduces a friendly target's threat by 5%" (its tooltip; its auras are the rest):
 * the shielded one's own Pain Suppression (44416, 5% less threat at every enemy within 100 yards) as it takes hold.
 */
@spell("spell_pain_suppression")
struct PainSuppression
{
    enum uint threatReduction = 44_416;

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 0 && e.target)
            it.castSpell(e.target, threatReduction, EntityRef.init);
    }
}

/**
 * Kill Command (34026) with the Beast Lord's four pieces (Improved Kill Command, 37483): "Each time you use your Kill
 * Command ability, your attacks ignore $37482s1 of your victim's armor for $37482d" (its tooltip): Exploited Weakness.
 * The command itself is the class rules' (`dmangos.world.spells.classspells`).
 */
@spell("spell_kill_command")
struct KillCommand
{
    enum uint improvedKillCommand = 37_483, exploitedWeakness = 37_482;

    void on(ref SpellContext it, const ref SpellCast e)
    {
        if (it.hasAura(e.caster, improvedKillCommand))
            it.castSpell(e.caster, exploitedWeakness, e.caster);
    }
}
