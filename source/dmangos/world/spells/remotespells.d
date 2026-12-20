/**
 * How this node's spells reach the units other nodes simulate, and theirs reach its own
 * (`WorldContext.remoteSpells`): area damage and heals, a game object's spell, a creature's swing, a periodic aura's
 * result and a spell's impact on a replica, each sent to the unit's node and the result sent back. The links
 * themselves (`sendAreaDamage` and the like) stay on the context, set by the cluster bridge.
 */
module dmangos.world.spells.remotespells;

import std.typecons : Flag, No, Yes;

import dmangos.clientversion : isWotlk;
static if (isWotlk)
    import dmangos.world.instances.battlefeats : chargeStruck;
import dmangos.protocol.combat : attackerStateUpdate, damageShieldLog;
import dmangos.bytes : ByteReader, ByteWriter;
import core.time : Duration, minutes, MonoTime, msecs, seconds;
import dmangos.world.creatures.creature : Creature, CreatureParts, CreatureSpawn, CreatureTemplate, Npc, NpcStandIn, TempSpawn, TempSpawnType, VirtualItem;
import dmangos.world.objects.gameobject : GameObject, GameObjectSpawn, GameObjectTemplate, GameObjectType, GoLootState;
import dmangos.world.objects.movement : Position;
import dmangos.world.cluster.replication : Replicator;
import dmangos.world.objects : HighGuid, highGuidOf, isCreatureGuid, makeGuid, temporaryCounterStart, UpdateValues;
import dmangos.world.combat.unit : UnitKind, UnitRef;
import dmangos.world.combat : AttackType, Fighter;
import dmangos.world.combat.relations : Relating;
import dmangos.protocol.opcodes : ChatType, Language, Opcode;
import dmangos.world.core.map : Map;
import dmangos.world.spells : SpellInfo;
import dmangos.scripting.api : ActionResult, EntityRef, GameObjectHost, Location, QuestProgress, Waypoint;
import dmangos.cluster.protocol : AreaDamage, CreatureLoan, CreatureSwing, GameObjectSpell, GmRemote, GroupCommand, GroupLootRoll,
    KillShare, LootCoinShare, PartyHeal, PeriodicResult, QuestLootCheck, ScriptSignal, SwingRetaliation;
import dmangos.world.character : Character;
import dmangos.world.spells.ids : ImplicitTarget, SpellEffect, noEffect;
import dmangos.cluster.protocol : MindVisionTarget, TotemWeaponEnchant;
import dmangos.world.core.context : WorldContext;
import dmangos.cluster.protocol : PartyAreaAura, RemoteSpellBenefit;
import dmangos.world.character.loothandlers : rewardCreatureKillFor;
import dmangos.world.combat.combathandlers : Melee;
import dmangos.world.core.idsource : IdSource;
import dmangos.world.core.scriptworld : ScriptWorld;
import dmangos.world.creatures.ai : assistThreat;
import dmangos.world.objects : isPlayerGuid;
import dmangos.world.spells.aurahandlers : raidAreaAura;
import dmangos.world.spells.auras : Aura;
import dmangos.world.spells.classspells : ClassRules;
import dmangos.world.spells.damage : crystalPrison;

/// See the module documentation.
final class RemoteSpells
{
    private IdSource ids; /// the world context's role (docs/ARCHITECTURE.md, "Dependencies")
    private ScriptWorld scripting; /// the world context's role (docs/ARCHITECTURE.md, "Dependencies")
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    private WorldEnvironment env; /// what it runs on (docs/ARCHITECTURE.md, "Dependencies")

    import dmangos.world.core.map : MapDirectory;
    private MapDirectory mapDir; /// the maps
    import dmangos.world.character : PlayerDirectory;
    private PlayerDirectory players; /// the players, here and on other nodes
    private WorldContext context;
    import dmangos.world.objects.ships : Ships;
    private Ships fleet; /// the ships and zeppelins
    import dmangos.world.cluster.hooks : ClusterHooks;
    import dmangos.world.creatures.dbscripts : DbScripts;
    import dmangos.world.objects.scriptrunner : ObjectScripts;
    import dmangos.world.core.remoteplayers : RemotePlayers;
    private ClusterHooks cluster; /// how this node reaches the others
    private DbScripts dbScripts; /// the database scripts under way
    private ObjectScripts objectScripts; /// the game objects' scripts
    private RemotePlayers remotePlayers; /// the players on other nodes


    this(WorldContext world, Ships fleet, ClusterHooks cluster, DbScripts dbScripts,
        ObjectScripts objectScripts,
        RemotePlayers remotePlayers)
    {
        this.ids = world;
        this.scripting = world;
        this.env = world;
        this.context = world;
        this.fleet = fleet;
        this.cluster = cluster;
        this.dbScripts = dbScripts;
        this.objectScripts = objectScripts;
        this.remotePlayers = remotePlayers;
        this.mapDir = world;
        this.players = world;
    }

    package ulong[ushort] lastAreaDamage, lastAreaDamageReply;

    /// The first named effect with an implementation available on the chosen target's node.
    package(dmangos.world) size_t namedCreatureRouting(const(SpellInfo)* spell)
    {
        import dmangos.world.spells.damage : databaseSpellEffect, namedCreatureEffect;

        const effect = namedCreatureEffect(*spell);
        if (effect == noEffect || !context.spellScriptTargets(spell.id).length || scripting.spellScript(spell.id))
            return noEffect;
        if (databaseSpellEffect(spell.effect[effect]) && !env.worldData.dbScripts.targetsOnly(spell.id))
            return noEffect;
        return effect;
    }

    /// A creature hit a local unit. A named creature or a player with target-only database steps can run them here.
    package(dmangos.world) bool hasLocalHitScript(Map map, const(SpellInfo)* spell, size_t i, ulong target)
    {
        if (map.creatureAt(target) !is null) return namedCreatureRouting(spell) == i;
        return map.find(target) !is null && spell.effect[i] == SpellEffect.scriptEffect
            && env.worldData.dbScripts.targetsOnly(spell.id) && !scripting.spellScript(spell.id);
    }

    /// The first applicable effect in a shared target group, including auras when damage is excluded.
    package(dmangos.world) size_t namedCreatureEffectFor(const(SpellInfo)* spell, size_t first, uint entry)
    {
        import dmangos.world.spells.damage : remoteTargetAuraEffects;

        if (first == noEffect)
            return noEffect;
        const excluded = scripting.scriptTargetExclusions(spell.id, entry);
        if (!(excluded & (1u << first)))
            return first;
        if (spell.effect[first] == SpellEffect.schoolDamage || spell.effect[first] == SpellEffect.applyAura)
        {
            const auras = remoteTargetAuraEffects(*spell, first) & ~excluded;
            foreach (i; first + 1 .. spell.effect.length)
                if (auras & (1u << i))
                    return i;
        }
        return noEffect;
    }

    package(dmangos.world) const(uint)[] namedCreatureEntries(const(SpellInfo)* spell, size_t first)
    {
        const entries = context.spellScriptTargets(spell.id);
        if (spell.id !in env.worldData.spellScriptTargetMasks)
            return entries;
        uint[] eligible;
        foreach (entry; entries)
            if (namedCreatureEffectFor(spell, first, entry) != noEffect)
                eligible ~= entry;
        return eligible;
    }

    package(dmangos.world) size_t namedCreatureChannel(const(SpellInfo)* spell)
    {
        import dmangos.world.spells.casting : duration;
        import dmangos.world.spells.damage : namedChannelTriggerEffect, namedCreatureChannelEffect,
            permanentNamedCreatureVisual;

        const effect = namedCreatureChannelEffect(*spell);
        const ms = duration(*spell, env.clientData, spell.spellLevel);
        return effect != noEffect && namedCreatureEntries(spell, effect).length && !scripting.spellScript(spell.id)
            && (ms > 0 || (ms < 0 && permanentNamedCreatureVisual(spell.id)))
            && (namedChannelTriggerEffect(*spell) == noEffect || namedChannelCompletionSpell(spell) !is null)
            ? effect : noEffect;
    }

    /// A single terminal dummy hit with no spell script of its own can run where its creature is owned.
    package const(SpellInfo)* namedChannelCompletionSpell(const(SpellInfo)* spell)
    {
        import dmangos.world.creatures.dbscripts : DbScriptType;
        import dmangos.world.spells.casting : duration;
        import dmangos.world.spells.damage : crystalPrisonCompletion, namedChannelTriggerEffect, namedCreatureShape;
        import dmangos.world.spells.ids : SpellEffect;

        const effect = namedChannelTriggerEffect(*spell);
        if (effect == noEffect || spell.casting.amplitude[effect] != duration(*spell, env.clientData, spell.spellLevel))
            return null;
        const child = env.worldData.spells.spell(spell.triggerSpell[effect]);
        if (child is null || (child.casting.speed != 0 && child.id != crystalPrisonCompletion)
            || child.isChannelled
            || child.effect[0] != SpellEffect.dummy || child.effect[1] || child.effect[2]
            || namedCreatureShape(*child, 0) != ImplicitTarget.unitScriptNearCaster || child.casting.chainTarget[0] > 1
            || !context.spellScriptTargets(child.id, 0).length || scripting.spellScript(child.id)
            || env.worldData.dbScripts.steps(DbScriptType.spell, child.id).length)
            return null;
        return child;
    }

    package(dmangos.world) ImplicitTarget namedGameObjectRouting(const(SpellInfo)* spell, size_t effect)
    {
        import dmangos.world.spells.scripttargets : buildingShape, namedGameObjectShape;

        const shape = namedGameObjectShape(*spell, effect);
        if (shape != ImplicitTarget.none && !scripting.spellScript(spell.id) && env.worldData.spellScriptObjects.get(spell.id, null).length)
            return shape;
        return buildingShape(*spell, effect); // a siege's: the buildings it reaches
    }

    package(dmangos.world) bool onlyNamedGameObjectEffects(const(SpellInfo)* spell)
    {
        bool found;
        foreach (i, effect; spell.effect)
        {
            if (effect == SpellEffect.none)
                continue;
            if (namedGameObjectRouting(spell, i) == ImplicitTarget.none)
                return false;
            found = true;
        }
        return found;
    }

    package ulong[ushort] lastGameObjectSpell, lastGameObjectSpellReply;

    package bool namedGameObjectGeometry(Map map_, const(SpellInfo)* spell, size_t effect, ImplicitTarget shape,
        Position origin, out Position center, out float reach)
    {
        import std.math : isFinite;
        import dmangos.world.spells.casting : radius;
        import dmangos.world.spells.scripttargets : namedCreatureRange;

        center = origin;
        if (spell.implicitTargetA[effect] == ImplicitTarget.database)
        {
            const location = spell.id in env.worldData.spellTargets;
            if (location is null || location.map != map_.id)
                return false;
            center = location.at;
        }
        const ruled = context.scripts.rule(spell.id).effectRadius[effect]; // (the Beacon Torch's)
        reach = ruled > 0 ? ruled : shape == ImplicitTarget.gameobjectScriptNearCaster
            ? namedCreatureRange(*spell, env.clientData) : radius(*spell, effect, env.clientData);
        return isFinite(reach) && reach > 0 && env.clientData.isValidMapCoord(map_.id, center.x, center.y, center.z);
    }

    package(dmangos.world) ulong[] namedGameObjectTargets(Map map_, const(SpellInfo)* spell, size_t effect, ImplicitTarget shape,
        Position origin, out Position center, scope bool delegate(ulong) visible = null)
    {
        import dmangos.world.spells.scripttargets : buildingShape, buildingsInArea, namedGameObjectsInArea,
            nearestNamedGameObject;

        float reach;
        if (!namedGameObjectGeometry(map_, spell, effect, shape, origin, center, reach))
            return null;
        const entries = env.worldData.spellScriptObjects.get(spell.id, null);
        const acrossNodes = cluster.sendGameObjectSpell !is null;
        if (buildingShape(*spell, effect) != ImplicitTarget.none)
            return buildingsInArea(map_, center, reach, env.clientData, acrossNodes, spell.casting.maxAffectedTargets);
        if (shape != ImplicitTarget.gameobjectScriptNearCaster)
            return namedGameObjectsInArea(map_, center, reach, effect, entries, acrossNodes, spell.casting.maxAffectedTargets,
                visible);
        auto object = nearestNamedGameObject(map_, center, reach, effect, entries, acrossNodes, visible);
        return object is null ? null : [object.guid];
    }

    package void activateNamedGameObject(UnitRef caster, const(SpellInfo)* spell, size_t effect, ulong guid,
        Position origin, bool triggered)
    {

        const shape = namedGameObjectRouting(spell, effect);
        if (!env.canWrite() || caster.kind == UnitKind.none || shape == ImplicitTarget.none)
            return;
        auto map_ = caster.map;
        if (const node = map_.nodeOf(guid))
        {
            if (cluster.sendGameObjectSpell is null || node == env.node)
                return;
            const message = GameObjectSpell(ids.nextGameplaySequence(), caster.combatGuid, guid,
                spell.id, map_.id, map_.instanceId, cast(ubyte) effect, origin.x, origin.y, origin.z, triggered);
            cluster.sendGameObjectSpell(node, message);
        }
        else if (auto object = map_.gameObjectAt(guid))
            applyNamedGameObject(map_, spell, effect, shape, object, origin, caster.combatGuid);
    }

    package struct ObjectAnimationImpact
    {
        MonoTime arrives;
        Map map;
        GameObject object;
        uint animation;
    }
    package ObjectAnimationImpact[] objectAnimations;

    /// A trap (game object `entry`) at `at` on `map` for `seconds`, its fuse lit for `fuseMs` (0: none); false if it
    /// could not be made.
    package(dmangos.world) bool placeFusedTrap(Map map, uint entry, Position at, uint seconds, uint fuseMs)
    {
        auto trap = context.summonWildGameObject(map, entry, at, seconds);
        if (trap is null)
            return false;
        if (fuseMs)
        {
            trap.restoreTimer = fuseMs;
            map.wake(trap.guid);
        }
        return true;
    }

    package(dmangos.world) void landObjectAnimations(MonoTime now)
    {
        import dmangos.protocol.gameobject : gameObjectAnimation;
        size_t kept;
        foreach (impact; objectAnimations)
            if (impact.arrives > now)
                objectAnimations[kept++] = impact;
            else if (impact.map.gameObjectAt(impact.object.guid) is impact.object && env.canWrite())
                impact.map.sendToObservers(impact.object.guid, gameObjectAnimation(impact.object.guid, impact.animation));
        objectAnimations.length = kept;
    }

    package bool applyNamedGameObject(Map map_, const(SpellInfo)* spell, size_t effect, ImplicitTarget shape,
        GameObject object, Position origin, ulong casterGuid)
    {
        import dmangos.protocol.gameobject : gameObjectAnimation;
        import dmangos.world.objects.gameobject : GameObjectAction;
        import dmangos.world.spells.scripttargets : buildingShape, namedGameObjectAnimation, namedGameObjectEntry;

        if (buildingShape(*spell, effect) != ImplicitTarget.none)
            return hitBuildingBySpell(map_, spell, effect, object, origin, casterGuid);
        if (!namedGameObjectEntry(env.worldData.spellScriptObjects.get(spell.id, null), effect, object.spawn.entry))
            return false;
        Position center;
        float reach;
        if (!namedGameObjectGeometry(map_, spell, effect, shape, origin, center, reach))
            return false;
        const at = object.position;
        if (!(at.distanceSq(center) <= reach ^^ 2))
            return false;
        const animation = namedGameObjectAnimation(*spell, effect);
        if (animation >= 0 && context.scripts.rule(spell.id).usesNamedObject)
            objectScripts.gameObjectUsed(object, map_, casterGuid, spell: spell.id);
        if (animation >= 0 && spell.casting.speed > 0)
        {
            import core.time : msecs;
            import std.math : sqrt;
            const distance = sqrt((at.x-origin.x) ^^ 2 + (at.y-origin.y) ^^ 2 + (at.z-origin.z) ^^ 2);
            objectAnimations ~= ObjectAnimationImpact(env.now() + (cast(int)(1000 * distance / spell.casting.speed)).msecs,
                map_, object, cast(uint) animation);
        }
        else if (animation >= 0)
            map_.sendToObservers(object.guid, gameObjectAnimation(object.guid, cast(uint) animation));
        else if (context.scripts.rule(spell.id).usesNamedObject)
            objectScripts.gameObjectUsed(object, map_, casterGuid, spell: spell.id);
        else if (spell.miscValue[effect] == GameObjectAction.disturb)
        {
            // A trap: its spell; a button (Celebras's staff): used.
            if (object.template_.type == GameObjectType.trap)
                return disturbEncounterTrap(map_, object);
            if (object.template_.type != GameObjectType.button)
                return false;
            usedBySpell(object, map_, casterGuid);
        }
        else if (spell.miscValue[effect] == GameObjectAction.open && !object.doorOrButton)
        {
            if (object.template_.type != GameObjectType.goober)
                return false;
            usedBySpell(object, map_, casterGuid); // a cage, an egg: used as a player uses it
        }
        else if (spell.miscValue[effect] == GameObjectAction.despawn)
            map_.removeObject(object.guid);
        else
        {
            if (!object.applySpellState(map_, cast(GameObjectAction) spell.miscValue[effect]))
                return false;
            map_.wake(object.guid);
        }
        return true;
    }

    /**
     * `object` used by a spell of `casterGuid`'s (a creature's open or disturb): what a player's use does but what is
     * the player's own (quest credit, page, the goober's spell on its user): its script, its use scripts, and a
     * button's or a goober's own use with its event.
     */
    package void usedBySpell(GameObject object, Map map_, ulong casterGuid)
    {
        import dmangos.world.creatures.dbscripts : DbScriptType;

        if (objectScripts.gameObjectUsed(object, map_, casterGuid))
            return;
        scripting.startScript(DbScriptType.goTemplateUse, object.spawn.entry, map_, casterGuid, object.guid);
        scripting.startScript(DbScriptType.goUse, object.spawn.guid, map_, casterGuid, object.guid);
        if (object.template_.type == GameObjectType.button)
            object.useDoorOrButton(map_);
        else
        {
            object.activateGoober(map_);
            if (const event = object.template_.goober.event)
                scripting.scriptedEvent(event, map_, casterGuid, object.guid);
        }
        map_.wake(object.guid);
    }

    /// Cast a dungeon trap's spell at the trap. The egg creates a second proximity trap and each
    /// plague fissure casts its own short-range Eruption at its location on the floor.
    package(dmangos.world) bool disturbEncounterTrap(Map map_, GameObject object)
    {
        import dmangos.world.core.defines : UnitFlags;
        import dmangos.protocol.gameobject : gameObjectAnimation;
        import dmangos.world.objects.gameobject : GoLootState;
        import dmangos.world.spells.casting : duration;
        import dmangos.protocol.updatefields : UNIT_FIELD_FACTIONTEMPLATE, UNIT_FIELD_FLAGS;

        const proto = object.template_;
        if (proto.type != GameObjectType.trap || object.lootState != GoLootState.ready)
            return false;
        const spell = env.worldData.spells.spell(proto.trap.spell);
        if (spell is null)
            return false;
        if (spell.effect[0] == SpellEffect.summonObjectWild)
        {
            const ms = duration(*spell, env.clientData, proto.trap.level);
            if (context.summonWildGameObject(map_, cast(uint) spell.miscValue[0], object.position,
                    ms > 0 ? cast(uint)(ms / 1000) : 0) is null)
                return false;
        }
        else
        {
            enum worldTrigger = 15384;
            auto trigger = context.summonCreature(map_, worldTrigger, object.position, TempSpawnType.timed, 1000, 0);
            if (trigger is null || trigger.ai is null)
                return false;
            trigger.factionTemplate = env.clientData.factionTemplates.lookup(proto.faction);
            trigger.values.setFactionTemplate(proto.faction);
            // The invisible proxy is spawning an environmental hazard that can hit players and NPCs.
            trigger.values.removeFlags!UNIT_FIELD_FLAGS(UnitFlags.immuneToPlayer | UnitFlags.immuneToNpc);
            if (trigger.ai.castFor(spell.id, trigger.guid, Yes.triggered) != ActionResult.ok)
                return false;
        }
        if (proto.extraFlags & 1)
            map_.sendToObservers(object.guid, gameObjectAnimation(object.guid, 0));
        if (object.springTrapCharge(env.unixTime)) // the one re-arm rule (design audit A3)
            map_.gameObjectUsedUp(object);
        return true;
    }

    void gameObjectSpellArrived(ushort peer, const ref GameObjectSpell message)
    {
        import dmangos.protocol.updatefields : TypeId;

        if (!peer || !message.sequence || !env.canWrite())
            return;
        auto map_ = mapDir.existingMap(message.map, message.instance);
        const spell = env.worldData.spells.spell(message.spell);
        if (map_ is null || map_.id != message.map || spell is null)
            return;
        const shape = namedGameObjectRouting(spell, message.effect);
        if (shape == ImplicitTarget.none)
            return;
        if (message.reply)
        {
            if (message.sequence <= lastGameObjectSpellReply.get(peer, 0))
                return;
            lastGameObjectSpellReply[peer] = message.sequence;
            if (auto caster = map_.unit(message.caster))
                if (caster.kind == UnitKind.player && !caster.session.transferring)
                    caster.session.quests.rewardPlayerAndGroupAtCast(message.target, message.spell, peer);
            return;
        }
        if (message.sequence <= lastGameObjectSpell.get(peer, 0))
            return;
        lastGameObjectSpell[peer] = message.sequence;
        const high = highGuidOf(message.caster);
        const playerCast = high == HighGuid.player;
        if (!message.caster || (!playerCast && !isCreatureGuid(message.caster) && high != HighGuid.pet))
            return;
        // An idle object owner may have no interest in the caster's cell. The casting node
        // checked the cast before sending it. Any locally known authority must agree.
        if (map_.nodeOf(message.caster))
        {
            auto copy = map_.observedUnit(message.caster);
            if (copy.node != peer || !(playerCast ? copy.isPlayer : copy.isCreature)
                || (!copy.alive && !(message.triggered && !playerCast)))
                return;
        }
        else if (map_.unit(message.caster))
            return;
        auto object = map_.gameObjectAt(message.target);
        if (object is null || !env.clientData.isValidMapCoord(map_.id, message.x, message.y, message.z))
            return;
        const origin = Position(message.x, message.y, message.z);
        if (applyNamedGameObject(map_, spell, message.effect, shape, object, origin, message.caster)
            && playerCast && cluster.sendGameObjectSpell !is null)
        {
            auto reply = cast(GameObjectSpell) message;
            reply.reply = true;
            cluster.sendGameObjectSpell(peer, reply);
        }
    }

    /**
     * A siege effect of `spell` at `object`, a building within its reach of `origin` (the client's measure, by the
     * model's box): damage or repair by the effect's value, or the state its misc value names (whole at it); the
     * blow told to the player behind it (`SMSG_DESTRUCTIBLE_BUILDING_DAMAGE`: its combat log), the new look shown,
     * and the event a new state sets off run. False if it did not reach.
     */
    private bool hitBuildingBySpell(Map map_, const(SpellInfo)* spell, size_t effect, GameObject object, Position origin,
        ulong casterGuid)
    {
        import std.algorithm.comparison : min;
        import dmangos.protocol.gameobject : destructibleBuildingDamage;
        import dmangos.world.objects.buildings : BuildingState, hitBuilding, setBuildingState, withinModel;
        import dmangos.world.combat.unit : combatRelations;
        import dmangos.world.spells.casting : effectValue, radius;

        const reach = radius(*spell, effect, env.clientData);
        const box = env.clientData.gameObjectDisplays.lookup(object.template_.displayId);
        if (box !is null && !withinModel(*box, object.position, object.template_.size, origin, reach + 1))
            return false;
        bool changed;
        uint event;
        if (spell.effect[effect] == SpellEffect.gameObjectSetDestructionState)
            event = setBuildingState(object, cast(BuildingState) min(spell.miscValue[effect], BuildingState.max),
                env.clientData, setHealth: true);
        else
        {
            const amount = effectValue(*spell, effect, 0, 0.5f);
            if (amount <= 0)
                return false;
            const repair = spell.effect[effect] == SpellEffect.gameObjectRepair;
            event = hitBuilding(object, repair ? amount : -amount, env.clientData, changed);
            auto caster = map_.unit(casterGuid);
            const player = caster.kind == UnitKind.none ? 0 : combatRelations(caster, env.clientData).controller;
            auto who = player ? map_.unit(player) : UnitRef.init;
            if (who.kind == UnitKind.player && !who.node && who.session !is null)
            {
                who.session.deliver(destructibleBuildingDamage(object.guid, casterGuid, player,
                    repair ? -amount : amount, spell.id));
                static if (isWotlk)
                    chargeStruck(who.session, spell.id);
            }
        }
        map_.flushGameObject(object);
        if (event) // the battle's script, the event's database script
            scripting.scriptedEvent(event, map_, casterGuid, object.guid);
        return true;
    }

    package struct ReplicaSpellImpact
    {
        MonoTime due;
        AreaDamage hit;
        MonoTime retryUntil; // time allowed to resolve the target across a handoff
        ushort sentTo; // a completed channel can follow a replica to a different owner
        bool retired; // omitted from checkpoints before committing the impact
    }

    package enum replicaImpactGrace = 2.seconds;
    package ReplicaSpellImpact[] replicaSpellImpacts;

    /// Only a caster that completed its channel can authorize its terminal spell.
    package(dmangos.world) void completeNamedChannel(Map map_, UnitRef caster, ulong target, const(SpellInfo)* spell, ulong token)
    {
        import std.algorithm.comparison : max;
        import std.math : sqrt;

        const child = namedChannelCompletionSpell(spell);
        if (!token || !env.canWrite() || child is null)
            return;
        auto hit = AreaDamage(caster: caster.combatGuid, target: target, spell: spell.id,
            map: map_.id, instance: map_.instanceId, creatureCast: caster.creature !is null,
            namedCreature: true, channelled: true, channelUpdate: true,
            auraMs: AreaDamage.completedChannel, channelToken: token);
        const local = map_.creatureAt(target) !is null;
        Position at;
        int delay;
        if (child.casting.speed > 0 && map_.positionOf(target, at))
        {
            const from = caster.position;
            const yards = sqrt(at.distanceSq(from));
            delay = cast(int) (max(5.0f, yards) / child.casting.speed * 1000);
        }
        if (local && delay == 0)
            applyAreaDamage(0, map_, hit);
        else if (local || cluster.sendAreaDamage !is null)
        {
            const due = env.now() + delay.msecs;
            queueReplicaSpellImpact(ReplicaSpellImpact(due, hit, due + replicaImpactGrace));
        }
    }

    /// Move queued impacts with the caster. The deadlines use the shared node clock.
    package(dmangos.world) void writeReplicaImpacts(ulong caster, ref ByteWriter writer, bool departing = true)
    {
        import dmangos.serialization : serialize;

        const count = replicaImpactCount(caster);
        writer.put(count);
        if (!count)
            return;

        const now = env.now();
        const transferTime = fleet.transportNow();
        foreach (ref impact; replicaSpellImpacts)
        {
            if (impact.retired || impact.hit.caster != caster)
                continue;
            writer.put(transferTime + cast(uint)(impact.due - now).total!"msecs");
            const waiting = impact.retryUntil != MonoTime.init;
            writer.put(waiting);
            if (waiting)
                writer.put(transferTime + cast(uint)(impact.retryUntil - now).total!"msecs");
            writer.put(impact.sentTo);
            serialize(writer, impact.hit);
            if (departing)
                impact.retired = true;
        }
    }

    package(dmangos.world) uint replicaImpactCount(ulong caster) const
    {
        uint count;
        foreach (ref impact; replicaSpellImpacts)
            if (!impact.retired && impact.hit.caster == caster)
                ++count;
        return count;
    }

    package(dmangos.world) bool discardReplicaImpacts(ulong caster)
    {
        bool discarded;
        foreach (ref impact; replicaSpellImpacts)
            if (!impact.retired && impact.hit.caster == caster)
            {
                impact.retired = true;
                discarded = true;
            }
        return discarded;
    }

    /// Adopt impacts for the caster on the same map and instance from which they were launched.
    package(dmangos.world) void readReplicaImpacts(ulong caster, uint mapId, uint instance, ref ByteReader reader)
    {
        import std.algorithm.comparison : max;
        import dmangos.serialization : deserialize;

        const count = reader.read!uint;
        if (!count)
            return;
        const now = env.now();
        const arrived = fleet.transportNow();
        ReplicaSpellImpact[] restored;
        foreach (_; 0 .. count)
        {
            const deadline = reader.read!uint;
            const waiting = reader.read!bool;
            const expiresIn = waiting ? cast(int)(reader.read!uint - arrived) : 0;
            const sentTo = reader.read!ushort;
            auto hit = deserialize!AreaDamage(reader);
            if (hit.caster != caster || hit.reply || hit.benefits.length || hit.map != mapId || hit.instance != instance
                || (waiting && expiresIn <= 0))
                continue;
            const remaining = max(0, cast(int)(deadline - arrived));
            const due = now + remaining.msecs;
            restored ~= ReplicaSpellImpact(due, hit, waiting ? now + expiresIn.msecs : MonoTime.init, sentTo);
        }
        replicaSpellImpacts ~= restored;
    }

    /// Commit a cross-node effect now, or when its projectile reaches the target.
    package(dmangos.world) bool sendReplicaSpell(Map map_, ushort peer, const(SpellInfo)* spell, AreaDamage hit)
    {
        import std.math : isFinite, sqrt;
        import dmangos.world.spells.damage : namedCreatureShape;
        import dmangos.world.spells.ids : ImplicitTarget;

        if (cluster.sendAreaDamage is null || !env.canWrite())
            return false;
        if (hit.playerProjectile)
        {
            if (!sendReplicaSpellImpact(map_, peer, hit, projectile: true))
                queueReplicaSpellImpact(ReplicaSpellImpact(env.now(), hit, MonoTime.init, hit.redirectOwner));
            return true;
        }
        if (!hit.channelled && spell.casting.speed > 0)
            if (map_.nodeOf(hit.target))
            {
                auto copy = map_.findObject(hit.target);
                auto from = Position(hit.x, hit.y, hit.z), to = copy.position;
                if (hit.namedCreature && namedCreatureShape(*spell, hit.effect) == ImplicitTarget.enumUnitsScriptAoeAtDestLoc)
                {
                    auto caster = map_.unit(hit.caster);
                    if (!caster)
                        return false;
                    to = from;
                    from = caster.position;
                }
                const time = sqrt(to.distanceSq(from))
                    / spell.casting.speed * 1000;
                if (!isFinite(time) || time >= int.max)
                    return false;
                if (time >= 1)
                {
                    queueReplicaSpellImpact(ReplicaSpellImpact(env.now() + (cast(int) time).msecs, hit));
                    return true;
                }
            }
        return sendReplicaSpellImpact(map_, peer, hit);
    }

    package void queueReplicaSpellImpact(ReplicaSpellImpact impact)
    {
        replicaSpellImpacts ~= impact;
        if (auto caster = players.onlinePlayer(impact.hit.caster))
            caster.pets.checkpointSummons(Yes.immediate);
    }

    package bool sendReplicaSpellImpact(Map map_, ushort peer, AreaDamage hit, bool projectile = false)
    {
        import std.algorithm.comparison : max;

        if (cluster.sendAreaDamage is null)
            return false;
        if (hit.channelled)
            map_.holdCasterReplica(hit.caster, peer, cast(uint) max(0, hit.auraMs) + 5_000,
                (hit.creatureCast && !hit.channelUpdate) || hit.channelOperation == AreaDamage.ChannelUpdate.complete);
        else if (hit.namedCreature || projectile)
            map_.holdCasterReplica(hit.caster, peer, 5_000, projectile);
        if (!hit.sequence || !hit.channelled)
            hit.sequence = ids.nextGameplaySequence();
        return cluster.sendAreaDamage(peer, hit);
    }

    package(dmangos.world) void deliverReplicaSpells(MonoTime now)
    {
        import std.algorithm.mutation : SwapStrategy, remove;
        import dmangos.world.combat.unit : UnitKind;

        const queued = replicaSpellImpacts.length;
        if (!queued)
            return;
        foreach (i; 0 .. queued)
        {
            auto impact = replicaSpellImpacts[i];
            if (impact.retired || impact.due > now)
                continue;
            auto map_ = mapDir.existingMap(impact.hit.map, impact.hit.instance);
            auto caster = players.onlinePlayer(impact.hit.caster);
            bool retire()
            {
                replicaSpellImpacts[i].retired = true;
                if (caster is null || caster.pets.checkpointSummons(Yes.immediate))
                    return true;
                replicaSpellImpacts[i].retired = false;
                replicaSpellImpacts[i].due = now + 1.seconds;
                return false;
            }
            if (map_ is null || !map_.unit(impact.hit.caster) || !env.canWrite()
                || (impact.retryUntil != MonoTime.init && impact.retryUntil <= now))
            {
                retire();
                continue;
            }
            const completion = impact.hit.channelOperation == AreaDamage.ChannelUpdate.complete;
            if (const node = map_.nodeOf(impact.hit.target))
            {
                if (node != impact.sentTo)
                {
                    if (!retire())
                        continue;
                    if (sendReplicaSpellImpact(map_, node, impact.hit, !completion))
                    {
                        if (!completion)
                            continue;
                        impact.sentTo = node;
                    }
                    impact.retired = false;
                }
            }
            else
            {
                auto target = map_.unit(impact.hit.target);
                if (target && (target.kind != UnitKind.player || !target.session.transferring))
                {
                    if (retire())
                        applyAreaDamage(0, map_, impact.hit);
                    continue;
                }
                if (completion)
                    impact.sentTo = 0;
            }
            if (impact.retryUntil == MonoTime.init)
                impact.retryUntil = now + replicaImpactGrace;
            const retry = replicaSpellImpacts[i].retired;
            replicaSpellImpacts[i] = impact;
            if (retry && caster !is null)
                caster.pets.checkpointSummons(Yes.immediate);
        }
        replicaSpellImpacts = replicaSpellImpacts.remove!(impact => impact.retired, SwapStrategy.stable);
    }

    package ulong[ushort] lastCreatureSwing, lastCreatureSwingReply;

    package(dmangos.world) bool queueCreatureSwing(Creature attacker, UnitRef target, uint spell, int spellValue, float spellThreat,
        bool secondary, bool offHand = false)
    {
        import dmangos.world.combat : creatureTypeHumanoid;
        import dmangos.protocol.updatefields : OBJECT_FIELD_ENTRY, TypeId;

        if (!env.canWrite() || target.node == env.node)
            return false;
        uint targetType = creatureTypeHumanoid;
        if (target.isCreature)
        {
            const template_ = target.entry in env.worldData.creatureTemplates;
            if (template_ is null)
                return false;
            targetType = template_.creatureType;
        }
        const fighter = attacker.fighter;
        const damageVersus = targetType < fighter.damageVersus.length ? fighter.damageVersus[targetType] : 1;
        const critVersus = targetType < fighter.critVersus.length ? fighter.critVersus[targetType] : 0;
        const request = CreatureSwing(sequence: ids.nextGameplaySequence(), attacker: attacker.guid,
            target: target.combatGuid, controller: attacker.meleeController, map: target.map.id, instance: target.map.instanceId,
            destination: target.node,
            facing: fighter.position.orientation, running: fighter.runningAround, school: fighter.damageSchool[0],
            armorIgnored: fighter.armorIgnored, minDamage: fighter.damage[offHand][0],
            maxDamage: fighter.damage[offHand][1], damageFactor: fighter.damageDone[offHand] * damageVersus,
            crit: fighter.crit, critVersus: critVersus, hitBonus: fighter.hitBonus, spell: spell, spellValue: spellValue,
            spellThreat: spellThreat, secondary: secondary, offHand: offHand, dualWield: fighter.dualWield);
        return cluster.sendCreatureSwing(request.destination, request);
    }

    /// The target's node resolves the attack table, armor and absorbs against the unit it simulates now.
    void creatureSwingArrived(ushort peer, const ref CreatureSwing request)
    {
        import std.math : isFinite;
        import dmangos.world.combat : calculateMeleeDamage, creatureSwingInReach, HitInfo;
        import dmangos.protocol.combat : attackerStateUpdate;
        import dmangos.world.spells.damage : creatureWeaponSpellDamage, nextWeaponSwingEffect, weaponSpellMiss;
        import dmangos.world.core.defines : UnitFlags;
        import dmangos.world.combat.honor : HonorVictim;
        import dmangos.world.combat.relations : canAttackNow;
        import dmangos.world.spells.damage : creatureTargetInRange, weaponRolledAmount;
        import dmangos.world.combat.unit : Blow, combatRelations, dealDamage;
        import dmangos.protocol.updatefields : OBJECT_FIELD_ENTRY, TypeId;

        if (!peer || !request.sequence || !env.canWrite())
            return;
        if (request.reply)
            return creatureSwingReply(peer, request);
        if (request.destination != env.node || request.sequence <= lastCreatureSwing.get(peer, 0))
            return;
        lastCreatureSwing[peer] = request.sequence;
        if (request.retaliation.length)
            return;
        if (request.school >= 7 || !isFinite(request.facing) || !isFinite(request.minDamage)
            || !isFinite(request.maxDamage) || !isFinite(request.damageFactor) || !isFinite(request.crit)
            || !isFinite(request.critVersus) || !isFinite(request.hitBonus) || request.minDamage < 0
            || request.maxDamage < 0 || request.minDamage >= uint.max || request.maxDamage >= uint.max)
            return;
        auto map_ = mapDir.existingMap(request.map, request.instance);
        if (map_ is null || map_.id != request.map || map_.instanceId != request.instance)
            return;
        auto victim = map_.unit(request.target);
        if (!victim.alive || victim.untouchable || (victim.kind == UnitKind.player && victim.session.transferring)
            || (victim.kind == UnitKind.creature && victim.creature.ai is null))
            return;
        auto source = map_.observedUnit(request.attacker);
        if (!source.isCreature || source.node != peer)
            return;
        const relation = source.combatRelations(env.clientData);
        const controller = source.meleeController;
        enum disabled = UnitFlags.pacified | UnitFlags.stunned | UnitFlags.confused | UnitFlags.fleeing;
        if (request.controller != controller
            || (!controller && (relation.playerControlled
                || (victim.kind == UnitKind.creature && !victim.creature.meleeController)))
            || (controller && victim.kind == UnitKind.player && victim.session.dueling.duelingWith(controller))
            || (relation.unitFlags & disabled) || !canAttackNow(relation, victim.relating(), env.clientData))
            return;
        const template_ = source.entry in env.worldData.creatureTemplates;
        if (template_ is null)
            return;
        auto attacker = source.fighter;
        attacker.position.orientation = request.facing; // A facing change alone may not have sent movement yet.
        attacker.runningAround = request.running;
        auto defender = victim.fighter;
        if (!creatureSwingInReach(attacker, defender))
            return;
        const spell = request.spell ? env.worldData.spells.spell(request.spell) : null;
        const weaponEffect = spell is null ? -1 : nextWeaponSwingEffect(*spell);
        if (request.spell && (weaponEffect < 0 || !isFinite(request.spellThreat) || request.spellThreat < 0
            || !creatureTargetInRange(spell, attacker, defender, env.clientData)
            || !map_.inLineOfSight(attacker.position, defender.position)))
            return;
        attacker.worldBoss = template_.rank == 3;
        attacker.armorIgnored = request.armorIgnored;
        const hand = request.offHand && !request.spell ? AttackType.offHand : AttackType.mainHand; // a weapon cast: main
        attacker.damage[hand] = [request.minDamage, request.maxDamage];
        attacker.damageSchool[hand] = request.school;
        attacker.damageDone[hand] = request.damageFactor;
        attacker.crit = request.crit;
        if (defender.creatureType < attacker.critVersus.length)
            attacker.critVersus[defender.creatureType] = request.critVersus;
        attacker.hitBonus = request.hitBonus;
        attacker.dualWield = request.dualWield;

        auto hit = calculateMeleeDamage(attacker, defender, hand, map_.random);
        auto result = cast(CreatureSwing) request;
        result.reply = true;
        result.spellMiss = 0;
        Blow blow;
        SwingRetaliation[] retaliation;
        if (spell is null)
        {
            if ((hit.absorbed = victim.absorb(hit.school, hit.damage)) != 0)
                hit.hitInfo |= HitInfo.absorb;
            const packet = attackerStateUpdate(hit, victim.health);
            if (victim.kind == UnitKind.player)
                map_.sendToWatchers(victim.session, packet, Yes.includeSelf);
            else
                map_.sendToObservers(request.target, packet);
            blow = Blow.swing(hit);
            blow.retaliate = (uint damage, uint school, uint procSpell, float threatFactor) {
                retaliation ~= SwingRetaliation(damage, school, procSpell, threatFactor);
            };
        }
        else
        {
            result.spellMiss = cast(ubyte) weaponSpellMiss(hit);
            if (!result.spellMiss)
            {
                if (victim.kind == UnitKind.creature)
                    victim.creature.ai.spellHitBy(request.attacker, spell.id, 1u << spell.casting.school);
                victim.hostileSpellLanded();
                const current = victim.fighter;
                hit.damage = creatureWeaponSpellDamage(spell.effect[weaponEffect], hit.damage, request.spellValue,
                    attacker.level, current.armor);
                hit.damage = weaponRolledAmount(hit.damage, 0, current);
                hit.absorbed = victim.absorb(0, hit.damage);
                blow = Blow.spell();
                blow.threat = request.spellThreat;
            }
            else
                hit.damage = 0;
        }
        if (!result.spellMiss)
        {
            blow.remotePlayer = controller;
            blow.remotePlayerPvP = relation.hasFlag(UnitFlags.pvp);
            const honor = controller && victim.kind == UnitKind.player ? victim.session.honor.describeHonorVictim()
                : HonorVictim.init;
            if (controller)
            {
                if (dealRemoteDamage(source, victim, hit.damage, blow) && honor.guid)
                    reportRemotePlayerKill(controller, honor, map_);
            }
            else
                dealDamage(source, victim, hit.damage, blow);
        }
        remoteDaze(victim, attacker, defender, hand, request.attacker, spell is null && !controller ? hit.damage : 0);
        if (cluster.sendCreatureSwing !is null)
        {
            result.outcome = cast(ubyte) hit.outcome;
            result.damage = hit.damage;
            result.absorbed = hit.absorbed;
            result.killed = !victim.alive;
            result.targetPvP = victim.kind == UnitKind.player && victim.session.state !is null && victim.session.pvp.isPvP;
            result.retaliation = retaliation;
            cluster.sendCreatureSwing(peer, result);
        }
    }

    /// A creature's blow (of `damage`) from another node may daze the player it hit here, as one of this node's does
    /// (`dazeChance`, rolled on this map's dice; its Dazed the creature's, cast on its level, applied here).
    private void remoteDaze(UnitRef victim, const Fighter attacker, const Fighter defender, AttackType hand,
        ulong creature, uint damage)
    {
        import std.random : uniform;
        import dmangos.world.combat : dazeChance, spellDazed;
        import dmangos.world.spells.auras : makeAura;
        import dmangos.world.spells.casting : duration;

        if (!damage || !victim.alive || victim.kind != UnitKind.player)
            return;
        const chance = dazeChance(attacker, defender, hand);
        if (chance <= 0 || uniform(0.0f, 100.0f, victim.map.random) >= chance)
            return;
        const spell = env.worldData.spells.spell(spellDazed);
        if (spell is null || (defender.immune.any && defender.immune.toEffect(spell.effect[0],
                spell.casting.effectMechanic[0], spell.casting.applyAuraName[0])))
            return;
        int[3] amounts;
        foreach (i; 0 .. 3)
            amounts[i] = spell.basePoints[i] + (spell.casting.dieSides[i] > 0 ? 1 : 0);
        victim.hostileSpellLanded();
        victim.session.auras.add(makeAura(spell, creature, attacker.level,
            duration(*spell, env.clientData, attacker.level), No.positive, amounts));
    }

    package void creatureSwingReply(ushort peer, const ref CreatureSwing reply)
    {
        import std.math : isFinite;
        import dmangos.bytes : ByteWriter;
        import dmangos.world.combat : MeleeHitOutcome;
        import dmangos.world.objects : highGuidOf;
        import dmangos.world.spells.casting : SpellMissInfo, SpellTargets, TargetFlags, TargetResult;
        import dmangos.protocol.spell : nonMeleeDamageLog, spellGoPacket, spellMissLog;
        import dmangos.world.combat.unit : Blow;

        if (reply.destination != peer || reply.sequence <= lastCreatureSwingReply.get(peer, 0)
            || reply.outcome > MeleeHitOutcome.max)
            return;
        lastCreatureSwingReply[peer] = reply.sequence;
        auto map_ = mapDir.existingMap(reply.map, reply.instance);
        if (map_ is null || map_.id != reply.map || map_.instanceId != reply.instance)
            return;
        auto attacker = map_.creatureAt(reply.attacker);
        if (attacker is null || !attacker.alive || attacker.ai is null
            || attacker.meleeController != reply.controller || reply.sequence <= attacker.charmSequence)
            return;
        auto target = attacker.ai.combatTarget(reply.target);
        if (reply.targetPvP && reply.controller)
            if (auto owner = players.onlinePlayer(reply.controller))
                owner.pvp.attackedFlaggedPlayer();
        if (reply.spell)
        {
            const spell = env.worldData.spells.spell(reply.spell);
            if (spell is null || reply.spellMiss > SpellMissInfo.reflect)
                return;
            const miss = cast(SpellMissInfo) reply.spellMiss;
            const targets = SpellTargets(TargetFlags.unit, reply.target);
            if (!reply.secondary)
                map_.sendToObservers(reply.attacker, spellGoPacket(reply.attacker, reply.spell, [TargetResult(reply.target, miss)], targets));
            if (miss)
                map_.sendToObservers(reply.attacker, spellMissLog(reply.spell, reply.attacker, reply.target, miss));
            else
            {
                map_.sendToObservers(reply.attacker, nonMeleeDamageLog(reply.target, reply.attacker, reply.spell, reply.damage, 0, reply.absorbed,
                        0, No.periodic, 0, No.crit));
                if (target)
                    attacker.ai.remoteWeaponSpellFinished(spell, target, cast(MeleeHitOutcome) reply.outcome,
                        reply.damage, reply.killed);
            }
            return;
        }
        foreach (ref hit; reply.retaliation)
        {
            if (!hit.damage || hit.school >= 7 || !isFinite(hit.threatFactor) || hit.threatFactor < 0
                || (hit.spell && reply.outcome != MeleeHitOutcome.block))
                continue;
            if (hit.spell)
                map_.sendToObservers(reply.attacker, nonMeleeDamageLog(reply.attacker, reply.target, hit.spell, hit.damage, hit.school,
                        0, 0, No.periodic, 0, No.crit));
            else
                map_.sendToObservers(reply.attacker, damageShieldLog(reply.target, reply.attacker, hit.damage, hit.school));
            auto blow = Blow.spell(hit.spell ? hit.school : 0); // Thorns uses the same damage path as on one node.
            if (highGuidOf(reply.target) == HighGuid.player)
                blow.remotePlayer = reply.target;
            blow.threat = hit.threatFactor;
            if (dealRemoteDamage(map_.unitOf(attacker), hit.damage, blow))
                return;
        }
        if (target)
            attacker.ai.remoteSwingFinished(target, cast(MeleeHitOutcome) reply.outcome, reply.damage, reply.killed);
    }

    void areaDamageArrived(ushort peer, const ref AreaDamage message)
    {
        if (!peer || !message.sequence || !env.canWrite())
            return;
        if (message.reply)
            return areaDamageLanded(peer, message);
        if (message.benefits.length || message.sequence <= lastAreaDamage.get(peer, 0))
            return;
        lastAreaDamage[peer] = message.sequence;
        if (auto map_ = mapDir.existingMap(message.map, message.instance))
            if (map_.id == message.map)
                applyAreaDamage(peer, map_, message);
    }

    /// The caster and target as they were checked before the effect.
    private struct AreaSpellImpact
    {
        UnitRef caster, victim;
        Relating attacker;
        const(UpdateValues)* casterFields;
        const(SpellInfo)* spell;
        Position targetPosition;
        bool hostile;
    }

    /// Resolve a prepared hit using the target now owned here. Peer zero is a local projectile impact.
    package void applyAreaDamage(ushort peer, Map map_, const ref AreaDamage message)
    {
        import dmangos.world.combat.relations : canAttack;
        import dmangos.world.combat.unit : combatRelations;

        auto victim = map_.unit(message.target);
        if ((message.groundTick || message.playerProjectile) && !victim)
        {
            if (!message.redirectOwner)
                redirectAreaImpact(peer, map_, message);
            return;
        }
        if (!victim.alive || (victim.kind == UnitKind.player
            && (victim.session.transferring || victim.session.dueling.duelingWith(message.caster)))
            || (victim.kind == UnitKind.creature && (victim.creature.ai is null || victim.creature.ai.evading)))
            return;
        const p = victim.position;
        if ((!message.creatureCast || message.creatureArea || message.namedCreature) && !message.channelled
            && !message.playerProjectile
            && !(message.radius > 0
            && (p.x - message.x) ^^ 2 + (p.y - message.y) ^^ 2 + (p.z - message.z) ^^ 2 <= message.radius ^^ 2))
            return;
        UnitRef caster;
        if (peer)
        {
            caster = map_.observedUnit(message.caster);
            if (caster.node != peer || (!caster.isPlayer
                && !message.triggered && !message.creatureCast && !message.groundTick && !message.namedCreature))
                return;
        }
        else
        {
            caster = map_.unit(message.caster);
            if (!caster)
                return;
        }
        const attacker = caster.combatRelations(env.clientData);
        const casterFields = caster.seenFields;
        const hostile = canAttack(attacker, victim.relating(), env.clientData,
            context.groups.sameGroup(message.caster, message.target));
        const spell = env.worldData.spells.spell(message.spell);
        if (spell is null)
            return;
        if (message.namedCreature && (message.groundTick || message.creatureArea
            || message.previous))
            return;
        if ((message.channelToken != 0) != (message.namedCreature && message.channelled))
            return;
        if (message.playerProjectile && message.channelled)
            return;

        auto impact = AreaSpellImpact(caster, victim, attacker, casterFields, spell, p, hostile);
        if (message.channelled)
            return applyChannelImpact(peer, map_, message, impact);
        dispatchAreaImpact(peer, map_, message, impact);
    }

    /// Check the channel against the caster's current channel and apply its effect or update.
    private void applyChannelImpact(ushort peer, Map map_, const ref AreaDamage message, ref AreaSpellImpact impact)
    {
        import std.algorithm.searching : canFind;
        import std.math : isFinite, sqrt;
        import dmangos.protocol.updatefields : UNIT_CHANNEL_SPELL, UNIT_FIELD_CHANNEL_OBJECT;
        import dmangos.world.core.defines : UnitFlags;
        import dmangos.world.spells.casting : SpellMissInfo;
        import dmangos.world.spells.damage : isRemoteLeechChannel, isTargetedProcEffect;
        import dmangos.world.spells.scripttargets : namedCreatureRange;

        auto caster = impact.caster, victim = impact.victim;
        const attacker = impact.attacker;
        const casterFields = impact.casterFields;
        const spell = impact.spell;
        const p = impact.targetPosition;
        const hostile = impact.hostile;
        const named = message.namedCreature ? namedCreatureChannel(spell) : noEffect;
        const actorCanChannel = attacker.player ? !message.creatureCast : message.creatureCast && message.namedCreature;
        if (!actorCanChannel || message.triggered || message.creatureArea
            || (message.namedCreature ? named == noEffect : !isRemoteLeechChannel(*spell)))
            return;
        size_t targetEffect = noEffect;
        if (message.namedCreature)
        {
            if (victim.kind != UnitKind.creature || !context.spellScriptTargets(spell.id).canFind(victim.creature.spawn.entry))
                return replyCreatureCast(peer, message, SpellMissInfo.evade);
            targetEffect = namedCreatureEffectFor(spell, named, victim.creature.spawn.entry);
            if (targetEffect == noEffect)
                return replyCreatureCast(peer, message, SpellMissInfo.evade);
        }
        const operation = message.channelOperation;
        if (operation != AreaDamage.ChannelUpdate.none)
            return applyRemoteChannelUpdate(peer, message, operation, caster, victim, spell);
        const validEffect = message.namedCreature
            ? message.effect == targetEffect && message.radius == namedCreatureRange(*spell, env.clientData)
                && message.auraMs > 0
            : isTargetedProcEffect(*spell, message.effect);
        if (!validEffect || casterFields.get!UNIT_CHANNEL_SPELL != message.spell
            || casterFields.get!UNIT_FIELD_CHANNEL_OBJECT != message.target)
            return;
        const origin = caster.fighter;
        const at = origin.position;
        const distance = sqrt(p.distanceSq(at));
        if ((!message.namedCreature && !hostile) || !attacker.alive || victim.untouchable
            || !isFinite(message.radius) || message.radius <= 0
            || distance > message.radius + origin.combatReach + victim.fighter.combatReach
            || !map_.inLineOfSight(caster.position, victim.position))
            return replyCreatureCast(peer, message, SpellMissInfo.evade);
        const capture = spell.id == crystalPrison;
        if (capture && !hostile)
            return replyCreatureCast(peer, message, SpellMissInfo.evade);
        return remoteProcEffect(peer, message, spell, victim, !message.namedCreature || capture,
            attacker.hasFlag(UnitFlags.pvp));
    }

    /// Validate the spell's target and dispatch its effect.
    private void dispatchAreaImpact(ushort peer, Map map_, const ref AreaDamage message, ref AreaSpellImpact impact)
    {
        import std.math : isFinite;
        import dmangos.protocol.updatefields : TypeId;
        import dmangos.world.core.defines : UnitFlags;
        import dmangos.world.spells.casting : radius, SpellMissInfo;
        import dmangos.world.spells.damage : creatureAreaShape, creatureTargetInRange,
            isCreatureTargetEffect, isHostileAreaEffect, isHostileChainEffect, isTargetedProcEffect, spellJumpRadius;

        auto caster = impact.caster, victim = impact.victim;
        const attacker = impact.attacker;
        const casterFields = impact.casterFields;
        const spell = impact.spell;
        const hostile = impact.hostile;
        if (message.playerProjectile)
        {
            if (!attacker.player || spell.casting.speed <= 0 || message.previous || message.creatureCast
                || message.namedCreature || message.creatureArea || message.groundTick || !message.alwaysHits
                || !isTargetedProcEffect(*spell, message.effect))
                return;
            if (wrongSide(spell, message.effect, hostile))
                return;
            if (spell.effect[message.effect] != SpellEffect.schoolDamage)
                return remoteProcEffect(peer, message, spell, victim, hostile, attacker.hasFlag(UnitFlags.pvp));
        }
        else if (message.namedCreature)
            return applyNamedImpact(peer, map_, message, impact);
        else if (message.groundTick)
            return applyGroundImpact(peer, message, impact);
        else if (message.creatureArea)
        {
            if (casterFields.type != TypeId.unit || !hostile || !attacker.alive || victim.untouchable)
                return;
            const shape = creatureAreaShape(*spell, message.effect);
            if (shape == ImplicitTarget.none || message.radius != radius(*spell, message.effect, env.clientData)
                || !isFinite(message.facing))
                return;
            auto origin = caster.position;
            origin.orientation = message.facing;
            if (shape == ImplicitTarget.enemiesInCone && !imported!"dmangos.world.spells.scripttargets".inSpellCone(origin,
                    victim.position, imported!"dmangos.world.spells.scripttargets".spellCone(env.worldData, spell.id)))
                return;
            if (message.auraAbsent && victim.hasAuraOf(spell.id))
                return;
            if (spell.effect[message.effect] == SpellEffect.applyAura)
                return remoteProcEffect(peer, message, spell, victim, hostile, attacker.hasFlag(UnitFlags.pvp));
        }
        else if (message.creatureCast)
        {
            if (casterFields.type != TypeId.unit || message.triggered || message.previous
                || !isCreatureTargetEffect(*spell, message.effect))
                return;
            if (!hostile || !attacker.alive || victim.untouchable
                || (message.auraAbsent && victim.hasAuraOf(spell.id))
                || !creatureTargetInRange(spell, caster.fighter, victim.fighter, env.clientData)
                || !map_.inLineOfSight(caster.position, victim.position))
                return replyCreatureCast(peer, message, SpellMissInfo.evade);
            if (spell.effect[message.effect] == SpellEffect.applyAura)
                return remoteProcEffect(peer, message, spell, victim, hostile, casterPvP: false);
        }
        else if (message.triggered)
        {
            if (message.previous || !isTargetedProcEffect(*spell, message.effect))
                return;
            if (wrongSide(spell, message.effect, hostile))
                return;
            if (spell.effect[message.effect] != SpellEffect.schoolDamage)
                return remoteProcEffect(peer, message, spell, victim, hostile, attacker.hasFlag(UnitFlags.pvp));
        }
        else if (!hostile)
            return;
        else if (message.previous)
        {
            if (!isHostileChainEffect(*spell, message.effect) || message.radius != spellJumpRadius
                || message.previous == message.target || message.previous == message.caster)
                return;
        }
        else if (!isHostileAreaEffect(*spell, message.effect))
            return;

        applyDamageImpact(peer, message, impact);
    }

    /// Check the creature chosen by the script and apply the damage, aura or database effect.
    private void applyNamedImpact(ushort peer, Map map_, const ref AreaDamage message, ref AreaSpellImpact impact)
    {
        import std.algorithm.searching : canFind;
        import dmangos.protocol.updatefields : TypeId;
        import dmangos.world.core.defines : UnitFlags;
        import dmangos.world.spells.casting : SpellMissInfo;
        import dmangos.world.spells.damage : databaseSpellEffect, namedCreatureShape;
        import dmangos.world.spells.scripttargets : inSpellCone, namedCreatureCenter, spellCone, namedCreatureRadius;

        auto caster = impact.caster, victim = impact.victim;
        const attacker = impact.attacker;
        const casterFields = impact.casterFields;
        const spell = impact.spell;
        const p = impact.targetPosition;
        const hostile = impact.hostile;
        if (victim.kind != UnitKind.creature
            || message.effect != namedCreatureEffectFor(spell, namedCreatureRouting(spell), victim.creature.spawn.entry)
            || message.radius != namedCreatureRadius(*spell, message.effect, env.clientData)
            || !context.spellScriptTargets(spell.id).canFind(victim.creature.spawn.entry))
            return replyCreatureCast(peer, message, SpellMissInfo.evade);
        const shape = namedCreatureShape(*spell, message.effect);
        if (!attacker.alive && !(message.triggered && casterFields.type == TypeId.unit
            && shape != ImplicitTarget.unitScriptNearCaster))
            return replyCreatureCast(peer, message, SpellMissInfo.evade);
        if (shape == ImplicitTarget.enumUnitsScriptInCone60 && !inSpellCone(
            Position(message.x, message.y, message.z, message.facing), p, spellCone(env.worldData, spell.id)))
            return replyCreatureCast(peer, message, SpellMissInfo.evade);
        if (shape == ImplicitTarget.enumUnitsScriptAoeAtDestLoc)
        {
            if (!env.clientData.isValidMapCoord(map_.id, message.x, message.y, message.z, 0))
                return;
            if (spell.implicitTargetA[message.effect] == ImplicitTarget.database)
            {
                Position expected;
                if (!namedCreatureCenter(*spell, message.effect, env.clientData, map_.id, caster.position,
                    spell.id in env.worldData.spellTargets, null, expected) || message.x != expected.x || message.y != expected.y
                    || message.z != expected.z)
                    return;
            }
        }
        if (message.auraAbsent && victim.hasAuraOf(spell.id))
            return;
        const effect = spell.effect[message.effect];
        if (databaseSpellEffect(effect))
            return applyRemoteSpellScript(peer, message, spell, victim, hostile);
        if (effect != SpellEffect.schoolDamage)
            return remoteProcEffect(peer, message, spell, victim, hostile, attacker.hasFlag(UnitFlags.pvp));
        if (!hostile)
            return replyCreatureCast(peer, message, SpellMissInfo.evade);
        applyDamageImpact(peer, message, impact);
    }

    /// Refresh a ground aura or apply damage if this is the target's next tick.
    private void applyGroundImpact(ushort peer, const ref AreaDamage message, ref AreaSpellImpact impact)
    {
        import dmangos.world.combat.unit : Blow;
        import dmangos.world.spells.persistentareas : admitGroundDamage, damagingGroundEffect, refreshGroundAura;

        auto caster = impact.caster, victim = impact.victim;
        const attacker = impact.attacker;
        const spell = impact.spell;
        const hostile = impact.hostile;
        if (message.triggered || message.creatureCast || message.creatureArea || message.previous
            || !validGroundTick(spell, message) || !hostile || !attacker.alive || victim.untouchable)
            return;
        if (!damagingGroundEffect(*spell, message.effect))
        {
            const ticks = context.scripts.rule(spell.id).groundTicksOnTarget ? Yes.ticksOnTarget : No.ticksOnTarget;
            if (refreshGroundAura(victim, spell, message.effect, message.caster, message.casterLevel,
                message.auraMs, message.auraValues, ticks) && victim.kind == UnitKind.creature)
            {
                const blow = Blow.spell();
                dealRemoteDamage(caster, victim, 0, blow);
            }
            return;
        }
        if (!admitGroundDamage(victim, spell, message.caster, message.casterLevel, message.auraMs > 0 ? message.auraMs : 1))
            return;
        applyDamageImpact(peer, message, impact);
    }

    /// Roll the admitted damage, apply the defender's effects and send the result back.
    private void applyDamageImpact(ushort peer, const ref AreaDamage message, ref AreaSpellImpact impact)
    {
        import dmangos.world.combat.honor : HonorVictim;
        import dmangos.world.combat.unit : Blow;
        import dmangos.world.core.defines : UnitFlags;
        import dmangos.world.spells.casting : SpellMissInfo;
        import dmangos.world.spells.damage : PreparedSpellDamage, remoteTargetAuraEffects, rollPreparedSpellDamage,
            SpellDamageRoll, unblockedAuraEffects;
        import dmangos.world.spells.procs : ProcEx, ProcHit, spellProcFlags;

        auto caster = impact.caster, victim = impact.victim;
        const attacker = impact.attacker;
        const spell = impact.spell;
        auto result = cast(AreaDamage) message; // the request holds no benefits to share with the reply
        result.reply = true;
        const prepared = PreparedSpellDamage(caster: message.caster, casterLevel: message.casterLevel,
            effect: message.effect, amount: message.amount, hitBonus: message.hitBonus, critChance: message.critChance,
            frozenCritBonus: message.frozenCritBonus, critBonusFactor: message.critBonusFactor,
            critBonusFlat: message.critBonusFlat, resistanceModifier: message.resistanceModifier,
            alwaysHits: message.alwaysHits, groundTick: message.groundTick,
            fromCreature: message.creatureCast || message.creatureArea);
        auto roll = SpellDamageRoll(cast(SpellMissInfo) result.miss, result.damage, result.absorbed, result.resisted,
            result.critical);
        rollPreparedSpellDamage(prepared, spell, victim, roll);
        result.miss = roll.miss;
        result.damage = roll.damage;
        result.absorbed = roll.absorbed;
        result.resisted = roll.resisted;
        result.critical = roll.critical;
        if (!result.miss)
        {
            const honor = victim.kind == UnitKind.player ? victim.session.honor.describeHonorVictim() : HonorVictim.init;
            auto blow = message.groundTick ? Blow.periodic(spell.casting.school)
                : Blow.spell(spell.casting.school, result.critical, spell);
            if (peer)
                blow.remotePlayer = attacker.player ? message.caster : caster.meleeController;
            blow.remotePlayerPvP = attacker.hasFlag(UnitFlags.pvp);
            blow.threat = message.threatFactor;
            blow.threatIncludesCaster = true;
            result.killed = dealRemoteDamage(peer && attacker.player ? UnitRef.init : caster, victim, result.damage, blow);
            if (victim.kind == UnitKind.player)
            {
                result.targetPvP = victim.session.pvp.isPvP;
                if (result.killed)
                {
                    result.honorless = honor.honorless;
                    result.targetRace = honor.race;
                    result.targetLevel = honor.level;
                    result.targetRank = honor.rank;
                    result.targetVisualRank = honor.visualRank;
                    result.x = honor.position.x;
                    result.y = honor.position.y;
                    result.z = honor.position.z;
                }
            }
            else if (attacker.player && result.killed && !victim.creature.petOwner)
                result.targetLevel = victim.fields.level;
            if (!message.triggered && !message.suppressProcs && victim.alive && result.damage)
            {
                const hit = ProcHit(spell, result.critical ? ProcEx.criticalHit : ProcEx.normalHit, result.damage);
                const flags = message.groundTick
                    ? imported!"dmangos.world.spells.aurahandlers".ProcFlag.takeHarmfulPeriodic
                    : spellProcFlags(*spell, No.positive, Yes.victim);
                if (victim.kind == UnitKind.player)
                    victim.session.auras.procAuras(flags, caster, hit);
                else
                    victim.creature.ai.procAuras(flags, caster, hit);
                result.benefits = ClassRules.benefitsFromVictim(victim, message.caster, flags >> 1, hit);
            }
            if (message.namedCreature)
            {
                auto effects = cast(ubyte)(remoteTargetAuraEffects(*spell, message.effect)
                    & ~scripting.scriptTargetExclusions(spell.id, victim.creature.spawn.entry));
                if (effects && victim.alive)
                {
                    const immune = victim.fighter.immune;
                    effects = unblockedAuraEffects(*spell, effects, immune);
                    if (effects)
                        installRemoteAura(victim, message, spell, hostile: true, attacker.hasFlag(UnitFlags.pvp), message.auraMs,
                            effects);
                }
                namedCreatureHit(victim, message, spell);
            }
        }
        finishAreaDamage(peer, result);    }

    /// Whether effect `i` of `spell` is for the other side than its target's: harm at a friend, help at an enemy.
    private static bool wrongSide(const(SpellInfo)* spell, size_t i, bool hostile)
    {
        import dmangos.world.spells.ids : ImplicitTarget, SpellEffect;

        const effect = spell.effect[i];
        const shape = spell.implicitTargetA[i];
        return hostile ? effect == SpellEffect.heal || shape == ImplicitTarget.friend || shape == ImplicitTarget.unitRaid
            : shape == ImplicitTarget.enemy || effect == SpellEffect.schoolDamage;
    }

    package static bool validGroundTick(const(SpellInfo)* spell, const ref AreaDamage message)
    {
        import std.math : isFinite;
        import dmangos.world.spells.ids : SpellEffect;

        return spell !is null && message.effect < spell.effect.length
            && spell.effect[message.effect] == SpellEffect.persistentAreaAura && spell.casting.school < 7
            && message.radius > 0 && isFinite(message.radius) && isFinite(message.amount) && message.amount >= 0;
    }

    // The old owner declines without applying the impact. Only the source can issue a second request.
    package void redirectAreaImpact(ushort peer, Map map_, const ref AreaDamage message)
    {
        if (cluster.sendAreaDamage is null)
            return;
        ushort owner;
        if (const hint = remotePlayers.recentHandoff(message.target))
            owner = hint.node;
        else
            owner = map_.nodeOf(message.target);
        if (!owner || owner == env.node)
            return;
        auto redirect = cast(AreaDamage) message;
        redirect.reply = true;
        redirect.redirectOwner = owner;
        cluster.sendAreaDamage(peer, redirect);
    }

    package void retryGroundTick(ushort peer, const ref AreaDamage message)
    {
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.spells.persistentareas : admitGroundDamage, damagingGroundEffect, hitGroundTarget, refreshGroundAura, withinGroundArea;
        import dmangos.world.combat.unit : UnitKind;

        auto map_ = mapDir.existingMap(message.map, message.instance);
        const spell = env.worldData.spells.spell(message.spell);
        if (map_ is null || !validGroundTick(spell, message))
            return;
        auto unit = map_.unit(message.caster);
        if (!unit.alive)
            return;
        if (message.redirectOwner != env.node)
        {
            if (cluster.sendAreaDamage !is null && message.redirectOwner != peer)
            {
                auto retry = cast(AreaDamage) message;
                retry.reply = false;
                retry.redirectOwner = peer;
                retry.sequence = ids.nextGameplaySequence();
                cluster.sendAreaDamage(message.redirectOwner, retry);
            }
            return;
        }
        auto target = map_.unit(message.target);
        auto caster = unit.kind == UnitKind.player ? Caster.of(unit.session) : Caster.of(unit.creature, map_, context);
        if (!caster || !target.alive || target.untouchable
            || (target.kind == UnitKind.player && target.session.transferring)
            || (target.kind == UnitKind.creature && target.creature.ai is null)
            || !withinGroundArea(target.position, Position(message.x, message.y, message.z), message.radius)
            || !caster.hostileTo(target))
            return;
        if (damagingGroundEffect(*spell, message.effect))
        {
            if (admitGroundDamage(target, spell, caster.guid, caster.level, message.auraMs > 0 ? message.auraMs : 1))
                hitGroundTarget(caster, spell, target, message.groundAmount);
        }
        else
        {
            const ticks = context.scripts.rule(spell.id).groundTicksOnTarget ? Yes.ticksOnTarget : No.ticksOnTarget;
            refreshGroundAura(target, spell, message.effect, caster.guid, message.casterLevel,
                message.auraMs, message.auraValues, ticks);
        }
    }

    package void applyRemoteChannelUpdate(ushort peer, const ref AreaDamage message,
        AreaDamage.ChannelUpdate operation, UnitRef caster, UnitRef victim, const(SpellInfo)* spell)
    {
        import dmangos.world.spells.casting : SpellMissInfo;
        import dmangos.protocol.updatefields : UNIT_CHANNEL_SPELL, UNIT_FIELD_CHANNEL_OBJECT;

        final switch (operation)
        {
        case AreaDamage.ChannelUpdate.none, AreaDamage.ChannelUpdate.invalid:
            return;
        case AreaDamage.ChannelUpdate.complete:
            if (message.namedCreature && caster.alive)
                applyNamedChannelCompletion(caster, victim, spell, message.channelToken);
            return;
        case AreaDamage.ChannelUpdate.cancel:
            updateRemoteChannelAura(victim, message, cancel: true);
            return;
        case AreaDamage.ChannelUpdate.shorten:
            const fields = caster.seenFields;
            if (message.namedCreature && (fields.get!UNIT_CHANNEL_SPELL != message.spell
                || fields.get!UNIT_FIELD_CHANNEL_OBJECT != message.target))
                return;
            if (updateRemoteChannelAura(victim, message, cancel: false) && message.namedCreature)
                replyCreatureCast(peer, message, SpellMissInfo.none);
            return;
        }
    }

    package bool updateRemoteChannelAura(UnitRef victim, const ref AreaDamage message, bool cancel)
    {
        auto aura = victim.auraSet.find(message.spell, message.caster);
        if (aura is null || aura.detachedChannel || (message.namedCreature && aura.channelToken != message.channelToken))
            return false;
        if (cancel)
        {
            if (victim.kind == UnitKind.player)
                victim.session.auras.removeAura(aura);
            else
            {
                victim.creature.loseAura(aura);
                victim.map.flushCreature(victim.creature);
            }
        }
        else if (aura.duration > message.auraMs
            || (message.namedCreature && imported!"dmangos.world.spells.damage".permanentNamedCreatureVisual(message.spell)))
        {
            aura.duration = message.auraMs;
            if (victim.kind == UnitKind.player)
                victim.session.auras.sendDuration(aura);
        }
        return true;
    }

    package void applyNamedChannelCompletion(UnitRef caster, UnitRef victim, const(SpellInfo)* spell, ulong token)
    {
        import std.algorithm.searching : canFind;
        import dmangos.world.spells.damage : namedChannelTriggerEffect;
        import dmangos.world.spells.scripttargets : namedCreatureRange;

        const child = namedChannelCompletionSpell(spell);
        if (child is null || !context.spellScriptTargets(child.id, 0).canFind(victim.creature.spawn.entry))
            return;
        const from = caster.position, to = victim.position;
        const reach = namedCreatureRange(*spell, env.clientData) + caster.fighter.combatReach + victim.fighter.combatReach;
        if (!(from.distanceSq(to) <= reach ^^ 2)
            || !victim.map.inLineOfSight(from, to))
            return;
        if (!victim.creature.consumeChannelCompletion(spell.id, caster.combatGuid, token,
                namedChannelTriggerEffect(*spell), fleet.transportNow()))
            return;
        import dmangos.world.spells.damage : crystalPrisonCompletion, crystalPrisonConjure;

        auto creature = victim.creature;
        if (child.id == crystalPrisonCompletion && !creature.petOwner)
        {
            import dmangos.world.creatures.eventai : castTriggered;

            if (creature.ai.castSpell(env.spellInfo(crystalPrisonConjure), creature.guid, castTriggered))
            {
                creature.ai.scriptDespawn(0);
                victim.map.wake(creature.guid);
            }
        }
        else
            creature.ai.spellHitBy(caster.combatGuid, child.id, 1u << child.casting.school);
    }

    package void replyCreatureCast(ushort peer, const ref AreaDamage message,
        imported!"dmangos.world.spells.casting".SpellMissInfo miss)
    {
        if (!message.creatureCast && !message.namedCreature && !message.playerProjectile && !(message.channelled && miss))
            return;
        auto result = cast(AreaDamage) message;
        result.reply = true;
        result.miss = miss;
        finishAreaDamage(peer, result);
    }

    package void finishAreaDamage(ushort peer, AreaDamage result)
    {
        result.redirectOwner = 0;
        if (!peer)
            areaDamageLanded(0, result);
        else if (cluster.sendAreaDamage !is null)
            cluster.sendAreaDamage(peer, result);
    }

    /// Apply damage only at the target's authority. A lethal creature hit settles its tap once here.
    package bool dealRemoteDamage(UnitRef victim, uint damage, const ref imported!"dmangos.world.combat.unit".Blow blow)
    {
        return dealRemoteDamage(UnitRef.init, victim, damage, blow);
    }

    package bool dealRemoteDamage(UnitRef attacker, UnitRef victim, uint damage,
        const ref imported!"dmangos.world.combat.unit".Blow blow)
    {
        import dmangos.world.creatures.dbscripts : DbScriptType;
        import dmangos.world.combat.unit : dealDamage;

        if (!victim.alive)
            return false;
        auto creature = victim.creature;
        if (blow.remotePlayer && damage && creature !is null && !creature.petOwner && !creature.lootRecipient)
        {
            auto group = context.groups.of(blow.remotePlayer);
            creature.setLootRecipient(blow.remotePlayer, group is null ? 0 : group.id);
        }
        dealDamage(attacker, victim, damage, blow);
        if (victim.alive)
            return false;
        if (blow.remotePlayer && creature !is null && !creature.petOwner)
        {
            rewardCreatureKillFor(context, victim.map, creature, creature.lootRecipient);
            scripting.startScript(DbScriptType.creatureDeath, creature.template_.entry, victim.map, creature.guid,
                blow.remotePlayer);
        }
        return true;
    }

    /// A damage aura keeps the player who applied it as its source after their handoff.
    package(dmangos.world) void dealRemotePeriodicDamage(UnitRef victim, Aura aura, uint damage,
        size_t effect = 0, uint drained = 0)
    {
        import dmangos.world.core.defines : UnitFlags;
        import dmangos.world.combat.honor : HonorVictim;
        import dmangos.world.spells.aurahandlers : ProcFlag;
        import dmangos.world.spells.procs : ProcEx, ProcHit;
        import dmangos.world.combat.unit : Blow;
        import dmangos.protocol.updatefields : TypeId, UNIT_FIELD_FLAGS;

        if (!victim.alive || !env.canWrite())
            return;
        auto blow = Blow.periodic(aura.spell.casting.school);
        blow.remotePlayer = aura.caster;
        blow.remotePlayerPvP = aura.periodicCasterPvP;
        blow.threat = aura.periodicThreat;
        auto source = victim.map.observedUnit(aura.caster);
        if (source.isPlayer)
            blow.remotePlayerPvP = source.seenFields.hasAnyFlag!UNIT_FIELD_FLAGS(UnitFlags.pvp);
        const honor = victim.kind == UnitKind.player ? victim.session.honor.describeHonorVictim() : HonorVictim.init;
        const health = victim.health;
        const killed = dealRemoteDamage(victim, damage, blow);
        const loss = health > victim.health ? health - victim.health : 0;
        if (drained > loss)
            drained = loss;
        RemoteSpellBenefit[] benefits;
        if (!killed && damage)
        {
            const hit = ProcHit(aura.spell, ProcEx.normalHit, damage);
            if (source.isPlayer)
            {
                if (victim.kind == UnitKind.player)
                    victim.session.auras.procAuras(ProcFlag.takeHarmfulPeriodic, source, hit);
                else if (victim.creature.ai !is null)
                    victim.creature.ai.procAuras(ProcFlag.takeHarmfulPeriodic, source, hit);
            }
            benefits = ClassRules.benefitsFromVictim(victim, aura.caster, ProcFlag.dealHarmfulPeriodic, hit);
        }
        reportPeriodicResult(victim, aura, effect, damage, drained, benefits);
        if (!killed || victim.kind != UnitKind.player)
            return;
        reportRemotePlayerKill(aura.caster, honor, victim.map);
    }

    package void reportRemotePlayerKill(ulong attacker, const ref imported!"dmangos.world.combat.honor".HonorVictim honor, Map map_)
    {
        const share = KillShare(target: attacker, victim: honor.guid, level: honor.level,
            map: map_.id, instance: map_.instanceId, x: honor.position.x, y: honor.position.y,
            z: honor.position.z, race: honor.race, rank: honor.rank, visualRank: honor.visualRank,
            honorless: honor.honorless);
        if (players.onlinePlayer(attacker) !is null)
            context.killShareArrived(share);
        else if (cluster.killShareElsewhere !is null)
            if (const owner = context.remoteKillRecipient(attacker, map_).node)
                cluster.killShareElsewhere(owner, share);
    }

    package ulong[ushort] lastPeriodicResult;

    package void reportPeriodicResult(UnitRef victim, Aura aura, size_t effect,
        uint damage, uint drained, RemoteSpellBenefit[] benefits = null)
    {
        if ((!damage && !drained) || !env.canWrite())
            return;
        const message = PeriodicResult(sequence: ids.nextGameplaySequence(), caster: aura.caster,
            target: victim.combatGuid, map: victim.map.id, instance: victim.map.instanceId, spell: aura.spell.id,
            effect: cast(ubyte) effect, damage: damage, drained: drained, targetAlive: victim.alive,
            detached: aura.detachedChannel, benefits: benefits);
        if (players.onlinePlayer(aura.caster) !is null)
            return applyPeriodicResult(message);
        if (cluster.sendPeriodicResult !is null)
            if (const owner = context.remoteKillRecipient(aura.caster, victim.map).node)
                cluster.sendPeriodicResult(owner, message);
    }

    void periodicResultArrived(ushort peer, const ref PeriodicResult message)
    {
        if (!peer || !message.sequence || !env.canWrite() || message.sequence <= lastPeriodicResult.get(peer, 0))
            return;
        lastPeriodicResult[peer] = message.sequence;
        if (players.onlinePlayer(message.caster) !is null)
            return applyPeriodicResult(message);
        if (!message.forwarded && cluster.sendPeriodicResult !is null)
            if (const hint = remotePlayers.recentHandoff(message.caster))
            {
                auto onward = cast(PeriodicResult) message;
                onward.sequence = ids.nextGameplaySequence();
                onward.forwarded = true;
                cluster.sendPeriodicResult(hint.node, onward);
            }
    }

    package void applyPeriodicResult(const ref PeriodicResult message)
    {
        import dmangos.world.spells.auras : AuraType;
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.core.defines : Power;
        import dmangos.world.spells.damage : changeUnitPower, effectMultiplier, SpellHeal, spellHeal;
        import dmangos.world.spells.modifiers : SpellModOp;
        import dmangos.protocol.updatefields : UNIT_FIELD_MAXPOWER1;

        auto source = players.onlinePlayer(message.caster);
        const spell = env.worldData.spells.spell(message.spell);
        if (source is null || source.state is null || !source.state.alive || spell is null
            || message.effect >= spell.effect.length || message.target == message.caster)
            return;
        if (spell.isChannelled && !message.detached
            && source.spells.channel.targetOf(spell) != message.target)
            return;
        foreach (ref benefit; message.benefits)
            source.classRules.applySpellBenefit(benefit);
        auto caster = Caster.of(source);
        const i = message.effect;
        switch (spell.casting.applyAuraName[i])
        {
        case AuraType.periodicLeech:
            // Only a caster still on the drained target's map takes the life (as a local drain's does).
            if (auto drainedOn = mapDir.existingMap(message.map, message.instance))
                if (drainedOn is source.currentMap)
                {
                    const factor = spell.casting.multipleValue[i] > 0 ? spell.casting.multipleValue[i] : 1.0f;
                    spellHeal(caster, spell, caster.unit, cast(int)(message.drained
                        * caster.spellMod(SpellModOp.multipleValue, spell, factor)), SpellHeal(true));
                }
            goto case AuraType.periodicDamage;
        case AuraType.periodicDamage:
            auto map_ = mapDir.existingMap(message.map, message.instance);
            if (message.targetAlive && map_ !is null && map_ is source.currentMap)
            {
                auto target = map_.anyUnit(message.target);
                caster.damageDealt(spell, target, No.crit, message.damage, Yes.periodic);
            }
            break;
        case AuraType.periodicManaLeech:
            // Like the life drain above: only a caster still on the drained target's map takes the power.
            auto drainedFrom = mapDir.existingMap(message.map, message.instance);
            if (drainedFrom !is null && drainedFrom is source.currentMap
                && spell.miscValue[i] >= 0 && spell.miscValue[i] <= Power.happiness)
            {
                const power = cast(Power) spell.miscValue[i];
                if (caster.fields.maxPower(power))
                {
                    const gain = cast(int)(message.drained * effectMultiplier(caster, spell, i));
                    if (gain > 0)
                    {
                        changeUnitPower(caster, caster.unit, power, gain);
                        caster.flush();
                    }
                }
            }
            break;
        default:
            break;
        }
    }


    package static void namedCreatureHit(UnitRef victim, const ref AreaDamage message, const(SpellInfo)* spell)
    {
        if (victim.creature.alive)
            victim.creature.ai.spellHitBy(message.caster, spell.id, 1u << spell.casting.school);
    }

    package void areaDamageLanded(ushort peer, const ref AreaDamage message)
    {
        import dmangos.world.spells.aurahandlers : ProcFlag;
        import dmangos.world.character.experience : grayLevel;
        import dmangos.world.combat.honor : HonorVictim;
        import dmangos.world.spells.procs : ProcEx, ProcHit, spellProcFlags;
        import dmangos.world.spells.casting : SpellMissInfo;
        import dmangos.protocol.spell : healLog, nonMeleeDamageLog, spellMissLog;
        import dmangos.world.spells.ids : SpellEffect;
        import dmangos.world.spells.damage : databaseSpellEffect;
        import dmangos.world.combat.unit : UnitRef;

        if (peer)
        {
            if (message.sequence <= lastAreaDamageReply.get(peer, 0))
                return;
            lastAreaDamageReply[peer] = message.sequence;
        }
        if (message.groundTick && message.redirectOwner)
            return retryGroundTick(peer, message);
        if (message.playerProjectile && message.redirectOwner)
        {
            if (auto map_ = mapDir.existingMap(message.map, message.instance))
                if (map_.unit(message.caster) && message.redirectOwner != peer)
                {
                    auto retry = cast(AreaDamage) message;
                    retry.reply = false;
                    retry.redirectOwner = peer;
                    if (message.redirectOwner == env.node)
                        applyAreaDamage(0, map_, retry);
                    else if (const spell = env.worldData.spells.spell(message.spell))
                        sendReplicaSpell(map_, message.redirectOwner, spell, retry);
                }
            return;
        }
        if ((message.triggered || message.creatureCast || message.groundTick || message.namedCreature)
            && !isPlayerGuid(message.caster))
            return creatureProcLanded(peer, message);
        auto caster = players.onlinePlayer(message.caster);
        if (caster is null || caster.state is null || caster.transferring
            || caster.currentMap.id != message.map || caster.currentMap.instanceId != message.instance)
            return;
        const spell = env.worldData.spells.spell(message.spell);
        if (spell is null || message.miss > SpellMissInfo.reflect)
            return;
        auto map_ = caster.currentMap;
        if (message.channelled)
        {
            if (message.namedCreature && !caster.spells.channel.namedActiveAt(spell, message.target, message.channelToken))
                return;
            if (message.miss && caster.spells.channel.activeAt(spell, message.target))
            {
                map_.sendToWatchers(caster, spellMissLog(message.spell, message.caster, message.target, cast(SpellMissInfo) message.miss), Yes.includeSelf);
                caster.spells.channel.end(Yes.cancelled);
            }
            else if (message.namedCreature && !message.miss)
                caster.spells.channel.remoteAccepted(spell, message.target, peer);
            return;
        }
        if (message.namedCreature && !message.miss && message.effect < spell.effect.length)
        {
            caster.quests.rewardPlayerAndGroupAtCast(message.target, spell.id, peer);
            if (spell.effect[message.effect] == SpellEffect.applyAura || databaseSpellEffect(spell.effect[message.effect]))
                return;
        }
        if (!message.miss && (message.triggered || message.namedCreature || message.playerProjectile)
            && message.effect < spell.effect.length
            && spell.effect[message.effect] == SpellEffect.heal)
            return map_.sendToWatchers(caster, healLog(message.target, message.caster, message.spell, message.damage, message.critical), Yes.includeSelf);
        if (message.miss)
            return map_.sendToWatchers(caster, spellMissLog(message.spell, message.caster, message.target, cast(SpellMissInfo) message.miss), Yes.includeSelf);
        if (message.playerProjectile && message.effect < spell.effect.length
            && spell.effect[message.effect] == SpellEffect.applyAura)
            return;
        if (caster.state.alive)
        {
            caster.melee.enterCombatFor(Melee.combatLinger);
            if (message.targetPvP)
                caster.pvp.attackedFlaggedPlayer();
            if (peer && message.damage && !message.groundTick)
                caster.durability.wearOnHit();
        }
        if (peer && message.killed && isPlayerGuid(message.target))
            caster.honor.playerKilledByMe(HonorVictim(message.target, message.targetLevel, message.targetRace,
                message.targetRank, message.targetVisualRank, message.honorless, Position(message.x, message.y, message.z)));
        else if (peer && !message.triggered && !message.suppressProcs && message.killed
            && message.targetLevel > grayLevel(caster.state.level))
            caster.auras.procAuras(ProcFlag.kill, UnitRef.init);
        map_.sendToWatchers(caster, nonMeleeDamageLog(message.target, message.caster, message.spell, message.damage, spell.casting.school,
                message.absorbed, message.resisted, No.periodic, 0, message.critical ? Yes.crit : No.crit), Yes.includeSelf);
        if (message.groundTick)
        {
            foreach (ref benefit; message.benefits)
                caster.classRules.applySpellBenefit(benefit);
            if (!message.killed)
                if (auto target = map_.observedUnit(message.target))
                    if (target.node == peer)
                    {
                        caster.auras.procAuras(ProcFlag.dealHarmfulPeriodic, target,
                            ProcHit(spell, ProcEx.normalHit, message.damage, 0, message.damage != 0));
                        caster.classRules.areaTick(spell, target);
                    }
            return;
        }
        if (!message.triggered && !message.suppressProcs && !message.killed)
            if (auto other = spellImpactTarget(map_, peer, message.target))
            {
                caster.auras.procAuras(spellProcFlags(*spell, No.positive, No.victim), other,
                    ProcHit(spell, message.critical ? ProcEx.criticalHit : ProcEx.normalHit, message.damage,
                        0, message.damage != 0));
                foreach (ref benefit; message.benefits)
                    caster.classRules.applySpellBenefit(benefit);
                caster.classRules.targetTriggers(spell, [message.target], other);
            }
    }

    package static UnitRef spellImpactTarget(Map map_, ushort peer, ulong guid)
    {

        if (!peer)
            return map_.unit(guid);
        auto other = map_.observedUnit(guid);
        return other.node == peer ? other : UnitRef.init;
    }

    package void creatureProcLanded(ushort peer, const ref AreaDamage message)
    {
        import dmangos.world.spells.casting : SpellMissInfo, SpellTargets, TargetFlags, TargetResult;
        import dmangos.protocol.spell : healLog, nonMeleeDamageLog, spellGoPacket, spellMissLog;
        import dmangos.world.spells.ids : SpellEffect;

        auto map_ = mapDir.existingMap(message.map, message.instance);
        if (map_ is null || map_.id != message.map)
            return;
        auto caster = map_.creatureAt(message.caster);
        if (message.channelled)
        {
            if (message.miss && caster !is null && caster.ai !is null)
                caster.ai.namedCreatureChannelRejected(message.channelToken);
            return;
        }
        auto target = spellImpactTarget(map_, peer, message.target);
        const spell = env.worldData.spells.spell(message.spell);
        if (caster is null || !target || spell is null || message.effect >= spell.effect.length
            || message.miss > SpellMissInfo.reflect)
            return;
        if (message.creatureCast && !message.creatureArea && !message.namedCreature)
        {
            const targets = SpellTargets(TargetFlags.unit, message.target);
            map_.sendToObservers(message.caster, spellGoPacket(message.caster, message.spell,
                [TargetResult(message.target, cast(SpellMissInfo) message.miss)], targets));
        }
        if (message.namedCreature && !message.miss && caster.ai !is null)
            caster.ai.remoteNamedSpellHit(message.target, spell);
        if (message.miss)
            map_.sendToObservers(message.caster, spellMissLog(message.spell, message.caster, message.target, cast(SpellMissInfo) message.miss));
        else if (spell.effect[message.effect] == SpellEffect.heal)
            map_.sendToObservers(message.caster, healLog(message.target, message.caster, message.spell, message.damage, message.critical));
        else if (spell.effect[message.effect] == SpellEffect.schoolDamage || message.groundTick)
        {
            map_.sendToObservers(message.caster, nonMeleeDamageLog(message.target,
                message.caster, message.spell, message.damage, spell.casting.school, message.absorbed,
                message.resisted, No.periodic, 0, message.critical ? Yes.crit : No.crit));
            if ((message.creatureCast || message.groundTick) && caster.alive && caster.ai !is null)
                caster.ai.remoteSpellDamageDealt(spell, target, message.critical, message.damage,
                    message.killed, periodic: message.groundTick);
        }
    }

    private ulong[ushort] lastPartyHeal, lastPartyHealReply;

    package(dmangos.world) bool sameAuraSubgroup(ulong controller, ulong recipient, uint groupId, bool wholeRaid = false)
    {
        auto group = context.groups.of(recipient);
        return group !is null && group.id == groupId && group.isMember(controller)
            && (wholeRaid || group.subGroupOf(controller) == group.subGroupOf(recipient));
    }

    void partyAreaAuraArrived(ushort peer, const ref PartyAreaAura renewal)
    {
        import dmangos.protocol.updatefields : TypeId, UNIT_FIELD_HEALTH, UNIT_FIELD_SUMMONEDBY;

        const spell = env.worldData.spells.spell(renewal.spell);
        if (!peer || !env.canWrite() || spell is null
                || !sameAuraSubgroup(renewal.controller, renewal.target, renewal.group,
                    raidAreaAura(spell)))
            return;
        auto member = players.onlinePlayer(renewal.target);
        if (member is null || member.state is null || !member.state.alive || member.transferring)
            return;
        auto map_ = member.currentMap;
        if (map_.id != renewal.map || map_.instanceId != renewal.instance)
            return;
        auto source = map_.observedUnit(renewal.source);
        if (!source || source.node != peer || !source.alive)
            return;
        if (renewal.controller == renewal.source ? !source.isPlayer
            : !source.isCreature || source.seenFields.get!UNIT_FIELD_SUMMONEDBY != renewal.controller)
            return;
        member.auras.renewPartyAreaAura(spell, renewal);
    }



    void mindVisionTargetArrived(ushort peer, const ref MindVisionTarget message)
    {
        import dmangos.world.cluster.replication : encodePlayerState;
        import dmangos.world.spells.ids : AuraType;

        if (!peer || !message.sequence || !message.caster || !message.target || !env.canWrite())
            return;
        if (message.reply)
        {
            if (auto caster = players.onlinePlayer(message.caster))
                caster.spells.mindVisionTargetFound(peer, message);
            return;
        }
        if (message.state.length || cluster.sendMindVisionTarget is null)
            return;
        auto reply = MindVisionTarget(message.caster, message.target, message.sequence, message.map, message.instance, true);
        if (auto target = players.onlinePlayer(message.target))
            if (target.state !is null && !target.transferring && target.state.alive && !target.state.gmInvisible
                && !target.state.auras.has(AuraType.modStealth) && !target.state.auras.has(AuraType.modInvisibility)
                && target.currentMap.id == message.map && target.currentMap.instanceId == message.instance)
                reply.state = encodePlayerState(target.state, 0).dup;
        cluster.sendMindVisionTarget(peer, reply);
    }

    void totemWeaponEnchantArrived(ushort peer, const ref TotemWeaponEnchant pulse)
    {
        import dmangos.world.spells.casting : radius;
        import dmangos.world.spells.ids : AuraType;
        import dmangos.protocol.updatefields : OBJECT_FIELD_ENTRY, TypeId, UNIT_FIELD_HEALTH, UNIT_FIELD_SUMMONEDBY;

        if (!peer || !env.canWrite() || pulse.auraEffect >= 3 || pulse.weaponEffect >= 3
            || !sameAuraSubgroup(pulse.controller, pulse.target, pulse.group))
            return;
        auto member = players.onlinePlayer(pulse.target);
        if (member is null || member.state is null || !member.state.alive || member.transferring
            || member.dueling.duelingWith(pulse.controller))
            return;
        auto map_ = member.currentMap;
        if (map_.id != pulse.map || map_.instanceId != pulse.instance)
            return;
        auto totem = map_.observedUnit(pulse.totem);
        if (!totem.isCreature || totem.node != peer || !totem.alive || totem.seenFields.get!UNIT_FIELD_SUMMONEDBY != pulse.controller)
            return;
        const totemSpells = totem.entry in env.worldData.pets.controlSpells;
        if (totemSpells is null || (*totemSpells)[0] != pulse.aura)
            return;
        const aura = env.spellInfo(pulse.aura);
        if (aura is null || aura.casting.applyAuraName[pulse.auraEffect] != AuraType.periodicTriggerSpell)
            return;
        const spell = env.spellInfo(aura.triggerSpell[pulse.auraEffect]);
        if (spell is null || spell.effect[pulse.weaponEffect] != SpellEffect.enchantHeldItem)
            return;
        const duration = cast(int) (pulse.expires - fleet.transportNow());
        if (duration <= 0 || duration > aura.casting.amplitude[pulse.auraEffect] * 2)
            return;
        const reach = radius(*spell, pulse.weaponEffect, env.clientData);
        const at = totem.position, where = member.state.position;
        if (at.distanceSq(where) <= reach * reach)
            member.enchanting.enchantWeaponFromTotem(spell.miscValue[pulse.weaponEffect], duration);
    }

    void partyHealArrived(ushort peer, const ref PartyHeal message)
    {
        import dmangos.world.combat.unit : combatRelations;
        import std.algorithm.comparison : max;
        import dmangos.world.spells.damage : applyHealAmount, isChainHealEffect, isPartyHealEffect, spellJumpRadius,
            withinPartyHealRadius;
        import dmangos.world.spells.ids : SpellEffect;
        import dmangos.world.combat.unit : UnitRef;
        import dmangos.protocol.updatefields : TypeId;

        if (!peer || !message.sequence || !env.canWrite())
            return;
        if (message.landed)
            return partyHealLanded(peer, message);
        if (message.sequence <= lastPartyHeal.get(peer, 0))
            return;
        // Record refused deliveries too: a recipient moving or rejoining cannot revive an old heal.
        lastPartyHeal[peer] = message.sequence;
        auto target = players.onlinePlayer(message.target);
        if (target is null || target.state is null || !target.state.alive || target.transferring
            || target.currentMap.id != message.map || target.currentMap.instanceId != message.instance
            || !withinPartyHealRadius(message, target.state.position))
            return;
        auto group = context.groups.of(message.caster);
        if (group is null || group.id != message.group || !group.isMember(message.target)
            || message.caster == message.target)
            return;
        const spell = env.worldData.spells.spell(message.spell);
        if (spell is null || !message.amount)
            return;
        if (message.previous)
        {
            if (!isChainHealEffect(*spell, message.effect) || message.radius != spellJumpRadius
                || message.previous == message.target || !group.isMember(message.previous)
                || target.dueling.duelingWith(message.caster))
                return;
        }
        else if (!isPartyHealEffect(*spell, message.effect)
            || group.subGroupOf(message.caster) != group.subGroupOf(message.target))
            return;
        const immune = target.unit.fighter.immune;
        if (!spell.ignoresImmunities && immune.any && immune.toEffect(SpellEffect.heal,
            spell.casting.effectMechanic[message.effect], spell.casting.applyAuraName[message.effect]))
            return;
        PartyHeal result = message;
        uint restored;
        result.amount = applyHealAmount(spell, target.unit, message.amount, restored);
        target.flushPlayerChanges();
        if (auto healer = target.currentMap.observedUnit(message.caster))
            if (healer.node == peer && healer.isPlayer)
            {
                const helper = healer.combatRelations(env.clientData);
                const threat = cast(uint) max(0, restored * message.threatFactor + message.threatFlat);
                result.causedThreat = assistThreat(target.currentMap, target.melee.threateners,
                    healer, threat, *spell, &helper);
            }
        result.landed = true;
        result.pvp = target.pvp.isPvP;
        result.contested = target.pvp.isPvPContested;
        result.inPvPCombat = target.pvp.inPvPCombat;
        if (cluster.sendPartyHeal !is null)
            cluster.sendPartyHeal(peer, result);
    }

    private void partyHealLanded(ushort peer, const ref PartyHeal message)
    {
        import dmangos.world.spells.procs : ProcEx, ProcHit, spellProcFlags;
        import dmangos.protocol.spell : healLog;
        import dmangos.world.combat.unit : UnitRef;

        if (message.sequence <= lastPartyHealReply.get(peer, 0))
            return;
        lastPartyHealReply[peer] = message.sequence;
        auto caster = players.onlinePlayer(message.caster);
        if (caster is null || caster.state is null || caster.transferring
            || caster.currentMap.id != message.map || caster.currentMap.instanceId != message.instance)
            return;
        caster.pvp.pvpAssisted(message.pvp, message.contested, message.inPvPCombat);
        if (message.causedThreat && caster.state.alive)
            caster.melee.enterCombatFor(Melee.combatLinger);
        caster.flushPlayerChanges();
        caster.currentMap.sendToWatchers(caster, healLog(message.target, message.caster, message.spell, message.amount, message.critical), Yes.includeSelf);
        if (message.suppressProcs)
            return;
        if (const spell = env.worldData.spells.spell(message.spell))
            if (auto healed = caster.currentMap.observedUnit(message.target))
                if (healed.node == peer)
                    caster.auras.procAuras(spellProcFlags(*spell, Yes.positive, No.victim), healed,
                        ProcHit(spell, message.critical ? ProcEx.criticalHit : ProcEx.normalHit, message.amount,
                            0, message.amount != 0));
    }
    package void applyRemoteSpellScript(ushort peer, const ref AreaDamage message, const(SpellInfo)* spell,
        UnitRef victim, bool hostile)
    {
        import dmangos.world.combat : Fighter;
        import dmangos.world.spells.casting : rollSpellHit, SpellMissInfo;

        const i = message.effect;
        const school = spell.casting.school;
        const target = victim.fighter;
        if (!spell.ignoresImmunities && (target.immune.toSpell(school, spell.casting.dispel, spell.casting.mechanic)
            || target.immune.toEffect(spell.effect[i], spell.casting.effectMechanic[i], spell.casting.applyAuraName[i])))
            return context.remoteSpells.replyCreatureCast(peer, message, SpellMissInfo.immune);
        if (hostile && !message.alwaysHits)
        {
            const player = isPlayerGuid(message.caster);
            const caster = Fighter(guid: message.caster, player: player, playerControlled: player, level: message.casterLevel);
            const miss = rollSpellHit(caster, target, *spell, victim.resistance(school), message.hitBonus, victim.map.random());
            if (miss)
                return context.remoteSpells.replyCreatureCast(peer, message, miss);
        }
        dbScripts.applyTargetSpellScript(spell.id, victim.map, message.caster, message.target);
        if (victim.map.creatureAt(message.target) is victim.creature)
            context.remoteSpells.namedCreatureHit(victim, message, spell);
        context.remoteSpells.replyCreatureCast(peer, message, SpellMissInfo.none);
    }

    package void remoteProcEffect(ushort peer, const ref AreaDamage message, const(SpellInfo)* spell,
        UnitRef victim, bool hostile, bool casterPvP)
    {
        import std.algorithm.comparison : max;
        import dmangos.world.combat : Fighter;
        import dmangos.world.spells.casting : rollSpellHit, SpellMissInfo;
        import dmangos.world.spells.damage : applyHealAmount, remoteTargetAuraEffects, unblockedAuraEffects;
        import dmangos.world.spells.ids : SpellEffect;
        import dmangos.world.combat.unit : UnitKind;

        const i = message.effect;
        const school = spell.casting.school;
        const immune = victim.fighter.immune;
        const checksImmunity = !spell.ignoresImmunities;
        if (checksImmunity && immune.toSpell(school, spell.casting.dispel, spell.casting.mechanic))
            return context.remoteSpells.replyCreatureCast(peer, message, SpellMissInfo.immune);
        if (spell.effect[i] == SpellEffect.heal)
        {
            if (checksImmunity && immune.toEffect(SpellEffect.heal, spell.casting.effectMechanic[i],
                spell.casting.applyAuraName[i]))
                return;
            auto result = cast(AreaDamage) message;
            result.reply = true;
            uint restored;
            result.damage = applyHealAmount(spell, victim, cast(uint) max(0, message.amount), restored);
            if (victim.kind == UnitKind.player)
            {
                if (restored && (spell.implicitTargetA[i] == ImplicitTarget.friend
                    || (spell.implicitTargetA[i] == ImplicitTarget.unitFriendChainHeal && spell.casting.chainTarget[i] <= 1)))
                    victim.session.quests.outsideQuestAid(message.caster);
                victim.session.flushPlayerChanges();
            }
            else
                victim.map.flushObjectChanges(victim.creature);
            if (message.namedCreature)
                context.remoteSpells.namedCreatureHit(victim, message, spell);
            context.remoteSpells.finishAreaDamage(peer, result);
            return;
        }
        if (hostile && !message.alwaysHits)
        {
            const isPlayer = isPlayerGuid(message.caster);
            const caster = Fighter(guid: message.caster, player: isPlayer, playerControlled: isPlayer,
                level: message.casterLevel);
            if (school >= 7)
                return context.remoteSpells.replyCreatureCast(peer, message, SpellMissInfo.immune);
            const missed = rollSpellHit(caster, victim.fighter, *spell, victim.resistance(school),
                message.hitBonus, victim.map.random());
            if (missed)
                return context.remoteSpells.replyCreatureCast(peer, message, missed);
        }
        int lasts = message.auraMs;
        if (hostile && lasts > 0 && isPlayerGuid(message.caster)
            && victim.kind == UnitKind.player)
        {
            lasts = victim.session.auras.diminishedDuration(spell, lasts);
            if (!lasts)
                return;
        }
        auto mask = remoteTargetAuraEffects(*spell, i);
        if (message.namedCreature)
            mask &= cast(ubyte) ~scripting.scriptTargetExclusions(spell.id, victim.creature.spawn.entry);
        const effects = unblockedAuraEffects(*spell, mask, immune);
        if (!effects)
            return context.remoteSpells.replyCreatureCast(peer, message, SpellMissInfo.immune);
        installRemoteAura(victim, message, spell, hostile, casterPvP, lasts, effects);
        if (message.namedCreature && spell.id == crystalPrison
            && victim.kind == UnitKind.creature && !victim.creature.petOwner && message.amount > 0)
        {
            auto ai = victim.creature.ai;
            if (auto source = victim.map.unit(message.caster))
            {
                ai.attackedBy(source);
                ai.addThreat(source, message.amount);
            }
            else if (auto mirror = victim.map.observedUnit(message.caster))
            {
                ai.attackedBy(mirror);
                ai.addRemoteThreat(message.caster, message.amount);
            }
            victim.map.wake(victim.creature.guid);
        }
        if (message.namedCreature)
            context.remoteSpells.namedCreatureHit(victim, message, spell);
        context.remoteSpells.replyCreatureCast(peer, message, SpellMissInfo.none);
    }

    package static void installRemoteAura(UnitRef victim, const ref AreaDamage message, const(SpellInfo)* spell,
        bool hostile, bool casterPvP, int lasts, ubyte effects)
    {
        import dmangos.world.spells.auras : AuraType, makeAura;
        import dmangos.world.combat.unit : UnitKind;

        auto aura = makeAura(spell, message.caster, message.casterLevel, lasts, hostile ? No.positive : Yes.positive, message.auraValues);
        aura.effects = effects;
        aura.detachedChannel = message.triggered;
        aura.channelToken = message.channelToken;
        if (aura.has(AuraType.periodicDamage) || aura.has(AuraType.periodicLeech))
        {
            aura.periodicThreat = message.threatFactor;
            aura.periodicResistanceMod = message.resistanceModifier;
            aura.periodicCasterPvP = casterPvP;
        }
        if (victim.kind == UnitKind.player)
        {
            if (message.creatureCast)
                victim.hostileSpellLanded();
            victim.session.auras.add(aura);
        }
        else
        {
            bool added;
            victim.creature.receiveAura(aura, added);
            victim.map.flushObjectChanges(victim.creature);
        }
    }
}
