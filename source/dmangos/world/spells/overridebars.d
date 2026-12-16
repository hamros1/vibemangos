/// The temporary action bars and permitted casts granted by 3.3.5a spell auras.
module dmangos.world.spells.overridebars;

import dmangos.clientversion : isWotlk;
import dmangos.world.character : Character;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.core.map : Map;
import dmangos.world.objects : UpdateValues;
import dmangos.world.spells.auras : AuraSet, AuraType;

/// Recompute the client presentation of one of the auras that temporarily control its bar or vehicle display.
package(dmangos.world) void updateOverridePresentation(AuraType type, Map map, ulong player, const ClientData client,
    ref UpdateValues fields, const ref AuraSet auras)
{
    const id = overrideFromAuras(type, client, auras);
    if (type == AuraType.overrideSpells)
        fields.setOverrideSpellBar(cast(ushort) id);
    else if (map !is null)
    {
        import dmangos.protocol.movement : ServerPlayerVehicleData;
        import dmangos.protocol.packet : packet;

        const change = packet(ServerPlayerVehicleData(player, id));
        if (auto owner = map.unit(player).session)
            owner.deliver(change);
        map.sendToObservers(player, change);
    }
}

private uint overrideFromAuras(AuraType type, const ClientData client, const ref AuraSet auras)
{
    foreach_reverse (aura; auras.list)
        foreach (effect; 0 .. 3)
            if ((aura.effects & (1u << effect)) && aura.type(effect) == type)
            {
                const id = aura.misc(effect);
                if (id > 0 && (type == AuraType.overrideSpells
                    ? id <= short.max && client.overrideSpells.lookup(cast(uint) id) !is null
                    : client.vehicles.lookup(cast(uint) id) !is null))
                    return cast(uint) id;
            }
    return 0;
}

/// Like the 3.3.5a client's Spell_C check, the bar can also restrict the player to its spells (flag 0x4 permits others).
package(dmangos.world) bool overrideAllowsCast(const ClientData client, const ref UpdateValues fields, uint id,
    bool learned)
{
    import std.algorithm.searching : canFind;

    static if (isWotlk)
        if (const bar = client.overrideSpells.lookup(fields.overrideSpellBar))
            return bar.spells[].canFind(id) || ((bar.flags & 0x4) && learned);
    return learned;
}

package(dmangos.world) bool allowsClientCast(Character player, uint spell, ulong gameObject)
{
    import dmangos.world.vehicles.vehicle : canOpenFromVehicle, openFromVehicle;

    const known = isWotlk && spell == openFromVehicle
        ? gameObject != 0 && canOpenFromVehicle(player) : player.state.knowsSpell(spell);
    return overrideAllowsCast(player.env.clientData, player.state.values, spell, known);
}
