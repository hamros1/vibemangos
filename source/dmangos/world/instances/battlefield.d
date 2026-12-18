/**
 * A player's part in battlegrounds: its opcodes (joining a queue, accepting or leaving, the scoreboard, the spirit
 * healer, the flag carriers' places), its saved place in a copy, and what it is told. The copies and the queues it
 * reaches are `dmangos.world.instances.battleground`'s and `dmangos.world.instances.bgqueue`'s.
 */
module dmangos.world.instances.battlefield;

import dmangos.world.instances.battleground;
import dmangos.world.instances.samefaction : sidesChanged;
import std.typecons : Flag, No, Yes;


import core.time : Duration, MonoTime, minutes, msecs, seconds;

import dmangos.bytes : ByteReader;
import dmangos.protocol.chat : chatPacket;
import dmangos.protocol.packet : Packet;
import dmangos.world.instances.bgqueue;
import dmangos.world.character.store : NameInfo;
import dmangos.world.character : AlreadySaved, InventorySave;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.data.database : BattlegroundReward, PvpStatsBattleground, PvpStatsPlayer;
import dmangos.world.core.context : WorldContext;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.world.core.map : Map, MapObject;
import dmangos.world.core.online : OnlinePlayer;
import dmangos.protocol.opcodes : ChatType, Language, Opcode;
import dmangos.world.session.packets : ServerNameQueryResponse;
import dmangos.world.character.player : PlayerState;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.battlefieldmgr : ClientBattlefieldMgrAnswer, ClientBattlefieldMgrBattle;
import dmangos.world.events.wintergrasp : wintergraspBattle;
import dmangos.world.events.gameevents : EventCalendar;
import dmangos.protocol.arena : arenaNoTeam;
import dmangos.protocol.battleground : ClientBattlemasterJoinArena, PlayerPositions, areaSpiritHealerTime, battlefieldStatus, battlegroundPlayerJoined, battlegroundPlayerLeft, battlegroundPlayerPositions, groupJoinedBattleground, pvpCredit;
import dmangos.protocol.mail : receivedMail;
import dmangos.protocol.worldstate : notification, updateWorldState;
import dmangos.world.core.map : MapDirectory;
import dmangos.world.instances.arena : ArenaRules, arenaFifteenSeconds;
import dmangos.world.instances.eyeofthestorm : EyeRules;
import dmangos.world.instances.participant : BattlegroundParticipant, BattlegroundResults;

/// The battleground opcodes of a player in the world. See the module documentation.
/// 3.3.5a: Arena - Dampening and Battleground - Dampening, 10% less healing done (patch 3.3.2).
enum uint spellArenaDampening = 74_410, spellBattlegroundDampening = 74_411;

final class Battlefield
{
    import dmangos.world.spells.aurahandlers : PlayerAuras;
    import dmangos.world.character.itemhandlers : Bags;
    import dmangos.world.character.death : Death;
    import dmangos.world.social.grouphandlers : Grouping;
    import dmangos.world.combat.honor : Honor;
    import dmangos.world.creatures.npchandlers : NpcServices;
    import dmangos.world.combat.pvp : PvP;
    import dmangos.world.character.questhandlers : QuestLog;
    import dmangos.world.character.reputationhandlers : Reputations;
    import dmangos.world.spells.spellhandlers : Spells;
    import dmangos.world.character.teleport : Travel;
    import dmangos.world.events.zonepvp : ZonePvp;
    import dmangos.world.character.roles : peer, PlayerSelf;
    import dmangos.cluster.services : ServiceHost;
    import dmangos.world.character : PlayerDirectory;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.core.idsource : IdSource;
    import dmangos.world.character : Character;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.events.scourge : InvasionFollower;
    import dmangos.world.events.worldpvp : WorldPvpFollower;
    import dmangos.world.instances.dungeons : Dungeons;
    import dmangos.world.social.group : Groups;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;
    import dmangos.world.creatures.creature : Npc;
    import dmangos.protocol.packet : ClientGuid;
    import dmangos.world.character.player : DeathState;
    import dmangos.world.creatures.npchandlers : NpcFlag;

    private PlayerSelf me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        PlayerAuras auras;
        Bags bags;
        Death death;
        Grouping grouping;
        Honor honor;
        NpcServices npcs;
        PvP pvp;
        QuestLog quests;
        Reputations reputations;
        Spells spells;
        Travel travel;
        ZonePvp zonePvp;
    }

    // What it uses of the world, handed at construction.
    private Battlegrounds battlegrounds;
    private WorldContext context;
    private Dungeons dungeons;
    private WorldEnvironment env;
    private Groups groups;
    private IdSource ids;
    private InvasionFollower invasionHere;
    private PlayerDirectory players;
    private ServiceHost services;
    private WorldPvpFollower worldPvp;
    private EventCalendar calendar; /// the Sun's Reach reclamation's, 2.4.3's
    import dmangos.world.social.arenahandlers : ArenaTeaming;
    import dmangos.world.social.arenateam : ArenaTeam;
    private ArenaTeaming arenaTeams; /// 2.4.3's

    ///
    this(Character me,
         Battlegrounds battlegrounds,
         WorldContext context,
         Dungeons dungeons,
         WorldEnvironment env,
         Groups groups,
         IdSource ids,
         InvasionFollower invasionHere,
         PlayerDirectory players,
         ServiceHost services,
         WorldPvpFollower worldPvp,
         EventCalendar calendar,
         ArenaTeaming arenaTeams = null)
    {
        this.arenaTeams = arenaTeams;
        this.me = me;
        this.character = me;
        this.battlegrounds = battlegrounds;
        this.context = context;
        this.dungeons = dungeons;
        this.env = env;
        this.groups = groups;
        this.ids = ids;
        this.invasionHere = invasionHere;
        this.players = players;
        this.services = services;
        this.worldPvp = worldPvp;
        this.calendar = calendar;
    }

    import dmangos.protocol.battleground : ClientBattlefieldList, ClientBattlefieldPort, ClientBattlemasterJoin,
        ClientLeaveBattlefield;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.log : info, warning;
    import dmangos.world.instances.battleground;
    import dmangos.world.instances.bgqueue;
    import dmangos.world.data.database : BattlegroundData, BattlegroundReward;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes;
    import dmangos.protocol.updatefields;

    /// `BGData`: the copy the player is in, and where it came from.
    package(dmangos.world) BattlegroundData battleground_;

    /// Loads the player's battleground data, at login or arrival.
    package(dmangos.world) void load()
    {
        battleground_ = env.worldDatabase.loadBattlegroundData(me.state.lowGuid);
    }

    /// Saves the player's battleground data, with the character.
    package(dmangos.world) void save()
    {
        env.worldDatabase.saveBattlegroundData(me.state.lowGuid, battleground_);
    }

    /// The player's team as the battlegrounds count it: 0 the Alliance, 1 the Horde.
    private Side battlegroundTeam()
    {
        import dmangos.world.data.clientdata : Team;

        return env.clientData.teamForRace(me.state.race) == Team.horde ? Side.horde : Side.alliance;
    }

    /// The copy the player is in, if it runs on this node.
    package(dmangos.world) Battleground current()
    {
        if (battleground_.instance == 0 || battlegroundOfMap(me.state.mapId) == BattlegroundType.none)
            return null;
        return battlegrounds.find(battleground_.instance);
    }

    /// Whether the player may join a battleground: no Deserter.
    private bool mayJoin()
    {
        return me.state.auras.find(spellDeserter) is null;
    }

    /// `SMSG_GROUP_JOINED_BATTLEGROUND`
    private void sendGroupJoinedBattleground(int result)
    {
        me.deliver(groupJoinedBattleground(result));
    }

    /// The list of copies for a battlemaster or the PvP panel.
    package(dmangos.world) void sendList(ulong battlemaster, BattlegroundType type, bool fromPvpPanel = false)
    {
        services.call!(BattlegroundQueueHost.list)(BattlegroundList(me.state.guid, env.node, battlemaster,
            type, cast(ubyte) me.state.level, fromPvpPanel));
    }

    /// The battleground a battlemaster creature sends players to; `none` if it is none.
    package(dmangos.world) BattlegroundType battlemasterType(Npc creature)
    {
        const entry = creature.npcValues.get!OBJECT_FIELD_ENTRY;
        return env.worldData.battlemasters.get(entry, BattlegroundType.none);
    }

    /// Whether the player is of the levels a battlemaster takes (told if not).
    package(dmangos.world) bool canTalkToBattlemaster(BattlegroundType type, bool tell)
    {
        const t = type in env.worldData.battlegroundTemplates;
        if (t is null || env.settings.hardcore) // (Hardcore: "PvP battlegrounds are completely disabled", 1.14.4)
            return false;
        if (levelAllowed(*t, me.state.level))
            return true;
        if (tell)
            if (const text = stringLevelRequirement in env.worldData.serverStrings)
                me.deliver(notification(*text));
        return false;
    }

    /**
     * The player leaves its copy: out of it, back where it came from if `teleport`; Deserter if
     * the battle was on (or about to be), but for game masters.
     */
    package(dmangos.world) void leave(Flag!"teleport" teleport)
    {
        import dmangos.world.spells.casting : SpellTargets, TargetFlags;

        if (battleground_.instance == 0)
            return;
        bool deserted;
        if (auto copy = battlegrounds.find(battleground_.instance))
        {
            deserted = copy.deserting && !isArena(copy.type) && !me.allowsStaff("staff.game_master") && env.settings.battlegroundCastDeserter;
            leaveTeamRaid(copy, sideOf(battleground_.team));
            copy.removed(me.state.guid);
        }
        else // its copy runs elsewhere, or is gone: the queue frees the slot all the same
            services.call!(BattlegroundQueueHost.left)(BattlegroundLeft(battleground_.instance, me.state.guid,
                sideOf(battleground_.team)));
        static if (isWotlk)
        {
            removeAuraHere(spellArenaDampening);
            removeAuraHere(spellBattlegroundDampening);
        }
        const back = battleground_;
        battleground_ = BattlegroundData.init;
        save();
        info!"%s: '%s' left battleground copy %s%s"(me.remoteAddress, me.state.name, back.instance,
            deserted ? " (a deserter)" : "");
        if (deserted)
            if (const spell = env.worldData.spells.spell(spellDeserter))
                spells.castSpell(spell, SpellTargets(TargetFlags.self, me.state.guid), Yes.triggered, 0);
        if (teleport && battlegroundOfMap(me.state.mapId) != BattlegroundType.none)
            returnFromBattleground(back);
    }

    /// Back to where it was when it went in (else its home).
    private void returnFromBattleground(const BattlegroundData back)
    {
        if (back.joinMap != 0 || back.joinX != 0 || back.joinY != 0)
            if (travel.teleportTo(back.joinMap, Position(back.joinX, back.joinY, back.joinZ, back.joinO)))
                return;
        const home = me.state.data.homeBind;
        travel.teleportTo(home.map, Position(home.x, home.y, home.z, 0));
    }

    /**
     * `CMSG_BATTLEFIELD_PORT`'s entering half: the queue's answer. The player's way back is where it is
     * now (a dungeon or another battleground: its home), and it goes to its team's start.
     */
    package(dmangos.world) void enterBattleground(const BattlegroundEntry e)
    {
        import dmangos.world.data.clientdata : MapType;

        if (battleground_.instance == e.instance && (me.instanceId == e.instance || me.transferring))
            return;
        const t = e.type in env.worldData.battlegroundTemplates;
        if (t is null)
            return;
        const start = t.startLocations[e.team] in env.worldData.safeLocations;
        if (start is null)
            return warning!"battleground %s: no start location %s"(e.type, t.startLocations[e.team]);
        // Already in another copy: out of it first (no teleport, no deserter).
        if (battleground_.instance && battleground_.instance != e.instance)
        {
            if (auto copy = battlegrounds.find(battleground_.instance))
                copy.removed(me.state.guid);
            else
                services.call!(BattlegroundQueueHost.left)(BattlegroundLeft(battleground_.instance,
                    me.state.guid, sideOf(battleground_.team)));
        }
        BattlegroundData d;
        const here = env.clientData.maps.lookup(me.state.mapId);
        if (battleground_.instance && battlegroundOfMap(me.state.mapId) != BattlegroundType.none)
        {
            d = battleground_; // the way back stays the first copy's
        }
        else if (here is null || here.isDungeon || here.isBattleground)
        {
            const home = me.state.data.homeBind;
            d.joinMap = home.map;
            d.joinX = home.x;
            d.joinY = home.y;
            d.joinZ = home.z;
        }
        else
        {
            const p = me.state.position;
            d.joinMap = me.state.mapId;
            d.joinX = p.x;
            d.joinY = p.y;
            d.joinZ = p.z;
            d.joinO = p.orientation;
        }
        d.instance = e.instance;
        d.type = e.type;
        d.team = e.team;
        battleground_ = d;
        save();
        if (me.state.deathState != DeathState.alive)
            death.bringBack(1.0f);
        info!"%s: '%s' goes into %s (copy %s)"(me.remoteAddress, me.state.name, cast(BattlegroundType) e.type,
            e.instance);
        travel.teleportTo(start.map, Position(start.x, start.y, start.z, start.orientation), null, e.instance, No.checked,
            e.requiresLiveCopy ? Yes.requiresLiveBattleground : No.requiresLiveBattleground);
    }

    package(dmangos.world) void refusedBattlegroundEntry(uint instance)
    {
        if (battleground_.instance != instance)
            return;
        services.call!(BattlegroundQueueHost.left)(BattlegroundLeft(instance, me.state.guid, sideOf(battleground_.team)));
        battleground_ = BattlegroundData.init;
        save();
    }

    /// The player arrived on a battleground map (at the world port's end): the copy adds it.
    package(dmangos.world) void battlegroundArrived()
    {
        if (battlegroundOfMap(me.state.mapId) == BattlegroundType.none || battleground_.instance != me.instanceId)
            return;
        if (auto copy = battlegrounds.find(battleground_.instance))
        {
            if (battlegrounds.durable)
            {
                const progress = me.state.progress(me.secondsInWorld());
                env.worldDatabase.saveProgress(progress);
                context.settleWrites(); // recovery must be able to find the character on this map
            }
            copy.arrived(me.state, sideOf(battleground_.team)); // its world states went with the map's packets
            static if (isWotlk) // patch 3.3.2: "All healing abilities ... decreased in effectiveness by 10%"
                castHere(isArena(copy.type) ? spellArenaDampening : spellBattlegroundDampening);
            sidesChanged(copy, env.clientData);
            pvp.updatePvP(Yes.state);
            me.flushPlayerChanges();
            joinTeamRaid(copy);
        }
    }

    /**
     * A player who came alone joins its team's raid in the copy: the first of the team leads it (the group
     * is made when the second comes). One who came with a group stays in it.
     */
    private void joinTeamRaid(Battleground copy)
    {
        import dmangos.world.social.groupservice : GroupOp;

        if (groups.of(me.state.guid) !is null || me.state.guid in copy.inTeamRaid)
            return;
        const team = battleground_.team;
        const leaderGuid = copy.raidLeaderOf.get(team, 0);
        auto leader = leaderGuid && leaderGuid != me.state.guid && leaderGuid in copy.members
            ? cast(typeof(character)) copy.memberSession(leaderGuid) : null;
        if (leader is null || leader.state is null)
        {
            copy.raidLeaderOf[team] = me.state.guid;
            copy.inTeamRaid[me.state.guid] = true;
            return;
        }
        copy.inTeamRaid[me.state.guid] = true;
        if (context.battlegroup is null)
            return leader.grouping.groupCommand(GroupOp.battlegroundAdd, me.state.guid, me.state.name);

        auto raids = context.battlegroup.raids;
        auto raid = raids.of(leaderGuid);
        if (raid is null)
        {
            raid = raids.newGroup();
            if (!raid.addLeaderInvite(leaderGuid, leader.state.name))
                return;
            raid.create();
            raid.convertToRaid();
        }
        raid.addMember(me.state.guid, me.state.name);
    }

    /// Leaving the copy: out of its team raid; a leader's place passes to whoever leads the raid now.
    private void leaveTeamRaid(Battleground copy, Side team)
    {
        import dmangos.world.social.groupservice : GroupOp;

        if (context.battlegroup !is null || me.state.guid !in copy.inTeamRaid)
            return;
        copy.inTeamRaid.remove(me.state.guid);
        auto group = groups.of(me.state.guid);
        if (copy.raidLeaderOf.get(team, 0) == me.state.guid)
        {
            copy.raidLeaderOf.remove(team);
            if (group !is null)
                foreach (ref m; group.members)
                    if (m.guid != me.state.guid && m.guid in copy.inTeamRaid)
                    {
                        copy.raidLeaderOf[team] = m.guid;
                        break;
                    }
        }
        if (group !is null)
            grouping.groupCommand(GroupOp.disband);
    }

    /**
     * Logged in (or arrived from another node) on a battleground's map: back into its copy if it
     * still runs and keeps the player's place; else out,
     * back where it came from.
     */
    package(dmangos.world) void battlegroundOnLogin(bool migrated = false)
    {
        if (battlegroundOfMap(me.state.mapId) == BattlegroundType.none || !dungeons.hostsDungeon(me.state.mapId))
            return;
        auto copy = current();
        if (copy !is null && (migrated || copy.status != BattlegroundStatus.waitLeave || copy.canRejoinFinalScore()))
            if (auto member = me.state.guid in copy.members)
            {
                const rejoined = member.offlineSince != MonoTime.init;
                copy.arrived(me.state, sideOf(battleground_.team));
                sidesChanged(copy, env.clientData);
                // A login on another node can send an empty world-state packet before this handoff.
                if (migrated)
                    sendInitWorldStates(me.state.zone);
                pvp.updatePvP(Yes.state);
                me.flushPlayerChanges();
                copy.rules.playerRestored(copy, me.state.guid);
                // A gateway's login packets cannot see the temporary raid on the shared match host.
                if (rejoined && context.battlegroup !is null)
                {
                    joinTeamRaid(copy);
                    if (auto raid = context.battlegroup.raids.of(me.state.guid))
                    {
                        character.groupChanged();
                        raid.updatePlayerOnlineStatus(character, online: true);
                    }
                }
                return;
            }
        info!"%s: '%s' is on a battleground's map, out of its copy: sent back"(me.remoteAddress, me.state.name);
        const back = battleground_;
        if (copy !is null)
        {
            leaveTeamRaid(copy, sideOf(battleground_.team));
            copy.removed(me.state.guid);
        }
        else if (back.instance)
            services.call!(BattlegroundQueueHost.left)(BattlegroundLeft(back.instance, me.state.guid, back.team));
        battleground_ = BattlegroundData.init;
        save();
        services.call!(BattlegroundQueueHost.status)(BattlegroundPlayer(me.state.guid, env.node));
        returnFromBattleground(back);
    }

    /**
     * The battle is over, for this player: alive again if dead (else out of combat), its marks of honor
     * (a spell that makes them).
     */
    package(dmangos.world) void battlegroundEndedHere(uint markSpell)
    {
        if (me.state.deathState != DeathState.alive)
            death.bringBack(1.0f);
        castHere(markSpell);
    }

    /// Pays from a durable entitlement on the node that owns the character.
    package(dmangos.world) void payReward(const ref BattlegroundReward reward)
    {
        payBattleground(reward, null, (ref const p) => env.worldDatabase.payBattlegroundReward(reward, p));
    }

    /// The event rewards whose quest credit this session applied, their payment not yet written.
    private bool[ulong[4]] creditedBattlegroundEvents;

    /**
     * Pays an objective's reward from its durable row (`Battleground.eventRewards`), once: its quest credit is applied
     * here and the quest log's changed rows are written with the receipt, its honor and its reputation. A payment
     * that does not commit is tried at the next poll; the credit is not applied twice meanwhile.
     */
    package(dmangos.world) void payBattlegroundEventReward(const ref imported!"dmangos.world.data.database".BattlegroundEventReward event)
    {
        import dmangos.world.character.quests : QuestStatus;

        const ulong[4] key = [event.reward.realm, event.reward.match, event.event, event.reward.player];
        if (key !in creditedBattlegroundEvents)
        {
            if (event.castSpell)
                castHere(event.castSpell);
            if (event.killCredit)
                this.quests.scriptKillCredit(event.killCredit, 0);
            creditedBattlegroundEvents[key] = true;
        }
        QuestStatus[] quests;
        foreach (ref q; me.state.questStatus)
            if (q.changed)
                quests ~= q;
        if (!payBattleground(event.reward, quests,
                (ref const p) => env.worldDatabase.payBattlegroundEventReward(event, p)))
            return;
        creditedBattlegroundEvents.remove(key);
        foreach (ref q; me.state.questStatus) // written with the receipt
            foreach (ref saved; quests)
                if (q.quest == saved.quest && q == saved)
                    q.changed = false;
    }

    /// The payment of `reward`, with `quests` written alongside; `commit` writes it with its receipt. Whether it paid.
    private bool payBattleground(const ref BattlegroundReward reward, imported!"dmangos.world.character.quests".QuestStatus[] quests,
        scope bool delegate(ref const imported!"dmangos.world.data.database".BattlegroundPayment) commit)
    {
        import std.algorithm.comparison : max;
        import dmangos.mysql : TransactionLost;
        import dmangos.world.data.database : BattlegroundPayment, MailItem, MailRecord;
        import dmangos.world.core.defines : nullBag, nullSlot, inventorySlotBag0;
        import dmangos.world.character.inventory : Inventory, Item, ItemChange, ItemPosCount, ItemState, itemDynFlagBound;
        import dmangos.world.character.reputation : Reputation;
        import dmangos.world.spells.ids : SpellEffect;

        BattlegroundPayment payment;
        payment.quests = quests;
        payment.money = me.state.money.amount;
        payment.playerBytes = me.state.values[PLAYER_BYTES_2];
        auto inventory = me.state.inventory;
        if (inventory.hasChanges)
            me.flushInventory();

        ItemPosCount[] destinations;
        Item[] stacks;
        uint carried;
        // A mark that can never be made (its spell or item missing from the data) must not hold back the
        // honor and reputation of the same entitlement, nor keep it pending to be retried every second.
        bool markPrepared()
        {
            const spell = env.worldData.spells.spell(reward.markSpell);
            if (spell is null)
                return false;
            uint entry, count;
            foreach (i, effect; spell.effect)
                if (effect == SpellEffect.createItem)
                {
                    entry = spell.itemType[i];
                    count = cast(uint) max(1, spell.simpleValue(i));
                    break;
                }
            if (!entry || entry !in env.worldData.items)
                return false;
            inventory.canStoreNew(nullBag, nullSlot, destinations, entry, count);
            foreach (destination; destinations)
            {
                auto item = inventory.create(entry, destination.count);
                if (item is null)
                    return false;
                stacks ~= item;
                auto existing = inventory[destination.pos];
                auto row = existing is null ? item.record : existing.record;
                if (existing !is null)
                    row.count += destination.count;
                else
                {
                    const bag = cast(ubyte)(destination.pos >> 8);
                    if (bag != inventorySlotBag0)
                        row.bag = inventory[inventorySlotBag0, bag].record.guid;
                    row.slot = cast(ubyte) destination.pos;
                }
                if (Inventory.bindsWhenStored(item.proto, destination.pos))
                    row.flags |= itemDynFlagBound;
                payment.inventory ~= ItemChange(existing is null ? ItemState.new_ : ItemState.changed, row);
                carried += destination.count;
            }
            if (carried < count)
            {
                // Bags full: the rest comes by mail.
                auto item = inventory.create(entry, count - carried);
                if (item is null || item.count != count - carried)
                    return false;
                item.bind();
                payment.mailedItem = item.record;
                auto mail = &payment.mail;
                mail.id = ids.nextMailId();
                mail.stationery = 61;
                mail.sender = mail.receiver = me.state.lowGuid;
                mail.subject = "Battleground rewards";
                mail.checked = 0x04;
                mail.items = [MailItem(payment.mailedItem.guid, entry)];
                mail.deliverTime = env.unixTime;
                mail.expireTime = mail.deliverTime + 30 * 24 * 60 * 60;
            }
            return true;
        }
        if (reward.markSpell && !markPrepared())
        {
            import dmangos.log : warning;

            warning!"battleground reward of match %s for player %s: mark spell %s cannot make an item; paying the rest"(
                reward.match, reward.player, reward.markSpell);
            destinations = null;
            stacks = null;
            carried = 0;
            payment.inventory = null;
            payment.mail = MailRecord.init;
            payment.mailedItem = typeof(payment.mailedItem).init;
        }

        Reputation draft;
        if (reward.reputation.length && me.state.reputation !is null)
        {
            draft = new Reputation(env.clientData, 1u << (me.state.race - 1), 1u << (me.state.classId - 1));
            draft.states = me.state.reputation.states;
            draft.made = me.state.reputation.made.dup;
            foreach (ref gain; reward.reputation)
                if (const faction = env.clientData.factions.lookup(gain.faction))
                    draft.change(faction, gain.amount, true, env.worldData.spillovers);
            payment.reputation = draft.takeChanged();
        }
        if (reward.honor)
            honor.save();
        if (!context.settleWrites())
            return false;
        try
        {
            if (!commit(payment))
                return false;
        }
        catch (TransactionLost error)
        {
            // If COMMIT succeeded before the connection dropped, this session may have stale item slots.
            character.connection.kick("the battleground reward transaction lost its database connection");
            throw error;
        }

        Item delivered;
        foreach (i, item; stacks)
            delivered = inventory.store(destinations[i .. i + 1], item);
        if (delivered !is null)
        {
            bags.sendNewItem(delivered, carried, Yes.received, Yes.created);
            me.flushInventory(InventorySave(AlreadySaved()));
        }
        if (payment.mail.id)
            me.deliver(receivedMail());
        if (draft !is null)
        {
            me.state.reputation = draft;
            reputations.sendReputationChanges(-1);
            foreach (ref gain; reward.reputation)
                reputations.reputationChanged(gain.faction);
        }
        if (reward.honor)
        {
            honor.load();
            me.deliver(pvpCredit(reward.honor, 0, 0));
            me.flushPlayerChanges();
        }
        return true;
    }

    /// Casts `spell` on the player itself, triggered, if the spell exists.
    package(dmangos.world) void castHere(uint spell)
    {
        import dmangos.world.spells.casting : SpellTargets, TargetFlags;

        if (spell)
            if (const info = env.worldData.spells.spell(spell))
                spells.castSpell(info, SpellTargets(TargetFlags.self, me.state.guid), Yes.triggered, 0);
    }

    /**
     * The player holds `spell`'s auras for as long as its battleground wants (an area aura the battleground keeps on
     * those in reach: 3.3.5a's Honorable Defender), their amounts the spell's base points.
     */
    package(dmangos.world) void holdAuraHere(uint spell)
    {
        import dmangos.world.spells.auras : makeAura;

        if (const info = env.worldData.spells.spell(spell))
        {
            int[3] amounts;
            foreach (i; 0 .. 3)
                amounts[i] = info.basePoints[i] + (info.casting.dieSides[i] > 0 ? 1 : 0);
            auras.add(makeAura(info, me.state.guid, me.state.level, -1, Yes.positive, amounts));
        }
    }

    /// Removes the player's aura of `spell`, if it has one.
    package(dmangos.world) void removeAuraHere(uint spell)
    {
        if (auto aura = me.state.auras.find(spell))
            auras.removeAura(aura);
    }

    /**
     * 3.3.5a: an arena's doors open: its buffs with 30 seconds or less left go, all but Invisibility's (patch 3.0.2's
     * notes: buffs with "30 seconds or less remaining will be removed once the game starts"), and its rage and runic
     * power are none (patch 3.0.8: "All rage and runic power are set to 0 when an Arena begins"); its `pet`'s
     * such buffs too.
     */
    package(dmangos.world) void arenaStartsHere(Creature pet)
    {
        import dmangos.world.core.defines : Power, runicPower;
        import dmangos.world.spells.auras : Aura;

        enum uint invisibility = 32_612, fadingToInvisibility = 66;
        bool goes(const Aura aura)
        {
            return aura.positive && !aura.passive && aura.duration > 0 && aura.duration <= 30_000
                && aura.spell.id != invisibility && aura.spell.id != fadingToInvisibility;
        }
        foreach (aura; me.state.auras.list.dup)
            if (goes(aura))
                auras.removeAura(aura);
        if (pet !is null) // (its pet's too: AzerothCore issue 22441)
            foreach (aura; pet.auras.list.dup)
                if (goes(aura))
                    pet.loseAura(aura);
        me.state.values.setPower(Power.rage, 0u);
        me.state.values.setPower(runicPower, 0u);
        me.flushPlayerChanges();
    }

    /// Bonus honor on the scoreboard: `honor` gained from no kill; whether it counted.
    package(dmangos.world) bool battlegroundBonusHonorHere(uint honor)
    {
        import dmangos.world.combat.honor : HonorType;

        if (honor == 0)
            return false;
        this.honor.addPoints(honor, HonorType.honorable);
        return true;
    }

    /// The graveyards the player's copy gives or closes (`closestGraveyard`'s `linkTeams`); outside one, world PvP's.
    package(dmangos.world) const(uint[uint]) battlegroundGraveyards()
    {
        if (auto copy = current())
            return copy.graveyardTeams;
        return worldPvp.graveyardTeams;
    }

    /// `SMSG_AREA_SPIRIT_HEALER_TIME`: when spirit guide `guide`'s next pulse is.
    private void sendSpiritHealerTime(ulong guide)
    {
        if (auto copy = current())
        {
            me.deliver(areaSpiritHealerTime(guide, cast(uint) copy.untilSpiritHeal.total!"msecs"));
        }
    }

    /**
     * Queueing at spirit guide `guide` (its gossip, `CMSG_AREA_SPIRIT_HEALER_QUEUE`): the dead wait for its
     * next pulse (`Waiting to Resurrect`, 2584).
     */
    package(dmangos.world) void queueAtSpiritGuide(ulong guide)
    {
        auto copy = current();
        if (copy is null || me.state.deathState == DeathState.alive)
            return;
        copy.awaitingResurrection[me.state.guid] = guide;
        castHere(spellWaitingToResurrect);
        sendSpiritHealerTime(guide);
    }

    /// The spirit guides' pulse came: alive again, whole.
    package(dmangos.world) void spiritHealedHere()
    {
        if (me.state.deathState == DeathState.alive)
            return;
        death.bringBack(1.0f);
        death.spawnCorpseBones();
        if (auto waiting = me.state.auras.find(spellWaitingToResurrect))
            auras.removeAura(waiting);
    }

    /// `SMSG_INIT_WORLD_STATES` for `zone`: on a battleground's map, its copy's states; elsewhere the
    /// server-wide ones (the war effort's, in the capitals; world PvP's, in the Eastern Plaguelands and Silithus; the
    /// Sun's Reach reclamation's, on Quel'Danas and in Shattrath),
    /// and in a dungeon copy those its script set (the Black Morass's shield and rifts).
    package(dmangos.world) void sendInitWorldStates(uint zone)
    {
        import dmangos.protocol.worldstate : initWorldStates;

        auto copy = current();
        if (copy is null)
        {
            auto states = context.warEffortHere.warEffortWorldStates(zone) ~ zonePvp.states(zone)
                ~ calendar.sunsReach.worldStates(zone);
            if (me.instanceId)
                states ~= dungeons.worldStatesOfCopy(me.instanceId);
            if (invasionHere.invasion.running) states ~= invasionHere.invasion.worldStates();
            return me.deliver(initWorldStates(me.state.mapId, zone, states ~ arenaSeasonStates));
        }
        import std.algorithm.sorting : sort;

        auto stateIds = copy.worldStates.keys;
        stateIds.sort();
        uint[2][] states;
        foreach (id; stateIds)
            states ~= [id, cast(uint) copy.worldStates[id]];
        me.deliver(initWorldStates(me.state.mapId, zone, states ~ arenaSeasonStates));
    }

    /**
     * 3.3.5a: the arena season under way (3191) and the one before (3901), which its PvP frame names: season 8, the
     * last of 3.3.5 (TrinityCore 3.3.5's default `Arena.ArenaSeason.ID`, the cores' estimate). None before 3.3.5a.
     */
    static if (isWotlk)
        private static immutable uint[2][] arenaSeasonStates = [[3191, 8], [3901, 7]];
    else
        private static immutable uint[2][] arenaSeasonStates = [];

    /**
     * A group queues together: every member online (here or on another
     * node), of the player's side and bracket, none a Deserter (of those here: another node's refuse at the
     * invitation), no more than a team. The queue checks their slots.
     */
    private void joinBattlegroundAsGroup(BattlegroundType type, uint desired)
    {
        import dmangos.world.data.clientdata : Team;

        auto group = groups.of(me.state.guid);
        if (group is null)
            return;
        const t = type in env.worldData.battlegroundTemplates;
        enum : uint { tooLarge = 720, offlineMember = 727, mixedFaction = 728, mixedLevels = 729, memberDeserter = 731 }
        void refuse(uint stringId)
        {
            if (const text = stringId in env.worldData.serverStrings)
                me.deliver(chatPacket(ChatType.CHAT_MSG_BG_SYSTEM_NEUTRAL, Language.LANG_UNIVERSAL, 0, *text));
        }
        if (group.members.length > t.maxPerTeam)
            return refuse(tooLarge);
        const myTeam = env.clientData.teamForRace(me.state.race);
        const myBracket = bracketOf(*t, me.state.level);
        ulong[] guids;
        ushort[] nodes;
        foreach (ref slot; group.members)
        {
            ubyte race, level;
            ushort node;
            bool deserter;
            if (auto local = players.onlinePlayer(slot.guid))
            {
                if (local.state is null)
                    return refuse(offlineMember);
                race = local.state.race;
                level = cast(ubyte) local.state.level;
                deserter = !local.battlefield.mayJoin();
                node = env.node;
            }
            else if (auto remote = players.remotePlayer(slot.guid))
            {
                race = remote.entry.race;
                level = remote.entry.level;
                node = remote.node;
            }
            else
                return refuse(offlineMember);
            if (env.clientData.teamForRace(race) != myTeam)
                return refuse(mixedFaction);
            if (bracketOf(*t, level) != myBracket || !levelAllowed(*t, level))
                return refuse(mixedLevels);
            if (deserter)
                return refuse(memberDeserter);
            guids ~= slot.guid;
            nodes ~= node;
        }
        services.call!(BattlegroundQueueHost.joinGroup)(BattlegroundGroupJoin(guids, nodes, battlegroundTeam(),
            cast(ubyte) me.state.level, type, desired), (BattlegroundJoinResult r) {
                enum ubyte alreadyQueued = 6, noSlot = 8, inRandomQueue = 14, inOtherQueue = 15;
                if (me.state is null)
                    return;
                if (r.error == alreadyQueued)
                    refuse(730);
                else if (r.error == noSlot)
                    refuse(732);
                else if (r.error == BattlegroundQueue.JoinError.arenaSeasonClosed)
                {
                    import dmangos.world.social.chatstyle : redSystemLine;

                    me.deliver(redSystemLine("Rated arenas are closed between seasons."));
                }
                else if (r.error == inRandomQueue || r.error == inOtherQueue)
                    sendGroupJoinedBattleground(-cast(int) r.error);
            });
    }

    /// Logging out: the queues left, a copy it is in keeps it a while.
    package(dmangos.world) void battlegroundLoggedOut()
    {
        services.call!(BattlegroundQueueHost.logout)(BattlegroundPlayer(me.state.guid, env.node));
        if (auto copy = current())
            copy.loggedOut(me.state.guid);
    }

package(dmangos.world):
    /// The player talks to a battlemaster: the list of copies of its battleground.
    @Handles(Opcode.CMSG_BATTLEMASTER_HELLO, WorldState.inWorld)
    void handleBattlemasterHello(const ClientGuid request)
    {
        auto creature = npcs.interactable(request.guid, NpcFlag.battlemaster);
        if (creature is null)
            return;
        const type = battlemasterType(creature);
        if (type == BattlegroundType.none || !canTalkToBattlemaster(type, tell: true))
            return;
        sendList(request.guid, type);
    }

    static if (isWotlk)
    {
        /// 3.3.5a's battlefield manager: Wintergrasp's queue (`dmangos.world.events.wintergrasp`), asked for.
        @Handles(Opcode.CMSG_BATTLEFIELD_MGR_QUEUE_REQUEST, WorldState.inWorld)
        void handleBattlefieldMgrQueueRequest(const ClientBattlefieldMgrBattle request)
        {
            if (request.battle == wintergraspBattle)
                worldPvp.queueForWintergrasp(character);
        }

        /// ditto, the invitation to it answered.
        @Handles(Opcode.CMSG_BATTLEFIELD_MGR_QUEUE_INVITE_RESPONSE, WorldState.inWorld)
        void handleBattlefieldMgrQueueInviteResponse(const ClientBattlefieldMgrAnswer answer)
        {
            if (answer.battle == wintergraspBattle && answer.accepted)
                worldPvp.queueForWintergrasp(character);
        }

        /// ditto, the invitation into the battle answered.
        @Handles(Opcode.CMSG_BATTLEFIELD_MGR_ENTRY_INVITE_RESPONSE, WorldState.inWorld)
        void handleBattlefieldMgrEntryInviteResponse(const ClientBattlefieldMgrAnswer answer)
        {
            if (answer.battle == wintergraspBattle)
                worldPvp.answerWintergraspEntry(character, answer.accepted != 0);
        }

        /// ditto: the way out the map's button asks for, dead or alive.
        @Handles(Opcode.CMSG_HEARTH_AND_RESURRECT, WorldState.inWorld)
        void handleHearthAndResurrect()
        {
            import dmangos.world.core.defines : UnitFlags;
            import dmangos.world.events.wintergrasp : zoneWintergrasp;

            if (me.state.zone == zoneWintergrasp && !(me.state.values.unitFlags & UnitFlags.taxiFlight))
                worldPvp.leaveWintergrasp(character);
        }

        /// ditto, out of the queue (or the battle).
        @Handles(Opcode.CMSG_BATTLEFIELD_MGR_EXIT_REQUEST, WorldState.inWorld)
        void handleBattlefieldMgrExitRequest(const ClientBattlefieldMgrBattle request)
        {
            if (request.battle == wintergraspBattle)
                worldPvp.leaveWintergrasp(character);
        }
    }

    /// The list of copies requested by the client.
    @Handles(Opcode.CMSG_BATTLEFIELD_LIST, WorldState.inWorld)
    void handleBattlefieldList(const ClientBattlefieldList request)
    {
        const type = battlegroundOfWireId(request.mapId);
        if (type == BattlegroundType.none)
            return;
        static if (isWotlk)
            sendList(0, type, request.fromPvpPanel != 0);
        else
            sendList(me.state.guid, type);
    }

    /// Queueing at a battlemaster or from Wrath's PvP panel, alone or as a group.
    @Handles(Opcode.CMSG_BATTLEMASTER_JOIN, WorldState.inWorld)
    void handleBattlemasterJoin(const ClientBattlemasterJoin request)
    {
        const guid = request.battlemaster, mapId = request.mapId, desired = request.instance;
        const asGroup = request.asGroup != 0;
        const type = battlegroundOfWireId(mapId);
        const t = type in env.worldData.battlegroundTemplates;
        if (type == BattlegroundType.none || isArena(type) || t is null || env.settings.hardcore)
            return;
        const fromPvpPanel = isWotlk && (guid == 0 || guid == me.state.guid);
        if ((fromPvpPanel || type == BattlegroundType.randomBattleground) && !levelAllowed(*t, me.state.level))
            return;
        if (battleground_.instance && battlegroundOfMap(me.state.mapId) != BattlegroundType.none)
            return; // already in a battleground
        if (!fromPvpPanel && npcs.interactable(guid, NpcFlag.battlemaster) is null)
            return;
        if (asGroup)
            return joinBattlegroundAsGroup(type, desired);
        if (!mayJoin())
            return sendGroupJoinedBattleground(joinedDeserter);
        services.call!(BattlegroundQueueHost.join)(BattlegroundJoin(me.state.guid, env.node,
            battlegroundTeam(), cast(ubyte) me.state.level, type, desired));
    }

    /**
     * 2.4.3: queueing at an arena battlemaster for a 2v2, 3v3 or 5v5 match (`arenaSlot` 0, 1, 2): a skirmish alone or
     * as a group, or (`rated`) as the group's arena team of that size (CMaNGOS-tbc `HandleBattlemasterJoinArena`).
     */
    @Handles(Opcode.CMSG_BATTLEMASTER_JOIN_ARENA, WorldState.inWorld)
    void handleBattlemasterJoinArena(const ClientBattlemasterJoinArena request)
    {
        import dmangos.world.social.arenateam : arenaTypes;

        if (request.arenaSlot >= arenaTypes.length)
            return;
        const type = BattlegroundType.allArenas;
        const t = type in env.worldData.battlegroundTemplates;
        if (t is null || !levelAllowed(*t, me.state.level))
            return;
        if (battleground_.instance && battlegroundOfMap(me.state.mapId) != BattlegroundType.none)
            return; // already in a battleground or an arena
        if (npcs.interactable(request.battlemaster, NpcFlag.battlemaster) is null)
            return;
        const arenaType = arenaTypes[request.arenaSlot];
        if (request.asGroup)
            return joinArenaAsGroup(arenaType, request.arenaSlot, request.rated != 0);
        if (request.rated)
            return; // (the client never asks so)
        if (!mayJoin())
            return sendGroupJoinedBattleground(joinedDeserter);
        services.call!(BattlegroundQueueHost.joinArena)(BattlegroundArenaJoin([me.state.guid], [env.node],
            battlegroundTeam(), cast(ubyte) me.state.level, arenaType, false, 0, 0, false),
            delegate(BattlegroundJoinResult unused) {});
    }

    /**
     * 2.4.3, for testing (`.arena join`): the player alone queues for an arena of `arenaType`, without a battlemaster:
     * a skirmish, or (`rated`) as its team of that size, matched by the team's rating. False: no such team.
     */
    package(dmangos.world) bool gmJoinArena(ubyte arenaType, bool rated)
    {
        import dmangos.world.social.arenateam : slotOf;

        auto team = rated && arenaTeams !is null ? arenaTeams.teamOf(slotOf(arenaType)) : null;
        if (rated && team is null)
            return false;
        services.call!(BattlegroundQueueHost.joinArena)(BattlegroundArenaJoin([me.state.guid], [env.node],
            battlegroundTeam(), cast(ubyte) me.state.level, arenaType, rated, rated ? team.id : 0,
            rated ? team.rating : 0, false), delegate(BattlegroundJoinResult unused) {});
        return true;
    }

    /// Teamless arena: member `guid`'s own team of size slot `slot`, founded now if it is here and has none.
    private ArenaTeam memberTeam(ulong guid, uint slot)
    {
        if (auto local = players.onlinePlayer(guid))
            if (local.arenaTeams !is null)
                local.arenaTeams.foundOwnTeams();
        return arenaTeams is null ? null : arenaTeams.teamOf(cast(uint) guid, slot);
    }

    /**
     * 2.4.3: the group joins an arena queue, led by the player: no more than the size (rated: exactly it, every member
     * in the player's team of that size, which is matched by its rating, or by its members' average when that is more
     * than 150 below), every member online, none a Deserter.
     */
    private void joinArenaAsGroup(ubyte arenaType, uint slot, bool rated)
    {
        enum : uint { tooLarge = 721, notInTeam = 722, offlineMember = 727, memberDeserter = 731 }
        void refuse(uint stringId)
        {
            if (const text = stringId in env.worldData.serverStrings)
                me.deliver(chatPacket(ChatType.CHAT_MSG_BG_SYSTEM_NEUTRAL, Language.LANG_UNIVERSAL, 0, *text));
        }

        auto group = groups.of(me.state.guid);
        if (group is null || group.leader != me.state.guid)
            return;
        if (group.members.length > arenaType || (rated && group.members.length != arenaType))
            return refuse(tooLarge);
        const teamless = rated && env.settings.classicChanges.teamlessArena; // (each member as its own team)
        if (teamless && arenaTeams !is null)
            arenaTeams.foundOwnTeams();
        auto team = rated && arenaTeams !is null ? arenaTeams.teamOf(slot) : null;
        if (rated && team is null)
            return me.deliver(arenaNoTeam(arenaType));
        ulong[] guids;
        ushort[] nodes;
        ulong personal;
        foreach (ref member; group.members)
        {
            ushort node;
            if (auto local = players.onlinePlayer(member.guid))
            {
                if (local.state is null)
                    return refuse(offlineMember);
                if (!local.battlefield.mayJoin())
                    return refuse(memberDeserter);
                node = env.node;
            }
            else if (auto remote = players.remotePlayer(member.guid))
                node = remote.node;
            else
                return refuse(offlineMember);
            if (rated)
            {
                auto own = teamless ? memberTeam(member.guid, slot) : team;
                auto m = own is null ? null : own.member(cast(uint) member.guid);
                if (m is null)
                    return refuse(notInTeam);
                personal += m.personalRating;
            }
            guids ~= member.guid;
            nodes ~= node;
        }
        uint rating;
        if (rated)
        {
            const average = cast(uint)(personal / guids.length);
            rating = teamless || average + 150 < team.rating ? average : team.rating;
        }
        services.call!(BattlegroundQueueHost.joinArena)(BattlegroundArenaJoin(guids, nodes, battlegroundTeam(),
            cast(ubyte) me.state.level, arenaType, rated, rated ? team.id : 0, rating, true),
            (BattlegroundJoinResult r) {
                enum ubyte alreadyQueued = 6, noSlot = 8;
                if (me.state is null)
                    return;
                if (r.error == alreadyQueued)
                    refuse(730);
                else if (r.error == noSlot)
                    refuse(732);
            });
    }

    /// Accepting an invitation (`action` 1), or leaving a queue.
    @Handles(Opcode.CMSG_BATTLEFIELD_PORT, WorldState.inWorld)
    void handleBattlefieldPort(const ClientBattlefieldPort request)
    {
        const type = battlegroundOfWireId(request.mapId);
        if (type == BattlegroundType.none || request.action > 1)
            return;
        bool enter = request.action == 1;
        if (enter && !mayJoin())
        {
            sendGroupJoinedBattleground(joinedDeserter);
            enter = false;
        }
        const asked = me.state.guid;
        static if (isTbc)
            const arenaType = request.arenaType;
        else
            const arenaType = ubyte(0);
        services.call!(BattlegroundQueueHost.port)(BattlegroundPort(me.state.guid, env.node, type, enter, arenaType),
            (BattlegroundEntry e) {
                if (me.state is null || me.state.guid != asked || character.state_ != WorldState.inWorld || !e.enter)
                    return;
                enterBattleground(e);
            });
    }

    /// Every queue slot's state again.
    @Handles(Opcode.CMSG_BATTLEFIELD_STATUS, WorldState.inWorld)
    void handleBattlefieldStatus()
    {
        refreshBattlegroundQueue();
    }

package(dmangos.world):
    /// Rebind the queue's delivery route after the gateway reloads this character.
    void refreshBattlegroundQueue()
    {
        services.call!(BattlegroundQueueHost.status)(BattlegroundPlayer(me.state.guid, env.node));
    }

package(dmangos.world):
    /// Leaving the battleground: not in combat, unless the battle is over.
    @Handles(Opcode.CMSG_LEAVE_BATTLEFIELD, WorldState.inWorld)
    void handleLeaveBattlefield(const ClientLeaveBattlefield request)
    {
        // (2.4.3's names the battleground's type in a guid-sized word's bits 16 to 47; only the current one is left)
        static if (isTbc)
            const mapId = me.state.mapId;
        else
            const mapId = request.mapId.get(me.state.mapId);
        if (mapId != me.state.mapId || battlegroundOfMap(mapId) == BattlegroundType.none)
            return;
        auto copy = current();
        if (me.state.inCombat && (copy is null || copy.status != BattlegroundStatus.waitLeave))
            return;
        leave(Yes.teleport);
    }

    /// The time to a spirit guide's next pulse.
    @Handles(Opcode.CMSG_AREA_SPIRIT_HEALER_QUERY, WorldState.inWorld)
    void handleAreaSpiritHealerQuery(const ClientGuid request)
    {
        if (npcs.interactable(request.guid, NpcFlag.spiritGuide) !is null)
            sendSpiritHealerTime(request.guid);
    }

    /// A ghost queues at a spirit guide.
    @Handles(Opcode.CMSG_AREA_SPIRIT_HEALER_QUEUE, WorldState.inWorld)
    void handleAreaSpiritHealerQueue(const ClientGuid request)
    {
        if (npcs.interactable(request.guid, NpcFlag.spiritGuide) !is null)
            queueAtSpiritGuide(request.guid);
    }

    /// The scoreboard.
    /// 2.4.3: the player reports another as idle (CMaNGOS-tbc `HandleReportPvPAFK`).
    @Handles(Opcode.CMSG_REPORT_PVP_AFK, WorldState.inWorld)
    void handleReportPvpAfk(const ClientGuid request)
    {
        static if (isTbc)
            if (auto copy = current())
                copy.reportAfk(me.state.guid, request.guid);
    }

    @Handles(Opcode.MSG_PVP_LOG_DATA, WorldState.inWorld)
    void handlePvPLogData()
    {
        if (auto copy = current())
            me.deliver(copy.scoreboard());
    }

    /// The positions of players to show on the map (Warsong Gulch's flag carriers), from the battleground's rules.
    @Handles(Opcode.MSG_BATTLEGROUND_PLAYER_POSITIONS, WorldState.inWorld)
    void handleBattlegroundPlayerPositions()
    {
        if (auto copy = current())
            me.deliver(battlegroundPlayerPositions(copy.rules.playerPositions(copy, sideOf(battleground_.team))));
    }
}
