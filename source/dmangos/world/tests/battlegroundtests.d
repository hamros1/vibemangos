/**
 * The battleground framework's tests (`dmangos.world.instances.battleground`): queued and invited into a copy, its
 * countdown and leaving, event spawns and doors, world states, the scoreboard, team chat, honor, the end, its
 * checkpoints across crashes.
 */
module dmangos.world.tests.battlegroundtests;

version (unittest):

import std.typecons : Flag, No, Yes;
import core.time : Duration, MonoTime, minutes, msecs, seconds;
import dmangos.bytes : ByteWriter;
import dmangos.protocol.chat : chatPacket;
import dmangos.protocol.packet : Packet;
import dmangos.world.instances.bgqueue;
import dmangos.world.character.store : NameInfo;
import dmangos.world.data.database : BattlegroundReward, PvpStatsBattleground, PvpStatsPlayer;
import dmangos.world.core.context : WorldContext;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.world.core.map : Map, MapObject;
import dmangos.world.core.online : OnlinePlayer;
import dmangos.world.session.opcodes : ChatType, Language, Opcode;
import dmangos.world.session.packets : ServerNameQueryResponse;
import dmangos.world.character.player : PlayerState;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.arena : arenaNoTeam;
import dmangos.protocol.battleground : ClientBattlemasterJoinArena, PlayerPositions, areaSpiritHealerTime, battlefieldStatus, battlegroundPlayerJoined, battlegroundPlayerLeft, battlegroundPlayerPositions, groupJoinedBattleground, pvpCredit;
import dmangos.protocol.mail : receivedMail;
import dmangos.protocol.worldstate : notification, updateWorldState;
import dmangos.world.core.map : MapDirectory;
import dmangos.world.instances.arena : ArenaRules, arenaFifteenSeconds;
import dmangos.world.instances.participant : BattlegroundParticipant, BattlegroundResults;
import dmangos.world.instances.battleground;

/// Queued and invited, into a new copy of Warsong Gulch; its countdown; leaving: back where it was, out of the queue.
unittest
{
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata : mapEasternKingdoms, mapWarsongGulch;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    auto queue = context.battlegroundQueue;
    assert(queue !is null, "standalone, the queue runs here");
    queue.testing = true; // one player makes a copy
    queue.join(7, context.nodeId, 0, 10, BattlegroundType.warsongGulch, 0);
    uint[] statuses;
    foreach (p; anduin.read())
        if (p.opcode == Opcode.SMSG_BATTLEFIELD_STATUS)
            statuses ~= p.body_.length > 17 ? (cast(const(uint)[]) p.body_[13 .. 17])[0] : 0;
    assert(statuses == [BattlegroundStatus.waitQueue, BattlegroundStatus.waitJoin], "queued, then invited");

    ByteWriter port;
    port.put(mapWarsongGulch);
    port.put(ubyte(1));
    anduin.write(Opcode.CMSG_BATTLEFIELD_PORT, port.data);
    bool newWorld;
    foreach (p; anduin.read())
        newWorld = newWorld || p.opcode == Opcode.SMSG_NEW_WORLD;
    assert(newWorld, "sent into Warsong Gulch");
    anduin.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    anduin.read();
    auto copy = context.battlegrounds.all[0];
    assert(copy.type == BattlegroundType.warsongGulch && 7 in copy.members && copy.members[7].team == 0);
    assert(db.battlegroundRows[7].instance == copy.instance && db.battlegroundRows[7].joinMap == mapEasternKingdoms,
        "its copy and its way back saved");

    // The countdown, from the first player in: a minute left, thirty seconds, the start.
    copy.tick(61.seconds);
    bool said(string text)
    {
        import std.string : indexOf;

        foreach (p; anduin.read())
            if (p.opcode == Opcode.SMSG_MESSAGECHAT && (cast(string) p.body_).indexOf(text) >= 0)
                return true;
        return false;
    }

    assert(said("begins in 1 minute"));
    copy.tick(30.seconds);
    assert(said("30 seconds"));
    copy.tick(30.seconds);
    assert(said("Let the battle") && copy.status == BattlegroundStatus.inProgress);

    // Leaving while it runs: back to Elwynn, out of the copy and the queue's slot.
    ByteWriter leave;
    leave.put(mapWarsongGulch);
    anduin.write(Opcode.CMSG_LEAVE_BATTLEFIELD, leave.data);
    anduin.read();
    anduin.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    anduin.read();
    assert(anduin.session.state.mapId == mapEasternKingdoms);
    assert(copy.members.length == 0 && queue.ticketsOf(7) is null && 7 !in db.battlegroundRows);
    // Empty, and nobody else invited: it closes.
    copy.tick(1.seconds);
    now += 6.seconds;
    copy.tick(1.seconds);
    assert(context.battlegrounds.find(copy.instance) is null && queue.copies.length == 0, "closed");
}

/// Logging out inside keeps the place; logging back in after the copy closed sends the player back.
unittest
{
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.packets : ClientPlayerLogin;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata : mapEasternKingdoms, mapWarsongGulch;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto varian = loggedIn(context, db, 7, "Varian", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.administrator);
    varian.read();
    auto queue = context.battlegroundQueue;
    queue.testing = true;
    queue.join(7, context.nodeId, 0, 10, BattlegroundType.warsongGulch, 0);
    ByteWriter port;
    port.put(mapWarsongGulch);
    port.put(ubyte(1));
    varian.write(Opcode.CMSG_BATTLEFIELD_PORT, port.data);
    varian.read();
    varian.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    varian.read();
    auto copy = context.battlegrounds.all[0];

    varian.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    varian.read();
    assert(copy.members[7].offlineSince != MonoTime.init, "its place kept a while");
    void savedWhereItWas() // the memory database keeps the saved place apart
    {
        db.loadable[7].map = db.progressSaves[$ - 1].map;
        db.loadable[7].position = db.progressSaves[$ - 1].position;
    }
    savedWhereItWas();
    varian.write(Opcode.CMSG_PLAYER_LOGIN, ClientPlayerLogin(7));
    varian.read();
    assert(varian.session.state.mapId == mapWarsongGulch && copy.members[7].offlineSince == MonoTime.init,
        "back in its copy");

    varian.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    varian.read();
    copy.close();
    assert(copy.members.length == 0);
    savedWhereItWas();
    varian.write(Opcode.CMSG_PLAYER_LOGIN, ClientPlayerLogin(7));
    varian.read();
    varian.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    varian.read();
    assert(varian.session.state.mapId == mapEasternKingdoms, "its copy is gone: back where it came from");
    assert(7 !in db.battlegroundRows);
}

version (unittest)
{
    import dmangos.world.tests.testclient : TestClient;

    /// Two players of each side in a Warsong Gulch copy (testing: none needed), past the world port.
    private Battleground enterWarsong(WorldContext context, TestClient*[] players, const(uint)[] guids,
        const(ubyte)[] teams)
    {
        auto queue = context.battlegroundQueue;
        queue.testing = true;
        foreach (i, guid; guids)
            queue.join(guid, context.nodeId, teams[i], 10, BattlegroundType.warsongGulch, 0);
        foreach (p; players)
        {
            ByteWriter port;
            port.put(battlegroundMaps[BattlegroundType.warsongGulch]);
            port.put(ubyte(1));
            p.write(Opcode.CMSG_BATTLEFIELD_PORT, port.data);
            p.read();
            p.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
            p.read();
        }
        return context.battlegrounds.all[0];
    }
}

/// The shared framework: event spawns and doors, world states, kills on the scoreboard, team chat, bonus honor, the end.
unittest
{
    import dmangos.world.objects.gameobject : GameObject, GameObjectSpawn, GameObjectTemplate, goStateActive, goStateReady;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata : mapWarsongGulch, raceOrc;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    // A door (event 254) and a flag (event 0) by the Alliance's start.
    foreach (i, entry; [179918u, 179830u])
    {
        auto t = GameObjectTemplate.init;
        t.entry = entry;
        t.type = 0;
        t.displayId = 411;
        t.name = entry == 179918 ? "Doodad_PortcullisActive01" : "Silverwing Flag";
        context.worldData.gameObjectTemplates[entry] = t;
        const at = Position(1515 - i * 3, 1480, 352);
        context.worldData.gameObjectSpawns ~= GameObjectSpawn(90008 - cast(uint) i * 8, entry, mapWarsongGulch, at.x, at.y, at.z);
        context.worldData.gameObjectCells[mapWarsongGulch][cellKeyAt(at.x, at.y)] ~= context.worldData.gameObjectSpawns.length - 1;
    }
    context.worldData.gameObjectBattleEvents[90008] = [eventDoors, 0];
    context.worldData.gameObjectBattleEvents[90000] = [0, 0];

    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto varian = loggedIn(context, db, 9, "Varian", Position(-8949.95f, -132.49f, 83.53f));
    auto thrall = loggedIn(context, db, 8, "Thrall", Position(1629, -4373, 31), AccountLevel.player, raceOrc, 1);
    anduin.read();
    varian.read();
    thrall.read();
    auto copy = enterWarsong(context, [&anduin, &varian, &thrall], [7, 9, 8], [0, 0, 1]);
    auto map = context.existingMap(mapWarsongGulch, copy.instance);
    GameObject find(uint spawn)
    {
        GameObject found;
        map.forEachObject((MapObject o) {
            if (auto go = cast(GameObject) o)
                if (go.spawn.guid == spawn)
                    found = go;
        });
        return found;
    }

    assert(find(90008) !is null && find(90008).goState == goStateReady, "the door is there, closed");
    assert(find(90000) is null, "the flag is not spawned before its event");
    copy.spawnEvent(0, 0, Yes.spawn);
    assert(find(90000) !is null, "spawned with its event");
    copy.spawnEvent(0, 0, No.spawn);
    assert(find(90000) is null, "and gone with it");
    copy.start();
    assert(find(90008).goState == goStateActive, "the doors open at the start");

    // World states go to everyone in it, and come with the map to whoever arrives.
    copy.setWorldState(1581, 2);
    bool stateSeen(ref TestClient c)
    {
        foreach (p; c.read())
            if (p.opcode == Opcode.SMSG_UPDATE_WORLD_STATE)
                return true;
        return false;
    }
    assert(stateSeen(anduin) && stateSeen(thrall));

    // Thrall killed by Anduin: a killing blow and a kill to Anduin, a death to Thrall; none to Varian, at
    // the Alliance's start, far from Thrall at the Horde's.
    copy.playerKilled(victim: 8, killer: 7);
    assert(copy.members[7].killingBlows == 1 && copy.members[7].honorableKills == 1);
    assert(copy.members[9].honorableKills == 0 && copy.members[9].killingBlows == 0);
    assert(copy.members[8].deaths == 1);

    // Thrall dead in it: his insignia may be taken; Anduin takes it from his body (not yet released). He is
    // released, his corpse turns to bones, and Anduin gets their loot (a little money).
    {
        import std.algorithm.searching : canFind;
        import dmangos.world.character.corpse : Corpse, CorpseType, corpseDynLootable;
        import dmangos.world.core.defines : UnitFlags;
        import dmangos.world.character.player : DeathState;
        import dmangos.world.objects.updatefields : CORPSE_FIELD_DYNAMIC_FLAGS, UNIT_FIELD_FLAGS, UNIT_FIELD_HEALTH;

        auto dead = context.onlinePlayer(8), looter = context.onlinePlayer(7);
        dead.state.values.setHealth(0u);
        dead.death.playerDied(No.byCreature);
        assert(dead.state.values.unitFlags & UnitFlags.skinnable, "marked for his insignia");
        thrall.read();
        anduin.read();
        dead.death.removedInsignia(looter);
        assert(dead.state.deathState == DeathState.ghost, "released");
        assert(thrall.read().canFind!(p => p.opcode == Opcode.SMSG_PLAYER_SKINNED));
        Corpse bones;
        map.forEachObject((MapObject o) {
            if (auto c = cast(Corpse) o)
                if (c.type == CorpseType.bones)
                    bones = c;
        });
        size_t bodies;
        map.forEachObject((MapObject o) {
            if (auto c = cast(Corpse) o)
                bodies += c.type != CorpseType.bones;
        });
        assert(bodies == 0, "his body gone");
        assert(bones !is null && bones.loot !is null, "lootable bones (no money at level 1: CMaNGOS's formula)");
        assert(bones.values.get!CORPSE_FIELD_DYNAMIC_FLAGS == corpseDynLootable);
        assert(anduin.read().canFind!(p => p.opcode == Opcode.SMSG_LOOT_RESPONSE), "the loot shown to Anduin");
    }

    // Battleground chat is the team's.
    anduin.write(Opcode.CMSG_MESSAGECHAT, chatBody(ChatType.CHAT_MSG_BATTLEGROUND, "for the Alliance"));
    bool heard(ref TestClient c)
    {
        foreach (p; c.read())
            if (p.opcode == Opcode.SMSG_MESSAGECHAT && p.body_[0] == ChatType.CHAT_MSG_BATTLEGROUND)
                return true;
        return false;
    }
    assert(heard(varian) && !heard(thrall));

    copy.rewardHonorToTeam(1, Side.alliance);
    // One unit, in the bracket 10-19 (the players' level 1 below it): 24.
    assert(copy.members[7].bonusHonor == 24 && copy.members[9].bonusHonor == 24 && copy.members[8].bonusHonor == 0);

    thrall.read();
    copy.end(Winner.alliance);
    assert(copy.status == BattlegroundStatus.waitLeave);
    bool board;
    foreach (p; thrall.read())
        if (p.opcode == Opcode.MSG_PVP_LOG_DATA)
            board = p.body_[0] == 1 && p.body_[1] == Winner.alliance;
    assert(board, "the scoreboard, over, the Alliance the winner");
    // Two minutes on, everyone is sent back.
    copy.tick(endDelay);
    assert(copy.members.length == 0);
}

/// A team short of players for five minutes: warned each minute, then it ends.
unittest
{
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    auto copy = enterWarsong(context, [&anduin], [7], [0]);
    copy.start();
    anduin.read();
    copy.tick(1.seconds);
    string[] warnings;
    foreach (p; anduin.read())
        if (p.opcode == Opcode.SMSG_MESSAGECHAT)
            warnings ~= cast(string) p.body_;
    assert(warnings.length == 1, "warned at once");
    copy.tick(60.seconds);
    assert(copy.status == BattlegroundStatus.inProgress);
    copy.tick(240.seconds);
    assert(copy.status == BattlegroundStatus.waitLeave && copy.winner == Winner.alliance, "the side with players wins");
}

/// The dead queue at a spirit guide and come back at its next pulse; a battleground's graveyards are its own.
unittest
{
    import dmangos.world.combat : MeleeDamage, MeleeHitOutcome;
    import dmangos.world.creatures.creature : CreatureSpawn;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.character.player : DeathState;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata : creatureInnkeeper, mapWarsongGulch;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    // An Alliance spirit guide at the Alliance's start.
    auto guide = cast() context.worldData.creatureTemplates[creatureInnkeeper];
    guide.entry = 13116;
    guide.npcFlags = imported!"dmangos.world.creatures.npchandlers".NpcFlag.spiritGuide;
    context.worldData.creatureTemplates[13116] = guide;
    const at = Position(1517, 1481, 352);
    context.worldData.creatureSpawns ~= CreatureSpawn(150000, 13116, mapWarsongGulch, at.x, at.y, at.z);
    context.worldData.creatureCells[mapWarsongGulch][cellKeyAt(at.x, at.y)] ~= context.worldData.creatureSpawns.length - 1;

    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    auto copy = enterWarsong(context, [&anduin], [7], [0]);
    copy.start();
    auto me = anduin.session.state;
    MeleeDamage blow;
    blow.damage = 10_000;
    blow.outcome = MeleeHitOutcome.normal;
    anduin.session.character.unit.meleeHitBy(0xF130_0000_0000_0001, blow);
    anduin.read();
    assert(me.deathState != DeathState.alive);
    assert(copy.members[7].deaths == 1, "a death on the scoreboard, though no player killed it");

    ByteWriter w;
    w.put(makeGuid(HighGuid.unit, 13116, 150000));
    anduin.write(Opcode.CMSG_AREA_SPIRIT_HEALER_QUEUE, w.data);
    bool timeSent;
    foreach (p; anduin.read())
        timeSent = timeSent || p.opcode == Opcode.SMSG_AREA_SPIRIT_HEALER_TIME;
    assert(timeSent && 7 in copy.awaitingResurrection, "queued, and told when");
    now += copy.untilSpiritHeal + 1.msecs;
    copy.tick(1.seconds);
    assert(me.deathState == DeathState.alive && copy.awaitingResurrection.length == 0, "the pulse brought it back");

    // A graveyard the battleground closes is not chosen; one it gives a team is.
    import dmangos.world.character.death : closestGraveyard, allianceTeamFaction, teamInvalid;
    import dmangos.world.data.worlddata : GraveyardLink, graveyardLinkKey;
    import dmangos.dbc : buildDbc;
    import dmangos.world.tests.testdata : dbcFixtureRow;
    import dmangos.world.data.clientdata : worldSafeLocsFormat;

    import dmangos.bytes : bits = floatBits;
    context.editClientData.worldSafeLocs = typeof(context.editClientData.worldSafeLocs).parse(buildDbc(worldSafeLocsFormat,
        [dbcFixtureRow!worldSafeLocsFormat(769u, mapWarsongGulch, bits(1400), bits(1500), bits(350)),
         dbcFixtureRow!worldSafeLocsFormat(771u, mapWarsongGulch, bits(1000), bits(1500), bits(350))]), "WorldSafeLocs.dbc");
    context.worldData.graveyards[graveyardLinkKey(3277, 0)] = [GraveyardLink(769, 0), GraveyardLink(771, allianceTeamFaction)];
    const near = Position(1450, 1500, 350);
    assert(closestGraveyard(context.worldData, context.clientData, mapWarsongGulch, near, allianceTeamFaction, 3277, 0).id == 769);
    const uint[uint] closed = [769: teamInvalid];
    assert(closestGraveyard(context.worldData, context.clientData, mapWarsongGulch, near, allianceTeamFaction, 3277, 0, closed).id == 771);
}

/// The GM can inspect and start a live match and send a world-state update to its clients.
unittest
{
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto gm = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.gameMaster);
    gm.read();
    auto copy = enterWarsong(context, [&gm], [7], [0]);
    gm.say(".battleground bginfo");
    assert(gm.read().length);
    gm.say(".battleground startbg");
    assert(copy.status == BattlegroundStatus.inProgress);
    gm.say(".battleground setworldstates 9999 42");
    assert(copy.worldStates[9999] == 42 && gm.read().opcodesOf.canFind(Opcode.SMSG_UPDATE_WORLD_STATE));
    gm.say(".battleground playsound 3439");
    assert(gm.read().opcodesOf.canFind(Opcode.SMSG_PLAY_SOUND));

    gm.say(".bg pause on");
    assert(copy.paused);
    const pausedAt = copy.sinceMs;
    now += 10.seconds;
    copy.tick(10.seconds);
    assert(copy.sinceMs == pausedAt);
    auto successor = newCreationContext(db);
    successor.clock = () => now;
    successor.dungeons.restoreBattleground(copy.mapId, copy.instance, context.dungeons.snapshotBattleground(copy));
    auto restored = successor.battlegrounds.find(copy.instance);
    assert(restored.paused && restored.sinceMs == pausedAt && restored.worldStates[9999] == 42);
    assert(restored.setPaused(false));
    now += 1.seconds;
    assert(restored.sinceMs == pausedAt + 1000);
}

/// A group queues as one: every member gets the slot; one already queued keeps the group out.
unittest
{
    auto now = MonoTime.currTime;
    BattlegroundQueue q = new BattlegroundQueue;
    q.templates[BattlegroundType.warsongGulch] = BattlegroundTemplate(2, 2, 3, 10, 60, [769, 770], 75, 0);
    q.clock = () => now;
    Opcode[] sent;
    q.deliver = (ulong, ushort, Opcode op, const(ubyte)[]) { sent ~= op; };
    assert(q.joinGroup([1, 2], [1, 1], 0, 15, BattlegroundType.warsongGulch, 0) == BattlegroundQueue.JoinError.ok);
    assert(q.ticketsOf(1).length && q.ticketsOf(2).length && q.queuedPlayers == 2);
    import std.algorithm.searching : count;

    assert(sent.count(Opcode.SMSG_GROUP_JOINED_BATTLEGROUND) == 2);
    assert(q.joinGroup([3, 2], [1, 1], 0, 15, BattlegroundType.warsongGulch, 0)
        == BattlegroundQueue.JoinError.memberAlreadyInQueue);
    assert(q.ticketsOf(3) is null);
}

/// A battleground whose rules throw on every tick: the tick logs it, counts it and goes on.
unittest
{
    import dmangos.world.tests.testclient;

    static class Broken : BattlegroundRules
    {
        override void tick(Battleground, Duration)
        {
            throw new Exception("broken rules");
        }
    }

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto copy = context.battlegrounds.open(4242, BattlegroundType.warsongGulch);
    copy.rules = new Broken;
    copy.testing = true;
    copy.start();
    foreach (i; 0 .. 3)
    {
        now += 100.msecs;
        context.update(now); // throws nothing
    }
    assert(context.tickFaults == 3);
}

/// A team's raid: the players of a team who came alone are in one raid in the copy, and leave it as they leave.
unittest
{
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata : raceOrc;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto varian = loggedIn(context, db, 9, "Varian", Position(-8949.95f, -132.49f, 83.53f));
    auto thrall = loggedIn(context, db, 8, "Thrall", Position(1629, -4373, 31), AccountLevel.player, raceOrc, 1);
    anduin.read();
    varian.read();
    thrall.read();
    auto copy = enterWarsong(context, [&anduin, &varian, &thrall], [7, 9, 8], [0, 0, 1]);
    auto raid = context.groups.of(7);
    assert(raid !is null && context.groups.of(9) is raid && raid.isRaid, "the Alliance's raid");
    assert(context.groups.of(8) is null, "alone on his side: no raid yet");

    varian.session.character.battlefield.leave(No.teleport);
    assert(context.groups.of(9) is null, "out of the raid as he leaves");
}

/// A mark the data cannot make still pays the entitlement's honor and ends its retries.
unittest
{
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto varian = loggedIn(context, db, 7, "Varian", Position(-8949.95f, -132.49f, 83.53f));
    varian.read();
    const reward = BattlegroundReward(context.config.realmId, 1, 7, 999_999, 24, 1);
    db.publishBattlegroundResult(reward.realm, reward.match, PvpStatsBattleground.init, null, [reward], keepStatistics: false);
    varian.session.character.battlefield.payReward(reward);
    assert(!db.pendingBattlegroundRewards().length, "paid, not pending again every second");
    assert(db.loadHonor(7).points.length == 1, "the honor is not withheld");
}

/// A cluster member out of item ids pays a mark later: the reward waits, unpaid, and the rest of the tick goes on.
/// A deleted character's unpaid reward goes with it, for no new character of the same guid to collect.
unittest
{
    import core.time : seconds;
    import dmangos.cluster.ownership : IdPool;
    import dmangos.world.character.store : DeleteOptions;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells : SpellEffect, SpellInfo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata : itemJerky;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    context.cluster.battlegroundMapEpoch = (uint) => 1UL;
    enum uint mark = 91_509;
    SpellInfo makesMark;
    makesMark.id = mark;
    makesMark.effect[0] = SpellEffect.createItem;
    makesMark.itemType[0] = itemJerky;
    context.worldData.spells.byId[mark] = makesMark;
    auto varian = loggedIn(context, db, 7, "Varian", Position(-8949.95f, -132.49f, 83.53f));
    varian.read();
    context.idPool = new IdPool(8); // no block has come
    const reward = BattlegroundReward(context.config.realmId, 1, 7, mark, 24, 1);
    db.publishBattlegroundResult(reward.realm, reward.match, PvpStatsBattleground.init, null, [reward], keepStatistics: false);
    {
        import std.exception : assertThrown;
        import dmangos.world.core.context : IdsExhausted;

        assertThrown!IdsExhausted(varian.session.character.battlefield.payReward(reward), "no id for the mark");
    }
    now += 2.seconds;
    context.update(now); // the poll meets the same: it does not escape the tick
    assert(db.pendingBattlegroundRewards().length == 1, "nothing paid without an id for the mark");

    db.deleteCharacter(7, 1, DeleteOptions.init, () => 0u);
    assert(!db.pendingBattlegroundRewards().length, "the reward goes with its character");
}

/// A match recovered after a crash that ends before its players reconnect still keeps their final rewards.
unittest
{
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;
    import dmangos.world.instances.warsong : winKills;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto varian = loggedIn(context, db, 7, "Varian", Position(-8949.95f, -132.49f, 83.53f), characterLevel: 25);
    varian.read();
    auto copy = enterWarsong(context, [&varian], [7], [0]);
    copy.start();
    assert(copy.memberLevels.get(7, 0) == 25);

    auto successor = newCreationContext(db);
    successor.clock = () => now;
    successor.cluster.battlegroundMapEpoch = (uint) => 1UL;
    successor.dungeons.restoreBattleground(copy.mapId, copy.instance, context.dungeons.snapshotBattleground(copy));
    auto restored = successor.battlegrounds.find(copy.instance);
    assert(restored.members[7].offlineSince != MonoTime.init && 7 in restored.offlineByCrash);
    restored.end(Winner.alliance);
    const rewards = db.pendingBattlegroundRewards();
    assert(rewards.length == 1 && rewards[0].player == 7, "the crash-offline winner keeps its reward");
    assert(rewards[0].markSpell == markSpells[BattlegroundType.warsongGulch][0]);
    assert(rewards[0].honor == bonusHonor(winKills, *restored.template_, 25), "by its own bracket");
}

/// An objective's honor during a durable match is written with the checkpoint that records the objective and paid
/// once from there: not before, not twice, and to a crash-offline player when it is back.
unittest
{
    import core.time : seconds;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata : mapWarsongGulch;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    context.cluster.battlegroundMapEpoch = (uint map) => map == mapWarsongGulch ? 1UL : 0UL;
    auto varian = loggedIn(context, db, 7, "Varian", Position(-8949.95f, -132.49f, 83.53f), characterLevel: 25);
    varian.read();
    auto copy = enterWarsong(context, [&varian], [7], [0]);
    copy.start();
    context.battlegrounds.flushCheckpoints();
    const before = db.loadHonor(7).points.length;

    copy.rewardHonorToTeam(2, Side.alliance); // a flag captured
    const scored = copy.members[7].bonusHonor;
    assert(scored > 0, "on the scoreboard at once");
    assert(!db.pendingBattlegroundEventRewards().length, "not in the database before its checkpoint");
    context.battlegrounds.flushCheckpoints();
    assert(db.pendingBattlegroundEventRewards().length == 1, "with the checkpoint that records the capture");
    now += 2.seconds;
    context.update(now);
    assert(!db.pendingBattlegroundEventRewards().length && db.loadHonor(7).points.length == before + 1, "paid");
    now += 2.seconds;
    context.update(now);
    assert(db.loadHonor(7).points.length == before + 1, "once");

    // Another capture; the worker crashes before its checkpoint: the capture and its honor are lost together.
    copy.rewardHonorToTeam(2, Side.alliance);
    auto successor = newCreationContext(db);
    successor.clock = () => now;
    successor.cluster.battlegroundMapEpoch = (uint map) => map == mapWarsongGulch ? 2UL : 0UL;
    successor.battlegrounds.recoverMap(mapWarsongGulch, transferred: false);
    auto restored = successor.battlegrounds.find(copy.instance);
    assert(restored !is null && restored.members[7].bonusHonor == scored, "the checkpoint's score");
    assert(!db.pendingBattlegroundEventRewards().length, "and no honor for the capture it does not record");

    // A capture on the successor while Varian is offline by the crash: his honor waits for his return.
    assert(7 in restored.offlineByCrash);
    restored.rewardHonorToTeam(2, Side.alliance);
    successor.battlegrounds.flushCheckpoints();
    assert(db.pendingBattlegroundEventRewards().length == 1);
    auto back = loggedIn(successor, db, 7, "Varian", Position(-8949.95f, -132.49f, 83.53f), characterLevel: 25);
    back.read();
    now += 2.seconds;
    successor.update(now);
    assert(!db.pendingBattlegroundEventRewards().length && db.loadHonor(7).points.length == before + 2,
        "paid on his return, once");
}

// 3.3.5a's Random Battleground (patch 3.3.3): a match on whichever of its battlegrounds enough wait for, its players
// told number 32 and the map; not with another queue at once (either way refused); filled by its own queue only.
static if (isWotlk)
unittest
{
    import dmangos.bytes : ByteReader;
    import dmangos.world.instances.bgqueue;

    struct Sent { ulong guid; Opcode opcode; const(ubyte)[] body_; }
    auto now = MonoTime.currTime;
    Sent[] sent;
    auto q = new BattlegroundQueue;
    q.templates[BattlegroundType.warsongGulch] = BattlegroundTemplate(2, 2, 10, 10, 80, [769, 770], 75, 0);
    q.templates[BattlegroundType.alteracValley] = BattlegroundTemplate(1, 20, 40, 51, 80, [611, 610], 100, 0);
    q.templates[BattlegroundType.randomBattleground] = BattlegroundTemplate(12, 0, 5, 80, 80);
    q.clock = () => now;
    uint next = 100;
    q.newInstanceId = (out uint id) { id = next++; return true; };
    q.deliver = (ulong guid, ushort, Opcode op, const(ubyte)[] b) { sent ~= Sent(guid, op, b.dup); };
    enum R = BattlegroundType.randomBattleground, W = BattlegroundType.warsongGulch;
    q.join(1, 1, 0, 80, R, 0);
    q.join(2, 1, 1, 80, R, 0);
    assert(q.copies.length == 0, "one a side: too few for any");
    q.join(3, 1, 0, 80, R, 0);
    q.join(4, 1, 1, 80, R, 0);
    assert(q.copies.length == 1, "two a side: Warsong Gulch's minimum, not Alterac's");
    foreach (id, ref c; q.copies)
        assert(c.type == W && c.random && c.randomBracket == 0, "a random match of Warsong Gulch");
    // the invitation: type 32, map 489
    bool invited;
    foreach (s; sent)
        if (s.guid == 1 && s.opcode == Opcode.SMSG_BATTLEFIELD_STATUS)
        {
            auto r = ByteReader(s.body_);
            r.read!uint; const word = r.read!ulong; r.read!ushort; r.read!uint; r.read!ubyte;
            const status = r.read!uint;
            if (status == BattlegroundStatus.waitJoin)
            {
                assert(((word >> 16) & 0xFFFF) == 32, "the Random Battleground's number");
                assert(r.read!uint == 489, "the map, to go there");
                invited = true;
            }
        }
    assert(invited);
    const e = q.port(1, 1, R, true);
    assert(e.enter && e.type == W, "in, to Warsong Gulch");
    // exclusivity
    sent = null;
    q.join(5, 1, 0, 80, W, 0);
    q.join(5, 1, 0, 80, R, 0);
    assert(sent.length && sent[$ - 1].opcode == Opcode.SMSG_GROUP_JOINED_BATTLEGROUND
        && (cast(const(int)[]) sent[$ - 1].body_)[0] == -15, "random while queued for another: refused");
    q.join(6, 1, 0, 80, R, 0);
    sent = null;
    q.join(6, 1, 0, 80, W, 0);
    assert(sent.length && (cast(const(int)[]) sent[$ - 1].body_)[0] == -14, "another while queued for random: refused");
    assert(q.joinGroup([7UL, 8], [1, 1], 0, 80, W, 0) == BattlegroundQueue.JoinError.ok);
    assert(q.joinGroup([9UL, 6], [1, 1], 0, 80, W, 0) == BattlegroundQueue.JoinError.inRandomQueue);
    // a random match is not listed at the battlemaster, and a regular join does not fill it
    q.join(10, 1, 1, 80, W, 0);
    foreach (id, ref c; q.copies)
        if (c.random) assert(c.invited[1] == 2, "Warsong's own queue does not fill the random match");
    // a later random joiner fills it
    q.join(11, 1, 1, 80, R, 0);
    foreach (id, ref c; q.copies)
        if (c.random) assert(c.invited[1] == 3, "a later random joiner fills it");
}
