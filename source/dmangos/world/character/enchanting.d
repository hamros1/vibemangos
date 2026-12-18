/**
 * Enchanting a player's items, and crafting's skill gains.
 *
 * A permanent enchantment (the enchanting profession's: spell effect 53) goes into an item's
 * permanent slot; a temporary one (sharpening stones, weightstones, oils, poisons: effect 54) into its
 * temporary slot for the spell's duration in seconds (an hour if it gives none). Either replaces what
 * was in that slot. A worn item's stats change at once (`dmangos.world.character.enchantments` says what counts).
 *
 * Temporary enchantments run down while their item is carried, worn or in a bag, and are taken off when
 * their time is up; the client is told the time left (`SMSG_ITEM_ENCHANT_TIME_UPDATE`). The time left is
 * written into the item's duration field every half minute and when the character is saved, so it
 * survives a logout.
 *
 * Crafting (an item made by a spell, an enchantment) may raise the spell's profession by one, by how
 * the player's skill compares with the recipe's levels in `SkillLineAbility.dbc`: always below its yellow
 * level, never from its grey one, and between the two a chance falling evenly from all to none
 * (docs/FORMULAS.md, "Crafting skill-ups").
 */
module dmangos.world.character.enchanting;

import std.typecons : Flag, No, Yes;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.item : ClientSocketGems, inventoryChangeFailure, itemEnchantTimeUpdate;
import dmangos.protocol.packet : ClientWord, packet;
import dmangos.world.gm.actions : GmActions;

/// The chance in a thousand that crafting a recipe raises its skill: by the skill against the recipe's
/// yellow (`minValue`) and grey (`maxValue`) levels, (grey - skill) / (grey - yellow) between the two.
int craftSkillChance(uint skill, uint grey, uint yellow) pure nothrow @nogc @safe
{
    if (skill >= grey)
        return 0;
    if (skill < yellow || grey <= yellow)
        return 1000;
    return cast(int)(1000 * (grey - skill) / (grey - yellow));
}

unittest
{
    // Linen Bandage (3275): yellow 30, (green 45,) grey 60.
    assert(craftSkillChance(1, 60, 30) == 1000 && craftSkillChance(29, 60, 30) == 1000);
    assert(craftSkillChance(30, 60, 30) == 1000 && craftSkillChance(45, 60, 30) == 500);
    assert(craftSkillChance(54, 60, 30) == 200 && craftSkillChance(59, 60, 30) == 33 && craftSkillChance(60, 60, 30) == 0);
}

/// See the module documentation.
final class Enchanting
{
    import dmangos.world.objects.gameobjecthandlers : ObjectUse;
    import dmangos.world.character.spellbook : Spellbook;
    import dmangos.world.character.roles : peer, PlayerSelf;
    import dmangos.world.character : Character;
    import dmangos.world.session : Handles, WorldState;

    import dmangos.world.core.worldenvironment : WorldEnvironment;

    private PlayerSelf me;
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        ObjectUse objects;
        Spellbook spellbook;
    }

    private WorldEnvironment env;

    ///
    this(Character me, WorldEnvironment env)
    {
        this.me = me;
        this.env = env;
    }

    import core.time : Duration, msecs, seconds;
    import dmangos.bytes : ByteWriter;
    import dmangos.world.character.enchantments : EnchantmentSlot, enchantmentSlots, fieldsPerSlot;
    import dmangos.world.character.enchanting : craftSkillChance;
    import dmangos.world.character.inventory : Item, ItemState;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.protocol.updatefields;

    /// 2.4.3: a worn item's temporary enchantment (a poison, an oil) removed (CMaNGOS-tbc
    /// `HandleCancelTempEnchantmentOpcode`).
    @Handles(Opcode.CMSG_CANCEL_TEMP_ENCHANTMENT, WorldState.inWorld)
    void handleCancelTempEnchantment(const ClientWord request)
    {
        import dmangos.world.core.defines : equipmentSlotEnd;

        if (request.value >= equipmentSlotEnd)
            return;
        auto item = me.state.inventory.equipped(cast(ubyte) request.value);
        if (item is null || !item.enchantment(EnchantmentSlot.temporary))
            return;
        setEnchantment(item, EnchantmentSlot.temporary, 0, 0);
        sendEnchantTime(item, EnchantmentSlot.temporary, 0);
    }

    /**
     * 2.4.3: gems put in an item's sockets (CMaNGOS-tbc `HandleSocketOpcode`): each gem to a socket of the item,
     * a meta gem only to a meta socket and no other gem to one, a unique gem once in the item; the gems' enchantments
     * set and one of each gem taken; the sockets' bonus set or cleared as the gems now fit their colours.
     * A unique gem is worn once (`Inventory.gemWorn`); a meta gem works while its condition holds
     * (`PlayerState.computeDerived`).
     */
    @Handles(Opcode.CMSG_SOCKET_GEMS, WorldState.inWorld)
    void handleSocketGems(const ClientSocketGems request)
    {
        import dmangos.world.character.enchantments : metaSocketColor;
        import dmangos.world.character.inventory : InventoryResult;

        const ulong[3] gemGuids = [request.gem1, request.gem2, request.gem3];
        foreach (i; 0 .. 3)
            foreach (j; i + 1 .. 3)
                if (gemGuids[i] && gemGuids[i] == gemGuids[j])
                    return;
        auto target = me.state.inventory.byGuid(request.item);
        if (target is null || target.proto is null)
            return;
        Item[3] gems;
        uint[3] enchantments;
        foreach (i; 0 .. 3)
        {
            if (!gemGuids[i])
                continue;
            gems[i] = me.state.inventory.byGuid(gemGuids[i]);
            if (gems[i] is null || gems[i] is target || gems[i].proto is null)
                return;
            const properties = env.clientData.gemProperties.lookup(gems[i].proto.details.gemProperties);
            if (properties is null)
                return;
            const socket = i == prismaticSocketOf(target) ? prismaticColor : target.proto.details.socketColor[i];
            if (!socket || (socket == metaSocketColor) != (properties.color == metaSocketColor))
                return;
            enchantments[i] = properties.enchantment;
        }
        enum uint itemFlagUniqueEquipped = 0x80000;
        foreach (i; 0 .. 3)
            if (gems[i] !is null && (gems[i].proto.flags & itemFlagUniqueEquipped))
                foreach (j; 0 .. 3)
                    if (j != i && (gems[j] !is null ? gems[j].entry == gems[i].entry
                            : target.enchantment(EnchantmentSlot.socket0 + j) == enchantments[i]))
                        return me.deliver(packet(
                            inventoryChangeFailure(
                            InventoryResult.itemUniqueEquippableSocketed, levelError: false, 0, target.fullGuid, 0, 0)));
        // ... and not worn in another item (CMaNGOS-tbc `CanEquipUniqueItem`)
        foreach (i; 0 .. 3)
            if (enchantments[i] && enchantments[i] in env.worldData.uniqueGemEnchantments && target.isEquipped
                && me.state.inventory.gemWorn(enchantments[i], target.slot))
                return me.deliver(packet(
                    inventoryChangeFailure(
                    InventoryResult.itemUniqueEquippableSocketed, levelError: false, 0, target.fullGuid, 0, 0)));
        const fitted = gemsFitSockets(target);
        foreach (i; 0 .. 3)
            if (enchantments[i])
            {
                setEnchantment(target, EnchantmentSlot.socket0 + i, enchantments[i], 0);
                uint one = 1;
                me.state.inventory.destroyCount(gems[i], one);
            }
        const fits = gemsFitSockets(target);
        if (fits != fitted) // (the client works out itself whether the bonus shows)
            setEnchantment(target, EnchantmentSlot.socketBonus, fits ? target.proto.details.socketBonus : 0, 0);
        static if (isWotlk)
        {
            import dmangos.protocol.item : socketGemsResult;

            me.deliver(socketGemsResult(target.fullGuid, [target.enchantment(EnchantmentSlot.socket0),
                target.enchantment(EnchantmentSlot.socket0 + 1), target.enchantment(EnchantmentSlot.socket0 + 2),
                target.enchantment(EnchantmentSlot.socketBonus)]));
        }
        me.flushInventory(Yes.moneyChanged);
    }

    /// 3.3.5a: the colours a prismatic socket takes (red, yellow and blue: any gem but a meta gem).
    private enum uint prismaticColor = 2 | 4 | 8;

    /**
     * 3.3.5a: the socket a prismatic enchantment adds to `item`, the first after its own (none: 3). The client draws
     * it from an enchantment of type 8 in slot 6 (baaronz/decomp's item tooltip; TrinityCore 3.3.5
     * `HandleSocketOpcode` takes the same socket).
     */
    private size_t prismaticSocketOf(const Item item)
    {
        static if (isWotlk)
        {
            const id = item.enchantment(EnchantmentSlot.prismatic);
            if (!id || id !in env.worldData.prismaticEnchantments)
                return 3;
            foreach (i; 0 .. 3)
                if (!item.proto.details.socketColor[i])
                    return i;
        }
        return 3;
    }

    /// 2.4.3: whether every socket of `item` holds a gem of its colour (CMaNGOS-tbc `Item::GemsFitSockets`). (A
    /// prismatic socket's gem counts for no bonus: TrinityCore 3.3.5, the cores' estimate.)
    private bool gemsFitSockets(const Item item)
    {
        bool fits = true;
        foreach (i; 0 .. 3)
        {
            const socket = item.proto.details.socketColor[i];
            const enchantment = item.enchantment(EnchantmentSlot.socket0 + i);
            if (!socket)
                continue;
            fits &= (env.worldData.gemColors.get(enchantment, 0) & socket) != 0;
        }
        return fits;
    }

    /// Temporary enchantments' time left, by item guid (items carried with one).
    package Duration[ulong] enchantmentsLeft;
    private Duration sinceEnchantWrite;

    /**
     * Spell effect 53 or 54 on item `itemGuid` (one of the player's own): enchantment `enchantment`
     * in its permanent slot, or (`temporary`) in its temporary slot for `durationSeconds`.
     */
    package(dmangos.world) void enchantItem(ulong itemGuid, uint enchantment, bool temporary, int durationSeconds,
        bool prismatic = false)
    {
        auto item = me.state.inventory.byGuid(itemGuid);
        if (item is null || enchantment == 0 || enchantment !in env.worldData.enchantmentEffects)
            return;
        static if (isWotlk)
            if (prismatic) // 3.3.5a's effect 156: the extra socket's slot
                return setEnchantment(item, EnchantmentSlot.prismatic, enchantment, 0);
        if (temporary)
            keepTemporaryEnchantment(item, enchantment, (durationSeconds > 0 ? durationSeconds : 3600) * 1000);
        else
            setEnchantment(item, EnchantmentSlot.permanent, enchantment, 0);
    }

    private void keepTemporaryEnchantment(Item item, uint enchantment, uint ms)
    {
        setEnchantment(item, EnchantmentSlot.temporary, enchantment, ms);
        // (1.12: a poison's charges, its tooltip's: `ClientData.enchantCharges`)
        if (const charges = env.clientData.enchantCharges.get(enchantment, 0))
            item.values.setEnchantmentCharges(EnchantmentSlot.temporary, charges);
        enchantmentsLeft[item.fullGuid] = ms.msecs;
        sendEnchantTime(item, EnchantmentSlot.temporary, ms / 1000);
    }

    /// A totem can refresh its own temporary imbue and leaves another temporary enchantment in place.
    package(dmangos.world) void enchantWeaponFromTotem(uint enchantment, uint ms)
    {
        import dmangos.world.core.defines : equipmentSlotMainhand, ItemClass;

        auto weapon = me.state.inventory.equipped(equipmentSlotMainhand);
        if (weapon is null || weapon.proto is null || weapon.proto.itemClass != ItemClass.weapon
            || !enchantment || enchantment !in env.worldData.enchantmentEffects)
            return;
        const previous = weapon.enchantment(EnchantmentSlot.temporary);
        if (previous && (previous != enchantment || enchantmentsLeft.get(weapon.fullGuid, Duration.zero) >= ms.msecs))
            return;
        keepTemporaryEnchantment(weapon, enchantment, ms);
    }

    /// An enchantment in an item's slot (0 clears it), its fields set, saved, and a worn item's bonuses redone.
    package(dmangos.world) void setEnchantment(Item item, size_t slot, uint enchantment, uint durationMs)
    {
        item.values.set!ITEM_FIELD_ENCHANTMENT(slot * fieldsPerSlot, enchantment);
        item.values.set!ITEM_FIELD_ENCHANTMENT(slot * fieldsPerSlot + 1, durationMs);
        item.values.set!ITEM_FIELD_ENCHANTMENT(slot * fieldsPerSlot + 2, 0u);
        me.state.inventory.setState(item, ItemState.changed);
        if (item.isEquipped)
            me.state.inventory.equipmentChanged = true;
        me.flushInventory();
    }

    /// `SMSG_ITEM_ENCHANT_TIME_UPDATE`: the time a temporary enchantment has left, in seconds.
    void sendEnchantTime(const Item item, size_t slot, uint secondsLeft)
    {
        me.deliver(itemEnchantTimeUpdate(item.fullGuid, cast(uint) slot, secondsLeft, me.state.guid));
    }

    /// At login: the temporary enchantments the items came with, from their saved durations.
    package void loadEnchantmentTimers()
    {
        enchantmentsLeft = null;
        foreach (item; me.state.inventory.all())
        {
            if (item.enchantment(EnchantmentSlot.temporary) == 0)
                continue;
            const ms = item.values.get!ITEM_FIELD_ENCHANTMENT(EnchantmentSlot.temporary * fieldsPerSlot + 1);
            if (ms == 0)
                continue;
            enchantmentsLeft[item.fullGuid] = ms.msecs;
            sendEnchantTime(item, EnchantmentSlot.temporary, ms / 1000);
        }
    }

    /// Each tick: temporary enchantments run down, and go when their time is up.
    package(dmangos.world) void update(Duration elapsed)
    {
        if (enchantmentsLeft.length == 0)
            return;
        sinceEnchantWrite += elapsed;
        const write = sinceEnchantWrite >= 30.seconds;
        if (write)
            sinceEnchantWrite = Duration.zero;
        foreach (guid; enchantmentsLeft.keys)
        {
            auto item = me.state.inventory.byGuid(guid);
            if (item is null || item.enchantment(EnchantmentSlot.temporary) == 0)
            {
                enchantmentsLeft.remove(guid);
                if (item !is null) // (its last charge spent: `CombatHandlers.spendPoisonCharge`)
                {
                    setEnchantment(item, EnchantmentSlot.temporary, 0, 0);
                    sendEnchantTime(item, EnchantmentSlot.temporary, 0);
                }
                continue;
            }
            auto left = &enchantmentsLeft[guid];
            *left -= elapsed;
            if (*left <= Duration.zero)
            {
                enchantmentsLeft.remove(guid);
                setEnchantment(item, EnchantmentSlot.temporary, 0, 0);
                sendEnchantTime(item, EnchantmentSlot.temporary, 0);
            }
            else if (write)
                writeEnchantmentTime(item, *left);
        }
        if (write)
            me.flushInventory();
    }

    /// Before a save: every temporary enchantment's time left into its item's duration field.
    package void saveEnchantmentTimes()
    {
        foreach (guid, left; enchantmentsLeft)
            if (auto item = me.state.inventory.byGuid(guid))
                writeEnchantmentTime(item, left);
        if (enchantmentsLeft.length)
            me.flushInventory();
    }

    private void writeEnchantmentTime(Item item, Duration left)
    {
        item.values.set!ITEM_FIELD_ENCHANTMENT(EnchantmentSlot.temporary * fieldsPerSlot + 1,
            cast(uint) left.total!"msecs");
        me.state.inventory.setState(item, ItemState.changed);
    }

    /// Crafting with `spell` may raise its profession (see the module documentation).
    package(dmangos.world) void updateCraftSkill(uint spell)
    {
        foreach (ability; env.clientData.abilitiesForSpell(spell))
            if (ability.skillId)
            {
                const skill = me.state.skillValue(ability.skillId);
                if (skill[1] == 0)
                    return; // not known
                objects.updateSkillPro(ability.skillId, craftSkillChance(skill[0], ability.maxValue, ability.minValue), 1);
                return;
            }
    }

    /**
     * 2.4.3: a craft of a discovery spell (`MECHANIC_DISCOVERY`, 28: an alchemist's elixirs, potions, transmutes) may
     * teach a recipe not yet known (`skill_discovery`): one of those found from this craft, else one found by any of
     * its skill line's, each by its chance (CMaNGOS-tbc `GetSkillDiscoverySpell`).
     */
    private uint discovered(uint crafted)
    {
        import std.random : uniform01;

        uint skillLine;
        foreach (ability; env.clientData.abilitiesForSpell(crafted))
            if (ability.skillId)
            {
                skillLine = ability.skillId;
                break;
            }

        enum uint mechanicDiscovery = 28;
        const spell = env.worldData.spells.spell(crafted);
        if (!isTbc || spell is null || spell.casting.mechanic != mechanicDiscovery
                || env.worldData.skillDiscoveries.length == 0)
            return 0; // (1.12 has none: discoveries came with 2.0)
        bool fromThisCraft;
        foreach (ref d; env.worldData.skillDiscoveries)
            fromThisCraft |= d.requiredSpell == crafted;
        foreach (ref d; env.worldData.skillDiscoveries)
        {
            if (fromThisCraft ? d.requiredSpell != crafted : d.requiredSpell != 0 || !onSkillLine(d.spell, skillLine))
                continue;
            if (d.requiredSkillValue && (!skillLine || me.state.skillValue(skillLine)[0] < d.requiredSkillValue))
                continue; // (3.3.5a: Northrend research only at its skill)
            if (uniform01(env.random) * 100 < d.chance && !me.state.knowsSpell(d.spell))
                return d.spell;
        }
        return 0;
    }

    /// The recipes `spell` teaches (`skill_discovery`) that the player does not know (the Book of Glyph Mastery's).
    package(dmangos.world) uint[] discoverable(uint spell)
    {
        uint[] found;
        foreach (ref d; env.worldData.skillDiscoveries)
            if (d.requiredSpell == spell && !me.state.knowsSpell(d.spell))
                found ~= d.spell;
        return found;
    }

    /// The player learns one of them at random; false if none is left.
    package(dmangos.world) bool discover(uint spell)
    {
        import std.random : choice;

        auto found = discoverable(spell);
        return found.length > 0 && spellbook.learn(choice(found, env.random));
    }

    private bool onSkillLine(uint spell, uint skillLine)
    {
        foreach (ability; env.clientData.abilitiesForSpell(spell))
            if (ability.skillId == skillLine)
                return true;
        return false;
    }

    /// A craft `spell` makes `value` of `item` ("You create"; `craftedCount`), through `actions`: made, it may
    /// teach a discovery, and its skill may rise.
    package(dmangos.world) void craft(uint spell, uint item, int value, GmActions actions)
    {
        if (!actions.giveItem(craftedItem(spell, item), craftedCount(spell, value), Yes.received, Yes.created, creator: me.state.guid))
            return;
        if (const recipe = discovered(spell))
            spellbook.learn(recipe);
        updateCraftSkill(spell);
    }

    /**
     * How many of its item a craft `spell` of `value` makes: 2.4.3's specialist (Elixir, Potion, Transmutation Master:
     * `skill_extra_item`) may make up to its most more, by its chance (CMaNGOS-tbc `DoCreateItem`).
     */
    private uint craftedCount(uint spell, int value)
    {
        import std.random : uniform, uniform01;

        uint count = value > 0 ? value : 1;
        static if (isTbc) // (the specializations came with 2.0)
        {
            if (auto extra = spell in env.worldData.skillExtraItems)
                if (extra.maxCount && me.state.knowsSpell(extra.specialization)
                        && uniform01(env.random) * 100 < extra.chance)
                    count += uniform!"[]"(1u, extra.maxCount, env.random);
        }
        return count;
    }

    /// What a craft `spell` of `item` makes: 3.3.5a's Gem Perfection (55534) may cut a perfect gem instead
    /// (`skill_extra_item`).
    private uint craftedItem(uint spell, uint item)
    {
        import std.random : uniform01;

        static if (isWotlk)
            if (auto extra = spell in env.worldData.skillExtraItems)
                if (extra.perfect && me.state.knowsSpell(extra.specialization)
                        && uniform01(env.random) * 100 < extra.chance)
                    return extra.perfect;
        return item;
    }
}
