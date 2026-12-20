/// Hunter's Mark ends on its caster's death in Classic (1.2.1 patch notes and VMaNGOS's Unit death handling).
module dmangos.world.spells.huntermarks;

import dmangos.clientversion : byVersion;
import dmangos.world.core.huntermarklifetimes : HunterMarkLifetimes;
import dmangos.world.objects : isPlayerGuid;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.auras : Aura, AuraType;

package(dmangos.world):

enum bool tracksHunterLifetime = byVersion!(1, 0, 0);

bool hunterMark(const ref SpellInfo spell, ulong caster)
{
    import std.algorithm.searching : canFind;

    enum uint hunterFamily = 9, markFamilyFlag = 0x400;
    return tracksHunterLifetime && isPlayerGuid(caster) && spell.casting.spellFamilyName == hunterFamily
        && (spell.casting.spellFamilyFlags & markFamilyFlag) && spell.casting.applyAuraName[].canFind(AuraType.modStalked);
}

/// Whether the caster died after applying this mark. When loading or applying, require a current reading.
bool hunterMarkEnded(HunterMarkLifetimes lifetimes, const ref SpellInfo spell, ulong caster, uint life, bool refresh = false)
{
    if (!hunterMark(spell, caster))
        return false;
    uint current;
    if (lifetimes.readLife(cast(uint) caster, current, refresh))
        return current != life;
    return refresh; // do not admit an unverified mark; retry checks on an active one
}

Aura[] endedHunterMarks(HunterMarkLifetimes lifetimes, Aura[] auras)
{
    Aura[] ended;
    foreach (aura; auras)
        if (hunterMarkEnded(lifetimes, *aura.spell, aura.caster, aura.casterLife))
            ended ~= aura;
    return ended;
}
