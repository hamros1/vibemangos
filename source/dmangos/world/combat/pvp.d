/**
 * The PvP flag, the contested flag and the free-for-all flag: whether other players may attack this
 * one, and how zones, areas and fights set and clear the flags.
 *
 * $(UL
 *   $(LI `UNIT_FLAG_PVP` is the flag. It is set by the player's wish (`/pvp`, `PLAYER_FLAGS_PVP_DESIRED`),
 *        by an enforced area (an enemy capital; on a PvP realm enemy and contested territory), and by
 *        fighting flagged players. Each of these restarts a 5-minute timer; the flag goes when the
 *        timer runs out, and the timer only runs while none of them holds.)
 *   $(LI `PLAYER_FLAGS_CONTESTED_PVP` is set for 30 s by attacking a flagged player: a contested zone's
 *        guards (`FACTION_TEMPLATE_FLAG_ATTACK_PVP_ACTIVE_PLAYERS`) attack the player meanwhile.)
 *   $(LI `PLAYER_FLAGS_FFA_PVP` is set in the free-for-all arenas (areas with `AREA_FLAG_ARENA`, the
 *        Gurubashi Arena), and on a free-for-all realm everywhere but where the player rests.)
 *   $(LI The player's pets, charmed creatures and guardians carry its flags.)
 *   $(LI Arriving by teleport or by flight in an enforced area, the player is an Honorless Target
 *        (spell 2479) for a while: a kill of it gives no honor.)
 * )
 * Who may then attack whom is `dmangos.world.combat.relations.canAttack`.
 */
module dmangos.world.combat.pvp;

import std.typecons : Flag, No, Yes;

import dmangos.protocol.combat : ClientTogglePvP;
import dmangos.clientversion : isTbc;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.social.group : Groups;

/// The PvP flag's and the contested flag's timers, in milliseconds.
enum int pvpFlagMs = 300_000, pvpContestedMs = 30_000;

/// The realm types (`game_type` in the configuration) that are PvP realms, and the free-for-all one.
bool isPvPRealm(uint gameType) pure nothrow @nogc @safe
{
    return gameType == 1 || gameType == 8 || gameType == 16; // PvP, RP-PvP, free-for-all
}

/// ditto
bool isFreeForAllRealm(uint gameType) pure nothrow @nogc @safe
{
    return gameType == 16;
}

/// Whose a zone is.
enum AreaTeam : uint
{
    none = 0,       /// contested
    alliance = 2,
    horde = 4,
}

/// `AREA_FLAG_ARENA`, `AREA_FLAG_CAPITAL`
enum uint areaFlagArena = 0x80, areaFlagCapital = 0x100;

/// Spell 2479, Honorless Target: no honor for killing whoever has it.
enum uint spellHonorlessTarget = 2479;

/**
 * Whether a zone enforces PvP: whether it flags a player of `alliance` (or the Horde) for PvP, on a realm of
 * `gameType`. On every realm the other side's capitals and the zones its races begin in (`enemyStartZone`:
 * playercreateinfo's); on PvP realms all the other side's land and contested land too (WoWWiki "PvP flag", 2006-10:
 * "You enter a territory that is one of the beginning zones for the opposite faction", "You enter an opposing
 * factions capital city ... This applies even on PvE Realms", "Only applies to PvP Realms: You enter a contested
 * territory"; docs/FORMULAS.md "The PvP flag").
 */
bool enforcedPvPZone(uint zoneTeam, uint zoneFlags, bool alliance, uint gameType, bool enemyStartZone = false,
    bool inBattleground = false) pure nothrow @nogc @safe
{
    switch (zoneTeam)
    {
    case AreaTeam.alliance, AreaTeam.horde:
        if ((zoneTeam == AreaTeam.alliance) == alliance)
            return false; // at home
        return enemyStartZone || (zoneFlags & areaFlagCapital) || isPvPRealm(gameType);
    case AreaTeam.none:
        return isPvPRealm(gameType) || inBattleground;
    default:
        return false; // a sanctuary
    }
}

unittest
{
    enum normal = 0, pvp = 1;
    assert(enforcedPvPZone(AreaTeam.horde, areaFlagCapital, true, normal), "an enemy capital, on any realm");
    assert(enforcedPvPZone(AreaTeam.horde, 0, true, normal, true), "an enemy beginning zone, on any realm");
    assert(!enforcedPvPZone(AreaTeam.horde, 0, true, normal), "the rest of the enemy's land: not on a normal realm");
    assert(enforcedPvPZone(AreaTeam.horde, 0, true, pvp) && enforcedPvPZone(AreaTeam.none, 0, false, pvp),
        "enemy and contested land, on a PvP realm");
    assert(!enforcedPvPZone(AreaTeam.alliance, areaFlagCapital, true, pvp), "never at home");
    assert(!enforcedPvPZone(AreaTeam.none, 0, true, normal) && !enforcedPvPZone(6, 0, true, pvp));
}

/// See the module documentation.
final class PvP
{
    import dmangos.world.spells.aurahandlers : PlayerAuras;
    import dmangos.world.instances.battlefield : Battlefield;
    import dmangos.world.combat.duelhandlers : Dueling;
    import dmangos.world.creatures.guardians : Guardians;
    import dmangos.world.creatures.pethandlers : Pets;
    import dmangos.world.spells.spellhandlers : Spells;
    import dmangos.world.character.roles : peer, PlayerPresence;
    import dmangos.world.character : Character;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;

    import dmangos.world.core.worldenvironment : WorldEnvironment;

    private PlayerPresence me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        PlayerAuras auras;
        Battlefield battlefield;
        Dueling dueling;
        Guardians guardians;
        Pets pets;
        Spells spells;
    }

    private WorldEnvironment env;

    private Groups groups;

    ///
    this(Character me, WorldEnvironment env, Groups groups)
    {
        this.me = me;
        this.character = me;
        this.env = env;
        this.groups = groups;
    }

    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.world.data.clientdata : Team;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.social.group : GroupUpdate;
    import dmangos.protocol.updatefields;
    import dmangos.world.combat.relations : mirrorPvpByte, PlayerFlagsPvP;
    import dmangos.world.combat.pvp;

    private
    {
        bool pvpInCombat;          // fighting a flagged player (until out of combat)
        bool pvpEnforcedArea;      // in a zone that flags the player
        int pvpTimer;              // milliseconds until the PvP flag may go
        int pvpContestedTimer;     // milliseconds until the contested flag may go
        bool pvpArrivedFar;        // a teleport or flight ended: the next zone check may make it honorless
    }

    /// The client toggles PvP: a byte sets the wish to fight players, none toggles it.
    @Handles(Opcode.CMSG_TOGGLE_PVP, WorldState.inWorld)
    void handleTogglePvP(const ClientTogglePvP request)
    {
        const desired = request.on.isNull ? !hasPlayerFlag(PlayerFlagsPvP.desired) : request.on.get != 0;
        setPlayerFlag(PlayerFlagsPvP.desired, desired);
        if (desired)
            updatePvP(Yes.state);
        me.flushPlayerChanges();
    }

    /// Whether the player has the PvP flag.
    package(dmangos.world) @property bool isPvP() const
    {
        return me.state.values.hasAnyFlag!UNIT_FIELD_FLAGS(UnitFlags.pvp);
    }

    /// Whether the player has the contested flag.
    package(dmangos.world) @property bool isPvPContested() const
    {
        return hasPlayerFlag(PlayerFlagsPvP.contested);
    }

    /// Whether the player has the free-for-all flag.
    @property bool isFreeForAll() const
    {
        return hasPlayerFlag(PlayerFlagsPvP.freeForAll);
    }

    package(dmangos.world) bool hasPlayerFlag(uint flag) const
    {
        return me.state.values.hasAnyFlag!PLAYER_FLAGS(flag);
    }

    private void setPlayerFlag(uint flag, bool on)
    {
        const flags = me.state.values.get!PLAYER_FLAGS;
        me.state.values.set!PLAYER_FLAGS(on ? flags | flag : flags & ~flag);
        mirrorPvpByte(me.state.values, me.state.values.get!PLAYER_FLAGS);
        pvpFlagsToCreatures();
    }

    /// The flag on the player and its controlled creatures; its group hears.
    void setPvP(bool on)
    {
        const flags = me.state.values.unitFlags;
        me.state.values.set!UNIT_FIELD_FLAGS(on ? flags | UnitFlags.pvp : flags & ~UnitFlags.pvp);
        mirrorPvpByte(me.state.values, me.state.values.get!PLAYER_FLAGS);
        pvpFlagsToCreatures();
        if (auto group = groups.of(me.state.guid))
            group.updatePlayerOutOfRange(character, GroupUpdate.status);
    }

    /// Controlled creatures carry the player's PvP flag and the player flags the relations read.
    private void pvpFlagsToCreatures()
    {
        const on = isPvP;
        const playerFlags = me.state.values.get!PLAYER_FLAGS;
        void carry(Creature creature)
        {
            const flags = creature.values.unitFlags;
            const byte2 = creature.values.getByte!UNIT_FIELD_BYTES_2(1);
            if (((flags & UnitFlags.pvp) != 0) != on)
                creature.values.set!UNIT_FIELD_FLAGS(on ? flags | UnitFlags.pvp : flags & ~UnitFlags.pvp);
            mirrorPvpByte(creature.values, playerFlags);
            if (creature.values.unitFlags != flags || creature.values.getByte!UNIT_FIELD_BYTES_2(1) != byte2)
                me.map.flushObjectChanges(creature);
            creature.controllerPlayerFlags = playerFlags;
        }
        if (auto pet = pets.ownPet)
            carry(pet);
        foreach (guardian; guardians.ownGuardians())
            carry(guardian);
    }

    /**
     * Flagged now, for 5 minutes more (`state`); or, the timer run out (or
     * `overriding`), unflagged.
     */
    void updatePvP(Flag!"state" state, Flag!"overriding" overriding = No.overriding)
    {
        if (!state || overriding)
        {
            if ((pvpTimer == 0 || overriding) && isPvP != state)
            {
                setPvP(state);
                pvpTimer = 0;
            }
        }
        else
        {
            if (!isPvP)
                setPvP(on: true);
            pvpTimer = pvpFlagMs;
        }
    }

    /// As `updatePvP`, for the contested flag and 30 s.
    void updatePvPContested(bool state, bool overriding = false)
    {
        if (!state || overriding)
        {
            if ((pvpContestedTimer == 0 || overriding) && isPvPContested != state)
            {
                setPlayerFlag(PlayerFlagsPvP.contested, state);
                pvpContestedTimer = 0;
            }
        }
        else
        {
            if (!isPvPContested)
                setPlayerFlag(PlayerFlagsPvP.contested, on: true);
            pvpContestedTimer = pvpContestedMs;
        }
    }

    /// The flags' timers, every tick: they run only while nothing keeps the flag.
    package(dmangos.world) void update(int diff)
    {
        const kept = pvpInCombat || pvpEnforcedArea || hasPlayerFlag(PlayerFlagsPvP.desired);
        if (!kept && pvpTimer > 0 && battlefield.current() is null)
            pvpTimer = pvpTimer > diff ? pvpTimer - diff : 0;
        if (!pvpInCombat && pvpContestedTimer > 0)
            pvpContestedTimer = pvpContestedTimer > diff ? pvpContestedTimer - diff : 0;
        const before = me.state.values.unitFlags, beforeFlags = me.state.values.get!PLAYER_FLAGS;
        updatePvP(No.state);
        updatePvPContested(state: false);
        if (before != me.state.values.unitFlags || beforeFlags != me.state.values.get!PLAYER_FLAGS)
            me.flushPlayerChanges();
    }

    /// Out of combat, out of PvP combat.
    package(dmangos.world) void pvpLeftCombat()
    {
        pvpInCombat = false;
    }

    /// Keep the PvP state of the live character as its simulation changes nodes.
    void writePvPHandoff(ref ByteWriter w)
    {
        w.put(isPvP);
        w.put(me.state.values.get!PLAYER_FLAGS & handoffPvPFlags);
        w.put(pvpTimer);
        w.put(pvpContestedTimer);
        w.put(pvpEnforcedArea);
        w.put(pvpArrivedFar);
    }

    void readPvPHandoff(ref ByteReader r)
    {
        const flags = me.state.values.unitFlags;
        me.state.values.set!UNIT_FIELD_FLAGS(r.read!bool ? flags | UnitFlags.pvp : flags & ~UnitFlags.pvp);
        me.state.values.set!PLAYER_FLAGS((me.state.values.get!PLAYER_FLAGS & ~handoffPvPFlags) | r.read!uint);
        mirrorPvpByte(me.state.values, me.state.values.get!PLAYER_FLAGS);
        pvpTimer = r.read!int;
        pvpContestedTimer = r.read!int;
        pvpEnforcedArea = r.read!bool;
        pvpArrivedFar = r.read!bool;
    }

    private enum handoffPvPFlags = PlayerFlagsPvP.desired | PlayerFlagsPvP.contested | PlayerFlagsPvP.freeForAll;

    /**
     * The zone changed: an enforced area flags the player. Arriving there by teleport or
     * flight, it is an Honorless Target.
     */
    package(dmangos.world) void pvpZoneChanged(uint zone)
    {
        const entry = env.clientData.areas.lookup(zone);
        if (entry is null)
            return;
        const alliance = env.clientData.teamForRace(me.state.race) == Team.alliance;
        bool enemyStart; // a zone the other side's races begin in (playercreateinfo)
        foreach (key, ref info; env.worldData.playerInfo)
            if (info.zone == zone && (env.clientData.teamForRace(cast(ubyte)(key >> 8)) == Team.alliance) != alliance)
            {
                enemyStart = true;
                break;
            }
        pvpEnforcedArea = enforcedPvPZone(entry.team, entry.flags, alliance, env.settings.gameType, enemyStart);
        if (pvpEnforcedArea)
            updatePvP(Yes.state);
        // 2.4.3: a sanctuary (Shattrath, `AREA_FLAG_SANCTUARY`) takes the PvP and free-for-all flags off, and marks the
        // player one no player attacks (`PLAYER_FLAGS_SANCTUARY`; CMaNGOS-tbc `Player::UpdateZone`)
        static if (isTbc)
        {
            enum uint areaFlagSanctuary = 0x800;
            const sanctuary = (entry.flags & areaFlagSanctuary) != 0;
            setPlayerFlag(PlayerFlagsPvP.sanctuary, sanctuary);
            if (sanctuary)
            {
                updatePvP(No.state, Yes.overriding);
                setPlayerFlag(PlayerFlagsPvP.freeForAll, on: false);
            }
        }
        if (pvpArrivedFar)
        {
            pvpArrivedFar = false;
            if (pvpEnforcedArea)
                if (const spell = env.worldData.spells.spell(spellHonorlessTarget))
                    spells.castSpell(spell, SpellTargets(TargetFlags.self, 0), Yes.triggered, 0);
        }
    }

    /// The area changed: the free-for-all arenas.
    package(dmangos.world) void pvpAreaChanged(uint area)
    {
        const entry = env.clientData.areas.lookup(area);
        const arena = ((entry !is null && (entry.flags & areaFlagArena)) || inMixedBattleground()) && !me.state.gmTagOn;
        if (arena)
            setPlayerFlag(PlayerFlagsPvP.freeForAll, on: true);
        else if (isFreeForAll && !isFreeForAllRealm(env.settings.gameType))
            setPlayerFlag(PlayerFlagsPvP.freeForAll, on: false);
    }

    /// Whether the player is in a battleground whose sides are mixed (`dmangos.world.instances.samefaction`).
    private bool inMixedBattleground()
    {
        import dmangos.world.instances.samefaction : mixedSides;

        auto copy = battlefield.current();
        return copy !is null && mixedSides(copy, env.clientData);
    }

    /// A teleport or a flight ended: the next zone check decides whether the player is honorless.
    package(dmangos.world) void pvpArrived()
    {
        pvpArrivedFar = true;
    }

    /**
     * This player was hit by `attacker`: a hit between players (not duellists) flags the attacker if
     * the victim is flagged, and the victim if the attacker is; the attacker becomes contested.
     */
    package(dmangos.world) void pvpHitBy(Character attacker, bool attackerFlagged)
    {
        if (attacker is null || attacker is character || dueling.duelingWith(attacker.state.guid))
            return;
        flagFromPvPHit(attackerFlagged);
        if (isPvP)
            attacker.pvp.attackedFlaggedPlayer();
    }

    package void flagFromPvPHit(bool attackerFlagged)
    {
        if (attackerFlagged)
        {
            pvpInCombat = true;
            updatePvP(Yes.state);
        }
    }

    package(dmangos.world) void attackedFlaggedPlayer()
    {
        // Fighting a flagged player ends Stealth, Divine Shield and the like (`PVP_ACTIVE_CANCELS`).
        import dmangos.world.spells.auras : AuraInterrupt;

        auras.interrupt(AuraInterrupt.pvpActiveCancels);
        pvpInCombat = true;
        updatePvP(Yes.state);
        updatePvPContested(state: true);
        me.flushPlayerChanges();
    }

    /// Healing a flagged player flags the helper, in combat or not ("If you cast a healing spell or resurrect a
    /// flagged player, your flag will go up", WoWWiki "PvP flag", 2006-10; docs/FORMULAS.md "The PvP flag").
    package(dmangos.world) void pvpAssisted(Character other)
    {
        if (other !is null && other !is character)
            pvpAssisted(other.pvp.isPvP, other.pvp.isPvPContested, other.pvp.pvpInCombat);
    }

    package(dmangos.world) @property bool inPvPCombat() const
    {
        return pvpInCombat;
    }

    package(dmangos.world) void pvpAssisted(bool flagged, bool contested, bool fighting)
    {
        if (!flagged)
            return;
        if (fighting)
            pvpInCombat = true;
        updatePvP(Yes.state);
        if (contested)
            updatePvPContested(state: true);
    }
}

// The player's side is tested in `dmangos.world.character`, where the mixins are (their methods are
// out of other modules' reach).
