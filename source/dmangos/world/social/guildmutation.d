/// Client commands that must read the current guild under the same lock as their writes.
module dmangos.world.social.guildmutation;

import dmangos.world.session.opcodes : Opcode;
import dmangos.clientversion : isTbc;

package(dmangos.world) bool mutatesGuild(Opcode opcode)
{
    switch (opcode)
    {
    case Opcode.CMSG_GUILD_CREATE:
    case Opcode.CMSG_PETITION_BUY:
    case Opcode.CMSG_PETITION_SIGN:
    case Opcode.CMSG_TURN_IN_PETITION:
    case Opcode.CMSG_GUILD_INVITE:
    case Opcode.CMSG_GUILD_ACCEPT:
    case Opcode.CMSG_GUILD_LEAVE:
    case Opcode.CMSG_GUILD_REMOVE:
    case Opcode.CMSG_GUILD_DISBAND:
    case Opcode.CMSG_GUILD_PROMOTE:
    case Opcode.CMSG_GUILD_DEMOTE:
    case Opcode.CMSG_GUILD_LEADER:
    case Opcode.CMSG_GUILD_RANK:
    case Opcode.CMSG_GUILD_ADD_RANK:
    case Opcode.CMSG_GUILD_DEL_RANK:
    case Opcode.CMSG_GUILD_MOTD:
    case Opcode.CMSG_GUILD_INFO_TEXT:
    case Opcode.CMSG_GUILD_SET_PUBLIC_NOTE:
    case Opcode.CMSG_GUILD_SET_OFFICER_NOTE:
    case Opcode.MSG_SAVE_GUILD_EMBLEM:
    case Opcode.CMSG_GUILD_BANK_BUY_TAB:
    case Opcode.CMSG_GUILD_BANK_SWAP_ITEMS:
    case Opcode.CMSG_GUILD_BANK_UPDATE_TAB:
    case Opcode.CMSG_GUILD_BANK_DEPOSIT_MONEY:
    case Opcode.CMSG_GUILD_BANK_WITHDRAW_MONEY:
    case Opcode.CMSG_SET_GUILD_BANK_TEXT:
    case Opcode.CMSG_ARENA_TEAM_ACCEPT: // (2.4.3's arena teams are kept with the guilds)
    case Opcode.CMSG_ARENA_TEAM_LEAVE:
    case Opcode.CMSG_ARENA_TEAM_REMOVE:
    case Opcode.CMSG_ARENA_TEAM_DISBAND:
    case Opcode.CMSG_ARENA_TEAM_LEADER:
        return true;
    case Opcode.CMSG_REPAIR_ITEM: // 2.4.3's may be paid from the guild bank's gold
        return isTbc;
    default:
        return false;
    }
}

/**
 * What a guild change works on, handed to it: the guilds (and arena teams) as the change sees them, a copy until it
 * is committed, and the database to write through (the change's transaction on a cluster member). Nothing else in
 * the world sees either until the change is committed.
 */
struct GuildMutation
{
    import dmangos.world.data.database : WorldDatabase;
    import dmangos.world.social.guild : Guilds;

    WorldDatabase database; /// write through this
    Guilds guilds;          /// read and change these
}

/**
 * Guild changes on a cluster member, one at a time across the cluster: a guild command runs inside `commit`, on the
 * guilds as the database has them now and writing through the change's transaction; what it would tell others
 * waits (`after`) until the change is committed. Between changes the node reads the guilds again when another node
 * changed them (`poll`).
 */
struct GuildWriter
{
    import core.time : MonoTime;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.data.database : WorldDatabase;
    import dmangos.world.social.guild : Guilds;

    private bool active_, changed_;
    private ulong mirrored;              // the guild revision this node has loaded
    private void delegate()[] afterCommit;
    private MonoTime nextPoll;

    /// Whether a change is being made now (what it tells waits).
    @property bool active() const { return active_; }


    bool serializes(const WorldContext world) const
    {
        return world.config.cluster.nodeId && world.cluster.regionOwnerAround !is null;
    }

    private GuildMutation* current; // the change under way (a change inside it joins it)

    /**
     * Runs `change` on the guilds as the database has them now, handed them and the transaction to write through
     * (`GuildMutation`); the world's guilds become the changed ones when it is committed. False if it was not.
     */
    bool commit(WorldContext world, scope void delegate(ref GuildMutation) change)
    {
        if (current !is null)
        {
            change(*current);
            return true;
        }
        if (!serializes(world))
        {
            auto here = GuildMutation(world.database, world.guilds);
            current = &here;
            scope (exit) current = null;
            change(here);
            return true;
        }
        return commitSerialized(world, change);
    }

    /**
     * The guild command handlers' form: during `change` the world's database and guilds are the change's. Their
     * change saves the player's inventory too (an item from the guild bank into the bags), which must be in the
     * same transaction; they move to the explicit form when the inventory is saved through one coordinator
     * (docs/ROADMAP.md, the refactor's step 6).
     */
    bool commit(WorldContext world, scope void delegate() change)
    {
        return commit(world, (ref GuildMutation m) {
            auto database = world.database, guilds = world.guilds;
            world.database = m.database;
            world.guilds = m.guilds;
            scope (exit)
            {
                world.database = database;
                world.guilds = guilds;
            }
            change();
        });
    }

    private bool commitSerialized(WorldContext world, scope void delegate(ref GuildMutation) change)
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;
        import dmangos.world.cluster.fencing : FencedBase;

        if (!world.canWrite() || !world.settleWrites())
            return false;
        auto original = world.database;
        auto published = world.guilds;
        active_ = true;
        changed_ = false;
        bool committed, refreshed;
        GuildMutation staged;
        scope (exit)
        {
            active_ = false;
            current = null;
            afterCommit = null;
            if (!committed)
            {
                mirrored = 0;
                nextPoll = MonoTime.init;
            }
        }
        try
        {
            const revision = original.commitGuildChange((WorldDatabase transaction, ulong revisionNow) {
                refreshed = mirrored != revisionNow;
                if (refreshed)
                {
                    staged.guilds = new Guilds;
                    staged.guilds.load(transaction.loadGuilds());
                    staged.guilds.arenaTeams.load(transaction.loadArenaTeams());
                }
                else
                    staged.guilds = published.copy();
                staged.database = transaction;
                current = &staged;
                change(staged);
                if (auto fenced = cast(FencedBase) original)
                    if (!fenced.writesAllowedNow)
                        throw new DatabaseException("the guild writer's lease lapsed");
                return changed_;
            });
            if (!revision)
                return false;
            world.guilds = refreshed || changed_ ? staged.guilds : published;
            mirrored = revision;
            committed = true;
        }
        catch (DatabaseException error)
        {
            warning!"guild change could not be committed: %s"(error.msg);
            return false;
        }
        active_ = false;
        foreach (effect; afterCommit)
            effect();
        if (refreshed || changed_)
            world.guildFieldsHere();
        return true;
    }

    void after(void delegate() effect)
    {
        if (active_)
            afterCommit ~= effect;
        else
            effect();
    }

    void changed(WorldContext world, uint id)
    {
        if (active_)
            changed_ = true;
        else
            world.guildFieldsHere();
        if (world.cluster.guildReloadElsewhere !is null)
            after(() => world.cluster.guildReloadElsewhere(id, false));
    }

    /// 2.4.3: arena team `id` changed (as `changed`: the other nodes read it again).
    void arenaTeamChanged(WorldContext world, uint id)
    {
        if (active_)
            changed_ = true;
        else
            world.guildFieldsHere();
        if (world.cluster.guildReloadElsewhere !is null)
            after(() => world.cluster.guildReloadElsewhere(id, true));
    }

    void poll(WorldContext world, MonoTime now)
    {
        import core.time : seconds;
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;

        if (!serializes(world) || now < nextPoll)
            return;
        nextPoll = now + 5.seconds;
        try
        {
            const current = world.database.guildRevision();
            if (current && mirrored != current)
            {
                world.guilds.load(world.database.loadGuilds());
                world.guilds.arenaTeams.load(world.database.loadArenaTeams());
                mirrored = current;
                world.guildFieldsHere();
            }
        }
        catch (DatabaseException error)
            warning!"guild mirror will be refreshed again: %s"(error.msg);
    }
}

/// Workers can change different guild fields and recheck permissions with a stale local view.
unittest
{
    import dmangos.bytes : ByteWriter;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.data.database : GuildRecord;
    import dmangos.world.social.guild : Guild;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient : loggedIn, newCreationContext, newDatabase;

    auto db = newDatabase();
    GuildRecord record;
    record.id = 1;
    record.name = "Stormwind Guard";
    record.leader = 7;
    record.motd = "Original message";
    record.info = "Original description";
    db.saveGuild(record);
    db.saveGuildRanks(record.id, Guild.defaultRanks());
    db.saveGuildMember(record.id, 7, 0, "", "");
    db.saveGuildMember(record.id, 8, 1, "", "");
    auto first = newCreationContext(db, (ref WorldConfig c) { c.cluster.nodeId = 1; });
    auto second = newCreationContext(db, (ref WorldConfig c) { c.cluster.nodeId = 2; });
    first.nodeId = 1;
    second.nodeId = 2;
    first.cluster.regionOwnerAround = (uint, Position, float) => first.nodeId;
    second.cluster.regionOwnerAround = (uint, Position, float) => second.nodeId;
    const position = Position(-8949.95f, -132.49f, 83.53f);
    auto leader = loggedIn(first, db, 7, "Anduin", position);
    auto officer = loggedIn(second, db, 8, "Jaina", position);

    ubyte[] text(string value)
    {
        ByteWriter message;
        message.putCString(value);
        return message.data.dup;
    }

    ulong published;
    first.cluster.guildReloadElsewhere = (uint id, bool arenaTeam) {
        assert(id == record.id);
        published = db.guildRevision();
    };
    leader.write(Opcode.CMSG_GUILD_MOTD, text("Meet at the bank"));
    assert(published == 2 && second.guilds.find(record.id).motd == record.motd);
    officer.write(Opcode.CMSG_GUILD_INFO_TEXT, text("Bring a shield"));
    const updated = db.loadGuild(record.id);
    assert(updated.get.motd == "Meet at the bank" && updated.get.info == "Bring a shield");
    assert(db.guildRevision() == 3);

    leader.write(Opcode.CMSG_GUILD_REMOVE, text("Jaina"));
    assert(published == 4 && second.guilds.of(8) !is null);
    officer.write(Opcode.CMSG_GUILD_MOTD, text("Old permissions"));
    assert(db.loadGuild(record.id).get.motd == "Meet at the bank" && db.guildRevision() == 4);
    assert(second.guilds.of(8) is null);

    import dmangos.mysql : DatabaseException;

    auto before = first.guilds.find(record.id);
    const oldMotd = before.motd;
    const oldRank = before.member(7).rank;
    bool notified;
    assert(!first.guildWriter.commit(first, {
        auto staged = first.guilds.find(record.id);
        staged.motd = "Uncommitted";
        staged.member(7).rank = 3;
        first.guildWriter.after(() { notified = true; });
        throw new DatabaseException("save failed");
    }));
    assert(first.guilds.find(record.id) is before);
    assert(before.motd == oldMotd && before.member(7).rank == oldRank && !notified);

    // The explicit form: the world's database and guilds are not the change's while it runs; a change inside it
    // joins it; the world's guilds are the changed ones once it is committed.
    auto database = first.database, shown = first.guilds;
    bool joined;
    assert(first.guildWriter.commit(first, (ref GuildMutation m) {
        assert(first.database is database && first.guilds is shown);
        assert(m.guilds !is shown); // (a copy; the test database is its own transaction)
        m.guilds.find(record.id).motd = "Explicit";
        m.database.saveGuild(m.guilds.find(record.id).record);
        first.guildWriter.changed(first, record.id);
        first.guildWriter.commit(first, (ref GuildMutation inner) { joined = inner.guilds is m.guilds; });
    }));
    assert(joined && first.database is database && first.guilds !is shown);
    assert(first.guilds.find(record.id).motd == "Explicit" && db.loadGuild(record.id).get.motd == "Explicit");
}
