/**
 * Transmogrification, as WoW Forever has it (Blizzard, "World of Warcraft: Forever" deep dive recap,
 * news.blizzard.com/en-us/article/24303313), on any of the three clients: a realm with `transmog`, or a Forever
 * realm. An item worn shows another's look, one its player collected. What the post says, built:
 *
 * $(UL
 * $(LI "Item-type rules apply: plate only takes plate, cloth only cloth": the same item class and subclass, and a
 *   slot of the same kind (a robe for a chest, any one-handed weapon for another) (`mayShow`).)
 * $(LI Low-level characters cannot use high-level appearances until level 60: a look needs the player's level, or the
 *   player the realm's highest.)
 * $(LI Collected: Poor and Common items when looted; others when they bind to their player: a raid's epic, bound on
 *   pickup, to the one who took it; a bind-on-equip item when worn. (Not built: a dungeon's bind-on-pickup Uncommon
 *   and Rare drop collected by all its eligible looters.))
 * $(LI Collections are account-wide, except on Hardcore: there a character's own (`owner`).)
 * $(LI The transmogrifier "in certain cities" turns the system off and on (`PlayerState.transmogOff`).)
 * )
 * Ours, where the post says nothing: our own transmogrifiers (`transmogrifiers`) in Stormwind's and Orgrimmar's
 * banks, where players' guides put one; no price. None of the three clients has a transmog window (4.3 brought it):
 * the gossip lists the slots, then the looks (`dmangos.world.creatures.npchandlers`). The tooltip still shows the
 * item worn; others, the character screen and a Mirror Image see the look (`Item.shown`).
 */
module dmangos.world.character.transmog;

import dmangos.world.core.defines : equipmentSlotEnd;
import dmangos.world.character : Character;
import dmangos.world.character.inventory : Item;
import dmangos.world.core.worldenvironment : WorldEnvironment;
import dmangos.world.data.worlddata : ItemTemplate;

/// The transmogrifiers, our own creatures (tools/world/transmogrifiers.py): Stormwind's, Orgrimmar's.
enum uint[2] transmogrifiers = [9_100_002, 9_100_003];

/// A Hardcore character's collection's owner: its guid with this bit (an account's id has none).
enum uint hardcoreOwner = 0x8000_0000;

/// Whose collection `p`'s is: its account's, or on a Hardcore realm its own.
uint owner(Character p)
{
    return p.env.settings.hardcore ? hardcoreOwner | p.state.lowGuid : p.account.id;
}

/// Whether `env`'s realm has transmog: its `transmog` setting, or a Forever realm's.
bool transmogRealm(WorldEnvironment env)
{
    import dmangos.world.spells.foreverrules : isForever;

    return env.settings.transmog || isForever(env.clientData);
}

/// Whether `p`'s realm has transmog and `p` has it on.
bool transmogOn(Character p)
{
    return transmogRealm(p.env) && !p.state.transmogOff;
}

/// Whether `item` has a look to give or take: armor or a weapon worn where others see it.
bool hasLook(const(ItemTemplate)* item)
{
    enum uint weapon = 2, armor = 4;
    if (item is null || (item.itemClass != weapon && item.itemClass != armor))
        return false;
    switch (item.inventoryType)
    {
    case 1, 3, 4, 5, 6, 7, 8, 9, 10, 13, 14, 15, 16, 17, 19, 20, 21, 22, 23, 25, 26:
        return true; // head ... tabard; robe, the hands' weapons, held, thrown, wands
    default:
        return false; // neck, rings, trinkets, bags, ammunition
    }
}

/// Whether `look` may show on `item` for a player of `level` (`maxLevel` the realm's highest).
bool mayShow(const(ItemTemplate)* item, const(ItemTemplate)* look, uint level, uint maxLevel)
{
    static ubyte kind(ubyte inventoryType)
    {
        enum ubyte chest = 5, robe = 20, oneHand = 13, mainHand = 21, offHandWeapon = 22;
        if (inventoryType == robe)
            return chest;
        return inventoryType == mainHand || inventoryType == offHandWeapon ? oneHand : inventoryType;
    }

    return hasLook(item) && hasLook(look) && item.entry != look.entry && item.itemClass == look.itemClass
        && item.subClass == look.subClass && kind(item.inventoryType) == kind(look.inventoryType)
        && (level >= maxLevel || look.requiredLevel <= level);
}

/// `entry`'s look collected by `p` (on a realm with transmog), and saved, if new.
void collect(Character p, uint entry)
{
    if (!transmogRealm(p.env) || entry in p.state.appearances || !hasLook(entry in p.env.worldData.items))
        return;
    p.state.appearances[entry] = true;
    p.env.worldDatabase.saveTransmogLook(p.state.lowGuid, owner(p), entry);
}

/// An item looted: a Poor or Common one's look collected, or one that binds as it is picked up.
void collectLooted(Character p, uint entry)
{
    enum uint common = 1, bindWhenPickedUp = 1;
    if (const item = entry in p.env.worldData.items)
        if (item.details.quality <= common || item.bonding == bindWhenPickedUp)
            collect(p, entry);
}

/// The collection and the items' looks, read at login (again after a handoff), shown if the player has them on.
void loadTransmog(Character p)
{
    if (!transmogRealm(p.env))
        return;
    p.state.appearances = null;
    foreach (entry; p.env.worldDatabase.loadTransmogLooks(owner(p)))
        p.state.appearances[entry] = true;
    foreach (ubyte slot; 0 .. equipmentSlotEnd) // (worn before: bound, so collected)
        if (auto worn = p.state.inventory.equipped(slot))
            collect(p, worn.entry);
    if (transmogOn(p))
        foreach (row; p.env.worldDatabase.loadItemLooks(p.state.lowGuid))
            foreach (item; p.state.inventory.all())
                if (item.guid == row[0])
                    item.look = row[1];
    refreshLooks(p); // (in the login's create block; after `switchTransmog`, sent by it)
}

/// `item` worn by `p` shows `entry` (0: its own), saved and shown.
void giveLook(Character p, Item item, uint entry)
{
    item.look = entry;
    p.env.worldDatabase.saveItemLook(p.state.lowGuid, item.guid, entry);
    refreshLooks(p);
    p.flushPlayerChanges();
}

/// Transmog turned off (the items' own looks shown; theirs kept) or on again.
void switchTransmog(Character p, bool on)
{
    if (on)
    {
        p.state.transmogOff = false;
        loadTransmog(p);
    }
    else
    {
        p.state.transmogOff = true;
        foreach (item; p.state.inventory.all())
            item.look = 0;
        refreshLooks(p);
    }
    p.flushPlayerChanges();
}

/// Every worn item's visible fields again.
private void refreshLooks(Character p)
{
    foreach (ubyte slot; 0 .. equipmentSlotEnd)
        p.state.inventory.setVisibleItem(slot, p.state.inventory.equipped(slot));
}

/**
 * On a realm with `transmog`: a sword's look collected and given to the worn sword (others see it; saved, back after a
 * login), not a mace's nor a level 50 sword's at level 1; transmog off shows the sword's own, on its chosen again.
 */
unittest
{
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.character.inventory : itemPos;
    import dmangos.world.core.defines : equipmentSlotMainhand, inventorySlotBag0;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects.updatefields;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    import dmangos.world.core.config : WorldConfig;

    assert(!transmogRealm(newCreationContext(newDatabase())), "none without the setting");
    auto forever = newCreationContext(newDatabase());
    forever.editClientData.foreverIds[1] = 1;
    assert(transmogRealm(forever), "a Forever realm's without it");
    auto context = newCreationContext(db, (ref WorldConfig settings) { settings.transmog = true; });
    enum uint blade = 90_001, highBlade = 90_002, mace = 90_003;
    foreach (entry; [blade, highBlade, mace])
    {
        ItemTemplate t = context.worldData.items[itemSword];
        t.entry = entry;
        t.requiredLevel = entry == highBlade ? 50 : 1;
        t.subClass = entry == mace ? 4 : t.subClass;
        context.worldData.items[entry] = t;
    }
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player);
    anduin.read();
    auto me = anduin.session.character;
    auto sword = me.state.inventory.equipNew(itemPos(inventorySlotBag0, equipmentSlotMainhand), itemSword);
    const shown = PLAYER_VISIBLE_ITEM_1_0 + equipmentSlotMainhand * visibleItemStride;

    loadTransmog(me); // (as at the next login)
    assert(itemSword in db.transmogAppearances[me.account.id], "the sword worn, collected at login");
    foreach (entry; [blade, highBlade, mace])
        collect(me, entry);
    foreach (entry; [blade, highBlade, mace])
        assert(entry in db.transmogAppearances[me.account.id], "the account's collection, saved");
    const maxLevel = me.env.settings.maxPlayerLevel;
    assert(mayShow(sword.proto, blade in context.worldData.items, 1, maxLevel));
    assert(!mayShow(sword.proto, mace in context.worldData.items, 1, maxLevel), "a sword shows a sword");
    assert(!mayShow(sword.proto, highBlade in context.worldData.items, 1, maxLevel), "not before its level");
    assert(mayShow(sword.proto, highBlade in context.worldData.items, maxLevel, maxLevel), "at the highest");

    giveLook(me, sword, blade);
    assert(me.state.values[shown] == blade, "others see the look");
    sword.look = 0; // (as after a new login)
    loadTransmog(me);
    assert(sword.look == blade && me.state.values[shown] == blade, "saved, and back");

    switchTransmog(me, on: false);
    assert(me.state.values[shown] == itemSword && transmogOn(me) == false, "off: its own");
    switchTransmog(me, on: true);
    assert(me.state.values[shown] == blade, "on: the chosen again");
}
