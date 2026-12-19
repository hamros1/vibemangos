/**
 * A player under fear or disorientation (`SPELL_AURA_MOD_FEAR`, `SPELL_AURA_MOD_CONFUSE`: Psychic Scream,
 * Polymorph, Blind, Scatter Shot): the client gives up control of its character (`SMSG_CLIENT_CONTROL_UPDATE`)
 * and the server walks it, as CMaNGOS's fleeing and confused movement generators do: a feared player runs away
 * from whoever feared it, a little to one side or the other, again each time it gets there; a disoriented one
 * wanders a few yards at a time. Everyone, the player too, sees the walk as `SMSG_MONSTER_MOVE`, and the server
 * follows it along its spline. When the last such aura ends the walk stops where it is and control comes back.
 *
 * Neither state lets the player cast (`SPELL_FAILED_FLEEING`, `_CONFUSED`) or swing; both are on its unit flags.
 */
module dmangos.world.spells.crowdcontrol;

import std.typecons : Flag, No, Yes;
import dmangos.protocol.movement : clientControlUpdate;
import dmangos.world.character.player : DeathState;

/// See the module documentation.
final class CrowdControl
{
    import dmangos.world.spells.aurahandlers : PlayerAuras;
    import dmangos.world.combat.combathandlers : Melee;
    import dmangos.world.session.movementhandlers : PlayerMovement;
    import dmangos.world.spells.spellhandlers : Spells;
    import dmangos.world.character.roles : peer, PlayerInWorld;
    import dmangos.world.core.map : Inhabitant;
    import dmangos.world.session : Handles, WorldState;

    import dmangos.world.core.worldenvironment : WorldEnvironment;

    private PlayerInWorld me;
    private Inhabitant inhabitant;
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        PlayerAuras auras;
        Melee melee;
        PlayerMovement movement;
        Spells spells;
    }

    private WorldEnvironment env;

    ///
    this(PlayerInWorld me, WorldEnvironment env, Inhabitant inhabitant)
    {
        this.me = me;
        this.inhabitant = inhabitant;
        this.env = env;
    }

    import dmangos.bytes : ByteWriter;
    import dmangos.vmap.math : Vector3;
    import dmangos.world.spells.auras : Aura, AuraType;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.objects.movement : MovementFlags, MoveType, Position;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.protocol.movement : monsterMove, monsterStop;
    import dmangos.world.objects.spline : MoveSpline, SplineFlags;
    import dmangos.protocol.updatefields : UNIT_FIELD_FLAGS;

    private MoveSpline controlledWalk;   // the walk the server leads it on, while it is not in control
    private bool controlLost;            // the client was told it has no control
    private uint controlledWalkId;
    private int controlledRelocate;      // until the map is next told where it is, in milliseconds
    private int controlledRetry;         // delay before trying a blocked route again

    package(dmangos.world) ulong npcCharmer;
    /// The player possessing this one (Mind Control: its client moves this player); 0 if none.
    package(dmangos.world) ulong playerPossessor;
    private uint factionBeforeCharm;

    /// Whether the player does not command its character: stunned, in fear, confused or another's. (The client then
    /// refuses emotes and sitting down itself.)
    package(dmangos.world) @property bool outOfControl() const
    {
        import dmangos.world.core.defines : UnitFlags;

        return charmed || (me.state.values.unitFlags & (UnitFlags.stunned | UnitFlags.fleeing | UnitFlags.confused)) != 0;
    }

    /// Whether another (a creature, or a player possessing it) controls this player: its own client's moves, casts and
    /// attacks are refused.
    package(dmangos.world) @property bool charmed() const
    {
        return npcCharmer != 0 || playerPossessor != 0;
    }

    /**
     * Possessed by player `possessor` (CMaNGOS's `Unit::TakePossessOf` on a player): of its faction (`faction`), its
     * cast and attack stopped, its client without control until `possessionEnded`.
     */
    package(dmangos.world) void possessedBy(ulong possessor, uint faction)
    {
        import dmangos.protocol.updatefields : UNIT_FIELD_CHARMEDBY, UNIT_FIELD_FACTIONTEMPLATE;
        import dmangos.world.spells.casting : SpellCastResult;

        if (!charmed)
            factionBeforeCharm = me.state.values.factionTemplate;
        playerPossessor = possessor;
        me.state.values.set!UNIT_FIELD_CHARMEDBY(possessor);
        me.state.values.setFactionTemplate(faction);
        spells.interruptCast(SpellCastResult.interrupted);
        melee.stop(No.clientInitiated);
        stopControlledWalk();
        if (!controlLost)
            loseControl();
    }

    /// ... and its own again: its faction back, its client in control.
    package(dmangos.world) void possessionEnded()
    {
        import dmangos.protocol.updatefields : UNIT_FIELD_CHARMEDBY, UNIT_FIELD_FACTIONTEMPLATE;

        if (!playerPossessor)
            return;
        playerPossessor = 0;
        me.state.values.set!UNIT_FIELD_CHARMEDBY(0UL);
        me.state.values.setFactionTemplate(factionBeforeCharm);
        melee.stop(No.clientInitiated);
        if (controlLost)
            regainControl();
    }
    private int charmDecision;

    package void npcCharmChanged(Aura aura, bool apply)
    {
        import dmangos.protocol.updatefields : UNIT_FIELD_CHARMEDBY, UNIT_FIELD_FACTIONTEMPLATE;
        import dmangos.world.spells.casting : SpellCastResult;
        if (apply)
        {
            auto caster = me.map is null ? null : me.map.creatureAt(aura.caster);
            if (caster is null || !caster.alive)
                return;
            if (!npcCharmer)
                factionBeforeCharm = me.state.values.factionTemplate;
            npcCharmer = caster.guid;
            me.state.values.set!UNIT_FIELD_CHARMEDBY(npcCharmer);
            me.state.values.setFactionTemplate(caster.values.factionTemplate);
            spells.interruptCast(SpellCastResult.interrupted);
            melee.stop(No.clientInitiated);
            if (!controlLost)
                loseControl();
            charmDecision = 0;
        }
        else if (npcCharmer && npcCharmer == aura.caster)
        {
            npcCharmer = 0;
            me.state.values.set!UNIT_FIELD_CHARMEDBY(0UL);
            me.state.values.setFactionTemplate(factionBeforeCharm);
            melee.stop(No.clientInitiated);
            spells.interruptCast(SpellCastResult.interrupted);
            if (controlLost)
                regainControl();
            updateCrowdControl(0);
        }
    }

    package(dmangos.world) void releaseNpcCharm()
    {
        if (npcCharmer)
            foreach (aura; me.state.auras.list.dup)
                if (aura.caster == npcCharmer && (aura.has(AuraType.aoeCharm) || aura.has(AuraType.modCharm)))
                    auras.removeAura(aura);
    }

    /// A charmed raider can use its learned direct heals on its master or attack another raider.
    private void obeyNpc(int ms)
    {
        import std.math : atan2, sqrt;
        import dmangos.world.combat : canReachWithMelee;
        import dmangos.world.combat.relations : canAttack;
        import dmangos.world.spells.casting : SpellTargets, TargetFlags, SpellCastResult;
        import dmangos.world.spells : ImplicitTarget, SpellEffect, SpellInfo;
        import dmangos.world.combat.unit : UnitRef;
        auto master = me.map.creatureAt(npcCharmer);
        if (master is null || !master.alive)
            return releaseNpcCharm();
        if ((charmDecision -= ms) > 0 || spells.generic.active)
            return;
        charmDecision = 1000;
        if (me.state.values.hasAnyFlag!UNIT_FIELD_FLAGS(UnitFlags.stunned))
            return;
        UnitRef enemy;
        float best = float.max;
        const at = me.state.position;
        foreach (who; me.map.playersNear(at, 100))
        {
            Inhabitant player = who.session;
            if (player is null || player is inhabitant || !who.alive || who.untouchable
                || !canAttack(melee.relatingNow(), who.relating, env.clientData))
                continue;
            // Another the same master holds is on its side (CMaNGOS: the charmer's faction, a friend).
            if (who.session.state !is null && who.session.state.values.get!(imported!"dmangos.protocol.updatefields".UNIT_FIELD_CHARMEDBY) == npcCharmer)
                continue;
            const d = at.distanceSq(who.position);
            if (d < best)
            {
                best = d;
                enemy = who;
            }
        }
        const(SpellInfo)* heal, attack;
        foreach (id; me.state.spells)
        {
            auto spell = env.worldData.spells.spell(id);
            if (spell is null || spell.isPassive || !spell.casting.spellFamilyName)
                continue;
            if (spell.hasEffect(SpellEffect.heal) && spell.implicitTargetA[0] == ImplicitTarget.friend
                && (heal is null || spell.spellLevel > heal.spellLevel))
                heal = spell;
            if (spell.hasEffect(SpellEffect.schoolDamage) && spell.implicitTargetA[0] == ImplicitTarget.enemy
                && (attack is null || spell.spellLevel > attack.spellLevel))
                attack = spell;
        }
        if (heal !is null && me.map.unitOf(master).healthPercent < 100
            && spells.castSpell(heal, SpellTargets(TargetFlags.unit, master.guid), No.triggered, 0) == SpellCastResult.ok)
            return;
        if (!enemy)
            return;
        auto to = enemy.position;
        me.state.movement.position.orientation = atan2(to.y - at.y, to.x - at.x);
        if (attack !is null && spells.castSpell(attack, SpellTargets(TargetFlags.unit, enemy.combatGuid), No.triggered, 0) == SpellCastResult.ok)
            return;
        if (melee.attacking != enemy.combatGuid)
            melee.attackPlayer(enemy.session);
        if (canReachWithMelee(me.state.fighter, enemy.fighter) || me.state.auras.has(AuraType.modRoot))
            return;
        const speed = me.state.speeds[MoveType.run];
        if (speed <= 0 || best <= 1)
            return;
        const distance = sqrt(best);
        const fraction = distance <= speed ? 1 : speed / distance;
        beginControlledWalk(Vector3(at.x + fraction * (to.x - at.x), at.y + fraction * (to.y - at.y),
            at.z + fraction * (to.z - at.z)), run: true);
    }

    /// Whether the client has control of its character (not feared, not disoriented).
    package(dmangos.world) @property bool inControl() const
    {
        return !controlLost;
    }

    /// Each tick: under fear or disorientation, the walk goes on (or begins); without, control comes back.
    void updateCrowdControl(int ms)
    {
        if (me.state is null || me.map is null || playerPossessor)
            return; // (a player possessed: its possessor's client moves it)
        // Curse of Recklessness (`PREVENTS_FLEEING`) keeps a feared player in control (`HandlePreventFleeing`).
        const feared = me.state.auras.feared;
        const confused = me.state.auras.has(AuraType.modConfuse);
        if ((!feared && !confused && !npcCharmer) || me.state.deathState != DeathState.alive)
        {
            if (controlLost)
                regainControl();
            return;
        }
        if (!controlLost)
        {
            // Let a jump or fall finish before taking over the player's movement.
            if (me.state.movement.flags & (MovementFlags.jumping | MovementFlags.fallingFar))
                return;
            loseControl();
        }
        const immobilized = (me.state.values.unitFlags & UnitFlags.stunned)
            || me.state.auras.has(AuraType.modRoot);
        if (immobilized && !controlledWalk.finalized)
        {
            stopControlledWalk();
            me.map.relocated(inhabitant);
        }
        if (!controlledWalk.finalized)
        {
            controlledWalk.update(ms);
            me.state.movement.position = controlledWalk.position();
            controlledRelocate -= ms;
            if (controlledRelocate <= 0)
            {
                controlledRelocate = 500;
                me.map.relocated(inhabitant);
            }
            if (!controlledWalk.finalized)
                return;
            me.map.relocated(inhabitant);
        }
        if (feared || confused)
        {
            if (!immobilized && (controlledRetry -= ms) <= 0)
                walkOn(feared);
        }
        else
            obeyNpc(ms);
    }

    /// The client loses control: told so, its attack and cast stopped.
    private void loseControl()
    {
        controlLost = true;
        melee.stop(No.clientInitiated);
        sendClientControl(enabled: false);
    }

    /// The last fear or disorientation ended: the walk stops where it is, and the client has control again.
    private void regainControl()
    {
        controlLost = false;
        stopControlledWalk();
        controlledRetry = 0;
        movement.resetMovementCheck();
        me.map.relocated(inhabitant);
        sendClientControl(enabled: true);
    }

    private void stopControlledWalk()
    {
        if (!controlledWalk.finalized)
            me.map.sendToWatchers(inhabitant, monsterStop(me.state.guid, me.state.position,
                controlledWalkId), Yes.includeSelf);
        controlledWalk = MoveSpline.init;
    }

    private void sendClientControl(bool enabled)
    {
        me.deliver(clientControlUpdate(me.state.guid, enabled));
    }

    /**
     * The next stretch: feared, about 10 yards away from its fear's caster (a little to one side or the other);
     * disoriented, 3 to 6 yards any way. The ground there, or where it stands.
     */
    private void walkOn(bool feared)
    {
        import std.math : atan2, cos, sin, PI;
        import std.random : uniform;

        const at = me.state.position;
        float angle, distance;
        if (feared)
        {
            Position from = at;
            foreach (aura; me.state.auras.list)
                if (aura.has(AuraType.modFear))
                    if (auto caster = me.map.unit(aura.caster))
                    {
                        from = caster.position;
                        break;
                    }
            angle = (from.x == at.x && from.y == at.y) ? uniform(0.0f, 2 * PI, me.map.random)
                : atan2(at.y - from.y, at.x - from.x) + uniform(-0.6f, 0.6f, me.map.random);
            distance = 10;
        }
        else
        {
            angle = uniform(0.0f, 2 * PI, me.map.random);
            distance = uniform(3.0f, 6.0f, me.map.random);
        }
        beginControlledWalk(Vector3(at.x + distance * cos(angle), at.y + distance * sin(angle), at.z), feared);
    }

    private void beginControlledWalk(Vector3 destination, bool run)
    {
        const at = me.state.position;
        const from = Vector3(at.x, at.y, at.z);
        Vector3[] path;
        if (!me.state.movement.has(MovementFlags.onTransport))
        {
            if (me.state.movement.has(MovementFlags.swimming))
                me.map.pathInWater(from, destination, 1.0f, path);
            else
                path = me.map.controlledGroundPath(from, destination);
        }
        if (path.length < 2)
        {
            controlledRetry = 250;
            return;
        }
        const speed = me.state.speeds[run ? MoveType.run : MoveType.walk];
        controlledWalk = MoveSpline(path, run ? SplineFlags.runMode : SplineFlags.none,
            speed > 0 ? speed : 2.5f, ++controlledWalkId);
        controlledRelocate = 500;
        me.map.sendToWatchers(inhabitant, monsterMove(me.state.guid, controlledWalk), Yes.includeSelf);
    }
}

/// Feared: the client loses control, the server walks the player (seen by it), it cannot cast; then control is back.
unittest
{
    import core.time : msecs;
    import std.algorithm.searching : canFind;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.spells.auras : makeAura, AuraType;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.spells.ids : SpellEffect, ImplicitTarget;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields : UNIT_FIELD_FLAGS;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto scream = SpellInfo(8122);
    scream.effect[0] = SpellEffect.applyAura;
    scream.casting.applyAuraName[0] = AuraType.modFear;
    context.worldData.spells.byId[8122] = scream;
    auto bolt = SpellInfo(90001);
    bolt.effect[0] = SpellEffect.dummy;
    bolt.implicitTargetA[0] = ImplicitTarget.caster;
    context.worldData.spells.byId[90001] = bolt;
    auto stun = SpellInfo(90002);
    stun.effect[0] = SpellEffect.applyAura;
    stun.casting.applyAuraName[0] = AuraType.modStun;
    context.worldData.spells.byId[90002] = stun;

    auto priest = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player);
    priest.read();
    auto session = priest.session.character;
    auto me = cast(PlayerState) priest.session.state;
    session.currentMap.testGroundHeight = (float x, float y, float z) => 83.53f;
    auto fear = makeAura((8122 in context.worldData.spells.byId), 0, 10, 8000, No.positive, [0, 0, 0]);
    session.auras.add(fear);
    assert(me.values.unitFlags & UnitFlags.fleeing, "fleeing on its flags");
    assert(session.spells.castSpell((90001 in context.worldData.spells.byId), SpellTargets(TargetFlags.self, 0), No.triggered, 0)
        == SpellCastResult.fleeing, "no casting while feared");
    priest.read();
    priest.session.update(100.msecs);
    const got = opcodesOf(priest.read());
    assert(got.canFind(Opcode.SMSG_CLIENT_CONTROL_UPDATE) && got.canFind(Opcode.SMSG_MONSTER_MOVE),
        "control taken, and the walk shown to the player itself");
    assert(!session.crowdControl.inControl);
    const start = me.position;
    priest.session.update(1000.msecs);
    assert(me.position.x != start.x || me.position.y != start.y, "the server moves it");

    auto cower = makeAura((90002 in context.worldData.spells.byId), 0, 10, 4000, No.positive, [0, 0, 0]);
    session.auras.add(cower);
    const stoppedAt = me.position;
    priest.session.update(1000.msecs);
    assert(me.position == stoppedAt, "a stun stops a fear spline at the player's current position");
    session.auras.removeAura(cower);
    priest.session.update(100.msecs);
    priest.session.update(1000.msecs);
    assert(me.position != stoppedAt, "fleeing continues if the stun expires before the fear");

    // An aura that prevents fleeing holds the fear off, on a player as on a creature (design audit A4).
    auto steady = SpellInfo(90003);
    steady.effect[0] = SpellEffect.applyAura;
    steady.casting.applyAuraName[0] = AuraType.preventsFleeing;
    context.worldData.spells.byId[90003] = steady;
    auto held = makeAura((90003 in context.worldData.spells.byId), 0, 10, 4000, Yes.positive, [0, 0, 0]);
    session.auras.add(held);
    assert(!(me.values.unitFlags & UnitFlags.fleeing), "not fleeing while it cannot");
    session.auras.removeAura(held);
    assert(me.values.unitFlags & UnitFlags.fleeing, "fleeing again");

    session.auras.removeAura(fear);
    assert(!(me.values.unitFlags & UnitFlags.fleeing));
    priest.read();
    priest.session.update(100.msecs);
    assert(opcodesOf(priest.read()).canFind(Opcode.SMSG_CLIENT_CONTROL_UPDATE) && session.crowdControl.inControl, "control back");
}

/// The straight line near the Farm passes below the sloping ground even though both ends are on it.
unittest
{
    import std.math : abs;
    import dmangos.vmap.math : Vector3;
    import dmangos.world.tests.realspelltests : haveRealData, RealWorld;

    if (!haveRealData())
        return;
    auto world = RealWorld.make(529, true);
    auto map = world.context.map(529);
    assert(map.collision !is null);
    map.testPaths = (Vector3 start, Vector3 end) => null; // loaded terrain while movement tiles load
    Vector3 from = Vector3(720.224f, 732.896f, -29.7667f);
    Vector3 to = Vector3(725.224f, 741.5563f, -33.7533f);
    from.z = map.groundHeight(from.x, from.y, from.z, No.swim);
    to.z = map.groundHeight(to.x, to.y, to.z, No.swim);
    bool straightPathBuried;
    foreach (sample; 1 .. 20)
    {
        const at = from + (to - from) * (sample / 20.0f);
        straightPathBuried |= map.groundHeight(at.x, at.y, at.z, No.swim) > at.z + 0.15f;
    }
    assert(straightPathBuried);
    const path = map.controlledGroundPath(from, to);
    assert(path.length > 2 && (path[$ - 1] - to).magnitude < 0.1f);
    foreach (i; 1 .. path.length)
    {
        const at = (path[i - 1] + path[i]) * 0.5f;
        assert(abs(map.groundHeight(at.x, at.y, at.z, No.swim) - at.z) < 0.15f,
            "every short segment stays on the Arathi Basin slope");
    }
}
