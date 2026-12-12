/**
 * Who may attack whom: how units react to each other, whether one may attack another at all, and
 * whether it may now. The rules are the client's own, so server and client agree.
 *
 * A unit is described by a `Relating`: its unit flags, its faction template, and for a player its
 * race and class (the base reputation of `Faction.dbc` decides how it stands to factions that have
 * reputation). Characters' saved reputations are not loaded yet, so a player stands at its base
 * reputation with every faction, and is at war with those `Faction.dbc` starts it at war with.
 * Duels, free-for-all PvP and reactions forced by auras come with their systems.
 */
module dmangos.world.combat.relations;

import dmangos.world.data.clientdata : ClientData, FactionEntry, FactionTemplateEntry;
import dmangos.world.core.defines : UnitFlags;
import dmangos.world.character.reputation : Reputation;
import dmangos.clientversion : isTbc, isWotlk;

/// How one unit stands to another, or a player to a faction: hated to exalted.
enum ReputationRank : ubyte
{
    hated,
    hostile,
    unfriendly,
    neutral,
    friendly,
    honored,
    revered,
    exalted,
}

/// What the relations need of a unit.
struct Relating
{
    uint unitFlags;                         /// `UNIT_FIELD_FLAGS`
    const(FactionTemplateEntry)* template_; /// null if its faction template is unknown
    bool player;                            /// a player (the only player-controlled units yet)
    uint raceMask, classMask;               /// a player's, for its base reputations
    bool alive = true;
    ulong duelArbiter;                      /// `PLAYER_DUEL_ARBITER`: the duel's flag
    uint duelTeam;                          /// `PLAYER_DUEL_TEAM`: 1 or 2 while the duel is on, else 0
    const(Reputation) reputation;           /// a player's standings; null: its race's and class's base ones
    uint playerFlags;                       /// `PLAYER_FLAGS` of the player it is or that controls it (FFA, contested)
    bool playerOwned;                       /// a player's pet, totem or guardian: it has a controlling player
    ulong controller;                       /// the player in control: the player itself, or a pet's owner; 0: none
    bool mounted;                           /// a player on its mount (or a flight's): it may start no attack
    const(ReputationRank[uint])* forced;    /// a player's reactions forced by auras, by faction (`SPELL_AURA_FORCE_REACTION`)
    bool flaggedFirst;                      /// Hardcore: a player attacks another only flagged for PvP itself

    /// A unit no player controls: a creature, or a game object's faction.
    static Relating nonPlayer(uint unitFlags, const(FactionTemplateEntry)* template_, bool alive = true) pure nothrow @nogc @safe
        => Relating(unitFlags, template_, alive: alive);

    /// Whether a player is in control: a player, or a unit one controls.
    @property bool hasControllingPlayer() const pure nothrow @nogc @safe
    {
        return player || playerOwned;
    }

    /// In a free-for-all area (`PLAYER_FLAGS_FFA_PVP` of its controlling player).
    @property bool freeForAll() const pure nothrow @nogc @safe
    {
        return hasControllingPlayer && (playerFlags & PlayerFlagsPvP.freeForAll) != 0;
    }

    /// Contested: attacked a flagged player of late (`PLAYER_FLAGS_CONTESTED_PVP`).
    @property bool contested() const pure nothrow @nogc @safe
    {
        return hasControllingPlayer && (playerFlags & PlayerFlagsPvP.contested) != 0;
    }

    bool hasFlag(uint flag) const pure nothrow @nogc @safe
    {
        return (unitFlags & flag) != 0;
    }

    @property bool playerControlled() const pure nothrow @nogc @safe
    {
        return hasFlag(UnitFlags.playerControlled);
    }
}

/// The `PLAYER_FLAGS` the relations read.
enum PlayerFlagsPvP : uint
{
    freeForAll = 0x80,   /// `PLAYER_FLAGS_FFA_PVP`
    contested = 0x100,   /// `PLAYER_FLAGS_CONTESTED_PVP`: contested guards attack it
    desired = 0x200,     /// `PLAYER_FLAGS_PVP_DESIRED`: the player turned PvP on
    sanctuary = 0x10000, /// 2.4.3's `PLAYER_FLAGS_SANCTUARY`: in a sanctuary (Shattrath), no player attacks it
}

/**
 * 3.3.5a moved the PvP, free-for-all and sanctuary marks into `UNIT_FIELD_BYTES_2`'s second byte, and the client
 * reads only that: it attacks a player-controlled unit carrying 0x01 when neither side carries 0x08, or both carry
 * 0x04 (`UNIT_FLAG_PVP_ENABLING` and the player flags it ignores; the client's `CGUnit_C::CanAttack`, baaronz/decomp
 * Unit_C.cpp). This byte, from the unit flags and the player flags the server keeps.
 */
ubyte pvpByte(uint unitFlags, uint playerFlags) pure nothrow @nogc @safe
{
    import dmangos.world.core.defines : UnitFlags;

    return cast(ubyte)(((unitFlags & UnitFlags.pvp) ? 0x01 : 0) | ((playerFlags & PlayerFlagsPvP.freeForAll) ? 0x04 : 0)
        | ((playerFlags & PlayerFlagsPvP.sanctuary) ? 0x08 : 0));
}

/// The bits of that byte `pvpByte` decides.
enum ubyte pvpByteMask = 0x01 | 0x04 | 0x08;

/// 3.3.5a: `v`'s PvP byte, from its unit flags and `playerFlags` (its own, or its controlling player's); the byte's
/// other bits kept.
void mirrorPvpByte(V)(ref V v, uint playerFlags)
{
    static if (isWotlk)
    {
        import dmangos.world.objects.updatefields : UNIT_FIELD_BYTES_2, UNIT_FIELD_FLAGS;

        const was = v.getByte!UNIT_FIELD_BYTES_2(1);
        const now = cast(ubyte)((was & ~pvpByteMask) | pvpByte(v.unitFlags, playerFlags));
        if (now != was)
            v.setByte!UNIT_FIELD_BYTES_2(1, now);
    }
}

unittest
{
    import dmangos.world.core.defines : UnitFlags;

    assert(pvpByte(UnitFlags.pvp, 0) == 0x01 && pvpByte(0, PlayerFlagsPvP.freeForAll | PlayerFlagsPvP.sanctuary) == 0x0C);
    assert(pvpByte(UnitFlags.playerControlled, PlayerFlagsPvP.desired) == 0);
}

/// `FACTION_TEMPLATE_FLAG_ATTACK_PVP_ACTIVE_PLAYERS`: a contested zone's guards, who attack contested players.
enum uint factionTemplateContestedGuard = 0x1000;

/// `FACTION_TEMPLATE_FLAG_ASSIST_PLAYERS`: a faction whose creatures carry the PvP flag.
enum uint factionTemplateAssistPlayers = 0x800;

/// `FACTION_FLAG_AT_WAR` of `Faction.dbc`'s reputation flags.
private enum uint factionFlagAtWar = 0x02;

/// The rank a reputation standing falls in.
ReputationRank reputationToRank(int standing) pure nothrow @nogc @safe
{
    static immutable int[8] pointsInRank = [36_000, 3000, 3000, 3000, 6000, 12_000, 21_000, 1000];
    int limit = 42_999 + 1; // Reputation_Cap + 1
    foreach_reverse (rank, points; pointsInRank)
    {
        limit -= points;
        if (standing >= limit)
            return cast(ReputationRank) rank;
    }
    return ReputationRank.hated;
}

/// A player's base standing with a faction (by race and class), and whether it starts at war.
private int baseReputation(const Relating player, const(FactionEntry)* faction, out bool atWar) pure nothrow @nogc
{
    const index = faction.indexFitTo(player.raceMask, player.classMask);
    if (index < 0)
        return 0;
    atWar = (faction.reputationFlags[index] & factionFlagAtWar) != 0;
    return faction.baseRepValue[index];
}

/// How one faction template reacts to another: by their enemy and friend groups and factions.
ReputationRank factionReaction(const(FactionTemplateEntry)* self, const(FactionTemplateEntry)* other)
    pure nothrow @nogc
in (self !is null && other !is null)
{
    if (other.groupMask & self.enemyGroupMask)
        return ReputationRank.hostile;
    if (self.enemyFactions[0] && other.faction)
        foreach (f; self.enemyFactions)
            if (f == other.faction)
                return ReputationRank.hostile;
    if (other.groupMask & self.friendGroupMask)
        return ReputationRank.friendly;
    if (self.friendFactions[0] && other.faction)
        foreach (f; self.friendFactions)
            if (f == other.faction)
                return ReputationRank.friendly;
    if (self.groupMask & other.friendGroupMask)
        return ReputationRank.friendly;
    if (other.friendFactions[0] && self.faction)
        foreach (f; other.friendFactions)
            if (f == self.faction)
                return ReputationRank.friendly;
    return ReputationRank.neutral;
}

/// A faction template's reaction to a unit.
ReputationRank factionReaction(const(FactionTemplateEntry)* self, const Relating unit, const ClientData client)
{
    if (self is null || unit.template_ is null)
        return ReputationRank.neutral;
    if (unit.contested && (self.flags & factionTemplateContestedGuard))
        return ReputationRank.hostile;
    if (unit.playerControlled && unit.player)
    {
        if (const rank = unit.forced is null ? null : self.faction in *unit.forced) // a disguise (`GetForcedRankIfAny`)
            return *rank;
        const faction = client.factions.lookup(self.faction);
        if (faction !is null && faction.hasReputation)
        {
            if (unit.reputation !is null)
                return unit.reputation.rankWith(faction);
            bool atWar;
            return reputationToRank(baseReputation(unit, faction, atWar));
        }
    }
    return factionReaction(self, unit.template_);
}

/**
 * How `self` stands to `unit`. `sameGroup` says whether two players are in
 * one group (they are friends whatever their factions).
 */
ReputationRank reactionTo(const Relating self, const Relating unit, const ClientData client,
    bool sameGroup = false)
{
    // A player and what it controls (its pet, its totems), or two things one player controls: friends.
    if (self.controller && self.controller == unit.controller)
        return ReputationRank.friendly;
    if (self.playerControlled)
    {
        if (unit.playerControlled)
        {
            // Two players, or what they control: their players' duel, group and free-for-all, then their factions
            // (a flagged ally's pet is no enemy: audit 2026-12-01, R12); something no player controls, neutral.
            if (!self.hasControllingPlayer || !unit.hasControllingPlayer)
                return ReputationRank.neutral;
            // Duelists: enemies of each other while their duel lasts.
            if (self.duelTeam && unit.duelTeam && self.duelArbiter == unit.duelArbiter)
                return self.duelTeam != unit.duelTeam ? ReputationRank.hostile : ReputationRank.friendly;
            if (sameGroup)
                return ReputationRank.friendly;
            if (self.freeForAll && unit.freeForAll)
                return ReputationRank.hostile;
        }
        if (self.player && unit.template_ !is null)
        {
            // A contested player and a contested zone's guards: enemies.
            if (const rank = self.forced is null ? null : unit.template_.faction in *self.forced) // a disguise, first
                return *rank;
            if (self.contested && (unit.template_.flags & factionTemplateContestedGuard))
                return ReputationRank.hostile;
            const faction = client.factions.lookup(unit.template_.faction);
            // A faction with a reputation: at war or not decides.
            if (faction !is null && faction.hasReputation)
            {
                if (self.reputation !is null)
                    return self.reputation.atWarWith(faction) ? ReputationRank.hostile : ReputationRank.friendly;
                bool atWar;
                baseReputation(self, faction, atWar);
                return atWar ? ReputationRank.hostile : ReputationRank.friendly;
            }
        }
    }
    return factionReaction(self.template_, unit, client);
}

/// Whether `self` is hostile to `unit` (below unfriendly).
bool isEnemy(const Relating self, const Relating unit, const ClientData client, bool sameGroup = false)
{
    return reactionTo(self, unit, client, sameGroup) < ReputationRank.unfriendly;
}

/// Whether `self` is friendly to `unit` (above neutral).
bool isFriend(const Relating self, const Relating unit, const ClientData client, bool sameGroup = false)
{
    return reactionTo(self, unit, client, sameGroup) > ReputationRank.neutral;
}

/// Whether `self` may attack `unit` at all (duelists each other; no free-for-all yet).
bool canAttack(const Relating self, const Relating unit, const ClientData client, bool sameGroup = false)
{
    enum uint mask = UnitFlags.spawning | UnitFlags.notAttackable1 | UnitFlags.untargetable | UnitFlags.taxiFlight
        | UnitFlags.uninteractible;
    if (unit.hasFlag(mask))
        return false;
    // Immunity and sanctuary, both ways.
    if (self.playerControlled ? unit.hasFlag(UnitFlags.immuneToPlayer) : unit.hasFlag(UnitFlags.immuneToNpc))
        return false;
    if (unit.playerControlled ? self.hasFlag(UnitFlags.immuneToPlayer) : self.hasFlag(UnitFlags.immuneToNpc))
        return false;
    // Never what the same player controls: a hunter's own pet, flagged for PvP or not.
    if (self.controller && self.controller == unit.controller)
        return false;
    if (self.playerControlled || unit.playerControlled)
    {
        if (self.playerControlled && unit.playerControlled)
        {
            if (self.duelTeam && unit.duelTeam && self.duelArbiter == unit.duelArbiter)
                return self.duelTeam != unit.duelTeam;
            // (2.4.3: a sanctuary's players, or their pets, attack none and are attacked by none, but in a duel)
            if (isTbc && self.hasControllingPlayer && unit.hasControllingPlayer
                    && ((self.playerFlags | unit.playerFlags) & PlayerFlagsPvP.sanctuary))
                return false;
            if (isFriend(self, unit, client, sameGroup))
                return false;
            if (!self.hasControllingPlayer || !unit.hasControllingPlayer)
                return true;
            // The target's PvP flag decides (a pet carries its owner's), or both in a free-for-all; on a Hardcore
            // realm the attacker's too (warcraft.wiki.gg "Classic Hardcore": flagged itself first).
            if (self.freeForAll && unit.freeForAll)
                return true;
            return unit.hasFlag(UnitFlags.pvp) && (!self.flaggedFirst || self.hasFlag(UnitFlags.pvp));
        }
        // A creature may attack a player at war with its faction, friend or not.
        if (!self.playerControlled && unit.player && unit.reputation !is null && self.template_ !is null)
            if (const faction = client.factions.lookup(self.template_.faction))
                if (faction.hasReputation && unit.reputation.atWarWith(faction))
                    return true;
        return !isFriend(self, unit, client, sameGroup);
    }
    return isEnemy(self, unit, client) || isEnemy(unit, self, client);
}

/// Whether `self` may attack `unit` now: both alive, and `self` not mounted (`Unit::CanAttackNow`).
bool canAttackNow(const Relating self, const Relating unit, const ClientData client, bool sameGroup = false)
{
    return self.alive && !self.mounted && unit.alive && canAttack(self, unit, client, sameGroup);
}

unittest
{
    import dmangos.world.tests.testdata : testClientData;

    auto client = testClientData();
    // Templates: 1 Alliance players, 2 Horde players, 3 a hostile beast, 4 a neutral beast, 5 a Stormwind guard.
    enum uint alliance = 2, horde = 4, monsters = 8, players = 1;
    auto templates = [FactionTemplateEntry(1, 1, 0, players | alliance, alliance, monsters),
        FactionTemplateEntry(2, 2, 0, players | horde, horde, monsters),
        FactionTemplateEntry(3, 22, 0, monsters, 0, players), FactionTemplateEntry(4, 31, 0, 0, 0, 0),
        FactionTemplateEntry(5, 11, 0, alliance, alliance, monsters)];
    Relating unit(uint t, bool player = false, uint flags = 0)
    {
        return Relating(flags | (player ? UnitFlags.playerControlled : 0), &templates[t - 1], player, 1, 1);
    }
    auto human = unit(1, true), orc = unit(2, true), wolf = unit(3), deer = unit(4), guard = unit(5);

    assert(reactionTo(human, wolf, client) == ReputationRank.hostile && canAttack(human, wolf, client));
    assert(reactionTo(human, deer, client) == ReputationRank.neutral && canAttack(human, deer, client),
        "neutral creatures may be attacked");
    assert(reactionTo(human, guard, client) == ReputationRank.friendly && !canAttack(human, guard, client));
    assert(!canAttack(orc, human, client), "the other faction, not flagged for PvP");
    auto flagged = unit(1, true, UnitFlags.pvp);
    assert(canAttack(orc, flagged, client) && !canAttack(human, unit(2, true, UnitFlags.pvp), client, true),
        "flagged for PvP, unless in one group");
    auto hardcoreOrc = orc;
    hardcoreOrc.flaggedFirst = true;
    assert(!canAttack(hardcoreOrc, flagged, client), "Hardcore: the attacker not flagged itself");
    hardcoreOrc.unitFlags |= UnitFlags.pvp;
    assert(canAttack(hardcoreOrc, flagged, client), "Hardcore: both flagged");
    assert(!canAttack(human, unit(3, false, UnitFlags.uninteractible), client));
    assert(!canAttack(human, unit(3, false, UnitFlags.immuneToPlayer), client));
    wolf.alive = false;
    assert(!canAttackNow(human, wolf, client) && canAttack(human, wolf, client));
    wolf.alive = true;
    human.mounted = true;
    assert(!canAttackNow(human, wolf, client) && canAttack(human, wolf, client), "no attack started mounted");
    human.mounted = false;
    // A disguise forces the reaction to a faction both ways (the wolf's faction 22 friendly).
    const ReputationRank[uint] disguise = [22: ReputationRank.friendly];
    Relating disguised = Relating(UnitFlags.playerControlled, &templates[0], player: true, raceMask: 1, classMask: 1);
    disguised.forced = &disguise;
    assert(reactionTo(disguised, wolf, client) == ReputationRank.friendly && !canAttack(disguised, wolf, client));
    assert(reactionTo(wolf, disguised, client) == ReputationRank.friendly && !canAttack(wolf, disguised, client));

    assert(reputationToRank(0) == ReputationRank.neutral && reputationToRank(-1) == ReputationRank.unfriendly);
    assert(reputationToRank(3000) == ReputationRank.friendly && reputationToRank(-42_000) == ReputationRank.hated);
    assert(reputationToRank(42_000) == ReputationRank.exalted);
}

// A player and its own pet: friends, and never to be attacked by each other, flagged for PvP or not (the
// pet carries its owner's flag). Another player's flagged pet can be, by a flagged player.
unittest
{
    import dmangos.world.tests.testdata : testClientData;

    auto client = testClientData();
    const alliance = client.factionTemplates.lookup(1);
    Relating hunter = Relating(UnitFlags.playerControlled | UnitFlags.pvp, alliance, player: true, raceMask: 1, classMask: 4);
    hunter.controller = 7;
    Relating pet = Relating(UnitFlags.playerControlled | UnitFlags.pvp, alliance);
    pet.playerOwned = true;
    pet.controller = 7;
    assert(!canAttack(hunter, pet, client) && !canAttack(pet, hunter, client), "its own pet, flagged or not");
    assert(reactionTo(hunter, pet, client) == ReputationRank.friendly);

    Relating stranger = hunter;
    stranger.controller = 8;
    assert(canAttack(stranger, pet, client), "another flagged player may attack a flagged pet");
    pet.unitFlags &= ~UnitFlags.pvp;
    stranger.unitFlags &= ~UnitFlags.pvp;
    assert(!canAttack(stranger, pet, client), "not flagged: no");
}
