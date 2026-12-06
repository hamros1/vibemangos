/**
 * A character in the world (docs/DESIGN.md, "Where the player's gameplay lives", step 3): the
 * player's simulation, apart from the connection its client talks through.
 *
 * A `Character` exists from login (or arriving from another node) until logout (or leaving for
 * another node). It holds the `Player` and everything the player does in the world: every gameplay
 * mixin (movement, combat, spells, quests, items, groups, the GM commands, ...) and their state.
 * Its `connection` (`dmangos.world.session.WorldSession`) holds the socket, the encryption, the
 * account and the protocol state, authenticates, serves the character screen, and hands the packets
 * of a player in the world to its character (`handlePacket`).
 *
 * The gameplay code reaches what belongs to the connection (the account, the protocol state, the
 * client's address, sending a packet) through properties of the same names that forward to it.
 */
module dmangos.world.character;

import dmangos.world.spells.ids;

import dmangos.world.combat.honor : Honor;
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
import dmangos.net.dispatch : DispatchResult, PacketDispatch;
import dmangos.world.social.channelhandlers : Channels;
import dmangos.world.session.charscreen : CharacterLogin;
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
import dmangos.world.character.moveorders : MoveOrders;
import dmangos.world.session.inworld : InWorldHandlers;
import dmangos.world.character.itemhandlers : Bags;
import dmangos.world.creatures.npchandlers : NpcServices;
import dmangos.world.character.teleport : Teleport, Travel;
import dmangos.world.core.context : WorldContext;
import dmangos.world.data.database : WorldAccount;
import dmangos.world.objects : UpdateData, UpdatePacket;
import dmangos.world.core.map : deliverUpdate, Inhabitant, Map;
import dmangos.world.objects.movement : Position;
import dmangos.world.core.online : OnlinePlayer;
import dmangos.world.character.player : DeathState, Player, PlayerFlags, Viewer;
import dmangos.protocol.chat : chatPacket;
import dmangos.world.objects : HighGuid, highGuidOf;
import dmangos.world.social.chatstyle : ChatColor, systemChatText;
import dmangos.world.session.opcodes;
import dmangos.world.session.packets;

import dmangos.world.session : Handles, WorldSession, WorldState;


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
    const(imported!"dmangos.world.core.context".RemotePlayer)* remotePlayer(ulong guid);
    /// ditto
    const(imported!"dmangos.world.core.context".RemotePlayer)* remotePlayer(string name);
}

/// See the module documentation.
final class Character : OnlinePlayer, Looter, imported!"dmangos.world.instances.participant".BattlegroundParticipant
{
    import dmangos.world.combat.unit : BlowKind;
    /// The connection its client talks through (here, or relaying to its home node).
    WorldSession connection;

    mixin PacketDispatch!(Handles, // the parts with packet routes (each must have one: `PacketDispatch`)
        "taxi", "mailbox", "auctioneer", "reputations", "talents", "trading", "dueling", "channels", "contacts",
        "guildBank", "enchanting", "professions", "homebind", "pvp", "rituals", "grouping", "explorer", "moveOrders",
        "death", "looting", "movement", "settings", "queries", "tickets", "chat", "bags", "honor", "spells", "pets",
        "auras", "quests", "npcs", "melee", "travel", "objects", "guild", "arenaTeams", "battlefield");

    Taxi taxi; /// flight masters and the flight under way (`dmangos.world.character.taxihandlers`)
    Surroundings surroundings; /// the player in its surroundings: water, lava and slime, falls, the breath and fatigue bars
    MoveOrders moveOrders; /// the server's movement orders: speeds, roots, knockbacks and the client's acknowledgements
    Procs procs; /// what the player's auras proc on: a swing, a spell, a hit taken
    ItemUse itemUse; /// using items: their spells, cooldowns, wear
    Explorer explorer; /// zones and areas: exploration XP, the zone's weather, PvP and channels as the player moves
    Grouping grouping; /// the group packets: invites, leaders, loot methods, raids, ready checks
    Rituals rituals; /// summoning rituals: the portal, its clickers and the summoned (`dmangos.world.objects.rituals`)
    PvP pvp; /// the PvP flag (`dmangos.world.combat.pvp`)
    Mounting mounting; /// mounts (`dmangos.world.character.mounting`)
    CrowdControl crowdControl; /// fear, charm and mind control (`dmangos.world.spells.crowdcontrol`)
    Guardians guardians; /// guardians and companions summoned (`dmangos.world.creatures.guardians`)
    Homebind homebind; /// the inn the hearthstone returns to (`dmangos.world.character.homebind`)
    /// 3.3.5a's achievements earned and their criteria (`dmangos.world.character.achievements`)
    imported!"dmangos.world.character.achievements".Achievements achievements;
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
    imported!"dmangos.world.social.guildbank".GuildBanking guildBank; /// 2.4.3's guild bank (`dmangos.world.social.guildbank`)
    imported!"dmangos.world.social.arenahandlers".ArenaTeaming arenaTeams; /// 2.4.3's arena teams (`dmangos.world.social.arenahandlers`)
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
    imported!"dmangos.world.character.spellbook".Spellbook spellbook; /// spells learned and forgotten, by trainers, talents, effects, scripts and GM commands alike
    GmActions gmActions; /// what GM commands do to the player who typed them or names: levels, skills, items, spells, saves, world texts (`dmangos.world.gm.actions`)
    GmTargets asGmTarget; /// the player as a GM command's target: kicked, banned, summoned, revived, renamed (`dmangos.world.gm.targets`)
    Chat chat; /// chat: messages, emotes, whispers, being away, the who list (`dmangos.world.social.chathandlers`)
    Tickets tickets; /// GM tickets and bug reports (`dmangos.world.social.tickethandlers`)
    Queries queries; /// queries: creatures, objects, items, pages, the time, played time, inspecting (`dmangos.world.session.queryhandlers`)
    ClientSettings settings; /// the client's settings: account data, tutorials, action buttons and bars, cloak and helm (`dmangos.world.session.settinghandlers`)
    PlayerMovement movement; /// movement: the client's packets checked and relayed, the mover, elevators (`dmangos.world.session.movementhandlers`)
    GmSession gmSession; /// a GM's session: its toggles, kept across a handoff and a crash (`dmangos.world.gm.gmsession`)
    Looting looting; /// loot windows, rolls, kill rewards and items stored from loot (`dmangos.world.character.loothandlers`)

    // `Looter`: what loot asks of the player, done by its looting part.
    uint storeLoot(uint item, uint count, int randomPropertyId, bool sendError)
    {
        return looting.storeLoot(item, count, randomPropertyId, sendError);
    }

    /// ditto
    void receiveMoney(uint copper)
    {
        looting.receiveMoney(copper);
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
        imported!"dmangos.world.core.worldenvironment".WorldEnvironment env;
        PlayerDirectory players; /// the players, here and on other nodes (the world context's role)
        imported!"dmangos.world.core.map".MapDirectory maps; /// the maps of this node (the world context's role)
        imported!"dmangos.world.core.idsource".IdSource ids; /// where its new ids come from (the world context's role)
        imported!"dmangos.world.events.gameevents".EventCalendar calendar; /// the game events, for `.event` (the context's)
        imported!"dmangos.world.gm.spawnediting".SpawnEditor spawnEditor; /// the spawn editor, for `.npc` (the context's)
        imported!"dmangos.auth.database".LoginDatabase logins; /// the login database, for `.ban` (the context's)
        imported!"dmangos.world.core.scriptworld".ScriptWorld scripting; /// the scripts' side of the world (ditto)
        imported!"dmangos.world.cluster.hooks".ClusterHooks cluster; /// how it reaches other nodes (null hooks alone)
        imported!"dmangos.world.gm.ticketdesk".TicketDesk ticketDesk; /// what the GM ticket system keeps
        imported!"dmangos.world.social.group".Groups groups; /// the world context's, given at construction
        imported!"dmangos.world.spells.remotespells".RemoteSpells remoteSpells; /// the world context's, given at construction
        imported!"dmangos.world.instances.dungeons".Dungeons dungeons; /// the world context's, given at construction
        imported!"dmangos.cluster.services".ServiceHost services; /// the world context's, given at construction
        imported!"dmangos.world.objects.ships".Ships fleet; /// the world context's, given at construction
        imported!"dmangos.world.instances.battleground".Battlegrounds battlegrounds; /// the world context's, given at construction
        imported!"dmangos.world.creatures.deaths".DeadCreatures deadCreatures; /// the world context's, given at construction
        imported!"dmangos.world.social.grouprelay".GroupRelay groupRelay; /// the world context's, given at construction
        imported!"dmangos.scripting.registry".ScriptRuntime scripts; /// the world context's, given at construction
        imported!"dmangos.world.events.worldpvp".WorldPvpFollower worldPvp; /// the world context's, given at construction
        imported!"dmangos.world.events.scourge".InvasionFollower invasionHere; /// the world context's, given at construction
        MonoTime migratedAt;     // when the player last moved between nodes
        Player playerState_;     // its state (`state`), while in the world
        MonoTime enteredWorld;

        imported!"dmangos.world.gm.state".GmState gmState; // what its commands keep between one and the next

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
        rituals = new Rituals(this, context, env, fleet, groupRelay, groups, ids, players);
        pvp = new PvP(this, context, groups);
        mounting = new Mounting(this, context);
        crowdControl = new CrowdControl(this, context);
        guardians = new Guardians(this, context, &context.summonCreature, &context.creatureFactory.setLevel);
        homebind = new Homebind(this, context, groups, dungeons);
        professions = new Professions(this, context);
        enchanting = new Enchanting(this, context);
        contacts = new Contacts(this, context, env, ids, players);
        channels = new Channels(this, (op, channel, arg) => context.channelCommand(this, op, channel, arg),
            () => env.settings.gmClientChannel);
        dueling = new Dueling(this, context, context);
        trading = new Trading(this, context, context);
        talents = new Talents(this, context);
        reputations = new Reputations(this, context);
        achievements = new imported!"dmangos.world.character.achievements".Achievements(env, () => state,
            (imported!"dmangos.protocol.packet".Packet p) => deliver(p),
            (imported!"dmangos.protocol.packet".Packet p) { if (map !is null) map.sendToWatchers(this, p, true); },
            &achievementReward);
        auctioneer = new Auctioneer(this, context, context.postOffice, context, &ids.nextMailId);
        mailbox = new Mailbox(this, context, context.postOffice, &ids.nextMailId);
        surroundings = new Surroundings(this, context, context, fleet, groups);
        moveOrders = new MoveOrders(this);
        procs = new Procs(this, context);
        itemUse = new ItemUse(this, context);
        explorer = new Explorer(this, context, context, groups, () => auras.updateAreaSpells(&npcs.conditionMet));
        grouping = new Grouping(this, context, groups, players, env, dungeons);
        death = new Death(this, context, dungeons, env, groups, ids, maps);
        looting = new Looting(this, cluster, context, deadCreatures, env, groups, maps, players);
        gmSession = new GmSession(this, env);
        movement = new PlayerMovement(this, env, fleet, groups);
        settings = new ClientSettings(this, env);
        queries = new Queries(this, env, players);
        tickets = new Tickets(this, context, env, ticketDesk);
        chat = new Chat(this, cluster, context, env, groups, players);
        asGmTarget = new GmTargets(this, cluster, context, players);
        gmActions = new GmActions(this, context, env, groups, talents);
        spellbook = new imported!"dmangos.world.character.spellbook".Spellbook(this, () => state, env,
            () => context.creationSettings, &context.nextItemGuid, () => flushPlayerChanges(),
            (uint spell) => npcs.isPrimaryProfessionFirstRank(spell));
        commands = new Commands(this, env);
        honor = new Honor(this, env, groups, players);
        guild = new Guilding(this, cluster, context, env, ids, players);
        guildBank = new imported!"dmangos.world.social.guildbank".GuildBanking(env, guild, this);
        arenaTeams = new imported!"dmangos.world.social.arenahandlers".ArenaTeaming(env, guild, cluster, ids, players,
            this);
        guild.arena = arenaTeams;
        bags = new Bags(this, cluster, context, env, honor, guildBank);
        physicalClasses = new PhysicalClasses(this, env);
        spells = new Spells(this, cluster, context, deadCreatures, env, fleet, groups, ids, players, remoteSpells, scripting, scripts);
        petAuras = new PetAuras(this, env);
        pets = new Pets(this, cluster, context, env, fleet, groups, ids, players, remoteSpells);
        scriptHooks = new ScriptHooks(this, context, env, players, remoteSpells, scripting, scripts);
        classRules = new ClassRules(this, context, env, groups);
        auras = new PlayerAuras(this, cluster, context, env, fleet, groups, players, scripts);
        quests = new QuestLog(this, context, env, groupRelay, groups, players, scripting, scripts, honor);
        npcs = new NpcServices(this, cluster, context, env, ids, scripting);
        effects = new SpellEffects(this, env, fleet, ids, players);
        melee = new Melee(this, context, env, groups, scripting);
        travel = new Travel(this, battlegrounds, cluster, context, dungeons, env, groups, maps);
        objects = new ObjectUse(this, cluster, context, env, ids, players, scripting);
        zonePvp = new ZonePvp(this, env, scripting, services, worldPvp);
        battlefield = new Battlefield(this, battlegrounds, context, dungeons, env, groups, ids, invasionHere, players, services, worldPvp,
            arenaTeams);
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
    void leave(string why, bool loggingOut)
    {
        leaveWorld(why, loggingOut);
    }

    // -----------------------------------------------------------------------
    // The connection's, as the gameplay code knows them
    // -----------------------------------------------------------------------

    package(dmangos.world)
    {
        @property ref inout(WorldAccount) account() inout { return connection.account; }
        @property string remoteAddress() const { return connection.remoteAddress; }
        @property ref inout(uint) build() inout { return connection.build; }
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
    void deliver(const imported!"dmangos.protocol.packet".Packet packet)
    {
        deliver(packet.opcode, packet.body_);
    }

    /// Closes its connection (`WorldSession.kick`): the player leaves the world.
    void kick(string reason)
    {
        connection.kick(reason);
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

    /// Its state (its `Player`), if it is in the world.
    @property const(Player) state() const
    {
        return playerState_;
    }

    /// ditto, to change
    @property Player state()
    {
        return playerState_;
    }

    /// Its state set (at login, in tests).
    @property void state(Player p)
    {
        playerState_ = p;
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
    package(dmangos.world) const(imported!"dmangos.world.character.corpse".Corpse) ownCorpse() const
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

        import dmangos.world.objects.updatefields : UNIT_FIELD_BYTES_1;

        // takeBlow stands the victim up. The sitting crit still deals critical damage,
        // but defender procs evaluate it as an ordinary landed swing.
        const sittingCrit = blow.kind == BlowKind.melee && blow.melee.outcome == MeleeHitOutcome.crit
            && state !is null && state.values.getByte!UNIT_FIELD_BYTES_1(0) != 0;
        melee.takeBlow(attacker, damage, blow);
        if (damage && state !is null && state.alive) // a hold the damage breaks (a fear, a root)
        {
            import dmangos.world.combat.unit : brokenByDamage;

            foreach (aura; brokenByDamage(state.auras, blow, map.random))
                auras.removeAura(aura);
        }
        if (damage && state !is null && state.alive) // a cast under way pushed back, a channel cut short
            spells.damagedWhileCasting(blow.kind == BlowKind.periodic,
                attacker.kind == imported!"dmangos.world.combat.unit".UnitKind.player && attacker.session is this);
        // A swing that landed: its damage shields strike back. Its auras may proc on it, and on a dodge, a parry or a
        // block (those that ask for one: `dmangos.world.spells.procs`).
        if (blow.kind == BlowKind.melee && attacker && state !is null && state.alive
                && blow.melee.outcome != MeleeHitOutcome.evade)
        {
            import dmangos.world.spells.procs : ProcHit, procExOfSwing;

            const landed = blow.melee.outcome != MeleeHitOutcome.miss && blow.melee.outcome != MeleeHitOutcome.dodge
                && blow.melee.outcome != MeleeHitOutcome.parry;
            const canRetaliate = attacker.replica is null || blow.retaliate !is null;
            if (landed && canRetaliate)
                auras.damageShields(attacker, blow.retaliate);
            if (blow.melee.outcome == MeleeHitOutcome.block && canRetaliate)
                effects.blockDamageProcs(attacker, blow.retaliate);
            if (state !is null && state.alive)
                auras.procAuras(ProcFlag.takeMeleeSwing, attacker, ProcHit(null, procExOfSwing(sittingCrit ? MeleeHitOutcome.normal : blow.melee.outcome), damage,
                    cast(ubyte) blow.melee.type, damage != 0));
        }
        else if (blow.kind == BlowKind.spell && damage && attacker && state !is null && state.alive)
        {
            import dmangos.world.spells.procs : ProcEx, ProcHit;

            auras.procAuras(ProcFlag.takeHarmfulSpell, attacker, ProcHit(null, blow.crit ? ProcEx.criticalHit : ProcEx.normalHit,
                damage));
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
        import dmangos.world.objects.updatefields : UNIT_FIELD_HEALTH, UNIT_FIELD_MAXHEALTH;

        if (state is null || state.values.get!UNIT_FIELD_MAXHEALTH == 0)
            return 0;
        return cast(uint)(ulong(state.values.get!UNIT_FIELD_HEALTH) * 100 / state.values.get!UNIT_FIELD_MAXHEALTH);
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
    void tell(const imported!"dmangos.protocol.packet".Packet packet)
    {
        deliver(packet.opcode, packet.body_);
    }

    /// See `UnitRef`.
    @property bool untouchable()
    {
        return gmSession.invincible || effects.feigningDeath;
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
        import dmangos.world.objects.updatefields : PLAYER_GUILDID;

        return state is null ? 0 : state.values.get!PLAYER_GUILDID;
    }




    /// The weekly honor maintenance ran: the honor columns and rows again from the database.
    void honorReckoned()
    {
        if (state !is null)
            honor.load();
    }

    /// Out of its battleground copy, back where it came from if `teleport`.
    void battlegroundLeave(bool teleport)
    {
        if (state !is null)
            battlefield.leave(teleport);
    }

    /// Its battleground's spirit guides' pulse brought it back.
    void battlegroundSpiritHealed()
    {
        if (state !is null)
            battlefield.spiritHealedHere();
    }

    /// Its battleground ended: alive again, its marks (`markSpell`). See `Battleground.end`.
    void battlegroundEnded(uint markSpell)
    {
        if (state !is null)
            battlefield.battlegroundEndedHere(markSpell);
    }

    /// Bonus honor from its battleground; whether it counted.
    bool battlegroundBonusHonor(uint honor)
    {
        return state !is null && battlefield.battlegroundBonusHonorHere(honor);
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

    /// 2.4.3's arena entry: its cooldowns of 15 minutes or less are over.
    void battlegroundResetCooldowns()
    {
        import core.time : minutes;

        if (state !is null)
            spells.clearCooldownsUpTo(15.minutes);
    }

    /// A spell its battleground casts on it (a quest's credit).
    /// For the `.guild` GM commands: founds a guild named `name` led by this player (as a charter turned in).
    package(dmangos.world) imported!"dmangos.world.social.guild".Guild gmFoundGuild(string name)
    {
        import dmangos.world.social.guild : Guild;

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
        import dmangos.world.objects.updatefields : UNIT_FIELD_POWER1;

        if (state is null || type > 4)
            return 0;
        const have = cast(int) state.values.get!UNIT_FIELD_POWER1(type);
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

    void battlegroundExperience(uint xp, ulong victim)
    {
        if (state !is null)
            explorer.giveXP(xp, victim);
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


    /// 3.3.5a: an achievement's reward (`achievement_reward`): its title, of the player's side, and its letter (an
    /// item with its sender's subject and text, or a `MailTemplate.dbc` letter).
    private void achievementReward(uint achievement)
    {
        static if (imported!"dmangos.clientversion".isWotlk)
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
    void auraRemovedBy(uint spell)
    {
        if (state !is null)
            if (auto aura = state.auras.find(spell))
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
            spells.lockOutSchool(school, lockMs);
        }
        if (spells.channelSpell !is null && isInterruptible(*spells.channelSpell))
        {
            const school = spells.channelSpell.casting.school;
            stopped = spells.channelSpell.id;
            spells.endChannel(true);
            spells.lockOutSchool(school, lockMs);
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
    package(dmangos.world) uint entryMap = uint.max; // where it was before going into an instance (uint.max: unknown)
    package MonoTime dungeonEntryAsked; // a dungeon's host was asked whether it may go in, then
    package(dmangos.world) ulong selectedGo;         // the game object `.gobject select` chose
    package(dmangos.world) Position entryPoint;      // ditto

    /// See `OnlinePlayer.instanceId`.
    @property uint instanceId() const
    {
        return instanceId_;
    }

    /// The group changed: the leader flag, and the health the players around see and are seen with.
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
            deliverUpdate(watcher, state.groupView(viewOf(watcher),
                context.groupViewerFaction(state.guid, state.values, watcher.state)));
        foreach (seen; map.seenBy(this))
            deliverUpdate(this, seen.state.groupView(viewOf(seen),
                context.groupViewerFaction(seen.state.guid, seen.state.values, state)));
        if (env.settings.allowTwoSideInteractionGroup)
            map.refreshReplicaGroupFactions(this);
    }


private:

    package(dmangos.world) void sendUpdate(const ref UpdateData update)
    {
        const packet = update.build();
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
    package(dmangos.world) void systemMessage(string text)
    {
        deliver(chatPacket(ChatType.CHAT_MSG_SYSTEM, Language.LANG_UNIVERSAL, 0, systemChatText(text)));
    }

    /// A system message in the colour `color`.
    package(dmangos.world) void colorSystemMessage(ChatColor color, string text)
    {
        systemMessage(systemChatText(text, color));
    }

    /// A system message in light red.
    package(dmangos.world) void redSystemMessage(string text)
    {
        colorSystemMessage(ChatColor.softRed, text);
    }

    /// A system message in green.
    package(dmangos.world) void greenSystemMessage(string text)
    {
        colorSystemMessage(ChatColor.green, text);
    }

    /// A system message in light blue.
    package(dmangos.world) void blueSystemMessage(string text)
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

    import dmangos.world.objects.updatefields : UNIT_FIELD_TARGET;

    /// The selected player on this map, oneself if nothing is selected; null (with an error message if
    /// `showError`) if the selection is not a player here.
    package(dmangos.world) Character selectedCharacter(bool showError)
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
    package(dmangos.world) Creature selectedCreature(bool showError)
    {
        const guid = state.values.get!UNIT_FIELD_TARGET;
        Creature creature;
        if (highGuidOf(guid) == HighGuid.unit)
            creature = cast(Creature) map.findObject(guid);
        if (creature is null && showError)
            redSystemMessage("Select a creature first.");
        return creature;
    }

    /// The character's inventory (its player's).
    package(dmangos.world) @property imported!"dmangos.world.character.inventory".Inventory inventory()
    {
        return state.inventory;
    }

    /**
     * Sends what the request changed and saves it; see the module documentation. One
     * update carries it all: new and changed items, then the player's fields that point at them, then
     * the items gone.
     */
    package(dmangos.world) void flushInventory(bool moneyChanged = false,
        const imported!"dmangos.world.data.database".InstanceChestRecord chest = imported!"dmangos.world.data.database".InstanceChestRecord.init,
        const imported!"dmangos.world.data.database".LootAwardKey award = imported!"dmangos.world.data.database".LootAwardKey.init, bool alreadySaved = false,
        const imported!"dmangos.world.data.database".InstanceCorpseRecord corpse = imported!"dmangos.world.data.database".InstanceCorpseRecord.init,
        const imported!"dmangos.world.data.database".PickpocketRecord pocket = imported!"dmangos.world.data.database".PickpocketRecord.init)
    {
        import dmangos.world.objects.updatefields : PLAYER_BYTES_2;

        if (inventory.equipmentChanged)
        {
            talents.refreshEquipSpells(); // their equip spells on or off
            talents.refreshEquipBoundPassives(); // the talents bound to a weapon or a shield
            state.refreshEquipmentStats(env.worldData);
        }
        if (inventory.justEquipped.length)
            itemUse.applyEquipCooldowns();
        // Quest objectives that count items, first: a quest they complete changes the log's fields, which go
        // out in the same update as the items.
        if (inventory.hasChanges)
            quests.itemsChanged();
        UpdateData update;
        inventory.writeUpdates(update);
        state.addChanges(update, Viewer.self);
        inventory.writeForgotten(update);
        if (update.blockCount)
            sendUpdate(update);
        const changes = inventory.takeChanges();
        flushPlayerChanges(false);
        if (chest.spawn)
            env.worldDatabase.saveChestAward(state.lowGuid, state.money.amount, state.values[PLAYER_BYTES_2], changes, chest);
        else if (corpse.spawn)
            env.worldDatabase.saveCorpseAward(state.lowGuid, state.money.amount, state.values[PLAYER_BYTES_2], changes, corpse);
        else if (pocket.spawn)
            env.worldDatabase.savePickpocketAward(state.lowGuid, state.money.amount, state.values[PLAYER_BYTES_2], changes,
                pocket);
        else if (award.token)
            env.worldDatabase.saveLootAward(award, 0, env.unixTime, state.money.amount, state.values[PLAYER_BYTES_2],
                changes);
        else if (!alreadySaved && (changes.length || moneyChanged))
            env.worldDatabase.saveInventory(state.lowGuid, state.money.amount, state.values[PLAYER_BYTES_2], changes);
        bags.mailItemsAway();
    }

    /**
     * Sends the player's changed fields to itself (unless `toSelf` is false: they were sent already),
     * and to each player who sees it the fields it may see: group mates and strangers see different
     * health values.
     */
    package(dmangos.world) void flushPlayerChanges(bool toSelf = true)
    {
        import dmangos.world.objects.updatefields : UNIT_FIELD_FACTIONTEMPLATE;

        UpdateData forSelf;
        if (toSelf && state.addChanges(forSelf, Viewer.self))
            sendUpdate(forSelf);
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
                built[view] = state.addChanges(update, view) ? update.build() : UpdatePacket.init;
                isBuilt[view] = true;
            }
            const packet = built[view];
            if (packet.body_.length)
            {
                imported!"dmangos.world.core.map".deliverBuilt(watcher, packet);
                if (const faction = context.groupViewerFaction(state.guid, state.values, watcher.state))
                    if (state.values.slotChanged(UNIT_FIELD_FACTIONTEMPLATE))
                        deliverUpdate(watcher, state.groupView(view, faction));
            }
        });
        if (!transferring)
            map.playerChanged(this); // nodes holding a replica of this player
        state.clearChanges();
    }

    /// The map the player is on.
    package(dmangos.world) @property Map map()
    in (state !is null)
    {
        return maps.map(state.mapId, instanceId_);
    }

    /// Milliseconds on the server's clock, as movement packets carry them.
    package(dmangos.world) uint serverTime()
    {
        return env.serverTime();
    }

    /// Seconds since the character entered the world.
    package(dmangos.world) uint secondsInWorld()
    {
        return cast(uint)(env.now() - enteredWorld).total!"seconds";
    }

    void sendSystemMessage(string text)
    {
        deliver(chatPacket(ChatType.CHAT_MSG_SYSTEM, Language.LANG_UNIVERSAL, 0, text));
    }

    /// A message in the middle of the screen.
    package(dmangos.world) void sendNotification(string text)
    {
        deliver(imported!"dmangos.protocol.worldstate".notification(text));
    }


    // -----------------------------------------------------------------------
    // The handler groups
    // -----------------------------------------------------------------------

    mixin CharacterLogin;
    mixin imported!"dmangos.world.character.records".SavedRecords;
    mixin InWorldHandlers;
    package(dmangos.world) GmAccess gmAccess;

    package(dmangos.world) void refreshGmAccess()
    {
        gmAccess = readGmAccess(env.worldDatabase, account.id);
    }

}

version (unittest)
{
    import core.time : MonoTime, msecs;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.combat.relations : PlayerFlagsPvP;
    import dmangos.world.objects.updatefields;

    private bool pvpFlagged(TestClient c)
    {
        return (c.session.character.state.values.get!UNIT_FIELD_FLAGS & UnitFlags.pvp) != 0;
    }
}

// The PvP flag (`dmangos.world.combat.pvp`). `/pvp`: on at once; off five minutes after it is turned off, not before.
unittest
{
    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(0, 0, 0));
    auto me = anduin.session.character;
    anduin.write(Opcode.CMSG_TOGGLE_PVP, null);
    assert(pvpFlagged(anduin) && me.pvp.hasPlayerFlag(PlayerFlagsPvP.desired));
    anduin.write(Opcode.CMSG_TOGGLE_PVP, [ubyte(0)]);
    assert(!me.pvp.hasPlayerFlag(PlayerFlagsPvP.desired) && pvpFlagged(anduin), "still flagged, for now");
    me.pvp.update(299_000);
    assert(pvpFlagged(anduin));
    me.pvp.update(1000);
    assert(!pvpFlagged(anduin), "five minutes on: off");
    // While wanted, the timer stands still.
    anduin.write(Opcode.CMSG_TOGGLE_PVP, [ubyte(1)]);
    me.pvp.update(600_000);
    assert(pvpFlagged(anduin));
}

// The other side's land and capital flag a visitor on any realm; his own never does. The free-for-all arena.
unittest
{
    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.config.gameType = 0; // a normal realm
    auto thrall = loggedIn(context, db, 9, "Thrall", Position(0, 0, 0), AccountLevel.player, raceOrc);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(10, 0, 0));
    thrall.session.character.explorer.updateZone(zoneStormwind, zoneStormwind);
    assert(pvpFlagged(thrall), "an orc in Stormwind");
    anduin.session.character.explorer.updateZone(zoneStormwind, zoneStormwind);
    assert(!pvpFlagged(anduin), "a human at home");
    thrall.session.character.explorer.updateZone(zoneElwynn, zoneElwynn);
    thrall.session.character.pvp.update(300_000);
    assert(pvpFlagged(thrall), "Alliance land flags him on a normal realm too");
    thrall.session.character.explorer.updateZone(zoneStranglethorn, zoneStranglethorn);
    thrall.session.character.pvp.update(300_000);
    assert(!pvpFlagged(thrall), "contested land on a normal realm: off after five minutes");

    auto me = anduin.session.character;
    me.explorer.updateZone(zoneStranglethorn, areaGurubashiArena);
    assert(me.pvp.isFreeForAll);
    me.explorer.updateArea(zoneStranglethorn);
    assert(!me.pvp.isFreeForAll, "out of the arena");
}

// A hit between players: the attacker of a flagged player is flagged and contested; an unflagged one
// cannot be attacked at all.
unittest
{
    import dmangos.world.combat.relations : canAttack;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto thrall = loggedIn(context, db, 9, "Thrall", Position(0, 0, 0), AccountLevel.player, raceOrc);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(2, 0, 0));
    auto orc = thrall.session.character, human = anduin.session.character;
    assert(!canAttack(orc.melee.relatingNow(), human.melee.relatingNow(), context.client), "not flagged: not a target");
    anduin.write(Opcode.CMSG_TOGGLE_PVP, null);
    assert(canAttack(orc.melee.relatingNow(), human.melee.relatingNow(), context.client), "flagged: a target");
    assert(!pvpFlagged(thrall));
    human.pvp.pvpHitBy(orc, orc.pvp.isPvP);
    assert(pvpFlagged(thrall) && orc.pvp.isPvPContested, "the attacker: flagged and contested");
    orc.pvp.update(29_000);
    assert(orc.pvp.isPvPContested, "while in PvP combat it stays");
    orc.pvp.pvpLeftCombat();
    orc.pvp.update(30_000);
    assert(!orc.pvp.isPvPContested && pvpFlagged(thrall), "30 s out of combat: not contested; flagged 5 minutes");
}

/// Mixed-faction groups see the ally template and cannot attack each other after grouping.
unittest
{
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.objects.updatefields : UNIT_FIELD_FACTIONTEMPLATE;

    auto db = newDatabase();
    auto context = newCreationContext(db, (ref WorldConfig settings) { settings.allowTwoSideInteractionGroup = true; });
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(0, 0, 0), AccountLevel.player);
    auto thrall = loggedIn(context, db, 9, "Thrall", Position(2, 0, 0), AccountLevel.player, raceOrc);
    auto ally = anduin.session.character, horde = thrall.session.character;
    enum uint original = 2, friendly = 1;
    horde.state.values.set!UNIT_FIELD_FACTIONTEMPLATE(original);
    ally.state.values.set!UNIT_FIELD_FACTIONTEMPLATE(friendly);
    anduin.read();
    auto group = context.groups.newGroup();
    assert(group.addLeaderInvite(ally.state.guid, "Anduin"));
    group.create();
    assert(group.addMember(horde.state.guid, "Thrall"));
    ClientView viewed;
    foreach (packet; anduin.read())
        if (packet.opcode == Opcode.SMSG_UPDATE_OBJECT || packet.opcode == Opcode.SMSG_COMPRESSED_UPDATE_OBJECT)
            viewed.apply(packet.opcode, packet.body_);
    assert(viewed.fields[horde.state.guid][UNIT_FIELD_FACTIONTEMPLATE] == friendly);
    assert(horde.state.values.get!UNIT_FIELD_FACTIONTEMPLATE == original);
    thrall.write(Opcode.CMSG_TOGGLE_PVP, null);
    anduin.write(Opcode.CMSG_ATTACKSWING, ClientGuid(horde.state.guid));
    assert(ally.melee.attacking == 0 && ally.spells.enemyPlayer(horde.state.guid) is null);
    group.disband();
    foreach (packet; anduin.read())
        if (packet.opcode == Opcode.SMSG_UPDATE_OBJECT || packet.opcode == Opcode.SMSG_COMPRESSED_UPDATE_OBJECT)
            viewed.apply(packet.opcode, packet.body_);
    assert(viewed.fields[horde.state.guid][UNIT_FIELD_FACTIONTEMPLATE] == original);
    assert(ally.spells.enemyPlayer(horde.state.guid) is horde);
}

// Healing a flagged player flags the healer, though neither is fighting (it needed the flagged one in combat).
unittest
{
    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(0, 0, 0));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(2, 0, 0));
    anduin.write(Opcode.CMSG_TOGGLE_PVP, null);
    assert(pvpFlagged(anduin) && !pvpFlagged(jaina) && !anduin.session.character.melee.inCombat);
    jaina.session.character.pvp.pvpAssisted(anduin.session.character);
    assert(pvpFlagged(jaina));
}

// Honor (`dmangos.world.combat.honor`): a kill of an enemy player, its credit and the fields; kept over a save.
unittest
{
    import std.algorithm.iteration : filter;
    import std.array : array;
    import dmangos.bytes : ByteReader;
    import dmangos.world.combat.honor : HonorType;
    import dmangos.world.combat.pvp : spellHonorlessTarget;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto thrall = loggedIn(context, db, 9, "Thrall", Position(0, 0, 0), AccountLevel.player, raceOrc, 0, 20);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(2, 0, 0), AccountLevel.player, raceHuman, 0, 20);
    auto orc = thrall.session.character, human = anduin.session.character;
    thrall.read();

    // Level 20 on level 20, no ranks (as rank 1): 24 at 19 by 41/24 a tenth up, 25.3: 25.
    orc.honor.playerKilledByMe(human);
    auto credit = thrall.read().filter!(p => p.opcode == Opcode.SMSG_PVP_CREDIT).array;
    assert(credit.length == 1);
    auto r = ByteReader(credit[0].body_);
    assert(r.read!uint == 25 && r.read!ulong == human.state.guid);
    ref const v = orc.state.values;
    assert((v.get!PLAYER_FIELD_SESSION_KILLS & 0xFFFF) == 1 && v.get!PLAYER_FIELD_LIFETIME_HONORBALE_KILLS == 1);
    assert(v.get!PLAYER_FIELD_THIS_WEEK_CONTRIBUTION == 25 && v.get!PLAYER_FIELD_THIS_WEEK_KILLS == 1);

    // The second kill of the same victim the same day is worth a tenth less.
    orc.honor.playerKilledByMe(human);
    r = ByteReader(thrall.read().filter!(p => p.opcode == Opcode.SMSG_PVP_CREDIT).array[0].body_);
    assert(r.read!uint == 22, "90% of 25: 22.5");

    // None for an Honorless Target, one of one's own side, or one grey to the killer.
    if (const spell = context.worldData.spells.spell(spellHonorlessTarget))
    {
        human.spells.castSpell(spell, SpellTargets(TargetFlags.self, 0), true, 0);
        orc.honor.playerKilledByMe(human);
        assert(!thrall.read().canFind!(p => p.opcode == Opcode.SMSG_PVP_CREDIT), "honorless");
    }
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(4, 0, 0), AccountLevel.player, raceHuman, 0, 20);
    anduin.read();
    human.honor.playerKilledByMe(jaina.session.character);
    assert(!anduin.read().canFind!(p => p.opcode == Opcode.SMSG_PVP_CREDIT), "one's own side");

    // Saved and loaded again: the same.
    orc.honor.save();
    context.settleWrites();
    assert(db.honorRows[9].points.length == 2 && db.honorRows[9].points[0].type == HonorType.honorable);
    orc.honor.load();
    assert(orc.state.values.get!PLAYER_FIELD_LIFETIME_HONORBALE_KILLS == 2);
    assert(orc.state.values.get!PLAYER_FIELD_THIS_WEEK_CONTRIBUTION == 47); // 25 + 22.5
}

// What ranks bring (`dmangos.world.combat.honor`): the rank from rank points, the highest kept, a vendor's
// discount, the halls.
unittest
{
    import dmangos.world.character.teleport : AreaLockStatus;
    import dmangos.world.data.worlddata : AreaTriggerTeleport;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(0, 0, 0));
    auto me = anduin.session.character;
    me.honor.honorStored.storedRating = 5000; // rank 7: Sergeant, visual rank 3
    me.honor.update();
    assert(me.honor.honorRank.rank == 7 && me.honor.honorRank.visualRank == 3);
    assert(me.state.values.getByte!PLAYER_BYTES_3(3) == 7 && me.state.highestHonorRank == 7);
    me.honor.honorStored.storedRating = 1000; // down to Private: the highest stays
    me.honor.update();
    assert(me.honor.honorRank.rank == 5 && me.state.highestHonorRank == 7);

    // Sergeant (visual 3): 10% off at a vendor friendly to the Alliance (template 11, Stormwind).
    {
        import dmangos.dbc : buildDbc;
        import dmangos.world.data.clientdata : factionTemplateFormat;

        enum uint players = 1, alliance = 2, monsters = 8;
        const humans = me.state.values.get!UNIT_FIELD_FACTIONTEMPLATE;
        context.client.factionTemplates = typeof(context.client.factionTemplates).parse(buildDbc(factionTemplateFormat,
            [[humans, 1, 0, players | alliance, alliance, monsters, 0, 0, 0, 0, 0, 0, 0, 0],
            [11u, 11, 0, alliance, alliance, monsters, 0, 0, 0, 0, 0, 0, 0, 0]]), "FactionTemplate.dbc");
    }
    me.honor.honorStored.storedRating = 5000;
    me.honor.update();
    assert(me.reputations.buyPriceDiscount(11) < 0.95f);
    me.honor.honorStored.storedRating = 1000; // Private: no rank discount
    me.honor.update();
    assert(me.reputations.buyPriceDiscount(11) > 0.95f);

    // The Hall of Champions takes a visual rank of 6.
    AreaTriggerTeleport hall;
    hall.id = 2532;
    hall.targetMap = 0;
    uint requirement;
    const mapEntry = context.client.maps.lookup(0);
    assert(me.travel.lockStatus(hall, mapEntry, requirement) == AreaLockStatus.pvpRank);
    me.honor.honorStored.storedRating = 25_000; // rank 11: visual 7
    me.honor.update();
    assert(me.travel.lockStatus(hall, mapEntry, requirement) == AreaLockStatus.ok);
}

// Skinning: a looted beast with a skin is skinnable; the skin is its skinner's loot, and then the corpse goes.
unittest
{
    import core.time : MonoTime, msecs, seconds;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.character.loot : lootRow, LootStore, LootStores;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellCastResult;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    context.worldData.loot = LootStores.create();
    context.worldData.loot.skinning.add(200, lootRow(itemJerky, 100, 0, 1, 1, 0));
    auto t = context.worldData.creatureTemplates.edit(creatureInnkeeper);
    t.lootId = 0;
    t.minLootGold = t.maxLootGold = 0;
    t.skinningLootId = 200;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    anduin.read();
    auto victim = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    victim.values.set!UNIT_FIELD_LEVEL(1u);
    auto me = anduin.session.character;
    assert(me.spells.checkSkinning(victim.guid) == SpellCastResult.targetNotDead);
    victim.values.set!UNIT_FIELD_HEALTH(0u);
    me.looting.prepareBodyLoot(victim);
    assert(victim.skinnable, "nothing to loot, a skin to take: skinnable at once");
    assert(me.spells.checkSkinning(victim.guid) == SpellCastResult.lowCastLevel, "a level 1 creature asks for skill 1");
    me.state.setSkill(393, 1, 75);
    assert(me.spells.checkSkinning(victim.guid) == SpellCastResult.ok);
    me.spells.skinCreature(victim.guid);
    assert(!victim.skinnable && victim.loot !is null && victim.skinned);
    assert(me.spells.checkSkinning(victim.guid) == SpellCastResult.targetUnskinnable, "once only");
    bool shown;
    foreach (p; anduin.read())
        shown = shown || p.opcode == Opcode.SMSG_LOOT_RESPONSE;
    assert(shown, "the skin, shown as loot");
}

// Pickpocketing: a living creature's pockets, once; emptied, nothing until they fill again.
unittest
{
    import core.time : MonoTime;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.character.loot : lootRow, LootStore, LootStores;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.worldData.loot = LootStores.create();
    context.worldData.loot.pickpocketing.add(300, lootRow(itemJerky, 100, 0, 1, 1, 0));
    context.worldData.creatureTemplates.edit(creatureInnkeeper).pickpocketLootId = 300;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    anduin.read();
    auto victim = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    auto me = anduin.session.character;
    me.spells.pickPocket(victim.guid);
    assert(victim.loot !is null && victim.loot.items.length == 1);
    bool response(ubyte expectedError)
    {
        foreach (p; anduin.read())
            if (p.opcode == Opcode.SMSG_LOOT_RESPONSE)
                return expectedError == 0 ? p.body_.length > 10 : p.body_[9] == expectedError;
        return false;
    }
    assert(response(0), "its pockets, shown");
    victim.loot.lootedForAll(); // all taken
    me.spells.pickPocket(victim.guid);
    assert(response(15), "already picked");
    victim.pocketsRestockAt = context.unixTime - 1;
    me.spells.pickPocket(victim.guid);
    assert(response(0) && !victim.pocketsEmptied, "full again after the restock delay");
}

// A replacement worker can reopen picked pockets and keeps the restock deadline after the last claim.
unittest
{
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.character.loot : lootRow;
    import dmangos.world.character.loothandlers : ClientLootSlot;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields : UNIT_FIELD_LEVEL;

    auto db = newDatabase();
    auto worker(ushort id)
    {
        auto node = newCreationContext(db, (ref config) { config.cluster.nodeId = id; });
        node.next.item = id * 1000;
        node.worldData.loot.pickpocketing.add(300, lootRow(itemJerky, 100, 0, 1, 1, 0));
        node.worldData.loot.pickpocketing.add(300, lootRow(itemSword, 100, 0, 1, 1, 0));
        node.worldData.creatureTemplates.edit(creatureInnkeeper).pickpocketLootId = 300;
        return node;
    }

    const guid = makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn);
    const position = Position(-8949.95f, -132.49f, 83.53f, 1.97f);
    auto original = worker(1);
    auto first = loggedIn(original, db, 7, "Anduin", position);
    auto creature = original.map(0).creatureAt(guid);
    creature.values.set!UNIT_FIELD_LEVEL(1u);
    first.session.character.spells.pickPocket(guid);
    assert(creature.loot.gold == 0 && creature.loot.items.length == 2);
    const firstSlot = creature.loot.items[0].slot;
    const remainingSlot = creature.loot.items[1].slot;
    first.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, ClientLootSlot(firstSlot));
    assert(db.itemRows.length == 1 && db.loadPickpocket(0, innkeeperSpawn).restockAt == 0);

    auto replacement = worker(2);
    auto second = loggedIn(replacement, db, 7, "Anduin", position);
    second.session.character.spells.pickPocket(guid);
    auto restored = replacement.map(0).creatureAt(guid);
    assert(restored.loot.items[0].allowed.length == 0 && 7 in restored.loot.items[1].allowed);
    second.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, ClientLootSlot(firstSlot));
    assert(db.itemRows.length == 1);
    second.session.character.spells.pickPocket(guid);
    second.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, ClientLootSlot(remainingSlot));
    assert(db.itemRows.length == 2);
    const restockAt = db.loadPickpocket(0, innkeeperSpawn).restockAt;
    assert(restockAt > replacement.unixTime);

    auto restarted = worker(3);
    auto third = loggedIn(restarted, db, 7, "Anduin", position);
    third.session.character.spells.pickPocket(guid);
    auto emptied = restarted.map(0).creatureAt(guid);
    assert(emptied.pocketsEmptied && emptied.pocketsRestockAt == restockAt);
    emptied.values.set!UNIT_FIELD_HEALTH(0u);
    restarted.map(0).creatureDeath(emptied);
    restarted.update(restarted.clock());
    assert(!db.loadPickpocket(0, innkeeperSpawn).spawn, "a new lifetime starts with fresh pockets");
}

// A random property: a new item gets one of its template's, with the property's enchantment, which counts worn.
unittest
{
    import dmangos.world.character.enchantments : EnchantmentEffect, EnchantmentType, RandomEnchantment;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.character.stats : Stat;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.worldData.items.edit(itemShirt).randomProperty = 1000;
    context.worldData.randomProperties[1000] = [RandomEnchantment(55, 100)];
    context.worldData.propertyEnchantments[55] = [777, 0, 0];
    context.worldData.enchantmentEffects[777] = [EnchantmentEffect(EnchantmentType.stat, 5, 7), EnchantmentEffect.init,
        EnchantmentEffect.init]; // +5 stamina
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    auto me = cast() anduin.session.state;
    const before = me.stats.stats[Stat.stamina];
    auto shirt = me.inventory.create(itemShirt, 1);
    assert(shirt.values[ITEM_FIELD_RANDOM_PROPERTIES_ID] == 55 && shirt.enchantment(3) == 777, "of the property");
    me.inventory.equip(4, shirt); // the shirt slot (taking the place of what was there)
    me.refreshEquipmentStats(context.worldData);
    assert(me.stats.stats[Stat.stamina] >= before + 5 - 0.01f, "its enchantment's stamina counts");
}

// Enchanting: a permanent enchantment stays; a temporary one counts while it lasts, then goes.
unittest
{
    import core.time : minutes, seconds;
    import dmangos.world.character.enchantments : EnchantmentEffect, EnchantmentType;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.stats : Stat;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.worldData.enchantmentEffects[900] = [EnchantmentEffect(EnchantmentType.stat, 3, 4), EnchantmentEffect.init,
        EnchantmentEffect.init]; // +3 strength
    context.worldData.enchantmentEffects[901] = [EnchantmentEffect(EnchantmentType.stat, 2, 7), EnchantmentEffect.init,
        EnchantmentEffect.init]; // +2 stamina
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    auto me = anduin.session.character;
    auto shirt = me.state.inventory.create(itemShirt, 1);
    me.state.inventory.equip(4, shirt);
    me.flushInventory();
    const strength = me.state.stats.stats[Stat.strength], stamina = me.state.stats.stats[Stat.stamina];

    me.enchanting.enchantItem(shirt.fullGuid, 900, false, 0);
    assert(shirt.enchantment(0) == 900 && me.state.stats.stats[Stat.strength] == strength + 3, "permanent, counted");
    me.enchanting.enchantItem(shirt.fullGuid, 901, true, 600);
    assert(shirt.enchantment(1) == 901 && me.state.stats.stats[Stat.stamina] == stamina + 2, "temporary, counted");
    bool timeSent;
    foreach (p; anduin.read())
        timeSent = timeSent || p.opcode == Opcode.SMSG_ITEM_ENCHANT_TIME_UPDATE;
    assert(timeSent, "the client is told how long it lasts");
    me.enchanting.update(9.minutes);
    assert(shirt.enchantment(1) == 901 && shirt.values.get!ITEM_FIELD_ENCHANTMENT(4) < 600_000, "running down, saved");
    me.enchanting.update(61.seconds);
    assert(shirt.enchantment(1) == 0 && me.state.stats.stats[Stat.stamina] == stamina, "gone when its time is up");
    assert(shirt.enchantment(0) == 900, "the permanent one stays");
}

// Resurrection sickness: none below level 11; a minute a level from 11, the spell's full time from 20.
unittest
{
    import core.time : minutes;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells : SpellEffect, SpellInfo;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.worldData.spells.byId[15007] = SpellInfo(15007);
    with (context.worldData.spells.edit(15007))
    {
        effect[0] = SpellEffect.applyAura;
        casting.applyAuraName[0] = AuraType.dummy; // a dummy aura
        implicitTargetA[0] = ImplicitTarget.caster; // the caster
    }
    uint minutesOf(uint level)
    {
        auto c = loggedIn(context, db, 7 + level, "Sick", Position(-8949.95f, -132.49f, 83.53f),
            AccountLevel.player, 1, 0, level);
        c.read();
        auto me = c.session.character;
        me.death.applyResurrectionSickness();
        auto aura = me.state.auras.find(15007);
        return aura is null ? 0 : cast(uint)(aura.maxDuration / 60_000);
    }
    assert(minutesOf(10) == 0, "too low to be sick");
    assert(minutesOf(11) == 1 && minutesOf(15) == 5, "a minute a level from 11");
}

// A quest of a game event is given only while the event is on.
unittest
{
    import dmangos.world.events.gameevents : GameEvent, ScheduleType;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.character.quests : Quest;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    Quest q;
    q.id = 7000;
    context.worldData.questGameEvents[7000] = [9];
    const now = context.unixTime;
    context.calendar.gameEvents.events[9] = GameEvent(9, ScheduleType.date, now + 3600, now + 7200, 1440, 60);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    auto me = anduin.session.character;
    ushort[] started, stopped;
    context.calendar.gameEvents.update(now, started, stopped);
    assert(!me.quests.inSeason(q), "out of season");
    context.calendar.gameEvents.events[9].start = now - 60;
    context.calendar.gameEvents.update(now, started, stopped);
    assert(me.quests.inSeason(q), "in season");
    Quest other;
    other.id = 7001;
    assert(me.quests.inSeason(other), "a quest of no event is always given");
}

/// Resurrection by another player: the dead are offered it, and accepting brings them back with the spell's share.
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteWriter;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : DeathState, Player;
    import dmangos.world.spells.casting : ImplicitTarget;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.combat.unit : Blow, UnitRef;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8947, -132.49f, 83.53f));
    anduin.read();
    jaina.read();
    auto her = cast(Player) jaina.session.state;
    jaina.session.character.sufferDamage(UnitRef.init, 1_000_000, Blow.spell());
    assert(her.deathState != DeathState.alive);
    jaina.read();

    enum uint resurrection = 97100;
    context.worldData.spells.byId[resurrection] = testSpell(resurrection, 18, ImplicitTarget.friend, 35);
    anduin.session.character.spells.castTriggeredAt(resurrection, her.guid);
    assert(opcodesOf(jaina.read()).canFind(Opcode.SMSG_RESURRECT_REQUEST), "offered");

    ByteWriter w;
    w.put(anduin.session.state.guid);
    w.put(ubyte(1));
    jaina.write(Opcode.CMSG_RESURRECT_RESPONSE, w.data);
    assert(her.deathState == DeathState.alive, "back");
    const most = her.values.get!UNIT_FIELD_MAXHEALTH;
    assert(her.values.get!UNIT_FIELD_HEALTH == most * 35 / 100, "with a third of its health");
}

/// A Soulstone: dying with its aura, the player is offered its way back, and uses it.
unittest
{
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : DeathState, Player;
    import dmangos.world.spells.casting : ImplicitTarget;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.combat.unit : Blow, UnitRef;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    auto me = cast(Player) anduin.session.state;
    enum uint soulstone = 20707, rise = 3026;
    context.worldData.spells.byId[soulstone] = testSpell(soulstone, 6, ImplicitTarget.caster, 0);
    context.worldData.spells.edit(soulstone).casting.applyAuraName[0] = AuraType.dummy;
    context.worldData.spells.byId[rise] = testSpell(rise, 94, ImplicitTarget.caster, 20);
    anduin.session.character.auras.add(makeAura(soulstone in context.worldData.spells.byId, me.guid, 1, -1, true, [0, 0, 0]));

    anduin.session.character.sufferDamage(UnitRef.init, 1_000_000, Blow.spell());
    assert(me.deathState != DeathState.alive && me.values.get!PLAYER_SELF_RES_SPELL == rise, "offered its way back");
    anduin.read();
    anduin.write(Opcode.CMSG_SELF_RES, null);
    assert(me.deathState == DeathState.alive && me.values.get!PLAYER_SELF_RES_SPELL == 0);
    assert(me.values.get!UNIT_FIELD_HEALTH == me.values.get!UNIT_FIELD_MAXHEALTH * 20 / 100, "with a fifth of its health");
}

// The real data's (docs/FORMULAS.md; the other rules' are in `dmangos.world.tests.realrules_world`).
/// Skinning: a creature of level 10 or less asks for skill 1, of level 15 for 50, of level 25 for 125 (5 a level).
unittest
{
    import dmangos.world.tests.realspelltests : haveRealData, RealWorld;
    import dmangos.world.character.player : Player;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellCastResult;
    import dmangos.world.objects.updatefields;

    if (!haveRealData())
        return;
    auto w = RealWorld.make();
    auto hunter = w.character(1, "Rexxar", cast(ubyte) 1, 60, []);
    auto me = hunter.session.character;
    auto player = cast(Player) hunter.session.state;
    enum uint mountainBoar = 1190, skinning = 393;
    auto boar = cast(Creature) w.context.map(0).findObject(w.enemy(hunter, mountainBoar));
    assert(boar.template_.skinningLootId, "the boar has a skin");
    boar.values.set!UNIT_FIELD_HEALTH(0u);
    boar.loot = null;
    boar.values.set!UNIT_FIELD_FLAGS(boar.values.get!UNIT_FIELD_FLAGS | Creature.unitFlagSkinnable);
    void needs(uint level, ushort skill)
    {
        boar.values.set!UNIT_FIELD_LEVEL(level);
        player.setSkill(skinning, cast(ushort)(skill - 1), 300);
        assert(me.spells.checkSkinning(boar.guid) == SpellCastResult.lowCastLevel, "one short");
        player.setSkill(skinning, skill, 300);
        assert(me.spells.checkSkinning(boar.guid) == SpellCastResult.ok);
    }
    needs(10, 1);
    needs(15, 50);
    needs(20, 100);
    needs(25, 125);
    needs(60, 300);
}

/// Fishing: a fish that got away raises no skill (in Stormwind, -20 in `skill_fishing_base_level`, skill 1 lands a
/// quarter of its fish).
unittest
{
    import dmangos.world.objects.gameobject : GameObject, GameObjectSpawn;

    import dmangos.world.tests.realspelltests : haveRealData, RealWorld;
    import dmangos.world.character.player : Player;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellCastResult;
    import dmangos.world.objects.updatefields;

    if (!haveRealData())
        return;
    auto w = RealWorld.make();
    auto angler = w.character(1, "Nat", cast(ubyte) 1, 60, []);
    auto me = angler.session.character;
    auto player = cast(Player) angler.session.state;
    enum uint fishing = 356, bobberEntry = 35591;
    const t = bobberEntry in w.context.worldData.gameObjectTemplates;
    assert(t !is null, "the fishing bobber");
    auto map = w.context.map(0);
    int escaped, caught;
    foreach (i; 0 .. 60)
    {
        player.setSkill(fishing, 1, 75);
        GameObjectSpawn spawn = {guid: w.context.nextTemporaryCounter(), entry: bobberEntry, map: 0,
            x: player.position.x + 5, y: player.position.y, z: player.position.z, respawnSeconds: -1};
        auto go = new GameObject(spawn, t);
        go.owner = player.guid;
        map.addObject(go);
        me.spells.bobber = go.guid;
        me.spells.bobberAge = me.spells.bobberBite = 0;
        me.spells.bobberGone = 5000;
        me.spells.bobberLooted = false;
        angler.read();
        me.spells.useBobber(go);
        bool gotAway;
        foreach (p; angler.read())
            gotAway = gotAway || p.opcode == Opcode.SMSG_FISH_ESCAPED;
        if (gotAway)
        {
            ++escaped;
            assert(player.skillValue(fishing)[0] == 1, "no skill from a fish that got away");
        }
        else
            ++caught;
        me.spells.removeBobber();
    }
    assert(escaped > 0 && caught > 0, "some of each");
}

/**
 * A two-hander put on by the server with no room for the off hand: the off hand comes off and is mailed to the
 * player (`AutoUnequipOffhandIfNeed`), its row the letter's. (The player's own moves never get there: a two-hander
 * with no room for the off hand is refused first, as CMaNGOS's `CanEquipItem` refuses it.)
 */
unittest
{
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.character.inventory : ItemRecord;
    import dmangos.world.core.defines : equipmentSlotMainhand, equipmentSlotOffhand, inventorySlotBag0;
    import dmangos.world.character.inventory : itemPos;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.character.player : CharacterData;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.data.worlddata : ItemTemplate;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint itemBuckler = 2129;
    ItemTemplate buckler = cast() context.worldData.items[itemShirt];
    buckler.entry = itemBuckler;
    buckler.itemClass = 4;
    buckler.subClass = 6;
    buckler.inventoryType = 14; // a shield
    context.worldData.items[itemBuckler] = buckler;
    context.worldData.serverStrings[706] = "This item(s) has problems with equipping/storing to inventory.";
    void setup(ref CharacterData c)
    {
        c.items = [ItemRecord(0, equipmentSlotOffhand, 501, itemBuckler, 0, 0, 1, 0, "", 0, "", 0, 0)];
        foreach (ubyte s; 23 .. 39) // the backpack full
            c.items ~= ItemRecord(0, s, 503 + s, itemHearthstone, 0, 0, 1, 0, "", 0, "", 0, 0);
    }

    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player,
        raceHuman, 0, 1, &setup);
    anduin.read();
    enum ubyte bag0 = inventorySlotBag0;
    auto me = anduin.session.character;
    auto inventory = me.state.inventory;
    assert(inventory.equipped(equipmentSlotOffhand).guid == 501);

    // A staff put in the main hand: the buckler has no room.
    auto staff = inventory.equipNew(itemPos(bag0, equipmentSlotMainhand), itemStaff);
    inventory.autoUnequipOffhand();
    me.flushInventory();
    anduin.read();
    assert(inventory.equipped(equipmentSlotMainhand) is staff);
    assert(inventory.equipped(equipmentSlotOffhand) is null, "the off hand came off");
    assert(inventory.byGuid(makeGuid(HighGuid.item, 501)) is null && inventory.toMail.length == 0);
    assert(db.mails.length == 1, "a letter");
    const mail = db.mails.byValue.front;
    assert(mail.receiver == 7 && mail.sender == 7 && mail.items == [imported!"dmangos.world.data.database".MailItem(501, itemBuckler)]);
    assert(mail.subject == "This item(s) has problems with equipping/storing to inventory." && mail.stationery == 61);
    assert(mail.deliverTime <= context.unixTime, "at once");
    assert(!db.looseItem(501).isNull && db.looseItem(501).get.entry == itemBuckler, "its row the letter's");
}

/// Clean moves keep timer progress, chat limits and temporary session settings.
unittest
{
    import core.time : msecs;
    import std.algorithm.searching : canFind;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.character.player : PlayerFlags, RestType;
    import dmangos.world.tests.testclient : TestPlayerRelay, bodyOf, loggedIn, newCreationContext, newDatabase, say;

    void floodProtection(ref WorldConfig config)
    {
        config.floodLines = 2;
        config.floodSeconds = 20;
        config.floodMessage = true;
    }

    auto db = newDatabase();
    auto first = newCreationContext(db, &floodProtection), second = newCreationContext(db, &floodProtection);
    auto relay = new TestPlayerRelay(first, second);
    auto client = loggedIn(first, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    client.say("One");
    client.say("Two");
    client.read();
    auto previous = client.session.character;
    const floodUntil = previous.chat.floodTime, countedAt = first.unixTime - 6;
    assert(previous.chat.floodLines == 2);
    previous.regenTimer.elapsed = 1500.msecs;
    previous.restTimer.elapsed = 800.msecs;
    previous.explorer.zoneTimer.elapsed = 400.msecs;
    previous.state.setRestType(RestType.city, countedAt);
    previous.explorer.zoneUpdatePending = true;
    previous.explorer.pendingZone = 1519;
    previous.gmSession.triggerpassCheat = true;
    previous.gmSession.godModeCheat = true;
    previous.gmSession.allowedWhispers[8] = true;
    previous.state.gmTagOn = true; // `.gm on`, `.invisible`
    previous.state.setFlag(PlayerFlags.gm, true);
    previous.state.gmInvisible = true;

    previous.migrateTo(second.nodeId);
    assert(relay.remote !is null && client.session.character is null);
    const current = relay.remote.character;
    assert(current.regenTimer.elapsed == 1500.msecs && current.restTimer.elapsed == 800.msecs);
    assert(current.state.restType == RestType.city && current.state.restCountedAt == countedAt);
    assert(current.explorer.zoneTimer.elapsed == 400.msecs && current.explorer.zoneUpdatePending && current.explorer.pendingZone == 1519);
    assert(current.gmSession.triggerpassCheat && current.gmSession.godModeCheat && !current.gmSession.powerCheat && 8 in current.gmSession.allowedWhispers);
    assert(current.state.gmTagOn && current.state.hasFlag(PlayerFlags.gm) && current.state.gmInvisible);
    assert(current.chat.floodLines == 2 && current.chat.floodTime == floodUntil);

    client.read();
    client.say("Three");
    const rejection = bodyOf(client.read(), Opcode.SMSG_MESSAGECHAT);
    assert(canFind(rejection, cast(const(ubyte)[]) "serverside flood protection"));
}

/// A database that takes none of the writes (stalled) stops a move to another node before it does anything: nothing
/// is saved, ended or dismissed, and the player stays. One that takes them, however slowly, does not hold the move:
/// the state goes at once with the number of the newest write queued, which the next node waits for.
unittest
{
    import dmangos.world.tests.testclient : TestPlayerRelay, loggedIn, newCreationContext, newDatabase;
    import dmangos.world.core.writebehind : WriteBehind, Writer;

    auto db = newDatabase();
    auto first = newCreationContext(db), second = newCreationContext(db);
    auto relay = new TestPlayerRelay(first, second);
    auto client = loggedIn(first, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto writer = new Writer(db, null, false); // not started: what is queued waits, as for a database away
    scope (exit)
        writer.stop();
    first.writer = writer;
    first.database = new WriteBehind(db, writer, null);
    first.database.setMuteTime(1, 5); // one write waiting
    bool stalled = true;
    first.cluster.writesStalled = () => stalled;
    const queued = writer.statistics.waiting;
    auto staying = client.session.character;

    assert(!staying.migrateTo(second.nodeId), "the database is stalled: the move does not go on");
    assert(relay.remote is null && client.session.character is staying && staying.state !is null);
    assert(writer.statistics.waiting == queued, "nothing of the move was done: not even its saves were queued");

    stalled = false;
    assert(staying.migrateTo(second.nodeId), "the database takes writes: the move goes on without waiting for them");
    assert(client.session.character is null && relay.remote is null, "left here; held there for its saves");
    assert(writer.statistics.waiting > queued, "the player's saves are queued, not written");
    const writes = Character.migrationWrites(relay.lastState);
    assert(writes.writer == first.nodeId && writes.mark == writer.mark, "the next node waits for every write queued");
    assert(writes.incarnation == first.incarnation, "its writer's process, not whatever runs on its node later");
    assert(!relay.arriveHeld());
    writer.start();
    foreach (_; 0 .. 200)
        if (!writer.writtenThrough(writes.mark))
            imported!"core.thread".Thread.sleep(imported!"core.time".msecs(10));
    assert(relay.arriveHeld() && relay.remote.character !is null, "its saves written, it arrives");
}

/// A database read that fails as a player arrives from another node lets the account go, not a half-made session
/// holding it; one that fails once it is in the world sends it away without saving over the records it lacks.
unittest
{
    import dmangos.mysql : DatabaseException;
    import dmangos.world.core.context : PlayerRelay;
    import dmangos.world.data.database : AuraRecord, WorldDatabase;
    import dmangos.world.character.player : CharacterData;
    import dmangos.world.session : WorldSession;
    import dmangos.world.tests.testclient : loggedIn, newCreationContext, newDatabase;
    import std.typecons : AutoImplement, Nullable;

    static final class Capturing : PlayerRelay
    {
        const(ubyte)[] state;
        size_t lefts;
        void toHome(ushort, uint, ushort, const(ubyte)[]) {}
        void toOwner(ushort, uint, ushort, const(ubyte)[]) {}
        void disconnect(ushort, uint) {}
        void migrate(ushort, uint, const(ubyte)[] state) { this.state = state.idup; }
        void left(ushort, uint, bool) { ++lefts; }
        void moved(ushort, uint, ushort) {}
        void remoteDone(uint) {}
    }

    static abstract class Failing : WorldDatabase
    {
        WorldDatabase inner;
        bool character, auras;

        this(WorldDatabase inner) { this.inner = inner; }

        override Nullable!CharacterData loadCharacter(uint guid)
        {
            if (character)
                throw new DatabaseException("Lost connection to server during query");
            return inner.loadCharacter(guid);
        }

        override AuraRecord[] loadAuras(uint player)
        {
            if (auras)
                throw new DatabaseException("Lost connection to server during query");
            return inner.loadAuras(player);
        }
    }

    enum string forward(C, alias method) = "return inner." ~ __traits(identifier, method) ~ "(args);";
    alias Breaking = AutoImplement!(Failing, forward);
    foreach (inWorld; [false, true])
    {
        auto db = newDatabase();
        auto first = newCreationContext(db), second = newCreationContext(db);
        first.nodeId = 1;
        second.nodeId = 2;
        auto relay = new Capturing;
        first.playerRelay = second.playerRelay = relay;
        auto client = loggedIn(first, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
        assert(client.session.character.migrateTo(second.nodeId) && relay.state.length);
        AuraRecord blessing;
        blessing.spell = 1243; // Power Word: Fortitude, saved before the move
        blessing.remaining = -1;
        db.auraRows[7] = [blessing];

        auto failing = new Breaking(db);
        failing.character = !inWorld;
        failing.auras = inWorld;
        second.database = failing;
        auto arriving = new WorldSession(second, Character.migrationAccount(relay.state), first.nodeId);
        if (!inWorld)
        {
            assert(!arriving.arrive(relay.state), "the character could not be read: it does not arrive");
            assert(arriving.character is null);
            continue;
        }
        const lefts = relay.lefts;
        assert(arriving.arrive(relay.state));
        assert(arriving.character is null && relay.lefts == lefts + 1, "in without its auras: it leaves at once");
        assert(db.auraRows[7] == [blessing], "and its saved auras stay as they were");
    }
}
