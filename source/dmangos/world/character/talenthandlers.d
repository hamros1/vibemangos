/**
 * Talents and passive spells: learning talents, resetting them at a trainer, the auras of passive
 * spells, and the on-equip spells and set bonuses of the items worn. Mixed into
 * `dmangos.world.character.Character`.
 *
 * From level 10 a player gets a talent point a level (`PLAYER_CHARACTER_POINTS1` holds those not
 * spent). A talent of its class may be learned, a rank at a time, if its tree has 5 points spent for
 * each row above it, and what it depends on is known; the rank's spell replaces the rank before.
 * Passive spells (talents, racials) put their aura effects on the player for good: at login, on
 * arrival from another node, and when learned.
 */
module dmangos.world.character.talenthandlers;

import std.typecons : Flag, No, Yes;

import dmangos.protocol.spell : ClientLearnTalent;

import dmangos.world.core.money : Copper;
import dmangos.clientversion : isWotlk;
import dmangos.protocol.spell : ClientLearnPreviewTalents, ClientRemoveGlyph, maxPreviewRanks, talentWipeConfirm;
import dmangos.world.character.talentgroups : TalentGroups;
import dmangos.world.data.clientdata : ClientData;
import dmangos.protocol.updatefields : shapeshiftFormByte, shapeshiftFormField;

/// See the module documentation.
final class Talents
{
    import dmangos.world.spells.aurahandlers : PlayerAuras;
    import dmangos.world.spells.classspells : ClassRules;
    import dmangos.world.creatures.npchandlers : NpcServices;
    import dmangos.world.character.spellbook : Spellbook;
    import dmangos.world.spells.spellhandlers : Spells;
    import dmangos.world.character.roles : peer, ConnectedPlayer;
    import dmangos.world.character : Character;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.bytes : ByteReader, ByteWriter;

    import dmangos.world.core.worldenvironment : WorldEnvironment;

    private ConnectedPlayer me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        PlayerAuras auras;
        ClassRules classRules;
        NpcServices npcs;
        Spellbook spellbook;
        Spells spells;
    }

    private WorldEnvironment env;

    ///
    this(Character me, WorldEnvironment env)
    {
        this.me = me;
        this.character = me;
        this.env = env;
    }

    import dmangos.world.core.money : Copper;
    import dmangos.bytes : ByteReader;
    import dmangos.log : info;
    import dmangos.world.spells.auras : Aura, makeAura;
    import dmangos.world.data.clientdata : maxTalentRank;
    import dmangos.protocol.opcodes;
    import dmangos.world.spells.casting : effectValue;
    import dmangos.world.spells : SpellInfo;
    import dmangos.protocol.updatefields;

package(dmangos.world):
    /// The client learns a talent rank: checked, then learned.
    @Handles(Opcode.CMSG_LEARN_TALENT, WorldState.inWorld)
    void handleLearnTalent(const ClientLearnTalent request)
    {
        const free = me.state.values.get!PLAYER_CHARACTER_POINTS1;
        if (free == 0 || request.rank >= maxTalentRank)
            return;
        const talent = env.clientData.talents.lookup(request.talentId);
        if (talent is null)
            return;
        const tab = env.clientData.talentTabs.lookup(talent.talentTab);
        if (tab is null || !(tab.classMask & (1u << (me.state.classId - 1))))
            return;
        // The highest rank known.
        uint known;
        foreach_reverse (k; 0 .. maxTalentRank)
            if (talent.rankId[k] && me.state.knowsSpell(talent.rankId[k]))
            {
                known = k + 1;
                break;
            }
        if (known >= request.rank + 1 || free < request.rank + 1 - known)
            return;
        // What it depends on.
        if (talent.dependsOn)
            if (const needed = env.clientData.talents.lookup(talent.dependsOn))
            {
                bool enough;
                foreach (i; talent.dependsOnRank .. maxTalentRank)
                    if (needed.rankId[i] && me.state.knowsSpell(needed.rankId[i]))
                        enough = true;
                if (!enough)
                    return;
            }
        if (talent.dependsOnSpell && !me.state.knowsSpell(talent.dependsOnSpell))
            return;
        // 5 points in the tree for each row above.
        if (talent.row > 0)
        {
            uint spent;
            foreach (id; 0 .. env.clientData.talents.idLimit)
                if (const other = env.clientData.talents.lookup(id))
                    if (other.talentTab == talent.talentTab)
                        foreach (j; 0 .. maxTalentRank)
                            if (other.rankId[j] && me.state.knowsSpell(other.rankId[j]))
                                spent += j + 1;
            if (spent < talent.row * maxTalentRank)
                return;
        }
        const spellId = talent.rankId[request.rank];
        if (spellId == 0 || me.state.knowsSpell(spellId))
            return;
        // The rank before goes (`learnSpell` of a talent), and its passive aura with it.
        foreach (k; 0 .. request.rank)
            if (talent.rankId[k] && me.state.knowsSpell(talent.rankId[k]))
            {
                if (auto aura = me.state.auras.find(talent.rankId[k]))
                    auras.removeAura(aura);
                spellbook.unlearn(talent.rankId[k]);
            }
        spellbook.learn(spellId);
        me.state.values.set!PLAYER_CHARACTER_POINTS1(free - (request.rank + 1 - known));
        if (const spell = env.worldData.spells.spell(spellId))
            applyPassive(spell);
        refreshEquipBoundPassives();
        refreshFormBoundPassives();
        me.flushPlayerChanges();
        info!"%s: '%s' learned talent %s rank %s (spell %s)"(me.remoteAddress, me.state.name, request.talentId,
            request.rank + 1, spellId);
        static if (isWotlk)
            sendTalentsInfo();
    }

    mixin TalentGroups;

    static if (isWotlk)
    {
        /// 3.3.5a's talent frame, learned from its preview: each rank in turn, as `CMSG_LEARN_TALENT`'s.
        @Handles(Opcode.CMSG_LEARN_PREVIEW_TALENTS, WorldState.inWorld)
        void handleLearnPreviewTalents(const ClientLearnPreviewTalents request)
        {
            if (request.talents.length > maxPreviewRanks)
                return; // (each one searches the talents: a packet of thousands would hold the world up)
            foreach (t; request.talents)
                handleLearnTalent(t);
            sendTalentsInfo(); // (also when none was learned: the frame drops its preview)
        }

        /// `SMSG_TALENTS_INFO`: the highest rank known of each talent, and the points left (and the other talent
        /// group's, `TalentGroups`).
        package(dmangos.world) void sendTalentsInfo()
        {
            import dmangos.protocol.spell : talentGroupsInfo;

            me.deliver(talentGroupsInfo(me.state.values.get!PLAYER_CHARACTER_POINTS1, talentGroupsShown(),
                activeGroup));
        }

        private bool glyphsRestored; /// (once a character object: a far teleport keeps them)

        /// 3.3.5a: the glyphs saved, in their fields, their passive spells on (at login; again after a handoff).
        package(dmangos.world) void restoreGlyphs()
        {
            if (glyphsRestored || me.state is null)
                return;
            glyphsRestored = true;
            loadTalentGroups();
            foreach (slot, glyph; env.worldDatabase.loadGlyphs(me.state.lowGuid))
            {
                const properties = env.clientData.glyphProperties.lookup(glyph);
                if (properties is null)
                    continue;
                me.state.values.set!PLAYER_FIELD_GLYPHS_1(slot, glyph);
                if (const spell = env.worldData.spells.spell(properties.spellId))
                    applyPassive(spell);
            }
        }

        /// 3.3.5a's effect 74: glyph `glyph` in `slot`, the one there before out (its spell gone), saved.
        package(dmangos.world) void applyGlyph(uint glyph, uint slot)
        {
            const properties = env.clientData.glyphProperties.lookup(glyph);
            if (properties is null || slot >= 6 || me.state is null)
                return;
            setGlyph(slot, glyph, properties.spellId);
        }

        /// 3.3.5a: the player takes the glyph out of `slot` (`CMSG_REMOVE_GLYPH`).
        @Handles(Opcode.CMSG_REMOVE_GLYPH, WorldState.inWorld)
        void handleRemoveGlyph(const ClientRemoveGlyph request)
        {
            const slot = request.slot;
            if (slot < 6 && me.state.values.get!PLAYER_FIELD_GLYPHS_1(slot))
                setGlyph(slot, 0, 0);
        }

        private void setGlyph(uint slot, uint glyph, uint spellId)
        {
            if (const before = env.clientData.glyphProperties.lookup(me.state.values.get!PLAYER_FIELD_GLYPHS_1(slot)))
                if (auto aura = me.state.auras.find(before.spellId))
                    auras.removeAura(aura);
            me.state.values.set!PLAYER_FIELD_GLYPHS_1(slot, glyph);
            if (spellId)
                if (const spell = env.worldData.spells.spell(spellId))
                    applyPassive(spell);
            env.worldDatabase.saveGlyph(me.state.lowGuid, slot, glyph);
            me.flushPlayerChanges();
            sendTalentsInfo();
        }
    }

    /**
     * Every talent rank known forgotten (its passive aura gone with it), and
     * the talent points of the level back.
     */
    package(dmangos.world) void resetTalents()
    {
        import dmangos.world.character.player : talentPointsForLevel;

        foreach (id; 0 .. env.clientData.talents.idLimit)
            if (const talent = env.clientData.talents.lookup(id))
                foreach (spell; talent.rankId)
                    if (spell && me.state.knowsSpell(spell))
                    {
                        if (auto aura = me.state.auras.find(spell))
                            auras.removeAura(aura);
                        spellbook.unlearn(spell);
                    }
        spellbook.restoreReplaced(); // (Vanguard's Charge back to 1.12's)
        me.state.values.set!PLAYER_CHARACTER_POINTS1(me.state.talentPointsEarned(me.state.level, env.worldData));
        me.flushPlayerChanges();
        static if (isWotlk)
            sendTalentsInfo();
    }

    private uint talentResetCost_; // what the last reset cost (copper)
    private long talentResetTime_; // when (Unix time)

    /// Loads `resettalents_cost` and `resettalents_time`.
    package void loadTalentReset()
    {
        env.worldDatabase.loadTalentReset(me.state.lowGuid, talentResetCost_, talentResetTime_);
    }

    /// The next reset's price: 1 gold the first time, then 5, then 10; after that 5 more each time up
    /// to 50, and 5 less for each month without a reset, down to 10.
    package uint talentResetCost()
    {
        enum uint gold = 10_000;
        enum long month = 30 * 24 * 3600;
        if (talentResetCost_ < 1 * gold)
            return 1 * gold;
        if (talentResetCost_ < 5 * gold)
            return 5 * gold;
        if (talentResetCost_ < 10 * gold)
            return 10 * gold;
        const months = (env.unixTime - talentResetTime_) / month;
        if (months > 0)
        {
            const cost = cast(long) talentResetCost_ - 5 * gold * months;
            return cast(uint)(cost < 10 * gold ? 10 * gold : cost);
        }
        const cost = talentResetCost_ + 5 * gold;
        return cost > 50 * gold ? 50 * gold : cost;
    }

    /// How many talent ranks the player knows.
    package uint talentRanksKnown()
    {
        uint count;
        foreach (id; 0 .. env.clientData.talents.idLimit)
            if (const talent = env.clientData.talents.lookup(id))
                foreach (rank, spell; talent.rankId)
                    if (spell && me.state.knowsSpell(spell))
                        count = count + 1;
        return count;
    }

    /// The player agreed to the price at its class trainer: its talents
    /// go for it; without the money, or the trainer, an empty answer.
    @Handles(Opcode.MSG_TALENT_WIPE_CONFIRM, WorldState.inWorld)
    void handleTalentWipeConfirm(const ClientGuid request)
    {
        import dmangos.world.creatures.npchandlers : NpcFlag;

        void refuse()
        {
            me.deliver(talentWipeConfirm(0, 0));
        }

        auto trainer = npcs.interactable(request.guid, NpcFlag.trainer);
        if (trainer is null || !npcs.isTrainerOf(trainer, tell: false))
            return refuse();
        if (talentRanksKnown() == 0)
        {
            resetTalents(); // nothing to pay for: the points of the level, as they are
            return;
        }
        const cost = talentResetCost();
        if (!me.state.canAfford(Copper(cost)))
            return refuse();
        me.state.pay(Copper(cost));
        resetTalents();
        talentResetCost_ = cost;
        talentResetTime_ = env.unixTime;
        env.worldDatabase.saveTalentReset(me.state.lowGuid, cost, talentResetTime_);
        // Spell 14867, "Untalent Visual Effect", on the player, where the server has it.
        if (const visual = env.worldData.spells.spell(14_867))
        {
            import dmangos.world.spells.casting : SpellTargets, TargetFlags;

            spells.castSpell(visual, SpellTargets(TargetFlags.self, me.state.guid), Yes.triggered, 0);
        }
        me.flushPlayerChanges();
    }

    /// The trainer's "unlearn talents" option: the price, for the client to ask the player.
    package(dmangos.world) void offerTalentWipe(ulong trainer)
    {
        me.deliver(talentWipeConfirm(trainer, talentResetCost()));
    }

    /// A passive spell's aura effects on the player for good (no slot, never ending).
    package(dmangos.world) void applyPassive(const(SpellInfo)* spell)
    {
        enum uint applyAura = 6;
        if (!spell.isPassive || me.state.auras.find(spell.id) !is null)
            return;
        // Those bound to a kind of weapon or armour, or to shapeshift forms, are on while those are
        // (`refreshEquipBoundPassives`, `refreshFormBoundPassives`).
        if (spell.equippedItemClass >= 0 || formBound(spell))
            return;
        foreach (ref granted; classRules.formPassives())
            if (granted.spell == spell.id)
                return;
        int[3] values;
        bool any;
        foreach (i; 0 .. 3)
            if (spell.effect[i] == applyAura)
            {
                values[i] = effectValue(*spell, i, me.state.level, 0);
                any = true;
            }
        if (!any)
            return;
        auto aura = makeAura(spell, me.state.guid, me.state.level, -1, Yes.positive, values);
        aura.passive = true;
        auras.add(aura);
    }

    /// Every passive spell known puts its auras on.
    package uint[uint] equipSpells; // the item spells on equip applied now (`spelltrigger` 1), and how many items give each

    /**
     * For every item worn: the on-equip spells of the unbroken items
     * worn are on as auras (lasting while worn), and the bonuses of the item sets they make up;
     * those of items taken off (or broken) go. The bags in the bag slots count as worn (CMaNGOS
     * `_ApplyAllItemMods` goes up to `INVENTORY_SLOT_BAG_END`): a quiver's or ammo pouch's ranged haste.
     */
    package void refreshEquipSpells()
    {
        import dmangos.world.core.defines : inventorySlotBag0, inventorySlotBagEnd;

        import dmangos.world.character.enchantments : EnchantmentType;
        import dmangos.world.character.player : wornEnchantSlots;

        enum uint onEquip = 1, applyAura = 6;
        uint[uint] wanted; // spell -> how many worn items give it
        uint[uint] worn; // item set -> items of it worn
        const gemCounts = me.state.wornGemCounts(env.worldData);
        foreach (ubyte slot; 0 .. inventorySlotBagEnd)
        {
            const item = me.state.inventory[inventorySlotBag0, slot];
            if (item is null || item.proto is null || (item.maxDurability && item.durability == 0))
                continue;
            foreach (ref s; item.proto.details.spells)
                if (s.id && s.trigger == onEquip)
                    ++wanted[s.id];
            // Its enchantments' equip spells (most of a random property's stats are these; in 2.4.3 half of the
            // gems' and most meta gems'), as the stats take them: a meta gem's while its condition holds.
            foreach (enchantSlot; wornEnchantSlots)
                if (const effects = item.enchantment(enchantSlot) in env.worldData.enchantmentEffects)
                {
                    if (const condition = item.enchantment(enchantSlot) in env.worldData.enchantmentConditions)
                        if (!env.worldData.conditionMet(*condition, gemCounts))
                            continue;
                    if (!me.state.enchantmentRequirementsMet(item.enchantment(enchantSlot), env.worldData))
                        continue;
                    foreach (ref e; *effects)
                        if (e.type == EnchantmentType.equipSpell && e.arg)
                            ++wanted[e.arg];
                }
            if (const set = item.proto.details.itemSet)
                worn[set]++;
        }
        // A set's bonuses for as many of its items as are worn (and its skill).
        foreach (set, count; worn)
            if (const entry = env.clientData.itemSets.lookup(set))
            {
                if (entry.requiredSkill && me.state.skillValue(entry.requiredSkill)[0] < entry.requiredSkillValue)
                    continue;
                foreach (k; 0 .. 8)
                    if (entry.spells[k] && entry.thresholds[k] && count >= entry.thresholds[k])
                        wanted[entry.spells[k]] = 1;
            }
        // Gone, or given by another number of items now: off (and on again below, as many times over).
        foreach (id, count; equipSpells.dup)
            if (wanted.get(id, 0) != count)
            {
                if (auto aura = me.state.auras.find(id))
                    auras.removeAura(aura);
                equipSpells.remove(id);
            }
        foreach (id, count; wanted)
        {
            if (id in equipSpells)
                continue;
            const spell = env.worldData.spells.spell(id);
            if (spell is null || me.state.auras.find(id) !is null)
                continue;
            int[3] values;
            bool any;
            foreach (i; 0 .. 3)
                if (spell.effect[i] == applyAura)
                {
                    // (with the player's talents: Elemental Weapons on Rockbiter Weapon's attack power)
                    values[i] = spells.effectMod(spell, i, effectValue(*spell, i, me.state.level, 0)) * cast(int) count;
                    any = true;
                }
            if (!any)
                continue;
            auto aura = makeAura(spell, me.state.guid, me.state.level, -1, Yes.positive, values);
            aura.passive = true;
            auras.add(aura);
            equipSpells[id] = count;
        }
    }

    package(dmangos.world) void applyPassiveSpells()
    {
        refreshEquipSpells();
        foreach (id; me.state.spells)
            if (const spell = env.worldData.spells.spell(id))
                if (spell.isPassive)
                    applyPassive(spell);
        refreshEquipBoundPassives();
        refreshFormBoundPassives();
    }

    /// Whether `spell` is a passive of shapeshift forms only (its `Stances`; one also for no form is not).
    private static bool formBound(const(SpellInfo)* spell)
    {
        enum uint allowWhileNotShapeshifted = 0x00000002; // SPELL_ATTR_EX2_ALLOW_WHILE_NOT_SHAPESHIFTED
        return spell.stances != 0 && !(spell.attributesEx2 & allowWhileNotShapeshifted);
    }

    /**
     * The passive spells bound to shapeshift forms (`Stances`: a druid's Cat Form, Bear Form and Dire Bear Form
     * passives, Sharpened Claws, Feline Swiftness, Feral Instinct): on while the player is in one of their forms, off
     * otherwise; and what its class's rules give a form (`classFormPassives`: Leader of the Pack, Predatory Strikes).
     */
    package(dmangos.world) void refreshFormBoundPassives()
    {
        import dmangos.protocol.updatefields : UNIT_FIELD_BYTES_1;

        enum uint applyAura = 6;
        const form = me.state.values.getByte!(shapeshiftFormField)(shapeshiftFormByte);
        void set(const(SpellInfo)* spell, bool wanted, int[3] values)
        {
            auto on = me.state.auras.find(spell.id);
            if (on !is null && (!wanted || on.amount != values))
                auras.removeAura(on);
            if (wanted && (on is null || on.amount != values))
            {
                auto aura = makeAura(spell, me.state.guid, me.state.level, -1, Yes.positive, values);
                aura.passive = true;
                auras.add(aura);
            }
        }
        foreach (id; me.state.spells)
        {
            const spell = env.worldData.spells.spell(id);
            if (spell is null || !spell.isPassive || !formBound(spell) || spell.equippedItemClass >= 0)
                continue;
            int[3] values;
            foreach (i; 0 .. 3)
                if (spell.effect[i] == applyAura)
                    values[i] = spells.effectMod(spell, i, effectValue(*spell, i, me.state.level, 0));
            set(spell, form && (spell.stances & (1u << (form - 1))), values);
        }
        foreach (ref granted; classRules.formPassives())
            if (const spell = env.worldData.spells.spell(granted.spell))
                set(spell, granted.known && (form ? ((granted.forms ? granted.forms : spell.stances) & (1u << (form - 1))) != 0
                    : granted.unshifted), granted.values);
    }
    /**
     * The passive spells bound to a kind of weapon or armour (their `EquippedItemClass`: Redoubt to a shield, One-Handed
     * Weapon Specialization to a one-handed weapon, Weapon Mastery to any): on while one is worn (a weapon in either
     * hand, a shield in the off hand), off when none is.
     */
    package(dmangos.world) void refreshEquipBoundPassives()
    {
        import dmangos.world.core.defines : equipmentSlotMainhand, equipmentSlotOffhand, ItemClass;

        enum uint applyAura = 6;
        bool worn(const(SpellInfo)* spell)
        {
            const slots = spell.equippedItemClass == ItemClass.armor ? [equipmentSlotOffhand]
                : [equipmentSlotMainhand, equipmentSlotOffhand];
            foreach (slot; slots)
                if (const item = me.state.inventory.equipped(cast(ubyte) slot))
                    if (item.proto !is null && item.proto.itemClass == spell.equippedItemClass
                            && (item.durability != 0 || item.maxDurability == 0)
                            && (spell.equippedItemSubClassMask <= 0 || (spell.equippedItemSubClassMask & (1 << item.proto.subClass))))
                        return true;
            return false;
        }
        foreach (id; me.state.spells)
        {
            const spell = env.worldData.spells.spell(id);
            if (spell is null || !spell.isPassive || spell.equippedItemClass < 0)
                continue;
            auto on = me.state.auras.find(id);
            const wanted = worn(spell);
            if (on !is null && !wanted)
                auras.removeAura(on);
            else if (on is null && wanted)
            {
                int[3] values;
                bool any;
                foreach (i; 0 .. 3)
                    if (spell.effect[i] == applyAura)
                    {
                        values[i] = effectValue(*spell, i, me.state.level, 0);
                        any = true;
                    }
                if (!any)
                    continue;
                auto aura = makeAura(spell, me.state.guid, me.state.level, -1, Yes.positive, values);
                aura.passive = true;
                auras.add(aura);
            }
        }
        static if (isWotlk)
        {
            import dmangos.world.spells.wotlkmarks : titansGripPenalty;

            dropUnfitAuras();
            titansGripPenalty(character);
        }
    }

    /**
     * 3.3.5a: an aura of its own whose spell needs gear ("Requires Shield": Shield Wall, Spell Reflection, Shield
     * Block) ends when the gear is no longer worn (TrinityCore issue 21594; TrinityCore's and CMaNGOS's
     * `RemoveItemDependentAurasAndCasts`), though not while Dismantle has the gear taken.
     */
    private void dropUnfitAuras()
    {
        import dmangos.world.core.defines : equipmentSlotMainhand, equipmentSlotOffhand, equipmentSlotRanged, ItemClass;
        import dmangos.world.spells.auras : Aura;

        bool worn(const(SpellInfo)* spell) // (a weapon in the hands or the ranged slot, a shield in the off hand)
        {
            const slots = spell.equippedItemClass == ItemClass.armor ? [equipmentSlotOffhand]
                : [equipmentSlotMainhand, equipmentSlotOffhand, equipmentSlotRanged];
            foreach (slot; slots)
                if (const item = me.state.inventory.equipped(cast(ubyte) slot))
                {
                    const mask = spell.equippedItemSubClassMask;
                    if (item.proto !is null && item.proto.itemClass == spell.equippedItemClass
                            && (mask <= 0 || (mask & (1 << item.proto.subClass))))
                        return true;
                }
            return false;
        }
        Aura[] unfit;
        foreach (aura; me.state.auras.list)
            if (!aura.passive && aura.caster == me.state.guid && (aura.spell.equippedItemClass == ItemClass.armor
                    || aura.spell.equippedItemClass == ItemClass.weapon) && !worn(aura.spell))
                unfit ~= aura;
        foreach (aura; unfit)
            auras.removeAura(aura);
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

/**
 * A level 12 warrior's 3 points: a rank of a talent (its passive aura on), the next rank instead of
 * it, and a talent of the second row refused with only 2 points in the tree.
 */
unittest
{
    import dmangos.bytes : ByteWriter;
    import dmangos.dbc : buildDbc;
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.data.clientdata : tabRow, talentFormat, talentTabFormat;
    import dmangos.world.core.defines : Stat;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint arms = 161;
    context.editClientData.talentTabs = typeof(context.editClientData.talentTabs).parse(buildDbc(talentTabFormat,
        [tabRow(arms)]), "TalentTab.dbc");
    context.editClientData.talents = typeof(context.editClientData.talents).parse(buildDbc(talentFormat,
        [[1u, arms, 0, 0, 92001, 92002, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
         [2u, arms, 1, 0, 92003, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]), "Talent.dbc");
    foreach (rank, id; [92001u, 92002u, 92003u])
    {
        auto s = testSpell(id, 6, 1, cast(int) rank + 1);
        s.attributes = 0x40; // passive
        s.casting.applyAuraName[0] = AuraType.modStat;
        s.miscValue[0] = Stat.strength;
        context.worldData.spells.byId[id] = s;
    }
    auto garrosh = loggedIn(context, db, 7, "Garrosh", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player,
        raceHuman, 0, 12);
    garrosh.read();
    auto me = cast(PlayerState) garrosh.session.state;
    assert(me.values.get!PLAYER_CHARACTER_POINTS1 == 3);
    const strength = me.values.get!UNIT_FIELD_STAT0(Stat.strength);

    ubyte[] learnPacket(uint talent, uint rank)
    {
        ByteWriter w;
        w.put(talent);
        w.put(rank);
        return w.data.dup;
    }

    garrosh.write(Opcode.CMSG_LEARN_TALENT, learnPacket(1, 0));
    assert(me.knowsSpell(92001) && me.values.get!PLAYER_CHARACTER_POINTS1 == 2);
    assert(me.values.get!UNIT_FIELD_STAT0(Stat.strength) == strength + 1, "its passive aura is on");
    garrosh.write(Opcode.CMSG_LEARN_TALENT, learnPacket(1, 1));
    assert(me.knowsSpell(92002) && !me.knowsSpell(92001) && me.values.get!PLAYER_CHARACTER_POINTS1 == 1);
    assert(me.values.get!UNIT_FIELD_STAT0(Stat.strength) == strength + 2, "the new rank's, not both");
    garrosh.write(Opcode.CMSG_LEARN_TALENT, learnPacket(2, 0));
    assert(!me.knowsSpell(92003) && me.values.get!PLAYER_CHARACTER_POINTS1 == 1, "the second row needs 5 points");

    // At the warrior's trainer: 1 gold to forget them (its points back), 5 the next time; too poor, nothing.
    {
        import dmangos.world.objects : HighGuid, makeGuid;

        ByteWriter w;
        w.put(makeGuid(HighGuid.unit, creatureTrainer, trainerSpawn));
        const wipe = w.data.dup;
        me.values.set!PLAYER_FIELD_COINAGE(60_000u); // exactly this much
        garrosh.read();
        garrosh.write(Opcode.MSG_TALENT_WIPE_CONFIRM, wipe);
        assert(!me.knowsSpell(92002) && me.values.get!PLAYER_CHARACTER_POINTS1 == 3, "forgotten, the points back");
        assert(me.values.get!UNIT_FIELD_STAT0(Stat.strength) == strength, "their aura gone");
        assert(me.money == Copper(50_000), "one gold");
        garrosh.write(Opcode.CMSG_LEARN_TALENT, learnPacket(1, 0));
        garrosh.write(Opcode.MSG_TALENT_WIPE_CONFIRM, wipe);
        assert(!me.knowsSpell(92001) && me.money == Copper(0), "five gold the second time");
        garrosh.write(Opcode.CMSG_LEARN_TALENT, learnPacket(1, 0));
        garrosh.read();
        garrosh.write(Opcode.MSG_TALENT_WIPE_CONFIRM, wipe);
        assert(me.knowsSpell(92001), "ten gold the next: too poor");
        assert(opcodesOf(garrosh.read()).canFind(Opcode.MSG_TALENT_WIPE_CONFIRM), "told so");
        uint cost;
        long when;
        db.loadTalentReset(7, cost, when);
        assert(cost == 50_000 && when > 0, "saved");
    }
}

/// An item's spell on equip: its aura while the item is worn, gone when it is taken off.
unittest
{
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.core.defines : equipmentSlotMainhand, inventorySlotBag0, Stat;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets : ClientItemPos, ClientSwapInvItem;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint might = 95800;
    context.worldData.spells.byId[might] = testSpell(might, 6, 1, 5); // +5 strength
    context.worldData.spells.edit(might).casting.applyAuraName[0] = AuraType.modStat;
    context.worldData.spells.edit(might).miscValue[0] = Stat.strength;
    context.worldData.items.edit(itemSword).details.spells[0].id = might;
    context.worldData.items.edit(itemSword).details.spells[0].trigger = 1; // on equip
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto me = cast(PlayerState) anduin.session.state;
    anduin.session.character.storeLoot(itemSword, 1, 0, No.sendError);
    anduin.read();
    ubyte slot;
    foreach (s; ubyte(23) .. ubyte(39))
        if (const item = me.inventory[inventorySlotBag0, s])
            if (item.entry == itemSword)
                slot = s;
    const before = me.values.get!UNIT_FIELD_STAT0;
    anduin.write(Opcode.CMSG_AUTOEQUIP_ITEM, ClientItemPos(inventorySlotBag0, slot));
    anduin.read();
    assert(me.inventory.equipped(equipmentSlotMainhand) !is null && me.auras.find(might) !is null, "worn: its aura");
    assert(me.values.get!UNIT_FIELD_STAT0 == before + 5);
    anduin.write(Opcode.CMSG_SWAP_INV_ITEM, ClientSwapInvItem(equipmentSlotMainhand, slot));
    anduin.read();
    assert(me.auras.find(might) is null && me.values.get!UNIT_FIELD_STAT0 == before, "taken off: gone");

    // A set of one item (the sword) whose bonus needs one worn: on with it, off without it.
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : itemSetFormat;

    enum uint setBonus = 95801, setId = 77;
    context.worldData.spells.byId[setBonus] = testSpell(setBonus, 6, 1, 3);
    context.worldData.spells.edit(setBonus).casting.applyAuraName[0] = AuraType.modStat;
    context.worldData.spells.edit(setBonus).miscValue[0] = Stat.strength;
    context.worldData.items.edit(itemSword).details.spells[0].id = 0;
    context.worldData.items.edit(itemSword).details.itemSet = setId;
    uint[itemSetFormat.length] row;
    enum firstSpell = itemSetFormat.length - 18;
    row[0] = setId;
    row[firstSpell] = setBonus;
    row[firstSpell + 8] = 1; // for one item
    context.editClientData.itemSets = typeof(context.editClientData.itemSets).parse(buildDbc(itemSetFormat, [row[]]), "ItemSet.dbc");
    anduin.write(Opcode.CMSG_AUTOEQUIP_ITEM, ClientItemPos(inventorySlotBag0, slot));
    anduin.read();
    assert(me.auras.find(setBonus) !is null && me.values.get!UNIT_FIELD_STAT0 == before + 3, "the set's bonus");
    anduin.write(Opcode.CMSG_SWAP_INV_ITEM, ClientSwapInvItem(equipmentSlotMainhand, slot));
    anduin.read();
    assert(me.auras.find(setBonus) is null, "gone with the item");
}

/// 3.3.5a: the highest rank `who` knows of each talent (its own, or another's to inspect), as `TalentRank`s of
/// `dmangos.protocol.spell` (`auto`: that module may be mid-import here).
auto talentRanks(const ClientData client,
    const imported!"dmangos.world.character.player".PlayerState who)
{
    import dmangos.protocol.spell : TalentRank;
    import dmangos.world.data.clientdata : maxTalentRank;

    TalentRank[] ranks;
    foreach (id; 0 .. client.talents.idLimit)
        if (const talent = client.talents.lookup(id))
            foreach_reverse (k; 0 .. maxTalentRank)
                if (talent.rankId[k] && who.knowsSpell(talent.rankId[k]))
                {
                    ranks ~= TalentRank(talent.talentId, cast(ubyte) k);
                    break;
                }
    return ranks;
}

/// 3.3.5a: `who`'s glyphs, by slot, as the talent frame takes them.
ushort[6] glyphsOf(const imported!"dmangos.world.character.player".PlayerState who)
{
    ushort[6] glyphs;
    static if (isWotlk)
    {
        import dmangos.protocol.updatefields : PLAYER_FIELD_GLYPHS_1;

        foreach (slot; 0 .. 6)
            glyphs[slot] = cast(ushort) who.values.get!PLAYER_FIELD_GLYPHS_1(slot);
    }
    return glyphs;
}

/**
 * 3.3.5a: why the glyph of `spell` (an item's, effect 74) may not go in `who`'s `slot`: no such socket or one not open
 * yet, a major glyph in a minor socket or the other way round, or the glyph already in another (TrinityCore 3.3.5
 * `Spell::CheckCast`, `EffectApplyGlyph`); `ok` if it may (and for a spell that is no glyph).
 */
auto glyphRefusal(
    const ClientData client,
    const imported!"dmangos.world.character.player".PlayerState who, const(imported!"dmangos.world.spells".SpellInfo)* spell,
    uint slot)
{
    import dmangos.world.spells.casting : SpellCastResult;
    import dmangos.world.spells.ids : SpellEffect;

    static if (isWotlk)
    {
        import dmangos.protocol.updatefields : PLAYER_FIELD_GLYPH_SLOTS_1, PLAYER_FIELD_GLYPHS_1,
            PLAYER_GLYPHS_ENABLED;

        foreach (i; 0 .. 3)
        {
            if (spell.effect[i] != SpellEffect.applyGlyph)
                continue;
            const glyph = client.glyphProperties.lookup(cast(uint) spell.miscValue[i]);
            if (glyph is null || slot >= 6)
                return SpellCastResult.invalidGlyph;
            if (!(who.values.get!PLAYER_GLYPHS_ENABLED & (1u << slot)))
                return SpellCastResult.glyphSocketLocked;
            const socket = client.glyphSlots.lookup(who.values.get!PLAYER_FIELD_GLYPH_SLOTS_1(slot));
            if (socket is null || socket.typeFlags != glyph.typeFlags)
                return SpellCastResult.invalidGlyph;
            foreach (other; 0 .. 6)
                if (other != slot && who.values.get!PLAYER_FIELD_GLYPHS_1(other) == glyph.id)
                    return SpellCastResult.uniqueGlyph;
        }
    }
    return SpellCastResult.ok;
}
