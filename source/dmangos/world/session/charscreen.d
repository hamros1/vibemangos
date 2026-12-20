/**
 * The character screen's handlers:
 * the character list, creation, deletion, and entering the world.
 *
 * `CharacterScreenHandlers` is mixed into `dmangos.world.character.Character`.
 * Its handlers are members of the session: they use its state (`account`,
 * `context`, `player`) and helpers (`send`, `sendUpdate`) directly, and resolve
 * `Handles` and `WorldState` where they are mixed in.
 *
 * Character creation checks the request (name, looks, limits, factions),
 * then `dmangos.world.character.playercreate` builds the character. Deletion checks
 * ownership and guild leadership, then removes the character's rows.
 * Logging in loads the character
 * (`dmangos.world.character.player`), the client is told the map and position, gets its
 * spellbook, action bars and other settings, and then the update packet that
 * creates its items and its player.
 */
module dmangos.world.session.charscreen;

import dmangos.clientversion : isWotlk;

/// See the module documentation.
mixin template CharacterScreenHandlers()
{
    import dmangos.protocol.charscreen : ClientCharRename;
    import core.time : seconds;
    import dmangos.cluster.ownership : IdKind;
    import dmangos.world.character.player : CharacterData;
    import dmangos.timer : IntervalTimer;
    import std.algorithm.iteration : map;
    import std.algorithm.searching : canFind;
    import std.array : array;
    import std.format : format;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.log;
    import dmangos.world.character.charenum : buildCharacterEntry;
    import dmangos.world.session.charscreen : gameTimeBits, motdLines;
    import dmangos.world.data.clientdata : Team;
    import dmangos.world.core.names;
    import dmangos.world.objects : lowGuid;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets;
    import dmangos.world.character.player : HomeBind, PlayerState;
    import dmangos.world.character.playercreate : CharacterBuilder, CreateRequest, KnownAbilities, NewCharacter,
        validateAppearance;
    import dmangos.world.data.worlddata : toLowerName;

private:
    /// 2.4.3's client answers `SMSG_TIME_SYNC_REQ` (its counter and its clock): taken, not used yet.
    @Handles(Opcode.CMSG_TIME_SYNC_RESP, WorldState.inWorld)
    void handleTimeSyncResponse(ref imported!"dmangos.bytes".ByteReader response)
    {
    }

    /// 2.4.3's client asks whether its realm is being split, on the character screen: it is not (`realmSplit`).
    @Handles(Opcode.CMSG_REALM_SPLIT, WorldState.characterScreen)
    void handleRealmSplit(ref imported!"dmangos.bytes".ByteReader request)
    {
        deliver(imported!"dmangos.protocol.login".realmSplit(request.remaining >= 4 ? request.read!uint : 0));
    }

    static if (imported!"dmangos.clientversion".isWotlk)
    {
        /// 3.3.5a's character screen asks when the account's settings were saved: their types 0, 2, 4 (the
        /// client loads none of them, key bindings among them, until told: `Packet_SMSG_ACCOUNT_DATA_TIMES`).
        @Handles(Opcode.CMSG_READY_FOR_ACCOUNT_DATA_TIMES, WorldState.characterScreen)
        void handleReadyForAccountDataTimes()
        {
            enum uint accountTypes = 0x15;
            deliver(imported!"dmangos.protocol.login".accountDataTimes(cast(uint) env.unixTime, accountTypes,
                env.worldDatabase.accountDataTimes(false, account.id)));
        }

        /// ... and downloads those the server has newer: the account's, before a character is chosen.
        @Handles(Opcode.CMSG_REQUEST_ACCOUNT_DATA, WorldState.characterScreen)
        void handleRequestAccountDataAtCharacterScreen(const imported!"dmangos.protocol.session".ClientRequestAccountData request)
        {
            enum uint accountTypes = 0x15;
            if (request.type >= 8 || !((1u << request.type) & accountTypes))
                return;
            deliver(imported!"dmangos.protocol.client".updateAccountData(request.type,
                env.worldDatabase.accountData(perCharacter: false, account.id, request.type), 0,
                env.worldDatabase.accountDataTimes(false, account.id)[request.type]));
        }

        /// ... and uploads those it has newer.
        @Handles(Opcode.CMSG_UPDATE_ACCOUNT_DATA, WorldState.characterScreen)
        void handleUpdateAccountDataAtCharacterScreen(const imported!"dmangos.protocol.session".ClientUpdateAccountData request)
        {
            import std.zlib : uncompress;

            enum uint accountTypes = 0x15;
            if (request.type >= 8 || !((1u << request.type) & accountTypes) || request.size > 0xFFFF)
                return;
            const(ubyte)[] data;
            if (request.size)
            {
                try
                    data = cast(const(ubyte)[]) uncompress(request.data, request.size);
                catch (Exception e)
                    return;
                while (data.length && data[$ - 1] == 0)
                    data = data[0 .. $ - 1];
            }
            env.worldDatabase.saveAccountData(perCharacter: false, account.id, request.type, env.unixTime, data);
        }
    }

    @Handles(Opcode.CMSG_CHAR_ENUM, WorldState.characterScreen)
    void handleCharEnum()
    {
        if (!admitted)
        {
            characterListWaiting = true;
            return;
        }
        ServerCharEnum list;
        foreach (ref record; env.worldDatabase.characters(account.id))
        {
            if (list.characters.length == maxCharactersPerRealm)
            {
                error!"account %s has more than %s characters; only the first %s are listed"(account.id,
                    maxCharactersPerRealm, maxCharactersPerRealm);
                break;
            }
            auto entry = buildCharacterEntry(record, env.worldData);
            if (entry.isNull)
            {
                error!"character %s ('%s') has an invalid race/class pair (%s/%s); not listed"(record.guid,
                    record.name, record.race, record.classId);
                continue;
            }
            entry.get.guid = context.playerGuid(record.guid);
            list.characters ~= entry.get;
        }
        send(list);
    }

    @Handles(Opcode.CMSG_CHAR_CREATE, WorldState.characterScreen)
    void handleCharCreate(const ClientCharCreate request)
    {
        import dmangos.mysql : DatabaseException;

        ubyte result;
        try
            result = createCharacter(request);
        catch (DatabaseException failure)
        {
            warning!"account %s could not save character creation: %s"(account.id, failure.msg);
            result = CharacterResponse.CHAR_CREATE_ERROR;
        }
        send(ServerCharCreate(result));
    }

    private AccountLevel accountRankForCharacterScreen()
    {
        import dmangos.world.gm.access : readGmAccess;

        return readGmAccess(env.worldDatabase, account.id).rank();
    }

    /**
     * Whether `race`'s faction takes a new character from this account: under the Classic realms' faction balance
     * restriction (`classic_changes.faction_balance_percent`), not if it has more than that share of the realm's
     * characters of level 10 and up, unless the account has one of that faction there already.
     */
    private bool factionOpen(ubyte race)
    {
        const percent = env.settings.classicChanges.factionBalancePercent;
        if (!percent)
            return true;
        const team = env.clientData.teamForRace(race);
        ulong ours, all;
        foreach (other, count; env.worldDatabase.raceCounts(10))
        {
            all += count;
            if (env.clientData.teamForRace(other) == team)
                ours += count;
        }
        if (ours * 100 <= all * percent)
            return true;
        foreach (other; env.worldDatabase.characterRaces(account.id))
            if (env.clientData.teamForRace(other) == team)
                return true;
        return false;
    }

    /// Creates a character as the client asked; returns the result code for `SMSG_CHAR_CREATE`.
    ubyte createCharacter(const ref ClientCharCreate request)
    {
        import dmangos.world.data.database : NameChangeResult;

        alias R = CharacterResponse;
        const config = env.settings;
        if (!admitted) // in a cluster, the account may still be in the world on another node
            return R.CHAR_CREATE_ERROR;
        const rank = accountRankForCharacterScreen();
        const isPlayer = rank == AccountLevel.player;

        if (isPlayer && config.charactersCreatingDisabled)
        {
            const team = env.clientData.teamForRace(request.race);
            if ((team == Team.alliance && (config.charactersCreatingDisabled & 1))
                || (team == Team.horde && (config.charactersCreatingDisabled & 2)))
                return R.CHAR_CREATE_DISABLED;
        }
        if (env.clientData.classes.lookup(request.classId) is null || env.clientData.races.lookup(request.race) is null)
        {
            error!"account %s tried to create a character of invalid class %s or race %s"(account.id, request.classId,
                request.race);
            return R.CHAR_CREATE_FAILED;
        }
        if (!validateAppearance(env.clientData, request.race, request.gender, request.hairStyle, request.hairColor,
            request.face, request.facialHair, request.skin))
        {
            error!"account %s tried to create a character with an invalid appearance"(account.id);
            return R.CHAR_CREATE_FAILED;
        }

        string name = request.name;
        if (!normalizePlayerName(name))
            return CharNameResult.CHAR_NAME_NO_NAME;
        const nameResult = checkPlayerName(name, config.minPlayerName, config.strictPlayerNames, config.realmZone);
        if (nameResult != CharNameResult.CHAR_NAME_SUCCESS)
            return nameResult;
        if (isPlayer && (toLowerName(name) in env.worldData.reservedNames) !is null)
            return CharNameResult.CHAR_NAME_RESERVED;
        if (env.worldDatabase.nameTaken(name))
            return R.CHAR_CREATE_NAME_IN_USE;
        if (env.worldDatabase.accountCharacterTotal(account.id) >= config.charactersPerAccount)
            return R.CHAR_CREATE_ACCOUNT_LIMIT;
        const realmCount = env.worldDatabase.realmCharacterCount(account.id);
        if (realmCount >= config.charactersPerRealm)
            return R.CHAR_CREATE_SERVER_LIMIT;
        import dmangos.world.core.defines : deathKnight, deathKnightLevel;

        static if (imported!"dmangos.clientversion".isWotlk)
            if (request.classId == deathKnight && isPlayer)
            {
                // Patch 3.0.2: a Death Knight once the account has a level 55 character on the realm, and one there.
                bool levelMet;
                foreach (other; env.worldDatabase.characterClassLevels(account.id))
                {
                    if (other[0] == deathKnight)
                        return R.CHAR_CREATE_UNIQUE_CLASS_LIMIT;
                    levelMet |= other[1] >= deathKnightLevel;
                }
                if (!levelMet && !config.classicChanges.deathKnightWithoutLevel)
                    return R.CHAR_CREATE_LEVEL_REQUIREMENT;
            }

        // GameType 1 (PvP), 8 (RP-PvP) and 16 (FFA PvP) are PvP realms.
        const pvpRealm = config.gameType == 1 || config.gameType == 8 || config.gameType == 16;
        const allowTwoSide = !pvpRealm || config.allowTwoSideAccounts || !isPlayer;
        if (pvpRealm && isPlayer && !factionOpen(request.race))
            return R.CHAR_CREATE_DISABLED;
        bool haveSameRace;
        if (!allowTwoSide || config.skipCinematics == 1)
        {
            const races = env.worldDatabase.characterRaces(account.id);
            if (races.length)
            {
                if (!allowTwoSide && (races[0] == 0
                    || env.clientData.teamForRace(races[0]) != env.clientData.teamForRace(request.race)))
                    return R.CHAR_CREATE_PVP_TEAMS_VIOLATION;
                // Any of its characters (CMaNGOS's loop starts at the second row: the first one's race was missed,
                // audit 2026-12-01).
                haveSameRace = config.skipCinematics == 1 && races.canFind(request.race);
            }
        }

        const create = CreateRequest(name, request.race, request.classId, request.gender, request.skin, request.face,
            request.hairStyle, request.hairColor, request.facialHair, request.outfitId);
        const skipCinematic = (haveSameRace && config.skipCinematics == 1) || config.skipCinematics == 2;
        auto builder = new CharacterBuilder(env.worldData, env.clientData, context.creationSettings,
            &context.nextItemGuid);
        NewCharacter character;
        uint characterGuid;
        if (!context.takeId(IdKind.character, characterGuid))
            return R.CHAR_CREATE_ERROR; // a cluster member whose block of ids has not come
        if (!builder.create(characterGuid, account.id, rank, create, skipCinematic, character))
            return R.CHAR_CREATE_ERROR;
        const change = env.worldDatabase.createNamedCharacter(character, tutorialRowMissing, &env.canWrite);
        if (change == NameChangeResult.taken)
            return R.CHAR_CREATE_NAME_IN_USE;
        if (change != NameChangeResult.saved)
            return R.CHAR_CREATE_ERROR;
        tutorialRowMissing = false;
        env.worldDatabase.setRealmCharacterCount(account.id, env.settings.realmId, realmCount + 1);
        info!"%s: account %s created character '%s' (guid %s, %s items, %s skills, %s spells)"(remoteAddress,
            account.id, name, character.guid, character.items.length, character.skills.length,
            character.spells.length);
        return R.CHAR_CREATE_SUCCESS;
    }

    /**
     * The client renames a character it was asked to rename at login (its `at_login` rename flag): a
     * valid, free name is taken (`SMSG_CHAR_RENAME`: the result, then the guid and the name); else the
     * reason it is not.
     */
    @Handles(Opcode.CMSG_CHAR_RENAME, WorldState.characterScreen)
    void handleCharRename(const ClientCharRename request)
    {
        import dmangos.bytes : ByteWriter;
        import dmangos.mysql : DatabaseException;
        import dmangos.world.data.database : NameChangeResult;

        const fullGuid = request.guid;
        string name = request.name;
        void answer(ubyte result)
        {
            const renamed = result == CharNameResult.CHAR_NAME_SUCCESS;
            // A rename is confirmed with `RESPONSE_SUCCESS` (0), in every version: any other code is a failure to the
            // client (the 3.3.5a client's `CGlueMgr::OnCharRenameResult`, baaronz/decomp; CMaNGOS-classic and -tbc).
            const shown = renamed ? ubyte(0) : result;
            deliver(imported!"dmangos.protocol.charscreen".charRename(shown, renamed, fullGuid, name));
        }
        const guid = lowGuid(fullGuid);
        if (fullGuid != context.playerGuid(guid))
            return answer(cast(ubyte) CharacterResponse.CHAR_CREATE_ERROR);
        const owner = env.worldDatabase.characterOwner(guid);
        if (!admitted || owner.isNull || owner.get.account != account.id)
            return answer(CharNameResult.CHAR_NAME_FAILURE);
        const config = env.settings;
        if (!normalizePlayerName(name))
            return answer(CharNameResult.CHAR_NAME_NO_NAME);
        const nameResult = checkPlayerName(name, config.minPlayerName, config.strictPlayerNames, config.realmZone);
        if (nameResult != CharNameResult.CHAR_NAME_SUCCESS)
            return answer(nameResult);
        if (accountRankForCharacterScreen() == AccountLevel.player && (toLowerName(name) in env.worldData.reservedNames) !is null)
            return answer(CharNameResult.CHAR_NAME_RESERVED);
        if (env.worldDatabase.nameTaken(name))
            return answer(cast(ubyte) CharacterResponse.CHAR_CREATE_NAME_IN_USE);
        NameChangeResult change;
        try
            change = env.worldDatabase.renameNamedCharacter(guid, owner.get.name, name, &env.canWrite);
        catch (DatabaseException failure)
        {
            warning!"account %s could not save the rename of character %s: %s"(account.id, guid, failure.msg);
            return answer(CharNameResult.CHAR_NAME_FAILURE);
        }
        if (change == NameChangeResult.taken)
            return answer(cast(ubyte) CharacterResponse.CHAR_CREATE_NAME_IN_USE);
        if (change != NameChangeResult.saved)
            return answer(CharNameResult.CHAR_NAME_FAILURE);
        info!"%s: account %s renamed character '%s' (guid %s) to '%s'"(remoteAddress, account.id, owner.get.name, guid,
            name);
        answer(CharNameResult.CHAR_NAME_SUCCESS);
    }

    @Handles(Opcode.CMSG_CHAR_DELETE, WorldState.characterScreen)
    void handleCharDelete(const ClientCharDelete request)
    {
        const guid = lowGuid(request.guid);
        if (request.guid != context.playerGuid(guid))
            return send(ServerCharDelete(CharacterResponse.CHAR_DELETE_FAILED));
        if (!admitted) // in a cluster, the character may be in the world on another node
            return send(ServerCharDelete(CharacterResponse.CHAR_DELETE_FAILED));
        if (env.worldDatabase.isGuildLeader(guid))
            return send(ServerCharDelete(CharacterResponse.CHAR_DELETE_FAILED_GUILD_LEADER));

        const owner = env.worldDatabase.characterOwner(guid);
        if (owner.isNull || owner.get.account != account.id)
        {
            warning!"%s: account %s tried to delete character %s, which is not theirs"(remoteAddress, account.id, guid);
            return; // no reply
        }

        info!"%s: account %s deleted character '%s' (guid %s)"(remoteAddress, account.id, owner.get.name, guid);
        env.worldDatabase.deleteCharacter(guid, account.id, context.deleteOptions, &context.nextMailId);
        env.worldDatabase.setRealmCharacterCount(account.id, env.settings.realmId,
            env.worldDatabase.realmCharacterCount(account.id));
        send(ServerCharDelete(CharacterResponse.CHAR_DELETE_SUCCESS));
    }

    @Handles(Opcode.CMSG_PLAYER_LOGIN, WorldState.characterScreen)
    void handlePlayerLogin(const ClientPlayerLogin request)
    {
        // In a cluster the account may still be in the world on another node: wait until it is ours.
        if (!admitted)
        {
            pendingLogin = request;
            loginWaiting = true;
            return;
        }
        if (context.databaseStalled)
        {
            warning!"%s: account %s's login refused: this server's database takes none of its writes"(remoteAddress,
                account.id);
            return send(ServerCharacterLoginFailed(CharacterLoginFailure.CHAR_LOGIN_FAILED));
        }
        const guid = lowGuid(request.guid);
        auto loaded = env.worldDatabase.loadCharacter(guid);
        if (loaded.isNull || loaded.get.account != account.id)
        {
            warning!"%s: account %s tried to log in character %s, which is not theirs"(remoteAddress, account.id, guid);
            return send(ServerCharacterLoginFailed(CharacterLoginFailure.CHAR_LOGIN_NO_CHARACTER));
        }
        auto character = loaded.get;
        const createInfo = env.worldData.createInfo(character.race, character.classId);
        if (createInfo is null)
        {
            error!"character %s has an invalid race/class pair (%s/%s); not logged in"(guid, character.race,
                character.classId);
            return send(ServerCharacterLoginFailed(CharacterLoginFailure.CHAR_LOGIN_NO_CHARACTER));
        }

        // A character without a home is bound where its race starts.
        if (!character.hasHomeBind)
        {
            character.homeBind = HomeBind(createInfo.map, createInfo.zone, createInfo.x, createInfo.y, createInfo.z);
            character.hasHomeBind = true;
            env.worldDatabase.insertHomeBind(guid, character.homeBind);
        }
        // A position that is not a real number would hang the client's loading screen.
        if (!character.position.isFinite)
        {
            warning!"character %s has an invalid position; moved home"(guid);
            character.map = character.homeBind.map;
            character.position.x = character.homeBind.x;
            character.position.y = character.homeBind.y;
            character.position.z = character.homeBind.z;
        }

        // The character's own simulation (docs/DESIGN.md, step 3): it is in the world from here on.
        auto entering = new Character(this, context);
        entering.enterWorldAtLogin(character); // it becomes `playing` as it enters the world
    }

}

/**
 * The character's side of logging in (after the login request's checks), mixed
 * into `dmangos.world.character.Character`: the player made from its saved state, the login
 * packets, and the world entered.
 */
mixin template CharacterLogin()
{
    import dmangos.world.character.records : RecordsRead;
    import dmangos.world.character.legacy : loadLegacy;
    import dmangos.world.character.transmog : loadTransmog;

    import core.time : seconds;
    import std.algorithm.iteration : map;
    import std.array : array;
    import std.format : format;
    import dmangos.log;
    import dmangos.timer : IntervalTimer;
    import dmangos.world.session.charscreen : gameTimeBits, motdLines;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets;
    import dmangos.world.character.player : CharacterData, PlayerState;
    import dmangos.world.character.playercreate : CharacterBuilder, KnownAbilities;
    import dmangos.world.session : GatewayRecoveryCheckpoints;

    /**
     * The ships and zeppelins of the player's map, each in a packet marked as a transport's, before the
     * player's own create block: the order and the mark the 1.12 client is sent them in by other servers
     * (shown after the player, unmarked, a zeppelin crashed it a few seconds later). `Map.add` is then told
     * they were shown.
     */
    package void showShipsHere()
    {
        // The map the player is about to be added to (made now if it is not yet: `enterWorld` would make it).
        if (auto here = context.mapOf(this))
            foreach (ship; here.everywhere)
            {
                const shown = ship.appearance(serverTime());
                sendUpdate(shown);
            }
    }

    /// Enters the world as `character`, which the connection loaded and checked.
    package(dmangos.world) void enterWorldAtLogin(CharacterData character, scope const(GatewayRecoveryCheckpoints)* checkpoints = null)
    {
        const recovered = checkpoints !is null;
        const guid = character.guid;
        // Recovery already waited for this node's claim before sending the new map to the client.
        if (!recovered)
            env.worldDatabase.claimCharacter(guid, imported!"dmangos.world.core.config".writeStreamOf(env.settings));
        refreshGmAccess();
        state = makePlayer(character, !recovered);
        gmSession.restoreGmSession(checkpoints); // before the player is shown: the GM flag and `.invisible` are seen
        readRecords(RecordsRead.beforeSpellbook);
        saveTimer = IntervalTimer(sessionSaveInterval());
        progressSaveTimer = IntervalTimer(env.settings.playerProgressSaveInterval.seconds);
        regenTimer.reset();
        enteredWorld = env.now();
        state_ = WorldState.inWorld;
        connection.playing = this; // in the world from here on
        instanceId_ = dungeons.instanceFor(state.guid, state.mapId); // a dungeon: its group's copy, or its own
        readRecords(RecordsRead.beforeMap);
        sendLoginPackets(recovered);
        context.enterWorld(this, shipsShown: true); // after the player's own create block: now others see it, and it sees them
        env.worldDatabase.setOnline(guid, account.id, true, env.settings.realmId);
        movement.resetMovementCheck();
        surroundings.startFallAt(state.position.z);

        // The group, which the character may have been in while offline.
        if (auto group = groups.of(state.guid))
        {
            group.sendUpdateTo(state.guid);
            group.updatePlayerOnlineStatus(this, online: true);
        }
        updateLeaderFlag(); // as saved, or not
        death.onLogin();
        // Timed items that run in real time lose the time logged out.
        readRecords(RecordsRead.inWorld, state.data.logoutTime > 0 ? env.unixTime - state.data.logoutTime : 0,
            recovered);
        state.professionRingEnchants = env.settings.classicChanges.professionRingEnchants;
        travel.readAccountAttunements();
        state.inventory.equipmentChanged |= state.professionRingEnchants; // (its stats were reckoned without it)
        talents.applyPassiveSpells();
        spellbook.learnAccountCollection(); // (classic_changes.account_mounts)
        pets.onLogin(); // the saved current pet comes back
        taxi.resumeSavedFlight(); // logged out in flight: it flies on
        rituals.openPartySummonCheckpoint(checkpoints);
        pets.openSummonCheckpoint(checkpoints);
        info!"%s: '%s' entered the world as '%s' (guid %s, map %s at %.1f %.1f %.1f)"(remoteAddress,
            account.username, character.name, guid, character.map, character.position.x, character.position.y,
            character.position.z);
        if (savedUnread)
            return leaveIfUnread(); // back to the character screen, its records as saved
        if (!state.gmInvisible) // restored `.invisible`: its friends keep seeing it offline
            contacts.announceToFriends(online: true);
        guild.login();
        explorer.joinServicesChannel();
        // An interrupted battleground can send the character straight to another node.
        battlefield.battlegroundOnLogin();
        if (state is null)
            return;
        // Group coins credited while the character was offline: nothing else pays them on a node that does
        // not poll for credits.
        groupRelay.redeemLootCoinShare(guid);
        if (recovered && !transferring)
            battlefield.refreshBattlegroundQueue();
        // Another node's ground (a dungeon it hosts, say): there at once, not after the first look.
        if (const target = migrationTarget())
            migrateTo(target);
    }

    private auto sessionSaveInterval()
    {
        import std.algorithm.comparison : min;

        const configured = env.settings.playerSaveInterval;
        return (connection.gatewayHome.node ? min(configured, 15u) : configured).seconds;
    }

    /**
     * The player of a loaded character: its spells and skills, and its rested
     * XP, with what the time offline earned if `offlineRest` (not for a player arriving from another
     * node, which was never offline).
     */
    PlayerState makePlayer(ref CharacterData character, bool offlineRest)
    {
        KnownAbilities abilities;
        auto builder = new CharacterBuilder(env.worldData, env.clientData, context.creationSettings,
            &ids.nextItemGuid);
        builder.loadAbilities(character.race, character.classId, character.level, security, character.skills,
            character.spells, abilities);
        auto made = new PlayerState(character, abilities, env.worldData, env.clientData, &ids.nextItemGuid,
            ids.playerGuid(character.guid));
        static if (isWotlk)
            made.configurePowerPrediction(env.settings.rateMana, env.settings.rateEnergy, env.settings.rateRageLoss);
        made.ownership = cast(ulong) env.unixTime << 20; // a later login: later (a handoff raises it from there)
        if (allowsStaff("staff.support"))
            made.learnGmLanguages();
        const offline = offlineRest && character.logoutTime > 0 ? env.unixTime - character.logoutTime : 0;
        const rate = character.logoutResting ? env.settings.rateRestOfflineInTavernOrCity
            : env.settings.rateRestOfflineInWilderness / 4;
        made.setRestBonus(character.restBonus + (offline > 0 ? made.computeRest(offline, rate) : 0),
            env.settings.maxPlayerLevel);
        made.setDrunkAfter(character.drunk, character.logoutTime > 0 ? env.unixTime - character.logoutTime : 0);
        made.loadQuestLog(env.worldData.quests);
        made.reputation = reputations.loadedReputation(character.guid, character.race, character.classId);
        made.clearChanges();
        return made;
    }

    /// The login packets, from `SMSG_LOGIN_VERIFY_WORLD` to the player's create packet.
    void sendLoginPackets(bool recovered = false)
    {
        const c = &state.data;
        if (!recovered)
        {
            static if (imported!"dmangos.clientversion".isTbc)
            {
                // its group's difficulty, else its own (CMaNGOS-tbc `SendDungeonDifficulty` at login)
                auto group = groups.of(state.guid);
                deliver(imported!"dmangos.protocol.login".dungeonDifficulty(group !is null ? group.difficulty
                    : env.worldDatabase.loadDungeonDifficulty(cast(uint) state.guid), group !is null));
            }
            send(ServerLoginVerifyWorld(c.map, state.movement.position.x, state.movement.position.y,
                state.movement.position.z, state.movement.position.orientation));
            static if (imported!"dmangos.clientversion".isWotlk)
            {
                enum uint perCharacterTypes = 0xEA;
                deliver(imported!"dmangos.protocol.login".accountDataTimes(cast(uint) env.unixTime, perCharacterTypes,
                    env.worldDatabase.accountDataTimes(true, cast(uint) state.guid)));
            }
            else
            {
                // 1.12's and 2.4.3's: the MD5 of each type's settings stored, zero for none, which the client checks its
                // own against, asking for ours where they differ (CMaNGOS-tbc `SendAccountDataTimes`): with zeros a new
                // machine never gets them back.
                import std.digest.md : md5Of;

                enum uint perCharacterMask = 0xEA; // types 1, 3, 5, 6, 7 (as `ClientSettings` keeps them)
                ServerAccountDataTimes times;
                foreach (type; 0 .. 8u)
                {
                    const perCharacter = ((1u << type) & perCharacterMask) != 0;
                    const data = env.worldDatabase.accountData(perCharacter,
                        perCharacter ? cast(uint) state.guid : account.id, type);
                    if (data.length)
                        times.digests[type] = md5Of(data);
                }
                send(times);
            }
            static if (imported!"dmangos.clientversion".isTbc)
                deliver(imported!"dmangos.protocol.login".featureSystemStatus());
            send(ServerExpectedSpamRecords());
            static if (imported!"dmangos.clientversion".isTbc) // its own message, the chat frame's "Message of the day"
                deliver(imported!"dmangos.protocol.login".motd(motdLines(env.settings.motd)));
            else
                foreach (line; motdLines(env.settings.motd))
                    sendSystemMessage(line);
        }
        // GMs, and with `send_stats_on_join` everyone, are told the population (a GM system message).
        if (env.settings.sendStatsOnJoin || allowsStaff("staff.game_master"))
        {
            import dmangos.world.social.chatstyle : ChatColor, colored;
            import std.conv : to;

            systemMessage(format!"Online Players: %s  ·  Peak: %s  ·  Accepted Connections: %s"(
                colored(ChatColor.white, context.sessions.sessionCount.to!string),
                colored(ChatColor.white, context.sessions.peakSessions.to!string),
                colored(ChatColor.white, context.sessions.acceptedSessions.to!string)));
        }

        sendInitialPacketsBeforeAddToMap();
        send(ServerSetProficiency(2, state.proficiency[0])); // ITEM_CLASS_WEAPON
        send(ServerSetProficiency(4, state.proficiency[1])); // ITEM_CLASS_ARMOR

        // The intro, the first time (the race's; 3.3.5a: the Death Knight's own); not for GMs (as the GM system requires).
        if (!recovered && c.cinematic == 0)
        {
            state.data.cinematic = 1;
            const sequence = env.clientData.introCinematic(c.race, c.classId);
            if (sequence && !allowsStaff("staff.game_master"))
                triggerCinematic(sequence);
        }

        // The map's ships and zeppelins first, then into the map: the client creates its items and itself, and
        // the loading screen ends.
        showShipsHere();
        const update = state.createForSelf(serverTime());
        sendUpdate(update);
        state.inventory.markAllSent();
        sendInitialPacketsAfterAddToMap();
    }

    /// The packets sent before the player is added to a map, at login and after a far teleport.
    package(dmangos.world) void sendInitialPacketsBeforeAddToMap()
    {
        const c = &state.data;
        send(ServerSetRestStart());
        send(ServerBindPointUpdate(c.homeBind.x, c.homeBind.y, c.homeBind.z, c.homeBind.map, c.homeBind.zone));
        send(ServerTutorialFlags(c.tutorials));
        static if (imported!"dmangos.clientversion".isTbc)
            deliver(imported!"dmangos.protocol.login".instanceDifficulty( // the map's: a heroic copy's 1
                dungeons.instances.get(instanceId, dungeons.InstanceState.init).difficulty));
        ServerInitialSpells known;
        known.spells = state.spells.map!(id => InitialSpell(cast(typeof(InitialSpell.spell)) id)).array; // (3.3.5a: 32 bits)
        known.cooldowns = spells.cooldowns.running();
        send(known);
        static if (imported!"dmangos.clientversion".isTbc)
            deliver(imported!"dmangos.protocol.login".unlearnSpells());
        auras.sendAllSpellMods(); // the talents' modifiers, as the client adds them to its spells
        auras.sendPhases(evenIfNormal: false); // 3.3.5a: its phases, if its auras put it in others than the normal world's
        {
            ServerActionButtons buttons;
            buttons.buttons = state.actionButtons;
            send(buttons);
        }
        talents.loadTalentGroups(); // (a second talent group: 3.3.5a's; 1.12's and 2.4.3's by `dual_spec`)
        loadTransmog(this); // (a realm with transmog)
        loadLegacy(this); // (a Forever realm's)
        static if (imported!"dmangos.clientversion".isWotlk)
        {
            talents.restoreGlyphs();
            talents.sendTalentsInfo(); // 3.3.5a's talent frame takes its ranks only from it
            achievements.load();
            state.achievementCounted = &achievements.counted;
            state.achievementMarked = &achievements.marked;
            state.achievementProduced = &achievements.produced;
            state.achievementDaily = &achievements.dailyDone;
            {
                import dmangos.protocol.achievement : allAchievementData, CriterionProgress, EarnedAchievement;

                EarnedAchievement[] earned;
                CriterionProgress[] progress;
                achievements.lists(earned, progress);
                foreach (extra; imported!"dmangos.protocol.login".wotlkLoginExtras(env.worldData.clientCacheVersion(),
                        dungeons.raidDifficultyOf(state.guid), groups.of(state.guid) !is null,
                        allAchievementData(state.guid, earned, progress)))
                    deliver(extra);
            }
            bags.sendEquipmentSets();
        }
        deliver(reputations.initialReputations());
        send(ServerLoginSetTimeSpeed(gameTimeBits()));
    }

    /// The packets sent once the player is on the map: zone, social lists, world states, weather.
    package(dmangos.world) void sendInitialPacketsAfterAddToMap()
    {
        static if (imported!"dmangos.clientversion".isTbc)
        {
            deliver(imported!"dmangos.protocol.login".timeSyncRequest(0)); // (2.4.3: its clock asked, as the cores do)
            quests.showDailies(); // (2.4.3: today's dailies done)
        }
        explorer.setZoneOnArrival();
        contacts.sendSocialLists();
        battlefield.sendInitWorldStates(state.zone);
        deliver(context.weather.packetFor(state.zone));
        homebind.tellResettable();
    }
}

/// The message of the day's lines, split at '@'.
string[] motdLines(string motd) pure @safe
{
    import std.algorithm.iteration : filter, splitter;
    import std.array : array;

    return motd.splitter('@').filter!(line => line.length > 0).array;
}

/// `secsToTimeBitFields` for the local time, as `SMSG_LOGIN_SETTIMESPEED` carries the game time.
uint gameTimeBits()
{
    import std.datetime.systime : Clock;

    const now = Clock.currTime;
    return (now.year - 2000) << 24 | (now.month - 1) << 20 | (now.day - 1) << 14 | now.dayOfWeek << 11
        | now.hour << 6 | now.minute;
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

version (unittest)
{
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets;
    import dmangos.world.character : Character;
    import dmangos.world.session : WorldSession, WorldState;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
}

unittest
{
    assert(motdLines("Hello@@world@") == ["Hello", "world"]);
}

/// A claim left by an older node with no character row still blocks creation until it is reconciled.
unittest
{
    import dmangos.world.cluster.fencing : FencedDatabase;

    auto db = newDatabase();
    db.characterLists.remove(4);
    auto context = newCreationContext(db);
    auto client = TestClient(new WorldSession(context, "127.0.0.1"), testKey);
    authenticate(client);
    assert(db.claimName("Anduin", 999), "another node's character");
    assert(!db.nameTaken("Anduin"), "not written yet");
    assert(createCharacter(client, "aNDUIN", raceHuman, classWarrior) == CharacterResponse.CHAR_CREATE_NAME_IN_USE);
    assert(db.saved.length == 0, "nothing created");
    context.database = new FencedDatabase(db, () => false);
    assert(createCharacter(client, "Jaina", raceHuman, classMage) == CharacterResponse.CHAR_CREATE_ERROR);
    assert(!db.nameTaken("Jaina") && "jaina" !in db.nameClaims);
    context.database = db;
    assert(createCharacter(client, "Jaina", raceHuman, classMage) == CharacterResponse.CHAR_CREATE_SUCCESS);
}

/// Creating a character stores it, shows it in the list and counts it in realmcharacters.
unittest
{
    auto db = newDatabase();
    db.characterLists.remove(4);
    auto context = newCreationContext(db);
    auto client = TestClient(new WorldSession(context, "127.0.0.1"), testKey);
    authenticate(client);

    assert(createCharacter(client, "aNDUIN", raceHuman, classWarrior) == CharacterResponse.CHAR_CREATE_SUCCESS);
    assert(db.saved.length == 1 && db.realmCounts[4] == 1 && db.tutorialRows.length == 1);
    const saved = db.saved.values[0];
    assert(saved.name == "Anduin" && saved.account == 4 && saved.items.length == 4);

    client.write(Opcode.CMSG_CHAR_ENUM, null);
    auto reader = ByteReader(client.read()[0].body_);
    const list = deserialize!ServerCharEnum(reader);
    assert(list.characters.length == 1 && list.characters[0].name == "Anduin");
    assert(list.characters[0].firstLogin == 1 && list.characters[0].level == 0);
    assert(list.characters[0].equipment[15].displayId == 1542); // main hand

    // A second character: names are unique, the tutorial row is written only once.
    assert(createCharacter(client, "anduin", raceHuman, classMage) == CharacterResponse.CHAR_CREATE_NAME_IN_USE);
    assert(createCharacter(client, "Jaina", raceHuman, classMage) == CharacterResponse.CHAR_CREATE_SUCCESS);
    assert(db.realmCounts[4] == 2 && db.tutorialRows.length == 1);
}

/// The Classic realms' faction balance restriction: a faction with too great a share of the realm's characters of
/// level 10 and up takes no account new to it there; the other faction is open, and so is it to an account in it.
unittest
{
    import dmangos.world.data.database : CharacterRecord;

    auto db = newDatabase();
    db.characterLists.remove(4);
    CharacterRecord human, orc, young;
    human.race = raceHuman;
    human.level = orc.level = 10;
    orc.race = young.race = raceOrc;
    db.characterLists[77] = [human, human, human, orc, young, young, young]; // 3 of 4 at level 10 are Alliance
    auto context = newCreationContext(db, (ref WorldConfig c) { c.classicChanges.factionBalancePercent = 60; });
    auto client = TestClient(new WorldSession(context, "127.0.0.1"), testKey);
    authenticate(client);

    assert(createCharacter(client, "Anduin", raceHuman, classWarrior) == CharacterResponse.CHAR_CREATE_DISABLED);
    db.characterLists[77] = [human, human, human, orc, orc];                 // 60%: not over
    assert(createCharacter(client, "Anduin", raceHuman, classWarrior) == CharacterResponse.CHAR_CREATE_SUCCESS);
    db.characterLists[77] = [human, human, human, human, orc];
    db.characterLists[4] ~= human;                                           // (Anduin, for the memory store)
    assert(createCharacter(client, "Jaina", raceHuman, classMage) == CharacterResponse.CHAR_CREATE_SUCCESS,
        "the account has an Alliance character here");
}

/// Names, looks, limits and factions are checked.
unittest
{
    auto db = newDatabase();
    db.characterLists.remove(4);
    auto context = newCreationContext(db, (ref WorldConfig c) { c.charactersPerRealm = 2; });
    auto client = TestClient(new WorldSession(context, "127.0.0.1"), testKey);
    authenticate(client);

    with (CharNameResult)
    {
        assert(createCharacter(client, "", raceHuman, classWarrior) == CHAR_NAME_NO_NAME);
        assert(createCharacter(client, "X", raceHuman, classWarrior) == CHAR_NAME_TOO_SHORT);
        assert(createCharacter(client, "R2d2", raceHuman, classWarrior) == CHAR_NAME_INVALID_CHARACTER);
        assert(createCharacter(client, "thrall", raceHuman, classWarrior) == CHAR_NAME_RESERVED);
    }
    assert(createCharacter(client, "Anduin", raceHuman, classWarrior, 7) == CharacterResponse.CHAR_CREATE_FAILED,
        "hair style 7 does not exist");
    assert(createCharacter(client, "Anduin", 9, classWarrior) == CharacterResponse.CHAR_CREATE_FAILED, "no such race");

    assert(createCharacter(client, "Anduin", raceHuman, classWarrior) == CharacterResponse.CHAR_CREATE_SUCCESS);
    // The default realm type is PvP: an Alliance account cannot add a Horde character.
    assert(createCharacter(client, "Garrosh", raceOrc, classHunter)
        == CharacterResponse.CHAR_CREATE_PVP_TEAMS_VIOLATION);
    assert(createCharacter(client, "Jaina", raceHuman, classMage) == CharacterResponse.CHAR_CREATE_SUCCESS);
    assert(createCharacter(client, "Varian", raceHuman, classWarrior) == CharacterResponse.CHAR_CREATE_SERVER_LIMIT);
    assert(db.saved.length == 2);
}

/// Deleting: only your own characters, never a guild leader.
unittest
{
    auto db = newDatabase(); // account 4 owns "Thrall", guid 1
    CharacterRecord other;
    other.guid = 50;
    other.name = "Stranger";
    db.characterLists[9] = [other];
    auto context = newCreationContext(db);
    auto client = TestClient(new WorldSession(context, "127.0.0.1"), testKey);
    authenticate(client);

    assert(deleteCharacter(client, 50) is null, "someone else's character: no reply, nothing deleted");
    assert(db.deleted.length == 0);

    db.guildLeaders[1] = true;
    assert(deleteCharacter(client, 1) == [ubyte(CharacterResponse.CHAR_DELETE_FAILED_GUILD_LEADER)]);
    db.guildLeaders.remove(1);

    assert(deleteCharacter(client, 1) == [ubyte(CharacterResponse.CHAR_DELETE_SUCCESS)]);
    assert(db.deleted == [1] && db.characterLists[4].length == 0 && db.realmCounts[4] == 0);
}


/// Renaming a character at the character screen: a free name is taken; one in use is refused.
unittest
{
    import dmangos.world.cluster.fencing : FencedDatabase;

    auto db = newDatabase();
    db.characterLists.remove(4);
    auto context = newCreationContext(db);
    auto client = TestClient(new WorldSession(context, "127.0.0.1"), testKey);
    authenticate(client);
    assert(createCharacter(client, "Anduin", raceHuman, classWarrior) == CharacterResponse.CHAR_CREATE_SUCCESS);
    assert(createCharacter(client, "Jaina", raceHuman, classMage) == CharacterResponse.CHAR_CREATE_SUCCESS);
    ulong anduin;
    foreach (guid, c; db.saved)
        if (c.name == "Anduin")
            anduin = guid;

    void rename(string name)
    {
        import dmangos.bytes : ByteWriter;

        ByteWriter w;
        w.put(anduin);
        w.putCString(name);
        client.write(Opcode.CMSG_CHAR_RENAME, w.data);
    }
    rename("jaina");
    assert(client.read()[0].body_[0] == CharacterResponse.CHAR_CREATE_NAME_IN_USE, "taken");
    context.database = new FencedDatabase(db, () => false);
    rename("varian");
    assert(client.read()[0].body_[0] == CharNameResult.CHAR_NAME_FAILURE);
    assert(db.nameTaken("Anduin") && !db.nameTaken("Varian") && "varian" !in db.nameClaims);
    context.database = db;
    rename("varian");
    const answer = client.read()[0];
    assert(answer.opcode == Opcode.SMSG_CHAR_RENAME && answer.body_[0] == 0, "RESPONSE_SUCCESS");
    assert(context.database.nameTaken("Varian") && !context.database.nameTaken("Anduin"), "renamed");
    assert(createCharacter(client, "Anduin", raceHuman, classWarrior) == CharacterResponse.CHAR_CREATE_SUCCESS);
}
