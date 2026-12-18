/**
 * 3.3.5a: Wrath Classic's Titan Rune dungeons (`classic_changes.titan_rune_protocol`; patches 3.4.1 and 3.4.2). A
 * Mysterious Device stands inside each Wrath heroic dungeon's entrance (our game object, 4197300: tools/world/
 * import-trinity.py `titan_rune_devices`). "All 5 players in the group interact with the Mysterious Device" (3.4.1's
 * notes) and the copy's Defense Protocol begins: its creatures' health and damage rise, and each boss drops one more
 * item, of the 10-player Naxxramas and Obsidian Sanctum (Alpha) or of 10-player Ulduar (Beta).
 *
 * Blizzard gave no figures for the health and damage; the defaults are the players' reports (README). Not built: the
 * dungeons' own rune effects, Sidereal Essence and Defiler's Scourgestones (no such items in 3.3.5a), Gamma (its
 * loot is newer than 3.3.5a's), the device's gossip to choose (the realm's protocol is the one). A protocol begun is
 * the copy's (`TitanRunes`, the world's `Dungeons.titanRunes`): saved (`dmangos_titan_rune`), read back after a
 * restart or by the next node to host the dungeon, and gone with the copy.
 */
module dmangos.world.instances.titanrunes;

import dmangos.world.character : Character;
import dmangos.world.character.loot : Loot, LootItem, LootStoreItem, LootTemplate;
import dmangos.world.core.map : Map;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.data.database : TitanRuneRecord;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.world.spells : SpellInfo;

/// Our Mysterious Device (a goober with the Archivum Console's look).
enum uint mysteriousDevice = 4_197_300;

/// Emergency Mode (64582, 3.3.5a `Spell.dbc`: a titan device's, in Ulduar): its health and damage done percents
/// carry the protocol's on each creature.
enum uint emergencyMode = 64_582;

/// The Wrath dungeons a protocol may run in (their maps), on heroic.
static immutable uint[16] wrathDungeons = [574, 575, 576, 578, 595, 599, 600, 601, 602, 604, 608, 619, 632, 650,
    658, 668];

/// The 10-player bosses whose loot a boss drops one of: Alpha's (Naxxramas, Sartharion) and Beta's (Ulduar).
static immutable uint[] alphaBosses = [15_956, 15_953, 15_952, 15_954, 15_936, 16_011, 16_061, 16_060, 16_028,
    15_931, 15_932, 15_928, 15_989, 15_990, 28_860];
static immutable uint[] betaBosses = [33_113, 33_118, 33_186, 33_293, 32_867, 32_927, 32_857, 32_930, 33_515,
    33_271, 33_288]; /// ditto

/// A copy's protocol: the players who used its device, then the protocol begun.
struct Protocol
{
    bool[ulong] ready; /// those who used the device
    ubyte level;       /// 1 Alpha, 2 Beta; 0 not begun
    uint health;       /// the creatures' health, in percent more
    uint damage;       /// ... and their damage
    uint[ulong] baseHealth; /// the creatures' most health before it, by guid
}

/// A world's dungeon copies' protocols, by instance id (on the world's thread, as its maps).
final class TitanRunes
{
    private Protocol[uint] protocols;

    /// The protocol of the copy `instance` (without its device's users); level 0: none.
    Protocol protocolOf(uint instance)
    {
        if (auto found = instance in protocols)
            return Protocol(null, found.level, found.health, found.damage, null);
        return Protocol.init;
    }

    /// A protocol saved before (`loadInstances`), its copy's again.
    void restore(const TitanRuneRecord saved)
    {
        auto protocol = &protocols.require(saved.instance, Protocol.init);
        protocol.level = saved.level;
        protocol.health = saved.health;
        protocol.damage = saved.damage;
    }

    /// The copy `instance` is gone (reset), or another node's: its protocol with it.
    void forget(uint instance)
    {
        protocols.remove(instance);
    }
}

/// The protocols of `map`'s world; null without one (a test's map).
private TitanRunes runesOf(Map map)
{
    return map is null || map.world is null ? null : map.world.titanRunes;
}

/// The protocol of `map`'s copy `instance`; level 0: none.
private Protocol protocolOf(Map map, uint instance)
{
    auto runes = runesOf(map);
    return runes is null ? Protocol.init : runes.protocolOf(instance);
}

/**
 * `who` used `device`: once every player in the copy has (and at least `titan_rune_players`), the copy's protocol
 * begins. Not the device, or not a Wrath heroic dungeon under the rule: nothing.
 */
void titanRuneDeviceUsed(Character who, GameObject device)
{
    import std.algorithm.searching : canFind;
    import std.format : format;

    if (device.template_ is null || device.template_.entry != mysteriousDevice)
        return;
    const rules = who.env.settings.classicChanges;
    auto map = who.map;
    auto runes = runesOf(map);
    if (!rules.titanRuneProtocol || runes is null || !map.instanceId || !map.heroic || !wrathDungeons[].canFind(map.id))
        return;
    uint present, ready;
    auto protocol = &runes.protocols.require(map.instanceId, Protocol.init);
    if (protocol.level != 0)
        return who.systemMessage("The Defense Protocol is already active.");
    protocol.ready[who.state.guid] = true;
    foreach (inhabitant; map.playersNow())
    {
        ++present;
        ready += (inhabitant.state.guid in protocol.ready) !is null;
    }
    const begins = ready == present && present >= rules.titanRunePlayers;
    if (begins)
    {
        protocol.level = cast(ubyte) rules.titanRuneProtocol;
        protocol.health = rules.titanRuneHealth;
        protocol.damage = rules.titanRuneDamage;
        who.env.worldDatabase.saveTitanRune(TitanRuneRecord(map.instanceId, protocol.level, protocol.health,
            protocol.damage));
    }
    if (!begins)
        return who.systemMessage(format!"The device awaits the others (%s of %s)."(ready,
            present > rules.titanRunePlayers ? present : rules.titanRunePlayers));
    const spell = who.env.worldData.spells.spell(emergencyMode);
    foreach (creature; map.creaturesNear(who.state.position, 100_000)) // (those loaded; the rest as they fight)
        takeProtocol(map, creature, spell);
    foreach (inhabitant; map.playersNow())
        if (auto player = cast(Character) inhabitant)
            player.systemMessage(rules.titanRuneProtocol == 1 ? "Defense Protocol Alpha is active."
                : "Defense Protocol Beta is active.");
}

/// `creature` starts a fight: in a protocol's copy it takes the protocol, if it has not.
void titanRuneFight(Map map, Creature creature, scope const(SpellInfo)* delegate(uint) spellInfo)
{
    if (creature.instanceId && protocolOf(map, creature.instanceId).level)
        takeProtocol(map, creature, spellInfo(emergencyMode));
}

/**
 * `creature` takes its copy's protocol: Emergency Mode for its damage (combat reads a creature's damage auras), and
 * its most health set from what it had before (a creature's health takes no aura): once however often it fights.
 */
private void takeProtocol(Map map, Creature creature, const(SpellInfo)* spell)
{
    import std.typecons : Yes;
    import dmangos.world.spells.auras : makeAura;

    auto runes = runesOf(map);
    auto protocol = runes is null ? null : creature.instanceId in runes.protocols;
    if (spell is null || protocol is null || !protocol.level || !creature.alive || creature.petOwner
            || creature.auras.find(emergencyMode))
        return;
    const base = protocol.baseHealth.require(creature.guid, creature.values.maxHealth);
    bool isNew;
    creature.auras.apply(makeAura(spell, creature.guid, creature.values.level, -1, Yes.positive,
        [cast(int) protocol.damage, 0, 0]), creature.values, isNew);
    creature.values.setMaxHealth(base + cast(uint) (ulong(base) * protocol.health / 100));
    creature.values.setHealth(creature.values.maxHealth);
    if (map !is null && map.findObject(creature.guid) is creature)
        map.flushObjectChanges(creature);
}

/// A boss of a protocol's copy drops one more item: one of its protocol's pool (`alphaBosses`, `betaBosses`).
void titanRuneDrop(const WorldData data, Map map, Creature boss, Loot loot, bool delegate(uint) meets,
    bool delegate(ulong, const LootItem) allowed)
{
    import std.random : uniform;
    import dmangos.world.instances.encounterend : endsEncounter;

    if (!boss.instanceId || !(endsEncounter(boss) || encounterCreature(data, boss)))
        return;
    const level = protocolOf(map, boss.instanceId).level;
    const pool = level ? poolOf(data, level) : null;
    if (!pool.length)
        return;
    auto one = new LootTemplate;
    LootStoreItem item = {item: pool[uniform(0, pool.length, map.random)]};
    one.add(item);
    loot.fill(one, data.loot, data.items, map.random, meets, allowed);
}

/// Whether `creature` is one of its dungeon's encounters (`instance_encounter`'s kill credits): a Wrath dungeon's
/// boss is mostly an elite of no script (Prince Keleseth's rank is 1).
private bool encounterCreature(const WorldData data, const Creature creature)
{
    import std.algorithm.searching : canFind;

    if (const encounters = creature.spawn.map in data.encounterCreatureById)
        return encounters.values.canFind(creature.spawn.entry);
    return false;
}

/// The items of the protocol `level`'s pool: the epic gear its bosses drop (through their references).
const(uint)[] poolOf(const WorldData data, ubyte level)
{
    import std.algorithm.sorting : sort;

    bool[uint] found;
    foreach (boss; level == 1 ? alphaBosses : level == 2 ? betaBosses : null)
        if (const template_ = boss in data.creatureTemplates)
            if (template_.lootId)
                collect(data, data.loot.creature[template_.lootId], found, 0);
    auto items = found.keys;
    sort(items);
    return items;
}

/// The epic equipment `loot` drops, its references' too (a few deep).
private void collect(const WorldData data, const LootTemplate loot, ref bool[uint] found, int depth)
{
    enum uint epic = 4;
    if (loot is null || depth > 3)
        return;
    void take(ref const LootStoreItem e)
    {
        if (e.mincountOrRef < 0)
            return collect(data, data.loot.reference[-e.mincountOrRef], found, depth + 1);
        if (const proto = e.item in data.items)
            if (proto.details.quality == epic && proto.inventoryType != 0)
                found[e.item] = true;
    }
    foreach (ref e; loot.entries)
        take(e);
    foreach (ref g; loot.groups)
    {
        foreach (ref e; g.explicitlyChanced)
            take(e);
        foreach (ref e; g.equalChanced)
            take(e);
    }
}

// A protocol begun is saved; read back, it is its copy's again; gone with the copy (`deleteInstance`, `forget`).
unittest
{
    import dmangos.world.data.database : MemoryWorldDatabase;

    auto db = new MemoryWorldDatabase;
    db.saveInstance(7, 574, 0, 1);
    db.saveTitanRune(TitanRuneRecord(7, 2, 200, 40));
    db.saveTitanRune(TitanRuneRecord(7, 1, 100, 30)); // (one row by copy)
    auto runes = new TitanRunes;
    foreach (rune; db.loadInstances().titanRunes)
        runes.restore(rune);
    const protocol = runes.protocolOf(7);
    assert(protocol.level == 1 && protocol.health == 100 && protocol.damage == 30 && !runes.protocolOf(8).level);
    runes.forget(7);
    assert(!runes.protocolOf(7).level);
    db.deleteInstance(7);
    assert(!db.loadInstances().titanRunes.length);
}
