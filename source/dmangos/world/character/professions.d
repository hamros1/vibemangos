/**
 * What professions need beyond reagents, and the professions that work on an item, as CMaNGOS's `Spell::CheckItems`, `Spell::CheckCast`,
 * `Spell::EffectDisEnchant` and `Spell::EffectOpenLock` do it:
 *
 * $(UL
 * $(LI A spell focus (`RequiresSpellFocus`): a game object of type `GAMEOBJECT_TYPE_SPELL_FOCUS` whose focus
 *   (data0) is the spell's must stand within its own distance (data1, plus the caster's combat reach):
 *   an anvil, a forge, a cooking fire. Else `SPELL_FAILED_REQUIRES_SPELL_FOCUS`, with the focus id, and the
 *   client names it ("Requires Anvil").)
 * $(LI Tools (`Totem1`, `Totem2`): each must be in the bags (a blacksmith hammer, a mining pick, thieves'
 *   tools); else `SPELL_FAILED_TOTEMS` with the tools. A triggered spell needs neither tools nor reagents.)
 * $(LI Disenchanting (`SPELL_EFFECT_DISENCHANT`): the item aimed at must be the caster's own, with a
 *   `DisenchantID` (uncommon to epic weapons and armor); else `SPELL_FAILED_CANT_BE_DISENCHANTED`. Cast, the
 *   enchanting skill may rise as a craft's, and the item's `disenchant_loot_template` opens as a loot window;
 *   released, what was not taken goes into the bags and the item is destroyed. CMaNGOS checks no enchanting
 *   skill against the item: the client does that.)
 * $(LI Picking an item's lock (a lockbox: `SPELL_EFFECT_OPEN_LOCK` or `_OPEN_LOCK_ITEM` aimed at an item with a
 *   `LockID`): the item must be the caster's (`SPELL_FAILED_ITEM_GONE`), still locked
 *   (`SPELL_FAILED_ALREADY_OPEN`), and the lock opened by the spell's lock type and skill
 *   (`canOpenLock`: `SPELL_FAILED_LOW_CASTLEVEL`). As the cast completes an orange lock may still resist
 *   (`SPELL_FAILED_TRY_AGAIN`: the lock's level against a roll from 25 under to 37 over the skill). Opened,
 *   the lockpicking skill may rise (not with a key), the item is marked unlocked (`ITEM_DYNFLAG_UNLOCKED`)
 *   and its loot opens.)
 * )
 */
module dmangos.world.character.professions;

import dmangos.clientversion : isTbc;
import dmangos.world.character.loothandlers : ItemLootKind;

/// Whether a picked lock resists this attempt (CMaNGOS `Spell::CheckCast`, open lock): the lock's level
/// `required` above `roll`, a roll from 25 under to 37 over the skill `value`.
bool lockResists(int required, int roll) pure nothrow @nogc @safe
{
    return required > roll;
}

/// Whether `go` (type, focus, distance) is a spell focus of `focus` close enough to `distance` away (3D, yards)
/// for a caster of reach `combatReach` (CMaNGOS `GameObjectFocusCheck`, `IsWithinDistInMap`).
bool focusInReach(uint type, uint goFocus, uint goDistance, uint focus, float distance, float combatReach) pure nothrow @nogc @safe
{
    enum uint spellFocusType = 8;
    return type == spellFocusType && goFocus == focus && distance < goDistance + combatReach;
}

/**
 * The skinning skill a creature of `level` asks for (docs/FORMULAS.md, "Skinning"): 1 up to level 10, ten a level
 * from there (100 at level 20), then five a level (300 at level 60).
 */
int skinningSkillFor(int level) pure nothrow @nogc @safe
{
    if (level <= 10)
        return 1;
    return level <= 20 ? (level - 10) * 10 : level * 5;
}

/**
 * The chance in a thousand that a fish caught raises fishing `skill` (without what a pole or lure adds) by one
 * (docs/FORMULAS.md, "Fishing"): every catch below 100, then a point every 2 catches, and one catch more every 25
 * points from 115 (10 catches a point from 290).
 */
int fishingSkillUpChance(int skill) pure nothrow @nogc @safe
{
    const catches = skill < 100 ? 1 : (skill - 90) / 25 + 2;
    return 1000 / catches;
}

unittest
{
    assert(skinningSkillFor(5) == 1 && skinningSkillFor(10) == 1 && skinningSkillFor(11) == 10);
    assert(skinningSkillFor(20) == 100 && skinningSkillFor(21) == 105 && skinningSkillFor(60) == 300);
    assert(fishingSkillUpChance(1) == 1000 && fishingSkillUpChance(99) == 1000);
    assert(fishingSkillUpChance(100) == 500 && fishingSkillUpChance(114) == 500 && fishingSkillUpChance(115) == 333);
    assert(fishingSkillUpChance(140) == 250 && fishingSkillUpChance(289) == 111 && fishingSkillUpChance(290) == 100);
}

unittest
{
    assert(focusInReach(8, 1, 10, 1, 11, 1.5f), "within its 10 yards and the caster's reach");
    assert(!focusInReach(8, 1, 10, 1, 11.6f, 1.5f) && !focusInReach(8, 3, 10, 1, 1, 1.5f) && !focusInReach(3, 1, 10, 1, 1, 1.5f));
    assert(lockResists(100, 99) && !lockResists(100, 100));
}

/// A focus on the other side of a region boundary works at the same distance as a local one.
unittest
{
    import dmangos.world.character : Character;
    import dmangos.world.objects.gameobject : GameObjectSpawn, GameObjectTemplate, GameObjectType;
    import dmangos.grid : cellKeyAt;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.cluster.replication : encodeState;
    import dmangos.world.spells.casting : SpellCastResult;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    const at = Position(100, 100, 40);
    auto client = loggedIn(context, db, 7, "Anduin", at);
    auto caster = context.onlinePlayer(client.session.state.guid);
    auto map = context.map(0);
    SpellInfo spell;
    spell.casting.requiresSpellFocus = 501;
    GameObjectTemplate focus = {entry: 800, type: GameObjectType.spellFocus};
    focus.data[0] = 501;
    focus.data[1] = 10;
    context.worldData.gameObjectTemplates[800] = focus;
    auto wrong = focus;
    wrong.entry = 801;
    wrong.data[0] = 502;
    context.worldData.gameObjectTemplates[801] = wrong;
    ulong observe(uint guid, uint entry, float z)
    {
        const spawn = GameObjectSpawn(guid: guid, entry: entry, x: at.x, y: at.y, z: z);
        auto go = context.objectFactory.make(spawn);
        map.replicaCreated(2, cellKeyAt(at.x, at.y), go.guid, encodeState(go, 0));
        return go.guid;
    }
    observe(1, 801, at.z);
    observe(2, 800, at.z + 20);
    assert(caster.professions.checkSpellFocus(&spell) == SpellCastResult.requiresSpellFocus);
    const near = observe(3, 800, at.z + 5);
    assert(caster.professions.checkSpellFocus(&spell) == SpellCastResult.ok);
    map.replicaRemoved(2, near);
    assert(caster.professions.checkSpellFocus(&spell) == SpellCastResult.requiresSpellFocus);
}


/// 2.4.3: whether a tool of type `haveType` and mask `haveMask` does for one of type `wantType`, mask `wantMask`: the
/// same type, and every bit of the wanted mask (the better rods hold the lesser ones' bits).
bool toolDoes(uint haveType, uint haveMask, uint wantType, uint wantMask) pure nothrow @nogc @safe
{
    return haveType == wantType && (haveMask & wantMask) == wantMask;
}

///
@safe unittest
{
    assert(toolDoes(3, 0x1F, 3, 0x1), "a Runed Arcanite Rod for a Runed Copper Rod");
    assert(!toolDoes(3, 0x1, 3, 0x1F), "not the other way");
    assert(toolDoes(2, 0xF, 2, 0x4), "the Master Totem for a Fire Totem");
    assert(!toolDoes(21, 0x1, 23, 0x1), "a mining pick is no hammer");
}

final class Professions
{
    import dmangos.world.character.enchanting : Enchanting;
    import dmangos.world.character.loothandlers : Looting;
    import dmangos.world.objects.gameobjecthandlers : ObjectUse;
    import dmangos.world.character.spellbook : Spellbook;
    import dmangos.world.social.tradehandlers : Trading;
    import dmangos.world.character.roles : peer, PlayerPresence;
    import dmangos.world.character : Character;
    import dmangos.world.session : Handles, WorldState;

    import dmangos.world.core.worldenvironment : WorldEnvironment;

    private PlayerPresence me;
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        Enchanting enchanting;
        Looting looting;
        ObjectUse objects;
        Spellbook spellbook;
        Trading trading;
    }

    private WorldEnvironment env;

    ///
    this(Character me, WorldEnvironment env)
    {
        this.me = me;
        this.env = env;
    }

    import std.random : uniform;
    import dmangos.world.objects.gameobject : GameObject, GameObjectTemplate, GameObjectType;
    import dmangos.world.character.inventory : Item, ItemState, itemDynFlagUnlocked;
    import dmangos.world.character.professions : focusInReach, lockResists;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets;
    import dmangos.world.spells.ids : SpellEffect;
    import dmangos.world.spells : SpellInfo;
    import dmangos.protocol.updatefields;
    import dmangos.protocol.spell : ClientUnlearnSkill;
    import dmangos.protocol.opcodes : Opcode;

    /**
     * The client unlearns a skill (a profession): one its race and class may unlearn
     * (`SkillRaceClassInfo.dbc`'s flag 0x20) goes, with the spells it taught by itself.
     */
    @Handles(Opcode.CMSG_UNLEARN_SKILL, WorldState.inWorld)
    void handleUnlearnSkill(const ClientUnlearnSkill request)
    {
        enum uint canUnlearn = 0x20;
        if (request.skill == 0 || request.skill > ushort.max || me.state.skillValue(request.skill)[1] == 0)
            return;
        const raceMask = 1u << (me.state.race - 1), classMask = 1u << (me.state.classId - 1);
        bool may;
        foreach (ref info; env.clientData.skillRaceClassInfos.rows)
            if (info.skillId == request.skill && (info.raceMask == 0 || (info.raceMask & raceMask))
                    && (info.classMask == 0 || (info.classMask & classMask)) && (info.flags & canUnlearn))
                may = true;
        if (!may)
            return;
        me.state.setSkill(request.skill, 0, 0);
        env.worldDatabase.saveSkill(me.state.lowGuid, request.skill, 0, 0);
        // Every spell of the skill goes, however it was learned (`UpdateSkillTrainedSpells` removing the skill): the
        // profession's own rank spells too, which gives a primary profession's slot back (`unlearn`).
        foreach (ability; env.clientData.abilitiesForSkill(request.skill))
            spellbook.unlearn(ability.spellId);
        me.state.inventory.equipmentChanged = true; // a profession's own enchants and gems: their stats go
        me.flushPlayerChanges();
    }

    /// The spell's focus near (see the module documentation), or `SPELL_FAILED_REQUIRES_SPELL_FOCUS`.
    package(dmangos.world) SpellCastResult checkSpellFocus(const(SpellInfo)* spell)
    {
        import dmangos.world.cluster.replication : Replica;

        const focus = spell.casting.requiresSpellFocus;
        if (!focus || spell.isPassive)
            return SpellCastResult.ok;
        const at = me.state.position, reach = me.state.values.get!UNIT_FIELD_COMBATREACH;
        enum float search = 100; // the farthest focus distance in the data
        foreach (object; me.map.objectsNear(at, search))
        {
            const(GameObjectTemplate)* template_;
            if (auto go = cast(GameObject) object)
                template_ = go.template_;
            else if (auto copy = cast(Replica) object)
                if (copy.fields.type == TypeId.gameObject)
                    template_ = copy.fields.get!OBJECT_FIELD_ENTRY in env.worldData.gameObjectTemplates;
            if (template_ is null)
                continue;
            const p = object.position;
            const distance = (p.distanceSq(at)) ^^ 0.5f;
            if (focusInReach(template_.type, template_.spellFocus.focus, template_.spellFocus.distance, focus, distance, reach))
                return SpellCastResult.ok;
        }
        return SpellCastResult.requiresSpellFocus;
    }

    /// The spell's tools in the bags (see the module documentation), or `SPELL_FAILED_TOTEMS`.
    package(dmangos.world) SpellCastResult checkTools(const(SpellInfo)* spell)
    {
        foreach (tool; spell.casting.totems)
            if (tool && me.state.inventory.count(tool) == 0)
                return SpellCastResult.totems;
        static if (isTbc)
            foreach (kind; spell.casting.totemCategories)
                if (kind && !hasToolOfKind(kind))
                    return SpellCastResult.totemCategory;
        return SpellCastResult.ok;
    }

    static if (isTbc)
    {
        /// 2.4.3: whether an item in the bags is a tool of kind `kind` (`TotemCategory.dbc`) or a better one.
        private bool hasToolOfKind(uint kind)
        {
            const wanted = env.clientData.totemCategories.lookup(kind);
            if (wanted is null)
                return true; // a kind the client data does not have: nothing to check against
            return me.state.inventory.any((const item) {
                if (item.proto is null || !item.proto.details.totemCategory)
                    return false;
                const have = env.clientData.totemCategories.lookup(item.proto.details.totemCategory);
                return have !is null && toolDoes(have.type, have.mask, wanted.type, wanted.mask);
            });
        }
    }

    /// The enchanting and jewelcrafting skills (`SkillLine.dbc`).
    private enum uint skillEnchanting = 333, skillJewelcrafting = 755, skillInscription = 773;

    /// The item the last cast refused with `needMoreItems` has too few of: the refusal names it and how many it takes.
    package(dmangos.world) uint tooFew;
    /// So many ores or herbs a prospecting or milling takes.
    package(dmangos.world) enum uint pileUsed = 5;

    /**
     * Whether a spell may work on the item aimed at (`targets.item`): disenchanting, prospecting, or picking its lock.
     * `start`: the cast is starting (the chance that the lock resists is rolled as it completes).
     */
    package(dmangos.world) SpellCastResult checkItemTarget(const(SpellInfo)* spell, const ref SpellTargets targets, uint castItem,
        bool start)
    {
        foreach (i; 0 .. 3)
            switch (spell.effect[i])
            {
            case SpellEffect.disenchant:
            {
                // The caster's own (not one in the trade window), and one that disenchants.
                const item = trading.itemByGuid(targets.item);
                if (item is null || !item.proto.details.disenchantId)
                    return SpellCastResult.cantBeDisenchanted;
                // 2.4.3: its `RequiredDisenchantSkill` in enchanting (CMaNGOS-tbc `CheckItems`)
                static if (isTbc)
                    if (item.proto.details.requiredDisenchantSkill > 0
                            && me.state.skillValue(skillEnchanting)[0] < item.proto.details.requiredDisenchantSkill)
                        return SpellCastResult.lowCastLevel;
                break;
            }
            case SpellEffect.enchantItem:
            {
                // 2.4.3: no lower item level than the spell's own (the ring enchants' 35: CMaNGOS-tbc `CheckItems`)
                static if (isTbc)
                    if (auto item = trading.itemByGuid(targets.item))
                        if (item.proto.details.itemLevel < spell.casting.baseLevel)
                            return SpellCastResult.lowLevel;
                break;
            }
            case SpellEffect.prospecting:
            {
                // An ore that may be prospected, five of it, its `RequiredSkillRank` in jewelcrafting (CMaNGOS-tbc
                // `CheckItems`)
                if (const refused = checkPile(targets.item, 0x40000, SpellCastResult.cantBeProspected, skillJewelcrafting))
                    return refused;
                break;
            }
            case SpellEffect.milling:
            {
                // 3.3.5a: a herb that may be milled, likewise, its skill rank in inscription (TrinityCore 3.3.5
                // `Spell::CheckItems`; the client's `SPELL_FAILED_CANT_BE_MILLED`)
                if (const refused = checkPile(targets.item, 0x2000_0000, SpellCastResult.cantBeMilled, skillInscription))
                    return refused;
                break;
            }
            case SpellEffect.openLock, SpellEffect.openLockItem:
            {
                if (targets.gameObject || !targets.item)
                    break; // a game object's: `ObjectUse.checkTarget`
                const item = trading.itemByGuid(targets.item);
                if (item is null)
                    return SpellCastResult.itemGone;
                const lockId = item.proto.details.lockId;
                if (!lockId || (item.values[ITEM_FIELD_FLAGS] & itemDynFlagUnlocked))
                    return SpellCastResult.alreadyOpen;
                uint skillId;
                int required, value;
                const result = objects.canOpenLock(spell, i, lockId, castItem, skillId, required, value);
                if (result != SpellCastResult.ok)
                    return result;
                // An orange lock may resist as the cast completes (lockpicking may fail even at the most skill).
                if (!start && skillId && !castItem && lockResists(required, uniform!"[]"(value - 25, value + 37, me.map.random)))
                    return SpellCastResult.tryAgain;
                break;
            }
            default:
                break;
            }
        return SpellCastResult.ok;
    }

    /// Whether the pile `guid` may be prospected or milled: `flag` among its item's, enough of it, and its
    /// `RequiredSkillRank` in `skill`.
    private SpellCastResult checkPile(ulong guid, uint flag, SpellCastResult unfit, uint skill)
    {
        const item = trading.itemByGuid(guid);
        if (item is null || !(item.proto.flags & flag))
            return unfit;
        if (item.count < pileUsed)
        {
            tooFew = item.entry;
            return SpellCastResult.needMoreItems;
        }
        return me.state.skillValue(skill)[0] < item.proto.requiredSkillRank ? SpellCastResult.lowCastLevel
            : SpellCastResult.ok;
    }

    /// `SPELL_EFFECT_DISENCHANT` on the player's item `itemGuid`: see the module documentation.
    package(dmangos.world) void disenchantItem(const(SpellInfo)* spell, ulong itemGuid)
    {
        auto item = trading.itemByGuid(itemGuid);
        if (item is null || !item.proto.details.disenchantId)
            return;
        enchanting.updateCraftSkill(spell.id);
        looting.showItemLoot(item, ItemLootKind.disenchanting);
    }

    /**
     * 2.4.3's `SPELL_EFFECT_PROSPECTING` on the player's ore `itemGuid`: one that may be prospected (`ITEM_FLAG_
     * PROSPECTABLE`), five of it, opens into its `prospecting_loot_template`; five are used up when it is
     * released (CMaNGOS-tbc `EffectProspecting`, `Loot::Release`). (Its skill rises only where a realm's
     * configuration says so: not here.)
     */
    package(dmangos.world) void prospectItem(ulong itemGuid)
    {
        enum uint itemFlagProspectable = 0x40000, oreUsed = 5;
        auto item = trading.itemByGuid(itemGuid);
        if (item is null || !(item.proto.flags & itemFlagProspectable) || item.count < oreUsed)
            return;
        looting.showItemLoot(item, ItemLootKind.prospecting);
    }

    /// 3.3.5a's `SPELL_EFFECT_MILLING` on the caster's herb: five of a millable one (`ITEM_FLAG_MILLABLE` 0x20000000)
    /// into its pigments.
    package(dmangos.world) void millItem(ulong itemGuid)
    {
        enum uint itemFlagMillable = 0x2000_0000, herbsUsed = 5;
        auto item = trading.itemByGuid(itemGuid);
        if (item is null || !(item.proto.flags & itemFlagMillable) || item.count < herbsUsed)
            return;
        looting.showItemLoot(item, ItemLootKind.milling);
    }

    /**
     * `SPELL_EFFECT_OPEN_LOCK` on the player's item `itemGuid` (a lockbox): its lock opened, the lockpicking
     * skill may rise (not with a key, and once: not while its loot is open), the item is unlocked and its loot
     * opens.
     */
    package(dmangos.world) void openItemLock(const(SpellInfo)* spell, size_t i, ulong itemGuid, uint castItem)
    {
        auto item = trading.itemByGuid(itemGuid);
        if (item is null)
            return;
        uint skillId;
        int required, value;
        if (objects.canOpenLock(spell, i, item.proto.details.lockId, castItem, skillId, required, value) != SpellCastResult.ok)
            return;
        if (skillId && !castItem && itemGuid !in looting.itemLoots)
            if (const pure_ = me.state.skillValue(skillId)[0])
                objects.updateGatherSkill(skillId, pure_, required);
        item.values.set!ITEM_FIELD_FLAGS(item.values[ITEM_FIELD_FLAGS] | itemDynFlagUnlocked);
        me.state.inventory.setState(item, ItemState.changed);
        me.flushInventory();
        looting.showItemLoot(item);
    }
}
