/**
 * The Classic character boost (`classic_changes.character_boost`): `.character boost` takes the selected player to
 * level 58 on 2.4.3 (Burning Crusade Classic's Dark Portal Pass) or 70 on 3.3.5a (Wrath Classic's Northrend
 * Upgrade), with what Blizzard's announcements list (worldofwarcraft.blizzard.com news 23670021, May 2021;
 * 23846694, August 2022):
 *
 * $(UL
 *   $(LI 2.4.3: "a set of level 58 magic (green) quality gear", "up to four Huge Brown Sack bags (12 slots each)",
 *        "Apprentice Riding skill", a "race-specific mount", "weapon skills up to level 58", "access to certain flight
 *        paths" and "a little bit of gold"; not for blood elves or draenei.)
 *   $(LI 3.3.5a: "a set of level 70 Uncommon (green) quality gear", "up to four Draenic Leather Pack bags (14 slots
 *        each)", "Expert Riding skill", "a race-specific epic ground mount", "a faction-specific rare flying mount",
 *        "weapon skills up to level 70", "access to Azeroth and Outland flight paths" and some gold; not for Death
 *        Knights.))
 *
 * Ours, where the notes say no more: the gear is the data's own green items (fixed stats, from quests and loot), the
 * best for the class's usual role by `boostGear`; "certain flight paths" on 2.4.3 are those of Azeroth; the gold is
 * 20 (58) or 100 (70); Defense rises with the weapon skills; the race's capital is set to Friendly (Blizzard's
 * support article, as reported: not read here). Neither note says where the character goes: it stays.
 */
module dmangos.world.gm.boost;

import std.format : format;
import dmangos.clientversion : ClientVersion, isWotlk, since;
import dmangos.rules : rules;
import dmangos.world.character : Character;
import dmangos.world.core.defines : PlayerClass;
import dmangos.world.data.clientdata : Team;
import dmangos.world.data.worlddata : ItemTemplate, WorldData;
import std.typecons : Yes;
import dmangos.world.gm.call;

/// The level a boost reaches on this server's version (0: none on 1.12).
enum uint boostLevel = rules.boostLevel;

/// `.character boost`: the selected player (or oneself) boosted, as the module says.
@needs(Target.playerOrSelf)
Result handleBoostCommand(GmCall gm, WorldData worldData)
{
    auto target = gm.target;
    if (!gm.settings.classicChanges.characterBoost || !boostLevel)
    {
        gm.fail("The character boost is off on this realm (classic_changes.character_boost).");
        return Result.done;
    }
    if (const refusal = boostRefusal(target.state.race, target.state.classId, target.state.level))
    {
        gm.fail(refusal);
        return Result.done;
    }
    gm.log(format!"boosted %s to level %u"(target.state.name, boostLevel));
    boost(target, worldData);
    target.greenSystemMessage(format!"You have been boosted to level %u."(boostLevel));
    gm.ok(format!"%s boosted to level %u."(target.state.name, boostLevel));
    return Result.done;
}

/// Why a character of `race` and `classId` at `level` may not be boosted; null if it may.
string boostRefusal(uint race, uint classId, uint level)
{
    enum uint bloodElf = 10, draenei = 11, deathKnight = 6;
    if (!isWotlk && (race == bloodElf || race == draenei))
        return "Blood elves and draenei cannot be boosted.";
    if (rules.deathKnights && classId == deathKnight)
        return "Death Knights cannot be boosted.";
    if (level >= boostLevel)
        return format!"The character is level %u already."(boostLevel);
    return null;
}

/// The boost itself, on `me` (see the module).
package(dmangos.world) void boost(Character me, const WorldData data)
{
    import dmangos.world.core.money : Copper;

    me.gmActions.applyLevel(boostLevel);
    // Riding: Apprentice; 3.3.5a's Journeyman and Expert after it.
    enum uint riding = 762;
    foreach (spell; [33_388u] ~ since(ClientVersion.wotlk, [33_391u, 34_090]))
        learn(me, spell);
    me.gmActions.applySkill(riding, rules.boostRiding, rules.boostRiding);
    const gear = boostGear(data, me.state.classId, me.state.race, me.env.clientData.teamForRace(me.state.race)
        == Team.alliance, boostLevel);
    learnProficiencies(me, data, gear);
    // Weapon skills (and Defense) at the level's most.
    enum uint defense = 95;
    const most = cast(ushort) (boostLevel * 5);
    foreach (skill; weaponSkillIds ~ defense)
        if (me.state.skillValue(skill)[1])
            me.gmActions.applySkill(skill, most, most);
    // Bags first (so what is worn now has room), then the gear, then the mounts.
    foreach (_; 0 .. 4)
        me.gmActions.giveItem(rules.boostBag, 1);
    equipBags(me);
    foreach (pick; gear)
        wear(me, pick.slot, pick.item);
    foreach (mount; boostMounts(me.state.race, me.env.clientData.teamForRace(me.state.race)
            == Team.alliance))
        me.gmActions.giveItem(mount, 1);
    knowFlightPaths(me);
    befriendCapital(me);
    me.state.receive(Copper(rules.boostGold * 10_000));
    me.flushInventory(Yes.moneyChanged);
    me.gmActions.savePlayer();
}

/// `spell` learned, unless known.
private void learn(Character me, uint spell)
{
    if (!me.state.knowsSpell(spell))
        me.spellbook.learn(spell);
}

/**
 * What `gear` needs to be worn: its weapons' proficiencies (spell and skill), and the class's plate or mail, which a
 * trainer teaches at 40.
 */
private void learnProficiencies(Character me, const WorldData data, const BoostPick[] gear)
{
    enum uint weapon = 2;
    // By weapon subclass: one-handed axe, two-handed axe, bow, gun, one-handed mace, two-handed mace, polearm,
    // one-handed sword, two-handed sword, -, staff, -, -, fist weapon, -, dagger, thrown, -, crossbow, wand.
    static immutable uint[20] proficiency = [196, 197, 264, 266, 198, 199, 200, 201, 202, 0, 227, 0, 0, 15_590, 0,
        1180, 2567, 0, 5011, 5009];
    static immutable uint[20] skill = [44, 172, 45, 46, 54, 160, 229, 43, 55, 0, 136, 0, 0, 473, 0, 173, 176, 0, 226,
        228];
    foreach (pick; gear)
        if (const proto = pick.item in data.items)
            if (proto.itemClass == weapon && proto.subClass < proficiency.length && proficiency[proto.subClass])
            {
                learn(me, proficiency[proto.subClass]);
                if (!me.state.skillValue(skill[proto.subClass])[1])
                    me.gmActions.applySkill(skill[proto.subClass], 1, 1);
            }
    enum uint plateMail = 750, mail = 8737, plateSkill = 293, mailSkill = 413;
    const armour = armourOf(me.state.classId);
    if (armour == 4 || armour == 3)
    {
        learn(me, armour == 4 ? plateMail : mail);
        me.gmActions.applySkill(armour == 4 ? plateSkill : mailSkill, 1, 1);
    }
}

/// The weapon skills: swords, axes, bows, guns, maces, two-handed swords, staves, two-handed maces, unarmed,
/// two-handed axes, daggers, thrown, crossbows, wands, polearms, fist weapons (`SkillLine.dbc`).
static immutable uint[] weaponSkillIds = [43, 44, 45, 46, 54, 55, 136, 160, 162, 172, 173, 176, 226, 228, 229, 473];

/// The bags carried put in the empty bag slots.
private void equipBags(Character me)
{
    import dmangos.world.core.defines : inventorySlotBagStart, inventorySlotBagEnd, inventorySlotItemStart,
        inventorySlotItemEnd, inventorySlotBag0;
    import dmangos.world.character.itempos : itemPos;

    auto inventory = me.state.inventory;
    foreach (ubyte slot; inventorySlotItemStart .. inventorySlotItemEnd)
    {
        auto item = inventory[inventorySlotBag0, slot];
        if (item is null || item.proto is null || !item.proto.containerSlots)
            continue;
        foreach (ubyte bagSlot; inventorySlotBagStart .. inventorySlotBagEnd)
            if (inventory[inventorySlotBag0, bagSlot] is null)
            {
                inventory.remove(inventorySlotBag0, slot);
                inventory.equip(itemPos(inventorySlotBag0, bagSlot), item);
                break;
            }
    }
    me.flushInventory();
}

/// `entry` worn at equipment `slot`: what is worn there now goes into the bags (if there is no room, the new item
/// does instead).
private void wear(Character me, ubyte slot, uint entry)
{
    import std.typecons : No;
    import dmangos.world.character.inventory : InventoryResult, ItemPosCount;
    import dmangos.world.core.defines : inventorySlotBag0, nullBag, nullSlot;

    auto inventory = me.state.inventory;
    if (auto worn = inventory[inventorySlotBag0, slot])
    {
        ItemPosCount[] dest;
        ubyte bagSlot;
        if (inventory.canStore(nullBag, nullSlot, dest, worn, No.swap, bagSlot) != InventoryResult.ok)
            return cast(void) me.gmActions.giveItem(entry, 1);
        inventory.remove(inventorySlotBag0, slot);
        inventory.store(dest, worn);
    }
    ushort dest;
    if (inventory.canEquipNew(slot, dest, entry, No.swap) != InventoryResult.ok)
        return cast(void) me.gmActions.giveItem(entry, 1);
    if (auto item = inventory.equipNew(dest, entry))
        me.bags.sendNewItem(item, 1, No.received, Yes.created, No.showInChat);
    me.flushInventory();
}

/// Every flight path of the character's side on the boost's continents: Azeroth's; 3.3.5a's Outland's too.
private void knowFlightPaths(Character me)
{
    const side = me.env.clientData.teamForRace(me.state.race) == Team.alliance ? 1 : 0;
    foreach (id; 1 .. me.env.clientData.taxiNodes.idLimit)
        if (const node = me.env.clientData.taxiNodes.lookup(id))
            if (node.mountCreature[side] && (node.mapId <= 1 || (isWotlk && node.mapId == 530)))
                me.taxi.learnFlightNode(id);
}

/// The race's capital at Friendly at least.
private void befriendCapital(Character me)
{
    enum int friendly = 3000;
    static immutable uint[12] capitals = [0, 72, 76, 47, 69, 68, 81, 54, 530, 0, 911, 930];
    const faction = me.state.race < capitals.length ? capitals[me.state.race] : 0;
    if (!faction || me.state.reputation is null)
        return;
    const standing = me.state.reputation.standingWith(faction);
    if (standing < friendly)
        me.reputations.modifyReputation(faction, friendly - standing, noSpillover: true);
}

/// The mounts of a boost for `race`: its own (epic on 3.3.5a) and, on 3.3.5a, its side's flying mount.
uint[] boostMounts(uint race, bool alliance)
{
    // Human, orc, dwarf, night elf, undead, tauren, gnome, troll, -, blood elf, draenei.
    static immutable uint[12] apprentice = [0, 5656, 5668, 5872, 8631, 13_331, 15_277, 8563, 8588, 0, 28_927, 28_481];
    static immutable uint[12] epic = [0, 18_777, 18_796, 18_786, 18_766, 13_334, 18_795, 18_772, 18_788, 0, 28_936,
        29_745];
    const own = race < apprentice.length ? (isWotlk ? epic : apprentice)[race] : 0;
    uint[] mounts = own ? [own] : null;
    if (isWotlk)
        mounts ~= alliance ? 25_470 : 25_474; // Golden Gryphon, Tawny Wind Rider
    return mounts;
}

/// An item to wear and where.
struct BoostPick
{
    ubyte slot;  /// the equipment slot
    uint item;   /// the item's entry
}

/**
 * The boost's gear for a class: per slot, the green item of fixed stats (a quest's reward or loot) of the highest
 * required level up to `level` and at most ten below, of the class's armour and weapons, best by the class's usual
 * role's stats (`statWeights`). A slot no item fits stays empty.
 */
BoostPick[] boostGear(const WorldData data, uint classId, uint race, bool alliance, uint level)
{
    import std.algorithm.sorting : sort;
    import std.typecons : Tuple;

    alias Candidate = Tuple!(float, "score", uint, "entry");
    const role = roleOf(classId);
    bool[uint] obtainable = obtainableItems(data);
    Candidate[][19] candidates;
    foreach (entry, ref proto; data.items)
    {
        if (entry !in obtainable || !fits(proto, classId, race, alliance, level))
            continue;
        const score = scoreOf(proto, role);
        if (score > 0)
            foreach (slot; slotsFor(proto, classId))
                candidates[slot] ~= Candidate(score, entry);
    }
    BoostPick[] picks;
    uint firstRing;
    foreach (ubyte slot; 0 .. 19)
    {
        candidates[slot].sort!((a, b) => a.score > b.score || (a.score == b.score && a.entry < b.entry));
        foreach (c; candidates[slot])
            if (slot != 11 || c.entry != firstRing) // (the second finger: another ring)
            {
                picks ~= BoostPick(slot, c.entry);
                if (slot == 10)
                    firstRing = c.entry;
                break;
            }
    }
    return picks;
}

private enum Role { strength, agility, caster }

private Role roleOf(uint classId)
{
    switch (classId)
    {
        case PlayerClass.warrior, PlayerClass.paladin: return Role.strength;
        case PlayerClass.hunter, PlayerClass.rogue: return Role.agility;
        default: return Role.caster;
    }
}

/// The items a player can come by: quests' rewards and what loot holds.
private bool[uint] obtainableItems(const WorldData data)
{
    bool[uint] found;
    foreach (ref quest; data.quests.quests)
    {
        foreach (item; quest.rewChoiceItemId)
            found[item] = true;
        foreach (item; quest.rewItemId)
            found[item] = true;
    }
    foreach (store; [data.loot.creature, data.loot.reference, data.loot.gameObject, data.loot.item])
        foreach (_, template_; store.templates)
        {
            foreach (ref e; template_.entries)
                found[e.item] = true;
            foreach (ref g; template_.groups)
            {
                foreach (ref e; g.explicitlyChanced)
                    found[e.item] = true;
                foreach (ref e; g.equalChanced)
                    found[e.item] = true;
            }
        }
    return found;
}

/// Whether `proto` is a green of fixed stats `classId` and `race` may wear at `level`, of the class's armour.
private bool fits(ref const ItemTemplate proto, uint classId, uint race, bool alliance, uint level)
{
    enum uint green = 2, armour = 4, weapon = 2;
    const itemsLevel = levelOf(proto);
    if (proto.details.quality != green || proto.randomProperty || proto.randomSuffix || proto.requiredSkill
            || proto.requiredReputationFaction || itemsLevel > level || itemsLevel + 10 < level)
        return false;
    if ((proto.allowableClass & 0x7FF) != 0x7FF && proto.allowableClass && !(proto.allowableClass & (1 << (classId - 1))))
        return false;
    if (proto.allowableRace && (proto.allowableRace & 0x7FF) != 0x7FF && !(proto.allowableRace & (1 << (race - 1))))
        return false;
    if (!proto.sideAllows(alliance))
        return false;
    if (proto.itemClass == armour)
    {
        enum uint miscellaneous = 0, shield = 6;
        if (proto.subClass == shield)
            return classId == PlayerClass.shaman;
        return proto.subClass == miscellaneous ? true : proto.subClass == armourOf(classId) || proto.inventoryType == 16;
    }
    return proto.itemClass == weapon;
}

/**
 * The level `proto` is for: its required level; without one (3.3.5a's data has none for most of Outland's quest
 * rewards), its item level's: the same to 60, then Outland's 60 to 115 over levels 60 to 70, Northrend's past it.
 */
private uint levelOf(ref const ItemTemplate proto)
{
    if (proto.requiredLevel)
        return proto.requiredLevel;
    const itemLevel = proto.details.itemLevel;
    return itemLevel <= 60 ? itemLevel : itemLevel <= 115 ? 60 + (itemLevel - 60) * 10 / 55 : 71 + (itemLevel - 116) / 6;
}

/// The armour a class wears at a boost's level: plate, mail, leather or cloth.
private uint armourOf(uint classId)
{
    switch (classId)
    {
        case PlayerClass.warrior, PlayerClass.paladin: return 4;
        case PlayerClass.hunter, PlayerClass.shaman: return 3;
        case PlayerClass.rogue, PlayerClass.druid: return 2;
        default: return 1;
    }
}

/// The equipment slots `proto` would fill for `classId`: none if not its kind of weapon.
private ubyte[] slotsFor(ref const ItemTemplate proto, uint classId)
{
    enum uint weapon = 2;
    // By inventory type: head, neck, shoulders, -, chest, waist, legs, feet, wrists, hands, finger, trinket, ...
    switch (proto.inventoryType)
    {
        case 1: return [0];
        case 2: return [1];
        case 3: return [2];
        case 5, 20: return [4];
        case 6: return [5];
        case 7: return [6];
        case 8: return [7];
        case 9: return [8];
        case 10: return [9];
        case 11: return [10, 11];
        case 16: return [14];
        case 14: return classId == PlayerClass.shaman ? [ubyte(16)] : null;
        default: break;
    }
    if (proto.itemClass != weapon)
        return null;
    const sub = proto.subClass, type = proto.inventoryType;
    enum ubyte mainHand = 15, offHand = 16, ranged = 17;
    switch (classId)
    {
        case PlayerClass.warrior, PlayerClass.paladin:
            if (type == 17 && (sub == 1 || sub == 5 || sub == 8))
                return [mainHand];
            return classId == PlayerClass.warrior && (sub == 2 || sub == 3 || sub == 18) ? [ranged] : null;
        case PlayerClass.hunter:
            if (type == 17 && (sub == 1 || sub == 6 || sub == 8 || sub == 10))
                return [mainHand];
            return sub == 2 || sub == 3 || sub == 18 ? [ranged] : null;
        case PlayerClass.rogue:
            if ((type == 13 || type == 21 || type == 22) && (sub == 0 || sub == 4 || sub == 7 || sub == 13 || sub == 15))
                return type == 21 ? [mainHand] : type == 22 ? [offHand] : [mainHand, offHand];
            return sub == 16 || sub == 2 || sub == 3 || sub == 18 ? [ranged] : null;
        case PlayerClass.shaman: // a one-handed axe or mace, or a staff
            return ((type == 13 || type == 21) && (sub == 0 || sub == 4)) || (type == 17 && sub == 10) ? [mainHand] : null;
        default: // priest, mage, warlock, druid: a staff; a wand for the first three
            if (type == 17 && sub == 10)
                return [mainHand];
            return sub == 19 && classId != PlayerClass.druid ? [ranged] : null;
    }
}

/// `proto`'s worth to `role`: its stats, weighted; a weapon's damage a second for the fighters; a little armour.
private float scoreOf(ref const ItemTemplate proto, Role role)
{
    // Agility 3, strength 4, intellect 5, spirit 6, stamina 7; hit 31, crit 32, haste 36, attack power 38,
    // spell power 45 (3.3.5a).
    float score = 0;
    foreach (ref stat; proto.details.stats)
    {
        float weight = 0;
        switch (stat.type)
        {
            case 3: weight = role == Role.agility ? 2 : role == Role.strength ? 0.5 : 0; break;
            case 4: weight = role == Role.strength ? 2 : role == Role.agility ? 0.5 : 0; break;
            case 5: weight = role == Role.caster ? 2 : 0; break;
            case 6: weight = role == Role.caster ? 1 : 0; break;
            case 7: weight = 1; break;
            case 31, 32, 36: weight = 1; break;
            case 38: weight = role == Role.caster ? 0 : 0.5; break;
            case 45: weight = role == Role.caster ? 1.5 : 0; break;
            default: break;
        }
        score += weight * stat.value;
    }
    if (proto.details.delay && role != Role.caster)
    {
        const damage = (proto.details.damage[0].min + proto.details.damage[0].max) / 2;
        score += damage * 1000 / proto.details.delay * 2;
    }
    if (score <= 0)
        return 0;
    return score + proto.details.armor / 50.0f + levelOf(proto) * 0.01f; // (ties: the newer)
}
