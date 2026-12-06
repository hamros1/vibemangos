/**
 * Creatures that fight: the base creature AI (`CreatureAI`), its threat list, its combat timers
 * and leash, chasing its victim and going home, and a creature's half of melee.
 *
 * Every creature gets this AI; one with a script (`creature_ai_scripts`, `dmangos.world.creatures.eventai`)
 * runs it from here, and casts its spells with `dmangos.world.creatures.casting`. A creature with
 * `CREATURE_EXTRA_FLAG_NO_AGGRO_ON_SIGHT` is defensive: it fights back but attacks nobody on sight.
 * Creatures call allies near them for help, and chase in straight lines (no movement maps).
 */
module dmangos.world.creatures.ai;

import dmangos.protocol.combat : attackStartPacket, attackStopPacket, attackerStateUpdate;
import dmangos.world.core.map : Map;

/// What a creature's linked creatures react to (`Map.linked`).
enum LinkEvent : ubyte { aggro, evade, despawn }

import std.math : atan2, cos, sin, sqrt;

import dmangos.world.combat;
import dmangos.world.creatures.creature : Creature, CreatureExtraFlag, VirtualItem;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.world.core.defines : UnitFlags;
import dmangos.world.creatures.motion : habitatDestination, IdleMovement, idleMovement, launch, launchHabitatPath, launchShoreLeg,
    MotionWorld, MovementGenerator, readMovement, saveMovement, selectMovement, stopMoving, WaypointStore;
import dmangos.world.objects.movement : MovementFlags, Position;
import dmangos.world.session.opcodes : Opcode;
import dmangos.world.combat.relations;
import dmangos.world.spells.auras : Aura, AuraType;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.creatures.npcdata : BroadcastText;
import dmangos.world.session.opcodes : ChatType;
import dmangos.world.spells : SpellInfo;
import dmangos.world.data.worlddata : SpellListEntry;
import dmangos.world.creatures.eventai : Scripted;
import dmangos.scripting.registry : ScriptHandle, ScriptRuntime;
import dmangos.scripting.api : ActionResult, MenuOption, QuestProgress, Waypoint, CreatureHost, Damaged, Died, EnteredCombat, EntityRef, Evaded, KilledUnit, Reset, UnitInSight;
import dmangos.world.objects.updatefields;
import dmangos.vmap.math : Vector3;
import dmangos.world.combat.unit : combatRelations, UnitKind, UnitRef;


/// How far a creature's call for help reaches (yards), how long its allies take to come (ms), and
/// how near an ally a fighting creature must pass to pull it in (yards).
enum float assistanceRadius = 5;
enum int assistanceDelay = 1500; /// ditto
enum float checkForHelpRadius = 5; /// ditto

/// How a creature reacts to others.
enum ReactState : ubyte
{
    passive,    /// never attacks
    defensive,  /// fights back
    aggressive, /// also attacks on sight
}

/// The least and the most aggro radius, in yards (docs/FORMULAS.md, "Aggro radius").
enum float minAggroRadius = 5, maxAggroRadius = 45;

/**
 * The aggro radius of a creature whose detection range is `detection` yards against a target `levelDiff` levels
 * above it (below: negative): a yard less a level above, a yard more a level below, between 5 and 45 yards (or
 * the detection range itself, where that is wider).
 */
float aggroRadius(float detection, int levelDiff) pure nothrow @nogc @safe
{
    const most = detection > maxAggroRadius ? detection : maxAggroRadius;
    const radius = detection - levelDiff;
    return radius < minAggroRadius ? minAggroRadius : radius > most ? most : radius;
}

unittest
{
    assert(aggroRadius(20, 0) == 20 && aggroRadius(20, 3) == 17 && aggroRadius(20, -3) == 23);
    assert(aggroRadius(20, 20) == 5 && aggroRadius(20, -25) == 45 && aggroRadius(20, -40) == 45);
    assert(aggroRadius(18, -40) == 45, "the cap, not 25 levels' worth");
    assert(aggroRadius(80, -10) == 80, "a wider range of its own is kept");
}

/**
 * How long a creature of `level` (its template's least) chases a victim it does not reach before the victim may
 * get away, in milliseconds (docs/FORMULAS.md, "Leash"): 11 s to level 29, a second more at 30, 40 and 45, and 15 s
 * from level 50.
 */
int pursuitTime(uint level) pure nothrow @nogc @safe
{
    return level < 30 ? 11_000 : level < 40 ? 12_000 : level < 45 ? 13_000 : level < 50 ? 14_000 : 15_000;
}

unittest
{
    assert(pursuitTime(1) == 11_000 && pursuitTime(29) == 11_000 && pursuitTime(30) == 12_000);
    assert(pursuitTime(40) == 13_000 && pursuitTime(45) == 14_000 && pursuitTime(50) == 15_000 && pursuitTime(63) == 15_000);
}

/// Past this from where its timer last started, a creature's victim is out of reach.
enum float leashRadius = 30;

/// Out of combat a creature gets a third of its health back this often.
enum int regenInterval = 5000;

/// Milliseconds between leash checks.
enum int combatManagerTick = 1200;

/// The `SMSG_AI_REACTION` of a creature that turns hostile.
enum uint aiReactionHostile = 2;

/// See the module documentation.
import dmangos.scripting.api : ScourgeCampHost;

final class CreatureAI : Scripted, CreatureHost, ScourgeCampHost
{
    import dmangos.world.creatures.casting : CreatureCasting;
    import dmangos.world.creatures.scripthost : CreatureScripting;

    import dmangos.world.creatures.senses : CreatureEvents;

    mixin CreatureCasting;
    mixin CreatureScripting;
    mixin CreatureEvents;
    import dmangos.world.creatures.petai : PetBehaviour;

    mixin PetBehaviour;
    import dmangos.world.creatures.procs : CreatureProcs;

    mixin CreatureProcs;
    import dmangos.world.creatures.threatdisplay : ThreatDisplay;

    mixin ThreatDisplay;

    private
    {
        Creature me;
        float[ulong] threat;       // its threat list: who it fights, and how much each has done to it
        bool chaseWalking;         // its script has it walk after its victim
        bool rootedForFight;       // its script holds it in place until the fight ends
        bool calledAssistance;     // `m_AlreadyCallAssistance`: once a fight
        Creature[] assistanceReceivers; // the allies called, until the call arrives
        ulong assistanceEnemy;     // whom they are called against
        int assistanceTimer;       // until then, in milliseconds
        int helpCheckTimer;        // until it next pulls in allies it passes
        ulong victim;              // `m_attacking`: whom it attacks
        bool meleeAttacking;       // swinging at its victim
        bool inCombat_;
        bool evadingHome;          // running back, ignoring everything
        bool evadingAcrossShore;   // another spline is needed after an intermediate leg
        int unreachableTimer;      // ms left before it gives up on its victim
        bool victimReachable = true; // its last way to the victim ended within reach
        bool[ulong] suppressed;    // given up on, while it has others to fight
        int attackTimer;           // until the next swing
        int offAttackTimer;        // until the next swing of its off hand, if it has one (`Creature.hasOffhandWeapon`)
        int combatTimer;           // the pursuit time left
        int combatTick;            // until the next leash check
        int restoringThreat;       // allow replicas to arrive after their target's region handoff
        int regenTimer;
        int focusTimer;            // until a hunter pet's focus comes back (`regenerateFocus`)
        int manaUsedAgo = int.max; // since it last spent mana (CMaNGOS's `IsUnderLastManaUseEffect`: five seconds)
        Position lastRefresh;      // where it was when its combat timer last started
        Position combatStart;      // where the fight began: it goes back there
        Position chasedTo;         // where the target was when it last set off after it
        MovementGenerator outOfCombat; // how it moved before the fight
    }

    ReactState react;

    ///
    this(Creature me)
    {
        this.me = me;
        react = defaultReaction;
        meleeEnabled = !(me.template_.staticFlags1 & staticFlagNoMeleeFlee); // `CreatureAI::CreatureAI`
    }

    private ReactState defaultReaction() const
    {
        const passive = (me.template_.extraFlags & CreatureExtraFlag.noAggroOnSight) != 0;
        return passive ? ReactState.defensive : ReactState.aggressive;
    }

    /// Whether it is in combat.
    @property bool inCombat() const
    {
        return inCombat_;
    }

    /**
     * Running home, or unable to reach its victim (for up to 10 s):
     * attacks on it are evaded, so nobody fights it from where it cannot answer.
     */
    @property bool evading() const
    {
        return evadingHome || unreachableTimer > 0;
    }

    /// Running home; it cannot be attacked.
    @property bool runningHome() const
    {
        return evadingHome;
    }

    /// Whether it has anything to do in the tick: a fight, the way home, or health to get back.
    @property bool active() const
    {
        return inCombat_ || evadingHome || despawnTimer > 0 || me.values.get!UNIT_FIELD_HEALTH < me.values.get!UNIT_FIELD_MAXHEALTH
            || me.values.get!UNIT_FIELD_POWER1 < me.values.get!UNIT_FIELD_MAXPOWER1 || castingNow || fleeTimer > 0 || (script !is null && script.wantsTicks) || behaviourBusy || me.petOwner != 0
            || persistentAreas_.length || totems_.length;
    }

    /// Whether it may attack anyone on sight at all: aggressive, alive, not neutral to all
    /// (`moveInLineOfSight`'s first checks, for the map to skip it early).
    @property bool mayNotice() const
    {
        // A script that wants to hear of the players in its sight (`UnitInSight`) does.
        if (behaviour && me.alive && scripts_.handles!UnitInSight(behaviour))
            return true;
        if (script !is null && script.watchesLineOfSight && me.alive && !me.petOwner) // `EVENT_T_OOC_LOS`
            return true;
        return react == ReactState.aggressive && me.alive && !me.petOwner
            && (me.factionTemplate is null || !isNeutralToAll(*me.factionTemplate));
    }

    /// The one it attacks; 0 if none.
    @property ulong currentVictim() const
    {
        return victim;
    }

    /// How the relations see it (`Relating`).
    Relating relatingOf() const
    {
        return relating;
    }

    /// The threat `who` has on it; 0 if it is not in its list.
    float threatOf(ulong who) const
    {
        return threat.get(who, 0);
    }

    // -----------------------------------------------------------------------
    // What happens to it
    // -----------------------------------------------------------------------

    /**
     * A player (or a pet) came into sight, or it came into a player's. An
     * aggressive creature that may attack it on sight attacks it if it is within its aggro radius
     * and line of sight.
     */
    void moveInLineOfSight(UnitRef who, Map world)
    {
        world_ = world;
        if (behaviour && me.alive)
            unitInSight(who); // Eastern Kingdoms scripts
        scriptSaw(who, world);
        // In a dungeon a fighting creature still notices those coming near: they join its fight (CMaNGOS's
        // `DetectOrAttack`, `EngageInCombatWith`). Elsewhere it has eyes only for its victim.
        if (react != ReactState.aggressive || (victim && !inDungeon) || evadingHome || !me.alive || me.petOwner)
            return;
        if (me.factionTemplate !is null && isNeutralToAll(*me.factionTemplate))
            return;
        if (me.values.get!UNIT_FIELD_FLAGS & (UnitFlags.spawning | UnitFlags.uninteractible)) // cannot start a fight
            return;
        const target = who.fighter;
        if (!target.alive || who.untouchable)
            return;
        // May attack it, and is its enemy.
        const self = relating, other = who.relating;
        if (!canAttack(self, other, me.client) || !isEnemy(self, other, me.client))
            return;
        // Within the aggro radius and in sight.
        const radius = attackDistance(target);
        const dx = me.position.x - target.position.x, dy = me.position.y - target.position.y,
            dz = me.position.z - target.position.z;
        if (dx * dx + dy * dy + dz * dz > radius * radius)
            return;
        if (!world.inLineOfSight(me.position, target.position) || !world.sharePhase(me.guid, who.combatGuid))
            return;
        // An invisible one (a Lesser Invisibility potion) only if it sees through it.
        if (target.invisible)
        {
            import dmangos.world.combat : seesThrough;

            if (!seesThrough(me.fighter, target))
                return;
        }
        // A stealthed one only if it detects it: in front, near enough for its level and the stealth's strength.
        // Short of that but within the alert range, its script hears of it (a lookout on its guard).
        if (target.stealthed)
        {
            import dmangos.world.combat : detects;

            const watcher = me.fighter;
            if (!detects(watcher, target, radius))
            {
                if (behaviour && detects(watcher, target, radius, true))
                    stealthAlert(who);
                return;
            }
        }
        if (!inCombat_)
            attackStart(who, world);
        else if ((who.combatGuid in threat) is null)
            addThreat(who, 0);
    }

    /**
     * Whether it is in a dungeon (an instance or a raid, not a battleground), where creatures do not
     * give up a fight by their pursuit time, and see those who come near while they fight.
     */
    @property bool inDungeon()
    {
        if (lore is null || !me.instanceId)
            return false;
        const entry = lore.clientData.maps.lookup(me.spawn.map);
        return entry !is null && entry.isDungeon;
    }

    /// Hit (or swung at) by `attacker`; it fights back if it is not fighting yet.
    void attackedBy(UnitRef attacker, Map world)
    {
        world_ = world;
        if (me.petOwner)
            return petAssist(attacker, world);
        if (!me.alive || evadingHome)
            return;
        if (!inCombat_ && !victim)
            attackStart(attacker, world);
        else
            addThreat(attacker, 0);
    }

    /**
     * The threat of damage taken: what `attacker` did to it, times `threatFactor` (the attacker's threat auras);
     * direct damage restarts its combat timer.
     */
    void damageTaken(UnitRef attacker, uint damage, float threatFactor = 1)
    {
        if (!me.alive || evadingHome || me.petOwner)
            return;
        addThreat(attacker, damage * threatFactor);
        reportDamage(attacker.combatGuid, damage);
    }

    package(dmangos.world) void remoteDamageTaken(ulong attacker, uint damage, float threatFactor, Map world)
    {
        if (!me.alive || evadingHome || me.petOwner)
            return;
        world_ = world;
        if (!inCombat_ && react != ReactState.passive)
        {
            enterCombat(world);
            if (script !is null)
                script.combatStarted(this, attacker);
            raiseScript(EnteredCombat(EntityRef(attacker)));
        }
        addRemoteThreat(attacker, damage * threatFactor);
        reportDamage(attacker, damage);
    }

    private void reportDamage(ulong attacker, uint damage)
    {
        if (damage && channelSpell !is null && (channelSpell.casting.channelInterruptFlags & 0x02))
            finishCreatureChannel(true);
        if (damage)
            triggerCombatTimer();
        if (behaviour)
        {
            // Told before the damage is taken: its health from now to after it.
            const maximum = me.values.get!UNIT_FIELD_MAXHEALTH, health = me.values.get!UNIT_FIELD_HEALTH;
            const after = health > damage ? health - damage : 0;
            const percent = (uint h) => cast(ubyte)(maximum ? (ulong(h) * 100 + maximum - 1) / maximum : 0);
            raiseScript(Damaged(EntityRef(attacker), damage, percent(health), percent(after)));
        }
    }

    private bool runningDeathEvent;

    /// It died: it fights nobody any more.
    void died(Map world)
    {
        runningDeathEvent = true;
        scope (exit) runningDeathEvent = false;
        world_ = world;
        if (auto map = cast(imported!"dmangos.world.core.map".Map) world)
            map.trackCreatureCombat(me, false);
        if (world !is null)
            interruptCast();
        casting_ = nextSwing = null;
        fleeTimer = 0;
        critterFleeing = false;
        if (script !is null && world !is null)
            script.died(this, victim);
        if (world !is null)
            raiseScript(Died(EntityRef(victim)));
        // Its summoner's script hears of it.
        if (world !is null && me.summon.summoner)
            if (auto summoner = world.creatureAt(me.summon.summoner))
                if (summoner.ai !is null)
                    summoner.ai.summonedDied(world, EntityRef(me.guid), EntityRef(victim));
        foreach (guid, _; threat)
            notifyRemoved(guid, world);
        threat = null;
        remoteThreat = null;
        showThreat(world);
        // Its swing stops, as everyone watching is told (CMaNGOS's `CombatStop` for the dead).
        if (meleeAttacking && world !is null)
            world.sendToObservers(me.guid, attackStopPacket(me.guid, victim, true));
        victim = 0;
        meleeAttacking = false;
        inCombat_ = evadingHome = false;
    }

    // -----------------------------------------------------------------------
    // The update
    // -----------------------------------------------------------------------

    /**
     * The creature's AI tick: the combat timers and leash, `updateAI` (choosing its victim,
     * evading when there is none, chasing, swinging), and regeneration out of combat.
     */
    void update(Map world, int diff)
    {
        if (!me.alive)
            return;
        world_ = world;
        // A forced despawn: gone, to come back after its respawn time.
        if (despawnTimer > 0 && (despawnTimer -= diff) <= 0)
        {
            despawnTimer = 0;
            world.linked(me, LinkEvent.despawn, 0); // its pack's that go with it go too
            return world.corpseExpired(me);
        }
        if (me.petOwner)
            return petUpdate(world, diff);
        restoringThreat = restoringThreat > diff ? restoringThreat - diff : 0;
        attackTimer = attackTimer > diff ? attackTimer - diff : 0;
        offAttackTimer = offAttackTimer > diff ? offAttackTimer - diff : 0;
        updateCasting(diff);
        if (!me.alive)
            return;
        if (script !is null && !evadingHome)
        {
            script.update(this, diff);
            if (!me.alive)
                return;
        }
        if (behaviour && !evadingHome)
        {
            tickBehaviour(diff);
            if (!me.alive)
                return;
        }
        if (evadingHome)
        {
            if (me.spline.finalized && (!evadingAcrossShore || !launchEvadePath(world)))
                reachedHome(world);
        }
        else if (inCombat_)
        {
            updateCombatManager(world, diff);
            // Curse of Recklessness (`PREVENTS_FLEEING`) holds it in the fight through a fear (`HandlePreventFleeing`).
            const feared = me.auras.feared;
            const confused = me.auras.has(AuraType.modConfuse);
            if (!me.auras.has(AuraType.modStun) && fleeTimer <= 0 && !feared && !confused)
                spellListTick(world, diff);
            if (inCombat_ && (feared || confused))
                updateControlledWalk(feared);
            else
            {
                controlledWalkEnded();
                if (inCombat_ && fleeTimer > 0)
                    updateFleeing(diff);
                else if (inCombat_ && !me.auras.has(AuraType.modStun)) // stunned, it does nothing
                    updateAI(world);
            }
            if (inCombat_)
                updateReachability(world, diff);
            if (inCombat_ && assistanceTimer > 0)
            {
                assistanceTimer -= diff;
                if (assistanceTimer <= 0)
                    deliverAssistance(world);
            }
            helpCheckTimer -= diff;
            if (inCombat_ && helpCheckTimer <= 0)
            {
                helpCheckTimer = 1000;
                checkForHelp(world);
            }
        }
        if (manaUsedAgo < int.max - diff)
            manaUsedAgo += diff;
        regenerate(world, diff);
    }

    /// Its threat list (`.debug threatList`): who it fights, and how much.
    const(float[ulong]) threatList() const
    {
        return threat;
    }

    version (unittest)
        package(dmangos.world) const(MovementGenerator) movementAfterCombat() const { return outOfCombat; }

    /// Combat state that must follow a live creature when its region moves.
    package void saveCombat(ref imported!"dmangos.bytes".ByteWriter writer) const
    {
        import dmangos.serialization : serialize;

        writer.put(inCombat_);
        writer.put(evadingHome);
        writer.put(evadingAcrossShore);
        writer.put(outOfCombat !is null);
        if (outOfCombat !is null)
            saveMovement(writer, outOfCombat);
        if (!inCombat_)
            return;
        writer.put(victim);
        writer.put(meleeAttacking);
        writer.put(attackTimer);
        writer.put(nextSwing is null ? 0u : nextSwing.id);
        writer.put(combatTimer);
        writer.put(calledAssistance);
        serialize(writer, combatStart);
        serialize(writer, lastRefresh);
        writer.put(cast(uint) threat.length);
        foreach (guid, amount; threat)
        {
            writer.put(guid);
            writer.put(amount);
        }
    }

    package void loadCombat(ref imported!"dmangos.bytes".ByteReader reader, const WaypointStore waypoints)
    {
        import dmangos.serialization : deserialize;

        inCombat_ = reader.read!bool;
        evadingHome = reader.read!bool;
        evadingAcrossShore = reader.read!bool;
        outOfCombat = reader.read!bool ? readMovement(reader, me, waypoints, selectMovement(me, waypoints)) : null;
        if (!inCombat_)
            return;
        victim = reader.read!ulong;
        meleeAttacking = reader.read!bool;
        attackTimer = reader.read!int;
        const swingSpellId = reader.read!uint;
        nextSwing = swingSpellId && lore !is null ? lore.spellInfo(swingSpellId) : null;
        combatTimer = reader.read!int;
        calledAssistance = reader.read!bool;
        combatStart = deserialize!Position(reader);
        lastRefresh = deserialize!Position(reader);
        foreach (_; 0 .. reader.read!uint)
        {
            const guid = reader.read!ulong;
            addRemoteThreat(guid, reader.read!float);
        }
        restoringThreat = combatHandoffGraceMs;
    }

    private enum int combatHandoffGraceMs = 2000;

    /// Its aggro radius against `target`, in yards.
    float attackDistanceTo(const Fighter target) const
    {
        return attackDistance(target);
    }

    /// Its aggro radius against `who` (`.debug aggrorange`), in yards.
    float aggroRangeFor(UnitRef who)
    {
        return attackDistance((cast() who).fighter);
    }

    /// The world it acts in, for a script that drives it before it ticks.
    void bind(Map world)
    {
        world_ = world;
    }

    /// A linked creature brings it into a fight with `who`: it attacks, or (fighting already) counts it as a threat.
    void joinLinkedFight(UnitRef who, Map world)
    {
        if (inCombat_)
            addThreat(who, 0);
        else
            attackStart(who, world);
    }

    /// A linked creature evades: it does too, if it fights.
    void evadeWithLinked(Map world)
    {
        if (inCombat_)
            enterEvadeMode(world);
    }

private:
    /// How the relations see it.
    @property Relating relating() const
    {
        Relating r = Relating(me.values.get!UNIT_FIELD_FLAGS, me.factionTemplate, false, 0, 0, me.alive);
        r.controller = me.meleeController;
        r.playerOwned = r.controller != 0;
        r.playerFlags = me.controllerPlayerFlags;
        r.duelTeam = me.controllerDuelTeam; // its controller's duel (audit 2026-12-01, R12)
        r.duelArbiter = me.controllerDuelArbiter;
        return r;
    }

    /**
     * Its aggro radius (docs/FORMULAS.md, "Aggro radius"): its detection range at its target's level, a yard more
     * for each level its target is below it and a yard less for each above, never under melee range (5 yards)
     * and never over 45 yards (reached 25 levels below it). A template whose own range is wider keeps it.
     * Mind Soothe and Soothe Animal (`MOD_DETECT_RANGE`) shorten it.
     */
    float attackDistance(const Fighter target) const
    {
        const self = me.fighter;
        const detection = float(me.template_.detection);
        if (detection == 0)
            return 0;
        const levelDiff = int(levelFor(target, self)) - int(levelFor(self, target));
        const distance = aggroRadius(detection, levelDiff) + me.auras.total(AuraType.modDetectRange);
        return distance < minAggroRadius ? minAggroRadius : distance;
    }

    /// `who`'s threat changes by `percent` (-100: none left; it stays in the list).
    public void modifyThreatPercent(ulong who, int percent)
    {
        if (auto t = who in threat)
            *t = *t * (percent <= -100 ? 0 : (100 + percent) / 100.0f);
    }

    /// The most threat anyone has on it; 0 with nobody in its list.
    public float highestThreat() const
    {
        float top = 0;
        foreach (_, t; threat)
            if (t > top)
                top = t;
        return top;
    }

    /**
     * Taunted by `who` (`SPELL_EFFECT_ATTACK_ME`): its threat raised to that of the one it attacks now, for good, and
     * attacked at once. Kenco's threat guide (2006): "You are given threat equal to the mob's previous aggro target,
     * permanently" (docs/research/rules-followup.md, 4): with its target at 100 and another at 109, the taunter gets
     * 100, not 109. Its taunt aura, if any, then holds it there (`tauntedBy`). With no target, the highest threat.
     */
    public void taunt(UnitRef who, Map world)
    {
        if (!me.alive || evadingHome || me.petOwner)
            return;
        world_ = world;
        const aggro = currentVictim && (currentVictim in threat) !is null ? threatOf(currentVictim) : highestThreat();
        const own = threatOf(who.combatGuid);
        addThreat(who, aggro > own ? aggro - own : 0);
        attackStart(who, world);
    }

    /**
     * The one whose taunt aura (`SPELL_AURA_MOD_TAUNT`) it is under, the latest first, while it is in its
     * threat list: it attacks that one whatever the threat (CMaNGOS's taunt states); 0 if none.
     */
    public ulong tauntedBy() const
    {
        foreach_reverse (aura; me.auras.list)
            if (aura.has(AuraType.modTaunt) && (aura.caster in threat) !is null)
                return aura.caster;
        return 0;
    }

    /**
     * `guid` is out of its fight (Feign Death, Vanish, Divine Intervention: CMaNGOS's `CombatStop` of the
     * player, which deletes its hostile references): out of the threat list, told so; with nobody left
     * it evades at its next update.
     */
    public void forget(ulong guid, Map world)
    {
        if ((guid in threat) is null)
            return;
        threat.remove(guid);
        suppressed.remove(guid);
        notifyRemoved(guid, world);
        if (victim == guid && threat.length)
        {
            world_ = world;
            if (auto next = world.unit(selectNextVictim(world)))
                attackStart(next, world);
        }
        world.wake(me.guid);
    }

    /**
     * Distracted (`SPELL_EFFECT_DISTRACT`: Distract): out of combat and able to react, it stops where it
     * is, faces `at`, and stands so for `ms` before it moves as it did (CMaNGOS's `MoveDistract`).
     */
    public void distract(Position at, int ms, Map world)
    {
        import dmangos.vmap.math : Vector3;
        import dmangos.world.creatures.motion : DistractMovement;

        if (!me.alive || inCombat_ || evadingHome || me.petOwner || me.immobilized || ms <= 0)
            return;
        world_ = world;
        stopMoving(me, world);
        const facing = angleTo(me.position, at);
        const p = me.position;
        launch(me, world, [Vector3(p.x, p.y, p.z), Vector3(p.x, p.y, p.z)], true, facing);
        me.movement.position.orientation = facing;
        auto after = cast(DistractMovement) me.generator;
        me.generator = new DistractMovement(ms, after !is null ? after.after : me.generator);
        world.wake(me.guid);
    }

    /**
     * Adds threat; a new entry tells the player it is in combat. A player's under Misdirection or Tricks of the Trade
     * goes, its share of it, to the ally it named (alive, on this map) (`SpellEffects.threatRedirect`).
     */
    package(dmangos.world) void addThreat(UnitRef who, float amount)
    {
        if (amount > 0 && who.kind == UnitKind.player && who.session !is null && world_ !is null)
        {
            float share = 0;
            const ally = who.session.effects.threatRedirect(share);
            if (ally && ally != who.combatGuid)
                if (auto to = world_.unit(ally))
                    if (to.alive)
                    {
                        addThreatTo(to, amount * share);
                        amount -= amount * share;
                    }
        }
        addThreatTo(who, amount);
    }

    /// ditto, as it is
    private void addThreatTo(UnitRef who, float amount)
    {
        const guid = who.combatGuid;
        if (who.replica !is null)
            return addRemoteThreat(guid, amount);
        if (auto t = guid in threat)
        {
            *t += amount;
            if (remoteThreat.remove(guid))
                who.threatAdded(me.guid);
        }
        else
        {
            threat[guid] = amount;
            who.threatAdded(me.guid);
        }
    }

    package(dmangos.world) void addRemoteThreat(ulong guid, float amount)
    {
        if (auto previous = guid in threat)
            *previous += amount;
        else
            threat[guid] = amount;
        remoteThreat[guid] = true;
    }

    private bool[ulong] remoteThreat;

    /// Forgets everyone it fought, each told it no longer threatens them (a beast tamed, gone from the world).
    package(dmangos.world) void dropThreat(Map world)
    {
        foreach (guid, _; threat)
            notifyRemoved(guid, world);
        threat = null;
        remoteThreat = null;
        showThreat(world);
    }

    void notifyRemoved(ulong guid, Map world)
    {
        if (world !is null)
            if (auto who = world.unit(guid))
                who.threatRemoved(me.guid);
    }

    /**
     * Attacks `who`, enters combat with it, and chases it.
     */
    void attackStart(UnitRef who, Map world)
    {
        if (react == ReactState.passive || !me.alive)
            return;
        const guid = who.combatGuid;
        if (victim == guid)
            return;
        if (victim)
            meleeStop(world);
        victim = guid;
        me.values.set!UNIT_FIELD_TARGET(guid);
        if (!meleeAttacking)
        {
            meleeAttacking = true;
            world.sendToObservers(me.guid, attackStartPacket(me.guid, guid));
        }
        world.sendToObservers(me.guid, imported!"dmangos.protocol.combat".aiReaction(me.guid, aiReactionHostile));
        addThreat(who, 0);
        if (!inCombat_)
        {
            enterCombat(world);
            helpCheckTimer = 2000; // ms before it first looks for allies to pull in
            callAssistance(who, world);
            world_ = world;
            if (script !is null)
                script.combatStarted(this, guid);
            raiseScript(EnteredCombat(EntityRef(guid)));
            critterFleeAtAggro(who); // after its aggro hooks, which may cast (`casting`)
            if (lore !is null && me.instanceId) // its dungeon's script: an encounter may begin
                lore.dungeonFight(me.instanceId, EntityRef(me.guid), EntityRef(guid));
            // `CREATURE_EXTRA_FLAG_AGGRO_ZONE`: a boss pulled by a player in a dungeon fights everyone in it.
            if ((me.template_.extraFlags & CreatureExtraFlag.aggroZone) && inDungeon && inCombat_
                    && (who.kind == UnitKind.player || who.relating.playerOwned))
                scriptZoneCombatPulse();
            world.linked(me, LinkEvent.aggro, guid); // its pack joins in
        }
        world.flushCreature(me);
        world.wake(me.guid);
    }

    // -----------------------------------------------------------------------
    // Help: calling allies, and pulling in those it passes
    // -----------------------------------------------------------------------

    /**
     * Calling for help: once a fight,
     * the allies near it (`CallForHelp` yards, or 5) that may join are told, and join in after a
     * moment and a half.
     */
    void callAssistance(UnitRef enemy, Map world)
    {
        if (calledAssistance || !canCallForAssistance)
            return;
        calledAssistance = true;
        const radius = me.template_.callForHelp ? float(me.template_.callForHelp) : assistanceRadius;
        Creature[] receivers;
        foreach (other; world.creaturesNear(me.position, radius))
            if (other !is me && other.ai !is null && other.ai.canAssistAgainst(me, enemy)
                && world.inLineOfSight(me.position, other.position))
                receivers ~= other;
        if (receivers.length == 0 && !world.mayAskRemoteAssistance())
            return;
        assistanceReceivers = receivers;
        assistanceEnemy = enemy.combatGuid;
        assistanceTimer = assistanceDelay;
    }

    /// Whether it calls for help at all.
    @property bool canCallForAssistance() const
    {
        return !(me.template_.extraFlags & CreatureExtraFlag.noCallAssist);
    }

    /**
     * Whether it may help `who` against `enemy` (CMaNGOS's `CanAssistInCombatAgainst`): one that would attack
     * `enemy`, and outside dungeons not fighting already and an ally of `who` (friendly to it). In a dungeon (or
     * a battleground) any creature that may attack `enemy` and is no enemy of `who` joins, fighting or not.
     */
    bool canAssistAgainst(const Creature who, UnitRef enemy)
    {
        if (!me.alive || evadingHome || react != ReactState.aggressive)
            return false;
        if (me.values.get!UNIT_FIELD_FLAGS & (UnitFlags.spawning | UnitFlags.uninteractible | UnitFlags.immuneToNpc))
            return false;
        const self = relating, target = enemy.relating;
        if (!enemy.alive || enemy.untouchable || !canAttack(self, target, me.client))
            return false;
        // Never for its own enemy (CMaNGOS's `CanAssist`): General Andorov, free to fight the Qiraji, does not
        // join one of them against the raid he leads, though a player neutral to him is one he may attack.
        const ally = who.ai.relating;
        if (isEnemy(self, ally, me.client))
            return false;
        if (instanceable)
            return victim != enemy.combatGuid;
        if (inCombat_ || who.values.get!UNIT_FIELD_FLAGS & UnitFlags.uninteractible)
            return false;
        if (reactionTo(self, ally, me.client) < ReputationRank.friendly)
            return false;
        return isEnemy(self, target, me.client);
    }

    /// Whether it is in a dungeon or a battleground (CMaNGOS's `Map::Instanceable`).
    @property bool instanceable()
    {
        if (lore is null || !me.instanceId)
            return false;
        const entry = lore.clientData.maps.lookup(me.spawn.map);
        return entry !is null && (entry.isDungeon || entry.isBattleground);
    }

    /**
     * Whether it answers a call for help (CMaNGOS's `OnCallForHelp`): only a creature whose faction template
     * says so (`FACTION_TEMPLATE_RESPOND_TO_CALL_FOR_HELP`). Allies it pulls in by passing them do not ask.
     */
    @property bool answersCallsForHelp() const
    {
        enum uint respondToCallForHelp = 0x01;
        return me.factionTemplate is null || (me.factionTemplate.flags & respondToCallForHelp) != 0;
    }

    /// The help called for arrives: each ally still free to come, and whose faction answers, attacks.
    void deliverAssistance(Map world)
    {
        auto enemy = world.unit(assistanceEnemy);
        auto receivers = assistanceReceivers;
        assistanceReceivers = null;
        if (!enemy)
            return;
        foreach (other; receivers)
            if (other.ai !is null && other.ai.canAssistAgainst(me, enemy))
            {
                other.ai.calledAssistance = true; // it does not call others in turn
                if (other.ai.answersCallsForHelp)
                    other.ai.joinFightAgainst(enemy, world);
            }
        const radius = me.template_.callForHelp ? float(me.template_.callForHelp) : assistanceRadius;
        world.askRemoteAssistance(me, enemy, radius);
    }

    /// A borrowed creature answers once the caller and enemy are authoritative on this map.
    package(dmangos.world) void answerRemoteAssistance(Creature caller, UnitRef enemy, Map world)
    {
        if (enemy && caller !is null && caller.ai !is null && caller.ai.inCombat && caller.ai.currentVictim == enemy.combatGuid
            && canAssistAgainst(caller, enemy) && answersCallsForHelp && world.inLineOfSight(me.position, caller.position))
        {
            calledAssistance = true;
            joinFightAgainst(enemy, world);
        }
    }

    /// Attacks `enemy`, or (fighting already, in a dungeon) adds it to those it fights.
    void joinFightAgainst(UnitRef enemy, Map world)
    {
        if (inCombat_)
            addThreat(enemy, 0);
        else
            attackStart(enemy, world);
    }

    /**
     * Pulling in help: a fighting creature that comes within 5 yards of an
     * ally free to help (and seen by it) pulls it into the fight against its victim.
     */
    void checkForHelp(Map world)
    {
        if (!victim || !canCallForAssistance)
            return;
        auto enemy = world.unit(victim);
        if (!enemy)
            return;
        foreach (other; world.creaturesNear(me.position, checkForHelpRadius))
            if (other !is me && other.ai !is null && other.ai.canCallForAssistance && !other.ai.inCombat
                && other.ai.canAssistAgainst(me, enemy) && world.inLineOfSight(other.position, me.position))
                other.ai.attackStart(enemy, world);
    }

    /// Combat starts where it stands; its way of moving waits until it is home.
    void enterCombat(Map world)
    {
        inCombat_ = true;
        if (auto map = remoteMeleeMap(world))
            map.trackCreatureCombat(me, true);
        combatStart = me.position;
        triggerCombatTimer();
        combatTick = combatManagerTick;
        me.values.set!UNIT_FIELD_FLAGS(me.values.get!UNIT_FIELD_FLAGS | UnitFlags.inCombat);
        if (outOfCombat is null)
        {
            import dmangos.world.creatures.motion : DistractMovement;

            auto distracted = cast(DistractMovement) me.generator; // a fight ends a distraction
            outOfCombat = distracted !is null ? distracted.after : me.generator;
        }
        me.generator = idleMovement();
        stopMoving(me, world);
    }

    /// Its pursuit time again, from where it is: by its level (`pursuitTime`), not the template's `Pursuit`,
    /// which the database holds at one default (15 s) for every creature.
    package(dmangos.world) void triggerCombatTimer()
    {
        combatTimer = pursuitTime(me.template_.minLevel);
        lastRefresh = me.position;
    }

    /// Stops swinging.
    void meleeStop(Map world)
    {
        if (meleeAttacking)
        {
            meleeAttacking = false;
            world.sendToObservers(me.guid, attackStopPacket(me.guid, victim, !me.alive));
        }
    }

    /**
     * The leash: once its pursuit time has run out, a victim more than `leashRadius` from
     * where the timer last started has got away; past its template's leash distance from where the
     * fight began, it gives up whatever the timer says.
     */
    void updateCombatManager(Map world, int diff)
    {
        combatTimer = combatTimer > diff ? combatTimer - diff : 0;
        combatTick += diff;
        if (combatTick < combatManagerTick)
            return;
        combatTick -= combatManagerTick;
        showThreat(world);
        // The pursuit time is not looked at in dungeons (CMaNGOS: "disabled in instances").
        if (combatTimer == 0 && victim && !inDungeon)
            if (auto target = combatTarget(world, victim))
            {
                const at = target.position;
                const dx = at.x - lastRefresh.x, dy = at.y - lastRefresh.y;
                if (dx * dx + dy * dy > leashRadius * leashRadius)
                    return enterEvadeMode(world);
            }
        if (me.template_.leash)
        {
            const dx = me.position.x - combatStart.x, dy = me.position.y - combatStart.y;
            if (dx * dx + dy * dy > float(me.template_.leash) ^^ 2)
                return enterEvadeMode(world);
        }
    }

    /// How long it tries to reach a victim it cannot.
    enum int unreachableEvadeMs = 10_000;

    /**
     * Reachability: while its victim cannot
     * be reached (its way ends out of reach: on a rock, a ledge, across water it cannot path over), it
     * evades every attack; after 10 s it goes home if the victim was its only enemy, and otherwise
     * leaves that one be and turns to another. Reachable again, it fights on.
     */
    void updateReachability(Map world, int diff)
    {
        if (!combatMovement_ || !victim || victimReachable)
        {
            unreachableTimer = 0;
            return;
        }
        if (unreachableTimer == 0)
        {
            unreachableTimer = unreachableEvadeMs;
            return;
        }
        unreachableTimer -= diff;
        if (unreachableTimer > 0)
            return;
        unreachableTimer = 0;
        if (threat.length <= 1)
            return enterEvadeMode(world);
        suppressed[victim] = true;
        victimReachable = true; // the next victim's way is looked at afresh
    }

    /**
     * Its fight each tick: choosing its victim (the threat list without those gone, dead or no longer
     * to be attacked; evading if nobody is left), then chasing and swinging when ready.
     */
    void updateAI(Map world)
    {
        const canSwingRemotely = remoteMeleeMap(world) !is null;
        const waitsForTargetHandoff = canSwingRemotely && (me.guardianOwner || nextSwing !is null);
        ulong[] gone;
        foreach (guid, _; threat)
        {
            auto who = world.unit(guid);
            if (who)
            {
                if (remoteThreat.remove(guid))
                    who.threatAdded(me.guid);
                if (who.alive && !who.untouchable && canAttack(relating, who.relating, me.client))
                    continue;
            }
            else if ((canSwingRemotely || guid in remoteThreat) && (victim || combatTimer > 0 || restoringThreat))
            {
                if (auto copy = meleeReplica(world, guid))
                {
                    auto target = UnitRef.observed(copy, cast(imported!"dmangos.world.core.map".Map) world);
                    if (target.alive && canAttack(relating, target.combatRelations(me.client), me.client))
                    {
                        remoteThreat[guid] = true;
                        continue;
                    }
                }
                else if (restoringThreat)
                    continue;
            }
            gone ~= guid;
        }
        foreach (guid; gone)
        {
            threat.remove(guid);
            remoteThreat.remove(guid);
            notifyRemoved(guid, world);
        }
        if (threat.length == 0)
            return enterEvadeMode(world);
        auto target = combatTarget(world, selectNextVictim(world));
        if (!target)
        {
            if (waitsForTargetHandoff && restoringThreat)
                return;
            if (victim)
            {
                meleeStop(world);
                victim = 0;
                me.values.set!UNIT_FIELD_TARGET(0UL);
                stopMoving(me, world);
            }
            return;
        }
        if (waitsForTargetHandoff)
            restoringThreat = combatHandoffGraceMs;
        if (target.combatGuid != victim)
            attackStart(target, world);
        if (castingNow)
        {
            // Casting: it stands, facing its target.
            auto facing = channelSpell is null ? target : spellTarget(me.values.get!UNIT_FIELD_CHANNEL_OBJECT);
            if (facing)
                me.movement.position.orientation = angleTo(me.position, facing.position);
            return;
        }
        chase(target, world);
        meleeAttackIfReady(target, world);
    }

    private imported!"dmangos.world.core.map".Map remoteMeleeMap(Map world)
    {
        import dmangos.world.core.map : Map;

        auto map = world;
        return map !is null && map.swingsRemotely
            && (!relating.playerControlled || (me.meleeController && meleeEnabled)) ? map : null;
    }

    private imported!"dmangos.world.cluster.replication".Replica meleeReplica(Map world, ulong guid)
    {
        import dmangos.world.core.map : Map;
        import dmangos.world.cluster.replication : Replica;

        if (auto map = world)
            if (auto copy = cast(Replica) map.findObject(guid))
                if (copy.fields.type == TypeId.player
                    || copy.fields.type == TypeId.unit && (copy.meleeController || me.meleeController))
                    return copy;
        return null;
    }

    package(dmangos.world) UnitRef combatTarget(Map world, ulong guid)
    {
        auto local = world.unit(guid);
        if (local || !guid)
            return local;
        if (auto map = remoteMeleeMap(world))
            if (auto copy = meleeReplica(world, guid))
                return UnitRef.observed(copy, map);
        return UnitRef.init;
    }

    /**
     * The next victim: the most hated, but the current victim keeps its place
     * unless another has more than 110% of its threat in melee reach, or 130% anywhere.
     */
    ulong selectNextVictim(Map world)
    {
        import std.algorithm.sorting : sort;

        // Taunted: the taunter, whatever the threat.
        if (const taunter = tauntedBy())
            return taunter;
        ulong[] order;
        const canSwingRemotely = remoteMeleeMap(world) !is null;
        foreach (guid, _; threat)
            if (guid !in remoteThreat || canSwingRemotely)
                order ~= guid;
        if (!order.length)
            return 0;
        order.sort!((a, b) => threat[a] > threat[b] || (threat[a] == threat[b] && a < b));
        // Those given up on come last, while there are others.
        if (suppressed.length)
        {
            import std.algorithm.mutation : SwapStrategy;

            order.sort!((a, b) => (a in suppressed) is null && (b in suppressed) !is null, SwapStrategy.stable);
            if ((order[0] in suppressed) is null && (victim in suppressed) !is null)
                return order[0];
        }
        const current = !canSwingRemotely && victim in remoteThreat ? null : victim in threat;
        if (current is null)
            return order[0];
        const self = me.fighter;
        foreach (guid; order)
        {
            if (guid == victim)
                return victim;
            const t = threat[guid];
            if (t <= 1.1f * *current)
                return victim;
            auto who = combatTarget(world, guid);
            const inMelee = cast(bool) who && canReachWithMelee(self, who.fighter);
            if (t > 1.3f * *current || (t > 1.1f * *current && inMelee))
                return guid;
        }
        return victim;
    }

    /**
     * Chasing: runs to its target until it can reach it, setting off again when the
     * target has moved on, and faces it.
     */
    void chase(UnitRef target, Map world)
    {
        import std.algorithm.comparison : min;

        const canSwim = me.canSwim && !me.flyingMovement;
        const waterOnly = me.waterOnly;
        me.refreshSwimming(world);
        const self = me.fighter, other = target.fighter;
        me.movement.position.orientation = angleTo(me.position, other.position);
        if (!combatMovement_)
            return;
        // Ranged mode, or its script's distance (`ACTION_T_RANGED_MOVEMENT`): near enough, it stays (`m_attackDistance`).
        const keep = rangedMode_ ? chaseDistance_ : attackDistance_;
        if (keep > 0 && moved(me.position, other.position, self.swimming) <= keep
            && world.inLineOfSight(me.position, other.position))
        {
            if (!me.spline.finalized)
                stopMoving(me, world);
            return;
        }
        if (canReachWithMelee(self, other))
        {
            victimReachable = true;
            if (!me.spline.finalized && moved(chasedTo, other.position, self.swimming) > 0.5f)
                stopMoving(me, world);
            return;
        }
        if (!me.spline.finalized && moved(chasedTo, other.position, self.swimming) < 1)
            return;
        // To a point just within reach (or its casting distance), on the line between the two.
        const reach = keep > 0 ? keep - 1 : meleeReach(self, other) - 1;
        // At its script's angle from the way its victim faces, or on the line between the two.
        const angle = !rangedMode_ && attackDistance_ > 0 && attackAngle_ != 0
            ? other.position.orientation + attackAngle_ : angleTo(other.position, me.position);
        const offset = self.swimming ? min(reach, moved(me.position, other.position)) : reach;
        const x = other.position.x + offset * cos(angle), y = other.position.y + offset * sin(angle);
        auto destination = Vector3(x, y, other.position.z);
        bool underwater;
        if (canSwim)
        {
            Vector3 submerged;
            underwater = world.swimmingTarget(destination, me.collisionHeight, submerged)
                || world.swimmingTarget(Vector3(other.position.x, other.position.y, other.position.z),
                    me.collisionHeight, submerged);
            if (underwater)
                destination = submerged;
        }
        if (waterOnly && !(self.swimming && underwater))
        {
            stopMoving(me, world);
            victimReachable = false;
            return;
        }
        if (!underwater)
        {
            const ground = world.groundHeight(x, y, other.position.z + 2, false);
            if (ground > -100_000)
                destination.z = ground;
        }
        chasedTo = other.position;
        if (canSwim && self.swimming != underwater)
        {
            victimReachable = launchShoreLeg(me, world, destination, chaseWalking) > 0;
            return;
        }
        const duration = launch(me, world, [Vector3.init, destination], chaseWalking, float.nan, true);
        if (!duration && underwater && !me.immobilized)
        {
            victimReachable = false;
            return;
        }
        // Does the way end within reach of it?
        const end = me.spline.finalDestination;
        const ex = end.x - other.position.x, ey = end.y - other.position.y;
        const ez = self.swimming ? end.z - other.position.z : 0.0f;
        const within = meleeReach(self, other);
        victimReachable = ex * ex + ey * ey + ez * ez <= within * within;
    }

    // -----------------------------------------------------------------------
    // Its spell list (`creature_spell_list`)
    // -----------------------------------------------------------------------

    private bool spellListPaused;
    private int[] spellListTimers; /// each spell's time until it is ready; empty out of a fight
    private uint spellListChosen;  /// its script's list instead of its template's (raid scripts); 0: its template's

    /// Its script's spell list from now (0: its template's again); the list's timers start afresh.
    /**
     * `unit`'s value of a unit condition's variable (`UnitCondition`), tested against `tested`; false: one not known
     * here, so its test holds. Known: 12 health percent, 13 mana percent, 17, 20 and 76 an aura of the spell tested
     * (helpful, harmful or either: any aura of it), 33 casting, 35 channelling, 37 the creature's own melee attackers
     * (those of its threat list in melee reach with it as their target), 39 the yards from the creature, 44 the
     * enemies the creature itself fights (its threat list).
     */
    package(dmangos.world.creatures) bool conditionVariable(Map world, UnitRef unit, uint variable, long tested, out long value)
    {
        import dmangos.world.objects.updatefields : UNIT_CHANNEL_SPELL;

        if (!unit)
            return false;
        switch (variable)
        {
        case 12: value = unit.healthPercent; return true;
        case 13: value = unit.manaPercent; return true;
        case 17, 20, 76: value = tested > 0 && unit.hasAuraOf(cast(uint) tested) ? tested : 0; return true;
        case 33: value = unit.castingSpell; return true;
        case 35:
            if (unit.fields is null)
                return false;
            value = unit.fields.get!UNIT_CHANNEL_SPELL != 0;
            return true;
        case 37:
            if (unit.creature !is me)
                return false;
            value = meleeAttackers(world);
            return true;
        case 39:
            const a = me.position, b = unit.position;
            value = cast(long) sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y) + (a.z - b.z) * (a.z - b.z));
            return true;
        case 44:
            if (unit.creature !is me)
                return false;
            value = threat.length;
            return true;
        default: return false;
        }
    }

    /// Those of its threat list alive, in melee reach of it and with it as their target.
    private uint meleeAttackers(Map world)
    {
        import dmangos.world.objects.updatefields : UNIT_FIELD_TARGET;

        const mine = UnitRef.of(me, world).fighter;
        uint n;
        foreach (guid; threat.byKey)
            if (auto unit = world.unit(guid))
                if (unit.alive && unit.fields !is null && unit.fields.get!UNIT_FIELD_TARGET == me.guid
                        && canReachWithMelee(unit.fighter, mine))
                    ++n;
        return n;
    }

    /// Whether its spell's enemy counts hold (`EnemyCount`): each the living enemies of its threat list meeting a test.
    private bool enemiesHold(Map world, const ref SpellListEntry e)
    {
        bool all = true, any, counted;
        foreach (ref count; e.enemies)
        {
            if (!count.op)
                continue;
            uint n;
            foreach (guid; threat.byKey)
                if (auto unit = world.unit(guid))
                    if (unit.alive && count.unit.holds((v, t, out x) => conditionVariable(world, unit, v, t, x)))
                        ++n;
            const met = count.holds(n);
            counted = true;
            all &= met;
            any |= met;
        }
        return !counted || (e.anyEnemyCount ? any : all);
    }

    package void chooseSpellList(uint id)
    {
        if (id == spellListChosen)
            return;
        spellListChosen = id;
        spellListTimers = null;
    }

    /**
     * In a fight, the spells of its list come round on their timers: the ready ones with no probability
     * first, in order, else one by their probabilities; each at its target (`creature_spell_targeting`),
     * then again after its repeat time. A spell is used at all in a fight by its availability.
     */
    private void spellListTick(Map world, int diff)
    {
        import std.random : uniform;

        const listId = spellListChosen ? spellListChosen : me.template_.spellList;
        if (lore is null || listId == 0 || castingNow || !victim || me.petOwner)
            return;
        const list = lore.spellList(listId);
        if (list.length == 0)
            return;
        int span(uint low, uint high)
        {
            return cast(int)(high > low ? uniform!"[]"(low, high, world.random) : low);
        }
        if (spellListTimers.length != list.length)
        {
            spellListTimers = new int[list.length];
            foreach (i, ref e; list)
                spellListTimers[i] = e.availability >= 100 || uniform(0, 100, world.random) < e.availability
                    ? span(e.initialMin, e.initialMax) : int.max;
            // A ranged main attack: it keeps its distance to cast it.
            foreach (ref e; list)
                if (e.flags & 2)
                    if (const info = lore.spellInfo(e.spell))
                    {
                        import dmangos.world.spells.casting : range;

                        const r = range(*info, lore.clientData)[1];
                        if (r > 5)
                            scriptRangedMode(true, r - 2);
                    }
        }
        foreach (ref t; spellListTimers)
            if (t != int.max)
                t -= diff;
        if (spellListPaused)
            return;
        bool ready(size_t i, const ref SpellListEntry e)
        {
            return spellListTimers[i] <= 0
                && (!e.worldStateExpression || lore.worldStateExpressionMet(world, e.worldStateExpression))
                && e.self.holds((v, t, out x) => conditionVariable(world, UnitRef.of(me, world), v, t, x))
                && e.target.holds((v, t, out x) => conditionVariable(world, world.unit(victim), v, t, x))
                && enemiesHold(world, e);
        }

        size_t pick = size_t.max;
        uint total;
        foreach (i, ref e; list)
            if (ready(i, e))
            {
                if (e.probability == 0)
                {
                    pick = i;
                    break;
                }
                total += e.probability;
            }
        if (pick == size_t.max && total)
        {
            uint roll = uniform(0, total, world.random);
            foreach (i, ref e; list)
                if (e.probability && ready(i, e))
                {
                    if (roll < e.probability)
                    {
                        pick = i;
                        break;
                    }
                    roll -= e.probability;
                }
        }
        if (pick == size_t.max)
            return;
        const e = list[pick];
        const spell = lore.spellInfo(e.spell);
        const target = spellListTarget(e.targetId, world);
        if (spell is null || target == 0)
        {
            spellListTimers[pick] = 1000; // no one to cast it at now: try again in a second
            return;
        }
        spellListTimers[pick] = castSpell(spell, target, 0) ? span(e.repeatMin, e.repeatMax) : 500;
    }

    package(dmangos.world) bool testCombatSpell(Map world, const ref SpellListEntry row)
    {
        if (lore is null || !me.alive)
            return false;
        world_ = world;
        const target = spellListTarget(row.targetId, world);
        return target != 0 && castSpell(lore.spellInfo(row.spell), target, 0);
    }

    /// The target `creature_spell_targeting` row `id` names for it now; 0 if none.
    private ulong spellListTarget(int id, Map world)
    {
        import std.random : uniform;

        switch (id)
        {
        case 0, 2, 3, 5: // none (the spell picks), self, and its own dispels and buffs
            return me.guid;
        case 1, 103, 104: // its victim (an area spell's, with someone there)
            return victim;
        case 7: // its victim, if not alone
            return threat.length > 1 ? victim : 0;
        case 4, 6: // a friend other than itself
            foreach (c; world.creaturesNear(me.position, 30))
                if (c !is me && c.alive && !c.petOwner && c.factionTemplate is me.factionTemplate)
                    return c.guid;
            return 0;
        case 200: .. case 207: // a friend missing a share of its health (itself too, for some)
        {
            static immutable uint[8] missing = [10, 50, 90, 10, 50, 90, 25, 25];
            static immutable bool[8] withSelf = [true, true, true, false, false, false, true, false];
            const share = missing[id - 200];
            ulong best;
            float lowest = 101;
            void consider(Creature c)
            {
                const most = c.values.get!UNIT_FIELD_MAXHEALTH;
                if (!c.alive || most == 0)
                    return;
                const pct = 100.0f * c.values.get!UNIT_FIELD_HEALTH / most;
                if (pct <= 100 - share && pct < lowest)
                {
                    lowest = pct;
                    best = c.guid;
                }
            }
            if (withSelf[id - 200])
                consider(me);
            foreach (c; world.creaturesNear(me.position, 40))
                if (c !is me && !c.petOwner && c.factionTemplate is me.factionTemplate)
                    consider(c);
            return best;
        }
        default: // attacks: a player it fights, at random (not its victim, for the "non-tank" ones, if it can)
        {
            const nonTank = id == 101 || id == 108 || id == 110 || id == 120;
            ulong[] players;
            foreach (guid, _; threat)
                if (auto who = combatTarget(world, guid))
                    if ((who.kind == UnitKind.player || who.replica !is null && who.replica.fields.type == TypeId.player)
                        && who.alive && (!nonTank || guid != victim))
                        players ~= guid;
            if (players.length == 0)
                return nonTank ? victim : 0;
            return players[uniform(0, players.length, world.random)];
        }
        }
    }

    /// It parried a swing: its own comes sooner (`combat.parryHasted`), unless its template says it never does
    /// (`CREATURE_EXTRA_FLAG_NO_PARRY_HASTEN`).
    package(dmangos.world) void parried()
    {
        import dmangos.world.combat : parryHasted;

        if (me.template_.extraFlags & CreatureExtraFlag.noParryHasten)
            return;
        // The hand that swings next comes sooner (CMaNGOS's `DealMeleeDamage`: the off hand, if it is the nearer).
        if (me.hasOffhandWeapon && offAttackTimer < attackTimer)
        {
            if (offAttackTimer > 0)
                offAttackTimer = parryHasted(offAttackTimer, me.values.get!UNIT_FIELD_BASEATTACKTIME(1));
        }
        else if (attackTimer > 0)
            attackTimer = parryHasted(attackTimer, me.values.get!UNIT_FIELD_BASEATTACKTIME);
    }

    /**
     * A creature's melee: a swing of each hand whenever it is ready and can. With an off hand
     * (`Creature.hasOffhandWeapon`) the two keep 200 ms apart, as CMaNGOS's `UpdateMeleeAttackingState` keeps them
     * (`ATTACK_DISPLAY_DELAY`): a hand about to swing as the other does waits that long.
     */
    void meleeAttackIfReady(UnitRef target, Map world)
    {
        import dmangos.world.combat : AttackType;

        enum displayDelay = 200;
        if (!meleeAttacking || !meleeEnabled || (me.values.get!UNIT_FIELD_FLAGS & UnitFlags.pacified))
            return;
        const offHand = me.hasOffhandWeapon;
        if (attackTimer && !(offHand && !offAttackTimer))
            return;
        if (!creatureSwingInReach(me.fighter, target.fighter))
        {
            // Delaying a weapon that is not ready would make it ready sooner.
            if (!attackTimer)
                attackTimer = 100;
            if (offHand && !offAttackTimer)
                offAttackTimer = 100;
            return;
        }
        if (!attackTimer)
        {
            if (offHand && offAttackTimer < displayDelay)
                offAttackTimer = displayDelay;
            attackTimer = me.values.get!UNIT_FIELD_BASEATTACKTIME;
            if (!swingSpell(target))
            {
                swing(target, world, AttackType.mainHand);
                // The extra swings it is owed (Thrash, Sword Specialization: `SPELL_EFFECT_ADD_EXTRA_ATTACKS`), at
                // once; they give no more of them (CMaNGOS's `DoExtraAttacks`).
                for (; extraAttacks && target.alive && me.alive; --extraAttacks)
                {
                    extraSwing = true;
                    scope (exit)
                        extraSwing = false;
                    swing(target, world, AttackType.mainHand);
                }
            }
        }
        if (offHand && !offAttackTimer && target.alive && me.alive)
        {
            if (attackTimer < displayDelay)
                attackTimer = displayDelay;
            offAttackTimer = me.values.get!UNIT_FIELD_BASEATTACKTIME(1);
            swing(target, world, AttackType.offHand);
        }
    }

    package(dmangos.world) ubyte extraAttacks; /// swings owed (`SPELL_EFFECT_ADD_EXTRA_ATTACKS`)
    private bool extraSwing;    /// one of them being swung

    /// One swing at `target`, of its main hand or its off hand.
    private void swing(UnitRef target, Map world, AttackType hand)
    {
        if (target.replica !is null)
        {
            if (auto map = remoteMeleeMap(world))
                map.remoteCreatureSwing(me, target, 0, 0, 1, false, hand == AttackType.offHand);
            return;
        }
        const self = me.fighter, other = target.fighter;
        auto d = calculateMeleeDamage(self, other, hand, world.random);
        if ((d.absorbed = target.absorb(d.school, d.damage, me.guid)) != 0)
            d.hitInfo |= HitInfo.absorb;
        world.sendToObservers(me.guid, attackerStateUpdate(d));
        if (d.damage)
            triggerCombatTimer(); // direct damage either way
        target.meleeHitBy(me.guid, d);
        swingEffects(target, d.outcome, d.damage);
    }

    /// The target's node applied our swing and returned its result.
    package(dmangos.world) void remoteSwingFinished(UnitRef target, MeleeHitOutcome outcome, uint damage, bool killed)
    {
        if (inCombat_ && damage)
            triggerCombatTimer();
        swingEffects(target, outcome, damage, killed);
    }

    private void swingEffects(UnitRef target, MeleeHitOutcome outcome, uint damage, bool killed = false)
    {
        import dmangos.world.spells.aurahandlers : ProcFlag;
        import dmangos.world.spells.procs : procExOfSwing, ProcHit;

        procAuras(ProcFlag.dealMeleeSwing, target, ProcHit(null, procExOfSwing(outcome), damage, 0, damage != 0));
        if (target.replica is null)
            killed = !target.alive;
        if (killed && script !is null)
            script.killed(this, target.combatGuid); // `KilledUnit`
        if (killed)
            raiseScript(KilledUnit(EntityRef(target.combatGuid)));
    }

    /**
     * Evading: stops fighting, forgets its threat list, and runs back
     * to where the fight began, evading every attack on the way.
     */
    void enterEvadeMode(Map world)
    {
        const wasFighting = inCombat_;
        if (auto map = cast(imported!"dmangos.world.core.map".Map) world)
            map.trackCreatureCombat(me, false);
        world_ = world;
        spellListTimers = null; // its list's timers start again in its next fight
        if (rootedForFight)
        {
            me.scriptRooted = false;
            rootedForFight = false;
        }
        scope (exit)
            if (wasFighting)
                world.linked(me, LinkEvent.evade, 0);
        interruptCast();
        nextSwing = null;
        if (fleeTimer > 0)
        {
            fleeTimer = 0;
            critterFleeing = false;
            me.values.set!UNIT_FIELD_FLAGS(me.values.get!UNIT_FIELD_FLAGS & ~UnitFlags.fleeing);
        }
        combatMovement_ = true;
        rangedMode_ = rangedModeSet;
        attackDistance_ = attackAngle_ = 0; // its script's chase distance is for one fight
        meleeStop(world);
        foreach (guid, _; threat)
            notifyRemoved(guid, world);
        threat = null;
        remoteThreat = null;
        showThreat(world);
        victim = 0;
        inCombat_ = false;
        unreachableTimer = 0;
        victimReachable = true;
        suppressed = null;
        me.setLootRecipient(0, 0); // its loot is nobody's any more
        calledAssistance = false;  // the next fight calls again
        assistanceReceivers = null;
        assistanceTimer = 0;
        me.values.set!UNIT_FIELD_TARGET(0UL);
        me.values.set!UNIT_FIELD_FLAGS(me.values.get!UNIT_FIELD_FLAGS & ~UnitFlags.inCombat);
        removeAurasOnEvade(world);
        if (script !is null)
            script.evaded(this);
        raiseScript(Evaded());
        if (wasFighting && lore !is null && me.instanceId)
            lore.dungeonFight(me.instanceId, EntityRef(me.guid), EntityRef.init);
        world.flushCreature(me);
        evadingHome = true;
        regenTimer = 0;
        if (!launchEvadePath(world))
            reachedHome(world);
    }

    private bool launchEvadePath(Map world)
    {
        me.refreshSwimming(world);
        const home = combatStart;
        bool underwater;
        const target = habitatDestination(me, world, Vector3(home.x, home.y, home.z), underwater);
        const vertical = underwater || me.movement.has(MovementFlags.swimming);
        if (moved(me.position, Position(target.x, target.y, target.z), vertical) < 0.1f)
            return false;
        const step = launchHabitatPath(me, world, target, underwater, false, home.orientation);
        evadingAcrossShore = step.continues;
        return step.duration != 0;
    }

    /**
     * Evading, it loses its auras (CMaNGOS's `RemoveAllAurasOnEvade`): its enemies' debuffs and damage over time
     * and its own buffs, but not its passives (`senses.removedOnEvade`). Its health comes back as it does
     * out of combat, a third every five seconds, from the moment it turns for home.
     */
    void removeAurasOnEvade(Map world)
    {
        import dmangos.world.creatures.senses : removedOnEvade;

        foreach (aura; me.auras.list.dup)
            if (aura.spell !is null && removedOnEvade(*aura.spell))
                me.loseAura(aura, world);
    }

    /// Back home; it moves as before the fight.
    void reachedHome(Map world)
    {
        evadingHome = false;
        evadingAcrossShore = false;
        world_ = world;
        if (script !is null)
            script.reachedHome(this);
        raiseScript(Reset());
        if (outOfCombat !is null)
        {
            me.generator = outOfCombat;
            outOfCombat = null;
            me.generator.initialize(me, world);
        }
    }

    /// A hunter pet's focus: every 4 s, in combat or not, 24 (6 a second), and its auras' (`MOD_POWER_REGEN`, as five
    /// seconds' worth; `MOD_POWER_REGEN_PERCENT`). CMaNGOS-classic's `Pet::RegenerateAll` and `RegeneratePower`: no 1.12
    /// source gives the rate (docs/RULES-AUDIT.md, the owner's choice).
    package(dmangos.world) void regenerateFocus(Map world, int diff)
    {
        enum int focusInterval = 4000, focusPerInterval = 24, focusPower = 2;
        const focus = me.values.get!UNIT_FIELD_POWER1(focusPower), maxFocus = me.values.get!UNIT_FIELD_MAXPOWER1(focusPower);
        if (!me.petOwner || maxFocus == 0 || focus >= maxFocus)
        {
            focusTimer = 0;
            return;
        }
        focusTimer += diff;
        if (focusTimer < focusInterval)
            return;
        focusTimer -= focusInterval;
        float added = focusPerInterval + me.auras.totalByMisc(AuraType.modPowerRegen, focusPower) / 5.0f * 4;
        added *= (me.auras.totalByMisc(AuraType.modPowerRegenPercent, focusPower) + 100) / 100.0f;
        const now = focus + (added > 0 ? cast(uint) added : 0);
        me.values.set!UNIT_FIELD_POWER1(focusPower, now > maxFocus ? maxFocus : now);
        world.flushCreature(me);
    }

    /// Regeneration: a third of its health every five seconds out of combat.
    /**
     * Every five seconds (CMaNGOS's `Creature::RegenerateAll`): out of combat a third of its health and of its mana;
     * in combat no health, and a twentieth of its mana unless it spent mana in the last five seconds (CMaNGOS's
     * `RegeneratePower` for a creature without intellect: a caster keeps casting through a long fight).
     */
    void regenerate(Map world, int diff)
    {
        const health = me.values.get!UNIT_FIELD_HEALTH, maximum = me.values.get!UNIT_FIELD_MAXHEALTH;
        const mana = me.values.get!UNIT_FIELD_POWER1, maxMana = me.values.get!UNIT_FIELD_MAXPOWER1;
        const flags = me.template_.regenerateStats;
        const healthComes = !inCombat_ && health < maximum && (flags & 2);
        const manaComes = mana < maxMana && (flags & 8) && (!inCombat_ || manaUsedAgo >= regenInterval);
        if (!healthComes && !manaComes)
            return;
        regenTimer += diff;
        if (regenTimer < regenInterval)
            return;
        regenTimer -= regenInterval;
        if (healthComes)
        {
            const added = health + maximum / 3;
            me.values.set!UNIT_FIELD_HEALTH(added > maximum ? maximum : added);
        }
        if (manaComes)
        {
            const addedMana = mana + (inCombat_ ? maxMana / 20 : maxMana / 3);
            me.values.set!UNIT_FIELD_POWER1(addedMana > maxMana ? maxMana : addedMana);
        }
        world.flushCreature(me);
    }

    static float angleTo(Position from, Position to)
    {
        import std.math : PI;

        const a = atan2(to.y - from.y, to.x - from.x);
        return a < 0 ? a + 2 * PI : a;
    }

    static float moved(Position a, Position b, bool vertical = false)
    {
        const dx = a.x - b.x, dy = a.y - b.y;
        const dz = vertical ? a.z - b.z : 0.0f;
        return sqrt(dx * dx + dy * dy + dz * dz);
    }
}

/// `SPELL_ATTR_EX_NO_THREAT`, `SPELL_ATTR_EX2_NO_INITIAL_THREAT`: spells that anger nobody.
enum uint spellAttrExNoThreat = 0x00000400, spellAttrEx2NoInitialThreat = 0x00400000;

/**
 * Threat from helping (CMaNGOS's `HostileRefManager::threatAssist`): `helper` healed `amount` of `helped`'s
 * health (or buffed it: no amount). Each of the creatures fighting `helped` (`fightingHelped`) that may attack
 * the helper and is not held (stunned, fleeing, confused) takes the helper into its fight, with half the heal
 * shared out among them as threat (`assistThreatEach`). A spell with `SPELL_ATTR_EX_NO_THREAT` or
 * `SPELL_ATTR_EX2_NO_INITIAL_THREAT` angers no one.
 */
bool assistThreat(Map world, const(ulong)[] fightingHelped, UnitRef helper, uint amount,
    const ref SpellInfo spell, const Relating* remote = null, float share = 0.5f)
{
    import dmangos.world.combat.relations : canAttack;

    if (!helper || fightingHelped.length == 0 || spell.attributesEx & spellAttrExNoThreat
            || spell.attributesEx2 & spellAttrEx2NoInitialThreat)
        return false;
    Creature[] angered;
    foreach (guid; fightingHelped)
    {
        auto c = world.creatureAt(guid);
        if (c is null || !c.alive || c.ai is null || !c.ai.inCombat || c.ai.runningHome || c.guid == helper.combatGuid)
            continue;
        if (c.values.get!UNIT_FIELD_FLAGS & (UnitFlags.stunned | UnitFlags.fleeing | UnitFlags.confused))
            continue;
        if (canAttack(c.ai.relatingOf, remote is null ? helper.relating : *remote, c.client))
            angered ~= c;
    }
    const each = assistThreatEach(amount, angered.length, share);
    foreach (c; angered)
    {
        if (remote is null)
            c.ai.addThreat(helper, each);
        else
            c.ai.addRemoteThreat(helper.combatGuid, each);
        world.wake(c.guid);
    }
    return angered.length != 0;
}

/// Each creature's threat from a heal of `amount` shared among `creatures`: half the heal (`share`), divided.
float assistThreatEach(uint amount, size_t creatures, float share = 0.5f) pure nothrow @nogc @safe
{
    return creatures ? amount * share / creatures : 0;
}

unittest
{
    assert(assistThreatEach(1000, 2) == 250, "half of it, shared by two");
    assert(assistThreatEach(1000, 1) == 500);
    assert(assistThreatEach(0, 3) == 0, "a buff: in the fight, without threat");
    assert(assistThreatEach(100, 0) == 0);
}

/// Whether a faction template has no enemies and no friends: neutral to everyone.
bool isNeutralToAll(const ref FactionTemplateEntry t) pure nothrow @nogc @safe
{
    foreach (f; t.enemyFactions)
        if (f != 0)
            return false;
    return t.enemyGroupMask == 0 && t.friendGroupMask == 0;
}

import dmangos.world.data.clientdata : FactionTemplateEntry;

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

/**
 * A creature attacked fights back: it attacks the player, chases and hits it, and the player is in
 * combat while it does; when the player is gone it evades home and gets its health back. A hostile
 * creature attacks on sight a player who comes within its aggro radius.
 */
unittest
{
    import core.time : MonoTime, msecs, seconds;
    import std.algorithm.searching : canFind;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : factionTemplateFormat;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.character.teleport : moveTo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    anduin.read();
    const innkeeper = makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn);
    auto map = context.map(0);
    auto keeper = cast(Creature) map.findObject(innkeeper);
    keeper.values.set!UNIT_FIELD_LEVEL(1u);
    keeper.values.set!UNIT_FIELD_MINDAMAGE(2.0f);
    keeper.values.set!UNIT_FIELD_MAXDAMAGE(3.0f);
    keeper.values.set!UNIT_FIELD_MAXHEALTH(500u);
    keeper.values.set!UNIT_FIELD_HEALTH(500u);
    const myGuid = anduin.session.character.guid;

    void tick(int ms)
    {
        now += ms.msecs;
        anduin.session.update(ms.msecs);
        map.update(ms.msecs);
    }

    // Attacked, it attacks back at once.
    anduin.write(Opcode.CMSG_ATTACKSWING, ClientGuid(innkeeper));
    anduin.read();
    tick(50);
    assert(keeper.ai.inCombat && keeper.ai.currentVictim == myGuid && keeper.ai.threatOf(myGuid) >= 0);
    assert(keeper.values.get!UNIT_FIELD_TARGET == myGuid);
    const healthBefore = anduin.session.character.values.get!UNIT_FIELD_HEALTH;
    ushort[] seen;
    foreach (_; 0 .. 40)
    {
        tick(500);
        seen ~= opcodesOf(anduin.read());
    }
    assert(seen.canFind(Opcode.SMSG_AI_REACTION) && seen.canFind(Opcode.SMSG_ATTACKSTART));
    assert(anduin.session.character.values.get!UNIT_FIELD_HEALTH < healthBefore, "its swings land on the player");
    assert(anduin.session.character.values.get!UNIT_FIELD_FLAGS & UnitFlags.inCombat);

    // Every swing it takes is threat.
    assert(keeper.ai.threatOf(myGuid) > 0);

    // The player stops and leaves: nobody is left in its threat list, so it evades home and heals.
    anduin.write(Opcode.CMSG_ATTACKSTOP, null);
    anduin.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    anduin.read();
    tick(30_000);
    assert(!keeper.ai.inCombat && keeper.values.get!UNIT_FIELD_TARGET == 0);
    foreach (_; 0 .. 40)
        map.update(500.msecs);
    assert(!keeper.ai.evading && keeper.values.get!UNIT_FIELD_HEALTH == 500, "home, and whole again");

    // A hostile creature notices a player that moves within its aggro radius, and attacks.
    enum uint players = 1, monsters = 8;
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    jaina.read();
    const humans = jaina.session.character.values.get!UNIT_FIELD_FACTIONTEMPLATE;
    context.client.factionTemplates = typeof(context.client.factionTemplates).parse(buildDbc(factionTemplateFormat,
        [[humans, 1, 0, players | 2, 2, monsters, 0, 0, 0, 0, 0, 0, 0, 0], [14u, 14, 0, monsters, 0, players, 0, 0, 0,
        0, 0, 0, 0, 0]]), "FactionTemplate.dbc");
    keeper.factionTemplate = context.client.factionTemplates.lookup(14);
    context.data.creatureTemplates.edit(creatureInnkeeper).detection = 20;
    jaina.write(Opcode.MSG_MOVE_HEARTBEAT, moveTo(Position(-8949.5f, -132, 83.53f, 1.97f)));
    assert(keeper.ai.inCombat && keeper.ai.currentVictim == jaina.session.character.guid, "attacked on sight");
}

/// Attacked, a creature calls its allies near it for help; they come a moment and a half later.
unittest
{
    import core.time : MonoTime, msecs;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : factionTemplateFormat;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    anduin.read();
    auto map = context.map(0);
    auto keeper = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    auto trainer = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureTrainer, trainerSpawn));
    assert(keeper !is null && trainer !is null);

    // Both monsters of one faction, three yards apart; the trainer would not notice the player itself.
    enum uint players = 1, monsters = 8;
    const humans = anduin.session.character.values.get!UNIT_FIELD_FACTIONTEMPLATE;
    context.client.factionTemplates = typeof(context.client.factionTemplates).parse(buildDbc(factionTemplateFormat,
        [[humans, 1, 0, players | 2, 2, monsters, 0, 0, 0, 0, 0, 0, 0, 0], [14u, 14, 1, monsters, monsters, players, 0, 0,
        0, 0, 0, 0, 0, 0]]), "FactionTemplate.dbc"); // monsters that answer a call for help (as faction 16 does)
    foreach (c; [keeper, trainer])
    {
        c.factionTemplate = context.client.factionTemplates.lookup(14);
        c.values.set!UNIT_FIELD_MAXHEALTH(500u);
        c.values.set!UNIT_FIELD_HEALTH(500u);
    }
    context.data.creatureTemplates.edit(creatureTrainer).detection = 0;
    trainer.movement.position = Position(-8951, -127, 83.5f, 0);

    void tick(int ms)
    {
        now += ms.msecs;
        anduin.session.update(ms.msecs);
        map.update(ms.msecs);
    }

    anduin.write(Opcode.CMSG_ATTACKSWING, ClientGuid(keeper.guid));
    tick(50);
    assert(keeper.ai.inCombat && !trainer.ai.inCombat, "the call takes a moment");
    foreach (_; 0 .. 4)
        tick(500);
    assert(trainer.ai.inCombat && trainer.ai.currentVictim == anduin.session.character.guid, "the ally came");
}

/**
 * A victim it cannot reach (its way ends out of reach): it evades every attack meanwhile, and after
 * 10 s goes home, its only enemy left be. Reachable, it fights as before.
 */
unittest
{
    import core.time : MonoTime, msecs;
    import dmangos.vmap.math : Vector3;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    // A few yards from the innkeeper: out of its melee reach, so it sets off towards the player.
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    anduin.read();
    const innkeeper = makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn);
    auto map = context.map(0);
    auto keeper = cast(Creature) map.findObject(innkeeper);
    keeper.values.set!UNIT_FIELD_LEVEL(1u);
    keeper.values.set!UNIT_FIELD_MAXHEALTH(500u);
    keeper.values.set!UNIT_FIELD_HEALTH(500u);
    auto me = anduin.session.inWorld;

    void tick(int ms)
    {
        now += ms.msecs;
        anduin.session.update(ms.msecs);
        map.update(ms.msecs);
    }

    // The fight starts in reach; then the player stands 8 yards off, where no way leads.
    anduin.write(Opcode.CMSG_ATTACKSWING, ClientGuid(innkeeper));
    anduin.read();
    tick(50);
    assert(keeper.ai.inCombat);
    const at = keeper.position;
    me.player.movement.position = Position(at.x + 8, at.y, at.z, 0);
    map.relocated(me);
    // (A cliff in between: the way leads along it, never nearer.)
    map.testPaths = (Vector3 from, Vector3 to) => [from, Vector3(from.x, from.y + 2, from.z)];
    tick(100);
    tick(100);
    assert(keeper.ai.inCombat && keeper.ai.evading, "out of reach: it evades");
    assert(!keeper.ai.runningHome, "but fights on for now");
    foreach (_; 0 .. 95)
        tick(100);
    assert(keeper.ai.inCombat, "still trying after 9.5 s");
    foreach (_; 0 .. 10)
        tick(100);
    assert(!keeper.ai.inCombat && keeper.ai.threatList.length == 0, "after 10 s: it gave up, for home");

    // A way that reaches: it fights, and does not evade.
    foreach (_; 0 .. 300)
        tick(100);
    assert(!keeper.ai.evading, "home again");
    map.testPaths = null;
    const there = keeper.position;
    me.player.movement.position = Position(there.x + 1, there.y, there.z, 3.14159f); // facing it
    map.relocated(me);
    anduin.write(Opcode.CMSG_ATTACKSWING, ClientGuid(innkeeper));
    anduin.read();
    tick(100);
    tick(100);
    assert(keeper.ai.inCombat && !keeper.ai.evading, "in reach: a fight as ever");
}

/// A creature's mana comes back in combat too, a twentieth every five seconds, and a third out of it (CMaNGOS's
/// `RegeneratePower`): a caster keeps casting through a long fight.
unittest
{
    import core.time : MonoTime;
    import std.format : format;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    anduin.read();
    auto map = context.map(0);
    auto keeper = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    context.data.creatureTemplates.edit(creatureInnkeeper).regenerateStats |= 8; // its mana regenerates
    keeper.values.set!UNIT_FIELD_MAXPOWER1(1000u);
    keeper.values.set!UNIT_FIELD_POWER1(0u);
    keeper.ai.attackedBy(anduin.session.inWorld.unit, map);
    assert(keeper.ai.inCombat);
    keeper.ai.regenerate(map, 5000);
    assert(keeper.values.get!UNIT_FIELD_POWER1 == 50, format!"a twentieth in combat: %s"(keeper.values.get!UNIT_FIELD_POWER1));
    keeper.ai.manaUsedAgo = 0; // it spent mana: five seconds without
    keeper.ai.regenerate(map, 5000);
    assert(keeper.values.get!UNIT_FIELD_POWER1 == 50, "none within five seconds of spending");
    keeper.ai.manaUsedAgo = 5000;
    keeper.ai.enterEvadeMode(map);
    keeper.ai.regenerate(map, 5000);
    assert(keeper.values.get!UNIT_FIELD_POWER1 == 50 + 333, format!"a third out of it: %s"(keeper.values.get!UNIT_FIELD_POWER1));
}
