/**
 * Melee from the player's side: the client's requests (`CMSG_ATTACKSWING`, `CMSG_ATTACKSTOP`,
 * `CMSG_SETSHEATHED`) and the player's half of melee: starting and stopping an attack, the swing
 * loop, and a swing's damage, mixed into `dmangos.world.character.Character`. The formulas are in
 * `dmangos.world.combat`.
 *
 * Players fight creatures this node simulates, which fight back (`dmangos.world.creatures.ai`), and
 * each other in duels. Damage goes through `dmangos.world.combat.unit.dealDamage`, the rules every unit
 * shares; `takeBlow` is the player's side of it.
 */
module dmangos.world.combat.combathandlers;

import dmangos.world.data.clientdata : isArenaMap;
import std.typecons : Flag, No, Yes;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.chat : ServerEmote;
import dmangos.protocol.combat : cancelCombat;
import dmangos.world.character.inventory : Item, ItemState;
import dmangos.world.combat.duelhandlers : DuelEnd;
import dmangos.world.combat.unit : intercepted, playerDeathAuras;
import dmangos.world.spells.foreverrules : keepsPoisonCharge, offHandRage;
import dmangos.world.spells.modifiers : SpellModOp;
import dmangos.world.creatures.creature : CreatureTemplate, staticFlag2NoSkillGains;


/// See the module documentation.
final class Melee
{
    import dmangos.world.spells.aurahandlers : PlayerAuras;
    import dmangos.world.instances.battlefield : Battlefield;
    import dmangos.world.spells.classspells : ClassRules;
    import dmangos.world.spells.crowdcontrol : CrowdControl;
    import dmangos.world.character.death : Death;
    import dmangos.world.combat.duelhandlers : Dueling;
    import dmangos.world.spells.effecthandlers : SpellEffects;
    import dmangos.world.gm.gmsession : GmSession;
    import dmangos.world.character.loothandlers : Looting;
    import dmangos.world.character.mounting : Mounting;
    import dmangos.world.creatures.pethandlers : Pets;
    import dmangos.world.combat.pvp : PvP;
    import dmangos.world.character.reputationhandlers : Reputations;
    import dmangos.world.spells.spellhandlers : Spells;
    import dmangos.world.character.roles : peer, PlayerSelf;
    import dmangos.world.social.group : GroupUpdate;
    import dmangos.protocol.unit : ServerStandStateUpdate;
    import core.time : Duration;
    import dmangos.world.character : Character;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.core.scriptworld : ScriptWorld;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.social.group : Groups;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private PlayerSelf me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        PlayerAuras auras;
        Battlefield battlefield;
        ClassRules classRules;
        CrowdControl crowdControl;
        Death death;
        Dueling dueling;
        SpellEffects effects;
        GmSession gmSession;
        Looting looting;
        Mounting mounting;
        Pets pets;
        PvP pvp;
        Reputations reputations;
        Spells spells;
    }

    // What it uses of the world, handed at construction.
    private WorldContext context;
    private WorldEnvironment env;
    private Groups groups;
    private ScriptWorld scripting;

    ///
    this(Character me, WorldContext context, WorldEnvironment env, Groups groups, ScriptWorld scripting)
    {
        this.me = me;
        this.character = me;
        this.context = context;
        this.env = env;
        this.groups = groups;
        this.scripting = scripting;
    }

    import dmangos.protocol.combat : ClientSetSheathed, attackStartPacket, attackStopPacket, attackSwingBadFacing, attackSwingCantAttack, attackSwingDeadTarget, attackSwingNotInRange, attackerStateUpdate;
    import core.time : MonoTime, msecs, seconds;
    import std.math : PI;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.world.combat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.core.defines : Power, UnitFlags;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.combat.relations : canAttack, canAttackNow, Relating;
    import dmangos.world.character.playercreate : NewSkill;
    import dmangos.world.session.inworld : ArrivalAction;
    import dmangos.protocol.updatefields;
    import dmangos.world.combat.unit : Blow, BlowKind, dealDamage, UnitKind, UnitRef;

    /// The shared map can contain players from other realms in the same battleground.
    package(dmangos.world) typeof(character) playerOnMap(ulong guid)
    {
        auto other = cast(typeof(character)) me.map.find(guid);
        return other !is null && other.state !is null && other.map is me.map ? other : null;
    }

    // -----------------------------------------------------------------------
    // The player as creatures and the rules of units see it (`dmangos.world.combat.unit`)
    // -----------------------------------------------------------------------

    /// How the relations see this player.
    package(dmangos.world) Relating relatingNow()
    {
        ref const v = me.state.values;
        if (crowdControl.npcCharmer)
            return Relating.nonPlayer(v.unitFlags, env.clientData.factionTemplates.lookup(v.factionTemplate), me.state.alive);
        Relating r = Relating(v.unitFlags,
            env.clientData.factionTemplates.lookup(v.factionTemplate), true, 1u << (me.state.race - 1),
            1u << (me.state.classId - 1), v.health > 0, v.get!PLAYER_DUEL_ARBITER,
            v.get!PLAYER_DUEL_TEAM, me.state.reputation, v.get!PLAYER_FLAGS);
        r.controller = me.state.guid;
        r.mounted = v.get!UNIT_FIELD_MOUNTDISPLAYID != 0;
        r.forced = &reputations.forcedReactions;
        r.flaggedFirst = env.settings.hardcore;
        return r;
    }

    /**
     * Damage dealt to the player (`dmangos.world.combat.unit.dealDamage`), from a creature, a player or
     * nothing, by a swing, a spell or an aura's tick. Unless it was a tick, a sitting player stands
     * up. A warrior gets rage from what hit it (a swing's damage before blocks; dodges, parries and
     * misses give none). A critical swing shows a wound. The player is in combat, its auras that
     * damage breaks end, and a creature's swing trains its defense. A duel's opponent never kills: a
     * blow that would leaves 1 health and ends the duel. At no health left it dies.
     */
    package(dmangos.world) void takeBlow(UnitRef attacker, uint damage, const Blow blow)
    {
        if (me.state is null || me.state.values.health == 0 || gmSession.godModeCheat)
            return;
        const swing = blow.kind == BlowKind.melee;
        if (swing && blow.melee.outcome == MeleeHitOutcome.evade)
            return;
        // Between players (a pet for its owner): the PvP flags (`dmangos.world.combat.pvp`).
        if (attacker.kind == UnitKind.player)
            pvp.pvpHitBy(attacker.session, attacker.session.pvp.isPvP);
        else if (attacker.kind == UnitKind.creature && attacker.creature.petOwner)
            pvp.pvpHitBy(playerOnMap(attacker.creature.petOwner),
                attacker.creature.values.hasAnyFlag!UNIT_FIELD_FLAGS(UnitFlags.pvp));
        else if (blow.remotePlayer)
            pvp.flagFromPvPHit(blow.remotePlayerPvP);
        // A player (or what one controls) attacking: the player's pet joins in, as against a creature that threatens
        // it (`threatAdded`), by its stance (audit 2026-12-01, R07).
        if (const by = responsiblePlayer(attacker))
            if (by != me.state.guid)
                pets.assistAgainst(attacker.combatGuid);
        if (blow.kind != BlowKind.periodic && me.state.values.getByte!UNIT_FIELD_BYTES_1(0) != 0)
        {
            me.state.values.setByte!UNIT_FIELD_BYTES_1(0, 0);
            me.deliver(imported!"dmangos.protocol.packet".packet(ServerStandStateUpdate(0)));
        }
        if (me.state.powerType == Power.rage)
        {
            const d = &blow.melee;
            if (!swing && damage)
                me.state.modifyPower(Power.rage, rageReward(me.state.level, damage, dealt: false));
            else if (swing && d.cleanDamage && d.outcome != MeleeHitOutcome.dodge
                && d.outcome != MeleeHitOutcome.parry && d.outcome != MeleeHitOutcome.miss)
                me.state.modifyPower(Power.rage, rageReward(me.state.level, d.cleanDamage, dealt: false));
        }
        if (swing && (blow.melee.hitInfo & HitInfo.criticalHit))
        {
            enum uint emoteWoundCritical = 34; // EMOTE_ONESHOT_WOUNDCRITICAL
            me.map.sendToWatchers(character, imported!"dmangos.protocol.packet".packet(ServerEmote(emoteWoundCritical, me.state.guid)), Yes.includeSelf);
        }
        if (!blow.suppressCombat)
            enterCombatFor(combatLinger);
        if (swing && attacker.kind == UnitKind.creature && !teachesNothing(attacker.creature.template_))
            updateCombatSkills(attacker.creature.template_.creatureType, AttackType.mainHand, defence: true);
        else if (swing && attacker.replica !is null)
            if (const template_ = attacker.replica.fields.get!OBJECT_FIELD_ENTRY in env.worldData.creatureTemplates)
                if (!teachesNothing(template_))
                    updateCombatSkills(template_.creatureType, AttackType.mainHand, defence: true);
        if (damage)
            auras.interrupt(0x2 | 0x01000000); // AURA_INTERRUPT_FLAG_DAMAGE, _NON_PERIODIC_DAMAGE
        const health = me.state.values.health;
        // The duel's last blow, by the opponent or what it controls (its pet, guardian or totem: audit 2026-12-01,
        // R11): the loser lives.
        if (damage >= health && dueling.duelingWith(responsiblePlayer(attacker)))
        {
            if (!dueling.toTheDeath)
            {
                me.flushPlayerChanges();
                return dueling.duelLost();
            }
            dueling.end(DuelEnd.won); // a Mak'gora: over, and the loser dies (for good, on Hardcore)
        }
        if (damage && damage >= health && classRules.spiritOfRedemption()) // a priest's last breath (Spirit of Redemption)
            return;
        const died = damage && damage >= health;
        if (damage)
            me.state.values.setHealth(died ? 0 : health - damage);
        me.flushPlayerChanges();
        if (auto group = groups.of(me.state.guid))
            group.updatePlayerOutOfRange(character, GroupUpdate.currentHealth | GroupUpdate.currentPower);
        if (died)
        {
            playerDeathAuras(character, me.map); // a Soul Shard, Improved Drain Soul
            // The player died: honor to the player who killed (or whose pet did), and its group.
            typeof(character) killer;
            if (attacker.kind == UnitKind.player)
                killer = attacker.session;
            else if (attacker.kind == UnitKind.creature && attacker.creature.petOwner)
                killer = playerOnMap(attacker.creature.petOwner);
            if (killer !is null && killer !is character)
            {
                // Patch 2.4.0: "If a player dies 50 times or more in a battleground, they will no longer be worth
                // honor for the remainder of that battle" (its deaths before this one)
                bool spent;
                static if (isTbc)
                    if (auto copy = battlefield.current())
                        if (const m = me.state.guid in copy.members)
                            spent = m.deaths >= 50;
                killer.honor.playerKilledByMe(character, spent);
                // A kill worth honor (not grey to its killer), as a creature's worth experience: the killer's auras
                // that proc on a kill (Improved Drain Soul's Soul Siphon: audit 2026-12-01, R09).
                import dmangos.world.character.experience : grayLevel;
                import dmangos.world.spells.aurahandlers : ProcFlag;

                if (me.state.level > grayLevel(killer.state.level))
                    killer.auras.procAuras(ProcFlag.kill, UnitRef.init);
            }
            if (auto copy = battlefield.current()) // the battleground counts the death and the kill
                copy.playerKilled(victim: me.state.guid,
                    killer: killer !is null && killer !is character ? killer.state.guid : blow.remotePlayer);
            // Gear wears by a tenth unless a player's side killed (the player, its pet, totem or guardian), nor in
            // a battleground (`Unit::DealDamage`: `!responsiblePlayer && !InBattleGround()`).
            const byPlayerSide = blow.remotePlayer != 0 || attacker.kind == UnitKind.player || (attacker.kind == UnitKind.creature
                && (attacker.creature.petOwner || attacker.creature.totemOwner || attacker.creature.guardianOwner));
            death.playerDied(!byPlayerSide && battlefield.current() is null ? Yes.byCreature : No.byCreature);
        }
    }

    /// See `UnitRef.threatAdded`: a creature fights this player; it is in combat while any does.
    package(dmangos.world) void addThreatener(ulong creature)
    {
        threatenedBy[creature] = true;
        enterCombatFor(combatLinger);
    }

    /// ditto
    public void threatRemoved(ulong creature)
    {
        threatenedBy.remove(creature);
    }

    /// The creatures that have this player in their threat list (whom healing it angers).
    package(dmangos.world) ulong[] threateners()
    {
        return threatenedBy.keys;
    }

package(dmangos.world):
    bool[ulong] threatenedBy;      // the creatures that have this player in their threat list

    /// In combat (`UNIT_FLAG_IN_COMBAT`) at least for `linger` more.
    package(dmangos.world) void enterCombatFor(Duration linger)
    {
        const until = env.now() + linger;
        if (until > combatUntil)
            combatUntil = until;
        if (!(me.state.values.unitFlags & UnitFlags.inCombat))
            me.state.values.addFlags!UNIT_FIELD_FLAGS(UnitFlags.inCombat);
    }

    /**
     * The player is killed, as far as there is death yet: it stops attacking, and the creatures
     * fighting it let it be. Releasing the spirit and coming back to life come with death proper; a
     * login brings it back with full health.
     */
    void playerKilled()
    {
        death.playerDied(Yes.byCreature);
    }
    package(dmangos.world) ulong attacking;       // the creature attacked
    bool meleeAttacking;           // swinging in melee (the client was sent `SMSG_ATTACKSTART`)
    uint[2] attackTimer;           // main hand, off hand: milliseconds until the next swing may go
    SwingError lastSwingError;     // the last swing error told: an error is told once until it changes
    MonoTime combatUntil;          // in combat (`UNIT_FLAG_IN_COMBAT`) until then

    /// How long a player stays in combat after its last swing.
    package(dmangos.world) enum combatLinger = 5.seconds;

    /// The client starts attacking its target.
    @Handles(Opcode.CMSG_ATTACKSWING, WorldState.inWorld)
    void handleAttackSwing(const ClientGuid request)
    {
        if (crowdControl.charmed)
            return;
        auto enemy = cast(Creature) me.map.findObject(request.guid);
        if (enemy is null)
        {
            // A player here (a duel's opponent, an enemy flagged for PvP)?
            auto other = playerOnMap(request.guid);
            if (other !is null && other !is character)
            {
                if (!canAttackNow(relatingNow, other.melee.relatingNow, env.clientData,
                    groups.sameGroup(me.state.guid, other.state.guid)))
                    return me.map.sendToWatchers(character, attackStopPacket(me.state.guid, other.state.guid,
                        No.dead), Yes.includeSelf);
                attackPlayer(other);
                lastSwingError = SwingError.none;
                return;
            }
            // Another node's creature: the fight is there.
            me.actAtReplica(request.guid, ArrivalAction(request.guid));
            return;
        }
        if (!canAttackNow(relatingNow, relatingOf(enemy), env.clientData))
        {
            // Stop the attack state at the client.
            me.map.sendToWatchers(character, attackStopPacket(me.state.guid, enemy.guid, No.dead), Yes.includeSelf);
            return;
        }
        attack(enemy);
        lastSwingError = SwingError.none; // each new attack shows its swing error again
    }

    /// The client stops attacking; it keeps swinging until an `SMSG_ATTACKSTOP` names it.
    @Handles(Opcode.CMSG_ATTACKSTOP, WorldState.inWorld)
    void handleAttackStop()
    {
        if (crowdControl.charmed)
            return;
        const meleeOn = meleeAttacking && attacking != 0;
        stop(Yes.clientInitiated);
        if (!meleeOn)
            me.map.sendToWatchers(character, attackStopPacket(me.state.guid, 0, No.dead), Yes.includeSelf);
    }

    /// The client draws or sheathes its weapons.
    @Handles(Opcode.CMSG_SETSHEATHED, WorldState.inWorld)
    void handleSetSheathed(const ClientSetSheathed request)
    {
        enum maxSheathState = 3;
        if (request.sheathed >= maxSheathState || !me.state.alive || crowdControl.outOfControl)
            return;
        me.state.values.setByte!UNIT_FIELD_BYTES_2(0, cast(ubyte) request.sheathed);
        me.flushPlayerChanges();
    }

    /// How the relations see a creature.
    Relating relatingOf(const Creature creature)
    {
        // As the creature's AI sees itself (its controlling player, if a pet), so that both sides agree.
        if (creature.ai !is null)
            return creature.ai.relatingOf();
        Relating r = Relating(creature.values.unitFlags,
            env.clientData.factionTemplates.lookup(creature.values.factionTemplate), false, 0, 0,
            creature.alive);
        r.playerOwned = creature.petOwner != 0 || creature.guardianOwner != 0;
        r.controller = creature.petOwner ? creature.petOwner : creature.guardianOwner;
        return r;
    }

    /// Attacks `victim` in melee; false if it cannot.
    bool attack(Creature victim)
    {
        if (!me.state.alive || !victim.alive || victim.ai.runningHome || mounting.mounted) // no melee mounted (`Unit::Attack`)
            return false;
        if (attacking)
        {
            if (attacking == victim.guid)
            {
                meleeAttackStart(victim);
                return true;
            }
            stop(No.clientInitiated, Yes.targetSwitch);
        }
        attacking = victim.guid;
        victim.attackers[me.state.guid] = true;
        // The off hand starts half a swing late.
        if (me.state.fighter.dualWield)
            attackTimer[AttackType.offHand] = me.state.stats.attackTime[AttackType.offHand] / 2;
        meleeAttackStart(victim);
        pets.assistAgainst(victim.guid); // the pet joins its owner's attack
        return true;
    }

    /// Starts swinging at `victim`, shown to everyone who sees the player (`SMSG_ATTACKSTART`).
    void meleeAttackStart(Creature victim)
    {
        meleeAttackStartAt(victim.guid);
    }

    /// ditto, by guid (a creature or a player)
    void meleeAttackStartAt(ulong victim)
    {
        if (meleeAttacking)
            return;
        auras.interrupt(0x00001000); // AURA_INTERRUPT_FLAG_ATTACKING
        meleeAttacking = true;
        me.map.sendToWatchers(character, attackStartPacket(me.state.guid, victim), Yes.includeSelf);
    }

    /// Attacks a player (a duel's opponent) in melee.
    package(dmangos.world) void attackPlayer(typeof(character) other)
    {
        if (!me.state.alive || mounting.mounted)
            return;
        if (attacking && attacking != other.state.guid)
            stop(No.clientInitiated, Yes.targetSwitch);
        attacking = other.state.guid;
        if (me.state.fighter.dualWield)
            attackTimer[AttackType.offHand] = me.state.stats.attackTime[AttackType.offHand] / 2;
        meleeAttackStartAt(other.state.guid);
    }

    /// It parried a swing: its own next one comes sooner (`combat.parryHasted`): the off hand's if that one is
    /// the nearer, else the main hand's.
    package void parried()
    {
        import dmangos.world.combat : parryHasted;

        const hand = me.state.fighter.dualWield && attackTimer[AttackType.offHand] < attackTimer[AttackType.mainHand]
            ? AttackType.offHand : AttackType.mainHand;
        attackTimer[hand] = parryHasted(attackTimer[hand], me.state.stats.attackTime[hand]);
    }

    /**
     * The rage (tenths) a warrior's swing earns: the damage it dealt over the level's rage conversion, times 7.5
     * (Kalgan's blue post, as the Classic Era simulators WarriorSim and ClassicSim have it; docs/FORMULAS.md
     * "Rage"). One dodged or parried earns rage too (patch 1.3.0: "Fixed a bug where rage was not being generated
     * when normal melee attacks were parried, dodged, and blocked"): three quarters of an average hit's, as
     * WarriorSim has it for a dodge (no Blizzard number found). A Forever realm's Dual Wield Specialization: an off
     * hand's more.
     */
    private uint swingRage(const MeleeDamage d, AttackType type)
    {
        const offHand = type == AttackType.offHand && env.settings.forever
            ? 1 + offHandRage(me.state.auras.list, env.clientData) / 100.0f : 1.0f;
        if (d.outcome == MeleeHitOutcome.dodge || d.outcome == MeleeHitOutcome.parry)
        {
            const average = (me.state.stats.damage[type].min + me.state.stats.damage[type].max) / 2;
            return cast(uint)(rageReward(me.state.level, cast(uint) average, dealt: true) * 3 / 4 * offHand);
        }
        static if (isTbc)
        {
            import dmangos.world.combat : rageSpeedFactor;
            // (and `MOD_RAGE_FROM_DAMAGE_DEALT`, 213, more of it: Unbridled Wrath's kin; CMaNGOS-tbc `RewardRage`)
            const more = 1 + me.state.auras.total(imported!"dmangos.world.spells.ids".AuraType.modRageFromDamageDealt) / 100.0f;
            return cast(uint)(rageReward(me.state.level, d.damage, dealt: true, rageSpeedFactor(me.state.stats.attackTime[type],
                type == AttackType.offHand, d.outcome == MeleeHitOutcome.crit)) * more);
        }
        else
            return cast(uint)(rageReward(me.state.level, d.damage, dealt: true) * offHand);
    }

    /// A melee swing at a player.
    void swingAtPlayer(typeof(character) other, AttackType type)
    {
        // A spell for the next swing (Heroic Strike) is cast instead of it, at a player as at a creature.
        if (type == AttackType.mainHand && spells.swingSpell(other.combatGuid))
            return;
        if (auto warrior = intercepted(me.map, UnitRef.of(other)).session)
            other = warrior; // (Intervene: the warrior takes it)
        auto attacker = me.state.fighter;
        attacker.queuedMeleeSpell = spells.nextSwing.active;
        if (isWotlk)
            attacker.crit += classRules.masterPoisoned(UnitRef.of(other));
        auto d = calculateMeleeDamage(attacker, other.state.fighter, type, me.map.random);
        if ((d.absorbed = other.auras.absorbIncoming(d.school, d.damage, me.state.guid)) != 0)
            d.hitInfo |= HitInfo.absorb;
        me.map.sendToWatchers(character, attackerStateUpdate(d, other.state.values.health), Yes.includeSelf);
        enterCombatFor(combatLinger);
        if (me.state.powerType == Power.rage && type != AttackType.ranged)
            me.state.modifyPower(Power.rage, swingRage(d, type));
        me.flushPlayerChanges();
        dealDamage(me.unit, other.unit, d.damage, Blow.swing(d));
        if (d.damage && other.state !is null && other.state.alive)
        {
            import dmangos.world.spells.aurahandlers : ProcFlag;

            // The weapon's combat spells (poisons, Crusader) on a player as on a creature (audit 2026-12-01, F1).
            castItemCombatSpells(other.unit, type);
            if (other.state !is null && other.state.alive)
                swingProcs(other.unit, d, type);
        }
    }

    /// A swing of `hand` hit `victim` (`d`): this player's procs on it (a crit's too), and what its victim's auras do.
    private void swingProcs(UnitRef victim, const ref MeleeDamage d, AttackType hand)
    {
        import dmangos.world.spells.aurahandlers : ProcFlag;
        import dmangos.world.spells.procs : ProcHit, procExOfSwing;

        const hit = ProcHit(null, procExOfSwing(d.outcome), d.damage, cast(ubyte) hand);
        auras.procAuras(ProcFlag.dealMeleeSwing | (hand == AttackType.offHand ? ProcFlag.dealOffHandHit : 0), victim, hit);
        if (victim.alive)
            classRules.victimAuraProcs(victim, ProcFlag.dealMeleeSwing, hit);
    }

    /**
     * Stops attacking. Unless the client asked, it is told to stop swinging
     * (`SMSG_CANCEL_COMBAT`); `targetSwitch` is set when another target follows at once.
     */
    package(dmangos.world) void stop(Flag!"clientInitiated" clientInitiated,
        Flag!"targetSwitch" targetSwitch = No.targetSwitch)
    {
        if (me.state is null)
            return;
        if (!clientInitiated)
            me.deliver(cancelCombat()); // the client stops swinging
        if (meleeAttacking)
        {
            meleeAttacking = false;
            me.map.sendToWatchers(character, attackStopPacket(me.state.guid, attacking, No.dead), Yes.includeSelf);
        }
        if (attacking)
        {
            if (auto victim = cast(Creature) me.map.findObject(attacking))
                victim.attackers.remove(me.state.guid);
            attacking = 0;
        }
    }

    /**
     * The attack timers and the swing loop, each tick: swings when a
     * weapon is ready, or tells the client why it cannot (once, until the reason changes); and the
     * combat state, which lasts `combatLinger` after the last swing.
     */
    void updateMelee(Duration elapsed)
    {
        const ms = cast(uint) elapsed.total!"msecs";
        foreach (ref timer; attackTimer)
            timer = ms >= timer ? 0 : timer - ms;
        // Stunned, feared, disoriented or pacified, it does not swing (CMaNGOS's `UNIT_STAT_CAN_NOT_REACT`).
        enum uint cannotSwing = UnitFlags.stunned | UnitFlags.fleeing | UnitFlags.confused | UnitFlags.pacified;
        if (meleeAttacking && !(me.state.values.unitFlags & cannotSwing))
            updateMeleeAttackingState();
        if (me.state.values.unitFlags & UnitFlags.inCombat && threatenedBy.length == 0
            && env.now() >= combatUntil)
        {
            me.state.values.removeFlags!UNIT_FIELD_FLAGS(UnitFlags.inCombat);
            pvp.pvpLeftCombat();
            me.flushPlayerChanges();
        }
    }

    /// For `.combatstop`: out of combat at once, its swing stopped, the creatures fighting it no longer counted.
    package(dmangos.world) void leaveCombatNow()
    {
        stop(No.clientInitiated);
        threatenedBy = null;
        combatUntil = env.now();
        if (me.state.values.hasAnyFlag!UNIT_FIELD_FLAGS(UnitFlags.inCombat))
        {
            me.state.values.removeFlags!UNIT_FIELD_FLAGS(UnitFlags.inCombat);
            pvp.pvpLeftCombat();
            me.flushPlayerChanges();
        }
    }

    /// For a player possessed, its possessor's command: it attacks `target` (a creature, or a player here) if it may.
    package(dmangos.world) void attackFor(ulong target)
    {
        if (auto enemy = cast(Creature) me.map.findObject(target))
        {
            if (enemy.alive && canAttackNow(relatingNow, relatingOf(enemy), env.clientData))
                attack(enemy);
            return;
        }
        auto other = playerOnMap(target);
        if (other !is null && other !is character && other.state.alive
            && canAttackNow(relatingNow, other.melee.relatingNow, env.clientData, sameGroup: false))
            attackPlayer(other);
    }

    /// Whether the player is in combat.
    package(dmangos.world) @property bool inCombat() const
    {
        return me.state !is null && me.state.values.hasAnyFlag!UNIT_FIELD_FLAGS(UnitFlags.inCombat);
    }

    /// The player behind `attacker`: itself, or the owner of its pet, guardian or totem; 0 if none.
    private static ulong responsiblePlayer(UnitRef attacker)
    {
        if (attacker.kind == UnitKind.player)
            return attacker.combatGuid;
        if (attacker.kind != UnitKind.creature)
            return 0;
        auto c = attacker.creature;
        return c.petOwner ? c.petOwner : c.guardianOwner ? c.guardianOwner : c.totemOwner;
    }

    /// The swing loop against a player: the same checks, both hands as against a creature.
    void updateMeleeAgainstPlayer(typeof(character) other)
    {
        const self = me.state.fighter, target = other.state.fighter;
        if (effects.extraAttacks)
            swingExtraAttacksAtPlayer(other);
        const dualWield = self.dualWield;
        if (attackTimer[AttackType.mainHand] && !(dualWield && attackTimer[AttackType.offHand] == 0))
            return;
        SwingError error;
        if (!canReachWithMelee(self, target))
            error = SwingError.notInRange;
        else if (!hasInArc(self.position, target.position, 2 * PI / 3))
            error = SwingError.badFacing;
        else if (!target.alive)
            error = SwingError.targetNotAlive;
        else if (!canAttack(relatingNow, other.melee.relatingNow, env.clientData,
            groups.sameGroup(me.state.guid, other.state.guid)))
            return stop(No.clientInitiated); // the duel is over
        else
        {
            if (attackTimer[AttackType.mainHand] == 0)
            {
                // A main hand and an off hand swing are at least 0.2 s apart.
                if (dualWield && attackTimer[AttackType.offHand] < attackDisplayDelay)
                    attackTimer[AttackType.offHand] = attackDisplayDelay;
                swingAtPlayer(other, AttackType.mainHand);
                attackTimer[AttackType.mainHand] = me.state.stats.attackTime[AttackType.mainHand];
            }
            if (dualWield && attackTimer[AttackType.offHand] == 0 && other.state.alive)
            {
                if (attackTimer[AttackType.mainHand] < attackDisplayDelay)
                    attackTimer[AttackType.mainHand] = attackDisplayDelay;
                swingAtPlayer(other, AttackType.offHand);
                attackTimer[AttackType.offHand] = me.state.stats.attackTime[AttackType.offHand];
            }
        }
        if (error != SwingError.none)
        {
            if (attackTimer[AttackType.mainHand] == 0)
                attackTimer[AttackType.mainHand] = 100;
            if (dualWield && attackTimer[AttackType.offHand] == 0)
                attackTimer[AttackType.offHand] = 100;
        }
        if (error != lastSwingError)
        {
            if (error == SwingError.notInRange)
                me.deliver(attackSwingNotInRange());
            else if (error == SwingError.badFacing)
                me.deliver(attackSwingBadFacing());
            else if (error == SwingError.targetNotAlive)
                me.deliver(attackSwingDeadTarget());
            lastSwingError = error;
        }
    }

    /// See `updateMelee`.
    void updateMeleeAttackingState()
    {
        auto victim = cast(Creature) me.map.findObject(attacking);
        if (victim is null)
        {
            auto other = playerOnMap(attacking);
            if (other is null)
                return stop(No.clientInitiated);
            return updateMeleeAgainstPlayer(other);
        }
        const self = me.state.fighter;
        if (effects.extraAttacks)
            swingExtraAttacks(victim);
        const dualWield = self.dualWield;
        if (attackTimer[AttackType.mainHand] && !(dualWield && attackTimer[AttackType.offHand] == 0))
            return;
        const target = victim.fighter;
        SwingError error;
        if (!canReachWithMelee(self, target))
            error = SwingError.notInRange;
        else if (!hasInArc(self.position, target.position, 2 * PI / 3))
            error = SwingError.badFacing;
        else if (!victim.alive)
            error = SwingError.targetNotAlive;
        else if (!canAttack(relatingNow, relatingOf(victim), env.clientData))
            error = SwingError.cantAttack;
        else
        {
            if (attackTimer[AttackType.mainHand] == 0)
            {
                // A main hand and an off hand swing are at least 0.2 s apart.
                if (dualWield && attackTimer[AttackType.offHand] < attackDisplayDelay)
                    attackTimer[AttackType.offHand] = attackDisplayDelay;
                swing(victim, AttackType.mainHand);
                attackTimer[AttackType.mainHand] = me.state.stats.attackTime[AttackType.mainHand];
            }
            if (dualWield && attackTimer[AttackType.offHand] == 0 && victim.alive)
            {
                if (attackTimer[AttackType.mainHand] < attackDisplayDelay)
                    attackTimer[AttackType.mainHand] = attackDisplayDelay;
                swing(victim, AttackType.offHand);
                attackTimer[AttackType.offHand] = me.state.stats.attackTime[AttackType.offHand];
            }
        }
        if (error != SwingError.none)
        {
            // Delaying a weapon that is not ready would make it ready sooner.
            if (attackTimer[AttackType.mainHand] == 0)
                attackTimer[AttackType.mainHand] = 100;
            if (dualWield && attackTimer[AttackType.offHand] == 0)
                attackTimer[AttackType.offHand] = 100;
        }
        if (error != lastSwingError)
        {
            final switch (error)
            {
            case SwingError.none:
                break;
            case SwingError.notInRange:
                me.deliver(attackSwingNotInRange());
                break;
            case SwingError.badFacing:
                me.deliver(attackSwingBadFacing());
                break;
            case SwingError.targetNotAlive:
                me.deliver(attackSwingDeadTarget());
                break;
            case SwingError.cantAttack:
                me.deliver(attackSwingCantAttack());
                break;
            }
            lastSwingError = error;
        }
    }

    /**
     * The extra swings owed (`extraAttacks`: Sword Specialization), all at once at `victim` if it is within reach,
     * alive and to be attacked; they grant no more extra swings (CMaNGOS's `DoExtraAttacks`).
     */
    void swingExtraAttacks(Creature victim)
    {
        const self = me.state.fighter, target = victim.fighter;
        if (!canReachWithMelee(self, target) || !victim.alive || !canAttack(relatingNow, relatingOf(victim), env.clientData))
            return;
        effects.extraAttacksExecuting = true;
        scope (exit)
            effects.extraAttacksExecuting = false;
        for (; effects.extraAttacks && victim.alive; --effects.extraAttacks)
            swing(victim, AttackType.mainHand);
        effects.extraAttacks = 0;
    }

    /// ditto, at a player (a duel's, an enemy's): the extra swings at whom it is fighting (audit 2026-12-01, F2).
    void swingExtraAttacksAtPlayer(typeof(character) other)
    {
        const self = me.state.fighter, target = other.state.fighter;
        if (!canReachWithMelee(self, target) || !target.alive || !canAttack(relatingNow, other.melee.relatingNow,
                env.clientData, groups.sameGroup(me.state.guid, other.state.guid)))
            return;
        effects.extraAttacksExecuting = true;
        scope (exit)
            effects.extraAttacksExecuting = false;
        for (; effects.extraAttacks && other.state.alive; --effects.extraAttacks)
            swingAtPlayer(other, AttackType.mainHand);
        effects.extraAttacks = 0;
    }

    /**
     * One swing at `victim`, shown to everyone who sees
     * the player; then its damage, the rage it earns, and the victim's death if it kills.
     */
    package(dmangos.world) void swing(Creature victim, AttackType type)
    {
        // A spell for the next swing (Heroic Strike) is cast instead of it.
        if (type == AttackType.mainHand && spells.swingSpell(victim.guid))
            return;
        auto attacker = me.state.fighter;
        attacker.queuedMeleeSpell = spells.nextSwing.active;
        auto target = me.map.unitOf(victim);
        if (isWotlk)
            attacker.crit += classRules.masterPoisoned(target);
        auto d = calculateMeleeDamage(attacker, target.fighter, type, me.map.random);
        if ((d.absorbed = target.absorb(d.school, d.damage, me.state.guid)) != 0)
            d.hitInfo |= HitInfo.absorb;
        me.map.sendToWatchers(character, attackerStateUpdate(d, target.health), Yes.includeSelf);

        // In combat from the first swing, until a while after the last.
        enterCombatFor(combatLinger);

        if (d.targetState == VictimState.evades)
            return me.flushPlayerChanges();
        if (!teachesNothing(victim.template_))
            updateCombatSkills(victim.template_.creatureType, type, defence: false);
        if (d.hitInfo & HitInfo.criticalHit)
        {
            enum uint emoteWoundCritical = 34; // EMOTE_ONESHOT_WOUNDCRITICAL
            me.map.sendToObservers(victim.guid, imported!"dmangos.protocol.packet".packet(ServerEmote(emoteWoundCritical, victim.guid)));
        }
        // Rage from weapon damage dealt, then the damage.
        if (me.state.powerType == Power.rage && type != AttackType.ranged)
            me.state.modifyPower(Power.rage, swingRage(d, type));
        me.flushPlayerChanges();
        // The creature fights back, takes it as threat, and may die of it.
        dealDamage(me.unit, target, d.damage, Blow.swing(d));
        if (d.damage && victim.alive)
        {
            import dmangos.world.spells.aurahandlers : ProcFlag;

            castItemCombatSpells(target, type);
            if (victim.alive)
                swingProcs(target, d, type);
        }
    }

    /**
     * After a hit: each chance-on-hit spell of the unbroken items worn
     * (a weapon only for its own hand's swings) is cast, by its procs a minute at the weapon's speed
     * (speed * rate / 600 percent) or else the spell's own chance.
     *
     * Then the swinging weapon's enchantments of the combat-spell kind (poisons, Crusader, Fiery Weapon):
     * each by its procs a minute (`spell_proc_item_enchant`, its spell's or its first rank's) at the weapon's speed, else the enchantment's
     * amount as a percent, else the weapon's normal chance (its speed in seconds times 1.8, 1.6 off hand).
     * Each spell picks its own targets: a buff lands on the player, a poison on the victim.
     */
    package(dmangos.world) void castItemCombatSpells(UnitRef victim, AttackType type)
    {
        import std.random : uniform01;
        import dmangos.world.core.defines : equipmentSlotEnd, equipmentSlotMainhand, equipmentSlotOffhand,
            equipmentSlotRanged;

        enum uint chanceOnHit = 2;
        classRules.procHand = type; // Flametongue's speed is its weapon's
        uint[] procs;
        ubyte[] spentFrom; // the worn items whose temporary enchantment procced
        foreach (ubyte slot; 0 .. equipmentSlotEnd)
        {
            const item = me.state.inventory.equipped(slot);
            if (item is null || item.proto is null || (item.maxDurability && item.durability == 0))
                continue;
            if (env.settings.classicChanges.bannedInArena(item.entry) && isArenaMap(env.clientData, me.map.id)) // (arena_item_bans)
                continue;
            const weaponSlot = slot == equipmentSlotMainhand || slot == equipmentSlotOffhand || slot == equipmentSlotRanged;
            const own = type == AttackType.mainHand ? equipmentSlotMainhand
                : type == AttackType.offHand ? equipmentSlotOffhand : equipmentSlotRanged;
            if (weaponSlot && slot != own)
                continue;
            foreach (ref s; item.proto.details.spells)
            {
                if (s.id == 0 || s.trigger != chanceOnHit)
                    continue;
                const spell = env.worldData.spells.spell(s.id);
                if (spell is null)
                    continue;
                const speed = me.state.values.get!UNIT_FIELD_BASEATTACKTIME(type == AttackType.offHand ? 1 : 0);
                const chance = s.ppmRate > 0 ? speed * s.ppmRate / 600.0f : float(spell.casting.procChance);
                if (uniform01(me.map.random) * 100 < chance)
                    procs ~= s.id;
            }
            if (!weaponSlot || slot != own)
                continue;
            static if (isTbc)
                classRules.imbueStruck(item, type, victim); // (2.4.3's Flametongue and Windfury Weapon)
            import dmangos.world.character.enchantments : EnchantmentSlot, EnchantmentType, enchantmentSlots;

            foreach (e; 0 .. enchantmentSlots)
            {
                const effects = item.enchantment(e) in env.worldData.enchantmentEffects;
                if (effects is null)
                    continue;
                foreach (ref effect; *effects)
                {
                    if (effect.type != EnchantmentType.combatSpell || env.worldData.spells.spell(effect.arg) is null)
                        continue;
                    const speed = item.proto.details.delay;
                    float chance;
                    // A rate is listed for a proc's first rank and holds for its others: Frostbrand Weapon's ranks
                    // differ only in damage (warcraft.wiki.gg "Frostbrand Weapon"), but only rank 1 is listed.
                    const node = effect.arg in env.worldData.spells.chains;
                    auto ppm = effect.arg in env.worldData.enchantProcRates;
                    if (ppm is null && node !is null)
                        ppm = node.first in env.worldData.enchantProcRates;
                    if (ppm !is null)
                        chance = speed * *ppm / 600.0f;
                    // (3.3.5a: a poison's by its coating spell, as its tooltip: 20%, 50%; its record says 100,
                    // AzerothCore issue 25524)
                    else if (isWotlk && effect.amount == 100 && item.enchantment(e) in env.worldData.spells.coatingChance)
                        chance = env.worldData.spells.coatingChance[item.enchantment(e)];
                    else if (effect.amount)
                        chance = effect.amount;
                    else
                        chance = speed * (type == AttackType.offHand ? 1.6f : 1.8f) / 1000.0f;
                    // Its spell's chance modifiers (`SPELLMOD_CHANCE_OF_SUCCESS`: Improved Poisons' "increases the
                    // chance to apply poisons to your target by 10%").
                    chance = spells.spellMod(SpellModOp.chanceOfSuccess, env.worldData.spells.spell(effect.arg), chance);
                    if (uniform01(me.map.random) * 100 < chance)
                    {
                        procs ~= effect.arg;
                        if (e == EnchantmentSlot.temporary) // (1.12: a poison's charge)
                            spentFrom ~= slot;
                    }
                }
            }
        }
        foreach (id; procs)
            if (victim.alive)
                spells.castTriggeredAt(id, victim.combatGuid);
        foreach (slot; spentFrom)
            if (auto item = me.state.inventory.equipped(slot))
                spendPoisonCharge(item);
    }

    /**
     * 1.12: worn `item` applied its temporary enchantment's spell (a poison's): a charge of it spent
     * (`ClientData.enchantCharges`), and the last one empties its slot, which the player's `Enchanting` finishes as it
     * ticks. One without charges is spent by its time alone. A Forever realm's Improved Poisons may keep the charge
     * (`foreverrules.keepsPoisonCharge`).
     */
    private void spendPoisonCharge(Item item)
    {
        import std.random : uniform01;
        import dmangos.world.character.enchantments : EnchantmentSlot;

        const charges = item.values.enchantmentCharges(EnchantmentSlot.temporary);
        if (!charges || (env.settings.forever
                && keepsPoisonCharge(me.state.auras.list, env.clientData, uniform01(me.map.random) * 100)))
            return;
        if (charges > 1)
            item.values.setEnchantmentCharges(EnchantmentSlot.temporary, charges - 1);
        else
            item.values.clearEnchantment(EnchantmentSlot.temporary);
        me.state.inventory.setState(item, ItemState.changed);
    }

    /// A creature that raises no weapon skill or defense, struck or striking: static flag 2 `NO_SKILL_GAINS` (the training
    /// dummies, siege engines, the Blasted Lands demons only a quest's item kills; CMaNGOS's `IsNoWeaponSkillGain`).
    private static bool teachesNothing(const(CreatureTemplate)* t) pure nothrow @nogc @safe
    {
        return (t.staticFlags2 & staticFlag2NoSkillGains) != 0;
    }

    /**
     * Skill gains from combat: a swing at a creature (not a critter),
     * or one of its at the player, may raise the weapon skill or defense, more likely the farther it
     * is below its maximum (intellect helps weapon skills); then the skill's own roll to rise.
     */
    void updateCombatSkills(uint creatureType, AttackType type, bool defence)
    {
        import std.algorithm.comparison : min;
        import std.random : uniform, uniform01;
        import dmangos.world.core.defines : Stat;

        enum uint critter = 8, skillDefense = 95;
        if (creatureType == critter)
            return;
        const skillId = defence ? skillDefense : me.state.weaponSkillFor(type);
        if (skillId == 0)
            return;
        const pair = me.state.skillValue(skillId);
        const skill = pair[0], cap = pair[1];
        const room = int(cap) - int(skill);
        if (room <= 0 || skill == 0)
            return;
        float chance = float(room / 5 > 1 ? room / 5 : 1) / (cap / 5.0f) * 100;
        if (!defence)
            chance += chance * 0.02f * me.state.values.get!UNIT_FIELD_STAT0(Stat.intellect);
        if (uniform01(me.map.random) * 100 >= chance)
            return;
        // The skill's roll: the nearer the maximum, the less likely.
        if (skill * 512 >= cap * uniform!"[]"(0, 512, me.map.random))
            return;
        const raised = cast(ushort) min(skill + 1, cap);
        me.state.setSkill(skillId, raised, cap);
        me.state.recordSkillRow(NewSkill(skillId, raised, cap));
        env.worldDatabase.saveSkill(me.state.lowGuid, skillId, raised, cap);
        me.state.refreshChances(env.worldData);
        me.flushPlayerChanges();
    }

    /// The player's guardians within 60 yards of `victim` hear of its kill (`OwnerKilledUnit`: a Hungry Nether Ray
    /// feeds).
    private void guardiansHearKill(Creature victim)
    {
        import dmangos.scripting.api : EntityRef, OwnerKilledUnit;

        foreach (c; me.map.creaturesNear(victim.position, 60))
            if (c.alive && c.guardianOwner == me.state.guid && c.ai !is null)
                c.ai.raiseFrom(OwnerKilledUnit(EntityRef(victim.guid)));
    }

    /// The player killed a creature, as far as there is death yet: everyone attacking it stops.
    public void killedCreature(Creature victim)
    {
        import dmangos.world.spells.aurahandlers : ProcFlag;
        import dmangos.world.character : Character;
        import dmangos.world.character.experience : grayLevel;

        // A kill worth experience: auras that proc on a kill.
        if (victim.values.level > grayLevel(me.state.level))
            auras.procAuras(ProcFlag.kill, UnitRef.init);

        foreach (guid, _; victim.attackers)
            if (auto other = playerOnMap(guid))
                if (other !is character)
                    other.melee.stop(No.clientInitiated);
        stop(No.clientInitiated);
        if (victim.petOwner)
        {
            // Another's pet (a kill by a spell or a GM): dead for its owner, no reward.
            me.map.creatureDeath(victim);
            if (auto owner = cast(typeof(character)) me.map.find(victim.petOwner))
                owner.pets.ownDied();
            return;
        }
        victim.die(me.map, env.unixTime);
        me.map.creatureDeaths.put(victim); // its dungeon's script and its respawn: the tick's deaths phase
        guardiansHearKill(victim);
        looting.rewardKill(victim);
        {
            import dmangos.scripting.api : EntityRef, OwnerKilledUnit;

            // The scripts of its guardians and its charmed creature hear of it (Zeppit's blood, the Scrap Reaver).
            foreach (c; me.map.creaturesNear(victim.position, 60))
                if (c.alive && (c.petOwner == me.state.guid || c.summon.summoner == me.state.guid))
                    c.ai.raiseFrom(OwnerKilledUnit(EntityRef(victim.guid)));
        }
        // The creature's death script (`dbscripts_on_creature_death`, by entry): the creature the source, the killer the target.
        {
            import dmangos.world.creatures.dbscripts : DbScriptType;

            scripting.startScript(DbScriptType.creatureDeath, victim.template_.entry, me.map, victim.guid, me.state.guid);
        }
        // See the death before the battleground switches the objective's spawns.
        context.battlegroundCreatureKilled(me.map, victim.template_.entry, me.state.guid);
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

/**
 * Melee against a creature: the attack starts, swings come at the weapon's speed, each shown to the
 * player, the creature's health falls until it dies; out of reach the client is told once; the
 * player is in combat until five seconds after its last swing.
 */
unittest
{
    import core.time : MonoTime, msecs, seconds;
    import std.algorithm.searching : canFind, count;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    // Facing the innkeeper, three yards away.
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    anduin.read();
    const innkeeper = makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn);
    auto victim = cast(Creature) context.map(0).findObject(innkeeper);
    assert(victim !is null && victim.alive);

    anduin.write(Opcode.CMSG_ATTACKSWING, ClientGuid(innkeeper));
    assert(opcodesOf(anduin.read()) == [Opcode.SMSG_ATTACKSTART]);

    // The first swing goes at once; then one every swing time (unarmed: 2 s).
    anduin.session.update(50.msecs);
    auto swings = opcodesOf(anduin.read());
    assert(swings.canFind(Opcode.SMSG_ATTACKERSTATEUPDATE));
    assert(anduin.session.state.values.unitFlags & UnitFlags.inCombat, "in combat");
    anduin.session.update(1000.msecs);
    assert(!opcodesOf(anduin.read()).canFind(Opcode.SMSG_ATTACKERSTATEUPDATE), "not before the weapon is ready");

    // Swing until the innkeeper dies (it fights back, but it has 30 health to go). At its own
    // level 30 a level 1 player misses or glances for nothing nearly every time, so it is brought down to 1.
    victim.values.setLevel(1u);
    victim.values.setHealth(30u);
    ushort[] seen;
    foreach (_; 0 .. 200)
    {
        now += 2.seconds;
        anduin.session.update(2000.msecs);
        seen ~= opcodesOf(anduin.read());
        if (!victim.alive)
            break;
    }
    assert(!victim.alive && victim.values.health == 0);
    assert(seen.canFind(Opcode.SMSG_CANCEL_COMBAT) && seen.canFind(Opcode.SMSG_ATTACKSTOP), "the attack ends with it");
    const before = seen.count(Opcode.SMSG_ATTACKERSTATEUPDATE);
    anduin.session.update(2000.msecs);
    assert(!opcodesOf(anduin.read()).canFind(Opcode.SMSG_ATTACKERSTATEUPDATE) && before > 0);

    // Five seconds after the last swing, out of combat.
    now += 6.seconds;
    anduin.session.update(50.msecs);
    assert(!(anduin.session.state.values.unitFlags & UnitFlags.inCombat));

    // A dead creature cannot be attacked: the client is told to stop.
    anduin.read();
    anduin.write(Opcode.CMSG_ATTACKSWING, ClientGuid(innkeeper));
    assert(opcodesOf(anduin.read()) == [Opcode.SMSG_ATTACKSTOP]);

    // Out of reach: told once, however long it lasts; stopping is answered.
    victim.values.setHealth(100u);
    victim.movement.position = Position(-8951, -121, 83.5f, 0); // nine yards on
    anduin.write(Opcode.CMSG_ATTACKSWING, ClientGuid(innkeeper));
    anduin.read();
    ushort[] far;
    foreach (_; 0 .. 5)
    {
        anduin.session.update(500.msecs);
        far ~= opcodesOf(anduin.read());
    }
    assert(far.count(Opcode.SMSG_ATTACKSWING_NOTINRANGE) == 1 && !far.canFind(Opcode.SMSG_ATTACKERSTATEUPDATE));
    anduin.write(Opcode.CMSG_ATTACKSTOP, null);
    assert(opcodesOf(anduin.read()) == [Opcode.SMSG_ATTACKSTOP]);
}

/// A kill's respawn time is set in the tick's deaths phase (docs/DESIGN.md, step 4), not where it dies.
unittest
{
    import core.time : MonoTime, msecs;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.combat.unit : Blow, dealDamage;
    import dmangos.protocol.updatefields : UNIT_FIELD_HEALTH;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    foreach (ref spawn; context.worldData.creatureSpawns)
        if (spawn.guid == innkeeperSpawn)
            spawn.respawnSeconds = 300; // not back within the test's tick
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    anduin.read();
    auto map = context.map(0);
    auto keeper = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    dealDamage(anduin.session.character.unit, map.unitOf(keeper), keeper.values.health, Blow.spell());
    assert(!keeper.alive && innkeeperSpawn !in db.creatureRespawns, "dead; the world has not looked yet");
    now += 50.msecs;
    context.update(now);
    assert(innkeeperSpawn in db.creatureRespawns, "its respawn time, from the deaths phase");
}

/**
 * A creature with a weapon in its off hand swings both hands at their speed, never within 200 ms of each other, the
 * off hand's shown as left swings (CMaNGOS's `UpdateMeleeAttackingState`); one with none swings only its main hand.
 */
unittest
{
    import core.time : MonoTime, msecs;
    import dmangos.bytes : ByteReader;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : factionTemplateFormat;
    import dmangos.world.combat : HitInfo;
    import dmangos.world.creatures.creature : CreatureSpawn, VirtualItem;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields;

    enum hostileFaction = 14;
    foreach (offHand; [true, false])
    {
        auto db = newDatabase();
        auto context = newCreationContext(db);
        auto now = MonoTime.currTime;
        context.clock = () => now;
        const at = Position(100, 100, 40);
        auto anduin = loggedIn(context, db, 7, "Anduin", Position(at.x + 2, at.y, at.z), characterLevel: 20);
        anduin.read();
        auto me = anduin.session.character;
        me.state.values.setMaxHealth(1_000_000u);
        me.state.values.setHealth(1_000_000u);
        const humanFaction = me.state.values.factionTemplate;
        context.editClientData.factionTemplates = typeof(context.editClientData.factionTemplates).parse(buildDbc(factionTemplateFormat,
            [[humanFaction, 1, 0, 1 | 2, 2, 8, 0, 0, 0, 0, 0, 0, 0, 0],
            [hostileFaction, 14u, 0, 8, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0]]), "FactionTemplate.dbc");
        auto template_ = context.worldData.creatureTemplates.edit(creatureInnkeeper);
        template_.faction = hostileFaction;
        template_.minLevel = template_.maxLevel = 20;
        auto map = context.map(0);
        auto spawn = CreatureSpawn(91_070, creatureInnkeeper, map.id, at.x, at.y, at.z);
        auto creature = context.creatureFactory.make(&spawn);
        map.addObject(creature);
        creature.values.set!UNIT_FIELD_BASEATTACKTIME(0, 2000u);
        creature.values.set!UNIT_FIELD_BASEATTACKTIME(1, 2000u);
        if (offHand)
            creature.setVirtualItem(1, VirtualItem(display: 1, itemClass: 2)); // a weapon
        assert(creature.hasOffhandWeapon == offHand && creature.fighter.dualWield == offHand);
        creature.ai.attackedBy(me.unit);
        anduin.read();

        long[] mainAt, offAt;
        foreach (step; 0 .. 140) // 7 seconds
        {
            now += 50.msecs;
            context.update(now);
            foreach (packet; anduin.read())
                if (packet.opcode == Opcode.SMSG_ATTACKERSTATEUPDATE)
                {
                    auto r = ByteReader(packet.body_);
                    const hitInfo = r.read!uint;
                    if (r.readPackedGuid != creature.guid)
                        continue;
                    ((hitInfo & HitInfo.leftSwing) ? offAt : mainAt) ~= step * 50;
                }
        }
        assert(mainAt.length >= 3, "its main hand swings");
        if (!offHand)
        {
            assert(offAt.length == 0, "no off hand, no left swings");
            continue;
        }
        assert(offAt.length >= 3, "its off hand swings too");
        foreach (o; offAt)
            foreach (m; mainAt)
                assert(o - m >= 200 || m - o >= 200, "the two hands 200 ms apart at least");
    }
}

/// The creature keeps a player's threat across a handoff; only the player's owner rolls and applies each swing.
unittest
{
    import core.time : msecs, MonoTime;
    import std.algorithm.searching : canFind, count;
    import std.math : isClose, PI;
    import dmangos.cluster.protocol : AreaDamage, CreatureSwing, decode;
    import dmangos.dbc : buildDbc;
    import dmangos.serialization : serialize;
    import dmangos.bytes : ByteReader, ByteWriter, floatBits;
    import dmangos.world.spells.aurahandlers : ProcFlag;
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.spells.classspells : SpellFamily;
    import dmangos.world.data.clientdata : factionTemplateFormat, spellCastTimesFormat, spellRadiusFormat, spellRangeFormat;
    import dmangos.world.combat : armorReducedDamage, MeleeHitOutcome;
    import dmangos.world.creatures.creature : CreatureSpawn, CreatureTemplate;
    import dmangos.world.core.defines : equipmentSlotOffhand, inventorySlotBag0, InventoryType, UnitFlags;
    import dmangos.world.creatures.eventai : castTriggered;
    import dmangos.grid : cellKeyAt;
    import dmangos.world.session.inworld : ArrivalAction;
    import dmangos.world.character.inventory : itemPos, ItemPosCount;
    import dmangos.world.core.map : Map;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.cluster.replication : encodePlayerState, Replicator;
    import dmangos.world.spells.casting : spellAttrEx2CantCrit, spellAttrEx3AlwaysHit, spellAttrOnNextSwing1, SpellMissInfo;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : ImplicitTarget, SpellEffect;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields;
    import dmangos.world.data.worlddata : ItemTemplate;

    auto db = newDatabase();
    auto source = newCreationContext(db), owner = newCreationContext(db);
    auto relay = new TestPlayerRelay(source, owner);
    static final class ReplicationLink : Replicator
    {
        Map destination;
        ushort sender;
        void create(ushort, uint, ulong cell, ulong guid, const(ubyte)[] state, ulong ownership)
        {
            destination.replicaCreated(sender, cell, guid, state);
        }
        void values(ushort, uint, ulong guid, const(ubyte)[] slots)
        {
            destination.replicaValues(sender, guid, slots);
        }
        void move(ushort, uint, ulong guid, ushort opcode, const(ubyte)[] body_, const(ubyte)[] motion)
        {
            destination.replicaMoved(sender, guid, opcode, body_, motion);
        }
        void remove(ushort, uint, ulong guid)
        {
            destination.replicaRemoved(sender, guid);
        }
        void inRange(ushort, uint, Position, float, ushort, const(ubyte)[]) {}
    }
    auto fromSender = new ReplicationLink, toSender = new ReplicationLink;
    fromSender.sender = 1;
    toSender.sender = 2;
    source.replicator = fromSender;
    owner.replicator = toSender;
    CreatureSwing[] requests, replies;
    bool swingLinkUp = true;
    source.cluster.sendCreatureSwing = (ushort peer, const ref CreatureSwing swing) {
        assert(peer == 2 && !swing.reply);
        if (!swingLinkUp)
            return false;
        requests ~= cast(CreatureSwing) swing;
        return true;
    };
    owner.cluster.sendCreatureSwing = (ushort peer, const ref CreatureSwing swing) {
        assert(peer == 1 && swing.reply);
        replies ~= cast(CreatureSwing) swing;
        return true;
    };

    const at = Position(100, 100, 40);
    const near = Position(at.x + 2, at.y, at.z);
    auto client = loggedIn(source, db, 7, "Anduin", near, characterLevel: 20);
    auto previous = client.session.character;
    const playerGuid = previous.state.guid;
    const humanFaction = previous.state.values.factionTemplate;
    enum hostileFaction = 14;
    foreach (node; [source, owner])
    {
        node.editClientData.factionTemplates = typeof(node.editClientData.factionTemplates).parse(buildDbc(factionTemplateFormat,
            [[humanFaction, 1, 0, 1 | 2, 2, 8, 0, 0, 0, 0, 0, 0, 0, 0],
            [hostileFaction, 14u, 0, 8, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0]]), "FactionTemplate.dbc");
        auto template_ = node.worldData.creatureTemplates.edit(creatureInnkeeper);
        template_.faction = hostileFaction;
        template_.minLevel = template_.maxLevel = 20;
        template_.detection = 0;
    }

    auto from = source.map(0), to = owner.map(0);
    fromSender.destination = to;
    toSender.destination = from;
    auto spawn = CreatureSpawn(91_060, creatureInnkeeper, from.id, at.x, at.y, at.z);
    auto creature = source.creatureFactory.make(&spawn);
    from.addObject(creature);
    creature.values.set!UNIT_FIELD_MINDAMAGE(20f);
    creature.values.set!UNIT_FIELD_MAXDAMAGE(20f);
    creature.values.set!UNIT_FIELD_BASEATTACKTIME(2000u);
    creature.values.setMaxHealth(120u);
    creature.values.setHealth(120u);
    creature.ai.attackedBy(previous.unit);
    creature.ai.damageTaken(previous.unit, 42);
    assert(creature.ai.currentVictim == playerGuid && creature.ai.threatOf(playerGuid) == 42);

    enum weaponSpell = 91_067, manaCost = 12, weaponBonus = 13;
    uint[spellRangeFormat.length] meleeRange;
    meleeRange[0] = 1;
    const float fiveYards = 5;
    meleeRange[2] = floatBits(fiveYards);
    foreach (node; [source, owner])
    {
        node.editClientData.spellRanges = typeof(node.editClientData.spellRanges).parse(buildDbc(spellRangeFormat, [meleeRange[]]),
            "SpellRange.dbc");
        auto spell = testSpell(weaponSpell, SpellEffect.weaponDamageNoschool, ImplicitTarget.enemy, weaponBonus, 1);
        spell.attributes |= spellAttrOnNextSwing1;
        spell.casting.manaCost = manaCost;
        node.worldData.spells.byId[weaponSpell] = spell;
    }
    auto weaponSpawn = CreatureSpawn(91_067, creatureInnkeeper, from.id, at.x, at.y, at.z);
    auto weaponUser = source.creatureFactory.make(&weaponSpawn);
    from.addObject(weaponUser);
    weaponUser.values.set!UNIT_FIELD_MINDAMAGE(20f);
    weaponUser.values.set!UNIT_FIELD_MAXDAMAGE(20f);
    weaponUser.values.set!UNIT_FIELD_BASEATTACKTIME(2000u);
    weaponUser.values.setMaxMana(80u);
    weaponUser.values.setMana(80u);
    weaponUser.ai.attackedBy(previous.unit);
    assert(weaponUser.ai.castSpell(source.worldData.spells.spell(weaponSpell), playerGuid, 0));
    assert(weaponUser.values.mana == 80 && requests.length == 0, "only queued on the old owner");

    auto otherSpawn = CreatureSpawn(91_061, creatureInnkeeper, to.id, near.x, near.y, near.z);
    auto other = owner.creatureFactory.make(&otherSpawn);
    to.addObject(other);
    ulong[] added, removed;
    from.takeInterest(added, removed);
    to.peerInterest(1, added, removed);
    const targetCell = cellKeyAt(near.x, near.y);
    assert(from.isReplica(other.guid) && added.canFind(targetCell));
    assert(previous.actAtReplica(other.guid, ArrivalAction.init));
    auto victim = relay.remote.character;
    assert(!from.unit(playerGuid) && from.isReplica(playerGuid) && to.unit(playerGuid).session is victim);
    from.takeInterest(added, removed);
    assert(!removed.canFind(targetCell), "the fight keeps the cell subscribed after the last player leaves");
    to.peerInterest(1, added, removed);
    to.takeInterest(added, removed);
    from.peerInterest(2, added, removed);
    assert(to.isReplica(creature.guid));

    CreatureSwing throughWire(const ref CreatureSwing swing)
    {
        ByteWriter payload;
        serialize(payload, swing);
        return decode!CreatureSwing(payload.data);
    }

    victim.state.values.setMaxHealth(200u);
    victim.state.values.setHealth(200u);
    victim.state.stats.resistances[0] = 1000;
    victim.state.values.setByte!UNIT_FIELD_BYTES_1(0, 1); // sitting lets the weapon roll crit deterministically
    client.read();
    from.replicaRemoved(owner.nodeId, playerGuid);
    weaponUser.ai.update(50);
    assert(weaponUser.ai.currentVictim == playerGuid && requests.length == 0);
    from.replicaCreated(owner.nodeId, targetCell, playerGuid, encodePlayerState(victim.state, 0));
    swingLinkUp = false;
    weaponUser.ai.update(50);
    assert(requests.length == 0 && weaponUser.values.mana == 80);
    swingLinkUp = true;
    weaponUser.ai.update(100);
    assert(requests.length == 1 && requests[0].spell == weaponSpell && requests[0].target == playerGuid
        && requests[0].destination == owner.nodeId);
    assert(weaponUser.values.mana == 80 - manaCost);
    const queued = throughWire(requests[0]);
    const armor = victim.fighter.armor;
    const specialDamage = 2 * cast(uint) armorReducedDamage(20, armor, 20)
        + cast(uint) armorReducedDamage(20, armor, weaponBonus);
    to.random.seed(20_261_121);
    owner.remoteSpells.creatureSwingArrived(1, queued);
    owner.remoteSpells.creatureSwingArrived(1, queued);
    assert(replies.length == 1 && replies[0].spellMiss == SpellMissInfo.none && replies[0].damage == specialDamage);
    assert(victim.state.values.health == 200 - specialDamage);
    const resolved = throughWire(replies[0]);
    source.remoteSpells.creatureSwingArrived(2, resolved);
    source.remoteSpells.creatureSwingArrived(2, resolved);
    const logs = client.read();
    const codes = opcodesOf(logs);
    assert(codes.count(Opcode.SMSG_SPELL_GO) == 1 && codes.count(Opcode.SMSG_SPELLNONMELEEDAMAGELOG) == 1
        && !codes.canFind(Opcode.SMSG_ATTACKERSTATEUPDATE));
    auto log = ByteReader(bodyOf(logs, Opcode.SMSG_SPELLNONMELEEDAMAGELOG));
    assert(log.readPackedGuid() == playerGuid && log.readPackedGuid() == weaponUser.guid
        && log.read!uint == weaponSpell && log.read!uint == specialDamage);
    weaponUser.ai.update(2000);
    assert(requests.length == 2 && requests[1].spell == 0 && weaponUser.values.mana == 80 - manaCost);

    // One Cleave hits an enemy on each node and ignores another eligible enemy past its two-target cap.
    enum cleave = 91_068, ally = 91_069;
    auto cleaveInfo = cast(SpellInfo) *source.worldData.spells.spell(weaponSpell);
    cleaveInfo.id = cleave;
    cleaveInfo.casting.chainTarget[0] = 2;
    foreach (node; [source, owner])
        node.worldData.spells.byId[cleave] = cleaveInfo;
    auto enemyTemplate = cast(CreatureTemplate) source.worldData.creatureTemplates[creatureInnkeeper];
    enemyTemplate.entry = ally;
    enemyTemplate.faction = humanFaction;
    source.worldData.creatureTemplates[ally] = enemyTemplate;
    auto extraSpawn = CreatureSpawn(91_068, ally, from.id, near.x, near.y + 0.5f, near.z);
    auto extra = source.creatureFactory.make(&extraSpawn);
    from.addObject(extra);
    extra.values.setHealth(200u);
    ++extraSpawn.guid;
    extraSpawn.y += 1;
    auto outsideCap = source.creatureFactory.make(&extraSpawn);
    from.addObject(outsideCap);
    outsideCap.values.setHealth(200u);
    const beforeCleave = victim.state.values.health;
    victim.state.values.setByte!UNIT_FIELD_BYTES_1(0, 1);
    from.random.seed(20_261_121);
    to.random.seed(20_261_121);
    assert(weaponUser.ai.castSpell(source.worldData.spells.spell(cleave), playerGuid, 0));
    weaponUser.ai.update(2000);
    assert(requests.length == 3 && requests[2].spell == cleave && requests[2].target == playerGuid);
    assert(requests[2].secondary && weaponUser.values.mana == 80 - 2 * manaCost);
    owner.remoteSpells.creatureSwingArrived(1, requests[2]);
    owner.remoteSpells.creatureSwingArrived(1, requests[2]);
    assert(replies.length == 2 && victim.state.values.health == beforeCleave - specialDamage);
    assert(extra.values.health < 200 && outsideCap.values.health == 200);
    from.removeObject(extra.guid);
    from.removeObject(outsideCap.guid);

    // Queue again with a remote victim, then hand the attacker off before it gets its next swing.
    assert(weaponUser.ai.castSpell(source.worldData.spells.spell(weaponSpell), playerGuid, 0));
    owner.worldData.creatureSpawns ~= weaponSpawn;
    const moved = from.releaseCreatureLoan(weaponUser.guid, owner.nodeId, &source.migrants.saveMigrant);
    assert(moved.length && from.isReplica(weaponUser.guid));
    to.migrateIn(moved, &owner.migrants.restoreMigrant);
    auto arrived = to.creatureAt(weaponUser.guid);
    assert(arrived !is null && arrived.values.mana == 80 - 2 * manaCost);
    victim.state.values.setByte!UNIT_FIELD_BYTES_1(0, 1);
    to.random.seed(20_261_121);
    client.read();
    arrived.ai.update(2000);
    assert(arrived.values.mana == 80 - 3 * manaCost);
    const local = opcodesOf(client.read());
    assert(local.count(Opcode.SMSG_SPELL_GO) == 1 && local.count(Opcode.SMSG_SPELLNONMELEEDAMAGELOG) == 1
        && !local.canFind(Opcode.SMSG_ATTACKERSTATEUPDATE));
    to.removeObject(weaponUser.guid);
    from.replicaRemoved(owner.nodeId, weaponUser.guid);
    requests = replies = null;

    enum hitChance = 91_060, shield = 91_061, thorns = 91_063;
    foreach (id, type; [hitChance: AuraType.modAttackerMeleeHitChance, shield: AuraType.schoolAbsorb,
        thorns: AuraType.damageShield])
    {
        auto spell = SpellInfo(id);
        spell.effect[0] = SpellEffect.applyAura;
        spell.casting.applyAuraName[0] = type;
        spell.miscValue[0] = 1; // physical
        owner.worldData.spells.byId[id] = spell;
    }
    victim.auras.add(makeAura(hitChance in owner.worldData.spells.byId, playerGuid, 20, -1, Yes.positive, [100, 0, 0]));
    victim.auras.add(makeAura(shield in owner.worldData.spells.byId, playerGuid, 20, -1, Yes.positive, [7, 0, 0]));
    victim.auras.add(makeAura(thorns in owner.worldData.spells.byId, playerGuid, 20, -1, Yes.positive, [9, 0, 0]));
    victim.state.values.setMaxHealth(100u);
    victim.state.values.setHealth(100u);
    victim.state.stats.resistances[0] = 1000;
    victim.state.values.setByte!UNIT_FIELD_BYTES_1(0, 1); // a sitting defender takes a deterministic crit
    const damage = cast(uint) armorReducedDamage(creature.fighter.level, victim.fighter.armor, 20) * 2;
    const afterFirst = 100 - (damage - 7);
    client.read();

    creature.ai.update(50);
    assert(requests.length == 1 && requests[0].target == playerGuid);
    assert(creature.ai.currentVictim == playerGuid && creature.ai.threatOf(playerGuid) == 42);
    const first = throughWire(requests[0]);
    owner.remoteSpells.creatureSwingArrived(3, first);
    assert(victim.state.values.health == 100 && !replies.length, "only the creature owner can send");
    owner.remoteSpells.creatureSwingArrived(1, first);
    owner.remoteSpells.creatureSwingArrived(1, first);
    assert(victim.state.values.health == afterFirst && victim.melee.inCombat && !victim.hasAuraOf(shield));
    assert(replies.length == 1 && replies[0].damage == damage - 7 && replies[0].retaliation.length == 1);
    assert(opcodesOf(client.read()).count(Opcode.SMSG_ATTACKERSTATEUPDATE) == 1);
    const confirmation = throughWire(replies[0]);
    source.remoteSpells.creatureSwingArrived(2, confirmation);
    source.remoteSpells.creatureSwingArrived(2, confirmation);
    assert(creature.values.health == 111, "Thorns struck the authoritative creature once");

    creature.ai.update(50);
    assert(requests.length == 1, "the creature still sets the weapon timer");
    creature.ai.update(2000);
    assert(requests.length == 2);
    victim.state.movement.position.x += 20; // the sender still sees the old position
    owner.remoteSpells.creatureSwingArrived(1, requests[1]);
    victim.state.movement.position = near;
    owner.remoteSpells.creatureSwingArrived(1, requests[1]); // a rejected swing cannot be replayed after the player returns
    assert(victim.state.values.health == afterFirst && replies.length == 1);
    assert(opcodesOf(client.read()).count(Opcode.SMSG_ATTACKERSTATEUPDATE) == 0);

    creature.ai.update(2000);
    assert(requests.length == 3);
    victim.state.values.setByte!UNIT_FIELD_BYTES_1(0, 1);
    owner.remoteSpells.creatureSwingArrived(1, requests[2]);
    assert(victim.state.values.health == afterFirst - damage && replies.length == 2);

    enum smite = 91_062, curse = 91_064, castMs = 1500, cost = 12, damagePerCast = 15;
    const float rangeMax = 20;
    uint[spellRangeFormat.length] rangeRow;
    rangeRow[0] = 1;
    rangeRow[2] = floatBits(rangeMax);
    foreach (node; [source, owner])
    {
        node.editClientData.spellCastTimes = typeof(node.editClientData.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
            [[1u, castMs, 0, castMs]]), "SpellCastTimes.dbc");
        node.editClientData.spellRanges = typeof(node.editClientData.spellRanges).parse(buildDbc(spellRangeFormat, [rangeRow[]]),
            "SpellRange.dbc");
        auto spell = testSpell(smite, SpellEffect.schoolDamage, ImplicitTarget.enemy, damagePerCast, 1);
        spell.casting.school = 1;
        spell.casting.manaCost = cost;
        spell.attributesEx2 |= spellAttrEx2CantCrit;
        spell.casting.attributesEx3 |= spellAttrEx3AlwaysHit;
        node.worldData.spells.byId[smite] = spell;
        auto debuff = testSpell(curse, SpellEffect.applyAura, ImplicitTarget.enemy, 4);
        debuff.casting.applyAuraName[0] = AuraType.modStat;
        debuff.effect[1] = SpellEffect.applyAura;
        debuff.implicitTargetA[1] = ImplicitTarget.enemy;
        debuff.casting.applyAuraName[1] = AuraType.modDamageTaken;
        debuff.basePoints[1] = 8;
        debuff.baseDice[1] = 1;
        debuff.casting.stackAmount = 2;
        debuff.casting.school = 1;
        debuff.casting.attributesEx3 |= spellAttrEx3AlwaysHit;
        node.worldData.spells.byId[curse] = debuff;
    }
    AreaDamage[] casts, castReplies;
    source.cluster.sendAreaDamage = (ushort peer, const ref AreaDamage hit) {
        assert(peer == 2 && hit.creatureCast != hit.triggered && !hit.reply);
        casts ~= cast(AreaDamage) hit;
        return true;
    };
    owner.cluster.sendAreaDamage = (ushort peer, const ref AreaDamage hit) {
        assert(peer == 1 && (hit.creatureCast || hit.triggered) && hit.reply);
        castReplies ~= cast(AreaDamage) hit;
        return true;
    };
    creature.values.setMaxMana(80u);
    creature.values.setMana(80u);
    const health = victim.state.values.health;
    const spell = source.worldData.spells.spell(smite);

    assert(creature.ai.castSpell(spell, playerGuid, 0) && creature.ai.castingNow);
    creature.ai.update(castMs - 1);
    assert(casts.length == 0 && creature.values.mana == 80);
    creature.ai.crowdControlBegan(silenceOnly: false);
    creature.ai.update(1);
    assert(!creature.ai.castingNow && casts.length == 0 && creature.values.mana == 80);

    assert(creature.ai.castSpell(spell, playerGuid, 0));
    creature.ai.update(castMs);
    assert(casts.length == 1 && creature.values.mana == 80 - cost);
    owner.remoteSpells.areaDamageArrived(1, casts[0]);
    owner.remoteSpells.areaDamageArrived(1, casts[0]);
    assert(castReplies.length == 1 && castReplies[0].damage == damagePerCast);
    assert(victim.state.values.health == health - damagePerCast);
    client.read();
    source.remoteSpells.areaDamageArrived(2, castReplies[0]);
    source.remoteSpells.areaDamageArrived(2, castReplies[0]);
    assert(opcodesOf(client.read()).count(Opcode.SMSG_SPELL_GO) == 1);

    assert(creature.ai.castSpell(spell, playerGuid, 0));
    creature.ai.update(castMs);
    assert(casts.length == 2);
    victim.state.movement.position.x += 30;
    owner.remoteSpells.areaDamageArrived(1, casts[1]);
    victim.state.movement.position = near;
    owner.remoteSpells.areaDamageArrived(1, casts[1]);
    assert(castReplies.length == 2 && castReplies[1].miss == SpellMissInfo.evade);
    assert(victim.state.values.health == health - damagePerCast);

    assert(creature.ai.castSpell(source.worldData.spells.spell(curse), playerGuid, castTriggered));
    assert(casts.length == 3 && casts[2].triggered);
    owner.remoteSpells.areaDamageArrived(1, casts[2]);
    owner.remoteSpells.areaDamageArrived(1, casts[2]);
    const applied = victim.state.auras.find(curse);
    assert(applied !is null && applied.effects == 3 && applied.stacks == 1);
    assert(applied.amount[0] == 4 && applied.amount[1] == 9);

    enum breath = 91_074, bolt = 91_075;
    foreach (node; [source, owner])
    {
        const float tenYards = 10;
        node.editClientData.spellRadii = typeof(node.editClientData.spellRadii).parse(buildDbc(spellRadiusFormat,
            [[1u, floatBits(tenYards), 0u, 0u]]), "SpellRadius.dbc");
        auto cone = testSpell(breath, SpellEffect.schoolDamage, ImplicitTarget.enemiesInCone, 6, 1);
        cone.casting.school = 1;
        cone.casting.radiusIndex[0] = 1;
        cone.casting.attributesEx3 |= spellAttrEx3AlwaysHit;
        cone.attributesEx2 |= spellAttrEx2CantCrit;
        node.worldData.spells.byId[breath] = cone;
        auto mixed = testSpell(bolt, SpellEffect.schoolDamage, ImplicitTarget.enemy, 7, 1);
        mixed.casting.school = 1;
        mixed.casting.speed = 2; // two yards, one second to impact
        mixed.casting.attributesEx3 |= spellAttrEx3AlwaysHit;
        mixed.attributesEx2 |= spellAttrEx2CantCrit;
        mixed.effect[1] = SpellEffect.applyAura;
        mixed.implicitTargetA[1] = ImplicitTarget.enemy;
        mixed.casting.applyAuraName[1] = AuraType.modStat;
        mixed.basePoints[1] = 4;
        mixed.baseDice[1] = 1;
        node.worldData.spells.byId[bolt] = mixed;
    }
    victim.state.values.setHealth(100u);
    assert(creature.ai.castSpell(source.worldData.spells.spell(breath), creature.guid, castTriggered));
    assert(casts.length == 4 && casts[3].creatureArea && casts[3].target == playerGuid);
    owner.remoteSpells.areaDamageArrived(1, casts[3]);
    owner.remoteSpells.areaDamageArrived(1, casts[3]);
    assert(victim.state.values.health == 94);

    auto now = MonoTime.currTime;
    source.clock = () => now;
    assert(creature.ai.castSpell(source.worldData.spells.spell(bolt), playerGuid, castTriggered));
    assert(casts.length == 4 && !victim.hasAuraOf(bolt));
    now += 999.msecs;
    source.update(now);
    assert(casts.length == 4);
    now += 1.msecs;
    source.update(now);
    assert(casts.length == 6 && casts[4].effect == 0 && casts[5].effect == 1);
    owner.remoteSpells.areaDamageArrived(1, casts[4]);
    owner.remoteSpells.areaDamageArrived(1, casts[4]);
    assert(victim.state.values.health == 87);
    owner.remoteSpells.areaDamageArrived(1, casts[5]);
    owner.remoteSpells.areaDamageArrived(1, casts[5]);
    auto projectileAura = victim.state.auras.find(bolt);
    assert(projectileAura !is null && projectileAura.effects == 2 && projectileAura.stacks == 1);

    enum holyShield = 20925, sanctuary = 20911, offhand = 91_065, holySchool = 1;
    auto shieldItem = ItemTemplate.display(1, InventoryType.shield);
    shieldItem.entry = offhand;
    shieldItem.details.block = 100;
    owner.worldData.items[offhand] = shieldItem;
    auto inventory = victim.state.inventory;
    inventory.store([ItemPosCount(itemPos(inventorySlotBag0, equipmentSlotOffhand), 1)], inventory.create(offhand, 1));
    foreach (id, amount; [holyShield: 65, sanctuary: 14])
    {
        auto retaliation = testSpell(id, SpellEffect.applyAura, ImplicitTarget.caster, amount);
        retaliation.casting.applyAuraName[0] = AuraType.procTriggerDamage;
        retaliation.casting.procFlags = ProcFlag.takeMeleeSwing;
        retaliation.casting.procChance = 100;
        retaliation.casting.school = holySchool;
        retaliation.casting.spellFamilyName = SpellFamily.paladin;
        if (id == holyShield)
        {
            retaliation.casting.spellIconId = 453;
            retaliation.casting.procCharges = 4;
        }
        owner.worldData.spells.byId[id] = retaliation;
        victim.auras.add(makeAura(id in owner.worldData.spells.byId, playerGuid, 20, -1, Yes.positive, [amount, 0, 0]));
    }
    creature.values.setMaxHealth(500u);
    creature.values.setHealth(500u);
    victim.state.values.setHealth(100u);
    victim.state.movement.position.orientation = PI; // faces the creature to the west
    foreach (swing; 0 .. 6)
    {
        const block = swing != 0;
        const holy = block && swing <= 4;
        victim.state.values.setByte!UNIT_FIELD_BYTES_1(0, block ? 0 : 1);
        victim.state.chances.canBlock = true;
        victim.state.chances.block = 100;
        victim.state.chances.parry = victim.state.chances.dodge = 0;
        victim.state.chances.shieldBlock = 100;
        victim.state.damageMods.threat[holySchool] = 0.5f;
        to.random.seed(20_261_121);
        creature.ai.update(2000);
        const sent = throughWire(requests[$ - 1]);
        const replyCount = replies.length;
        client.read();
        owner.remoteSpells.creatureSwingArrived(1, sent);
        owner.remoteSpells.creatureSwingArrived(1, sent);
        assert(replies.length == replyCount + 1);
        const result = throughWire(replies[$ - 1]);
        assert((result.outcome == MeleeHitOutcome.block) == block);
        assert(result.retaliation.length == 1 + cast(uint) block + cast(uint) holy);
        const aura = victim.state.auras.find(holyShield);
        assert(swing < 4 ? aura !is null && aura.charges == 4 - swing : aura is null);
        assert(victim.state.auras.find(sanctuary).charges == 0);

        const beforeHealth = creature.values.health;
        const beforeThreat = creature.ai.threatOf(playerGuid);
        source.remoteSpells.creatureSwingArrived(2, result);
        source.remoteSpells.creatureSwingArrived(2, result);
        assert(creature.values.health == beforeHealth - 9 - (block ? 14 : 0) - (holy ? 65 : 0));
        assert(isClose(creature.ai.threatOf(playerGuid) - beforeThreat, 9 + (block ? 7 : 0) + (holy ? 39 : 0)));
        uint[] loggedSpells;
        foreach (packet; client.read())
            if (packet.opcode == Opcode.SMSG_SPELLNONMELEEDAMAGELOG)
            {
                auto reader = ByteReader(packet.body_);
                assert(reader.readPackedGuid() == creature.guid && reader.readPackedGuid() == playerGuid);
                loggedSpells ~= reader.read!uint;
            }
        assert(loggedSpells.length == cast(uint) block + cast(uint) holy);
        assert(loggedSpells.canFind(holyShield) == holy && loggedSpells.canFind(sanctuary) == block);
    }

    victim.state.values.addFlags!UNIT_FIELD_FLAGS(UnitFlags.taxiFlight);
    victim.flushPlayerChanges();
    creature.ai.update(50);
    assert(!creature.ai.inCombat);
    from.takeInterest(added, removed);
    assert(removed.canFind(targetCell), "evading releases the fight's interest");
    to.peerInterest(1, added, removed);
    assert(!from.isReplica(playerGuid));
}

// A warrior's swing earns rage by its damage (7.5 x damage / conversion); one dodged or parried three quarters of an
// average hit's (patch 1.3.0; WarriorSim's amount); a miss none.
unittest
{
    import dmangos.world.combat : AttackType, MeleeDamage, MeleeHitOutcome, rageReward;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    auto me = anduin.session.character;
    const level = me.state.level;
    MeleeDamage hit;
    hit.outcome = MeleeHitOutcome.normal;
    hit.damage = 20;
    assert(me.melee.swingRage(hit, AttackType.mainHand) == rageReward(level, 20, true));
    const range = me.state.stats.damage[AttackType.mainHand];
    const average = cast(uint)((range.min + range.max) / 2);
    assert(average > 0);
    MeleeDamage dodged;
    dodged.outcome = MeleeHitOutcome.dodge;
    assert(me.melee.swingRage(dodged, AttackType.mainHand) == rageReward(level, average, true) * 3 / 4);
    dodged.outcome = MeleeHitOutcome.parry;
    assert(me.melee.swingRage(dodged, AttackType.mainHand) == rageReward(level, average, true) * 3 / 4);
    MeleeDamage missed;
    missed.outcome = MeleeHitOutcome.miss;
    assert(me.melee.swingRage(missed, AttackType.mainHand) == 0);
}
