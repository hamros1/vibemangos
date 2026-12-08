/**
 * A player's queries: creatures', objects', items' and pages' texts, the time, its played time, inspecting another.
 */
module dmangos.world.session.queryhandlers;

import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.achievement : ClientQueryInspectAchievements;
import dmangos.protocol.item : readItemOk;
import dmangos.protocol.login : calendarDisabled, calendarEmpty, calendarPendingNone, uiTime;
import dmangos.protocol.lfg : lfgDisabled;
import dmangos.protocol.packet : Packet;
import dmangos.protocol.query : ClientPlayedTime, itemNameQueryResponse;
import dmangos.protocol.unit : inspect, inspectTalent;
import dmangos.world.character.quests : secondsToDailyReset;
import dmangos.world.character.talenthandlers : glyphsOf, talentRanks;
import dmangos.world.data.clientdata : TalentEntry;
import dmangos.world.session.charscreen : gameTimeBits;

final class Queries
{
    import dmangos.protocol.item : ClientReadItem;
    import dmangos.protocol.query : ClientItemNameQuery, ClientPageTextQuery;
    import dmangos.world.session.queries : creatureQueryResponse, gameObjectQueryResponse, itemQueryResponse;
    import dmangos.protocol.query : ServerCreatureQueryResponse, ServerGameObjectQueryResponse, ServerItemQueryResponse, ServerPlayedTime, ServerQueryTimeResponse;
    import dmangos.protocol.packet : ClientGuid;
    import dmangos.protocol.query : ClientItemQuerySingle, ClientObjectQuery;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character : Character, PlayerDirectory;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private Character me;

    // What it uses of the world, handed at construction.
    private WorldEnvironment env;
    private PlayerDirectory players;

    ///
    this(Character me, WorldEnvironment env, PlayerDirectory players)
    {
        this.me = me;
        this.env = env;
        this.players = players;
    }

    /// The client asks for a page (a book's, a letter's, a plaque's): it and each page after it, in turn.
    @Handles(Opcode.CMSG_PAGE_TEXT_QUERY, WorldState.inWorld)
    void handlePageTextQuery(const ClientPageTextQuery request)
    {
        uint page = request.page;
        foreach (_; 0 .. 64) // a chain of pages, not a loop
        {
            if (page == 0)
                break;
            import dmangos.protocol.query : pageTextQueryResponse;

            if (const p = page in env.worldData.pageTexts)
            {
                me.deliver(pageTextQueryResponse(page, p.text, p.next));
                page = p.next;
            }
            else
            {
                me.deliver(pageTextQueryResponse(page, "Item page missing.", 0));
                page = 0;
            }
        }
    }

    /// The client reads a carried item (one with pages): `SMSG_READ_ITEM_OK` and its guid; none there, not found.
    @Handles(Opcode.CMSG_READ_ITEM, WorldState.inWorld)
    void handleReadItem(const ClientReadItem request)
    {
        import dmangos.world.character.inventory : InventoryResult;

        auto item = me.state.inventory[request.bag, request.slot];
        if (item is null || item.proto is null || item.proto.details.pageText == 0)
            return me.bags.sendEquipError(InventoryResult.itemNotFound);
        me.deliver(readItemOk(item.fullGuid));
    }

    @Handles(Opcode.CMSG_ITEM_QUERY_SINGLE, WorldState.inWorld)
    void handleItemQuery(const ClientItemQuerySingle request)
    {
        me.send(ServerItemQueryResponse(itemQueryResponse(request.entry, request.entry in env.worldData.items,
            env.worldData.spells)));
    }

    @Handles(Opcode.CMSG_CREATURE_QUERY, WorldState.inWorld)
    void handleCreatureQuery(const ClientObjectQuery request)
    {
        me.send(ServerCreatureQueryResponse(creatureQueryResponse(request.entry,
            request.entry in env.worldData.creatureTemplates)));
    }

    @Handles(Opcode.CMSG_GAMEOBJECT_QUERY, WorldState.inWorld)
    void handleGameObjectQuery(const ClientObjectQuery request)
    {
        me.send(ServerGameObjectQueryResponse(gameObjectQueryResponse(request.entry,
            request.entry in env.worldData.gameObjectTemplates)));
    }

    static if (isWotlk)
        /// 3.3.5a's calendar asks how many invitations wait: none (there is no calendar yet).
        @Handles(Opcode.CMSG_CALENDAR_GET_NUM_PENDING, WorldState.inWorld)
        void handleCalendarPending()
        {
            me.deliver(calendarPendingNone());
        }

    static if (isWotlk)
        /// 3.3.5a's calendar opened: an empty one (no events, lockouts or holidays yet), on the server's date.
        @Handles(Opcode.CMSG_CALENDAR_GET_CALENDAR, WorldState.inWorld)
        void handleCalendarGet()
        {
            me.deliver(calendarEmpty(cast(uint) env.unixTime,
                gameTimeBits()));
        }

    static if (isWotlk)
        /// 3.3.5a's calendar: making, copying or inviting to an event is refused, so the client says why.
        @Handles([Opcode.CMSG_CALENDAR_ADD_EVENT, Opcode.CMSG_CALENDAR_COPY_EVENT, Opcode.CMSG_CALENDAR_EVENT_INVITE],
            WorldState.inWorld)
        void handleCalendarCommand()
        {
            me.deliver(calendarDisabled());
        }

    static if (isWotlk)
        /// 3.3.5a's Dungeon Finder: off (there is none yet). Its frame's questions and a join are answered so.
        @Handles([Opcode.CMSG_LFG_JOIN, Opcode.CMSG_LFD_PLAYER_LOCK_INFO_REQUEST, Opcode.CMSG_LFD_PARTY_LOCK_INFO_REQUEST],
            WorldState.inWorld)
        void handleDungeonFinder()
        {
            me.deliver(lfgDisabled());
        }

    static if (isWotlk)
        /// 3.3.5a: a timer world state asks the server's time.
        @Handles(Opcode.CMSG_UI_TIME_REQUEST, WorldState.inWorld)
        void handleUiTimeRequest()
        {
            me.deliver(uiTime(cast(uint) env.unixTime));
        }

    @Handles(Opcode.CMSG_QUERY_TIME, WorldState.inWorld)
    void handleQueryTime()
    {
        static if (isWotlk)
            me.send(ServerQueryTimeResponse(cast(uint) env.unixTime,
                secondsToDailyReset(env.unixTime)));
        else
            me.send(ServerQueryTimeResponse(cast(uint) env.unixTime));
    }

    static if (isWotlk)
        @Handles(Opcode.CMSG_PLAYED_TIME, WorldState.inWorld)
        void handlePlayedTime(const ClientPlayedTime request)
        {
            const progress = me.state.progress(me.secondsInWorld());
            me.send(ServerPlayedTime(progress.totalTime, progress.levelTime, request.show));
        }
    else
        @Handles(Opcode.CMSG_PLAYED_TIME, WorldState.inWorld)
        void handlePlayedTime()
        {
            const progress = me.state.progress(me.secondsInWorld());
            me.send(ServerPlayedTime(progress.totalTime, progress.levelTime));
        }

    /// The client asks for an item's name (and its inventory type).
    @Handles(Opcode.CMSG_ITEM_NAME_QUERY, WorldState.inWorld)
    void handleItemNameQuery(const ClientItemNameQuery request)
    {
        const item = request.entry in env.worldData.items;
        if (item is null)
            return;
        me.deliver(itemNameQueryResponse(request.entry, item.details.name,
            cast(uint) item.inventoryType));
    }

    /// 3.3.5a: the inspect frame's achievements of a player here (`SMSG_RESPOND_INSPECT_ACHIEVEMENTS`).
    @Handles(Opcode.CMSG_QUERY_INSPECT_ACHIEVEMENTS, WorldState.inWorld)
    void handleQueryInspectAchievements(const ClientQueryInspectAchievements
        request)
    {
        static if (isWotlk)
        {
            import dmangos.protocol.achievement : CriterionProgress, EarnedAchievement, inspectAchievements;

            auto other = players.onlinePlayer(request.guid);
            if (other is null || other.state is null || other.achievements is null)
                return;
            EarnedAchievement[] earned;
            CriterionProgress[] progress;
            other.achievements.lists(earned, progress);
            me.deliver(inspectAchievements(request.guid, earned, progress));
        }
    }

    /// The client inspects a player: one it may not attack, within 28 yards, is shown (`SMSG_INSPECT`).
    @Handles(Opcode.CMSG_INSPECT, WorldState.inWorld)
    void handleInspect(const ClientGuid request)
    {
        import dmangos.world.combat.relations : canAttack;

        auto other = players.onlinePlayer(request.guid);
        if (other is null || other.state is null || other.map !is me.map)
            return;
        const a = me.state.position, b = other.state.position;
        if (a.distanceSq(b) > 28.0f ^^ 2)
            return;
        // 2.4.3: anyone not hostile, the other faction's too in a sanctuary (the cores' `CanAttack` only)
        if ((!isTbc
                && env.clientData.teamForRace(me.state.race) != env.clientData.teamForRace(other.state.race))
            || (other !is me && canAttack(me.melee.relatingNow(), other.melee.relatingNow(), env.clientData)))
            return;
        static if (isWotlk)
            me.deliver(wotlkInspect(request.guid, other));
        else static if (isTbc)
            me.deliver(inspectTalent(request.guid, inspectTalentBits(other)));
        else
            me.deliver(inspect(request.guid));
    }

    /// 3.3.5a's inspect: `other`'s talents, and its worn items with their enchantments and gems.
    static if (isWotlk)
    private Packet wotlkInspect(ulong guid, Character other)
    {
        import dmangos.protocol.spell : InspectItem, wotlkInspectTalent;
        import dmangos.world.objects.updatefields : ITEM_FIELD_CREATOR, ITEM_FIELD_PROPERTY_SEED,
            ITEM_FIELD_RANDOM_PROPERTIES_ID, PLAYER_CHARACTER_POINTS1;

        InspectItem[19] items;
        foreach (ubyte slot; 0 .. 19)
            if (const item = other.state.inventory.equipped(slot))
            {
                items[slot].entry = item.entry;
                foreach (k; 0 .. 12)
                    items[slot].enchantments[k] = cast(ushort) item.enchantment(k);
                items[slot].randomProperty = cast(ushort) item.values.get!ITEM_FIELD_RANDOM_PROPERTIES_ID;
                items[slot].creator = item.values.get!ITEM_FIELD_CREATOR;
                items[slot].seed = cast(uint) item.values.get!ITEM_FIELD_PROPERTY_SEED;
            }
        return wotlkInspectTalent(guid, other.state.values.get!PLAYER_CHARACTER_POINTS1,
            talentRanks(env.clientData, other.state),
            glyphsOf(other.state), items);
    }

    /**
     * 2.4.3's inspect talents: each of the class's three tabs (in page order) has a bit for each rank of each of its
     * talents, in row, column and id order; a talent known sets the bit of its highest rank known. The bits go seven
     * a byte (the eighth unused), 61 bytes (both cores' `HandleInspectOpcode`).
     */
    private ubyte[] inspectTalentBits(Character other)
    {
        import std.algorithm : sort;

        auto bytes = new ubyte[61];
        const classMask = 1u << (other.state.classId - 1);
        uint[3] tabs;
        foreach (ref tab; env.clientData.talentTabs.rows)
            if ((tab.classMask & classMask) && tab.tabPage < 3)
                tabs[tab.tabPage] = tab.tabId;
        uint position;
        foreach (tab; tabs)
        {
            const(TalentEntry)*[] talents;
            foreach (ref t; env.clientData.talents.rows)
                if (tab && t.talentTab == tab)
                    talents ~= &t;
            talents.sort!((a, b) => a.row != b.row ? a.row < b.row : a.col != b.col ? a.col < b.col : a.talentId < b.talentId);
            foreach (t; talents)
            {
                uint ranks;
                foreach (k, spell; t.rankId)
                    if (spell)
                        ranks = cast(uint) k + 1;
                foreach_reverse (k; 0 .. ranks)
                    if (t.rankId[k] && other.state.hasSpell(t.rankId[k]))
                    {
                        const bit = position + k, at = bit / 7 * 8 + bit % 7;
                        if (at / 8 < bytes.length)
                            bytes[at / 8] |= cast(ubyte)(1 << (at % 8));
                        break;
                    }
                position += ranks;
            }
        }
        return bytes;
    }
}
