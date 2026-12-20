/**
 * A character in the world (docs/DESIGN.md, "Where the player's gameplay lives", step 3): the
 * player's simulation, apart from the connection its client talks through.
 *
 * A `Character` exists from login (or arriving from another node) until logout (or leaving for
 * another node). It holds the `PlayerState` (`state`) and the parts that do what the player does in the
 * world, each a class of its own with its state (`movement`, `spells`, `quests`, `grouping`, `mailbox`,
 * ...; a part names its character's roles `me`, `dmangos.world.character.roles`).
 * Its `connection` (`dmangos.world.session.WorldSession`) holds the socket, the encryption, the
 * account and the protocol state, authenticates, serves the character screen, and hands the packets
 * of a player in the world to its character (`handlePacket`).
 *
 * The gameplay code reaches what belongs to the connection (the account, the protocol state, the
 * client's address, sending a packet) through properties of the same names that forward to it.
 */
module dmangos.world.character;

import std.typecons : Flag, No, Yes;

import dmangos.world.spells.ids;

import dmangos.world.combat.honor : Honor;
import dmangos.world.character.transmog : collect, collectLooted;
import dmangos.world.combat.pvp : PvP;
import dmangos.world.instances.battleground : Battlefield;
import dmangos.world.events.worldpvp : ZonePvp;
import dmangos.world.character.enchanting : Enchanting;
import dmangos.world.character.itemuse : ItemUse;
import dmangos.world.character.professions : Professions;
import core.time : Duration, MonoTime, msecs, seconds;
import std.algorithm.searching : canFind;

import dmangos.auth.accounts : AccountLevel;
import dmangos.bytes;
import dmangos.timer : IntervalTimer;
import dmangos.log;
import dmangos.net.dispatch : DispatchResult, PacketDispatch, partsIf;
import dmangos.world.social.channelhandlers : Channels;
import dmangos.world.session.charscreen : CharacterLogin;
import dmangos.world.session.cinematic : CinematicHandlers;
import dmangos.world.gm.commands : Commands;
import dmangos.world.gm.actions : GmActions;
import dmangos.world.gm.access : GmAccess, readGmAccess;
import dmangos.world.gm.targets : GmTargets;
import dmangos.world.combat.combathandlers : Melee;
import dmangos.world.character.death : Death;
import dmangos.world.gm.gmsession : GmSession;
import dmangos.world.session.movementhandlers : PlayerMovement;
import dmangos.world.session.settinghandlers : ClientSettings;
import dmangos.world.session.queryhandlers : Queries;
import dmangos.world.social.tickethandlers : Tickets;
import dmangos.world.social.chathandlers : Chat;
import dmangos.world.character.loothandlers : killValueAt, Looting, lootedOutNow, prepareBodyLootFor, rewardCreatureExperience,
    rewardCreatureKillFor, setLootRightsFor;
import dmangos.world.spells.spellhandlers : Spells;
import dmangos.world.spells.aurahandlers : PlayerAuras;
import dmangos.world.spells.classspells : ClassRules;
import dmangos.world.spells.physicalclasses : PhysicalClasses;
import dmangos.world.spells.procs : Procs;
import dmangos.world.spells.effecthandlers : SpellEffects;
import dmangos.world.social.tradehandlers : Trading;
import dmangos.world.combat.duelhandlers : Dueling;
import dmangos.world.character.questhandlers : QuestLog;
import dmangos.world.character.talenthandlers : Talents;
import dmangos.world.social.mailhandlers : Mailbox;
import dmangos.world.character.reputationhandlers : Reputations;
import dmangos.world.objects.gameobjecthandlers : ObjectUse;
import dmangos.world.social.auctionhandlers : Auctioneer;
import dmangos.world.character.taxihandlers : Taxi;
import dmangos.world.spells.crowdcontrol : CrowdControl;
import dmangos.world.character.mounting : Mounting;
import dmangos.world.creatures.guardians : Guardians;
import dmangos.world.objects.rituals : Rituals;
import dmangos.world.character.homebind : Homebind;
import dmangos.world.combat.unit : Blow, UnitRef;
import dmangos.world.spells.auras : Aura, makeAura;
import dmangos.world.spells : SpellInfo;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.character.loot : Looter;
import dmangos.world.combat : Fighter, MeleeDamage;
import dmangos.world.combat.relations : Relating;
import dmangos.world.session.scripthost : ScriptHooks;
import dmangos.world.social : FriendInfo, Contacts;
import dmangos.world.social.guildhandlers : Guilding;
import dmangos.world.creatures.pethandlers : Pets;
import dmangos.world.creatures.petauras : PetAuras;
import dmangos.scripting.api : MenuOption, QuestProgress;
import dmangos.world.social.grouphandlers : Grouping;
import dmangos.world.character.exploration : Explorer;
import dmangos.world.character.environment : Surroundings;
import dmangos.world.character.moveorders : MoveOrders, ridingSkill, ridingSkillFloor;
import dmangos.world.session.inworld : InWorldHandlers;
import dmangos.world.character.itemhandlers : Bags;
import dmangos.world.creatures.npchandlers : NpcServices;
import dmangos.world.character.teleport : Teleport, Travel;
import dmangos.world.core.context : WorldContext;
import dmangos.world.data.database : WorldAccount;
import dmangos.world.objects : UpdateData, UpdatePacket;
import dmangos.world.core.map : Inhabitant, Map;
import dmangos.world.objects.movement : Position;
import dmangos.world.core.online : OnlinePlayer, PartyPet;
import dmangos.world.character.player : DeathState, PlayerState, PlayerFlags, Viewer;
import dmangos.protocol.chat : chatPacket;
import dmangos.world.objects : HighGuid, highGuidOf, isCreatureGuid;
import dmangos.world.social.chatstyle : ChatColor, systemChatText;
import dmangos.protocol.opcodes;
import dmangos.world.session.packets;

import dmangos.world.session : Handles, WorldSession, WorldState;
import dmangos.auth.database : LoginDatabase;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.unit : crossedInebriationThreshold;
import dmangos.cluster.protocol : SimulationOwner;
import dmangos.cluster.services : ServiceHost;
import dmangos.protocol.packet : Packet;
import dmangos.protocol.worldstate : notification;
import dmangos.scripting.registry : ScriptRuntime;
import dmangos.world.character.achievements : AchievementHolder, Achievements, CountedOn, CriteriaType, lootFished;
import dmangos.world.character.durability : Durability;
import dmangos.world.character.corpse : Corpse;
import dmangos.world.character.inventory : Inventory, InventoryResult;
import dmangos.world.character.records : SavedRecords;
import dmangos.world.character.roles : handPeers, hasPeers, PlayerSelf;
import dmangos.world.character.spellbook : Spellbook;
import dmangos.world.cluster.hooks : ClusterHooks;
import dmangos.world.combat.unit : UnitKind;
import dmangos.world.core.context : RemotePlayer;
import dmangos.world.core.idsource : IdSource;
import dmangos.world.core.map : MapDirectory, deliverBuilt;
import dmangos.world.core.scriptworld : ScriptWorld;
import dmangos.world.core.worldenvironment : WorldEnvironment;
import dmangos.world.creatures.deaths : DeadCreatures;
import dmangos.world.data.database : InstanceChestRecord, InstanceCorpseRecord, LootAwardKey, PetRecord, PickpocketRecord;
import std.sumtype : match, SumType;

/// A flush that saves the inventory and money on their own (`saveInventory`): only if something changed.
struct PlainSave
{
    Flag!"moneyChanged" moneyChanged; /// the money changed (saved even with no item changed)
}

/// A flush whose changes were saved already, with what caused them (a battleground's reward).
struct AlreadySaved
{
}

/**
 * How `Character.flushInventory` saves what it sends: on their own, already saved, or in one transaction with what
 * they came from (an instance chest's award, a corpse's, a pickpocketed creature's, a loot roll's award), so a
 * crash cannot keep the one without the other.
 */
alias InventorySave = SumType!(PlainSave, AlreadySaved, InstanceChestRecord, InstanceCorpseRecord, PickpocketRecord,
    LootAwardKey, PetRecord);
import dmangos.world.events.gameevents : EventCalendar;
import dmangos.world.events.scourge : InvasionFollower;
import dmangos.world.events.worldpvp : WorldPvpFollower;
import dmangos.world.gm.spawnediting : SpawnEditor;
import dmangos.world.gm.state : GmState;
import dmangos.world.gm.ticketdesk : TicketDesk;
import dmangos.world.instances.battleground : Battlegrounds;
import dmangos.world.instances.dungeons : Dungeons;
import dmangos.world.social.guild : Guild;
import dmangos.world.instances.participant : BattlegroundParticipant;
import dmangos.world.objects.ships : Ships;
import dmangos.world.social.arenahandlers : ArenaTeaming;
import dmangos.world.social.arenarosters : ArenaRosters;
import dmangos.world.social.group : Groups;
import dmangos.world.social.grouprelay : GroupRelay;
import dmangos.world.social.guildbank : GuildBanking;
import dmangos.world.spells.remotespells : RemoteSpells;

/**
 * The players this node simulates, found by guid or name: the role a part takes when it looks up another player (a
 * duel's opponent, a trade's partner) instead of the whole world context. `WorldContext` implements it.
 */
interface PlayerDirectory
{
    /// The player this node simulates with this guid, or null.
    Character onlinePlayer(ulong guid);

    /// The player this node simulates with this name (any case), or null.
    Character onlinePlayer(string name);

    /// The players this node simulates.
    Character[] onlinePlayers();

    /// The player `guid` was heard from through node `node` (where it is now, as far as this node knows).
    void heardFrom(ulong guid, ushort node);

    /// Where another node says a player it simulates is (by guid, or by name), or null.
    const(RemotePlayer)* remotePlayer(ulong guid);
    /// ditto
    const(RemotePlayer)* remotePlayer(string name);
}

/// See the module documentation.
final class Character : OnlinePlayer, PlayerSelf, Looter, BattlegroundParticipant, AchievementHolder
{
    import dmangos.world.combat.unit : BlowKind;
    /// The connection its client talks through (here, or relaying to its home node).
    WorldSession connection;

    mixin PacketDispatch!(Handles, // the parts with packet routes (each must have one: `PacketDispatch`)
        "taxi", "mailbox", "auctioneer", "reputations", "talents", "trading", "dueling", "channels", "contacts",
        "guildBank", "enchanting", "professions", "homebind", "pvp", "rituals", "grouping", "explorer", "moveOrders",
        "death", "looting", "movement", "settings", "queries", "tickets", "chat", "bags", "honor", "spells", "pets",
        "auras", "quests", "npcs", "melee", "travel", "objects", "guild", "arenaTeams", "battlefield",
        partsIf!(isWotlk, "calendarBook"));

    Taxi taxi; /// flight masters and the flight under way (`dmangos.world.character.taxihandlers`)
    Surroundings surroundings; /// the player in its surroundings: water, lava and slime, falls, the breath and fatigue bars
    MoveOrders moveOrders; /// the server's movement orders: speeds, roots, knockbacks and the client's acknowledgements
    Procs procs; /// what the player's auras proc on: a swing, a spell, a hit taken
    ItemUse itemUse; /// using items: their spells and cooldowns
    Durability durability; /// wear: by blows, death and spells
    Explorer explorer; /// zones and areas: exploration XP, the zone's weather, PvP and channels as the player moves
    Grouping grouping; /// the group packets: invites, leaders, loot methods, raids, ready checks
    Rituals rituals; /// summoning rituals: the portal, its clickers and the summoned (`dmangos.world.objects.rituals`)
    PvP pvp; /// the PvP flag (`dmangos.world.combat.pvp`)
    Mounting mounting; /// mounts (`dmangos.world.character.mounting`)
    CrowdControl crowdControl; /// fear, charm and mind control (`dmangos.world.spells.crowdcontrol`)
    Guardians guardians; /// guardians and companions summoned (`dmangos.world.creatures.guardians`)
    Homebind homebind; /// the inn the hearthstone returns to (`dmangos.world.character.homebind`)
    /// 3.3.5a's achievements earned and their criteria (`dmangos.world.character.achievements`)
    Achievements achievements;
    Professions professions; /// professions' skills and recipes (`dmangos.world.character.professions`)
    Enchanting enchanting; /// enchantments put on items (`dmangos.world.character.enchanting`)
    Contacts contacts; /// friends and ignored players (`dmangos.world.social`)

    /// `OnlinePlayer.ignores`: whether this player ignores `guid` (`contacts`).
    bool ignores(ulong guid) const
    {
        return contacts.ignores(guid);
    }
    Channels channels; /// chat channels joined, left and spoken in (`dmangos.world.social.channelhandlers`)
    Dueling dueling; /// a duel asked, under way and ended (`dmangos.world.combat.duelhandlers`)
    Trading trading; /// trading with another player (`dmangos.world.social.tradehandlers`)
    Talents talents; /// talents learned and reset (`dmangos.world.character.talenthandlers`)
    Reputations reputations; /// factions: standing, at war, inactive, watched (`dmangos.world.character.reputationhandlers`)
    Auctioneer auctioneer; /// the auction house: listing, bidding and buying out (`dmangos.world.social.auctionhandlers`)
    Mailbox mailbox; /// the mailbox: letters sent, read and taken (`dmangos.world.social.mailhandlers`)
    Death death; /// dying, the spirit, the corpse and coming back (`dmangos.world.character.death`)
    Battlefield battlefield; /// battlemasters, queues, the battleground it is in and its scoreboard (`dmangos.world.instances.battleground`)
    ZonePvp zonePvp; /// outdoor PvP objectives: Silithyst, the towers and their world states (`dmangos.world.events.worldpvp`)
    Guilding guild; /// the guild: invites, ranks, the roster, the charter and the tabard (`dmangos.world.social.guildhandlers`)
    GuildBanking guildBank; /// 2.4.3's guild bank (`dmangos.world.social.guildbank`)
    ArenaTeaming arenaTeams; /// 2.4.3's arena teams (`dmangos.world.social.arenahandlers`)
    ObjectUse objects; /// using game objects: chests, doors, chairs, meeting stones, locks and their loot (`dmangos.world.objects.gameobjecthandlers`)
    Travel travel; /// teleports near and far, the far teleport's arrival, ships and the loading screen (`dmangos.world.character.teleport`)
    Melee melee; /// melee from the player's side: auto-attack, the swing timers, its blows and their outcome (`dmangos.world.combat.combathandlers`)
    SpellEffects effects; /// spell effects beyond damage, healing and auras: threat, charges, leaps, drains, traps, getting unstuck (`dmangos.world.spells.effecthandlers`)
    NpcServices npcs; /// NPC services: gossip, trainers, vendors, bankers, innkeepers and their conditions (`dmangos.world.creatures.npchandlers`)
    QuestLog quests; /// quests: the log, givers' dialogs, objectives and their credit, rewards, sharing (`dmangos.world.character.questhandlers`)
    PlayerAuras auras; /// auras on the player: added, ticked, removed, saved, area auras, heartbeats, spell modifiers (`dmangos.world.spells.aurahandlers`)
    ClassRules classRules; /// class rules of spells: procs, dummy effects, talents' effects, reactive states, seals, script hooks (`dmangos.world.spells.classspells`)
    ScriptHooks scriptHooks; /// the player's side of scripts: spell, aura, item, event and area trigger scripts and what they may do (`dmangos.world.session.scripthost`)
    Pets pets; /// the player's pets, charmed creatures, totems and stable (`dmangos.world.creatures.pethandlers`)
    PetAuras petAuras; /// the rules of pets' auras: their modifiers, passives, area effects and sacrifices (`dmangos.world.creatures.petauras`)
    Spells spells; /// the player's casting: casts, channels, ground areas, cooldowns, the effects' stage and the cast's recovery (`dmangos.world.spells.spellhandlers`)
    PhysicalClasses physicalClasses; /// the physical classes' rules: warriors' stances, hunters' stings, traps and heals (`dmangos.world.spells.physicalclasses`)
    Honor honor; /// honor: kills, points, ranks and their days (`dmangos.world.combat.honor`)
    Bags bags; /// the player's bags: moving, splitting, destroying and wrapping items, the bank, buying, selling and repairs (`dmangos.world.character.itemhandlers`)
    Commands commands; /// GM chat commands: matching, checking and running them, their help (`dmangos.world.gm.commands`)
    Spellbook spellbook; /// spells learned and forgotten, by trainers, talents, effects, scripts and GM commands alike
    GmActions gmActions; /// what GM commands do to the player who typed them or names: levels, skills, items, spells, saves, world texts (`dmangos.world.gm.actions`)
    GmTargets asGmTarget; /// the player as a GM command's target: kicked, banned, summoned, revived, renamed (`dmangos.world.gm.targets`)
    Chat chat; /// chat: messages, emotes, whispers, being away, the who list (`dmangos.world.social.chathandlers`)
    static if (isWotlk)
        imported!"dmangos.world.social.calendarhandlers".CalendarBook calendarBook; /// 3.3.5a's calendar (`dmangos.world.social.calendarhandlers`)
    Tickets tickets; /// GM tickets and bug reports (`dmangos.world.social.tickethandlers`)
    Queries queries; /// queries: creatures, objects, items, pages, the time, played time, inspecting (`dmangos.world.session.queryhandlers`)
    ClientSettings settings; /// the client's settings: account data, tutorials, action buttons and bars, cloak and helm (`dmangos.world.session.settinghandlers`)
    PlayerMovement movement; /// movement: the client's packets checked and relayed, the mover, elevators (`dmangos.world.session.movementhandlers`)
    GmSession gmSession; /// a GM's session: its toggles, kept across a handoff and a crash (`dmangos.world.gm.gmsession`)
    Looting looting; /// loot windows, rolls, kill rewards and items stored from loot (`dmangos.world.character.loothandlers`)

    // `Looter`: what loot asks of the player, done by its looting part.
    uint storeLoot(uint item, uint count, int randomPropertyId, Flag!"sendError" sendError)
    {
        const result = looting.storeLoot(item, count, randomPropertyId, sendError);
        if (result == 0)
            collectLooted(this, item);
        static if (isWotlk) // achievements: an item looted, by the stack
            if (result == 0)
            {
                state.countAchievement(CriteriaType.lootItem, item, count);
                if (spells.fishing.bobberLooted)
                    state.countAchievement(CriteriaType.lootFrom, lootFished, count);
            }
        return result;
    }

    /// ditto
    void receiveMoney(uint copper)
    {
        looting.receiveMoney(copper);
        static if (isWotlk)
            state.countAchievement(CriteriaType.lootMoney, 0, copper);
    }

    /// ditto
    void rolled(uint item, bool need, uint number)
    {
        static if (isWotlk)
            if (const proto = item in env.worldData.items)
            {
                CountedOn on;
                on.value = proto.details.itemLevel;
                state.countAchievement(need ? CriteriaType.rollNeed : CriteriaType.rollGreed, number, 1, on);
            }
    }

    /// ditto
    void lootTradeable(uint entry, const(ulong)[] eligible)
    {
        looting.lootTradeable(entry, eligible);
    }

    /// ditto
    bool canUseItem(uint item)
    {
        return looting.canUseItem(item);
    }

    /// ditto
    bool passesOnLoot()
    {
        return looting.passOnLoot;
    }

    /// ditto
    bool mayHoldMore(uint item)
    {
        return looting.lootItemFits(item, 1, sendError: false) != InventoryResult.cantCarryMoreOfThis;
    }

    /// ditto
    bool mayNeedItem(uint item)
    {
        return looting.mayNeedItem(item);
    }

    /// ditto
    bool mayDisenchant(uint item)
    {
        return looting.mayDisenchant(item);
    }

    /// ditto
    void receiveDisenchanted(uint item)
    {
        looting.receiveDisenchanted(item);
    }

    /// ditto
    void lootWindow(ulong target, bool open)
    {
        looting.lootWindow(target, open);
    }

    package(dmangos.world)
    {
        WorldContext context;
        /// What the player runs on (docs/ARCHITECTURE.md, "Dependencies"): its handlers read the data, settings,
        /// time and database through it, not through the whole `context`.
        WorldEnvironment env;
        PlayerDirectory players; /// the players, here and on other nodes (the world context's role)
        MapDirectory maps; /// the maps of this node (the world context's role)
        IdSource ids; /// where its new ids come from (the world context's role)
        EventCalendar calendar; /// the game events, for `.event` (the context's)
        SpawnEditor spawnEditor; /// the spawn editor, for `.npc` (the context's)
        LoginDatabase logins; /// the login database, for `.ban` (the context's)
        ScriptWorld scripting; /// the scripts' side of the world (ditto)
        ClusterHooks cluster; /// how it reaches other nodes (null hooks alone)
        TicketDesk ticketDesk; /// what the GM ticket system keeps
        Groups groups; /// the world context's, given at construction
        RemoteSpells remoteSpells; /// the world context's, given at construction
        Dungeons dungeons; /// the world context's, given at construction
        ServiceHost services; /// the world context's, given at construction
        Ships fleet; /// the world context's, given at construction
        Battlegrounds battlegrounds; /// the world context's, given at construction
        DeadCreatures deadCreatures; /// the world context's, given at construction
        GroupRelay groupRelay; /// the world context's, given at construction
        ScriptRuntime scripts; /// the world context's, given at construction
        WorldPvpFollower worldPvp; /// the world context's, given at construction
        InvasionFollower invasionHere; /// the world context's, given at construction
        MonoTime migratedAt;     // when the player last moved between nodes
        PlayerState playerState_;     // its state (`state`), while in the world
        MonoTime enteredWorld;

        GmState gmState; // what its commands keep between one and the next

        // The update tick: the 20-second logout, regeneration, rest, saving.
        bool loggingOut;
        MonoTime logoutRequestedAt;
        IntervalTimer regenTimer = IntervalTimer(2.seconds);  // a full regeneration tick
        IntervalTimer restTimer = IntervalTimer(1.seconds);
        IntervalTimer saveTimer;
        IntervalTimer progressSaveTimer; // the progress alone, between full saves (`playerProgressSaveInterval`)

    }

    ///
    this(WorldSession connection, WorldContext context)
    in (connection !is null && context !is null)
    {
        this.connection = connection;
        this.context = context;
        this.env = context;
        this.players = context;
        this.maps = context;
        this.ids = context;
        this.scripting = context;
        this.cluster = context.cluster;
        this.ticketDesk = context.tickets;
        this.groups = context.groups;
        this.calendar = context.calendar;
        this.spawnEditor = context.spawnEditor;
        this.logins = context.accounts;
        this.remoteSpells = context.remoteSpells;
        this.dungeons = context.dungeons;
        this.services = context.services;
        this.fleet = context.fleet;
        this.battlegrounds = context.battlegrounds;
        this.deadCreatures = context.deadCreatures;
        this.groupRelay = context.groupRelay;
        this.scripts = context.scripts;
        this.worldPvp = context.worldPvp;
        this.invasionHere = context.invasionHere;
        taxi = new Taxi(this, context, &context.npcFor);
        taxi.landed = (uint node) { quests.flightEnded(node); };
        rituals = new Rituals(this, env, fleet, groupRelay, groups, ids, players);
        pvp = new PvP(this, context, groups);
        mounting = new Mounting(this, context);
        crowdControl = new CrowdControl(this, context, inhabitant: this);
        guardians = new Guardians(this, context,
            (map, entry, at, type, durationMs, summoner) => context.summonCreature(map, entry, at, type, durationMs, summoner),
            &context.creatureFactory.setLevel);
        homebind = new Homebind(this, context, groups, dungeons);
        professions = new Professions(this, context);
        enchanting = new Enchanting(this, context);
        contacts = new Contacts(this, cluster, env, ids, players);
        channels = new Channels(this, (op, channel, arg) => context.channelCommand(this, op, channel, arg),
            () => env.settings.gmClientChannel);
        dueling = new Dueling(this, context, context);
        trading = new Trading(this, context, context, &ids.nextItemGuid, &leaveAfterUncertainSettlement);
        talents = new Talents(this, context);
        reputations = new Reputations(this, context);
        achievements = new Achievements(env, this);
        auctioneer = new Auctioneer(this, context, context.postOffice, context, &ids.nextMailId, &leaveAfterUncertainSettlement);
        mailbox = new Mailbox(this, context, context.postOffice, &ids.nextMailId, &leaveAfterUncertainSettlement);
        surroundings = new Surroundings(this, context, context, fleet, groups);
        moveOrders = new MoveOrders(this, () => env.settings.classicChanges.flyingMountsRun && !spells.flyingAllowedHere(),
            () => env.settings.classicChanges.ridingSkillMountSpeed
                ? ridingSkillFloor(state.skillValue(ridingSkill)[0]) : [0, 0]);
        procs = new Procs(this, context);
        itemUse = new ItemUse(this, context, (entry) { gmActions.giveItem(entry, 1, Yes.received, No.created); });
        durability = new Durability(this);
        explorer = new Explorer(this, context, context, groups, contacts, () => auras.updateAreaSpells(&npcs.conditionMet));
        grouping = new Grouping(this, context, groups, players, env, dungeons);
        death = new Death(this, context, dungeons, env, groups, ids, maps);
        looting = new Looting(this, cluster, context, deadCreatures, env, groups, maps, players);
        gmSession = new GmSession(this, env);
        movement = new PlayerMovement(this, env, fleet, groups, trading);
        settings = new ClientSettings(this, env);
        queries = new Queries(this, env, players);
        tickets = new Tickets(this, context, env, ticketDesk);
        chat = new Chat(this, cluster, context, env, groups, players, contacts, crowdControl);
        asGmTarget = new GmTargets(this, cluster, context, players);
        gmActions = new GmActions(this, context, env, groups, talents);
        spellbook = new Spellbook(this, () => state, env, ids, () => flushPlayerChanges());
        commands = new Commands(this, env);
        honor = new Honor(this, env, groups, players);
        guild = new Guilding(this, cluster, context, env, ids, players);
        death.died ~= &guild.memberDied;
        death.died ~= &tellDungeonOfDeath;
        guildBank = new GuildBanking(env, guild, this);
        arenaTeams = new ArenaTeaming(env, guild, cluster, ids, players,
            new ArenaRosters(context, env, ids, players, cluster), this);
        guild.arena = arenaTeams;
        static if (isWotlk)
            calendarBook = new typeof(calendarBook)(this, context, env, context, context.postOffice, context.guilds);
        bags = new Bags(this, cluster, context, env, honor, guildBank, (entry) { quests.boughtItem = entry; });
        physicalClasses = new PhysicalClasses(this, env);
        spells = new Spells(this, cluster, context, deadCreatures, env, fleet, groups, ids, players, remoteSpells, scripting, scripts,
            professions);
        petAuras = new PetAuras(this, env);
        pets = new Pets(this, cluster, context, env, fleet, groups, ids, players, remoteSpells);
        scriptHooks = new ScriptHooks(this, context, env, players, remoteSpells, scripting, scripts);
        classRules = new ClassRules(this, context, env, groups);
        auras = new PlayerAuras(this, cluster, context, env, fleet, groups, players, remoteSpells, scripts);
        quests = new QuestLog(this, context, env, groupRelay, groups, players, scripting, scripts, honor);
        npcs = new NpcServices(this, cluster, context, env, ids, scripting, worldPvp, &grouping.groupCommand,
            &achievements.hasEarned);
        effects = new SpellEffects(this, env, fleet, ids, players);
        melee = new Melee(this, context, env, groups, scripting);
        travel = new Travel(this, battlegrounds, cluster, context, dungeons, env, groups, maps);
        objects = new ObjectUse(this, cluster, context, env, ids, players, scripting, scripts, &triggerCinematic);
        zonePvp = new ZonePvp(this, env, scripting, services, worldPvp, taxi, gmActions);
        battlefield = new Battlefield(this, battlegrounds, context, dungeons, env, groups, ids, invasionHere, players, services, worldPvp,
            calendar, arenaTeams);
        handParts();
    }

    /// Hands each part the others it calls (`dmangos.world.character.roles`), now that all exist.
    private void handParts()
    {
        static foreach (i; 0 .. Character.tupleof.length)
            static if (is(typeof(Character.tupleof[i]) == class))
                static if (hasPeers!(typeof(Character.tupleof[i])))
                    handPeers(this.tupleof[i], this);
        spells.handParts(this);
    }

    /// One of the player's packets (the connection's protocol state `state`): handled here, or not one of its.
    DispatchResult handlePacket(Opcode opcode, WorldState state, ref ByteReader reader)
    {
        import dmangos.world.social.guild : GuildCommand, GuildError;
        import dmangos.world.social.guildmutation : mutatesGuild;

        if (state != WorldState.inWorld || !context.guildWriter.serializes(context) || !mutatesGuild(opcode))
            return dispatchPacket(opcode, state, reader);
        auto pending = reader;
        bool started;
        DispatchResult result;
        const saved = context.guildWriter.commit(context, {
            started = true;
            result = dispatchPacket(opcode, state, pending);
        });
        reader = pending;
        if (!saved)
        {
            if (started)
            {
                saveProgressOnLeave = false;
                connection.kick("guild action could not be committed");
            }
            else
                guild.result(GuildCommand.create, "", GuildError.internal);
        }
        return result;
    }

    private bool saveProgressOnLeave = true;

    /// The player leaves the world, the connection still open or not.
    void leave(string why, Flag!"loggingOut" loggingOut)
    {
        leaveWorld(why, loggingOut);
    }

    // -----------------------------------------------------------------------
    // The connection's, as the gameplay code knows them
    // -----------------------------------------------------------------------

    package(dmangos.world)
    {
        public @property ref inout(WorldAccount) account() inout { return connection.account; }
        public @property string remoteAddress() const { return connection.remoteAddress; }
        @property ref inout(uint) build() inout { return connection.build; }
        /// The gateway its client came through (`ConnectedPlayer.gatewayHome`).
        public @property const(SimulationOwner) gatewayHome() const { return connection.gatewayHome; }
        @property ref WorldState state_() { return connection.state_; }
        @property ref ushort homeNode() { return connection.homeNode; }
        @property ref ushort ownerNode() { return connection.ownerNode; }
        @property ref bool releaseWhenBack() { return connection.releaseWhenBack; }
        @property ref bool tutorialRowMissing() { return connection.tutorialRowMissing; }
        @property ref string carriedAddress() { return connection.carriedAddress; }

        void send(T)(auto ref const T packet)
        {
            connection.send(packet);
        }

        /// `PlayerReplies.sendBody`: what `PlayerReplies.send` serialized.
        public void sendBody(Opcode opcode, const(ubyte)[] body_)
        {
            connection.sendBody(opcode, body_);
        }

        void finish()
        {
            connection.finish();
        }

        void disconnect()
        {
            connection.disconnect();
        }
    }

    /// Frames a packet for this player's client (`Inhabitant.deliver`).
    void deliver(Opcode opcode, const(ubyte)[] body_)
    {
        connection.deliver(opcode, body_);
    }

    /// ditto, a packet of `dmangos.protocol`
    void deliver(const Packet packet)
    {
        deliver(packet.opcode, packet.body_);
    }

    /// Closes its connection (`WorldSession.kick`): the player leaves the world.
    void kick(string reason)
    {
        connection.kick(reason);
    }

    /// The database might have committed an item settlement whose result was lost.
    private void leaveAfterUncertainSettlement()
    {
        saveProgressOnLeave = false;
        savedUnread = true;
        kick("the item settlement lost its database connection");
    }

    /// The client's address.
    @property string address() const
    {
        return connection.address;
    }

    /// The round-trip time the client last reported, in milliseconds.
    @property uint latencyMs() const
    {
        return connection.latencyMs;
    }

    /// Where its connection is: the character screen, in the world, elsewhere (`WorldState`).
    @property WorldState worldState() const
    {
        return connection.worldState;
    }

    /// Whether the connection is closing.
    @property bool wantsClose() const
    {
        return connection.wantsClose;
    }

    /// The node holding its client, if another; 0 if here.
    @property ushort home() const
    {
        return connection.home;
    }

    /// Its state (its `PlayerState`), if it is in the world.
    @property const(PlayerState) state() const
    {
        return playerState_;
    }

    /// ditto, to change
    @property PlayerState state()
    {
        return playerState_;
    }

    /// Its state set (at login, in tests).
    @property void state(PlayerState p)
    {
        playerState_ = p;
        if (p !is null && p.inventory !is null)
            p.inventory.random = &env.random(); // (new items' random properties)
    }

    /// The create block a player who just came into sight gets: group mates see real health.
    UpdateData appearanceFor(const Inhabitant viewer, uint serverTime) const
    {
        const kind = appearanceKind(viewer);
        return state.createForOthers(serverTime, kind != 0, kind > 1 ? kind - 2 : 0);
    }

    /// 0 for a stranger, 1 for a group member, or the substituted faction plus 2.
    uint appearanceKind(const Inhabitant viewer) const
    {
        if (!groups.sameGroup(state.guid, viewer.state.guid))
            return 0;
        const faction = context.groupViewerFaction(state.guid, state.values, viewer.state);
        return faction ? faction + 2 : 1;
    }

    /// The player's body while it is dead and released (`Death`); null otherwise.
    package(dmangos.world) const(Corpse) ownCorpse() const
    {
        return death.corpse;
    }

    /// One tick of the world update; see `InWorldHandlers.updateInWorld`.
    void update(Duration elapsed)
    {
        if (state !is null)
            updateInWorld(elapsed);
    }

    // -----------------------------------------------------------------------
    // The player as a unit (`dmangos.world.combat.unit`): what creatures and the rules of units see of it
    // -----------------------------------------------------------------------

    /// See `UnitRef`.
    @property ulong combatGuid() const
    {
        return state is null ? 0 : state.guid;
    }

    /// See `UnitRef`: nobody to fight once it has left the world.
    Fighter fighter() const
    {
        if (state is null)
        {
            Fighter gone;
            gone.alive = false;
            return gone;
        }
        return state.fighter;
    }

    /// See `UnitRef`.
    Relating relating()
    {
        return melee.relatingNow();
    }

    /// The map the player is on (null when not in the world).
    @property Map currentMap()
    {
        return state is null ? null : map;
    }

    /// ditto
    @property bool inGroup()
    {
        return state !is null && groups.of(state.guid) !is null;
    }

    /// ditto
    bool knowsTitle(uint bit)
    {
        return honor.knowsTitle(bit);
    }

    /// The player as a unit on its map.
    @property UnitRef unit()
    {
        return UnitRef.of(this);
    }

    /// See `dealDamage`.
    void sufferDamage(UnitRef attacker, uint damage, const Blow blow)
    {
        import dmangos.world.spells.aurahandlers : ProcFlag;
        import dmangos.world.combat : MeleeHitOutcome;

        import dmangos.protocol.updatefields : UNIT_FIELD_BYTES_1;

        // takeBlow stands the victim up. The sitting crit still deals critical damage,
        // but defender procs evaluate it as an ordinary landed swing.
        const sittingCrit = blow.kind == BlowKind.melee && blow.melee.outcome == MeleeHitOutcome.crit
            && state !is null && state.values.getByte!UNIT_FIELD_BYTES_1(0) != 0;
        melee.takeBlow(attacker, damage, blow);
        if (damage && state !is null && state.alive) // a hold the damage breaks (a fear, a root)
        {
            import dmangos.world.combat.unit : brokenByDamage, tellBroken;

            foreach (aura; brokenByDamage(state.auras, blow, map.random, damage, unit))
            {
                tellBroken(unit, attacker, aura, blow);
                auras.removeAura(aura);
            }
            classRules.seedStruck(damage); // (2.4.3's Seed of Corruption on a player)
        }
        if (damage && state !is null && state.alive) // a cast under way pushed back, a channel cut short
            spells.damagedWhileCasting(blow.kind == BlowKind.periodic,
                attacker.kind == UnitKind.player && attacker.session is this);
        // A swing that landed: its damage shields strike back. Its auras may proc on it, and on a dodge, a parry or a
        // block (those that ask for one: `dmangos.world.spells.procs`).
        if (blow.kind == BlowKind.melee && attacker && state !is null && state.alive
                && blow.melee.outcome != MeleeHitOutcome.evade)
        {
            import dmangos.world.spells.procs : ProcEx, ProcHit, procExOfSwing;

            const landed = blow.melee.outcome != MeleeHitOutcome.miss && blow.melee.outcome != MeleeHitOutcome.dodge
                && blow.melee.outcome != MeleeHitOutcome.parry;
            const canRetaliate = !attacker.node || blow.retaliate !is null;
            if (landed && canRetaliate)
                auras.damageShields(attacker, blow.retaliate);
            if (blow.melee.outcome == MeleeHitOutcome.block && canRetaliate)
                effects.blockDamageProcs(attacker, blow.retaliate);
            // (a crit its resilience made a hit is one to what it does when crit: patch 2.0.7)
            const taken = procExOfSwing(sittingCrit ? MeleeHitOutcome.normal : blow.melee.outcome)
                | (blow.melee.convertedCrit ? ProcEx.criticalHit : 0);
            if (state !is null && state.alive)
                auras.procAuras(ProcFlag.takeMeleeSwing, attacker, ProcHit(null, taken, damage,
                    cast(ubyte) blow.melee.type, damage != 0));
        }
        else if (blow.kind == BlowKind.spell && damage && attacker && state !is null && state.alive)
        {
            import dmangos.world.spells.procs : ProcEx, ProcHit;

            auras.procAuras(ProcFlag.takeHarmfulSpell, attacker, ProcHit(blow.by, blow.crit ? ProcEx.criticalHit
                : ProcEx.normalHit | (blow.convertedCrit ? ProcEx.criticalHit : 0), damage));
        }
    }

    /// See `UnitRef`. The player's pet joins in.
    void threatAdded(ulong creature)
    {
        melee.addThreatener(creature);
        pets.assistAgainst(creature);
    }

    /// See `UnitRef`.
    uint healthPercent()
    {
        import dmangos.protocol.updatefields : UNIT_FIELD_HEALTH, UNIT_FIELD_MAXHEALTH;

        if (state is null || state.values.maxHealth == 0)
            return 0;
        return cast(uint)(ulong(state.values.health) * 100 / state.values.maxHealth);
    }

    /// See `UnitRef`.
    bool hasAuraOf(uint spell)
    {
        return state !is null && state.auras.find(spell) !is null;
    }

    /// See `UnitRef`.
    void tell(Opcode opcode, const(ubyte)[] body_)
    {
        deliver(opcode, body_);
    }

    /// ditto
    void tell(const Packet packet)
    {
        deliver(packet.opcode, packet.body_);
    }

    /// See `UnitRef`; to one that `seesThroughFeigning` (`UnitRef.untouchableTo`), a feigned death does not count.
    bool untouchable(bool seesThroughFeigning = false)
    {
        return gmSession.invincible || (effects.feigningDeath && !seesThroughFeigning);
    }

    /// See `UnitRef`.
    void questEventHappened(uint quest)
    {
        if (state !is null)
            quests.areaExploredOrEventHappens(quest);
    }

    /// See `UnitRef`.
    void questFailedBy(uint quest)
    {
        if (state !is null)
            quests.failQuest(quest);
    }

    /// See `UnitRef`.
    void showGossip(ulong npc, uint menu)
    {
        if (state is null)
            return;
        auto creature = context.npcFor(map.findObject(npc));
        if (creature is null)
            return;
        npcs.prepareGossipMenu(creature, menu);
        quests.questMenu = null;
        npcs.sendPreparedGossip(creature);
    }

    /// The guild its `PLAYER_GUILDID` names (what it was in, until told otherwise).
    @property uint guildOfField()
    {
        import dmangos.protocol.updatefields : PLAYER_GUILDID;

        return state is null ? 0 : state.values.get!PLAYER_GUILDID;
    }

    /// The weekly honor maintenance ran: the honor columns and rows again from the database.
    void honorReckoned(Flag!"arenaOnly" arenaOnly = No.arenaOnly)
    {
        if (state is null)
            return;
        if (arenaOnly)
            honor.refreshArenaSeason();
        else
            honor.load();
    }

    /// Out of its battleground copy, back where it came from if `teleport`.
    void battlegroundLeave(Flag!"teleport" teleport)
    {
        if (state !is null)
            battlefield.leave(teleport);
    }

    /// A spout of the arena throws it.
    void battlegroundThrow(Position from, float speed, float vertical) { knockedBack(from, speed, vertical); }

    /// Its battleground's spirit guides' pulse brought it back.
    void battlegroundMove(uint map, Position at, Flag!"fresh" fresh)
    {
        if (state is null)
            return;
        if (fresh)
        {
            if (state.deathState != DeathState.alive)
                death.bringBack(1.0f);
            melee.leaveCombatNow();
            state.values.setHealth(state.values.maxHealth);
            flushPlayerChanges();
        }
        travel.teleportTo(map, at);
    }

    /// ditto
    void battlegroundSpiritHealed()
    {
        if (state !is null)
            battlefield.spiritHealedHere();
    }

    /**
     * Its battleground (or arena) on `map` ended, `won` or not: alive again, its marks (`markSpell`); on 3.3.5a, its
     * achievements' (TrinityCore's `WIN_BG` and `COMPLETE_BATTLEGROUND`, by the map, arenas too). See
     * `Battleground.end`.
     */
    void battlegroundEnded(uint markSpell, uint map, bool won, uint losingScore)
    {
        if (state is null)
            return;
        battlefield.battlegroundEndedHere(markSpell);
        static if (isWotlk)
        {
            CountedOn on;
            on.value = losingScore;
            if (won)
                state.countAchievement(CriteriaType.winBattleground, map, 1, on);
            state.countAchievement(CriteriaType.completeBattleground, map);
        }
    }

    /// Bonus honor from its battleground; whether it counted.
    bool battlegroundBonusHonor(uint honor)
    {
        return state !is null && battlefield.battlegroundBonusHonorHere(honor);
    }

    /// A Random Battleground's or Call to Arms win: whether its first of the day (`arenaPoints` paid then).
    bool battlegroundFirstBonusWin(uint arenaPoints)
    {
        return state !is null && honor.firstBonusWinToday(arenaPoints);
    }

    /// Reputation from its battleground.
    void battlegroundReputation(uint faction, int amount)
    {
        if (state !is null)
            reputations.modifyReputation(faction, amount);
    }

    /// Its battleground takes an aura off it (a flag it no longer carries).
    void battlegroundRemoveAura(uint spell)
    {
        if (state !is null)
            battlefield.removeAuraHere(spell);
    }

    /// 3.3.5a's arena start (`Battlefield.arenaStartsHere`).
    void battlegroundArenaStarts()
    {
        if (state !is null)
            battlefield.arenaStartsHere(pets.ownPet);
    }

    /// 2.4.3's arena entry: its cooldowns of 15 minutes or less are over.
    void battlegroundResetCooldowns()
    {
        import core.time : minutes;

        if (state !is null)
            spells.cooldowns.clearUpTo(15.minutes);
    }

    /// A spell its battleground casts on it (a quest's credit).
    /// For the `.guild` GM commands: founds a guild named `name` led by this player (as a charter turned in).
    package(dmangos.world) Guild gmFoundGuild(string name)
    {

        Guild made;
        const saved = context.guildWriter.commit(context, {
            if (guild.current() is null)
                made = guild.foundGuild(name);
        });
        return saved ? made : null;
    }

    /// For `.guild removeplayer`: this player leaves its guild (removed, as a kick).
    package(dmangos.world) void gmLeaveGuild()
    {
        context.guildWriter.commit(context, {
            if (auto g = guild.current())
                guild.removeGuildMember(g, state.lowGuid);
        });
    }

    /// For `.guild disband`: this player's guild is disbanded.
    package(dmangos.world) void gmDisbandGuild()
    {
        context.guildWriter.commit(context, {
            if (auto g = guild.current())
                guild.disbandGuild(g);
        });
    }

    /// A creature's spell changes the player's standing with `faction` (`SPELL_EFFECT_REPUTATION`).
    void spellReputation(uint faction, int amount)
    {
        if (state !is null)
            reputations.modifyReputation(faction, amount);
    }

    /// Thrown from `from` (a creature's knockback): its client is told how, and moves.
    void knockedBack(Position from, float horizontal, float vertical)
    {
        import dmangos.world.objects.movement : jumpGravity, SpellPullMotion;
        import std.algorithm.comparison : max;
        import std.math : atan2, cos, sin;

        if (state is null)
            return;
        const p = state.position;
        const angle = atan2(p.y - from.y, p.x - from.x);
        const x = cos(angle), y = sin(angle);
        if (horizontal > 0)
        {
            const airtime = 1 + max(0.0f, 2 * vertical / jumpGravity);
            moveOrders.spellPull = SpellPullMotion(p, x, y, horizontal, horizontal * airtime, env.now(), moveOrders.counter);
        }
        else
            moveOrders.spellPull = typeof(moveOrders.spellPull).init;
        launchKnockback(x, y, horizontal, vertical);
    }

    /// Pulled toward the caster, stopping at contact range.
    package(dmangos.world) void pulledToward(Position caster, float contact, float speed)
    {
        import std.math : sqrt;
        import dmangos.world.objects.movement : jumpGravity, SpellPullMotion;

        if (state is null || taxi.flying || !crowdControl.inControl || travel.teleporting != Teleport.none)
            return;
        const start = state.position;
        const dx = caster.x - start.x, dy = caster.y - start.y;
        const apart = sqrt(dx * dx + dy * dy), distance = apart - contact;
        if (distance < 0.1f)
            return;
        const time = distance / speed;
        const rise = (caster.z - start.z) / time + jumpGravity * time / 2;
        moveOrders.spellPull = SpellPullMotion(start, dx / apart, dy / apart, speed, distance, env.now(), moveOrders.counter);
        launchKnockback(moveOrders.spellPull.directionX, moveOrders.spellPull.directionY, speed, rise);
    }

    private void launchKnockback(float cosine, float sine, float horizontal, float vertical)
    {
        import dmangos.world.session.packets : ServerKnockBack;

        // The vertical speed is sent negated: the client counts upwards as negative, as in its jumps (CMaNGOS
        // `SendKnockBack`). Its acknowledgement shows the throw to others (`dmangos.world.character.moveorders`).
        send(ServerKnockBack(state.guid, moveOrders.counter++, cosine, sine, horizontal, -vertical));
    }

    /// Up to `amount` of power `type` taken (a creature's drain or burn): what was taken.
    int drainPower(ubyte type, int amount)
    {
        import dmangos.world.core.defines : Power;
        import dmangos.protocol.updatefields : UNIT_FIELD_POWER1;

        if (state is null || type > 4)
            return 0;
        const have = cast(int) state.values.power(type);
        const taken = amount < have ? amount : have;
        if (taken > 0)
        {
            state.modifyPower(cast(Power) type, -taken);
            flushPlayerChanges();
        }
        return taken;
    }

    /// A spell (a creature's) sends the player to `at` on map `mapId` (`TELEPORT_UNITS`).
    void spellTeleport(uint mapId, Position at)
    {
        if (state !is null)
            travel.commandTeleport(mapId, at);
    }

    /// Kill credit for a battleground's objective (a mine taken, a tower assaulted) toward the player's quests.
    void battlegroundKillCredit(uint entry)
    {
        if (state !is null)
            quests.scriptKillCredit(entry, 0);
    }

    void battlegroundCast(uint spell)
    {
        if (state !is null)
            battlefield.castHere(spell);
    }

    void battlegroundArenaMatch(bool on)
    {
        if (state !is null)
            state.arenaMatchOn = on;
    }

    void battlegroundHoldAura(uint spell)
    {
        if (state !is null)
            battlefield.holdAuraHere(spell);
    }

    bool battlegroundHasAura(uint spell)
    {
        return state !is null && state.auras.find(spell) !is null;
    }

    void battlegroundMarkInsignia()
    {
        if (state !is null)
            death.markInsignia();
    }

    void battlegroundPvpActive()
    {
        import dmangos.world.spells.auras : AuraInterrupt;

        if (state !is null)
            auras.interrupt(AuraInterrupt.pvpActiveCancels);
    }

    /// The player's honor rank, as the battleground scoreboard shows it.
    @property uint visibleHonorRank()
    {
        return state is null ? 4 : honor.honorRank.rank;
    }

    /// See `UnitRef`.
    void showScriptGossip(ulong npc, uint textId, const(MenuOption)[] options, bool withQuests)
    {
        if (state !is null)
            npcs.sendScriptGossip(npc, textId, options, withQuests);
    }

    /// `packet` to this player and everyone who sees it, while it is on a map.
    void toSelfAndWatchers(const Packet packet)
    {
        if (map !is null)
            map.sendToWatchers(this, packet, Yes.includeSelf);
    }

    /// 3.3.5a: an achievement's reward (`achievement_reward`): its title, of the player's side, and its letter (an
    /// item with its sender's subject and text, or a `MailTemplate.dbc` letter).
    void achievementRewarded(uint achievement)
    {
        static if (isWotlk)
        {
            import dmangos.world.character.inventory : Item;
            import dmangos.world.data.clientdata : Team;
            import dmangos.world.data.database : MailItem, MailRecord;

            const reward = achievement in env.worldData.achievementRewards;
            if (reward is null || state is null)
                return;
            const horde = env.clientData.teamForRace(state.race) == Team.horde;
            if (const title = reward.titles[horde ? 1 : 0])
                if (const row = env.clientData.charTitles.lookup(title))
                    honor.learnTitle(row.bitIndex);
            const proto = reward.item in env.worldData.items;
            if (proto is null && !reward.mailTemplate)
                return;
            // (a `MailTemplate.dbc` letter: its text the client's; the items of its mail loot not yet)
            enum ubyte mailCreature = 3;
            MailRecord mail;
            mail.messageType = mailCreature;
            mail.sender = reward.sender;
            mail.receiver = state.lowGuid;
            mail.templateId = reward.mailTemplate;
            mail.subject = reward.subject;
            if (reward.body.length)
            {
                mail.itemTextId = ids.nextMailId();
                env.worldDatabase.saveItemText(mail.itemTextId, reward.body);
            }
            if (proto !is null)
            {
                auto item = new Item(ids.nextItemGuid(), proto, state.guid);
                const record = item.record;
                env.worldDatabase.saveLooseItem(record, state.lowGuid);
                mail.items ~= MailItem(record.guid, record.entry);
            }
            mailbox.postMail(mail, 0);
        }
    }

    /// See `UnitRef`.
    void killCreditFrom(uint entry, ulong creature)
    {
        if (state !is null)
            quests.scriptKillCredit(entry, creature);
    }

    /// See `UnitRef`.
    @property bool castingSpell()
    {
        return spells.generic.active;
    }

    /// See `UnitRef`.
    void auraRemovedBy(uint spell, ulong caster = 0)
    {
        if (state !is null)
            if (auto aura = state.auras.find(spell, caster))
                auras.removeAura(aura);
    }

    /// See `UnitRef`.
    /// An interrupt: the cast and the channel (Arcane Missiles, Mind Flay, Drain Life) alike stop, if interruptible;
    /// the spell it stopped (0: none).
    uint castInterruptedBy(ulong by, int lockMs = 0)
    {
        import dmangos.world.spells.casting : isInterruptible, SpellCastResult;

        uint stopped;
        if (spells.generic.active && isInterruptible(*spells.generic.spell))
        {
            const school = spells.generic.spell.casting.school;
            stopped = spells.generic.spell.id;
            spells.interruptCast(SpellCastResult.interrupted);
            spells.cooldowns.lockOutSchool(school, lockMs);
        }
        if (spells.channel.spell !is null && isInterruptible(*spells.channel.spell))
        {
            const school = spells.channel.spell.casting.school;
            stopped = spells.channel.spell.id;
            spells.channel.end(Yes.cancelled);
            spells.cooldowns.lockOutSchool(school, lockMs);
        }
        return stopped;
    }

    // -----------------------------------------------------------------------
    // `Looter`: what loot sees of the player (`dmangos.world.character.loot`, `loothandlers.d`)
    // -----------------------------------------------------------------------

    /// See `Looter`.
    @property ulong looterGuid() const
    {
        return state is null ? 0 : state.guid;
    }

    /// ditto
    @property uint looterMap() const
    {
        return state is null ? 0 : state.mapId;
    }

    /// Rank used by the staff presence and who-list displays, and to keep bans off equal or higher staff.
    @property AccountLevel security() const
    {
        return gmAccess.rank();
    }

    @property string staffRoles() const
    {
        import std.array : join;
        return gmAccess.roles.join(", ");
    }

    bool allowsStaff(string capability) const
    {
        return gmAccess.allows(capability);
    }

    @property bool isStaff() const
    {
        return allowsStaff("staff.access");
    }

    /// Between `SMSG_NEW_WORLD` and the client's `MSG_MOVE_WORLDPORT_ACK`.
    @property bool transferring() const
    {
        return travel.teleporting == Teleport.far;
    }

    package(dmangos.world) uint instanceId_; // the dungeon instance it is in (0: none)

    /// Its dungeon's script hears of its death (`PlayerDied`).
    private void tellDungeonOfDeath()
    {
        import dmangos.scripting.api : EntityRef, PlayerDied;

        if (instanceId_)
            if (auto script = scripting.instanceScript(instanceId_))
                script.raise(PlayerDied(EntityRef(state.guid)));
    }
    package(dmangos.world) uint entryMap = uint.max; // where it was before going into an instance (uint.max: unknown)
    package(dmangos.world) Position entryPoint;      // ... and where on that map

    /// See `OnlinePlayer.instanceId`.
    @property uint instanceId() const
    {
        return instanceId_;
    }

    /// The group changed: the leader flag, and the health the players around see and are seen with.
    /// `OnlinePlayer.partyPet`: its own pet (`pets.ownPet`).
    PartyPet partyPet()
    {
        auto pet = pets.ownPet;
        if (pet is null)
            return typeof(return).init;
        return typeof(return)(pet.guid, pet.petData is null ? pet.template_.name : pet.petData.name, &pet.values);
    }

    void groupChanged()
    {
        if (state is null)
            return;
        updateLeaderFlag();
        homebind.instanceValidityOnGroupChange(); // out of the group inside a dungeon: sent out (`dmangos.world.character.homebind`)
        if (transferring)
            return;
        map.refreshVisibility(this); // a ghost and its group see each other
        // Each way only where the client has the other (a ghost may see the living that do not see it).
        Viewer viewOf(const Inhabitant other)
        {
            return groups.sameGroup(state.guid, other.state.guid) ? Viewer.groupMate : Viewer.stranger;
        }
        foreach (watcher; map.watchers(this))
            deliverBuilt(watcher, state.groupView(viewOf(watcher),
                context.groupViewerFaction(state.guid, state.values, watcher.state)).build(env.settings.compression));
        foreach (seen; map.seenBy(this))
            deliverBuilt(this, seen.state.groupView(viewOf(seen),
                context.groupViewerFaction(seen.state.guid, seen.state.values, state)).build(env.settings.compression));
        if (env.settings.allowTwoSideInteractionGroup)
            map.refreshReplicaGroupFactions(this);
    }

private:

    package(dmangos.world) void sendUpdate(const ref UpdateData update)
    {
        const packet = update.build(env.settings.compression);
        if (packet.compressed)
            send(ServerCompressedUpdateObject(cast(ubyte[]) packet.body_));
        else
            send(ServerUpdateObject(cast(ubyte[]) packet.body_));
        foreach (after; packet.after)
            deliver(after);
    }

    /// The group leader flag, set if the player leads its group.
    void updateLeaderFlag()
    {
        auto group = groups.of(state.guid);
        state.setFlag(PlayerFlags.groupLeader, group !is null && group.isLeader(state.guid));
        flushPlayerChanges();
    }

    // -----------------------------------------------------------------------
    // System messages
    // -----------------------------------------------------------------------

    /// A system message to this player, cut at 1023 bytes.
    public void systemMessage(string text)
    {
        deliver(chatPacket(ChatType.CHAT_MSG_SYSTEM, Language.LANG_UNIVERSAL, 0, systemChatText(text)));
    }

    /// A system message in the colour `color`.
    package(dmangos.world) void colorSystemMessage(ChatColor color, string text)
    {
        systemMessage(systemChatText(text, color));
    }

    /// A system message in light red.
    public void redSystemMessage(string text)
    {
        colorSystemMessage(ChatColor.softRed, text);
    }

    /// A system message in green.
    public void greenSystemMessage(string text)
    {
        colorSystemMessage(ChatColor.green, text);
    }

    /// A system message in light blue.
    public void blueSystemMessage(string text)
    {
        colorSystemMessage(ChatColor.sky, text);
    }

    /// One system message per line of `text`.
    package(dmangos.world) void sendMultilineMessage(string text)
    {
        import std.array : split;

        auto lines = text.split('\n');
        if (lines.length && lines[$ - 1].length == 0) // no message for the text after a final newline
            lines = lines[0 .. $ - 1];
        foreach (line; lines)
            systemMessage(line);
    }

    /// A line in the GM command log, if there is one.
    package(dmangos.world) void gmLog(string text)
    {
        context.writeGmLog(format!"Account %s [%s], IP %s, Player %s :: %s"(account.id, account.username,
            remoteAddress, state is null ? "" : state.name, text));
    }

    // -----------------------------------------------------------------------
    // Selections
    // -----------------------------------------------------------------------

    import dmangos.protocol.updatefields : UNIT_FIELD_TARGET;

    /// The selected player on this map, oneself if nothing is selected; null (with an error message if
    /// `showError`) if the selection is not a player here.
    package(dmangos.world) Character selectedCharacter(Flag!"showError" showError)
    {
        const guid = state.values.get!UNIT_FIELD_TARGET;
        if (guid == 0)
        {
            if (showError)
                greenSystemMessage("Targeting yourself.");
            return this;
        }
        auto found = cast(Character) map.find(guid);
        if (found is null && showError)
            redSystemMessage("Select a player first.");
        return found;
    }

    /// The selected creature, or null (with an error message if `showError`).
    package(dmangos.world) Creature selectedCreature(Flag!"showError" showError)
    {
        const guid = state.values.get!UNIT_FIELD_TARGET;
        Creature creature;
        if (isCreatureGuid(guid))
            creature = cast(Creature) map.findObject(guid);
        if (creature is null && showError)
            redSystemMessage("Select a creature first.");
        return creature;
    }

    /// The character's inventory (its player's).
    public @property Inventory inventory()
    {
        return state.inventory;
    }

    /**
     * Sends what the request changed and saves it; see the module documentation. One
     * update carries it all: new and changed items, then the player's fields that point at them, then
     * the items gone.
     */
    public void flushInventory(Flag!"moneyChanged" moneyChanged = No.moneyChanged)
    {
        flushInventory(InventorySave(PlainSave(moneyChanged)));
    }

    /// ditto
    public void flushInventory(InventorySave save)
    {
        import dmangos.protocol.updatefields : PLAYER_BYTES_2;

        if (inventory.equipmentChanged)
        {
            talents.refreshEquipSpells(); // their equip spells on or off
            talents.refreshEquipBoundPassives(); // the talents bound to a weapon or a shield
            state.refreshEquipmentStats(env.worldData);
        }
        foreach (item; inventory.justEquipped) // (worn: bound, so its look collected)
            collect(this, item.entry);
        if (inventory.justEquipped.length)
        {
            if (instanceId_)
                if (auto script = scripting.instanceScript(instanceId_))
                    foreach (item; inventory.justEquipped)
                        script.equipped(state.guid, item);
            itemUse.applyEquipCooldowns();
        }
        // Quest objectives that count items, first: a quest they complete changes the log's fields, which go
        // out in the same update as the items.
        if (inventory.hasChanges)
        {
            quests.itemsChanged();
            auras.refreshPickupSpells(); // (the Tainted Core's Paralyze, as it is looted or thrown on)
        }
        UpdateData update;
        inventory.writeUpdates(update);
        state.addChanges(update, Viewer.self);
        inventory.writeForgotten(update);
        if (update.blockCount)
            sendUpdate(update);
        const changes = inventory.takeChanges();
        flushPlayerChanges(toSelf: false);
        auto db = env.worldDatabase;
        const money = state.money.amount, bytes2 = state.values[PLAYER_BYTES_2];
        save.match!(
            (PlainSave plain) {
                if (changes.length || plain.moneyChanged)
                    db.saveInventory(state.lowGuid, money, bytes2, changes);
            },
            (AlreadySaved _) {},
            (InstanceChestRecord chest) => db.saveChestAward(state.lowGuid, money, bytes2, changes, chest),
            (InstanceCorpseRecord corpse) => db.saveCorpseAward(state.lowGuid, money, bytes2, changes, corpse),
            (PickpocketRecord pocket) => db.savePickpocketAward(state.lowGuid, money, bytes2, changes, pocket),
            (LootAwardKey award) => db.saveLootAward(award, 0, env.unixTime, money, bytes2, changes),
            (PetRecord pet) => db.saveTaxiPetDismissal(state.lowGuid, money, bytes2, changes, pet));
        bags.mailItemsAway();
    }

    /**
     * Sends the player's changed fields to itself (unless `toSelf` is false: they were sent already),
     * and to each player who sees it the fields it may see: group mates and strangers see different
     * health values.
     */
    public void flushPlayerChanges(bool toSelf = true, bool syncPowers = true)
    {
        import dmangos.protocol.updatefields : UNIT_FIELD_FACTIONTEMPLATE;

        UpdateData forSelf;
        if (toSelf && state.addChanges(forSelf, Viewer.self))
            sendUpdate(forSelf);
        static if (isWotlk)
            if (toSelf && syncPowers)
            {
                import dmangos.protocol.combat : powerUpdate;
                import dmangos.world.core.defines : knownPower, runicPower;
                import dmangos.protocol.updatefields : UNIT_FIELD_POWER1;

                // The client's ordinary field handler ignores downward corrections to its predicted power.
                foreach (ubyte power; 0 .. runicPower + 1)
                    if (knownPower(power) && state.values.slotChanged(UNIT_FIELD_POWER1 + power))
                        deliver(powerUpdate(state.guid, power, state.values.power(power)));
            }
        // Built once for each kind of viewer (a group mate, a stranger), the same bytes to each of them.
        UpdatePacket[Viewer.max + 1] built;
        bool[Viewer.max + 1] isBuilt;
        if (!transferring)
            map.forEachWatcher(this, (Inhabitant watcher) {
            const view = groups.sameGroup(state.guid, watcher.state.guid) ? Viewer.groupMate
                : Viewer.stranger;
            if (!isBuilt[view])
            {
                UpdateData update;
                built[view] = state.addChanges(update, view) ? update.build(env.settings.compression) : UpdatePacket.init;
                isBuilt[view] = true;
            }
            const packet = built[view];
            if (packet.body_.length)
            {
                deliverBuilt(watcher, packet);
                if (const faction = context.groupViewerFaction(state.guid, state.values, watcher.state))
                    if (state.values.slotChanged(UNIT_FIELD_FACTIONTEMPLATE))
                        deliverBuilt(watcher, state.groupView(view, faction).build(env.settings.compression));
            }
        });
        if (!transferring)
            map.playerChanged(this); // nodes holding a replica of this player
        state.clearChanges();
    }

    /// The map the player is on.
    public @property Map map()
    in (state !is null)
    {
        return maps.map(state.mapId, instanceId_);
    }

    /// Milliseconds on the server's clock, as movement packets carry them.
    public uint serverTime()
    {
        return env.serverTime();
    }

    /// Seconds since the character entered the world.
    public uint secondsInWorld()
    {
        return cast(uint)(env.now() - enteredWorld).total!"seconds";
    }

    void sendSystemMessage(string text)
    {
        deliver(chatPacket(ChatType.CHAT_MSG_SYSTEM, Language.LANG_UNIVERSAL, 0, text));
    }

    /// A message in the middle of the screen.
    public void sendNotification(string text)
    {
        deliver(notification(text));
    }

    // -----------------------------------------------------------------------
    // The handler groups
    // -----------------------------------------------------------------------

    mixin CharacterLogin;
    mixin SavedRecords;
    mixin InWorldHandlers;
    mixin CinematicHandlers;
    package(dmangos.world) GmAccess gmAccess;

    package(dmangos.world) void refreshGmAccess()
    {
        gmAccess = readGmAccess(env.worldDatabase, account.id);
    }

}

/// 2.4.3: tells `me` and those around that its drunken state is no longer `was` (`PlayerState.drunkenState`), from
/// `item` if one.
package(dmangos.world) void tellDrunkenState(Character me, uint was, uint item = 0)
{
    static if (isTbc)
        if (me.state.drunkenState != was)
            me.toSelfAndWatchers(crossedInebriationThreshold(me.state.guid, me.state.drunkenState, item));
}
