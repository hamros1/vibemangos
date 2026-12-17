/**
 * 3.3.5a: what a pet's talents, and its owner's glyphs, do with the pet's spells (Spell.dbc: dummies; their tooltips are
 * quoted where they are done): Guard Dog, Silverback, Improved Cower, Feeding Frenzy, Last Stand, Carrion Feeder, Heart
 * of the Phoenix, Glyph of Succubus; and the Death Knight's Dancing Rune Weapon.
 */
module dmangos.world.creatures.petrules;

import dmangos.clientversion : isTbc, isWotlk;
import dmangos.world.character : Character;
import dmangos.world.combat.unit : UnitKind, UnitRef;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.creatures.eventai : castTriggered;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.auras : AuraType;
import dmangos.world.spells.classspells : CustomValues;

/// A Death Knight's Dancing Rune Weapon.
enum uint npcRuneWeapon = 27_893;

/// What the pet's talent `second` (its second rank) or `first` says; 0 without either.
private int rankOf(Creature pet, uint first, uint second)
{
    foreach (id; [second, first])
        if (pet.petData !is null && pet.ai !is null && pet.petData.knows(id))
            if (const talent = pet.ai.known.worldData.spells.spell(id))
                return talent.simpleValue(0);
    return 0;
}

/// Whether `spell` is a hunter pet's Growl (its ranks: a threat effect and nothing else).
private bool isGrowl(const(SpellInfo)* spell) pure nothrow @nogc @safe
{
    switch (spell.id)
    {
    case 2649, 14_916, 14_917, 14_918, 14_919, 14_920, 14_921, 27_047, 61_676: return true;
    default: return false;
    }
}

/// `threat` of `pet`'s `spell`, with Guard Dog's: "Your pet's Growl generates $s1% additional threat".
float petThreat(Creature pet, const(SpellInfo)* spell, float threat)
{
    if (!isWotlk || pet is null || pet.petData is null || !isGrowl(spell))
        return threat;
    return threat * (1 + rankOf(pet, 53_178, 53_179) / 100.0f);
}

/// Feeding Frenzy: "Your pet does $s1% additional damage to targets with less than 35% health": its factor at `victim`.
float feedingFrenzy(Creature pet, UnitRef victim)
{
    if (!isWotlk || pet.petData is null || !victim || victim.healthPercent >= 35)
        return 1;
    return 1 + rankOf(pet, 53_511, 53_512) / 100.0f;
}

/// The factor on the blows of `pet` at `victim`: Feeding Frenzy's, and Brambles' "damage done by your Treants increased by
/// $s3%".
float strikeFactor(Creature pet, UnitRef victim)
{
    enum uint treant = 1964;
    float factor = feedingFrenzy(pet, victim);
    if (isWotlk && pet.template_.entry == treant && pet.guardianOwner && pet.map !is null)
        if (auto druid = cast(Character) pet.map.find(pet.guardianOwner))
            if (druid.state !is null)
                foreach (rank; [16_836u, 16_839, 16_840])
                    if (auto brambles = druid.state.auras.find(rank))
                        factor *= 1 + brambles.amount[2] / 100.0f;
    return factor;
}

/// The amounts of `pet`'s own `spell` with its talents: Improved Cower's "The movement speed penalty of your pet's Cower
/// is reduced by $s1%".
void petAuraValues(Creature pet, const(SpellInfo)* spell, ref int[3] values)
{
    enum uint cower = 1742;
    if (isWotlk && spell.id == cower && pet !is null)
        values[1] = values[1] * (100 + rankOf(pet, 53_180, 53_181)) / 100; // (its amounts negative)
}

/// `pet`'s `spell` was done and reached `target`: Guard Dog's happiness ("and 10% of its total happiness"), Silverback's
/// heal ("also heals it for $s1% of its total health"), and the succubus's glyph.
void petSpellLanded(Creature pet, const(SpellInfo)* spell, UnitRef target)
{
    import dmangos.world.spells.glyphs : seductionCleanses;

    enum uint happier = 54_445, seduction = 6358;
    static immutable uint[2] heals = [62_800, 62_801];
    if (!isWotlk || !pet.petOwner || pet.map is null)
        return;
    if (spell.id == seduction)
    {
        if (auto owner = cast(Character) pet.map.find(pet.petOwner))
            seductionCleanses(owner, target);
        return;
    }
    if (!isGrowl(spell))
        return;
    auto spells = pet.ai.known.worldData.spells;
    if (rankOf(pet, 53_178, 53_179))
        pet.ai.castSpell(spells.spell(happier), pet.guid, castTriggered);
    if (const rank = rankOf(pet, 62_764, 62_765))
        pet.ai.castSpell(spells.spell(heals[rank > 1]), pet.guid, castTriggered);
}

/**
 * A pet's dummy effect; whether it was one of these: Last Stand ("temporarily gains 30% of its maximum health for
 * $53479d"), Carrion Feeder ("can generate health and happiness by eating a corpse": 54045, as long as one lies near).
 */
bool petDummy(Creature pet, const(SpellInfo)* spell)
{
    enum uint lastStand = 53_478, lastStandHealth = 53_479, carrionFeeder = 54_044, eats = 54_045;
    if (!isWotlk || pet is null || !pet.petOwner)
        return false;
    auto spells = pet.ai.known.worldData.spells;
    if (spell.id == lastStand)
        pet.ai.castSpell(spells.spell(lastStandHealth), pet.guid, castTriggered,
            CustomValues.first(cast(int)(pet.values.maxHealth * 30UL / 100)));
    else if (spell.id == carrionFeeder)
    {
        if (hasCarrion(pet))
            pet.ai.castSpell(spells.spell(eats), pet.guid, castTriggered);
    }
    else
        return false;
    return true;
}

/// Whether a corpse to eat lies by `pet`: "Will not work on the remains of elemental or mechanical creatures".
private bool hasCarrion(Creature pet)
{
    enum uint elemental = 4, mechanical = 9;
    enum float reach = 5;
    foreach (other; pet.map.creaturesNear(pet.position, reach))
        if (!other.alive && other !is pet && other.template_.creatureType != elemental && other.template_.creatureType != mechanical)
            return true;
    return false;
}

/// Heart of the Phoenix: "When your pet dies, it will miraculously return to life with full health".
enum uint heartOfThePhoenix = 55_709;

/**
 * Dancing Rune Weapon comes for `owner`: "a second rune weapon that fights on its own ..., doing the same attacks as the
 * Death Knight but for 50% reduced damage" (49028's tooltip): the owner's weapon in its hand, its blows and its attack
 * power, halved by 51906's third effect; it goes for `enemy`. (Its model and its auras: TrinityCore 3.3.5's script.)
 */
void runeWeaponComes(Creature weapon, Character owner, ulong enemy)
{
    import std.typecons : Yes;
    import dmangos.world.core.defines : equipmentSlotMainhand;
    import dmangos.world.spells.auras : makeAura;

    enum uint carriesWeapon = 11_686, dances = 53_160, halved = 51_906;
    const held = owner.state.inventory.equipped(equipmentSlotMainhand);
    if (held !is null)
    {
        weapon.values.setDisplayId(carriesWeapon);
        weapon.setVirtualItem(0, weapon.ai.known.virtualItem(held.entry));
    }
    weapon.values.mainHandAttackTime = owner.state.stats.attackTime[0];
    weapon.values.setMainHand(owner.state.stats.attackPower, owner.state.values.mainHandBlows);
    const spells = weapon.ai.known.worldData.spells;
    if (const half = spells.spell(halved))
    {
        bool isNew;
        weapon.receiveAura(makeAura(half, weapon.guid, weapon.values.level, -1, Yes.positive,
            [0, 0, half.simpleValue(2)]), isNew);
    }
    weapon.ai.castSpell(spells.spell(dances), weapon.guid, castTriggered);
    if (enemy)
    {
        auto foe = weapon.ai.combatTarget(enemy);
        if (foe.alive)
            weapon.ai.attackedBy(foe);
    }
}

/// `owner` struck `enemy` with `spell` while its rune weapon dances: the weapon does the same at the one it fights.
/// (Which of its spells: the diseases' strikes, Death Coil and Icy Touch, TrinityCore 3.3.5's list.)
bool runeWeaponCopies(Character owner, const(SpellInfo)* spell, UnitRef enemy)
{
    import dmangos.world.spells.classspells : ofFamily, SpellFamily;

    enum ulong plagueStrike = 0x1, icyTouch = 0x2, deathStrike = 0x10, deathCoil = 0x2000, bloodStrike = 0x40_0000,
        heartStrike = 0x100_0000, obliterate = 0x2_0000_0000_0000, runeStrike = 0x2000_0000_0000_0000;
    enum uint offHand = 0x100_0000; // (AttributesEx3: Threat of Thassarian's)
    if (spell is null || !enemy || (spell.casting.attributesEx3 & offHand) || !ofFamily(spell, SpellFamily.deathKnight,
            plagueStrike | icyTouch | deathStrike | deathCoil | bloodStrike | heartStrike | obliterate | runeStrike))
        return false;
    foreach (g; owner.guardians.ownGuardians())
        if (g.template_.entry == npcRuneWeapon && g.ai !is null && g.ai.currentVictim == enemy.combatGuid)
        {
            g.ai.castSpell(spell, enemy.combatGuid, castTriggered);
            return true;
        }
    return false;
}
