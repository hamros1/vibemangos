/**
 * Spells, auras and combat for game masters: an aura put on without a cast (`.aura`), one taken off (`.unaura`),
 * the selected player's auras listed (`.auras`), one spell's cooldown cleared (`.cooldown`), and a player taken out
 * of combat (`.combatstop`).
 *
 * Each command is a function here taking a `GmCall` (`dmangos.world.gm.call`); the services it uses are its
 * parameters. The catalog (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.spellcommands;

import std.typecons : Flag, No, Yes;

import std.format : format;

import dmangos.world.character : PlayerDirectory;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.gm.call;
import dmangos.world.gm.commands;

/// `.aura <spell-id>`: the spell's auras on the selected player, as if it cast it on itself (triggered: no cost).
@needs(Target.playerOrSelf)
Result handleAuraCommand(GmCall gm, WorldData worldData, uint spellId)
{
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;

    const spell = worldData.spells.spell(spellId);
    if (spell is null)
    {
        gm.fail(format!"No spell %s."(spellId));
        return Result.done;
    }
    auto target = gm.target;
    target.spells.castSpell(spell, SpellTargets(TargetFlags.self, target.state.guid), Yes.triggered, 0);
    gm.ok(format!"%s has %s (%s) now."(target.state.name, spell.casting.name, spellId));
    if (!gm.onSelf)
        gm.log(format!"applied aura %s to %s"(spellId, target.state.name));
    return Result.done;
}

/// `.unaura <spell-id>`: the selected player's aura of the spell taken off.
@needs(Target.playerOrSelf)
Result handleUnauraCommand(GmCall gm, uint spellId)
{
    auto target = gm.target;
    auto aura = target.state.auras.find(spellId);
    if (aura is null)
    {
        gm.fail(format!"%s has no aura of spell %s."(target.state.name, spellId));
        return Result.done;
    }
    target.auras.removeAura(aura);
    gm.ok(format!"Removed %s (%s) from %s."(aura.spell.casting.name, spellId, target.state.name));
    if (!gm.onSelf)
        gm.log(format!"removed aura %s from %s"(spellId, target.state.name));
    return Result.done;
}

/// `.auras`: the selected player's auras: each spell, its stacks and the time left.
@needs(Target.playerOrSelf)
Result handleListAurasCommand(GmCall gm)
{
    auto target = gm.target;
    gm.ok(format!"Auras of %s"(target.state.name));
    size_t count;
    foreach (aura; target.state.auras.list)
    {
        ++count;
        const left = aura.duration <= 0 ? "" : format!", %s s left"(aura.duration / 1000);
        gm.info(format!"%s: %s%s%s%s"(aura.spell.id, aura.spell.casting.name,
            aura.stacks > 1 ? format!" x%s"(aura.stacks) : "", aura.passive ? " (passive)" : "", left));
    }
    if (count == 0)
        gm.say("None.");
    return Result.done;
}

/// `.cooldown <spell-id>`: one spell's cooldown of the selected player cleared.
@needs(Target.playerOrSelf)
Result handleClearCooldownCommand(GmCall gm, uint spellId)
{
    auto target = gm.target;
    target.spells.cooldowns.clear(spellId);
    gm.ok(format!"Cleared the cooldown of spell %s for %s."(spellId, target.state.name));
    return Result.done;
}

/// `.combatstop`: the selected player out of combat at once.
@needs(Target.playerOrSelf)
Result handleCombatStopCommand(GmCall gm)
{
    auto target = gm.target;
    target.melee.leaveCombatNow();
    gm.ok(format!"%s is out of combat."(target.state.name));
    if (!gm.onSelf)
        gm.log(format!"took %s out of combat"(target.state.name));
    return Result.done;
}

/// The game masters' `Freeze` (9454): stunned until it is taken off, across logouts.
private enum uint spellGmFreeze = 9454;

/// `.freeze`: the selected player stunned until `.unfreeze`.
@needs(Target.otherPlayer)
Result handleFreezeCommand(GmCall gm, WorldData worldData)
{
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;

    auto target = gm.target;
    const spell = worldData.spells.spell(spellGmFreeze);
    if (spell is null)
        return Result.done;
    target.spells.castSpell(spell, SpellTargets(TargetFlags.self, target.state.guid), Yes.triggered, 0);
    gm.ok(format!"%s is frozen."(target.state.name));
    target.redSystemMessage(format!"%s froze you."(gm.name));
    gm.log(format!"froze %s"(target.state.name));
    return Result.done;
}

/// `.unfreeze`: the selected player's freeze taken off.
@needs(Target.player)
Result handleUnfreezeCommand(GmCall gm)
{
    auto target = gm.target;
    auto aura = target.state.auras.find(spellGmFreeze);
    if (aura is null)
    {
        gm.fail(format!"%s is not frozen."(target.state.name));
        return Result.done;
    }
    target.auras.removeAura(aura);
    gm.ok(format!"%s is free again."(target.state.name));
    target.blueSystemMessage(format!"%s unfroze you."(gm.name));
    gm.log(format!"unfroze %s"(target.state.name));
    return Result.done;
}

/// `.listfreeze`: the players on this node who are frozen.
Result handleListFreezeCommand(GmCall gm, PlayerDirectory players)
{
    size_t count;
    foreach (other; players.onlinePlayers)
        if (other.state !is null && other.state.auras.find(spellGmFreeze) !is null)
        {
            gm.info(other.state.name);
            ++count;
        }
    if (count == 0)
        gm.say("Nobody is frozen.");
    return Result.done;
}
