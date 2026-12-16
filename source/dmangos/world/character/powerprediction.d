/// The power regeneration state a 3.3.5a client uses to predict its next point.
module dmangos.world.character.powerprediction;

import std.algorithm.comparison : max, min;

import dmangos.clientversion : isWotlk;
import dmangos.world.core.defines : Power, deathKnight, runicPower;
import dmangos.world.objects.updatefields;
import dmangos.world.spells.auras : AuraType;

mixin template WrathPowerPrediction()
{
    package(dmangos.world) bool powerRegenBlocked(Power power) const
    {
        return isWotlk && (values.getByte!PLAYER_FIELD_BYTES2(2) & (1u << power)) != 0;
    }

    static if (isWotlk)
    {
        private float manaRegenRate = 1, energyRegenRate = 1, rageDecayRate = 1;

        package(dmangos.world) void configurePowerPrediction(float manaRate, float energyRate, float rageLoss)
        {
            manaRegenRate = manaRate;
            energyRegenRate = energyRate;
            rageDecayRate = rageLoss;
            setPowerRegenFields();
        }

        /// Wrath adds these modifiers to its base rates (`CGUnit::GetPowerRegen`).
        private void setPowerRegenFields()
        {
            enum uint regeneratePower = 0x800;
            values.addFlags!UNIT_FIELD_FLAGS_2(regeneratePower);
            // CGUnit_C::DoPowerRegen reads the third byte of PLAYER_FIELD_BYTES2 as a power mask.
            ubyte blocked;
            foreach (aura; auras.list)
                foreach (i; 0 .. 3)
                    if ((aura.effects & (1u << i)) && aura.type(i) == AuraType.preventPowerRegen)
                        blocked |= cast(ubyte)aura.misc(i);
            values.setByte!PLAYER_FIELD_BYTES2(2, blocked);
            const perFive = (auras.totalByMisc(AuraType.modPowerRegen, Power.mana) + stats.manaPer5) / 5.0f;
            const spirit = spiritManaPerSecond() * powerRegenFactor(Power.mana);
            const kept = min(max(auras.total(AuraType.modManaRegenInterrupt), 0), 100);
            float[7] rates = 0, interrupted = 0;
            rates[Power.mana] = (perFive + spirit) * manaRegenRate;
            interrupted[Power.mana] = (perFive + spirit * kept / 100.0f) * manaRegenRate;
            rates[Power.energy] = interrupted[Power.energy] = 10 * energyRegenRate * powerRegenFactor(Power.energy) - 10;
            rates[Power.rage] = 12.5f - 12.5f * rageDecayRate * powerRegenFactor(Power.rage);
            if (data.classId == deathKnight)
                rates[runicPower] = -15 + 12.5f; // server decay minus the client's base decay, in tenths
            foreach (i; 0 .. rates.length)
            {
                values.set!UNIT_FIELD_POWER_REGEN_FLAT_MODIFIER(i, rates[i]);
                values.set!UNIT_FIELD_POWER_REGEN_INTERRUPTED_FLAT_MODIFIER(i, interrupted[i]);
            }
        }
    }
}
