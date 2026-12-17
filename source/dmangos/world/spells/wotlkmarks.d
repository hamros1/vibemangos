/**
 * 3.3.5a's marks: hidden or harmful auras that keep a spell from being used again, or that a spell asks for (Spell.dbc's
 * `CasterAuraSpell`, `ExcludeCasterAuraSpell` and the like name them, nothing in the client's data puts them on):
 * $(UL
 * $(LI Sated (57724) and Exhaustion (57723): "those affected will become Sated and unable to benefit from Bloodlust
 *   again for $57724d".)
 * $(LI The paladin's two markers of 30 seconds: after Avenging Wrath no Divine Shield, Divine Protection, Hand of
 *   Protection or Lay on Hands on oneself (61988), after those no Avenging Wrath (61987): "Cannot be used within $61987d
 *   of being the target of ...".)
 * $(LI Demonic Circle's (62388): Teleport is ready while the circle is in its range.))
 * 61988 and 62388 are the server's own spells (`server_spell`).
 */
module dmangos.world.spells.wotlkmarks;

import std.typecons : No, Yes;

import dmangos.clientversion : isWotlk;
import dmangos.world.character : Character;
import dmangos.world.combat.unit : UnitKind, UnitRef;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.classspells : ofFamily, SpellFamily;

private enum uint wingsRefused = 61_987; // Avenging Wrath may not be used
private enum uint shieldsRefused = 61_988; // Divine Shield, ... may not
private enum uint forbearance = 25_771;
private enum ulong layOnHands = 0x8000; // (the paladin's family flag)

/// The mark that `spell` leaves on those it reached and that keeps another of it off them: Bloodlust's Sated, Heroism's
/// Exhaustion; 0 for another spell.
uint tiredMark(uint spell) pure nothrow @nogc @safe
{
    return !isWotlk ? 0 : spell == 2825 ? 57_724 : spell == 32_182 ? 57_723 : 0;
}

///
unittest
{
    assert(tiredMark(2825) == (isWotlk ? 57_724 : 0) && tiredMark(32_182) == (isWotlk ? 57_723 : 0) && !tiredMark(133));
}

/// `me`'s aura of `spell` (a mark: no effect but its presence) goes on `unit` for its time.
private void mark(Character me, uint spell, UnitRef unit)
{
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.spells.casting : duration;

    const info = me.env.worldData.spells.spell(spell);
    if (info is null || unit.kind != UnitKind.player || unit.session.state is null)
        return;
    unit.session.auras.add(makeAura(info, me.state.guid, me.state.level, duration(*info, me.env.clientData, me.state.level),
        No.positive, [0, 0, 0]));
}

/// `me`'s `spell` reached `landed`: the marks it leaves.
package void leaveMarks(Character me, const(SpellInfo)* spell, const(ulong)[] landed)
{
    enum uint avengingWrath = 31_884, invulnerable = 29; // (a mechanic)
    if (const tired = tiredMark(spell.id))
        foreach (target; landed)
            me.classRules.castCustom(tired, target);
    enum uint cobraStrikes = 53_257;
    if (spell.id == cobraStrikes) // ("your pet's next 2 special attacks": a stack each)
        if (auto buff = me.state.auras.find(cobraStrikes))
        {
            buff.stacks = spell.casting.stackAmount;
            me.state.auras.writeSlot(buff, me.state.values);
        }
    if (!ofFamily(spell, SpellFamily.paladin))
        return;
    if (spell.id == avengingWrath)
        mark(me, shieldsRefused, me.unit);
    else if (spell.casting.mechanic == invulnerable) // (Forbearance: `ClassRules.afterEffects`)
        foreach (target; landed)
            mark(me, wingsRefused, me.map.unit(target));
    else if (spell.casting.spellFamilyFlags & layOnHands)
        foreach (target; landed)
            if (target == me.state.guid)
            {
                me.classRules.castCustom(forbearance, target);
                mark(me, wingsRefused, me.unit);
            }
}

/// Lay on Hands on oneself: "If used on self, the Paladin cannot be targeted by ... self-targeted Lay on Hands again for
/// $25771d. Also cannot be used on self within $61987d of using Avenging Wrath": whether `spell` at `target` is that.
package bool layOnHandsRefused(Character me, const(SpellInfo)* spell, UnitRef target)
{
    if (!ofFamily(spell, SpellFamily.paladin, layOnHands) || (target && target.combatGuid != me.state.guid))
        return false;
    return me.state.auras.find(forbearance) !is null || me.state.auras.find(shieldsRefused) !is null;
}

/// Demonic Circle: Teleport's leave (62388) while the circle of `me`, a warlock, is in the teleport's range.
package void demonicCircleNear(Character me)
{
    import dmangos.world.spells.casting : range;

    enum uint circle = 48_018, teleport = 48_020, allowed = 62_388;
    auto had = me.state.auras.find(allowed);
    bool near;
    if (me.state.alive && me.map !is null && me.state.auras.find(circle) !is null)
        if (auto stone = me.map.findObject(me.effects.slotObject(0)))
            if (const spell = me.env.worldData.spells.spell(teleport))
            {
                const reach = range(*spell, me.env.clientData)[1];
                near = stone.position.distanceSq(me.state.position) <= reach * reach;
            }
    if (near && had is null)
        me.classRules.castCustom(allowed, me.state.guid);
    else if (!near && had !is null)
        me.auras.removeAura(had);
}

/// `me`'s own aura of `spell` goes on him as a passive, with `values`.
private void carry(Character me, const(SpellInfo)* spell, int[3] values)
{
    import dmangos.world.spells.auras : makeAura;

    auto aura = makeAura(spell, me.state.guid, me.state.level, -1, Yes.positive, values);
    aura.passive = true;
    me.auras.add(aura);
}

/**
 * The paladin's talents that give every aura of his more: "while any Aura is active" (Improved Concentration Aura),
 * "affected by any of your Auras" (Sanctified Retribution, Swift Retribution, Improved Devotion Aura). Each is a raid
 * area aura of no amount of its own (63510, 63531, 63514), which the talent's modifiers give: on while one of the
 * paladin's auras is, with the amounts of now. (Retribution Aura carries Sanctified Retribution's itself.) Aura
 * Mastery's (64364): "Causes your Concentration Aura to make all affected targets immune to Silence and Interrupt".
 */
package void auraTalents(Character me)
{
    import dmangos.world.spells.auras : Aura;
    import dmangos.world.spells.classspells : ExclusiveKind, exclusiveKind;

    static struct Extra
    {
        uint aura;
        uint[] talents;
    }

    static immutable Extra[] extras = [Extra(63_510, [20_254, 20_255, 20_256]), Extra(63_514, [20_138, 20_139, 20_140]),
        Extra(63_531, [31_869, 53_379, 53_484, 53_648])];
    enum uint retribution = 63_531, mastery = 31_821, masteryAura = 64_364, concentration = 19_746;
    enum ulong retributionFlag = 0x8;
    Aura active;
    foreach (aura; me.state.auras.list)
        if (aura.caster == me.state.guid && exclusiveKind(aura.spell) == ExclusiveKind.paladinAura)
            active = aura;

    void set(uint id, bool wanted)
    {
        const spell = me.env.worldData.spells.spell(id);
        if (spell is null)
            return;
        auto had = me.state.auras.find(id, me.state.guid);
        int[3] values;
        foreach (i; 0 .. 3)
            if (spell.effect[i])
                values[i] = me.spells.effectMod(spell, i, spell.simpleValue(i));
        if (had !is null && (!wanted || had.amount != values))
        {
            me.auras.removeAura(had);
            had = null;
        }
        if (wanted && had is null)
            carry(me, spell, values);
    }

    foreach (ref extra; extras)
    {
        bool known;
        foreach (talent; extra.talents)
            known |= me.state.knowsSpell(talent);
        set(extra.aura, known && active !is null
            && !(extra.aura == retribution && (active.spell.casting.spellFamilyFlags & retributionFlag)));
    }
    set(masteryAura, active !is null && active.spell.id == concentration && me.state.auras.find(mastery) !is null);
}

/// Titan's Grip's price: "While you have a two-handed weapon equipped in one hand, your physical damage done is reduced
/// by $49152s1%": 49152 while `me` holds two weapons, one of them two-handed.
package(dmangos.world) void titansGripPenalty(Character me)
{
    import dmangos.world.core.defines : equipmentSlotMainhand, equipmentSlotOffhand;

    enum uint penalty = 49_152, twoHandWeapon = 17; // (an inventory type)
    static if (!isWotlk)
        return;
    auto had = me.state.auras.find(penalty);
    const main = me.state.inventory.equipped(cast(ubyte) equipmentSlotMainhand);
    const off = me.state.inventory.equipped(cast(ubyte) equipmentSlotOffhand);
    const pays = me.state.titanGrip && main !is null && off !is null && main.proto !is null && off.proto !is null
        && (main.proto.inventoryType == twoHandWeapon || off.proto.inventoryType == twoHandWeapon);
    if (pays && had is null)
    {
        if (const spell = me.env.worldData.spells.spell(penalty))
            carry(me, spell, [spell.simpleValue(0), 0, 0]);
    }
    else if (!pays && had !is null)
        me.auras.removeAura(had);
}
