/// The in-game command catalog. Each action declares its syntax, description and access policy.
module dmangos.world.gm.commandtable;

import dmangos.world.objects.updatefields;
import dmangos.clientversion : isTbc;

/// Who may run an action.
struct CommandPermission
{
    string capability;      /// the capability that allows it; empty: everyone
    string alsoRequires;    /// a capability needed as well
    bool delegable = true;  /// whether a role may grant the action alone, by its path ("command.gm on")
    bool everyPlayer;       /// a realm rule's (Hardcore's `.makgora`): every player's, whatever `allow_player_commands`
}

/// Allowed by `capability`, or by a grant of the action's path.
private CommandPermission permit(string capability) pure @safe
{
    return CommandPermission(capability);
}

/// A realm rule's command: every player's.
private enum realmRule = CommandPermission("", null, delegable: true, everyPlayer: true);

/// Granting and revoking roles: `roles.manage` and `staff.admin`, never granted by path.
private enum roleAdministration = CommandPermission("roles.manage", "staff.admin", false);

/// A row of the catalog: an action, a group of rows, a shortcut to another row, or a `.modify` field.
struct ChatCommand
{
    string name;                       /// the original name, which permission paths use
    string alternate;                  /// the preferred spelling, if not `name`
    CommandPermission permission;
    string handler;                    /// the `handle...Command` method the action calls
    string arguments;                  /// its syntax, as `.help` shows it
    string description;
    immutable(ChatCommand)[] children; /// a group's rows
    string target;                     /// a shortcut's row, by its permission path
    string unavailableReason;          /// why the action does not exist in this client
    int field = -1;                    /// the update field a `.modify` row sets; -1 if none
    int maximum = -1;                  /// the field of its maximum; -1 if none
    bool decimal;                      /// whether the field is a float

    /// The spelling shown: the preferred one.
    string label() const pure @safe
    {
        return alternate.length ? alternate : name;
    }
}

/// An action calling `handler`.
private ChatCommand action(string name, CommandPermission permission, string handler,
    string arguments, string description, string alternate = null) pure @safe
{
    return ChatCommand(name, alternate, permission, handler, arguments, description);
}

/// A group of rows.
private ChatCommand section(string name, immutable(ChatCommand)[] children,
    string alternate = null) pure @safe
{
    return ChatCommand(name, alternate, CommandPermission.init, null, null, null, children);
}

/// A row that runs the action at the path `target`.
private ChatCommand shortcut(string name, string target) pure @safe
{
    ChatCommand row;
    row.name = name;
    row.target = target;
    return row;
}

/// An action this client has no system for, which says so.
private ChatCommand unavailable(string name, CommandPermission permission, string reason) pure @safe
{
    ChatCommand row = action(name, permission, null, null, null);
    row.unavailableReason = reason;
    return row;
}

/// A `.modify` row setting `field`, and the field `maximum` (its maximum) if one is given.
private ChatCommand stat(string name, int field, string description, int maximum = -1,
    bool decimal = false, string alternate = null) pure @safe
{
    const arguments = maximum < 0 ? "<value>" : name == "damage" ? "<min> <max>" : "<value> [max]";
    ChatCommand row = action(name, permit("character.modify"), null, arguments, description, alternate);
    row.field = field;
    row.maximum = maximum;
    row.decimal = decimal;
    return row;
}

immutable ChatCommand[] modifyCommandTable = [
    stat("hp", UNIT_FIELD_HEALTH, "Set health and maximum health.", UNIT_FIELD_MAXHEALTH),
    action("gender", permit("character.modify"), "handleGenderChangeCommand", "[0|1]", "Set the selected player's gender."),
    stat("mana", UNIT_FIELD_POWER1, "Set mana and maximum mana.", UNIT_FIELD_MAXPOWER1),
    stat("rage", UNIT_FIELD_POWER2, "Set rage and maximum rage.", UNIT_FIELD_MAXPOWER2),
    stat("energy", UNIT_FIELD_POWER4, "Set energy and maximum energy.", UNIT_FIELD_MAXPOWER4),
    action("level", permit("character.modify"), "handleModifyLevelCommand", "<level>", "Set the selected unit's level."),
    stat("strength", UNIT_FIELD_STAT0, "Set strength."),
    stat("agility", UNIT_FIELD_STAT1, "Set agility."),
    stat("intelligence", UNIT_FIELD_STAT3, "Set intellect."),
    stat("spirit", UNIT_FIELD_STAT4, "Set spirit."),
    stat("armor", UNIT_FIELD_RESISTANCES, "Set armor."),
    stat("holy", UNIT_FIELD_RESISTANCES + 1, "Set Holy resistance."),
    stat("fire", UNIT_FIELD_RESISTANCES + 2, "Set Fire resistance."),
    stat("nature", UNIT_FIELD_RESISTANCES + 3, "Set Nature resistance."),
    stat("frost", UNIT_FIELD_RESISTANCES + 4, "Set Frost resistance."),
    stat("shadow", UNIT_FIELD_RESISTANCES + 5, "Set Shadow resistance."),
    stat("arcane", UNIT_FIELD_RESISTANCES + 6, "Set Arcane resistance."),
    stat("damage", UNIT_FIELD_MINDAMAGE, "Set minimum and maximum melee damage.", UNIT_FIELD_MAXDAMAGE, decimal: true),
    stat("ap", UNIT_FIELD_ATTACK_POWER, "Set melee attack power."),
    stat("rangeap", UNIT_FIELD_RANGED_ATTACK_POWER, "Set ranged attack power."),
    stat("scale", OBJECT_FIELD_SCALE_X, "Set object scale.", -1, decimal: true),
    action("gold", permit("character.modify"), "handleModifyGoldCommand", "<copper>", "Adjust money by an amount in copper."),
    action("speed", permit("character.modify"), "handleModifySpeedCommand", "<speed>", "Set movement speed."),
    stat("nativedisplayid", UNIT_FIELD_NATIVEDISPLAYID, "Set the native display ID."),
    stat("displayid", UNIT_FIELD_DISPLAYID, "Set the current display ID."),
    stat("flags", UNIT_FIELD_FLAGS, "Set unit flags."),
    stat("faction", UNIT_FIELD_FACTIONTEMPLATE, "Set the faction template ID."),
    stat("dynamicflags", UNIT_DYNAMIC_FLAGS, "Set dynamic flags."),
    stat("talentpoints", PLAYER_CHARACTER_POINTS1, "Set unspent talent points."),
    stat("happiness", UNIT_FIELD_POWER5, "Set pet happiness and its maximum.", UNIT_FIELD_MAXPOWER5),
    stat("boundingraidius", UNIT_FIELD_BOUNDINGRADIUS, "Set the unit's bounding radius.", -1, decimal: true, "radius"),
    stat("combatreach", UNIT_FIELD_COMBATREACH, "Set the unit's combat reach.", -1, decimal: true, "reach"),
    stat("npcemotestate", UNIT_NPC_EMOTESTATE, "Set the NPC's emote state."),
    stat("bytes", UNIT_FIELD_BYTES_0, "Set the first packed unit field."),
];

immutable ChatCommand[] debugCommandTable = [
    action("infront", permit("debug.use"), "handleDebugInFrontCommand", "", "Check whether the target is in front of you."),
    action("showreact", permit("debug.use"), "handleShowReactionCommand", "<reaction-id>", "Preview a reaction on the selected unit."),
    action("aimove", permit("debug.use"), "handleAiMoveCommand", "<x> <y> <z>", "Move the selected creature to coordinates on this map."),
    action("dist", permit("debug.use"), "handleDistanceCommand", "", "Show the distance to the selected unit.", "distance"),
    action("face", permit("debug.use"), "handleFaceCommand", "<degrees>", "Turn the selected creature to an angle in degrees."),
    action("moveinfo", permit("debug.use"), "handleMoveInfoCommand", "", "Inspect the selected creature's movement."),
    action("setbytes", permit("debug.use"), "handleSetBytesCommand", "<index> <b0> <b1> <b2> <b3>", "Set four bytes in a unit field."),
    action("getbytes", permit("debug.use"), "handleGetBytesCommand", "<field>", "Read the four bytes of a unit field."),
    action("unroot", permit("debug.use"), "handleDebugUnrootCommand", "", "Send an unroot movement order."),
    action("root", permit("debug.use"), "handleDebugRootCommand", "", "Send a root movement order."),
    action("landwalk", permit("debug.use"), "handleDebugLandWalkCommand", "", "Send a land-walking movement order."),
    action("waterwalk", permit("debug.use"), "handleDebugWaterWalkCommand", "", "Send a water-walking movement order."),
    action("castspell", permit("debug.use"), "handleCastSpellCommand", "<spell-id>", "Cast a spell on the selected unit.", "cast"),
    action("castself", permit("debug.use"), "handleCastSelfCommand", "<spell-id>", "Make the selected unit cast a spell on itself."),
    action("castspellne", permit("debug.use"), "handleCastSpellPreviewCommand", "<spell-id>", "Preview a spell's animation."),
    action("aggrorange", permit("debug.use"), "handleAggroRangeCommand", "", "Show the selected creature's aggro range.", "aggro"),
    action("knockback", permit("debug.use"), "handleKnockBackCommand", "[speed]", "Apply a knockback for testing."),
    action("fade", permit("debug.use"), "handleFadeCommand", "<percent>", "Reduce your threat by a percentage."),
    action("threatMod", permit("debug.use"), "handleThreatModCommand", "<percent>", "Change your threat by a signed percentage."),
    action("calcThreat", permit("debug.use"), "handleCalcThreatCommand", "<damage> <spell-id>", "Estimate spell threat from damage and your modifiers."),
    action("threatList", permit("debug.use"), "handleThreatListCommand", "", "List the selected creature's threat entries."),
    action("gettptime", permit("debug.use"), "handleGetTransporterTimeCommand", "", "Show the circuit time of the ship or zeppelin aboard."),
    action("itempushresult", permit("debug.use"), "handleSendItemPushResultCommand", "<item-id> [count] [type] [flag-1] [flag-2] [flag-3]", "Send a test item acquisition notification."),
    action("setbit", permit("debug.use"), "handleModifyBitCommand", "<field> <bit>", "Toggle a bit in an update field."),
    action("setvalue", permit("debug.use"), "handleModifyValueCommand", "<field> <value>", "Set a unit update field."),
    action("script", permit("debug.use"), "handleDebugScriptCommand", "", "Show the selected creature's script and the dungeon's: steps due, fields, tunable numbers."),
    action("aispelltestbegin", permit("debug.use"), "handleAiTestBeginCommand", "", "Start a test of the selected creature’s combat spells.", "ai-test"),
    action("aispelltestcontinue", permit("debug.use"), "handleAiTestNextCommand", "", "Attempt the next test spell using the creature’s targeting rule.", "ai-next"),
    action("aispelltestskip", permit("debug.use"), "handleAiTestSkipCommand", "", "Skip the current test spell.", "ai-skip"),
    action("dumpcoords", permit("debug.use"), "handleDebugDumpCoordsCommand", "", "Show map, instance, coordinates and facing.", "position"),
    action("sendpacket", permit("debug.use"), "handlePacketCheckCommand", "notification", "Send a test notification to your own client.", "packet"),
    action("sqlquery", permit("debug.use"), "handleDatabaseCheckCommand", "<npc|object> <spawn-id>", "Read a saved spawn’s placement from the world database.", "database"),
    action("rangecheck", permit("debug.use"), "handleRangeCheckCommand", "", "Show distance and combat reach against the selected unit."),
    isTbc
        ? action("setallratings", permit("debug.use"), "handleSetAllRatingsCommand", "<rating>", "Add a rating to every combat rating of the selected player.", "ratings")
        : unavailable("setallratings", permit("debug.use"), "Combat ratings are unavailable in this client."),
    action("testlos", permit("debug.use"), "handleCollisionTestLineOfSightCommand", "", "Check line of sight to the selected unit.", "los"),
    action("testindoor", permit("debug.use"), "handleCollisionTestIndoorCommand", "", "Check whether your position is indoors."),
    action("getheight", permit("debug.use"), "handleCollisionGetHeightCommand", "", "Show terrain and collision heights at your position."),
    action("getpos", permit("debug.use"), "handleGetPosCommand", "<area-id>", "Show coordinates for a world area."),
    action("getUint32Value", permit("debug.use"), "handleGetUint32ValueCommand", "<field>", "Read a unit update field as an unsigned integer."),
];

immutable ChatCommand[] waypointCommandTable = [
    action("add", permit("world.waypoints"), "handleWaypointAddCommand", "[wait-ms]", "Add your position to the route draft."),
    action("show", permit("world.waypoints"), "handleWaypointShowCommand", "", "List points in the route draft.", "list"),
    action("hide", permit("world.waypoints"), "handleWaypointHideCommand", "", "Discard unsaved route edits.", "discard"),
    action("delete", permit("world.waypoints"), "handleWaypointDeleteCommand", "<point>", "Remove a point from the draft."),
    action("movehere", permit("world.waypoints"), "handleWaypointMoveHereCommand", "<point>", "Move a draft point to your position.", "move"),
    action("flags", permit("world.waypoints"), "handleWaypointGaitCommand", "<point> <default|walk|run>", "Set the movement into a draft point.", "gait"),
    action("waittime", permit("world.waypoints"), "handleWaypointWaitCommand", "<point> <wait-ms>", "Set a point's wait time in milliseconds.", "wait"),
    action("emote", permit("world.waypoints"), "handleWaypointEmoteCommand", "<point> <emote-id|0>", "Set or clear an emote played at a draft point."),
    action("skin", permit("world.waypoints"), "handleWaypointModelCommand", "<point> <display-id|0>", "Set or clear a model applied at a draft point.", "model"),
    action("change", permit("world.waypoints"), "handleWaypointChangeNoCommand", "<point> <replacement>", "Renumber a draft point.", "renumber"),
    action("info", permit("world.waypoints"), "handleWaypointInfoCommand", "<point>", "Show one draft point."),
    action("movetype", permit("world.waypoints"), "handleWaypointMoveTypeCommand", "<loop|linear>", "Set the route to loop or run in a line.", "mode"),
    action("generate", permit("world.waypoints"), "handleGenerateWaypointsCommand", "", "Extend the draft to your position using the navigation mesh."),
    action("script", permit("world.waypoints"), "handleWaypointScriptCommand", "<point> <script-id|0>", "Attach a movement script to a point or clear it with 0."),
    action("save", permit("world.waypoints"), "handleSaveWaypointsCommand", "", "Save the route for the selected spawn."),
    action("deleteall", permit("world.waypoints"), "handleDeleteWaypointsCommand", "", "Remove all points from the draft.", "clear"),
    action("addfly", permit("world.waypoints"), "handleWaypointAddFlyCommand", "[wait-ms]", "Add an airborne point for a creature that can fly.", "add-air"),
];

immutable ChatCommand[] gmTicketCommandTable = [
    action("list", permit("support.tickets"), "handleGmTicketListCommand", "[all]", "List open player tickets."),
    action("get", permit("support.tickets"), "handleGmTicketGetByIdCommand", "<id>", "Read a ticket by ID.", "show"),
    action("remove", permit("support.tickets"), "handleGmTicketRemoveByIdCommand", "<id>", "Close a ticket.", "close"),
    action("deletepermanent", permit("staff.admin"), "handleGmTicketDeletePermanentCommand", "<id>", "Permanently delete a ticket.", "delete"),
    action("assign", permit("support.tickets"), "handleGmTicketAssignToCommand", "<id> [character]", "Assign a ticket to a staff member or yourself."),
    action("release", permit("support.tickets"), "handleGmTicketReleaseCommand", "<id>", "Clear a ticket's assignment."),
    action("comment", permit("support.tickets"), "handleGmTicketCommentCommand", "<id> <note>", "Add a note to a ticket."),
    action("toggle", permit("staff.admin"), "handleGmTicketToggleTicketSystemStatusCommand", "", "Enable or disable player tickets."),
];

immutable ChatCommand[] guildCommandTable = [
    action("create", permit("guild.manage"), "handleGuildCreateCommand", "<name>", "Create a guild for the selected player."),
    action("rename", permit("guild.manage"), "handleRenameGuildCommand", "<name>", "Rename the selected player's guild."),
    action("members", permit("guild.manage"), "handleGuildMembersCommand", "", "List members and ranks in the selected player's guild."),
    action("removeplayer", permit("guild.manage"), "handleGuildRemovePlayerCommand", "", "Remove the selected player from their guild."),
    action("disband", permit("guild.manage"), "handleGuildDisbandCommand", "", "Disband the selected player's guild."),
    action("addplayer", permit("guild.manage"), "handleGuildAddPlayerCommand", "<guild>", "Add the selected player to a guild."),
    action("setrank", permit("guild.manage"), "handleGuildSetRankCommand", "<rank>", "Set the selected player's guild rank."),
];

immutable ChatCommand[] eventCommandTable = [
    action("list", permit("server.manage"), "handleEventListCommand", "[active]", "List game events and which are on."),
    action("info", permit("server.manage"), "handleEventInfoCommand", "<id>", "Show a game event's schedule and state."),
    action("start", permit("server.manage"), "handleEventStartCommand", "<id>", "Start a game event now."),
    action("stop", permit("server.manage"), "handleEventStopCommand", "<id>", "Stop a game event started by a command."),
];

immutable ChatCommand[] groupCommandTable = [
    action("list", permit("character.modify"), "handleGroupListCommand", "", "List the selected player's group."),
    action("summon", permit("world.teleport"), "handleGroupSummonCommand", "", "Bring the selected player's group to you."),
    action("revive", permit("character.combat"), "handleGroupReviveCommand", "", "Resurrect the selected player's group."),
    action("remove", permit("character.modify"), "handleGroupRemoveCommand", "<player>", "Remove a member from the group."),
    action("leader", permit("character.modify"), "handleGroupLeaderCommand", "<player>", "Make a member the group's leader."),
    action("disband", permit("character.modify"), "handleGroupDisbandCommand", "", "Disband the selected player's group."),
];

immutable ChatCommand[] gameObjectCommandTable = [
    action("select", permit("world.objects"), "handleGameObjectSelectCommand", "[name]", "Select the nearest game object."),
    action("delete", permit("world.objects"), "handleGameObjectDeleteCommand", "", "Delete the selected game object."),
    action("spawn", permit("world.objects"), "handleGameObjectSpawnCommand", "<entry-id> [save: 0|1]", "Spawn a game object by entry ID."),
    action("info", permit("world.objects"), "handleGameObjectInfoCommand", "", "Inspect the selected game object."),
    action("activate", permit("world.objects"), "handleGameObjectActivateCommand", "", "Activate the selected game object."),
    action("enable", permit("world.objects"), "handleGameObjectEnableCommand", "", "Toggle whether the selected game object is usable."),
    action("scale", permit("world.objects"), "handleGameObjectScaleCommand", "<scale>", "Set the selected game object's scale."),
    action("animprogress", permit("world.objects"), "handleGameObjectAnimProgressCommand", "[progress]", "Set the selected game object's animation progress.", "animation"),
    action("export", permit("world.objects"), "handleGameObjectExportCommand", "", "Show the selected game object's placement and rotation."),
    action("move", permit("world.objects"), "handleGameObjectMoveCommand", "", "Move the selected game object to your position."),
    action("rotate", permit("world.objects"), "handleGameObjectRotateCommand", "<x|y|o> <degrees>", "Set rotation around an axis in degrees."),
];

immutable ChatCommand[] battlegroundCommandTable = [
    action("setbgscore", permit("battleground.manage"), "handleSetBGScoreCommand", "<alliance|horde> <score>", "Set a below-win score in Warsong Gulch or Arathi Basin.", "score"),
    action("startbg", permit("battleground.manage"), "handleStartBGCommand", "", "Start the current battleground.", "start"),
    action("pausebg", permit("battleground.manage"), "handlePauseBGCommand", "[on|off]", "Pause or resume the countdown, combat, and objectives.", "pause"),
    action("bginfo", permit("battleground.manage"), "handleBattlegroundInfoCommand", "", "Show the current match and its status.", "status"),
    action("battleground", permit("battleground.manage"), "handleBattlegroundCommand", "", "Show the current match and available tools."),
    action("setworldstate", permit("battleground.manage"), "handleSetWorldStateCommand", "<id> <value>", "Set a world state in the current battleground.", "worldstate"),
    action("setworldstates", permit("battleground.manage"), "handleSetWorldStatesCommand", "<id> <value>", "Set a world state in the current battleground."),
    action("playsound", permit("battleground.manage"), "handlePlaySoundCommand", "<sound-id>", "Play a sound in the current battleground.", "sound"),
    action("setbfstatus", permit("battleground.manage"), "handleSetBattlefieldStatusCommand", "start", "Start the current battleground with the start action."),
    action("leave", permit("battleground.manage"), "handleBattlegroundExitCommand", "", "Leave the current battleground."),
    action("getqueue", permit("staff.admin"), "handleGetBattlegroundQueueCommand", "", "Show battlegroup queue and match counts.", "queue"),
    action("forcestart", permit("staff.admin"), "handleInitializeAllQueuedBattlegroundsCommand", "", "Start all queued battlegrounds."),
];

immutable ChatCommand[] npcCommandTable = [
    action("move", permit("world.creatures"), "handleNpcMoveCommand", "", "Move the selected creature's saved spawn to you."),
    action("spawntime", permit("world.creatures"), "handleNpcSpawnTimeCommand", "<seconds> [max]", "Save the selected creature's respawn time."),
    action("wander", permit("world.creatures"), "handleNpcWanderCommand", "<yards>", "Save how far the selected creature wanders."),
    action("movetype", permit("world.creatures"), "handleNpcMoveTypeCommand", "<idle|random|waypoint>", "Save how the selected creature moves."),
    action("faction", permit("world.creatures"), "handleNpcFactionCommand", "<faction-id>", "Save the faction of the selected creature's entry."),
    action("model", permit("world.creatures"), "handleNpcModelCommand", "<display-id>", "Save the model of the selected creature's entry."),
    action("vendoradditem", permit("world.creatures"), "handleItemCommand", "<item-id> [quantity] [extended-cost-id]", "Add an item to the selected vendor.", "sell"),
    action("vendorremoveitem", permit("world.creatures"), "handleItemRemoveCommand", "<item-id>", "Remove an item from the selected vendor.", "unsell"),
    action("flags", permit("world.creatures"), "handleNpcFlagCommand", "<flags>", "Set the selected NPC's flags."),
    action("emote", permit("world.creatures"), "handleEmoteCommand", "[emote]", "Set the selected NPC's emote state."),
    action("delete", permit("world.creatures"), "handleDeleteCommand", "", "Delete the selected creature and its saved spawn."),
    action("info", permit("world.creatures"), "handleNpcInfoCommand", "", "Inspect the selected NPC."),
    action("addAgent", permit("world.creatures"), "handleNpcAddAgentCommand", "<spell-id> <self|victim> <repeat-ms>", "Add a spell to the selected NPC’s shared combat list.", "ai-add"),
    shortcut("traineradd", "addtrainerspell"),
    action("listAgent", permit("world.creatures"), "handleListAiAgentCommand", "", "Show the selected creature's scripts and combat spells.", "ai"),
    action("say", permit("world.creatures"), "handleMonsterSayCommand", "<message>", "Make the selected NPC say a message."),
    action("yell", permit("world.creatures"), "handleMonsterYellCommand", "<message>", "Make the selected NPC yell a message."),
    action("come", permit("world.creatures"), "handleNpcComeCommand", "", "Move the selected NPC to your position."),
    action("return", permit("world.creatures"), "handleNpcReturnCommand", "", "Send the selected NPC back to its spawn point."),
    action("spawn", permit("world.creatures"), "handleCreatureSpawnCommand", "<entry-id>", "Create a saved creature spawn."),
    action("respawn", permit("world.creatures"), "handleCreatureRespawnCommand", "", "Respawn the selected creature."),
    action("link-info", permit("world.creatures"), "handleNpcLinkInfoCommand", "", "Inspect the selected creature’s active spawn links."),
    action("spawnlink", permit("world.creatures"), "handleNpcSpawnLinkCommand", "<leader-spawn|0> [flags]", "Save a link to a leader spawn, or clear it with 0.", "link"),
    action("possess", permit("world.creatures"), "handleNpcPossessCommand", "", "Take control of the selected NPC."),
    action("unpossess", permit("world.creatures"), "handleNpcUnPossessCommand", "", "Release control of a possessed NPC."),
    action("select", permit("world.creatures"), "handleNpcSelectCommand", "", "Select the closest NPC."),
    action("npcfollow", permit("character.modify"), "handleNpcFollowCommand", "", "Make the selected NPC follow you.", "follow"),
    action("nullfollow", permit("character.modify"), "handleNullFollowCommand", "", "Stop the selected NPC from following.", "unfollow"),
    action("formationlink1", permit("world.creatures"), "handleFormationLeaderCommand", "", "Select the leader for a formation edit.", "formation-leader"),
    action("formationlink2", permit("world.creatures"), "handleFormationAddCommand", "[yards] [degrees]", "Save the selected creature as a follower of the chosen leader.", "formation-add"),
    action("formationclear", permit("world.creatures"), "handleFormationClearCommand", "", "Clear the selected spawn’s saved formation link.", "formation-remove"),
];

immutable ChatCommand[] cheatCommandTable = [
    action("status", permit("testing.cheats"), "handleShowCheatsCommand", "", "Show active testing toggles."),
    action("taxi", permit("testing.cheats"), "handleTaxiCheatCommand", "<on|off>", "Toggle access to all flight paths."),
    action("cooldown", permit("testing.cheats"), "handleCooldownCheatCommand", "[on|off]", "Toggle spell cooldowns."),
    action("casttime", permit("testing.cheats"), "handleCastTimeCheatCommand", "[on|off]", "Toggle instant casts."),
    action("power", permit("testing.cheats"), "handlePowerCheatCommand", "[on|off]", "Toggle free spell casts."),
    action("god", permit("testing.cheats"), "handleGodModeCommand", "[on|off]", "Toggle damage immunity."),
    isTbc
        ? action("fly", permit("testing.cheats"), "handleFlyCheatCommand", "[on|off]", "Toggle flying anywhere.")
        : unavailable("fly", permit("testing.cheats"), "Player flight is unavailable in this client."),
    action("explore", permit("testing.cheats"), "handleExploreCheatCommand", "<on|off>", "Reveal or clear map exploration."),
    isTbc
        ? action("flyspeed", permit("testing.cheats"), "handleFlySpeedCheatCommand", "<speed>", "Set the flight speed (0: normal).")
        : unavailable("flyspeed", permit("testing.cheats"), "Player flight is unavailable in this client."),
    action("stack", permit("testing.cheats"), "handleAuraStackCommand", "<spell-id> <stacks>", "Set the stack count of an active aura on a player."),
    action("triggerpass", permit("testing.cheats"), "handleTriggerpassCheatCommand", "[on|off]", "Toggle bypass of area trigger requirements.", "skip-requirements"),
];

immutable ChatCommand[] accountCommandTable = [
    action("mute", permit("account.moderate"), "handleAccountMuteCommand", "<account> <duration>", "Mute an account for a duration."),
    action("unmute", permit("account.moderate"), "handleAccountUnmuteCommand", "<account>", "Remove an account mute."),
];

immutable ChatCommand[] honorCommandTable = [
    action("addpoints", permit("character.modify"), "handleAddHonorCommand", "<points>", "Add honor to the selected player."),
    action("addkills", permit("character.modify"), "handleAddKillCommand", "<kills>", "Add honorable kills to the selected player."),
    action("globaldailyupdate", permit("character.modify"), "handleGlobalHonorDailyMaintenanceCommand", "", "Run the daily honor update for the realm."),
    action("singledailyupdate", permit("character.modify"), "handleNextDayCommand", "", "Run the daily honor update for the selected player."),
    action("pvpcredit", permit("character.modify"), "handlePvpCreditCommand", "<rank> <points>", "Send a test PvP credit notification."),
];

immutable ChatCommand[] petCommandTable = [
    action("createpet", permit("character.modify"), "handleCreatePetCommand", "<creature-entry>", "Create a persistent pet for the selected hunter.", "create"),
    action("renamepet", permit("character.modify"), "handleRenamePetCommand", "<name>", "Rename your pet.", "rename"),
    action("addspell", permit("character.modify"), "handleAddPetSpellCommand", "<spell-id>", "Teach a spell to the selected player's pet.", "teach"),
    action("removespell", permit("character.modify"), "handleRemovePetSpellCommand", "<spell-id>", "Remove a spell from the selected player's pet.", "forget"),
    action("spawnbot", permit("world.creatures"), "handleSummonHelperCommand", "<creature-entry> [seconds]", "Summon a temporary guardian that follows you.", "helper"),
];

immutable ChatCommand[] recallCommandTable = [
    action("list", permit("world.quests"), "handleRecallListCommand", "", "List saved locations."),
    action("port", permit("world.quests"), "handleRecallGoCommand", "<name>", "Teleport to a saved location.", "go"),
    action("add", permit("world.quests"), "handleRecallAddCommand", "<name>", "Save your current location."),
    action("del", permit("world.quests"), "handleRecallDelCommand", "<name>", "Delete a saved location.", "delete"),
    action("portplayer", permit("character.modify"), "handleRecallPortPlayerCommand", "<name> <location>", "Send a player to a saved location."),
];

immutable ChatCommand[] questCommandTable = [
    action("addboth", permit("world.quests"), "handleQuestAddBothCommand", "<quest-id>", "Make the selected NPC start and finish a quest.", "add-both"),
    action("addfinish", permit("world.quests"), "handleQuestAddFinishCommand", "<quest-id>", "Make the selected NPC finish a quest.", "add-finish"),
    action("addstart", permit("world.quests"), "handleQuestAddStartCommand", "<quest-id>", "Make the selected NPC start a quest.", "add-start"),
    action("delboth", permit("world.quests"), "handleQuestDelBothCommand", "<quest-id>", "Remove both quest relationships from the selected NPC.", "remove-both"),
    action("delfinish", permit("world.quests"), "handleQuestDelFinishCommand", "<quest-id>", "Remove a quest's finish relationship from the selected NPC.", "remove-finish"),
    action("delstart", permit("world.quests"), "handleQuestDelStartCommand", "<quest-id>", "Remove a quest's start relationship from the selected NPC.", "remove-start"),
    action("complete", permit("world.quests"), "handleQuestFinishCommand", "<quest-id>", "Complete a quest for the selected player."),
    action("finisher", permit("world.quests"), "handleQuestFinisherCommand", "<quest-id>", "Find NPCs or objects that finish a quest."),
    action("item", permit("world.quests"), "handleQuestItemCommand", "<quest-id>", "List the items a quest requires."),
    action("list", permit("world.quests"), "handleQuestListCommand", "[entry-id]", "List quests for a player or quest giver."),
    action("load", permit("world.quests"), "handleQuestLoadCommand", "", "Reload quest definitions and giver relationships.", "reload"),
    action("lookup", permit("world.quests"), "handleQuestLookupCommand", "<search>", "Search quests by title."),
    action("giver", permit("world.quests"), "handleQuestGiverCommand", "<quest-id>", "Find NPCs or objects that start a quest."),
    action("remove", permit("world.quests"), "handleQuestRemoveCommand", "<quest-id>", "Remove a quest from the selected player's log."),
    action("reward", permit("world.quests"), "handleQuestRewardCommand", "<quest-id>", "Show a quest's rewards."),
    action("status", permit("world.quests"), "handleQuestStatusCommand", "<quest-id>", "Show the selected player's status for a quest."),
    action("spawn", permit("world.quests"), "handleQuestSpawnCommand", "<quest-id>", "Teleport to a spawn associated with a quest."),
    action("start", permit("world.quests"), "handleQuestStartCommand", "<quest-id>", "Start a quest for the selected player."),
];

immutable ChatCommand[] tuneCommandTable = [
    action("show", permit("server.manage"), "handleTuneShowCommand", "[key-start]", "List scripts' tunable numbers: value, default, source."),
    action("set", permit("server.manage"), "handleTuneSetCommand", "<key> <value>", "Change a script's number until the next reload (not saved)."),
    action("reload", permit("server.manage"), "handleTuneReloadCommand", "", "Read the scripts' numbers from script_tunable again."),
];

immutable ChatCommand[] clusterCommandTable = [
    action("status", permit("server.manage"), "handleClusterStatusCommand", "",
        "Show the cluster's nodes, roles, links, players, region owners and this node's handoffs."),
];

immutable ChatCommand[] serverCommandTable = [
    action("setmotd", permit("server.manage"), "handleSetMotdCommand", "[message]", "Set the message of the day.", "motd"),
    action("rehash", permit("staff.admin"), "handleRehashCommand", "", "Reload server configuration.", "reload-config"),
    action("reloadtable", permit("server.manage"), "handleDbReloadCommand", "<table>", "Reload supported world data.", "reload-data"),
    action("shutdown", permit("staff.admin"), "handleShutdownCommand", "[seconds]", "Schedule a server shutdown in seconds."),
    action("restart", permit("staff.admin"), "handleShutdownRestartCommand", "[seconds]", "Schedule a server restart in seconds."),
    action("cancelshutdown", permit("staff.admin"), "handleCancelShutdownCommand", "", "Cancel a scheduled shutdown or restart.", "cancel"),
    action("save", permit("server.save"), "handleSaveCommand", "", "Save the selected player."),
    action("saveall", permit("server.save"), "handleSaveAllCommand", "", "Save online characters.", "save-all"),
    action("info", permit(""), "handleInfoCommand", "", "Show uptime and player counts.", "status"),
    action("netstatus", permit(""), "handleNetworkStatusCommand", "", "Show connection counts.", "network"),
];

immutable ChatCommand[] gmCommandTable = [
    action("list", permit(""), "handleGmListCommand", "", "List online staff."),
    action("off", permit("staff.tag"), "handleGmOffCommand", "", "Turn off the GM tag and whisper blocking."),
    action("on", permit("staff.tag"), "handleGmOnCommand", "", "Turn on the GM tag and whisper blocking."),
    action("whisperblock", permit("staff.tag"), "handleWhisperBlockCommand", "", "Block whispers while keeping the visible GM tag off.", "quiet"),
    action("allowwhispers", permit("staff.support"), "handleAllowWhispersCommand", "<name>", "Allow whispers from a player while in GM mode.", "allow"),
    action("blockwhispers", permit("staff.support"), "handleBlockWhispersCommand", "<name>", "Remove a player's whisper exception.", "block"),
];

immutable ChatCommand[] characterCommandTable = [
    action("learn", permit("character.learn"), "handleLearnCommand", "<spell-id|all>", "Teach a spell or the character's class spells."),
    action("unlearn", permit("character.learn"), "handleUnlearnCommand", "<spell-id>", "Remove a spell from the selected player."),
    action("learnlangs", permit("character.learn"), "handleLearnLanguagesCommand", "", "Teach the selected player every language."),
    action("learncrafts", permit("character.learn"), "handleLearnCraftsCommand", "", "Teach every profession at its cap."),
    action("learnrecipes", permit("character.learn"), "handleLearnRecipesCommand", "<profession>", "Teach a profession at its cap with every recipe."),
    action("learntalents", permit("character.learn"), "handleLearnTalentsCommand", "", "Teach every talent of the class at its highest rank."),
    action("resetlevel", permit("character.modify"), "handleResetLevelCommand", "", "Return the selected player to level 1 with no talents."),
    action("getskillinfo", permit("character.modify"), "handleGetSkillsInfoCommand", "", "Show the selected player's skills."),
    action("learnskill", permit("character.learn"), "handleLearnSkillCommand", "<skill-id> <value> [max]", "Teach a skill and set its value and cap."),
    action("advanceskill", permit("character.learn"), "handleModifySkillCommand", "<skill-id> [points]", "Raise a skill by the given number of points."),
    action("removeskill", permit("character.learn"), "handleRemoveSkillCommand", "<skill>", "Remove a skill."),
    action("increaseweaponskill", permit("character.learn"), "handleIncreaseWeaponSkillCommand", "[points]", "Raise the equipped weapon skill."),
    action("resetreputation", permit("world.creatures"), "handleResetReputationCommand", "", "Reset reputation to starting values."),
    action("resetspells", permit("character.learn"), "handleResetSpellsCommand", "", "Restore the character's starting spells."),
    action("resettalents", permit("character.learn"), "handleResetTalentsCommand", "", "Reset the character's talents."),
    action("resetskills", permit("character.learn"), "handleResetSkillsCommand", "", "Restore the character's starting skills."),
    action("additem", permit("character.modify"), "handleAddInvItemCommand", "<item-id> [count] [random-property]", "Give items to the selected player.", "give"),
    action("removeitem", permit("character.modify"), "handleRemoveItemCommand", "<item-id> [count]", "Remove items from the selected player.", "take"),
    action("boost", permit("character.modify"), "handleBoostCommand", "", "Boost the selected player to 58 (2.4.3) or 70 (3.3.5a), as Classic's boosts did."),
    action("additemset", permit("character.modify"), "handleAddItemSetCommand", "<set-id>", "Give an item set to the selected player."),
    action("advanceallskills", permit("character.learn"), "handleAdvanceAllSkillsCommand", "<points>", "Raise all skills by the given number of points."),
    action("getstanding", permit("character.modify"), "handleGetStandingCommand", "<faction-id>", "Show standing with a faction."),
    action("setstanding", permit("character.modify"), "handleSetStandingCommand", "<faction-id> <standing>", "Set standing with a faction."),
    action("showitems", permit("character.modify"), "handleShowItemsCommand", "", "List the selected player's items.", "items"),
    action("showskills", permit("character.modify"), "handleShowSkillsCommand", "", "List the selected player's skills.", "skills"),
    action("showinstances", permit("staff.admin"), "handleShowInstancesCommand", "", "List the selected player's saved instances."),
    action("rename", permit("character.modify"), "handleRenameCommand", "<old-name> <new-name>", "Rename a character."),
    action("forcerename", permit("character.modify"), "handleForceRenameCommand", "<name>", "Require a character to take a new name at login."),
    action("repairitems", permit("world.creatures"), "handleRepairItemsCommand", "", "Repair the selected player's equipment.", "repair"),
    isTbc
        ? action("settitle", permit("character.modify"), "handleSetTitleCommand", "<title>", "Give the selected player a title and show it.")
        : unavailable("settitle", permit("character.modify"), "Custom character titles are unavailable in this client."),
    isTbc
        ? action("removetitle", permit("character.modify"), "handleRemoveTitleCommand", "<title>", "Remove a title from the selected player.")
        : unavailable("removetitle", permit("character.modify"), "Character titles are unavailable in this client."),
    isTbc
        ? action("titles", permit("character.modify"), "handleShowTitlesCommand", "", "List the selected player's titles.")
        : unavailable("titles", permit("character.modify"), "Character titles are unavailable in this client."),
];

immutable ChatCommand[] lookupCommandTable = [
    action("item", permit("support.lookup"), "handleLookupItemCommand", "<search>", "Search items by name."),
    action("quest", permit("support.lookup"), "handleQuestLookupCommand", "<search>", "Search quests by title."),
    action("creature", permit("support.lookup"), "handleLookupCreatureCommand", "<search>", "Search creature templates by name."),
    action("object", permit("support.lookup"), "handleLookupObjectCommand", "<search>", "Search game object templates by name."),
    action("area", permit("support.lookup"), "handleLookupAreaCommand", "<search>", "Search zones and areas by name."),
    action("map", permit("support.lookup"), "handleLookupMapCommand", "<search>", "Search maps by name."),
    action("taxinode", permit("support.lookup"), "handleLookupTaxiNodeCommand", "<search>", "Search flight nodes by name."),
    isTbc
        ? action("title", permit("support.lookup"), "handleLookupTitleCommand", "<search>", "Search character titles by name.")
        : unavailable("title", permit("support.lookup"), "Character titles are unavailable in this client."),
    action("spell", permit("support.lookup"), "handleLookupSpellCommand", "<search>", "Search spells by name."),
    action("skill", permit("support.lookup"), "handleLookupSkillCommand", "<search>", "Search skills by name."),
    action("faction", permit("support.lookup"), "handleLookupFactionCommand", "<search>", "Search factions by name."),
];

immutable ChatCommand[] adminCommandTable = [
    action("castall", permit("staff.admin"), "handleCastAllCommand", "<spell-id>", "Make online players on this worker cast a spell."),
    action("dispelall", permit("staff.admin"), "handleDispelAllCommand", "[all: 0|1]", "Remove harmful or helpful auras from players on this worker."),
    action("renameallinvalidchars", permit("staff.admin"), "handleAuditNamesCommand", "[preview|apply]", "Review invalid offline names and mark them for rename.", "audit-names"),
    action("masssummon", permit("staff.admin"), "handleMassSummonCommand", "", "Summon online players to your position."),
    action("playall", permit("staff.admin"), "handleGlobalPlaySoundCommand", "<sound-id>", "Play a sound for all players."),
];

immutable ChatCommand[] kickCommandTable = [
    action("byplayer", permit("staff.disconnect"), "handleKillByPlayerCommand", "<character>", "Disconnect a player by character name.", "player"),
    action("byaccount", permit("staff.disconnect"), "handleKillBySessionCommand", "<account>", "Disconnect a session by account name.", "account"),
    action("byip", permit("staff.disconnect"), "handleKillByIpCommand", "<ip-address>", "Disconnect sessions from an IP address.", "ip"),
];

immutable ChatCommand[] banCommandTable = [
    action("ip", permit("account.moderate"), "handleIpBanCommand", "<ip-address> <duration> [reason]", "Ban an IP address."),
    action("character", permit("account.moderate"), "handleBanCharacterCommand", "<character> <duration> <reason>", "Ban a character's account."),
    action("account", permit("account.moderate"), "handleAccountBannedCommand", "<account> <duration> [reason]", "Ban an account."),
    action("list", permit("account.moderate"), "handleBanListCommand", "[accounts|ips]", "List the bans in force."),
    action("info", permit("account.moderate"), "handleBanInfoCommand", "<account|character>", "Show an account's bans."),
];

immutable ChatCommand[] unbanCommandTable = [
    action("ip", permit("account.moderate"), "handleIpUnbanCommand", "<ip-address>", "Remove a ban from an IP address."),
    action("character", permit("staff.admin"), "handleUnBanCharacterCommand", "<character>", "Remove a ban from a character's account."),
    action("account", permit("staff.admin"), "handleAccountUnbanCommand", "<account>", "Remove a ban from an account."),
];

immutable ChatCommand[] instanceCommandTable = [
    action("reset", permit("staff.admin"), "handleResetInstanceCommand", "[instance-id]", "Remove one saved instance from the selected player."),
    action("resetall", permit("character.modify"), "handleResetAllInstancesCommand", "", "Remove all saved instances from the selected player."),
    action("shutdown", permit("staff.admin"), "handleShutdownInstanceCommand", "[instance-id]", "Close an instance by ID, or the current instance."),
    action("info", permit("character.modify"), "handleGetInstanceInfoCommand", "[instance-id]", "Inspect an instance by ID, or the current instance."),
    action("exit", permit("character.modify"), "handleExitInstanceCommand", "", "Return to the instance entrance."),
];

immutable ChatCommand[] arenaCommandTable = () {
  static if (isTbc) // 2.4.3's arena commands (`dmangos.world.gm.arena`)
    return [
    action("testing", permit("battleground.manage"), "handleArenaTestingCommand", "<on|off>", "Make every arena match one against one, for testing."),
    action("join", permit("battleground.manage"), "handleArenaJoinCommand", "<2|3|5> [rated]", "Queue for an arena without a battlemaster."),
    shortcut("forcestart", "battleground forcestart"),
    shortcut("start", "battleground startbg"),
    shortcut("pause", "battleground pausebg"),
    shortcut("status", "battleground bginfo"),
    shortcut("queue", "battleground getqueue"),
    shortcut("leave", "battleground leave"),
    action("end", permit("battleground.manage"), "handleArenaEndCommand", "<gold|green|draw>", "End the current arena match with a winner."),
    action("createteam", permit("battleground.manage"), "handleArenaCreateTeamCommand", "<2|3|5> <name>", "Found a team for the selected player, without a charter."),
    action("addmember", permit("battleground.manage"), "handleArenaAddMemberCommand", "<team>", "Add the selected player to a team."),
    action("removemember", permit("battleground.manage"), "handleArenaRemoveMemberCommand", "<team> <player>", "Remove a member from a team."),
    action("setteamleader", permit("battleground.manage"), "handleArenaSetTeamLeaderCommand", "<team> <player>", "Make a member the team's captain.", "captain"),
    action("rename", permit("battleground.manage"), "handleArenaRenameCommand", "<team> <name>", "Rename a team."),
    action("disband", permit("battleground.manage"), "handleArenaDisbandCommand", "<team>", "Disband a team."),
    action("setrating", permit("battleground.manage"), "handleArenaSetRatingCommand", "<team> <rating> [members]", "Set a team's rating, and its members' with members.", "rating"),
    action("resetallratings", permit("staff.admin"), "handleArenaResetAllRatingsCommand", "", "Rate every team and member as new."),
    action("info", permit("battleground.manage"), "handleArenaInfoCommand", "<team>", "Show a team and its members."),
    action("list", permit("battleground.manage"), "handleArenaListCommand", "", "List every arena team."),
    action("points", permit("staff.admin"), "handleArenaPointsCommand", "", "Pay the week's arena points now."),
    action("addpoints", permit("character.modify"), "handleArenaAddPointsCommand", "<points>", "Give arena points to the selected player."),
];
  else
    return [
    unavailable("createteam", permit("battleground.manage"), "Rated arena teams are unavailable in this client."),
    unavailable("setteamleader", permit("battleground.manage"), "Rated arena teams are unavailable in this client."),
    unavailable("resetallratings", permit("staff.admin"), "Rated arena teams are unavailable in this client."),
];
}();

immutable ChatCommand[] sendCommandTable = [
    action("mail", permit("character.modify"), "handleSendMailCommand", "<player> <text>", "Mail a letter to a character."),
    action("items", permit("character.modify"), "handleSendItemsCommand", "<player> <item-id|item-link> [count]", "Mail items to a character."),
    action("money", permit("character.modify"), "handleSendMoneyCommand", "<player> <copper>", "Mail money to a character."),
];

immutable ChatCommand[] travelCommandTable = [
    shortcut("coords", "worldport"),
    shortcut("player", "appear"),
    shortcut("summon", "summon"),
    action("creature", permit("world.teleport"), "handleGoCreatureCommand", "<spawn-id>", "Teleport to a creature's spawn."),
    action("npc", permit("world.teleport"), "handleGoCreatureEntryCommand", "<entry>", "Teleport to the nearest spawn of a creature."),
    action("object", permit("world.teleport"), "handleGoObjectCommand", "<spawn-id>", "Teleport to a game object's spawn."),
    action("gobject", permit("world.teleport"), "handleGoObjectEntryCommand", "<entry>", "Teleport to the nearest spawn of a game object."),
    action("xyz", permit("world.teleport"), "handleGoXyzCommand", "<x> <y> [z]", "Teleport to coordinates on the current map."),
    action("offset", permit("world.teleport"), "handleGoOffsetCommand", "<forward> [right] [up]", "Move by an offset from where you stand."),
    action("graveyard", permit("world.teleport"), "handleGoGraveyardCommand", "<id>", "Teleport to a graveyard."),
    action("taxinode", permit("world.teleport"), "handleGoTaxiNodeCommand", "<id>", "Teleport to a flight node."),
    action("back", permit("world.teleport"), "handleGoBackCommand", "", "Return to where your last teleport started."),
];

immutable ChatCommand[] accessCommandTable = [
    action("whoami", permit(""), "handleGmAccessInfoCommand", "", "Show your roles and capabilities.", "status"),
    action("grant", roleAdministration, "handleGmAccessGrantCommand", "<account> <role>", "Assign a role to an account."),
    action("revoke", roleAdministration, "handleGmAccessRevokeCommand", "<account> <role>", "Remove a role from an account."),
];

/// The whole catalog, the top-level rows.
immutable ChatCommand[] commandTable = [
    action("commands", permit(""), "handleCommandsCommand", "[command or prefix]", "Find commands you can use."),
    action("help", permit(""), "handleHelpCommand", "[command]", "Show syntax and details for a command."),
    action("announce", permit("staff.announce"), "handleAnnounceCommand", "<message>", "Send a realm-wide chat announcement."),
    action("wannounce", permit("staff.announce"), "handleScreenAnnounceCommand", "<message>", "Send a realm-wide on-screen announcement."),
    action("appear", permit("world.teleport"), "handleAppearCommand", "<name>", "Teleport to a player."),
    action("summon", permit("world.teleport"), "handleSummonCommand", "<name>", "Bring a player to your location."),
    action("kill", permit("character.combat"), "handleKillCommand", "", "Kill the selected unit."),
    action("combatstop", permit("character.combat"), "handleCombatStopCommand", "", "Take the selected player out of combat."),
    action("aura", permit("character.modify"), "handleAuraCommand", "<spell-id>", "Put a spell's aura on the selected player."),
    action("unaura", permit("character.modify"), "handleUnauraCommand", "<spell-id>", "Remove one aura from the selected player."),
    action("auras", permit("character.modify"), "handleListAurasCommand", "", "List the selected player's auras."),
    action("cooldown", permit("character.modify"), "handleClearCooldownCommand", "<spell-id>", "Clear one spell's cooldown for the selected player."),
    action("unstuck", permit("character.modify"), "handleUnstuckCommand", "", "Send the selected player to its hearthstone's place."),
    action("killplr", permit("character.combat"), "handleKillByPlrCommand", "<character>", "Kill a player by name."),
    action("revive", permit("character.combat"), "handleReviveCommand", "", "Resurrect the selected player or yourself."),
    action("reviveplr", permit("character.combat"), "handleReviveByNameCommand", "<character>", "Resurrect a player by name."),
    action("demorph", permit("character.modify"), "handleDeMorphCommand", "", "Restore your normal appearance."),
    action("mount", permit("character.modify"), "handleMountCommand", "<display-id>", "Mount the selected player with a display ID."),
    action("dismount", permit("character.mount"), "handleDismountCommand", "", "Dismount the selected unit or yourself."),
    action("gps", permit(""), "handleGpsCommand", "", "Show your position or the selected unit’s position.", "where"),
    action("scourge", permit("staff.admin"), "handleScourgeCommand", "[status|start|stop]", "Check or control the Scourge Invasion."),
    isTbc
        ? action("sunsreach", permit("staff.admin"), "handleSunsReachCommand", "[status|phase <0-3>|works <bits>|counter <counter> <count>]", "Check or set the Sun's Reach reclamation.")
        : unavailable("sunsreach", permit("staff.admin"), "The Sun's Reach reclamation is unavailable in this client."),
    action("worldport", permit("world.teleport"), "handleWorldPortCommand", "<map> <x> <y> <z>", "Teleport to map coordinates."),
    action("start", permit("character.modify"), "handleStartCommand", "[race]", "Teleport to a racial starting area."),
    action("invincible", permit("staff.presence"), "handleInvincibleCommand", "", "Toggle invincibility."),
    action("invisible", permit("staff.presence"), "handleInvisibleCommand", "", "Toggle invisibility and invincibility."),
    action("playerinfo", permit("character.modify"), "handlePlayerInfoCommand", "[name]", "Inspect a character and their account."),
    action("levelup", permit("character.modify"), "handleLevelUpCommand", "[levels]", "Raise the selected player's level."),
    section("modify", modifyCommandTable),
    section("waypoint", waypointCommandTable, "wp"),
    section("debug", debugCommandTable),
    section("gm", gmCommandTable),
    section("gmTicket", gmTicketCommandTable, "ticket"),
    section("gobject", gameObjectCommandTable, "object"),
    section("battleground", battlegroundCommandTable, "bg"),
    section("npc", npcCommandTable),
    section("cheat", cheatCommandTable),
    section("account", accountCommandTable),
    section("honor", honorCommandTable),
    section("quest", questCommandTable),
    section("pet", petCommandTable),
    section("recall", recallCommandTable),
    section("guild", guildCommandTable),
    section("server", serverCommandTable),
    section("cluster", clusterCommandTable),
    section("tune", tuneCommandTable),
    section("character", characterCommandTable),
    section("lookup", lookupCommandTable),
    section("admin", adminCommandTable),
    section("kick", kickCommandTable),
    section("ban", banCommandTable),
    section("unban", unbanCommandTable),
    section("instance", instanceCommandTable),
    section("arena", arenaCommandTable),
    action("kickplayer", permit("staff.discipline"), "handleKickCommand", "<name> [kick-reason]", "Disconnect a player with an optional reason."),
    action("gmannounce", permit("staff.announce"), "handleGmAnnounceCommand", "<message>", "Send a message to online staff."),
    action("clearcooldowns", permit("character.modify"), "handleClearCooldownsCommand", "", "Clear the selected player's spell cooldowns."),
    action("removeauras", permit("character.modify"), "handleRemoveAurasCommand", "", "Remove auras from the selected unit."),
    action("paralyze", permit("staff.discipline"), "handleParalyzeCommand", "", "Root the selected player."),
    action("freeze", permit("staff.discipline"), "handleFreezeCommand", "", "Stun the selected player until unfrozen."),
    action("unfreeze", permit("staff.discipline"), "handleUnfreezeCommand", "", "Free a frozen player."),
    action("listfreeze", permit("staff.discipline"), "handleListFreezeCommand", "", "List the frozen players."),
    action("unparalyze", permit("staff.discipline"), "handleUnParalyzeCommand", "", "Release the selected player's root."),
    action("gotrig", permit("world.teleport"), "handleTriggerCommand", "<trigger-id> [instance-id]", "Teleport to an area trigger."),
    action("modperiod", permit("world.objects"), "handleTransportPeriodCommand", "<period-ms>", "Save the current ship or zeppelin’s circuit time.", "transport-period"),
    action("logcomment", permit("support.lookup"), "handleGmLogCommentCommand", "<comment>", "Write a note to the GM log."),
    action("removesickness", permit("character.modify"), "handleRemoveResurrectionSicknessAuraCommand", "", "Remove resurrection sickness."),
    action("fixscale", permit("character.modify"), "handleFixScaleCommand", "[scale]", "Set the selected unit's scale."),
    action("addtrainerspell", permit("world.trainers"), "handleAddTrainerSpellCommand", "<teaching-spell-id> [copper] [level]", "Add a lesson to the selected trainer."),
    section("travel", travelCommandTable, "go"),
    section("send", sendCommandTable),
    section("group", groupCommandTable),
    section("event", eventCommandTable),
    section("access", accessCommandTable),
    shortcut("learn", "character learn"),
    action("makgora", realmRule, "handleMakgoraCommand", "[I Agree]",
        "Challenge the selected player to a duel to the death, or accept one (Hardcore)."),
    action("selffound", realmRule, "handleSelfFoundCommand", "[on|leave]",
        "Take up Self-Found at level 1 (no trading, auction house or mail), or give it up for good (Hardcore)."),
    action("legacy", realmRule, "handleLegacyCommand", "", "List your Legacy Points and Challenges (Forever)."),
];
