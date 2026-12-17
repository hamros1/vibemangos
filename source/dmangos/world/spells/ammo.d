/**
 * What a ranged shot uses up and what it shows: its ammunition, or a thrown weapon (`Spells.hasAmmoFor`,
 * `Spells.takeAmmo`; 3.3.5a's projectile in the spell packets).
 */
module dmangos.world.spells.ammo;

import dmangos.clientversion : isTbc;
import dmangos.protocol.spell : SpellAmmo;
import dmangos.world.character : Character;
import dmangos.world.core.defines : equipmentSlotRanged, InventoryType;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.updatefields : PLAYER_AMMO_ID;
import dmangos.world.spells : SpellInfo;

/// 3.3.5a: whether an aura of `me`'s keeps `spell`'s ammunition (`SPELL_AURA_NO_AMMO_USED`, 274, by its class mask:
/// Lock and Load: "and do not consume ammo"; Wild Quiver's shot).
bool ammoKept(Character me, const(SpellInfo)* spell)
{
    import dmangos.world.spells.checks : maskAuraOver;
    import dmangos.world.spells.ids : AuraType;

    foreach (aura; me.state.auras.list)
        foreach (k; 0 .. 3)
            if (maskAuraOver(aura, k, AuraType.noAmmoUsed, spell))
                return true;
    return false;
}

/// Thori'dal, 2.4.3's and 3.3.5a's bow: "generates magical arrows when the bow string is drawn. Does not use ammo."
bool ammoless(Character me)
{
    import dmangos.clientversion : isTbc;

    enum uint requiresNoAmmo = 46_699;
    return isTbc && me.state.auras.find(requiresNoAmmo) !is null;
}

/**
 * What a shot of `spell` (a spell of the ranged slot, `SPELL_ATTR_RANGED`) uses up: with a bow, gun or
 * crossbow, one of the ammunition set (`PLAYER_AMMO_ID`); with a thrown weapon that stacks, one of it.
 * False if it uses nothing.
 */
bool ammoFor(Character me, const(SpellInfo)* spell, out uint entry)
{
    enum uint itemClassWeapon = 2, bow = 2, gun = 3, crossbow = 18;
    if (!spell.usesRangedSlot || ammoless(me))
        return false;
    const weapon = me.state.inventory.equipped(equipmentSlotRanged);
    if (weapon is null || weapon.proto is null)
        return false;
    if (weapon.proto.inventoryType == InventoryType.thrown)
    {
        if (weapon.proto.stackable <= 1)
            return false; // one that does not stack is not used up (it would wear instead)
        entry = weapon.proto.entry;
        return true;
    }
    const sub = weapon.proto.subClass;
    if (weapon.proto.itemClass != itemClassWeapon || (sub != bow && sub != gun && sub != crossbow))
        return false;
    entry = me.state.values.get!PLAYER_AMMO_ID;
    return true;
}

/**
 * 2.4.3 and 3.3.5a: the projectile a shot of `spell` shows: a thrown weapon's own, else the ammunition's (as
 * `ammoFor`); none for a spell not of the ranged slot, and in 1.12 (OregonCore and TrinityCore 3.3.5
 * `WriteAmmoToPacket`).
 */
SpellAmmo ammoShown(Character me, const WorldData world, const(SpellInfo)* spell)
{
    static if (isTbc)
    {
        if (!spell.usesRangedSlot)
            return SpellAmmo.init;
        const weapon = me.state.inventory.equipped(equipmentSlotRanged);
        if (weapon is null || weapon.proto is null)
            return SpellAmmo.init;
        if (weapon.proto.inventoryType == InventoryType.thrown)
            return SpellAmmo(weapon.proto.displayId, weapon.proto.inventoryType);
        uint entry;
        if (ammoFor(me, spell, entry))
            if (const ammo = entry in world.items)
                return SpellAmmo(ammo.displayId, ammo.inventoryType);
    }
    return SpellAmmo.init;
}
