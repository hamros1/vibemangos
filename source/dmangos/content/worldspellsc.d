/**
 * Spell scripts of the world DB's third share (`spell_script` names from `spell_summon_black_qiraji_battle_tank` to
 * `spell_wyvern_sting_aura`) found in every version's world: the Black Qiraji Resonating Crystal's mount, Thaddius's
 * Polarity Shift and the charges it gives, the Prophet Skeram's True Fulfillment, Hazza'rah's nightmare illusions,
 * the Hakkari Shadow Hunters' Wyvern Sting, and Outland's burster worms' Submerged and Stand (tested by the classic
 * build's engine tests).
 *
 * Sources: what each spell is and does, Spell.dbc (1.12's and 2.4.3's alike; each id below is in 2.4.3's); who casts
 * it, the world DB (`creature_ai_event`, `creature_spell_list`, `item_def`) and the bosses' modules (naxxramas.d,
 * templeofahnqiraj.d); what the spell's script does beyond its record, CMaNGOS-tbc's script of that name (the
 * behaviour reference: `item_scripts.cpp`, `boss_thaddius.cpp`, `boss_skeram.cpp`, `zulgurubScripts.cpp`).
 *
 * Done otherwise: Polarity Shift gives each player a charge at random (CMaNGOS gives its second target the other
 * charge than its first: one cast's targets are not counted here); a charge's pulse that reaches a player of the same
 * charge strikes for nothing (CMaNGOS passes the player over: a player's spell is not asked of its targets here).
 */
module dmangos.content.worldspellsc;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

/**
 * Summon Black Qiraji Battle Tank (26656, the Black Qiraji Resonating Crystal's): in Ahn'Qiraj (zone and area 3428),
 * the mount that may be ridden there (25863); anywhere else, the one that may not (26655).
 */
@spell("spell_summon_black_qiraji_battle_tank") @spellIds(26_656)
struct SummonBlackQirajiBattleTank
{
    enum uint ahnQiraj = 3428, insideMount = 25_863, outsideMount = 26_655;

    /// The mount for one in the zone and the area `where`.
    static uint mountAt(const uint[2] where) pure nothrow @nogc @safe
    {
        return where[0] == ahnQiraj || where[1] == ahnQiraj ? insideMount : outsideMount;
    }

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.target)
            it.castSpell(e.target, mountAt(it.zoneAndAreaOf(e.target)), e.target, triggered: false);
    }
}

unittest
{
    assert(SummonBlackQirajiBattleTank.mountAt([3428, 3478]) == 25_863);
    assert(SummonBlackQirajiBattleTank.mountAt([1377, 3425]) == 26_655, "Silithus: the other");
}

// ---------------------------------------------------------------------------
// Naxxramas: Thaddius
// ---------------------------------------------------------------------------

/// Thaddius's charges, their pulses about their bearer, and the buff each like charge near gives.
private enum : uint
{
    positiveCharge = 28_059, negativeCharge = 28_084,
    positivePulse = 28_062, negativePulse = 28_085,
    positiveBuff = 29_659, negativeBuff = 29_660,
}

/// Polarity Shift (28089, Thaddius's): each player it reaches loses its charge and takes one of the two at random.
@spell("spell_thaddius_polarity_shift") @spellIds(28_089)
struct ThaddiusPolarityShift
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect != 0 || !e.target.isPlayer)
            return;
        it.removeAura(e.target, positiveCharge);
        it.removeAura(e.target, negativeCharge);
        it.castSpell(e.target, it.random(2) ? positiveCharge : negativeCharge, e.target);
    }
}

/**
 * Positive and Negative Charge (28059, 28084): each tick (its pulse, 28062 or 28085, struck about its bearer) the
 * bearer's buff of it (29659, 29660) is one for each other player of the same charge within the pulse's 13 yards.
 */
@spell("spell_thaddius_charge_buff") @spellIds(28_059, 28_084)
struct ThaddiusChargeBuff
{
    enum float pulseRadius = 13;

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect != 0)
            return;
        it.removeAura(e.target, positiveBuff); // the last shift's
        it.removeAura(e.target, negativeBuff);
    }

    void on(ref SpellContext it, const ref AuraTickEnded e)
    {
        if (e.effect != 1)
            return;
        const charge = it.spellId, buff = charge == positiveCharge ? positiveBuff : negativeBuff;
        EntityRef[40] near;
        uint alike;
        foreach (who; near[0 .. it.playersNear(e.target, pulseRadius, near[])])
            alike += who != e.target && it.hasAura(who, charge);
        it.removeAura(e.target, buff);
        foreach (_; 0 .. alike)
            it.castSpell(e.target, buff, e.target);
    }
}

/// A charge's pulse (28062, 28085): it strikes only those not of its charge.
@spell("spell_thaddius_charge_damage") @spellIds(28_062, 28_085)
struct ThaddiusChargeDamage
{
    /// The charge whose pulse `pulse` is.
    static uint chargeOf(uint pulse) pure nothrow @nogc @safe
    {
        return pulse == positivePulse ? positiveCharge : pulse == negativePulse ? negativeCharge : 0;
    }

    void on(ref SpellContext it, const ref EffectDamage e)
    {
        if (e.effect != 0)
            return;
        if (it.hasAura(e.target, chargeOf(it.spellId)))
            it.setAmount(0);
        else static if (isWotlk) // ("without anyone in the raid crossing the negative and positive charges")
        {
            import dmangos.content.naxxramas_feats : NaxxFeat;
            import dmangos.content.raidfeats : featMark;

            if (e.target.isPlayer)
                it.signalDungeon(e.caster, featMark, NaxxFeat.crossedCharges);
        }
    }
}

unittest
{
    assert(ThaddiusChargeDamage.chargeOf(28_062) == 28_059 && ThaddiusChargeDamage.chargeOf(28_085) == 28_084);
}

// ---------------------------------------------------------------------------
// The Temple of Ahn'Qiraj, Zul'Gurub
// ---------------------------------------------------------------------------

/// True Fulfillment (785, the Prophet Skeram's mind control): its thrall takes the fulfillment's buff too (2313).
@spell("spell_true_fulfillment") @spellIds(785)
struct TrueFulfillment
{
    enum uint fulfillmentBuff = 2313;

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 0)
            it.castSpell(e.target, fulfillmentBuff, e.target);
    }
}

/// Summon Nightmare Illusions (24728, Hazza'rah's): its second effect calls the illusions of its two kin spells
/// (24681, 24729).
@spell("spell_summon_nightmare_illusion_hazzarah") @spellIds(24_728)
struct SummonNightmareIllusionHazzarah
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect != 1)
            return;
        it.castSpell(e.caster, 24_681, EntityRef.init);
        it.castSpell(e.caster, 24_729, EntityRef.init);
    }
}

/// Wyvern Sting (24335, the Hakkari Shadow Hunters'): its sleep run out, its poison (24336) strikes the sleeper.
@spell("spell_wyvern_sting_aura") @spellIds(24_335)
struct WyvernStingAura
{
    enum uint poison = 24_336;

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0 && e.expired && e.caster)
            it.castSpell(e.caster, poison, e.target);
    }
}

/**
 * Submerged (37751): the burster worm that casts it is under the ground: its stand state the custom one, and not to be
 * touched (`npc_burster_worm`, tbcworld.d). Outland's (2.4.3), here with the scripts of every
 * version for the classic build's engine test of them (worldspelltests.d); never cast in 1.12.1.
 */
@spell("spell_submerged") @spellIds(37_751)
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
@spell("spell_stand") @spellIds(37_752)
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
