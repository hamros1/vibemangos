/// The resources a creature pays to cast. Part of CreatureAI.
module dmangos.world.creatures.castpower;

import dmangos.clientversion : isWotlk;
import dmangos.world.spells.combopoints : ComboPoints;
import dmangos.world.spells.ids : ImplicitTarget;
import dmangos.world.spells : SpellInfo;

package mixin template CreatureCastPower()
{
    private enum uint mana = 0, focus = 2, energy = 3;

    /// Casters without a mana pool can cast their template's mana spells. A pet can have a focus cost, and a
    /// Wrath vehicle can pay an encounter spell's energy cost from its own power.
    private int spellPowerCost(const(SpellInfo)* spell)
    {
        import dmangos.world.spells.casting : powerCost;

        const type = spell.casting.powerType;
        if (type == mana && (me.petOwner || me.values.maxMana))
            return manaCost(spell);
        if ((type == focus && me.petOwner) || (type == energy && spendsVehicleEnergy(spell)))
            if (const maximum = me.values.maxPower(type))
                return powerCost(*spell, me.values.level, maximum, me.values.maxHealth, maximum);
        return 0;
    }

    private bool spendsVehicleEnergy(const(SpellInfo)* spell)
    {
        if (!isWotlk || !me.vehicleId || lore is null)
            return false;
        auto scripts = lore.scriptRuntime;
        return scripts !is null && scripts.rule(spell.id).paysVehicleEnergy;
    }

    private ComboPoints vehicleCombo(const(SpellInfo)* spell)
    {
        if (me.petOwner && spendsVehicleEnergy(spell))
            if (auto driver = world_.unit(me.petOwner).session)
                if (driver.pets.charmed is me)
                    return driver.spells.combo;
        return null;
    }

    private ubyte vehicleFinisherPoints(ComboPoints combos, const(SpellInfo)* spell, ulong target)
    {
        // A shield or group heal uses the current points, including when targeting the boss.
        const on = spell.implicitTargetA[0] == ImplicitTarget.enemy ? target : 0;
        return combos.forVehicle(me.guid, on);
    }

    package(dmangos.world) void addVehicleCombo(const(SpellInfo)* spell, ulong target, int value)
    {
        if (auto combos = vehicleCombo(spell))
            combos.addForVehicle(me.guid, target, value);
    }

    private bool affords(const(SpellInfo)* spell)
    {
        const cost = spellPowerCost(spell);
        return cost <= 0 || cast(uint) cost <= me.values.power(spell.casting.powerType);
    }

    private int manaCost(const(SpellInfo)* spell)
    {
        import dmangos.world.creatures.senses : levelScaledCost, spellAttrScalesWithCreatureLevel;
        import dmangos.world.spells.casting : powerCost;

        const cost = powerCost(*spell, me.values.level, me.values.maxMana, me.values.maxHealth, me.values.maxMana);
        if (!(spell.attributes & spellAttrScalesWithCreatureLevel))
            return cost;
        if (lore.clientData.tables.npcManaCostScaler.length)
            return lore.clientData.tables.npcManaCost(cost, spell.spellLevel, me.values.level);
        return levelScaledCost(cost, spell.spellLevel, me.values.level);
    }

    private void spendSpellPower(const(SpellInfo)* spell)
    {
        const cost = spellPowerCost(spell);
        if (cost <= 0)
            return;
        const type = spell.casting.powerType;
        const available = me.values.power(type);
        me.values.setPower(type, cast(uint) cost >= available ? 0 : available - cast(uint) cost);
        if (type == mana)
            manaUsedAgo = 0;
    }
}
