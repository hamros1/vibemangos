/**
 * What players do with guilds: guild
 * charters bought from a guild master, signed by nine others and turned in to found a guild;
 * invitations; the roster and information; promotions and demotions; leaving, removing,
 * disbanding and handing over leadership; the message of the day, the guild information and the
 * members' notes; the ranks and their rights; the tabard; guild and officer chat; and the members'
 * logins and logouts. Mixed into `dmangos.world.session.Character`.
 */
module dmangos.world.social.guildhandlers;


import dmangos.world.core.money : Copper;

/// The guild charter item, its cost (copper), the display id of its petition, and the signatures it needs.
enum uint guildCharter = 5863, guildCharterCost = 1000, charterDisplayId = 16161, petitionSignsNeeded = 9;

/// The tabard's price (10 gold).
enum uint tabardCost = 100_000;

/// The results of signing a charter and of turning one in.
enum : uint
{
    petitionSignOk = 0,
    petitionSignAlreadySigned = 1,
    petitionTurnOk = 0,
    petitionTurnAlreadyInGuild = 2,
    petitionTurnNeedMoreSignatures = 4,
}

/// See the module documentation.
final class Guilding
{
    import dmangos.log : info;
    import dmangos.world.character : Character, PlayerDirectory;
    import dmangos.world.cluster.hooks : ClusterHooks;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.core.idsource : IdSource;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private Character me;

    // What it uses of the world, handed at construction.
    private ClusterHooks cluster;
    private WorldContext context;
    private WorldEnvironment env;
    private IdSource ids;
    private PlayerDirectory players;

    ///
    this(Character me,
         ClusterHooks cluster,
         WorldContext context,
         WorldEnvironment env,
         IdSource ids,
         PlayerDirectory players)
    {
        this.me = me;
        this.cluster = cluster;
        this.context = context;
        this.env = env;
        this.ids = ids;
        this.players = players;
    }

    import dmangos.protocol.guild : ClientGuildInfoText, ClientGuildMotd, ClientGuildName, ClientGuildNote,
        ClientGuildQuery, ClientGuildRank, ClientOfferPetition, ClientPetitionBuy, ClientPetitionQuery,
        ClientSaveGuildEmblem;
    import dmangos.world.core.money : Copper;
    import std.conv : to;
    import dmangos.bytes : ByteReader;
    import dmangos.world.data.database : GuildMemberRecord, GuildRankRecord, GuildRecord, guildPetitionType;
    import dmangos.world.social.guild;
    import dmangos.world.social.guildhandlers;
    import dmangos.world.social.guildmutation : GuildWriter;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.objects.updatefields : ITEM_FIELD_ENCHANTMENT, PLAYER_GUILDID, PLAYER_GUILDRANK;

    private uint invited;     // the guild that invited this player
    private ulong guildInviter;    // ... and who

    /// 2.4.3's arena teams, whose charters are handled here too (set once both parts exist).
    package(dmangos.world) imported!"dmangos.world.social.arenahandlers".ArenaTeaming arena;

    /// The guilds and arena teams as this node holds them now (inside a change: the change's).
    package(dmangos.world) @property Guilds mirror()
    {
        return context.guilds;
    }

    /// The guild changes' writer (one at a time across a cluster).
    private ref GuildWriter writer()
    {
        return context.guildWriter;
    }

    /// `effect` once the change under way is committed (at once outside one).
    package(dmangos.world) void afterChange(void delegate() effect)
    {
        writer.after(effect);
    }

    /// 2.4.3: arena team `id` changed: the members' fields here, the other nodes told.
    package(dmangos.world) void arenaTeamChanged(uint id)
    {
        writer.arenaTeamChanged(context, id);
    }

    /// `change` run as a guild change (a game master's, outside a client's command); false if it could not be.
    package(dmangos.world) bool commitChange(scope void delegate() change)
    {
        return writer.commit(context, change);
    }

    // -----------------------------------------------------------------------
    // Helpers
    // -----------------------------------------------------------------------

    /// This player's guild; null if it has none.
    package(dmangos.world) Guild current()
    {
        return me.player is null ? null : mirror.of(me.player.data.guid);
    }

    /// This player's rank in its guild.
    package(dmangos.world) uint ownRank()
    {
        if (auto g = current())
            if (auto m = g.member(me.player.data.guid))
                return m.rank;
        return GuildRank.initiate;
    }

    package(dmangos.world) void result(GuildCommand command, string text, GuildError error)
    {
        me.deliver(imported!"dmangos.protocol.guild".guildCommandResult(command, text, error));
    }

    /// The guild and rank fields others see, from the guild this player is in now.
    public void refreshGuildFields()
    {
        if (me.player is null)
            return;
        auto g = current();
        me.player.values.set!PLAYER_GUILDID(g is null ? 0u : g.id);
        me.player.values.set!PLAYER_GUILDRANK(g is null ? 0u : ownRank());
        if (arena !is null)
            arena.refreshFields();
        me.flushPlayerChanges();
    }

    /**
     * A packet to the guild: to the members online here
     * whose rank has `right` (0: everyone), and in a cluster to those on the other nodes.
     */
    package(dmangos.world) void guildBroadcast(Guild g, const imported!"dmangos.protocol.packet".Packet packet, uint right = 0)
    {
        guildBroadcast(g, packet.opcode, packet.body_, right);
    }

    /// ditto
    private void guildBroadcast(Guild g, Opcode opcode, const(ubyte)[] body_, uint right = 0)
    {
        context.guildToMembersHere(g.id, opcode, body_, right);
        if (cluster.guildBroadcastElsewhere !is null)
        {
            const id = g.id;
            afterChange(() => cluster.guildBroadcastElsewhere(id, right, cast(ushort) opcode, body_));
        }
    }

    /// An event for the guild's log (`LogGuildEvent`), saved; the other nodes read it with the guild.
    private void logGuildEvent(Guild g, GuildEventLogType type, uint player1, uint player2 = 0, uint newRank = 0)
    {
        const e = g.logEvent(type, player1, player2, cast(ubyte) newRank, env.unixTime);
        env.worldDatabase.saveGuildEvent(g.id, e);
    }

    /// A guild changed: saved, its members' fields here brought up to date, the other nodes told.
    package(dmangos.world) void guildChanged(Guild g)
    {
        writer.changed(context, g.id);
    }

    private void guildEvent(Guild g, GuildEvent event, const(string)[] strings, ulong guid = 0)
    {
        guildBroadcast(g, imported!"dmangos.protocol.guild".guildEvent(event, strings, guid));
    }

    /// The character called `name`, online here or elsewhere: its low guid, name and race; false if none is online.
    private bool onlineNamed(string name, out uint low, out string realName, out ubyte race, out ushort node)
    {
        if (auto here = players.onlinePlayer(name))
        {
            low = cast(uint) here.character.guid;
            realName = here.character.data.name;
            race = here.character.data.race;
            return true;
        }
        if (auto remote = players.remotePlayer(name))
        {
            low = cast(uint) remote.entry.guid;
            realName = remote.entry.name;
            race = remote.entry.race;
            node = remote.node;
            return true;
        }
        return false;
    }

    // -----------------------------------------------------------------------
    // Queries, information, roster
    // -----------------------------------------------------------------------

    @Handles(Opcode.CMSG_GUILD_QUERY, WorldState.inWorld)
    void handleGuildQuery(const ClientGuildQuery request)
    {
        if (auto g = mirror.find(request.id))
            me.deliver(imported!"dmangos.protocol.guild".guildQueryResponse(g.record));
        else
            result(GuildCommand.create, "", GuildError.notInGuild);
    }

    @Handles(Opcode.CMSG_GUILD_INFO, WorldState.inWorld)
    void handleGuildInfo()
    {
        import std.datetime.systime : SysTime;

        auto g = current();
        if (g is null)
            return result(GuildCommand.create, "", GuildError.notInGuild);
        const created = SysTime.fromUnixTime(g.created);
        me.deliver(imported!"dmangos.protocol.guild".guildInfo(g.name, cast(uint) created.day, cast(uint) created.month, cast(uint) created.year,
            cast(uint) g.members.length, g.accountCount));
    }

    @Handles(Opcode.CMSG_GUILD_ROSTER, WorldState.inWorld)
    void handleGuildRoster()
    {
        if (auto g = current())
            me.deliver(rosterOf(g));
    }

    /// The guild roster as this player sees it (officers' notes only with the right).
    private imported!"dmangos.protocol.packet".Packet rosterOf(Guild g)
    {
        import dmangos.protocol.guild : guildRoster, RosterMember;
        import dmangos.world.objects : HighGuid, makeGuid;

        const seesOfficerNotes = g.hasRight(ownRank(), GuildRight.viewOfficerNote);
        uint[] rights;
        foreach (ref r; g.ranks)
            rights ~= r.rights;
        RosterMember[] members;
        foreach (ref m; g.members)
        {
            const guid = ids.playerGuid(m.guid);
            ubyte level = m.level, classId = m.classId;
            uint zone = m.zone;
            ubyte gender; // (kept only while online; OregonCore sends 0 always)
            bool online;
            if (auto here = players.onlinePlayer(guid))
            {
                online = true;
                level = cast(ubyte) here.character.data.level;
                classId = here.character.data.classId;
                zone = here.character.data.zone;
                gender = here.character.data.gender;
            }
            else if (auto remote = players.remotePlayer(guid))
            {
                online = true;
                level = remote.entry.level;
                classId = remote.entry.classId;
                zone = remote.entry.zone;
                gender = remote.entry.gender;
            }
            members ~= RosterMember(guid, online, m.name, m.rank, level, classId, zone,
                online ? 0 : cast(float)((env.unixTime - m.logoutTime) / 86_400.0), m.publicNote,
                seesOfficerNotes ? m.officerNote : "", gender);
        }
        uint[13][] bank; // (2.4.3's, by rank)
        foreach (ref r; g.ranks)
        {
            uint[13] words;
            words[0] = r.bankMoneyPerDay;
            foreach (tab; 0 .. 6)
            {
                words[1 + 2 * tab] = r.tabRights[tab];
                words[2 + 2 * tab] = r.tabSlotsPerDay[tab];
            }
            bank ~= words;
        }
        return guildRoster(g.motd, g.info, rights, members, bank);
    }

    // -----------------------------------------------------------------------
    // Founding: `CMSG_GUILD_CREATE` (game masters only here) and charters
    // -----------------------------------------------------------------------

    /// Founds a guild of `name` with this player its master; null if the name is taken.
    package(dmangos.world) Guild foundGuild(string name)
    {
        import dmangos.mysql : DatabaseException;

        if (mirror.named(name) !is null)
            return null;
        GuildRecord r;
        r.id = env.worldDatabase.nextGuildId();
        if (!r.id)
            throw new DatabaseException("guild ID reservation was fenced");
        r.name = name;
        r.leader = me.player.data.guid;
        r.motd = "No message set.";
        r.created = env.unixTime;
        r.ranks = Guild.defaultRanks();
        env.worldDatabase.saveGuild(r);
        env.worldDatabase.saveGuildRanks(r.id, r.ranks);
        auto g = new Guild(r);
        mirror.put(g);
        addGuildMember(g, me.player.data.guid, GuildRank.master);
        info!"%s: '%s' founded guild %s '%s'"(me.remoteAddress, me.player.data.name, g.id, name);
        return g;
    }

    /// This player or another (online here or not) joins at `rank`.
    private void addGuildMember(Guild g, uint member, uint rank)
    {
        GuildMemberRecord m;
        m.guid = member;
        m.rank = rank;
        if (member == me.player.data.guid)
        {
            m.name = me.player.data.name;
            m.level = cast(ubyte) me.player.data.level;
            m.classId = me.player.data.classId;
            m.zone = me.player.data.zone;
            m.account = me.account.id;
        }
        else
        {
            const info = env.worldDatabase.nameInfo(member);
            if (!info.isNull)
            {
                m.name = info.get.name;
                m.classId = info.get.classId;
            }
        }
        m.logoutTime = env.unixTime;
        g.members ~= m;
        mirror.memberJoined(g, member);
        env.worldDatabase.saveGuildMember(g.id, member, rank, "", "");
        env.worldDatabase.deletePetitionsOf(member, guildPetitionType);
        guildChanged(g);
    }

    /// For `.guild addplayer`: this player joins guild `g` at its lowest rank (inside a guild change); false if it is
    /// in a guild already.
    package(dmangos.world) bool gmJoin(Guild g)
    {
        if (current() !is null)
            return false;
        addGuildMember(g, me.player.data.guid, g.lowestRank);
        guildEvent(g, GuildEvent.joined, [me.player.data.name], me.player.guid);
        return true;
    }

    /// For `.guild setrank`: this player's rank in its guild (inside a guild change); false if there is no such rank
    /// or it would take the guild master's place.
    package(dmangos.world) bool gmSetRank(uint rank)
    {
        auto g = current();
        if (g is null || rank >= g.ranks.length || rank == GuildRank.master || g.leader == me.player.data.guid)
            return false;
        auto m = g.member(me.player.data.guid);
        const promote = rank < m.rank;
        m.rank = rank;
        env.worldDatabase.saveGuildMember(g.id, m.guid, m.rank, m.publicNote, m.officerNote);
        guildEvent(g, promote ? GuildEvent.promotion : GuildEvent.demotion, ["", m.name, g.ranks[rank].name]);
        guildChanged(g);
        return true;
    }

    /// The client's `/gcreate`: a game master's only.
    @Handles(Opcode.CMSG_GUILD_CREATE, WorldState.inWorld)
    void handleGuildCreate(const ClientGuildName request)
    {
        if (!me.isStaff || current() !is null || request.name.length == 0)
            return;
        if (foundGuild(request.name) is null)
            result(GuildCommand.create, request.name, GuildError.nameExistsS);
    }

    /// A guild master's charter, its price, the signatures it needs.
    @Handles(Opcode.CMSG_PETITION_SHOWLIST, WorldState.inWorld)
    void handlePetitionShowList(const ClientGuid request)
    {
        import dmangos.world.creatures.npchandlers : NpcFlag;

        auto npc = me.npcs.interactable(request.guid, NpcFlag.petitioner);
        if (npc is null)
            return;
        if (sellsArenaCharters(npc))
            return me.deliver(imported!"dmangos.protocol.arena".arenaCharterList(request.guid, charterDisplayId));
        me.deliver(imported!"dmangos.protocol.guild".petitionShowList(request.guid, guildCharter, charterDisplayId, guildCharterCost,
            petitionSignsNeeded));
    }

    /// 2.4.3: whether `npc` is an arena organizer (a petitioner that designs no tabards: CMaNGOS-tbc).
    private static bool sellsArenaCharters(N)(N npc)
    {
        import dmangos.world.creatures.npchandlers : NpcFlag;
        import dmangos.world.objects.updatefields : UNIT_NPC_FLAGS;

        static if (imported!"dmangos.clientversion".isTbc)
            return (npc.npcValues.get!UNIT_NPC_FLAGS & NpcFlag.tabardDesigner) == 0;
        else
            return false;
    }

    /// The player buys a charter: a guild's of a name not taken, for 10 silver (2.4.3: or an arena team's).
    @Handles(Opcode.CMSG_PETITION_BUY, WorldState.inWorld)
    void handlePetitionBuy(const ClientPetitionBuy request)
    {
        import dmangos.world.creatures.npchandlers : NpcFlag;

        auto npc = me.npcs.interactable(request.npc, NpcFlag.petitioner);
        if (npc is null)
            return;
        if (sellsArenaCharters(npc))
        {
            uint entry, cost, type;
            if (arena.mayBuyCharter(request.name, request.index, entry, cost, type))
                buyCharter(entry, cost, request.name, type);
            return;
        }
        if (current() !is null)
            return;
        if (mirror.named(request.name) !is null)
            return result(GuildCommand.create, request.name, GuildError.nameExistsS);
        import dmangos.world.core.names : isValidGuildName;

        const name = request.name;
        if (!isValidGuildName(name))
            return result(GuildCommand.create, name, GuildError.nameInvalid);
        buyCharter(guildCharter, guildCharterCost, name, guildPetitionType);
    }

    /// The charter `entry` bought for `cost`: in the bags, its petition (of `type`) made.
    private void buyCharter(uint entry, uint cost, string name, uint type)
    {
        import dmangos.world.character.inventory : InventoryResult, ItemPosCount;
        import dmangos.world.core.defines : nullBag, nullSlot;

        if (entry !in env.worldData.items)
            return;
        if (!me.player.canAfford(Copper(cost)))
            return;
        ItemPosCount[] dest;
        if (me.player.inventory.canStoreNew(nullBag, nullSlot, dest, entry, 1) != InventoryResult.ok)
            return;
        auto charter = me.player.inventory.storeNew(dest, entry);
        if (charter is null)
            return;
        me.player.pay(Copper(cost));
        charter.values.set!ITEM_FIELD_ENCHANTMENT(charter.guid); // the guild or team (its id is the charter's)
        env.worldDatabase.createPetition(me.player.data.guid, charter.guid, name, type);
        me.flushInventory();
        me.flushPlayerChanges();
    }

    /// The signatures a charter needs, and the arena team size its query names (0: a guild's).
    private static uint signaturesFor(const ref imported!"dmangos.world.data.database".PetitionRecord p)
    {
        import dmangos.world.social.arenateam : isArenaType, signaturesNeeded;

        return isArenaType(p.type) ? signaturesNeeded(p.type) : petitionSignsNeeded;
    }

    /// The player renames a charter it holds (`MSG_PETITION_RENAME`): to a name not taken.
    @Handles(Opcode.MSG_PETITION_RENAME, WorldState.inWorld)
    void handlePetitionRename(const imported!"dmangos.protocol.arena".ClientPetitionRename request)
    {
        import dmangos.world.objects : lowGuid;
        import dmangos.world.social.arenateam : isArenaType;

        if (me.trading.itemByGuid(request.charter) is null)
            return;
        const p = env.worldDatabase.loadPetition(lowGuid(request.charter));
        if (p.isNull || p.get.owner != me.player.data.guid)
            return;
        if (isArenaType(p.get.type))
        {
            if (arena.nameTaken(request.name))
                return;
        }
        else if (mirror.named(request.name) !is null)
            return result(GuildCommand.create, request.name, GuildError.nameExistsS);
        if (!imported!"dmangos.world.core.names".isValidGuildName(request.name))
            return result(GuildCommand.create, request.name, GuildError.nameInvalid);
        env.worldDatabase.renamePetition(lowGuid(request.charter), request.name);
        me.deliver(imported!"dmangos.protocol.arena".petitionRenamed(request.charter, request.name));
    }

    /// The signatures of a charter, to this player or (an offer) to another.
    private imported!"dmangos.protocol.packet".Packet signaturesPacket(ulong charter, ulong owner,
        const(uint)[] signers)
    {
        import dmangos.world.objects : HighGuid, lowGuid, makeGuid;

        ulong[] guids;
        foreach (s; signers)
            guids ~= ids.playerGuid(s);
        return imported!"dmangos.protocol.guild".petitionShowSignatures(charter, owner, cast(uint) lowGuid(charter), guids);
    }

    @Handles(Opcode.CMSG_PETITION_SHOW_SIGNATURES, WorldState.inWorld)
    void handlePetitionShowSignatures(const ClientGuid request)
    {
        import dmangos.world.objects : HighGuid, lowGuid, makeGuid;

        const p = env.worldDatabase.loadPetition(lowGuid(request.guid));
        if (p.isNull)
            return;
        me.deliver(signaturesPacket(request.guid, ids.playerGuid(p.get.owner), p.get.signers));
    }

    /// What a charter says.
    @Handles(Opcode.CMSG_PETITION_QUERY, WorldState.inWorld)
    void handlePetitionQuery(const ClientPetitionQuery request)
    {
        import dmangos.world.objects : HighGuid, lowGuid, makeGuid;

        const p = env.worldDatabase.loadPetition(lowGuid(request.charter));
        if (p.isNull)
            return;
        me.deliver(imported!"dmangos.protocol.guild".petitionQueryResponse(cast(uint) lowGuid(request.charter),
            ids.playerGuid(p.get.owner), p.get.name, signaturesFor(p.get), p.get.type == guildPetitionType ? 0
            : p.get.type));
    }

    /// The player signs a charter: of the owner's faction, in no guild, once an account, nine at most.
    @Handles(Opcode.CMSG_PETITION_SIGN, WorldState.inWorld)
    void handlePetitionSign(const ClientGuid request)
    {
        import dmangos.world.objects : HighGuid, lowGuid, makeGuid;

        const p = env.worldDatabase.loadPetition(lowGuid(request.guid));
        if (p.isNull)
            return;
        const owner = ids.playerGuid(p.get.owner);
        if (owner == me.player.guid)
            return;
        const ownerInfo = env.worldDatabase.nameInfo(p.get.owner);
        if (p.get.type != guildPetitionType)
        {
            // 2.4.3's arena charter: as many signatures as the team's size at most (CMaNGOS-tbc)
            if (ownerInfo.isNull || !arena.maySign(p.get.type) || p.get.signers.length + 1 > p.get.type)
                return;
        }
        else
        {
            if (!env.settings.allowTwoSideInteractionGuild && !ownerInfo.isNull
                && env.clientData.teamForRace(ownerInfo.get.race) != env.clientData.teamForRace(me.player.data.race))
                return result(GuildCommand.create, "", GuildError.notAllied);
            if (current() !is null)
                return result(GuildCommand.invite, me.player.data.name, GuildError.alreadyInGuildS);
            if (invited)
                return result(GuildCommand.invite, me.player.data.name, GuildError.alreadyInvitedS);
            if (p.get.signers.length + 1 > petitionSignsNeeded)
                return;
        }
        const already = env.worldDatabase.accountSignedPetition(me.account.id, lowGuid(request.guid));
        if (!already)
            env.worldDatabase.signPetition(p.get.owner, lowGuid(request.guid), me.player.data.guid, me.account.id);
        const signed = imported!"dmangos.protocol.guild".petitionSignResults(request.guid, me.player.guid,
            already ? petitionSignAlreadySigned : petitionSignOk);
        me.deliver(signed);
        if (auto ownerSession = players.onlinePlayer(owner))
            ownerSession.deliver(signed);
    }

    /// The player declines to sign a charter: the owner hears of it.
    @Handles(Opcode.MSG_PETITION_DECLINE, WorldState.inWorld)
    void handlePetitionDecline(const ClientGuid request)
    {
        import dmangos.world.objects : HighGuid, lowGuid, makeGuid;

        const p = env.worldDatabase.loadPetition(lowGuid(request.guid));
        if (p.isNull)
            return;
        if (auto owner = players.onlinePlayer(ids.playerGuid(p.get.owner)))
            owner.deliver(imported!"dmangos.protocol.guild".petitionDecline(me.player.guid));
    }

    /// The charter shown to another player, to sign.
    @Handles(Opcode.CMSG_OFFER_PETITION, WorldState.inWorld)
    void handleOfferPetition(const ClientOfferPetition request)
    {
        import dmangos.world.objects : lowGuid;

        auto other = players.onlinePlayer(request.target);
        if (other is null)
            return;
        const p = env.worldDatabase.loadPetition(lowGuid(request.charter));
        if (p.isNull || p.get.owner != me.player.data.guid)
            return;
        if (p.get.type != guildPetitionType)
        {
            const o = other.character.data;
            if (!arena.maySign(p.get.type, o.race, o.level, cast(uint) o.guid, o.name, false))
                return;
        }
        else
        {
            if (!env.settings.allowTwoSideInteractionGuild
                && env.clientData.teamForRace(other.character.data.race) != env.clientData.teamForRace(me.player.data.race))
                return result(GuildCommand.create, "", GuildError.notAllied);
            if (mirror.of(cast(uint) request.target) !is null)
                return result(GuildCommand.invite, me.player.data.name, GuildError.alreadyInGuildS);
        }
        other.deliver(signaturesPacket(request.charter, me.player.guid, p.get.signers));
    }

    /// The charter turned in: with its nine signatures, the charter becomes the guild.
    @Handles(Opcode.CMSG_TURN_IN_PETITION, WorldState.inWorld)
    void handleTurnInPetition(const imported!"dmangos.protocol.arena".ClientTurnInPetition turnIn)
    {
        import dmangos.world.objects : lowGuid;

        void turnResult(uint result)
        {
            me.deliver(imported!"dmangos.protocol.guild".turnInPetitionResults(result));
        }

        const request = ClientGuid(turnIn.charter);
        const p = env.worldDatabase.loadPetition(lowGuid(request.guid));
        if (p.isNull)
            return;
        if (p.get.type != guildPetitionType)
        {
            // 2.4.3's arena charter: the team founded with the banner chosen.
            if (p.get.owner == me.player.data.guid && p.get.signers.length < signaturesFor(p.get))
                return turnResult(petitionTurnNeedMoreSignatures);
            if (!arena.mayTurnIn(p.get))
                return;
            auto charter = me.trading.itemByGuid(request.guid);
            if (charter is null)
                return;
            me.player.inventory.destroy(charter.bagSlot, charter.slot);
            me.flushInventory();
            arena.found(p.get, turnIn.banner);
            env.worldDatabase.deletePetition(lowGuid(request.guid));
            return turnResult(petitionTurnOk);
        }
        if (current() !is null)
            return turnResult(petitionTurnAlreadyInGuild);
        if (p.get.owner != me.player.data.guid)
            return;
        if (p.get.signers.length < petitionSignsNeeded)
            return turnResult(petitionTurnNeedMoreSignatures);
        if (mirror.named(p.get.name) !is null)
            return result(GuildCommand.create, p.get.name, GuildError.nameExistsS);
        auto item = me.trading.itemByGuid(request.guid);
        if (item is null)
            return;
        me.player.inventory.destroy(item.bagSlot, item.slot);
        me.flushInventory();
        auto g = foundGuild(p.get.name);
        if (g is null)
            return;
        foreach (signer; p.get.signers)
            addGuildMember(g, signer, g.lowestRank);
        env.worldDatabase.deletePetition(lowGuid(request.guid));
        turnResult(petitionTurnOk);
    }

    // -----------------------------------------------------------------------
    // Invitations, joining, leaving
    // -----------------------------------------------------------------------

    /// The player invites someone online into its guild.
    @Handles(Opcode.CMSG_GUILD_INVITE, WorldState.inWorld)
    void handleGuildInvite(const ClientGuildName request)
    {
        import dmangos.world.objects : HighGuid, makeGuid;

        uint low;
        string realName;
        ubyte race;
        ushort node;
        if (!onlineNamed(request.name, low, realName, race, node))
            return result(GuildCommand.invite, request.name, GuildError.playerNotFoundS);
        auto g = current();
        if (g is null)
            return result(GuildCommand.create, "", GuildError.notInGuild);
        if (env.worldDatabase.isIgnoring(low, me.player.data.guid))
            return;
        if (!env.settings.allowTwoSideInteractionGuild
            && env.clientData.teamForRace(race) != env.clientData.teamForRace(me.player.data.race))
            return result(GuildCommand.invite, request.name, GuildError.notAllied);
        if (mirror.of(low) !is null)
            return result(GuildCommand.invite, realName, GuildError.alreadyInGuildS);
        if (!g.hasRight(ownRank(), GuildRight.invite))
            return result(GuildCommand.invite, "", GuildError.permissions);
        const guid = ids.playerGuid(low);
        const inviter = me.player.guid, inviterName = me.player.data.name;
        if (auto here = players.onlinePlayer(guid))
        {
            if (here.guild.invited)
                return result(GuildCommand.invite, realName, GuildError.alreadyInvitedS);
            afterChange(() => here.guild.invite(g.id, inviter, inviterName, g.name));
        }
        else if (cluster.guildInviteElsewhere !is null)
            afterChange(() => cluster.guildInviteElsewhere(node, guid, g.id, inviter, inviterName, g.name,
                false));
        logGuildEvent(g, GuildEventLogType.invitePlayer, me.player.data.guid, low);
        guildChanged(g); // the other nodes' copies hold the log too
        result(GuildCommand.invite, realName, GuildError.noMoreInGuild); // `ERR_PLAYER_NO_MORE_IN_GUILD`: 0, "invited"
    }

    /// An invitation for this player (here, or from another node): it is asked.
    public void invite(uint guild, ulong inviter, string inviterName, string guildName)
    {
        if (invited || current() !is null)
            return;
        invited = guild;
        guildInviter = inviter;
        me.deliver(imported!"dmangos.protocol.guild".guildInvite(inviterName, guildName));
    }

    /// The invited player accepts: in at the lowest rank; everyone hears of it.
    @Handles(Opcode.CMSG_GUILD_ACCEPT, WorldState.inWorld)
    void handleGuildAccept()
    {
        if (!invited || current() !is null)
            return;
        auto g = mirror.find(invited);
        invited = 0;
        if (g is null)
            return;
        logGuildEvent(g, GuildEventLogType.joinGuild, me.player.data.guid);
        addGuildMember(g, me.player.data.guid, g.lowestRank);
        guildEvent(g, GuildEvent.joined, [me.player.data.name], me.player.guid);
    }

    /// The invited player declines: the inviter hears of it.
    @Handles(Opcode.CMSG_GUILD_DECLINE, WorldState.inWorld)
    void handleGuildDecline()
    {
        if (invited)
        {
            const declined = imported!"dmangos.protocol.guild".guildDecline(me.player.data.name);
            if (auto inviter = players.onlinePlayer(guildInviter))
                inviter.deliver(declined);
            else if (auto remote = players.remotePlayer(guildInviter))
                if (cluster.deliverRemote !is null)
                    cluster.deliverRemote(remote.node, guildInviter, cast(ushort) declined.opcode, declined.body_);
        }
        invited = 0;
    }

    /// A member gone (the guild's master: the highest rank left takes over).
    package(dmangos.world) void removeGuildMember(Guild g, uint member)
    {
        import std.algorithm.iteration : filter;
        import std.array : array;
        import dmangos.world.objects : HighGuid, makeGuid;

        if (g.leader == member)
        {
            GuildMemberRecord* best;
            foreach (ref m; g.members)
                if (m.guid != member && (best is null || m.rank < best.rank))
                    best = &m;
            if (best !is null)
            {
                const oldName = g.member(member).name;
                g.leader = best.guid;
                best.rank = GuildRank.master;
                env.worldDatabase.saveGuild(g.record);
                env.worldDatabase.saveGuildMember(g.id, best.guid, best.rank, best.publicNote, best.officerNote);
                guildEvent(g, GuildEvent.leaderChanged, [oldName, best.name]);
            }
        }
        g.members = g.members.filter!(m => m.guid != member).array;
        mirror.memberLeft(member);
        env.worldDatabase.deleteGuildMember(member);
        guildChanged(g);
    }

    /// Disbands the guild: everyone out, its rows gone.
    package(dmangos.world) void disbandGuild(Guild g)
    {
        guildEvent(g, GuildEvent.disbanded, null);
        foreach (m; g.members.dup)
        {
            mirror.memberLeft(m.guid);
            env.worldDatabase.deleteGuildMember(m.guid);
        }
        mirror.remove(g.id);
        env.worldDatabase.deleteGuild(g.id);
        info!"%s: guild %s '%s' disbanded"(me.remoteAddress, g.id, g.name);
        guildChanged(g);
    }

    @Handles(Opcode.CMSG_GUILD_LEAVE, WorldState.inWorld)
    void handleGuildLeave()
    {
        auto g = current();
        if (g is null)
            return result(GuildCommand.create, "", GuildError.notInGuild);
        if (g.leader == me.player.data.guid && g.members.length > 1)
            return result(GuildCommand.quit, "", GuildError.leaderLeave);
        if (g.leader == me.player.data.guid)
            return disbandGuild(g);
        result(GuildCommand.quit, g.name, GuildError.noMoreInGuild);
        logGuildEvent(g, GuildEventLogType.leaveGuild, me.player.data.guid);
        removeGuildMember(g, me.player.data.guid);
        guildEvent(g, GuildEvent.left, [me.player.data.name], me.player.guid);
    }

    @Handles(Opcode.CMSG_GUILD_REMOVE, WorldState.inWorld)
    void handleGuildRemove(const ClientGuildName request)
    {
        auto g = current();
        if (g is null)
            return result(GuildCommand.create, "", GuildError.notInGuild);
        if (!g.hasRight(ownRank(), GuildRight.remove))
            return result(GuildCommand.invite, "", GuildError.permissions);
        auto m = g.memberNamed(request.name);
        if (m is null)
            return result(GuildCommand.invite, request.name, GuildError.notInGuildS);
        if (m.guid == g.leader)
            return result(GuildCommand.quit, "", GuildError.leaderLeave);
        if (ownRank() >= m.rank)
            return result(GuildCommand.quit, request.name, GuildError.rankTooHighS);
        const removedName = m.name;
        logGuildEvent(g, GuildEventLogType.uninvitePlayer, me.player.data.guid, m.guid);
        removeGuildMember(g, m.guid);
        guildEvent(g, GuildEvent.removed, [removedName, me.player.data.name]);
    }

    @Handles(Opcode.CMSG_GUILD_DISBAND, WorldState.inWorld)
    void handleGuildDisband()
    {
        auto g = current();
        if (g is null)
            return result(GuildCommand.create, "", GuildError.notInGuild);
        if (g.leader != me.player.data.guid)
            return result(GuildCommand.invite, "", GuildError.permissions);
        disbandGuild(g);
    }

    // -----------------------------------------------------------------------
    // Ranks and leadership
    // -----------------------------------------------------------------------

    private void changeRank(bool promote, string name)
    {
        auto g = current();
        if (g is null)
            return result(GuildCommand.create, "", GuildError.notInGuild);
        if (!g.hasRight(ownRank(), promote ? GuildRight.promote : GuildRight.demote))
            return result(GuildCommand.invite, "", GuildError.permissions);
        auto m = g.memberNamed(name);
        if (m is null)
            return result(GuildCommand.invite, name, GuildError.notInGuildS);
        if (m.guid == me.player.data.guid)
            return result(GuildCommand.invite, "", GuildError.nameInvalid);
        if (promote ? ownRank() + 1 >= m.rank : ownRank() >= m.rank)
            return result(GuildCommand.invite, name, GuildError.rankTooHighS);
        if (!promote && m.rank >= g.lowestRank)
            return result(GuildCommand.invite, name, GuildError.rankTooLowS);
        m.rank = promote ? m.rank - 1 : m.rank + 1;
        env.worldDatabase.saveGuildMember(g.id, m.guid, m.rank, m.publicNote, m.officerNote);
        logGuildEvent(g, promote ? GuildEventLogType.promotePlayer : GuildEventLogType.demotePlayer, me.player.data.guid,
            m.guid, m.rank);
        guildEvent(g, promote ? GuildEvent.promotion : GuildEvent.demotion, [me.player.data.name, m.name,
            g.ranks[m.rank].name]);
        guildChanged(g);
    }

    @Handles(Opcode.CMSG_GUILD_PROMOTE, WorldState.inWorld)
    void handleGuildPromote(const ClientGuildName request)
    {
        changeRank(true, request.name);
    }

    @Handles(Opcode.CMSG_GUILD_DEMOTE, WorldState.inWorld)
    void handleGuildDemote(const ClientGuildName request)
    {
        changeRank(false, request.name);
    }

    @Handles(Opcode.CMSG_GUILD_LEADER, WorldState.inWorld)
    void handleGuildLeader(const ClientGuildName request)
    {
        auto g = current();
        if (g is null)
            return result(GuildCommand.create, "", GuildError.notInGuild);
        if (g.leader != me.player.data.guid)
            return result(GuildCommand.invite, "", GuildError.permissions);
        auto next = g.memberNamed(request.name);
        if (next is null)
            return result(GuildCommand.invite, request.name, GuildError.notInGuildS);
        auto self = g.member(me.player.data.guid);
        g.leader = next.guid;
        next.rank = GuildRank.master;
        self.rank = GuildRank.officer;
        env.worldDatabase.saveGuild(g.record);
        env.worldDatabase.saveGuildMember(g.id, next.guid, next.rank, next.publicNote, next.officerNote);
        env.worldDatabase.saveGuildMember(g.id, self.guid, self.rank, self.publicNote, self.officerNote);
        guildEvent(g, GuildEvent.leaderChanged, [me.player.data.name, next.name]);
        guildChanged(g);
    }

    /// A rank's name and rights changed, by the master (the master's own keep every right).
    @Handles(Opcode.CMSG_GUILD_RANK, WorldState.inWorld)
    void handleGuildRank(const ClientGuildRank request)
    {
        auto g = current();
        if (g is null)
            return result(GuildCommand.create, "", GuildError.notInGuild);
        if (g.leader != me.player.data.guid)
            return result(GuildCommand.invite, "", GuildError.permissions);
        if (request.id >= g.ranks.length)
            return;
        g.ranks[request.id].name = request.name;
        g.ranks[request.id].rights = request.id == GuildRank.master ? GuildRight.all : request.rights;
        static if (imported!"dmangos.clientversion".isTbc)
            setRankBank(g, request);
        rankListChanged(g);
    }

    @Handles(Opcode.CMSG_GUILD_ADD_RANK, WorldState.inWorld)
    void handleGuildAddRank(const ClientGuildName request)
    {
        auto g = current();
        if (g is null)
            return result(GuildCommand.create, "", GuildError.notInGuild);
        if (g.leader != me.player.data.guid)
            return result(GuildCommand.invite, "", GuildError.permissions);
        if (g.ranks.length >= maxRanks)
            return;
        g.ranks ~= GuildRankRecord(cast(uint) g.ranks.length, request.name,
            GuildRight.chatListen | GuildRight.chatSpeak);
        rankListChanged(g);
    }

    /// The lowest rank goes, if nobody holds it and five are left.
    @Handles(Opcode.CMSG_GUILD_DEL_RANK, WorldState.inWorld)
    void handleGuildDelRank()
    {
        auto g = current();
        if (g is null)
            return result(GuildCommand.create, "", GuildError.notInGuild);
        if (g.leader != me.player.data.guid)
            return result(GuildCommand.invite, "", GuildError.permissions);
        if (g.ranks.length <= minRanks)
            return;
        foreach (ref m; g.members)
            if (m.rank == g.lowestRank)
                return; // `ERR_GUILD_RANK_IN_USE` is not in 1.12's strings, so nothing is answered
        g.ranks = g.ranks[0 .. $ - 1];
        rankListChanged(g);
    }

    /**
     * 2.4.3: a rank's guild bank rights, as `CMSG_GUILD_RANK` sets them: its gold a day, each bought tab's rights and
     * items a day; the guild master's are unlimited. Its members' days begin again (CMaNGOS-tbc
     * `HandleGuildRankOpcode`, `SetBankRightsAndSlots`).
     */
    private void setRankBank(Guild g, const ClientGuildRank request)
    {
        static if (imported!"dmangos.clientversion".isTbc)
        {
            import dmangos.world.social.guildbank : bankFullRights, unlimited;

            const master = request.id == GuildRank.master;
            auto rank = &g.ranks[request.id];
            rank.bankMoneyPerDay = master ? unlimited : request.bankMoneyPerDay;
            foreach (tab; 0 .. 6)
            {
                const bought = tab < g.bankTabs.length;
                rank.tabRights[tab] = !bought ? 0 : master ? bankFullRights : request.tabs[2 * tab];
                rank.tabSlotsPerDay[tab] = !bought ? 0 : master ? unlimited : request.tabs[2 * tab + 1];
            }
            foreach (ref m; g.members)
                if (m.rank == request.id)
                {
                    m.bank = typeof(m.bank).init;
                    env.worldDatabase.saveGuildMemberBank(g.id, m.guid, m.bank);
                }
        }
    }

    private void rankListChanged(Guild g)
    {
        env.worldDatabase.saveGuildRanks(g.id, g.ranks);
        me.deliver(imported!"dmangos.protocol.guild".guildQueryResponse(g.record));
        guildBroadcast(g, imported!"dmangos.protocol.guild".guildQueryResponse(g.record));
        guildChanged(g);
    }

    // -----------------------------------------------------------------------
    // Texts and the tabard
    // -----------------------------------------------------------------------

    // The longest texts the client keeps: the rest it cuts off (the 3.3.5a client's `Packet_SMSG_GUILD_ROSTER`,
    // baaronz/decomp; the 1.12 and 2.4.3 FrameXML edit boxes' limits alike).
    private enum maxGuildMotd = 128, maxGuildInfo = 500, maxGuildNote = 31;

    /// `text`'s first `count` characters (UTF-8, cut between characters).
    private static string firstCharacters(string text, size_t count)
    {
        import std.utf : stride, UTFException;

        size_t at;
        foreach (_; 0 .. count)
        {
            if (at >= text.length)
                return text;
            try
                at += stride(text, at);
            catch (UTFException)
                return text[0 .. at];
        }
        return text[0 .. at > text.length ? text.length : at];
    }

    @Handles(Opcode.CMSG_GUILD_MOTD, WorldState.inWorld)
    void handleGuildMotd(const ClientGuildMotd request)
    {
        const motd = firstCharacters(request.motd, maxGuildMotd);
        auto g = current();
        if (g is null)
            return result(GuildCommand.create, "", GuildError.notInGuild);
        if (!g.hasRight(ownRank(), GuildRight.setMotd))
            return result(GuildCommand.invite, "", GuildError.permissions);
        g.motd = motd;
        env.worldDatabase.saveGuild(g.record);
        guildEvent(g, GuildEvent.motd, [motd]);
        guildChanged(g);
    }

    @Handles(Opcode.CMSG_GUILD_INFO_TEXT, WorldState.inWorld)
    void handleGuildInfoText(const ClientGuildInfoText request)
    {
        auto g = current();
        if (g is null)
            return result(GuildCommand.create, "", GuildError.notInGuild);
        if (!g.hasRight(ownRank(), GuildRight.modifyInfo))
            return result(GuildCommand.create, "", GuildError.permissions);
        g.info = firstCharacters(request.text, maxGuildInfo);
        env.worldDatabase.saveGuild(g.record);
        guildChanged(g);
    }

    private void setNote(const ClientGuildNote request, bool officer)
    {
        const name = request.name, note = firstCharacters(request.note, maxGuildNote);
        auto g = current();
        if (g is null)
            return result(GuildCommand.create, "", GuildError.notInGuild);
        if (!g.hasRight(ownRank(), officer ? GuildRight.editOfficerNote : GuildRight.editPublicNote))
            return result(GuildCommand.invite, "", GuildError.permissions);
        auto m = g.memberNamed(name);
        if (m is null)
            return result(GuildCommand.invite, name, GuildError.notInGuildS);
        if (officer)
            m.officerNote = note;
        else
            m.publicNote = note;
        env.worldDatabase.saveGuildMember(g.id, m.guid, m.rank, m.publicNote, m.officerNote);
        me.deliver(rosterOf(g));
        guildChanged(g);
    }

    @Handles(Opcode.CMSG_GUILD_SET_PUBLIC_NOTE, WorldState.inWorld)
    void handleGuildSetPublicNote(const ClientGuildNote request)
    {
        setNote(request, false);
    }

    @Handles(Opcode.CMSG_GUILD_SET_OFFICER_NOTE, WorldState.inWorld)
    void handleGuildSetOfficerNote(const ClientGuildNote request)
    {
        setNote(request, true);
    }

    /// `MSG_TABARDVENDOR_ACTIVATE`: the tabard designer's window.
    @Handles(Opcode.MSG_TABARDVENDOR_ACTIVATE, WorldState.inWorld)
    void handleTabardVendorActivate(const ClientGuid request)
    {
        import dmangos.world.creatures.npchandlers : NpcFlag;

        if (me.npcs.interactable(request.guid, NpcFlag.tabardDesigner) is null)
            return;
        me.deliver(imported!"dmangos.protocol.guild".tabardVendorActivate(request.guid));
    }

    /// A new guild emblem: the guild master's, at a tabard designer, for 10 gold.
    @Handles(Opcode.MSG_SAVE_GUILD_EMBLEM, WorldState.inWorld)
    void handleSaveGuildEmblem(const ClientSaveGuildEmblem request)
    {
        import dmangos.world.creatures.npchandlers : NpcFlag;

        enum uint success = 0, noGuild = 2, notMaster = 3, notEnoughMoney = 4, invalidVendor = 5;
        void emblemResult(uint result)
        {
            me.deliver(imported!"dmangos.protocol.guild".saveGuildEmblem(result));
        }

        const vendor = request.vendor;
        const uint[5] emblem = request.emblem;
        if (me.npcs.interactable(vendor, NpcFlag.tabardDesigner) is null)
            return emblemResult(invalidVendor);
        auto g = current();
        if (g is null)
            return emblemResult(noGuild);
        if (g.leader != me.player.data.guid)
            return emblemResult(notMaster);
        if (!me.player.canAfford(Copper(tabardCost)))
            return emblemResult(notEnoughMoney);
        me.player.pay(Copper(tabardCost));
        me.flushInventory(true);
        g.emblem = emblem;
        env.worldDatabase.saveGuild(g.record);
        emblemResult(success);
        me.deliver(imported!"dmangos.protocol.guild".guildQueryResponse(g.record));
        guildChanged(g);
    }

    // -----------------------------------------------------------------------
    // Chat, logins, logouts
    // -----------------------------------------------------------------------

    /// `CHAT_MSG_GUILD` and `CHAT_MSG_OFFICER`: from a rank that may speak, to those that may listen.
    package void chat(bool officer, uint language, string text)
    {
        import dmangos.protocol.chat : chatPacket;

        auto g = current();
        if (g is null)
            return;
        if (!g.hasRight(ownRank(), officer ? GuildRight.officerChatSpeak : GuildRight.chatSpeak))
            return;
        guildBroadcast(g, chatPacket(officer ? ChatType.CHAT_MSG_OFFICER : ChatType.CHAT_MSG_GUILD, cast(Language) language,
            me.player.guid, text, me.player.chatTag), officer ? GuildRight.officerChatListen : GuildRight.chatListen);
    }

    /// At login: the guild's message of the day, and its members hear the player signed on.
    package(dmangos.world) void login()
    {
        auto g = current();
        refreshGuildFields();
        if (g is null)
            return;
        me.deliver(imported!"dmangos.protocol.guild".guildEvent(GuildEvent.motd, [g.motd]));
        guildEvent(g, GuildEvent.signedOn, [me.player.data.name], me.player.guid);
    }

    /// At logout: its members hear it signed off; its level and zone kept for the roster.
    package(dmangos.world) void logout()
    {
        auto g = current();
        if (g is null)
            return;
        if (auto m = g.member(me.player.data.guid))
        {
            m.level = cast(ubyte) me.player.data.level;
            m.zone = me.player.data.zone;
            m.logoutTime = env.unixTime;
        }
        guildEvent(g, GuildEvent.signedOff, [me.player.data.name], me.player.guid);
    }
}

/**
 * A guild's life: founded by a game master, Jaina invited and in at the lowest rank, the guild's chat
 * heard by both, the message of the day set, Jaina promoted and demoted (not past the lowest rank,
 * not by herself), the roster, and her leaving; every step saved.
 */
unittest
{
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.social.guild;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields : PLAYER_GUILDID, PLAYER_GUILDRANK;
    import dmangos.bytes : ByteWriter;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    const at = Position(-8949.95f, -132.49f, 83.53f);
    auto anduin = loggedIn(context, db, 7, "Anduin", at, AccountLevel.administrator);
    auto jaina = loggedIn(context, db, 8, "Jaina", at);
    anduin.read();
    jaina.read();

    ubyte[] text(string s)
    {
        ByteWriter w;
        w.putCString(s);
        return w.data.dup;
    }

    bool got(TestClient* c, Opcode opcode)
    {
        foreach (p; c.read())
            if (p.opcode == opcode)
                return true;
        return false;
    }

    anduin.write(Opcode.CMSG_GUILD_CREATE, text("Knights of Stormwind"));
    auto g = context.guilds.named("knights of stormwind");
    assert(g !is null && g.leader == 7 && g.ranks.length == 5 && db.loadGuild(g.id).get.members.length == 1);
    assert(anduin.session.character.values.get!PLAYER_GUILDID == g.id);
    jaina.write(Opcode.CMSG_GUILD_CREATE, text("Mine"));
    assert(context.guilds.named("mine") is null, "not a game master's");

    anduin.read();
    anduin.write(Opcode.CMSG_GUILD_INVITE, text("Jaina"));
    assert(got(&jaina, Opcode.SMSG_GUILD_INVITE));
    jaina.write(Opcode.CMSG_GUILD_ACCEPT, null);
    assert(g.member(8) !is null && g.member(8).rank == GuildRank.initiate);
    assert(jaina.session.character.values.get!PLAYER_GUILDRANK == GuildRank.initiate);
    assert(got(&anduin, Opcode.SMSG_GUILD_EVENT), "Anduin hears she joined");
    jaina.read();

    // The guild's chat: both hear it.
    jaina.write(Opcode.CMSG_MESSAGECHAT, chatBody(ChatType.CHAT_MSG_GUILD, "Hello, guild!"));
    assert(got(&anduin, Opcode.SMSG_MESSAGECHAT) && got(&jaina, Opcode.SMSG_MESSAGECHAT));
    // Officers' chat: an initiate may not speak in it.
    jaina.write(Opcode.CMSG_MESSAGECHAT, chatBody(ChatType.CHAT_MSG_OFFICER, "psst"));
    assert(!got(&anduin, Opcode.SMSG_MESSAGECHAT));

    anduin.write(Opcode.CMSG_GUILD_MOTD, text("Raid tonight"));
    assert(g.motd == "Raid tonight" && db.loadGuild(g.id).get.motd == "Raid tonight" && got(&jaina, Opcode.SMSG_GUILD_EVENT));

    anduin.write(Opcode.CMSG_GUILD_PROMOTE, text("jaina"));
    assert(g.member(8).rank == GuildRank.member);
    anduin.write(Opcode.CMSG_GUILD_DEMOTE, text("Jaina"));
    anduin.write(Opcode.CMSG_GUILD_DEMOTE, text("Jaina"));
    assert(g.member(8).rank == GuildRank.initiate, "not below the lowest rank");
    jaina.read();
    jaina.write(Opcode.CMSG_GUILD_PROMOTE, text("Jaina"));
    assert(g.member(8).rank == GuildRank.initiate && got(&jaina, Opcode.SMSG_GUILD_COMMAND_RESULT), "no right");

    anduin.read();
    anduin.write(Opcode.CMSG_GUILD_ROSTER, null);
    foreach (p; anduin.read())
        if (p.opcode == Opcode.SMSG_GUILD_ROSTER)
            assert(p.body_[0] == 2, "two members");

    jaina.write(Opcode.CMSG_GUILD_LEAVE, null);
    assert(g.member(8) is null && context.guilds.of(8) is null && jaina.session.character.values.get!PLAYER_GUILDID == 0);
    assert(db.loadGuild(g.id).get.members.length == 1, "saved");

    // The event log (`guild_eventlog`): the invitation, the joining, a promotion, a demotion (the second one refused,
    // not logged), the leaving; each in the place after the last, saved, and read back with the guild.
    with (GuildEventLogType)
    {
        import std.algorithm.iteration : map;
        import std.array : array;

        const log = db.loadGuild(g.id).get.events;
        assert(log.map!(e => cast(GuildEventLogType) e.type).array == [invitePlayer, joinGuild, promotePlayer, demotePlayer,
            leaveGuild]);
        assert(log.map!(e => e.logGuid).array == [1, 2, 3, 4, 5]);
        assert(log[0].player1 == 7 && log[0].player2 == 8 && log[1].player1 == 8 && log[1].player2 == 0);
        assert(log[2].player1 == 7 && log[2].player2 == 8 && log[2].newRank == GuildRank.member);
        assert(log[3].newRank == GuildRank.initiate && log[4].player1 == 8 && log[0].time == context.unixTime);
        assert(g.events == log && g.inviterOf(8) == 7 && g.inviterOf(7) == 0);
    }
    // The master alone leaves: the guild is disbanded.
    anduin.write(Opcode.CMSG_GUILD_LEAVE, null);
    assert(context.guilds.count == 0 && db.loadGuild(g.id).isNull);
}

/**
 * A guild charter: bought from a guild master for 10 silver (its petition saved), signed by another
 * player (once), and refused at the turn-in with too few signatures.
 */
unittest
{
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.bytes : ByteWriter;
    import dmangos.world.creatures.creature : CreatureSpawn;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.character.player : Player;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.data.items[guildCharter] = context.data.items[itemShirt];
    context.data.items.edit(guildCharter).entry = guildCharter;
    enum uint guildMaster = 4974;
    auto master = cast() context.data.creatureTemplates[creatureInnkeeper];
    master.entry = guildMaster;
    master.npcFlags = 0x200 | 0x400; // petitioner, tabard designer
    context.data.creatureTemplates[guildMaster] = master;
    const at = Position(-8949.95f, -132.49f, 83.53f);
    auto varian = loggedIn(context, db, 7, "Varian", at);
    auto jaina = loggedIn(context, db, 8, "Jaina", at);
    CreatureSpawn spawn = {guid: 90200, entry: guildMaster, map: 0, x: at.x + 1, y: at.y, z: at.z};
    auto npc = context.creatureFactory.make(&spawn);
    context.map(0).addObject(npc);
    varian.read();
    jaina.read();
    auto me = cast(Player) varian.session.character;
    me.values.set!(imported!"dmangos.world.objects.updatefields".PLAYER_FIELD_COINAGE)(5000u); // exactly this much

    bool got(TestClient* c, Opcode opcode, out const(ubyte)[] body_)
    {
        foreach (p; c.read())
            if (p.opcode == opcode)
            {
                body_ = p.body_.dup;
                return true;
            }
        return false;
    }

    const(ubyte)[] b;
    varian.write(Opcode.CMSG_PETITION_SHOWLIST, ClientGuid(npc.guid));
    assert(got(&varian, Opcode.SMSG_PETITION_SHOWLIST, b) && b[9 .. 13] == [0x01, 0, 0, 0]);
    ByteWriter buy;
    buy.put(npc.guid);
    buy.put(uint(0));
    buy.put(ulong(0));
    buy.putCString("Order of the Lion");
    foreach (_; 0 .. 10)
        buy.put(uint(0));
    buy.put(ushort(0));
    buy.put(ubyte(0));
    buy.put(uint(1));
    buy.put(uint(0));
    varian.write(Opcode.CMSG_PETITION_BUY, buy.data);
    assert(me.money == Copper(4000), "ten silver");
    assert(me.hasItem(guildCharter), "the charter");
    import dmangos.world.core.defines : inventorySlotBag0, inventorySlotItemEnd;
    import dmangos.world.character.inventory : Item;

    Item charterItem;
    foreach (ubyte slot; 0 .. inventorySlotItemEnd)
        if (auto item = me.inventory[inventorySlotBag0, slot])
            if (item.entry == guildCharter)
                charterItem = item;
    assert(charterItem !is null);
    const charter = charterItem.fullGuid;
    const petition = db.loadPetition(charterItem.guid);
    assert(!petition.isNull && petition.get.name == "Order of the Lion" && petition.get.owner == 7);

    ByteWriter sign;
    sign.put(charter);
    sign.put(ubyte(1));
    jaina.write(Opcode.CMSG_PETITION_SIGN, sign.data);
    assert(got(&jaina, Opcode.SMSG_PETITION_SIGN_RESULTS, b) && b[16] == petitionSignOk);
    assert(db.loadPetition(charterItem.guid).get.signers == [8]);
    jaina.write(Opcode.CMSG_PETITION_SIGN, sign.data);
    assert(got(&jaina, Opcode.SMSG_PETITION_SIGN_RESULTS, b) && b[16] == petitionSignAlreadySigned, "once");

    varian.read();
    varian.write(Opcode.CMSG_TURN_IN_PETITION, ClientGuid(charter));
    assert(got(&varian, Opcode.SMSG_TURN_IN_PETITION_RESULTS, b) && b[0] == petitionTurnNeedMoreSignatures);
    assert(context.guilds.count == 0 && me.hasItem(guildCharter), "no guild yet; the charter kept");
}
