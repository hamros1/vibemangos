/**
 * What a spell script's actions do to the units of a map, the same whichever host runs it (the caster's
 * session, or creature): a creature acted on is acted on through its own script host, by the rules its
 * own script follows; a player through the unit it is on the map.
 */
module dmangos.world.spells.scriptactions;

import dmangos.scripting.api : ActionResult, CreatureHost, EntityRef;
import dmangos.world.core.map : Map;
import dmangos.world.objects.updatefields;

/// The creature `who` here as a script's host, acting on `world`; null if it is not here.
CreatureHost creatureHost(Map world, EntityRef who)
{
    if (world is null || !who.isCreature)
        return null;
    auto c = world.creatureAt(who.guid);
    return c is null || c.ai is null ? null : c.ai.hostIn(world);
}

/// `SMSG_PLAY_SPELL_VISUAL`: visual kit `kit` on `who`, for all who see it and a player itself.
ActionResult playVisual(Map world, EntityRef who, uint kit)
{
    import dmangos.bytes : ByteWriter;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.combat.unit : UnitKind;

    if (world is null)
        return ActionResult.notHere;
    auto unit = world.unit(who.guid);
    if (unit.kind == UnitKind.none)
        return ActionResult.notHere;
    import dmangos.protocol.packet : packet;
    import dmangos.protocol.spell : ServerPlaySpellVisual;

    const visual = packet(ServerPlaySpellVisual(who.guid, kit));
    world.sendToObservers(who.guid, visual);
    unit.tell(visual); // a player sees its own (`SendMessageToSet`'s self)
    return ActionResult.ok;
}

/// The living creatures within `range` yards of `of` hostile to it, critters not (CMaNGOS's
/// `AnyUnfriendlyUnitInObjectRangeCheck` and `IsEnemy`), as many as `into` holds.
size_t enemiesNear(Map world, EntityRef of, float range, EntityRef[] into)
{
    import dmangos.world.combat.relations : isEnemy;
    import dmangos.world.combat.unit : UnitKind;

    enum uint critter = 8; // CREATURE_TYPE_CRITTER
    if (world is null)
        return 0;
    auto self = world.unit(of.guid);
    if (self.kind == UnitKind.none)
        return 0;
    const relating = self.relating;
    size_t n;
    foreach (c; world.creaturesNear(self.position, range))
    {
        if (n == into.length)
            break;
        if (c.guid == of.guid || !c.alive || c.ai is null || c.template_.creatureType == critter)
            continue;
        if (isEnemy(c.ai.relatingOf, relating, c.client))
            into[n++] = EntityRef(c.guid);
    }
    return n;
}

/// Whether a unit here is fighting (`UNIT_FLAG_IN_COMBAT`).
bool inCombat(Map world, EntityRef who)
{
    import dmangos.world.core.defines : UnitFlags;

    if (world is null)
        return false;
    auto v = world.unit(who.guid).fields;
    return v !is null && (v.get!UNIT_FIELD_FLAGS & UnitFlags.inCombat) != 0;
}

/// A unit's aura of `spell` goes.
ActionResult removeAura(Map world, EntityRef who, uint spell)
{
    import dmangos.world.combat.unit : UnitKind;

    if (world is null)
        return ActionResult.notHere;
    auto unit = world.unit(who.guid);
    if (unit.kind == UnitKind.none)
        return ActionResult.notHere;
    unit.auraRemovedBy(spell);
    return ActionResult.ok;
}

/// A unit's power of kind `power`; -1 if it has none of it (no maximum) or is not here.
int power(Map world, EntityRef who, ubyte power)
{
    if (world is null || power > 4)
        return -1;
    auto v = world.unit(who.guid).fields;
    if (v is null || v.get!UNIT_FIELD_MAXPOWER1(power) == 0)
        return -1;
    return cast(int) v.get!UNIT_FIELD_POWER1(power);
}

/// A unit's own model; 0 if it is not here.
uint nativeDisplay(Map world, EntityRef who)
{
    if (world is null)
        return 0;
    auto v = world.unit(who.guid).fields;
    return v is null ? 0 : v.get!UNIT_FIELD_NATIVEDISPLAYID;
}

/// The transform aura of `spell` on a player shows `model`: its model now, and again when a newer one goes.
ActionResult transformModel(Map world, EntityRef who, uint spell, uint model)
{
    import dmangos.world.combat.unit : UnitKind;

    if (world is null)
        return ActionResult.notHere;
    auto unit = world.unit(who.guid);
    if (unit.kind != UnitKind.player)
        return unit.kind == UnitKind.none ? ActionResult.notHere : ActionResult.notAllowed;
    return unit.session.auras.transformModel(spell, model) ? ActionResult.ok : ActionResult.failed;
}

/// Byte `index` of a player's `UNIT_FIELD_BYTES_0` (0 its race, 2 its sex); `otherwise` for anything else.
ubyte playerByte(Map world, EntityRef who, uint index, ubyte otherwise)
{
    import dmangos.world.combat.unit : UnitKind;

    if (world is null)
        return otherwise;
    auto unit = world.unit(who.guid);
    auto v = unit.fields;
    return unit.kind == UnitKind.player && v !is null ? v.getByte!UNIT_FIELD_BYTES_0(index) : otherwise;
}

/// `SMSG_PLAY_SOUND` for a player alone.
ActionResult playSound(Map world, EntityRef player, uint sound)
{
    import dmangos.bytes : ByteWriter;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.combat.unit : UnitKind;

    if (world is null)
        return ActionResult.notHere;
    auto unit = world.unit(player.guid);
    if (unit.kind != UnitKind.player)
        return ActionResult.notHere;
    unit.tell(imported!"dmangos.protocol.worldstate".playSound(sound));
    return ActionResult.ok;
}

/// The `SpellHost` functions every host does alike; the host has `scriptWorld()`, the map it acts on.
mixin template SpellScriptActions()
{
    uint hostMaxHealth(EntityRef who)
    {
        import dmangos.world.objects.updatefields : UNIT_FIELD_MAXHEALTH;

        auto world = scriptWorld();
        if (world is null) return 0;
        auto fields = world.unit(who.guid).fields;
        return fields is null ? 0 : fields.get!UNIT_FIELD_MAXHEALTH;
    }

    bool hostPlayerControlled(EntityRef who)
    {
        if (who.isPlayer) return true;
        auto world = scriptWorld();
        if (world is null) return false;
        auto unit = world.unit(who.guid);
        return unit && unit.relating.playerControlled;
    }

    import dmangos.scripting.api : ActionResult, EntityRef;
    static import dmangos.world.spells.scriptactions;

    uint hostRandom(uint below)
    {
        import std.random : uniform;

        auto world = scriptWorld();
        return below == 0 || world is null ? 0 : uniform(0, below, world.random);
    }

    ActionResult hostAddThreat(EntityRef creature, EntityRef target, float amount)
    {
        auto h = dmangos.world.spells.scriptactions.creatureHost(scriptWorld(), creature);
        if (h is null)
            return ActionResult.notHere;
        h.hostAddThreat(target, amount);
        return ActionResult.ok;
    }

    ActionResult hostSay(EntityRef speaker, int entry, EntityRef target)
    {
        auto h = dmangos.world.spells.scriptactions.creatureHost(scriptWorld(), speaker);
        return h is null ? ActionResult.notHere : h.hostSay(entry, target);
    }

    ActionResult hostPlayVisual(EntityRef who, uint kit)
    {
        return dmangos.world.spells.scriptactions.playVisual(scriptWorld(), who, kit);
    }

    size_t hostEnemiesNear(EntityRef of, float range, EntityRef[] into)
    {
        return dmangos.world.spells.scriptactions.enemiesNear(scriptWorld(), of, range, into);
    }

    EntityRef hostCreatureNearby(EntityRef of, uint entry, float range)
    {
        auto h = dmangos.world.spells.scriptactions.creatureHost(scriptWorld(), of);
        return h is null ? EntityRef.init : h.hostCreatureNearby(entry, range);
    }

    ActionResult hostAttack(EntityRef creature, EntityRef victim)
    {
        auto h = dmangos.world.spells.scriptactions.creatureHost(scriptWorld(), creature);
        return h is null ? ActionResult.notHere : h.hostAttackBy(creature, victim);
    }

    bool hostInCombat(EntityRef who)
    {
        return dmangos.world.spells.scriptactions.inCombat(scriptWorld(), who);
    }

    ActionResult hostUnitFlags(EntityRef creature, uint flags, bool set)
    {
        auto h = dmangos.world.spells.scriptactions.creatureHost(scriptWorld(), creature);
        if (h is null)
            return ActionResult.notHere;
        h.hostUnitFlags(flags, set);
        return ActionResult.ok;
    }

    ActionResult hostRooted(EntityRef creature, bool on)
    {
        auto h = dmangos.world.spells.scriptactions.creatureHost(scriptWorld(), creature);
        if (h is null)
            return ActionResult.notHere;
        h.hostRooted(on);
        return ActionResult.ok;
    }

    ActionResult hostArmed(EntityRef creature, bool armed)
    {
        auto h = dmangos.world.spells.scriptactions.creatureHost(scriptWorld(), creature);
        if (h is null)
            return ActionResult.notHere;
        if (armed)
            h.hostRestoreEquipment();
        else
            h.hostEquip(0, 0, 0);
        return ActionResult.ok;
    }

    ActionResult hostRemoveAura(EntityRef who, uint spell)
    {
        return dmangos.world.spells.scriptactions.removeAura(scriptWorld(), who, spell);
    }

    int hostPower(EntityRef who, ubyte kind)
    {
        return dmangos.world.spells.scriptactions.power(scriptWorld(), who, kind);
    }

    uint hostNativeDisplay(EntityRef who)
    {
        return dmangos.world.spells.scriptactions.nativeDisplay(scriptWorld(), who);
    }

    ActionResult hostSayBroadcast(EntityRef speaker, uint text, EntityRef target)
    {
        auto h = dmangos.world.spells.scriptactions.creatureHost(scriptWorld(), speaker);
        return h is null ? ActionResult.notHere : h.hostSayBroadcast(speaker, text, target);
    }

    bool hostHasAura(EntityRef who, uint spell)
    {
        auto world = scriptWorld();
        return world !is null && world.unit(who.guid).hasAuraOf(spell);
    }

    ubyte hostRaceOf(EntityRef who)
    {
        return dmangos.world.spells.scriptactions.playerByte(scriptWorld(), who, 0, 0);
    }

    ubyte hostGenderOf(EntityRef who)
    {
        return dmangos.world.spells.scriptactions.playerByte(scriptWorld(), who, 2, 2);
    }

    ActionResult hostPlaySound(EntityRef player, uint sound)
    {
        return dmangos.world.spells.scriptactions.playSound(scriptWorld(), player, sound);
    }

    ActionResult hostDespawn(EntityRef creature, uint delayMs)
    {
        auto h = dmangos.world.spells.scriptactions.creatureHost(scriptWorld(), creature);
        if (h is null)
            return ActionResult.notHere;
        h.hostDespawn(delayMs);
        return ActionResult.ok;
    }

    ActionResult hostTransformModel(EntityRef who, uint model)
    {
        return dmangos.world.spells.scriptactions.transformModel(scriptWorld(), who, hostSpellId(), model);
    }
}
