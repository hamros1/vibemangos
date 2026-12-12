/**
 * How a node reaches the others of its cluster (docs/CLUSTER.md): a hook for each message the world sends
 * elsewhere, set by world/main.d when the node runs in a cluster and null when it runs alone. The world context holds
 * them (`WorldContext.cluster`); a part takes them with the rest of what it uses (docs/ARCHITECTURE.md,
 * "Dependencies").
 */
module dmangos.world.cluster.hooks;

import dmangos.cluster.protocol;
import dmangos.cluster.regions : Region;
import dmangos.world.objects.movement : Position;
import dmangos.world.session.whisper : WhisperFrom;
import dmangos.cluster.protocol : LookingForGroupListed, PartyAreaAura, ScriptQuestCredit;
import dmangos.world.character : Character;

/// See the module documentation.
final class ClusterHooks
{
    /// Sends a group command to the coordinator; null standalone and on the coordinator.
    void delegate(const ref GroupCommand command) forwardGroup;

    /// Sends a packet to every other node's players (with `staffOnly`, staff announcement recipients); null standalone.
    void delegate(ushort opcode, bool staffOnly, const(ubyte)[] body_) toEveryoneElsewhere;

    /// Sends a GM command to the node simulating its target; null standalone.
    void delegate(ushort node, const ref GmRemote command) gmRemote;
    /// `.cluster status`'s lines (`dmangos.world.cluster.status`); null: not clustered.
    string[] delegate() status;

    /// Sends a group member's share of a kill here to the node that simulates it; null when standalone.
    void delegate(ushort node, const ref KillShare share) killShareElsewhere;

    /// Asks node `node` for its player `member`'s full stats, for `requester` here; null standalone.
    void delegate(ushort node, ulong requester, ulong member) requestMemberStats;

    /// Sends a packet to a player another node simulates; null standalone.
    void delegate(ushort node, ulong guid, ushort opcode, const(ubyte)[] body_) deliverRemote;

    /**
     * Whether this node owns a cell of a map (docs/CLUSTER.md): in a cluster, as the regions say; alone, every cell
     * is this server's. One path for both: no caller asks which it is to know whether a cell is its own.
     */
    bool ownsCell(uint map, ulong cell)
    {
        return cellOwner is null || cellOwner(map, cell);
    }

    /// ditto: the cluster's answer (main.d sets it from the regions; a test, from what it stages).
    void ownsCell(bool delegate(uint map, ulong cell) owner)
    {
        cellOwner = owner;
    }

    /**
     * Whether the map's cells are shared out with other nodes (the node runs in a cluster): what the cluster alone
     * does (recovering another node's cells, retrying what a lost owner left) asks this, not `ownsCell`.
     */
    @property bool sharesCells() const
    {
        return cellOwner !is null;
    }

    private bool delegate(uint map, ulong cell) cellOwner;

    /**
     * In a cluster, where sessions are claimed when they start and released when they end (their
     * characters saved), so that an account plays on one node at a time; null standalone.
     */
    /// `held`: claimed again for a new coordinator after an earlier one granted it (`SessionClaim.held`).
    void delegate(uint account, ulong serial, bool held) claimSession;

    void delegate(uint account, ulong serial) releaseSession;

    ushort delegate(uint map, Position at, float radius) regionOwnerAround;

    bool delegate(ushort) gatewayReachable; /// whether a gateway can receive a saved handoff
    bool delegate(ushort) nodeReachable;    /// whether a node can receive a player moving to it (a link that stays)

    void delegate(Character, bool) announcePresence;

    /**
     * Reserves limited vendor stock on the creature's node, or reads it when `wanted` is zero.
     * `then` gets whether it was available and the current count. Null standalone.
     */
    void delegate(ushort owner, uint map, ulong creature, uint item, uint maxCount, uint incrTime, uint buyCount,
        uint wanted, void delegate(bool reserved, uint left) then) reserveStock;

    /// Gives reserved stock back to the node simulating the creature (a purchase that did not complete).
    void delegate(ushort owner, uint map, ulong creature, uint item, uint maxCount, uint count) releaseStock;

    /// Sends a whisper to a player another node simulates, which checks it there; null standalone.
    void delegate(ushort node, ulong guid, WhisperFrom from, string text) whisperRemote;

    /// The corpse's node owns the roll. Only the winner's node writes the award to inventory.
    bool delegate(ushort, const ref GroupLootRoll) sendRemoteGroupLoot;

    bool delegate(ushort) canSendLootCoins;

    bool delegate(ushort, const ref LootCoinShare) sendRemoteLootCoins;

    bool delegate(ushort, const ref QuestLootCheck) sendQuestLootCheck;

    bool delegate(ushort, const ref PartyQuest) sendPartyQuest;

    bool delegate(ushort, const ref PartySummon) sendPartySummon;

    bool delegate(ushort, const ref PartyHeal) sendPartyHeal;

    bool delegate(ushort, const ref PartyAreaAura) sendPartyAreaAura;

    bool delegate(ushort, const ref TotemWeaponEnchant) sendTotemWeaponEnchant;

    bool delegate(ushort, const ref MindVisionTarget) sendMindVisionTarget;

    bool delegate(ushort, const ref AreaDamage) sendAreaDamage;

    bool delegate(ushort, const ref GameObjectSpell) sendGameObjectSpell;

    bool delegate(ushort, const ref CreatureSwing) sendCreatureSwing;

    void delegate(ushort, const ref PeriodicResult) sendPeriodicResult;

    /// A database script's quest credit for a player another node simulates (`ScriptQuestCredit`).
    void delegate(ushort node, const ref ScriptQuestCredit credit)
        scriptQuestCreditElsewhere;

    /// 2.4.3: whether a player another node simulates is listed in the Looking For Group tool.
    void delegate(ushort node, const ref LookingForGroupListed listed)
        lookingForGroupListedElsewhere;
    /// ditto, arrived here: what this node does with it (`WorldContext.lookingForGroupListed`)
    void delegate(ulong player, bool listed) lookingForGroupListedHere;

    /// The fencing token of a battleground map's current grant, or zero during revocation.
    ulong delegate(uint map) battlegroundMapEpoch;

        bool delegate(ulong) owns;

    /// Creature loans: the coordinator owns their lifecycle, and a table entry reserves its spawn on every node. A
    /// loan sent to the coordinator; null standalone.
    void delegate(CreatureLoan) sendCreatureLoan;
    /// The lease the coordinator's table holds for spawn `spawn` (none: its creature's spawn is 0); null standalone.
    Region delegate(uint) creatureLease;

    /// Guild news for the other nodes; null standalone.
    void delegate(uint guild, bool arenaTeam) guildReloadElsewhere;

    /// Ask the shared battleground queue about this realm's rated arena team.
    void delegate(uint team, void delegate(bool) reply) arenaTeamQueued;

    /// ditto
    void delegate(uint guild, uint right, ushort opcode, const(ubyte)[] body_) guildBroadcastElsewhere;

    /// ditto
    void delegate(ushort node, ulong target, uint guild, ulong inviter, string inviterName, string guildName,
        bool arenaTeam) guildInviteElsewhere;

    /// Tells the other nodes a player here logged in or out (for its friends there); null standalone.
    void delegate(ulong guid, bool online, ubyte status, uint area, uint level, uint classId) announceFriendElsewhere;

    /// Sends a script's signal to another node; null standalone.
    void delegate(ushort node, const ref ScriptSignal signal) signalElsewhere;

    /**
     * A cluster node: whether its database has taken none of its writes for a while
     * (`ClusterNode.databaseStalledAfter`). It refuses logins and holds arrivals meanwhile: what it loaded could
     * miss its own unwritten saves, and what it saved of the player could not be written. Null: never.
     */
    bool delegate() writesStalled;
}
