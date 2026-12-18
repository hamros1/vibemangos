/**
 * Auto-repeating spells (`SPELL_ATTR_EX2_AUTOREPEAT_FLAG`): Auto Shot and a wand's Shoot, cast again at the player's
 * target each time the ranged weapon is ready, until stopped. Held by the player's casting part (`Spells.autoRepeat`).
 */
module dmangos.world.spells.autorepeat;

import std.typecons : Flag, No, Yes;

import core.time : Duration;
import dmangos.protocol.spell : cancelAutoRepeat;
import dmangos.world.character : Character;
import dmangos.protocol.updatefields;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
import dmangos.world.spells.spellhandlers : Spells;

/// See the module documentation.
final class AutoRepeat
{
    import dmangos.world.combat.combathandlers : Melee;
    import dmangos.world.character.roles : peer, PlayerSelf;
    private PlayerSelf me;
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        Melee melee;
    }
    private Spells spells;

    /// The spell shot again and again; null: none.
    package(dmangos.world) const(SpellInfo)* repeating;
    private int msToShot; // until the next shot
    private enum Phase { cycling, starting, moving, retrying }
    private Phase phase;

    ///
    this(Character me, Spells spells)
    {
        this.me = me;
        this.spells = spells;
    }

    /// An auto-repeating spell (`SPELL_ATTR_EX2_AUTOREPEAT_FLAG`) cast by the client.
    static bool repeats(const(SpellInfo)* spell) pure nothrow @nogc @safe
    {
        enum uint spellAttrEx2AutoRepeat = 0x20;
        return (spell.attributesEx2 & spellAttrEx2AutoRepeat) != 0;
    }

    /// Starts shooting `spell` again and again at the player's target (the first shot after half a second).
    package(dmangos.world) SpellCastResult start(const(SpellInfo)* spell, SpellTargets targets)
    {
        const result = spells.checks.checkCast(spell, targets, No.triggered, 0, No.starting);
        if (result != SpellCastResult.ok)
        {
            spells.deliverCastResult(spell.id, result, spell);
            return result;
        }
        if (repeating !is spell || phase == Phase.cycling)
            phase = Phase.starting;
        repeating = spell;
        return SpellCastResult.ok;
    }

    /// The server stops the shooting: the client is told (`SMSG_CANCEL_AUTO_REPEAT`), or its button stays lit.
    package(dmangos.world) void stop()
    {
        if (repeating is null)
            return;
        repeating = null;
        me.deliver(cancelAutoRepeat());
    }

    /**
     * Each tick: the auto-repeating spell shoots at the player's current target whenever its time comes
     * (the ranged weapon's attack time). If movement blocks the shot when due, retry every half
     * second. Wands cancel on movement. A failed cast check also ends the repeat.
     */
    package(dmangos.world) void update(Duration elapsed)
    {
        if (repeating is null || me.state is null)
            return;
        enum uint movingCancels = 0x08; // AURA_INTERRUPT_FLAG_MOVING
        enum int windUpMs = 500, retryMs = 500;
        import dmangos.world.objects.movement : MovementFlags;

        enum uint moving = MovementFlags.forward | MovementFlags.backward | MovementFlags.strafeLeft
            | MovementFlags.strafeRight | MovementFlags.fallingFar; // not just turning
        const elapsedMs = cast(int) elapsed.total!"msecs";
        if (me.state.movement.flags & moving)
        {
            if (repeating.casting.channelInterruptFlags & movingCancels)
                return stop();
            msToShot -= elapsedMs;
            if (msToShot <= 0)
            {
                // Keep the next retry aligned with the original due time even when a tick spans it.
                msToShot = retryMs + msToShot % retryMs;
                phase = Phase.retrying;
            }
            else if (phase != Phase.retrying)
                phase = Phase.moving;
            return;
        }

        if (phase == Phase.starting || phase == Phase.moving)
        {
            // A stop before the first retry lets the wind-up overlap the remaining weapon time.
            if (phase == Phase.moving)
                msToShot -= elapsedMs;
            if (msToShot < windUpMs)
                msToShot = windUpMs;
            phase = Phase.cycling;
            return;
        }
        msToShot -= elapsedMs;
        if (msToShot > 0)
            return;
        // A cast or a channel under way holds the shot until it is done (a shot is a cast as well, and one cast goes
        // at a time: not in the middle of Steady Shot's or Aimed Shot's, nor of a channel)
        if ((spells.generic.active && spells.generic.spell !is repeating) || spells.channel.spell !is null)
        {
            msToShot = 0;
            return;
        }
        if (phase == Phase.retrying)
        {
            phase = Phase.cycling;
            msToShot = windUpMs;
            return;
        }
        const target = me.state.values.get!UNIT_FIELD_TARGET;
        if (!target)
            return stop();
        auto targets = SpellTargets(TargetFlags.unit, target);
        const result = spells.checks.checkCast(repeating, targets, No.triggered, 0, No.starting);
        if (result != SpellCastResult.ok)
        {
            // Auto Shot waits, silent, while its target is too near, too far, behind or out of sight, and shoots once it
            // is not (TrinityCore issue 15724, `Unit::_UpdateAutoRepeatSpell` keeping spell 75); a wand's stops.
            enum uint requiresWand = 0x0040_0000;
            with (SpellCastResult)
                if (!(repeating.casting.attributesEx3 & requiresWand)
                        && (result == tooClose || result == outOfRange || result == notInfront
                        || result == unitNotInfront || result == lineOfSight))
                    return;
            spells.deliverCastResult(repeating.id, result, repeating);
            return stop();
        }
        const spell = repeating;
        if (!spells.hasAmmoFor(spell))
        {
            spells.deliverCastResult(spell.id, SpellCastResult.noAmmo, spell);
            repeating = null;
            return;
        }
        spells.castSpell(spell, targets, Yes.triggered, 0);
        spells.takeAmmo(spell);
        // A ranged attack that went: the target's auras that proc on it if a player (the shooter's procced as it
        // struck: `spellHitProcs`).
        {
            import dmangos.world.spells.aurahandlers : ProcFlag;

            if (auto other = melee.playerOnMap(target))
                other.auras.procAuras(ProcFlag.takeRangedAttack, me.unit);
        }
        msToShot = cast(int) me.state.values.get!UNIT_FIELD_RANGEDATTACKTIME + cast(int) spell.recoveryTime;
    }
}
