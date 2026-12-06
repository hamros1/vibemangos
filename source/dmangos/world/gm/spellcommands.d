/**
 * Spells, auras and combat for game masters: an aura put on without a cast (`.aura`), one taken off (`.unaura`),
 * the selected player's auras listed (`.auras`), one spell's cooldown cleared (`.cooldown`), and a player taken out
 * of combat (`.combatstop`).
 *
 * Each command's action is a function here taking first the player who typed it (`gm`); the catalog
 * (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.spellcommands;

import std.format : format;

import dmangos.world.character : Character;
import dmangos.world.gm.commands;

/// The selected player (oneself without a selection), told when there is none.
private Character targetOf(Character gm)
{
    auto target = gm.selectedCharacter(true);
    return target is null ? gm : target;
}

/// `.aura <spell-id>`: the spell's auras on the selected player, as if it cast it on itself (triggered: no cost).
bool handleAuraCommand(Character gm, uint spellId)
{
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;

    const spell = gm.env.worldData.spells.spell(spellId);
    if (spell is null)
    {
        gm.redSystemMessage(format!"No spell %s."(spellId));
        return true;
    }
    auto target = gm.targetOf();
    target.spells.castSpell(spell, SpellTargets(TargetFlags.self, target.state.guid), true, 0);
    gm.greenSystemMessage(format!"%s has %s (%s) now."(target.state.name, spell.casting.name, spellId));
    if (target !is gm)
        gm.gmLog(format!"applied aura %s to %s"(spellId, target.state.name));
    return true;
}

/// `.unaura <spell-id>`: the selected player's aura of the spell taken off.
bool handleUnauraCommand(Character gm, uint spellId)
{
    auto target = gm.targetOf();
    auto aura = target.state.auras.find(spellId);
    if (aura is null)
    {
        gm.redSystemMessage(format!"%s has no aura of spell %s."(target.state.name, spellId));
        return true;
    }
    target.auras.removeAura(aura);
    gm.greenSystemMessage(format!"Removed %s (%s) from %s."(aura.spell.casting.name, spellId, target.state.name));
    if (target !is gm)
        gm.gmLog(format!"removed aura %s from %s"(spellId, target.state.name));
    return true;
}

/// `.auras`: the selected player's auras: each spell, its stacks and the time left.
bool handleListAurasCommand(Character gm)
{
    auto target = gm.targetOf();
    gm.greenSystemMessage(format!"Auras of %s"(target.state.name));
    size_t count;
    foreach (aura; target.state.auras.list)
    {
        ++count;
        const left = aura.duration <= 0 ? "" : format!", %s s left"(aura.duration / 1000);
        gm.blueSystemMessage(format!"%s: %s%s%s%s"(aura.spell.id, aura.spell.casting.name,
            aura.stacks > 1 ? format!" x%s"(aura.stacks) : "", aura.passive ? " (passive)" : "", left));
    }
    if (count == 0)
        gm.systemMessage("None.");
    return true;
}

/// `.cooldown <spell-id>`: one spell's cooldown of the selected player cleared.
bool handleClearCooldownCommand(Character gm, uint spellId)
{
    auto target = gm.targetOf();
    target.spells.clearCooldownFor(spellId);
    gm.greenSystemMessage(format!"Cleared the cooldown of spell %s for %s."(spellId, target.state.name));
    return true;
}

/// `.combatstop`: the selected player out of combat at once.
bool handleCombatStopCommand(Character gm)
{
    auto target = gm.targetOf();
    target.melee.leaveCombatNow();
    gm.greenSystemMessage(format!"%s is out of combat."(target.state.name));
    if (target !is gm)
        gm.gmLog(format!"took %s out of combat"(target.state.name));
    return true;
}

/// The game masters' `Freeze` (9454): stunned until it is taken off, across logouts.
private enum uint spellGmFreeze = 9454;

/// `.freeze`: the selected player stunned until `.unfreeze`.
bool handleFreezeCommand(Character gm)
{
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;

    auto target = gm.selectedCharacter(false);
    if (target is null || target is gm)
    {
        gm.redSystemMessage("Select another player.");
        return true;
    }
    const spell = gm.env.worldData.spells.spell(spellGmFreeze);
    if (spell is null)
        return true;
    target.spells.castSpell(spell, SpellTargets(TargetFlags.self, target.state.guid), true, 0);
    gm.greenSystemMessage(format!"%s is frozen."(target.state.name));
    target.redSystemMessage(format!"%s froze you."(gm.state.name));
    gm.gmLog(format!"froze %s"(target.state.name));
    return true;
}

/// `.unfreeze`: the selected player's freeze taken off.
bool handleUnfreezeCommand(Character gm)
{
    auto target = gm.selectedCharacter(false);
    if (target is null)
        return true;
    auto aura = target.state.auras.find(spellGmFreeze);
    if (aura is null)
    {
        gm.redSystemMessage(format!"%s is not frozen."(target.state.name));
        return true;
    }
    target.auras.removeAura(aura);
    gm.greenSystemMessage(format!"%s is free again."(target.state.name));
    target.blueSystemMessage(format!"%s unfroze you."(gm.state.name));
    gm.gmLog(format!"unfroze %s"(target.state.name));
    return true;
}

/// `.listfreeze`: the players on this node who are frozen.
bool handleListFreezeCommand(Character gm)
{
    size_t count;
    foreach (other; gm.players.onlinePlayers)
        if (other.state !is null && other.state.auras.find(spellGmFreeze) !is null)
        {
            gm.blueSystemMessage(other.state.name);
            ++count;
        }
    if (count == 0)
        gm.systemMessage("Nobody is frozen.");
    return true;
}
