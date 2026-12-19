/**
 * 2.4.3's spell scripts that the world DB binds (`spell_script`) and that waited on the engine's hooks: a summon's
 * (the Kodohide Drum's coaxed marmot, the Compact Harvest Reaper, Force of Nature's treants), a destination's (the
 * Armageddon Target's fall, M'uru's Black Hole, the flare guns' riders, the Bash'ir Ethereal Ring's signal flare),
 * a creature's finished cast (the Coilfang Enchantress's Entangling Roots), a player's equipment (Kil'jaeden's Copy
 * Off-hand Weapon), an unseen creature's watch (Greater Invisibility, Phasing Invisibility), a place kept on an aura
 * (the Five Fat Finger Exploding Heart Technique), a creature sent home (Nethekurse's Death Coil on a peon), a
 * corpse used once (Raise Dead, Use Corpse), `UNIT_FIELD_FLAGS_2` (Birth - No Visual) and aura states (Fel Rage 3).
 *
 * Sources: CMaNGOS-tbc's spell scripts of these names (`blades_edge_mountains`, `stonetalon_mountains`, `Druid`,
 * `boss_kiljaeden`, `boss_muru`, `shadowmoon_valley`, `bashir_landing`, `slave_pens`, `spell_scripts`,
 * `blackrock_depths`, `boss_nethekurse`, `boss_bloodboil`) as the behaviour; the world DB (`spell_script_target`: the
 * corpses Raise Dead seeks; `item_def`, `creature_ai_event`, `creature_spell_list`: who casts each); 2.4.3's
 * Spell.dbc (each spell cast here is there).
 * Not done: Force of Nature's aggro aura (each enemy in it calling the treants with Guardian Aggro Spell, 41929, which
 * 2.4.3 has not); the Dream Vision's hovering (`spell_dream_vision`: its vision comes as a guardian here, which its
 * summoner does not steer, so its movement flags change nothing); the Phantom Guests' Dance Vibe
 * (`spell_dance_vibe`: a creature's party aura reaches only itself here, and the guests are of no spawn group in the
 * world DB, which CMaNGOS-tbc's script asks for); Gravity Lapse's knock-up of a player near the ground
 * (`spell_gravity_lapse_knockup`: its spell, 35938, is not in 2.4.3); the Armageddon Target's fire striking (its
 * missile, 45915, a creature's `SPELL_EFFECT_TRIGGER_MISSILE`, is not cast yet: the fall is only seen); a corpse
 * marked by Use Corpse from Raise Dead (its last effect names no target, so Use Corpse here reaches the caster's
 * target, not the corpse: a corpse may be raised again).
 */
module dmangos.content.spellhooks_tbc;

import dmangos.scripting;

/**
 * The Kodohide Drum's Coax Marmot (38544): the marmot it summons its player takes over ([DND]Charm Rexxar's Rodent,
 * 38586, a possession); the drum's aura on the player gone, the possession ends and the marmot goes.
 */
@spell("spell_coax_marmot")
struct CoaxMarmot
{
    enum uint charm = 38_586;

    void on(ref SpellContext it, const ref SummonMade e)
    {
        it.castSpell(e.caster, charm, e.summon);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (!e.target.isPlayer)
            return;
        if (const marmot = it.charmOf(e.target))
        {
            it.removeAura(marmot, charm);
            it.despawn(marmot);
        }
    }
}

/// The Venture Co.'s Compact Harvest Reaper (7979): it comes at its maker's level.
@spell("spell_compact_harvest_reaper")
struct CompactHarvestReaper
{
    void on(ref SpellContext it, const ref SummonMade e)
    {
        if (const level = it.levelOf(e.caster))
            it.setLevel(e.summon, level);
    }
}

/// Force of Nature (33831): each treant comes in sight at once (its own Force of Nature, 37846: `SPELL_EFFECT_SPAWN`).
@spell("spell_force_of_nature_summon")
struct ForceOfNatureSummon
{
    enum uint spawn = 37_846;

    void on(ref SpellContext it, const ref SummonMade e)
    {
        it.castSpell(e.summon, spawn, e.summon);
    }
}

/// A destination raised by `height` yards (or put at that height, if `absolute`).
private void raiseDestination(ref SpellContext it, Location at, float height, bool absolute = false)
{
    at.z = absolute ? height : at.z + height;
    it.moveDestination(at);
}

/// The Armageddon Target's Armageddon (45909): its fire falls from 72 yards above it.
@spell("spell_armageddon_animation")
struct ArmageddonAnimation
{
    void on(ref SpellContext it, const ref DestinationChosen e) { raiseDestination(it, e.at, 72); }
}

/// M'uru's Singularity's Black Hole Effect (46230): its pull's centre two yards above it.
@spell("spell_black_hole_effect")
struct BlackHoleEffect
{
    void on(ref SpellContext it, const ref DestinationChosen e) { raiseDestination(it, e.at, 2); }
}

/// The flare guns' Calling Kor'kron Wind Rider (38119) and Calling Wildhammer Gryphon Rider (38249): the rider
/// comes 25 yards above its caller.
@spell("spell_calling_rider")
struct CallingRider
{
    void on(ref SpellContext it, const ref DestinationChosen e) { raiseDestination(it, e.at, 25); }
}

/// The Aether-tech's Ethereal Ring, Signal Flare (41289, its burst's each quarter second): high above Bash'ir Landing,
/// at 342.9485 (CMaNGOS-tbc: "confirmed with sniffs").
@spell("spell_ethereal_ring_signal_flare")
struct EtherealRingSignalFlare
{
    void on(ref SpellContext it, const ref DestinationChosen e)
    {
        raiseDestination(it, e.at, 342.9485f, absolute: true);
    }
}

/// The Coilfang Enchantress's Entangling Roots (32173): its target rooted, she calls a Lightning Cloud at it (32193;
/// in a heroic Slave Pens 37665).
@spell("spell_entangling_roots")
struct EntanglingRoots
{
    enum uint cloud = 32_193, heroicCloud = 37_665;

    void on(ref SpellContext it, const ref SpellFinished e)
    {
        if (e.target && e.target != e.caster)
            it.castSpell(e.caster, it.heroic ? heroicCloud : cloud, e.target, triggered: false);
    }
}

/**
 * Copy Off-hand Weapon (45206, Kil'jaeden's Sinister Reflection's at its player): the player's off-hand item (a shield
 * too) in its hand, and the player casts the effect's spell at it (Copy Offhand Weapon, 45205).
 */
@spell("spell_copy_off_hand_weapon")
struct CopyOffHandWeapon
{
    enum ubyte offHandSlot = 16; // EQUIPMENT_SLOT_OFFHAND

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (!e.caster.isCreature || !e.target.isPlayer)
            return;
        if (const item = it.equippedItem(e.target, offHandSlot))
        {
            it.wield(e.caster, 1, item);
            if (e.value > 0)
                it.castSpell(e.target, e.value, e.caster);
        }
    }
}

/**
 * Greater Invisibility (16380, 32811) and Phasing Invisibility (32943) on a creature (the Raging Soul, the Unseen
 * Servant, the Eyeless Watcher): unseen, it looks about it each second for whom it would fight, as the players near
 * do not see it to be noticed.
 */
@spell("spell_detect_through_invisibility_mob")
struct DetectThroughInvisibilityMob
{
    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 0 && e.target.isCreature)
            it.watchUnseen(e.target, on: true);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0 && e.target.isCreature)
            it.watchUnseen(e.target, on: false);
    }
}

/**
 * The Five Fat Finger Exploding Heart Technique (27673): its fifth wound on, the player who has walked five yards from
 * where the first struck has its heart explode (Exploding Heart, 27676), and the wounds are gone.
 */
@spell("spell_five_fat_finger_exploding_heart_technique")
struct FiveFatFingerExplodingHeartTechnique
{
    enum uint technique = 27_673, explodingHeart = 27_676, wounds = 5;
    enum float steps = 5;

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 0)
            it.setAuraLocation(e.target, technique, it.location(e.target));
    }

    void on(ref SpellContext it, const ref AuraTickEnded e)
    {
        Location from;
        if (e.effect != 0 || it.auraStacks(e.target, technique) < wounds || !it.auraLocation(e.target, technique, from))
            return;
        const now = it.location(e.target);
        const dx = now.x - from.x, dy = now.y - from.y, dz = now.z - from.z;
        if (dx * dx + dy * dy + dz * dz < steps * steps)
            return;
        it.castSpell(e.caster, explodingHeart, e.target);
        it.removeAura(e.target, technique);
    }
}

/**
 * Grand Warlock Nethekurse's Death Coil (30741) at one of his peons: its fear over and nobody fighting it, the peon
 * walks back to its place.
 */
@spell("spell_death_coil")
struct DeathCoilNethekurse
{
    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.target.isCreature && !it.inCombat(e.target))
            it.sendHome(e.target);
    }
}

/**
 * Raise Dead (34011, 34012, 34019: the Bleeding Hollow Necrolyte's; 41071: the Shadowmoon Deathshaper's): one corpse
 * of those it may raise, not one raised before (by Use Corpse).
 */
@spell("spell_raise_dead")
struct RaiseDead
{
    enum uint useCorpse = 33_985;

    void on(ref SpellContext it, const ref TargetChecked e)
    {
        it.keepAtMost(1);
        if (!e.target.isCreature || it.usedBy(e.target, useCorpse))
            it.exclude();
    }
}

/// Use Corpse (33985, Raise Dead's last effect): the corpse is raised from no more.
@spell("spell_use_corpse")
struct UseCorpse
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.target.isCreature)
            it.markUsed(e.target, it.spellId);
    }
}

/// Birth - No Visual (Instant Spawn) (40031, the Arcane Charge's and Veras's Vanish Effect's): it shows at once,
/// without the client's fade-in (`UNIT_FLAG2_DO_NOT_FADE_IN`).
@spell("spell_birth_no_visual_instant_spawn")
struct BirthNoVisualInstantSpawn
{
    enum uint doNotFadeIn = 0x20;

    void on(ref SpellContext it, const ref SpellFinished e)
    {
        it.unitFlags2(e.caster, doNotFadeIn);
    }
}

/// Gurtogg Bloodboil's Fel Rage 3 (41625) on his raging player: no Ice Block while it lasts (the Hypothermia state).
@spell("spell_fel_rage_3")
struct FelRage3
{
    enum ubyte hypothermia = 19; // AURA_STATE_HYPOTHERMIA

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 0)
            it.auraState(e.target, hypothermia, on: true);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0)
            it.auraState(e.target, hypothermia, on: false);
    }
}
