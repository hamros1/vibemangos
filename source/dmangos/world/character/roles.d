/**
 * The roles of a player that its parts use, and how a part is handed the other parts it calls.
 *
 * A part of a player (`Travel`, `Spells`, `QuestLog`, ...) names the player `me`, by the roles it uses of it:
 * `PlayerPresence`, `PlayerReplies`, and `PlayerAccess`. `PlayerInWorld` combines presence and replies.
 * `ConnectedPlayer` adds connection details, and `PlayerSelf` adds access. The fields for other parts are marked
 * `@peer`. The player hands them over once all its parts exist (`handPeers`), because parts can call each other both
 * ways. A part that still needs the whole `Character`
 * (to pass it on, or for a member no role has yet) keeps it as `character`; tools/harness/reach-lint.py records what
 * it reaches through that, and the peers each part names.
 */
module dmangos.world.character.roles;

import std.typecons : Flag, No;

import dmangos.auth.accounts : AccountLevel;
import dmangos.cluster.protocol : SimulationOwner;
import dmangos.protocol.opcodes : Opcode;
import dmangos.protocol.packet : Packet;
import dmangos.world.character : InventorySave;
import dmangos.world.character.inventory : Inventory;
import dmangos.world.character.player : PlayerState;
import dmangos.world.combat.unit : UnitRef;
import dmangos.world.core.map : Map;
import dmangos.world.data.database : WorldAccount;
import dmangos.world.session.inworld : ArrivalAction;

/// The player in the world: its state, where it is, and what it changed, sent and saved.
interface PlayerPresence
{
    /// Its state, while it is in the world (null before).
    @property const(PlayerState) state() const;
    /// ditto, to change
    @property PlayerState state();

    /// It as a unit on its map.
    @property UnitRef unit();

    /// The map it is on.
    @property Map map();

    /// The dungeon instance it is in (0: none).
    @property uint instanceId() const;

    /// Whether it is between the two halves of a far teleport.
    @property bool transferring() const;

    /// Milliseconds on the server's clock, as movement packets carry them.
    uint serverTime();

    /// Seconds since it entered the world.
    uint secondsInWorld();

    /// Its inventory (its state's).
    @property Inventory inventory();

    /**
     * An action at another node's creature (its replica here): the player moves to that node, and
     * does it there (`performArrivalAction`). True if it moved.
     */
    bool actAtReplica(ulong target, ArrivalAction action);

    /// Sends its changed fields to itself (if `toSelf`) and to those who see it.
    void flushPlayerChanges(bool toSelf = true, bool syncPowers = true);

    /// Sends what changed in its inventory, and saves it.
    void flushInventory(Flag!"moneyChanged" moneyChanged = No.moneyChanged);
    /// ditto, saved as `save` says
    void flushInventory(InventorySave save);
}

/// What its client is told: packets and system messages.
interface PlayerReplies
{
    /// Frames and queues a packet for its client.
    void deliver(Opcode opcode, const(ubyte)[] body_);
    /// ditto, a packet of `dmangos.protocol`
    void deliver(const Packet packet);

    /// The body of a message `send` serialized.
    void sendBody(Opcode opcode, const(ubyte)[] body_);

    /// A message struct, serialized.
    final void send(T)(auto ref const T packet)
    {
        import dmangos.serialization : serialized;

        sendBody(T.opcode, serialized(packet));
    }

    /// A system message.
    void systemMessage(string text);
    /// ditto, in light red
    void redSystemMessage(string text);
    /// ditto, in green
    void greenSystemMessage(string text);
    /// ditto, in light blue
    void blueSystemMessage(string text);

    /// A message in the middle of the screen.
    void sendNotification(string text);
}

/// Who plays it and what staff access the account grants.
interface PlayerAccess
{
    /// Its account.
    @property ref inout(WorldAccount) account() inout;

    /// The account's security level.
    @property AccountLevel security() const;

    /// Whether the account's roles grant the named capability.
    bool allowsStaff(string capability) const;

    /// Whether the account has staff access.
    @property bool isStaff() const;
}

/// The player's state in the world and the replies it sends to its client.
interface PlayerInWorld : PlayerPresence, PlayerReplies
{
}

/// The player in the world with the connection details used for routing and logging.
interface ConnectedPlayer : PlayerInWorld
{
    /// The gateway its client came through (`node` 0: none).
    @property const(SimulationOwner) gatewayHome() const;

    /// Its client's address, for the log.
    @property string remoteAddress() const;
}

/// The connected player, for parts that need the player's account or access as well.
interface PlayerSelf : ConnectedPlayer, PlayerAccess
{
}

/// Marks a part's field that holds another part of the same player, of the same name as `Character`'s.
enum peer;

/// Whether `Part` names a peer.
enum bool hasPeers(Part) = () {
    bool found;
    static foreach (i; 0 .. Part.tupleof.length)
        static foreach (mark; __traits(getAttributes, Part.tupleof[i]))
            static if (__traits(isSame, mark, peer))
                found = true;
    return found;
}();

/// Hands `part` each peer it names: `whole`'s part of the field's name.
void handPeers(Part, Whole)(Part part, Whole whole)
in (part !is null)
{
    static foreach (i; 0 .. Part.tupleof.length)
        static foreach (mark; __traits(getAttributes, Part.tupleof[i]))
            static if (__traits(isSame, mark, peer))
            {
                part.tupleof[i] = __traits(getMember, whole, __traits(identifier, Part.tupleof[i]));
                assert(part.tupleof[i] !is null, __traits(identifier, Part.tupleof[i]));
            }
}

version (unittest)
{
    private final class Left
    {
        private @peer Right right;
        int own;
    }

    private final class Right
    {
        @peer private Left left;
    }

    private final class Whole
    {
        Left left;
        Right right;
    }
}

@("each part is handed the peers it names")
unittest
{
    auto whole = new Whole;
    whole.left = new Left;
    whole.right = new Right;
    static assert(hasPeers!Left && !hasPeers!Whole);
    handPeers(whole.left, whole);
    handPeers(whole.right, whole);
    assert(whole.left.right is whole.right && whole.right.left is whole.left);
}
