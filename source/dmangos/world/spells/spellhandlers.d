/**
 * Casting spells: the cast opcodes, checking, counting down, casting, the cost, the hit rolls and
 * the spell effects, mixed into `dmangos.world.character.Character`.
 *
 * A cast is checked (known, alive, not busy, off cooldown, enough power and reagents, a fitting
 * target in range and in sight), shown (`SMSG_SPELL_START`), counts down its cast time (moving
 * interrupts most), then goes: its cooldowns start, its power and reagents are taken, the hit is
 * rolled against each hostile target, everyone around sees it (`SMSG_SPELL_GO`) and the effects
 * happen. Spells "on next swing" (Heroic Strike) wait for the next main-hand swing and replace it.
 * Items with an on-use spell (food, drink, the hearthstone) cast it. The checks are `SpellChecks`'
 * (`dmangos.world.spells.checks`, `Spells.checks`).
 *
 * The effects done here: school damage, weapon damage (with bonus and percentage), heals,
 * energize, teleports (home bind), creating items, learning spells, triggering spells and the rest
 * of the effect switch; auras are `dmangos.world.spells.aurahandlers`'s, threat, taunts, charges, leaps,
 * drains, traps and the like `dmangos.world.spells.effecthandlers`'. Those no player's cast does yet are
 * logged once each.
 */
module dmangos.world.spells.spellhandlers;

import std.typecons : Flag, No, Yes;

import dmangos.world.character.professions : Professions;
import dmangos.world.spells.ids;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.loot : lootError;
import dmangos.world.spells.ammo : ammoFor, ammoKept, ammoShown;
import dmangos.protocol.spell : ClientCancelCast, cancelAutoRepeat, channelStart, clearCooldown, instakillLog, SpellRunes,
    spellDelayed;
import dmangos.world.character.loot : LootError;
import dmangos.world.character.runes : payRuneCost;
import dmangos.world.character.stats : CombatRating;
import dmangos.world.character.talenthandlers : glyphRefusal;
import dmangos.world.core.defines : equipmentSlotMainhand, equipmentSlotOffhand, equipmentSlotRanged, InventoryType,
    ItemClass, runicPower;
import dmangos.world.data.clientdata : isContinentMap;
import dmangos.world.spells.auras : noSlot;
import dmangos.world.spells.combopoints : ComboPoints;
import dmangos.world.spells.cooldowns : SpellCooldowns;
import dmangos.world.spells.fishing : Fishing;
import dmangos.world.spells.autorepeat : AutoRepeat;
import dmangos.world.spells.targeting : SpellJump, SpellTargeting;
import dmangos.world.spells.channel : SpellChannel;
import dmangos.world.spells.checks : reachesTheDead, reagentsKept, SpellChecks;
import dmangos.world.spells.casting : missileFlightMs;
import dmangos.world.spells.effects : AuraIdentity, CastHandoff, FlightHandoff, GlobalCooldownHandoff,
    MissileHandoff, SpellCast;

/// See the module documentation.
final class Spells
{
    import dmangos.world.spells.aurahandlers : PlayerAuras;
    import dmangos.world.character.itemhandlers : Bags;
    import dmangos.world.spells.classspells : ClassRules, CustomValues;
    import dmangos.world.spells.crowdcontrol : CrowdControl;
    import dmangos.world.character.death : Death;
    import dmangos.world.combat.duelhandlers : Dueling;
    import dmangos.world.character.durability : Durability;
    import dmangos.world.spells.effecthandlers : SpellEffects;
    import dmangos.world.gm.gmsession : GmSession;
    import dmangos.world.character.itemuse : ItemSpellRequests, ItemUse;
    import dmangos.world.character.loothandlers : Looting;
    import dmangos.world.combat.combathandlers : Melee;
    import dmangos.world.character.mounting : Mounting;
    import dmangos.world.creatures.npchandlers : NpcServices;
    import dmangos.world.objects.gameobjecthandlers : ObjectUse;
    import dmangos.world.creatures.petauras : PetAuras;
    import dmangos.world.creatures.pethandlers : Pets;
    import dmangos.world.spells.physicalclasses : PhysicalClasses;
    import dmangos.world.combat.pvp : PvP;
    import dmangos.world.character.questhandlers : QuestLog;
    import dmangos.world.objects.rituals : Rituals;
    import dmangos.world.session.scripthost : ScriptHooks;
    import dmangos.world.character.taxihandlers : Taxi;
    import dmangos.world.social.tradehandlers : Trading;
    import dmangos.world.character.teleport : Travel;
    import dmangos.world.character.roles : ConnectedPlayer, peer;
    import core.time : Duration, MonoTime, msecs, seconds;
    import dmangos.world.core.defines : knownPower, Power, Stat, UnitFlags;
    import dmangos.world.character : Character, PlayerDirectory;
    import dmangos.scripting.registry : ScriptRuntime;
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
    import dmangos.world.spells.castmath : CastMath;

    mixin CastMath;

    private ConnectedPlayer me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        PlayerAuras auras;
        Bags bags;
        ClassRules classRules;
        CrowdControl crowdControl;
        Death death;
        Dueling dueling;
        Durability durability;
        SpellEffects effects;
        GmSession gmSession;
        ItemUse itemUse;
        Looting looting;
        Melee melee;
        Mounting mounting;
        NpcServices npcs;
        ObjectUse objects;
        PetAuras petAuras;
        Pets pets;
        PhysicalClasses physicalClasses;
        PvP pvp;
        QuestLog quests;
        Rituals rituals;
        ScriptHooks scriptHooks;
        Taxi taxi;
        Trading trading;
        Travel travel;
    }

    // What it uses of the world, handed at construction.
    private ClusterHooks cluster;
    private WorldContext context;
    private DeadCreatures deadCreatures;
    private WorldEnvironment env;
    private Ships fleet;
    package(dmangos.world.spells) Groups groups;
    private IdSource ids;
    private PlayerDirectory players;
    package(dmangos.world.spells) RemoteSpells remoteSpells;
    private ScriptWorld scripting;
    package(dmangos.world.spells) ScriptRuntime scripts;
    private Professions professions;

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
         ScriptRuntime scripts, Professions professions)
    {
        this.me = me;
        this.character = me;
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
        this.professions = professions;
        this.combo = new ComboPoints(me);
        this.cooldowns = new SpellCooldowns(me, this, env, &context.settleWrites);
        this.autoRepeat = new AutoRepeat(me, this);
        this.targeting = new SpellTargeting(me, this, env, groups, scripts, players, cluster);
        this.channel = new SpellChannel(me, this, env, ids);
        this.checks = new SpellChecks(me, this, env);
        this.fishing = new Fishing(me, this, env, ids, fleet);
    }

    /// Hands its own parts the player's parts they call (`dmangos.world.character.roles`).
    package(dmangos.world) void handParts(Character whole)
    {
        import std.meta : AliasSeq;
        import dmangos.world.character.roles : handPeers;

        foreach (part; AliasSeq!(combo, cooldowns, autoRepeat, targeting, channel, checks, fishing))
            handPeers(part, whole);
    }

    import dmangos.world.character.inventory : InventoryResult, Item;
    import dmangos.protocol.spell : ClientCastSpell, ClientSpellId;
    import dmangos.protocol.unit : ClientSetSelection;
    import dmangos.world.spells.ids;
    import dmangos.world.spells.modifiers : applySpellMod, effectOp, SpellModOp;
    import std.algorithm.comparison : max;
    import std.random : uniform, uniform01;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.cluster.protocol : AreaDamage, MindVisionTarget, PartyHeal;
    import dmangos.log : info;
    import dmangos.world.combat : AttackType, attackPowerAgainst, armorAgainst, armorReducedDamage, creatureTypeHumanoid, blockChance, critChance, dodgeChance, missChance,
        parryChance, weaponDamage;
    import dmangos.world.spells.auras : Aura, AuraInterrupt;
    import dmangos.world.session.inworld : ArrivalAction;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.combat.unit : UnitKind, UnitRef;
    import dmangos.world.character.loot : LootItem;
    import dmangos.world.objects.movement : MovementFlags, Position;
    import dmangos.protocol.opcodes;
    import dmangos.world.character.player : DeathState;
    import dmangos.world.combat.relations : canAttack;
    import dmangos.world.cluster.replication : Replica;
    import dmangos.world.spells.casting;
    import dmangos.protocol.spell;
    import dmangos.world.spells : castNeedsOf, SpellEffect, SpellInfo;
    import dmangos.protocol.updatefields;

package(dmangos.world):
    /// A spell being cast or waiting for the next swing (`dmangos.world.spells.effects`).
    alias Casting = SpellCast;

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
    package(dmangos.world) Casting nextSwing;               // the spell waiting for the next main-hand swing, if any
    MonoTime gcdReadyAt;             // when category 133's global cooldown ends
    /// The latest client request number. Wrath also keeps the number of each accepted cast.
    package(dmangos.world) ubyte castCount;

    private ubyte castRequestNumber(const ref Casting active)
    {
        return isWotlk ? active.requestNumber : castCount;
    }

    /// `SMSG_CAST_RESULT` for this player's cast: 2.4.3's client is told only of a failure, with its cast's number.
    package(dmangos.world) void deliverCastResult(uint spell, SpellCastResult result,
        const SpellInfo* info = null, ushort requestNumber = ushort.max)
    {
        static if (isTbc)
            if (result == SpellCastResult.ok)
                return;
        // The reagent the player lacks, not merely the spell's first.
        uint missing = result == SpellCastResult.needMoreItems ? professions.tooFew : 0;
        if (info !is null && result == SpellCastResult.reagents)
            foreach_reverse (i, reagent; info.reagents)
                if (reagent > 0 && me.state.inventory.count(reagent) < info.casting.reagentCount[i])
                    missing = reagent;
        const number = requestNumber == ushort.max ? castCount : cast(ubyte) requestNumber;
        me.deliver(castResultPacket(spell, result, castNeedsOf(info), number, missing));
    }

    /// The client casts a spell from the player's spellbook or temporary action bar.
    @Handles(Opcode.CMSG_CAST_SPELL, WorldState.inWorld)
    void handleCastSpell(const ClientCastSpell request)
    {
        scope (exit) { static if (isWotlk) castCount = 0; }
        static if (isTbc)
            castCount = request.castCount;
        if (crowdControl.charmed)
            return;
        const id = request.id;
        auto targets = request.targets;
        const spell = env.worldData.spells.spell(id);
        import dmangos.world.spells.overridebars : allowsClientCast;
        if (spell is null || spell.isPassive || !allowsClientCast(character, id, targets.gameObject))
            return;
        if (character.hasPendingPlayerSpell())
            return deliverCastResult(id, SpellCastResult.spellInProgress, spell);
        if (isMindVision(id) && findMindVisionTarget(id, targets))
            return;
        if (spell.hasEffect(SpellEffect.duel))
        {
            if (auto other = me.map.observedUnit(targets.unit))
                if (other.isPlayer && players.onlinePlayer(targets.unit) is null)
                {
                    const result = dueling.duel is null && !melee.inCombat && !taxi.flying
                        ? checks.checkCast(spell, targets, No.triggered, 0, Yes.starting, other) : SpellCastResult.badTargets;
                    if (result == SpellCastResult.ok
                        && me.actAtReplica(targets.unit, ArrivalAction(0, id, targets.unit)))
                        return;
                    deliverCastResult(id,
                        result == SpellCastResult.ok ? SpellCastResult.badTargets : result, spell);
                    return;
                }
            castSpell(spell, targets, No.triggered, 0);
            return;
        }
        // The client may name its current selection even though an area cast is centered on the caster.
        if (targets.unit && targets.unit != me.state.guid && !isCasterCenteredClusterSpell(*spell))
            if (me.map.nodeOf(targets.unit))
            {
                auto other = me.map.observedUnit(targets.unit);
                if (other.isPlayer && players.onlinePlayer(targets.unit) is null && isPlayerHandoffSpell(*spell))
                    return handoffPlayerSpell(spell, targets, other);
                if (remoteLeechTarget(spell, targets.unit))
                {
                    castSpell(spell, targets, No.triggered, 0);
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
        castSpell(spell, targets, No.triggered, 0);
    }

    private static struct PendingMindVision
    {
        uint spell;
        ushort node;
        MindVisionTarget request;
        MonoTime deadline;
        ubyte requestNumber;
    }

    package(dmangos.world) PendingMindVision mindVisionAsked;

    private enum uint mindVisionRank1 = 2096, mindVisionRank2 = 10909;
    package(dmangos.world) static bool isMindVision(uint spell) { return spell == mindVisionRank1 || spell == mindVisionRank2; }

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
        auto request = MindVisionTarget(me.state.guid, targets.unit, ids.nextGameplaySequence(), me.map.id, me.map.instanceId);
        const node = remote.node;
        mindVisionAsked = PendingMindVision(spell, node, request, env.now() + 2.seconds, castCount);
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
            || message.instance != asked.request.instance || me.state is null || message.caster != me.state.guid)
            return;
        mindVisionAsked = PendingMindVision.init;
        static if (isWotlk)
            castCount = asked.requestNumber;
        scope (exit) { static if (isWotlk) castCount = 0; }
        const spell = env.spellInfo(asked.spell);
        auto result = SpellCastResult.badTargets;
        if (spell !is null && me.state.knowsSpell(asked.spell) && message.state.length
            && env.now() < asked.deadline && me.map.id == message.map && me.map.instanceId == message.instance)
        {
            auto target = new Replica(message.target, peer, message.state);
            if (target.fields.type == TypeId.player && target.position.isFinite)
            {
                const targets = SpellTargets(TargetFlags.unit, message.target);
                result = checks.checkCast(spell, targets, No.triggered, 0, Yes.starting, UnitRef.observed(target, me.map));
                if (result == SpellCastResult.ok)
                {
                    if (character.actAtOwner(peer, message.target, ArrivalAction(spell: asked.spell, spellTarget: message.target)))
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

        if (spell.isChannelled || isNextMeleeSwingSpell(spell) || AutoRepeat.repeats(&spell))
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

    private void handoffPlayerSpell(const(SpellInfo)* spell, const ref SpellTargets targets, UnitRef other)
    {
        import std.algorithm.comparison : among;

        SpellCastResult result;
        if (!targets.mask.among(TargetFlags.unit, TargetFlags.unitEnemy, TargetFlags.unit | TargetFlags.unitAlly,
            TargetFlags.unit | TargetFlags.unitEnemy))
            result = SpellCastResult.badTargets;
        else if (melee.inCombat)
            result = SpellCastResult.affectingCombat;
        else if (taxi.flying)
            result = SpellCastResult.notOnTaxi;
        else if (channel.spell !is null || nextSwing.active || autoRepeat.repeating !is null || pendingHits.length
            || persistentAreas.length)
            result = SpellCastResult.spellInProgress;
        else
        {
            result = checks.checkCast(spell, targets, No.triggered, 0, Yes.starting, other, Yes.playerHandoff);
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
        if (!taxi.flying)
            mounting.dismount();
    }

    /// The player selects a target: overpower's window and the combo points end on another (CMaNGOS `Player::SetSelection`).
    @Handles(Opcode.CMSG_SET_SELECTION, WorldState.inWorld)
    void handleSetSelection(const ClientSetSelection request)
    {
        if (classRules.reactiveLeft[typeof(classRules).ReactiveKind.overpower] > 0 && combo.target && request.guid != combo.target
                && request.guid != me.state.values.get!UNIT_FIELD_TARGET)
        {
            classRules.reactiveLeft[typeof(classRules).ReactiveKind.overpower] = 0;
            combo.clear();
        }
        me.state.setTarget(request.guid); // others see whom the player has targeted
        me.flushPlayerChanges();
    }

    /// The client cancels the cast in progress.
    @Handles(Opcode.CMSG_CANCEL_CAST, WorldState.inWorld)
    void handleCancelCast(const ClientCancelCast request)
    {
        if (crowdControl.charmed)
            return;
        static if (isWotlk)
            const number = request.castCount;
        else
            const number = castCount;
        if (mindVisionAsked.spell == request.id && request.id && (!isWotlk || mindVisionAsked.requestNumber == number))
        {
            mindVisionAsked = PendingMindVision.init;
            return deliverCastResult(request.id, SpellCastResult.interrupted, requestNumber: number);
        }
        if (character.cancelPendingPlayerSpell(request.id, number))
            return deliverCastResult(request.id, SpellCastResult.interrupted, requestNumber: number);
        if (generic.active && generic.spell.id == request.id && castRequestNumber(generic) == number)
            interruptCast(SpellCastResult.interrupted);
        else if (nextSwing.active && nextSwing.spell.id == request.id && castRequestNumber(nextSwing) == number)
            nextSwing.active = false;
    }

    mixin ItemSpellRequests;

    private bool prepareItemTargets(ref SpellTargets targets, ulong destinationTransport)
    {
        if (crowdControl.charmed)
            return false;
        static if (isWotlk)
            return fleet.resolveSpellDestination(me.map, destinationTransport, targets.dest);
        else
            return true;
    }

    /// A spell click runs the creature's script, then its `spell_click` row. The clicker casts ride auras.
    @Handles(Opcode.CMSG_SPELLCLICK, WorldState.inWorld)
    void handleSpellClick(const imported!"dmangos.world.session.packets".ClientGuid request)
    {
        import dmangos.scripting.api : EntityRef, SpellClicked;
        import dmangos.world.creatures.creature : Creature;

        enum uint spellClickFlag = 0x0100_0000; // UNIT_NPC_FLAG_SPELLCLICK
        enum uint playerCasts = 1, atPlayer = 2, controlVehicle = 236;
        auto npc = npcs.interactable(request.guid, spellClickFlag);
        if (npc is null)
            return;
        auto creature = cast(Creature) me.map.findObject(npc.guid);
        if (creature !is null && creature.ai !is null && creature.ai.raiseFrom(SpellClicked(EntityRef(me.state.guid))))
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
            foreach (aura; spell.casting.applyAuraName) vehicle |= aura == controlVehicle;
            const target = click[1] & atPlayer && !vehicle ? me.state.guid : npc.guid;
            if (click[1] & playerCasts || vehicle)
            {
                static if (isWotlk)
                    if (spell.isChannelled && spell.casting.applyAuraName[0] == AuraType.modPossess)
                    {
                        castSpell(spell, SpellTargets(TargetFlags.unit, target), No.triggered, 0);
                        continue;
                    }
                castTriggeredAt(spell.id, target);
            }
            else if (creature !is null && creature.ai !is null && creature.alive)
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
        if (me.map.nodeOf(object))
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
        if (crowdControl.charmed)
            return;
        if (item is null)
            return bags.sendEquipError(InventoryResult.itemNotFound);
        const proto = item.proto;
        if (proto.requiredLevel > me.state.level)
            return bags.sendEquipError(InventoryResult.cantEquipLevel, item);
        if (const error = itemUse.useItemError(item))
            return bags.sendEquipError(error);
        enum uint triggerOnUse = 0;
        const(SpellInfo)* spell;
        foreach (ref use; proto.details.spells)
            if (use.id && use.trigger == triggerOnUse && (spell = env.worldData.spells.spell(use.id)) !is null)
                break;
        static if (isWotlk) // (else its enchantment's: a tinker's, AzerothCore issues 28068, 25938)
            spell = spell ? spell : itemUse.enchantmentUseSpell(item);

        if (spell !is null && handoff && itemUse.hasChargesLeft(item))
        {
            if (const named = namedScriptHandoffTarget(spell, targets))
                if (me.actAtReplica(named, ArrivalAction(useItem: item.fullGuid, namedCreature: named, castTargets: targets)))
                    return;
            const target = spell.id == dominionOfSoul ? 0 : explicitItemTarget(*spell, targets);
            auto other = me.map.observedUnit(target);
            if (me.map.nodeOf(target))
                if (!other.isPlayer || (!melee.inCombat && !taxi.flying && isPlayerHandoffSpell(*spell)
                    && checks.checkCast(spell, targets, No.triggered, proto.entry, Yes.starting, other, Yes.playerHandoff) == SpellCastResult.ok))
                    if (me.actAtReplica(target, ArrivalAction(useItem: item.fullGuid, castTargets: targets)))
                        return;
        }
        if (namedCreature && (spell is null || !resumeNamedScriptCast(spell, namedCreature)))
            return;
        itemUse.bindOnUse(item);
        if (spell is null)
            return;
        auto actual = cast(SpellTargets) targets;
        if (spell.id == dominionOfSoul)
        {
            // Dominion's possession and haste affect the same named dragon, even if the client sent no unit.
            auto dragon = singleNamedScriptTarget(spell, acrossNodes: false);
            if (!dragon)
                return deliverCastResult(spell.id, SpellCastResult.badTargets, spell);
            actual = SpellTargets(TargetFlags.unit, dragon.combatGuid);
        }
        // Only at the creatures `item_required_target` names, if it names any (CMaNGOS's `IsTargetValidForItemUse`).
        if (!itemTargetAllowed(proto.entry, actual.unit))
        {
            bags.sendEquipError(InventoryResult.ok, item); // (the item is let go: no longer grey)
            return deliverCastResult(spell.id, SpellCastResult.badTargets, spell);
        }
        // Resolve the item's script once, where its target is authoritative.
        if (scriptHooks.itemScript(proto.entry, actual.unit ? actual.unit : actual.gameObject))
            return deliverCastResult(spell.id, SpellCastResult.dontReport, spell);
        if (!itemUse.hasChargesLeft(item))
            return deliverCastResult(spell.id, SpellCastResult.noChargesRemain, spell);
        static if (isWotlk) // (a glyph: its socket)
        {
            const refusal = glyphRefusal(env.clientData, me.state,
                spell, glyphSlot);
            if (refusal != SpellCastResult.ok)
            {
                bags.sendEquipError(InventoryResult.ok, item);
                return deliverCastResult(spell.id, refusal, spell);
            }
        }
        itemUse.usingItemGuid = item.fullGuid; // its charges are taken when the cast goes
        scope (exit) itemUse.usingItemGuid = 0;
        castSpell(spell, actual, No.triggered, proto.entry);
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
            || generic.active || channel.spell !is null)
            return 0;
        if (cluster.sendAreaDamage !is null && (remoteSpells.namedCreatureRouting(spell) != noEffect
                || remoteSpells.namedCreatureChannel(spell) != noEffect))
            return 0;
        auto chosen = singleNamedScriptTarget(spell, acrossNodes: true);
        return chosen.node && me.map.inLineOfSight(me.state.position, chosen.position) ? chosen.combatGuid : 0;
    }

    package(dmangos.world) bool resumeNamedScriptCast(const(SpellInfo)* spell, ulong target)
    {
        auto chosen = singleNamedScriptTarget(spell, acrossNodes: false);
        if (chosen && chosen.combatGuid == target && me.map.inLineOfSight(me.state.position, chosen.position))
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
        return entries.length ? targeting.scriptTargetNear(spell, entries, acrossNodes) : UnitRef.init;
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
        if (spell is null || me.state is null)
            return;
        castSpell(spell, SpellTargets(TargetFlags.unit, target ? target : me.state.guid), Yes.triggered, 0);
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
        castTriggeredAt(spellId, me.state is null ? 0 : me.state.guid);
    }

    package(dmangos.world.spells) bool forcedOnSelf; // `castForcedOnSelf`: its harmful spell may be at the player itself

    // -----------------------------------------------------------------------
    // Auto-repeating spells (Auto Shot, a wand's Shoot)
    // -----------------------------------------------------------------------

    /// The spell shot again and again (`dmangos.world.spells.autorepeat`).
    package(dmangos.world) AutoRepeat autoRepeat;

    /// Whom its spells pick beyond the explicit target (`dmangos.world.spells.targeting`).
    package(dmangos.world) SpellTargeting targeting;
    /// The spell it channels, if any.
    package(dmangos.world) SpellChannel channel;
    package(dmangos.world) SpellChecks checks; /// whether it may cast a spell, and at what

    /// The player `target` if this player may fight it now; null if not (`SpellTargeting.enemyPlayer`).
    package(dmangos.world) typeof(character) enemyPlayer(ulong target) => targeting.enemyPlayer(target);
    /// Whether this player may hurt the creature with an area or chained spell (`SpellTargeting.spellEnemy`).
    package(dmangos.world) bool spellEnemy(Creature creature) => targeting.spellEnemy(creature);

    /// Whether the player has what a shot of `spell` uses up.
    package(dmangos.world) bool hasAmmoFor(const(SpellInfo)* spell)
    {
        uint entry;
        return !ammoFor(character, spell, entry) || (entry != 0 && me.state.inventory.count(entry) > 0);
    }

    /// A shot of `spell` uses up its ammunition (or thrown weapon).
    package(dmangos.world) void takeAmmo(const(SpellInfo)* spell)
    {
        uint entry;
        if (ammoFor(character, spell, entry) && entry && !ammoKept(character, spell))
        {
            me.state.inventory.destroyCount(entry, 1);
            me.flushInventory();
        }
        else if (spell.attributes & 0x2) // a thrown weapon that does not stack wears instead (`Spell::TakeAmmo`)
        {
            import dmangos.world.core.defines : equipmentSlotRanged, InventoryType;

            const weapon = me.state.inventory.equipped(equipmentSlotRanged);
            if (weapon !is null && weapon.proto.inventoryType == InventoryType.thrown && weapon.proto.stackable <= 1)
                durability.slotLoss(equipmentSlotRanged, 1);
        }
    }

    /// The client stops shooting.
    @Handles(Opcode.CMSG_CANCEL_AUTO_REPEAT_SPELL, WorldState.inWorld)
    void handleCancelAutoRepeat()
    {
        autoRepeat.repeating = null;
    }

    /**
     * Casts `spell` at `targets`, from the item `itemEntry` (0: none). A triggered cast (one a proc, an aura or another
     * spell makes) skips the caster's checks and costs. `playerHandoff`: the cast followed its player target across
     * nodes (the caster arrived on this node to cast it).
     */
    package(dmangos.world) SpellCastResult castSpell(const(SpellInfo)* spell, SpellTargets targets,
        Flag!"triggered" triggered, uint itemEntry, Flag!"playerHandoff" playerHandoff = No.playerHandoff)
    {
        // Auto Shot and the like: from now on, at each of their times.
        if (!triggered && AutoRepeat.repeats(spell))
            return autoRepeat.start(spell, targets);
        targets.unit = targets.mask == TargetFlags.self ? me.state.guid : grounded(spell, targets, triggered);
        auto drain = triggered ? UnitRef.init : remoteLeechTarget(spell, targets.unit);
        const result = checks.checkCast(spell, targets, triggered, itemEntry, Yes.starting, drain,
            (playerHandoff || drain) ? Yes.playerHandoff : No.playerHandoff);
        if (result != SpellCastResult.ok)
        {
            if (!triggered)
                deliverCastResult(spell.id, result, spell);
            return result;
        }
        auto c = Casting(spell, targets, 0, itemEntry, triggered, true);
        static if (isWotlk)
            c.requestNumber = triggered ? 0 : castCount;
        c.playerHandoff = playerHandoff;
        c.castItemGuid = itemEntry ? itemUse.usingItemGuid : 0;
        c.custom = classRules.pendingCustom; // a cast with amounts of its own (`castCustom`)
        classRules.pendingCustom = typeof(classRules.pendingCustom).init;
        // What a cast ends as it starts (`Spell::Prepare`): an item's use, then any action; not a triggered spell's,
        // nor one that is not an action (`SPELL_ATTR_EX2_NOT_AN_ACTION`).
        enum uint notAnAction = 0x10000000;
        if (!triggered && !(spell.attributesEx2 & notAnAction))
        {
            if (itemEntry)
                auras.interruptOnCast(AuraInterrupt.itemUse, spell);
            auras.interruptOnCast(AuraInterrupt.action, spell);
        }
        // The cast began: the spell's script hears of it before anything of it happens (`OnSuccessfulStart`).
        {
            import dmangos.scripting.api : CastStarted, EntityRef;

            scriptHooks.spellEvent(spell, CastStarted(EntityRef(me.state.guid), EntityRef(targets.unit)));
        }
        if (!triggered)
        {
            c.timer = gmSession.castTimeCheat || trading.tradeSpellCompleting ? 0 : max(0, cast(int)(spellMod(SpellModOp.castingTime, spell,
                castTime(*spell, env.clientData, me.state.level)) * castHaste(spell)));
            c.castTime = c.timer;
            pushbacks = 0;
            startGlobalCooldown(spell);
            me.map.sendToWatchers(character, spellStartPacket(me.state.guid, spell.id,
                cast(uint) c.timer, targets, castRequestNumber(c), c.castItemGuid,
                ammoShown(character, env.worldData, spell)), Yes.includeSelf);
        }
        if (isNextMeleeSwingSpell(*spell))
        {
            nextSwing = c;
            return SpellCastResult.ok;
        }
        if (c.timer <= 0)
            return go(c);
        generic = c;
        pets.checkpointSummons(Yes.immediate);
        return SpellCastResult.ok;
    }

    /// Another node's unit that `spell` drains as a channel; none if it is not one.
    private UnitRef remoteLeechTarget(const(SpellInfo)* spell, ulong target)
    {
        import dmangos.world.spells.damage : isRemoteLeechChannel;

        if (cluster.sendAreaDamage is null || !target || me.map.unit(target) || !isRemoteLeechChannel(*spell))
            return UnitRef.init;
        return me.map.observedUnit(target);
    }

    /// Another node's unit that a channel of `spell` is aimed at: a named creature or a drain's; none if not one.
    package(dmangos.world.spells) UnitRef remoteChannelTarget(const(SpellInfo)* spell, ulong target)
    {
        if (remoteSpells.namedCreatureChannel(spell) != noEffect)
        {
            auto other = me.map.observedUnit(target);
            return other.isCreature ? other : UnitRef.init;
        }
        return remoteLeechTarget(spell, target);
    }

    /// The countdown of a cast in progress: it goes when its time is up.
    void update(Duration elapsed)
    {
        if (mindVisionAsked.spell && env.now() >= mindVisionAsked.deadline)
        {
            const asked = mindVisionAsked;
            mindVisionAsked = PendingMindVision.init;
            deliverCastResult(asked.spell, SpellCastResult.badTargets,
                requestNumber: isWotlk ? asked.requestNumber : castCount);
        }
        if (fishing.bobber)
            fishing.updateBobber(cast(int) elapsed.total!"msecs");
        if (persistentAreas.length)
            updatePersistentAreas(cast(int) elapsed.total!"msecs");
        effects.updateTraps(cast(int) elapsed.total!"msecs");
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
            if (due.length && !pets.checkpointSummons(Yes.immediate))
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
                    if (const node = me.map.nodeOf(hit.target))
                    {
                        auto remote = RemoteAreaDamage(node, AreaDamage(caster: me.state.guid, target: hit.target,
                            spell: hit.spell.id, effect: cast(ubyte) hit.effect, map: me.map.id, instance: me.map.instanceId,
                            triggered: hit.casting.triggered, playerProjectile: true), hit.bounce);
                        sendRolledReplicaEffect(hit.spell, hit.casting, remote);
                        continue;
                    }
                doEffect(hit.spell, hit.effect, hit.target, hit.casting, hit.bounce);
                local ~= hit;
            }
            // The charged modifiers (and Fingers of Frost's charge) of casts whose missiles have all landed.
            if (missileSpends.length)
            {
                import std.algorithm.searching : any;

                MissileSpend[] waiting;
                foreach (m; missileSpends)
                    if (pendingHits.any!(h => h.spell is m.spell))
                        waiting ~= m;
                    else
                        missileSpent(m.spell, m.hadAtStart, m.triggered);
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
                    classRules.targetTriggers(hit.spell, [hit.target], UnitRef.init);
            }
            if (due.length)
                me.flushPlayerChanges();
        }
        channel.tick(cast(int) elapsed.total!"msecs");
        if (!generic.active)
            return;
        generic.timer -= cast(int) elapsed.total!"msecs";
        if (generic.timer > 0)
            return;
        auto c = generic;
        generic.active = false;
        if (!pets.checkpointSummons(Yes.immediate))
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
     * pushback goes back by `nextPushback` (`dmangos.world.spells.casting`) a blow, never past its whole time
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
                + me.state.auras.total(AuraType.resistPushback);
            return chance > 0 && uniform(0, 100, me.map.random) < chance;
        }
        if (!periodic && generic.active && generic.timer > 0)
        {
            const spell = generic.spell;
            if (spell.casting.interruptFlags & interruptDamageCancels)
                interruptCast(SpellCastResult.interrupted);
            else if ((spell.casting.interruptFlags & interruptPushback) && !resisted(spell))
            {
                int delay = nextPushback(pushbacks);
                if (generic.timer + delay > generic.castTime)
                    delay = generic.castTime - generic.timer;
                generic.timer += delay;
                if (delay)
                {
                    pets.checkpointSummons();
                    me.deliver(spellDelayed(me.state.guid, cast(uint) delay));
                }
            }
        }
        if (channel.spell is null)
            return;
        const flags = channel.spell.casting.channelInterruptFlags;
        if (!periodic && (flags & channelDamageDuration))
        {
            if (bySelf || resisted(channel.spell))
                return;
            int delay = nextPushback(pushbacks, channel.totalTime ? channel.totalTime : channel.timer);
            if (channel.timer < delay)
                delay = channel.timer;
            if (!delay)
                return; // (3.3.5a: a third blow and on)
            channel.timer -= delay;
            channel.shortenAuras(delay);
            if (activeRecoveryChannelAura() !is null)
                pets.checkpointSummons();
            me.deliver(imported!"dmangos.protocol.spell".channelUpdate(me.state.guid, cast(uint) channel.timer));
        }
        else if (flags & channelDamage)
            channel.end(Yes.cancelled);
    }

    /// The cast in progress stops; the player and everyone around are told.
    package(dmangos.world) void interruptCast(SpellCastResult reason)
    {
        if (!generic.active)
            return;
        const id = generic.spell.id;
        const number = castRequestNumber(generic);
        static if (isWotlk)
            cancelGlobalCooldown(generic.spell);
        generic.active = false;
        pets.checkpointSummons(Yes.immediate);
        foreach (packet; spellFailurePackets(me.state.guid, id, reason, number))
            me.map.sendToWatchers(character, packet, Yes.includeSelf);
        deliverCastResult(id, reason, requestNumber: number);
    }

    /// Far Sight's spot (`SPELL_EFFECT_ADD_FARSIGHT`): a dynamic object at the spell's destination, seen from
    /// until the channel ends (it is the channel's object).
    package void makeFarSightSpot(const(SpellInfo)* spell, size_t i, const ref SpellTargets targets)
    {
        import dmangos.world.objects.dynobject : DynamicObject;
        import dmangos.world.spells.casting : radius;

        Position at = me.state.position;
        if (targets.mask & TargetFlags.destLocation)
            at = Position(targets.dest[0], targets.dest[1], targets.dest[2], at.orientation);
        removeFarSightSpot();
        auto spot = new DynamicObject(ids.nextTemporaryCounter(), me.state.guid, spell.id, i,
            radius(*spell, i, env.clientData), at);
        me.map.addObject(spot);
        farSightSpot = spot.guid;
        channel.object = spot.guid;
        seeFrom(spot.guid);
    }

    /**
     * The player sees from `eye` (an object or unit on its map: `Map.eyeOf`), or from where it stands again (0):
     * `PLAYER_FARSIGHT`, which the client moves its camera to, and the map's sight worked out from there.
     */
    package(dmangos.world) void seeFrom(ulong eye)
    {
        import dmangos.protocol.updatefields : PLAYER_FARSIGHT;

        if (me.state.values.get!PLAYER_FARSIGHT == eye)
            return;
        me.state.values.set!PLAYER_FARSIGHT(eye);
        if (me.map !is null)
            me.map.refreshVisibility(character); // the eye's surroundings (and the spot itself) before the camera moves
        me.flushPlayerChanges();
    }

    package(dmangos.world.spells) void removeFarSightSpot()
    {
        if (farSightSpot && me.map !is null)
            me.map.removeObject(farSightSpot);
        farSightSpot = 0;
    }

    /// The client stops channelling.
    @Handles(Opcode.CMSG_CANCEL_CHANNELLING, WorldState.inWorld)
    void handleCancelChanneling(const ClientSpellId request)
    {
        if (channel.spell !is null && channel.spell.id == request.id)
            channel.end(Yes.cancelled);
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
        auto at = me.state.position;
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
        const ms = modDuration(spell, duration(*spell, env.clientData, me.state.level));
        auto go = context.summonWildGameObject(me.map, entry, at, ms > 0 ? cast(uint)(ms / 1000) : 0);
        if (go is null)
            return;
        go.owner = me.state.guid;
        go.values.set!OBJECT_FIELD_CREATED_BY(me.state.guid);
        go.values.set!GAMEOBJECT_LEVEL(me.state.level);
        me.map.flushGameObject(go);
        effects.keepTrap(go, ms);
    }

    /// A persistent area aura's spot (`dmangos.world.spells.persistentareas.makePersistentArea`).
    package void makePersistentArea(const(SpellInfo)* spell, size_t i, const ref SpellTargets targets, int value)
    {
        import dmangos.world.spells.caster : Caster;
        static import dmangos.world.spells.persistentareas;

        auto caster = Caster.of(character);
        const count = persistentAreas.length;
        dmangos.world.spells.persistentareas.makePersistentArea(caster, persistentAreas, spell, i, targets, value);
        if (count != persistentAreas.length)
            pets.checkpointSummons(Yes.immediate);
    }

    /// The spots' ticks and ends (`dmangos.world.spells.persistentareas.updatePersistentAreas`).
    void updatePersistentAreas(int diff)
    {
        import dmangos.world.spells.caster : Caster;
        static import dmangos.world.spells.persistentareas;

        auto caster = Caster.of(character);
        const count = persistentAreas.length;
        dmangos.world.spells.persistentareas.updatePersistentAreas(caster, persistentAreas, diff);
        if (count != persistentAreas.length)
            pets.checkpointSummons(Yes.immediate);
    }

    /// A missile's flight time, in milliseconds: to `target` at the spell's speed (yards a second); 0: at once.
    int flightTime(const(SpellInfo)* spell, ulong target)
    {
        if (spell.casting.speed <= 0 || spell.isChannelled || target == me.state.guid)
            return 0;
        Position to;
        if (auto creature = cast(Creature) me.map.findObject(target))
            to = creature.position;
        else if (auto who = me.map.find(target))
            to = who.state.position;
        else
            return 0;
        return missileFlightMs(*spell, me.state.position, to);
    }

    /// ditto, to a spot.
    private int flightTime(const ref SpellInfo spell, const float[3] to)
    {
        return missileFlightMs(spell, me.state.position, Position(to[0], to[1], to[2]));
    }

    /// Whether effect `i` is 3.3.5a's missile at a spot, whose spell comes where and when it lands (Midsummer's
    /// torches).
    private static bool throwsAtSpot(const ref SpellInfo spell, size_t i, const ref SpellTargets targets)
    {
        return isWotlk && spell.effect[i] == SpellEffect.triggerMissile && !spell.isChannelled && !targets.unit
            && (targets.mask & TargetFlags.destLocation);
    }

    /// Moving interrupts a cast that moving interrupts (`SPELL_INTERRUPT_FLAG_MOVEMENT`).
    void spellsOnMovement(uint movementFlags)
    {
        enum uint moving = MovementFlags.forward | MovementFlags.backward | MovementFlags.strafeLeft
            | MovementFlags.strafeRight | MovementFlags.jumping | MovementFlags.fallingFar;
        // A channel ends when the player moves (or turns), if its `ChannelInterruptFlags` say so.
        enum uint channelMove = 0x08, channelTurn = 0x10; // AURA_INTERRUPT_FLAG_MOVE, _TURNING
        if (channel.spell !is null)
        {
            const flags = channel.spell.casting.channelInterruptFlags;
            if (((movementFlags & moving) && (flags & channelMove))
                || ((movementFlags & (MovementFlags.turnLeft | MovementFlags.turnRight)) && (flags & channelTurn)))
                channel.end(Yes.cancelled);
        }
        if (generic.active && (movementFlags & moving) && (generic.spell.casting.interruptFlags & interruptMovement))
            interruptCast(SpellCastResult.interrupted);
        enum uint turning = MovementFlags.turnLeft | MovementFlags.turnRight;
        if (movementFlags & moving)
            auras.interrupt(AuraInterrupt.moving);
        else if (movementFlags & turning)
            auras.interrupt(AuraInterrupt.turning);
    }

    /// Death, logging out, a far teleport: casts end.
    package(dmangos.world) void spellsOnLeave(bool leavingMap = true)
    {
        auras.areaOnLeave();
        if (generic.active)
            interruptCast(SpellCastResult.interrupted);
        channel.end(Yes.cancelled);
        endGroundCasts();
        effects.removeTraps();
        if (leavingMap && (remoteSpells.discardReplicaImpacts(me.state.guid) || pendingHits.length))
        {
            pendingHits = null;
            missileSpends = null;
            pets.checkpointSummons(Yes.immediate);
        }
        nextSwing.active = false;
    }

    /// Ground casts end when the caster leaves this map or logs out.
    private void endGroundCasts()
    {
        if (channel.spell !is null && channel.spell.hasEffect(SpellEffect.persistentAreaAura))
            channel.end(Yes.cancelled);
        if (persistentAreas.length)
        {
            import dmangos.world.spells.caster : Caster;
            import dmangos.world.spells.persistentareas : endPersistentAreas;

            auto caster = Caster.of(character);
            endPersistentAreas(caster, persistentAreas);
            pets.checkpointSummons(Yes.immediate);
        }
    }

    import dmangos.world.spells.spellhandoff : PlayerSpellHandoff;
    mixin PlayerSpellHandoff;

    /// A spell waiting for the next main-hand swing is cast
    /// instead of it. False if there was none (or it cannot be cast now): the swing goes as usual.
    package(dmangos.world) bool swingSpell(ulong victim)
    {
        if (!nextSwing.active)
            return false;
        auto c = nextSwing;
        nextSwing.active = false;
        if (c.targets.unit == 0 || c.targets.unit == me.state.guid)
            c.targets.unit = victim;
        if (checks.checkCast(c.spell, c.targets, Yes.triggered, 0, No.starting) != SpellCastResult.ok)
            return false;
        go(c);
        return true;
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
        loot.owners[me.state.guid] = true;
        loot.currentLooter = me.state.guid;
        loot.rule = LootRule.notGroup;
        if (const template_ = env.worldData.loot.skinning[t.skinningLootId])
            loot.fill(template_, env.worldData.loot, env.worldData.items, me.map.random, (uint condition) => npcs.conditionMet(condition),
                (ulong, const LootItem item) => item.condition == 0 || npcs.conditionMet(item.condition));
        // The skill: a chance to rise by the level's requirement, the one `checkSkinning` asked for.
        const required = skinningSkillFor(cast(int) creature.values.level);
        const skill = creature.skinningSkill;
        enum uint rankNormal = 0, rankRare = 4;
        objects.updateGatherSkill(skill, me.state.skillValue(skill)[0], required,
            t.rank != rankNormal && t.rank != rankRare ? 2 : 1);
        creature.values.removeFlags!UNIT_FIELD_FLAGS(Creature.unitFlagSkinnable);
        creature.skinned = true;
        creature.loot = loot;
        bindCreatureLoot(context, me.map, creature, loot);
        deadCreatures.saveCorpseLoot(creature);
        me.map.flushObjectChanges(creature);
        if (looting.lootTarget && looting.lootTarget != creature.guid)
            if (auto other = looting.lootOf(looting.lootTarget))
                other.release(character);
        loot.showContentTo(character);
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
                return me.deliver(lootError(creature.guid,
                    cast(LootError) lootErrorAlreadyPickpocketed));
            }
            creature.loot = null;
            creature.pocketsEmptied = false;
            creature.pocketsRestockAt = 0;
        }
        if (creature.loot is null)
        {
            auto loot = new Loot(creature.guid, null);
            loot.clientType = ClientLootType.pickpocketing;
            loot.owners[me.state.guid] = true;
            loot.currentLooter = me.state.guid;
            loot.rule = LootRule.notGroup;
            if (const template_ = env.worldData.loot.pickpocketing[creature.template_.pickpocketLootId])
                loot.fill(template_, env.worldData.loot, env.worldData.items, me.map.random,
                    (uint condition) => npcs.conditionMet(condition),
                    (ulong, const LootItem item) => item.condition == 0 || npcs.conditionMet(item.condition));
            const a = uniform!"[]"(0, creature.values.level / 2, me.map.random);
            const b = uniform!"[]"(0, me.state.level / 2, me.map.random);
            loot.gold = 10 * (a + b);
            creature.loot = loot;
            bindCreatureLoot(context, me.map, creature, loot);
        }
        if (creature.loot.checkpoint !is null && !creature.loot.checkpoint())
            return;
        if (looting.lootTarget && looting.lootTarget != creature.guid)
            if (auto other = looting.lootOf(looting.lootTarget))
                other.release(character);
        creature.loot.showContentTo(character);
    }

    /// The power `spell` costs this player.
    package(dmangos.world) int costOf(const ref SpellInfo spell)
    {
        import dmangos.world.spells.power : costChange;

        if (gmSession.powerCheat)
            return 0;
        const level = me.state.level;
        const createMana = me.state.stats.baseMana, createHealth = me.state.stats.baseHealth;
        const maxPower = knownPower(spell.casting.powerType)
            ? me.state.values.maxPower(cast(Power) spell.casting.powerType) : 0;
        enum uint drainAllPower = 0x2; // SPELL_ATTR_EX_DRAIN_ALL_POWER: Lay on Hands takes all the mana
        if ((spell.attributesEx & drainAllPower) && knownPower(spell.casting.powerType))
            return cast(int) me.state.values.power(cast(Power) spell.casting.powerType);
        const change = costChange(me.state.auras, spell.casting.school, spell.casting.powerType);
        const flat = powerCost(spell, level, createMana, createHealth, maxPower) + change.flat;
        return max(0, spellMod(SpellModOp.cost, &spell, flat) * (100 + change.percent) / 100);
    }

    import dmangos.world.spells.spellimpact : PlayerSpellImpact;
    mixin PlayerSpellImpact;

    /// Effect `i` of the cast `c` on `target`: the effect stage every caster shares (`dmangos.world.spells.effects`).
    void doEffect(const(SpellInfo)* spell, size_t i, ulong target, ref Casting c, uint bounce = 0)
    {
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.spells.effects : applyEffect;

        auto caster = Caster.of(character);
        applyEffect(caster, spell, i, target, c, bounce);
    }

    /**
     * The amount of effect `i` of `spell` as this player casts it: the cast's own (`effectCustom`) or rolled, by its
     * tooltip's formula and its combo points (`amountByTooltip`), with its modifiers (`effectMod`).
     */
    package int effectAmount(const(SpellInfo)* spell, size_t i)
    {
        const custom = classRules.effectCustom.has(i);
        const base = custom ? classRules.effectCustom.values[i] : effectValue(*spell, i, me.state.level, uniform01(me.map.random));
        return effectMod(spell, i, amountByTooltip(spell, i, base, custom));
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
            marked = body_.values.hasAnyFlag!CORPSE_FIELD_FLAGS(CorpseFlags.lootable);
        }
        auto victim = owner ? melee.playerOnMap(owner) : null;
        if (victim is null || victim is character
                || victim.state.deathState == DeathState.alive || victim.death.teamId == death.teamId)
            return;
        if (!targets.corpse)
        {
            at = victim.state.position;
            marked = victim.state.values.hasAnyFlag!UNIT_FIELD_FLAGS(UnitFlags.skinnable);
        }
        const p = me.state.position;
        if (marked && p.distanceSq(at) <= 10.0f ^^ 2)
            victim.death.removedInsignia(character);
    }

    /// An instant kill: `SMSG_SPELLINSTAKILLLOG` around, and damage of all the target's health.
    package void instakill(const(SpellInfo)* spell, ulong target)
    {
        const killLog = instakillLog(target, spell.id, me.state.guid);
        if (auto creature = cast(Creature) me.map.findObject(target))
        {
            if (!creature.alive)
                return;
            me.map.sendToWatchers(character, killLog, Yes.includeSelf);
            const given = petAuras.sacrificed(spell, creature); // Demonic Sacrifice (dmangos.world.creatures.petauras)
            spellAttacked(creature, creature.values.health);
            if (given)
                if (const aura = env.worldData.spells.spell(given))
                    castSpell(aura, SpellTargets(TargetFlags.self, me.state.guid), Yes.triggered, 0);
            return;
        }
        auto other = target == me.state.guid ? character : melee.playerOnMap(target);
        if (other is null || other.state.deathState != DeathState.alive)
            return;
        me.map.sendToWatchers(character, killLog, Yes.includeSelf);
        {
            import dmangos.world.combat.unit : Blow, dealDamage;

            dealDamage(me.unit, other.unit, other.state.values.health, Blow.spell());
        }
    }

    /// A duration with the modifiers (an aura's that lasts until cancelled stays so).
    package(dmangos.world) int modDuration(const(SpellInfo)* spell, int ms)
    {
        if (combo.spending)
            if (const entry = env.clientData.spellDurations.lookup(spell.casting.durationIndex))
                ms = comboDuration(ms, entry.maximum, combo.spending);
        if (ms <= 0)
            return ms;
        return max(0, cast(int)(spellMod(SpellModOp.duration, spell, ms) * hasteOnDuration(spell)));
    }

    /**
     * 2.x: what spell haste makes of the duration and tick period of `spell` (1: nothing): a spell with
     * `SPELL_ATTR_EX5_SPELL_HASTE_AFFECTS_PERIODIC` (every channel's) lasts and ticks faster, its ticks as many (2.1.0).
     */
    package(dmangos.world) float hasteOnDuration(const(SpellInfo)* spell)
    {
        enum uint hasteAffectsPeriodic = 0x2000;
        static if (isTbc)
            if ((spell.casting.attributesEx5 & hasteAffectsPeriodic)
                    || (isWotlk && me.state.auras.affecting(AuraType.periodicHaste, *spell))) // (Shadowform's, two glyphs')
                return me.state.castSpeedFactor();
        return 1;
    }

    /// The combo points this player has built (`dmangos.world.spells.combopoints`).
    package(dmangos.world) ComboPoints combo;
    /// The cooldowns running and saved (`dmangos.world.spells.cooldowns`).
    package(dmangos.world) SpellCooldowns cooldowns;
    /// The angler's bobber (`dmangos.world.spells.fishing`).
    package(dmangos.world) Fishing fishing;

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
                ? me.state.stats.rangedAttackPower : me.state.stats.attackPower);
        if (threat <= 0)
            return;
        import dmangos.world.combat.relations : canAttack;

        const school = spell.casting.school < 7 ? spell.casting.school : 0;
        const factor = me.state.damageMods.threat[school] * threatFactor(spell);
        foreach (guid; landed)
        {
            auto unit = guid == me.state.guid ? UnitRef.of(character) : me.map.unit(guid);
            if (!unit)
                continue;
            if (unit.kind == UnitKind.creature && unit.creature.alive && unit.creature.ai !is null
                && canAttack(melee.relatingNow(), unit.relating, env.clientData))
            {
                unit.creature.ai.addThreat(UnitRef.of(character), threat / targets * factor);
                me.map.wake(unit.creature.guid);
            }
            else if (unit.kind == UnitKind.player)
                assistThreat(me.map, unit.session.melee.threateners, UnitRef.of(character),
                    cast(uint)(threat * threatFactor(spell)), *spell, null, 1.0f);
        }
    }

    /// `value` of `spell`'s property `op`, with this player's spell modifiers (talents).
    package(dmangos.world) T spellMod(T)(SpellModOp op, const(SpellInfo)* spell, T value)
    {
        const modified = applySpellMod(me.state.auras.list, op, *spell, value);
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

        foreach (aura; me.state.auras.list)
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
                    const owner = classRules.castingFor !is null ? classRules.castingFor.id : spell.id;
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
            // (not a triggered cast's, but an Auto Shot's: Rapid Killing's "next Aimed Shot, Arcane Shot or Auto Shot")
            if ((triggered && !AutoRepeat.repeats(spell)) || !hadAtStart.canFind!(a => a is u.aura)
                    || !me.state.auras.list.canFind!(a => a is u.aura))
                continue;
            if (u.aura.charges > 1)
                --u.aura.charges;
            else
                auras.removeSpent(u.aura); // (it goes; a Forever realm's Rapid Recuperation)
        }
    }

    /**
     * `parent`'s trigger effect casts `triggered` at `targets`: its charged modifiers are `parent`'s, spent as that
     * cast ends (Cold Blood on both of Mutilate's blows).
     */
    package(dmangos.world) void castTriggeredBy(const(SpellInfo)* parent, const(SpellInfo)* triggered,
        const ref SpellTargets targets)
    {
        const outer = classRules.castingFor;
        if (outer is null)
            classRules.castingFor = parent;
        scope (exit)
            classRules.castingFor = outer;
        castSpell(triggered, targets, Yes.triggered, 0);
    }

    /// An effect's value with the modifiers of its own index and of all effects (and the class rules': Permafrost).
    package(dmangos.world) int effectMod(const(SpellInfo)* spell, size_t i, int value)
    {
        return spellMod(SpellModOp.allEffects, spell, classRules.classEffectMod(spell, i, spellMod(effectOp(i), spell, value)));
    }

    /// `SPELL_EFFECT_DISPEL` by this player at `target` (0: itself) (`dmangos.world.spells.auraapplication.dispel`).
    package(dmangos.world) void dispelEffect(const(SpellInfo)* spell, size_t i, ulong target, int count)
    {
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.spells.auraapplication : dispel;

        auto caster = Caster.of(character);
        dispel(caster, spell, i, target == 0 ? me.unit : me.map.unit(target), count);
    }

    /**
     * A partial resist by a player of `level` with `resistance` (no level bonus, as a creature has): a share
     * of `damage` resisted (taken off it, and returned); a negative resistance adds to it instead.
     */
    package(dmangos.world) uint partialResist(ref uint damage, int resistance, uint level)
    {
        import std.random : uniform;
        import dmangos.world.combat : Fighter, partiallyResisted;

        Fighter victim;
        victim.player = true;
        victim.level = level;
        const r = partiallyResisted(damage, resistance, me.state.level, victim, binary: false,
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
        auto other = owner == me.state.guid ? null : melee.playerOnMap(owner);
        if (other is null || other.state.deathState == DeathState.alive)
            return;
        ref const v = other.state.values;
        uint health, mana;
        if (spell.effect[i] == SpellEffect.resurrectNew)
        {
            health = value > 0 ? value : 0;
            mana = spell.miscValue[i] > 0 ? spell.miscValue[i] : 0;
        }
        else
        {
            const share = value > 0 ? value : 0;
            health = cast(uint)(ulong(v.maxHealth) * share / 100);
            mana = cast(uint)(ulong(v.maxPower(0)) * share / 100);
        }
        other.death.resurrectRequested(me.state.guid, me.state.mapId, me.state.position, health, mana,
            !spell.noResurrectTimer);
    }

    /// Whether this player may help `guid` with a spell: a unit here it may not attack.
    /// What refuses a cast the caster begins for what it is now: held (`crowdControlRefusal`), mounted, Cannibalize
    /// with no corpse near; `SpellCastResult.ok` if nothing does.
    package(dmangos.world.spells) SpellCastResult casterRefusal(const(SpellInfo)* spell)
    {
        enum uint cannibalize = 20577;
        const held = checks.crowdControlRefusal(spell);
        if (held != SpellCastResult.ok)
            return held;
        const riding = mounting.mountedCastRefusal(spell, triggered: false); // "You are mounted" (`dmangos.world.character.mounting`)
        if (riding != SpellCastResult.ok)
            return riding;
        if (spell.id == cannibalize && !edibleCorpseNear(range(*spell, env.clientData)[1]))
            return SpellCastResult.noEdibleCorpses;
        if (!auras.areaAllows(spell.id, &npcs.conditionMet)) // a spell of other areas (`area_spell`)
            return SpellCastResult.incorrectArea;
        // 2.4.3: a flying mount or Flight Form (`SPELL_ATTR_EX4_ONLY_FLYING_AREAS`) only where The Burning Crusade's
        // continent is (CMaNGOS-tbc `GetSpellAllowedInLocationError`: the zone's content map, of addon 1, a continent)
        static if (isTbc)
            if ((spell.casting.attributesEx4 & onlyFlyingAreas) && !flyingAllowedHere() && !env.settings.classicChanges.flyingMountsRun)
                return SpellCastResult.requiresArea;
        // 3.3.5a: and not in an area flagged no-fly (0x20000000: Dalaran's city, Wintergrasp; the flag's meaning, the
        // cores' estimate). Who flies in is warned and set down there (`Restricted Flight Area`), not grounded at once.
        static if (isWotlk)
            if (spell.casting.attributesEx4 & onlyFlyingAreas)
                if (const area = env.clientData.areas.lookup(me.state.area))
                    if (area.flags & 0x2000_0000)
                        return SpellCastResult.requiresArea;
        return SpellCastResult.ok;
    }

    /// `SPELL_ATTR_EX4_ONLY_FLYING_AREAS`: a flying mount's, Flight Form's.
    package(dmangos.world) enum uint onlyFlyingAreas = 0x04000000;

    /// 2.4.3: whether the player is where one may fly: on The Burning Crusade's continent (its zone's content map).
    package(dmangos.world) bool flyingAllowedHere()
    {
        const where = env.clientData.contentMap(me.state.mapId, me.state.zone);
        const entry = env.clientData.maps.lookup(where);
        // 3.3.5a: Northrend only with Cold Weather Flying (54197) (patch 3.0.2; TrinityCore 3.3.5 `IsKnowHowFlyIn`)
        static if (isWotlk)
        {
            enum uint northrend = 571, coldWeatherFlying = 54_197;
            if (where == northrend && !me.state.knowsSpell(coldWeatherFlying))
                return false;
        }
        return entry !is null && entry.expansion >= 1 && isContinentMap(where);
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
        const at = me.state.position;
        foreach (creature; me.map.creaturesNear(at, reach))
            if (!creature.alive && (creature.template_.creatureType == undead || creature.template_.creatureType == humanoid)
                    && !targeting.assistableBody(creature.guid))
                return true;
        foreach (other; me.map.playersNear(at, reach))
            if (!other.alive && other.combatGuid != me.state.guid && !targeting.assistableBody(other.combatGuid))
                return true;
        foreach (object; me.map.objectsNear(at, reach))
            if (auto corpse = cast(Corpse) object)
                if (corpse.owner != me.state.guid && !targeting.assistableBody(corpse.owner))
                    return true;
        return false;
    }

    /// A school's damage to a player (`dmangos.world.spells.damage.spellDamage`). Returns the damage dealt.
    package(dmangos.world) uint spellDamageToPlayer(const(SpellInfo)* spell, typeof(character) other, uint damage, bool withBonus = true,
        int modOp = -1)
    {
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.spells.damage : SpellDamage;
        static import dmangos.world.spells.damage;

        auto caster = Caster.of(character);
        return dmangos.world.spells.damage.spellDamage(caster, spell, other.unit, damage, spell.casting.school,
            SpellDamage(withBonus, modOp));
    }

    /// The damage bonus of a direct spell (`dmangos.world.spells.damage.spellDamageBonus`).
    package(dmangos.world) uint spellDamageBonus(const(SpellInfo)* spell, uint school)
    {
        import dmangos.world.spells.caster : Caster;
        static import dmangos.world.spells.damage;

        auto caster = Caster.of(character);
        return dmangos.world.spells.damage.spellDamageBonus(caster, spell, school);
    }

    /// Spell power for the schools in the mask.
    package(dmangos.world) int spellPower(uint schoolMask)
    {
        import dmangos.world.spells.power : damagePower;
        return damagePower(me.state.stats, me.state.values, me.state.auras, cast(int) schoolMask);
    }

    /// The caster's bonus to healing.
    package(dmangos.world) int healingPower()
    {
        static import dmangos.world.spells.power;
        return dmangos.world.spells.power.healingPower(me.state.stats, me.state.values, me.state.auras);
    }

    /// A target's resistance to `school` as this caster's spells meet it (`Caster.targetResistance`).
    package(dmangos.world) int targetResistance(int resistance, uint school)
    {
        import dmangos.world.spells.caster : Caster;

        return Caster.of(character).targetResistance(resistance, school);
    }

    /// The healing bonus (`dmangos.world.spells.damage.healingBonus`).
    package(dmangos.world) uint healingBonus(const(SpellInfo)* spell)
    {
        import dmangos.world.spells.caster : Caster;
        static import dmangos.world.spells.damage;

        auto caster = Caster.of(character);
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
        const mods = &me.state.damageMods;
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

        auto caster = Caster.of(character);
        return dmangos.world.spells.damage.spellDamage(caster, spell, me.map.unitOf(victim), damage, school,
            SpellDamage(withBonus, modOp, periodic));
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
            if (guid == me.state.guid)
                continue;
            auto victim = me.map.unit(guid);
            if (!victim || !victim.alive || !classRules.hostileTo(victim))
                continue;
            auras.procAuras(spellProcFlags(*spell, No.positive, No.victim), victim, ProcHit(spell, ProcEx.normalHit, 0, 0, false));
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
        const flags = spellProcFlags(*spell, No.positive, No.victim);
        auras.procAuras(flags, victim, hit);
        if (victim.alive)
            classRules.victimAuraProcs(victim, flags, hit);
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
            auto other = target == me.state.guid ? me.unit : me.map.unit(target);
            if (target != me.state.guid && other && classRules.hostileTo(other))
                continue; // a harmful one's: `harmlessHitProcs`
            auras.procAuras(spellProcFlags(*spell, Yes.positive, No.victim), other, ProcHit(spell, ProcEx.normalHit, 0, 0, false));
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
        melee.enterCombatFor(melee.combatLinger);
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

        auto caster = Caster.of(character);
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
        import dmangos.protocol.updatefields;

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
        const ms = duration(*spell, env.clientData, me.state.level);
        auto critter = context.summonCreature(me.map, entry, Position.init, ms > 0 ? TempSpawnType.timed : TempSpawnType.manual,
            ms > 0 ? ms : 0, me.state.guid);
        if (critter is null)
            return;
        companion = critter.guid;
        const faction = me.state.values.factionTemplate;
        critter.factionTemplate = env.clientData.factionTemplates.lookup(faction);
        critter.values.setFactionTemplate(faction);
        critter.values.set!UNIT_FIELD_SUMMONEDBY(me.state.guid);
        critter.values.set!UNIT_FIELD_CREATEDBY(me.state.guid);
        critter.values.set!UNIT_CREATED_BY_SPELL(spell.id);
        critter.values.addFlags!UNIT_FIELD_FLAGS(UnitFlags.immuneToPlayer
            | UnitFlags.immuneToNpc);
        critter.ai.hostReactState(Reaction.passive);
        critter.ai.hostFollow(EntityRef(me.state.guid), 2, PI / 2);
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
        static if (isWotlk)
        {
            import dmangos.protocol.mirrorimage : MirrorLooks, mirroredSlots, mirrorImageData;
            import dmangos.world.character.charenum : PlayerFlags;
            import dmangos.world.creatures.creature : Creature;

            auto image = cast(Creature) me.map.findObject(request.guid);
            if (image is null)
                return;
            MirrorLooks looks = {display: image.values.get!UNIT_FIELD_DISPLAYID};
            auto mirrored = me.map.unit(image.mirrored);
            if (mirrored.session !is null && mirrored.session.state !is null)
            {
                const v = &mirrored.session.state.values;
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
            const home = me.state.data.homeBind;
            travel.commandTeleport(home.map, Position(home.x, home.y, home.z, me.state.position.orientation));
        }
        // The spell's own place (`spell_target_position`): a mage's teleports, a portal's; one whose targets name none,
        // its row all the same (as a creature's: Kalecgos's spectral realm, 46019 and 46020).
        else if (const to = spell.id in env.worldData.spellTargets)
            travel.commandTeleport(to.map, to.at);
        else if (b == ImplicitTarget.database || spell.implicitTargetA[i] == ImplicitTarget.database)
            info!"%s: spell %s teleports to a place `spell_target_position` does not have"(me.remoteAddress, spell.id);
        else if (cast(uint) b == behindTarget && c.targets.unit && c.targets.unit != me.state.guid)
        {
            // 2.4.3's TARGET_LOCATION_CASTER_TARGET_BEHIND (65: Shadowstep): just behind its target, facing it
            import std.math : cos, sin;

            auto other = me.map.unit(c.targets.unit);
            if (!other)
                return;
            enum float behind = 1.5f;
            const at = other.position;
            travel.commandTeleport(me.state.mapId, Position(at.x - behind * cos(at.orientation),
                at.y - behind * sin(at.orientation), at.z, at.orientation));
        }
        else if (c.targets.mask & TargetFlags.destLocation)
            travel.commandTeleport(me.state.mapId, Position(c.targets.dest[0], c.targets.dest[1], c.targets.dest[2],
                me.state.position.orientation));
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
