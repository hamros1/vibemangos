/**
 * World server configuration, read from a JSON file.
 *
 * The field initializers are the defaults. A setting that has an equivalent
 * key in the established server configuration files (`mangosd.conf`, and for
 * the GM system ArcEmu's) keeps that key's meaning and default; the key is
 * named in the field's comment, so existing configurations carry over.
 */
module dmangos.world.core.config;

import std.exception : enforce;
import std.format : format;

import dmangos.cluster.config : ClusterConfig;
import dmangos.json;
import dmangos.log : LogLevel;
import dmangos.clientversion : isWotlk;
import dmangos.log : warning;
import dmangos.world.core.classicchanges : ClassicChanges;
import dmangos.world.social.auctionhouse : AuctionRates;

/**
 * The stream a server's writes are numbered in (`WriteLedger`): one per realm and node. The characters the server
 * plays are claimed for it (`WorldDatabase.claimCharacter`, docs/CLUSTER.md "Characters fenced in the database").
 */
uint writeStreamOf(const ref WorldConfig config) pure nothrow @nogc @safe
{
    return config.realmId << 16 | (config.cluster.enabled ? config.cluster.nodeId : 0);
}

/// One item the auction bot may stock or bid on. Prices are in copper.
struct AuctionBotStock
{
    uint item;
    uint count = 1;
    @JsonName("start_bid") uint startBid;   /// seller's opening price for the stack
    uint buyout;                           /// seller's buyout for the stack, 0 to omit
    @JsonName("max_bid_per_unit") uint maxBidPerUnit;
}

/// Market policy for the 1.12.1 auction bot. Its bids use a server-funded budget per scan.
struct AuctionBotConfig
{
    bool enabled;
    uint character; /// dedicated character's low GUID, for ownership and auction mail
    uint[] houses = [1];
    @JsonName("interval_seconds") uint interval = 300;
    @JsonName("duration_hours") uint hours = 8;
    @JsonName("listings_per_house") uint listingsPerHouse;
    @JsonName("new_listings_per_house_per_scan") uint newListingsPerHouse = 10;
    @JsonName("bids_per_scan") uint bidsPerScan = 10;
    @JsonName("bid_budget_copper") uint bidBudget;
    AuctionBotStock[] stock;

    void validate() const
    {
        import dmangos.clientversion : isTbc;
        import dmangos.world.core.money : Copper;

        if (!enabled)
            return;
        enforce(!isTbc, "auction_bot is available on 1.12.1");
        enforce(character && interval && houses.length && stock.length,
            "auction_bot needs a character, a positive interval, houses and stock");
        enforce(hours == 2 || hours == 8 || hours == 24, "auction_bot duration_hours must be 2, 8 or 24");
        bool[uint] housesSeen, itemsSeen;
        foreach (house; houses)
        {
            enforce(house >= 1 && house <= 7 && house !in housesSeen, "auction_bot needs distinct house IDs from 1 to 7");
            housesSeen[house] = true;
        }
        foreach (lot; stock)
        {
            enforce(lot.item && lot.count && lot.item !in itemsSeen, "auction_bot needs distinct items and positive counts");
            enforce(lot.startBid <= Copper.max.amount && lot.buyout <= Copper.max.amount
                && lot.maxBidPerUnit <= Copper.max.amount && (!lot.buyout || lot.buyout >= lot.startBid),
                "auction_bot stock prices are out of range");
            itemsSeen[lot.item] = true;
        }
    }
}

/// Settings for the world server.
struct WorldConfig
{
    /// `RealmID`: this server's row in `realmlist`.
    @JsonName("realm_id") uint realmId = 1;
    /// A shared battleground pool. Empty keeps the realm's own queue.
    @JsonName("battlegroup") string battlegroup;
    @JsonName("battlegroup_node") ushort battlegroupNode = 1;
    /// Optional node in this realm's standby combined host.
    @JsonName("battlegroup_standby_node") ushort battlegroupStandbyNode;

    /// 1 for a primary battlegroup host, 2 for a standby, 0 for another node.
    @property ubyte battlegroupHostSlot() const
    {
        if (!battlegroup.length)
            return 0;
        if (!cluster.enabled || cluster.nodeId == battlegroupNode)
            return 1;
        return battlegroupStandbyNode && cluster.nodeId == battlegroupStandbyNode ? 2 : 0;
    }

    ushort battlegroupNodeAt(ubyte slot) const
    {
        return slot == 1 ? battlegroupNode : slot == 2 ? battlegroupStandbyNode : 0;
    }

    /// `LoginDatabaseInfo`
    @JsonName("login_database") string loginDatabase = "127.0.0.1;3306;mangos;mangos;classicrealmd";
    /// `WorldDatabaseInfo`
    @JsonName("world_database") string worldDatabase = "127.0.0.1;3306;mangos;mangos;classicworld";
    /// `CharacterDatabaseInfo`
    @JsonName("character_database") string characterDatabase = "127.0.0.1;3306;mangos;mangos;classiccharacters";
    /// Path of the MySQL/MariaDB client library; empty searches the usual names.
    @JsonName("mysql_library") string mysqlLibrary;

    @JsonName("bind_address") string bindAddress = "0.0.0.0"; /// `BindIP`
    ushort port = 8085;                                         /// `WorldServerPort`

    /// Client builds this server accepts; written to `realmlist.realmbuilds` at start-up.
    @JsonName("allowed_builds") ushort[] allowedBuilds = isWotlk ? [12340]
        : imported!"dmangos.clientversion".isTbc ? [8606] : [5875, 6005, 6141];

    /// `GameType`: realm type shown in the realm list (0 normal, 1 PvP, 4 normal, 6 RP, 8 RP-PvP).
    @JsonName("game_type") uint gameType = 1;
    /// `RealmZone`: realm category in the realm list.
    @JsonName("realm_zone") uint realmZone = 1;
    /// `PlayerLimit`: the population shown in the realm list is relative to this.
    @JsonName("player_limit") uint playerLimit = 100;
    /// `MaxOverspeedPings`: pings faster than every 27 seconds tolerated before a player is kicked (0 = off).
    @JsonName("max_overspeed_pings") uint maxOverspeedPings = 2;
    /// `UpdateUptimeInterval`, in minutes.
    @JsonName("uptime_update_interval") uint uptimeUpdateMinutes = 10;

    /// `DataDir`: the directory holding the extracted `dbc/` folder, and `maps/` if extracted.
    @JsonName("data_dir") string dataDir = ".";

    /// `CharactersCreatingDisabled`: bit 0 blocks Alliance, bit 1 Horde, for player accounts.
    @JsonName("characters_creating_disabled") uint charactersCreatingDisabled = 0;
    /// `CharactersPerAccount`, over all realms.
    @JsonName("characters_per_account") uint charactersPerAccount = 50;
    /// `CharactersPerRealm`
    @JsonName("characters_per_realm") uint charactersPerRealm = 10;
    /// `AllowTwoSide.Accounts`: allow both factions on one account on PvP realms.
    @JsonName("allow_two_side_accounts") bool allowTwoSideAccounts = false;
    /// `AllowTwoSide.Interaction.Chat`: allow whispers between the factions.
    @JsonName("allow_two_side_interaction_chat") bool allowTwoSideInteractionChat = false;
    /// `AllowTwoSide.Interaction.Channel`: one set of chat channels for both factions.
    @JsonName("allow_two_side_interaction_channel") bool allowTwoSideInteractionChannel = false;
    /// `Battleground.ScoreStatistics`: each battle's scoreboard kept, at its end, in `pvpstats_battlegrounds` and
    /// `pvpstats_players`.
    @JsonName("battleground_score_statistics") bool battlegroundScoreStatistics = false;
    /// `Battleground.CastDeserter`: leaving a battleground before it is over gives Deserter.
    @JsonName("battleground_cast_deserter") bool battlegroundCastDeserter = true;
    /// Seconds before a creature whose pockets were emptied has something in them again.
    @JsonName("creature_pickpocket_restock_delay") uint creaturePickpocketRestockDelay = 600;
    /// `SkillFail.Loot.Fishing`: a failed catch gives junk (`fishing_loot_template` entry 0) instead of nothing.
    @JsonName("skill_fail_loot_fishing") bool skillFailLootFishing = false;
    /// The level from which the spirit healer's resurrection leaves resurrection sickness.
    @JsonName("death_sickness_level") uint deathSicknessLevel = 11;
    /// `BattleGround.PrematureFinishTimer`, in seconds: a battle a team is short of players for this long ends (0: never).
    @JsonName("battleground_premature_finish") uint battlegroundPrematureFinish = 300;
    /// `AllowTwoSide.Interaction.Group`: allow groups with both factions.
    @JsonName("allow_two_side_interaction_group") bool allowTwoSideInteractionGroup = false;
    /// Seconds before an offline group's leader is replaced. Zero disables automatic promotion.
    @JsonName("offline_group_leader_delay") uint offlineGroupLeaderDelay = 300;
    /// `AllowTwoSide.Interaction.Auction`: one auction house (the Alliance's) for both factions.
    @JsonName("allow_two_side_interaction_auction") bool allowTwoSideInteractionAuction = false;
    /// `Rate.Auction.Deposit`, `Rate.Auction.Cut`, `Rate.Auction.Time`, `Auction.Deposit.Min`: the auction houses'
    /// deposits, cuts and durations over `AuctionHouse.dbc`'s (`dmangos.world.social.auctionhouse.AuctionRates`).
    @JsonName("rate_auction_deposit") float rateAuctionDeposit = 1;
    @JsonName("rate_auction_cut") float rateAuctionCut = 1;   /// ditto
    @JsonName("rate_auction_time") float rateAuctionTime = 1; /// ditto
    @JsonName("auction_deposit_min") uint auctionDepositMin = 0; /// ditto
    @JsonName("auction_bot") AuctionBotConfig auctionBot;

    /// The auction rates above, as `dmangos.world.social.auctionhouse` takes them.
    AuctionRates auctionRates() const pure nothrow @nogc @safe
    {
        return typeof(return)(rateAuctionDeposit, rateAuctionCut, rateAuctionTime, auctionDepositMin);
    }

    /// `AllowTwoSide.Interaction.Guild`: guilds of both factions.
    @JsonName("allow_two_side_interaction_guild") bool allowTwoSideInteractionGuild = false;
    /// `AllowTwoSide.AddFriend`: a character of the other faction may be befriended.
    @JsonName("allow_two_side_add_friend") bool allowTwoSideAddFriend = false;
    /// `AllowTwoSide.WhoList`: players see the other faction in /who.
    @JsonName("allow_two_side_who_list") bool allowTwoSideWhoList = false;
    /// `GM.InWhoList.Level`: the highest account level players see in /who.
    @JsonName("gm_level_in_who_list") uint gmLevelInWhoList = 3;
    /// `MaxWhoListReturns`: the most matches /who reports (it shows at most 49 either way).
    @JsonName("max_who_list_returns") uint maxWhoListReturns = 49;
    /// `Chat.RestrictedRaidWarnings`: raid warnings only in raids.
    @JsonName("chat_restricted_raid_warnings") bool chatRestrictedRaidWarnings = false;
    /// `Instance.IgnoreLevel`: enter dungeons whatever the level.
    @JsonName("instance_ignore_level") bool instanceIgnoreLevel = false;
    /// `Instance.IgnoreRaid`: enter raids without a raid group.
    @JsonName("instance_ignore_raid") bool instanceIgnoreRaid = false;
    /// `Instance.UnloadDelay` in seconds: an empty dungeon instance goes after so long, and with it its binds.
    @JsonName("instance_unload_delay_seconds") uint instanceUnloadDelay = 1800;
    /// `Instance.ResetTimeHour`: the hour of the day (server time, UTC) raids reset at.
    @JsonName("instance_reset_time_hour") uint instanceResetTimeHour = 4;
    /**
     * Has no key in the usual configuration file: check that players move no
     * faster than they can run, give or take `movement_speed_tolerance` (a factor) plus
     * `movement_speed_slack` yards. A player caught is put back where it was. Game masters are not checked.
     */
    @JsonName("movement_speed_check") bool movementSpeedCheck = true;
    @JsonName("movement_speed_tolerance") float movementSpeedTolerance = 1.5f; /// ditto
    @JsonName("movement_speed_slack") float movementSpeedSlack = 15;           /// ditto
    /// `SkipCinematics`: 0 always show the intro, 1 skip it if the account has a character of that race, 2 never.
    @JsonName("skip_cinematics") uint skipCinematics = 0;
    /// `Motd`: shown in the chat window on entering the world; '@' starts a new line.
    string motd = "Welcome to dmangos.@Players see each other, group up, chat, fight, cast spells, die, loot, "
        ~ "quest, gather, learn talents, send mail and trade at the auction house.";

    /// `Visibility.Distance.Continents`: how far players see each other, in yards.
    @JsonName("visibility_distance") float visibilityDistance = 100;
    /// `Visibility.RelocationLowerLimit`: yards a player moves before visibility is recomputed.
    @JsonName("visibility_relocation_lower_limit") float visibilityRelocationLimit = 10;
    /// `GridCleanUpDelay` in seconds: a cell no player has been near for so long unloads (0: never).
    @JsonName("grid_cleanup_delay_seconds") uint gridCleanUpDelay = 300;
    /// `ListenRange.Say`, `ListenRange.TextEmote`, `ListenRange.Yell`, in yards.
    @JsonName("listen_range_say") float listenRangeSay = 25;
    @JsonName("listen_range_text_emote") float listenRangeTextEmote = 25; /// ditto
    @JsonName("listen_range_yell") float listenRangeYell = 300;           /// ditto
    /// The world update tick, in milliseconds (default 50).
    @JsonName("update_interval") uint updateIntervalMs = 50;
    /// `Compression`: the zlib level of update packets, 1 (fastest) to 9 (smallest).
    uint compression = 1;
    /// Seconds between the tick and GC measurement lines in the log (`dmangos.metrics`); 0: none.
    @JsonName("metrics_interval_seconds") uint metricsIntervalSeconds = 60;
    /**
     * The log the writes to the database go into before MySQL has them (docs/DESIGN.md, step 6): what it
     * still holds at start-up is written then. Empty: no log (a crash loses the writes not yet made).
     * A cluster node left at the default uses `writes-<node_id>.log`.
     */
    @JsonName("write_log") string writeLog = "writes.log";
    /// `mmap.enabled`: creatures find their way over the movement maps in `<data_dir>/mmaps`, where there are any.
    @JsonName("mmaps") bool mmaps = true;
    /// `MaintenanceDay`: the day of the week (0 Sunday) the honor week turns, and rank points are reckoned.
    @JsonName("honor_maintenance_day") uint honorMaintenanceDay = 3;
    /// `MinHonorKills`: the honorable kills a week needs for a place in the standing.
    @JsonName("min_honor_kills") uint minHonorKills = 15;
    /// 2.4.3: the turn-ins of each Sun's Reach reclamation quest a step of it needs, realm-wide
    /// (`dmangos.world.events.sunsreach`; a phase's two quests together twice it). An estimate: Blizzard's goals were
    /// never published.
    @JsonName("suns_reach_goal") uint sunsReachGoal = 10_000;
    /// A directory each connection's outgoing packets are written to, for debugging a client; empty: none.
    @JsonName("packet_log") string packetLog;
    /// The cluster this node belongs to (docs/CLUSTER.md); standalone without it.
    ClusterConfig cluster;
    /// Seconds a logout takes away from inns and cities (default 20); 0 logs out at once.
    @JsonName("logout_delay") uint logoutDelay = 20;
    /// `PlayerSave.Interval`, in seconds here (the configuration file's key is in milliseconds).
    @JsonName("player_save_interval") uint playerSaveInterval = 900;
    /**
     * Seconds between saves of each character's progress alone (where it is, its health and power, experience,
     * money, time played) between its full saves: what changes all the time, one row, queued behind the game
     * loop (docs/DESIGN.md, step 6), so a crash loses at most this much of it. 0: only the full saves.
     */
    @JsonName("player_progress_save_interval") uint playerProgressSaveInterval = 60;
    /// `Rate.Health`, `Rate.Mana`, `Rate.Rage.Loss`, `Rate.Energy`: regeneration rates.
    @JsonName("rate_health") float rateHealth = 1;
    @JsonName("rate_mana") float rateMana = 1;              /// ditto
    @JsonName("rate_rage_loss") float rateRageLoss = 1;     /// ditto
    @JsonName("rate_energy") float rateEnergy = 1;          /// ditto
    /// `Rate.Damage.Fall`: falling damage (`dmangos.world.character.environment`).
    @JsonName("rate_damage_fall") float rateDamageFall = 1;
    /// `MirrorTimer.Fatigue.Max`, `MirrorTimer.Breath.Max`, `MirrorTimer.Environmental.Max`: seconds in deep water,
    /// under water and in lava before they hurt. Breath: a minute until patch 3.0.2's notes ("Non-Forsaken characters
    /// can now hold their breath longer (changed from 60 seconds to 3 minutes)"), three minutes on 3.3.5a.
    @JsonName("mirror_timer_fatigue_max") uint mirrorTimerFatigueMax = 60;
    @JsonName("mirror_timer_breath_max") uint mirrorTimerBreathMax = isWotlk ? 180 : 60; /// ditto
    @JsonName("mirror_timer_environmental_max") uint mirrorTimerEnvironmentalMax = 1; /// ditto
    /// `EnvironmentalDamage.Min`, `EnvironmentalDamage.Max`: what lava deals each time.
    @JsonName("environmental_damage_min") uint environmentalDamageMin = 605;
    @JsonName("environmental_damage_max") uint environmentalDamageMax = 610; /// ditto
    /// `Rate.Rest.InGame`, `Rate.Rest.Offline.InTavernOrCity`, `Rate.Rest.Offline.InWilderness`.
    @JsonName("rate_rest_ingame") float rateRestInGame = 1;
    @JsonName("rate_rest_offline_in_tavern_or_city") float rateRestOfflineInTavernOrCity = 1; /// ditto
    @JsonName("rate_rest_offline_in_wilderness") float rateRestOfflineInWilderness = 1;       /// ditto
    /// `Rate.XP.Explore`: experience for discovering an area.
    @JsonName("rate_xp_explore") float rateXpExplore = 1;
    /// `Rate.Reputation.Gain`, `Rate.Reputation.LowLevel.Kill`, `Rate.Reputation.LowLevel.Quest`: reputation
    /// gains, and the least share left of one for a kill or quest far below the player.
    @JsonName("rate_reputation_gain") float rateReputationGain = 1;
    @JsonName("rate_reputation_lowlevel_kill") float rateReputationLowLevelKill = 0.2f;   /// ditto
    @JsonName("rate_reputation_lowlevel_quest") float rateReputationLowLevelQuest = 0.2f; /// ditto
    /// `MaxPlayerLevel`
    @JsonName("max_player_level") uint maxPlayerLevel = isWotlk ? 80 : imported!"dmangos.clientversion".isTbc ? 70 : 60; // (2.4.3: 70; 3.3.5a: 80)
    /// `StartPlayerLevel`
    @JsonName("start_player_level") uint startPlayerLevel = 1;
    /// `GM.StartLevel`, for moderator accounts and up.
    @JsonName("start_gm_level") uint startGmLevel = 1;
    /// `StartPlayerMoney`, in copper.
    @JsonName("start_player_money") uint startPlayerMoney = 0;
    /// Ships and zeppelins (`transports.entry`) that do not sail: for one a client cannot show.
    @JsonName("disabled_transports") uint[] disabledTransports;
    /// `MaxPrimaryTradeSkill`
    @JsonName("max_primary_trade_skill") uint maxPrimaryTradeSkill = 2;
    /// `TradeSkill.GMIgnore.MaxPrimarySkillsCount`
    @JsonName("trade_skill_gm_ignore_max_primary") uint tradeSkillGmIgnoreMaxPrimary = 4;
    /// `StrictPlayerNames`: 0 any one script, bit 0 basic Latin, bit 1 the realm zone's script.
    @JsonName("strict_player_names") uint strictPlayerNames = 0;
    /// `MinPlayerName`
    @JsonName("min_player_name") uint minPlayerName = 2;
    /// `CharDelete.Method`: 0 delete, 1 unlink (keep the data, free the name).
    @JsonName("char_delete_method") uint charDeleteMethod = 0;
    /// `CharDelete.MinLevel`: characters below this level are always deleted outright.
    @JsonName("char_delete_min_level") uint charDeleteMinLevel = 0;
    /// `MailDeliveryDelay`, in seconds, for item mail between different accounts.
    @JsonName("mail_delivery_delay") uint mailDeliveryDelay = 3600;
    /// The rules of Blizzard's Classic re-releases this realm plays by (`dmangos.world.core.classicchanges`).
    @JsonName("classic_changes") ClassicChanges classicChanges;
    /**
     * 1.12: the realm plays WoW Forever's class rules (Blizzard's 2026 Classic, docs/forever/client-patch.md): its
     * spells and talents are Forever's (the realm's world database and data directory, `tools/forever`), its players
     * on the client patch. The rules of its talents that are not in their data (`dmangos.world.spells.foreverrules`)
     * go by the data directory's Forever ids, which the realm must have. Off: 1.12's.
     */
    @JsonName("forever") bool forever;
    /**
     * Hardcore (Classic Era's realms, 2023; WoW Forever's ruleset): a death is for good (a ghost, back by no spell,
     * corpse or spirit healer; a game master's revive still), told to the dead player's guild; a player attacks
     * another only flagged for PvP itself, and no attack flags it; no battlegrounds. A dungeon below level 60 binds for
     * a day; a creature out of its fight's zone goes home; `.makgora` (the patch's `/makgora`) is a duel to the
     * death; a level 60 in a lower dungeon makes its group's kills give no experience; `.selffound` (`/selffound`)
     * takes up Self-Found at level 1: no trading, auction house or mail with players.
     */
    @JsonName("hardcore") bool hardcore;
    /**
     * Transmogrification (WoW Forever's, on any client; a Forever realm has it without): a transmogrifier's gossip
     * gives a worn item the look of another the account collected (`dmangos.world.character.transmog`).
     */
    @JsonName("transmog") bool transmog;

    // -----------------------------------------------------------------------
    // The GM system's settings
    // -----------------------------------------------------------------------

    /// `Server.AllowPlayerCommands`: players may use public commands.
    @JsonName("allow_player_commands") bool allowPlayerCommands = false;
    /// `Log.GMCommands`: the file the GM command log is appended to; empty for none.
    @JsonName("gm_command_log") string gmCommandLog;
    /// `GameMaster.ListOnlyActiveGMs`: `.gm list` shows players only the GMs with the tag on.
    @JsonName("gamemaster_list_only_active_gms") bool gamemasterListOnlyActiveGMs = false;
    /// `GameMaster.HidePermissions`: `.gm list` hides the GMs' permissions from players.
    @JsonName("gamemaster_hide_permissions") bool gamemasterHidePermissions = false;
    /// `Server.SendStatsOnJoin`: everyone (not only GMs) is told the population on entering the world.
    @JsonName("send_stats_on_join") bool sendStatsOnJoin = true;
    /// `GMClient.GmClientChannel`: a channel only accounts with permissions may join, where the GM ticket notices
    /// and the `.gmTicket` answers are said; empty for none (the `.gmTicket` commands then do not work).
    @JsonName("gm_client_channel") string gmClientChannel;
    /// `FloodProtection.Lines`, `.Seconds`, `.SendMessage`: lines a player without permissions may say per period.
    @JsonName("flood_lines") uint floodLines = 0;
    @JsonName("flood_seconds") uint floodSeconds = 0;     /// ditto
    @JsonName("flood_message") bool floodMessage = false; /// ditto

    /// Seconds without traffic before a connection is dropped (the client pings every 30 seconds).
    @JsonName("idle_timeout") uint idleTimeoutSeconds = 120;
    /// A client with more than this many KiB not yet sent to it (it is not reading) is disconnected; 0: no limit.
    @JsonName("max_pending_output_kb") uint maxPendingOutputKb = 4096;
    @JsonName("max_connections") uint maxConnections = 1000;
    @JsonName("log_level") LogLevel logLevel = LogLevel.info;

    /// Throws if the settings would not work at run time.
    void validate() const
    {
        import dmangos.protocol.grunt : versionName;

        enforce(!battlegroup.length || battlegroupNode > 0, "battlegroup_node must be positive");
        enforce(!battlegroup.length || realmId <= ushort.max, "battlegroup realm_id exceeds 65535");
        enforce(!battlegroupStandbyNode || (battlegroup.length && battlegroup.length <= 128
            && battlegroupStandbyNode != battlegroupNode && cluster.enabled && cluster.quorum
            && (!cluster.gateway || !battlegroupHostSlot)),
            "Automatic battlegroup failover requires quorum, distinct world hosts and a battlegroup name up to 128 bytes");
        enforce(realmId > 0, "realm_id must be at least 1");
        cluster.validate();
        auctionBot.validate();
        classicChanges.validate();
        {
            import dmangos.clientversion : isTbc;
            enforce(!forever || !isTbc, "forever is a 1.12 realm's rules");
        }
        enforce(compression >= 1 && compression <= 9, "compression must be between 1 and 9");
        enforce(allowedBuilds.length > 0, "allowed_builds must list at least one build");
        foreach (build; allowedBuilds)
            enforce(versionName(build) !is null, format!"build %s is not supported"(build));
        import dmangos.net.server : connectionLimit;

        enforce(maxConnections > 0 && maxConnections <= connectionLimit,
            format!"max_connections must be between 1 and %s"(connectionLimit));
        enforce(idleTimeoutSeconds > 30, "idle_timeout must be longer than the client's 30 second ping interval");
        enforce(uptimeUpdateMinutes > 0, "uptime_update_interval must be positive");
        enforce(charactersPerRealm >= 1 && charactersPerRealm <= 10, "characters_per_realm must be between 1 and 10");
        enforce(charactersPerAccount >= charactersPerRealm, "characters_per_account must be >= characters_per_realm");
        enforce(skipCinematics <= 2, "skip_cinematics must be 0, 1 or 2");
        enforce(startPlayerLevel >= 1 && startGmLevel >= startPlayerLevel, "start levels must be >= 1, GM >= player");
        enforce(charDeleteMethod <= 1, "char_delete_method must be 0 or 1");
    }
}

/// Loads and validates the configuration at `path`.
WorldConfig loadWorldConfig(string path)
{
    import std.file : exists, readText;
    import std.json : parseJSON;

    enforce(path.exists, format!"configuration file '%s' not found (copy config/worldserver.example.json)"(path));
    const json = parseJSON(readText(path));
    auto config = fromJson!WorldConfig(json);
    foreach (key; unknownKeys!WorldConfig(json))
        warning!"%s: '%s' is not a setting (misspelt?): ignored"(path, key);
    config.validate();
    config.classicChanges.applyPreset();
    return config;
}

unittest
{
    import std.json : parseJSON;

    WorldConfig defaults;
    defaults.validate();
    assert(defaults.port == 8085 && defaults.realmId == 1);

    const config = fromJson!WorldConfig(parseJSON(`{"realm_id": 2, "game_type": 6, "port": 8086}`));
    config.validate();
    assert(config.realmId == 2 && config.gameType == 6 && config.port == 8086);
    assert(config.characterDatabase == "127.0.0.1;3306;mangos;mangos;classiccharacters");
}
