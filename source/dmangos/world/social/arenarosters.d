/**
 * 2.4.3's arena teams as the realm keeps them (`dmangos.world.social.arenateam`), and their changes: a member in or
 * out, a team disbanded, a new captain, a new name or rating. A change runs as a guild change does (`GuildWriter`:
 * one at a time across a cluster); what it tells the members waits until it is committed, and reaches those on
 * other nodes through their nodes.
 *
 * A player's own team commands (`dmangos.world.social.arenahandlers`) and the game masters' (`.arena`,
 * `dmangos.world.gm.arena`) both change the teams here. It keeps nothing of its own (the teams are the world
 * context's, beside the guilds), so each user makes its own.
 */
module dmangos.world.social.arenarosters;

import dmangos.world.social.arenateam;
import std.typecons : Flag;

/// See the module documentation.
final class ArenaRosters
{
    import dmangos.protocol.arena : arenaTeamCommandResult, arenaTeamEvent;
    import dmangos.protocol.packet : Packet;
    import dmangos.world.character : PlayerDirectory;
    import dmangos.world.cluster.hooks : ClusterHooks;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.core.idsource : IdSource;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.data.database : ArenaTeamMemberRecord, WorldDatabase;

    // The guilds' writer and mirror, which the teams share; the players, here and elsewhere.
    private WorldContext context;
    private WorldEnvironment env; // its database, read at use
    private IdSource ids;
    private PlayerDirectory players;
    private ClusterHooks cluster;

    ///
    this(WorldContext context, WorldEnvironment env, IdSource ids, PlayerDirectory players, ClusterHooks cluster)
    {
        this.context = context;
        this.env = env;
        this.ids = ids;
        this.players = players;
        this.cluster = cluster;
    }

    private WorldDatabase database()
    {
        return env.worldDatabase;
    }

    /// The teams as this node holds them now (inside a change: the change's).
    ArenaTeams teams()
    {
        return context.guilds.arenaTeams;
    }

    /// The team named by `text`: its id, or its name (any case); null if there is none.
    ArenaTeam named(string text)
    {
        import std.conv : ConvException, to;

        try
            return teams.find(text.to!uint);
        catch (ConvException)
            return teams.named(text);
    }

    /// `change` run as a guild change; false if it could not be.
    bool commit(scope void delegate() change)
    {
        return context.guildWriter.commit(context, change);
    }

    /// `effect` once the change under way is committed (at once outside one).
    void afterChange(void delegate() effect)
    {
        context.guildWriter.after(effect);
    }

    /// Team `id` changed: its members' fields here, the other nodes told.
    void changed(uint id)
    {
        context.guildWriter.arenaTeamChanged(context, id);
    }

    /**
     * `change` on team `id` as a guild change, unless the team is in a rated queue (`queued`: told so, the team
     * unchanged) — asked of the node that queues it, so `change` may run later: `present` says whether whoever
     * asked for it still may.
     */
    void changeRoster(uint id, void delegate(ArenaTeam team, bool queued) change, bool delegate() present)
    {
        if (teams.find(id) is null)
            return;
        void apply(bool queued)
        {
            if (!present())
                return;
            commit({
                if (auto t = teams.find(id))
                    change(t, queued);
            });
        }
        if (auto check = cluster.arenaTeamQueued)
            check(id, &apply);
        else
            apply(queued: false);
    }

    /// `packet` to player `guid`, here or on its node, once the change is committed.
    void tell(uint guid, const Packet packet)
    {
        const full = ids.playerGuid(guid);
        afterChange(() {
            if (auto here = players.onlinePlayer(full))
                here.deliver(packet);
            else if (auto remote = players.remotePlayer(full))
                if (cluster.deliverRemote !is null)
                    cluster.deliverRemote(remote.node, full, cast(ushort) packet.opcode, packet.body_);
        });
    }

    /// An event to every member of `team`.
    void event(ArenaTeam team, ArenaTeamEvent ev, const(string)[] strings, ulong guid = 0)
    {
        const packet = arenaTeamEvent(ev, strings, guid);
        foreach (ref m; team.members)
            tell(m.guid, packet);
    }

    /**
     * Player `low` (here or not) joins `team`, rated as a new member; its charters and signatures of that size go.
     * Its name and class are the saved ones, unless given (a player in the world, not saved yet). False if the team
     * is full or the player is in one of its size.
     */
    bool addMember(ArenaTeam team, uint low, string name = null, ubyte classId = 0)
    {
        if (team.full || teams.of(low, team.slot) !is null)
            return false;
        ArenaTeamMemberRecord m;
        m.guid = low;
        m.personalRating = arenaStartRating;
        const info = database.nameInfo(low);
        if (!info.isNull)
        {
            m.name = info.get.name;
            m.classId = info.get.classId;
        }
        if (name !is null)
        {
            m.name = name;
            m.classId = classId;
        }
        team.members ~= m;
        teams.memberJoined(team, low);
        database.saveArenaTeamMember(team.id, m);
        database.deletePetitionsOf(low, team.type);
        changed(team.id);
        return true;
    }

    /// Member `low` leaves `team` (told so, its fields cleared).
    void removeMember(ArenaTeam team, uint low)
    {
        import std.algorithm.iteration : filter;
        import std.array : array;

        tell(low, arenaTeamCommandResult(ArenaTeamCommand.quit, team.name, "", ArenaTeamError.none));
        team.members = team.members.filter!(m => m.guid != low).array;
        teams.memberLeft(team, low);
        database.deleteArenaTeamMember(team.id, low);
        changed(team.id);
    }

    /// Disbands `team`, `by` its captain or a game master (told to all).
    void disband(ArenaTeam team, string by)
    {
        event(team, ArenaTeamEvent.disbanded, [by, team.name]);
        foreach (m; team.members.dup)
            removeMember(team, m.guid);
        teams.remove(team.id);
        database.deleteArenaTeam(team.id);
        changed(team.id);
    }

    /// Member `low` out of `team`, `by` a game master; the captain's leaving disbands it.
    void remove(ArenaTeam team, uint low, string by)
    {
        if (low == team.captain)
            return disband(team, by);
        removeMember(team, low);
    }

    /// Member `low` made `team`'s captain.
    void setCaptain(ArenaTeam team, uint low)
    {
        auto m = team.member(low);
        if (m is null)
            return;
        const old = team.member(team.captain);
        team.captain = low;
        database.saveArenaTeam(team.record);
        changed(team.id);
        event(team, ArenaTeamEvent.leaderChanged, [old is null ? "" : old.name, m.name, team.name]);
    }

    /// `team` renamed to `name`; false if the name is taken or would not do.
    bool rename(ArenaTeam team, string name)
    {
        import dmangos.world.core.names : isValidGuildName;

        if (teams.named(name) !is null || !isValidGuildName(name))
            return false;
        teams.remove(team.id);
        team.name = name;
        teams.put(team);
        database.saveArenaTeam(team.record);
        changed(team.id);
        return true;
    }

    /// `team`'s rating set (and with `members`, its members'), its rank among its size worked out again.
    void setRating(ArenaTeam team, uint rating, Flag!"members" members)
    {
        team.rating = rating;
        team.rank = teams.rankOf(team.type, rating);
        database.saveArenaTeam(team.record);
        if (members)
            foreach (ref m; team.members)
            {
                m.personalRating = rating;
                database.saveArenaTeamMember(team.id, m);
            }
        changed(team.id);
    }
}
