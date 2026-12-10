/**
 * 3.3.5a's class rules where 2.4.3's no longer hold (docs/wotlk-survey/class-spells-audit-2026-12-10.md, C3), mixed
 * into `dmangos.world.spells.classspells.ClassRules`. Their tooltips:
 * $(UL
 * $(LI Replenishment (57669): "Replenishes $s1% of maximum mana per 5 sec": 1%, its amount none in Spell.dbc; "up
 *   to 10 party or raid members" (its givers' tooltips), those of the least mana (patch 3.0.2's notes).)
 * $(LI Judgements of the Wise: "Your damaging Judgement spells have a $h% chance to grant the Replenishment effect
 *   ... and to immediately grant you $31930s1% of your base mana".)
 * $(LI Vampiric Touch: "causes up to 10 party or raid members to gain 1% of their maximum mana per 5 sec when you
 *   deal damage from Mind Blast".)
 * $(LI Improved Soul Leech: "Your Soul Leech effect also restores mana to you and your summoned demon equal to $s1%
 *   of maximum mana, and has a $s2% chance to grant" Replenishment.)
 * $(LI Improved Leader of the Pack: "affected targets ... heal themselves for $s1% of their total health when they
 *   critically hit with a melee or ranged attack. The healing effect cannot occur more than once every 6 sec. In
 *   addition, you gain $s2% of your maximum mana when you benefit from this heal" (3.3.5a's Leader of the Pack
 *   procs by its dummy, not 2.4.3's Dummy Trigger).)
 * $(LI Seal of Vengeance and of Corruption: "causing attacks to apply Holy Vengeance [Blood Corruption], which
 *   deals ${(0.013*$SPH+0.025*$AP)*5} additional Holy damage over $31803d ... Once stacked to $31803u times, each of
 *   the Paladin's attacks also deals $42463s1% weapon damage as additional Holy damage": each attack.)
 * $(LI Seal of Blood and of the Martyr: "All melee attacks deal ${0.48*$mw} to ${0.48*$MW} additional Holy damage,
 *   but the Paladin loses health equal to $s2% of the total damage inflicted": the swing's 48% the estimate of it.)
 * $(LI Kill Command: "increasing your pet's damage done from special attacks by ${$34027M1*3}% ... Each special
 *   attack done by the pet reduces the damage bonus by $34027s1%": three charges of 58914 on the pet
 *   (`killCommandFactor`), shown as its charges.))
 * Its names resolve where it is mixed in.
 */
module dmangos.world.spells.wotlkclassrules;

import dmangos.world.spells.caster : Caster;

/// Kill Command's (58914) on a pet striking with its special attack: its factor on the blow, a charge spent (the
/// charges the client shows).
float killCommandFactor(ref Caster caster)
{
    import dmangos.world.combat.unit : UnitKind;

    enum uint petBonus = 58_914;
    enum perStack = 20; // $34027s1 (Spell.dbc)
    if (caster.unit.kind != UnitKind.creature)
        return 1;
    auto creature = caster.unit.creature;
    auto bonus = creature.auras.find(petBonus);
    if (bonus is null)
        return 1;
    const left = bonus.charges ? bonus.charges : 1;
    const factor = 1 + perStack * cast(int) left / 100.0f;
    if (left > 1)
    {
        bonus.charges = cast(typeof(bonus.charges))(left - 1);
        creature.auras.showCharges(bonus, creature.values);
    }
    else
        creature.loseAura(bonus);
    return factor;
}

/// ditto
mixin template WotlkClassRules()
{
    import std.random : uniform01;

    private MonoTime packHealReady; /// Improved Leader of the Pack's heal: once in 6 seconds

    /**
     * Replenishment (57669) from this player: the 10 members of its group or raid here (itself among them) with the
     * least of their mana, each 1% of its maximum mana in 5 seconds (a fifth of that each second's tick).
     */
    package(dmangos.world) void replenish()
    {
        import std.algorithm.sorting : sort;
        import dmangos.world.core.defines : Power;
        import dmangos.world.spells.auras : makeAura;
        import dmangos.world.spells.casting : duration;

        enum uint replenishment = 57_669;
        enum most = 10;
        const spell = env.worldData.spells.spell(replenishment);
        if (spell is null)
            return;
        ulong[] guids = [me.state.guid];
        if (auto group = groups.of(me.state.guid))
            foreach (ref slot; group.members)
                if (slot.guid != me.state.guid)
                    guids ~= slot.guid;
        struct Member { ulong guid; float share; uint maxMana; }
        Member[] members;
        foreach (guid; guids)
            if (auto who = me.map.find(guid))
                if (who.state !is null && who.state.alive)
                    if (const maxMana = who.state.values.maxPower(Power.mana))
                        members ~= Member(guid, who.state.values.power(Power.mana) / cast(float) maxMana, maxMana);
        members.sort!((a, b) => a.share < b.share);
        const ms = duration(*spell, env.clientData, me.state.level);
        foreach (m; members[0 .. members.length < most ? $ : most])
            if (auto unit = me.map.unit(m.guid))
                if (unit.session !is null)
                    unit.session.auras.add(makeAura(spell, me.state.guid, me.state.level, ms, Yes.positive,
                        [cast(int)(m.maxMana / 500), 0, 0]));
    }

    /**
     * 3.3.5a's Molten Shields: "Causes your Fire Ward and Frost Ward spells to have a $s1% chance to reflect the warded
     * spell" (its first effect's, no dummy): the chance on `ward`. (Its Frost Warding negates the spell: no reflect.)
     */
    private int moltenShieldsChance(const(SpellInfo)* ward)
    {
        import dmangos.world.spells.casting : effectValue;

        int chance;
        if (ofFamily(ward, SpellFamily.mage, 0x8 | 0x100))
            foreach (id; [11_094u, 13_043])
                if (me.state.knowsSpell(id))
                    if (const talent = env.worldData.spells.spell(id))
                        chance = effectValue(*talent, 0, me.state.level, 0);
        return chance;
    }

    /// A dummy aura of this player's procced (`ClassRules.dummyProc`): 3.3.5a's own; true if it was one.
    private bool wotlkDummyProc(Aura aura, size_t i, const ref ProcHit hit, UnitRef other, ref Procs.ProcCast[] casts)
    {
        import dmangos.world.spells.procs : ProcEx;

        const id = aura.spell.id;
        switch (id)
        {
        case 31_876, 31_877, 31_878: // Judgements of the Wise
            enum uint wiseMana = 31_930;
            enum ulong judgement = 0x80_0000;
            if (hit.spell is null || !ofFamily(hit.spell, SpellFamily.paladin, judgement) || !hit.damage)
                return false;
            replenish();
            if (const mana = env.worldData.spells.spell(wiseMana))
                casts ~= Procs.ProcCast(wiseMana, me.state.guid,
                    CustomValues.first(cast(int)(me.state.stats.baseMana * mana.simpleValue(0) / 100)));
            return true;
        case 24_932: // Leader of the Pack: Improved Leader of the Pack's heal, by the druid's talent
            if (i != 1 || !(hit.procEx & ProcEx.criticalHit) || env.now() < packHealReady)
                return false;
            return leaderOfThePackHeal(aura, casts);
        case 31_801, 53_736, 31_892, 53_720: // the seals of Vengeance, Corruption, Blood, the Martyr
            return i == 0 && other && other.alive && sealStrike(aura, hit, other, casts);
        default:
            return false;
        }
    }

    /// Improved Leader of the Pack's heal on this player, and its druid's mana if it is the druid.
    private bool leaderOfThePackHeal(Aura aura, ref Procs.ProcCast[] casts)
    {
        import core.time : seconds;
        import dmangos.world.core.defines : Power;

        enum uint packHeal = 34_299, packMana = 68_285;
        auto druid = me.map.unit(aura.caster);
        if (!druid || druid.kind != UnitKind.player || druid.session.state is null)
            return false;
        foreach (rank; [34_300u, 34_297])
            if (druid.session.state.knowsSpell(rank))
                if (const talent = env.worldData.spells.spell(rank))
                {
                    const health = healthOf(me.unit);
                    casts ~= Procs.ProcCast(packHeal, me.state.guid,
                        CustomValues.first(health[1] * talent.simpleValue(0) / 100));
                    if (aura.caster == me.state.guid)
                        casts ~= Procs.ProcCast(packMana, me.state.guid, CustomValues.first(cast(int)(
                            me.state.values.maxPower(Power.mana) * talent.simpleValue(1) / 100)));
                    packHealReady = env.now() + 6.seconds;
                    return true;
                }
        return false;
    }

    /// A seal's blow at `other` (`wotlkDummyProc`).
    private bool sealStrike(Aura aura, const ref ProcHit hit, UnitRef other, ref Procs.ProcCast[] casts)
    {
        enum uint vengeance = 31_801, corruption = 53_736, blood = 31_892, martyr = 53_720;
        const id = aura.spell.id;
        if (id == blood || id == martyr)
        {
            enum uint bloodDamage = 31_893, martyrDamage = 53_719, bloodCost = 32_221, martyrCost = 53_718;
            enum weaponShare = 48; // "${0.48*$mw}"
            casts ~= Procs.ProcCast(id == blood ? bloodDamage : martyrDamage, other.combatGuid);
            const cost = cast(int)(hit.damage * weaponShare / 100 * aura.amount[1] / 100);
            if (cost > 0)
                casts ~= Procs.ProcCast(id == blood ? bloodCost : martyrCost, me.state.guid, CustomValues.first(cost));
            return true;
        }
        enum uint holyVengeance = 31_803, bloodCorruption = 53_742, vengeanceStrike = 42_463, corruptionStrike = 53_739;
        enum fullStacks = 5; // $31803u
        const dot = id == vengeance ? holyVengeance : bloodCorruption;
        uint stacks;
        if (auto set = aurasOf(other))
            foreach (a; set.list)
                if (a.spell.id == dot && a.caster == me.state.guid)
                    stacks = a.stacks;
        // a tick: (0.013 * holy spell power + 0.025 * attack power), its stacks each (its total five ticks')
        const tick = cast(int)(0.013f * me.spells.spellPower(1 << 1) + 0.025f * me.state.stats.attackPower);
        casts ~= Procs.ProcCast(dot, other.combatGuid, CustomValues.first(tick > 0 ? tick : 1));
        if (stacks >= fullStacks)
            casts ~= Procs.ProcCast(id == vengeance ? vengeanceStrike : corruptionStrike, other.combatGuid);
        return true;
    }

    /**
     * Improved Soul Leech, as Soul Leech heals (`casts` its heal's): mana to this warlock and its demon, and
     * Replenishment at its chance.
     */
    private void improvedSoulLeech(ref Procs.ProcCast[] casts)
    {
        enum uint selfMana = 59_117, demonMana = 59_118;
        foreach (rank; [54_118u, 54_117])
            if (auto talent = me.state.auras.find(rank))
            {
                casts ~= Procs.ProcCast(selfMana, me.state.guid, CustomValues.first(talent.amount[0]));
                if (auto pet = me.pets.ownPet)
                    casts ~= Procs.ProcCast(demonMana, pet.guid, CustomValues.first(talent.amount[0]));
                if (uniform01(me.map.random) * 100 < talent.amount[1])
                    replenish();
                return;
            }
    }

    /// This player's spell `hit` struck `victim` (`ClassRules.victimAuraProcs`): Vampiric Touch's Replenishment.
    private void wotlkVictimProcs(UnitRef victim, const ref ProcHit hit)
    {
        enum ulong mindBlast = 0x2000;
        if (hit.spell is null || !hit.damage || !ofFamily(hit.spell, SpellFamily.priest, mindBlast))
            return;
        if (auto set = aurasOf(victim))
            foreach (aura; set.list)
                if (aura.caster == me.state.guid && ofFamily(aura.spell, SpellFamily.priest, vampiricTouchFamily))
                    return replenish();
    }

    /// An aura of this player's began (`ClassRules.auraChanged`): Kill Command's three charges on its pet.
    private void wotlkAuraApplied(Aura aura)
    {
        enum uint killCommand = 34_026, petBonus = 58_914;
        enum charges = 3; // "${$34027M1*3}%"
        if (aura.spell.id != killCommand)
            return;
        if (auto pet = me.pets.ownPet)
        {
            castCustom(petBonus, pet.guid);
            if (auto bonus = pet.auras.find(petBonus))
            {
                bonus.charges = charges;
                pet.auras.showCharges(bonus, pet.values);
            }
        }
    }
}
