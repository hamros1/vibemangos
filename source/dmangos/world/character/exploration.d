/**
 * Where a player is, from the map data (`dmangos.world.core.terrain`), and what that brings: the zone
 * and area (checked after moves, once a second, and on the client's `CMSG_ZONEUPDATE`), explored
 * areas and their experience, and experience itself. Mixed into
 * `dmangos.world.character.Character`.
 *
 * The server decides the zone: the client's `CMSG_ZONEUPDATE` only asks it to look
 * at the next position. Where there is no map data (none extracted, or a map without files and
 * without an area of its own), the client's zone is taken as it comes, and its area is the zone,
 * which is how this server worked before it read maps. Without vmaps every point is outdoors.
 */
module dmangos.world.character.exploration;

import dmangos.clientversion : isTbc, isWotlk;
import dmangos.world.social : Contacts, FriendsResult;
import dmangos.world.social.channel : servicesChannelName;
import dmangos.protocol.experience : killXpGain;

/// See the module documentation.
final class Explorer
{
    import dmangos.world.instances.battlefield : Battlefield;
    import dmangos.world.gm.actions : GmActions;
    import dmangos.world.combat.pvp : PvP;
    import dmangos.world.character.environment : Surroundings;
    import dmangos.world.character.roles : peer, PlayerInWorld;
    import dmangos.world.character : Character;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.social.group : Groups;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes : ByteWriter;
    import dmangos.timer : IntervalTimer;
    import core.time : seconds;

    import dmangos.world.core.worldenvironment : WorldEnvironment;

    private PlayerInWorld me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        Battlefield battlefield;
        GmActions gmActions;
        PvP pvp;
        Surroundings surroundings;
    }

    private WorldEnvironment env;

    // What it uses of the world, handed at construction.
    private WorldContext context;
    private Groups groups;

    // Zones: the once-a-second check, a zone the client announced (checked after its next move),
    // and the 100 ms position checks.
    package(dmangos.world) IntervalTimer zoneTimer = IntervalTimer(1.seconds);
    package(dmangos.world) bool zoneUpdatePending;
    package(dmangos.world) uint pendingZone;
    private uint lastPositionCheck; // server time
    private Contacts contacts;

    ///
    this(Character me, WorldEnvironment env, WorldContext context, Groups groups, Contacts contacts,
        void delegate() areaSpells = null)
    {
        this.areaSpells = areaSpells;
        this.me = me;
        this.character = me;
        this.env = env;
        this.context = context;
        this.groups = groups;
        this.contacts = contacts;
    }

    import dmangos.world.social.channelservice : ChannelOp;
    import std.algorithm.comparison : max, min;
    import dmangos.log;
    import dmangos.world.core.defines : exploredZonesSize;
    import dmangos.world.social.group : GroupUpdate;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets;
    import dmangos.world.character.player : RestType;
    import dmangos.world.core.terrain : Terrain;
    import dmangos.protocol.updatefields;

package(dmangos.world):
    /// The `AreaTable.dbc` flag of a capital city.
    enum uint areaFlagCapital = 0x100;

    /// The player's map's terrain, if it has data where the player is.
    Terrain mappedTerrain()
    {
        auto terrain = context.terrain(me.state.mapId);
        const p = me.state.position;
        return terrain.knows(p.x, p.y) ? terrain : null;
    }

    /// [zone, area] where the player is; null where there is no map data.
    bool serverZoneAndArea(out uint[2] zoneAndArea)
    {
        auto terrain = mappedTerrain();
        if (terrain is null)
            return false;
        const p = me.state.position;
        zoneAndArea = terrain.zoneAndArea(p.x, p.y, p.z);
        return true;
    }

    /// The zone and area on arrival (logging in, a far teleport), before `SMSG_INIT_WORLD_STATES` names the zone.
    void setZoneOnArrival()
    {
        uint[2] found;
        if (serverZoneAndArea(found) && env.clientData.areas.lookup(found[0]) !is null)
        {
            me.state.data.zone = found[0];
            me.state.area = found[1];
        }
        else
            me.state.area = me.state.zone;
        zoneTimer.reset();
        lastPositionCheck = env.serverTime() - 100; // the first move is checked
        updateAreaSpells();
    }

    /// The client thinks it entered `zone`; the next move tells.
    @Handles(Opcode.CMSG_ZONEUPDATE, WorldState.inWorld)
    void handleZoneUpdate(const ClientZoneUpdate request)
    {
        if (mappedTerrain() is null)
        {
            // No map data: the client's word is all there is.
            if (request.zone != me.state.zone)
                updateZone(request.zone, request.zone);
            return;
        }
        zoneUpdatePending = true;
        pendingZone = request.zone;
    }

    /**
     * After the player moved: a zone the client announced is checked against
     * the map data, and, at most every 100 ms, what the player has explored and the liquid it is in.
     */
    void afterMove()
    {
        if (zoneUpdatePending)
        {
            zoneUpdatePending = false;
            uint[2] found;
            if (serverZoneAndArea(found))
            {
                if (found[0] != pendingZone)
                    trace!"'%s' announced zone %s, the map says %s"(me.state.name, pendingZone, found[0]);
                updateZone(found[0], found[1]);
            }
        }
        const now = env.serverTime();
        if (now - lastPositionCheck >= 100) // a tenth of a second
        {
            lastPositionCheck = now;
            checkAreaExplore();
            surroundings.updateEnvironment(); // water, lava (`dmangos.world.character.environment`)
        }
    }

    /// The zone check, every second: a new zone, or a new area in the same zone.
    void checkZone()
    {
        uint[2] found;
        if (!serverZoneAndArea(found))
            return;
        if (found[0] != me.state.zone)
            updateZone(found[0], found[1]);
        else if (found[1] != me.state.area)
            updateArea(found[1]);
    }

    /// At login, under `classic_changes.services_channel`: the Services channel joined.
    void joinServicesChannel()
    {
        if (env.settings.classicChanges.servicesChannel)
            context.channelCommand(character, ChannelOp.join, servicesChannelName);
    }

    /**
     * The player entered a zone: world states for the zone, its channels, rest in a capital, and the area.
     * A zone `AreaTable.dbc` does not know changes nothing.
     */
    void updateZone(uint zone, uint area)
    {
        const entry = env.clientData.areas.lookup(zone);
        if (entry is null)
            return;
        if (zone != me.state.zone)
        {
            me.state.data.zone = zone;
            static if (isWotlk)
                contacts.tellFriends(FriendsResult.areaChanged);
            battlefield.sendInitWorldStates(zone);
            me.deliver(context.weather.packetFor(zone)); // the zone's weather
            if (const zoneName = env.clientData.areaName(zone))
                context.channelCommand(character, ChannelOp.zoneChanged, null, zoneName);
        }
        zoneTimer.reset();
        const sameArea = area == me.state.area;
        updateArea(area);
        if (sameArea)
            updateAreaSpells(); // (a zone's rules: updateArea runs them only for a new area)
        pvp.pvpZoneChanged(zone);

        // A capital rests; leaving it (not an inn: its trigger ends that) does not.
        const now = env.unixTime;
        if (entry.flags & areaFlagCapital)
        {
            if (me.state.restType != RestType.city)
                me.state.setRestType(RestType.city, now);
        }
        else if (me.state.restType == RestType.city)
            me.state.setRestType(RestType.none, now);
        me.flushPlayerChanges();
    }

    /// The player entered an area: the group hears of the move, and the area's spells change.
    void updateArea(uint area)
    {
        const changed = area != me.state.area;
        me.state.area = area;
        if (changed)
            pvp.pvpAreaChanged(area);
        if (changed)
            if (auto group = groups.of(me.state.guid))
                group.updatePlayerOutOfRange(character, GroupUpdate.zone);
        if (changed)
            updateAreaSpells();
    }

    /// The spells of the zone and area the player is in start and end (`PlayerAuras.updateAreaSpells`, handed at
    /// construction): on a new area, on arrival, and when the quests change.
    package(dmangos.world) void updateAreaSpells()
    {
        if (areaSpells !is null)
            areaSpells();
    }

    private void delegate() areaSpells;

    /// An area entered for the first time is explored, for experience.
    void checkAreaExplore()
    {
        if (!me.state.alive)
            return;
        auto terrain = mappedTerrain();
        if (terrain is null)
            return;
        const p = me.state.position;
        const flag = terrain.areaFlag(p.x, p.y, p.z);
        if (flag == 0xFFFF)
            return;
        const offset = flag / 32;
        if (offset >= exploredZonesSize)
        {
            error!"wrong area flag %s in map data at %s %s, map %s"(flag, p.x, p.y, me.state.mapId);
            return;
        }
        const bit = 1u << (flag % 32);
        const fields = me.state.values.get!PLAYER_EXPLORED_ZONES_1(offset);
        if (fields & bit)
            return;
        me.state.values.set!PLAYER_EXPLORED_ZONES_1(offset, fields | bit);
        me.flushPlayerChanges();

        const area = env.clientData.areaByFlag(flag, me.state.mapId);
        if (area is null)
        {
            error!"'%s' discovered an unknown area at %s %s, map %s"(me.state.name, p.x, p.y, me.state.mapId);
            return;
        }
        if (area.areaLevel <= 0)
            return;
        const level = me.state.level;
        if (level >= env.settings.maxPlayerLevel)
            return me.send(ServerExplorationExperience(area.id, 0));
        const rate = env.settings.rateXpExplore;
        const diff = cast(int) level - area.areaLevel;
        uint xp;
        if (diff < -5)
            xp = cast(uint)(baseXp(level + 5) * rate);
        else if (diff > 5)
        {
            const percent = max(0, min(100, 100 - (diff - 5) * 5));
            xp = cast(uint)(baseXp(area.areaLevel) * percent / 100 * rate);
        }
        else
            xp = cast(uint)(baseXp(area.areaLevel) * rate);
        giveXP(xp);
        me.send(ServerExplorationExperience(area.id, xp));
    }

    /// The base experience for exploring at `level` (`exploration_basexp`); 0 if none.
    uint baseXp(uint level)
    {
        return env.worldData.baseXp.get(level, 0);
    }

    /**
     * Gives experience; for experience not from a kill: logged to the client, and levels gained while
     * it lasts. Nothing past the highest level. Kills and quests will give theirs through it too.
     */
    package(dmangos.world) void giveXP(uint xp, ulong victim = 0, float groupRate = 1)
    {
        if (xp < 1 || !me.state.alive || !me.state.gainsExperience)
            return;
        const maxLevel = env.settings.maxPlayerLevel;
        uint level = me.state.level;
        if (level >= maxLevel)
            return;
        // 2.4.3's `MOD_XP_PCT` (200): that much more, or less (CMaNGOS-tbc `Player::GiveXP`)
        static if (isTbc)
            if (const percent = me.state.auras.total(imported!"dmangos.world.spells.ids".AuraType.modXpPct))
                xp = cast(uint)(xp * (100 + percent) / 100.0f);
        // Rested bonus: a kill gives as much again from the rested pool, while it lasts.
        uint rested;
        if (victim)
        {
            import dmangos.world.character.experience : restAfterKill, restedBonus;

            rested = restedBonus(xp, me.state.restBonus);
            me.state.setRestBonus(restAfterKill(xp, me.state.restBonus), maxLevel);
        }
        if (victim)
        {
            // The experience log for a kill: the victim, the whole gain, the gain without the rest, the group's rate.
            me.deliver(killXpGain(victim, xp + rested, xp, groupRate));
        }
        else
            me.send(ServerLogXpGain(0, xp));
        xp += rested;
        uint next = me.state.values[PLAYER_NEXT_LEVEL_XP];
        uint total = me.state.values[PLAYER_XP] + xp;
        while (total >= next && level < maxLevel)
        {
            total -= next;
            gmActions.applyLevel(level + 1); // a level gained
            level = me.state.level;
            next = me.state.values[PLAYER_NEXT_LEVEL_XP];
        }
        me.state.values.set!PLAYER_XP(total);
        me.flushPlayerChanges();
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

/// The map decides the zone and area; a new area is explored once, for experience.
unittest
{
    import core.time : Duration, MonoTime, seconds;
    import std.algorithm.searching : canFind;
    import std.file : mkdirRecurse, rmdirRecurse, tempDir, write;
    import std.path : buildPath;
    import dmangos.bytes : ByteReader;
    import dmangos.extractor.maps : buildTestAdt, convertAdt, TestTerrain;
    import dmangos.serialization : deserialize;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.character.teleport : moveTo;
    import dmangos.world.core.terrain : pointAt;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields;

    // One tile: Elwynn in its first eight rows of cells, Goldshire beyond.
    const dir = buildPath(tempDir, imported!"std.format".format!"dmangos-exploration-test-%s"(imported!"std.process".thisProcessID));
    scope (exit)
        rmdirRecurse(dir);
    mkdirRecurse(buildPath(dir, "maps"));
    TestTerrain land;
    land.height = (row, column) => 60.0f;
    land.areaId = (i, j) => i < 8 ? zoneElwynn : areaGoldshire;
    string problem;
    const ushort[uint] flags = [zoneElwynn: exploreElwynn, areaGoldshire: exploreGoldshire];
    write(buildPath(dir, "maps", "0004831.map"), convertAdt(buildTestAdt(land), flags, problem));

    auto db = newDatabase();
    auto context = newCreationContext(db, (ref WorldConfig c) { c.dataDir = dir; });
    auto now = MonoTime.currTime;
    context.clock = () => now;
    context.worldData.xpForNextLevel = [0, 400, 900];
    context.worldData.baseXp[5] = 50;

    const elwynn = pointAt(48, 31, 10, 10), goldshire = pointAt(48, 31, 100, 10);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(elwynn[0], elwynn[1], 60));
    anduin.read();
    context.update(now); // starts the update clock
    const me = anduin.session.state;
    assert(me.data.zone == zoneElwynn && me.area == zoneElwynn, "the map's zone at login");

    // The client claims Stormwind; the next move shows it is still in Elwynn.
    anduin.write(Opcode.CMSG_ZONEUPDATE, ClientZoneUpdate(zoneStormwind));
    now += 1.seconds;
    anduin.write(Opcode.MSG_MOVE_HEARTBEAT, moveTo(Position(elwynn[0], elwynn[1], 60)));
    assert(me.data.zone == zoneElwynn);
    const elwynnBit = 1u << (exploreElwynn % 32);
    assert(me.values.get!PLAYER_EXPLORED_ZONES_1(exploreElwynn / 32) & elwynnBit, "Elwynn explored");
    anduin.read();

    // Into Goldshire, 375 yards on (a minute's run): explored, for its level's base experience.
    now += 60.seconds;
    anduin.write(Opcode.MSG_MOVE_HEARTBEAT, moveTo(Position(goldshire[0], goldshire[1], 60)));
    const discovered = anduin.read();
    auto reader = ByteReader(bodyOf(discovered, Opcode.SMSG_EXPLORATION_EXPERIENCE));
    const found = deserialize!ServerExplorationExperience(reader);
    assert(found.area == areaGoldshire && found.experience == 50);
    assert(opcodesOf(discovered).canFind(Opcode.SMSG_LOG_XPGAIN) && me.values[PLAYER_XP] == 50);
    context.update(now += 1.seconds); // the zone check
    assert(me.area == areaGoldshire && me.data.zone == zoneElwynn);

    // Once only.
    now += 1.seconds;
    anduin.write(Opcode.MSG_MOVE_HEARTBEAT, moveTo(Position(goldshire[0], goldshire[1] + 1, 60)));
    assert(!opcodesOf(anduin.read()).canFind(Opcode.SMSG_EXPLORATION_EXPERIENCE) && me.values[PLAYER_XP] == 50);

    // Enough experience levels the player up, and the rest carries over.
    (cast(PlayerState) me).values.set!PLAYER_XP(390u); // the test changes the player directly
    anduin.session.character.explorer.giveXP(30);
    assert(me.data.level == 2 && me.values[PLAYER_XP] == 20);
}

/// A level reached: the letter `mail_level_reward` has for it and the race, if the client knows its template.
unittest
{
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : mailTemplateFormat;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata : dbcFixtureRow;
    import dmangos.protocol.updatefields : PLAYER_NEXT_LEVEL_XP, PLAYER_XP;
    import dmangos.world.data.worlddata : LevelRewardMail;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.editClientData.mailTemplates = typeof(context.editClientData.mailTemplates).parse(buildDbc(mailTemplateFormat,
        [dbcFixtureRow!mailTemplateFormat(100)]), "MailTemplate.dbc");
    context.worldData.xpForNextLevel = [0, 400, 900, 1400];
    enum uint human = 1, orc = 2;
    context.worldData.levelRewardMails[2] = [LevelRewardMail(1u << (orc - 1), 100, 4752),
        LevelRewardMail(1u << (human - 1), 100, 4732)];
    context.worldData.levelRewardMails[3] = [LevelRewardMail(1u << (human - 1), 224, 4732)]; // TBC's: no such template

    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto me = cast(PlayerState) anduin.session.state;
    assert(me.data.race == human);
    anduin.read();
    me.values.set!PLAYER_XP(390u);
    anduin.session.character.explorer.giveXP(30);
    assert(me.data.level == 2);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_RECEIVED_MAIL), "told of the letter");
    auto mail = db.loadMail(me.data.guid);
    assert(mail.length == 1 && mail[0].templateId == 100 && mail[0].sender == 4732 && mail[0].messageType == 3);

    // Level 3's template is not the client's: no letter.
    me.values.set!PLAYER_XP(me.values[PLAYER_NEXT_LEVEL_XP] - 1);
    anduin.session.character.explorer.giveXP(1);
    assert(me.data.level == 3 && db.loadMail(me.data.guid).length == 1);
}

/**
 * An area's spells (`area_spell`): an automatic rule's aura starts where and while it holds (a quest under way here)
 * and ends when it does not (another zone, the quest rewarded); a rule for another race never starts its aura.
 */
unittest
{
    import dmangos.world.character.quests : AreaSpell, QuestState, QuestStatus;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells.ids : AuraType, SpellEffect;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata : zoneElwynn, zoneStormwind;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint phased = 91210, otherRace = 91211, quest = 91212;
    foreach (id; [phased, otherRace])
    {
        context.worldData.spells.byId[id] = testSpell(id, SpellEffect.applyAura, 1, 0);
        context.worldData.spells.edit(id).casting.applyAuraName[0] = AuraType.phase;
        context.worldData.spells.edit(id).miscValue[0] = 2;
        context.worldData.areaBoundSpells[id] = true;
    }
    context.worldData.areaSpells[zoneElwynn] = [AreaSpell(phased, zoneElwynn, quest, 2 | 4, 0, 23, 0, 0, 0, 2, true),
        AreaSpell(otherRace, zoneElwynn, 0, 8, 0, 23, 0, 0, 1u << (2 - 1), 2, true)]; // orcs only
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f)); // a human
    auto session = anduin.session.character;
    auto me = session.state;
    session.explorer.updateZone(zoneStormwind, zoneStormwind);
    session.explorer.updateZone(zoneElwynn, zoneElwynn);
    assert(me.auras.find(phased) is null && me.auras.find(otherRace) is null, "the quest not taken; not an orc");

    session.state.questStatus[quest] = QuestStatus(quest, QuestState.incomplete);
    session.explorer.updateAreaSpells();
    assert(me.auras.find(phased) !is null && me.phaseMask == 2, "the quest under way, in its zone");
    assert(me.auras.find(otherRace) is null);
    assert(session.auras.areaAllows(phased, (uint) => true) && session.auras.areaAllows(7, (uint) => true));
    session.explorer.updateZone(zoneStormwind, zoneStormwind);
    assert(me.auras.find(phased) is null && me.phaseMask == 1, "another zone: the aura ends");
    assert(!session.auras.areaAllows(phased, (uint) => true), "not cast here (`incorrectArea`)");
    assert(session.auras.areaAllows(7, (uint) => true), "a spell of no area: anywhere");
    session.explorer.updateZone(zoneElwynn, zoneElwynn);
    assert(me.auras.find(phased) !is null, "back in the zone");
    session.state.questStatus[quest].status = QuestState.complete;
    session.state.questStatus[quest].rewarded = true;
    session.explorer.updateAreaSpells();
    assert(me.auras.find(phased) is null && me.phaseMask == 1, "the quest rewarded: the aura ends");
}
