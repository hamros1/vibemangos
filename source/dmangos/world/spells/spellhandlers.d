/**
 * Casting spells: the cast opcodes, checking, counting down, casting, the cost, the hit rolls and
 * the spell effects, mixed into `dmangos.world.character.Character`.
 *
 * A cast is checked (known, alive, not busy, off cooldown, enough power and reagents, a fitting
 * target in range and in sight), shown (`SMSG_SPELL_START`), counts down its cast time (moving
 * interrupts most), then goes: its cooldowns start, its power and reagents are taken, the hit is
 * rolled against each hostile target, everyone around sees it (`SMSG_SPELL_GO`) and the effects
 * happen. Spells "on next swing" (Heroic Strike) wait for the next main-hand swing and replace it.
 * Items with an on-use spell (food, drink, the hearthstone) cast it.
 *
 * The effects done here: school damage, weapon damage (with bonus and percentage), heals,
 * energize, teleports (home bind), creating items, learning spells, triggering spells and the rest
 * of the effect switch; auras are `dmangos.world.spells.aurahandlers`'s, threat, taunts, charges, leaps,
 * drains, traps and the like `dmangos.world.spells.effecthandlers`'. Those no player's cast does yet are
 * logged once each.
 */
module dmangos.world.spells.spellhandlers;


import dmangos.world.spells.ids;

/// See the module documentation.
final class Spells
{
    import core.time : seconds;
    import dmangos.world.spells.classspells : CustomValues;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.character : Character;
    import dmangos.scripting.registry : ScriptRuntime;
    import dmangos.world.character : PlayerDirectory;
    import dmangos.world.cluster.hooks : ClusterHooks;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.core.idsource : IdSource;
    import dmangos.world.core.scriptworld : ScriptWorld;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.creatures.deaths : DeadCreatures;
    import dmangos.world.objects.ships : Ships;
    import dmangos.world.social.group : Groups;
    import dmangos.world.spells.remotespells : RemoteSpells;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private Character me;

    // What it uses of the world, handed at construction.
    private ClusterHooks cluster;
    private WorldContext context;
    private DeadCreatures deadCreatures;
    private WorldEnvironment env;
    private Ships fleet;
    private Groups groups;
    private IdSource ids;
    private PlayerDirectory players;
    private RemoteSpells remoteSpells;
    private ScriptWorld scripting;
    private ScriptRuntime scripts;

    ///
    this(Character me,
         ClusterHooks cluster,
         WorldContext context,
         DeadCreatures deadCreatures,
         WorldEnvironment env,
         Ships fleet,
         Groups groups,
         IdSource ids,
         PlayerDirectory players,
         RemoteSpells remoteSpells,
         ScriptWorld scripting,
         ScriptRuntime scripts)
    {
        this.me = me;
        this.cluster = cluster;
        this.context = context;
        this.deadCreatures = deadCreatures;
        this.env = env;
        this.fleet = fleet;
        this.groups = groups;
        this.ids = ids;
        this.players = players;
        this.remoteSpells = remoteSpells;
        this.scripting = scripting;
        this.scripts = scripts;
    }

    import dmangos.world.character.inventory : InventoryResult;
    import dmangos.world.objects.gameobject : GameObjectType;
    import dmangos.protocol.spell : ClientCastSpell, ClientSpellId, ClientUseItem;
    import dmangos.protocol.unit : ClientSetSelection;
    import dmangos.world.spells.ids;
    import dmangos.world.spells.modifiers : applySpellMod, effectOp, SpellModOp;
    import std.algorithm.comparison : max;
    import core.time : Duration, msecs, MonoTime;
    import std.random : uniform, uniform01;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.cluster.protocol : AreaDamage, PartyHeal;
    import dmangos.log : info, warning;
    import dmangos.world.combat : AttackType, armorAgainst, armorReducedDamage, creatureTypeHumanoid, blockChance, critChance, dodgeChance, missChance,
        parryChance, weaponDamage;
    import dmangos.world.spells.auras : Aura, AuraInterrupt;
    import dmangos.world.session.inworld : ArrivalAction;
    import dmangos.world.character.inventory : Item;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.combat.unit : UnitKind, UnitRef;
    import dmangos.world.objects.gameobject : GameObject;
    import dmangos.world.social.group : Group;
    import dmangos.world.character.loot : LootItem;
    import dmangos.world.core.defines : knownPower, maxPowers, Power, Stat;
    import dmangos.world.objects.movement : MovementFlags, Position;
    import dmangos.world.session.opcodes;
    import dmangos.world.character.player : DeathState;
    import dmangos.world.combat.relations : canAttack, isEnemy, isFriend;
    import dmangos.world.cluster.replication : Replica;
    import dmangos.world.spells.casting;
    import dmangos.protocol.spell;
    import dmangos.world.spells : SpellEffect, SpellInfo;
    import dmangos.world.objects.updatefields;

package(dmangos.world):
    /// A spell being cast or waiting for the next swing (`dmangos.world.spells.effects`).
    alias Casting = imported!"dmangos.world.spells.effects".SpellCast;

    /// A missile's effect on its target, due when it arrives.
    static struct PendingHit
    {
        const(SpellInfo)* spell;
        size_t effect;
        ulong target;
        Casting casting;
        int left;      // ms of flight left
        uint bounce;
    }

    /// A persistent area aura's spot under way (`dmangos.world.spells.persistentareas`).
    alias PersistentArea = imported!"dmangos.world.spells.persistentareas".PersistentArea;

    package(dmangos.world) Casting generic;         // the spell being cast (with a cast time), if any

    private static struct CastHandoff
    {
        uint spell, mapId, instance;
        SpellTargets targets;
        int remaining, total;
        uint itemEntry;
        ulong itemGuid;
        int[3] values;
        ubyte which;
        bool alwaysHits, triggered, playerHandoff;
        uint triggeredBy, pushbacks;
    }

    private static struct AuraIdentity
    {
        uint spell;
        ulong caster;
    }

    private static struct MissileHandoff
    {
        static struct AuraMask
        {
            ulong target;
            ubyte mask;
        }

        CastHandoff cast_;
        uint deadline, bounce;
        ulong target;
        ubyte effect, persistentDone;
        Position gameObjectOrigin;
        AuraMask[] auraEffects;
    }

    private static struct FlightHandoff
    {
        static struct Spend
        {
            uint spell;
            bool triggered;
            AuraIdentity[] auras;
        }

        static struct Used
        {
            uint forSpell;
            AuraIdentity aura;
        }

        uint mapId, instance;
        MissileHandoff[] hits;
        Spend[] spends;
        Used[] used;
    }

    package(dmangos.world) const(SpellInfo)* channelSpell;  // the spell being channelled, if any
    package(dmangos.world) ulong channelObject;             // an object the channel is at (a fishing bobber)
    package(dmangos.world) ulong bobber;                    // this angler's fishing bobber, while it floats
    int bobberAge, bobberBite, bobberGone; // ms since cast; when the fish bites; when the bobber goes
    bool bobberLooted;               // the catch is being looted: the bobber stays until then
    bool channelFailed;              // an effect of the spell failed (not fishable): no channel
    package(dmangos.world) PersistentArea[] persistentAreas; // this caster's spots of persistent area auras
    package(dmangos.world) PendingHit[] pendingHits;         // missiles on their way: their effects when they arrive
    MissileSpend[] missileSpends;     // casts whose charged modifiers wait for their missiles to land

    /// Whether a charged modifier changes a spell's effects where they land (its crit, its damage), not its cast.
    static bool changesImpact(const Aura aura)
    {
        import dmangos.world.spells.modifiers : SpellModOp;

        foreach (i; 0 .. 3)
        {
            const type = aura.spell.casting.applyAuraName[i];
            if (type != AuraType.addFlatModifier && type != AuraType.addPctModifier)
                continue;
            switch (aura.misc(i))
            {
            case SpellModOp.damage, SpellModOp.critChance, SpellModOp.critDamageBonus, SpellModOp.allEffects,
                    SpellModOp.effect1, SpellModOp.effect2, SpellModOp.effect3, SpellModOp.dot:
                return true;
            default:
                break;
            }
        }
        return false;
    }

    static struct MissileSpend
    {
        const(SpellInfo)* spell;
        Aura[] hadAtStart;
        bool triggered;
    }
    package(dmangos.world) ulong channelTarget;             // ... at whom
    package(dmangos.world) int channelTimer;                // ... for so many more milliseconds
    package(dmangos.world) Casting nextSwing;               // the spell waiting for the next main-hand swing, if any
    package(dmangos.world) MonoTime[uint] spellReadyAt;     // when each spell's cooldown ends
    package(dmangos.world) MonoTime[uint] categoryReadyAt;  // ... and by category
    package(dmangos.world) uint[uint] cooldownCategory;     // spell -> the category its cooldown started (to save and show it)
    package(dmangos.world) uint[uint] cooldownItem;         // spell -> the item it was cast from
    MonoTime gcdReadyAt;             // when category 133's global cooldown ends
    /// 2.4.3: the client's number for its latest cast (`CMSG_CAST_SPELL`, `CMSG_USE_ITEM`), echoed in the result.
    package(dmangos.world) ubyte castCount;

    /// `SMSG_CAST_RESULT` for this player's cast: 2.4.3's client is told only of a failure, with its cast's number.
    package(dmangos.world) void deliverCastResult(uint spell, SpellCastResult result, const SpellInfo* info = null)
    {
        static if (imported!"dmangos.clientversion".isTbc)
            if (result == SpellCastResult.ok)
                return;
        // The reagent the player lacks, not merely the spell's first.
        uint missing;
        if (info !is null && result == SpellCastResult.reagents)
            foreach (i, reagent; info.reagents)
                if (reagent > 0 && me.player.inventory.count(reagent) < info.casting.reagentCount[i])
                {
                    missing = reagent;
                    break;
                }
        me.deliver(castResultPacket(spell, result, info, castCount, missing));
    }

    // -----------------------------------------------------------------------
    // The opcodes
    // -----------------------------------------------------------------------

    /// The client casts a spell the player knows, at what it chose.
    @Handles(Opcode.CMSG_CAST_SPELL, WorldState.inWorld)
    void handleCastSpell(const ClientCastSpell request)
    {
        static if (imported!"dmangos.clientversion".isTbc)
            castCount = request.castCount;
        if (me.crowdControl.charmed)
            return;
        const id = request.id;
        auto targets = request.targets;
        const spell = env.worldData.spells.spell(id);
        // Not known or passive: a cheat, ignored.
        if (spell is null || !me.player.knowsSpell(id) || spell.isPassive)
            return;
        if (me.hasPendingPlayerSpell())
            return deliverCastResult(id, SpellCastResult.spellInProgress, spell);
        if (isMindVision(id) && findMindVisionTarget(id, targets))
            return;
        if (spell.hasEffect(SpellEffect.duel))
        {
            if (auto replica = cast(Replica) me.map.findObject(targets.unit))
                if (replica.fields.type == TypeId.player && players.onlinePlayer(targets.unit) is null)
                {
                    const result = me.dueling.duel is null && !me.melee.inCombat && !me.taxi.flying
                        ? checkCast(spell, targets, false, 0, true, replica) : SpellCastResult.badTargets;
                    if (result == SpellCastResult.ok
                        && me.actAtReplica(targets.unit, ArrivalAction(0, id, targets.unit)))
                        return;
                    deliverCastResult(id,
                        result == SpellCastResult.ok ? SpellCastResult.badTargets : result, spell);
                    return;
                }
            castSpell(spell, targets, false, 0);
            return;
        }
        // The client may name its current selection even though an area cast is centered on the caster.
        if (targets.unit && targets.unit != me.player.guid && !isCasterCenteredClusterSpell(*spell))
            if (auto replica = cast(Replica) me.map.findObject(targets.unit))
            {
                if (replica.fields.type == TypeId.player && players.onlinePlayer(targets.unit) is null
                    && isPlayerHandoffSpell(*spell))
                    return handoffPlayerSpell(spell, targets, replica);
                if (remoteLeechTarget(spell, targets.unit) !is null)
                {
                    castSpell(spell, targets, false, 0);
                    return;
                }
                if (me.actAtReplica(targets.unit, ArrivalAction(0, id, targets.unit)))
                    return;
            }
        // At another node's game object (a lock): opened there.
        if (targets.gameObject && me.actAtReplica(targets.gameObject, ArrivalAction(0, id, 0, 0, 0, targets.gameObject)))
            return;
        if (const named = namedScriptHandoffTarget(spell, targets))
            if (me.actAtReplica(named, ArrivalAction(spell: id, namedCreature: named, castTargets: targets)))
                return;
        castSpell(spell, targets, false, 0);
    }

    import dmangos.cluster.protocol : MindVisionTarget;

    private static struct PendingMindVision
    {
        uint spell;
        ushort node;
        MindVisionTarget request;
        MonoTime deadline;
    }

    package(dmangos.world) PendingMindVision mindVisionAsked;

    package(dmangos.world) static bool isMindVision(uint spell)
    {
        return spell == 2096 || spell == 10909;
    }

    private bool findMindVisionTarget(uint spell, const ref SpellTargets targets)
    {
        import dmangos.world.objects : HighGuid, highGuidOf;

        if (!targets.unit || highGuidOf(targets.unit) != HighGuid.player || cluster.sendMindVisionTarget is null
            || context.playerRelay is null || players.onlinePlayer(targets.unit) !is null
            || me.map.findObject(targets.unit) !is null || !env.canWrite())
            return false;
        const remote = players.remotePlayer(targets.unit);
        if (remote is null || !remote.node)
            return false;
        auto request = MindVisionTarget(me.player.guid, targets.unit, ids.nextGameplaySequence(), me.map.id, me.map.instanceId);
        const node = remote.node;
        mindVisionAsked = PendingMindVision(spell, node, request, env.now() + 2.seconds);
        if (cluster.sendMindVisionTarget(node, request))
            return true;
        mindVisionAsked = PendingMindVision.init;
        return false;
    }

    package void mindVisionTargetFound(ushort peer, const ref MindVisionTarget message)
    {
        const asked = mindVisionAsked;
        if (!asked.spell || peer != asked.node || message.sequence != asked.request.sequence
            || message.target != asked.request.target || message.map != asked.request.map
            || message.instance != asked.request.instance || me.player is null || message.caster != me.player.guid)
            return;
        mindVisionAsked = PendingMindVision.init;
        const spell = env.spellInfo(asked.spell);
        auto result = SpellCastResult.badTargets;
        if (spell !is null && me.player.knowsSpell(asked.spell) && message.state.length
            && env.now() < asked.deadline && me.map.id == message.map && me.map.instanceId == message.instance)
        {
            auto target = new Replica(message.target, peer, message.state);
            if (target.fields.type == TypeId.player && target.position.isFinite)
            {
                const targets = SpellTargets(TargetFlags.unit, message.target);
                result = checkCast(spell, targets, false, 0, true, target);
                if (result == SpellCastResult.ok)
                {
                    if (me.actAtOwner(peer, message.target, ArrivalAction(spell: asked.spell, spellTarget: message.target)))
                        return;
                    result = SpellCastResult.badTargets;
                }
            }
        }
        deliverCastResult(asked.spell, result, spell);
    }

    /// A supported area attack or party heal whose effects are all centered on the caster.
    private static bool isCasterCenteredClusterSpell(const ref SpellInfo spell)
    {
        import std.algorithm.comparison : among;
        import dmangos.world.spells.damage : isHostileAreaEffect, isPartyHealEffect;

        bool area;
        foreach (i, effect; spell.effect)
        {
            if (!effect)
                continue;
            with (ImplicitTarget)
            {
                const a = spell.implicitTargetA[i], b = spell.casting.implicitTargetB[i];
                const casterTarget = a.among(none, caster, casterSource) != 0;
                if ((casterTarget || a == enemiesAroundSource) && isHostileAreaEffect(spell, i))
                    area = true;
                else if ((casterTarget || a.among(partyInRange, partyAroundSource, party)) && isPartyHealEffect(spell, i))
                    area = true;
                else if (!(a == caster && b == none))
                    return false;
            }
        }
        return area;
    }

    /// A direct heal, buff, damage spell or debuff whose effects all target one named unit.
    static bool isPlayerHandoffSpell(const ref SpellInfo spell)
    {
        import std.algorithm.comparison : among;

        if (spell.isChannelled || isNextMeleeSwingSpell(spell) || autoRepeats(&spell))
            return false;
        bool friendly, hostile;
        foreach (i, effect; spell.effect)
        {
            if (!effect)
                continue;
            if (spell.casting.implicitTargetB[i] != ImplicitTarget.none || spell.casting.chainTarget[i] > 1)
                return false;
            const target = spell.implicitTargetA[i];
            if (target == ImplicitTarget.enemy)
            {
                if (!isWeaponDamage(effect) && !effect.among(SpellEffect.schoolDamage, SpellEffect.applyAura,
                    SpellEffect.healthLeech, SpellEffect.powerDrain, SpellEffect.powerBurn, SpellEffect.interruptCast))
                    return false;
                hostile = true;
                continue;
            }
            const friendlyTarget = target == ImplicitTarget.friend || target == ImplicitTarget.unitRaid
                || target == ImplicitTarget.unitFriendChainHeal;
            if (effect == SpellEffect.heal || effect == SpellEffect.healMaxHealth)
            {
                if (!friendlyTarget && target != ImplicitTarget.unit)
                    return false;
            }
            else if (effect != SpellEffect.applyAura || !friendlyTarget)
                return false;
            friendly = true;
        }
        return friendly != hostile;
    }

    private void handoffPlayerSpell(const(SpellInfo)* spell, const ref SpellTargets targets, const(Replica) replica)
    {
        import std.algorithm.comparison : among;

        SpellCastResult result;
        if (!targets.mask.among(TargetFlags.unit, TargetFlags.unitEnemy, TargetFlags.unit | TargetFlags.unitAlly,
            TargetFlags.unit | TargetFlags.unitEnemy))
            result = SpellCastResult.badTargets;
        else if (me.melee.inCombat)
            result = SpellCastResult.affectingCombat;
        else if (me.taxi.flying)
            result = SpellCastResult.notOnTaxi;
        else if (channelSpell !is null || nextSwing.active || autoRepeat !is null || pendingHits.length
            || persistentAreas.length)
            result = SpellCastResult.spellInProgress;
        else
        {
            result = checkCast(spell, targets, false, 0, true, replica, true);
            if (result == SpellCastResult.ok)
            {
                if (me.actAtReplica(targets.unit, ArrivalAction(0, spell.id, targets.unit)))
                    return;
                result = SpellCastResult.tryAgain;
            }
        }
        deliverCastResult(spell.id, result, spell);
    }

    /// 2.4.3: the player presses the mount button: off the mount, unless on a flight path (CMaNGOS-tbc
    /// `HandleCancelMountAuraOpcode`).
    @Handles(Opcode.CMSG_CANCEL_MOUNT_AURA, WorldState.inWorld)
    void handleCancelMountAura()
    {
        if (!me.taxi.flying)
            me.mounting.dismount();
    }

    /// The player selects a target: overpower's window and the combo points end on another (CMaNGOS `Player::SetSelection`).
    @Handles(Opcode.CMSG_SET_SELECTION, WorldState.inWorld)
    void handleSetSelection(const ClientSetSelection request)
    {
        if (me.classRules.reactiveLeft[typeof(me.classRules).ReactiveKind.overpower] > 0 && comboTarget && request.guid != comboTarget
                && request.guid != me.player.values.get!UNIT_FIELD_TARGET)
        {
            me.classRules.reactiveLeft[typeof(me.classRules).ReactiveKind.overpower] = 0;
            clearComboPoints();
        }
        me.player.setTarget(request.guid); // others see whom the player has targeted
        me.flushPlayerChanges();
    }

    /// The client cancels the cast in progress.
    @Handles(Opcode.CMSG_CANCEL_CAST, WorldState.inWorld)
    void handleCancelCast(const imported!"dmangos.protocol.spell".ClientCancelCast request)
    {
        if (me.crowdControl.charmed)
            return;
        if (mindVisionAsked.spell == request.id && request.id)
        {
            mindVisionAsked = PendingMindVision.init;
            return deliverCastResult(request.id, SpellCastResult.interrupted);
        }
        if (me.cancelPendingPlayerSpell(request.id))
            return deliverCastResult(request.id, SpellCastResult.interrupted);
        if (generic.active && generic.spell.id == request.id)
            interruptCast(SpellCastResult.interrupted);
        else if (nextSwing.active && nextSwing.spell.id == request.id)
            nextSwing.active = false;
    }

    /// The client uses an item: its on-use spell (food, drink, a hearthstone).
    @Handles(Opcode.CMSG_USE_ITEM, WorldState.inWorld)
    void handleUseItem(const ClientUseItem request)
    {
        static if (imported!"dmangos.clientversion".isTbc)
            castCount = request.castCount;
        static if (imported!"dmangos.clientversion".isWotlk)
            glyphSlot = request.glyphSlot; // (3.3.5a: the socket a glyph's effect 74 goes in)
        if (me.crowdControl.charmed)
            return;
        const bag = request.bag, slot = request.slot;
        auto targets = request.targets;
        useInventoryItem(me.player.inventory[bag, slot], targets, true);
    }

    /// 3.3.5a: the glyph socket the last item used names (`ClientUseItem.glyphSlot`), for its effect 74.
    package(dmangos.world) uint glyphSlot;

    /**
     * The player clicked a creature with the spell-click flag (3.3.5a's vehicles, quest creatures): what `spell_click`
     * names for it is cast, by the player (`cast_flags` 1) or the creature, at the player (2) or the creature
     * (TrinityCore 3.3.5 `HandleSpellClick`, `SpellClickInfo`: the cores' estimate). A vehicle's (aura 236) is left:
     * there are no vehicles yet. (Its conditions and `user_type` are not checked.)
     */
    @Handles(Opcode.CMSG_SPELLCLICK, WorldState.inWorld)
    void handleSpellClick(const imported!"dmangos.world.session.packets".ClientGuid request)
    {
        import dmangos.world.creatures.creature : Creature;

        enum uint spellClickFlag = 0x0100_0000; // UNIT_NPC_FLAG_SPELLCLICK
        enum uint playerCasts = 1, atPlayer = 2, controlVehicle = 236;
        auto npc = me.npcs.interactable(request.guid, spellClickFlag);
        if (npc is null)
            return;
        const clicks = npc.npcTemplate.entry in env.worldData.spellClicks;
        if (clicks is null)
            return;
        foreach (click; *clicks)
        {
            const spell = env.worldData.spells.spell(click[0]);
            if (spell is null)
                continue;
            bool vehicle;
            foreach (aura; spell.casting.applyAuraName)
                vehicle |= aura == controlVehicle;
            if (vehicle)
                continue;
            const target = click[1] & atPlayer ? me.player.guid : npc.guid;
            if (click[1] & playerCasts)
                castTriggeredAt(spell.id, target);
            else if (auto creature = cast(Creature) me.map.findObject(npc.guid))
                if (creature.ai !is null && creature.alive)
                    creature.ai.scriptCast(spell.id, target, 2 /* triggered */);
        }
    }

    private enum uint dominionOfSoul = 16053; // Orb of Draconic Energy

    /// Whether item `entry` may be used at `target`: any target, unless `item_required_target` names creatures for
    /// it, when only one of them, alive (type 1) or dead (2). A creature another node simulates is let be (it checks).
    package(dmangos.world) bool itemTargetAllowed(uint entry, ulong target)
    {
        const required = entry in env.worldData.itemRequiredTargets;
        if (required is null)
            return true;
        if (!target)
            return false;
        auto object = me.map.findObject(target);
        if (cast(Replica) object !is null)
            return true;
        auto creature = cast(Creature) object;
        if (creature is null)
            return false;
        foreach (row; *required)
            if (row[1] == creature.template_.entry && (row[0] == 1 ? creature.alive : row[0] == 2 && !creature.alive))
                return true;
        return false;
    }

    package(dmangos.world) void useInventoryItem(Item item, const ref SpellTargets targets, bool handoff, ulong namedCreature = 0)
    {
        if (me.crowdControl.charmed)
            return;
        if (item is null)
            return me.bags.sendEquipError(InventoryResult.itemNotFound);
        const proto = item.proto;
        if (proto.requiredLevel > me.player.data.level)
            return me.bags.sendEquipError(InventoryResult.cantEquipLevel, item);
        if (const error = me.itemUse.useItemError(item))
            return me.bags.sendEquipError(error);
        enum uint triggerOnUse = 0;
        const(SpellInfo)* spell;
        foreach (ref use; proto.details.spells)
            if (use.id && use.trigger == triggerOnUse)
                if ((spell = env.worldData.spells.spell(use.id)) !is null)
                    break;

        if (spell !is null && handoff && me.itemUse.hasChargesLeft(item))
        {
            if (const named = namedScriptHandoffTarget(spell, targets))
                if (me.actAtReplica(named, ArrivalAction(useItem: item.fullGuid, namedCreature: named, castTargets: targets)))
                    return;
            const target = spell.id == dominionOfSoul ? 0 : explicitItemTarget(*spell, targets);
            if (auto replica = cast(Replica) me.map.findObject(target))
                if (replica.fieldsOf.type != TypeId.player || (!me.melee.inCombat && !me.taxi.flying && isPlayerHandoffSpell(*spell)
                    && checkCast(spell, targets, false, proto.entry, true, replica, true) == SpellCastResult.ok))
                    if (me.actAtReplica(target, ArrivalAction(useItem: item.fullGuid, castTargets: targets)))
                        return;
        }
        if (namedCreature && (spell is null || !resumeNamedScriptCast(spell, namedCreature)))
            return;
        me.itemUse.bindOnUse(item);
        if (spell is null)
            return;
        auto actual = cast(SpellTargets) targets;
        if (spell.id == dominionOfSoul)
        {
            // Dominion's possession and haste affect the same named dragon, even if the client sent no unit.
            auto dragon = singleNamedScriptTarget(spell, false);
            if (!dragon)
                return deliverCastResult(spell.id, SpellCastResult.badTargets, spell);
            actual = SpellTargets(TargetFlags.unit, dragon.combatGuid);
        }
        // Only at the creatures `item_required_target` names, if it names any (CMaNGOS's `IsTargetValidForItemUse`).
        if (!itemTargetAllowed(proto.entry, actual.unit))
        {
            me.bags.sendEquipError(InventoryResult.ok, item); // (the item is let go: no longer grey)
            return deliverCastResult(spell.id, SpellCastResult.badTargets, spell);
        }
        // Resolve the item's script once, where its target is authoritative.
        if (me.scriptHooks.itemScript(proto.entry, actual.unit ? actual.unit : actual.gameObject))
            return deliverCastResult(spell.id, SpellCastResult.dontReport, spell);
        if (!me.itemUse.hasChargesLeft(item))
            return deliverCastResult(spell.id, SpellCastResult.noChargesRemain, spell);
        static if (imported!"dmangos.clientversion".isWotlk) // (a glyph: its socket)
        {
            const refusal = imported!"dmangos.world.character.talenthandlers".glyphRefusal(env.clientData, me.player,
                spell, glyphSlot);
            if (refusal != SpellCastResult.ok)
            {
                me.bags.sendEquipError(InventoryResult.ok, item);
                return deliverCastResult(spell.id, refusal, spell);
            }
        }
        me.itemUse.usingItemGuid = item.fullGuid; // its charges are taken when the cast goes
        scope (exit) me.itemUse.usingItemGuid = 0;
        castSpell(spell, actual, false, proto.entry);
    }

    private static ulong explicitItemTarget(const ref SpellInfo spell, const ref SpellTargets targets)
    {
        import std.algorithm.comparison : among;

        if (targets.mask & (TargetFlags.sourceLocation | TargetFlags.destLocation))
            return 0;
        foreach (i, effect; spell.effect)
            if (effect != SpellEffect.none)
            {
                const shape = spell.implicitTargetA[i];
                if (targets.unit && shape.among(ImplicitTarget.unit, ImplicitTarget.enemy, ImplicitTarget.friend,
                    ImplicitTarget.unitRaid, ImplicitTarget.unitFriendChainHeal))
                    return targets.unit;
                if (targets.gameObject && shape.among(ImplicitTarget.gameObject, ImplicitTarget.gameObjectItem))
                    return targets.gameObject;
            }
        return 0;
    }

    /// Scripts that need the caster and one nearby creature can start with both on the target's node.
    private ulong namedScriptHandoffTarget(const(SpellInfo)* spell, const ref SpellTargets targets)
    {
        if (context.playerRelay is null || (targets.mask != TargetFlags.self && spell.id != dominionOfSoul)
            || generic.active || channelSpell !is null)
            return 0;
        if (cluster.sendAreaDamage !is null && (remoteSpells.namedCreatureRouting(spell) != noEffect
                || remoteSpells.namedCreatureChannel(spell) != noEffect))
            return 0;
        auto chosen = singleNamedScriptTarget(spell, true);
        return chosen.replica !is null && me.map.inLineOfSight(me.player.position, chosen.position) ? chosen.combatGuid : 0;
    }

    package(dmangos.world) bool resumeNamedScriptCast(const(SpellInfo)* spell, ulong target)
    {
        auto chosen = singleNamedScriptTarget(spell, false);
        if (chosen && chosen.combatGuid == target && me.map.inLineOfSight(me.player.position, chosen.position))
            return true;
        deliverCastResult(spell.id, SpellCastResult.badTargets, spell);
        return false;
    }

    private UnitRef singleNamedScriptTarget(const(SpellInfo)* spell, bool acrossNodes)
    {
        import dmangos.world.creatures.dbscripts : DbScriptType;
        import dmangos.world.spells.damage : databaseSpellEffect;
        import std.algorithm.searching : any;

        const(uint)[] entries;
        foreach (i, effect; spell.effect)
        {
            if (effect == SpellEffect.none)
                continue;
            if (spell.casting.implicitTargetB[i] != ImplicitTarget.none)
                return UnitRef.init;
            const shape = spell.implicitTargetA[i];
            if (shape == ImplicitTarget.caster || (shape == ImplicitTarget.locationCasterDest
                && effect == SpellEffect.summonObjectWild)
                || (spell.id == dominionOfSoul && shape == ImplicitTarget.enemy && effect == SpellEffect.applyAura))
                continue;
            if (shape != ImplicitTarget.unitScriptNearCaster || spell.casting.chainTarget[i] > 1)
                return UnitRef.init;
            const allowed = context.spellScriptTargets(spell.id, i);
            if (!allowed.length && databaseSpellEffect(effect)
                && env.worldData.dbScripts.steps(DbScriptType.spell, spell.id).length
                && env.worldData.spellScriptObjects.get(spell.id, null)
                    .any!(object => !(object.inverseEffectMask & (1u << i))))
                continue; // The eligible creature's database script resolves its associated objects.
            if (!allowed.length || (entries.length && entries != allowed))
                return UnitRef.init;
            entries = allowed;
        }
        return entries.length ? scriptTargetNear(spell, entries, acrossNodes) : UnitRef.init;
    }

    // -----------------------------------------------------------------------
    // Casting
    // -----------------------------------------------------------------------

    /**
     * A spell starting: checked, shown, and either cast now (instant), kept for the
     * next swing, or counted down.
     */
    /// A spell a script casts for the player (triggered: no checks, no cost): at `target` (a unit), or itself.
    package(dmangos.world) void castTriggeredAt(uint spellId, ulong target)
    {
        const spell = env.worldData.spells.spell(spellId);
        if (spell is null || me.player is null)
            return;
        castSpell(spell, SpellTargets(TargetFlags.unit, target ? target : me.player.guid), true, 0);
    }

    /**
     * A creature's script makes this player cast `spellId` on itself (EventAI's `CAST_FORCE_TARGET_SELF`: a Death Talon
     * Captain's Mark of Detonation), triggered: a harmful spell too, which CMaNGOS lets a caster cast at itself.
     */
    package(dmangos.world) void castForcedOnSelf(uint spellId)
    {
        forcedOnSelf = true;
        scope (exit)
            forcedOnSelf = false;
        castTriggeredAt(spellId, me.player is null ? 0 : me.player.guid);
    }

    private bool forcedOnSelf; // `castForcedOnSelf`: its harmful spell may be at the player itself

    // -----------------------------------------------------------------------
    // Auto-repeating spells (Auto Shot, a wand's Shoot)
    // -----------------------------------------------------------------------

    private const(SpellInfo)* autoRepeat; /// the spell shot again and again; null if none
    private int autoRepeatMs;             /// until the next shot
    private enum AutoRepeatPhase { cycling, starting, moving, retrying }
    private AutoRepeatPhase autoRepeatPhase;

    /**
     * What a shot of `spell` (a spell of the ranged slot, `SPELL_ATTR_RANGED`) uses up: with a bow, gun or
     * crossbow, one of the ammunition set (`PLAYER_AMMO_ID`); with a thrown weapon that stacks, one of it.
     * False if it uses nothing.
     */
    private bool ammoFor(const(SpellInfo)* spell, out uint entry)
    {
        import dmangos.world.core.defines : equipmentSlotRanged, InventoryType;

        enum uint itemClassWeapon = 2, bow = 2, gun = 3, crossbow = 18;
        if (!spell.usesRangedSlot)
            return false;
        const weapon = me.player.inventory.equipped(equipmentSlotRanged);
        if (weapon is null || weapon.proto is null)
            return false;
        if (weapon.proto.inventoryType == InventoryType.thrown)
        {
            if (weapon.proto.stackable <= 1)
                return false; // one that does not stack is not used up (it would wear instead)
            entry = weapon.proto.entry;
            return true;
        }
        const sub = weapon.proto.subClass;
        if (weapon.proto.itemClass != itemClassWeapon || (sub != bow && sub != gun && sub != crossbow))
            return false;
        entry = me.player.values.get!PLAYER_AMMO_ID;
        return true;
    }

    /// Whether the player has what a shot of `spell` uses up.
    private bool hasAmmoFor(const(SpellInfo)* spell)
    {
        uint entry;
        return !ammoFor(spell, entry) || (entry != 0 && me.player.inventory.count(entry) > 0);
    }

    /// A shot of `spell` uses up its ammunition (or thrown weapon).
    private void takeAmmo(const(SpellInfo)* spell)
    {
        uint entry;
        if (ammoFor(spell, entry) && entry)
        {
            me.player.inventory.destroyCount(entry, 1);
            me.flushInventory();
        }
        else if (spell.attributes & 0x2) // a thrown weapon that does not stack wears instead (`Spell::TakeAmmo`)
        {
            import dmangos.world.core.defines : equipmentSlotRanged, InventoryType;

            const weapon = me.player.inventory.equipped(equipmentSlotRanged);
            if (weapon !is null && weapon.proto.inventoryType == InventoryType.thrown && weapon.proto.stackable <= 1)
                me.itemUse.loseDurability(equipmentSlotRanged, 1);
        }
    }

    /// Whether `spell` is off its cooldown: its own, and its category's (Ice Block's, the Hearthstone's).
    package(dmangos.world) bool spellIsReady(uint spell)
    {
        const now = env.now();
        if (auto at = spell in spellReadyAt)
            if (now < *at)
                return false;
        if (const info = env.worldData.spells.spell(spell))
            if (info.category)
                if (auto at = info.category in categoryReadyAt)
                    if (now < *at)
                        return false;
        return true;
    }

    /// Starts `spell`'s cooldown (its recovery time), as casting it does.
    private MonoTime[7] schoolLockedUntil; /// each school's lockout (an interrupt's), till then

    /**
     * Interrupted: the school of the cast that was going is locked for `ms` (the interrupt's duration); the
     * client sees its spells of the school cooling down (`SMSG_SPELL_COOLDOWN`).
     */
    package(dmangos.world) void lockOutSchool(uint school, int ms)
    {
        import core.time : msecs;
        import dmangos.protocol.spell : spellCooldown, SpellLockout;

        if (school >= schoolLockedUntil.length || ms <= 0)
            return;
        schoolLockedUntil[school] = env.now() + ms.msecs;
        SpellLockout[] locked;
        foreach (id; me.player.spells)
            if (const s = env.worldData.spells.spell(id))
                if (s.casting.school == school && !s.isPassive)
                    locked ~= SpellLockout(id, cast(uint) ms);
        me.deliver(spellCooldown(me.player.guid, locked));
    }

    /// The cooldowns of `spell`, not cast from an item, start now: its own and its category's (Reincarnation has
    /// only its category's hour), with the talents' (Improved Reincarnation).
    package(dmangos.world) void startCooldown(const(SpellInfo)* spell)
    {
        if (startCooldown(spell, 0, env.now()))
            checkpointCooldowns();
    }

    /// An auto-repeating spell (`SPELL_ATTR_EX2_AUTOREPEAT_FLAG`) cast by the client.
    static bool autoRepeats(const(SpellInfo)* spell) pure nothrow @nogc @safe
    {
        enum uint spellAttrEx2AutoRepeat = 0x20;
        return (spell.attributesEx2 & spellAttrEx2AutoRepeat) != 0;
    }

    /// Starts shooting `spell` again and again at the player's target (the first shot after half a second).
    private SpellCastResult startAutoRepeat(const(SpellInfo)* spell, SpellTargets targets)
    {
        const result = checkCast(spell, targets, false, 0, false);
        if (result != SpellCastResult.ok)
        {
            deliverCastResult(spell.id, result, spell);
            return result;
        }
        if (autoRepeat !is spell || autoRepeatPhase == AutoRepeatPhase.cycling)
            autoRepeatPhase = AutoRepeatPhase.starting;
        autoRepeat = spell;
        return SpellCastResult.ok;
    }

    /// The server stops the shooting: the client is told (`SMSG_CANCEL_AUTO_REPEAT`), or its button stays lit.
    package void stopAutoRepeat()
    {
        if (autoRepeat is null)
            return;
        autoRepeat = null;
        me.deliver(imported!"dmangos.protocol.spell".cancelAutoRepeat());
    }

    /// The client stops shooting.
    @Handles(Opcode.CMSG_CANCEL_AUTO_REPEAT_SPELL, WorldState.inWorld)
    void handleCancelAutoRepeat()
    {
        autoRepeat = null;
    }

    /**
     * Each tick: the auto-repeating spell shoots at the player's current target whenever its time comes
     * (the ranged weapon's attack time). If movement blocks the shot when due, retry every half
     * second. Wands cancel on movement. A failed cast check also ends the repeat.
     */
    package(dmangos.world) void updateAutoRepeat(Duration elapsed)
    {
        if (autoRepeat is null || me.player is null)
            return;
        enum uint movingCancels = 0x08; // AURA_INTERRUPT_FLAG_MOVING
        enum int windUpMs = 500, retryMs = 500;
        import dmangos.world.objects.movement : MovementFlags;

        enum uint moving = MovementFlags.forward | MovementFlags.backward | MovementFlags.strafeLeft
            | MovementFlags.strafeRight | MovementFlags.fallingFar; // not just turning
        const elapsedMs = cast(int) elapsed.total!"msecs";
        if (me.player.movement.flags & moving)
        {
            if (autoRepeat.casting.channelInterruptFlags & movingCancels)
                return stopAutoRepeat();
            autoRepeatMs -= elapsedMs;
            if (autoRepeatMs <= 0)
            {
                // Keep the next retry aligned with the original due time even when a tick spans it.
                autoRepeatMs = retryMs + autoRepeatMs % retryMs;
                autoRepeatPhase = AutoRepeatPhase.retrying;
            }
            else if (autoRepeatPhase != AutoRepeatPhase.retrying)
                autoRepeatPhase = AutoRepeatPhase.moving;
            return;
        }

        if (autoRepeatPhase == AutoRepeatPhase.starting || autoRepeatPhase == AutoRepeatPhase.moving)
        {
            // A stop before the first retry lets the wind-up overlap the remaining weapon time.
            if (autoRepeatPhase == AutoRepeatPhase.moving)
                autoRepeatMs -= elapsedMs;
            if (autoRepeatMs < windUpMs)
                autoRepeatMs = windUpMs;
            autoRepeatPhase = AutoRepeatPhase.cycling;
            return;
        }
        autoRepeatMs -= elapsedMs;
        if (autoRepeatMs > 0)
            return;
        if (autoRepeatPhase == AutoRepeatPhase.retrying)
        {
            autoRepeatPhase = AutoRepeatPhase.cycling;
            autoRepeatMs = windUpMs;
            return;
        }
        const target = me.player.values.get!UNIT_FIELD_TARGET;
        if (!target)
            return stopAutoRepeat();
        auto targets = SpellTargets(TargetFlags.unit, target);
        const result = checkCast(autoRepeat, targets, false, 0, false);
        if (result != SpellCastResult.ok)
        {
            deliverCastResult(autoRepeat.id, result, autoRepeat);
            return stopAutoRepeat();
        }
        const spell = autoRepeat;
        if (!hasAmmoFor(spell))
        {
            deliverCastResult(spell.id, SpellCastResult.noAmmo, spell);
            autoRepeat = null;
            return;
        }
        castSpell(spell, targets, true, 0);
        takeAmmo(spell);
        // A ranged attack that went: the target's auras that proc on it if a player (the shooter's procced as it
        // struck: `spellHitProcs`).
        {
            import dmangos.world.spells.aurahandlers : ProcFlag;

            if (auto other = me.melee.playerOnMap(target))
                other.auras.procAuras(ProcFlag.takeRangedAttack, me.unit);
        }
        autoRepeatMs = cast(int) me.player.values.get!UNIT_FIELD_RANGEDATTACKTIME + cast(int) spell.recoveryTime;
    }

    package(dmangos.world) SpellCastResult castSpell(const(SpellInfo)* spell, SpellTargets targets, bool triggered, uint itemEntry,
        bool playerHandoff = false)
    {
        // Auto Shot and the like: from now on, at each of their times.
        if (!triggered && autoRepeats(spell))
            return startAutoRepeat(spell, targets);
        if (targets.mask == TargetFlags.self)
            targets.unit = me.player.guid;
        auto drain = !triggered ? remoteLeechTarget(spell, targets.unit) : null;
        const result = checkCast(spell, targets, triggered, itemEntry, true, drain, playerHandoff || drain !is null);
        if (result != SpellCastResult.ok)
        {
            if (!triggered)
                deliverCastResult(spell.id, result, spell);
            return result;
        }
        auto c = Casting(spell, targets, 0, itemEntry, triggered, true);
        c.playerHandoff = playerHandoff;
        c.castItemGuid = itemEntry ? me.itemUse.usingItemGuid : 0;
        c.custom = me.classRules.pendingCustom; // a cast with amounts of its own (`castCustom`)
        me.classRules.pendingCustom = typeof(me.classRules.pendingCustom).init;
        // What a cast ends as it starts (`Spell::Prepare`): an item's use, then any action; not a triggered spell's,
        // nor one that is not an action (`SPELL_ATTR_EX2_NOT_AN_ACTION`).
        enum uint notAnAction = 0x10000000;
        if (!triggered && !(spell.attributesEx2 & notAnAction))
        {
            if (itemEntry)
                me.auras.interruptOnCast(AuraInterrupt.itemUse, spell);
            me.auras.interruptOnCast(AuraInterrupt.action, spell);
        }
        // The cast began: the spell's script hears of it before anything of it happens (`OnSuccessfulStart`).
        {
            import dmangos.scripting.api : CastStarted, EntityRef;

            me.scriptHooks.spellEvent(spell, CastStarted(EntityRef(me.player.guid), EntityRef(targets.unit)));
        }
        if (!triggered)
        {
            c.timer = me.gmSession.castTimeCheat || me.trading.tradeSpellCompleting ? 0 : max(0, cast(int)(spellMod(SpellModOp.castingTime, spell,
                castTime(*spell, env.clientData, me.player.data.level)) * me.player.castSpeedFactor()));
            c.castTime = c.timer;
            pushbacks = 0;
            enum uint gcdCategory = 133;
            if (spell.casting.startRecoveryCategory == gcdCategory && spell.casting.startRecoveryTime)
                gcdReadyAt = env.now() + globalCooldownMs(spell).msecs;
            me.map.sendToWatchers(me, spellStartPacket(me.player.guid, spell.id,
                cast(uint) c.timer, targets, castCount, c.castItemGuid), true);
        }
        if (isNextMeleeSwingSpell(*spell))
        {
            nextSwing = c;
            return SpellCastResult.ok;
        }
        if (c.timer <= 0)
            return go(c);
        generic = c;
        me.pets.checkpointSummons(true);
        return SpellCastResult.ok;
    }

    private Replica remoteLeechTarget(const(SpellInfo)* spell, ulong target)
    {
        import dmangos.world.spells.damage : isRemoteLeechChannel;

        if (cluster.sendAreaDamage is null || !target || me.map.unit(target) || !isRemoteLeechChannel(*spell))
            return null;
        auto copy = cast(Replica) me.map.findObject(target);
        return copy !is null && (copy.fields.type == TypeId.player || copy.fields.type == TypeId.unit) ? copy : null;
    }

    private Replica remoteChannelTarget(const(SpellInfo)* spell, ulong target)
    {
        if (remoteSpells.namedCreatureChannel(spell) != noEffect)
        {
            auto copy = cast(Replica) me.map.findObject(target);
            return copy !is null && copy.fields.type == TypeId.unit ? copy : null;
        }
        return remoteLeechTarget(spell, target);
    }

    /// The countdown of a cast in progress: it goes when its time is up.
    void update(Duration elapsed)
    {
        if (mindVisionAsked.spell && env.now() >= mindVisionAsked.deadline)
        {
            const spell = mindVisionAsked.spell;
            mindVisionAsked = PendingMindVision.init;
            deliverCastResult(spell, SpellCastResult.badTargets);
        }
        if (bobber)
            updateBobber(cast(int) elapsed.total!"msecs");
        if (persistentAreas.length)
            updatePersistentAreas(cast(int) elapsed.total!"msecs");
        me.effects.updateTraps(cast(int) elapsed.total!"msecs");
        if (pendingHits.length)
        {
            import dmangos.world.spells.damage : isTargetedProcEffect;

            // The missiles that arrive now (a copy: an effect may cast another).
            const diff = cast(int) elapsed.total!"msecs";
            PendingHit[] due;
            PendingHit[] still;
            foreach (hit; pendingHits)
            {
                hit.left -= diff;
                const waiting = hit.left <= 0 && hit.left > -2_000 && cluster.sendAreaDamage !is null
                    && isTargetedProcEffect(*hit.spell, hit.effect) && me.map.findObject(hit.target) is null
                    && !me.map.unit(hit.target);
                (hit.left > 0 || waiting ? still : due) ~= hit;
            }
            pendingHits = still;
            // A failed checkpoint holds only the landing back: the channel and the cast still count this tick.
            if (due.length && !me.pets.checkpointSummons(true))
            {
                foreach (ref hit; due)
                    hit.left = 1000;
                pendingHits ~= due;
                due = null;
            }
            PendingHit[] local;
            foreach (hit; due)
            {
                if (cluster.sendAreaDamage !is null && isTargetedProcEffect(*hit.spell, hit.effect))
                    if (auto copy = cast(Replica) me.map.findObject(hit.target))
                    {
                        auto remote = RemoteAreaDamage(copy.owner, AreaDamage(caster: me.player.guid, target: hit.target,
                            spell: hit.spell.id, effect: cast(ubyte) hit.effect, map: me.map.id, instance: me.map.instanceId,
                            triggered: hit.casting.triggered, playerProjectile: true), hit.bounce);
                        sendRolledReplicaEffect(hit.spell, hit.casting, remote);
                        continue;
                    }
                doEffect(hit.spell, hit.effect, hit.target, hit.casting, hit.bounce);
                local ~= hit;
            }
            // The charged modifiers of casts whose missiles have all landed.
            if (missileSpends.length)
            {
                import std.algorithm.searching : any;

                MissileSpend[] waiting;
                foreach (m; missileSpends)
                    if (pendingHits.any!(h => h.spell is m.spell))
                        waiting ~= m;
                    else
                        spendChargedMods(m.spell, m.hadAtStart, m.triggered);
                missileSpends = waiting;
            }
            // A missile's last effect on a target landed: what lands with it (Frostbite's freeze after Frostbolt's
            // damage, not before it).
            foreach (k, hit; local)
            {
                bool last = !missileOnTheWay(hit.spell, hit.target);
                foreach (other; local[k + 1 .. $])
                    last &= !(other.spell is hit.spell && other.target == hit.target);
                if (last)
                    me.classRules.targetTriggers(hit.spell, [hit.target]);
            }
            if (due.length)
                me.flushPlayerChanges();
        }
        const channelElapsed = cast(int) elapsed.total!"msecs";
        if (channelSpell !is null && followingNamedCreature)
            followNamedChannelTarget(channelElapsed);
        if (channelSpell !is null)
            payChannelCost(channelElapsed);
        if (channelSpell !is null && (channelTimer -= channelElapsed) <= 0)
            endChannel(false);
        if (!generic.active)
            return;
        generic.timer -= cast(int) elapsed.total!"msecs";
        if (generic.timer > 0)
            return;
        auto c = generic;
        generic.active = false;
        if (!me.pets.checkpointSummons(true))
        {
            generic = c;
            generic.timer = 1000;
            return;
        }
        go(c);
    }

    /// Whether an effect of `spell` is still flying at `target` (`pendingHits`).
    package(dmangos.world) bool missileOnTheWay(const(SpellInfo)* spell, ulong target)
    {
        foreach (ref hit; pendingHits)
            if (hit.spell is spell && hit.target == target)
                return true;
        return false;
    }

    private uint pushbacks; // of the cast or channel under way: each pushes back less (1000 ms, 800, ..., 200)

    /**
     * Hurt while casting (CMaNGOS's `Unit::InterruptOrDelaySpell`): a cast that damage cancels stops, one with
     * pushback goes back by 1000, 800, 600, 400 and then 200 milliseconds a blow, never past its whole time
     * (`SMSG_SPELL_DELAYED`); a channel that damage shortens is shortened by as much, its auras too
     * (`MSG_CHANNEL_UPDATE`), one that damage breaks breaks. Damage over time pushes nothing back; talents and
     * `RESIST_PUSHBACK` give a chance to lose nothing (Concentration Aura).
     */
    package(dmangos.world) void damagedWhileCasting(bool periodic, bool bySelf)
    {
        import std.random : uniform;

        enum uint interruptPushback = 0x02, interruptDamageCancels = 0x10; // SPELL_INTERRUPT_FLAG_*
        enum uint channelDamage = 0x02, channelDamageDuration = 0x4000;   // AURA_INTERRUPT_FLAG_* of a channel
        bool resisted(const(SpellInfo)* spell)
        {
            const chance = spellMod(SpellModOp.notLoseCastingTime, spell, 100) - 100
                + me.player.auras.total(AuraType.resistPushback);
            return chance > 0 && uniform(0, 100, me.map.random) < chance;
        }
        int nextDelay()
        {
            return pushbacks < 5 ? 1000 - 200 * pushbacks++ : 200;
        }
        if (!periodic && generic.active && generic.timer > 0)
        {
            const spell = generic.spell;
            if (spell.casting.interruptFlags & interruptDamageCancels)
                interruptCast(SpellCastResult.interrupted);
            else if ((spell.casting.interruptFlags & interruptPushback) && !resisted(spell))
            {
                int delay = nextDelay();
                if (generic.timer + delay > generic.castTime)
                    delay = generic.castTime - generic.timer;
                generic.timer += delay;
                if (delay)
                    me.pets.checkpointSummons();
                me.deliver(imported!"dmangos.protocol.spell".spellDelayed(me.player.guid, cast(uint) delay));
            }
        }
        if (channelSpell is null)
            return;
        const flags = channelSpell.casting.channelInterruptFlags;
        if (!periodic && (flags & channelDamageDuration))
        {
            if (bySelf || resisted(channelSpell))
                return;
            int delay = nextDelay();
            if (channelTimer < delay)
                delay = channelTimer;
            channelTimer -= delay;
            shortenChannelAuras(delay);
            if (activeRecoveryChannelAura() !is null)
                me.pets.checkpointSummons();
            me.deliver(imported!"dmangos.protocol.spell".channelUpdate(me.player.guid, cast(uint) channelTimer));
        }
        else if (flags & channelDamage)
            endChannel(true);
    }

    /// The channel's auras on its target (and on the player) last `delay` milliseconds less, as it does.
    private void shortenChannelAuras(int delay)
    {
        const spell = channelSpell;
        if (auto copy = remoteChannelTarget(spell, channelTarget))
            return updateReplicaChannel(spell, copy, max(1, channelTimer), namedChannelSequence);
        if (auto creature = cast(Creature) me.map.findObject(channelTarget))
        {
            if (auto aura = creature.auras.find(spell.id, me.player.guid))
                if (aura.duration > 0 && (!namedChannelSequence || aura.channelToken == namedChannelSequence))
                    aura.duration = aura.duration > delay ? aura.duration - delay : 1;
        }
        else if (auto other = channelTarget == me.player.guid ? me : me.melee.playerOnMap(channelTarget))
            if (other.player !is null)
                    if (auto aura = other.player.auras.find(spell.id, me.player.guid))
                    if (aura.duration > 0)
                    {
                        aura.duration = aura.duration > delay ? aura.duration - delay : 1;
                        other.auras.sendDuration(aura);
                    }
    }

    /// The cast in progress stops; the player and everyone around are told.
    package(dmangos.world) void interruptCast(SpellCastResult reason)
    {
        if (!generic.active)
            return;
        const id = generic.spell.id;
        generic.active = false;
        me.pets.checkpointSummons(true);
        foreach (packet; spellFailurePackets(me.player.guid, id, reason))
            me.map.sendToWatchers(me, packet, true);
        deliverCastResult(id, reason);
    }

    /**
     * A channelled spell (`SPELL_ATTR_EX_IS_CHANNELED`, `_IS_SELF_CHANNELED`)
     * goes on for its duration: `MSG_CHANNEL_START`, and the caster's channel fields for everyone.
     */
    package(dmangos.world) void startChannel(const(SpellInfo)* spell, ulong target)
    {
        import dmangos.world.spells.casting : duration;

        const ms = modDuration(spell, duration(*spell, env.clientData, me.player.data.level));
        if (ms <= 0)
            return;
        if (channelSpell !is null)
            endChannel(true);
        channelSpell = spell;
        channelCreditPeer = 0;
        followingNamedCreature = remoteSpells.namedCreatureChannel(spell) != noEffect;
        namedChannelSequence = followingNamedCreature ? ids.nextGameplaySequence() : 0;
        namedChannelConfirmed = false;
        namedChannelPeer = 0;
        missingNamedChannelTarget = 0;
        // Eyes of the Beast also applies an aura to the hunter. The channel follows the pet it controls.
        if (spell.id == imported!"dmangos.world.creatures.pethandlers".spellEyesOfTheBeast && me.pets.charmed !is null && me.pets.charmed is me.pets.ownPet)
            target = me.pets.charmed.guid;
        channelTarget = channelObject ? channelObject : target ? target : me.player.guid;
        channelObject = 0;
        channelTimer = ms;
        channelCostTimer = 1000;
        me.rituals.ritualChannelOwner = me.rituals.currentRitualOwner();
        if ((bobber && bobber == channelTarget) || (persistentAreas.length && spell.hasEffect(SpellEffect.persistentAreaAura))
            || activeRecoveryChannelAura() !is null || me.rituals.ritualChannelOwner)
            me.pets.checkpointSummons(true);
        showChannelStart();
        // Mind Vision (`SPELL_AURA_BIND_SIGHT`): the player sees through the channel's target while it lasts.
        import dmangos.world.spells.ids : AuraType;

        foreach (j; 0 .. 3)
            if (spell.effect[j] == SpellEffect.applyAura && spell.casting.applyAuraName[j] == AuraType.bindSight
                    && channelTarget != me.player.guid)
                seeFrom(channelTarget);
        if (cameraChannel())
            me.pets.checkpointSummons(true);
    }

    private void showChannelStart()
    {
        me.deliver(imported!"dmangos.protocol.spell".channelStart(me.player.guid, channelSpell.id, cast(uint) channelTimer));
        me.player.values.set!UNIT_CHANNEL_SPELL(channelSpell.id);
        me.player.values.set!UNIT_FIELD_CHANNEL_OBJECT(channelTarget);
        me.flushPlayerChanges();
    }

    private int channelCostTimer; // ms to the channel's next second's cost

    /**
     * What this player channels (or last channelled) `spell` at; 0 if it is not that channel's. A channel's last
     * tick comes as it ends (Arcane Missiles' third missile): its target is still known.
     */
    package(dmangos.world) ulong channelledAt(const(SpellInfo)* spell)
    {
        return spell !is null && (channelSpell is spell || lastChannelSpell is spell) ? channelTarget : 0;
    }

    package bool channelActiveAt(const(SpellInfo)* spell, ulong target)
    {
        return channelSpell is spell && channelTarget == target;
    }

    package void remoteChannelAccepted(const(SpellInfo)* spell, ulong target, ushort peer)
    {
        if (channelActiveAt(spell, target) && namedChannelPeer == peer)
        {
            channelCreditPeer = peer;
            namedChannelConfirmed = true;
        }
    }

    package bool namedChannelActiveAt(const(SpellInfo)* spell, ulong target, ulong sequence)
    {
        return sequence && sequence == namedChannelSequence && channelActiveAt(spell, target);
    }

    private ushort channelCreditPeer;
    private ulong namedChannelSequence;
    private bool followingNamedCreature;
    private bool namedChannelConfirmed;
    private ushort namedChannelPeer;
    private int missingNamedChannelTarget;
    private const(SpellInfo)* lastChannelSpell; // the channel that ended last (`channelledAt`)

    private void followNamedChannelTarget(int diff)
    {
        import dmangos.world.spells.scripttargets : namedCreatureRange;

        auto target = me.map.unit(channelTarget);
        if (!target)
            if (auto copy = remoteChannelTarget(channelSpell, channelTarget))
                target = UnitRef.observed(copy, me.map);
        if (!target)
        {
            // Region handoffs briefly remove a replica before replacing it with the new owner's.
            if ((missingNamedChannelTarget += diff) >= 1000)
                endChannel(true);
            return;
        }
        missingNamedChannelTarget = 0;
        const at = target.position, from = me.player.position;
        const reach = namedCreatureRange(*channelSpell, env.clientData) + me.player.fighter.combatReach
            + target.fighter.combatReach;
        if (!target.alive || at.distanceSq(from) > reach * reach
            || !me.map.inLineOfSight(from, at))
            return endChannel(true);
        const ushort peer = target.replica is null ? 0 : target.replica.owner;
        if (peer == namedChannelPeer)
            return;
        namedChannelPeer = peer;
        channelCreditPeer = 0;
        namedChannelConfirmed = false;
        if (target.replica !is null)
            updateReplicaChannel(channelSpell, target.replica, channelTimer, namedChannelSequence);
        else if (target.creature !is null)
            if (auto aura = target.creature.auras.find(channelSpell.id, me.player.guid))
                namedChannelConfirmed = aura.channelToken == namedChannelSequence;
    }

    /**
     * A channel's cost each second (`ManaPerSecond`: Health Funnel's health), the caster's; one that costs health
     * the caster has no more of ends (CMaNGOS's `SpellAuraHolder::UpdateHolder`).
     */
    private void payChannelCost(int ms)
    {
        const spell = channelSpell;
        const perSecond = cast(int)(spell.casting.manaPerSecond + spell.casting.manaPerSecondPerLevel * me.player.data.level);
        if (perSecond <= 0)
            return;
        for (channelCostTimer -= ms; channelCostTimer <= 0; channelCostTimer += 1000)
        {
            if (spell.casting.powerType == powerHealth)
            {
                const health = me.player.values.get!UNIT_FIELD_HEALTH;
                if (health <= perSecond)
                {
                    endChannel(true);
                    break;
                }
                me.player.values.set!UNIT_FIELD_HEALTH(health - perSecond);
            }
            else if (knownPower(spell.casting.powerType))
                me.player.modifyPower(cast(Power) spell.casting.powerType, -perSecond);
        }
        me.flushPlayerChanges();
    }

    /// Far Sight's spot (`SPELL_EFFECT_ADD_FARSIGHT`): a dynamic object at the spell's destination, seen from
    /// until the channel ends (it is the channel's object).
    package void makeFarSightSpot(const(SpellInfo)* spell, size_t i, const ref SpellTargets targets)
    {
        import dmangos.world.objects.dynobject : DynamicObject;
        import dmangos.world.spells.casting : radius;

        Position at = me.player.position;
        if (targets.mask & TargetFlags.destLocation)
            at = Position(targets.dest[0], targets.dest[1], targets.dest[2], at.orientation);
        removeFarSightSpot();
        auto spot = new DynamicObject(ids.nextTemporaryCounter(), me.player.guid, spell.id, i,
            radius(*spell, i, env.clientData), at);
        me.map.addObject(spot);
        farSightSpot = spot.guid;
        channelObject = spot.guid;
        seeFrom(spot.guid);
    }

    /**
     * The player sees from `eye` (an object or unit on its map: `Map.eyeOf`), or from where it stands again (0):
     * `PLAYER_FARSIGHT`, which the client moves its camera to, and the map's sight worked out from there.
     */
    package(dmangos.world) void seeFrom(ulong eye)
    {
        import dmangos.world.objects.updatefields : PLAYER_FARSIGHT;

        if (me.player.values.get!PLAYER_FARSIGHT == eye)
            return;
        me.player.values.set!PLAYER_FARSIGHT(eye);
        if (me.map !is null)
            me.map.refreshVisibility(me); // the eye's surroundings (and the spot itself) before the camera moves
        me.flushPlayerChanges();
    }

    private void removeFarSightSpot()
    {
        if (farSightSpot && me.map !is null)
            me.map.removeObject(farSightSpot);
        farSightSpot = 0;
    }

    /**
     * The channel ends, at its time or cut short (`cancelled`: moving,
     * `CMSG_CANCEL_CHANNELLING`, another cast), when its auras on the target go with it.
     */
    package(dmangos.world) void endChannel(bool cancelled)
    {
        if (channelSpell is null)
            return;
        const spell = channelSpell;
        const checkpointedChannel = activeRecoveryChannelAura() !is null || me.rituals.ritualChannelOwner || cameraChannel();
        channelSpell = null;
        me.rituals.ritualChannelOwner = 0;
        if (checkpointedChannel)
            me.pets.checkpointSummons(true);
        const canCredit = !followingNamedCreature || namedChannelConfirmed;
        followingNamedCreature = false;
        namedChannelConfirmed = false;
        const creditPeer = channelCreditPeer;
        channelCreditPeer = 0;
        const channelToken = namedChannelSequence;
        namedChannelSequence = 0;
        lastChannelSpell = cancelled ? null : spell;
        // At its end, a creature it charms is let go (a charmed creature's own time does not run: Mind Control's);
        // its other auras end as their time does (the last tick of Arcane Missiles, of Drain Life, with them).
        if (!cancelled)
            if (auto creature = cast(Creature) me.map.findObject(channelTarget))
                if (creature is me.pets.charmed)
                    if (auto aura = creature.auras.find(spell.id))
                        if (aura.caster == me.player.guid)
                        {
                            creature.loseAura(aura, me.map);
                            me.map.flushCreature(creature);
                        }
        if (cancelled)
        {
            if (auto copy = remoteChannelTarget(spell, channelTarget))
                updateReplicaChannel(spell, copy, 0, channelToken);
            if (auto creature = cast(Creature) me.map.findObject(channelTarget))
            {
                if (auto aura = creature.auras.find(spell.id, me.player.guid))
                    if (!channelToken || aura.channelToken == channelToken)
                    {
                        creature.loseAura(aura, me.map);
                        me.map.flushCreature(creature);
                    }
            }
            else if (channelTarget == me.player.guid)
            {
                if (auto aura = me.player.auras.find(spell.id))
                    me.auras.removeAura(aura);
            }
            else if (auto other = me.map.unit(channelTarget))
                other.auraRemovedBy(spell.id);
            // Its effects on the caster (Arcane Missiles' trigger, Mind Control's) go with it.
            if (channelTarget != me.player.guid)
                if (auto aura = me.player.auras.find(spell.id))
                    if (aura.caster == me.player.guid)
                        me.auras.removeAura(aura);
            foreach (packet; spellFailurePackets(me.player.guid, spell.id, SpellCastResult.interrupted))
                me.map.sendToWatchers(me, packet, true);
        }
        if (bobber && !bobberLooted)
            removeBobber();
        me.rituals.closeRitualPortal(); // a ritual's portal goes with its caster's channel
        // Tame Beast's twenty seconds are up: the beast is tamed.
        if (!cancelled && spell.id == imported!"dmangos.world.creatures.pethandlers".spellTameBeast)
            me.pets.tameBeastChannelDone(channelTarget);
        if (!cancelled && channelTarget && canCredit)
            me.quests.rewardPlayerAndGroupAtCast(channelTarget, spell.id, creditPeer); // a channel at a quest's creature or object
        // A channel cancelled: its spots go with it.
        if (cancelled && persistentAreas.length)
        {
            import dmangos.world.spells.caster : Caster;
            import dmangos.world.spells.persistentareas : endPersistentAreas;

            auto caster = Caster.of(me);
            const count = persistentAreas.length;
            endPersistentAreas(caster, persistentAreas, spell);
            if (count != persistentAreas.length)
                me.pets.checkpointSummons(true);
        }
        // Far Sight, Eagle Eye, Mind Vision: the camera comes back, the spot goes.
        seeFrom(0);
        removeFarSightSpot();
        me.deliver(imported!"dmangos.protocol.spell".channelUpdate(me.player.guid, 0));
        me.player.values.set!UNIT_CHANNEL_SPELL(0u);
        me.player.values.set!UNIT_FIELD_CHANNEL_OBJECT(0UL);
        me.flushPlayerChanges();
        if (!cancelled && channelToken)
            remoteSpells.completeNamedChannel(me.map, me.map.unit(me.player.guid), channelTarget, spell, channelToken);
    }

    /// The client stops channelling.
    @Handles(Opcode.CMSG_CANCEL_CHANNELLING, WorldState.inWorld)
    void handleCancelChanneling(const ClientSpellId request)
    {
        if (channelSpell !is null && channelSpell.id == request.id)
            endChannel(true);
    }

    /**
     * A fishing bobber cast: between the spell's least and greatest range in
     * front of the angler, a little to either side, on the water there (or the cast fails: not
     * fishable). The fish bites 3, 7, 13 or 17 seconds before the channel would end, and the bobber
     * waits 5 seconds more for the angler.
     */
    /// Whether `t` is a fishing bobber's template.
    package(dmangos.world) static bool isFishingBobber(const(imported!"dmangos.world.objects.gameobject".GameObjectTemplate)* t)
    {
        return t !is null && t.type == imported!"dmangos.world.objects.gameobject".GameObjectType.fishingNode;
    }

    /**
     * `SPELL_EFFECT_TRANS_DOOR` of an object that is no bobber nor ritual (CMaNGOS's `EffectTransmitted`): a mage's
     * portal, a Lightwell, at the spot thrown at, else its radius ahead, else somewhere in its range ahead; the
     * caster's, of its level, for the spell's duration.
     */
    package void transmitObject(const(SpellInfo)* spell, size_t i, const ref SpellTargets targets)
    {
        import std.math : cos, sin;
        import std.random : uniform01;
        import dmangos.world.spells.casting : duration, radius, range;

        const entry = cast(uint) spell.miscValue[i];
        if (entry !in env.worldData.gameObjectTemplates)
            return;
        auto at = me.player.position;
        if (targets.mask & TargetFlags.destLocation)
            at = Position(targets.dest[0], targets.dest[1], targets.dest[2], at.orientation);
        else
        {
            const r = range(*spell, env.clientData);
            const distance = spell.casting.radiusIndex[i] && spell.casting.speed == 0 ? radius(*spell, i, env.clientData)
                : uniform01(me.map.random) * (r[1] - r[0]) + r[0];
            at.x += distance * cos(at.orientation);
            at.y += distance * sin(at.orientation);
        }
        const ms = modDuration(spell, duration(*spell, env.clientData, me.player.data.level));
        auto go = context.summonWildGameObject(me.map, entry, at, ms > 0 ? cast(uint)(ms / 1000) : 0);
        if (go is null)
            return;
        go.owner = me.player.guid;
        go.values.set!OBJECT_FIELD_CREATED_BY(me.player.guid);
        go.values.set!GAMEOBJECT_LEVEL(me.player.data.level);
        me.map.flushGameObject(go);
    }

    package void castBobber(const(SpellInfo)* spell, size_t i)
    {
        import std.math : cos, sin;
        import std.random : uniform, uniform01;
        import dmangos.world.objects.gameobject : GameObject, GameObjectSpawn, GameObjectType;
        import dmangos.world.objects : HighGuid, makeGuid;
        import dmangos.world.spells.casting : duration, range;

        const entry = cast(uint) spell.miscValue[i];
        const t = entry in env.worldData.gameObjectTemplates;
        if (t is null || t.type != GameObjectType.fishingNode)
            return;
        auto r = range(*spell, env.clientData);
        r[1] = spellMod(SpellModOp.range, spell, r[1]);
        const distance = uniform01(me.map.random) * (r[1] - r[0]) + r[0];
        const maxAngle = (r[1] - r[0]) / (r[1] + 0.5f);
        const at = me.player.position;
        const angle = at.orientation + maxAngle * (uniform01(me.map.random) - 0.5f);
        const x = at.x + (distance + 0.5f) * cos(angle), y = at.y + (distance + 0.5f) * sin(angle);
        float level;
        if (!me.map.waterAt(x, y, at.z + 1, level))
        {
            deliverCastResult(spell.id, SpellCastResult.notFishable);
            channelFailed = true;
            return;
        }
        if (bobber)
            removeBobber();
        GameObjectSpawn spawn = {guid: ids.nextTemporaryCounter(), entry: entry, map: me.map.id, x: x, y: y, z: level,
            orientation: at.orientation, respawnSeconds: -1};
        auto go = new GameObject(spawn, t);
        go.owner = me.player.guid;
        go.instanceId = me.map.instanceId;
        go.values.set!OBJECT_FIELD_CREATED_BY(me.player.guid);
        go.values.set!GAMEOBJECT_LEVEL(me.player.data.level);
        me.map.addObject(go);
        bobber = go.guid;
        channelObject = go.guid;
        bobberAge = 0;
        bobberLooted = false;
        static immutable int[4] lastSeconds = [3, 7, 13, 17];
        const ms = modDuration(spell, duration(*spell, env.clientData, me.player.data.level));
        bobberBite = ms - lastSeconds[uniform(0, 4, me.map.random)] * 1000;
        bobberGone = bobberBite + 5000;
    }

    /// The bobber's time: the fish bites (the bobber splashes); later, it got away (`SMSG_FISH_NOT_HOOKED`).
    void updateBobber(int diff)
    {
        import dmangos.world.objects.gameobject : GameObject;

        auto go = cast(GameObject) me.map.findObject(bobber);
        if (go is null)
            return cast(void)(bobber = 0);
        const before = bobberAge;
        bobberAge += diff;
        if (before < bobberBite && bobberAge >= bobberBite)
        {
            bobberSplash(go);
        }
        if (!bobberLooted && bobberAge >= bobberGone)
        {
            me.deliver(imported!"dmangos.protocol.gameobject".fishNotHooked());
            endChannel(false);
        }
    }

    private void bobberSplash(GameObject go)
    {
        import dmangos.protocol.gameobject : gameObjectAnimation;

        go.values.set!GAMEOBJECT_STATE(0u); // GO_STATE_ACTIVE
        me.map.flushGameObject(go);
        me.map.sendToObservers(go.guid, gameObjectAnimation(go.guid, 0));
    }

    /// A persistent area aura's spot (`dmangos.world.spells.persistentareas.makePersistentArea`).
    package void makePersistentArea(const(SpellInfo)* spell, size_t i, const ref SpellTargets targets, int value)
    {
        import dmangos.world.spells.caster : Caster;
        static import dmangos.world.spells.persistentareas;

        auto caster = Caster.of(me);
        const count = persistentAreas.length;
        dmangos.world.spells.persistentareas.makePersistentArea(caster, persistentAreas, spell, i, targets, value);
        if (count != persistentAreas.length)
            me.pets.checkpointSummons(true);
    }



    /// The spots' ticks and ends (`dmangos.world.spells.persistentareas.updatePersistentAreas`).
    void updatePersistentAreas(int diff)
    {
        import dmangos.world.spells.caster : Caster;
        static import dmangos.world.spells.persistentareas;

        auto caster = Caster.of(me);
        const count = persistentAreas.length;
        dmangos.world.spells.persistentareas.updatePersistentAreas(caster, persistentAreas, diff);
        if (count != persistentAreas.length)
            me.pets.checkpointSummons(true);
    }


    /// A missile's flight time, in milliseconds: to `target` at the spell's speed (yards a second); 0: at once.
    int flightTime(const(SpellInfo)* spell, ulong target)
    {
        if (spell.casting.speed <= 0 || spell.isChannelled || target == me.player.guid)
            return 0;
        Position to;
        if (auto creature = cast(Creature) me.map.findObject(target))
            to = creature.position;
        else if (auto who = me.map.find(target))
            to = who.character.position;
        else
            return 0;
        return flightTimeTo(spell, to);
    }

    private int flightTimeTo(const(SpellInfo)* spell, Position to)
    {
        import std.math : sqrt;

        if (spell.casting.speed <= 0)
            return 0;
        const at = me.player.position;
        const distance = sqrt(to.distanceSq(at));
        return cast(int)(distance / spell.casting.speed * 1000);
    }

    /// The bobber goes.
    void removeBobber(bool departing = false)
    {
        const removed = bobber;
        if (!removed)
            return;
        me.map.removeObject(removed);
        bobber = 0;
        bobberLooted = false;
        if (!departing)
            me.pets.checkpointSummons(true, removed);
    }

    /**
     * The angler uses its own bobber: before the bite nothing is hooked; in the bite's
     * 5 seconds the catch depends on the fishing skill against the area's (or zone's)
     * `skill_fishing_base_level` (5% at that skill, more above it; a pole's and a lure's bonus count), and a
     * catch may raise the skill (`professions.fishingSkillUpChance`; a fish that got away gives none, docs/FORMULAS.md
     * "Fishing"); a catch is looted from `fishing_loot_template`, else the fish escaped.
     */
    package(dmangos.world) void useBobber(GameObject go)
    {
        import std.random : uniform;
        import dmangos.world.character.professions : fishingSkillUpChance;

        enum uint skillFishing = 356;
        if (go.owner != me.player.guid || go.guid != bobber || bobberLooted)
            return;
        if (bobberAge < bobberBite)
        {
            me.deliver(imported!"dmangos.protocol.gameobject".fishNotHooked());
            return endChannel(false);
        }
        if (!me.pets.checkpointSummons(true, go.guid))
            return;
        bool allowsCatch(ulong guid, const LootItem item)
        {
            return (!item.quest || me.quests.hasForItem(item.itemId)) && (item.condition == 0 || me.npcs.conditionMet(item.condition));
        }
        const area = me.player.area, zone = me.player.data.zone;
        int zoneSkill = env.worldData.fishingBaseSkill.get(area, 0);
        if (!zoneSkill)
            zoneSkill = env.worldData.fishingBaseSkill.get(zone, 0);
        const skill = cast(int) me.player.skillWithBonus(skillFishing);
        const chance = skill - zoneSkill + 5;
        const success = skill >= zoneSkill && chance >= uniform!"[]"(1, 100, me.map.random);
        if (success)
            me.objects.updateSkillPro(skillFishing, fishingSkillUpChance(me.player.skillValue(skillFishing)[0]), 1);
        else
        {
            // Junk, if the server gives it (`fishing_loot_template` entry 0); else the fish escaped.
            auto junk = env.settings.skillFailLootFishing && env.worldData.loot.fishing !is null
                ? env.worldData.loot.fishing[0] : null;
            if (junk is null)
            {
                me.deliver(imported!"dmangos.protocol.gameobject".fishEscaped());
                return endChannel(false);
            }
            auto loot = me.objects.makeLoot(go);
            loot.fill(junk, env.worldData.loot, env.worldData.items, me.map.random, (uint c) => me.npcs.conditionMet(c),
                &allowsCatch);
            loot.lootedForAll = () { removeBobber(); };
            go.loot = loot;
            bobberLooted = true;
            endChannel(false);
            loot.showContentTo(me);
            return;
        }
        // A school of fish within 20 yards of the bobber gives the catch, from
        // its own loot; it is fished out after a few catches (its least to greatest, chosen once).
        GameObject hole;
        float nearest = 20.0f * 20.0f;
        foreach (o; me.map.objectsNear(go.position, 20))
            if (auto h = cast(GameObject) o)
                if (h.type == GameObjectType.fishingHole)
                {
                    const p = h.position, b = go.position;
                    const d = p.distanceSq(b);
                    if (d <= nearest)
                    {
                        nearest = d;
                        hole = h;
                    }
                }
        if (hole !is null)
        {
            if (hole.holeMaxCatches == 0)
            {
                const least = hole.template_.fishingHole.minOpens, most = hole.template_.fishingHole.maxOpens;
                hole.holeMaxCatches = most > least ? uniform!"[]"(least, most, me.map.random) : (least > 0 ? least : 1);
            }
            auto fromHole = me.objects.makeLoot(hole);
            fromHole.lootedForAll = () {
                hole.loot = null;
                if (++hole.holeCatches >= hole.holeMaxCatches)
                    me.map.gameObjectUsedUp(hole);
                removeBobber();
            };
            hole.loot = fromHole;
            bobberLooted = true;
            endChannel(false);
            fromHole.showContentTo(me);
            return;
        }
        auto template_ = env.worldData.loot.fishing is null ? null : env.worldData.loot.fishing[area];
        if (template_ is null && env.worldData.loot.fishing !is null)
            template_ = env.worldData.loot.fishing[zone];
        auto loot = me.objects.makeLoot(go);
        if (template_ !is null)
        {
            bool meets(uint condition)
            {
                return me.npcs.conditionMet(condition);
            }

            loot.fill(template_, env.worldData.loot, env.worldData.items, me.map.random, &meets, &allowsCatch);
        }
        loot.lootedForAll = () { removeBobber(); };
        go.loot = loot;
        bobberLooted = true;
        endChannel(false);
        loot.showContentTo(me);
    }

    /// Moving interrupts a cast that moving interrupts (`SPELL_INTERRUPT_FLAG_MOVEMENT`).
    void spellsOnMovement(uint movementFlags)
    {
        enum uint moving = MovementFlags.forward | MovementFlags.backward | MovementFlags.strafeLeft
            | MovementFlags.strafeRight | MovementFlags.jumping | MovementFlags.fallingFar;
        // A channel ends when the player moves (or turns), if its `ChannelInterruptFlags` say so.
        enum uint channelMove = 0x08, channelTurn = 0x10; // AURA_INTERRUPT_FLAG_MOVE, _TURNING
        if (channelSpell !is null)
        {
            const flags = channelSpell.casting.channelInterruptFlags;
            if (((movementFlags & moving) && (flags & channelMove))
                || ((movementFlags & (MovementFlags.turnLeft | MovementFlags.turnRight)) && (flags & channelTurn)))
                endChannel(true);
        }
        if (generic.active && (movementFlags & moving) && (generic.spell.casting.interruptFlags & interruptMovement))
            interruptCast(SpellCastResult.interrupted);
        enum uint turning = MovementFlags.turnLeft | MovementFlags.turnRight;
        if (movementFlags & moving)
            me.auras.interrupt(AuraInterrupt.moving);
        else if (movementFlags & turning)
            me.auras.interrupt(AuraInterrupt.turning);
    }

    /// Death, logging out, a far teleport: casts end.
    package(dmangos.world) void spellsOnLeave(bool leavingMap = true)
    {
        me.auras.areaOnLeave();
        if (generic.active)
            interruptCast(SpellCastResult.interrupted);
        endChannel(true);
        endGroundCasts();
        me.effects.removeTraps();
        if (leavingMap && (remoteSpells.discardReplicaImpacts(me.player.guid) || pendingHits.length))
        {
            pendingHits = null;
            missileSpends = null;
            me.pets.checkpointSummons(true);
        }
        nextSwing.active = false;
    }

    /// Ground casts end when the caster leaves this map or logs out.
    private void endGroundCasts()
    {
        if (channelSpell !is null && channelSpell.hasEffect(SpellEffect.persistentAreaAura))
            endChannel(true);
        if (persistentAreas.length)
        {
            import dmangos.world.spells.caster : Caster;
            import dmangos.world.spells.persistentareas : endPersistentAreas;

            auto caster = Caster.of(me);
            endPersistentAreas(caster, persistentAreas);
            me.pets.checkpointSummons(true);
        }
    }

    private static struct CameraHandoff
    {
        ulong guid;
        Position at;
        bool owned;
    }

    package(dmangos.world) bool cameraChannel()
    {
        import std.algorithm.searching : canFind;

        return channelSpell !is null && channelTarget && me.player.values.get!PLAYER_FARSIGHT == channelTarget
            && (farSightSpot == channelTarget || channelSpell.hasEffect(SpellEffect.bindSight)
                || channelSpell.casting.applyAuraName[].canFind(AuraType.bindSight));
    }

    package(dmangos.world) CameraHandoff takeCameraHandoff()
    {
        const camera = cameraHandoffState();
        if (camera.owned)
            removeFarSightSpot();
        return camera;
    }

    private CameraHandoff cameraHandoffState()
    {
        if (!cameraChannel())
            return CameraHandoff.init;
        bool watching;
        const at = me.map.eyeOf(me, watching);
        return watching ? CameraHandoff(channelTarget, at, farSightSpot != 0) : CameraHandoff.init;
    }

    package(dmangos.world) void restoreCameraHandoff(ref ByteReader reader)
    {
        import dmangos.serialization : deserialize;
        import dmangos.world.objects.dynobject : DynamicObject;
        import dmangos.world.objects : counterOf, highGuidOf, HighGuid, temporaryCounterStart;
        import dmangos.world.spells.casting : radius;

        const camera = deserialize!CameraHandoff(reader);
        const at = camera.at;
        if (!camera.guid || channelSpell is null || camera.guid != channelTarget
            || !env.clientData.isValidMapCoord(me.map.id, at.x, at.y, at.z, at.orientation))
            return;
        if (camera.owned)
        {
            const counter = counterOf(camera.guid);
            if (highGuidOf(camera.guid) != HighGuid.dynamicObject || counter < temporaryCounterStart)
                return;
            foreach (effect, command; channelSpell.effect)
                if (command == SpellEffect.addFarsight)
                {
                    auto spot = new DynamicObject(counter, me.player.guid, channelSpell.id, effect,
                        radius(*channelSpell, effect, env.clientData), at);
                    me.map.addObject(spot);
                    farSightSpot = spot.guid;
                    seeFrom(spot.guid);
                    return;
                }
            return;
        }
        me.map.retainEye(me.player.guid, camera.guid, at);
        seeFrom(camera.guid);
    }

    package(dmangos.world) bool carriesChannelOnHandoff()
    {
        import dmangos.world.objects : highGuidOf, HighGuid;
        import std.algorithm.comparison : among;
        import std.algorithm.searching : any;

        if (channelSpell is null || channelSpell.casting.applyAuraName[].any!(a =>
            a.among(AuraType.modCharm, AuraType.modPossess, AuraType.modPossessPet)))
            return false;
        if (followingNamedCreature || me.rituals.carriesRitualChannel() || cameraChannel())
            return true;
        if (channelSpell.hasEffect(SpellEffect.persistentAreaAura))
            return persistentAreas.length != 0;
        if (bobber && channelTarget == bobber && !bobberLooted)
            if (auto go = me.map.gameObjectAt(bobber))
                return go.owner == me.player.guid;
        if (me.player.values.get!PLAYER_FARSIGHT || channelSpell.hasEffect(SpellEffect.bindSight)
            || !highGuidOf(channelTarget).among(HighGuid.player, HighGuid.unit, HighGuid.pet))
            return false;
        return !channelSpell.casting.applyAuraName[].any!(a => a == AuraType.bindSight);
    }

    private const(ubyte)[] fishingHandoffState()
    {
        import dmangos.serialization : serialize;

        auto go = me.map.gameObjectAt(bobber);
        if (go is null || go.owner != me.player.guid || bobberLooted || channelSpell is null || channelTarget != bobber)
            return null;
        ByteWriter state;
        serialize(state, go.spawn);
        state.put(bobberAge);
        state.put(bobberBite);
        state.put(bobberGone);
        go.saveState(state, fleet.transportNow());
        return state.data;
    }

    package(dmangos.world) const(ubyte)[] takeFishingHandoff()
    {
        const state = fishingHandoffState();
        if (state.length)
            removeBobber(true); // the destination sends the original bobber's create block
        return state;
    }

    package(dmangos.world) void restoreFishingHandoff(ref ByteReader reader)
    {
        auto state = ByteReader(reader.readBytes(reader.read!uint));
        if (channelSpell !is null)
            restoreFishingState(state, channelTarget);
    }

    package(dmangos.world) const(ubyte)[] fishingRecoveryState()
    {
        const fishing = fishingHandoffState();
        if (!fishing.length)
            return null;
        ByteWriter state;
        state.put(me.map.id);
        state.put(me.map.instanceId);
        state.put(fleet.transportNow());
        state.put(channelSpell.id);
        state.put(channelTarget);
        state.put(channelTimer);
        state.putBytes(fishing);
        return state.data;
    }

    package(dmangos.world) void restoreFishingRecovery(ref ByteReader state)
    {
        import std.algorithm.comparison : max;

        if (state.empty || state.read!uint != me.map.id || state.read!uint != me.map.instanceId)
            return;
        const elapsed = max(0, cast(int)(fleet.transportNow() - state.read!uint));
        const spell = env.spellInfo(state.read!uint);
        const target = state.read!ulong;
        const remaining = state.read!int - elapsed;
        if (spell is null || channelSpell !is null || remaining <= 0 || !restoreFishingState(state, target, elapsed))
            return;
        channelSpell = spell;
        channelTarget = target;
        channelTimer = remaining;
        channelCostTimer = 1000;
        showChannelStart();
    }

    private bool restoreFishingState(ref ByteReader state, ulong target, int elapsed = 0)
    {
        import dmangos.serialization : deserialize;
        import dmangos.world.objects.gameobject : GameObjectSpawn, GameObjectType;
        import dmangos.world.objects : temporaryCounterStart;

        if (state.empty)
            return false;
        const spawn = deserialize!GameObjectSpawn(state);
        const proto = spawn.entry in env.worldData.gameObjectTemplates;
        if (proto is null || proto.type != GameObjectType.fishingNode || spawn.guid < temporaryCounterStart
            || spawn.guid > 0xFF_FFFF || spawn.map != me.map.id
            || !env.clientData.isValidMapCoord(spawn.map, spawn.x, spawn.y, spawn.z, spawn.orientation))
            return false;
        auto go = new GameObject(spawn, proto);
        const age = state.read!int, bite = state.read!int, gone = state.read!int;
        if (go.guid != target || age + elapsed >= gone)
            return false;
        bobberAge = age + elapsed;
        bobberBite = bite;
        bobberGone = gone;
        bobber = go.guid;
        go.owner = me.player.guid;
        go.instanceId = me.map.instanceId;
        go.loadState(state, fleet.transportNow());
        me.map.addObject(go);
        if (age < bite && bobberAge >= bite)
            bobberSplash(go);
        return true;
    }

    package(dmangos.world) const(ubyte)[] groundRecoveryState()
    {
        import dmangos.world.spells.persistentareas : writeGroundAreas;
        import std.algorithm.searching : any;

        const channel = channelSpell !is null && persistentAreas.any!(area => area.spell is channelSpell);
        ByteWriter state;
        state.put(me.map.id);
        state.put(me.map.instanceId);
        state.put(fleet.transportNow());
        state.put(channel ? channelSpell.id : 0u);
        if (channel)
        {
            state.put(channelTarget);
            state.put(channelTimer);
            state.put(channelCostTimer);
        }
        writeGroundAreas(persistentAreas, state);
        return state.data;
    }

    package(dmangos.world) void restoreGroundRecovery(ref ByteReader state)
    {
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.spells.persistentareas : readGroundAreas;
        import std.algorithm.comparison : max;
        import std.algorithm.searching : any;

        if (state.empty || state.read!uint != me.map.id || state.read!uint != me.map.instanceId)
            return;
        const elapsed = max(0, cast(int)(fleet.transportNow() - state.read!uint));
        const id = state.read!uint;
        ulong target;
        int remaining, nextCost;
        if (id)
        {
            target = state.read!ulong;
            remaining = state.read!int - elapsed;
            nextCost = state.read!int;
        }
        auto caster = Caster.of(me);
        persistentAreas = readGroundAreas(caster, state, elapsed);
        if (remaining > 0 && channelSpell is null)
            if (const spell = env.spellInfo(id))
                if (persistentAreas.any!(area => area.spell is spell))
                {
                    channelSpell = spell;
                    channelTarget = target;
                    channelTimer = remaining;
                    channelCostTimer = elapsed < nextCost ? nextCost - elapsed : 1000 - (elapsed - nextCost) % 1000;
                    showChannelStart();
                }
    }

    package(dmangos.world) void writeChannelAndGroundHandoff(ref ByteWriter writer)
    {
        import dmangos.world.spells.persistentareas : detachGroundAreas, writeGroundAreas;

        const active = channelSpell !is null;
        if (!persistentAreas.length && !active)
        {
            writer.put(0u);
            return;
        }
        ByteWriter state;
        state.put(me.map.id);
        state.put(me.map.instanceId);
        state.put(active ? channelSpell.id : 0u);
        if (active)
        {
            state.put(channelTarget);
            state.put(channelTimer);
            state.put(channelCostTimer);
            state.put(pushbacks);
            state.put(namedChannelSequence);
            if (namedChannelSequence)
            {
                state.put(namedChannelPeer);
                state.put(namedChannelConfirmed);
                state.put(channelCreditPeer);
            }
        }
        writeGroundAreas(persistentAreas, state);
        state.put(me.rituals.ritualChannelOwner);
        detachGroundAreas(me.map, persistentAreas);
        writer.put(cast(uint) state.data.length);
        writer.putBytes(state.data);
    }

    package(dmangos.world) void readChannelAndGroundHandoff(ref ByteReader reader)
    {
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.spells.persistentareas : readGroundAreas;

        auto state = ByteReader(reader.readBytes(reader.read!uint));
        if (state.empty || state.read!uint != me.map.id || state.read!uint != me.map.instanceId)
            return;
        if (const id = state.read!uint)
        {
            channelSpell = env.spellInfo(id);
            channelTarget = state.read!ulong;
            channelTimer = state.read!int;
            channelCostTimer = state.read!int;
            pushbacks = state.read!uint;
            namedChannelSequence = state.read!ulong;
            followingNamedCreature = namedChannelSequence != 0;
            if (followingNamedCreature)
            {
                namedChannelPeer = state.read!ushort;
                namedChannelConfirmed = state.read!bool;
                channelCreditPeer = state.read!ushort;
            }
        }
        auto caster = Caster.of(me);
        persistentAreas = readGroundAreas(caster, state);
        if (!state.empty)
            me.rituals.ritualChannelOwner = state.read!ulong;
        if (channelSpell !is null)
        {
            me.player.values.set!UNIT_CHANNEL_SPELL(channelSpell.id);
            me.player.values.set!UNIT_FIELD_CHANNEL_OBJECT(channelTarget);
            me.flushPlayerChanges();
            if (followingNamedCreature && namedChannelPeer)
                me.map.holdCasterReplica(me.player.guid, namedChannelPeer, cast(uint) channelTimer + 5_000, true);
            else if (auto target = cast(Replica) me.map.findObject(channelTarget))
                me.map.holdCasterReplica(me.player.guid, target.owner, cast(uint) channelTimer + 5_000, true);
        }
    }

    package(dmangos.world) void writeCastHandoff(ref ByteWriter writer)
    {
        import std.algorithm.comparison : max;
        import dmangos.plaindata : encode;

        const now = env.now();
        writer.put(cast(int) max(0L, (gcdReadyAt - now).total!"msecs"));
        foreach (deadline; schoolLockedUntil)
            writer.put(cast(int) max(0L, (deadline - now).total!"msecs"));
        ubyte[] state;
        if (generic.active)
        {
            const snapshot = snapshotCast(generic);
            encode(state, snapshot);
        }
        writer.put(cast(uint) state.length);
        writer.putBytes(state);
    }

    package(dmangos.world) void readCastHandoff(ref ByteReader reader, int elapsed = 0)
    {
        import dmangos.plaindata : decode;

        const now = env.now();
        gcdReadyAt = now + (reader.read!int - elapsed).msecs;
        foreach (ref deadline; schoolLockedUntil)
            deadline = now + (reader.read!int - elapsed).msecs;
        auto state = reader.readBytes(reader.read!uint);
        if (!state.length)
            return;
        CastHandoff snapshot;
        decode(state, snapshot);
        snapshot.remaining -= elapsed;
        generic = restoreCast(snapshot);
        if (generic.active)
            pushbacks = snapshot.pushbacks;
    }

    package(dmangos.world) const(ubyte)[] castRecoveryState()
    {
        import dmangos.serialization : serialize;

        ByteWriter state;
        state.put(me.map.id);
        state.put(me.map.instanceId);
        state.put(fleet.transportNow());
        writeCastHandoff(state);
        writeFlightHandoff(state);
        remoteSpells.writeReplicaImpacts(me.player.guid, state, false);
        auto aura = activeRecoveryChannelAura();
        state.put(aura !is null);
        if (aura !is null)
        {
            state.put(channelTarget);
            state.put(channelTimer);
            state.put(channelCostTimer);
            state.put(pushbacks);
            aura.saveState(state);
        }
        state.put(me.rituals.ritualChannelOwner != 0);
        if (me.rituals.ritualChannelOwner)
            writeRitualRecovery(state);
        const camera = cameraHandoffState();
        if (camera.guid)
        {
            state.put(channelSpell.id);
            state.put(channelTimer);
            state.put(channelCostTimer);
            state.put(pushbacks);
            state.put(camera.guid);
            serialize(state, camera);
        }
        return state.data;
    }

    package(dmangos.world) void restoreCastRecovery(ref ByteReader state, bool cameraFormat)
    {
        if (state.empty || state.read!uint != me.map.id || state.read!uint != me.map.instanceId)
            return;
        const elapsed = max(0, cast(int)(fleet.transportNow() - state.read!uint));
        readCastHandoff(state, elapsed);
        if (!state.empty)
            readFlightHandoff(state);
        if (!state.empty)
            remoteSpells.readReplicaImpacts(me.player.guid, me.map.id, me.map.instanceId, state);
        if (!state.empty && state.read!bool)
            restorePeriodicChannel(state, elapsed);
        if (!state.empty && (!cameraFormat || state.read!bool))
            readRitualRecovery(state, elapsed);
        if (cameraFormat && !state.empty)
            readCameraRecovery(state, elapsed);
        if (generic.active)
            me.map.sendToWatchers(me, spellStartPacket(me.player.guid, generic.spell.id,
                cast(uint) max(0, generic.timer), generic.targets), true);
    }

    private void readCameraRecovery(ref ByteReader state, int elapsed)
    {
        const spell = env.spellInfo(state.read!uint);
        const remaining = state.read!int - elapsed;
        const nextCost = state.read!int;
        const delays = state.read!uint;
        const target = state.read!ulong;
        if (spell is null || !target || remaining <= 0 || channelSpell !is null)
            return;
        channelSpell = spell;
        channelTarget = target;
        restoreCameraHandoff(state);
        if (!cameraChannel())
        {
            channelSpell = null;
            return;
        }
        channelTimer = remaining;
        channelCostTimer = elapsed < nextCost ? nextCost - elapsed : 1000 - (elapsed - nextCost) % 1000;
        pushbacks = delays;
        showChannelStart();
    }

    private void writeRitualRecovery(ref ByteWriter state)
    {
        state.put(me.rituals.ritualChannelOwner);
        state.put(channelSpell.id);
        state.put(channelTarget);
        state.put(channelTimer);
        state.put(channelCostTimer);
        state.put(pushbacks);
        state.putBytes(me.rituals.ritualPortalState());
    }

    private void readRitualRecovery(ref ByteReader state, int elapsed)
    {
        const owner = state.read!ulong;
        const spell = env.spellInfo(state.read!uint);
        const target = state.read!ulong;
        const remaining = state.read!int - elapsed;
        const nextCost = state.read!int;
        const delays = state.read!uint;
        if (!owner || spell is null || !target || remaining <= 0 || channelSpell !is null)
            return;
        channelSpell = spell;
        channelTarget = target;
        if (owner == me.player.guid && !me.rituals.restoreRitualPortal(state))
        {
            channelSpell = null;
            return;
        }
        me.rituals.ritualChannelOwner = owner;
        channelTimer = remaining;
        channelCostTimer = elapsed < nextCost ? nextCost - elapsed : 1000 - (elapsed - nextCost) % 1000;
        pushbacks = delays;
        showChannelStart();
    }

    /// Channels whose timed effect runs on the caster can recover their periodic aura with the cast.
    package bool recoverableChannelAura(const ref SpellInfo spell)
    {
        import std.algorithm.comparison : among;

        enum uint channeled = 0x04, selfChanneled = 0x40;
        if (!(spell.attributesEx & (channeled | selfChanneled)))
            return false;
        foreach (i, effect; spell.effect)
            if (effect == SpellEffect.applyAura && spell.implicitTargetA[i] == ImplicitTarget.caster
                && (cast(AuraType) spell.casting.applyAuraName[i]).among(AuraType.periodicTriggerSpell,
                    AuraType.periodicEnergize, AuraType.obsModMana, AuraType.periodicHeal))
                return true;
        return false;
    }

    package(dmangos.world) Aura activeRecoveryChannelAura()
    {
        if (channelSpell is null || !recoverableChannelAura(*channelSpell))
            return null;
        return me.player.auras.find(channelSpell.id, me.player.guid);
    }

    private void restorePeriodicChannel(ref ByteReader state, int elapsed)
    {
        const target = state.read!ulong;
        const remaining = state.read!int - elapsed;
        const nextCost = state.read!int;
        const delays = state.read!uint;
        auto aura = Aura.loadState(state, &env.spellInfo);
        if (remaining <= 0 || aura.duration <= elapsed || channelSpell !is null || aura.spell is null
            || aura.caster != me.player.guid || !recoverableChannelAura(*aura.spell))
            return;
        aura.duration -= elapsed;
        foreach (i, period; aura.period)
            if (period > 0)
            {
                const next = aura.periodTimer[i] - elapsed;
                aura.periodTimer[i] = next > 0 ? next : period - (-next % period);
            }
        // The checkpointed slot may hold another aura's icon by now: the aura takes a free one as it is applied.
        aura.slot = imported!"dmangos.world.spells.auras".noSlot;
        channelSpell = aura.spell;
        channelTarget = target;
        channelTimer = remaining;
        channelCostTimer = elapsed < nextCost ? nextCost - elapsed : 1000 - (elapsed - nextCost) % 1000;
        pushbacks = delays;
        if (!me.auras.add(aura))
        {
            channelSpell = null;
            return;
        }
        showChannelStart();
    }

    private CastHandoff snapshotCast(const ref Casting c)
    {
        return CastHandoff(c.spell.id, me.map.id, me.map.instanceId, c.targets, c.timer, c.castTime,
            c.castItemEntry, c.castItemGuid, c.custom.values, c.custom.which, c.custom.alwaysHits,
            c.triggered, c.playerHandoff, c.custom.by is null ? 0 : c.custom.by.id, pushbacks);
    }

    private Casting restoreCast(const ref CastHandoff snapshot)
    {
        const spell = env.spellInfo(snapshot.spell);
        if (spell is null || snapshot.mapId != me.map.id || snapshot.instance != me.map.instanceId)
            return Casting.init;
        auto c = Casting(spell, snapshot.targets, snapshot.remaining, snapshot.itemEntry, snapshot.triggered, true);
        c.castItemGuid = snapshot.itemGuid;
        c.castTime = snapshot.total;
        c.playerHandoff = snapshot.playerHandoff;
        c.custom = CustomValues(snapshot.values, snapshot.which, snapshot.alwaysHits,
            env.spellInfo(snapshot.triggeredBy));
        return c;
    }

    package(dmangos.world) void writeFlightHandoff(ref ByteWriter writer)
    {
        import dmangos.plaindata : encode;
        import std.algorithm.searching : canFind;

        ubyte[] bytes;
        if (pendingHits.length || missileSpends.length || chargedModsUsed.length)
        {
            FlightHandoff state;
            state.mapId = me.map.id;
            state.instance = me.map.instanceId;
            const now = fleet.transportNow();
            foreach (ref hit; pendingHits)
            {
                auto saved = MissileHandoff(snapshotCast(hit.casting), now + cast(uint) hit.left, hit.bounce,
                    hit.target, cast(ubyte) hit.effect, hit.casting.persistentDone, hit.casting.gameObjectOrigin);
                foreach (target, mask; hit.casting.auraEffects)
                    saved.auraEffects ~= MissileHandoff.AuraMask(target, mask);
                state.hits ~= saved;
            }
            foreach (ref m; missileSpends)
            {
                auto saved = FlightHandoff.Spend(m.spell.id, m.triggered, null);
                foreach (aura; m.hadAtStart)
                    if (me.player.auras.list.canFind!(present => present is aura))
                        saved.auras ~= AuraIdentity(aura.spell.id, aura.caster);
                state.spends ~= saved;
            }
            foreach (ref used; chargedModsUsed)
                if (me.player.auras.list.canFind!(present => present is used.aura))
                    state.used ~= FlightHandoff.Used(used.spell, AuraIdentity(used.aura.spell.id, used.aura.caster));
            encode(bytes, state);
        }
        writer.put(cast(uint) bytes.length);
        writer.putBytes(bytes);
    }

    package(dmangos.world) void readFlightHandoff(ref ByteReader reader)
    {
        import dmangos.plaindata : decode;

        auto bytes = reader.readBytes(reader.read!uint);
        if (!bytes.length)
            return;
        FlightHandoff state;
        decode(bytes, state);
        if (state.mapId != me.map.id || state.instance != me.map.instanceId)
            return;
        const now = fleet.transportNow();
        foreach (ref saved; state.hits)
        {
            auto c = restoreCast(saved.cast_);
            if (c.spell is null || saved.effect >= c.spell.effect.length)
                continue;
            c.active = false;
            c.persistentDone = saved.persistentDone;
            c.gameObjectOrigin = saved.gameObjectOrigin;
            foreach (ref aura; saved.auraEffects)
                c.auraEffects[aura.target] = aura.mask;
            const remaining = cast(int)(saved.deadline - now);
            pendingHits ~= PendingHit(c.spell, saved.effect, saved.target, c, remaining, saved.bounce);
        }
        foreach (ref saved; state.spends)
            if (const spell = env.spellInfo(saved.spell))
            {
                Aura[] held;
                foreach (ref identity; saved.auras)
                    if (auto aura = me.player.auras.find(identity.spell, identity.caster))
                        held ~= aura;
                missileSpends ~= MissileSpend(spell, held, saved.triggered);
            }
        foreach (ref used; state.used)
            if (auto aura = me.player.auras.find(used.aura.spell, used.aura.caster))
                chargedModsUsed ~= ChargedModUse(aura, used.forSpell);
    }

    /// A spell waiting for the next main-hand swing is cast
    /// instead of it. False if there was none (or it cannot be cast now): the swing goes as usual.
    package(dmangos.world) bool swingSpell(ulong victim)
    {
        if (!nextSwing.active)
            return false;
        auto c = nextSwing;
        nextSwing.active = false;
        if (c.targets.unit == 0 || c.targets.unit == me.player.guid)
            c.targets.unit = victim;
        if (checkCast(c.spell, c.targets, true, 0, false) != SpellCastResult.ok)
            return false;
        go(c);
        return true;
    }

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
    private SpellCastResult auraStateRefusal(const(SpellInfo)* spell, const ref SpellTargets targets, bool triggered)
    {
        import dmangos.world.spells.aurastate : AuraState;

        if (!triggered && spell.casterAuraState && !me.classRules.hasAuraState(cast(AuraState) spell.casterAuraState))
            return SpellCastResult.casterAuraState;
        if (spell.casting.casterAuraStateNot && me.classRules.hasAuraState(cast(AuraState) spell.casting.casterAuraStateNot))
            return SpellCastResult.casterAuraState;
        if (targets.unit && (spell.casting.targetAuraState || spell.casting.targetAuraStateNot))
            if (auto other = targets.unit == me.player.guid ? me.unit : me.map.unit(targets.unit))
            {
                if (!triggered && spell.casting.targetAuraState && targets.unit != me.player.guid
                        && !me.classRules.unitHoldsAuraState(other, cast(AuraState) spell.casting.targetAuraState))
                    return SpellCastResult.targetAuraState;
                if (spell.casting.targetAuraStateNot
                        && me.classRules.unitHoldsAuraState(other, cast(AuraState) spell.casting.targetAuraStateNot))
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
    private SpellCastResult auraSpellRefusal(const(SpellInfo)* spell, const ref SpellTargets targets, bool triggered)
    {
        const needs = spell.casting.auraSpells;
        if (!needs[0] && !needs[1] && !needs[2] && !needs[3])
            return SpellCastResult.ok;
        auto self = me.unit;
        if (!triggered && needs[0] && !self.hasAuraOf(needs[0]))
            return SpellCastResult.casterAuraState;
        if (needs[2] && self.hasAuraOf(needs[2]))
            return SpellCastResult.casterAuraState;
        if (targets.unit && (needs[1] || needs[3]))
            if (auto other = targets.unit == me.player.guid ? self : me.map.unit(targets.unit))
            {
                if (!triggered && needs[1] && !other.hasAuraOf(needs[1]))
                    return SpellCastResult.targetAuraState;
                if (needs[3] && other.hasAuraOf(needs[3]))
                    return SpellCastResult.targetAuraState;
            }
        return SpellCastResult.ok;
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
            const item = me.player.inventory.equipped(slot);
            if (item is null || item.proto is null || (item.maxDurability && item.durability == 0))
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

    package(dmangos.world) SpellCastResult checkCast(const(SpellInfo)* spell, const ref SpellTargets targets, bool triggered, uint itemEntry,
        bool start, const(Replica) targetReplica = null, bool playerHandoff = false)
    {
        enum uint castableWhileSitting = 0x08000000; // SPELL_ATTR_CASTABLE_WHILE_SITTING
        const now = env.now();
        const preflight = playerHandoff && targetReplica !is null;
        // A finishing move needs combo points on its target (Slice and Dice, cast on oneself: on anyone).
        if (!triggered && usesComboPoints(*spell)
                && (comboPoints == 0 || (targets.unit && targets.unit != me.player.guid && targets.unit != comboTarget)))
            return me.player.data.classId == 1 ? SpellCastResult.casterAuraState : SpellCastResult.noComboPoints; // a warrior's Overpower
        const stateRefused = auraStateRefusal(spell, targets, triggered);
        if (stateRefused != SpellCastResult.ok)
            return stateRefused;
        if (me.player.deathState != DeathState.alive && !(spell.attributes & spellAttrCastableWhileDead))
            return me.player.deathState == DeathState.ghost ? SpellCastResult.notWhileGhost : SpellCastResult.casterDead;
        if (!triggered)
        {
            const refused = casterRefusal(spell);
            if (refused != SpellCastResult.ok)
                return refused;
        }
        if (start && !triggered)
        {
            if (generic.active)
                return SpellCastResult.spellInProgress;
            if (!me.gmSession.cooldownCheat)
                if (const at = spell.id in spellReadyAt)
                    if (*at > now)
                        return SpellCastResult.notReady;
            // The category of a cast from an item is the item's if it names one (a Swiftness Potion's is the
            // healing potions' 4, though its spell has none: `Player::IsSpellReady` with the item).
            if (const category = me.itemUse.cooldownCategoryOf(spell, itemEntry))
                if (const at = category in categoryReadyAt)
                    if (*at > now && !me.gmSession.cooldownCheat)
                        return SpellCastResult.notReady;
            if (spell.casting.startRecoveryCategory == 133 && gcdReadyAt > now && !me.gmSession.cooldownCheat)
                return SpellCastResult.notReady;
            // Its school locked out by an interrupt: only a spell that silence stops (`PreventionType`), not
            // Arcane Shot or a Serpent Sting (`WorldObject::IsSpellReady`).
            if (spell.casting.preventionType == 1 && spell.casting.school < schoolLockedUntil.length
                    && schoolLockedUntil[spell.casting.school] > now && !me.gmSession.cooldownCheat)
                return SpellCastResult.notReady;
            if ((spell.attributes & spellAttrNotInCombat) && me.melee.inCombat)
                return SpellCastResult.affectingCombat;
            if (me.player.values.getByte!UNIT_FIELD_BYTES_1(0) != 0 && !(spell.attributes & castableWhileSitting))
                return SpellCastResult.notStanding;
            // The item the spell needs worn (a fishing pole, a ranged weapon to shoot).
            if (spell.equippedItemClass >= 0 && !hasItemFitToSpell(spell))
                return SpellCastResult.equippedItemClass;
            const attributeResult = checkCastAttributes(spell, targets);
            if (attributeResult != SpellCastResult.ok)
                return attributeResult;
        }
        if (start && !triggered)
        {
            const petResult = me.pets.castCheck(spell, targets);
            if (petResult != SpellCastResult.ok)
                return petResult;
        }
        // The target the effects need (a triggered spell's at any range: the range check is not for it).
        const result = checkTarget(spell, targets, triggered, targetReplica, playerHandoff);
        if (result != SpellCastResult.ok)
            return result;
        if (!triggered && !preflight)
        {
            const classResult = me.classRules.castCheck(spell, targets); // `dmangos.world.spells.classspells`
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
        const goResult = me.objects.checkTarget(spell, targets, itemEntry);
        if (goResult != SpellCastResult.ok)
            return goResult;
        // An item: disenchanted, its lock picked (`dmangos.world.character.professions`).
        const itemResult = me.professions.checkItemTarget(spell, targets, itemEntry, start);
        if (itemResult != SpellCastResult.ok)
            return itemResult;
        // Its spell focus near (an anvil, a forge, a fire), then reagents, then tools in the bags.
        const focusResult = checkSpellFocusAndNamedObject(spell);
        if (focusResult != SpellCastResult.ok)
            return focusResult;
        if (!triggered && itemEntry == 0)
        {
            const cost = costOf(*spell);
            // Health as the power (Bloodrage, Health Funnel): more than it costs, or `CASTER_AURASTATE`.
            if (spell.casting.powerType == powerHealth)
            {
                if (cost > 0 && me.player.values.get!UNIT_FIELD_HEALTH <= cost)
                    return SpellCastResult.casterAuraState;
            }
            else if (cost > 0 && (!knownPower(spell.casting.powerType)
                    || me.player.values.get!UNIT_FIELD_POWER1(cast(Power) spell.casting.powerType) < cost))
                return SpellCastResult.noPower;
            foreach (i, reagent; spell.reagents)
                if (reagent > 0 && me.player.inventory.count(reagent) < spell.casting.reagentCount[i])
                    return SpellCastResult.reagents;
            if (!hasAmmoFor(spell))
                return SpellCastResult.noAmmo;
        }
        if (!triggered)
        {
            const toolResult = me.professions.checkTools(spell);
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
            if (me.scriptHooks.spellEvent(spell, CastChecked(EntityRef(me.player.guid), EntityRef(targets.unit)), refusal))
                return cast(SpellCastResult) refusal;
        }
        // At the trade window's "will not be traded" item: kept for the trade's end (`dmangos.world.social.tradehandlers`).
        if (targets.mask & TargetFlags.tradeItem)
            return me.trading.tradeSpellCheck(spell, targets, itemEntry);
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
        const flags = me.player.values.get!UNIT_FIELD_FLAGS;
        if (!(flags & states))
            return SpellCastResult.ok;
        foreach (i; 0 .. 3)
            if (spell.effect[i] == SpellEffect.dispelMechanic
                    || (spell.effect[i] == SpellEffect.applyAura
                        && (spell.casting.applyAuraName[i] == AuraType.mechanicImmunity
                            || spell.casting.applyAuraName[i] == AuraType.mechanicImmunityMask)))
                return SpellCastResult.ok;
        import dmangos.world.spells.casting : preventionPacify, preventionSilence;

        // 2.4.3's AttributesEx5: usable while stunned (0x8: Barkskin), feared (0x20000), confused (0x40000) (the PvP
        // trinket has all three; CMaNGOS-tbc's names)
        enum uint usableStunned = 0x8, usableFeared = 0x20000, usableConfused = 0x40000;
        const ex5 = spell.casting.attributesEx5;
        if ((flags & UnitFlags.stunned) && !(ex5 & usableStunned))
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

    /**
     * What a spell's attributes ask of the caster and its target as the cast starts (CMaNGOS's `Spell::CheckCast`
     * and `GetErrorAtShapeshiftedCast`): its form, outdoors, stealth, a weapon in the main hand; behind the
     * target (Backstab), facing it, a target out of combat (Sap).
     */
    SpellCastResult checkCastAttributes(const(SpellInfo)* spell, const ref SpellTargets targets)
    {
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
        // Its form: a stance (or Stealth, Shadowform) is cast as unshifted; Cat or Bear Form are not.
        const form = me.player.values.getByte!(imported!"dmangos.world.objects.updatefields".shapeshiftFormField)(imported!"dmangos.world.objects.updatefields".shapeshiftFormByte);
        const formMask = form ? 1u << (form - 1) : 0;
        if (formMask & spell.casting.stancesNot)
            return SpellCastResult.notShapeshift;
        if (!(formMask & spell.stances))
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
        if ((spell.attributes & onlyOutdoors) && !me.player.hasFlag(PlayerFlags.gm))
            if (auto terrain = me.map.collision)
                if (terrain.hasVmaps)
                {
                    const p = me.player.position;
                    if (!terrain.isOutdoors(p.x, p.y, p.z + 2.0f))
                        return SpellCastResult.onlyOutdoors;
                }
        if ((spell.attributes & onlyStealthed) && !me.player.auras.has(AuraType.modStealth))
            return SpellCastResult.onlyStealthed;
        if (spell.casting.attributesEx3 & requiresMainHand)
        {
            const weapon = me.player.inventory.equipped(equipmentSlotMainhand);
            if (weapon is null || weapon.proto.itemClass != 2 || weapon.durability == 0 && weapon.maxDurability
                    || (me.player.values.get!UNIT_FIELD_FLAGS & UnitFlags.disarmed))
                return SpellCastResult.equippedItemClassMainhand;
        }
        // Its target: where it stands to the caster, and whether it fights.
        if (targets.unit == 0 || targets.unit == me.player.guid)
            return SpellCastResult.ok;
        auto other = me.map.unit(targets.unit);
        if (!other)
            return SpellCastResult.ok;
        const here = me.player.position, it = other.position;
        enum ulong pounce = 0x20000;
        enum uint familyDruid = 7;
        if ((spell.attributesEx & initiatesCombat) && (spell.attributesEx2 & initiateCombatPostCast)
                && !(spell.casting.spellFamilyName == familyDruid && (spell.casting.spellFamilyFlags & pounce)))
            if (hasInArc(it, here) || !hasInArc(here, it)) // seen by it, or not facing it: not at its back
                return SpellCastResult.notBehind;
        if (spell.attributes == (isAbility | notShapeshift | doNotSheath | cancelsAutoAttack) && !hasInArc(here, it))
            return SpellCastResult.notInfront; // Gouge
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
        const value = cast(int) me.player.skillValue(creature.skinningSkill)[0];
        const level = cast(int) creature.values.get!UNIT_FIELD_LEVEL;
        if (skinningSkillFor(level) > value)
            return SpellCastResult.lowCastLevel;
        return SpellCastResult.ok;
    }

    /**
     * The skinning effect: the creature's skin as loot for this player alone (`skinning_loot_template`),
     * a chance to improve the skill (twice for elites), and the corpse no longer skinnable; once the
     * skin is all taken, the corpse goes.
     */
    package(dmangos.world) void skinCreature(ulong target)
    {
        import dmangos.world.character.loot : ClientLootType, Loot, LootRule;
        import dmangos.world.character.loothandlers : bindCreatureLoot;
        import dmangos.world.character.professions : skinningSkillFor;

        auto creature = cast(Creature) me.map.findObject(target);
        if (creature is null || !creature.skinnable)
            return;
        const t = creature.template_;
        auto loot = new Loot(creature.guid, null);
        loot.clientType = ClientLootType.pickpocketing; // the window a skin's loot opens in
        loot.owners[me.player.guid] = true;
        loot.currentLooter = me.player.guid;
        loot.rule = LootRule.notGroup;
        if (const template_ = env.worldData.loot.skinning[t.skinningLootId])
            loot.fill(template_, env.worldData.loot, env.worldData.items, me.map.random, (uint condition) => me.npcs.conditionMet(condition),
                (ulong, const LootItem item) => item.condition == 0 || me.npcs.conditionMet(item.condition));
        // The skill: a chance to rise by the level's requirement, the one `checkSkinning` asked for.
        const required = skinningSkillFor(cast(int) creature.values.get!UNIT_FIELD_LEVEL);
        const skill = creature.skinningSkill;
        enum uint rankNormal = 0, rankRare = 4;
        me.objects.updateGatherSkill(skill, me.player.skillValue(skill)[0], required,
            t.rank != rankNormal && t.rank != rankRare ? 2 : 1);
        creature.values.set!UNIT_FIELD_FLAGS(creature.values.get!UNIT_FIELD_FLAGS & ~Creature.unitFlagSkinnable);
        creature.skinned = true;
        creature.loot = loot;
        bindCreatureLoot(context, me.map, creature, loot);
        deadCreatures.saveCorpseLoot(creature);
        me.map.flushObjectChanges(creature);
        if (me.looting.lootTarget && me.looting.lootTarget != creature.guid)
            if (auto other = me.looting.lootOf(me.looting.lootTarget))
                other.release(me);
        loot.showContentTo(me);
    }

    /**
     * The pickpocketing effect: a living creature's pockets (`pickpocketing_loot_template`, and some
     * money by both levels) as loot for this player alone. Pockets not yet emptied open again as they
     * were; emptied, they are empty until `creature_pickpocket_restock_delay` has passed.
     */
    package(dmangos.world) void pickPocket(ulong target)
    {
        import std.random : uniform;
        import dmangos.world.character.loot : ClientLootType, Loot, LootRule;
        import dmangos.world.character.loothandlers : bindCreatureLoot;

        auto creature = cast(Creature) me.map.findObject(target);
        if (creature is null || !creature.alive || !creature.template_.pickpocketLootId)
            return;
        if (creature.loot is null)
            deadCreatures.restorePickpocket(me.map, creature);
        enum ubyte lootErrorAlreadyPickpocketed = 15;
        if (creature.loot !is null && creature.pocketsEmptied)
        {
            if (env.unixTime < creature.pocketsRestockAt)
            {
                return me.deliver(imported!"dmangos.protocol.loot".lootError(creature.guid,
                    cast(imported!"dmangos.world.character.loot".LootError) lootErrorAlreadyPickpocketed));
            }
            creature.loot = null;
            creature.pocketsEmptied = false;
            creature.pocketsRestockAt = 0;
        }
        if (creature.loot is null)
        {
            auto loot = new Loot(creature.guid, null);
            loot.clientType = ClientLootType.pickpocketing;
            loot.owners[me.player.guid] = true;
            loot.currentLooter = me.player.guid;
            loot.rule = LootRule.notGroup;
            if (const template_ = env.worldData.loot.pickpocketing[creature.template_.pickpocketLootId])
                loot.fill(template_, env.worldData.loot, env.worldData.items, me.map.random,
                    (uint condition) => me.npcs.conditionMet(condition),
                    (ulong, const LootItem item) => item.condition == 0 || me.npcs.conditionMet(item.condition));
            const a = uniform!"[]"(0, creature.values.get!UNIT_FIELD_LEVEL / 2, me.map.random);
            const b = uniform!"[]"(0, me.player.data.level / 2, me.map.random);
            loot.gold = 10 * (a + b);
            creature.loot = loot;
            bindCreatureLoot(context, me.map, creature, loot);
        }
        if (creature.loot.checkpoint !is null && !creature.loot.checkpoint())
            return;
        if (me.looting.lootTarget && me.looting.lootTarget != creature.guid)
            if (auto other = me.looting.lootOf(me.looting.lootTarget))
                other.release(me);
        creature.loot.showContentTo(me);
    }

    /// The power `spell` costs this player.
    package(dmangos.world) int costOf(const ref SpellInfo spell)
    {
        if (me.gmSession.powerCheat)
            return 0;
        const level = me.player.data.level;
        const createMana = me.player.stats.baseMana, createHealth = me.player.stats.baseHealth;
        const maxPower = knownPower(spell.casting.powerType)
            ? me.player.values.get!UNIT_FIELD_MAXPOWER1(cast(Power) spell.casting.powerType) : 0;
        enum uint drainAllPower = 0x2; // SPELL_ATTR_EX_DRAIN_ALL_POWER: Lay on Hands takes all the mana
        if ((spell.attributesEx & drainAllPower) && knownPower(spell.casting.powerType))
            return cast(int) me.player.values.get!UNIT_FIELD_POWER1(cast(Power) spell.casting.powerType);
        int cost = spellMod(SpellModOp.cost, &spell, powerCost(spell, level, createMana, createHealth, maxPower));
        // `MOD_POWER_COST_SCHOOL_PCT` of its school (the Spirit of Redemption's holy spells free).
        if (spell.casting.school < 7)
            if (const percent = me.player.auras.totalByMiscMask(AuraType.modPowerCostSchoolPct, 1 << spell.casting.school))
                cost = cost * (100 + percent) / 100;
        return max(0, cost);
    }

    /// Whether the effects' implicit targets have what they need: an enemy, a friend, any unit, in range and sight.
    SpellCastResult checkTarget(const(SpellInfo)* spell, const ref SpellTargets targets, bool triggered = false,
        const(Replica) targetReplica = null, bool playerHandoff = false)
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
        const raising = spell.hasEffect(SpellEffect.resurrect) || spell.hasEffect(SpellEffect.resurrectNew);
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
        const guid = unitTarget ? unitTarget : me.player.guid;
        if (guid == me.player.guid)
            return needsEnemy && !forcedOnSelf ? SpellCastResult.badTargets : SpellCastResult.ok;
        if (!me.map.questSpawnVisible(me.player, guid))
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
            if (!creature.alive && !spell.hasEffect(SpellEffect.skinning))
                return SpellCastResult.targetsDead;
            if (needsEnemy && !canAttack(me.melee.relatingNow(), creature.ai.relatingOf(), env.clientData))
                return SpellCastResult.targetFriendly;
            at = creature.position;
            reach = creature.values.get!UNIT_FIELD_COMBATREACH;
            targetMoves = creature.movement.flags;
        }
        else if (auto other = me.melee.playerOnMap(guid))
        {
            if (playerHandoff)
            {
                if (other.transferring)
                    return SpellCastResult.badTargets;
                if (!needsEnemy && !isFriend(me.melee.relatingNow(), other.melee.relatingNow(), env.clientData,
                    groups.sameGroup(me.player.guid, other.player.guid)))
                    return SpellCastResult.targetEnemy;
            }
            if (needsEnemy && !canAttack(me.melee.relatingNow(), other.melee.relatingNow(), env.clientData,
                groups.sameGroup(me.player.guid, other.player.guid)))
                return SpellCastResult.targetFriendly;
            if (raising)
            {
                if (other.player.deathState == DeathState.alive)
                    return SpellCastResult.targetNotDead;
            }
            else if (other.player.deathState != DeathState.alive)
                return SpellCastResult.targetsDead;
            at = atCorpse ? corpseAt : other.player.position;
            reach = other.player.values.get!UNIT_FIELD_COMBATREACH;
            targetMoves = other.player.movement.flags;
            targetIsPlayer = true;
        }
        else if (targetReplica !is null)
        {
            const fields = &targetReplica.fieldsOf();
            if (!fields.get!UNIT_FIELD_HEALTH)
                return playerHandoff ? SpellCastResult.targetsDead : SpellCastResult.badTargets;
            if (playerHandoff)
            {
                const other = targetReplica.playerRelations(env.clientData);
                if (needsEnemy && !canAttack(me.melee.relatingNow(), other, env.clientData,
                    groups.sameGroup(me.player.guid, targetReplica.guid)))
                    return SpellCastResult.targetFriendly;
                if (!needsEnemy && !isFriend(me.melee.relatingNow(), other, env.clientData,
                    groups.sameGroup(me.player.guid, guid)))
                    return SpellCastResult.targetEnemy;
            }
            else if (fields.get!PLAYER_DUEL_ARBITER)
                return SpellCastResult.badTargets;
            at = targetReplica.position;
            reach = fields.get!UNIT_FIELD_COMBATREACH;
        }
        else
            return SpellCastResult.badTargets;
        if (triggered)
            return SpellCastResult.ok;
        // Within the spell's range, reaches included, and in line of sight.
        auto r = range(*spell, env.clientData);
        r[1] = spellMod(SpellModOp.range, spell, r[1]);
        const p = me.player.position;
        const distance = (p.distanceSq(at)) ^^ 0.5f;
        import dmangos.world.spells.damage : spellRangeResult;

        // Both running (moving, not walking: the client's `Spell_C_GetMinMaxRange`), the maximum is longer.
        enum uint running = MovementFlags.forward | MovementFlags.strafeLeft | MovementFlags.strafeRight
            | MovementFlags.jumping;
        bool runs(uint flags) { return (flags & running) && !(flags & MovementFlags.walkMode); }
        const inRange = spellRangeResult(*spell, r[0], r[1], distance, me.player.values.get!UNIT_FIELD_COMBATREACH, reach,
            imported!"dmangos.world.spells.casting".rangeFlags(*spell, env.clientData),
            runs(me.player.movement.flags) && runs(targetMoves), targetIsPlayer);
        if (inRange != SpellCastResult.ok)
            return inRange;
        if (!me.map.inLineOfSight(p, at))
            return SpellCastResult.lineOfSight;
        return SpellCastResult.ok;
    }

    /// What a cast keeps between the phases of `go` (each phase's own notes say what it fills).
    private static struct GoState
    {
        import dmangos.world.combat.unit : UnitRef;
        import dmangos.world.objects.movement : Position;
        import dmangos.world.spells.ids : ImplicitTarget;

        const(SpellInfo)* spell;
        Casting c;
        // `checkGo`: the remote drain, the named creature a channel is aimed at.
        Replica drain;
        size_t namedChannel;
        UnitRef recipient;
        uint recipientEntry;
        uint channelExclusions;
        Replica remoteChannel;
        // `payForCast`:
        MonoTime now;
        int paid; // the power it cost: most of it back for each target it missed (`DISCOUNT_POWER_ON_MISS`)
        bool cooldownStarted;
        // An object-only spell whose placement is saved first (`commitWildObjectCast`) pays once it is saved: a
        // failed save leaves its cooldown, power, reagents and item untouched.
        bool wildObjectOnly;
        // `findNamedCreatures`:
        size_t namedEffect;
        const(uint)[] entries;
        ImplicitTarget namedShape;
        float namedRange;
        bool routeNamed;
        Position namedCenter;
        bool hasNamedCenter;
        UnitRef[] scripted;
        bool namedDestination;
        // `pickTargets`: the targets of each effect, and whether each hostile one is hit.
        TargetResult[] results;
        RemotePartyHeal[] remoteHeals;
        RemoteAreaDamage[] remoteDamage;
        const(SpellJump)[] spellChain;
        uint[ulong] bounceOf;
        SpellMissInfo[ulong] missOf;
        Creature[] reflectedByCreatures; // the creatures that send it back (their reflect), once its effects are done
        ulong[][3] effectTargets;
        Position objectDestination;
        bool hasObjectDestination;
        // `applyEffects`:
        Aura[] chargedAtStart; // the modifiers with charges it has now: those that may be spent by it
        size_t pendingBefore;
    }

    /**
     * The cast goes: checked again, its cooldowns started, its cost taken, the hits rolled, everyone
     * around shown, and the effects done on each target hit.
     */
    SpellCastResult go(Casting c)
    {
        GoState s;
        s.spell = c.spell;
        s.c = c;
        const checked = checkGo(s);
        if (checked != SpellCastResult.ok)
            return checked;
        s.now = env.now();
        s.wildObjectOnly = s.spell.effect[0] == SpellEffect.summonObjectWild && s.spell.effect[1] == SpellEffect.none
            && s.spell.effect[2] == SpellEffect.none && s.spell.casting.speed <= 0;
        if (!s.c.triggered && !s.wildObjectOnly)
            payForCast(s);
        pickTargets(s);
        const committed = commitCast(s);
        if (committed != SpellCastResult.ok)
            return committed;
        showCast(s);
        // A finishing move uses the combo points (its values, its duration), spent once it is done unless it
        // missed an enemy (CMaNGOS's `Spell::finish`).
        // (a cast within it, a proc's, leaves the finisher's as it was)
        const outerCombo = castCombo;
        castCombo = !s.c.triggered && usesComboPoints(*s.spell) ? comboPoints : 0;
        scope (exit)
            castCombo = outerCombo;
        applyEffects(s);
        goOnChanneling(s);
        finishCast(s);
        return SpellCastResult.ok;
    }

    /// `go`'s first phase: the cast checked again, with the named creature a channel is aimed at; a failure shown.
    private SpellCastResult checkGo(ref GoState s)
    {
        import dmangos.world.spells.scripttargets : namedCreatureEntry;

        with (s)
        {
            drain = !c.triggered ? remoteLeechTarget(spell, c.targets.unit) : null;
            namedChannel = c.triggered ? noEffect : remoteSpells.namedCreatureChannel(spell);
            recipient = namedChannel == noEffect ? UnitRef.init
                : scriptTargetNear(spell, remoteSpells.namedCreatureEntries(spell, namedChannel), cluster.sendAreaDamage !is null);
            recipientEntry = recipient ? namedCreatureEntry(recipient) : 0;
            channelExclusions = recipient ? scripting.scriptTargetExclusions(spell.id, recipientEntry) : 0;
            remoteChannel = recipient.replica is null ? drain : recipient.replica;
            auto result = checkCast(spell, c.targets, c.triggered, c.castItemEntry, false, drain,
                c.playerHandoff || drain !is null);
            if (result == SpellCastResult.ok && namedChannel != noEffect)
            {
                if (!recipient)
                    result = SpellCastResult.badTargets;
                else if (!me.map.inLineOfSight(me.player.position, recipient.position))
                    result = SpellCastResult.lineOfSight;
            }
            if (result != SpellCastResult.ok)
            {
                if (!c.triggered)
                {
                    foreach (packet; spellFailurePackets(me.player.guid, spell.id, result))
                        me.map.sendToWatchers(me, packet, true);
                    deliverCastResult(spell.id, result, spell);
                }
                return result;
            }
        }
        return SpellCastResult.ok;
    }

    /// `go`'s cost: the cooldowns started, the power and reagents taken, a cast item used.
    private void payForCast(ref GoState s)
    {
        with (s)
        {
            // The cooldowns start: the item's, else the spell's; one that starts on an event (Presence of Mind,
            // Nature's Swiftness: `SPELL_ATTR_COOLDOWN_ON_EVENT`) when its aura ends (`cooldownEvent`), the spell
            // held in use until then.
            enum uint cooldownOnEvent = 0x02000000;
            if (spell.attributes & cooldownOnEvent && !me.gmSession.cooldownCheat)
            {
                eventCooldowns[spell.id] = c.castItemEntry;
                spellReadyAt[spell.id] = MonoTime.max;
            }
            else
                cooldownStarted = startCooldown(spell, c.castItemEntry, now);
            // The power and reagents taken, and an item used up (`spellcharges` -1: one use).
            if (c.castItemEntry == 0)
            {
                const cost = costOf(*spell);
                paid = cost;
                if (cost > 0 && spell.casting.powerType == powerHealth)
                {
                    // Health as the power: taken as it is, no damage (`Spell::TakePower`); there was more.
                    const health = me.player.values.get!UNIT_FIELD_HEALTH;
                    me.player.values.set!UNIT_FIELD_HEALTH(health > cost ? health - cost : 1);
                    paid = 0;
                }
                else if (cost > 0 && knownPower(spell.casting.powerType))
                {
                    me.player.modifyPower(cast(Power) spell.casting.powerType, -cost);
                    if (spell.casting.powerType == Power.mana)
                        me.player.manaSpent(); // the five-second rule
                }
                static if (imported!"dmangos.clientversion".isWotlk) // a Death Knight's rune spell: its runic power
                    if (spell.casting.runeCostId)
                        if (const runes = env.clientData.spellRuneCosts.lookup(spell.casting.runeCostId))
                            if (runes.runicPowerGain)
                                me.player.modifyPower(cast(Power) imported!"dmangos.world.core.defines".runicPower,
                                    cast(int) runes.runicPowerGain);
                foreach (i, reagent; spell.reagents)
                    if (reagent > 0 && spell.casting.reagentCount[i])
                        me.player.inventory.destroyCount(reagent, spell.casting.reagentCount[i]);
            }
            else
                me.itemUse.takeCastItem(c.castItemEntry, c.castItemGuid); // its charges, and the item if used up
            me.flushInventory();
        }
    }

    /// Whether a target is seen by this player (a quest's spawn may not be).
    private bool questVisible(ulong guid) { return me.map.questSpawnVisible(me.player, guid); }

    private SpellCastResult checkSpellFocusAndNamedObject(const(SpellInfo)* spell)
    {
        const result = me.professions.checkSpellFocus(spell);
        if (result != SpellCastResult.ok || !scripts.rule(spell.id).summonAtNamedObject)
            return result;
        Position at;
        return namedSummonDestination(spell, at) ? SpellCastResult.ok : SpellCastResult.requiresSpellFocus;
    }

    private bool namedSummonDestination(const(SpellInfo)* spell, out Position at)
    {
        foreach (i; 0 .. 3)
        {
            if (spell.effect[i] != SpellEffect.activateObject)
                continue;
            const shape = remoteSpells.namedGameObjectRouting(spell, i);
            if (shape != ImplicitTarget.gameobjectScriptNearCaster)
                continue;
            Position center;
            const objects = remoteSpells.namedGameObjectTargets(me.map, spell, i, shape, me.player.position, center,
                &questVisible);
            if (objects.length)
                return me.map.positionOf(objects[0], at);
        }
        return false;
    }

    /// The script-named creatures a cast reaches (`go`): their shape, center and those found.
    private void findNamedCreatures(ref GoState s)
    {
        import dmangos.world.spells.damage : namedCreatureShape;
        import dmangos.world.spells.scripttargets : namedCreatureCenter, spellCone, namedCreatureRadius,
            namedCreaturesInArea, nearestNamedCreature;

        with (s)
        {
            namedEffect = remoteSpells.namedCreatureRouting(spell);
            entries = remoteSpells.namedCreatureEntries(spell, namedEffect);
            c.gameObjectOrigin = me.player.position;
            namedShape = namedEffect != noEffect ? namedCreatureShape(*spell, namedEffect) : ImplicitTarget.none;
            namedRange = namedEffect != noEffect ? namedCreatureRadius(*spell, namedEffect, env.clientData) : 0;
            routeNamed = cluster.sendAreaDamage !is null;
            if (namedShape == ImplicitTarget.unitScriptNearCaster)
            {
                namedCenter = me.player.position;
                if (auto near = nearestNamedCreature(me.map, namedCenter, namedRange, entries, 0, routeNamed, &questVisible))
                    scripted = [near];
            }
            else if (namedShape != ImplicitTarget.none)
            {
                hasNamedCenter = namedCreatureCenter(*spell, namedEffect, env.clientData, me.map.id,
                    me.player.position, spell.id in env.worldData.spellTargets, &c.targets, namedCenter);
                if (hasNamedCenter)
                    scripted = namedCreaturesInArea(me.map, namedCenter, namedRange, entries, routeNamed,
                        spell.casting.maxAffectedTargets, namedShape, spellCone(env.worldData, spell.id), &questVisible);
            }
            namedDestination = namedShape == ImplicitTarget.enumUnitsScriptAoeAtDestLoc && hasNamedCenter;
        }
    }

    /// `go`'s targets: each effect's, each hostile one's hit rolled.
    private void pickTargets(ref GoState s)
    {
        import dmangos.world.spells.effects : rollEffectChance;

        findNamedCreatures(s);
        const rule = scripts.rule(s.spell.id);
        Position at;
        if (rule.summonAtNamedObject && namedSummonDestination(s.spell, at))
        {
            s.c.targets.mask |= TargetFlags.destLocation;
            s.c.targets.dest = [at.x, at.y, at.z];
        }
        foreach (i; 0 .. 3)
        {
            if (s.spell.effect[i] == SpellEffect.none || !rollEffectChance(me.map.random, rule.effectChances[i]))
                continue;
            if (s.remoteChannel !is null)
                continue; // The channel's aura is installed on its target after the caster starts the channel.
            ulong[] targets;
            bool remoteArea;
            if (!targetsOf(s, i, targets, remoteArea))
                continue;
            rollHits(s, i, targets, remoteArea);
            if (cluster.sendPartyHeal !is null)
                collectPartyHeals(s.spell, i, s.remoteHeals);
        }
    }

    /// The targets of effect `i` (`go`), by its implicit target; false if it has none (nothing is rolled for it).
    /// `remoteArea`: a hostile area whose targets on other nodes are hit there.
    private bool targetsOf(ref GoState s, size_t i, out ulong[] targets, out bool remoteArea)
    {
        import dmangos.world.spells.damage : databaseSpellEffect, isChainHealEffect, isHostileAreaEffect,
            isHostileChainEffect, namedCreatureShape, spellJumpRadius;
        import dmangos.world.spells.scripttargets : namedCreatureEntry;

        // `TARGET_FLAG_UNIT`, `_UNIT_ENEMY`, `_UNIT_ALLY`, `_CORPSE_ENEMY`, `_UNIT_DEAD`, `_CORPSE_ALLY`: a spell's
        // `Targets` that let the client name a unit.
        enum uint unitTargetFlags = 0x0002 | 0x0080 | 0x0100 | 0x0200 | 0x0400 | 0x8000;
        with (s)
        {
            const a = spell.implicitTargetA[i];
            const objectShape = remoteSpells.namedGameObjectRouting(spell, i);
            remoteArea = !c.castTime && cluster.sendAreaDamage !is null
                && !(c.targets.mask & TargetFlags.sourceLocation) && isHostileAreaEffect(*spell, i);
            const area = spell.effect[i] == SpellEffect.persistentAreaAura ? null
                : areaTargets(spell, i, c.targets, remoteArea);
            if (spell.effect[i] == SpellEffect.persistentAreaAura) // SPELL_EFFECT_PERSISTENT_AREA_AURA: once, whoever stands there
                targets = [me.player.guid];
            else if (namedChannel != noEffect)
            {
                if (!(channelExclusions & (1u << i)))
                    targets = [recipient.combatGuid];
            }
            else if (objectShape != ImplicitTarget.none)
            {
                Position center;
                targets = remoteSpells.namedGameObjectTargets(me.map, spell, i, objectShape, c.gameObjectOrigin, center, &questVisible);
                if (objectShape == ImplicitTarget.enumGameobjectsScriptAoeAtDestLoc && targets.length)
                {
                    objectDestination = center;
                    hasObjectDestination = true;
                }
            }
            else if (area.length || isAreaTarget(spell, i))
                targets = area.dup; // an area, a cone, the party
            else if (a == ImplicitTarget.none && spell.casting.implicitTargetB[i] == ImplicitTarget.none
                    && c.targets.unit && (spell.casting.targets & unitTargetFlags))
                targets = [c.targets.unit]; // no implicit target: the one the client named, as its `Targets` let it
                                            // (CMaNGOS's `FillFromTargetFlags`: a resurrection at a dead player)
            else if (a == ImplicitTarget.caster || a == ImplicitTarget.none)
                targets = [me.player.guid];
            else if (a == ImplicitTarget.unitCasterPet) // TARGET_UNIT_CASTER_PET: Mend Pet, Health Funnel, Dark Pact
            {
                if (me.pets.ownPet is null || !me.pets.ownPet.alive)
                    return false;
                targets = [me.pets.ownPet.guid];
            }
            else if (a == ImplicitTarget.enemy || a == ImplicitTarget.unit || a == ImplicitTarget.friend)
            {
                targets = [c.targets.unit ? c.targets.unit : me.player.guid];
                if (jumpsOf(spell, i) > 1 && a == ImplicitTarget.enemy)
                {
                    const chainDamage = isHostileChainEffect(*spell, i);
                    const chain = chainTargets(targets[0], jumpsOf(spell, i) - 1, chainDamage);
                    if (chainDamage)
                        spellChain = chain;
                    foreach (j; 1 .. chain.length)
                    {
                        const bounce = chain[j];
                        if (!bounce.peer)
                        {
                            targets ~= bounce.target;
                            if (chainDamage)
                                bounceOf[bounce.target] = cast(uint) j;
                            continue;
                        }
                        const previous = chain[j - 1];
                        const at = previous.position;
                        auto hit = AreaDamage(caster: me.player.guid, target: bounce.target, spell: spell.id,
                            effect: cast(ubyte) i, map: me.map.id, instance: me.map.instanceId, previous: previous.target,
                            x: at.x, y: at.y, z: at.z, radius: spellJumpRadius);
                        remoteDamage ~= RemoteAreaDamage(bounce.peer, hit, cast(uint) j);
                    }
                }
            }
            else if (a == ImplicitTarget.unitRaid || a == ImplicitTarget.unitFriendChainHeal)
            {
                // TARGET_UNIT_RAID, TARGET_UNIT_FRIEND_CHAIN_HEAL: the target if it may be helped, grouped or not
                // (CMaNGOS's `CanAssistSpell`: Power Word: Shield, Healing Wave at any friend); Chain Heal jumps on
                // to the most hurt friends near.
                const target = c.targets.unit ? c.targets.unit : me.player.guid;
                if (target != me.player.guid && !assistable(target))
                    return false;
                targets = [target];
                if (a == ImplicitTarget.unitFriendChainHeal && spell.casting.chainTarget[i] > 1)
                {
                    const chainHeal = isChainHealEffect(*spell, i);
                    auto group = chainHeal ? groups.of(me.player.guid) : null;
                    if (group !is null && !group.isMember(target))
                        group = null;
                    const chain = friendlyChainTargets(target, spell.casting.chainTarget[i] - 1, group);
                    if (chainHeal)
                        spellChain = chain;
                    foreach (j; 1 .. chain.length)
                    {
                        const bounce = chain[j];
                        if (!bounce.peer)
                        {
                            targets ~= bounce.target;
                            if (chainHeal)
                                bounceOf[bounce.target] = cast(uint) j;
                            continue;
                        }
                        const previous = chain[j - 1];
                        const at = previous.position;
                        const heal = PartyHeal(caster: me.player.guid, target: bounce.target, spell: spell.id,
                            effect: cast(ubyte) i, map: me.map.id, instance: me.map.instanceId, group: group.id,
                            previous: previous.target, x: at.x, y: at.y, z: at.z, radius: spellJumpRadius);
                        remoteHeals ~= RemotePartyHeal(bounce.peer, heal, cast(uint) j);
                    }
                }
            }
            else if (a == ImplicitTarget.gameObject || a == ImplicitTarget.gameObjectItem)
            {
                if (!c.targets.gameObject && !(a == ImplicitTarget.gameObjectItem && c.targets.item))
                    return false;
                targets = [c.targets.gameObject ? c.targets.gameObject : me.player.guid]; // an item: the caster's own
            }
            else if (namedShape != ImplicitTarget.none && namedCreatureShape(*spell, i) == namedShape)
            {
                foreach (creature; scripted)
                {
                    const entry = namedCreatureEntry(creature);
                    if (scripting.scriptTargetExclusions(spell.id, entry) & (1u << i))
                        continue;
                    if (creature.replica is null)
                        targets ~= creature.combatGuid;
                    else if (i == remoteSpells.namedCreatureEffectFor(spell, namedEffect, entry))
                    {
                        auto hit = AreaDamage(caster: me.player.guid, target: creature.combatGuid, spell: spell.id,
                            effect: cast(ubyte) i, map: me.map.id, instance: me.map.instanceId,
                            x: namedCenter.x, y: namedCenter.y, z: namedCenter.z,
                            radius: namedRange, facing: namedCenter.orientation, namedCreature: true, triggered: c.triggered);
                        remoteDamage ~= RemoteAreaDamage(creature.replica.owner, hit);
                    }
                }
                if (!scripted.length && entries.length && namedShape == ImplicitTarget.unitScriptNearCaster
                    && !databaseSpellEffect(spell.effect[namedEffect]))
                    targets = [me.player.guid];
            }
            else if (a == ImplicitTarget.unitScriptNearCaster)
            {
                const near = scriptTargetNear(spell, context.spellScriptTargets(spell.id, i), false).combatGuid;
                if (!near && context.spellScriptTargets(spell.id).length && !context.spellScriptTargets(spell.id, i).length)
                    return false;
                targets = [near ? near : me.player.guid];
            }
            else
                targets = [me.player.guid]; // other targets: not yet; the caster stands in
        }
        return true;
    }

    /// Each of effect `i`'s `targets` (`go`): its hit rolled once (a creature's reflect too); a hostile area's on
    /// another node sent there.
    private void rollHits(ref GoState s, size_t i, const(ulong)[] targets, bool remoteArea)
    {
        with (s)
        {
            foreach (target; targets)
            {
                if (!questVisible(target))
                    continue;
                if (remoteArea)
                    if (auto replica = cast(Replica) me.map.findObject(target))
                    {
                        const center = me.player.position;
                        auto hit = AreaDamage(caster: me.player.guid, target: target, spell: spell.id,
                            effect: cast(ubyte) i, map: me.map.id, instance: me.map.instanceId, x: center.x, y: center.y,
                            z: center.z, radius: spellMod(SpellModOp.radius, spell, radius(*spell, i, env.clientData)));
                        remoteDamage ~= RemoteAreaDamage(replica.owner, hit);
                        continue;
                    }
                effectTargets[i] ~= target;
                if (target !in missOf)
                {
                    missOf[target] = c.custom.alwaysHits ? SpellMissInfo.none : rollHit(*spell, target);
                    // A creature's reflect sends it back at the player (Ward of the Eye, Spell Reflection: CMaNGOS's
                    // `GetReflectChance`), as the creature's own cast once this one is done.
                    if (missOf[target] == SpellMissInfo.none && target != me.player.guid)
                        if (auto creature = me.map.creatureAt(target))
                        {
                            import dmangos.world.spells.casting : isReflectable, reflectChance;
                            import std.random : uniform01;

                            const chance = isReflectable(*spell) && spellEnemy(creature)
                                ? reflectChance(creature.auras, spell.casting.school) : 0;
                            if (chance > 0 && uniform01(me.map.random) * 100 < chance)
                            {
                                missOf[target] = SpellMissInfo.reflect;
                                reflectedByCreatures ~= creature;
                            }
                        }
                    results ~= TargetResult(target, missOf[target]);
                }
            }
        }
    }

    /// `go` past its hits: the ammunition taken, an outdoor object's placement saved (then paid for); an error if
    /// that failed.
    private SpellCastResult commitCast(ref GoState s)
    {
        with (s)
        {
            // The ammunition (or the thrown weapon) goes once the hits are rolled, as CMaNGOS's `Spell::cast` takes
            // it after `FillTargetMap`: the last throwing knife is thrown with the skill of the hand that held it.
            // An auto-repeating shot's is taken as it shoots.
            if (!c.triggered && c.castItemEntry == 0 && !autoRepeats(spell))
            {
                takeAmmo(spell);
                me.flushInventory();
            }
            if (wildObjectOnly)
            {
                import dmangos.world.spells.caster : Caster;
                import dmangos.world.spells.spawning : OutdoorObjectCast, commitWildObjectCast;
                import std.algorithm.searching : any;

                if (effectTargets[0].any!(target => missOf[target] == SpellMissInfo.none))
                {
                    auto caster = Caster.of(me);
                    final switch (commitWildObjectCast(caster, spell, c.targets))
                    {
                    case OutdoorObjectCast.ordinary: break;
                    case OutdoorObjectCast.committed:
                        c.tryMarkEffectDone(0);
                        break;
                    case OutdoorObjectCast.failed:
                        if (!c.triggered)
                        {
                            foreach (packet; spellFailurePackets(me.player.guid, spell.id, SpellCastResult.error))
                                me.map.sendToWatchers(me, packet, true);
                            deliverCastResult(spell.id, SpellCastResult.error, spell);
                        }
                        return SpellCastResult.error;
                    }
                }
                if (!c.triggered)
                    payForCast(s);
            }
        }
        return SpellCastResult.ok;
    }

    /// `go` shown: the result, the cast to everyone around with its targets, what a hostile spell ends, the misses.
    private void showCast(ref GoState s)
    {
        import dmangos.world.spells.damage : namedCreatureShape;

        with (s)
        {
            enum uint notAnAction = 0x10000000; // SPELL_ATTR_EX2_NOT_AN_ACTION
            if (!c.triggered)
            {
                if (!(spell.attributesEx2 & notAnAction))
                    me.auras.interruptOnCast(AuraInterrupt.actionLate, spell); // what a cast ends as it completes
                if (cooldownStarted)
                    checkpointCooldowns();
            }
            if (!c.triggered)
                deliverCastResult(spell.id, SpellCastResult.ok);
            auto displayedResults = results;
            if (remoteChannel !is null)
                displayedResults ~= TargetResult(remoteChannel.guid, SpellMissInfo.none);
            foreach (ref remote; remoteDamage)
                if (remote.hit.namedCreature)
                    displayedResults ~= TargetResult(remote.hit.target, SpellMissInfo.none);
            if (spellChain.length && (remoteHeals.length || remoteDamage.length))
            {
                displayedResults = null;
                foreach (ref bounce; spellChain)
                    displayedResults ~= TargetResult(bounce.target, missOf.get(bounce.target, SpellMissInfo.none));
            }
            else
                foreach (ref remote; remoteHeals)
                    if (remote.heal.target !in missOf)
                    {
                        missOf[remote.heal.target] = SpellMissInfo.none;
                        displayedResults ~= TargetResult(remote.heal.target, SpellMissInfo.none);
                    }
            auto displayTargets = c.targets;
            if (namedDestination)
            {
                displayTargets.mask |= TargetFlags.destLocation;
                displayTargets.dest = [namedCenter.x, namedCenter.y, namedCenter.z];
            }
            else if (hasObjectDestination)
            {
                displayTargets.mask |= TargetFlags.destLocation;
                displayTargets.dest = [objectDestination.x, objectDestination.y, objectDestination.z];
            }
            me.map.sendToWatchers(me, spellGoPacket(me.player.guid, spell.id, displayedResults, displayTargets,
                c.castItemGuid, castCount), true);
            me.classRules.spellCastScript(spell, c.targets.unit ? c.targets.unit : me.player.guid); // `OnCast`
            // A hostile spell landed on another player (a duel, world PvP): what that ends (`HOSTILE_ACTION`).
            foreach (r; results)
                if (r.miss == SpellMissInfo.none && r.guid != me.player.guid)
                    if (auto other = me.melee.playerOnMap(r.guid))
                        if (canAttack(me.melee.relatingNow(), other.melee.relatingNow(), env.clientData,
                            groups.sameGroup(me.player.guid, other.player.guid)))
                            other.auras.interrupt(AuraInterrupt.hostileAction);
            foreach (r; results)
                if (r.miss != SpellMissInfo.none)
                {
                    me.map.sendToWatchers(me, spellMissLog(spell.id, me.player.guid, r.guid, r.miss),
                        true);
                    if (auto creature = cast(Creature) me.map.findObject(r.guid))
                        spellAttacked(creature, 0);
                    // A player too: "failed hostile spell hits count as attack made against target" (CMaNGOS's
                    // `CasterHitTargetWithSpell`, `success` false): both fight, the flags as for a hit, nobody stood
                    // up (audit 2026-12-01).
                    else if (auto other = me.melee.playerOnMap(r.guid))
                        if (canAttack(me.melee.relatingNow(), other.melee.relatingNow(), env.clientData,
                            groups.sameGroup(me.player.guid, other.player.guid)))
                        {
                            other.pvp.pvpHitBy(me, me.pvp.isPvP);
                            other.melee.enterCombatFor(other.melee.combatLinger);
                            me.melee.enterCombatFor(me.melee.combatLinger);
                        }
                }
        }
    }

    /// `go`'s effects on each target hit: now, or as its missile lands; the creatures' reflects.
    private void applyEffects(ref GoState s)
    {
        import dmangos.world.spells.damage : namedCreatureShape;

        with (s)
        {
            // The modifiers with charges it has now: those that may be spent by it (`spendChargedMods`).
                foreach (aura; me.player.auras.list)
                if (aura.charges)
                    chargedAtStart ~= aura;
            foreach (i; 0 .. 3)
            {
                if (spell.effect[i] == SpellEffect.applyAreaAuraParty || spell.effect[i] == SpellEffect.applyAreaAuraPet
                        || spell.effect[i] == SpellEffect.applyAreaAuraRaid
                        || spell.effect[i] == SpellEffect.applyAreaAuraOwner) // on the caster, whoever else it reaches
                    c.auraEffects[me.player.guid] |= cast(ubyte)(1 << i);
                else if (spell.effect[i] == SpellEffect.applyAura)
                    foreach (target; effectTargets[i])
                        c.auraEffects[target] |= cast(ubyte)(1 << i);
            }
            // A missile (`speed`) reaches each target after its flight: the effects then.
            pendingBefore = pendingHits.length;
            foreach (i; 0 .. 3)
                foreach (target; effectTargets[i])
                    if (missOf[target] == SpellMissInfo.none)
                    {
                        const flight = namedDestination && namedCreatureShape(*spell, i) == namedShape
                            ? flightTimeTo(spell, namedCenter) : flightTime(spell, target);
                        if (flight > 0)
                            pendingHits ~= PendingHit(spell, i, target, c, flight, bounceOf.get(target, 0));
                        else
                            doEffect(spell, i, target, c, bounceOf.get(target, 0));
                    }
            foreach (ref remote; remoteHeals)
                sendRolledPartyHeal(spell, c, remote);
            foreach (ref remote; remoteDamage)
                sendRolledReplicaEffect(spell, c, remote);
            foreach (creature; reflectedByCreatures)
                if (creature.alive && creature.ai !is null)
                    creature.ai.reflectBack(me.map, spell, me.player.guid);
        }
    }

    /// `go`'s channel goes on (`SPELL_ATTR_EX_IS_CHANNELED`, `_IS_SELF_CHANNELED`), at a named creature or a drain
    /// on another node too.
    private void goOnChanneling(ref GoState s)
    {
        import dmangos.world.spells.scripttargets : namedCreatureRange;

        with (s)
        {
            // A channelled spell goes on (`SPELL_ATTR_EX_IS_CHANNELED`, `_IS_SELF_CHANNELED`).
            enum uint channeled = 0x04, selfChanneled = 0x40;
            if ((spell.attributesEx & (channeled | selfChanneled)) && !c.triggered && !channelFailed)
            {
                startChannel(spell, recipient ? recipient.combatGuid : c.targets.unit ? c.targets.unit
                    : results.length ? results[0].guid : 0); // (what it is
                    // aimed at: Arcane Missiles' aura is on its caster)
                if (paid > 0 && spell.casting.powerType == Power.mana && channelSpell is spell)
                    me.player.manaSpent(channelTimer); // the five-second rule: as long as the channel, if longer
                if (recipient.replica !is null && channelSpell is spell)
                {
                    const at = me.player.position;
                    namedChannelPeer = recipient.replica.owner;
                    const first = remoteSpells.namedCreatureEffectFor(spell, namedChannel, recipientEntry);
                    auto hit = AreaDamage(channelToken: namedChannelSequence, caster: me.player.guid,
                        target: recipient.combatGuid, spell: spell.id,
                        effect: cast(ubyte) first, map: me.map.id, instance: me.map.instanceId,
                        x: at.x, y: at.y, z: at.z, radius: namedCreatureRange(*spell, env.clientData),
                        namedCreature: true, channelled: true);
                    auto remote = RemoteAreaDamage(recipient.replica.owner, hit);
                    if (!sendRolledReplicaEffect(spell, c, remote))
                        endChannel(true);
                }
                else if (recipient.creature !is null && channelSpell is spell)
                {
                    if (auto aura = recipient.creature.auras.find(spell.id, me.player.guid))
                    {
                        aura.channelToken = namedChannelSequence;
                        namedChannelConfirmed = true;
                    }
                    else
                        endChannel(true);
                }
                else if (drain !is null && channelSpell is spell)
                    castProcAtReplica(spell, drain, c.custom, true);
            }
            channelFailed = false;
        }
    }

    /// `go`'s end: the creatures' scripts, quests, the cast-end procs, the charges spent, a missed ability's power
    /// back, an auto attack stopped, combo points used, the class rules after it.
    private void finishCast(ref GoState s)
    {
        enum uint channeled = 0x04, selfChanneled = 0x40;
        with (s)
        {
            // `SpellHit` for the creatures hit (their scripts).
            foreach (r; results)
                if (r.miss == SpellMissInfo.none)
                    if (auto creature = cast(Creature) me.map.findObject(r.guid))
                        if (creature.alive && creature.ai !is null)
                            creature.ai.spellHitBy(me.player.guid, spell.id, 1u << spell.casting.school, me.map);
            // Quest objectives for a spell cast at a creature or game object (`ReqSpellCast`), a channel's when it ends.
            if (!(spell.attributesEx & (channeled | selfChanneled)) && !autoRepeats(spell) && !isNextMeleeSwingSpell(*spell))
                foreach (r; results)
                    if (r.miss == SpellMissInfo.none)
                        me.quests.rewardPlayerAndGroupAtCast(r.guid, spell.id);
            // The cast is over: the procs that wait for that (`PROC_EX_CAST_END`: Elemental Focus), on a harmful spell at an
            // enemy as such, else as a helpful one.
            if (!c.triggered && results.length)
            {
                import dmangos.world.spells.procs : ProcEx, ProcHit, spellProcFlags;

                bool harmful;
                UnitRef first;
                foreach (r; results)
                    if (r.guid != me.player.guid)
                        if (auto u = me.map.unit(r.guid))
                        {
                            harmful |= canAttack(me.melee.relatingNow(), u.relating, env.clientData,
                                groups.sameGroup(me.player.guid, r.guid));
                            if (!first)
                                first = u;
                        }
                me.auras.procAuras(spellProcFlags(*spell, !harmful, false), first, ProcHit(spell, ProcEx.castEnd, 0, 0, harmful));
            }
            // A missile's that change what it does where it lands (Elemental Mastery's crit) are spent as it lands; the
            // others (Presence of Mind's cast time) now.
            import std.algorithm.iteration : filter;
            import std.algorithm.searching : any;
            import std.array : array;

            if (pendingHits.any!(h => h.spell is spell))
            {
                missileSpends ~= MissileSpend(spell, chargedAtStart.filter!(a => changesImpact(a)).array, c.triggered);
                spendChargedMods(spell, chargedAtStart.filter!(a => !changesImpact(a)).array, c.triggered);
            }
            else
                spendChargedMods(spell, chargedAtStart, c.triggered);
            // A rage or energy ability that missed, was dodged or parried costs a fifth (CMaNGOS's `Spell::finish`).
            enum uint discountPowerOnMiss = 0x08000000; // SPELL_ATTR_EX_DISCOUNT_POWER_ON_MISS
            if ((spell.attributesEx & discountPowerOnMiss) && paid > 0)
                foreach (r; results)
                    if (r.miss == SpellMissInfo.miss || r.miss == SpellMissInfo.dodge || r.miss == SpellMissInfo.parry
                            || r.miss == SpellMissInfo.deflect)
                        me.player.modifyPower(cast(Power) spell.casting.powerType, cast(int)(paid * 0.8f));
            // What stops the caster's own attack (Gouge, Sap, Blind, Polymorph, Scatter Shot): its swings, its shots.
            enum uint cancelsAutoAttack = 0x00100000; // SPELL_ATTR_CANCELS_AUTO_ATTACK_COMBAT
            if (spell.attributes & cancelsAutoAttack)
            {
                if (spell.casting.dmgClass == DamageClass.ranged)
                    stopAutoRepeat();
                me.melee.stop(false);
            }
            if (castCombo)
            {
                bool missedEnemy;
                foreach (r; results)
                    missedEnemy |= r.miss != SpellMissInfo.none && r.guid != me.player.guid;
                if (!missedEnemy)
                    clearComboPoints();
            }
            // Its scripts hear where it landed (`OnHit`), and the class rules do what follows it.
            ulong[] landed, dodgedBy;
            foreach (r; results)
            {
                me.classRules.spellLandedScript(spell, r.guid, r.miss != SpellMissInfo.none);
                if (r.miss == SpellMissInfo.none)
                    landed ~= r.guid;
                else if (r.miss == SpellMissInfo.dodge && spell.casting.dmgClass == DamageClass.melee)
                    dodgedBy ~= r.guid;
            }
            spellThreatBonus(spell, landed, results.length);
            landedWithoutDamageProcs(spell, c.triggered, landed);
            me.physicalClasses.trapEffectLanded(spell, landed); // Entrapment (dmangos.world.spells.physicalclasses)
            me.classRules.afterEffects(spell, landed, dodgedBy);
            harmlessHitProcs(spell, landed);
            me.flushPlayerChanges();
            if (pendingHits.length > pendingBefore)
                me.pets.checkpointSummons(true);
        }
    }

    /// The hit roll at `target` (`dmangos.world.spells.effects.rollHit`).
    SpellMissInfo rollHit(const ref SpellInfo spell, ulong target)
    {
        import dmangos.world.spells.caster : Caster;
        static import dmangos.world.spells.effects;

        auto caster = Caster.of(me);
        return dmangos.world.spells.effects.rollHit(caster, &spell, target == me.player.guid ? UnitRef.init : me.map.unit(target));
    }

    // -----------------------------------------------------------------------
    // Effects
    // -----------------------------------------------------------------------

    private static struct RemotePartyHeal
    {
        ushort peer;
        PartyHeal heal;
        uint bounce;
    }

    private static struct RemoteAreaDamage
    {
        ushort peer;
        AreaDamage hit;
        uint bounce;
    }

    private void rollAreaDamage(const(SpellInfo)* spell, const ref Casting c, ref RemoteAreaDamage remote)
    {
        import dmangos.world.combat : creatureTypes;
        import dmangos.world.spells.damage : SpellBounce;

        const school = spell.casting.school;
        auto hit = &remote.hit;
        const value = me.classRules.schoolDamage(spell, hit.effect, hit.target, effectAmount(spell, hit.effect));
        const base = max(0, value) + spellDamageBonus(spell, school);
        const damage = SpellBounce(spell.casting.dmgMultiplier[hit.effect], remote.bounce)
            .scale(spellMod(SpellModOp.damage, spell, base));
        uint creatureType = creatureTypeHumanoid;
        if (auto copy = cast(Replica) me.map.findObject(hit.target))
            if (copy.fields.type == TypeId.unit)
                if (const proto = copy.fields.get!OBJECT_FIELD_ENTRY in env.worldData.creatureTemplates)
                    creatureType = proto.creatureType;
        const versus = creatureType < creatureTypes ? me.player.damageMods.versus[creatureType] : 1;
        hit.amount = damage * me.player.damageMods.school[school] * versus;
        hit.threatFactor = me.player.damageMods.threat[school] * threatFactor(spell);
        hit.critChance = spellCritOf(spell);
        hit.frozenCritBonus = me.classRules.frozenTargetCritBonus(spell);
        hit.resistanceModifier = me.player.auras.totalByMiscMask(AuraType.modTargetResistance, 1 << school);
        hit.suppressProcs = c.custom.by !is null;
        hit.critBonusFlat = spellMod(SpellModOp.critDamageBonus, spell, 0.0f);
        hit.critBonusFactor = spellMod(SpellModOp.critDamageBonus, spell, 1.0f) - hit.critBonusFlat;
    }

    private bool sendRolledReplicaEffect(const(SpellInfo)* spell, const ref Casting c, ref RemoteAreaDamage remote)
    {
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.spells.auraapplication : auraCast;
        import dmangos.world.spells.damage : crystalPrison, remoteTargetAuraEffects, rollHealing;

        auto hit = &remote.hit;
        const i = hit.effect;
        const outer = me.classRules.effectCustom;
        me.classRules.effectCustom = c.custom;
        scope (exit)
            me.classRules.effectCustom = outer;
        auto caster = Caster.of(me);
        hit.casterLevel = me.player.data.level;
        hit.hitBonus = spellHitBonusOf(spell);
        hit.alwaysHits = hit.playerProjectile || c.custom.alwaysHits;
        const damage = spell.effect[i] == SpellEffect.schoolDamage;
        if (damage)
            rollAreaDamage(spell, c, remote);
        if (hit.channelled && spell.id == crystalPrison)
        {
            const school = spell.casting.school;
            hit.amount = cast(int) (effectAmount(spell, 0) * (school < 7 ? me.player.damageMods.threat[school] : 1));
        }
        const mask = spell.effect[i] == SpellEffect.applyAura || (damage && hit.namedCreature)
            ? remoteTargetAuraEffects(*spell, i) : 0;
        if (mask)
        {
            const aura = auraCast(caster, spell, mask);
            hit.auraMs = aura.ms;
            hit.auraValues = aura.values;
            const school = spell.casting.school;
            foreach (j, type; spell.casting.applyAuraName)
                if ((mask & (1 << j)) && (type == AuraType.periodicDamage || type == AuraType.periodicLeech)
                    && school < 7)
                {
                    hit.threatFactor = me.player.damageMods.threat[school] * threatFactor(spell);
                    hit.resistanceModifier = me.player.auras.totalByMiscMask(AuraType.modTargetResistance, 1 << school);
                    break;
                }
        }
        else if (!damage && spell.effect[i] == SpellEffect.heal)
        {
            const amount = spellMod(SpellModOp.damage, spell, effectAmount(spell, i));
            hit.amount = amount > 0 ? rollHealing(caster, spell, amount, hit.critical) : 0;
        }
        return remoteSpells.sendReplicaSpell(me.map, remote.peer, spell, *hit);
    }

    /// A proc's effects on a named target are applied where that target is simulated.
    package void castProcAtReplica(const(SpellInfo)* spell, Replica target,
        imported!"dmangos.world.spells.classspells".CustomValues custom, bool channelled = false)
    {
        import dmangos.world.spells.damage : isTargetedProcEffect;

        if (cluster.sendAreaDamage is null || target.owner == env.node)
            return;
        const at = me.player.position;
        Casting local;
        local.spell = spell;
        local.custom = custom;
        local.triggered = true;
        local.targets = SpellTargets(TargetFlags.unit, me.player.guid);
        foreach (i, effect; spell.effect)
            if (effect == SpellEffect.applyAura && spell.implicitTargetA[i] == ImplicitTarget.caster
                && spell.casting.implicitTargetB[i] == ImplicitTarget.none)
                local.auraEffects[me.player.guid] |= cast(ubyte)(1 << i);
        foreach (i, effect; spell.effect)
        {
            if (effect && spell.implicitTargetA[i] == ImplicitTarget.caster
                && spell.casting.implicitTargetB[i] == ImplicitTarget.none)
            {
                doEffect(spell, i, me.player.guid, local);
                continue;
            }
            if (!isTargetedProcEffect(*spell, i))
                continue;
            const within = spellMod(SpellModOp.range, spell, range(*spell, env.clientData)[1]);
            auto hit = AreaDamage(caster: me.player.guid, target: target.guid, spell: spell.id, effect: cast(ubyte) i,
                map: me.map.id, instance: me.map.instanceId, x: at.x, y: at.y, z: at.z,
                radius: within > 0 ? within : env.settings.visibilityDistance, triggered: !channelled,
                channelled: channelled);
            auto remote = RemoteAreaDamage(target.owner, hit);
            sendRolledReplicaEffect(spell, local, remote);
        }
    }

    private void updateReplicaChannel(const(SpellInfo)* spell, Replica target, int remaining, ulong namedToken)
    {
        auto hit = AreaDamage(caster: me.player.guid, target: target.guid, spell: spell.id, map: me.map.id,
            instance: me.map.instanceId, namedCreature: namedToken != 0, channelled: true,
            channelUpdate: true, auraMs: remaining, channelToken: namedToken);
        remoteSpells.sendReplicaSpell(me.map, target.owner, spell, hit);
    }

    private void collectPartyHeals(const(SpellInfo)* spell, size_t i, ref RemotePartyHeal[] found)
    {
        import dmangos.world.spells.damage : isPartyHealEffect, withinPartyHealRadius;

        if (!isPartyHealEffect(*spell, i))
            return;
        const group = groups.of(me.player.guid);
        if (group is null)
            return;
        const center = me.player.position;
        PartyHeal heal = {caster: me.player.guid, spell: spell.id, effect: cast(ubyte) i,
            map: me.map.id, instance: me.map.instanceId, group: group.id, x: center.x, y: center.y, z: center.z,
            radius: spellMod(SpellModOp.radius, spell, radius(*spell, i, env.clientData))};
        const subGroup = group.subGroupOf(me.player.guid);
        foreach (ref member; group.members)
            if (member.subGroup == subGroup && players.onlinePlayer(member.guid) is null)
                if (auto replica = cast(Replica) me.map.findObject(member.guid))
                    if (replica.fields.type == TypeId.player && replica.owner != env.node
                        && replica.fields.get!UNIT_FIELD_HEALTH && withinPartyHealRadius(heal, replica.position))
                    {
                        heal.target = member.guid;
                        found ~= RemotePartyHeal(replica.owner, heal);
                    }
    }

    private void sendRolledPartyHeal(const(SpellInfo)* spell, const ref Casting c, ref RemotePartyHeal remote)
    {
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.spells.damage : rollHealing, SpellBounce;

        const outer = me.classRules.effectCustom;
        me.classRules.effectCustom = c.custom;
        scope (exit)
            me.classRules.effectCustom = outer;
        const value = spellMod(SpellModOp.damage, spell, effectAmount(spell, remote.heal.effect));
        if (value > 0)
        {
            auto healer = Caster.of(me);
            remote.heal.amount = rollHealing(healer, spell, value, remote.heal.critical,
                SpellBounce(spell.casting.dmgMultiplier[remote.heal.effect], remote.bounce));
            remote.heal.threatFlat = spellMod(SpellModOp.threat, spell, 0.0f);
            remote.heal.threatFactor = threatFactor(spell) - remote.heal.threatFlat;
            remote.heal.suppressProcs = c.custom.by !is null;
            remote.heal.sequence = ids.nextGameplaySequence();
            cluster.sendPartyHeal(remote.peer, remote.heal);
        }
    }

    /// Effect `i` of the cast `c` on `target`: the effect stage every caster shares (`dmangos.world.spells.effects`).
    void doEffect(const(SpellInfo)* spell, size_t i, ulong target, ref Casting c, uint bounce = 0)
    {
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.spells.effects : applyEffect;

        auto caster = Caster.of(me);
        applyEffect(caster, spell, i, target, c, bounce);
    }

    /**
     * The amount of effect `i` of `spell` as this player casts it: the cast's own (`effectCustom`) or rolled, more
     * for each combo point of a finishing move (`EffectPointsPerComboPoint`; Eviscerate 3% of the attack power a
     * point too: CMaNGOS's `EffectSchoolDMG`), with its modifiers (`effectMod`).
     */
    package int effectAmount(const(SpellInfo)* spell, size_t i)
    {
        int base = me.classRules.effectCustom.has(i) ? me.classRules.effectCustom.values[i] : effectValue(*spell, i, me.player.data.level, uniform01(me.map.random));
        if (castCombo)
        {
            base += cast(int)(spell.casting.pointsPerComboPoint[i] * castCombo);
            enum ulong eviscerate = 0x00020000;
            enum uint familyRogue = 8;
            if (spell.effect[i] == SpellEffect.schoolDamage && spell.casting.spellFamilyName == familyRogue
                    && (spell.casting.spellFamilyFlags & eviscerate))
                base += cast(int)(me.player.stats.attackPower * castCombo * 0.03f);
        }
        return effectMod(spell, i, base);
    }

    /**
     * `SPELL_EFFECT_SKIN_PLAYER_CORPSE` (Remove Insignia): a dead enemy's corpse (`TARGET_FLAG_PVP_CORPSE`), or its
     * body not yet released, within reach and marked for it.
     */
    package void removeInsigniaEffect(const ref SpellTargets targets)
    {
        import dmangos.world.character.corpse : Corpse, CorpseFlags;
        import dmangos.world.core.defines : UnitFlags;

        ulong owner = targets.unit;
        Position at;
        bool marked;
        if (auto body_ = targets.corpse ? cast(Corpse) me.map.findObject(targets.corpse) : null)
        {
            owner = body_.values.get!CORPSE_FIELD_OWNER;
            at = body_.position;
            marked = (body_.values.get!CORPSE_FIELD_FLAGS & CorpseFlags.lootable) != 0;
        }
        auto victim = owner ? me.melee.playerOnMap(owner) : null;
        if (victim is null || victim is me
                || victim.player.deathState == DeathState.alive || victim.death.teamId == me.death.teamId)
            return;
        if (!targets.corpse)
        {
            at = victim.player.position;
            marked = (victim.player.values.get!UNIT_FIELD_FLAGS & UnitFlags.skinnable) != 0;
        }
        const p = me.player.position;
        if (marked && p.distanceSq(at) <= 10.0f ^^ 2)
            victim.death.removedInsignia(me);
    }

    /// An instant kill: `SMSG_SPELLINSTAKILLLOG` around, and damage of all the target's health.
    package void instakill(const(SpellInfo)* spell, ulong target)
    {
        const killLog = imported!"dmangos.protocol.spell".instakillLog(target, spell.id, me.player.guid);
        if (auto creature = cast(Creature) me.map.findObject(target))
        {
            if (!creature.alive)
                return;
            me.map.sendToWatchers(me, killLog, true);
            const given = me.petAuras.sacrificed(spell, creature); // Demonic Sacrifice (dmangos.world.creatures.petauras)
            spellAttacked(creature, creature.values.get!UNIT_FIELD_HEALTH);
            if (given)
                if (const aura = env.worldData.spells.spell(given))
                    castSpell(aura, SpellTargets(TargetFlags.self, me.player.guid), true, 0);
            return;
        }
        auto other = target == me.player.guid ? me : me.melee.playerOnMap(target);
        if (other is null || other.player.deathState != DeathState.alive)
            return;
        me.map.sendToWatchers(me, killLog, true);
        {
            import dmangos.world.combat.unit : Blow, dealDamage;

            dealDamage(me.unit, other.unit, other.player.values.get!UNIT_FIELD_HEALTH, Blow.spell());
        }
    }

    /// The cooldowns still running, saved, with when they end (Unix time).
    package(dmangos.world) void saveCooldowns()
    {
        import dmangos.world.data.database : CooldownRecord;

        const now = env.now(), unixNow = env.unixTime;
        CooldownRecord[] rows;
        foreach (spellId, category; cooldownCategory)
        {
            if (spellId in eventCooldowns)
                continue;
            CooldownRecord r;
            r.spell = spellId;
            r.item = cooldownItem.get(spellId, 0);
            if (const at = spellId in spellReadyAt)
                if (*at > now)
                    r.spellExpires = unixNow + (*at - now).total!"seconds" + 1;
            if (category)
                if (const at = category in categoryReadyAt)
                    if (*at > now)
                    {
                        r.category = category;
                        r.categoryExpires = unixNow + (*at - now).total!"seconds" + 1;
                    }
            if (r.spellExpires || r.categoryExpires)
                rows ~= r;
        }
        env.worldDatabase.saveCooldowns(me.player.data.guid, rows);
    }

    /// The saved cooldowns that have not ended yet, loaded.
    package(dmangos.world) void loadCooldowns()
    {
        const now = env.now(), unixNow = env.unixTime;
        foreach (r; env.worldDatabase.loadCooldowns(me.player.data.guid))
        {
            if (r.spellExpires > unixNow)
                spellReadyAt[r.spell] = now + (r.spellExpires - unixNow).seconds;
            if (r.category && r.categoryExpires > unixNow)
                categoryReadyAt[r.category] = now + (r.categoryExpires - unixNow).seconds;
            if (r.spellExpires > unixNow || (r.category && r.categoryExpires > unixNow))
            {
                cooldownCategory[r.spell] = r.categoryExpires > unixNow ? r.category : 0;
                cooldownItem[r.spell] = r.item;
            }
        }
    }

    /// The cooldowns running, as `SMSG_INITIAL_SPELLS` lists them.
    package(dmangos.world) InitialCooldown[] initialCooldowns()
    {
        const now = env.now();
        InitialCooldown[] list;
        foreach (spellId, category; cooldownCategory)
        {
            const spellLeft = spellId in spellReadyAt ? spellReadyAt[spellId] - now : Duration.zero;
            const categoryLeft = category && category in categoryReadyAt ? categoryReadyAt[category] - now
                : Duration.zero;
            if (spellLeft <= Duration.zero && categoryLeft <= Duration.zero)
                continue;
            InitialCooldown entry;
            entry.spell = cast(ushort) spellId;
            entry.item = cast(ushort) cooldownItem.get(spellId, 0);
            entry.category = cast(ushort) category;
            // In the initial spell list a category's cooldown is in the second number, the spell's in the first.
            if (categoryLeft > Duration.zero)
                entry.categoryMs = cast(uint) categoryLeft.total!"msecs";
            else
                entry.spellMs = cast(uint) spellLeft.total!"msecs";
            list ~= entry;
        }
        // Held in use until an aura ends (CMaNGOS's permanent cooldown: 1, and the category's high bit).
        foreach (spellId, item; eventCooldowns)
        {
            InitialCooldown entry;
            entry.spell = cast(ushort) spellId;
            entry.item = cast(ushort) item;
            if (const info = env.worldData.spells.spell(spellId))
                entry.category = cast(ushort) me.itemUse.cooldownCategoryOf(info, item);
            entry.spellMs = 1;
            entry.categoryMs = 0x80000000;
            list ~= entry;
        }
        return list;
    }

    /// A spell's cooldown cleared: `SMSG_CLEAR_COOLDOWN`, and the spell ready again.
    package(dmangos.world) void clearCooldownFor(uint spell)
    {
        bool changed = spellReadyAt.remove(spell);
        // The category it started (an item's own, as a potion's), else the spell's.
        if (const category = cooldownCategory.get(spell, 0))
            changed |= categoryReadyAt.remove(category);
        if (const info = env.worldData.spells.spell(spell))
            if (info.category)
                changed |= categoryReadyAt.remove(info.category);
        if (changed)
            checkpointCooldowns();
        me.deliver(imported!"dmangos.protocol.spell".clearCooldown(spell, me.player.guid));
    }

    /// The cooldowns of spells whose own cooldown and category's are both at most `longest` cleared (2.4.3's arena entry:
    /// 15 minutes).
    package(dmangos.world) void clearCooldownsUpTo(Duration longest)
    {
        const ms = longest.total!"msecs";
        foreach (spell; spellReadyAt.keys)
            if (const info = env.worldData.spells.spell(spell))
                if (info.recoveryTime <= ms && info.categoryRecoveryTime <= ms)
                    clearCooldownFor(spell);
    }

    /// Clears the cooldowns of the spells known of a skill line, but `calledFrom`.
    package(dmangos.world) void clearCooldownsOnLine(uint skillLine, uint calledFrom)
    {
        foreach (spell; me.player.spells.dup)
        {
            if (spell == calledFrom)
                continue;
            const abilities = env.clientData.abilitiesForSpell(spell);
            if (abilities.length && abilities[0].skillId == skillLine)
                clearCooldownFor(spell);
        }
    }

    /// A duration with the modifiers (an aura's that lasts until cancelled stays so).
    package(dmangos.world) int modDuration(const(SpellInfo)* spell, int ms)
    {
        if (castCombo)
            if (const entry = env.clientData.spellDurations.lookup(spell.casting.durationIndex))
                ms = comboDuration(ms, entry.maximum, castCombo);
        if (ms <= 0)
            return ms;
        return max(0, cast(int)(spellMod(SpellModOp.duration, spell, ms) * hasteOnDuration(spell)));
    }

    /**
     * 2.x: what spell haste makes of the duration and tick period of `spell` (1: nothing): a spell with
     * `SPELL_ATTR_EX5_SPELL_HASTE_AFFECTS_PERIODIC` (0x2000; every channel's in 2.4.3's Spell.dbc: Mind Flay, Arcane
     * Missiles, Drain Life, Blizzard) lasts and ticks faster, its ticks as many (patch 2.1.0).
     */
    package(dmangos.world) float hasteOnDuration(const(SpellInfo)* spell)
    {
        enum uint hasteAffectsPeriodic = 0x2000;
        static if (imported!"dmangos.clientversion".isTbc)
            if (spell.casting.attributesEx5 & hasteAffectsPeriodic)
                return me.player.castSpeedFactor();
        return 1;
    }

    /// The cooldowns of a cast of `spell` (from the item `itemEntry`, 0: none) start at `now`: the item's, else the spell's.
    package(dmangos.world) bool startCooldown(const(SpellInfo)* spell, uint itemEntry, MonoTime now)
    {
        int recovery = spell.recoveryTime, categoryRecovery = spell.categoryRecoveryTime;
        const category = me.itemUse.cooldownCategoryOf(spell, itemEntry);
        if (itemEntry)
            if (const proto = itemEntry in env.worldData.items)
                foreach (i, ref use; proto.details.spells)
                    if (use.id == spell.id)
                    {
                        if (use.cooldown >= 0)
                            recovery = use.cooldown;
                        if (use.categoryCooldown >= 0)
                            categoryRecovery = use.categoryCooldown;
                        break;
                    }
        recovery = spellMod(SpellModOp.cooldown, spell, recovery);
        categoryRecovery = spellMod(SpellModOp.cooldown, spell, categoryRecovery);
        if (me.gmSession.cooldownCheat || (recovery <= 0 && (!category || categoryRecovery <= 0)))
            return false;
        if (recovery > 0)
            spellReadyAt[spell.id] = now + recovery.msecs;
        if (category && categoryRecovery > 0)
            categoryReadyAt[category] = now + categoryRecovery.msecs;
        cooldownCategory[spell.id] = category && categoryRecovery > 0 ? category : 0;
        cooldownItem[spell.id] = itemEntry;
        longestStarted = max(recovery, category ? categoryRecovery : 0);
        return true;
    }

    /// The longest cooldown, in milliseconds, the last `startCooldown` started.
    private int longestStarted;

    /// A cooldown at least this long is saved as it starts, for every player (`checkpointCooldowns`).
    enum int savedCooldownMs = 60_000;

    /**
     * Saves the cooldowns now. A gateway's player's are saved at every change, and settled: its worker can be lost
     * while the client stays. Any other player's are saved when a long cooldown starts (a transmute's day, a
     * hearthstone's hour), queued right after what the cast wrote (its reagents, its item): a crash before the next
     * periodic save does not hand the cooldown back while what it made stays.
     */
    package(dmangos.world) void checkpointCooldowns()
    {
        if (!env.canWrite() || me.savedUnread)
            return;
        if (me.connection.gatewayHome.node)
        {
            saveCooldowns();
            context.settleWrites();
        }
        else if (longestStarted >= savedCooldownMs)
            saveCooldowns();
        longestStarted = 0;
    }

    // -----------------------------------------------------------------------
    // Combo points
    // -----------------------------------------------------------------------

    /// The combo points (0 to 5) on `comboTarget`, built by Sinister Strike and the like, spent by finishing moves.
    package(dmangos.world) ubyte comboPoints;
    package(dmangos.world) ulong comboTarget;     /// ditto: whom they are on
    package ubyte castCombo; // the points the finishing move being cast uses (its value, its duration)

    /// A finishing move: it uses the combo points (`SPELL_ATTR_EX_FINISHING_MOVE_DAMAGE`, `_DURATION`).
    package(dmangos.world) static bool usesComboPoints(const ref SpellInfo spell) pure nothrow @nogc @safe
    {
        enum uint finishingDamage = 0x00100000, finishingDuration = 0x00400000;
        return (spell.attributesEx & (finishingDamage | finishingDuration)) != 0;
    }

    /// `count` combo points on `target` (CMaNGOS's `Unit::AddComboPoints`): added on the same target, else they
    /// start again on it; at most five.
    package(dmangos.world) void addComboPoints(ulong target, int count)
    {
        if (count == 0 || target == 0)
            return;
        dropRetainedComboPoints();
        const now = target == comboTarget ? comboPoints + count : count;
        comboTarget = target;
        comboPoints = cast(ubyte)(now < 0 ? 0 : now > 5 ? 5 : now);
        sendComboPoints();
    }

    /// The combo points are spent (or lost).
    package(dmangos.world) void clearComboPoints()
    {
        if (comboTarget == 0)
            return;
        dropRetainedComboPoints();
        comboPoints = 0;
        sendComboPoints();
        comboTarget = 0;
    }

    private bool droppingRetained; // the retaining auras go because the points changed: they keep their points

    /**
     * Premeditation's points (`SPELL_AURA_RETAIN_COMBO_POINTS`) are kept once others are added or they are spent:
     * its aura goes then without taking them back (CMaNGOS's `Unit::AddComboPoints`); expired, it takes them.
     */
    private void dropRetainedComboPoints()
    {
        droppingRetained = true;
        scope (exit)
            droppingRetained = false;
        foreach (aura; me.player.auras.list.dup)
            if (aura.has(AuraType.retainComboPoints))
                me.auras.removeAura(aura);
    }

    /// A retaining aura ran out (`AURA_REMOVE_BY_EXPIRE`): its points go.
    package void retainedComboPointsExpired(int points)
    {
        if (!droppingRetained && comboTarget && points > 0)
            addComboPoints(comboTarget, -points);
    }

    private void sendComboPoints()
    {
        static if (imported!"dmangos.clientversion".isTbc)
            me.deliver(imported!"dmangos.protocol.spell".updateComboPoints(comboTarget, comboPoints));
        else
        {
            me.player.values.set!PLAYER__FIELD_COMBO_TARGET(comboTarget);
            me.player.values.setByte!PLAYER_FIELD_BYTES(1, comboPoints);
            me.flushPlayerChanges();
        }
    }

    /// `spell` held in use until its aura ends (`cooldownEvent`), as after a login with the aura on.
    package void holdForCooldownEvent(const(SpellInfo)* spell)
    {
        if (spell.id !in eventCooldowns)
            eventCooldowns[spell.id] = 0;
        spellReadyAt[spell.id] = MonoTime.max;
    }

    /// The spells whose cooldown waits for their aura to end, with the item each was cast from.
    private uint[uint] eventCooldowns;

    /**
     * The aura of a spell whose cooldown starts on an event ended: its cooldown starts now, and the client's
     * (`SMSG_COOLDOWN_EVENT`, CMaNGOS's `SendCooldownEvent`).
     */
    package void cooldownEvent(const(SpellInfo)* spell)
    {
        const item = spell.id in eventCooldowns;
        if (item is null)
            return;
        const itemEntry = *item;
        eventCooldowns.remove(spell.id);
        spellReadyAt.remove(spell.id);
        if (startCooldown(spell, itemEntry, env.now()))
            checkpointCooldowns();
        me.deliver(imported!"dmangos.protocol.spell".cooldownEvent(spell.id, me.player.guid));
    }

    /**
     * The threat `spell_threat` gives `spell` beyond its damage (CMaNGOS's `Spell::HandleThreatSpells`): its flat
     * threat and its share of the attack power. A harmful spell's is shared among all `targets` it was cast at and
     * put on each creature it `landed` on, by the threat modifiers (Defensive Stance's, `SPELLMOD_THREAT`): Sunder
     * Armor's, Revenge's, Shield Slam's, Thunder Clap's. A helpful one's (a Blessing's, Battle Shout's, Holy
     * Shield's) goes, whole, to those fighting each it landed on, shared out among them as a heal's is.
     */
    private void spellThreatBonus(const(SpellInfo)* spell, const(ulong)[] landed, size_t targets)
    {
        import dmangos.world.creatures.ai : assistThreat;

        if (!spell.casting.threatRow || landed.length == 0 || targets == 0)
            return;
        float threat = spell.casting.threatFlat;
        if (spell.casting.threatApBonus != 0)
            threat += spell.casting.threatApBonus * (spell.casting.dmgClass == DamageClass.ranged
                ? me.player.stats.rangedAttackPower : me.player.stats.attackPower);
        if (threat <= 0)
            return;
        import dmangos.world.combat.relations : canAttack;

        const school = spell.casting.school < 7 ? spell.casting.school : 0;
        const factor = me.player.damageMods.threat[school] * threatFactor(spell);
        foreach (guid; landed)
        {
            auto unit = guid == me.player.guid ? UnitRef.of(me) : me.map.unit(guid);
            if (!unit)
                continue;
            if (unit.kind == UnitKind.creature && unit.creature.alive && unit.creature.ai !is null
                && canAttack(me.melee.relatingNow(), unit.relating, env.clientData))
            {
                unit.creature.ai.addThreat(UnitRef.of(me), threat / targets * factor);
                me.map.wake(unit.creature.guid);
            }
            else if (unit.kind == UnitKind.player)
                assistThreat(me.map, unit.session.melee.threateners, UnitRef.of(me),
                    cast(uint)(threat * threatFactor(spell)), *spell, null, 1.0f);
        }
    }

    /// `value` of `spell`'s property `op`, with this player's spell modifiers (talents).
    package(dmangos.world) T spellMod(T)(SpellModOp op, const(SpellInfo)* spell, T value)
    {
        const modified = applySpellMod(me.player.auras.list, op, *spell, value);
        if (modified != value)
            noteChargedMods(op, spell);
        return modified;
    }

    /// What a spell's threat is times (`Caster.threatFactor`): its threat modifiers, its `spell_threat` multiplier.
    private float threatFactor(const(SpellInfo)* spell)
    {
        import dmangos.world.creatures.ai : spellAttrExNoThreat;

        // A spell that angers no one (`SPELL_ATTR_EX_NO_THREAT`: Twin Empathy, Elune's Candle): its damage none either
        // (CMaNGOS's `HandleDamageDealt`).
        if (spell.attributesEx & spellAttrExNoThreat)
            return 0;
        return spellMod(SpellModOp.threat, spell, 1.0f) * spell.casting.threatMultiplier;
    }

    /// The modifiers with charges (Clearcasting, Presence of Mind, Nature's Swiftness) that changed a cast of a
    /// spell, by spell: spent when that cast completes (`spendChargedMods`).
    private ChargedModUse[] chargedModsUsed;

    private struct ChargedModUse
    {
        Aura aura;
        uint spell;
    }

    private void noteChargedMods(SpellModOp op, const(SpellInfo)* spell)
    {
        import std.algorithm.searching : canFind;
        import dmangos.world.spells.modifiers : affects;

        foreach (aura; me.player.auras.list)
        {
            if (aura.charges == 0 || aura.spell.id == spell.id)
                continue;
            foreach (i; 0 .. 3)
            {
                const type = aura.spell.casting.applyAuraName[i];
                if ((type == AuraType.addFlatModifier || type == AuraType.addPctModifier) && aura.misc(i) == op
                        && (aura.effects & (1 << i)) && affects(aura, i, *spell))
                {
                    // (a spell a dummy effect casts is its caster's: Holy Light's heal spends Divine Favor)
                    const owner = me.classRules.castingFor !is null ? me.classRules.castingFor.id : spell.id;
                    if (!chargedModsUsed.canFind!(u => u.aura is aura && u.spell == owner))
                        chargedModsUsed ~= ChargedModUse(aura, owner);
                    break;
                }
            }
        }
    }

    /**
     * A cast of `spell` completed: each modifier with charges that changed it loses one, and goes with its last
     * (CMaNGOS's `RemoveSpellMods`); only those it had as its effects began (not a Clearcasting it set off). A
     * triggered cast spends none.
     */
    private void spendChargedMods(const(SpellInfo)* spell, const(Aura)[] hadAtStart, bool triggered)
    {
        import std.algorithm.searching : canFind;

        auto used = chargedModsUsed;
        chargedModsUsed = null;
        foreach (u; used)
        {
            if (u.spell != spell.id)
            {
                chargedModsUsed ~= u; // another cast's, still going
                continue;
            }
            if (triggered || !hadAtStart.canFind!(a => a is u.aura) || !me.player.auras.list.canFind!(a => a is u.aura))
                continue;
            if (u.aura.charges > 1)
                --u.aura.charges;
            else
                me.auras.removeAura(u.aura);
        }
    }

    /// An effect's value with the modifiers of its own index and of all effects (and the class rules': Permafrost).
    package(dmangos.world) int effectMod(const(SpellInfo)* spell, size_t i, int value)
    {
        return spellMod(SpellModOp.allEffects, spell, me.classRules.classEffectMod(spell, i, spellMod(effectOp(i), spell, value)));
    }

    /// `SPELL_EFFECT_DISPEL` by this player at `target` (0: itself) (`dmangos.world.spells.auraapplication.dispel`).
    private void dispelEffect(const(SpellInfo)* spell, size_t i, ulong target, int count)
    {
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.spells.auraapplication : dispel;

        auto caster = Caster.of(me);
        dispel(caster, spell, i, target == 0 ? me.unit : me.map.unit(target), count);
    }

    /**
     * A partial resist by a player of `level` with `resistance` (no level bonus, as a creature has): a share
     * of `damage` resisted (taken off it, and returned); a negative resistance adds to it instead.
     */
    private uint partialResist(ref uint damage, int resistance, uint level)
    {
        import std.random : uniform;
        import dmangos.world.combat : Fighter, partiallyResisted;

        Fighter victim;
        victim.player = true;
        victim.level = level;
        const r = partiallyResisted(damage, resistance, me.player.data.level, victim, false,
            uniform!"[]"(1u, 10000u, me.map.random));
        damage = r.damage;
        return r.resisted;
    }

    /**
     * A resurrection spell at a dead player (or its corpse): it is offered to come back beside this
     * player, with the effect's share (effect 18) or amounts (113: the value its health, the misc value
     * its mana) of health and mana.
     */
    package void resurrectEffect(const(SpellInfo)* spell, size_t i, ulong target, int value, const ref Casting c)
    {
        import dmangos.world.character.corpse : Corpse;
        import dmangos.world.character.player : DeathState;

        ulong owner = target;
        if (c.targets.corpse)
            if (auto corpse = cast(Corpse) me.map.findObject(c.targets.corpse))
                owner = corpse.values.get!CORPSE_FIELD_OWNER;
        auto other = owner == me.player.guid ? null : me.melee.playerOnMap(owner);
        if (other is null || other.player.deathState == DeathState.alive)
            return;
        ref const v = other.player.values;
        uint health, mana;
        if (spell.effect[i] == SpellEffect.resurrectNew)
        {
            health = value > 0 ? value : 0;
            mana = spell.miscValue[i] > 0 ? spell.miscValue[i] : 0;
        }
        else
        {
            const share = value > 0 ? value : 0;
            health = cast(uint)(ulong(v.get!UNIT_FIELD_MAXHEALTH) * share / 100);
            mana = cast(uint)(ulong(v.get!UNIT_FIELD_MAXPOWER1(0)) * share / 100);
        }
        other.death.resurrectRequested(me.player.guid, me.player.data.map, me.player.position, health, mana,
            !spell.noResurrectTimer);
    }

    /// Percent less often its spells miss (`MOD_SPELL_HIT_CHANCE` auras).
    @property float spellHitBonus()
    {
        import dmangos.world.spells.auras : AuraType;

        // (2.4.3's rating, and `MOD_INCREASES_SPELL_PCT_TO_HIT`, 199: Elemental Precision, Arcane Focus's kin)
        return me.player.auras.total(AuraType.modSpellHitChance) + me.player.auras.total(AuraType.modIncreasesSpellPctToHit)
            + me.player.ratingBonus(imported!"dmangos.world.character.stats".CombatRating.hitSpell);
    }

    /// ditto, for `spell`: and its modifiers' (`SPELLMOD_RESIST_MISS_CHANCE`: Arcane Focus, Suppression, Shadow Focus).
    package(dmangos.world) float spellHitBonusOf(const(SpellInfo)* spell)
    {
        return spellHitBonus + spellMod(SpellModOp.resistMissChance, spell, 0);
    }

    /// The crit chance of `spell`: this player's (`spellCrit`) and the spell's modifiers.
    /**
     * The crit chance of `spell` at `victim` (`Unit::RollSpellCritOutcome`): a melee or ranged ability's is its
     * weapon's, a spell's the spell crit; and what the class rules add (Shatter).
     */
    package(dmangos.world) float critChanceOf(const(SpellInfo)* spell, UnitRef victim)
    {
        float chance = spellCritOf(spell);
        if (victim && (spell.casting.dmgClass == DamageClass.melee || spell.casting.dmgClass == DamageClass.ranged))
            chance = critChance(me.player.fighter, victim.fighter, spell.casting.dmgClass == DamageClass.ranged
                ? AttackType.ranged : AttackType.mainHand) + spellMod(SpellModOp.critChance, spell, 0);
        return chance + me.classRules.critBonus(spell, victim);
    }

    /// Whether `spell` is a melee or ranged ability: it crits as its weapon does.
    static bool weaponCrit(const(SpellInfo)* spell)
    {
        return spell.casting.dmgClass == DamageClass.melee || spell.casting.dmgClass == DamageClass.ranged;
    }

    /// A crit's damage (`Caster.critDamage`).
    package(dmangos.world) uint critDamage(const(SpellInfo)* spell, uint damage, uint victimType = 0)
    {
        import dmangos.world.spells.caster : Caster;

        return Caster.of(me).critDamage(spell, damage, victimType);
    }

    package(dmangos.world) float spellCritOf(const(SpellInfo)* spell)
    {
        import dmangos.world.spells.auras : AuraType;

        // And what auras add: to every spell's crit, and to its school's.
        return spellCrit() + spellMod(SpellModOp.critChance, spell, 0) + me.player.auras.total(AuraType.modSpellCritChance)
            + me.player.auras.totalByMiscMask(AuraType.modSpellCritChanceSchool, 1 << spell.casting.school);
    }

    /// The crit chance of this player's spells, from its intellect by class and level (`Player.spellCritFromIntellect`).
    float spellCrit()
    {
        return me.player.spellCritFromIntellect();
    }

    /// The player `target`, if this player may attack it (a duel's opponent); null otherwise.
    package(dmangos.world) typeof(me) enemyPlayer(ulong target)
    {
        if (target == me.player.guid)
            return null;
        auto other = me.melee.playerOnMap(target);
        if (other is null)
            return null;
        return canAttack(me.melee.relatingNow(), other.melee.relatingNow(), env.clientData,
            groups.sameGroup(me.player.guid, other.player.guid)) ? other : null;
    }

    /// Whether effect `i` of the spell picks its targets in an area (around a point, in a cone, the party).
    bool isAreaTarget(const(SpellInfo)* spell, size_t i)
    {
        import std.algorithm.comparison : among;

        if (spell.casting.implicitTargetB[i] == ImplicitTarget.enumUnitsRaidWithinCasterRange && scripts.rule(spell.id).harmsFriendsAround)
            return true;
        with (ImplicitTarget)
            return spell.implicitTargetA[i].among(enemiesAroundSource, enemiesAroundDest, enemiesInCone, enumUnitsEnemyInCone54,
                partyAroundSource, partyInRange, friendsAroundSource, friendsAroundDest, party) != 0
                || spell.casting.implicitTargetB[i].among(enemiesAroundSource, enemiesAroundDest, enemiesInCone,
                enumUnitsEnemyInCone54,
                partyAroundSource, partyInRange, friendsAroundSource, friendsAroundDest) != 0;
    }

    /// Whether this player may hurt the creature with an area or chained spell (alive,
    /// attackable, neutral ones too).
    package bool spellEnemy(Creature creature)
    {
        return creature.alive && creature.ai !is null && canAttack(me.melee.relatingNow(), me.melee.relatingOf(creature), env.clientData);
    }

    /// The nearest living creature within the spell's range (at least 5 yards) of an entry
    /// `spell_script_target` gives the spell; 0 if none.
    private UnitRef scriptTargetNear(const(SpellInfo)* spell, const(uint)[] entries, bool acrossNodes)
    {
        import dmangos.world.spells.scripttargets : namedCreatureRange, nearestNamedCreature;

        return nearestNamedCreature(me.map, me.player.position, namedCreatureRange(*spell, env.clientData),
            entries, 0, acrossNodes, (ulong guid) => me.map.questSpawnVisible(me.player, guid));
    }

    /**
     * The area targets: the enemies (creatures, and players it may fight)
     * within the effect's radius of the caster, of the destination, or in a cone in front (60 degrees
     * to either side); or the party members (and itself) within the radius. Empty for other targets.
     */
    ulong[] areaTargets(const(SpellInfo)* spell, size_t i, const ref SpellTargets targets, bool remoteEnemies = false)
    {
        import std.math : atan2, PI;
        import dmangos.world.spells.scripttargets : excludedAreaTarget;

        const a = spell.implicitTargetA[i], b = spell.casting.implicitTargetB[i];
        ImplicitTarget kind = b != ImplicitTarget.none && isAreaTargetKind(b) ? b : a;
        const raidDamage = b == ImplicitTarget.enumUnitsRaidWithinCasterRange && scripts.rule(spell.id).harmsFriendsAround;
        if (raidDamage) kind = b;
        if (kind == ImplicitTarget.enumUnitsEnemyInCone54)
            kind = ImplicitTarget.enemiesInCone; // the other cone of enemies in front (`TARGET_ENUM_UNITS_ENEMY_IN_CONE_54`)
        if (!isAreaTargetKind(kind) && !raidDamage)
            return null;
        const r = spellMod(SpellModOp.radius, spell, radius(*spell, i, env.clientData));
        if (r <= 0)
            return null;
        Position center = me.player.position;
        if ((kind == ImplicitTarget.enemiesAroundDest || kind == ImplicitTarget.friendsAroundDest)
            && (targets.mask & TargetFlags.destLocation))
            center = Position(targets.dest[0], targets.dest[1], targets.dest[2]);
        else if (kind == ImplicitTarget.enemiesAroundSource && (targets.mask & TargetFlags.sourceLocation))
            center = Position(targets.source[0], targets.source[1], targets.source[2]); // a trap's place
        // The target and its party (Prayer of Fortitude, Arcane Brilliance, Gift of the Wild: `TARGET_UNIT_FRIEND_AND_PARTY`),
        // around it.
        ulong partyOf = me.player.guid;
        if (kind == ImplicitTarget.unitFriendAndParty && targets.unit && targets.unit != me.player.guid)
            if (auto friend = me.map.find(targets.unit))
            {
                partyOf = targets.unit;
                center = friend.character.position;
            }
        import dmangos.world.spells.scripttargets : inSpellCone, spellCone;

        const coneDegrees = spellCone(env.worldData, spell.id);
        bool within(Position p)
        {
            if (p.distanceSq(center) > r * r)
                return false;
            if (kind != ImplicitTarget.enemiesInCone)
                return true;
            auto origin = center;
            origin.orientation = me.player.position.orientation;
            return inSpellCone(origin, p, coneDegrees);
        }

        ulong[] found;
        // The friends about the player and not the player itself (`SpellRule.harmsFriendsAround`).
        if (raidDamage || ((kind == ImplicitTarget.friendsAroundDest || kind == ImplicitTarget.friendsAroundSource) && scripts.rule(spell.id).harmsFriendsAround))
        {
            foreach (who; me.map.near(center, r))
            {
                const guid = who.character.guid;
                if (guid != me.player.guid && who.character.alive && within(who.character.position) && assistable(guid)
                        && (!raidDamage || groups.sameGroup(me.player.guid, guid)))
                    found ~= guid;
            }
            return found;
        }
        with (ImplicitTarget) if (kind == enemiesAroundSource || kind == enemiesAroundDest || kind == enemiesInCone)
        {
            import dmangos.world.spells.scripttargets : unitsInArea;

            const excluded = excludedAreaTarget(spell.id, i, targets.unit);
            // Its enemies there: the creatures it may hurt, and the players it may fight (a duel's, an enemy faction's).
            bool enemy(UnitRef u)
            {
                if (u.kind == UnitKind.creature)
                    return spellEnemy(u.creature);
                auto other = enemyPlayer(u.combatGuid);
                return other !is null && other.player.alive;
            }
            auto coneFrom = center;
            coneFrom.orientation = me.player.position.orientation;
            found = unitsInArea(me.map, center, r, kind == ImplicitTarget.enemiesInCone, coneDegrees, coneFrom, excluded,
                &enemy);
            if (remoteEnemies)
                foreach (object; me.map.objectsNear(center, r))
                {
                    auto replica = cast(Replica) object;
                    if (object.guid != excluded && remoteEnemy(replica) && within(replica.position))
                        found ~= replica.guid;
                }
            import dmangos.world.spells.scripttargets : mostAffected;

            return mostAffected(me.map, found, spell.casting.maxAffectedTargets, targets.unit, center);
        }
        // The party (or every friend, here the party too) within the radius, itself included: in a raid, its own
        // subgroup's (`Spell::SetTargetMap`'s party targets).
        found ~= partyOf;
        if (auto group = groups.of(partyOf))
        {
            const subGroup = group.subGroupOf(partyOf);
            foreach (ref slot; group.members)
                if (slot.guid != partyOf && slot.subGroup == subGroup)
                    if (auto member = me.map.find(slot.guid))
                        if (within(member.character.position))
                            found ~= slot.guid;
        }
        return found;
    }

    static bool isAreaTargetKind(uint kind)
    {
        import std.algorithm.comparison : among;

        with (ImplicitTarget)
            return kind.among(enemiesAroundSource, enemiesAroundDest, enemiesInCone, enumUnitsEnemyInCone54,
                partyAroundSource, partyInRange, friendsAroundSource, friendsAroundDest, party, unitFriendAndParty) != 0;
    }

    /// Whether this player may help `guid` with a spell: a unit here it may not attack.
    /// What refuses a cast the caster begins for what it is now: held (`crowdControlRefusal`), mounted, Cannibalize
    /// with no corpse near; `SpellCastResult.ok` if nothing does.
    private SpellCastResult casterRefusal(const(SpellInfo)* spell)
    {
        enum uint cannibalize = 20577;
        const held = crowdControlRefusal(spell);
        if (held != SpellCastResult.ok)
            return held;
        const riding = me.mounting.mountedCastRefusal(spell, false); // "You are mounted" (`dmangos.world.character.mounting`)
        if (riding != SpellCastResult.ok)
            return riding;
        if (spell.id == cannibalize && !edibleCorpseNear(range(*spell, env.clientData)[1]))
            return SpellCastResult.noEdibleCorpses;
        if (!me.auras.areaAllows(spell.id, &me.npcs.conditionMet)) // a spell of other areas (`area_spell`)
            return SpellCastResult.incorrectArea;
        // 2.4.3: a flying mount or Flight Form (`SPELL_ATTR_EX4_ONLY_FLYING_AREAS`) only where The Burning Crusade's
        // continent is (CMaNGOS-tbc `GetSpellAllowedInLocationError`: the zone's content map, of addon 1, a continent)
        static if (imported!"dmangos.clientversion".isTbc)
            if ((spell.casting.attributesEx4 & onlyFlyingAreas) && !flyingAllowedHere())
                return SpellCastResult.requiresArea;
        // 3.3.5a: and not in an area flagged no-fly (0x20000000: Dalaran's city, Wintergrasp; the flag's meaning, the
        // cores' estimate). Who flies in is warned and set down there (`Restricted Flight Area`), not grounded at once.
        static if (imported!"dmangos.clientversion".isWotlk)
            if (spell.casting.attributesEx4 & onlyFlyingAreas)
                if (const area = env.clientData.areas.lookup(me.player.area))
                    if (area.flags & 0x2000_0000)
                        return SpellCastResult.requiresArea;
        return SpellCastResult.ok;
    }

    /**
     * The global cooldown `spell` starts. Patch 2.4.0: "Spell haste now reduces the global cooldown on spells, down to
     * a minimum of 1 second": a spell's (of the magic damage class, not a weapon's or an ability's) by the player's
     * casting speed.
     */
    private int globalCooldownMs(const(SpellInfo)* spell)
    {
        // (3.3.5a's `SPELLMOD_GLOBAL_COOLDOWN`, 21: Cat Form's Feline Grace, 1.12's old casting time op)
        static if (imported!"dmangos.clientversion".isWotlk)
            const base = spellMod(SpellModOp.globalCooldown, spell, cast(int) spell.casting.startRecoveryTime);
        else
            const base = cast(int) spell.casting.startRecoveryTime;
        static if (imported!"dmangos.clientversion".isTbc)
            if (spell.casting.dmgClass == DamageClass.magic)
            {
                const hasted = cast(int)(base * me.player.castSpeedFactor());
                return hasted < 1000 ? (base < 1000 ? base : 1000) : hasted;
            }
        return base;
    }

    /// `SPELL_ATTR_EX4_ONLY_FLYING_AREAS`: a flying mount's, Flight Form's.
    package(dmangos.world) enum uint onlyFlyingAreas = 0x04000000;

    /// 2.4.3: whether the player is where one may fly: on The Burning Crusade's continent (its zone's content map).
    package(dmangos.world) bool flyingAllowedHere()
    {
        const where = env.clientData.contentMap(me.player.data.map, me.player.data.zone);
        const entry = env.clientData.maps.lookup(where);
        // 3.3.5a: Northrend only with Cold Weather Flying (54197) (patch 3.0.2; TrinityCore 3.3.5 `IsKnowHowFlyIn`)
        static if (imported!"dmangos.clientversion".isWotlk)
        {
            enum uint northrend = 571, coldWeatherFlying = 54_197;
            if (where == northrend && !me.player.knowsSpell(coldWeatherFlying))
                return false;
        }
        return entry !is null && entry.expansion >= 1 && imported!"dmangos.world.data.clientdata".isContinentMap(where);
    }

    /**
     * Cannibalize's corpse (its tooltip: "Only works on Humanoid or Undead corpses within 5 yds"): a dead humanoid or
     * undead creature, a dead player or a player's corpse, within `reach`, not one the caster may help (CMaNGOS's
     * `CannibalizeObjectCheck`: no friend's; a corpse whose player is not here counts).
     */
    private bool edibleCorpseNear(float reach)
    {
        import dmangos.world.character.corpse : Corpse;

        enum uint undead = 6, humanoid = 7;
        const at = me.player.position;
        foreach (creature; me.map.creaturesNear(at, reach))
            if (!creature.alive && (creature.template_.creatureType == undead || creature.template_.creatureType == humanoid)
                    && !assistableBody(creature.guid))
                return true;
        foreach (other; me.map.playersNear(at, reach))
            if (!other.alive && other.combatGuid != me.player.guid && !assistableBody(other.combatGuid))
                return true;
        foreach (object; me.map.objectsNear(at, reach))
            if (auto corpse = cast(Corpse) object)
                if (corpse.owner != me.player.guid && !assistableBody(corpse.owner))
                    return true;
        return false;
    }

    /// Whether the caster may help `guid`, dead or not (`assistable` asks a live one); false if it is not here.
    private bool assistableBody(ulong guid)
    {
        auto unit = me.map.unit(guid);
        return unit && !canAttack(me.melee.relatingNow(), unit.relating(), env.clientData,
            groups.sameGroup(me.player.guid, guid));
    }

    private bool assistable(ulong guid)
    {
        auto unit = me.map.unit(guid);
        return unit && unit.alive && !canAttack(me.melee.relatingNow(), unit.relating(), env.clientData,
            groups.sameGroup(me.player.guid, guid));
    }

    private bool remoteEnemy(Replica target)
    {
        if (target is null || target.owner == env.node
            || (target.fields.type != TypeId.player && target.fields.type != TypeId.unit))
            return false;
        if (target.fields.type == TypeId.player && (players.onlinePlayer(target.guid) !is null || me.dueling.duelingWith(target.guid)))
            return false;
        const other = target.unitRelations(env.clientData);
        return other.alive && canAttack(me.melee.relatingNow(), other, env.clientData,
            groups.sameGroup(me.player.guid, target.guid));
    }

    private static struct SpellJump
    {
        ulong target;
        Position position;
        ushort peer;
    }

    /// From `first`, jump to the most injured eligible player (or pet of one) within reach of the previous target.
    SpellJump[] friendlyChainTargets(ulong first, uint count, Group group)
    {
        import dmangos.world.spells.damage : spellJumpRadius;

        const initial = me.map.unit(first);
        if (!initial)
            return null;
        SpellJump[] chain = [SpellJump(first, initial.position)];
        bool[ulong] taken = [first: true];
        const caster = me.melee.relatingNow();
        foreach (_; 0 .. count)
        {
            const at = chain[$ - 1].position;
            SpellJump next;
            uint largestDeficit;
            void consider(SpellJump candidate, uint deficit)
            {
                if (deficit > largestDeficit)
                {
                    largestDeficit = deficit;
                    next = candidate;
                }
            }
            foreach (other; me.map.playersNear(at, spellJumpRadius))
            {
                const guid = other.combatGuid;
                if (guid in taken || (group !is null && !group.isMember(guid)) || !assistable(guid))
                    continue;
                consider(SpellJump(guid, other.position), other.session.player.missingHealth);
            }
            // The pets of those it may jump to, as they are (audit 2026-12-01, R08).
            foreach (creature; me.map.creaturesNear(at, spellJumpRadius))
            {
                const owner = creature.petOwner;
                if (!owner || !creature.alive || creature.guid in taken || (group !is null && !group.isMember(owner))
                        || !assistable(owner) || !assistable(creature.guid))
                    continue;
                const most = creature.values.get!UNIT_FIELD_MAXHEALTH, left = creature.values.get!UNIT_FIELD_HEALTH;
                consider(SpellJump(creature.guid, creature.position), most > left ? most - left : 0);
            }
            if (group !is null && cluster.sendPartyHeal !is null)
                foreach (object; me.map.objectsNear(at, spellJumpRadius))
                {
                    auto replica = cast(Replica) object;
                    if (replica is null || replica.owner == env.node || replica.fields.type != TypeId.player)
                        continue;
                    const guid = replica.guid;
                    if (guid in taken || !group.isMember(guid) || players.onlinePlayer(guid) !is null || me.dueling.duelingWith(guid))
                        continue;
                    if (!canAttack(caster, replica.playerRelations(env.clientData), env.clientData, true))
                        consider(SpellJump(guid, replica.position, replica.owner), replica.missingHealth);
                }
            if (!next.target)
                break;
            chain ~= next;
            taken[next.target] = true;
        }
        return chain;
    }

    /// The targets effect `i` of `spell` jumps to, its first one too: its `EffectChainTarget` with the player's
    /// `SPELLMOD_JUMP_TARGETS` (Glyph of Chain Lightning's one more).
    private int jumpsOf(const(SpellInfo)* spell, size_t i)
    {
        return spellMod(SpellModOp.jumpTargets, spell, cast(int) spell.casting.chainTarget[i]);
    }

    /**
     * Pick the closest eligible enemy to the last target, sharing the count across nodes: creatures and players here
     * (Cleave's and Multi-Shot's second target a player too: audit 2026-12-01, R01), and with `elsewhere` (a magic
     * chain, which can go on across nodes: Chain Lightning) players other nodes simulate.
     */
    SpellJump[] chainTargets(ulong first, uint count, bool elsewhere)
    {
        import dmangos.world.spells.damage : spellJumpRadius;

        const initial = me.map.unit(first);
        if (!initial)
            return null;
        SpellJump[] chain = [SpellJump(first, initial.position)];
        bool[ulong] taken = [first: true];
        foreach (_; 0 .. count)
        {
            const at = chain[$ - 1].position;
            SpellJump next;
            float best = spellJumpRadius ^^ 2;
            void consider(ulong guid, Position p, ushort peer = 0)
            {
                const d = p.distanceSq(at);
                if (d <= best && guid !in taken)
                {
                    best = d;
                    next = SpellJump(guid, p, peer);
                }
            }
            foreach (creature; me.map.creaturesNear(at, spellJumpRadius))
                if (spellEnemy(creature))
                    consider(creature.guid, creature.position);
            foreach (other; me.map.playersNear(at, spellJumpRadius))
                if (other.alive && !other.session.transferring && enemyPlayer(other.combatGuid) !is null)
                    consider(other.combatGuid, other.position);
            if (elsewhere)
            {
                if (cluster.sendAreaDamage !is null)
                    foreach (object; me.map.objectsNear(at, spellJumpRadius))
                    {
                        auto replica = cast(Replica) object;
                        if (remoteEnemy(replica))
                            consider(replica.guid, replica.position, replica.owner);
                    }
            }
            if (!next.target)
                break;
            chain ~= next;
            taken[next.target] = true;
        }
        return chain;
    }

    /// A school's damage to a player (`dmangos.world.spells.damage.spellDamage`). Returns the damage dealt.
    package uint spellDamageToPlayer(const(SpellInfo)* spell, typeof(me) other, uint damage, bool withBonus = true,
        int modOp = -1)
    {
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.spells.damage : SpellDamage;
        static import dmangos.world.spells.damage;

        auto caster = Caster.of(me);
        return dmangos.world.spells.damage.spellDamage(caster, spell, other.unit, damage, spell.casting.school,
            SpellDamage(withBonus, modOp));
    }

    /// The damage bonus of a direct spell (`dmangos.world.spells.damage.spellDamageBonus`).
    package(dmangos.world) uint spellDamageBonus(const(SpellInfo)* spell, uint school)
    {
        import dmangos.world.spells.caster : Caster;
        static import dmangos.world.spells.damage;

        auto caster = Caster.of(me);
        return dmangos.world.spells.damage.spellDamageBonus(caster, spell, school);
    }


    /// Spell power for the schools in the mask.
    package(dmangos.world) int spellPower(uint schoolMask)
    {
        import dmangos.world.spells.power : damagePower;
        return damagePower(me.player.stats, me.player.values, me.player.auras, cast(int) schoolMask);
    }

    /// The caster's bonus to healing.
    package(dmangos.world) int healingPower()
    {
        static import dmangos.world.spells.power;
        return dmangos.world.spells.power.healingPower(me.player.stats, me.player.values, me.player.auras);
    }

    /// A target's resistance to `school` as this caster's spells meet it (`Caster.targetResistance`).
    package(dmangos.world) int targetResistance(int resistance, uint school)
    {
        import dmangos.world.spells.caster : Caster;

        return Caster.of(me).targetResistance(resistance, school);
    }

    /// The healing bonus (`dmangos.world.spells.damage.healingBonus`).
    package(dmangos.world) uint healingBonus(const(SpellInfo)* spell)
    {
        import dmangos.world.spells.caster : Caster;
        static import dmangos.world.spells.damage;

        auto caster = Caster.of(me);
        return dmangos.world.spells.damage.healingBonus(caster, spell);
    }

    /**
     * `damage` with what auras make of it: the caster's for its school and the victim's creature type
     * (`MOD_DAMAGE_PERCENT_DONE`, `MOD_DAMAGE_DONE_VERSUS`), the victim's for the school (`taken`).
     */
    package uint spellDamageFactors(uint damage, uint school, uint victimType, const ref float[7] taken,
        const ref int[7] takenFlat)
    {
        import dmangos.world.combat : creatureTypes;

        if (school >= 7)
            return damage;
        const mods = &me.player.damageMods;
        const versus = victimType < creatureTypes ? mods.versus[victimType] : 1;
        const total = (damage * mods.school[school] * versus + takenFlat[school]) * taken[school];
        return total > 0 ? cast(uint) total : 0;
    }

    /// The crit chance more of a spell of `school` at the bearer of `auras` (`dmangos.world.spells.damage.spellCritTaken`).
    package(dmangos.world) static float spellCritTaken(A)(const ref A auras, uint school)
    {
        static import dmangos.world.spells.damage;

        return dmangos.world.spells.damage.spellCritTaken(auras, school);
    }

    /// A school's damage to a creature (`dmangos.world.spells.damage.spellDamage`; `periodic`: a persistent area's
    /// tick). Returns the damage dealt.
    package(dmangos.world) uint spellDamage(const(SpellInfo)* spell, Creature victim, uint damage, uint school, bool withBonus = true,
        int modOp = -1, bool periodic = false)
    {
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.spells.damage : SpellDamage;
        static import dmangos.world.spells.damage;

        auto caster = Caster.of(me);
        return dmangos.world.spells.damage.spellDamage(caster, spell, me.map.unitOf(victim), damage, school,
            SpellDamage(withBonus, modOp, periodic));
    }

    /**
     * Weapon damage: the weapon's damage, plus the effect's bonus (or times its percentage),
     * less armor; a crit is double (the melee crit chance); a block takes off what the shield stops.
     */
    package void weaponSpellDamage(const(SpellInfo)* spell, size_t i, UnitRef victim, int value)
    {
        // Only the first weapon damage effect deals the damage; the others add to it.
        foreach (j; 0 .. i)
            if (isWeaponDamage(spell.effect[j]))
                return;
        const mine = me.player.fighter, it = victim.fighter;
        const type = spell.casting.dmgClass == DamageClass.ranged || spell.usesRangedSlot
            ? AttackType.ranged : AttackType.mainHand;
        float damage = weaponDamage(mine, type, me.map.random);
        // A ranged attack's attack power against a marked victim (Hunter's Mark: `RANGED_ATTACK_POWER_ATTACKER_BONUS`),
        // at the weapon's speed as attack power counts (CMaNGOS's `MeleeDamageBonusDone`).
        if (type == AttackType.ranged)
            damage += me.effects.rangedAttackerBonus(victim) / 14.0f * me.player.stats.attackTime[AttackType.ranged] / 1000;
        float percent = 100, fixed = 0;
        foreach (j; i .. 3)
        {
            const v = j == i ? value : effectMod(spell, j, effectValue(*spell, j, me.player.data.level, uniform01(me.map.random)));
            if (spell.effect[j] == SpellEffect.weaponPercentDamage)
                percent = v;
            else if (isWeaponDamage(spell.effect[j]))
                fixed += v;
        }
        // The fixed bonus is by the weapon percentage too, but Ambush's by its own (`EffectWeaponDmg`).
        const bonusFactor = me.classRules.weaponBonusFactor(spell);
        damage = damage * percent / 100 + fixed * (bonusFactor ? bonusFactor : percent / 100);
        // The ability's damage modifiers (Aggression, Opportunity: "increases the damage of your Sinister Strike"),
        // then what the auras of both make of a blow of its school, as of a swing (Enrage's more, Hemorrhage's).
        const school = spell.casting.school;
        damage = spellMod(SpellModOp.damage, spell, damage);
        {
            import dmangos.world.combat : damageFactor;

            damage *= damageFactor(mine, it, type, school);
            static if (imported!"dmangos.clientversion".isTbc && !imported!"dmangos.clientversion".isWotlk) // Mangle
                damage *= victim.auraSet is null ? 1 : victim.auraSet.mangleFactor(*spell);
            if (school < 7 && it.damageTakenFlat[school])
                damage = max(0.0f, damage + it.damageTakenFlat[school] * it.damageTaken[school]);
        }
        // Armor takes off a physical strike's, not a holy one's (Seal of Command's: its spell's school).
        if (school == 0)
            damage = armorReducedDamage(mine.level, armorAgainst(mine, it), damage);
        // Its crit chance with the ability's modifiers (Improved Backstab, Cold Blood), its bonus with theirs (Impale).
        bool crit;
        if (uniform01(me.map.random) * 100 < critChanceOf(spell, victim))
        {
            crit = true;
            damage = critDamage(spell, cast(uint) damage, it.creatureType);
        }
        uint blocked;
        if (uniform01(me.map.random) * 100 < blockChance(it, mine, type))
            blocked = 0; // creatures carry no shield values yet
        uint total = damage > 0 ? cast(uint) damage : 0;
        const absorbed = victim.absorb(school, total);
        me.map.sendToWatchers(me, nonMeleeDamageLog(target: victim.combatGuid, attacker: me.player.guid,
            spell.id, total, school, absorbed, 0, false, blocked, crit), true);
        me.melee.enterCombatFor(me.melee.combatLinger);
        final switch (victim.kind)
        {
        case UnitKind.none:
            break;
        case UnitKind.creature:
            spellAttacked(victim.creature, total, false, school);
            break;
        case UnitKind.player:
            import dmangos.world.combat.unit : Blow, dealDamage;

            if (victim.alive)
                dealDamage(me.unit, victim, total, Blow.spell(school, crit));
            break;
        }
        spellHitProcs(spell, victim, crit, total, cast(ubyte) type);
    }

    /**
     * A harmful spell that deals no damage of its own (Counterspell, Polymorph, a curse, a damage over time as it
     * lands) reached the enemies `landed`: its caster's procs on each (Improved Counterspell's silence, Blackout); a
     * damaging one's are its hits' (`spellHitProcs`). They proc as on no damage (`ProcHit.damaging`).
     */
    private void harmlessHitProcs(const(SpellInfo)* spell, const(ulong)[] landed)
    {
        import dmangos.world.spells.procs : ProcEx, ProcHit, spellProcFlags;

        foreach (i; 0 .. 3)
            if (dealsDamage(spell.effect[i]))
                return;
        foreach (guid; landed)
        {
            if (guid == me.player.guid)
                continue;
            auto victim = me.map.unit(guid);
            if (!victim || !victim.alive || !me.classRules.hostileTo(victim))
                continue;
            me.auras.procAuras(spellProcFlags(*spell, false, false), victim, ProcHit(spell, ProcEx.normalHit, 0, 0, false));
        }
    }

    /// This player's damaging spell (`spell`) hit `victim` for `damage`: its procs and the victim's
    /// (`dmangos.world.spells.procs`, `victimAuraProcs`).
    package void spellHitProcs(const(SpellInfo)* spell, UnitRef victim, bool crit, uint damage, ubyte hand = 0)
    {
        import dmangos.world.spells.procs : ProcEx, ProcHit, spellProcFlags;

        if (!victim || !victim.alive)
            return;
        const hit = ProcHit(spell, crit ? ProcEx.criticalHit : ProcEx.normalHit, damage, hand, damage != 0);
        const flags = spellProcFlags(*spell, false, false);
        me.auras.procAuras(flags, victim, hit);
        if (victim.alive)
            me.classRules.victimAuraProcs(victim, flags, hit);
    }

    /**
     * This player's helpful `spell`, which deals no damage nor healing (a buff, a stance: Berserker Rage), landed on
     * `landed`: its procs of its kind as a hit of nothing (Improved Berserker Rage's rage). Those that ask for damage
     * do not take it (`effectProcsOn`); a harmful one's are `harmlessHitProcs`, a damaging one's its hits'.
     */
    private void landedWithoutDamageProcs(const(SpellInfo)* spell, bool triggered, const(ulong)[] landed)
    {
        import dmangos.world.spells.procs : ProcEx, ProcHit, spellProcFlags;

        if (triggered)
            return;
        foreach (i; 0 .. 3)
            if (dealsDamage(spell.effect[i]) || spell.effect[i] == SpellEffect.heal) // a heal's: its own path
                return;
        foreach (target; landed)
        {
            auto other = target == me.player.guid ? me.unit : me.map.unit(target);
            if (target != me.player.guid && other && me.classRules.hostileTo(other))
                continue; // a harmful one's: `harmlessHitProcs`
            me.auras.procAuras(spellProcFlags(*spell, true, false), other, ProcHit(spell, ProcEx.normalHit, 0, 0, false));
        }
    }

    /// A creature hit (or missed) by this player's spell, or its aura's tick: it fights back, takes the
    /// damage, and may die (`dmangos.world.combat.unit.dealDamage`). The threat is less or more by `spell`'s modifiers
    /// (`SPELLMOD_THREAT`: Shadow Affinity).
    void spellAttacked(Creature victim, uint damage, bool tick = false, uint school = 0, const(SpellInfo)* spell = null)
    {
        import dmangos.world.combat.unit : Blow, dealDamage;

        if (!victim.alive)
            return;
        me.melee.enterCombatFor(me.melee.combatLinger);
        auto blow = tick ? Blow.periodic(school) : Blow.spell(school);
        if (spell !is null)
            blow.threat = threatFactor(spell);
        dealDamage(me.unit, me.map.unitOf(victim), damage, blow);
    }

    /// A heal of `target` (`dmangos.world.spells.damage.spellHeal`).
    private void heal(const(SpellInfo)* spell, ulong target, int value)
    {
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.spells.damage : spellHeal;

        auto caster = Caster.of(me);
        spellHeal(caster, spell, me.map.unit(target), value);
    }


    /// The player's companion (a mini-pet: `SUMMON_CRITTER`), if out; 0 if none.
    package(dmangos.world) ulong companion;
    /// Far Sight's or Eagle Eye's spot, while the player sees from it; 0 if none.
    ulong farSightSpot;

    /**
     * `SUMMON_CRITTER` (CMaNGOS's `EffectSummonCritter`): the effect's creature beside the player, of its faction,
     * passive, immune to players and creatures, following it, for the spell's time (none: until sent away). The
     * same companion again sends it away; another takes its place.
     */
    package void summonCompanion(const(SpellInfo)* spell, size_t i)
    {
        import std.math : PI;
        import dmangos.scripting.api : EntityRef, Reaction;
        import dmangos.world.creatures.creature : TempSpawnType;
        import dmangos.world.core.defines : UnitFlags;
        import dmangos.world.objects.movement : Position;
        import dmangos.world.spells.casting : duration;
        import dmangos.world.objects.updatefields;

        const entry = cast(uint) spell.miscValue[i];
        if (entry == 0)
            return;
        if (auto old = companion ? cast(Creature) me.map.findObject(companion) : null)
        {
            const same = old.template_.entry == entry;
            dismissCompanion();
            if (same)
                return;
        }
        const ms = duration(*spell, env.clientData, me.player.data.level);
        auto critter = context.summonCreature(me.map, entry, Position.init, ms > 0 ? TempSpawnType.timed : TempSpawnType.manual,
            ms > 0 ? ms : 0, me.player.guid);
        if (critter is null)
            return;
        companion = critter.guid;
        const faction = me.player.values.get!UNIT_FIELD_FACTIONTEMPLATE;
        critter.factionTemplate = env.clientData.factionTemplates.lookup(faction);
        critter.values.set!UNIT_FIELD_FACTIONTEMPLATE(faction);
        critter.values.set!UNIT_FIELD_SUMMONEDBY(me.player.guid);
        critter.values.set!UNIT_FIELD_CREATEDBY(me.player.guid);
        critter.values.set!UNIT_CREATED_BY_SPELL(spell.id);
        critter.values.set!UNIT_FIELD_FLAGS(critter.values.get!UNIT_FIELD_FLAGS | UnitFlags.immuneToPlayer
            | UnitFlags.immuneToNpc);
        critter.ai.bind(me.map);
        critter.ai.hostReactState(Reaction.passive);
        critter.ai.hostFollow(EntityRef(me.player.guid), 2, PI / 2);
        me.map.flushCreature(critter);
    }

    /// 3.3.5a: the player sends its companion away (its portrait's menu; TrinityCore 3.3.5 `HandleDismissCritter`).
    @Handles(Opcode.CMSG_DISMISS_CRITTER, WorldState.inWorld)
    void handleDismissCritter(const imported!"dmangos.world.session.packets".ClientGuid request)
    {
        if (request.guid && request.guid == companion)
            dismissCompanion();
    }

    /**
     * 3.3.5a: the client asks how a mirror image looks (it has `UNIT_FLAG2_MIRROR_IMAGE`): as the player it mirrors,
     * its looks and its worn items (a hidden helm or cloak not), or its own model alone.
     */
    @Handles(Opcode.CMSG_GET_MIRRORIMAGE_DATA, WorldState.inWorld)
    void handleMirrorImageData(const imported!"dmangos.world.session.packets".ClientGuid request)
    {
        static if (imported!"dmangos.clientversion".isWotlk)
        {
            import dmangos.protocol.mirrorimage : MirrorLooks, mirroredSlots, mirrorImageData;
            import dmangos.world.character.charenum : PlayerFlags;
            import dmangos.world.creatures.creature : Creature;

            auto image = cast(Creature) me.map.findObject(request.guid);
            if (image is null)
                return;
            MirrorLooks looks = {display: image.values.get!UNIT_FIELD_DISPLAYID};
            auto mirrored = me.map.unit(image.mirrored);
            if (mirrored.session !is null && mirrored.session.player !is null)
            {
                const v = &mirrored.session.player.values;
                looks.race = v.getByte!UNIT_FIELD_BYTES_0(0);
                looks.classId = v.getByte!UNIT_FIELD_BYTES_0(1);
                looks.gender = v.getByte!UNIT_FIELD_BYTES_0(2);
                looks.skin = v.getByte!PLAYER_BYTES(0);
                looks.face = v.getByte!PLAYER_BYTES(1);
                looks.hairStyle = v.getByte!PLAYER_BYTES(2);
                looks.hairColor = v.getByte!PLAYER_BYTES(3);
                looks.facialHair = v.getByte!PLAYER_BYTES_2(0);
                looks.guild = v.get!PLAYER_GUILDID;
                const flags = v.get!PLAYER_FLAGS;
                foreach (n, slot; mirroredSlots)
                {
                    if ((slot == 0 && (flags & PlayerFlags.hideHelm)) || (slot == 14 && (flags & PlayerFlags.hideCloak)))
                        continue;
                    if (const item = (*v)[PLAYER_VISIBLE_ITEM_1_ENTRYID + slot * visibleItemStride] in env.worldData.items)
                        looks.items[n] = item.displayId;
                }
            }
            me.deliver(mirrorImageData(image.guid, looks));
        }
    }

    /// The companion goes (sent away, or its owner left the map or the world).
    package(dmangos.world) void dismissCompanion()
    {
        if (companion == 0)
            return;
        if (me.map !is null && me.map.findObject(companion) !is null)
            me.map.removeObject(companion);
        companion = 0;
    }

    /// 2.4.3's implicit target 65, behind the target (Shadowstep).
    private enum uint behindTarget = 65;

    /// A teleport: to the home bind (the hearthstone), or where the client chose; behind the target (Shadowstep).
    package void teleportUnits(const(SpellInfo)* spell, size_t i, ref Casting c)
    {
        const b = spell.casting.implicitTargetB[i];
        if (b == ImplicitTarget.homeBind || spell.implicitTargetA[i] == ImplicitTarget.homeBind)
        {
            const home = me.player.data.homeBind;
            me.travel.commandTeleport(home.map, Position(home.x, home.y, home.z, me.player.position.orientation));
        }
        else if (b == ImplicitTarget.database || spell.implicitTargetA[i] == ImplicitTarget.database)
        {
            // The spell's own place (`spell_target_position`): a mage's teleports, a portal's.
            if (const to = spell.id in env.worldData.spellTargets)
                me.travel.commandTeleport(to.map, to.at);
            else
                info!"%s: spell %s teleports to a place `spell_target_position` does not have"(me.remoteAddress, spell.id);
        }
        else if (cast(uint) b == behindTarget && c.targets.unit && c.targets.unit != me.player.guid)
        {
            // 2.4.3's TARGET_LOCATION_CASTER_TARGET_BEHIND (65: Shadowstep): just behind its target, facing it
            import std.math : cos, sin;

            auto other = me.map.unit(c.targets.unit);
            if (!other)
                return;
            enum float behind = 1.5f;
            const at = other.position;
            me.travel.commandTeleport(me.player.data.map, Position(at.x - behind * cos(at.orientation),
                at.y - behind * sin(at.orientation), at.z, at.orientation));
        }
        else if (c.targets.mask & TargetFlags.destLocation)
            me.travel.commandTeleport(me.player.data.map, Position(c.targets.dest[0], c.targets.dest[1], c.targets.dest[2],
                me.player.position.orientation));
        else
            info!"%s: spell %s teleports to a target not done yet (%s)"(me.remoteAddress, spell.id, b);
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

version (unittest)
{
    import dmangos.world.spells : SpellInfo;

    /// A spell for tests: one effect at one implicit target, instant unless `castIndex` names a cast time.
    SpellInfo testSpell(uint id, uint effect, uint target, int value, uint castIndex = 0)
    {
        SpellInfo s;
        s.id = id;
        s.effect[0] = cast(SpellEffect) effect; // the tests give raw ids, as the data does
        s.implicitTargetA[0] = cast(ImplicitTarget) target;
        s.basePoints[0] = value - 1;
        s.baseDice[0] = 1;
        s.casting.castingTimeIndex = castIndex;
        s.casting.rangeIndex = 1;
        s.casting.dmgClass = DamageClass.magic;
        return s;
    }
}

// Instant area damage shares its target cap across nodes and validates each remote hit at delivery.
unittest
{
    import core.time : MonoTime;
    import std.algorithm.searching : count;
    import dmangos.bytes : ByteWriter, floatBits;
    import dmangos.cluster.protocol : AreaDamage;
    import dmangos.dbc : buildDbc;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.data.clientdata : chrRacesFormat, factionTemplateFormat, spellRadiusFormat;
    import dmangos.world.core.defines : Power;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : Player;
    import dmangos.world.character.playercreate : NewSpell;
    import dmangos.world.combat.pvp : pvpFlagMs;
    import dmangos.world.cluster.replication : encodePlayerState;
    import dmangos.world.spells.casting;
    import dmangos.protocol.spell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto origin = newCreationContext(db), owner = newCreationContext(db);
    origin.nodeId = 1;
    owner.nodeId = 2;
    auto now = MonoTime.currTime;
    origin.clock = owner.clock = () => now;
    enum uint blast = 55008, protection = 55009, shield = 55010, school = 6, cost = 12;
    uint[chrRacesFormat.length] human, orc;
    human[0] = raceHuman;
    human[2] = human[8] = 7; // faction template and team
    orc[0] = raceOrc;
    orc[2] = orc[8] = 1;
    foreach (node; [origin, owner])
    {
        node.client.races = typeof(node.client.races).parse(buildDbc(chrRacesFormat, [human[], orc[]]), "ChrRaces.dbc");
        node.client.factionTemplates = typeof(node.client.factionTemplates).parse(buildDbc(factionTemplateFormat,
            [[7u, 1, 0, 2, 2, 4, 0, 0, 0, 0, 0, 0, 0, 0], [1u, 2, 0, 4, 4, 2, 0, 0, 0, 0, 0, 0, 0, 0]]),
            "FactionTemplate.dbc");
        const float radius = 20;
        uint[spellRadiusFormat.length] radiusRow;
        radiusRow[0] = 1;
        radiusRow[1] = floatBits(radius);
        node.client.spellRadii = typeof(node.client.spellRadii).parse(buildDbc(spellRadiusFormat, [radiusRow[]]),
            "SpellRadius.dbc");
        auto attack = testSpell(blast, SpellEffect.schoolDamage, ImplicitTarget.casterSource, 30);
        attack.casting.implicitTargetB[0] = ImplicitTarget.enemiesAroundSource;
        attack.casting.radiusIndex[0] = 1;
        attack.casting.maxAffectedTargets = 6;
        attack.casting.powerType = Power.mana;
        attack.casting.manaCost = cost;
        attack.casting.school = school;
        attack.casting.attributesEx3 |= spellAttrEx3AlwaysHit;
        attack.attributesEx2 |= spellAttrEx2CantCrit;
        attack.recoveryTime = 5_000;
        node.data.spells.spells[blast] = attack;
        auto penalty = testSpell(protection, SpellEffect.applyAura, ImplicitTarget.caster, -50);
        penalty.casting.applyAuraName[0] = AuraType.modDamagePercentTaken;
        penalty.miscValue[0] = 1 << school;
        node.data.spells.spells[protection] = penalty;
        auto immunity = testSpell(shield, SpellEffect.applyAura, ImplicitTarget.caster, 0);
        immunity.casting.applyAuraName[0] = AuraType.schoolImmunity;
        immunity.miscValue[0] = 1 << school;
        node.data.spells.spells[shield] = immunity;
    }
    const center = Position(100, 100, 40);
    auto caster = loggedIn(origin, db, 7, "Anduin", center, characterLevel: 20, setup: (ref c) {
        c.classId = classMage;
        c.power[Power.mana] = 80;
        c.spells = [NewSpell(blast, true)];
    });
    auto mage = cast(Player) caster.session.character;
    owner.map(0).replicaCreated(1, cellKeyAt(center.x, center.y), mage.guid, encodePlayerState(mage, 0));
    auto local_ = loggedIn(origin, db, 8, "Thrall", Position(center.x + 8, center.y, center.z),
        race: raceOrc, characterLevel: 20);
    auto localPlayer = cast(Player) local_.session.character;
    localPlayer.values.set!UNIT_FIELD_MAXHEALTH(100u);
    localPlayer.values.set!UNIT_FIELD_HEALTH(80u);
    local_.write(Opcode.CMSG_TOGGLE_PVP, [ubyte(1)]);

    TestClient[ulong] targets;
    const string[] names = ["Durotan", "Orgrim", "Garrosh", "Eitrigg", "Nazgrel", "Rexxar", "Grom", "Jaina", "Saurfang"];
    foreach (i, float distance; [2, 3, 4, 5, 6, 12, 30, 1, 1])
    {
        const guid = cast(uint)(i + 9);
        const p = Position(center.x + distance, center.y, center.z);
        auto target = loggedIn(owner, db, guid, names[i], p, race: guid == 16 ? raceHuman : raceOrc,
            characterLevel: 20);
        auto player = cast(Player) target.session.character;
        player.values.set!UNIT_FIELD_MAXHEALTH(100u);
        player.values.set!UNIT_FIELD_HEALTH(guid == 10 ? 20u : 80u);
        if (guid != 17)
            target.write(Opcode.CMSG_TOGGLE_PVP, [ubyte(1)]);
        origin.map(0).replicaCreated(2, cellKeyAt(p.x, p.y), guid, encodePlayerState(player, 0));
        targets[guid] = target;
    }
    auto protectedTarget = targets[9].session.inWorld;
    protectedTarget.auras.add(makeAura(protection in owner.data.spells.spells, 9, 20, -1, true, [-50, 0, 0]));
    caster.read();

    AreaDamage[] requests, replies;
    origin.cluster.sendAreaDamage = (ushort peer, const ref AreaDamage hit) {
        assert(peer == 2 && !hit.reply);
        requests ~= cast(AreaDamage) hit;
        return true;
    };
    owner.cluster.sendAreaDamage = (ushort peer, const ref AreaDamage result) {
        assert(peer == 1 && result.reply);
        replies ~= cast(AreaDamage) result;
        return true;
    };
    ByteWriter request;
    request.put(blast);
    request.put(cast(ushort) TargetFlags.self);
    const mana = mage.values.get!UNIT_FIELD_POWER1(Power.mana);
    caster.write(Opcode.CMSG_CAST_SPELL, request.data);
    assert(origin.onlinePlayer(7) is caster.session.inWorld);
    assert(mage.values.get!UNIT_FIELD_POWER1(Power.mana) == mana - cost);
    assert(localPlayer.values.get!UNIT_FIELD_HEALTH == 50u);
    assert(requests.length == 5);
    foreach (i, ref hit; requests)
        assert(hit.target == i + 9, "near eligible targets win the shared cap");
    assert(opcodesOf(caster.read()).count(Opcode.SMSG_SPELL_GO) == 1);

    targets[11].write(Opcode.CMSG_TOGGLE_PVP, [ubyte(0)]);
    targets[11].session.inWorld.pvp.update(pvpFlagMs);
    targets[12].session.inWorld.auras.add(makeAura(shield in owner.data.spells.spells, 12, 20, -1, true, [0, 0, 0]));
    auto moving = cast(Player) targets[13].session.character;
    moving.movement.position = Position(center.x + 40, center.y, center.z);
    owner.map(0).relocated(targets[13].session.inWorld);
    foreach (ref hit; requests)
    {
        owner.remoteSpells.areaDamageArrived(1, hit);
        owner.remoteSpells.areaDamageArrived(1, hit);
    }
    assert(targets[9].session.character.values.get!UNIT_FIELD_HEALTH == 65u, "the remote modifier is applied once");
    assert(targets[10].session.character.values.get!UNIT_FIELD_HEALTH == 0u, "a remote hit can kill");
    foreach (guid; 11 .. 18)
        assert(targets[guid].session.character.values.get!UNIT_FIELD_HEALTH == 80u);
    assert(replies.length == 3 && replies[0].damage == 15 && replies[1].killed
        && replies[2].miss == SpellMissInfo.immune);
    targets[11].write(Opcode.CMSG_TOGGLE_PVP, [ubyte(1)]);
    owner.remoteSpells.areaDamageArrived(1, requests[2]);
    moving.movement.position = Position(center.x + 6, center.y, center.z);
    owner.map(0).relocated(targets[13].session.inWorld);
    owner.remoteSpells.areaDamageArrived(1, requests[4]);
    assert(targets[11].session.character.values.get!UNIT_FIELD_HEALTH == 80u
        && moving.values.get!UNIT_FIELD_HEALTH == 80u && replies.length == 3);

    foreach (ref result; replies)
    {
        origin.remoteSpells.areaDamageArrived(2, result);
        origin.remoteSpells.areaDamageArrived(2, result);
    }
    const packets = opcodesOf(caster.read());
    assert(packets.count(Opcode.SMSG_SPELLNONMELEEDAMAGELOG) == 2 && packets.count(Opcode.SMSG_SPELLLOGMISS) == 1);
    assert(packets.count(Opcode.SMSG_PVP_CREDIT) == 1, "remote kill attribution is credited once");
    assert(caster.session.inWorld.spells.initialCooldowns().length == 1);
    caster.write(Opcode.CMSG_CAST_SPELL, request.data);
    assert(bodyOf(caster.read(), Opcode.SMSG_CAST_RESULT) == castResultPacket(blast, SpellCastResult.notReady).body_);
    assert(mage.values.get!UNIT_FIELD_POWER1(Power.mana) == mana - cost && requests.length == 5);
}

// Chain Lightning shares its path, damage falloff and target cap between local and remote players.
unittest
{
    import core.time : MonoTime, msecs;
    import std.algorithm.searching : count;
    import dmangos.bytes : ByteReader, ByteWriter, floatBits;
    import dmangos.cluster.protocol : AreaDamage, decode, FrameHeader, MessageType, putMessage, takeFrame;
    import dmangos.dbc : buildDbc;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.data.clientdata : chrRacesFormat, factionTemplateFormat, spellCastTimesFormat, spellRangeFormat;
    import dmangos.world.core.defines : Power;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : Player;
    import dmangos.world.character.playercreate : NewSpell;
    import dmangos.world.combat.pvp : pvpFlagMs;
    import dmangos.world.cluster.replication : encodePlayerState;
    import dmangos.world.spells.casting;
    import dmangos.protocol.spell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    AreaDamage roundTrip(const ref AreaDamage hit)
    {
        ByteWriter w;
        putMessage(w, 1, hit);
        const(ubyte)[] bytes = w.data, payload;
        FrameHeader header;
        assert(takeFrame(bytes, header, payload) && header.type == MessageType.areaDamage && !bytes.length);
        return decode!AreaDamage(payload);
    }

    enum Scenario { bothRemote, lastLocal, movedAndUnflagged, immune }
    foreach (scenario; [Scenario.bothRemote, Scenario.lastLocal, Scenario.movedAndUnflagged, Scenario.immune])
    {
        auto db = newDatabase();
        auto origin = newCreationContext(db), owner = newCreationContext(db);
        origin.nodeId = 1;
        owner.nodeId = 2;
        auto now = MonoTime.currTime;
        origin.clock = owner.clock = () => now;
        enum uint chain = 421, shield = 55012, school = 3, cost = 12, castMs = 2_500;
        uint[chrRacesFormat.length] human, orc;
        human[0] = raceHuman;
        human[2] = human[8] = 7;
        orc[0] = raceOrc;
        orc[2] = orc[8] = 1;
        foreach (node; [origin, owner])
        {
            node.client.races = typeof(node.client.races).parse(buildDbc(chrRacesFormat, [human[], orc[]]), "ChrRaces.dbc");
            node.client.factionTemplates = typeof(node.client.factionTemplates).parse(buildDbc(factionTemplateFormat,
                [[7u, 1, 0, 2, 2, 4, 0, 0, 0, 0, 0, 0, 0, 0], [1u, 2, 0, 4, 4, 2, 0, 0, 0, 0, 0, 0, 0, 0]]),
                "FactionTemplate.dbc");
            node.client.spellCastTimes = typeof(node.client.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
                [[1u, castMs, 0, castMs]]), "SpellCastTimes.dbc");
            uint[spellRangeFormat.length] rangeRow;
            rangeRow[0] = 1;
            const float range = 30;
            rangeRow[2] = floatBits(range);
            node.client.spellRanges = typeof(node.client.spellRanges).parse(buildDbc(spellRangeFormat, [rangeRow[]]),
                "SpellRange.dbc");
            auto attack = testSpell(chain, SpellEffect.schoolDamage, ImplicitTarget.enemy, 100, 1);
            attack.casting.rangeIndex = 1;
            attack.casting.chainTarget[0] = 3;
            attack.casting.dmgMultiplier[0] = 0.7f;
            attack.casting.school = school;
            attack.casting.powerType = Power.mana;
            attack.casting.manaCost = cost;
            attack.casting.attributesEx3 |= spellAttrEx3AlwaysHit;
            attack.attributesEx2 |= spellAttrEx2CantCrit;
            attack.recoveryTime = 5_000;
            node.data.spells.spells[chain] = attack;
            auto immunity = testSpell(shield, SpellEffect.applyAura, ImplicitTarget.caster, 0);
            immunity.casting.applyAuraName[0] = AuraType.schoolImmunity;
            immunity.miscValue[0] = 1 << school;
            node.data.spells.spells[shield] = immunity;
        }

        const start = Position(100, 100, 40);
        auto caster = loggedIn(origin, db, 7, "Jaina", start, characterLevel: 40, setup: (ref c) {
            c.classId = classMage;
            c.power[Power.mana] = 80;
            c.spells = [NewSpell(chain, true)];
        });
        auto mage = cast(Player) caster.session.character;
        mage.values.set!UNIT_FIELD_POWER1(Power.mana, mage.values.get!UNIT_FIELD_MAXPOWER1(Power.mana));
        owner.map(0).replicaCreated(1, cellKeyAt(start.x, start.y), 7, encodePlayerState(mage, 0));
        TestClient target(uint guid, string name, float x, uint health, bool remote,
            ubyte race = raceOrc, bool flagged = true)
        {
            const p = Position(start.x + x, start.y, start.z);
            auto client = loggedIn(remote ? owner : origin, db, guid, name, p, race: race, characterLevel: 40);
            auto player = cast(Player) client.session.character;
            player.values.set!UNIT_FIELD_MAXHEALTH(300u);
            player.values.set!UNIT_FIELD_HEALTH(health);
            if (flagged)
                client.write(Opcode.CMSG_TOGGLE_PVP, [ubyte(1)]);
            if (remote)
                origin.map(0).replicaCreated(2, cellKeyAt(p.x, p.y), guid, encodePlayerState(player, 0));
            return client;
        }
        auto first = target(8, "Thrall", 20, 260, false);
        auto second = target(9, "Durotan", 28, 60, true);
        auto third = target(10, "Orgrim", 36, 200, scenario != Scenario.lastLocal);
        auto fourth = target(11, "Garrosh", 44, 200, true);
        auto alternate = target(12, "Rexxar", 11, 200, false);
        auto friend = target(13, "Varian", 21, 200, true, raceHuman);
        auto unflagged = target(14, "Nazgrel", 22, 200, true, raceOrc, false);
        caster.read();

        AreaDamage[] requests, replies;
        origin.cluster.sendAreaDamage = (ushort peer, const ref AreaDamage hit) {
            assert(peer == 2 && !hit.reply);
            requests ~= roundTrip(hit);
            return true;
        };
        owner.cluster.sendAreaDamage = (ushort peer, const ref AreaDamage hit) {
            assert(peer == 1 && hit.reply);
            replies ~= roundTrip(hit);
            return true;
        };
        ByteWriter request;
        request.put(chain);
        request.put(cast(ushort) TargetFlags.unitEnemy);
        request.putPackedGuid(8);
        const mana = mage.values.get!UNIT_FIELD_POWER1(Power.mana);
        caster.write(Opcode.CMSG_CAST_SPELL, request.data);
        assert(opcodesOf(caster.read()).count(Opcode.SMSG_SPELL_START) == 1);
        now += (castMs - 1).msecs;
        caster.session.update((castMs - 1).msecs);
        assert(!requests.length && mage.values.get!UNIT_FIELD_POWER1(Power.mana) == mana);
        now += 1.msecs;
        caster.session.update(1.msecs);
        assert(mage.values.get!UNIT_FIELD_POWER1(Power.mana) == mana - cost && origin.onlinePlayer(7) is caster.session.inWorld);
        assert(first.session.character.values.get!UNIT_FIELD_HEALTH == 160u);
        assert(requests.length == (scenario == Scenario.lastLocal ? 1 : 2));
        assert(requests[0].target == 9 && requests[0].previous == 8 && requests[0].x == start.x + 20 && requests[0].amount == 70);
        if (requests.length > 1)
            assert(requests[1].target == 10 && requests[1].previous == 9 && requests[1].x == start.x + 28
                && requests[1].amount == 49 && requests[1].sequence > requests[0].sequence);
        auto go = ByteReader(bodyOf(caster.read(), Opcode.SMSG_SPELL_GO));
        assert(go.readPackedGuid() == 7 && go.readPackedGuid() == 7 && go.read!uint == chain);
        go.read!ushort;
        assert(go.read!ubyte == 3 && go.read!ulong == 8 && go.read!ulong == 9 && go.read!ulong == 10);

        auto moving = cast(Player) second.session.character;
        const before = moving.position;
        if (scenario == Scenario.movedAndUnflagged)
        {
            third.write(Opcode.CMSG_TOGGLE_PVP, [ubyte(0)]);
            third.session.inWorld.pvp.update(pvpFlagMs);
            moving.movement.position.x += 50;
            owner.map(0).relocated(second.session.inWorld);
        }
        if (scenario == Scenario.immune)
            third.session.inWorld.auras.add(makeAura(shield in owner.data.spells.spells, 10, 40, -1, true, [0, 0, 0]));
        foreach (ref hit; requests)
        {
            owner.remoteSpells.areaDamageArrived(1, hit);
            owner.remoteSpells.areaDamageArrived(1, hit);
        }
        if (scenario == Scenario.movedAndUnflagged)
        {
            moving.movement.position = before;
            owner.map(0).relocated(second.session.inWorld);
            third.write(Opcode.CMSG_TOGGLE_PVP, [ubyte(1)]);
            foreach (ref hit; requests)
                owner.remoteSpells.areaDamageArrived(1, hit);
            assert(!replies.length && moving.values.get!UNIT_FIELD_HEALTH == 60u
                && third.session.character.values.get!UNIT_FIELD_HEALTH == 200u);
            continue;
        }

        assert(replies.length == requests.length && replies[0].damage == 70 && replies[0].killed);
        if (scenario == Scenario.immune)
            assert(replies[1].miss == SpellMissInfo.immune);
        foreach (ref hit; replies)
        {
            origin.remoteSpells.areaDamageArrived(2, hit);
            origin.remoteSpells.areaDamageArrived(2, hit);
        }
        const packets = opcodesOf(caster.read());
        assert(packets.count(Opcode.SMSG_PVP_CREDIT) == 1);
        assert(packets.count(Opcode.SMSG_SPELLNONMELEEDAMAGELOG) == (scenario == Scenario.bothRemote ? 2 : 1));
        assert(packets.count(Opcode.SMSG_SPELLLOGMISS) == (scenario == Scenario.immune ? 1 : 0));
        assert(moving.values.get!UNIT_FIELD_HEALTH == 0u);
        assert(third.session.character.values.get!UNIT_FIELD_HEALTH == (scenario == Scenario.immune ? 200u : 151u));
        foreach (untouched; [fourth, alternate, friend, unflagged])
            assert(untouched.session.character.values.get!UNIT_FIELD_HEALTH == 200u);
        caster.write(Opcode.CMSG_CAST_SPELL, request.data);
        assert(bodyOf(caster.read(), Opcode.SMSG_CAST_RESULT) == castResultPacket(chain, SpellCastResult.notReady).body_);
    }
}

// Chain Heal follows one ordered path even when a bounce changes nodes.
unittest
{
    import core.time : MonoTime, msecs;
    import std.algorithm.searching : count;
    import dmangos.bytes : ByteReader, ByteWriter, floatBits;
    import dmangos.cluster.protocol : decode, FrameHeader, MessageType, PartyHeal, putMessage, takeFrame;
    import dmangos.dbc : buildDbc;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.character.store : GroupRecord, GroupMemberRecord;
    import dmangos.world.data.clientdata : spellCastTimesFormat, spellRangeFormat;
    import dmangos.world.core.defines : Power;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.social.group : RemoveMethod;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : Player;
    import dmangos.world.character.playercreate : NewSpell;
    import dmangos.world.cluster.replication : encodePlayerState;
    import dmangos.world.spells.casting;
    import dmangos.protocol.spell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    PartyHeal roundTrip(const ref PartyHeal heal)
    {
        ByteWriter w;
        putMessage(w, 1, heal);
        const(ubyte)[] bytes = w.data, payload;
        FrameHeader header;
        assert(takeFrame(bytes, header, payload) && header.type == MessageType.partyHeal && !bytes.length);
        return decode!PartyHeal(payload);
    }

    foreach (lastIsLocal; [false, true])
    {
        auto db = newDatabase();
        GroupRecord party;
        party.id = 1;
        party.leader = 7;
        party.leaderName = "Thrall";
        party.members = [GroupMemberRecord(7, "Thrall"), GroupMemberRecord(8, "Durotan"),
            GroupMemberRecord(9, "Orgrim"), GroupMemberRecord(10, "Garrosh"), GroupMemberRecord(11, "Eitrigg")];
        db.groups[party.id] = party;
        auto origin = newCreationContext(db), owner = newCreationContext(db);
        origin.nodeId = 1;
        owner.nodeId = 2;
        auto now = MonoTime.currTime;
        origin.clock = owner.clock = () => now;
        enum uint chain = 1064, reduced = 55011, cost = 12, castMs = 2_500, cooldownMs = 5_000;
        foreach (node; [origin, owner])
        {
            node.client.spellCastTimes = typeof(node.client.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
                [[1u, castMs, 0, castMs]]), "SpellCastTimes.dbc");
            uint[spellRangeFormat.length] rangeRow;
            rangeRow[0] = 1;
            const float range = 40;
            rangeRow[2] = floatBits(range);
            node.client.spellRanges = typeof(node.client.spellRanges).parse(buildDbc(spellRangeFormat, [rangeRow[]]),
                "SpellRange.dbc");
            auto heal = testSpell(chain, SpellEffect.heal, ImplicitTarget.unitFriendChainHeal, 80, 1);
            heal.casting.rangeIndex = 1;
            heal.casting.chainTarget[0] = 3;
            heal.casting.dmgMultiplier[0] = 0.5f;
            heal.casting.manaCost = cost;
            heal.casting.powerType = Power.mana;
            heal.recoveryTime = cooldownMs;
            heal.attributesEx2 |= spellAttrEx2CantCrit;
            node.data.spells.spells[chain] = heal;
            auto penalty = testSpell(reduced, SpellEffect.applyAura, ImplicitTarget.caster, -50);
            penalty.casting.applyAuraName[0] = AuraType.modHealingPct;
            node.data.spells.spells[reduced] = penalty;
        }

        const start = Position(100, 100, 40);
        auto caster = loggedIn(origin, db, 7, "Thrall", start, characterLevel: 40, setup: (ref c) {
            c.classId = classMage;
            c.power[Power.mana] = 80;
            c.spells = [NewSpell(chain, true)];
        });
        auto healer = cast(Player) caster.session.character;
        healer.values.set!UNIT_FIELD_MAXHEALTH(200u);
        healer.values.set!UNIT_FIELD_HEALTH(150u);
        healer.values.set!UNIT_FIELD_POWER1(Power.mana, healer.values.get!UNIT_FIELD_MAXPOWER1(Power.mana));
        TestClient recipient(uint guid, string name, float x, uint health, bool remote)
        {
            const p = Position(start.x + x, start.y, start.z);
            auto client = loggedIn(remote ? owner : origin, db, guid, name, p, characterLevel: 40);
            auto player = cast(Player) client.session.character;
            player.values.set!UNIT_FIELD_MAXHEALTH(200u);
            player.values.set!UNIT_FIELD_HEALTH(health);
            if (remote)
                origin.map(0).replicaCreated(2, cellKeyAt(p.x, p.y), guid, encodePlayerState(player, 0));
            return client;
        }
        auto first = recipient(8, "Durotan", 8, 20, false);
        auto second = recipient(9, "Orgrim", 16, 35, true);
        auto third = recipient(10, "Garrosh", 24, 45, !lastIsLocal);
        auto alternate = recipient(11, "Eitrigg", 15, 5, false);
        // Lower health percentage than either bounce recipient, but fewer missing hit points.
        (cast(Player) alternate.session.character).values.set!UNIT_FIELD_MAXHEALTH(100u);
        auto stranger = recipient(12, "Nazgrel", 9, 2, false);
        auto remoteStranger = recipient(13, "Rexxar", 17, 1, true);
        second.session.inWorld.auras.add(makeAura(reduced in owner.data.spells.spells, 9, 40, -1, false, [-50, 0, 0]));
        caster.read();

        PartyHeal[] requests, replies;
        origin.cluster.sendPartyHeal = (ushort peer, const ref PartyHeal heal) {
            assert(peer == 2 && !heal.landed);
            requests ~= roundTrip(heal);
            return true;
        };
        owner.cluster.sendPartyHeal = (ushort peer, const ref PartyHeal heal) {
            assert(peer == 1 && heal.landed);
            replies ~= roundTrip(heal);
            return true;
        };
        ByteWriter request;
        request.put(chain);
        request.put(cast(ushort) TargetFlags.unit);
        request.putPackedGuid(8);
        const mana = healer.values.get!UNIT_FIELD_POWER1(Power.mana);
        caster.write(Opcode.CMSG_CAST_SPELL, request.data);
        assert(opcodesOf(caster.read()).count(Opcode.SMSG_SPELL_START) == 1);
        now += (castMs - 1).msecs;
        caster.session.update((castMs - 1).msecs);
        assert(!requests.length && healer.values.get!UNIT_FIELD_POWER1(Power.mana) == mana);
        now += 1.msecs;
        caster.session.update(1.msecs);
        assert(healer.values.get!UNIT_FIELD_POWER1(Power.mana) == mana - cost && origin.onlinePlayer(7) is caster.session.inWorld);
        assert(first.session.character.values.get!UNIT_FIELD_HEALTH == 100u);
        assert(requests.length == (lastIsLocal ? 1 : 2));
        assert(requests[0].target == 9 && requests[0].previous == 8 && requests[0].x == start.x + 8 && requests[0].amount == 40);
        if (!lastIsLocal)
            assert(requests[1].target == 10 && requests[1].previous == 9 && requests[1].x == start.x + 16
                && requests[1].amount == 20 && requests[1].sequence > requests[0].sequence);
        const packets = caster.read();
        auto go = ByteReader(bodyOf(packets, Opcode.SMSG_SPELL_GO));
        assert(go.readPackedGuid() == 7 && go.readPackedGuid() == 7 && go.read!uint == chain);
        go.read!ushort;
        assert(go.read!ubyte == 3 && go.read!ulong == 8 && go.read!ulong == 9 && go.read!ulong == 10);

        foreach (ref heal; requests)
        {
            owner.remoteSpells.partyHealArrived(1, heal);
            owner.remoteSpells.partyHealArrived(1, heal);
        }
        foreach (ref heal; replies)
        {
            origin.remoteSpells.partyHealArrived(2, heal);
            origin.remoteSpells.partyHealArrived(2, heal);
        }
        assert(replies.length == requests.length && opcodesOf(caster.read()).count(Opcode.SMSG_SPELLHEALLOG) == replies.length);
        assert(second.session.character.values.get!UNIT_FIELD_HEALTH == 55u, "the remote recipient applies its own modifier once");
        assert(third.session.character.values.get!UNIT_FIELD_HEALTH == 65u, "the second bounce uses a quarter heal on either node");
        assert(alternate.session.character.values.get!UNIT_FIELD_HEALTH == 5u
            && stranger.session.character.values.get!UNIT_FIELD_HEALTH == 2u
            && remoteStranger.session.character.values.get!UNIT_FIELD_HEALTH == 1u);
        caster.write(Opcode.CMSG_CAST_SPELL, request.data);
        assert(bodyOf(caster.read(), Opcode.SMSG_CAST_RESULT) == castResultPacket(chain, SpellCastResult.notReady).body_);
        if (lastIsLocal)
            continue;

        now += cooldownMs.msecs;
        caster.write(Opcode.CMSG_CAST_SPELL, request.data);
        now += castMs.msecs;
        caster.session.update(castMs.msecs);
        assert(requests.length == 4 && requests[2].target == 9 && requests[3].target == 10);
        auto moving = cast(Player) second.session.character;
        const before = moving.position;
        moving.movement.position.x += 50;
        owner.map(0).relocated(second.session.inWorld);
        owner.remoteSpells.partyHealArrived(1, requests[2]);
        moving.movement.position = before;
        owner.map(0).relocated(second.session.inWorld);
        owner.remoteSpells.partyHealArrived(1, requests[2]);
        owner.groups.of(7).removeMember(10, RemoveMethod.leave);
        owner.remoteSpells.partyHealArrived(1, requests[3]);
        assert(replies.length == 2 && moving.values.get!UNIT_FIELD_HEALTH == 55u
            && third.session.character.values.get!UNIT_FIELD_HEALTH == 65u);
    }
}

// A cast-time heal, hostile area damage and resulting procs use the target node's combat state.
unittest
{
    import core.time : MonoTime, msecs;
    import std.format : format;
    import dmangos.bytes : ByteWriter, floatBits;
    import dmangos.cluster.protocol : AreaDamage, KillShare, PartyHeal;
    import dmangos.dbc : buildDbc;
    import dmangos.world.spells.aurahandlers : ProcFlag;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.character.store : GroupRecord, GroupMemberRecord;
    import dmangos.world.data.clientdata : spellCastTimesFormat, spellRadiusFormat;
    import dmangos.world.creatures.creature : CreatureSpawn;
    import dmangos.world.core.defines : Power;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.social.group : RemoveMethod;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : Player;
    import dmangos.world.character.playercreate : NewSpell;
    import dmangos.world.cluster.replication : encodePlayerState, encodeState;
    import dmangos.world.spells.casting;
    import dmangos.protocol.spell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    GroupRecord party;
    party.id = 1;
    party.leader = 7;
    party.leaderName = "Anduin";
    party.members = [GroupMemberRecord(7, "Anduin"), GroupMemberRecord(8, "Jaina")];
    db.groups[party.id] = party;
    auto origin = newCreationContext(db), owner = newCreationContext(db);
    auto relay = new TestPlayerRelay(origin, owner);
    auto now = MonoTime.currTime;
    origin.clock = owner.clock = () => now;
    enum uint prayer = 596, blast = 55013, echo = 55014, bolt = 55015, healProc = 55016, buff = 55017,
        retaliation = 55018;
    enum uint cost = 12, school = 3, castMs = 1_500;
    foreach (node; [origin, owner])
    {
        node.client.spellCastTimes = typeof(node.client.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
            [[1u, castMs, 0, castMs]]), "SpellCastTimes.dbc");
        uint[spellRadiusFormat.length] radiusRow;
        radiusRow[0] = 1;
        const float radius = 20;
        radiusRow[1] = floatBits(radius);
        node.client.spellRadii = typeof(node.client.spellRadii).parse(buildDbc(spellRadiusFormat, [radiusRow[]]),
            "SpellRadius.dbc");
        auto heal = testSpell(prayer, SpellEffect.heal, ImplicitTarget.partyInRange, 60, 1);
        heal.casting.radiusIndex[0] = 1;
        heal.casting.manaCost = cost;
        heal.casting.powerType = Power.mana;
        heal.attributesEx2 |= spellAttrEx2CantCrit;
        node.data.spells.spells[prayer] = heal;
        auto attack = testSpell(blast, SpellEffect.schoolDamage, ImplicitTarget.casterSource, 30);
        attack.casting.radiusIndex[0] = 1;
        attack.casting.implicitTargetB[0] = ImplicitTarget.enemiesAroundSource;
        attack.casting.school = school;
        attack.attributesEx2 |= spellAttrEx2CantCrit;
        attack.casting.attributesEx3 |= spellAttrEx3AlwaysHit;
        node.data.spells.spells[blast] = attack;
        auto trigger = testSpell(bolt, SpellEffect.schoolDamage, ImplicitTarget.enemy, 25);
        trigger.casting.school = school;
        trigger.attributesEx2 |= spellAttrEx2CantCrit;
        trigger.casting.attributesEx3 |= spellAttrEx3AlwaysHit;
        node.data.spells.spells[bolt] = trigger;
        auto sign = testSpell(buff, SpellEffect.applyAura, ImplicitTarget.caster, 1);
        sign.casting.applyAuraName[0] = AuraType.modStat;
        node.data.spells.spells[buff] = sign;
        foreach (id, event; [echo: ProcFlag.dealHarmfulSpell, healProc: ProcFlag.dealHelpfulSpell,
            retaliation: ProcFlag.takeHarmfulSpell])
        {
            auto aura = testSpell(id, SpellEffect.applyAura, ImplicitTarget.caster, 0);
            aura.casting.applyAuraName[0] = AuraType.procTriggerSpell;
            aura.casting.procFlags = event;
            aura.casting.procChance = 100;
            aura.casting.procCharges = 1;
            aura.triggerSpell[0] = id == healProc ? buff : bolt;
            node.data.spells.spells[id] = aura;
        }
    }

    const at = Position(100, 100, 40);
    auto caster = loggedIn(origin, db, 7, "Anduin", at, characterLevel: 20, setup: (ref c) {
        c.classId = classMage;
        c.power[Power.mana] = 80;
        c.spells = [NewSpell(prayer, true), NewSpell(blast, true)];
    });
    const near = Position(at.x + 6, at.y, at.z);
    auto target = loggedIn(owner, db, 8, "Jaina", near, characterLevel: 20);
    auto healer = cast(Player) caster.session.character;
    auto healed = cast(Player) target.session.character;
    healer.values.set!UNIT_FIELD_POWER1(Power.mana, healer.values.get!UNIT_FIELD_MAXPOWER1(Power.mana));
    healer.values.set!UNIT_FIELD_MAXHEALTH(200u);
    healer.values.set!UNIT_FIELD_HEALTH(200u);
    healed.values.set!UNIT_FIELD_MAXHEALTH(100u);
    healed.values.set!UNIT_FIELD_HEALTH(80u);
    owner.map(0).replicaCreated(1, cellKeyAt(at.x, at.y), 7, encodePlayerState(healer, 0));
    healed.movement.position.x += 40;
    origin.map(0).replicaCreated(2, cellKeyAt(healed.position.x, near.y), 8, encodePlayerState(healed, 0));
    healed.movement.position = near;
    auto proto = owner.data.creatureTemplates.edit(creatureInnkeeper);
    proto.minLootGold = proto.maxLootGold = 1;
    auto spawn = CreatureSpawn(91_000, creatureInnkeeper, 0, near.x + 2, near.y, near.z);
    auto mob = owner.creatureFactory.make(&spawn);
    owner.map(0).addObject(mob);
    mob.values.set!UNIT_FIELD_LEVEL(20u);
    mob.values.set!UNIT_FIELD_RESISTANCES(school, 0u);
    mob.values.set!UNIT_FIELD_MAXHEALTH(100u);
    mob.values.set!UNIT_FIELD_HEALTH(50u);
    mob.ai.attackedBy(target.session.inWorld.unit, owner.map(0));
    origin.map(0).replicaCreated(2, cellKeyAt(mob.position.x, mob.position.y), mob.guid, encodeState(mob, 0));

    PartyHeal[] heals, receipts;
    origin.cluster.sendPartyHeal = (ushort peer, const ref PartyHeal value) { heals ~= value; return peer == 2; };
    owner.cluster.sendPartyHeal = (ushort peer, const ref PartyHeal value) { receipts ~= value; return peer == 1; };
    ByteWriter castPrayer;
    castPrayer.put(prayer);
    castPrayer.put(cast(ushort) TargetFlags.unit);
    castPrayer.putPackedGuid(healed.guid); // the client's selected unit is on the other node
    ByteWriter cancel;
    cancel.put(prayer);
    const mana = healer.values.get!UNIT_FIELD_POWER1(Power.mana);
    caster.write(Opcode.CMSG_CAST_SPELL, castPrayer.data);
    assert(relay.remote is null, "a caster-centered party heal stays here even with a remote unit selected");
    caster.write(Opcode.CMSG_CANCEL_CAST, cancel.data);
    caster.session.update(castMs.msecs);
    assert(!heals.length && healer.values.get!UNIT_FIELD_POWER1(Power.mana) == mana);
    caster.write(Opcode.CMSG_CAST_SPELL, castPrayer.data);
    assert(!heals.length);
    origin.map(0).replicaCreated(2, cellKeyAt(near.x, near.y), 8, encodePlayerState(healed, 0));
    now += castMs.msecs;
    caster.session.update(castMs.msecs);
    assert(heals.length == 1 && healer.values.get!UNIT_FIELD_POWER1(Power.mana) == mana - cost);
    caster.session.inWorld.auras.add(makeAura(healProc in origin.data.spells.spells, 7, 20, -1, true, [0, 0, 0]));
    owner.remoteSpells.partyHealArrived(1, heals[0]);
    owner.remoteSpells.partyHealArrived(1, heals[0]);
    assert(receipts.length == 1 && healed.values.get!UNIT_FIELD_HEALTH == 100u);
    assert(mob.ai.threatOf(7) == 10, "threat uses restored health rather than overhealing");
    origin.remoteSpells.partyHealArrived(2, receipts[0]);
    origin.remoteSpells.partyHealArrived(2, receipts[0]);
    assert(caster.session.inWorld.hasAuraOf(buff) && !caster.session.inWorld.hasAuraOf(healProc));

    origin.groups.of(7).removeMember(8, RemoveMethod.leave);
    owner.groups.of(7).removeMember(8, RemoveMethod.leave);
    owner.cluster.sendQuestLootCheck = (ushort peer, const ref imported!"dmangos.cluster.protocol".QuestLootCheck check) => peer == 1;
    AreaDamage[] hits, replies, counterattacks;
    KillShare[] shares;
    origin.cluster.sendAreaDamage = (ushort peer, const ref AreaDamage value) {
        if (!value.reply)
            hits ~= cast(AreaDamage) value;
        return peer == 2;
    };
    owner.cluster.sendAreaDamage = (ushort peer, const ref AreaDamage value) {
        if (value.reply)
            replies ~= cast(AreaDamage) value;
        else
            counterattacks ~= cast(AreaDamage) value;
        return peer == 1;
    };
    owner.cluster.killShareElsewhere = (ushort node, const ref KillShare share) { assert(node == 1); shares ~= share; };
    caster.session.inWorld.auras.add(makeAura(echo in origin.data.spells.spells, 7, 20, -1, true, [0, 0, 0]));
    bool added;
    mob.receiveAura(makeAura(retaliation in owner.data.spells.spells, mob.guid, 20, -1, true, [0, 0, 0]),
        owner.map(0), added);
    ByteWriter attack;
    attack.put(blast);
    attack.put(cast(ushort) TargetFlags.unit);
    attack.putPackedGuid(mob.guid);
    caster.write(Opcode.CMSG_CAST_SPELL, attack.data);
    assert(relay.remote is null, "a caster-centered attack stays here even with a remote unit selected");
    assert(hits.length == 1 && hits[0].target == mob.guid);
    owner.remoteSpells.areaDamageArrived(1, hits[0]);
    owner.remoteSpells.areaDamageArrived(1, hits[0]);
    assert(mob.values.get!UNIT_FIELD_HEALTH == 20u && mob.lootRecipient == 7 && mob.ai.threatOf(7) == 40,
        format!"health %s, tapper %s, threat %s, hit %s, replies %s"(mob.values.get!UNIT_FIELD_HEALTH,
            mob.lootRecipient, mob.ai.threatOf(7), hits[0].amount, replies));
    assert(replies.length == 1);
    assert(counterattacks.length == 1 && counterattacks[0].triggered && counterattacks[0].caster == mob.guid);
    origin.remoteSpells.areaDamageArrived(2, counterattacks[0]);
    const after = healer.values.get!UNIT_FIELD_HEALTH;
    assert(after < 200, "the creature's proc struck a player on another node");
    origin.remoteSpells.areaDamageArrived(2, counterattacks[0]);
    assert(healer.values.get!UNIT_FIELD_HEALTH == after);
    origin.remoteSpells.areaDamageArrived(2, replies[0]);
    origin.remoteSpells.areaDamageArrived(2, replies[0]);
    assert(hits.length == 2 && hits[1].triggered && hits[1].spell == bolt);
    owner.remoteSpells.areaDamageArrived(1, hits[1]);
    owner.remoteSpells.areaDamageArrived(1, hits[1]);
    assert(!mob.alive && mob.loot !is null && 7UL in mob.loot.owners);
    assert(mob.loot.canLoot(7) && mob.loot.replicaLooters() == [7UL]);
    assert(mob.loot.remoteMembers.get(7, 0) == 1, "the solo tapper can also receive quest-loot eligibility checks");
    assert(shares.length == 1 && shares[0].target == 7 && shares[0].victim == mob.guid);
}

// An instant party heal uses one cast and reaches each eligible local or remote member once.
unittest
{
    import core.time : MonoTime;
    import std.algorithm.searching : count;
    import dmangos.bytes : ByteReader, ByteWriter, floatBits;
    import dmangos.cluster.protocol : PartyHeal;
    import dmangos.dbc : buildDbc;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.character.store : GroupRecord, GroupMemberRecord;
    import dmangos.world.data.clientdata : spellRadiusFormat;
    import dmangos.world.core.defines : Power;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : Player;
    import dmangos.world.character.playercreate : NewSpell;
    import dmangos.world.cluster.replication : encodePlayerState;
    import dmangos.world.spells.casting;
    import dmangos.protocol.spell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    GroupRecord party;
    party.id = 1;
    party.leader = 7;
    party.leaderName = "Anduin";
    party.isRaid = true;
    party.members = [GroupMemberRecord(7, "Anduin"), GroupMemberRecord(8, "Jaina"),
        GroupMemberRecord(9, "Varian"), GroupMemberRecord(10, "Khadgar"), GroupMemberRecord(11, "Uther"),
        GroupMemberRecord(12, "Medivh", false, 1)];
    db.groups[party.id] = party;
    auto origin = newCreationContext(db), owner = newCreationContext(db);
    origin.nodeId = 1;
    owner.nodeId = 2;
    owner.cluster.ownsCell = (uint, ulong) => false;
    auto now = MonoTime.currTime;
    origin.clock = owner.clock = () => now;
    enum uint heal = 55005, healerAura = 55006, reduced = 55007, cost = 12;
    const float area = 20;
    const areaBits = floatBits(area);
    foreach (node; [origin, owner])
    {
        uint[spellRadiusFormat.length] radiusRow;
        radiusRow[0] = 1;
        radiusRow[1] = areaBits;
        node.client.spellRadii = typeof(node.client.spellRadii).parse(buildDbc(spellRadiusFormat, [radiusRow[]]),
            "SpellRadius.dbc");
        auto partyHeal = testSpell(heal, SpellEffect.heal, ImplicitTarget.partyInRange, 20);
        partyHeal.casting.radiusIndex[0] = 1;
        partyHeal.casting.powerType = Power.mana;
        partyHeal.casting.manaCost = cost;
        partyHeal.recoveryTime = 5_000;
        partyHeal.attributesEx2 |= spellAttrEx2CantCrit;
        node.data.spells.spells[heal] = partyHeal;
        auto bonus = testSpell(healerAura, SpellEffect.applyAura, ImplicitTarget.caster, 50);
        bonus.casting.applyAuraName[0] = AuraType.modHealingDonePercent;
        node.data.spells.spells[healerAura] = bonus;
        auto penalty = testSpell(reduced, SpellEffect.applyAura, ImplicitTarget.caster, -50);
        penalty.casting.applyAuraName[0] = AuraType.modHealingPct;
        node.data.spells.spells[reduced] = penalty;
    }

    const start = Position(-8949.95f, -132.49f, 83.53f);
    const near = Position(start.x + 5, start.y, start.z), far = Position(start.x + 35, start.y, start.z);
    auto caster = loggedIn(origin, db, 7, "Anduin", start, setup: (ref c) {
        c.classId = classMage;
        c.power[Power.mana] = 80;
        c.spells = [NewSpell(heal, true)];
    });
    auto local_ = loggedIn(origin, db, 8, "Jaina", near);
    auto remote = loggedIn(owner, db, 9, "Varian", near);
    auto distant = loggedIn(owner, db, 10, "Khadgar", far);
    auto moving = loggedIn(owner, db, 11, "Uther", near);
    auto otherSubgroup = loggedIn(owner, db, 12, "Medivh", near);
    auto healer = cast(Player) caster.session.character;
    auto other = cast(Player) remote.session.character;
    foreach (session; [caster.session, local_.session, remote.session, distant.session, moving.session,
        otherSubgroup.session])
    {
        auto player = cast(Player) session.character;
        player.values.set!UNIT_FIELD_MAXHEALTH(100u);
        player.values.set!UNIT_FIELD_HEALTH(20u);
        if (player.guid >= 9)
        {
            const p = player.position;
            origin.map(0).replicaCreated(2, cellKeyAt(p.x, p.y), player.guid, encodePlayerState(player, 0));
        }
    }
    caster.session.inWorld.auras.add(makeAura(healerAura in origin.data.spells.spells, healer.guid, 1, -1, true, [50, 0, 0]));
    remote.session.inWorld.auras.add(makeAura(reduced in owner.data.spells.spells, other.guid, 1, -1, false, [-50, 0, 0]));
    remote.write(Opcode.CMSG_TOGGLE_PVP, [ubyte(1)]);
    caster.read();

    PartyHeal[] requests, replies;
    origin.cluster.sendPartyHeal = (ushort peer, const ref PartyHeal message) {
        assert(peer == 2 && !message.landed);
        requests ~= message;
        return true;
    };
    owner.cluster.sendPartyHeal = (ushort peer, const ref PartyHeal message) {
        assert(peer == 1 && message.landed);
        replies ~= message;
        return true;
    };
    const mana = healer.values.get!UNIT_FIELD_POWER1(Power.mana);
    ByteWriter request;
    request.put(heal);
    request.put(cast(ushort) TargetFlags.self);
    caster.write(Opcode.CMSG_CAST_SPELL, request.data);
    assert(healer.values.get!UNIT_FIELD_POWER1(Power.mana) == mana - cost);
    assert(healer.values.get!UNIT_FIELD_HEALTH == 50u && local_.session.character.values.get!UNIT_FIELD_HEALTH == 50u);
    assert(other.values.get!UNIT_FIELD_HEALTH == 20u && requests.length == 2);
    assert(requests[0].target == 9 && requests[1].target == 11, "distance and raid subgroup filter the remote targets");
    assert(requests[0].amount == 30 && requests[1].sequence > requests[0].sequence);
    auto castResult = ByteReader(bodyOf(caster.read(), Opcode.SMSG_SPELL_GO));
    assert(castResult.readPackedGuid() == 7 && castResult.readPackedGuid() == 7 && castResult.read!uint == heal);
    castResult.read!ushort;
    assert(castResult.read!ubyte == 4, "the cast packet lists both the local and remote targets");
    assert(castResult.read!ulong == 7 && castResult.read!ulong == 8
        && castResult.read!ulong == 9 && castResult.read!ulong == 11);

    auto movingPlayer = cast(Player) moving.session.character;
    movingPlayer.movement.position = far;
    owner.map(0).relocated(moving.session.inWorld);
    owner.remoteSpells.partyHealArrived(1, requests[0]);
    owner.remoteSpells.partyHealArrived(1, requests[0]);
    owner.remoteSpells.partyHealArrived(1, requests[1]);
    movingPlayer.movement.position = near;
    owner.map(0).relocated(moving.session.inWorld);
    owner.remoteSpells.partyHealArrived(1, requests[1]);

    assert(other.values.get!UNIT_FIELD_HEALTH == 35u, "only the target node applies its healing penalty, once");
    assert(distant.session.character.values.get!UNIT_FIELD_HEALTH == 20u
        && otherSubgroup.session.character.values.get!UNIT_FIELD_HEALTH == 20u
        && movingPlayer.values.get!UNIT_FIELD_HEALTH == 20u);
    assert(replies.length == 1 && replies[0].amount == 15);
    assert(!caster.session.inWorld.pvp.isPvP);
    origin.remoteSpells.partyHealArrived(2, replies[0]);
    origin.remoteSpells.partyHealArrived(2, replies[0]);
    const logged = caster.read();
    assert(opcodesOf(logged).count(Opcode.SMSG_SPELLHEALLOG) == 1);
    assert(bodyOf(logged, Opcode.SMSG_SPELLHEALLOG) == healLog(9, 7, heal, 15, false).body_);
    assert(caster.session.inWorld.pvp.isPvP, "helping a flagged member flags the caster only after the heal lands");
    const cooldowns = caster.session.inWorld.spells.initialCooldowns();
    assert(cooldowns.length == 1 && cooldowns[0].spell == heal);
    caster.write(Opcode.CMSG_CAST_SPELL, request.data);
    assert(bodyOf(caster.read(), Opcode.SMSG_CAST_RESULT) == castResultPacket(heal, SpellCastResult.notReady).body_);
    assert(healer.values.get!UNIT_FIELD_POWER1(Power.mana) == mana - cost && requests.length == 2);
}

// Cross-node player spells validate on both nodes and use the normal cast, cost and cooldown once.
unittest
{
    import core.time : MonoTime, msecs;
    import std.algorithm.comparison : among;
    import std.algorithm.searching : count;
    import std.file : rmdirRecurse, tempDir;
    import std.format : format;
    import std.path : buildPath;
    import dmangos.bytes : ByteWriter;
    import dmangos.dbc : buildDbc;
    import dmangos.vmap.maptree : toInternal;
    import dmangos.world.data.clientdata : chrRacesFormat, factionTemplateFormat, spellCastTimesFormat, spellDurationFormat,
        spellRangeFormat;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.core.defines : Power, UnitFlags;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : Player;
    import dmangos.world.character.playercreate : NewSpell;
    import dmangos.world.combat.pvp : pvpFlagMs;
    import dmangos.world.combat.relations : PlayerFlagsPvP;
    import dmangos.world.cluster.replication : encodePlayerState;
    import dmangos.world.spells.casting;
    import dmangos.protocol.spell;
    import dmangos.world.core.terrain : writeTestHouseVmaps;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;
    import dmangos.world.core.grid : cellKeyAt;

    const directory = buildPath(tempDir, imported!"std.format".format!"dmangos-spell-handoff-test-%s"(imported!"std.process".thisProcessID));
    writeTestHouseVmaps(directory);
    scope (exit)
        rmdirRecurse(directory);
    Position insideHouse(float x, float y)
    {
        const point = toInternal(x, y, 50);
        return Position(point.x, point.y, point.z);
    }
    import dmangos.bytes : bits = floatBits;
    enum Scenario
    {
        heal, buff, farBefore, wallBefore, enemy, combat, farOnArrival, wallOnArrival, wallDuringCast, cancel,
        damage, debuff, unflagged, friendly, flagExpiresOnArrival, immuneDuringCast, hostileWallOnArrival, freeForAll,
        hostileCancel
    }
    import std.traits : EnumMembers;

    foreach (scenario; [EnumMembers!Scenario])
    {
        auto db = newDatabase();
        void configure(ref WorldConfig config)
        {
            config.dataDir = directory;
            config.rateHealth = config.rateMana = 0;
            if (scenario == Scenario.freeForAll)
                config.gameType = 16;
        }
        auto origin = newCreationContext(db, &configure), owner = newCreationContext(db, &configure);
        auto relay = new TestPlayerRelay(origin, owner);
        auto now = MonoTime.currTime;
        origin.clock = owner.clock = () => now;
        enum uint heal = 55001, buff = 55002, damage = 55003, debuff = 55004, cost = 12, recovery = 4_000;
        const hostile = scenario.among(Scenario.damage, Scenario.debuff, Scenario.unflagged, Scenario.friendly,
            Scenario.flagExpiresOnArrival, Scenario.immuneDuringCast, Scenario.hostileWallOnArrival, Scenario.freeForAll,
            Scenario.hostileCancel) != 0;
        const otherFaction = scenario == Scenario.enemy
            || (hostile && scenario != Scenario.friendly && scenario != Scenario.freeForAll);
        uint[chrRacesFormat.length] human, orc;
        human[0] = raceHuman;
        human[2] = human[8] = 7; // faction template and team
        orc[0] = raceOrc;
        orc[2] = orc[8] = 1;
        foreach (node; [origin, owner])
        {
            node.client.races = typeof(node.client.races).parse(buildDbc(chrRacesFormat, [human[], orc[]]),
                "ChrRaces.dbc");
            node.client.factionTemplates = typeof(node.client.factionTemplates).parse(buildDbc(factionTemplateFormat,
                [[7u, 1, 0, 2, 2, 4, 0, 0, 0, 0, 0, 0, 0, 0], [1u, 2, 0, 4, 4, 2, 0, 0, 0, 0, 0, 0, 0, 0]]),
                "FactionTemplate.dbc");
            node.client.spellCastTimes = typeof(node.client.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
                [[1u, 1_500, 0, 1_500]]), "SpellCastTimes.dbc");
            uint[spellRangeFormat.length] rangeRow;
            rangeRow[0] = 1;
            rangeRow[2] = bits(30);
            node.client.spellRanges = typeof(node.client.spellRanges).parse(buildDbc(spellRangeFormat,
                [rangeRow[]]), "SpellRange.dbc");
            node.client.spellDurations = typeof(node.client.spellDurations).parse(buildDbc(spellDurationFormat,
                [[1u, 60_000, 0, 60_000]]), "SpellDuration.dbc");
            auto directHeal = testSpell(heal, SpellEffect.heal, ImplicitTarget.friend, 20, 1);
            directHeal.attributesEx2 |= spellAttrEx2CantCrit;
            auto statBuff = testSpell(buff, SpellEffect.applyAura, ImplicitTarget.unitRaid, 5);
            statBuff.casting.applyAuraName[0] = AuraType.modStat;
            statBuff.casting.durationIndex = 1;
            auto firebolt = testSpell(damage, SpellEffect.schoolDamage, ImplicitTarget.enemy, 20, 1);
            firebolt.attributesEx2 |= spellAttrEx2CantCrit;
            firebolt.casting.attributesEx3 |= spellAttrEx3AlwaysHit;
            firebolt.casting.school = 2;
            auto slow = testSpell(debuff, SpellEffect.applyAura, ImplicitTarget.enemy, -30);
            slow.casting.attributesEx3 |= spellAttrEx3AlwaysHit;
            slow.casting.applyAuraName[0] = AuraType.modDecreaseSpeed;
            slow.casting.durationIndex = 1;
            foreach (spell; [directHeal, statBuff, firebolt, slow])
            {
                spell.casting.manaCost = cost;
                spell.casting.powerType = Power.mana;
                spell.casting.startRecoveryTime = 1_500;
                spell.casting.startRecoveryCategory = 133;
                spell.recoveryTime = recovery;
                node.data.spells.spells[spell.id] = spell;
            }
        }

        const casterAt = insideHouse(16002, 16105);
        const near = insideHouse(16002, 16108), behindWall = insideHouse(16008, 16105);
        const far = insideHouse(16002, 16165);
        const targetAt = scenario == Scenario.farBefore ? far : scenario == Scenario.wallBefore ? behindWall : near;
        auto caster = loggedIn(origin, db, 7, "Anduin", casterAt, setup: (ref c) {
            c.classId = classMage;
            c.power[Power.mana] = 80;
            c.spells = [NewSpell(heal, true), NewSpell(buff, true), NewSpell(damage, true), NewSpell(debuff, true)];
        });
        if (scenario == Scenario.heal)
        {
            caster.write(Opcode.CMSG_TOGGLE_PVP, [ubyte(1)]);
            caster.write(Opcode.CMSG_TOGGLE_PVP, [ubyte(0)]);
            caster.session.inWorld.pvp.update(pvpFlagMs - 500);
        }
        auto target = loggedIn(owner, db, 8, "Jaina", targetAt, race: otherFaction ? raceOrc : raceHuman);
        if (scenario == Scenario.combat)
        {
            auto me = cast(Player) caster.session.character;
            me.values.set!UNIT_FIELD_FLAGS(me.values.get!UNIT_FIELD_FLAGS | UnitFlags.inCombat);
        }
        auto recipient = cast(Player) target.session.character;
        const startingHealth = hostile ? 40u : 10u;
        recipient.values.set!UNIT_FIELD_HEALTH(startingHealth);
        if (scenario == Scenario.freeForAll)
        {
            auto me = cast(Player) caster.session.character;
            me.values.set!PLAYER_FLAGS(me.values.get!PLAYER_FLAGS | PlayerFlagsPvP.freeForAll);
            recipient.values.set!PLAYER_FLAGS(recipient.values.get!PLAYER_FLAGS | PlayerFlagsPvP.freeForAll);
        }
        else if (hostile && scenario != Scenario.unflagged)
            target.write(Opcode.CMSG_TOGGLE_PVP, [ubyte(1)]);
        const mana = caster.session.character.values.get!UNIT_FIELD_POWER1(Power.mana);
        assert(mana >= cost);
        const targetCell = cellKeyAt(targetAt.x, targetAt.y);
        origin.map(0).replicaCreated(2, targetCell, recipient.guid, encodePlayerState(recipient, 0));
        assert(origin.map(0).inLineOfSight(casterAt, targetAt) == (scenario != Scenario.wallBefore));

        const id = hostile ? (scenario == Scenario.debuff ? debuff : damage) : (scenario == Scenario.buff ? buff : heal);
        ByteWriter request;
        request.put(id);
        request.put(cast(ushort)(hostile ? TargetFlags.unitEnemy : TargetFlags.unit));
        request.putPackedGuid(recipient.guid);
        caster.write(Opcode.CMSG_CAST_SPELL, request.data);
        const initialPackets = caster.read();
        const refusedAtSource = scenario == Scenario.farBefore || scenario == Scenario.wallBefore
            || scenario == Scenario.enemy || scenario == Scenario.combat || scenario == Scenario.friendly
            || scenario == Scenario.unflagged;
        if (refusedAtSource)
        {
            const result = scenario == Scenario.farBefore ? SpellCastResult.outOfRange
                : scenario == Scenario.wallBefore ? SpellCastResult.lineOfSight
                : scenario == Scenario.enemy ? SpellCastResult.targetEnemy
                : scenario == Scenario.combat ? SpellCastResult.affectingCombat : SpellCastResult.targetFriendly;
            assert(relay.remote is null && caster.session.inWorld !is null);
            assert(bodyOf(initialPackets, Opcode.SMSG_CAST_RESULT) == castResultPacket(id, result).body_);
            assert(caster.session.character.values.get!UNIT_FIELD_POWER1(Power.mana) == mana);
            assert(recipient.values.get!UNIT_FIELD_HEALTH == startingHealth);
            continue;
        }

        assert(relay.remote !is null && caster.session.inWorld is null,
            format!"%s did not hand off: %s"(scenario, bodyOf(initialPackets, Opcode.SMSG_CAST_RESULT)));
        assert(relay.remote.character.values.get!UNIT_FIELD_POWER1(Power.mana) == mana);
        if (scenario == Scenario.heal)
            assert(relay.remote.character.values.get!UNIT_FIELD_FLAGS & UnitFlags.pvp,
                "the caster keeps their timed PvP flag during handoff");
        if (scenario == Scenario.freeForAll)
            assert(relay.remote.character.values.get!PLAYER_FLAGS & PlayerFlagsPvP.freeForAll,
                "the caster keeps their free-for-all eligibility");
        if (scenario == Scenario.farOnArrival || scenario == Scenario.wallOnArrival || scenario == Scenario.hostileWallOnArrival)
        {
            recipient.movement.position = scenario == Scenario.farOnArrival ? far : behindWall;
            owner.map(0).relocated(target.session.inWorld);
        }
        if (scenario == Scenario.flagExpiresOnArrival)
        {
            target.write(Opcode.CMSG_TOGGLE_PVP, [ubyte(0)]);
            target.session.inWorld.pvp.update(pvpFlagMs);
            assert(!(recipient.values.get!UNIT_FIELD_FLAGS & UnitFlags.pvp));
        }
        if (scenario == Scenario.cancel || scenario == Scenario.hostileCancel)
        {
            ByteWriter cancel;
            cancel.put(id);
            caster.write(Opcode.CMSG_CANCEL_CAST, cancel.data);
            assert(bodyOf(caster.read(), Opcode.SMSG_CAST_RESULT) == castResultPacket(id, SpellCastResult.interrupted).body_);
        }
        if (scenario == Scenario.heal || scenario == Scenario.damage)
        {
            caster.write(Opcode.CMSG_CAST_SPELL, request.data);
            assert(bodyOf(caster.read(), Opcode.SMSG_CAST_RESULT) == castResultPacket(id, SpellCastResult.spellInProgress).body_);
        }
        relay.remote.update(50.msecs);
        if (scenario == Scenario.wallDuringCast)
        {
            assert(opcodesOf(caster.read()).count(Opcode.SMSG_SPELL_START) == 1);
            recipient.movement.position = behindWall;
            owner.map(0).relocated(target.session.inWorld);
        }
        if (scenario == Scenario.immuneDuringCast)
        {
            assert(opcodesOf(caster.read()).count(Opcode.SMSG_SPELL_START) == 1);
            recipient.values.set!UNIT_FIELD_FLAGS(recipient.values.get!UNIT_FIELD_FLAGS | UnitFlags.immuneToPlayer);
        }
        now += 1_500.msecs;
        relay.remote.update(1_500.msecs);
        const packets = caster.read();
        const damaged = scenario == Scenario.damage || scenario == Scenario.freeForAll;
        const succeeded = scenario == Scenario.heal || scenario == Scenario.buff || damaged || scenario == Scenario.debuff;
        assert(opcodesOf(packets).count(Opcode.SMSG_SPELL_GO) == (succeeded ? 1 : 0));
        if (!succeeded && scenario != Scenario.cancel && scenario != Scenario.hostileCancel)
        {
            const result = scenario == Scenario.farOnArrival ? SpellCastResult.outOfRange
                : scenario == Scenario.flagExpiresOnArrival || scenario == Scenario.immuneDuringCast
                    ? SpellCastResult.targetFriendly : SpellCastResult.lineOfSight;
            assert(bodyOf(packets, Opcode.SMSG_CAST_RESULT) == castResultPacket(id, result).body_);
        }
        const expectedHealth = scenario == Scenario.heal ? startingHealth + 20 : damaged ? startingHealth - 20 : startingHealth;
        assert(recipient.values.get!UNIT_FIELD_HEALTH == expectedHealth);
        if (scenario == Scenario.heal)
            assert(!(relay.remote.character.values.get!UNIT_FIELD_FLAGS & UnitFlags.pvp),
                "the flag expires when its remaining time runs out");
        assert((recipient.auras.find(buff) !is null) == (scenario == Scenario.buff));
        auto slow = recipient.auras.find(debuff);
        assert((slow !is null) == (scenario == Scenario.debuff));
        if (slow !is null)
            assert(!slow.positive && slow.amount[0] == -30);
        assert(relay.remote.character.values.get!UNIT_FIELD_POWER1(Power.mana) == (succeeded ? mana - cost : mana));
        const cooldowns = relay.remote.inWorld.spells.initialCooldowns();
        assert(cooldowns.length == (succeeded ? 1 : 0));
        if (succeeded)
        {
            assert(cooldowns[0].spell == id);
            caster.write(Opcode.CMSG_CAST_SPELL, request.data);
            assert(bodyOf(caster.read(), Opcode.SMSG_CAST_RESULT) == castResultPacket(id, SpellCastResult.notReady).body_);
            relay.remote.update(50.msecs);
            assert(relay.remote.character.values.get!UNIT_FIELD_POWER1(Power.mana) == mana - cost);
            assert(opcodesOf(caster.read()).count(Opcode.SMSG_SPELL_GO) == 0);
        }
    }
}

/**
 * A cast with a cast time: started, gone after it, the damage dealt; moving interrupts the next.
 * A heal on oneself. A spell on the next swing replaces it. An item's spell takes its user home.
 */
unittest
{
    import core.time : MonoTime, msecs, seconds;
    import std.algorithm.searching : canFind;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : factionTemplateFormat, spellCastTimesFormat, spellRangeFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets : ClientGuid, ClientTeleportAck;
    import dmangos.world.character.player : HomeBind, Player;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.character.teleport : moveTo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;
    import dmangos.bytes : ByteWriter;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    import dmangos.bytes : bits = floatBits;
    context.client.spellCastTimes = typeof(context.client.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[1u, 0, 0, 0], [2u, 1500, 0, 1500]]), "SpellCastTimes.dbc");
    context.client.spellRanges = typeof(context.client.spellRanges).parse(buildDbc(spellRangeFormat,
        [[1u, bits(0), bits(30), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]), "SpellRange.dbc");
    enum uint bolt = 90001, mend = 90002, strike = 90003, home = 90004;
    with (context.data.spells)
    {
        spells[bolt] = testSpell(bolt, 2, 6, 10, 2);           // 10 damage at an enemy, 1.5 s
        spells.edit(bolt).casting.interruptFlags = 0x01;
        spells[mend] = testSpell(mend, 10, 1, 20);              // heals oneself 20
        spells[strike] = testSpell(strike, 17, 6, 11);          // next swing: weapon + 11
        spells.edit(strike).attributes = 0x4;
        spells.edit(strike).casting.dmgClass = DamageClass.melee;
        spells[home] = testSpell(home, 5, 1, 0);                // home
        spells.edit(home).casting.implicitTargetB[0] = ImplicitTarget.homeBind;
    }
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    anduin.read();
    auto me = cast(Player) anduin.session.character;
    me.spells ~= [bolt, mend, strike];
    auto keeper = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    // The innkeeper an enemy of 500 health.
    enum uint players = 1, monsters = 8;
    const humans = me.values.get!UNIT_FIELD_FACTIONTEMPLATE;
    context.client.factionTemplates = typeof(context.client.factionTemplates).parse(buildDbc(factionTemplateFormat,
        [[humans, 1, 0, players | 2, 2, monsters, 0, 0, 0, 0, 0, 0, 0, 0], [14u, 14, 0, monsters, monsters, players, 0,
        0, 0, 0, 0, 0, 0, 0]]), "FactionTemplate.dbc");
    keeper.factionTemplate = context.client.factionTemplates.lookup(14);
    keeper.values.set!UNIT_FIELD_MAXHEALTH(500u);
    keeper.values.set!UNIT_FIELD_HEALTH(500u);
    keeper.values.set!UNIT_FIELD_LEVEL(1u);

    ubyte[] castAt(uint spell, ulong target)
    {
        ByteWriter w;
        w.put(spell);
        auto t = SpellTargets(target ? TargetFlags.unit : TargetFlags.self, target);
        t.write(w);
        return w.data.dup;
    }

    // Combo points: a builder puts them on its target (at most five); a finishing move uses them (more damage
    // a point) and spends them, unless it missed.
    {
        import dmangos.world.spells.casting : SpellCastResult;

        enum uint builder = 90011, finisher = 90012;
        with (context.data.spells)
        {
            spells[builder] = testSpell(builder, 80, 6, 1);    // SPELL_EFFECT_ADD_COMBO_POINTS, 1 point
            spells[finisher] = testSpell(finisher, 2, 6, 10);  // 10 damage
            spells.edit(finisher).attributesEx = 0x00100000;   // a finishing move
            spells.edit(finisher).casting.pointsPerComboPoint[0] = 50;
        }
        auto session = anduin.session.inWorld;
        assert(session.spells.castSpell((finisher in context.data.spells.spells), SpellTargets(TargetFlags.unit, keeper.guid),
            false, 0) == SpellCastResult.casterAuraState, "none yet (a warrior is told of Overpower's state)");
        foreach (_; 0 .. 40)
        {
            if (session.spells.comboPoints >= 2)
                break;
            now += 2.seconds;
            session.spells.castSpell((builder in context.data.spells.spells), SpellTargets(TargetFlags.unit, keeper.guid), false, 0);
        }
        assert(session.spells.comboPoints == 2 && session.spells.comboTarget == keeper.guid);
        static if (!imported!"dmangos.clientversion".isTbc) // (2.4.3 sends them in their own packet)
            assert(me.values.getByte!PLAYER_FIELD_BYTES(1) == 2 && me.values.get!PLAYER__FIELD_COMBO_TARGET == keeper.guid,
                "the client sees them");
        foreach (_; 0 .. 10)
            session.spells.castSpell((builder in context.data.spells.spells), SpellTargets(TargetFlags.unit, keeper.guid), false, 0);
        assert(session.spells.comboPoints <= 5);
        const pointsBefore = session.spells.comboPoints;
        const before = keeper.values.get!UNIT_FIELD_HEALTH;
        now += 2.seconds;
        assert(session.spells.castSpell((finisher in context.data.spells.spells), SpellTargets(TargetFlags.unit, keeper.guid),
            false, 0) == SpellCastResult.ok);
        const dealt = before - keeper.values.get!UNIT_FIELD_HEALTH;
        if (session.spells.comboPoints == 0)
            assert(dealt > 10 && dealt >= (10 + 50 * pointsBefore) / 4, "a hit: more a point (a partial resist at most 75%), and they are spent");
        else
            assert(dealt == 0 && session.spells.comboPoints == pointsBefore, "a miss: they stay");
        keeper.values.set!UNIT_FIELD_HEALTH(500u);
        now += 2.seconds; // past the global cooldown
        anduin.read();
    }

    // The bolt: started, then gone 1.5 s later, its damage dealt unless resisted.
    anduin.write(Opcode.CMSG_CAST_SPELL, castAt(bolt, keeper.guid));
    assert(opcodesOf(anduin.read()) == [Opcode.SMSG_SPELL_START]);
    anduin.session.update(1000.msecs);
    assert(!opcodesOf(anduin.read()).canFind(Opcode.SMSG_SPELL_GO), "not before its time");
    anduin.session.update(600.msecs);
    const gone = opcodesOf(anduin.read());
    assert(gone.canFind(Opcode.SMSG_CAST_RESULT) && gone.canFind(Opcode.SMSG_SPELL_GO));
    assert(gone.canFind(Opcode.SMSG_SPELLNONMELEEDAMAGELOG) || gone.canFind(Opcode.SMSG_SPELLLOGMISS));
    assert(keeper.ai.inCombat, "attacked by a spell, it fights");
    if (gone.canFind(Opcode.SMSG_SPELLNONMELEEDAMAGELOG))
        assert(keeper.values.get!UNIT_FIELD_HEALTH <= 490);

    // Again, but moving interrupts it.
    anduin.write(Opcode.CMSG_CAST_SPELL, castAt(bolt, keeper.guid));
    anduin.read();
    anduin.write(Opcode.MSG_MOVE_START_FORWARD, moveTo(Position(-8949.9f, -132.4f, 83.53f, 1.97f), 1));
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_SPELL_FAILURE));
    anduin.write(Opcode.MSG_MOVE_STOP, moveTo(Position(-8949.9f, -132.4f, 83.53f, 1.97f)));
    anduin.read();

    // A heal on oneself.
    me.values.set!UNIT_FIELD_HEALTH(10u);
    anduin.write(Opcode.CMSG_CAST_SPELL, castAt(mend, 0));
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_SPELLHEALLOG));
    assert(me.values.get!UNIT_FIELD_HEALTH >= 30);

    // The strike waits for the next swing and replaces it.
    anduin.write(Opcode.CMSG_CAST_SPELL, castAt(strike, keeper.guid));
    assert(opcodesOf(anduin.read()) == [Opcode.SMSG_SPELL_START]);
    anduin.write(Opcode.CMSG_ATTACKSWING, ClientGuid(keeper.guid));
    anduin.read();
    now += 3.seconds;
    anduin.session.update(3000.msecs);
    const swung = opcodesOf(anduin.read());
    assert(swung.canFind(Opcode.SMSG_SPELL_GO) && !swung.canFind(Opcode.SMSG_ATTACKERSTATEUPDATE));

    // An item whose spell goes home.
    anduin.write(Opcode.CMSG_ATTACKSTOP, null);
    me.data.homeBind = HomeBind(0, 12, -9000, -100, 80);
    auto stone = context.data.items.edit(itemHearthstone);
    stone.details.spells[0].id = home;
    stone.details.spells[0].trigger = 0;
    import dmangos.world.core.defines : nullBag, nullSlot;
    import dmangos.world.character.inventory : InventoryResult, ItemPosCount;

    ItemPosCount[] dest;
    assert(me.inventory.canStoreNew(nullBag, nullSlot, dest, itemHearthstone, 1) == InventoryResult.ok);
    const carried = me.inventory.storeNew(dest, itemHearthstone);
    assert(carried !is null);
    ByteWriter use;
    use.put(carried.bagSlot);
    use.put(carried.slot);
    use.put(ubyte(1));
    SpellTargets(TargetFlags.self).write(use);
    now += 2.seconds; // the global cooldown is over
    anduin.write(Opcode.CMSG_USE_ITEM, use.data);
    assert(opcodesOf(anduin.read()).canFind(Opcode.MSG_MOVE_TELEPORT_ACK), "home");

    // A teleport to the spell's own place (`spell_target_position`): a mage's Teleport: Stormwind.
    {
        import dmangos.world.session.packets : ClientTeleportAck;
        import dmangos.world.data.worlddata : SpellTarget;

        anduin.write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(me.guid, 0, 0));
        anduin.read();
        enum uint teleport = 90005;
        context.data.spells.spells[teleport] = testSpell(teleport, 5, 1, 0);
        context.data.spells.spells.edit(teleport).casting.implicitTargetB[0] = ImplicitTarget.database;
        context.data.spellTargets[teleport] = SpellTarget(0, Position(-8900, -120, 85, 1));
        me.spells ~= teleport;
        now += 2.seconds;
        anduin.write(Opcode.CMSG_CAST_SPELL, castAt(teleport, 0));
        assert(opcodesOf(anduin.read()).canFind(Opcode.MSG_MOVE_TELEPORT_ACK));
        anduin.write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(me.guid, 0, 0));
        anduin.read();
        assert(me.position.x == -8900 && me.position.y == -120);
    }
}

/**
 * A channelled spell: `MSG_CHANNEL_START` and the caster's channel fields, `MSG_CHANNEL_UPDATE` when
 * its time is up; moving cuts it short, and its aura on the target goes with it.
 */
unittest
{
    import core.time : MonoTime, msecs, seconds;
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteWriter;
    import dmangos.dbc : buildDbc;
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.data.clientdata : spellCastTimesFormat, spellDurationFormat, spellRangeFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : MovementInfo, Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes;
    import dmangos.world.character.player : Player;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    import dmangos.bytes : bits = floatBits;
    context.client.spellCastTimes = typeof(context.client.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[1u, 0, 0, 0]]), "SpellCastTimes.dbc");
    context.client.spellRanges = typeof(context.client.spellRanges).parse(buildDbc(spellRangeFormat,
        [[1u, bits(0), bits(30), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]), "SpellRange.dbc");
    context.client.spellDurations = typeof(context.client.spellDurations).parse(buildDbc(spellDurationFormat,
        [[1u, 3000, 0, 3000]]), "SpellDuration.dbc");
    enum uint drain = 95400;
    context.data.spells.spells[drain] = testSpell(drain, 6, 6, 2); // 2 damage a second, channelled for 3 s
    with (*context.data.spells.spells.edit(drain))
    {
        casting.applyAuraName[0] = AuraType.periodicDamage;
        casting.amplitude[0] = 1000;
        casting.durationIndex = 1;
        casting.dmgClass = DamageClass.none;
        casting.channelInterruptFlags = 0x08; // moving ends it
        attributesEx = 0x04;
    }
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto me = cast(Player) anduin.session.character;
    me.spells ~= drain;
    anduin.read();
    auto keeper = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    keeper.values.set!UNIT_FIELD_MAXHEALTH(500u);
    keeper.values.set!UNIT_FIELD_HEALTH(500u);
    void cast_()
    {
        ByteWriter w;
        w.put(drain);
        SpellTargets(TargetFlags.unit, keeper.guid).write(w);
        anduin.write(Opcode.CMSG_CAST_SPELL, w.data);
    }
    void tick(int ms)
    {
        now += ms.msecs;
        anduin.session.update(ms.msecs);
        context.map(0).update(ms.msecs);
    }

    cast_();
    assert(opcodesOf(anduin.read()).canFind(Opcode.MSG_CHANNEL_START));
    assert(me.values.get!UNIT_CHANNEL_SPELL == drain && me.values.get!UNIT_FIELD_CHANNEL_OBJECT == keeper.guid);
    tick(1500);
    tick(1600);
    assert(opcodesOf(anduin.read()).canFind(Opcode.MSG_CHANNEL_UPDATE), "its time is up");
    assert(me.values.get!UNIT_CHANNEL_SPELL == 0);

    // Again, and the player walks away: cut short, its aura gone from the innkeeper.
    now += 3.seconds;
    cast_();
    assert(keeper.auras.find(drain) !is null);
    anduin.read();
    MovementInfo step = me.movement;
    step.flags = 0x1; // forward
    ByteWriter w;
    step.write(w);
    anduin.write(Opcode.MSG_MOVE_START_FORWARD, w.data);
    const cut = opcodesOf(anduin.read());
    assert(cut.canFind(Opcode.MSG_CHANNEL_UPDATE) && keeper.auras.find(drain) is null && me.values.get!UNIT_CHANNEL_SPELL == 0);
}

/**
 * Fishing: the bobber on the water, the channel at it; used before the bite nothing is hooked; after
 * the bite (its splash) a skilled angler's catch is looted from the zone's `fishing_loot_template`.
 */
unittest
{
    import core.time : MonoTime, msecs;
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteWriter;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : spellCastTimesFormat, spellDurationFormat, spellRangeFormat;
    import dmangos.world.objects.gameobject : GameObject, GameObjectTemplate, GameObjectType;
    import dmangos.world.character.loot : lootRow, LootStore;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.character.player : Player;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    import dmangos.bytes : bits = floatBits;
    context.client.spellCastTimes = typeof(context.client.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[1u, 0, 0, 0]]), "SpellCastTimes.dbc");
    context.client.spellRanges = typeof(context.client.spellRanges).parse(buildDbc(spellRangeFormat,
        [[1u, bits(10), bits(20), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]), "SpellRange.dbc");
    context.client.spellDurations = typeof(context.client.spellDurations).parse(buildDbc(spellDurationFormat,
        [[1u, 20_000, 0, 20_000]]), "SpellDuration.dbc");
    enum uint fishing = 95500, bobberEntry = 9030;
    context.data.spells.spells[fishing] = testSpell(fishing, 50, 1, 0);
    with (*context.data.spells.spells.edit(fishing))
    {
        miscValue[0] = bobberEntry;
        casting.durationIndex = 1;
        casting.dmgClass = DamageClass.none;
        attributesEx = 0x04; // channelled
    }
    GameObjectTemplate bobberTemplate = {entry: bobberEntry, type: GameObjectType.fishingNode, displayId: 668,
        name: "Fishing Bobber"};
    context.data.gameObjectTemplates[bobberEntry] = bobberTemplate;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto me = cast(Player) anduin.session.character;
    me.spells ~= fishing;
    me.setSkill(356, 100, 150);
    context.data.fishingBaseSkill[me.data.zone] = 1;
    context.data.loot.fishing = new LootStore("fishing_loot_template");
    context.data.loot.fishing.add(me.data.zone, lootRow(itemJerky, 100, 0, 1, 1, 0));
    anduin.read();
    auto map = context.map(0);
    map.waterForTests = 80; // a lake all round
    GameObject bobberNow()
    {
        foreach (o; map.objectsNear(me.position, 30))
            if (auto go = cast(GameObject) o)
                if (go.type == GameObjectType.fishingNode)
                    return go;
        return null;
    }
    void cast_()
    {
        ByteWriter w;
        w.put(fishing);
        SpellTargets(TargetFlags.self, 0).write(w);
        anduin.write(Opcode.CMSG_CAST_SPELL, w.data);
    }
    void tick(int ms)
    {
        now += ms.msecs;
        anduin.session.update(ms.msecs);
    }

    // No fishing pole worn: refused (`SPELL_FAILED_EQUIPPED_ITEM_CLASS`, with the class and subclasses wanted).
    context.data.spells.spells.edit(fishing).equippedItemClass = 2;           // a weapon
    context.data.spells.spells.edit(fishing).equippedItemSubClassMask = 1 << 20; // a fishing pole
    cast_();
    assert(bobberNow() is null && opcodesOf(anduin.read()).canFind(Opcode.SMSG_CAST_RESULT), "no pole");
    context.data.spells.spells.edit(fishing).equippedItemClass = -1;

    cast_();
    auto bob = bobberNow();
    assert(bob !is null && bob.owner == me.guid && me.values.get!UNIT_FIELD_CHANNEL_OBJECT == bob.guid, "cast out");
    anduin.read();
    anduin.write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(bob.guid));
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_FISH_NOT_HOOKED) && bobberNow() is null, "too soon");

    now += 2000.msecs;
    cast_();
    bob = bobberNow();
    anduin.read();
    bool splashed;
    foreach (_; 0 .. 18) // the bite comes 3 to 17 seconds before the 20 end
    {
        tick(1000);
        if (opcodesOf(anduin.read()).canFind(Opcode.SMSG_GAMEOBJECT_CUSTOM_ANIM))
        {
            splashed = true;
            break;
        }
    }
    assert(splashed, "the splash");
    anduin.write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(bob.guid));
    const caught = anduin.read();
    assert(opcodesOf(caught).canFind(Opcode.SMSG_LOOT_RESPONSE), "a catch");

    // A school of fish where the bobber lands: the catch is its own, and it is counted.
    import dmangos.world.objects.gameobject : GameObjectSpawn;

    GameObjectTemplate school = {entry: 9031, type: GameObjectType.fishingHole, displayId: 1, name: "School"};
    school.data[1] = 777; // its loot
    school.data[2] = 2;
    school.data[3] = 2;   // two catches
    context.data.gameObjectTemplates[9031] = school;
    context.data.loot.gameObject.add(777, lootRow(itemSword, 100, 0, 1, 1, 0));
    const at = me.position;
    context.data.gameObjectSpawns ~= GameObjectSpawn(90031, 9031, 0, at.x + 15, at.y, 80, 0, [0, 0, 0, 0], 60);
    auto hole = context.objectFactory.make(context.data.gameObjectSpawns[$ - 1]);
    map.addObject(hole);
    now += 2000.msecs;
    cast_();
    bob = bobberNow();
    anduin.read();
    foreach (_; 0 .. 18)
    {
        tick(1000);
        if (opcodesOf(anduin.read()).canFind(Opcode.SMSG_GAMEOBJECT_CUSTOM_ANIM))
            break;
    }
    anduin.write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(bob.guid));
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_LOOT_RESPONSE) && hole.loot !is null && hole.holeMaxCatches == 2,
        "the school's catch");

    // Waters too hard for the angler: the fish escapes; or, if the server gives it, junk (entry 0).
    context.data.fishingBaseSkill[me.data.zone] = 500;
    context.data.loot.fishing.add(0, lootRow(itemShirt, 100, 0, 1, 1, 0));
    auto reelIn()
    {
        now += 2000.msecs;
        cast_();
        bob = bobberNow();
        anduin.read();
        foreach (_; 0 .. 18)
        {
            tick(1000);
            if (opcodesOf(anduin.read()).canFind(Opcode.SMSG_GAMEOBJECT_CUSTOM_ANIM))
                break;
        }
        anduin.write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(bob.guid));
        return anduin.read();
    }
    assert(opcodesOf(reelIn()).canFind(Opcode.SMSG_FISH_ESCAPED), "it got away");
    context.config.skillFailLootFishing = true;
    assert(opcodesOf(reelIn()).canFind(Opcode.SMSG_LOOT_RESPONSE), "junk");

    import dmangos.world.core.context : WorldContext;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.session.inworld : ArrivalAction;
    import dmangos.world.cluster.replication : encodeState;

    now += 2000.msecs;
    cast_();
    bob = bobberNow();
    assert(bob !is null);
    const originalBobber = bob.guid;
    tick(1500);
    auto destination = new WorldContext(context.config, db, context.data, context.client);
    destination.clock = () => now;
    auto relay = new TestPlayerRelay(context, destination);
    auto nextMap = destination.map(0);
    auto anchor = destination.spawnEditor.spawnGameObjectAt(nextMap, school.entry, at, false);
    map.replicaCreated(2, cellKeyAt(at.x, at.y), anchor.guid, encodeState(anchor, 0));
    assert(anduin.session.inWorld.actAtReplica(anchor.guid, ArrivalAction.init));
    assert(relay.remote !is null && map.gameObjectAt(originalBobber) is null);
    auto moved = nextMap.gameObjectAt(originalBobber);
    assert(moved !is null && moved.owner == me.guid && moved.position == bob.position);
    assert(relay.remote.character.values.get!UNIT_FIELD_CHANNEL_OBJECT == originalBobber);
    anduin.read();
    bool movedSplash;
    foreach (_; 0 .. 16)
    {
        now += 1000.msecs;
        relay.remote.update(1000.msecs);
        if (opcodesOf(anduin.read()).canFind(Opcode.SMSG_GAMEOBJECT_CUSTOM_ANIM))
        {
            movedSplash = true;
            break;
        }
    }
    assert(movedSplash, "the original bobber splashes on the new owner");
    anduin.write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(originalBobber));
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_LOOT_RESPONSE));
}

/**
 * Area and chain targets: a spell around the caster (`TARGET_CASTER_COORDINATES` with
 * `TARGET_ALL_ENEMY_IN_AREA`) hits every enemy within its radius, and a chained one jumps from its
 * target to the next enemy within 10 yards.
 */
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteWriter;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : factionTemplateFormat, spellCastTimesFormat, spellRadiusFormat,
        spellRangeFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes;
    import dmangos.world.character.player : Player;
    import dmangos.world.spells.casting : ImplicitTarget, SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    import dmangos.bytes : bits = floatBits;
    context.client.spellCastTimes = typeof(context.client.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[1u, 0, 0, 0]]), "SpellCastTimes.dbc");
    context.client.spellRanges = typeof(context.client.spellRanges).parse(buildDbc(spellRangeFormat,
        [[1u, bits(0), bits(30), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]), "SpellRange.dbc");
    context.client.spellRadii = typeof(context.client.spellRadii).parse(buildDbc(spellRadiusFormat,
        [[1u, bits(10), 0, 0]]), "SpellRadius.dbc");
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto me = cast(Player) anduin.session.character;
    const humans = me.values.get!UNIT_FIELD_FACTIONTEMPLATE;
    enum uint players = 1, monsters = 8;
    context.client.factionTemplates = typeof(context.client.factionTemplates).parse(buildDbc(factionTemplateFormat,
        [[humans, 1, 0, players | 2, 2, monsters, 0, 0, 0, 0, 0, 0, 0, 0], [14u, 14, 0, monsters, 0, players, 0, 0, 0,
        0, 0, 0, 0, 0]]), "FactionTemplate.dbc");
    auto map = context.map(0);
    auto keeper = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    auto trainer = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureTrainer, trainerSpawn));
    foreach (c; [keeper, trainer])
    {
        c.factionTemplate = context.client.factionTemplates.lookup(14);
        c.values.set!UNIT_FIELD_FACTIONTEMPLATE(14u);
        c.values.set!UNIT_FIELD_MAXHEALTH(500u);
        c.values.set!UNIT_FIELD_HEALTH(500u);
    }
    enum uint blast = 95600, bolt = 95601;
    context.data.spells.spells[blast] = testSpell(blast, 2, ImplicitTarget.casterSource, 20);
    with (context.data.spells.spells.edit(blast).casting)
    {
        implicitTargetB[0] = ImplicitTarget.enemiesAroundSource;
        radiusIndex[0] = 1;
        dmgClass = DamageClass.none;
    }
    context.data.spells.spells[bolt] = testSpell(bolt, 2, ImplicitTarget.enemy, 20);
    with (context.data.spells.spells.edit(bolt).casting)
    {
        chainTarget[0] = 2;
        dmgClass = DamageClass.none;
    }
    me.spells ~= [blast, bolt];
    anduin.read();

    ByteWriter w;
    w.put(blast);
    SpellTargets(TargetFlags.self, 0).write(w);
    anduin.write(Opcode.CMSG_CAST_SPELL, w.data);
    assert(keeper.values.get!UNIT_FIELD_HEALTH < 500 && trainer.values.get!UNIT_FIELD_HEALTH < 500, "both within 10 yards");

    const keeperBefore = keeper.values.get!UNIT_FIELD_HEALTH, trainerBefore = trainer.values.get!UNIT_FIELD_HEALTH;
    anduin.session.inWorld.spells.castTriggeredAt(bolt, keeper.guid); // past the global cooldown
    assert(keeper.values.get!UNIT_FIELD_HEALTH < keeperBefore && trainer.values.get!UNIT_FIELD_HEALTH < trainerBefore,
        "the bolt jumped to the trainer");

    // Spell power: +35 fire damage done (an aura), on an instant fire spell: 35 * 1.5 / 3.5 = 15 more.
    {
        import dmangos.world.spells.auras : AuraType, makeAura;

        enum uint power = 95603, fire = 95604;
        context.data.spells.spells[power] = testSpell(power, 6, ImplicitTarget.caster, 35);
        context.data.spells.spells.edit(power).casting.applyAuraName[0] = AuraType.modDamageDone;
        context.data.spells.spells.edit(power).miscValue[0] = 1 << 2; // fire
        context.data.spells.spells[fire] = testSpell(fire, 2, ImplicitTarget.enemy, 20);
        context.data.spells.spells.edit(fire).casting.school = 2;
        context.data.spells.spells.edit(fire).casting.dmgClass = DamageClass.none;
        context.data.spells.spells.edit(fire).attributesEx2 |= 0x20000000; // no crit
        auto aura = makeAura((power in context.data.spells.spells), me.guid, 1, -1, true, [35, 0, 0]);
        aura.passive = true;
        anduin.session.inWorld.auras.add(aura);
        keeper.values.set!UNIT_FIELD_LEVEL(me.values.get!UNIT_FIELD_LEVEL); // no resist from levels
        const before = keeper.values.get!UNIT_FIELD_HEALTH;
        anduin.session.inWorld.spells.castTriggeredAt(fire, keeper.guid);
        assert(keeper.values.get!UNIT_FIELD_HEALTH == before - 35, "20 and 15 of spell power");

        // Healing power: +35 healing done on an instant heal of 20: 35 more.
        enum uint healing = 95605, mend = 95606;
        context.data.spells.spells[healing] = testSpell(healing, 6, ImplicitTarget.caster, 35);
        context.data.spells.spells.edit(healing).casting.applyAuraName[0] = AuraType.modHealingDone;
        context.data.spells.spells[mend] = testSpell(mend, 10, ImplicitTarget.caster, 20);
        context.data.spells.spells.edit(mend).attributesEx2 |= 0x20000000; // no crit
        auto healAura = makeAura((healing in context.data.spells.spells), me.guid, 1, -1, true, [35, 0, 0]);
        healAura.passive = true;
        anduin.session.inWorld.auras.add(healAura);
        me.values.set!UNIT_FIELD_MAXHEALTH(500u);
        me.values.set!UNIT_FIELD_HEALTH(100u);
        anduin.session.inWorld.spells.castTriggeredAt(mend, me.guid);
        assert(me.values.get!UNIT_FIELD_HEALTH == 100 + 20 + 15, "20 and 15 of healing power");
    }

    // A missile at 10 yards a second: nothing on release, its damage when it arrives (about 2.7 yards off).
    import core.time : msecs;

    enum uint missile = 95602;
    context.data.spells.spells[missile] = testSpell(missile, 2, ImplicitTarget.enemy, 20);
    context.data.spells.spells.edit(missile).casting.speed = 10;
    context.data.spells.spells.edit(missile).casting.dmgClass = DamageClass.none;
    const flying = keeper.values.get!UNIT_FIELD_HEALTH;
    anduin.session.inWorld.spells.castTriggeredAt(missile, keeper.guid);
    assert(keeper.values.get!UNIT_FIELD_HEALTH == flying, "still in flight");
    anduin.session.update(400.msecs);
    assert(keeper.values.get!UNIT_FIELD_HEALTH < flying, "arrived");

    // A sword's chance on hit (100%): a hit with it casts its spell at the victim.
    {
        import dmangos.world.combat : AttackType;
        import dmangos.world.core.defines : equipmentSlotMainhand, inventorySlotBag0;
        import dmangos.world.session.packets : ClientItemPos;

        enum uint smite = 95607;
        context.data.spells.spells[smite] = testSpell(smite, 2, ImplicitTarget.enemy, 25);
        context.data.spells.spells.edit(smite).casting.school = 1; // holy: not resisted
        context.data.spells.spells.edit(smite).casting.dmgClass = DamageClass.none;
        context.data.spells.spells.edit(smite).casting.procChance = 100;
        context.data.spells.spells.edit(smite).attributesEx2 |= 0x20000000; // no crit
        context.data.items.edit(itemSword).details.spells[0].id = smite;
        context.data.items.edit(itemSword).details.spells[0].trigger = 2; // chance on hit
        anduin.session.inWorld.storeLoot(itemSword, 1, 0, false);
        anduin.read();
        ubyte slot;
        foreach (s; ubyte(23) .. ubyte(39))
            if (const item = me.inventory[inventorySlotBag0, s])
                if (item.entry == itemSword)
                    slot = s;
        anduin.write(Opcode.CMSG_AUTOEQUIP_ITEM, ClientItemPos(inventorySlotBag0, slot));
        anduin.read();
        assert(me.inventory.equipped(equipmentSlotMainhand) !is null);
        const struck = keeper.values.get!UNIT_FIELD_HEALTH;
        anduin.session.inWorld.melee.castItemCombatSpells(anduin.session.inWorld.map.unitOf(keeper), AttackType.mainHand);
        assert(keeper.values.get!UNIT_FIELD_HEALTH == struck - 25, "the proc");
        anduin.session.inWorld.melee.castItemCombatSpells(anduin.session.inWorld.map.unitOf(keeper), AttackType.offHand);
        assert(keeper.values.get!UNIT_FIELD_HEALTH == struck - 25, "not for the other hand");

        // An enchantment instead (a poison: its spell 100% of the time, by its amount): it procs too.
        import dmangos.world.character.enchantments : EnchantmentEffect, EnchantmentType;

        context.data.items.edit(itemSword).details.spells[0].id = 0;
        enum uint poison = 9001;
        context.data.enchantmentEffects[poison] = [EnchantmentEffect(EnchantmentType.combatSpell, 100, smite),
            EnchantmentEffect.init, EnchantmentEffect.init];
        auto sword = me.inventory.equipped(equipmentSlotMainhand);
        anduin.session.inWorld.enchanting.enchantItem(sword.fullGuid, poison, true, 1800);
        anduin.read();
        const poisoned = keeper.values.get!UNIT_FIELD_HEALTH;
        anduin.session.inWorld.melee.castItemCombatSpells(anduin.session.inWorld.map.unitOf(keeper), AttackType.mainHand);
        assert(keeper.values.get!UNIT_FIELD_HEALTH == poisoned - 25, "the enchantment's proc");
    }
}

/// A persistent area aura: a spot on the ground that hurts the creatures in it every tick, for its duration.
unittest
{
    import core.time : MonoTime, msecs;
    import dmangos.bytes : ByteWriter;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : factionTemplateFormat, spellCastTimesFormat, spellDurationFormat,
        spellRadiusFormat, spellRangeFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.dynobject : DynamicObject;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes;
    import dmangos.world.character.player : Player;
    import dmangos.world.spells.casting : ImplicitTarget, SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    import dmangos.bytes : bits = floatBits;
    context.client.spellCastTimes = typeof(context.client.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[1u, 0, 0, 0]]), "SpellCastTimes.dbc");
    context.client.spellRanges = typeof(context.client.spellRanges).parse(buildDbc(spellRangeFormat,
        [[1u, bits(0), bits(30), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]), "SpellRange.dbc");
    context.client.spellRadii = typeof(context.client.spellRadii).parse(buildDbc(spellRadiusFormat,
        [[1u, bits(8), 0, 0]]), "SpellRadius.dbc");
    context.client.spellDurations = typeof(context.client.spellDurations).parse(buildDbc(spellDurationFormat,
        [[1u, 3000, 0, 3000]]), "SpellDuration.dbc");
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto me = cast(Player) anduin.session.character;
    const humans = me.values.get!UNIT_FIELD_FACTIONTEMPLATE;
    context.client.factionTemplates = typeof(context.client.factionTemplates).parse(buildDbc(factionTemplateFormat,
        [[humans, 1, 0, 1 | 2, 2, 8, 0, 0, 0, 0, 0, 0, 0, 0], [14u, 14, 0, 8, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0]]),
        "FactionTemplate.dbc");
    auto map = context.map(0);
    auto keeper = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    keeper.factionTemplate = context.client.factionTemplates.lookup(14);
    keeper.values.set!UNIT_FIELD_MAXHEALTH(500u);
    keeper.values.set!UNIT_FIELD_HEALTH(500u);
    enum uint consecrate = 95700;
    context.data.spells.spells[consecrate] = testSpell(consecrate, 27, ImplicitTarget.caster, 10);
    context.data.spells.spells.edit(consecrate).attributesEx2 |= 0x20000000; // SPELL_ATTR_EX2_CANT_CRIT: even ticks
    with (context.data.spells.spells.edit(consecrate).casting)
    {
        radiusIndex[0] = 1;
        durationIndex = 1;
        amplitude[0] = 1000;
        dmgClass = DamageClass.none;
    }
    me.spells ~= consecrate;
    anduin.read();
    ByteWriter w;
    w.put(consecrate);
    SpellTargets(TargetFlags.self, 0).write(w);
    anduin.write(Opcode.CMSG_CAST_SPELL, w.data);
    DynamicObject spot;
    foreach (o; map.objectsNear(me.position, 5))
        if (auto d = cast(DynamicObject) o)
            spot = d;
    assert(spot !is null, "the spot on the ground");
    foreach (_; 0 .. 4)
    {
        now += 1000.msecs;
        anduin.session.update(1000.msecs);
    }
    assert(keeper.values.get!UNIT_FIELD_HEALTH == 500 - 3 * 10, "three ticks of 10");
    assert(map.findObject(spot.guid) is null, "gone after its 3 seconds");

    // A ground effect that slows (a frost trap's): those inside are held slowed, not hurt.
    import dmangos.world.spells.auras : AuraType;

    enum uint frostTrap = 95701;
    context.data.spells.spells[frostTrap] = testSpell(frostTrap, 27, ImplicitTarget.caster, -60);
    with (context.data.spells.spells.edit(frostTrap).casting)
    {
        applyAuraName[0] = AuraType.modDecreaseSpeed;
        radiusIndex[0] = 1;
        durationIndex = 1;
        dmgClass = DamageClass.none;
    }
    me.spells ~= frostTrap;
    ByteWriter w2;
    w2.put(frostTrap);
    SpellTargets(TargetFlags.self, 0).write(w2);
    anduin.write(Opcode.CMSG_CAST_SPELL, w2.data);
    now += 1000.msecs;
    anduin.session.update(1000.msecs);
    assert(keeper.auras.find(frostTrap) !is null, "slowed while inside");
    assert(keeper.values.get!UNIT_FIELD_HEALTH == 500 - 3 * 10, "and not hurt");
}

/// Cooldowns last through a logout: saved, read back at login, and shown in `SMSG_INITIAL_SPELLS`.
unittest
{
    import core.time : MonoTime, seconds;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.bytes : ByteReader;
    import dmangos.serialization : deserialize;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.session.packets : ClientPlayerLogin, InitialCooldown, ServerInitialSpells;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.spells : SpellInfo;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto shout = SpellInfo(29100);
    shout.effect[0] = SpellEffect.dummy; // dummy
    shout.implicitTargetA[0] = ImplicitTarget.caster;
    shout.recoveryTime = 60_000;
    context.data.spells.spells[29100] = shout;
    const spell = (29100 in context.data.spells.spells);

    auto hero = loggedIn(context, db, 7, "Varian", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.administrator);
    hero.read();
    assert(hero.session.inWorld.spells.castSpell(spell, SpellTargets(TargetFlags.self, 0), false, 0) == SpellCastResult.ok);
    now += 2.seconds; // past the global cooldown
    assert(hero.session.inWorld.spells.castSpell(spell, SpellTargets(TargetFlags.self, 0), false, 0) == SpellCastResult.notReady);
    hero.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    hero.read();
    assert(db.loadCooldowns(7).length == 1, "saved");

    now += 10.seconds;
    hero.write(Opcode.CMSG_PLAYER_LOGIN, ClientPlayerLogin(7));
    InitialCooldown[] shown;
    foreach (p; hero.read())
        if (p.opcode == Opcode.SMSG_INITIAL_SPELLS)
        {
            auto r = ByteReader(p.body_);
            shown = deserialize!ServerInitialSpells(r).cooldowns;
        }
    assert(shown.length == 1 && shown[0].spell == 29100 && shown[0].spellMs > 40_000 && shown[0].spellMs <= 50_000,
        "the client is told: about 48 s left");
    assert(hero.session.inWorld.spells.castSpell(spell, SpellTargets(TargetFlags.self, 0), false, 0) == SpellCastResult.notReady);
    now += 50.seconds;
    assert(hero.session.inWorld.spells.castSpell(spell, SpellTargets(TargetFlags.self, 0), false, 0) == SpellCastResult.ok, "over");
}

/// Talents' spell modifiers in a cast: a percent off the cost of the spells of its mask, not others'.
unittest
{
    import core.time : MonoTime, seconds;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.character.player : Player;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.spells.modifiers : SpellModOp;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields : UNIT_FIELD_POWER1;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    SpellInfo blast(uint id, ulong flags)
    {
        auto s = SpellInfo(id);
        s.effect[0] = SpellEffect.dummy; // dummy
        s.implicitTargetA[0] = ImplicitTarget.caster;
        s.casting.manaCost = 100;
        s.casting.spellFamilyName = 3;
        s.casting.spellFamilyFlags = flags;
        return s;
    }
    context.data.spells.spells[29101] = blast(29101, 0x1);
    context.data.spells.spells[29102] = blast(29102, 0x2);
    auto talent = SpellInfo(29103);
    talent.effect[0] = SpellEffect.applyAura;
    talent.casting.applyAuraName[0] = AuraType.addPctModifier;
    talent.miscValue[0] = SpellModOp.cost;
    talent.itemType[0] = 0x1;
    talent.casting.spellFamilyName = 3;
    context.data.spells.spells[29103] = talent;

    auto mage = loggedIn(context, db, 7, "Jaina", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player, raceOrc);
    mage.read();
    auto me = cast(Player) mage.session.character;
    bool isNew;
    me.auras.apply(makeAura((29103 in context.data.spells.spells), me.guid, 10, -1, true, [-50, 0, 0]), me.values, isNew);
    me.values.set!UNIT_FIELD_POWER1(1000u);
    assert(mage.session.inWorld.spells.castSpell((29101 in context.data.spells.spells), SpellTargets(TargetFlags.self, 0), false, 0)
        == SpellCastResult.ok);
    assert(me.values.get!UNIT_FIELD_POWER1 == 950, "half the cost");
    now += 2.seconds;
    assert(mage.session.inWorld.spells.castSpell((29102 in context.data.spells.spells), SpellTargets(TargetFlags.self, 0), false, 0)
        == SpellCastResult.ok);
    assert(me.values.get!UNIT_FIELD_POWER1 == 850, "not of its mask: the whole cost");

    // With a charge (Clearcasting): spent by the first spell it changes, not by one it does not; then gone.
    me.auras.remove(me.auras.find(29103), me.values);
    auto charged = makeAura((29103 in context.data.spells.spells), me.guid, 10, -1, true, [-50, 0, 0]);
    charged.charges = 1;
    me.auras.apply(charged, me.values, isNew);
    now += 2.seconds;
    assert(mage.session.inWorld.spells.castSpell((29102 in context.data.spells.spells), SpellTargets(TargetFlags.self, 0), false, 0)
        == SpellCastResult.ok);
    assert(me.auras.find(29103) !is null, "not spent by a spell it did not change");
    now += 2.seconds;
    assert(mage.session.inWorld.spells.castSpell((29101 in context.data.spells.spells), SpellTargets(TargetFlags.self, 0), false, 0)
        == SpellCastResult.ok);
    assert(me.values.get!UNIT_FIELD_POWER1 == 700, "half the cost, once");
    assert(me.auras.find(29103) is null, "its charge spent: gone");
    now += 2.seconds;
    assert(mage.session.inWorld.spells.castSpell((29101 in context.data.spells.spells), SpellTargets(TargetFlags.self, 0), false, 0)
        == SpellCastResult.ok);
    assert(me.values.get!UNIT_FIELD_POWER1 == 600, "the whole cost again");
}

/// Struck in melee: a damage shield hurts the attacker; an aura that procs on being struck casts its spell, until out of charges.
unittest
{
    import core.time : MonoTime;
    import dmangos.dbc : buildDbc;
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.data.clientdata : spellCastTimesFormat, spellRangeFormat;
    import dmangos.world.combat : MeleeDamage, MeleeHitOutcome;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.spells.casting : ImplicitTarget;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.character.player : Player;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.combat.unit : Blow;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    import dmangos.bytes : bits = floatBits;
    context.client.spellCastTimes = typeof(context.client.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[1u, 0, 0, 0]]), "SpellCastTimes.dbc");
    context.client.spellRanges = typeof(context.client.spellRanges).parse(buildDbc(spellRangeFormat,
        [[1u, bits(0), bits(30), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]), "SpellRange.dbc");
    enum uint thorns = 95700, shield = 95701, bolt = 95702;
    with (context.data.spells)
    {
        spells[thorns] = testSpell(thorns, 6, ImplicitTarget.caster, 3);
        spells.edit(thorns).casting.applyAuraName[0] = AuraType.damageShield;
        spells.edit(thorns).casting.school = 3; // nature
        spells[bolt] = testSpell(bolt, 2, ImplicitTarget.enemy, 10);
        spells.edit(bolt).casting.school = 1; // holy: not resisted
        spells.edit(bolt).casting.dmgClass = DamageClass.none;
        spells.edit(bolt).attributesEx2 |= 0x20000000; // no crit
        spells[shield] = testSpell(shield, 6, ImplicitTarget.caster, 0);
        spells.edit(shield).casting.applyAuraName[0] = AuraType.procTriggerSpell;
        spells.edit(shield).triggerSpell[0] = bolt;
        spells.edit(shield).casting.procFlags = 0x8; // struck in melee
        spells.edit(shield).casting.procChance = 100;
        spells.edit(shield).casting.procCharges = 2;
    }
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto me = cast(Player) anduin.session.character;
    anduin.read();
    auto session = anduin.session.inWorld;
    auto keeper = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    keeper.values.set!UNIT_FIELD_MAXHEALTH(500u);
    keeper.values.set!UNIT_FIELD_HEALTH(500u);
    me.values.set!UNIT_FIELD_MAXHEALTH(1000u);
    me.values.set!UNIT_FIELD_HEALTH(1000u);
    auto attacker = context.map(0).unitOf(keeper);
    MeleeDamage d;
    d.attacker = keeper.guid;
    d.target = me.guid;
    d.damage = 5;
    d.outcome = MeleeHitOutcome.normal;

    session.auras.add(makeAura(thorns in context.data.spells.spells, me.guid, 1, -1, true, [3, 0, 0]));
    session.sufferDamage(attacker, 5, Blow.swing(d));
    assert(keeper.values.get!UNIT_FIELD_HEALTH == 497, "thorns");
    d.outcome = MeleeHitOutcome.miss;
    session.sufferDamage(attacker, 0, Blow.swing(d));
    assert(keeper.values.get!UNIT_FIELD_HEALTH == 497, "a miss: nothing");

    session.auras.add(makeAura(shield in context.data.spells.spells, me.guid, 1, -1, true, [0, 0, 0]));
    d.outcome = MeleeHitOutcome.normal;
    session.sufferDamage(attacker, 5, Blow.swing(d));
    assert(keeper.values.get!UNIT_FIELD_HEALTH == 497 - 3 - 10, "thorns and the shield's bolt");
    session.sufferDamage(attacker, 5, Blow.swing(d));
    assert(keeper.values.get!UNIT_FIELD_HEALTH == 497 - 26, "its second charge");
    assert(!me.auras.has(AuraType.procTriggerSpell), "out of charges: gone");
    session.sufferDamage(attacker, 5, Blow.swing(d));
    assert(keeper.values.get!UNIT_FIELD_HEALTH == 497 - 29, "thorns alone");

    // An aura that procs on a damaging spell: the bolt brings a second bolt, and that one nothing more.
    enum uint echo = 95703;
    context.data.spells.spells[echo] = testSpell(echo, 6, ImplicitTarget.caster, 0);
    with (*context.data.spells.spells.edit(echo))
    {
        casting.applyAuraName[0] = AuraType.procTriggerSpell;
        triggerSpell[0] = bolt;
        casting.procFlags = 0x10000;
        casting.procChance = 100;
    }
    session.auras.add(makeAura(echo in context.data.spells.spells, me.guid, 1, -1, true, [0, 0, 0]));
    const before = keeper.values.get!UNIT_FIELD_HEALTH;
    session.spells.castTriggeredAt(bolt, keeper.guid);
    assert(keeper.values.get!UNIT_FIELD_HEALTH == before - 20, "two bolts, not more");
}

/// Dispelling: magic only where it hurts, by dispel type, a friend's harmful magic too.
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.character.player : Player;
    import dmangos.world.spells.casting : ImplicitTarget;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto me = cast(Player) anduin.session.character;
    anduin.read();
    auto session = anduin.session.inWorld;
    enum uint hex = 95800, blessing = 95801, curse = 95802, dispelMagic = 95803, removeCurse = 95804;
    with (context.data.spells)
    {
        foreach (id; [hex, blessing, curse])
        {
            spells[id] = testSpell(id, 6, ImplicitTarget.caster, 1);
            spells.edit(id).casting.applyAuraName[0] = AuraType.modStat;
            spells.edit(id).casting.dispel = id == curse ? 2 : 1;
        }
        spells[dispelMagic] = testSpell(dispelMagic, 38, ImplicitTarget.caster, 2);
        spells.edit(dispelMagic).miscValue[0] = 1;
        spells[removeCurse] = testSpell(removeCurse, 38, ImplicitTarget.caster, 1);
        spells.edit(removeCurse).miscValue[0] = 2;
    }
    const(SpellInfo)* s(uint id) { return id in context.data.spells.spells; }
    session.auras.add(makeAura(s(hex), 1, 1, -1, false, [1, 0, 0]));
    session.auras.add(makeAura(s(blessing), me.guid, 1, -1, true, [1, 0, 0]));
    session.auras.add(makeAura(s(curse), 1, 1, -1, false, [1, 0, 0]));
    anduin.read();
    session.spells.dispelEffect(s(dispelMagic), 0, me.guid, 2);
    assert(me.auras.find(hex) is null && me.auras.find(blessing) !is null && me.auras.find(curse) !is null,
        "harmful magic only");
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_SPELLDISPELLOG));
    session.spells.dispelEffect(s(removeCurse), 0, me.guid, 1);
    assert(me.auras.find(curse) is null && me.auras.find(blessing) !is null, "the curse");

    // A creature it may attack: its harmful magic stays, its helpful magic is purged.
    auto keeper = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    keeper.auras.list ~= makeAura(s(hex), 1, 1, -1, false, [1, 0, 0]);
    keeper.auras.list ~= makeAura(s(blessing), keeper.guid, 1, -1, true, [1, 0, 0]);
    session.spells.dispelEffect(s(dispelMagic), 0, keeper.guid, 2);
    assert(keeper.auras.find(hex) !is null && keeper.auras.find(blessing) is null);
}

/// A player's resistance takes its share of a spell's damage, as a creature's does (with no level bonus).
unittest
{
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    auto session = anduin.session.inWorld;
    ulong taken, resisted;
    foreach (_; 0 .. 1000)
    {
        uint damage = 1000;
        resisted += session.spells.partialResist(damage, 300, 60);
        taken += damage;
    }
    assert(taken + resisted == 1_000_000 && resisted > 300_000, "most of it resisted at the most");
    uint none = 1000;
    assert(session.spells.partialResist(none, 0, 60) == 0 && none == 1000, "no resistance: nothing resisted");
}

/// Auto Shot: the first shot half a second after starting, then one each ranged attack time, until cancelled.
unittest
{
    import core.time : MonoTime, msecs;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : spellCastTimesFormat, spellRangeFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : Player;
    import dmangos.world.spells.casting : ImplicitTarget, SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    import dmangos.bytes : bits = floatBits;
    context.client.spellCastTimes = typeof(context.client.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[1u, 0, 0, 0]]), "SpellCastTimes.dbc");
    context.client.spellRanges = typeof(context.client.spellRanges).parse(buildDbc(spellRangeFormat,
        [[1u, bits(0), bits(35), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]), "SpellRange.dbc");
    enum uint shot = 97200;
    context.data.spells.spells[shot] = testSpell(shot, 2, ImplicitTarget.enemy, 10);
    with (*context.data.spells.spells.edit(shot))
    {
        attributesEx2 |= 0x20 | 0x20000000; // auto-repeat; no crit
        casting.school = 1;                  // holy: not resisted
        casting.dmgClass = DamageClass.none;
    }
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    auto me = cast(Player) anduin.session.character;
    me.spells ~= shot;
    anduin.read();
    auto session = anduin.session.inWorld;
    auto keeper = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    keeper.values.set!UNIT_FIELD_MAXHEALTH(500u);
    keeper.values.set!UNIT_FIELD_HEALTH(500u);
    me.values.set!UNIT_FIELD_TARGET(keeper.guid);
    me.values.set!UNIT_FIELD_RANGEDATTACKTIME(2000u);

    session.spells.castSpell(shot in context.data.spells.spells, SpellTargets(TargetFlags.unit, keeper.guid), false, 0);
    assert(keeper.values.get!UNIT_FIELD_HEALTH == 500, "not at once");
    session.spells.updateAutoRepeat(100.msecs); // the wind-up starts
    session.spells.updateAutoRepeat(600.msecs);
    assert(keeper.values.get!UNIT_FIELD_HEALTH == 490, "the first shot");
    session.spells.updateAutoRepeat(1000.msecs);
    assert(keeper.values.get!UNIT_FIELD_HEALTH == 490, "not yet");
    session.spells.updateAutoRepeat(1100.msecs);
    assert(keeper.values.get!UNIT_FIELD_HEALTH == 480, "the second, a weapon's time later");
    anduin.write(Opcode.CMSG_CANCEL_AUTO_REPEAT_SPELL, null);
    session.spells.updateAutoRepeat(5000.msecs);
    assert(keeper.values.get!UNIT_FIELD_HEALTH == 480, "stopped");

    // An aura that procs on a ranged attack: each shot brings its bolt.
    import dmangos.world.spells.auras : AuraType, makeAura;

    enum uint bolt = 97210, hawk = 97211;
    context.data.spells.spells[bolt] = testSpell(bolt, 2, ImplicitTarget.enemy, 5);
    context.data.spells.spells.edit(bolt).casting.school = 1;
    context.data.spells.spells.edit(bolt).casting.dmgClass = DamageClass.none;
    context.data.spells.spells.edit(bolt).attributesEx2 |= 0x20000000;
    context.data.spells.spells[hawk] = testSpell(hawk, 6, ImplicitTarget.caster, 0);
    with (*context.data.spells.spells.edit(hawk))
    {
        casting.applyAuraName[0] = AuraType.procTriggerSpell;
        triggerSpell[0] = bolt;
        casting.procFlags = 0x40;
        casting.procChance = 100;
    }
    session.auras.add(makeAura(hawk in context.data.spells.spells, me.guid, 1, -1, true, [0, 0, 0]));
    session.spells.castSpell(shot in context.data.spells.spells, SpellTargets(TargetFlags.unit, keeper.guid), false, 0);
    session.spells.updateAutoRepeat(100.msecs);
    session.spells.updateAutoRepeat(2100.msecs); // the weapon's time, which a restart does not cut short
    assert(keeper.values.get!UNIT_FIELD_HEALTH == 480 - 10 - 5, "the shot and its proc");
}

/// Each shot of a bow uses an arrow; out of arrows, the shooting stops ("no ammo").
unittest
{
    import core.time : MonoTime, msecs;
    import std.algorithm.searching : canFind;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : spellCastTimesFormat, spellRangeFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : Player;
    import dmangos.world.spells.casting : ImplicitTarget, SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    import dmangos.bytes : bits = floatBits;
    context.client.spellCastTimes = typeof(context.client.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[1u, 0, 0, 0]]), "SpellCastTimes.dbc");
    context.client.spellRanges = typeof(context.client.spellRanges).parse(buildDbc(spellRangeFormat,
        [[1u, bits(0), bits(35), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]), "SpellRange.dbc");
    enum uint shot = 97201;
    context.data.spells.spells[shot] = testSpell(shot, 2, ImplicitTarget.enemy, 1);
    with (*context.data.spells.spells.edit(shot))
    {
        attributes |= 0x2;                   // the ranged slot
        attributesEx2 |= 0x20 | 0x20000000; // auto-repeat; no crit
        casting.school = 1;
        casting.dmgClass = DamageClass.none;
    }
    auto rexxar = loggedIn(context, db, 7, "Rexxar", Position(-8949.95f, -132.49f, 83.53f, 1.97f), AccountLevel.player,
        raceOrc);
    auto me = cast(Player) rexxar.session.character;
    me.spells ~= shot;
    rexxar.read();
    import dmangos.world.core.defines : equipmentSlotRanged;

    import dmangos.world.core.defines : inventorySlotBag0;
    import dmangos.world.session.packets : ClientItemPos;

    rexxar.session.inWorld.storeLoot(itemBow, 1, 0, false);
    rexxar.session.inWorld.storeLoot(itemArrow, 20, 0, false);
    rexxar.read();
    ubyte slot;
    foreach (s; ubyte(23) .. ubyte(39))
        if (const item = me.inventory[inventorySlotBag0, s])
            if (item.entry == itemBow)
                slot = s;
    rexxar.write(Opcode.CMSG_AUTOEQUIP_ITEM, ClientItemPos(inventorySlotBag0, slot));
    rexxar.read();
    me.values.set!PLAYER_AMMO_ID(itemArrow); // the arrows as the ammunition
    assert(me.inventory.equipped(equipmentSlotRanged) !is null && me.inventory.count(itemArrow) > 1, "a bow, arrows");
    auto session = rexxar.session.inWorld;
    auto keeper = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    keeper.values.set!UNIT_FIELD_MAXHEALTH(5000u);
    keeper.values.set!UNIT_FIELD_HEALTH(5000u);
    me.values.set!UNIT_FIELD_TARGET(keeper.guid);
    me.values.set!UNIT_FIELD_RANGEDATTACKTIME(2000u);
    const arrows = me.inventory.count(itemArrow);
    session.spells.castSpell(shot in context.data.spells.spells, SpellTargets(TargetFlags.unit, keeper.guid), false, 0);
    session.spells.updateAutoRepeat(100.msecs);
    session.spells.updateAutoRepeat(600.msecs);
    assert(me.inventory.count(itemArrow) == arrows - 1, "an arrow a shot");

    me.inventory.destroyCount(itemArrow, arrows - 1);
    rexxar.read();
    session.spells.updateAutoRepeat(2100.msecs);
    assert(opcodesOf(rexxar.read()).canFind(Opcode.SMSG_CAST_RESULT), "no ammo");
    const health = keeper.values.get!UNIT_FIELD_HEALTH;
    session.spells.updateAutoRepeat(5000.msecs);
    assert(keeper.values.get!UNIT_FIELD_HEALTH == health, "stopped");
}

/// A player's school locked out by an interrupt: its spells of the school are not ready (shown cooling down), others are.
unittest
{
    import core.time : MonoTime, msecs;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : Player;
    import dmangos.world.spells.casting : ImplicitTarget, SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    // As spell_template has them (instant, at the caster here): a fire spell and a frost one that silence stops
    // (Fireball 133, Frostbolt 116: PreventionType 1), and Arcane Shot (3044), arcane but pacify's (PreventionType 2):
    // an interrupt's lockout does not reach it.
    enum uint fire = 133, frost = 116, arcaneShot = 3044;
    foreach (row; [[fire, 2, 1], [frost, 4, 1], [arcaneShot, 6, 2]])
    {
        context.data.spells.spells[row[0]] = testSpell(row[0], 6, ImplicitTarget.caster, 0);
        context.data.spells.spells.edit(row[0]).casting.school = row[1];
        context.data.spells.spells.edit(row[0]).casting.preventionType = row[2];
    }
    auto jaina = loggedIn(context, db, 7, "Jaina", Position(-8949.95f, -132.49f, 83.53f));
    jaina.read();
    auto session = jaina.session.inWorld;
    (cast(Player) session.character).spells ~= [fire, frost, arcaneShot];
    const self = SpellTargets(TargetFlags.self, 0);

    // What the client hears of casting `spell` at itself: its failure's reason, or 0.
    ubyte castReason(uint spell)
    {
        import dmangos.bytes : ByteWriter;

        ByteWriter w;
        w.put(spell);
        self.write(w);
        jaina.write(Opcode.CMSG_CAST_SPELL, w.data);
        const r = bodyOf(jaina.read(), Opcode.SMSG_CAST_RESULT);
        return r.length >= 6 && r[4] == 2 ? r[5] : 0;
    }

    session.spells.lockOutSchool(2, 4000);
    const shown = bodyOf(jaina.read(), Opcode.SMSG_SPELL_COOLDOWN);
    assert(shown.length == 8 + 8, "its fire spell, cooling down");
    assert(castReason(fire) == SpellCastResult.notReady, "fire locked out");
    assert(castReason(frost) != SpellCastResult.notReady, "frost not");
    now += 4001.msecs;
    assert(castReason(fire) != SpellCastResult.notReady, "the lockout over");
    session.spells.lockOutSchool(6, 4000);
    jaina.read();
    now += 2000.msecs; // past the global cooldown
    assert(castReason(arcaneShot) != SpellCastResult.notReady, "Arcane Shot is not a spell an interrupt locks out");
}

/**
 * An interrupt (Kick, Pummel, Counterspell: `castInterruptedBy`) stops a channel as it does a cast, and locks out its
 * school; but not a cast that may not be interrupted (`Spell::IsInterruptible`): Aimed Shot is pacify's.
 */
unittest
{
    import core.time : MonoTime, msecs;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : spellCastTimesFormat, spellDurationFormat;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.character.player : Player;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.casting : ImplicitTarget, SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    context.client.spellCastTimes = typeof(context.client.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[1u, 0, 0, 0], [14u, 3000, 0, 3000], [16u, 1500, 0, 1500]]), "SpellCastTimes.dbc");
    context.client.spellDurations = typeof(context.client.spellDurations).parse(buildDbc(spellDurationFormat,
        [[27u, 3000, 0, 3000]]), "SpellDuration.dbc");
    // As spell_template has them: Arcane Missiles (5143) channelled, arcane, InterruptFlags 15, PreventionType 1,
    // DurationIndex 27; Aimed Shot (19434) physical, a 3 s cast (CastingTimeIndex 14), InterruptFlags 15,
    // PreventionType 2; Frostbolt (116) frost, 1.5 s here, InterruptFlags 15, PreventionType 1.
    enum uint missiles = 5143, aimed = 19434, frostbolt = 116;
    with (context.data.spells)
    {
        spells[missiles] = testSpell(missiles, 6, ImplicitTarget.caster, 0);
        spells.edit(missiles).attributesEx = 268453004;
        spells.edit(missiles).casting.school = 6;
        spells.edit(missiles).casting.interruptFlags = 15;
        spells.edit(missiles).casting.preventionType = 1;
        spells.edit(missiles).casting.durationIndex = 27;
        spells[aimed] = testSpell(aimed, 2, ImplicitTarget.caster, 0, 14);
        spells.edit(aimed).casting.interruptFlags = 15;
        spells.edit(aimed).casting.preventionType = 2;
        spells[frostbolt] = testSpell(frostbolt, 2, ImplicitTarget.caster, 0, 16);
        spells.edit(frostbolt).casting.school = 4;
        spells.edit(frostbolt).casting.interruptFlags = 15;
        spells.edit(frostbolt).casting.preventionType = 1;
    }
    auto jaina = loggedIn(context, db, 7, "Jaina", Position(-8949.95f, -132.49f, 83.53f));
    jaina.read();
    auto session = jaina.session.inWorld;
    auto me = cast(Player) session.character;
    me.spells ~= [missiles, aimed, frostbolt];

    const self = SpellTargets(TargetFlags.self, me.guid);
    assert(session.spells.castSpell(missiles in context.data.spells.spells, self, false, 0) == SpellCastResult.ok);
    assert(me.values.get!UNIT_CHANNEL_SPELL == missiles, "channelling");
    session.castInterruptedBy(0, 4000);
    assert(me.values.get!UNIT_CHANNEL_SPELL == 0, "the channel interrupted");
    assert(session.spells.castSpell(missiles in context.data.spells.spells, self, false, 0) == SpellCastResult.notReady,
        "arcane locked out");
    now += 4001.msecs;
    assert(session.spells.castSpell(aimed in context.data.spells.spells, self, false, 0) == SpellCastResult.ok);
    session.castInterruptedBy(0, 4000);
    assert(session.castingSpell, "Aimed Shot goes on");
    {
        import dmangos.bytes : ByteWriter;

        ByteWriter w;
        w.put(aimed);
        jaina.write(Opcode.CMSG_CANCEL_CAST, w.data);
    }
    assert(!session.castingSpell);
    assert(session.spells.castSpell(frostbolt in context.data.spells.spells, self, false, 0) == SpellCastResult.ok);
    session.castInterruptedBy(0, 4000);
    assert(!session.castingSpell, "Frostbolt interrupted");
}

/**
 * Reincarnation used: its hour starts, which is its category's (it has no cooldown of its own), less Improved
 * Reincarnation's ten minutes; it is not offered again until then.
 */
unittest
{
    import core.time : MonoTime, minutes;
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : DeathState, Player;
    import dmangos.world.spells.casting : ImplicitTarget;
    import dmangos.world.spells.modifiers : SpellModOp;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.combat.unit : Blow, UnitRef;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    enum uint passive = 20608, reincarnation = 21169, improved = 16184, ankh = 17030;
    with (context.data.spells)
    {
        // As spell_template has them: Reincarnation (21169) SPELL_EFFECT_SELF_RESURRECT 20%, an Ankh, RecoveryTime 0,
        // Category 1161, CategoryRecoveryTime 3600000, shaman family flags 0x200; Improved Reincarnation (16184) a
        // flat cooldown modifier of -600000 on that mask (`spell_affect`).
        spells[passive] = testSpell(passive, 6, ImplicitTarget.caster, 0);
        spells[reincarnation] = testSpell(reincarnation, 94, 0, 20);
        spells.edit(reincarnation).reagents[0] = ankh;
        spells.edit(reincarnation).casting.reagentCount[0] = 1;
        spells.edit(reincarnation).category = 1161;
        spells.edit(reincarnation).categoryRecoveryTime = 3_600_000;
        spells.edit(reincarnation).casting.spellFamilyName = 11;
        spells.edit(reincarnation).casting.spellFamilyFlags = 0x200;
        spells[improved] = testSpell(improved, 6, ImplicitTarget.caster, 0);
        spells.edit(improved).attributes = 464; // passive: it stays through death
        spells.edit(improved).casting.applyAuraName[0] = AuraType.addFlatModifier;
        spells.edit(improved).miscValue[0] = SpellModOp.cooldown;
        spells.edit(improved).casting.spellFamilyName = 11;
        spells.edit(improved).casting.affectMask[0] = 0x200;
    }
    context.data.items[ankh] = context.data.items[itemJerky];
    context.data.items.edit(ankh).entry = ankh;
    auto thrall = loggedIn(context, db, 7, "Thrall", Position(-8949.95f, -132.49f, 83.53f));
    auto session = thrall.session.inWorld;
    auto me = cast(Player) session.character;
    me.spells ~= passive;
    session.auras.add(makeAura(improved in context.data.spells.spells, me.guid, 1, -1, true, [-600_000, 0, 0]));
    session.storeLoot(ankh, 2, 0, false);
    thrall.read();

    session.sufferDamage(UnitRef.init, 1_000_000, Blow.spell());
    assert(me.values.get!PLAYER_SELF_RES_SPELL == reincarnation, "offered");
    thrall.write(Opcode.CMSG_SELF_RES, null);
    assert(me.deathState == DeathState.alive && me.inventory.count(ankh) == 1);
    assert(!session.spells.spellIsReady(reincarnation), "its category's cooldown");
    now += 49.minutes;
    assert(!session.spells.spellIsReady(reincarnation), "fifty minutes with the talent");
    now += 2.minutes;
    assert(session.spells.spellIsReady(reincarnation));
}

/**
 * A spell that costs health (`PowerType` -2): Bloodrage takes a fifth of the base health, as health, not some
 * power; with no more health than that it is refused (`CASTER_AURASTATE`).
 */
unittest
{
    import dmangos.world.objects.movement : Position;
    import dmangos.world.character.player : Player;
    import dmangos.world.spells.casting : ImplicitTarget, powerHealth, SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    // Bloodrage (2687) as spell_template has it: PowerType -2, ManaCost 0, ManaCostPercentage 20 (here a dummy).
    enum uint bloodrage = 2687;
    context.data.spells.spells[bloodrage] = testSpell(bloodrage, 3, ImplicitTarget.caster, 0);
    context.data.spells.spells.edit(bloodrage).casting.powerType = powerHealth;
    context.data.spells.spells.edit(bloodrage).casting.manaCostPercentage = 20;
    auto varian = loggedIn(context, db, 7, "Varian", Position(-8949.95f, -132.49f, 83.53f));
    varian.read();
    auto session = varian.session.inWorld;
    auto me = cast(Player) session.character;
    me.spells ~= bloodrage;
    const cost = me.stats.baseHealth / 5, health = me.values.get!UNIT_FIELD_HEALTH;
    assert(cost > 0 && health > cost);
    const self = SpellTargets(TargetFlags.self, me.guid);
    assert(session.spells.castSpell(bloodrage in context.data.spells.spells, self, false, 0) == SpellCastResult.ok);
    assert(me.values.get!UNIT_FIELD_HEALTH == health - cost, "a fifth of the base health");
    me.values.set!UNIT_FIELD_HEALTH(cost);
    assert(session.spells.castSpell(bloodrage in context.data.spells.spells, self, false, 0)
        == SpellCastResult.casterAuraState);
}

/**
 * A channel that costs every second (`ManaPerSecond`): Health Funnel takes its caster's health as it goes, and
 * ends when there is no more to take.
 */
unittest
{
    import core.time : MonoTime, msecs;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : spellDurationFormat;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.character.player : Player;
    import dmangos.world.spells.casting : ImplicitTarget, powerHealth, SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.objects.updatefields;

    import dmangos.world.core.config : WorldConfig;

    auto db = newDatabase();
    auto context = newCreationContext(db, (ref WorldConfig c) { c.rateHealth = 0; }); // no regeneration to blur it
    auto now = MonoTime.currTime;
    context.clock = () => now;
    context.client.spellDurations = typeof(context.client.spellDurations).parse(buildDbc(spellDurationFormat,
        [[1u, 10_000, 0, 10_000]]), "SpellDuration.dbc");
    // Health Funnel rank 1 (755) as spell_template has it: channelled (AttributesEx 16388), PowerType -2, ManaCost 11,
    // ManaPerSecond 5, DurationIndex 1 (10 s); at the caster here, not at a pet.
    enum uint funnel = 755;
    context.data.spells.spells[funnel] = testSpell(funnel, 6, ImplicitTarget.caster, 0);
    with (context.data.spells.spells)
    {
        edit(funnel).attributesEx = 16388;
        edit(funnel).casting.powerType = powerHealth;
        edit(funnel).casting.manaCost = 11;
        edit(funnel).casting.manaPerSecond = 5;
        edit(funnel).casting.durationIndex = 1;
    }
    auto gul = loggedIn(context, db, 7, "Guldan", Position(-8949.95f, -132.49f, 83.53f));
    gul.read();
    auto session = gul.session.inWorld;
    auto me = cast(Player) session.character;
    me.spells ~= funnel;
    const health = me.values.get!UNIT_FIELD_HEALTH;
    assert(health > 30);
    assert(session.spells.castSpell(funnel in context.data.spells.spells, SpellTargets(TargetFlags.self, me.guid), false, 0)
        == SpellCastResult.ok);
    assert(me.values.get!UNIT_FIELD_HEALTH == health - 11 && me.values.get!UNIT_CHANNEL_SPELL == funnel);
    foreach (_; 0 .. 3)
    {
        now += 1000.msecs;
        gul.session.update(1000.msecs);
    }
    assert(me.values.get!UNIT_FIELD_HEALTH == health - 11 - 3 * 5, "5 a second");
    me.values.set!UNIT_FIELD_HEALTH(5u);
    now += 1000.msecs;
    gul.session.update(1000.msecs);
    assert(me.values.get!UNIT_CHANNEL_SPELL == 0 && me.values.get!UNIT_FIELD_HEALTH == 5, "no more to take: it ends");
}

// Spell power counts against players too: +35 fire damage done on an instant 20-damage fire spell, 35 in all.
unittest
{
    import core.time : MonoTime;
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.character.player : Player;
    import dmangos.world.spells.casting : ImplicitTarget;
    import dmangos.world.tests.testclient;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 0));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8948.0f, -132.49f, 83.53f, 3.14159f));
    anduin.read();
    jaina.read();
    auto j = cast(Player) jaina.session.character;
    enum uint power = 95701, fire = 95702;
    with (context.data.spells)
    {
        spells[power] = testSpell(power, 6, ImplicitTarget.caster, 35);
        spells.edit(power).casting.applyAuraName[0] = AuraType.modDamageDone;
        spells.edit(power).miscValue[0] = 1 << 2; // fire
        spells[fire] = testSpell(fire, 2, ImplicitTarget.enemy, 20);
        spells.edit(fire).casting.school = 2;
        spells.edit(fire).casting.dmgClass = DamageClass.none;
        spells.edit(fire).attributesEx2 |= 0x20000000; // no crit
    }
    auto aura = makeAura((power in context.data.spells.spells), anduin.session.character.guid, 1, -1, true, [35, 0, 0]);
    aura.passive = true;
    anduin.session.inWorld.auras.add(aura);
    j.values.set!UNIT_FIELD_MAXHEALTH(500u);
    j.values.set!UNIT_FIELD_HEALTH(500u);
    anduin.session.inWorld.spells.spellDamageToPlayer(fire in context.data.spells.spells, jaina.session.inWorld, 20);
    assert(j.values.get!UNIT_FIELD_HEALTH == 500 - 35, "20 and 15 of spell power");
}

// A weapon strike (Sinister Strike, Mortal Strike: effect 58) hurts a player as it hurts a creature.
unittest
{
    import core.time : MonoTime;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.character.player : Player;
    import dmangos.world.spells.casting : ImplicitTarget;
    import dmangos.world.tests.testclient;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 0));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8948.0f, -132.49f, 83.53f, 3.14159f));
    anduin.read();
    jaina.read();
    auto a = cast(Player) anduin.session.character, j = cast(Player) jaina.session.character;
    enum uint strike = 95703;
    context.data.spells.spells[strike] = testSpell(strike, 58, ImplicitTarget.enemy, 10);
    a.values.set!UNIT_FIELD_MINDAMAGE(20.0f);
    a.values.set!UNIT_FIELD_MAXDAMAGE(20.0f);
    j.values.set!UNIT_FIELD_MAXHEALTH(500u);
    j.values.set!UNIT_FIELD_HEALTH(500u);
    auto victim = context.map(0).unit(j.guid);
    assert(victim, "she is a unit on his map");
    anduin.session.inWorld.spells.weaponSpellDamage(strike in context.data.spells.spells, 0, victim, 10);
    assert(j.values.get!UNIT_FIELD_HEALTH < 500, "the strike landed on a player");
}

// A companion (SUMMON_CRITTER): out beside its owner, of its faction and following it; the same spell again sends it
// away; it does not outlast its owner's leaving the world.
unittest
{
    import dmangos.bytes : ByteWriter;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : spellRangeFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes;
    import dmangos.world.character.player : Player;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    import dmangos.bytes : bits = floatBits;
    context.client.spellRanges = typeof(context.client.spellRanges).parse(buildDbc(spellRangeFormat,
        [[1u, bits(0), bits(30), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]), "SpellRange.dbc");
    enum uint whistle = 90801;
    context.data.spells.spells[whistle] = testSpell(whistle, SpellEffect.summonCritter, ImplicitTarget.caster, 0);
    context.data.spells.spells.edit(whistle).miscValue[0] = creatureTrainer; // the companion
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.gameMaster);
    anduin.read();
    auto me = cast(Player) anduin.session.character;
    me.spells ~= whistle;
    void cast_()
    {
        ByteWriter w;
        w.put(whistle);
        SpellTargets(TargetFlags.self).write(w);
        anduin.write(Opcode.CMSG_CAST_SPELL, w.data);
        anduin.read();
    }
    cast_();
    const pet = anduin.session.inWorld.spells.companion;
    auto critter = cast(Creature) context.map(0).findObject(pet);
    assert(pet && critter !is null && critter.values.get!UNIT_FIELD_SUMMONEDBY == me.guid);
    assert(critter.values.get!UNIT_FIELD_FACTIONTEMPLATE == me.values.get!UNIT_FIELD_FACTIONTEMPLATE);
    cast_();
    assert(anduin.session.inWorld.spells.companion == 0 && context.map(0).findObject(pet) is null, "sent away");
    cast_();
    const again = anduin.session.inWorld.spells.companion;
    anduin.write(Opcode.CMSG_LOGOUT_REQUEST, null); // a game master's account: at once
    assert(context.map(0).findObject(again) is null, "gone with its owner");
}

/// Casting ends what ends with an action (Stealth), but not for a spell allowed while stealthed (Pick Pocket).
unittest
{
    import core.time : MonoTime, seconds;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.spells.auras : AuraInterrupt, makeAura;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.character.player : Player;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto stealth = SpellInfo(1784);
    stealth.effect[0] = SpellEffect.applyAura;
    stealth.casting.applyAuraName[0] = AuraType.modStealth;
    stealth.casting.dispel = 5; // DISPEL_STEALTH
    stealth.casting.auraInterruptFlags = AuraInterrupt.action | AuraInterrupt.damage;
    context.data.spells.spells[1784] = stealth;
    foreach (id, attributesEx; [921u: 0x20u, 29104u: 0u]) // Pick Pocket (allowed while stealthed), another
    {
        auto s = SpellInfo(id);
        s.effect[0] = SpellEffect.dummy;
        s.implicitTargetA[0] = ImplicitTarget.caster;
        s.attributesEx = attributesEx;
        context.data.spells.spells[id] = s;
    }

    auto rogue = loggedIn(context, db, 7, "Valeera", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player);
    rogue.read();
    auto me = cast(Player) rogue.session.character;
    bool isNew;
    me.auras.apply(makeAura((1784 in context.data.spells.spells), me.guid, 10, -1, true, [0, 0, 0]), me.values, isNew);
    assert(rogue.session.inWorld.spells.castSpell((921 in context.data.spells.spells), SpellTargets(TargetFlags.self, 0), false, 0)
        == SpellCastResult.ok);
    assert(me.auras.find(1784) !is null, "still stealthed");
    now += 2.seconds;
    assert(rogue.session.inWorld.spells.castSpell((29104 in context.data.spells.spells), SpellTargets(TargetFlags.self, 0), false, 0)
        == SpellCastResult.ok);
    assert(me.auras.find(1784) is null, "another cast ends it");
}

/// A cooldown that starts on an event (Presence of Mind): held while its aura lasts, started as it ends.
unittest
{
    import core.time : MonoTime, seconds;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : Player;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto presence = SpellInfo(12043);
    presence.effect[0] = SpellEffect.dummy;
    presence.implicitTargetA[0] = ImplicitTarget.caster;
    presence.attributes = 0x02000000; // SPELL_ATTR_COOLDOWN_ON_EVENT
    presence.recoveryTime = 180_000;
    context.data.spells.spells[12043] = presence;
    const spell = 12043 in context.data.spells.spells;

    auto mage = loggedIn(context, db, 7, "Jaina", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player);
    mage.read();
    auto me = cast(Player) mage.session.character;
    assert(mage.session.inWorld.spells.castSpell(spell, SpellTargets(TargetFlags.self, 0), false, 0) == SpellCastResult.ok);
    bool isNew;
    auto aura = me.auras.apply(makeAura(spell, me.guid, 10, -1, true, [0, 0, 0]), me.values, isNew);
    now += 600.seconds;
    assert(!mage.session.inWorld.spells.spellIsReady(12043), "held while its aura lasts");
    mage.read();
    mage.session.inWorld.auras.removeAura(aura);
    bool told;
    foreach (p; mage.read())
        told |= p.opcode == Opcode.SMSG_COOLDOWN_EVENT;
    assert(told, "the client's cooldown starts");
    now += 170.seconds;
    assert(!mage.session.inWorld.spells.spellIsReady(12043), "three minutes from the aura's end");
    now += 11.seconds;
    assert(mage.session.inWorld.spells.spellIsReady(12043));
}

/// A talent's modifier tells the client its new total for each bit of its mask (`SMSG_SET_PCT_SPELL_MODIFIER`).
unittest
{
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.spells.modifiers : SpellModOp;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import std.bitmanip : littleEndianToNative;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto talent = SpellInfo(29103);
    talent.effect[0] = SpellEffect.applyAura;
    talent.casting.applyAuraName[0] = AuraType.addPctModifier;
    talent.miscValue[0] = SpellModOp.cost;
    talent.itemType[0] = 0x5; // bits 0 and 2
    context.data.spells.spells[29103] = talent;

    auto mage = loggedIn(context, db, 7, "Jaina", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player);
    mage.read();
    auto session = mage.session.inWorld;
    session.auras.add(makeAura((29103 in context.data.spells.spells), 7, 10, -1, true, [-10, 0, 0]));
    ubyte[][] mods;
    foreach (p; mage.read())
        if (p.opcode == Opcode.SMSG_SET_PCT_SPELL_MODIFIER)
            mods ~= p.body_.dup;
    assert(mods.length == 2, "one for each bit of its mask");
    assert(mods[0][0] == 0 && mods[0][1] == SpellModOp.cost && littleEndianToNative!int(mods[0][2 .. 6][0 .. 4]) == -10);
    assert(mods[1][0] == 2);
}

/// Pushback: a cast with SPELL_INTERRUPT_FLAG_DAMAGE_PUSHBACK goes back 1000 ms, then 800, as damage lands.
unittest
{
    import core.time : msecs;
    import std.algorithm.searching : canFind;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : spellCastTimesFormat;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.client.spellCastTimes = typeof(context.client.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[1u, 0, 0, 0], [3u, 3000, 0, 3000]]), "SpellCastTimes.dbc");
    auto heal = SpellInfo(2050);
    heal.effect[0] = SpellEffect.dummy;
    heal.implicitTargetA[0] = ImplicitTarget.caster;
    heal.casting.castingTimeIndex = 3;
    heal.casting.interruptFlags = 0x02; // pushback
    context.data.spells.spells[2050] = heal;

    auto priest = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player);
    priest.read();
    auto session = priest.session.inWorld;
    assert(session.spells.castSpell((2050 in context.data.spells.spells), SpellTargets(TargetFlags.self, 0), false, 0)
        == SpellCastResult.ok);
    priest.session.update(1500.msecs); // half way
    priest.read();
    session.unit.spellHitBy(0, 10);
    session.unit.spellHitBy(0, 10);
    const got = priest.read();
    assert(opcodesOf(got).canFind(Opcode.SMSG_SPELL_DELAYED), "the client's cast bar goes back");
    priest.session.update(1600.msecs); // 1500 left, plus 1000 and 800 pushed back: not yet
    assert(!opcodesOf(priest.read()).canFind(Opcode.SMSG_SPELL_GO), "pushed back");
    priest.session.update(1800.msecs);
    assert(opcodesOf(priest.read()).canFind(Opcode.SMSG_SPELL_GO), "then it goes");
}

/// An invisible creature is not seen until the player sees through its invisibility (Detect Invisibility).
unittest
{
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto unseen = SpellInfo(90071);
    unseen.effect[0] = SpellEffect.applyAura;
    unseen.casting.applyAuraName[0] = AuraType.modInvisibility;
    unseen.miscValue[0] = 0;
    auto detect = SpellInfo(90072);
    detect.effect[0] = SpellEffect.applyAura;
    detect.casting.applyAuraName[0] = AuraType.modInvisibilityDetection;
    detect.miscValue[0] = 0;
    context.data.spells.spells[90071] = unseen;
    context.data.spells.spells[90072] = detect;

    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player);
    anduin.read();
    auto session = anduin.session.inWorld;
    auto map = context.map(0);
    auto keeper = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    assert(map.seesObject(7, keeper.guid));
    bool isNew;
    keeper.auras.apply(makeAura((90071 in context.data.spells.spells), 0, 60, -1, true, [300, 0, 0]), keeper.values, isNew);
    map.refreshVisibility(session);
    assert(!map.seesObject(7, keeper.guid), "invisible: gone from the player's sight");
    session.auras.add(makeAura((90072 in context.data.spells.spells), 7, 60, 60_000, true, [300, 0, 0]));
    assert(map.seesObject(7, keeper.guid), "seen through it");
}

/// A charm (Enslave Demon): the creature is the player's pet while the aura lasts, then its own again.
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields : UNIT_FIELD_CHARMEDBY, UNIT_FIELD_FACTIONTEMPLATE;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto enslave = SpellInfo(1098);
    enslave.effect[0] = SpellEffect.applyAura;
    enslave.implicitTargetA[0] = ImplicitTarget.enemy;
    enslave.casting.applyAuraName[0] = AuraType.modCharm;
    enslave.casting.durationIndex = 0; // until cancelled
    enslave.casting.rangeIndex = 0;
    context.data.spells.spells[1098] = enslave;

    auto warlock = loggedIn(context, db, 7, "Gul", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player);
    warlock.read();
    auto session = warlock.session.inWorld;
    auto map = context.map(0);
    auto keeper = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    const ownFaction = keeper.values.get!UNIT_FIELD_FACTIONTEMPLATE;
    session.auras.applyAuraEffect((1098 in context.data.spells.spells), 0, keeper.guid);
    assert(session.pets.charmed is keeper && keeper.petOwner == 7, "the player's");
    assert(keeper.values.get!UNIT_FIELD_CHARMEDBY == 7);
    assert(keeper.values.get!UNIT_FIELD_FACTIONTEMPLATE == session.player.values.get!UNIT_FIELD_FACTIONTEMPLATE);
    assert(opcodesOf(warlock.read()).canFind(Opcode.SMSG_PET_SPELLS), "its pet bar");

    keeper.loseAura(keeper.auras.find(1098), map);
    assert(session.pets.charmed is null && keeper.petOwner == 0 && keeper.petData is null, "its own again");
    assert(keeper.values.get!UNIT_FIELD_FACTIONTEMPLATE == ownFaction);
}

// An object-only spell whose saved placement fails costs nothing: no cooldown, no mana.
unittest
{
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : spellDurationFormat;
    import dmangos.world.core.defines : Power;
    import dmangos.world.cluster.fencing : FencedDatabase;
    import dmangos.world.objects.gameobject : GameObjectTemplate, GameObjectType;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.character.playercreate : NewSpell;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db, (ref WorldConfig c) { c.cluster.nodeId = 1; });
    context.cluster.ownsCell = (uint, ulong) => true;
    context.client.spellDurations = typeof(context.client.spellDurations).parse(buildDbc(spellDurationFormat,
        [[1u, 60_000, 0, 60_000]]), "SpellDuration.dbc");
    enum uint blanket = 91_505, picnic = 91_506;
    GameObjectTemplate rug = {entry: blanket, type: GameObjectType.generic, displayId: 1, name: "Picnic Blanket"};
    context.data.gameObjectTemplates[blanket] = rug;
    auto spell = testSpell(picnic, SpellEffect.summonObjectWild, ImplicitTarget.caster, 1);
    spell.miscValue[0] = blanket;
    spell.casting.durationIndex = 1;
    spell.casting.powerType = Power.mana;
    spell.casting.manaCost = 10;
    spell.recoveryTime = 60_000;
    context.data.spells.spells[picnic] = spell;
    auto client = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f),
        characterLevel: 20, setup: (ref c) {
            c.classId = classMage;
            c.power[Power.mana] = 80;
            c.spells = [NewSpell(picnic, true)];
        });
    auto me = client.session.inWorld;
    bool leased;
    context.database = new FencedDatabase(db, () => leased);
    const mana = me.player.values.get!UNIT_FIELD_POWER1(Power.mana);
    assert(me.spells.castSpell(context.data.spells.spell(picnic), SpellTargets(TargetFlags.self, 0), false, 0)
        == SpellCastResult.error, "the placement could not be saved");
    assert(me.player.values.get!UNIT_FIELD_POWER1(Power.mana) == mana, "its mana kept");
    leased = true;
    assert(me.spells.castSpell(context.data.spells.spell(picnic), SpellTargets(TargetFlags.self, 0), false, 0)
        == SpellCastResult.ok, "and no cooldown started");
    assert(me.player.values.get!UNIT_FIELD_POWER1(Power.mana) == mana - 10, "paid once saved");
}

// A long cooldown is saved as it starts for a player connected straight to its worker too: a crash before the
// periodic save does not give back a transmute's day while its bar stays. A short one waits for that save.
unittest
{
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells : SpellEffect, SpellInfo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint transmute = 91_507, quick = 91_508;
    auto day = testSpell(transmute, SpellEffect.dummy, ImplicitTarget.caster, 1);
    day.recoveryTime = 86_400_000;
    context.data.spells.spells[transmute] = day;
    auto brief = testSpell(quick, SpellEffect.dummy, ImplicitTarget.caster, 1);
    brief.recoveryTime = 6_000;
    context.data.spells.spells[quick] = brief;
    auto client = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    auto me = client.session.inWorld;
    assert(!me.connection.gatewayHome.node, "connected straight to this worker");

    me.spells.startCooldown(context.data.spells.spell(quick));
    assert(!db.loadCooldowns(7).length, "a short cooldown waits for the periodic save");
    me.spells.startCooldown(context.data.spells.spell(transmute));
    const saved = db.loadCooldowns(7);
    assert(saved.length == 2, "the long one is saved at once, with what else runs");
    foreach (row; saved)
        assert(row.spell == transmute || row.spell == quick);
}
