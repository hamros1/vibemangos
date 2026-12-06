/**
 * Gameplay cheats.
 *
 * `.cheat`: testing toggles, flight paths, exploration and aura stacks for the selected player.
 *
 * Each command's action is a function here taking first the player who typed it (`gm`); the catalog
 * (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.cheat;

import dmangos.world.gm.call;

import dmangos.world.character : Character;

import std.format : format;
import dmangos.world.gm.commands : ChatColor, colored, Nullable, OnOff;
import dmangos.world.core.defines : exploredZonesSize;
import dmangos.world.objects.updatefields : PLAYER_EXPLORED_ZONES_1;

/// `.cheat status`: which testing toggles the selected player has on.
Result handleShowCheatsCommand(GmCall gm)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    gm.ok("Testing toggles  ·  " ~ target.state.name);
    void status(string name, bool on)
    {
        const state = on ? colored(ChatColor.green, "On") : colored(ChatColor.grey, "Off");
        gm.say(name ~ "  " ~ state);
    }

    status("No cooldowns", target.gmSession.cooldownCheat);
    status("Instant casts", target.gmSession.castTimeCheat);
    status("Damage immunity", target.gmSession.godModeCheat);
    status("Free casts", target.gmSession.powerCheat);
    status("Skip area requirements", target.gmSession.triggerpassCheat);
    static if (imported!"dmangos.clientversion".isTbc)
    {
        status("Flying", target.moveOrders.flyCheat);
        if (target.moveOrders.flightSpeedCheat > 0)
            gm.say(format!"Flight speed  %2.2f"(target.moveOrders.flightSpeedCheat));
    }
    return Result.done;
}

/// `.cheat taxi <on|off>`: every flight node known, or none.
Result handleTaxiCheatCommand(GmCall gm, OnOff state)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    // The first message goes to the GM, the second to the player it is meant for.
    if (state == OnOff.on)
    {
        gm.ok(format!"%s has all taxi nodes now."(target.state.name));
        target.systemMessage(format!"%s has given you all taxi nodes."(gm.self.state.name));
    }
    else
    {
        gm.ok(format!"%s has no more taxi nodes now."(target.state.name));
        target.systemMessage(format!"%s has deleted all your taxi nodes."(gm.self.state.name));
    }
    target.state.data.taxiMask[] = state == OnOff.on ? uint.max : 0u;
    return Result.done;
}

/// `.cheat explore <on|off>`: every zone explored, or none.
Result handleExploreCheatCommand(GmCall gm, OnOff state)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
    {
        target = gm.self;
        gm.say("Targeting yourself.");
    }
    const name = target.state.name;
    // The first message goes to the GM, the second to the player it is meant for.
    if (state == OnOff.on)
    {
        gm.ok(format!"%s has explored all zones now."(name));
        target.systemMessage(format!"%s has explored all zones for you."(gm.self.state.name));
        gm.log("explored all zones for player " ~ name);
    }
    else
    {
        gm.ok(format!"%s has no more explored zones."(name));
        target.systemMessage(format!"%s has hidden all zones from you."(gm.self.state.name));
        gm.log("hid all zones for player " ~ name);
    }
    foreach (i; 0 .. exploredZonesSize)
        target.state.values.set!PLAYER_EXPLORED_ZONES_1(i, state == OnOff.on ? uint.max : 0u);
    target.flushPlayerChanges();
    return Result.done;
}

/**
 * Sets the selected player's testing flag `name` (`flag` points to it): flipped if `state` is
 * omitted, `whenOn` run when it is on. The player is told if it is not the GM.
 */
bool toggleCheat(Character gm, Nullable!OnOff state, string name, bool* delegate(Character) flag,
    void delegate(Character) whenOn = null)
{
    auto target = gm.selectedCharacter(true);
    if (target is null)
        return true;
    auto enabled = flag(target);
    *enabled = state.isNull ? !*enabled : state.get == OnOff.on;
    if (*enabled && whenOn !is null)
        whenOn(target);

    const value = *enabled ? "on" : "off";
    gm.blueSystemMessage(format!"%s: %s for %s."(name, value, target.state.name));
    if (target !is gm)
        target.greenSystemMessage(format!"%s turned %s %s."(gm.state.name, value, name));
    gm.gmLog(format!"set %s %s for %s"(name, value, target.state.name));
    return true;
}

/// `.cheat stack <spell> <stacks>`: the stack count of an aura the selected player has.
Result handleAuraStackCommand(GmCall gm, uint spell, uint stacks)
{
    if (stacks < 1 || stacks > 255)
        return Result.syntax;
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    auto auras = &target.state.auras;
    foreach (aura; auras.list)
    {
        if (aura.spell.id != spell || aura.passive || aura.channelToken)
            continue;
        aura.stacks = stacks;
        ++auras.changes;
        auras.writeSlot(aura, target.state.values);
        target.state.refreshEquipmentStats(gm.self.env.worldData);
        target.moveOrders.refreshSpeeds();
        target.flushPlayerChanges();
        gm.log(format!"set spell %s stacks to %s on %s"(spell, stacks, target.state.name));
        gm.ok(format!"Spell %s · %s stacks on %s."(spell, stacks, target.state.name));
        return Result.done;
    }
    gm.fail("Apply that spell as an ordinary aura before changing its stack count.");
    return Result.done;
}

/// `.cheat casttime [on|off]`.
Result handleCastTimeCheatCommand(GmCall gm, Nullable!OnOff state)
{
    return (gm.self.toggleCheat(state, "Instant casts", (Character c) => &c.gmSession.castTimeCheat)) ? Result.done : Result.syntax;
}

/// `.cheat cooldown [on|off]`: on, every known spell's cooldown is cleared too.
Result handleCooldownCheatCommand(GmCall gm, Nullable!OnOff state)
{
    return (gm.self.toggleCheat(state, "No cooldowns", (Character c) => &c.gmSession.cooldownCheat,
        (Character c) {
            foreach (spell; c.state.spells)
                c.spells.clearCooldownFor(spell);
        })) ? Result.done : Result.syntax;
}

/// `.cheat god [on|off]`.
Result handleGodModeCommand(GmCall gm, Nullable!OnOff state)
{
    return (gm.self.toggleCheat(state, "Damage immunity", (Character c) => &c.gmSession.godModeCheat)) ? Result.done : Result.syntax;
}

/// `.cheat fly [on|off]` (2.4.3): flying anywhere, without a flying mount or form.
Result handleFlyCheatCommand(GmCall gm, Nullable!OnOff state)
{
    gm.self.toggleCheat(state, "Flying", (Character c) => &c.moveOrders.flyCheat);
    if (auto target = gm.self.selectedCharacter(true))
        target.moveOrders.refreshMovementAuras();
    return Result.done;
}

/// `.cheat flyspeed <speed>` (2.4.3): the flight speed, in yards a second (0: its own again).
Result handleFlySpeedCheatCommand(GmCall gm, float speed)
{
    if (speed != 0 && (speed > 255 || speed < 1))
    {
        gm.fail("Incorrect value. Range is 1..255, or 0 for the normal speed.");
        return Result.done;
    }
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    target.moveOrders.flightSpeedCheat = speed;
    target.moveOrders.refreshSpeeds();
    if (speed == 0)
        gm.ok(format!"%s flies at its own speed again."(target.state.name));
    else
        gm.ok(format!"You set the flight speed of %s to %2.2f."(target.state.name, speed));
    if (target !is gm.self)
    {
        target.systemMessage(format!"%s set your flight speed to %2.2f."(gm.self.state.name, speed));
        gm.log(format!"modified flight speed of %s to %2.2f."(target.state.name, speed));
    }
    return Result.done;
}

/// `.cheat power [on|off]`.
Result handlePowerCheatCommand(GmCall gm, Nullable!OnOff state)
{
    return (gm.self.toggleCheat(state, "Free casts", (Character c) => &c.gmSession.powerCheat)) ? Result.done : Result.syntax;
}

/// `.cheat triggerpass [on|off]`.
Result handleTriggerpassCheatCommand(GmCall gm, Nullable!OnOff state)
{
    return (gm.self.toggleCheat(state, "Skip area requirements", (Character c) => &c.gmSession.triggerpassCheat)) ? Result.done : Result.syntax;
}

