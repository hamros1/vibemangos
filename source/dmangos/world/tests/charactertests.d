/**
 * The tests of a Character: its parts made, packets routed to them, logout and hand-off. Moved out of `dmangos.world.character`, which keeps the code.
 */
module dmangos.world.tests.charactertests;

version (unittest):

import std.typecons : Flag, No, Yes;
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
import dmangos.world.character.player : DeathState, PlayerState, PlayerFlags, Viewer;
import dmangos.protocol.chat : chatPacket;
import dmangos.world.objects : HighGuid, highGuidOf;
import dmangos.world.social.chatstyle : ChatColor, systemChatText;
import dmangos.world.session.opcodes;
import dmangos.world.session.packets;
import dmangos.world.session : Handles, WorldSession, WorldState;
import dmangos.auth.database : LoginDatabase;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.cluster.services : ServiceHost;
import dmangos.protocol.packet : Packet;
import dmangos.protocol.worldstate : notification;
import dmangos.scripting.registry : ScriptRuntime;
import dmangos.world.character.achievements : Achievements;
import dmangos.world.character.corpse : Corpse;
import dmangos.world.character.inventory : Inventory;
import dmangos.world.character.records : SavedRecords;
import dmangos.world.character.spellbook : Spellbook;
import dmangos.world.cluster.hooks : ClusterHooks;
import dmangos.world.combat.unit : UnitKind;
import dmangos.world.core.context : RemotePlayer;
import dmangos.world.core.idsource : IdSource;
import dmangos.world.core.map : MapDirectory, deliverBuilt;
import dmangos.world.core.scriptworld : ScriptWorld;
import dmangos.world.core.worldenvironment : WorldEnvironment;
import dmangos.world.creatures.deaths : DeadCreatures;
import dmangos.world.data.database : InstanceChestRecord, InstanceCorpseRecord, LootAwardKey, PickpocketRecord;
import dmangos.world.events.gameevents : EventCalendar;
import dmangos.world.events.scourge : InvasionFollower;
import dmangos.world.events.worldpvp : WorldPvpFollower;
import dmangos.world.gm.spawnediting : SpawnEditor;
import dmangos.world.gm.state : GmState;
import dmangos.world.gm.ticketdesk : TicketDesk;
import dmangos.world.instances.battleground : Battlegrounds;
import dmangos.world.instances.dungeons : Dungeons;
import dmangos.world.instances.participant : BattlegroundParticipant;
import dmangos.world.objects.ships : Ships;
import dmangos.world.social.arenahandlers : ArenaTeaming;
import dmangos.world.social.group : Groups;
import dmangos.world.social.grouprelay : GroupRelay;
import dmangos.world.social.guildbank : GuildBanking;
import dmangos.world.spells.remotespells : RemoteSpells;
import dmangos.world.character;

import core.time : MonoTime, msecs;
import dmangos.world.objects.movement : Position;
import dmangos.world.session.opcodes : Opcode;
import dmangos.world.tests.testclient;
import dmangos.world.tests.testdata;
import dmangos.world.core.defines : UnitFlags;
import dmangos.world.combat.relations : PlayerFlagsPvP;
import dmangos.world.objects.updatefields;

bool pvpFlagged(TestClient c)
{
    return c.session.character.state.values.hasAnyFlag!UNIT_FIELD_FLAGS(UnitFlags.pvp);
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
    assert(!canAttack(orc.melee.relatingNow(), human.melee.relatingNow(), context.clientData), "not flagged: not a target");
    anduin.write(Opcode.CMSG_TOGGLE_PVP, null);
    assert(canAttack(orc.melee.relatingNow(), human.melee.relatingNow(), context.clientData), "flagged: a target");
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
    horde.state.values.setFactionTemplate(original);
    ally.state.values.setFactionTemplate(friendly);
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
    assert(horde.state.values.factionTemplate == original);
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
    const first = r.read!uint;
    assert(r.read!ulong == human.state.guid);
    ref const v = orc.state.values;
    static if (isTbc)
    {
        assert(first > 0 && (v[PLAYER_FIELD_KILLS] & 0xFFFF) == 1 && v[PLAYER_FIELD_LIFETIME_HONORABLE_KILLS] == 1);
        assert(v[PLAYER_FIELD_HONOR_CURRENCY] == first);
    }
    else
    {
        assert(first == 25);
        assert((v.get!PLAYER_FIELD_SESSION_KILLS & 0xFFFF) == 1 && v.get!PLAYER_FIELD_LIFETIME_HONORBALE_KILLS == 1);
        assert(v.get!PLAYER_FIELD_THIS_WEEK_CONTRIBUTION == 25 && v.get!PLAYER_FIELD_THIS_WEEK_KILLS == 1);
    }

    // The second kill of the same victim the same day is worth a tenth less.
    orc.honor.playerKilledByMe(human);
    r = ByteReader(thrall.read().filter!(p => p.opcode == Opcode.SMSG_PVP_CREDIT).array[0].body_);
    const second = r.read!uint;
    static if (isTbc)
        assert(second > 0);
    else
        assert(second == 22, "90% of 25: 22.5");

    // None for an Honorless Target, one of one's own side, or one grey to the killer.
    if (const spell = context.worldData.spells.spell(spellHonorlessTarget))
    {
        human.spells.castSpell(spell, SpellTargets(TargetFlags.self, 0), Yes.triggered, 0);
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
    static if (isTbc)
        assert(v[PLAYER_FIELD_LIFETIME_HONORABLE_KILLS] == 2 && v[PLAYER_FIELD_HONOR_CURRENCY] == first + second);
    else
    {
        assert(v.get!PLAYER_FIELD_LIFETIME_HONORBALE_KILLS == 2);
        assert(v.get!PLAYER_FIELD_THIS_WEEK_CONTRIBUTION == 47); // 25 + 22.5
    }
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
        const humans = me.state.values.factionTemplate;
        context.editClientData.factionTemplates = typeof(context.editClientData.factionTemplates).parse(buildDbc(factionTemplateFormat,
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
    const mapEntry = context.clientData.maps.lookup(0);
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
    victim.values.setLevel(1u);
    auto me = anduin.session.character;
    assert(me.spells.checks.checkSkinning(victim.guid) == SpellCastResult.targetNotDead);
    victim.values.setHealth(0u);
    me.looting.prepareBodyLoot(victim);
    assert(victim.skinnable, "nothing to loot, a skin to take: skinnable at once");
    assert(me.spells.checks.checkSkinning(victim.guid) == SpellCastResult.lowCastLevel, "a level 1 creature asks for skill 1");
    me.state.setSkill(393, 1, 75);
    assert(me.spells.checks.checkSkinning(victim.guid) == SpellCastResult.ok);
    me.spells.skinCreature(victim.guid);
    assert(!victim.skinnable && victim.loot !is null && victim.skinned);
    assert(me.spells.checks.checkSkinning(victim.guid) == SpellCastResult.targetUnskinnable, "once only");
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
    creature.values.setLevel(1u);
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
    emptied.values.setHealth(0u);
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
    import dmangos.world.character.player : DeathState, PlayerState;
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
    auto her = cast(PlayerState) jaina.session.state;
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
    const most = her.values.maxHealth;
    assert(her.values.health == most * 35 / 100, "with a third of its health");
}

/// A Soulstone: dying with its aura, the player is offered its way back, and uses it.
unittest
{
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : DeathState, PlayerState;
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
    auto me = cast(PlayerState) anduin.session.state;
    enum uint soulstone = 20707, rise = 3026;
    context.worldData.spells.byId[soulstone] = testSpell(soulstone, 6, ImplicitTarget.caster, 0);
    context.worldData.spells.edit(soulstone).casting.applyAuraName[0] = AuraType.dummy;
    context.worldData.spells.byId[rise] = testSpell(rise, 94, ImplicitTarget.caster, 20);
    anduin.session.character.auras.add(makeAura(soulstone in context.worldData.spells.byId, me.guid, 1, -1, Yes.positive, [0, 0, 0]));

    anduin.session.character.sufferDamage(UnitRef.init, 1_000_000, Blow.spell());
    assert(me.deathState != DeathState.alive && me.values.get!PLAYER_SELF_RES_SPELL == rise, "offered its way back");
    anduin.read();
    anduin.write(Opcode.CMSG_SELF_RES, null);
    assert(me.deathState == DeathState.alive && me.values.get!PLAYER_SELF_RES_SPELL == 0);
    assert(me.values.health == me.values.maxHealth * 20 / 100, "with a fifth of its health");
}

// The real data's (docs/FORMULAS.md; the other rules' are in `dmangos.world.tests.realrules_world`).
/// Skinning: a creature of level 10 or less asks for skill 1, of level 15 for 50, of level 25 for 125 (5 a level).
unittest
{
    import dmangos.world.tests.realspelltests : haveRealData, RealWorld;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellCastResult;
    import dmangos.world.objects.updatefields;

    if (!haveRealData())
        return;
    auto w = RealWorld.make();
    auto hunter = w.character(1, "Rexxar", cast(ubyte) 1, 60, []);
    auto me = hunter.session.character;
    auto player = cast(PlayerState) hunter.session.state;
    enum uint mountainBoar = 1190, skinning = 393;
    auto boar = cast(Creature) w.context.map(0).findObject(w.enemy(hunter, mountainBoar));
    assert(boar.template_.skinningLootId, "the boar has a skin");
    boar.values.setHealth(0u);
    boar.loot = null;
    boar.values.addFlags!UNIT_FIELD_FLAGS(Creature.unitFlagSkinnable);
    void needs(uint level, ushort skill)
    {
        boar.values.setLevel(level);
        player.setSkill(skinning, cast(ushort)(skill - 1), 300);
        assert(me.spells.checks.checkSkinning(boar.guid) == SpellCastResult.lowCastLevel, "one short");
        player.setSkill(skinning, skill, 300);
        assert(me.spells.checks.checkSkinning(boar.guid) == SpellCastResult.ok);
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
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellCastResult;
    import dmangos.world.objects.updatefields;

    if (!haveRealData())
        return;
    auto w = RealWorld.make();
    auto angler = w.character(1, "Nat", cast(ubyte) 1, 60, []);
    auto me = angler.session.character;
    auto player = cast(PlayerState) angler.session.state;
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
        me.spells.fishing.bobber = go.guid;
        me.spells.fishing.bobberAge = me.spells.fishing.bobberBite = 0;
        me.spells.fishing.bobberGone = 5000;
        me.spells.fishing.bobberLooted = false;
        angler.read();
        me.spells.fishing.useBobber(go);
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
        me.spells.fishing.removeBobber();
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

// The Classic realms' account-wide attunements (`classic_changes.account_attunements`): another of the account's
// characters' quest or item lets this one in, once read at login; without the rule, only its own.
unittest
{
    import dmangos.world.character.inventory : ItemRecord;
    import dmangos.world.character.quests : QuestStatus;
    import dmangos.world.character.teleport : AreaLockStatus;
    import dmangos.world.data.database : CharacterRecord;
    import dmangos.world.data.worlddata : AreaTriggerTeleport;

    enum uint moltenCore = 7848, drakefireAmulet = 16_309, alt = 99;
    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(0, 0, 0), characterLevel: 60);
    auto me = anduin.session.character;
    const account = me.state.accountId;
    CharacterRecord other;
    other.guid = alt;
    db.characterLists[account] ~= other;
    QuestStatus done = {quest: moltenCore, rewarded: true};
    db.questRows[alt][moltenCore] = done;
    ItemRecord amulet = {guid: 5000, entry: drakefireAmulet, count: 1};
    db.itemRows[amulet.guid] = amulet;
    db.itemOwners[amulet.guid] = alt;

    AreaTriggerTeleport core, lair;
    core.requiredQuest = moltenCore;
    lair.requiredItem = drakefireAmulet;
    const mapEntry = context.clientData.maps.lookup(0);
    uint requirement;
    me.travel.readAccountAttunements();
    assert(me.travel.lockStatus(core, mapEntry, requirement) == AreaLockStatus.questNotCompleted, "its own only");
    assert(me.travel.lockStatus(lair, mapEntry, requirement) == AreaLockStatus.missingItem);
    context.config.classicChanges.accountAttunements = true;
    me.travel.readAccountAttunements();
    assert(me.travel.lockStatus(core, mapEntry, requirement) == AreaLockStatus.ok, "the alt's quest");
    assert(me.travel.lockStatus(lair, mapEntry, requirement) == AreaLockStatus.ok, "the alt's amulet");
}

// A write carried out already (its transaction run again after the reply to its COMMIT was lost) is not carried out
// twice: an honor kill would be counted again, an item stored twice.
unittest
{
    import dmangos.world.data.database : MemoryWorldDatabase;

    auto db = new MemoryWorldDatabase;
    int ran;
    db.applying(3, 5, () { ++ran; }, () {});
    db.applying(3, 5, () { ++ran; }, () {});
    assert(ran == 1 && db.appliedUpTo(3) == 5, "write 5 carried out once");
    db.applying(3, 4, () { ++ran; }, () {});
    assert(ran == 1, "nor an older one");
    db.applying(3, 6, () { ++ran; }, () {});
    db.applying(4, 5, () { ++ran; }, () {});
    assert(ran == 3 && db.appliedUpTo(3) == 6 && db.appliedUpTo(4) == 5, "the next, and another stream's");
}

// A name is claimed once (any case); a rename frees the old name, a deletion the character's.
unittest
{
    import dmangos.world.character.store : DeleteOptions;
    import dmangos.world.data.database : MemoryWorldDatabase;

    auto db = new MemoryWorldDatabase;
    assert(db.claimName("Anduin", 1) && db.claimName("Anduin", 1), "its own claim again");
    assert(!db.claimName("ANDUIN", 2), "another character's, in any case");
    db.renameCharacter(1, "Varian");
    assert(db.claimName("Anduin", 2), "freed by the rename");
    db.deleteCharacter(2, 0, DeleteOptions.init, () => 0u);
    assert(db.claimName("anduin", 3), "freed by the deletion");
}
