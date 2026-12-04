/**
 * What players do with 2.4.3's arena teams (`dmangos.world.social.arenateam`): a charter bought from an arena
 * organizer, signed and turned in to found a team (the charter's own packets are the guild charter's, in
 * `dmangos.world.social.guildhandlers`, which asks this part what is an arena team's); the team's query, stats and
 * roster; invitations; leaving, removing, disbanding, a new captain; another player's teams inspected; and each
 * member's team fields (`PLAYER_FIELD_ARENA_TEAM_INFO_1_1`). CMaNGOS-tbc `ArenaTeamHandler.cpp` and
 * `PetitionsHandler.cpp`, OregonCore's alike.
 *
 * A change runs as a guild change does (`GuildWriter`: one at a time across a cluster); what it tells the members
 * waits until it is committed, and reaches those on other nodes through their nodes.
 */
module dmangos.world.social.arenahandlers;

import dmangos.world.social.arenateam;

/// See the module documentation.
final class ArenaTeaming
{
    import dmangos.protocol.arena : ClientArenaTeamId, ClientArenaTeamName, arenaTeamCommandResult,
        arenaTeamEvent;
    import dmangos.protocol.packet : ClientGuid, Packet;
    import dmangos.world.character : Character, PlayerDirectory;
    import dmangos.world.character.player : Player;
    import dmangos.world.cluster.hooks : ClusterHooks;
    import dmangos.world.core.idsource : IdSource;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.data.database : ArenaTeamMemberRecord, ArenaTeamRecord, PetitionRecord;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.social.guildhandlers : Guilding;

    // What it uses of the player and the world, handed at construction.
    private WorldEnvironment env;
    private Guilding guild;
    private ClusterHooks cluster;
    private IdSource ids;
    private PlayerDirectory players;
    private imported!"dmangos.world.character".Character me; // its player and map read at use: both change

    private uint invited;   // the team that invited this player
    private ulong inviter;  // ... and who

    ///
    this(WorldEnvironment env, Guilding guild, ClusterHooks cluster, IdSource ids, PlayerDirectory players,
        imported!"dmangos.world.character".Character me)
    {
        this.env = env;
        this.guild = guild;
        this.cluster = cluster;
        this.ids = ids;
        this.players = players;
        this.me = me;
    }

    private @property Player player()
    {
        return me.player;
    }

    private void deliver(const Packet packet)
    {
        me.deliver(packet);
    }

    private @property uint self()
    {
        return cast(uint) player.data.guid;
    }

    private ArenaTeams teams()
    {
        return guild.mirror.arenaTeams;
    }

    private void result(ArenaTeamCommand command, string team, string name, ArenaTeamError error)
    {
        deliver(arenaTeamCommandResult(command, team, name, error));
    }

    private bool sameSide(ubyte race)
    {
        return env.settings.allowTwoSideInteractionGuild
            || env.clientData.teamForRace(race) == env.clientData.teamForRace(player.data.race);
    }

    /// The team of size slot `slot` this player is in; null if none.
    package(dmangos.world) ArenaTeam teamOf(uint slot)
    {
        return teams.of(self, slot);
    }

    // -----------------------------------------------------------------------
    // The member's fields; news to the members
    // -----------------------------------------------------------------------

    /// The team fields of this player's three slots, from the teams it is in now (the caller sends them).
    public void refreshFields()
    {
        static if (imported!"dmangos.clientversion".isTbc)
        {
            import dmangos.world.objects.updatefields : PLAYER_FIELD_ARENA_TEAM_INFO_1_1;

            if (player is null)
                return;
            foreach (slot; 0 .. arenaTypes.length)
            {
                auto t = teams.of(self, cast(uint) slot);
                uint[arenaTeamInfoFields] fields;
                if (t !is null)
                    fields = t.infoFor(self);
                foreach (i, value; fields)
                    player.values.set!PLAYER_FIELD_ARENA_TEAM_INFO_1_1(slot * arenaTeamInfoFields + i, value);
            }
        }
    }

    /// `packet` to player `guid`, here or on its node, once the change is committed.
    private void tell(uint guid, const Packet packet)
    {
        const full = ids.playerGuid(guid);
        guild.afterChange(() {
            if (auto here = players.onlinePlayer(full))
                here.deliver(packet);
            else if (auto remote = players.remotePlayer(full))
                if (cluster.deliverRemote !is null)
                    cluster.deliverRemote(remote.node, full, cast(ushort) packet.opcode, packet.body_);
        });
    }

    /// An event to every member of `team`.
    private void event(ArenaTeam team, ArenaTeamEvent ev, const(string)[] strings, ulong guid = 0)
    {
        const packet = arenaTeamEvent(ev, strings, guid);
        foreach (ref m; team.members)
            tell(m.guid, packet);
    }

    // -----------------------------------------------------------------------
    // Founding: what the charter's handlers ask
    // -----------------------------------------------------------------------

    /**
     * Whether this player may buy the arena organizer's charter `index` (1, 2, 3: 2v2, 3v3, 5v5) for a team called
     * `name`; its item, price and team size. Refusals are told.
     */
    package(dmangos.world) bool mayBuyCharter(string name, uint index, out uint entry, out uint cost, out uint type)
    {
        if (index < 1 || index > arenaTypes.length)
            return false;
        if (player.data.level < env.settings.maxPlayerLevel)
            return false; // (CMaNGOS-tbc's notification; the client's "You must be level 70")
        const slot = index - 1;
        if (teams.of(self, slot) !is null)
        {
            result(ArenaTeamCommand.create, name, "", ArenaTeamError.alreadyInArenaTeam);
            return false;
        }
        if (teams.named(name) !is null)
        {
            result(ArenaTeamCommand.create, name, "", ArenaTeamError.nameExistsS);
            return false;
        }
        if (!validName(name))
        {
            result(ArenaTeamCommand.create, name, "", ArenaTeamError.nameInvalid);
            return false;
        }
        entry = arenaCharters[slot];
        cost = arenaCharterCosts[slot];
        type = arenaTypes[slot];
        return true;
    }

    /// Whether `name` would do for a team (as a guild's: `isValidGuildName`).
    package(dmangos.world) static bool validName(string name)
    {
        return imported!"dmangos.world.core.names".isValidGuildName(name);
    }

    /// Whether `name` is taken (told).
    package(dmangos.world) bool nameTaken(string name)
    {
        if (teams.named(name) is null)
            return false;
        result(ArenaTeamCommand.create, name, "", ArenaTeamError.nameExistsS);
        return true;
    }

    /// Whether a player (`race`, `level`, low guid `low`, called `name`) may sign a charter for a team of `type`.
    package(dmangos.world) bool maySign(uint type, ubyte race, uint level, uint low, string name, bool pendingInvite)
    {
        if (!sameSide(race))
        {
            result(ArenaTeamCommand.invite, "", "", ArenaTeamError.notAllied);
            return false;
        }
        if (level < env.settings.maxPlayerLevel)
        {
            result(ArenaTeamCommand.create, "", name, ArenaTeamError.targetTooLowS);
            return false;
        }
        if (teams.of(low, slotOf(type)) !is null)
        {
            result(ArenaTeamCommand.invite, "", name, ArenaTeamError.alreadyInArenaTeamS);
            return false;
        }
        if (pendingInvite)
        {
            result(ArenaTeamCommand.invite, "", name, ArenaTeamError.alreadyInvitedS);
            return false;
        }
        return true;
    }

    /// ditto: this player
    package(dmangos.world) bool maySign(uint type)
    {
        return maySign(type, player.data.race, player.data.level, self, player.data.name, invited != 0);
    }

    /// Whether this player may turn charter `p` in (told when not).
    package(dmangos.world) bool mayTurnIn(const ref PetitionRecord p)
    {
        if (!isArenaType(p.type) || p.owner != self)
            return false;
        if (teams.of(self, slotOf(p.type)) !is null)
        {
            result(ArenaTeamCommand.create, p.name, "", ArenaTeamError.alreadyInArenaTeam);
            return false;
        }
        if (p.signers.length < signaturesNeeded(p.type))
            return false; // (the caller says more signatures are needed)
        return !nameTaken(p.name);
    }

    /// Founds the team of charter `p` (turned in, its item gone), its banner `banner` (5 colours and styles, or none).
    package(dmangos.world) void found(const ref PetitionRecord p, const(ubyte)[] banner)
    {
        import dmangos.bytes : ByteReader;

        uint[5] emblem;
        if (banner.length >= 5 * 4)
        {
            auto reader = ByteReader(banner);
            foreach (ref e; emblem)
                e = reader.read!uint;
        }
        auto team = newTeam(p.name, cast(ubyte) p.type, emblem);
        foreach (signer; p.signers)
            addMember(team, signer);
    }

    /// A new team of `type` called `name`, this player its captain and only member.
    private ArenaTeam newTeam(string name, ubyte type, uint[5] emblem)
    {
        import dmangos.log : info;
        import dmangos.mysql : DatabaseException;

        ArenaTeamRecord r;
        r.id = env.worldDatabase.nextArenaTeamId();
        if (!r.id)
            throw new DatabaseException("arena team ID reservation was fenced");
        r.name = name;
        r.captain = self;
        r.type = type;
        r.rating = arenaStartRating;
        r.emblem = emblem;
        r.rank = teams.rankOf(r.type, r.rating);
        env.worldDatabase.saveArenaTeam(r);
        auto team = new ArenaTeam(r);
        teams.put(team);
        addMember(team, self);
        info!"'%s' founded %sv%s arena team %s '%s'"(player.data.name, r.type, r.type, r.id, r.name);
        return team;
    }

    // -----------------------------------------------------------------------
    // For game masters (`dmangos.world.gm.arena`), each run as a guild change
    // -----------------------------------------------------------------------

    /// This player founds a team of `type` called `name` without a charter; null if it may not (told why).
    package(dmangos.world) ArenaTeam gmFound(ubyte type, string name)
    {
        if (!isArenaType(type) || teams.of(self, slotOf(type)) !is null || nameTaken(name) || !validName(name))
            return null;
        return newTeam(name, type, uint[5].init);
    }

    /// This player joins `team` (any level, no invitation).
    package(dmangos.world) bool gmJoin(ArenaTeam team)
    {
        if (!addMember(team, self))
            return false;
        event(team, ArenaTeamEvent.joined, [player.data.name, team.name], player.guid);
        return true;
    }

    /// Member `low` out of `team`; the captain's leaving disbands it.
    package(dmangos.world) void gmRemove(ArenaTeam team, uint low)
    {
        if (low == team.captain)
            return disband(team, player.data.name);
        removeMember(team, low);
    }

    /// `team` disbanded.
    package(dmangos.world) void gmDisband(ArenaTeam team)
    {
        disband(team, player.data.name);
    }

    /// Member `low` made `team`'s captain.
    package(dmangos.world) void gmSetCaptain(ArenaTeam team, uint low)
    {
        auto m = team.member(low);
        if (m is null)
            return;
        const old = team.member(team.captain);
        team.captain = low;
        env.worldDatabase.saveArenaTeam(team.record);
        guild.arenaTeamChanged(team.id);
        event(team, ArenaTeamEvent.leaderChanged, [old is null ? "" : old.name, m.name, team.name]);
    }

    /// `team` renamed to `name` (free: told if not).
    package(dmangos.world) bool gmRename(ArenaTeam team, string name)
    {
        if (nameTaken(name) || !validName(name))
            return false;
        teams.remove(team.id);
        team.name = name;
        teams.put(team);
        env.worldDatabase.saveArenaTeam(team.record);
        guild.arenaTeamChanged(team.id);
        return true;
    }

    /// `team`'s rating set (its members' kept), its rank among its size worked out again.
    package(dmangos.world) void gmSetRating(ArenaTeam team, uint rating, bool members)
    {
        team.rating = rating;
        team.rank = teams.rankOf(team.type, rating);
        env.worldDatabase.saveArenaTeam(team.record);
        if (members)
            foreach (ref m; team.members)
            {
                m.personalRating = rating;
                env.worldDatabase.saveArenaTeamMember(team.id, m);
            }
        guild.arenaTeamChanged(team.id);
    }

    /// Player `low` (here or not) joins `team`, rated as a new member; its charters and signatures of that size go.
    private bool addMember(ArenaTeam team, uint low)
    {
        if (team.full || teams.of(low, team.slot) !is null)
            return false;
        ArenaTeamMemberRecord m;
        m.guid = low;
        m.personalRating = arenaStartRating;
        const info = env.worldDatabase.nameInfo(low);
        if (!info.isNull)
        {
            m.name = info.get.name;
            m.classId = info.get.classId;
        }
        if (low == self)
        {
            m.name = player.data.name;
            m.classId = player.data.classId;
        }
        team.members ~= m;
        teams.memberJoined(team, low);
        env.worldDatabase.saveArenaTeamMember(team.id, m);
        env.worldDatabase.deletePetitionsOf(low, team.type);
        guild.arenaTeamChanged(team.id);
        return true;
    }

    /// Member `low` leaves `team` (told so, its fields cleared).
    private void removeMember(ArenaTeam team, uint low)
    {
        import std.algorithm.iteration : filter;
        import std.array : array;

        tell(low, arenaTeamCommandResult(ArenaTeamCommand.quit, team.name, "", ArenaTeamError.none));
        team.members = team.members.filter!(m => m.guid != low).array;
        teams.memberLeft(team, low);
        env.worldDatabase.deleteArenaTeamMember(team.id, low);
        guild.arenaTeamChanged(team.id);
    }

    /// Disbands `team`, `by` its captain (told to all).
    private void disband(ArenaTeam team, string by)
    {
        event(team, ArenaTeamEvent.disbanded, [by, team.name]);
        foreach (m; team.members.dup)
            removeMember(team, m.guid);
        teams.remove(team.id);
        env.worldDatabase.deleteArenaTeam(team.id);
        guild.arenaTeamChanged(team.id);
    }

    // -----------------------------------------------------------------------
    // Queries
    // -----------------------------------------------------------------------

    /// A team's name, banner and stats.
    @Handles(Opcode.CMSG_ARENA_TEAM_QUERY, WorldState.inWorld)
    void handleQuery(const ClientArenaTeamId request)
    {
        import dmangos.protocol.arena : arenaTeamQueryResponse, arenaTeamStats;

        if (auto t = teams.find(request.team))
        {
            deliver(arenaTeamQueryResponse(t.record));
            deliver(arenaTeamStats(t.record));
        }
    }

    /// A team's members, with who is online.
    @Handles(Opcode.CMSG_ARENA_TEAM_ROSTER, WorldState.inWorld)
    void handleRoster(const ClientArenaTeamId request)
    {
        import dmangos.protocol.arena : arenaTeamRoster;

        auto t = teams.find(request.team);
        if (t is null)
            return;
        ulong[] guids;
        ubyte[] levels;
        foreach (ref m; t.members)
        {
            const full = ids.playerGuid(m.guid);
            guids ~= full;
            ubyte level;
            if (auto here = players.onlinePlayer(full))
                level = cast(ubyte) here.character.data.level;
            else if (auto remote = players.remotePlayer(full))
                level = remote.entry.level;
            levels ~= level;
        }
        deliver(arenaTeamRoster(t.record, guids, levels));
    }

    /// Another player's teams: each with its rating and season, and that player's own games and rating there.
    @Handles(Opcode.MSG_INSPECT_ARENA_TEAMS, WorldState.inWorld)
    void handleInspect(const ClientGuid request)
    {
        import dmangos.protocol.arena : inspectArenaTeams;

        auto other = players.onlinePlayer(request.guid);
        if (other is null || other.map !is me.map)
            return;
        enum float inspectDistance = 28.0f; // (`INSPECT_DISTANCE`)
        if (other.character.position.distanceSq(player.position) > inspectDistance ^^ 2)
            return;
        if (!sameSide(other.character.data.race)) // (CMaNGOS-tbc: not one it may attack)
            return;
        const low = cast(uint) other.character.data.guid;
        foreach (slot; 0 .. arenaTypes.length)
            if (auto t = teams.of(low, cast(uint) slot))
                if (auto m = t.member(low))
                    deliver(inspectArenaTeams(request.guid, cast(ubyte) slot, t.record, m.gamesSeason,
                        m.personalRating));
    }

    // -----------------------------------------------------------------------
    // Invitations, joining, leaving
    // -----------------------------------------------------------------------

    /// The captain invites a player online (here or on another node) of the level cap into its team.
    @Handles(Opcode.CMSG_ARENA_TEAM_INVITE, WorldState.inWorld)
    void handleInvite(const ClientArenaTeamName request)
    {
        uint low, level;
        ubyte race;
        string name;
        ushort node;
        Character here;
        if (auto h = players.onlinePlayer(request.name))
        {
            here = h;
            low = cast(uint) h.character.data.guid;
            level = h.character.data.level;
            race = h.character.data.race;
            name = h.character.data.name;
        }
        else if (auto remote = players.remotePlayer(request.name))
        {
            low = cast(uint) remote.entry.guid;
            level = remote.entry.level;
            race = remote.entry.race;
            name = remote.entry.name;
            node = remote.node;
        }
        else
            return result(ArenaTeamCommand.create, "", request.name, ArenaTeamError.playerNotFoundS);
        if (level < env.settings.maxPlayerLevel)
            return result(ArenaTeamCommand.create, "", name, ArenaTeamError.targetTooLowS);
        auto t = teams.find(request.team);
        if (t is null || t.member(self) is null)
            return result(ArenaTeamCommand.create, "", "", ArenaTeamError.playerNotInTeam);
        if (env.worldDatabase.isIgnoring(low, self))
            return;
        if (!sameSide(race))
            return result(ArenaTeamCommand.invite, "", "", ArenaTeamError.notAllied);
        if (teams.of(low, t.slot) !is null)
            return result(ArenaTeamCommand.invite, "", name, ArenaTeamError.alreadyInArenaTeamS);
        if (here !is null && here.arenaTeams.invited)
            return result(ArenaTeamCommand.invite, "", name, ArenaTeamError.alreadyInvitedS);
        if (t.full)
            return result(ArenaTeamCommand.create, t.name, "", ArenaTeamError.tooManyMembersS);
        const id = t.id, teamName = t.name, from = player.guid, fromName = player.data.name;
        if (here !is null)
            guild.afterChange(() => here.arenaTeams.invite(id, from, fromName, teamName));
        else if (cluster.guildInviteElsewhere !is null)
            guild.afterChange(() => cluster.guildInviteElsewhere(node, ids.playerGuid(low), id, from, fromName, teamName,
                true));
    }

    /// An invitation for this player (here, or from another node): it is asked.
    public void invite(uint team, ulong from, string fromName, string teamName)
    {
        import dmangos.protocol.arena : arenaTeamInvite;

        if (invited)
            return;
        invited = team;
        inviter = from;
        deliver(arenaTeamInvite(fromName, teamName));
    }

    /// The invited player accepts: in, rated as a new member; everyone hears of it.
    @Handles(Opcode.CMSG_ARENA_TEAM_ACCEPT, WorldState.inWorld)
    void handleAccept()
    {
        auto t = teams.find(invited);
        invited = 0;
        if (t is null)
            return;
        if (teams.of(self, t.slot) !is null)
            return result(ArenaTeamCommand.create, "", "", ArenaTeamError.alreadyInArenaTeam);
        const captain = env.worldDatabase.nameInfo(t.captain);
        if (!captain.isNull && !sameSide(captain.get.race))
            return result(ArenaTeamCommand.create, "", "", ArenaTeamError.notAllied);
        if (!addMember(t, self))
            return result(ArenaTeamCommand.create, "", "", ArenaTeamError.internal);
        event(t, ArenaTeamEvent.joined, [player.data.name, t.name], player.guid);
    }

    /// The invited player declines (the client tells the inviter nothing).
    @Handles(Opcode.CMSG_ARENA_TEAM_DECLINE, WorldState.inWorld)
    void handleDecline()
    {
        invited = 0;
    }

    /// Ask the queue host before changing a roster. A remote reply opens a fresh guild transaction and rechecks the
    /// roster and permissions with the current team.
    package(dmangos.world) void changeRoster(uint id, void delegate(ArenaTeam team, bool queued) change)
    {
        if (teams.find(id) is null)
            return;
        const guid = player.guid;
        void apply(bool queued)
        {
            if (players.onlinePlayer(guid) !is me)
                return;
            guild.commitChange({
                if (auto t = teams.find(id))
                    change(t, queued);
            });
        }
        if (auto check = cluster.arenaTeamQueued)
            check(id, &apply);
        else
            apply(false);
    }

    private void rosterLocked()
    {
        result(ArenaTeamCommand.quit, "", "", ArenaTeamError.teamsLocked);
    }

    /// The player leaves a team: a captain only when alone (the team then disbanded).
    @Handles(Opcode.CMSG_ARENA_TEAM_LEAVE, WorldState.inWorld)
    void handleLeave(const ClientArenaTeamId request)
    {
        changeRoster(request.team, (ArenaTeam t, bool queued) {
            if (t.member(self) is null)
                return;
            if (queued)
                return rosterLocked();
            if (t.captain == self)
            {
                if (t.members.length > 1)
                    return result(ArenaTeamCommand.quit, "", "", ArenaTeamError.leaderLeaveS);
                return disband(t, player.data.name);
            }
            removeMember(t, self);
            event(t, ArenaTeamEvent.left, [player.data.name, t.name], player.guid);
        });
    }

    /// The captain removes a member.
    @Handles(Opcode.CMSG_ARENA_TEAM_REMOVE, WorldState.inWorld)
    void handleRemove(const ClientArenaTeamName request)
    {
        changeRoster(request.team, (ArenaTeam t, bool queued) {
            if (t.captain != self)
                return result(ArenaTeamCommand.create, "", "", ArenaTeamError.permissions);
            if (queued)
                return rosterLocked();
            auto m = t.memberNamed(request.name);
            if (m is null)
                return result(ArenaTeamCommand.create, "", request.name, ArenaTeamError.playerNotFoundS);
            if (m.guid == t.captain)
                return result(ArenaTeamCommand.quit, "", "", ArenaTeamError.leaderLeaveS);
            const name = m.name;
            removeMember(t, m.guid);
            event(t, ArenaTeamEvent.removed, [name, t.name, player.data.name]);
        });
    }

    /// The captain disbands its team.
    @Handles(Opcode.CMSG_ARENA_TEAM_DISBAND, WorldState.inWorld)
    void handleDisband(const ClientArenaTeamId request)
    {
        changeRoster(request.team, (ArenaTeam t, bool queued) {
            if (t.captain != self)
                return;
            if (queued)
                return rosterLocked();
            disband(t, player.data.name);
        });
    }

    /// The captain makes another member captain.
    @Handles(Opcode.CMSG_ARENA_TEAM_LEADER, WorldState.inWorld)
    void handleLeader(const ClientArenaTeamName request)
    {
        auto t = teams.find(request.team);
        if (t is null)
            return;
        if (t.captain != self)
            return result(ArenaTeamCommand.create, "", "", ArenaTeamError.permissions);
        auto m = t.memberNamed(request.name);
        if (m is null)
            return result(ArenaTeamCommand.create, "", request.name, ArenaTeamError.playerNotFoundS);
        if (m.guid == t.captain)
            return;
        const name = m.name;
        t.captain = m.guid;
        env.worldDatabase.saveArenaTeam(t.record);
        guild.arenaTeamChanged(t.id);
        event(t, ArenaTeamEvent.leaderChanged, [player.data.name, name, t.name]);
    }
}

/**
 * An arena team founded from a 2v2 charter with one signature; a third player invited, who accepts; the captaincy
 * handed over; a member removed, another leaving; the last one's leaving disbands it. The 1.12 build runs it, its
 * handlers called directly (its client has no arena opcodes).
 */
unittest
{
    import dmangos.protocol.arena : ClientArenaTeamId, ClientArenaTeamName;
    import dmangos.world.data.database : PetitionRecord;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    const at = Position(-8949.95f, -132.49f, 83.53f);
    auto anduin = loggedIn(context, db, 7, "Anduin", at);
    auto jaina = loggedIn(context, db, 8, "Jaina", at);
    auto varian = loggedIn(context, db, 9, "Varian", at);
    foreach (c; [&anduin, &jaina, &varian])
    {
        c.session.inWorld.player.data.level = context.config.maxPlayerLevel;
        c.read();
    }

    bool got(TestClient* c, Opcode opcode)
    {
        foreach (p; c.read())
            if (p.opcode == opcode)
                return true;
        return false;
    }

    auto captain = anduin.session.inWorld.arenaTeams;
    auto teams = context.guilds.arenaTeams;
    auto charter = PetitionRecord(5000, 7, "Gladiators", [], 2);
    assert(!captain.mayTurnIn(charter), "no signature yet");
    charter.signers = [8];
    assert(captain.mayTurnIn(charter));
    ubyte[20] banner;
    banner[0] = 0xAA;
    captain.found(charter, banner[]);
    auto t = teams.named("gladiators");
    assert(t !is null && t.type == 2 && t.captain == 7 && t.members.length == 2 && t.emblem[0] == 0xAA);
    assert(t.rating == arenaStartRating && t.member(8).personalRating == arenaStartRating);
    assert(teams.of(8, 0) is t && db.loadArenaTeam(t.id).get.members.length == 2, "saved");
    assert(!captain.mayTurnIn(charter), "already in a 2v2 team");

    // A third player, invited by name and accepting: the team is full at four.
    captain.handleInvite(ClientArenaTeamName(t.id, "varian"));
    assert(got(&varian, Opcode.SMSG_ARENA_TEAM_INVITE) && varian.session.inWorld.arenaTeams.invited == t.id);
    varian.session.inWorld.arenaTeams.handleAccept();
    assert(t.member(9) !is null && got(&jaina, Opcode.SMSG_ARENA_TEAM_EVENT), "Jaina hears he joined");
    jaina.session.inWorld.arenaTeams.handleInvite(ClientArenaTeamName(t.id, "Varian"));
    assert(got(&jaina, Opcode.SMSG_ARENA_TEAM_COMMAND_RESULT), "already in a team of that size");

    // A captain with others may not leave; it hands the captaincy over.
    captain.handleLeave(ClientArenaTeamId(t.id));
    assert(t.member(7) !is null && got(&anduin, Opcode.SMSG_ARENA_TEAM_COMMAND_RESULT));
    jaina.session.inWorld.arenaTeams.handleLeader(ClientArenaTeamName(t.id, "Anduin"));
    assert(t.captain == 7, "only the captain");
    captain.handleLeader(ClientArenaTeamName(t.id, "Jaina"));
    assert(t.captain == 8 && db.loadArenaTeam(t.id).get.captain == 8);

    checkQueuedRoster(context, t, captain, &anduin, &jaina);

    // The new captain removes one; another leaves; the last one, alone, leaves and the team is gone.
    jaina.session.inWorld.arenaTeams.handleRemove(ClientArenaTeamName(t.id, "Varian"));
    assert(t.member(9) is null && teams.of(9, 0) is null && got(&varian, Opcode.SMSG_ARENA_TEAM_COMMAND_RESULT));
    captain.handleLeave(ClientArenaTeamId(t.id));
    assert(t.member(7) is null && t.members.length == 1);
    jaina.session.inWorld.arenaTeams.handleLeave(ClientArenaTeamId(t.id));
    assert(teams.find(t.id) is null && db.loadArenaTeam(t.id).isNull);
}

version (unittest)
private void checkQueuedRoster(imported!"dmangos.world.core.context".WorldContext world, ArenaTeam team,
    ArenaTeaming member, imported!"dmangos.world.tests.testclient".TestClient* anduin,
    imported!"dmangos.world.tests.testclient".TestClient* jaina)
{
    import dmangos.bytes : ByteReader;
    import dmangos.protocol.arena : ClientArenaTeamId, ClientArenaTeamName;
    import dmangos.world.gm.arena : handleArenaDisbandCommand, handleArenaRemoveMemberCommand;
    import dmangos.world.gm.commands : Rest;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.tests.testclient : bodyOf;

    anduin.read();
    jaina.read();
    auto original = world.cluster.arenaTeamQueued;
    void delegate(bool) pending;
    world.cluster.arenaTeamQueued = (uint id, void delegate(bool) reply) {
        assert(id == team.id && pending is null);
        pending = reply;
    };
    scope (exit) world.cluster.arenaTeamQueued = original;

    void completeQuery()
    {
        assert(pending !is null);
        assert(team.members.length == 3, "the roster waits for the queue host's reply");
        auto reply = pending;
        pending = null;
        reply(true);
    }

    void expectLocked(typeof(anduin) actor)
    {
        completeQuery();
        const body = bodyOf(actor.read(), Opcode.SMSG_ARENA_TEAM_COMMAND_RESULT);
        assert(body.length, "a queued arena team change must send a command result");
        auto reply = ByteReader(body);
        assert(reply.read!uint == 3);
        reply.readCString();
        reply.readCString();
        assert(reply.read!uint == 0x1D, "a queued arena team change must send ERR_ARENA_TEAMS_LOCKED");
    }

    auto captain = jaina.session.inWorld.arenaTeams;
    member.handleLeave(ClientArenaTeamId(team.id));
    expectLocked(anduin);
    captain.handleRemove(ClientArenaTeamName(team.id, "Varian"));
    expectLocked(jaina);
    captain.handleDisband(ClientArenaTeamId(team.id));
    expectLocked(jaina);

    auto gm = jaina.session.inWorld;
    handleArenaRemoveMemberCommand(gm, team.name, Rest("Varian"));
    completeQuery();
    assert(bodyOf(jaina.read(), Opcode.SMSG_MESSAGECHAT).length);
    handleArenaDisbandCommand(gm, Rest(team.name));
    completeQuery();
    assert(bodyOf(jaina.read(), Opcode.SMSG_MESSAGECHAT).length);
    assert(team.members.length == 3 && world.database.loadArenaTeam(team.id).get.members.length == 3);
}
