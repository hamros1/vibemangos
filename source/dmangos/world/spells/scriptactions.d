/**
 * What a spell script's actions do to the units of a map, the same whichever host runs it (the caster's
 * session, or creature): a creature acted on is acted on through its own script host, by the rules its
 * own script follows; a player through the unit it is on the map.
 */
module dmangos.world.spells.scriptactions;

import dmangos.scripting.api : ActionResult, CreatureHost, EntityRef, Location, QuestProgress;
import dmangos.world.character : Character;
import dmangos.world.core.map : Map;
import dmangos.world.spells.auras : Aura;
import dmangos.world.spells.difficulty : auraIds, hasScriptAura, removeScriptAura;
import dmangos.world.objects.updatefields;

/// The creature `who` here as a script's host, acting on `map`; null if it is not here.
CreatureHost creatureHost(Map map, EntityRef who)
{
    if (map is null || !who.isCreature)
        return null;
    auto c = map.creatureAt(who.guid);
    return c is null || c.ai is null ? null : c.ai.hostIn();
}

/// A player's or an accessory's immediate vehicle.
EntityRef vehicleOf(Map map, EntityRef rider)
{
    import dmangos.world.objects : HighGuid, highGuidOf;

    if (map is null)
        return EntityRef.init;
    const who = map.unit(rider.guid);
    const transport = who.creature !is null ? who.creature.movement.transportGuid
        : who.session !is null ? who.session.state.movement.transportGuid : 0;
    return highGuidOf(transport) == HighGuid.vehicle ? EntityRef(transport) : EntityRef.init;
}

/// A numbered seat's occupant on this map.
EntityRef passengerIn(Map map, EntityRef vehicle, ubyte seat)
{
    if (map !is null)
        if (const carrier = map.creatureAt(vehicle.guid))
            if (carrier.seating !is null && seat < carrier.seating.passengers.length)
                return EntityRef(carrier.seating.passengers[seat]);
    return EntityRef.init;
}

/// `creature` hears AI event `type` from itself, caused by `invoker` (a spell script's `aiEvent`), whether or not it
/// fights: a Shadowsword Fury Mage's own Spell Fury tells it to cast.
ActionResult aiEventTo(Map map, EntityRef creature, uint type, EntityRef invoker)
{
    auto c = map is null || !creature.isCreature ? null : map.creatureAt(creature.guid);
    if (c is null || c.ai is null || !c.alive)
        return ActionResult.notHere;
    c.ai.aiEventFrom(type, c, invoker.guid);
    return ActionResult.ok;
}

/// The zone and the area `who` stands in, by the map's terrain; zeros if not known.
uint[2] zoneAndAreaOf(Map map, EntityRef who)
{
    import dmangos.world.combat.unit : UnitKind;

    if (map is null || map.collision is null)
        return [0u, 0u];
    auto unit = map.unit(who.guid);
    if (unit.kind == UnitKind.none)
        return [0u, 0u];
    const at = unit.position;
    return map.collision.zoneAndArea(at.x, at.y, at.z);
}

/// `SMSG_PLAY_SPELL_VISUAL`: visual kit `kit` on `who`, for all who see it and a player itself.
ActionResult playVisual(Map map, EntityRef who, uint kit)
{
    import dmangos.bytes : ByteWriter;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.combat.unit : UnitKind;

    if (map is null)
        return ActionResult.notHere;
    auto unit = map.unit(who.guid);
    if (unit.kind == UnitKind.none)
        return ActionResult.notHere;
    import dmangos.protocol.packet : packet;
    import dmangos.protocol.spell : ServerPlaySpellVisual;

    const visual = packet(ServerPlaySpellVisual(who.guid, kit));
    map.sendToObservers(who.guid, visual);
    unit.tell(visual); // a player sees its own (`SendMessageToSet`'s self)
    return ActionResult.ok;
}

/// `SMSG_EMOTE`: emote `emote` on `who`, for all who see it and a player itself.
ActionResult playEmote(Map map, EntityRef who, uint emote)
{
    import dmangos.protocol.chat : ServerEmote;
    import dmangos.protocol.packet : packet;

    auto unit = map is null ? typeof(map.unit(0)).init : map.unit(who.guid);
    if (!unit)
        return ActionResult.notHere;
    const shown = packet(ServerEmote(emote, who.guid));
    map.sendToObservers(who.guid, shown);
    unit.tell(shown);
    return ActionResult.ok;
}

/// The living players within `range` yards of `of` (CMaNGOS's `AnyPlayerInObjectRangeCheck`), as many as `into` holds.
size_t playersNear(Map map, EntityRef of, float range, EntityRef[] into)
{
    import dmangos.world.combat.unit : UnitKind;

    if (map is null)
        return 0;
    auto self = map.unit(of.guid);
    if (self.kind == UnitKind.none)
        return 0;
    size_t n;
    foreach (p; map.playersNear(self.position, range))
        if (p.alive && p.combatGuid != of.guid && n < into.length)
            into[n++] = EntityRef(p.combatGuid);
    return n;
}

/// The living creatures of `entry` within `range` yards of `of` (a player: a creature asks its own host), as many as
/// `into` holds.
size_t creaturesAround(Map map, EntityRef of, uint entry, float range, EntityRef[] into)
{
    import dmangos.world.combat.unit : UnitKind;

    if (map is null)
        return 0;
    auto self = map.unit(of.guid);
    if (self.kind == UnitKind.none)
        return 0;
    size_t n;
    foreach (c; map.creaturesNear(self.position, range))
        if (c.alive && c.spawn.entry == entry && n < into.length)
            into[n++] = EntityRef(c.guid);
    return n;
}

/// The living creatures within `range` yards of `of` hostile to it, critters not (CMaNGOS's
/// `AnyUnfriendlyUnitInObjectRangeCheck` and `IsEnemy`), as many as `into` holds.
size_t enemiesNear(Map map, EntityRef of, float range, EntityRef[] into)
{
    import dmangos.world.combat.relations : isEnemy;
    import dmangos.world.combat.unit : UnitKind;

    enum uint critter = 8; // CREATURE_TYPE_CRITTER
    if (map is null)
        return 0;
    auto self = map.unit(of.guid);
    if (self.kind == UnitKind.none)
        return 0;
    const relating = self.relating;
    size_t n;
    foreach (c; map.creaturesNear(self.position, range))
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
bool inCombat(Map map, EntityRef who)
{
    import dmangos.world.core.defines : UnitFlags;

    if (map is null)
        return false;
    auto v = map.unit(who.guid).fields;
    return v !is null && v.hasAnyFlag!UNIT_FIELD_FLAGS(UnitFlags.inCombat);
}

/// A unit's aura of `spell` goes.
ActionResult removeAura(Map map, EntityRef who, uint spell)
{
    import dmangos.world.combat.unit : UnitKind;

    if (map is null)
        return ActionResult.notHere;
    auto unit = map.unit(who.guid);
    if (unit.kind == UnitKind.none)
        return ActionResult.notHere;
    unit.removeScriptAura(spell);
    return ActionResult.ok;
}

/// Whether a unit has an aura of `spell`.
bool hasAura(Map map, EntityRef who, uint spell)
{
    return map !is null && map.unit(who.guid).hasScriptAura(spell);
}

/// How many auras of `spell` a unit has, one from each caster (Magtheridon's Shadow Grasps); 0 if it is not here.
uint auraCount(Map map, EntityRef who, uint spell)
{
    if (map is null)
        return 0;
    auto auras = map.unit(who.guid).auraSet;
    const ids = auraIds(map, spell);
    uint count;
    if (auras !is null)
        foreach (aura; auras.list)
            count += aura.spell.id == ids[0] || aura.spell.id == ids[1];
    return count;
}

/// `who`'s aura of `spell` (the first found); null if none, or it is not here.
Aura auraOf(Map map, EntityRef who, uint spell)
{
    auto auras = map is null ? null : map.unit(who.guid).auraSet;
    if (auras is null)
        return null;
    const ids = auraIds(map, spell);
    auto aura = auras.find(ids[0]);
    return aura is null && ids[1] != ids[0] ? auras.find(ids[1]) : aura;
}

/// The player `who` here; null for anyone else.
Character playerOf(Map map, EntityRef who)
{
    import dmangos.world.combat.unit : UnitKind;

    auto unit = map is null ? typeof(map.unit(0)).init : map.unit(who.guid);
    return unit.kind == UnitKind.player && unit.session.state !is null ? unit.session : null;
}

/// `who`'s aura of `spell` takes `stacks`, at most its spell's most (`SpellContext.setAuraStacks`); none: it goes.
ActionResult setAuraStacks(Map map, EntityRef who, uint spell, uint stacks)
{
    auto aura = auraOf(map, who, spell);
    if (aura is null)
        return ActionResult.notHere;
    if (stacks == 0)
        return removeAura(map, who, spell);
    const most = aura.spell.casting.stackAmount ? aura.spell.casting.stackAmount : 1;
    aura.stacks = stacks < most ? stacks : most;
    return strengthChanged(map, who, aura);
}

/// Effect `effect` of `who`'s aura of `spell` takes `amount` from now on (`SpellContext.setAuraAmount`).
ActionResult setAuraAmount(Map map, EntityRef who, uint spell, ubyte effect, int amount)
{
    auto aura = auraOf(map, who, spell);
    if (aura is null || effect >= aura.amount.length)
        return ActionResult.notHere;
    aura.amount[effect] = amount;
    return strengthChanged(map, who, aura);
}

/// An aura on `who` acts with other numbers than before: the client's slot, and what is worked out from it.
private ActionResult strengthChanged(Map map, EntityRef who, Aura aura)
{
    import dmangos.world.combat.unit : UnitKind;

    auto unit = map.unit(who.guid);
    auto set = unit.auraSet;
    ++set.changes;
    if (unit.kind == UnitKind.player)
    {
        set.writeSlot(aura, unit.session.state.values);
        unit.session.auras.stacksChanged(aura);
        unit.session.moveOrders.refreshSpeeds(); // (a speed's stacks)
        unit.session.flushPlayerChanges();
    }
    else
    {
        set.writeSlot(aura, unit.creature.values);
        map.flushCreature(unit.creature);
    }
    return ActionResult.ok;
}

/// `who`'s aura of `spell` lasts `ms` longer, its whole time too if it passes it (`SpellContext.extendAura`).
ActionResult extendAura(Map map, EntityRef who, uint spell, int ms)
{
    auto aura = auraOf(map, who, spell);
    if (aura is null || aura.duration < 0)
        return aura is null ? ActionResult.notHere : ActionResult.notAllowed;
    aura.duration += ms;
    if (aura.maxDuration < aura.duration)
        aura.maxDuration = aura.duration;
    if (auto player = playerOf(map, who))
        player.auras.sendDuration(aura);
    return ActionResult.ok;
}

/// A player leaves its mount: its run speed on it over its base; 0 if it rode nothing (`SpellContext.dismount`).
float dismount(Map map, EntityRef player)
{
    import dmangos.world.objects.movement : baseMoveSpeed, MoveType;

    auto p = playerOf(map, player);
    if (p is null || !p.mounting.mounted)
        return 0;
    const rate = p.state.speeds[MoveType.run] / baseMoveSpeed[MoveType.run];
    p.mounting.dismount();
    return rate;
}

/// Whether a player rides a mount that flies (`SpellContext.fliesMounted`).
bool fliesMounted(Map map, EntityRef player)
{
    import dmangos.world.spells.ids : AuraType;

    auto p = playerOf(map, player);
    return p !is null && p.mounting.mounted && p.state.auras.has(AuraType.modFlightSpeedMounted);
}

/// A player more drunk by `points`, less if negative, never below sober (`SpellContext.inebriate`).
ActionResult inebriate(Map map, EntityRef player, int points)
{
    import dmangos.world.character : tellDrunkenState;

    auto p = playerOf(map, player);
    if (p is null)
        return ActionResult.notHere;
    const before = p.state.drunkenState, drunk = cast(int) p.state.drunk + points * 256;
    p.state.setDrunk(drunk < 0 ? 0 : drunk);
    tellDrunkenState(p, before);
    return ActionResult.ok;
}

/// A unit shows model `model`; 0: its own again (`SpellContext.setDisplay`).
ActionResult setDisplay(Map map, EntityRef who, uint model)
{
    if (auto h = creatureHost(map, who))
    {
        h.hostDisplay(model);
        return ActionResult.ok;
    }
    auto p = playerOf(map, who);
    if (p is null)
        return ActionResult.notHere;
    p.state.values.setDisplayId(model);
    p.flushPlayerChanges();
    return ActionResult.ok;
}

/// A unit's cast and channel stop (`InterruptNonMeleeSpells`).
ActionResult interruptCast(Map map, EntityRef who)
{
    import dmangos.world.combat.unit : UnitKind;
    import dmangos.world.spells.casting : SpellCastResult;

    if (map is null)
        return ActionResult.notHere;
    auto unit = map.unit(who.guid);
    final switch (unit.kind)
    {
    case UnitKind.none:
        return ActionResult.notHere;
    case UnitKind.creature:
        unit.creature.ai.interruptCast();
        break;
    case UnitKind.player:
        import std.typecons : Yes;

        unit.session.spells.interruptCast(SpellCastResult.interrupted);
        unit.session.spells.channel.end(Yes.cancelled);
        break;
    }
    return ActionResult.ok;
}

/// A unit's power of kind `power`; -1 if it has none of it (no maximum) or is not here.
int power(Map map, EntityRef who, ubyte power)
{
    if (map is null || power > 4)
        return -1;
    auto v = map.unit(who.guid).fields;
    if (v is null || v.maxPower(power) == 0)
        return -1;
    return cast(int) v.power(power);
}

/// A unit's most power of a kind; -1 if it has none of it or is not here.
int maxPower(Map map, EntityRef who, ubyte power)
{
    if (map is null || power > 4)
        return -1;
    auto v = map.unit(who.guid).fields;
    if (v is null || v.maxPower(power) == 0)
        return -1;
    return cast(int) v.maxPower(power);
}

/// A creature's power of a kind becomes `value`, at most its most (players' power is their sessions').
ActionResult setCreaturePower(Map map, EntityRef who, ubyte power, int value)
{
    if (map is null || power > 4)
        return ActionResult.notHere;
    auto c = map.creatureAt(who.guid);
    if (c is null || !c.alive)
        return ActionResult.notHere;
    const most = c.values.maxPower(power);
    if (most == 0)
        return ActionResult.notAllowed;
    c.values.setPower(power, cast(uint)(value < 0 ? 0 : value > most ? most : value));
    map.flushCreature(c);
    return ActionResult.ok;
}

/// A creature's health becomes `health`, at least 1 and at most its most.
ActionResult setCreatureHealth(Map map, EntityRef who, uint health)
{
    auto c = map is null ? null : map.creatureAt(who.guid);
    if (c is null || !c.alive)
        return ActionResult.notHere;
    const most = c.values.maxHealth;
    c.values.setHealth(health == 0 ? 1 : health > most ? most : health);
    map.flushCreature(c);
    return ActionResult.ok;
}

/// A creature's most health `health` (at least 1), its health no more than it.
ActionResult setCreatureMaxHealth(Map map, EntityRef who, uint health)
{
    auto c = map is null ? null : map.creatureAt(who.guid);
    if (c is null || !c.alive)
        return ActionResult.notHere;
    const most = health ? health : 1;
    c.values.setMaxHealth(most);
    if (c.values.health > most)
        c.values.setHealth(most);
    map.flushCreature(c);
    return ActionResult.ok;
}

/// The aura of `spell` on `who` keeps `value` for its script (`SpellContext.setAuraValue`).
ActionResult setAuraValue(Map map, EntityRef who, uint spell, int value)
{
    if (map is null)
        return ActionResult.notHere;
    auto auras = map.unit(who.guid).auraSet;
    auto aura = auras is null ? null : auras.find(spell);
    if (aura is null)
        return ActionResult.notHere;
    aura.scriptValue = value;
    return ActionResult.ok;
}

/// What the aura of `spell` on `who` keeps for its script (`SpellContext.auraValue`); 0 if nothing.
int auraValue(Map map, EntityRef who, uint spell)
{
    auto auras = map is null ? null : map.unit(who.guid).auraSet;
    const aura = auras is null ? null : auras.find(spell);
    return aura is null ? 0 : aura.scriptValue;
}

/// A unit's own model; 0 if it is not here.
uint nativeDisplay(Map map, EntityRef who)
{
    if (map is null)
        return 0;
    auto v = map.unit(who.guid).fields;
    return v is null ? 0 : v.get!UNIT_FIELD_NATIVEDISPLAYID;
}

/// The transform aura of `spell` on a player shows `model`: its model now, and again when a newer one goes.
ActionResult transformModel(Map map, EntityRef who, uint spell, uint model)
{
    import dmangos.world.combat.unit : UnitKind;

    if (map is null)
        return ActionResult.notHere;
    auto unit = map.unit(who.guid);
    if (unit.kind != UnitKind.player)
        return unit.kind == UnitKind.none ? ActionResult.notHere : ActionResult.notAllowed;
    return unit.session.auras.transformModel(spell, model) ? ActionResult.ok : ActionResult.failed;
}

/// Byte `index` of a player's `UNIT_FIELD_BYTES_0` (0 its race, 2 its sex); `otherwise` for anything else.
ubyte playerByte(Map map, EntityRef who, uint index, ubyte otherwise)
{
    import dmangos.world.combat.unit : UnitKind;

    if (map is null)
        return otherwise;
    auto unit = map.unit(who.guid);
    auto v = unit.fields;
    return unit.kind == UnitKind.player && v !is null ? v.getByte!UNIT_FIELD_BYTES_0(index) : otherwise;
}

/// `SMSG_PLAY_SOUND` for a player alone.
ActionResult playSound(Map map, EntityRef player, uint sound)
{
    import dmangos.bytes : ByteWriter;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.combat.unit : UnitKind;

    if (map is null)
        return ActionResult.notHere;
    auto unit = map.unit(player.guid);
    if (unit.kind != UnitKind.player)
        return ActionResult.notHere;
    unit.tell(imported!"dmangos.protocol.worldstate".playSound(sound));
    return ActionResult.ok;
}

/// Whether a unit is rooted or stunned by frost (`SpellContext.frozen`).
bool frozen(Map map, EntityRef who)
{
    import dmangos.world.spells.classspells : ClassRules;

    return map !is null && ClassRules.frozenForSpellCrit(map.unit(who.guid));
}

/// A creature a player possesses takes its control spells' set `set` as its bar, sent to the player anew
/// (`SpellContext.possessSpellSet`; CMaNGOS's `SetSpellList` and `InitPossessCreateSpells`).
ActionResult possessSpellSet(Map map, EntityRef creature, uint set)
{
    import dmangos.world.combat.unit : UnitKind;
    import dmangos.world.creatures.pet : PetCooldown, possessBar;
    import dmangos.protocol.pet : petSpellsPacket;

    auto c = map is null ? null : map.creatureAt(creature.guid);
    if (c is null)
        return ActionResult.notHere;
    auto owner = map.unit(c.petOwner);
    if (owner.kind != UnitKind.player || owner.session.pets.charmed !is c || c.petData is null)
        return ActionResult.notAllowed;
    const pets = &owner.session.env.worldData.pets;
    const spells = set == 0 ? c.spawn.entry in pets.controlSpells : (ulong(c.spawn.entry) << 8 | set) in pets.controlSets;
    if (spells is null)
        return ActionResult.failed;
    possessBar(c.petData, *spells, owner.session.env.worldData);
    PetCooldown[] cooldowns;
    foreach (spell, ms; c.ai.petCooldowns)
        cooldowns ~= PetCooldown(spell, ms > 0 ? ms : 0, 0, 0);
    owner.tell(petSpellsPacket(c.guid, c.ai.react, c.petData.command, c.petData.bar, c.petData.spells, cooldowns));
    return ActionResult.ok;
}

/// Player `player`'s totem in `slot` (`SpellContext.totemOf`); nothing if none or not a player here.
EntityRef totemOf(Map map, EntityRef player, ubyte slot)
{
    import dmangos.world.combat.unit : UnitKind;

    auto unit = map is null ? typeof(map.unit(0)).init : map.unit(player.guid);
    if (!unit || unit.kind != UnitKind.player || slot >= unit.session.pets.totems.length)
        return EntityRef.init;
    return EntityRef(unit.session.pets.totems[slot]);
}

/// Whence player `player` sees (`SpellContext.sightOf`); nothing if from itself.
EntityRef sightOf(Map map, EntityRef player)
{
    import dmangos.world.combat.unit : UnitKind;

    auto unit = map is null ? typeof(map.unit(0)).init : map.unit(player.guid);
    if (!unit || unit.kind != UnitKind.player)
        return EntityRef.init;
    return EntityRef(unit.session.state.values.farSight);
}

/// Player `player` sees from `eye`, or from itself again (`SpellContext.seeFrom`); not while a channel of its holds
/// its sight.
ActionResult seeFrom(Map map, EntityRef player, EntityRef eye)
{
    import dmangos.world.combat.unit : UnitKind;

    auto unit = map is null ? typeof(map.unit(0)).init : map.unit(player.guid);
    if (!unit || unit.kind != UnitKind.player)
        return ActionResult.notHere;
    if (eye && !map.unit(eye.guid) && map.findObject(eye.guid) is null)
        return ActionResult.notHere;
    if (unit.session.spells.cameraChannel())
        return ActionResult.notAllowed;
    unit.session.spells.seeFrom(eye.guid);
    return ActionResult.ok;
}

/// The `SpellHost` functions every host does alike; the host has `scriptWorld()`, the map it acts on.
/// Player `who` is thrown along `angle`, `speed` yards a second and `vertical` up (as from a point just behind it).
ActionResult knockBack(Map map, EntityRef who, float angle, float speed, float vertical)
{
    import dmangos.world.combat.unit : UnitKind;
    import dmangos.world.objects.movement : Position;
    import std.math : cos, sin;

    if (map is null)
        return ActionResult.notHere;
    auto unit = map.unit(who.guid);
    if (!unit || unit.kind != UnitKind.player)
        return ActionResult.notAllowed;
    Position at;
    if (!map.positionOf(who.guid, at))
        return ActionResult.notHere;
    unit.session.knockedBack(Position(at.x - cos(angle), at.y - sin(angle), at.z, 0), speed, vertical);
    return ActionResult.ok;
}

/// `player` takes `rank` towards `faction`, or no longer (`SpellContext.forceReaction`); `notAllowed` for any other.
ActionResult forceReaction(Map map, EntityRef player, uint faction, ubyte rank, bool on)
{
    import dmangos.world.combat.unit : UnitKind;

    if (map is null)
        return ActionResult.notHere;
    auto unit = map.unit(player.guid);
    if (!unit)
        return ActionResult.notHere;
    if (unit.kind != UnitKind.player)
        return ActionResult.notAllowed;
    unit.session.reputations.forceReaction(faction, rank, on);
    return ActionResult.ok;
}

/// `caster` casts `spell` at a place, triggered (`SpellContext.castAt`).
ActionResult castAt(Map map, EntityRef caster, uint spell, Location at)
{
    import dmangos.world.combat.unit : UnitKind;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import std.typecons : Yes;

    const to = Position(at.x, at.y, at.z);
    if (map is null || !to.isFinite)
        return ActionResult.notHere;
    if (auto creature = map.creatureAt(caster.guid))
        return creature.ai !is null && creature.ai.castAimed(spell, to) ? ActionResult.ok : ActionResult.notAllowed;
    auto unit = map.unit(caster.guid);
    if (unit.kind != UnitKind.player)
        return ActionResult.notHere;
    const info = unit.session.env.worldData.spells.spell(spell);
    if (info is null)
        return ActionResult.failed;
    const result = unit.session.spells.castSpell(info,
        SpellTargets(mask: TargetFlags.destLocation, dest: [at.x, at.y, at.z]), Yes.triggered, 0);
    return result == SpellCastResult.ok ? ActionResult.ok : ActionResult.notAllowed;
}

/// `speaker` whispers a `broadcast_text` row to `player` (`SpellContext.whisper`).
ActionResult whisperFrom(Map map, EntityRef speaker, uint text, EntityRef player)
{
    import dmangos.protocol.chat : monsterChatPacket;
    import dmangos.world.session.opcodes : ChatType, Language;

    auto listener = playerOf(map, player);
    if (listener is null)
        return ActionResult.notHere;
    if (speaker.guid != player.guid)
    {
        auto h = creatureHost(map, speaker);
        return h is null ? ActionResult.notHere : h.hostWhisper(text, player);
    }
    const row = text in listener.env.worldData.npcs.broadcastTexts;
    if (row is null)
        return ActionResult.failed;
    map.unit(player.guid).tell(monsterChatPacket(ChatType.CHAT_MSG_MONSTER_WHISPER, player.guid, listener.state.name,
        row.text(female: listener.state.gender == 1), Language.LANG_UNIVERSAL, player.guid));
    return ActionResult.ok;
}

mixin template SpellScriptActions()
{
    EntityRef hostVehicleOf(EntityRef rider)
    {
        return dmangos.world.spells.scriptactions.vehicleOf(scriptWorld(), rider);
    }

    EntityRef hostPassengerIn(EntityRef vehicle, ubyte seat)
    {
        return dmangos.world.spells.scriptactions.passengerIn(scriptWorld(), vehicle, seat);
    }

    ActionResult hostLeapFromVehicle(EntityRef player, Location at, float speed)
    {
        import dmangos.world.objects.movement : Position;
        import dmangos.world.vehicles.vehicle : dismissFromVehicle, throwCreature;

        auto session = dmangos.world.spells.scriptactions.playerOf(scriptWorld(), player);
        auto creature = session is null && scriptWorld() !is null ? scriptWorld().creatureAt(player.guid) : null;
        if ((session is null && creature is null) || !hostVehicleOf(player))
            return ActionResult.notHere;
        const to = Position(at.x, at.y, at.z);
        if (!to.isFinite || !(speed > 0) || speed > 70)
            return ActionResult.notAllowed;
        if (creature !is null)
            return throwCreature(creature, to, speed) ? ActionResult.ok : ActionResult.notHere;
        dismissFromVehicle(session);
        session.pulledToward(to, 0, speed);
        return ActionResult.ok;
    }

    ActionResult hostSeatCreature(EntityRef rider, EntityRef vehicle, int seat)
    {
        import dmangos.world.vehicles.vehicle : seatCreature;

        auto map = scriptWorld();
        auto passenger = map is null ? null : map.creatureAt(rider.guid);
        auto carrier = map is null ? null : map.creatureAt(vehicle.guid);
        if (passenger is null || carrier is null)
            return ActionResult.notHere;
        return seatCreature(carrier, passenger, seat) ? ActionResult.ok : ActionResult.notAllowed;
    }

    ActionResult hostLeaveVehicle(EntityRef rider)
    {
        import dmangos.world.vehicles.vehicle : dismissCreature, dismissFromVehicle;

        if (!hostVehicleOf(rider))
            return ActionResult.notHere;
        if (auto session = dmangos.world.spells.scriptactions.playerOf(scriptWorld(), rider))
            dismissFromVehicle(session);
        else if (auto creature = scriptWorld().creatureAt(rider.guid))
            dismissCreature(creature);
        else
            return ActionResult.notHere;
        return ActionResult.ok;
    }

    bool hostChangeEntryOf(EntityRef creature, uint entry)
    {
        auto h = dmangos.world.spells.scriptactions.creatureHost(scriptWorld(), creature);
        return h !is null && h.hostChangeEntry(entry);
    }

    ActionResult hostFixateOn(EntityRef creature, EntityRef who)
    {
        auto h = dmangos.world.spells.scriptactions.creatureHost(scriptWorld(), creature);
        if (h is null)
            return ActionResult.notHere;
        h.hostFixate(who);
        return ActionResult.ok;
    }

    uint[2] hostZoneAndAreaOf(EntityRef who)
    {
        return dmangos.world.spells.scriptactions.zoneAndAreaOf(scriptWorld(), who);
    }

    ActionResult hostSignalDungeonFrom(EntityRef from, uint id, int value)
    {
        auto map = scriptWorld();
        if (from.isPlayer && map !is null)
            if (auto player = map.unit(from.guid).session)
            {
                player.scriptHooks.hostSignalDungeon(id, value);
                return ActionResult.ok;
            }
        auto h = dmangos.world.spells.scriptactions.creatureHost(map, from);
        if (h is null)
            return ActionResult.notHere;
        h.hostSignalDungeon(id, value);
        return ActionResult.ok;
    }

    uint hostItemCount(EntityRef player, uint item)
    {
        import dmangos.world.combat.unit : UnitKind;

        auto map = scriptWorld();
        auto unit = map is null ? typeof(map.unit(0)).init : map.unit(player.guid);
        if (!unit || unit.kind != UnitKind.player || unit.session.state is null)
            return 0;
        return unit.session.state.inventory.count(item);
    }

    uint hostGiveItem(EntityRef player, uint item, uint count)
    {
        import dmangos.world.combat.unit : UnitKind;

        auto map = scriptWorld();
        auto unit = map is null ? typeof(map.unit(0)).init : map.unit(player.guid);
        if (!unit || unit.kind != UnitKind.player || unit.session.state is null || count == 0)
            return 0;
        return unit.session.scriptHooks.giveItem(item, count);
    }

    uint hostTakeItem(EntityRef player, uint item, uint count)
    {
        auto session = dmangos.world.spells.scriptactions.playerOf(scriptWorld(), player);
        return session is null || !count ? 0 : session.gmActions.takeItem(item, count);
    }

    bool hostFrozen(EntityRef who)
    {
        return dmangos.world.spells.scriptactions.frozen(scriptWorld(), who);
    }

    EntityRef hostTotemOf(EntityRef player, ubyte slot)
    {
        return dmangos.world.spells.scriptactions.totemOf(scriptWorld(), player, slot);
    }

    EntityRef hostSightOf(EntityRef player)
    {
        return dmangos.world.spells.scriptactions.sightOf(scriptWorld(), player);
    }

    ActionResult hostSeeFrom(EntityRef player, EntityRef eye)
    {
        return dmangos.world.spells.scriptactions.seeFrom(scriptWorld(), player, eye);
    }

    ActionResult hostPossessSpellSet(EntityRef creature, uint set)
    {
        return dmangos.world.spells.scriptactions.possessSpellSet(scriptWorld(), creature, set);
    }

    EntityRef hostOwnerOf(EntityRef creature)
    {
        // (`creatureAt`, not `creatureHost`: a pet has an owner too, and is no creature by its guid)
        auto map = scriptWorld();
        auto c = map is null ? null : map.creatureAt(creature.guid);
        return c is null || c.ai is null ? EntityRef.init : c.ai.hostOwner();
    }

    uint hostAuraCount(EntityRef who, uint spell)
    {
        return dmangos.world.spells.scriptactions.auraCount(scriptWorld(), who, spell);
    }

    ActionResult hostSetAuraStacks(EntityRef who, uint spell, uint stacks)
    {
        return dmangos.world.spells.scriptactions.setAuraStacks(scriptWorld(), who, spell, stacks);
    }

    ActionResult hostExtendAura(EntityRef who, uint spell, int ms)
    {
        return dmangos.world.spells.scriptactions.extendAura(scriptWorld(), who, spell, ms);
    }

    QuestProgress hostQuestOf(EntityRef player, uint quest)
    {
        auto session = dmangos.world.spells.scriptactions.playerOf(scriptWorld(), player);
        return session is null ? QuestProgress.none : session.scriptHooks.questStatusOf(quest);
    }

    float hostDismount(EntityRef player)
    {
        return dmangos.world.spells.scriptactions.dismount(scriptWorld(), player);
    }

    bool hostMounted(EntityRef player)
    {
        auto p = dmangos.world.spells.scriptactions.playerOf(scriptWorld(), player);
        return p !is null && p.mounting.mounted;
    }

    bool hostFliesMounted(EntityRef player)
    {
        return dmangos.world.spells.scriptactions.fliesMounted(scriptWorld(), player);
    }

    ActionResult hostInebriate(EntityRef player, int points)
    {
        return dmangos.world.spells.scriptactions.inebriate(scriptWorld(), player, points);
    }

    ActionResult hostSetDisplay(EntityRef who, uint model)
    {
        return dmangos.world.spells.scriptactions.setDisplay(scriptWorld(), who, model);
    }

    ActionResult hostRelayOn(EntityRef creature, int id, EntityRef target)
    {
        auto h = dmangos.world.spells.scriptactions.creatureHost(scriptWorld(), creature);
        if (h is null)
            return ActionResult.notHere;
        h.hostRelay(id, target);
        return ActionResult.ok;
    }

    ActionResult hostSetMaxHealth(EntityRef creature, uint health)
    {
        return dmangos.world.spells.scriptactions.setCreatureMaxHealth(scriptWorld(), creature, health);
    }

    ActionResult hostAiEventOf(EntityRef creature, uint type, EntityRef invoker)
    {
        return dmangos.world.spells.scriptactions.aiEventTo(scriptWorld(), creature, type, invoker);
    }

    ActionResult hostInterruptOf(EntityRef who)
    {
        return dmangos.world.spells.scriptactions.interruptCast(scriptWorld(), who);
    }

    ActionResult hostTurn(EntityRef who, float by)
    {
        auto map = scriptWorld();
        if (map is null)
            return ActionResult.notHere;
        auto c = map.creatureAt(who.guid);
        if (c is null || c.ai is null)
            return ActionResult.notAllowed;
        c.ai.hostFaceAngle(c.position.orientation + by);
        return ActionResult.ok;
    }

    ActionResult hostCastAt(EntityRef caster, uint spell, Location at)
    {
        return dmangos.world.spells.scriptactions.castAt(scriptWorld(), caster, spell, at);
    }

    ActionResult hostWhisperFrom(EntityRef speaker, uint text, EntityRef player)
    {
        return dmangos.world.spells.scriptactions.whisperFrom(scriptWorld(), speaker, text, player);
    }

    ActionResult hostKnockBack(EntityRef who, float angle, float speed, float vertical)
    {
        return dmangos.world.spells.scriptactions.knockBack(scriptWorld(), who, angle, speed, vertical);
    }

    EntityRef hostVictimOf(EntityRef creature)
    {
        auto map = scriptWorld();
        auto c = map is null ? null : map.creatureAt(creature.guid);
        if (map !is null && c is null)
            if (auto player = map.find(creature.guid))
                return EntityRef(player.state.values.target);
        return c is null || c.ai is null ? EntityRef.init : c.ai.hostVictim();
    }

    ActionResult hostSetAuraAmount(EntityRef who, uint spell, ubyte effect, int amount)
    {
        return dmangos.world.spells.scriptactions.setAuraAmount(scriptWorld(), who, spell, effect, amount);
    }

    ActionResult hostSetAuraValue(EntityRef who, uint spell, int value)
    {
        return dmangos.world.spells.scriptactions.setAuraValue(scriptWorld(), who, spell, value);
    }

    int hostAuraValue(EntityRef who, uint spell)
    {
        return dmangos.world.spells.scriptactions.auraValue(scriptWorld(), who, spell);
    }

    uint hostBaseHealth(EntityRef who)
    {
        auto map = scriptWorld();
        auto fields = map is null ? null : map.unit(who.guid).fields;
        return fields is null ? 0 : fields.baseHealth;
    }

    uint hostMaxHealth(EntityRef who)
    {
        import dmangos.world.objects.updatefields : UNIT_FIELD_MAXHEALTH;

        auto map = scriptWorld();
        if (map is null) return 0;
        auto fields = map.unit(who.guid).fields;
        return fields is null ? 0 : fields.maxHealth;
    }

    bool hostPlayerControlled(EntityRef who)
    {
        if (who.isPlayer) return true;
        auto map = scriptWorld();
        if (map is null) return false;
        auto unit = map.unit(who.guid);
        return unit && unit.relating.playerControlled;
    }

    import dmangos.scripting.api : ActionResult, EntityRef, StandState;
    static import dmangos.world.spells.scriptactions;

    uint hostRandom(uint below)
    {
        import std.random : uniform;

        auto map = scriptWorld();
        return below == 0 || map is null ? 0 : uniform(0, below, map.random);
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
        if (auto h = dmangos.world.spells.scriptactions.creatureHost(scriptWorld(), speaker))
            return h.hostSay(entry, target);
        auto p = dmangos.world.spells.scriptactions.playerOf(scriptWorld(), speaker);
        return p is null ? ActionResult.notHere : p.scriptHooks.sayAsPlayer(entry, target.guid);
    }

    ActionResult hostPlayVisual(EntityRef who, uint kit)
    {
        return dmangos.world.spells.scriptactions.playVisual(scriptWorld(), who, kit);
    }

    ActionResult hostPlayEmote(EntityRef who, uint emote)
    {
        return dmangos.world.spells.scriptactions.playEmote(scriptWorld(), who, emote);
    }

    size_t hostPlayersAround(EntityRef of, float range, EntityRef[] into)
    {
        return dmangos.world.spells.scriptactions.playersNear(scriptWorld(), of, range, into);
    }

    size_t hostEnemiesNear(EntityRef of, float range, EntityRef[] into)
    {
        return dmangos.world.spells.scriptactions.enemiesNear(scriptWorld(), of, range, into);
    }

    size_t hostCreaturesNearby(EntityRef of, uint entry, float range, EntityRef[] into)
    {
        auto h = dmangos.world.spells.scriptactions.creatureHost(scriptWorld(), of);
        if (h !is null)
            return h.hostCreaturesNearby(entry, range, into);
        return dmangos.world.spells.scriptactions.creaturesAround(scriptWorld(), of, entry, range, into);
    }

    ActionResult hostSetFactionOf(EntityRef creature, uint faction)
    {
        auto h = dmangos.world.spells.scriptactions.creatureHost(scriptWorld(), creature);
        if (h is null)
            return ActionResult.notHere;
        h.hostSetFaction(faction);
        return ActionResult.ok;
    }

    ActionResult hostForceReaction(EntityRef player, uint faction, ubyte rank, bool on)
    {
        return dmangos.world.spells.scriptactions.forceReaction(scriptWorld(), player, faction, rank, on);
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

    uint hostRaidShipEntry(EntityRef player)
    {
        import dmangos.world.objects.movement : MovementFlags;
        import dmangos.world.objects.transports : raidShipOn;

        auto map = scriptWorld();
        if (map !is null && player.isPlayer)
            if (auto unit = map.unit(player.guid))
                if (auto session = unit.session)
                {
                    const ref movement = session.state.movement;
                    if (movement.has(MovementFlags.onTransport))
                        if (auto ship = raidShipOn(map, movement.transportGuid))
                            return ship.entry;
                }
        return 0;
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

    int hostMaxPower(EntityRef who, ubyte kind)
    {
        return dmangos.world.spells.scriptactions.maxPower(scriptWorld(), who, kind);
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
        return dmangos.world.spells.scriptactions.hasAura(scriptWorld(), who, spell);
    }

    ubyte hostRaceOf(EntityRef who)
    {
        return dmangos.world.spells.scriptactions.playerByte(scriptWorld(), who, 0, 0);
    }

    ubyte hostClassOfUnit(EntityRef who)
    {
        return dmangos.world.spells.scriptactions.playerByte(scriptWorld(), who, 1, 0);
    }

    ActionResult hostStandStateOf(EntityRef creature, StandState state)
    {
        auto h = dmangos.world.spells.scriptactions.creatureHost(scriptWorld(), creature);
        if (h is null)
            return ActionResult.notHere;
        h.hostStandState(state);
        return ActionResult.ok;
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
        auto map = scriptWorld();
        auto c = map is null ? null : map.creatureAt(creature.guid);
        if (c is null || c.ai is null)
            return ActionResult.notHere;
        c.ai.despawnFor(delayMs); // (a corpse too)
        return ActionResult.ok;
    }

    ActionResult hostTransformModel(EntityRef who, uint model)
    {
        return dmangos.world.spells.scriptactions.transformModel(scriptWorld(), who, hostSpellId(), model);
    }
}
