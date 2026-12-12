/**
 * What a GM command is handed: a `GmCall`, not the whole `Character` of the player who typed it.
 *
 * A command is a function of a command module:
 *
 * ---
 * @needs(Target.guildMember)
 * Result handleGuildDisbandCommand(GmCall gm, Guilds guilds)
 * {
 *     const name = gm.target.guild.current().name;
 *     gm.ok(format!"Disbanded Guild: %s"(name));
 *     gm.log(format!"Disbanded guild %s"(name));
 *     ...
 *     return Result.done;
 * }
 * ---
 *
 * - `gm` answers the player who typed the command (`ok`, `fail`, `info`, `say`) and writes the GM log (`log`).
 * - The `@needs` tag says what the command acts on: a player (`gm.target`), a creature (`gm.creature`) or a game
 *   object (`gm.object`). It is found when the command first reads it, after the typed words were read. If it is
 *   missing, the command stops there: the player is told what to select (a guild member missing shows the
 *   command's help).
 * - The services a command uses are its parameters (`Guilds guilds` above). The dispatcher passes them in
 *   (`GmServices`), so the signature shows everything the command touches. The other parameters are read from the
 *   words typed after the command, as before (`ChatCommands.invoke`).
 * - It returns `Result.done` when it answered (a refusal it explained too), or `Result.syntax` to show the command's
 *   help.
 */
module dmangos.world.gm.call;

import std.typecons : Flag, No, Yes;

import dmangos.protocol.packet : Packet;
import dmangos.world.character : Character;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.core.config : WorldConfig;
import dmangos.world.core.map : Map;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.database : WorldDatabase;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.gm.state : GmState;
import dmangos.world.gm.targets : GmRemoteOp, GmSink;
static import dmangos.world.gm.world;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.world.objects.movement : Position;
import dmangos.world.social.chatstyle : ChatColor;

/// How a command ended. (Not numbers 0 and 1, so that it never passes for a `bool`: a `return Result.done;` left in
/// a delegate that returns one does not compile.)
enum Result : string
{
    done = "done",     /// it ran, or it explained why not
    syntax = "syntax", /// the words did not fit it: its help is shown
}

/// Thrown by `GmCall.target` (and `creature`, `object`) when there is none: the command stops, and the dispatcher
/// answers as `read` says (the help shown, or nothing more).
final class MissingTarget : Exception
{
    Read read; ///

    ///
    this(Read read)
    {
        super("the command's target is missing");
        this.read = read;
    }
}

/// What a command acts on (`@needs`).
enum Target
{
    none,        /// nothing: the command is about the world or about the player who typed it
    player,      /// the selected player on this map, or the player who typed it when nothing is selected
    playerOrSelf, /// the selected player on this map; the player who typed it otherwise (after saying so)
    otherPlayer,  /// the selected player on this map, not the one who typed it ("Select another player.")
    guildMember, /// as `player`, and that player is in a guild
    creature,    /// the selected creature
    gameObject,  /// the selected game object, still on the map
}

/// The tag naming a command's target: `@needs(Target.player)`.
struct needs
{
    Target target; ///
}

/// How a command's answers are shown, and where its log lines go: to the player who typed it (`PlayerReplies`), or
/// to whatever else runs commands (a console, a test).
interface GmReplies
{
    void ok(string text);   /// it worked (green in chat)
    void fail(string text); /// it did not, and why (red)
    void info(string text); /// something asked for (blue)
    void say(string text);  /// a plain line (white)
    void log(string text);  /// a line of the GM log, under the name of who typed the command
}

/// The answers of a command a player typed: to that player's chat, and its GM log.
final class PlayerReplies : GmReplies
{
    private Character typedBy;

    ///
    this(Character typedBy)
    {
        this.typedBy = typedBy;
    }

    void ok(string text) { typedBy.greenSystemMessage(text); }
    void fail(string text) { typedBy.redSystemMessage(text); }
    void info(string text) { typedBy.blueSystemMessage(text); }
    void say(string text) { typedBy.systemMessage(text); }
    void log(string text) { typedBy.gmLog(text); }
}

/// What a command is handed: see the module documentation. (A class: a command's callback that runs later, when a
/// cluster answers, may keep it.)
final class GmCall
{
    private GmReplies replies;
    private Character typedBy;
    private Target needed;      // what `target`, `creature` and `object` find, when first asked
    private bool looked;
    private Character targetPlayer;
    private Creature targetCreature;
    private GameObject targetObject;

    /// A call by `typedBy`, answered in its chat, before its target is found.
    this(Character typedBy)
    {
        this(typedBy, new PlayerReplies(typedBy));
    }

    /// A call answered through `replies` (a test's, a console's); `typedBy` may be null when no player typed it.
    this(Character typedBy, GmReplies replies)
    {
        this.typedBy = typedBy;
        this.replies = replies;
    }

    /// Tells whoever typed the command that it worked (green).
    void ok(string text)
    {
        replies.ok(text);
    }

    /// Tells whoever typed the command that it did not work, and why (red).
    void fail(string text)
    {
        replies.fail(text);
    }

    /// Tells whoever typed the command something it asked for (blue).
    void info(string text)
    {
        replies.info(text);
    }

    /// A plain line to whoever typed the command (white).
    void say(string text)
    {
        replies.say(text);
    }

    /**
     * A line of the GM log, for what a command changed (`.modify`: the field and its value). That the command was
     * used, its words and its target are logged by the dispatcher for every command; this is for more.
     */
    void log(string text)
    {
        replies.log(text);
    }

    /**
     * The player the command acts on (`@needs(Target.player)`, `playerOrSelf`, `otherPlayer`, `guildMember`), found
     * the first time it is asked for: the command's own checks come first, as they read. If there is none, the
     * command stops there (`MissingTarget`, which the dispatcher catches): the player has been told what to select,
     * or (a guild member missing) the command's help is shown.
     */
    @property Character target()
    {
        look();
        assert(targetPlayer !is null, "the command has no `@needs` naming a player");
        return targetPlayer;
    }

    /// The game object the command acts on (`@needs(Target.gameObject)`).
    @property GameObject object()
    {
        look();
        assert(targetObject !is null, "the command has no `@needs(Target.gameObject)`");
        return targetObject;
    }

    /// The creature the command acts on (`@needs(Target.creature)`).
    @property Creature creature()
    {
        look();
        assert(targetCreature !is null, "the command has no `@needs(Target.creature)`");
        return targetCreature;
    }

    /**
     * What is selected, for a command whose target is optional (one that acts on a selected player or creature if
     * there is one, or on something else): `gm.target` and `gm.creature` are for a target it needs.
     *
     * The selected player on this map, or the player who typed the command when nothing is selected; null if the
     * selection is not a player here (said to the player if `showError`).
     */
    Character selectedPlayer(Flag!"showError" showError)
    {
        return typedBy.selectedCharacter(showError);
    }

    /// ditto: the selected creature; null if none is (said if `showError`).
    Creature selectedCreature(Flag!"showError" showError)
    {
        return typedBy.selectedCreature(showError);
    }

    /// ditto: the game object `.gobject select` chose, if it is still on the map; null if not (said if `showError`).
    GameObject selectedGameObject(Flag!"showError" showError)
    {
        return dmangos.world.gm.world.selectedGameObject(typedBy, showError);
    }

    /// The guid the player who typed the command has selected (`UNIT_FIELD_TARGET`); 0: nothing.
    @property ulong selection()
    {
        import dmangos.world.objects.updatefields : UNIT_FIELD_TARGET;

        return typedBy.state.values.get!UNIT_FIELD_TARGET;
    }

    /// Selects `guid` for the player who typed the command, as clicking it would.
    void select(ulong guid)
    {
        import dmangos.world.objects.updatefields : UNIT_FIELD_TARGET;

        typedBy.state.values.set!UNIT_FIELD_TARGET(guid);
    }

    /// Whether the player who typed the command holds the staff permission `permission` (`"staff.admin"`, ...).
    bool allows(string permission)
    {
        return typedBy.allowsStaff(permission);
    }

    /// A system message to everyone in the world, on every node.
    void announce(string text)
    {
        typedBy.gmActions.sendWorldText(text);
    }

    /// ditto, in the middle of everyone's screen (`SMSG_AREA_TRIGGER_MESSAGE`).
    void announceOnScreen(string text)
    {
        typedBy.gmActions.sendWorldWideScreenText(text);
    }

    /// ditto, to the staff who receive announcements only.
    void announceToStaff(string text)
    {
        typedBy.gmActions.sendGmWorldText(text);
    }

    /// `packet` to everyone in the world, on every node (a sound, ...).
    void toEveryone(const Packet packet)
    {
        typedBy.gmActions.toEveryone(packet);
    }

    /// Says `text` in the GM channel (`gm_client_channel`): to everyone in it, or (`toAll` no) to the player who typed
    /// the command only.
    void ticketChannelSay(string text, Flag!"toAll" toAll)
    {
        typedBy.tickets.ticketChannelSay(text, toAll);
    }

    /// The time the command runs, in Unix seconds.
    @property long unixTime()
    {
        return typedBy.env.unixTime;
    }

    /// The time the command runs, on the server's clock.
    @property imported!"core.time".MonoTime now()
    {
        return typedBy.env.now();
    }

    /// The client's tables (read-only, so not a service parameter: those are passed as they are).
    @property const(ClientData) clientData()
    {
        return typedBy.env.clientData;
    }

    /// Whether this node may write to the database now (it is not fenced out of the cluster).
    @property bool canWrite()
    {
        return typedBy.env.canWrite();
    }

    /**
     * Sends the command to the node that simulates the player `name`, when it is not this one (a cluster): `op`
     * runs there on that player (`dmangos.world.gm.targets`), its answers coming back here. False if no other node
     * has the player.
     */
    bool sendElsewhere(string name, GmRemoteOp op, string text = null)
    {
        return typedBy.asGmTarget.gmElsewhere(name, op, text);
    }

    /// Sends `op` to every other node, for its players (`.saveall`, a mass summon): how many it went to (0 without a
    /// cluster).
    size_t sendEverywhere(GmRemoteOp op, string text = null)
    {
        return typedBy.asGmTarget.gmEverywhere(op, text);
    }

    /// Where a player acted on (here or on another node) sends its answers for whoever typed the command.
    @property GmSink sink()
    {
        return typedBy.asGmTarget.gmSink;
    }

    /// What the GM's commands keep between one command and the next: the waypoint draft, the creature under test, ...
    ref GmState kept()
    {
        return typedBy.gmState;
    }

    /// The world's static data (creatures, items, quests, spawns), for a helper the dispatcher does not hand it to.
    @property WorldData worldData()
    {
        return typedBy.env.worldData;
    }

    /// The characters database, for a helper the dispatcher does not hand it to.
    @property WorldDatabase database()
    {
        return typedBy.env.worldDatabase;
    }

    /// The name of the player who typed the command (for a message to its target: "Anduin froze you.").
    @property string name()
    {
        return typedBy.state.name;
    }

    /// Where the player who typed the command stands (to spawn, measure or teleport from).
    @property Position position()
    {
        return typedBy.state.position;
    }

    /// The map the player who typed the command is on: its id (`mapId`) and the map itself (`map`).
    @property uint mapId()
    {
        return typedBy.state.mapId;
    }

    /// ditto
    @property Map map()
    {
        return typedBy.map;
    }

    /// The GUID of the player who typed the command.
    @property ulong guid()
    {
        return typedBy.state.guid;
    }

    /// The node the command runs on (in a cluster; else 0).
    @property ushort node()
    {
        return typedBy.env.node;
    }

    /// The player on this node with this guid (or name, any case); null if there is none here.
    Character onlinePlayer(ulong guid)
    {
        return typedBy.players.onlinePlayer(guid);
    }

    /// ditto
    Character onlinePlayer(string name)
    {
        return typedBy.players.onlinePlayer(name);
    }

    /// `text` to the player who typed the command, a plain line of chat per line of it.
    void sayLines(string text)
    {
        typedBy.sendMultilineMessage(text);
    }

    /// `text` in the middle of the screen of the player who typed the command.
    void notify(string text)
    {
        typedBy.sendNotification(text);
    }

    /// The zone the player who typed the command is in.
    @property uint zone()
    {
        return typedBy.state.zone;
    }

    /// `packet` to the player who typed the command only (a test of a client message, a debug view).
    void toSelf(const Packet packet)
    {
        typedBy.deliver(packet);
    }

    /// A line of chat to the player who typed the command, in `color`.
    void sayIn(ChatColor color, string text)
    {
        typedBy.colorSystemMessage(color, text);
    }

    /**
     * Takes the player who typed the command to `destination` on map `mapId` (into its copy `toInstance`, if
     * given); false if it may not go there.
     */
    bool teleportSelf(uint mapId, Position destination, uint toInstance = uint.max)
    {
        return typedBy.travel.commandTeleport(mapId, destination, toInstance);
    }

    /// The server's settings (read-only).
    ref const(WorldConfig) settings()
    {
        return typedBy.env.settings;
    }

    /// Whether the command acts on the player who typed it.
    @property bool onSelf()
    {
        return target is typedBy;
    }

    /// Whether `player` is the one who typed the command (a GM's own name is not logged as its target).
    bool isSelf(const Character player) const
    {
        return player is typedBy;
    }

    /**
     * The player who typed the command, for the commands about that player itself (its own teleport, its own
     * cheats). A command about anything else does not need it.
     */
    @property Character self()
    {
        return typedBy;
    }

package(dmangos.world):
    /// The target kind the command's `@needs` names (the dispatcher sets it).
    void needs(Target kind)
    {
        needed = kind;
    }

    private void look()
    {
        if (looked)
            return;
        looked = true;
        const found = find(needed);
        if (found != Read.ok)
            throw new MissingTarget(found);
    }

    /// Finds the target `kind` names: `Read.syntax` if there is none (the command's help is shown), `Read.answered`
    /// if there is none and the player was told why.
    Read find(Target kind)
    {
        final switch (kind)
        {
        case Target.none:
            return Read.ok;
        case Target.player: // ("Select a player first.")
            targetPlayer = typedBy.selectedCharacter(Yes.showError);
            return targetPlayer !is null ? Read.ok : Read.answered;
        case Target.playerOrSelf: // ("Targeting yourself." without a selection; a wrong one is said, then oneself)
            targetPlayer = typedBy.selectedCharacter(Yes.showError);
            if (targetPlayer is null)
                targetPlayer = typedBy;
            return Read.ok;
        case Target.otherPlayer:
            targetPlayer = typedBy.selectedCharacter(No.showError);
            if (targetPlayer is null || targetPlayer is typedBy)
            {
                fail("Select another player.");
                targetPlayer = null;
                return Read.answered;
            }
            return Read.ok;
        case Target.guildMember:
            targetPlayer = typedBy.selectedCharacter(Yes.showError);
            if (targetPlayer !is null && targetPlayer.guild.current() is null)
                targetPlayer = null; // (the command's help is shown, as before)
            return targetPlayer !is null ? Read.ok : Read.syntax;
        case Target.creature: // ("Select a creature first.")
            targetCreature = typedBy.selectedCreature(Yes.showError);
            return targetCreature !is null ? Read.ok : Read.answered;
        case Target.gameObject: // ("Select a game object first.")
            targetObject = selectedGameObject(Yes.showError);
            return targetObject !is null ? Read.ok : Read.answered;
        }
    }
}

/**
 * The services a command may take as parameters, and where each comes from. A parameter of one of these types is
 * passed in by the dispatcher, not read from the typed words.
 */
struct GmServices
{
    import dmangos.auth.database : LoginDatabase;
    import dmangos.world.core.idsource : IdSource;
    import dmangos.world.data.database : WorldDatabase;
    import dmangos.world.data.worlddata : WorldData;
    import dmangos.world.events.gameevents : EventCalendar;
    import dmangos.world.social.guild : Guilds;
    import std.meta : AliasSeq;

    import dmangos.world.character : PlayerDirectory;
    import dmangos.world.social.group : Groups;
    import dmangos.world.core.remoteplayers : RemotePlayers;
    import dmangos.world.core.sessions : Sessions;
    import dmangos.world.gm.spawnediting : SpawnEditor;
    import dmangos.world.gm.ticketdesk : TicketDesk;
    import dmangos.world.core.context : WorldContext;
    import dmangos.cluster.services : ServiceHost;
    import dmangos.world.social.postoffice : PostOffice;
    import dmangos.world.social.arenarosters : ArenaRosters;
    import dmangos.world.cluster.hooks : ClusterHooks;

    /// The types given.
    alias Types = AliasSeq!(ArenaRosters, ClusterHooks, EventCalendar, Groups, Guilds, IdSource, LoginDatabase, PlayerDirectory, RemotePlayers,
        PostOffice, ServiceHost, Sessions, SpawnEditor, TicketDesk, WorldContext, WorldData, WorldDatabase);

    /// The service of type `T` for a command typed by `typedBy`.
    static T get(T)(Character typedBy)
    {
        static if (is(T == Guilds))
            return typedBy.context.guilds;
        else static if (is(T == WorldDatabase))
            return typedBy.env.worldDatabase;
        else static if (is(T == LoginDatabase))
            return typedBy.logins;
        else static if (is(T == IdSource))
            return typedBy.ids;
        else static if (is(T == EventCalendar))
            return typedBy.calendar;
        else static if (is(T == Groups))
            return typedBy.groups;
        else static if (is(T == PlayerDirectory))
            return typedBy.players;
        else static if (is(T == WorldData))
            return typedBy.env.worldData;
        else static if (is(T == SpawnEditor))
            return typedBy.spawnEditor;
        else static if (is(T == Sessions))
            return typedBy.context.sessions;
        else static if (is(T == RemotePlayers))
            return typedBy.context.remotePlayers;
        else static if (is(T == TicketDesk))
            return typedBy.ticketDesk;
        else static if (is(T == ArenaRosters)) // 2.4.3's arena teams and their changes
            return new ArenaRosters(typedBy.context, typedBy.env, typedBy.ids, typedBy.players, typedBy.cluster);
        else static if (is(T == PostOffice)) // the realm's letters: posted, delivered, returned
            return typedBy.context.postOffice;
        else static if (is(T == ClusterHooks)) // the cluster's, wherever this node is (`.cluster status`)
            return typedBy.cluster;
        else static if (is(T == ServiceHost)) // the realm's services, wherever each runs (the queues, the invasion)
            return typedBy.services;
        else static if (is(T == WorldContext)) // the whole world: instance resets, the configuration, a shutdown
            return typedBy.context;
        else
            static assert(0, T.stringof ~ " is not a service a command can take (GmServices)");
    }
}

/// The target a command's `@needs` names; `Target.none` if it has none.
template neededTarget(alias handler)
{
    import std.traits : getUDAs;

    static if (getUDAs!(handler, needs).length)
        enum neededTarget = getUDAs!(handler, needs)[0].target;
    else
        enum neededTarget = Target.none;
}

/// How reading a parameter went (`Converter`).
enum Read
{
    ok,       /// read
    syntax,   /// the words did not fit: the command's help is shown
    answered, /// they named something that is not there; the converter said so, and the command does not run
}

/**
 * A parameter type that reads itself from the typed words (more than a number or a word, or checked against the
 * world): it has `static Read readFrom(GmCall call, ref string text, out T value)`, which takes the words it
 * reads off the front of `text`. Its check and its message are then in one place for every command taking it.
 */
enum isConverter(T) = __traits(hasMember, T, "readFrom");

/// A length of time typed as numbers with `y`, `m` (months), `d` or `h`: `1d2h`, `1m`; `perm` is forever (`seconds` 0)
/// (`parseDuration`).
struct Period
{
    int seconds; /// 0: forever

    ///
    static Read readFrom(GmCall call, ref string text, out Period value)
    {
        import dmangos.world.gm.commands : nextWord, parseDuration;

        const word = nextWord(text);
        const seconds = parseDuration(word);
        if (word.length == 0 || seconds < 0)
            return Read.syntax;
        value = Period(seconds);
        return Read.ok;
    }
}

/// A player typed by name: on this node (`online`), or on another (`online` null). "Player not found." if neither.
struct NamedPlayer
{
    ulong guid;       ///
    string name;      /// as the player spells it
    Character online; /// the player, if this node simulates it

    ///
    static Read readFrom(GmCall call, ref string text, out NamedPlayer value)
    {
        import dmangos.world.gm.commands : nextWord;

        const word = nextWord(text);
        if (word.length == 0)
            return Read.syntax;
        auto players = call.self.players;
        if (auto here = players.onlinePlayer(word))
            value = NamedPlayer(here.state.guid, here.state.name, here);
        else if (const remote = players.remotePlayer(word))
            value = NamedPlayer(remote.entry.guid, remote.entry.name, null);
        else
        {
            call.fail("Player not found.");
            return Read.answered;
        }
        return Read.ok;
    }
}

/// Any character typed by name, online or not (its saved row): "Player <name> not found." if there is none.
struct NamedCharacter
{
    uint lowGuid; ///
    string name;  /// as typed

    ///
    static Read readFrom(GmCall call, ref string text, out NamedCharacter value)
    {
        import std.format : format;
        import dmangos.world.core.names : normalizedName;
        import dmangos.world.gm.commands : nextWord;

        const word = nextWord(text);
        if (word.length == 0)
            return Read.syntax;
        const guid = call.self.env.worldDatabase.characterGuid(normalizedName(word));
        if (guid == 0)
        {
            call.fail(format!"Player %s not found."(word));
            return Read.answered;
        }
        value = NamedCharacter(guid, word);
        return Read.ok;
    }
}

/// An item typed as its entry (`117`) or shift-clicked into the chat (its link); "Item 117 is not a valid item!" if
/// there is no such item.
struct ItemEntry
{
    uint entry; ///

    ///
    static Read readFrom(GmCall call, ref string text, out ItemEntry value)
    {
        import std.conv : ConvException, to;
        import dmangos.world.gm.commands : nextWord, trimSpaces;

        uint entry;
        text = trimSpaces(text);
        if (text.length && text[0] == '|')
        {
            // `|cff9d9d9d|Hitem:117:0:0:0|h[Tough Jerky]|h|r`: the entry after `Hitem:`, the link read to its `|r`.
            import std.string : indexOf;

            const start = text.indexOf("|Hitem:");
            const end = text.indexOf("|r");
            if (start < 0 || end < start)
                return Read.syntax;
            auto digits = text[start + 7 .. end];
            size_t n;
            while (n < digits.length && digits[n] >= '0' && digits[n] <= '9')
                ++n;
            try
                entry = digits[0 .. n].to!uint;
            catch (ConvException)
                return Read.syntax;
            text = text[end + 2 .. $];
        }
        else
        {
            const word = nextWord(text);
            try
                entry = word.to!uint;
            catch (ConvException)
                return Read.syntax;
        }
        if ((entry in call.self.env.worldData.items) is null)
        {
            import std.format : format;

            call.fail(format!"Item %d is not a valid item!"(entry));
            return Read.answered;
        }
        value = ItemEntry(entry);
        return Read.ok;
    }
}

unittest
{
    GmCall call; // (a period reads no world)
    Period period;
    string text = "1d2h rest";
    assert(Period.readFrom(call, text, period) == Read.ok && period.seconds == 93_600 && text == " rest");
    text = "perm";
    assert(Period.readFrom(call, text, period) == Read.ok && period.seconds == 0);
    text = "3x";
    assert(Period.readFrom(call, text, period) == Read.syntax);
}
