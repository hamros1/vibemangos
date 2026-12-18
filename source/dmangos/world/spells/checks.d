/**
 * Whether a player may cast a spell, and at what (`SpellChecks`, a part of `dmangos.world.spells.spellhandlers.Spells`):
 * the checks before a cast starts and as it goes (`checkCast`), the spell's attributes (`checkCastAttributes`), its
 * target (`checkTarget`), the aura states and spells it asks of its caster or target, what crowd control allows,
 * the item it needs to fit, a skinner's skill, and a spell focus or named object nearby.
 */
module dmangos.world.spells.checks;

import dmangos.world.spells : needsLineOfSight;
import std.typecons : Flag, No, Yes;

import dmangos.world.spells.ids;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.world.core.defines : ItemClass;
import dmangos.world.spells : SpellInfo, spellAttrEx2CanTargetDead;
import dmangos.world.spells.combopoints : ComboPoints;
import dmangos.world.character.runes : affordsRunes;
import dmangos.world.data.clientdata : isArenaMap;
import dmangos.world.combat.unit : UnitKind, UnitRef;

/// Whether `spell` may be cast at a dead creature: skinning, or by its attribute.
private bool reachesDead(const ref SpellInfo spell)
{
    return spell.hasEffect(SpellEffect.skinning) || reachesTheDead(spell);
}

/// 3.3.5a: whether `spell` may be cast at a creature that died (the Greatmother's Soulcatcher, the Ebon Blade Banner),
/// which hears of it as a living one does.
bool reachesTheDead(const ref SpellInfo spell) pure nothrow @nogc @safe
{
    return isWotlk && (spell.attributesEx2 & spellAttrEx2CanTargetDead) != 0;
}

/// 3.3.5a: whether an aura in `auras` lets `spell` go without its reagents (`SPELL_AURA_NO_REAGENT_USE`, 256: Decimation:
/// "Soul Fires cast under the effect of Decimation cost no shard").
bool reagentsKept(S)(const ref S auras, const(SpellInfo)* spell)
{
    foreach (aura; auras.list)
        foreach (k; 0 .. 3)
            if (maskAuraOver(aura, k, AuraType.noReagentUse, spell))
                return true;
    return false;
}

/// 3.3.5a: whether effect `k` of `aura` is of `type` over `spell`, by its class mask: the auras whose class mask names
/// the spells they change (`SPELL_AURA_MOD_IGNORE_SHAPESHIFT`, `SPELL_AURA_ABILITY_IGNORE_AURASTATE`, Chaos Bolt's
/// `SPELL_AURA_IGNORE_ABSORB`).
bool maskAuraOver(A)(A aura, size_t k, AuraType type, const(SpellInfo)* spell)
{
    import dmangos.world.spells : familyFlagsMeet;
    import dmangos.world.spells.procs : affectMask3Of, affectMaskOf;

    return (aura.effects & (1 << k)) && aura.type(k) == type
        && aura.spell.casting.spellFamilyName == spell.casting.spellFamilyName
        && familyFlagsMeet(spell.casting, affectMaskOf(aura.spell, k), affectMask3Of(aura.spell, k));
}

/// Whether `spell` disarms and does nothing but put auras on (Disarm, Dismantle; not Riposte, which also strikes).
private bool onlyDisarms(const ref SpellInfo spell) pure nothrow @nogc @safe
{
    bool any;
    foreach (i; 0 .. 3)
    {
        if (!spell.effect[i])
            continue;
        const kind = spell.casting.applyAuraName[i];
        if (spell.effect[i] != SpellEffect.applyAura)
            return false;
        any |= kind == AuraType.modDisarm
            || isWotlk && (kind == AuraType.modDisarmOffhand || kind == AuraType.modDisarmRanged);
    }
    return any;
}

/// See the module documentation.
/**
 * Whether `spell`'s target must face its caster, as the caster faces it: Gouge's, "Target must be facing you" (its
 * tooltip), whose attributes are its alone.
 */
bool targetFacesCaster(const ref SpellInfo spell) pure nothrow @nogc @safe
{
    enum uint isAbility = 0x10, notShapeshift = 0x10000, doNotSheath = 0x40000, cancelsAutoAttack = 0x100000;
    return spell.attributes == (isAbility | notShapeshift | doNotSheath | cancelsAutoAttack);
}

final class SpellChecks
{
    import dmangos.world.spells.classspells : ClassRules;
    import dmangos.world.gm.gmsession : GmSession;
    import dmangos.world.character.itemuse : ItemUse;
    import dmangos.world.combat.combathandlers : Melee;
    import dmangos.world.objects.gameobjecthandlers : ObjectUse;
    import dmangos.world.creatures.pethandlers : Pets;
    import dmangos.world.character.professions : Professions;
    import dmangos.world.session.scripthost : ScriptHooks;
    import dmangos.world.social.tradehandlers : Trading;
    import dmangos.world.character.roles : peer, PlayerPresence;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.character : Character;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.spells.modifiers : SpellModOp;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.core.defines : knownPower, Power;
    import dmangos.world.objects.movement : MovementFlags, Position;
    import dmangos.world.character.player : DeathState;
    import dmangos.world.combat.relations : canAttack, isFriend;
    import dmangos.world.spells.casting;
    import dmangos.world.spells : SpellEffect, SpellInfo;
    import dmangos.protocol.updatefields;
    import dmangos.world.spells.spellhandlers : Spells;

    private PlayerPresence me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        ClassRules classRules;
        GmSession gmSession;
        ItemUse itemUse;
        Melee melee;
        ObjectUse objects;
        Pets pets;
        Professions professions;
        ScriptHooks scriptHooks;
        Trading trading;
    }
    private Spells spells;
    private WorldEnvironment env;

    ///
    // 3.3.5a: whether a Death Knight has its spell's runes ("Not enough runes": the rune power's `noPower`).
    private bool hasRunesFor(const(SpellInfo)* spell)
    {
        static if (isWotlk)
            return !spell.casting.runeCostId
                || affordsRunes(me.state, env.clientData.spellRuneCosts.lookup(spell.casting.runeCostId));
        else
            return true;
    }

    this(Character me, Spells spells, WorldEnvironment env)
    {
        this.me = me;
        this.character = me;
        this.spells = spells;
        this.env = env;
    }

package(dmangos.world):
    /**
     * Whether the cast may go, and if not, why. `start`: also what only matters
     * when it starts (cooldowns, a cast in progress, standing, moving).
     */
    /**
     * What its caster needs of itself (`CasterAuraState`: Revenge, Riposte, Mongoose Bite after a block, a dodge or a
     * parry) and of its target (`TargetAuraState`: Execute under a fifth of its health). 2.4.3 also what neither may
     * have (`CasterAuraStateNot`: no Stealth under Faerie Fire, no Divine Shield under Forbearance, no Ice Block under
     * Hypothermia; `TargetAuraStateNot`: no Power Word: Shield on a Weakened Soul).
     */
    SpellCastResult auraStateRefusal(const(SpellInfo)* spell, const ref SpellTargets targets, bool triggered)
    {
        import dmangos.world.spells.aurastate : AuraState;

        if (!offHandFor(spell)) // (as needed by a triggered cast too)
            return SpellCastResult.equippedItemClass;
        const stateFree = isWotlk && freeing(spell, AuraType.ignoreAuraState) >= 0;
        if (!triggered && spell.casterAuraState && !stateFree && !classRules.hasAuraState(cast(AuraState) spell.casterAuraState))
            return SpellCastResult.casterAuraState;
        if (spell.casting.casterAuraStateNot && classRules.hasAuraState(cast(AuraState) spell.casting.casterAuraStateNot))
            return SpellCastResult.casterAuraState;
        if (targets.unit && (spell.casting.targetAuraState || spell.casting.targetAuraStateNot))
            if (auto other = targets.unit == me.state.guid ? me.unit : me.map.unit(targets.unit))
            {
                if (!triggered && spell.casting.targetAuraState && targets.unit != me.state.guid && !stateFree
                        && !classRules.unitHoldsAuraState(other, cast(AuraState) spell.casting.targetAuraState))
                    return SpellCastResult.targetAuraState;
                if (spell.casting.targetAuraStateNot
                        && classRules.unitHoldsAuraState(other, cast(AuraState) spell.casting.targetAuraStateNot))
                    return SpellCastResult.targetAuraState;
            }
        return auraSpellRefusal(spell, targets, triggered);
    }

    /**
     * 3.3.5a's own auras a spell asks of (`CasterAuraSpell`, `TargetAuraSpell`) or forbids to (`ExcludeCasterAuraSpell`,
     * `ExcludeTargetAuraSpell`) its caster and its target: Rune Strike after a dodge or a parry (56817), no Avenging
     * Wrath or Divine Shield under Forbearance (61988, 25771), no Ice Block under Hypothermia (41425). 0 in 1.12 and
     * 2.4.3. Refused as an aura state is (TrinityCore's `Spell::CheckCast`: the cores' estimate of the result).
     */
    SpellCastResult auraSpellRefusal(const(SpellInfo)* spell, const ref SpellTargets targets, bool triggered)
    {
        if (!triggered && targets.unit && onlyDisarms(*spell))
            if (auto armed = me.map.unit(targets.unit))
                if (!holdsWeapon(armed))
                    return SpellCastResult.targetNoWeapons;
        const needs = spell.casting.auraSpells;
        if (!needs[0] && !needs[1] && !needs[2] && !needs[3])
            return SpellCastResult.ok;
        auto self = me.unit;
        if (!triggered && needs[0] && !self.hasAuraOf(needs[0]))
            return SpellCastResult.casterAuraState;
        if (needs[2] && self.hasAuraOf(needs[2]))
            return SpellCastResult.casterAuraState;
        if (targets.unit && (needs[1] || needs[3]))
            if (auto other = targets.unit == me.state.guid ? self : me.map.unit(targets.unit))
            {
                if (!triggered && needs[1] && !other.hasAuraOf(needs[1]))
                    return SpellCastResult.targetAuraState;
                if (needs[3] && other.hasAuraOf(needs[3]))
                    return SpellCastResult.targetAuraState;
            }
        return SpellCastResult.ok;
    }

    /// Whether `other` has a weapon to lose: in its main hand, and in 3.3.5a, whose Disarm and Dismantle take the others
    /// too, in any. (Before, the client's own words for the refusal, "Target has no weapons equipped", are all there is.)
    private static bool holdsWeapon(UnitRef other)
    {
        import dmangos.world.core.defines : equipmentSlotMainhand;

        foreach (ubyte hand; 0 .. isWotlk ? 3 : 1)
        {
            if (other.kind == UnitKind.creature && other.creature.holdsWeapon(hand))
                return true;
            if (other.kind == UnitKind.player)
                if (const item = other.session.state.inventory.equipped(cast(ubyte)(equipmentSlotMainhand + hand)))
                    if (item.proto !is null && item.proto.itemClass == ItemClass.weapon)
                        return true;
        }
        return false;
    }

    /**
     * Whether `spell` may go for its off hand: one that needs a weapon there (`SPELL_ATTR_EX3_REQ_OFFHAND`: Whirlwind's
     * 44949, Mutilate's), triggered too, only with one, usable (not a shield, nor a held-in-hand).
     */
    private bool offHandFor(const(SpellInfo)* spell)
    {
        import dmangos.world.core.defines : equipmentSlotOffhand, ItemClass;

        enum uint requiresOffHand = 0x0100_0000;
        if (!(spell.casting.attributesEx3 & requiresOffHand))
            return true;
        const item = me.state.inventory.equipped(equipmentSlotOffhand);
        return !(isWotlk && me.state.auras.has(AuraType.modDisarmOffhand)) && item !is null && item.proto !is null && item.proto.itemClass == ItemClass.weapon
            && !(item.maxDurability && item.durability == 0);
    }

    /**
     * Whether the player wears an item of the spell's class and subclass, not broken:
     * a weapon in the hands or the ranged slot; armour anywhere worn (a shield in the off hand).
     */
    bool hasItemFitToSpell(const(SpellInfo)* spell)
    {
        import dmangos.world.core.defines : equipmentSlotHead, equipmentSlotMainhand, equipmentSlotOffhand,
            equipmentSlotRanged, equipmentSlotTabard, ItemClass;

        bool fits(ubyte slot)
        {
            const item = me.state.inventory.equipped(slot);
            if (item is null || item.proto is null || (item.maxDurability && item.durability == 0))
                return false;
            if (isWotlk && ((slot == equipmentSlotOffhand && me.state.auras.has(AuraType.modDisarmOffhand))
                    || (slot == equipmentSlotRanged && me.state.auras.has(AuraType.modDisarmRanged)))) // (taken: Dismantle)
                return false;
            return item.proto.itemClass == spell.equippedItemClass
                && (spell.equippedItemSubClassMask == 0 || (spell.equippedItemSubClassMask & (1 << item.proto.subClass)));
        }

        if (spell.equippedItemClass == ItemClass.weapon)
        {
            foreach (slot; [equipmentSlotMainhand, equipmentSlotOffhand, equipmentSlotRanged])
                if (fits(cast(ubyte) slot))
                    return true;
            return false;
        }
        if (spell.equippedItemClass == ItemClass.armor)
        {
            foreach (slot; equipmentSlotHead .. equipmentSlotTabard)
                if (fits(cast(ubyte) slot))
                    return true;
            return false;
        }
        return true;
    }

    /**
     * Whether `spell` may be cast at `targets` (from the item `itemEntry`, 0: none): `SpellCastResult.ok`, else why not.
     * `starting`: the cast begins, so what only a beginning cast checks is checked too (a cast in progress, the
     * cooldowns, the pet); the cast is checked again, without it, as it completes. `remote`: the target, when
     * another node simulates it (`Map.observedUnit`), else none.
     */
    package(dmangos.world) SpellCastResult checkCast(const(SpellInfo)* spell, const ref SpellTargets targets,
        Flag!"triggered" triggered, uint itemEntry, Flag!"starting" starting)
    {
        return checkCast(spell, targets, triggered, itemEntry, starting, UnitRef.init);
    }

    /// ditto
    package(dmangos.world) SpellCastResult checkCast(const(SpellInfo)* spell, const ref SpellTargets targets,
        Flag!"triggered" triggered, uint itemEntry, Flag!"starting" starting, UnitRef remote,
        Flag!"playerHandoff" playerHandoff = No.playerHandoff)
    {
        enum uint castableWhileSitting = 0x08000000; // SPELL_ATTR_CASTABLE_WHILE_SITTING
        const now = env.now();
        const preflight = playerHandoff && remote;
        // A finishing move needs combo points on its target (Slice and Dice, cast on oneself: on anyone).
        if (!triggered && ComboPoints.usedBy(*spell)
                && (spells.combo.points == 0 || (targets.unit && targets.unit != me.state.guid && targets.unit != spells.combo.target)))
            return me.state.classId == 1 ? SpellCastResult.casterAuraState : SpellCastResult.noComboPoints; // a warrior's Overpower
        const stateRefused = auraStateRefusal(spell, targets, triggered);
        if (stateRefused != SpellCastResult.ok)
            return stateRefused;
        if (me.state.deathState != DeathState.alive && !(spell.attributes & spellAttrCastableWhileDead))
            return me.state.deathState == DeathState.ghost ? SpellCastResult.notWhileGhost : SpellCastResult.casterDead;
        if (!triggered)
        {
            const refused = spells.casterRefusal(spell);
            if (refused != SpellCastResult.ok)
                return refused;
        }
        if (starting && !triggered)
        {
            if (spells.generic.active)
                return SpellCastResult.spellInProgress;
            if (!gmSession.cooldownCheat)
                if (const at = spell.id in spells.cooldowns.spellReadyAt)
                    if (*at > now)
                        return SpellCastResult.notReady;
            // The category of a cast from an item is the item's if it names one (a Swiftness Potion's is the
            // healing potions' 4, though its spell has none: `Player::IsSpellReady` with the item).
            if (const category = itemUse.cooldownCategoryOf(spell, itemEntry))
                if (const at = category in spells.cooldowns.categoryReadyAt)
                    if (*at > now && !gmSession.cooldownCheat)
                        return SpellCastResult.notReady;
            if (!gmSession.cooldownCheat && spells.onGlobalCooldown(spell.casting.startRecoveryCategory, now))
                return SpellCastResult.notReady;
            // Its school locked out by an interrupt: only a spell that silence stops (`PreventionType`), not
            // Arcane Shot or a Serpent Sting (`WorldObject::IsSpellReady`).
            if (spell.casting.preventionType == 1 && spell.casting.school < spells.cooldowns.schoolLockedUntil.length
                    && spells.cooldowns.schoolLockedUntil[spell.casting.school] > now && !gmSession.cooldownCheat)
                return SpellCastResult.notReady;
            if (combatForbids(spell))
                return SpellCastResult.affectingCombat;
            if (me.state.values.getByte!UNIT_FIELD_BYTES_1(0) != 0 && !(spell.attributes & castableWhileSitting))
                return SpellCastResult.notStanding;
            // The item the spell needs worn (a fishing pole, a ranged weapon to shoot).
            if (spell.equippedItemClass >= 0 && !hasItemFitToSpell(spell))
                return SpellCastResult.equippedItemClass;
            const attributeResult = checkCastAttributes(spell, targets);
            if (attributeResult != SpellCastResult.ok)
                return attributeResult;
        }
        if (starting && !triggered)
        {
            const petResult = pets.castCheck(spell, targets);
            if (petResult != SpellCastResult.ok)
                return petResult;
        }
        // The target the effects need (a triggered spell's at any range: the range check is not for it).
        const result = checkTarget(spell, targets, triggered, remote, playerHandoff);
        if (result != SpellCastResult.ok)
            return result;
        if (!triggered && !preflight)
        {
            const classResult = classRules.castCheck(spell, targets); // `dmangos.world.spells.classspells`
            if (classResult != SpellCastResult.ok)
                return classResult;
        }
        if (spell.hasEffect(SpellEffect.pickpocket))
            if (auto victim = cast(Creature) me.map.findObject(targets.unit))
                if (!victim.template_.pickpocketLootId)
                    return SpellCastResult.targetNoPockets;
        if (spell.hasEffect(SpellEffect.skinning))
        {
            const skinResult = checkSkinning(targets.unit);
            if (skinResult != SpellCastResult.ok)
                return skinResult;
        }
        // A game object: near, free, its lock opened.
        const goResult = objects.checkTarget(spell, targets, itemEntry);
        if (goResult != SpellCastResult.ok)
            return goResult;
        // An item: disenchanted, its lock picked (`dmangos.world.character.professions`).
        const itemResult = professions.checkItemTarget(spell, targets, itemEntry, starting);
        if (itemResult != SpellCastResult.ok)
            return itemResult;
        // Its spell focus near (an anvil, a forge, a fire), then reagents, then tools in the bags.
        const focusResult = checkSpellFocusAndNamedObject(spell, triggered: triggered);
        if (focusResult != SpellCastResult.ok)
            return focusResult;
        if (!triggered && itemEntry == 0)
        {
            const cost = spells.costOf(*spell);
            // Health as the power (Bloodrage, Health Funnel): more than it costs, or `CASTER_AURASTATE`.
            if (spell.casting.powerType == powerHealth)
            {
                if (cost > 0 && me.state.values.health <= cost)
                    return SpellCastResult.casterAuraState;
            }
            else if ((cost > 0 && (!knownPower(spell.casting.powerType)
                    || me.state.values.power(cast(Power) spell.casting.powerType) < cost)) || !hasRunesFor(spell))
                return SpellCastResult.noPower;
            foreach (i, reagent; reagentsKept(me.state.auras, spell) ? null : spell.reagents[]) // (Decimation's: none)
                if (reagent > 0 && me.state.inventory.count(reagent) < spell.casting.reagentCount[i])
                    return SpellCastResult.reagents;
            if (!spells.hasAmmoFor(spell))
                return SpellCastResult.noAmmo;
        }
        if (!triggered)
        {
            const toolResult = professions.checkTools(spell);
            if (toolResult != SpellCastResult.ok)
                return toolResult;
        }
        // The spell's script needs the authoritative target and runs on its node after the handoff.
        if (preflight)
            return SpellCastResult.ok;
        // Last, the spell's script may refuse it (CMaNGOS's `OnCheckCast`): a capture's creature, a camera's turtle.
        {
            import dmangos.scripting.api : CastChecked, CastRefusal, EntityRef;

            CastRefusal refusal;
            if (scriptHooks.spellEvent(spell, CastChecked(EntityRef(me.state.guid), EntityRef(targets.unit)), refusal))
                return cast(SpellCastResult) refusal;
        }
        // At the trade window's "will not be traded" item: kept for the trade's end (`dmangos.world.social.tradehandlers`).
        if (targets.mask & TargetFlags.tradeItem)
            return trading.tradeSpellCheck(spell, targets, itemEntry);
        return SpellCastResult.ok;
    }

    /**
     * What the caster's state refuses (CMaNGOS's `CheckCasterAuras`): nothing while stunned, feared or disoriented,
     * no silence-type spell silenced, no pacify-type ability pacified; but a spell that frees from it (Will of the
     * Forsaken, Escape Artist, the insignia: an immunity to a mechanic, or its dispel) may be cast.
     */
    SpellCastResult crowdControlRefusal(const(SpellInfo)* spell)
    {
        enum uint states = UnitFlags.stunned | UnitFlags.silenced | UnitFlags.pacified | UnitFlags.fleeing
            | UnitFlags.confused;
        const flags = me.state.values.unitFlags;
        if (!(flags & states))
            return SpellCastResult.ok;
        foreach (i; 0 .. 3)
            if (spell.effect[i] == SpellEffect.dispelMechanic
                    || (spell.effect[i] == SpellEffect.applyAura
                        && (spell.casting.applyAuraName[i] == AuraType.mechanicImmunity
                            || spell.casting.applyAuraName[i] == AuraType.mechanicImmunityMask)))
                return SpellCastResult.ok;
        import dmangos.world.spells.casting : preventionPacify, preventionSilence;
        import dmangos.world.spells.glyphs : needsGlyphStunned;

        // 2.4.3's AttributesEx5: usable while stunned (0x8: Barkskin), feared (0x20000), confused (0x40000) (the PvP
        // trinket has all three; CMaNGOS-tbc's names)
        enum uint usableStunned = 0x8, usableFeared = 0x20000, usableConfused = 0x40000;
        const ex5 = spell.casting.attributesEx5;
        if ((flags & UnitFlags.stunned) && (!(ex5 & usableStunned) || needsGlyphStunned(character, spell)))
            return SpellCastResult.stunned;
        if ((flags & UnitFlags.silenced) && spell.casting.preventionType == preventionSilence)
            return SpellCastResult.silenced;
        if ((flags & UnitFlags.pacified) && spell.casting.preventionType == preventionPacify)
            return SpellCastResult.pacified;
        if ((flags & UnitFlags.fleeing) && !(ex5 & usableFeared))
            return SpellCastResult.fleeing;
        if ((flags & UnitFlags.confused) && !(ex5 & usableConfused))
            return SpellCastResult.confused;
        return SpellCastResult.ok;
    }

    /// Whether being in combat forbids `spell` (`SPELL_ATTR_CANT_USED_IN_COMBAT`: Charge; 3.3.5a: not under an aura of
    /// `SPELL_AURA_ABILITY_IGNORE_AURASTATE` of misc 1 over it, Juggernaut's and Warbringer's).
    private bool combatForbids(const(SpellInfo)* spell)
    {
        return (spell.attributes & spellAttrNotInCombat) && melee.inCombat
            && !(isWotlk && freeing(spell, AuraType.ignoreAuraState) == 1);
    }

    /// 3.3.5a: the misc value of an aura of this player's of `type` over `spell` (`freeing`; -1: none): of
    /// `SPELL_AURA_MOD_IGNORE_SHAPESHIFT` frees it of its form (Shadow Dance's openers), of
    /// `SPELL_AURA_ABILITY_IGNORE_AURASTATE` of its aura states (Sudden Death's Execute; misc 1: Juggernaut's Charge
    /// in combat).
    private int freeing(const(SpellInfo)* spell, AuraType type)
    {
        foreach (aura; me.state.auras.list)
            foreach (k; 0 .. 3)
                if (maskAuraOver(aura, k, type, spell))
                    return aura.spell.miscValue[k];
        return -1;
    }

    /**
     * What a spell's attributes ask of the caster and its target as the cast starts (CMaNGOS's `Spell::CheckCast`
     * and `GetErrorAtShapeshiftedCast`): its form, outdoors, stealth, a weapon in the main hand; behind the
     * target (Backstab), facing it, a target out of combat (Sap).
     */
    SpellCastResult checkCastAttributes(const(SpellInfo)* spell, const ref SpellTargets targets)
    {
        static if (isTbc) // (`usableInArena`)
            if (!usableInArena(spell) && isArenaMap(env.clientData, me.state.mapId))
                return SpellCastResult.notInArena;
        static if (isTbc) // (patch 2.3.0: "Portal spells to capital cities can no longer be cast in battlegrounds", and
            if (opensMagePortal(*spell)) // Atiesh "can no longer open portals in battlegrounds": AzerothCore 18173)
                if (const map = env.clientData.maps.lookup(me.state.mapId))
                    if (map.isBattleground)
                        return SpellCastResult.incorrectArea;
        import dmangos.world.data.clientdata : actsAsShapeshifted;
        import dmangos.world.combat : hasInArc;
        import dmangos.world.core.defines : equipmentSlotMainhand;
        import dmangos.world.character.player : PlayerFlags;

        enum : uint
        {
            isAbility = 0x10, onlyOutdoors = 0x8000, notShapeshift = 0x10000, onlyStealthed = 0x20000,
            doNotSheath = 0x40000, cancelsAutoAttack = 0x100000,                       // Attributes
            initiatesCombat = 0x200, onlyPeacefulTargets = 0x100,                      // AttributesEx
            allowWhileNotShapeshifted = 0x00080000, initiateCombatPostCast = 0x100000, // AttributesEx2
            requiresMainHand = 0x400,                                                  // AttributesEx3
        }
        // Its form: a stance (or Stealth, Shadowform) is cast as unshifted; Cat or Bear Form are not. 3.3.5a: none
        // needed by the spells an aura frees of it (Shadow Dance: "allowing the use of Sap, Garrote, Ambush ...
        // regardless of being stealthed").
        const form = me.state.values.getByte!(shapeshiftFormField)(shapeshiftFormByte);
        const formMask = form ? 1u << (form - 1) : 0;
        const formFree = isWotlk && freeing(spell, AuraType.ignoreShapeshift) >= 0;
        if (formMask & spell.casting.stancesNot)
            return SpellCastResult.notShapeshift;
        if (!formFree && !(formMask & spell.stances))
        {
            if (actsAsShapeshifted(env.clientData, form))
            {
                if (spell.attributes & notShapeshift)
                    return SpellCastResult.notShapeshift;
                if (spell.stances)
                    return SpellCastResult.onlyShapeshift;
            }
            else if (spell.stances && !(spell.attributesEx2 & allowWhileNotShapeshifted))
                return SpellCastResult.onlyShapeshift;
        }
        if ((spell.attributes & onlyOutdoors) && !me.state.hasFlag(PlayerFlags.gm))
            if (auto terrain = me.map.collision)
                if (terrain.hasVmaps)
                {
                    const p = me.state.position;
                    if (!terrain.isOutdoors(p.x, p.y, p.z + 2.0f))
                        return SpellCastResult.onlyOutdoors;
                }
        if ((spell.attributes & onlyStealthed) && !formFree && !me.state.auras.has(AuraType.modStealth))
            return SpellCastResult.onlyStealthed;
        if (spell.casting.attributesEx3 & requiresMainHand)
        {
            const weapon = me.state.inventory.equipped(equipmentSlotMainhand);
            if (weapon is null || weapon.proto.itemClass != ItemClass.weapon || weapon.durability == 0 && weapon.maxDurability
                    || (me.state.values.unitFlags & UnitFlags.disarmed))
                return SpellCastResult.equippedItemClassMainhand;
        }
        // Its target: where it stands to the caster, and whether it fights.
        if (targets.unit == 0 || targets.unit == me.state.guid)
            return SpellCastResult.ok;
        auto other = me.map.unit(targets.unit);
        if (!other)
            return SpellCastResult.ok;
        const here = me.state.position, it = other.position;
        enum ulong pounce = 0x20000;
        enum uint familyDruid = 7;
        if ((spell.attributesEx & initiatesCombat) && (spell.attributesEx2 & initiateCombatPostCast)
                && !(spell.casting.spellFamilyName == familyDruid && (spell.casting.spellFamilyFlags & pounce)))
            if (hasInArc(it, here) || !hasInArc(here, it)) // seen by it, or not facing it: not at its back
                return SpellCastResult.notBehind;
        if (targetFacesCaster(*spell) && (!hasInArc(here, it) || !hasInArc(it, here)))
            return SpellCastResult.notInfront;
        if ((spell.id in env.worldData.spellFacing) && !hasInArc(here, it))
            return SpellCastResult.unitNotInfront;
        if ((spell.attributesEx & onlyPeacefulTargets) && (other.unitFlags & UnitFlags.inCombat))
            return SpellCastResult.targetAffectingCombat; // Sap, Distract
        return SpellCastResult.ok;
    }

    /**
     * Whether `target` may be skinned by this player: a creature, dead, looted, with its skin on, and
     * the player's skill high enough for its level (`professions.skinningSkillFor`).
     */
    SpellCastResult checkSkinning(ulong target)
    {
        import dmangos.world.character.professions : skinningSkillFor;

        auto creature = cast(Creature) me.map.findObject(target);
        if (creature is null)
            return SpellCastResult.badTargets;
        if (creature.alive)
            return SpellCastResult.targetNotDead;
        if (!creature.skinnable)
            return SpellCastResult.targetUnskinnable;
        if (creature.loot !is null)
            return SpellCastResult.targetNotLooted;
        const value = cast(int) me.state.skillValue(creature.skinningSkill)[0];
        const level = cast(int) creature.values.level;
        if (skinningSkillFor(level) > value)
            return SpellCastResult.lowCastLevel;
        return SpellCastResult.ok;
    }

    /// Whether the effects' implicit targets have what they need: an enemy, a friend, any unit, in range and sight.
    SpellCastResult checkTarget(const(SpellInfo)* spell, const ref SpellTargets targets, bool triggered,
        UnitRef remote, bool playerHandoff)
    {
        bool needsEnemy, needsUnit;
        foreach (i; 0 .. 3)
        {
            if (spell.effect[i] == 0)
                continue;
            const a = spell.implicitTargetA[i];
            if (a == ImplicitTarget.enemy)
                needsEnemy = true;
            else if (a == ImplicitTarget.unit || a == ImplicitTarget.friend || a == ImplicitTarget.unitRaid
                    || a == ImplicitTarget.unitFriendChainHeal)
                needsUnit = true;
        }
        if (!needsEnemy && !needsUnit)
            return SpellCastResult.ok;
        // A resurrection: at a dead player (or its corpse, which stands for it), never the living.
        enum uint raiseAlly = 61_999;
        const raising = spell.hasEffect(SpellEffect.resurrect) || spell.hasEffect(SpellEffect.resurrectNew)
            || (isWotlk && spell.id == raiseAlly);
        ulong unitTarget = targets.unit;
        bool atCorpse;
        Position corpseAt;
        if (raising && !unitTarget && targets.corpse)
        {
            import dmangos.world.character.corpse : Corpse;

            if (auto corpse = cast(Corpse) me.map.findObject(targets.corpse))
            {
                unitTarget = corpse.values.get!CORPSE_FIELD_OWNER;
                atCorpse = true;
                corpseAt = corpse.position;
            }
        }
        const guid = unitTarget ? unitTarget : me.state.guid;
        if (guid == me.state.guid)
            return needsEnemy && !spells.forcedOnSelf ? SpellCastResult.badTargets : SpellCastResult.ok;
        if (!me.map.questSpawnVisible(me.state, guid))
            return SpellCastResult.badTargets;
        auto creature = cast(Creature) me.map.findObject(guid);
        Position at;
        float reach;
        uint targetMoves; // its movement flags (the range's leeway when both run)
        bool targetIsPlayer;
        if (creature !is null)
        {
            if (playerHandoff)
                return SpellCastResult.badTargets;
            if (!creature.alive && !reachesDead(*spell))
                return SpellCastResult.targetsDead;
            if (needsEnemy && !canAttack(melee.relatingNow(), creature.ai.relatingOf(), env.clientData))
                return SpellCastResult.targetFriendly;
            at = creature.position;
            reach = creature.values.get!UNIT_FIELD_COMBATREACH;
            targetMoves = creature.movement.flags;
        }
        else if (auto other = melee.playerOnMap(guid))
        {
            if (playerHandoff)
            {
                if (other.transferring)
                    return SpellCastResult.badTargets;
                if (!needsEnemy && !isFriend(melee.relatingNow(), other.melee.relatingNow(), env.clientData,
                    spells.groups.sameGroup(me.state.guid, other.state.guid)))
                    return SpellCastResult.targetEnemy;
            }
            if (needsEnemy && !canAttack(melee.relatingNow(), other.melee.relatingNow(), env.clientData,
                spells.groups.sameGroup(me.state.guid, other.state.guid)))
                return SpellCastResult.targetFriendly;
            // Not a friend's spell on one dueling another (TrinityCore issue 19518, Devour Magic).
            if (!needsEnemy && other.dueling.inDuel && !other.dueling.duelingWith(me.state.guid))
                return SpellCastResult.targetDueling;
            if (raising && (other.state.deathState == DeathState.alive || env.settings.hardcore)) // (Hardcore: no spell)
                return env.settings.hardcore ? SpellCastResult.badTargets : SpellCastResult.targetNotDead;
            if (!raising && other.state.deathState != DeathState.alive)
                return SpellCastResult.targetsDead;
            at = atCorpse ? corpseAt : other.state.position;
            reach = other.state.values.get!UNIT_FIELD_COMBATREACH;
            targetMoves = other.state.movement.flags;
            targetIsPlayer = true;
        }
        else if (remote)
        {
            const fields = remote.seenFields;
            if (!fields.health)
                return playerHandoff ? SpellCastResult.targetsDead : SpellCastResult.badTargets;
            if (playerHandoff)
            {
                const other = remote.replica.unitRelations(env.clientData);
                if (needsEnemy && !canAttack(melee.relatingNow(), other, env.clientData,
                    spells.groups.sameGroup(me.state.guid, remote.combatGuid)))
                    return SpellCastResult.targetFriendly;
                if (!needsEnemy && !isFriend(melee.relatingNow(), other, env.clientData,
                    spells.groups.sameGroup(me.state.guid, guid)))
                    return SpellCastResult.targetEnemy;
            }
            else if (fields.get!PLAYER_DUEL_ARBITER)
                return SpellCastResult.badTargets;
            at = remote.position;
            reach = fields.get!UNIT_FIELD_COMBATREACH;
        }
        else
            return SpellCastResult.badTargets;
        if (triggered)
            return SpellCastResult.ok;
        // Within the spell's range, reaches included, and in line of sight.
        auto r = range(*spell, env.clientData);
        r[1] = spells.spellMod(SpellModOp.range, spell, r[1]);
        const p = me.state.position;
        const distance = (p.distanceSq(at)) ^^ 0.5f;
        import dmangos.world.spells.damage : spellRangeResult;

        // Both running (moving, not walking: the client's `Spell_C_GetMinMaxRange`), the maximum is longer.
        enum uint running = MovementFlags.forward | MovementFlags.strafeLeft | MovementFlags.strafeRight
            | MovementFlags.jumping;
        bool runs(uint flags) { return (flags & running) && !(flags & MovementFlags.walkMode); }
        const inRange = spellRangeResult(*spell, r[0], r[1], distance, me.state.values.get!UNIT_FIELD_COMBATREACH, reach,
            rangeFlags(*spell, env.clientData),
            runs(me.state.movement.flags) && runs(targetMoves), targetIsPlayer);
        if (inRange != SpellCastResult.ok)
            return inRange;
        if (needsLineOfSight(*spell) && !me.map.inLineOfSight(p, at))
            return SpellCastResult.lineOfSight;
        return SpellCastResult.ok;
    }

    SpellCastResult checkSpellFocusAndNamedObject(const(SpellInfo)* spell, bool triggered)
    {
        const result = professions.checkSpellFocus(spell);
        if (result != SpellCastResult.ok)
            return result;
        if (!triggered && spells.targeting.namedIsMissing(spell))
            return SpellCastResult.badTargets;
        if (!spells.scripts.rule(spell.id).summonAtNamedObject)
            return result;
        Position at;
        return spells.namedSummonDestination(spell, at) ? SpellCastResult.ok : SpellCastResult.requiresSpellFocus;
    }
}

/// Whether `spell` opens a mage's portal (its family's `SPELL_EFFECT_TRANS_DOOR`: the cities' portals, Atiesh's).
bool opensMagePortal(const ref SpellInfo spell) pure nothrow @nogc @safe
{
    enum uint mageFamily = 3;
    return spell.casting.spellFamilyName == mageFamily && spell.hasEffect(SpellEffect.transDoor);
}

/**
 * Whether `spell` may be cast in an arena: not if its data says so (`AttributesEx4` 0x10000), always if it says that
 * (0x20000); otherwise not with a cooldown over 15 minutes (2.4.3: warcraft.wiki.gg "Arena"; the cooldowns arena
 * entry ends are those of 15 or less), on 3.3.5a of 10 minutes or more (patch 3.3.0: "Abilities with a base cooldown
 * of 10 minutes or more can no longer be used in Arenas").
 */
bool usableInArena(const(SpellInfo)* spell) pure nothrow @nogc @safe
{
    enum uint notInArena = 0x10000, ignoreArenaRules = 0x20000; // AttributesEx4
    if (spell.casting.attributesEx4 & notInArena)
        return false;
    if (spell.casting.attributesEx4 & ignoreArenaRules)
        return true;
    const longest = spell.recoveryTime > spell.categoryRecoveryTime ? spell.recoveryTime : spell.categoryRecoveryTime;
    return isWotlk ? longest < 10 * 60_000 : longest <= 15 * 60_000;
}

unittest
{
    SpellInfo spell;
    spell.categoryRecoveryTime = 20 * 60_000; // Lay on Hands
    assert(!usableInArena(&spell));
    spell.casting.attributesEx4 = 0x20000;
    assert(usableInArena(&spell));
    spell = SpellInfo.init;
    spell.recoveryTime = 5 * 60_000; // Heroism
    assert(usableInArena(&spell));
    spell.casting.attributesEx4 = 0x10000;
    assert(!usableInArena(&spell));
    spell = SpellInfo.init;
    spell.recoveryTime = 10 * 60_000;
    assert(usableInArena(&spell) == !isWotlk);
}
