/**
 * A player's combo points: built on one target by Sinister Strike and the like, spent by finishing moves
 * (1.12's rogue and druid in cat form). Held by the player's casting part (`Spells.combo`).
 */
module dmangos.world.spells.combopoints;

import dmangos.clientversion : isTbc;
import dmangos.protocol.spell : updateComboPoints;
import dmangos.world.character : Character;
import dmangos.protocol.updatefields;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.ids : AuraType;

/// See the module documentation.
final class ComboPoints
{
    import dmangos.world.spells.aurahandlers : PlayerAuras;
    import dmangos.world.character.roles : peer, PlayerSelf;
    private PlayerSelf me;
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        PlayerAuras auras;
    }

    /// The points (0 to 5) on `target`.
    package(dmangos.world) ubyte points;
    package(dmangos.world) ulong target; /// ditto
    /// The points the finishing move being cast spends: they set its value and its duration.
    package(dmangos.world) ubyte spending;

    private bool droppingRetained; // the retaining auras go because the points changed: they keep their points
    private ulong vehicle, vehicleTarget;
    private ubyte vehiclePoints;

    ///
    this(Character me)
    {
        this.me = me;
    }

    /// Whether `spell` is a finishing move, which uses the points (`SPELL_ATTR_EX_FINISHING_MOVE_DAMAGE`, `_DURATION`).
    static bool usedBy(const ref SpellInfo spell) pure nothrow @nogc @safe
    {
        enum uint finishingDamage = 0x00100000, finishingDuration = 0x00400000;
        return (spell.attributesEx & (finishingDamage | finishingDuration)) != 0;
    }

    /// Adds `count` points on `on` (CMaNGOS's `Unit::AddComboPoints`): to those already there if they are on the
    /// same target, else they start again on it. Never more than five.
    package(dmangos.world) void add(ulong on, int count)
    {
        if (count == 0 || on == 0)
            return;
        dropRetained();
        const now = on == target ? points + count : count;
        target = on;
        points = cast(ubyte)(now < 0 ? 0 : now > 5 ? 5 : now);
        send();
    }

    /// The points are spent (or lost).
    package(dmangos.world) void clear()
    {
        if (target == 0)
            return;
        dropRetained();
        points = 0;
        send();
        target = 0;
    }

    package(dmangos.world) void setVehicle(ulong guid)
    {
        vehicle = guid;
        vehicleTarget = 0;
        vehiclePoints = 0;
        send();
    }

    package(dmangos.world) ubyte forVehicle(ulong guid, ulong on)
    {
        return guid == vehicle && (!on || on == vehicleTarget) ? vehiclePoints : 0;
    }

    package(dmangos.world) void addForVehicle(ulong guid, ulong on, int count)
    {
        if (guid != vehicle || !on || count <= 0)
            return;
        const total = (on == vehicleTarget ? vehiclePoints : 0) + count;
        vehicleTarget = on;
        vehiclePoints = cast(ubyte)(total > 5 ? 5 : total);
        send();
    }

    package(dmangos.world) void spendForVehicle(ulong guid)
    {
        if (guid != vehicle)
            return;
        vehiclePoints = 0;
        vehicleTarget = 0;
        send();
    }

    /// A retaining aura ran out (`AURA_REMOVE_BY_EXPIRE`): the points it kept go.
    package(dmangos.world) void retainedExpired(int kept)
    {
        if (!droppingRetained && target && kept > 0)
            add(target, -kept);
    }

    /**
     * Premeditation's points (`SPELL_AURA_RETAIN_COMBO_POINTS`) are kept once others are added or they are spent:
     * its aura goes then without taking them back (CMaNGOS's `Unit::AddComboPoints`). When it expires, it takes them.
     */
    private void dropRetained()
    {
        droppingRetained = true;
        scope (exit)
            droppingRetained = false;
        foreach (aura; me.state.auras.list.dup)
            if (aura.has(AuraType.retainComboPoints))
                auras.removeAura(aura);
    }

    /// Tells the client the points: 2.4.3 in a packet, 1.12 in the player's fields.
    private void send()
    {
        const shownTarget = vehicle ? vehicleTarget : target;
        const shownPoints = vehicle ? vehiclePoints : points;
        static if (isTbc)
            me.deliver(updateComboPoints(shownTarget, shownPoints));
        else
        {
            me.state.values.set!PLAYER__FIELD_COMBO_TARGET(shownTarget);
            me.state.values.setByte!PLAYER_FIELD_BYTES(1, shownPoints);
            me.flushPlayerChanges();
        }
    }
}
