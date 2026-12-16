/**
 * 2.4.3's spell scripts that the world DB binds (`spell_script`) and no other script served, the first part of the
 * audit of those names: Outland's quest spells (the Helboar's antidote, the Elemental Power Extractor, the Exorcism
 * Feather, the Charm Ravager, the Dragonmaw Illusion, the Area 52 Transporter, the falconers' Call of the Falcon, the
 * Demon Broiled Surprise), creatures' spells of its dungeons and raids (Allergies, the Auchenai's possession, the
 * Arcane Anomaly's Blink,
 * Astral Bite, Fel Infusion, the Black Temple's Assist and Fixate, Al'ar's Dive Bomb, Hyjal's Eternal Silence, the
 * Amani'shi Handlers' Tranquilizing Poison, Curse of Pain), Coren Direbrew's growing disarm, the Isle of Quel'Danas's
 * enraged Shattered Sun and Marksmen, and the Breath: Haste of the Blue Flight.
 *
 * Facts from CMaNGOS-tbc's spell scripts of these names (`hellfire_peninsula`, `netherstorm`, `blades_edge_mountains`,
 * `shadowmoon_valley`, `item_scripts`, `spell_scripts`, `karazhanScripts`, `black_templeScripts`, `boss_alar`,
 * `hyjal`, `boss_coren_direbrew`, `isle_of_queldanas`, `suns_reach_reclamation`, `boss_kiljaeden`, `brewfest`) as
 * the behaviour, the world DB (`spell_script_target`: who Fel Infusion and the Dawnblade Attack seek) and 2.4.3's
 * Spell.dbc and broadcast_text (each spell cast here is there, each line).
 * Differently: a possession's and Curse of Pain's health is looked at each heartbeat of the player (five seconds),
 * not each second or tick; Astral Bite's hate is wiped as it strikes, not after; Fel Infusion takes one fighting at
 * random, not the nearest; the Dawnblade Attack's target is not asked for sight or a path. Not done: Call of the
 * Falcon's falcon (34853) and Dive Bomb's flame patch (39110), in no 2.4.3 data; the Dragonmaw Illusion's mount
 * look (`spell_dragonmaw_illusion_transform`); Direbrew's growing each second of his disarm's precast (once here).
 */
module dmangos.content.tbcspellsa;

import dmangos.scripting;

/// Administer Antidote (34665) at a Hulking Helboar (16880): it becomes Dreadtusk (16992), the beast the poison hid.
@spell("spell_administer_antidote")
struct AdministerAntidote
{
    enum uint helboar = 16_880, dreadtusk = 16_992;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect == 0 && e.target.entry == helboar)
            it.changeEntry(e.target, dreadtusk);
    }
}

/**
 * Allergies (31427, the Underbog's and the Botanica's Bog Giants and others): its bearer sneezes now and then
 * (Sneeze, 31428): one heartbeat in three, a sneeze each fifteen seconds as CMaNGOS's two in three each ten.
 */
@spell("spell_allergies")
struct Allergies
{
    enum uint sneeze = 31_428;

    void on(ref SpellContext it, const ref AuraHeartbeat e)
    {
        if (e.effect == 0 && it.random(3) == 0)
            it.castSpell(e.target, sneeze, e.target);
    }
}

/// Brewfest's friendly apple trap (43450): a racer on a ram (42146) is rid of its Ram Fatigue (43052).
@spell("spell_apple_trap_friendly")
struct AppleTrapFriendly
{
    enum uint racing = 42_146, fatigue = 43_052;

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 0 && e.target.isPlayer && it.hasAura(e.target, racing))
            it.removeAura(e.target, fatigue);
    }
}

/**
 * The Area 52 Transporter (36890): one time in two its user comes out changed, one of four ways: Soul Split, evil
 * (36900) or good (36901), grown (36895), or a malfunction's look of its side's (36897 Alliance, 36899 Horde).
 */
@spell("spell_area52_transporter")
struct Area52Transporter
{
    /// The malfunction of `roll` (0 to 7: 4 to 7 none) for a player of the Alliance or not.
    static uint malfunctionOf(uint roll, bool alliance) pure nothrow @nogc @safe
    {
        switch (roll)
        {
        case 0: return 36_900; // Soul Split: Evil!
        case 1: return 36_901; // Soul Split: Good
        case 2: return 36_895; // Transporter Malfunction (grown)
        case 3: return alliance ? 36_897 : 36_899; // Transporter Malfunction (a look)
        default: return 0;
        }
    }

    /// Whether race `race` (`Races`) is of the Alliance: human, dwarf, night elf, gnome, draenei.
    static bool allianceRace(ubyte race) pure nothrow @nogc @safe
    {
        return race == 1 || race == 3 || race == 4 || race == 7 || race == 11;
    }

    void on(ref SpellContext it, const ref SpellLanded e)
    {
        if (e.missed || e.target != e.caster)
            return;
        if (const malfunction = malfunctionOf(it.random(8), allianceRace(it.raceOf(e.caster))))
            it.castSpell(e.caster, malfunction, e.caster);
    }
}

unittest
{
    assert(Area52Transporter.malfunctionOf(3, true) == 36_897 && Area52Transporter.malfunctionOf(3, false) == 36_899);
    assert(Area52Transporter.malfunctionOf(0, false) == 36_900 && Area52Transporter.malfunctionOf(4, true) == 0);
    assert(Area52Transporter.allianceRace(11) && !Area52Transporter.allianceRace(10)
        && !Area52Transporter.allianceRace(2));
}

/**
 * The Black Temple's Assist (40887, a Dragonmaw Wyrmcaller's call): each one it reaches that fights and is not
 * fixated already (40893) nor under a fifth of its health fixates on the caller's foe (Fixate, 40892, at the caller).
 */
@spell("spell_assist_bt")
struct AssistBt
{
    enum uint fixate = 40_892, fixated = 40_893;

    void on(ref SpellContext it, const ref TargetChecked e)
    {
        if (it.hasAura(e.target, fixated) || ulong(it.health(e.target)) * 5 < it.maxHealth(e.target))
            it.exclude();
    }

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.target && it.inCombat(e.target))
            it.castSpell(e.target, fixate, e.caster);
    }
}

/**
 * The Black Temple's Fixate (40892): its third effect tells the caster's EventAI (AI event 5,
 * `AI_EVENT_CUSTOM_EVENTAI_A`)
 * of the player it fixed on, who makes it fixate on them (Fixated, 40893: the effect's amount).
 */
@spell("spell_fixate_bt")
struct FixateBt
{
    enum uint customEventA = 5;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect != 2 || !e.target.isPlayer)
            return;
        it.aiEvent(e.caster, customEventA, e.target);
        if (e.value > 0)
            it.castSpell(e.target, e.value, e.caster);
    }
}

/// Astral Bite (29907, an astral creature's power burn): as it bites, all its hate is gone.
@spell("spell_astral_bite")
struct AstralBite
{
    void on(ref SpellContext it, const ref TargetChecked e)
    {
        if (e.caster.isCreature)
            it.modifyThreat(e.caster, EntityRef.init, -100);
    }
}

/**
 * The Auchenai's Possess (32830): its possessor goes unseen (32832) and the player is Possessed (32831); the player
 * brought under half health is let go. Gone, the player falls down (Knockdown, 13360) and the possessor is gone.
 */
@spell("spell_auchenai_possess")
struct AuchenaiPossess
{
    enum uint possess = 32_830, possessed = 32_831, unseen = 32_832, knockdown = 13_360;

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect != 0)
            return;
        it.castSpell(e.caster, unseen, e.caster);
        it.castSpell(e.target, possessed, e.target);
    }

    void on(ref SpellContext it, const ref AuraHeartbeat e)
    {
        if (e.effect == 0 && ulong(it.health(e.target)) * 2 < it.maxHealth(e.target))
            it.removeAura(e.target, possess);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect != 0)
            return;
        it.removeAura(e.target, possessed);
        it.castSpell(e.target, knockdown, e.target);
        if (e.caster.isCreature)
            it.despawn(e.caster);
    }
}

/**
 * Karazhan's Arcane Anomaly's Blink (29883): at one of those within 30 yards, at random; it blinks to them (29884)
 * and hates them alone.
 */
@spell("spell_blink_arcane_anomaly")
struct BlinkArcaneAnomaly
{
    enum uint blink = 29_884;

    void on(ref SpellContext it, const ref TargetChecked e)
    {
        if (e.effect == 0)
            it.keepAtMost(1);
    }

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect != 0 || !e.target)
            return;
        it.castSpell(e.caster, blink, e.target);
        it.modifyThreat(e.caster, EntityRef.init, -100);
        it.addThreat(e.caster, e.target, 1000);
    }
}

/// Breath: Haste (45856, the Blue Flight's power at Kil'jaeden): its breather is hastened too (49725, about it).
@spell("spell_breath_haste")
struct BreathHaste
{
    enum uint haste = 49_725;

    void on(ref SpellContext it, const ref SpellCast e)
    {
        it.castSpell(e.caster, haste, e.caster);
    }
}

/// Call of the Falcon (34852, a Bloodfalcon handler's): "Kill $n!" (broadcast 17624) at its mark.
@spell("spell_call_of_the_falcon")
struct CallOfTheFalcon
{
    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 0 && e.caster.isCreature)
            it.sayBroadcast(e.caster, 17_624, e.target); // "Kill $n!"
    }
}

/// Charm Ravager (44881): the charmed ravager, let go, is gone.
@spell("spell_charm_ravager")
struct CharmRavager
{
    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 1 && e.target.isCreature)
            it.despawn(e.target);
    }
}

/// Curse of Pain (38048, Painmistress Gabrissa's and the Shadowmoon's): it lifts from one brought under half health.
@spell("spell_curse_of_pain")
struct CurseOfPain
{
    void on(ref SpellContext it, const ref AuraHeartbeat e)
    {
        if (e.effect == 0 && ulong(it.health(e.target)) * 2 < it.maxHealth(e.target))
            it.removeAura(e.target, it.spellId);
    }
}

/**
 * The Isle of Quel'Danas's Dawnblade Attack (45188, at a Shattered Sun Marksman): the marksman it picks shoots back
 * one time in two (Shoot, 38858, at the attacker).
 */
@spell("spell_dawnblade_attack")
struct DawnbladeAttack
{
    enum uint shoot = 38_858;

    void on(ref SpellContext it, const ref TargetChecked e)
    {
        it.keepAtMost(1);
    }

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.target && it.random(2) == 0)
            it.castSpell(e.target, shoot, e.caster);
    }
}

/**
 * Demon Broiled Surprise (43723, the Shattrath cook's quest): cooked over a dead Abyssal Flamebringer (19973, its
 * second effect's `spell_script_target`, a corpse within 10 yards), it makes the dish (43753). CMaNGOS refuses the
 * cast with no such corpse and makes it by its first effect; here the corpse's hit makes it (nothing without one,
 * a dish for each corpse in reach).
 */
@spell("spell_demon_broiled_surprise")
struct DemonBroiledSurprise
{
    enum uint flamebringer = 19_973, dish = 43_753;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect == 1 && e.target.entry == flamebringer)
            it.castSpell(e.caster, dish, EntityRef.init);
    }
}

/// Direbrew's Disarm (47310): as it goes, Coren Direbrew grows (its precast, 47407), once.
@spell("spell_direbrew_disarm")
struct DirebrewDisarm
{
    enum uint precast = 47_407;

    void on(ref SpellContext it, const ref TargetChecked e)
    {
        if (e.effect == 0 && !it.hasAura(e.caster, precast))
            it.castSpell(e.caster, precast, e.caster);
    }
}

/**
 * Direbrew's Disarm (precast) (47407): he grows (47409, a sixth more); it gone, so is his size. CMaNGOS grows him
 * again at each second of its periodic dummy, which this core does not tick; here he grows once.
 */
@spell("spell_direbrew_disarm_precast")
struct DirebrewDisarmPrecast
{
    enum uint grow = 47_409;

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 1)
            it.castSpell(e.target, grow, e.target);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0)
            it.removeAura(e.target, grow);
    }
}

/// Al'ar's Dive Bomb (35181): its damage shared out among all it strikes.
@spell("spell_dive_bomb")
struct DiveBomb
{
    void on(ref SpellContext it, const ref EffectDamage e)
    {
        if (e.targets > 1)
            it.setAmount(e.value / cast(int) e.targets);
    }
}

/**
 * The Dragonmaw Illusion (40214, the Netherwing's disguise): its wearer is taken for one of the Dragonmaw (40216) and
 * looks it (42016); off, both go.
 */
@spell("spell_dragonmaw_illusion_base")
struct DragonmawIllusionBase
{
    enum uint reaction = 40_216, look = 42_016;

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect != 0)
            return;
        it.castSpell(e.target, reaction, e.target);
        it.castSpell(e.target, look, e.target);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect != 0)
            return;
        it.removeAura(e.target, reaction);
        it.removeAura(e.target, look);
    }
}

/// The Elemental Power Extractor (34520): at a Sundered Rumbler (18881) or a Warp Aberration (18865) only.
@spell("spell_elemental_power_extractor")
struct ElementalPowerExtractor
{
    void on(ref SpellContext it, const ref CastChecked e)
    {
        if (e.target.entry != 18_881 && e.target.entry != 18_865)
            it.refuse();
    }
}

/**
 * The Shattered Sun's Enrage (45111, "Disrupt the Green Coast"): the enraged one goes for the nearest Darkspine
 * Myrmidon (25060) within 50 yards, else Darkspine Siren (25073).
 */
@spell("spell_enrage_disrupt_the_green_coast")
struct EnrageDisruptTheGreenCoast
{
    enum uint myrmidon = 25_060, siren = 25_073;

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect != 0 || !e.target.isCreature)
            return;
        auto foe = it.creatureNearby(e.target, myrmidon, 50);
        if (!foe)
            foe = it.creatureNearby(e.target, siren, 50);
        if (foe)
            it.attack(e.target, foe);
    }
}

/// Hyjal's Eternal Silence (42201): gone, its Residue of Eternity (42205) is left.
@spell("spell_eternal_silence")
struct EternalSilence
{
    enum uint residue = 42_205;

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0)
            it.castSpell(e.target, residue, e.target);
    }
}

/// The Exorcism Feather (38606): at Raven's Wood Leafbeard (21326) only.
@spell("spell_exorcism_feather")
struct ExorcismFeather
{
    enum uint leafbeard = 21_326;

    void on(ref SpellContext it, const ref CastChecked e)
    {
        if (e.target && e.target.entry != leafbeard)
            it.refuse();
    }
}

/**
 * The Bleeding Hollow Scryer's Fel Infusion (30659): one Bonechewer Ripper (its `spell_script_target`) of those
 * fighting, at random.
 */
@spell("spell_fel_infusion")
struct FelInfusion
{
    void on(ref SpellContext it, const ref TargetChecked e)
    {
        if (!it.inCombat(e.target))
            it.exclude();
        it.keepAtMost(1);
    }
}

/// Tranquilizing Poison and Impending Coma (43364, 34800): run out, its bearer sleeps (Sleep, 34801).
@spell("spell_getting_sleepy_aura")
struct GettingSleepyAura
{
    enum uint sleep = 34_801;

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0 && e.expired)
            it.castSpell(e.target, sleep, e.target);
    }
}
